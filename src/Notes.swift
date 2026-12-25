import SwiftUI
import UIKit

// 收件箱: the note list and the note page. A comment is an ordinary note
// carrying `ref`, so everything here is a projection of the one catalog.

// ─── the two organizers' shared chrome ──────────────────────────────────────

struct SelectionVerb {
    let label: String
    let danger: Bool
    let action: () -> Void

    init(_ label: String, danger: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.danger = danger
        self.action = action
    }
}

struct OrgSelectionBarView: View {
    let count: Int
    let allChosen: Bool
    let onSelectAll: () -> Void
    let onClose: () -> Void
    let verbs: [SelectionVerb]
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(spacing: Spacing.xs) {
            BarIconButton(system: "xmark", label: "退出多选", action: onClose)
            Text("已选 \(count) 项")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(colors.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Spacing.xs)
            Button(allChosen ? "取消全选" : "全选", action: onSelectAll)
                .font(QuireType.ui)
                .foregroundColor(colors.accentText)
                .buttonStyle(.plain)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.sm)
            ForEach(Array(verbs.enumerated()), id: \.offset) { _, verb in
                Button(verb.label, action: verb.action)
                    .font(QuireType.ui)
                    .foregroundColor(verb.danger ? colors.danger : colors.accentText)
                    .buttonStyle(.plain)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, Spacing.sm)
            }
        }
        .padding(.horizontal, Spacing.xs)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(colors.background)
    }
}

struct OrgBarView: View {
    let title: String
    let onOpenDrawer: () -> Void
    let onSearch: () -> Void
    let onSort: () -> Void
    let onMenu: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            BarIconButton(system: "line.3.horizontal", label: "页面列表", action: onOpenDrawer)
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(colors.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Spacing.sm)
            BarIconButton(system: "magnifyingglass", label: "搜索", action: onSearch)
            BarIconButton(system: "arrow.up.arrow.down", label: "排序", action: onSort)
            BarIconButton(system: "ellipsis", label: "更多", action: onMenu)
        }
        .padding(.horizontal, Spacing.xs)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(colors.background)
    }
}

// ─── 收件箱 toolbar ──────────────────────────────────────────────────────────

struct NotesBarView: View {
    @ObservedObject var session: QuireSession
    let onOpenDrawer: () -> Void
    @Environment(\.quireColors) private var colors

    @State private var sortOpen = false
    @State private var menuOpen = false
    @State private var commandsOpen = false

    var body: some View {
        let catalog = session.view?.org ?? .empty
        if session.orgSelecting {
            let hidden = session.pendingDelete.map { $0.isTask ? Set<Int64>() : $0.ids } ?? Set<Int64>()
            let shown = OrgModel.notes(
                catalog: catalog,
                query: session.orgQuery,
                tag: session.orgTag,
                sort: session.orgNoteSort,
                selected: -1,
                exclude: session.orgExcluded
            ).filter { !hidden.contains($0.id) }.map { $0.id }
            let allChosen = !shown.isEmpty && shown.allSatisfy { session.orgSelection.contains($0) }
            OrgSelectionBarView(
                count: session.orgSelection.count,
                allChosen: allChosen,
                onSelectAll: { session.orgSelectAll(shown) },
                onClose: session.orgStopSelecting,
                verbs: [
                    SelectionVerb("复制") {
                        let ids = shown.filter { session.orgSelection.contains($0) }
                        UIPasteboard.general.string = OrgModel.noteCopyText(catalog: catalog, ids: ids)
                    },
                    SelectionVerb("删除", danger: true) {
                        session.orgDeleteSelected(isTask: false)
                    }
                ]
            )
        } else {
            OrgBarView(
                title: session.orgBin ? "回收站" : "笔记",
                onOpenDrawer: onOpenDrawer,
                onSearch: session.toggleOrgSearch,
                onSort: { sortOpen = true },
                onMenu: { menuOpen = true }
            )
            .sheet(isPresented: $sortOpen) {
                OrgSortSheetView(
                    names: OrgModel.noteSortNames,
                    selected: session.orgNoteSort,
                    onPick: { index in
                        session.orgPickNoteSort(index)
                        sortOpen = false
                    },
                    onDismiss: { sortOpen = false }
                )
            }
            .sheet(isPresented: $menuOpen) {
                OrgNotesMenuSheetView(
                    session: session,
                    onDismiss: { menuOpen = false },
                    onCommands: {
                        menuOpen = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { commandsOpen = true }
                    }
                )
            }
            .sheet(isPresented: $commandsOpen) {
                OrgCommandDialogView(isTask: false, session: session) { commandsOpen = false }
            }
        }
    }
}

