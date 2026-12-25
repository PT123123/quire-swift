import SwiftUI
import UIKit

// 任务: the list, the board, the task form, and the sheets behind the overflow.

func organizerInDetail(_ session: QuireSession) -> Bool {
    return session.orgTab == ORG_TAB_TASKS && session.orgTaskSel >= 0
}

// ─── toolbar ─────────────────────────────────────────────────────────────────

struct TasksBarView: View {
    @ObservedObject var session: QuireSession
    let onOpenDrawer: () -> Void
    @Environment(\.quireColors) private var colors

    @State private var sortOpen = false
    @State private var menuOpen = false
    @State private var commandsOpen = false

    var body: some View {
        let catalog = session.view?.org ?? .empty
        if session.orgSelecting {
            let dates = OrgModel.Dates.now()
            let hidden = session.pendingDelete.map { $0.isTask ? $0.ids : Set<Int64>() } ?? Set<Int64>()
            let shown = OrgModel.tasks(
                catalog: catalog,
                view: session.orgView,
                list: session.orgList,
                query: session.orgQuery,
                sort: session.orgTaskSort,
                selected: -1,
                showDone: session.orgShowDone,
                dates: dates,
                tag: session.orgTag,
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
                        UIPasteboard.general.string = OrgModel.taskCopyText(catalog: catalog, ids: ids)
                    },
                    SelectionVerb("完成") { session.orgCompleteSelected(done: true) },
                    SelectionVerb("删除", danger: true) { session.orgDeleteSelected(isTask: true) }
                ]
            )
        } else if organizerInDetail(session) {
            HStack(spacing: Spacing.xxs) {
                BarIconButton(system: "chevron.left", label: "返回") {
                    session.orgSelectRow(-1)
                }
                Text("任务")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: Spacing.sm)
                BarIconButton(system: "line.3.horizontal", label: "页面列表", action: onOpenDrawer)
            }
            .padding(.horizontal, Spacing.xs)
            .frame(height: 52)
            .frame(maxWidth: .infinity)
            .background(colors.background)
        } else {
            OrgBarView(
                title: session.orgBin ? "回收站" : "任务",
                onOpenDrawer: onOpenDrawer,
                onSearch: session.toggleOrgSearch,
                onSort: { sortOpen = true },
                onMenu: { menuOpen = true }
            )
            .sheet(isPresented: $sortOpen) {
                OrgSortSheetView(
                    names: OrgModel.taskSortNames,
                    selected: session.orgTaskSort,
                    onPick: { index in
                        session.orgPickTaskSort(index)
                        sortOpen = false
                    },
                    onDismiss: { sortOpen = false }
                )
            }
            .sheet(isPresented: $menuOpen) {
                OrgTasksMenuSheetView(
                    session: session,
                    onDismiss: { menuOpen = false },
                    onCommands: {
                        menuOpen = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { commandsOpen = true }
                    }
                )
            }
            .sheet(isPresented: $commandsOpen) {
                OrgCommandDialogView(isTask: true, session: session) { commandsOpen = false }
            }
        }
    }
}

// ─── the tasks page ──────────────────────────────────────────────────────────

struct TasksPageView: View {
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors
    @State private var moveFor: Int64?

    var body: some View {
        let catalog = session.view?.org ?? .empty
        let dates = OrgModel.Dates.now()
        if organizerInDetail(session) {
            if let row = OrgModel.taskDetail(catalog: catalog, selected: session.orgTaskSel, dates: dates) {
                ScrollView {
                    TaskDetailView(row: row, catalog: catalog, dates: dates, session: session)
                        .padding(.bottom, 48)
                }
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear {
                        DispatchQueue.main.async { session.orgSelectRow(-1) }
                    }
            }
        } else {
            listBody(catalog: catalog, dates: dates)
        }
    }

