import CrucibleGPU
import CrucibleWorld
import Metal
import simd

/// How the world round a place is seen: the eye and where it looks in the place's frame (x east, y north, z up, m), the Sun's
/// direction there, and how bright a picture its light makes.
struct WorldView: Equatable, Sendable {
    var eye: SIMD3<Double>
    var forward: SIMD3<Double>
    /// Roughly up; squared to `forward` when drawn.
    var up: SIMD3<Double> = [0, 0, 1]
    /// rad across the picture's height.
    var fieldOfView = 0.7
    var sun: SIMD3<Double>
    /// What the light per unit of the Sun's is multiplied by before it is mapped to the screen's range.
    var exposure = 12.0
}

/// Draws the world round a place (`WorldRenderMSL`): the ground of a height field, the Earth beyond it, the sky and the Sun.
@MainActor
final class WorldRenderer {
    private struct Uniforms {
        var eye: SIMD4<Float>
        var right: SIMD4<Float>
        var up: SIMD4<Float>
        var forward: SIMD4<Float>
        var sun: SIMD4<Float>
        var field: SIMD4<Float>
        var range: SIMD4<Float>
        var ambient: SIMD4<Float>
    }

    /// The Sun's disc, 0.2666° in radius.
    private static let sunRadius = 0.004653
    /// The ground's albedo off the field, where nothing says what covers it.
    private static let groundAlbedo: Float = 0.12
    /// The share of sunlight across the cosine of the Sun's angle to the vertical and down the square root of the height's share of
    /// the air, as `WorldRenderMSL.sunlight` reads it.
    private static let tableSize = (across: 256, down: 64)

    private let context: GPUContext
    private let colorFormat: MTLPixelFormat
    private let pipeline: any MTLRenderPipelineState
    private let shares: any MTLTexture
    private var heights: any MTLTexture
    private var peaks: any MTLTexture
    private var field: WorldHeightfield?
    private var ambient: (sun: SIMD3<Double>, light: SIMD3<Double>)?

    init(context: GPUContext, colorFormat: MTLPixelFormat, depthFormat: MTLPixelFormat = .invalid, sampleCount: Int = 1) throws {
        self.context = context
        self.colorFormat = colorFormat
        let library = try context.library(source: WorldRenderMSL.source)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "world_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "world_fragment")
        descriptor.colorAttachments[0].pixelFormat = colorFormat
        descriptor.depthAttachmentPixelFormat = depthFormat
        descriptor.rasterSampleCount = sampleCount
        pipeline = try context.device.makeRenderPipelineState(descriptor: descriptor)
        shares = try Self.texture(context.device, .rgba32Float, Self.tableSize.across, Self.tableSize.down, levels: 1)
        shares.replace(
            region: MTLRegionMake2D(0, 0, Self.tableSize.across, Self.tableSize.down), mipmapLevel: 0, withBytes: Self.table,
            bytesPerRow: Self.tableSize.across * MemoryLayout<SIMD4<Float>>.stride)
        heights = try Self.texture(context.device, .r32Float, 1, 1, levels: 1)
        peaks = try Self.texture(context.device, .r32Float, 1, 1, levels: 1)
    }

    /// The share of sunlight at each height and angle of the Sun, from `WorldSky`.
    private static let table: [SIMD4<Float>] = {
        var values: [SIMD4<Float>] = []
        for row in 0..<tableSize.down {
            let share = Double(row) / Double(tableSize.down - 1), height = share * share * (WorldSky.topRadius - WorldSky.groundRadius)
            for column in 0..<tableSize.across {
                let cosine = Double(column) / Double(tableSize.across - 1) * 2 - 1
                let light = WorldSky.transmittance(height: height, toward: SIMD3((1 - cosine * cosine).squareRoot(), 0, cosine), steps: 48)
                values.append(SIMD4(Float(light.x), Float(light.y), Float(light.z), 1))
            }
        }
        return values
    }()

