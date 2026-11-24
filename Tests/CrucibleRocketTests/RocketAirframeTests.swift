import Foundation
import Testing
import CrucibleWorld

@testable import CrucibleRocket

/// The airframe by Barrowman: what each part adds to the normal force and where, the centre of pressure, the drag.
@Suite struct RocketAirframeTests {
    /// A model rocket of 25 mm: a nose of `shape` 70 mm long, 300 mm of tube, three fins of 50 mm root, 25 mm tip, 40 mm span and 25 mm
    /// of sweep at the tube's end.
    private func model(_ shape: RocketAirframe.NoseShape = .ogive) -> RocketAirframe {
        RocketAirframe(
            nose: .init(shape: shape, length: 0.07, diameter: 0.025), sections: [.tube(length: 0.3)],
            fins: [.init(count: 3, rootChord: 0.05, tipChord: 0.025, span: 0.04, sweep: 0.025, position: 0.32, thickness: 0.002)], roughness: 20e-6)
    }

    @Test func theNoseCarriesTwoAndItsShapeSetsWhere() throws {
        // Barrowman: any nose has a normal force slope of 2 per radian; a cone acts at two thirds of its length, an ogive at 0.466, a
        // parabola at a half.
        for (shape, share) in [(RocketAirframe.NoseShape.cone, 2.0 / 3), (.ogive, 0.466), (.parabola, 0.5)] {
            let nose = try #require(model(shape).components.first)
            #expect(nose.normalForceSlope == 2 && abs(nose.centre - share * 0.07) < 1e-12, "\(shape): \(nose)")
        }
    }

    @Test func unsweptRectangularFinsActAtAQuarterOfTheirChord() throws {
        // Fins of one chord c with nothing swept act a quarter chord behind their leading edge, as thin-wing theory has it.
        var frame = model()
        frame.fins = [.init(count: 4, rootChord: 0.04, tipChord: 0.04, span: 0.03, sweep: 0, position: 0.33, thickness: 0.002)]
        let fins = try #require(frame.components.last)
        #expect(abs(fins.centre - (0.33 + 0.01)) < 1e-12, "\(fins)")
        // Their slope: 4N(S/d)² over 1 + √(1 + (2l/(c_r+c_t))²), the body's interference 1 + R/(S+R); l is the mid-chord line, the span.
        let interference: Double = 1 + 0.0125 / (0.03 + 0.0125), lift: Double = 4 * 4 * pow(0.03 / 0.025, 2)
        let spread: Double = 1 + (1 + pow(2 * 0.03 / 0.08, 2)).squareRoot()
        let expected = interference * lift / spread
        #expect(abs(fins.normalForceSlope - expected) < 1e-12, "\(fins.normalForceSlope) against \(expected)")
        // Swept back by 20 mm into a parallelogram, its mean chord sits at half span: they act a quarter chord behind its leading
        // edge there, 10 mm back, and their mid-chord line is √(S² + 20²) mm long.
        frame.fins = [.init(count: 4, rootChord: 0.04, tipChord: 0.04, span: 0.03, sweep: 0.02, position: 0.33, thickness: 0.002)]
        let swept = try #require(frame.components.last)
        let line: Double = (0.03 * 0.03 + 0.02 * 0.02).squareRoot()
        let leaning = interference * lift / (1 + (1 + pow(2 * line / 0.08, 2)).squareRoot())
        #expect(abs(swept.centre - (0.33 + 0.01 + 0.01)) < 1e-12 && abs(swept.normalForceSlope - leaning) < 1e-12, "\(swept)")
    }

    @Test func aBoattailPullsTheCentreForward() throws {
        // A transition narrowing from 25 to 20 mm has a negative slope, 2((d_aft/d)² − (d_fore/d)²), and moves the centre of pressure
        // forward of where the same rocket without it has it.
        var tapered = model()
        tapered.sections = [.tube(length: 0.28), .transition(length: 0.02, aftDiameter: 0.02)]
        let transition = try #require(tapered.components.first { $0.name == "transition" })
        // It acts at X_P + L/3 (1 + (1 − d_f/d_a)/(1 − (d_f/d_a)²)) from its start 350 mm back.
        let centre: Double = 0.35 + 0.02 / 3 * (1 + (1 - 1.25) / (1 - 1.25 * 1.25))
        #expect(abs(transition.normalForceSlope - 2 * (0.64 - 1)) < 1e-12 && abs(transition.centre - centre) < 1e-12, "\(transition)")
        #expect(tapered.centreOfPressure < model().centreOfPressure, "\(tapered.centreOfPressure) against \(model().centreOfPressure)")
    }

    @Test func theFinsHoldTheCentreBehindTheMass() throws {
        // The centre lies between the nose's and the fins' and is their slopes' weighted mean; with the mass at 200 mm the margin is
        // the gap over the diameter.
        let frame = model()
        let weighted = frame.components.reduce(0.0) { $0 + $1.normalForceSlope * $1.centre } / frame.normalForceSlope
        #expect(abs(frame.centreOfPressure - weighted) < 1e-12 && frame.centreOfPressure > 0.07 && frame.centreOfPressure < 0.37)
        #expect(abs(frame.stabilityMargin(centreOfMass: 0.2) - (frame.centreOfPressure - 0.2) / 0.025) < 1e-12 && frame.stabilityMargin(centreOfMass: 0.2) > 1)
    }

