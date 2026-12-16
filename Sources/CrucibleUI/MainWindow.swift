import CrucibleAssistant
import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import CrucibleWorld
import SwiftUI
import UniformTypeIdentifiers

/// The project window: components on the left, the 3D view in the middle, parameters or the chat on the right.
public struct MainWindow: View {
    private enum Side { case parameters, chat }

    let store: ProjectStore

    @State private var selection: ComponentID?
    @State private var level: Level = .engineer
    @State private var showsPalette = false
    @State private var showsLibrary = false
    @State private var showsHistory = false
    @State private var highlight: ParamKey?
    @State private var flow = FlowRunModel()
    @State private var live = LiveFlowModel()
    @State private var fidelity: Fidelity = .look
    /// What an arrow being dragged would do; shown, not yet applied.
    @State private var preview: Command?
    @State private var tools = ViewportTools()
    @State private var hover = ViewportHover()
    @State private var world = WorldModeModel()
    @State private var navigator = ViewportNavigator()
    @Environment(\.colorScheme) private var colorScheme
    @State private var side: Side = .parameters
    @State private var chat: ChatModel?
    /// Draws CAD parts with FreeCAD for the steps in the inspector and for the chat; nil where FreeCAD is not installed.
    @State private var cad: CADPartBuilder?
    @State private var features: FeatureTreeModel
    @State private var strength: StrengthModel
    @State private var heat: HeatModel
    @State private var drawing: DrawingModel
    @State private var flat: FlatModel
    @State private var printing: PrintModel
    @State private var parts: CADPartsModel
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow

    public init(store: ProjectStore) {
        self.store = store
        let builder = CADEngine.isAvailable() ? CADPartBuilder() : nil
        _cad = State(initialValue: builder)
        _features = State(initialValue: FeatureTreeModel(store: store, builder: builder))
        _strength = State(initialValue: StrengthModel(store: store, builder: builder))
        _heat = State(initialValue: HeatModel(store: store, builder: builder))
        _drawing = State(initialValue: DrawingModel(store: store, builder: builder))
        _flat = State(initialValue: FlatModel(store: store, builder: builder))
        _printing = State(initialValue: PrintModel(store: store, builder: builder))
        _parts = State(initialValue: CADPartsModel(store: store, builder: builder))
    }

