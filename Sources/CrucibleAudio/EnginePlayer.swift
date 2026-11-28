import AVFoundation

/// Something that plays a note aloud for a while.
@MainActor
public protocol EngineSpeaker {
    func play(_ note: ExhaustNote, seconds: Double) throws
}

/// The loudspeaker: an engine's voice through the sound card, which is not touched before the first note. A note plays for its
/// seconds and dies away; one that comes while another plays takes its place, the first gliding into it.
@MainActor
public final class EnginePlayer: EngineSpeaker {
    private let voice = EngineVoice()
    private var engine: AVAudioEngine?
    private var ending: Task<Void, Never>?

    public init() {}

    public func play(_ note: ExhaustNote, seconds: Double) throws {
        let engine = engine ?? AVAudioEngine()
        if self.engine == nil {
            engine.attach(voice.node)
            engine.connect(voice.node, to: engine.mainMixerNode, format: voice.node.outputFormat(forBus: 0))
            self.engine = engine
        }
        voice.sing(note)
        if !engine.isRunning { try engine.start() }
        ending?.cancel()
        ending = Task { [voice, engine] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            voice.hush()
            // The note dies away in a fiftieth of a second; the card is let go a little after.
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { engine.stop() }
        }
    }
}
