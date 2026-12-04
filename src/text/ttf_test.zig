//! Deterministic SFNT fixture and font-to-atlas integration tests.
const std = @import("std");
const builtin = @import("builtin");
const agora = @import("agora_core");
const text = @import("root.zig");
const testing = std.testing;

const Table = enum { os2, cmap, glyf, head, hhea, hmtx, kern, loca, maxp, name, post };
const tags = [_]*const [4]u8{ "OS/2", "cmap", "glyf", "head", "hhea", "hmtx", "kern", "loca", "maxp", "name", "post" };

const Fixture = struct {
    storage: [2048]u8 = @splat(0),
    len: usize = 12 + 16 * tags.len,

    fn bytes(self: *const Fixture) []const u8 {
        return self.storage[0..self.len];
    }

    fn put(self: *Fixture, comptime T: type, offset: usize, value: T) void {
        std.mem.writeInt(T, self.storage[offset..][0..@sizeOf(T)], value, .big);
    }

    fn get(self: *const Fixture, comptime T: type, offset: usize) T {
        return std.mem.readInt(T, self.storage[offset..][0..@sizeOf(T)], .big);
    }

    fn append(self: *Fixture, data: []const u8) void {
        @memcpy(self.storage[self.len..][0..data.len], data);
        self.len += data.len;
    }

    fn words(self: *Fixture, data: []const u16) void {
        for (data) |value| {
            self.put(u16, self.len, value);
            self.len += 2;
        }
    }

    fn dwords(self: *Fixture, data: []const u32) void {
        for (data) |value| {
            self.put(u32, self.len, value);
            self.len += 4;
        }
    }

    fn endTable(self: *Fixture, table: Table, start: usize) void {
        const len = self.len - start;
        self.len = std.mem.alignForward(usize, self.len, 4); // zero padding
        const rec = record(table);
        @memcpy(self.storage[rec..][0..4], tags[@backingInt(table)]);
        self.put(u32, rec + 4, checksum(self.storage[start..self.len]));
        self.put(u32, rec + 8, @intCast(start));
        self.put(u32, rec + 12, @intCast(len));
    }

    fn tableOffset(self: *const Fixture, table: Table) usize {
        return self.get(u32, record(table) + 8);
    }

    fn glyphStart(self: *const Fixture, gid: usize) usize {
        const loca = self.tableOffset(.loca);
        const offset: usize = if (self.get(u16, self.tableOffset(.head) + 50) == 0)
            @as(usize, self.get(u16, loca + 2 * gid)) * 2
        else
            self.get(u32, loca + 4 * gid);
        return self.tableOffset(.glyf) + offset;
    }
};

fn record(table: Table) usize {
    return 12 + @as(usize, @backingInt(table)) * 16;
}

fn signed(n: i16) u16 {
    return @bitCast(n);
}

fn checksum(bytes: []const u8) u32 {
    var sum: u32 = 0;
    for (0..bytes.len / 4) |i| sum +%= std.mem.readInt(u32, bytes[i * 4 ..][0..4], .big);
    return sum;
}

