import Foundation

/// Folds text so that ru, uk and en spellings compare loosely.
enum TextNormalizer {
    /// Lowercase words without diacritics (ё→е, й→и), with і/ї→и, є→е, ґ→г and apostrophes dropped.
    static func words(_ text: String) -> [String] {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "і", with: "и")
            .replacingOccurrences(of: "є", with: "е")
            .replacingOccurrences(of: "ґ", with: "г")
        let letters = CharacterSet.alphanumerics
        let cleaned = String(String.UnicodeScalarView(folded.unicodeScalars.filter { letters.contains($0) || $0 == " " }))
        return cleaned.split(separator: " ").map(String.init)
    }

    /// Optimal string alignment distance: insertions, deletions, substitutions and adjacent swaps.
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous2 = [Int](repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [Int](repeating: 0, count: b.count + 1)
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    current[j] = min(current[j], previous2[j - 2] + 1)
                }
            }
            previous2 = previous
            previous = current
        }
        return previous[b.count]
    }
}
