import CrucibleAudio
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `engine_sound`: what an engine of the project sounds like at a speed, told in numbers and handed to the loudspeaker.
@MainActor @Suite(.serialized) struct EngineSoundToolTests {
    /// A loudspeaker that only notes what it was asked to play.
    @MainActor private final class Listener: EngineSpeaker {
        var played: [(firing: Double, seconds: Double)] = []
        var broken = false

        func play(_ note: ExhaustNote, seconds: Double) throws {
            if broken { throw CocoaError(.fileNoSuchFile) }
            played.append((note.firing, seconds))
        }
    }

    private let store = ProjectStore(registry: FlowKinds.registry)
    private let listener = Listener()

    private func call(_ name: String, _ arguments: JSONValue, deaf: Bool = false) async -> JSONValue {
        let tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil, speaker: deaf ? nil : listener)
        return await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func anEngineWithItsPipesIsHeardAtItsFiringFrequency() async {
        // A four of 1.8 l with its pipes at 3000 rpm fires 100 times a second, and that is its strongest harmonic a metre away:
        // 12.6 Pa, in a sound of 114.9 dB; the eight strongest are all multiples of it, the strongest first.
        _ = await call("load_preset", ["preset": "i4-1.8"])
        _ = await call("set_parameter", ["component": "engine1", "key": "ducts", "value": "tuned"])
        let found = await call("engine_sound", ["rpm": 3000])
        #expect(found["firingHertz"] == 100 && found["cylinders"] == 4 && found["rpm"] == 3000 && found["metres"] == 1 && found["engine"] == "engine1", "\(found)")
        #expect(found["strongest"]?["hertz"] == 100 && abs(number(found["strongest"]?["pascals"]) - 12.63) < 0.7 && abs(number(found["levelDb"]) - 114.9) < 0.5, "\(found["strongest"] ?? .null) \(found["levelDb"] ?? .null)")
        guard case .array(let harmonics)? = found["harmonics"] else {
            Issue.record("no harmonics: \(found)")
            return
        }
        #expect(harmonics.count == 8 && harmonics.first == found["strongest"] && harmonics.allSatisfy { number($0["hertz"]).truncatingRemainder(dividingBy: 100) == 0 })
        #expect(zip(harmonics, harmonics.dropFirst()).allSatisfy { number($0["pascals"]) >= number($1["pascals"]) })
        #expect(found["played"] == nil && listener.played.isEmpty && found["trust"]?.string?.hasPrefix("The gas's pulses") == true)
        // Half as far it is 6 dB louder.
        let near = await call("engine_sound", ["rpm": 3000, "metres": 0.5])
        #expect(abs(number(near["levelDb"]) - number(found["levelDb"]) - 6.02) < 0.05 && near["metres"] == 0.5)
        // A second engine, a six: the first is heard when none is named, and the six when it is, 150 times a second at 3000 rpm.
        _ = await call("load_preset", ["preset": "i6-3.0"])
        _ = await call("set_parameter", ["component": "engine2", "key": "ducts", "value": "tuned"])
        #expect(await call("engine_sound", ["rpm": 3000])["firingHertz"] == 100)
        let six = await call("engine_sound", ["engine": "engine2", "rpm": 3000])
        #expect(six["firingHertz"] == 150 && six["cylinders"] == 6 && six["engine"] == "engine2", "\(six)")
        // At 6000 rpm it fires 200 times a second, and its pipes ring loudest at three times that. Asked to, it is played.
        let fast = await call("engine_sound", ["engine": "engine1", "rpm": 6000, "seconds": 2])
        #expect(fast["firingHertz"] == 200 && fast["strongest"]?["hertz"] == 600 && fast["played"] == true && fast["error"] == nil, "\(fast["strongest"] ?? .null)")
        #expect(listener.played.count == 1 && listener.played.first?.firing == 200 && listener.played.first?.seconds == 2)
        // Where there is no loudspeaker the numbers are told all the same, and that it was not played.
        let deaf = await call("engine_sound", ["rpm": 3000, "seconds": 2], deaf: true)
        #expect(deaf["played"] == false && deaf["firingHertz"] == 100 && listener.played.count == 1)
        // A loudspeaker that will not start is said.
        listener.broken = true
        #expect(await call("engine_sound", ["rpm": 3000, "seconds": 2])["error"]?.string?.hasPrefix("the loudspeaker would not start: ") == true)
    }

    @Test func anEngineThatCannotBeHeardIsToldWhy() async {
        #expect(await call("engine_sound", ["rpm": 3000])["error"]?.string?.hasPrefix("there is no engine: add one with load_preset (i4-1.8, ") == true)
        _ = await call("load_preset", ["preset": "i4-1.8"])
        // As it comes it has no pipes to make its sound in.
        #expect(await call("engine_sound", ["rpm": 3000])["error"]?.string == "an engine's sound is made in its pipes: set its ducts to tuned")
        _ = await call("set_parameter", ["component": "engine1", "key": "ducts", "value": "tuned"])
        for bad in [[:], ["rpm": 299], ["rpm": 20001], ["rpm": "fast"]] as [JSONValue] {
            #expect(await call("engine_sound", bad)["error"]?.string == "rpm is the speed to listen at, from 300 to 20000", "\(bad)")
        }
        for metres in [0.05, 1001] {
            #expect(await call("engine_sound", ["rpm": 3000, "metres": .number(metres)])["error"]?.string == "metres is the ear's distance, from 0.1 to 1000")
        }
        for seconds in [0.05, 31] {
            #expect(await call("engine_sound", ["rpm": 3000, "seconds": .number(seconds)])["error"]?.string == "seconds is how long to play, from 0.1 to 30")
        }
        #expect(await call("engine_sound", ["engine": "nothing", "rpm": 3000])["error"]?.string?.hasPrefix("no component nothing; there are: ") == true)
        #expect(listener.played.isEmpty)
        // A charged engine is counted without pipes, so with them it cannot be heard either.
        _ = await call("set_parameter", ["component": "engine1", "key": "charger", "value": "supercharger"])
        #expect(await call("engine_sound", ["rpm": 3000])["error"]?.string?.hasPrefix("the bench stopped: a charger is counted on the bench without pipes") == true)
    }
}
