//! Unhinted R8 glyph masks and single-line, left-to-right UTF-8 layout.
const std = @import("std");
const ttf = @import("ttf.zig");
const atlas = @import("glyph_cache.zig");

/// Reusable, fixed-capacity working memory. Size once for the desired fonts
/// and pixel sizes. Rasterization itself never allocates; a larger glyph than
/// the supplied scratch can hold returns `error.ScratchTooSmall`.
pub const RasterScratch = struct {
    allocator: std.mem.Allocator,
    points: []ttf.Point,
    contours: []usize,
    edges: []Edge,
    crossings: []Crossing,
    pixels: []u8,

    pub const Limits = struct {
        points: usize = 4096,
        contours: usize = 512,
        edges: usize = 8192,
        pixels: usize = 512 * 512,
    };

    pub fn init(allocator: std.mem.Allocator, limits: Limits) !RasterScratch {
        const points = try allocator.alloc(ttf.Point, limits.points);
        errdefer allocator.free(points);
        const contours = try allocator.alloc(usize, limits.contours);
        errdefer allocator.free(contours);
        const edges = try allocator.alloc(Edge, limits.edges);
        errdefer allocator.free(edges);
        const crossings = try allocator.alloc(Crossing, limits.edges);
        errdefer allocator.free(crossings);
        const pixels = try allocator.alloc(u8, limits.pixels);
        return .{ .allocator = allocator, .points = points, .contours = contours, .edges = edges, .crossings = crossings, .pixels = pixels };
    }

    pub fn deinit(self: *RasterScratch) void {
        self.allocator.free(self.pixels);
        self.allocator.free(self.crossings);
        self.allocator.free(self.edges);
        self.allocator.free(self.contours);
        self.allocator.free(self.points);
        self.* = undefined;
    }
};

pub const RasterizedGlyph = struct {
    metrics: atlas.GlyphMetrics,
    /// Tightly packed R8 rows from top to bottom, valid until scratch reuse.
    pixels: []const u8,
};

pub const RasterError = ttf.FontError || error{GlyphTooLarge};

/// Rasterize without TrueType hinting. Bearings are pixel offsets from the
/// glyph origin (bearing_y is up from the baseline).
pub fn rasterize(font: *const ttf.Font, glyph_id: u16, size_px_q6: u16, scratch: *RasterScratch) RasterError!RasterizedGlyph {
    if (glyph_id >= font.num_glyphs) return error.InvalidGlyphIndex;
    const h = font.hMetrics(glyph_id);
    const scale = Scale.init(font, size_px_q6);
    var metrics: atlas.GlyphMetrics = .{ .advance_x = scale.pixels(@floatFromInt(h.advance_width)) };
    if (size_px_q6 == 0) return .{ .metrics = metrics, .pixels = &.{} };

    const outline = try font.outline(glyph_id, scratch.points, scratch.contours);
    var path: Path = .{
        .scale = scale,
        // TrueType's horizontal origin (left phantom point) is xMin - lsb.
        .shift_x = @floatFromInt(@as(i32, h.left_side_bearing) - outline.bbox.x_min),
        .edges = scratch.edges,
    };
    var start: usize = 0;
    for (outline.contour_ends) |end| {
        try path.contour(outline.points[start..end]);
        start = end;
    }
    if (path.edge_count == 0 or path.low[0] >= path.high[0] or path.low[1] >= path.high[1])
        return .{ .metrics = metrics, .pixels = &.{} };

    const left = @floor(path.low[0]);
    const lower = @floor(path.low[1]);
    const right = @ceil(path.high[0]);
    const top = @ceil(path.high[1]);
    if (!fitsBearing(left) or !fitsBearing(top) or
        right - left > std.math.maxInt(u16) or top - lower > std.math.maxInt(u16)) return error.GlyphTooLarge;
    metrics.bearing_x = @intFromFloat(left);
    metrics.bearing_y = @intFromFloat(top);
    metrics.width = @intFromFloat(right - left);
    metrics.height = @intFromFloat(top - lower);
    const len = @as(usize, metrics.width) * @as(usize, metrics.height);
    if (len > scratch.pixels.len) return error.ScratchTooSmall;
    const pixels = scratch.pixels[0..len];
    coverage(path.edges[0..path.edge_count], scratch.crossings, pixels, metrics.width, left, top);
    return .{ .metrics = metrics, .pixels = pixels };
}

