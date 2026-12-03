#!/usr/bin/env bash
# Zelos gitflow: validate branch names and report the recommended PR base.
#
# This script NEVER creates, switches or pushes a branch. The repository owner owns the branch
# model; agents work on a single `ai/*` or `arena/*` ref per session.
#
#   scripts/gitflow.sh                 # classify the current branch (git, or jj bookmark)
#   scripts/gitflow.sh --check NAME    # validate one name (exit 1 when invalid)
#   scripts/gitflow.sh --check-pr-base BASE HEAD   # validate a PR base <- head pair (exit 1 when invalid)
#   scripts/gitflow.sh --check-pr-issue HEAD [BODY] # validate Issue reference in PR body (or $PR_BODY)
#   scripts/gitflow.sh --self-test     # run the naming, PR base, and issue tables (used by gate.sh / CI)
#   scripts/gitflow.sh --init          # write gitflow keys to .git/config (non-destructive)

set -euo pipefail

is_slug() { [[ "$1" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; }
is_version() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$ ]]; }

# Prints "<kind>|<pr-base>|<description>". The base is a recommendation, not an action.
classify() {
    local name=$1
    case "$name" in
        main)
            echo "trunk|main|the released branch; tags vX.Y.Z are cut here" ;;
        develop)
            echo "trunk|develop|integration branch for the next release" ;;
        feature/*)
            is_slug "${name#feature/}" || return 1
            echo "feature|develop|one unit of work; merge into develop" ;;
        release/*)
            local v=${name#release/}
            is_version "$v" || return 1
            echo "release|main|version freeze; tag v$v on main, then back-merge to develop" ;;
        hotfix/*)
            local v=${name#hotfix/}
            is_version "$v" || return 1
            echo "hotfix|main|urgent fix; tag v$v on main, then back-merge to develop" ;;
        ai/*)
            is_slug "${name#ai/}" || return 1
            echo "agent|develop|AI worker ref (ai-worker.yml); PR targets develop" ;;
        arena/*)
            is_slug "${name#arena/}" || return 1
            echo "agent|develop|Arena agent ref; PR targets develop" ;;
        *)
            return 1 ;;
    esac
}

pr_base_ok() {
    local base=$1 head=$2
    classify "$base" >/dev/null 2>&1 || return 1
    classify "$head" >/dev/null 2>&1 || return 1
    case "$base" in
        main) [[ "$head" == release/* || "$head" == hotfix/* ]] ;;
        develop) [[ "$head" == main || "$head" == feature/* || "$head" == arena/* || "$head" == ai/* || "$head" == release/* || "$head" == hotfix/* ]] ;;
        *) [[ "$head" != main && "$head" != develop ]] ;;
    esac
}

print_pr_base() {
    local base=$1 head=$2
    if pr_base_ok "$base" "$head"; then
        printf 'OK PR base %s <- %s\n' "$base" "$head"
    else
        echo "INVALID PR base: $base <- $head" >&2
        echo "expected: main <- release/*|hotfix/*; develop <- main|feature/*|arena/*|ai/*|release/*|hotfix/*; stacked branches may target non-trunk branches" >&2
        return 1
    fi
}

pr_issue_ok() {
    local head=$1
    local body=${2:-${PR_BODY:-}}
    case "$head" in
        release/*|main|develop)
            return 0 ;;
    esac
    local lower
    local re='(^|[^a-z0-9_])(closes|fixes|resolves|refs)[[:space:]]+#[0-9]+'
    lower=$(printf '%s' "$body" | tr '[:upper:]' '[:lower:]')
    [[ "$lower" =~ $re ]]
}

print_pr_issue() {
    local head=$1
    local body=${2:-${PR_BODY:-}}
    case "$head" in
        release/*|main|develop)
            printf 'OK PR issue link (exempt: %s)\n' "$head"
            return 0 ;;
    esac
    if pr_issue_ok "$head" "$body"; then
        printf 'OK PR issue link (%s)\n' "$head"
    else
        echo "MISSING PR issue link for $head: body must include 'Closes #<issue>', 'Fixes #<issue>', 'Resolves #<issue>', or 'Refs #<issue>'" >&2
        return 1
    fi
}

init_config() {
    git config gitflow.branch.master main
    git config gitflow.branch.develop develop
    git config gitflow.prefix.feature feature/
    git config gitflow.prefix.release release/
    git config gitflow.prefix.hotfix hotfix/
    git config gitflow.prefix.support support/
    git config gitflow.prefix.versiontag v
    echo "OK gitflow config written to .git/config (compatible with the git flow tool)"
    echo "   master=main develop=develop feature/=feature/ release/=release/ hotfix/=hotfix/"
}

self_test() {
    local ok=(
        "main" "develop"
        "feature/wave0-foundation" "feature/rpc.retry"
        "release/0.1.1" "release/1.0.0-beta.1"
        "hotfix/0.1.2"
        "ai/src-core-12345"
        "arena/c1ae6863-agora"
    )
    local bad=(
        "feature/Uppercase" "feature/" "release/beta-1.0"
        "hotfix/v1.0" "topic/thing" "main/extra" "ai/" "arena/Bad_Name" "develop2"
    )
    local name
    for name in "${ok[@]}"; do
        classify "$name" >/dev/null || { echo "FAIL: expected valid: $name" >&2; return 1; }
    done
    for name in "${bad[@]}"; do
        if classify "$name" >/dev/null 2>&1; then
            echo "FAIL: expected invalid: $name" >&2
            return 1
        fi
    done
    local ok_pairs=(
        "develop|feature/change" "develop|arena/session" "develop|ai/worker"
        "develop|release/0.2.0" "develop|hotfix/0.2.1" "develop|main"
        "main|release/0.2.0" "main|hotfix/0.2.1"
        "feature/parent|ai/worker" "arena/parent|feature/change"
    )
    local bad_pairs=(
        "main|ai/worker" "main|feature/change" "main|develop"
        "feature/parent|main" "topic/thing|ai/worker" "develop|release/beta-1.0"
    )
    local pair base head
    for pair in "${ok_pairs[@]}"; do
        IFS='|' read -r base head <<<"$pair"
        pr_base_ok "$base" "$head" || { echo "FAIL: expected valid PR base: $base <- $head" >&2; return 1; }
    done
    for pair in "${bad_pairs[@]}"; do
        IFS='|' read -r base head <<<"$pair"
        if pr_base_ok "$base" "$head" 2>/dev/null; then
            echo "FAIL: expected invalid PR base: $base <- $head" >&2
            return 1
        fi
    done
    local saved_body=${PR_BODY:-}
    PR_BODY=""
    local ok_issues=(
        "feature/x|Closes #12"
        "feature/x|summary\n\nfixes #42"
        "ai/worker|Resolves #7"
        "arena/session|Refs #9"
        "hotfix/0.2.1|Fixes #101"
        "release/0.2.1|"
        "main|"
        "develop|"
    )
    local bad_issues=(
        "feature/x|"
        "feature/x|Closes #<issue>"
        "ai/worker|no issue link here"
        "arena/session|xcloses #1"
    )
    local item body
    for item in "${ok_issues[@]}"; do
        IFS='|' read -r head body <<<"$item"
        body=$(printf '%b' "$body")
        pr_issue_ok "$head" "$body" || { PR_BODY=$saved_body; echo "FAIL: expected valid PR issue link: $item" >&2; return 1; }
    done
    for item in "${bad_issues[@]}"; do
        IFS='|' read -r head body <<<"$item"
        if pr_issue_ok "$head" "$body" 2>/dev/null; then
            PR_BODY=$saved_body
            echo "FAIL: expected invalid PR issue link: $item" >&2
            return 1
        fi
    done
    PR_BODY=$saved_body
    echo "OK gitflow names=${#ok[@]} rejected=${#bad[@]} bases=${#ok_pairs[@]} base-rejected=${#bad_pairs[@]} issues=${#ok_issues[@]} issue-rejected=${#bad_issues[@]}"
}

current_branch() {
    local b
    b=$(git branch --show-current 2>/dev/null || true)
    if [ -z "$b" ] && command -v jj >/dev/null 2>&1; then
        b=$(jj log -r @ --no-graph -T 'bookmarks.map(|x| x.name()).join(" ")' 2>/dev/null | awk '{print $1}' || true)
        [ -n "$b" ] || b=$(jj log -r @- --no-graph -T 'bookmarks.map(|x| x.name()).join(" ")' 2>/dev/null | awk '{print $1}' || true)
    fi
    echo "$b"
}

usage_names="main | develop | feature/<slug> | release/<x.y.z> | hotfix/<x.y.z> | ai/<slug> | arena/<slug>"

case "${1:-}" in
    --self-test)
        self_test ;;
    --init)
        init_config ;;
    --check-pr-base)
        base=${2:?usage: gitflow.sh --check-pr-base <base> <head>}
        head=${3:?usage: gitflow.sh --check-pr-base <base> <head>}
        print_pr_base "$base" "$head" ;;
    --check-pr-issue)
        head=${2:?usage: gitflow.sh --check-pr-issue <head> [pr_body]}
        print_pr_issue "$head" "${3:-}" ;;
    --check)
        name=${2:?usage: gitflow.sh --check <branch-name>}
        if info=$(classify "$name"); then
            IFS='|' read -r kind base description <<<"$info"
            printf 'OK %s (%s) -> base %s — %s\n' "$name" "$kind" "$base" "$description"
        else
            echo "INVALID branch name: $name" >&2
            echo "expected: $usage_names" >&2
            exit 1
        fi ;;
    "")
        current=$(current_branch)
        [ -n "$current" ] || { echo "error: detached HEAD and no jj bookmark on @" >&2; exit 1; }
        if info=$(classify "$current"); then
            IFS='|' read -r kind base description <<<"$info"
            printf 'branch: %s (%s)\nPR base: %s\n%s\n' "$current" "$kind" "$base" "$description"
        else
            echo "INVALID branch name: $current (expected: $usage_names)" >&2
            exit 1
        fi ;;
    *)
        echo "usage: gitflow.sh [--check NAME] [--check-pr-base BASE HEAD] [--check-pr-issue HEAD [BODY]] [--self-test] [--init]" >&2
        exit 2 ;;
esac
