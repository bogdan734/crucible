import simd

/// A camera that circles a target point. Z is up, X is the flow direction.
public struct OrbitCamera: Equatable, Sendable {
    public var target: SIMD3<Float>
    public var distance: Float
    /// Radians around +Z; 0 looks from +X towards the target.
    public var yaw: Float
    /// Radians above the floor plane.
    public var pitch: Float
    public var fieldOfView: Float = 0.7

    public static let initial = OrbitCamera(target: [0, 0, 0.5], distance: 7, yaw: -0.75, pitch: 0.35)

    private static let maxPitch: Float = .pi / 2 - 0.01
    private static let distanceRange: ClosedRange<Float> = 0.2...500

    public var position: SIMD3<Float> {
        target + distance * SIMD3(cos(pitch) * cos(yaw), cos(pitch) * sin(yaw), sin(pitch))
    }

    public mutating func orbit(deltaYaw: Float, deltaPitch: Float) {
        yaw += deltaYaw
        pitch = min(max(pitch + deltaPitch, -Self.maxPitch), Self.maxPitch)
    }

    /// Moves the target in the screen plane; `dx` and `dy` are fractions of the view height.
    public mutating func pan(dx: Float, dy: Float) {
        let forward = simd_normalize(target - position)
        let right = simd_normalize(simd_cross(forward, [0, 0, 1]))
        let up = simd_cross(right, forward)
        let worldPerUnit = 2 * distance * tan(fieldOfView / 2)
        target += (-dx * right + dy * up) * worldPerUnit
    }

    public mutating func zoom(factor: Float) {
        distance = min(max(distance * factor, Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
    }

    public func viewMatrix() -> simd_float4x4 {
        let forward = simd_normalize(target - position)
        let side = simd_normalize(simd_cross(forward, [0, 0, 1]))
        let up = simd_cross(side, forward)
        let eye = position
        return simd_float4x4(columns: (
            SIMD4(side.x, up.x, -forward.x, 0),
            SIMD4(side.y, up.y, -forward.y, 0),
            SIMD4(side.z, up.z, -forward.z, 0),
            SIMD4(-simd_dot(side, eye), -simd_dot(up, eye), simd_dot(forward, eye), 1)))
    }

    /// Right-handed perspective with Metal's 0...1 depth range.
    public func projection(aspect: Float, near: Float = 0.05, far: Float = 1000) -> simd_float4x4 {
        let y = 1 / tan(fieldOfView / 2)
        let x = y / aspect
        let z = far / (near - far)
        return simd_float4x4(columns: (
            SIMD4(x, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
    }
}