    @ViewBuilder
    private func listBody(catalog: OrgCatalog, dates: OrgModel.Dates) -> some View {
        let hidden = session.pendingDelete.map { $0.isTask ? $0.ids : Set<Int64>() } ?? Set<Int64>()
        let rows: [OrgModel.TaskRow] = session.orgBin
            ? OrgModel.binTasks(catalog: catalog, dates: dates, query: session.orgQuery, selected: session.orgTaskSel)
            : OrgModel.tasks(
                catalog: catalog,
                view: session.orgView,
                list: session.orgList,
                query: session.orgQuery,
                sort: session.orgTaskSort,
                selected: session.orgTaskSel,
                showDone: session.orgShowDone,
                dates: dates,
                tag: session.orgTag,
                exclude: session.orgExcluded
            ).filter { !hidden.contains($0.id) }
        let board = session.orgMode == 1
        let progress = OrgModel.progress(catalog: catalog)

        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                if session.orgSearchOpen {
                    OrgSearchFieldView(
                        value: Binding(
                            get: { session.orgQuery },
                            set: { session.orgSetQuery($0) }
                        ),
                        placeholder: "搜索任务…",
                        onClose: session.closeOrgSearch
                    )
                }
                if !session.orgBin {
                    SmartChipsView(catalog: catalog, dates: dates, session: session)
                    ListChipsView(catalog: catalog, session: session)
                    if !board {
                        OrgTagChipsView(
                            catalog: catalog,
                            selected: session.orgTag,
                            excluded: session.orgExcluded,
                            isTask: true,
                            allLabel: nil,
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
                }

                if board && !session.orgBin {
                    BoardPaneView(catalog: catalog, dates: dates, session: session, hidden: hidden)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                TaskRowView(
                                    row: row,
                                    today: dates.today,
                                    onToggle: { session.orgToggleTaskDone(row.id, done: !row.done) },
                                    onClick: { session.orgSelectTask(row.id) },
                                    onMenu: { session.orgOpenTaskMenu(row.id) },
                                    onTag: { tag in session.orgPickTag(tag) },
                                    selecting: session.orgSelecting,
                                    selected: session.orgSelection.contains(row.id),
                                    onSelect: { session.orgToggleSelected(row.id) },
                                    onLongSelect: (board || session.orgBin) ? nil : { session.orgStartSelecting(row.id) }
                                )
                            }
                            if rows.isEmpty {
                                OrgEmptyView(
                                    text: emptyText(),
                                    hint: session.orgBin ? "删除的任务会先放到这里" : "点右下角 ＋ 添加任务"
                                )
                            }
                        }
                        .padding(.bottom, 88)
                    }
                    .refreshable { session.syncNowAll() }
                    if !session.orgBin {
                        TaskProgressFooterView(
                            done: progress.0,
                            total: progress.1,
                            showDone: session.orgShowDone,
                            onToggleShowDone: session.orgToggleShowDone
                        )
                    }
                }
            }
            QuireFabView(label: "添加任务", onClick: session.openTaskComposer)
        }
        .sheet(item: Binding(
            get: { session.orgTaskMenu.map { MenuId(id: $0) } },
            set: { if $0 == nil { session.closeTaskMenu() } }
        )) { item in
            if let task = catalog.tasks.first(where: { $0.id == item.id }) {
                OrgTaskMenuSheetView(
                    row: OrgModel.taskRow(catalog, task, dates, selected: false),
                    catalog: catalog,
                    onDismiss: session.closeTaskMenu,
                    onMove: {
                        session.closeTaskMenu()
                        let target = task.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            moveFor = target
                        }
                    },
                    session: session
                )
            }
        }
        .sheet(item: Binding(
            get: { moveFor.map { MenuId(id: $0) } },
            set: { moveFor = $0?.id }
        )) { item in
            if let task = catalog.tasks.first(where: { $0.id == item.id }) {
                OrgMoveSheetView(
                    row: OrgModel.taskRow(catalog, task, dates, selected: false),
                    catalog: catalog,
                    onPick: { list in session.orgMoveTask(task.id, list: list) },
                    onDismiss: { moveFor = nil }
                )
            }
        }
    }

    private func emptyText() -> String {
        if session.orgBin {
            return session.orgQuery.isEmpty ? "回收站是空的" : "没有匹配的任务"
        }
        if !session.orgQuery.isEmpty || !session.orgTag.isEmpty || !session.orgExcluded.isEmpty {
            return "没有匹配的任务"
        }
        return "暂无任务"
    }
}

