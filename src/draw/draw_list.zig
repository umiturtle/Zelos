//! Frame DrawList: accumulates 64-byte `QuadInstance` records and 16-byte
//! `ClipRect` regions and sorts by `AlphaDrawKey.sortValue()` (layer -> seq
//! -> pipeline). Only the initial opaque run can skip blending: drawing a
//! later opaque quad before an earlier translucent one changes the result.
//!
//! Pre-sized frames (`ensureCapacity` + `resetRetainingCapacity`) execute
//! `pushClip` / `pushRect` / `pushGlyph` / `pushImage` / `emitScene` / `emitTextRun` /
//! `finalize` with zero heap allocations.
const std = @import("std");
const agora = @import("agora_core");
const scene = @import("zelos_scene");
const text = @import("zelos_text");

pub const QuadInstance = agora.QuadInstance;
pub const QuadFlags = agora.QuadFlags;
pub const QuadKind = agora.QuadKind;
pub const ClipRect = agora.ClipRect;
pub const AlphaDrawKey = agora.AlphaDrawKey;
pub const Color = agora.Color;

pub const DrawError = error{
    ClipLimitExceeded,
    QuadLimitExceeded,
    InvalidUtf8,
};

pub const AlphaEntry = struct {
    key: AlphaDrawKey,
    quad: QuadInstance,
};

pub const RectDrawSpec = struct {
    rect: [4]f32,
    color_tl: Color,
    color_br: ?Color = null,
    /// Corner radii in pixels, clockwise from the top-left.
    radii: [4]u8 = @splat(0),
    border_width: u8 = 0,
    shadow_blur: u8 = 0,
    layer: u8 = 0,
    mask_id: u16 = 0,
    /// When `null`, opacity is derived from colors, radii, border, and shadow.
    force_opaque: ?bool = null,
};

pub const GlyphDrawSpec = struct {
    x: f32,
    y: f32,
    glyph: text.GlyphEntry,
    color: Color,
    layer: u8 = 0,
    mask_id: u16 = 0,
};

/// Textured RGBA image quad sampled from the Set 2 / binding 1 image atlas.
pub const ImageSpec = struct {
    rect: [4]f32,
    /// Normalized atlas UV `[u0, v0, u1, v1]`.
    uv: [4]f32 = .{ 0, 0, 1, 1 },
    tex_layer: u16 = 0,
    /// Corner radii in pixels, clockwise from the top-left (SDF-clipped).
    radii: [4]u8 = @splat(0),
    /// Straight-alpha tint multiplied with the premultiplied texel.
    tint: Color = Color.white,
    layer: u8 = 0,
    mask_id: u16 = 0,
    /// Set when the image content is known to be fully opaque (no alpha texels).
    /// Rounded corners or a translucent tint always route to the alpha pass.
    content_opaque: bool = false,
};

pub const unbounded_clip: ClipRect = .{
    .x0 = -1.0e30,
    .y0 = -1.0e30,
    .x1 = 1.0e30,
    .y1 = 1.0e30,
};

pub inline fn clipFromSceneRect(r: scene.Rect) ClipRect {
    return .{
        .x0 = r.x,
        .y0 = r.y,
        .x1 = r.right(),
        .y1 = r.bottom(),
    };
}

pub inline fn intersectClip(a: ClipRect, b: ClipRect) ClipRect {
    const x0 = @max(a.x0, b.x0);
    const y0 = @max(a.y0, b.y0);
    const x1 = @max(x0, @min(a.x1, b.x1));
    const y1 = @max(y0, @min(a.y1, b.y1));
    return .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 };
}

pub inline fn packRadii(r: [4]u8) u32 {
    return @as(u32, r[0]) |
        (@as(u32, r[1]) << 8) |
        (@as(u32, r[2]) << 16) |
        (@as(u32, r[3]) << 24);
}

pub inline fn packBorderShadowLayer(border_w: u8, shadow_blur: u8, tex_layer: u16) u32 {
    return @as(u32, border_w) |
        (@as(u32, shadow_blur) << 8) |
        (@as(u32, tex_layer) << 16);
}

