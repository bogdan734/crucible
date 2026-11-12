import Foundation
import Testing

@testable import CrucibleCAD

/// Where a part lives and for how long, as a model writes it, read and checked before any solver sees it; no FreeCAD.
@Suite struct CADEnvironmentReaderTests {
    private func read(_ json: String) throws -> CADEnvironment {
        try CADStudyReader.environment(from: try JSONSerialization.jsonObject(with: Data(json.utf8)))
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

    @Test func anEnvironmentIsReadTheWayAModelWritesIt() throws {
        #expect(try read(#"{"class": "C3", "years": 20}"#) == CADEnvironment(corrosivity: .c3, years: 20))
        let full = try read(#"{"class": "cx", "years": 50, "outdoors": true, "celsius": 40, "zincUm": 85}"#)
        #expect(full.corrosivity == .cx && full.years == 50 && full.outdoors && full.celsius == 40 && abs(full.zinc - 85e-6) < 1e-15)
    }

    @Test func anEnvironmentThatCannotBeUsedIsNamed() throws {
        let water = try complaint(#"{"class": "immersion", "years": 20}"#)
        #expect(water?.contains("C1, C2, C3, C4, C5 or CX") == true && water?.contains("immersion") == true, "\(water ?? "read")")
        #expect(try complaint(#"{"class": "C3"}"#)?.hasPrefix("environment.years is required") == true)
        #expect(try complaint(#"{"years": 20}"#)?.hasPrefix("environment.class is required") == true)
        #expect(try complaint(#"{"class": "C3", "years": 0}"#)?.contains("more than 0") == true)
        #expect(try complaint(#"{"class": "C3", "years": 20, "zincUm": -5}"#)?.contains("zincUm") == true)
        #expect(try complaint(#"{"class": "C3", "years": 20, "celsius": -300}"#)?.contains("celsius") == true)
        #expect(try complaint(#"{"class": "C3", "years": 20, "outdoors": "yes"}"#)?.contains("outdoors must be true or false") == true)
        #expect(try complaint(#"{"class": "C3", "years": 20, "humidity": 80}"#)?.hasPrefix("environment.humidity is no member") == true)
        #expect(try complaint(#"[1]"#)?.hasPrefix("environment must be an object") == true)
    }
}
