#!/usr/bin/env python3
"""Audit Zelos binaries and SPIR-V shaders for cross-OS leaks, stripping, libc, and size budgets.

Usage:
  python3 scripts/check-binary-opt.py --self-test
  python3 scripts/check-binary-opt.py \\
    --artifact zelos-bench-linux-x86_64:linux:zig-out/bin/zelos_bench:524288 \\
    --shader zig-out/shaders/ui_basic_vs.spv:12288 \\
    --require-stripped --require-no-libc --require-spirv-val
"""

from __future__ import annotations

import argparse
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

COMMON_FORBIDDEN = (
    b"WebView2",
    b"CoreWebView2",
    b"WKWebView",
    b"libgtk-3.so",
    b"nle_",
)

OS_FORBIDDEN = {
    "linux": (b"SDL3.dll", b"libSDL3.dylib", b"libSDL3.0.dylib"),
    "macos": (b"SDL3.dll", b"libSDL3.so", b"libSDL3.so.0"),
    "windows": (b"libSDL3.so", b"libSDL3.so.0", b"libSDL3.dylib", b"libSDL3.0.dylib"),
}

ELF_DEBUG_SECTIONS = (".debug_info", ".debug_line", ".debug_abbrev", ".symtab")
SPIRV_MAGIC_LE = b"\x03\x02\x23\x07"


def run_tool(cmd: list[str]) -> str:
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if res.returncode != 0:
        msg = res.stderr.strip() or res.stdout.strip() or f"exit {res.returncode}"
        raise RuntimeError(f"{os.path.basename(cmd[0])} failed: {msg}")
    return res.stdout


def run_readelf(args: list[str]) -> str:
    readelf = shutil.which("readelf") or shutil.which("llvm-readelf")
    if not readelf:
        raise RuntimeError("readelf / llvm-readelf not found on PATH")
    return run_tool([readelf, *args])


def parse_artifact_spec(spec: str) -> tuple[str, str, pathlib.Path, int | None]:
    parts = spec.split(":")
    if len(parts) not in (3, 4):
        raise ValueError(f"Invalid --artifact '{spec}', expected label:os:path[:max_bytes]")
    label, os_name, path_str = parts[:3]
    if os_name not in ("linux", "macos", "windows"):
        raise ValueError(f"Unsupported OS '{os_name}' in '{spec}'")
    max_bytes = int(parts[3]) if len(parts) == 4 and parts[3] else None
    return label, os_name, pathlib.Path(path_str), max_bytes


def parse_shader_spec(spec: str) -> tuple[pathlib.Path, int | None]:
    parts = spec.split(":")
    if len(parts) not in (1, 2):
        raise ValueError(f"Invalid --shader '{spec}', expected path[:max_bytes]")
    path = pathlib.Path(parts[0])
    max_bytes = int(parts[1]) if len(parts) == 2 and parts[1] else None
    return path, max_bytes


def audit_artifact(
    label: str,
    os_name: str,
    path: pathlib.Path,
    max_bytes: int | None,
    require_stripped: bool,
    require_no_libc: bool,
) -> tuple[dict[str, str], list[str]]:
    errors: list[str] = []
    if not path.is_file():
        return {
            "label": label,
            "kind": os_name,
            "size": "0",
            "budget": str(max_bytes or "-"),
            "status": "FAIL (missing)",
        }, [f"{label}: missing artifact {path}"]

    data = path.read_bytes()
    size = len(data)
    if size == 0:
        errors.append(f"{label}: empty artifact {path}")
    if max_bytes is not None and size > max_bytes:
        errors.append(f"{label}: size {size} B exceeds budget {max_bytes} B")

    forbidden = COMMON_FORBIDDEN + OS_FORBIDDEN[os_name]
    leaks = [s.decode("ascii") for s in forbidden if s in data]
    if leaks:
        errors.append(f"{label}: forbidden strings detected: {', '.join(leaks)}")

    if os_name == "linux" and (require_stripped or require_no_libc):
        if not data.startswith(b"\x7fELF"):
            errors.append(f"{label}: expected ELF binary for linux target, got non-ELF file")
        else:
            if require_stripped:
                sec_out = run_readelf(["-SW", str(path)])
                present = [sec for sec in ELF_DEBUG_SECTIONS if re.search(rf"\s{re.escape(sec)}\s", sec_out)]
                if present:
                    errors.append(f"{label}: unstripped ELF sections remain: {', '.join(present)}")
            if require_no_libc:
                dyn_out = run_readelf(["-d", str(path)])
                if re.search(r"NEEDED.*libc\.", dyn_out):
                    errors.append(f"{label}: unexpected libc dependency in DT_NEEDED")

    row = {
        "label": label,
        "kind": os_name,
        "size": f"{size:,} B ({size / 1024:.1f} KiB)",
        "budget": f"{max_bytes:,} B" if max_bytes is not None else "—",
        "status": "PASS" if not errors else "FAIL",
    }
    return row, errors


