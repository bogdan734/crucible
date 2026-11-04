import CryptoKit
import Foundation

/// How hard a run tries: seconds for `look`, hours for `reference`.
public enum Fidelity: String, Codable, CaseIterable, Sendable {
    case look, work, fine, reference
}

/// A number from a run, in SI, with the unit to show it in and, when known, its uncertainty in the same unit.
public struct Measured: Codable, Equatable, Sendable {
    public let value: Double
    public let unit: UnitSymbol
    public let uncertainty: Double?

    public init(_ value: Double, _ unit: UnitSymbol, uncertainty: Double? = nil) {
        self.value = value
        self.unit = unit
        self.uncertainty = uncertainty
    }
}

public struct RunResult: Codable, Equatable, Sendable {
    public let kind: String
    public let fidelity: Fidelity
    public let metrics: [String: Measured]
    /// Curves over time, for example drag coefficient against seconds.
    public let series: [String: [SIMD2<Double>]]

    public init(kind: String, fidelity: Fidelity, metrics: [String: Measured], series: [String: [SIMD2<Double>]]) {
        self.kind = kind
        self.fidelity = fidelity
        self.metrics = metrics
        self.series = series
    }
}

public protocol Simulation: Sendable {
    static var kind: String { get }
    /// Changes whenever results would change; part of the cache key.
    var version: String { get }
    func run(
        _ graph: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> RunResult
}

/// Runs simulations and remembers results by model, target, fidelity and solver version.
public actor RunService {
    private struct Key: Hashable {
        let kind: String
        let version: String
        let target: ComponentID
        let fidelity: Fidelity
        let model: String
    }

    private var cache: [Key: RunResult] = [:]

    public init() {}

    public func run(
        _ simulation: some Simulation, graph: ModelGraph, target: ComponentID, fidelity: Fidelity,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> RunResult {
        let key = Key(
            kind: type(of: simulation).kind, version: simulation.version, target: target, fidelity: fidelity,
            model: try Self.fingerprint(graph))
        if let cached = cache[key] { return cached }
        let result = try await simulation.run(graph, target: target, fidelity: fidelity, progress: progress)
        cache[key] = result
        return result
    }

    /// SHA-256 of the model as it is saved, so equal models give equal keys.
    static func fingerprint(_ graph: ModelGraph) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(graph)).map { String(format: "%02x", $0) }.joined()
    }
}
