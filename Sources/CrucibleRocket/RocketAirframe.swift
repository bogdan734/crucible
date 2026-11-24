import CrucibleGas
import CrucibleWorld
import Foundation

/// A rocket's airframe from its nose back: the nose, tubes and conical transitions one after another, and sets of trapezoidal fins.
/// Its normal force and centre of pressure are Barrowman's (J. S. and J. A. Barrowman, "The Theoretical Prediction of the Center of
/// Pressure", NARAM-8, 1966, as Nakka's Appendix B and rocketmime.com set the equations out): subsonic, small angles of attack, thin flat
/// fins, the body tube lifting nothing. Its drag is OpenRocket's build-up (Niskanen, 2013), checked against OpenRocket 22.02 within 3 %
/// from 20 to 240 m/s (`Validation/refs/openrocket.json`): skin friction with its compressibility, base drag, a conical nose's pressure
/// drag, and the fins' square edges, the leading one stopping the flow as a blunt face does (less by the square of its sweep's cosine)
/// and the trailing one a base. Above Mach 1 the nose's pressure drag is a cone's by Taylor and Maccoll's solution (`GasDynamics.cone`),
/// the cone of the nose's own length and diameter: exact for a conical nose; an ogive's or a parabola's of three calibers was 5 % under
/// it at Mach 1.5 and 6 and 15 % over it at Mach 2 and 3 by our own runs on rhoCentralFoam (0.108, 0.101, 0.091 and 0.107, 0.100, 0.091
/// against the cone's 0.113, 0.096, 0.080). A table from such a run of the airframe itself (`waveDrag`) takes its place.
public struct RocketAirframe: Equatable, Sendable {
    public enum NoseShape: String, CaseIterable, Sendable {
        case cone, ogive, parabola
    }

    public struct Nose: Equatable, Sendable {
        public var shape: NoseShape
        public var length: Double
        public var diameter: Double

        public init(shape: NoseShape, length: Double, diameter: Double) {
            self.shape = shape
            self.length = length
            self.diameter = diameter
        }
    }

    /// A length of tube at the diameter it starts at, or a cone changing it to `aftDiameter`.
    public enum Section: Equatable, Sendable {
        case tube(length: Double)
        case transition(length: Double, aftDiameter: Double)
    }

    /// `count` fins of a root and tip chord, a span and the sweep of their leading edge, m, their root's leading edge `position` m from
    /// the nose's tip, `thickness` m thick.
    public struct Fins: Equatable, Sendable {
        public var count: Int
        public var rootChord: Double
        public var tipChord: Double
        public var span: Double
        public var sweep: Double
        public var position: Double
        public var thickness: Double

        public init(count: Int, rootChord: Double, tipChord: Double, span: Double, sweep: Double, position: Double, thickness: Double) {
            self.count = count
            self.rootChord = rootChord
            self.tipChord = tipChord
            self.span = span
            self.sweep = sweep
            self.position = position
            self.thickness = thickness
        }
    }

    /// The pressure drag of the body's forward-facing surface at one Mach number above 1, on the reference area.
    public struct WavePoint: Equatable, Sendable {
        public var mach: Double
        public var coefficient: Double

        public init(mach: Double, coefficient: Double) { (self.mach, self.coefficient) = (mach, coefficient) }
    }

    public var nose: Nose
    public var sections: [Section]
    public var fins: [Fins]
    /// m: the height of the surface's roughness.
    public var roughness: Double
    /// The pressure drag above Mach 1 as a flow solver found it for this airframe, by rising Mach number; nil for the cone's.
    public var waveDrag: [WavePoint]?

    public init(nose: Nose, sections: [Section], fins: [Fins], roughness: Double, waveDrag: [WavePoint]? = nil) {
        self.nose = nose
        self.sections = sections
        self.fins = fins
        self.roughness = roughness
        self.waveDrag = waveDrag
    }

    /// What a part adds: its normal force slope per radian on the nose's base area, and where it acts, m from the nose's tip.
    public struct Component: Equatable, Sendable {
        public var name: String
        public var normalForceSlope: Double
        public var centre: Double
    }

    /// m²: the nose's base, the area the coefficients are on.
    public var referenceArea: Double { .pi * nose.diameter * nose.diameter / 4 }

    /// m from the nose's tip to the airframe's end.
    public var length: Double {
        sections.reduce(nose.length) { total, section in
            switch section {
            case .tube(let length), .transition(let length, _): total + length
            }
        }
    }

