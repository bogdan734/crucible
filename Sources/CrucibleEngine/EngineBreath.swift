/// What an engine with its pipes breathes through one settled cycle, two turns of the crank: what leaves the tail pipe's end and
/// what enters the intake pipe's mouth, in kg/s and in m³/s, each as it is from the second told on, the first of them nought. The
/// steps are as the pipes' waves let them be, not all alike. The kilograms are what the cylinders burn; the cubic metres, the hot
/// gas's being several times the cold air's for the same kilograms, are what pushes the air outside and is heard.
public struct EngineBreath: Equatable, Sendable {
    public var rpm: Double
    public var cylinders: Int
    public var times: [Double] = []
    public var exhaust: [Double] = []
    public var intake: [Double] = []
    public var exhaustVolume: [Double] = []
    public var intakeVolume: [Double] = []

    /// Seconds the cycle takes.
    public var period: Double { 120 / rpm }
}
