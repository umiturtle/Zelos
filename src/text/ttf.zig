//! Zero-copy TrueType outlines and unhinted font metrics from a single SFNT face.
const std = @import("std");

pub const FontError = error{
    InvalidFont,
    UnsupportedFont,
    MissingTable,
    UnsupportedCmap,
    InvalidGlyphIndex,
    InvalidGlyph,
    CompositeLimit,
    ScratchTooSmall,
};

pub const BBox = struct { x_min: i16 = 0, y_min: i16 = 0, x_max: i16 = 0, y_max: i16 = 0 };
pub const HMetrics = struct { advance_width: u16, left_side_bearing: i16 };
pub const VMetrics = struct { ascent: f32, descent: f32, line_gap: f32, line_height: f32 };
pub const Point = struct { x: f64, y: f64, on_curve: bool };
pub const Outline = struct {
    points: []const Point,
    /// Exclusive end index of each contour in `points`.
    contour_ends: []const usize,
    /// The glyph header's control-point box, not the bounds of the curves.
    bbox: BBox,
};

// Unaligned big-endian reads from ranges whose lengths have been checked.
fn read(comptime T: type, bytes: []const u8, offset: usize) T {
    return std.mem.readInt(T, bytes[offset..][0..@sizeOf(T)], .big);
}

fn slice(bytes: []const u8, offset: usize, len: usize) FontError![]const u8 {
    if (offset > bytes.len or len > bytes.len - offset) return error.InvalidFont;
    return bytes[offset..][0..len];
}

fn box(bytes: []const u8, offset: usize) BBox {
    return .{
        .x_min = read(i16, bytes, offset),
        .y_min = read(i16, bytes, offset + 2),
        .x_max = read(i16, bytes, offset + 4),
        .y_max = read(i16, bytes, offset + 6),
    };
}

const Tables = struct {
    head: ?[]const u8 = null,
    maxp: ?[]const u8 = null,
    hhea: ?[]const u8 = null,
    hmtx: ?[]const u8 = null,
    cmap: ?[]const u8 = null,
    loca: ?[]const u8 = null,
    glyf: ?[]const u8 = null,
    kern: ?[]const u8 = null,

    fn parse(bytes: []const u8) FontError!Tables {
        if (bytes.len < 12) return error.InvalidFont;
        switch (read(u32, bytes, 0)) {
            0x00010000, read(u32, "true", 0) => {},
            else => return error.UnsupportedFont,
        }
        const n = read(u16, bytes, 4);
        const records = try slice(bytes, 12, @as(usize, n) * 16);
        var tables: Tables = .{};
        for (0..n) |i| {
            const rec = records[i * 16 ..][0..16];
            const offset = read(u32, rec, 8);
            const len = read(u32, rec, 12);
            const data = try slice(bytes, offset, len);
            if (len != 0 and offset < 12 + records.len) return error.InvalidFont;
            inline for (.{ "head", "maxp", "hhea", "hmtx", "cmap", "loca", "glyf", "kern" }) |tag| {
                if (std.mem.eql(u8, rec[0..4], tag)) {
                    const slot = &@field(tables, tag);
                    if (slot.* != null) return error.InvalidFont;
                    slot.* = data;
                }
            }
        }
        return tables;
    }
};

