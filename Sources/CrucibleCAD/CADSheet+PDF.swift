import CoreGraphics
import CoreText
import Foundation
import simd

extension CADSheet {
    /// The sheet as a one-page PDF of the size of the paper, 297 × 210 mm, drawn as vectors: lines, circles and text in Helvetica
    /// (letters it lacks come from a font the system picks).
    public func pdf() throws -> Data {
        let points = 72 / 25.4
        var page = CGRect(x: 0, y: 0, width: Self.size.x * points, height: Self.size.y * points)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: &page, nil) else {
            throw CADSheetError.pdfFailed
        }
        context.beginPDFPage(nil)
        context.scaleBy(x: points, y: points)
        draw(in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// Draws the sheet in black into `context`, in which a unit is a millimetre and y runs up from the lower left corner of the
    /// paper; the paper itself is not painted.
    func draw(in context: CGContext) {
        let black = CGColor(gray: 0, alpha: 1)
        context.setStrokeColor(black)
        context.setFillColor(black)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        func stroke(_ style: Style) {
            context.setLineWidth(style.weight)
            context.setLineDash(phase: 0, lengths: style.dashes.map { CGFloat($0) })
        }
        for item in items {
            switch item {
            case .polyline(let corners, let style):
                stroke(style)
                context.addLines(between: corners.map { CGPoint(x: $0.x, y: $0.y) })
                context.strokePath()
            case .circle(let centre, let radius, let style):
                stroke(style)
                context.strokeEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius))
            case .text(let text, let at, let height, let anchor):
                // The font size is the height of a capital over 0.72, which is the capital height of Helvetica.
                let font = CTFontCreateWithName("Helvetica" as CFString, height / 0.72, nil)
                let string = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                let line = CTLineCreateWithAttributedString(string)
                let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                let shift = anchor == .left ? 0 : (anchor == .centre ? width / 2 : width)
                context.textPosition = CGPoint(x: at.x - shift, y: at.y)
                CTLineDraw(line, context)
            }
        }
    }
}
