//! zelos_shaders: SDL3 GPU SPIR-V descriptor-set metadata and binding layout
//! constants synchronized with `agora_core.gpu_abi` and the PureZig SPIR-V
//! shaders (`ui_basic_vs.zig`, `ui_basic_fs.zig`).
const std = @import("std");
const agora = @import("agora_core");

pub const ShaderStage = enum(u8) {
    vertex = 0,
    fragment = 1,
};

/// Descriptor binding address in SDL3 GPU's Vulkan SPIR-V set convention.
pub const DescriptorBinding = struct {
    set: u32,
    binding: u32,
    stride_bytes: usize,

    pub fn decoration(self: DescriptorBinding) std.lang.ExternOptions.Decoration {
        return .{ .descriptor = .{ .set = self.set, .binding = self.binding } };
    }
};

/// Resource counts required by `SDL_GPUShaderCreateInfo` for a shader stage.
pub const StageResourceCounts = struct {
    stage: ShaderStage,
    entrypoint: [:0]const u8 = "main",
    num_samplers: u32 = 0,
    num_storage_textures: u32 = 0,
    num_storage_buffers: u32 = 0,
    num_uniform_buffers: u32 = 0,
};

// SDL3 GPU SPIR-V resource counts for the basic UI quad pipeline.
pub const vs_storage_buffers: u32 = 2;
pub const vs_uniform_buffers: u32 = 1;
pub const fs_samplers: u32 = 1;
pub const fs_uniform_buffers: u32 = 1;

// SDL3 GPU SPIR-V descriptor-set conventions:
// - Set 0: vertex samplers, storage textures, storage buffers
// - Set 1: vertex uniform buffers
// - Set 2: fragment samplers, storage textures, storage buffers
// - Set 3: fragment uniform buffers
pub const set_vs_resources: u32 = 0;
pub const set_vs_uniforms: u32 = 1;
pub const set_fs_resources: u32 = 2;
pub const set_fs_uniforms: u32 = 3;

pub const quad_instance_binding: DescriptorBinding = .{
    .set = set_vs_resources,
    .binding = 0,
    .stride_bytes = @sizeOf(agora.QuadInstance),
};

pub const clip_rect_binding: DescriptorBinding = .{
    .set = set_vs_resources,
    .binding = 1,
    .stride_bytes = @sizeOf(agora.ClipRect),
};

pub const vertex_uniforms_binding: DescriptorBinding = .{
    .set = set_vs_uniforms,
    .binding = 0,
    .stride_bytes = @sizeOf(agora.VertexUniforms),
};

pub const glyph_atlas_sampler_binding: DescriptorBinding = .{
    .set = set_fs_resources,
    .binding = 0,
    .stride_bytes = 1,
};

pub const fragment_uniforms_binding: DescriptorBinding = .{
    .set = set_fs_uniforms,
    .binding = 0,
    .stride_bytes = @sizeOf(agora.FragmentUniforms),
};

pub const ui_basic_vs: StageResourceCounts = .{
    .stage = .vertex,
    .entrypoint = "main",
    .num_samplers = 0,
    .num_storage_textures = 0,
    .num_storage_buffers = vs_storage_buffers,
    .num_uniform_buffers = vs_uniform_buffers,
};

pub const ui_basic_fs: StageResourceCounts = .{
    .stage = .fragment,
    .entrypoint = "main",
    .num_samplers = fs_samplers,
    .num_storage_textures = 0,
    .num_storage_buffers = 0,
    .num_uniform_buffers = fs_uniform_buffers,
};

/// Expected SPIR-V magic word (little-endian `0x07230203`).
pub const spirv_magic: u32 = 0x0723_0203;

/// Checks that a raw SPIR-V binary blob starts with the SPIR-V magic word and
/// has a 4-byte word-aligned length of at least the 5-word SPIR-V header.
pub fn isValidSpirvHeader(bytes: []const u8) bool {
    if (bytes.len < 20 or (bytes.len % 4) != 0) return false;
    const magic = std.mem.readInt(u32, bytes[0..4], .little);
    return magic == spirv_magic;
}

const testing = std.testing;

test "shader resource counts match SDL3 GPU UI pipeline contract" {
    try testing.expectEqual(@as(u32, 2), ui_basic_vs.num_storage_buffers);
    try testing.expectEqual(@as(u32, 1), ui_basic_vs.num_uniform_buffers);
    try testing.expectEqual(@as(u32, 0), ui_basic_vs.num_samplers);
    try testing.expectEqual(@as(u32, 1), ui_basic_fs.num_samplers);
    try testing.expectEqual(@as(u32, 1), ui_basic_fs.num_uniform_buffers);
    try testing.expectEqual(@as(u32, 0), ui_basic_fs.num_storage_buffers);
    try testing.expectEqualStrings("main", ui_basic_vs.entrypoint);
    try testing.expectEqualStrings("main", ui_basic_fs.entrypoint);
}

test "descriptor bindings match frozen agora_core.gpu_abi strides and sets" {
    try testing.expectEqual(@as(u32, 0), quad_instance_binding.set);
    try testing.expectEqual(@as(u32, 0), quad_instance_binding.binding);
    try testing.expectEqual(@as(usize, 64), quad_instance_binding.stride_bytes);

    try testing.expectEqual(@as(u32, 0), clip_rect_binding.set);
    try testing.expectEqual(@as(u32, 1), clip_rect_binding.binding);
    try testing.expectEqual(@as(usize, 16), clip_rect_binding.stride_bytes);

    try testing.expectEqual(@as(u32, 1), vertex_uniforms_binding.set);
    try testing.expectEqual(@as(u32, 0), vertex_uniforms_binding.binding);
    try testing.expectEqual(@as(usize, 32), vertex_uniforms_binding.stride_bytes);

    try testing.expectEqual(@as(u32, 2), glyph_atlas_sampler_binding.set);
    try testing.expectEqual(@as(u32, 0), glyph_atlas_sampler_binding.binding);

    try testing.expectEqual(@as(u32, 3), fragment_uniforms_binding.set);
    try testing.expectEqual(@as(u32, 0), fragment_uniforms_binding.binding);
    try testing.expectEqual(@as(usize, 32), fragment_uniforms_binding.stride_bytes);
}

test "isValidSpirvHeader validates magic word and word alignment" {
    var good: [20]u8 = @splat(0);
    std.mem.writeInt(u32, good[0..4], spirv_magic, .little);
    try testing.expect(isValidSpirvHeader(&good));

    var bad_magic = good;
    std.mem.writeInt(u32, bad_magic[0..4], 0xdead_beef, .little);
    try testing.expect(!isValidSpirvHeader(&bad_magic));
    try testing.expect(!isValidSpirvHeader(good[0..16]));
    try testing.expect(!isValidSpirvHeader(good[0..19]));
}
