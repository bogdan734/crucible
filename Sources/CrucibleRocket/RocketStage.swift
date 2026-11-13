import CrucibleWorld

/// A stage, with what rides on it while it is the lowest: the airframe of the whole stack then, its dry mass, kg, where that sits, m
/// from the nose's tip, its inertia across the axis about its own centre, kg·m², its engine, where its propellant and its nozzle's exit
/// sit, the seconds after burnout it is dropped, and the parachute the last stage comes down on.
public struct RocketStage: Equatable, Sendable {
    public var airframe: RocketAirframe
    public var dryMass: Double
    public var dryCentre: Double
    public var dryInertia: Double
    public var engine: RocketEngine?
    public var propellantCentre: Double
    public var nozzle: Double
    public var separation: Double
    public var parachute: RocketParachute?

    public init(
        airframe: RocketAirframe, dryMass: Double, dryCentre: Double, dryInertia: Double, engine: RocketEngine?, propellantCentre: Double,
        nozzle: Double, separation: Double, parachute: RocketParachute?
    ) {
        self.airframe = airframe
        self.dryMass = dryMass
        self.dryCentre = dryCentre
        self.dryInertia = dryInertia
        self.engine = engine
        self.propellantCentre = propellantCentre
        self.nozzle = nozzle
        self.separation = separation
        self.parachute = parachute
    }
}

/// A parachute of an area, m², and drag coefficient, opened `delay` s after apogee.
public struct RocketParachute: Equatable, Sendable {
    public var area: Double
    public var dragCoefficient: Double
    public var delay: Double

    public init(area: Double, dragCoefficient: Double, delay: Double) {
        self.area = area
        self.dragCoefficient = dragCoefficient
        self.delay = delay
    }
}

/// Where and how the rocket leaves: the pad's height above sea level, m; the rail's elevation above the horizon and its azimuth from
/// north, rad; the rail's length, m; the wind and the gusts on it, drawn from `gustSeed`; the Earth, which sets where the pad is; and
/// the air it flies through.
public struct RocketLaunch: Equatable, Sendable {
    public var altitude: Double
    public var elevation: Double
    public var azimuth: Double
    public var railLength: Double
    public var wind: WorldWind?
    public var earth: RocketEarth
    public var atmosphere: WorldAtmosphere
    public var gusts: WorldGusts?
    public var gustSeed: UInt64

    public init(
        altitude: Double, elevation: Double, azimuth: Double = 0, railLength: Double, wind: WorldWind? = nil, earth: RocketEarth = .sphere,
        atmosphere: WorldAtmosphere = .standard, gusts: WorldGusts? = nil, gustSeed: UInt64 = 0
    ) {
        self.gusts = gusts
        self.gustSeed = gustSeed
        self.altitude = altitude
        self.elevation = elevation
        self.azimuth = azimuth
        self.railLength = railLength
        self.wind = wind
        self.earth = earth
        self.atmosphere = atmosphere
    }
}

/// A launcher's pitch program, the attitude held to it as a perfect control would hold it: straight up until `riseSpeed` m/s, the axis
/// then tipped `kick` rad toward `azimuth` (rad from north) over `kickTime` s, and from then on along the velocity through the air, a
/// gravity turn with no angle of attack. With an `orbitAltitude`, m, the stages above the first are steered to a circle at that height
/// and the last is cut off once it moves across the radius at the circle's speed.
public struct RocketPitchProgram: Equatable, Sendable {
    public var riseSpeed: Double
    public var kick: Double
    public var kickTime: Double
    public var azimuth: Double
    public var orbitAltitude: Double?

    public init(riseSpeed: Double, kick: Double, kickTime: Double, azimuth: Double, orbitAltitude: Double? = nil) {
        self.riseSpeed = riseSpeed
        self.kick = kick
        self.kickTime = kickTime
        self.azimuth = azimuth
        self.orbitAltitude = orbitAltitude
    }
}