/// Borrows immutable bytes, which must outlive the Font. No allocations or I/O.
/// Directory, metrics, loca, and selected Unicode cmap are validated at parse
/// time. Variable-length glyph programs are checked on demand by `outline`.
pub const Font = struct {
    units_per_em: u16,
    index_to_loc_format: u1,
    bbox: BBox,
    num_glyphs: u16,
    ascent: i16,
    descent: i16,
    line_gap: i16,
    number_of_h_metrics: u16,
    hmtx: []const u8,
    cmap: Cmap,
    loca: []const u8,
    glyf: []const u8,
    kern: []const u8,

    pub fn parse(bytes: []const u8) FontError!Font {
        const tables = try Tables.parse(bytes);
        const head = tables.head orelse return error.MissingTable;
        const maxp = tables.maxp orelse return error.MissingTable;
        const hhea = tables.hhea orelse return error.MissingTable;
        if (head.len < 54 or maxp.len < 32 or hhea.len < 36) return error.InvalidFont;
        if (read(u32, head, 0) != 0x00010000 or read(u32, head, 12) != 0x5f0f3cf5 or
            read(u32, maxp, 0) != 0x00010000 or read(u32, hhea, 0) != 0x00010000 or
            read(i16, head, 52) != 0 or read(i16, hhea, 32) != 0) return error.InvalidFont;
        const units_per_em = read(u16, head, 18);
        const loc_format = read(u16, head, 50);
        if (units_per_em < 16 or units_per_em > 16384 or loc_format > 1) return error.InvalidFont;
        const glyphs = read(u16, maxp, 4);
        const h_count = read(u16, hhea, 34);
        if (h_count == 0 or h_count > glyphs) return error.InvalidFont;
        const hmtx = tables.hmtx orelse return error.MissingTable;
        if (hmtx.len < @as(usize, h_count) * 4 + @as(usize, glyphs - h_count) * 2) return error.InvalidFont;

        const font: Font = .{
            .units_per_em = units_per_em,
            .index_to_loc_format = @intCast(loc_format),
            .bbox = box(head, 36),
            .num_glyphs = glyphs,
            .ascent = read(i16, hhea, 4),
            .descent = read(i16, hhea, 6),
            .line_gap = read(i16, hhea, 8),
            .number_of_h_metrics = h_count,
            .hmtx = hmtx,
            .cmap = try Cmap.parse(tables.cmap orelse return error.MissingTable, glyphs),
            .loca = tables.loca orelse return error.MissingTable,
            .glyf = tables.glyf orelse return error.MissingTable,
            .kern = try parseKern(tables.kern orelse &.{}, glyphs),
        };
        const offsets = @as(usize, glyphs) + 1;
        if (font.loca.len < offsets * (if (loc_format == 0) @as(usize, 2) else 4)) return error.InvalidFont;
        var previous: usize = 0;
        for (0..offsets) |i| {
            const offset = font.glyphOffset(i);
            if (offset > font.glyf.len or offset < previous) return error.InvalidFont;
            if (i != 0 and offset != previous and offset - previous < 10) return error.InvalidFont;
            previous = offset;
        }
        return font;
    }

    /// Returns glyph 0 (.notdef) for unmapped codepoints.
    pub fn glyphIndex(self: *const Font, codepoint: u21) u16 {
        if (!std.unicode.utf8ValidCodepoint(codepoint)) return 0;
        return self.cmap.lookup(codepoint);
    }

    /// Font units, including the repeated advance of the final long metric.
    /// An out-of-range glyph ID uses the metrics for glyph 0.
    pub fn hMetrics(self: *const Font, glyph_id: u16) HMetrics {
        const gid = if (glyph_id < self.num_glyphs) glyph_id else 0;
        const n: usize = self.number_of_h_metrics;
        const advance_offset = @min(n - 1, gid) * 4;
        const bearing_offset = if (gid < n) advance_offset + 2 else n * 4 + (@as(usize, gid) - n) * 2;
        return .{
            .advance_width = read(u16, self.hmtx, advance_offset),
            .left_side_bearing = read(i16, self.hmtx, bearing_offset),
        };
    }

    /// Horizontal legacy kern adjustment in font units.
    pub fn kerning(self: *const Font, left_gid: u16, right_gid: u16) i16 {
        var subs = self.kern;
        const key = (@as(u32, left_gid) << 16) | right_gid;
        var value: i32 = 0;
        while (subs.len != 0) {
            const len = read(u16, subs, 2);
            const coverage = read(u16, subs, 4);
            if (horizontalKern(coverage)) {
                if (kernPair(subs[6..len], key)) |adjustment| {
                    if (coverage & 8 != 0) value = adjustment else value += adjustment;
                }
            }
            subs = subs[len..];
        }
        return @intCast(std.math.clamp(value, std.math.minInt(i16), std.math.maxInt(i16)));
    }

    /// Pixel metrics. Descent is signed (normally negative).
    pub fn vMetrics(self: *const Font, size_px: f32) VMetrics {
        const scale = size_px / @as(f32, @floatFromInt(self.units_per_em));
        const ascent = @as(f32, @floatFromInt(self.ascent)) * scale;
        const descent = @as(f32, @floatFromInt(self.descent)) * scale;
        const line_gap = @as(f32, @floatFromInt(self.line_gap)) * scale;
        return .{ .ascent = ascent, .descent = descent, .line_gap = line_gap, .line_height = ascent - descent + line_gap };
    }

    /// Decode unhinted outlines in font units (Y up), including composite
    /// placement. Results borrow caller scratch; on error scratch may be dirty.
    pub fn outline(self: *const Font, glyph_id: u16, scratch_points: []Point, scratch_contours: []usize) FontError!Outline {
        var decoder: Decoder = .{ .font = self, .points = scratch_points, .ends = scratch_contours };
        const bbox = try decoder.appendGlyph(glyph_id, 0);
        return .{ .points = scratch_points[0..decoder.n_points], .contour_ends = scratch_contours[0..decoder.n_ends], .bbox = bbox };
    }

    fn glyphOffset(self: *const Font, index: usize) usize {
        return if (self.index_to_loc_format == 0)
            @as(usize, read(u16, self.loca, index * 2)) * 2
        else
            read(u32, self.loca, index * 4);
    }
};

