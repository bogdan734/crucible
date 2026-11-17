import CrucibleGPU
import CrucibleWorld
import Foundation
import Testing
import simd

@testable import CrucibleUI

/// The world round a place drawn off screen: the sky against the WorldSky it comes from, the horizon dipping with height, a mountain
/// against the sky and its shadow, and the globe from far away. Set CRUCIBLE_SNAPSHOT_DIR to keep the images.
@MainActor @Suite(.serialized) struct WorldRenderTests {
    private let width = 320
    private let height = 200
    private let context: GPUContext
    private let degree = Double.pi / 180

    init() throws { context = try GPUContext() }

    private func renderer(_ field: WorldHeightfield? = nil) throws -> WorldRenderer {
        let renderer = try WorldRenderer(context: context, colorFormat: .bgra8Unorm)
        try renderer.update(field)
        return renderer
    }

    private func luminance(_ image: RenderedImage, _ x: Int, _ y: Int) -> Int {
        let p = image.pixel(x, y)
        return (p.r * 3 + p.g * 6 + p.b) / 10
    }

    /// Ground at 400 m with a cone 2 km high 6 km north of 46.5° N 6.5° E, 20 km a side in 256 cells.
    private func mountain() throws -> WorldHeightfield {
        let side = 360, step = 1.0 / Double(side)
        let samples: [Float] = (0..<side * side).map { index in
            let north = (47 - Double(index / side) * step - 46.5) * 111_000, east = (6 + Double(index % side) * step - 6.5) * 76_400
            return Float(400 + max(0, 2000 - 0.6 * ((north - 6000) * (north - 6000) + east * east).squareRoot()))
        }
        let terrain = WorldTerrain(tiles: [WorldElevationTile(north: 47, west: 6, rowStep: step, columnStep: step, width: side, height: side, samples: samples)])
        return try WorldHeightfield(terrain: terrain, latitude: 46.5 * degree, longitude: 6.5 * degree, span: 20_000, cells: 256)
    }

    @Test func theSkyIsWhatWorldSkyGives() throws {
        // Straight up from the ground with the Sun 45° up: the pixel is WorldSky's light, exposed and mapped as the shader maps it.
        let sun = simd_normalize(SIMD3(1.0, 0, 1))
        let image = try #require(try renderer().snapshot(view: WorldView(eye: [0, 0, 2], forward: [0, 0, 1], up: [0, 1, 0], sun: sun), width: width, height: height))
        dumpSnapshot(image, name: "world-zenith")
        func expected(_ view: SIMD3<Double>) -> [Int] {
            let light = WorldSky.radiance(view: view, sun: sun, height: 2)
            return (0..<3).map { Int((255 * pow(1 - Foundation.exp(-light[$0] * 12), 1 / 2.2)).rounded()) }
        }
        let found = image.pixel(width / 2, height / 2), up = expected([0, 0, 1])
        #expect(abs(found.r - up[0]) <= 3 && abs(found.g - up[1]) <= 3 && abs(found.b - up[2]) <= 3, "\(found) \(up)")
        // 8° from the Sun, where the aerosol's forward scattering gives much of the light.
        let near = simd_normalize(SIMD3(cos(53 * degree), 0, sin(53 * degree)))
        let aureole = try #require(try renderer().snapshot(view: WorldView(eye: [0, 0, 2], forward: near, sun: sun), width: width, height: height))
        let glow = aureole.pixel(width / 2, height / 2), bright = expected(near)
        #expect(abs(glow.r - bright[0]) <= 3 && abs(glow.g - bright[1]) <= 3 && abs(glow.b - bright[2]) <= 3, "\(glow) \(bright)")
    }

    @Test func theHorizonDipsAsTheEyeRises() throws {
        // Looking level, the sky meets the ground where the Earth's curve puts it: at the middle from 2 m, acos(R / (R + h)) lower
        // from 10 km, 3.2°, which the view's 0.7 rad over 200 rows puts 15 rows down.
        let sun = simd_normalize(SIMD3(1.0, 0, 1)), renderer = try renderer()
        let dip = acos(WorldSky.groundRadius / (WorldSky.groundRadius + 10_000))
        for (eye, expected) in [(2.0, 100.0), (10_000.0, 100 + tan(dip) / tan(0.35) * 100)] {
            let image = try #require(renderer.snapshot(view: WorldView(eye: [0, 0, eye], forward: [0, 1, 0], sun: sun), width: width, height: height))
            dumpSnapshot(image, name: "world-horizon-\(Int(eye))")
            // The horizon is where the brightness falls most from one row to the next.
            let drops = (1..<height).map { luminance(image, width / 2, $0 - 1) - luminance(image, width / 2, $0) }
            let row = try #require(drops.indices.max { drops[$0] < drops[$1] }) + 1
            #expect(abs(Double(row) - expected) <= 2, "\(eye) m: row \(row), expected \(expected)")
            let top = image.pixel(width / 2, 5)
            #expect(top.b > top.r + 30, "\(top)")
        }
    }

