import Foundation

/// One finished run kept with the project: its numbers and the model exactly as it was run, so two runs can be
/// compared parameter by parameter.
public struct RunRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let date: Date
    public var label: String
    public let target: ComponentID
    public let result: RunResult
    public let model: ModelGraph

    public init(id: UUID = UUID(), date: Date = Date(), label: String, target: ComponentID, result: RunResult, model: ModelGraph) {
        self.id = id
        self.date = date
        self.label = label
        self.target = target
        self.result = result
        self.model = model
    }
}
