import SwiftUI
import UIKit

// The floating capture window: a multi-line field, the markdown toolbar, tag
// suggestions, and ➤. It is an overlay, not a sheet, so the keyboard can come up
// with it on the frame it appears; nothing commits until ➤.

struct PlainTextState {
    var text: String
    var start: Int
    var end: Int
}

/// A UITextView behind SwiftUI, with its selection exposed so the markdown keys
/// act on what is selected rather than on the end of the draft.
struct PlainTextArea: UIViewRepresentable {
    @Binding var state: PlainTextState
    let font: UIFont
    let textColor: UIColor
    let accent: UIColor
    let editable: Bool
    let autoFocus: Bool
    var onSubmit: (() -> Void)? = nil
    var minHeight: CGFloat = 36

    func makeCoordinator() -> Coordinator {
        return Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.tintColor = accent
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.font = font
        view.textColor = textColor
        view.text = state.text
        view.isEditable = editable
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        uiView.font = font
        uiView.textColor = textColor
        uiView.tintColor = accent
        uiView.isEditable = editable

        if uiView.text != state.text {
            uiView.text = state.text
            let length = (state.text as NSString).length
            let start = min(max(state.start, 0), length)
            let end = min(max(state.end, start), length)
            uiView.selectedRange = NSRange(location: start, length: end - start)
        }

        if autoFocus && !context.coordinator.didAutoFocus {
            context.coordinator.didAutoFocus = true
            DispatchQueue.main.async {
                if !uiView.isFirstResponder { uiView.becomeFirstResponder() }
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PlainTextArea
        var didAutoFocus = false

        init(_ parent: PlainTextArea) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            let range = textView.selectedRange
            parent.state = PlainTextState(
                text: textView.text ?? "",
                start: range.location,
                end: range.location + range.length
            )
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            let current = parent.state
            if current.start != range.location || current.end != range.location + range.length {
                parent.state = PlainTextState(
                    text: current.text,
                    start: range.location,
                    end: range.location + range.length
                )
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if let submit = parent.onSubmit, text == "\n" {
                submit()
                return false
            }
            return true
        }
    }
}

// ─── capture overlay ───────────────────────────────────────────────────────

struct CaptureOverlayView: View {
    @ObservedObject var session: QuireSession
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    @State private var field = PlainTextState(text: "", start: 0, end: 0)
    @State private var opened = false

    var body: some View {
        let target = session.orgCompose
        let catalog = session.view?.org ?? .empty
        let suggestions = tagSuggestions(text: field.text, caret: field.start, catalog: catalog)

        ZStack(alignment: .bottom) {
            colors.background.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 0) {
                if !suggestions.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(suggestions, id: \.self) { tag in
                                Button {
                                    field = applyTagSuggestion(field, tag: tag)
                                } label: {
                                    Text("#\(tag)")
                                        .font(QuireType.ui)
                                        .foregroundColor(colors.accentText)
                                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                        .padding(.horizontal, Spacing.md)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                    .padding(.horizontal, Spacing.sm)
                }

                ZStack(alignment: .topLeading) {
                    if field.text.isEmpty {
                        Text(placeholder(for: target))
                            .font(QuireType.body)
                            .foregroundColor(colors.textMuted)
                            .padding(.horizontal, Spacing.md)
                            .padding(.vertical, Spacing.sm)
                    }
                    PlainTextArea(
                        state: $field,
                        font: UIFont.systemFont(ofSize: 16),
                        textColor: UIColor(colors.textPrimary),
                        accent: UIColor(colors.accent),
                        editable: true,
                        autoFocus: true,
                        onSubmit: nil,
                        minHeight: 88
                    )
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, Spacing.sm)
                }
                .frame(minHeight: 88)
                .background(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(colors.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(colors.cardBorder, lineWidth: 1)
                )
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)

                HStack(spacing: 0) {
                    MarkdownToolbarView(state: $field)
                    Spacer(minLength: 0)
                    Button(action: send) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(colors.background)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(colors.accent))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(target == .newTask ? "添加任务" : "发送"))
                }
                .padding(.trailing, Spacing.md)
            }
            .background(
                colors.background
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .ignoresSafeArea(edges: .bottom)
            )
            .padding(.bottom, Spacing.sm)
        }
        .onAppear {
            if !opened {
                opened = true
                let len = (session.orgDraft as NSString).length
                field = PlainTextState(text: session.orgDraft, start: len, end: len)
            }
        }
        .onChange(of: field.text) { value in
            session.orgSetDraft(value)
        }
        .onChange(of: session.orgCompose) { compose in
            guard compose != .closed else { return }
            let text = session.orgDraft
            let len = (text as NSString).length
            field = PlainTextState(text: text, start: len, end: len)
        }
    }

    private func placeholder(for target: QuireSession.Compose) -> String {
        switch target {
        case .newTask: return "添加任务…  输入 # 打标签"
        case .comment(_): return "回复…  使用 #标签 标记"
        default: return "记录点什么… 使用 #标签 标记"
        }
    }

    private func send() {
        let text = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return }
        switch session.orgCompose {
        case .newNote:
            session.orgAddNote(text)
            session.stageFlash("已发送 · 笔记已保存到列表")
        case .newTask:
            session.orgComposeTask(text)
            session.stageFlash("已发送 · 任务已添加")
        case .comment(let parent):
            session.orgComment(parent, body: text)
            session.stageFlash("已发送 · 评论已添加")
        case .closed:
            break
        }
        session.orgClearDraft()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        onDismiss()
    }
}

