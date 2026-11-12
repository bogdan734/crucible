/// What friction and the auxiliaries take, as a mean pressure over the stroke: Chen and Flynn (SAE 650733) as engine simulation commonly
/// sets it, 0.4 bar, 0.005 of the peak cylinder pressure, 0.09 bar per m/s of mean piston speed and 0.0009 bar per (m/s)², the
/// constants as remembered (не проверено). The first two stand for the boundary and mixed rubbing that the load sets; the speed terms for
/// the oil sheared in the bearings and on the liner, which Sandoval and Heywood (SAE 2003-01-0725) scale by the square root of the oil's
/// viscosity against the one they were fitted at: here 5W-30 at 90 °C, the presets' oil. Cold oil makes an engine rub about twice as hard.
public enum EngineFriction {
    /// Pa, with `oil` at `temperature` K.
    public static func meanPressure(peakPressure: Double, meanPistonSpeed: Double, oil: EngineOil, temperature: Double) -> Double {
        let found = parts(peakPressure: peakPressure, meanPistonSpeed: meanPistonSpeed, oil: oil, temperature: temperature)
        return found.fixed + found.load + found.shear
    }

    /// The mean pressure in its three parts, Pa: the fixed one, the one the peak pressure loads, and the oil sheared at speed.
    public static func parts(peakPressure: Double, meanPistonSpeed: Double, oil: EngineOil, temperature: Double) -> (fixed: Double, load: Double, shear: Double) {
        let reference = EngineOil.reference
        let thickness = (oil.viscosity(at: temperature) / reference.oil.viscosity(at: reference.temperature)).squareRoot()
        return (0.4e5, 0.005 * peakPressure, thickness * (0.09e5 * meanPistonSpeed + 0.0009e5 * meanPistonSpeed * meanPistonSpeed))
    }
}
