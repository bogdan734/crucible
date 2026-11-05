import Foundation

extension Component {
    /// Copies of `components` (the root first, parents before children) under the ids in `renamed`. The root goes under
    /// `parent`, the others under the copies of their parents. A formula that names a copied component follows it to
    /// its new id; one that names anything else keeps its names.
    public static func copies(of components: [Component], as renamed: [ComponentID: ComponentID], under parent: ComponentID?) -> [Component] {
        components.map { old in
            var copy = Component(
                id: renamed[old.id] ?? old.id, kind: old.kind, name: old.name,
                parent: old.parent.flatMap { renamed[$0] } ?? parent, values: old.values, formulas: [:], custom: old.custom)
            copy.formulas = old.formulas.mapValues { Formula(renaming($0.text, renamed)) }
            return copy
        }
    }

    /// `old.key` becomes `new.key` wherever `old` stands as a whole name.
    private static func renaming(_ text: String, _ renamed: [ComponentID: ComponentID]) -> String {
        var result = text
        for (old, new) in renamed.sorted(by: { $0.key.raw.count > $1.key.raw.count }) where old != new {
            let pattern = "(?<![\\p{L}\\p{N}_.])" + NSRegularExpression.escapedPattern(for: old.raw) + "(?=\\.)"
            result = result.replacingOccurrences(of: pattern, with: new.raw, options: .regularExpression)
        }
        return result
    }
}
