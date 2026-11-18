import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A strength study as a model writes it, read and checked before any solver sees it; no FreeCAD.
@Suite struct CADStudyReaderTests {
    private func read(_ json: String) throws -> CADStudy {
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try CADStudyReader.study(from: object)
    }

    /// What reading `json` says is wrong with it, or nil when it reads.
    private func complaint(_ json: String) throws -> String? {
        do {
            _ = try read(json)
            return nil
        } catch let failure as CADStudyReader.Failure {
            return failure.description
        }
    }

    private let held = #""supports": [{"face": "left"}]"#
    private let pushed = #""loads": [{"region": {"face": "right"}, "force": [0, 0, -100]}]"#

    @Test func aStudyIsReadTheWayAModelWritesIt() throws {
        let study = try read(#"{"material": "Steel", \#(held), \#(pushed), "meshSize": 2}"#)
        #expect(study.material.name == "steel" && study.material.yieldStrength == 235e6)
        #expect(study.supports == [CADRegion(face: "left")])
        #expect(study.loads == [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -100])])
        #expect(study.meshSize == 2)
        let bolted = try read(#"{"material": "aluminium", "supports": [{"axis": "z", "radius": 4}, {"face": "bottom", "near": [10, 5, 0]}], "loads": [{"region": {"axis": "x"}, "pressure": 5}]}"#)
        #expect(bolted.supports == [CADRegion(axis: "z", radius: 4), CADRegion(face: "bottom", near: [10, 5, 0])])
        #expect(bolted.loads == [CADLoad(region: CADRegion(axis: "x"), pressure: 5)] && bolted.meshSize == nil)
    }

    @Test func aMaterialOfTheirOwnComesInGigapascalsAndMegapascals() throws {
        let brass = try read(#"{"material": "brass", "youngsGPa": 100, "poisson": 0.34, "densityKgM3": 8500, "yieldMPa": 200, \#(held), \#(pushed)}"#)
        #expect(brass.material == CADMaterial(name: "brass", youngs: 100e9, poisson: 0.34, density: 8500, yieldStrength: 200e6))
        let unnamed = try read(#"{"youngsGPa": 3.5, "poisson": 0.36, "densityKgM3": 1250, "yieldMPa": 50, \#(held), \#(pushed)}"#)
        #expect(unnamed.material.name == "custom")
    }

    @Test func aMaterialThatIsNotKnownOrNotWhollyGivenIsNamed() throws {
        let unknown = try #require(try complaint(#"{"material": "brass", \#(held), \#(pushed)}"#))
        #expect(unknown.contains("brass") && unknown.contains("steel, stainless steel, aluminium, titanium, ABS") && unknown.contains("youngsGPa"), "\(unknown)")
        let half = try #require(try complaint(#"{"material": "brass", "youngsGPa": 100, "poisson": 0.34, \#(held), \#(pushed)}"#))
        #expect(half.contains("densityKgM3") && half.contains("yieldMPa") && !half.contains("missing youngsGPa"), "\(half)")
        let none = try #require(try complaint(#"{\#(held), \#(pushed)}"#))
        #expect(none.contains("material is required"), "\(none)")
        let absurd = try #require(try complaint(#"{"youngsGPa": 100, "poisson": 0.7, "densityKgM3": 8500, "yieldMPa": 200, \#(held), \#(pushed)}"#))
        #expect(absurd.contains("Poisson"), "\(absurd)")
    }

    @Test func gravityIsTrueOrAVectorAndCanBeTheOnlyLoad() throws {
        let weighed = try read(#"{"material": "steel", \#(held), "gravity": true}"#)
        #expect(weighed.gravity == SIMD3(0, 0, -9.80665) && weighed.loads.isEmpty, "\(String(describing: weighed.gravity))")
        let sideways = try read(#"{"material": "steel", \#(held), \#(pushed), "gravity": [0, -9.81, 0]}"#)
        #expect(sideways.gravity == SIMD3(0, -9.81, 0) && sideways.loads.count == 1)
        #expect(try read(#"{"material": "steel", \#(held), "loads": [], "gravity": true}"#).loads.isEmpty)
        #expect(try read(#"{"material": "steel", \#(held), \#(pushed), "gravity": false}"#).gravity == nil)
        let word = try #require(try complaint(#"{"material": "steel", \#(held), "gravity": "down"}"#))
        #expect(word.hasPrefix("gravity must be true"), "\(word)")
        let none = try #require(try complaint(#"{"material": "steel", \#(held)}"#))
        #expect(none.contains("loads is required") && none.contains("gravity"), "\(none)")
    }

    @Test func aStudyMayAskForLargeDeflections() throws {
        #expect(try read(#"{"material": "steel", \#(held), \#(pushed), "largeDeflection": true}"#).largeDeflection)
        #expect(try !read(#"{"material": "steel", \#(held), \#(pushed)}"#).largeDeflection)
        #expect(try complaint(#"{"material": "steel", \#(held), \#(pushed), "largeDeflection": "yes"}"#) == "largeDeflection must be true or false")
    }

    @Test func aPlasticStudyFlowsPastYieldWithTheHardeningItIsGiven() throws {
        #expect(try read(#"{"material": "steel", \#(held), \#(pushed)}"#).hardening == nil, "elastic unless it says so")
        #expect(try read(#"{"material": "steel", \#(held), \#(pushed), "plastic": true}"#).hardening == 0)
        #expect(try read(#"{"material": "steel", \#(held), \#(pushed), "plastic": true, "hardeningMPa": 2100}"#).hardening == 2100e6)
        #expect(try read(#"{"material": "steel", \#(held), \#(pushed), "plastic": false}"#).hardening == nil)
        #expect(try complaint(#"{"material": "steel", \#(held), \#(pushed), "hardeningMPa": 2100}"#) == "hardeningMPa goes with plastic: true")
        #expect(try complaint(#"{"material": "steel", \#(held), \#(pushed), "plastic": "yes"}"#) == "plastic must be true or false")
        #expect(try complaint(#"{"material": "steel", \#(held), \#(pushed), "plastic": true, "hardeningMPa": -5}"#)?.contains("hardening") == true)
    }

    @Test func aMistakeIsNamedWithItsPlace() throws {
        let noSupports = try #require(try complaint(#"{"material": "steel", \#(pushed)}"#))
        #expect(noSupports.contains("supports is required"), "\(noSupports)")
        let noLoads = try #require(try complaint(#"{"material": "steel", \#(held)}"#))
        #expect(noLoads.contains("loads is required"), "\(noLoads)")
        let badFace = try #require(try complaint(#"{"material": "steel", "supports": [{"face": "left"}, {"face": "up"}], \#(pushed)}"#))
        #expect(badFace.hasPrefix("supports[1].face") || badFace.hasPrefix("supports[1]:"), "\(badFace)")
        let flat = try #require(try complaint(#"{"material": "steel", \#(held), "loads": [{"face": "right", "force": [0, 0, -1]}]}"#))
        #expect(flat.contains("loads[0].face is no member of a load") && flat.contains("region"), "\(flat)")
        let shortForce = try #require(try complaint(#"{"material": "steel", \#(held), "loads": [{"region": {"face": "right"}, "force": [0, 1]}]}"#))
        #expect(shortForce.hasPrefix("loads[0]:") && shortForce.contains("[fx, fy, fz]"), "\(shortForce)")
        let noRegion = try #require(try complaint(#"{"material": "steel", \#(held), "loads": [{"force": [0, 0, -1]}]}"#))
        #expect(noRegion.contains("loads[0].region"), "\(noRegion)")
        let stray = try #require(try complaint(#"{"material": "steel", \#(held), \#(pushed), "thickness": 3}"#))
        #expect(stray.contains("thickness is no member of a study"), "\(stray)")
        let text = try #require(try complaint(#"{"material": "steel", "supports": ["left"], \#(pushed)}"#))
        #expect(text.contains("supports[0] must be a region"), "\(text)")
        let size = try #require(try complaint(#"{"material": "steel", \#(held), \#(pushed), "meshSize": -1}"#))
        #expect(size.contains("mesh size"), "\(size)")
    }

    @Test func aMaterialCardOfTheProjectIsFoundByItsName() throws {
        // The project's card by its name in any case, before the table's; a card named as one of the table stands for it here. A name
        // that is neither lists the cards with the table.
        let card = CADMaterial(name: "Мой сплав", youngs: 200e9, poisson: 0.3, density: 7800, yieldStrength: 600e6)
        func object(_ material: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(#"{"material": "\#(material)", \#(held), \#(pushed)}"#.utf8)) as? [String: Any])
        }
        #expect(try CADStudyReader.study(from: object("мой СПЛАВ"), known: [card]).material == card)
        let shadow = CADMaterial(name: "steel", youngs: 1e9, poisson: 0.3, density: 1000, yieldStrength: 1e6)
        #expect(try CADStudyReader.study(from: object("steel"), known: [shadow]).material == shadow)
        #expect(try CADStudyReader.study(from: object("steel")).material.yieldStrength == 235e6)
        #expect(throws: CADStudyReader.Failure(
            description: "material brass is none of Мой сплав, steel, stainless steel, aluminium, titanium, ABS; for another one give youngsGPa, poisson, densityKgM3, yieldMPa with it")) {
            try CADStudyReader.study(from: object("brass"), known: [card])
        }
        // The vibration and assembly studies find it the same way.
        #expect(try CADStudyReader.modeStudy(from: ["material": "мой сплав"], known: [card]).material == card)
        let assembled = try CADStudyReader.assemblyStudy(
            from: ["material": "Мой сплав", "supports": [["part": "a", "face": "left"]], "loads": [["region": ["part": "b", "face": "right"], "force": [0.0, 0.0, -1.0]]]],
            parts: ["a", "b"], own: ["a": CADMaterials.all[0]], known: [card])
        #expect(assembled.materials["a"] == CADMaterials.all[0] && assembled.materials["b"] == card)
    }
}
