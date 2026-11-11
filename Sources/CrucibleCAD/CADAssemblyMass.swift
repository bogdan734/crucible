import CrucibleCore
import CrucibleGeometry
import Foundation
import simd

/// What the parts of an assembly weigh together and where the mass of the whole is centred, in the frame of the assembly.
public struct CADAssemblyMass: Equatable, Sendable {
    /// A part as it stands: its solid, what it is made of and where the solver put it.
    public struct Part: Equatable, Sendable {
        public var id: ComponentID
        /// Cubic metres.
        public var volume: Double
        /// In metres, in the part's own axes.
        public var centerOfMass: SIMD3<Double>
        public var material: CADMaterial?
        /// In the frame of the assembly.
        public var pose: CADPose

        public init(id: ComponentID, volume: Double, centerOfMass: SIMD3<Double>, material: CADMaterial?, pose: CADPose) {
            self.id = id
            self.volume = volume
            self.centerOfMass = centerOfMass
            self.material = material
            self.pose = pose
        }
    }

    /// Kilograms.
    public var mass: Double
    /// Metres.
    public var centerOfMass: SIMD3<Double>
    /// The parts that have no material: their mass is not in the total.
    public var unweighed: [ComponentID]

    /// Nil while no part has a material, since then there is nothing to weigh.
    public init?(_ parts: [Part]) {
        var mass = 0.0
        var moment = SIMD3<Double>.zero
        var unweighed: [ComponentID] = []
        for part in parts {
            guard let material = part.material else {
                unweighed.append(part.id)
                continue
            }
            let own = part.volume * material.density
            let turn = ShapeFrame.rotation(rx: part.pose.rotation.x, ry: part.pose.rotation.y, rz: part.pose.rotation.z)
            mass += own
            moment += own * ShapeFrame(rotation: turn, translation: part.pose.position, scale: 1).apply(part.centerOfMass)
        }
        guard mass > 0 else { return nil }
        self.mass = mass
        self.centerOfMass = moment / mass
        self.unweighed = unweighed
    }
}
