import CrucibleAssistant
import CrucibleCAD
import CrucibleCore
import CrucibleEngine
import CrucibleFlow
import CrucibleGeometry
import CrucibleRocket
import Foundation

/// The S3 gate: commands to the chat in three languages, each judged only by the project it leaves behind.
@MainActor
enum AssistantEval {
    /// Tool rounds per case unless `--rounds` says otherwise: the numbers on record were measured at eight, and a model
    /// that needs more is a finding.
    static let rounds = 8

    struct Case: Decodable {
        let id: String
        let lang: String
        let split: String
        let start: String
        let say: [String]
        let solution: [[Call]]
        let expect: [JSONValue]
        /// The case is about CAD parts: the chat gets the CAD tools and FreeCAD builds what it draws. The sets on record
        /// were measured without them and stay as they were.
        let cad: Bool?
        /// Files, from the repository's root, that go with the first message: drawings for the model to look at.
        let images: [String]?
    }

    struct Call: Decodable {
        let name: String
        let arguments: JSONValue
    }

    private struct Cases: Decodable { let cases: [Case] }

    /// Prints a line per case and the share passed per split. The scripted provider plays each case's solution, so
    /// there every case must pass; a model passes the gate with 90 % of the hidden cases or more. Ollama and Local's
    /// node run the cases on a local model, free of charge; the node always gets the tools as Hermes text.
    static func run(
        _ file: URL, provider name: String, split: String?, model: String?, style: OllamaProvider.ToolStyle, only: String?, trace: Bool,
        constrain: Bool, rounds: Int, keep: URL?, policy: OpusPolicy = .whenNeeded, profile: ToolProfile? = nil
    ) async throws -> Bool {
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: file)).cases.filter { (split == nil || $0.split == split) && (only == nil || $0.id == only) }
        var tally: [String: (passed: Int, total: Int)] = [:]
        let meter = SpendMeter()
        // The chat in the window measures what it builds; so does the one under test. Without a GPU it cannot.
        let probe = try? SceneProbe()
        let cad = CADPartBuilder()
        if cases.contains(where: { $0.cad == true }), !CADEngine.isAvailable() { throw EvalError.noCAD }
        let tools = profile ?? Self.suitedProfile(for: name)
        // A case whose reference solution calls a tool this profile does not offer cannot be done: it is skipped, not failed.
        let offered = Set(ToolBox(store: ProjectStore(registry: FlowKinds.registry), presets: ShapePresets.all, library: nil, runner: nil, cad: cad, profile: tools).specs.map(\.name))
        var skipped = 0
        for item in cases {
            if let missing = item.solution.flatMap({ $0 }).map(\.name).first(where: { !offered.contains($0) }) {
                print("\(item.id) \(item.split) skipped: needs \(missing), which the \(tools.rawValue) tools do not offer")
                skipped += 1
                continue
            }
            let provider: any LLMProvider
            switch name {
            case "scripted": provider = scripted(item)
            case "ollama":
                let host = DotEnv.value("OLLAMA_HOST").flatMap { URL(string: $0) } ?? OllamaProvider.defaultAddress
                provider = OllamaProvider(model: model ?? DotEnv.value("OLLAMA_MODEL") ?? OllamaProvider.defaultModel, style: style, address: host)
            case "local": provider = LocalProvider(userID: "crucible-eval", constrainCalls: constrain)
            case "hybrid": provider = try hybrid(meter: meter, policy: policy)
            case "custom":
                guard let own = ModelServices.custom(model: model) else { throw EvalError.noCustom }
                provider = own
            case "claude": provider = try claude(model, meter: meter)
            default:
                guard let service = ModelServices.named(name), let found = ModelServices.provider(for: service, model: model) else { throw EvalError.noServiceKey(name) }
                provider = found
            }
            let started = Date()
            let result = try await outcome(of: item, provider: provider, trace: trace, rounds: rounds, probe: probe, cad: cad, keep: keep, profile: tools)
            let seconds = Date().timeIntervalSince(started)
            print(
                "\(item.id) \(item.split) " + (result.problems.isEmpty ? "ok" : "FAIL: " + result.problems.joined(separator: "; "))
                    + String(format: " (%.0f s, %d calls, %d errors)", seconds, result.calls, result.errors))
            let (passed, total) = tally[item.split] ?? (0, 0)
            tally[item.split] = (passed + (result.problems.isEmpty ? 1 : 0), total + 1)
        }
        if skipped > 0 { print("\(skipped) cases skipped: the \(tools.rawValue) tools do not offer what they need") }
        for (split, count) in tally.sorted(by: { $0.key < $1.key }) {
            print(String(format: "%@: %d of %d (%.0f %%)", split, count.passed, count.total, 100 * Double(count.passed) / Double(count.total)))
        }
        await cad.stop()
        if name == "claude" { print(meter.report(model: model ?? ClaudeProvider.defaultModel)) }
        if name == "hybrid" {
            for model in [ClaudeProvider.defaultModel, "claude-opus-5-5"] { print(meter.report(model: model)) }
            print(String(format: "about $%.3f by list price, both together", meter.dollars()))
        }
        if name == "scripted" { return tally.values.allSatisfy { $0.passed == $0.total } }
        guard let hidden = tally["hidden"] else { return true }
        return Double(hidden.passed) >= 0.9 * Double(hidden.total)
    }

    /// Plays the case's solution: per message its calls, then a word.
    private static func scripted(_ item: Case) -> ScriptedProvider {
        ScriptedProvider(
            turns: item.solution.flatMap { calls in
                [calls.enumerated().map { .call(ToolCall(id: "call\($0.offset)", name: $0.element.name, arguments: $0.element.arguments)) }, [.text("Готово.")]]
            }, seesImages: item.images != nil)
    }

    /// Haiku and Opus on the account's key, each counted by model, as the window's Auto mode builds them (without Local's node).
    private static func hybrid(meter: SpendMeter, policy: OpusPolicy) throws -> RoutedProvider {
        guard let key = ModelServices.anthropicKey() else { throw EvalError.noKey }
        let (cheapModel, strongModel) = (ClaudeProvider.defaultModel, "claude-opus-5-5")
        let cheap = ClaudeProvider(model: cheapModel, key: key, onUsage: { meter.add($0, model: cheapModel) })
        let strong = ClaudeProvider(model: strongModel, key: key, onUsage: { meter.add($0, model: strongModel) })
        return RoutedProvider(
            tiers: [Tier(name: "haiku", provider: cheap, rank: 1), Tier(name: "opus", provider: strong, rank: 2)], policy: policy, sheetWriter: strong,
            classify: RequestKind.classifier(by: cheap))
    }

    private static func claude(_ model: String?, meter: SpendMeter) throws -> ClaudeProvider {
        guard let key = ModelServices.anthropicKey() else { throw EvalError.noKey }
        let chosen = model ?? ClaudeProvider.defaultModel
        return ClaudeProvider(model: chosen, key: key, onUsage: { meter.add($0, model: chosen) })
    }

    enum EvalError: Error, CustomStringConvertible {
        case noKey
        case noCAD
        case noCustom
        case noServiceKey(String)
        case unknownStart(String)
        var description: String {
            switch self {
            case .noCustom: "your own API needs CRUCIBLE_OPENAI_BASE_URL and CRUCIBLE_OPENAI_MODEL in the environment or .env"
            case .noServiceKey(let name): "\(name): no such service, or its key is missing: set \(ModelServices.named(name)?.keyName ?? "its key") in the environment or .env (see .env.example)"
            case .noKey: "no Claude API key: save one in the app's settings or set ANTHROPIC_API_KEY in the environment or .env"
            case .noCAD: "the cases need FreeCAD at \(CADEngine.defaultApp.path); scripts/fetch-freecad puts it there"
            case .unknownStart(let name): "no start project \(name)"
            }
        }
    }

    /// What a case came to: what is wrong with the project after the case's messages (empty when it passed), and how much
    /// friction it took, since a case that passes after four rejected calls is a finding too.
    private struct Outcome {
        let problems: [String]
        let calls: Int
        let errors: Int
    }

    /// The tools a provider is offered unless the run says otherwise: the core where the window is small.
    private static func suitedProfile(for provider: String) -> ToolProfile {
        switch provider {
        case "scripted", "claude", "hybrid", "custom": ModelServices.profile(for: nil)
        case "ollama", "local": DotEnv.value("CRUCIBLE_TOOLS").flatMap(ToolProfile.init(rawValue:)) ?? .core
        default: ModelServices.profile(for: ModelServices.named(provider))
        }
    }

    private static func outcome(
        of item: Case, provider: any LLMProvider, trace: Bool, rounds: Int, probe: SceneProbe?, cad: CADPartBuilder, keep: URL?, profile: ToolProfile
    ) async throws -> Outcome {
        let (graph, runs) = try project(item.start)
        let store = ProjectStore(registry: FlowKinds.registry, graph: graph, runs: runs)
        let runner: ToolBox.Runner = { target, fidelity in
            let result = RunResult(
                kind: "wind_tunnel", fidelity: fidelity, metrics: ["cd": Measured(0.35, "1", uncertainty: 0.01)], series: [:])
            let record = RunRecord(label: "Прогон \(store.runs.count + 1)", target: target, result: result, model: store.graph)
            store.record(record)
            return record
        }
        let session = AssistantSession(
            provider: provider,
            tools: ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: runner, scene: probe, cad: item.cad == true ? cad : nil, profile: profile),
            maxRounds: rounds)
        var found: [String] = []
        for (index, text) in item.say.enumerated() {
            do {
                let pictures = try index == 0 ? (item.images ?? []).flatMap { try DrawingPicture.images(from: URL(fileURLWithPath: $0)) } : []
                try await session.send(text, images: pictures)
            } catch {
                found = ["\(error)"]
                break
            }
        }
        if found.isEmpty {
            let caliper = try item.expect.contains(where: Caliper.measures) ? Caliper(probe: probe, cad: cad, store: store, start: graph) : nil
            for expectation in item.expect {
                let measured = try await caliper?.problems(of: expectation)
                found += measured ?? check(expectation, store: store, start: graph, startRuns: runs.count, conversation: session.conversation)
            }
        }
        let rejected = session.conversation.messages.filter { $0.role == .tool && $0.text.hasPrefix("{\"error\"") }
        if trace, !found.isEmpty {
            print(transcript(session.conversation))
        } else if trace {
            // A passed case still shows what the tools turned down, since that is where the friction is.
            rejected.forEach { print("    rejected: \($0.text.prefix(240))") }
        }
        if let keep {
            // The project the case left, to open in the app and look at.
            try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
            let package = keep.appendingPathComponent("\(item.id).crucible")
            try? FileManager.default.removeItem(at: package)
            try ProjectPackage.write(store.graph, []).write(to: package, options: [], originalContentsURL: nil)
        }
        let messages = session.conversation.messages
        return Outcome(
            problems: found, calls: messages.reduce(0) { $0 + $1.calls.count },
            errors: rejected.count)
    }

    /// The conversation of a failed case, one line per message, for `--trace`.
    private static func transcript(_ conversation: Conversation) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func compact(_ value: JSONValue) -> String { (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "?" }
        return conversation.messages.map { message in
            switch message.role {
            case .user: "    user: \(message.text)"
            case .system: "    note: (project tree)"
            case .tool: "    result: \(message.text.prefix(300))"
            case .assistant:
                (["    model: \(message.text.prefix(400))"] + message.calls.map { "    call \($0.name) \(compact($0.arguments).prefix(300))" })
                    .joined(separator: "\n")
            }
        }.joined(separator: "\n")
    }

    private static func check(
        _ expectation: JSONValue, store: ProjectStore, start: ModelGraph, startRuns: Int, conversation: Conversation
    ) -> [String] {
        let graph = store.graph
        func value(_ id: ComponentID, _ key: String) -> ParamValue? { graph.value(of: id, key: ParamKey(key), registry: store.registry) }
        func matches(_ value: ParamValue?, _ wanted: JSONValue) -> Bool {
            switch (value, wanted) {
            case let (.number(v)?, .number(w)): abs(v - w) <= 1e-3 * abs(w) + 1e-6
            case let (.integer(v)?, .number(w)): Double(v) == w
            case let (.choice(v)?, .string(w)): v == w
            case let (.text(v)?, .string(w)): v == w
            case let (.flag(v)?, .bool(w)): v == w
            default: false
            }
        }
        if case .array(let args)? = expectation["value"], args.count == 3, let id = args[0].string, let key = args[1].string {
            let found = value(ComponentID(id), key)
            return matches(found, args[2]) ? [] : ["\(id).\(key) is \(found.map { "\($0)" } ?? "missing"), wanted \(args[2])"]
        }
        if let added = expectation["added"] {
            let fresh = graph.components.values.filter { start.components[$0.id] == nil }
            let found = fresh.filter { component in
                guard component.kind == added["kind"]?.string else { return false }
                if let parent = added["parent"]?.string, component.parent?.raw != parent { return false }
                if let kind = added["parentKind"]?.string, component.parent.flatMap({ graph.components[$0]?.kind }) != kind { return false }
                guard case .object(let values)? = added["values"] else { return true }
                return values.allSatisfy { matches(value(component.id, $0.key), $0.value) }
            }
            let wanted = added["count"]?.number.map { Int($0) }
            let ok = wanted.map { found.count == $0 } ?? !found.isEmpty
            return ok ? [] : ["\(found.count) new \(added["kind"]?.string ?? "?") as wanted, not \(wanted ?? 1)"]
        }
        if case .array(let args)? = expectation["formula"], args.count == 3, let id = args[0].string, let key = args[1].string,
            case .array(let parts) = args[2]
        {
            let text = graph.components[ComponentID(id)]?.formulas[ParamKey(key)]?.text.lowercased().replacingOccurrences(of: " ", with: "")
            let ok = text.map { text in parts.allSatisfy { text.contains($0.string?.lowercased() ?? "\u{0}") } } ?? false
            return ok ? [] : ["formula of \(id).\(key) is \(text ?? "missing")"]
        }
        if case .array(let args)? = expectation["custom"], args.count == 2, let id = args[0].string, let wanted = args[1].number {
            let own = graph.components[ComponentID(id)]?.custom ?? []
            return own.contains { abs($0.value - wanted) <= 1e-3 * abs(wanted) + 1e-9 } ? [] : ["\(id) has no own parameter of \(wanted)"]
        }
        if case .array(let args)? = expectation["parent"], args.count == 2, let id = args[0].string {
            let parent = graph.components[ComponentID(id)]?.parent?.raw
            return parent == args[1].string ? [] : ["\(id) is under \(parent ?? "the top")"]
        }
        if case .array(let args)? = expectation["points"], args.count == 3, let id = args[0].string, let key = args[1].string,
            let count = args[2].number
        {
            guard case .points(let points)? = value(ComponentID(id), key) else { return ["\(id).\(key) has no sketch"] }
            return points.count == Int(count) ? [] : ["\(id).\(key) has \(points.count) points"]
        }
        if let wanted = expectation["runs"]?.number {
            let made = store.runs.count - startRuns
            if made != Int(wanted) { return ["\(made) runs made"] }
            if let fidelity = expectation["fidelity"]?.string, store.runs.last?.result.fidelity.rawValue != fidelity {
                return ["the run was at \(store.runs.last?.result.fidelity.rawValue ?? "?")"]
            }
            return []
        }
        if let tool = expectation["called"]?.string {
            return conversation.messages.contains { $0.calls.contains { $0.name == tool } } ? [] : ["\(tool) was not called"]
        }
        if let wanted = expectation["pictures"]?.number {
            let sent = conversation.messages.reduce(0) { $0 + $1.images.count }
            return sent == Int(wanted) ? [] : ["\(sent) pictures went to the model, \(Int(wanted)) were to"]
        }
        if case .object(let wanted)? = expectation["stress"] { return stressProblems(wanted, conversation: conversation) }
        if case .object(let wanted)? = expectation["drawing"] { return drawingProblems(wanted, conversation: conversation) }
        if case .object(let wanted)? = expectation["flat"] { return flatProblems(wanted, conversation: conversation) }
        if case .object(let wanted)? = expectation["print"] { return printProblems(wanted, conversation: conversation) }
        if expectation["unchanged"] == true {
            return graph == start ? [] : ["the project changed"]
        }
        return ["unknown expectation \(expectation)"]
    }

    /// The last `cad_stress` answer against what the case wants of it, so that a wrong face, force or material shows in the
    /// numbers: `{"stress": {"verdict": "holds", "safetyFactor": [lo, hi], "awayMPa": [lo, hi], "movementMm": [lo, hi],
    /// "massKg": [lo, hi]}}`. The verdict is a word the answer's verdict starts with; the safety factor and the stress are the
    /// ones away from supports, which do not depend on the mesh. What is not given is not judged.
    private static func stressProblems(_ wanted: [String: JSONValue], conversation: Conversation) -> [String] {
        let answers = conversation.messages.filter { $0.role == .tool }
            .compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.text.utf8)) }
            .filter { $0["verdict"] != nil && $0["safetyFactor"] != nil }
        guard let answer = answers.last else { return ["cad_stress gave no answer"] }
        var wrong: [String] = []
        func judge(_ key: String, _ found: Double?, _ unit: String) {
            guard case .array(let range)? = wanted[key], range.count == 2, let low = range[0].number, let high = range[1].number else { return }
            if let found, (low...high).contains(found) { return }
            wrong.append("\(key) is \(found.map { String(format: "%.3g", $0) } ?? "missing")\(unit), wanted \(low) to \(high)")
        }
        judge("safetyFactor", answer["safetyFactorAwayFromSupports"]?.number, "")
        judge("awayMPa", answer["stressAwayFromSupports"]?["MPa"]?.number, " MPa")
        judge("movementMm", answer["movement"]?["largestMm"]?.number, " mm")
        judge("massKg", answer["massKg"]?.number, " kg")
        if let word = wanted["verdict"]?.string, answer["verdict"]?.string?.hasPrefix(word) != true {
            wrong.append("the verdict is \"\(answer["verdict"]?.string?.prefix(48) ?? "")…\", wanted it to start with \(word)")
        }
        return wrong
    }

    /// The last `cad_drawing` answer against what the case wants of it, and the file it names: `{"drawing": {"format": "pdf",
    /// "paper": "A4", "scale": "1:1", "views": ["front", "top"], "dimensions": ["80", "5", "40"]}}`. The sizes are the texts written on
    /// the sheet, in the order the tool gives them; a section is `{"view": "front", "at": 0}`, the place in mm that the answer
    /// reports; an exploded view is `{"axis": "z", "factor": 1.5}`; the parts of an assembly are the lines the tool gives, `["1 Block ×1 steel 60.3 g"]`. What is not given is not judged.
    private static func drawingProblems(_ wanted: [String: JSONValue], conversation: Conversation) -> [String] {
        let answers = conversation.messages.filter { $0.role == .tool }
            .compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.text.utf8)) }
            .filter { $0["drawn"] != nil && $0["dimensions"] != nil }
        guard let answer = answers.last else { return ["cad_drawing gave no answer"] }
        var wrong: [String] = []
        if let path = answer["drawn"]?.string, !FileManager.default.fileExists(atPath: path) { wrong.append("\(path) is not there") }
        func shown(_ value: JSONValue?) -> String {
            value.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "missing"
        }
        for key in ["format", "paper", "scale", "views", "section", "exploded", "dimensions", "parts"] {
            guard let want = wanted[key], answer[key] != want else { continue }
            wrong.append("\(key) is \(shown(answer[key])), wanted \(shown(want))")
        }
        return wrong
    }

    /// The last `cad_flat` answer against what the case wants of it, and the file it names: `{"flat": {"size": [80, 86.09],
    /// "tol": 0.01, "bends": 1, "holes": 0, "k": 0.44, "format": "dxf"}}`. The size is the blank's width and height in mm, judged
    /// as a set since a request seldom says which way the part lies, off by at most `tol` of itself (0.01 when not given). What is
    /// not given is not judged.
    private static func flatProblems(_ wanted: [String: JSONValue], conversation: Conversation) -> [String] {
        let answers = conversation.messages.filter { $0.role == .tool }
            .compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.text.utf8)) }
            .filter { $0["bends"] != nil && $0["size"] != nil }
        guard let answer = answers.last else { return ["cad_flat gave no answer"] }
        var wrong: [String] = []
        if let path = answer["drawn"]?.string, !FileManager.default.fileExists(atPath: path) { wrong.append("\(path) is not there") }
        func millimetres(_ sizes: [Double]) -> String { sizes.map { String(format: "%.2f", $0) }.joined(separator: " × ") }
        if case .array(let asked)? = wanted["size"], case .array(let given)? = answer["size"] {
            let want = asked.compactMap(\.number).sorted(), have = given.compactMap(\.number).sorted()
            let tolerance = wanted["tol"]?.number ?? 0.01
            if want.count != have.count || zip(want, have).contains(where: { abs($0 - $1) > tolerance * $0 + 1e-3 }) {
                wrong.append("the blank is \(millimetres(have)) mm, wanted \(millimetres(want)) mm (any order)")
            }
        }
        for key in ["bends", "holes"] {
            let found = key == "bends" ? answer["bends"].flatMap { if case .array(let list) = $0 { Double(list.count) } else { nil } } : answer[key]?.number
            if let want = wanted[key]?.number, found != want { wrong.append("\(key): \(found.map { String(Int($0)) } ?? "missing"), wanted \(Int(want))") }
        }
        if let want = wanted["k"]?.number, answer["k"]?.number != want { wrong.append("k is \(answer["k"]?.number.map { String($0) } ?? "missing"), wanted \(want)") }
        if let want = wanted["format"]?.string, answer["format"]?.string != want { wrong.append("format is \(answer["format"]?.string ?? "missing"), wanted \(want)") }
        return wrong
    }

    /// The last `cad_print` answer against what the case wants of it: `{"print": {"thinnestMm": [0.75, 0.85], "thin": true,
    /// "overhang": false, "bestUp": "+z"}}`. `thin` is whether any face stands on a wall under the limit, `overhang` whether
    /// anything leans out over nothing in the way up the check was asked for, `bestUp` the way up the answer names best. What
    /// is not given is not judged.
    private static func printProblems(_ wanted: [String: JSONValue], conversation: Conversation) -> [String] {
        let answers = conversation.messages.filter { $0.role == .tool }
            .compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.text.utf8)) }
            .filter { $0["thinnestWall"] != nil && $0["ways"] != nil }
        guard let answer = answers.last else { return ["cad_print gave no answer"] }
        var wrong: [String] = []
        if case .array(let range)? = wanted["thinnestMm"], range.count == 2, let low = range[0].number, let high = range[1].number {
            let found = answer["thinnestWall"]?["mm"]?.number
            if !(found.map { (low...high).contains($0) } ?? false) {
                wrong.append("the thinnest wall is \(found.map { String(format: "%.3g", $0) } ?? "missing") mm, wanted \(low) to \(high) mm")
            }
        }
        for (key, member) in [("thin", "thinWalls"), ("overhang", "overhang")] {
            guard case .bool(let want)? = wanted[key] else { continue }
            let found = (answer[member]?["areaMm2"]?.number ?? 0) > 0
            if found != want { wrong.append("\(key) is \(found), wanted \(want)") }
        }
        if let want = wanted["bestUp"]?.string, answer["bestUp"]?.string != want {
            wrong.append("the best way up is \(answer["bestUp"]?.string ?? "missing"), wanted \(want)")
        }
        return wrong
    }

    /// The named start projects; ids are fixed, so cases can name them.
    static func project(_ name: String) throws -> (ModelGraph, [RunRecord]) {
        let registry = FlowKinds.registry
        var graph = try ModelGraph().applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), registry: registry).graph
        func add(_ component: Component) throws { graph = try graph.applying(.add(component), registry: registry).graph }
        let block = Component(id: "block", kind: "box", name: "Брусок", parent: "tunnel", values: ["z": .number(0.75)])
        switch name {
        case "tunnel":
            return (graph, [])
        case "box":
            try add(block)
            return (graph, [])
        case "wing":
            try add(Component(id: "wing", kind: "naca_wing", name: "Крыло", parent: "tunnel", values: ["z": .number(1)]))
            return (graph, [])
        case "car":
            guard let sedan = ShapePresets.all.first(where: { $0.id == "sedan" }) else { throw EvalError.unknownStart(name) }
            graph = try graph.applying(sedan.make("tunnel", graph).command, registry: registry).graph
            return (graph, [])
        case "engine":
            guard let engine = EnginePresets.all.first(where: { $0.id == "i4-1.8" }) else { throw EvalError.unknownStart(name) }
            try add(engine.component(id: "engine1", parent: nil))
            return (graph, [])
        case "rocket":
            guard let rocket = RocketPresets.all.first(where: { $0.id == "model-c6" }) else { throw EvalError.unknownStart(name) }
            try add(rocket.component(id: "rocket1", parent: nil))
            return (graph, [])
        case "sketch":
            try add(Component(id: "plate", kind: "extrude", name: "Пластина", parent: "tunnel", values: ["z": .number(0.75)]))
            return (graph, [])
        case "runs":
            try add(block)
            func run(_ number: Int, _ cd: Double) -> RunRecord {
                let result = RunResult(kind: "wind_tunnel", fidelity: .look, metrics: ["cd": Measured(cd, "1", uncertainty: 0.01)], series: [:])
                return RunRecord(label: "Прогон \(number)", target: "tunnel", result: result, model: graph)
            }
            let first = run(1, 0.40)
            graph = try graph.applying(.set("block", "sizeX", .number(1.2)), registry: registry).graph
            return (graph, [first, run(2, 0.36)])
        default:
            throw EvalError.unknownStart(name)
        }
    }
}