const Cmap = struct {
    format: enum { bmp, full },
    data: []const u8,
    count: usize,

    fn parse(data: []const u8, glyphs: u16) FontError!Cmap {
        if (data.len < 4 or read(u16, data, 0) != 0) return error.InvalidFont;
        const n = read(u16, data, 2);
        const records = try slice(data, 4, @as(usize, n) * 8);
        var rank: u8 = 0;
        var best: []const u8 = &.{};
        for (0..n) |i| {
            const rec = records[i * 8 ..][0..8];
            const platform = read(u16, rec, 0);
            const encoding = read(u16, rec, 2);
            const offset = read(u32, rec, 4);
            if (offset < 4 + records.len) return error.InvalidFont;
            const format = read(u16, try slice(data, offset, 2), 0);
            const preference: u8 = if (platform == 3 and encoding == 10) 3 else if (platform == 3 and encoding == 1) 2 else if (platform == 0) 1 else 0;
            if (preference == 0) continue;
            // A full Unicode cmap takes precedence over a BMP-only cmap.
            const score = switch (format) {
                4 => preference,
                12 => 4 + preference,
                else => continue,
            };
            if (score > rank) {
                rank = score;
                best = data[offset..];
            }
        }
        return switch (rank) {
            0 => error.UnsupportedCmap,
            1...3 => parse4(best, glyphs),
            else => parse12(best, glyphs),
        };
    }

    fn parse4(bytes: []const u8, glyphs: u16) FontError!Cmap {
        if (bytes.len < 16) return error.InvalidFont;
        const data = try slice(bytes, 0, read(u16, bytes, 2));
        const count2 = read(u16, bytes, 6);
        const n: usize = count2 / 2;
        const array_start = 16 + 8 * n;
        if (n == 0 or count2 % 2 != 0 or array_start > data.len) return error.InvalidFont;
        var prev: u16 = 0;
        for (0..n) |i| {
            const end = read(u16, data, 14 + 2 * i);
            const start = read(u16, data, 16 + 2 * (n + i));
            if (start > end or (i != 0 and start <= prev)) return error.InvalidFont;
            prev = end;
            const id_delta = read(u16, data, 16 + 2 * (2 * n + i));
            const range_word = 16 + 2 * (3 * n + i);
            const range = read(u16, data, range_word);
            const span = @as(usize, end) - start;
            if (range == 0) {
                if (@as(usize, start +% id_delta) + span >= glyphs) return error.InvalidFont;
            } else {
                const base = range_word + range;
                if (range % 2 != 0 or base < array_start) return error.InvalidFont;
                const ids = try slice(data, base, (span + 1) * 2);
                for (0..span + 1) |j| {
                    const id = read(u16, ids, j * 2);
                    if (id != 0 and id +% id_delta >= glyphs) return error.InvalidFont;
                }
            }
        }
        if (prev != 0xffff) return error.InvalidFont;
        return .{ .format = .bmp, .data = data, .count = n };
    }

    fn parse12(bytes: []const u8, glyphs: u16) FontError!Cmap {
        if (bytes.len < 16) return error.InvalidFont;
        const data = try slice(bytes, 0, read(u32, bytes, 4));
        const n = read(u32, bytes, 12);
        if (data.len < 16 or n > (data.len - 16) / 12) return error.InvalidFont;
        var prev: u32 = 0;
        for (0..n) |i| {
            const group = data[16 + i * 12 ..][0..12];
            const start = read(u32, group, 0);
            const end = read(u32, group, 4);
            const first_id = read(u32, group, 8);
            if (start > end or end > 0x10ffff or (i != 0 and start <= prev)) return error.InvalidFont;
            if (@as(u64, first_id) + (end - start) >= glyphs) return error.InvalidFont;
            prev = end;
        }
        return .{ .format = .full, .data = data, .count = n };
    }

    fn lookup(self: Cmap, cp: u21) u16 {
        const data = self.data;
        const n = self.count;
        const bmp = self.format == .bmp;
        if (bmp and cp > 0xffff) return 0;
        var lo: usize = 0;
        var hi = n;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const end: u32 = if (bmp) read(u16, data, 14 + 2 * mid) else read(u32, data, 20 + mid * 12);
            if (end < cp) lo = mid + 1 else hi = mid;
        }
        if (lo == n) return 0;
        if (!bmp) {
            const start = read(u32, data, 16 + lo * 12);
            if (cp < start) return 0;
            return @intCast(read(u32, data, 24 + lo * 12) + (@as(u32, cp) - start));
        }
        const start = read(u16, data, 16 + 2 * (n + lo));
        if (cp < start) return 0;
        const id_delta = read(u16, data, 16 + 2 * (2 * n + lo));
        const range_word = 16 + 2 * (3 * n + lo);
        const range = read(u16, data, range_word);
        if (range == 0) return @as(u16, @intCast(cp)) +% id_delta;
        const id = read(u16, data, range_word + range + 2 * (@as(usize, cp) - start));
        return if (id == 0) 0 else id +% id_delta;
    }
};

