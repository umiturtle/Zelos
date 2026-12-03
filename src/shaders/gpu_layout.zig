//! Shader-side representations of Agora's frozen GPU ABI. Vectors preserve
//! the host array offsets under Vulkan buffer layout rules. Combining the two
//! 16-bit indices avoids requiring optional 16-bit storage support.
const std = @import("std");
const agora = @import("agora_core");

pub const Vec2 = @Vector(2, f32);
pub const Vec3 = @Vector(3, f32);
pub const Vec4 = @Vector(4, f32);

pub const QuadRecord = extern struct {
    rect: Vec4,
    uv_or_aux: Vec4,
    color_tl: u32,
    color_br: u32,
    radii_packed: u32,
    border_shadow: u32,
    clip_mask: u32,
    flags: u32,
    _pad: @Vector(2, u32),
};

pub const VertexBlock = extern struct {
    viewport_px: Vec2,
    inv_viewport: Vec2,
    pixel_density: f32,
    time_sec: f32,
    _pad: Vec2,
};

pub const FragmentBlock = extern struct {
    apply_srgb_encode: u32,
    color_matrix_id: u32,
    aa_sharpness: f32,
    _pad0: f32,
    _pad1: Vec4,
};

fn assertLayout(comptime Shader: type, comptime Host: type, comptime fields: []const []const u8) void {
    std.debug.assert(@sizeOf(Shader) == @sizeOf(Host));
    for (fields) |field| {
        std.debug.assert(@offsetOf(Shader, field) == @offsetOf(Host, field));
    }
}

comptime {
    assertLayout(QuadRecord, agora.QuadInstance, &.{
        "rect", "uv_or_aux", "color_tl", "color_br", "radii_packed", "border_shadow", "flags", "_pad",
    });
    std.debug.assert(@offsetOf(QuadRecord, "clip_mask") == @offsetOf(agora.QuadInstance, "clip_id"));
    std.debug.assert(@offsetOf(agora.QuadInstance, "mask_id") == @offsetOf(QuadRecord, "clip_mask") + 2);
    assertLayout(VertexBlock, agora.VertexUniforms, &.{ "viewport_px", "inv_viewport", "pixel_density", "time_sec", "_pad" });
    assertLayout(FragmentBlock, agora.FragmentUniforms, &.{ "apply_srgb_encode", "color_matrix_id", "aa_sharpness" });
}
