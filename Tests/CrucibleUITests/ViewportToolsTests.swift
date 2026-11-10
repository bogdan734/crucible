import AppKit
import CrucibleGeometry
import SwiftUI
import Testing
import simd

@testable import CrucibleUI

/// The section switch over the 3D view; the model needs no GPU, the picture of the control only a window that is not shown.
@MainActor @Suite struct ViewportToolsTests {
    /// 2 m along x, 4 along y, 6 along z, with its corner at (1, 1, 0).
    private let bounds = AABB(min: [1, 1, 0], max: [3, 5, 6])

    @Test func aCutStartsAcrossTheMiddleOfTheModelAndSwitchesOff() {
        let tools = ViewportTools()
        tools.toggleSection(over: bounds)
        #expect(tools.section == ViewportSection(axis: .z, offset: 3))
        tools.toggleSection(over: bounds)
        #expect(tools.section == nil)
    }

    @Test func anotherAxisPutsThePlaneAcrossTheMiddleOfThatAxisAndIsRemembered() {
        let tools = ViewportTools()
        tools.toggleSection(over: bounds)
        tools.use(.x, over: bounds)
        #expect(tools.section == ViewportSection(axis: .x, offset: 2))
        tools.toggleSection(over: bounds)
        tools.toggleSection(over: bounds)
        #expect(tools.section?.axis == .x, "switched off and on again, it comes back to the axis it had")
    }

    @Test func theSideTheStartingCameraFacesIsTheOneThatGoes() {
        let tools = ViewportTools()
        tools.toggleSection(over: bounds)
        tools.use(.y, over: bounds)
        #expect(tools.section == ViewportSection(axis: .y, offset: 3, flipped: true), "the camera looks from −y, so the −y side goes")
        tools.use(.x, over: bounds)
        #expect(tools.section?.flipped == false)
    }

    @Test func flippingTakesTheOtherSideAway() {
        let tools = ViewportTools()
        tools.flip()
        #expect(tools.section == nil, "no plane, nothing to flip")
        tools.toggleSection(over: bounds)
        tools.flip()
        #expect(tools.section?.flipped == true)
        tools.flip()
        #expect(tools.section?.flipped == false)
    }

    @Test func aModelWithNothingDrawnCannotBeCut() {
        let tools = ViewportTools()
        tools.toggleSection(over: nil)
        #expect(tools.section == nil)
        tools.toggleSection(over: .empty)
        #expect(tools.section == nil)
        #expect(ViewportTools.range(of: .y, in: bounds) == 1...5)
    }

    @Test func theOffsetIsWrittenInMillimetres() {
        #expect(SectionControl.millimetres(0.1234) == "123,4 мм")
        #expect(SectionControl.millimetres(-0.02) == "-20 мм")
    }

    @Test func theControlShowsASwitchAndOnceOnTheAxisAndTheSlider() throws {
        let tools = ViewportTools()
        func picture(_ name: String) throws -> NSBitmapImageRep {
            let control = SectionControl(tools: tools, bounds: bounds).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white)
            return try hostedSnapshot(control, size: CGSize(width: 640, height: 56), name: name)
        }
        let off = try picture("section-control-off")
        tools.toggleSection(over: bounds)
        let on = try picture("section-control-on")
        #expect(off.darkPixels > 100, "the switch has its name on it: \(off.darkPixels)")
        #expect(on.darkPixels > off.darkPixels + 300, "the axis, the slider and the number are added: \(on.darkPixels) against \(off.darkPixels)")
    }
}
