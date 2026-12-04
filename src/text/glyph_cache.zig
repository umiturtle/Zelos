//! Shelf-based R8 glyph atlas packer and lookup cache.
//!
//! Steady-state glyph lookups (`get`) perform an O(1) hash lookup with zero
//! heap allocations, returning normalized atlas UVs `[u0, v0, u1, v1]` and
//! glyph layout metrics. Newly inserted glyphs expand `dirty_rect` so the GPU
//! backend can upload only the mutated sub-region of the R8 atlas.
const std = @import("std");
const agora = @import("agora_core");

pub const TextError = error{
    InvalidAtlasSize,
    AtlasFull,
    BitmapSizeMismatch,
};

/// Dimensions of a single R8 glyph atlas page in texels.
pub const AtlasSize = struct {
    width: u16 = 512,
    height: u16 = 512,
    padding: u16 = 1,

    pub const default: AtlasSize = .{};

    pub fn validate(self: AtlasSize) TextError!void {
        if (self.width == 0 or self.height == 0) return error.InvalidAtlasSize;
        if (self.padding >= self.width or self.padding >= self.height) return error.InvalidAtlasSize;
    }

    pub inline fn byteCount(self: AtlasSize) usize {
        return @as(usize, self.width) * @as(usize, self.height);
    }
};

/// Stable cache key identifying one rasterized glyph variant.
/// `size_px_q6` stores pixel size in 26.6 fixed-point (e.g. 16px = `16 << 6`).
pub const GlyphKey = struct {
    font_id: u16,
    codepoint: u21,
    size_px_q6: u16,
};

/// Layout metrics supplied by the font rasterizer when caching a glyph.
pub const GlyphMetrics = struct {
    advance_x: f32,
    bearing_x: i16 = 0,
    bearing_y: i16 = 0,
    width: u16 = 0,
    height: u16 = 0,
    tex_layer: u16 = 0,
};

/// Cached glyph entry returned by `GlyphCache.get` / `GlyphCache.insert`.
pub const GlyphEntry = struct {
    /// Normalized atlas UV `[u0, v0, u1, v1]` in `[0, 1]`.
    uv: [4]f32,
    advance_x: f32,
    bearing_x: i16,
    bearing_y: i16,
    width: u16,
    height: u16,
    tex_layer: u16,
    atlas_x: u16,
    atlas_y: u16,
};

/// Dirty sub-region in atlas texels awaiting upload to the GPU R8 texture.
pub const DirtyRect = struct {
    x: u16,
    y: u16,
    w: u16,
    h: u16,

    pub fn unite(a: DirtyRect, b: DirtyRect) DirtyRect {
        const x0 = @min(a.x, b.x);
        const y0 = @min(a.y, b.y);
        const a_x1 = @as(u32, a.x) + @as(u32, a.w);
        const a_y1 = @as(u32, a.y) + @as(u32, a.h);
        const b_x1 = @as(u32, b.x) + @as(u32, b.w);
        const b_y1 = @as(u32, b.y) + @as(u32, b.h);
        const x1 = @max(a_x1, b_x1);
        const y1 = @max(a_y1, b_y1);
        return .{
            .x = x0,
            .y = y0,
            .w = @intCast(x1 - @as(u32, x0)),
            .h = @intCast(y1 - @as(u32, y0)),
        };
    }
};

const Shelf = struct {
    y: u16,
    height: u16,
    cursor_x: u16,
};

