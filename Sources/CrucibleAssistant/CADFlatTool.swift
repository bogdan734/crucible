import CrucibleCAD
import CrucibleCore
import Foundation
import simd

/// The tool that lays a sheet-metal CAD part flat: the blank to cut, its holes and the line of each bend, and as a sheet in a file.
extension ToolBox {
    static let cadFlatTool = Tool(
        spec: ToolSpec(
            name: "cad_flat",
            description: """
                Lay a sheet-metal CAD part flat: the blank to cut from the sheet, its holes and the line of each bend. The part \
                must be a flat plate of one thickness and the flange steps bent from its edges, each from the one before, all \
                rising along one axis (the last step of the part is a flange). A bend of angle degrees and inside radius r in a \
                sheet of thickness t takes angle × (r + k × t) of the flat sheet; k is where the neutral line lies, 0.44 unless \
                the user gives the k of their press (0 to 1). part: a CAD part. path: optional; absolute, ending in .pdf, \
                .svg or .dxf, in a folder that exists, and then the blank is put on an A4 sheet with its sizes and each bend \
                labelled up or down, angle and radius (a DXF has the cut lines and the bend lines on different layers, VISIBLE \
                and BEND); a file that exists is kept unless overwrite is true. title: the name in the title block, the name of \
                the part and "flat pattern" when not given. The model is not changed. The answer gives the blank's size across \
                and up (mm), the thickness, k, the number of holes and each bend (direction up when the wall rises toward the \
                viewer, angle, radius, length); with a path it also says the file, its format, the scale, the sizes written on \
                the sheet and the bytes.
                """,
            parameters: schema(
                ["part": "id of a CAD part made of a flat plate and flange steps", "path": "absolute path of the PDF, SVG or DXF file", "title": "name for the title block"],
                required: ["part"],
                extra: [
                    "k": ["type": "number", "description": "where the neutral line of a bend lies, 0 to 1 of the thickness from the inside; 0.44 when not given"],
                    "overwrite": ["type": "boolean", "description": "replace the file when it exists"],
                ]))
    ) { box, arguments, _ in
        try await box.layFlat(arguments)
    }

    private func layFlat(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so nothing can be laid flat") }
        let target = try component(arguments, "part")
        guard target.kind == CADPart.kind else { throw Failure("\(target.id.raw) is a \(target.kind); a flat pattern is made of a CAD part") }
        var k = CADFlatPattern.defaultK
        if let given = arguments["k"] {
            guard let number = given.number else { throw Failure("k must be a number from 0 to 1") }
            k = number
        }
        // The file is judged before the engine works.
        let file = arguments["path"] == nil ? nil : try newFile(arguments, kinds: CADSheet.Format.allCases.map(\.rawValue), example: "bracket.dxf")
        let pattern: CADFlatPattern
        do {
            pattern = try await cad.flatPattern(target.id, in: store.graph, registry: store.registry, k: k)
        } catch {
            throw Failure(Self.describeCAD(error, of: target.id.raw))
        }
        var answer: [String: JSONValue] = [
            "size": [.number(pattern.size.x), .number(pattern.size.y)], "thickness": .number(pattern.thickness), "k": .number(k),
            "holes": .number(Double(pattern.holes.count)),
            "bends": .array(pattern.bends.map { bend in
                [
                    "direction": .string(bend.raised ? "up" : "down"), "angle": .number(bend.angle), "radius": .number(bend.radius),
                    "length": .number((simd_length(bend.to - bend.from) * 1e6).rounded() / 1e6),
                ]
            }),
        ]
        guard let file else { return .object(answer) }
        guard let format = CADSheet.Format(rawValue: file.pathExtension.lowercased()) else { preconditionFailure("newFile admits only these endings") }
        do {
            let sheet = try CADSheet(pattern, title: arguments["title"]?.string ?? "\(target.name), flat pattern")
            let data = try sheet.data(as: format)
            try data.write(to: file, options: .atomic)
            answer["drawn"] = .string(file.path)
            answer["format"] = .string(format.rawValue)
            answer["scale"] = .string(sheet.scale.label)
            answer["dimensions"] = .array(sheet.dimensions.map { .string($0) })
            answer["bytes"] = .number(Double(data.count))
        } catch let error as CADSheetError {
            throw Failure("\(error)")
        } catch {
            throw Failure("\(file.path) could not be written: \(error.localizedDescription)")
        }
        return .object(answer)
    }
}
