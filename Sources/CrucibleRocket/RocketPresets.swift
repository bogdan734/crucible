import CrucibleCore
import Foundation

/// A rocket to start from: its values, where they differ from the kind's defaults, SI, and where they come from.
public struct RocketPreset: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let values: [ParamKey: ParamValue]
    public let source: String

    /// The preset as a component of the model.
    public func component(id: ComponentID, parent: ComponentID?) -> Component {
        Component(id: id, kind: RocketKinds.rocket.kind, name: title, parent: parent, values: values)
    }
}

public enum RocketPresets {
    private static func millimetres(_ value: Double) -> ParamValue { .number(value / 1000) }

    public static let all: [RocketPreset] = [
        RocketPreset(
            id: "model-c6", title: "Модель 25 мм на моторе C6",
            values: [
                "noseShape": .choice("ogive"), "noseLength": millimetres(75), "diameter": millimetres(24.8), "bodyLength": millimetres(305),
                "finCount": .integer(3), "finRoot": millimetres(60), "finTip": millimetres(30), "finSpan": millimetres(45), "finSweep": millimetres(30),
                "finThickness": millimetres(2.4), "dryMass": .number(0.038), "dryCentre": millimetres(215), "motor": .choice("C6"),
                "parachuteArea": .number(0.073), "parachuteDrag": .number(0.75), "parachuteDelay": .number(1),
            ],
            source: "a beginner's model of the common 24.8 mm tube, 305 mm long, with balsa fins and a 12-inch parachute: sizes and mass typical "
                + "of the class, not of one kit (не проверено); the C6's curve and masses from ThrustCurve.org"),
        RocketPreset(
            id: "hpr-h128", title: "Ракета 54 мм на моторе H128W",
            values: [
                "noseShape": .choice("ogive"), "noseLength": millimetres(230), "diameter": millimetres(54), "bodyLength": millimetres(760),
                "finCount": .integer(3), "finRoot": millimetres(130), "finTip": millimetres(60), "finSpan": millimetres(65), "finSweep": millimetres(65),
                "finThickness": millimetres(3.2), "dryMass": .number(0.68), "dryCentre": millimetres(560), "motor": .choice("H128W"),
                "parachuteArea": .number(0.66), "parachuteDrag": .number(0.8), "parachuteDelay": .number(1),
            ],
            source: "a first high-power rocket of a 54 mm tube with a 29 mm motor mount, plywood fins and a 36-inch parachute: sizes and mass "
                + "typical of the class, not of one kit (не проверено); the H128W's curve and masses from ThrustCurve.org"),
    ]
}
