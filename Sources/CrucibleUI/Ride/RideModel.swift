import CrucibleVehicle
import Foundation
import GameController
import Observation
import SwiftUI

/// The ride window's state: the drive round a track made from a seed, the keys held, and the clock of the frames that drive it.
/// The arrows and W A S D — on a Russian layout Ц Ф Ы В — are the throttle, the wheel and the brake; a game controller's right
/// trigger, left trigger and left stick, when one is there, too.
@MainActor @Observable final class RideModel {
    private(set) var session: RideSession
    private(set) var seed: UInt64
    private(set) var keys: Set<RideInput.Key> = []
    private var last: Date?

    init(seed: UInt64 = 1) {
        self.seed = seed
        session = RideSession(spec: .bmw335iE92, track: RideTrack(seed: seed))
    }

    /// The key of the drive that `key` is, if it is one.
    static func key(for key: KeyEquivalent) -> RideInput.Key? {
        switch key {
        case .upArrow, "w", "W", "ц", "Ц": .throttle
        case .downArrow, "s", "S", "ы", "Ы": .brake
        case .leftArrow, "a", "A", "ф", "Ф": .left
        case .rightArrow, "d", "D", "в", "В": .right
        default: nil
        }
    }

    func hold(_ key: RideInput.Key, down: Bool) {
        if down { keys.insert(key) } else { keys.remove(key) }
    }

    /// Drives the time since the last frame, the first frame driving none.
    func frame(at date: Date) {
        let seconds = last.map { date.timeIntervalSince($0) } ?? 0
        last = date
        session.advance(seconds, keys: keys, stick: Self.stick())
    }

    /// The car back on the line of the same track.
    func restart() {
        session = RideSession(spec: session.car.spec, track: session.track)
        last = nil
    }

    /// A track from another seed.
    func newTrack() {
        seed = UInt64.random(in: 1...999_999)
        session = RideSession(spec: session.car.spec, track: RideTrack(seed: seed))
        last = nil
    }

    /// The controller's right trigger as the throttle, the left as the brake and the left stick as the wheel, left positive.
    private static func stick() -> RideInput.Stick? {
        guard let pad = GCController.current?.extendedGamepad else { return nil }
        return RideInput.Stick(throttle: Double(pad.rightTrigger.value), brake: Double(pad.leftTrigger.value), steer: Double(-pad.leftThumbstick.xAxis.value))
    }
}
