import CrucibleWorld
import Foundation
import simd

/// A drive round a track: the car set on its start line facing along it, the driver's keys and stick, the drive kept, the laps
/// timed as the car crosses the line going forwards. Real time is driven a hundredth of a second at a time, what is left over
/// waiting for the next call, and a call never drives more than a tenth of a second, so a stalled frame does not throw the car a
/// second on. A wheel whose contact is off the road stands on grass.
public struct RideSession: Sendable {
    public private(set) var car: RideCar
    public let track: RideTrack
    public private(set) var input: RideInput
    public private(set) var recording: RideRecording
    /// s each lap took.
    public private(set) var laps: [Double] = []
    /// The time owed and not yet driven, where the lap under way began, and how far along the track the car was at the last tick.
    private var owed = 0.0, lapStart = 0.0, along = 0.0

    public init(spec: VehicleSpec, track: RideTrack) {
        let start = track.point(along: 0)
        var car = RideCar(spec: spec)
        car.state.position = SIMD3(start.position.x, start.position.y, car.state.position.z)
        car.state.attitude = simd_quatd(angle: start.heading, axis: [0, 0, 1])
        (self.car, self.track, input, recording) = (car, track, RideInput(wheelbase: spec.wheelbase), RideRecording(car))
    }

    /// The fastest lap, s.
    public var best: Double? { laps.min() }

    /// s into the lap under way.
    public var lapTime: Double { car.state.time - lapStart }

    /// Drives on by `seconds` of real time, a tenth of a second at most, with `keys` held and the controller's `stick`.
    public mutating func advance(_ seconds: Double, keys: Set<RideInput.Key>, stick: RideInput.Stick?) {
        owed += min(seconds, 0.1)
        while owed >= 0.01 - 1e-12 {
            owed -= 0.01
            input.update(keys: keys, stick: stick, speed: car.speed, seconds: 0.01)
            car.surfaces = (0..<4).map { surface(under: $0) }
            recording.drive(&car, controls: input.controls)
            let now = track.nearest(to: SIMD2(car.state.position.x, car.state.position.y)).along
            if along > 0.75 * track.length, now < 0.25 * track.length {
                laps.append(car.state.time - lapStart)
                lapStart = car.state.time
            }
            along = now
        }
    }

    /// Sets the car down still at `position` facing `heading`, its lap begun again.
    public mutating func place(at position: SIMD2<Double>, heading: Double) {
        var placed = RideCar(spec: car.spec)
        placed.state.position = SIMD3(position.x, position.y, placed.state.position.z)
        placed.state.attitude = simd_quatd(angle: heading, axis: [0, 0, 1])
        placed.state.time = car.state.time
        (car, lapStart, along) = (placed, placed.state.time, track.nearest(to: position).along)
    }

    /// What wheel `index`'s contact stands on: the road within half its width of the centreline, grass beyond.
    private func surface(under index: Int) -> WorldSurface {
        let spec = car.spec, behind = spec.frontShare * spec.wheelbase, ahead = spec.wheelbase - behind
        let x = index < 2 ? ahead : -behind, y = (index < 2 ? spec.frontTrack : spec.rearTrack) / 2 * (index % 2 == 0 ? 1 : -1)
        let contact = car.state.position + car.state.attitude.act(SIMD3(x, y, 0))
        return abs(track.nearest(to: SIMD2(contact.x, contact.y)).across) <= track.width / 2 ? .asphalt : .grass
    }
}
