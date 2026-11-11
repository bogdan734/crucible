import Foundation

extension CADSheet {
    /// One number of the ordinates of an axis. `at` is where its line stands along the axis and `extent` how far the number runs along
    /// it, on the paper in mm. `essential` is the corner and the holes, which are written whatever the crowd; the edges are not.
    struct OrdinateLabel: Equatable {
        var at: Double
        var extent: Double
        var essential: Bool
    }

    /// Where a number stands against its line: over the end of it, or beside it, the number on the lower or the higher side of the line.
    enum OrdinateSide: CaseIterable {
        case over, low, high
    }

    /// The level a number stands on (0 is the nearest the view) and its side of its line.
    struct OrdinateSlot: Equatable {
        var level: Int
        var side: OrdinateSide
    }

    /// How far a number beside its line keeps from it, and how far two numbers, or a line and a number, keep apart, in mm.
    private static let lineGap = 0.6
    private static let labelGap = 0.5
    /// The most places looked at for one arrangement before it is given up as having none.
    private static let searchLimit = 20_000

    /// Where each number stands, in the order of `labels`, which run along the axis from low to high; nil for one that is left out. Numbers
    /// that would run into each other lean away from their lines, then go up to a second level, of `levels` at most, and a line that runs
    /// out to a level crosses no number on a level below it. When that cannot be done the edges nearest to another number are left
    /// out, one by one; when even the essential numbers do not part, each takes the place where it meets least. `blocked` are places that
    /// are taken already, on the first level over their line, like the mark of a cut: no number runs into them, and no line crosses them.
    static func arrange(_ labels: [OrdinateLabel], levels: Int, blocked: [OrdinateLabel] = []) -> [OrdinateSlot?] {
        var kept = Array(labels.indices)
        while true {
            for limit in 1...max(levels, 1) {
                if let slots = search(kept.map { labels[$0] }, levels: limit, blocked: blocked) {
                    var result = [OrdinateSlot?](repeating: nil, count: labels.count)
                    for (index, slot) in zip(kept, slots) { result[index] = slot }
                    return result
                }
            }
            func room(_ index: Int) -> Double {
                kept.filter { $0 != index }.map { abs(labels[$0].at - labels[index].at) - (labels[$0].extent + labels[index].extent) / 2 }.min() ?? .infinity
            }
            guard let drop = kept.filter({ !labels[$0].essential }).min(by: { room($0) < room($1) }) else { break }
            kept.removeAll { $0 == drop }
        }
        return meeting(labels, levels: levels, blocked: blocked)
    }

    /// The first arrangement found, trying each number over its line before beside it and the lower levels before the higher.
    private static func search(_ labels: [OrdinateLabel], levels: Int, blocked: [OrdinateLabel]) -> [OrdinateSlot]? {
        let all = blocked + labels
        var chosen = blocked.map { _ in OrdinateSlot(level: 0, side: .over) }
        var tried = 0
        func place(_ index: Int) -> Bool {
            guard index < all.count else { return true }
            for level in 0..<levels {
                for side in OrdinateSide.allCases {
                    tried += 1
                    guard tried <= searchLimit else { return false }
                    let slot = OrdinateSlot(level: level, side: side)
                    guard !chosen.indices.contains(where: { meet(all[$0], chosen[$0], all[index], slot) }) else { continue }
                    chosen.append(slot)
                    if place(index + 1) { return true }
                    chosen.removeLast()
                }
            }
            return false
        }
        return place(blocked.count) ? Array(chosen.dropFirst(blocked.count)) : nil
    }

    /// For labels that cannot be kept apart: each takes the slot that runs into the fewest of those before it.
    private static func meeting(_ labels: [OrdinateLabel], levels: Int, blocked: [OrdinateLabel]) -> [OrdinateSlot?] {
        let all = blocked + labels
        var chosen = blocked.map { _ in OrdinateSlot(level: 0, side: .over) }
        let slots = (0..<max(levels, 1)).flatMap { level in OrdinateSide.allCases.map { OrdinateSlot(level: level, side: $0) } }
        for label in labels {
            func count(_ slot: OrdinateSlot) -> Int { chosen.indices.filter { meet(all[$0], chosen[$0], label, slot) }.count }
            chosen.append(slots.min { count($0) < count($1) } ?? slots[0])
        }
        return Array(chosen.dropFirst(blocked.count))
    }

    /// The stretch of the axis a number covers.
    static func reach(of label: OrdinateLabel, _ side: OrdinateSide) -> (low: Double, high: Double) {
        switch side {
        case .over: (label.at - label.extent / 2, label.at + label.extent / 2)
        case .low: (label.at - lineGap - label.extent, label.at - lineGap)
        case .high: (label.at + lineGap, label.at + lineGap + label.extent)
        }
    }

    /// Whether two numbers run into each other, or the line that runs out to the one on the higher level crosses the other.
    private static func meet(_ a: OrdinateLabel, _ first: OrdinateSlot, _ b: OrdinateLabel, _ second: OrdinateSlot) -> Bool {
        let (boxA, boxB) = (reach(of: a, first.side), reach(of: b, second.side))
        if first.level == second.level { return boxA.low < boxB.high + labelGap && boxB.low < boxA.high + labelGap }
        let (line, box) = first.level > second.level ? (a.at, boxB) : (b.at, boxA)
        return line > box.low - labelGap && line < box.high + labelGap
    }
}
