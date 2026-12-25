import Foundation

// What the compose sheet's toolbar does to the text, and how a note's tags are
// read out of it. Pure functions over (text, UTF-16 selection), kept here so the
// five keys can be reasoned about without a UI — the rules are the Android
// shell's `MarkdownText.kt` and the reference app's own.

enum MarkdownText {
    struct Edit {
        let text: String
        let start: Int
        let end: Int
    }

    private static let headingPattern = try! NSRegularExpression(pattern: "^(#{1,6})\\s+")
    private static let bulletPattern = try! NSRegularExpression(pattern: "^[-*+]\\s+")
    private static let orderedPattern = try! NSRegularExpression(pattern: "^\\d+[.)]\\s+")
    private static let anyPrefixPattern = try! NSRegularExpression(pattern: "^(#{1,6}\\s+|[-*+]\\s+|\\d+[.)]\\s+)")

    private static func firstMatch(_ regex: NSRegularExpression, _ line: String) -> NSTextCheckingResult? {
        return regex.firstMatch(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length))
    }

    private static func matches(_ regex: NSRegularExpression, _ line: String) -> Bool {
        return firstMatch(regex, line) != nil
    }

    private static func replaceFirst(_ regex: NSRegularExpression, _ line: String, _ replacement: String) -> String {
        let range = NSRange(location: 0, length: (line as NSString).length)
        return regex.stringByReplacingMatches(in: line, options: [], range: range, withTemplate: replacement)
    }

    static func insert(text: String, start: Int, end: Int, what: String) -> Edit {
        let ns = text as NSString
        let from = min(max(start, 0), ns.length)
        let to = min(max(end, from), ns.length)
        let out = ns.substring(to: from) + what + ns.substring(from: to)
        return Edit(text: out, start: from + what.utf16.count, end: from + what.utf16.count)
    }

    static func toggleWrap(text: String, start: Int, end: Int, marker: String) -> Edit {
        let ns = text as NSString
        let from = min(max(start, 0), ns.length)
        let to = min(max(end, from), ns.length)

        if from == to {
            let out = ns.substring(to: from) + marker + marker + ns.substring(from: to)
            let caret = from + marker.utf16.count
            return Edit(text: out, start: caret, end: caret)
        }

        let selection = ns.substring(with: NSRange(location: from, length: to - from))
        let markerLen = marker.utf16.count
        if selection.utf16.count >= markerLen * 2 &&
            selection.hasPrefix(marker) && selection.hasSuffix(marker) {
            let inner = String(selection.dropFirst(marker.count).dropLast(marker.count))
            let out = ns.substring(to: from) + inner + ns.substring(from: to)
            return Edit(text: out, start: from, end: from + inner.utf16.count)
        }
        let beforeStart = max(from - markerLen, 0)
        let before = ns.substring(with: NSRange(location: beforeStart, length: from - beforeStart))
        let afterEnd = min(to + markerLen, ns.length)
        let after = ns.substring(with: NSRange(location: to, length: afterEnd - to))
        if before == marker && after == marker {
            let out = ns.substring(to: from - markerLen) + selection + ns.substring(from: to + markerLen)
            return Edit(text: out, start: from - markerLen, end: to - markerLen)
        }

        let out = ns.substring(to: from) + marker + selection + marker + ns.substring(from: to)
        return Edit(text: out, start: from + markerLen, end: to + markerLen)
    }

    static func cycleHeading(text: String, start: Int, end: Int) -> Edit {
        return applyToLines(text, start, end) { lines in
            return lines.map { line in
                let level = firstMatch(headingPattern, line)?.range(at: 1).length ?? 0
                let rest = replaceFirst(anyPrefixPattern, line, "")
                if level == 0 { return "# " + rest }
                if level >= 3 { return rest }
                return String(repeating: "#", count: level + 1) + " " + rest
            }
        }
    }

    static func toggleBullet(text: String, start: Int, end: Int) -> Edit {
        return applyToLines(text, start, end) { lines in
            let nonBlank = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if !nonBlank.isEmpty && nonBlank.allSatisfy({ matches(bulletPattern, $0) }) {
                return lines.map { replaceFirst(bulletPattern, $0, "") }
            }
            return lines.map { line in
                if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
                return "- " + replaceFirst(anyPrefixPattern, line, "")
            }
        }
    }

    static func toggleOrdered(text: String, start: Int, end: Int) -> Edit {
        return applyToLines(text, start, end) { lines in
            let nonBlank = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if !nonBlank.isEmpty && nonBlank.allSatisfy({ matches(orderedPattern, $0) }) {
                return lines.map { replaceFirst(orderedPattern, $0, "") }
            }
            var n = 0
            return lines.map { line in
                if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
                n += 1
                return "\(n). " + replaceFirst(anyPrefixPattern, line, "")
            }
        }
    }

    /// The `#tag` tokens a note's text names, in first-seen order and without `#`.
    static func tagTokens(_ text: String) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        let separators: Set<Character> = [" ", "\n", "\t", "，", ",", "、"]
        var current = ""
        var tokens: [String] = []
        for ch in text {
            if separators.contains(ch) {
                if !current.isEmpty { tokens.append(current) }
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }

        let trimSet = CharacterSet(charactersIn: ".。!！?？)）:：;；")
        for token in tokens {
            if !token.hasPrefix("#") || token.count < 2 { continue }
            let raw = String(token.dropFirst())
            let name = raw.trimmingCharacters(in: trimSet)
            if name.isEmpty { continue }
            if name.allSatisfy({ $0.isNumber }) { continue }
            if seen.insert(name).inserted { out.append(name) }
        }
        return out
    }

    static func tagString(_ text: String) -> String {
        return tagTokens(text).joined(separator: ", ")
    }

    private static func applyToLines(_ text: String, _ start: Int, _ end: Int, _ transform: ([String]) -> [String]) -> Edit {
        let ns = text as NSString
        let from = min(max(start, 0), ns.length)
        let to = min(max(end, from), ns.length)
        let hadSelection = from != to

        let regionStart: Int
        if from > 0 {
            let before = ns.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: from))
            regionStart = before.location == NSNotFound ? 0 : before.location + 1
        } else {
            regionStart = 0
        }
        let after = ns.range(of: "\n", options: [], range: NSRange(location: to, length: ns.length - to))
        let regionEnd = after.location == NSNotFound ? ns.length : after.location

        let region = ns.substring(with: NSRange(location: regionStart, length: regionEnd - regionStart))
        let rewritten = transform(region.components(separatedBy: "\n")).joined(separator: "\n")
        if rewritten == region { return Edit(text: text, start: from, end: to) }

        let out = ns.substring(to: regionStart) + rewritten + ns.substring(from: regionEnd)
        let rewrittenLen = rewritten.utf16.count
        if hadSelection {
            return Edit(text: out, start: regionStart, end: regionStart + rewrittenLen)
        }
        return Edit(text: out, start: regionStart + rewrittenLen, end: regionStart + rewrittenLen)
    }
}
