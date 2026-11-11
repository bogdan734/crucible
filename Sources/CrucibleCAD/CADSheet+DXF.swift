import Foundation
import simd

extension CADSheet.Style {
    fileprivate var layer: String {
        switch self {
        case .frame: "FRAME"
        case .title: "TITLE"
        case .visible: "VISIBLE"
        case .smooth: "SMOOTH"
        case .hidden: "HIDDEN"
        case .centre: "CENTRE"
        case .dimension: "DIM"
        case .bend: "BEND"
        case .hatch: "HATCH"
        case .cutting: "CUTTING"
        }
    }

    /// An AutoCAD colour index; a plotter assigns its pens by colour.
    fileprivate var colour: Int {
        switch self {
        case .frame, .title, .visible, .smooth, .hatch, .cutting: 7
        case .hidden: 8
        case .centre: 1
        case .dimension: 3
        case .bend: 5
        }
    }

    fileprivate var linetype: String {
        switch self {
        case .hidden: "DASHED"
        case .centre, .bend: "CENTER"
        case .frame, .title, .visible, .smooth, .dimension, .hatch, .cutting: "CONTINUOUS"
        }
    }
}

extension CADSheet {
    /// The sheet as an ASCII DXF file of release 12, which every CAD and cutting program reads: millimetres, the origin at the
    /// lower left corner of the paper, one layer for each kind of line and one for the text. A polyline is a run of LINE
    /// entities. The diameter sign is the code `%%c`, the degree sign `%%d`, and a letter outside ASCII is `\U+XXXX`.
    public func dxf() -> String {
        var lines: [String] = []
        func put(_ code: Int, _ value: String) {
            lines.append(String(code))
            lines.append(value)
        }
        func number(_ value: Double) -> String { String(format: "%.4f", value) }
        func point(_ first: Int, _ at: SIMD2<Double>) {
            put(first, number(at.x))
            put(first + 10, number(at.y))
            put(first + 20, "0.0")
        }

        put(0, "SECTION")
        put(2, "HEADER")
        put(9, "$ACADVER")
        put(1, "AC1009")
        put(0, "ENDSEC")

        let styles: [Style] = [.frame, .title, .visible, .smooth, .hidden, .centre, .dimension, .bend, .hatch, .cutting]
        put(0, "SECTION")
        put(2, "TABLES")
        put(0, "TABLE")
        put(2, "LTYPE")
        put(70, "3")
        put(0, "LTYPE")
        put(2, "CONTINUOUS")
        put(70, "0")
        put(3, "Solid line")
        put(72, "65")
        put(73, "0")
        put(40, "0.0")
        for style in [Style.hidden, .centre] {
            put(0, "LTYPE")
            put(2, style.linetype)
            put(70, "0")
            put(3, style.linetype.capitalized)
            put(72, "65")
            put(73, String(style.dashes.count))
            put(40, number(style.dashes.reduce(0, +)))
            // A dash is a positive length, a gap a negative one.
            for (index, length) in style.dashes.enumerated() { put(49, number(index.isMultiple(of: 2) ? length : -length)) }
        }
        put(0, "ENDTAB")
        put(0, "TABLE")
        put(2, "LAYER")
        put(70, String(styles.count + 1))
        for (layer, colour, linetype) in styles.map({ ($0.layer, $0.colour, $0.linetype) }) + [("TEXT", 7, "CONTINUOUS")] {
            put(0, "LAYER")
            put(2, layer)
            put(70, "0")
            put(62, String(colour))
            put(6, linetype)
        }
        put(0, "ENDTAB")
        put(0, "ENDSEC")

        put(0, "SECTION")
        put(2, "ENTITIES")
        for item in items {
            switch item {
            case .polyline(let points, let style):
                for (from, to) in zip(points, points.dropFirst()) {
                    put(0, "LINE")
                    put(8, style.layer)
                    point(10, from)
                    point(11, to)
                }
            case .circle(let centre, let radius, let style):
                put(0, "CIRCLE")
                put(8, style.layer)
                point(10, centre)
                put(40, number(radius))
            case .text(let text, let at, let height, let anchor):
                put(0, "TEXT")
                put(8, "TEXT")
                point(10, at)
                put(40, number(height))
                put(1, Self.dxfText(text))
                // Text that is not at its left end is placed by the alignment point (11, 21, 31), which is the same point.
                if anchor != .left {
                    put(72, anchor == .centre ? "1" : "2")
                    point(11, at)
                }
            }
        }
        put(0, "ENDSEC")
        put(0, "EOF")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func dxfText(_ text: String) -> String {
        text.unicodeScalars.map { scalar -> String in
            switch scalar {
            case "Ø": "%%c"
            case "°": "%%d"
            case _ where scalar.isASCII: String(scalar)
            default: String(format: "\\U+%04X", scalar.value)
            }
        }.joined()
    }
}
