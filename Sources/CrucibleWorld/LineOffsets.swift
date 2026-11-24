import Foundation
import simd

/// The offsets from the points of a closed path that bend it least while no point leaves its place by more than `reach`: the minimum
/// of the sum, over the points, of the squared curvature of the circle through a point and its two neighbours, the points moved along
/// the normals of the chords between their neighbours. Found by Gauss–Newton: the curvatures are linearised in the offsets about the
/// answer so far, the box-bound least squares that follows (projected Newton over a banded system) gives the next answer, and the
/// answer is the point where the offsets stop moving.
enum LineOffsets {
    /// Unit vectors to the left of the chord between each point's neighbours, zero where the neighbours coincide.
    static func normals(of middle: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let count = middle.count
        return (0..<count).map { index -> SIMD2<Double> in
            let chord = middle[(index + 1) % count] - middle[(index + count - 1) % count]
            let length = simd_length(chord)
            return length > 0 ? SIMD2(-chord.y, chord.x) / length : .zero
        }
    }

    /// 1/m, positive where the path turns left: the circle through the three points.
    static func curvature(_ before: SIMD2<Double>, _ at: SIMD2<Double>, _ after: SIMD2<Double>) -> Double {
        let (arrival, departure) = (at - before, after - at)
        let sides = simd_length(arrival) * simd_length(departure) * simd_length(after - before)
        return sides > 0 ? 2 * (arrival.x * departure.y - arrival.y * departure.x) / sides : 0
    }

    /// An offset for each point of `middle`, none beyond `reach`.
    static func solve(middle: [SIMD2<Double>], reach: Double) -> [Double] {
        let count = middle.count
        guard reach > 0, count >= 8 else { return [Double](repeating: 0, count: count) }
        let normal = normals(of: middle)
        var offsets = [Double](repeating: 0, count: count)
        for _ in 0..<60 {
            let next = step(middle: middle, normal: normal, from: offsets, reach: reach)
            let moved = zip(offsets, next).map { (first: Double, second: Double) -> Double in abs(first - second) }.max() ?? 0
            offsets = next
            if moved < 1e-7 { break }
        }
        return offsets
    }

    /// The offsets that bring the curvatures, linearised about `from`, to least squares within the box.
    private static func step(middle: [SIMD2<Double>], normal: [SIMD2<Double>], from offsets: [Double], reach: Double) -> [Double] {
        let count = middle.count
        func spot(_ index: Int, _ shift: Double = 0) -> SIMD2<Double> {
            let point = (index + count) % count
            return middle[point] + normal[point] * (offsets[point] + shift)
        }
        // κ_i ≈ c_i + Σ J_ik a_k, the three offsets a_k a curvature depends on; `couple[k][o + 2]` is Σ_i J_ik J_i,k+o, `push[k]` Σ_i J_ik c_i.
        var couple = [[Double]](repeating: [Double](repeating: 0, count: 5), count: count)
        var push = [Double](repeating: 0, count: count)
        let h = 1e-4
        for index in 0..<count {
            let here = curvature(spot(index - 1), spot(index), spot(index + 1))
            let slopes = [
                (curvature(spot(index - 1, h), spot(index), spot(index + 1)) - curvature(spot(index - 1, -h), spot(index), spot(index + 1))) / (2 * h),
                (curvature(spot(index - 1), spot(index, h), spot(index + 1)) - curvature(spot(index - 1), spot(index, -h), spot(index + 1))) / (2 * h),
                (curvature(spot(index - 1), spot(index), spot(index + 1, h)) - curvature(spot(index - 1), spot(index), spot(index + 1, -h))) / (2 * h),
            ]
            var constant = here
            for first in 0..<3 { constant -= slopes[first] * offsets[(index + first - 1 + count) % count] }
            for first in 0..<3 {
                let point = (index + first - 1 + count) % count
                push[point] += slopes[first] * constant
                for second in 0..<3 { couple[point][second - first + 2] += slopes[first] * slopes[second] }
            }
        }
        let ridge = 1e-9 * couple.reduce(0) { $0 + $1[2] } / Double(count)
        return projectedNewton(couple: couple, push: push, ridge: ridge, reach: reach, start: offsets)
    }

