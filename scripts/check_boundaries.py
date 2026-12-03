#!/usr/bin/env python3
"""Configurable unidirectional module DAG and domain-boundary checker."""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULTS = {
    "max_lines": 800,
    "dag": {"core": ["std", "builtin"]},
    "forbidden_tokens": ["nle_core", "nle_capi", "sdl3", "waveform", "video_nv12", "zts_", "tauri", "webkit", "webview2", "gtk"],
}
STRING = r'"(?:\\.|[^"\\\n])*"'
# Match other strings too, to avoid seeing an import in a diagnostic literal.
IMPORT_RE = re.compile(rf"@import\s*\(\s*({STRING})\s*,?\s*\)|{STRING}")
EXTERN_NAME_RE = re.compile(rf"\b(?:extern\s+|(?:library_name|name)\s*=\s*)({STRING})|{STRING}")


def load_config():
    config_path = ROOT / "scripts" / "boundaries.json"
    if not config_path.exists():
        return DEFAULTS
    try:
        with config_path.open(encoding="utf-8") as f:
            supplied = json.load(f)
        config = dict(DEFAULTS)
        config.update(supplied)
        config["dag"] = supplied.get("dag", DEFAULTS["dag"])
        return config
    except (OSError, json.JSONDecodeError, TypeError) as exc:
        print(f"check_boundaries: invalid boundaries.json: {exc}", file=sys.stderr)
        raise SystemExit(2)


def remove_comments(text: str) -> str:
    """Mask line and nested block comments while preserving strings and line numbers."""
    out, i, state, depth = [], 0, "code", 0
    while i < len(text):
        ch = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""
        if state == "line":
            if ch == "\n":
                out.append("\n")
                state = "code"
            else:
                out.append(" ")
            i += 1
        elif state == "block":
            if ch == "/" and nxt == "*":
                depth += 1
                out.extend("  ")
                i += 2
            elif ch == "*" and nxt == "/":
                depth -= 1
                out.extend("  ")
                i += 2
                if depth == 0:
                    state = "code"
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
        elif state == "string":
            out.append(ch)
            if ch == "\\" and i + 1 < len(text):
                out.append(text[i + 1])
                i += 2
            else:
                if ch == '"':
                    state = "code"
                i += 1
        else:
            if ch == "/" and nxt == "/":
                out.extend("  ")
                i += 2
                state = "line"
            elif ch == "/" and nxt == "*":
                out.extend("  ")
                i += 2
                state, depth = "block", 1
            else:
                out.append(ch)
                if ch == '"':
                    state = "string"
                i += 1
    return "".join(out)


def compile_token(tok: str) -> re.Pattern:
    """Match a token bounded by non-alphanumerics; `_` counts as a boundary (SDL3_Init, gtk_window_new).

    Tokens ending in `_` are prefixes (zts_ matches zts_handle_tag)."""
    return re.compile(r"(?<![A-Za-z0-9])" + re.escape(tok) + ("" if tok.endswith("_") else r"(?![A-Za-z0-9])"),
                      re.IGNORECASE)


def check_acyclic(dag: dict, aliases: dict | None = None) -> list:
    aliases = aliases or {}
    errors, state = [], {}

    def visit(node, stack):
        if state.get(node) == 1:
            errors.append(f"[DAG] cycle detected: {' -> '.join(stack + [node])}")
            return
        if state.get(node) == 2:
            return
        state[node] = 1
        for dep in dag.get(node, []):
            dep = aliases.get(dep, dep)
            if dep in dag:
                visit(dep, stack + [node])
        state[node] = 2

    for node in dag:
        visit(node, [])
    return errors


def main() -> int:
    config = load_config()
    src_dir = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "src")
    dag = config.get("dag", DEFAULTS["dag"])
    aliases = {name: name for name in dag}
    aliases["agora_core"] = "core"
    aliases.update(config.get("aliases", {}))
    allowed_modules = {name: set(deps) for name, deps in dag.items()}
    allowed_modules["<root>"] = set(config.get("root_imports", ["std", "builtin", "agora_core"]))
    errors = check_acyclic(dag, aliases)
    forbidden = [compile_token(str(token))
                 for token in config.get("forbidden_tokens", DEFAULTS["forbidden_tokens"])]
    backend_only = [compile_token(token) for token in config.get("backend_only_tokens", [])]
    if not src_dir.is_dir():
        print(f"check_boundaries: missing source directory {src_dir}", file=sys.stderr)
        return 1
    src_root = src_dir.resolve()
    for path in sorted(src_dir.rglob("*.zig")):
        rel = path.relative_to(src_dir)
        module = rel.parts[0] if len(rel.parts) > 1 else "<root>"
        allowed = allowed_modules.get(module)
        if allowed is None:
            errors.append(f"{path}: [DAG] module '{module}' is not declared in boundaries.json")
            continue
        original = remove_comments(path.read_text(encoding="utf-8"))
        # Keep quoted Zig identifiers, but mask string payloads.
        code = re.sub(STRING, lambda m: m[0] if m.start() and original[m.start() - 1] == "@" else '""', original)
        blocked = forbidden if module == "backend" else forbidden + backend_only
        for lineno, line in enumerate(code.splitlines(), 1):
            for token in blocked:
                if token.search(line):
                    errors.append(f"{path}:{lineno}: [BOUNDARY] forbidden identifier {token.pattern!r} in {module}")
        if module != "backend":
            for match in EXTERN_NAME_RE.finditer(original):
                if match[1] and any(token.search(match[1]) for token in backend_only):
                    lineno = original.count("\n", 0, match.start()) + 1
                    errors.append(f"{path}:{lineno}: [BOUNDARY] SDL3 ABI symbol or library outside backend: {match[1]}")
        for match in IMPORT_RE.finditer(original):
            if match[1] is None:
                continue
            target = match[1][1:-1]
            lineno = original.count("\n", 0, match.start()) + 1
            if any(token.search(target) for token in blocked):
                errors.append(f"{path}:{lineno}: [BOUNDARY] forbidden import target {target!r}")
            if target.endswith((".zig", ".zon")):
                local = pathlib.PurePosixPath(target)
                if ".." in local.parts or "\\" in target or pathlib.PureWindowsPath(target).drive or local.is_absolute():
                    errors.append(f"{path}:{lineno}: [DAG] imports must be local without '..' or escapes ({target})")
                    continue
                resolved = (path.parent / target).resolve()
                module_root = src_root if module == "<root>" else src_root / module
                if not resolved.is_relative_to(module_root) or (module == "<root>" and resolved.parent != src_root):
                    errors.append(f"{path}:{lineno}: [DAG] import other modules by name ({target})")
                continue
            if target not in allowed:
                errors.append(f"{path}:{lineno}: [DAG] '{module}' -> '{target}' is not allowed (allowed: {sorted(allowed)})")
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print("check_boundaries: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
