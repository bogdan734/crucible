import Foundation

/// The two gases a pipe of an engine carries, fresh charge and burnt gas, each of constant heat capacity: the ratio of heats and the
/// gas constant, J/(kg·K). A mixture takes their heat capacities and gas constants by mass.
public struct EngineGas: Equatable, Sendable {
    public var freshGamma: Double
    public var freshConstant: Double
    public var burntGamma: Double
    public var burntConstant: Double

    public init(fresh: (gamma: Double, constant: Double), burnt: (gamma: Double, constant: Double)) {
        (freshGamma, freshConstant, burntGamma, burntConstant) = (fresh.gamma, fresh.constant, burnt.gamma, burnt.constant)
    }

    /// γ and R of a mixture with the burnt share `burnt` by mass.
    func mixed(_ burnt: Double) -> (gamma: Double, constant: Double) {
        let share = min(1, max(0, burnt))
        let constant = (1 - share) * freshConstant + share * burntConstant
        let heat = (1 - share) * freshConstant / (freshGamma - 1) + share * burntConstant / (burntGamma - 1)
        return ((heat + constant) / heat, constant)
    }
}

/// A round pipe, straight or tapered: its length and the diameters at its start and end, m, how many cells it is cut into, and the
/// temperature of its wall, K.
public struct EnginePipe: Equatable, Sendable {
    public var length: Double
    public var diameterIn: Double
    public var diameterOut: Double
    public var cells: Int
    public var wallTemperature: Double

    public init(length: Double, diameterIn: Double, diameterOut: Double, cells: Int, wallTemperature: Double) {
        self.length = length
        self.diameterIn = diameterIn
        self.diameterOut = diameterOut
        self.cells = cells
        self.wallTemperature = wallTemperature
    }

    /// m at `x` m from the start.
    func diameter(at x: Double) -> Double { diameterIn + (diameterOut - diameterIn) * x / length }
    func area(at x: Double) -> Double { .pi / 4 * pow(diameter(at: x), 2) }
}

/// The gas along a pipe by finite volumes: in each cell, per metre of pipe, its mass, momentum, energy and burnt mass. A step is
/// MUSCL–Hancock's (Toro, chapter 14): slopes of the primitive state limited by minmod, a half step of the cell's own fluxes, then
/// HLLC's flux between neighbours on the faces; the wall pushes on the gas where the pipe narrows (p dA, cell by cell, so that gas at
/// rest stays at rest), rubs it by Blasius's friction factor and warms or cools it by Colburn's analogy.
public struct EnginePipeFlow: Sendable {
    public let pipe: EnginePipe
    public let gas: EngineGas
    /// Per metre of pipe in each cell: mass, momentum, energy, burnt mass.
    private var cells: [SIMD4<Double>]
    private let width: Double
    /// m² at each face, from the start to the end, and in the middle of each cell.
    private let faces: [Double]
    private let areas: [Double]

    /// The gas at the middle of a cell, per cubic metre and in SI.
    public struct State: Equatable, Sendable {
        public var density: Double
        public var velocity: Double
        public var pressure: Double
        public var burnt: Double
        public var gamma: Double
        public var constant: Double

        public var temperature: Double { pressure / (density * constant) }
        var sound: Double { (gamma * pressure / density).squareRoot() }
        /// Per cubic metre: mass, momentum, energy, burnt mass.
        var conserved: SIMD4<Double> {
            SIMD4(density, density * velocity, pressure / (gamma - 1) + density * velocity * velocity / 2, density * burnt)
        }
        /// Through a square metre each second.
        var flux: SIMD4<Double> {
            let total = pressure / (gamma - 1) + density * velocity * velocity / 2
            return SIMD4(density * velocity, density * velocity * velocity + pressure, velocity * (total + pressure), density * velocity * burnt)
        }
    }

    /// What crosses a face each second, its area counted: mass, momentum, energy and burnt mass.
    public struct Face: Equatable, Sendable {
        public var mass: Double
        public var momentum: Double
        public var energy: Double
        public var burnt: Double