fn fitsBearing(n: f64) bool {
    return n >= std.math.minInt(i16) and n <= std.math.maxInt(i16);
}

/// Cache hits bypass font decoding and scratch entirely. On a miss the cache
/// can grow its map/shelves unless pre-sized via `GlyphCache.ensureCapacity`.
/// Use a distinct `font_id` for each face in a cache (or clear before reuse).
pub fn rasterizeIntoCache(
    font: *const ttf.Font,
    cache: *atlas.GlyphCache,
    font_id: u16,
    codepoint: u21,
    size_px_q6: u16,
    scratch: *RasterScratch,
) !atlas.GlyphEntry {
    const key: atlas.GlyphKey = .{ .font_id = font_id, .codepoint = codepoint, .size_px_q6 = size_px_q6 };
    return cache.get(key) orelse try cacheMiss(font, cache, key, font.glyphIndex(codepoint), scratch);
}

fn cacheMiss(font: *const ttf.Font, cache: *atlas.GlyphCache, key: atlas.GlyphKey, gid: u16, scratch: *RasterScratch) !atlas.GlyphEntry {
    const glyph = try rasterize(font, gid, key.size_px_q6, scratch);
    return cache.insertBitmap(cache.allocator, key, glyph.metrics, glyph.pixels);
}

const Scale = struct {
    q6: f64,
    em_q6: f64,

    fn init(font: *const ttf.Font, size_px_q6: u16) Scale {
        return .{ .q6 = @floatFromInt(size_px_q6), .em_q6 = @floatFromInt(@as(u32, font.units_per_em) * 64) };
    }

    fn pixels(self: Scale, units: f64) f32 {
        return @floatCast(units * self.q6 / self.em_q6);
    }
};

const XY = @Vector(2, f64);
const half: XY = @splat(0.5);
const Edge = struct { low: XY, high: XY, winding: i8 };
const Crossing = struct {
    sample: usize,
    winding: i8,

    fn lessThan(_: void, a: Crossing, b: Crossing) bool {
        return a.sample < b.sample;
    }
};