    private static func texture(_ device: any MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int, levels: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: levels > 1)
        descriptor.mipmapLevelCount = levels
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw GPUError.noDevice }
        return texture
    }

    /// The ground to draw, or none: then only the Earth's sphere and the sky.
    func update(_ field: WorldHeightfield?) throws {
        self.field = field
        guard let field else { return }
        let side = field.cells + 1
        heights = try Self.texture(context.device, .r32Float, side, side, levels: 1)
        heights.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: field.heights, bytesPerRow: side * 4)
        peaks = try Self.texture(context.device, .r32Float, field.cells, field.cells, levels: field.levels.count)
        for (level, values) in field.levels.enumerated() {
            let wide = field.cells >> level
            peaks.replace(region: MTLRegionMake2D(0, 0, wide, wide), mipmapLevel: level, withBytes: values, bytesPerRow: wide * 4)
        }
    }

    /// The light the sky sheds on level ground with the Sun along `sun`: its radiance over the upper half, each direction weighed
    /// by its height's sine, in 6 heights by 12 bearings.
    private func skylight(_ sun: SIMD3<Double>) -> SIMD3<Double> {
        if let ambient, ambient.sun == sun { return ambient.light }
        var light = SIMD3<Double>.zero
        let (rings, bearings) = (6, 12)
        for ring in 0..<rings {
            let elevation = (Double(ring) + 0.5) / Double(rings) * .pi / 2
            let band = 2 * Double.pi / Double(bearings) * (Double.pi / 2 / Double(rings)) * cos(elevation) * sin(elevation)
            for bearing in 0..<bearings {
                let azimuth = (Double(bearing) + 0.5) / Double(bearings) * 2 * .pi
                let view = SIMD3(cos(elevation) * cos(azimuth), cos(elevation) * sin(azimuth), sin(elevation))
                light += WorldSky.radiance(view: view, sun: sun, height: 0, steps: 16, sunSteps: 8) * band
            }
        }
        ambient = (sun, light)
        return light
    }

    /// Draws the world over the whole target, `size` pixels; the caller ends the encoder.
    func encode(_ encoder: any MTLRenderCommandEncoder, view: WorldView, size: SIMD2<Float>) {
        let forward = simd_normalize(view.forward), right = simd_normalize(simd_cross(forward, view.up)), up = simd_cross(right, forward)
        let tangent = tan(view.fieldOfView / 2), aspect = Double(size.x / max(size.y, 1))
        func float(_ v: SIMD3<Double>, _ w: Double = 0) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(w)) }
        var fieldValues = SIMD4<Float>.zero, range = SIMD4<Float>(0, 0, Self.groundAlbedo, 0)
        if let field {
            fieldValues = SIMD4(Float(field.span), Float(field.cells), Float(field.levels.count), 1)
            let side = field.cells + 1
            // The ground off the field stands at the mean height of the field's edge.
            var edge: Float = 0
            for index in 0..<side {
                let south = field.heights[index], north = field.heights[(side - 1) * side + index]
                let west = field.heights[index * side], east = field.heights[index * side + side - 1]
                edge += (south + north + west + east) / Float(4 * side)
            }
            range = SIMD4(field.heights.min() ?? 0, field.heights.max() ?? 0, Self.groundAlbedo, edge)
        }
        var uniforms = Uniforms(
            eye: float(view.eye, view.exposure), right: float(right * tangent * aspect), up: float(up * tangent), forward: float(forward),
            sun: float(simd_normalize(view.sun), cos(Self.sunRadius)), field: fieldValues, range: range, ambient: float(skylight(simd_normalize(view.sun))))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(heights, index: 0)
        encoder.setFragmentTexture(peaks, index: 1)
        encoder.setFragmentTexture(shares, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// The world drawn off screen, `width` by `height` pixels: what tests look at.
    func snapshot(view: WorldView, width: Int, height: Int) -> RenderedImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: colorFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let target = context.device.makeTexture(descriptor: descriptor), let commands = context.queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(encoder, view: view, size: [Float(width), Float(height)])
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return RenderedImage(width: width, height: height, bgra: bytes)
    }
}
