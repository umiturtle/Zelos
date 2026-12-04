#!/usr/bin/env bash
# Zelos release cycle manager: status, verification, branch prep, tagging, and back-merge.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SEMVER_RE='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?$'
SELF_TEST_TMP=""

usage() {
  cat <<'EOF'
Usage: scripts/release.sh <subcommand> [args]
  --status                      Show versions, branch/tag state, and back-merge status
  --verify <x.y.z>              Verify version sync (build.zig.zon/src/root.zig/CHANGELOG.md) + gate.sh
  --prepare <x.y.z> [--hotfix]  Cut release/<x.y.z> (develop) or hotfix/<x.y.z> (main) and bump version
  --tag <x.y.z>                 Verify origin/main (build.zig.zon, src/root.zig, CHANGELOG.md), tag & push v<x.y.z>
  --back-merge [<x.y.z>]        Open main -> develop PR when origin/main is not an ancestor of origin/develop
  --self-test                   Non-destructively verify version checks and bump logic
  -h, --help                    Show this help message
EOF
}

validate_semver() { [[ "${1:-}" =~ $SEMVER_RE ]] || { echo "ERROR: invalid SemVer '${1:-}' (expected x.y.z[-pre] without 'v')" >&2; return 1; }; }
read_zon_text_version() { python3 -c 'import re,sys; m=re.search(r"\.version\s*=\s*\"([^\"]+)\"", sys.argv[1]); print(m.group(1) if m else sys.exit(1))' "$1"; }

