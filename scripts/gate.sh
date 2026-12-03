#!/usr/bin/env bash
# Zelos quality gate — must print "ALL GATES PASSED" before any push / PR.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "[1/7] Zig 0.17.1 lint / 800-line limit / module boundaries..."
python3 scripts/lint_zig017.py src build.zig

echo "[2/7] Unidirectional DAG boundary check..."
python3 scripts/check_boundaries.py src

echo "[3/7] Docs governance (sharded tasks + local links)..."
python3 scripts/check-docs.py

echo "[4/7] Gitflow naming self-test..."
bash scripts/gitflow.sh --self-test

echo "[5/7] zig fmt --check..."
./zigw fmt --check src/ build.zig build.zig.zon

echo "[6/7] direct zig test (all 6 Zelos modules)..."
./zigw quick-test

echo "[7/7] PureZig SPIR-V shaders + spirv-val (vulkan1.2)..."
if ! command -v spirv-val >/dev/null 2>&1; then
  echo "ERROR: spirv-val is required (install spirv-tools)" >&2
  exit 1
fi
./zigw build shaders
for stage in vs fs; do
  if [[ ! -s "zig-out/shaders/ui_basic_${stage}.spv" ]]; then
    echo "ERROR: missing shader zig-out/shaders/ui_basic_${stage}.spv" >&2
    exit 1
  fi
done
for spv in zig-out/shaders/*.spv; do
  echo "  spirv-val --target-env vulkan1.2 $spv"
  spirv-val --target-env vulkan1.2 "$spv"
done

echo "ALL GATES PASSED"