/// Per-frame GPU draw command accumulator with opaque/alpha pass splitting.
pub const DrawList = struct {
    root_clip: ClipRect = unbounded_clip,
    clips: std.ArrayList(ClipRect) = .empty,
    // The root clip is implicit on the stack (id 0).
    clip_stack: std.ArrayList(u16) = .empty,
    entries: std.ArrayList(AlphaEntry) = .empty,
    ordered_quads: std.ArrayList(QuadInstance) = .empty,
    opaque_prefix: usize = 0,
    finalized: bool = false,

    pub const empty: DrawList = .{};

    pub fn init() DrawList {
        return .empty;
    }

    pub fn deinit(self: *DrawList, allocator: std.mem.Allocator) void {
        self.clips.deinit(allocator);
        self.clip_stack.deinit(allocator);
        self.entries.deinit(allocator);
        self.ordered_quads.deinit(allocator);
        self.* = .empty;
    }

    /// Pre-allocates backing storage for zero-allocation steady-state frames.
    pub fn ensureCapacity(
        self: *DrawList,
        allocator: std.mem.Allocator,
        opaque_cap: usize,
        alpha_cap: usize,
        clip_cap: usize,
    ) !void {
        const quad_cap = std.math.add(usize, opaque_cap, alpha_cap) catch return error.QuadLimitExceeded;
        if (quad_cap > std.math.maxInt(u32)) return error.QuadLimitExceeded;
        const min_clips = @max(clip_cap, 1);
        try self.clips.ensureTotalCapacity(allocator, min_clips);
        try self.clip_stack.ensureTotalCapacity(allocator, min_clips - 1);
        try self.entries.ensureTotalCapacity(allocator, quad_cap);
        try self.ordered_quads.ensureTotalCapacity(allocator, quad_cap);
    }

    /// Resets per-frame commands without freeing allocated buffers.
    pub fn resetRetainingCapacity(self: *DrawList) void {
        self.resetWithClip(unbounded_clip);
    }

    /// Resets per-frame commands with an explicit root viewport clip without freeing.
    pub fn resetWithClip(self: *DrawList, root_clip: ClipRect) void {
        self.root_clip = root_clip;
        self.clips.clearRetainingCapacity();
        self.clip_stack.clearRetainingCapacity();
        self.entries.clearRetainingCapacity();
        self.ordered_quads.clearRetainingCapacity();
        self.opaque_prefix = 0;
        self.finalized = false;
    }

    pub inline fn currentClipId(self: *const DrawList) u16 {
        return self.clip_stack.last() orelse 0;
    }

    pub inline fn currentClip(self: *const DrawList) ClipRect {
        if (self.clips.items.len == 0) return self.root_clip;
        return self.clips.items[self.currentClipId()];
    }

    /// Intersects `rect` with the current clip, pushes a new `ClipRect` entry,
    /// and makes it active on the clip stack.
    pub fn pushClip(self: *DrawList, allocator: std.mem.Allocator, rect: ClipRect) !u16 {
        const index = @max(self.clips.items.len, 1);
        if (index > std.math.maxInt(u16)) return error.ClipLimitExceeded;
        const clip_id: u16 = @intCast(index);
        const intersected = intersectClip(self.currentClip(), rect);
        try self.clips.ensureTotalCapacity(allocator, index + 1);
        try self.clip_stack.ensureUnusedCapacity(allocator, 1);
        if (self.clips.items.len == 0) self.clips.appendAssumeCapacity(self.root_clip);
        self.clips.appendAssumeCapacity(intersected);
        self.clip_stack.appendAssumeCapacity(clip_id);
        self.finalized = false;
        return clip_id;
    }

    /// Pops the top clip while keeping the root clip (id 0) intact.
    pub fn popClip(self: *DrawList) void {
        _ = self.clip_stack.pop();
    }

    /// Submits a pre-built `QuadInstance`. Pass selection happens at `finalize`.
    pub fn pushQuad(
        self: *DrawList,
        allocator: std.mem.Allocator,
        quad: QuadInstance,
        layer: u8,
    ) !void {
        if (self.entries.items.len >= std.math.maxInt(u32)) return error.QuadLimitExceeded;
        const key: AlphaDrawKey = .{
            .pipeline = @truncate(quad.flags),
            .seq = @intCast(self.entries.items.len),
            .layer = layer,
        };
        // Do not mutate frame contents until every backing buffer can grow.
        try self.entries.ensureUnusedCapacity(allocator, 1);
        try self.ordered_quads.ensureUnusedCapacity(allocator, 1);
        if (self.clips.items.len == 0) try self.clips.append(allocator, self.root_clip);
        self.entries.appendAssumeCapacity(.{ .key = key, .quad = quad });
        self.ordered_quads.appendAssumeCapacity(quad);
        self.finalized = false;
    }

    /// Emits a solid/rounded/bordered/shadowed SDF rectangle quad.
    pub fn pushRect(self: *DrawList, allocator: std.mem.Allocator, spec: RectDrawSpec) !void {
        const br = spec.color_br orelse spec.color_tl;
        const has_radii = (spec.radii[0] | spec.radii[1] | spec.radii[2] | spec.radii[3]) != 0;
        const auto_opaque = spec.color_tl.a == 255 and br.a == 255 and
            !has_radii and spec.border_width == 0 and spec.shadow_blur == 0 and spec.mask_id == 0;
        const is_opaque = spec.force_opaque orelse auto_opaque;

        const flags: QuadFlags = .{
            .kind = .solid_sdf,
            .has_border = spec.border_width > 0,
            .has_shadow = spec.shadow_blur > 0,
            .is_opaque = is_opaque,
        };
        const quad: QuadInstance = .{
            .rect = spec.rect,
            .uv_or_aux = @splat(0.0),
            .color_tl = spec.color_tl.toPremultipliedRgbaU32(),
            .color_br = br.toPremultipliedRgbaU32(),
            .radii_packed = packRadii(spec.radii),
            .border_shadow = packBorderShadowLayer(spec.border_width, spec.shadow_blur, 0),
            .clip_id = self.currentClipId(),
            .mask_id = spec.mask_id,
            .flags = flags.raw(),
        };
        try self.pushQuad(allocator, quad, spec.layer);
    }

    /// Emits a textured alpha glyph quad from a cached `GlyphEntry`.
    pub fn pushGlyph(self: *DrawList, allocator: std.mem.Allocator, spec: GlyphDrawSpec) !void {
        if (spec.glyph.width == 0 or spec.glyph.height == 0 or spec.color.a == 0) return;
        const flags: QuadFlags = .{
            .kind = .glyph_alpha,
            .is_opaque = false,
        };
        const premul = spec.color.toPremultipliedRgbaU32();
        const quad: QuadInstance = .{
            .rect = .{
                spec.x + @as(f32, @floatFromInt(spec.glyph.bearing_x)),
                spec.y - @as(f32, @floatFromInt(spec.glyph.bearing_y)),
                @floatFromInt(spec.glyph.width),
                @floatFromInt(spec.glyph.height),
            },
            .uv_or_aux = spec.glyph.uv,
            .color_tl = premul,
            .color_br = premul,
            .radii_packed = 0,
            .border_shadow = packBorderShadowLayer(0, 0, spec.glyph.tex_layer),
            .clip_id = self.currentClipId(),
            .mask_id = spec.mask_id,
            .flags = flags.raw(),
        };
        try self.pushQuad(allocator, quad, spec.layer);
    }

    /// Emits a `QuadKind.rgba_image` quad. Skipped when the tint is fully
    /// transparent or the rect is empty.
    pub fn pushImage(self: *DrawList, allocator: std.mem.Allocator, spec: ImageSpec) !void {
        if (spec.tint.a == 0 or !(spec.rect[2] > 0) or !(spec.rect[3] > 0)) return;
        const has_radii = (spec.radii[0] | spec.radii[1] | spec.radii[2] | spec.radii[3]) != 0;
        const flags: QuadFlags = .{
            .kind = .rgba_image,
            .is_opaque = spec.content_opaque and spec.tint.a == 255 and !has_radii and spec.mask_id == 0,
        };
        const tint = spec.tint.toPremultipliedRgbaU32();
        const quad: QuadInstance = .{
            .rect = spec.rect,
            .uv_or_aux = spec.uv,
            .color_tl = tint,
            .color_br = tint,
            .radii_packed = packRadii(spec.radii),
            .border_shadow = packBorderShadowLayer(0, 0, spec.tex_layer),
            .clip_id = self.currentClipId(),
            .mask_id = spec.mask_id,
            .flags = flags.raw(),
        };
        try self.pushQuad(allocator, quad, spec.layer);
    }

    /// Sorts by layer then submission order and materializes both passes.
    /// Draw the opaque prefix first, then the rest with premultiplied blending.
    /// An opaque quad in the second pass still covers everything behind it.
    pub fn finalize(self: *DrawList) void {
        if (self.finalized) return;
        const Sorter = struct {
            fn lessThan(_: void, a: AlphaEntry, b: AlphaEntry) bool {
                return a.key.sortValue() < b.key.sortValue();
            }
        };
        std.mem.sort(AlphaEntry, self.entries.items, {}, Sorter.lessThan);
        var prefix: usize = 0;
        for (self.entries.items, self.ordered_quads.items, 0..) |entry, *quad, i| {
            quad.* = entry.quad;
            const flags: QuadFlags = @bitCast(entry.quad.flags);
            if (i == prefix and flags.is_opaque) prefix += 1;
        }
        self.opaque_prefix = prefix;
        self.finalized = true;
    }

    pub inline fn clipRects(self: *const DrawList) []const ClipRect {
        return self.clips.items;
    }

    /// Unblended prefix in painter order; read only after `finalize`.
    pub inline fn opaqueQuads(self: *const DrawList) []const QuadInstance {
        std.debug.assert(self.finalized);
        return self.ordered_quads.items[0..self.opaque_prefix];
    }

    /// Premultiplied blend pass in painter order; read only after `finalize`.
    pub inline fn alphaQuads(self: *const DrawList) []const QuadInstance {
        std.debug.assert(self.finalized);
        return self.ordered_quads.items[self.opaque_prefix..];
    }

    pub inline fn alphaEntries(self: *const DrawList) []const AlphaEntry {
        std.debug.assert(self.finalized);
        return self.entries.items[self.opaque_prefix..];
    }

    pub inline fn totalQuadCount(self: *const DrawList) usize {
        return self.entries.items.len;
    }

    /// Bridges `zelos_scene.SlotTree` into this `DrawList`, emitting visible
    /// styled nodes with their intersected clip rects. Returns emitted count.
    pub fn emitScene(
        self: *DrawList,
        allocator: std.mem.Allocator,
        tree: *const scene.SlotTree,
        viewport: scene.Rect,
        visible_scratch: *std.ArrayList(scene.VisibleNode),
    ) !usize {
        const base = self.currentClip();
        const bounds = intersectClip(base, clipFromSceneRect(viewport));
        const effective_viewport = scene.Rect.init(bounds.x0, bounds.y0, bounds.x1 - bounds.x0, bounds.y1 - bounds.y0);
        try tree.collectVisible(allocator, effective_viewport, visible_scratch);
        var emitted: usize = 0;
        var has_clip = false;
        var active_clip = base;
        defer if (has_clip) self.popClip();
        for (visible_scratch.items) |vis| {
            const node = tree.get(vis.id) orelse continue;
            const bg = applyOpacity(node.style.background, node.style.opacity);
            if (bg.a == 0 and node.style.border_width == 0 and node.style.shadow_blur == 0) continue;

            const desired_clip = clipFromSceneRect(vis.clip);
            if (!std.meta.eql(active_clip, desired_clip)) {
                if (has_clip) self.popClip();
                has_clip = false;
                if (!std.meta.eql(base, desired_clip)) {
                    _ = try self.pushClip(allocator, desired_clip);
                    has_clip = true;
                }
                active_clip = desired_clip;
            }

            try self.pushRect(allocator, .{
                .rect = vis.rect.toArray(),
                .color_tl = bg,
                .radii = @splat(node.style.radius),
                .border_width = node.style.border_width,
                .shadow_blur = node.style.shadow_blur,
                .layer = node.layer,
            });
            emitted += 1;
        }
        return emitted;
    }

    /// Bridges `zelos_text.GlyphCache` into this `DrawList`, laying out a UTF-8
    /// run from `(origin_x, baseline_y)` using cached glyphs. Allocation-free
    /// when `DrawList` is pre-sized. Returns the count of emitted glyph quads.
    /// Uses per-codepoint metrics; shaping and fallback are outside this method.
    pub fn emitTextRun(
        self: *DrawList,
        allocator: std.mem.Allocator,
        cache: *const text.GlyphCache,
        font_id: u16,
        size_px_q6: u16,
        origin_x: f32,
        baseline_y: f32,
        color: Color,
        layer: u8,
        utf8_text: []const u8,
    ) !usize {
        const view = std.unicode.Utf8View.init(utf8_text) catch return error.InvalidUtf8;
        var it = view.iterator();
        var pen_x = origin_x;
        var emitted: usize = 0;
        while (it.nextCodepoint()) |cp| {
            const glyph = cache.get(.{
                .font_id = font_id,
                .codepoint = cp,
                .size_px_q6 = size_px_q6,
            }) orelse continue;
            if (glyph.width > 0 and glyph.height > 0 and color.a > 0) {
                try self.pushGlyph(allocator, .{
                    .x = pen_x,
                    .y = baseline_y,
                    .glyph = glyph,
                    .color = color,
                    .layer = layer,
                });
                emitted += 1;
            }
            pen_x += glyph.advance_x;
        }
        return emitted;
    }
};

