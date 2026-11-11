import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that puts a CAD part, or an assembly of them, on paper: its views, its sizes, a frame and a title block, as PDF, SVG or DXF.
extension ToolBox {
    static let cadDrawingTool = Tool(
        spec: ToolSpec(
            name: "cad_drawing",
            description: """
                Draw a CAD part as an engineering drawing on an A4 sheet: its views in first-angle projection at one standard \
                scale, hidden edges dashed, the overall width, height and depth (a round outline, the top of a disc or a cup, is sized by its \
                diameter in place of the width and depth it gives), the diameter of each round hole with its \
                centre lines (a hole made for a thread, as a hole step with thread and no fit, is written as the thread, "M6"; a \
                hole, counterbore or pocket that stops short has its depth after it, "Ø9.5 ↧4.5"), \
                where the holes stand (ordinates from the corner of the view; holes at equal angles on a circle by its diameter) \
                and where the edges inside a view stand (a step of the outline such as the thickness of a bracket, the wall of a \
                pocket), the radius of each rounded corner or edge (a fillet step; a circle that a keyway or a flat leaves more than half drawn is sized by its diameter), the size of each corner or edge cut off at 45° (a \
                chamfer step, "2×45°"), \
                a frame and a title block with the scale, the date and, for a part that has a material, the material and its \
                mass. An assembly, a group of CAD parts, is drawn as one solid with the parts where they stand, and its sheet has a list of \
                parts above the title block (number, name, quantity, material, mass of one; parts of one shape in one material are one \
                line) and the number of each part in a circle on a leader in the isometric view, and in the section for a part the isometric \
                view hides (a part that no view shows has no circle: the answer names it in noBalloon, and a section through it gives it \
                one); the title block gives the mass of the \
                assembly when every line has a material. part: a CAD part, or an assembly (a group of CAD parts). path: absolute, ending \
                in .pdf, .svg or .dxf (a DXF opens in any CAD or cutting program), in a folder that exists; a file that exists \
                is kept unless overwrite is true. views: the sides to draw, from front, back, top, bottom, left, right and iso \
                (the isometric corner); front, top, left and iso when not given. section: {view, at} draws one of the views as \
                a section, to show what is inside (holes, walls, cavities): the part is cut across by a plane perpendicular to \
                what that view looks along, the half between the plane and the viewer is taken away, the cut face is hatched, \
                the view is named A-A and the other views mark where it was cut; in an assembly the plane cuts every part, \
                the cut faces of parts that meet are hatched the other way, and a bolt, nut or washer that the plane runs along \
                the axis of, or a shaft, key or pin marked {section: 'whole'} that it runs along the length of, is left whole and \
                not hatched, as drawings show them; view is front, back, top, bottom, left or \
                right and must be one of views, at is where the plane stands in mm along that axis of the part (halfway \
                through the part when not given). exploded: {axis, factor?} draws the isometric view of an assembly pulled apart \
                (iso must be one of views): each part moves along the axis (x, y or z) away from the middle of the assembly, the \
                farther the farther it already stands, and factor 1 (the default) puts each part twice as far from the middle as it \
                was; a dash-dot trail runs from each part that moved to where it stood, and the balloons number the parts where they \
                now are. The other views and the section show the assembly as it stands. fits: {"47": "H7", "20": "k6"} writes a \
                fit after each diameter in mm that the sheet writes ("Ø47 H7"; the key is the diameter, to 0.01 mm), for a bearing seat \
                or a shaft. paper: A4, A3 or A2; when not given A4, and \
                for an assembly the smallest that holds the whole list of parts (a long list is not cut short on a larger paper). title: the name in the title block, the name of the part when not given. The \
                model is not changed. The answer says what was drawn: the file, its format, the scale, the views, the section \
                with the place of its plane, the sizes written on the sheet (mm), for an assembly the list of parts as the sheet numbers \
                them ("1 Block ×1 steel 60.3 g", the mass of one) and the bytes.
                """,
            parameters: schema(
                ["part": "id of a CAD part or of an assembly", "path": "absolute path of the PDF, SVG or DXF file", "title": "name for the title block"],
                required: ["part", "path"],
                extra: [
                    "views": ["type": "array", "description": "sides to draw: front, back, top, bottom, left, right, iso", "items": ["type": "string"]],
                    "section": [
                        "type": "object", "description": "draw one view as a section: {\"view\": \"front\", \"at\": 12}",
                        "properties": [
                            "view": ["type": "string", "description": "the side that is cut across: front, back, top, bottom, left or right"],
                            "at": ["type": "number", "description": "where the plane stands, mm along the axis the view looks along; halfway when not given"],
                        ],
                        "required": ["view"],
                    ],
                    "exploded": [
                        "type": "object", "description": "pull the isometric view of an assembly apart: {\"axis\": \"z\", \"factor\": 1}",
                        "properties": [
                            "axis": ["type": "string", "description": "x, y or z: the parts move along it"],
                            "factor": ["type": "number", "description": "how far, as a multiple of the distance of each part from the middle; 1 when not given"],
                        ],
                        "required": ["axis"],
                    ],
                    "paper": ["type": "string", "description": "A4, A3 or A2; the smallest that holds the list of parts when not given"],
                    "fits": ["type": "object", "description": "fit written after a diameter: {\"47\": \"H7\", \"20\": \"k6\"}; the key is the diameter in mm"],
                    "overwrite": ["type": "boolean", "description": "replace the file when it exists"],
                ]))
    ) { box, arguments, _ in
        try await box.draw(arguments)
    }

