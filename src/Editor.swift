import SwiftUI
import UIKit

// The document: the page's title and its blocks. One scroll view for the whole
// page rather than a scrollable box per block — only what is on screen costs
// anything.

struct EditorScreenView: View {
    @ObservedObject var session: QuireSession
    let view: QuireView
    let onBlockMenu: (Int64) -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        let numbers = numberedLabels(view.blocks)
        VStack(spacing: 0) {
            // The find bar pushes the page down rather than floating over it:
            // the block you land on should not be under the bar.
            if session.findOpen {
                FindBarView(session: session)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        PageHeaderView(session: session, view: view)
                        ForEach(view.blocks, id: \.id) { block in
                            BlockRowView(
                                session: session,
                                row: block,
                                numberLabel: numbers[block.id],
                                editable: !view.locked,
                                pendingFocus: session.pendingFocus == block.id,
                                highlight: highlightRange(for: block, selection: session.pendingSelection),
                                onFocusConsumed: session.consumeFocus,
                                onTextChange: { text in session.setBlockText(block.id, text: text) },
                                onEnter: { session.insertBlockAfter(block.id) },
                                onToggleChecked: { session.toggleChecked(block.id) },
                                onToggleFold: { session.toggleFold(block.id) },
                                onOpenMenu: { onBlockMenu(block.id) },
                                onOpenPage: { id in session.openPage(id) },
                                onOpenUrl: { url in session.openUrl(url) }
                            )
                            .id(block.id)
                        }
                        AppendRowView(empty: view.blocks.isEmpty, enabled: !view.locked) {
                            session.appendBlock()
                        }
                        if view.locked {
                            Text("此页面为只读")
                                .font(QuireType.caption)
                                .foregroundColor(colors.textMuted)
                                .padding(.leading, 18)
                                .padding(.top, Spacing.sm)
                        }
                    }
                    .padding(.bottom, 140)
                }
                // A new block, a palette hit, or the next find hit all arrive as
                // the same request: bring this block into the middle of the page.
                .onChange(of: session.pendingFocus) { target in
                    guard let target = target else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
        .background(Color.clear)
        .onAppear { requestAttachments() }
        .onChange(of: view.blocks.count) { _ in requestAttachments() }
    }

    /// The page's pictures need paths before they can be drawn; ask once per id.
    private func requestAttachments() {
        let ids = view.blocks.compactMap { $0.attachment }
        if !ids.isEmpty { session.ensureAttachmentPaths(ids) }
    }

    /// Bytes in, UTF-16 out — only for the block the find bar is pointing at.
    private func highlightRange(for block: BlockRow, selection: TextSelection?) -> NSRange? {
        guard let selection = selection, selection.block == block.id else { return nil }
        let start = utf16Index(block.text, selection.start)
        let end = utf16Index(block.text, selection.end)
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }
}

/// The page's icon, title and read-only state. The title is held locally and
/// written on a 350 ms debounce: a burst of typing costs one write.
struct PageHeaderView: View {
    @ObservedObject var session: QuireSession
    let view: QuireView
    @Environment(\.quireColors) private var colors

    @State private var title: String = ""
    @State private var dirty = false
    @State private var token = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !view.icon.isEmpty {
                Text(view.icon)
                    .font(.system(size: 30))
                    .padding(.bottom, Spacing.xs)
            }
            TextField("", text: $title, axis: .vertical)
                .font(QuireType.pageTitle)
                .foregroundColor(colors.textPrimary)
                .tint(colors.accent)
                .lineLimit(1...3)
                .disabled(view.locked)
                .onChange(of: title) { value in
                    if value != view.title {
                        dirty = true
                        scheduleRename(value, pageId: view.activePage)
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 18)
        .padding(.trailing, 18)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .onAppear {
            if !dirty { title = view.title }
        }
        .onChange(of: view.activePage) { _ in
            title = view.title
            dirty = false
        }
        .onChange(of: view.title) { newValue in
            if !dirty && newValue != title { title = newValue }
        }
    }

    private func scheduleRename(_ value: String, pageId: Int64?) {
        token += 1
        let current = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard current == token, dirty, let pageId = pageId else { return }
            session.renamePage(pageId, title: value)
            dirty = false
        }
    }
}

struct AppendRowView: View {
    let empty: Bool
    let enabled: Bool
    let onAppend: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: onAppend) {
            HStack(spacing: 6) {
                Text("＋")
                    .font(QuireType.ui)
                    .foregroundColor(colors.textMuted)
                Text(empty ? "点这里开始写" : "添加块")
                    .font(QuireType.ui)
                    .foregroundColor(colors.textMuted)
            }
            .padding(.leading, 8)
            .padding(.top, empty ? 0 : 14)
            .frame(maxWidth: .infinity, minHeight: empty ? 160 : 72, alignment: empty ? .center : .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .padding(.horizontal, 10)
    }
}

