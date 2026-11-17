import CrucibleWorld

/// Metal source that draws the world round a place: a full-screen pass whose rays find the ground of a height field through its
/// pyramid of maxima (Tevs and others, 2008), else the Earth's sphere, else the sky; light is scattered once on the way
/// (`WorldSky`, whose numbers it takes), the sunlight's share at each point read from a table `WorldRenderer` fills from `WorldSky`.
/// The frame is the place's: x east, y north, z up, metres, the Earth's centre straight below at the ground radius. Struct layouts
/// match `WorldRenderer`.
enum WorldRenderMSL {
    private static func number(_ value: Double) -> String { "\(Float(value))f" }
    private static func colour(_ value: SIMD3<Double>) -> String { "float3(\(number(value.x)), \(number(value.y)), \(number(value.z)))" }

    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct WorldUniforms {
            /// xyz the eye; w the exposure.
            float4 eye;
            /// The camera's right and up, each as long as the tangent of half the view across that way, and its forward.
            float4 right;
            float4 up;
            float4 forward;
            /// xyz toward the Sun; w the cosine of its disc's radius.
            float4 sun;
            /// x the side of the height field, m; y its cells along a side; z its levels; w 1 when there is one.
            float4 field;
            /// x the lowest height of the field, y the highest; z the ground's albedo off the field and w its height there, so that
            /// the field does not stand on a step.
            float4 range;
            /// The light the sky sheds on level ground, per unit of the Sun's.
            float4 ambient;
        };

        struct WorldVarying {
            float4 position [[position]];
            float2 ndc;
        };

        constant float groundRadius = \(number(WorldSky.groundRadius));
        constant float airDepth = \(number(WorldSky.topRadius - WorldSky.groundRadius));
        constant float3 rayleigh = \(colour(WorldSky.rayleigh));
        constant float rayleighHeight = \(number(WorldSky.rayleighHeight));
        constant float mieScattering = \(number(WorldSky.mieScattering));
        constant float mieExtinction = \(number(WorldSky.mieExtinction));
        constant float mieHeight = \(number(WorldSky.mieHeight));
        constant float mieAsymmetry = \(number(WorldSky.mieAsymmetry));
        constant float3 ozone = \(colour(WorldSky.ozone));
        constant float ozoneCentre = \(number(WorldSky.ozoneCentre));
        constant float ozoneHalfWidth = \(number(WorldSky.ozoneHalfWidth));
        constant sampler table(filter::linear, address::clamp_to_edge);

        /// m above the Earth's sphere.
        inline float altitude(float3 p) { return length(float3(p.xy, p.z + groundRadius)) - groundRadius; }

        /// Where a ray enters and leaves the sphere `lift` m above the ground, written so that nothing cancels near the surface;
        /// (1, -1) when it misses.
        inline float2 shell(float3 o, float3 d, float lift) {
            const float b = dot(o, d) + groundRadius * d.z;
            const float c = dot(o, o) + 2.0f * groundRadius * o.z - (2.0f * groundRadius + lift) * lift;
            const float disc = b * b - c;
            if (disc < 0.0f) return float2(1.0f, -1.0f);
            const float root = sqrt(disc);
            return float2(-b - root, -b + root);
        }

        inline float3 extinction(float h) {
            const float layer = max(0.0f, 1.0f - abs(h - ozoneCentre) / ozoneHalfWidth);
            return rayleigh * exp(-h / rayleighHeight) + mieExtinction * exp(-h / mieHeight) + ozone * layer;
        }

        /// The share of sunlight reaching `p` from along `s`, from the table: across the cosine of the Sun's angle to the vertical,
        /// down the square root of the height's share of the air.
        inline float3 sunlight(float3 p, float3 s, texture2d<float> shares) {
            const float3 up = normalize(float3(p.xy, p.z + groundRadius));
            const float h = clamp(altitude(p), 0.0f, airDepth);
            return shares.sample(table, float2(dot(s, up) * 0.5f + 0.5f, sqrt(h / airDepth))).rgb;
        }

