import CrucibleGeometry
import Foundation
import simd

/// Where a part stands: its origin in metres and its turn in radians about x, y and z, applied in that order, which is
/// the frame the model's `x`, `y`, `z` and `rx`, `ry`, `rz` describe.
public struct CADPose: Equatable, Sendable {
    public var position: SIMD3<Double>
    public var rotation: SIMD3<Double>

    public static let identity = CADPose(position: .zero, rotation: .zero)

    public init(position: SIMD3<Double> = .zero, rotation: SIMD3<Double> = .zero) {
        self.position = position
        self.rotation = rotation
    }
}

/// A built part on its way into an assembly: its solid (the STEP the engine wrote) and where it starts.
public struct CADAssemblyPart: Equatable, Sendable {
    public var name: String
    public var step: URL
    public var pose: CADPose
    /// A screw, a nut or a washer: a section that runs along its axis leaves it whole (`CADPartRecipe.isFastener`).
    public var fastener: Bool
    /// A shaft, a pin or a key, which the owner marked (`CADPart.isLeftWhole`): a section that runs along its long side leaves it whole.
    public var whole: Bool

    public init(name: String, step: URL, pose: CADPose = .identity, fastener: Bool = false, whole: Bool = false) {
        self.name = name
        self.step = step
        self.pose = pose
        self.fastener = fastener
        self.whole = whole
    }
}

public struct CADAssemblySolution: Equatable, Sendable {
    public struct Interference: Equatable, Sendable {
        public var a: String
        public var b: String
        /// Cubic metres the two parts share.
        public var volume: Double
    }

    public var poses: [String: CADPose]
    /// The box round each part where it ended, in metres.
    public var bounds: [String: AABB]
    public var interferences: [Interference]

    /// The box round all the parts.
    public var extent: AABB { bounds.values.reduce(AABB.empty) { $0.union($1) } }
}

/// A solid read back from a STEP file.
public struct CADImportedPart: Equatable, Sendable {
    public var name: String
    public var pose: CADPose
    /// Cubic metres.
    public var volume: Double
    public var bounds: AABB
    /// The solid alone in its own frame, as a STEP file; only when the call asked for the solids to be written.
    public var file: URL?
}

extension CADEngine {
    /// Places the parts so that every mate holds, with FreeCAD's assembly solver. The first part stays where it is; a part
    /// no mate reaches keeps its pose. A mate that cannot hold, alone or beside the others, fails the call and names itself.
    /// With `export` the placed parts are also written as one STEP file.
    public func assemble(_ parts: [CADAssemblyPart], mates: [CADMate], export: URL? = nil) async throws -> CADAssemblySolution {
        for (number, mate) in mates.enumerated() {
            if let problem = mate.problem() { throw CADError.failed("mate \(number) (\(mate.kind.rawValue)): \(problem)") }
        }
        var body: [String: Any] = [
            "op": "assemble",
            "parts": parts.map { ["name": $0.name, "step": $0.step.path, "position": Self.millimetres($0.pose.position), "rotation": Self.degrees($0.pose.rotation)] },
            "mates": try mates.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) },
        ]
        if let export { body["export"] = export.path }
        let reply = try await request(body)
        guard let placements = reply["placements"] as? [String: [String: Any]], let bounds = reply["bounds"] as? [String: [String: Any]] else {
            throw CADError.failed("the engine's reply lacks placements")
        }
        return CADAssemblySolution(
            poses: try placements.mapValues { try Self.pose(from: $0) },
            bounds: try bounds.mapValues { try Self.box(from: $0) },
            interferences: (reply["interferences"] as? [[String: Any]] ?? []).compactMap {
                guard let a = $0["a"] as? String, let b = $0["b"] as? String, let volume = $0["volume"] as? Double else { return nil }
                return CADAssemblySolution.Interference(a: a, b: b, volume: volume / 1e9)
            })
    }

    /// The solids a STEP file holds, with their names, poses (where the file stands each, groups inside groups counted) and
    /// volumes. With `folder` each solid is also written there as a file of its own, in its own frame: the pose is where
    /// to stand it.
    public func inspectSTEP(_ file: URL, writingSolidsTo folder: URL? = nil) async throws -> [CADImportedPart] {
        var body: [String: Any] = ["op": "inspect_step", "step": file.path]
        if let folder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            body["out"] = folder.path
        }
        let reply = try await request(body)
        guard let parts = reply["parts"] as? [[String: Any]] else { throw CADError.failed("the engine's reply lacks parts") }
        return try parts.map { part in
            guard let name = part["name"] as? String, let volume = part["volume"] as? Double else { throw CADError.failed("a part of the reply lacks its name or volume") }
            return CADImportedPart(
                name: name, pose: try Self.pose(from: part), volume: volume / 1e9, bounds: try Self.box(from: part),
                file: (part["file"] as? String).map { URL(fileURLWithPath: $0) })
        }
    }

    static func millimetres(_ metres: SIMD3<Double>) -> [Double] { [metres.x * 1000, metres.y * 1000, metres.z * 1000] }
    static func degrees(_ radians: SIMD3<Double>) -> [Double] { [radians.x, radians.y, radians.z].map { $0 * 180 / .pi } }

    private static func triple(_ value: Any?, _ name: String) throws -> SIMD3<Double> {
        guard let numbers = value as? [Double], numbers.count == 3 else { throw CADError.failed("reply lacks \(name)") }
        return SIMD3(numbers[0], numbers[1], numbers[2])
    }

    private static func pose(from reply: [String: Any]) throws -> CADPose {
        CADPose(position: try triple(reply["position"], "position") / 1000, rotation: try triple(reply["rotation"], "rotation") * .pi / 180)
    }

    private static func box(from reply: [String: Any]) throws -> AABB {
        AABB(min: try triple(reply["min"], "min") / 1000, max: try triple(reply["max"], "max") / 1000)
    }
}