private func numberedLabels(_ blocks: [BlockRow]) -> [Int64: String] {
    var counters: [String: Int] = [:]
    var labels: [Int64: String] = [:]
    for block in blocks {
        let key = "\(block.parent.map { String($0) } ?? "nil"):\(block.depth)"
        if block.kind == "numbered" {
            let next = (counters[key] ?? 0) + 1
            counters[key] = next
            labels[block.id] = "\(next)."
        } else {
            counters.removeValue(forKey: key)
        }
    }
    return labels
}

// ─── one row ─────────────────────────────────────────────────────────────────

struct BlockRowView: View {
    @ObservedObject var session: QuireSession
    let row: BlockRow
    let numberLabel: String?
    let editable: Bool
    let pendingFocus: Bool
    let highlight: NSRange?
    let onFocusConsumed: () -> Void
    let onTextChange: (String) -> Void
    let onEnter: () -> Void
    let onToggleChecked: () -> Void
    let onToggleFold: () -> Void
    let onOpenMenu: () -> Void
    let onOpenPage: (Int64) -> Void
    let onOpenUrl: (String) -> Void
    @Environment(\.quireColors) private var colors

    @State private var focused = false

    var body: some View {
        let indent = CGFloat(row.depth) * BlockKinds.indentPerDepth
        let showHandle = editable && (focused || !row.isTextual)
        HStack(alignment: .top, spacing: 0) {
            GutterView(
                row: row,
                numberLabel: numberLabel,
                showHandle: showHandle,
                onOpenMenu: onOpenMenu,
                onToggleChecked: onToggleChecked,
                onToggleFold: onToggleFold
            )
            if row.kind == "divider" {
                Rectangle()
                    .fill(colors.divider)
                    .frame(height: 1)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
            } else if row.kind == "image" || row.kind == "file" {
                AttachmentMediaView(session: session, row: row, onOpenMenu: onOpenMenu)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if BlockKinds.isPlaceholder(row.kind) {
                PlaceholderBodyView(
                    row: row,
                    onOpenPage: onOpenPage,
                    onOpenUrl: onOpenUrl,
                    onOpenMenu: onOpenMenu
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if row.kind == "code" && !row.lang.isEmpty {
                        Text(row.lang)
                            .font(QuireType.caption)
                            .foregroundColor(colors.textMuted)
                    }
                    BlockTextEditor(
                        text: row.text,
                        marks: row.marks,
                        kind: row.kind,
                        colorSlot: row.color,
                        checked: row.checked,
                        editable: editable,
                        pendingFocus: pendingFocus,
                        highlight: highlight,
                        baseColor: UIColor(blockTextColor(row.color, colors.isDark)),
                        accent: UIColor(colors.accent),
                        muted: UIColor(colors.textMuted),
                        codeBackground: UIColor(colors.codeBackground),
                        onFocusConsumed: onFocusConsumed,
                        onTextChange: onTextChange,
                        onEnter: onEnter,
                        onFocusChange: { value in focused = value }
                    )
                    .frame(minHeight: 28)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .padding(.leading, 6 + indent)
        .padding(.trailing, 10)
        .background(blockBackgroundColor(row.background, colors.isDark))
    }
}

struct GutterView: View {
    let row: BlockRow
    let numberLabel: String?
    let showHandle: Bool
    let onOpenMenu: () -> Void
    let onToggleChecked: () -> Void
    let onToggleFold: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        ZStack {
            if showHandle {
                Button(action: onOpenMenu) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(colors.textMuted)
                        .rotationEffect(.degrees(90))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("块菜单"))
            } else if row.kind == "todo" {
                Button(action: onToggleChecked) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .fill(row.checked ? colors.accent : Color.clear)
                            .frame(width: 19, height: 19)
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .stroke(row.checked ? colors.accent : colors.borderStrong, lineWidth: 1.5)
                            .frame(width: 19, height: 19)
                        if row.checked {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color.white)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(row.checked ? "标为未完成" : "标为完成"))
            } else if row.kind == "toggle" && row.hasChildren {
                Button(action: onToggleFold) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(colors.textSecondary)
                        .rotationEffect(.degrees(row.folded ? -90 : 0))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(row.folded ? "展开" : "折叠"))
            } else if let numberLabel = numberLabel {
                Text(numberLabel)
                    .font(QuireType.body)
                    .foregroundColor(colors.textSecondary)
            } else {
                let marker = BlockKinds.marker(row.kind)
                if !marker.isEmpty {
                    Text(marker)
                        .font(QuireType.body)
                        .foregroundColor(colors.textSecondary)
                }
            }
        }
        .frame(width: 30)
        .frame(minHeight: 36)
    }
}

