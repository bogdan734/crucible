import AVFoundation
import Foundation
import Testing

@testable import CrucibleAudio
@testable import CrucibleEngine

/// A note read from its table by the sound's thread: its pitch, its changes without a click, and the time a block takes.
@Suite(.serialized) struct EngineVoiceTests {
    /// A note of a cycle of `period` s whose harmonics are the given swings of cosine, the first at the cycle's own frequency.
    private func note(period: Double, _ cosines: [Double]) -> ExhaustNote {
        // Built from a flow whose rate of change, heard at a metre in air of density 4π, is those cosines.
        var breath = EngineBreath(rpm: 120 / period, cylinders: 4)
        breath.times = (0..<4000).map { period * Double($0) / 4000 }
        breath.intakeVolume = breath.times.map { _ in 0 }
        breath.exhaustVolume = breath.times.map { time in
            let middle = time + period / 8000
            return cosines.enumerated().reduce(0) { $0 + $1.element * sin(2 * .pi * Double($1.offset + 1) * middle / period) / (2 * .pi * Double($1.offset + 1) / period) }
        }
        var listener = ExhaustNote.Listener(exhaust: 1, intake: 1)
        (listener.density, listener.soundSpeed) = (4 * .pi, 1e12)
        return ExhaustNote(breath, heard: listener, harmonics: max(cosines.count, 1))
    }

    private func rendered(_ oscillator: inout NoteOscillator, frames: Int) -> [Float] {
        var samples = [Float](repeating: 0, count: frames)
        samples.withUnsafeMutableBufferPointer { oscillator.render(into: $0) }
        return samples
    }

    /// The strength of `hertz` in `samples` at 44.1 kHz (Goertzel's sum).
    private func strength(_ samples: [Float], at hertz: Double) -> Double {
        let turn = 2 * Double.pi * hertz / 44100
        var (real, imaginary) = (0.0, 0.0)
        for (index, sample) in samples.enumerated() {
            real += Double(sample) * cos(turn * Double(index))
            imaginary += Double(sample) * sin(turn * Double(index))
        }
        return (real * real + imaginary * imaginary).squareRoot() * 2 / Double(samples.count)
    }

    @Test func aTableIsReadAtTheCyclesOwnFrequency() {
        // A cycle of 10 ms that is one cosine: 100 Hz at 44.1 kHz, its top at half of full scale. Brought in over one frame, it
        // starts at its top at the frame after, and a second of it is that cosine, sample for sample, to a part in ten thousand:
        // the table has 4096 points to a cycle and is read with a straight line between.
        var oscillator = NoteOscillator()
        #expect(rendered(&oscillator, frames: 64).allSatisfy { $0 == 0 })
        let voice = NoteOscillator.Voice(note(period: 0.01, [1]), sampleRate: 44100, gain: 0.5)
        #expect(voice.table.count == 4096 && abs(voice.table[0] - 0.5) < 1e-6 && abs(voice.table[2048] + 0.5) < 1e-6 && abs(voice.pace - 100 / 44100.0) < 1e-15)
        oscillator.turn(to: voice, over: 1)
        let samples = rendered(&oscillator, frames: 44101)
        #expect(samples[0] == 0 && samples.dropFirst().enumerated().allSatisfy { abs(Double($0.element) - 0.5 * cos(2 * .pi * 100 * Double($0.offset) / 44100)) < 1e-4 }, "\(samples[0...4])")
        // No sound is no sound.
        #expect(NoteOscillator.Voice.silence.table == [Float](repeating: 0, count: 4096) && NoteOscillator.Voice.silence.pace == 0)
        #expect(NoteOscillator.Voice(note(period: 0.01, [0]), sampleRate: 44100, gain: 0.5).table.allSatisfy { $0 == 0 })
    }

    @Test func harmonicsAboveHalfTheSampleRateAreLeftOut() {
        // A cycle of 0.1 ms, 10 kHz, with a second and a third harmonic as strong: at 44.1 kHz the third, 30 kHz, cannot be played and
        // is left out, and the table's top is the two that can.
        let voice = NoteOscillator.Voice(note(period: 1e-4, [1, 1, 1]), sampleRate: 44100, gain: 1)
        #expect(abs(voice.table[0] - 1) < 1e-6 && abs(voice.table[1024] + 0.5) < 1e-4, "\(voice.table[0]) \(voice.table[1024])")
        let all = NoteOscillator.Voice(note(period: 1e-4, [1, 1, 1]), sampleRate: 96000, gain: 1)
        #expect(abs(all.table[0] - 1) < 1e-6 && abs(all.table[1024] + 1.0 / 3) < 1e-4, "\(all.table[1024])")
    }