struct OrgSortSheetView: View {
    let names: [String]
    let selected: Int
    let onPick: (Int) -> Void
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeaderView(label: "排序")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(names.indices, id: \.self) { index in
                        SheetItemView(label: names[index], selected: index == selected) {
                            onPick(index)
                        }
                    }
                }
            }
        }
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
    }
}

struct OrgNotesMenuSheetView: View {
    @ObservedObject var session: QuireSession
    let onDismiss: () -> Void
    let onCommands: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        let catalog = session.view?.org ?? .empty
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if session.orgBin {
                        SheetItemView(label: "清空回收站", danger: true) {
                            onDismiss()
                            session.orgEmptyBin()
                        }
                    } else {
                        SheetItemView(label: "多选") {
                            onDismiss()
                            session.orgBeginSelecting()
                        }
                        SheetItemView(label: "清除过滤") {
                            session.orgClearFilters()
                            session.orgSetQuery("")
                        }
                        SheetItemView(label: "复制全部") {
                            let shown = OrgModel.notes(
                                catalog: catalog,
                                query: session.orgQuery,
                                tag: session.orgTag,
                                sort: session.orgNoteSort,
                                selected: -1,
                                exclude: session.orgExcluded
                            )
                            UIPasteboard.general.string = OrgModel.noteCopyText(catalog: catalog, ids: shown.map { $0.id })
                            onDismiss()
                        }
                        SheetItemView(label: "指令…") { onCommands() }
                    }
                    SheetItemView(label: session.orgBin ? "离开回收站" : "回收站") {
                        onDismiss()
                        session.orgToggleBin()
                    }
                }
            }
        }
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
    }
}

// ─── the note list ───────────────────────────────────────────────────────────

