import CrucibleWorld
import Foundation
import simd

/// A multicopter flying its mission by what its instruments tell its navigator, in a wind that blows steadily from the side and
/// in gusts by Dryden's model, over flat ground. The body is stepped every millisecond; the inertial unit, the navigator and the
/// autopilot run every 4 ms, the barometer every 20, the satellites and the compass every 100. The ground stops a body that
/// reaches it; a drone that has landed cuts its motors.
public struct Flight: Sendable {
    /// What a flight left: the true positions and attitudes every tenth of a second, when each leg was done, whether it landed and
    /// where, and the charge it drew.
    public struct Log: Sendable, Equatable {
        public var times: [Double] = []
        public var positions: [SIMD3<Double>] = []
        public var attitudes: [simd_quatd] = []
        public var legsDone: [Double] = []
        public var landed: SIMD3<Double>?
        public var drawn = 0.0
    }

    public private(set) var drone: Multicopter
    public var wind = SIMD3<Double>()
    /// The gusts on top of the wind, and their seed.
    public var gusts: WorldGusts?
    public var seed: UInt64 = 1
    private var instruments: Instruments
    private var navigator: Navigator
    private var pilot = Autopilot()
    private let home: SIMD3<Double>

    public init(_ drone: Multicopter, seed: UInt64 = 1) {
        self.drone = drone
        (self.seed, home) = (seed, drone.state.position)
        instruments = Instruments(seed: seed)
        navigator = Navigator(start: drone.state)
    }

    /// Flies `mission` for `seconds` at most; done sooner when it has landed.
    public mutating func fly(_ mission: Mission, for seconds: Double) throws(WorldGusts.Problem) -> Log {
        var (log, leg, throttles, before) = (Log(), 0, [Double](repeating: 0, count: drone.rotors.count), drone.state.velocity)
        var gust = try gusts.map { gusts throws(WorldGusts.Problem) in try WorldGusts.Gust(gusts, height: 10, seed: seed &+ 1) }
        var (held, holding) = (SIMD3<Double>(), -1.0)
        let drawn = drone.battery.drawn
        let along = simd_length(wind) > 0 ? simd_normalize(SIMD3(wind.x, wind.y, 0)) : SIMD3(1, 0, 0), across = SIMD3(-along.y, along.x, 0)
        var step = 0
        while drone.state.time < seconds - 1e-9, log.landed == nil {
            if step % 4 == 0 {
                let read = instruments.inertial(drone.state, acceleration: (drone.state.velocity - before) / 0.001)
                navigator.predict(rates: read.rates, force: read.force, seconds: 0.004)
                if step % 100 == 0 {
                    let fix = instruments.satellites(drone.state)
                    navigator.satellites(position: fix.position, velocity: fix.velocity)
                    navigator.compass(heading: instruments.compass(drone.state))
                }
                if step % 20 == 0 { navigator.barometer(height: instruments.barometer(drone.state)) }
                let seen = navigator.state
                // The leg under way sets the target; a leg that is done passes to the next.
                if leg < mission.legs.count {
                    let reached = { (point: SIMD3<Double>) in simd_length(seen.position - point) < mission.radius && simd_length(seen.velocity) < mission.stillness }
                    switch mission.legs[leg] {
                    case .goTo(let point):
                        pilot.target = point
                        if reached(point) {
                            leg += 1
                            log.legsDone.append(drone.state.time)
                        }
                    case .hold(let time):
                        if holding < 0 { (held, holding) = (seen.position, drone.state.time) }
                        pilot.target = held
                        if drone.state.time - holding >= time {
                            (leg, holding) = (leg + 1, -1)
                            log.legsDone.append(drone.state.time)
                        }
                    case .returnHome(let height):
                        // Up first where it is, then over home.
                        let up = SIMD3(seen.position.x, seen.position.y, home.z + height), over = SIMD3(home.x, home.y, home.z + height)
                        pilot.target = seen.position.z < home.z + height - mission.radius && simd_length(SIMD2(seen.position.x - home.x, seen.position.y - home.y)) > mission.radius ? up : over
                        if reached(over) {
                            leg += 1
                            log.legsDone.append(drone.state.time)
                        }
                    case .land:
                        // A target a little under the ground: the descent slows as it nears it.
                        pilot.target = SIMD3(seen.position.x, seen.position.y, home.z - 0.3)
                    }
                }
                throttles = pilot.throttles(for: drone, seen: seen, seconds: 0.004)
            }
            if let current = gust { gust = try advanced(current, height: drone.state.position.z) }
            let gusting = gust.map { $0.velocity.x * along + $0.velocity.y * across + SIMD3(0, 0, $0.velocity.z) } ?? SIMD3()
            before = drone.state.velocity
            drone.step(0.001, throttles: throttles, wind: wind + gusting)
            // The ground: a body that reaches it stops there; one that lands on it, its last leg, is done.
            if drone.state.position.z < home.z {
                drone.state.position.z = home.z
                drone.state.velocity = SIMD3()
                if leg < mission.legs.count, mission.legs[leg] == .land {
                    log.landed = drone.state.position
                    log.legsDone.append(drone.state.time)
                }
            }
            if step % 100 == 0 {
                log.times.append(drone.state.time)
                log.positions.append(drone.state.position)
                log.attitudes.append(drone.state.attitude)
            }
            step += 1
        }
        log.drawn = drone.battery.drawn - drawn
        return log
    }

    /// The gusts a millisecond on, carried past at the wind's speed, the model's lowest height under 10 ft.
    private func advanced(_ gust: WorldGusts.Gust, height: Double) throws(WorldGusts.Problem) -> WorldGusts.Gust {
        var next = gust
        try next.advance(by: 0.001, height: max(height, 3.05), airspeed: max(simd_length(wind), 0.1))
        return next
    }
}
