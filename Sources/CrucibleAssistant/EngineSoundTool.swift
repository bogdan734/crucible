import CrucibleAudio
import CrucibleCore
import CrucibleEngine
import Foundation

/// The tool that tells what an engine sounds like, and plays it.
extension ToolBox {
    static let engineSoundTool = Tool(
        spec: ToolSpec(
            name: "engine_sound",
            description: """
                What an engine sounds like at a speed: the pulses of gas out of its tail pipe and into its intake's mouth, followed \
                in its pipes for one settled cycle and heard in the open as two simple sources. engine: id of an engine \
                component, the first engine when left out; it must have its pipes (ducts tuned: the runners, the plenum and the \
                collector, the intake and tail pipes are its parameters), and no charger. rpm: the speed to listen at. metres: how \
                far the ear is from the tail pipe's end and from the intake's mouth, 1 when left out. seconds: play it through \
                the loudspeaker for that long. The answer: the frequency the cylinders fire at (rpm / 60 × cylinders / 2), the \
                level in dB above 20 µPa, the strongest harmonic, and the eight strongest harmonics in hertz and pascals. It is \
                the sound of the gas's pulses only: no hiss of the flow, no valves or pistons, nothing reflecting; the level is \
                for open pipes, whose collector is all the silencer they have, and is not checked against measurements.
                """,
            parameters: schema(
                ["engine": "id of an engine component; the first engine when left out"], required: ["rpm"],
                extra: [
                    "rpm": ["type": "number", "description": "the speed to listen at"],
                    "metres": ["type": "number", "description": "the ear's distance from the tail pipe's end and the intake's mouth; 1 when left out"],
                    "seconds": ["type": "number", "description": "play it aloud for that long, 30 at most"],
                ]))
    ) { box, arguments, _ in
        try await box.engineSound(arguments)
    }

    func engineSound(_ arguments: JSONValue) async throws -> JSONValue {
        let engine: Component
        if arguments["engine"]?.string != nil {
            engine = try component(arguments, "engine")
        } else if let first = store.graph.components.values.filter({ $0.kind == EngineKinds.engine.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            engine = first
        } else {
            throw Failure("there is no engine: add one with load_preset (\(EnginePresets.all.map(\.id).joined(separator: ", "))) or add_component kind engine")
        }
        guard let rpm = arguments["rpm"]?.number, (300...20000).contains(rpm) else { throw Failure("rpm is the speed to listen at, from 300 to 20000") }
        let metres = arguments["metres"]?.number ?? 1, seconds = arguments["seconds"]?.number
        guard (0.1...1000).contains(metres) else { throw Failure("metres is the ear's distance, from 0.1 to 1000") }
        if let seconds, !(0.1...30).contains(seconds) { throw Failure("seconds is how long to play, from 0.1 to 30") }
        let setup: EngineKinds.Bench
        do { setup = try EngineKinds.bench(of: engine.id, in: store.graph, registry: store.registry) } catch { throw Failure("\(error)") }
        report("Слушаю «\(engine.name)» на \(Int(rpm)) об/мин")
        let (spec, fuel) = (setup.spec, setup.fuel)
        let breath: EngineBreath
        do { breath = try await Task.detached { try EngineBench.breath(spec, fuel: fuel, rpm: rpm) }.value } catch EngineError.noPipes {
            throw Failure("an engine's sound is made in its pipes: set its ducts to tuned")
        } catch {
            throw Failure("the bench stopped: \(error)")
        }
        let note = ExhaustNote(breath, heard: .init(exhaust: metres, intake: metres))
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        func told(_ harmonic: ExhaustNote.Harmonic) -> JSONValue { ["hertz": rounded(harmonic.frequency), "pascals": rounded(harmonic.pascals)] }
        let loudest = note.harmonics.sorted { $0.pascals > $1.pascals }.prefix(8)
        var answer: [String: JSONValue] = [
            "engine": .string(engine.id.raw), "rpm": rounded(rpm), "cylinders": .number(Double(breath.cylinders)), "firingHertz": rounded(note.firing),
            "metres": rounded(metres), "levelDb": rounded(note.level), "strongest": loudest.first.map(told) ?? .null, "harmonics": .array(loudest.map(told)),
            "trust": .string(
                "The gas's pulses at the pipes' open ends, heard in the open as simple sources: no hiss of the flow, no valves or pistons, "
                    + "nothing reflecting. Open pipes with the collector for all their silencer; the level is not checked against measurements."),
        ]
        if let seconds {
            guard let speaker else {
                answer["played"] = false
                return .object(answer)
            }
            do { try speaker.play(note, seconds: seconds) } catch { throw Failure("the loudspeaker would not start: \(error.localizedDescription)") }
            answer["played"] = true
        }
        return .object(answer)
    }
}
