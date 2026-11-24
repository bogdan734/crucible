extension VehicleSpec {
    /// The BMW 335i Coupé (E92) with the six-speed manual, as its makers and testers publish it, each number's source in `sources` and
    /// those nobody published said to be estimates. `Validation/refs/bmw_335i_e92.json` holds the same numbers with what it was checked
    /// against: the Nordschleife lap of sport auto, and Chrono's start, stop and skidpad against BMW's and Car and Driver's.
    public static let bmw335iE92 = VehicleSpec(
        name: "BMW 335i Coupé (E92), 6-speed manual", mass: 1675, frontShare: 0.52, centreHeight: 0.52, wheelbase: 2.76,
        frontTrack: 1.5, rearTrack: 1.513, torque: [[1000, 200], [1400, 400], [5000, 400], [5800, 370.5], [7000, 290]], maxRPM: 7000,
        gears: [4.055, 2.396, 1.582, 1.192, 1.0, 0.872], finalDrive: 3.077, shiftUp: 6500, shiftDown: 2500, drive: .rear,
        tire: .init(width: 225, aspect: 45, rim: 17, loadIndex: 91, friction: 0.87, rollingResistance: 0.0125),
        frontBrake: 3000, rearBrake: 1500, dragCoefficient: 0.3, frontalArea: 2.09,
        sources: [
            "mass 1675 kg: 1600 kg kerb weight (auto-data.net, 2006 BMW 3 Series Coupe E92 335i, accessed 2026-11-24) and 75 kg for the driver; sport auto's test weight was not found: estimate",
            "frontShare 0.52, centreHeight 0.52 m: estimate (Car and Driver says only that the 335i carries a larger share of its weight over the front wheels than the 330i)",
            "wheelbase 2760 mm, front track 1500 mm, rear track 1513 mm, drag coefficient 0.30, tyres 225/45 R17 91W run-flat, rear drive, six-speed manual: auto-data.net, same page",
            "torque: 400 N·m from 1400 to 5000 rpm, 225 kW at 5800 rpm (= 370.5 N·m), redline 7000 rpm: en.wikipedia.org, BMW N54 (auto-data.net gives the plateau from 1300 rpm); 200 N·m at 1000 rpm and 290 N·m at 7000 rpm (213 kW): estimate, nothing published",
            "gears 4.055 / 2.396 / 1.582 / 1.192 / 1 / 0.872: BMW Technical Training, ST709 4th Generation M3, Drivetrain (archive.org, BMWTechnicalTrainingDocuments), the table row E92 335i GS6-53BZ",
            "final drive 3.077: BMW press kit for the 2009 3 Series Coupé as a web search quoted it, not opened; Bimmerworld's product page gives 3.08 for the stock 335i: не проверено",
            "tyre friction 0.87: the skidpad figure above, used for pushing and braking too (the car stops at 1.02 g)",
            "tyre rolling resistance 0.0125: the surfaces' table for asphalt (WorldSurface)",
            "frontal area 2.09 m²: 0.84 × width 1.782 m × height 1.395 m, the usual estimate for a car's frontal area from its outline: estimate",
            "brakes 3000 and 1500 N·m a wheel: chosen so that the tyres, not the brakes, set the braking, as in the road test's 1.02 g: estimate",
        ])
}
