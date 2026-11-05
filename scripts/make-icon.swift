// Draws Crucible's app icon at every size an .icns needs: a sphere in a stream of flow lines, cold on the left
// where the air arrives and warm on the right, on a dark squircle like the viewport. The lines are the streamlines of
// potential flow around the sphere, so they bend the way the real ones do.
//
// usage: swift scripts/make-icon.swift <folder.iconset>   (then: iconutil -c icns <folder.iconset>)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, alpha])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

/// Apple's icon outline is a superellipse, which a rounded rectangle only imitates.
func squircle(in rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let steps = 360
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let point = CGPoint(
            x: rect.midX + rect.width / 2 * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n),
            y: rect.midY + rect.height / 2 * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n))
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

/// One streamline of the flow around a circle of radius `radius`, coming from the left at `offset` above the axis:
/// u = 1 - r²(x² - y²)/(x² + y²)², v = -2 r² x y/(x² + y²)², followed in steps of fixed length.
func streamline(offset: CGFloat, radius r: CGFloat) -> [CGPoint] {
    func direction(_ p: CGPoint) -> CGPoint {
        let d2 = p.x * p.x + p.y * p.y
        let u = 1 - r * r * (p.x * p.x - p.y * p.y) / (d2 * d2)
        let v = -2 * r * r * p.x * p.y / (d2 * d2)
        let length = (u * u + v * v).squareRoot()
        return CGPoint(x: u / length, y: v / length)
    }
    // Just past the edges of the body, which clips them: a path that runs far off the canvas makes Core Graphics
    // draw its shadow in tiles, with seams.
    var p = CGPoint(x: -470, y: offset)
    var points = [p]
    let step: CGFloat = 5
    while p.x < 470 {
        let k1 = direction(p)
        let k2 = direction(CGPoint(x: p.x + step / 2 * k1.x, y: p.y + step / 2 * k1.y))
        let k3 = direction(CGPoint(x: p.x + step / 2 * k2.x, y: p.y + step / 2 * k2.y))
        let k4 = direction(CGPoint(x: p.x + step * k3.x, y: p.y + step * k3.y))
        p = CGPoint(
            x: p.x + step / 6 * (k1.x + 2 * k2.x + 2 * k3.x + k4.x), y: p.y + step / 6 * (k1.y + 2 * k2.y + 2 * k3.y + k4.y))
        points.append(p)
    }
    return points
}

/// The icon on a 1024 × 1024 canvas, the body 824 wide as in Apple's template, scaled to `pixels`.
func render(pixels: Int) -> CGImage {
    let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(pixels) / 1024
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: k, y: k)

    let body = squircle(in: CGRect(x: 100, y: 100, width: 824, height: 824))
    // Shadow offsets and blurs are not scaled by the transformation matrix.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16 * k), blur: 34 * k, color: color(0x000000, 0.55))
    ctx.addPath(body)
    ctx.setFillColor(color(0x101A2E))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()

    // Ground: deep blue above, near black below, and the heat of the wake as a warm glow on the right.
    ctx.drawLinearGradient(
        gradient([(0, color(0x0A1020)), (0.55, color(0x14213C)), (1, color(0x1F3258))]),
        start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    let wake = CGPoint(x: 790, y: 512)
    // Added to the ground, so that amber on blue glows instead of going brown.
    ctx.setBlendMode(.plusLighter)
    ctx.drawRadialGradient(
        gradient([(0, color(0xFF7A1A, 0.46)), (0.45, color(0xFF7A1A, 0.16)), (1, color(0xFF7A1A, 0))]),
        startCenter: wake, startRadius: 0, endCenter: wake, endRadius: 400, options: [])
    ctx.setBlendMode(.normal)

    // Flow lines: thick and bright next to the sphere, thin and faint far away.
    let centre = CGPoint(x: 470, y: 512)
    let radius: CGFloat = 150
    let lines: [(offset: CGFloat, width: CGFloat, alpha: CGFloat)] = [
        (-300, 9, 0.35), (-225, 12, 0.5), (-150, 15, 0.75), (-85, 19, 0.95),
        (85, 19, 0.95), (150, 15, 0.75), (225, 12, 0.5), (300, 9, 0.35),
    ]
    let flow = gradient([(0, color(0x4FC8FF)), (0.45, color(0x7FE0FF)), (0.62, color(0xFFD08A)), (1, color(0xFF8F2E))])
    for line in lines {
        let path = CGMutablePath()
        let points = streamline(offset: line.offset, radius: radius).map { CGPoint(x: centre.x + $0.x, y: centre.y + $0.y) }
        path.addLines(between: points)
        ctx.saveGState()
        ctx.setAlpha(line.alpha)
        // A halo first, then the gradient over it: a stroke cannot take a gradient, so the stroke becomes a clip.
        ctx.setShadow(offset: .zero, blur: 22 * k, color: color(0x4FC8FF, 0.9))
        ctx.addPath(path)
        ctx.setLineWidth(line.width)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(color(0x8FDFFF))
        ctx.strokePath()
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.addPath(path)
        ctx.setLineWidth(line.width)
        ctx.setLineCap(.round)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        ctx.drawLinearGradient(
            flow, start: CGPoint(x: 120, y: 0), end: CGPoint(x: 904, y: 0),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    // The sphere: lit from the upper left, with a cool glow where it meets the stream.
    ctx.drawRadialGradient(
        gradient([(0, color(0x7FB0FF, 0.30)), (1, color(0x7FB0FF, 0))]),
        startCenter: centre, startRadius: radius * 0.9, endCenter: centre, endRadius: radius * 1.6, options: [])
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 26 * k, color: color(0x000000, 0.6))
    ctx.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    ctx.setFillColor(color(0x3A4B80))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    ctx.clip()
    let light = CGPoint(x: centre.x - radius * 0.38, y: centre.y + radius * 0.42)
    ctx.drawRadialGradient(
        gradient([(0, color(0xF4F8FF)), (0.28, color(0xB5C7F2)), (0.62, color(0x5F76B8)), (1, color(0x23305F))]),
        startCenter: light, startRadius: 0, endCenter: light, endRadius: radius * 1.55, options: [.drawsAfterEndLocation])
    ctx.restoreGState()

    // Sheen along the top and a hairline at the edge, as on the system's own icons.
    ctx.drawLinearGradient(
        gradient([(0, color(0xFFFFFF, 0.13)), (1, color(0xFFFFFF, 0))]),
        start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 640), options: [])
    ctx.addPath(body)
    ctx.setLineWidth(5)
    ctx.setStrokeColor(color(0xFFFFFF, 0.16))
    ctx.strokePath()
    ctx.restoreGState()
    return ctx.makeImage()!
}

func write(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        FileHandle.standardError.write(Data("cannot write \(url.path)\n".utf8))
        exit(1)
    }
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift scripts/make-icon.swift <folder.iconset>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for (name, pixels) in [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128),
    ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024),
] {
    write(render(pixels: pixels), to: folder.appendingPathComponent(name + ".png"))
}
