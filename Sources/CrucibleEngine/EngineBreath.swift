/// What an engine with its pipes breathes through one settled cycle, two turns of the crank: kg/s leaving the tail pipe's end and
/// kg/s entering the intake pipe's mouth, each as it is from the second told on, the first of them nought. The steps are as the
/// pipes' waves let them be, not all alike.
public struct EngineBreath: Equatable, Sendable {
    public var rpm: Double
    public var cylinders: Int
    public var times: [Double]
    public var exhaust: [Double]
    public var intake: [Double]

    /// Seconds the cycle takes.
    public var period: Double { 120 / rpm }
}
