import Foundation
import Testing

@testable import CrucibleDrone

/// A brushless motor of the first order and a drive of motor, controller and propeller, against their formulas.
@Suite struct MotorTests {
    /// A motor of 920 rpm a volt, 0.1 Ω and 0.5 A unloaded: a 2216 of the size quadcopters of 450 mm use (numbers of the class,
    /// not of one motor's sheet).
    private let motor = Motor(kv: 920, resistance: 0.1, noLoadCurrent: 0.5)

    private func propeller() throws -> Propeller {
        try Propeller(uiuc: "0.15 0.109 21.11\n0.50 0.223 17.06\n0.75 0.197 10.27\n1.00 0.042 5.04", diameter: 0.254, airfoil: .apcSlowFlyer)
    }

    @Test func aMotorFollowsItsThreeNumbers() {
        // Kv in rad/s a volt; on 14.8 V, unloaded where its current is its no-load current: Kv (V − I₀R) = 1418.4 rad/s, 13 544 rpm.
        #expect(abs(motor.velocityConstant - 920 * Double.pi / 30) < 1e-12)
        let free = motor.velocityConstant * (14.8 - 0.5 * 0.1)
        #expect(abs(motor.current(speed: free, voltage: 14.8) - 0.5) < 1e-12 && abs(motor.torque(speed: free, voltage: 14.8)) < 1e-12)
        // Held still: 148 A, and (148 − 0.5) / Kv of torque.
        #expect(abs(motor.current(speed: 0, voltage: 14.8) - 148) < 1e-9 && abs(motor.torque(speed: 0, voltage: 14.8) - 147.5 / motor.velocityConstant) < 1e-12)
        // At half its free speed, half the voltage is the winding's: (14.8 − 7.375) / 0.1 = 74.25 A.
        #expect(abs(motor.current(speed: free / 2, voltage: 14.8) - 74.25) < 1e-9)
        // Its best efficiency is at √(I₀V/R) = 8.602 A, and is (1 − √(I₀R/V))² there; none of the currents round it does better.
        let best = motor.bestCurrent(voltage: 14.8), peak = motor.efficiency(current: best, voltage: 14.8)
        #expect(abs(best - (0.5 * 14.8 / 0.1).squareRoot()) < 1e-12 && abs(peak - pow(1 - (0.5 * 0.1 / 14.8).squareRoot(), 2)) < 1e-12)
        #expect(stride(from: 1.0, through: 60, by: 0.5).allSatisfy { motor.efficiency(current: $0, voltage: 14.8) <= peak + 1e-15 })
        #expect(motor.efficiency(current: 0.4, voltage: 14.8) == 0 && motor.efficiency(current: 5, voltage: 0) == 0)
    }

    @Test func aDriveSettlesWhereTheMotorsTorqueIsThePropellers() throws {
        let drive = Drive(motor: motor, propeller: try propeller())
        let half = drive.settle(throttle: 0.5, battery: 14.8)
        // The motor's torque at that speed and voltage is the propeller's, and the power balances: the shaft's is the propeller's.
        let omega = half.rpm * .pi / 30
        #expect(abs(motor.torque(speed: omega, voltage: half.motorVoltage) - half.torque) < 1e-6 * half.torque)
        #expect(abs(half.shaftPower - half.torque * omega) < 1e-4 * half.shaftPower && half.motorVoltage == 7.4)
        // The battery gives the throttle's share of the motor's current: the same power at twice the voltage.
        #expect(abs(half.batteryCurrent - half.motorCurrent / 2) < 1e-12 && abs(half.batteryPower - half.motorCurrent * 7.4) < 1e-9)
        // More throttle, more speed and thrust, and the speed stays under the motor's free speed.
        let full = drive.settle(throttle: 1, battery: 14.8)
        #expect(full.rpm > half.rpm && full.thrust > half.thrust && full.rpm < 920 * 14.8 && half.rpm > 0)
        #expect(drive.settle(throttle: 1.5, battery: 14.8) == full && drive.settle(throttle: -1, battery: 14.8) == drive.settle(throttle: 0, battery: 14.8))
        // At nought throttle nothing turns or flows.
        #expect(drive.settle(throttle: 0, battery: 14.8) == Drive.Point(rpm: 0, thrust: 0, torque: 0, motorCurrent: 0, motorVoltage: 0, shaftPower: 0, batteryCurrent: 0, batteryPower: 0))
        // The controller's resistance takes its share of the voltage: less speed for the same throttle.
        let lossy = Drive(motor: motor, propeller: try propeller(), controllerResistance: 0.05).settle(throttle: 0.5, battery: 14.8)
        #expect(lossy.rpm < half.rpm && abs(lossy.motorVoltage - (7.4 - 0.05 * lossy.motorCurrent)) < 1e-12)
        // In a stream the propeller takes less torque, so the motor turns faster.
        #expect(drive.settle(throttle: 0.5, battery: 14.8, speed: 8).rpm > half.rpm)
        // A motor too weak to start the propeller: a no-load current above what the voltage drives, and nothing turns.
        let weak = Drive(motor: Motor(kv: 920, resistance: 10, noLoadCurrent: 5), propeller: try propeller()).settle(throttle: 0.2, battery: 14.8)
        #expect(weak.rpm == 0 && weak.thrust == 0 && abs(weak.motorCurrent - 0.296) < 1e-12)
    }
}
