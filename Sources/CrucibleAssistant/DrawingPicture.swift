import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A drawing or a photo the person gives the model to look at, made from a file: an image shrunk to what Claude reads, or the pages of a
/// PDF drawn at that size. The result is opaque, on white, so that line art on a clear ground is not read as black on black.
public enum DrawingPicture {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// The longest side of a picture as it goes, in pixels: Claude shrinks larger ones itself, so sending more only costs time.
    public static let longestSide = 1568
    /// Pages of a PDF taken, from the first.
    public static let defaultPages = 4
    /// A picture whose PNG is larger goes as JPEG: Claude reads at most 5 MB of an image.
    private static let largestPNG = 4_500_000

    /// The pictures `file` makes: one for an image, one for each of the first `pages` pages of a PDF.
    public static func images(from file: URL, pages: Int = defaultPages) throws(Problem) -> [ChatImage] {
        let name = file.lastPathComponent
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw Problem(description: "\(name): файл не открывается") }
        if file.pathExtension.lowercased() == "pdf" { return try pdfPages(of: file, count: pages) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longestSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0,
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Problem(description: "\(name): это не картинка и не PDF") }
        return [try encoded(try onWhite(image, name: name), name: name)]
    }

    private static func pdfPages(of file: URL, count: Int) throws(Problem) -> [ChatImage] {
        let name = file.lastPathComponent
        guard let document = CGPDFDocument(file as CFURL), document.numberOfPages > 0 else { throw Problem(description: "\(name): в PDF нет страниц") }
        var images: [ChatImage] = []
        for number in 1...min(max(count, 1), document.numberOfPages) {
            guard let page = document.page(at: number) else { throw Problem(description: "\(name): страница \(number) не читается") }
            let box = page.getBoxRect(.cropBox)
            let turned = page.rotationAngle % 180 != 0
            let (width, height) = turned ? (box.height, box.width) : (box.width, box.height)
            let scale = Double(longestSide) / max(width, height)
            let size = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
            let context = try whiteContext(Int(size.width), Int(size.height), name: name)
            // The page's own turn and origin come from its transform, which does not enlarge a page: the context is scaled for that.
            context.scaleBy(x: scale, y: scale)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(x: 0, y: 0, width: width, height: height), rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            guard let image = context.makeImage() else { throw Problem(description: "\(name): страница \(number) не нарисовалась") }
            images.append(try encoded(image, name: name))
        }
        return images
    }

    private static func whiteContext(_ width: Int, _ height: Int, name: String) throws(Problem) -> CGContext {
        guard width > 0, height > 0,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Problem(description: "\(name): картинка нулевого размера") }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private static func onWhite(_ image: CGImage, name: String) throws(Problem) -> CGImage {
        let context = try whiteContext(image.width, image.height, name: name)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flat = context.makeImage() else { throw Problem(description: "\(name): картинка не обработалась") }
        return flat
    }

    private static func encoded(_ image: CGImage, name: String) throws(Problem) -> ChatImage {
        let png = try data(of: image, as: .png, name: name)
        if png.count <= largestPNG { return ChatImage(mediaType: "image/png", data: png) }
        return ChatImage(mediaType: "image/jpeg", data: try data(of: image, as: .jpeg, name: name))
    }

    private static func data(of image: CGImage, as type: UTType, name: String) throws(Problem) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw Problem(description: "\(name): картинка не записалась")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Problem(description: "\(name): картинка не записалась") }
        return data as Data
    }
}
