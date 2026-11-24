import Foundation
import Testing
import simd

@testable import CrucibleWorld

/// Roads and tracks over the ellipsoid: their length and the place a distance along them, the surfaces they are made of, and the Chayka
/// ring near Kyiv as OpenStreetMap maps it (`Validation/refs/osm_chayka.json`).
@Suite struct WorldRoadTests {
    private let degree = Double.pi / 180

    @Test func aRoadsLengthIsItsMeridianArc() throws {
        // Ten legs north along the Greenwich meridian from the equator to 1°: the arc a(1 − e²) ∫ (1 − e² sin²φ)^(−3/2) dφ, 110 574 m,
        // summed here by Simpson's rule; each leg's chord, 11 km long, falls short of its arc by L³/(24 R²), 1.4 mm.
        let road = WorldRoad(name: "meridian", surface: .asphalt, points: (0...10).map { WorldRoad.Point(latitude: Double($0) * 0.1 * degree, longitude: 0) })
        let e2 = WorldEllipsoid.eccentricitySquared, steps = 1000
        let arc = (0...steps).reduce(0.0) { total, index in
            let phi = Double(index) / Double(steps) * degree, weight: Double = index == 0 || index == steps ? 1 : index % 2 == 1 ? 4 : 2
            return total + weight * WorldEllipsoid.semiMajorAxis * (1 - e2) / pow(1 - e2 * sin(phi) * sin(phi), 1.5)
        } * degree / Double(steps) / 3
        let short = 10 * pow(arc / 10, 3) / (24 * pow(WorldEllipsoid.semiMajorAxis, 2))
        #expect(abs(arc - road.length - short) < 2e-3 && abs(arc - 110_574) < 1, "\(road.length) m against \(arc), \(short) m short")
    }

    @Test func aPlaceAlongTheRoadHasItsHeading() throws {
        // East along the equator from 0° to 1°: halfway is at 0.5° heading east; north from there, heading north; beyond the end of an
        // open road there is no place, and round a closed one the distance goes on round.
        let east = WorldRoad(name: nil, surface: .asphalt, points: [.init(latitude: 0, longitude: 0), .init(latitude: 0, longitude: 1 * degree)])
        let middle = try east.place(at: east.length / 2)
        #expect(abs(middle.latitude) < 1e-12 && abs(middle.longitude - 0.5 * degree) < 1e-9 && abs(middle.heading - .pi / 2) < 1e-9, "\(middle)")
        #expect(throws: WorldRoad.Problem.beyondEnd(east.length + 1)) { try east.place(at: east.length + 1) }
        let north = WorldRoad(name: nil, surface: .asphalt, points: [.init(latitude: 0, longitude: 0), .init(latitude: 0.01 * degree, longitude: 0)])
        #expect(abs(try north.place(at: 10).heading) < 1e-9)
        let square = WorldRoad(name: nil, surface: .asphalt, points: [
            .init(latitude: 0, longitude: 0), .init(latitude: 0, longitude: 0.01 * degree), .init(latitude: 0.01 * degree, longitude: 0.01 * degree),
            .init(latitude: 0.01 * degree, longitude: 0), .init(latitude: 0, longitude: 0),
        ])
        let once = try square.place(at: 100), again = try square.place(at: square.length + 100), back = try square.place(at: 100 - square.length)
        #expect(square.isClosed && abs(once.latitude - again.latitude) < 1e-12 && abs(once.longitude - again.longitude) < 1e-12)
        #expect(abs(once.latitude - back.latitude) < 1e-12 && abs(once.longitude - back.longitude) < 1e-12)
        // Two points on one spot are no loop.
        #expect(!WorldRoad(name: nil, surface: .asphalt, points: [.init(latitude: 0, longitude: 0), .init(latitude: 0, longitude: 0)]).isClosed)
    }

    @Test func surfacesHaveTheirGripAndRolling() {
        // A tyre grips dry asphalt at 0.7 (the stopping-distance charts' baseline) and rolls on it at 0.01 to 0.015 of its load (car tyres
        // on concrete), on sand at 0.3; grip falls from the paved surfaces through the loose ones to snow and ice.
        #expect(WorldSurface.asphalt.friction == 0.7 && (0.010...0.015).contains(WorldSurface.asphalt.rollingResistance))
        #expect(WorldSurface.sand.rollingResistance == 0.3)
        let order: [WorldSurface] = [.asphalt, .gravel, .grass, .snow, .ice]
        #expect(zip(order, order.dropFirst()).allSatisfy { $0.0.friction > $0.1.friction })
        // OpenStreetMap's words for them, and none for what is not known here.
        #expect(WorldSurface(openStreetMap: "paved") == .asphalt && WorldSurface(openStreetMap: "paving_stones") == .concrete)
        #expect(WorldSurface(openStreetMap: "fine_gravel") == .gravel && WorldSurface(openStreetMap: "ground") == .dirt)
        #expect(WorldSurface(openStreetMap: "woodchips") == nil)
    }

