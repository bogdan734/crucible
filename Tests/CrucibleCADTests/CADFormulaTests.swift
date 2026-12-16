import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// The formulas of a recipe: functions of angles in degrees, as every other angle of a recipe is, and of lengths.
@Suite struct CADFormulaTests {
    private func value(_ text: String, _ parameters: [String: CADValue] = [:]) throws -> Double {
        try CADResolver(parameters: parameters).evaluate(text)
    }

    /// What is wrong with a formula, in the words the model gets; nil when it is fine.
    private func problem(_ text: String, _ parameters: [String: CADValue] = [:]) -> String? {
        do {
            _ = try value(text, parameters)
            return nil
        } catch {
            return "\(error)"
        }
    }

    @Test func anglesGoInAndComeOutInDegrees() throws {
        let wanted: [(String, Double)] = [
            ("sin(30)", 0.5), ("cos(60)", 0.5), ("tan(45)", 1), ("asin(0.5)", 30), ("acos(0.5)", 60), ("atan(1)", 45),
            ("atan2(1, -1)", 135), ("atan2(-1, 1)", -45), ("sin(-30)", -0.5),
        ]
        for (text, expected) in wanted {
            let got = try value(text)
            #expect(abs(got - expected) < 1e-9, "\(text) = \(got)")
        }
    }

    @Test func theQuarterTurnsAreExactNotAHairOff() throws {
        let wanted: [(String, Double)] = [
            ("sin(0)", 0), ("sin(90)", 1), ("sin(180)", 0), ("sin(270)", -1), ("sin(360)", 0), ("sin(-90)", -1),
            ("cos(0)", 1), ("cos(90)", 0), ("cos(180)", -1), ("cos(270)", 0), ("cos(450)", 0), ("cos(-90)", 0),
        ]
        for (text, expected) in wanted {
            let got = try value(text)
            #expect(got == expected, "\(text) = \(got)")
        }
    }

    @Test func rootsAbsolutesLeastsAndGreatestsAndPi() throws {
        #expect(try value("sqrt(16)") == 4 && value("abs(-2.5)") == 2.5 && value("abs(2.5)") == 2.5)
        #expect(try value("min(3, 1, 2)") == 1 && value("max(3, 1, 2)") == 3 && value("min(7)") == 7)
        #expect(abs(try value("2 * pi * 10") - 20 * Double.pi) < 1e-12)
    }

    @Test func functionsNestAndTakeFormulasAndParameters() throws {
        #expect(try value("sqrt(w * w + h * h)", ["w": 3, "h": 4]) == 5)
        #expect(abs(try value("r * cos(a)", ["r": 10, "a": 60]) - 5) < 1e-12)
        #expect(abs(try value("sin( 30 ) + max(1, sqrt(4))") - 2.5) < 1e-12)
        #expect(try value("-sqrt(4) + 1") == -1)
        #expect(abs(try value("atan2(h, w)", ["w": 1, "h": 1]) - 45) < 1e-9)
        let resolver = try CADResolver(parameters: ["a": "sqrt(2)", "b": "a * a", "c": "max(a, 1) / 2"])
        #expect(abs(resolver.values["b"]! - 2) < 1e-12 && abs(resolver.values["c"]! - 2.0.squareRoot() / 2) < 1e-12)
    }

    @Test func aPowerBindsTighterThanAProductGoesToTheRightAndTakesTheMinusOnlyAfterIt() throws {
        #expect(try value("2 ^ 10") == 1024 && value("2 * 3 ^ 2") == 18 && value("2 ^ 3 ^ 2") == 512)
        #expect(try value("-2 ^ 2") == -4 && value("2 ^ -1") == 0.5 && value("(-2) ^ 2") == 4 && value("2 ^ 0.5 * 2 ^ 0.5") > 1.999999)
        #expect(try abs(value("r ^ 2 * pi", ["r": 10]) - 100 * Double.pi) < 1e-9 && abs(value("sqrt(2) ^ 2") - 2) < 1e-12)
        #expect(try value("w ^ 3 / 2", ["w": 4]) == 32 && value("8 ^ (1 / 3)") == 2)
    }

    @Test func aPowerThatHasNoValueIsRefusedWithItsFormula() {
        // The last one divides by an infinity, which would come out as a zero that looks like a number.
        for text in ["(-8) ^ 0.5", "0 ^ -1", "10 ^ 400", "1 / (0 ^ -1)"] {
            let words = problem(text)
            #expect(words?.contains("\"\(text)\" is not a number") == true, "\(text): \(words ?? "no problem")")
        }
    }

