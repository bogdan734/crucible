import AppKit
import CrucibleVehicle
import SwiftUI
import UniformTypeIdentifiers

/// The ride: the track seen from above, turned so that the car always points up, the car drawn in it, and over it the speed, the
/// gear, the engine's speed and the laps' times. Each frame drives the time since the one before (`RideModel`).
public struct RideView: View {
    @State private var model = RideModel()
    @FocusState private var focused: Bool

    public init() {}

    public var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in draw(in: &context, size: size) }
                .onChange(of: timeline.date) { _, date in model.frame(at: date) }
        }
        .overlay(alignment: .topLeading) { readout.padding(12) }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat, .up]) { press in
            guard let key = RideModel.key(for: press.key) else { return .ignored }
            model.hold(key, down: press.phase != .up)
            return .handled
        }
        .onAppear { focused = true }
        .toolbar {
            Button("Заново", systemImage: "arrow.counterclockwise") { model.restart() }
            Button("Новая трасса", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { model.newTrack() }
            Button("Телеметрия…", systemImage: "square.and.arrow.up") { saveTelemetry() }
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    private var readout: some View {
        let session = model.session, car = session.car
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(Int((car.speed * 3.6).rounded())) км/ч").font(.system(size: 28, weight: .semibold, design: .rounded))
            Text("передача \(car.state.gear) · \(Int(car.engineRPM.rounded())) об/мин")
            Text("круг \(session.laps.count + 1): \(Self.time(session.lapTime))")
            if let best = session.best { Text("лучший \(Self.time(best)) · прошлый \(Self.time(session.laps[session.laps.count - 1]))") }
            if car.surfaces.contains(.grass) { Text("трава").foregroundStyle(.orange) }
            Text("трасса \(model.seed), \(Int(session.track.length.rounded())) м · ↑↓←→ или WASD").foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .padding(10)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
    }

    /// m to the pixel's 6, the car a third of the way up from the bottom and pointing up.
    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let session = model.session, car = session.car.state, track = session.track
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.32, green: 0.55, blue: 0.27)))
        let forward = car.attitude.act(SIMD3(1, 0, 0)), heading = atan2(forward.y, forward.x)
        context.translateBy(x: size.width / 2, y: size.height * 0.66)
        context.scaleBy(x: 6, y: -6)
        context.rotate(by: .radians(.pi / 2 - heading))
        context.translateBy(x: -car.position.x, y: -car.position.y)
        var road = Path()
        road.addLines(track.points.map { CGPoint(x: $0.x, y: $0.y) })
        road.closeSubpath()
        context.stroke(road, with: .color(Color(white: 0.35)), style: StrokeStyle(lineWidth: track.width, lineJoin: .round))
        context.stroke(road, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 0.15, dash: [3, 3]))
        let start = track.point(along: 0), across = SIMD2(-sin(start.heading), cos(start.heading)) * track.width / 2
        var line = Path()
        line.move(to: CGPoint(x: start.position.x - across.x, y: start.position.y - across.y))
        line.addLine(to: CGPoint(x: start.position.x + across.x, y: start.position.y + across.y))
        context.stroke(line, with: .color(.white), lineWidth: 0.6)
        var body = context
        body.translateBy(x: car.position.x, y: car.position.y)
        body.rotate(by: .radians(heading))
        body.fill(Path(roundedRect: CGRect(x: -2.3, y: -0.9, width: 4.6, height: 1.8), cornerRadius: 0.4), with: .color(Color(red: 0.8, green: 0.1, blue: 0.1)))
        body.fill(Path(CGRect(x: 0.4, y: -0.75, width: 0.8, height: 1.5)), with: .color(Color(white: 0.15)))
    }

    /// The drive so far as CSV, wherever the person chooses.
    private func saveTelemetry() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "ride-\(model.seed).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try model.session.recording.csv.write(to: url, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).runModal() }
    }

    /// m:ss.ss.
    private static func time(_ seconds: Double) -> String {
        String(format: "%d:%05.2f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
    }
}
