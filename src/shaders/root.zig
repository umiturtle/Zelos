//! zelos_shaders: SDL3 GPU SPIR-V descriptor-set metadata and binding layout
//! constants synchronized with `agora_core.gpu_abi` and the PureZig SPIR-V
//! shaders (`ui_basic_vs.zig`, `ui_basic_fs.zig`).
const std = @import("std");
const agora = @import("agora_core");

/// Shared SDF / packing math used by both SPIR-V stages (host-testable).
pub const sdf = @import("sdf.zig");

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
/// Glyph R8 atlas (binding 0) + RGBA image atlas (binding 1).
pub const fs_samplers: u32 = 2;
pub const fragment_sampler_count: u32 = fs_samplers;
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

/// Premultiplied RGBA8 image texture array sampled by `QuadKind.image_rgba`.
pub const image_atlas_sampler_binding: DescriptorBinding = .{
    .set = set_fs_resources,
    .binding = 1,
    .stride_bytes = 4,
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
    try testing.expectEqual(@as(u32, 2), ui_basic_fs.num_samplers);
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
    try testing.expectEqual(@as(u32, 2), image_atlas_sampler_binding.set);
    try testing.expectEqual(@as(u32, 1), image_atlas_sampler_binding.binding);
    try testing.expectEqual(fragment_sampler_count, image_atlas_sampler_binding.binding + 1);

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

test {
    _ = sdf;
}

test "sdf flag helpers decode agora_core.QuadFlags" {
    const flags: agora.QuadFlags = .{ .kind = .glyph_alpha, .has_border = true, .has_shadow = true };
    try testing.expectEqual(@as(u32, @backingInt(agora.QuadKind.glyph_alpha)), sdf.quadKind(flags.raw()));
    try testing.expect(sdf.hasBorder(flags.raw()));
    try testing.expect(sdf.hasShadow(flags.raw()));
    try testing.expect(!sdf.hasBorder((agora.QuadFlags{}).raw()));
}

test "sdf unpacks QuadInstance radii, border/shadow, layer, and colors" {
    const q: agora.QuadInstance = .{
        .rect = .{ 0, 0, 40, 20 },
        .uv_or_aux = @splat(0),
        .color_tl = 0xff00_00ff,
        .color_br = 0x8000_8000,
        .radii_packed = 0xff_10_08_04,
        .border_shadow = (@as(u32, 7) << 16) | (12 << 8) | 2,
        .clip_id = 0,
        .mask_id = 0,
        .flags = 0,
    };
    const radii = sdf.unpackRadii(q.radii_packed, .{ 20, 10 });
    try testing.expectEqual(@as(f32, 4), radii[0]);
    try testing.expectEqual(@as(f32, 8), radii[1]);
    try testing.expectEqual(@as(f32, 10), radii[2]); // 16 clamped to min half size
    try testing.expectEqual(@as(f32, 10), radii[3]);
    const bs = sdf.unpackBorderShadow(q.border_shadow);
    try testing.expectEqual(@as(f32, 2), bs[0]);
    try testing.expectEqual(@as(f32, 12), bs[1]);
    try testing.expectEqual(@as(u32, 7), sdf.texLayer(q.border_shadow));
    const tl = sdf.unpackColor(q.color_tl);
    try testing.expectEqual(@as(f32, 1), tl[0]);
    try testing.expectEqual(@as(f32, 0), tl[1]);
    try testing.expectEqual(@as(f32, 1), tl[3]);
    const br = sdf.unpackColor(q.color_br);
    try testing.expectApproxEqAbs(@as(f32, 128.0 / 255.0), br[1], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 0.5), sdf.gradientWeight(.{ 0.5, 0.5 }), 1e-6);
    try testing.expectEqual(@as(f32, 1), sdf.gradientWeight(.{ 1, 1 }));
}

test "sdf corner selection is clockwise from top-left" {
    const radii: sdf.Vec4 = .{ 1, 2, 3, 4 };
    try testing.expectEqual(@as(f32, 1), sdf.cornerRadius(.{ -1, -1 }, radii));
    try testing.expectEqual(@as(f32, 2), sdf.cornerRadius(.{ 1, -1 }, radii));
    try testing.expectEqual(@as(f32, 3), sdf.cornerRadius(.{ 1, 1 }, radii));
    try testing.expectEqual(@as(f32, 4), sdf.cornerRadius(.{ -1, 1 }, radii));
}

test "solid coverage: fill, rounded corner AA, border stroke, shadow falloff" {
    const half: sdf.Vec2 = .{ 20, 10 };
    const radii: sdf.Vec4 = @splat(6);
    const none = (agora.QuadFlags{}).raw();
    try testing.expectEqual(@as(f32, 1), sdf.solidCoverage(.{ 0, 0 }, half, radii, .{ 0, 0 }, none, 1));
    // Exact rounded corner tip: center of curvature (14, 4), outside along the diagonal.
    try testing.expectEqual(@as(f32, 0), sdf.solidCoverage(.{ 19.5, 9.5 }, half, radii, .{ 0, 0 }, none, 1));
    const edge = sdf.solidCoverage(.{ 20, 0 }, half, radii, .{ 0, 0 }, none, 1);
    try testing.expectApproxEqAbs(@as(f32, 0.5), edge, 1e-5);

    const border = (agora.QuadFlags{ .has_border = true }).raw();
    try testing.expectEqual(@as(f32, 0), sdf.solidCoverage(.{ 0, 0 }, half, radii, .{ 2, 0 }, border, 1));
    try testing.expectEqual(@as(f32, 1), sdf.solidCoverage(.{ 19, 0 }, half, radii, .{ 2, 0 }, border, 1));

    const shadow = (agora.QuadFlags{ .has_shadow = true }).raw();
    const near = sdf.solidCoverage(.{ 22, 0 }, half, radii, .{ 0, 8 }, shadow, 1);
    const far = sdf.solidCoverage(.{ 26, 0 }, half, radii, .{ 0, 8 }, shadow, 1);
    try testing.expect(near > far and far > 0 and near <= sdf.shadow_strength);
    try testing.expectEqual(@as(f32, 0), sdf.solidCoverage(.{ 29, 0 }, half, radii, .{ 0, 8 }, shadow, 1));
}

test "clip containment and quad/clip overlap culling" {
    const clip: sdf.Vec4 = .{ 10, 10, 50, 50 };
    try testing.expect(sdf.clipContains(.{ 10, 10 }, clip));
    try testing.expect(!sdf.clipContains(.{ 50, 20 }, clip));
    try testing.expect(sdf.rectOverlapsClip(.{ 0, 0, 11, 11 }, clip));
    try testing.expect(!sdf.rectOverlapsClip(.{ 0, 0, 10, 10 }, clip));
    try testing.expect(!sdf.rectOverlapsClip(.{ 20, 20, 0, 5 }, clip));
}