        /// The light the air scatters once toward `o` along `d` between `t0` and `t1`, and in `through` how much of what lies
        /// beyond comes through; slices crowd near `t0`, as `WorldSky.slices` lays them.
        inline float3 inscatter(float3 o, float3 d, float t0, float t1, float3 s, texture2d<float> shares, thread float3& through) {
            const float cosine = dot(d, s), g = mieAsymmetry;
            const float rayleighPhase = 3.0f / (16.0f * M_PI_F) * (1.0f + cosine * cosine);
            const float miePhase = 3.0f / (8.0f * M_PI_F) * (1.0f - g * g) * (1.0f + cosine * cosine)
                / ((2.0f + g * g) * pow(1.0f + g * g - 2.0f * g * cosine, 1.5f));
            float3 depth = 0.0f, light = 0.0f;
            const int count = 24;
            for (int i = 0; i < count; i++) {
                const float share = (float(i) + 0.5f) / float(count);
                const float t = t0 + (t1 - t0) * share * share, width = 2.0f * (t1 - t0) * share / float(count);
                const float3 p = o + d * t;
                const float h = max(altitude(p), 0.0f);
                const float3 halfDepth = extinction(h) * (0.5f * width);
                depth += halfDepth;
                const float3 scattering = rayleigh * (exp(-h / rayleighHeight) * rayleighPhase) + mieScattering * exp(-h / mieHeight) * miePhase;
                light += exp(-depth) * sunlight(p, s, shares) * scattering * width;
                depth += halfDepth;
            }
            through = exp(-depth);
            return light;
        }

        /// The sky along `d` from `o`, the Sun's disc in it; nothing past the air.
        inline float3 sky(float3 o, float3 d, float4 sun, texture2d<float> shares) {
            const float2 air = shell(o, d, airDepth);
            if (air.y < air.x || air.y <= 0.0f) return 0.0f;
            float3 through;
            float3 light = inscatter(o, d, max(air.x, 0.0f), air.y, sun.xyz, shares, through);
            if (dot(d, sun.xyz) > sun.w) {
                // The disc: the Sun's light over its solid angle, dimmed by the air in front of it.
                const float solid = 2.0f * M_PI_F * (1.0f - sun.w);
                light += through / solid;
            }
            return light;
        }

        /// Entry and exit of the ray through a box; exit < entry when it misses.
        inline float2 box(float3 o, float3 d, float3 lo, float3 hi) {
            const float3 inv = 1.0f / d;
            const float3 a = (lo - o) * inv, b = (hi - o) * inv;
            const float3 near = min(a, b), far = max(a, b);
            return float2(max(max(max(near.x, near.y), near.z), 0.0f), min(min(far.x, far.y), far.z));
        }

        /// Where the ray meets the bilinear surface over `cell` between `t0` and `t1`, or -1: along the ray the surface is a
        /// quadratic in the distance, so the meeting is a root.
        inline float cell_hit(float3 o, float3 d, float t0, float t1, int2 cell, float step, float span, texture2d<float> heights) {
            const float h00 = heights.read(uint2(cell)).r, h10 = heights.read(uint2(cell + int2(1, 0))).r;
            const float h01 = heights.read(uint2(cell + int2(0, 1))).r, h11 = heights.read(uint2(cell + int2(1, 1))).r;
            const float2 corner = float2(cell) * step - 0.5f * span;
            const float3 p = o + d * t0;
            const float u = (p.x - corner.x) / step, v = (p.y - corner.y) / step, du = d.x / step, dv = d.y / step;
            const float b = h10 - h00, c = h01 - h00, e = h00 - h10 - h01 + h11;
            const float k0 = p.z - (h00 + b * u + c * v + e * u * v);
            const float k1 = d.z - (b * du + c * dv + e * (u * dv + v * du)), k2 = -e * du * dv;
            if (k0 <= 0.0f) return t0;
            float s;
            if (k2 == 0.0f) {
                if (k1 >= 0.0f) return -1.0f;
                s = -k0 / k1;
            } else {
                // The roots as q / k2 and k0 / q: the textbook form loses the near root to cancellation when k2 is tiny, as the
                // Earth's curving makes it.
                const float disc = k1 * k1 - 4.0f * k2 * k0;
                if (disc < 0.0f) return -1.0f;
                const float q = -0.5f * (k1 + copysign(sqrt(disc), k1));
                if (q == 0.0f) return -1.0f;
                const float s1 = q / k2, s2 = k0 / q;
                const float first = min(s1, s2), second = max(s1, s2);
                s = first >= 0.0f ? first : second;
                if (s < 0.0f) return -1.0f;
            }
            return s <= t1 - t0 ? t0 + s : -1.0f;
        }