/// Shelf-packed R8 glyph atlas and O(1) lookup table. Pass the allocator
/// used by `init` to all explicit growth and teardown operations.
pub const GlyphCache = struct {
    allocator: std.mem.Allocator,
    size: AtlasSize,
    pixels: []u8,
    shelves: std.ArrayList(Shelf) = .empty,
    next_shelf_y: u16 = 0,
    entries: std.AutoHashMapUnmanaged(GlyphKey, GlyphEntry) = .empty,
    dirty: ?DirtyRect = null,
    generation: u32 = 1,

    pub fn init(allocator: std.mem.Allocator, size: AtlasSize) !GlyphCache {
        try size.validate();
        const pixels = try allocator.alloc(u8, size.byteCount());
        @memset(pixels, 0);
        return .{
            .allocator = allocator,
            .size = size,
            .pixels = pixels,
        };
    }

    pub fn deinit(self: *GlyphCache, allocator: std.mem.Allocator) void {
        self.entries.deinit(allocator);
        self.shelves.deinit(allocator);
        allocator.free(self.pixels);
        self.pixels = &.{};
        self.dirty = null;
    }

    /// Pre-sizes internal maps and shelf storage so warm insertions avoid growth.
    pub fn ensureCapacity(
        self: *GlyphCache,
        allocator: std.mem.Allocator,
        glyph_cap: u32,
        shelf_cap: usize,
    ) !void {
        try self.entries.ensureTotalCapacity(allocator, glyph_cap);
        try self.shelves.ensureTotalCapacity(allocator, shelf_cap);
    }

    /// O(1) steady-state lookup. Never allocates.
    pub inline fn get(self: *const GlyphCache, key: GlyphKey) ?GlyphEntry {
        return self.entries.get(key);
    }

    pub inline fn count(self: *const GlyphCache) u32 {
        return self.entries.count();
    }

    pub inline fn hasDirty(self: *const GlyphCache) bool {
        return self.dirty != null;
    }

    pub inline fn dirtyRect(self: *const GlyphCache) ?DirtyRect {
        return self.dirty;
    }

    /// Returns the accumulated dirty region and clears the pending upload flag.
    pub fn takeDirtyRect(self: *GlyphCache) ?DirtyRect {
        const d = self.dirty;
        self.dirty = null;
        return d;
    }

    /// Returns a read-only view of the backing R8 atlas bytes (`width * height`).
    pub inline fn pixelBytes(self: *const GlyphCache) []const u8 {
        return self.pixels;
    }

    /// Resets shelves and cached entries while retaining heap capacity.
    /// Bumps `generation` and queues a full upload so cleared padding and
    /// unused texels cannot retain the previous atlas contents on the GPU.
    pub fn clear(self: *GlyphCache) void {
        self.entries.clearRetainingCapacity();
        self.shelves.clearRetainingCapacity();
        self.next_shelf_y = 0;
        self.dirty = .{ .x = 0, .y = 0, .w = self.size.width, .h = self.size.height };
        @memset(self.pixels, 0);
        self.generation +%= 1;
        if (self.generation == 0) self.generation = 1;
    }

    /// Caches a glyph without pixel data (zeroed bitmap or invisible whitespace).
    pub fn insert(
        self: *GlyphCache,
        allocator: std.mem.Allocator,
        key: GlyphKey,
        metrics: GlyphMetrics,
    ) !GlyphEntry {
        return self.insertBitmap(allocator, key, metrics, null);
    }

    /// Packs a glyph into the R8 shelf atlas, copies `bitmap` (if provided),
    /// records its dirty region, and returns the cached `GlyphEntry`.
    /// Existing keys return the cached entry without mutating the atlas.
    pub fn insertBitmap(
        self: *GlyphCache,
        allocator: std.mem.Allocator,
        key: GlyphKey,
        metrics: GlyphMetrics,
        bitmap: ?[]const u8,
    ) !GlyphEntry {
        if (self.entries.get(key)) |existing| return existing;

        const expected_bytes = @as(usize, metrics.width) * @as(usize, metrics.height);
        if (bitmap) |src| {
            if (src.len != expected_bytes) return error.BitmapSizeMismatch;
        }

        // Reserve the map slot before consuming shelf space or writing pixels.
        try self.entries.ensureUnusedCapacity(allocator, 1);
        if (metrics.width == 0 or metrics.height == 0) {
            const entry: GlyphEntry = .{
                .uv = .{ 0, 0, 0, 0 },
                .advance_x = metrics.advance_x,
                .bearing_x = metrics.bearing_x,
                .bearing_y = metrics.bearing_y,
                .width = 0,
                .height = 0,
                .tex_layer = metrics.tex_layer,
                .atlas_x = 0,
                .atlas_y = 0,
            };
            self.entries.putAssumeCapacityNoClobber(key, entry);
            return entry;
        }

        const pos = try self.allocateRect(allocator, metrics.width, metrics.height);
        self.blitR8(pos.x, pos.y, metrics.width, metrics.height, bitmap);
        self.markDirty(.{ .x = pos.x, .y = pos.y, .w = metrics.width, .h = metrics.height });

        const inv_w: f32 = 1.0 / @as(f32, @floatFromInt(self.size.width));
        const inv_h: f32 = 1.0 / @as(f32, @floatFromInt(self.size.height));
        const uv_u0 = @as(f32, @floatFromInt(pos.x)) * inv_w;
        const uv_v0 = @as(f32, @floatFromInt(pos.y)) * inv_h;
        const uv_u1 = @as(f32, @floatFromInt(@as(u32, pos.x) + @as(u32, metrics.width))) * inv_w;
        const uv_v1 = @as(f32, @floatFromInt(@as(u32, pos.y) + @as(u32, metrics.height))) * inv_h;

        const entry: GlyphEntry = .{
            .uv = .{ uv_u0, uv_v0, uv_u1, uv_v1 },
            .advance_x = metrics.advance_x,
            .bearing_x = metrics.bearing_x,
            .bearing_y = metrics.bearing_y,
            .width = metrics.width,
            .height = metrics.height,
            .tex_layer = metrics.tex_layer,
            .atlas_x = pos.x,
            .atlas_y = pos.y,
        };
        self.entries.putAssumeCapacityNoClobber(key, entry);
        return entry;
    }

    const AtlasPos = struct { x: u16, y: u16 };

    fn allocateRect(self: *GlyphCache, allocator: std.mem.Allocator, w: u16, h: u16) !AtlasPos {
        const pad = @as(u32, self.size.padding);
        const cell_w = @as(u32, w) + pad;
        const cell_h = @as(u32, h) + pad;
        const atlas_w = @as(u32, self.size.width);
        const atlas_h = @as(u32, self.size.height);

        if (cell_w > atlas_w or cell_h > atlas_h) return error.AtlasFull;

        // Best-height-fit shelf selection minimizes vertical waste.
        var best_idx: ?usize = null;
        var best_slack: u32 = std.math.maxInt(u32);
        for (self.shelves.items, 0..) |shelf, idx| {
            if (@as(u32, shelf.height) < cell_h) continue;
            if (@as(u32, shelf.cursor_x) + cell_w > atlas_w) continue;
            const slack = @as(u32, shelf.height) - cell_h;
            if (slack < best_slack) {
                best_slack = slack;
                best_idx = idx;
                if (slack == 0) break;
            }
        }

        if (best_idx) |idx| {
            const shelf = &self.shelves.items[idx];
            const pos: AtlasPos = .{ .x = shelf.cursor_x, .y = shelf.y };
            shelf.cursor_x = @intCast(@as(u32, shelf.cursor_x) + cell_w);
            return pos;
        }

        const shelf_y = @as(u32, self.next_shelf_y);
        if (shelf_y + cell_h > atlas_h) return error.AtlasFull;

        try self.shelves.append(allocator, .{
            .y = @intCast(shelf_y),
            .height = @intCast(cell_h),
            .cursor_x = @intCast(cell_w),
        });
        self.next_shelf_y = @intCast(shelf_y + cell_h);
        return .{ .x = 0, .y = @intCast(shelf_y) };
    }

    fn blitR8(self: *GlyphCache, x: u16, y: u16, w: u16, h: u16, bitmap: ?[]const u8) void {
        const stride = @as(usize, self.size.width);
        const src = bitmap orelse return;
        for (0..@as(usize, h)) |row| {
            const dst_off = (@as(usize, y) + row) * stride + @as(usize, x);
            const src_off = row * @as(usize, w);
            @memcpy(self.pixels[dst_off .. dst_off + w], src[src_off .. src_off + w]);
        }
    }

    fn markDirty(self: *GlyphCache, rect: DirtyRect) void {
        self.dirty = if (self.dirty) |existing| DirtyRect.unite(existing, rect) else rect;
    }
};

