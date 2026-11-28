import Foundation
import Testing

@testable import CrucibleCircuit

/// A circuit of the logic simulator written out as Verilog for a synthesis tool.
@Suite struct LogicVerilogTests {
    @Test func everyElementIsWrittenAsItsVerilog() throws {
        // Two inputs through every kind of gate; a register with a reset and an enable and one with neither; a constant; a table of
        // four words of which two bits are read; a memory of four bytes written on the clock.
        var netlist = LogicNetlist()
        try netlist.gate(.not, inputs: ["a"], output: "na")
        for gate in [LogicNetlist.Gate.and, .or, .xor, .nand, .nor, .xnor] { try netlist.gate(gate, inputs: ["a", "b", "na"], output: gate.rawValue) }
        try netlist.gate(.mux, inputs: ["s", "a", "b"], output: "picked")
        try netlist.flipFlop(d: "picked", clock: "clock", q: "kept", reset: "reset", enable: "s")
        try netlist.flipFlop(d: "a", clock: "clock", q: "late")
        try netlist.constant("one", .high)
        try netlist.rom(address: ["a", "b"], data: ["t0", "t1"], words: [1, 0, 6, 3])
        try netlist.ram(address: ["a", "b"], dataIn: ["a", "one"], dataOut: ["m0", "m1"], write: "s", clock: "clock")
        let text = try netlist.verilog(module: "test.bench", outputs: [("q", ["kept", "late"]), ("m", ["m0", "m1"])])
        let lines = text.split(separator: "\n").map { String($0) }
        // A driven wire's name inside the module, by its place.
        let places = Dictionary(uniqueKeysWithValues: netlist.wires.enumerated().map { ($1, $0) })
        func w(_ name: String) -> String { "w\(places[name] ?? -1)" }
        #expect(lines.first == "module test_bench (" && lines.last == "endmodule" && text.hasSuffix("endmodule\n"))
        #expect(lines.contains("    input a,") && lines.contains("    input b,") && lines.contains("    input s,") && lines.contains("    input clock,") && lines.contains("    input reset,"))
        #expect(lines.contains("    output [1:0] q,") && lines.contains("    output [1:0] m") && lines.contains(");"))
        #expect(lines.contains("    wire \(w("na")); // na") && lines.contains("    assign \(w("na")) = ~a;"))
        #expect(lines.contains("    assign \(w("and")) = a & b & \(w("na"));") && lines.contains("    assign \(w("or")) = a | b | \(w("na"));"))
        #expect(lines.contains("    assign \(w("xor")) = a ^ b ^ \(w("na"));") && lines.contains("    assign \(w("nand")) = ~(a & b & \(w("na")));"))
        #expect(lines.contains("    assign \(w("nor")) = ~(a | b | \(w("na")));") && lines.contains("    assign \(w("xnor")) = ~(a ^ b ^ \(w("na")));"))
        // A mux's first input picks: low takes the second, high the third.
        #expect(lines.contains("    assign \(w("picked")) = s ? b : a;"))
        let (kept, late) = (places["kept"] ?? -1, places["late"] ?? -1)
        #expect(lines.contains("    reg r\(kept); always @(posedge clock or posedge reset) if (reset) r\(kept) <= 1'b0; else if (s) r\(kept) <= \(w("picked"));"))
        #expect(lines.contains("    reg r\(late); always @(posedge clock) r\(late) <= a;") && lines.contains("    assign w\(late) = r\(late);"))
        #expect(lines.contains("    assign \(w("one")) = 1'b1;"))
        // The table: the address with its highest bit first, the words that are not nought, the third word's high bit left out.
        #expect(lines.contains("    assign \(w("t1")) = rom0[1];") && lines.contains("    reg [1:0] rom0;") && lines.contains("    always @* case ({b, a})"))
        #expect(lines.contains("        2'd0: rom0 = 2'h1;") && lines.contains("        2'd2: rom0 = 2'h2;") && lines.contains("        2'd3: rom0 = 2'h3;") && !lines.contains { $0.hasPrefix("        2'd1:") })
        #expect(lines.contains("        default: rom0 = 2'h0;") && lines.contains("    endcase"))
        #expect(lines.contains("    reg [1:0] ram0 [0:3];") && lines.contains("    always @(posedge clock) if (s) ram0[{b, a}] <= {\(w("one")), a};"))
        #expect(lines.contains("    assign \(w("m1")) = ram0[{b, a}][1];"))
        #expect(lines.contains("    assign q = {w\(late), w\(kept)};") && lines.contains("    assign m = {\(w("m1")), \(w("m0"))};"))
        #expect(["a", "b", "s", "clock", "reset"].allSatisfy { name in !lines.contains { $0.hasSuffix("// \(name)") } })
        #expect(throws: LogicNetlist.Problem("there is no wire nowhere")) { try netlist.verilog(module: "x", outputs: [("q", ["nowhere"])]) }
        // The table left outside: its address goes out, its word comes in, and nothing of its words is inside.
        let outside = try netlist.verilog(module: "test", outputs: [("q", ["kept", "late"])], outsideTables: true).split(separator: "\n").map { String($0) }
        #expect(outside.contains("    input [1:0] rom0_data,") && outside.contains("    output [1:0] rom0_address") && outside.contains("    assign rom0_address = {b, a};"))
        #expect(outside.contains("    assign \(w("t1")) = rom0_data[1];") && !outside.contains { $0.contains("case (") || $0.contains("reg [1:0] rom0;") })
    }

    @Test func namesAreMadeFitForVerilog() {
        #expect(LogicNetlist.identifier("acc.q3") == "acc_q3" && LogicNetlist.identifier("3way") == "n_3way" && LogicNetlist.identifier("") == "n_")
        #expect(LogicNetlist.identifier("clock") == "clock" && LogicNetlist.identifier("ход") == "___")
    }

    @Test func theTeachingProcessorIsWrittenWhole() throws {
        // Every one of its wires but the clock and the reset is driven, and so has its wire line; its program is its table.
        let processor = try EightBit(program: try EightBit.assemble("ldi 42\nout\nhlt"))
        let text = try processor.netlist.verilog(module: "eightbit", outputs: [("out", LogicParts.bus("out.q", 8))])
        let lines = text.split(separator: "\n")
        #expect(lines.filter { $0.hasPrefix("    wire w") }.count == processor.netlist.wires.count - 2)
        #expect(lines.filter { $0.hasPrefix("    input ") }.count == 2 && lines.contains("        8'd0: rom0 = 12'h22a;") && lines.contains("        8'd2: rom0 = 12'hf00;"))
        #expect(lines.contains("    reg [7:0] ram0 [0:255];"))
    }
}
