//! Zelos: PureZig 0.17.1 + SDL3 GPU high-performance 120Hz UI engine facade.
const std = @import("std");

pub const agora_core = @import("agora_core");
pub const scene = @import("zelos_scene");
pub const layout = @import("zelos_layout");
pub const text = @import("zelos_text");
pub const draw = @import("zelos_draw");
pub const shaders = @import("zelos_shaders");
pub const input = @import("zelos_input");
pub const backend = @import("zelos_backend");

pub const Font = text.Font;
pub const FontError = text.FontError;
pub const BBox = text.BBox;
pub const HMetrics = text.HMetrics;
pub const VMetrics = text.VMetrics;
pub const Outline = text.Outline;
pub const Point = text.Point;
pub const RasterError = text.RasterError;
pub const RasterScratch = text.RasterScratch;
pub const RasterizedGlyph = text.RasterizedGlyph;
pub const TextMeasurement = text.TextMeasurement;
pub const PositionedGlyph = text.PositionedGlyph;
pub const rasterize = text.rasterize;
pub const rasterizeIntoCache = text.rasterizeIntoCache;
pub const measureText = text.measureText;
pub const shapeTextRun = text.shapeTextRun;

pub const version = std.SemanticVersion{
    .major = 0,
    .minor = 2,
    .patch = 0,
};

const testing = std.testing;

test "zelos facade exposes version and shader ABI contract" {
    try testing.expectEqual(@as(usize, 0), version.major);
    try testing.expectEqual(@as(usize, 2), version.minor);
    try testing.expectEqual(@as(usize, 0), version.patch);
    try testing.expectEqual(@sizeOf(agora_core.QuadInstance), shaders.quad_instance_binding.stride_bytes);
    try testing.expectEqual(@sizeOf(agora_core.ClipRect), shaders.clip_rect_binding.stride_bytes);
    try testing.expectEqual(@as(u32, 2), shaders.vs_storage_buffers);
    try testing.expectEqual(@as(u32, 2), shaders.fs_samplers);
}

test "facade layout feeds scene rectangles to draw" {
    const a = testing.allocator;
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(a);
    const root = try tree.createNode(a, .{});
    const child = try tree.createNode(a, .{
        .parent = root,
        .style = .{ .background = agora_core.Color.white },
    });
    var engine: layout.Layout = .init(a, &tree);
    defer engine.deinit();
    try engine.setStyle(root, .{ .justify_content = .end });
    try engine.setStyle(child, .{ .width = .{ .px = 25 } });
    const viewport = scene.Rect.init(0, 0, 100, 20);
    try testing.expectEqual(2, try engine.computeLayout(viewport));

    var visible: std.ArrayList(scene.VisibleNode) = .empty;
    defer visible.deinit(a);
    var list = draw.DrawList.init();
    defer list.deinit(a);
    list.resetWithClip(draw.clipFromSceneRect(viewport));
    _ = try list.emitScene(a, &tree, viewport, &visible);
    list.finalize();
    try testing.expectEqual(1, list.opaqueQuads().len);
    try testing.expectEqual([4]f32{ 75, 0, 25, 20 }, list.opaqueQuads()[0].rect);
}