const testing = std.testing;

test "AtlasSize: validates dimensions and padding" {
    try (AtlasSize{ .width = 512, .height = 512, .padding = 1 }).validate();
    try testing.expectError(error.InvalidAtlasSize, (AtlasSize{ .width = 0, .height = 64 }).validate());
    try testing.expectError(error.InvalidAtlasSize, (AtlasSize{ .width = 64, .height = 0 }).validate());
    try testing.expectError(error.InvalidAtlasSize, (AtlasSize{ .width = 16, .height = 16, .padding = 16 }).validate());
}

test "GlyphCache: packs glyphs into shelves with normalized UVs and metrics" {
    const allocator = testing.allocator;
    var cache = try GlyphCache.init(allocator, .{ .width = 64, .height = 64, .padding = 1 });
    defer cache.deinit(allocator);

    const key_a: GlyphKey = .{ .font_id = 0, .codepoint = 'A', .size_px_q6 = 16 << 6 };
    const a = try cache.insert(allocator, key_a, .{
        .advance_x = 10.5,
        .bearing_x = 1,
        .bearing_y = 12,
        .width = 8,
        .height = 12,
        .tex_layer = 2,
    });
    try testing.expectEqual(@as(u16, 0), a.atlas_x);
    try testing.expectEqual(@as(u16, 0), a.atlas_y);
    try testing.expectApproxEqAbs(@as(f32, 0.0), a.uv[0], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 0.0), a.uv[1], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 8.0 / 64.0), a.uv[2], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 12.0 / 64.0), a.uv[3], 1e-6);
    try testing.expectEqual(@as(u16, 2), a.tex_layer);
    try testing.expectEqual(@as(f32, 10.5), a.advance_x);

    const key_b: GlyphKey = .{ .font_id = 0, .codepoint = 'B', .size_px_q6 = 16 << 6 };
    const b = try cache.insert(allocator, key_b, .{
        .advance_x = 11.0,
        .bearing_x = 1,
        .bearing_y = 12,
        .width = 9,
        .height = 12,
    });
    // Placed next to A on the same shelf with 1px padding: x = 8 + 1 = 9
    try testing.expectEqual(@as(u16, 9), b.atlas_x);
    try testing.expectEqual(@as(u16, 0), b.atlas_y);
    try testing.expectEqual(@as(u32, 2), cache.count());
}