    /// The minimum of ½ aᵀHa + gᵀa over the box of `reach`, by projected Newton: at each pass the offsets held at an edge that the slope
    /// pushes against stay, the others take a Newton step, cut back along the box's edge until the sum falls as the slope says it should.
    private static func projectedNewton(couple: [[Double]], push: [Double], ridge: Double, reach: Double, start: [Double]) -> [Double] {
        let count = couple.count
        func slopes(_ a: [Double]) -> [Double] {
            (0..<count).map { point in
                var slope = push[point] + ridge * a[point]
                for offset in -2...2 { slope += couple[point][offset + 2] * a[(point + offset + count) % count] }
                return slope
            }
        }
        func value(_ a: [Double], _ slope: [Double]) -> Double {
            var total = 0.0
            for point in 0..<count { total += a[point] * (slope[point] + push[point]) }
            return total / 2
        }
        func clamped(_ a: [Double], plus share: Double, of direction: [Double]) -> [Double] {
            (0..<count).map { (point: Int) -> Double in max(-reach, min(reach, a[point] + share * direction[point])) }
        }
        var a = clamped(start, plus: 0, of: start)
        var slope = slopes(a)
        for _ in 0..<80 {
            let reduced = clamped(a, plus: -1, of: slope)
            let gap = zip(a, reduced).map { (first: Double, second: Double) -> Double in abs(first - second) }.max() ?? 0
            if gap < 1e-10 { break }
            var held = [Double?](repeating: nil, count: count)
            for point in 0..<count where (a[point] <= -reach && slope[point] > 0) || (a[point] >= reach && slope[point] < 0) {
                held[point] = 0
            }
            let direction = solveFree(couple: couple, push: slope, held: held, ridge: ridge)
            var share = 1.0, moved = false
            while share > 1e-12 {
                let tried = clamped(a, plus: share, of: direction)
                let triedSlope = slopes(tried)
                var fall = 0.0
                for point in 0..<count { fall += slope[point] * (tried[point] - a[point]) }
                if value(tried, triedSlope) <= value(a, slope) + 1e-4 * fall {
                    (a, slope, moved) = (tried, triedSlope, true)
                    break
                }
                share /= 2
            }
            if !moved { break }
        }
        return a
    }

    /// The offsets that solve H a = −g for the points not held, the held ones at their values: H is banded in the order that folds the
    /// loop on itself (0, n − 1, 1, n − 2, …), the two points either side of any point at most four places off.
    private static func solveFree(couple: [[Double]], push: [Double], held: [Double?], ridge: Double) -> [Double] {
        let count = couple.count, width = 4
        let place = (0..<count).map { $0 < (count + 1) / 2 ? 2 * $0 : 2 * (count - 1 - $0) + 1 }
        var band = [[Double]](repeating: [Double](repeating: 0, count: width + 1), count: count)
        var right = [Double](repeating: 0, count: count)
        for point in 0..<count {
            let spot = place[point]
            if let value = held[point] {
                band[spot][0] = 1
                right[spot] = value
                continue
            }
            right[spot] = -push[point]
            for step in -2...2 {
                let other = (point + step + count) % count, entry = couple[point][step + 2]
                if step == 0 {
                    band[spot][0] += entry + ridge
                } else if let value = held[other] {
                    right[spot] -= entry * value
                } else if place[other] < spot {
                    band[spot][spot - place[other]] += entry
                }
            }
        }
        // Cholesky of the band, L Lᵀ with L[i][d] the entry (i, i − d).
        for row in 0..<count {
            for back in stride(from: min(width, row), through: 0, by: -1) {
                let column = row - back
                var sum = band[row][back]
                for inner in max(0, row - width, column - width)..<column { sum -= band[row][row - inner] * band[column][column - inner] }
                band[row][back] = back == 0 ? sum.squareRoot() : sum / band[column][0]
            }
        }
        var solved = right
        for row in 0..<count {
            for inner in max(0, row - width)..<row { solved[row] -= band[row][row - inner] * solved[inner] }
            solved[row] /= band[row][0]
        }
        for row in stride(from: count - 1, through: 0, by: -1) {
            for later in (row + 1)..<min(count, row + width + 1) { solved[row] -= band[later][later - row] * solved[later] }
            solved[row] /= band[row][0]
        }
        return (0..<count).map { solved[place[$0]] }
    }
}
