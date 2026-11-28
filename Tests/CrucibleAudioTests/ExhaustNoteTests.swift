import CrucibleChem
import Foundation
import Testing

@testable import CrucibleAudio
@testable import CrucibleEngine

/// The sound of an engine's breath: a simple source's pressure, its harmonics, and where the cylinders' firing shows in them.
@Suite(.serialized) struct ExhaustNoteTests {
    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// A cycle of 40 ms in 4000 even steps, the flows given by the middle of each step.
    private func breath(exhaust: (Double) -> Double, intake: (Double) -> Double = { _ in 0 }) -> EngineBreath {
        var breath = EngineBreath(rpm: 3000, cylinders: 4)
        breath.times = (0..<4000).map { Double($0) * 1e-5 }
        breath.exhaustVolume = breath.times.map { exhaust($0 + 5e-6) }
        breath.intakeVolume = breath.times.map { intake($0 + 5e-6) }
        return breath
    }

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

    @Test func aSwingingFlowIsHeardAsItsRateOfChange() {
        // 0.01 m³/s swinging at 100 Hz out of a pipe's end: a metre away the pressure swings ρ₀ Q ω / 4πr = 1.204 · 0.01 · 628.3 /
        // 12.57 = 0.602 Pa, which is 86.6 dB; it is the flow's rate of change, a cosine for a sine, and comes 1/343 s late.
        let pace = 2 * Double.pi * 100
        let note = ExhaustNote(breath(exhaust: { 0.01 * sin(pace * $0) }), heard: .init(exhaust: 1, intake: 1))
        let wanted = 1.204 * 0.01 * pace / (4 * .pi)
        #expect(note.harmonics.count == 200 && note.period == 0.04 && note.firing == 100)
        #expect(abs(note.harmonics[3].pascals / wanted - 1) < 1e-5 && note.harmonics[3].frequency == 100 && note.strongest == note.harmonics[3], "\(note.harmonics[3])")
        #expect(abs(note.harmonics[3].cosine - wanted * cos(pace / 343)) < 1e-5 * wanted && abs(note.harmonics[3].sine - wanted * sin(pace / 343)) < 1e-5 * wanted)
        #expect(note.harmonics.enumerated().allSatisfy { $0.offset == 3 || $0.element.pascals < 1e-9 } && note.harmonics[0].frequency == 25 && note.harmonics[199].frequency == 5000)
        #expect(abs(note.level - 20 * log10(wanted / 2.squareRoot() / 20e-6)) < 1e-4 && abs(note.level - 86.56) < 0.01, "\(note.level)")
        // Through a cycle the pressure is that cosine, late.
        let wave = note.wave(samples: 400)
        #expect(wave.count == 400 && wave.enumerated().allSatisfy { abs($0.element - wanted * cos(pace * (0.04 * Double($0.offset) / 400 - 1 / 343.0))) < 1e-5 * wanted })
        // Twice as far it is half as strong, 6 dB down; in thinner, colder air it is weaker and later.
        let far = ExhaustNote(breath(exhaust: { 0.01 * sin(pace * $0) }), heard: .init(exhaust: 2, intake: 1))
        #expect(abs(far.harmonics[3].pascals / wanted - 0.5) < 1e-5 && abs(note.level - far.level - 20 * log10(2.0)) < 1e-6)
        var high = ExhaustNote.Listener(exhaust: 1, intake: 1)
        (high.density, high.soundSpeed) = (0.602, 300)
        let thin = ExhaustNote(breath(exhaust: { 0.01 * sin(pace * $0) }), heard: high)
        #expect(abs(thin.harmonics[3].pascals / wanted - 0.5) < 1e-5 && abs(thin.harmonics[3].cosine - wanted / 2 * cos(pace / 300)) < 1e-5 * wanted)
        #expect(ExhaustNote.Listener(exhaust: 1, intake: 1).density == 1.204 && ExhaustNote.Listener(exhaust: 1, intake: 1).soundSpeed == 343)
        // A fuller sound: a second harmonic of the cycle at a third of the strength adds its mean square.
        let two = ExhaustNote(breath(exhaust: { 0.01 * sin(pace * $0) + 0.01 / 3 * 4 * cos(pace / 4 * $0) }), heard: .init(exhaust: 1, intake: 1), harmonics: 8)
        #expect(two.harmonics.count == 8 && abs(two.harmonics[0].pascals / wanted - 1.0 / 3) < 1e-5 && abs(two.level - note.level - 10 * log10(1 + 1.0 / 9)) < 1e-4)
        // A cosine's rate of change is a sine turned over, late like the rest.
        let late = pace / 4 / 343
        #expect(abs(two.harmonics[0].cosine - wanted / 3 * sin(late)) < 1e-5 * wanted && abs(two.harmonics[0].sine + wanted / 3 * cos(late)) < 1e-5 * wanted, "\(two.harmonics[0])")
    }

