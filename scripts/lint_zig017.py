#!/usr/bin/env python3
"""Zelos: Zig 0.17.1 banned syntax + 800-line limit + module boundary lint (runs in ~0.1s)."""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_CONFIG = {"max_lines": 800, "dag": {"core": ["std", "builtin"]}, "root_imports": ["std", "builtin", "agora_core"]}


def load_config():
    path = ROOT / "scripts" / "boundaries.json"
    if not path.exists():
        return DEFAULT_CONFIG
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        result = dict(DEFAULT_CONFIG)
        result.update(data)
        return result
    except (OSError, json.JSONDecodeError, TypeError) as exc:
        print(f"lint_zig017: invalid boundaries.json: {exc}", file=sys.stderr)
        raise SystemExit(2)


CONFIG = load_config()
MAX_LINES = int(CONFIG.get("max_lines", 800))
ZIG017_RULES = [
    (r"\.link_libc\s*=\s*true\b", "Zelos modules must use link_libc = false"),
    (r"@cImport\b", "@cImport is removed; use minimal extern \"c\" declarations"),
    (r"\baddTranslateC\b", "b.addTranslateC is banned (+50s cold penalty); use extern \"c\""),
    (r"\bstd\.fmt\.allocPrint\b", "use allocator.print(...)"),
    (r"\bstd\.fmt\.bufPrint\b", "use std.mem.print(&buf, ...)"),
    (r"\bDebugAllocator\b", "use std.heap.SafeAllocator"),
    (r"\bstackFallback\b", "use std.heap.BufferFirstAllocator"),
    (r"\.initEmpty\s*\(", "use a type annotation + .empty literal"),
    (r"\bgetLastOrNull\s*\(", "use list.last()"),
    (r"\bbuiltin\.mode\b", "use builtin.optimize (std.lang.Optimize)"),
    (r"\bstd\.builtin\b", "use std.lang"),
    (r"\bstd\.gpu\b", "use std.spirv"),
    (r"@intFromEnum\b", "use @backingInt"),
    (r"@enumFromInt\b", "use @fromBackingInt"),
    (r"\]\w*\{[^}]*\}\s*\*\*\s*\w+", "array repetition [1]T{v} ** N: use @splat(v)"),
    (r"\berrdefer\s*\|", "errdefer |err| is removed; use catch |err| { ...; return err; }"),
    (r"\bmakeFn\b", "use b.addRunArtifact + run.addPassthruArgs()"),
    (r"\bb\.args\b", "use run.addPassthruArgs()"),
    (r"\bstd\.Io\.Evented\b", "use std.Io.Threaded"),
    (r"@typeInfo\([^)]*\)\.@\"struct\"\.fields\b", "use SoA .field_names / .field_types / .field_attrs"),
]
# Zelos module DAG.
ALLOWED_IMPORTS = {name: set(deps) for name, deps in CONFIG.get("dag", DEFAULT_CONFIG["dag"]).items()}
ROOT_ALLOWED = set(CONFIG.get("root_imports", DEFAULT_CONFIG["root_imports"]))
IMPORT_RE = re.compile(r'@import\("([^"]+)"\)')


def strip_comment(line: str) -> str:
    return line.split("//", 1)[0]


def lint_file(f: pathlib.Path, src_dir: pathlib.Path, errors: list) -> None:
    lines = f.read_text(encoding="utf-8").splitlines()
    if len(lines) > MAX_LINES:
        errors.append(f"{f}: [SIZE] {len(lines)} lines > {MAX_LINES} line limit")
    try:
        rel = f.relative_to(src_dir)
        mod = rel.parts[0] if len(rel.parts) > 1 else "<root>"
    except ValueError:
        mod = None
    allowed = ROOT_ALLOWED if mod == "<root>" else ALLOWED_IMPORTS.get(mod)
    for lineno, line in enumerate(lines, 1):
        code = strip_comment(line)
        for pat, msg in ZIG017_RULES:
            if re.search(pat, code):
                errors.append(f"{f}:{lineno}: [ZIG017] {msg}")
        for m in IMPORT_RE.finditer(code):
            t = m.group(1)
            if t.endswith((".zig", ".zon", ".spv")):
                if ".." in pathlib.PurePosixPath(t).parts:
                    errors.append(f"{f}:{lineno}: [BOUNDARY] relative parent import '..' is banned ({t})")
            elif allowed is not None and t not in allowed:
                errors.append(f"{f}:{lineno}: [BOUNDARY] '{mod}' may not import '{t}' (allowed: {sorted(allowed)})")


def main() -> int:
    targets = [pathlib.Path(p) for p in (sys.argv[1:] or ["src", "build.zig"])]
    src_dir = pathlib.Path("src")
    errors: list = []
    for t in targets:
        if not t.exists():
            continue
        files = [t] if t.is_file() else sorted(t.rglob("*.zig"))
        base = t if t.is_dir() else src_dir
        for f in files:
            lint_file(f, base, errors)
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print("lint_zig017: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
