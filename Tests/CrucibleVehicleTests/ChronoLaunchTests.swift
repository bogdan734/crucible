import Foundation
import Testing

@testable import CrucibleVehicle

/// The 335i Coupé (E92) of `Validation/refs/bmw_335i_e92.json` driven in Chrono, against what its makers and testers published: its
/// start (the throttle eased while the wheels spin), its stop and its skidpad.
@Suite(.serialized) struct ChronoLaunchTests {
    private struct Reference: Decodable {
        var spec: VehicleSpec
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func spec() throws -> VehicleSpec {
        try JSONDecoder().decode(Reference.self, from: try Data(contentsOf: Self.root.appendingPathComponent("Validation/refs/bmw_335i_e92.json"))).spec
    }

    @Test func theBuiltIn335iIsTheOneInTheReferenceFile() throws {
        // The car the chat offers by name is the car whose numbers and sources the reference file keeps and every check above used.
        #expect(try spec() == VehicleSpec.bmw335iE92)
    }

    @Test(.enabled(if: ChronoVehicle.isAvailable(), "vendor/chrono/bridge/crucible_vehicle is not built"))
    func aTorqueyCarLaunchesWithoutSpinningItsWayThroughTheGears() async throws {
        // The 335i makes 400 N·m from 1400 rpm, 5.0 kN at the wheels in first gear where its rear tyres hold some 4.1: at full throttle
        // they spin, the engine's speed runs up with them, and the automatic gearbox, which shifts on the engine's speed, is in third
        // by the time the car does 4 m/s. 60 mph took 7.5 s so. With the throttle eased while the wheels slip it takes 6.0 s: within
        // 10 % of the 5.5 s BMW gives for 0 to 100 km/h, 13 % over the 5.3 s MotorWeek measured (the N54 is said to give more than its
        // maker's 225 kW: не проверено); the lap model's 5.9 s agrees with it.
        let answer = try await ChronoVehicle().run(try spec(), .acceleration, speeds: [26.8224], timeout: 300)
        let time = try #require(answer.reached.first?.time)
        #expect(time < 6.05, "\(time) s to 60 mph")
    }

    @Test(.enabled(if: ChronoVehicle.isAvailable(), "vendor/chrono/bridge/crucible_vehicle is not built"))
    func theCarStopsFromSeventyMilesAnHourWithinTenPercentOfWhatCarAndDriverMeasured() async throws {
        // Car and Driver (2007 BMW 335i Coupe road test): 160 feet, 48.8 m, from 70 mph, 1.02 g. Chrono's car, on tyres that hold
        // 0.87 g in a bend, stops in 52.2 m, 7 % longer.
        let answer = try await ChronoVehicle().run(try spec(), .braking, from: 31.2928, timeout: 300)
        let stop = try #require(answer.stop)
        #expect(abs(stop.distance / 48.768 - 1) < 0.10, "\(stop.distance) m against 48.77")
    }

    @Test(.enabled(if: ChronoVehicle.isAvailable(), "vendor/chrono/bridge/crucible_vehicle is not built"))
    func theCarHoldsTheSkidpadWithinTenPercentOfWhatCarAndDriverMeasured() async throws {
        // The same road test: 0.87 g on the skidpad. Chrono's car holds 0.83 g on a circle of 300 feet, 4.5 % less.
        let answer = try await ChronoVehicle().run(try spec(), .skidpad, timeout: 300)
        let held = try #require(answer.skidpad).lateral / 9.80665
        #expect(abs(held / 0.87 - 1) < 0.10, "\(held) g against 0.87")
    }
}
