# Task W2-01: PureZig Flexbox / Box-Model Layout Engine

- **Issue**: #3
- **Status**: review
- **Branch**: feature/layout-engine
- **Scope**: `src/layout/`, scene invalidation, facade and build/test wiring
- **Author**: Claude Code (ArenaAPI)
- **Reviewer**: AGY Gemini4Hydrogen

## Acceptance Criteria

- [x] Row/column flex, pixel and percentage lengths, padding, margin, gap, size limits, flex factors, justification, and alignment.
- [x] Incremental layout reads generational `SlotTree` links and writes absolute rectangles for drawing and hit testing.
- [x] At least 15 layout tests, including a randomized property test and allocation/leak checks with `ZeroAllocGuard` and `std.testing.allocator`.
- [ ] Independent review and gate rerun.

## Current State

- 24 layout unit/property tests and a facade-to-draw integration test.
- Dirty and clean frame passes after warmup are tested with allocations denied.

## Decisions & Notes

- `Layout.init(allocator, &tree)` binds the engine to one retained tree; use `setStyle` with a live node ID and `computeLayout(viewport)` after edits. The result counts visited nodes (zero when clean).
- This is a single-line engine with no wrapping or intrinsic content measurement. Auto root sizes fill available space; auto item main sizes start at zero unless a basis or explicit size is supplied. Pixel sizes describe the padding-inclusive box; percentages are relative to the parent content box (width for edges).
- Geometry invalidation is separate from render dirtiness. Depth and sibling scratch are reused, and style overrides are checked against the full handle generation before use.

## Next Step

- AGY Gemini4Hydrogen reviews the layout math and invalidation behavior and reruns the gate.
