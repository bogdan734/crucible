import Foundation
import simd

/// When a part held and pushed as a strength study says bows out of its line: the factors the loads would have to be multiplied
/// by, lowest first, for an ideal part with no flaw.
public struct CADBuckling: Equatable, Sendable {
    public struct Mode: Equatable, Sendable {
        /// How many times the loads must grow for the part to buckle this way. Below 0 the loads would have to be reversed, and then
        /// only the sign means anything: a column pulled by 1 kN that a push of 10.8 kN buckles came out at -63 674.
        public var factor: Double
        /// Where the part moves most as it buckles, metres, and which way, a unit vector; how far means nothing.
        public var movesMostAt: SIMD3<Double>
        public var direction: SIMD3<Double>
    }

    public var modes: [Mode]
    public var nodes: Int
    public var elements: Int
    /// The element size the mesh was made with, millimetres.
    public var meshSize: Double
    public var seconds: Double
}
