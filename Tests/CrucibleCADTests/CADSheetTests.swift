import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// Counts the elements of an XML document by name.
private final class ElementCounter: NSObject, XMLParserDelegate {
    var counts: [String: Int] = [:]

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        counts[element, default: 0] += 1
    }
}

/// The sheet a drawing is put on: scale, places of the views, sizes, frame and title block. The drawings are made by hand,
/// as the engine would give them for a block with its corner at the origin.
@Suite struct CADSheetTests {
    private static let day = SheetFixtures.day

    private func block(_ w: Double, _ d: Double, _ h: Double, holes: [(x: Double, y: Double, r: Double)] = []) -> CADDrawing {
        SheetFixtures.block(w, d, h, holes: holes)
    }

    private func sheet(_ drawing: CADDrawing, title: String = "bracket") throws -> CADSheet {
        try CADSheet(drawing, title: title, date: Self.day)
    }

    private func texts(_ sheet: CADSheet) -> [String] {
        sheet.items.compactMap { if case .text(let text, _, _, _) = $0 { text } else { nil } }
    }

    @Test func theScaleIsTheLargestOneOfTheSeriesAtWhichTheViewsFit() throws {
        // 100 × 50 × 30 mm: the views and the room between them take 196 mm of the 277 across at 1:1 and 346 at 2:1.
        #expect(try sheet(block(100, 50, 30)).scale.label == "1:1")
        // Four times the size: 346 mm at 1:2 and 286 at 1:2.5 are too wide, 196 at 1:4 fits.
        #expect(try sheet(block(400, 200, 100)).scale.label == "1:4")
        // A small part is enlarged: 20 × 10 × 5 mm takes 46 + 30 × scale mm across, which is 196 at 5:1 and 346 at 10:1.
        #expect(try sheet(block(20, 10, 5)).scale.label == "5:1")
    }

    @Test func aPartTooBigForTheSheetAtTheSmallestScaleIsRefused() {
        #expect(throws: CADSheetError.self) { try sheet(block(5e6, 5e6, 5e6)) }
    }

    @Test func theViewsStandAsInFirstAngleProjectionAndDoNotOverlap() throws {
        let placed = try sheet(block(100, 50, 30)).placements
        func box(_ side: CADDrawing.Side) throws -> (low: SIMD2<Double>, high: SIMD2<Double>) {
            let found = try #require(placed.first { $0.side == side }, "no \(side)")
            return (found.low, found.high)
        }
        let front = try box(.front), top = try box(.top), left = try box(.left), iso = try box(.iso)
        // At 1:1 a view is as big on paper as the part is.
        #expect(abs((front.high - front.low).x - 100) < 1e-9 && abs((front.high - front.low).y - 30) < 1e-9)
        #expect(abs((left.high - left.low).x - 50) < 1e-9 && abs((top.high - top.low).y - 50) < 1e-9)
        // The top is below the front, the left to its right, level with it; the isometric view is below the left view.
        #expect(top.high.y < front.low.y && abs(top.low.x - front.low.x) < 1e-9)
        #expect(left.low.x > front.high.x && abs(left.low.y - front.low.y) < 1e-9)
        #expect(iso.high.y < left.low.y && iso.low.x > front.high.x)
        let boxes = [front, top, left, iso]
        for first in boxes.indices {
            for second in boxes.indices where second > first {
                let overlap = boxes[first].low.x < boxes[second].high.x && boxes[second].low.x < boxes[first].high.x
                    && boxes[first].low.y < boxes[second].high.y && boxes[second].low.y < boxes[first].high.y
                #expect(!overlap, "\(first) and \(second)")
            }
        }
        // Everything is inside the frame, 10 mm from the edge, and above the title block.
        for found in boxes {
            #expect(found.low.x >= 10 && found.high.x <= 287 && found.low.y >= 34 && found.high.y <= 200, "\(found)")
        }
    }

    @Test func anIsometricViewTooTallForTheCornerStandsRightOfTheViewsAtTheScaleOfTheGrid() throws {
        // A plate 60 x 40 x 40 at 1:1 whose isometric view is 104 x 90 mm. The corner under the left view, 171 x 92 mm, is 14 mm too
        // low for it at 1:1; the strip right of the views, from x = 168, is 119 x 156 mm, room for it with its margin and caption.
        var drawing = block(60, 40, 40)
        let iso = try #require(drawing.views.firstIndex { $0.side == .iso })
        drawing.views[iso].visible = SheetFixtures.rectangle([0, 0], [104, 90])
        let drawn = try sheet(drawing)
        #expect(drawn.scale.label == "1:1" && texts(drawn).contains("Iso 1:1"), "\(texts(drawn).filter { $0.hasPrefix("Iso") })")
        let placed = try #require(drawn.placements.first { $0.side == .iso })
        let left = try #require(drawn.placements.first { $0.side == .left })
        #expect(placed.low.x >= left.high.x + 12, "right of the left view and its room: \(placed) against \(left)")
        for other in drawn.placements where other.side != .iso {
            let overlap = placed.low.x < other.high.x && other.low.x < placed.high.x && placed.low.y < other.high.y && other.low.y < placed.high.y
            #expect(!overlap, "\(other.side) and iso")
        }
    }