fn makeFont(long_loca: bool, full_unicode: bool) Fixture {
    var f: Fixture = .{};
    f.put(u32, 0, 0x00010000);
    f.put(u16, 4, tags.len);
    f.put(u16, 6, 128); // searchRange = largest power of two <= numTables, times 16
    f.put(u16, 8, 3);
    f.put(u16, 10, tags.len * 16 - 128);
    writeOs2(&f, full_unicode);
    writeCmap(&f, full_unicode);
    const offsets = writeGlyf(&f);

    var start = f.len;
    f.dwords(&.{ 0x00010000, 0x00010000, 0, 0x5f0f3cf5 }); // checkSumAdjustment filled last
    f.words(&.{ 1, 1000 }); // baseline at y=0, unitsPerEm
    f.dwords(&.{ 0, 0, 0, 0 }); // created, modified
    f.words(&.{ 0, 0, 850, 1000, 0, 8, 2, @intFromBool(long_loca), 0 });
    f.endTable(.head, start);
    start = f.len;
    f.dwords(&.{0x00010000});
    f.words(&.{ 800, signed(-200), 100, 1000, signed(-50), 50, 850, 1, 0, 0, 0, 0, 0, 0, 0, 5 });
    f.endTable(.hhea, start);
    start = f.len;
    f.words(&.{ 650, 0, 1000, signed(-50), 900, 0, 300, 0, 950, 50, 100 });
    f.endTable(.hmtx, start);
    start = f.len;
    f.words(&.{ 0, 1, 0, 20, 1, 1, 6, 0, 0, 1, 2, signed(-80) });
    f.endTable(.kern, start);
    start = f.len;
    for (offsets) |offset| {
        if (long_loca) f.dwords(&.{offset}) else f.words(&.{offset / 2});
    }
    f.endTable(.loca, start);
    start = f.len;
    f.dwords(&.{0x00010000});
    f.words(&.{ 6, 8, 2, 6, 2, 1, 0, 0, 0, 0, 0, 1, 2, 1 });
    f.endTable(.maxp, start);
    writeName(&f);
    start = f.len;
    f.dwords(&.{ 0x00030000, 0 });
    f.words(&.{ signed(-100), 50 });
    f.dwords(&.{ 0, 0, 0, 0, 0 });
    f.endTable(.post, start);
    f.put(u32, f.tableOffset(.head) + 8, 0xb1b0afba -% checksum(f.bytes()));
    return f;
}

fn writeOs2(f: *Fixture, full_unicode: bool) void {
    const start = f.len;
    f.words(&.{ 0, 800, 400, 5, 0, 650, 600, 0, 75, 650, 600, 0, 350, 50, 250, 0 });
    f.len += 10; // PANOSE
    f.dwords(&.{ 3, if (full_unicode) 1 << 25 else 0, 0, 0 });
    f.append("ZLOS");
    f.words(&.{ 0x40, 0x20, if (full_unicode) 0xffff else 0xc1, 800, signed(-200), 100, 1000, 0 });
    f.endTable(.os2, start);
}

fn writeName(f: *Fixture) void {
    const start = f.len;
    const names = [_][]const u8{ "Zelos Fixture", "Regular", "Zelos Fixture Regular 1.0", "Zelos Fixture Regular", "Version 1.0", "ZelosFixture-Regular" };
    f.words(&.{ 0, names.len, 6 + names.len * 12 });
    var offset: u16 = 0;
    for (names, 1..) |name, id| {
        const length: u16 = @intCast(name.len * 2);
        f.words(&.{ 3, 1, 0x0409, @intCast(id), length, offset });
        offset += length;
    }
    for (names) |name| {
        for (name) |ascii| f.words(&.{ascii});
    }
    f.endTable(.name, start);
}

fn writeCmap(f: *Fixture, full_unicode: bool) void {
    const start = f.len;
    const bmp_len = 92;
    if (full_unicode) {
        const bmp = 4 + 4 * 8;
        f.words(&.{ 0, 4, 0, 3 }); // Unicode BMP
        f.dwords(&.{bmp});
        f.words(&.{ 0, 4 }); // Unicode full repertoire
        f.dwords(&.{bmp + bmp_len});
        f.words(&.{ 3, 1 }); // Windows BMP
        f.dwords(&.{bmp});
        f.words(&.{ 3, 10 }); // Windows full repertoire
        f.dwords(&.{bmp + bmp_len});
    } else {
        f.words(&.{ 0, 1, 3, 1 });
        f.dwords(&.{12});
    }
    f.words(&.{ 4, bmp_len, 0, 8, 8, 2, 0 });
    f.words(&.{ 0x20, 0x56, 0xc1, 0xffff, 0 }); // endCode + reserved word
    f.words(&.{ 0x20, 0x41, 0xc1, 0xffff }); // startCode
    f.words(&.{ signed(3 - 0x20), signed(-1), signed(4 - 0xc1), 1 });
    f.words(&.{ 0, 6, 0, 0 }); // idRangeOffset for A..V; raw 0 stays unmapped
    f.words(&.{2});
    f.len += 20 * 2;
    f.words(&.{3});
    if (full_unicode) {
        f.dwords(&.{ 12 << 16, 16 + 5 * 12, 0, 5 });
        f.dwords(&.{ 0x20, 0x20, 3, 0x41, 0x41, 1, 0x56, 0x56, 2, 0xc1, 0xc1, 4, 0x1f641, 0x1f642, 4 });
    }
    f.endTable(.cmap, start);
}

