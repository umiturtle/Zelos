//! Authored layout styles. Sizes refer to the padding-inclusive box, and
//! margins are outside it. Lengths are finite; percentages use 0–100 for
//! 0–100% (values outside that range are allowed).

pub const FlexDirection = enum { row, column };
pub const JustifyContent = enum { start, center, end, space_between, space_around };
pub const AlignItems = enum { stretch, start, center, end };

pub const Length = union(enum) {
    auto,
    px: f32,
    percent: f32,

    pub fn resolve(self: Length, reference: f64) ?f64 {
        return switch (self) {
            .auto => null,
            .px => |value| value,
            .percent => |value| @as(f64, value) * 0.01 * reference,
        };
    }
};

/// Edge percentages on either axis resolve against the containing content
/// width. Auto edges are zero; negative margins are allowed, padding is not.
pub const Edges = struct {
    left: Length = .auto,
    top: Length = .auto,
    right: Length = .auto,
    bottom: Length = .auto,

    pub fn all(value: Length) Edges {
        return .{ .left = value, .top = value, .right = value, .bottom = value };
    }
};

pub const Style = struct {
    direction: FlexDirection = .row,
    justify_content: JustifyContent = .start,
    align_items: AlignItems = .stretch,
    width: Length = .auto,
    height: Length = .auto,
    min_width: Length = .auto,
    max_width: Length = .auto,
    min_height: Length = .auto,
    max_height: Length = .auto,
    padding: Edges = .{},
    margin: Edges = .{},
    gap: f32 = 0,
    flex_grow: f32 = 0,
    flex_shrink: f32 = 1,
    flex_basis: Length = .auto,

    pub const default: Style = .{};
};