test "GlyphCache: duplicate insert returns cached entry without duplicating pixels" {
    const allocator = testing.allocator;
    var cache = try GlyphCache.init(allocator, .{ .width = 64, .height = 64, .padding = 1 });
    defer cache.deinit(allocator);

    const key: GlyphKey = .{ .font_id = 1, .codepoint = 'Z', .size_px_q6 = 14 << 6 };
    const first = try cache.insert(allocator, key, .{ .advance_x = 9.0, .width = 7, .height = 10 });
    _ = cache.takeDirtyRect();

    const second = try cache.insert(allocator, key, .{ .advance_x = 99.0, .width = 20, .height = 20 });
    try testing.expectEqual(first, second);
    try testing.expect(!cache.hasDirty());
    try testing.expectEqual(@as(u32, 1), cache.count());
}

test "GlyphCache: copies R8 bitmap bytes and rejects mismatched buffer length" {
    const allocator = testing.allocator;
    var cache = try GlyphCache.init(allocator, .{ .width = 32, .height = 32, .padding = 1 });
    defer cache.deinit(allocator);

    const bmp = [_]u8{
        10, 20, 30,
        40, 50, 60,
    };
    const key: GlyphKey = .{ .font_id = 0, .codepoint = 'X', .size_px_q6 = 12 << 6 };
    try testing.expectError(
        error.BitmapSizeMismatch,
        cache.insertBitmap(allocator, key, .{ .advance_x = 4, .width = 3, .height = 2 }, bmp[0..4]),
    );

    const entry = try cache.insertBitmap(allocator, key, .{ .advance_x = 4, .width = 3, .height = 2 }, &bmp);
    const pixels = cache.pixelBytes();
    try testing.expectEqual(@as(u8, 10), pixels[entry.atlas_y * 32 + entry.atlas_x + 0]);
    try testing.expectEqual(@as(u8, 30), pixels[entry.atlas_y * 32 + entry.atlas_x + 2]);
    try testing.expectEqual(@as(u8, 40), pixels[(entry.atlas_y + 1) * 32 + entry.atlas_x + 0]);
    try testing.expectEqual(@as(u8, 60), pixels[(entry.atlas_y + 1) * 32 + entry.atlas_x + 2]);
}

test "GlyphCache: tracks and clears accumulated DirtyRect" {
    const allocator = testing.allocator;
    var cache = try GlyphCache.init(allocator, .{ .width = 64, .height = 64, .padding = 1 });
    defer cache.deinit(allocator);

    try testing.expect(!cache.hasDirty());
    _ = try cache.insert(allocator, .{ .font_id = 0, .codepoint = 'a', .size_px_q6 = 16 << 6 }, .{
        .advance_x = 8,
        .width = 6,
        .height = 8,
    });
    _ = try cache.insert(allocator, .{ .font_id = 0, .codepoint = 'g', .size_px_q6 = 16 << 6 }, .{
        .advance_x = 8,
        .width = 6,
        .height = 14,
    });

    const d = cache.takeDirtyRect().?;
    // First shelf height = 8 + 1 = 9; second glyph starts at y = 9 with height 14 -> bottom 23.
    try testing.expectEqual(@as(u16, 0), d.x);
    try testing.expectEqual(@as(u16, 0), d.y);
    try testing.expectEqual(@as(u16, 6), d.w);
    try testing.expectEqual(@as(u16, 23), d.h);
    try testing.expect(cache.dirtyRect() == null);
}

