import CoreGraphics
import Foundation
import PDFKit
import Testing
import simd

@testable import CrucibleCAD

/// A DXF file as the pairs of group codes and values it is made of.
private struct DXFPairs {
    typealias Pair = (code: Int, value: String)
    var pairs: [Pair] = []

    init(_ text: String) {
        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index + 1 < lines.count {
            if let code = Int(lines[index].trimmingCharacters(in: .whitespaces)) {
                pairs.append((code, lines[index + 1].trimmingCharacters(in: .whitespaces)))
            }
            index += 2
        }
    }

    /// What follows the `0 SECTION` named `name` up to its `0 ENDSEC`, split at every group code 0.
    func section(_ name: String) -> [(kind: String, pairs: [Pair])] {
        guard let start = pairs.indices.first(where: { pairs[$0].code == 2 && pairs[$0].value == name && $0 > 0 && pairs[$0 - 1].value == "SECTION" })
        else { return [] }
        var found: [(kind: String, pairs: [Pair])] = []
        for pair in pairs[(start + 1)...] {
            if pair.code == 0 && pair.value == "ENDSEC" { break }
            if pair.code == 0 { found.append((pair.value, [])) } else if !found.isEmpty { found[found.count - 1].pairs.append(pair) }
        }
        return found
    }
}

private extension Array where Element == DXFPairs.Pair {
    func first(_ code: Int) -> String? { first { $0.code == code }?.value }
    func number(_ code: Int) -> Double? { first(code).flatMap(Double.init) }
}

/// The sheet written as DXF and as PDF.
@Suite struct CADSheetFilesTests {
    private func sheet(_ drawing: CADDrawing, title: String = "bracket") throws -> CADSheet { try SheetFixtures.sheet(drawing, title: title) }