    private struct Reference: Decodable {
        var ringLengthM: Double
    }

    @Test func theChaykaRingIsReadFromOpenStreetMap() throws {
        // The Overpass answer's 22 raceways: the closed way named Автодром Чайка, 76 legs and paved though OpenStreetMap does not say so,
        // runs 4377 m, within 3 % of the 4460 m published for the ring of 1975 (1.9 % short: its corners cut by legs some 57 m long); the
        // autocross loop is dirt as tagged.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/osm_chayka.json")
        let data = try Data(contentsOf: url)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let overpass = try JSONSerialization.data(withJSONObject: try #require(object["overpass"]))
        let roads = try WorldRoad.read(overpass: overpass)
        #expect(roads.count == 22)
        let ring = try #require(roads.first { $0.name == "Автодром Чайка" })
        let published = try JSONDecoder().decode(Reference.self, from: data).ringLengthM
        #expect(ring.isClosed && ring.points.count == 77 && ring.surface == .asphalt, "\(ring.points.count) points, \(ring.surface)")
        #expect(abs(ring.length / published - 1) < 0.03 && abs(ring.length - 4377.1) < 0.1, "\(ring.length) m against \(published)")
        #expect(roads.first { $0.name == "Автокрос" }?.surface == .dirt)
        // An answer that is not Overpass's is refused, and so is a surface not known here; with no surface given a track and a motocross
        // course are dirt.
        #expect(throws: WorldRoad.Problem.self) { try WorldRoad.read(overpass: Data("{\"elements\": [{\"type\": \"way\"}]}".utf8)) }
        func way(_ tags: String) -> Data {
            Data("{\"elements\": [{\"type\": \"way\", \"id\": 1, \"geometry\": [{\"lat\": 50.0, \"lon\": 30.0}, {\"lat\": 50.001, \"lon\": 30.0}], \"tags\": {\(tags)}}]}".utf8)
        }
        #expect(throws: WorldRoad.Problem.overpass("way 1: surface woodchips is not known")) { try WorldRoad.read(overpass: way("\"surface\": \"woodchips\"")) }
        #expect(try WorldRoad.read(overpass: way("\"highway\": \"track\""))[0].surface == .dirt)
        #expect(try WorldRoad.read(overpass: way("\"highway\": \"raceway\", \"sport\": \"motocross\""))[0].surface == .dirt)
        #expect(try WorldRoad.read(overpass: way("\"highway\": \"primary\""))[0].surface == .asphalt)
        // Of several values the first counts: the Karussell's asphalt with its concrete gutter is asphalt.
        #expect(try WorldRoad.read(overpass: way("\"surface\": \"asphalt;concrete\""))[0].surface == .asphalt)
        #expect(try WorldRoad.read(overpass: way("\"surface\": \"concrete;asphalt\""))[0].surface == .concrete)
        // A way says how wide it is by a number of metres; anything else is no width.
        #expect(try WorldRoad.read(overpass: way("\"width\": \"7.5\""))[0].width == 7.5)
        #expect(try WorldRoad.read(overpass: way("\"width\": \"wide\""))[0].width == nil)
        #expect(try WorldRoad.read(overpass: way("\"highway\": \"raceway\""))[0].width == nil)
    }

    private struct Lap: Decodable {
        var fullLapM: Double
    }

    private static let dem = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("vendor/dem")

    @Test func theNordschleifeIsJoinedFromItsSections() throws {
        // OpenStreetMap maps the Nürburgring's raceways as 99 ways: the North Loop's named corners among the Grand Prix track, the pit
        // lanes, their links and a rallycross course. From Hatzenbach round, leaving those, 53 ways join end to end into one closed
        // asphalt loop of 20 786 m, 0.2 % short of the published 20 832 m (the ring's corners cut by the ways' legs).
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/osm_nordschleife.json")
        let data = try Data(contentsOf: url)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let roads = try WorldRoad.read(overpass: try JSONSerialization.data(withJSONObject: try #require(object["overpass"])))
        #expect(roads.count == 99)
        let loop = try WorldRoad.loop(
            of: roads, named: "Nürburgring Nordschleife", from: "Hatzenbach",
            leaving: ["Boxengasse", "Anbindung", "Sprintstrecke", "Rallycross", "Müllenbach", "Variante"])
        let published = try JSONDecoder().decode(Lap.self, from: data).fullLapM
        #expect(loop.isClosed && loop.surface == .asphalt && loop.name == "Nürburgring Nordschleife")
        #expect(abs((loop.width ?? 0) - 8.66) < 0.05, "mean width \(loop.width ?? 0) m")
        #expect(abs(loop.length / published - 1) < 0.01 && abs(loop.length - 20_785.7) < 0.1, "\(loop.length) m against \(published)")
    }

    @Test func aRoadsHeightsFollowTheGroundAndNotTheTreesBesideIt() throws {
        // Ground rising a metre every thousandth of a degree south, sampled every thousandth (some 111 m north and 70 m east), and a row
        // of trees 20 m high on the column a road runs north along: read on the road alone the heights are the crowns', looked for
        // 150 m to each side the ground's. On a steady slope the mean over 500 m keeps a point's height, and spreads a ridge.
        let ground: (Double) -> Double = { 100 + 1000 * (51 - $0) }
        var samples: [Float] = []
        for row in 0..<200 {
            for column in 0..<200 { samples.append(Float(ground(51 - Double(row) * 0.001) + (column == 100 ? 20 : 0))) }
        }
        let terrain = WorldTerrain(tiles: [WorldElevationTile(north: 51, west: 30, rowStep: 0.001, columnStep: 0.001, width: 200, height: 200, samples: samples)])
        let degree = Double.pi / 180
        let road = WorldRoad(name: "north", surface: .asphalt, points: [.init(latitude: 50.85 * degree, longitude: 30.1 * degree), .init(latitude: 50.95 * degree, longitude: 30.1 * degree)])
        let crowns = try road.heights(on: terrain, step: 50, across: 0.001, along: 0)
        let floor = try road.heights(on: terrain, step: 50, across: 150, along: 0)
        let smooth = try road.heights(on: terrain, step: 50, across: 150, along: 500)
        for index in [0, 100, 200] {
            let truth = ground(try road.place(at: Double(index) * 50).latitude / degree)
            #expect(abs(crowns[index] - truth - 20) < 0.01 && abs(floor[index] - truth) < 0.01, "\(crowns[index]), \(floor[index]) against \(truth)")
        }
        #expect(abs(smooth[100] - floor[100]) < 0.01 && floor.count == Int(road.length / 50), "\(smooth[100]) against \(floor[100])")
        // A ridge one row wide and 50 m high across the road stands full in the plain heights and is spread over 500 m in the mean.
        var ridged = samples
        for column in 0..<200 { ridged[100 * 200 + column] += 50 }
        let rough = WorldTerrain(tiles: [WorldElevationTile(north: 51, west: 30, rowStep: 0.001, columnStep: 0.001, width: 200, height: 200, samples: ridged)])
        let (plain, spread) = (try road.heights(on: rough, step: 50, across: 150, along: 0), try road.heights(on: rough, step: 50, across: 150, along: 500))
        let crest = try #require(plain.indices.max { plain[$0] - floor[$0] < plain[$1] - floor[$1] })
        let window = plain[crest - 5...crest + 5]
        #expect(plain[crest] - floor[crest] > 30, "\(plain[crest] - floor[crest]) m above the ground")
        #expect(abs(spread[crest] - window.reduce(0, +) / 11) < 1e-9, "the mean of the 11 heights within 250 m each way: \(spread[crest])")
    }

    @Test(.enabled(if: ["E006", "E007"].allSatisfy { FileManager.default.fileExists(atPath: dem.appendingPathComponent("Copernicus_DSM_COG_10_N50_00_\($0)_00_DEM.tif").path) }, "the Copernicus DEM tiles of the Nürburgring are in vendor/dem"))
    func theNordschleifeClimbsAsPublished() throws {
        // Every 5 m of the loop, the ground within 15 m across the road and the mean over 50 m: some 300 m between its lowest and highest
        // points (292 m; "more than 300 metres", Wikipedia, Nürburgring), the lowest at Breidscheid, and from the Karussell up to Hohe
        // Acht a climb near 16 % (15.6 % over 50 m; "in excess of 16 %"). Not checked elsewhere: Copernicus models the surface, and where
        // the road enters a forest the crowns make a step, 15 m in 40 m on the climb after Kesselchen.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/osm_nordschleife.json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let roads = try WorldRoad.read(overpass: try JSONSerialization.data(withJSONObject: try #require(object["overpass"])))
        let loop = try WorldRoad.loop(
            of: roads, named: "Nürburgring Nordschleife", from: "Hatzenbach",
            leaving: ["Boxengasse", "Anbindung", "Sprintstrecke", "Rallycross", "Müllenbach", "Variante"])
        let heights = try loop.heights(on: try WorldTerrain(directory: Self.dem), step: 5, across: 15, along: 50)
        let (low, high) = (try #require(heights.min()), try #require(heights.max()))
        #expect(high - low > 280 && high - low < 320, "\(low) to \(high) m")
        let lowest = try loop.place(at: Double(try #require(heights.firstIndex(of: low))) * 5)
        let there = WorldEllipsoid.position(latitude: lowest.latitude, longitude: lowest.longitude, height: 0)
        let breidscheid = roads.filter { $0.name == "Breidscheid" }.flatMap(\.points).map {
            simd_distance(there, WorldEllipsoid.position(latitude: $0.latitude, longitude: $0.longitude, height: 0))
        }
        #expect((breidscheid.min() ?? .infinity) < 300, "the lowest point is \(breidscheid.min() ?? .infinity) m from Breidscheid")
        // Where along the loop a point is: the nearest of its places every 5 m.
        let places = try heights.indices.map { index -> SIMD3<Double> in
            let place = try loop.place(at: Double(index) * 5)
            return WorldEllipsoid.position(latitude: place.latitude, longitude: place.longitude, height: 0)
        }
        func along(_ point: WorldRoad.Point) -> Int {
            let target = WorldEllipsoid.position(latitude: point.latitude, longitude: point.longitude, height: 0)
            let distances = places.map { simd_distance($0, target) }
            return distances.indices.min { distances[$0] < distances[$1] } ?? 0
        }
        let karussell = along(try #require(roads.first { $0.name == "Karussell" }?.points.first))
        let hoheAcht = along(try #require(roads.first { $0.name == "Hohe Acht" }?.points.last))
        let rises: [Double] = (karussell..<hoheAcht).map { (index: Int) -> Double in
            let ahead: Double = heights[(index + 10) % heights.count]
            return (ahead - heights[index]) / 50
        }
        let climb = rises.max() ?? 0
        #expect(climb > 0.14 && climb < 0.20, "steepest climb up to Hohe Acht \(climb)")
    }

    @Test func aLoopIsJoinedEitherWayAndRefusesForksAndGaps() throws {
        // Three sides of a triangle, the second drawn backwards, join into one closed loop of four points; a pit lane from the same
        // corner is left as asked. A fourth way from that corner is a fork, without the third side there is a gap, and a third side of
        // gravel is another road.
        func road(_ name: String, _ points: [(Double, Double)], width: Double? = nil) -> WorldRoad {
            WorldRoad(name: name, surface: .asphalt, points: points.map { WorldRoad.Point(latitude: $0.0 * .pi / 180, longitude: $0.1 * .pi / 180) }, width: width)
        }
        let (a, b, c) = (road("a", [(50, 7), (50, 7.001)]), road("b", [(50.001, 7), (50, 7.001)]), road("c", [(50.001, 7), (50, 7)]))
        let pit = road("pit lane", [(50, 7.001), (50.002, 7.002)]), spur = road("spur", [(50, 7.001), (50.002, 7.002)])
        let loop = try WorldRoad.loop(of: [a, b, c, pit], named: "triangle", from: "a", leaving: ["pit"])
        #expect(loop.isClosed && loop.points.count == 4 && loop.points[2] == b.points[0] && loop.width == nil, "\(loop.points)")
        // A loop is as wide as the ways that say, 8 m for 71 m of side a and 10 m for 111 m of side c, weighed by their length.
        let (wideA, wideC) = (road("a", [(50, 7), (50, 7.001)], width: 8), road("c", [(50.001, 7), (50, 7)], width: 10))
        let wide = try WorldRoad.loop(of: [wideA, b, wideC], named: "triangle", from: "a", leaving: [])
        #expect(abs((wide.width ?? 0) - (8 * wideA.length + 10 * wideC.length) / (wideA.length + wideC.length)) < 1e-9, "\(wide.width ?? 0) m")
        #expect(throws: WorldRoad.Problem.loop("after a the loop could go on along b or spur")) {
            try WorldRoad.loop(of: [a, b, c, spur], named: "triangle", from: "a", leaving: [])
        }
        #expect(throws: WorldRoad.Problem.loop("the loop breaks after b")) { try WorldRoad.loop(of: [a, b], named: "triangle", from: "a", leaving: []) }
        // A road of another surface would make the loop two roads.
        let gravel = WorldRoad(name: "c", surface: .gravel, points: c.points)
        #expect(throws: WorldRoad.Problem.loop("c is gravel, the loop asphalt")) { try WorldRoad.loop(of: [a, b, gravel], named: "triangle", from: "a", leaving: []) }
    }
}