fn writeGlyf(f: *Fixture) [7]u16 {
    const start = f.len;
    var offsets: [7]u16 = undefined;
    offsets[0] = 0;
    // .notdef: rectangular frame, opposing windings, repeated long-delta flag.
    f.words(&.{ 2, 0, 0, 600, 700, 3, 7, 0 });
    f.append(&.{ 0x09, 7 });
    f.words(&.{ 0, 600, 0, signed(-600), 150, 0, 300, 0 });
    f.words(&.{ 0, 0, 700, 0, signed(-550), 400, 0, signed(-400) });
    offsets[1] = @intCast(f.len - start);
    // A: triangle, short/unchanged and signed long deltas.
    f.words(&.{ 1, 50, 0, 850, 800, 2, 0 });
    f.append(&.{ 0x33, 0x21, 0x01, 50 });
    f.words(&.{ 800, signed(-400), 800 });
    offsets[2] = @intCast(f.len - start);
    // V: quadratic arch starting off-curve; actual apex y=500, not 1000.
    f.words(&.{ 1, 0, 0, 800, 1000, 2, 0 });
    f.append(&.{ 0x00, 0x01, 0x21 });
    f.words(&.{ 400, 400, signed(-800), 1000, signed(-1000) });
    f.len = std.mem.alignForward(usize, f.len, 2);
    offsets[3] = @intCast(f.len - start);
    // Space has no outline. Á: shifted/scaled V followed by an attached A.
    offsets[4] = offsets[3];
    f.words(&.{ signed(-1), 50, 100, 850, 600, 0x082b, 2, 100, 200, 8192 });
    f.words(&.{ 0x0180, 1 });
    f.append(&.{ 1, 0 }); // point 1 of V to point 0 of A
    f.words(&.{ 8192, 4096, signed(-4096), 4096, 1 });
    f.append(&.{0x01}); // a harmless hinting instruction
    f.len = std.mem.alignForward(usize, f.len, 2);
    offsets[5] = @intCast(f.len - start);
    // 🙂: all off-curve, using implicit midpoints, including at the seam.
    f.words(&.{ 1, 100, 0, 700, 200, 3, 0 });
    f.append(&.{ 0x32, 0x34, 0x20, 0x14, 100 });
    f.words(&.{600});
    f.append(&.{ 200, 200 });
    f.len = std.mem.alignForward(usize, f.len, 2);
    offsets[6] = @intCast(f.len - start);
    f.endTable(.glyf, start);
    return offsets;
}

const px20 = 20 << 6;

fn expectPoint(points: []const text.Point, i: usize, x: f64, y: f64, on_curve: bool) !void {
    try testing.expectEqual(text.Point{ .x = x, .y = y, .on_curve = on_curve }, points[i]);
}

