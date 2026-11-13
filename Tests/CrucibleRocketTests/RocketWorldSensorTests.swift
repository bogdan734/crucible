import Foundation
import Testing
import simd
import CrucibleWorld

@testable import CrucibleRocket

/// The sensors that read the world rather than the motion: a magnetometer in the Earth's field and a barometer in its air.
@Suite struct RocketWorldSensorTests {
    /// The body at rest `height` m above the pad on the equator at 0° E, turned by `attitude` from the axes up, east and north.
    private func still(height: Double = 0, attitude: simd_quatd = simd_quatd(angle: 0, axis: SIMD3(1, 0, 0)), count: Int = 1) -> [RocketTruth] {
        (0..<count).map { index in
            RocketTruth(
                time: Double(index) * 0.01, position: SIMD3(WorldGravity.radius + height, 0, 0), velocity: .zero, attitude: attitude, rate: .zero,
                specificForce: .zero)
        }
    }

    @Test func theMagnetometerReadsTheFieldOnItsAxes() throws {
        // A perfect one on the pad in 2026.0, its axes up, east and north: the World Magnetic Model's field there, up being minus down.
        let perfect = RocketMagnetometer(year: 2026, noise: 0, bias: 0)
        let field = try WorldMagnetism.wmm2025.field(latitude: 0, longitude: 0, height: 0, year: 2026)
        let reading = try perfect.measure(still(), seed: 1)[0].field
        #expect(simd_length(reading - SIMD3(-field.down, field.east, field.north)) < 1e-6, "\(reading) against \(field)")
        // Turned 30° about its up axis, it sees the same field turned the other way: the horizontal part's angle on its axes grows by 30°.
        let turned = try perfect.measure(still(attitude: simd_quatd(angle: .pi / 6, axis: SIMD3(1, 0, 0))), seed: 1)[0].field
        let angle = atan2(turned.y, turned.z) - atan2(reading.y, reading.z)
        #expect(abs(simd_length(turned) - simd_length(reading)) < 1e-6 && abs(angle - .pi / 6) < 1e-12, "\(angle)")
        // Outside the model's years there is no reading.
        #expect(throws: WorldMagnetism.Problem.year(2031)) { try RocketMagnetometer(year: 2031, noise: 0, bias: 0).measure(still(), seed: 1) }
    }

    @Test func aNoisyMagnetometerScattersAboutItsBias() throws {
        // 20 000 readings of a still body with 100 nT of noise and a bias drawn at 300 nT: they scatter by 100 nT on each axis about the
        // field moved by one bias, the same for the same seed.
        let sensor = RocketMagnetometer(year: 2026, noise: 100, bias: 300)
        let readings = try sensor.measure(still(count: 20_000), seed: 5)
        let truth = try RocketMagnetometer(year: 2026, noise: 0, bias: 0).measure(still(), seed: 1)[0].field
        let mean = readings.reduce(SIMD3<Double>.zero) { $0 + $1.field } / Double(readings.count)
        let spread = (readings.reduce(SIMD3<Double>.zero) { $0 + ($1.field - mean) * ($1.field - mean) } / Double(readings.count)).squareRoot()
        #expect((10...1500).contains(simd_length(mean - truth)), "bias \(mean - truth)")
        #expect((0..<3).allSatisfy { abs(spread[$0] / 100 - 1) < 0.03 }, "\(spread)")
        #expect(try sensor.measure(still(count: 3), seed: 5) == Array(readings.prefix(3)))
    }

    @Test func theBarometerReadsTheAtmosphere() throws {
        // A perfect one reads the standard atmosphere's pressure at its height above the sphere; one with 10 Pa of noise and a bias
        // drawn at 20 Pa scatters by 10 Pa about the pressure moved by one bias.
        let perfect = RocketBarometer(noise: 0, bias: 0)
        for height in [0.0, 1000, 11_000] {
            let reading = perfect.measure(still(height: height), seed: 1)[0].pressure
            #expect(abs(reading - WorldAtmosphere.standard.at(height).pressure) < 1e-9, "\(height) m: \(reading) Pa")
        }
        let readings = RocketBarometer(noise: 10, bias: 20).measure(still(height: 1000, count: 20_000), seed: 9)
        let mean = readings.reduce(0) { $0 + $1.pressure } / Double(readings.count)
        let spread = (readings.reduce(0) { $0 + ($1.pressure - mean) * ($1.pressure - mean) } / Double(readings.count)).squareRoot()
        #expect(abs(mean - WorldAtmosphere.standard.at(1000).pressure) < 100 && abs(spread / 10 - 1) < 0.03, "\(mean), \(spread)")
    }
}