    public var body: some View {
        NavigationSplitView {
            ComponentTreeView(nodes: ComponentTree.nodes(graph: store.graph), selection: $selection, onMove: move)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } detail: {
            let scene = ViewportScene(
                graph: shownGraph, registry: store.registry, selection: selection, section: tools.section, ruler: tools.ruler,
                pulledApart: tools.explosion != nil)
            ViewportView(
                scene: scene, overlay: live.isOn ? live.overlay : flow.overlay,
                onSelect: { selection = $0 }, onPreview: { preview = $0 }, onCommit: perform, onMeasure: tools.place,
                hover: live.isOn ? nil : hover)
                .showing(world)
                .navigating(navigator)
                .overlay(alignment: .topLeading) { FlowHUD(flow: flow, live: live) }
                .overlay(alignment: .top) {
                    VStack(spacing: 8) {
                        if !world.isOn { ViewToolbar(navigator: navigator) }
                        HoverCaptionView(hover: hover, scene: scene, graph: store.graph)
                    }
                    .padding(8)
                }
                // The cube turns the model's camera; the world has its own.
                .overlay(alignment: .topTrailing) {
                    if !world.isOn { ViewCubeView(navigator: navigator).padding(10) }
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        ExplodeControl(tools: tools, group: ViewportTools.group(for: selection, in: store.graph, registry: store.registry))
                        RulerControl(tools: tools)
                        SectionControl(tools: tools, bounds: scene.shapes?.bounds)
                        if world.status != .noPlace { WorldModeControl(world: world) }
                    }
                    .padding(12)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    ViewportStatusBar(selection: ViewportStatusBar.selection(selection, in: store.graph, registry: store.registry), navigator: navigator)
                }
                .inspector(isPresented: .constant(true)) {
                    VStack(spacing: 0) {
                        Picker("Справа", selection: $side) {
                            Text("Параметры").tag(Side.parameters)
                            Text("Чат").tag(Side.chat)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(8)
                        switch side {
                        case .parameters:
                            InspectorView(
                                model: InspectorModel(store: store), component: selection, level: level, highlight: highlight,
                                features: features, strength: strength, heat: heat, drawing: drawing, flat: flat, printing: printing)
                        case .chat:
                            if let chat { ChatPanel(model: chat) }
                        }
                    }
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
                }
        }
        .toolbar { toolbar }
        .sheet(isPresented: $showsPalette) {
            CommandPaletteView(model: PaletteModel(store: store), selection: selection, onPick: pick)
        }
        .sheet(isPresented: $showsHistory) {
            HistoryPanel(store: store, onClose: { showsHistory = false })
        }
        .sheet(isPresented: $showsLibrary) {
            LibraryPanel(
                store: store, selection: selection,
                onInsert: { make in
                    let (command, root) = make(tunnel, store.graph)
                    perform(command)
                    selection = root
                    showsLibrary = false
                },
                onClose: { showsLibrary = false })
        }
        // A closed window must not leave its flow running: the app stays alive without windows, and the live tunnel
        // went on stepping on the GPU at full speed with nothing to show it to.
        .onDisappear {
            flow.cancel()
            live.stop()
            Task { [cad] in await cad?.stop() }
        }
        .onChange(of: undoManager, initial: true) { store.undoManager = undoManager }
        .onChange(of: colorScheme, initial: true) {
            navigator.background = colorScheme == .dark ? .dark : .cad
            navigator.redraw()
        }
        // The world has its own camera: the Views menu is greyed while it is on.
        .focusedSceneValue(\.viewportNavigator, world.isOn ? nil : navigator)
        .onChange(of: store.graph) { _, graph in
            if live.isOn, let tunnel { live.follow(graph: graph, tunnel: tunnel) }
        }
        .onAppear {
            selection = selection ?? ComponentTree.nodes(graph: store.graph).first?.id
            chat = chat ?? ChatModel(
                store: store, runner: assistantRunner, library: PartLibrary(folder: PartLibrary.standardFolder), cad: cad,
                makeProvider: { ChatModel.fromSettings(meter: $0) })
        }
        // The parts of a project that was just opened have no mesh yet.
        .task { await features.buildAll() }
        // The ground round the project's place is read when the place changes, not at each edit of the model.
        .task(id: place) { await world.refresh(site: place) }
        .onDeleteCommand(perform: removeSelection)
        .frame(minWidth: 960, minHeight: 600)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            AddShapeMenu(onAdd: addShape, onImport: importMesh, onAddCAD: newCADPart)
            Menu("STEP и STL", systemImage: "square.and.arrow.down.on.square") {
                Button("Импорт STEP…", systemImage: "square.and.arrow.down", action: importSTEP)
                Button("Экспорт STEP…", systemImage: "square.and.arrow.up", action: exportSTEP).disabled(!canExportSTEP)
                Button("Экспорт STL для печати…", systemImage: "printer", action: exportSTL).disabled(!canExportSTL)
            }
            .disabled(cad == nil)
            .help(cad == nil ? "FreeCAD не найден" : "Файлы STEP из других CAD-программ и в них; STL одной детали для слайсера 3D-принтера")
            Menu("Заготовки", systemImage: "shippingbox") {
                ForEach(ShapePresets.all) { preset in
                    Button(preset.title) { insert(preset) }.help(preset.source)
                }
            }
            Button("Дублировать", systemImage: "plus.square.on.square", action: duplicateSelection)
                .disabled(selection == nil)
                .keyboardShortcut("d")
            Button("Библиотека", systemImage: "books.vertical") { showsLibrary = true }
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
                Text("Эталон (OpenFOAM)").tag(Fidelity.reference)
            }
            Toggle(isOn: Binding(get: { live.isOn }, set: { $0 ? startLive() : live.stop() })) {
                Label("Живой поток", systemImage: "wind.circle")
            }
            .toggleStyle(.button)
            .disabled(tunnel == nil)
            .help("Поток идёт всё время и сразу показывает правки формы")
            if flow.isRunning {
                Button("Стоп", systemImage: "stop.fill") { flow.cancel() }
            } else {
                Button("Продуть", systemImage: "wind") { runTunnel() }
                    .disabled(tunnel == nil)
                    .keyboardShortcut("r")
            }
            Button("История", systemImage: "clock.arrow.circlepath") { showsHistory = true }
            Button("Езда", systemImage: "car") { openWindow(id: "ride") }
                .help("Проехать на машине 14 степеней свободы по трассе: стрелки или WASD, геймпад")
            Button("Помощник", systemImage: "bubble.left.and.text.bubble.right") {
                side = side == .chat ? .parameters : .chat
            }
            .keyboardShortcut("j")
            .help("Чат: правки словами, продувка, объяснения (⌘J)")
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

    /// The first place in the world the project has, as it is now.
    private var place: WorldSite? {
        WorldKinds.firstSiteID(in: store.graph).flatMap { try? WorldKinds.site(of: $0, in: store.graph, registry: store.registry) }
    }

    private var tunnel: ComponentID? {
        store.graph.components.values.filter { $0.kind == "wind_tunnel" }.map(\.id).min()
    }

    private func runTunnel() {
        guard let tunnel else { return }
        live.stop()
        let model = store.graph
        let label = "Прогон \(store.runs.count + 1) · \(Self.title(of: fidelity))"
        flow.run(graph: model, tunnel: tunnel, fidelity: fidelity) { result in
            store.record(RunRecord(label: label, target: tunnel, result: result, model: model))
        }
    }

    /// Runs for the chat go the way of the run button, so they show live in the window and stay with the project.
    private var assistantRunner: ToolBox.Runner {
        let (flow, live, store) = (flow, live, store)
        return { tunnel, fidelity in
            live.stop()
            let model = store.graph
            let label = "Прогон \(store.runs.count + 1) · \(Self.title(of: fidelity)) · из чата"
            let result = try await flow.run(graph: model, tunnel: tunnel, fidelity: fidelity).value
            let record = RunRecord(label: label, target: tunnel, result: result, model: model)
            store.record(record)
            return record
        }
    }

