//! SDL3 GPU graphics pipeline construction for Zelos UI quad shaders.
//!
//! Creates the opaque (no blending) and premultiplied-alpha (src=one,
//! dst=one_minus_src_alpha) pipelines from compiled SPIR-V binaries matching
//! `ui_basic_vs.spv` (2 storage buffers, 1 uniform buffer) and `ui_basic_fs.spv`
//! (2 samplers: glyph R8 atlas + RGBA image atlas, 1 uniform buffer).
const std = @import("std");
const abi = @import("sdl3_abi.zig");

pub const spirv_magic: u32 = 0x0723_0203;
pub const ui_vs_storage_buffers: u32 = 2;
pub const ui_vs_uniform_buffers: u32 = 1;
pub const ui_fs_samplers: u32 = 2;
pub const ui_fs_uniform_buffers: u32 = 1;

pub const PipelineError = error{
    InvalidSpirv,
    ShaderCreateFailed,
    PipelineCreateFailed,
};

pub const UiPipelineDesc = struct {
    vertex_spirv: []const u8,
    fragment_spirv: []const u8,
    color_format: abi.GPUTextureFormat = .b8g8r8a8_unorm_srgb,
    vs_entrypoint: [*:0]const u8 = "main",
    fs_entrypoint: [*:0]const u8 = "main",
};

/// Pair of SDL3 GPU pipelines for the two-pass painter's algorithm encoder.
pub const UiPipelines = struct {
    opaque_pipeline: *abi.GPUGraphicsPipeline,
    alpha_pipeline: *abi.GPUGraphicsPipeline,

    pub fn deinit(self: *UiPipelines, vtable: *const abi.GpuVTable, device: *abi.GPUDevice) void {
        vtable.release_graphics_pipeline.?(device, self.alpha_pipeline);
        vtable.release_graphics_pipeline.?(device, self.opaque_pipeline);
        self.* = undefined;
    }
};

fn isValidSpirv(bytes: []const u8) bool {
    if (bytes.len < 20 or (bytes.len % 4) != 0) return false;
    return std.mem.readInt(u32, bytes[0..4], .little) == spirv_magic;
}

/// Creates both the opaque and premultiplied-alpha UI graphics pipelines and
/// releases the temporary shader objects before returning.
pub fn createUiPipelines(
    vtable: *const abi.GpuVTable,
    device: *abi.GPUDevice,
    desc: UiPipelineDesc,
) PipelineError!UiPipelines {
    if (!isValidSpirv(desc.vertex_spirv) or !isValidSpirv(desc.fragment_spirv)) {
        return error.InvalidSpirv;
    }

    const vs_info: abi.GPUShaderCreateInfo = .{
        .code_size = desc.vertex_spirv.len,
        .code = desc.vertex_spirv.ptr,
        .entrypoint = desc.vs_entrypoint,
        .format = abi.GPUShaderFormat.spirv_only.raw(),
        .stage = .vertex,
        .num_samplers = 0,
        .num_storage_textures = 0,
        .num_storage_buffers = ui_vs_storage_buffers,
        .num_uniform_buffers = ui_vs_uniform_buffers,
    };
    const vs = vtable.create_shader.?(device, &vs_info) orelse return error.ShaderCreateFailed;
    defer vtable.release_shader.?(device, vs);

    const fs_info: abi.GPUShaderCreateInfo = .{
        .code_size = desc.fragment_spirv.len,
        .code = desc.fragment_spirv.ptr,
        .entrypoint = desc.fs_entrypoint,
        .format = abi.GPUShaderFormat.spirv_only.raw(),
        .stage = .fragment,
        .num_samplers = ui_fs_samplers,
        .num_storage_textures = 0,
        .num_storage_buffers = 0,
        .num_uniform_buffers = ui_fs_uniform_buffers,
    };
    const fs = vtable.create_shader.?(device, &fs_info) orelse return error.ShaderCreateFailed;
    defer vtable.release_shader.?(device, fs);

    const opaque_targets = [1]abi.GPUColorTargetDescription{.{
        .format = desc.color_format,
        .blend_state = .{ .enable_blend = false },
    }};
    const opaque_info: abi.GPUGraphicsPipelineCreateInfo = .{
        .vertex_shader = vs,
        .fragment_shader = fs,
        .primitive_type = .triangle_list,
        .target_info = .{
            .color_target_descriptions = &opaque_targets,
            .num_color_targets = opaque_targets.len,
        },
    };
    const opaque_pipe = vtable.create_graphics_pipeline.?(device, &opaque_info) orelse
        return error.PipelineCreateFailed;
    errdefer vtable.release_graphics_pipeline.?(device, opaque_pipe);

    const alpha_targets = [1]abi.GPUColorTargetDescription{.{
        .format = desc.color_format,
        .blend_state = .{
            .src_color_blendfactor = .one,
            .dst_color_blendfactor = .one_minus_src_alpha,
            .color_blend_op = .add,
            .src_alpha_blendfactor = .one,
            .dst_alpha_blendfactor = .one_minus_src_alpha,
            .alpha_blend_op = .add,
            .color_write_mask = abi.GPUColorComponentFlags.all.raw(),
            .enable_blend = true,
        },
    }};
    const alpha_info: abi.GPUGraphicsPipelineCreateInfo = .{
        .vertex_shader = vs,
        .fragment_shader = fs,
        .primitive_type = .triangle_list,
        .target_info = .{
            .color_target_descriptions = &alpha_targets,
            .num_color_targets = alpha_targets.len,
        },
    };
    const alpha_pipe = vtable.create_graphics_pipeline.?(device, &alpha_info) orelse
        return error.PipelineCreateFailed;

    return .{
        .opaque_pipeline = opaque_pipe,
        .alpha_pipeline = alpha_pipe,
    };
}
