import CrucibleFlow
import Foundation
import simd

/// What the viewport draws on top of the bodies after a tunnel run: a speed slice and streamlines, in metres.
public struct FlowOverlay: Sendable {
    public struct Slice: Sendable {
        public let width: Int
        public let height: Int
        /// RGBA, row 0 at the bottom of the slice.
        public let pixels: [UInt8]
        public let origin: SIMD3<Float>
        public let across: SIMD3<Float>
        public let up: SIMD3<Float>
    }

    public let id = UUID()
    public let slice: Slice
    /// Points of each line with the local speed relative to the free stream.
    public let streamlines: [[(position: SIMD3<Float>, speed: Float)]]

    /// Speeds from 0 to 1.5 times the free stream span the colour map.
    public static let speedRange: Float = 1.5

    public init(outcome: TunnelSimulation.Outcome) { self.init(field: outcome.field, setup: outcome.setup) }

    public init(frame: TunnelFrame) { self.init(field: frame.field, setup: frame.setup) }

    /// The field is the tunnel's, whose x is along the wind; the picture is turned back by the wind's angle to lie over the model.
    public init(field: FieldSnapshot, setup: TunnelSetup) {
        let step = Float(setup.units.dx) * Float(field.stride)
        let origin = SIMD3<Float>(setup.origin)
        let (along, across) = (Float(cos(setup.turn)), Float(sin(setup.turn)))
        func model(_ p: SIMD3<Float>) -> SIMD3<Float> { [along * p.x - across * p.y, across * p.x + along * p.y, p.z] }
        let free = Float(setup.units.uLattice)
        let g = field.grid
        let middle = g.ny / 2

        var pixels = [UInt8](repeating: 0, count: g.nx * g.nz * 4)
        for z in 0..<g.nz {
            for x in 0..<g.nx {
                let k = field.index(x, middle, z)
                let color: SIMD3<Float> = field.rho[k] > 0
                    ? Colormap.viridis(simd_length(field.u[k]) / free / Self.speedRange) : [0.16, 0.17, 0.2]
                let p = (z * g.nx + x) * 4
                pixels[p] = UInt8(color.x * 255)
                pixels[p + 1] = UInt8(color.y * 255)
                pixels[p + 2] = UInt8(color.z * 255)
                pixels[p + 3] = 255
            }
        }
        slice = Slice(
            width: g.nx, height: g.nz, pixels: pixels, origin: model(origin + [0, Float(middle) * step, 0]),
            across: model([Float(g.nx - 1) * step, 0, 0]), up: [0, 0, Float(g.nz - 1) * step])

        let seeds = (0..<14).map { i in SIMD3<Float>(1, Float(middle), Float(g.nz - 1) * (0.06 + 0.88 * Float(i) / 13)) }
        streamlines = Streamlines.trace(field, from: seeds).map { line in
            line.map { p in
                let speed = (Streamlines.velocity(field, at: p).map { simd_length($0) } ?? 0) / free
                return (model(origin + p * step), speed)
            }
        }
    }
}
