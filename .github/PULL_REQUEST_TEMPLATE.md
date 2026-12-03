## Summary

<!-- What does this PR change and why? Link the task shard: docs/tasks/<ID>-<slug>.md -->

## Gitflow

- [ ] Branch name passes `bash scripts/gitflow.sh --check <branch>`
- [ ] Base branch is correct (`feature/*`, `ai/*`, `arena/*` -> `develop`; `release/*`, `hotfix/*` -> `main`)
- [ ] Task shard `docs/tasks/<ID>-<slug>.md` updated (moved to `docs/tasks/archive/` if done)

## Quality Gate

- [ ] `bash scripts/gate.sh` prints `ALL GATES PASSED` (zero errors, zero warnings)
- [ ] `./zigw full-test` passes (Debug / ReleaseFast / ReleaseSmall)
- [ ] No file exceeds 800 lines; Zig 0.17.1 cheatsheet respected
- [ ] Module DAG respected; SDL3 ABI use stays in `src/backend/`; no application-specific code
- [ ] GPU layouts match the pinned `agora_core` ABI

## Cross-Review (Author != Reviewer)

- Author: <!-- agent / human -->
- Reviewer: <!-- must be a different agent / human -->
- [ ] Reviewer is not the author
- [ ] Reviewer re-ran `bash scripts/gate.sh` locally or verified CI via `bash scripts/ci-logs.sh`
