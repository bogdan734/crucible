import Foundation
import Testing

@testable import CrucibleRocket

/// A grain burning back from its port: the burning surface and the port as the web burns.
@Suite struct RocketGrainTests {
    @Test func aBatesSegmentBurnsAsItsFormula() {
        // A cylinder of 30 mm radius and 100 mm length round a 10 mm port, both ends burning: 2π(r₀+w)(L−2w) + 2π(R²−(r₀+w)²), and the
        // propellant left π(R²−(r₀+w)²)(L−2w); it is burnt through at a web of 20 mm.
        let regression = RocketGrain(radius: 0.03, length: 0.1, port: .circle(radius: 0.01), burningEnds: 2).regression()
        for web in [0.0, 0.005, 0.01, 0.015] {
            let found = regression.at(web: web), port = 0.01 + web
            let area = 2 * .pi * port * (0.1 - 2 * web) + 2 * .pi * (0.03 * 0.03 - port * port)
            let volume = .pi * (0.03 * 0.03 - port * port) * (0.1 - 2 * web)
            #expect(abs(found.burningArea / area - 1) < 1e-4 && abs(found.volume / volume - 1) < 1e-4, "\(web): \(found)")
        }
        #expect(abs(regression.web - 0.02) < 1e-5, "\(regression.web)")
        #expect(regression.at(web: 0.021).burningArea == 0 && regression.at(web: 0.021).volume == 0)
        // A segment of 20 mm burning at both ends is burnt through from its ends at 10 mm, before its port reaches the casing.
        #expect(abs(RocketGrain(radius: 0.03, length: 0.02, port: .circle(radius: 0.01), burningEnds: 2).regression().web - 0.01) < 1e-12)
    }

    @Test func thePortGrowsAtTheRateOfItsBurningPerimeter() {
        // The port's edge moves at one metre a metre of web, so the port's area grows at the rate of its burning perimeter, whatever its
        // shape: a six-point star in a 40 mm casing, its points at 25 mm and its valleys at 12 mm, inhibited at both ends.
        let grain = RocketGrain(radius: 0.04, length: 0.2, port: .star(points: 6, outer: 0.025, inner: 0.012), burningEnds: 0)
        let regression = grain.regression(), step = 2e-4
        for web in [0.001, 0.004, 0.008, 0.012] {
            let rate = (regression.at(web: web + step).portArea - regression.at(web: web - step).portArea) / (2 * step)
            let perimeter = regression.at(web: web).burningArea / 0.2
            #expect(abs(rate / perimeter - 1) < 0.01, "\(web): \(rate) against \(perimeter)")
        }
        // At no web the star's perimeter: twelve edges from 25 mm to 12 mm, 30° apart; the grid cuts its corners by 0.4 %.
        let edge = (0.025 * 0.025 + 0.012 * 0.012 - 2 * 0.025 * 0.012 * cos(Double.pi / 6)).squareRoot()
        #expect(abs(regression.at(web: 0).burningArea / (12 * edge * 0.2) - 1) < 5e-3, "\(regression.at(web: 0))")
        // It burns progressively while its points round off and spread, then falls away once they reach the casing and leave slivers
        // between them, burnt through at 22.2 mm.
        let perimeters = stride(from: 0.0, through: 0.021, by: 0.003).map { regression.at(web: $0).burningArea }
        #expect(zip(perimeters.prefix(6), perimeters.dropFirst().prefix(5)).allSatisfy { $0 < $1 } && perimeters[6] < perimeters[5] && perimeters[7] < perimeters[6], "\(perimeters)")
        #expect(abs(regression.web - 0.0222) < 1e-4, "\(regression.web)")
        // While the slivers burn, what is left falls by the burning surface: the volume lost from 18 to 21 mm is the area burnt across it.
        let lost = regression.at(web: 0.018).volume - regression.at(web: 0.021).volume
        let swept = stride(from: 0.018 + 1.5e-5, to: 0.021, by: 3e-5).reduce(0.0) { $0 + regression.at(web: $1).burningArea * 3e-5 }
        #expect(abs(lost / swept - 1) < 0.01, "\(lost) against \(swept)")
    }
}
