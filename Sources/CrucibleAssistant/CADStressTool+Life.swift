import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The `life` block of `cad_stress` and `cad_heat`: what the air and the years do to a part, asked with `environment`.
extension ToolBox {
    /// The environment a call gives, read; nil when it gives none.
    static func environment(_ value: JSONValue?) throws -> CADEnvironment? {
        guard let value else { return nil }
        let object = try foundation(value)
        do {
            return try CADStudyReader.environment(from: object)
        } catch {
            throw Failure(error.description)
        }
    }

    /// A zinc coat is on carbon steel: asked of parts with none of it, it is a mistake, named here before any solve.
    static func zincNeedsSteel(_ environment: CADEnvironment?, materials: [CADMaterial], of name: String) throws {
        guard let environment, environment.zinc > 0, !materials.contains(where: { $0.family == .carbonSteel }) else { return }
        throw Failure("environment.zincUm is a coat on carbon steel, and \(name) has none: it is \(Set(materials.map(\.name)).sorted().joined(separator: ", "))")
    }

    /// The thinnest wall of the CAD part `id`, metres, as the print check measures it, for a material that thins evenly; nil for others.
    func thinnestWall(_ id: ComponentID, of material: CADMaterial, cad: CADPartBuilder) async throws -> Double? {
        guard material.family == .carbonSteel else { return nil }
        do {
            let report = try await cad.printCheck(
                id, in: store.graph, registry: store.registry, minWall: PrintCheck.usualMinWall, overhangAngle: PrintCheck.usualOverhang)
            return report.walls.thinnest
        } catch {
            throw Failure("the thinnest wall of \(id.raw) could not be measured for its corrosion: \(error)")
        }
    }

    /// Where and how long, in words.
    static func environmentWords(_ environment: CADEnvironment, celsius: Double) -> String {
        let air = environment.corrosivity
        return "\(air.rawValue), \(air.words), for \(String(format: "%.3g", environment.years)) years at \(String(format: "%.3g", celsius)) °C"
            + (environment.outdoors ? ", outdoors" : "")
    }

    /// What the air and the years do to a part of `material` whose largest stress away from its supports is `stress`, Pa: the loss of
    /// its steel in micrometres and what it leaves of its wall and margin, the heat ageing of a plastic in hours, and the flags in words.
    static func lifeAnswer(_ life: CADLife, material: CADMaterial, environment: CADEnvironment, stress: Double?) -> [String: JSONValue] {
        func number(_ value: Double) -> String { String(format: "%.3g", value) }
        func range(_ range: ClosedRange<Double>, _ scale: Double) -> JSONValue {
            .array([range.lowerBound, range.upperBound].map { $0.isFinite ? .number(Digits.significant($0 * scale)) : .null })
        }
        var answer: [String: JSONValue] = [:]
        if let loss = life.loss {
            var corrosion: [String: JSONValue] = [
                "lossUmPerFace": range(loss, 1e6), "zincUmPerYear": range(environment.corrosivity.zincRate, 1e6),
                "note": .string(
                    "uniform loss of carbon steel in the air of the class: ISO 9223's first-year rates, from the top of the class below to its own, "
                        + "and ISO 9224's time exponents, 0.523 at the least and 0.575 at the most, both faces wet; the thinnest wall by the print check; "
                        + "the safety factor times the square of the share of the wall left, as in bending: the safe side"),
            ]
            corrosion["zincCoatYears"] = life.zincYears.map { range($0, 1) }
            corrosion["thinnestWallMm"] = life.wall.map { .number(Digits.significant($0 * 1000)) }
            corrosion["wallLeftMm"] = life.wallLeft.map { range($0, 1000) }
            corrosion["safetyFactor"] = life.safetyFactor.map { range($0, 1) }
            let lost = "loses \(number(loss.lowerBound * 1e6)) to \(number(loss.upperBound * 1e6)) µm from each face"
            var verdict = lost
            if let left = life.wallLeft, let wall = life.wall {
                verdict =
                    left.lowerBound <= 0
                    ? "may rust through: its thinnest wall, \(number(wall * 1000)) mm, can be gone within the years"
                    : "\(lost): its thinnest wall, \(number(wall * 1000)) mm, keeps \(number(left.lowerBound * 1000)) to \(number(left.upperBound * 1000)) mm"
                if let margin = life.safetyFactor, left.lowerBound > 0 {
                    verdict += "; the safety factor falls to \(number(margin.lowerBound)) to \(number(margin.upperBound))"
                        + (margin.lowerBound < 1 ? ", below 1: thinned, it can yield" : "")
                }
            }
            corrosion["verdict"] = .string(verdict)
            answer["corrosion"] = .object(corrosion)
        }
        if let hours = life.halfLifeHours {
            answer["heatAgeing"] = [
                "hoursToHalfStrength": .number(Digits.significant(hours)), "celsius": .number(Digits.significant(life.celsius)),
                "note": .string(
                    "the 10 K rule from a relative thermal index of \(number(CADEnvironmentRules.absThermalIndex)) °C for generic ABS (UL 746B; not confirmed): "
                        + "half as long for each 10 K hotter, within a factor of 2 to 3; a grade's own index replaces it. No service life in years is given for a plastic"),
            ]
        }
        answer["flags"] = .array(life.flags.map { .string(flagWords($0, life: life, material: material, environment: environment, stress: stress)) })
        return answer
    }

