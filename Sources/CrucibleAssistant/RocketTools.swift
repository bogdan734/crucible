import CrucibleChem
import CrucibleCore
import CrucibleRocket
import Foundation
import CrucibleWorld

/// The tools that work out a rocket's engine, a solid motor and a flight from what the chat gives; the project is not changed.
extension ToolBox {
    static var rocketTools: [Tool] { [rocketEngineTool, rocketMotorTool, rocketFlightTool, rocketWaveDragTool] }

    static let rocketEngineTool = Tool(
        spec: ToolSpec(
            name: "rocket_engine",
            description: """
                A liquid rocket engine from its propellants: the chamber burnt to equilibrium at constant enthalpy and pressure (NASA's \
                CEA method, its thermo data; within 0.01 % of CEA on RP-1311's examples), the nozzle expanded at constant entropy \
                with the composition shifting and frozen, and the band a built engine delivers less Sutton's losses (1–6 % on c*, \
                1–8 % on the thrust coefficient). oxidizer and fuel: LOX, LH2, RP-1 (kerosene), LCH4 (methane), N2O4, MMH, \
                hydrazine, ethanol, water, peroxide (with strength, its share of H2O2 by mass, e.g. 0.9), AP, or the id of a substance \
                component of one's own (made with the substance tool): its heat of formation is an estimate, and the answer then names \
                it (estimated) and says how far the specific impulse may move for it (ispVacuumSpreadS). mixtureRatio: oxidizer \
                over fuel by mass. chamberPressureBar. areaRatio: the nozzle's exit over its throat. The answer: the chamber's \
                temperature, molar mass, γ and main species; for shifting and frozen flow c*, the thrust coefficient and the specific \
                impulse in vacuum and at sea level, the exit's pressure and temperature; the delivered band.
                """,
            parameters: schema(
                ["oxidizer": "oxidizer by name", "fuel": "fuel by name"], required: ["oxidizer", "fuel", "mixtureRatio", "chamberPressureBar", "areaRatio"],
                extra: [
                    "mixtureRatio": ["type": "number", "description": "oxidizer over fuel by mass"],
                    "chamberPressureBar": ["type": "number", "description": "chamber pressure, bar"],
                    "areaRatio": ["type": "number", "description": "nozzle exit area over throat area, 1 or more"],
                    "strength": ["type": "number", "description": "for peroxide: the share of H2O2 by mass, 0 to 1"],
                ]))
    ) { box, arguments, _ in
        try box.rocketEngine(arguments)
    }

    static let rocketMotorTool = Tool(
        spec: ToolSpec(
            name: "rocket_motor",
            description: """
                A solid rocket motor fired on the bench: its grains burn back from their ports (exact distance on a fine grid), the \
                chamber pressure is where the gas Saint-Robert's law r = a pⁿ makes leaves through the throat, the thrust is the \
                ideal rocket's times efficiency. grains: {count, outerDiameterMm, lengthMm, port: {shape: circle, diameterMm} or \
                {shape: star, points, outerMm, innerMm} (tip and valley diameters), burningEnds: 0, 1 or 2}. propellant: \
                {densityKgM3, burnRateMmS at 1 MPa, exponent n, temperatureK, molarMassG, gamma}. throatMm, areaRatio, efficiency \
                (0.85–0.95 for small motors), ambientBar (1.01325 if left out). The answer: total impulse and class (A to O), burn \
                time, average and peak thrust, peak pressure, propellant burnt, the thrust curve. Quasi-steady: no erosive burning, \
                no ignition transient.
                """,
            parameters: schema(
                [:], required: ["grains", "propellant", "throatMm", "areaRatio", "efficiency"],
                extra: [
                    "grains": ["type": "object", "description": "{count, outerDiameterMm, lengthMm, port, burningEnds}"],
                    "propellant": ["type": "object", "description": "{densityKgM3, burnRateMmS, exponent, temperatureK, molarMassG, gamma}"],
                    "throatMm": ["type": "number", "description": "throat diameter, mm"],
                    "areaRatio": ["type": "number", "description": "nozzle exit area over throat area"],
                    "efficiency": ["type": "number", "description": "share of the ideal thrust delivered"],
                    "ambientBar": ["type": "number", "description": "air pressure outside, bar"],
                ]))
    ) { box, arguments, _ in
        try box.rocketMotor(arguments)
    }

