import CrucibleWorld
import Foundation
import Observation

/// The world view of a project that has a place in the world: whether it is on, where the eye stands, and the ground round the place,
/// read from the folder of elevation tiles. With no ground to read, the globe and the sky are drawn without it.
@MainActor @Observable
final class WorldModeModel {
    enum Status: Equatable {
        case noPlace, loading, ready
        /// The ground could not be read, and why.
        case noGround(String)
    }

    /// What the viewport draws while the world is on.
    struct Frame {
        let view: WorldView
        let field: WorldHeightfield?
        /// Changes with the ground, so that a picture knows when to upload a new one.
        let fieldID: Int
        /// m: the ground under the place, where the model stands.
        let groundAtPlace: Double
    }

    typealias Loader = @Sendable (WorldSite) throws -> WorldHeightfield

    /// The setting that holds the folder of tiles; its value is a path.
    nonisolated static let folderKey = "worldTerrainFolder"
    nonisolated static let span = 30_000.0
    nonisolated static let cells = 512

    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Crucible/dem")
    }

    /// The folder the person set, or the usual one.
    nonisolated static var folder: URL {
        UserDefaults.standard.string(forKey: folderKey).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? defaultFolder
    }

    /// The ground round `site` from the tiles in `folder`.
    nonisolated static func ground(of site: WorldSite, in folder: URL) throws(WorldTerrain.Problem) -> WorldHeightfield {
        try WorldHeightfield(terrain: WorldTerrain(directory: folder), latitude: site.latitude, longitude: site.longitude, span: span, cells: cells)
    }

    var isOn = false { didSet { revision += 1 } }
    /// Changes whenever the picture does except by a drag or a zoom, which ask for a new picture themselves: a view that reads it is
    /// drawn again with the change.
    private(set) var revision = 0
    private(set) var camera = WorldCamera.overPlace(ground: 0)
    private(set) var status = Status.noPlace
    private(set) var site: WorldSite?
    private(set) var field: WorldHeightfield?
    private(set) var fieldID = 0
    private let load: Loader
    private var loaded: SIMD2<Double>?

    /// `load` reads the ground of a place; by default from the folder of tiles.
    init(load: @escaping Loader = { site in try WorldModeModel.ground(of: site, in: WorldModeModel.folder) }) {
        self.load = load
    }

    /// The picture as it stands, or none while the world is off or the project has no place.
    var frame: Frame? {
        guard isOn, let site else { return nil }
        let field = field
        let view = camera.view(sun: WorldCamera.sunDirection(at: site)) { east, north in field?.height(east: east, north: north) }
        return Frame(view: view, field: field, fieldID: fieldID, groundAtPlace: groundAtPlace)
    }

    /// Takes the project's place (nil when it has none) and reads its ground when the place is another than the last. The ground is read
    /// off the main thread; if the place changes meanwhile, what was read is dropped.
    func refresh(site: WorldSite?) async {
        self.site = site
        guard let site else {
            loaded = nil
            setField(nil)
            status = .noPlace
            return
        }
        let place = SIMD2(site.latitude, site.longitude)
        guard place != loaded else { return }
        loaded = place
        setField(nil)
        status = .loading
        let load = load
        let result = await Task.detached { Result { try load(site) } }.value
        guard loaded == place else { return }
        switch result {
        case .success(let ground):
            setField(ground)
            status = .ready
        case .failure(let error):
            status = .noGround(Self.describe(error))
        }
    }

    /// Reads the ground of the place again, as after tiles have been put into the folder.
    func reload() async {
        loaded = nil
        await refresh(site: site)
    }

    func select(_ mode: WorldCamera.Mode) {
        camera = mode == .overPlace ? .overPlace(ground: groundAtPlace) : .fromOrbit
        revision += 1
    }

    /// The pointer moved by `dx` and `dy` points with the button down.
    func orbit(dx: Float, dy: Float) { camera.orbit(deltaYaw: Double(-dx) * 0.008, deltaPitch: Double(dy) * 0.008) }

    func zoom(factor: Float) { camera.zoom(factor: Double(factor)) }

    private var groundAtPlace: Double { field?.height(east: 0, north: 0) ?? 0 }

    private func setField(_ ground: WorldHeightfield?) {
        field = ground
        fieldID += 1
        revision += 1
        if camera.mode == .overPlace { camera = .overPlace(ground: groundAtPlace) }
    }

    private static func describe(_ error: any Error) -> String {
        switch error as? WorldTerrain.Problem {
        case .noTile(let latitude, let longitude):
            return "Нет тайла рельефа \(WorldTerrain.label(latitude: latitude, longitude: longitude)) в папке \(folder.path)"
        case .file(let reason):
            return "Не читаются тайлы рельефа: \(reason)"
        case nil:
            return "\(error)"
        }
    }
}
