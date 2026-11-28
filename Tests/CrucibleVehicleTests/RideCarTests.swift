import CrucibleWorld
import Foundation
import Testing
import simd

@testable import CrucibleVehicle

/// The car of fourteen degrees of freedom, the 335i E92 of `VehicleSpec`, against its springs, the bicycle model and the road
/// tests of Car and Driver and of BMW; its tyre's friction across is the spec's, which is the skidpad's figure, so the start and
/// the stop are what it foretells.
@Suite struct RideCarTests {
    /// Steps `car` for `seconds` under what `drive` asks at each step.
    private func run(_ car: inout RideCar, _ seconds: Double, _ drive: (RideCar) -> RideCar.Controls) {
        for _ in 0..<Int((seconds * 1000).rounded()) { car.step(0.001, controls: drive(car)) }
    }

    @Test func atRestItsAxlesCarryTheWeightAsTheSpecShares() {
        // Left alone for a second, the front tyres carry 52 % of the weight within a tenth of a per cent, and the body does not
        // move.
        var car = RideCar(spec: .bmw335iE92)
        let start = car.state.position
        run(&car, 1) { _ in RideCar.Controls() }
        let loads = car.tireLoads, weight = VehicleSpec.bmw335iE92.mass * RideCar.gravity
        #expect(abs((loads[0] + loads[1]) / weight - 0.52) < 0.001 && abs(loads.reduce(0, +) / weight - 1) < 0.001, "\(loads)")
        #expect(simd_length(car.state.position - start) < 0.002 && simd_length(car.state.velocity) < 0.01, "\(car.state.position - start)")
    }

    @Test func coastingItSlowsAsTheAirAndTheTyresDrag() {
        // At 30 m/s in fourth off the throttle it slows by (½ρC_dA v² + c_rr m g) / (m + 4 I_w / r² + I_e (g f / r)²) within 2 %,
        // 0.31 m/s²: the engine and the wheels slow with the car, and the engine does not brake it, which this model leaves out.
        // Its front wheels turn no further than 25°.
        let spec = VehicleSpec.bmw335iE92
        var car = RideCar(spec: spec)
        car.state.velocity.x = 30
        for index in car.state.spins.indices { car.state.spins[index] = 30 / car.rollingRadius(index) }
        car.state.gear = 4
        run(&car, 0.2) { _ in RideCar.Controls() }
        let before = car.speed
        run(&car, 0.5) { _ in RideCar.Controls() }
        let slowing = (before - car.speed) / 0.5, speed = (before + car.speed) / 2
        let gearing = spec.gears[3] * spec.finalDrive, radius = car.rollingRadius(2)
        let mass = spec.mass + 4 * RideCar.spinInertia / (radius * radius) + RideCar.engineInertia * pow(gearing / radius, 2)
        let expected = (0.5 * 1.225 * spec.dragCoefficient * spec.frontalArea * speed * speed + spec.tire.rollingResistance * spec.mass * RideCar.gravity) / mass
        #expect(abs(slowing / expected - 1) < 0.02, "\(slowing) \(expected)")
        // On grass, whose tyres roll at 0.08 against asphalt's 0.0125, it slows as much harder.
        var grass = RideCar(spec: spec)
        (grass.state.velocity.x, grass.state.spins, grass.state.gear) = (30, (0..<4).map { 30 / car.rollingRadius($0) }, 4)
        grass.surfaces = [WorldSurface](repeating: .grass, count: 4)
        run(&grass, 0.2) { _ in RideCar.Controls() }
        let (fast, rolling) = (grass.speed, spec.tire.rollingResistance * 0.08 / 0.0125)
        run(&grass, 0.5) { _ in RideCar.Controls() }
        let grassSpeed = (fast + grass.speed) / 2
        let grassExpected = (0.5 * 1.225 * spec.dragCoefficient * spec.frontalArea * grassSpeed * grassSpeed + rolling * spec.mass * RideCar.gravity) / mass
        #expect(abs((fast - grass.speed) / 0.5 / grassExpected - 1) < 0.02, "\((fast - grass.speed) / 0.5) \(grassExpected)")
        var (far, held) = (car, car)
        far.step(0.001, controls: RideCar.Controls(steer: 1))
        held.step(0.001, controls: RideCar.Controls(steer: 25 * .pi / 180))
        #expect(far.state == held.state)
    }

