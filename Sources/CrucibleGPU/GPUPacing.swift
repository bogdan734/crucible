/// How long a job that steps the GPU in stretches rests between them, so that other apps, which draw on the same GPU, get
/// their turn: stepping back to back keeps it full and the rest of the Mac stutters.
public enum GPUPacing {
    /// The rest after a stretch that took `busy` seconds, when the job may take `share` (0.1 ... 1) of the GPU:
    /// busy / (busy + rest) = share.
    public static func rest(afterBusy busy: Double, share: Double) -> Double {
        busy * (1 / Swift.min(Swift.max(share, 0.1), 1) - 1)
    }
}