struct NotesPageView: View {
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        let catalog = session.view?.org ?? .empty
        if session.orgNoteSel >= 0 {
            if let note = OrgModel.noteDetail(catalog: catalog, selected: session.orgNoteSel) {
                ScrollView {
                    NoteDetailPageView(row: note, catalog: catalog, session: session)
                        .padding(.bottom, 48)
                }
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear {
                        DispatchQueue.main.async { session.orgCloseNote() }
                    }
            }
        } else {
            listBody(catalog: catalog)
        }
    }

    @ViewBuilder
    private func listBody(catalog: OrgCatalog) -> some View {
        let hidden = session.pendingDelete.map { $0.isTask ? Set<Int64>() : $0.ids } ?? Set<Int64>()
        let rows: [OrgModel.NoteRow] = session.orgBin
            ? OrgModel.binNotes(catalog: catalog, query: session.orgQuery)
            : OrgModel.notes(
                catalog: catalog,
                query: session.orgQuery,
                tag: session.orgTag,
                sort: session.orgNoteSort,
                selected: -1,
                exclude: session.orgExcluded
            ).filter { !hidden.contains($0.id) }
        let lit = session.orgNoteLit

        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                if session.orgSearchOpen {
                    OrgSearchFieldView(
                        value: Binding(
                            get: { session.orgQuery },
                            set: { session.orgSetQuery($0) }
                        ),
                        placeholder: "搜索笔记…",
                        onClose: session.closeOrgSearch
                    )
                }
                if !session.orgBin {
                    OrgTagChipsView(
                        catalog: catalog,
                        selected: session.orgTag,
                        excluded: session.orgExcluded,
                        isTask: false,
                        allLabel: "全部笔记",
                        onPick: session.orgPickTag,
                        onExclude: session.orgToggleTagExcluded
                    )
                    TagFilterBarView(
                        path: session.orgTag,
                        excluded: session.orgExcluded,
                        onUp: session.orgTagUp,
                        onClear: session.orgClearFilters
                    )
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                NoteCardView(
                                    row: row,
                                    preview: { id in OrgModel.parentPreview(catalog: catalog, ref: id) },
                                    onClick: { session.orgMarkNote(row.id) },
                                    onParent: { parent in
                                        session.orgSetQuery("")
                                        session.orgPickTag("")
                                        session.orgSelectNote(parent)
                                    },
                                    onMenu: { session.orgOpenNoteMenu(row.id) },
                                    onTag: { tag in session.orgPickTag(tag) },
                                    selecting: session.orgSelecting,
                                    selected: session.orgSelection.contains(row.id),
                                    lit: row.id == lit,
                                    onSelect: { session.orgToggleSelected(row.id) },
                                    onLongSelect: session.orgBin ? nil : { session.orgStartSelecting(row.id) }
                                )
                                .id(row.id)
                            }
                            if rows.isEmpty {
                                OrgEmptyView(
                                    text: emptyText(),
                                    hint: session.orgBin ? "删除的笔记会先放到这里" : "点右下角 ＋ 新建一条"
                                )
                            }
                        }
                        .padding(.bottom, 96)
                    }
                    .refreshable { session.syncNowAll() }
                    .onChange(of: session.orgScrollToNote) { id in
                        if id >= 0 {
                            if rows.contains(where: { $0.id == id }) {
                                withAnimation { proxy.scrollTo(id, anchor: .center) }
                            }
                            DispatchQueue.main.async { session.consumeOrgScrollToNote() }
                        }
                    }
                }
            }
            QuireFabView(label: "新建笔记", onClick: session.openNoteComposer)
        }
        .sheet(item: Binding(
            get: { session.orgNoteMenu.map { MenuId(id: $0) } },
            set: { if $0 == nil { session.closeNoteMenu() } }
        )) { item in
            if let note = catalog.notes.first(where: { $0.id == item.id }) {
                OrgNoteMenuSheetView(
                    row: OrgModel.noteRow(note, selected: false),
                    session: session,
                    onDismiss: session.closeNoteMenu
                )
            }
        }
    }

    private func emptyText() -> String {
        if session.orgBin {
            return session.orgQuery.isEmpty ? "回收站是空的" : "没有匹配的笔记"
        }
        if !session.orgQuery.isEmpty || !session.orgTag.isEmpty || !session.orgExcluded.isEmpty {
            return "没有匹配的笔记"
        }
        return "还没有笔记"
    }
}

struct NoteCardView: View {
    let row: OrgModel.NoteRow
    let preview: (Int64) -> String?
    let onClick: () -> Void
    let onParent: (Int64) -> Void
    let onMenu: () -> Void
    var onTag: (String) -> Void = { _ in }
    var selecting: Bool = false
    var selected: Bool = false
    var lit: Bool = false
    var onSelect: (() -> Void)? = nil
    var onLongSelect: (() -> Void)? = nil
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.content.isEmpty ? "（空白笔记）" : row.content)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundColor(colors.textPrimary)
                    .lineLimit(8)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let ref = row.ref, let previewText = preview(ref) {
                    ParentPreviewRowView(text: previewText) { onParent(ref) }
                }

                if !row.tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(row.tags, id: \.self) { tag in
                                Button { onTag(tag) } label: {
                                    Text(OrgModel.tagLabel(tag))
                                        .font(.system(size: 13))
                                        .foregroundColor(colors.accentText)
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Text(row.whenText)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if selecting {
                OrgCheckView(checked: selected, size: 22) { onSelect?() }
                    .padding(.top, 2)
            } else {
                HStack(spacing: 0) {
                    if row.pinned {
                        Image(systemName: "star.fill")
                            .font(.system(size: 13))
                            .foregroundColor(colors.accentText)
                            .accessibilityLabel(Text("已置顶"))
                    }
                    Button(action: onMenu) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(colors.textMuted)
                            .rotationEffect(.degrees(90))
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("更多"))
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected || lit ? colors.surfaceSelected : colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected || lit ? colors.accent : colors.plateBorder, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .onTapGesture {
            if selecting { onSelect?() } else { onClick() }
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            if !selecting { onLongSelect?() }
        }
    }
}

struct ParentPreviewRowView: View {
    let text: String
    let onOpen: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Text("↩")
                    .font(QuireType.caption)
                    .foregroundColor(colors.accentText)
                Text(text)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(colors.surfaceSelected)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("查看被引用的笔记"))
    }
}

