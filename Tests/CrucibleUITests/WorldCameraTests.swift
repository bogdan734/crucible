import CrucibleWorld
import Foundation
import Testing
import simd

@testable import CrucibleUI

/// The eye of the world view: where it stands over a place and from orbit, how it is moved, and where the Sun is in the place's frame.
@Suite struct WorldCameraTests {
    private let none: (Double, Double) -> Double? = { _, _ in nil }

    @Test func theEyeOverAPlaceLooksAtItFromAboveItsGround() {
        let camera = WorldCamera.overPlace(ground: 130)
        let view = camera.view(sun: [0, 0, 1], ground: none)
        #expect(abs(simd_length(view.eye - camera.target) - 800) < 1e-9 && view.eye.z > 130)
        #expect(simd_dot(view.forward, simd_normalize(camera.target - view.eye)) > 1 - 1e-12)
        #expect(view.up == [0, 0, 1])
    }

    @Test func orbitingKeepsTheDistanceAndStopsAtTheHorizonAndTheZenith() {
        var camera = WorldCamera.overPlace(ground: 0)
        camera.orbit(deltaYaw: 1, deltaPitch: -5)
        #expect(camera.pitch == 0.02 && abs(camera.yaw - (-1.4)) < 1e-12)
        camera.orbit(deltaYaw: 0, deltaPitch: 5)
        #expect(camera.pitch == Double.pi / 2 - 0.01)
        #expect(abs(simd_length(camera.eye - camera.target) - 800) < 1e-9)
    }

    @Test func zoomingOverAPlaceScalesTheDistanceWithinItsRange() {
        var camera = WorldCamera.overPlace(ground: 0)
        camera.zoom(factor: 0.5)
        #expect(camera.distance == 400)
        camera.zoom(factor: 1e-9)
        #expect(camera.distance == 5)
        camera.zoom(factor: 1e12)
        #expect(camera.distance == 400_000)
    }

    @Test func zoomingFromOrbitScalesTheHeightAboveTheSeaNotTheDistanceFromTheCentre() {
        var camera = WorldCamera.fromOrbit
        let altitude = camera.distance - WorldSky.groundRadius
        camera.zoom(factor: 0.5)
        #expect(abs(camera.distance - WorldSky.groundRadius - altitude / 2) < 1e-6)
        camera.zoom(factor: 1e-9)
        #expect(abs(camera.distance - WorldSky.groundRadius - 10_000) < 1e-6)
        camera.zoom(factor: 1e9)
        #expect(abs(camera.distance - WorldSky.groundRadius - 36_000_000) < 1e-6)
    }

    @Test func theEyeOverAPlaceIsKeptAboveTheGroundUnderIt() {
        var camera = WorldCamera.overPlace(ground: 0)
        camera.orbit(deltaYaw: 0, deltaPitch: -5)
        // The ground under the eye is a hill at 500 m: the eye rises to it and stays clear of it.
        let view = camera.view(sun: [0, 0, 1], ground: { _, _ in 500 })
        #expect(view.eye.z == 500 + WorldCamera.clearance)
        // Off the ground the field knows, the eye is where the orbit puts it.
        #expect(camera.view(sun: [0, 0, 1], ground: none).eye == camera.eye)
    }

    @Test func fromOrbitTheEyeLooksAtTheEarthsCentreWithNorthUp() {
        let camera = WorldCamera.fromOrbit
        let view = camera.view(sun: [0, 0, 1], ground: none)
        #expect(abs(simd_length(view.eye - SIMD3(0, 0, -WorldSky.groundRadius)) - 25_000_000) < 1e-3)
        #expect(simd_dot(view.forward, simd_normalize(SIMD3(0, 0, -WorldSky.groundRadius) - view.eye)) > 1 - 1e-12)
        #expect(view.up == [0, 1, 0] && view.eye.z > 0)
    }

    @Test func theSunAtNoonOnTheEquatorOnTheEquinoxStandsAlmostOverhead() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 12))!
        let site = WorldSite(latitude: 0, longitude: 0, height: 0, date: noon, weather: WorldWeather.presets[0])
        let sun = WorldCamera.sunDirection(at: site)
        #expect(sun.z > 0.99 && abs(simd_length(sun) - 1) < 1e-12, "\(sun)")
        // Six hours on the Sun is in the west, low: the east component is negative and the Sun is near the horizon.
        let evening = calendar.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 18))!
        let low = WorldCamera.sunDirection(at: WorldSite(latitude: 0, longitude: 0, height: 0, date: evening, weather: WorldWeather.presets[0]))
        #expect(low.x < -0.95 && abs(low.z) < 0.1, "\(low)")
    }

    @Test func theModelIsSeenFromTheWorldsEyeWithItsFloorOnTheGroundAndOnlyFromNear() throws {
        var camera = WorldCamera.overPlace(ground: 120)
        camera.zoom(factor: 0.01)
        let view = camera.view(sun: [0, 0, 1], ground: none)
        let seen = try #require(OrbitCamera(seeing: view, groundAtPlace: 120, within: 3000))
        // The same eye, the same way of looking, with the ground taken for the floor of the model.
        #expect(simd_length(seen.position - SIMD3<Float>(view.eye - SIMD3(0, 0, 120))) < 1e-3)
        #expect(simd_length(simd_normalize(seen.target - seen.position) - SIMD3<Float>(view.forward)) < 1e-5)
        #expect(seen.fieldOfView == Float(view.fieldOfView))
        // A kilometre and a half off it is still drawn; 4 km off it is a speck and is left out.
        camera.zoom(factor: 300)
        #expect(OrbitCamera(seeing: camera.view(sun: [0, 0, 1], ground: none), groundAtPlace: 120, within: 3000) != nil)
        camera.zoom(factor: 3)
        #expect(OrbitCamera(seeing: camera.view(sun: [0, 0, 1], ground: none), groundAtPlace: 120, within: 3000) == nil)
    }
}
