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
           crucible assistant-eval [--provider scripted|claude|hybrid|ollama|local] [--split tune|hidden] [--model <id>] [--tools native|hermes] [--only <case id>] [--trace] [--constrain] [--rounds <n>] [--keep <folder>] [--file <json>] [--opus never|whenNeeded|always] (hybrid)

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
    guard ["scripted", "claude", "hybrid", "ollama", "local"].contains(provider) else { fail(usage, code: 2) }
    let file = URL(fileURLWithPath: option("--file") ?? "Validation/assistant/commands.json")
    guard let style = ["native": OllamaProvider.ToolStyle.native, "hermes": .hermes][option("--tools") ?? "native"] else { fail(usage, code: 2) }
    guard let rounds = option("--rounds").map({ Int($0) }) ?? AssistantEval.rounds, rounds > 0 else { fail(usage, code: 2) }
    do {
        if try await !AssistantEval.run(file, provider: provider, split: option("--split"), model: option("--model"), style: style, only: option("--only"), trace: arguments.contains("--trace"), constrain: arguments.contains("--constrain"), rounds: rounds, keep: option("--keep").map { URL(fileURLWithPath: $0) }, policy: option("--opus").flatMap(OpusPolicy.init(rawValue:)) ?? .whenNeeded) { exit(1) }
    } catch {
        fail("assistant-eval: \(error)", code: 1)
    }
default:
    fail(usage, code: 2)
}