// ─── the note page ───────────────────────────────────────────────────────────

struct NoteDetailBarView: View {
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        let catalog = session.view?.org ?? .empty
        let row = OrgModel.noteDetail(catalog: catalog, selected: session.orgNoteSel)
        HStack(spacing: Spacing.xxs) {
            BarIconButton(
                system: "chevron.left",
                label: "返回",
                action: {
                    if session.orgNoteEditing { session.orgCancelNoteEdit() } else { session.orgCloseNote() }
                }
            )
            Text(row?.ref != nil ? "评论" : "笔记")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(colors.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Spacing.sm)
            if session.orgNoteEditing {
                Button("取消", action: session.orgCancelNoteEdit)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textSecondary)
                    .buttonStyle(.plain)
                    .padding(.horizontal, Spacing.xs)
                Button("完成", action: session.orgCommitNoteEdit)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(colors.accentText)
                    .buttonStyle(.plain)
                    .padding(.horizontal, Spacing.xs)
            } else {
                Button("编辑", action: session.orgBeginNoteEdit)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(colors.accentText)
                    .buttonStyle(.plain)
                    .padding(.horizontal, Spacing.xs)
                if let note = row {
                    Menu {
                        Button(note.pinned ? "取消置顶" : "置顶") {
                            session.orgToggleNotePinned(note.id, pinned: !note.pinned)
                        }
                        Button("详细信息") {
                            session.orgOpenNoteDetails()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundColor(colors.textSecondary)
                            .rotationEffect(.degrees(90))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.xs)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(colors.background)
    }
}

struct NoteDetailPageView: View {
    let row: OrgModel.NoteRow
    let catalog: OrgCatalog
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        let note = catalog.notes.first(where: { $0.id == row.id })
        let comments = OrgModel.comments(catalog: catalog, noteId: row.id)

        VStack(alignment: .leading, spacing: Spacing.md) {
            if let ref = row.ref, let previewText = OrgModel.parentPreview(catalog: catalog, ref: ref) {
                ParentPreviewRowView(text: previewText) {
                    session.orgSelectNote(ref)
                }
            }

            NoteMetaBlockView(
                created: note?.created,
                edited: note?.edited,
                pinned: row.pinned,
                length: ((note?.body.isEmpty == false ? note?.body : note?.title) ?? "").count
            )

            if session.orgNoteEditing {
                NoteBodyEditorView(row: row, session: session)
            } else {
                NoteBodyPlateView(row: row, onEdit: session.orgBeginNoteEdit)
            }

            NoteCommentsSectionView(
                parent: row.id,
                comments: comments,
                session: session
            )
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .sheet(isPresented: Binding(
            get: { session.orgNoteDetailsOpen },
            set: { if !$0 { session.orgCloseNoteDetails() } }
        )) {
            NoteDetailsSheetView(row: row, catalog: catalog) {
                session.orgCloseNoteDetails()
            }
        }
    }
}

struct NoteMetaBlockView: View {
    let created: Int64?
    let edited: Int64?
    let pinned: Bool
    let length: Int
    @Environment(\.quireColors) private var colors

    var body: some View {
        let born = created != nil && edited != nil && created != edited
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.sm) {
                Text("修改")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                    .lineLimit(1)
                Text(instant(edited))
                    .font(QuireType.ui)
                    .foregroundColor(colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: Spacing.xs)
                if pinned {
                    Text("置顶")
                        .font(QuireType.caption)
                        .foregroundColor(colors.accentText)
                        .lineLimit(1)
                }
                Text("\(length) 字")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                    .lineLimit(1)
            }
            if born {
                HStack(spacing: Spacing.sm) {
                    Text("创建")
                        .font(QuireType.caption)
                        .foregroundColor(colors.textMuted)
                        .lineLimit(1)
                    Text(instant(created))
                        .font(QuireType.ui)
                        .foregroundColor(colors.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

struct NoteBodyPlateView: View {
    let row: OrgModel.NoteRow
    let onEdit: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        let empty = row.content.isEmpty
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(row.content.isEmpty ? "（空白笔记）" : row.content)
                .font(QuireType.body)
                .foregroundColor(empty ? colors.textMuted : colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            if !row.tags.isEmpty {
                Rectangle()
                    .fill(colors.divider)
                    .frame(height: 1)
                Text(row.tags.map { OrgModel.tagLabel($0) }.joined(separator: "  "))
                    .font(.system(size: 13))
                    .foregroundColor(colors.accentText)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .fill(colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(colors.plateBorder, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onEdit() }
    }
}

struct NoteBodyEditorView: View {
    let row: OrgModel.NoteRow
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors
    @State private var field = PlainTextState(text: "", start: 0, end: 0)
    @State private var opened = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            PlainTextArea(
                state: $field,
                font: UIFont.systemFont(ofSize: 16),
                textColor: UIColor(colors.textPrimary),
                accent: UIColor(colors.accent),
                editable: true,
                autoFocus: true,
                onSubmit: nil,
                minHeight: 160
            )
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .frame(minHeight: 160, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .fill(colors.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .stroke(colors.plateBorder, lineWidth: 1)
            )
            MarkdownToolbarView(state: $field)
        }
        .onAppear {
            if !opened {
                opened = true
                let text = session.orgNoteEditDraft
                let len = (text as NSString).length
                field = PlainTextState(text: text, start: len, end: len)
            }
        }
        .onChange(of: field.text) { value in
            session.orgSetNoteEditDraft(value)
        }
    }
}

struct NoteCommentsSectionView: View {
    let parent: Int64
    let comments: [OrgModel.NoteRow]
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Rectangle()
                .fill(colors.divider)
                .frame(height: 1)
                .padding(.bottom, Spacing.xxs)
            HStack {
                Text("评论 \(comments.count)")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                Spacer()
                Button("＋ 评论") {
                    session.openCommentComposer(parent)
                }
                .font(QuireType.ui)
                .foregroundColor(colors.accentText)
                .buttonStyle(.plain)
                .padding(.vertical, Spacing.xs)
            }
            .frame(minHeight: 40)

            if comments.isEmpty {
                Text("还没有评论")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
            }

            ForEach(comments) { comment in
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(comment.content.isEmpty ? "（空白评论）" : comment.content)
                            .font(QuireType.ui)
                            .foregroundColor(colors.textPrimary)
                            .lineLimit(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(comment.whenText)
                            .font(QuireType.caption)
                            .foregroundColor(colors.textMuted)
                    }
                    Button {
                        session.orgDeleteNote(comment.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14))
                            .foregroundColor(colors.textMuted)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("删除评论"))
                }
                .padding(.leading, Spacing.md)
                .padding(.trailing, Spacing.xs)
                .padding(.vertical, Spacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(colors.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(colors.plateBorder, lineWidth: 1)
                )
                .contentShape(Rectangle())
                .onTapGesture { session.orgSelectNote(comment.id) }
            }
        }
    }
}

struct NoteDetailsSheetView: View {
    let row: OrgModel.NoteRow
    let catalog: OrgCatalog
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        let note = catalog.notes.first(where: { $0.id == row.id })
        let bodyText = (note?.body.isEmpty == false ? note?.body : note?.title) ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeaderView(label: row.ref != nil ? "评论详细信息" : "详细信息")
                detailRow("编号", String(row.id))
                detailRow("创建", instant(note?.created))
                detailRow("修改", instant(note?.edited))
                detailRow(
                    "标签",
                    row.tags.isEmpty ? "无" : row.tags.map { OrgModel.tagLabel($0) }.joined(separator: " ")
                )
                detailRow("长度", "\(bodyText.count) 字")
                detailRow("置顶", row.pinned ? "是" : "否")
                detailRow("引用", row.ref.map { String($0) } ?? "无")
                detailRow("评论", String(OrgModel.commentCount(catalog: catalog, noteId: row.id)))
                Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                Text("没有历史版本：资料库只保存当前这一份，撤销可以回退编辑，但没有按时间恢复的版本。")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                    .padding(.horizontal, Spacing.xl)
                    .padding(.vertical, 6)
            }
            .padding(.bottom, Spacing.md)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Text(label)
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(QuireType.ui)
                .foregroundColor(colors.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, 7)
    }
}

// ─── note menu and command dialog ───────────────────────────────────────────

struct OrgNoteMenuSheetView: View {
    let row: OrgModel.NoteRow
    @ObservedObject var session: QuireSession
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        let catalog = session.view?.org ?? .empty
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if row.binned {
                        SheetItemView(label: "恢复") {
                            onDismiss()
                            session.orgRestore(row.id)
                        }
                        Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                        SheetItemView(label: "彻底删除", danger: true) {
                            onDismiss()
                            session.orgPurge(row.id)
                        }
                    } else {
                        SheetItemView(label: "复制内容") {
                            UIPasteboard.general.string = OrgModel.noteCopyText(catalog: catalog, ids: [row.id])
                            onDismiss()
                        }
                        SheetItemView(label: row.pinned ? "取消置顶" : "置顶") {
                            session.orgToggleNotePinned(row.id, pinned: !row.pinned)
                            onDismiss()
                        }
                        SheetItemView(label: "转为待办") {
                            onDismiss()
                            session.orgConvertToTask(row.id)
                        }
                        Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                        SheetItemView(label: "删除", danger: true) {
                            onDismiss()
                            session.orgDeleteNote(row.id)
                        }
                    }
                }
            }
        }
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
    }
}

