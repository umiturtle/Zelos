//! zelos_text: shelf-based R8 glyph atlas and zero-alloc steady-state glyph cache.
const std = @import("std");

pub const glyph_cache = @import("glyph_cache.zig");

pub const TextError = glyph_cache.TextError;
pub const AtlasSize = glyph_cache.AtlasSize;
pub const GlyphKey = glyph_cache.GlyphKey;
pub const GlyphMetrics = glyph_cache.GlyphMetrics;
pub const GlyphEntry = glyph_cache.GlyphEntry;
pub const DirtyRect = glyph_cache.DirtyRect;
pub const GlyphCache = glyph_cache.GlyphCache;

test {
    std.testing.refAllDecls(@This());
}
