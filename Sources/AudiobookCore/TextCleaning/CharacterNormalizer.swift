import Foundation

/// Replaces characters that PDF extraction leaves behind with plain equivalents. Ligatures (U+FB00–FB06)
/// are expanded, soft hyphens, zero-width characters and U+0000 are removed, and Unicode spaces and
/// line or paragraph separators become a normal space. Runs of spaces collapse to one and the text is
/// trimmed. Nothing else changes: no NFKC or NFKD, so quotes, dashes and superscripts stay as they are. Pure.
public enum CharacterNormalizer {
    /// The normalized text, and `fixes`: how many characters were changed, removed or collapsed.
    public static func normalize(_ s: String) -> (text: String, fixes: Int) {
        var units: [Unit] = []
        units.reserveCapacity(s.unicodeScalars.count)
        var fixes = 0

        for scalar in s.unicodeScalars {
            let value = scalar.value
            if let expansion = ligatures[value] {
                units.append(Unit(text: expansion, changed: true))
            } else if removed.contains(value) {
                fixes += 1
            } else if value == 0x20 || spaces.contains(value) {
                if units.last?.text == " " {
                    fixes += 1  // collapsed into the space before it
                } else {
                    units.append(Unit(text: " ", changed: value != 0x20))
                }
            } else {
                units.append(Unit(text: String(Character(scalar)), changed: false))
            }
        }

        guard let first = units.firstIndex(where: { !isTrimmable($0) }),
              let last = units.lastIndex(where: { !isTrimmable($0) }) else {
            return ("", fixes + units.count)
        }
        let kept = units[first...last]
        fixes += (units.count - kept.count) + kept.filter { $0.changed }.count
        return (kept.map { $0.text }.joined(), fixes)
    }

    /// The normalized text without the count.
    public static func normalizedText(_ s: String) -> String {
        normalize(s).text
    }

    /// One original character after mapping. `changed` is true when it was replaced by different text.
    private struct Unit {
        let text: String
        let changed: Bool
    }

    private static func isTrimmable(_ unit: Unit) -> Bool {
        unit.text.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
    }

    private static let ligatures: [UInt32: String] = [
        0xFB00: "ff", 0xFB01: "fi", 0xFB02: "fl", 0xFB03: "ffi", 0xFB04: "ffl",
        0xFB05: "st", 0xFB06: "st",
    ]

    /// Soft hyphen, zero-width space, joiners, byte order mark and NUL.
    private static let removed: Set<UInt32> = [0x00AD, 0x200B, 0x200C, 0x200D, 0xFEFF, 0x0000]

    /// Non-breaking and other Unicode spaces, plus line and paragraph separators.
    private static let spaces: Set<UInt32> = Set([0x00A0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000])
        .union(0x2000...0x200A)
}