inline fn applyOpacity(c: Color, opacity: u8) Color {
    if (opacity == 255) return c;
    return .{
        .r = c.r,
        .g = c.g,
        .b = c.b,
        .a = @intCast((@as(u16, c.a) * @as(u16, opacity) + 127) / 255),
    };
}

test {
    _ = @import("draw_list_test.zig");
}

test "DrawList: failed clip and quad growth leaves the frame unchanged" {
    const root_clip: ClipRect = .{ .x0 = 0, .y0 = 0, .x1 = 20, .y1 = 20 };
    const spec: RectDrawSpec = .{ .rect = .{ 0, 0, 1, 1 }, .color_tl = Color.rgba(255, 0, 0, 128) };
    for (0..3) |fail_index| {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        const allocator = failing.allocator();
        var dl = DrawList.init();
        defer dl.deinit(allocator);
        dl.resetWithClip(root_clip);
        dl.finalize();

        if (fail_index < 2) {
            try std.testing.expectError(error.OutOfMemory, dl.pushClip(allocator, unbounded_clip));
            try std.testing.expectEqual(@as(usize, 0), dl.clipRects().len);
        }
        try std.testing.expectError(error.OutOfMemory, dl.pushRect(allocator, spec));
        try std.testing.expectEqual(@as(usize, 0), dl.totalQuadCount());
        try std.testing.expectEqual(@as(usize, 0), dl.clipRects().len);
        try std.testing.expect(dl.finalized);
        try std.testing.expectEqual(root_clip, dl.currentClip());

        failing.fail_index = std.math.maxInt(usize);
        try std.testing.expectEqual(@as(u16, 1), try dl.pushClip(allocator, unbounded_clip));
        try dl.pushRect(allocator, spec);
        dl.finalize();
        try std.testing.expectEqual(root_clip, dl.clipRects()[0]);
        try std.testing.expectEqual(@as(u16, 1), dl.alphaQuads()[0].clip_id);
        try std.testing.expectEqual(@as(u32, 0), dl.alphaEntries()[0].key.seq);
    }
}
