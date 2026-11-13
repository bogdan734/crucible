/// One of Joback and Reid's groups, named as their table names it: the pieces a molecule of carbon, hydrogen, oxygen, nitrogen and
/// chlorine is cut into to estimate what it is like (Chem. Eng. Commun. 57 (1987) 233; the numbers as Wikipedia's article "Joback
/// method" tabulates them, read 13.11.2026 and kept in `Validation/refs/joback_groups.json`). The table's groups of fluorine, bromine,
/// iodine and sulphur are left out with their elements.
public enum ChemGroup: String, CaseIterable, Sendable {
    case chainCH3 = "-CH3 (chain)"
    case chainCH2 = "-CH2- (chain)"
    case chainCH = ">CH- (chain)"
    case chainC = ">C (chain)"
    case chainDoubleCH2 = "=CH2 (chain)"
    case chainDoubleCH = "=CH- (chain)"
    case chainDoubleC = "=C (chain)"
    case allene = "=C="
    case tripleCH = "≡CH"
    case tripleC = "≡C-"
    case ringCH2 = "-CH2- (ring)"
    case ringCH = ">CH- (ring)"
    case ringC = ">C (ring)"
    case ringDoubleCH = "=CH- (ring)"
    case ringDoubleC = "=C (ring)"
    case chlorine = "-Cl"
    case alcohol = "-OH (alcohol)"
    case phenol = "-OH (phenol)"
    case ether = "-O- (non-ring)"
    case ringEther = "-O- (ring)"
    case ketone = ">C=O (non-ring)"
    case ringKetone = ">C=O (ring)"
    case aldehyde = "O=CH- (aldehyde)"
    case acid = "-COOH (acid)"
    case ester = "-COO- (ester)"
    case otherOxygen = "=O (other than above)"
    case primaryAmine = "-NH2"
    case secondaryAmine = ">NH (non-ring)"
    case ringSecondaryAmine = ">NH (ring)"
    case tertiaryAmine = ">N- (non-ring)"
    case imine = "-N= (non-ring)"
    case ringImine = "-N= (ring)"
    case imino = "=NH"
    case nitrile = "-CN"
    case nitro = "-NO2"

    /// The table's columns, in its order: the increments of the critical temperature and pressure as the formulas take them, the
    /// critical volume, cm³/mol, the boiling and melting points, K, the heat and the Gibbs energy of formation, kJ/mol, the four
    /// coefficients of the gas's heat capacity, J/(mol·K) and its powers of K, the heats of fusion and of evaporation, kJ/mol, and the
    /// two coefficients of the liquid's viscosity, K and none.
    public enum Column: Int, CaseIterable, Sendable {
        case criticalTemperature, criticalPressure, criticalVolume, boiling, melting, formationEnthalpy, formationGibbs
        case heatA, heatB, heatC, heatD, fusionHeat, evaporationHeat, viscosityA, viscosityB
    }

    /// The group's number in a column; nil where the table has none.
    public func value(_ column: Column) -> Double? { row[column.rawValue] }

