import Foundation
import UIKit
import Network

// The shell's one state holder: the last view the bridge sent, and every
// operation the UI can ask for.
//
// **One call at a time.** Every bridge call goes through one serial queue, so
// the ordering the UI sees is the ordering it asked for.
//
// **One writer.** The Rust side owns the debounced queue; this class owns the
// clock that drains it (a tick a second while in front, a flush when going away).

final class QuireSession: ObservableObject {
    let bridge: Bridge
    private let queue = DispatchQueue(label: "dev.quire.bridge")

    @Published var view: QuireView?
    @Published var error: String?
    @Published var notice: String?
    @Published var pendingFocus: Int64?

    private var lastNotice: String?
    private var foreground = true
    private var opened = false
    private var closed = false

    // ─── organizer view state ────────────────────────────────────────────────

    enum Compose: Equatable {
        case closed
        case newNote
        case newTask
        case comment(Int64)
    }

    @Published var orgTab = ORG_TAB_NOTES
    @Published var orgView = ORG_VIEW_INBOX
    @Published var orgList: Int64 = -1
    @Published var orgMode = 0
    @Published var orgNoteSort = 0
    @Published var orgTaskSort = 0
    @Published var orgQuery = ""
    @Published var orgSearchOpen = false
    @Published var orgShowDone = false
    @Published var orgBin = false
    @Published var orgTag = ""
    @Published var orgExcluded: Set<String> = []
    @Published var orgTaskSel: Int64 = -1
    @Published var orgNoteSel: Int64 = -1
    @Published var orgNoteLit: Int64 = -1
    @Published var orgNoteDetailsOpen = false
    @Published var orgNoteEditing = false
    @Published var orgNoteEditDraft = ""
    @Published var orgCompose: Compose = .closed
    @Published var orgDraft = ""
    @Published var orgNoteMenu: Int64?
    @Published var orgTaskMenu: Int64?
    @Published var orgFocus: Int64?
    @Published var orgScrollToNote: Int64 = -1
    @Published var orgSelecting = false
    @Published var orgSelection: Set<Int64> = []

    struct PendingDelete: Equatable {
        let token: Int
        let ids: Set<Int64>
        let isTask: Bool
        let message: String
    }

    struct PendingPageDelete: Equatable {
        let token: Int
        let id: Int64
        let message: String
    }

    struct PendingChange: Equatable {
        let token: Int
        let ids: Set<Int64>
        let done: Bool
        let message: String
    }

    struct UndoBar {
        let token: Int
        let message: String
        let undo: () -> Void
    }

    struct Flash: Equatable {
        let token: Int
        let message: String
    }

    @Published var pendingDelete: PendingDelete?
    @Published var pendingPageDelete: PendingPageDelete?
    @Published var pendingChange: PendingChange?
    @Published var flash: Flash?

    private var undoToken = 0
    private var flashToken = 0
    private var stagedMessage: String?

    private var timer: Timer?
    private var backgroundTicks = 0

    private let monitor = NWPathMonitor()
    private var lastWifi: Bool?
    private var currentPathWifi = false

