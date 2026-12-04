# Changelog

All notable changes to Zelos are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **W3-01 (`#16`, PR `#20`)**: PureZig TrueType (`.ttf`) parser (`src/text/ttf.zig` supporting `head`, `maxp`, `hhea`, `hmtx`, `cmap` 4/12, `loca` 16/32-bit, simple/composite `glyf`, optional `kern` 0 with zero-copy parse), 4x4 supersampled anti-aliased R8 glyph rasterizer (`src/text/rasterizer.zig`), and `measureText` / `shapeTextRun` facade APIs.
- **W3-02 (`#17`, PR `#21`)**: Complete SDL3 GPU backend (`src/backend/`) with per-frame `VertexUniforms` / `FragmentUniforms` pushes (`sdl3_gpu.zig`), dirty R8 glyph atlas upload (`sdl3_atlas.zig`), SPIR-V graphics pipelines (`sdl3_pipelines.zig`), runtime `libSDL3` DynLib/Win32 loader (`sdl3_loader.zig`), and zero-alloc `MockGpu` coverage.
- **W3-03 (`#18`, PR `#19`)**: Textured `QuadKind.rgba_image` fragment sampling at explicit LOD 0 (`ui_basic_fs.zig`) with premultiplied tint, rounded-rect SDF coverage masking, and `DrawList.pushImage` (`src/draw/draw_list.zig`) with automatic opaque/alpha routing and slot-1 `image_atlas_sampler_binding`.
- **W3-04 (`#22`)**: Pure-Gitflow release cycle automation and guards (`scripts/release.sh`, `scripts/gitflow.sh --check-release-version` & `--check-tag`, `.github/workflows/release.yml`, `.github/release.yml`, `CHANGELOG.md`, `docs/RELEASE.md`).

### Changed

- **W2-04 (`#14`, PR `#15`)**: Enforced Issue-Driven PR links (`Closes`/`Fixes`/`Resolves`/`Refs #<issue>`) in `scripts/gitflow.sh --check-pr-issue` and `.github/workflows/ci.yml`, added `scripts/gitflow.sh --init`, and tightened issue reference matching to `#[1-9][0-9]*` (rejecting `#0`).
- **CI & Branch Guards**: Added `scripts/release.sh --self-test`, PR release-version validation, and `origin/main` ancestry checks for `release/*` / `hotfix/* -> main` PRs in `.github/workflows/ci.yml`.

## [0.2.0] - 2026-12-03

### Added

- **W2-01 (`#3`, PR `#10`)**: PureZig Flexbox / box-model layout engine (`zelos_layout`, `src/layout/`) atop generational `SlotTree` with incremental invalidation, row/column flex, pixel/percentage sizing, padding/margin/gap, min/max clamps, grow/shrink, justify/align, and zero steady-state allocations.
- **W2-02 (`#4`, PR `#11`)**: PureZig input router (`zelos_input`, `src/input/`) with clip-aware reverse-z hit testing, pointer capture, hover enter/leave tracking, Tab/Shift+Tab preorder focus traversal, and bounded `RingQueue` dispatch, plus SDL3 GPU command encoder (`src/backend/sdl3_gpu.zig`).
- **W2-03 (`#5`, PR `#9`)**: Analytical smoothstep SDF Vulkan 1.2 SPIR-V shaders (`src/shaders/sdf.zig`, `ui_basic_vs.zig`, `ui_basic_fs.zig`) with rounded corners, `has_border`, `has_shadow`, and clip-id culling, plus 1,000-frame zero-alloc 120Hz benchmark (`zig build bench` / `src/bench_main.zig`).

## [0.1.0] - 2026-12-03

### Added

- **W0-01 / W1-01 (`#1`, `#2`, PR `#6`)**: PureZig 0.17.1 unidirectional 6-module UI engine (`zelos_scene`, `zelos_text`, `zelos_draw`, `zelos_shaders`, `zelos_backend`, `zelos`) atop pinned `Agora` `v0.2.0` (`link_libc = false`), deterministic `HeadlessBackend`, `./zigw`, `scripts/gate.sh` (`spirv-val --target-env vulkan1.2`), `scripts/gitflow.sh`, sharded `docs/tasks/` governance, and 3-OS CI (`Linux`, `macOS`, `Windows`).

[Unreleased]: https://github.com/umiturtle/Zelos/compare/v0.2.0...develop
[0.2.0]: https://github.com/umiturtle/Zelos/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/umiturtle/Zelos/releases/tag/v0.1.0
