import Foundation

/// The Earth's main magnetic field as a model of the World Magnetic Model's kind gives it (NOAA NCEI and BGS, "The US/UK World Magnetic
/// Model for 2025–2030", its equations): the potential's Gauss coefficients to its degree at an epoch, each changing by a constant
/// amount a year, summed with Schmidt's semi-normalised Legendre functions in geocentric spherical coordinates at the reference radius
/// 6 371 200 m, and turned into the geodetic frame. The crust's and the magnetosphere's fields are not in it.
public struct WorldMagnetism: Sendable {
    public enum Problem: Error, Equatable, Sendable {
        /// The coefficient file's line that cannot be read, counted from 1; 0 when it ends before its head or before all its terms.
        case line(Int)
        /// A year more than five past the epoch, or before it.
        case year(Double)
        /// m above the ellipsoid outside the model's 1 km below to 850 km above.
        case height(Double)
    }

    /// The field at a point, nT: north, east and down along the ellipsoid's normal.
    public struct Field: Equatable, Sendable {
        public var north: Double
        public var east: Double
        public var down: Double

        public var horizontal: Double { (north * north + east * east).squareRoot() }
        public var total: Double { (north * north + east * east + down * down).squareRoot() }
        /// rad below the horizontal, positive where the field points down.
        public var inclination: Double { atan2(down, horizontal) }
        /// rad east of true north.
        public var declination: Double { atan2(east, north) }
    }

    /// The decimal year the coefficients are of.
    public let epoch: Double
    public let degree: Int
    /// nT and nT a year, at n(n + 1)/2 + m.
    let g: [Double], h: [Double], gRate: [Double], hRate: [Double]

    private static func index(_ n: Int, _ m: Int) -> Int { n * (n + 1) / 2 + m }

    /// The model of a coefficient file in NOAA's `.COF` form.
    public init(cof: String) throws(Problem) {
        var epoch: Double?
        var terms: [(n: Int, m: Int, values: [Double])] = []
        var ended = false
        for (index, line) in cof.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.isEmpty { continue }
            if epoch == nil {
                guard let year = Double(fields[0]), year.isFinite else { throw .line(index + 1) }
                epoch = year
                continue
            }
            if fields[0].hasPrefix("9999") {
                ended = true
                break
            }
            guard fields.count == 6, let n = Int(fields[0]), let m = Int(fields[1]), (1...30).contains(n), (0...n).contains(m) else { throw .line(index + 1) }
            let values = fields[2...].compactMap { Double($0) }.filter(\.isFinite)
            guard values.count == 4, !terms.contains(where: { $0.n == n && $0.m == m }) else { throw .line(index + 1) }
            terms.append((n, m, values))
        }
        let degree = terms.map(\.n).max() ?? 0
        guard let epoch, ended, degree > 0, terms.count == degree * (degree + 3) / 2 else { throw .line(0) }
        var g = [Double](repeating: 0, count: Self.index(degree + 1, 0))
        var (h, gRate, hRate) = (g, g, g)
        for term in terms {
            let at = Self.index(term.n, term.m)
            (g[at], h[at], gRate[at], hRate[at]) = (term.values[0], term.values[1], term.values[2], term.values[3])
        }
        self.epoch = epoch
        self.degree = degree
        (self.g, self.h, self.gRate, self.hRate) = (g, h, gRate, hRate)
    }

    /// The field at geodetic `latitude` and `longitude`, rad, `height` m above the WGS 84 ellipsoid, in the decimal `year`.
    public func field(latitude: Double, longitude: Double, height: Double, year: Double) throws(Problem) -> Field {
        guard year >= epoch, year <= epoch + 5 else { throw .year(year) }
        guard height >= -1000, height <= 850_000 else { throw .height(height) }
        let point = WorldEllipsoid.position(latitude: latitude, longitude: longitude, height: height)
        let across = (point.x * point.x + point.y * point.y).squareRoot()
        let radius = (across * across + point.z * point.z).squareRoot()
        // Geocentric latitude. At a pole cos φ' is not quite 0 in floating point, and the east component, whose every term carries it,
        // comes out as its limit along the meridian asked for.
        let centric = atan2(point.z, across)
        let (sine, cosine) = (sin(centric), cos(centric))
        // Schmidt semi-normalised P_n^m(sin φ') and their derivatives by φ'.
        let count = Self.index(degree + 1, 0)
        var p = [Double](repeating: 0, count: count), dp = p
        p[0] = 1
        for n in 1...degree {
            let scale = n == 1 ? 1 : ((2 * Double(n) - 1) / (2 * Double(n))).squareRoot()
            let (diagonal, before) = (Self.index(n, n), Self.index(n - 1, n - 1))
            p[diagonal] = scale * cosine * p[before]
            dp[diagonal] = scale * (cosine * dp[before] - sine * p[before])
            for m in 0..<n {
                let (here, one) = (Self.index(n, m), Self.index(n - 1, m))
                let back = Double((n - 1 + m) * (n - 1 - m)).squareRoot(), over = Double((n + m) * (n - m)).squareRoot()
                let (two, twoDerivative) = n - 2 >= m ? (p[Self.index(n - 2, m)], dp[Self.index(n - 2, m)]) : (0, 0)
                p[here] = ((2 * Double(n) - 1) * sine * p[one] - back * two) / over
                dp[here] = ((2 * Double(n) - 1) * (sine * dp[one] + cosine * p[one]) - back * twoDerivative) / over
            }
        }
        let elapsed = year - epoch, ratio = 6_371_200 / radius
        var power = ratio * ratio
        var (north, east, down) = (0.0, 0.0, 0.0)
        for n in 1...degree {
            power *= ratio
            for m in 0...n {
                let at = Self.index(n, m)
                let (gnm, hnm) = (g[at] + elapsed * gRate[at], h[at] + elapsed * hRate[at])
                let (cosM, sinM) = (cos(Double(m) * longitude), sin(Double(m) * longitude))
                let along = gnm * cosM + hnm * sinM
                north -= power * along * dp[at]
                east += power * Double(m) * (gnm * sinM - hnm * cosM) * p[at]
                down -= Double(n + 1) * power * along * p[at]
            }
        }
        east /= cosine
        // From the geocentric frame to the geodetic one: turned by the difference of the latitudes.
        let turn = centric - latitude
        return Field(north: north * cos(turn) - down * sin(turn), east: east, down: north * sin(turn) + down * cos(turn))
    }
}