    @Test func inThirdItPullsWhatItsEngineGivesThroughItsGears() {
        // At 30 m/s in third at full throttle, well short of the tyres' grip: a = (T g f η / r − drag − rolling) / (m + I_e (g f / r)²
        // + 4 I_w / r²), the engine and the wheels spun up with the car, within 3 %.
        let spec = VehicleSpec.bmw335iE92
        var car = RideCar(spec: spec)
        car.state.velocity.x = 30
        for index in car.state.spins.indices { car.state.spins[index] = 30 / car.rollingRadius(index) }
        car.state.gear = 3
        run(&car, 0.2) { _ in RideCar.Controls(throttle: 1) }
        let (before, rpm) = (car.speed, car.engineRPM)
        run(&car, 0.3) { _ in RideCar.Controls(throttle: 1) }
        let gearing = spec.gears[2] * spec.finalDrive, radius = car.rollingRadius(2), speed = (before + car.speed) / 2
        // On the curve's flat 400 N·m between 1400 and 5000 rpm.
        let torque = 400.0
        let push = torque * gearing * RideCar.efficiency / radius - 0.5 * 1.225 * spec.dragCoefficient * spec.frontalArea * speed * speed
            - spec.tire.rollingResistance * spec.mass * RideCar.gravity
        let mass = spec.mass + RideCar.engineInertia * pow(gearing / radius, 2) + 4 * RideCar.spinInertia / (radius * radius)
        #expect(car.state.gear == 3 && rpm > 1400 && rpm < 5000 && abs((car.speed - before) / 0.3 / (push / mass) - 1) < 0.03, "\(rpm) \((car.speed - before) / 0.3) \(push / mass)")
    }

    @Test func releasedItBouncesAtItsSpringsFrequency() {
        // Lifted 3 cm and let go, the body heaves at √(Σk/m) over 2π of its springs and tyres in series, within a tenth, and its
        // swing dies away at a third of critical damping.
        var car = RideCar(spec: .bmw335iE92)
        car.state.position.z += 0.03
        let rest = RideCar(spec: .bmw335iE92).state.position.z
        var (crossings, last, highest) = ([Double](), car.state.position.z - rest, 0.0)
        for step in 0..<3000 {
            car.step(0.001, controls: RideCar.Controls())
            let now = car.state.position.z - rest
            if last > 0, now <= 0 { crossings.append(Double(step) / 1000) }
            if step > 1000 { highest = max(highest, abs(now)) }
            last = now
        }
        let period = (crossings[2] - crossings[0]) / 2, expected = car.heaveFrequency
        #expect(abs(1 / period / expected - 1) < 0.1 && highest < 0.01, "\(1 / period) \(expected) \(highest)")
    }

    @Test func itReachesAHundredInAboutTheTimeBMWSays() {
        // Full throttle from rest with its traction control: 0–100 km/h within a tenth of BMW's 5.5 s, in third by then, the box
        // having shifted twice at 6500 rpm. At a fifth of the throttle it pulls away without its driven wheels' spin ever falling
        // back.
        var car = RideCar(spec: .bmw335iE92)
        var time = 0.0
        while car.speed < 100 / 3.6, time < 15 {
            car.step(0.001, controls: RideCar.Controls(throttle: 1))
            time += 0.001
        }
        #expect(abs(time / 5.5 - 1) < 0.1 && car.state.gear == 3, "\(time) \(car.state.gear)")
        var gentle = RideCar(spec: .bmw335iE92), spin = 0.0, smooth = true
        for _ in 0..<1000 {
            gentle.step(0.001, controls: RideCar.Controls(throttle: 0.2))
            smooth = smooth && gentle.state.spins[2] >= spin - 1e-9
            spin = gentle.state.spins[2]
        }
        #expect(smooth && spin > 1, "\(spin)")
    }

    @Test func itStopsFromSeventyMilesAnHourAsCarAndDriverDid() {
        // Full brakes from 70 mph with its anti-lock holding each wheel at its tyre's peak: within a tenth of Car and Driver's
        // 48.8 m — the tyre grips harder along than across, so the stop is harder than the skidpad's 0.87 g would allow.
        var car = RideCar(spec: .bmw335iE92), distance = 0.0
        let speed = 70 * 0.44704
        car.state.velocity.x = speed
        for index in car.state.spins.indices { car.state.spins[index] = speed / car.rollingRadius(index) }
        while car.speed > 0.1 {
            let before = car.state.position.x
            car.step(0.001, controls: RideCar.Controls(brake: 1))
            distance += car.state.position.x - before
        }
        let skidpad = speed * speed / (2 * VehicleSpec.bmw335iE92.tire.friction * RideCar.gravity)
        #expect(abs(distance / 48.8 - 1) < 0.1 && distance < skidpad, "\(distance) \(skidpad)")
        // On grass, which grips 0.4 against asphalt's 0.7, the same stop takes 1.75 times as far, within 5 %, the drag and the
        // grass's harder rolling aside.
        var grass = RideCar(spec: .bmw335iE92), across = 0.0
        grass.surfaces = [WorldSurface](repeating: .grass, count: 4)
        grass.state.velocity.x = speed
        for index in grass.state.spins.indices { grass.state.spins[index] = speed / grass.rollingRadius(index) }
        while grass.speed > 0.1 {
            let before = grass.state.position.x
            grass.step(0.001, controls: RideCar.Controls(brake: 1))
            across += grass.state.position.x - before
        }
        #expect(abs(across / distance / 1.75 - 1) < 0.05, "\(across) \(distance)")
        // Stopped and still braked, its wheels stand still, and two seconds on its body has stopped rocking on its springs.
        run(&car, 2) { _ in RideCar.Controls(brake: 1) }
        #expect(car.state.spins.allSatisfy { $0 == 0 } && car.speed < 0.005, "\(car.state.spins) \(car.speed)")
    }