test "TTF: borrowed SFNT, BMP range offsets and deltas, metrics and kerning" {
    var f = makeFont(false, false);
    try testing.expectEqual(0xb1b0afba, checksum(f.bytes()));
    const font = try text.Font.parse(f.bytes());
    try testing.expect(font.hmtx.ptr == f.storage[f.tableOffset(.hmtx)..].ptr);
    try testing.expectEqual(1000, font.units_per_em);
    try testing.expectEqual(6, font.num_glyphs);
    try testing.expectEqual(0, font.index_to_loc_format);
    try testing.expectEqual(text.BBox{ .x_max = 850, .y_max = 1000 }, font.bbox);
    try testing.expectEqual(1, font.glyphIndex('A'));
    try testing.expectEqual(2, font.glyphIndex('V'));
    try testing.expectEqual(3, font.glyphIndex(' '));
    try testing.expectEqual(4, font.glyphIndex('Á'));
    for ([_]u21{ 0, 'U', 0xc0, 0xffff, 0x1f642, 0xd800, 0x110000 }) |cp| try testing.expectEqual(0, font.glyphIndex(cp));
    try testing.expectEqual(text.HMetrics{ .advance_width = 1000, .left_side_bearing = -50 }, font.hMetrics(1));
    try testing.expectEqual(text.HMetrics{ .advance_width = 950, .left_side_bearing = 100 }, font.hMetrics(5));
    try testing.expectEqual(font.hMetrics(0), font.hMetrics(6));
    try testing.expectEqual(-80, font.kerning(1, 2));
    try testing.expectEqual(0, font.kerning(2, 1));
    const vm = font.vMetrics(20);
    try testing.expectEqual(text.VMetrics{ .ascent = 16, .descent = -4, .line_gap = 2, .line_height = 22 }, vm);

    // A platform-0 cmap is sufficient, and kern is optional.
    f.put(u16, f.tableOffset(.cmap) + 4, 0);
    f.put(u32, record(.kern), 0x6e6f6e65); // rename table to "none"
    const no_kern = try text.Font.parse(f.bytes());
    try testing.expectEqual(1, no_kern.glyphIndex('A'));
    try testing.expectEqual(0, no_kern.kerning(1, 2));
}

test "TTF: format 12 preferred to BMP and long loca outlines" {
    const f = makeFont(true, true);
    const font = try text.Font.parse(f.bytes());
    try testing.expectEqual(1, font.index_to_loc_format);
    try testing.expectEqual(2, font.glyphIndex('V'));
    try testing.expectEqual(4, font.glyphIndex(0x1f641));
    try testing.expectEqual(5, font.glyphIndex(0x1f642));
    try testing.expectEqual(0, font.glyphIndex(0x1f643));
    var points: [8]text.Point = undefined;
    var ends: [2]usize = undefined;
    const curved = try font.outline(5, &points, &ends);
    try testing.expectEqualSlices(usize, &.{4}, curved.contour_ends);
    try expectPoint(curved.points, 0, 100, 0, false);
    try expectPoint(curved.points, 1, 100, 200, false);
    try expectPoint(curved.points, 3, 700, 0, false);
}

test "TTF: repeat flags, quadratic control points, and transformed composite attachment" {
    const f = makeFont(false, false);
    const font = try text.Font.parse(f.bytes());
    var points: [8]text.Point = undefined;
    var ends: [2]usize = undefined;
    const ring = try font.outline(0, &points, &ends);
    try testing.expectEqualSlices(usize, &.{ 4, 8 }, ring.contour_ends);
    try expectPoint(ring.points, 7, 450, 150, true);
    const curve = try font.outline(2, &points, &ends);
    try expectPoint(curve.points, 0, 400, 1000, false);
    try expectPoint(curve.points, 2, 0, 0, true);
    const composite = try font.outline(4, &points, &ends);
    try testing.expectEqualSlices(usize, &.{ 3, 6 }, composite.contour_ends);
    try expectPoint(composite.points, 0, 250, 600, false);
    try expectPoint(composite.points, 2, 50, 100, true);
    try expectPoint(composite.points, 3, 450, 100, true);
    try expectPoint(composite.points, 4, 850, 300, true);
    try expectPoint(composite.points, 5, 450, 400, true);
    const blank = try font.outline(3, &.{}, &.{});
    try testing.expectEqual(@as(usize, 0), blank.points.len);
    try testing.expectError(error.InvalidGlyphIndex, font.outline(6, &points, &ends));
    try testing.expectError(error.ScratchTooSmall, font.outline(4, points[0..5], &ends));
    try testing.expectError(error.ScratchTooSmall, font.outline(4, &points, ends[0..1]));
}

