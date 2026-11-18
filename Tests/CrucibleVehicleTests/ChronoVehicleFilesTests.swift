import Foundation
import Testing

@testable import CrucibleVehicle

private let bridgeIsThere = ChronoVehicle.isAvailable()

/// A car from its published numbers, as the JSON files Chrono builds a wheeled vehicle from: the files, and the car driven.
@Suite(.serialized) struct ChronoVehicleFilesTests {
    /// Chrono's generic sedan (`vendor/chrono/src/data/vehicle/sedan`) told as a spec: its engine map, gears and final drive, its
    /// wheelbase and track; its weight split and centre's height, its tyre and its drag guessed for a mid-size sedan.
    static let sedan = VehicleSpec(
        name: "Chrono sedan", mass: 1700, frontShare: 0.55, centreHeight: 0.55, wheelbase: 2.776, frontTrack: 1.596, rearTrack: 1.596,
        torque: [[1000, 236.8], [1500, 355.2], [2000, 370], [4500, 370], [5000, 353.3], [6000, 294.4], [6500, 244.6]], maxRPM: 6500,
        gears: [3.774, 2.045, 1.276, 0.941, 0.784, 0.667], finalDrive: 5, shiftUp: 4500, shiftDown: 1500, drive: .rear,
        tire: .init(width: 245, aspect: 40, rim: 18, loadIndex: 97, friction: 0.8, rollingResistance: 0.015), frontBrake: 2000, rearBrake: 2000,
        dragCoefficient: 0.3, frontalArea: 2.2, sources: ["Chrono's sedan files; the rest guessed for this test"])

    @Test(.enabled(if: ChronoVehicle.isAvailable(), "vendor/chrono/bridge/crucible_vehicle is not built"))
    func onGravelTheStopIsLongerAsItsGripIsLess() async throws {
        // The tyre's grip on asphalt scaled by the surfaces' table: on gravel 0.55 of asphalt's 0.7, so the stop from 100 km/h is
        // 0.7 / 0.55 = 1.27 times as long, within 6 % (drag and rolling help both).
        let asphalt = try #require(try await ChronoVehicle().run(Self.sedan, .braking, from: 27.7778, timeout: 300).stop)
        let gravel = try #require(try await ChronoVehicle().run(Self.sedan, .braking, from: 27.7778, on: .gravel, timeout: 300).stop)
        #expect(abs(gravel.distance / asphalt.distance / (0.7 / 0.55) - 1) < 0.06, "\(gravel.distance) m against \(asphalt.distance) m")
    }

    @Test(.enabled(if: ChronoVehicle.isAvailable(), "vendor/chrono/bridge/crucible_vehicle is not built"))
    func onSandTheSedanAllButSticks() async throws {
        // On sand its tyres roll at 0.36 of their load and grip at 0.46, so the driven rear axle (45 % of the weight) pushes
        // little more than the front wheels' rolling holds back: in 40 s of full throttle under 72 km/h (53 now); on asphalt
        // past 180 (232 now).
        let sand = try await ChronoVehicle().run(Self.sedan, .acceleration, on: .sand, timeout: 300)
        let asphalt = try await ChronoVehicle().run(Self.sedan, .acceleration, timeout: 300)
        #expect(sand.top < 20 && asphalt.top > 50, "\(sand.top) and \(asphalt.top) m/s")
    }

    @Test func onSandTheTyreRollsAndGripsAsTheSurfacesTableSays() {
        // Sand against asphalt: rolling resistance 0.3 against 0.0125, grip 0.4 against 0.7; the sedan's 0.015 and 0.8 scale so.
        #expect(abs(ChronoVehicle.rolling(Self.sedan, on: .sand).tire.rollingResistance - 0.015 * 0.3 / 0.0125) < 1e-12)
        #expect(abs(ChronoVehicle.grip(Self.sedan, on: .sand) - 0.8 * 0.4 / 0.7) < 1e-12)
        #expect(ChronoVehicle.rolling(Self.sedan, on: .asphalt) == Self.sedan && abs(ChronoVehicle.grip(Self.sedan, on: .asphalt) - 0.8) < 1e-12)
    }