    @Test func theIsometricViewKeepsTheCornerUnderTheLeftViewWhenTheStripRightOfTheViewsGivesNoLargerScale() throws {
        // An isometric view of 50 x 50 mm stands at 1:1 in the corner, 171 x 92 mm, and in the strip, 119 x 156: the corner has it, below
        // the row of the front and left views and the gap under it, 24 mm.
        var drawing = block(60, 40, 40)
        let iso = try #require(drawing.views.firstIndex { $0.side == .iso })
        drawing.views[iso].visible = SheetFixtures.rectangle([0, 0], [50, 50])
        let drawn = try sheet(drawing)
        #expect(texts(drawn).contains("Iso 1:1"), "\(texts(drawn).filter { $0.hasPrefix("Iso") })")
        let placed = try #require(drawn.placements.first { $0.side == .iso })
        let left = try #require(drawn.placements.first { $0.side == .left })
        #expect(placed.high.y <= left.low.y - CADSheet.gap + 1e-9, "\(placed) against \(left)")
    }

    @Test func theIsometricViewStandsRightOfTheHeightsWrittenBesideTheLeftView() throws {
        // A hole in the left view, off its middle line, has its height written right of the view, 19 mm of room. An isometric view 111 mm
        // wide fills the strip that would start only half a gap from the view (it would stand on the numbers); with the room kept, the
        // strip is too narrow for it at 1:1 and it stands in the corner under the view.
        var drawing = block(60, 40, 40)
        let left = try #require(drawing.views.firstIndex { $0.side == .left })
        drawing.views[left].visible += [.circle(centre: [-20, 10], radius: 3)]
        let iso = try #require(drawing.views.firstIndex { $0.side == .iso })
        drawing.views[iso].visible = SheetFixtures.rectangle([0, 0], [111, 90])
        let drawn = try sheet(drawing)
        let leftBox = try #require(drawn.placements.first { $0.side == .left })
        let placed = try #require(drawn.placements.first { $0.side == .iso })
        let numbers = CADSheet.Box(low: leftBox.low, high: leftBox.high + SIMD2(CADSheet.ordinateRoom, 0))
        #expect(!numbers.overlaps(CADSheet.Box(low: placed.low, high: placed.high)), "the isometric view stands on the numbers: \(placed) against \(numbers)")
    }

    @Test func theOverallSizesAreWrittenOnceEachAndTheHolesByDiameterWithTheirCount() throws {
        let plain = try sheet(block(100, 50, 30))
        #expect(plain.dimensions == ["100", "30", "50"], "width and height on the front, depth on the top")
        let holed = try sheet(block(100, 50, 30, holes: [(20, 25, 3.3), (40, 25, 3.3), (60, 25, 3.3), (80, 25, 3.3), (50, 10, 6)]))
        // Then where they stand, from the corner of the top view: across 20 to 80 (the hole of 12 is on the middle line across), and
        // up 10 for it alone, since the others are on the middle line up.
        #expect(holed.dimensions == ["100", "30", "50", "Ø12", "4× Ø6.6", "0", "20", "40", "60", "80", "0", "10"], "\(holed.dimensions)")
        for text in holed.dimensions { #expect(texts(holed).contains(text), "\(text) is on the sheet") }
    }

    @Test func aHoleCutForAThreadIsWrittenAsTheThreadAndNotAsItsDrill() throws {
        // Three holes of the drill of M6 (2.5 mm in radius), two of which are cut for the thread, and one of 6.6 mm across.
        var drawing = block(60, 40, 10, holes: [(15, 20, 2.5), (45, 20, 2.5), (30, 10, 2.5), (30, 30, 3.3)])
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].threads = [.init(centre: [15, 20], radius: 2.5, thread: "M6"), .init(centre: [45, 20], radius: 2.5, thread: "M6")]
        let threaded = try sheet(drawing)
        #expect(
            threaded.dimensions == ["60", "10", "40", "Ø6.6", "2× M6", "Ø5", "0", "15", "45", "0", "10", "30"],
            "the thread before the plain hole of its size: \(threaded.dimensions)")
        for text in threaded.dimensions { #expect(texts(threaded).contains(text), "\(text) is on the sheet") }
        // A thread whose drill is not where a circle is names nothing.
        drawing.views[top].threads = [.init(centre: [16, 20], radius: 2.5, thread: "M6"), .init(centre: [15, 20], radius: 3, thread: "M6")]
        #expect(try sheet(drawing).dimensions == ["60", "10", "40", "Ø6.6", "3× Ø5", "0", "15", "45", "0", "10", "30"])
    }

