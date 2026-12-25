import Foundation

// The wire shape, decoded. Hand-written from JSONSerialization for the same
// reason the Android shell parses org.json by hand: the payloads are flat, this
// is the only place JSON is touched, and every position and length here is a
// **byte** offset (quire-core stores inline marks in UTF-8 bytes).

typealias JSON = [String: Any]

func jstr(_ d: JSON, _ key: String, _ fallback: String = "") -> String {
    if let s = d[key] as? String { return s }
    return fallback
}

func jbool(_ d: JSON, _ key: String, _ fallback: Bool = false) -> Bool {
    if let n = d[key] as? NSNumber { return n.boolValue }
    return fallback
}

func jint(_ d: JSON, _ key: String, _ fallback: Int = 0) -> Int {
    if let n = d[key] as? NSNumber { return n.intValue }
    return fallback
}

func jlong(_ d: JSON, _ key: String, _ fallback: Int64 = 0) -> Int64 {
    if let n = d[key] as? NSNumber { return n.int64Value }
    return fallback
}

func joptLong(_ d: JSON, _ key: String) -> Int64? {
    if let n = d[key] as? NSNumber { return n.int64Value }
    return nil
}

func jarr(_ d: JSON, _ key: String) -> [Any] {
    return d[key] as? [Any] ?? []
}

func jstrings(_ d: JSON, _ key: String) -> [String] {
    return jarr(d, key).compactMap { $0 as? String }
}

func jlongs(_ d: JSON, _ key: String) -> [Int64] {
    return jarr(d, key).compactMap { ($0 as? NSNumber)?.int64Value }
}

func jdicts(_ d: JSON, _ key: String) -> [JSON] {
    return jarr(d, key).compactMap { $0 as? JSON }
}

struct MarkRow: Equatable {
    let start: Int
    let end: Int
    let kind: String
    let url: String
}

struct PageRow: Identifiable {
    let id: Int64
    let title: String
    let depth: Int
    let parent: Int64?
    let favorite: Bool
    let expanded: Bool
    let hasChildren: Bool
    let icon: String
    let locked: Bool

    /// What the row draws when the page has no icon: its title's first character.
    var initial: String {
        guard let first = title.first else { return "" }
        return String(first)
    }
}

struct BlockRow: Identifiable {
    let id: Int64
    let kind: String
    let text: String
    let checked: Bool
    let depth: Int
    let parent: Int64?
    let folded: Bool
    let hasChildren: Bool
    let lang: String
    let color: Int
    let background: Int
    let pageRef: Int64?
    let dbRef: Int64?
    let attachment: Int64?
    let imgPercent: Int
    let marks: [MarkRow]

    var isTextual: Bool {
        switch kind {
        case "divider", "image", "file", "table", "table_cell", "columns", "column",
             "toc", "database", "synced", "page", "embed", "math":
            return false
        default:
            return true
        }
    }
}

struct OrgNote: Identifiable {
    let id: Int64
    let uuid: String
    let title: String
    let body: String
    let pinned: Bool
    let tags: [String]
    let created: Int64
    let edited: Int64
    let ref: Int64?
    let deletedAt: Int64?
}

struct OrgSubtask: Identifiable {
    let id: Int64
    let title: String
    let done: Bool
}

struct OrgTask: Identifiable {
    let id: Int64
    let uuid: String
    let list: Int64
    let title: String
    let notes: String
    let priority: String
    let due: String?
    let repeatRule: String
    let done: Bool
    let completedAt: Int64?
    let tags: [String]
    let subtasks: [OrgSubtask]
    let created: Int64
    let edited: Int64
    let ord: Int64
    let deletedAt: Int64?
}

struct OrgList: Identifiable {
    let id: Int64
    let name: String
    let color: Int
    let ord: Int64
}

struct OrgCatalog {
    let notes: [OrgNote]
    let tasks: [OrgTask]
    let lists: [OrgList]

    static let empty = OrgCatalog(notes: [], tasks: [], lists: [])
}

struct SyncRow: Identifiable {
    let id: String
    let name: String
    let kind: String
    let address: String
    let paired: Bool
    let online: Bool
    let lastSync: String
    let selfDevice: Bool
}

struct SyncLogRow: Identifiable {
    let id = UUID()
    let at: String
    let peer: String
    let ok: Bool
    let message: String
}

