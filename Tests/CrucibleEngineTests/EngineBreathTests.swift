import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// What an engine breathes out and in through a cycle: the pulses its sound is made of.
@Suite(.serialized) struct EngineBreathTests {
    private let petrol = ChemFuels.named("95")!

    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// Cylinders of 86 × 86 mm at 10 : 1, each with a 0.4 m intake runner from a 3 l plenum and a 0.5 m exhaust runner into a litre
    /// and a metre of tail pipe.
    private func engine(cylinders: Int) -> EngineSpec {
        EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: cylinders,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.0e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 120e5,
            intakeDucts: EngineDucts(runnerLength: 0.4, runnerDiameter: 0.04, volume: 3e-3, pipeLength: 0.3, pipeDiameter: 0.06, wallTemperature: 320),
            exhaustDucts: EngineDucts(runnerLength: 0.5, runnerDiameter: 0.035, volume: 1e-3, pipeLength: 1, pipeDiameter: 0.045, wallTemperature: 600))
    }

    /// The mean of a line over the cycle, each value holding from its time to the next.
    private func mean(_ line: [Double], _ breath: EngineBreath) -> Double {
        let ends = breath.times.dropFirst() + [breath.period]
        return zip(line, zip(breath.times, ends)).map { $0 * ($1.1 - $1.0) }.reduce(0, +) / breath.period
    }

    /// A line at `count` moments evenly spaced through the cycle.
    private func even(_ line: [Double], _ breath: EngineBreath, count: Int) -> [Double] {
        (0..<count).map { index in
            let time = breath.period * Double(index) / Double(count)
            return line[(breath.times.lastIndex { $0 <= time }) ?? 0]
        }
    }

    @Test func whatLeavesTheTailPipeIsWhatTheCylindersTookIn() throws {
        // Four cylinders at 3000 rpm: through a settled cycle the tail pipe passes the air the bench says the cylinders trap, and the
        // fuel with it, within a hundredth; and so does the intake's mouth, the mixture coming ready from the room.
        let spec = engine(cylinders: 4)
        let breath = try EngineBench.breath(spec, fuel: petrol, rpm: 3000), point = try #require(try EngineBench.sweep(spec, fuel: petrol, speeds: [3000]).first)
        let swept = 4 * Double.pi / 4 * 0.086 * 0.086 * 0.086
        let air = point.volumetricEfficiency * 1e5 / (287.05 * 300) * swept * 3000 / 120, fuel = point.power * point.specificConsumption
        #expect(abs(mean(breath.exhaust, breath) / (air + fuel) - 1) < 0.01 && abs(mean(breath.intake, breath) / (air + fuel) - 1) < 0.01, "\(mean(breath.exhaust, breath)) \(mean(breath.intake, breath)) \(air + fuel)")
        #expect(breath.rpm == 3000 && breath.cylinders == 4 && breath.period == 0.04)
        // The same in cubic metres: the kilograms over them are the gas's density in each opening, the cold mixture's 1.21 kg/m³
        // at the mouth and a quarter of that in the hot gas at the tail; and at no step do the two run opposite ways.
        let (tail, mouth) = (mean(breath.exhaust, breath) / mean(breath.exhaustVolume, breath), mean(breath.intake, breath) / mean(breath.intakeVolume, breath))
        #expect(tail > 0.25 && tail < 0.45 && mouth > 1.19 && mouth < 1.24, "\(tail) \(mouth)")
        #expect(breath.exhaustVolume.count == breath.times.count && breath.intakeVolume.count == breath.times.count)
        #expect(zip(breath.exhaust, breath.exhaustVolume).allSatisfy { $0 * $1 >= 0 } && zip(breath.intake, breath.intakeVolume).allSatisfy { $0 * $1 >= 0 })
        // A step is no coarser than half a degree of the crank: more than 1440 of them, from nought to just short of the cycle's end.
        #expect(breath.times.count > 1440 && breath.times.count == breath.exhaust.count && breath.times.count == breath.intake.count)
        #expect(breath.times[0] == 0 && zip(breath.times, breath.times.dropFirst()).allSatisfy { $0 < $1 && $1 - $0 <= 0.04 / 1440 * 1.0001 })
        #expect((breath.times.last ?? 0) < 0.04 && (breath.times.last ?? 0) > 0.04 - 0.04 / 1440)
    }

    @Test func theLineComesRoundOnceACylinder() throws {
        // Four cylinders alike, firing evenly into one collector: what leaves the tail pipe repeats every 180° of the crank. Shifted
        // by a quarter of the cycle, the line lies on itself within a tenth of its swing at its worst point, a pulse's steep front
        // met half a degree sooner or later. Shifted by an eighth it does not: the pulses are there.
        let breath = try EngineBench.breath(engine(cylinders: 4), fuel: petrol, rpm: 3000)
        let line = even(breath.exhaust, breath, count: 720), swing = (line.max() ?? 0) - (line.min() ?? 0)
        let off = (0..<720).map { abs(line[$0] - line[($0 + 180) % 720]) }.max() ?? .infinity
        let between = (0..<720).map { abs(line[$0] - line[($0 + 90) % 720]) }.max() ?? 0
        #expect(off < 0.1 * swing && between > 0.5 * swing && swing > 0.2, "\(off / swing) \(between / swing) \(swing)")
    }

    @Test func oneCylinderPuffsAndSixHum() throws {
        // One cylinder into its pipe: a puff far above the mean flow at each exhaust stroke, and gas drawn back in between. Six
        // into one collector overlap: the flow never turns back, and its top is within half of its mean above it.
        let one = try EngineBench.breath(engine(cylinders: 1), fuel: petrol, rpm: 3000), six = try EngineBench.breath(engine(cylinders: 6), fuel: petrol, rpm: 3000)
        let (alone, together) = (mean(one.exhaust, one), mean(six.exhaust, six))
        #expect((one.exhaust.max() ?? 0) > 10 * alone && (one.exhaust.min() ?? 0) < -5 * alone, "\(one.exhaust.max() ?? 0) \(one.exhaust.min() ?? 0) \(alone)")
        #expect((six.exhaust.min() ?? 0) > 0 && (six.exhaust.max() ?? 0) < 1.5 * together && together > 5 * alone, "\(six.exhaust.min() ?? 0) \(six.exhaust.max() ?? 0) \(together)")
    }

    @Test func anEngineWithoutItsPipesHasNoBreathToFollow() {
        var bare = engine(cylinders: 4)
        (bare.intakeDucts, bare.exhaustDucts) = (nil, nil)
        #expect(throws: EngineError.noPipes) { try EngineBench.breath(bare, fuel: petrol, rpm: 3000) }
        var half = engine(cylinders: 4)
        half.exhaustDucts = nil
        #expect(throws: EngineError.noPipes) { try EngineBench.breath(half, fuel: petrol, rpm: 3000) }
        var thin = engine(cylinders: 4)
        thin.intakePressure = 500
        #expect(throws: EngineError.noAir) { try EngineBench.breath(thin, fuel: petrol, rpm: 3000) }
        // A charger is counted on the bench without pipes, so a charged engine has no breath to follow either.
        var charged = engine(cylinders: 4)
        charged.boost = .supercharger(EngineSupercharger(displacement: 1e-3, ratio: 2, volumetricEfficiency: 0.8, efficiency: 0.6, boost: 1.6e5))
        #expect(throws: EngineError.boostedPipes) { try EngineBench.breath(charged, fuel: petrol, rpm: 3000) }
        #expect(EngineError.noPipes.description == "an engine's breath is followed in its pipes: give its intake and exhaust ducts")
    }
}