    @Test func aMountainStandsAgainstTheSkyAndCastsItsShadow() throws {
        let renderer = try renderer(try mountain())
        // From the valley 8 km south of it, the cone covers the sky above the horizon in the middle, not at the sides.
        let valley = try #require(renderer.snapshot(
            view: WorldView(eye: [0, -2000, 700], forward: [0, 1, 0], sun: simd_normalize(SIMD3(1.0, 0.3, 0.8))), width: width, height: height))
        dumpSnapshot(valley, name: "world-mountain")
        let (slope, sky) = (valley.pixel(width / 2, 70), valley.pixel(10, 70))
        #expect(sky.b > sky.r + 30 && slope.b < slope.r + 15, "slope \(slope), sky \(sky)")
        // The level ground in front is even across the middle, no pixel shading itself or missed; far off, under more air, it is
        // brighter and bluer than near.
        let row = (100...220).map { luminance(valley, $0, 190) }
        #expect((row.max() ?? 0) - (row.min() ?? 0) <= 3, "\(row)")
        // 4 km off (row 120) and 0.9 km (row 190), both on the field: the far ground is bluer by the air before it.
        let (far, near) = (valley.pixel(20, 120), valley.pixel(20, 190))
        #expect(luminance(valley, 20, 120) >= luminance(valley, 20, 190) && far.b - far.r > near.b - near.r + 5, "far \(far), near \(near)")
        // A ray running along a cell's edge from an eye on it, a millionth to the west, still finds the ground.
        let edge = try #require(renderer.snapshot(
            view: WorldView(eye: [0, -2000, 700], forward: [-1e-6, 1, 0], sun: simd_normalize(SIMD3(1.0, 0.3, 0.8))), width: 321, height: height))
        let middle = (159...161).map { luminance(edge, $0, 190) }
        #expect((middle.max() ?? 0) - (middle.min() ?? 0) <= 2, "\(middle)")
        // Seen from straight above with the Sun low in the east, its shadow lies to the west: the level ground 5 km west of the top,
        // past the cone's 3.3 km base and short of the shadow's 7.5 km tip, is darker than as far east, though the sky still lights it.
        let low = simd_normalize(SIMD3(cos(15 * degree), 0, sin(15 * degree)))
        let above = try #require(renderer.snapshot(view: WorldView(eye: [0, 6000, 30_000], forward: [0, 0, -1], up: [0, 1, 0], sun: low), width: width, height: height))
        dumpSnapshot(above, name: "world-shadow")
        // 30 km up the 200 rows span 2 × 30 tan(0.35) = 21.9 km: 5 km is 46 columns.
        let (west, east) = (luminance(above, width / 2 - 46, height / 2), luminance(above, width / 2 + 46, height / 2))
        #expect(Double(west) < 0.8 * Double(east), "west \(west), east \(east)")
        // 60 m over the shadow, with next to no air between, the shade is lit by the sky: a fifth or more of the light the Sun
        // gives the same ground from the west, where nothing shades it.
        let shaded = try #require(renderer.snapshot(view: WorldView(eye: [-5000, 6000, 460], forward: [0, 0, -1], up: [0, 1, 0], sun: low), width: width, height: height))
        let open = try #require(renderer.snapshot(
            view: WorldView(eye: [-5000, 6000, 460], forward: [0, 0, -1], up: [0, 1, 0], sun: SIMD3(-low.x, 0, low.z)), width: width, height: height))
        dumpSnapshot(shaded, name: "world-shade")
        let (dim, full) = (Double(luminance(shaded, width / 2, height / 2)), Double(luminance(open, width / 2, height / 2)))
        #expect(dim > 0.2 * full && dim < 0.8 * full, "shade \(dim), open \(full)")
    }

    @Test func fromFarAwayTheEarthIsAGlobeLitOnTheSunsSide() throws {
        // From 20 000 km over the place, the Sun to the east: a disc asin(R / (R + h)) in radius, 68 rows; bright to the east, dark to
        // the west, black space round it, the air glowing blue in the row and a half beyond its sunlit edge.
        let image = try #require(try renderer().snapshot(
            view: WorldView(eye: [0, 0, 20_000_000], forward: [0, 0, -1], up: [0, 1, 0], sun: simd_normalize(SIMD3(1.0, 0, 0.4))), width: width, height: height))
        dumpSnapshot(image, name: "world-globe")
        func rows(_ radius: Double) -> Double { tan(asin(radius / (WorldSky.groundRadius + 20_000_000))) / tan(0.35) * 100 }
        let radius = rows(WorldSky.groundRadius), air = rows(WorldSky.topRadius)
        let (cx, cy) = (width / 2, height / 2)
        #expect(luminance(image, cx + Int(radius / 2), cy) > 2 * max(luminance(image, cx - Int(radius / 2), cy), 1))
        #expect(luminance(image, cx - Int(0.8 * radius), cy) < 8, "\(image.pixel(cx - Int(0.8 * radius), cy))")
        #expect(luminance(image, 5, 5) == 0 && luminance(image, cx, cy + Int(radius) + 8) == 0)
        // A pixel's centre stands half a pixel past its index.
        let rim = image.pixel(cx + Int(((radius + air) / 2 - 0.5).rounded()), cy)
        #expect(rim.b > rim.r && rim.b > 20, "\(rim)")
    }
}
