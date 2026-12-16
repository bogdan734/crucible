/// Metal source of the viewport, compiled at run time. Struct layouts match the Swift types in `ViewportRenderer`.
enum ViewportShaders {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Scene {
            float4x4 viewProjection;
            float3 lightDirection;
            float ambient;
        };

        struct LineVertex { float3 position; float4 color; };

        struct Backdrop { float4 top; float4 bottom; };

        struct BackdropVarying {
            float4 position [[position]];
            float height;
        };

        // One triangle over the whole target, the top of the picture at 1 and its bottom at 0.
        vertex BackdropVarying backdrop_vertex(uint vertexID [[vertex_id]]) {
            float2 corner = float2((vertexID << 1) & 2, vertexID & 2);
            BackdropVarying out;
            out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
            out.height = corner.y;
            return out;
        }

        fragment float4 backdrop_fragment(BackdropVarying in [[stage_in]], constant Backdrop& backdrop [[buffer(0)]]) {
            return mix(backdrop.bottom, backdrop.top, clamp(in.height, 0.0, 1.0));
        }

        struct Varying {
            float4 position [[position]];
            float3 normal;
            float4 color;
        };

        vertex Varying line_vertex(uint vertexID [[vertex_id]],
                                   const device LineVertex* vertices [[buffer(0)]],
                                   constant Scene& scene [[buffer(1)]]) {
            LineVertex v = vertices[vertexID];
            Varying out;
            out.position = scene.viewProjection * float4(v.position, 1.0);
            out.normal = float3(0.0, 0.0, 1.0);
            out.color = v.color;
            return out;
        }

        fragment float4 line_fragment(Varying in [[stage_in]]) {
            return in.color;
        }

        struct OverlayVertex { float4 position; float4 color; };

        /// Already in clip space: handles drawn on top of everything.
        vertex Varying overlay_vertex(uint vertexID [[vertex_id]], const device OverlayVertex* vertices [[buffer(0)]]) {
            Varying out;
            out.position = vertices[vertexID].position;
            out.normal = float3(0.0, 0.0, 1.0);
            out.color = vertices[vertexID].color;
            return out;
        }

        struct SliceVertex { float3 position; float2 uv; };
        struct SliceVarying { float4 position [[position]]; float2 uv; };

        vertex SliceVarying slice_vertex(uint vertexID [[vertex_id]],
                                         const device SliceVertex* vertices [[buffer(0)]],
                                         constant Scene& scene [[buffer(1)]]) {
            SliceVertex v = vertices[vertexID];
            SliceVarying out;
            out.position = scene.viewProjection * float4(v.position, 1.0);
            out.uv = v.uv;
            return out;
        }

        fragment float4 slice_fragment(SliceVarying in [[stage_in]], texture2d<float> image [[texture(0)]]) {
            constexpr sampler linear(filter::linear, address::clamp_to_edge);
            return image.sample(linear, in.uv);
        }
        """
}