struct SmartChipsView: View {
    let catalog: OrgCatalog
    let dates: OrgModel.Dates
    @ObservedObject var session: QuireSession

    var body: some View {
        let counts = OrgModel.smartCounts(catalog: catalog, query: session.orgQuery, dates: dates)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xxs) {
                ForEach(OrgModel.smartNames.indices, id: \.self) { index in
                    OrgChipView(
                        label: "\(OrgModel.smartNames[index]) \(index < counts.count ? counts[index] : 0)",
                        selected: session.orgList < 0 && session.orgView == index
                    ) {
                        session.orgPickView(index)
                    }
                }
            }
            .padding(.horizontal, Spacing.sm)
        }
        .frame(height: 38)
    }
}

struct ListChipsView: View {
    let catalog: OrgCatalog
    @ObservedObject var session: QuireSession
    @State private var menuFor: Int64?
    @State private var creating = false

    var body: some View {
        let chips = OrgModel.listChips(catalog: catalog, view: session.orgView, list: session.orgList)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xxs) {
                ForEach(chips) { chip in
                    OrgChipView(
                        label: chip.count > 0 ? "\(chip.name) \(chip.count)" : chip.name,
                        selected: session.orgList >= 0 ? session.orgList == chip.id : chip.smart,
                        colorSlot: chip.smart ? nil : chip.color,
                        onLongClick: chip.smart ? nil : { menuFor = chip.id },
                        onClick: { session.orgPickList(chip.id) }
                    )
                }
                OrgChipView(label: "＋ 新建清单", accent: true) { creating = true }
            }
            .padding(.horizontal, Spacing.sm)
        }
        .frame(height: 38)
        .sheet(item: Binding(
            get: { menuFor.map { MenuId(id: $0) } },
            set: { menuFor = $0?.id }
        )) { item in
            if let chip = chips.first(where: { $0.id == item.id }) {
                OrgListMenuSheetView(chip: chip, session: session) { menuFor = nil }
            }
        }
        .sheet(isPresented: $creating) {
            OrgTextDialogView(
                title: "新建清单",
                initial: "",
                placeholder: "清单名字",
                onDismiss: { creating = false },
                onConfirm: { name in
                    session.orgCreateList(name: name)
                    creating = false
                }
            )
        }
    }
}

struct TaskProgressFooterView: View {
    let done: Int
    let total: Int
    let showDone: Bool
    let onToggleShowDone: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        let share: CGFloat = total == 0 ? 0 : CGFloat(done) / CGFloat(total)
        VStack(spacing: Spacing.xs) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(colors.border)
                    Capsule()
                        .fill(colors.accent)
                        .frame(width: geo.size.width * share)
                }
            }
            .frame(height: 4)
            .padding(.trailing, Spacing.sm)
            HStack {
                Text("已完成 \(done) / \(total)")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                Spacer()
                OrgChipView(
                    label: showDone ? "隐藏已完成 (\(done))" : "显示已完成 (\(done))",
                    selected: showDone,
                    small: true
                ) { onToggleShowDone() }
                Spacer().frame(width: 88)
            }
        }
        .padding(.leading, Spacing.lg)
        .padding(.trailing, Spacing.sm)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

// ─── the board ───────────────────────────────────────────────────────────────

struct BoardPaneView: View {
    let catalog: OrgCatalog
    let dates: OrgModel.Dates
    @ObservedObject var session: QuireSession
    let hidden: Set<Int64>

    var body: some View {
        let columns = OrgModel.board(catalog: catalog, query: session.orgQuery, sort: session.orgTaskSort, dates: dates)
            .map { column -> OrgModel.Column in
                let cards = column.cards.filter { !hidden.contains($0.id) }
                return OrgModel.Column(id: column.id, name: column.name, color: column.color, count: cards.count, cards: cards)
            }
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Spacing.sm) {
                    ForEach(columns) { column in
                        BoardColumnView(
                            column: column,
                            today: dates.today,
                            session: session
                        )
                        .frame(width: 230, height: max(200, geo.size.height - Spacing.lg))
                    }
                    Spacer().frame(width: Spacing.md)
                }
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
            }
        }
    }
}

