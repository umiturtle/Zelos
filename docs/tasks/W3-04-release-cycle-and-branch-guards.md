# Task W3-04: Formalize pure-Gitflow guards and automated release cycle

- **Issue**: #22
- **Status**: review
- **Branch**: feature/release-cycle-and-branch-guards
- **Scope**: scripts/, .github/, CHANGELOG.md, docs/, AGENTS.md
- **Author**: Zelos Release Builder
- **Reviewer**: Independent Research Subagent

## Acceptance Criteria

- [x] `scripts/gitflow.sh` requires `#[1-9][0-9]*` in `pr_issue_ok` (rejecting `#0`), adds `--check-release-version` and `--check-tag` (parsing multi-line `std.SemanticVersion` in `src/root.zig`, `build.zig.zon`, and `CHANGELOG.md`), and validates them dynamically in `--self-test`.
- [x] `scripts/release.sh` (executable, `<= 220` lines) provides `--status`, `--verify <x.y.z>`, `--prepare <x.y.z> [--hotfix]`, `--tag <x.y.z>`, `--back-merge [<x.y.z>]`, and non-destructive `--self-test`.
- [x] `.github/workflows/ci.yml` runs `bash scripts/release.sh --self-test`, `bash scripts/gitflow.sh --check-release-version "$HEAD_REF"`, and `origin/main` ancestry checks for `release/*` / `hotfix/* -> main` PRs.
- [x] `.github/workflows/release.yml` and `.github/release.yml` automate tag verification (`--check-tag`, `origin/main` ancestry, `gate.sh`, `full-test`), source + SPIR-V shader packaging (`zig fetch` hash + `spirv-val`), checksum/notes generation, GitHub Release creation, and `main -> develop` back-merge PR creation.
- [x] `CHANGELOG.md`, `docs/RELEASE.md`, `AGENTS.md`, and `.github/PULL_REQUEST_TEMPLATE.md` document the `main` default branch, active rulesets (`protect-main`, `protect-develop`, `protect-release-tags`), and release commands.
- [x] `bash scripts/gate.sh && bash scripts/release.sh --self-test` pass cleanly with all modified/added files `<= 800` lines.

## Current State

- Implemented all Gitflow release guards, `scripts/release.sh`, CI/Release workflows, `.github/release.yml`, `CHANGELOG.md`, `docs/RELEASE.md`, and governance doc updates.
- Addressed all 7 independent review findings (strict SemVer 2.0.0 regexes, `src/root.zig` `.pre` & `expectEqual` validation, full `origin/main` checks including `CHANGELOG.md` before tagging, in-memory `cmd_prepare` validation + blank-line preservation, least-privilege `release.yml` permissions, `zig fetch` & `--prerelease`/`--generate-notes`, `ci.yml` `PR_NUMBER` ref fetch, and `CHANGELOG.md` `...develop` link).
- Verified `bash scripts/gate.sh`, `bash scripts/release.sh --self-test`, `./zigw full-test`, and Ruby YAML checks cleanly.

## Decisions & Notes

- `gitflow.sh` and `release.sh` share strict SemVer 2.0.0 validation (`^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?$`) and verify `.pre` matches `-prerelease` (or is absent/`null` for final releases).
- `scripts/release.sh --prepare` computes and validates all edits in memory from `origin/<base>` before creating/switching branches or writing files, preserves blank lines under `## [<ver>]` via `[^\S\n]*$`, and `--tag` verifies `origin/main:{build.zig.zon,src/root.zig,CHANGELOG.md}` without `grep -q` SIGPIPE hazards.
- `ci-static` checks out with `fetch-depth: 0` and fetches `origin main` (plus `refs/pull/$PR_NUMBER/head` fallback when `$PR_HEAD_SHA` is absent) before `git merge-base --is-ancestor origin/main "$PR_HEAD_SHA"`.
- `.github/workflows/release.yml` scopes permissions per job (`contents: read` at top level, `contents: write` on `publish`, `contents: read` + `pull-requests: write` on `back-merge`), passes `"dist/zelos-${VERSION}.tar.gz"` directly to `zig fetch`, adds `--prerelease` when `${VERSION%%+*}` contains `-`, and combines `--notes-file notes.md --generate-notes`.

## Next Step

- Complete independent cross-review re-check (`Independent Research Subagent`), push `feature/release-cycle-and-branch-guards`, and open PR targeting `--base develop` with `Closes #22`.