// OpenType kern v0: horizontal format 0, excluding minimum and cross-stream pairs.
fn horizontalKern(coverage: u16) bool {
    return coverage & 0xff07 == 1;
}

fn parseKern(bytes: []const u8, glyphs: u16) FontError![]const u8 {
    if (bytes.len == 0) return &.{};
    if (bytes.len < 4) return error.InvalidFont;
    if (read(u16, bytes, 0) != 0) return &.{};
    var subs = bytes[4..];
    for (0..read(u16, bytes, 2)) |_| {
        if (subs.len < 6) return error.InvalidFont;
        const len = read(u16, subs, 2);
        if (len < 6 or len > subs.len) return error.InvalidFont;
        if (horizontalKern(read(u16, subs, 4))) {
            if (len < 14) return error.InvalidFont;
            const n = read(u16, subs, 6);
            if (@as(usize, n) * 6 > len - 14) return error.InvalidFont;
            var prev: u32 = 0;
            for (0..n) |i| {
                const key = read(u32, subs, 14 + i * 6);
                if ((i != 0 and key <= prev) or key >> 16 >= glyphs or key & 0xffff >= glyphs) return error.InvalidFont;
                prev = key;
            }
        }
        subs = subs[len..];
    }
    return bytes[4 .. bytes.len - subs.len];
}

