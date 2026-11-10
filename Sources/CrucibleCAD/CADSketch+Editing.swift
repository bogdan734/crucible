import Foundation

extension CADValue {
    /// The number of a plain value; nil for a formula.
    public var plain: Double? {
        if case .number(let number) = self { number } else { nil }
    }
}

extension CADSketch {
    /// The sketch without element `index` and without the constraints that name it. The elements after it move up one place, and
    /// so do the numbers that name them; the origin (element -1) stays. An index that is no element leaves the sketch as it is.
    public func removingElement(at index: Int) -> CADSketch {
        guard elements.indices.contains(index) else { return self }
        var next = self
        next.elements.remove(at: index)
        next.constraints = constraints.compactMap { constraint in
            let named = [constraint.first, constraint.second].compactMap { $0 }
            if named.contains(where: { $0.element == index }) { return nil }
            func moved(_ ref: Ref?) -> Ref? { ref.map { $0.element > index ? Ref($0.element - 1, $0.point) : $0 } }
            var shifted = constraint
            shifted.first = moved(constraint.first)
            shifted.second = moved(constraint.second)
            return shifted
        }
        return next
    }

    /// The sketch without constraint `index`; an index that is none leaves it as it is.
    public func removingConstraint(at index: Int) -> CADSketch {
        guard constraints.indices.contains(index) else { return self }
        var next = self
        next.constraints.remove(at: index)
        return next
    }
}
