//! Deterministic headless GPU backend for CI testing, replay verification,
//! and zero-allocation 120Hz steady-state frame validation.
//!
//! Consumes finalized `zelos_draw.DrawList` frames, validates clip references,
//! computes a deterministic FNV-1a 64-bit checksum across clips and quads, and
//! records per-frame telemetry in a fixed-capacity ring with zero heap traffic.
const std = @import("std");
const agora = @import("agora_core");
const draw = @import("zelos_draw");

pub const BackendError = error{
    DrawListNotFinalized,
    InvalidClipId,
};

/// Per-frame telemetry produced by `HeadlessBackend.submitFrame`.
pub const FrameStats = struct {
    frame_index: u64 = 0,
    opaque_count: u32 = 0,
    alpha_count: u32 = 0,
    clip_count: u32 = 0,
    frame_checksum: u64 = 0,
};

/// Deterministic software/headless frame sink with bounded O(1) history.
pub const HeadlessBackend = struct {
    pub const history_capacity: usize = 64;

    next_frame_index: u64 = 0,
    total_opaque_quads: u64 = 0,
    total_alpha_quads: u64 = 0,
    last_stats: ?FrameStats = null,
    history: [history_capacity]FrameStats = @splat(.{}),
    history_len: usize = 0,
    history_write_idx: usize = 0,

    pub const empty: HeadlessBackend = .{};

    pub fn init() HeadlessBackend {
        return .empty;
    }

    pub fn reset(self: *HeadlessBackend) void {
        self.* = .empty;
    }

    /// Validates and records a finalized `DrawList` frame. Never allocates.
    pub fn submitFrame(self: *HeadlessBackend, dl: *const draw.DrawList) BackendError!FrameStats {
        if (!dl.finalized) return error.DrawListNotFinalized;
        const clips = dl.clipRects();
        const opaques = dl.opaqueQuads();
        const alphas = dl.alphaQuads();

        for (opaques) |q| {
            if (q.clip_id >= clips.len) return error.InvalidClipId;
        }
        for (alphas) |q| {
            if (q.clip_id >= clips.len) return error.InvalidClipId;
        }

        const checksum = computeFrameChecksum(clips, opaques, alphas);
        const stats: FrameStats = .{
            .frame_index = self.next_frame_index,
            .opaque_count = @intCast(opaques.len),
            .alpha_count = @intCast(alphas.len),
            .clip_count = @intCast(clips.len),
            .frame_checksum = checksum,
        };

        self.next_frame_index += 1;
        self.total_opaque_quads += opaques.len;
        self.total_alpha_quads += alphas.len;
        self.last_stats = stats;

        self.history[self.history_write_idx] = stats;
        self.history_write_idx = (self.history_write_idx + 1) % history_capacity;
        if (self.history_len < history_capacity) self.history_len += 1;

        return stats;
    }

    pub inline fn lastFrame(self: *const HeadlessBackend) ?FrameStats {
        return self.last_stats;
    }

    pub inline fn framesSubmitted(self: *const HeadlessBackend) u64 {
        return self.next_frame_index;
    }

    /// Returns the `age_from_oldest` entry (0 = oldest retained, `history_len - 1` = newest).
    pub fn historyAt(self: *const HeadlessBackend, age_from_oldest: usize) ?FrameStats {
        if (age_from_oldest >= self.history_len) return null;
        const start = if (self.history_len < history_capacity) 0 else self.history_write_idx;
        const idx = (start + age_from_oldest) % history_capacity;
        return self.history[idx];
    }
};

const fnv1a_offset_basis: u64 = 0xcbf2_9ce4_8422_2325;
const fnv1a_prime: u64 = 0x0000_0100_0000_01b3;

fn fnvUpdate(hash: u64, bytes: []const u8) u64 {
    var h = hash;
    for (bytes) |b| {
        h ^= b;
        h *%= fnv1a_prime;
    }
    return h;
}

fn fnvUpdateU64(hash: u64, value: u64) u64 {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, value, .little);
    return fnvUpdate(hash, &buf);
}

fn computeFrameChecksum(
    clips: []const agora.ClipRect,
    opaques: []const agora.QuadInstance,
    alphas: []const agora.QuadInstance,
) u64 {
    var h = fnv1a_offset_basis;
    h = fnvUpdateU64(h, clips.len);
    for (clips) |c| h = fnvUpdate(h, std.mem.asBytes(&c));
    h = fnvUpdateU64(h, opaques.len);
    for (opaques) |q| h = fnvUpdate(h, std.mem.asBytes(&q));
    h = fnvUpdateU64(h, alphas.len);
    for (alphas) |q| h = fnvUpdate(h, std.mem.asBytes(&q));
    return h;
}

const testing = std.testing;

test "HeadlessBackend: records frame counts and increments frame_index" {
    const allocator = testing.allocator;
    var dl = draw.DrawList.init();
    defer dl.deinit(allocator);

    try dl.pushRect(allocator, .{ .rect = .{ 0, 0, 100, 100 }, .color_tl = agora.Color.white });
    try dl.pushRect(allocator, .{ .rect = .{ 10, 10, 50, 50 }, .color_tl = agora.Color.rgba(255, 0, 0, 128) });
    dl.finalize();

    var backend = HeadlessBackend.init();
    const s0 = try backend.submitFrame(&dl);
    const s1 = try backend.submitFrame(&dl);

    try testing.expectEqual(@as(u64, 0), s0.frame_index);
    try testing.expectEqual(@as(u64, 1), s1.frame_index);
    try testing.expectEqual(@as(u32, 1), s0.opaque_count);
    try testing.expectEqual(@as(u32, 1), s0.alpha_count);
    try testing.expectEqual(@as(u32, 1), s0.clip_count);
    try testing.expectEqual(s0.frame_checksum, s1.frame_checksum);
    try testing.expectEqual(@as(u64, 2), backend.framesSubmitted());
}

