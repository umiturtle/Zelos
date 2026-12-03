//! Single-line flex sizing and positioning, independent of traversal/storage.
const std = @import("std");
const scene = @import("zelos_scene");
const types = @import("types.zig");

const Size = struct { w: f64, h: f64 };
const Box = struct {
    x: f64,
    y: f64,
    size: Size,

    fn toRect(self: Box) scene.Rect {
        return .init(@floatCast(self.x), @floatCast(self.y), @floatCast(self.size.w), @floatCast(self.size.h));
    }
};

const Insets = struct {
    left: f64,
    top: f64,
    right: f64,
    bottom: f64,

    fn resolve(edges: types.Edges, width: f64, floor: f64) Insets {
        return .{
            .left = @max(floor, edges.left.resolve(width) orelse 0),
            .top = @max(floor, edges.top.resolve(width) orelse 0),
            .right = @max(floor, edges.right.resolve(width) orelse 0),
            .bottom = @max(floor, edges.bottom.resolve(width) orelse 0),
        };
    }

    fn size(self: Insets) Size {
        return .{ .w = self.left + self.right, .h = self.top + self.bottom };
    }
};

const Limits = struct {
    min: f64,
    max: f64,

    fn init(min: types.Length, max: types.Length, available: f64, padding: f64) Limits {
        const lower = @max(padding, min.resolve(available) orelse 0);
        return .{ .min = lower, .max = @max(lower, max.resolve(available) orelse std.math.inf(f64)) };
    }

    fn clamp(self: Limits, value: f64) f64 {
        return @min(self.max, @max(self.min, value));
    }
};

const Measured = struct {
    w: ?f64,
    h: ?f64,
    w_limits: Limits,
    h_limits: Limits,
    margin: Insets,

    fn init(style: types.Style, available: Size) Measured {
        const padding = Insets.resolve(style.padding, available.w, 0).size();
        return .{
            .w = style.width.resolve(available.w),
            .h = style.height.resolve(available.h),
            .w_limits = .init(style.min_width, style.max_width, available.w, padding.w),
            .h_limits = .init(style.min_height, style.max_height, available.h, padding.h),
            .margin = .resolve(style.margin, available.w, -std.math.inf(f64)),
        };
    }
};

pub fn rootRect(style: types.Style, viewport: scene.Rect) scene.Rect {
    const available: Size = .{ .w = @max(0, viewport.w), .h = @max(0, viewport.h) };
    const m = Measured.init(style, available);
    return (Box{
        .x = @as(f64, viewport.x) + m.margin.left,
        .y = @as(f64, viewport.y) + m.margin.top,
        .size = .{
            .w = m.w_limits.clamp(m.w orelse available.w - m.margin.size().w),
            .h = m.h_limits.clamp(m.h orelse available.h - m.margin.size().h),
        },
    }).toRect();
}

pub const Item = struct {
    id: scene.NodeId,
    base: f64,
    limits: Limits,
    grow: f64,
    shrink: f64,
    before: f64,
    after: f64,
    cross_offset: f64,
    cross_size: f64,
    main_size: f64 = 0,
    violation: f64 = 0,
    frozen: bool = false,

    fn factor(self: Item, growing: bool) f64 {
        return if (growing) self.grow else self.shrink;
    }

    fn weight(self: Item, growing: bool) f64 {
        return if (growing) self.grow else self.shrink * self.base;
    }
};