test "GlyphCache: zero-size whitespace glyphs consume no atlas space" {
    const allocator = testing.allocator;
    var cache = try GlyphCache.init(allocator, .{ .width = 32, .height = 32, .padding = 1 });
    defer cache.deinit(allocator);

    const space_key: GlyphKey = .{ .font_id = 0, .codepoint = ' ', .size_px_q6 = 16 << 6 };
    const entry = try cache.insert(allocator, space_key, .{ .advance_x = 6.5, .width = 0, .height = 0 });
    try testing.expectEqual([4]f32{ 0, 0, 0, 0 }, entry.uv);
    try testing.expectEqual(@as(f32, 6.5), entry.advance_x);
    try testing.expect(!cache.hasDirty());
    try testing.expectEqual(@as(usize, 0), cache.shelves.items.len);
}

test "GlyphCache: atlas full returns AtlasFull and clear allows clean re-pack" {
    const allocator = testing.allocator;
    var cache = try GlyphCache.init(allocator, .{ .width = 32, .height = 32, .padding = 1 });
    defer cache.deinit(allocator);

    // Each 15x15 glyph + 1px padding = 16x16 cell -> exactly 4 glyphs fit in 32x32.
    for (0..4) |i| {
        const key: GlyphKey = .{ .font_id = 0, .codepoint = @intCast('A' + i), .size_px_q6 = 16 << 6 };
        _ = try cache.insert(allocator, key, .{ .advance_x = 15, .width = 15, .height = 15 });
    }
    try testing.expectError(
        error.AtlasFull,
        cache.insert(allocator, .{ .font_id = 0, .codepoint = 'E', .size_px_q6 = 16 << 6 }, .{
            .advance_x = 15,
            .width = 15,
            .height = 15,
        }),
    );

    const gen_before = cache.generation;
    cache.clear();
    try testing.expectEqual(@as(u32, 0), cache.count());
    try testing.expect(cache.generation != gen_before);
    try testing.expectEqual(@as(?DirtyRect, .{ .x = 0, .y = 0, .w = 32, .h = 32 }), cache.takeDirtyRect());

    const repacked = try cache.insert(allocator, .{ .font_id = 0, .codepoint = 'E', .size_px_q6 = 16 << 6 }, .{
        .advance_x = 15,
        .width = 15,
        .height = 15,
    });
    try testing.expectEqual(@as(u16, 0), repacked.atlas_x);
    try testing.expectEqual(@as(u16, 0), repacked.atlas_y);
}

test "GlyphCache: failed insertion leaves texels and shelf space unchanged" {
    const key: GlyphKey = .{ .font_id = 0, .codepoint = 'X', .size_px_q6 = 12 << 6 };
    const metrics: GlyphMetrics = .{ .advance_x = 2, .width = 2, .height = 2 };
    const bitmap = [_]u8{ 255, 128, 64, 0 };
    // Fail each of the two allocations for the first insertion: map and shelf.
    for (1..3) |fail_index| {
        var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        const allocator = failing.allocator();
        var cache = try GlyphCache.init(allocator, .{ .width = 2, .height = 2, .padding = 0 });
        defer cache.deinit(allocator);

        try testing.expectError(error.OutOfMemory, cache.insertBitmap(allocator, key, metrics, &bitmap));
        try testing.expectEqual(@as(u32, 0), cache.count());
        try testing.expect(!cache.hasDirty());
        try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, cache.pixelBytes());

        failing.fail_index = std.math.maxInt(usize);
        _ = try cache.insertBitmap(allocator, key, metrics, &bitmap);
        try testing.expectEqualSlices(u8, &bitmap, cache.pixelBytes());
    }
}

test "GlyphCache: steady-state lookups allocate nothing under ZeroAllocGuard" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const a = guard.allocator();

    var cache = try GlyphCache.init(a, .{ .width = 256, .height = 256, .padding = 1 });
    defer cache.deinit(a);
    try cache.ensureCapacity(a, 128, 32);

    for (32..127) |cp| {
        const key: GlyphKey = .{ .font_id = 0, .codepoint = @intCast(cp), .size_px_q6 = 16 << 6 };
        const w: u16 = if (cp == ' ') 0 else 8;
        const h: u16 = if (cp == ' ') 0 else 14;
        _ = try cache.insert(a, key, .{ .advance_x = 9.0, .width = w, .height = h });
    }

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..20) |_| {
        for ("Hello, Zelos 120Hz!") |ch| {
            const key: GlyphKey = .{ .font_id = 0, .codepoint = ch, .size_px_q6 = 16 << 6 };
            const g = cache.get(key) orelse return error.MissingGlyph;
            try testing.expectEqual(@as(f32, 9.0), g.advance_x);
        }
    }
    try testing.expectEqual(baseline, guard.alloc_count);
}
