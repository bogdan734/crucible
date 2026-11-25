import Foundation

/// The checks of the wind and of what makes it (S18): OpenFOAM against the formulas of `Wind`.
enum WindCases {
    /// A disk a metre across in a stream of 10 m/s that adds `loading` dynamic pressures of the stream, on 20 cells to its radius,
    /// against Rankine and Froude's momentum theory: the speed through it within 3 %, the wake's within 1 %, and the thrust the air
    /// shows for it within 1 %.
    static func disk(loading: Double) -> ValidationCase {
        ValidationCase(name: "OpenFOAM disk adding \(Int(loading)) dynamic pressure\(loading == 1 ? "" : "s")") { _ in
            let (radius, speed, density) = (0.5, 10.0, 1.2), jump = loading * 0.5 * density * speed * speed
            let disk = FoamDisk(.init(radius: radius, speed: speed, pressureJump: jump, density: density, iterations: 4000))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-disk-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found = try await disk.solve(engine: FoamEngine(), in: directory, timeout: 3600)
            let theory = ActuatorDisk(thrust: jump * .pi * radius * radius, area: .pi * radius * radius, density: density, speed: speed)
            return [
                ValidationResult("speed through the disk, m/s", value: found.through, reference: theory.through, rule: .relative(0.03)),
                ValidationResult("speed in the wake, m/s", value: found.wake, reference: theory.wake, rule: .relative(0.01)),
                ValidationResult("thrust, N", value: found.thrust, reference: theory.thrust, rule: .relative(0.01)),
            ]
        }
    }
}