        /// Distance along the ray to the height field's ground, or -1: down the pyramid of maxima while the ray dips below a node's
        /// highest point, across a node it stays above, and back up after crossing one.
        inline float trace(float3 o, float3 d, constant WorldUniforms& u, texture2d<float> heights, texture2d<float> peaks) {
            const float span = u.field.x;
            const int cells = int(u.field.y), top = int(u.field.z) - 1;
            const float step = span / float(cells);
            const float2 span2 = box(o, d, float3(-0.5f * span, -0.5f * span, u.range.x), float3(0.5f * span, 0.5f * span, u.range.y));
            if (span2.y < span2.x) return -1.0f;
            const float2 safe = select(d.xy, copysign(float2(1e-9f), d.xy), abs(d.xy) < 1e-9f);
            const float2 inv = 1.0f / safe;
            float t = span2.x;
            int level = top;
            for (int i = 0; i < 768 && t <= span2.y; i++) {
                const float3 p = o + d * t;
                const float wide = float(1 << level);
                // A point on a node's edge belongs to the node the ray goes on into: far from the centre a float loses the side a
                // small offset puts it on, and a ray along an edge would be held in the node behind it.
                const float2 g = (p.xy + 0.5f * span) / (step * wide);
                const float2 below = select(float2(0.0f), float2(1.0f), safe < 0.0f && fract(g) < 1e-4f);
                const int2 node = clamp(int2(floor(g) - below), int2(0), int2((cells >> level) - 1));
                const float2 low = float2(node) * (step * wide) - 0.5f * span, high = low + step * wide;
                const float2 a = (low - o.xy) * inv, b = (high - o.xy) * inv;
                const float leave = max(min(min(max(a.x, b.x), max(a.y, b.y)), span2.y), t);
                const float peak = peaks.read(uint2(node), level).r;
                if (min(p.z, o.z + d.z * leave) > peak) {
                    t = leave + 1e-3f * step;
                    level = min(level + 1, top);
                    continue;
                }
                if (level > 0) {
                    level -= 1;
                    continue;
                }
                const float found = cell_hit(o, d, t, leave, node, step, span, heights);
                if (found >= 0.0f) return found;
                t = leave + 1e-3f * step;
                level = min(level + 1, top);
            }
            return -1.0f;
        }

        /// The ground's slope where the ray met it: each corner's normal from its neighbours, blended across the cell.
        inline float3 normal_at(float3 p, constant WorldUniforms& u, texture2d<float> heights) {
            const float span = u.field.x;
            const int cells = int(u.field.y);
            const float step = span / float(cells);
            const float2 g = clamp((p.xy + 0.5f * span) / step, float2(0.0f), float2(float(cells)) - 1e-3f);
            const int2 cell = int2(floor(g));
            const float2 f = g - float2(cell);
            float3 corners[4];
            for (int k = 0; k < 4; k++) {
                const int2 at = cell + int2(k & 1, k >> 1);
                const int2 w = max(at - int2(1, 0), int2(0)), e = min(at + int2(1, 0), int2(cells)), s = max(at - int2(0, 1), int2(0)), n = min(at + int2(0, 1), int2(cells));
                const float dx = (heights.read(uint2(e.x, at.y)).r - heights.read(uint2(w.x, at.y)).r) / (float(e.x - w.x) * step);
                const float dy = (heights.read(uint2(at.x, n.y)).r - heights.read(uint2(at.x, s.y)).r) / (float(n.y - s.y) * step);
                corners[k] = float3(-dx, -dy, 1.0f);
            }
            return normalize(mix(mix(corners[0], corners[1], f.x), mix(corners[2], corners[3], f.x), f.y));
        }

