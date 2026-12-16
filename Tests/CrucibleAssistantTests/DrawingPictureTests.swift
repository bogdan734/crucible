import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CrucibleAssistant

/// Pictures for the model made from files: images shrunk to what Claude reads and put on white, PDF pages drawn, what cannot be read refused.
@Suite(.serialized) struct DrawingPictureTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drawing-\(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// An image of `width` by `height` with a clear ground and a black bar across its middle, or all noise, as a PNG file.
    private func picture(_ name: String, width: Int, height: Int, noise: Bool = false) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if noise {
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            var random = SystemRandomNumberGenerator()
            for index in 0..<context.bytesPerRow * height { bytes[index] = index % 4 == 3 ? 255 : UInt8.random(in: 0...255, using: &random) }
        } else {
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: height / 2 - 5, width: width, height: 10))
        }
        let url = folder.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// A PDF of `pages` A4 pages (595 by 842 pt), each with a black square from (100, 600) to (200, 700) from the bottom left.
    private func pdf(_ name: String, pages: Int) throws -> URL {
        let url = folder.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 100, y: 600, width: 100, height: 100))
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    /// What a picture says once it is read back: its size and its pixels, red, green and blue, from the top left.
    private func read(_ image: ChatImage) throws -> (width: Int, height: Int, pixel: (Int, Int) -> [Int]) {
        let source = try #require(CGImageSourceCreateWithData(image.data as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let context = try #require(CGContext(
            data: nil, width: decoded.width, height: decoded.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
        // The pixels are copied: the context's own memory goes with the context.
        let stride = context.bytesPerRow
        let bytes = Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: stride * decoded.height))
        return (decoded.width, decoded.height, { x, y in (0..<3).map { Int(bytes[y * stride + x * 4 + $0]) } })
    }

    @Test func aLargePictureIsShrunkToTheLongestSideAndKeepsItsShape() throws {
        let images = try DrawingPicture.images(from: try picture("big.png", width: 3136, height: 2000))
        let image = try #require(images.first)
        let found = try read(image)
        #expect(images.count == 1 && image.mediaType == "image/png")
        #expect(found.width == 1568 && found.height == 1000, "\(found.width) by \(found.height)")
    }

    @Test func aSmallPictureIsKeptAtItsSize() throws {
        let found = try read(try #require(try DrawingPicture.images(from: try picture("small.png", width: 800, height: 600)).first))
        #expect(found.width == 800 && found.height == 600, "\(found.width) by \(found.height)")
    }

    @Test func aClearGroundGoesOnWhiteAndTheLinesStayBlack() throws {
        let found = try read(try #require(try DrawingPicture.images(from: try picture("line.png", width: 400, height: 300)).first))
        #expect(found.pixel(5, 5) == [255, 255, 255], "\(found.pixel(5, 5))")
        #expect(found.pixel(200, 150).allSatisfy { $0 < 30 }, "\(found.pixel(200, 150))")
    }

    @Test func aPDFGivesItsFirstPagesDrawnOnWhite() throws {
        let file = try pdf("sheet.pdf", pages: 5)
        #expect(try DrawingPicture.images(from: file).count == 4, "four pages by default")
        let images = try DrawingPicture.images(from: file, pages: 1)
        let found = try read(try #require(images.first))
        #expect(images.count == 1 && found.height == 1568 && found.width == 1108, "\(found.width) by \(found.height)")
        // The square stands 100 to 200 pt from the left and 600 to 700 pt from the bottom, so 150 pt from the left and 192 pt from the top
        // at its middle; a page is 1568 px for its 842 pt. Four hundred pt from the left the page is white.
        let scale = 1568.0 / 842
        let inside = found.pixel(Int(150 * scale), Int((842 - 650) * scale)), outside = found.pixel(Int(400 * scale), Int((842 - 650) * scale))
        #expect(inside.allSatisfy { $0 < 30 } && outside == [255, 255, 255], "inside \(inside), outside \(outside)")
        #expect(try DrawingPicture.images(from: file, pages: 9).count == 5, "no more pages than the file has")
    }

    @Test func aPictureTooBigForAPNGGoesAsJPEG() throws {
        let image = try #require(try DrawingPicture.images(from: try picture("noise.png", width: 1568, height: 1000, noise: true)).first)
        #expect(image.mediaType == "image/jpeg" && image.data.count < 5_000_000, "\(image.mediaType) \(image.data.count)")
    }

    @Test func aFileThatIsNoPictureOrIsNotThereIsRefusedWithItsName() throws {
        let notes = folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: notes)
        #expect(throws: DrawingPicture.Problem(description: "notes.txt: это не картинка и не PDF")) { try DrawingPicture.images(from: notes) }
        #expect(throws: DrawingPicture.Problem(description: "gone.png: файл не открывается")) {
            try DrawingPicture.images(from: folder.appendingPathComponent("gone.png"))
        }
        let empty = folder.appendingPathComponent("empty.pdf")
        try Data().write(to: empty)
        #expect(throws: DrawingPicture.Problem(description: "empty.pdf: в PDF нет страниц")) { try DrawingPicture.images(from: empty) }
    }
}
