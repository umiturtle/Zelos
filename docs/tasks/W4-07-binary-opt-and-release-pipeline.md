# Task W4-07: Fix Windows SEH unwind_tables, optimize SPIR-V shaders (-57%) & binaries, and upgrade release pipeline

- **Issue**: #32
- **Status**: review
- **Branch**: feature/binary-opt-release-pipeline
- **Scope**: build.zig, scripts/, .github/, docs/
- **Author**: Antigravity-Executor
- **Reviewer**: Zelos W4-07 Cross-Reviewer

## Acceptance Criteria

- [x] Fix `build.zig` so `unwind_tables = .none` is never applied to Windows targets (preserving SEH).
- [x] Apply Zig 0.17.1 release linker/codegen optimizations to `zelos_bench`, add `bench-bin` step, and integrate optional/forced `-Doptimize=ReleaseSmall -Dspirv-opt` (`spirv-opt -Os --target-env=vulkan1.2`) shader optimization in `build.zig`.
- [x] Add `scripts/check-binary-opt.py` (`--self-test`, shader size + `spirv-val` validation, cross-OS SDL3 loader leak checks, stripped/no-libc ELF checks) and wire into `scripts/gate.sh` and CI.
- [x] Upgrade `.github/workflows/release.yml` to package optimized `ReleaseSmall`+`spirv-opt` shaders, cross-verify 4 targets, verify `SHA256SUMS`, and publish shader/binary audit tables in Release Notes.
- [x] Document the shader & binary optimization pipeline in `docs/RELEASE.md`.

## Current State

- Implemented all changes in `/tmp/wt-zelos-binopt` and addressed cross-review feedback (gated `b.findProgram("spirv-opt")` to avoid Debug cache poisoning, hardened non-ELF Linux audit checks + `libc.` matching, added `spirv-opt` check in `scripts/gate.sh`).
- Verified `spirv-opt -Os` shaders: `ui_basic_vs.spv` = 6,984 B, `ui_basic_fs.spv` = 10,576 B (total 17,560 B vs 40,876 B Debug, -57.0%), `spirv-val --target-env vulkan1.2` PASS.
- Verified `zelos_bench` ReleaseSmall sizes: `linux-x86_64` 160,464 B, `linux-aarch64` 151,872 B, `macos-arm64` 174,456 B, `windows-x86_64` 472,064 B (PE `.pdata` Exception Directory preserved).

## Decisions & Notes

- `spirv-opt -Os --target-env=vulkan1.2` reduces total shader footprint from 40,876 B to 17,560 B (-57.0%) while passing `spirv-val --target-env vulkan1.2`.
- Keep `unwind_tables = .none` limited to `optimize == .small and target.result.os.tag != .windows`.
- Follow-up note: bumping pinned `agora` dependency in `build.zig.zon` from v0.2.0 to >= v0.2.2 will also preserve `agora_core` Windows SEH tables (out of scope for #32).

## Next Step

- Complete final cross-review approval, push `feature/binary-opt-release-pipeline`, open PR `--base develop` (`Closes #32`), pass CI, and merge.
