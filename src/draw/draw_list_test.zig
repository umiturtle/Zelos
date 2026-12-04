const std = @import("std");
const agora = @import("agora_core");
const scene = @import("zelos_scene");
const text = @import("zelos_text");
const subject = @import("draw_list.zig");

const DrawList = subject.DrawList;
const Color = subject.Color;
const QuadKind = subject.QuadKind;
const ClipRect = subject.ClipRect;
const RectDrawSpec = subject.RectDrawSpec;
const testing = std.testing;

test "DrawList: splits opaque and alpha quads automatically" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);

    try dl.pushRect(allocator, .{
        .rect = .{ 0, 0, 100, 100 },
        .color_tl = Color.white,
    });
    try dl.pushRect(allocator, .{
        .rect = .{ 10, 10, 50, 50 },
        .color_tl = Color.rgba(255, 0, 0, 128),
    });
    try dl.pushRect(allocator, .{
        .rect = .{ 20, 20, 40, 40 },
        .color_tl = Color.black,
        .radii = .{ 4, 4, 4, 4 },
    });
    dl.finalize();

    try testing.expectEqual(@as(usize, 1), dl.opaqueQuads().len);
    try testing.expectEqual(@as(usize, 2), dl.alphaQuads().len);
    try testing.expect(dl.finalized);
}

test "DrawList: finalize sorts alpha pass by layer then seq (Painter's Algorithm)" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);

    const semi = Color.rgba(10, 20, 30, 180);
    // Submit out-of-order layers: layer 2 (seq 0), layer 0 (seq 1), layer 2 (seq 2), layer 1 (seq 3).
    try dl.pushRect(allocator, .{ .rect = .{ 1, 0, 10, 10 }, .color_tl = semi, .layer = 2 });
    try dl.pushRect(allocator, .{ .rect = .{ 2, 0, 10, 10 }, .color_tl = semi, .layer = 0 });
    try dl.pushRect(allocator, .{ .rect = .{ 3, 0, 10, 10 }, .color_tl = semi, .layer = 2 });
    try dl.pushRect(allocator, .{ .rect = .{ 4, 0, 10, 10 }, .color_tl = semi, .layer = 1 });
    dl.finalize();

    const quads = dl.alphaQuads();
    try testing.expectEqual(@as(usize, 4), quads.len);
    try testing.expectEqual(@as(f32, 2), quads[0].rect[0]); // layer 0, seq 1
    try testing.expectEqual(@as(f32, 4), quads[1].rect[0]); // layer 1, seq 3
    try testing.expectEqual(@as(f32, 1), quads[2].rect[0]); // layer 2, seq 0
    try testing.expectEqual(@as(f32, 3), quads[3].rect[0]); // layer 2, seq 2
}

test "DrawList: seq dominates pipeline within same layer" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);

    const glyph: text.GlyphEntry = .{
        .uv = .{ 0, 0, 0.25, 0.25 },
        .advance_x = 8,
        .bearing_x = 0,
        .bearing_y = 8,
        .width = 8,
        .height = 8,
        .tex_layer = 0,
        .atlas_x = 0,
        .atlas_y = 0,
    };
    // Emit glyph (pipeline 1, seq 0) before alpha rect (pipeline 0, seq 1) on layer 1.
    try dl.pushGlyph(allocator, .{ .x = 10, .y = 20, .glyph = glyph, .color = Color.white, .layer = 1 });
    try dl.pushRect(allocator, .{ .rect = .{ 10, 10, 20, 20 }, .color_tl = Color.rgba(0, 0, 255, 128), .layer = 1 });
    dl.finalize();

    const entries = dl.alphaEntries();
    try testing.expectEqual(@as(u4, @backingInt(QuadKind.glyph_alpha)), entries[0].key.pipeline);
    try testing.expectEqual(@as(u4, @backingInt(QuadKind.solid_sdf)), entries[1].key.pipeline);
    try testing.expect(entries[0].key.sortValue() < entries[1].key.sortValue());
}

