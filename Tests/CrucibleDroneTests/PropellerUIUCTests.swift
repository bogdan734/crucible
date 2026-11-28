import Foundation
import Testing

@testable import CrucibleDrone

/// Propellers against the UIUC database's measurements, static and in a stream: the points with at least 40 % of the static
/// thrust, the airfoil of each family fitted on one of its propellers and checked on the others.
@Suite(.serialized) struct PropellerUIUCTests {
    /// The mean misses of thrust and power on a propeller of the database.
    private func misses(_ name: String, _ airfoil: Airfoil) throws -> (thrust: Double, power: Double, worstThrust: Double, worstPower: Double) {
        UIUCData.errors(try UIUCData.propeller(name, airfoil: airfoil), UIUCData.points(name))
    }

    @Test(.enabled(if: UIUCData.available, "the UIUC database is not in vendor/uiuc"))
    func apcSlowFlyersFollowTheirMeasurements() throws {
        // Fitted on the 10×4.7: there within 2 % of thrust and 3 % of power on the mean. Of the six the fit did not see, four come
        // within the gate's 10 % on the mean for both, their worst points within 18 %.
        let fitted = try misses("apcsf_10x4.7", .apcSlowFlyer)
        #expect(fitted.thrust < 0.02 && fitted.power < 0.03 && fitted.worstThrust < 0.06 && fitted.worstPower < 0.09, "\(fitted)")
        for name in ["apcsf_11x4.7", "apcsf_10x7", "apcsf_9x6", "apcsf_11x7"] {
            let found = try misses(name, .apcSlowFlyer)
            #expect(found.thrust < 0.1 && found.power < 0.1 && found.worstThrust < 0.15 && found.worstPower < 0.19, "\(name): \(found)")
        }
        // The 9×4.7 and the 11×3.8 are measured some 20 % below what their geometry gives with the family's section: missed.
        for name in ["apcsf_9x4.7", "apcsf_11x3.8"] {
            let found = try misses(name, .apcSlowFlyer)
            #expect(found.thrust > 0.15 && found.thrust < 0.23 && found.power > 0.19 && found.power < 0.23, "\(name): \(found)")
        }
        // QPROP's example as it stands misses the 10×4.7 by a fifth: why the families have sections of their own.
        let example = try misses("apcsf_10x4.7", .qpropExample)
        #expect(example.thrust > 0.15 && example.power > 0.15, "\(example)")
    }

    @Test(.enabled(if: UIUCData.available, "the UIUC database is not in vendor/uiuc"))
    func apcThinElectricsFollowTheirMeasurements() throws {
        // Fitted on the 10×5: 7 % and 5 % there. Of the six others, four within 10 % on the mean for both; the 11×5.5 and the 9×4.5
        // within 11 % and 14 % of thrust, their power within 7 %.
        let fitted = try misses("apce_10x5", .apcThinElectric)
        #expect(fitted.thrust < 0.075 && fitted.power < 0.055, "\(fitted)")
        for name in ["apce_10x7", "apce_11x7", "apce_9x6", "apce_11x8"] {
            let found = try misses(name, .apcThinElectric)
            #expect(found.thrust < 0.1 && found.power < 0.1, "\(name): \(found)")
        }
        for (name, thrust) in [("apce_11x5.5", 0.11), ("apce_9x4.5", 0.14)] {
            let found = try misses(name, .apcThinElectric)
            #expect(found.thrust < thrust && found.power < 0.07, "\(name): \(found)")
        }
    }
}
