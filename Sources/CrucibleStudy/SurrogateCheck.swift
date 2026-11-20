/// How well a fast model guesses runs it did not see: the runs dealt round into folds, each fold guessed by a model fitted to the
/// others, so no run is ever guessed by a model that saw it.
public struct SurrogateCheck: Sendable, Equatable {
    /// The mean of |guess − result| / |result| over the runs.
    public let meanError: Double
    /// The share of runs whose result lies within two spreads of its guess.
    public let covered: Double

    /// The check of `data` in `folds` folds; each fold needs a run to guess and the others enough to fit.
    public static func of(_ data: RunDataset, folds: Int) throws -> SurrogateCheck {
        let runs = data.y.count
        guard folds >= 2, runs >= folds, runs - (runs + folds - 1) / folds >= 2 else {
            throw RunDataset.Failure(description: "\(data.y.count) runs are too few for \(folds) folds: each fold needs runs to guess and the rest to learn from")
        }
        var errors: [Double] = [], inside = 0
        for fold in 0..<folds {
            let learned = data.y.indices.filter { $0 % folds != fold }, guessed = data.y.indices.filter { $0 % folds == fold }
            let model = try Surrogate.fit(RunDataset(inputs: data.inputs, x: learned.map { data.x[$0] }, y: learned.map { data.y[$0] }))
            for run in guessed {
                let guess = model.predict(data.x[run])
                errors.append(abs(guess.mean - data.y[run]) / abs(data.y[run]))
                if abs(guess.mean - data.y[run]) <= 2 * guess.spread { inside += 1 }
            }
        }
        return SurrogateCheck(meanError: errors.reduce(0, +) / Double(errors.count), covered: Double(inside) / Double(errors.count))
    }
}