test "DrawList: pushClip intersects nested clips and popClip restores parent" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);

    const c1 = try dl.pushClip(allocator, .{ .x0 = 10, .y0 = 10, .x1 = 100, .y1 = 100 });
    try testing.expectEqual(@as(u16, 1), c1);
    const c2 = try dl.pushClip(allocator, .{ .x0 = 50, .y0 = 0, .x1 = 150, .y1 = 80 });
    try testing.expectEqual(@as(u16, 2), c2);
    try testing.expectEqual(ClipRect{ .x0 = 50, .y0 = 10, .x1 = 100, .y1 = 80 }, dl.currentClip());

    dl.popClip();
    try testing.expectEqual(c1, dl.currentClipId());
    dl.popClip();
    try testing.expectEqual(@as(u16, 0), dl.currentClipId());
    // Extra popClip must never remove root clip 0.
    dl.popClip();
    try testing.expectEqual(@as(u16, 0), dl.currentClipId());
}

test "DrawList: pushGlyph packs UV, bearing offset, and tex_layer" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);

    const g: text.GlyphEntry = .{
        .uv = .{ 0.1, 0.2, 0.3, 0.4 },
        .advance_x = 9,
        .bearing_x = 2,
        .bearing_y = 10,
        .width = 7,
        .height = 12,
        .tex_layer = 3,
        .atlas_x = 0,
        .atlas_y = 0,
    };
    try dl.pushGlyph(allocator, .{ .x = 100, .y = 50, .glyph = g, .color = Color.white, .layer = 4 });
    dl.finalize();

    const q = dl.alphaQuads()[0];
    try testing.expectEqual([4]f32{ 102, 40, 7, 12 }, q.rect);
    try testing.expectEqual(g.uv, q.uv_or_aux);
    try testing.expectEqual(@as(u32, 3) << 16, q.border_shadow);
}

test "DrawList: emitScene bridges SlotTree nodes and visibility/clipping" {
    const allocator = testing.allocator;
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{
        .rect = scene.Rect.init(0, 0, 800, 600),
        .style = .{ .background = Color.rgba(30, 30, 30, 255) },
        .layer = 0,
    });
    _ = try tree.createNode(allocator, .{
        .parent = root,
        .rect = scene.Rect.init(20, 20, 200, 40),
        .style = .{ .background = Color.rgba(80, 140, 255, 200), .radius = 6 },
        .layer = 1,
    });
    _ = try tree.createNode(allocator, .{
        .parent = root,
        .rect = scene.Rect.init(900, 900, 20, 20),
        .style = .{ .background = Color.white },
    });

    var visible: std.ArrayList(scene.VisibleNode) = .empty;
    defer visible.deinit(allocator);
    var dl = DrawList.init();
    defer dl.deinit(allocator);

    const emitted = try dl.emitScene(allocator, &tree, scene.Rect.init(0, 0, 800, 600), &visible);
    dl.finalize();

    try testing.expectEqual(@as(usize, 2), emitted);
    try testing.expectEqual(@as(usize, 1), dl.opaqueQuads().len);
    try testing.expectEqual(@as(usize, 1), dl.alphaQuads().len);
}

test "DrawList: emitTextRun bridges GlyphCache and advances pen" {
    const allocator = testing.allocator;
    var cache = try text.GlyphCache.init(allocator, .{ .width = 128, .height = 128 });
    defer cache.deinit(allocator);

    _ = try cache.insert(allocator, .{ .font_id = 0, .codepoint = 'H', .size_px_q6 = 16 << 6 }, .{
        .advance_x = 10,
        .bearing_x = 1,
        .bearing_y = 12,
        .width = 8,
        .height = 12,
    });
    _ = try cache.insert(allocator, .{ .font_id = 0, .codepoint = ' ', .size_px_q6 = 16 << 6 }, .{
        .advance_x = 5,
        .width = 0,
        .height = 0,
    });
    _ = try cache.insert(allocator, .{ .font_id = 0, .codepoint = 'i', .size_px_q6 = 16 << 6 }, .{
        .advance_x = 4,
        .bearing_x = 1,
        .bearing_y = 12,
        .width = 2,
        .height = 12,
    });

    var dl = DrawList.init();
    defer dl.deinit(allocator);
    const count = try dl.emitTextRun(allocator, &cache, 0, 16 << 6, 10, 40, Color.white, 2, "H i");
    dl.finalize();

    try testing.expectEqual(@as(usize, 2), count);
    try testing.expectEqual(@as(f32, 11), dl.alphaQuads()[0].rect[0]); // 10 + bearing_x(1)
    try testing.expectEqual(@as(f32, 26), dl.alphaQuads()[1].rect[0]); // 10 + 10 + 5 + bearing_x(1)
}