py_release_tool() {
  python3 - "$ROOT" "$@" <<'PY'
import datetime, pathlib, re, subprocess, sys
fail = lambda msg: (_ for _ in ()).throw(SystemExit(f"ERROR: {msg}"))
def load_source(src):
    if src.startswith("dir:"):
        d = pathlib.Path(src[4:]); cl = d / "CHANGELOG.md"
        return (d / "build.zig.zon").read_text("utf-8"), (d / "src/root.zig").read_text("utf-8"), cl.read_text("utf-8") if cl.is_file() else None
    g = lambda f: subprocess.check_output(["git", "show", f"{src}:{f}"], text=True)
    has_cl = subprocess.run(["git", "cat-file", "-e", f"{src}:CHANGELOG.md"], stderr=subprocess.DEVNULL).returncode == 0
    return g("build.zig.zon"), g("src/root.zig"), g("CHANGELOG.md") if has_cl else None
def validate(ver, zon_t, root_t, cl_t, req_cl):
    core, _, exp_pre = ver.partition("-")
    mz = re.search(r'\.version\s*=\s*"([^"]+)"', zon_t)
    (mz and mz.group(1) == ver) or fail(f"build.zig.zon version '{mz.group(1) if mz else '?'}' != '{ver}'")
    mb = re.search(r"pub\s+const\s+version\s*=\s*std\.SemanticVersion\s*\{([^}]*)\}", root_t, re.S)
    mb or fail("missing std.SemanticVersion block in src/root.zig")
    blk = mb.group(1)
    vals = [re.search(rf"\.{k}\s*=\s*(\d+)", blk) for k in ("major", "minor", "patch")]
    (all(vals) and ".".join(str(int(v.group(1))) for v in vals) == core) or fail("src/root.zig SemanticVersion core mismatch")
    mp = re.search(r'\.pre\s*=\s*(null|"([^"]*)")', blk)
    if exp_pre: (mp and mp.group(1) != "null" and mp.group(2) == exp_pre) or fail(f'src/root.zig .pre must be "{exp_pre}"')
    elif mp and mp.group(1) != "null": fail(f'src/root.zig unexpected .pre = "{mp.group(2)}"')
    for name, exp in zip(("major", "minor", "patch"), (int(x) for x in core.split("."))):
        mt = re.search(rf"try\s+testing\.expectEqual\(@as\(usize,\s*(\d+)\),\s*version\.{name}\)", root_t)
        (mt and int(mt.group(1)) == exp) or fail(f"src/root.zig test version.{name} mismatch")
    (not req_cl or cl_t is not None) or fail("CHANGELOG.md is required")
    (cl_t is None or re.search(rf"^## \[v?{re.escape(ver)}\]", cl_t, re.M)) or fail(f"CHANGELOG.md missing '## [{ver}]' heading")
def transform(ver, zon_t, root_t, cl_t):
    core, _, exp_pre = ver.partition("-")
    maj, min_, pat = (int(x) for x in core.split("."))
    nz_t, nz = re.subn(r'(\.version\s*=\s*)"[^"]+"', rf'\g<1>"{ver}"', zon_t, count=1)
    nz == 1 or fail("could not update .version in build.zig.zon")
    def repl_blk(m):
        b = m.group(0)
        for k, val in (("major", maj), ("minor", min_), ("patch", pat)):
            b, c = re.subn(rf"(\.{k}\s*=\s*)\d+", rf"\g<1>{val}", b, count=1)
            c == 1 or fail(f"could not update .{k} in src/root.zig")
        has_pre = re.search(r'\.pre\s*=\s*(?:null|"[^"]*")', b)
        if exp_pre and has_pre: b, _ = re.subn(r'(\.pre\s*=\s*)(?:null|"[^"]*")', rf'\g<1>"{exp_pre}"', b, count=1)
        elif exp_pre:
            b, c = re.subn(r"(\.patch\s*=\s*\d+,?)", rf'\1\n    .pre = "{exp_pre}",', b, count=1)
            c == 1 or fail("could not insert .pre in src/root.zig")
        elif has_pre: b = re.sub(r"\n?[ \t]*\.pre\s*=\s*(?:null|\"[^\"]*\"),?", "", b)
        return b
    nr_t, nb = re.subn(r"pub\s+const\s+version\s*=\s*std\.SemanticVersion\s*\{[^}]*\}", repl_blk, root_t, count=1, flags=re.S)
    nb == 1 or fail("missing std.SemanticVersion block in src/root.zig")
    for name, val in (("major", maj), ("minor", min_), ("patch", pat)):
        nr_t, c = re.subn(rf"(try\s+testing\.expectEqual\(@as\(usize,\s*)\d+(\),\s*version\.{name}\))", rf"\g<1>{val}\g<2>", nr_t, count=1)
        c == 1 or fail(f"could not update version.{name} test assertion")
    ncl_t = cl_t
    if cl_t is not None and not re.search(rf"^## \[v?{re.escape(ver)}\]", cl_t, re.M):
        ncl_t, nc = re.subn(r"^(## \[Unreleased\])[^\S\n]*$", rf"\1\n\n## [{ver}] - {datetime.date.today().isoformat()}", cl_t, count=1, flags=re.M)
        nc == 1 or fail("CHANGELOG.md missing '## [Unreleased]' heading")
    validate(ver, nz_t, nr_t, ncl_t, cl_t is not None)
    return nz_t, nr_t, ncl_t
mode, src, ver = sys.argv[2], sys.argv[3], sys.argv[4]
zon_t, root_t, cl_t = load_source(src)
if mode == "verify": validate(ver, zon_t, root_t, cl_t, not src.startswith("dir:"))
elif mode == "prepare":
    nz, nr, ncl = transform(ver, zon_t, root_t, cl_t)
    if sys.argv[5] == "write":
        d = pathlib.Path(sys.argv[6])
        (d / "build.zig.zon").write_text(nz, "utf-8"); (d / "src/root.zig").write_text(nr, "utf-8")
        if ncl is not None: (d / "CHANGELOG.md").write_text(ncl, "utf-8")
PY
}

