import AppKit
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import CrucibleWorld
import Foundation
import MetalKit
import Testing

@testable import CrucibleUI

/// The viewport with the world on, drawn off screen on the real GPU: the sky and the ground over a place, the globe from orbit, and the
/// model standing on the ground when the eye is near it. Set CRUCIBLE_SNAPSHOT_DIR to keep the images.
@MainActor @Suite(.serialized) struct WorldModeViewportTests {
    private let width = 320
    private let height = 200

    /// A place under 45–46° N, 28–29° E at 120 m, near noon on midsummer day.
    private let place: WorldSite = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 10))!
        return WorldSite(latitude: 45.84 * .pi / 180, longitude: 28.65 * .pi / 180, height: 120, date: noon, weather: WorldWeather.presets[0])
    }()

    private func renderer() async throws -> (ViewportRenderer, WorldModeModel) {
        let terrain = WorldTerrain(tiles: [
            WorldElevationTile(north: 46, west: 28, rowStep: 1 / 36, columnStep: 1 / 36, width: 36, height: 36, samples: [Float](repeating: 120, count: 36 * 36))
        ])
        let model = WorldModeModel(load: { site in
            try WorldHeightfield(terrain: terrain, latitude: site.latitude, longitude: site.longitude, span: 30_000, cells: 64)
        })
        model.isOn = true
        await model.refresh(site: place)
        let renderer = try ViewportRenderer(context: try GPUContext(), view: MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height)))
        renderer.world = model
        return (renderer, model)
    }

    @Test func overAPlaceTheSkyIsAboveAndTheGroundBelow() async throws {
        let (renderer, _) = try await renderer()
        let image = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(image, name: "viewport-world-over-place")
        let (sky, ground) = (image.pixel(width / 2, 4), image.pixel(width / 2, height - 4))
        #expect(sky.b > sky.r + 15, "the sky is blue, got \(sky)")
        #expect(ground.g > ground.b && ground.g > 20, "the ground is grass, got \(ground)")
        // The floor grid and the model's background colour (14, 16, 20) are gone.
        #expect(image.pixel(3, 3) != (r: 14, g: 16, b: 20))
    }

    @Test func fromOrbitTheGlobeStandsAgainstTheBlackOfSpace() async throws {
        let (renderer, model) = try await renderer()
        model.select(.fromOrbit)
        let image = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(image, name: "viewport-world-orbit")
        let (centre, corner) = (image.pixel(width / 2, height / 2), image.pixel(3, 3))
        #expect(centre.r + centre.g + centre.b > 90, "the lit Earth, got \(centre)")
        #expect(corner.r + corner.g + corner.b < 40, "space, got \(corner)")
    }

    @Test func aModelStandsOnTheGroundWhenTheEyeIsNearAndIsLeftOutWhenItIsFarOff() async throws {
        let (renderer, model) = try await renderer()
        let scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: nil)
        func pictures() throws -> (with: RenderedImage, without: RenderedImage) {
            renderer.scene = scene
            let with = try #require(renderer.snapshot(width: width, height: height))
            renderer.scene = ViewportScene()
            return (with, try #require(renderer.snapshot(width: width, height: height)))
        }
        func differing(_ a: RenderedImage, _ b: RenderedImage) -> Int {
            (0..<width * height).filter { index in
                let (p, q) = (a.pixel(index % width, index / width), b.pixel(index % width, index / width))
                return abs(p.r - q.r) + abs(p.g - q.g) + abs(p.b - q.b) > 30
            }.count
        }
        model.zoom(factor: 5)
        let far = try pictures()
        #expect(model.camera.distance == 4000 && differing(far.with, far.without) == 0, "4 km off the model is left out")
        model.zoom(factor: 0.001 / 5)
        let near = try pictures()
        dumpSnapshot(near.with, name: "viewport-world-model-near")
        #expect(differing(near.with, near.without) > 300, "5 m off the model stands on the ground")
    }

    private nonisolated static let dem = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("vendor/dem")

    /// The Copernicus tile that holds Lake Geneva stands in `vendor/dem`, outside git; the test needs it.
    @Test(.enabled(
        if: FileManager.default.fileExists(atPath: dem.appendingPathComponent("Copernicus_DSM_COG_10_N46_00_E006_00_DEM.tif").path),
        "the Copernicus DEM tile N46 E006 is not in vendor/dem"))
    func aPlaceOnLakeGenevaIsDrawnWithItsMountainsFromTheFolderOfTiles() async throws {
        // On the lake off Lausanne at noon on midsummer day: 372 m by the published level of the lake, 368 m by the tile (T17.6b).
        var site = place
        (site.latitude, site.longitude, site.height) = (46.45 * .pi / 180, 6.55 * .pi / 180, 372)
        let model = WorldModeModel(load: { site in
            try WorldHeightfield(terrain: WorldTerrain(directory: Self.dem), latitude: site.latitude, longitude: site.longitude, span: WorldModeModel.span, cells: 256)
        })
        model.isOn = true
        await model.refresh(site: site)
        #expect(model.status == .ready)
        let frame = try #require(model.frame)
        let field = try #require(frame.field)
        #expect(abs(frame.groundAtPlace - 368) < 6, "\(frame.groundAtPlace)")
        // The Chablais across the lake stands 2 km above it, and the Jura behind the town a kilometre.
        #expect((field.heights.max() ?? 0) - (field.heights.min() ?? 0) > 1200)
        // From 3 km north of the place, low, looking south over the lake: with the tile's heights, and with the ground flat at the lake's
        // level. The mountains across the lake are what differs.
        func picture(_ model: WorldModeModel, name: String) throws -> RenderedImage {
            for _ in 0..<2 { model.orbit(dx: 0, dy: -35) }
            model.orbit(dx: -(Float.pi / 2 + 2.4) / 0.008, dy: 0)
            model.zoom(factor: 3.75)
            let renderer = try ViewportRenderer(context: try GPUContext(), view: MTKView(frame: CGRect(x: 0, y: 0, width: 640, height: 400)))
            renderer.world = model
            let image = try #require(renderer.snapshot(width: 640, height: 400))
            dumpSnapshot(image, name: name)
            return image
        }
        let flat = WorldTerrain(tiles: [
            WorldElevationTile(north: 47, west: 6, rowStep: 1 / 36, columnStep: 1 / 36, width: 36, height: 36, samples: [Float](repeating: 368, count: 36 * 36))
        ])
        let level = WorldModeModel(load: { site in
            try WorldHeightfield(terrain: flat, latitude: site.latitude, longitude: site.longitude, span: WorldModeModel.span, cells: 256)
        })
        level.isOn = true
        await level.refresh(site: site)
        let (relief, plain) = (try picture(model, name: "viewport-world-lake-geneva"), try picture(level, name: "viewport-world-lake-geneva-flat"))
        let differing = (0..<640 * 400).filter { index in
            let (p, q) = (relief.pixel(index % 640, index / 640), plain.pixel(index % 640, index / 640))
            return abs(p.r - q.r) + abs(p.g - q.g) + abs(p.b - q.b) > 25
        }.count
        #expect(differing > 1500, "\(differing) pixels differ")
    }

    @Test func withTheWorldOnNothingInTheSceneCanBePickedAndTheEyeIsTheWorlds() async throws {
        let (renderer, model) = try await renderer()
        renderer.scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: nil)
        #expect(renderer.showsWorld && renderer.pick(ndc: [0, 0], aspect: 1.6) == nil)
        model.isOn = false
        #expect(!renderer.showsWorld)
    }
}
