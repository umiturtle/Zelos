//! Expand one Agora quad per instance. The renderer uses a full pixel viewport
//! and draws six triangle-list vertices per instance.
//!
//! Per vertex this stage: looks up the quad's `ClipRect` by `clip_id`, culls
//! quads that do not touch their clip (degenerate triangles), grows shadowed
//! quads by `shadow_blur`, interpolates `color_tl -> color_br` linearly, and
//! forwards pixel-space local coords plus unpacked radii / border / shadow.
const std = @import("std");
const agora = @import("agora_core");
const bindings = @import("root.zig");
const layout = @import("gpu_layout.zig");
const sdf = @import("sdf.zig");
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
const out_radii = @extern(*addrspace(.output) Vec4, .{ .name = "out_radii", .decoration = .{ .flat = 5 } });
const out_flags = @extern(*addrspace(.output) u32, .{ .name = "out_flags", .decoration = .{ .flat = 6 } });
const out_border_shadow = @extern(*addrspace(.output) Vec2, .{ .name = "out_border_shadow", .decoration = .{ .flat = 7 } });

export fn main() callconv(.spirv_vertex) void {
    const corner: Vec2 = switch (std.spirv.vertex_index % 6) {
        0, 3 => .{ 0, 0 },
        1 => .{ 1, 0 },
        2, 4 => .{ 1, 1 },
        else => .{ 0, 1 },
    };
    const quad = quads.items[std.spirv.instance_index];
    const clip_rect = clips.items[quad.clip_mask & 0xffff];
    const clip: Vec4 = .{ clip_rect.x0, clip_rect.y0, clip_rect.x1, clip_rect.y1 };
    const flags = quad.flags;
    const border_shadow = sdf.unpackBorderShadow(quad.border_shadow);

    // Shadowed quads grow by the blur radius so the falloff has room to fade.
    const grow: f32 = if (sdf.hasShadow(flags)) border_shadow[1] else 0;
    const size: Vec2 = .{ quad.rect[2], quad.rect[3] };
    const half_size = size * @as(Vec2, @splat(0.5));
    const grown_origin = Vec2{ quad.rect[0], quad.rect[1] } - @as(Vec2, @splat(grow));
    const grown_size = size + @as(Vec2, @splat(2 * grow));
    const grown: Vec4 = .{ grown_origin[0], grown_origin[1], grown_size[0], grown_size[1] };

    const pixel = grown_origin + corner * grown_size;
    const normalized = pixel * uniforms.inv_viewport;
    // SDL GPU sets a flipped Vulkan viewport: the upper edge is NDC y = +1.
    if (sdf.rectOverlapsClip(grown, clip)) {
        std.spirv.position_out.* = .{ 2.0 * normalized[0] - 1.0, 1.0 - 2.0 * normalized[1], 0.0, 1.0 };
    } else {
        // Degenerate triangle: the rasterizer culls fully clipped quads.
        std.spirv.position_out.* = .{ 0, 0, 0, 1 };
    }

    // Pixel-space coords relative to the un-grown rect center.
    const local = pixel - Vec2{ quad.rect[0], quad.rect[1] } - half_size;
    const rect_uv = (local + half_size) / @max(size, @as(Vec2, @splat(1e-6)));
    const tl = sdf.unpackColor(quad.color_tl);
    const br = sdf.unpackColor(quad.color_br);
    out_color.* = tl + (br - tl) * @as(Vec4, @splat(sdf.gradientWeight(rect_uv)));
    out_local.* = local;
    out_atlas_uv.* = .{
        quad.uv_or_aux[0] + corner[0] * (quad.uv_or_aux[2] - quad.uv_or_aux[0]),
        quad.uv_or_aux[1] + corner[1] * (quad.uv_or_aux[3] - quad.uv_or_aux[1]),
        @floatFromInt(sdf.texLayer(quad.border_shadow)),
    };
    out_clip.* = clip;
    out_half_size.* = half_size;
    out_radii.* = sdf.unpackRadii(quad.radii_packed, half_size);
    out_flags.* = flags;
    out_border_shadow.* = border_shadow;
}
