/// What friction and the auxiliaries take, as a mean pressure over the stroke.
public enum EngineFriction {
    /// Chen and Flynn (SAE 650733) as engine simulation commonly sets it: 0.4 bar, 0.005 of the peak cylinder pressure,
    /// 0.09 bar per m/s of mean piston speed and 0.0009 bar per (m/s)², Pa; the constants as remembered: не проверено.
    public static func meanPressure(peakPressure: Double, meanPistonSpeed: Double) -> Double {
        0.4e5 + 0.005 * peakPressure + 0.09e5 * meanPistonSpeed + 0.0009e5 * meanPistonSpeed * meanPistonSpeed
    }
}
