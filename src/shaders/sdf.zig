//! Pure SDF / packing math shared by the PureZig SPIR-V shaders and host-side
//! contract tests. Everything here is allocation-free, branch-light, and
//! derivative-free (`fwidth` is never needed: distances are in pixels).
const std = @import("std");
const agora = @import("agora_core");

pub const Vec2 = @Vector(2, f32);
pub const Vec4 = @Vector(4, f32);

pub const kind_mask: u32 = 0xf;
pub const border_bit: u32 = @as(u32, 1) << 4;
pub const shadow_bit: u32 = @as(u32, 1) << 5;
pub const opaque_bit: u32 = @as(u32, 1) << 6;

/// Peak shadow alpha relative to the fill color.
pub const shadow_strength: f32 = 0.5;

comptime {
    std.debug.assert((agora.QuadFlags{ .has_border = true }).raw() == border_bit);
    std.debug.assert((agora.QuadFlags{ .has_shadow = true }).raw() == shadow_bit);
    std.debug.assert((agora.QuadFlags{ .is_opaque = true }).raw() == opaque_bit);
}

pub inline fn quadKind(flags: u32) u32 {
    return flags & kind_mask;
}

pub inline fn hasBorder(flags: u32) bool {
    return (flags & border_bit) != 0;
}

pub inline fn hasShadow(flags: u32) bool {
    return (flags & shadow_bit) != 0;
}

/// Premultiplied RGBA8 (R in the low byte) to normalized floats.
pub fn unpackColor(rgba: u32) Vec4 {
    const channels = (@as(@Vector(4, u32), @splat(rgba)) >> @Vector(4, u5){ 0, 8, 16, 24 }) & @as(@Vector(4, u32), @splat(255));
    return @as(Vec4, @floatFromInt(channels)) * @as(Vec4, @splat(1.0 / 255.0));
}

/// Corner radii (TL, TR, BR, BL) clamped to the largest radius that fits.
pub fn unpackRadii(radii_packed: u32, half_size: Vec2) Vec4 {
    const raw = unpackBytes(radii_packed);
    const limit = @max(@min(half_size[0], half_size[1]), 0);
    return @min(raw, @as(Vec4, @splat(limit)));
}

/// (border_w, shadow_blur) in pixels from `border_shadow`.
pub fn unpackBorderShadow(border_shadow: u32) Vec2 {
    return .{
        @floatFromInt(border_shadow & 255),
        @floatFromInt((border_shadow >> 8) & 255),
    };
}

pub inline fn texLayer(border_shadow: u32) u32 {
    return border_shadow >> 16;
}

fn unpackBytes(v: u32) Vec4 {
    const bytes = (@as(@Vector(4, u32), @splat(v)) >> @Vector(4, u5){ 0, 8, 16, 24 }) & @as(@Vector(4, u32), @splat(255));
    return @floatFromInt(bytes);
}

/// Picks the radius of the quadrant containing `p` (center-relative pixels).
pub fn cornerRadius(p: Vec2, radii: Vec4) f32 {
    if (p[1] < 0) return if (p[0] < 0) radii[0] else radii[1];
    return if (p[0] < 0) radii[3] else radii[2];
}

/// Signed pixel distance to a rounded box centered at the origin (<0 inside).
pub fn roundedBoxDistance(p: Vec2, half_size: Vec2, radius: f32) f32 {
    const r = @max(radius, 0);
    const q = @abs(p) - half_size + @as(Vec2, @splat(r));
    const outer = @max(q, @as(Vec2, @splat(0)));
    return @sqrt(@reduce(.Add, outer * outer)) + @min(@max(q[0], q[1]), 0) - r;
}

pub fn smoothstep(edge0: f32, edge1: f32, x: f32) f32 {
    const t = std.math.clamp((x - edge0) / (edge1 - edge0), 0, 1);
    return t * t * (3 - 2 * t);
}

/// Analytical one-pixel anti-aliasing: coverage of a pixel centered at signed
/// distance `d`, with the transition width scaled by `1 / sharpness`.
pub fn aaCoverage(d: f32, sharpness: f32) f32 {
    const s = if (sharpness > 0) sharpness else 1.0;
    const half_width = 0.5 / s;
    return 1.0 - smoothstep(-half_width, half_width, d);
}

/// Crisp stroke of width `border` lying just inside the outer edge.
pub fn borderCoverage(d: f32, border: f32, sharpness: f32) f32 {
    const outer = aaCoverage(d, sharpness);
    const inner = aaCoverage(d + border, sharpness);
    return @max(outer - inner, 0);
}