struct OrgCommandDialogView: View {
    let isTask: Bool
    @ObservedObject var session: QuireSession
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(isTask ? "任务指令" : "笔记指令")
                .font(QuireType.h3)
                .foregroundColor(colors.textPrimary)
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("{\"operations\":[…]} ")
                        .font(QuireType.caption)
                        .foregroundColor(colors.textMuted)
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.sm)
                }
                TextEditor(text: $text)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textPrimary)
                    .tint(colors.accent)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 140)
                    .padding(Spacing.xs)
            }
            .background(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(colors.borderStrong, lineWidth: 1)
            )
            Text("粘贴 AI 返回的 operations。整批作为一步撤销。")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
            HStack(spacing: Spacing.sm) {
                Button("复制示例") {
                    UIPasteboard.general.string = isTask ? taskCommandExample : noteCommandExample
                }
                .font(QuireType.ui)
                .foregroundColor(colors.accentText)
                .buttonStyle(.plain)
                Spacer()
                Button("取消", action: onDismiss)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textSecondary)
                    .buttonStyle(.plain)
                Button("应用") {
                    session.orgRunCommands(isTask: isTask, json: text)
                    onDismiss()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? colors.textMuted : colors.accentText)
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Spacing.xl)
        .background(colors.surface.ignoresSafeArea())
    }
}