    private var row: [Double?] {
        switch self {
        case .chainCH3: [0.0141, -0.0012, 65, 23.58, -5.1, -76.45, -43.96, 19.5, -0.00808, 0.000153, -9.67e-08, 0.908, 2.373, 548.29, -1.719]
        case .chainCH2: [0.0189, 0, 56, 22.88, 11.27, -20.64, 8.42, -0.909, 0.095, -5.44e-05, 1.19e-08, 2.59, 2.226, 94.16, -0.199]
        case .chainCH: [0.0164, 0.002, 41, 21.74, 12.64, 29.89, 58.36, -23, 0.204, -0.000265, 1.2e-07, 0.749, 1.691, -322.15, 1.187]
        case .chainC: [0.0067, 0.0043, 27, 18.25, 46.43, 82.23, 116.02, -66.2, 0.427, -0.000641, 3.01e-07, -1.46, 0.636, -573.56, 2.307]
        case .chainDoubleCH2: [0.0113, -0.0028, 56, 18.18, -4.32, -9.63, 3.77, 23.6, -0.0381, 0.000172, -1.03e-07, -0.473, 1.724, 495.01, -1.539]
        case .chainDoubleCH: [0.0129, -0.0006, 46, 24.96, 8.73, 37.97, 48.53, -8, 0.105, -9.63e-05, 3.56e-08, 2.691, 2.205, 82.28, -0.242]
        case .chainDoubleC: [0.0117, 0.0011, 38, 24.14, 11.14, 83.99, 92.36, -28.1, 0.208, -0.000306, 1.46e-07, 3.063, 2.138, nil, nil]
        case .allene: [0.0026, 0.0028, 36, 26.15, 17.78, 142.14, 136.7, 27.4, -0.0557, 0.000101, -5.02e-08, 4.72, 2.661, nil, nil]
        case .tripleCH: [0.0027, -0.0008, 46, 9.2, -11.18, 79.3, 77.71, 24.5, -0.0271, 0.000111, -6.78e-08, 2.322, 1.155, nil, nil]
        case .tripleC: [0.002, 0.0016, 37, 27.38, 64.32, 115.51, 109.82, 7.87, 0.0201, -8.33e-06, 1.39e-09, 4.151, 3.302, nil, nil]
        case .ringCH2: [0.01, 0.0025, 48, 27.15, 7.75, -26.8, -3.68, -6.03, 0.0854, -8e-06, -1.8e-08, 0.49, 2.398, 307.53, -0.798]
        case .ringCH: [0.0122, 0.0004, 38, 21.78, 19.88, 8.67, 40.99, -20.5, 0.162, -0.00016, 6.24e-08, 3.243, 1.942, -394.29, 1.251]
        case .ringC: [0.0042, 0.0061, 27, 21.32, 60.15, 79.72, 87.88, -90.9, 0.557, -0.0009, 4.69e-07, -1.373, 0.644, nil, nil]
        case .ringDoubleCH: [0.0082, 0.0011, 41, 26.73, 8.13, 2.09, 11.3, -2.14, 0.0574, -1.64e-06, -1.59e-08, 1.101, 2.544, 259.65, -0.702]
        case .ringDoubleC: [0.0143, 0.0008, 32, 31.01, 37.02, 46.43, 54.05, -8.25, 0.101, -0.000142, 6.78e-08, 2.394, 3.059, -245.74, 0.912]
        case .chlorine: [0.0105, -0.0049, 58, 38.13, 13.55, -71.55, -64.31, 33.3, -0.0963, 0.000187, -9.96e-08, 2.515, 4.532, 625.45, -1.814]
        case .alcohol: [0.0741, 0.0112, 28, 92.88, 44.45, -208.04, -189.2, 25.7, -0.0691, 0.000177, -9.88e-08, 2.406, 16.826, 2173.72, -5.057]
        case .phenol: [0.024, 0.0184, -25, 76.34, 82.83, -221.65, -197.37, -2.81, 0.111, -0.000116, 4.94e-08, 4.49, 12.499, 3018.17, -7.314]
        case .ether: [0.0168, 0.0015, 18, 22.42, 22.23, -132.22, -105, 25.5, -0.0632, 0.000111, -5.48e-08, 1.188, 2.41, 122.09, -0.386]
        case .ringEther: [0.0098, 0.0048, 13, 31.22, 23.05, -138.16, -98.22, 12.2, -0.0126, 6.03e-05, -3.86e-08, 5.879, 4.682, 440.24, -0.953]
        case .ketone: [0.038, 0.0031, 62, 76.75, 61.2, -133.22, -120.5, 6.45, 0.067, -3.57e-05, 2.86e-09, 4.189, 8.972, 340.35, -0.35]
        case .ringKetone: [0.0284, 0.0028, 55, 94.97, 75.97, -164.5, -126.27, 30.4, -0.0829, 0.000236, -1.31e-07, 0, 6.645, nil, nil]
        case .aldehyde: [0.0379, 0.003, 82, 72.24, 36.9, -162.03, -143.48, 30.9, -0.0336, 0.00016, -9.88e-08, 3.197, 9.093, 740.92, -1.713]
        case .acid: [0.0791, 0.0077, 89, 169.09, 155.5, -426.72, -387.87, 24.1, 0.0427, 8.04e-05, -6.87e-08, 11.051, 19.537, 1317.23, -2.578]
        case .ester: [0.0481, 0.0005, 82, 81.1, 53.6, -337.92, -301.95, 24.5, 0.0402, 4.02e-05, -4.52e-08, 6.959, 9.633, 483.88, -0.966]
        case .otherOxygen: [0.0143, 0.0101, 36, -10.5, 2.08, -247.61, -250.83, 6.82, 0.0196, 1.27e-05, -1.78e-08, 3.624, 5.909, 675.24, -1.34]
        case .primaryAmine: [0.0243, 0.0109, 38, 73.23, 66.89, -22.02, 14.07, 26.9, -0.0412, 0.000164, -9.76e-08, 3.515, 10.788, nil, nil]
        case .secondaryAmine: [0.0295, 0.0077, 35, 50.17, 52.66, 53.47, 89.39, -1.21, 0.0762, -4.86e-05, 1.05e-08, 5.099, 6.436, nil, nil]
        case .ringSecondaryAmine: [0.013, 0.0114, 29, 52.82, 101.51, 31.65, 75.61, 11.8, -0.023, 0.000107, -6.28e-08, 7.49, 6.93, nil, nil]
        case .tertiaryAmine: [0.0169, 0.0074, 9, 11.74, 48.84, 123.34, 163.16, -31.1, 0.227, -0.00032, 1.46e-07, 4.703, 1.896, nil, nil]
        case .imine: [0.0255, -0.0099, nil, 74.6, nil, 23.61, nil, nil, nil, nil, nil, nil, 3.335, nil, nil]
        case .ringImine: [0.0085, 0.0076, 34, 57.55, 68.4, 55.52, 79.93, 8.83, -0.00384, 4.35e-05, -2.6e-08, 3.649, 6.528, nil, nil]
        case .imino: [nil, nil, nil, 83.08, 68.91, 93.7, 119.66, 5.69, -0.00412, 0.000128, -8.88e-08, nil, 12.169, nil, nil]
        case .nitrile: [0.0496, -0.0101, 91, 125.66, 59.89, 88.43, 89.22, 36.5, -0.0733, 0.000184, -1.03e-07, 2.414, 12.851, nil, nil]
        case .nitro: [0.0437, 0.0064, 91, 152.54, 127.24, -66.57, -16.83, 25.9, -0.00374, 0.000129, -8.88e-08, 9.679, 16.738, nil, nil]
        }
    }
}
