/// Metal source that turns a shape program into lattice cells and wall links; appended to `ShapeProgram.source`.
///
/// Links are written in cell order and, within a cell, in direction order, whatever the GPU's scheduling:
/// one pass counts the links of each block of 256 cells, the CPU adds the block counts up, a second pass writes
/// each cell's links at its block's offset plus the links of the cells before it in the block.
enum VoxelKernels {
    static let blockSize = 256
    /// Body number of the floor and ceiling of a tunnel with a road.
    static let roadBody: UInt8 = 15

    static let source = """

        struct VoxelParams {
            uint nx;
            uint ny;
            uint nz;
            uint road;
            /// xyz: centre of cell (0, 0, 0) in metres; w: cell size.
            float4 origin;
        };

        struct VoxelLink { uint cell; uchar direction; uchar body; half q; };

        constant int VX[19] = { 0, 1,-1, 0, 0, 0, 0, 1,-1, 1,-1, 0, 0, 1,-1, 1,-1, 0, 0 };
        constant int VY[19] = { 0, 0, 0, 1,-1, 0, 0, 1,-1, 0, 0, 1,-1,-1, 1, 0, 0, 1,-1 };
        constant int VZ[19] = { 0, 0, 0, 0, 0, 1,-1, 0, 0, 1,-1, 1,-1, 0, 0,-1, 1,-1, 1 };

        inline uint3 voxel_coordinates(uint n, constant VoxelParams& v) {
            return uint3(n % v.nx, (n / v.nx) % v.ny, n / (v.nx * v.ny));
        }

        /// The neighbour of cell g along direction d, wrapping around like the solver.
        inline uint voxel_neighbor(uint3 g, uint d, constant VoxelParams& v) {
            const uint x = uint((int(g.x) + VX[d] + int(v.nx)) % int(v.nx));
            const uint y = uint((int(g.y) + VY[d] + int(v.ny)) % int(v.ny));
            const uint z = uint((int(g.z) + VZ[d] + int(v.nz)) % int(v.nz));
            return x + v.nx * (y + v.ny * z);
        }

        inline float3 voxel_position(uint3 g, constant VoxelParams& v) { return v.origin.xyz + float3(g) * v.origin.w; }

        /// Inflow at x = 0, outflow at the last x, road (body 15) on the first and last z when there is one, then the
        /// shapes: a cell centre inside body b becomes a wall of body b + 1. A wall that turns into fluid is marked 32.
        kernel void voxel_flags(device uchar* flags [[buffer(0)]], device uchar* body [[buffer(1)]],
                                constant VoxelParams& v [[buffer(2)]], const device float* P [[buffer(3)]],
                                uint3 g [[thread_position_in_grid]]) {
            if (g.x >= v.nx || g.y >= v.ny || g.z >= v.nz) return;
            const uint n = g.x + v.nx * (g.y + v.ny * g.z);
            uint type = 0u;
            uint id = 0u;
            if (g.x == 0u) {
                type = 2u;
            } else if (g.x + 1u == v.nx) {
                type = 3u;
            } else if (v.road != 0u && (g.z == 0u || g.z + 1u == v.nz)) {
                type = 1u;
                id = 15u;
            } else {
                const float2 s = scene(voxel_position(g, v), P);
                if (s.x <= 0.0f) {
                    type = 1u;
                    id = uint(s.y) + 1u;
                }
            }
            const bool wasWall = (flags[n] & 3u) == 1u;
            flags[n] = uchar(type | (wasWall && type != 1u ? 32u : 0u));
            body[n] = uchar(id);
        }

        /// A fluid cell with at most two fluid neighbours of eighteen is a sliver shut in between walls, where two bodies
        /// touch or a body meets the road. A moving wall pumps momentum into it with almost nowhere for it to go (a
        /// wheel spinning in its arch blew up at look fidelity), so it becomes a wall of its first wall neighbour.
        /// Decisions go to `slivers` (body + 1) and are applied by `seal_slivers`, so the result does not depend on
        /// the order the GPU runs cells in.
        kernel void find_slivers(const device uchar* flags [[buffer(0)]], const device uchar* body [[buffer(1)]],
                                 constant VoxelParams& v [[buffer(2)]], device uchar* slivers [[buffer(4)]],
                                 uint n [[thread_position_in_grid]]) {
            if (n >= v.nx * v.ny * v.nz) return;
            slivers[n] = 0u;
            if ((flags[n] & 3u) != 0u) return;
            const uint3 g = voxel_coordinates(n, v);
            uint open = 0u;
            uint wall = 255u;
            for (uint d = 1u; d < 19u; d++) {
                const int x = int(g.x) + VX[d];
                if (x < 0 || x >= int(v.nx)) continue;
                const uint m = voxel_neighbor(g, d, v);
                if ((flags[m] & 3u) == 1u) {
                    if (wall == 255u) wall = body[m];
                } else {
                    open++;
                }
            }
            if (open <= 2u && wall != 255u) slivers[n] = uchar(wall + 1u);
        }

        kernel void seal_slivers(device uchar* flags [[buffer(0)]], device uchar* body [[buffer(1)]],
                                 constant VoxelParams& v [[buffer(2)]], const device uchar* slivers [[buffer(4)]],
                                 device atomic_uint* sealed [[buffer(5)]], uint n [[thread_position_in_grid]]) {
            if (n >= v.nx * v.ny * v.nz || slivers[n] == 0u) return;
            flags[n] = uchar((flags[n] & ~3u) | 1u);
            body[n] = uchar(slivers[n] - 1u);
            atomic_fetch_add_explicit(sealed, 1u, memory_order_relaxed);
        }

        inline uint links_at(uint n, const device uchar* flags, constant VoxelParams& v) {
            if ((flags[n] & 3u) != 0u) return 0u;
            const uint3 g = voxel_coordinates(n, v);
            uint count = 0u;
            for (uint d = 1u; d < 19u; d++) {
                if ((flags[voxel_neighbor(g, d, v)] & 3u) == 1u) count++;
            }
            return count;
        }

        /// Per block of 256 cells: how many links (`blocks[2 group]`) and how many cells with links (`blocks[2 group + 1]`).
        kernel void link_count(const device uchar* flags [[buffer(0)]], constant VoxelParams& v [[buffer(2)]],
                               device uint* blocks [[buffer(4)]], uint n [[thread_position_in_grid]],
                               uint local [[thread_index_in_threadgroup]], uint group [[threadgroup_position_in_grid]],
                               uint lane [[thread_index_in_simdgroup]], uint simd [[simdgroup_index_in_threadgroup]]) {
            threadgroup uint sums[8];
            threadgroup uint cells[8];
            const uint count = n < v.nx * v.ny * v.nz ? links_at(n, flags, v) : 0u;
            const uint total = simd_sum(count);
            const uint walled = simd_sum(count > 0u ? 1u : 0u);
            if (lane == 0u) {
                sums[simd] = total;
                cells[simd] = walled;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (local == 0u) {
                uint block = 0u;
                uint blockCells = 0u;
                for (uint k = 0u; k < 8u; k++) {
                    block += sums[k];
                    blockCells += cells[k];
                }
                blocks[2u * group] = block;
                blocks[2u * group + 1u] = blockCells;
            }
        }

        /// Where the wall cuts the link from cell g along d, as a fraction of the link, by bisection on the shapes.
        /// The road lies halfway. If the shapes disagree with the cells there (a sliver thinner than the bisection
        /// can see), the wall is put halfway too.
        inline float link_fraction(uint3 g, uint d, uint wallBody, constant VoxelParams& v, const device float* P) {
            if (wallBody == 15u) return 0.5f;
            const float3 start = voxel_position(g, v);
            const float3 step = float3(float(VX[d]), float(VY[d]), float(VZ[d])) * v.origin.w;
            if (scene(start, P).x <= 0.0f || scene(start + step, P).x > 0.0f) return 0.5f;
            float low = 0.0f;
            float high = 1.0f;
            for (int i = 0; i < 14; i++) {
                const float middle = 0.5f * (low + high);
                if (scene(start + step * middle, P).x > 0.0f) low = middle; else high = middle;
            }
            return clamp(0.5f * (low + high), 1e-3f, 1.0f);
        }

        /// Distance in metres to the nearest wall: the shapes and, with a road, the floor and ceiling planes, which lie
        /// halfway between the first two and the last two rows of cells.
        inline float wall_distance(float3 x, constant VoxelParams& v, const device float* P) {
            float d = scene(x, P).x;
            if (v.road != 0u) {
                const float floorZ = v.origin.z + 0.5f * v.origin.w;
                const float ceilingZ = v.origin.z + (float(v.nz) - 1.5f) * v.origin.w;
                d = min(d, min(x.z - floorZ, ceilingZ - x.z));
            }
            return d;
        }

        /// Unit normal into the fluid and distance to the wall in cells at the centre of cell g, from the gradient
        /// of the wall distance (dividing by its length keeps blended and scaled shapes honest to first order).
        /// Where the gradient is lost, the normal points away from the cell's links and the distance is halfway.
        inline float4 wall_geometry(uint3 g, float3 away, constant VoxelParams& v, const device float* P) {
            const float3 x = voxel_position(g, v);
            const float h = 0.5f * v.origin.w;
            const float3 gradient = float3(
                wall_distance(x + float3(h, 0.0f, 0.0f), v, P) - wall_distance(x - float3(h, 0.0f, 0.0f), v, P),
                wall_distance(x + float3(0.0f, h, 0.0f), v, P) - wall_distance(x - float3(0.0f, h, 0.0f), v, P),
                wall_distance(x + float3(0.0f, 0.0f, h), v, P) - wall_distance(x - float3(0.0f, 0.0f, h), v, P))
                / (2.0f * h);
            const float size = length(gradient);
            if (!(size > 1e-3f) || !isfinite(size)) {
                return float4(length(away) > 0.0f ? normalize(away) : float3(0.0f, 0.0f, 1.0f), 0.5f);
            }
            const float d = wall_distance(x, v, P) / (size * v.origin.w);
            return float4(gradient / size, clamp(d, 1e-3f, 1.75f));
        }

        /// Writes each cell's links from its block's link offset (`offsets[2 group]`), and where its links start among
        /// the cells with links (`offsets[2 group + 1]`), into `starts`; its wall normal and distance into `walls`.
        kernel void link_write(const device uchar* flags [[buffer(0)]], const device uchar* body [[buffer(1)]],
                               constant VoxelParams& v [[buffer(2)]], const device float* P [[buffer(3)]],
                               const device uint* offsets [[buffer(4)]], device VoxelLink* links [[buffer(5)]],
                               device uint* starts [[buffer(6)]], device float4* walls [[buffer(7)]],
                               uint n [[thread_position_in_grid]], uint group [[threadgroup_position_in_grid]],
                               uint lane [[thread_index_in_simdgroup]], uint simd [[simdgroup_index_in_threadgroup]]) {
            threadgroup uint sums[8];
            threadgroup uint cells[8];
            const bool inside = n < v.nx * v.ny * v.nz;
            const uint count = inside ? links_at(n, flags, v) : 0u;
            const uint walled = count > 0u ? 1u : 0u;
            const uint before = simd_prefix_exclusive_sum(count);
            const uint rank = simd_prefix_exclusive_sum(walled);
            const uint total = simd_sum(count);
            const uint totalCells = simd_sum(walled);
            if (lane == 0u) {
                sums[simd] = total;
                cells[simd] = totalCells;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (count == 0u) return;
            uint at = offsets[2u * group] + before;
            uint index = offsets[2u * group + 1u] + rank;
            for (uint k = 0u; k < simd; k++) {
                at += sums[k];
                index += cells[k];
            }
            starts[index] = at;
            const uint3 g = voxel_coordinates(n, v);
            float3 away = float3(0.0f);
            for (uint d = 1u; d < 19u; d++) {
                const uint m = voxel_neighbor(g, d, v);
                if ((flags[m] & 3u) != 1u) continue;
                links[at] = VoxelLink{n, uchar(d), body[m], half(link_fraction(g, d, body[m], v, P))};
                at++;
                away -= (d < 7u ? 2.0f : 1.0f) * float3(float(VX[d]), float(VY[d]), float(VZ[d]));
            }
            walls[index] = wall_geometry(g, away, v, P);
        }
        """
}