    @Test func aNewNoteComesInWithoutAClick() {
        // From 100 Hz to 150 Hz, half as loud, over 882 frames, a fiftieth of a second: no step between two samples is larger than
        // the steepest the low note could make at the high one's pace, and after the change the sound is the new note alone.
        var oscillator = NoteOscillator()
        let (low, high) = (NoteOscillator.Voice(note(period: 0.01, [1]), sampleRate: 44100, gain: 0.5), NoteOscillator.Voice(note(period: 1 / 150.0, [1]), sampleRate: 44100, gain: 0.25))
        oscillator.turn(to: low, over: 1)
        var samples = rendered(&oscillator, frames: 1000)
        oscillator.turn(to: high, over: 882)
        samples += rendered(&oscillator, frames: 441)
        // Another change while the first is half way: back to the low note, from the mixture the two have got to.
        oscillator.turn(to: low, over: 882)
        samples += rendered(&oscillator, frames: 2000)
        let steepest = 0.5 * 2 * Double.pi * 150 / 44100
        // (The very first note was brought in over one frame, from silence to its top: that step is left out.)
        let jumps = zip(samples.dropFirst(), samples.dropFirst(2)).map { abs(Double($1 - $0)) }
        #expect((jumps.max() ?? 1) < 1.05 * steepest, "\(jumps.max() ?? 1) against \(steepest)")
        // Both notes being the same cosine, the sound is that cosine of the place in the cycle, at a strength and a pace that
        // slide in straight lines: from 0.5 at 100 Hz towards 0.25 at 150 Hz for 441 frames of 882, which gets them to 0.375 and
        // 125 Hz, and from there back to 0.5 and 100 Hz over 882 more.
        let (slow, fast) = (100 / 44100.0, 150 / 44100.0)
        var (place, wanted) = (0.0, [Double]())
        for frame in 0..<3441 {
            let share = frame < 1000 ? 0 : frame < 1441 ? Double(frame - 1000) / 882 : 0.5 - 0.5 * min(1, Double(frame - 1441) / 882)
            wanted.append((0.5 - 0.25 * share) * cos(2 * .pi * place))
            if frame > 0 { place += slow + (fast - slow) * share }
        }
        #expect(zip(samples, wanted).dropFirst().allSatisfy { abs(Double($0) - $1) < 2e-4 }, "\(zip(samples, wanted).dropFirst().map { abs(Double($0) - $1) }.max() ?? 0)")
        // Once in, the low note is alone: its strength over the last 441 frames, one of its cycles, is its half of full scale.
        #expect(abs(strength(Array(samples.suffix(441)), at: 100) - 0.5) < 0.01)
        // A note brought in over one frame is there at the next; one brought in over none is too.
        var sudden = NoteOscillator()
        sudden.turn(to: low, over: 0)
        #expect(abs(rendered(&sudden, frames: 3)[1] - 0.5) < 1e-6)
        // Silence comes in the same way: the sound dies away to nothing.
        oscillator.turn(to: .silence, over: 441)
        let dying = rendered(&oscillator, frames: 500)
        #expect(dying[441...].allSatisfy { $0 == 0 } && dying[..<100].contains { abs($0) > 0.1 } && zip(dying, dying.dropFirst()).allSatisfy { abs($1 - $0) < Float(1.05 * steepest) })
    }

    @Test func aBlockOfTenMillisecondsTakesFarLess() {
        // 441 frames are the 10 ms a small buffer holds: reading them from the table takes, in the middle of a hundred tries, under
        // a tenth of a millisecond, a hundredth of the buffer, even while a new note is coming in.
        var oscillator = NoteOscillator()
        oscillator.turn(to: NoteOscillator.Voice(note(period: 0.01, [1, 0.5, 0.25]), sampleRate: 44100, gain: 0.5), over: 44100)
        var times: [Double] = []
        for _ in 0..<100 {
            let started = ContinuousClock.now
            _ = rendered(&oscillator, frames: 441)
            times.append(Double((ContinuousClock.now - started).components.attoseconds) / 1e18)
        }
        #expect(times.sorted()[50] < 1e-4, "\(times.sorted()[50]) s")
    }

    @Test func theSoundCardsThreadPlaysTheNoteItIsLeft() throws {
        // The voice in a sound engine that renders into memory instead of a loudspeaker, joined straight to its output (a mixer
        // between would take 3 dB off a single channel): a second of an engine's note at 3000 rpm
        // with four cylinders — here a cycle of 40 ms whose fourth harmonic is the strongest — has its peak at 100 Hz, the
        // frequency the cylinders fire at, and nowhere within 2 % of it is anything stronger.
        let voice = EngineVoice(), engine = AVAudioEngine()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        engine.attach(voice.node)
        engine.connect(voice.node, to: engine.outputNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4410)
        try engine.start()
        defer { engine.stop() }
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4410))
        func heard(_ blocks: Int) throws -> [Float] {
            var samples: [Float] = []
            for _ in 0..<blocks {
                #expect(try engine.renderOffline(4410, to: buffer) == .success)
                let channel = try #require(buffer.floatChannelData?[0])
                samples += UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            }
            return samples
        }
        // Before any note there is silence.
        #expect(try heard(1).allSatisfy { $0 == 0 } && voice.sampleRate == 44100 && EngineVoice(sampleRate: 48000).sampleRate == 48000)
        voice.sing(note(period: 0.04, [0.2, 0.1, 0.3, 1, 0.2, 0.1, 0.1, 0.5]))
        _ = try heard(1)
        let second = try heard(10)
        let strengths = stride(from: 50.0, through: 250, by: 1).map { ($0, strength(second, at: $0)) }
        let peak = try #require(strengths.max { $0.1 < $1.1 })
        #expect(second.count == 44100 && abs(peak.0 / 100 - 1) <= 0.02 && peak.0 == 100, "\(peak)")
        // Its strength is the gain, 0.3 of full scale, shared among the harmonics as the note has them: 0.3 over the 2.5 they
        // could reach together, the fourth being 1 of that.
        #expect(abs(peak.1 - 0.3 / 2.5) < 0.005 && abs(strength(second, at: 200) - 0.5 * 0.3 / 2.5) < 0.005 && strength(second, at: 110) < 0.005, "\(peak.1)")
        // Hushed, the sound dies within a fiftieth of a second and stays dead.
        voice.hush()
        _ = try heard(1)
        #expect(try heard(1).allSatisfy { $0 == 0 })
    }
}
