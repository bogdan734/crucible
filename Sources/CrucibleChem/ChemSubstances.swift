import Foundation

/// The substances the engine, its fuels and its exhaust are made of. The gas fits are NASA's: McBride, Gordon and Reno, "Coefficients
/// for Calculating Thermodynamic and Transport Properties of Individual Species", NASA TM-4513 (1993), as Cantera's `nasa_gas.yaml`
/// carries them (read 12.11.2026); each row keeps the code of the data behind its fit.
public enum ChemSubstances {
    /// Finds a substance by its formula or any of its names, in any case.
    public static func named(_ name: String) -> ChemSubstance? {
        let key = name.lowercased()
        return all.first { $0.name.lowercased() == key || $0.aliases.contains { $0.lowercased() == key } }
    }

    private static func gas(
        _ name: String, _ aliases: [String], _ formula: [ChemElement: Double], ranges: [Double], _ coefficients: [[Double]], note: String,
        liquid: ChemLiquid? = nil
    ) -> ChemSubstance {
        ChemSubstance(
            name: name, aliases: aliases, formula: formula, gas: NASA7(ranges: ranges, coefficients: coefficients), liquid: liquid,
            source: "NASA TM-4513 (McBride, Gordon, Reno 1993), data \(note), from Cantera's nasa_gas.yaml")
    }

    /// A liquid: density near 20 °C, kg/m³, the heat of evaporation at 25 °C, kJ/mol, and the heat capacity at 25 °C, J/(mol·K).
    private static func liquid(
        _ density: Double, evaporation kilojoules: Double, heat: Double, molarMass: Double,
        source: String = "NIST Chemistry WebBook, as remembered: не проверено"
    ) -> ChemLiquid {
        ChemLiquid(density: density, evaporationHeat: kilojoules * 1000 / molarMass, heatCapacity: heat / molarMass, source: source)
    }

    private static let common: [Double] = [200, 1000, 6000]

