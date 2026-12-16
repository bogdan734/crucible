import AppKit
import CrucibleGeometry
import Observation
import SwiftUI
import simd

/// The colours of the 3D view's background and of the floor grid drawn on it: the light gradient of a CAD program, or a dark one.
public enum ViewportBackground: Equatable, Sendable {
    case cad, dark

    /// Top and bottom of the gradient.
    var gradient: (top: SIMD3<Float>, bottom: SIMD3<Float>) {
        switch self {
        case .cad: ([0.78, 0.83, 0.90], [0.97, 0.98, 1.0])
        case .dark: ([0.10, 0.12, 0.16], [0.04, 0.045, 0.055])
        }
    }

    /// The floor grid's fine lines and its stronger ones every fifth.
    var grid: (fine: SIMD4<Float>, strong: SIMD4<Float>) {
        switch self {
        case .cad: ([0.62, 0.67, 0.74, 1], [0.45, 0.50, 0.58, 1])
        case .dark: ([0.18, 0.20, 0.24, 1], [0.33, 0.36, 0.42, 1])
        }
    }
}

/// Where the 3D view looks from, shared by the viewport that draws it and by the controls that move it: the view cube, the standard
/// views of the View menu, zoom to fit. A move a control makes is animated, as a CAD program's is, and a move the pointer makes
/// stops it.
@MainActor @Observable
public final class ViewportNavigator {
    /// The views a CAD program names: the model is seen from the side its name says, with z up.
    public enum StandardView: String, CaseIterable, Identifiable, Sendable {
        case front, back, left, right, top, bottom, isometric

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .front: "Спереди"
            case .back: "Сзади"
            case .left: "Слева"
            case .right: "Справа"
            case .top: "Сверху"
            case .bottom: "Снизу"
            case .isometric: "Изометрия"
            }
        }

        /// The key that shows the view, with ⌘.
        public var key: Character {
            switch self {
            case .front: "1"
            case .back: "2"
            case .left: "3"
            case .right: "4"
            case .top: "5"
            case .bottom: "6"
            case .isometric: "7"
            }
        }

        /// Where the eye stands round the target: rad around +z from +x, and rad above the floor. From above or below the eye is
        /// kept a hair off the pole, as the camera's limit is, so that "up" on the screen still means +y.
        var angles: (yaw: Float, pitch: Float) {
            let pole = OrbitCamera.maxPitch
            switch self {
            case .front: return (-.pi / 2, 0)
            case .back: return (.pi / 2, 0)
            case .left: return (.pi, 0)
            case .right: return (0, 0)
            case .top: return (-.pi / 2, pole)
            case .bottom: return (-.pi / 2, -pole)
            case .isometric: return (-.pi / 4, asin(1 / Float(3).squareRoot()))
            }
        }

        /// The side of the cube whose outward normal points at the eye of this view; nil for the isometric corner.
        var normal: SIMD3<Float>? {
            switch self {
            case .front: [0, -1, 0]
            case .back: [0, 1, 0]
            case .left: [-1, 0, 0]
            case .right: [1, 0, 0]
            case .top: [0, 0, 1]
            case .bottom: [0, 0, -1]
            case .isometric: nil
            }
        }
    }

    public var camera = OrbitCamera.initial
    public var background = ViewportBackground.cad
    /// Draws the view again; the view sets it.
    @ObservationIgnored var redraw: () -> Void = {}
    /// The box of what the view shows, for zoom to fit; the view sets it.
    @ObservationIgnored var boundsProvider: () -> AABB? = { nil }
    @ObservationIgnored private var animation: Task<Void, Never>?

    public init() {}

    /// Turns the eye round the target to the side `view` names, keeping the distance.
    public func show(_ view: StandardView, animated: Bool = true) {
        var goal = camera
        (goal.yaw, goal.pitch) = view.angles
        move(to: goal, animated: animated)
    }

    /// Turns the eye to look from `direction`, the way of an edge or a corner of the view cube, keeping the distance.
    public func look(from direction: SIMD3<Float>, animated: Bool = true) {
        let d = simd_normalize(direction)
        var goal = camera
        goal.pitch = max(-OrbitCamera.maxPitch, min(OrbitCamera.maxPitch, asin(d.z)))
        if abs(d.x) > 1e-6 || abs(d.y) > 1e-6 { goal.yaw = atan2(d.y, d.x) }
        move(to: goal, animated: animated)
    }

    /// Puts the whole model in the view: the target at the middle of its box, as far off as its size asks. Nothing is done while
    /// nothing is drawn.
    public func fit(animated: Bool = true) {
        guard let box = boundsProvider(), !box.isEmpty else { return }
        var goal = camera
        goal.target = SIMD3<Float>((box.min + box.max) / 2)
        // A ball round the box fits the view when the eye is its radius over the sine of half the field of view away; a tenth more
        // leaves a margin.
        let radius = Float(simd_length(box.size) / 2)
        goal.distance = min(max(1.1 * radius / sin(goal.fieldOfView / 2), OrbitCamera.distanceRange.lowerBound), OrbitCamera.distanceRange.upperBound)
        move(to: goal, animated: animated)
    }

    /// The pointer takes the view over: an animation under way stops where it is.
    func userMoved() {
        animation?.cancel()
        animation = nil
    }

    /// Waits for the animation under way to end.
    public func settle() async { await animation?.value }

    private func move(to goal: OrbitCamera, animated: Bool) {
        animation?.cancel()
        guard animated else {
            camera = goal
            animation = nil
            redraw()
            return
        }
        let start = camera
        animation = Task { [weak self] in
            let steps = 14
            for step in 1...steps {
                guard !Task.isCancelled, let self else { return }
                let t = Float(step) / Float(steps)
                camera = start.blended(to: goal, by: t * t * (3 - 2 * t))
                redraw()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

extension OrbitCamera {
    /// Part of the way to `goal`, `t` from 0 to 1: the angles by the short way round, the distance by its logarithm.
    func blended(to goal: OrbitCamera, by t: Float) -> OrbitCamera {
        var turn = goal.yaw - yaw
        turn -= 2 * .pi * (turn / (2 * .pi)).rounded()
        var next = self
        next.target = target + (goal.target - target) * t
        next.distance = exp(log(distance) + (log(goal.distance) - log(distance)) * t)
        next.yaw = yaw + turn * t
        next.pitch = pitch + (goal.pitch - pitch) * t
        return next
    }
}

/// What the middle button does: CAD programs differ on it, so the person picks whose habit they have.
public enum MiddleButtonStyle: String, CaseIterable, Identifiable, Sendable {
    /// As in Fusion 360, Inventor and AutoCAD: it pans, and with ⇧ it turns.
    case pans
    /// As in SolidWorks: it turns, and with ⌃ it pans.
    case turns

    public static let key = "viewport.middleButton"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pans: "Сдвиг (Fusion 360, Inventor, AutoCAD)"
        case .turns: "Вращение (SolidWorks)"
        }
    }

    public static func chosen(_ defaults: UserDefaults = .standard) -> MiddleButtonStyle {
        defaults.string(forKey: key).flatMap(MiddleButtonStyle.init(rawValue:)) ?? .pans
    }

    func turns(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        switch self {
        case .pans: modifiers.contains(.shift)
        case .turns: !modifiers.contains(.control)
        }
    }
}

extension FocusedValues {
    /// The navigator of the window in front, for the View menu.
    public var viewportNavigator: ViewportNavigator? {
        get { self[NavigatorKey.self] }
        set { self[NavigatorKey.self] = newValue }
    }

    private struct NavigatorKey: FocusedValueKey { typealias Value = ViewportNavigator }
}