test "DrawList: opaque quads after translucent ones stay in painter order" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);
    try dl.pushRect(allocator, .{ .rect = .{ 3, 0, 10, 10 }, .color_tl = Color.white, .layer = 2 });
    try dl.pushRect(allocator, .{ .rect = .{ 1, 0, 10, 10 }, .color_tl = Color.white, .layer = 0 });
    try dl.pushRect(allocator, .{ .rect = .{ 2, 0, 10, 10 }, .color_tl = Color.rgba(255, 0, 0, 128), .layer = 1 });
    dl.finalize();

    try testing.expectEqual(@as(usize, 1), dl.opaqueQuads().len);
    try testing.expectEqual(@as(f32, 1), dl.opaqueQuads()[0].rect[0]);
    try testing.expectEqual(@as(usize, 2), dl.alphaQuads().len);
    try testing.expectEqual(@as(f32, 2), dl.alphaQuads()[0].rect[0]);
    try testing.expectEqual(@as(f32, 3), dl.alphaQuads()[1].rect[0]);
}

test "DrawList: steady-state frame build, sort, and reset allocate nothing" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const a = guard.allocator();

    var dl = DrawList.init();
    defer dl.deinit(a);
    try dl.ensureCapacity(a, 64, 64, 16);

    const g: text.GlyphEntry = .{
        .uv = .{ 0, 0, 0.1, 0.1 },
        .advance_x = 8,
        .bearing_x = 0,
        .bearing_y = 10,
        .width = 8,
        .height = 10,
        .tex_layer = 0,
        .atlas_x = 0,
        .atlas_y = 0,
    };

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..10) |_| {
        dl.resetRetainingCapacity();
        _ = try dl.pushClip(a, .{ .x0 = 0, .y0 = 0, .x1 = 1280, .y1 = 720 });
        for (0..16) |i| {
            try dl.pushRect(a, .{
                .rect = .{ @floatFromInt(i * 10), 0, 10, 10 },
                .color_tl = Color.white,
            });
            try dl.pushGlyph(a, .{
                .x = @floatFromInt(i * 8),
                .y = 20,
                .glyph = g,
                .color = Color.rgba(255, 255, 255, 220),
                .layer = @intCast(i % 4),
            });
        }
        dl.popClip();
        dl.finalize();
        try testing.expectEqual(@as(usize, 1), dl.opaqueQuads().len);
        try testing.expectEqual(@as(usize, 31), dl.alphaQuads().len);
    }
    try testing.expectEqual(baseline, guard.alloc_count);
}

test "DrawList: pushImage packs UV, tex_layer, radii, tint, and clip_id" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);
    const clip_id = try dl.pushClip(allocator, .{ .x0 = 0, .y0 = 0, .x1 = 200, .y1 = 200 });
    try dl.pushImage(allocator, .{
        .rect = .{ 10, 20, 64, 32 },
        .uv = .{ 0.125, 0.25, 0.5, 0.75 },
        .tex_layer = 5,
        .radii = .{ 1, 2, 3, 4 },
        .tint = Color.rgba(255, 0, 0, 128),
        .layer = 3,
    });
    dl.popClip();
    dl.finalize();

    try testing.expectEqual(@as(usize, 0), dl.opaqueQuads().len);
    const q = dl.alphaQuads()[0];
    try testing.expectEqual([4]f32{ 10, 20, 64, 32 }, q.rect);
    try testing.expectEqual([4]f32{ 0.125, 0.25, 0.5, 0.75 }, q.uv_or_aux);
    try testing.expectEqual(@as(u32, 5), q.border_shadow >> 16);
    try testing.expectEqual(@as(u32, 0), q.border_shadow & 0xffff);
    try testing.expectEqual(subject.packRadii(.{ 1, 2, 3, 4 }), q.radii_packed);
    try testing.expectEqual(Color.rgba(255, 0, 0, 128).toPremultipliedRgbaU32(), q.color_tl);
    try testing.expectEqual(q.color_tl, q.color_br);
    try testing.expectEqual(clip_id, q.clip_id);
    const flags: subject.QuadFlags = @bitCast(q.flags);
    try testing.expectEqual(QuadKind.rgba_image, flags.kind);
    try testing.expect(!flags.is_opaque and !flags.has_border and !flags.has_shadow);
    try testing.expectEqual(@as(u8, 3), dl.alphaEntries()[0].key.layer);
}