fn kernPair(sub: []const u8, key: u32) ?i16 {
    var lo: usize = 0;
    var hi: usize = read(u16, sub, 0);
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const offset = 8 + 6 * mid;
        const found = read(u32, sub, offset);
        if (found == key) return read(i16, sub, offset + 4);
        if (found < key) lo = mid + 1 else hi = mid;
    }
    return null;
}

const Cursor = struct {
    rest: []const u8,

    fn take(self: *Cursor, n: usize) FontError![]const u8 {
        if (n > self.rest.len) return error.InvalidGlyph;
        const bytes = self.rest[0..n];
        self.rest = self.rest[n..];
        return bytes;
    }

    fn int(self: *Cursor, comptime T: type) FontError!T {
        return read(T, try self.take(@sizeOf(T)), 0);
    }

    fn skipInstructions(self: *Cursor) FontError!void {
        const len = try self.int(u16);
        _ = try self.take(len);
    }
};

const FlagRun = struct {
    flag: u8,
    count: usize,

    fn next(cursor: *Cursor, remaining: usize) FontError!FlagRun {
        const flag = try cursor.int(u8);
        const count = if (flag & 8 != 0) 1 + @as(usize, try cursor.int(u8)) else 1;
        if (count > remaining) return error.InvalidGlyph;
        return .{ .flag = flag, .count = count };
    }
};

fn deltaSize(flag: u8) usize {
    // X flags: bit 1 = short magnitude, bit 4 = positive or unchanged.
    return if (flag & 2 != 0) 1 else if (flag & 16 != 0) 0 else 2;
}

fn delta(cursor: *Cursor, flag: u8) FontError!i32 {
    return switch (deltaSize(flag)) {
        0 => 0,
        1 => blk: {
            const magnitude: i32 = try cursor.int(u8);
            break :blk if (flag & 16 != 0) magnitude else -magnitude;
        },
        else => try cursor.int(i16),
    };
}