    @Test func theFilesHoldTheSpecInChronosTerms() throws {
        let files = ChronoVehicleFiles(Self.sedan).files
        #expect(Set(files.keys) == ["vehicle.json", "chassis.json", "front.json", "rear.json", "steering.json", "wheel.json", "brake_front.json",
                                    "brake_rear.json", "driveline.json", "engine.json", "transmission.json", "tire.json"])
        // Gears as the output's turns per input turn; the final drive the same way.
        let box = try #require(files["transmission.json"]?["Gear Box"] as? [String: Any])
        let ratios = try #require(box["Forward Gear Ratios"] as? [Double])
        #expect(zip(ratios, Self.sedan.gears).allSatisfy { abs($0 * $1 - 1) < 1e-12 })
        let gear = try #require((files["driveline.json"]?["Gear Ratio"] as? [String: Any])?["Conical Gear"] as? Double)
        #expect(abs(gear - 0.2) < 1e-12)
        // The chassis carries what the corners do not; its centre 0.45 of the wheelbase behind the front axle.
        let component = try #require((files["chassis.json"]?["Components"] as? [[String: Any]])?.first)
        let sprung = try #require(component["Mass"] as? Double)
        #expect(abs(sprung - (1700 - 4 * (13.2 + 11.5 + 5.143))) < 1e-9)
        let centre = try #require((component["Centroidal Frame"] as? [String: Any])?["Location"] as? [Double])
        #expect(abs(centre[0] - (0.05 * 2.776)) < 1e-12)
        // The tyre's radius from its marking: 9 inches of rim and 98 mm of sidewall.
        #expect(abs(Self.sedan.tire.radius - (18 * 0.0254 / 2 + 0.098)) < 1e-12)
    }

    @Test func aSpringCarriesItsCornerAtTheTemplatesHeight() throws {
        // The spring's free length less its static squeeze is the template's spring length: the corner rides where it was drawn.
        let suspension = ChronoVehicleFiles(Self.sedan).suspension(halfTrack: 0.798, cornerMass: 467.5, frequency: 1.3)
        let spring = try #require(suspension["Spring"] as? [String: Any])
        let (free, rate) = (try #require(spring["Free Length"] as? Double), try #require(spring["Spring Coefficient"] as? Double))
        let lever = (0.62 - 0.445) / (0.77 + 0.0001 - 0.445), bouncing = 467.5 - 13.2 - 11.5 - 5.143
        #expect(abs(free - bouncing * 9.81 / lever / rate - (0.04 * 0.04 + 0.1 * 0.1 + 0.5 * 0.5).squareRoot()) < 1e-9)
        // And bounces at 1.3 Hz through the arm's lever.
        #expect(abs((rate * lever * lever / bouncing).squareRoot() / (2 * .pi) - 1.3) < 1e-9)
    }

    @Test(.enabled(if: bridgeIsThere, "vendor/chrono/bridge/crucible_vehicle is not built"))
    func aCarFromItsSpecDrivesWithinWhatItsPowerAndGripAllow() async throws {
        // Chrono builds the sedan from the files and drives it: to 100 km/h no faster than its peak power, 370 N·m at 4500 rpm,
        // could give its kinetic energy, nor than its rear tyres' grip; it stops from 100 km/h at a tyre's deceleration.
        let answer = try await ChronoVehicle().run(Self.sedan, .acceleration, speeds: [27.7778], timeout: 300)
        let reached = try #require(answer.reached.first)
        let power = 370 * 4500 * 2 * Double.pi / 60
        #expect(abs(answer.mass - 1700) < 30 && reached.time > 0.5 * answer.mass * 27.7778 * 27.7778 / power, "\(answer.mass) kg, \(reached)")
        #expect(reached.time > 27.7778 / (0.45 * 9.81 * 1.3) && reached.time < 20, "\(reached)")
        let braking = try await ChronoVehicle().run(Self.sedan, .braking, from: 27.7778, timeout: 300)
        let stop = try #require(braking.stop)
        let deceleration = 27.7778 * 27.7778 / (2 * stop.distance) / 9.81
        #expect(deceleration > 0.6 && deceleration < 1.2, "\(deceleration) g over \(stop.distance) m")
    }
}
