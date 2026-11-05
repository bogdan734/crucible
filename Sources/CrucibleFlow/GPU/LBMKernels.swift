/// Metal source of the D3Q19 solver, compiled at run time with the variant chosen by `#define`s.
///
/// Inflow cells are velocity inlets (density from the first interior cell), outflow cells are pressure outlets
/// (density 1, velocity from the last interior cell); both read the previous step from a small double-buffered lane.
///
/// Streaming is Esoteric-Pull (Lehmann 2022): one population buffer, updated in place; on even steps a cell reads its
/// own slot `i+1` and the neighbour's slot `i`, on odd steps the other way round, and writes back to the slots it read.
/// Solid cells are skipped. Walls are handled by a pass over wall links after each step: it writes the population
/// a fluid cell will receive from the wall into the slot that cell reads next, interpolated by Bouzidi, Firdaouss and
/// Lallemand (2001) from where the wall cuts the link. Left alone, Esoteric-Pull would return it two steps late.
///
/// Populations are stored and computed as f - w, density as rho - 1 (Lehmann's DDF shifting): the numbers stay
/// small, so FP32 rounding no longer adds up to a drift of mass where the flow changes.
enum LBMKernels {
    static let forceGroupSize = 128
    static let maxBodies = 16

    static func source(
        storage: Storage, collision: Collision, les: Bool, force: Bool, parabolicInflow: Bool, wallModel: Bool
    ) -> String {
        var defines: [String] = [storage == .fp16s ? "FP16S" : "FP32"]
        if collision == .trt { defines.append("TRT") }
        if collision == .regularized { defines.append("REGULARIZED") }
        if les { defines.append("LES") }
        if force { defines.append("FORCE") }
        if parabolicInflow { defines.append("PARABOLIC") }
        if wallModel { defines.append("WALL_MODEL") }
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
        #define UNCOVERED 32u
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
        constant uint OPPOSITE[19] = { 0, 2, 1, 4, 3, 6, 5, 8, 7, 10, 9, 12, 11, 14, 13, 16, 15, 18, 17 };

        struct Params {
            uint nx; uint ny; uint nz; uint parity;
            uint cells; float omega; float smagorinsky; float sponge;
            float4 force;
            float4 inflow;
            /// Kinematic viscosity of the fluid without the turbulence model or the sponge.
            float nu;
        };

        struct Body { float4 velocity; float4 angular; float4 center; };

        /// A fluid cell next to a wall: the direction from the cell into the wall, the body the wall belongs to and the
        /// fraction q of the link at which the wall cuts it.
        struct WallLink { uint cell; uchar direction; uchar body; half q; };

        /// Where a population sits in memory: slot and cell.
        struct Slot { uint slot; uint cell; };

        #ifdef FP16S
        typedef half fstore;
        inline float load_f(const device fstore* f, uint slot, uint cell, ulong N) {
            return float(f[ulong(slot) * N + cell]) * 3.0517578125e-5f;
        }
        inline void store_f(device fstore* f, uint slot, uint cell, ulong N, float v) {
            f[ulong(slot) * N + cell] = half(v * 32768.0f);
        }
        #else
        typedef float fstore;
        inline float load_f(const device fstore* f, uint slot, uint cell, ulong N) { return f[ulong(slot) * N + cell]; }
        inline void store_f(device fstore* f, uint slot, uint cell, ulong N, float v) { f[ulong(slot) * N + cell] = v; }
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

        /// Where a step of the given parity reads population e of cell n (as in `load_all`).
        inline Slot slot_in(uint n, thread const uint* j, uint e, bool odd) {
            if (e == 0u) return Slot{0u, n};
            if (e & 1u) return Slot{odd ? e : e + 1u, n};
            return Slot{odd ? e : e - 1u, j[e - 1u]};
        }

        /// Where a step of the given parity writes population e of cell n after the collision (as in `store_all`).
        inline Slot slot_out(uint n, thread const uint* j, uint e, bool odd) {
            if (e == 0u) return Slot{0u, n};
            if (e & 1u) return Slot{odd ? e + 1u : e, j[e]};
            return Slot{odd ? e - 1u : e, n};
        }

        inline float load_slot(const device fstore* f, Slot s, ulong N) { return load_f(f, s.slot, s.cell, N); }

        /// The wall's velocity where it cuts the link, in lattice units.
        inline float3 link_wall_velocity(WallLink link, constant Body* bodies, constant Params& p) {
            const Body b = bodies[link.body];
            const float3 e = float3(CX[link.direction], CY[link.direction], CZ[link.direction]);
            const float3 wall = float3(coordinates(link.cell, p)) + float(link.q) * e;
            return b.velocity.xyz + cross(b.angular.xyz, wall - b.center.xyz);
        }

        /// Equilibrium minus w, from rho - 1.
        inline void equilibrium(float rho1, float3 u, thread float* feq) {
            const float uu = 1.5f * dot(u, u);
            for (uint i = 0u; i < 19u; i++) {
                const float cu = 3.0f * (CX[i] * u.x + CY[i] * u.y + CZ[i] * u.z);
                feq[i] = W[i] * (rho1 + (1.0f + rho1) * (cu + 0.5f * cu * cu - uu));
            }
        }

        /// rho - 1 and momentum of shifted populations (the weights carry density 1 and no momentum).
        inline void moments(thread const float* fh, thread float& rho1, thread float3& momentum) {
            rho1 = 0.0f;
            momentum = float3(0.0f);
            for (uint i = 0u; i < 19u; i++) {
                rho1 += fh[i];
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

        inline void collide(thread float* fh, float rho1, float3 u, float omega, constant Params& p) {
            float feq[19];
            equilibrium(rho1, u, feq);
        #if defined(LES) || defined(REGULARIZED)
            // Second moment of the non-equilibrium part, with half the force's share (u F + F u) / 2 as in Guo's
            // velocity: without it the regularized collision drops (1 - omega) F / 2 of momentum every step.
            float pxx = 0.0f, pyy = 0.0f, pzz = 0.0f, pxy = 0.0f, pxz = 0.0f, pyz = 0.0f;
            for (uint i = 1u; i < 19u; i++) {
                const float d = fh[i] - feq[i];
                pxx += CX[i] * CX[i] * d; pyy += CY[i] * CY[i] * d; pzz += CZ[i] * CZ[i] * d;
                pxy += CX[i] * CY[i] * d; pxz += CX[i] * CZ[i] * d; pyz += CY[i] * CZ[i] * d;
            }
        #ifdef FORCE
            const float3 F = p.force.xyz;
            pxx += u.x * F.x; pyy += u.y * F.y; pzz += u.z * F.z;
            pxy += 0.5f * (u.x * F.y + u.y * F.x); pxz += 0.5f * (u.x * F.z + u.z * F.x); pyz += 0.5f * (u.y * F.z + u.z * F.y);
        #endif
        #endif
        #ifdef LES
            const float q = pxx * pxx + pyy * pyy + pzz * pzz + 2.0f * (pxy * pxy + pxz * pxz + pyz * pyz);
            const float tau0 = 1.0f / omega;
            omega = 2.0f / (tau0 + sqrt(tau0 * tau0 + p.smagorinsky * sqrt(q) / (1.0f + rho1)));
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
        #if defined(REGULARIZED)
            // f = f_eq + (1 - omega) 9/2 w_i Q_i : Pi + s_i / 2, Q_i = c_i c_i - I/3: only the part of the
            // non-equilibrium that carries stress survives the collision. This is Guo's forcing written around
            // f - f_eq + s / 2, whose mass and momentum are zero, so the projection loses neither.
            // Recursively (Malaspinas 2015), the third-order moments D3Q19 carries are kept too: rebuilt from the
            // stress, a_abc = u_a Pi_bc + u_b Pi_ac + u_c Pi_ab, and rho u_a u_b u_c in the equilibrium. On D3Q19
            // H_xxx and H_xyz vanish and the rest come as pairs H_aab +- H_bcc, orthogonal with norms 2/27 and 2/9
            // (so 1 / (2 c_s^6) = 13.5 and 1 / (6 c_s^6) = 4.5). With the stress alone the nose of the Ahmed body
            // blew up at work fidelity once the walls slid.
            const float trace = (pxx + pyy + pzz) / 3.0f;
            const float rho = 1.0f + rho1;
            // Pairs (xxy, yzz), (xzz, xyy), (yyz, xxz): sums and differences of the two coefficients.
            const float axxy = 2.0f * u.x * pxy + u.y * pxx, ayzz = u.y * pzz + 2.0f * u.z * pyz;
            const float axzz = u.x * pzz + 2.0f * u.z * pxz, axyy = u.x * pyy + 2.0f * u.y * pxy;
            const float ayyz = 2.0f * u.y * pyz + u.z * pyy, axxz = 2.0f * u.x * pxz + u.z * pxx;
            const float3 plus = float3(axxy + ayzz, axzz + axyy, ayyz + axxz);
            const float3 minus = float3(axxy - ayzz, axzz - axyy, ayyz - axxz);
            const float3 eplus = rho * float3(u.y * (u.x * u.x + u.z * u.z), u.x * (u.z * u.z + u.y * u.y), u.z * (u.y * u.y + u.x * u.x));
            const float3 eminus = rho * float3(u.y * (u.x * u.x - u.z * u.z), u.x * (u.z * u.z - u.y * u.y), u.z * (u.y * u.y - u.x * u.x));
            for (uint i = 0u; i < 19u; i++) {
                const float cx = CX[i], cy = CY[i], cz = CZ[i];
                const float qpi = cx * cx * pxx + cy * cy * pyy + cz * cz * pzz
                    + 2.0f * (cx * cy * pxy + cx * cz * pxz + cy * cz * pyz) - trace;
                const float3 hplus = float3(cy * (cx * cx + cz * cz), cx * (cz * cz + cy * cy), cz * (cy * cy + cx * cx))
                    - float3(cy, cx, cz) * (2.0f / 3.0f);
                const float3 hminus = float3(cy * (cx * cx - cz * cz), cx * (cz * cz - cy * cy), cz * (cy * cy - cx * cx));
                const float third = 13.5f * dot(hplus, plus) + 4.5f * dot(hminus, minus);
                const float thirdEquilibrium = 13.5f * dot(hplus, eplus) + 4.5f * dot(hminus, eminus);
                fh[i] = feq[i] + W[i] * thirdEquilibrium + (1.0f - omega) * W[i] * (4.5f * qpi + third) + 0.5f * s[i];
            }
        #elif defined(TRT)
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
                equilibrium(rhoIn - 1.0f, float3(4.0f * p.inflow.w * y * (h - y) / (h * h), 0.0f, 0.0f), fh);
        #else
                equilibrium(rhoIn - 1.0f, p.inflow.xyz, fh);
        #endif
            } else if (type == TYPE_OUTFLOW) {
                // Pressure outlet: density 1, the velocity follows the last interior cell.
                equilibrium(0.0f, lanes[previous + plane + slot].xyz, fh);
            } else {
                float rho1;
                float3 momentum;
                moments(fh, rho1, momentum);
                const float3 u = velocity(1.0f + rho1, momentum, p);
                if (g.x == 1u) lanes[written + slot] = float4(u, 1.0f + rho1);
                if (g.x + 2u == p.nx) lanes[written + plane + slot] = float4(u, 1.0f + rho1);
                collide(fh, rho1, u, base_omega(g.x, p), p);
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
            equilibrium(rho - 1.0f, u, fh);
            store_all(f, n, j, true, ulong(p.cells), fh);
        }

        /// Cells that were walls and are fluid now: equilibrium at rest, written as the output of step `p.parity`.
        kernel void refill(device fstore* f [[buffer(0)]], device uchar* flags [[buffer(1)]], constant Params& p [[buffer(3)]],
                           uint3 g [[thread_position_in_grid]]) {
            if (g.x >= p.nx || g.y >= p.ny || g.z >= p.nz) return;
            const uint n = g.x + p.nx * (g.y + p.ny * g.z);
            if ((flags[n] & UNCOVERED) == 0u) return;
            flags[n] = uchar(flags[n] & ~UNCOVERED);
            uint j[19];
            neighbors(g, p, j);
            float feq[19];
            equilibrium(0.0f, float3(0.0f), feq);
            store_all(f, n, j, p.parity != 0u, ulong(p.cells), feq);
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
            float rho1;
            float3 momentum;
            moments(fh, rho1, momentum);
            out[index] = float4(velocity(1.0f + rho1, momentum, p), 1.0f + rho1);
        }

        #ifdef WALL_MODEL
        /// u+ of a cell where y+ u+ = re = y U / nu, by Spalding's law of the wall (1961; kappa 0.41, B 5.2) and
        /// Newton's method from above: both sqrt(re) and ln(1 + re e^(kappa B)) / kappa bound the root from above,
        /// and y+ u+ is convex in u+.
        inline float spalding_uplus(float re) {
            const float kappa = 0.41f;
            const float c = 0.118535f;
            float up = min(sqrt(re), log(1.0f + re / c) / kappa);
            for (int k = 0; k < 8; k++) {
                const float x = kappa * up;
                const float ex = exp(x);
                const float yplus = up + c * (ex - 1.0f - x - 0.5f * x * x - x * x * x / 6.0f);
                const float slope = 1.0f + c * kappa * (ex - 1.0f - x - 0.5f * x * x);
                up = max(up - (up * yplus - re) / (yplus + up * slope), 1e-6f);
            }
            return up;
        }

        /// The cell's speed along its walls, the direction of that velocity, and the momentum along it the cell may hand
        /// the walls in a step by the law of the wall.
        struct WallLaw { float3 along; float speed; float momentum; };

        /// The law of the wall for cell n: its speed along the walls at its distance y gives u_tau by Spalding's law,
        /// and the stress rho u_tau^2 acts on the part of the wall the cell's links stand for, 6 sum w |e.n|: links of
        /// direction e cross a plane |e.n| times per unit area, and on D3Q19 6 sum w (e.n)^2 over the half of the
        /// directions facing a plane is 1 for every normal n. `wall` is the normal into the fluid and y in cells.
        inline WallLaw wall_law(const device fstore* f, uint n, thread const uint* j, bool odd, ulong N, float4 wall,
                                const device WallLink* links, uint first, uint last, constant Body* bodies,
                                constant Params& p) {
            float rho = 1.0f;
            float3 momentum = float3(0.0f);
            for (uint e = 0u; e < 19u; e++) {
                const float fe = load_slot(f, slot_out(n, j, e, !odd), N);
                rho += fe;
                momentum += fe * float3(CX[e], CY[e], CZ[e]);
            }
        #ifdef FORCE
            // After the collision the force has added all of F; the velocity of the step counts half of it.
            momentum -= 0.5f * p.force.xyz;
        #endif
            float3 wallVelocity = float3(0.0f);
            float weight = 0.0f;
            float area = 0.0f;
            for (uint k = first; k < last; k++) {
                const uint d = links[k].direction;
                wallVelocity += W[d] * link_wall_velocity(links[k], bodies, p);
                weight += W[d];
                area += 6.0f * W[d] * abs(CX[d] * wall.x + CY[d] * wall.y + CZ[d] * wall.z);
            }
            const float3 relative = momentum / rho - wallVelocity / weight;
            const float3 along = relative - dot(relative, wall.xyz) * wall.xyz;
            const float speed = length(along);
            if (!(speed > 1e-9f)) return WallLaw{float3(0.0f), 0.0f, 0.0f};
            const float utau = speed / spalding_uplus(wall.w * speed / p.nu);
            return WallLaw{along / speed, speed, rho * utau * utau * area};
        }
        #endif

        /// After a step, before the next one of parity `p.parity`: the populations a wall-adjacent cell will receive
        /// from its walls, one thread per cell over its links (contiguous, `starts[t] ..< starts[t + 1]`).
        /// Per link: A = what the cell sent into the wall, C = what it sent away from it, B = what arrives along the
        /// link from the cell behind; q < 1/2 interpolates A and B, q >= 1/2 interpolates A and C (Bouzidi et al.).
        /// A moving wall adds Ladd's momentum (divided by 2q in the second case); what that adds to the cell's mass in
        /// all is taken back evenly from the moving walls' links, so a wedge between a moving wall and another wall
        /// cannot fill up with mass, and a still wall next to it feels none of it.
        /// With the wall model the walls of the cell also slide along themselves, all as one, at the speed that makes
        /// the momentum the links hand the walls in this step (as `link_forces` counts it) the law of the wall's along
        /// the cell's flow and nothing across it (`wall_law`; Han, Ooka and Kikumoto 2021 on plane walls). All links
        /// then count as moving. Sliding by the gradient the stress needs instead, the bounce-back pinned the profile
        /// between the first two cells to the slide and left the friction to whatever balanced: the channel at
        /// Re_tau 2000 ran at two thirds of Dean's speed.
        /// Reads and writes different slots, so it may run twice.
        kernel void wall_links(device fstore* f [[buffer(0)]], const device uchar* flags [[buffer(1)]],
                               constant Params& p [[buffer(3)]], constant Body* bodies [[buffer(4)]],
                               const device WallLink* links [[buffer(6)]], const device uint* starts [[buffer(7)]],
                               constant uint& cellCount [[buffer(8)]], const device float4* walls [[buffer(9)]],
                               uint t [[thread_position_in_grid]]) {
            if (t >= cellCount) return;
            const uint first = starts[t];
            const uint last = starts[t + 1u];
            const uint n = links[first].cell;
            const ulong N = p.cells;
            const bool odd = p.parity != 0u;
            uint j[19];
            neighbors(coordinates(n, p), p, j);
        #ifdef WALL_MODEL
            const WallLaw law = wall_law(f, n, j, odd, N, walls[t], links, first, last, bodies, p);
            const bool slides = law.speed > 0.0f;
            const float3 along = law.along;
            const float3 across = cross(walls[t].xyz, along);
        #else
            const bool slides = false;
        #endif
            // Ladd's mass over the moving links: from the walls' own motion, and per unit of slide.
            float added = 0.0f;
            float3 addedPerSlide = float3(0.0f);
            uint moving = 0u;
            for (uint k = first; k < last; k++) {
                const WallLink link = links[k];
                const float3 uw = link_wall_velocity(link, bodies, p);
                if (!slides && all(uw == 0.0f)) continue;
                const float3 e = float3(CX[link.direction], CY[link.direction], CZ[link.direction]);
                const float gain = float(link.q) >= 0.5f ? 0.5f / float(link.q) : 1.0f;
                added += gain * -6.0f * W[link.direction] * dot(e, uw);
                addedPerSlide += gain * -6.0f * W[link.direction] * e;
                moving++;
            }
            const float share = moving > 0u ? added / float(moving) : 0.0f;
            const float3 sharePerSlide = moving > 0u ? addedPerSlide / float(moving) : float3(0.0f);
            // What each link returns before any slide; with the wall model also the momentum that hands the walls
            // and how it changes per unit of slide along and across the flow.
            float returned[18];
        #ifdef WALL_MODEL
            float3 handed = float3(0.0f), perAlong = float3(0.0f), perAcross = float3(0.0f);
        #endif
            for (uint k = first; k < last; k++) {
                const WallLink link = links[k];
                const uint d = link.direction;
                const uint back = OPPOSITE[d];
                const float a = load_slot(f, slot_out(n, j, d, !odd), N);
                const float3 e = float3(CX[d], CY[d], CZ[d]);
                const float3 uw = link_wall_velocity(link, bodies, p);
                const float ladd = -6.0f * W[d] * dot(e, uw);
                const float q = float(link.q);
                float value;
                if (q >= 0.5f) {
                    const float c = load_slot(f, slot_out(n, j, back, !odd), N);
                    const float inv = 0.5f / q;
                    value = inv * (a + ladd) + (1.0f - inv) * c;
                } else if ((flags[j[back]] & TYPE_MASK) != TYPE_SOLID) {
                    const float b = load_slot(f, slot_in(n, j, d, odd), N);
                    value = 2.0f * q * a + (1.0f - 2.0f * q) * b + ladd;
                } else {
                    value = a + ladd;
                }
                if (slides || any(uw != 0.0f)) value -= share;
                returned[k - first] = value;
        #ifdef WALL_MODEL
                const float3 perSlide = (q >= 0.5f ? 0.5f / q : 1.0f) * -6.0f * W[d] * e - sharePerSlide;
                handed += e * (a + value) - uw * (a - value);
                perAlong += (e + uw) * dot(perSlide, along);
                perAcross += (e + uw) * dot(perSlide, across);
        #endif
            }
            float3 slide = float3(0.0f);
        #ifdef WALL_MODEL
            if (slides) {
                // (handed + s1 perAlong + s2 perAcross) . (along, across) = (law.momentum, 0)
                const float a11 = dot(along, perAlong), a12 = dot(along, perAcross);
                const float a21 = dot(across, perAlong), a22 = dot(across, perAcross);
                const float r1 = law.momentum - dot(along, handed), r2 = -dot(across, handed);
                const float det = a11 * a22 - a12 * a21;
                float2 s = float2(0.0f);
                if (abs(det) > 0.05f * (a11 * a11 + a22 * a22)) {
                    s = float2(r1 * a22 - a12 * r2, a11 * r2 - a21 * r1) / det;
                } else if (abs(a11) > 0.02f) {
                    // Links all in one plane through the normal: the cell can push along that plane only.
                    s = float2(r1 / a11, 0.0f);
                }
                // The walls never outrun the cell nor run against it: where the law would need that, the stress
                // stays between no slip and what moving with the cell leaves. Unbounded, the slide at the edge of
                // the Ahmed body's slant ran to three times the free stream within 500 steps, and look gave NaN.
                s = clamp(s, float2(0.0f, -law.speed), float2(law.speed));
                slide = s.x * along + s.y * across;
            }
        #endif
            for (uint k = first; k < last; k++) {
                const WallLink link = links[k];
                const uint d = link.direction;
                const float q = float(link.q);
                const float3 e = float3(CX[d], CY[d], CZ[d]);
                const float3 perSlide = (q >= 0.5f ? 0.5f / q : 1.0f) * -6.0f * W[d] * e - sharePerSlide;
                const Slot target = slot_in(n, j, OPPOSITE[d], odd);
                store_f(f, target.slot, target.cell, N, returned[k - first] + dot(perSlide, slide));
            }
        }

        /// Momentum exchange over the wall links between steps, with the moving-wall correction of Wen et al. (2014),
        /// counted from the fluid at rest so touching bodies feel no reference pressure; summed per body and
        /// threadgroup in a fixed order.
        kernel void link_forces(const device fstore* f [[buffer(0)]], constant Params& p [[buffer(3)]],
                                constant Body* bodies [[buffer(4)]], const device WallLink* links [[buffer(6)]],
                                constant uint& count [[buffer(7)]], device float4* partials [[buffer(8)]],
                                uint t [[thread_position_in_grid]], uint l [[thread_position_in_threadgroup]],
                                uint group [[threadgroup_position_in_grid]]) {
            threadgroup float4 forces[FORCE_GROUP];
            threadgroup float4 torques[FORCE_GROUP];
            float3 force = float3(0.0f);
            float3 torque = float3(0.0f);
            uint id = 0u;
            if (t < count) {
                const WallLink link = links[t];
                id = link.body;
                const uint d = link.direction;
                const bool odd = p.parity != 0u;
                const ulong N = p.cells;
                uint j[19];
                const uint3 c = coordinates(link.cell, p);
                neighbors(c, p, j);
                const float out = load_slot(f, slot_out(link.cell, j, d, !odd), N);
                const float back = load_slot(f, slot_in(link.cell, j, OPPOSITE[d], odd), N);
                const float3 e = float3(CX[d], CY[d], CZ[d]);
                const float3 uw = link_wall_velocity(link, bodies, p);
                // Against the fluid at rest, which the shifted populations already are: on a closed body the
                // rest part sums to zero, but where bodies touch, faces with no fluid would leave the whole reference
                // pressure 1/3 unbalanced.
                force = e * (out + back) - uw * (out - back);
                torque = cross(float3(c) + float(link.q) * e - bodies[id].center.xyz, force);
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