test "TTF: truncated files and out-of-bounds directory entries are rejected" {
    const valid = makeFont(false, false);
    for (0..valid.len) |len| try testing.expectError(error.InvalidFont, text.Font.parse(valid.bytes()[0..len]));
    var f = valid;
    f.put(u32, record(.post) + 8, 0xffffffff);
    try testing.expectError(error.InvalidFont, text.Font.parse(f.bytes()));
    f = valid;
    f.put(u32, record(.glyf) + 12, 0xffffffff);
    try testing.expectError(error.InvalidFont, text.Font.parse(f.bytes()));
    f = valid;
    f.put(u32, 0, 0x4f54544f); // CFF SFNT
    try testing.expectError(error.UnsupportedFont, text.Font.parse(f.bytes()));
    f = valid;
    f.put(u32, record(.head), 0x6e6f6e65);
    try testing.expectError(error.MissingTable, text.Font.parse(f.bytes()));
}

fn invalidField(fixture: Fixture, table: Table, offset: usize, comptime T: type, value: T) !void {
    var f = fixture;
    f.put(T, f.tableOffset(table) + offset, value);
    try testing.expectError(error.InvalidFont, text.Font.parse(f.bytes()));
}

test "TTF: malformed metrics, cmap ranges, loca, and kern are rejected" {
    const bmp = makeFont(false, false);
    try invalidField(bmp, .head, 18, u16, 0);
    try invalidField(bmp, .head, 50, u16, 2);
    try invalidField(bmp, .hhea, 34, u16, 7);
    try invalidField(bmp, .cmap, 8, u32, 0xffffffff);
    try invalidField(bmp, .cmap, 12 + 2, u16, 0xffff); // length
    try invalidField(bmp, .cmap, 12 + 42, u16, 2); // idRangeOffset points into the headers
    try invalidField(bmp, .cmap, 12 + 42, u16, 0xfffe);
    try invalidField(bmp, .cmap, 12 + 48, u16, 0xffff); // resulting ID is outside maxp
    try invalidField(bmp, .loca, 4, u16, 1); // decreasing offsets
    try invalidField(bmp, .kern, 10, u16, 0xffff); // pair count
    const full = makeFont(true, true);
    const fmt12 = 36 + 92;
    try invalidField(full, .cmap, fmt12 + 4, u32, 0xffffffff);
    try invalidField(full, .cmap, fmt12 + 12, u32, 0xffffffff);
    try invalidField(full, .cmap, fmt12 + 24, u32, 0xffffffff); // glyph ID
    try invalidField(full, .loca, 24, u32, 0xffffffff);
}

test "TTF: malformed outline streams, attachments and cycles fail cleanly" {
    const valid = makeFont(false, false);
    var points: [8]text.Point = undefined;
    var ends: [2]usize = undefined;
    var f = valid;
    f.put(u8, f.glyphStart(0) + 17, 255); // repeated flag exceeds point count
    var font = try text.Font.parse(f.bytes());
    try testing.expectError(error.InvalidGlyph, font.outline(0, &points, &ends));
    f = valid;
    f.put(u16, f.glyphStart(1) + 12, 0xffff); // truncated instructions
    font = try text.Font.parse(f.bytes());
    try testing.expectError(error.InvalidGlyph, font.outline(1, &points, &ends));
    f = valid;
    f.put(u8, f.glyphStart(1) + 14, 0x01); // requests extra coordinate bytes
    font = try text.Font.parse(f.bytes());
    try testing.expectError(error.InvalidGlyph, font.outline(1, &points, &ends));
    f = valid;
    f.put(u8, f.glyphStart(4) + 24, 3); // parent point past first component
    font = try text.Font.parse(f.bytes());
    try testing.expectError(error.InvalidGlyph, font.outline(4, &points, &ends));
    f = valid;
    f.put(u16, f.glyphStart(4) + 12, 0xffff);
    font = try text.Font.parse(f.bytes());
    try testing.expectError(error.InvalidGlyph, font.outline(4, &points, &ends));
    f = valid;
    f.put(u16, f.glyphStart(4) + 12, 4);
    font = try text.Font.parse(f.bytes());
    try testing.expectError(error.CompositeLimit, font.outline(4, &points, &ends));
}

fn expectAntialias(pixels: []const u8) !void {
    var mid_gray = false;
    for (pixels) |p| mid_gray = mid_gray or (p > 0 and p < 255);
    try testing.expect(mid_gray);
    try testing.expect(std.mem.indexOfScalar(u8, pixels, 255) != null);
}

