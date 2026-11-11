import CrucibleCAD
import CrucibleCore
import Foundation

/// The tool that puts a CAD part on paper: its views, its sizes, a frame and a title block, as PDF, SVG or DXF.
extension ToolBox {
    static let cadDrawingTool = Tool(
        spec: ToolSpec(
            name: "cad_drawing",
            description: """
                Draw a CAD part as an engineering drawing on an A4 sheet: its views in first-angle projection at one standard \
                scale, hidden edges dashed, the overall width, height and depth, the diameter of each round hole with its \
                centre lines (a hole made for a thread, as a hole step with thread and no fit, is written as the thread, "M6"), \
                a frame and a title block with the scale and the date. part: a CAD part. path: absolute, ending \
                in .pdf, .svg or .dxf (a DXF opens in any CAD or cutting program), in a folder that exists; a file that exists \
                is kept unless overwrite is true. views: the sides to draw, from front, back, top, bottom, left, right and iso \
                (the isometric corner); front, top, left and iso when not given. title: the name in the title block, the name \
                of the part when not given. The model is not changed. The answer says what was drawn: the file, its format, \
                the scale, the views, the sizes written on the sheet (mm) and the bytes.
                """,
            parameters: schema(
                ["part": "id of a CAD part", "path": "absolute path of the PDF, SVG or DXF file", "title": "name for the title block"],
                required: ["part", "path"],
                extra: [
                    "views": ["type": "array", "description": "sides to draw: front, back, top, bottom, left, right, iso", "items": ["type": "string"]],
                    "overwrite": ["type": "boolean", "description": "replace the file when it exists"],
                ]))
    ) { box, arguments, _ in
        try await box.draw(arguments)
    }

    private func draw(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so nothing can be drawn") }
        let target = try component(arguments, "part")
        guard target.kind == CADPart.kind else { throw Failure("\(target.id.raw) is a \(target.kind); a drawing is made of a CAD part") }
        let file = try newFile(arguments, kinds: CADSheet.Format.allCases.map(\.rawValue), example: "block.pdf")
        guard let format = CADSheet.Format(rawValue: file.pathExtension.lowercased()) else { preconditionFailure("newFile admits only these endings") }
        let sides = try Self.sides(arguments["views"])
        let sheet: CADSheet
        do {
            let drawing = try await cad.drawing(target.id, in: store.graph, registry: store.registry, sides: sides)
            sheet = try CADSheet(drawing, title: arguments["title"]?.string ?? target.name)
        } catch let error as CADSheetError {
            throw Failure("\(error)")
        } catch {
            throw Failure(Self.describeCAD(error, of: target.id.raw))
        }
        let data: Data
        do {
            data = try sheet.data(as: format)
            try data.write(to: file, options: .atomic)
        } catch let error as CADSheetError {
            throw Failure("\(error)")
        } catch {
            throw Failure("\(file.path) could not be written: \(error.localizedDescription)")
        }
        return [
            "drawn": .string(file.path), "format": .string(format.rawValue), "scale": .string(sheet.scale.label),
            "views": .array(sheet.placements.map { .string($0.side.rawValue) }), "dimensions": .array(sheet.dimensions.map { .string($0) }),
            "bytes": .number(Double(data.count)),
        ]
    }

    /// The sides a call names, in its order; the usual ones when it names none.
    private static func sides(_ value: JSONValue?) throws -> [CADDrawing.Side] {
        guard let value else { return CADDrawing.Side.usual }
        let all = CADDrawing.Side.allCases.map(\.rawValue).joined(separator: ", ")
        guard case .array(let names) = value else { throw Failure("views must be a list of sides like [\"front\", \"top\"]") }
        guard !names.isEmpty else { throw Failure("views must name at least one side: \(all)") }
        var sides: [CADDrawing.Side] = []
        for (index, name) in names.enumerated() {
            guard let word = name.string, let side = CADDrawing.Side(rawValue: word) else {
                throw Failure("views[\(index)]: '\(name.string ?? "\(name)")' is not a side; the sides are \(all)")
            }
            guard !sides.contains(side) else { throw Failure("views[\(index)]: \(word) is listed twice") }
            sides.append(side)
        }
        return sides
    }
}
