import Foundation
import simd

extension CADSheet {
    /// The title as it stands across the block: on one line (a DXF text is a single line of the file), large when short, smaller as
    /// it gets longer, and cut short where even the smallest letters would run out of the block (a capital is about 0.76 of its
    /// height wide).
    private static func fitted(_ given: String) -> (text: String, height: Double) {
        let title = given.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for size in [(height: 6.0, characters: 24), (height: 4.5, characters: 32), (height: 3.5, characters: 42)] where title.count <= size.characters {
            return (title, size.height)
        }
        return (String(title.prefix(41)) + "…", 3.5)
    }

    /// The frame and the title block: the name of the part across the top of it, and below, the scale, the unit and the day, each
    /// under its caption.
    static func frame(title: String, scale: Scale, date: Date) -> [Item] {
        let low = titleBlock.low, high = titleBlock.high
        let rowTop = low.y + 8
        let name = fitted(title)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd"
        func rectangle(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> [SIMD2<Double>] { [a, [b.x, a.y], b, [a.x, b.y], a] }
        func cell(_ caption: String, _ value: String, at left: Double) -> [Item] {
            [
                .text(caption, at: [left + 2, low.y + 5.3], height: 2.2, anchor: .left),
                .text(value, at: [left + 2, low.y + 1.5], height: textHeight, anchor: .left),
            ]
        }
        return [
            .polyline(rectangle(frameBox.low, frameBox.high), .frame),
            .polyline(rectangle(low, high), .title),
            .polyline([[low.x, rowTop], [high.x, rowTop]], .title),
            .polyline([[low.x + 40, low.y], [low.x + 40, rowTop]], .title),
            .polyline([[low.x + 80, low.y], [low.x + 80, rowTop]], .title),
            .text(name.text, at: [low.x + 3, rowTop + 5], height: name.height, anchor: .left),
        ] + cell("Scale", scale.label, at: low.x) + cell("Units", "mm", at: low.x + 40) + cell("Date", stamp.string(from: date), at: low.x + 80)
    }
}
