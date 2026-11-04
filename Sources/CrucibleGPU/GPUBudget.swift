import Metal

public enum BudgetError: Error, Equatable, Sendable {
    case exceedsCap(requested: Int, available: Int)
}

/// A promise about how much GPU memory a run may take, checked before anything is allocated.
public struct GPUBudget: Sendable {
    public let capBytes: Int
    public private(set) var reserved: Int = 0

    public init(capBytes: Int) { self.capBytes = capBytes }

    public mutating func reserve(_ bytes: Int) throws(BudgetError) {
        let available = capBytes - reserved
        guard bytes <= available else { throw .exceedsCap(requested: bytes, available: available) }
        reserved += bytes
    }
}

extension GPUContext {
    /// At most `cap` bytes, and always `headroom` bytes below the working set macOS recommends for this GPU.
    public func defaultBudget(cap: Int = 17_000_000_000, headroom: Int = 4_000_000_000) -> GPUBudget {
        GPUBudget(capBytes: min(cap, Int(device.recommendedMaxWorkingSetSize) - headroom))
    }
}
