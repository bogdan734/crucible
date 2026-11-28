import CrucibleEngine
import Foundation

/// The sound of an engine's breath, heard in still air. A pipe's open end whose volume flow Q swings pushes the air round it out
/// and back: at a distance r, and r/c later, the pressure is ρ₀ (dQ/dt) / (4πr), ρ₀ and c being the air's density and its speed of
/// sound — the simple source of the acoustics textbooks. The tail pipe's end is such a source, and the intake's mouth another, of
/// what it takes in turned over. A cycle repeating, the sound is a sum of the harmonics of the cycle's own frequency, half the
/// crank's; with cylinders alike that fire evenly, the lowest that does not cancel is the one at which they fire.
///
/// It is the sound of the gas's pulses only, in the open, nothing reflecting: the pipes' model carries no hiss of the flow, and what
/// is above some 2 kHz it has smoothed away.
public struct ExhaustNote: Sendable, Equatable {
    /// Where the sound is heard: metres from the tail pipe's end and from the intake's mouth, in air of a density, kg/m³, and a speed
    /// of sound, m/s, that are those of 20 °C at sea level unless told.
    public struct Listener: Sendable, Equatable {
        public var exhaust: Double
        public var intake: Double
        public var density = 1.204
        public var soundSpeed = 343.0

        public init(exhaust: Double, intake: Double) { (self.exhaust, self.intake) = (exhaust, intake) }
    }

    /// One harmonic: its hertz, and its pressure as so many pascals of cosine and of sine from the cycle's start.
    public struct Harmonic: Sendable, Equatable {
        public var frequency: Double
        public var cosine: Double
        public var sine: Double

        /// Pa the pressure swings either way.
        public var pascals: Double { (cosine * cosine + sine * sine).squareRoot() }
    }

    /// Seconds the cycle takes, and the hertz the cylinders fire at.
    public let period: Double
    public let firing: Double
    /// The harmonics of the cycle's frequency, from the first up.
    public let harmonics: [Harmonic]

    public init(_ breath: EngineBreath, heard listener: Listener, harmonics count: Int = 200) {
        period = breath.period
        firing = Double(breath.cylinders) / breath.period
        let ends = breath.times.dropFirst() + [breath.period]
        harmonics = (1...count).map { order in
            let pace = 2 * Double.pi * Double(order) / breath.period
            var (cosine, sine) = (0.0, 0.0)
            // The tail pipe pushes out what the mouth, taking in, pulls back.
            for (flows, metres, way) in [(breath.exhaustVolume, listener.exhaust, 1.0), (breath.intakeVolume, listener.intake, -1.0)] {
                // The flow's own harmonic, each step's flow holding from its time to the next: Q ≈ c cos + s sin.
                var (c, s) = (0.0, 0.0)
                for (flow, (from, to)) in zip(flows, zip(breath.times, ends)) {
                    c += flow * (sin(pace * to) - sin(pace * from))
                    s -= flow * (cos(pace * to) - cos(pace * from))
                }
                // Its rate of change, times the air's density over 4πr, and late by the way to the listener.
                let scale = way * listener.density / (4 * .pi * metres) * 2 / breath.period, late = pace * metres / listener.soundSpeed
                let (rise, fall) = (scale * s, -scale * c)
                cosine += rise * cos(late) - fall * sin(late)
                sine += rise * sin(late) + fall * cos(late)
            }
            return Harmonic(frequency: Double(order) / breath.period, cosine: cosine, sine: sine)
        }
    }

    /// The harmonic that swings the most.
    public var strongest: Harmonic? { harmonics.max { $0.pascals < $1.pascals } }

    /// Decibels above 20 µPa: ten times the logarithm of the pressure's mean square over that pressure's.
    public var level: Double { 10 * log10(harmonics.map { $0.pascals * $0.pascals / 2 }.reduce(0, +) / (20e-6 * 20e-6)) }

    /// Pa through one cycle at `samples` moments evenly spaced, of the harmonics below `ceiling` hertz: all of them unless told.
    public func wave(samples: Int, below ceiling: Double = .infinity) -> [Double] {
        let heard = harmonics.prefix { $0.frequency < ceiling }
        return (0..<samples).map { index in
            let turn = 2 * Double.pi * Double(index) / Double(samples)
            return heard.enumerated().reduce(0) { $0 + $1.element.cosine * cos(Double($1.offset + 1) * turn) + $1.element.sine * sin(Double($1.offset + 1) * turn) }
        }
    }
}