test "rasterizer: antialiases, honors the baseline and clips to actual curve extrema" {
    const f = makeFont(false, true);
    const font = try text.Font.parse(f.bytes());
    var scratch = try text.RasterScratch.init(testing.allocator, .{});
    defer scratch.deinit();
    const a = try text.rasterize(&font, 1, px20, &scratch);
    try testing.expectEqual(text.GlyphMetrics{ .advance_x = 20, .bearing_x = -1, .bearing_y = 16, .width = 16, .height = 16 }, a.metrics);
    try expectAntialias(a.pixels);
    const v = try text.rasterize(&font, 2, px20, &scratch);
    try testing.expectEqual(text.GlyphMetrics{ .advance_x = 18, .bearing_y = 10, .width = 16, .height = 10 }, v.metrics);
    try expectAntialias(v.pixels);
    const ring = try text.rasterize(&font, 0, px20, &scratch);
    try testing.expectEqual(0, ring.pixels[7 * ring.metrics.width + 6]); // hole
    try testing.expectEqual(255, ring.pixels[7 * ring.metrics.width + 1]); // solid stroke
    const rounded = try text.rasterize(&font, 5, px20, &scratch);
    try testing.expectEqual(text.GlyphMetrics{ .advance_x = 19, .bearing_x = 2, .bearing_y = 4, .width = 12, .height = 4 }, rounded.metrics);
    try expectAntialias(rounded.pixels);
    const fractional = try text.rasterize(&font, 1, px20 + 32, &scratch);
    try testing.expectEqual(@as(f32, 20.5), fractional.metrics.advance_x);
    try testing.expectEqual(-2, fractional.metrics.bearing_x);
    try testing.expectEqual(17, fractional.metrics.bearing_y);
    const zero = try text.rasterize(&font, 1, 0, &scratch);
    try testing.expectEqual(text.GlyphMetrics{ .advance_x = 0 }, zero.metrics);
    try testing.expectEqual(@as(usize, 0), zero.pixels.len);
}

test "rasterizer: scratch and atlas capacity errors leave the cache untouched" {
    const f = makeFont(false, false);
    const font = try text.Font.parse(f.bytes());
    var cache = try text.GlyphCache.init(testing.allocator, .{ .width = 8, .height = 8 });
    defer cache.deinit(testing.allocator);
    var scratch = try text.RasterScratch.init(testing.allocator, .{ .pixels = 255 });
    defer scratch.deinit();
    try testing.expectError(error.ScratchTooSmall, text.rasterizeIntoCache(&font, &cache, 0, 'A', px20, &scratch));
    try testing.expectError(error.AtlasFull, text.rasterizeIntoCache(&font, &cache, 0, 'V', px20, &scratch));
    try testing.expectEqual(0, cache.count());
    try testing.expect(!cache.hasDirty());
}

fn initScratch(allocator: std.mem.Allocator) !void {
    var scratch = try text.RasterScratch.init(allocator, .{ .points = 8, .contours = 2, .edges = 32, .pixels = 256 });
    defer scratch.deinit();
}

test "rasterizer: initialization unwinds each allocation failure" {
    try testing.checkAllAllocationFailures(testing.allocator, initScratch, .{});
}