const Path = struct {
    scale: Scale,
    shift_x: f64,
    low: XY = @splat(std.math.inf(f64)),
    high: XY = @splat(-std.math.inf(f64)),
    edges: []Edge,
    edge_count: usize = 0,

    const Error = error{ScratchTooSmall};

    fn position(self: *const Path, point: ttf.Point) XY {
        const p: XY = .{ point.x + self.shift_x, point.y };
        return p * @as(XY, @splat(self.scale.q6)) / @as(XY, @splat(self.scale.em_q6));
    }

    fn contour(self: *Path, points: []const ttf.Point) Error!void {
        const first = points[0];
        const last = points[points.len - 1];
        const origin = if (first.on_curve) self.position(first) else if (last.on_curve) self.position(last) else (self.position(first) + self.position(last)) * half;
        const rest = if (first.on_curve) points[1..] else if (last.on_curve) points[0 .. points.len - 1] else points;
        self.include(origin);
        var previous = origin;
        var control: ?XY = null;
        for (rest) |point| {
            const p = self.position(point);
            if (point.on_curve) {
                try self.segment(previous, control, p);
                previous = p;
                control = null;
            } else {
                if (control) |c| {
                    const midpoint = (c + p) * half;
                    try self.segment(previous, c, midpoint);
                    previous = midpoint;
                }
                control = p;
            }
        }
        try self.segment(previous, control, origin);
    }

    fn include(self: *Path, p: XY) void {
        self.low = @min(self.low, p);
        self.high = @max(self.high, p);
    }

    fn segment(self: *Path, a: XY, control: ?XY, b: XY) Error!void {
        self.include(b);
        const c = control orelse return self.line(a, b);
        // Bound the curve at its actual extrema, not at the control point
        // or the approximate polyline's vertices.
        inline for (0..2) |axis| {
            const d = (a[axis] - c[axis]) + (b[axis] - c[axis]);
            if (d != 0) {
                const t = (a[axis] - c[axis]) / d;
                if (t > 0 and t < 1) {
                    const u = 1 - t;
                    const p = u * (u * a[axis] + t * c[axis]) + t * (u * c[axis] + t * b[axis]);
                    self.low[axis] = @min(self.low[axis], p);
                    self.high[axis] = @max(self.high[axis], p);
                }
            }
        }
        try self.flatten(a, c, b, 0);
    }

    fn flatten(self: *Path, a: XY, c: XY, b: XY, depth: u8) Error!void {
        // The maximum chord error per axis is half the midpoint-control
        // difference. Subdivide to 1/16 px, also bounding recursion.
        if (depth == 16 or @reduce(.Max, @abs((a + b) * half - c)) <= 0.125) return self.line(a, b);
        const ac = (a + c) * half;
        const cb = (c + b) * half;
        const mid = (ac + cb) * half;
        try self.flatten(a, ac, mid, depth + 1);
        try self.flatten(mid, cb, b, depth + 1);
    }

    fn line(self: *Path, a: XY, b: XY) Error!void {
        if (a[1] == b[1]) return;
        if (self.edge_count == self.edges.len) return error.ScratchTooSmall;
        self.edges[self.edge_count] = if (a[1] < b[1])
            .{ .low = a, .high = b, .winding = 1 }
        else
            .{ .low = b, .high = a, .winding = -1 };
        self.edge_count += 1;
    }
};

const samples = 4;
const samples_f: f64 = @floatFromInt(samples);

fn coverage(edges: []const Edge, crossings: []Crossing, pixels: []u8, width: usize, left: f64, top: f64) void {
    @memset(pixels, 0);
    for (0..pixels.len / width) |row_index| {
        const row = pixels[row_index * width ..][0..width];
        for (0..samples) |sub| {
            const y = top - @as(f64, @floatFromInt(row_index * samples + sub)) / samples_f - 0.5 / samples_f;
            var count: usize = 0;
            for (edges) |edge| {
                // Half-open Y intervals count a shared vertex only once.
                if (y < edge.low[1] or y >= edge.high[1]) continue;
                const t = (y - edge.low[1]) / (edge.high[1] - edge.low[1]);
                const x = edge.low[0] + (edge.high[0] - edge.low[0]) * t;
                // First sample center at or to the right of the crossing.
                const sample = @ceil((x - left) * samples - 0.5);
                crossings[count] = .{
                    .sample = @intFromFloat(std.math.clamp(sample, 0, @as(f64, @floatFromInt(width * samples)))),
                    .winding = edge.winding,
                };
                count += 1;
            }
            const hits = crossings[0..count];
            std.mem.sortUnstable(Crossing, hits, {}, Crossing.lessThan);
            var winding: i64 = 0;
            var previous: usize = 0;
            for (hits) |hit| {
                if (winding != 0) addSpan(row, previous, hit.sample);
                winding += hit.winding;
                previous = hit.sample;
            }
        }
        for (row) |*pixel| pixel.* = @intCast((@as(u16, pixel.*) * 255 + samples * samples / 2) / (samples * samples));
    }
}

fn addSpan(row: []u8, start: usize, end: usize) void {
    if (start == end) return;
    for (start / samples..(end + samples - 1) / samples) |col| {
        const lo = @max(start, col * samples);
        const hi = @min(end, (col + 1) * samples);
        row[col] += @intCast(hi - lo);
    }
}