    @Test func theMouthPullsBackWhatTheTailPushesOut() {
        // The same flow taken in at the mouth as is pushed out at the tail, both as far from the ear: nothing is heard. The mouth
        // alone is the tail turned over; and the two at different distances no longer cancel.
        let pace = 2 * Double.pi * 100
        let flow: (Double) -> Double = { 0.01 * sin(pace * $0) }
        let both = ExhaustNote(breath(exhaust: flow, intake: flow), heard: .init(exhaust: 1.5, intake: 1.5))
        #expect(both.harmonics.allSatisfy { $0.pascals < 1e-9 })
        let (tail, mouth) = (ExhaustNote(breath(exhaust: flow), heard: .init(exhaust: 1, intake: 1)), ExhaustNote(breath(exhaust: { _ in 0 }, intake: flow), heard: .init(exhaust: 1, intake: 1)))
        #expect(abs(mouth.harmonics[3].cosine + tail.harmonics[3].cosine) < 1e-9 && abs(mouth.harmonics[3].sine + tail.harmonics[3].sine) < 1e-9 && mouth.harmonics[3].pascals > 0.6)
        // The mouth's distance is its own: at 2 m it is half as strong.
        let apart = ExhaustNote(breath(exhaust: { _ in 0 }, intake: flow), heard: .init(exhaust: 1, intake: 2))
        #expect(abs(apart.harmonics[3].pascals / mouth.harmonics[3].pascals - 0.5) < 1e-9)
        #expect(ExhaustNote(breath(exhaust: flow, intake: flow), heard: .init(exhaust: 1, intake: 3)).harmonics[3].pascals > 0.3)
    }

    @Test func anEngineIsHeardAtTheFrequencyItFiresAt() throws {
        // Four cylinders at 3000 rpm fire a hundred times a second, and six a hundred and fifty: that harmonic of the cycle is the
        // strongest heard a metre from the tail pipe and the mouth, the gate's ±2 % met to the hertz. Cylinders alike cancel the
        // harmonics between: the largest of those is under a twentieth of it. With open pipes and a litre of collector for all
        // its silencer, it is loud: 117.6 dB and 116.8 dB.
        let fuel = try #require(ChemFuels.named("95"))
        for (cylinders, hertz, decibels) in [(4, 100.0, 117.6), (6, 150.0, 116.8)] {
            let note = ExhaustNote(try EngineBench.breath(engine(cylinders: cylinders), fuel: fuel, rpm: 3000), heard: .init(exhaust: 1, intake: 1))
            let strongest = try #require(note.strongest)
            let between = note.harmonics.enumerated().filter { ($0.offset + 1) % cylinders != 0 }.map(\.element.pascals).max() ?? .infinity
            #expect(note.firing == hertz && strongest.frequency == hertz && between < 0.05 * strongest.pascals, "\(cylinders): \(strongest) \(between)")
            #expect(abs(note.level - decibels) < 1 && strongest.pascals > 8, "\(cylinders): \(note.level) dB")
        }
        // One cylinder fires 25 times a second, and nothing cancels: every harmonic of 25 Hz is there, the first of them too, and
        // the strongest is near where its metre of tail pipe rings, some hundreds of hertz, not where it fires.
        let one = ExhaustNote(try EngineBench.breath(engine(cylinders: 1), fuel: fuel, rpm: 3000), heard: .init(exhaust: 1, intake: 1))
        let strongest = try #require(one.strongest)
        #expect(one.firing == 25 && one.harmonics[0].pascals > 1 && one.harmonics.prefix(20).allSatisfy { $0.pascals > 0.5 }, "\(one.harmonics.prefix(20).map(\.pascals))")
        #expect(strongest.frequency > 150 && strongest.frequency < 600, "\(strongest)")
    }
}
