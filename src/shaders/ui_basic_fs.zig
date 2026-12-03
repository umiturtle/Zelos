//! Basic premultiplied quad shader: rectangular clipping, solid/rounded
//! fills, and glyph coverage from a single-level R8 atlas texture array.
const std = @import("std");
const agora = @import("agora_core");
const bindings = @import("root.zig");
const layout = @import("gpu_layout.zig");
const Vec2 = layout.Vec2;
const Vec3 = layout.Vec3;
const Vec4 = layout.Vec4;

const AtlasImage = @SpirvType(.{ .image = .{
    .usage = .{ .sampled = f32 },
    .format = .unknown,
    .dim = .@"2d",
    .depth = .not_depth,
    .access = .unknown,
    .arrayed = true,
    .multisampled = false,
} });
const AtlasSampler = @SpirvType(.{ .sampled_image = AtlasImage });
const atlas = @extern(*addrspace(.constant) const AtlasSampler, .{
    .name = "glyph_atlas",
    .decoration = bindings.glyph_atlas_sampler_binding.decoration(),
});
const uniforms = @extern(*addrspace(.uniform) const layout.FragmentBlock, .{
    .name = "fragment_uniforms",
    .decoration = bindings.fragment_uniforms_binding.decoration(),
});

const in_local = @extern(*addrspace(.input) const Vec2, .{ .name = "in_local", .decoration = .{ .location = 0 } });
const in_color = @extern(*addrspace(.input) const Vec4, .{ .name = "in_color", .decoration = .{ .location = 1 } });
const in_atlas_uv = @extern(*addrspace(.input) const Vec3, .{ .name = "in_atlas_uv", .decoration = .{ .location = 2 } });
const in_clip = @extern(*addrspace(.input) const Vec4, .{ .name = "in_clip", .decoration = .{ .flat = 3 } });
const in_half_size = @extern(*addrspace(.input) const Vec2, .{ .name = "in_half_size", .decoration = .{ .flat = 4 } });
const in_radii = @extern(*addrspace(.input) const u32, .{ .name = "in_radii", .decoration = .{ .flat = 5 } });
const in_flags = @extern(*addrspace(.input) const u32, .{ .name = "in_flags", .decoration = .{ .flat = 6 } });
const out_color = @extern(*addrspace(.output) Vec4, .{ .name = "out_color", .decoration = .{ .location = 0 } });

fn glyphCoverage(uv: Vec3) f32 {
    // Explicit LOD avoids derivatives in a branch that selects the quad kind.
    const texel = asm volatile (
        \\%sampler = OpLoad %SamplerType %tex
        \\%result = OpImageSampleExplicitLod %ColorType %sampler %uv Lod %lod
        : [result] "" (-> Vec4),
        : [SamplerType] "t" (AtlasSampler),
          [ColorType] "t" (Vec4),
          [tex] "" (atlas),
          [uv] "" (uv),
          [lod] "" (@as(f32, 0)),
    );
    return texel[0];
}

fn roundedCoverage(p: Vec2, half_size: Vec2, radii: u32) f32 {
    const shift: u5 = if (p[1] < 0) (if (p[0] < 0) 0 else 8) else (if (p[0] < 0) 24 else 16);
    const radius = @min(@as(f32, @floatFromInt((radii >> shift) & 255)), @min(half_size[0], half_size[1]));
    if (radius <= 0) return 1.0;
    const q = @abs(p) - half_size + @as(Vec2, @splat(radius));
    const outer = @max(q, @as(Vec2, @splat(0)));
    const distance = @sqrt(@reduce(.Add, outer * outer)) + @min(@max(q[0], q[1]), 0) - radius;
    const sharpness = if (uniforms.aa_sharpness > 0) uniforms.aa_sharpness else 1.0;
    return @min(@max(0.5 - distance * sharpness, 0), 1);
}

fn encodeSrgb(linear: f32) f32 {
    if (linear <= 0.0031308) return 12.92 * linear;
    return 1.055 * @exp2(@log2(linear) * (1.0 / 2.4)) - 0.055;
}

fn discard() noreturn {
    @setRuntimeSafety(false);
    // OpKill terminates the block. Start a dead block for Zig's unreachable.
    asm volatile (
        \\OpKill
        \\%dead = OpLabel
    );
    unreachable;
}

export fn main() callconv(.{ .spirv_fragment = .{} }) void {
    const xy = std.spirv.frag_coord;
    const clip = in_clip.*;
    if (xy[0] < clip[0] or xy[1] < clip[1] or xy[0] >= clip[2] or xy[1] >= clip[3]) discard();

    const kind: u32 = in_flags.* & 0xf;
    const coverage = switch (kind) {
        @backingInt(agora.QuadKind.solid_sdf) => roundedCoverage(in_local.*, in_half_size.*, in_radii.*),
        @backingInt(agora.QuadKind.glyph_alpha) => glyphCoverage(in_atlas_uv.*),
        else => 0,
    };
    if (coverage <= 0) discard();

    var color = in_color.*;
    const alpha = color[3];
    if (uniforms.apply_srgb_encode != 0 and alpha > 0) {
        // Convert RGB in straight-alpha space, then premultiply again.
        color = .{
            encodeSrgb(color[0] / alpha) * alpha,
            encodeSrgb(color[1] / alpha) * alpha,
            encodeSrgb(color[2] / alpha) * alpha,
            alpha,
        };
    }
    out_color.* = color * @as(Vec4, @splat(coverage));
}
