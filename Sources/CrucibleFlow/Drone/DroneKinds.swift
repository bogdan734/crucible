import CrucibleCore
import Foundation

/// A drone as a component: one of the drones the module knows as its makers sell them, for the chat's `drone_fly` to fly.
public enum DroneKinds {
    public static let drone = ComponentSpec(
        kind: "drone",
        names: [.ru: "Дрон", .uk: "Дрон", .en: "Drone"],
        parameters: [
            ParameterSpec(
                key: "model",
                domain: .choice([
                    ChoiceOption(
                        id: "camera_quad", names: [.ru: ["квадрокоптер для съёмки", "IRIS+", "камера"], .uk: ["квадрокоптер для зйомки"], .en: ["camera quadcopter", "IRIS+"]]),
                    ChoiceOption(id: "fpv_quad", names: [.ru: ["квадрокоптер 5 дюймов", "DJI FPV", "гоночный"], .uk: ["квадрокоптер 5 дюймів"], .en: ["five-inch quadcopter", "DJI FPV"]]),
                    ChoiceOption(id: "trainer", names: [.ru: ["самолёт", "крыло", "самолёт 2 м"], .uk: ["літак", "крило"], .en: ["fixed wing", "trainer", "plane"]]),
                ]),
                defaultValue: .choice("camera_quad"),
                names: [.ru: ["модель", "какой дрон"], .uk: ["модель"], .en: ["model", "drone model"]],
                doc: [
                    .ru: "Квадрокоптер для съёмки — по паспорту 3DR IRIS+ (1282 г, 3S 5,1 А·ч, до 22 мин); пятидюймовый — по паспорту DJI FPV "
                        + "(795 г, 6S 2 А·ч, висение 16 мин); самолёт — крыло 2 м на 0,45 м², 2,5 кг, без паспорта. Чего паспорт не даёт, "
                        + "заменено ближайшими деталями — каждая названа у пресета."
                ],
                group: "Дрон")
        ])

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(drone)
    }
}
