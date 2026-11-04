import CrucibleCore
import Foundation
import simd

/// Numbers and Metal code of the generator shapes. Outlines are computed here, so editing a number only changes
/// the parameter buffer.
enum Generators {
    /// Points of a wing section; the outline fills half the profile capacity.
    static let wingPoints = 128

    static func own(_ kind: String, _ v: ShapeValues) -> OwnShape? {
        switch kind {
        case "naca_wing": wing(v)
        case "ahmed_body": ahmed(v)
        case "car_body": car(v)
        case "wheel": wheel(v)
        default: nil
        }
    }

    // MARK: Wing

    static func meanLine(_ v: ShapeValues) -> NACA.MeanLine {
        v.choice("series") == "five"
            ? .fiveDigit(line: Int(v.choice("meanLine")) ?? 230, designLift: v.double("designLift"))
            : .fourDigit(camber: v.double("camber"), position: v.double("camberPosition"))
    }

    private static func wing(_ v: ShapeValues) -> OwnShape {
        let section = NACA.section(meanLine(v), thickness: v.double("thickness"), points: wingPoints)
        let chord = v.double("chord")
        let half = v.double("span") / 2
        let (sweep, dihedral) = (tan(v.double("sweep")), tan(v.double("dihedral")))
        let flat = ShapePacking.flatBounds(section)
        // The tip section reaches furthest aft; twist and camber stay within a chord of the plane.
        let reach = half * abs(sweep) + chord * Swift.max(1, v.double("taper"))
        let lift = half * abs(dihedral) + chord * Swift.max(abs(flat.min.y), abs(flat.max.y)) + 0.3 * chord * abs(v.double("twist"))
        return OwnShape(
            expression: "sd_wing(q, T + 18)",
            numbers: [chord, half, v.double("taper"), sweep, v.double("twist"), dihedral, Double(section.count)].map(Float.init)
                + ShapePacking.padded(section),
            bounds: AABB(min: [Swift.min(0, -half * sweep) - 0.25 * chord, -half, -lift], max: [reach + 0.25 * chord, half, lift]))
    }

    // MARK: Ahmed body

    private static func ahmed(_ v: ShapeValues) -> OwnShape {
        let numbers = ["length", "width", "height", "frontRadius", "slantLength", "slantAngle"].map { v.double(ParamKey($0)) }
        return OwnShape(
            expression: "sd_ahmed(q, T + 18)", numbers: numbers.map(Float.init),
            bounds: AABB(min: [0, -numbers[1] / 2, 0], max: [numbers[0], numbers[1] / 2, numbers[2]]))
    }

    /// Height of the base, where the slant ends: H − slant length · sin(angle).
    public static func ahmedBaseHeight(height: Double, slantLength: Double, slantAngle: Double) -> Double {
        height - slantLength * sin(slantAngle)
    }

    // MARK: Car body

    /// Side outline of the body in (x, z) before smoothing: x from the nose rearwards, z up from the road,
    /// counter-clockwise. The shape uses it smoothed by a Catmull–Rom curve through these points.
    static func carProfile(_ v: ShapeValues) -> [SIMD2<Double>] {
        let (length, height, bottom) = (v.double("length"), v.double("height"), v.double("clearance"))
        let (nose, hood, hoodLength) = (v.double("noseHeight"), v.double("hoodHeight"), v.double("hoodLength"))
        let tail = v.double("tailHeight")
        let windshieldTop = hoodLength + (height - hood) / tan(v.double("windshieldAngle"))
        let tailX = length - 0.04
        var rear: [SIMD2<Double>] = [[tailX, tail]]
        var roofEnd: Double
        if v.choice("style") == "sedan" {
            let deckFront = tailX - v.double("deckLength")
            rear.append([deckFront, tail + 0.02])
            roofEnd = deckFront - (height - tail) / tan(v.double("rearWindowAngle"))
        } else {
            roofEnd = tailX - (height - tail) / tan(v.double("rearWindowAngle"))
        }
        roofEnd = Swift.max(roofEnd, windshieldTop + 0.1)
        let diffuser = 0.53 * tan(v.double("diffuserAngle"))
        return [
            [0.18, bottom], [length - 0.55, bottom], [length - 0.02, bottom + diffuser], [length, bottom + 0.3],
        ] + rear + [
            [roofEnd, height], [windshieldTop, height], [hoodLength, hood], [0.1, nose], [0, nose - 0.15], [0, bottom + 0.15],
        ]
    }

    private static func car(_ v: ShapeValues) -> OwnShape {
        let profile = Profile.prepared(carProfile(v), smooth: true)
        let (length, width) = (v.double("length"), v.double("width"))
        let front = v.double("frontOverhang")
        let numbers = [
            width, v.double("beltLine"), tan(v.double("tumblehome")), v.double("cornerRadius"), length,
            v.double("wheelRadius") + 0.07, v.double("archDepth"), front, front + v.double("wheelbase"), v.double("wheelRadius"),
            Double(profile.count),
        ].map(Float.init)
        // The spline may swing slightly past its points, so the box comes from the curve itself.
        let flat = ShapePacking.flatBounds(profile)
        return OwnShape(
            expression: "sd_car(q, T + 18)", numbers: numbers + ShapePacking.padded(profile),
            bounds: AABB(min: [flat.min.x, -width / 2, flat.min.y], max: [Swift.max(flat.max.x, length), width / 2, flat.max.y]))
    }

