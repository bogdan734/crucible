/// Metal source of the D3Q19 solver, compiled at run time with the variant chosen by `#define`s.
///
/// Inflow cells are velocity inlets (density from the first interior cell), outflow cells are pressure outlets
/// (density 1, velocity from the last interior cell); both read the previous step from a small double-buffered lane.
///
/// Streaming is Esoteric-Pull (Lehmann 2022): one population buffer, updated in place; on even steps a cell reads its
/// own slot `i+1` and the neighbour's slot `i`, on odd steps the other way round, and writes back to the slots it read.
/// Solid cells are skipped, so populations that enter them come back two steps later: bounce-back without extra work.
enum LBMKernels {
    static let forceGroupSize = 128
    static let maxBodies = 16

    static func source(storage: Storage, collision: Collision, les: Bool, force: Bool, parabolicInflow: Bool) -> String {
        var defines: [String] = [storage == .fp16s ? "FP16S" : "FP32"]
        if collision == .trt { defines.append("TRT") }
        if les { defines.append("LES") }
        if force { defines.append("FORCE") }
        if parabolicInflow { defines.append("PARABOLIC") }
        return defines.map { "#define \($0) 1\n" }.joined() + body
    }

    private static let body = """
        #include <metal_stdlib>
        using namespace metal;

        #define TYPE_MASK 3u
        #define TYPE_FLUID 0u
        #define TYPE_SOLID 1u
        #define TYPE_INFLOW 2u
        #define TYPE_OUTFLOW 3u
        #define MOVING_NEIGHBOR 16u
        #define FORCE_GROUP 128u
        #define MAX_BODIES 16u

        constant float W[19] = {
            1.0f/3.0f,
            1.0f/18.0f, 1.0f/18.0f, 1.0f/18.0f, 1.0f/18.0f, 1.0f/18.0f, 1.0f/18.0f,
            1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f,
            1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f, 1.0f/36.0f };
        constant float CX[19] = { 0, 1,-1, 0, 0, 0, 0, 1,-1, 1,-1, 0, 0, 1,-1, 1,-1, 0, 0 };
        constant float CY[19] = { 0, 0, 0, 1,-1, 0, 0, 1,-1, 0, 0, 1,-1,-1, 1, 0, 0, 1,-1 };
        constant float CZ[19] = { 0, 0, 0, 0, 0, 1,-1, 0, 0, 1,-1, 1,-1, 0, 0,-1, 1,-1, 1 };

        struct Params {
            uint nx; uint ny; uint nz; uint parity;
            uint cells; float omega; float smagorinsky; float sponge;
            float4 force;
            float4 inflow;
        };

        struct Body { float4 velocity; float4 angular; float4 center; };

        #ifdef FP16S
        typedef half fstore;
        inline float load_f(const device fstore* f, uint slot, uint cell, ulong N) {
            return float(f[ulong(slot) * N + cell]) * 3.0517578125e-5f + W[slot];
        }
        inline void store_f(device fstore* f, uint slot, uint cell, ulong N, float v) {
            f[ulong(slot) * N + cell] = half((v - W[slot]) * 32768.0f);
        }
        #else
        typedef float fstore;
        inline float load_f(const device fstore* f, uint slot, uint cell, ulong N) {
            return f[ulong(slot) * N + cell] + W[slot];
        }
        inline void store_f(device fstore* f, uint slot, uint cell, ulong N, float v) {
            f[ulong(slot) * N + cell] = v - W[slot];
        }
        #endif

        inline void neighbors(uint3 g, constant Params& p, thread uint* j) {
            const uint x0 = g.x;
            const uint xp = g.x + 1u == p.nx ? 0u : g.x + 1u;
            const uint xm = g.x == 0u ? p.nx - 1u : g.x - 1u;
            const uint y0 = g.y * p.nx;
            const uint yp = (g.y + 1u == p.ny ? 0u : g.y + 1u) * p.nx;
            const uint ym = (g.y == 0u ? p.ny - 1u : g.y - 1u) * p.nx;
            const uint plane = p.nx * p.ny;
            const uint z0 = g.z * plane;
            const uint zp = (g.z + 1u == p.nz ? 0u : g.z + 1u) * plane;
            const uint zm = (g.z == 0u ? p.nz - 1u : g.z - 1u) * plane;
            j[0] = x0 + y0 + z0;
            j[1] = xp + y0 + z0; j[2] = xm + y0 + z0;
            j[3] = x0 + yp + z0; j[4] = x0 + ym + z0;
            j[5] = x0 + y0 + zp; j[6] = x0 + y0 + zm;
            j[7] = xp + yp + z0; j[8] = xm + ym + z0;
            j[9] = xp + y0 + zp; j[10] = xm + y0 + zm;
            j[11] = x0 + yp + zp; j[12] = x0 + ym + zm;
            j[13] = xp + ym + z0; j[14] = xm + yp + z0;
            j[15] = xp + y0 + zm; j[16] = xm + y0 + zp;
            j[17] = x0 + yp + zm; j[18] = x0 + ym + zp;
        }

        inline uint3 coordinates(uint n, constant Params& p) {
            return uint3(n % p.nx, (n / p.nx) % p.ny, n / (p.nx * p.ny));
        }

        inline void load_all(const device fstore* f, uint n, thread const uint* j, bool odd, ulong N, thread float* fh) {
            fh[0] = load_f(f, 0u, n, N);
            for (uint i = 1u; i < 19u; i += 2u) {
                fh[i] = load_f(f, odd ? i : i + 1u, n, N);
                fh[i + 1u] = load_f(f, odd ? i + 1u : i, j[i], N);
            }
        }

        inline void store_all(device fstore* f, uint n, thread const uint* j, bool odd, ulong N, thread const float* fh) {
            store_f(f, 0u, n, N, fh[0]);
            for (uint i = 1u; i < 19u; i += 2u) {
                store_f(f, odd ? i + 1u : i, j[i], N, fh[i]);
                store_f(f, odd ? i : i + 1u, n, N, fh[i + 1u]);
            }
        }

        inline float3 wall_velocity(uint s, const device uchar* body, constant Body* bodies, constant Params& p) {
            const Body b = bodies[body[s]];
            const float3 position = float3(coordinates(s, p));
            return b.velocity.xyz + cross(b.angular.xyz, position - b.center.xyz);
        }

        /// Populations arriving from a moving wall pick up its momentum (Ladd).
        inline void apply_moving_walls(thread float* fh, thread const uint* j, const device uchar* flags,
                                       const device uchar* body, constant Body* bodies, constant Params& p) {
            for (uint i = 1u; i < 19u; i++) {
                const uint source = j[(i & 1u) ? i + 1u : i - 1u];
                if ((flags[source] & TYPE_MASK) != TYPE_SOLID) continue;
                const float3 uw = wall_velocity(source, body, bodies, p);
                fh[i] += 6.0f * W[i] * (CX[i] * uw.x + CY[i] * uw.y + CZ[i] * uw.z);
            }
        }

        inline void equilibrium(float rho, float3 u, thread float* feq) {
            const float uu = 1.5f * dot(u, u);
            for (uint i = 0u; i < 19u; i++) {
                const float cu = 3.0f * (CX[i] * u.x + CY[i] * u.y + CZ[i] * u.z);
                feq[i] = W[i] * rho * (1.0f + cu + 0.5f * cu * cu - uu);
            }
        }

        inline void moments(thread const float* fh, thread float& rho, thread float3& momentum) {
            rho = 0.0f;
            momentum = float3(0.0f);
            for (uint i = 0u; i < 19u; i++) {
                rho += fh[i];
                momentum += fh[i] * float3(CX[i], CY[i], CZ[i]);
            }
        }

        inline float3 velocity(float rho, float3 momentum, constant Params& p) {
        #ifdef FORCE
            return (momentum + 0.5f * p.force.xyz) / rho;
        #else
            return momentum / rho;
        #endif
        }

        /// Relaxation rate with the sponge: within `p.sponge` cells of the inlet or outlet plane the viscosity rises
        /// smoothly towards tau = 0.8, which damps waves without touching a uniform stream.
        inline float base_omega(uint x, constant Params& p) {
            if (p.sponge <= 0.0f) return p.omega;
            const float d = min(float(x), float(p.nx - 1u - x));
            const float tau = 1.0f / p.omega;
            if (d >= p.sponge || tau >= 0.8f) return p.omega;
            const float s = 1.0f - d / p.sponge;
            return 1.0f / (tau + (0.8f - tau) * s * s);
        }

        inline void collide(thread float* fh, float rho, float3 u, float omega, constant Params& p) {
            float feq[19];
            equilibrium(rho, u, feq);
        #ifdef LES
            float pxx = 0.0f, pyy = 0.0f, pzz = 0.0f, pxy = 0.0f, pxz = 0.0f, pyz = 0.0f;
            for (uint i = 1u; i < 19u; i++) {
                const float d = fh[i] - feq[i];
                pxx += CX[i] * CX[i] * d; pyy += CY[i] * CY[i] * d; pzz += CZ[i] * CZ[i] * d;
                pxy += CX[i] * CY[i] * d; pxz += CX[i] * CZ[i] * d; pyz += CY[i] * CZ[i] * d;
            }
            const float q = pxx * pxx + pyy * pyy + pzz * pzz + 2.0f * (pxy * pxy + pxz * pxz + pyz * pyz);
            const float tau0 = 1.0f / omega;
            omega = 2.0f / (tau0 + sqrt(tau0 * tau0 + p.smagorinsky * sqrt(q) / rho));
        #endif
            float s[19];
            for (uint i = 0u; i < 19u; i++) {
        #ifdef FORCE
                const float3 c = float3(CX[i], CY[i], CZ[i]);
                s[i] = W[i] * dot(3.0f * (c - u) + 9.0f * dot(c, u) * c, p.force.xyz);
        #else
                s[i] = 0.0f;
        #endif
            }
        #ifdef TRT
            const float omegaMinus = 1.0f / (0.5f + 0.1875f / (1.0f / omega - 0.5f));
            fh[0] = fh[0] - omega * (fh[0] - feq[0]) + (1.0f - 0.5f * omega) * s[0];
            for (uint i = 1u; i < 19u; i += 2u) {
                const uint o = i + 1u;
                const float plus = 0.5f * (fh[i] + fh[o]) - 0.5f * (feq[i] + feq[o]);
                const float minus = 0.5f * (fh[i] - fh[o]) - 0.5f * (feq[i] - feq[o]);
                const float sPlus = (1.0f - 0.5f * omega) * 0.5f * (s[i] + s[o]);
                const float sMinus = (1.0f - 0.5f * omegaMinus) * 0.5f * (s[i] - s[o]);
                const float a = fh[i] - omega * plus - omegaMinus * minus + sPlus + sMinus;
                const float b = fh[o] - omega * plus + omegaMinus * minus + sPlus - sMinus;
                fh[i] = a;
                fh[o] = b;
            }
        #else
            for (uint i = 0u; i < 19u; i++) {
                fh[i] = fh[i] - omega * (fh[i] - feq[i]) + (1.0f - 0.5f * omega) * s[i];
            }
        #endif
        }

        kernel void stream_collide(device fstore* f [[buffer(0)]], const device uchar* flags [[buffer(1)]],
                                   const device uchar* body [[buffer(2)]], constant Params& p [[buffer(3)]],
                                   constant Body* bodies [[buffer(4)]], device float4* lanes [[buffer(5)]],
                                   uint3 g [[thread_position_in_grid]]) {
            if (g.x >= p.nx || g.y >= p.ny || g.z >= p.nz) return;
            const uint n = g.x + p.nx * (g.y + p.ny * g.z);
            const uint flag = flags[n];
            const uint type = flag & TYPE_MASK;
            if (type == TYPE_SOLID) return;
            const ulong N = p.cells;
            const bool odd = p.parity != 0u;
            uint j[19];
            neighbors(g, p, j);
            float fh[19];
            load_all(f, n, j, odd, N, fh);
            if (flag & MOVING_NEIGHBOR) apply_moving_walls(fh, j, flags, body, bodies, p);

            // Boundary lanes, double-buffered by parity: [parity][0 = next to inflow, 1 = next to outflow][y + ny z].
            const uint plane = p.ny * p.nz;
            const uint slot = g.y + p.ny * g.z;
            const uint written = (odd ? 1u : 0u) * 2u * plane;
            const uint previous = (odd ? 0u : 1u) * 2u * plane;
            if (type == TYPE_INFLOW) {
                // Velocity inlet: the velocity is given, the density follows the first interior cell.
                const float rhoIn = lanes[previous + slot].w;
        #ifdef PARABOLIC
                const float h = float(p.ny) - 2.0f;
                const float y = float(g.y) - 0.5f;
                equilibrium(rhoIn, float3(4.0f * p.inflow.w * y * (h - y) / (h * h), 0.0f, 0.0f), fh);
        #else
                equilibrium(rhoIn, p.inflow.xyz, fh);
        #endif
            } else if (type == TYPE_OUTFLOW) {
                // Pressure outlet: density 1, the velocity follows the last interior cell.
                equilibrium(1.0f, lanes[previous + plane + slot].xyz, fh);
            } else {
                float rho;
                float3 momentum;
                moments(fh, rho, momentum);
                const float3 u = velocity(rho, momentum, p);
                if (g.x == 1u) lanes[written + slot] = float4(u, rho);
                if (g.x + 2u == p.nx) lanes[written + plane + slot] = float4(u, rho);
                collide(fh, rho, u, base_omega(g.x, p), p);
            }
            store_all(f, n, j, odd, N, fh);
        }

        /// Writes equilibrium populations as if they came out of a collision at step -1, so step 0 streams them.
        kernel void initialize(device fstore* f [[buffer(0)]], const device uchar* flags [[buffer(1)]],
                               constant Params& p [[buffer(3)]], const device float4* field [[buffer(6)]],
                               constant uint& useField [[buffer(7)]], uint3 g [[thread_position_in_grid]]) {
            if (g.x >= p.nx || g.y >= p.ny || g.z >= p.nz) return;
            const uint n = g.x + p.nx * (g.y + p.ny * g.z);
            float rho = 1.0f;
            float3 u = (flags[n] & TYPE_MASK) == TYPE_SOLID ? float3(0.0f) : p.inflow.xyz;
            if (useField != 0u) {
                rho = field[n].x;
                u = field[n].yzw;
            }
            uint j[19];
            neighbors(g, p, j);
            float fh[19];
            equilibrium(rho, u, fh);
            store_all(f, n, j, true, ulong(p.cells), fh);
        }

        kernel void snapshot(const device fstore* f [[buffer(0)]], const device uchar* flags [[buffer(1)]],
                             const device uchar* body [[buffer(2)]], constant Params& p [[buffer(3)]],
                             constant Body* bodies [[buffer(4)]], device float4* out [[buffer(5)]],
                             constant uint& stride [[buffer(6)]], uint3 g [[thread_position_in_grid]]) {
            const uint3 c = g * stride;
            if (c.x >= p.nx || c.y >= p.ny || c.z >= p.nz) return;
            const uint ox = (p.nx + stride - 1u) / stride;
            const uint oy = (p.ny + stride - 1u) / stride;
            const uint index = g.x + ox * (g.y + oy * g.z);
            const uint n = c.x + p.nx * (c.y + p.ny * c.z);
            const uint flag = flags[n];
            if ((flag & TYPE_MASK) == TYPE_SOLID) {
                out[index] = float4(0.0f);
                return;
            }
            uint j[19];
            neighbors(c, p, j);
            float fh[19];
            load_all(f, n, j, p.parity != 0u, ulong(p.cells), fh);
            if (flag & MOVING_NEIGHBOR) apply_moving_walls(fh, j, flags, body, bodies, p);
            float rho;
            float3 momentum;
            moments(fh, rho, momentum);
            out[index] = float4(velocity(rho, momentum, p), rho);
        }

        /// Momentum exchange on the solid cells next to fluid, summed per body and threadgroup in a fixed order.
        kernel void wall_forces(const device fstore* f [[buffer(0)]], const device uchar* flags [[buffer(1)]],
                                const device uchar* body [[buffer(2)]], constant Params& p [[buffer(3)]],
                                constant Body* bodies [[buffer(4)]], const device uint* surface [[buffer(5)]],
                                device float4* partials [[buffer(6)]], constant uint& count [[buffer(7)]],
                                uint t [[thread_position_in_grid]], uint l [[thread_position_in_threadgroup]],
                                uint group [[threadgroup_position_in_grid]]) {
            threadgroup float4 forces[FORCE_GROUP];
            threadgroup float4 torques[FORCE_GROUP];
            float3 force = float3(0.0f);
            float3 torque = float3(0.0f);
            uint id = 0u;
            if (t < count) {
                const uint s = surface[t];
                id = body[s];
                const uint3 c = coordinates(s, p);
                uint j[19];
                neighbors(c, p, j);
                float fh[19];
                load_all(f, s, j, p.parity != 0u, ulong(p.cells), fh);
                const float3 uw = wall_velocity(s, body, bodies, p);
                for (uint i = 1u; i < 19u; i++) {
                    const uint source = j[(i & 1u) ? i + 1u : i - 1u];
                    if ((flags[source] & TYPE_MASK) == TYPE_SOLID) continue;
                    const float3 e = float3(CX[i], CY[i], CZ[i]);
                    force += e * (2.0f * fh[i] - 6.0f * W[i] * dot(e, uw));
                }
                torque = cross(float3(c) - bodies[id].center.xyz, force);
            }
            forces[l] = float4(force, float(id));
            torques[l] = float4(torque, 0.0f);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (l == 0u) {
                float3 sumF[MAX_BODIES];
                float3 sumT[MAX_BODIES];
                for (uint b = 0u; b < MAX_BODIES; b++) { sumF[b] = float3(0.0f); sumT[b] = float3(0.0f); }
                for (uint k = 0u; k < FORCE_GROUP; k++) {
                    const uint b = uint(forces[k].w);
                    sumF[b] += forces[k].xyz;
                    sumT[b] += torques[k].xyz;
                }
                for (uint b = 0u; b < MAX_BODIES; b++) {
                    partials[(group * MAX_BODIES + b) * 2u] = float4(sumF[b], 0.0f);
                    partials[(group * MAX_BODIES + b) * 2u + 1u] = float4(sumT[b], 0.0f);
                }
            }
        }
        """
}