    @Test func aBlindHoleIsWrittenWithItsDepthAndHolesOfOneSizeAtDifferentDepthsAreWrittenApart() throws {
        // Four holes of 6.6 across: two 6 deep, one 4 deep and one right through. The shallowest comes first and the one through last.
        var drawing = block(100, 50, 30, holes: [(20, 25, 3.3), (40, 25, 3.3), (60, 25, 3.3), (80, 25, 3.3)])
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].bores = [
            .init(centre: [20, 25], radius: 3.3, depth: 6), .init(centre: [40, 25], radius: 3.3, depth: 6), .init(centre: [60, 25], radius: 3.3, depth: 4),
        ]
        let blind = try sheet(drawing)
        #expect(blind.dimensions.filter { $0.contains("Ø") } == ["Ø6.6 ↧4", "2× Ø6.6 ↧6", "Ø6.6"], "\(blind.dimensions)")
        for text in blind.dimensions { #expect(texts(blind).contains(text), "\(text) is on the sheet") }
    }

    @Test func aCountersinkIsWrittenWithTheAngleItIncludesAndItsHoleByItself() throws {
        // A hole of 5 across with a countersink of 9 across, 90 degrees included: two circles about one centre.
        var drawing = block(100, 50, 30, holes: [(30, 25, 2.5), (30, 25, 4.5)])
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].bores = [.init(centre: [30, 25], radius: 4.5, depth: 2, angle: 90)]
        let sunk = try sheet(drawing)
        #expect(sunk.dimensions.filter { $0.contains("Ø") } == ["Ø9 ×90°", "Ø5"], "\(sunk.dimensions)")
        for text in sunk.dimensions { #expect(texts(sunk).contains(text), "\(text) is on the sheet") }
    }

