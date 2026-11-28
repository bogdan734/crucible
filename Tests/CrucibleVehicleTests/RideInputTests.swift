import Foundation
import Testing

@testable import CrucibleVehicle

/// The driver's keys and stick turned into the car's controls: pedals and wheel moved at their rates, the wheel held within what
/// the speed allows.
@Suite struct RideInputTests {
    /// Holds `keys` with the stick at `stick` for `seconds` at `speed`, a step of 10 ms.
    private func hold(_ input: inout RideInput, _ keys: Set<RideInput.Key>, stick: RideInput.Stick? = nil, speed: Double = 0, for seconds: Double) {
        for _ in 0..<Int((seconds * 100).rounded()) { input.update(keys: keys, stick: stick, speed: speed, seconds: 0.01) }
    }

    @Test func aPedalGoesDownAndUpAtItsRate() {
        // A key pressed takes its pedal all the way in a quarter of a second and no sooner; let go, back in the same.
        var input = RideInput(wheelbase: 2.76)
        hold(&input, [.throttle], for: 0.1)
        #expect(abs(input.controls.throttle - 0.4) < 1e-9 && input.controls.brake == 0)
        hold(&input, [.throttle, .brake], for: 0.2)
        #expect(input.controls.throttle == 1 && abs(input.controls.brake - 0.8) < 1e-9)
        hold(&input, [], for: 0.25)
        #expect(input.controls.throttle == 0 && input.controls.brake == 0)
    }

    @Test func theWheelTurnsAtItsRateAndNoFurtherThanTheSpeedAllows() {
        // Standing, the left key turns the front wheels at 0.6 rad/s up to their 25°; at 30 m/s only as far as asks 10 m/s²,
        // atan(L a / v²), at once, so that the right key answers at once too; it takes them back through nought the other way;
        // let go, the wheel returns at the same rate.
        var input = RideInput(wheelbase: 2.76)
        hold(&input, [.left], for: 0.5)
        #expect(abs(input.controls.steer - 0.3) < 1e-9)
        hold(&input, [.left], for: 1)
        #expect(abs(input.controls.steer - 25 * .pi / 180) < 1e-9)
        let allowed = atan(2.76 * 10 / 900)
        hold(&input, [.left], speed: 30, for: 0.1)
        #expect(abs(input.controls.steer - allowed) < 1e-9, "\(input.controls.steer)")
        hold(&input, [.right], speed: 30, for: 0.05)
        #expect(abs(input.controls.steer - (allowed - 0.03)) < 1e-9, "\(input.controls.steer)")
        hold(&input, [.right], speed: 30, for: 1)
        #expect(abs(input.controls.steer + allowed) < 1e-9)
        hold(&input, [], speed: 30, for: 1)
        #expect(input.controls.steer == 0)
    }

    @Test func aStickAndKeysTogetherTakeTheFurtherOfEach() {
        // The triggers set the pedals at once and the stick the wheel's share of its allowed angle; with keys too, each pedal goes
        // as far as the further of the two asks, and the wheel to the sum, no further than allowed.
        var input = RideInput(wheelbase: 2.76)
        hold(&input, [], stick: RideInput.Stick(throttle: 0.3, brake: 0.1, steer: -0.5), for: 0.01)
        #expect(input.controls.throttle == 0.3 && input.controls.brake == 0.1 && abs(input.controls.steer + 0.5 * 25 * .pi / 180) < 1e-9)
        hold(&input, [.throttle, .left], stick: RideInput.Stick(throttle: 0.3, brake: 0.1, steer: 0.8), for: 2)
        #expect(input.controls.throttle == 1 && input.controls.brake == 0.1 && abs(input.controls.steer - 25 * .pi / 180) < 1e-9)
        // At 30 m/s the stick's half is half of what that speed allows.
        var fast = RideInput(wheelbase: 2.76)
        hold(&fast, [], stick: RideInput.Stick(throttle: 0, brake: 0, steer: 0.5), speed: 30, for: 0.01)
        #expect(abs(fast.controls.steer - 0.5 * atan(2.76 * 10 / 900)) < 1e-12)
    }
}