struct SyncState {
    let running: Bool
    let unsyncable: String?
    let selfId: String
    let selfName: String
    let selfAddress: String
    let auto: Bool
    let interval: Int64
    let effectiveInterval: Int64
    let onWifi: Bool
    let port: Int
    let discoveryPort: Int
    let busy: Bool
    let status: String
    let rows: [SyncRow]
    let log: [SyncLogRow]

    var devices: [SyncRow] { rows.filter { !$0.selfDevice } }

    static let empty = SyncState(
        running: false,
        unsyncable: nil,
        selfId: "",
        selfName: "",
        selfAddress: "",
        auto: true,
        interval: 60,
        effectiveInterval: 60,
        onWifi: false,
        port: 5878,
        discoveryPort: 5879,
        busy: false,
        status: "",
        rows: [],
        log: []
    )
}

struct QuireView {
    let pages: [PageRow]
    let blocks: [BlockRow]
    let activePage: Int64?
    let title: String
    let icon: String
    let locked: Bool
    let theme: String
    let autoInput: Bool
    let recents: [Int64]
    let favorites: [Int64]
    let canUndo: Bool
    let canRedo: Bool
    let orgCanUndo: Bool
    let orgCanRedo: Bool
    let notice: String?
    let pageCount: Int
    let org: OrgCatalog
    let sync: SyncState
}

enum Reply {
    case updated(QuireView, String)
    case done
    case failed(String)
    /// A `hits` list from `search` (the palette) or `find` (the in-page bar).
    /// Neither request changes the document, so neither echoes a view.
    case searchHits([SearchHit])
    case findHits(FindPayload)
    /// M5: where a set of attachments' bytes are, keyed by id.
    case attachmentPaths([Int64: AttachmentInfo])
}

func parseReply(_ raw: String?) -> Reply {
    guard let raw = raw else {
        return .failed("桥接层不可用（native 库未加载）")
    }
    guard let data = raw.data(using: .utf8),
          let any = try? JSONSerialization.jsonObject(with: data),
          let json = any as? JSON else {
        return .failed("桥接层返回了无法解析的内容")
    }
    if !jbool(json, "ok", false) {
        let msg = jstr(json, "error")
        return .failed(msg.isEmpty ? "未知错误" : msg)
    }
    if let hits = json["hits"] as? JSON {
        // `find` answers with a term and a total; `search` answers with a query.
        if hits["term"] != nil {
            return .findHits(parseFind(hits))
        }
        return .searchHits(jdicts(hits, "hits").map(parseSearchHit))
    }
    if let data = json["data"] as? JSON {
        return .attachmentPaths(parseAttachmentPaths(data))
    }
    guard let viewJson = json["view"] as? JSON else { return .done }
    return .updated(parseView(viewJson), jstr(json, "notice"))
}

private func parseView(_ json: JSON) -> QuireView {
    let noticeText = jstr(json, "notice")
    return QuireView(
        pages: jdicts(json, "pages").map(parsePage),
        blocks: jdicts(json, "blocks").map(parseBlock),
        activePage: joptLong(json, "activePage"),
        title: jstr(json, "title"),
        icon: jstr(json, "icon"),
        locked: jbool(json, "locked"),
        theme: jstr(json, "theme", "midnight"),
        autoInput: jbool(json, "autoInput", true),
        recents: jlongs(json, "recents"),
        favorites: jlongs(json, "favorites"),
        canUndo: jbool(json, "canUndo"),
        canRedo: jbool(json, "canRedo"),
        orgCanUndo: jbool(json, "orgCanUndo"),
        orgCanRedo: jbool(json, "orgCanRedo"),
        notice: noticeText.isEmpty ? nil : noticeText,
        pageCount: jint(json, "pageCount"),
        org: (json["org"] as? JSON).map(parseOrg) ?? .empty,
        sync: (json["sync"] as? JSON).map(parseSync) ?? .empty
    )
}

private func parsePage(_ json: JSON) -> PageRow {
    return PageRow(
        id: jlong(json, "id"),
        title: jstr(json, "title"),
        depth: jint(json, "depth"),
        parent: joptLong(json, "parent"),
        favorite: jbool(json, "favorite"),
        expanded: jbool(json, "expanded"),
        hasChildren: jbool(json, "hasChildren"),
        icon: jstr(json, "icon"),
        locked: jbool(json, "locked")
    )
}

