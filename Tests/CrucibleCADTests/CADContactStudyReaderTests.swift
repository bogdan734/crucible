import Testing

@testable import CrucibleCAD

/// A study of parts that touch as a model writes it, and what is said when it is wrong; no FreeCAD.
@Suite struct CADContactStudyReaderTests {
    private let steel = CADMaterial(name: "test steel", youngs: 210e9, poisson: 0.3, density: 7850, yieldStrength: 235e6)
    private let parts = ["ball", "plate"]

    private func read(_ changes: [String: Any?] = [:]) throws(CADStudyReader.Failure) -> CADContactStudy {
        var object: [String: Any] = [
            "contacts": [["between": ["ball", "plate"], "friction": 0.2, "gap": 0.1]], "supports": [["part": "ball", "face": "top"]],
            "loads": [["region": ["part": "plate", "face": "bottom"], "displacement": [0, 0, 0.02]]], "meshSize": 2.0, "fineSize": 0.2,
        ]
        for (key, value) in changes { object[key] = value }
        return try CADStudyReader.contactStudy(from: object, parts: parts, own: ["ball": steel, "plate": steel])
    }

    private func problem(_ changes: [String: Any?]) -> String? {
        do {
            _ = try read(changes)
            return nil
        } catch {
            return error.description
        }
    }

    @Test func aStudyOfContactsIsReadAsAModelWritesIt() throws {
        let study = try read()
        #expect(study.contacts == [CADContact(between: ["ball", "plate"], friction: 0.2, gap: 0.1)])
        #expect(study.supports == [CADPartRegion(part: "ball", region: CADRegion(face: "top"))])
        #expect(study.loads == [CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom"), displacement: [0, 0, 0.02]))])
        #expect(study.meshSize == 2 && study.fineSize == 0.2 && study.materials.count == 2)
        let plain = try read(["contacts": [["between": ["plate", "ball"]]], "fineSize": nil, "meshSize": nil])
        #expect(plain.contacts == [CADContact(between: ["plate", "ball"])] && plain.fineSize == nil && plain.meshSize == nil)
    }

    @Test func whatIsWrongWithAContactIsSaidWhere() {
        #expect(problem(["contacts": nil])?.contains("contacts is required") == true)
        #expect(problem(["contacts": []])?.contains("contacts is required") == true)
        #expect(problem(["contacts": ["ball"]])?.hasPrefix("contacts[0] must be an object") == true)
        #expect(problem(["contacts": [["between": ["ball", "plate"], "slip": 1]]]) == "contacts[0].slip is no member of a contact; the members are between, friction, gap")
        #expect(problem(["contacts": [["friction": 0.1]]])?.hasPrefix("contacts[0].between must name the two parts") == true)
        #expect(problem(["contacts": [["between": ["ball", "cup"]]]])?.hasPrefix("contacts[0]: between must name two different parts") == true)
        #expect(problem(["contacts": [["between": ["ball", "plate"], "friction": "high"]]]) == "contacts[0].friction must be a number, the coefficient of friction")
        #expect(problem(["contacts": [["between": ["ball", "plate"], "friction": -1.0]]])?.hasPrefix("contacts[0]: friction must be 0 or more") == true)
        #expect(problem(["contacts": [["between": ["ball", "plate"], "gap": "wide"]]]) == "contacts[0].gap must be a number, mm")
        #expect(problem(["contacts": [["between": ["ball", "plate"], "gap": 0.0]]])?.hasPrefix("contacts[0]: gap must be a positive length") == true)
    }

    @Test func aStrikeIsReadAsAModelWritesItAndTheStudyReadsPastIt() throws {
        #expect(try CADStudyReader.strike(from: ["impact": ["mass": 0.5, "speed": 2.0]]) == CADImpact(mass: 0.5, speed: 2))
        #expect(try CADStudyReader.strike(from: [:]) == nil, "no impact, no strike")
        #expect(try read(["impact": ["mass": 0.5, "speed": 2.0]]).contacts.count == 1)
    }

    @Test func whatIsWrongWithAStrikeIsSaid() {
        func problem(_ value: Any) -> String? {
            do {
                _ = try CADStudyReader.strike(from: ["impact": value])
                return nil
            } catch {
                return error.description
            }
        }
        #expect(problem("hard")?.hasPrefix("impact must be an object") == true)
        #expect(problem(["mass": 1.0]) == "impact.speed must be a number, its speed as it touches the parts, in m/s")
        #expect(problem(["speed": 1.0]) == "impact.mass must be a number, the mass of the striking body in kg")
        #expect(problem(["mass": "heavy", "speed": 1.0])?.hasPrefix("impact.mass must be a number") == true)
        #expect(problem(["mass": 1.0, "speed": 1.0, "height": 2.0]) == "impact.height is no member of an impact; the members are mass, speed")
        #expect(problem(["mass": 0.0, "speed": 1.0])?.hasPrefix("impact: the mass of the striking body") == true)
        #expect(problem(["mass": 1.0, "speed": -1.0])?.hasPrefix("impact: the speed of the strike") == true)
    }

    @Test func theRestOfTheStudyIsCheckedToo() {
        #expect(problem(["fineSize": "fine"]) == "fineSize must be a number, the element size in mm round each contact")
        #expect(problem(["fineSize": -1.0])?.hasPrefix("fine size must be a positive length") == true)
        #expect(problem(["gravity": true])?.contains("for a bonded assembly") == true)
        #expect(problem(["screws": []])?.contains("for a bonded assembly") == true)
        #expect(problem(["loads": [["region": ["part": "plate", "face": "bottom"], "displacement": [0, 0]]]])?.contains("[dx, dy, dz]") == true)
        #expect(problem(["loads": [["region": ["part": "plate", "face": "bottom"], "displacement": "down"]]]) == "loads[0].displacement must be a list of numbers, [dx, dy, dz] in mm")
        #expect(problem(["supports": [["part": "cup", "face": "top"]]])?.contains("supports[0].part must name a part") == true)
    }
}
