/// Metal source shared by every shape program: signed distances of the primitives and the ways to combine them.
///
/// Distance formulas follow Inigo Quilez, "distance functions" (iquilezles.org/articles/distfunctions).
/// A node's parameter block `T` starts with its inverse transform: rows of Rᵀ (0–8), translation (9–11), scale (12);
/// then its blend into the parent (13), shell (14), rounding (15), array spacing (16) and count (17); its own numbers follow.
enum ShapeMSL {
    static let library = """
        #include <metal_stdlib>
        using namespace metal;

        inline float smin(float a, float b, float k) {
            if (k <= 0.0f) return min(a, b);
            const float h = max(k - abs(a - b), 0.0f) / k;
            return min(a, b) - h * h * k * 0.25f;
        }

        inline float smax(float a, float b, float k) { return -smin(-a, -b, k); }

        inline float3 to_local(float3 p, const device float* T) {
            const float3 d = p - float3(T[9], T[10], T[11]);
            return float3(dot(float3(T[0], T[1], T[2]), d), dot(float3(T[3], T[4], T[5]), d),
                          dot(float3(T[6], T[7], T[8]), d)) / T[12];
        }

        inline float3 repeat_x(float3 q, const device float* T) {
            const float spacing = T[16];
            const float count = T[17];
            if (count > 1.5f && spacing > 0.0f) q.x -= spacing * clamp(round(q.x / spacing), 0.0f, count - 1.0f);
            return q;
        }

        inline float finish(float d, const device float* T) {
            if (T[14] > 0.0f) d = abs(d) - 0.5f * T[14];
            return (d - T[15]) * T[12];
        }

        inline float sd_box(float3 p, float3 b) {
            const float3 d = abs(p) - b;
            return length(max(d, 0.0f)) + min(max(d.x, max(d.y, d.z)), 0.0f);
        }

        inline float sd_cylinder(float3 p, float r, float h) {
            const float2 d = abs(float2(length(p.xy), p.z)) - float2(r, h);
            return min(max(d.x, d.y), 0.0f) + length(max(d, 0.0f));
        }

        /// Radius r1 at z = -h, r2 at z = +h.
        inline float sd_cone(float3 p, float r1, float r2, float h) {
            const float2 q = float2(length(p.xy), p.z);
            const float2 k1 = float2(r2, h);
            const float2 k2 = float2(r2 - r1, 2.0f * h);
            const float2 ca = float2(q.x - min(q.x, q.y < 0.0f ? r1 : r2), abs(q.y) - h);
            const float2 cb = q - k1 + k2 * clamp(dot(k1 - q, k2) / dot(k2, k2), 0.0f, 1.0f);
            const float s = (cb.x < 0.0f && ca.y < 0.0f) ? -1.0f : 1.0f;
            return s * sqrt(min(dot(ca, ca), dot(cb, cb)));
        }

        inline float sd_torus(float3 p, float R, float r) { return length(float2(length(p.xy) - R, p.z)) - r; }

        inline float sd_capsule(float3 p, float r, float h) {
            p.z -= clamp(p.z, -h, h);
            return length(p) - r;
        }

        /// A bound, exact on the axes.
        inline float sd_ellipsoid(float3 p, float3 r) {
            const float k0 = length(p / r);
            const float k1 = length(p / (r * r));
            return k1 > 0.0f ? k0 * (k0 - 1.0f) / k1 : -min(r.x, min(r.y, r.z));
        }

        /// A closed outline whose points move from `a` to `b` as t goes from 0 to 1; n points, x and y interleaved.
        inline float sd_polygon_mix(float2 p, const device float* a, const device float* b, float t, int n) {
            const float2 v0 = mix(float2(a[0], a[1]), float2(b[0], b[1]), t);
            float d = dot(p - v0, p - v0);
            float s = 1.0f;
            for (int i = 0, j = n - 1; i < n; j = i, i++) {
                const float2 vi = mix(float2(a[2 * i], a[2 * i + 1]), float2(b[2 * i], b[2 * i + 1]), t);
                const float2 vj = mix(float2(a[2 * j], a[2 * j + 1]), float2(b[2 * j], b[2 * j + 1]), t);
                const float2 e = vj - vi;
                const float2 w = p - vi;
                const float ee = dot(e, e);
                const float2 c = ee > 0.0f ? w - e * clamp(dot(w, e) / ee, 0.0f, 1.0f) : w;
                d = min(d, dot(c, c));
                const bool b1 = p.y >= vi.y;
                const bool b2 = p.y < vj.y;
                const bool b3 = e.x * w.y > e.y * w.x;
                if ((b1 && b2 && b3) || (!b1 && !b2 && !b3)) s = -s;
            }
            return s * sqrt(d);
        }

        inline float sd_polygon(float2 p, const device float* v, int n) { return sd_polygon_mix(p, v, v, 0.0f, n); }

        /// Extends a 2D distance d2 into the slab |dz| <= 0 with sharp edges.
        inline float cap(float d2, float dz) {
            const float2 w = float2(d2, dz);
            return min(max(w.x, w.y), 0.0f) + length(max(w, 0.0f));
        }

        inline float sd_extrude(float3 p, float h, const device float* v, int n) { return cap(sd_polygon(p.xy, v, n), abs(p.z) - h); }

        /// The sector from the +x axis counter-clockwise by `angle`, unbounded in radius.
        inline float sd_wedge(float2 p, float angle) {
            const float half_angle = 0.5f * angle;
            const float c = cos(half_angle);
            const float s = sin(half_angle);
            float2 q = float2(c * p.x + s * p.y, -s * p.x + c * p.y);
            q.y = abs(q.y);
            const float2 e = float2(c, s);
            const float dist = length(q - max(dot(q, e), 0.0f) * e);
            return q.x * s - q.y * c > 0.0f ? -dist : dist;
        }

        /// The outline lies in the (radius, z) plane and turns about z by `angle`.
        inline float sd_revolve(float3 p, float angle, const device float* v, int n) {
            float d = sd_polygon(float2(length(p.xy), p.z), v, n);
            if (angle < 6.2831f) d = max(d, sd_wedge(p.xy, angle));
            return d;
        }

        /// A distance volume V: size, cell, origin, then the values; trilinear inside, plus the way to the box outside.
        inline float sd_volume(float3 p, const device float* V) {
            const int3 n = int3(int(V[0]), int(V[1]), int(V[2]));
            const float3 g = (p - float3(V[4], V[5], V[6])) / V[3];
            const float3 c = clamp(g, float3(0.0f), float3(n - 1));
            const int3 i = min(int3(floor(c)), n - 2);
            const float3 f = c - float3(i);
            const device float* v = V + 7;
            float corners[8];
            for (int k = 0; k < 8; k++) {
                const int3 o = i + int3(k & 1, (k >> 1) & 1, (k >> 2) & 1);
                corners[k] = v[o.x + n.x * (o.y + n.y * o.z)];
            }
            const float x0 = mix(mix(corners[0], corners[1], f.x), mix(corners[2], corners[3], f.x), f.y);
            const float x1 = mix(mix(corners[4], corners[5], f.x), mix(corners[6], corners[7], f.x), f.y);
            return mix(x0, x1, f.z) + length(g - c) * V[3];
        }

        /// Outline a at z = 0 turning into outline b at z = height.
        inline float sd_loft(float3 p, float height, const device float* a, const device float* b, int n) {
            const float t = clamp(p.z / height, 0.0f, 1.0f);
            return cap(sd_polygon_mix(p.xy, a, b, t, n), abs(p.z - 0.5f * height) - 0.5f * height);
        }

        """
}