private func parseBlock(_ json: JSON) -> BlockRow {
    return BlockRow(
        id: jlong(json, "id"),
        kind: jstr(json, "kind", "paragraph"),
        text: jstr(json, "text"),
        checked: jbool(json, "checked"),
        depth: jint(json, "depth"),
        parent: joptLong(json, "parent"),
        folded: jbool(json, "folded"),
        hasChildren: jbool(json, "hasChildren"),
        lang: jstr(json, "lang"),
        color: jint(json, "color"),
        background: jint(json, "background"),
        pageRef: joptLong(json, "pageRef"),
        dbRef: joptLong(json, "dbRef"),
        attachment: joptLong(json, "attachment"),
        imgPercent: jint(json, "imgPercent", 100),
        marks: jdicts(json, "marks").map(parseMark)
    )
}

private func parseMark(_ json: JSON) -> MarkRow {
    return MarkRow(
        start: jint(json, "start"),
        end: jint(json, "end"),
        kind: jstr(json, "kind"),
        url: jstr(json, "url")
    )
}

private func parseOrg(_ json: JSON) -> OrgCatalog {
    return OrgCatalog(
        notes: jdicts(json, "notes").map(parseNote),
        tasks: jdicts(json, "tasks").map(parseTask),
        lists: jdicts(json, "lists").map(parseList)
    )
}

private func parseNote(_ json: JSON) -> OrgNote {
    return OrgNote(
        id: jlong(json, "id"),
        uuid: jstr(json, "uuid"),
        title: jstr(json, "title"),
        body: jstr(json, "body"),
        pinned: jbool(json, "pinned"),
        tags: jstrings(json, "tags"),
        created: jlong(json, "created"),
        edited: jlong(json, "edited"),
        ref: joptLong(json, "ref"),
        deletedAt: joptLong(json, "deletedAt")
    )
}

private func parseTask(_ json: JSON) -> OrgTask {
    let dueText = jstr(json, "due")
    return OrgTask(
        id: jlong(json, "id"),
        uuid: jstr(json, "uuid"),
        list: jlong(json, "list"),
        title: jstr(json, "title"),
        notes: jstr(json, "notes"),
        priority: jstr(json, "priority", "none"),
        due: dueText.isEmpty ? nil : dueText,
        repeatRule: jstr(json, "repeat", "none"),
        done: jbool(json, "done"),
        completedAt: joptLong(json, "completedAt"),
        tags: jstrings(json, "tags"),
        subtasks: jdicts(json, "subtasks").map(parseSubtask),
        created: jlong(json, "created"),
        edited: jlong(json, "edited"),
        ord: jlong(json, "ord"),
        deletedAt: joptLong(json, "deletedAt")
    )
}

private func parseSubtask(_ json: JSON) -> OrgSubtask {
    return OrgSubtask(id: jlong(json, "id"), title: jstr(json, "title"), done: jbool(json, "done"))
}

private func parseList(_ json: JSON) -> OrgList {
    return OrgList(id: jlong(json, "id"), name: jstr(json, "name"), color: jint(json, "color"), ord: jlong(json, "ord"))
}

private func parseSync(_ json: JSON) -> SyncState {
    let unsync = jstr(json, "unsyncable")
    let interval = jlong(json, "interval", 60)
    return SyncState(
        running: jbool(json, "running"),
        unsyncable: unsync.isEmpty ? nil : unsync,
        selfId: jstr(json, "selfId"),
        selfName: jstr(json, "selfName"),
        selfAddress: jstr(json, "selfAddress"),
        auto: jbool(json, "auto", true),
        interval: interval,
        effectiveInterval: jlong(json, "effectiveInterval", interval),
        onWifi: jbool(json, "onWifi"),
        port: jint(json, "port", 5878),
        discoveryPort: jint(json, "discoveryPort", 5879),
        busy: jbool(json, "busy"),
        status: jstr(json, "status"),
        rows: jdicts(json, "rows").map(parseSyncRow),
        log: jdicts(json, "log").map(parseSyncLog)
    )
}

private func parseSyncRow(_ json: JSON) -> SyncRow {
    return SyncRow(
        id: jstr(json, "id"),
        name: jstr(json, "name"),
        kind: jstr(json, "kind"),
        address: jstr(json, "address"),
        paired: jbool(json, "paired"),
        online: jbool(json, "online"),
        lastSync: jstr(json, "lastSync"),
        selfDevice: jbool(json, "selfDevice")
    )
}

private func parseSyncLog(_ json: JSON) -> SyncLogRow {
    return SyncLogRow(
        at: jstr(json, "at"),
        peer: jstr(json, "peer"),
        ok: jbool(json, "ok"),
        message: jstr(json, "message")
    )
}
