#!/usr/bin/env bash
# Zelos working-copy and task status (Jujutsu + Git aware). Uses existing
# local remote refs; it does not fetch or change branches.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

HAS_JJ=0
if command -v jj >/dev/null 2>&1 && [[ -d .jj ]]; then HAS_JJ=1; fi

if (( HAS_JJ )); then
  CUR="$(jj log -r @ --no-graph -T 'bookmarks.map(|x| x.name()).join(" ")' 2>/dev/null || true)"
  [[ -z "$CUR" ]] && CUR="$(jj log -r @- --no-graph -T 'bookmarks.map(|x| x.name()).join(" ")' 2>/dev/null || true)"
  CUR="${CUR:-(no bookmark)}"
  echo "=== Zelos Agent Status (jj bookmark: ${CUR}) ==="
  jj status 2>/dev/null || true
  echo "--- Recent changes ---"
  jj log -r '::@' --limit 5 2>/dev/null || true
else
  CUR="$(git branch --show-current 2>/dev/null || true)"
  CUR="${CUR:-detached}"
  echo "=== Zelos Agent Status (git branch: ${CUR}) ==="
  git status -s || true
fi

echo "--- Gitflow ---"
bash scripts/gitflow.sh 2>&1 || true

echo "--- Active Tasks (docs/tasks/*.md, excluding TEMPLATE.md and archive/) ---"
shopt -s nullglob
found=0
for f in docs/tasks/*.md; do
  [[ "$(basename "$f")" == "TEMPLATE.md" ]] && continue
  found=1
  st="$(grep -m1 '^- \*\*Status\*\*:' "$f" | sed 's/^- \*\*Status\*\*: *//' || true)"
  br="$(grep -m1 '^- \*\*Branch\*\*:' "$f" | sed 's/^- \*\*Branch\*\*: *//' || true)"
  sc="$(grep -m1 '^- \*\*Scope\*\*:' "$f" | sed 's/^- \*\*Scope\*\*: *//' || true)"
  echo "  $(basename "$f"): status=${st:-?} branch=${br:-?} scope=${sc:-?}"
done
(( found )) || echo "  (none)"

echo "--- Remote Parallel Branches ---"
git for-each-ref --sort=-committerdate --format='  %(refname:short) (%(committerdate:relative))' refs/remotes/origin/ 2>/dev/null \
  | grep -vE 'origin/(HEAD|main)$' || echo "  (none)"
