import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A heat study as a model writes it, temperatures in °C, read and checked before any solver sees it; no FreeCAD.
@Suite struct CADHeatStudyReaderTests {
    private func read(_ json: String) throws -> CADHeatStudy {
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try CADStudyReader.heatStudy(from: object)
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

    private let held = #""held": [{"region": {"face": "left"}, "celsius": 80}]"#
    private let air = #""air": [{"coefficient": 10, "celsius": 20}]"#
    private let copper = #""material": "copper", "youngsGPa": 117, "poisson": 0.34, "densityKgM3": 8940, "yieldMPa": 70"#

    @Test func aMaterialCardOfTheProjectIsHeatedByItsName() throws {
        // A card with its heat numbers, named in any case; the table's material when the name is the table's.
        let card = CADMaterial(name: "Мой сплав", youngs: 200e9, poisson: 0.3, density: 7800, yieldStrength: 600e6, conductivity: 40, expansion: 12e-6)
        let object = try #require(JSONSerialization.jsonObject(with: Data(#"{"material": "МОЙ сплав", \#(held)}"#.utf8)) as? [String: Any])
        #expect(try CADStudyReader.heatStudy(from: object, known: [card]).material == card)
    }

    @Test func aHeatStudyIsReadInCelsiusWattsAndFilmCoefficients() throws {
        let study = try read(
            #"{"material": "Aluminium", \#(held), "inflows": [{"region": {"axis": "z", "radius": 4}, "watts": 5}], "air": [{"coefficient": 10, "celsius": 20}, {"region": {"face": "top"}, "coefficient": 50, "celsius": 30}], "power": 3, "supports": [{"face": "left"}], "gravity": true, "probes": [[50, 5, 5]], "meshSize": 2}"#)
        #expect(study.material.name == "aluminium" && study.material.conductivity == 167)
        #expect(study.held == [CADHeldTemperature(region: CADRegion(face: "left"), kelvin: 80 + 273.15)])
        #expect(study.inflows == [CADHeatInflow(region: CADRegion(axis: "z", radius: 4), watts: 5)])
        #expect(
            study.convection == [
                CADConvection(coefficient: 10, ambient: 20 + 273.15), CADConvection(region: CADRegion(face: "top"), coefficient: 50, ambient: 30 + 273.15),
            ])
        #expect(study.power == 3 && study.supports == [CADRegion(face: "left")] && study.meshSize == 2)
        #expect(study.probes == [SIMD3(0.05, 0.005, 0.005)], "probes are written in mm: \(study.probes)")
        #expect(study.gravity == SIMD3(0, 0, -9.80665))
        #expect(study.reference == 293.15, "the part is free of stress at 20 °C")
        let bare = try read(#"{"material": "steel", \#(held), \#(air)}"#)
        #expect(bare.inflows.isEmpty && bare.power == nil && bare.supports.isEmpty && bare.probes.isEmpty && bare.meshSize == nil && bare.gravity == nil)
    }

    @Test func aMaterialOfTheirOwnNeedsItsConductivityAndWithSupportsItsExpansion() throws {
        let own = try read(#"{\#(copper), "conductivityWmK": 390, "expansionUmMK": 17, \#(held), \#(air), "supports": [{"face": "left"}]}"#)
        #expect(own.material.name == "copper" && own.material.conductivity == 390 && own.material.expansion == 17e-6)
        #expect(own.material.youngs == 117e9 && own.material.yieldStrength == 70e6)
        let cold = try complaint(#"{\#(copper), \#(held), \#(air)}"#)
        #expect(cold?.contains("conductivityWmK") == true, "\(cold ?? "none")")
        let stiff = try complaint(#"{\#(copper), "conductivityWmK": 390, \#(held), \#(air), "supports": [{"face": "left"}]}"#)
        #expect(stiff?.contains("expansionUmMK") == true, "\(stiff ?? "none")")
        // Without supports no stress is asked, so the expansion is not needed.
        #expect(try read(#"{\#(copper), "conductivityWmK": 390, \#(held), \#(air)}"#).material.expansion == nil)
        let mixed = try complaint(#"{"material": "steel", "conductivityWmK": 45, \#(held), \#(air)}"#)
        #expect(mixed?.contains("a material of your own") == true, "\(mixed ?? "none")")
    }

    @Test func aMistakeIsToldWhereItIs() throws {
        #expect(try complaint(#"{"material": "steel", "power": 10}"#)?.contains("no way out") == true)
        #expect(try complaint(#"{"material": "steel", "held": [{"region": {"face": "left"}}]}"#)?.hasPrefix("held[0].celsius is required") == true)
        #expect(try complaint(#"{"material": "steel", "held": [{"celsius": 50}]}"#)?.hasPrefix("held[0].region is required") == true)
        #expect(try complaint(#"{"material": "steel", \#(held), "inflows": [{"region": {"face": "right"}}]}"#)?.hasPrefix("inflows[0].watts is required") == true)
        #expect(try complaint(#"{"material": "steel", \#(held), "air": [{"celsius": 20}]}"#)?.hasPrefix("air[0].coefficient is required") == true)
        let side = try complaint(#"{"material": "steel", \#(held), "air": [{"region": {"side": "top"}, "coefficient": 10, "celsius": 20}]}"#)
        #expect(side?.hasPrefix("air[0].region.side is no member") == true, "\(side ?? "none")")
        #expect(try complaint(#"{"material": "steel", \#(held), "loads": []}"#)?.hasPrefix("loads is no member of a heat study") == true)
        #expect(try complaint(#"{"material": "steel", \#(held), "probes": [[50, 5]]}"#) == "probes[0] must be a point [x, y, z] in mm")
        // The study's own check counts from 1; the model is told the place it wrote.
        #expect(try complaint(#"{"material": "steel", "held": [{"region": {"face": "left"}, "celsius": -300}]}"#) == "held[0] must be above absolute zero")
        #expect(try complaint(#"{"material": "steel", \#(held), "air": [{"coefficient": 0, "celsius": 20}]}"#) == "air[0] needs a film coefficient above 0 W/(m2 K)")
        #expect(CADStudyReader.placed("inflow 2 has no flat face looking up") == "inflows[1] has no flat face looking up")
        #expect(CADStudyReader.placed("support 3: name a face") == "supports[2]: name a face" && CADStudyReader.placed("load 1 has") == "loads[0] has")
        #expect(CADStudyReader.placed("the heat has no way out") == "the heat has no way out")
    }
}
