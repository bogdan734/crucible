import CrucibleWorld
import Foundation
import Testing

@testable import CrucibleVehicle

/// A road car round the Nordschleife as OpenStreetMap draws it and Copernicus shows it, against the lap sport auto timed.
@Suite struct NordschleifeLapTests {
    private struct Reference: Decodable {
        struct Lap: Decodable {
            var seconds: Double
            var lengthM: Double
        }

        var lap: Lap
        var brakingG: Double
        var spec: VehicleSpec
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let dem = root.appendingPathComponent("vendor/dem")

    /// The North Loop from Hatzenbach round, as `WorldRoadTests` joins it.
    private static func loop() throws -> WorldRoad {
        let data = try Data(contentsOf: root.appendingPathComponent("Validation/refs/osm_nordschleife.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let roads = try WorldRoad.read(overpass: try JSONSerialization.data(withJSONObject: try #require(object["overpass"])))
        return try WorldRoad.loop(
            of: roads, named: "Nürburgring Nordschleife", from: "Hatzenbach",
            leaving: ["Boxengasse", "Anbindung", "Sprintstrecke", "Rallycross", "Müllenbach", "Variante"])
    }

    @Test(.enabled(if: ["E006", "E007"].allSatisfy { FileManager.default.fileExists(atPath: dem.appendingPathComponent("Copernicus_DSM_COG_10_N50_00_\($0)_00_DEM.tif").path) }, "the Copernicus DEM tiles of the Nürburgring are not in vendor/dem"))
    func aRoadCarLapsTheNordschleifeNearWhatSportAutoTimed() throws {
        // The BMW 335i Coupé (E92) on run-flat Potenza RE050As that Horst von Saurma lapped in 8:26 over sport auto's 20 600 m
        // (`Validation/refs/bmw_335i_e92.json`, each number with its source), driven by the quasi-steady-state model along the line the
        // loop allows: the least bent path with the car's tyres on the tarmac, which OpenStreetMap's width tags make 8.66 m on the
        // average (the ways' mean) and the car 1.738 m across, so 3.46 m either way from the middle. The lap, taken over 20 600 m at
        // the average speed it has over its own 20 694 m, is within 5 % of the published time: 530 s against 506, 4.7 % slower, a thin
        // margin (3 m either way, 5.8 %; 4 m, 3.6 %; the grip 0.05 g off, 2 %). Nothing is fitted: the grip is the skidpad's 0.87 g, the
        // braking the 1.02 g of the stopping distance, the width the map's. The model is slower than the driver: it knows nothing of
        // banking, crests, the car's real power (the N54 is said to give more than its maker's 225 kW: не проверено) or the driver's line.
        let reference = try JSONDecoder().decode(Reference.self, from: try Data(contentsOf: Self.root.appendingPathComponent("Validation/refs/bmw_335i_e92.json")))
        let loop = try Self.loop(), spec = reference.spec
        let heights = try loop.heights(on: try WorldTerrain(directory: Self.dem), step: 5, across: 15, along: 50)
        let width = try #require(loop.width)
        let reach = (width - (max(spec.frontTrack, spec.rearTrack) + spec.tire.width / 1000)) / 2
        let lap = try LapSimulation(spec, braking: reference.brakingG).run(try LapTrack(line: try loop.line(step: 5, reach: reach), heights: heights, step: 5))
        let time = lap.time * reference.lap.lengthM / lap.distance
        #expect(abs(time / reference.lap.seconds - 1) < 0.05, "\(time) s against \(reference.lap.seconds)")
    }
}