cmd_status() {
  local cur branch latest_tag
  cur=$(read_zon_text_version "$(cat "$ROOT/build.zig.zon")")
  branch=$(git branch --show-current 2>/dev/null || true); branch=${branch:-detached}
  latest_tag=$(git describe --tags --abbrev=0 2>/dev/null || echo "(none)")
  echo "=== Zelos Release Status ==="
  echo "build.zig.zon version : $cur"
  echo "Current branch        : $branch"
  echo "Latest tag            : $latest_tag"
  bash "$ROOT/scripts/gitflow.sh" --check-tag "v$cur" 2>&1 || true
  if git rev-parse --verify origin/main >/dev/null 2>&1 && git rev-parse --verify origin/develop >/dev/null 2>&1; then
    git merge-base --is-ancestor origin/main origin/develop && echo "Back-merge status     : OK (origin/main is ancestor of origin/develop)" || echo "Back-merge status     : PENDING (origin/main has commits not in origin/develop)"
  fi
  command -v gh >/dev/null 2>&1 && gh pr list --state open --json number,headRefName,baseRefName,title --jq '.[] | select(.headRefName == "main" or (.headRefName | startswith("release/")) or (.headRefName | startswith("hotfix/"))) | "Open PR #\(.number): \(.headRefName) -> \(.baseRefName) (\(.title))"' 2>/dev/null || true
}

cmd_verify() {
  local ver=${1:?missing <x.y.z>}
  validate_semver "$ver"
  bash "$ROOT/scripts/gitflow.sh" --check-tag "v$ver"
  py_release_tool verify "dir:$ROOT" "$ver"
  bash "$ROOT/scripts/gate.sh"
}

cmd_prepare() {
  local ver=${1:?missing <x.y.z>} hotfix=0
  [[ "${2:-}" == "--hotfix" ]] && hotfix=1
  [[ -z "${2:-}" || "$hotfix" -eq 1 ]] || { echo "ERROR: unknown option '${2}'" >&2; exit 2; }
  validate_semver "$ver"
  [[ -z "$(git status --porcelain)" ]] || { echo "ERROR: working tree must be clean before --prepare" >&2; exit 1; }
  local base="develop" prefix="release"
  (( hotfix )) && { base="main"; prefix="hotfix"; }
  local branch="${prefix}/${ver}" tag="v${ver}"
  git fetch --no-tags origin "$base"
  [[ -z "$(git rev-parse -q --verify "refs/tags/$tag" 2>/dev/null || true)" && -z "$(git ls-remote --tags origin "refs/tags/$tag")" ]] || { echo "ERROR: tag $tag already exists" >&2; exit 1; }
  [[ -z "$(git rev-parse -q --verify "refs/heads/$branch" 2>/dev/null || true)" && -z "$(git ls-remote --heads origin "refs/heads/$branch")" ]] || { echo "ERROR: branch $branch already exists" >&2; exit 1; }
  py_release_tool prepare "origin/$base" "$ver" dry "$ROOT"
  git checkout -b "$branch" "origin/$base"
  py_release_tool prepare "origin/$base" "$ver" write "$ROOT"
  bash "$ROOT/scripts/gitflow.sh" --check-release-version "$branch"
  echo "Prepared $branch from origin/$base for version $ver. Review CHANGELOG.md, run 'bash scripts/release.sh --verify $ver', commit, push, and open PR (--base main)."
}

cmd_tag() {
  local ver=${1:?missing <x.y.z>} tag sha
  validate_semver "$ver"
  tag="v${ver}"
  git fetch origin main --tags
  [[ -z "$(git rev-parse -q --verify "refs/tags/$tag" 2>/dev/null || true)" && -z "$(git ls-remote --tags origin "refs/tags/$tag")" ]] || { echo "ERROR: tag $tag already exists (protect-release-tags)" >&2; exit 1; }
  py_release_tool verify "origin/main" "$ver"
  sha=$(git rev-parse origin/main)
  git tag -a "$tag" "$sha" -m "Release $tag"
  git push origin "$tag"
  echo "OK created and pushed annotated tag $tag at origin/main ($sha)"
}

