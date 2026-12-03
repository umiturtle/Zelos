#!/usr/bin/env python3
"""Zelos docs governance check.

- Forbids monolithic root TODO.md / PROGRESS.md / memory.md (use sharded docs/tasks/*.md).
- Each active docs/tasks/*.md shard (excluding TEMPLATE.md and archive/) must
  declare non-empty `- **Issue**:`, `- **Status**:`, `- **Branch**:`,
  `- **Scope**:`, `- **Author**:` and `- **Reviewer**:` values. Author and
  Reviewer must identify different people or agents.
- Local relative markdown links in README.md, AGENTS.md, CLAUDE.md, docs/**/*.md must resolve.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
FORBIDDEN_ROOT = ["TODO.md", "PROGRESS.md", "memory.md"]
REQUIRED_FIELDS = ["- **Issue**:", "- **Status**:", "- **Branch**:", "- **Scope**:", "- **Author**:", "- **Reviewer**:"]
LINK_RE = re.compile(r"(?<!!)\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)|!\[[^\]]*\]\(([^)\s]+)\)")
FENCE_RE = re.compile(r"^\s*(```|~~~)")


def iter_links(text: str):
    in_fence = False
    for lineno, line in enumerate(text.splitlines(), 1):
        if FENCE_RE.match(line):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        line = re.sub(r"`[^`]*`", "", line)
        for m in LINK_RE.finditer(line):
            yield lineno, m.group(1) or m.group(2)


def check_links(md: pathlib.Path, errors: list) -> None:
    for lineno, target in iter_links(md.read_text(encoding="utf-8")):
        if re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*:", target) or target.startswith("#"):
            continue
        path_part = target.split("#", 1)[0].split("?", 1)[0]
        if not path_part:
            continue
        resolved = (ROOT / path_part.lstrip("/")) if path_part.startswith("/") else (md.parent / path_part)
        if not resolved.exists():
            errors.append(f"{md.relative_to(ROOT)}:{lineno}: broken link -> {target}")


def main() -> int:
    errors: list = []
    for name in FORBIDDEN_ROOT:
        if (ROOT / name).exists():
            errors.append(f"{name}: forbidden at repo root; use docs/tasks/<ID>-<slug>.md shards")

    tasks = ROOT / "docs" / "tasks"
    shards = 0
    if tasks.is_dir():
        for f in sorted(tasks.glob("*.md")):
            if f.name == "TEMPLATE.md":
                continue
            shards += 1
            text = f.read_text(encoding="utf-8")
            values = {}
            for field in REQUIRED_FIELDS:
                value = next((line[len(field):].strip() for line in text.splitlines() if line.startswith(field)), "")
                if not value:
                    errors.append(f"{f.relative_to(ROOT)}: missing non-empty required field '{field}'")
                values[field] = value
            author = values["- **Author**:"].casefold()
            reviewer = values["- **Reviewer**:"].casefold()
            if author and reviewer and author == reviewer:
                errors.append(f"{f.relative_to(ROOT)}: Author and Reviewer must be different")

    md_files = [ROOT / n for n in ("README.md", "AGENTS.md", "CLAUDE.md") if (ROOT / n).exists()]
    if (ROOT / "docs").is_dir():
        md_files += sorted((ROOT / "docs").rglob("*.md"))
    for md in md_files:
        check_links(md, errors)

    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print(f"check-docs: OK (task shards={shards}, markdown files={len(md_files)})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
