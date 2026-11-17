# Terrain, sky and globe in the viewport (T17.6f)

**Question.** How to draw the ground round a site from the Copernicus DEM tiles of T17.6b, the sky for the site's Sun (T17.6e) and,
from far away, the globe, in a viewport that already marches rays through signed distance fields on Metal; interactive on an
M-series Mac, own code, checked without a window.

| Option | What it is | Fit | Cost and risk | Source |
|---|---|---|---|---|
| Mesh LOD: chunked LOD, CDLOD, geometry clipmaps | Triangle grids whose detail falls off with distance, rasterised | A second pipeline beside the SDF pass, depth shared between them | Most code: chunk streaming, cracks between levels, morphing | Ulrich 2002; Strugar 2009; Losasso and Hoppe 2004 (по памяти) |
| Height field ray casting with a maximum mipmap | Each pixel's ray walks a quadtree of cell maxima: a ray above a cell's maximum skips the whole cell | Same full-screen pass as the shapes; the pyramid is the level of detail | Per-pixel traversal cost; exact surface (bilinear between samples) | Tevs, Ihrke, Seidel, I3D 2008 (по памяти) |
| Sphere tracing a height field with a Lipschitz step | March by the height above the ground times a safety factor | Simplest | Overshoots on cliffs or crawls; no exact bound | Quilez, «terrain raymarching» (по памяти) |
| Engines: Cesium Native, osgEarth | Streaming globes with imagery | Not SwiftUI on Metal | Large dependencies, their own data servers | — |
| Sky: Preetham 1999 | Analytic fit of daylight | Cheap | Wrong at sunset, no view from space | Preetham, Shirley, Smits 1999 (по памяти) |
| Sky: single scattering (Nishita 1993) | Integrate Rayleigh and Mie in-scattering along the view ray, light attenuated toward the Sun | Per pixel, works from the ground and from space | Twilight a little dark without multiple scattering | Nishita et al., SIGGRAPH 1993 (по памяти) |
| Sky: Bruneton 2008/2017, Hillaire 2020 | Precomputed tables with multiple scattering | Best looking | Tables, more code; Hillaire's is the production one | [Hillaire 2020](https://diglib.eg.org/handle/10.1111/cgf14050) |

**Recommendation: build.** The height field by ray casting through a maximum mipmap fits the pass the viewport already has and its
pyramid is the level of detail; the sky by single scattering with ozone absorption, Hillaire's coefficients (Rayleigh
5.802, 13.558, 33.1 ×10⁻⁶ m⁻¹ at sea level, scale height 8 km; Mie scattering 3.996 ×10⁻⁶, extinction 4.40 ×10⁻⁶ m⁻¹, scale height
1.2 km, g 0.8; ozone absorption 0.650, 1.881, 0.085 ×10⁻⁶ m⁻¹ in a tent 25 km high and 30 km wide; по памяти, не проверено:
the search found the paper, not its table), the same function giving the limb of the globe from space.

**Worth trying later.** Hillaire's multiple-scattering table if twilight looks too dark; land cover colours when a cover map is
downloaded (only heights are on disk now); a patch that grows with the camera's height.

**Open.** The DEM is above the geoid, the frame above the ellipsoid: a constant offset over a patch, left in (tens of metres).