    static let rocketFlightTool = Tool(
        spec: ToolSpec(
            name: "rocket_flight",
            description: """
                Fly a single-stage rocket with six degrees of freedom: Barrowman's aerodynamics, drag by OpenRocket's build-up, \
                the standard atmosphere, gravity, wind, a rail and a parachute. Either a rocket component of the project (rocket: \
                its id; the first rocket when airframe is left out too), or one described here: airframe: {noseShape: cone, ogive \
                or parabola, noseLengthMm, diameterMm, bodyLengthMm, fins: {count, rootMm, tipMm, spanMm, sweepMm, thicknessMm}}, \
                dryMassG and centreOfMassMm (from the nose's tip), motor: {name} of the catalog (\(RocketMotorCatalog.motors.map(\.commonName).joined(separator: ", ")); \
                its curve from ThrustCurve.org, dryMassG then without the motor, its case added) or {thrustN, burnTimeS, \
                propellantG} for a steady burn (dryMassG without propellant), positionMm where the motor's middle sits; \
                parachute (optional): {areaM2, dragCoefficient, delayS after apogee}. launch: {railM, angleDeg above the horizon, \
                windMs at 10 m, windFromDeg}; with a place in the world in the project (world_conditions) it launches from there, on the \
                turning Earth, in that weather's air, wind and gusts (launch.gustSeed picks the draw, 1 if left out) unless windMs is given. \
                The answer: apogee and when, top speed and Mach, speed off the rail, stability \
                margin at liftoff, landing time and distance, the events; with a catalog motor its impulse and class and the \
                ejection delay that fires at apogee, with the offered one nearest.
                """,
            parameters: schema(
                ["rocket": "id of a rocket component"], required: [],
                extra: [
                    "airframe": ["type": "object", "description": "{noseShape, noseLengthMm, diameterMm, bodyLengthMm, fins}"],
                    "dryMassG": ["type": "number", "description": "mass without propellant (or without a catalog motor), g"],
                    "centreOfMassMm": ["type": "number", "description": "dry centre of mass from the nose tip, mm"],
                    "motor": ["type": "object", "description": "{name} of the catalog, or {thrustN, burnTimeS, propellantG}; positionMm"],
                    "parachute": ["type": "object", "description": "{areaM2, dragCoefficient, delayS}"],
                    "launch": ["type": "object", "description": "{railM, angleDeg, windMs, windFromDeg}"],
                ]))
    ) { box, arguments, _ in
        try box.rocketFlight(arguments)
    }

