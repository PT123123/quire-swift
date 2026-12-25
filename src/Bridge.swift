import Foundation

/// The typed face of the Rust bridge: one method per operation, each building
/// the request the Rust side expects (`rust/src/session.rs`'s `Request`).
///
/// The Rust side holds one session behind a mutex; `QuireSession` confines every
/// call to one serial queue, so the ordering the UI sees is the ordering it asked
/// for. Nothing here is thread-safe.
final class Bridge {
    private var handle: OpaquePointer?

    init() {
        handle = quire_create()
    }

    deinit {
        if let h = handle {
            quire_close(h)
        }
    }

    private func takeString(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
        guard let pointer = pointer else { return nil }
        defer { quire_free_string(pointer) }
        return String(cString: pointer)
    }

    func open(dataDir: String) -> Reply {
        guard let h = handle else { return .failed("桥接层不可用") }
        let raw = dataDir.withCString { quire_open(h, $0) }
        return parseReply(takeString(raw))
    }

    private func send(_ op: String, _ fields: [(String, Any)]) -> Reply {
        guard let h = handle else { return .failed("桥接层不可用") }
        var object: [String: Any] = ["op": op]
        for (key, value) in fields {
            object[key] = value
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let request = String(data: data, encoding: .utf8) else {
            return .failed("无法构造请求")
        }
        let raw = request.withCString { quire_dispatch(h, $0) }
        return parseReply(takeString(raw))
    }

    private func any(_ value: Int64?) -> Any {
        return value.map { NSNumber(value: $0) } ?? NSNull()
    }

    private func any(_ value: String?) -> Any {
        return value ?? NSNull()
    }

    func boot() -> Reply { send("boot", []) }
    func tick() -> Reply { send("tick", []) }
    func flush() -> Reply { send("flush", []) }

    // ─── M4 · search ────────────────────────────────────────────────────────

    /// The palette's query: FTS5 over the whole library, ranked, one hit per
    /// page with a snippet. Answered as `.searchHits`, never as a view.
    func search(query: String, limit: Int = 40) -> Reply {
        return send("search", [("query", query), ("limit", limit)])
    }

    /// The find bar's term: every occurrence inside the page that is already
    /// open, by block and byte range. Answered as `.findHits`.
    func find(term: String) -> Reply {
        return send("find", [("term", term)])
    }

    // ─── M5 · attachments ───────────────────────────────────────────────────

    /// A picked file, already copied where Rust can read it. Answered as a view:
    /// the block is inserted after `block`.
    func importAttachment(block: Int64, path: String, image: Bool) -> Reply {
        return send("importAttachment", [("block", block), ("path", path), ("image", image)])
    }

    /// Where those bytes are on disk, so `UIImage` can open them.
    func attachmentPaths(ids: [Int64]) -> Reply {
        return send("attachmentPaths", [("ids", ids)])
    }

    /// An image block's display width, in percent of the column.
    func setImageWidth(block: Int64, percent: Int) -> Reply {
        return send("setImageWidth", [("block", block), ("percent", percent)])
    }

    func openPage(_ page: Int64) -> Reply { send("openPage", [("page", page)]) }
    func createPage(parent: Int64?, title: String) -> Reply {
        send("createPage", [("parent", any(parent)), ("title", title)])
    }
    func renamePage(_ page: Int64, title: String) -> Reply {
        send("renamePage", [("page", page), ("title", title)])
    }
    func deletePage(_ page: Int64) -> Reply { send("deletePage", [("page", page)]) }
    func toggleFavorite(_ page: Int64) -> Reply { send("toggleFavorite", [("page", page)]) }
    func toggleExpanded(_ page: Int64) -> Reply { send("toggleExpanded", [("page", page)]) }
    func setPageLocked(_ page: Int64, locked: Bool) -> Reply {
        send("setPageLocked", [("page", page), ("locked", locked)])
    }
    func setTheme(_ theme: String) -> Reply { send("setTheme", [("theme", theme)]) }
    func setAutoInput(_ on: Bool) -> Reply { send("setAutoInput", [("on", on)]) }

    func setBlockText(_ block: Int64, text: String) -> Reply {
        send("setBlockText", [("block", block), ("text", text)])
    }
    func insertBlockAfter(_ block: Int64, kind: String, text: String = "") -> Reply {
        send("insertBlockAfter", [("block", block), ("kind", kind), ("text", text)])
    }
    func appendBlock(kind: String, text: String = "") -> Reply {
        send("appendBlock", [("kind", kind), ("text", text)])
    }
    func deleteBlock(_ block: Int64) -> Reply { send("deleteBlock", [("block", block)]) }
    func setBlockKind(_ block: Int64, kind: String) -> Reply {
        send("setBlockKind", [("block", block), ("kind", kind)])
    }
    func toggleChecked(_ block: Int64) -> Reply { send("toggleChecked", [("block", block)]) }
    func toggleFold(_ block: Int64) -> Reply { send("toggleFold", [("block", block)]) }
    func moveBlock(_ block: Int64, delta: Int) -> Reply {
        send("moveBlock", [("block", block), ("delta", delta)])
    }
    func moveBlockTo(_ block: Int64, index: Int) -> Reply {
        send("moveBlockTo", [("block", block), ("index", index)])
    }
    func indentList(_ block: Int64) -> Reply { send("indentList", [("block", block)]) }
    func outdentList(_ block: Int64) -> Reply { send("outdentList", [("block", block)]) }
    func undo() -> Reply { send("undo", []) }
    func redo() -> Reply { send("redo", []) }

    // ─── SPEC §四十一: notes and tasks ──────────────────────────────────────
    func orgAddNote(body: String, tags: String, ref: Int64? = nil) -> Reply {
        send("orgAddNote", [("body", body), ("tags", tags), ("ref", any(ref))])
    }
    func orgAddComment(parent: Int64, body: String, tags: String) -> Reply {
        send("orgAddNote", [("body", body), ("tags", tags), ("ref", parent)])
    }
    func orgNoteContent(note: Int64, body: String, tags: String) -> Reply {
        send("orgNoteContent", [("note", note), ("body", body), ("tags", tags)])
    }
    func orgNoteTitle(note: Int64, title: String) -> Reply {
        send("orgNoteTitle", [("note", note), ("title", title)])
    }
    func orgNoteBody(note: Int64, body: String) -> Reply {
        send("orgNoteBody", [("note", note), ("body", body)])
    }
    func orgNotePinned(note: Int64, pinned: Bool) -> Reply {
        send("orgNotePinned", [("note", note), ("pinned", pinned)])
    }
    func orgNoteTags(note: Int64, tags: String) -> Reply {
        send("orgNoteTags", [("note", note), ("tags", tags)])
    }
    func orgDeleteNote(note: Int64) -> Reply { send("orgDeleteNote", [("note", note)]) }

    func orgQuickAdd(list: Int64, title: String, tags: String, due: String?) -> Reply {
        send("orgQuickAdd", [("list", list), ("title", title), ("tags", tags), ("due", any(due))])
    }
    func orgTaskTitle(task: Int64, title: String) -> Reply {
        send("orgTaskTitle", [("task", task), ("title", title)])
    }
    func orgTaskNotes(task: Int64, notes: String) -> Reply {
        send("orgTaskNotes", [("task", task), ("notes", notes)])
    }
    func orgTaskDone(task: Int64, done: Bool) -> Reply {
        send("orgTaskDone", [("task", task), ("done", done)])
    }
    func orgTaskPriority(task: Int64, slot: Int) -> Reply {
        send("orgTaskPriority", [("task", task), ("slot", slot)])
    }
    func orgTaskDue(task: Int64, due: String) -> Reply {
        send("orgTaskDue", [("task", task), ("due", due)])
    }
    func orgTaskRepeat(task: Int64, slot: Int) -> Reply {
        send("orgTaskRepeat", [("task", task), ("slot", slot)])
    }
    func orgTaskTags(task: Int64, tags: String) -> Reply {
        send("orgTaskTags", [("task", task), ("tags", tags)])
    }
    func orgTaskList(task: Int64, list: Int64) -> Reply {
        send("orgTaskList", [("task", task), ("list", list)])
    }
    func orgDeleteTask(task: Int64) -> Reply { send("orgDeleteTask", [("task", task)]) }
    func orgSubtaskAdd(task: Int64) -> Reply { send("orgSubtaskAdd", [("task", task)]) }
    func orgSubtaskTitle(task: Int64, subtask: Int64, title: String) -> Reply {
        send("orgSubtaskTitle", [("task", task), ("subtask", subtask), ("title", title)])
    }
    func orgSubtaskDone(task: Int64, subtask: Int64, done: Bool) -> Reply {
        send("orgSubtaskDone", [("task", task), ("subtask", subtask), ("done", done)])
    }
    func orgSubtaskDelete(task: Int64, subtask: Int64) -> Reply {
        send("orgSubtaskDelete", [("task", task), ("subtask", subtask)])
    }
    func orgCreateList(name: String) -> Reply { send("orgCreateList", [("name", name)]) }
    func orgListName(list: Int64, name: String) -> Reply {
        send("orgListName", [("list", list), ("name", name)])
    }
    func orgListColor(list: Int64, slot: Int) -> Reply {
        send("orgListColor", [("list", list), ("slot", slot)])
    }
    func orgDeleteList(list: Int64) -> Reply { send("orgDeleteList", [("list", list)]) }
    func orgUndo() -> Reply { send("orgUndo", []) }
    func orgRedo() -> Reply { send("orgRedo", []) }

    func orgRestoreNote(note: Int64) -> Reply { send("orgRestoreNote", [("note", note)]) }
    func orgRestoreTask(task: Int64) -> Reply { send("orgRestoreTask", [("task", task)]) }
    func orgPurgeNote(note: Int64) -> Reply { send("orgPurgeNote", [("note", note)]) }
    func orgPurgeTask(task: Int64) -> Reply { send("orgPurgeTask", [("task", task)]) }
    func orgEmptyBin(task: Bool) -> Reply { send("orgEmptyBin", [("task", task)]) }
    func orgCommands(task: Bool, json: String) -> Reply {
        send("orgCommands", [("task", task), ("json", json)])
    }

    // ─── LAN sync ───────────────────────────────────────────────────────────
    func syncState() -> Reply { send("syncState", []) }
    func syncOpen() -> Reply { send("syncOpen", []) }
    func syncTransport(wifi: Bool, kick: Bool) -> Reply {
        send("syncTransport", [("wifi", wifi), ("kick", kick)])
    }
    func syncSetAuto(on: Bool) -> Reply { send("syncSetAuto", [("on", on)]) }
    func syncSetInterval(seconds: Int64) -> Reply {
        send("syncSetInterval", [("seconds", seconds)])
    }
    func syncSetName(name: String) -> Reply { send("syncSetName", [("name", name)]) }
    func syncPair(id: String) -> Reply { send("syncPair", [("id", id)]) }
    func syncNow(id: String) -> Reply { send("syncNow", [("id", id)]) }
    func syncNowAll() -> Reply { send("syncNowAll", []) }
    func syncForget(id: String) -> Reply { send("syncForget", [("id", id)]) }
    func syncQrPull(id: String, name: String, address: String) -> Reply {
        send("syncQrPull", [("id", id), ("name", name), ("address", address)])
    }
    func syncConnect(address: String) -> Reply {
        send("syncConnect", [("address", address)])
    }
}
