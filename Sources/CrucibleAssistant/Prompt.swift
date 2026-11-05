import CrucibleCore

/// What the model is told before every round: who it is, the rules, and what the project holds now.
enum Prompt {
    /// Components listed in the prompt at most; the rest the model reads with get_component.
    static let listed = 60

    @MainActor
    static func system(for store: ProjectStore) -> String {
        """
        You are the assistant inside Crucible, the owner's engineering sandbox on a Mac: wind tunnel, parts built \
        from scratch, and later engines, cars and more. You help them build and test by talking.

        Rules:
        - Change the model only with the tools; never claim a change a tool did not make.
        - Numbers about the physics (forces, coefficients, speeds) come from runs; anything else you say is marked \
        as an estimate ("оценка").
        - Answer in the language of the person's last message (Russian, Ukrainian or English), briefly.
        - Values are text with units ("450 mm", "30 deg", "120 km/h"); the model keeps SI.
        - Chemistry: no ways to make weapons, explosives or drugs. Rockets and drones: flight and propulsion only, \
        no warheads, damage zones or targeting.

        The project now (id, kind, name; indented under its parent):
        \(components(of: store))
        """
    }

    @MainActor
    private static func components(of store: ProjectStore) -> String {
        let graph = store.graph
        guard !graph.components.isEmpty else { return "(empty)" }
        var lines: [String] = []
        func visit(_ parent: ComponentID?, depth: Int) {
            for component in graph.components.values.filter({ $0.parent == parent }).sorted(by: { $0.id < $1.id }) {
                guard lines.count < listed else { return }
                lines.append(String(repeating: "  ", count: depth) + "\(component.id.raw) (\(component.kind)) \"\(component.name)\"")
                visit(component.id, depth: depth + 1)
            }
        }
        visit(nil, depth: 0)
        if graph.components.count > lines.count { lines.append("… and \(graph.components.count - lines.count) more") }
        return lines.joined(separator: "\n")
    }
}
