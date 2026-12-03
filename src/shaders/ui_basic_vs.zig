//! Expand one Agora quad per instance. The renderer uses a full pixel viewport
//! and draws six triangle-list vertices per instance.
const std = @import("std");
const agora = @import("agora_core");
const bindings = @import("root.zig");
const layout = @import("gpu_layout.zig");
const Vec2 = layout.Vec2;
const Vec3 = layout.Vec3;
const Vec4 = layout.Vec4;

const QuadBuffer = extern struct { items: @SpirvType(.{ .runtime_array = layout.QuadRecord }) };
const ClipBuffer = extern struct { items: @SpirvType(.{ .runtime_array = agora.ClipRect }) };
const quads = @extern(*addrspace(.storage_buffer) const QuadBuffer, .{
    .name = "quad_instances",
    .decoration = bindings.quad_instance_binding.decoration(),
});
const clips = @extern(*addrspace(.storage_buffer) const ClipBuffer, .{
    .name = "clip_rects",
    .decoration = bindings.clip_rect_binding.decoration(),
});
const uniforms = @extern(*addrspace(.uniform) const layout.VertexBlock, .{
    .name = "vertex_uniforms",
    .decoration = bindings.vertex_uniforms_binding.decoration(),
});

const out_local = @extern(*addrspace(.output) Vec2, .{ .name = "out_local", .decoration = .{ .location = 0 } });
const out_color = @extern(*addrspace(.output) Vec4, .{ .name = "out_color", .decoration = .{ .location = 1 } });
const out_atlas_uv = @extern(*addrspace(.output) Vec3, .{ .name = "out_atlas_uv", .decoration = .{ .location = 2 } });
const out_clip = @extern(*addrspace(.output) Vec4, .{ .name = "out_clip", .decoration = .{ .flat = 3 } });
const out_half_size = @extern(*addrspace(.output) Vec2, .{ .name = "out_half_size", .decoration = .{ .flat = 4 } });
const out_radii = @extern(*addrspace(.output) u32, .{ .name = "out_radii", .decoration = .{ .flat = 5 } });
const out_flags = @extern(*addrspace(.output) u32, .{ .name = "out_flags", .decoration = .{ .flat = 6 } });

fn unpackColor(rgba: u32) Vec4 {
    const channels = (@as(@Vector(4, u32), @splat(rgba)) >> @Vector(4, u5){ 0, 8, 16, 24 }) & @as(@Vector(4, u32), @splat(255));
    return @as(Vec4, @floatFromInt(channels)) * @as(Vec4, @splat(1.0 / 255.0));
}

export fn main() callconv(.spirv_vertex) void {
    const uv: Vec2 = switch (std.spirv.vertex_index % 6) {
        0, 3 => .{ 0, 0 },
        1 => .{ 1, 0 },
        2, 4 => .{ 1, 1 },
        else => .{ 0, 1 },
    };
    const quad = quads.items[std.spirv.instance_index];
    const clip = clips.items[quad.clip_mask & 0xffff];
    const size: Vec2 = .{ quad.rect[2], quad.rect[3] };
    const pixel = Vec2{ quad.rect[0], quad.rect[1] } + uv * size;
    const normalized = pixel * uniforms.inv_viewport;
    // SDL GPU sets a flipped Vulkan viewport: the upper edge is NDC y = +1.
    std.spirv.position_out.* = .{ 2.0 * normalized[0] - 1.0, 1.0 - 2.0 * normalized[1], 0.0, 1.0 };

    const tl = unpackColor(quad.color_tl);
    const br = unpackColor(quad.color_br);
    out_color.* = tl + (br - tl) * @as(Vec4, @splat((uv[0] + uv[1]) * 0.5));
    out_local.* = (uv - @as(Vec2, @splat(0.5))) * size;
    out_atlas_uv.* = .{
        quad.uv_or_aux[0] + uv[0] * (quad.uv_or_aux[2] - quad.uv_or_aux[0]),
        quad.uv_or_aux[1] + uv[1] * (quad.uv_or_aux[3] - quad.uv_or_aux[1]),
        @floatFromInt(quad.border_shadow >> 16),
    };
    out_clip.* = .{ clip.x0, clip.y0, clip.x1, clip.y1 };
    out_half_size.* = size * @as(Vec2, @splat(0.5));
    out_radii.* = quad.radii_packed;
    out_flags.* = quad.flags;
}
