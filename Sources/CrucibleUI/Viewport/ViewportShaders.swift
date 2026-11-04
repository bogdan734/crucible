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

        struct MeshVertex { float3 position; float3 normal; };
        struct Instance { float4x4 model; float4x4 normalMatrix; float4 color; };
        struct LineVertex { float3 position; float4 color; };

        struct Varying {
            float4 position [[position]];
            float3 normal;
            float4 color;
        };

        vertex Varying mesh_vertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                   const device MeshVertex* vertices [[buffer(0)]],
                                   const device Instance* instances [[buffer(1)]],
                                   constant Scene& scene [[buffer(2)]]) {
            MeshVertex v = vertices[vertexID];
            Instance instance = instances[instanceID];
            Varying out;
            out.position = scene.viewProjection * (instance.model * float4(v.position, 1.0));
            out.normal = normalize((instance.normalMatrix * float4(v.normal, 0.0)).xyz);
            out.color = instance.color;
            return out;
        }

        fragment float4 mesh_fragment(Varying in [[stage_in]], constant Scene& scene [[buffer(0)]]) {
            float diffuse = max(dot(normalize(in.normal), scene.lightDirection), 0.0);
            float light = scene.ambient + (1.0 - scene.ambient) * diffuse;
            return float4(in.color.rgb * light, in.color.a);
        }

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