struct BoardColumnView: View {
    let column: OrgModel.Column
    let today: String
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Circle()
                    .fill(blockTextColor(column.color, colors.isDark))
                    .frame(width: 8, height: 8)
                Text(column.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(colors.textPrimary)
                    .lineLimit(1)
                Text("\(column.count)")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                Spacer(minLength: 0)
            }
            .frame(height: 26)

            ScrollView {
                LazyVStack(spacing: Spacing.sm) {
                    ForEach(column.cards) { card in
                        OrgCardView(
                            title: card.title,
                            tags: card.tags,
                            priority: card.priority,
                            dueLabel: card.dueLabel,
                            overdue: card.overdue,
                            today: card.due == today,
                            done: card.done,
                            onToggle: { session.orgToggleTaskDone(card.id, done: true) },
                            onClick: { session.orgSelectTask(card.id) },
                            onMenu: { session.orgOpenTaskMenu(card.id) }
                        )
                    }
                }
            }

            ZStack(alignment: .leading) {
                if draft.isEmpty {
                    Text("＋ 添加任务")
                        .font(QuireType.ui)
                        .foregroundColor(colors.textMuted)
                        .lineLimit(1)
                }
                TextField("", text: $draft)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textPrimary)
                    .tint(colors.accent)
                    .submitLabel(.done)
                    .onSubmit {
                        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            session.orgQuickAddTo(column.id, title: text)
                            draft = ""
                        }
                    }
            }
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: 42)
            .background(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(colors.card)
            )
        }
        .padding(Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .fill(colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
    }
}

struct OrgCardView: View {
    let title: String
    let tags: [String]
    let priority: Int
    let dueLabel: String
    let overdue: Bool
    var today: Bool = false
    var done: Bool = false
    var onToggle: (() -> Void)? = nil
    var onClick: (() -> Void)? = nil
    var onMenu: (() -> Void)? = nil
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                if let toggle = onToggle {
                    OrgCheckView(checked: done, size: 18, onToggle: toggle)
                }
                Text(title.isEmpty ? "无标题" : title)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PriorityGlyphView(slot: priority)
                if let menu = onMenu {
                    Button(action: menu) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(colors.textMuted)
                            .rotationEffect(.degrees(90))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("更多"))
                }
            }
            if !tags.isEmpty {
                Text(tags.map { "#\($0)" }.joined(separator: " "))
                    .font(QuireType.caption)
                    .foregroundColor(colors.accentText)
                    .lineLimit(1)
            }
            if !dueLabel.isEmpty {
                DueBadgeView(label: dueLabel, overdue: overdue, today: today)
            }
        }
        .padding(Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { onClick?() }
    }
}

// ─── task row ────────────────────────────────────────────────────────────────