pub const Line = struct {
    style: types.Style,
    content: Box,
    cursor: f64 = 0,
    spacing: f64 = 0,

    pub fn init(style: types.Style, rect: scene.Rect, containing_width: f64) Line {
        const padding = Insets.resolve(style.padding, containing_width, 0);
        return .{ .style = style, .content = .{
            .x = @as(f64, rect.x) + padding.left,
            .y = @as(f64, rect.y) + padding.top,
            .size = .{
                .w = @max(0, @as(f64, rect.w) - padding.size().w),
                .h = @max(0, @as(f64, rect.h) - padding.size().h),
            },
        } };
    }

    pub fn contentWidth(self: Line) f64 {
        return self.content.size.w;
    }

    pub fn measure(self: Line, id: scene.NodeId, style: types.Style) Item {
        const row = self.style.direction == .row;
        const m = Measured.init(style, self.content.size);
        const cross = if (row) self.content.size.h else self.content.size.w;
        const cross_before = if (row) m.margin.top else m.margin.left;
        const cross_after = if (row) m.margin.bottom else m.margin.right;
        const cross_available = cross - cross_before - cross_after;
        const requested = (if (row) m.h else m.w) orelse
            if (self.style.align_items == .stretch) cross_available else 0;
        const cross_size = (if (row) m.h_limits else m.w_limits).clamp(requested);
        const leftover = cross_available - cross_size;
        const aligned: f64 = switch (self.style.align_items) {
            .start, .stretch => 0,
            .center => leftover * 0.5,
            .end => leftover,
        };
        const main = if (row) self.content.size.w else self.content.size.h;
        return .{
            .id = id,
            .base = @max(0, style.flex_basis.resolve(main) orelse (if (row) m.w else m.h) orelse 0),
            .limits = if (row) m.w_limits else m.h_limits,
            .grow = @max(0, style.flex_grow),
            .shrink = @max(0, style.flex_shrink),
            .before = if (row) m.margin.left else m.margin.top,
            .after = if (row) m.margin.right else m.margin.bottom,
            .cross_offset = cross_before + aligned,
            .cross_size = cross_size,
        };
    }

    pub fn solve(self: *Line, items: []Item) void {
        if (items.len == 0) return;
        const count: f64 = @floatFromInt(items.len);
        const gap = @max(0, self.style.gap);
        const extent = if (self.style.direction == .row) self.content.size.w else self.content.size.h;
        var budget = extent - gap * (count - 1);
        for (items) |item| budget -= item.before + item.after;
        distribute(items, budget);

        var free = budget;
        for (items) |item| free -= item.main_size;
        self.spacing = gap;
        switch (self.style.justify_content) {
            .start => {},
            .center => self.cursor = free * 0.5,
            .end => self.cursor = free,
            .space_between => {
                if (items.len > 1) self.spacing += @max(0, free) / (count - 1);
            },
            .space_around => {
                // Center a packed line in overflow, avoiding negative gaps.
                self.cursor = if (free < 0) free * 0.5 else free / (2 * count);
                self.spacing += @max(0, free) / count;
            },
        }
    }

    pub fn place(self: *Line, item: Item) scene.Rect {
        const main = self.cursor + item.before;
        self.cursor = main + item.main_size + item.after + self.spacing;
        const cross = item.cross_offset;
        const row = self.style.direction == .row;
        return (Box{
            .x = self.content.x + if (row) main else cross,
            .y = self.content.y + if (row) cross else main,
            .size = if (row) .{ .w = item.main_size, .h = item.cross_size } else .{ .w = item.cross_size, .h = item.main_size },
        }).toRect();
    }
};

fn distribute(items: []Item, budget: f64) void {
    var hypothetical_sum: f64 = 0;
    for (items) |*item| {
        item.main_size = item.limits.clamp(item.base);
        hypothetical_sum += item.main_size;
    }
    const growing = hypothetical_sum < budget;
    var initial_free = budget;
    for (items) |*item| {
        item.frozen = item.factor(growing) == 0 or
            (if (growing) item.base > item.main_size else item.base < item.main_size);
        initial_free -= if (item.frozen) item.main_size else item.base;
    }

    // Freeze the constraints whose violation dominates, then redistribute
    // from the original bases. Freezing both signs can waste available space.
    while (true) {
        var free = budget;
        var total_factor: f64 = 0;
        var total_weight: f64 = 0;
        for (items) |item| {
            free -= if (item.frozen) item.main_size else item.base;
            if (item.frozen) continue;
            total_factor += item.factor(growing);
            total_weight += item.weight(growing);
        }
        if (total_weight == 0) return;
        const fractional = initial_free * total_factor;
        if (total_factor < 1 and @abs(fractional) < @abs(free)) free = fractional;

        var total_violation: f64 = 0;
        for (items) |*item| {
            if (item.frozen) continue;
            const proposed = item.base + free * (item.weight(growing) / total_weight);
            item.main_size = item.limits.clamp(proposed);
            item.violation = item.main_size - proposed;
            total_violation += item.violation;
        }
        if (total_violation == 0) return;
        for (items) |*item| {
            if (item.frozen) continue;
            item.frozen = if (total_violation > 0) item.violation > 0 else item.violation < 0;
        }
    }
}
