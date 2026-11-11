import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that asks whether a CAD part can be 3D printed: how thin its walls are, and where it leans out over nothing.
extension ToolBox {
    /// A wall of three passes of a 0.4 mm nozzle, and the angle of the "45 degree rule": starting points, not the user's printer.
    static let printMinWallMm = 1.2
    static let printOverhangDegrees = 45.0

    static let cadPrintTool = Tool(
        spec: ToolSpec(
            name: "cad_print",
            description: """
                Check whether a CAD part can be 3D printed (FDM): how thin its walls are and where it leans out over nothing. \
                part: a CAD part. minWall: the thinnest wall the printer lays down well, in mm; 1.2 (three passes of a 0.4 mm \
                nozzle) unless the user names a printer or a limit, and then say which you used. overhangAngle: how far a face \
                may lean from the vertical before it needs support, in degrees; 45 unless the user says otherwise. up: the way \
                up while printing, +z (the default), -z, +x, -x, +y or -y, in the part's own frame. The model is not changed. \
                The wall under each face is measured by a ray from the face inward to the opposite surface, so a wall that \
                tapers is seen by its thin end, and a hole's wall counts as the material between it and the nearest outside. \
                The answer gives the thinnest wall (mm and where) and how much of the surface stands on walls thinner than \
                minWall (mm² and its share); the area that overhangs for the way up asked, and for each of the six ways up with \
                the height of the part that way, the best first (a face that lies flat on the bed is not an overhang; the roof \
                of a closed cavity is); and a verdict in words. To fix thin walls make them thicker with `cad_edit`; to avoid \
                supports turn the part to the best way up, or lean faces gentler than the limit.
                """,
            parameters: schema(
                ["part": "id of a CAD part"],
                required: ["part"],
                extra: [
                    "minWall": ["type": "number", "description": "thinnest wall in mm; 1.2 when not given"],
                    "overhangAngle": ["type": "number", "description": "largest lean from the vertical in degrees, above 0 and below 90; 45 when not given"],
                    "up": ["type": "string", "description": "the way up while printing: +z, -z, +x, -x, +y or -y; +z when not given"],
                ]))
    ) { box, arguments, _ in
        try await box.checkPrint(arguments)
    }

    private func checkPrint(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so no part can be checked for printing") }
        var minWall = Self.printMinWallMm
        if let given = arguments["minWall"] {
            guard let number = given.number, number > 0, number.isFinite else { throw Failure("minWall must be a number of mm above 0") }
            minWall = number
        }
        var angle = Self.printOverhangDegrees
        if let given = arguments["overhangAngle"] {
            guard let number = given.number, number > 0, number < 90 else {
                throw Failure("overhangAngle must be a number of degrees above 0 and below 90")
            }
            angle = number
        }
        var up = PrintUp(.z)
        if let given = arguments["up"] {
            guard let name = given.string, let way = PrintUp(name: name) else {
                throw Failure("up must be one of \(PrintUp.all.map(\.name).joined(separator: ", ")): the way up while the part prints")
            }
            up = way
        }
        let target = try component(arguments, "part")
        guard target.kind == CADPart.kind else { throw Failure("\(target.id.raw) is a \(target.kind); only a CAD part can be checked for printing") }
        if !(await unbuilt([target.id], in: store.graph)).isEmpty { reportBuilding(target.name, number: 1, of: 1) }
        let report: PrintCheck.Report
        do {
            report = try await cad.printCheck(target.id, in: store.graph, registry: store.registry, minWall: minWall / 1000, overhangAngle: angle)
        } catch let failure as PrintCheck.Failure {
            throw Failure("\(target.id.raw): \(failure)")
        } catch {
            throw Failure(Self.describeCAD(error, of: target.id.raw))
        }
        guard report.walls.thinnest.isFinite else { throw Failure("\(target.id.raw): no wall could be measured") }
        return Self.printAnswer(report, up: up)
    }

    /// What a check found, in millimetres and square millimetres, and in words: whether the part prints as it is.
    static func printAnswer(_ report: PrintCheck.Report, up: PrintUp) -> JSONValue {
        guard let chosen = report.orientations.first(where: { $0.up == up }), let best = report.orientations.first else {
            preconditionFailure("a report holds all six ways up")
        }
        func millimetres(_ metres: Double) -> JSONValue { .number(Digits.significant(metres * 1000)) }
        func squareMillimetres(_ area: Double) -> JSONValue { .number(Digits.significant(area * 1e6)) }
        func share(_ area: Double) -> JSONValue { .number(Digits.significant(report.surface > 0 ? area / report.surface : 0)) }
        let walls = report.walls
        return [
            "verdict": .string(printVerdict(report, chosen: chosen, best: best)),
            "thinnestWall": ["mm": millimetres(walls.thinnest), "atMm": .array([walls.at.x, walls.at.y, walls.at.z].map(millimetres))],
            "thinWalls": ["limitMm": millimetres(walls.limit), "areaMm2": squareMillimetres(walls.thinArea), "share": share(walls.thinArea)],
            "overhang": [
                "up": .string(chosen.up.name), "limitDegrees": .number(chosen.angle), "areaMm2": squareMillimetres(chosen.area),
                "share": share(chosen.area),
            ],
            "bestUp": .string(best.up.name),
            "ways": .array(report.orientations.map {
                ["up": .string($0.up.name), "overhangMm2": squareMillimetres($0.area), "heightMm": millimetres($0.height)]
            }),
            "surfaceMm2": squareMillimetres(report.surface),
        ]
    }

    private static func printVerdict(_ report: PrintCheck.Report, chosen: PrintCheck.Overhang, best: PrintCheck.Overhang) -> String {
        func number(_ value: Double) -> String { abs(value) >= 1000 ? String(format: "%.0f", value) : String(format: "%.3g", value) }
        func percent(_ area: Double) -> String { String(format: "%.0f%%", report.surface > 0 ? 100 * area / report.surface : 0) }
        let walls = report.walls
        var issues: [String] = []
        if walls.thinArea > 0 {
            let at = "(\(number(walls.at.x * 1000)), \(number(walls.at.y * 1000)), \(number(walls.at.z * 1000))) mm"
            issues.append(
                "thin walls: the thinnest is \(number(walls.thinnest * 1000)) mm at \(at), under the \(number(walls.limit * 1000)) mm limit, "
                    + "and \(number(walls.thinArea * 1e6)) mm² (\(percent(walls.thinArea)) of the surface) stands on walls that thin")
        }
        if chosen.area > 0 {
            var text =
                "\(number(chosen.area * 1e6)) mm² (\(percent(chosen.area))) leans more than \(number(chosen.angle))° from the vertical over "
                + "nothing with \(chosen.up.name) up, so it needs supports"
            if best.up != chosen.up, best.area < chosen.area {
                text += "; \(best.up.name) up needs \(best.area == 0 ? "none" : "only \(number(best.area * 1e6)) mm²")"
            }
            issues.append(text)
        }
        guard issues.isEmpty else { return issues.joined(separator: ". ") }
        return "prints as it is: the thinnest wall is \(number(walls.thinnest * 1000)) mm, and nothing leans more than \(number(chosen.angle))° "
            + "over nothing with \(chosen.up.name) up"
    }
}