    // MARK: Wheel

    private static func wheel(_ v: ShapeValues) -> OwnShape {
        let (radius, half) = (v.double("radius"), v.double("width") / 2)
        let patch = v.double("contactPatch")
        return OwnShape(
            expression: "sd_wheel(q, T + 18)", numbers: [radius, half, v.double("shoulder"), patch].map(Float.init),
            bounds: AABB(min: [-radius, -half, -radius - (patch > 0 ? 0.01 : 0)], max: [radius, half, radius]))
    }

    static let source = """
        /// Span along y, centred; chord along +x from the root leading edge. W: root chord, half span, taper,
        /// tan sweep, tip twist (nose up), tan dihedral, outline size, then the unit-chord section.
        inline float sd_wing(float3 p, const device float* W) {
            const float halfSpan = W[1];
            const float y = min(abs(p.y), halfSpan);
            const float s = y / halfSpan;
            const float chord = W[0] * (1.0f - (1.0f - W[2]) * s);
            const float a = W[4] * s;
            const float c = cos(a);
            const float sn = sin(a);
            float2 q = float2(p.x - y * W[3], p.z - y * W[5]) / chord - float2(0.25f, 0.0f);
            q = float2(c * q.x - sn * q.y, sn * q.x + c * q.y) + float2(0.25f, 0.0f);
            return cap(sd_polygon(q, W + 7, int(W[6])) * chord, abs(p.y) - halfSpan);
        }

        /// Rectangle of half size b around p = 0 with its corners rounded by r.
        inline float sd_round_rect(float2 p, float2 b, float r) {
            const float2 q = abs(p) - b + r;
            return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
        }

        /// Ahmed body from the nose at x = 0, bottom at z = 0. A: length, width, height, front radius, slant length
        /// along the slant, slant angle. The four front edges are round and the edges along the body sharp: the
        /// plan and the side view, each with round front corners, intersected. (A box rounded on every edge as the
        /// nose left forward-facing steps on 8 % of the frontal area where the sharp edges began.)
        inline float sd_ahmed(float3 p, const device float* A) {
            const float R = A[3];
            const float roof = A[0] - A[4];
            const float base = roof + A[4] * cos(A[5]);
            // Both outlines run a radius past the base, so only their front corners are round.
            const float middle = 0.5f * (base + R);
            const float plan = sd_round_rect(float2(p.x - middle, p.y), float2(middle, 0.5f * A[1]), R);
            const float side = sd_round_rect(float2(p.x - middle, p.z - 0.5f * A[2]), float2(middle, 0.5f * A[2]), R);
            const float d = max(max(plan, side), p.x - base);
            return max(d, dot(p - float3(roof, 0.0f, A[2]), float3(sin(A[5]), 0.0f, cos(A[5]))));
        }

        /// Car body: the side outline (x, z) cut by the plan outline, narrowed above the belt line, wheel arches cut.
        /// A: width, belt line, tan tumblehome, plan corner radius, length, arch radius, arch depth, front and rear
        /// axle x, axle height, outline size, then the outline.
        inline float sd_car(float3 p, const device float* A) {
            const float halfWidth = 0.5f * A[0];
            float d = sd_polygon(float2(p.x, p.z), A + 11, int(A[10]));
            const float2 plan = abs(float2(p.x - 0.5f * A[4], p.y)) - float2(0.5f * A[4], halfWidth) + A[3];
            d = max(d, length(max(plan, 0.0f)) + min(max(plan.x, plan.y), 0.0f) - A[3]);
            d = max(d, abs(p.y) - (halfWidth - max(p.z - A[1], 0.0f) * A[2]));
            // Each arch runs from its depth inside the side to well beyond it, so rounding cannot close it.
            for (int k = 0; k < 2; k++) {
                const float3 a = float3(p.x - A[7 + k], abs(p.y) - (halfWidth - 0.5f * A[6] + 0.15f), p.z - A[9]);
                const float2 w = float2(length(a.xz) - A[5], abs(a.y) - 0.5f * A[6] - 0.15f);
                d = max(d, -(min(max(w.x, w.y), 0.0f) + length(max(w, 0.0f))));
            }
            return d;
        }

        /// A tyre: a cylinder along y with rounded shoulders, and under it a contact patch: a slab from 1 cm below the
        /// bottom of the tyre up to the patch height, as long as the tyre is at that height. A: radius, half width,
        /// shoulder radius, patch height.
        inline float sd_wheel(float3 p, const device float* A) {
            const float e = min(A[2], min(A[0], A[1]));
            const float2 d = float2(length(p.xz) - A[0] + e, abs(p.y) - A[1] + e);
            float tyre = min(max(d.x, d.y), 0.0f) + length(max(d, 0.0f)) - e;
            if (A[3] > 0.0f) {
                const float h = A[3];
                const float halfLength = sqrt(max(A[0] * A[0] - (A[0] - h) * (A[0] - h), 0.0f));
                const float3 centre = float3(0.0f, 0.0f, -A[0] + 0.5f * (h - 0.01f));
                tyre = min(tyre, sd_box(p - centre, float3(halfLength, A[1] - e, 0.5f * (h + 0.01f))));
            }
            return tyre;
        }

        """
}
