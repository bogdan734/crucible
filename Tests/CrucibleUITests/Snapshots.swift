import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@testable import CrucibleUI

/// Writes an off-screen render as PNG when CRUCIBLE_SNAPSHOT_DIR is set, so a person can look at it.
func dumpSnapshot(_ image: RenderedImage, name: String) {
    guard let directory = ProcessInfo.processInfo.environment["CRUCIBLE_SNAPSHOT_DIR"],
        let provider = CGDataProvider(data: Data(image.bgra) as CFData),
        let cgImage = CGImage(
            width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
        let destination = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: directory).appendingPathComponent("\(name).png") as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(destination, cgImage, nil)
    CGImageDestinationFinalize(destination)
}
