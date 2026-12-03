# Task W2-04: Enforce Issue-Driven PR gate (--check-pr-issue) and --init in gitflow.sh & CI

- **Issue**: #14
- **Status**: review
- **Branch**: feature/gitflow-issue-gate
- **Scope**: scripts/gitflow.sh, .github/workflows/ci.yml
- **Author**: AGY Gemini4Hydrogen
- **Reviewer**: Claude Code (ArenaAPI)

## Acceptance Criteria

- [x] `scripts/gitflow.sh --check-pr-issue <head> [pr_body]` enforces `(Closes|Fixes|Resolves|Refs) #<digits>` on non-exempt heads (`feature/*`, `ai/*`, `arena/*`, `hotfix/*`) while exempting `release/*`, `main`, and `develop`.
- [x] `scripts/gitflow.sh --init` writes gitflow keys (`master=main`, `develop=develop`, prefixes, `versiontag=v`) to `.git/config`.
- [x] `scripts/gitflow.sh --self-test` verifies valid & invalid issue-link patterns.
- [x] `.github/workflows/ci.yml` `ci-static` checks `PR_BODY` via `env:` on pull requests.
- [x] `bash scripts/gate.sh` prints `ALL GATES PASSED`.

## Current State

- Implemented `--check-pr-issue`, `--init`, and extended `--self-test` in `scripts/gitflow.sh` and wired into `ci-static`.

## Decisions & Notes

- Matches the Agora & ZigguraTs Issue-Driven PR validation contract and avoids shell injection by reading `PR_BODY` from `env:`.
- `on.pull_request.types` includes `[opened, synchronize, reopened, edited]` so editing a PR description to add `Closes #<issue>` re-runs CI automatically.
- Live `--check-pr-issue` enforcement runs in CI on PR events (no PR body exists locally); local `gate.sh` exercises the regex table via `--self-test`.
- Addressed independent reviewer (`Claude Code`) feedback on `re` variable idiom, `pull_request` `edited` trigger, and gate-parity documentation.

## Next Step

- Complete cross-review, pass 8/8 CI, and merge to `develop`.