    /// The body's radius `position` m from the nose's tip: the nose's own profile, and behind it the tubes' and the transitions'.
    public func radius(at position: Double) -> Double {
        position < nose.length ? noseRadius(at: position) : diameter(at: position) / 2
    }

    /// The nose's radius `x` m from its tip: a cone's straight line, a tangent ogive's arc, or a parabola that meets the body level.
    private func noseRadius(at x: Double) -> Double {
        let radius = nose.diameter / 2, length = nose.length
        switch nose.shape {
        case .cone: return radius * x / length
        case .ogive:
            let arc = (radius * radius + length * length) / (2 * radius)
            return (arc * arc - (length - x) * (length - x)).squareRoot() + radius - arc
        case .parabola:
            let t = x / length
            return radius * (2 * t - t * t)
        }
    }

    /// The diameter at `position` m from the nose's tip, behind the nose.
    func diameter(at position: Double) -> Double {
        var (start, diameter) = (nose.length, nose.diameter)
        for section in sections {
            switch section {
            case .tube(let length):
                if position <= start + length { return diameter }
                start += length
            case .transition(let length, let aft):
                if position <= start + length { return diameter + (aft - diameter) * (position - start) / length }
                (start, diameter) = (start + length, aft)
            }
        }
        return diameter
    }

    /// The nose, each transition and each fin set, by Barrowman's equations.
    public var components: [Component] {
        let reference = nose.diameter
        let share: Double = switch nose.shape {
        case .cone: 2.0 / 3
        case .ogive: 0.466
        case .parabola: 0.5
        }
        var parts = [Component(name: "nose", normalForceSlope: 2, centre: share * nose.length)]
        var (start, diameter) = (nose.length, nose.diameter)
        for section in sections {
            switch section {
            case .tube(let length):
                start += length
            case .transition(let length, let aft):
                let ratio = diameter / aft
                parts.append(
                    Component(
                        name: "transition", normalForceSlope: 2 * (pow(aft / reference, 2) - pow(diameter / reference, 2)),
                        centre: start + length / 3 * (1 + (1 - ratio) / (1 - ratio * ratio))))
                (start, diameter) = (start + length, aft)
            }
        }
        for set in fins {
            let radius = self.diameter(at: set.position) / 2, chords = set.rootChord + set.tipChord
            let midChord = (set.span * set.span + pow(set.sweep + (set.tipChord - set.rootChord) / 2, 2)).squareRoot()
            let interference = 1 + (set.count == 6 ? 0.5 : 1) * radius / (set.span + radius)
            let slope = interference * 4 * Double(set.count) * pow(set.span / reference, 2) / (1 + (1 + pow(2 * midChord / chords, 2)).squareRoot())
            let centre = set.position + set.sweep / 3 * (set.rootChord + 2 * set.tipChord) / chords
                + (chords - set.rootChord * set.tipChord / chords) / 6
            parts.append(Component(name: "fins", normalForceSlope: slope, centre: centre))
        }
        return parts
    }

    /// Per radian, on the reference area.
    public var normalForceSlope: Double { components.reduce(0) { $0 + $1.normalForceSlope } }

    /// m from the nose's tip: the parts' centres weighed by their slopes.
    public var centreOfPressure: Double { components.reduce(0) { $0 + $1.normalForceSlope * $1.centre } / normalForceSlope }

    /// Calibers the centre of pressure lies behind `centreOfMass` (m from the nose's tip): above 1 to fly straight.
    public func stabilityMargin(centreOfMass: Double) -> Double { (centreOfPressure - centreOfMass) / nose.diameter }

    /// The drag coefficient on the reference area at `speed` m/s through `air`.
    public func drag(speed: Double, air: WorldAir) -> Double { dragModel().coefficient(speed: speed, air: air) }

    /// What the drag needs of the airframe, worked out once: its length, diameters, roughness and wetted and frontal areas.
    public struct Drag: Equatable, Sendable {
        let length: Double
        let diameter: Double
        let aftDiameter: Double
        let roughness: Double
        let referenceArea: Double
        /// m²: the body's wetted area thickened by its fineness, and the fins' both sides thickened by their thickness.
        let wetted: Double
        /// m² of the fins' leading edges, each less by the square of its sweep's cosine.
        let finLeading: Double
        /// m² of the fins' trailing edges.
        let finTrailing: Double
        /// The pressure drag of a conical nose below Mach 1.
        let nosePressure: Double
        /// The nose's pressure drag from Mach 1 up, by rising Mach number, the first point at Mach 1.
        let noseWave: [WavePoint]