test "Phase 1 E2E: scene -> text -> draw -> headless runs 10 steady-state frames with 0 allocs and 0 leaks" {
    var guard: agora_core.ZeroAllocGuard = .init(testing.allocator);
    const a = guard.allocator();

    // 1. Retained scene tree (`zelos_scene`).
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(a);
    try tree.ensureTotalCapacity(a, 16);

    const viewport = scene.Rect.init(0, 0, 1280, 720);
    const root_node = try tree.createNode(a, .{
        .rect = viewport,
        .style = .{ .background = agora_core.Color.rgba(24, 24, 28, 255) },
        .layer = 0,
    });
    const toolbar = try tree.createNode(a, .{
        .parent = root_node,
        .rect = scene.Rect.init(0, 0, 1280, 48),
        .clip = scene.Rect.init(0, 0, 1280, 48),
        .style = .{ .background = agora_core.Color.rgba(38, 40, 48, 255) },
        .layer = 0,
    });
    _ = try tree.createNode(a, .{
        .parent = toolbar,
        .rect = scene.Rect.init(16, 8, 180, 32),
        .style = .{ .background = agora_core.Color.rgba(64, 132, 255, 220), .radius = 6 },
        .layer = 1,
    });
    _ = try tree.createNode(a, .{
        .parent = root_node,
        .rect = scene.Rect.init(24, 72, 420, 260),
        .style = .{ .background = agora_core.Color.rgba(46, 48, 56, 235), .radius = 8, .border_width = 1 },
        .layer = 1,
    });

    // 2. Shelf-packed R8 glyph cache (`zelos_text`).
    var glyph_cache = try text.GlyphCache.init(a, .{ .width = 256, .height = 256, .padding = 1 });
    defer glyph_cache.deinit(a);
    try glyph_cache.ensureCapacity(a, 64, 16);

    const label = "Zelos 120Hz";
    const size_q6: u16 = 16 << 6;
    for (label) |ch| {
        const is_space = ch == ' ';
        _ = try glyph_cache.insert(a, .{
            .font_id = 0,
            .codepoint = ch,
            .size_px_q6 = size_q6,
        }, .{
            .advance_x = if (is_space) 6.0 else 9.0,
            .bearing_x = if (is_space) 0 else 1,
            .bearing_y = if (is_space) 0 else 12,
            .width = if (is_space) 0 else 8,
            .height = if (is_space) 0 else 12,
        });
    }
    try testing.expect(glyph_cache.takeDirtyRect() != null);

    // 3. Per-frame DrawList (`zelos_draw`) + scratch visible list + HeadlessBackend (`zelos_backend`).
    var visible_scratch: std.ArrayList(scene.VisibleNode) = .empty;
    defer visible_scratch.deinit(a);
    try visible_scratch.ensureTotalCapacity(a, 16);

    var draw_list = draw.DrawList.init();
    defer draw_list.deinit(a);
    try draw_list.ensureCapacity(a, 32, 64, 16);

    var headless = backend.HeadlessBackend.init();

    // Warm up 1 complete frame before locking the ZeroAllocGuard.
    draw_list.resetWithClip(draw.clipFromSceneRect(viewport));
    const warmed_nodes = try draw_list.emitScene(a, &tree, viewport, &visible_scratch);
    const warmed_glyphs = try draw_list.emitTextRun(
        a,
        &glyph_cache,
        0,
        size_q6,
        28,
        30,
        agora_core.Color.white,
        2,
        label,
    );
    draw_list.finalize();
    const warmup_stats = try headless.submitFrame(&draw_list);

    try testing.expectEqual(@as(usize, 4), warmed_nodes);
    try testing.expectEqual(@as(usize, 10), warmed_glyphs); // "Zelos 120Hz" has 10 visible glyphs + 1 space
    try testing.expectEqual(@as(u32, 2), warmup_stats.opaque_count);
    try testing.expectEqual(@as(u32, 12), warmup_stats.alpha_count); // 2 rounded/translucent rects + 10 glyphs

    // Lock heap allocations and verify 10 steady-state frames allocate nothing.
    guard.deny_alloc = true;
    const baseline_allocs = guard.alloc_count;
    for (0..10) |frame_i| {
        draw_list.resetWithClip(draw.clipFromSceneRect(viewport));
        _ = try draw_list.emitScene(a, &tree, viewport, &visible_scratch);
        _ = try draw_list.emitTextRun(
            a,
            &glyph_cache,
            0,
            size_q6,
            28,
            30,
            agora_core.Color.white,
            2,
            label,
        );
        draw_list.finalize();
        const stats = try headless.submitFrame(&draw_list);
        try testing.expectEqual(@as(u64, frame_i + 1), stats.frame_index);
        try testing.expectEqual(warmup_stats.frame_checksum, stats.frame_checksum);
        try testing.expectEqual(warmup_stats.opaque_count, stats.opaque_count);
        try testing.expectEqual(warmup_stats.alpha_count, stats.alpha_count);
    }
    try testing.expectEqual(baseline_allocs, guard.alloc_count);
    try testing.expectEqual(@as(u64, 11), headless.framesSubmitted());
}

test "W3-02 facade: GlyphCache.takeDirtyRect syncs into GpuBackend with zero steady-state allocs" {
    var guard: agora_core.ZeroAllocGuard = .init(testing.allocator);
    const a = guard.allocator();

    var glyph_cache = try text.GlyphCache.init(a, .{ .width = 64, .height = 64, .padding = 1 });
    defer glyph_cache.deinit(a);
    var bitmap: [8 * 8]u8 = @splat(0xcc);
    _ = try glyph_cache.insertBitmap(a, .{
        .font_id = 0,
        .codepoint = 'A',
        .size_px_q6 = 16 << 6,
    }, .{
        .advance_x = 9.0,
        .width = 8,
        .height = 8,
    }, &bitmap);

    var mock: backend.MockGpu = undefined;
    var gpu_backend = try backend.GpuBackend.init(mock.install(), mock.device());
    defer gpu_backend.deinit();

    // A transient upload error must preserve cache.dirty so the next frame retries cleanly.
    mock.fail_map = true;
    try testing.expectError(error.MapFailed, gpu_backend.syncGlyphAtlas(mock.commandBuffer(), &glyph_cache));
    try testing.expect(glyph_cache.dirty != null);
    mock.fail_map = false;

    const first_sync = try gpu_backend.syncGlyphAtlas(mock.commandBuffer(), &glyph_cache);
    try testing.expect(first_sync.uploaded);
    try testing.expect(first_sync.bytes_uploaded >= 64);
    try testing.expect(gpu_backend.glyphAtlasBinding() != null);

    // Clean cache performs a zero-alloc no-op.
    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    const clean_sync = try gpu_backend.syncGlyphAtlas(mock.commandBuffer(), &glyph_cache);
    try testing.expect(!clean_sync.uploaded);
    try testing.expectEqual(@as(u32, 0), clean_sync.bytes_uploaded);
    try testing.expectEqual(baseline, guard.alloc_count);
}