    private static func flagWords(_ flag: CADLife.Flag, life: CADLife, material: CADMaterial, environment: CADEnvironment, stress: Double?) -> String {
        func number(_ value: Double) -> String { String(format: "%.3g", value) }
        let air = environment.corrosivity.rawValue
        switch flag {
        case .pits:
            return "\(material.name) does not thin evenly: it stays passive or pits, and no pit depth is counted"
        case .salt:
            return "stainless steel in \(air), near salt, pits and corrodes in crevices, and warm and under tension it can crack (chloride stress corrosion); no depth or life is counted"
        case .creep(let from):
            return "at \(number(life.celsius)) °C, at or above the \(number(from)) °C from which \(material.name) creeps, a load that stays is governed by creep, not yield, "
                + "and creep is not counted; the strengths used are short-time values"
        case .plasticCreep(let overLimit):
            let limit = material.yieldStrength / 3 / 1e6
            return "ABS creeps even at room temperature: under a load that stays expect 1.4 to 2 times this movement within weeks"
                + (overLimit ? "; its stress, \(number((stress ?? 0) / 1e6)) MPa, is above a third of its yield, \(number(limit)) MPa, so under a load that stays the yield verdict does not stand" : "")
        case .sunlight:
            return "ABS outdoors without a coat or a UV stabiliser yellows and turns brittle at the surface within months: not for outdoors bare"
        case .heatAgeing:
            return "by heat alone it loses half of its strength in about \(number(life.halfLifeHours ?? 0)) h at \(number(life.celsius)) °C, within the \(number(environment.years)) years asked"
        case .corrosionFatigue:
            return "in \(air) corrosion takes away the endurance limit of loads that come and go: a fatigue verdict of for ever does not stand, and corrosion fatigue is not counted"
        case .unknown:
            return "\(material.name) is a material of one's own: nothing is known here of how it corrodes, creeps or ages"
        }
    }

    /// The joints of an assembly where two metals touch in air wet enough for the less noble to corrode faster, in words.
    static func galvanicWords(_ joints: [[String]], materials: [String: CADMaterial], in environment: CADEnvironment) -> [String] {
        joints.compactMap { between -> String? in
            guard between.count == 2, let first = materials[between[0]], let second = materials[between[1]], let a = first.family, let b = second.family,
                let less = CADEnvironmentRules.lessNoble(a, b, in: environment.corrosivity)
            else { return nil }
            let (lessPart, lessMaterial, other, otherMaterial) = less == a ? (between[0], first, between[1], second) : (between[1], second, between[0], first)
            return "\(lessPart), of \(lessMaterial.name), touches \(other), of \(otherMaterial.name), in \(environment.corrosivity.rawValue): where the joint gets wet "
                + "the less noble \(lessMaterial.name) corrodes faster (galvanic corrosion); no depth is counted"
        }
    }
}
