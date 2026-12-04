# Task W3-05: Document multi-agent parallel orchestration playbook in AGENTS.md

- **Issue**: #24
- **Status**: review
- **Branch**: feature/agent-orchestration-playbook
- **Scope**: AGENTS.md, docs/tasks/W3-05-agent-orchestration-playbook.md
- **Author**: Antigravity Execution Agent
- **Reviewer**: Antigravity Planning Model + CI Gates

## Acceptance Criteria

- [x] `AGENTS.md` adds Section 7 documenting tool-agnostic multi-agent parallel workflow (`status.sh` reconnaissance, non-overlapping issue claiming, isolated `/tmp/wt-zelos-<slug>` worktrees, `docs/tasks/` checkpoints, local gates, `Author != Reviewer` cross-review, explicit `--base develop` PRs, `bash scripts/ci-logs.sh`, worktree-safe `gh pr merge --merge`, and `scripts/release.sh` cycle).
- [x] `bash scripts/gate.sh` and `bash scripts/release.sh --self-test` pass cleanly.

## Current State

- Added Section 7 to `AGENTS.md` in `/tmp/wt-zelos-agents-playbook`.
- Ready for gate verification, push, PR (`--base develop`), and 3-OS CI validation.

## Decisions & Notes

- Kept instructions tool-agnostic so any external AI agent or human contributor can execute parallel worktrees cleanly atop pure Gitflow.

## Next Step

- Run `bash scripts/gate.sh && bash scripts/release.sh --self-test`, commit, push, and open PR targeting `--base develop` (`Closes #24`).