pub const TextMeasurement = struct {
    /// Advance of the run, including kerning and whitespace (not ink width).
    width: f32,
    ascent: f32,
    descent: f32,
    line_height: f32,
};

pub const PositionedGlyph = struct {
    glyph_id: u16,
    codepoint: u21,
    byte_offset: usize,
    /// Glyph origin relative to the start/baseline of the run, before bearings.
    x: f32,
    y: f32 = 0,
    entry: atlas.GlyphEntry,
};

/// Measure one left-to-right line with legacy horizontal kerning. No atlas or
/// scratch needed. Invalid UTF-8 is rejected; unmapped scalars use .notdef.
pub fn measureText(font: *const ttf.Font, utf8: []const u8, size_px_q6: u16) error{InvalidUtf8}!TextMeasurement {
    if (!std.unicode.utf8ValidateSlice(utf8)) return error.InvalidUtf8;
    var run = Run.init(font, utf8, size_px_q6);
    while (run.next() != null) {}
    const v = font.vMetrics(@as(f32, @floatFromInt(size_px_q6)) / 64.0);
    return .{ .width = run.scale.pixels(run.pen), .ascent = v.ascent, .descent = v.descent, .line_height = v.line_height };
}

/// Map one glyph per UTF-8 scalar (including whitespace), apply legacy kern
/// pairs, and return the written prefix of `out_glyphs`. No bidi, line breaking,
/// ligatures, or GPOS. Invalid UTF-8 and short output leave the cache untouched;
/// later raster/atlas failures can leave earlier glyphs cached.
pub fn shapeTextRun(
    font: *const ttf.Font,
    cache: *atlas.GlyphCache,
    font_id: u16,
    utf8: []const u8,
    size_px_q6: u16,
    scratch: *RasterScratch,
    out_glyphs: []PositionedGlyph,
) ![]PositionedGlyph {
    const count = std.unicode.utf8CountCodepoints(utf8) catch return error.InvalidUtf8;
    if (count > out_glyphs.len) return error.OutputTooSmall;
    var run = Run.init(font, utf8, size_px_q6);
    for (out_glyphs[0..count]) |*out| {
        const placement = run.next().?;
        const key: atlas.GlyphKey = .{ .font_id = font_id, .codepoint = placement.codepoint, .size_px_q6 = size_px_q6 };
        out.* = .{
            .glyph_id = placement.gid,
            .codepoint = placement.codepoint,
            .byte_offset = placement.byte_offset,
            .x = placement.x,
            .entry = cache.get(key) orelse try cacheMiss(font, cache, key, placement.gid, scratch),
        };
    }
    return out_glyphs[0..count];
}

const Run = struct {
    font: *const ttf.Font,
    scale: Scale,
    iter: std.unicode.Utf8Iterator,
    previous: ?u16 = null,
    pen: f64 = 0, // Accumulate in font units to avoid per-advance rounding.

    const Placement = struct { codepoint: u21, byte_offset: usize, gid: u16, x: f32 };

    fn init(font: *const ttf.Font, validated: []const u8, size_px_q6: u16) Run {
        return .{ .font = font, .scale = Scale.init(font, size_px_q6), .iter = .{ .bytes = validated, .i = 0 } };
    }

    fn next(self: *Run) ?Placement {
        const byte_offset = self.iter.i;
        const cp = self.iter.nextCodepoint() orelse return null;
        const gid = self.font.glyphIndex(cp);
        if (self.previous) |prev| self.pen += @floatFromInt(self.font.kerning(prev, gid));
        const x = self.scale.pixels(self.pen);
        self.pen += @floatFromInt(self.font.hMetrics(gid).advance_width);
        self.previous = gid;
        return .{ .codepoint = cp, .byte_offset = byte_offset, .gid = gid, .x = x };
    }
};
