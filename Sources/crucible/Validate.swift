import CrucibleFlow
import Foundation

/// Runs every case of a suite and prints `case · check · ours · reference · rule · ok`. True when all pass.
func runValidation(_ suite: ValidationSuite, _ context: ValidationContext) async -> Bool {
    var allPassed = true
    print("case\tcheck\tours\treference\trule\tok\tseconds")
    for validation in suite.cases {
        let start = Date()
        do {
            let results = try await validation.run(context)
            let seconds = Date().timeIntervalSince(start)
            for result in results {
                allPassed = allPassed && result.passed
                print([
                    validation.name, result.name, format(result.value), format(result.reference), describe(result.rule),
                    result.passed ? "ok" : "FAIL", String(format: "%.1f", seconds),
                ].joined(separator: "\t"))
            }
        } catch {
            allPassed = false
            print("\(validation.name)\terror\t\(error)")
        }
    }
    return allPassed
}

private func format(_ value: Double) -> String { String(format: "%.5g", value) }

private func describe(_ rule: ValidationResult.Rule) -> String {
    switch rule {
    case .relative(let tolerance): "±\(format(tolerance * 100)) %"
    case .absolute(let tolerance): "±\(format(tolerance))"
    case .atLeast: "≥"
    }
}
