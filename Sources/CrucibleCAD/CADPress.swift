import Foundation

/// How far to move a face for the force against it to come to a force asked, which is how a force presses a part that nothing but its
/// contacts hold (`CADEngine.contact`): the force is taken as a power of the travel past the touch, fitted through the two latest tries.
enum CADPress {
    /// Most tries the search makes, and how near the force against the face must come to the force asked.
    static let tries = 12
    static let tolerance = 0.005
    /// Most a try's travel past the touch grows or shrinks over the one before: a solve far past the touch is a solve of other physics.
    static let reach = 10.0

    /// The travel to try next, mm. `target` is the force asked, N; `clearance` the mm the face goes before the parts touch; `tried` the
    /// travels tried, mm, and the force against the face at each, N, the latest last.
    static func nextTravel(target: Double, clearance: Double, tried: [(travel: Double, force: Double)]) -> Double {
        // A try that met force had passed the touch; when one went less far than the clearance, the travel counts from nothing.
        let touch = tried.allSatisfy { $0.travel > clearance } ? clearance : 0
        let past = tried.map { (way: $0.travel - touch, force: $0.force) }
        guard let latest = past.last, latest.force > 0 else { return touch + reach * (past.last?.way ?? 0) }
        // With one try the force is taken as straight in the travel: a contact's force grows as steeply or more, so a try short of the
        // force asked goes past it next, and one past it falls short.
        var power = 1.0
        if past.count > 1 {
            let before = past[past.count - 2]
            let fitted = log(latest.force / before.force) / log(latest.way / before.way)
            if fitted.isFinite, fitted > 0 { power = fitted }
        }
        var way = min(max(latest.way * pow(target / latest.force, 1 / power), latest.way / reach), latest.way * reach)
        // Inside the nearest tries that fell short of the force and went past it.
        let short = past.filter { $0.force < target }.map(\.way).max(), long = past.filter { $0.force >= target }.map(\.way).min()
        if let short, let long, !(way > short && way < long) { way = (short * long).squareRoot() }
        return touch + way
    }
}