    private static func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }

    /// A number at `key` of `object`, above nought, or the failure that names it.
    private static func positive(_ object: JSONValue?, _ key: String, _ path: String) throws -> Double {
        guard let value = object?[key]?.number, value > 0 else { throw Failure("\(path).\(key) must be a number above 0") }
        return value
    }

    /// The propellant `name` names: a substance of one's own by its component's id, one of the table, or peroxide at `strength`.
    private func propellant(_ name: String, strength: Double?) throws -> RocketPropellant {
        if let own = store.graph.components[ComponentID(name)], own.kind == ChemKinds.substance.kind {
            let substance: ChemSubstance
            do { substance = try ChemKinds.substance(of: own.id, in: store.graph, registry: store.registry) } catch { throw Failure("\(error)") }
            guard substance.gas != nil else {
                throw Failure("substance \(name) has no heat of formation to burn with: type formationKJmol or lowerHeatingValueMJkg for it with the substance tool")
            }
            do { return try RocketPropellant(substance) } catch { throw Failure("substance \(name): \(error)") }
        }
        if ["peroxide", "перекись", "htp"].contains(name.lowercased()) {
            guard let strength else { throw Failure("peroxide needs strength: its share of H2O2 by mass, e.g. 0.9") }
            do { return try RocketPropellants.peroxide(strength: strength) } catch { throw Failure("strength must be above 0 and at most 1") }
        }
        let aliases = ["lch4": "CH4(L)", "methane": "CH4(L)", "метан": "CH4(L)"]
        guard let found = RocketPropellants.named(aliases[name.lowercased()] ?? name) else {
            throw Failure("no propellant \(name); the table has \(RocketPropellants.all.map(\.name).joined(separator: ", ")), and peroxide with a strength")
        }
        return found
    }

    func rocketEngine(_ arguments: JSONValue) throws -> JSONValue {
        guard let oxidizerName = arguments["oxidizer"]?.string, let fuelName = arguments["fuel"]?.string else { throw Failure("give oxidizer and fuel by name") }
        let strength = arguments["strength"]?.number
        let (oxidizer, fuel) = (try propellant(oxidizerName, strength: strength), try propellant(fuelName, strength: strength))
        let ratio = try Self.positive(arguments, "mixtureRatio", "rocket_engine"), pressure = try Self.positive(arguments, "chamberPressureBar", "rocket_engine") * 1e5
        guard let area = arguments["areaRatio"]?.number, area >= 1 else { throw Failure("areaRatio must be 1 or more") }
        let chamber: RocketGas, shifting: RocketNozzle.Performance, frozen: RocketNozzle.Performance, seaShifting: Double, seaFrozen: Double
        do {
            chamber = try RocketChamber.burn(oxidizer: oxidizer, fuel: fuel, mixtureRatio: ratio, pressure: pressure)
            shifting = try RocketNozzle.expand(chamber, areaRatio: area, ambient: 0, flow: .shifting)
            frozen = try RocketNozzle.expand(chamber, areaRatio: area, ambient: 0, flow: .frozen)
            // The air presses on the whole exit: p_a ε over the throat's flux p_c / c*.
            seaShifting = shifting.vacuumImpulse - 101_325 * area * shifting.characteristicVelocity / pressure
            seaFrozen = frozen.vacuumImpulse - 101_325 * area * frozen.characteristicVelocity / pressure
        } catch {
            throw Failure("the chamber or nozzle could not be worked out: \(error)")
        }
        let g = RocketIdeal.standardGravity
        func nozzle(_ found: RocketNozzle.Performance, sea: Double) -> JSONValue {
            [
                "cStarMs": Self.rounded(found.characteristicVelocity), "thrustCoefficientVacuum": Self.rounded(found.thrustCoefficient),
                "ispVacuumS": Self.rounded(found.vacuumImpulse / g), "ispSeaLevelS": Self.rounded(sea / g),
                "exitPressureBar": Self.rounded(found.exit.pressure / 1e5), "exitTemperatureK": Self.rounded(found.exit.temperature),
            ]
        }
        let species = chamber.species.indices.sorted { chamber.amounts[$0] > chamber.amounts[$1] }.prefix(5)
        let losses = (low: 0.94 * 0.92, high: 0.99 * 0.99)
        var answer: [String: JSONValue] = [
            "chamber": [
                "temperatureK": Self.rounded(chamber.temperature), "molarMassG": Self.rounded(chamber.molarMass * 1000), "gammaFrozen": Self.rounded(chamber.gamma),
                "moleFractions": .object(Dictionary(uniqueKeysWithValues: species.map { (chamber.species[$0].name, Self.rounded(chamber.fraction(chamber.species[$0].name))) })),
            ],
            "shifting": nozzle(shifting, sea: seaShifting), "frozen": nozzle(frozen, sea: seaFrozen),
            "deliveredIspVacuumS": ["low": Self.rounded(frozen.vacuumImpulse * losses.low / g), "high": Self.rounded(shifting.vacuumImpulse * losses.high / g)],
            "deliveredIspSeaLevelS": ["low": Self.rounded(seaFrozen * losses.low / g), "high": Self.rounded(seaShifting * losses.high / g)],
            "note": .string(
                "ideal shifting and frozen flow bound a real nozzle; a built engine loses 1–6 % of c* and 1–8 % of its thrust coefficient (Sutton); "
                    + "no instability, no cooling film, no condensed products"),
        ]
        // An estimated propellant's heat of formation may be off by its spread: the chamber and the nozzle again at its two ends, each
        // propellant's half-width added to the other's as independent ones.
        var (squares, estimated) = (0.0, [String]())
        for (index, spread) in [oxidizer.enthalpySpread, fuel.enthalpySpread].enumerated() where spread > 0 {
            func impulse(_ shift: Double) throws -> Double {
                var (moved, other) = index == 0 ? (oxidizer, fuel) : (fuel, oxidizer)
                moved.enthalpy += shift
                let (o, f) = index == 0 ? (moved, other) : (other, moved)
                let gas = try RocketChamber.burn(oxidizer: o, fuel: f, mixtureRatio: ratio, pressure: pressure)
                return try RocketNozzle.expand(gas, areaRatio: area, ambient: 0, flow: .shifting).vacuumImpulse
            }
            let half: Double
            do { half = (try impulse(spread) - impulse(-spread)) / 2 } catch { throw Failure("the band of the estimate could not be worked out: \(error)") }
            squares += half * half
            estimated.append(index == 0 ? oxidizer.name : fuel.name)
        }
        if !estimated.isEmpty {
            answer["estimated"] = .array(estimated.map { .string($0) })
            answer["ispVacuumSpreadS"] = Self.rounded(squares.squareRoot() / g)
        }
        if shifting.exit.pressure < 0.4 * 101_325 {
            answer["warning"] = .string(
                String(format: "at sea level the exit is at %.2f bar, below 40 %% of the air's: the flow may separate in the nozzle (Summerfield)", shifting.exit.pressure / 1e5))
        }
        return .object(answer)
    }

    func rocketMotor(_ arguments: JSONValue) throws -> JSONValue {
        let grains = arguments["grains"], fuel = arguments["propellant"]
        guard let count = grains?["count"]?.number, count >= 1, count == count.rounded() else { throw Failure("grains.count must be a whole number of 1 or more") }
        let outer = try Self.positive(grains, "outerDiameterMm", "grains") / 1000, length = try Self.positive(grains, "lengthMm", "grains") / 1000
        let ends = Int(grains?["burningEnds"]?.number ?? 2)
        guard (0...2).contains(ends) else { throw Failure("grains.burningEnds is 0, 1 or 2") }
        let port: RocketPort
        switch grains?["port"]?["shape"]?.string ?? "circle" {
        case "circle": port = .circle(radius: try Self.positive(grains?["port"], "diameterMm", "grains.port") / 2000)
        case "star":
            guard let points = grains?["port"]?["points"]?.number, points >= 3 else { throw Failure("grains.port.points must be 3 or more") }
            port = .star(points: Int(points), outer: try Self.positive(grains?["port"], "outerMm", "grains.port") / 2000, inner: try Self.positive(grains?["port"], "innerMm", "grains.port") / 2000)
        default: throw Failure("grains.port.shape is circle or star")
        }
        let exponent = fuel?["exponent"]?.number ?? .nan
        guard (0..<1).contains(exponent) else { throw Failure("propellant.exponent must be at least 0 and below 1: a motor of n ≥ 1 has no steady pressure") }
        let rate = try Self.positive(fuel, "burnRateMmS", "propellant") / 1000
        let propellant = RocketSolidPropellant(
            name: "the propellant given", density: try Self.positive(fuel, "densityKgM3", "propellant"),
            burnRate: [.init(from: 0, coefficient: rate / pow(1e6, exponent), exponent: exponent)], temperature: try Self.positive(fuel, "temperatureK", "propellant"),
            molarMass: try Self.positive(fuel, "molarMassG", "propellant") / 1000, gamma: try Self.positive(fuel, "gamma", "propellant"), source: "as given")
        guard propellant.gamma > 1 else { throw Failure("propellant.gamma must be above 1") }
        let motor = RocketSolidMotor(
            grains: Array(repeating: RocketGrain(radius: outer / 2, length: length, port: port, burningEnds: ends), count: Int(count)), propellant: propellant,
            throatDiameter: try Self.positive(arguments, "throatMm", "rocket_motor") / 1000, areaRatio: max(1, arguments["areaRatio"]?.number ?? 1),
            efficiency: try Self.positive(arguments, "efficiency", "rocket_motor"))
        let curve: RocketSolidMotor.Curve
        do { curve = try motor.fire(ambient: (arguments["ambientBar"]?.number ?? 1.01325) * 1e5) } catch { throw Failure("the motor cannot hold a chamber pressure: the throat is too wide for the burning surface") }
        let every = max(1, curve.points.count / 20)
        let samples: [JSONValue] = stride(from: 0, to: curve.points.count, by: every).map { index in
            let point = curve.points[index]
            return ["timeS": Self.rounded(point.time), "thrustN": Self.rounded(point.thrust), "pressureBar": Self.rounded(point.pressure / 1e5)]
        }
        return [
            "totalImpulseNs": Self.rounded(curve.totalImpulse), "class": .string(curve.impulseClass), "burnTimeS": Self.rounded(curve.burnTime),
            "averageThrustN": Self.rounded(curve.averageThrust), "peakThrustN": Self.rounded(curve.points.map(\.thrust).max() ?? 0),
            "peakPressureBar": Self.rounded(curve.peakPressure / 1e5), "propellantKg": Self.rounded(curve.propellantMass), "curve": .array(samples),
            "note": .string("quasi-steady chamber, no erosive burning, no ignition transient; c* is the ideal of the gas given"),
        ]
    }

    /// A rocket made for a flight: its stage, where its mass is centred at liftoff, m from the nose's tip, and the catalog's motor in it.
    private struct Launched {
        var stage: RocketStage
        var wetCentre: Double
        var motor: RocketCatalogMotor?
    }

    /// The rocket component `rocket` names, or the first one of the project.
    private func rocketComponent(_ arguments: JSONValue) throws -> Launched {
        let rocket: Component
        if arguments["rocket"]?.string != nil {
            rocket = try component(arguments, "rocket")
        } else if let first = store.graph.components.values.filter({ $0.kind == RocketKinds.rocket.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            rocket = first
        } else {
            throw Failure(
                "there is no rocket: add one with load_preset (\(RocketPresets.all.map(\.id).joined(separator: ", "))), or give airframe, dryMassG, "
                    + "centreOfMassMm and motor")
        }
        let vehicle: RocketKinds.Vehicle
        do { vehicle = try RocketKinds.vehicle(of: rocket.id, in: store.graph, registry: store.registry) } catch { throw Failure("\(error)") }
        return Launched(stage: vehicle.stage, wetCentre: vehicle.wetCentre, motor: vehicle.motor)
    }

    /// The rocket the call describes: its airframe, its mass and a steady motor or one of the catalog's, whose case joins the mass.
    private func describedRocket(_ arguments: JSONValue) throws -> Launched {
        let frame = arguments["airframe"], fins = frame?["fins"], motor = arguments["motor"]
        guard let shape = RocketAirframe.NoseShape(rawValue: frame?["noseShape"]?.string ?? "ogive") else { throw Failure("airframe.noseShape is cone, ogive or parabola") }
        let diameter = try Self.positive(frame, "diameterMm", "airframe") / 1000, nose = try Self.positive(frame, "noseLengthMm", "airframe") / 1000
        let body = try Self.positive(frame, "bodyLengthMm", "airframe") / 1000
        var finSets: [RocketAirframe.Fins] = []
        if let fins {
            guard let count = fins["count"]?.number, [3, 4, 6].contains(Int(count)) else { throw Failure("airframe.fins.count is 3, 4 or 6, as Barrowman's equations take") }
            let root = try Self.positive(fins, "rootMm", "airframe.fins") / 1000
            finSets = [
                RocketAirframe.Fins(
                    count: Int(count), rootChord: root, tipChord: (fins["tipMm"]?.number ?? 0) / 1000, span: try Self.positive(fins, "spanMm", "airframe.fins") / 1000,
                    sweep: (fins["sweepMm"]?.number ?? 0) / 1000, position: nose + body - root, thickness: (fins["thicknessMm"]?.number ?? 2) / 1000)
            ]
        }
        let airframe = RocketAirframe(nose: .init(shape: shape, length: nose, diameter: diameter), sections: [.tube(length: body)], fins: finSets, roughness: 20e-6)
        let length = airframe.length
        var dry = try Self.positive(arguments, "dryMassG", "rocket_flight") / 1000, centre = try Self.positive(arguments, "centreOfMassMm", "rocket_flight") / 1000
        let engine: RocketEngine, position: Double, catalog: RocketCatalogMotor?
        if let name = motor?["name"]?.string {
            guard let found = RocketMotorCatalog.named(name) else {
                throw Failure("no motor \(name) in the catalog; it has \(RocketMotorCatalog.motors.map(\.commonName).joined(separator: ", "))")
            }
            position = (motor?["positionMm"]?.number).map { $0 / 1000 } ?? length - found.length / 2
            let casing = found.totalMass - found.propellantMass
            (centre, dry) = ((dry * centre + casing * position) / (dry + casing), dry + casing)
            (engine, catalog) = (found.engine, found)
        } else {
            let thrust = try Self.positive(motor, "thrustN", "motor"), burn = try Self.positive(motor, "burnTimeS", "motor")
            let propellant = try Self.positive(motor, "propellantG", "motor") / 1000
            position = (motor?["positionMm"]?.number ?? length * 1000 - 30) / 1000
            (engine, catalog) = (.steady(thrust: thrust, massFlow: propellant / burn, burnTime: burn, exitArea: 0), nil)
        }
        var parachute: RocketParachute?
        if let chute = arguments["parachute"] {
            parachute = RocketParachute(
                area: try Self.positive(chute, "areaM2", "parachute"), dragCoefficient: try Self.positive(chute, "dragCoefficient", "parachute"), delay: chute["delayS"]?.number ?? 1)
        }
        let stage = RocketStage(
            airframe: airframe, dryMass: dry, dryCentre: centre, dryInertia: dry * length * length / 12, engine: engine, propellantCentre: position, nozzle: length,
            separation: 0, parachute: parachute)
        let propellant = engine.propellantMass
        return Launched(stage: stage, wetCentre: (dry * centre + propellant * position) / (dry + propellant), motor: catalog)
    }

    func rocketFlight(_ arguments: JSONValue) throws -> JSONValue {
        let launch = arguments["launch"]
        let rocket = arguments["airframe"] == nil ? try rocketComponent(arguments) : try describedRocket(arguments)
        // From the project's place in the world if there is one: the turning Earth there, its height, its weather's air and wind.
        let place = try site([:])?.1
        let given: WorldWind? = (launch?["windMs"]?.number).map { WorldWind(speed10: $0, from: (launch?["windFromDeg"]?.number ?? 270) * .pi / 180, exponent: 1.0 / 7) }
        let wind = given ?? place.flatMap { $0.weather.wind.speed10 > 0 ? $0.weather.wind : nil }
        let earth: RocketEarth = place.map { .wgs84(latitude: $0.latitude, longitude: $0.longitude) } ?? .sphere
        let atmosphere = place.map { WorldAtmosphere.offset(temperature: $0.weather.temperatureOffset, seaLevelPressure: $0.weather.seaLevelPressure) } ?? .standard
        let angle = (launch?["angleDeg"]?.number ?? 90) * .pi / 180
        // The place's gusts are one draw of turbulence; another seed flies another.
        let seed = UInt64(max(launch?["gustSeed"]?.number ?? 1, 0))
        let flight: RocketFlight.Result
        do {
            flight = try RocketFlight.fly(
                [rocket.stage],
                launch: RocketLaunch(
                    altitude: place?.height ?? 0, elevation: angle, azimuth: .pi / 2, railLength: launch?["railM"]?.number ?? 1, wind: wind, earth: earth,
                    atmosphere: atmosphere, gusts: place?.weather.gusts, gustSeed: seed),
                duration: rocket.stage.parachute == nil ? 300 : 1800)
        } catch {
            throw Failure("the flight could not be worked out: \(error)")
        }
        let airframe = rocket.stage.airframe, margin = airframe.stabilityMargin(centreOfMass: rocket.wetCentre)
        let landed = flight.samples.last?.position ?? .zero
        var warnings: [String] = []
        if margin < 1 { warnings.append(String(format: "the margin is %.2f calibers at liftoff, under one: it may not fly straight", margin)) }
        if flight.railExitSpeed < 15, flight.apogee > 0 { warnings.append(String(format: "it leaves the rail at %.1f m/s, under 15: wind may turn it off course", flight.railExitSpeed)) }
        if flight.apogee == 0 { warnings.append("its thrust does not lift its weight: it stays on the pad") }
        var answer: [String: JSONValue] = [
            "apogeeM": Self.rounded(flight.apogee), "apogeeTimeS": Self.rounded(flight.apogeeTime), "maxSpeedMs": Self.rounded(flight.maxSpeed),
            "maxMach": Self.rounded(flight.maxMach), "railExitSpeedMs": Self.rounded(flight.railExitSpeed), "stabilityMarginCal": Self.rounded(margin),
            "centreOfPressureMm": Self.rounded(airframe.centreOfPressure * 1000), "landingTimeS": Self.rounded(flight.landing),
            "landingDistanceM": Self.rounded((landed.x * landed.x + landed.y * landed.y).squareRoot()),
            "events": .array(flight.events.map { ["name": .string($0.name), "timeS": Self.rounded($0.time), "altitudeM": Self.rounded($0.altitude), "speedMs": Self.rounded($0.speed)] }),
            "warnings": .array(warnings.map { .string($0) }),
            "earth": .string(earth == .sphere ? "a still sphere, the standard atmosphere" : "the turning WGS 84 Earth at the project's place, under its weather"),
            "gusts": .string(place?.weather.gusts.map { _ in "Dryden's gusts of the place's weather, seed \(seed): another gustSeed flies another draw" } ?? "none"),
            "note": .string("six degrees of freedom, Barrowman's centre of pressure, drag by OpenRocket's build-up checked against OpenRocket 22.02"),
        ]
        if let motor = rocket.motor {
            let burnTime = motor.times[motor.times.count - 1]
            answer["motor"] = [
                "name": .string(motor.commonName), "designation": .string(motor.designation), "totalImpulseNs": Self.rounded(motor.totalImpulse),
                "class": .string(RocketSolidMotor.impulseClass(motor.totalImpulse)), "burnTimeS": Self.rounded(burnTime),
                "averageThrustN": Self.rounded(motor.totalImpulse / burnTime), "delaysS": .array(motor.delays.map { Self.rounded($0) }),
            ]
            // The ejection charge is best fired at apogee: the delay from burnout to it, and the offered one nearest.
            let best = flight.apogeeTime - flight.burnout.time
            answer["bestDelayS"] = Self.rounded(best)
            if let nearest = motor.delays.min(by: { abs($0 - best) < abs($1 - best) }) { answer["nearestDelayS"] = Self.rounded(nearest) }
        }
        return .object(answer)
    }
}
