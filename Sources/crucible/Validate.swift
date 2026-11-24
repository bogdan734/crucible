import CrucibleFlow
import Foundation

/// Runs the cases of a suite, all or those named `only`, and prints `case · check · ours · reference · rule · ok`. True when there
/// was a case to run and all passed.
func runValidation(_ suite: ValidationSuite, only: String?, _ context: ValidationContext) async -> Bool {
    let cases = suite.cases(named: only)
    var allPassed = !cases.isEmpty
    print("case\tcheck\tours\treference\trule\tok\tseconds")
    for validation in cases {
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