        public init(mass: Double, momentum: Double, energy: Double, burnt: Double) {
            (self.mass, self.momentum, self.energy, self.burnt) = (mass, momentum, energy, burnt)
        }

        var vector: SIMD4<Double> { SIMD4(mass, momentum, energy, burnt) }
    }

    /// The gas `state` gives at each cell's middle, `x` m from the start: pressure Pa, temperature K, velocity m/s, burnt share.
    public init(pipe: EnginePipe, gas: EngineGas, state: (Double) -> (pressure: Double, temperature: Double, velocity: Double, burnt: Double)) {
        self.pipe = pipe
        self.gas = gas
        let width = pipe.length / Double(pipe.cells)
        self.width = width
        faces = (0...pipe.cells).map { pipe.area(at: Double($0) * width) }
        let areas = (0..<pipe.cells).map { pipe.area(at: (Double($0) + 0.5) * width) }
        self.areas = areas
        cells = (0..<pipe.cells).map { cell in
            let given = state((Double(cell) + 0.5) * width)
            let (gamma, constant) = gas.mixed(given.burnt)
            let density = given.pressure / (constant * given.temperature)
            let gasState = State(density: density, velocity: given.velocity, pressure: given.pressure, burnt: given.burnt, gamma: gamma, constant: constant)
            return gasState.conserved * areas[cell]
        }
    }

    /// The gas in cell `cell`.
    public func state(_ cell: Int) -> State { state(of: cells[cell], area: areas[cell]) }

    /// kg of gas in the whole pipe.
    public var totalMass: Double { cells.reduce(0) { $0 + $1.x } * width }

    /// m³ of cell `cell`.
    func volume(_ cell: Int) -> Double { areas[cell] * width }

    private func state(of perMetre: SIMD4<Double>, area: Double) -> State {
        let density = perMetre.x / area, velocity = perMetre.y / perMetre.x, share = perMetre.w / perMetre.x
        let (gamma, constant) = gas.mixed(share)
        let pressure = (gamma - 1) * (perMetre.z / area - density * velocity * velocity / 2)
        return State(density: density, velocity: velocity, pressure: pressure, burnt: share, gamma: gamma, constant: constant)
    }

    private static func state(density: Double, velocity: Double, pressure: Double, burnt: Double, gas: EngineGas) -> State {
        let (gamma, constant) = gas.mixed(burnt)
        return State(density: density, velocity: velocity, pressure: pressure, burnt: burnt, gamma: gamma, constant: constant)
    }

    /// The longest step, s, that keeps every wave within `cfl` of a cell.
    public func maxStep(cfl: Double) -> Double {
        var fastest = 0.0
        for cell in cells.indices {
            let gas = state(cell)
            fastest = max(fastest, abs(gas.velocity) + gas.sound)
        }
        return cfl * width / (fastest > 0 ? fastest : 1)
    }

    /// HLLC's flux through a square metre between `left` and `right` (Toro, chapter 10), wave speeds by Davis.
    static func hllc(_ left: State, _ right: State) -> SIMD4<Double> {
        let slowest = min(left.velocity - left.sound, right.velocity - right.sound)
        let fastest = max(left.velocity + left.sound, right.velocity + right.sound)
        if slowest >= 0 { return left.flux }
        if fastest <= 0 { return right.flux }
        let leftMass = left.density * (slowest - left.velocity), rightMass = right.density * (fastest - right.velocity)
        let middle = (right.pressure - left.pressure + left.velocity * leftMass - right.velocity * rightMass) / (leftMass - rightMass)
        func starred(_ side: State, _ speed: Double) -> SIMD4<Double> {
            let factor = side.density * (speed - side.velocity) / (speed - middle)
            let total = side.conserved.z / side.density
            return SIMD4(
                factor, factor * middle,
                factor * (total + (middle - side.velocity) * (middle + side.pressure / (side.density * (speed - side.velocity)))),
                factor * side.burnt)
        }
        if middle >= 0 { return left.flux + slowest * (starred(left, slowest) - left.conserved) }
        return right.flux + fastest * (starred(right, fastest) - right.conserved)
    }

