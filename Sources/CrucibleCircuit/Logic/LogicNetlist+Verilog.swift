import Foundation

extension LogicNetlist {
    /// The circuit as a module of Verilog for a synthesis tool: a gate as a continuous assignment, a flip-flop as a register
    /// whose reset clears it at once, a memory that is only read as a table of its words, a memory that is written as an array
    /// of registers written on its clock's rising edge. The wires nothing drives are the module's inputs; `outputs` are its
    /// ports out, each a bus of wires, lowest bit first. Inside, a wire is named by its place, its own name beside it.
    ///
    /// With `outsideTables`, a memory that is only read is left outside the module, as a chip whose program lies in a memory of
    /// its own: its address goes out as `romN_address` and its word comes in as `romN_data`.
    public func verilog(module name: String, outputs: [(port: String, wires: [String])], outsideTables: Bool = false) throws(Problem) -> String {
        var outward = try outputs.map { output throws(Problem) in (port: Self.identifier(output.port), wires: try output.wires.map { wire throws(Problem) in try index(of: wire) }) }
        if outsideTables { outward += roms.enumerated().map { (port: "rom\($0.offset)_address", wires: $0.element.address) } }
        let inputs = drivers.indices.filter { drivers[$0] == nil }
        func net(_ wire: Int) -> String { drivers[wire] == nil ? Self.identifier(wires[wire]) : "w\(wire)" }
        func bus(_ bits: [Int]) -> String { "{" + bits.reversed().map(net).joined(separator: ", ") + "}" }
        let tables = outsideTables ? roms.indices.map { "    input [\(tableWidth($0) - 1):0] rom\($0)_data" } : []
        let ports = inputs.map { "    input \(net($0))" } + tables + outward.map { "    output [\($0.wires.count - 1):0] \($0.port)" }
        var lines = ["module \(Self.identifier(name)) (", ports.joined(separator: ",\n"), ");"]
        for (wire, driver) in drivers.enumerated() {
            guard let driver else { continue }
            lines.append("    wire w\(wire); // \(wires[wire])")
            switch driver.element {
            case .gate(let gate, let fed):
                let ins = fed.map(net)
                let made: String
                switch gate {
                case .not: made = "~\(ins[0])"
                case .and, .or, .xor: made = ins.joined(separator: [.and: " & ", .or: " | ", .xor: " ^ "][gate] ?? "")
                case .nand, .nor, .xnor: made = "~(" + ins.joined(separator: [.nand: " & ", .nor: " | ", .xnor: " ^ "][gate] ?? "") + ")"
                case .mux: made = "\(ins[0]) ? \(ins[2]) : \(ins[1])"
                }
                lines.append("    assign w\(wire) = \(made);")
            case .flipFlop(let d, let clock, let reset, let enable):
                let taken = enable.map { "if (\(net($0))) r\(wire) <= \(net(d));" } ?? "r\(wire) <= \(net(d));"
                if let reset {
                    lines.append("    reg r\(wire); always @(posedge \(net(clock)) or posedge \(net(reset))) if (\(net(reset))) r\(wire) <= 1'b0; else \(taken)")
                } else {
                    lines.append("    reg r\(wire); always @(posedge \(net(clock))) \(taken)")
                }
                lines.append("    assign w\(wire) = r\(wire);")
            case .constant(let level):
                lines.append("    assign w\(wire) = \([LogicLevel.low: "1'b0", .high: "1'b1"][level] ?? "1'bx");")
            case .rom(let memory, let bit):
                lines.append("    assign w\(wire) = rom\(memory)\(outsideTables ? "_data" : "")[\(bit)];")
            case .ram(let memory, let bit):
                lines.append("    assign w\(wire) = ram\(memory)[\(bus(rams[memory].address))][\(bit)];")
            }
        }
        for (memory, rom) in roms.enumerated() where !outsideTables {
            let size = tableWidth(memory)
            lines.append("    reg [\(size - 1):0] rom\(memory);")
            lines.append("    always @* case (\(bus(rom.address)))")
            for (address, word) in rom.words.enumerated() where word & (1 << size - 1) != 0 {
                lines.append("        \(rom.address.count)'d\(address): rom\(memory) = \(size)'h\(String(word & (1 << size - 1), radix: 16));")
            }
            lines.append("        default: rom\(memory) = \(size)'h0;")
            lines.append("    endcase")
        }
        for (memory, ram) in rams.enumerated() {
            lines.append("    reg [\(ram.dataIn.count - 1):0] ram\(memory) [0:\((1 << ram.address.count) - 1)];")
            lines.append("    always @(posedge \(net(ram.clock))) if (\(net(ram.write))) ram\(memory)[\(bus(ram.address))] <= \(bus(ram.dataIn));")
        }
        for output in outward { lines.append("    assign \(output.port) = \(bus(output.wires));") }
        lines.append("endmodule")
        return lines.joined(separator: "\n") + "\n"
    }

    /// How wide a memory that is only read is: as many bits as are read of it; its words' higher bits, which nothing reads, are
    /// left out.
    private func tableWidth(_ memory: Int) -> Int {
        1 + (drivers.compactMap { driver -> Int? in
            guard case .rom(memory, let bit)? = driver?.element else { return nil }
            return bit
        }.max() ?? 0)
    }

    /// A name as Verilog takes it: letters, digits and underscores, not starting with a digit.
    static func identifier(_ name: String) -> String {
        let kept = String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        return kept.first.map { $0.isNumber } ?? true ? "n_" + kept : kept
    }
}
