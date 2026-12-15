import Foundation

/// Newton's method on the flame's equations, damped so that each step brings the next one nearer, and, where it finds no way, steps
/// in time by backward Euler that carry the guess to where the steady equations can be solved: the way of Cantera's `Sim1D` and
/// of Kee's PREMIX. A Jacobian serves for many steps, in time and in Newton's iteration, for it only has to point the way.
struct ChemFlameNewton: Sendable {
    typealias Regime = ChemFlameEquations.Regime
    typealias Transient = ChemFlameEquations.Transient

    let equations: ChemFlameEquations
    /// Relative to the rms of a component over the grid, and absolute: the size of a step that counts as settled, and of one in time,
    /// which need not be so near.
    var relative = 1e-5, absolute = 1e-9, relativeInTime = 1e-3, absoluteInTime = 1e-8

    /// The least and the greatest of each unknown of a point: the temperatures the thermo is fitted for, mass fractions just outside
    /// 0 and 1, and a mass flux that may not run back.
    private let lowest: [Double], highest: [Double]

    init(_ equations: ChemFlameEquations) {
        self.equations = equations
        let species = equations.kinetics.mechanism.species
        let (cold, hot) = (species.compactMap { $0.ranges.first }.max() ?? 0, species.compactMap { $0.ranges.last }.min() ?? 0)
        lowest = [cold] + [Double](repeating: -1e-7, count: equations.species) + [0]
        highest = [hot] + [Double](repeating: 1 + 1e-7, count: equations.species) + [1e3]
    }

    /// Brings `x` on `grid` to a solution of the steady equations under `regime`: by Newton's method if that finds it, and else by
    /// steps in time from a size that stiff chemistry allows, growing while they go well, with Newton's method tried again at each
    /// tenfold of the size. A guess that is known to be far off goes to the steps at once.
    func settle(_ x: inout [Double], _ grid: [Double], _ regime: Regime, farOff: Bool = false) throws(ChemError) {
        var attempt = x
        if !farOff, try newton(&attempt, grid, regime, 12) { x = attempt; return }
        var step = 1e-9, tried = 1e-6
        var jacobian = try equations.jacobian(x, grid, try equations.properties(x, grid), regime), age = 0
        for _ in 0..<600 {
            let previous = x
            if age > 10 { (jacobian, age) = (try equations.jacobian(x, grid, try equations.properties(x, grid), regime), 0) }
            if let iterations = try advance(&x, grid, regime, jacobian, 1 / step) {
                age += 1
                if iterations > 4 { age = 11 }
                step *= iterations <= 3 ? 2 : iterations <= 5 ? 1.3 : 1
                if step > tried {
                    tried *= 10
                    attempt = x
                    if try newton(&attempt, grid, regime, 8) { x = attempt; return }
                }
            } else {
                x = previous
                step /= 4
                age = 11
                if step < 1e-16 { throw ChemError.noFlame("the steps in time shrank to nothing on a grid of \(grid.count) points") }
            }
        }
        throw ChemError.noFlame("the steps in time did not reach a steady flame on a grid of \(grid.count) points")
    }

    /// Damped Newton from `x` for at most `iterations` steps; false when it does not settle.
    private func newton(_ x: inout [Double], _ grid: [Double], _ regime: Regime, _ iterations: Int) throws(ChemError) -> Bool {
        var properties = try equations.properties(x, grid)
        var residual = equations.residual(x, grid, properties, regime, nil)
        var system = try factored(try equations.jacobian(x, grid, properties, regime))
        var age = 0
        for _ in 0..<iterations {
            let step = system.solve(residual.map { -$0 })
            let size = norm(step, x)
            if size < 1 {
                x = moved(x, step, 1)
                return true
            }
            var scale = 1.0, accepted = false
            for _ in 0..<8 {
                let trial = moved(x, step, scale)
                let trialProperties = try equations.properties(trial, grid)
                let trialResidual = equations.residual(trial, grid, trialProperties, regime, nil)
                // A step is good when, with the same Jacobian, the one after it is shorter.
                if norm(system.solve(trialResidual.map { -$0 }), trial) < size {
                    (x, properties, residual, accepted) = (trial, trialProperties, trialResidual, true)
                    break
                }
                scale /= 10.0.squareRoot()
            }
            if accepted {
                age += 1
                if age < 10 { continue }
            } else if age == 0 {
                return false
            }
            system = try factored(try equations.jacobian(x, grid, properties, regime))
            age = 0
        }
        return false
    }

    /// One step of backward Euler at `rate` = 1 / its size from `x`, by Newton's method with the Jacobian of the steady equations
    /// given; the number of iterations it took, or nil when it does not settle.
    private func advance(_ x: inout [Double], _ grid: [Double], _ regime: Regime, _ jacobian: ChemBlockTridiagonal, _ rate: Double) throws(ChemError) -> Int? {
        var system = jacobian
        var rates = [Double](repeating: 0, count: x.count)
        for j in 1..<(grid.count - 1) { for c in 0...equations.species { rates[j * equations.block + c] = -rate } }
        system.addToDiagonal(rates)
        try system.factor()
        let transient = Transient(rate: rate, previous: x)
        var next = x, last = Double.infinity
        for iteration in 1...8 {
            let properties = try equations.properties(next, grid)
            let step = system.solve(equations.residual(next, grid, properties, regime, transient).map { -$0 })
            let size = norm(step, next, relativeInTime, absoluteInTime)
            next = moved(next, step, 1)
            if size < 1 {
                x = next
                return iteration
            }
            if size > last && iteration > 2 { return nil }
            last = size
        }
        return nil
    }

    private func factored(_ jacobian: ChemBlockTridiagonal) throws(ChemError) -> ChemBlockTridiagonal {
        var system = jacobian
        try system.factor()
        return system
    }

    /// `x` and `scale` of `step` on, each unknown held to its bounds.
    private func moved(_ x: [Double], _ step: [Double], _ scale: Double) -> [Double] {
        var next = x
        for i in next.indices { next[i] = min(max(x[i] + scale * step[i], lowest[i % equations.block]), highest[i % equations.block]) }
        return next
    }

    /// The rms of a step over the unknowns, each in units of its tolerance: a step of 1 is settled.
    private func norm(_ step: [Double], _ x: [Double], _ relative: Double? = nil, _ absolute: Double? = nil) -> Double {
        let (relative, absolute) = (relative ?? self.relative, absolute ?? self.absolute)
        let (b, n) = (equations.block, x.count / equations.block)
        var total = 0.0
        for c in 0..<b {
            var (level, size) = (0.0, 0.0)
            for j in 0..<n {
                level += x[j * b + c] * x[j * b + c]
                size += step[j * b + c] * step[j * b + c]
            }
            let weight = relative * (level / Double(n)).squareRoot() + absolute
            total += size / (weight * weight) / Double(n)
        }
        let rms = (total / Double(b)).squareRoot()
        return rms.isNaN ? .infinity : rms
    }
}
