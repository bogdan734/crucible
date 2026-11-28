import AppKit
import CrucibleVehicle
import Foundation
import SwiftUI
import Testing

@testable import CrucibleUI

/// The ride window: its keys on both layouts, its frames driving the time between them, and what it draws.
@MainActor @Suite(.serialized) struct RideModelTests {
    @Test func theArrowsAndWASDOnEitherLayoutAreTheDrivesKeys() {
        #expect(RideModel.key(for: .upArrow) == .throttle && RideModel.key(for: "w") == .throttle && RideModel.key(for: "ц") == .throttle)
        #expect(RideModel.key(for: .downArrow) == .brake && RideModel.key(for: "S") == .brake && RideModel.key(for: "ы") == .brake)
        #expect(RideModel.key(for: .leftArrow) == .left && RideModel.key(for: "a") == .left && RideModel.key(for: "Ф") == .left)
        #expect(RideModel.key(for: .rightArrow) == .right && RideModel.key(for: "d") == .right && RideModel.key(for: "в") == .right)
        #expect(RideModel.key(for: "q") == nil && RideModel.key(for: .space) == nil)
    }

    @Test func framesDriveTheTimeBetweenThemWithTheKeysHeld() {
        // The first frame drives nothing; with the throttle held, two seconds of frames at 120 a second drive two seconds and
        // pull the car away; let go and restarted, it is back on the line, still.
        let model = RideModel(seed: 5), start = Date()
        model.frame(at: start)
        #expect(model.session.car.state.time == 0)
        model.hold(.throttle, down: true)
        for frame in 1...240 { model.frame(at: start.addingTimeInterval(Double(frame) / 120)) }
        #expect(abs(model.session.car.state.time - 2) < 0.011 && model.session.car.speed > 5 && model.keys == [.throttle])
        model.hold(.throttle, down: false)
        model.restart()
        #expect(model.keys.isEmpty && model.session.car.speed == 0 && model.session.recording.samples.isEmpty)
        let seed = model.seed
        model.newTrack()
        #expect(model.session.track.seed != RideTrack(seed: seed).seed || model.seed != seed)
    }

    @Test func itDrawsTheRoadTheCarAndTheReadout() throws {
        // Off screen: the grass, the grey road under the car, the red car at the bottom third's middle, and the readout's text.
        let image = try hostedSnapshot(RideView(), size: CGSize(width: 640, height: 480), name: "ride"), scale = Double(image.pixelsWide) / 640
        func color(_ x: Double, _ y: Double) -> NSColor? { image.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.deviceRGB) }
        let (middle, road, grass) = (color(320, 480 * 0.66), color(320 + 18, 480 * 0.66 - 20), color(630, 470))
        #expect((middle?.redComponent ?? 0) > 0.6 && (middle?.greenComponent ?? 1) < 0.3, "\(String(describing: middle))")
        #expect(abs((road?.redComponent ?? 0) - (road?.greenComponent ?? 1)) < 0.05 && (road?.redComponent ?? 0) < 0.5, "\(String(describing: road))")
        #expect((grass?.greenComponent ?? 0) > (grass?.redComponent ?? 1) || (grass?.greenComponent ?? 0) > 0.4, "\(String(describing: grass))")
        #expect(image.darkPixels > 200)
    }
}