    @Test func theDxfHoldsEveryLineCircleAndTextOnLayersThatAreDefined() throws {
        var drawing = SheetFixtures.block(100, 50, 30, holes: [(50, 25, 5)])
        drawing.views[0].hidden = [.line([[0, 0], [10, 10], [20, 0]])]
        let sheet = try sheet(drawing)
        let dxf = DXFPairs(sheet.dxf())
        let entities = dxf.section("ENTITIES")
        func count(_ kind: String) -> Int { entities.filter { $0.kind == kind }.count }
        let segments = sheet.items.reduce(0) { total, item in if case .polyline(let points, _) = item { total + points.count - 1 } else { total } }
        #expect(count("LINE") == segments, "one line for each stretch of every polyline")
        #expect(count("CIRCLE") == sheet.items.filter { if case .circle = $0 { true } else { false } }.count)
        #expect(count("TEXT") == sheet.items.filter { if case .text = $0 { true } else { false } }.count)
        let layers = Set(dxf.section("TABLES").filter { $0.kind == "LAYER" }.compactMap { $0.pairs.first(2) })
        let linetypes = Set(dxf.section("TABLES").filter { $0.kind == "LTYPE" }.compactMap { $0.pairs.first(2) })
        #expect(layers == ["FRAME", "TITLE", "VISIBLE", "SMOOTH", "HIDDEN", "CENTRE", "DIM", "BEND", "HATCH", "CUTTING", "TEXT"], "\(layers)")
        #expect(linetypes == ["CONTINUOUS", "DASHED", "CENTER"], "\(linetypes)")
        for entity in entities { #expect(layers.contains(entity.pairs.first(8) ?? ""), "\(entity.kind) on \(entity.pairs.first(8) ?? "no layer")") }
        let hidden = entities.filter { $0.pairs.first(8) == "HIDDEN" }
        #expect(hidden.count == 2 && hidden.allSatisfy { $0.kind == "LINE" }, "the two stretches of the dashed line")
    }

    @Test func theDxfStandsInMillimetresOnPaperWithYUp() throws {
        let entities = DXFPairs(try sheet(SheetFixtures.block(100, 50, 30)).dxf()).section("ENTITIES")
        // The bottom side of the frame, from (10, 10) to (287, 10).
        let bottom = entities.first { entity in
            entity.kind == "LINE" && entity.pairs.first(8) == "FRAME" && entity.pairs.number(10) == 10 && entity.pairs.number(20) == 10
                && entity.pairs.number(11) == 287 && entity.pairs.number(21) == 10
        }
        #expect(bottom != nil, "no frame line from (10, 10) to (287, 10)")
    }

    @Test func textUsesTheDxfCodeForTheDiameterSignAndEscapesWhatIsNotAscii() throws {
        let sheet = try sheet(SheetFixtures.block(100, 50, 30, holes: [(50, 25, 5.5)]), title: "Кронштейн")
        let texts = DXFPairs(sheet.dxf()).section("ENTITIES").filter { $0.kind == "TEXT" }.compactMap { $0.pairs.first(1) }
        #expect(texts.contains("%%c11"), "the diameter of the hole: \(texts)")
        #expect(texts.contains("\\U+041A\\U+0440\\U+043E\\U+043D\\U+0448\\U+0442\\U+0435\\U+0439\\U+043D"), "the title: \(texts)")
        #expect(texts.allSatisfy { $0.allSatisfy(\.isASCII) }, "a DXF of this version is plain ASCII")
    }

    @Test func aTitleWithLineBreaksStaysOneLineSoTheDxfKeepsItsShape() throws {
        let sheet = try sheet(SheetFixtures.block(100, 50, 30), title: "  Left\nbracket\t 2 ")
        let texts = DXFPairs(sheet.dxf()).section("ENTITIES").filter { $0.kind == "TEXT" }
        #expect(texts.count == sheet.items.filter { if case .text = $0 { true } else { false } }.count, "every text is still one entity")
        #expect(texts.contains { $0.pairs.first(1) == "Left bracket 2" }, "\(texts.compactMap { $0.pairs.first(1) })")
    }

    @Test func aTextThatIsNotAtItsLeftEndGivesItsAlignmentPoint() throws {
        let entities = DXFPairs(try sheet(SheetFixtures.block(100, 50, 30)).dxf()).section("ENTITIES").filter { $0.kind == "TEXT" }
        let centred = try #require(entities.first { $0.pairs.first(1) == "100" }, "the width")
        #expect(centred.pairs.first(72) == "1" && centred.pairs.number(11) == centred.pairs.number(10) && centred.pairs.number(21) == centred.pairs.number(20))
        let right = try #require(entities.first { $0.pairs.first(1) == "30" }, "the height, written left of its line")
        #expect(right.pairs.first(72) == "2")
    }

    @Test func theDxfHasItsSectionsInOrderAndEndsWithEof() throws {
        let text = try sheet(SheetFixtures.block(100, 50, 30)).dxf()
        let pairs = DXFPairs(text).pairs
        let names = pairs.indices.compactMap { index in index > 0 && pairs[index].code == 2 && pairs[index - 1].value == "SECTION" ? pairs[index].value : nil }
        #expect(names == ["HEADER", "TABLES", "ENTITIES"])
        #expect(text.hasSuffix("0\nEOF\n"))
    }

    @Test func thePdfIsOnePageOfThePaperAndCarriesTheWrittenTexts() throws {
        let sheet = try sheet(SheetFixtures.block(100, 50, 30, holes: [(50, 25, 3.3)]), title: "bracket")
        let document = try #require(PDFDocument(data: try sheet.pdf()), "not a PDF")
        #expect(document.pageCount == 1)
        let page = try #require(document.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        #expect(abs(box.width - 297 / 25.4 * 72) < 0.01 && abs(box.height - 210 / 25.4 * 72) < 0.01, "\(box)")
        let text = try #require(page.string)
        for written in ["bracket", "100", "30", "50", "Ø6.6", "1:1", "Scale", "2023-11-14"] { #expect(text.contains(written), "\(written) is not in the PDF: \(text)") }
    }

    /// A grey bitmap of `pixels` to the millimetre, its first row the top of the paper.
    private func bitmap(of image: CGImage, pixels: Int) throws -> [UInt8] {
        let width = 297 * pixels, height = 210 * pixels
        var bytes = [UInt8](repeating: 255, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drawn)
        return bytes
    }

    private func bitmap(ofPdf data: Data, pixels: Int) throws -> [UInt8] {
        let provider = try #require(CGDataProvider(data: data as CFData))
        let page = try #require(CGPDFDocument(provider)?.page(at: 1))
        let width = 297 * pixels, height = 210 * pixels
        var bytes = [UInt8](repeating: 255, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.scaleBy(x: Double(width) / page.getBoxRect(.mediaBox).width, y: Double(height) / page.getBoxRect(.mediaBox).height)
            context.drawPDFPage(page)
            return true
        }
        #expect(drawn)
        return bytes
    }

    @Test func thePdfDrawsTheFrameAndLeavesTheMarginWhite() throws {
        let sheet = try sheet(SheetFixtures.block(100, 50, 30))
        let pixels = 4
        let bytes = try bitmap(ofPdf: try sheet.pdf(), pixels: pixels)
        // The bitmap's first row is the top of the paper. The frame's left side is at x = 10 mm, the margin outside it at 5 mm.
        func pixel(_ x: Double, _ y: Double) -> UInt8 { bytes[Int((210 - y) * Double(pixels)) * 297 * pixels + Int(x * Double(pixels))] }
        #expect(pixel(10, 105) < 100, "the frame is drawn")
        #expect(pixel(5, 105) == 255, "the margin is white")
    }

    @Test func theImageIsTheSheetOnWhitePaperDrawnAsThePdfIs() throws {
        let sheet = try sheet(SheetFixtures.block(100, 50, 30, holes: [(50, 25, 3.3)]), title: "Кронштейн")
        let image = try sheet.image(width: 1188)
        #expect(image.width == 1188 && image.height == 840, "four pixels to the millimetre: \(image.width) x \(image.height)")
        let seen = try bitmap(of: image, pixels: 4)
        func pixel(_ x: Double, _ y: Double) -> UInt8 { seen[Int((210 - y) * 4) * 1188 + Int(x * 4)] }
        #expect(pixel(10, 105) < 100 && pixel(5, 105) == 255, "the frame is drawn and the margin is white")
        // What the PDF holds, drawn into the same bitmap, differs only where the edge of a line is smoothed a little otherwise.
        let written = try bitmap(ofPdf: try sheet.pdf(), pixels: 4)
        let differing = zip(seen, written).filter { abs(Int($0) - Int($1)) > 96 }.count
        let dark = seen.filter { $0 < 128 }.count
        #expect(dark > 3000, "the drawing is there: \(dark) dark pixels")
        #expect(differing * 100 < dark, "\(differing) pixels differ of \(dark) dark ones")
    }

    @Test func anImageOfNoWidthOrOfOneBeyondTheLimitIsRefused() throws {
        let sheet = try sheet(SheetFixtures.block(100, 50, 30))
        #expect(throws: CADSheetError.imageFailed) { try sheet.image(width: 0) }
        #expect(throws: CADSheetError.imageFailed) { try sheet.image(width: -5) }
        #expect(throws: CADSheetError.imageFailed) { try sheet.image(width: CADSheet.maxImageWidth + 1) }
        #expect(try sheet.image(width: 1).height == 1, "a pixel of a sheet is still a picture")
    }

    @Test func aSheetIsWrittenInTheFormatAskedForAndTheBytesAreTheWritersOwn() throws {
        let sheet = try sheet(SheetFixtures.block(100, 50, 30))
        #expect(CADSheet.Format.allCases.map(\.rawValue) == ["pdf", "svg", "dxf"])
        #expect(try sheet.data(as: .svg) == Data(sheet.svg().utf8))
        #expect(try sheet.data(as: .dxf) == Data(sheet.dxf().utf8))
        #expect(try sheet.data(as: .pdf).starts(with: Data("%PDF-".utf8)))
    }
}
