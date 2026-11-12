/// One side of an engine's breathing: each cylinder's own runner from its valves, the volume the runners meet in (the intake's plenum,
/// the exhaust's collector) and the pipe from that volume to the room, m and m³, with the temperature of their walls, K.
public struct EngineDucts: Equatable, Sendable {
    public var runnerLength: Double
    public var runnerDiameter: Double
    public var volume: Double
    public var pipeLength: Double
    public var pipeDiameter: Double
    public var wallTemperature: Double

    public init(runnerLength: Double, runnerDiameter: Double, volume: Double, pipeLength: Double, pipeDiameter: Double, wallTemperature: Double) {
        self.runnerLength = runnerLength
        self.runnerDiameter = runnerDiameter
        self.volume = volume
        self.pipeLength = pipeLength
        self.pipeDiameter = pipeDiameter
        self.wallTemperature = wallTemperature
    }

    /// How finely a pipe is cut: cells of about 2 cm, and never fewer than four.
    static func cells(_ length: Double) -> Int { max(4, Int((length / 0.02).rounded())) }
}