test "text: UTF-8 measurement and shaping agree, including kerning and whitespace" {
    const f = makeFont(false, true);
    const font = try text.Font.parse(f.bytes());
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const allocator = guard.allocator();
    var cache = try text.GlyphCache.init(allocator, .{ .width = 64, .height = 64 });
    defer cache.deinit(allocator);
    try cache.ensureCapacity(allocator, 16, 8);
    var scratch = try text.RasterScratch.init(allocator, .{});
    defer scratch.deinit();
    var empty = try text.RasterScratch.init(allocator, .{ .points = 0, .contours = 0, .edges = 0, .pixels = 0 });
    defer empty.deinit();
    var out: [6]text.PositionedGlyph = undefined;
    const label = "AV Á🙂?";

    guard.deny_alloc = true;
    const allocs = guard.alloc_count;
    try testing.expectError(error.InvalidUtf8, text.measureText(&font, "A\xff", px20));
    try testing.expectError(error.InvalidUtf8, text.shapeTextRun(&font, &cache, 1, "A\xf0\x80", px20, &scratch, &out));
    try testing.expectError(error.OutputTooSmall, text.shapeTextRun(&font, &cache, 1, label, px20, &scratch, out[0..5]));
    try testing.expectEqual(0, cache.count());
    try testing.expectEqual(@as(usize, 0), (try text.shapeTextRun(&font, &cache, 1, "", px20, &empty, &.{})).len);
    const measurement = try text.measureText(&font, label, px20);
    try testing.expectApproxEqAbs(@as(f32, 93.4), measurement.width, 0.0001);
    try testing.expectEqual(@as(f32, 16), measurement.ascent);
    try testing.expectEqual(@as(f32, -4), measurement.descent);
    try testing.expectEqual(@as(f32, 22), measurement.line_height);
    const shaped = try text.shapeTextRun(&font, &cache, 1, label, px20, &scratch, &out);
    try testing.expectEqual(@as(usize, 6), shaped.len);
    const ids = [_]u16{ 1, 2, 3, 4, 5, 0 };
    const offsets = [_]usize{ 0, 1, 2, 3, 5, 9 };
    const positions = [_]f32{ 0, 18.4, 36.4, 42.4, 61.4, 80.4 };
    for (shaped, ids, offsets, positions) |g, id, offset, x| {
        try testing.expectEqual(id, g.glyph_id);
        try testing.expectEqual(offset, g.byte_offset);
        try testing.expectApproxEqAbs(x, g.x, 0.0001);
        try testing.expectEqual(@as(f32, 0), g.y);
        try testing.expectEqual(g.codepoint == ' ', g.entry.width == 0);
    }
    try testing.expectApproxEqAbs(measurement.width, shaped[5].x + shaped[5].entry.advance_x, 0.0001);
    try testing.expectEqual(6, cache.count());
    try testing.expect(cache.takeDirtyRect() != null);

    for (0..10) |_| {
        const hit = try text.rasterizeIntoCache(&font, &cache, 1, 'A', px20, &empty);
        try testing.expectEqual(out[0].entry, hit);
        _ = try text.shapeTextRun(&font, &cache, 1, label, px20, &empty, &out);
    }
    try testing.expect(!cache.hasDirty());
    try testing.expectEqual(allocs, guard.alloc_count);
}

test "text: optional DejaVu Sans produces R8 coverage and zero-alloc cache hits" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const file = std.Io.Dir.openFileAbsolute(testing.io, "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", .{}) catch |err| switch (err) {
        error.FileNotFound => return error.SkipZigTest,
        else => return err,
    };
    defer file.close(testing.io);
    var reader = file.reader(testing.io, &.{});
    const bytes = try reader.interface.allocRemaining(testing.allocator, .limited(16 * 1024 * 1024));
    defer testing.allocator.free(bytes);
    const font = try text.Font.parse(bytes);

    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const allocator = guard.allocator();
    var cache = try text.GlyphCache.init(allocator, .{});
    defer cache.deinit(allocator);
    var scratch = try text.RasterScratch.init(allocator, .{});
    defer scratch.deinit();
    const label = "Zelos 120Hz";
    for (label) |ch| {
        try testing.expect(font.glyphIndex(ch) != 0);
        const entry = try text.rasterizeIntoCache(&font, &cache, 0, ch, px20, &scratch);
        try testing.expectEqual(ch == ' ', entry.width == 0);
    }
    try expectAntialias(cache.pixelBytes());
    try testing.expect(cache.takeDirtyRect() != null);

    guard.deny_alloc = true;
    const allocs = guard.alloc_count;
    for (0..20) |_| {
        for (label) |ch| {
            const entry = try text.rasterizeIntoCache(&font, &cache, 0, ch, px20, &scratch);
            const hit = cache.get(.{ .font_id = 0, .codepoint = ch, .size_px_q6 = px20 }) orelse return error.MissingGlyph;
            try testing.expectEqual(hit, entry);
        }
    }
    try testing.expectEqual(allocs, guard.alloc_count);
    try testing.expect(!cache.hasDirty());
}