cmd_back_merge() {
  local ver=${1:-} main_zon existing
  git fetch --no-tags origin main develop
  if [[ -z "$ver" ]]; then
    main_zon=$(git show origin/main:build.zig.zon)
    ver=$(read_zon_text_version "$main_zon")
  fi
  validate_semver "$ver"
  git merge-base --is-ancestor origin/main origin/develop && { echo "OK: origin/main is already an ancestor of origin/develop (no back-merge needed)"; return 0; }
  existing=$(gh pr list --base develop --head main --state open --json url --jq '.[0].url // empty' 2>/dev/null || true)
  [[ -n "$existing" ]] && { echo "OK: back-merge PR already open: $existing"; return 0; }
  gh pr create --base develop --head main --title "chore: back-merge v${ver} to develop" --body "Gitflow back-merge of \`main\` (v${ver}) into \`develop\` after release."
}

cmd_self_test() {
  local cur bad
  cur=$(read_zon_text_version "$(cat "$ROOT/build.zig.zon")")
  validate_semver "$cur"
  bash "$ROOT/scripts/gitflow.sh" --check-tag "v$cur" >/dev/null
  py_release_tool verify "dir:$ROOT" "$cur"
  for bad in "99.99.99" "v$cur" "01.0.0" "0.2.0-01" "0.2.0-" "not-a-version" ""; do
    if validate_semver "$bad" 2>/dev/null && bash "$ROOT/scripts/gitflow.sh" --check-tag "v$bad" >/dev/null 2>&1; then
      echo "FAIL: bogus version '$bad' unexpectedly passed" >&2; return 1
    fi
  done
  SELF_TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/zelos-release.XXXXXX")
  trap 'rm -rf "${SELF_TEST_TMP:-}"' EXIT RETURN
  mkdir -p "$SELF_TEST_TMP/src"
  cp "$ROOT/build.zig.zon" "$ROOT/CHANGELOG.md" "$SELF_TEST_TMP/"
  cp "$ROOT/src/root.zig" "$SELF_TEST_TMP/src/root.zig"
  py_release_tool prepare "dir:$SELF_TEST_TMP" "9.8.7-rc.1" write "$SELF_TEST_TMP"
  py_release_tool verify "dir:$SELF_TEST_TMP" "9.8.7-rc.1"
  if py_release_tool verify "dir:$SELF_TEST_TMP" "9.8.7" >/dev/null 2>&1; then echo "FAIL: .pre mismatch accepted" >&2; return 1; fi
  py_release_tool prepare "dir:$SELF_TEST_TMP" "9.8.7" write "$SELF_TEST_TMP"
  py_release_tool verify "dir:$SELF_TEST_TMP" "9.8.7"
  if py_release_tool verify "dir:$SELF_TEST_TMP" "9.8.7-rc.1" >/dev/null 2>&1; then echo "FAIL: missing .pre accepted" >&2; return 1; fi
  python3 -c 'import pathlib,re,sys; t=pathlib.Path(sys.argv[1]).read_text("utf-8"); assert re.search(r"^## \[9\.8\.7-rc\.1\] - \d{4}-\d{2}-\d{2}\n\n", t, re.M); assert re.search(r"^## \[9\.8\.7\] - \d{4}-\d{2}-\d{2}\n\n", t, re.M)' "$SELF_TEST_TMP/CHANGELOG.md"
  echo "OK release.sh self-test (version=$cur, non-destructive bumps=9.8.7-rc.1->9.8.7)"
}

case "${1:-}" in
  --status) cmd_status ;;
  --verify) cmd_verify "${2:-}" ;;
  --prepare) shift; [[ $# -ge 1 && $# -le 2 ]] || { usage >&2; exit 2; }; cmd_prepare "$@" ;;
  --tag) cmd_tag "${2:-}" ;;
  --back-merge) cmd_back_merge "${2:-}" ;;
  --self-test) cmd_self_test ;;
  -h|--help|"") usage ;;
  *) echo "ERROR: unknown subcommand '${1}'" >&2; usage >&2; exit 2 ;;
esac
