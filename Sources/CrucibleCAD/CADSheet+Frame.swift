import Foundation
import simd

extension CADSheet {
    /// What the title block says of the stuff the part is made of: the name of the material, which an assembly has not (its parts
    /// are listed with theirs), and the mass as it is written.
    struct Made: Equatable {
        var material: String?
        var mass: String
    }

    /// The material and the mass of the part a drawing shows, when it says both what the part is made of and how big it is. For an
    /// assembly, the mass of all the parts, when every line of its bill can be weighed.
    static func made(of drawing: CADDrawing) -> Made? {
        if !drawing.bill.isEmpty {
            let masses = drawing.bill.compactMap { line in line.mass.map { $0 * Double(line.count) } }
            return masses.count == drawing.bill.count ? Made(material: nil, mass: written(mass: masses.reduce(0, +))) : nil
        }
        guard let material = drawing.material, let volume = drawing.volume, volume > 0 else { return nil }
        return Made(material: material.name, mass: written(mass: volume * 1e-9 * material.density))
    }

    /// A mass as the title block writes it: to three figures (four above a thousand), in grams under a kilogram and in kilograms from
    /// there, "62.5 g", "1.23 kg".
    public static func written(mass kilograms: Double) -> String {
        let grams = kilograms * 1000
        let (value, unit) = grams < 999.5 ? (grams, "g") : (kilograms, "kg")
        return written(value, decimals: value >= 100 ? 0 : value >= 10 ? 1 : value >= 1 ? 2 : 3) + " " + unit
    }

    /// A cell of the bottom row of the title block: its caption, what stands in it and how wide it is.
    private struct Cell {
        var caption: String
        var text: String
        var width: Double
        var height = CADSheet.textHeight
    }

    private static let titleSizes = [(height: 6.0, characters: 24), (height: 4.5, characters: 32), (height: 3.5, characters: 42)]
    static let materialSizes = [(height: 3.5, characters: 11), (height: 2.5, characters: 15)]

    /// `given` as it stands in a place of a fixed width: on one line (a DXF text is a single line of the file), large when short,
    /// smaller as it gets longer (`sizes` run from the largest letters to the smallest, each with the most characters that fit at
    /// that size), and cut short where even the smallest letters would run out (a capital is about 0.76 of its height wide).
    static func fitted(_ given: String, sizes: [(height: Double, characters: Int)]) -> (text: String, height: Double) {
        let words = given.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for size in sizes where words.count <= size.characters {
            return (words, size.height)
        }
        let smallest = sizes[sizes.count - 1]
        return (String(words.prefix(smallest.characters - 1)) + "…", smallest.height)
    }

    /// The frame and the title block: the name of the part across the top of it, and below, the scale, the unit and the day, each
    /// under its caption; with `made`, the material and the mass between the unit and the day.
    static func frame(title: String, scale: Scale, date: Date, made: Made? = nil, on paper: Paper) -> [Item] {
        let low = paper.titleBlock.low, high = paper.titleBlock.high
        let rowTop = low.y + 8
        let name = fitted(title, sizes: titleSizes)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd"
        func rectangle(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> [SIMD2<Double>] { [a, [b.x, a.y], b, [a.x, b.y], a] }
        let day = stamp.string(from: date)
        let cells: [Cell]
        if let made, let stuff = made.material {
            let material = fitted(stuff, sizes: materialSizes)
            cells = [
                Cell(caption: "Scale", text: scale.label, width: 20), Cell(caption: "Units", text: "mm", width: 12),
                Cell(caption: "Material", text: material.text, width: 34, height: material.height), Cell(caption: "Mass", text: made.mass, width: 22),
                Cell(caption: "Date", text: day, width: 32),
            ]
        } else if let made {
            cells = [
                Cell(caption: "Scale", text: scale.label, width: 30), Cell(caption: "Units", text: "mm", width: 20),
                Cell(caption: "Mass", text: made.mass, width: 38), Cell(caption: "Date", text: day, width: 32),
            ]
        } else {
            cells = [Cell(caption: "Scale", text: scale.label, width: 40), Cell(caption: "Units", text: "mm", width: 40), Cell(caption: "Date", text: day, width: 40)]
        }
        var lines: [Item] = [], words: [Item] = []
        var left = low.x
        for cell in cells {
            if left > low.x { lines.append(.polyline([[left, low.y], [left, rowTop]], .title)) }
            words.append(.text(cell.caption, at: [left + 2, low.y + 5.3], height: 2.2, anchor: .left))
            words.append(.text(cell.text, at: [left + 2, low.y + 1.5], height: cell.height, anchor: .left))
            left += cell.width
        }
        return [
            .polyline(rectangle(paper.frameBox.low, paper.frameBox.high), .frame),
            .polyline(rectangle(low, high), .title),
            .polyline([[low.x, rowTop], [high.x, rowTop]], .title),
        ] + lines + [.text(name.text, at: [low.x + 3, rowTop + 5], height: name.height, anchor: .left)] + words
    }
}
