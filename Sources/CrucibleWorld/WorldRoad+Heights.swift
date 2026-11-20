import Foundation
import simd

extension WorldRoad {
    /// The road's heights every `step` m along it from its first point, m above the geoid, from `terrain`: at each point the lowest of
    /// the ground across the road within `across` m each side, since Copernicus models the surface and over a road through a forest its
    /// cells see the crowns beside it; then the mean over `along` m of road, round the loop where its ends meet.
    public func heights(on terrain: WorldTerrain, step: Double, across: Double, along: Double) throws -> [Double] {
        let count = Int((length / step).rounded(.down))
        var lowest: [Double] = []
        for index in 0..<count {
            let place = try place(at: Double(index) * step)
            let (sinLat, cosLat, sinLon, cosLon) = (sin(place.latitude), cos(place.latitude), sin(place.longitude), cos(place.longitude))
            let east = SIMD3(-sinLon, cosLon, 0), north = SIMD3(-sinLat * cosLon, -sinLat * sinLon, cosLat)
            let side = east * cos(place.heading) - north * sin(place.heading)
            let centre = WorldEllipsoid.position(latitude: place.latitude, longitude: place.longitude, height: 0)
            var ground = Double.infinity
            for offset in stride(from: -across, through: across, by: across / 2) {
                let point = WorldEllipsoid.geodetic(centre + side * offset)
                ground = min(ground, try terrain.height(latitude: point.latitude, longitude: point.longitude))
            }
            lowest.append(ground)
        }
        let half = Int((along / step / 2).rounded()), closed = isClosed
        return lowest.indices.map { index in
            let window = (index - half...index + half).compactMap { other -> Double? in
                if closed { return lowest[(other % count + count) % count] }
                return lowest.indices.contains(other) ? lowest[other] : nil
            }
            return window.reduce(0, +) / Double(window.count)
        }
    }
}
