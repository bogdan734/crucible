import Foundation
import Testing

@testable import CrucibleRocket

/// Commercial motors from their RASP files: reading one, finding one by name, and the catalog against what ThrustCurve.org states of
/// each (`Validation/refs/motors.json`).
@Suite struct RocketCatalogMotorTests {
    private func read(_ text: String) throws(RocketError) -> RocketCatalogMotor {
        try RocketCatalogMotor(manufacturer: "Maker", designation: "X10", commonName: "X10", rasp: text)
    }

    @Test func aRaspFileReadsAsWritten() throws {
        // Comments, a header with three delays and a comment after it, Windows line ends, a point led by spaces; the curve gains its
        // start at nothing.
        let motor = try read("; a test motor\r\nX10 24 95 3-5-7 0.02 0.05 Maker ; made up\r\n   0.1 10\r\n0.5 20\r\n\r\n1.0 0\r\n")
        #expect(motor.diameter == 0.024 && motor.length == 0.095 && motor.delays == [3, 5, 7], "\(motor)")
        #expect(motor.propellantMass == 0.02 && motor.totalMass == 0.05)
        #expect(motor.times == [0, 0.1, 0.5, 1.0] && motor.thrust == [0, 10, 20, 0], "\(motor)")
        // The area under it, straight between points: 0.5 + 6 + 5 = 11.5 N·s.
        #expect(abs(motor.totalImpulse - 11.5) < 1e-12)
        // As an engine it burns its propellant in step with its thrust, all of it by burnout, with the same thrust at any height.
        let engine = motor.engine
        #expect(abs(engine.propellantMass - 0.02) < 1e-15 && engine.exitArea == 0 && engine.burnTime == 1)
        let middle = engine.at(0.3)
        #expect(abs(middle.thrust - 15) < 1e-12 && abs(middle.massFlow / middle.thrust - 0.02 / 11.5) < 1e-15, "\(middle)")
        // A plugged motor has no delays, and a curve that starts at 0 s starts there; some files put commas between the delays.
        let plugged = try read("X10 29 100 P 0.05 0.1 Maker\n0 30\n2 0\n")
        #expect(plugged.delays.isEmpty && plugged.times == [0, 2] && plugged.thrust == [30, 0], "\(plugged)")
        #expect(try read("X10 29 128 7,10,13 0.0625 0.1282 RCS/Aerotech\n0.5 80\n1.8 0\n").delays == [7, 10, 13])
    }

    @Test func aBrokenFileSaysWhichLine() {
        // Nothing but a comment, a header and no points, or points with no thrust: line 0.
        #expect(throws: RocketError.motorFile(line: 0)) { try read("; nothing\n") }
        #expect(throws: RocketError.motorFile(line: 0)) { try read("X10 24 95 3 0.02 0.05 Maker\n") }
        #expect(throws: RocketError.motorFile(line: 0)) { try read("X10 24 95 3 0.02 0.05 Maker\n0.5 0\n") }
        // A header short of its maker, with delays that are no numbers, or with more propellant than the loaded motor weighs.
        #expect(throws: RocketError.motorFile(line: 2)) { try read(";\nX10 24 95 3 0.02 0.05\n0.1 10\n") }
        #expect(throws: RocketError.motorFile(line: 1)) { try read("X10 24 95 S-M-L 0.02 0.05 Maker\n0.1 10\n") }
        #expect(throws: RocketError.motorFile(line: 1)) { try read("X10 24 95 3 0.06 0.05 Maker\n0.1 10\n") }
        // A point of one number or of three, time running back or standing, thrust below nothing or without end.
        #expect(throws: RocketError.motorFile(line: 2)) { try read("X10 24 95 3 0.02 0.05 Maker\n0.1\n") }
        #expect(throws: RocketError.motorFile(line: 2)) { try read("X10 24 95 3 0.02 0.05 Maker\n0.1 10 3\n") }
        #expect(throws: RocketError.motorFile(line: 3)) { try read("X10 24 95 3 0.02 0.05 Maker\n0.5 10\n0.4 5\n") }
        #expect(throws: RocketError.motorFile(line: 3)) { try read("X10 24 95 3 0.02 0.05 Maker\n0.5 10\n0.5 5\n") }
        #expect(throws: RocketError.motorFile(line: 2)) { try read("X10 24 95 3 0.02 0.05 Maker\n0.5 -1\n") }
        #expect(throws: RocketError.motorFile(line: 2)) { try read("X10 24 95 3 0.02 0.05 Maker\n0.5 inf\n") }
    }

    @Test func theCatalogFindsAMotorByItsName() {
        // By designation or common name in any case, with or without the delay after a dash.
        #expect(RocketMotorCatalog.named("c6")?.designation == "C6")
        #expect(RocketMotorCatalog.named("C6-5")?.designation == "C6")
        #expect(RocketMotorCatalog.named("H128W-14A")?.designation == "H128W")
        #expect(RocketMotorCatalog.named("648J285-15A")?.commonName == "J285")
        #expect(RocketMotorCatalog.named("J285")?.designation == "648J285-15A")
        #expect(RocketMotorCatalog.named("Z9") == nil)
        // Each motor answers to both its names, so no two share one.
        for motor in RocketMotorCatalog.motors {
            #expect(RocketMotorCatalog.named(motor.designation) == motor && RocketMotorCatalog.named(motor.commonName) == motor, "\(motor.designation)")
        }
    }

    private struct Reference: Decodable {
        struct Motor: Decodable {
            var designation: String
            var commonName: String
            var totImpulseNs: Double
            var propWeightG: Double
            var diameterMm: Double
        }
        var motors: [Motor]
    }

    @Test func theMotorsKeepThrustCurvesImpulse() throws {
        // Each motor's curve holds the total impulse ThrustCurve.org states for it within 3 % (G80T, H128W and I284W within 2.8 %, the
        // other eight within 0.4 %), falls in the class its name says, burns the propellant stated within 5 %, the rule its file was
        // picked by, and has the stated diameter.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/motors.json")
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
        #expect(reference.motors.map(\.designation) == RocketMotorCatalog.motors.map(\.designation))
        for stated in reference.motors {
            let motor = try #require(RocketMotorCatalog.named(stated.designation), "\(stated.designation)")
            #expect(abs(motor.totalImpulse / stated.totImpulseNs - 1) < 0.03, "\(stated.designation): \(motor.totalImpulse) N·s against \(stated.totImpulseNs)")
            #expect(RocketSolidMotor.impulseClass(motor.totalImpulse) == String(stated.commonName.prefix(1)), "\(stated.designation)")
            #expect(abs(motor.propellantMass * 1000 / stated.propWeightG - 1) < 0.05, "\(stated.designation): \(motor.propellantMass) kg")
            #expect(abs(motor.diameter * 1000 - stated.diameterMm) < 0.5, "\(stated.designation): \(motor.diameter) m")
        }
    }
}