test "HeadlessBackend: checksum distinguishes geometry, color, and alpha order" {
    const allocator = testing.allocator;
    var dl_a = draw.DrawList.init();
    defer dl_a.deinit(allocator);
    var dl_b = draw.DrawList.init();
    defer dl_b.deinit(allocator);

    try dl_a.pushRect(allocator, .{ .rect = .{ 0, 0, 50, 50 }, .color_tl = agora.Color.rgba(255, 0, 0, 128), .layer = 0 });
    try dl_a.pushRect(allocator, .{ .rect = .{ 10, 10, 50, 50 }, .color_tl = agora.Color.rgba(0, 255, 0, 128), .layer = 1 });
    dl_a.finalize();

    try dl_b.pushRect(allocator, .{ .rect = .{ 0, 0, 50, 50 }, .color_tl = agora.Color.rgba(255, 0, 0, 128), .layer = 1 });
    try dl_b.pushRect(allocator, .{ .rect = .{ 10, 10, 50, 50 }, .color_tl = agora.Color.rgba(0, 255, 0, 128), .layer = 0 });
    dl_b.finalize();

    var backend = HeadlessBackend.init();
    const sa = try backend.submitFrame(&dl_a);
    const sb = try backend.submitFrame(&dl_b);
    try testing.expect(sa.frame_checksum != sb.frame_checksum);
}

test "HeadlessBackend: rejects unfinalized empty and single-quad DrawLists" {
    const allocator = testing.allocator;
    var dl = draw.DrawList.init();
    defer dl.deinit(allocator);

    var backend = HeadlessBackend.init();
    try testing.expectError(error.DrawListNotFinalized, backend.submitFrame(&dl));
    try dl.pushRect(allocator, .{ .rect = .{ 0, 0, 10, 10 }, .color_tl = agora.Color.white });
    try testing.expectError(error.DrawListNotFinalized, backend.submitFrame(&dl));
    try testing.expectEqual(@as(u64, 0), backend.framesSubmitted());

    dl.finalize();
    _ = try backend.submitFrame(&dl);
    try testing.expectEqual(@as(u64, 1), backend.framesSubmitted());
}

test "HeadlessBackend: rejects out-of-range clip_id" {
    const allocator = testing.allocator;
    var dl = draw.DrawList.init();
    defer dl.deinit(allocator);

    const bad_quad: agora.QuadInstance = .{
        .rect = .{ 0, 0, 10, 10 },
        .uv_or_aux = @splat(0),
        .color_tl = agora.Color.white.toPremultipliedRgbaU32(),
        .color_br = agora.Color.white.toPremultipliedRgbaU32(),
        .radii_packed = 0,
        .border_shadow = 0,
        .clip_id = 99,
        .mask_id = 0,
        .flags = (agora.QuadFlags{ .kind = .solid_sdf, .is_opaque = true }).raw(),
    };
    try dl.pushQuad(allocator, bad_quad, 0);
    dl.finalize();

    var backend = HeadlessBackend.init();
    try testing.expectError(error.InvalidClipId, backend.submitFrame(&dl));
}

test "HeadlessBackend: history ring retains latest 64 frames and resets cleanly" {
    const allocator = testing.allocator;
    var dl = draw.DrawList.init();
    defer dl.deinit(allocator);
    try dl.pushRect(allocator, .{ .rect = .{ 0, 0, 16, 16 }, .color_tl = agora.Color.white });
    dl.finalize();

    var backend = HeadlessBackend.init();
    for (0..80) |_| {
        _ = try backend.submitFrame(&dl);
    }
    try testing.expectEqual(@as(usize, HeadlessBackend.history_capacity), backend.history_len);
    try testing.expectEqual(@as(u64, 16), backend.historyAt(0).?.frame_index);
    try testing.expectEqual(@as(u64, 79), backend.historyAt(63).?.frame_index);
    try testing.expect(backend.historyAt(64) == null);

    backend.reset();
    try testing.expectEqual(@as(u64, 0), backend.framesSubmitted());
    try testing.expect(backend.lastFrame() == null);
    try testing.expectEqual(@as(usize, 0), backend.history_len);
}

test "HeadlessBackend: steady-state submitFrame allocates nothing under ZeroAllocGuard" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const a = guard.allocator();

    var dl = draw.DrawList.init();
    defer dl.deinit(a);
    try dl.ensureCapacity(a, 32, 32, 8);

    var backend = HeadlessBackend.init();

    // Warm up one frame.
    dl.resetRetainingCapacity();
    try dl.pushRect(a, .{ .rect = .{ 0, 0, 640, 480 }, .color_tl = agora.Color.black });
    try dl.pushRect(a, .{ .rect = .{ 8, 8, 120, 32 }, .color_tl = agora.Color.rgba(64, 128, 255, 200) });
    dl.finalize();
    const warmup = try backend.submitFrame(&dl);

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..10) |i| {
        dl.resetRetainingCapacity();
        try dl.pushRect(a, .{ .rect = .{ 0, 0, 640, 480 }, .color_tl = agora.Color.black });
        try dl.pushRect(a, .{ .rect = .{ 8, 8, 120, 32 }, .color_tl = agora.Color.rgba(64, 128, 255, 200) });
        dl.finalize();
        const stats = try backend.submitFrame(&dl);
        try testing.expectEqual(@as(u64, i + 1), stats.frame_index);
        try testing.expectEqual(warmup.frame_checksum, stats.frame_checksum);
    }
    try testing.expectEqual(baseline, guard.alloc_count);
}
