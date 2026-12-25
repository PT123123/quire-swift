import UIKit

// Byte offsets → UTF-16 indices.
//
// quire-core stores an inline mark's span as **byte** offsets into the block's
// UTF-8 text; UIKit measures text in UTF-16 code units. The two agree for ASCII,
// which is exactly how a bug here stays hidden until the first Chinese character:
// 你 is three bytes and one unit.

func utf16Index(_ text: String, _ byteOffset: Int) -> Int {
    if byteOffset <= 0 { return 0 }
    var bytes = 0
    var units = 0
    for scalar in text.unicodeScalars {
        if bytes >= byteOffset { break }
        let piece = String(scalar)
        bytes += piece.utf8.count
        units += scalar.value > 0xFFFF ? 2 : 1
    }
    return min(units, text.utf16.count)
}

/// Paint a block's inline marks onto an attributed string. Offsets are clamped
/// to the text's length; an unknown mark kind paints nothing.
func markedAttributedString(
    text: String,
    marks: [MarkRow],
    baseFont: UIFont,
    baseColor: UIColor,
    linkColor: UIColor,
    codeBackground: UIColor,
    muted: UIColor
) -> NSAttributedString {
    let result = NSMutableAttributedString(
        string: text,
        attributes: [.font: baseFont, .foregroundColor: baseColor]
    )
    let fullLength = (text as NSString).length
    for mark in marks {
        let start = min(utf16Index(text, mark.start), fullLength)
        let end = min(utf16Index(text, mark.end), fullLength)
        if start >= end { continue }
        let range = NSRange(location: start, length: end - start)
        switch mark.kind {
        case "bold":
            let size = baseFont.pointSize
            result.addAttribute(.font, value: UIFont.systemFont(ofSize: size, weight: .semibold), range: range)
        case "italic":
            let descriptor = baseFont.fontDescriptor.withSymbolicTraits(.traitItalic) ?? baseFont.fontDescriptor
            result.addAttribute(.font, value: UIFont(descriptor: descriptor, size: baseFont.pointSize), range: range)
        case "strike":
            result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case "code":
            let mono = UIFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .regular)
            result.addAttribute(.font, value: mono, range: range)
            result.addAttribute(.backgroundColor, value: codeBackground, range: range)
        case "link":
            result.addAttribute(.foregroundColor, value: linkColor, range: range)
            result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case "mention":
            result.addAttribute(.foregroundColor, value: linkColor, range: range)
        case "math":
            let descriptor = baseFont.fontDescriptor.withSymbolicTraits(.traitItalic) ?? baseFont.fontDescriptor
            result.addAttribute(.font, value: UIFont(descriptor: descriptor, size: baseFont.pointSize), range: range)
            result.addAttribute(.foregroundColor, value: muted, range: range)
        case "date":
            result.addAttribute(.foregroundColor, value: muted, range: range)
            result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        default:
            continue
        }
    }
    return result
}

/// The UIKit font that matches a block kind's QuireType style.
func blockUIFont(_ kind: String) -> UIFont {
    switch kind {
    case "heading_1": return UIFont.systemFont(ofSize: 28, weight: .semibold)
    case "heading_2": return UIFont.systemFont(ofSize: 22, weight: .semibold)
    case "heading_3": return UIFont.systemFont(ofSize: 18, weight: .semibold)
    case "code": return UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    case "quote":
        let base = UIFont.systemFont(ofSize: 16)
        let descriptor = base.fontDescriptor.withSymbolicTraits(.traitItalic) ?? base.fontDescriptor
        return UIFont(descriptor: descriptor, size: 16)
    case "pageTitle": return UIFont.systemFont(ofSize: 30, weight: .semibold)
    default: return UIFont.systemFont(ofSize: 16)
    }
}

/// The palette's one green Material's scheme does not carry: 低 priority.
let orgSuccess = UIColor(red: 0x3F / 255.0, green: 0xB9 / 255.0, blue: 0x50 / 255.0, alpha: 1)
