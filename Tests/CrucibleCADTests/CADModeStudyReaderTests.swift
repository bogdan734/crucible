import Foundation
import Testing

@testable import CrucibleCAD

/// A vibration study as a model writes it, read and checked before any solver sees it; no FreeCAD.
@Suite struct CADModeStudyReaderTests {
    private func read(_ json: String) throws -> CADModeStudy {
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try CADStudyReader.modeStudy(from: object)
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

    @Test func aVibrationStudyIsReadWithSixModesAndNoSupportsUnlessItSaysSo() throws {
        let free = try read(#"{"material": "steel"}"#)
        #expect(free.material.name == "steel" && free.supports.isEmpty && free.count == 6 && free.meshSize == nil)
        let held = try read(#"{"material": "aluminium", "supports": [{"axis": "z", "radius": 4}], "count": 3, "meshSize": 2}"#)
        #expect(held.supports == [CADRegion(axis: "z", radius: 4)] && held.count == 3 && held.meshSize == 2)
        let brass = try read(#"{"material": "brass", "youngsGPa": 100, "poisson": 0.34, "densityKgM3": 8500, "yieldMPa": 200}"#)
        #expect(brass.material.youngs == 100e9 && brass.material.density == 8500)
    }

    @Test func aMistakeIsToldWhereItIs() throws {
        #expect(try complaint(#"{"material": "steel", "count": 0}"#)?.hasPrefix("count must be a whole number of modes, 1 to 30") == true)
        #expect(try complaint(#"{"material": "steel", "count": 2.5}"#)?.hasPrefix("count must be a whole number") == true)
        #expect(try complaint(#"{"material": "steel", "count": 1e30}"#)?.hasPrefix("count must be a whole number") == true)
        #expect(try complaint(#"{"material": "steel", "supports": {"face": "left"}}"#)?.hasPrefix("supports must be a list") == true)
        #expect(try complaint(#"{"material": "steel", "supports": [{"face": "up"}]}"#)?.hasPrefix("supports[0]") == true)
        #expect(try complaint(#"{"material": "steel", "loads": []}"#)?.hasPrefix("loads is no member of a vibration study") == true)
        #expect(try complaint(#"{"supports": []}"#)?.contains("material is required") == true)
        #expect(try complaint(#"{"material": "steel", "meshSize": 0}"#)?.contains("mesh size") == true)
    }
}