    private static func title(of fidelity: Fidelity) -> String {
        switch fidelity {
        case .look: "взгляд"
        case .work: "рабочий"
        case .fine: "точный"
        case .reference: "эталон (OpenFOAM)"
        }
    }

    private func startLive() {
        guard let tunnel else { return }
        flow.cancel()
        live.start(graph: store.graph, tunnel: tunnel)
    }

    /// The model as the viewport draws it: with an arrow drag shown on top while one is going on, and with the parts of a group
    /// pulled apart while the view is exploded. Only the picture is changed, never the model.
    private var shownGraph: ModelGraph {
        var graph = store.graph
        if let preview, let applied = try? graph.applying(preview, registry: store.registry) { graph = applied.graph }
        guard let explosion = tools.explosion, let moved = try? explosion.moved(graph, registry: store.registry) else { return graph }
        return moved
    }

    private func addShape(_ kind: String) {
        let (command, id) = ShapePlacement.addition(kind: kind, into: selection, graph: store.graph)
        perform(command)
        selection = id
    }

    /// Nil where FreeCAD is not installed, and then the menu has no new CAD part.
    private var newCADPart: (() -> Void)? {
        guard cad != nil else { return nil }
        return addCADPart
    }

    /// A new CAD part, a cube to build on, where a new shape goes.
    private func addCADPart() {
        Task {
            switch await parts.newPart(into: selection) {
            case .done(let id): selection = id
            case .rejected(let why): Self.alert("Не создал деталь", why)
            }
        }
    }

    private func move(_ id: ComponentID, under parent: ComponentID) { perform(.move(id, parent: parent)) }

    /// Picks a mesh file, keeps it with the project and adds it; warns when it has holes.
    private func importMesh() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MeshImport.extensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let hash = try MeshStore.shared.add(data: try Data(contentsOf: url), name: url.lastPathComponent)
            let (command, id) = ShapePlacement.meshAddition(hash: hash, fileName: url.lastPathComponent, into: selection, graph: store.graph)
            perform(command)
            selection = id
            if let report = MeshStore.shared.report(hash), !report.isClosed {
                let alert = NSAlert()
                alert.messageText = "Сетка не замкнута"
                alert.informativeText = "Открытых рёбер: \(report.openEdges), лишних: \(report.nonManifoldEdges). Где внутри, а где снаружи, может определиться неверно, и продувка соврёт."
                alert.runModal()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Не прочитал файл"
            alert.informativeText = "\(error)"
            alert.runModal()
        }
    }

    private static let stepTypes = ["step", "stp"].compactMap { UTType(filenameExtension: $0) }
    private static let stlTypes = ["stl"].compactMap { UTType(filenameExtension: $0) }

    /// Picks a STEP file and brings its solids in as CAD parts; one undo takes them back.
    private func importSTEP() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.stepTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            switch await parts.importSTEP(url, into: selection) {
            case .done(let id): selection = id
            case .rejected(let why): Self.alert("Не взял файл", why)
            }
        }
    }

    /// A CAD part, or a group of them, can be written; the save panel asks before it replaces a file.
    private var canExportSTEP: Bool {
        guard let kind = selection.flatMap({ store.graph.components[$0]?.kind }) else { return false }
        return kind == CADPart.kind || kind == ShapeKinds.group.kind
    }

    private func exportSTEP() {
        guard let id = selection, let component = store.graph.components[id] else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = Self.stepTypes
        panel.nameFieldStringValue = component.name + ".step"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if case .rejected(let why) = await parts.exportSTEP(id, to: url) { Self.alert("Не записал файл", why) }
        }
    }

    /// An STL holds one CAD part: a group of parts is written as STEP.
    private var canExportSTL: Bool {
        selection.flatMap { store.graph.components[$0]?.kind } == CADPart.kind
    }

    private func exportSTL() {
        guard let id = selection, let component = store.graph.components[id] else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = Self.stlTypes
        panel.nameFieldStringValue = component.name + ".stl"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if case .rejected(let why) = await parts.exportSTL(id, to: url) { Self.alert("Не записал файл", why) }
        }
    }

    private static func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    /// A copy of the selected part beside it, with fresh ids and its formulas following the copy.
    private func duplicateSelection() {
        guard let id = selection, let original = store.graph.components[id],
            let part = try? PartFile(id, of: store.graph, name: original.name, registry: store.registry)
        else { return }
        let (command, root) = PartLibrary.insertion(part, under: original.parent, into: store.graph)
        perform(command)
        selection = root
    }

    private func insert(_ preset: ShapePreset) {
        let (command, root) = preset.make(tunnel, store.graph)
        perform(command)
        selection = root
    }

    /// A change from the window; one that the model refuses is reported with a beep.
    private func perform(_ command: Command) {
        do {
            try store.apply(command, origin: .user)
        } catch {
            NSSound.beep()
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