struct TaskRowView: View {
    let row: OrgModel.TaskRow
    let today: String
    let onToggle: () -> Void
    let onClick: () -> Void
    let onMenu: () -> Void
    var onTag: (String) -> Void = { _ in }
    var selecting: Bool = false
    var selected: Bool = false
    var onSelect: (() -> Void)? = nil
    var onLongSelect: (() -> Void)? = nil
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            if selecting {
                OrgCheckView(checked: selected, size: 20) { onSelect?() }
            } else {
                OrgCheckView(checked: row.done, round: true, size: 20, onToggle: onToggle)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title.isEmpty ? "无标题" : row.title)
                    .font(.system(size: 15))
                    .foregroundColor(row.done ? colors.textMuted : colors.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if row.list > 0 || row.priority > 0 || !row.dueLabel.isEmpty || row.subtasksTotal > 0 || !row.tags.isEmpty {
                    HStack(spacing: 6) {
                        if row.list > 0 {
                            Circle()
                                .fill(blockTextColor(row.listColor, colors.isDark))
                                .frame(width: 8, height: 8)
                        }
                        PriorityGlyphView(slot: row.priority)
                        DueBadgeView(label: row.dueLabel, overdue: row.overdue, today: row.due == today)
                        if row.subtasksTotal > 0 {
                            Text("☑ \(row.subtasksDone)/\(row.subtasksTotal)")
                                .font(QuireType.caption)
                                .foregroundColor(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        if !row.tags.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(row.tags, id: \.self) { tag in
                                    Button { onTag(tag) } label: {
                                        Text("#\(tag)")
                                            .font(QuireType.caption)
                                            .foregroundColor(colors.accentText)
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(maxWidth: 140, alignment: .trailing)
                            .clipped()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Spacing.xs)
            if !selecting {
                Button(action: onMenu) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(colors.textMuted)
                        .rotationEffect(.degrees(90))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("更多"))
            }
        }
        .padding(.leading, Spacing.sm)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected || row.selected ? colors.surfaceSelected : colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected || row.selected ? colors.accent : colors.cardBorder, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .padding(.horizontal, Spacing.xs)
        .padding(.vertical, 3)
        .onTapGesture {
            if selecting { onSelect?() } else { onClick() }
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            if !selecting { onLongSelect?() }
        }
    }
}

struct PriorityGlyphView: View {
    let slot: Int
    @Environment(\.quireColors) private var colors

    var body: some View {
        if slot > 0 {
            Text(priorityGlyph(slot))
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(slot == 3 ? colors.danger : (slot == 2 ? colors.accentText : orgSuccessColor))
        }
    }
}

struct DueBadgeView: View {
    let label: String
    let overdue: Bool
    let today: Bool
    @Environment(\.quireColors) private var colors

    var body: some View {
        if !label.isEmpty {
            Text(label)
                .font(QuireType.caption)
                .foregroundColor(overdue ? colors.danger : (today ? colors.accentText : colors.textSecondary))
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(overdue ? colors.danger.opacity(0.10) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(overdue ? colors.danger.opacity(0.45) : colors.border, lineWidth: 1)
                )
        }
    }
}

// ─── task detail ─────────────────────────────────────────────────────────────

struct TaskDetailView: View {
    let row: OrgModel.TaskRow
    let catalog: OrgCatalog
    let dates: OrgModel.Dates
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                OrgCheckView(checked: row.done, round: true, size: 22) {
                    session.orgToggleTaskDone(row.id, done: !row.done)
                }
                OrgTextFieldView(
                    rowKey: "task-title-\(row.id)",
                    value: row.title,
                    placeholder: "任务",
                    font: QuireType.h3,
                    autoFocus: session.orgFocus == row.id,
                    onAutoFocus: session.consumeOrgFocus,
                    onCommit: { session.orgTaskTitle(row.id, title: $0) }
                )
                .frame(maxWidth: .infinity)
            }
            .frame(minHeight: 48)

            OrgChoiceRowView(label: "清单") {
                ForEach(OrgModel.listChips(catalog: catalog, view: session.orgView, list: session.orgList)) { chip in
                    OrgChipView(
                        label: chip.name,
                        selected: OrgModel.isHome(catalog: catalog, row: row, chip: chip),
                        small: true
                    ) {
                        session.orgMoveTask(row.id, list: chip.id)
                    }
                }
            }

            OrgChoiceRowView(label: "优先级") {
                ForEach(OrgModel.priorityNames.indices, id: \.self) { index in
                    OrgChipView(
                        label: OrgModel.priorityNames[index],
                        selected: row.priority == index,
                        small: true
                    ) {
                        session.orgTaskPriority(row.id, slot: index)
                    }
                }
            }

            HStack(spacing: Spacing.sm) {
                FieldLabelView(name: "截止")
                OrgTextFieldView(
                    rowKey: "task-due-\(row.id)-\(row.due)",
                    value: row.due,
                    placeholder: "YYYY-MM-DD",
                    onCommit: { session.orgTaskDue(row.id, due: $0) }
                )
                .frame(maxWidth: .infinity)
                OrgChipView(
                    label: "今天",
                    selected: row.due == dates.today,
                    small: true
                ) {
                    session.orgTaskDue(row.id, due: row.due == dates.today ? "" : dates.today)
                }
                if !row.due.isEmpty {
                    OrgChipView(label: "清除", small: true) {
                        session.orgTaskDue(row.id, due: "")
                    }
                }
                if row.overdue {
                    Text("已逾期")
                        .font(QuireType.caption)
                        .foregroundColor(colors.danger)
                }
            }
            .frame(minHeight: 44)

            OrgChoiceRowView(label: "重复") {
                ForEach(OrgModel.repeatNames.indices, id: \.self) { index in
                    OrgChipView(
                        label: OrgModel.repeatNames[index],
                        selected: row.repeatSlot == index,
                        small: true
                    ) {
                        session.orgTaskRepeat(row.id, slot: index)
                    }
                }
            }

            HStack(spacing: Spacing.sm) {
                FieldLabelView(name: "标签")
                OrgTextFieldView(
                    rowKey: "task-tags-\(row.id)",
                    value: row.tags.joined(separator: ", "),
                    placeholder: "用逗号分隔",
                    onCommit: { session.orgTaskTags(row.id, tags: $0) }
                )
                .frame(maxWidth: .infinity)
            }
            .frame(minHeight: 44)

            Text("备注")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
            OrgTextFieldView(
                rowKey: "task-notes-\(row.id)",
                value: row.notes,
                placeholder: "备注",
                multiline: true,
                minHeight: 120,
                onCommit: { session.orgTaskNotes(row.id, notes: $0) }
            )
            .frame(maxWidth: .infinity)

            SubtaskBoxView(row: row, session: session)

            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                session.orgDeleteTask(row.id)
            } label: {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "trash")
                        .font(.system(size: 16))
                    Text("删除任务")
                        .font(QuireType.ui)
                }
                .foregroundColor(colors.danger)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.md)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
    }
}

