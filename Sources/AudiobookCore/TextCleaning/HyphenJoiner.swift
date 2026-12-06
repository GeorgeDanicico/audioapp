import Foundation
import AppKit

/// Step 5: joins words hyphenated at a line or page end.
///
/// Works on `DraftParagraph.lines` (page breaks already merged) and rebuilds `text` from them.
/// A line ending in `-` or U+2010 (directly after a letter) followed by a line starting with a lowercase letter is a
/// candidate: the joined word is looked up first; if it is a word the hyphen goes ("infor-" + "mation"); else if both
/// parts are words the hyphen stays ("self-" + "evident"); else the lines are joined unless the first part is a true
/// compound prefix. A hyphen before an uppercase letter stays and the lines join without a space ("anti-American").
public struct HyphenJoiner: Sendable {
    public typealias WordCheck = @Sendable (String) -> Bool

    /// Prefixes that form hyphenated compounds, so an unknown remainder keeps the hyphen ("self-xyzzy").
    /// "re" and "pre" are left out on purpose: they usually join ("recover", "prepare").
    public static let compoundPrefixes: Set<String> = [
        "self", "well", "non", "co", "ex", "all", "half", "cross", "long", "short", "high", "low",
        "semi", "anti", "multi", "post", "ill", "quasi", "ultra", "vice", "old", "full", "part",
    ]

    private enum Decision: Sendable { case join, keep }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var map: [String: Decision] = [:]
        func get(_ k: String) -> Decision? { lock.lock(); defer { lock.unlock() }; return map[k] }
        func set(_ k: String, _ v: Decision) { lock.lock(); defer { lock.unlock() }; map[k] = v }
    }

    private let isWord: WordCheck
    private let cache = Cache()

    /// - Parameters:
    ///   - language: BCP-47 / spell-checker language code (for example "en", "de"); nil or unavailable falls back to English.
    ///   - isWord: replaces the system spell checker (used by tests).
    public init(language: String? = nil, isWord: WordCheck? = nil) {
        self.isWord = isWord ?? SystemSpellChecker.checker(language: language)
    }

    public func join(_ paragraphs: [DraftParagraph], stats: inout CleanupStats) -> [DraftParagraph] {
        paragraphs.map { p in
            guard !p.lines.isEmpty else { return p }
            var q = p
            q.text = rebuild(p.lines, stats: &stats)
            return q
        }
    }

    private func rebuild(_ rawLines: [String], stats: inout CleanupStats) -> String {
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard var current = lines.first else { return "" }
        for next in lines.dropFirst() {
            guard let last = current.last, last == "-" || last == "\u{2010}",
                  let before = current.dropLast().last, before.isLetter,
                  let first = next.first else {
                current += " " + next
                continue
            }
            if first.isUppercase {
                current += next
                stats.hyphensKept += 1
                continue
            }
            guard first.isLowercase else { current += " " + next; continue }
            let head = String(current.dropLast().reversed().prefix(while: { $0.isLetter }).reversed())
            let tail = String(next.prefix(while: { $0.isLetter }))
            switch decide(head, tail) {
            case .join:
                current.removeLast()
                current += next
                stats.hyphensJoined += 1
            case .keep:
                current += next
                stats.hyphensKept += 1
            }
        }
        return current
    }

    private func decide(_ head: String, _ tail: String) -> Decision {
        let a = head.lowercased(), b = tail.lowercased()
        let key = a + "\u{0}" + b
        if let d = cache.get(key) { return d }
        let d: Decision
        if isWord(a + b) { d = .join }
        else if isWord(a) && isWord(b) { d = .keep }
        else if Self.compoundPrefixes.contains(a) { d = .keep }
        else { d = .join }
        cache.set(key, d)
        return d
    }
}

/// `NSSpellChecker` behind a lock (it is not documented as thread safe). Also used by ingest's drop-cap joining.
enum SystemSpellChecker {
    private static let lock = NSLock()

    static func checker(language: String?) -> HyphenJoiner.WordCheck {
        return { word in
            lock.lock(); defer { lock.unlock() }
            let sc = NSSpellChecker.shared
            let wanted = language ?? "en"
            let lang = sc.availableLanguages.first { $0 == wanted }
                ?? sc.availableLanguages.first { $0.hasPrefix(wanted + "_") || $0.hasPrefix(wanted + "-") }
                ?? sc.availableLanguages.first { $0.hasPrefix("en") }
            let r = sc.checkSpelling(of: word, startingAt: 0, language: lang, wrap: false,
                                     inSpellDocumentWithTag: 0, wordCount: nil)
            return r.location == NSNotFound
        }
    }
}
