# Task W3-02: Complete SDL3 GPU backend (uniform pushes, dirty glyph atlas upload, pipelines, DynLib loader)

- **Issue**: #17
- **Status**: review
- **Branch**: `feature/sdl3-gpu-uniforms-atlas-and-loader`
- **Scope**: `src/backend/`, `src/root.zig`, `docs/tasks/W3-02-sdl3-gpu-uniforms-atlas-and-loader.md`
- **Author**: AGY Gemini4Hydrogen
- **Reviewer**: Claude Code (ArenaAPI)

## Summary

- Extended `src/backend/sdl3_abi.zig` and added `src/backend/sdl3_abi_pipeline.zig` with SDL 3.2 GPU C-ABI descriptors and function pointers for vertex/fragment uniform pushes, textures, samplers, graphics pipelines, and swapchain acquisition.
- Updated `src/backend/sdl3_gpu.zig` to push `agora_core.VertexUniforms` and `agora_core.FragmentUniforms` every non-empty frame, bind both slot-0 glyph R8 atlas and optional slot-1 RGBA image atlas (`W3-03`), and release all managed GPU resources in `deinit()`.
- Added `src/backend/sdl3_atlas.zig` (`GlyphAtlasSync` / `GpuBackend.syncGlyphAtlas` / `syncGlyphAtlasRegion`) uploading tightly-packed `DirtyRect` regions into a persistent R8 `2d_array` texture with zero steady-state allocations.
- Added `src/backend/sdl3_pipelines.zig` (`createUiPipelines` / `UiPipelines`) validating SPIR-V headers and building both opaque and premultiplied-alpha pipelines (`num_samplers = 2`).
- Added `src/backend/sdl3_loader.zig` (`Sdl3Library`) dynamically loading `libSDL3` at runtime (`std.DynLib` on POSIX, `kernel32` `LoadLibraryW`/`GetProcAddress`/`FreeLibrary` on Windows) with zero link-time dependency (`link_libc = false`) and comptime 1-to-1 symbol verification against `GpuVTable`.
- Expanded `src/backend/sdl3_gpu_mock.zig`, `src/backend/sdl3_gpu_test.zig`, and `src/root.zig` tests including `ZeroAllocGuard` steady-state verification.

## Verification

- `./zigw fmt --check src/ build.zig build.zig.zon`
- `bash scripts/gate.sh` (`ALL GATES PASSED`)
- 3-OS GitHub Actions CI (`Linux`, `macOS`, `Windows`, `SPIR-V spirv-val`)
