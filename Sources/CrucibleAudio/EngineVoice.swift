import AVFoundation
import os

/// An engine's note for the sound card: a node to connect into an `AVAudioEngine`, which reads the note's table a block at a time
/// on the sound's own thread. A new note is left for that thread to pick up when it next comes round, and it brings it in over a
/// fiftieth of a second; the thread itself waits for nothing.
public final class EngineVoice {
    /// The oscillator, which only the sound's thread touches.
    private final class Core: @unchecked Sendable {
        var oscillator = NoteOscillator()
    }

    public let node: AVAudioSourceNode
    public let sampleRate: Double
    private let waiting = OSAllocatedUnfairLock<NoteOscillator.Voice?>(initialState: nil)

    public init(sampleRate: Double = 44100) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { preconditionFailure("no sound format of \(sampleRate) Hz") }
        self.sampleRate = sampleRate
        let (waiting, core, fade) = (waiting, Core(), Int(sampleRate / 50))
        node = AVAudioSourceNode(format: format) { _, _, count, buffers in
            // A voice that waits is taken if nobody is leaving one this instant; if somebody is, a block later.
            let taken = waiting.withLockIfAvailable { voice -> NoteOscillator.Voice? in
                defer { voice = nil }
                return voice
            }
            if let voice = taken ?? nil { core.oscillator.turn(to: voice, over: fade) }
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                core.oscillator.render(into: UnsafeMutableBufferPointer(start: buffer.mData?.assumingMemoryBound(to: Float.self), count: Int(count)))
            }
            return noErr
        }
    }

    /// Plays `note` from now on, its largest swing `gain` of full scale.
    public func sing(_ note: ExhaustNote, gain: Float = 0.3) {
        let voice = NoteOscillator.Voice(note, sampleRate: sampleRate, gain: gain)
        waiting.withLock { $0 = voice }
    }

    /// Lets the sound die away.
    public func hush() { waiting.withLock { $0 = .silence } }
}