    /// The flux through a closed end: the gas against its own mirror, which only its pressure crosses.
    private static func wall(_ side: State, facing: Double) -> SIMD4<Double> {
        var mirror = side
        mirror.velocity = -side.velocity
        return facing > 0 ? hllc(side, mirror) : hllc(mirror, side)
    }

    /// Advances the gas by `dt` s, `left` and `right` crossing its first and last faces into it (nil: closed).
    public mutating func step(_ dt: Double, left: Face?, right: Face?) {
        let count = pipe.cells
        let states = (0..<count).map { state($0) }
        func minmod(_ a: Double, _ b: Double) -> Double { a * b <= 0 ? 0 : (abs(a) < abs(b) ? a : b) }
        // The two faces of each cell after half a step of its own fluxes.
        var leftFaces: [State] = [], rightFaces: [State] = []
        leftFaces.reserveCapacity(count)
        rightFaces.reserveCapacity(count)
        let half = dt / (2 * width)
        for cell in 0..<count {
            let here = states[cell], before = states[max(cell - 1, 0)], after = states[min(cell + 1, count - 1)]
            let slopes = SIMD4(
                minmod(here.density - before.density, after.density - here.density), minmod(here.velocity - before.velocity, after.velocity - here.velocity),
                minmod(here.pressure - before.pressure, after.pressure - here.pressure), minmod(here.burnt - before.burnt, after.burnt - here.burnt))
            func face(_ sign: Double) -> State {
                Self.state(
                    density: here.density + sign * slopes.x / 2, velocity: here.velocity + sign * slopes.y / 2, pressure: here.pressure + sign * slopes.z / 2,
                    burnt: here.burnt + sign * slopes.w / 2, gas: gas)
            }
            let (low, high) = (face(-1), face(1))
            let change = half * (low.flux - high.flux)
            func evolved(_ face: State) -> State {
                let moved = face.conserved + change
                let density = moved.x, velocity = moved.y / moved.x, share = moved.w / moved.x
                let gamma = gas.mixed(share).gamma
                return Self.state(density: density, velocity: velocity, pressure: (gamma - 1) * (moved.z - density * velocity * velocity / 2), burnt: share, gas: gas)
            }
            leftFaces.append(evolved(low))
            rightFaces.append(evolved(high))
        }
        // Through each face, its area counted.
        var through: [SIMD4<Double>] = []
        through.reserveCapacity(count + 1)
        through.append(left?.vector ?? Self.wall(leftFaces[0], facing: -1) * faces[0])
        for face in 1..<count { through.append(Self.hllc(rightFaces[face - 1], leftFaces[face]) * faces[face]) }
        through.append(right?.vector ?? Self.wall(rightFaces[count - 1], facing: 1) * faces[count])
        for cell in 0..<count {
            let gas = states[cell], diameter = pipe.diameter(at: (Double(cell) + 0.5) * width)
            cells[cell] += dt / width * (through[cell] - through[cell + 1])
            cells[cell].y += dt * gas.pressure * (faces[cell + 1] - faces[cell]) / width
            // The wall: Blasius's Fanning factor, 0.079 Re^−0.25, laminar 16/Re below 2000, so that the shear is 8 μ u / D there and
            // finite however slow the gas; Sutherland's viscosity of air; Colburn's heat transfer, St = f/2 Pr^(−2/3), Pr 0.7.
            let speed = abs(gas.velocity), perimeter = Double.pi * diameter
            let viscosity = 1.716e-5 * pow(gas.temperature / 273.15, 1.5) * (273.15 + 110.4) / (gas.temperature + 110.4)
            let reynolds = gas.density * speed * diameter / viscosity
            // f/2 times ρ|u|: what multiplies u for the shear and c_p Pr^(−2/3) for the film.
            let drag = reynolds < 2000 ? 8 * viscosity / diameter : 0.0395 * pow(reynolds, -0.25) * gas.density * speed
            cells[cell].y -= dt * drag * gas.velocity * perimeter
            let heatCapacity = gas.gamma * gas.constant / (gas.gamma - 1)
            cells[cell].z += dt * drag * heatCapacity * pow(0.7, -2.0 / 3) * perimeter * (pipe.wallTemperature - gas.temperature)
        }
    }
}
