import CrucibleWorld
import Foundation
import Testing

@testable import CrucibleUI

/// The world view of a project: when it has a picture, how the ground of the place is read and told about, and what a drag and a zoom
/// do to the eye.
@MainActor @Suite struct WorldModeModelTests {
    private static let degree = Double.pi / 180
    private let place = WorldSite(
        latitude: 45.84 * degree, longitude: 28.65 * degree, height: 120, date: Date(timeIntervalSince1970: 1_700_000_000), weather: WorldWeather.presets[0])

    /// A tile of 120 m flat ground under 45–46° N, 28–29° E.
    private nonisolated static let terrain = WorldTerrain(tiles: [
        WorldElevationTile(north: 46, west: 28, rowStep: 1 / 36, columnStep: 1 / 36, width: 36, height: 36, samples: [Float](repeating: 120, count: 36 * 36))
    ])

    /// Counts how many times the ground was read.
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func add() { lock.withLock { count += 1 } }
    }

    private nonisolated static func loader(_ reads: Reads = Reads(), pause: TimeInterval = 0) -> WorldModeModel.Loader {
        { site in
            reads.add()
            Thread.sleep(forTimeInterval: pause)
            return try WorldHeightfield(terrain: terrain, latitude: site.latitude, longitude: site.longitude, span: 30_000, cells: 16)
        }
    }

    @Test func aPlaceIsGivenItsGroundAndThenThereIsAPictureOfIt() async throws {
        let model = WorldModeModel(load: Self.loader())
        model.isOn = true
        await model.refresh(site: place)
        #expect(model.status == .ready)
        let frame = try #require(model.frame)
        #expect(frame.field != nil && abs(frame.groundAtPlace - 120) < 0.01)
        // The eye circles a point 2 m over the ground and sees the Sun where the date puts it.
        #expect(abs(model.camera.target.z - 122) < 0.01)
        #expect(frame.view.sun == WorldCamera.sunDirection(at: place))
    }

    @Test func thereIsNoPictureWhileTheWorldIsOffOrTheProjectHasNoPlace() async {
        let model = WorldModeModel(load: Self.loader())
        await model.refresh(site: place)
        #expect(model.frame == nil, "off")
        model.isOn = true
        #expect(model.frame != nil)
        await model.refresh(site: nil)
        #expect(model.status == .noPlace && model.frame == nil)
    }

    @Test func aPlaceWithoutATileIsToldSoAndStillGetsTheGlobe() async throws {
        let model = WorldModeModel(load: { _ in throw WorldTerrain.Problem.noTile(latitude: 45, longitude: 28) })
        model.isOn = true
        await model.refresh(site: place)
        guard case .noGround(let why) = model.status else { Issue.record("status \(model.status)"); return }
        #expect(why.contains("N45 E028"), "\(why)")
        let frame = try #require(model.frame)
        #expect(frame.field == nil && frame.groundAtPlace == 0)
        // The eye is over the sea's level, where there is no ground to tell it otherwise.
        #expect(model.camera.target.z == 2)
    }

    @Test func aFolderThatCannotBeReadIsToldWithItsReason() async {
        let model = WorldModeModel(load: { _ in throw WorldTerrain.Problem.file("no such folder") })
        await model.refresh(site: place)
        #expect(model.status == .noGround("Не читаются тайлы рельефа: no such folder"))
    }

    @Test func theGroundIsReadOnceForAPlaceAndAgainWhenThePlaceMovesOrIsAskedAgain() async {
        let reads = Reads()
        let model = WorldModeModel(load: Self.loader(reads))
        await model.refresh(site: place)
        var later = place
        later.date += 3600
        await model.refresh(site: later)
        #expect(reads.value == 1, "the same place at another hour has the same ground")
        #expect(model.site == later)
        var elsewhere = place
        elsewhere.latitude -= 0.001
        await model.refresh(site: elsewhere)
        #expect(reads.value == 2)
        await model.reload()
        #expect(reads.value == 3)
    }

    @Test func aGroundThatArrivesForAPlaceTheProjectHasLeftIsDropped() async throws {
        let model = WorldModeModel(load: Self.loader(pause: 0.3))
        let first = Task { await model.refresh(site: place) }
        await Task.yield()
        var elsewhere = place
        elsewhere.latitude -= 0.002
        await model.refresh(site: elsewhere)
        await first.value
        model.isOn = true
        #expect(model.status == .ready)
        let field = try #require(model.frame?.field)
        #expect(field.latitude == elsewhere.latitude)
    }

    @Test func selectingACameraPutsTheEyeWhereThatCameraStandsAndBumpsTheRevision() async {
        let model = WorldModeModel(load: Self.loader())
        await model.refresh(site: place)
        let before = model.revision
        model.select(.fromOrbit)
        #expect(model.camera.mode == .fromOrbit && model.revision == before + 1)
        model.select(.overPlace)
        #expect(model.camera.mode == .overPlace && abs(model.camera.target.z - 122) < 0.01)
    }

    @Test func aDragTurnsTheEyeAndAZoomMovesItInOrOut() {
        let model = WorldModeModel(load: Self.loader())
        let (yaw, distance, revision) = (model.camera.yaw, model.camera.distance, model.revision)
        model.orbit(dx: 10, dy: 0)
        #expect(abs(model.camera.yaw - (yaw - 0.08)) < 1e-12)
        model.zoom(factor: 0.5)
        #expect(model.camera.distance == distance / 2)
        // A gesture asks for its own picture: it does not make the window build its views again.
        #expect(model.revision == revision)
    }

    @Test func theSettingsSayWhichTilesAreInTheFolderAndTheControlSaysHowTheGroundWasRead() {
        #expect(WorldSettings.summary(of: []) == "В папке нет тайлов")
        #expect(WorldSettings.summary(of: [(46, 6), (-17, -69)]) == "Тайлов в папке: 2 (N46 E006, S17 W069)")
        #expect(WorldModeControl.text(for: .loading) == "Читаю рельеф…")
        #expect(WorldModeControl.text(for: .noGround("Нет тайла")) == "Нет тайла. Показаны Земля и небо")
        #expect(WorldModeControl.text(for: .noPlace) == "В проекте нет места в мире")
    }
}
