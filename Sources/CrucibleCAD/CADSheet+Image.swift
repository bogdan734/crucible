import CoreGraphics
import Foundation

extension CADSheet {
    /// The widest picture of a sheet: 8192 pixels across take about 190 MB, more than a person needs to look at a drawing.
    public static let maxImageWidth = 8192

    /// The sheet as a picture `width` pixels across, black on white paper, drawn the way the PDF is: what a person looks at
    /// before writing the file.
    public func image(width: Int) throws -> CGImage {
        let height = Int((Double(width) * paper.size.y / paper.size.x).rounded())
        guard (1...Self.maxImageWidth).contains(width),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CADSheetError.imageFailed }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: Double(width) / paper.size.x, y: Double(height) / paper.size.y)
        draw(in: context)
        guard let image = context.makeImage() else { throw CADSheetError.imageFailed }
        return image
    }
}