        /// The drag coefficient at `speed` m/s through `air`.
        public func coefficient(speed: Double, air: WorldAir) -> Double {
            let mach = speed / air.speedOfSound
            let reynolds = air.density * speed * length / air.viscosity
            let smooth = reynolds < 1e4 ? 1.48e-2 : 1 / pow(1.50 * log(reynolds) - 5.6, 2)
            let rough = 0.032 * pow(roughness / length, 0.2)
            let friction = max(smooth, rough) * (mach < 1 ? 1 - 0.1 * mach * mach : 1 / pow(1 + 0.15 * mach * mach, 0.58))
            let base = mach < 1 ? 0.12 + 0.13 * mach * mach : 0.25 / mach
            // The pressure where a blunt face stops the flow, over the dynamic pressure.
            let squared = mach * mach
            let stagnation = 0.85 * (mach <= 1 ? 1 + squared / 4 + squared * squared / 40 : 1.84 - 0.76 / squared + 0.166 / (squared * squared) + 0.035 / (squared * squared * squared))
            return friction * wetted / referenceArea + base * .pi * aftDiameter * aftDiameter / 4 / referenceArea
                + (stagnation * finLeading + base * finTrailing) / referenceArea + (mach < 1 ? nosePressure : wave(at: mach))
        }

        /// The nose's pressure drag at `mach` above 1: on the straight lines between the table's points, and its last point's beyond it.
        func wave(at mach: Double) -> Double {
            guard let above = noseWave.firstIndex(where: { $0.mach >= mach }) else { return noseWave.last?.coefficient ?? 0 }
            guard above > 0 else { return noseWave[0].coefficient }
            let (low, high) = (noseWave[above - 1], noseWave[above])
            return low.coefficient + (high.coefficient - low.coefficient) * (mach - low.mach) / (high.mach - low.mach)
        }
    }

    /// The pressure drag of a cone of `halfAngle` rad on its base, in air, at the Mach numbers where it keeps its shock: its surface's
    /// pressure coefficient by Taylor and Maccoll's solution.
    static func coneWave(halfAngle: Double) -> [WavePoint] {
        [1.05, 1.1, 1.2, 1.3, 1.5, 1.75, 2, 2.5, 3, 4, 5, 7, 10].compactMap { mach in
            (try? GasDynamics.cone(mach: mach, halfAngle: halfAngle, gamma: 1.4)).map { WavePoint(mach: mach, coefficient: ($0.surfacePressure - 1) / (0.7 * mach * mach)) }
        }
    }

    public func dragModel() -> Drag {
        let total = length, fineness = total / nose.diameter
        var finWetted = 0.0, finLeading = 0.0, finTrailing = 0.0
        for set in fins {
            let area = (set.rootChord + set.tipChord) / 2 * set.span, chord = (set.rootChord + set.tipChord) / 2
            finWetted += 2 * Double(set.count) * area * (1 + 2 * set.thickness / chord)
            let edges = Double(set.count) * set.span * set.thickness
            finLeading += edges * set.span * set.span / (set.span * set.span + set.sweep * set.sweep)
            finTrailing += edges
        }
        let half = atan(nose.diameter / 2 / nose.length)
        let subsonic = nose.shape == .cone ? 0.8 * sin(half) * sin(half) : 0
        return Drag(
            length: total, diameter: nose.diameter, aftDiameter: diameter(at: total), roughness: roughness, referenceArea: referenceArea,
            wetted: (1 + 1 / (2 * fineness)) * bodyWettedArea + finWetted, finLeading: finLeading, finTrailing: finTrailing,
            nosePressure: subsonic, noseWave: [WavePoint(mach: 1, coefficient: subsonic)] + (waveDrag ?? Self.coneWave(halfAngle: half)))
    }

    /// m² of the nose's and the sections' outer surface.
    private var bodyWettedArea: Double {
        let length = nose.length, slices = 200
        var area = 0.0
        for index in 0..<slices {
            let (a, b) = (Double(index) * length / Double(slices), Double(index + 1) * length / Double(slices))
            let (ra, rb) = (noseRadius(at: a), noseRadius(at: b))
            area += .pi * (ra + rb) * ((rb - ra) * (rb - ra) + (b - a) * (b - a)).squareRoot()
        }
        var diameter = nose.diameter
        for section in sections {
            switch section {
            case .tube(let length):
                area += .pi * diameter * length
            case .transition(let length, let aft):
                area += .pi * (diameter + aft) / 2 * (pow((aft - diameter) / 2, 2) + length * length).squareRoot()
                diameter = aft
            }
        }
        return area
    }
}