        /// The ground's colour: grass on gentle slopes, rock on steep ones, snow high up where it can lie.
        inline float3 albedo(float h, float flat) {
            const float3 grass = float3(0.08f, 0.11f, 0.05f), rock = float3(0.22f, 0.20f, 0.18f), snow = float3(0.80f, 0.82f, 0.86f);
            const float3 lower = mix(rock, grass, smoothstep(0.75f, 0.92f, flat));
            return mix(lower, snow, smoothstep(2800.0f, 3400.0f, h) * smoothstep(0.55f, 0.8f, flat));
        }

        vertex WorldVarying world_vertex(uint id [[vertex_id]]) {
            WorldVarying out;
            out.ndc = float2(float((id << 1) & 2u), float(id & 2u)) * 2.0f - 1.0f;
            out.position = float4(out.ndc, 0.0f, 1.0f);
            return out;
        }

        fragment float4 world_fragment(WorldVarying in [[stage_in]], constant WorldUniforms& u [[buffer(0)]],
                                       texture2d<float> heights [[texture(0)]], texture2d<float> peaks [[texture(1)]],
                                       texture2d<float> shares [[texture(2)]]) {
            const float3 o = u.eye.xyz;
            const float3 d = normalize(u.forward.xyz + in.ndc.x * u.right.xyz + in.ndc.y * u.up.xyz);
            const float3 s = u.sun.xyz;
            float3 light;
            float hit = u.field.w > 0.5f ? trace(o, d, u, heights, peaks) : -1.0f;
            float3 n = float3(0.0f, 0.0f, 1.0f), colour = 0.0f;
            if (hit >= 0.0f) {
                const float3 p = o + d * hit;
                n = normal_at(p, u, heights);
                colour = albedo(p.z, n.z);
            } else {
                const float2 ground = shell(o, d, u.range.w);
                if (ground.y >= ground.x && ground.y > 0.0f) {
                    hit = max(ground.x, 0.0f);
                    const float3 p = o + d * hit;
                    n = normalize(float3(p.xy, p.z + groundRadius));
                    colour = float3(u.range.z);
                }
            }
            if (hit >= 0.0f) {
                const float3 p = o + d * hit;
                // The Sun's light where it is not shaded by the field, and the sky's from above.
                float lit = max(dot(n, s), 0.0f);
                if (lit > 0.0f && u.field.w > 0.5f && trace(p + n, s, u, heights, peaks) >= 0.0f) lit = 0.0f;
                // The sky's light was found for the Sun's height at the place; elsewhere on the globe it follows the Sun's height
                // there, and is gone where night has fallen.
                const float3 upward = normalize(float3(p.xy, p.z + groundRadius));
                const float daylight = clamp((dot(upward, s) + 0.1f) / max(s.z + 0.1f, 1e-3f), 0.0f, 1.0f);
                const float3 shine = sunlight(p, s, shares) * lit + u.ambient.rgb * ((0.5f + 0.5f * dot(n, upward)) * daylight);
                const float2 air = shell(o, d, airDepth);
                float3 through;
                const float3 haze = inscatter(o, d, max(air.x, 0.0f), hit, s, shares, through);
                light = colour / M_PI_F * shine * through + haze;
            } else {
                light = sky(o, d, u.sun, shares);
            }
            const float3 mapped = 1.0f - exp(-light * u.eye.w);
            return float4(pow(mapped, 1.0f / 2.2f), 1.0f);
        }
        """
}