    public static let all: [ChemSubstance] = [
        gas(
            "N2", ["nitrogen", "азот"], [.N: 2], ranges: common,
            [
                [3.53100528, -1.23660987e-04, -5.02999437e-07, 2.43530612e-09, -1.40881235e-12, -1046.97628, 2.96747468],
                [2.95257626, 1.39690057e-03, -4.92631691e-07, 7.86010367e-11, -4.60755321e-15, -923.948645, 5.87189252],
            ], note: "TPIS78"),
        gas(
            "O2", ["oxygen", "кислород"], [.O: 2], ranges: common,
            [
                [3.78245636, -2.99673415e-03, 9.847302e-06, -9.68129508e-09, 3.24372836e-12, -1063.94356, 3.65767573],
                [3.66096083, 6.56365523e-04, -1.41149485e-07, 2.05797658e-11, -1.29913248e-15, -1215.97725, 3.41536184],
            ], note: "TPIS89"),
        gas("Ar", ["argon", "аргон"], [.Ar: 1], ranges: [200, 6000], [[2.5, 0, 0, 0, 0, -745.375, 4.37967491]], note: "L 6/88"),
        gas("He", ["helium", "гелий"], [.He: 1], ranges: [200, 6000], [[2.5, 0, 0, 0, 0, -745.375, 0.928724724]], note: "L10/90"),
        gas(
            "HCl", ["hydrogen chloride", "хлороводород"], [.H: 1, .Cl: 1], ranges: [300, 1000, 5000],
            [
                [3.5248171, 2.9984862e-05, -8.6221891e-07, 2.0979721e-09, -9.8658191e-13, -1.2150509e+04, 2.40892359],
                [2.7665884, 1.4381883e-03, -4.6993e-07, 7.3499408e-11, -4.3731106e-15, -1.1917468e+04, 6.47150629],
            ], note: "J 9/64"),
        gas(
            "Cl", ["chlorine atom", "атомарный хлор"], [.Cl: 1], ranges: common,
            [
                [2.2606248, 1.54154399e-03, -6.80283622e-07, -1.59972975e-09, 1.15416636e-12, 1.38552986e+04, 6.57020799],
                [2.94658358, -3.85985408e-04, 1.36139388e-07, -2.17032923e-11, 1.28751025e-15, 1.36970327e+04, 3.11330136],
            ], note: "J 6/82"),
        gas(
            "Cl2", ["chlorine", "хлор"], [.Cl: 2], ranges: common,
            [
                [2.73638114, 7.835257e-03, -1.45104963e-05, 1.25730834e-08, -4.13247145e-12, -1058.80114, 9.44555879],
                [4.74727508, -4.8858171e-04, 2.68444871e-07, -2.43476083e-11, -1.03683148e-15, -1511.01862, -0.344551305],
            ], note: "TPIS89"),
        gas(
            "HO2", ["hydroperoxyl", "гидропероксил"], [.H: 1, .O: 2], ranges: common,
            [
                [4.30179801, -4.74912051e-03, 2.11582891e-05, -2.42763894e-08, 9.29225124e-12, 230.82804, 3.71666245],
                [4.17228728, 1.88117647e-03, -3.46277408e-07, 1.94657853e-11, 1.76254294e-16, -2.1697036, 2.95767746],
            ], note: "L 5/89, its heat of formation moved by −63.98 R from 12.55 to CEA thermo.inp's 12.02 kJ/mol (Hills 1984)"),
        gas(
            "CO2", ["carbon dioxide", "углекислый газ"], [.C: 1, .O: 2], ranges: common,
            [
                [2.35677352, 8.98459677e-03, -7.12356269e-06, 2.45919022e-09, -1.43699548e-13, -4.83719697e+04, 9.90105222],
                [4.63659493, 2.74131991e-03, -9.95828531e-07, 1.60373011e-10, -9.16103468e-15, -4.90249341e+04, -1.93534855],
            ], note: "L 7/88"),
        gas(
            "H2O", ["water vapour", "steam", "водяной пар", "water", "вода"], [.H: 2, .O: 1], ranges: common,
            [
                [4.19864056, -2.0364341e-03, 6.52040211e-06, -5.48797062e-09, 1.77197817e-12, -3.02937267e+04, -0.849032208],
                [2.67703787, 2.97318329e-03, -7.7376969e-07, 9.44336689e-11, -4.26900959e-15, -2.98858938e+04, 6.88255571],
            ], note: "L 8/89",
            liquid: ChemLiquid(
                density: 997.05, evaporationHeat: 43.99e3 / 0.018015, heatCapacity: 75.33 / 0.018015, viscosity: 0.890e-3, conductivity: 0.607,
                boiling: 373.12, freezing: 273.15, source: "IAPWS values at 25 °C as the NIST Chemistry WebBook gives them, as remembered: не проверено")),
        gas(
            "CO", ["carbon monoxide", "угарный газ"], [.C: 1, .O: 1], ranges: common,
            [
                [3.57953347, -6.1035368e-04, 1.01681433e-06, 9.07005884e-10, -9.04424499e-13, -1.4344086e+04, 3.50840928],
                [3.04848583, 1.35172818e-03, -4.85794075e-07, 7.88536486e-11, -4.69807489e-15, -1.42661171e+04, 6.0170979],
            ], note: "TPIS79"),
        gas(
            "H2", ["hydrogen", "водород"], [.H: 2], ranges: common,
            [
                [2.34433112, 7.98052075e-03, -1.9478151e-05, 2.01572094e-08, -7.37611761e-12, -917.935173, 0.683010238],
                [2.93286579, 8.26607967e-04, -1.46402335e-07, 1.54100359e-11, -6.88804432e-16, -813.065597, -1.02432887],
            ], note: "TPIS78"),
        gas(
            "OH", ["hydroxyl", "гидроксил"], [.O: 1, .H: 1], ranges: common,
            [
                [3.99201543, -2.40131752e-03, 4.61793841e-06, -3.88113333e-09, 1.3641147e-12, 3366.28056, -0.103925458],
                [2.83864607, 1.10725586e-03, -2.93914978e-07, 4.20524247e-11, -2.42169092e-15, 3695.15852, 5.84452662],
            ], note: "TPIS78, its heat of formation moved by −248.80 R from 39.35 to CEA thermo.inp's 37.278 kJ/mol (Ruscic 2002)"),
        gas(
            "H", ["atomic hydrogen", "атомарный водород"], [.H: 1], ranges: common,
            [
                [2.5, 0, 0, 0, 0, 2.54736599e+04, -0.446682853],
                [2.50000286, -5.65334214e-09, 3.63251723e-12, -9.1994972e-16, 7.95260746e-20, 2.54736589e+04, -0.446698494],
            ], note: "L 5/93"),
        gas(
            "O", ["atomic oxygen", "атомарный кислород"], [.O: 1], ranges: common,
            [
                [3.1682671, -3.27931884e-03, 6.64306396e-06, -6.12806624e-09, 2.11265971e-12, 2.91222592e+04, 2.05193346],
                [2.54363697, -2.73162486e-05, -4.1902952e-09, 4.95481845e-12, -4.79553694e-16, 2.9226012e+04, 4.92229457],
            ], note: "L 1/90"),
        gas(
            "NO", ["nitric oxide", "оксид азота"], [.N: 1, .O: 1], ranges: common,
            [
                [4.21859896, -4.63988124e-03, 1.10443049e-05, -9.34055507e-09, 2.80554874e-12, 9845.09964, 2.28061001],
                [3.26071234, 1.19101135e-03, -4.29122646e-07, 6.94481463e-11, -4.03295681e-15, 9921.43132, 6.36900518],
            ], note: "TPIS89"),
        gas(
            "N", ["atomic nitrogen", "атомарный азот"], [.N: 1], ranges: common,
            [
                [2.5, 0, 0, 0, 0, 5.61046378e+04, 4.19390932],
                [2.41594293, 1.748906e-04, -1.19023667e-07, 3.02262387e-11, -2.0360979e-15, 5.61337748e+04, 4.64960986],
            ], note: "L 6/88"),
        gas(
            "CH4", ["methane", "метан"], [.C: 1, .H: 4], ranges: common,
            [
                [5.14987613, -0.0136709788, 4.91800599e-05, -4.84743026e-08, 1.66693956e-11, -1.02466476e+04, -4.64130376],
                [1.63552643, 0.0100842795, -3.36916254e-06, 5.34958667e-10, -3.15518833e-14, -1.00056455e+04, 9.99313326],
            ], note: "L 8/88"),
        gas(
            "C2H6", ["ethane", "этан"], [.C: 2, .H: 6], ranges: common,
            [
                [4.29142492, -5.5015427e-03, 5.99438288e-05, -7.08466285e-08, 2.68685771e-11, -1.15222055e+04, 2.66682316],
                [4.04666674, 0.0153538766, -5.47039321e-06, 8.77826228e-10, -5.23167305e-14, -1.24473512e+04, -0.968683607],
            ], note: "L 8/88"),
        gas(
            "C3H8", ["propane", "пропан"], [.C: 3, .H: 8], ranges: common,
            [
                [4.2110262, 1.71599803e-03, 7.06183472e-05, -9.19594116e-08, 3.64421372e-11, -1.43812106e+04, 5.60930491],
                [6.66789363, 0.0206120214, -7.36553027e-06, 1.18440761e-09, -7.0695321e-14, -1.62748521e+04, -13.1859503],
            ], note: "L 6/90"),
        gas(
            "C4H10", ["n-butane", "butane", "бутан"], [.C: 4, .H: 10], ranges: common,
            [
                [6.14746806, 1.55947389e-04, 9.67913517e-05, -1.2548391e-07, 4.97816555e-11, -1.75994402e+04, -1.09409879],
                [9.44535834, 0.0257858073, -9.23619122e-06, 1.48632755e-09, -8.87897158e-14, -2.01382165e+04, -26.3470076],
            ], note: "L 6/90"),
        gas(
            "C2H4", ["ethylene", "этилен"], [.C: 2, .H: 4], ranges: common,
            [
                [3.95920148, -7.57052247e-03, 5.70990292e-05, -6.91588753e-08, 2.69884373e-11, 5089.77593, 4.09733096],
                [3.99182761, 0.010483391, -3.71721385e-06, 5.94628514e-10, -3.53630526e-14, 4268.65819, -0.269052151],
            ], note: "L 1/91"),
        gas(
            "CH3OH", ["methanol", "метанол"], [.C: 1, .H: 4, .O: 1], ranges: common,
            [
                [5.71539582, -0.0152309129, 6.52441155e-05, -7.10806889e-08, 2.61352698e-11, -2.56427656e+04, -1.50409823],
                [3.60134486, 0.0102430954, -3.59985517e-06, 5.72505986e-10, -3.3911764e-14, -2.5997191e+04, 4.70512253],
            ], note: "L 8/88", liquid: liquid(791.8, evaporation: 37.43, heat: 81.1, molarMass: 0.032042)),
        gas(
            "C2H5OH", ["ethanol", "этанол", "спирт"], [.C: 2, .H: 6, .O: 1], ranges: common,
            [
                [4.85868178, -3.7400674e-03, 6.95550267e-05, -8.86541147e-08, 3.5168443e-11, -2.99961309e+04, 4.80192294],
                [6.5628977, 0.0152034264, -5.38922247e-06, 8.62150224e-10, -5.12824683e-14, -3.15257984e+04, -9.47557644],
            ], note: "L 8/88", liquid: liquid(789.3, evaporation: 42.32, heat: 112.4, molarMass: 0.046069)),
        gas(
            "C7H8", ["toluene", "толуол"], [.C: 7, .H: 8], ranges: common,
            [
                [1.611914, 0.0211188902, 8.53221453e-05, -1.32566876e-07, 5.59406109e-11, 4096.51976, 20.2973614],
                [12.939475, 0.0266921558, -9.68420108e-06, 1.5739214e-09, -9.46670482e-14, -677.035769, -46.7255302],
            ], note: "L 1/93", liquid: liquid(866.9, evaporation: 38.01, heat: 157.3, molarMass: 0.092141)),
        gas(
            "C7H16", ["n-heptane", "heptane", "гептан"], [.C: 7, .H: 16], ranges: common,
            [
                [11.1532484, -9.49415433e-03, 1.95571181e-04, -2.4975252e-07, 9.84873213e-11, -2.67711735e+04, -15.909611],
                [18.5354704, 0.0391420468, -1.38030268e-05, 2.22403874e-09, -1.3345258e-13, -3.19500783e+04, -70.190284],
            ], note: "X10/85", liquid: liquid(683.8, evaporation: 36.57, heat: 224.7, molarMass: 0.100205)),
        gas(
            "C8H18", ["isooctane", "изооктан", "2,2,4-trimethylpentane"], [.C: 8, .H: 18], ranges: common,
            [
                [0.815737338, 0.0732643959, 1.78300688e-05, -6.9358962e-08, 3.21629382e-11, -3.04772862e+04, 24.1509994],
                [15.9899273, 0.055318479, -1.95267072e-05, 3.11779172e-09, -1.85312577e-13, -3.58757973e+04, -60.1161414],
            ], note: "X 4/85", liquid: liquid(691.9, evaporation: 35.14, heat: 239.1, molarMass: 0.114232)),
        gas(
            "C12H23", ["Jet-A", "kerosene", "керосин"], [.C: 12, .H: 23], ranges: [273.15, 1000, 5000],
            [
                [2.0869217, 0.13314965, -8.1157452e-05, 2.9409286e-08, -6.5195213e-12, -3.5912814e+04, 27.3552972],
                [24.880201, 0.078250048, -3.1550973e-05, 5.78789e-09, -3.9827968e-13, -4.3110684e+04, -93.6552468],
            ], note: "L 6/88",
            liquid: liquid(
                820, evaporation: 53.746, heat: 336.3, molarMass: 0.167316,
                source: "density between Jet-A's 775–840 and EN 590's 820–845 kg/m³; heat of evaporation from the heats of formation of NASA CEA's "
                    + "Jet-A(L) and Jet-A(g); heat capacity 2.01 kJ/(kg K) of kerosene; as remembered: не проверено")),
        gas(
            "NH3", ["ammonia", "аммиак"], [.N: 1, .H: 3], ranges: common,
            [
                [4.30177808, -4.7712733e-03, 2.19341619e-05, -2.29856489e-08, 8.28992268e-12, -6748.06394, -0.690644393],
                [2.71709692, 5.56856338e-03, -1.76886396e-06, 2.6741726e-10, -1.52731419e-14, -6584.51989, 6.09289837],
            ], note: "TPIS89"),
        gas(
            "N2O", ["nitrous oxide", "закись азота"], [.N: 2, .O: 1], ranges: common,
            [
                [2.2571686, 0.0113046338, -1.3671035e-05, 9.68162098e-09, -2.93055583e-12, 8741.77146, 10.7579154],
                [4.82318873, 2.62685279e-03, -9.58426058e-07, 1.59991296e-10, -9.77416939e-15, 8073.35662, -2.202366],
            ], note: "L 7/88"),
        gas(
            "NO2", ["nitrogen dioxide", "диоксид азота"], [.N: 1, .O: 2], ranges: common,
            [
                [3.94403907, -1.58547444e-03, 1.66578984e-05, -2.04754478e-08, 7.83503265e-12, 2896.59865, 6.31196225],
                [4.88474429, 2.17241639e-03, -8.2807902e-07, 1.57477293e-10, -1.05110549e-14, 2316.48462, -0.117357075],
            ], note: "L 7/88"),
        gas(
            "H2O2", ["hydrogen peroxide", "перекись водорода"], [.H: 2, .O: 2], ranges: common,
            [
                [4.27611269, -5.42822417e-04, 1.67335701e-05, -2.15770813e-08, 8.62454363e-12, -1.77542989e+04, 3.43505074],
                [4.57333537, 4.0498407e-03, -1.29479479e-06, 1.9728171e-10, -1.13402846e-14, -1.80548121e+04, 0.704278488],
            ], note: "L 2/93"),
        gas(
            "N2H4", ["hydrazine", "гидразин"], [.N: 2, .H: 4], ranges: common,
            [
                [3.83472149, -6.49129555e-04, 3.76848463e-05, -5.00709182e-08, 2.03362064e-11, 1.00893925e+04, 5.7527203],
                [4.93957357, 8.75017187e-03, -2.99399058e-06, 4.67278418e-10, -2.73068599e-14, 9282.65548, -2.69439772],
            ], note: "L 5/90"),
        gas(
            "N2O4", ["nitrogen tetroxide", "тетроксид азота"], [.N: 2, .O: 4], ranges: common,
            [
                [3.02002308, 0.0295904321, -3.01342458e-05, 1.42360407e-08, -2.44100049e-12, -640.040162, 11.8059606],
                [11.5752899, 4.01616086e-03, -1.57178323e-06, 2.68274309e-10, -1.66922019e-14, -2921.91226, -31.9488439],
            ], note: "TPIS89"),
        ChemSubstance(
            name: "C2H6O2", aliases: ["ethylene glycol", "monoethylene glycol", "этиленгликоль"], formula: [.C: 2, .H: 6, .O: 2], gas: nil,
            liquid: ChemLiquid(
                density: 1113.2, evaporationHeat: 65.6e3 / 0.062068, heatCapacity: 149.5 / 0.062068, viscosity: 16.1e-3, conductivity: 0.258,
                boiling: 470.5, freezing: 260.2, source: "NIST Chemistry WebBook and coolant makers' tables at 25 °C, as remembered: не проверено"),
            source: "a coolant: no gas data, so it cannot be burnt here"),
        ChemSubstance(
            name: "C3H8O2", aliases: ["propylene glycol", "monopropylene glycol", "пропиленгликоль"], formula: [.C: 3, .H: 8, .O: 2], gas: nil,
            liquid: ChemLiquid(
                density: 1036.1, evaporationHeat: 67.0e3 / 0.076095, heatCapacity: 190.8 / 0.076095, viscosity: 42.0e-3, conductivity: 0.200,
                boiling: 461.4, freezing: 214, source: "NIST Chemistry WebBook and coolant makers' tables at 25 °C, as remembered: не проверено"),
            source: "a coolant: no gas data, so it cannot be burnt here"),
    ]
}
