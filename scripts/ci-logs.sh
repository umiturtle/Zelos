#!/usr/bin/env bash
set -euo pipefail

# Read Check Run summaries (API) instead of downloadable raw logs, which may be blocked in sandboxes.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
command -v gh >/dev/null || { echo "gh CLI is required" >&2; exit 2; }
REPO_SLUG="${GITHUB_REPOSITORY:-}"
if [[ -z "$REPO_SLUG" ]]; then
  remote="$(git remote get-url origin 2>/dev/null || true)"
  REPO_SLUG="$(sed -nE 's#.*github\.com[:/]([^/]+/[^/.]+)(\.git)?$#\1#p' <<< "$remote")"
fi
[[ -n "$REPO_SLUG" ]] || { echo "Could not determine GitHub owner/repository" >&2; exit 2; }
BRANCH="$(git branch --show-current 2>/dev/null || true)"
if [[ -z "$BRANCH" ]] && command -v jj >/dev/null 2>&1; then
  BRANCH="$(jj log -r @ --no-graph -T 'bookmarks.map(|x| x.name()).join(" ")' 2>/dev/null | awk '{print $1}' || true)"
  [[ -n "$BRANCH" ]] || BRANCH="$(jj log -r @- --no-graph -T 'bookmarks.map(|x| x.name()).join(" ")' 2>/dev/null | awk '{print $1}' || true)"
fi
RUN_ID="${1:-}"
if [[ -z "$RUN_ID" ]]; then
  RUN_ID="$(gh api "repos/${REPO_SLUG}/actions/runs" --method GET -f "branch=$BRANCH" -f per_page=1 --jq '.workflow_runs[0].id // empty')"
fi
[[ -n "$RUN_ID" ]] || { echo "No workflow runs found for branch '${BRANCH:-unknown}'." >&2; exit 1; }
python3 - "$REPO_SLUG" "$RUN_ID" <<'PY'
import json, re, subprocess, sys
repo, run_id = sys.argv[1:]
def api(path):
    return json.loads(subprocess.check_output(["gh", "api", path], text=True))
run = api(f"repos/{repo}/actions/runs/{run_id}")
print(f"Run #{run_id}: {run.get('name')} | {run.get('head_branch')} | {run.get('status')}/{run.get('conclusion')}\n{run.get('html_url')}\n")
for job in api(f"repos/{repo}/actions/runs/{run_id}/jobs?per_page=100").get("jobs", []):
    print(f"=== {job['name']} ({job['status']}/{job.get('conclusion')}) ===")
    for step in job.get("steps", []):
        mark = {"success": "OK", "failure": "FAIL", "skipped": "SKIP"}.get(step.get("conclusion"), step.get("status", ""))
        print(f"  [{mark:<4}] {step['name']}")
    check = re.search(r"/check-runs/(\d+)$", job.get("check_run_url") or "")
    check_id = check[1] if check else job["id"]
    summary = (api(f"repos/{repo}/check-runs/{check_id}").get("output") or {}).get("summary") or ""
    if summary.strip():
        print("\n--- Check Run summary / captured output ---\n" + summary.strip())
PY
