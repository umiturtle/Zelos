//! `zig build bench`: end-to-end 120Hz pipeline benchmark.
//!
//! Drives `SlotTree -> GlyphCache -> DrawList -> HeadlessBackend` for a
//! deterministic UI workload (panels with rounded corners, borders, shadows,
//! gradients, clipped toolbar, and text rows). After warm-up the heap is
//! locked with `agora_core.ZeroAllocGuard` (`deny_alloc = true`) and 1,000
//! frames run; any steady-state allocation fails the benchmark.
const std = @import("std");
const agora_core = @import("agora_core");
const scene = @import("zelos_scene");
const text = @import("zelos_text");
const draw = @import("zelos_draw");
const backend = @import("zelos_backend");

const frame_count: usize = 1000;
const warmup_frames: usize = 8;
const target_hz: u64 = 120;
const grid_cols: usize = 12;
const grid_rows: usize = 8;
const text_rows: usize = 24;
const font_size_q6: u16 = 14 << 6;
const viewport = scene.Rect.init(0, 0, 1920, 1080);
const label = "Zelos 120Hz SDF bench 0123456789";

const Workload = struct {
    tree: scene.SlotTree = .empty,
    glyphs: text.GlyphCache,
    visible: std.ArrayList(scene.VisibleNode) = .empty,
    draw_list: draw.DrawList = .empty,
    headless: backend.HeadlessBackend = .empty,
    animated: scene.NodeId = scene.NodeId.invalid,

    fn init(a: std.mem.Allocator) !Workload {
        var w: Workload = .{ .glyphs = try text.GlyphCache.init(a, .{ .width = 512, .height = 512, .padding = 1 }) };
        errdefer w.deinit(a);
        try w.buildScene(a);
        try w.buildGlyphs(a);
        const nodes = grid_cols * grid_rows + 8;
        try w.visible.ensureTotalCapacity(a, nodes);
        try w.draw_list.ensureCapacity(a, nodes, nodes + text_rows * label.len, 16);
        return w;
    }

    fn deinit(w: *Workload, a: std.mem.Allocator) void {
        w.draw_list.deinit(a);
        w.visible.deinit(a);
        w.glyphs.deinit(a);
        w.tree.deinit(a);
    }

    fn buildScene(w: *Workload, a: std.mem.Allocator) !void {
        try w.tree.ensureTotalCapacity(a, grid_cols * grid_rows + 8);
        const root = try w.tree.createNode(a, .{
            .rect = viewport,
            .style = .{ .background = agora_core.Color.rgba(18, 18, 22, 255) },
        });
        const toolbar = try w.tree.createNode(a, .{
            .parent = root,
            .rect = scene.Rect.init(0, 0, 1920, 56),
            .clip = scene.Rect.init(0, 0, 1920, 56),
            .style = .{ .background = agora_core.Color.rgba(36, 38, 46, 255) },
        });
        w.animated = try w.tree.createNode(a, .{
            .parent = toolbar,
            .rect = scene.Rect.init(16, 8, 200, 40),
            .style = .{ .background = agora_core.Color.rgba(64, 132, 255, 230), .radius = 8, .shadow_blur = 6 },
            .layer = 2,
        });
        for (0..grid_rows) |row| {
            for (0..grid_cols) |col| {
                const i: u32 = @intCast(row * grid_cols + col);
                const x: f32 = @floatFromInt(24 + col * 156);
                const y: f32 = @floatFromInt(80 + row * 120);
                _ = try w.tree.createNode(a, .{
                    .parent = root,
                    .rect = scene.Rect.init(x, y, 140, 104),
                    .style = .{
                        .background = agora_core.Color.rgba(@truncate(40 + i * 3), 48, @truncate(60 + i), 240),
                        .radius = @truncate(4 + i % 12),
                        .border_width = @truncate(i % 3),
                        .shadow_blur = if (i % 4 == 0) 8 else 0,
                    },
                    .layer = 1,
                });
            }
        }
    }

    fn buildGlyphs(w: *Workload, a: std.mem.Allocator) !void {
        try w.glyphs.ensureCapacity(a, 128, 16);
        for (label) |ch| {
            const key: text.GlyphKey = .{ .font_id = 0, .codepoint = ch, .size_px_q6 = font_size_q6 };
            if (w.glyphs.get(key) != null) continue;
            const blank = ch == ' ';
            _ = try w.glyphs.insert(a, key, .{
                .advance_x = if (blank) 5.0 else 8.0,
                .bearing_x = if (blank) 0 else 1,
                .bearing_y = if (blank) 0 else 11,
                .width = if (blank) 0 else 7,
                .height = if (blank) 0 else 11,
            });
        }
        _ = w.glyphs.takeDirtyRect();
    }

    /// One full 120Hz frame. Returns the backend's frame stats.
    fn frame(w: *Workload, a: std.mem.Allocator, index: usize) !backend.FrameStats {
        const phase: f32 = @floatFromInt(index % 240);
        w.tree.setRect(w.animated, scene.Rect.init(16 + phase, 8, 200, 40));
        w.draw_list.resetWithClip(draw.clipFromSceneRect(viewport));
        _ = try w.draw_list.emitScene(a, &w.tree, viewport, &w.visible);
        for (0..text_rows) |row| {
            const y: f32 = @floatFromInt(120 + row * 38);
            _ = try w.draw_list.emitTextRun(a, &w.glyphs, 0, font_size_q6, 40, y, agora_core.Color.white, 3, label);
        }
        w.draw_list.finalize();
        return w.headless.submitFrame(&w.draw_list);
    }
};

