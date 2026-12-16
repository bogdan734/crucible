import AppKit
import CrucibleAssistant
import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import CrucibleGeometry
import CrucibleWorld
import Foundation
import MetalKit
import SceneKit
import SwiftUI
import Testing

@testable import CrucibleUI

/// The pictures of the README, drawn off screen from the app's own views and renderers. Run with `CRUCIBLE_README_DIR=docs/images`; without
/// it the suite does nothing. FreeCAD (`vendor/FreeCAD.app`) is needed for the parts and the stress, a Copernicus tile for the world.
private let outputFolder = ProcessInfo.processInfo.environment["CRUCIBLE_README_DIR"].map { URL(fileURLWithPath: $0) }

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@MainActor @Suite(.serialized, .enabled(if: outputFolder != nil && CADEngine.isAvailable(), "set CRUCIBLE_README_DIR to write the pictures")) struct ReadmeShotsTests {
    private func write(_ bitmap: NSBitmapImageRep, _ name: String) throws {
        let folder = try #require(outputFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: folder.appending(path: name + ".png"))
    }

    /// A picture drawn by a renderer as an image of `points`.
    private func image(_ rendered: RenderedImage, points: CGSize) throws -> NSImage {
        let provider = try #require(CGDataProvider(data: Data(rendered.bgra) as CFData))
        let picture = try #require(CGImage(
            width: rendered.width, height: rendered.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rendered.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        return NSImage(cgImage: picture, size: points)
    }

    /// The call of the CAD set's `bracket` case, which builds an L bracket with two holes.
    private func bracketCall() throws -> JSONValue {
        let file = try Data(contentsOf: root.appending(path: "Validation/assistant/cad.json"))
        let cases = try #require(try JSONDecoder().decode(JSONValue.self, from: file)["cases"])
        guard case .array(let list) = cases, case .array(let rounds)? = list.first(where: { $0["id"] == "bracket" })?["solution"],
            case .array(let calls) = rounds[0], let arguments = calls[0]["arguments"]
        else { throw CADError.failed("the bracket case is not there") }
        return arguments
    }

    private func project() async throws -> (ProjectStore, CADPartBuilder, ToolBox) {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        let builder = CADPartBuilder()
        let tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil, scene: try? SceneProbe(), cad: builder)
        let made = await tools.call(ToolCall(id: "b", name: "cad_build", arguments: try bracketCall()), turn: UUID())
        #expect(made.result["error"] == nil, "\(made.result)")
        return (store, builder, tools)
    }

    @Test func theWindowWithACADPartItsTreeTheViewCubeAndItsSteps() async throws {
        let (store, builder, _) = try await project()
        let part = try #require(store.graph.components.values.first { $0.kind == CADPart.kind }?.id)
        let features = FeatureTreeModel(store: store, builder: builder)
        await features.buildAll()
        let navigator = ViewportNavigator()
        let renderer = try ViewportRenderer(context: try GPUContext(), view: MTKView(frame: .zero))
        renderer.navigator = navigator
        let scene = ViewportScene(graph: store.graph, registry: store.registry, selection: part)
        renderer.scene = scene
        let tools = ViewportTools()
        navigator.show(.isometric, animated: false)
        navigator.fit(animated: false)
        let size = CGSize(width: 760, height: 780)
        let picture = try image(try #require(renderer.snapshot(width: 1520, height: 1560)), points: size)
        let view = HStack(spacing: 0) {
            ComponentTreeView(nodes: ComponentTree.nodes(graph: store.graph), selection: .constant(part), onMove: { _, _ in }).frame(width: 210)
            Divider()
            ZStack {
                Image(nsImage: picture).resizable()
                VStack {
                    ViewToolbar(navigator: navigator).padding(8)
                    Spacer()
                    ViewportStatusBar(selection: ViewportStatusBar.selection(part, in: store.graph, registry: store.registry), navigator: navigator)
                }
                VStack {
                    HStack {
                        Spacer()
                        ViewCubeView(navigator: navigator).padding(10)
                    }
                    Spacer()
                }
                VStack {
                    Spacer()
                    HStack {
                        VStack(alignment: .leading, spacing: 8) {
                            RulerControl(tools: tools)
                            SectionControl(tools: tools, bounds: scene.shapes?.bounds)
                        }
                        Spacer()
                    }
                    .padding(EdgeInsets(top: 0, leading: 12, bottom: 34, trailing: 12))
                }
            }
            .frame(width: size.width, height: size.height)
            Divider()
            InspectorView(model: InspectorModel(store: store), component: part, level: .engineer, highlight: nil, features: features).frame(width: 340)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        try write(try hostedSnapshot(view, size: CGSize(width: 1312, height: 780), name: "readme-window"), "window")
        await builder.stop()
    }

    @Test func theStressOfAPlateWithTwoHolesSolvedByCalculiX() async throws {
        let engine = CADEngine()
        let recipe = CADRecipe(features: [
            .box("plate", size: [100, 60, 8]), .cylinder("first", radius: 7, height: 20, at: [32, 30, -5]), .cut("one", base: "plate", tool: "first"),
            .cylinder("second", radius: 7, height: 20, at: [66, 30, -5]), .cut("two", base: "one", tool: "second"),
        ])
        var study = CADStudy(
            material: try #require(CADMaterials.named("steel")), supports: [CADRegion(face: "left")],
            loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -1100])], meshSize: 2)
        study.plot = true
        let stress = try await engine.stress(recipe, study: study)
        let surface = try MeshImport.load(try await engine.run(recipe).stl).welded()
        let mesh = StressPlot.refined(surface, maxEdge: 2)
        let values = try CADStressField(file: try #require(stress.fieldFile)).values(at: mesh.vertices)
        let limit = Float(235)
        let plot = StressPlot.scene(mesh: mesh, values: values, limit: limit, aspect: 900 / 520)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = plot.scene
        renderer.pointOfView = plot.camera
        let snapshot = renderer.snapshot(atTime: 0, with: CGSize(width: 900, height: 520), antialiasingMode: .multisampling4X)
        let view = VStack(spacing: 8) {
            Image(nsImage: snapshot).resizable().frame(width: 900, height: 520)
            HStack {
                Text("0").font(.caption.monospacedDigit())
                LinearGradient(colors: StressPlotView.ramp, startPoint: .leading, endPoint: .trailing).frame(height: 14).clipShape(.rect(cornerRadius: 3))
                Text("\(Int(limit)) МПа и выше").font(.caption.monospacedDigit())
            }
            .padding(.horizontal, 24).padding(.bottom, 12)
        }
        .frame(width: 900, height: 560)
        .background(Color(white: 0.94))
        try write(try hostedSnapshot(view, size: CGSize(width: 900, height: 560), name: "readme-stress"), "stress")
        await engine.stop()
    }

    @Test func theSheetOfTheBracketDrawnByTheCADExporter() throws {
        let pages = try DrawingPicture.images(from: root.appending(path: "Validation/assistant/images/drawing-bracket.pdf"), pages: 1)
        let sheet = try #require(pages.first)
        try write(try #require(NSBitmapImageRep(data: sheet.data)), "drawing")
    }

    /// A real conversation with a model on this Mac: `CRUCIBLE_PROVIDER=ollama OLLAMA_MODEL=qwen2.5:3b` with Ollama running.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_PROVIDER"] == "ollama", "set CRUCIBLE_PROVIDER=ollama for the chat picture"))
    func theAssistantOnALocalModelChangingTheTunnel() async throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        try store.apply(.add(Component(id: "block", kind: "box", name: "Брусок", parent: "tunnel")), origin: .user)
        let chat = ChatModel(store: store, runner: nil, library: nil, cad: nil, makeProvider: { ChatModel.fromSettings(meter: $0) })
        for said in ["Высота бруска пусть будет 300 мм", "Поставь скорость потока 120 км/ч"] {
            chat.draft = said
            await chat.send()
            #expect(chat.error == nil, "\(chat.error ?? "")")
        }
        let tunnel = try #require(store.graph.components["tunnel"])
        guard case .number(let speed)? = tunnel.values["speed"] else { Issue.record("\(tunnel.values)"); return }
        guard case .number(let height)? = store.graph.components["block"]?.values["sizeZ"] else { Issue.record("no height"); return }
        #expect(abs(speed - 120 / 3.6) < 0.01 && abs(height - 0.3) < 1e-6, "\(speed) \(height)")
        let view = ChatPanel(model: chat).background(Color(nsColor: .windowBackgroundColor))
        try write(try hostedSnapshot(view, size: CGSize(width: 420, height: 400), name: "readme-chat"), "chat")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: root.appending(path: "vendor/dem/Copernicus_DSM_COG_10_N46_00_E006_00_DEM.tif").path)))
    func theWorldRoundAPlaceInTheChablaisAlps() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 6)))
        let place = WorldSite(latitude: 46.30 * .pi / 180, longitude: 6.75 * .pi / 180, height: 1500, date: morning, weather: WorldWeather.presets[0])
        let model = WorldModeModel(load: { site in
            try WorldHeightfield(
                terrain: WorldTerrain(directory: root.appending(path: "vendor/dem")), latitude: site.latitude, longitude: site.longitude,
                span: WorldModeModel.span, cells: WorldModeModel.cells)
        })
        model.isOn = true
        await model.refresh(site: place)
        // Nine kilometres off to the north, a little above the ridges, looking south with the morning sun from the left.
        model.orbit(dx: (-2.4 - 1.4) / 0.008, dy: (0.2 - 0.3) / 0.008)
        model.zoom(factor: 9000 / 800)
        let renderer = try ViewportRenderer(context: try GPUContext(), view: MTKView(frame: .zero))
        renderer.world = model
        let picture = try #require(renderer.snapshot(width: 1280, height: 640))
        let drawn = try image(picture, points: CGSize(width: 1280, height: 640))
        let tiff = try #require(drawn.tiffRepresentation)
        try write(try #require(NSBitmapImageRep(data: tiff)), "world")
    }
}