def audit_shader(path: pathlib.Path, max_bytes: int | None, require_spirv_val: bool) -> tuple[dict[str, str], list[str]]:
    errors: list[str] = []
    label = path.name
    if not path.is_file():
        return {
            "label": label,
            "kind": "spirv32-vulkan1.2",
            "size": "0",
            "budget": str(max_bytes or "-"),
            "status": "FAIL (missing)",
        }, [f"{label}: missing shader {path}"]

    data = path.read_bytes()
    size = len(data)
    if size < 20 or not data.startswith(SPIRV_MAGIC_LE) or size % 4 != 0:
        errors.append(f"{label}: invalid SPIR-V header or alignment")
    if max_bytes is not None and size > max_bytes:
        errors.append(f"{label}: shader size {size} B exceeds budget {max_bytes} B")

    spirv_val = shutil.which("spirv-val")
    if spirv_val:
        try:
            run_tool([spirv_val, "--target-env", "vulkan1.2", str(path)])
        except RuntimeError as exc:
            errors.append(f"{label}: {exc}")
    elif require_spirv_val:
        errors.append(f"{label}: spirv-val required but not found on PATH")

    row = {
        "label": label,
        "kind": "spirv32-vulkan1.2",
        "size": f"{size:,} B ({size / 1024:.1f} KiB)",
        "budget": f"{max_bytes:,} B" if max_bytes is not None else "—",
        "status": "PASS" if not errors else "FAIL",
    }
    return row, errors


def render_markdown(rows: list[dict[str, str]]) -> str:
    lines = [
        "| Artifact | Target | Size | Budget | Audit |",
        "|---|---|---|---|---|",
    ]
    for r in rows:
        lines.append(f"| `{r['label']}` | `{r['kind']}` | {r['size']} | {r['budget']} | {r['status']} |")
    return "\n".join(lines) + "\n"


def self_test() -> int:
    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = pathlib.Path(tmpdir)
        win = tmp / "zelos_bench.exe"
        win.write_bytes(b"SDL3.dll ok")
        row, errs = audit_artifact("bench-win", "windows", win, 1024, False, False)
        assert not errs and row["status"] == "PASS", f"expected PASS, got {errs}"

        leaked = tmp / "zelos_bench_linux"
        leaked.write_bytes(b"libSDL3.so SDL3.dll")
        _, errs = audit_artifact("bench-lin", "linux", leaked, 1024, False, False)
        assert errs and "SDL3.dll" in errs[0], f"expected SDL3.dll leak, got {errs}"

        spv = tmp / "test.spv"
        spv.write_bytes(SPIRV_MAGIC_LE + b"\x00" * 20)
        srow, serrs = audit_shader(spv, 64, False)
        if shutil.which("spirv-val"):
            assert serrs, "minimal dummy header should fail spirv-val"
        else:
            assert not serrs and srow["status"] == "PASS"

        bad_spv = tmp / "bad.spv"
        bad_spv.write_bytes(b"NOT_SPV")
        _, bad_errs = audit_shader(bad_spv, 64, False)
        assert bad_errs and "invalid SPIR-V" in bad_errs[0]
    print("check-binary-opt: self-test OK")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Audit Zelos binaries and SPIR-V shaders.")
    parser.add_argument("--self-test", action="store_true", help="Run internal self-tests and exit.")
    parser.add_argument("--artifact", action="append", default=[], help="Spec: label:os:path[:max_bytes]")
    parser.add_argument("--shader", action="append", default=[], help="Spec: path[:max_bytes]")
    parser.add_argument("--require-stripped", action="store_true", help="Require stripped ELF sections on Linux.")
    parser.add_argument("--require-no-libc", action="store_true", help="Require zero NEEDED libc.so on Linux ELF.")
    parser.add_argument("--require-spirv-val", action="store_true", help="Fail if spirv-val is unavailable.")
    parser.add_argument("--markdown-out", help="Write Markdown audit summary table to this path.")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test()
    if not args.artifact and not args.shader:
        parser.error("Provide --artifact, --shader, or --self-test")

    rows: list[dict[str, str]] = []
    all_errors: list[str] = []
    for spec in args.artifact:
        label, os_name, path, max_bytes = parse_artifact_spec(spec)
        row, errs = audit_artifact(label, os_name, path, max_bytes, args.require_stripped, args.require_no_libc)
        rows.append(row)
        all_errors.extend(errs)
    for spec in args.shader:
        path, max_bytes = parse_shader_spec(spec)
        row, errs = audit_shader(path, max_bytes, args.require_spirv_val)
        rows.append(row)
        all_errors.extend(errs)

    md = render_markdown(rows)
    if args.markdown_out:
        pathlib.Path(args.markdown_out).write_text(md, encoding="utf-8")
    print(md, end="")
    if all_errors:
        for err in all_errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1
    print(f"check-binary-opt: OK ({len(rows)} target(s) audited)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
