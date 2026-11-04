import CrucibleCore
import SwiftUI

/// The project window: components on the left, the 3D view in the middle, parameters on the right.
public struct MainWindow: View {
    let store: ProjectStore

    @State private var selection: ComponentID?
    @State private var level: Level = .engineer
    @State private var showsPalette = false
    @State private var highlight: ParamKey?
    @State private var flow = FlowRunModel()
    @State private var fidelity: Fidelity = .look
    @Environment(\.undoManager) private var undoManager

    public init(store: ProjectStore) { self.store = store }

    public var body: some View {
        NavigationSplitView {
            ComponentTreeView(nodes: ComponentTree.nodes(graph: store.graph), selection: $selection)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } detail: {
            ViewportView(
                scene: ViewportScene(graph: store.graph, registry: store.registry, selection: selection), overlay: flow.overlay,
                onSelect: { selection = $0 })
                .overlay(alignment: .topLeading) { FlowHUD(flow: flow) }
                .inspector(isPresented: .constant(true)) {
                    InspectorView(model: InspectorModel(store: store), component: selection, level: level, highlight: highlight)
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 460)
                }
        }
        .toolbar { toolbar }
        .sheet(isPresented: $showsPalette) {
            CommandPaletteView(model: PaletteModel(store: store), selection: selection, onPick: pick)
        }
        .onChange(of: undoManager, initial: true) { store.undoManager = undoManager }
        .onAppear { selection = selection ?? ComponentTree.nodes(graph: store.graph).first?.id }
        .onDeleteCommand(perform: removeSelection)
        .frame(minWidth: 960, minHeight: 600)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Menu("Добавить", systemImage: "plus") {
                Button("Шар") { addBody(shape: "sphere") }
                Button("Цилиндр") { addBody(shape: "cylinder") }
                Button("Коробка") { addBody(shape: "box") }
            }
            Button("Удалить", systemImage: "trash", action: removeSelection)
                .disabled(selection == nil)
        }
        ToolbarItemGroup {
            Button("Отменить", systemImage: "arrow.uturn.backward") { undoManager?.undo() }
                .disabled(!store.canUndo)
            Button("Вернуть", systemImage: "arrow.uturn.forward") { undoManager?.redo() }
                .disabled(!store.canRedo)
        }
        ToolbarItemGroup {
            Picker("Точность", selection: $fidelity) {
                Text("Взгляд").tag(Fidelity.look)
                Text("Рабочий").tag(Fidelity.work)
                Text("Точный").tag(Fidelity.fine)
                Text("Эталон").tag(Fidelity.reference)
            }
            if flow.isRunning {
                Button("Стоп", systemImage: "stop.fill") { flow.cancel() }
            } else {
                Button("Продуть", systemImage: "wind") { runTunnel() }
                    .disabled(tunnel == nil)
                    .keyboardShortcut("r")
            }
        }
        ToolbarItemGroup {
            Picker("Уровень", selection: $level) {
                Text("Новичок").tag(Level.novice)
                Text("Инженер").tag(Level.engineer)
                Text("Эксперт").tag(Level.expert)
            }
            .pickerStyle(.segmented)
            Button("Найти параметр", systemImage: "magnifyingglass") { showsPalette = true }
                .keyboardShortcut("k")
        }
    }

    private var tunnel: ComponentID? {
        store.graph.components.values.filter { $0.kind == "wind_tunnel" }.map(\.id).min()
    }

    private func runTunnel() {
        guard let tunnel else { return }
        flow.run(graph: store.graph, tunnel: tunnel, fidelity: fidelity)
    }

    private func addBody(shape: String) {
        let id = store.graph.freshID(prefix: "body")
        let body = Component(
            id: id, kind: "primitive", name: "Тело \(id.raw.dropFirst(4))", parent: tunnel, values: ["shape": .choice(shape)])
        do {
            try store.apply(.add(body), origin: .user)
            selection = id
        } catch {
            assertionFailure("adding a body failed: \(error)")
        }
    }

    private func removeSelection() {
        guard let id = selection else { return }
        do {
            try store.apply(.remove(id), origin: .user)
            selection = nil
        } catch {
            assertionFailure("removing a component failed: \(error)")
        }
    }

    private func pick(_ result: PaletteModel.Result) {
        showsPalette = false
        selection = result.component
        highlight = result.key
        Task {
            try? await Task.sleep(for: .seconds(2))
            highlight = nil
        }
    }
}
