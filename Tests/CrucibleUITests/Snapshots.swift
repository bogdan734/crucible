import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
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

/// Draws a SwiftUI view in a window that is never shown, so that the AppKit controls under it (fields, forms) are drawn too;
/// `ImageRenderer` leaves them blank. Written as PNG when CRUCIBLE_SNAPSHOT_DIR is set.
@MainActor func hostedSnapshot<Content: View>(_ content: Content, size: CGSize, name: String) throws -> NSBitmapImageRep {
    let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    // State set when a view appears (the text of a field) lands on the next turn of the run loop, and what that state changes
    // (a canvas refitted to its sketch) is drawn on the turn after it.
    for _ in 0..<2 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
    }
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw SnapshotError.noBitmap }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    if let directory = ProcessInfo.processInfo.environment["CRUCIBLE_SNAPSHOT_DIR"] {
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: directory).appending(path: "\(name).png"))
    }
    return bitmap
}

enum SnapshotError: Error { case noBitmap }

extension NSBitmapImageRep {
    /// How many pixels are dark, which a picture of text on white has and a blank one does not.
    var darkPixels: Int {
        var count = 0
        for y in 0..<pixelsHigh {
            for x in 0..<pixelsWide where (colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.5 { count += 1 }
        }
        return count
    }
}
