import Foundation

// SPEC §四十一's projections: the catalog's rows as the screens draw them.
// The rules are the Android shell's `OrgModel.kt`, kept deliberately identical
// so one library reads the same on both platforms.

enum OrgModel {
    static let smartNames = ["收集箱", "今天", "近七天", "全部", "已完成"]
    static let priorityNames = ["无", "低", "中", "高"]
    static let repeatNames = ["不重复", "每天", "工作日", "每周", "每月"]
    static let noteSortNames = ["最新创建", "最新更新", "按内容"]
    static let taskSortNames = ["默认排序", "最近添加", "反向", "按优先级", "按截止日期"]

    private static let priorityKeys = ["none", "low", "medium", "high"]
    private static let repeatKeys = ["none", "daily", "weekdays", "weekly", "monthly"]

    static let listColorSlots = [6, 5, 3, 7, 8, 4]

    struct Dates {
        let today: String
        let tomorrow: String
        let week: String

        static func now() -> Dates {
            return Dates(
                today: localDay(0),
                tomorrow: localDay(1),
                week: localDay(7)
            )
        }
    }

    struct NoteRow: Identifiable {
        let id: Int64
        let content: String
        let tags: [String]
        let whenText: String
        let pinned: Bool
        let selected: Bool
        let ref: Int64?
        let binned: Bool
    }

    struct SubtaskRow: Identifiable {
        let id: Int64
        let title: String
        let done: Bool
    }

    struct TaskRow: Identifiable {
        let id: Int64
        let title: String
        let done: Bool
        let priority: Int
        let due: String
        let dueLabel: String
        let overdue: Bool
        let list: Int64
        let listName: String
        let listColor: Int
        let tags: [String]
        let notes: String
        let repeatSlot: Int
        let subtasks: [SubtaskRow]
        let subtasksDone: Int
        let subtasksTotal: Int
        let whenText: String
        let selected: Bool
        let binned: Bool
    }

    struct ListChip: Identifiable {
        let id: Int64
        let name: String
        let color: Int
        let count: Int
        let selected: Bool
        let smart: Bool
    }

    struct TagChip: Identifiable {
        var id: String { name }
        let name: String
        let count: Int
    }

    struct Card: Identifiable {
        let id: Int64
        let title: String
        let tags: [String]
        let priority: Int
        let due: String
        let dueLabel: String
        let overdue: Bool
        let done: Bool
    }

    struct Column: Identifiable {
        let id: Int64
        let name: String
        let color: Int
        let count: Int
        let cards: [Card]
    }

    // ─── notes ──────────────────────────────────────────────────────────────

    static func notes(
        catalog: OrgCatalog,
        query: String,
        tag: String,
        sort: Int,
        selected: Int64,
        exclude: Set<String> = []
    ) -> [NoteRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rows = catalog.notes
            .filter { $0.deletedAt == nil }
            .filter { noteMatches($0, needle) }
            .filter { note in tag.isEmpty || note.tags.contains { tagMatches($0, tag) } }
            .filter { note in !tagExcluded(note.tags, exclude) }
        return sortNotes(rows, sort).map { noteRow($0, selected: $0.id == selected) }
    }

    static func noteDetail(catalog: OrgCatalog, selected: Int64) -> NoteRow? {
        return catalog.notes.first { $0.id == selected }.map { noteRow($0, selected: true) }
    }

    static func noteRow(_ note: OrgNote, selected: Bool) -> NoteRow {
        return NoteRow(
            id: note.id,
            content: note.body.isEmpty ? note.title : note.body,
            tags: note.tags,
            whenText: ageText(note.edited),
            pinned: note.pinned,
            selected: selected,
            ref: note.ref,
            binned: note.deletedAt != nil
        )
    }

    static func comments(catalog: OrgCatalog, noteId: Int64) -> [NoteRow] {
        return catalog.notes
            .filter { $0.ref == noteId && $0.deletedAt == nil }
            .sorted { a, b in
                if a.created != b.created { return a.created > b.created }
                return a.id > b.id
            }
            .map { noteRow($0, selected: false) }
    }

    static func commentCount(catalog: OrgCatalog, noteId: Int64) -> Int {
        return catalog.notes.filter { $0.ref == noteId && $0.deletedAt == nil }.count
    }

