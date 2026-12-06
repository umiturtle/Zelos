const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const strip: ?bool = if (optimize == .small or optimize == .fast) true else null;
    const unwind_tables: ?std.lang.UnwindTables = if (optimize == .small and target.result.os.tag != .windows) .none else null;

    const agora_dep = b.dependency("agora", .{ .target = target, .optimize = optimize });
    const agora_core = agora_dep.module("agora_core");

    // Phase 1/2 module DAG (strictly unidirectional):
    //   scene, text, shaders -> agora_core
    //   layout               -> agora_core, scene
    //   input                -> agora_core, scene
    //   draw                 -> agora_core, scene, text
    //   backend              -> agora_core, draw (the only sdl3 consumer)
    //   zelos (facade)       -> all of the above
    const scene_mod = b.addModule("zelos_scene", .{
        .root_source_file = b.path("src/scene/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
        },
    });

    const layout_mod = b.addModule("zelos_layout", .{
        .root_source_file = b.path("src/layout/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
            .{ .name = "zelos_scene", .module = scene_mod },
        },
    });

    const input_mod = b.addModule("zelos_input", .{
        .root_source_file = b.path("src/input/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
            .{ .name = "zelos_scene", .module = scene_mod },
        },
    });

    const text_mod = b.addModule("zelos_text", .{
        .root_source_file = b.path("src/text/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
        },
    });

    const shaders_mod = b.addModule("zelos_shaders", .{
        .root_source_file = b.path("src/shaders/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
        },
    });

    const draw_mod = b.addModule("zelos_draw", .{
        .root_source_file = b.path("src/draw/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
            .{ .name = "zelos_scene", .module = scene_mod },
            .{ .name = "zelos_text", .module = text_mod },
        },
    });

    const backend_mod = b.addModule("zelos_backend", .{
        .root_source_file = b.path("src/backend/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
            .{ .name = "zelos_draw", .module = draw_mod },
        },
    });

    const zelos_mod = b.addModule("zelos", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .unwind_tables = unwind_tables,
        .link_libc = false,
        .imports = &.{
            .{ .name = "agora_core", .module = agora_core },
            .{ .name = "zelos_scene", .module = scene_mod },
            .{ .name = "zelos_text", .module = text_mod },
            .{ .name = "zelos_draw", .module = draw_mod },
            .{ .name = "zelos_shaders", .module = shaders_mod },
            .{ .name = "zelos_input", .module = input_mod },
            .{ .name = "zelos_backend", .module = backend_mod },
            .{ .name = "zelos_layout", .module = layout_mod },
        },
    });

    const test_step = b.step("test", "Run Zelos module and integration tests");
    for ([_]*std.Build.Module{ scene_mod, layout_mod, input_mod, text_mod, draw_mod, shaders_mod, backend_mod, zelos_mod }) |mod| {
        const unit_tests = b.addTest(.{ .root_module = mod });
        test_step.dependOn(&b.addRunArtifact(unit_tests).step);
    }

    // End-to-end 120Hz benchmark: `zig build bench -Doptimize=ReleaseFast`.
    const bench_exe = b.addExecutable(.{
        .name = "zelos_bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bench_main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .unwind_tables = unwind_tables,
            .link_libc = false,
            .imports = &.{
                .{ .name = "agora_core", .module = agora_core },
                .{ .name = "zelos_scene", .module = scene_mod },
                .{ .name = "zelos_text", .module = text_mod },
                .{ .name = "zelos_draw", .module = draw_mod },
                .{ .name = "zelos_backend", .module = backend_mod },
            },
        }),
    });
    applyReleaseLinkOpts(bench_exe, target, optimize);

    const bench_bin_step = b.step("bench-bin", "Install zelos_bench without running it (for cross-target release checks)");
    const install_bench = b.addInstallArtifact(bench_exe, .{});
    bench_bin_step.dependOn(&install_bench.step);

    const bench_step = b.step("bench", "Run the SlotTree -> GlyphCache -> DrawList -> HeadlessBackend 120Hz benchmark");
    const bench_run = b.addRunArtifact(bench_exe);
    bench_run.has_side_effects = true;
    bench_step.dependOn(&bench_run.step);

    // PureZig SPIR-V shaders. Zig 0.17.1 requires the self-hosted SPIR-V
    // backend here: `.use_llvm = false` never segfaults on spirv32-vulkan.
    const spirv_opt_opt = b.option(
        bool,
        "spirv-opt",
        "Run spirv-opt -Os on compiled SPIR-V shaders (default: auto for ReleaseSmall/ReleaseFast when available)",
    );
    const wants_spirv_opt = if (spirv_opt_opt) |forced| forced else (optimize == .small or optimize == .fast);
    const spirv_opt_exe = if (wants_spirv_opt) b.findProgram(.{ .names = &.{"spirv-opt"} }) else null;
    const use_spirv_opt = if (spirv_opt_opt) |forced| blk: {
        if (forced and spirv_opt_exe == null) {
            std.debug.panic("-Dspirv-opt=true requested, but spirv-opt was not found on PATH", .{});
        }
        break :blk forced;
    } else (wants_spirv_opt and spirv_opt_exe != null);

    const shaders_step = b.step("shaders", "Compile PureZig SPIR-V shaders into zig-out/shaders");
    const spirv_target = b.resolveTargetQuery(.{
        .cpu_arch = .spirv32,
        .os_tag = .vulkan,
        .cpu_model = .{ .explicit = &std.Target.spirv.cpu.vulkan_v1_2 },
    });
    const spirv_core = b.dependency("agora", .{ .target = spirv_target, .optimize = optimize }).module("agora_core");
    const shader_specs = [_]struct { name: []const u8, path: []const u8 }{
        .{ .name = "ui_basic_vs", .path = "src/shaders/ui_basic_vs.zig" },
        .{ .name = "ui_basic_fs", .path = "src/shaders/ui_basic_fs.zig" },
    };
    for (shader_specs) |spec| {
        const shader_mod = b.createModule(.{
            .root_source_file = b.path(spec.path),
            .target = spirv_target,
            .optimize = optimize,
            .link_libc = false,
            .imports = &.{.{ .name = "agora_core", .module = spirv_core }},
        });
        const obj = b.addObject(.{
            .name = spec.name,
            .root_module = shader_mod,
            .use_llvm = false,
        });
        const shader_bin = if (use_spirv_opt) opt_blk: {
            const opt_cmd = b.addSystemCommand(&.{ spirv_opt_exe.?, "-Os", "--target-env=vulkan1.2" });
            opt_cmd.addFileArg(obj.getEmittedBin());
            opt_cmd.addArg("-o");
            break :opt_blk opt_cmd.addOutputFileArg(b.fmt("{s}.spv", .{spec.name}));
        } else obj.getEmittedBin();
        const install = b.addInstallFileWithDir(
            shader_bin,
            .{ .custom = "shaders" },
            b.fmt("{s}.spv", .{spec.name}),
        );
        shaders_step.dependOn(&install.step);
        // `zig build` (the default install step) also emits every shader.
        b.getInstallStep().dependOn(&install.step);
    }
}

fn applyReleaseLinkOpts(
    compile: *std.Build.Step.Compile,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
) void {
    if (optimize != .small and optimize != .fast) return;
    const os_tag = target.result.os.tag;
    compile.link_function_sections = true;
    compile.link_data_sections = true;
    compile.link_gc_sections = true;
    if (os_tag != .freestanding) compile.discard_local_symbols = true;
    if (os_tag == .macos) compile.dead_strip_dylibs = true;
    if (optimize == .small and os_tag == .linux and compile.root_module.link_libc != true) {
        compile.lto = .full;
    }
}
