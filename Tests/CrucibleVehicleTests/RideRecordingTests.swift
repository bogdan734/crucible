import Foundation
import Testing
import simd

@testable import CrucibleVehicle

/// A drive kept every hundredth of a second, told as CSV and driven again.
@Suite struct RideRecordingTests {
    /// Three seconds of a drive that pulls away and weaves.
    private func drive() -> (RideRecording, RideCar) {
        var car = RideCar(spec: .bmw335iE92)
        var recording = RideRecording(car)
        for tick in 0..<300 {
            let t = Double(tick) / 100
            recording.drive(&car, controls: RideCar.Controls(throttle: min(t, 0.8), brake: t > 2.5 ? 0.3 : 0, steer: 0.1 * sin(3 * t)))
        }
        return (recording, car)
    }

    @Test func aDriveIsKeptEveryHundredthAndDrivenAgainExactly() {
        // 300 samples at 0.01 s apart, the last one the car as it ended; the kept controls drive a fresh car from where it began
        // through the very same states, to the last bit.
        let (recording, car) = drive()
        #expect(recording.samples.count == 300 && abs(recording.samples[0].time - 0.01) < 1e-12 && abs(recording.samples[299].time - 3) < 1e-9)
        #expect(recording.samples[299].state == car.state && car.speed > 1)
        #expect(recording.replay() == recording.samples.map(\.state))
    }

    @Test func itsCSVHasAHeaderAndARowForEachSampleThatReadsBack() {
        // A header with each column's unit, then a row a sample; read back, the times, speeds, headings, controls, gears and engine
        // speeds are the samples' to six figures; the nose is up while it pulls away and down once it brakes.
        let (recording, _) = drive()
        let lines = recording.csv.split(separator: "\n").map(String.init)
        #expect(lines[0] == "time_s,x_m,y_m,z_m,speed_ms,heading_rad,roll_rad,pitch_rad,throttle,brake,steer_rad,gear,rpm" && lines.count == 301)
        let columns = lines[0].split(separator: ",").count
        for (line, sample) in zip(lines.dropFirst(), recording.samples) {
            let numbers = line.split(separator: ",").compactMap { Double($0) }
            let state = sample.state, speed = simd_length(SIMD2(state.velocity.x, state.velocity.y))
            #expect(numbers.count == columns && abs(numbers[0] - sample.time) < 1e-5 * max(sample.time, 1) && abs(numbers[4] - speed) <= 1e-5 * max(speed, 1e-3))
            #expect(numbers[11] == Double(state.gear) && abs(numbers[12] - sample.rpm) <= 1e-5 * sample.rpm && numbers[8] == sample.controls.throttle)
            let forward = state.attitude.act(SIMD3(1, 0, 0)), heading = atan2(forward.y, forward.x)
            #expect(abs(numbers[5] - heading) <= 1e-5 * max(abs(heading), 1e-3) && numbers[9] == sample.controls.brake && abs(numbers[10] - sample.controls.steer) <= 1e-5 * max(abs(sample.controls.steer), 1e-4))
        }
        let pitches = lines.dropFirst().map { line in Double(line.split(separator: ",")[7]) ?? .nan }
        #expect(pitches[50..<200].allSatisfy { $0 > 0 } && pitches[280..<300].allSatisfy { $0 < 0 }, "\(pitches[50]) \(pitches[290])")
    }
}
