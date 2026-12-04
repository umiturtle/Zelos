//! zelos_text: TrueType outlines, UTF-8 layout, and shelf-packed R8 glyphs.
const std = @import("std");

pub const glyph_cache = @import("glyph_cache.zig");
pub const ttf = @import("ttf.zig");
pub const rasterizer = @import("rasterizer.zig");

pub const TextError = glyph_cache.TextError;
pub const AtlasSize = glyph_cache.AtlasSize;
pub const GlyphKey = glyph_cache.GlyphKey;
pub const GlyphMetrics = glyph_cache.GlyphMetrics;
pub const GlyphEntry = glyph_cache.GlyphEntry;
pub const DirtyRect = glyph_cache.DirtyRect;
pub const GlyphCache = glyph_cache.GlyphCache;

pub const Font = ttf.Font;
pub const FontError = ttf.FontError;
pub const BBox = ttf.BBox;
pub const HMetrics = ttf.HMetrics;
pub const VMetrics = ttf.VMetrics;
pub const Outline = ttf.Outline;
pub const Point = ttf.Point;

pub const RasterError = rasterizer.RasterError;
pub const RasterScratch = rasterizer.RasterScratch;
pub const RasterizedGlyph = rasterizer.RasterizedGlyph;
pub const TextMeasurement = rasterizer.TextMeasurement;
pub const PositionedGlyph = rasterizer.PositionedGlyph;
pub const rasterize = rasterizer.rasterize;
pub const rasterizeIntoCache = rasterizer.rasterizeIntoCache;
pub const measureText = rasterizer.measureText;
pub const shapeTextRun = rasterizer.shapeTextRun;

test {
    std.testing.refAllDecls(@This());
    _ = @import("ttf_test.zig");
}
