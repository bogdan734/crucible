import Foundation

/// What a road or a track is made of, with how a car's tyre grips it and rolls on it. The grip on dry asphalt is the baseline of
/// stopping-distance charts (0.7, Wikipedia "Braking distance"); car tyres roll on concrete at 0.010 to 0.015 of their load, on sand at
/// 0.3, a coach on a dirt road or in soft snow at 0.0385 to 0.073 (Wikipedia "Rolling resistance", its table). The rest are typical
/// figures as remembered: не проверено.
public enum WorldSurface: String, CaseIterable, Sendable {
    case asphalt, concrete, gravel, dirt, grass, sand, snow, ice

    /// The most of its load a tyre's grip carries, on the dry surface.
    public var friction: Double {
        switch self {
        case .asphalt, .concrete: 0.7
        case .gravel: 0.55
        case .dirt: 0.5
        case .grass: 0.4
        case .sand: 0.4
        case .snow: 0.25
        case .ice: 0.08
        }
    }

    /// A car tyre's rolling resistance over its load.
    public var rollingResistance: Double {
        switch self {
        case .asphalt, .concrete: 0.0125
        case .gravel: 0.02
        case .dirt: 0.04
        case .grass: 0.08
        case .sand: 0.3
        case .snow: 0.05
        case .ice: 0.0125
        }
    }

    /// The surface an OpenStreetMap `surface` tag names; nil for one not known here.
    public init?(openStreetMap tag: String) {
        switch tag {
        case "asphalt", "paved", "chipseal": self = .asphalt
        case "concrete", "concrete:plates", "concrete:lanes", "paving_stones", "sett", "cobblestone": self = .concrete
        case "gravel", "fine_gravel", "compacted", "pebblestone": self = .gravel
        case "dirt", "ground", "earth", "mud", "unpaved": self = .dirt
        case "grass": self = .grass
        case "sand": self = .sand
        case "snow": self = .snow
        case "ice": self = .ice
        default: return nil
        }
    }
}
