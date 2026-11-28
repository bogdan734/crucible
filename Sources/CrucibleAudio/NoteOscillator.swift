import Foundation

/// One cycle of a note as a table, read round and round at the cycle's own frequency: the work of the sound card's thread, a block
/// of samples at a time, with nothing in it that waits. A new note comes in over a number of frames, the old one going out as it
/// does and the pace sliding from the one's to the other's, the place in the cycle kept: no click, and a change of speed is a glide.
public struct NoteOscillator: Sendable {
    /// A note ready to be read: a cycle of 4096 samples, the largest of them the gain, and the cycles a frame turns.
    public struct Voice: Sendable, Equatable {
        var table: [Float]
        var pace: Double

        /// `note` at `sampleRate` frames a second, its harmonics above half of that left out, its largest swing `gain` of full scale.
        public init(_ note: ExhaustNote, sampleRate: Double, gain: Float) {
            let wave = note.wave(samples: NoteOscillator.size, below: sampleRate / 2), largest = wave.map { abs($0) }.max() ?? 0
            table = wave.map { largest > 0 ? Float($0 / largest) * gain : 0 }
            pace = 1 / (note.period * sampleRate)
        }

        /// No sound at all.
        public static let silence = Voice(table: [Float](repeating: 0, count: NoteOscillator.size), pace: 0)

        private init(table: [Float], pace: Double) { (self.table, self.pace) = (table, pace) }
    }

    static let size = 4096

    private var voice = Voice.silence
    private var coming: Voice?
    /// Frames the coming voice takes to come in, and how many of them are done.
    private var fade = 0
    private var done = 0
    /// The place in the cycle, from nought up to one.
    private var phase = 0.0

    public init() {}

    /// Brings `voice` in over `frames` frames from wherever the sound now is: part of the way to another voice, it starts from the
    /// mixture the two have got to.
    public mutating func turn(to voice: Voice, over frames: Int) {
        if let coming {
            let share = Float(done) / Float(fade)
            for index in self.voice.table.indices { self.voice.table[index] += (coming.table[index] - self.voice.table[index]) * share }
            self.voice.pace += (coming.pace - self.voice.pace) * Double(share)
        }
        (coming, fade, done) = (voice, max(frames, 1), 0)
    }

    /// The next samples.
    public mutating func render(into samples: UnsafeMutableBufferPointer<Float>) {
        for frame in samples.indices {
            let place = phase * Double(Self.size), index = Int(place), part = Float(place - Double(index)), next = (index + 1) % Self.size
            var (value, pace) = (voice.table[index] + (voice.table[next] - voice.table[index]) * part, voice.pace)
            if let coming {
                let share = Float(done) / Float(fade)
                value += (coming.table[index] + (coming.table[next] - coming.table[index]) * part - value) * share
                pace += (coming.pace - pace) * Double(share)
                done += 1
                if done == fade { (voice, self.coming) = (coming, nil) }
            }
            samples[frame] = value
            phase += pace
            if phase >= 1 { phase -= 1 }
        }
    }
}