fn foldChecksum(acc: u64, stats: backend.FrameStats) u64 {
    const mixed = acc ^ stats.frame_checksum ^ (@as(u64, stats.opaque_count) << 32 | stats.alpha_count);
    return std.math.rotl(u64, mixed *% 0x9e37_79b9_7f4a_7c15, 17);
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var guard: agora_core.ZeroAllocGuard = .init(init.gpa);
    const a = guard.allocator();

    var w = try Workload.init(a);
    defer w.deinit(a);
    for (0..warmup_frames) |i| _ = try w.frame(a, i);

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    var checksum: u64 = 0xcbf2_9ce4_8422_2325;
    var total_quads: u64 = 0;
    const start = std.Io.Timestamp.now(io, .awake);
    for (0..frame_count) |i| {
        const stats = try w.frame(a, warmup_frames + i);
        checksum = foldChecksum(checksum, stats);
        total_quads += stats.opaque_count + stats.alpha_count;
    }
    const elapsed_ns: u64 = @intCast(@max(start.untilNow(io, .awake).toNanoseconds(), 1));
    const steady_allocs = guard.alloc_count - baseline;
    guard.deny_alloc = false;

    const quads_per_frame = total_quads / frame_count;
    const fps = @as(f64, @floatFromInt(frame_count)) * 1e9 / @as(f64, @floatFromInt(elapsed_ns));
    const frame_us = @as(f64, @floatFromInt(elapsed_ns)) / 1e3 / @as(f64, @floatFromInt(frame_count));

    var buf: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buf);
    const out = &stdout.interface;
    try out.print("zelos bench: SlotTree -> GlyphCache -> DrawList -> HeadlessBackend\n", .{});
    try out.print("  frames            : {d} (+{d} warm-up)\n", .{ frame_count, warmup_frames });
    try out.print("  workload checksum : 0x{x:0>16}\n", .{checksum});
    try out.print("  quads / frame     : {d}\n", .{quads_per_frame});
    try out.print("  simulated 120Hz   : {d} quads/s\n", .{quads_per_frame * target_hz});
    try out.print("  measured          : {d:.1} frames/s ({d:.2} us/frame)\n", .{ fps, frame_us });
    try out.print("  steady_allocs     : {d}\n", .{steady_allocs});
    try out.flush();

    if (steady_allocs != 0) return error.SteadyStateAllocation;
    if (w.headless.framesSubmitted() != frame_count + warmup_frames) return error.FrameCountMismatch;
}
