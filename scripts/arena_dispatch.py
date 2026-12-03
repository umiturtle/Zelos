#!/usr/bin/env python3
"""Dispatch a task-shard contract to an Arena-compatible model, or validate it offline."""
from __future__ import annotations
import argparse
import json
import os
import pathlib
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
TASKS_DIR = ROOT / "docs/tasks"
FIELDS = ("Issue", "Status", "Branch", "Scope", "Author", "Reviewer")


def read_contract(path: pathlib.Path) -> tuple[str, dict[str, str]]:
    text = path.read_text(encoding="utf-8")
    fields: dict[str, str] = {}
    for line in text.splitlines():
        match = re.match(r"- \*\*(Issue|Status|Branch|Scope|Author|Reviewer)\*\*: *(.*)", line)
        if match:
            fields[match.group(1)] = match.group(2).strip()
    return text, fields


def discover_contract() -> pathlib.Path | None:
    """Return the first sorted active task shard (excludes TEMPLATE.md and archive/)."""
    if not TASKS_DIR.is_dir():
        return None
    shards = sorted(p for p in TASKS_DIR.glob("*.md") if p.is_file() and p.name != "TEMPLATE.md")
    return shards[0] if shards else None


def response_text(payload: dict) -> str:
    if isinstance(payload.get("output_text"), str):
        return payload["output_text"]
    parts = []
    for item in payload.get("output", []):
        for content in item.get("content", []):
            if content.get("type") in ("output_text", "text") and isinstance(content.get("text"), str):
                parts.append(content["text"])
    return "\n".join(parts)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """Keep the bearer token on the configured endpoint."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--contract", type=pathlib.Path, default=None,
                        help="task shard defining the work contract (default: first active docs/tasks/*.md)")
    parser.add_argument("--dry-run", action="store_true", help="validate and print the plan without network access")
    parser.add_argument("--base-url", default=os.environ.get("ARENA_BASE_URL", "https://api.arena.ai/v1"))
    parser.add_argument("--model", default=os.environ.get("ARENA_MODEL", "claude-coding-router-preview"))
    parser.add_argument("--timeout", type=int, default=180)
    args = parser.parse_args()
    if args.contract is None:
        contract = discover_contract()
        if contract is None:
            if args.dry_run:
                print(json.dumps({"mode": "dry-run", "contract": None, "status": "no-active-shards",
                                  "network_access": False}, indent=2))
                return 0
            print("arena_dispatch: no active task shard in docs/tasks; pass --contract", file=sys.stderr)
            return 2
    else:
        contract = args.contract if args.contract.is_absolute() else ROOT / args.contract
    if not contract.is_file():
        print(f"arena_dispatch: contract not found: {contract}", file=sys.stderr)
        return 2
    text, fields = read_contract(contract)
    missing = [name for name in FIELDS if not fields.get(name)]
    if missing:
        print("arena_dispatch: missing contract fields: " + ", ".join(missing), file=sys.stderr)
        return 1
    if fields["Author"].casefold() == fields["Reviewer"].casefold():
        print("arena_dispatch: author and reviewer must be different", file=sys.stderr)
        return 1
    if not re.fullmatch(r"(?:#\d+(?:\s*,\s*#\d+)*|<number>)", fields["Issue"]):
        print("arena_dispatch: contract must cite a numbered issue", file=sys.stderr)
        return 1
    if not 1 <= args.timeout <= 600:
        parser.error("--timeout must be between 1 and 600 seconds")
    plan = {
        "mode": "dry-run" if args.dry_run else "dispatch",
        "contract": str(contract.relative_to(ROOT)) if contract.is_relative_to(ROOT) else str(contract),
        "issue": fields["Issue"], "branch": fields["Branch"], "scope": fields["Scope"],
        "author": fields["Author"], "reviewer": fields["Reviewer"], "model": args.model,
    }
    if args.dry_run:
        plan["network_access"] = False
        print(json.dumps(plan, indent=2, ensure_ascii=False))
        return 0
    if fields["Issue"] == "<number>":
        print("arena_dispatch: replace the Issue placeholder with a numbered issue before live dispatch", file=sys.stderr)
        return 1
    key = os.environ.get("ARENA_API_KEY")
    if not key:
        print("arena_dispatch: set ARENA_API_KEY to dispatch a worker", file=sys.stderr)
        return 2
    try:
        endpoint = urllib.parse.urlsplit(args.base_url)
    except ValueError:
        print("arena_dispatch: invalid Arena base URL", file=sys.stderr)
        return 2
    if endpoint.scheme != "https" or not endpoint.hostname or endpoint.username is not None or endpoint.query or endpoint.fragment:
        print("arena_dispatch: use an HTTPS Arena base URL without credentials, a query, or a fragment", file=sys.stderr)
        return 2
    try:
        contract_text = (ROOT / "docs/ZIG_017_CHEATSHEET.md").read_text(encoding="utf-8")
        prompt = (
            "Implement the issue-driven task described by this contract. Return a unified diff only; "
            "do not claim to have edited files or run tests. Limit changes to the stated scope. "
            "Preserve the generic UI core boundary and request independent review.\n\n"
            "=== TASK CONTRACT ===\n" + text + "\n\n=== ZIG RULES ===\n" + contract_text
        )
        request = urllib.request.Request(
            args.base_url.rstrip("/") + "/responses",
            data=json.dumps({"model": args.model, "input": prompt}).encode("utf-8"),
            headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"},
            method="POST",
        )
        opener = urllib.request.build_opener(NoRedirect())
        with opener.open(request, timeout=args.timeout) as response:
            payload = json.loads(response.read().decode("utf-8"))
        output = response_text(payload)
        if not output:
            print("arena_dispatch: model returned no text output", file=sys.stderr)
            return 1
        print(output)
        return 0
    except urllib.error.HTTPError as error:
        print(f"arena_dispatch: Arena API returned HTTP {error.code}", file=sys.stderr)
        return 1
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError) as error:
        print(f"arena_dispatch: dispatch failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