let noteCommandExample = """
{
  "operations": [
    {"action": "create", "title": "新笔记", "content": "正文 #项目/工作", "tags": ["项目/工作"]},
    {"action": "update", "uuid": "在此填笔记ID", "title": "改后标题", "content": "改后的正文", "tags": ["项目"]},
    {"action": "add_tags", "uuid": "在此填笔记ID", "tags": ["重要", "待办"]},
    {"action": "remove_tags", "uuid": "在此填笔记ID", "tags": ["待办"]},
    {"action": "set_tags", "uuid": "在此填笔记ID", "tags": ["项目/工作", "重要"]},
    {"action": "comment", "uuid": "在此填笔记ID", "content": "给这条笔记加一条评论"},
    {"action": "delete", "uuid": "在此填笔记ID"}
  ]
}
"""

let taskCommandExample = """
{
  "operations": [
    {"action": "create", "title": "新任务", "content": "备注", "tags": ["项目/工作"], "priority": 2, "due_date": "2026-10-01T00:00:00Z", "list_id": 0},
    {"action": "update", "uuid": "在此填任务ID", "title": "改后标题", "content": "改后备注"},
    {"action": "add_tags", "uuid": "在此填任务ID", "tags": ["重要"]},
    {"action": "remove_tags", "uuid": "在此填任务ID", "tags": ["重要"]},
    {"action": "set_tags", "uuid": "在此填任务ID", "tags": ["项目/工作", "重要"]},
    {"action": "set_completed", "uuid": "在此填任务ID", "completed": true},
    {"action": "move", "uuid": "在此填任务ID", "list_name": "工作"},
    {"action": "set_priority", "uuid": "在此填任务ID", "priority": 3},
    {"action": "set_due", "uuid": "在此填任务ID", "due_date": "2026-10-01T00:00:00Z"},
    {"action": "set_due", "uuid": "在此填任务ID", "clear_due": true},
    {"action": "add_subtask", "uuid": "在此填任务ID", "title": "子任务 1"},
    {"action": "set_subtask", "uuid": "在此填任务ID", "subtask_id": 1, "completed": true},
    {"action": "remove_subtask", "uuid": "在此填任务ID", "subtask_id": 1},
    {"action": "comment", "uuid": "在此填任务ID", "content": "追加到任务备注的评论"},
    {"action": "delete", "uuid": "在此填任务ID"}
  ]
}
"""