    init() {
        bridge = Bridge()
        startNetworkWatch()
        startTimer()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let dataDir = (docs ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("Quire", isDirectory: true)
        let path = dataDir.path
        queue.async {
            let reply = self.bridge.open(dataDir: path)
            DispatchQueue.main.async {
                self.apply(reply)
                self.opened = true
                self.lastWifi = self.currentPathWifi
                self.syncStart()
            }
        }
    }

    deinit {
        timer?.invalidate()
        monitor.cancel()
        if !closed {
            closed = true
            queue.sync {
                _ = self.bridge.flush()
            }
        }
    }

    // ─── lifecycle / transport ──────────────────────────────────────────────

    private func startNetworkWatch() {
        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.currentPathWifi = wifi
                guard self.opened else { return }
                if self.lastWifi == wifi { return }
                self.lastWifi = wifi
                self.syncStart(kick: wifi)
            }
        }
        monitor.start(queue: DispatchQueue(label: "dev.quire.network"))
    }

    private func isOnWifi() -> Bool {
        return currentPathWifi
    }

    private func startTimer() {
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.foreground {
                self.backgroundTicks = 0
                self.queue.async {
                    let reply = self.bridge.tick()
                    DispatchQueue.main.async {
                        if case .updated = reply { self.apply(reply) }
                    }
                }
            } else {
                self.backgroundTicks += 1
                if self.backgroundTicks % 4 == 0 {
                    self.queue.async { _ = self.bridge.tick() }
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func setForeground(_ front: Bool) {
        if front == foreground { return }
        foreground = front
        if front {
            if opened { syncStart(kick: true) }
        } else {
            flush()
        }
    }

    func dismissNotice() { notice = nil }
    func dismissError() { error = nil }

    // ─── pages ──────────────────────────────────────────────────────────────

    func openPage(_ page: Int64) { act { $0.openPage(page) } }
    func createPage(parent: Int64?, title: String = "") { act { $0.createPage(parent: parent, title: title) } }
    func renamePage(_ page: Int64, title: String) { act { $0.renamePage(page, title: title) } }
    func toggleFavorite(_ page: Int64) { act { $0.toggleFavorite(page) } }
    func toggleExpanded(_ page: Int64) { act { $0.toggleExpanded(page) } }
    func setPageLocked(_ page: Int64, locked: Bool) { act { $0.setPageLocked(page, locked: locked) } }
    func setTheme(_ theme: String) { act { $0.setTheme(theme) } }
    func setAutoInput(_ on: Bool) { act { $0.setAutoInput(on) } }

    var autoInputOnStart: Bool { view?.autoInput != false }

    // ─── blocks ─────────────────────────────────────────────────────────────

    func setBlockText(_ block: Int64, text: String) { act { $0.setBlockText(block, text: text) } }
    func insertBlockAfter(_ block: Int64, kind: String = KIND_PARAGRAPH, text: String = "") {
        actCreatingBlock { $0.insertBlockAfter(block, kind: kind, text: text) }
    }
    func appendBlock(kind: String = KIND_PARAGRAPH, text: String = "") {
        actCreatingBlock { $0.appendBlock(kind: kind, text: text) }
    }
    func deleteBlock(_ block: Int64) { act { $0.deleteBlock(block) } }
    func setBlockKind(_ block: Int64, kind: String) { act { $0.setBlockKind(block, kind: kind) } }
    func toggleChecked(_ block: Int64) { act { $0.toggleChecked(block) } }
    func toggleFold(_ block: Int64) { act { $0.toggleFold(block) } }
    func moveBlock(_ block: Int64, delta: Int) { act { $0.moveBlock(block, delta: delta) } }
    func indentList(_ block: Int64) { act { $0.indentList(block) } }
    func outdentList(_ block: Int64) { act { $0.outdentList(block) } }
    func undo() { act { $0.undo() } }
    func redo() { act { $0.redo() } }

    func consumeFocus() { pendingFocus = nil }

    // ─── links ──────────────────────────────────────────────────────────────

    func openUrl(_ url: String) {
        if url.hasPrefix("quire://page/") {
            let rest = String(url.dropFirst("quire://page/".count))
            if let id = Int64(rest) { openPage(id) }
            return
        }
        let address = withScheme(url)
        if !isOpenable(address) { return }
        guard let target = URL(string: address) else { return }
        UIApplication.shared.open(target, options: [:]) { [weak self] success in
            if !success { self?.error = "没有程序可以打开 \(address)" }
        }
    }

    // ─── organizer view state ───────────────────────────────────────────────

    func consumeOrgFocus() { orgFocus = nil }
    func consumeOrgScrollToNote() { orgScrollToNote = -1 }

    func openNotes() {
        openDestination(ORG_TAB_NOTES)
        if autoInputOnStart { openNoteComposer() }
    }

    func openTasks() {
        openDestination(ORG_TAB_TASKS)
    }

    private func openDestination(_ tab: Int) {
        orgTab = tab
        orgList = -1
        orgTag = ""
        orgExcluded = []
        orgBin = false
        orgQuery = ""
        orgSearchOpen = false
        orgNoteMenu = nil
        orgTaskMenu = nil
        orgCompose = .closed
        orgTaskSel = -1
        orgNoteSel = -1
        orgNoteLit = -1
        orgNoteDetailsOpen = false
        orgNoteEditing = false
        orgNoteEditDraft = ""
        orgSelecting = false
        orgSelection = []
    }

    func orgPickView(_ view: Int) {
        orgView = min(max(view, 0), 4)
        orgList = -1
        orgBin = false
    }

    func orgPickList(_ list: Int64) {
        orgList = list
        orgBin = false
    }

    func orgPickMode(_ mode: Int) { orgMode = min(max(mode, 0), 1) }
    func orgPickNoteSort(_ sort: Int) { orgNoteSort = min(max(sort, 0), 2) }
    func orgPickTaskSort(_ sort: Int) { orgTaskSort = min(max(sort, 0), 4) }
    func orgSetQuery(_ query: String) { orgQuery = query }

    func toggleOrgSearch() {
        orgSearchOpen.toggle()
        if !orgSearchOpen { orgQuery = "" }
    }

    func closeOrgSearch() {
        orgSearchOpen = false
        orgQuery = ""
    }

    func orgPickTag(_ tag: String) {
        orgTag = tag
        orgBin = false
    }

    func orgTagUp() {
        orgTag = OrgModel.tagParentPath(orgTag) ?? ""
    }

    func orgToggleTagExcluded(_ path: String) {
        if path.isEmpty { return }
        if orgExcluded.contains(path) {
            orgExcluded.remove(path)
        } else {
            orgExcluded.insert(path)
        }
    }

    func orgClearFilters() {
        orgTag = ""
        orgExcluded = []
    }

    func orgToggleShowDone() { orgShowDone.toggle() }

    func orgToggleBin() {
        orgBin.toggle()
        if orgBin { orgStopSelecting() }
    }

    func orgRestore(_ id: Int64) {
        act { bridge in
            if self.orgTab == ORG_TAB_TASKS { return bridge.orgRestoreTask(task: id) }
            return bridge.orgRestoreNote(note: id)
        }
    }

    func orgPurge(_ id: Int64) {
        act { bridge in
            if self.orgTab == ORG_TAB_TASKS { return bridge.orgPurgeTask(task: id) }
            return bridge.orgPurgeNote(note: id)
        }
    }

    func orgEmptyBin() {
        let isTask = orgTab == ORG_TAB_TASKS
        act { $0.orgEmptyBin(task: isTask) }
    }

    // ─── 多选 ────────────────────────────────────────────────────────────────

    func orgStartSelecting(_ id: Int64) {
        orgSelecting = true
        orgSelection = [id]
    }

    func orgBeginSelecting() {
        orgSelecting = true
        orgSelection = []
    }

    func orgStopSelecting() {
        orgSelecting = false
        orgSelection = []
    }

    func orgToggleSelected(_ id: Int64) {
        if orgSelection.contains(id) {
            orgSelection.remove(id)
        } else {
            orgSelection.insert(id)
        }
    }

    func orgSelectAll(_ ids: [Int64]) { orgSelection = Set(ids) }

    func orgDeleteSelected(isTask: Bool) {
        let ids = orgSelection
        if ids.isEmpty { return }
        orgStopSelecting()
        deferDelete(ids, isTask: isTask)
    }

    func orgCompleteSelected(done: Bool) {
        let ids = orgSelection
        orgStopSelecting()
        for id in ids {
            act { $0.orgTaskDone(task: id, done: done) }
        }
        offerChange(ids, done: done)
    }

    func orgSelectTask(_ id: Int64) { orgTaskSel = id }
    func orgSelectRow(_ id: Int64) { orgTaskSel = id }
    func orgOpenTaskMenu(_ id: Int64) { orgTaskMenu = id }
    func closeTaskMenu() { orgTaskMenu = nil }

    func orgOpenNoteMenu(_ id: Int64) {
        orgNoteLit = id
        orgNoteMenu = id
    }

    func closeNoteMenu() { orgNoteMenu = nil }

    // ─── the capture sheet ──────────────────────────────────────────────────

    private func composerSeed() -> String {
        if !orgDraft.isEmpty { return orgDraft }
        if !orgTag.isEmpty { return "#\(orgTag) " }
        return ""
    }

    func openNoteComposer() {
        orgCompose = .newNote
        orgDraft = composerSeed()
    }

    func openCommentComposer(_ parent: Int64) {
        orgCompose = .comment(parent)
        orgDraft = ""
    }

    func openTaskComposer() {
        orgCompose = .newTask
        orgDraft = composerSeed()
    }

    func orgCloseComposer() { orgCompose = .closed }
    func orgSetDraft(_ text: String) { orgDraft = text }

    func orgClearDraft() {
        orgDraft = ""
        orgCompose = .closed
    }

    // ─── note page ──────────────────────────────────────────────────────────

    func orgSelectNote(_ id: Int64, details: Bool = false) {
        orgNoteSel = id
        orgNoteDetailsOpen = details
        orgNoteEditing = false
        orgNoteEditDraft = ""
        orgNoteMenu = nil
    }

    func orgMarkNote(_ id: Int64) {
        if orgNoteLit == id {
            orgSelectNote(id)
        } else {
            orgNoteLit = id
        }
    }

    func orgCloseNote() {
        orgNoteSel = -1
        orgNoteLit = -1
        orgNoteDetailsOpen = false
        orgNoteEditing = false
        orgNoteEditDraft = ""
    }

    func orgBeginNoteEdit() {
        guard let note = view?.org.notes.first(where: { $0.id == orgNoteSel }) else { return }
        orgNoteEditDraft = note.body.isEmpty ? note.title : note.body
        orgNoteEditing = true
    }

    func orgSetNoteEditDraft(_ text: String) { orgNoteEditDraft = text }

    func orgCancelNoteEdit() {
        orgNoteEditing = false
        orgNoteEditDraft = ""
    }

    func orgCommitNoteEdit() {
        let id = orgNoteSel
        let body = orgNoteEditDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        orgNoteEditing = false
        orgNoteEditDraft = ""
        if id >= 0 && !body.isEmpty { orgNoteContent(id, body: body) }
    }

    func orgOpenNoteDetails() { orgNoteDetailsOpen = true }
    func orgCloseNoteDetails() { orgNoteDetailsOpen = false }

    // ─── the organizer's writes ─────────────────────────────────────────────

    private func orgCreate(
        idsOf: @escaping (OrgCatalog) -> [Int64],
        action: @escaping (Bridge) -> Reply,
        select: @escaping (Int64) -> Void
    ) {
        let known = Set(idsOf(view?.org ?? .empty))
        queue.async {
            let reply = action(self.bridge)
            DispatchQueue.main.async {
                self.apply(reply)
                if case .updated(let v, _) = reply {
                    if let fresh = idsOf(v.org).first(where: { !known.contains($0) }) {
                        select(fresh)
                    }
                }
            }
        }
    }

    func orgAddNote(_ body: String) {
        let known = Set((view?.org.notes ?? []).map { $0.id })
        let tags = MarkdownText.tagString(body)
        queue.async {
            let reply = self.bridge.orgAddNote(body: body, tags: tags)
            DispatchQueue.main.async {
                self.apply(reply)
                if case .updated(let v, _) = reply {
                    if let fresh = v.org.notes.first(where: { !known.contains($0.id) }) {
                        self.orgNoteLit = fresh.id
                        self.orgScrollToNote = fresh.id
                    }
                }
            }
        }
    }

    func orgComment(_ parent: Int64, body: String) {
        let tags = MarkdownText.tagString(body)
        act { $0.orgAddComment(parent: parent, body: body, tags: tags) }
    }

    func orgNoteContent(_ note: Int64, body: String) {
        let tags = MarkdownText.tagString(body)
        act { $0.orgNoteContent(note: note, body: body, tags: tags) }
    }

    private func taskTags(_ line: String) -> String {
        var tags = MarkdownText.tagTokens(line)
        if !orgTag.isEmpty && !tags.contains(orgTag) { tags.append(orgTag) }
        return tags.joined(separator: ", ")
    }

    func orgComposeTask(_ text: String) {
        let line = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let list = orgList
        let tags = taskTags(line)
        let due: String? = orgView == ORG_VIEW_TODAY ? OrgModel.Dates.now().today : nil
        act { $0.orgQuickAdd(list: list, title: line, tags: tags, due: due) }
    }

    func orgQuickAddTo(_ list: Int64, title: String) {
        let tags = taskTags(title)
        act { $0.orgQuickAdd(list: list, title: title, tags: tags, due: nil) }
    }

    func orgToggleNotePinned(_ note: Int64, pinned: Bool) {
        act { $0.orgNotePinned(note: note, pinned: pinned) }
    }

    func orgDeleteNote(_ note: Int64) {
        orgNoteMenu = nil
        if orgNoteSel == note { orgNoteSel = -1 }
        if orgNoteLit == note { orgNoteLit = -1 }
        deferDelete([note], isTask: false)
    }

    func orgConvertToTask(_ note: Int64) {
        guard let row = view?.org.notes.first(where: { $0.id == note }) else { return }
        orgNoteMenu = nil
        if orgNoteSel == note { orgNoteSel = -1 }
        if orgNoteLit == note { orgNoteLit = -1 }
        let title = OrgModel.taskTitle(row)
        let body = row.body
        let tags = row.tags.joined(separator: ", ")
        let known = Set((view?.org.tasks ?? []).map { $0.id })
        queue.async {
            let reply = self.bridge.orgQuickAdd(list: 0, title: title, tags: tags, due: nil)
            DispatchQueue.main.async {
                self.apply(reply)
                if case .updated(let v, _) = reply {
                    if let fresh = v.org.tasks.first(where: { !known.contains($0.id) }),
                       !body.isEmpty, body != title {
                        self.orgTaskNotes(fresh.id, notes: body)
                    }
                }
            }
        }
        deferDelete([note], isTask: false, message: "已转为待办")
    }

    func orgTaskTitle(_ task: Int64, title: String) { act { $0.orgTaskTitle(task: task, title: title) } }
    func orgTaskNotes(_ task: Int64, notes: String) { act { $0.orgTaskNotes(task: task, notes: notes) } }

    func orgToggleTaskDone(_ task: Int64, done: Bool) {
        act { $0.orgTaskDone(task: task, done: done) }
        offerChange([task], done: done)
    }

    func orgTaskPriority(_ task: Int64, slot: Int) { act { $0.orgTaskPriority(task: task, slot: slot) } }
    func orgTaskDue(_ task: Int64, due: String) { act { $0.orgTaskDue(task: task, due: due) } }
    func orgTaskRepeat(_ task: Int64, slot: Int) { act { $0.orgTaskRepeat(task: task, slot: slot) } }
    func orgTaskTags(_ task: Int64, tags: String) { act { $0.orgTaskTags(task: task, tags: tags) } }
    func orgMoveTask(_ task: Int64, list: Int64) { act { $0.orgTaskList(task: task, list: list) } }

    func orgDeleteTask(_ task: Int64) {
        orgTaskSel = -1
        orgTaskMenu = nil
        deferDelete([task], isTask: true)
    }

    func orgSubtaskAdd(_ task: Int64) { act { $0.orgSubtaskAdd(task: task) } }
    func orgSubtaskTitle(_ task: Int64, subtask: Int64, title: String) {
        act { $0.orgSubtaskTitle(task: task, subtask: subtask, title: title) }
    }
    func orgSubtaskDone(_ task: Int64, subtask: Int64, done: Bool) {
        act { $0.orgSubtaskDone(task: task, subtask: subtask, done: done) }
    }
    func orgSubtaskDelete(_ task: Int64, subtask: Int64) {
        act { $0.orgSubtaskDelete(task: task, subtask: subtask) }
    }

    func orgCreateList(name: String = "") {
        orgCreate(
            idsOf: { $0.lists.map { $0.id } },
            action: { $0.orgCreateList(name: name) },
            select: { self.orgList = $0 }
        )
    }

    func orgListName(_ list: Int64, name: String) { act { $0.orgListName(list: list, name: name) } }
    func orgListColor(_ list: Int64, slot: Int) { act { $0.orgListColor(list: list, slot: slot) } }

    func orgDeleteList(_ list: Int64) {
        if orgList == list { orgList = -1 }
        act { $0.orgDeleteList(list: list) }
    }

    func orgRunCommands(isTask: Bool, json: String) {
        command { $0.orgCommands(task: isTask, json: json) }
    }

    // ─── LAN sync ───────────────────────────────────────────────────────────

    func openSync() { act { $0.syncState() } }

    func syncStart(kick: Bool = false) {
        let wifi = isOnWifi()
        queue.async {
            _ = self.bridge.syncTransport(wifi: wifi, kick: kick)
            let reply = self.bridge.syncOpen()
            DispatchQueue.main.async { self.apply(reply) }
        }
    }

    func syncSetAuto(_ on: Bool) { act { $0.syncSetAuto(on: on) } }
    func syncSetInterval(_ seconds: Int64) { act { $0.syncSetInterval(seconds: seconds) } }
    func syncSetName(_ name: String) { act { $0.syncSetName(name: name) } }
    func syncPair(_ id: String) { act { $0.syncPair(id: id) } }
    func syncNow(_ id: String) { act { $0.syncNow(id: id) } }
    func syncNowAll() { act { $0.syncNowAll() } }
    func syncForget(_ id: String) { act { $0.syncForget(id: id) } }
    func syncQrPull(id: String, name: String, address: String) {
        act { $0.syncQrPull(id: id, name: name, address: address) }
    }
    func syncConnect(_ address: String) {
        act { $0.syncConnect(address: address) }
    }

    // ─── the floating 撤销 bar ──────────────────────────────────────────────

    private func deferDelete(_ ids: Set<Int64>, isTask: Bool, message: String? = nil) {
        if let pending = pendingDelete {
            commitPendingDelete(pending.token)
        }
        undoToken += 1
        let token = undoToken
        let text = message ?? (isTask ? "任务已删除" : "笔记已删除")
        pendingDelete = PendingDelete(token: token, ids: ids, isTask: isTask, message: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.commitPendingDelete(token)
        }
    }

    func undoPendingDelete() { pendingDelete = nil }

    private func commitPendingDelete(_ token: Int) {
        guard let pending = pendingDelete, pending.token == token else { return }
        pendingDelete = nil
        for id in pending.ids {
            if pending.isTask {
                act { $0.orgDeleteTask(task: id) }
            } else {
                act { $0.orgDeleteNote(note: id) }
            }
        }
    }

    func deletePage(_ page: Int64) {
        if let pending = pendingPageDelete {
            commitPendingPageDelete(pending.token)
        }
        let pages = view?.pages ?? []
        let hidden = PageTree.subtreeIds(pages, page)
        if !pages.isEmpty && hidden.count >= pages.count {
            error = "至少要保留一个页面"
            return
        }
        undoToken += 1
        let token = undoToken
        let message = hidden.count > 1
            ? "页面及其 \(hidden.count - 1) 个子页面已删除"
            : "页面已删除"
        pendingPageDelete = PendingPageDelete(token: token, id: page, message: message)
        if view?.activePage == page {
            if let other = pages.first(where: { $0.id != page && !hidden.contains($0.id) }) {
                act { $0.openPage(other.id) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.commitPendingPageDelete(token)
        }
    }

    func undoPendingPageDelete() { pendingPageDelete = nil }

    private func commitPendingPageDelete(_ token: Int) {
        guard let pending = pendingPageDelete, pending.token == token else { return }
        pendingPageDelete = nil
        act { $0.deletePage(pending.id) }
    }

    var undoBar: UndoBar? {
        var bars: [UndoBar] = []
        if let p = pendingPageDelete {
            bars.append(UndoBar(token: p.token, message: p.message, undo: { [weak self] in self?.undoPendingPageDelete() }))
        }
        if let p = pendingDelete {
            bars.append(UndoBar(token: p.token, message: p.message, undo: { [weak self] in self?.undoPendingDelete() }))
        }
        if let p = pendingChange {
            bars.append(UndoBar(token: p.token, message: p.message, undo: { [weak self] in self?.undoPendingChange() }))
        }
        return bars.max { $0.token < $1.token }
    }

    private func offerChange(_ ids: Set<Int64>, done: Bool) {
        if ids.isEmpty { return }
        undoToken += 1
        let token = undoToken
        let message: String
        if ids.count > 1 && done {
            message = "已完成 \(ids.count) 项"
        } else if ids.count > 1 {
            message = "已标记为未完成 \(ids.count) 项"
        } else if done {
            message = "任务已完成"
        } else {
            message = "已标记为未完成"
        }
        pendingChange = PendingChange(token: token, ids: ids, done: done, message: message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            if self?.pendingChange?.token == token { self?.pendingChange = nil }
        }
    }

    func undoPendingChange() {
        guard let pending = pendingChange else { return }
        pendingChange = nil
        for id in pending.ids {
            act { $0.orgTaskDone(task: id, done: !pending.done) }
        }
    }

    // ─── the ➤'s receipt ────────────────────────────────────────────────────

    func flashSent(_ message: String) {
        flashToken += 1
        flash = Flash(token: flashToken, message: message)
    }

    func clearFlash() { flash = nil }

    func clearFlash(token: Int) {
        if flash?.token == token { flash = nil }
    }

    func stageFlash(_ message: String) { stagedMessage = message }

    func takeStagedFlash() -> String? {
        guard orgCompose == .closed else { return nil }
        let message = stagedMessage
        stagedMessage = nil
        return message
    }

    // ─── M4 · search ─────────────────────────────────────────────────────────
    //
    // Two cursors, both view state: the palette's query and hit list, and the
    // find bar's term plus which hit is "current". The bridge answers with a
    // `hits` payload and no view, so nothing here can move the document — the
    // only side effect either panel has is opening a page or focusing a block.

    @Published var paletteOpen = false
    @Published var paletteQuery = ""
    @Published var paletteHits: [SearchHit] = []
    @Published var paletteBusy = false

    @Published var findOpen = false
    @Published var findTerm = ""
    @Published var findHits: [FindHit] = []
    @Published var findIndex = 0
    /// The current match, in byte offsets. The editor selects it, which is what
    /// the in-block highlight is.
    @Published var pendingSelection: TextSelection?

    /// Bumped when the palette opens a page, so `ShellView` can switch to the
    /// editor whatever destination it was on. A counter, not a flag: opening
    /// two hits in a row must switch twice.
    @Published var pagesAreaRequests = 0

    /// Bumped on every keystroke so a slow answer cannot land on a newer query.
    private var paletteToken = 0
    private var findToken = 0

    func openPalette() {
        findOpen = false
        paletteOpen = true
        paletteBusy = false
    }

    func closePalette() {
        paletteOpen = false
        paletteBusy = false
        paletteToken += 1
    }

    /// The palette's first paint asks again for whatever is already typed.
    func paletteOpened() {
        let term = paletteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty { paletteChanged(paletteQuery) }
    }

    func paletteChanged(_ text: String) {
        paletteQuery = text
        paletteToken += 1
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            paletteHits = []
            paletteBusy = false
            return
        }
        paletteBusy = true
        let token = paletteToken
        // 180 ms: the palette searches while you type, but not per keystroke.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self = self, token == self.paletteToken else { return }
            self.runSearch(term, token: token)
        }
    }

    private func runSearch(_ term: String, token: Int) {
        queue.async {
            let reply = self.bridge.search(query: term, limit: 40)
            DispatchQueue.main.async {
                guard token == self.paletteToken else { return }
                self.paletteBusy = false
                switch reply {
                case .searchHits(let hits):
                    self.paletteHits = hits
                    self.error = nil
                case .failed(let message):
                    self.paletteHits = []
                    self.error = message
                default:
                    self.paletteHits = []
                }
            }
        }
    }

    /// Close the palette, open the hit's page, then put the caret on the block
    /// it matched — in that order, because the row has to exist before it can
    /// be scrolled to.
    func pickPaletteHit(_ hit: SearchHit) {
        paletteOpen = false
        closeFind()
        paletteToken += 1
        if hit.page >= 0 { pagesAreaRequests += 1 }
        queue.async {
            let reply = self.bridge.openPage(hit.page)
            DispatchQueue.main.async {
                self.apply(reply)
                if case .updated = reply, let block = hit.block {
                    self.pendingFocus = block
                }
            }
        }
    }

    func openFind() {
        paletteOpen = false
        findOpen = true
    }

    func closeFind() {
        findOpen = false
        findTerm = ""
        findHits = []
        findIndex = 0
        pendingSelection = nil
        findToken += 1
    }

    func toggleFind() {
        if findOpen { closeFind() } else { openFind() }
    }

    func findChanged(_ text: String) {
        findTerm = text
        findToken += 1
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            findHits = []
            findIndex = 0
            return
        }
        let token = findToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, token == self.findToken else { return }
            self.runFind(term, token: token)
        }
    }

    private func runFind(_ term: String, token: Int) {
        queue.async {
            let reply = self.bridge.find(term: term)
            DispatchQueue.main.async {
                guard token == self.findToken else { return }
                switch reply {
                case .findHits(let payload):
                    self.findHits = payload.hits
                    self.findIndex = 0
                    self.revealFindHit()
                case .failed(let message):
                    self.findHits = []
                    self.findIndex = 0
                    self.error = message
                default:
                    self.findHits = []
                    self.findIndex = 0
                }
            }
        }
    }

    /// ±1 with wraparound; the counter in the bar reads `findIndex`.
    func findStep(_ delta: Int) {
        guard !findHits.isEmpty else { return }
        let n = findHits.count
        findIndex = ((findIndex + delta) % n + n) % n
        revealFindHit()
    }

    private func revealFindHit() {
        guard findIndex >= 0, findIndex < findHits.count else { return }
        let hit = findHits[findIndex]
        pendingSelection = TextSelection(block: hit.block, start: hit.start, end: hit.end)
        pendingFocus = hit.block
    }

    // ─── M5 · attachments ────────────────────────────────────────────────────

    /// Where each attachment's bytes are, filled on demand: the editor asks for
    /// the ids a page names, and never for the ones it does not draw.
    @Published var attachments: [Int64: AttachmentInfo] = [:]
    /// A pick in flight: which block the file will land after, and whether the
    /// picture path should be tried first. Presented by the shell's importer.
    @Published var attachRequest: AttachRequest?

    private var attachmentRequests: Set<Int64> = []

    struct AttachRequest: Identifiable, Equatable {
        let block: Int64
        let imageOnly: Bool
        var id: String { "\(block)#\(imageOnly)" }
    }

    /// Ask for the paths of the attachments this page draws that are not known
    /// yet. Idempotent per id: a row that fails to resolve does not retry on
    /// every repaint.
    func ensureAttachmentPaths(_ ids: [Int64]) {
        let unknown = ids.filter { attachments[$0] == nil && !attachmentRequests.contains($0) }
        guard !unknown.isEmpty else { return }
        attachmentRequests.formUnion(unknown)
        queue.async {
            let reply = self.bridge.attachmentPaths(ids: unknown)
            DispatchQueue.main.async {
                self.attachmentRequests.subtract(unknown)
                if case .attachmentPaths(let map) = reply {
                    self.attachments.merge(map) { _, new in new }
                }
            }
        }
    }

    func requestAttachment(block: Int64, imageOnly: Bool) {
        attachRequest = AttachRequest(block: block, imageOnly: imageOnly)
    }

    /// The picker's answer. The URL is security-scoped — valid only until this
    /// call returns — so the bytes are copied into our own container first and
    /// Rust is handed a path it can open at its leisure.
    func importAttachment(block: Int64, image: Bool, url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let incoming = FileManager.default.temporaryDirectory
            .appendingPathComponent("incoming", isDirectory: true)
        try? FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        var name = url.lastPathComponent
        if name.isEmpty { name = image ? "image.png" : "file" }
        let destination = incoming.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
        } catch {
            self.error = "无法读取所选文件：\(error.localizedDescription)"
            return
        }
        let path = destination.path
        act { $0.importAttachment(block: block, path: path, image: image) }
    }

    func setImageWidth(_ block: Int64, percent: Int) {
        act { $0.setImageWidth(block: block, percent: percent) }
    }

    // ─── the plumbing ───────────────────────────────────────────────────────

    private func act(_ action: @escaping (Bridge) -> Reply) {
        queue.async {
            let reply = action(self.bridge)
            DispatchQueue.main.async { self.apply(reply) }
        }
    }

    private func command(_ action: @escaping (Bridge) -> Reply) {
        queue.async {
            let reply = action(self.bridge)
            DispatchQueue.main.async {
                self.apply(reply)
                if case .updated(let v, _) = reply, let line = v.notice, !line.isEmpty {
                    self.notice = line
                    self.lastNotice = line
                }
            }
        }
    }

    private func actCreatingBlock(_ action: @escaping (Bridge) -> Reply) {
        let known = Set((view?.blocks ?? []).map { $0.id })
        queue.async {
            let reply = action(self.bridge)
            DispatchQueue.main.async {
                self.apply(reply)
                if case .updated(let v, _) = reply {
                    if let fresh = v.blocks.first(where: { !known.contains($0.id) }) {
                        self.pendingFocus = fresh.id
                    }
                }
            }
        }
    }

    private func apply(_ reply: Reply) {
        switch reply {
        case .updated(let view, _):
            self.view = view
            self.error = nil
            adoptNotice(view.notice)
        case .done:
            self.error = nil
        case .failed(let message):
            self.error = message
        case .searchHits, .findHits:
            self.error = nil
        case .attachmentPaths:
            break
        }
    }

    private func adoptNotice(_ line: String?) {
        guard let line = line, !line.isEmpty, line != lastNotice else { return }
        notice = line
        lastNotice = line
    }

    private func flush() {
        queue.async { _ = self.bridge.flush() }
    }
}
