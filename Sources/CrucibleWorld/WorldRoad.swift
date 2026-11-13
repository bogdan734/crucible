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

    public init(name: String?, surface: WorldSurface, points: [Point]) {
        self.name = name
        self.surface = surface
        self.points = points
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

    /// The ways of an Overpass API answer in JSON with their geometry (`out body geom`): each one a road, named by its `name`, made of what
    /// its `surface` says or else, by its `highway`, paved for roads and raceways and dirt for tracks, paths and motocross.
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
                guard let named = WorldSurface(openStreetMap: tag) else { throw .overpass("way \(id): surface \(tag) is not known") }
                surface = named
            } else {
                let loose = ["track", "path", "bridleway"].contains(tags["highway"] ?? "") || tags["sport"] == "motocross"
                surface = loose ? .dirt : .asphalt
            }
            roads.append(WorldRoad(name: tags["name"], surface: surface, points: points))
        }
        return roads
    }
}