    static func parentPreview(catalog: OrgCatalog, ref: Int64) -> String? {
        guard let parent = catalog.notes.first(where: { $0.id == ref }) else { return nil }
        let text = parent.body.isEmpty ? parent.title : parent.body
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                return String(trimmed.prefix(100))
            }
        }
        return nil
    }

    private static func sortNotes(_ notes: [OrgNote], _ sort: Int) -> [OrgNote] {
        return notes.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            switch sort {
            case 1:
                if a.edited != b.edited { return a.edited > b.edited }
                return a.id > b.id
            case 2:
                let ta = (a.body.isEmpty ? a.title : a.body).lowercased()
                let tb = (b.body.isEmpty ? b.title : b.body).lowercased()
                if ta != tb { return ta < tb }
                return a.id > b.id
            default:
                if a.created != b.created { return a.created > b.created }
                return a.id > b.id
            }
        }
    }

    static func tagChips(catalog: OrgCatalog, path: String = "", isTask: Bool = false) -> [TagChip] {
        let source: [[String]]
        if isTask {
            source = catalog.tasks.filter { $0.deletedAt == nil }.map { $0.tags }
        } else {
            source = catalog.notes.filter { $0.deletedAt == nil }.map { $0.tags }
        }
        return tagCounts(source)
            .filter { (tagParentPath($0.key) ?? "") == path }
            .map { TagChip(name: $0.key, count: $0.value) }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.name < b.name
            }
    }

    private static func tagCounts(_ source: [[String]]) -> [(key: String, value: Int)] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for tags in source {
            var prefixes: [String] = []
            var seen = Set<String>()
            for tag in tags {
                let segments = tagSegments(tag)
                if segments.isEmpty { continue }
                for end in 1...segments.count {
                    let prefix = segments.prefix(end).joined(separator: "/")
                    if seen.insert(prefix).inserted {
                        prefixes.append(prefix)
                    }
                }
            }
            for prefix in prefixes {
                if counts[prefix] == nil { order.append(prefix) }
                counts[prefix, default: 0] += 1
            }
        }
        return order.map { (key: $0, value: counts[$0] ?? 0) }
    }

    // ─── a tag is a path ────────────────────────────────────────────────────

    static func tagSegments(_ tag: String) -> [String] {
        return tag.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func tagParentPath(_ tag: String) -> String? {
        let segments = tagSegments(tag)
        if segments.count <= 1 { return nil }
        return segments.dropLast().joined(separator: "/")
    }

    static func tagBreadcrumb(_ tag: String) -> String {
        return tagSegments(tag).joined(separator: " / ")
    }

    static func tagLabel(_ tag: String) -> String {
        return "#" + tagBreadcrumb(tag)
    }

    static func tagMatches(_ candidate: String, _ path: String) -> Bool {
        return path.isEmpty || candidate == path || candidate.hasPrefix(path + "/")
    }

    static func tagExcluded(_ tags: [String], _ exclude: Set<String>) -> Bool {
        for path in exclude {
            for tag in tags where tagMatches(tag, path) { return true }
        }
        return false
    }

    static func uid(_ uuid: String, _ id: Int64) -> String {
        return uuid.isEmpty ? "local:\(id)" : uuid
    }

    static func excludedLabel(_ exclude: Set<String>) -> String {
        if exclude.isEmpty { return "" }
        return "排除 " + exclude.sorted().map { tagLabel($0) }.joined(separator: " ")
    }

    // ─── copy out with a 唯一 ID ─────────────────────────────────────────────

    static func noteCopyText(catalog: OrgCatalog, ids: [Int64]) -> String {
        var parts: [String] = []
        for id in ids {
            guard let note = catalog.notes.first(where: { $0.id == id }) else { continue }
            let text = note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? note.title : note.body
            parts.append("\(text)\nID: \(uid(note.uuid, note.id))")
        }
        return parts.joined(separator: "\n\n")
    }

    static func taskCopyText(catalog: OrgCatalog, ids: [Int64]) -> String {
        var parts: [String] = []
        for id in ids {
            guard let task = catalog.tasks.first(where: { $0.id == id }) else { continue }
            let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "无标题" : task.title
            let text = task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? title : "\(title)\n\n\(task.notes)"
            parts.append("\(text)\n\nID: \(uid(task.uuid, task.id))")
        }
        return parts.joined(separator: "\n\n")
    }

    static func taskTitle(_ note: OrgNote) -> String {
        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return String(title.prefix(50)) }
        for line in note.body.split(separator: "\n", omittingEmptySubsequences: false) {
            let cleaned = stripLead(String(line))
            if !cleaned.isEmpty { return String(cleaned.prefix(50)) }
        }
        return ""
    }

    private static func stripLead(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        text = text.replacingOccurrences(of: "^(?:[#>\\-*+]\\s*)+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "^\\d+[.)、]\\s*", with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }

    // ─── tasks ──────────────────────────────────────────────────────────────

    static func tasks(
        catalog: OrgCatalog,
        view: Int,
        list: Int64,
        query: String,
        sort: Int,
        selected: Int64,
        showDone: Bool,
        dates: Dates,
        tag: String = "",
        exclude: Set<String> = []
    ) -> [TaskRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let keepDone = showDone || view == ORG_VIEW_DONE
        let rows = catalog.tasks
            .filter { $0.deletedAt == nil }
            .filter { task in
                let bucket: Bool
                if list >= 0 {
                    bucket = task.list == list
                } else {
                    bucket = inSmartView(catalog, task, view, dates)
                }
                let finished = view == ORG_VIEW_DONE ? task.done : (!task.done || keepDone)
                let shown = tag.isEmpty || task.tags.contains { tagMatches($0, tag) }
                return bucket && finished && shown && taskMatches(task, needle) && !tagExcluded(task.tags, exclude)
            }
        return sortTasks(rows, sort).map { taskRow(catalog, $0, dates, selected: $0.id == selected) }
    }

    static func taskDetail(catalog: OrgCatalog, selected: Int64, dates: Dates) -> TaskRow? {
        guard let task = catalog.tasks.first(where: { $0.id == selected }) else { return nil }
        return taskRow(catalog, task, dates, selected: true)
    }

    static func taskRow(_ catalog: OrgCatalog, _ task: OrgTask, _ dates: Dates, selected: Bool) -> TaskRow {
        let list = catalog.lists.first { $0.id == task.list }
        let subtasks = task.subtasks.map { SubtaskRow(id: $0.id, title: $0.title, done: $0.done) }
        return TaskRow(
            id: task.id,
            title: task.title,
            done: task.done,
            priority: prioritySlot(task.priority),
            due: task.due ?? "",
            dueLabel: dueLabel(task.due, dates),
            overdue: !task.done && overdue(task.due, dates),
            list: task.list,
            listName: list?.name ?? "收集箱",
            listColor: list?.color ?? 0,
            tags: task.tags,
            notes: task.notes,
            repeatSlot: repeatSlot(task.repeatRule),
            subtasks: subtasks,
            subtasksDone: subtasks.filter { $0.done }.count,
            subtasksTotal: subtasks.count,
            whenText: ageText(task.edited),
            selected: selected,
            binned: task.deletedAt != nil
        )
    }

    static func listChips(catalog: OrgCatalog, view: Int, list: Int64) -> [ListChip] {
        let inbox = ListChip(
            id: -1,
            name: "收集箱",
            color: 0,
            count: catalog.tasks.filter { task in
                task.deletedAt == nil && !catalog.lists.contains { $0.id == task.list }
            }.count,
            selected: list < 0 && view == ORG_VIEW_INBOX,
            smart: true
        )
        let rows = catalog.lists
            .sorted { $0.ord < $1.ord }
            .map { stored in
                ListChip(
                    id: stored.id,
                    name: stored.name,
                    color: stored.color,
                    count: catalog.tasks.filter { $0.list == stored.id && $0.deletedAt == nil }.count,
                    selected: list >= 0 && stored.id == list,
                    smart: false
                )
            }
        return [inbox] + rows
    }

    static func moveTargets(catalog: OrgCatalog) -> [ListChip] {
        return listChips(catalog: catalog, view: ORG_VIEW_INBOX, list: -1)
            .map { ListChip(id: $0.id, name: $0.name, color: $0.color, count: $0.count, selected: false, smart: $0.smart) }
    }

    static func isHome(catalog: OrgCatalog, row: TaskRow, chip: ListChip) -> Bool {
        if chip.smart { return !catalog.lists.contains { $0.id == row.list } }
        return row.list == chip.id
    }

    static func smartCounts(catalog: OrgCatalog, query: String, dates: Dates) -> [Int] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (0...4).map { slot in
            catalog.tasks.filter { task in
                task.deletedAt == nil &&
                    task.done == (slot == ORG_VIEW_DONE) &&
                    inSmartView(catalog, task, slot, dates) &&
                    taskMatches(task, needle)
            }.count
        }
    }

    static func board(catalog: OrgCatalog, query: String, sort: Int, dates: Dates) -> [Column] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var heads: [(Int64, String, Int)] = [(-1, "收集箱", 0)]
        for stored in catalog.lists.sorted(by: { $0.ord < $1.ord }) {
            heads.append((stored.id, stored.name, stored.color))
        }
        return heads.map { (id, name, color) in
            let cards = sortTasks(
                catalog.tasks.filter { task in
                    let bucket: Bool
                    if id < 0 {
                        bucket = !catalog.lists.contains { $0.id == task.list }
                    } else {
                        bucket = task.list == id
                    }
                    return task.deletedAt == nil && bucket && !task.done && taskMatches(task, needle)
                },
                sort
            ).map { task in
                Card(
                    id: task.id,
                    title: task.title,
                    tags: task.tags,
                    priority: prioritySlot(task.priority),
                    due: task.due ?? "",
                    dueLabel: dueLabel(task.due, dates),
                    overdue: overdue(task.due, dates),
                    done: task.done
                )
            }
            return Column(id: id, name: name, color: color, count: cards.count, cards: cards)
        }
    }

    static func scopeName(catalog: OrgCatalog, view: Int, list: Int64) -> String {
        if list >= 0, let stored = catalog.lists.first(where: { $0.id == list }) {
            return stored.name
        }
        return smartNames.indices.contains(view) ? smartNames[view] : smartNames[0]
    }

    static func header(
        catalog: OrgCatalog,
        tab: Int,
        view: Int,
        list: Int64,
        query: String,
        mode: Int,
        tag: String,
        dates: Dates
    ) -> (String, String) {
        if tab == 0 {
            let rows = notes(catalog: catalog, query: query, tag: tag, sort: 0, selected: -1)
            return (tag.isEmpty ? "全部笔记" : tagBreadcrumb(tag), "\(rows.count) 条笔记")
        }
        if mode == 1 {
            let columns = board(catalog: catalog, query: query, sort: 0, dates: dates)
            let open = columns.reduce(0) { $0 + $1.count }
            return ("全部清单", "\(columns.count) 个清单 · \(open) 项待办")
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let title: String
        if list >= 0, let stored = catalog.lists.first(where: { $0.id == list }) {
            title = stored.name
        } else {
            title = smartNames.indices.contains(view) ? smartNames[view] : smartNames[0]
        }
        let count = catalog.tasks.filter { task in
            let bucket: Bool
            if list >= 0 {
                bucket = task.list == list
            } else {
                bucket = inSmartView(catalog, task, view, dates)
            }
            return task.deletedAt == nil && bucket && task.done == (view == ORG_VIEW_DONE) && taskMatches(task, needle)
        }.count
        return (title, "\(count) 项待办")
    }

    static func progress(catalog: OrgCatalog) -> (Int, Int) {
        let live = catalog.tasks.filter { $0.deletedAt == nil }
        return (live.filter { $0.done }.count, live.count)
    }

    // ─── 回收站 ─────────────────────────────────────────────────────────────

    static func binNotes(catalog: OrgCatalog, query: String = "", selected: Int64 = -1) -> [NoteRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.notes
            .filter { $0.deletedAt != nil && noteMatches($0, needle) }
            .sorted { a, b in
                if (a.deletedAt ?? 0) != (b.deletedAt ?? 0) { return (a.deletedAt ?? 0) > (b.deletedAt ?? 0) }
                return a.id > b.id
            }
            .map { noteRow($0, selected: $0.id == selected) }
    }

    static func binTasks(catalog: OrgCatalog, dates: Dates, query: String = "", selected: Int64 = -1) -> [TaskRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.tasks
            .filter { $0.deletedAt != nil && taskMatches($0, needle) }
            .sorted { a, b in
                if (a.deletedAt ?? 0) != (b.deletedAt ?? 0) { return (a.deletedAt ?? 0) > (b.deletedAt ?? 0) }
                return a.id > b.id
            }
            .map { taskRow(catalog, $0, dates, selected: $0.id == selected) }
    }

    static func binCounts(catalog: OrgCatalog) -> (Int, Int) {
        return (
            catalog.notes.filter { $0.deletedAt != nil }.count,
            catalog.tasks.filter { $0.deletedAt != nil }.count
        )
    }

    // ─── the shared vocabulary ──────────────────────────────────────────────

    static func prioritySlot(_ priority: String) -> Int {
        return max(0, priorityKeys.firstIndex(of: priority) ?? 0)
    }

    static func repeatSlot(_ rule: String) -> Int {
        return max(0, repeatKeys.firstIndex(of: rule) ?? 0)
    }

    static func inSmartView(_ catalog: OrgCatalog, _ task: OrgTask, _ view: Int, _ dates: Dates) -> Bool {
        let due = task.due
        switch view {
        case ORG_VIEW_INBOX:
            return !catalog.lists.contains { $0.id == task.list }
        case ORG_VIEW_TODAY:
            return due == dates.today
        case ORG_VIEW_WEEK:
            guard let due = due else { return false }
            return due > dates.today && due <= dates.week
        case ORG_VIEW_DONE:
            return task.done
        default:
            return true
        }
    }

    private static func sortTasks(_ tasks: [OrgTask], _ sort: Int) -> [OrgTask] {
        switch sort {
        case 3:
            return tasks.sorted { a, b in
                let pa = prioritySlot(a.priority)
                let pb = prioritySlot(b.priority)
                if pa != pb { return pa > pb }
                let da = a.due ?? ""
                let db = b.due ?? ""
                if da != db { return da < db }
                return a.ord < b.ord
            }
        case 4:
            return tasks.sorted { a, b in
                let an = a.due == nil
                let bn = b.due == nil
                if an != bn { return !an }
                let da = a.due ?? ""
                let db = b.due ?? ""
                if da != db { return da < db }
                return a.ord < b.ord
            }
        case 1:
            return tasks.sorted { a, b in
                if a.created != b.created { return a.created > b.created }
                return a.ord < b.ord
            }
        case 2:
            return tasks.sorted { a, b in
                if a.list != b.list { return a.list > b.list }
                return a.ord > b.ord
            }
        default:
            return tasks.sorted { a, b in
                if a.list != b.list { return a.list < b.list }
                return a.ord < b.ord
            }
        }
    }

    private static func noteMatches(_ note: OrgNote, _ needle: String) -> Bool {
        if needle.isEmpty { return true }
        if note.title.lowercased().contains(needle) { return true }
        if note.body.lowercased().contains(needle) { return true }
        return note.tags.contains { $0.lowercased().contains(needle) }
    }

    private static func taskMatches(_ task: OrgTask, _ needle: String) -> Bool {
        if needle.isEmpty { return true }
        if task.title.lowercased().contains(needle) { return true }
        if task.notes.lowercased().contains(needle) { return true }
        if task.tags.contains(where: { $0.lowercased().contains(needle) }) { return true }
        return task.subtasks.contains { $0.title.lowercased().contains(needle) }
    }

    static func dueLabel(_ due: String?, _ dates: Dates) -> String {
        guard let due = due, !due.isEmpty else { return "" }
        if due == dates.today { return "今天" }
        if due == dates.tomorrow { return "明天" }
        if due.count >= 10 && due.prefix(4) == dates.today.prefix(4) {
            return String(due.dropFirst(5))
        }
        return due
    }

    static func overdue(_ due: String?, _ dates: Dates) -> Bool {
        guard let due = due, !due.isEmpty else { return false }
        return due < dates.today
    }

    static func ageText(_ epochSeconds: Int64) -> String {
        let age = nowSeconds() - epochSeconds
        if age < 60 { return "刚刚" }
        if age < 3_600 { return "\(age / 60) 分钟前" }
        if age < 86_400 { return "\(age / 3_600) 小时前" }
        if age < 86_400 * 30 { return "\(age / 86_400) 天前" }
        return dayOf(epochSeconds)
    }

    private static func localDay(_ offset: Int) -> String {
        let calendar = Calendar.current
        let date = calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return formatIso(comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private static func dayOf(_ epochSeconds: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epochSeconds))
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return formatIso(comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private static func formatIso(_ year: Int, _ month: Int, _ day: Int) -> String {
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func nowSeconds() -> Int64 {
        return Int64(Date().timeIntervalSince1970)
    }

    static func today() -> String {
        return Dates.now().today
    }
}

/// The priority glyphs, in slot order: none draws nothing.
func priorityGlyph(_ slot: Int) -> String {
    switch slot {
    case 3: return "▲"
    case 2: return "◆"
    default: return "▼"
    }
}

/// The short stable string `quire-core` stores a paragraph as.
let KIND_PARAGRAPH = "paragraph"

/// SPEC §四十一's smart views, in the order their chips are drawn.
let ORG_VIEW_INBOX = 0
let ORG_VIEW_TODAY = 1
let ORG_VIEW_WEEK = 2
let ORG_VIEW_ALL = 3
let ORG_VIEW_DONE = 4

/// The inbox's sentinel list id: it has no row, so the UI spells it once.
let ORG_INBOX: Int64 = -1

/// The area's destinations, in the order the drawer lists them.
let ORG_TAB_NOTES = 0
let ORG_TAB_TASKS = 1

/// The drawer's destinations.
let DEST_NOTES = 0
let DEST_TASKS = 1
let DEST_SYNC = 2
let DEST_PAGES = -1
