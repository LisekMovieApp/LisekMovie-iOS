import Foundation

/// Text that comes from somebody else, made safe to show: no control characters, none of
/// the invisible ones that reorder it, and not too long. Always shown as plain text.
enum PlainText {
    /// One line of at most `max` characters.
    static func line(_ text: String?, _ max: Int) -> String { clean(text, max, breaks: false) }

    /// Text that keeps its line breaks.
    static func lines(_ text: String?, _ max: Int) -> String { clean(text, max, breaks: true) }

    private static func clean(_ text: String?, _ max: Int, breaks: Bool) -> String {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var kept = String.UnicodeScalarView()
        for c in trimmed.unicodeScalars where (breaks && c == "\n") || (!isControl(c) && !isInvisible(c)) {
            if kept.count == max { break }
            kept.append(c)
        }
        return String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isControl(_ c: Unicode.Scalar) -> Bool {
        c.value < 0x20 || (0x7F...0x9F).contains(c.value)
    }

    private static func isInvisible(_ c: Unicode.Scalar) -> Bool {
        (0x200B...0x200F).contains(c.value) || (0x202A...0x202E).contains(c.value) || (0x2060...0x2069).contains(c.value)
    }
}
