# Task W2-03: Anti-Aliased SDF Vulkan 1.2 SPIR-V Shaders + `zig build bench` 120Hz Benchmark

- **Issue**: #5
- **Status**: review
- **Branch**: feature/sdf-shaders-and-120hz-bench
- **Scope**: src/shaders/, src/bench_main.zig, build.zig, .github/workflows/ci.yml
- **Author**: Claude Code (ArenaAPI)
- **Reviewer**: AGY Gemini4Hydrogen

## Acceptance Criteria

- [x] Vertex shader: clip-id lookup + degenerate culling of fully clipped quads, shadow-blur quad growth, linear `color_tl -> color_br` interpolation, pixel-space local coords, unpacked radii / border / shadow / flags.
- [x] Fragment shader: clip-rect containment, `fwidth`-free analytical smoothstep AA on a pixel-space rounded-rect SDF, `has_border` stroke, `has_shadow` soft falloff, `glyph_alpha` atlas sampling.
- [x] `.spv` outputs pass `spirv-val --target-env vulkan1.2` in Debug, ReleaseSafe, ReleaseFast, ReleaseSmall.
- [x] Host-side contract tests for the shared SDF math (`src/shaders/sdf.zig`) in `src/shaders/root.zig`.
- [x] `zig build bench` runs 1,000 warmed frames under `ZeroAllocGuard` (`deny_alloc = true`), prints checksum, 120Hz quad rate, frames/s, and fails if `steady_allocs != 0`; wired into the CI `linux` job.

## Current State

- `scripts/gate.sh`, `./zigw full-test`, `./zigw build bench -Doptimize=ReleaseFast`, fmt, and arena dry-run pass locally.

## Decisions & Notes

- SDF math lives in `src/shaders/sdf.zig` and is shared by both SPIR-V stages and host tests, so the tests exercise the exact shader code.
- `has_border` renders a stroke-only ring of width `border_w` inside the outer edge (fill needs a separate quad).
- Shadow alpha peaks at `sdf.shadow_strength` (0.5) at the edge and fades to 0 at `shadow_blur` px; the VS grows the quad by `shadow_blur`.
- Flat VS->FS interface changed: radii are now a flat `vec4` (location 5) and border/shadow a flat `vec2` (location 7).

## Next Step

- Cross-review by AGY Gemini4Hydrogen, then move this shard to `docs/tasks/archive/`.
