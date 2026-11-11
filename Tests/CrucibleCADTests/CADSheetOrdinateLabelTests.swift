import Foundation
import Testing

@testable import CrucibleCAD

/// Where the numbers of an axis of ordinates stand: over the end of their lines, leaning away from them when they are close, on a second
/// level when that is not enough, and left out for an edge when nothing else helps. Labels are made by hand, in mm on the paper.
@Suite struct CADSheetOrdinateLabelTests {
    private func labels(_ places: [Double], extent: Double = 5.6, essential: Bool = true) -> [CADSheet.OrdinateLabel] {
        places.map { .init(at: $0, extent: extent, essential: essential) }
    }

    private func slot(_ level: Int, _ side: CADSheet.OrdinateSide) -> CADSheet.OrdinateSlot? { .init(level: level, side: side) }

    @Test func numbersFarApartStandOverTheirLinesOnTheFirstLevel() {
        let slots = CADSheet.arrange(labels([0, 30, 60]), levels: 2)
        #expect(slots == [slot(0, .over), slot(0, .over), slot(0, .over)], "\(slots)")
    }

    @Test func twoCloseNumbersLeanAwayFromEachOtherOnOneLevel() {
        // 28.5 and 31.5 are four figures wide and 3 mm apart: each stands beside its own line, on the side away from the other.
        let slots = CADSheet.arrange(labels([28.5, 31.5], extent: 11.2), levels: 2)
        #expect(slots == [slot(0, .low), slot(0, .high)], "\(slots)")
    }

    @Test func threeNumbersWithinFourMillimetresShareOneLevel() {
        let slots = CADSheet.arrange(labels([0, 2, 4], extent: 2.8), levels: 2)
        #expect(slots == [slot(0, .low), slot(0, .over), slot(0, .high)], "\(slots)")
    }

    @Test func aSecondLevelIsUsedWhenNothingElseKeepsTheNumbersApart() {
        // Four numbers 1 mm apart do not part on one level.
        let slots = CADSheet.arrange(labels([10, 11, 12, 13], extent: 2.8), levels: 2)
        #expect(slots.contains { $0?.level == 1 } && slots.allSatisfy { $0 != nil }, "\(slots)")
    }

    @Test func anEdgeGivesWayToTheHolesAndTheCornerWhenTheyCannotAllBeKept() {
        // One level only, and three numbers 0.2 mm apart: the one in the middle is an edge, and is the one left out.
        let all = [
            CADSheet.OrdinateLabel(at: 10, extent: 5.6, essential: true), .init(at: 10.2, extent: 5.6, essential: false),
            .init(at: 10.4, extent: 5.6, essential: true),
        ]
        let slots = CADSheet.arrange(all, levels: 1)
        #expect(slots == [slot(0, .low), nil, slot(0, .high)], "\(slots)")
    }

    @Test func numbersThatCannotPartAtAllAreAllStillWritten() {
        let slots = CADSheet.arrange(labels([10, 10.1, 10.2, 10.3]), levels: 1)
        #expect(slots.count == 4 && slots.allSatisfy { $0 != nil }, "\(slots)")
    }

    @Test func noNumberStandsAboveTheLevelsGiven() {
        let slots = CADSheet.arrange(labels([10, 11, 12, 13], extent: 2.8), levels: 1)
        #expect(slots.allSatisfy { ($0?.level ?? 0) == 0 }, "\(slots)")
    }

    /// Whatever the places, what is written stands clear: numbers on one level apart, and no line that runs up to a level through a number
    /// below it. Places and widths from a fixed run of pseudo-random numbers; every label but the first is an edge, so that an answer exists.
    @Test func whatIsWrittenStandsClearForAnyPlacesOfEdges() {
        var seed: UInt64 = 7
        func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(1 << 31)
        }
        for trial in 0..<300 {
            var at = 0.0
            var all: [CADSheet.OrdinateLabel] = []
            for index in 0..<(2 + Int(next() * 6)) {
                at += 0.5 + next() * 14
                all.append(.init(at: at, extent: 2.8 * (1 + (next() * 4).rounded(.down)), essential: index == 0))
            }
            let levels = 1 + Int(next() * 2)
            let slots = CADSheet.arrange(all, levels: levels)
            #expect(slots[0] != nil, "the essential one is kept, trial \(trial)")
            let kept = all.indices.filter { slots[$0] != nil }
            for (position, first) in kept.enumerated() {
                for second in kept[(position + 1)...] {
                    let (a, b) = (CADSheet.reach(of: all[first], slots[first]!.side), CADSheet.reach(of: all[second], slots[second]!.side))
                    var clear: Bool
                    if slots[first]!.level == slots[second]!.level {
                        clear = a.high + 0.5 <= b.low || b.high + 0.5 <= a.low
                    } else {
                        // 0.5 is the gap that `arrange` keeps between a number and a line.
                        let (line, box) = slots[first]!.level > slots[second]!.level ? (all[first].at, b) : (all[second].at, a)
                        clear = line <= box.low - 0.5 || line >= box.high + 0.5
                    }
                    #expect(clear, "trial \(trial): \(all[first]) \(slots[first]!) against \(all[second]) \(slots[second]!)")
                }
            }
            #expect(kept.allSatisfy { slots[$0]!.level < levels }, "trial \(trial)")
        }
    }
}