    @Test func aDepthWhoseCircleIsNotThereWritesNothing() throws {
        // One hole of 6.6 across, and depths for a circle a millimetre off and for one of another size: neither is this hole's.
        var drawing = block(100, 50, 30, holes: [(20, 25, 3.3)])
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].bores = [.init(centre: [21, 25], radius: 3.3, depth: 6), .init(centre: [20, 25], radius: 3, depth: 6)]
        #expect(try sheet(drawing).dimensions.filter { $0.contains("Ø") } == ["Ø6.6"])
    }

    @Test func theNumberOfAVerticalSizeStandsInsideTheFrameHoweverManyFiguresItHas() throws {
        // 19.54 is five characters wide: more than the room left of the views is made for, which is three.
        for height in [120.0, 19.54, 1250.5] {
            let text = CADSheet.written(height)
            let drawing = try sheet(block(100, 50, height))
            let number = try #require(
                drawing.items.compactMap { item -> SIMD2<Double>? in
                    if case .text(text, let at, _, .right) = item { at } else { nil }
                }.first, "no \(text)")
            let left = number.x - Double(text.count) * 0.8 * CADSheet.textHeight
            #expect(left >= CADSheet.Paper.a4.frameBox.low.x + 2 - 1e-9, "\(text) starts at \(left) on a frame at \(CADSheet.Paper.a4.frameBox.low.x)")
        }
    }

    @Test func aDimensionLineIsAsLongAsThePartIsOnPaper() throws {
        let sheet = try sheet(block(100, 50, 30))
        // The width: a horizontal line of the dimension style 100 mm long.
        let lengths = sheet.items.compactMap { item -> SIMD2<Double>? in
            if case .polyline(let points, .dimension) = item, points.count == 2 { return abs(points[1] - points[0]) } else { return nil }
        }
        #expect(lengths.contains { abs($0.x - 100) < 1e-9 && $0.y < 1e-9 }, "no horizontal dimension line of 100 mm")
        #expect(lengths.contains { abs($0.y - 30) < 1e-9 && $0.x < 1e-9 }, "no vertical dimension line of 30 mm")
        #expect(lengths.contains { abs($0.y - 50) < 1e-9 && $0.x < 1e-9 }, "no vertical dimension line of 50 mm")
    }

    @Test func aRoundHoleGetsCentreLinesAndALeaderBesideTheView() throws {
        let sheet = try sheet(block(100, 50, 30, holes: [(50, 25, 5)]))
        let centre = sheet.items.filter { if case .polyline(_, .centre) = $0 { true } else { false } }
        #expect(centre.count == 2, "a cross: one line each way")
        let circles = sheet.items.filter { if case .circle(_, _, .visible) = $0 { true } else { false } }
        #expect(circles.count == 1)
        if case .circle(_, let radius, _) = try #require(circles.first) { #expect(abs(radius - 5) < 1e-9, "1:1: the radius as it is") }
    }

    @Test func theFrameAndTheTitleBlockNameThePartTheScaleAndTheDay() throws {
        let sheet = try sheet(block(100, 50, 30), title: "bracket")
        let written = texts(sheet)
        #expect(written.contains("bracket") && written.contains("1:1") && written.contains("2023-11-14"), "\(written)")
        #expect(sheet.items.contains { if case .polyline(_, .frame) = $0 { true } else { false } })
        #expect(CADSheet.Paper.a4.size == SIMD2(297, 210))
    }

    @Test func aLongTitleGetsSmallerLettersAndThenIsCutShort() throws {
        func title(_ name: String) throws -> (text: String, height: Double) {
            let found = try sheet(block(100, 50, 30), title: name).items.compactMap { item -> (String, Double)? in
                if case .text(let text, _, let height, _) = item, text.hasPrefix(String(name.prefix(5))) { (text, height) } else { nil }
            }
            return try #require(found.first)
        }
        #expect(try title("Bracket").height == 6)
        #expect(try title(String(repeating: "b", count: 30)).height == 4.5)
        #expect(try title(String(repeating: "b", count: 40)).height == 3.5)
        let long = try title(String(repeating: "b", count: 100))
        #expect(long.height == 3.5 && long.text.count == 42 && long.text.hasSuffix("…"), "\(long)")
    }

    @Test func theIsometricViewHasNoHiddenLinesAndTheOthersKeepThem() throws {
        var drawing = block(100, 50, 30)
        let dashed = CADDrawing.Stroke.line([[0, 0], [10, 10]])
        for index in drawing.views.indices { drawing.views[index].hidden = [dashed] }
        let sheet = try sheet(drawing)
        let hidden = sheet.items.filter { if case .polyline(_, .hidden) = $0 { true } else { false } }
        #expect(hidden.count == 3, "front, top and left; the isometric view shows what is seen")
    }

    @Test func theSvgIsWellFormedAndHoldsEveryLineCircleAndText() throws {
        var drawing = block(100, 50, 30, holes: [(50, 25, 5)])
        drawing.views[0].hidden = [.line([[0, 0], [10, 10]])]
        let sheet = try sheet(drawing, title: "a < b & c")
        let svg = sheet.svg()
        let counter = ElementCounter()
        let parser = XMLParser(data: Data(svg.utf8))
        parser.delegate = counter
        #expect(parser.parse(), "\(String(describing: parser.parserError))")
        func count(_ matches: (CADSheet.Item) -> Bool) -> Int { sheet.items.filter(matches).count }
        #expect(counter.counts["polyline"] == count { if case .polyline = $0 { true } else { false } })
        #expect(counter.counts["circle"] == count { if case .circle = $0 { true } else { false } })
        #expect(counter.counts["text"] == count { if case .text = $0 { true } else { false } })
        #expect(svg.contains("a &lt; b &amp; c"), "the title is escaped")
        #expect(svg.contains("stroke-dasharray=\"3 1\""), "a hidden line is dashed")
        #expect(svg.contains("width=\"297mm\" height=\"210mm\""), "a sheet of paper, not of pixels")
    }

    @Test func theSvgHasYDownAndThePaperHasYUp() throws {
        // The frame runs from (10, 10) to (287, 200) on paper; in SVG the y of a point is 210 less.
        let svg = try sheet(block(100, 50, 30)).svg()
        #expect(svg.contains("points=\"10,200 287,200 287,10 10,10 10,200\""), "the frame")
    }

    @Test func numbersAreWrittenWithoutNoise() {
        #expect(CADSheet.written(60) == "60" && CADSheet.written(22.5) == "22.5" && CADSheet.written(6.6000000001) == "6.6")
        #expect(CADSheet.written(0.1 + 0.2) == "0.3" && CADSheet.written(12.346) == "12.35" && CADSheet.written(-0.001) == "0")
    }

    @Test func aNumberTooBigForAnIntIsWrittenNotTrappedOn() {
        #expect(CADSheet.written(1e300) == "1e+300" && CADSheet.written(.infinity) == "inf" && CADSheet.written(.nan) == "nan")
        #expect(CADSheet.written(123_456_789_012) == "123456789012", "a big number that fits is still written whole")
    }
}
