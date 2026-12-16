import CrucibleAssistant
import CrucibleCircuit
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import Foundation

// Lines reach a file or a pipe as they are printed, so a long run can be watched.
setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
    usage: crucible version
           crucible new <path.crucible>
           crucible eightbit-verilog <program.asm> | --core
           crucible validate --suite quick|full|perf|accuracy|shapes|walls|ahmed-fine|foam|foam-airfoil|foam-fluids|foam-heat|foam-gas|foam-wind|study|screening [--only <part of a case's name>] [--refs <folder>]
           crucible services | models <service>
       crucible assistant-eval [--provider scripted|claude|hybrid|ollama|local|custom|<service>] [--split tune|hidden] [--model <id>] [--tools native|hermes] [--only <case id>] [--trace] [--constrain] [--rounds <n>] [--keep <folder>] [--file <json>] [--opus never|whenNeeded|always] (hybrid) [--profile mini|core|all]

    """
let arguments = Array(CommandLine.arguments.dropFirst())

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

switch arguments.first {
case "version" where arguments.count == 1:
    print("crucible \(CrucibleVersion.string), project format \(ProjectPackage.formatVersion)")
case "new" where arguments.count == 2:
    let url = URL(fileURLWithPath: arguments[1])
    if FileManager.default.fileExists(atPath: url.path) { fail("\(url.path) already exists", code: 1) }
    do {
        try ProjectPackage.write(FlowKinds.starterGraph(), []).write(to: url, options: [], originalContentsURL: nil)
    } catch {
        fail("cannot write \(url.path): \(error)", code: 1)
    }
    print(url.path)
case "eightbit-verilog" where arguments.count == 2:
    // The teaching processor as Verilog for synthesis, the clock and the reset in, the output out: with the program in its table,
    // or as a core alone (--core) whose program comes in from a memory outside.
    do {
        let core = arguments[1] == "--core", source = core ? "hlt" : try String(contentsOfFile: arguments[1], encoding: .utf8)
        let processor = try EightBit(program: try EightBit.assemble(source))
        let outputs = [("out", LogicParts.bus("out.q", 8)), ("halted", ["is.y15"])]
        print(try processor.netlist.verilog(module: core ? "eightbit_core" : "eightbit", outputs: outputs, outsideTables: core), terminator: "")
    } catch {
        fail("eightbit-verilog: \(error)", code: 1)
    }
case "validate":
    guard let name = option("--suite"), let suite = ValidationSuite(rawValue: name) else { fail(usage, code: 2) }
    let references = URL(fileURLWithPath: option("--refs") ?? "Validation/refs")
    do {
        let context = ValidationContext(gpu: try GPUContext(), references: references)
        if await !runValidation(suite, only: option("--only"), context) { exit(1) }
    } catch {
        fail("validation could not start: \(error)", code: 1)
    }
case "assistant-eval":
    let provider = option("--provider") ?? "scripted"
    guard ["scripted", "claude", "hybrid", "ollama", "local", ModelServices.customID].contains(provider) || ModelServices.named(provider) != nil else { fail(usage, code: 2) }
    let profile: ToolProfile? = option("--profile").flatMap(ToolProfile.init(rawValue:))
    if option("--profile") != nil, profile == nil { fail(usage, code: 2) }
    let file = URL(fileURLWithPath: option("--file") ?? "Validation/assistant/commands.json")
    guard let style = ["native": OllamaProvider.ToolStyle.native, "hermes": .hermes][option("--tools") ?? "native"] else { fail(usage, code: 2) }
    guard let rounds = option("--rounds").map({ Int($0) }) ?? AssistantEval.rounds, rounds > 0 else { fail(usage, code: 2) }
    do {
        if try await !AssistantEval.run(file, provider: provider, split: option("--split"), model: option("--model"), style: style, only: option("--only"), trace: arguments.contains("--trace"), constrain: arguments.contains("--constrain"), rounds: rounds, keep: option("--keep").map { URL(fileURLWithPath: $0) }, policy: option("--opus").flatMap(OpusPolicy.init(rawValue:)) ?? .whenNeeded, profile: profile) { exit(1) }
    } catch {
        fail("assistant-eval: \(error)", code: 1)
    }
case "services":
    // The services a person can turn on and whether their environment, `.env` or keychain holds the key of each; never the key itself.
    for service in ModelServices.all {
        print([service.id, ModelServices.key(for: service) == nil ? "no key" : "key", service.keyName ?? "-", ModelServices.model(for: service), service.base.absoluteString].joined(separator: "\t"))
    }
    print([ModelServices.customID, ModelServices.custom() == nil ? "no key" : "key", "CRUCIBLE_OPENAI_BASE_URL", DotEnv.value("CRUCIBLE_OPENAI_MODEL") ?? "-", DotEnv.value("CRUCIBLE_OPENAI_BASE_URL") ?? "-"].joined(separator: "\t"))
    let read = DotEnv.locations().filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.path)
    FileHandle.standardError.write(Data(("env files read: " + (read.isEmpty ? "none (copy .env.example to .env)" : read.joined(separator: ", ")) + "\n").utf8))
case "models":
    // What a service offers, so that a person can name a model that exists: the free ones that take tools for a list that prices them.
    guard arguments.count > 1, let service = ModelServices.named(arguments[1]) else {
        fail("usage: crucible models <\(ModelServices.all.map(\.id).joined(separator: "|"))>", code: 2)
    }
    do {
        for id in try await ModelServices.list(of: service, key: ModelServices.key(for: service)) { print(id) }
    } catch {
        fail("models: \(error)", code: 1)
    }
default:
    fail(usage, code: 2)
}