// ─── tag chips and the filter bar ───────────────────────────────────────────

struct OrgTagChipsView: View {
    let catalog: OrgCatalog
    let selected: String
    let excluded: Set<String>
    let isTask: Bool
    let allLabel: String?
    let onPick: (String) -> Void
    let onExclude: (String) -> Void

    var body: some View {
        let chips = OrgModel.tagChips(catalog: catalog, path: selected, isTask: isTask)
        if !chips.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.xxs) {
                    if let allLabel = allLabel, selected.isEmpty {
                        OrgChipView(label: allLabel, selected: true) { onPick("") }
                    }
                    ForEach(chips) { chip in
                        let segments = OrgModel.tagSegments(chip.name)
                        OrgChipView(
                            label: "#\(segments.last ?? chip.name) \(chip.count)",
                            excluded: excluded.contains(chip.name),
                            onExcludeToggle: { onExclude(chip.name) },
                            onClick: { onPick(chip.name) }
                        )
                    }
                }
                .padding(.horizontal, Spacing.sm)
            }
            .frame(height: 38)
        }
    }
}

struct TagFilterBarView: View {
    let path: String
    let excluded: Set<String>
    let onUp: () -> Void
    let onClear: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        if !path.isEmpty || !excluded.isEmpty {
            let parent = OrgModel.tagParentPath(path)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Button(action: onUp) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(parent != nil ? colors.accentText : Color.clear)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(parent == nil)
                    .accessibilityLabel(Text("返回上级标签"))
                    Text(path.isEmpty ? "标签" : OrgModel.tagBreadcrumb(path))
                        .font(.system(size: 13))
                        .foregroundColor(path.isEmpty ? colors.textMuted : colors.accentText)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: onClear) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(colors.textSecondary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("清除筛选"))
                }
                .frame(height: 36)
                .padding(.trailing, Spacing.xs)
                if !excluded.isEmpty {
                    Text(OrgModel.excludedLabel(excluded))
                        .font(.system(size: 13))
                        .foregroundColor(colors.danger)
                        .lineLimit(1)
                        .padding(.leading, 40)
                        .padding(.trailing, Spacing.md)
                        .padding(.bottom, Spacing.xs)
                }
            }
        }
    }
}