const Decoder = struct {
    font: *const Font,
    points: []Point,
    ends: []usize,
    n_points: usize = 0,
    n_ends: usize = 0,
    // Also bound total work for composite trees that add few (or no) points.
    visits_left: usize = 65536,

    fn appendGlyph(self: *Decoder, gid: u16, depth: u8) FontError!BBox {
        if (gid >= self.font.num_glyphs) return if (depth == 0) error.InvalidGlyphIndex else error.InvalidGlyph;
        if (self.visits_left == 0) return error.CompositeLimit;
        self.visits_left -= 1;
        const data = self.font.glyf[self.font.glyphOffset(gid)..self.font.glyphOffset(@as(usize, gid) + 1)];
        if (data.len == 0) return .{};
        const count = read(i16, data, 0); // loca validation guarantees the 10-byte header.
        var cursor: Cursor = .{ .rest = data[10..] };
        if (count >= 0) {
            try self.simple(&cursor, @intCast(count));
        } else {
            if (depth >= 8) return error.CompositeLimit;
            try self.compound(&cursor, depth);
        }
        return box(data, 2);
    }

    fn simple(self: *Decoder, cursor: *Cursor, contours: usize) FontError!void {
        if (contours == 0 and cursor.rest.len == 0) return;
        const ends = try cursor.take(contours * 2);
        try cursor.skipInstructions();
        if (contours > self.ends.len - self.n_ends) return error.ScratchTooSmall;
        var count: usize = 0;
        for (0..contours) |i| {
            const end = 1 + @as(usize, read(u16, ends, i * 2));
            if (end <= count) return error.InvalidGlyph;
            if (end > self.points.len - self.n_points) return error.ScratchTooSmall;
            count = end;
            self.ends[self.n_ends + i] = self.n_points + end;
        }

        // Flags are shared by separate X and Y streams. Count the bytes first
        // rather than allocating an expanded flag array (Y flag bits are +1).
        var flags = cursor.*;
        var remaining = count;
        var x_bytes: usize = 0;
        var y_bytes: usize = 0;
        while (remaining != 0) {
            const run = try FlagRun.next(cursor, remaining);
            x_bytes += run.count * deltaSize(run.flag);
            y_bytes += run.count * deltaSize(run.flag >> 1);
            remaining -= run.count;
        }
        var xs: Cursor = .{ .rest = try cursor.take(x_bytes) };
        var ys: Cursor = .{ .rest = try cursor.take(y_bytes) };
        var x: i32 = 0;
        var y: i32 = 0;
        remaining = count;
        while (remaining != 0) {
            const run = try FlagRun.next(&flags, remaining);
            for (0..run.count) |_| {
                x += try delta(&xs, run.flag);
                y += try delta(&ys, run.flag >> 1);
                if (x < -32768 or x > 32767 or y < -32768 or y > 32767) return error.InvalidGlyph;
                self.points[self.n_points] = .{ .x = @floatFromInt(x), .y = @floatFromInt(y), .on_curve = run.flag & 1 != 0 };
                self.n_points += 1;
            }
            remaining -= run.count;
        }
        self.n_ends += contours;
    }

    fn compound(self: *Decoder, cursor: *Cursor, depth: u8) FontError!void {
        const parent_start = self.n_points;
        var has_instructions = false;
        while (true) {
            const flags = try cursor.int(u16);
            const child = try cursor.int(u16);
            const xy = flags & 2 != 0;
            const words = flags & 1 != 0;
            const arg1 = try componentArg(cursor, words, xy);
            const arg2 = try componentArg(cursor, words, xy);
            const matrix = try Matrix.parse(cursor, flags);
            const child_start = self.n_points;
            _ = try self.appendGlyph(child, depth + 1);

            var offset: XY = .{ @floatFromInt(arg1), @floatFromInt(arg2) };
            if (!xy) {
                const p: usize = @intCast(arg1);
                const c: usize = @intCast(arg2);
                if (p >= child_start - parent_start or c >= self.n_points - child_start) return error.InvalidGlyph;
                offset = coords(self.points[parent_start + p]) - matrix.apply(coords(self.points[child_start + c]));
            } else if (flags & 0x0800 != 0) {
                offset = matrix.apply(offset);
            }
            for (self.points[child_start..self.n_points]) |*point| {
                const pos = matrix.apply(coords(point.*)) + offset;
                point.x = pos[0];
                point.y = pos[1];
            }
            has_instructions = has_instructions or flags & 0x0100 != 0;
            if (flags & 0x0020 == 0) break;
        }
        if (has_instructions) try cursor.skipInstructions();
    }
};

fn componentArg(cursor: *Cursor, words: bool, signed: bool) FontError!i32 {
    if (words) return if (signed) try cursor.int(i16) else try cursor.int(u16);
    return if (signed) try cursor.int(i8) else try cursor.int(u8);
}

const XY = @Vector(2, f64);

fn coords(point: Point) XY {
    return .{ point.x, point.y };
}

const Matrix = struct {
    xx: f64 = 1,
    yx: f64 = 0,
    xy: f64 = 0,
    yy: f64 = 1,

    fn f2dot14(cursor: *Cursor) FontError!f64 {
        return @as(f64, @floatFromInt(try cursor.int(i16))) / 16384.0;
    }

    fn parse(cursor: *Cursor, flags: u16) FontError!Matrix {
        // Neither offset flag means unscaled, the OpenType default.
        if (flags & 0x1800 == 0x1800) return error.InvalidGlyph;
        return switch (flags & 0x00c8) {
            0 => .{},
            0x08 => blk: {
                const scale = try f2dot14(cursor);
                break :blk .{ .xx = scale, .yy = scale };
            },
            0x40 => .{ .xx = try f2dot14(cursor), .yy = try f2dot14(cursor) },
            0x80 => .{ .xx = try f2dot14(cursor), .yx = try f2dot14(cursor), .xy = try f2dot14(cursor), .yy = try f2dot14(cursor) },
            else => error.InvalidGlyph,
        };
    }

    fn apply(self: Matrix, p: XY) XY {
        return .{ self.xx * p[0] + self.xy * p[1], self.yx * p[0] + self.yy * p[1] };
    }
};
