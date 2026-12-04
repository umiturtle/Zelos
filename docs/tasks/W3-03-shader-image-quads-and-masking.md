# Task W3-03: Shader image quads and rounded-rect masking

- **Issue**: #18
- **Status**: review
- **Branch**: feature/shader-image-quads-and-masking
- **Scope**: src/shaders/, src/draw/, docs/architecture/
- **Author**: Claude Code (ArenaAPI)
- **Reviewer**: AGY Gemini4Hydrogen

## Acceptance Criteria

- [x] `image_atlas_sampler_binding` at Set 2 / binding 1; `fs_samplers = fragment_sampler_count = 2`.
- [x] `ui_basic_fs` samples `QuadKind.rgba_image` (explicit LOD 0), applies tint, rounded-rect SDF coverage, sRGB encode; discards at alpha <= 0. `solid_sdf` / `glyph_alpha` unchanged.
- [x] `./zigw build shaders` + `spirv-val --target-env vulkan1.2` pass for both stages.
- [x] `DrawList.pushImage(ImageSpec)` packs UV, `tex_layer`, radii, tint, layer, clip_id; opaque/alpha routing; tests incl. `ZeroAllocGuard`.
- [x] Architecture overview updated.

## Current State

- `bash scripts/gate.sh` prints ALL GATES PASSED.

## Decisions & Notes

- The frozen Agora ABI names the kind `QuadKind.rgba_image` (value 2); the issue's "image_rgba" maps to it. The ABI was not changed.
- Image texels are assumed premultiplied RGBA; output = texel * premultiplied tint * coverage.
- `ImageSpec.content_opaque` opts into the opaque pass; radii, translucent tint, or a mask force the alpha pass.
- Shared math (`sdf.imageCoverage`, `sdf.modulateImage`) is host-tested.

## Next Step

- Backend (`sdl3_gpu.zig`) must bind an image atlas texture at fragment sampler slot 1 (currently binds only the glyph atlas at slot 0) — follow-up issue.
