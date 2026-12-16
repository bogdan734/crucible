import CrucibleAssistant
import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Observation
import SceneKit
import SwiftUI

/// What the plot of one answer shows: the part's surface coloured by the stress, loaded off the main thread.
@MainActor @Observable
final class StressPlotModel: Identifiable {
    enum State {
        case loading
        case ready(scene: SCNScene, camera: SCNNode)
        case failed(String)
    }

    private(set) var state = State.loading
    /// The stress at which the plot is red, megapascals: the material's yield strength.
    let limit: Float

    init(limit: Float) { self.limit = limit }

    /// Reads the field the solver left and the part's mesh, splits the mesh down to `maxEdge` millimetres (the solver's element size)
    /// and colours the one by the other.
    func load(field file: URL, maxEdge: Float, mesh stl: @Sendable () async throws -> URL) async {
        do {
            let surface = try MeshImport.load(try await stl()).welded()
            let field = try CADStressField(file: file)
            let (mesh, values) = await Task.detached(priority: .userInitiated) {
                let fine = StressPlot.refined(surface, maxEdge: maxEdge)
                return (fine, field.values(at: fine.vertices))
            }.value
            let plot = StressPlot.scene(mesh: mesh, values: values, limit: limit)
            state = .ready(scene: plot.scene, camera: plot.camera)
        } catch {
            state = .failed(CADMessage.describe(error))
        }
    }
}

/// The stress of a part drawn on its surface, to turn with the mouse, with the ramp it is coloured by.
struct StressPlotView: View {
    let model: StressPlotModel

    var body: some View {
        VStack(spacing: 8) {
            switch model.state {
            case .loading:
                ProgressView("Рисую напряжения…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let scene, let camera):
                SceneKitView(scene: scene, camera: camera)
            case .failed(let why):
                Text(why).foregroundStyle(.red).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text("0").font(.caption.monospacedDigit())
                LinearGradient(colors: Self.ramp, startPoint: .leading, endPoint: .trailing).frame(height: 12).clipShape(.rect(cornerRadius: 3))
                Text("\(Int(model.limit)) МПа и выше").font(.caption.monospacedDigit())
            }
            Text("Напряжение по Мизесу на поверхности; красное — на пределе текучести материала и выше. Мышь вращает, колесо приближает.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(minWidth: 520, minHeight: 420)
    }

    static let ramp: [Color] = (0...8).map { step in
        let rgb = StressPlot.color(share: Float(step) / 8)
        return Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }
}

/// A SceneKit scene in a view that the mouse can turn.
private struct SceneKitView: NSViewRepresentable {
    let scene: SCNScene
    let camera: SCNNode

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = scene
        view.pointOfView = camera
        view.allowsCameraControl = true
        // The mouse turns the part about its own middle, not about the corner the drawing of it starts from.
        view.defaultCameraController.target = scene.rootNode.boundingSphere.center
        view.antialiasingMode = .multisampling4X
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        view.scene = scene
        view.pointOfView = camera
    }
}