    @Test func aModelRocketsDragRisesTowardSound() {
        // At 50 m/s near the ground the drag coefficient of this rocket, its fins 2 mm thick with square edges, is 0.83, as OpenRocket
        // has it (RocketOpenRocketTests), and it grows as the speed nears that of sound.
        let frame = model(), air = WorldAtmosphere.standard.at(0)
        let slow = frame.drag(speed: 50, air: air), fast = frame.drag(speed: 0.9 * air.speedOfSound, air: air)
        #expect(fast > slow, "\(slow), \(fast)")
        // The build-up as written, held until S15's tables replace it: 0.8314 at 50 m/s, 1.0122 at Mach 0.88.
        let nearSound = frame.drag(speed: 300, air: air)
        #expect(abs(slow - 0.831355083) < 1e-6 && abs(nearSound - 1.012218976) < 1e-6, "\(slow), \(nearSound)")
        // Through the speed of sound it does not jump: each part's fits below and above meet within a few percent (the friction's
        // within 2.4 %, the stopped flow's on the fins' edges within 0.5 %).
        let below = frame.drag(speed: 0.999 * air.speedOfSound, air: air), above = frame.drag(speed: 1.001 * air.speedOfSound, air: air)
        #expect(abs(above / below - 1) < 0.03, "\(below), \(above)")
    }

    @Test func theBodysRadiusFollowsTheNoseAndTheTube() {
        // 70 mm of nose to a body of 25 mm: a cone is half way out half way along; a tangent ogive is an arc of radius (R² + L²) / 2R
        // that meets the tube level, 9.45 mm out half way; a parabola 9.375 mm. All start at nought and end at 12.5 mm, which the tube keeps.
        for (shape, half) in [(RocketAirframe.NoseShape.cone, 0.00625), (.ogive, 0.00944855), (.parabola, 0.009375)] {
            let frame = model(shape)
            #expect(frame.radius(at: 0) == 0 && abs(frame.radius(at: 0.035) - half) < 1e-8 && abs(frame.radius(at: 0.07) - 0.0125) < 1e-12, "\(shape): \(frame.radius(at: 0.035))")
            #expect(frame.radius(at: 0.2) == 0.0125 && frame.radius(at: 0.37) == 0.0125)
        }
        // Behind a transition to 40 mm the body is 20 mm out, and half way along it 16.25 mm.
        var flared = model()
        flared.sections = [.tube(length: 0.1), .transition(length: 0.05, aftDiameter: 0.04), .tube(length: 0.1)]
        #expect(abs(flared.radius(at: 0.195) - 0.01625) < 1e-12 && flared.radius(at: 0.3) == 0.02)
    }

    @Test func aboveSoundTheNoseDragsAsItsConeDoes() {
        // A conical nose of 10° half angle: Taylor and Maccoll's cone has its shock on from Mach 1.1 up, and the pressure on it drags
        // 0.1792 of the dynamic pressure on its base at Mach 1.1, 0.1045 at Mach 2, 0.0941 at 2.5, 0.0667 at 10. Between the table's
        // points the drag goes by straight lines, from the 0.8 sin² 10° = 0.0241 it has below sound; past Mach 10 it stays.
        var frame = model(.cone)
        frame.nose.length = 0.0125 / tan(10 * Double.pi / 180)
        let drag = frame.dragModel()
        for (mach, wave) in [(1.1, 0.179189), (2.0, 0.104471), (2.25, (0.104471 + 0.094139) / 2), (10.0, 0.066705), (25.0, 0.066705), (1.05, (0.024123 + 0.179189) / 2), (1.0, 0.024123)] {
            #expect(abs(drag.wave(at: mach) - wave) < 1e-5, "Mach \(mach): \(drag.wave(at: mach))")
        }
        // In the drag as a whole: at Mach 2 near the ground it is the build-up without the nose, and the nose's 0.1045.
        let air = WorldAtmosphere.standard.at(0)
        var bare = frame
        bare.waveDrag = []
        let (with, without) = (frame.drag(speed: 2 * air.speedOfSound, air: air), bare.drag(speed: 2 * air.speedOfSound, air: air))
        #expect(abs(with - without - (0.104471 - 0.024123)) < 1e-5 && without > 0.3, "\(with) against \(without)")
        // An ogive of that length is taken as the cone above sound, from nought at Mach 1: half the cone's 0.1792 at Mach 1.05.
        var ogive = frame
        ogive.nose.shape = .ogive
        #expect(abs(ogive.dragModel().wave(at: 2) - 0.104471) < 1e-5 && abs(ogive.dragModel().wave(at: 1.05) - 0.179189 / 2) < 1e-5)
    }

    @Test func aTableFromARunTakesTheConesPlace() {
        // The airframe's own pressure drag as a flow solver found it, 0.2 at Mach 1.5 and 0.1 at Mach 3: used as given, by straight
        // lines between and from the nose's drag below sound, an ogive's nought, at Mach 1.
        var frame = model()
        frame.waveDrag = [.init(mach: 1.5, coefficient: 0.2), .init(mach: 3, coefficient: 0.1)]
        let drag = frame.dragModel()
        #expect(abs(drag.wave(at: 1.5) - 0.2) < 1e-12 && abs(drag.wave(at: 2.25) - 0.15) < 1e-12 && abs(drag.wave(at: 1.25) - 0.1) < 1e-12 && drag.wave(at: 5) == 0.1)
    }
}