    @Test func onTheSkidpadItHoldsWhatCarAndDriverMeasured() {
        // Round a circle of 300 ft at a slowly rising speed, steered to it: the most v² / R it holds within a metre of the circle
        // before it starts to spin — its yaw rate 5 % past v / R — is Car and Driver's 0.87 g within a tenth, a little under it:
        // the outer tyres, loaded, grip less for each newton, and the rear, which the springs alone give the more roll stiffness,
        // lets go first.
        var car = RideCar(spec: .bmw335iE92)
        let radius = 45.72, centre = SIMD2<Double>(0, radius)
        car.state.velocity.x = 10
        for index in car.state.spins.indices { car.state.spins[index] = 10 / car.rollingRadius(index) }
        var best = 0.0
        for step in 0..<120_000 {
            let wanted = 10 + 0.00015 * Double(step)
            let at = SIMD2(car.state.position.x, car.state.position.y), off = simd_length(at - centre) - radius
            if abs(off) > 2 { break }
            car.step(0.001, controls: car.follow(circle: centre, radius: radius, speed: wanted))
            if abs(off) < 1, abs(car.state.rates.z * radius / car.speed - 1) < 0.05 { best = max(best, car.speed * car.speed / radius / RideCar.gravity) }
        }
        #expect(abs(best / 0.87 - 1) < 0.1 && best < 0.87, "\(best)")
    }

    @Test func gentlyRoundAWideCircleItsSteerIsTheBicycleModels() {
        // On a circle of 100 m at 10 m/s, 0.1 g: the front wheels' angle is L / R + K a_y, K = m_f / C_f − m_r / C_r with each
        // axle's cornering stiffness its two tyres' at rest; within a tenth.
        var car = RideCar(spec: .bmw335iE92)
        let radius = 100.0, centre = SIMD2<Double>(0, radius)
        car.state.velocity.x = 10
        for index in car.state.spins.indices { car.state.spins[index] = 10 / car.rollingRadius(index) }
        var steer = 0.0
        run(&car, 30) { car in
            let controls = car.follow(circle: centre, radius: radius, speed: 10)
            steer = controls.steer
            return controls
        }
        let spec = VehicleSpec.bmw335iE92, loads = RideCar(spec: spec).tireLoads
        let stiffness = { (load: Double) in 2 * car.tire.pull(load: load, slip: 0, angle: 1e-5).y / 1e-5 }
        let gradient = spec.mass * spec.frontShare / stiffness(loads[0]) - spec.mass * (1 - spec.frontShare) / stiffness(loads[2])
        let expected = spec.wheelbase / radius + gradient * 10 * 10 / radius
        #expect(abs(steer / expected - 1) < 0.1, "\(steer) \(expected) \(gradient)")
    }
}

extension RideCar {
    /// A driver that keeps to a circle round `centre` anticlockwise by pure pursuit from the rear axle, which runs along its path
    /// when the rear tyres hardly slip, and holds `speed` by throttle and brake.
    fileprivate func follow(circle centre: SIMD2<Double>, radius: Double, speed wanted: Double) -> Controls {
        let forward = state.attitude.act(SIMD3(1, 0, 0)), heading = atan2(forward.y, forward.x)
        let behind = spec.frontShare * spec.wheelbase
        let rear = SIMD2(state.position.x, state.position.y) - behind * SIMD2(cos(heading), sin(heading))
        let around = atan2(rear.y - centre.y, rear.x - centre.x), ahead = max(5, 0.5 * speed)
        let target = centre + radius * SIMD2(cos(around + ahead / radius), sin(around + ahead / radius)), line = target - rear
        let bearing = remainder(atan2(line.y, line.x) - heading, 2 * .pi)
        // The pursuit's own angle, and a little more for each metre outside the circle, which a pursuit alone leaves.
        let outside = simd_length(SIMD2(state.position.x, state.position.y) - centre) - radius
        let steer = atan(2 * spec.wheelbase * sin(bearing) / simd_length(line)) + 0.03 * outside, miss = wanted - speed
        return Controls(throttle: min(max(0.5 * miss, 0), 1), brake: min(max(-0.5 * miss, 0), 1), steer: steer)
    }
}

