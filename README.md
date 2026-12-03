# Zelos

Zelos is a pure Zig 0.17.1 UI engine targeting allocation-free 120 Hz frames. Phase 1 provides a retained scene, an R8 glyph atlas, painter-ordered draw batches, Vulkan 1.2 SPIR-V shaders, and a deterministic headless backend. It uses [Agora v0.2.0](https://github.com/umiturtle/Agora) for the shared GPU ABI. No SDL3 installation or GPU is needed for the tests.

## Module DAG

```text
zelos         -> zelos_scene, zelos_text, zelos_shaders, zelos_draw, zelos_backend, agora_core
zelos_backend -> zelos_draw, agora_core   (only SDL3 ABI boundary)
zelos_draw    -> zelos_scene, zelos_text, agora_core
zelos_scene, zelos_text, zelos_shaders -> agora_core
```

All modules build with `link_libc = false`. See the [architecture overview](docs/architecture/00-overview.md) for the frame and shader contracts.

## Quick start

Use Bash, Python 3.10+, and Zig **0.17.1**. `zigw` can bootstrap Zig on Linux and macOS; on Windows install Zig on `PATH`. Install SPIR-V Tools for the gate (Ubuntu: `sudo apt-get install spirv-tools`).

```bash
./zigw quick-test           # direct tests across the six modules
./zigw full-test            # Debug, ReleaseFast, ReleaseSmall, and shaders
bash scripts/gate.sh        # lint, DAG, docs, fmt, tests, and spirv-val
```

No sibling checkout is required. `quick-test` tries `AGORA_ROOT`, then `../Agora`, then the pinned package in `zig-pkg/`, fetching it with Zig if needed. Set `AGORA_SKIP_SIBLING=1` and leave `AGORA_ROOT` unset to test the pin. The build commands always use the dependency declared in `build.zig.zon`.

The gate emits both `.spv` files in `zig-out/shaders/`, validates them with `spirv-val --target-env vulkan1.2`, and must print **ALL GATES PASSED**. See [AGENTS.md](AGENTS.md) for the review process and [the Colab notebook](colab/t4_gpu_bench.ipynb) for the T4/Vulkan smoke check.

[MIT license](LICENSE)
