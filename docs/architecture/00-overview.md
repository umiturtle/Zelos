# Zelos Architecture Overview

Zelos is a PureZig 0.17.1 + SDL3 GPU UI engine targeting allocation-free 120 Hz frames built atop the frozen [`Agora`](https://github.com/umiturtle/Agora) `agora_core` ABI.

## Unidirectional Module DAG

```text
zelos (src/root.zig)
 ├── zelos_backend (src/backend/) ──> zelos_draw, agora_core  [only SDL3 ABI boundary]
 ├── zelos_draw    (src/draw/)    ──> zelos_scene, zelos_text, agora_core
 ├── zelos_shaders (src/shaders/) ──> agora_core
 ├── zelos_text    (src/text/)    ──> agora_core
 └── zelos_scene   (src/scene/)   ──> agora_core
```

All six modules compile with `link_libc = false`. Boundaries, max file size (800 lines), and forbidden domain tokens are enforced by [`scripts/boundaries.json`](../../scripts/boundaries.json), [`scripts/check_boundaries.py`](../../scripts/check_boundaries.py), and [`scripts/lint_zig017.py`](../../scripts/lint_zig017.py).

## 120Hz Steady-State Dataflow

1. **Retained Scene (`zelos_scene`)**: `SlotTree` stores UI nodes in an `agora_core.HandlePool` with generational `NodeId` handles, dirty-flag ancestor propagation, clip-stack traversal (`collectVisible`), and layer-aware `hitTest`.
2. **Glyph Atlas (`zelos_text`)**: `GlyphCache` packs rasterized R8 bitmaps into configurable shelf pages (`AtlasSize`), tracks mutated regions via `DirtyRect` (upload the initially zeroed page via `pixelBytes`), and serves O(1) zero-allocation UV + metric lookups keyed by `(font_id, codepoint, size_px_q6)`.
3. **Frame DrawList (`zelos_draw`)**: `DrawList` consumes visible scene nodes (`emitScene`), UTF-8 text runs (`emitTextRun`), and textured images (`pushImage`, `QuadKind.rgba_image`), manages a nested intersected `ClipRect` stack, sorts all quads via `agora_core.AlphaDrawKey.sortValue()` (`layer -> seq -> pipeline`), and splits off the initial opaque run so that drawing the two passes preserves painter order.
4. **PureZig SPIR-V Shaders (`zelos_shaders`)**: `ui_basic_vs.zig` and `ui_basic_fs.zig` compile directly to `spirv32-vulkan` (Vulkan 1.2) via Zig's self-hosted backend (`.use_llvm = false`) and are validated with `spirv-val --target-env vulkan1.2`. The shaders use the shared bindings in `src/shaders/root.zig`, following SDL3 GPU descriptor sets (`Set 0`: 2 storage buffers `QuadInstance[]` + `ClipRect[]`; `Set 1`: `VertexUniforms`; `Set 2`: binding 0 R8 glyph texture-array sampler + binding 1 premultiplied RGBA8 image texture-array sampler; `Set 3`: `FragmentUniforms`). The fragment stage dispatches on `QuadKind`: `solid_sdf` renders analytically anti-aliased rounded-rect fills with crisp border strokes (`has_border`) and soft shadows (`has_shadow`, quad grown by the blur radius in the vertex stage); `glyph_alpha` samples R8 coverage; `rgba_image` samples the image atlas at LOD 0 (`OpImageSampleExplicitLod`), multiplies the premultiplied texel by the premultiplied tint, and clips it with the same rounded-rect SDF coverage so rounded image corners are smooth. All kinds honor per-quad rectangular `ClipRect` clipping and optional sRGB encoding. `mask_id`-based masks are carried in the ABI but not yet sampled.
5. **Backend Boundary (`zelos_backend`)**: `sdl3_abi.zig` and `sdl3_abi_pipeline.zig` expose PureZig `extern struct` descriptors and a runtime-bindable `GpuVTable` with zero link-time `libSDL3` dependency (`sdl3_loader.Sdl3Library` resolves every `SDL_*` entry point via `std.DynLib` on POSIX and Win32 `kernel32` on Windows). `GpuBackend` pushes `VertexUniforms` and `FragmentUniforms` each frame, uploads dirty R8 glyph atlas sub-rects (`GlyphAtlasSync` / `syncGlyphAtlas`), binds both glyph and RGBA image atlas samplers (slots 0 & 1), and builds opaque + premultiplied-alpha pipelines (`createUiPipelines`). `HeadlessBackend` validates finalized `DrawList` frames, checks clip indices, and records deterministic FNV-1a frame checksums in a fixed 64-frame ring buffer.

## Zero-Allocation Invariant

After initial capacity warm-up (`ensureTotalCapacity` / `ensureCapacity`), every module's steady-state path — `SlotTree.collectVisible`, `SlotTree.hitTest`, `GlyphCache.get`, `DrawList.resetWithClip` / `emitScene` / `emitTextRun` / `pushImage` / `finalize`, and `HeadlessBackend.submitFrame` — is mechanically verified under `agora_core.ZeroAllocGuard` (`deny_alloc = true`) with `std.testing.allocator` (0 leaks).

## Quality Gate

[`scripts/gate.sh`](../../scripts/gate.sh): Zig 0.17.1 lint → DAG boundary check → docs governance → gitflow self-test → `zig fmt --check` → `./zigw quick-test` → `./zigw build shaders` + `spirv-val --target-env vulkan1.2`.
