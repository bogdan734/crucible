import CrucibleCAD
import Foundation

/// A part's mass, centre of mass and moments of inertia in the words of the window.
enum MassSummary {
    /// The lines under a part's steps. The centre is always there; the mass in kg or g and the moments about the centre of mass in
    /// g·mm², smallest first, need the material, and without one the last line says so.
    static func lines(of solid: CADResult, material: CADMaterial?) -> [String] {
        let centre = solid.massProperties.centerOfMass * 1000
        let place = "Центр масс \(number(centre.x)) · \(number(centre.y)) · \(number(centre.z)) мм"
        guard let material else { return [place, "Материал не выбран: с ним будут масса и моменты инерции"] }
        let mass = solid.volume * material.density
        // kg m² to g mm²: a thousand grams and a million square millimetres to each.
        let moments = solid.massProperties.principalMoments * material.density * 1e9
        return [
            "\(StrengthModel.title(of: material.name)): масса \(mass < 1 ? "\(number(mass * 1000)) г" : "\(number(mass)) кг")", place,
            "Моменты инерции \(number(moments.x)) · \(number(moments.y)) · \(number(moments.z)) г·мм²",
        ]
    }

    /// Three significant digits, as the strength study writes its numbers; what is below a nanometre is zero, not a rounding error.
    private static func number(_ value: Double) -> String {
        (abs(value) < 1e-9 ? 0 : value).formatted(.number.precision(.significantDigits(3)).locale(Locale(identifier: "ru_RU")))
    }
}
