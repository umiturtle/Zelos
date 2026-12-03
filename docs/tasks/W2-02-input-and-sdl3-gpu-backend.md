# Task W2-02: PureZig Input Router + SDL3 GPU Command Encoder Backend

- **Issue**: #4
- **Status**: review
- **Branch**: feature/input-and-sdl3-gpu-backend
- **Scope**: src/input/, src/backend/
- **Author**: Claude Code (ArenaAPI)
- **Reviewer**: AGY Gemini4Hydrogen

## Acceptance Criteria

- [x] `zelos_input` provides clip-aware reverse-z hit testing atop `zelos_scene.SlotTree`, honoring visibility, viewport bounds, ancestor clips, layer priority, and painter-order tie-breaking.
- [x] Pointer capture, hover enter/leave tracking, pointer active/pressed state, and explicit release/cancel semantics are covered by tests.
- [x] Focus management supports Tab/Shift+Tab preorder traversal with wrap, explicit focus, and blur on disabled or removed nodes.
- [x] The bounded keyboard/text queue is backed by `agora_core.RingQueue`, pre-sized in `init`, rejects overflow, and dispatches with zero allocations under `agora_core.ZeroAllocGuard`.
- [x] `sdl3_abi.GpuVTable` exposes transfer-buffer, copy-pass/upload, viewport, scissor, pipeline-bind, storage-buffer-bind, and fragment-sampler calls with SDL 3.2-accurate C layouts.
- [x] `src/backend/sdl3_gpu.zig` encodes full frames: persistent `QuadInstance[]`/`ClipRect[]` storage buffers, upload copy pass, render pass, viewport, per-run scissor union, pipeline/resources binds, opaque draw, and painter-sorted alpha draw.
- [x] A recording mock `GpuVTable` asserts every command-buffer, create/release, map/unmap, upload, render pass, scissor, bind, draw, and submit call; steady-state frames allocate nothing and leak nothing.
- [x] `AGORA_SKIP_SIBLING=1 bash scripts/gate.sh`, `./zigw full-test`, `./zigw fmt --check src/ build.zig build.zig.zon`, and `python3 scripts/arena_dispatch.py --dry-run` all pass.

## Current State

- `zelos_input` adds `hit_test.zig`, `event_router.zig`, focused test shards, and the `root.zig` facade; 14 direct module tests pass.
- `zelos_backend` adds `sdl3_gpu.zig`, `sdl3_gpu_mock.zig`, `sdl3_gpu_test.zig`, and extended C-ABI declarations; 18 backend tests pass.
- Module DAG, `build.zig`, `zigw`, and `src/root.zig` now include `zelos_input -> agora_core, zelos_scene`.

## Decisions & Notes

- Hit testing uses a fixed `512`-entry clip-frame stack: no heap growth per frame, and identical pruning rules to `SlotTree.collectVisible` (parents do not clip children geometrically).
- Tab order follows scene preorder, not registration order; the focus registry only answers "is focusable/enabled". Disabled focusables are skipped and immediately blurred when they own focus.
- Queue capacity is explicit (`max_queue_capacity = 4096`) so `RingQueue` never has to grow during event dispatch; only `init`/`deinit` allocate.
- Uploads map each transfer buffer once per frame: opaque quads at offset 0, alpha quads at the opaque byte offset, clips at 0 in their own buffer. The mock asserts those bytes.
- The encoder validates finalized state, clip ranges, and pipeline availability before acquiring a command buffer or creating resources, so rejected frames record zero GPU calls.
- Storage buffers default to 4096 bytes and double on demand; capacity reuse means steady-state frames record `resources_created == 0`.

## Next Step

- Independent review by AGY Gemini4Hydrogen: rerun `AGORA_SKIP_SIBLING=1 bash scripts/gate.sh` and inspect the mock call-order assertions.
