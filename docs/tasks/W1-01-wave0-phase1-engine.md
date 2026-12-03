# Task W1-01: Zelos Wave 0 Foundation and Phase 1 Engine

- **Issue**: #1, #2
- **Status**: review
- **Branch**: feature/wave0-phase1-engine
- **Scope**: build files, zigw, src/, scripts/, .github/, docs/, colab/
- **Author**: AGY
- **Reviewer**: Claude Code (ArenaAPI)

## Acceptance Criteria

- [x] All six Zig 0.17.1 modules follow the DAG and 800-line cap, with `link_libc = false` and SDL3 ABI declarations confined to `src/backend/`.
- [x] The Agora v0.2.0 pin fetches in a fresh checkout without `../Agora`, including when `AGORA_ROOT` is invalid.
- [x] Both PureZig shaders use the declared descriptor bindings and pass `spirv-val --target-env vulkan1.2`.
- [x] The headless integration test builds and submits ten steady-state frames under `ZeroAllocGuard` with no allocations or leaks.
- [x] Local Linux gate, quick-test, full-test, formatting, and Arena dispatch dry-run pass.
- [ ] Hosted Linux, macOS, and Windows CI jobs are green before merge.

## Current State

- Independent review corrected scene dirtiness and hit testing, painter order across both passes, OOM recovery, and host/shader ABI mismatches.
- Verified the pin and cold fetch without a sibling; the Linux gate validates fresh shader outputs. CI is configured for all three OSes.

## Decisions & Notes

- Issue #2 advances Issue #1's Agora requirement to v0.2.0. The release archive's Zig package hash matches the pin in `build.zig.zon`.
- The headless path verifies frame data and ordering, not GPU rendering or 120 Hz throughput. The T4 notebook checks device enumeration and runs the gate; it does not time a GPU render loop.

## Independent Review Verdict

- **Audited**: `src/scene/` (slot tree links, postorder `removeSubtree`, `dirty_count`, clip-stack traversal, hit testing), `src/text/` (shelf packer bounds, padding, UVs, dirty rect, OOM atomicity), `src/draw/` (clip ids, opaque-prefix split, sort keys, `emitScene` clip push/pop), `src/shaders/` (std430/std140 offsets against `agora_core.gpu_abi`, descriptor sets, clip/radii unpacking), `src/backend/` (SDL 3.2 enum values and `extern struct` layouts, ring-buffer indexing), `src/root.zig` (E2E), `build.zig`, `zigw`, `.github/workflows/ci.yml`.
- **Rules**: all `.zig` files ≤ 682 lines; `link_libc = false` on every module; no `..` imports; DAG matches `scripts/boundaries.json`; `SDL_`/`sdl3` identifiers only in `src/backend/`; shaders build with `.use_llvm = false` for `spirv32-vulkan`.
- **Checks run**: `bash scripts/gate.sh` (ALL GATES PASSED; `spirv-val --target-env vulkan1.2` on `ui_basic_vs.spv` and `ui_basic_fs.spv`), `AGORA_SKIP_SIBLING=1 ./zigw quick-test` (pinned `zig-pkg` Agora, 48 tests, 0 leaks), `./zigw full-test` (Debug, ReleaseFast, ReleaseSmall + shaders), `python3 scripts/arena_dispatch.py --dry-run`.
- **Defects**: no new defects found in this pass. `scripts/status.sh` already prints `=== Zelos Agent Status`.
- **Residual risks**: the basic fragment shader ignores the `has_border`/`has_shadow` flags (those quads render as filled SDF rects). The `gpu_layout.zig` asserts run only when the SPIR-V shaders are compiled, not in host tests.

## Next Step

- Review the diff and hosted CI on the PR into `develop` before merging. Validate rendered output on a real SDL3 GPU backend when that backend is implemented.
