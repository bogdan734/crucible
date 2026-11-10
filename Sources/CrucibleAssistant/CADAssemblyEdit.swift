import CrucibleCAD
import CrucibleCore
import Foundation

/// Mates in an edit, and an assembly that follows what changes in it.
extension EditPlan {
    static let mateVerbs = ["addMate", "removeMate"]

    /// Adds a mate to an assembly, or takes one out by its number. The mates are text in the group, so each op is one `set`.
    mutating func mate(_ word: String, _ given: [String: JSONValue], path: String) throws {
        guard box.cad != nil else { throw Failure("\(path).op: \(word) needs FreeCAD, which is not installed here") }
        let target = try component(given, path: path)
        guard CADAssembly.isAssembly(target) else {
            throw Failure("\(path).part: \(target.id.raw) is not an assembly; \(word) changes the mates of one that cad_assemble made")
        }
        let reads: Set<String> = word == "addMate" ? ["op", "part", "mate", "at"] : ["op", "part", "mate"]
        for member in given.keys.sorted() where !reads.contains(member) {
            throw Failure("\(path).\(member) is no member of \(word); it reads \(reads.sorted().joined(separator: ", "))")
        }
        var spec: CADAssemblySpec
        do {
            spec = try CADAssembly.spec(of: target)
        } catch {
            throw Failure("\(path).part: \(error)")
        }

        let number: Int
        if word == "addMate" {
            guard let value = given["mate"] else { throw Failure("\(path).mate is required: {kind, a, b, …} as in cad_assemble") }
            let added = try ToolBox.mate(value, path: "\(path).mate")
            number = try Self.position(given["at"], path: "\(path).at") ?? spec.mates.count
            guard number <= spec.mates.count else {
                throw Failure("\(path).at: the assembly has \(spec.mates.count) mates, so at is 0 to \(spec.mates.count)")
            }
            spec.mates.insert(added, at: number)
        } else {
            guard let index = try Self.position(given["mate"], path: "\(path).mate") else {
                throw Failure("\(path).mate is required: the number of the mate to take out, from 0, as an error names it: mates[1]")
            }
            guard index < spec.mates.count else {
                let known = spec.mates.isEmpty ? "the assembly has no mates" : "the mates are numbered 0 to \(spec.mates.count - 1)"
                throw Failure("\(path).mate: there is no mate \(index); \(known)")
            }
            spec.mates.remove(at: index)
            number = index
        }
        try run(.set(target.id, "assembly", .text(try CADAssembly.text(of: spec))), path: path)
        steps.append(["op": .string(word), "part": .string(target.id.raw), "mate": .number(Double(number)), "mates": .number(Double(spec.mates.count))])
        touch(target.id)
    }

    /// Solves again each assembly an op reached, a part in it changed or its mates, so that its parts follow. A part the
    /// solver moves is said in the answer, among them one an op moved by hand: the mates hold it.
    mutating func keepAssembled() async throws {
        guard let cad = box.cad else { return }
        for group in assembliesReached() {
            let assembly: CADAssembly
            let solution: CADAssemblySolution
            let command: Command
            do {
                assembly = try CADAssembly.read(group, in: working, registry: box.store.registry)
                solution = try await assembly.solve(builder: cad)
                command = try assembly.commands(for: solution)
            } catch {
                throw Failure(ToolBox.describeAssembly(error, of: group))
            }
            let moved = Self.parts(setBy: command)
            if !moved.isEmpty { try run(command, path: group.raw) }
            for id in moved { touch(id) }
            var row: [String: JSONValue] = [
                "assembly": .string(group.raw), "moved": .array(moved.map { .string($0.raw) }),
                "interferences": .array(ToolBox.interferenceRows(solution)),
            ]
            if !assembly.unmated.isEmpty { row["unmated"] = .array(assembly.unmated.map { .string($0.raw) }) }
            assemblies.append(.object(row))
        }
    }

    /// The assemblies the ops reached, in the order they were: a part inside one, or the group itself.
    private func assembliesReached() -> [ComponentID] {
        var found: [ComponentID] = []
        for id in touched {
            var node = working.components[id]
            while let current = node {
                if CADAssembly.isAssembly(current), !found.contains(current.id) { found.append(current.id) }
                node = current.parent.flatMap { working.components[$0] }
            }
        }
        return found
    }

    private static func parts(setBy command: Command) -> [ComponentID] {
        guard case .batch(let list) = command else { return [] }
        var ids: [ComponentID] = []
        for case .set(let id, _, _) in list where !ids.contains(id) { ids.append(id) }
        return ids
    }
}
