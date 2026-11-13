import Foundation

/// Commercial solid motors, classes B to J, from ThrustCurve.org's RASP files (fetched 2026-11-13). Of a motor's files the certifying
/// body's is taken, else the maker's, else a user's, and among those the one whose propellant is nearest the certified;
/// `Validation/refs/motors.json` names each file and the motors left out.
public enum RocketMotorCatalog {
    /// Every motor of the catalog, read from its file.
    public static let motors: [RocketCatalogMotor] = files.map { file in
        do {
            return try RocketCatalogMotor(manufacturer: file.manufacturer, designation: file.designation, commonName: file.commonName, rasp: file.rasp)
        } catch {
            preconditionFailure("the catalog's file of \(file.designation) does not read: \(error)")
        }
    }

    /// The motor called `name`, by its designation or its common name in any case, with or without the delay after a dash.
    public static func named(_ name: String) -> RocketCatalogMotor? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        func matching(_ key: String) -> RocketCatalogMotor? {
            motors.first { $0.designation.lowercased() == key || $0.commonName.lowercased() == key }
        }
        if let motor = matching(key) { return motor }
        guard let dash = key.lastIndex(of: "-") else { return nil }
        return matching(String(key[..<dash]))
    }

    /// The maker, ThrustCurve.org's designation and common name, and the file as published.
    private static let files: [(manufacturer: String, designation: String, commonName: String, rasp: String)] = [
        (
            "Estes", "B6", "B6",
            #"""
            ; Estes B6-0 from NAR data by Mark Koelsch
            B6-0 18 70 0 0.0056 0.0156 E
               0.036 1.364
               0.064 2.727
               0.082 4.215
               0.111 6.694
               0.135 9.05
               0.146 9.545
               0.172 11.901
               0.181 12.149
               0.191 11.901
               0.211 9.174
               0.239 7.314
               0.264 6.074
               0.275 5.95
               0.333 5.207
               0.394 4.835
               0.445 4.835
               0.556 4.339
               0.667 4.587
               0.723 4.339
               0.78 4.339
               0.793 4.091
               0.812 2.603
               0.833 1.24
               0.857 0.0
            """#
        ),
        (
            "Estes", "C6", "C6",
            #"""
            ; Estes C6 RASP.ENG file made from NAR published data
            ; File produced October 3, 2000
            ; The total impulse, peak thrust, average thrust and burn time are
            ; the same as the averaged static test data on the NAR web site in
            ; the certification file. The curve drawn with these data points is as
            ; close to the certification curve as can be with such a limited
            ; number of points (32) allowed with wRASP up to v1.6.
            C6 18 70 0-3-5-7 .0108 .0231 E
            0.031 0.946
            0.092 4.826
            0.139 9.936
            0.192 14.090
            0.209 11.446
            0.231 7.381
            0.248 6.151
            0.292 5.489
            0.370 4.921
            0.475 4.448
            0.671 4.258
            0.702 4.542
            0.723 4.164
            0.850 4.448
            1.063 4.353
            1.211 4.353
            1.242 4.069
            1.303 4.258
            1.468 4.353
            1.656 4.448
            1.821 4.448
            1.834 2.933
            1.847 1.325
            1.860 0.000
            """#
        ),
        (
            "Estes", "D12", "D12",
            #"""
            ;
            ;Estes D12 RASP.ENG file made from NAR published data
            ;File produced October 3, 2000
            ;The total impulse, peak thrust, average thrust and burn time are
            ;the same as the averaged static test data on the NAR web site in
            ;the certification file. The curve drawn with these data points is as
            ;close to the certification curve as can be with such a limited
            ;number of points (32) allowed with wRASP up to v1.6.
            D12 24 70 0-3-5-7 0.0211 0.0426 Estes
            0.049 2.569
            0.116 9.369
            0.184 17.275
            0.237 24.258
            0.282 29.73
            0.297 27.01
            0.311 22.589
            0.322 17.99
            0.348 14.126
            0.386 12.099
            0.442 10.808
            0.546 9.876
            0.718 9.306
            0.879 9.105
            1.066 8.901
            1.257 8.698
            1.436 8.31
            1.59 8.294
            1.612 4.613
            1.65 0
            """#
        ),
        (
            "Estes", "E12", "E12",
            #"""
            ; Based on NAR Published Data, 7/31/12, C. J. Kobel
            E12 24 95 0-4-6-8 0.0359 0.0599 Estes
               0.052 5.045
               0.096 9.910
               0.196 24.144
               0.251 31.351
               0.287 32.973
               0.300 29.910
               0.344 17.117
               0.370 14.414
               0.400 12.973
               0.500 11.712
               0.600 11.171
               0.700 10.631
               0.800 10.09
               0.900 9.73
               1.000 9.55
               1.101 9.91
               1.200 9.55
               1.300 9.73
               1.400 9.73
               1.500 9.73
               1.600 9.73
               1.700 9.55
               1.800 9.73
               1.900 9.73
               2.000 9.55
               2.100 9.55
               2.200 9.73
               2.300 9.19
               2.375 9.37
               2.400 5.95
               2.440 0.0
            """#
        ),
        (
            "Estes", "F15", "F15",
            #"""
            ; Estes F15 RASP.ENG file made from NAR published data
            ; File produced, 2013
            ; The total impulse, peak thrust, average thrust and burn time are
            ; the same as the averaged static test data on the NAR web site in
            ; the certification file. The curve drawn with these data points is as
            ; close to the certification curve as can be with such a limited
            ; number of points (32) allowed with wRASP up to v1.6.
            F15 29 114 0-4-6-8 .0600 .10300 E
            0.148 7.638
            0.228 12.253
            0.294 16.391
            0.353 20.210
            0.382 22.756
            0.419 25.260
            0.477 23.074
            0.520 20.845
            0.593 19.093
            0.688 17.500
            0.855 16.225
            1.037 15.427
            1.205 14.948
            1.423 14.627
            1.452 15.741
            1.503 14.785
            1.736 14.623
            1.955 14.303
            2.210 14.141
            2.494 13.819
            2.763 13.338
            3.120 13.334
            3.382 13.013
            3.404 9.352
            3.418 4.895
            3.450 0.000
            """#
        ),
        (
            "AeroTech", "G80T", "G80",
            #"""
            ; 136 N-sec G80, Certified Nov. 2007. As published by NAR S&T.
            ;
            ; @File: NewATG80.txt, @Pts-I: 905, @Pts-O: 31, @Sm: 0, @CO: 5%
            ; @TI: 133.2377, @TIa: 133.1309, @TIe: 0.0%, @ThMax: 102.2, @ThAvg: 77.9911, @Tb: 1.707
            ; Exported using ThrustCurveTool, www.ThrustGear.com
            G78 29 128 7,10,13 0.0625 0.1282 RCS/Aerotech
            0.0060 1.158086
            0.0080 7.48984
            0.01 33.7575
            0.012 64.5955
            0.014 62.9316
            0.016 58.8272
            0.018 74.9118
            0.02 85.0062
            0.022 91.1072
            0.026 93.9913
            0.028 98.4284
            0.032 97.652
            0.038 102.2
            0.074 97.3192
            0.124 95.4334
            0.376 99.3159
            0.68 99.4268
            0.994 91.6619
            1.2459 83.0095
            1.2819 77.3522
            1.3159 61.9332
            1.3599 44.6285
            1.4239 29.0986
            1.5039 21.2227
            1.5979 19.33693
            1.6559 16.34188
            1.6759 13.90147
            1.6779 11.79384
            1.7139 5.0938
            1.7339 1.388816
            1.8079 0.0
            """#
        ),
        (
            "AeroTech", "H128W", "H128",
            #"""
            ; AeroTech H128W
            ; converted from TMT test stand data 1997 (www.tripoli.org)
            ; provided by ThrustCurve.org (www.thrustcurve.org)
            H128W 29 194 14 0.09408 0.2016 AT
               0.024 102.423
               0.074 175.203
               0.125 181.379
               0.176 179.281
               0.226 181.423
               0.277 186.074
               0.328 190.483
               0.378 189.509
               0.429 186.162
               0.480 184.114
               0.530 180.300
               0.581 174.144
               0.632 172.019
               0.683 169.360
               0.734 166.017
               0.784 161.882
               0.835 157.331
               0.886 153.073
               0.936 151.985
               0.988 139.902
               1.039 87.865
               1.089 40.857
               1.140 14.328
               1.191 4.330
               1.242 1.550
               1.293 0.000
            """#
        ),
        (
            "AeroTech", "I284W", "I284",
            #"""
            ; AeroTech I284W
            ; converted from TMT test stand data 1997 (www.tripoli.org)
            ; provided by ThrustCurve.org (www.thrustcurve.org)
            I284W 38 298 10 0.3136 0.55552 AT
               0.033 370.682
               0.103 483.606
               0.174 483.282
               0.245 486.856
               0.316 490.842
               0.386 499.428
               0.457 508.800
               0.528 506.326
               0.599 485.287
               0.670 481.043
               0.741 455.776
               0.811 426.920
               0.882 393.422
               0.953 367.404
               1.024 347.490
               1.095 325.191
               1.166 304.064
               1.236 284.158
               1.307 271.165
               1.378 228.579
               1.449 130.521
               1.520 57.212
               1.591 29.552
               1.661 16.413
               1.732 10.365
               1.803 0.000
            """#
        ),
        (
            "Cesaroni", "247H143-13A", "H143",
            #"""
            ;
            ;
            H143SS  38.0 186.00 4-6-8-10-13 0.16540 0.34700 CTI
               0.06     114.68
               0.19     134.25
               0.40     149.61
               0.60     158.10
               0.80     163.77
               1.00     167.00
               1.21     160.93
               1.40     148.80
               1.60     128.59
               1.63     117.26
               1.65     106.35
               1.70      35.63
               1.73       0.00
            """#
        ),
        (
            "Cesaroni", "636I216-14A", "I216",
            #"""
            I216-CL(I) 38 367 5-7-9-11-14 0.3125 0.601 CTI
            0.017 35
            0.03 300
            0.035 345
            0.05 325
            0.07 275
            0.14 292
            0.26 296
            0.8 280
            1.1 280.4
            1.62 255
            1.8 226
            2.105 210
            2.2 195
            2.45 80
            2.75 36
            3.1 0
            """#
        ),
        (
            "Cesaroni", "648J285-15A", "J285",
            #"""
            ;
            ;
            J285  38.0 367.00 6-8-10-12-15 0.31250 0.59500 CTI
               0.06     351.01
               0.15     346.01
               0.25     357.64
               0.50     363.90
               0.75     369.26
               1.03     343.33
               1.27     337.07
               1.51     317.40
               1.75     282.53
               1.93     127.86
               2.02      84.94
               2.25      11.02
               2.26       0.00
            """#
        ),
    ]
}
