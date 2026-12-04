# AGENTS.md — Zelos (PureZig 0.17.1 + SDL3 GPU UI engine) operating rules

Every AI agent (Arena workers, Claude Code, Antigravity remote agents) and human contributor must follow these rules.

## 0. First 30 seconds

```bash
bash scripts/status.sh      # jj/git state, gitflow classification, active tasks, parallel branches
./zigw quick-test           # Zig 0.17.1 bootstrap + direct zig test across all 6 modules
bash scripts/gate.sh        # mandatory gate before any push / PR (must print ALL GATES PASSED)
```

## 1. Scope & unidirectional module DAG

- Zelos is a **generic 120Hz UI engine** built on immutable `Agora` (`agora_core`). No application/domain code (no NLE/media types, no `nle_*` modules, no Tauri/WebView/GTK tokens).
- Strictly unidirectional DAG enforced by [`scripts/boundaries.json`](scripts/boundaries.json), [`scripts/check_boundaries.py`](scripts/check_boundaries.py), and [`scripts/lint_zig017.py`](scripts/lint_zig017.py):
  - `scene`, `text`, `shaders` -> `agora_core` (`std`, `builtin`)
  - `draw` -> `agora_core`, `zelos_scene`, `zelos_text`
  - `backend` -> `agora_core`, `zelos_draw` (the **only** SDL3 ABI consumer)
  - `zelos` (`src/root.zig`) -> all modules above
- All modules compile with `link_libc = false`. Relative parent imports (`@import("../x.zig")`) are banned.
- PureZig SPIR-V shaders (`src/shaders/ui_basic_*.zig`) compile for `spirv32-vulkan` with `.use_llvm = false` and must pass `spirv-val --target-env vulkan1.2`.

## 2. Version control: Jujutsu + Gitflow

- Use Jujutsu (`jj`) colocated with Git. One change per logical unit; describe it with `jj describe`.
- Branch / bookmark names follow Gitflow, validated by `bash scripts/gitflow.sh --check <name>`:
  `main`, `develop`, `feature/<slug>`, `release/<x.y.z>`, `hotfix/<x.y.z>`, `ai/<slug>`, `arena/<slug>`.
- **Default branch is `main`**: feature/agent PRs (`feature/*`, `ai/*`, `arena/*`) must explicitly pass `--base develop` (`gh pr create --base develop ...`); `release/*` and `hotfix/*` open PRs into `main` (merge-only, then back-merge `main -> develop`).
- Active GitHub rulesets enforce branch/tag hygiene: `protect-main` (merge-only, 4 required CI checks, PR-only admin bypass), `protect-develop` (merge/squash, 4 required CI checks, PR-only admin bypass), and `protect-release-tags` (`v*` immutable tags, no bypass).
- Release/hotfix/back-merge automation (`scripts/release.sh`), `--check-release-version`, and `--check-tag` are documented in [docs/RELEASE.md](docs/RELEASE.md).
- Agents never push to `main` / `develop` directly and never rewrite other agents' bookmarks.

## 3. Cross-Review: Author != Reviewer

- The agent/human that authored a change **must not** approve or merge it.
- A different agent (or a human) reviews the diff, re-runs `bash scripts/gate.sh`, and records the review in the PR.
- The PR template checklist ([`.github/PULL_REQUEST_TEMPLATE.md`](.github/PULL_REQUEST_TEMPLATE.md)) must be completed before merge.

## 4. Issue-Driven Development and sharded tasks

- Every change starts from a tracked issue with observable acceptance criteria; no drive-by, untracked implementation work.
- One task = one shard: copy [docs/tasks/TEMPLATE.md](docs/tasks/TEMPLATE.md) to `docs/tasks/<ID>-<slug>.md` and record `Issue`, `Status`, `Branch`, `Scope`, `Author`, and a distinct `Reviewer`.
- Never create root `TODO.md`, `PROGRESS.md`, or `memory.md` (rejected by `scripts/check-docs.py`).
- Move completed and reviewed shards to `docs/tasks/archive/`.

## 5. Coding constraints

- **Zig 0.17.1 only**: follow [docs/ZIG_017_CHEATSHEET.md](docs/ZIG_017_CHEATSHEET.md).
- **800-line limit** per file; keep nesting shallow with early `return` and helpers.
- **Memory**: tests use `std.testing.allocator` (leak count 0). Steady-state 120Hz frame paths are verified with `agora_core.ZeroAllocGuard` (`deny_alloc = true`).
- `zig fmt` clean: `./zigw fmt --check src/ build.zig build.zig.zon`.

## 6. CI inspection

Arena sandboxes cannot download raw logs (`gh run view --log` fails). Use `bash scripts/ci-logs.sh [run_id]`, which reads Check Run summaries mirrored by `scripts/publish-check-run-summary.js`.