struct PlaceholderBodyView: View {
    let row: BlockRow
    let onOpenPage: (Int64) -> Void
    let onOpenUrl: (String) -> Void
    let onOpenMenu: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        let target = row.pageRef ?? row.dbRef ?? row.attachment
        let label = target != nil ? "\(BlockKinds.label(row.kind)) #\(target!)" : BlockKinds.label(row.kind)
        let opensPage = row.pageRef != nil
        let opensUrl = row.kind == "embed" && !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let opens = opensPage || opensUrl

        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(opens ? "\(label)  ›" : label)
                .font(QuireType.ui)
                .foregroundColor(opens ? colors.accentText : colors.textSecondary)
            if !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && row.kind != "page" {
                Text(row.text)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(colors.surfaceHover)
        )
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if opensPage, let ref = row.pageRef {
                onOpenPage(ref)
            } else if opensUrl {
                onOpenUrl(row.text)
            }
        }
        .onLongPressGesture(minimumDuration: 0.4) { onOpenMenu() }
    }
}

// ─── the UITextView behind each textual block ───────────────────────────────

struct BlockTextEditor: UIViewRepresentable {
    let text: String
    let marks: [MarkRow]
    let kind: String
    let colorSlot: Int
    let checked: Bool
    let editable: Bool
    let pendingFocus: Bool
    /// The find bar's current match, already in UTF-16. Selecting it is what
    /// paints it — UIKit's own selection highlight, no attributed run needed.
    let highlight: NSRange?
    let baseColor: UIColor
    let accent: UIColor
    let muted: UIColor
    let codeBackground: UIColor
    let onFocusConsumed: () -> Void
    let onTextChange: (String) -> Void
    let onEnter: () -> Void
    let onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        return Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isEditable = editable
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .next
        view.autocapitalizationType = .sentences
        view.tintColor = accent
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        apply(to: view, coordinator: context.coordinator, force: true)
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        uiView.isEditable = editable
        uiView.tintColor = accent
        if !editable && uiView.isFirstResponder { uiView.resignFirstResponder() }

        let styleKey = "\(kind)|\(colorSlot)|\(checked)|\(baseColor)|\(muted)|\(codeBackground)|\(marks.count)"
        let externalText = uiView.text ?? "" != text
        if externalText || context.coordinator.lastStyleKey != styleKey || context.coordinator.lastMarks != marks {
            apply(to: uiView, coordinator: context.coordinator, force: externalText)
        }

        if pendingFocus && editable && !context.coordinator.focusHandled {
            context.coordinator.focusHandled = true
            DispatchQueue.main.async {
                if !uiView.isFirstResponder { uiView.becomeFirstResponder() }
                onFocusConsumed()
            }
        } else if !pendingFocus {
            context.coordinator.focusHandled = false
        }

        if let highlight = highlight, context.coordinator.lastHighlight != highlight {
            context.coordinator.lastHighlight = highlight
            let length = (uiView.text as NSString).length
            let location = min(highlight.location, length)
            let span = min(highlight.length, max(0, length - location))
            uiView.selectedRange = NSRange(location: location, length: span)
            uiView.scrollRangeToVisible(uiView.selectedRange)
        } else if highlight == nil {
            context.coordinator.lastHighlight = nil
        }
    }

    private func apply(to view: UITextView, coordinator: Coordinator, force: Bool) {
        let font = blockUIFont(kind)
        let base = markedAttributedString(
            text: text,
            marks: marks,
            baseFont: font,
            baseColor: baseColor,
            linkColor: accent,
            codeBackground: codeBackground,
            muted: muted
        )
        let attributed = NSMutableAttributedString(attributedString: base)
        let full = NSRange(location: 0, length: (text as NSString).length)
        if checked && full.length > 0 {
            attributed.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: full)
        }
        if checked {
            attributed.addAttribute(.foregroundColor, value: muted, range: full)
        }
        let selected = view.selectedRange
        if force || view.text != text {
            view.attributedText = attributed
            let length = (view.text as NSString).length
            view.selectedRange = NSRange(location: min(selected.location, length), length: 0)
        } else {
            view.attributedText = attributed
            let length = (view.text as NSString).length
            view.selectedRange = NSRange(location: min(selected.location, length), length: min(selected.length, max(0, length - min(selected.location, length))))
        }
        coordinator.lastMarks = marks
        coordinator.lastStyleKey = "\(kind)|\(colorSlot)|\(checked)|\(baseColor)|\(muted)|\(codeBackground)|\(marks.count)"
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: BlockTextEditor
        var lastMarks: [MarkRow] = []
        var lastStyleKey = ""
        var lastHighlight: NSRange?
        var focusHandled = false

        init(_ parent: BlockTextEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.onTextChange(textView.text ?? "")
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.onFocusChange(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.onFocusChange(false)
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n" {
                parent.onEnter()
                return false
            }
            return true
        }
    }
}