    @Test func roundFloorAndCeilTakeOneNumberAndKeepTheirSides() throws {
        #expect(try value("round(2.4)") == 2 && value("round(2.5)") == 3 && value("round(-2.5)") == -3)
        #expect(try value("floor(2.9)") == 2 && value("floor(-2.1)") == -3 && value("floor(5)") == 5)
        #expect(try value("ceil(2.1)") == 3 && value("ceil(-2.9)") == -2 && value("ceil(5)") == 5)
        #expect(try value("round(w / 3 * 100) / 100", ["w": 10]) == 3.33 && value("ceil(l / p)", ["l": 100, "p": 30]) == 4)
        #expect(problem("floor(1, 2)")?.contains("floor takes 1 number") == true && problem("round()")?.contains("round takes 1 number") == true)
    }

    @Test func aParameterMayBeCalledByTheNameOfAFunctionOrPi() throws {
        #expect(try value("sin + 1", ["sin": 2]) == 3)
        #expect(try value("pi", ["pi": 3]) == 3, "a part's own pi is the one used")
        #expect(try value("pi") == Double.pi)
    }

    @Test func aFormulaThatIsNotANumberIsRefusedAndNamed() {
        for text in ["sqrt(-1)", "asin(2)", "acos(-1.5)", "tan(90)", "1 / 0"] {
            let words = problem(text)
            #expect(words?.contains(text) == true, "\(text): \(words ?? "no problem")")
        }
        #expect(problem("sqrt(-1)")?.contains("not a number") == true)
    }

    @Test func aFunctionThatIsNotThereOrIsGivenTheWrongNumbersIsRefusedWithTheWayOut() {
        let unknown = problem("cosine(1)") ?? ""
        #expect(unknown.contains("unknown function cosine") && unknown.contains("sin, cos, tan, asin, acos, atan, atan2, sqrt, abs, min, max, round, floor, ceil"), "\(unknown)")
        let wanted: [(String, String)] = [
            ("sin(1, 2)", "sin takes 1 number"), ("sqrt()", "sqrt takes 1 number"), ("atan2(1)", "atan2 takes 2 numbers"),
            ("min()", "min takes at least 1 number"),
        ]
        for (text, words) in wanted { #expect(problem(text)?.contains(words) == true, "\(text): \(problem(text) ?? "no problem")") }
        #expect(problem("sin(30")?.contains("missing )") == true)
        #expect(problem("max(1,")?.contains("expected a value") == true)
    }
}

/// A part drawn with functions in its numbers, built with FreeCAD: the volume says the angles were read in degrees.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADFormulaBuildTests {
    @Test func aHexNutIsDrawnFromItsAcrossFlatsByTheCornersOfItsCircle() async throws {
        // 13 mm across flats, 6.5 mm thick, a hole of Ø8: the corners lie on a circle of s / (2 cos 30°), 60° apart.
        let corners: [[CADValue]] = (0..<6).map { [.formula("R * cos(\($0 * 60))"), .formula("R * sin(\($0 * 60))")] }
        let recipe = CADRecipe(
            parameters: ["s": 13, "R": "s / (2 * cos(30))"],
            features: [
                .pad("blank", sketch: .polygon(corners), distance: 6.5),
                .cylinder("bore", radius: 4, height: 8, at: [0, 0, -1]),
                .cut("nut", base: "blank", tool: "bore"),
            ])
        let engine = CADEngine()
        let result = try await engine.run(recipe)
        let flats = 13.0
        let hexagon = flats * flats * 3.0.squareRoot() / 2
        let expected = (hexagon - Double.pi * 16) * 6.5
        #expect(abs(result.volume * 1e9 - expected) < 1e-3, "\(result.volume * 1e9) mm3, expected \(expected)")
        let size = (result.bounds.max - result.bounds.min) * 1000
        let acrossCorners = flats / cos(30 * Double.pi / 180)
        #expect(abs(size.x - acrossCorners) < 1e-6 && abs(size.y - flats) < 1e-6 && abs(size.z - 6.5) < 1e-6, "\(size)")
        await engine.stop()
    }

    @Test func holesOnACircleAreAtTheAnglesTheFormulasSay() async throws {
        // Six holes of Ø4 on a circle of radius 20 round a plate's middle: the cut takes six cylinders' worth of volume.
        let holes: [CADFeature] = (0..<6).map { index in
            .cylinder("hole\(index)", radius: 2, height: 12, at: [.formula("50 + 20 * cos(\(index * 60))"), .formula("50 + 20 * sin(\(index * 60))"), -1])
        }
        var steps: [CADFeature] = [.box("plate", size: [100, 100, 10])] + holes
        var previous = "plate"
        for index in 0..<6 {
            steps.append(.cut("cut\(index)", base: previous, tool: "hole\(index)"))
            previous = "cut\(index)"
        }
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: steps))
        let expected = 100 * 100 * 10.0 - 6 * Double.pi * 4 * 10
        #expect(abs(result.volume * 1e9 - expected) < 1e-3, "\(result.volume * 1e9) mm3, expected \(expected)")
        #expect(result.solids == 1 && result.faces == 6 + 6, "\(result.faces) faces")
        await engine.stop()
    }
}