test "DrawList: pushImage defaults to opaque white tint over the full atlas layer" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);
    try dl.pushImage(allocator, .{ .rect = .{ 0, 0, 8, 8 } });
    // Fully transparent tint and empty rects are skipped.
    try dl.pushImage(allocator, .{ .rect = .{ 0, 0, 8, 8 }, .tint = Color.rgba(0, 0, 0, 0) });
    try dl.pushImage(allocator, .{ .rect = .{ 0, 0, 0, 8 } });
    dl.finalize();
    try testing.expectEqual(@as(usize, 1), dl.totalQuadCount());
    const q = dl.alphaQuads()[0];
    try testing.expectEqual(@as(u32, 0xffff_ffff), q.color_tl);
    try testing.expectEqual([4]f32{ 0, 0, 1, 1 }, q.uv_or_aux);
    try testing.expectEqual(@as(u16, 0), q.clip_id);
}

test "DrawList: pushImage opaque routing depends on content, tint alpha, and radii" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);
    try dl.pushImage(allocator, .{ .rect = .{ 1, 0, 8, 8 }, .content_opaque = true });
    try dl.pushImage(allocator, .{ .rect = .{ 2, 0, 8, 8 }, .content_opaque = true, .radii = @splat(4) });
    try dl.pushImage(allocator, .{ .rect = .{ 3, 0, 8, 8 }, .content_opaque = true, .tint = Color.rgba(255, 255, 255, 254) });
    try dl.pushImage(allocator, .{ .rect = .{ 4, 0, 8, 8 }, .content_opaque = true, .mask_id = 2 });
    try dl.pushImage(allocator, .{ .rect = .{ 5, 0, 8, 8 } });
    dl.finalize();
    try testing.expectEqual(@as(usize, 1), dl.opaqueQuads().len);
    try testing.expectEqual(@as(f32, 1), dl.opaqueQuads()[0].rect[0]);
    try testing.expectEqual(@as(usize, 4), dl.alphaQuads().len);
    for (dl.alphaQuads(), 0..) |q, i| {
        try testing.expectEqual(@as(f32, @floatFromInt(i + 2)), q.rect[0]);
    }
}

test "DrawList: images interleave with rects and glyphs in painter order" {
    const allocator = testing.allocator;
    var dl = DrawList.init();
    defer dl.deinit(allocator);
    const semi = Color.rgba(0, 0, 255, 128);
    try dl.pushImage(allocator, .{ .rect = .{ 1, 0, 8, 8 }, .layer = 1, .radii = @splat(2) });
    try dl.pushRect(allocator, .{ .rect = .{ 2, 0, 8, 8 }, .color_tl = semi, .layer = 0 });
    try dl.pushRect(allocator, .{ .rect = .{ 3, 0, 8, 8 }, .color_tl = semi, .layer = 1 });
    try dl.pushImage(allocator, .{ .rect = .{ 4, 0, 8, 8 }, .layer = 0 });
    dl.finalize();
    const quads = dl.alphaQuads();
    try testing.expectEqual(@as(usize, 4), quads.len);
    try testing.expectEqual(@as(f32, 2), quads[0].rect[0]);
    try testing.expectEqual(@as(f32, 4), quads[1].rect[0]);
    try testing.expectEqual(@as(f32, 1), quads[2].rect[0]);
    try testing.expectEqual(@as(f32, 3), quads[3].rect[0]);
    try testing.expectEqual(@as(u4, @backingInt(QuadKind.rgba_image)), dl.alphaEntries()[1].key.pipeline);
}

test "DrawList: steady-state image frames allocate nothing" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const a = guard.allocator();
    var dl = DrawList.init();
    defer dl.deinit(a);
    try dl.ensureCapacity(a, 32, 32, 4);

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..10) |_| {
        dl.resetRetainingCapacity();
        _ = try dl.pushClip(a, .{ .x0 = 0, .y0 = 0, .x1 = 640, .y1 = 480 });
        for (0..16) |i| {
            try dl.pushImage(a, .{
                .rect = .{ @floatFromInt(i * 16), 0, 16, 16 },
                .uv = .{ 0, 0, 0.5, 0.5 },
                .tex_layer = @intCast(i % 3),
                .radii = if (i % 2 == 0) @splat(4) else @splat(0),
                .content_opaque = true,
                .layer = @intCast(i % 2),
            });
        }
        dl.popClip();
        dl.finalize();
        try testing.expectEqual(@as(usize, 16), dl.totalQuadCount());
    }
    try testing.expectEqual(baseline, guard.alloc_count);
}
