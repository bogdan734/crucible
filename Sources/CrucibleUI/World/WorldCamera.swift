import CrucibleWorld
import Foundation
import simd

/// The eye of the world view: it circles a target and looks at it. Over a place the target is the place on its ground and the distance
/// is metres from it; from orbit the target is the Earth's centre and the distance runs from the centre, so that the globe fills the view.
struct WorldCamera: Equatable, Sendable {
    enum Mode: String, CaseIterable, Identifiable, Sendable {
        case overPlace, fromOrbit

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overPlace: "Над местом"
            case .fromOrbit: "С орбиты"
            }
        }
    }

    /// How high above its ground the eye is kept over a place, m.
    static let clearance = 2.0
    private static let heights = 5.0...400_000.0
    /// From orbit the eye stays this far above the sea's level and below geostationary height, m.
    private static let altitudes = 10_000.0...36_000_000.0
    private static let maxPitch = Double.pi / 2 - 0.01

    private(set) var mode: Mode
    private(set) var target: SIMD3<Double>
    private(set) var distance: Double
    /// rad around the vertical; 0 puts the eye east of the target.
    private(set) var yaw: Double
    /// rad above the target's horizon: π/2 is straight above it.
    private(set) var pitch: Double

    /// Over the place, 800 m off, looking at a point 2 m over its ground (where the model's top stands) from the south-west.
    static func overPlace(ground: Double) -> WorldCamera {
        WorldCamera(mode: .overPlace, target: [0, 0, ground + 2], distance: 800, yaw: -2.4, pitch: 0.3)
    }

    /// From 25 000 km off the Earth's centre, over the place.
    static let fromOrbit = WorldCamera(mode: .fromOrbit, target: [0, 0, -WorldSky.groundRadius], distance: 25_000_000, yaw: -Double.pi / 2, pitch: 1.2)

    var eye: SIMD3<Double> {
        target + distance * SIMD3(cos(pitch) * cos(yaw), cos(pitch) * sin(yaw), sin(pitch))
    }

    mutating func orbit(deltaYaw: Double, deltaPitch: Double) {
        yaw += deltaYaw
        pitch = min(max(pitch + deltaPitch, mode == .overPlace ? 0.02 : 0.05), Self.maxPitch)
    }

    /// Takes the eye closer for a factor under 1 and farther for one over: its distance over a place, its height above the sea from orbit.
    mutating func zoom(factor: Double) {
        switch mode {
        case .overPlace:
            distance = min(max(distance * factor, Self.heights.lowerBound), Self.heights.upperBound)
        case .fromOrbit:
            let altitude = min(max((distance - WorldSky.groundRadius) * factor, Self.altitudes.lowerBound), Self.altitudes.upperBound)
            distance = WorldSky.groundRadius + altitude
        }
    }

    /// The picture from here with the Sun in the place's frame. Over a place the eye is kept `clearance` above the ground `ground`
    /// gives under it (east and north of the place, m; nil off the ground it knows).
    func view(sun: SIMD3<Double>, ground: (Double, Double) -> Double?) -> WorldView {
        var eye = eye
        if mode == .overPlace, let below = ground(eye.x, eye.y) { eye.z = max(eye.z, below + Self.clearance) }
        let forward = simd_normalize(target - eye)
        // Straight down from orbit "up" is north; over a place it is the vertical.
        return WorldView(eye: eye, forward: forward, up: mode == .fromOrbit ? [0, 1, 0] : [0, 0, 1], sun: sun)
    }

    /// Toward the Sun in the frame of `site`: east, north, up.
    static func sunDirection(at site: WorldSite) -> SIMD3<Double> {
        let sun = WorldSun.position(at: site.date, latitude: site.latitude, longitude: site.longitude)
        return SIMD3(sin(sun.azimuth) * cos(sun.elevation), cos(sun.azimuth) * cos(sun.elevation), sin(sun.elevation))
    }
}

extension OrbitCamera {
    /// The orbit camera that sees what `view` sees with the model standing on the ground `groundAtPlace` m up from the place's plane;
    /// nil when the eye is farther than `range` m from the place, where the model would be a speck.
    init?(seeing view: WorldView, groundAtPlace: Double, within range: Double) {
        let eye = view.eye - SIMD3(0, 0, groundAtPlace)
        guard simd_length(eye) <= range else { return nil }
        let forward = SIMD3<Float>(view.forward)
        self.init(
            target: SIMD3<Float>(eye) + forward, distance: 1, yaw: atan2(-forward.y, -forward.x), pitch: asin(-forward.z),
            fieldOfView: Float(view.fieldOfView))
    }
}
