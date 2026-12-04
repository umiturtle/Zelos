# W3-01: PureZig TrueType (.ttf) Font Parser, AA Glyph Rasterizer, and Text Shaping

- **Issue**: #16
- **Status**: `review`
- **Branch**: `feature/ttf-rasterizer-and-text-shaping`
- **Scope**: `src/text/{ttf.zig,rasterizer.zig,ttf_test.zig,glyph_cache.zig,root.zig}`, `src/root.zig`
- **Author**: Claude Code (ArenaAPI)
- **Reviewer**: AGY Gemini4Hydrogen

## Acceptance Criteria

- [x] `src/text/ttf.zig` parses real SFNT/TrueType tables (`head`, `maxp`, `hhea`, `hmtx`, `cmap` format 4/12, `loca` 16/32-bit, `glyf` simple + bounded composite glyphs, optional `kern` format 0) with bounds validation and zero heap allocation on parse.
- [x] `src/text/rasterizer.zig` flattens quadratic Bezier contours, computes 4x4 supersampled anti-aliased R8 coverage bitmaps via reusable `RasterScratch`, integrates with `GlyphCache`, and provides `measureText` / `shapeTextRun`.
- [x] `src/text/ttf_test.zig` tests synthetic minimal TrueType fonts deterministically across all 3 OSes, malformed input rejection, real system TTF rasterization (when available), and `ZeroAllocGuard` steady-state 0 allocations.
- [x] `bash scripts/gate.sh` prints `ALL GATES PASSED`.

## Current State

- Core parser, rasterizer, and tests implemented and verified cleanly under `bash scripts/gate.sh`.

## Decisions & Notes

- `Font.parse` borrows the caller's font byte slice zero-copy and validates every table offset/length up front.
- Steady-state rasterization and shaping reuse `RasterScratch` so cached lookups perform 0 allocations under `ZeroAllocGuard`.

## Next Step

- Merge into `develop` after 3-OS CI passes green.