// ─── the markdown toolbar ───────────────────────────────────────────────────

struct MarkdownToolbarView: View {
    @Binding var state: PlainTextState
    @Environment(\.quireColors) private var colors

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                toolKey("#", description: "井号", size: 17, bold: true) {
                    apply(MarkdownText.insert(text: state.text, start: state.start, end: state.end, what: "#"))
                }
                toolKey("B", description: "加粗", size: 16, bold: true) {
                    apply(MarkdownText.toggleWrap(text: state.text, start: state.start, end: state.end, marker: "**"))
                }
                toolKey("/", description: "斜杠", size: 18, bold: false) {
                    apply(MarkdownText.insert(text: state.text, start: state.start, end: state.end, what: "/"))
                }
                toolKey("•", description: "无序列表", size: 18, bold: false) {
                    apply(MarkdownText.toggleBullet(text: state.text, start: state.start, end: state.end))
                }
                toolKey("1.", description: "有序列表", size: 15, bold: false) {
                    apply(MarkdownText.toggleOrdered(text: state.text, start: state.start, end: state.end))
                }
            }
            .padding(.leading, Spacing.md)
        }
    }

    private func apply(_ edit: MarkdownText.Edit) {
        state = PlainTextState(text: edit.text, start: edit.start, end: edit.end)
    }

    private func toolKey(_ label: String, description: String, size: CGFloat, bold: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: size, weight: bold ? .bold : .regular))
                .foregroundColor(colors.textMuted)
                .frame(width: 42, height: 38)
                .padding(.trailing, Spacing.xs)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(description))
    }
}

// ─── tag suggestions ─────────────────────────────────────────────────────────

/// The tags the caret is currently inside a `#token` of, most recently used
/// first. Empty unless the caret sits in a token with no space or second `#`
/// after the last one.
func tagSuggestions(text: String, caret: Int, catalog: OrgCatalog) -> [String] {
    let ns = text as NSString
    let position = min(max(caret, 0), ns.length)
    if position == 0 { return [] }
    let before = ns.substring(to: position)
    let hashRange = (before as NSString).range(of: "#", options: .backwards)
    if hashRange.location == NSNotFound { return [] }
    let hash = hashRange.location
    let typed = ns.substring(with: NSRange(location: hash + 1, length: position - hash - 1))
    if typed.contains(" ") || typed.contains("#") || typed.contains("\n") { return [] }

    let prefix = typed.lowercased()
    var recency: [String: Int64] = [:]
    for note in catalog.notes where note.deletedAt == nil {
        for tag in note.tags {
            recency[tag] = max(recency[tag] ?? 0, note.edited)
        }
    }
    for task in catalog.tasks where task.deletedAt == nil {
        for tag in task.tags {
            recency[tag] = max(recency[tag] ?? 0, task.edited)
        }
    }
    return recency
        .filter { prefix.isEmpty || $0.key.lowercased().hasPrefix(prefix) }
        .sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            return a.key < b.key
        }
        .map { $0.key }
        .prefix(5)
        .map { $0 }
}

/// Replace the half-typed token with the chosen tag and leave a space after it.
func applyTagSuggestion(_ state: PlainTextState, tag: String) -> PlainTextState {
    let ns = state.text as NSString
    let caret = min(max(state.start, 0), ns.length)
    let before = ns.substring(to: caret)
    let found = (before as NSString).range(of: "#", options: .backwards)
    if found.location != NSNotFound {
        let hash = found.location
        let out = ns.substring(to: hash) + "#\(tag) " + ns.substring(from: caret)
        let position = hash + tag.utf16.count + 2
        return PlainTextState(text: out, start: position, end: position)
    }
    let out = ns.substring(to: caret) + "#\(tag) " + ns.substring(from: caret)
    let position = caret + tag.utf16.count + 2
    return PlainTextState(text: out, start: position, end: position)
}
