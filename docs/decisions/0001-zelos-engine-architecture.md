# ADR 0001: Zelos Wave 0 and Phase 1 Engine Architecture

- **Status**: accepted
- **Date**: 2026-12-03

## Context

Zelos must deliver a deterministic 120Hz PureZig 0.17.1 UI engine on top of Agora's frozen `agora_core` GPU ABI (`QuadInstance`, `ClipRect`, `VertexUniforms`, `FragmentUniforms`, `AlphaDrawKey`) while compiling cleanly on Linux, macOS, and Windows without requiring C header translation, link-time `libSDL3`, or libc.

## Decision

1. **Immutable Agora dependency**: Pin `agora` in `build.zig.zon` by immutable release tarball URL and package hash (`v0.2.0`), reusing `agora_core` directly across all Zelos modules.
2. **Six-module unidirectional DAG**: Split the engine into `zelos_scene`, `zelos_text`, `zelos_shaders`, `zelos_draw`, `zelos_backend`, and the `zelos` facade, all with `link_libc = false` and an 800-line per-file limit enforced by `scripts/boundaries.json`.
3. **PureZig SDL3 GPU ABI + HeadlessBackend**: Isolate all SDL3 GPU C-ABI declarations to `src/backend/sdl3_abi.zig` using opaque handles, `extern struct`s, and a runtime-bindable `GpuVTable` (no `@cImport`, no `addTranslateC`, no link-time `libSDL3`). Pair it with a deterministic `HeadlessBackend` for CI verification and replay testing.
4. **PureZig SPIR-V shaders with self-hosted backend**: Compile `src/shaders/ui_basic_vs.zig` and `src/shaders/ui_basic_fs.zig` for `spirv32-vulkan` (`vulkan_v1_2`) using `b.addObject(.{ ..., .use_llvm = false })` and validate every emitted `.spv` artifact via `spirv-val --target-env vulkan1.2` inside `scripts/gate.sh`.
5. **Zero-allocation steady-state contract**: Pre-size frame buffers and verify 10 consecutive steady-state frames end-to-end (`scene -> text -> draw -> headless`) under `agora_core.ZeroAllocGuard` (`deny_alloc = true`) with zero leaks.

## Consequences

- Every engine subsystem can be unit-tested and benchmarked headlessly on Linux, macOS, and Windows without GPU drivers installed.
- Shader ABI mismatches are caught both at compile time (size and offset checks against `agora_core.gpu_abi`). The gate validates the emitted SPIR-V with `spirv-val --target-env vulkan1.2`; driver behavior still needs a live GPU test.
- Runtime SDL3 GPU driver integration plugs into `zelos_backend` without changing `scene`, `text`, `draw`, or `shaders`.