struct SubtaskBoxView: View {
    let row: OrgModel.TaskRow
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors
    @State private var focusNew = false
    @State private var seen = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("子任务")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(row.subtasks) { sub in
                    HStack(spacing: Spacing.sm) {
                        OrgCheckView(checked: sub.done, size: 18) {
                            session.orgSubtaskDone(row.id, subtask: sub.id, done: !sub.done)
                        }
                        OrgTextFieldView(
                            rowKey: "sub-\(row.id)-\(sub.id)",
                            value: sub.title,
                            placeholder: "子任务",
                            autoFocus: focusNew && sub.id == row.subtasks.last?.id,
                            onAutoFocus: { focusNew = false },
                            onCommit: { session.orgSubtaskTitle(row.id, subtask: sub.id, title: $0) }
                        )
                        .frame(maxWidth: .infinity)
                        Button {
                            session.orgSubtaskDelete(row.id, subtask: sub.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(colors.textMuted)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("删除子任务"))
                    }
                    .frame(minHeight: 44)
                }
                HStack(spacing: Spacing.sm) {
                    OrgChipView(label: "＋ 添加子任务", accent: true, small: true) {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        session.orgSubtaskAdd(row.id)
                    }
                    Spacer()
                    Text("\(row.subtasksDone)/\(row.subtasksTotal)")
                        .font(QuireType.caption)
                        .foregroundColor(colors.textMuted)
                }
                .frame(height: 38)
            }
            .padding(Spacing.xs)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(colors.border, lineWidth: 1)
            )
        }
        .onAppear { seen = row.subtasks.count }
        .onChange(of: row.id) { _ in seen = row.subtasks.count; focusNew = false }
        .onChange(of: row.subtasks.count) { count in
            if count > seen { focusNew = true }
            seen = count
        }
    }
}

// ─── fields and choice rows ─────────────────────────────────────────────────

struct FieldLabelView: View {
    let name: String
    var width: CGFloat = 56
    @Environment(\.quireColors) private var colors

    var body: some View {
        Text(name)
            .font(QuireType.caption)
            .foregroundColor(colors.textMuted)
            .lineLimit(1)
            .frame(minWidth: width, alignment: .leading)
    }
}

struct OrgChoiceRowView<Content: View>: View {
    let label: String
    let content: () -> Content
    @Environment(\.quireColors) private var colors

    init(label: String, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.content = content
    }

    var body: some View {
        HStack(spacing: Spacing.sm) {
            FieldLabelView(name: label)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    content()
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 3)
            }
            .background(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(colors.border, lineWidth: 1)
            )
            .frame(maxWidth: .infinity)
        }
        .frame(minHeight: 38)
    }
}

