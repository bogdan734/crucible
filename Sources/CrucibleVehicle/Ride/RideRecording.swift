import Foundation
import simd

/// A drive kept: the controls the car was driven with every hundredth of a second and the state they led it to, so that a lap can
/// be told as numbers, written out as CSV and driven again exactly — each hundredth is ten steps of a millisecond under its
/// controls, and the same steps from the same start come to the same states to the last bit.
public struct RideRecording: Sendable {
    public struct Sample: Sendable, Equatable {
        /// s from the start.
        public var time: Double
        public var controls: RideCar.Controls
        public var state: RideCar.State
        public var rpm: Double
    }

    public private(set) var samples: [Sample] = []
    private let start: RideCar

    /// A recording of what `car` does from now on.
    public init(_ car: RideCar) { start = car }

    /// Drives `car` a hundredth of a second under `controls` and keeps the sample.
    public mutating func drive(_ car: inout RideCar, controls: RideCar.Controls) {
        for _ in 0..<10 { car.step(0.001, controls: controls) }
        samples.append(Sample(time: car.state.time - start.state.time, controls: controls, state: car.state, rpm: car.engineRPM))
    }

    /// The states a car from where this one began goes through under the kept controls.
    public func replay() -> [RideCar.State] {
        var car = start
        return samples.map { sample in
            for _ in 0..<10 { car.step(0.001, controls: sample.controls) }
            return car.state
        }
    }

    /// A row a sample under a header naming each column with its unit: the body's place, its speed along the ground, its heading
    /// from the x axis, its roll — positive with its left side up — and its pitch — positive nose up —, the controls, the gear
    /// and the engine's speed; numbers to six figures.
    public var csv: String {
        let header = "time_s,x_m,y_m,z_m,speed_ms,heading_rad,roll_rad,pitch_rad,throttle,brake,steer_rad,gear,rpm"
        let rows = samples.map { sample -> String in
            let s = sample.state, forward = s.attitude.act(SIMD3(1, 0, 0)), left = s.attitude.act(SIMD3(0, 1, 0))
            let numbers = [
                sample.time, s.position.x, s.position.y, s.position.z, simd_length(SIMD2(s.velocity.x, s.velocity.y)), atan2(forward.y, forward.x),
                asin(min(max(left.z, -1), 1)), asin(min(max(forward.z, -1), 1)), sample.controls.throttle, sample.controls.brake, sample.controls.steer,
            ]
            return (numbers.map { String(format: "%.6g", $0) } + [String(s.gear), String(format: "%.6g", sample.rpm)]).joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }
}