/// Soft shadow alpha that fades from `shadow_strength` at the edge to zero
/// at `blur` pixels outside it.
pub fn shadowAlpha(d: f32, blur: f32) f32 {
    if (blur <= 0) return 0;
    return shadow_strength * (1.0 - smoothstep(0, blur, d));
}

/// Total solid-SDF coverage for one fragment.
pub fn solidCoverage(p: Vec2, half_size: Vec2, radii: Vec4, border_shadow: Vec2, flags: u32, sharpness: f32) f32 {
    const d = roundedBoxDistance(p, half_size, cornerRadius(p, radii));
    var coverage = if (hasBorder(flags) and border_shadow[0] > 0)
        borderCoverage(d, border_shadow[0], sharpness)
    else
        aaCoverage(d, sharpness);
    if (hasShadow(flags)) coverage = @max(coverage, shadowAlpha(d, border_shadow[1]));
    return coverage;
}

/// Rounded-rect fill coverage for textured image quads: the analytical AA
/// mask that clips image corners (border/shadow bits are ignored).
pub fn imageCoverage(p: Vec2, half_size: Vec2, radii: Vec4, sharpness: f32) f32 {
    const d = roundedBoxDistance(p, half_size, cornerRadius(p, radii));
    return aaCoverage(d, sharpness);
}

/// Premultiplied texel modulated by a premultiplied tint and coverage.
pub fn modulateImage(texel: Vec4, tint: Vec4, coverage: f32) Vec4 {
    return texel * tint * @as(Vec4, @splat(coverage));
}

pub inline fn clipContains(xy: Vec2, clip: Vec4) bool {
    return xy[0] >= clip[0] and xy[1] >= clip[1] and xy[0] < clip[2] and xy[1] < clip[3];
}

/// True when the (possibly shadow-expanded) quad rect and its clip overlap.
pub fn rectOverlapsClip(rect: Vec4, clip: Vec4) bool {
    return rect[0] < clip[2] and rect[1] < clip[3] and
        rect[0] + rect[2] > clip[0] and rect[1] + rect[3] > clip[1] and
        rect[2] > 0 and rect[3] > 0;
}

/// Diagonal TL -> BR interpolation weight for a normalized corner `uv`.
pub inline fn gradientWeight(uv: Vec2) f32 {
    return std.math.clamp((uv[0] + uv[1]) * 0.5, 0, 1);
}

const testing = std.testing;
const eps = 1e-4;

test "rounded box distance is signed in pixels" {
    const half: Vec2 = .{ 10, 5 };
    try testing.expectApproxEqAbs(@as(f32, -5), roundedBoxDistance(.{ 0, 0 }, half, 0), eps);
    try testing.expectApproxEqAbs(@as(f32, 2), roundedBoxDistance(.{ 12, 0 }, half, 0), eps);
    // Corner with radius 4: center of curvature at (6, 1).
    try testing.expectApproxEqAbs(@as(f32, 1), roundedBoxDistance(.{ 6 + 5 * 0.6, 1 + 5 * 0.8 }, half, 4), eps);
}

test "image coverage clips rounded corners and modulates premultiplied texels" {
    const half: Vec2 = .{ 20, 10 };
    const radii: Vec4 = @splat(6);
    try testing.expectEqual(@as(f32, 1), imageCoverage(.{ 0, 0 }, half, radii, 1));
    try testing.expectEqual(@as(f32, 0), imageCoverage(.{ 19.5, 9.5 }, half, radii, 1));
    try testing.expectEqual(@as(f32, 1), imageCoverage(.{ 19, 9 }, half, @splat(0), 1));
    const out = modulateImage(.{ 0.5, 0.25, 0, 0.5 }, .{ 1, 0.5, 1, 1 }, 0.5);
    try testing.expectApproxEqAbs(@as(f32, 0.25), out[0], eps);
    try testing.expectApproxEqAbs(@as(f32, 0.0625), out[1], eps);
    try testing.expectApproxEqAbs(@as(f32, 0.25), out[3], eps);
}

test "analytical AA coverage spans exactly one pixel" {
    try testing.expectApproxEqAbs(@as(f32, 1), aaCoverage(-0.5, 1), eps);
    try testing.expectApproxEqAbs(@as(f32, 0.5), aaCoverage(0, 1), eps);
    try testing.expectApproxEqAbs(@as(f32, 0), aaCoverage(0.5, 1), eps);
    try testing.expectApproxEqAbs(@as(f32, 0), aaCoverage(0.25, 2), eps);
    try testing.expectApproxEqAbs(@as(f32, 0.5), aaCoverage(0, 0), eps);
}
