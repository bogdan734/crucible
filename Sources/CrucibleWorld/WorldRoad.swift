import Foundation
import simd

/// A road or a track over the WGS 84 ellipsoid: its points in order, geodetic, straight between them, and what it is made of. A road whose
/// last point is its first is a closed loop, round which a distance goes on round.
public struct WorldRoad: Sendable {
    public enum Problem: Error, Equatable, Sendable {
        /// An Overpass answer that cannot be read, and why.
        case overpass(String)
        /// m along an open road past either of its ends.
        case beyondEnd(Double)
        /// Roads that cannot be joined into one loop, and why.
        case loop(String)
    }

    /// rad.
    public struct Point: Equatable, Sendable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public var name: String?
    public var surface: WorldSurface
    public var points: [Point]
    /// m across, from the way's `width` tag; of a loop joined from several ways, the mean of those that have one, by their length; nil
    /// where none says.
    public var width: Double?

    public init(name: String?, surface: WorldSurface, points: [Point], width: Double? = nil) {
        self.name = name
        self.surface = surface
        self.points = points
        self.width = width
    }

    public var isClosed: Bool { points.count > 2 && points.first == points.last }

    private func position(_ point: Point) -> SIMD3<Double> { WorldEllipsoid.position(latitude: point.latitude, longitude: point.longitude, height: 0) }

    /// m along it on the ellipsoid, each leg its chord.
    public var length: Double { zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance(position($1.0), position($1.1)) } }

    /// Where it is `distance` m along from its first point, and its heading there, rad from north toward east.
    public func place(at distance: Double) throws(Problem) -> (latitude: Double, longitude: Double, heading: Double) {
        let total = length
        var left = distance
        if isClosed {
            left = distance.truncatingRemainder(dividingBy: total)
            if left < 0 { left += total }
        } else if distance < 0 || distance > total {
            throw .beyondEnd(distance)
        }
        let legs = Array(zip(points, points.dropFirst()))
        for (index, (start, end)) in legs.enumerated() {
            let (from, to) = (position(start), position(end))
            let leg = simd_distance(from, to)
            if left <= leg || index == legs.count - 1 {
                let share = leg > 0 ? min(left / leg, 1) : 0
                let here = WorldEllipsoid.geodetic(from + (to - from) * share)
                // The leg's direction in the local east and north there.
                let (sinLat, cosLat, sinLon, cosLon) = (sin(here.latitude), cos(here.latitude), sin(here.longitude), cos(here.longitude))
                let east = SIMD3(-sinLon, cosLon, 0), north = SIMD3(-sinLat * cosLon, -sinLat * sinLon, cosLat)
                let way = to - from
                return (here.latitude, here.longitude, atan2(simd_dot(way, east), simd_dot(way, north)))
            }
            left -= leg
        }
        throw .beyondEnd(distance)
    }

    /// The closed loop `roads` make from the one named `start` on, named `name`: each next road the one that begins or ends where the
    /// loop has got to, drawn the other way round when it ends there, those whose name holds any of `leaving` left out. A junction with
    /// two ways on, a gap or a change of surface is refused: which way the loop goes must be plain from the map.
    public static func loop(of roads: [WorldRoad], named name: String, from start: String, leaving: [String]) throws(Problem) -> WorldRoad {
        var left = roads.filter { road in !leaving.contains { road.name?.contains($0) == true } }
        guard let first = left.firstIndex(where: { $0.name == start }) else { throw .loop("no road is named \(start)") }
        let opening = left.remove(at: first)
        var points = opening.points, last = opening.name ?? "a way without a name", joined = [opening]
        while let end = points.last, end != points.first {
            let next = left.indices.filter { left[$0].points.first == end || left[$0].points.last == end }
            guard next.count == 1 else {
                throw .loop(next.isEmpty ? "the loop breaks after \(last)" : "after \(last) the loop could go on along \(next.map { left[$0].name ?? "a way without a name" }.joined(separator: " or "))")
            }
            let road = left.remove(at: next[0])
            joined.append(road)
            guard road.surface == opening.surface else { throw .loop("\(road.name ?? "a way without a name") is \(road.surface), the loop \(opening.surface)") }
            points += (road.points.first == end ? road.points : road.points.reversed()).dropFirst()
            last = road.name ?? "a way without a name"
        }
        let widths = joined.compactMap { road in road.width.map { (width: $0, length: road.length) } }
        let covered = widths.reduce(0) { $0 + $1.length }
        return WorldRoad(
            name: name, surface: opening.surface, points: points,
            width: covered > 0 ? widths.reduce(0) { $0 + $1.width * $1.length } / covered : nil)
    }

    /// The ways of an Overpass API answer in JSON with their geometry (`out body geom`): each one a road, named by its `name`, made of what
    /// its `surface` says (the first of values OpenStreetMap separates by semicolons, as the Karussell's "asphalt;concrete") or else, by
    /// its `highway`, paved for roads and raceways and dirt for tracks, paths and motocross.
    public static func read(overpass data: Data) throws(Problem) -> [WorldRoad] {
        let object: Any
        do { object = try JSONSerialization.jsonObject(with: data) } catch { throw .overpass("not JSON: \(error)") }
        guard let elements = (object as? [String: Any])?["elements"] as? [[String: Any]] else { throw .overpass("no elements") }
        var roads: [WorldRoad] = []
        for element in elements where element["type"] as? String == "way" {
            let id = element["id"] as? Int ?? 0
            guard let geometry = element["geometry"] as? [[String: Any]], geometry.count >= 2 else { throw .overpass("way \(id) has no geometry") }
            var points: [Point] = []
            for node in geometry {
                guard let latitude = node["lat"] as? Double, let longitude = node["lon"] as? Double else { throw .overpass("way \(id) has a point without lat and lon") }
                points.append(Point(latitude: latitude * .pi / 180, longitude: longitude * .pi / 180))
            }
            let tags = element["tags"] as? [String: String] ?? [:]
            let surface: WorldSurface
            if let tag = tags["surface"] {
                let first = tag.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? tag
                guard let named = WorldSurface(openStreetMap: first) else { throw .overpass("way \(id): surface \(tag) is not known") }
                surface = named
            } else {
                let loose = ["track", "path", "bridleway"].contains(tags["highway"] ?? "") || tags["sport"] == "motocross"
                surface = loose ? .dirt : .asphalt
            }
            roads.append(WorldRoad(name: tags["name"], surface: surface, points: points, width: tags["width"].flatMap { Double($0) }))
        }
        return roads
    }
}
