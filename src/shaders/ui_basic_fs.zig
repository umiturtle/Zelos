//! Basic premultiplied quad shader: clip-rect containment, anti-aliased
//! rounded-rect SDF fills, crisp border strokes, soft shadows, and glyph
//! coverage from a single-level R8 atlas texture array, and premultiplied
//! RGBA image quads clipped by the same anti-aliased rounded-rect SDF.
//!
//! Anti-aliasing is analytical: `in_local` and `in_half_size` are in pixels,
//! so the signed distance is already in screen pixels and no `fwidth` is used.
const std = @import("std");
const agora = @import("agora_core");
const bindings = @import("root.zig");
const layout = @import("gpu_layout.zig");
const sdf = @import("sdf.zig");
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
const image_atlas = @extern(*addrspace(.constant) const AtlasSampler, .{
    .name = "image_atlas",
    .decoration = bindings.image_atlas_sampler_binding.decoration(),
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
const in_radii = @extern(*addrspace(.input) const Vec4, .{ .name = "in_radii", .decoration = .{ .flat = 5 } });
const in_flags = @extern(*addrspace(.input) const u32, .{ .name = "in_flags", .decoration = .{ .flat = 6 } });
const in_border_shadow = @extern(*addrspace(.input) const Vec2, .{ .name = "in_border_shadow", .decoration = .{ .flat = 7 } });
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

fn sampleImage(uv: Vec3) Vec4 {
    // Explicit LOD 0: no implicit derivatives inside non-uniform control flow.
    return asm volatile (
        \\%sampler = OpLoad %SamplerType %tex
        \\%result = OpImageSampleExplicitLod %ColorType %sampler %uv Lod %lod
        : [result] "" (-> Vec4),
        : [SamplerType] "t" (AtlasSampler),
          [ColorType] "t" (Vec4),
          [tex] "" (image_atlas),
          [uv] "" (uv),
          [lod] "" (@as(f32, 0)),
    );
}

fn encodePremultiplied(color: Vec4) Vec4 {
    const alpha = color[3];
    if (uniforms.apply_srgb_encode == 0 or alpha <= 0) return color;
    // Convert RGB in straight-alpha space, then premultiply again.
    return .{
        encodeSrgb(color[0] / alpha) * alpha,
        encodeSrgb(color[1] / alpha) * alpha,
        encodeSrgb(color[2] / alpha) * alpha,
        alpha,
    };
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
    const frag = std.spirv.frag_coord;
    if (!sdf.clipContains(.{ frag[0], frag[1] }, in_clip.*)) discard();

    const flags = in_flags.*;
    if (sdf.quadKind(flags) == @backingInt(agora.QuadKind.rgba_image)) {
        const coverage = sdf.imageCoverage(in_local.*, in_half_size.*, in_radii.*, uniforms.aa_sharpness);
        if (coverage <= 0) discard();
        const color = sdf.modulateImage(sampleImage(in_atlas_uv.*), in_color.*, coverage);
        if (color[3] <= 0) discard();
        out_color.* = encodePremultiplied(color);
        return;
    }

    const coverage = switch (sdf.quadKind(flags)) {
        @backingInt(agora.QuadKind.solid_sdf) => sdf.solidCoverage(
            in_local.*,
            in_half_size.*,
            in_radii.*,
            in_border_shadow.*,
            flags,
            uniforms.aa_sharpness,
        ),
        @backingInt(agora.QuadKind.glyph_alpha) => glyphCoverage(in_atlas_uv.*),
        else => 0,
    };
    if (coverage <= 0) discard();
    out_color.* = encodePremultiplied(in_color.*) * @as(Vec4, @splat(coverage));
}
