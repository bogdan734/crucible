import CrucibleCore
import Foundation

/// An electric circuit and a program for a processor as components: words a person or the assistant writes, kept with the
/// project for the chat's `circuit_solve` and `riscv_run` to work on.
public enum CircuitKinds {
    public static let circuit = ComponentSpec(
        kind: "circuit",
        names: [.ru: "Электрическая схема", .uk: "Електрична схема", .en: "Electric circuit"],
        parameters: [
            ParameterSpec(
                key: "netlist", domain: .words, defaultValue: .text("V1 in 0 step 5; R1 in out 1k; C1 out 0 1u"),
                names: [.ru: ["схема", "детали схемы", "список деталей"], .uk: ["схема", "деталі схеми"], .en: ["netlist", "circuit parts", "parts"]],
                doc: [
                    .ru: "Детали схемы через «;»: имя, узлы и число. R1 in out 4.7k — резистор, C и L — конденсатор и катушка; "
                        + "V1 in 0 5 — источник напряжения (5, step 5 или sine 10 50); I1 0 out 2m — источник тока; D1 a k — диод; "
                        + "M1 d g s nmos vt=1 k=200u — транзистор. Узел 0 — земля."
                ],
                group: "Схема"),
            ParameterSpec(
                key: "duration", domain: .number(dimension: .time, display: "ms", hard: 0...3600, typical: 0...1), defaultValue: .number(0.005),
                names: [.ru: ["время расчёта", "длительность"], .uk: ["час розрахунку", "тривалість"], .en: ["duration", "run time"]],
                doc: [.ru: "Сколько следить за схемой после включения; 0 — только установившийся режим."], group: "Схема"),
        ])

    public static let program = ComponentSpec(
        kind: "program",
        names: [.ru: "Программа процессора", .uk: "Програма процесора", .en: "Processor program"],
        parameters: [
            ParameterSpec(
                key: "source", domain: .words, defaultValue: .text("li t0, 100; li a0, 0; loop: add a0, a0, t0; addi t0, t0, -1; bnez t0, loop; ebreak"),
                names: [.ru: ["программа", "текст программы", "ассемблер"], .uk: ["програма", "текст програми"], .en: ["source", "program text", "assembly"]],
                doc: [.ru: "Программа на ассемблере RISC-V (RV32I), команды через «;». Метка кончается двоеточием, ebreak останавливает."],
                group: "Программа")
        ])

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(circuit)
        try registry.register(program)
    }
}
