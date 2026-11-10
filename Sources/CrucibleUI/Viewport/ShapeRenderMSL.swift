/// Metal source that draws a shape program: a full-screen pass that marches each pixel's ray through the signed
/// distance field, with soft shadows (Quilez), ambient occlusion and a contact shadow on the floor. A section plane cuts
/// the field away on one side and shows the solid it cuts as a hatched face. It is appended to `ShapeProgram.source`,
/// which defines `scene` and `node_distance`. Struct layouts match `ShapeRenderer`.
enum ShapeRenderMSL {
    static let source = """

        struct ShapeUniforms {
            float4x4 viewProjection;
            float4x4 inverseViewProjection;
            float4 camera;
            float4 light;
            float4 boundsMin;
            float4 boundsMax;
            /// x: the angle one pixel spans, for edge coverage.
            float4 view;
            int selected;
            /// The node under the pointer, or -1.
            int hovered;
            int pad1;
            int pad2;
            /// The section plane: xyz the normal of the side that is cut away, w where the plane stands along it.
            float4 clip;
        };

        struct FullscreenVarying {
            float4 position [[position]];
            float2 ndc;
        };

        struct ShapePixel {
            float4 color [[color(0)]];
            float depth [[depth(any)]];
        };

        constant float3 amber = float3(1.0, 0.72, 0.28);
        constant float3 hoverTint = float3(0.55, 0.85, 1.0);

        inline float3 to_linear(float3 c) { return pow(c, 2.2f); }

        /// Entry and exit of the ray through a box; exit < entry when it misses.
        inline float2 box_hit(float3 ro, float3 rd, float3 lo, float3 hi) {
            const float3 inv = 1.0f / rd;
            const float3 a = (lo - ro) * inv;
            const float3 b = (hi - ro) * inv;
            const float3 near = min(a, b);
            const float3 far = max(a, b);
            return float2(max(max(max(near.x, near.y), near.z), 0.0f), min(min(far.x, far.y), far.z));
        }

        /// The scene with everything beyond the section plane cut away. Where the plane bounds the solid it is a surface of
        /// its own, the cap, with body index -1; a `clip.w` of 1e9 keeps the plane out of reach.
        inline float2 cut_scene(float3 p, float4 clip, const device float* P) {
            const float2 s = scene(p, P);
            const float c = dot(p, clip.xyz) - clip.w;
            return c > s.x ? float2(c, -1.0f) : s;
        }

        /// Distance along the ray to the first surface, or -1.
        inline float march(float3 ro, float3 rd, float3 lo, float3 hi, float4 clip, const device float* P) {
            const float2 span = box_hit(ro, rd, lo, hi);
            if (span.y < span.x) return -1.0f;
            float t = span.x;
            for (int i = 0; i < 192; i++) {
                const float d = cut_scene(ro + rd * t, clip, P).x;
                if (d < 1.5e-4f * max(t, 0.05f)) return t;
                t += d * 0.9f;
                if (t > span.y) break;
            }
            return -1.0f;
        }

        /// Like `march`, and for a miss also how close the ray came to a surface in pixels and where:
        /// (hit distance or -1, closest approach in pixel widths, distance along the ray at that point).
        inline float3 march_view(float3 ro, float3 rd, float3 lo, float3 hi, float pixel, float4 clip, const device float* P) {
            const float2 span = box_hit(ro, rd, lo, hi);
            if (span.y < span.x) return float3(-1.0f, 1e9f, 0.0f);
            float t = span.x;
            float closest = 1e9f;
            float closestT = t;
            for (int i = 0; i < 192; i++) {
                const float d = cut_scene(ro + rd * t, clip, P).x;
                if (d < 1.5e-4f * max(t, 0.05f)) return float3(t, 0.0f, t);
                const float ratio = d / (pixel * max(t, 1e-4f));
                if (ratio < closest) {
                    closest = ratio;
                    closestT = t;
                }
                t += d * 0.9f;
                if (t > span.y) break;
            }
            return float3(-1.0f, closest, closestT);
        }

        inline float3 shape_normal(float3 p, float e, float4 clip, const device float* P) {
            const float2 k = float2(1.0f, -1.0f);
            return normalize(k.xyy * cut_scene(p + k.xyy * e, clip, P).x + k.yyx * cut_scene(p + k.yyx * e, clip, P).x
                             + k.yxy * cut_scene(p + k.yxy * e, clip, P).x + k.xxx * cut_scene(p + k.xxx * e, clip, P).x);
        }

        inline float soft_shadow(float3 ro, float3 rd, float start, float reach, float4 clip, const device float* P) {
            float result = 1.0f;
            float t = start;
            for (int i = 0; i < 64 && t < reach; i++) {
                const float h = cut_scene(ro + rd * t, clip, P).x;
                result = min(result, 8.0f * h / t);
                if (result < 0.002f) break;
                t += clamp(h, 0.2f * start, 0.1f * reach);
            }
            return clamp(result, 0.0f, 1.0f);
        }

        inline float occlusion(float3 p, float3 n, float size, float4 clip, const device float* P) {
            float occluded = 0.0f;
            float weight = 1.0f;
            for (int i = 1; i <= 5; i++) {
                const float h = 0.015f * size * float(i);
                occluded += (h - cut_scene(p + n * h, clip, P).x) * weight;
                weight *= 0.65f;
            }
            return clamp(1.0f - 18.0f * occluded / size, 0.0f, 1.0f);
        }

        inline float depth_of(float3 p, constant ShapeUniforms& u) {
            const float4 clip = u.viewProjection * float4(p, 1.0f);
            return clip.z / clip.w;
        }

        vertex FullscreenVarying shape_vertex(uint id [[vertex_id]]) {
            FullscreenVarying out;
            out.ndc = float2(float((id << 1) & 2u), float(id & 2u)) * 2.0f - 1.0f;
            out.position = float4(out.ndc, 0.0f, 1.0f);
            return out;
        }

        /// colours: per body, sRGB in xyz and glossiness in w.
        fragment ShapePixel shape_fragment(FullscreenVarying in [[stage_in]], constant ShapeUniforms& u [[buffer(0)]],
                                           const device float* P [[buffer(1)]], constant float4* colours [[buffer(2)]]) {
            const float4 nearPoint = u.inverseViewProjection * float4(in.ndc, 0.0f, 1.0f);
            const float4 farPoint = u.inverseViewProjection * float4(in.ndc, 1.0f, 1.0f);
            const float3 ro = u.camera.xyz;
            const float3 rd = normalize(farPoint.xyz / farPoint.w - nearPoint.xyz / nearPoint.w);
            const float3 lo = u.boundsMin.xyz;
            const float3 hi = u.boundsMax.xyz;
            const float size = max(length(hi - lo), 1e-3f);
            const float3 l = u.light.xyz;
            const float4 clip = u.clip;

            const float3 marched = march_view(ro, rd, lo, hi, u.view.x, clip, P);
            float t = marched.x;
            float coverage = 1.0f;
            if (t < 0.0f && marched.y < 1.0f) {
                // The ray passed within a pixel of an edge: draw that edge partly transparent.
                t = marched.z;
                coverage = 1.0f - marched.y;
            }
            ShapePixel out;
            if (t < 0.0f) {
                // A contact shadow where the ray meets the floor near the shapes; depth stays far so the grid shows.
                if (rd.z >= 0.0f || ro.z <= 0.0f) discard_fragment();
                const float3 floorPoint = ro + rd * (-ro.z / rd.z);
                const float3 centre = 0.5f * (lo + hi);
                if (length(floorPoint.xy - centre.xy) > 1.5f * size) discard_fragment();
                const float shadow = soft_shadow(floorPoint, l, 0.004f * size, 2.0f * size, clip, P);
                const float contact = clamp(cut_scene(floorPoint, clip, P).x / (0.25f * size), 0.0f, 1.0f);
                const float darkness = 0.5f * (1.0f - shadow) + 0.3f * (1.0f - contact);
                if (darkness < 0.01f) discard_fragment();
                out.color = float4(0.0f, 0.0f, 0.0f, darkness);
                out.depth = 1.0f;
                return out;
            }

            const float3 p = ro + rd * t;
            const float e = max(2e-4f * t, 1e-6f);
            const float3 n = shape_normal(p, e, clip, P);
            // The body the point belongs to, and whether it is on the cap: the plane cuts the solid there.
            const float2 whole = scene(p, P);
            const bool cap = dot(p, clip.xyz) - clip.w > whole.x;
            const float4 paint = colours[max(int(whole.y), 0)];
            float3 base = to_linear(paint.xyz);
            if (cap) {
                // Hatched at 45 degrees on the screen, the way a section is drawn on paper.
                base = mix(base, float3(1.0f), 0.3f);
                base *= 1.0f - 0.4f * step(0.8f, fract((in.position.x + in.position.y) / 7.0f));
            }
            if (u.selected >= 0) {
                const float inside = node_distance(uint(u.selected), p, P);
                if (cap ? inside < 0.0f : abs(inside) < 4.0f * e + 2e-3f * size) base = mix(base, to_linear(amber), cap ? 0.5f : 0.85f);
            }
            if (u.hovered >= 0 && u.hovered != u.selected) {
                const float inside = node_distance(uint(u.hovered), p, P);
                if (cap ? inside < 0.0f : abs(inside) < 4.0f * e + 2e-3f * size) base = mix(base, to_linear(hoverTint), cap ? 0.3f : 0.45f);
            }
            const float3 v = -rd;
            const float diffuse = max(dot(n, l), 0.0f);
            const float shadow = diffuse > 0.0f ? soft_shadow(p + n * 4.0f * e, l, 0.004f * size, 2.0f * size, clip, P) : 0.0f;
            const float ao = occlusion(p, n, size, clip, P);
            const float3 h = normalize(l + v);
            const float specular = pow(max(dot(n, h), 0.0f), 16.0f + 80.0f * paint.w) * (0.08f + 0.4f * paint.w) * shadow;
            const float fresnel = pow(1.0f - max(dot(n, v), 0.0f), 5.0f);
            const float3 sky = mix(float3(0.035f, 0.04f, 0.05f), float3(0.20f, 0.25f, 0.34f), 0.5f + 0.5f * n.z);
            float3 color = base * (diffuse * shadow * float3(1.0f, 0.96f, 0.90f) * 1.25f + sky * ao * 1.6f)
                + specular + fresnel * ao * 0.10f * float3(0.55f, 0.65f, 0.85f);
            color = color / (1.0f + 0.35f * color);
            out.color = float4(pow(color, 1.0f / 2.2f), coverage);
            out.depth = depth_of(p, u);
            return out;
        }

        struct PickRay {
            float4 origin;
            float4 direction;
            float4 boundsMin;
            float4 boundsMax;
            uint leafCount;
            uint pad0;
            uint pad1;
            uint pad2;
            float4 clip;
        };

        /// One thread: (1 if hit, distance along the ray, leaf index or -1, body index).
        kernel void pick_shape(constant PickRay& ray [[buffer(0)]], const device float* P [[buffer(1)]],
                               const device uint* leaves [[buffer(2)]], device float4* out [[buffer(3)]],
                               uint i [[thread_position_in_grid]]) {
            if (i > 0u) return;
            float t = march(ray.origin.xyz, ray.direction.xyz, ray.boundsMin.xyz, ray.boundsMax.xyz, ray.clip, P);
            if (t < 0.0f) {
                out[0] = float4(0.0f, -1.0f, -1.0f, -1.0f);
                return;
            }
            // Newton steps from the marched hit onto the surface, so that a point taken from a click is not off by the
            // tolerance of the march.
            const float size = max(length(ray.boundsMax.xyz - ray.boundsMin.xyz), 1e-3f);
            for (int k = 0; k < 4; k++) {
                const float3 q = ray.origin.xyz + ray.direction.xyz * t;
                const float d = cut_scene(q, ray.clip, P).x;
                const float slope = dot(shape_normal(q, max(2e-4f * t, 1e-6f), ray.clip, P), ray.direction.xyz);
                if (abs(d) < 1e-7f * size || slope > -0.05f) break;
                t -= d / slope;
            }
            const float3 p = ray.origin.xyz + ray.direction.xyz * t;
            const float2 whole = scene(p, P);
            // On a cap the point is inside its part, so the leaf it lies in is the deepest one; elsewhere the nearest surface.
            const bool cap = dot(p, ray.clip.xyz) - ray.clip.w > whole.x;
            float best = 1e9f;
            float leaf = -1.0f;
            for (uint k = 0u; k < ray.leafCount; k++) {
                const float d = node_distance(leaves[k], p, P);
                const float score = cap ? d : abs(d);
                if (score < best) {
                    best = score;
                    leaf = float(leaves[k]);
                }
            }
            out[0] = float4(1.0f, t, leaf, whole.y);
        }
        """
}