    private func draw(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so nothing can be drawn") }
        let target = try component(arguments, "part")
        guard target.kind == CADPart.kind || target.kind == ShapeKinds.group.kind else {
            throw Failure("\(target.id.raw) is a \(target.kind); a drawing is made of a CAD part or of a group of CAD parts")
        }
        let file = try newFile(arguments, kinds: CADSheet.Format.allCases.map(\.rawValue), example: "block.pdf")
        guard let format = CADSheet.Format(rawValue: file.pathExtension.lowercased()) else { preconditionFailure("newFile admits only these endings") }
        let sides = try Self.sides(arguments["views"])
        let section = try Self.section(arguments["section"])
        let exploded = try Self.exploded(arguments["exploded"], of: target, among: sides)
        let paper = try Self.paper(arguments["paper"])
        let fits = try Self.fits(arguments["fits"])
        let sheet: CADSheet
        let drawing: CADDrawing
        do {
            drawing = try await cad.drawing(target.id, in: store.graph, registry: store.registry, sides: sides, section: section, exploded: exploded)
            sheet = try CADSheet(drawing, title: arguments["title"]?.string ?? target.name, paper: paper, fits: fits)
        } catch let error as CADSheetError {
            throw Failure("\(error)")
        } catch let error as CADExportError {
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
        var answer: [String: JSONValue] = [
            "drawn": .string(file.path), "format": .string(format.rawValue), "paper": .string(sheet.paper.name), "scale": .string(sheet.scale.label),
            "views": .array(sheet.placements.map { .string($0.side.rawValue) }), "dimensions": .array(sheet.dimensions.map { .string($0) }),
            "bytes": .number(Double(data.count)),
        ]
        if let exploded { answer["exploded"] = ["axis": .string(exploded.axis.letter.lowercased()), "factor": .number(exploded.factor)] }
        if let section, let cutAt = drawing.views.compactMap({ $0.cut?.at }).first {
            answer["section"] = ["view": .string(section.side.rawValue), "at": .number(cutAt)]
        }
        if !drawing.bill.isEmpty { answer["parts"] = .array(drawing.bill.enumerated().map { .string(Self.partLine($0.offset + 1, $0.element)) }) }
        if !sheet.unnumbered.isEmpty {
            answer["noBalloon"] = .array(sheet.unnumbered.map { .string("\($0) \(drawing.bill[$0 - 1].name)") })
            answer["hint"] = .string(
                "no circle on the sheet points at the parts in noBalloon: every view hides them, or the list has no row for them. A section "
                    + "(section: {view, at}) through a hidden part shows it and gives it its circle.")
        }
        return .object(answer)
    }

    /// One line of the list of parts as the sheet writes it: the number, the name, the quantity, the material and the mass of one.
    private static func partLine(_ number: Int, _ line: CADDrawing.BillLine) -> String {
        ["\(number) \(line.name) ×\(line.count)", line.material, line.mass.map(CADSheet.written(mass:))].compactMap { $0 }.joined(separator: " ")
    }

    /// The section a call asks for, if it does: a side that can be cut across, and where, in mm.
    private static func section(_ value: JSONValue?) throws -> CADDrawing.Section? {
        guard let value else { return nil }
        guard case .object(let members) = value else { throw Failure("section must be an object like {\"view\": \"front\", \"at\": 12}") }
        guard let word = members["view"]?.string, let side = CADDrawing.Side(rawValue: word), side != .iso else {
            throw Failure("section.view must be one of front, back, top, bottom, left, right")
        }
        guard let given = members["at"] else { return CADDrawing.Section(side: side) }
        guard let place = given.number, place.isFinite else {
            throw Failure("section.at must be a number: the place of the plane in mm along the axis the view looks along")
        }
        return CADDrawing.Section(side: side, at: place)
    }

    /// The fits a call gives: a diameter in mm for each, and the fit as text.
    private static func fits(_ value: JSONValue?) throws -> [Double: String] {
        guard let value else { return [:] }
        guard case .object(let members) = value else { throw Failure("fits must be an object like {\"47\": \"H7\"}") }
        var found: [Double: String] = [:]
        for (key, fit) in members {
            guard let across = Double(key), across.isFinite, across > 0 else { throw Failure("fits must name a diameter in mm for each fit, like {\"47\": \"H7\"}: \(key) is not one") }
            guard let text = fit.string?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { throw Failure("fits.\(key) must be text, like \"H7\"") }
            found[across] = text
        }
        return found
    }

    /// The paper a call asks for, if it does.
    private static func paper(_ value: JSONValue?) throws -> CADSheet.Paper? {
        guard let value else { return nil }
        guard let name = value.string, let paper = CADSheet.Paper.named(name) else {
            throw Failure("paper must be one of \(CADSheet.Paper.all.map(\.name).joined(separator: ", "))")
        }
        return paper
    }

    /// How an assembly is pulled apart, if the call asks for it: the axis and how far, for an assembly drawn with its isometric view.
    private static func exploded(_ value: JSONValue?, of target: Component, among sides: [CADDrawing.Side]) throws -> Explosion? {
        guard let value else { return nil }
        guard case .object(let members) = value else { throw Failure("exploded must be an object like {\"axis\": \"z\", \"factor\": 1}") }
        guard target.kind == ShapeKinds.group.kind else { throw Failure("exploded is for an assembly: \(target.id.raw) is a part") }
        guard sides.contains(.iso) else { throw Failure("exploded pulls the isometric view apart: put iso among the views") }
        guard let word = members["axis"]?.string, let axis = WorldAxis.allCases.first(where: { $0.letter.lowercased() == word }) else {
            throw Failure("exploded.axis must be x, y or z")
        }
        guard let given = members["factor"] else { return Explosion(group: target.id, axis: axis, factor: 1) }
        guard let factor = given.number, factor.isFinite, factor > 0 else {
            throw Failure("exploded.factor must be a number above 0: how many times as far from the middle of the assembly each part goes, beyond its place")
        }
        return Explosion(group: target.id, axis: axis, factor: factor)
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
