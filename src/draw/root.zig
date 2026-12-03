//! zelos_draw: per-frame GPU DrawList, clip stack, and Painter's Algorithm sorting.
const std = @import("std");

pub const draw_list = @import("draw_list.zig");

pub const DrawError = draw_list.DrawError;
pub const AlphaEntry = draw_list.AlphaEntry;
pub const RectDrawSpec = draw_list.RectDrawSpec;
pub const GlyphDrawSpec = draw_list.GlyphDrawSpec;
pub const DrawList = draw_list.DrawList;
pub const unbounded_clip = draw_list.unbounded_clip;
pub const clipFromSceneRect = draw_list.clipFromSceneRect;
pub const intersectClip = draw_list.intersectClip;
pub const packRadii = draw_list.packRadii;
pub const packBorderShadowLayer = draw_list.packBorderShadowLayer;

test {
    std.testing.refAllDecls(@This());
}