struct OrgTextFieldView: View {
    let rowKey: String
    let value: String
    let placeholder: String
    var font: Font = QuireType.ui
    var multiline: Bool = false
    var minHeight: CGFloat = 40
    var autoFocus: Bool = false
    var onChange: ((String) -> Void)? = nil
    var onAutoFocus: (() -> Void)? = nil
    let onCommit: (String) -> Void
    @Environment(\.quireColors) private var colors

    @State private var draft = ""
    @State private var token = 0
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: multiline ? .topLeading : .leading) {
            if draft.isEmpty {
                Text(placeholder)
                    .font(font)
                    .foregroundColor(colors.textMuted)
                    .lineLimit(1)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, multiline ? Spacing.sm : 0)
                    .allowsHitTesting(false)
            }
            Group {
                if multiline {
                    TextField("", text: $draft, axis: .vertical)
                        .lineLimit(4...12)
                } else {
                    TextField("", text: $draft)
                        .lineLimit(1)
                        .submitLabel(.done)
                }
            }
            .font(font)
            .foregroundColor(colors.textPrimary)
            .tint(colors.accent)
            .focused($focused)
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, multiline ? Spacing.sm : 0)
        }
        .frame(minHeight: minHeight, alignment: multiline ? .topLeading : .leading)
        .onAppear {
            draft = value
            if autoFocus {
                DispatchQueue.main.async {
                    focused = true
                    onAutoFocus?()
                }
            }
        }
        .onChange(of: rowKey) { _ in
            token += 1
            draft = value
        }
        .onChange(of: value) { newValue in
            if !focused && newValue != draft { draft = newValue }
        }
        .onChange(of: draft) { newValue in
            onChange?(newValue)
            token += 1
            let current = token
            if newValue == value { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if current == token { onCommit(newValue) }
            }
        }
    }
}

// ─── task sheets ─────────────────────────────────────────────────────────────

struct OrgTasksMenuSheetView: View {
    @ObservedObject var session: QuireSession
    let onDismiss: () -> Void
    let onCommands: () -> Void
    @Environment(\.quireColors) private var colors
    @State private var creating = false

