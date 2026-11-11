import Foundation
import simd

extension CADSheet {
    /// The list of the parts of an assembly: a table that stands on the title block and is as wide as it, with the heads of the columns
    /// in its lowest row and a row for each line of the bill above them, numbered from the bottom as ISO 7573 has it. The mass is of one
    /// part of the line (`Mass/pc`); the title block has the mass of all.
    struct PartsList: Equatable {
        var items: [Item]
        /// The room it takes on the paper.
        var box: Box
        /// How many lines of the bill it holds: the numbers from 1 to this are in it.
        var shown: Int
    }

    private static let rowHeight = 6.0
    private static let nameSizes = [(height: 3.5, characters: 12), (height: 2.5, characters: 18)]
    private static let columns: [(head: String, width: Double, anchor: Anchor)] = [
        ("No.", 10, .centre), ("Name", 40, .left), ("Qty", 12, .centre), ("Material", 34, .left), ("Mass/pc", 24, .right),
    ]

    /// The list for `bill`; nil when there is none, since a part has no list.
    /// A bill longer than the rows of the paper above the heads is cut short, and the last row says how many lines were left out.
    static func partsList(of bill: [CADDrawing.BillLine], on paper: Paper) -> PartsList? {
        guard !bill.isEmpty else { return nil }
        let shown = bill.count > paper.listRows ? Array(bill.prefix(paper.listRows - 1)) : bill
        typealias Cell = (text: String, height: Double)
        func plain(_ text: String) -> Cell { (text, textHeight) }
        var rows: [[Cell]] = [columns.map { plain($0.head) }]
        for (index, line) in shown.enumerated() {
            let name = fitted(line.name, sizes: nameSizes), material = fitted(line.material ?? "—", sizes: materialSizes)
            rows.append([
                plain(String(index + 1)), name, plain(String(line.count)), material, plain(line.mass.map { written(mass: $0) } ?? "—"),
            ])
        }
        if shown.count < bill.count { rows.append([plain(""), plain("… \(bill.count - shown.count) more"), plain(""), plain(""), plain("")]) }

        let low = SIMD2(paper.titleBlock.low.x, paper.titleBlock.high.y)
        let high = SIMD2(paper.titleBlock.high.x, low.y + rowHeight * Double(rows.count))
        func rectangle(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> [SIMD2<Double>] { [a, [b.x, a.y], b, [a.x, b.y], a] }
        var items: [Item] = [.polyline(rectangle(low, high), .title)]
        for row in 1..<rows.count {
            let y = low.y + rowHeight * Double(row)
            items.append(.polyline([[low.x, y], [high.x, y]], .title))
        }
        var left = low.x
        for (column, place) in columns.enumerated() {
            if column > 0 { items.append(.polyline([[left, low.y], [left, high.y]], .title)) }
            let x: Double
            switch place.anchor {
            case .left: x = left + 2
            case .centre: x = left + place.width / 2
            case .right: x = left + place.width - 2
            }
            for (row, cells) in rows.enumerated() where !cells[column].text.isEmpty {
                items.append(.text(cells[column].text, at: [x, low.y + rowHeight * Double(row) + 1.5], height: cells[column].height, anchor: place.anchor))
            }
            left += place.width
        }
        return PartsList(items: items, box: Box(low: low, high: high), shown: shown.count)
    }
}
