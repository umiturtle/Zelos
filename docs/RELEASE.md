# Zelos Release & Branch Governance

Zelos follows pure Gitflow with `main` as the GitHub default branch and `develop` as the ongoing integration branch.

## Branch Model & GitHub Rulesets

| Ref | Purpose | Ruleset | Merge Methods | Required CI Checks |
|---|---|---|---|---|
| `main` | Released code; `vX.Y.Z` tags cut here | `protect-main` | `merge` only | `Static Gates`, `Linux (Ubuntu 24.04)`, `macOS (arm64)`, `Windows (x86_64)` |
| `develop` | Integration branch (`--base develop`) | `protect-develop` | `merge`, `squash` | `Static Gates`, `Linux (Ubuntu 24.04)`, `macOS (arm64)`, `Windows (x86_64)` |
| `refs/tags/v*` | Immutable release tags | `protect-release-tags` | n/a (no delete/update/force-push) | Verified by [release workflow](../.github/workflows/release.yml) |

- **Default branch is `main`**: Feature and agent PRs (`feature/*`, `ai/*`, `arena/*`) must pass `--base develop` explicitly (for example, `gh pr create --base develop ...`). Only `release/<x.y.z>` and `hotfix/<x.y.z>` target `--base main`.
- **PR-only emergency admin bypass**: Repository administrators have `pull_requests_only` bypass on `protect-main` and `protect-develop` so urgent PRs can be merged through GitHub when warranted without allowing direct pushes. `protect-release-tags` has **no bypass**; once a `v*` tag is pushed it cannot be moved or deleted.
- **CI branch guards**: On every PR, `Static Gates` runs [`scripts/gitflow.sh`](../scripts/gitflow.sh) (`--check-pr-base`, `--check-pr-issue`, `--check-release-version`) and [`scripts/release.sh`](../scripts/release.sh) (`--self-test`). For `release/*` and `hotfix/*` PRs targeting `main`, CI also enforces `git merge-base --is-ancestor origin/main "$PR_HEAD_SHA"`.

## Release Cycle (`scripts/release.sh`)

Inspect current versions, tags, and pending back-merges anytime:

```bash
bash scripts/release.sh --status
```

### 1. Standard Release (`develop` -> `main`)

```bash
# Cut release/<x.y.z> from origin/develop and bump build.zig.zon, src/root.zig, and CHANGELOG.md
bash scripts/release.sh --prepare 0.3.0
```

1. Finalize [`CHANGELOG.md`](../CHANGELOG.md) under `## [0.3.0]` and move completed task shards from `docs/tasks/` to [`docs/tasks/archive/`](tasks/archive/).
2. Run full local verification:
   ```bash
   bash scripts/release.sh --verify 0.3.0
   ```
3. Commit, push `release/0.3.0`, and open a PR into `main`:
   ```bash
   gh pr create --base main --head release/0.3.0 --title "release(0.3.0): ..."
   ```
4. Once all 4 required checks pass and independent review approves, merge into `main` using a **merge commit** (`protect-main` rejects squash/rebase).

### 2. Hotfix (`main` -> `main`)

```bash
# Cut hotfix/<x.y.z> from origin/main and bump version
bash scripts/release.sh --prepare 0.2.1 --hotfix
```

1. Apply the fix, update [`CHANGELOG.md`](../CHANGELOG.md), and run `bash scripts/release.sh --verify 0.2.1`.
2. Open a PR targeting `--base main` with an issue reference (`Fixes #<issue>` / `Closes #<issue>`), then merge via merge commit once CI and cross-review pass.

### 3. Tag & Automated GitHub Release

After the `release/*` or `hotfix/*` PR merges into `main`:

```bash
# Verifies origin/main (build.zig.zon, src/root.zig, CHANGELOG.md) == 0.3.0, tags origin/main as v0.3.0, and pushes
bash scripts/release.sh --tag 0.3.0
```

Pushing `v*` triggers [`.github/workflows/release.yml`](../.github/workflows/release.yml), which:

1. **verify**: runs `--check-tag`, checks `HEAD` is an ancestor of `origin/main`, installs `spirv-tools`, runs `bash scripts/gate.sh && ./zigw full-test && ./zigw build bench -Doptimize=ReleaseFast`, and audits cross-compiled Linux/macOS/Windows `zelos_bench` binaries via [`scripts/check-binary-opt.py`](../scripts/check-binary-opt.py).
2. **publish**: builds `dist/zelos-<version>.tar.gz`, computes its `zig fetch` hash, compiles size-optimized Vulkan 1.2 SPIR-V shaders (`./zigw build shaders -Doptimize=ReleaseSmall -Dspirv-opt=true`), validates and size-audits them into `dist/zelos-shaders-<version>.tar.gz`, verifies `dist/SHA256SUMS`, embeds the shader/binary audit tables alongside [`CHANGELOG.md`](../CHANGELOG.md) + `.zelos = .{ .url = ..., .hash = ... }`, and creates the GitHub Release (`--notes-file notes.md --generate-notes` with [`.github/release.yml`](../.github/release.yml) categories, plus `--prerelease` when applicable).
3. **back-merge**: opens a `main -> develop` PR if `origin/main` is not yet an ancestor of `origin/develop`.

### 4. Back-Merge (`main` -> `develop`)

If the automated `back-merge` job warns or you need to open the PR manually:

```bash
bash scripts/release.sh --back-merge 0.3.0
```

Once CI is green on the `main -> develop` PR, merge it into `develop` to complete the cycle.