    var body: some View {
        let catalog = session.view?.org ?? .empty
        if creating {
            OrgTextDialogView(
                title: "新建清单",
                initial: "",
                placeholder: "清单名字",
                onDismiss: { creating = false },
                onConfirm: { name in
                    session.orgCreateList(name: name)
                    creating = false
                    onDismiss()
                }
            )
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if session.orgBin {
                            SheetItemView(label: "清空回收站", danger: true) {
                                onDismiss()
                                session.orgEmptyBin()
                            }
                        } else {
                            SheetHeaderView(label: "视图")
                            SheetItemView(label: "列表", selected: session.orgMode == 0) {
                                session.orgPickMode(0)
                                onDismiss()
                            }
                            SheetItemView(label: "平铺", selected: session.orgMode == 1) {
                                session.orgPickMode(1)
                                onDismiss()
                            }
                            Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                            SheetItemView(label: "多选") {
                                onDismiss()
                                session.orgBeginSelecting()
                            }
                            SheetItemView(label: "复制全部") {
                                let shown = OrgModel.tasks(
                                    catalog: catalog,
                                    view: session.orgView,
                                    list: session.orgList,
                                    query: session.orgQuery,
                                    sort: session.orgTaskSort,
                                    selected: -1,
                                    showDone: session.orgShowDone,
                                    dates: OrgModel.Dates.now(),
                                    tag: session.orgTag,
                                    exclude: session.orgExcluded
                                )
                                UIPasteboard.general.string = OrgModel.taskCopyText(catalog: catalog, ids: shown.map { $0.id })
                                onDismiss()
                            }
                            SheetItemView(label: "新建清单") { creating = true }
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
}

struct OrgTaskMenuSheetView: View {
    let row: OrgModel.TaskRow
    let catalog: OrgCatalog
    let onDismiss: () -> Void
    let onMove: () -> Void
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeaderView(label: row.title.isEmpty ? "无标题" : row.title)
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
                        SheetItemView(label: "详情") {
                            onDismiss()
                            session.orgSelectTask(row.id)
                        }
                        SheetItemView(label: row.done ? "标记为未完成" : "标记为已完成") {
                            session.orgToggleTaskDone(row.id, done: !row.done)
                        }
                        SheetItemView(label: "移动到…") {
                            onDismiss()
                            onMove()
                        }
                        SheetItemView(label: "复制") {
                            UIPasteboard.general.string = OrgModel.taskCopyText(catalog: catalog, ids: [row.id])
                            onDismiss()
                        }
                        Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                        SheetItemView(label: "删除任务", danger: true) {
                            onDismiss()
                            session.orgDeleteTask(row.id)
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

struct OrgMoveSheetView: View {
    let row: OrgModel.TaskRow
    let catalog: OrgCatalog
    let onPick: (Int64) -> Void
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeaderView(label: "移动到")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(OrgModel.moveTargets(catalog: catalog)) { chip in
                        let here = OrgModel.isHome(catalog: catalog, row: row, chip: chip)
                        SheetItemView(
                            label: chip.name,
                            selected: here,
                            leadingDotSlot: chip.smart ? nil : chip.color
                        ) {
                            if !here { onPick(chip.id) }
                            onDismiss()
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

struct OrgListMenuSheetView: View {
    let chip: OrgModel.ListChip
    @ObservedObject var session: QuireSession
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors
    @State private var mode = 0 // 0 menu, 1 rename, 2 confirm delete

    var body: some View {
        if mode == 1 {
            OrgTextDialogView(
                title: "重命名清单",
                initial: chip.name,
                placeholder: "清单名字",
                onDismiss: { mode = 0 },
                onConfirm: { name in
                    session.orgListName(chip.id, name: name)
                    mode = 0
                    onDismiss()
                }
            )
        } else if mode == 2 {
            ConfirmDialogView(
                title: "删除清单",
                message: chip.count > 0
                    ? "「\(chip.name)」里的 \(chip.count) 项任务会移进收集箱，不会丢。"
                    : "「\(chip.name)」是空的，删掉它不会有影响。",
                confirmLabel: "删除清单",
                onDismiss: { mode = 0 },
                onConfirm: {
                    session.orgDeleteList(chip.id)
                    mode = 0
                    onDismiss()
                }
            )
        } else {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeaderView(label: chip.name)
                SheetItemView(label: "重命名") { mode = 1 }
                SheetHeaderView(label: "颜色")
                HStack(spacing: Spacing.md) {
                    ForEach(OrgModel.listColorSlots, id: \.self) { slot in
                        Button {
                            session.orgListColor(chip.id, slot: slot)
                            onDismiss()
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .fill(blockTextColor(slot, colors.isDark))
                                    .frame(width: 30, height: 30)
                                if slot == chip.color {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(colors.background)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(slot == chip.color ? "当前颜色" : "选择颜色"))
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, Spacing.xs)
                Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                SheetItemView(label: "删除清单", danger: true) { mode = 2 }
            }
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(colors.surface.ignoresSafeArea())
        }
    }
}

struct OrgTextDialogView: View {
    let title: String
    let initial: String
    var placeholder: String = ""
    var confirmTitle: String = "确定"
    let onDismiss: () -> Void
    let onConfirm: (String) -> Void
    @Environment(\.quireColors) private var colors
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text(title)
                .font(QuireType.h3)
                .foregroundColor(colors.textPrimary)
            ZStack(alignment: .leading) {
                if text.isEmpty && !placeholder.isEmpty {
                    Text(placeholder)
                        .font(QuireType.body)
                        .foregroundColor(colors.textMuted)
                        .padding(.horizontal, Spacing.md)
                }
                TextField("", text: $text)
                    .font(QuireType.body)
                    .foregroundColor(colors.textPrimary)
                    .tint(colors.accent)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, 10)
                    .submitLabel(.done)
                    .onSubmit { onConfirm(text) }
            }
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(colors.borderStrong, lineWidth: 1)
            )
            HStack(spacing: Spacing.sm) {
                Spacer()
                Button("取消", action: onDismiss)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textSecondary)
                    .buttonStyle(.plain)
                Button(confirmTitle) { onConfirm(text) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(colors.accentText)
                    .buttonStyle(.plain)
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
        .onAppear { text = initial }
    }
}
