import Foundation
import simd

extension CADSheet.Style {
    /// Line weight in millimetres: thick for what is seen, the frame and the cutting line, thin for the rest.
    var weight: Double {
        switch self {
        case .frame, .cutting: 0.7
        case .visible: 0.5
        case .title: 0.35
        case .smooth, .hidden, .centre, .dimension, .bend, .hatch: 0.25
        }
    }

    /// Dash and gap lengths in millimetres; empty is a solid line.
    var dashes: [Double] {
        switch self {
        case .hidden: [3, 1]
        case .centre, .bend: [8, 1.5, 1, 1.5]
        case .frame, .title, .visible, .smooth, .dimension, .hatch, .cutting: []
        }
    }
}

extension CADSheet.Anchor {
    var svg: String {
        switch self {
        case .left: "start"
        case .centre: "middle"
        case .right: "end"
        }
    }
}

extension CADSheet {
    /// The sheet as an SVG file the size of its paper.
    public func svg() -> String {
        func number(_ value: Double) -> String { Self.written(value, decimals: 3) }
        func point(_ point: SIMD2<Double>) -> String { "\(number(point.x)),\(number(paper.size.y - point.y))" }
        func stroke(_ style: Style) -> String {
            let dashes = style.dashes.isEmpty ? "" : " stroke-dasharray=\"\(style.dashes.map(number).joined(separator: " "))\""
            return "stroke-width=\"\(number(style.weight))\"\(dashes)"
        }
        var lines = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(number(paper.size.x))mm\" height=\"\(number(paper.size.y))mm\" "
                + "viewBox=\"0 0 \(number(paper.size.x)) \(number(paper.size.y))\">",
            "<rect width=\"\(number(paper.size.x))\" height=\"\(number(paper.size.y))\" fill=\"#fff\"/>",
            "<g fill=\"none\" stroke=\"#000\" stroke-linecap=\"round\" stroke-linejoin=\"round\">",
        ]
        for item in items {
            switch item {
            case .polyline(let points, let style):
                lines.append("<polyline points=\"\(points.map(point).joined(separator: " "))\" \(stroke(style))/>")
            case .circle(let centre, let radius, let style):
                let at = SIMD2(centre.x, paper.size.y - centre.y)
                lines.append("<circle cx=\"\(number(at.x))\" cy=\"\(number(at.y))\" r=\"\(number(radius))\" \(stroke(style))/>")
            case .text: continue
            }
        }
        lines.append("</g>")
        lines.append("<g fill=\"#000\" stroke=\"none\" font-family=\"Helvetica, Arial, sans-serif\">")
        for case .text(let text, let at, let height, let anchor) in items {
            // The font size is the height of a capital over 0.72, which is the capital height of Helvetica.
            lines.append(
                "<text x=\"\(number(at.x))\" y=\"\(number(paper.size.y - at.y))\" font-size=\"\(number(height / 0.72))\" text-anchor=\"\(anchor.svg)\">"
                    + "\(Self.escaped(text))</text>")
        }
        lines.append("</g>")
        lines.append("</svg>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
