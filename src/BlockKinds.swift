import SwiftUI

// What each quire-core block kind looks like as a row, and what the picker
// calls it. The kind strings are the ones BlockKind::as_str stores.

enum BlockKinds {
    static let picker: [(String, String)] = [
        ("paragraph", "正文"),
        ("heading_1", "标题 1"),
        ("heading_2", "标题 2"),
        ("heading_3", "标题 3"),
        ("bullet", "项目符号"),
        ("numbered", "编号列表"),
        ("todo", "待办事项"),
        ("quote", "引用"),
        ("code", "代码块"),
        ("callout", "提示框"),
        ("toggle", "折叠列表"),
        ("divider", "分隔线")
    ]

    static let indentPerDepth: CGFloat = 18

    private static let markers: [String: String] = [
        "bullet": "•",
        "quote": "❝",
        "callout": "💡",
        "page": "📄",
        "link": "🔗",
        "image": "🖼",
        "file": "📎",
        "table": "▦",
        "columns": "▥",
        "column": "▥",
        "table_cell": "▫",
        "math": "∑",
        "toc": "≡",
        "embed": "🔗",
        "synced": "⧉",
        "database": "▦"
    ]

    private static let labels: [String: String] = [
        "table": "表格",
        "columns": "分栏",
        "column": "分栏",
        "table_cell": "单元格",
        "math": "公式",
        "toc": "目录",
        "embed": "链接卡片",
        "synced": "同步块",
        "database": "数据库",
        "image": "图片",
        "file": "文件",
        "page": "子页面",
        "link": "页面链接"
    ]

    static func isPlaceholder(_ kind: String) -> Bool {
        return labels[kind] != nil
    }

    static func label(_ kind: String) -> String {
        if let found = picker.first(where: { $0.0 == kind }) { return found.1 }
        return labels[kind] ?? kind
    }

    static func marker(_ kind: String) -> String {
        return markers[kind] ?? ""
    }

    static func font(_ kind: String) -> Font {
        switch kind {
        case "heading_1": return QuireType.h1
        case "heading_2": return QuireType.h2
        case "heading_3": return QuireType.h3
        case "code": return QuireType.code
        default: return QuireType.body
        }
    }

    static func isCheckable(_ kind: String) -> Bool {
        return kind == "todo"
    }
}

/// The page tree, as the drawer draws it: deleting one page takes its whole
/// subtree, so the rows on their way out have to take their descendants too.
enum PageTree {
    static func subtreeIds(_ pages: [PageRow], _ root: Int64) -> Set<Int64> {
        var parents: [Int64: Int64?] = [:]
        for page in pages { parents[page.id] = page.parent }
        var hidden = Set<Int64>()
        for page in pages {
            var current: Int64? = page.id
            while let id = current {
                if id == root {
                    hidden.insert(page.id)
                    break
                }
                current = parents[id] ?? nil
                if current == nil { break }
            }
        }
        return hidden
    }
}

/// The address as the system should be asked to open it.
func withScheme(_ url: String) -> String {
    let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed.contains("://") || trimmed.hasPrefix("mailto:") { return trimmed }
    return "https://" + trimmed
}

/// The only addresses this shell will hand to the system.
func isOpenable(_ url: String) -> Bool {
    let t = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return t.hasPrefix("http://") || t.hasPrefix("https://") || t.hasPrefix("mailto:")
}
