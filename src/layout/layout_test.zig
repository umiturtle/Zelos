const std = @import("std");
const agora = @import("agora_core");
const scene = @import("zelos_scene");
const layout = @import("root.zig");
const testing = std.testing;
const Rect = scene.Rect;
const Id = scene.NodeId;

const Fixture = struct {
    tree: scene.SlotTree = .empty,
    engine: layout.Layout = undefined,

    fn init(self: *Fixture, allocator: std.mem.Allocator) !Id {
        self.engine = .init(allocator, &self.tree);
        errdefer self.deinit();
        return self.tree.createNode(allocator, .{});
    }

    fn deinit(self: *Fixture) void {
        const allocator = self.engine.allocator;
        self.engine.deinit();
        self.tree.deinit(allocator);
    }

    fn child(self: *Fixture, parent: Id, style: layout.Style) !Id {
        const id = try self.tree.createNode(self.engine.allocator, .{ .parent = parent });
        try self.engine.setStyle(id, style);
        return id;
    }

    fn compute(self: *Fixture, width: f32, height: f32) !usize {
        return self.engine.computeLayout(.init(0, 0, width, height));
    }

    fn rect(self: *const Fixture, id: Id) Rect {
        return self.tree.get(id).?.rect;
    }

    fn expectRect(self: *const Fixture, id: Id, expected: Rect) !void {
        for (expected.toArray(), self.rect(id).toArray()) |want, got| {
            try testing.expectApproxEqAbs(want, got, 0.0001);
        }
    }
};

test "empty tree is a no-op" {
    var tree: scene.SlotTree = .empty;
    var engine: layout.Layout = .init(testing.failing_allocator, &tree);
    defer engine.deinit();
    try testing.expectEqual(0, try engine.computeLayout(.init(20, 30, 400, 300)));
}

test "row places fixed children in scene order and stretches auto height" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 30 } });
    const b = try f.child(root, .{ .width = .{ .px = 20 }, .height = .{ .px = 10 } });
    try testing.expectEqual(3, try f.engine.computeLayout(.init(4, 7, 100, 80)));
    try f.expectRect(root, .init(4, 7, 100, 80));
    try f.expectRect(a, .init(4, 7, 30, 80));
    try f.expectRect(b, .init(34, 7, 20, 10));
    try testing.expect(f.tree.hitTest(35, 8).?.eql(b));
}

test "nested column and row apply each container's own axes" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    try f.engine.setStyle(root, .{ .direction = .column, .padding = .all(.{ .px = 10 }), .gap = 5 });
    const header = try f.child(root, .{ .height = .{ .px = 20 } });
    const body = try f.child(root, .{ .flex_grow = 1, .padding = .all(.{ .px = 4 }) });
    const left = try f.child(body, .{ .width = .{ .px = 24 } });
    const right = try f.child(body, .{ .flex_grow = 1 });
    _ = try f.compute(120, 100);
    try f.expectRect(header, .init(10, 10, 100, 20));
    try f.expectRect(body, .init(10, 35, 100, 55));
    try f.expectRect(left, .init(14, 39, 24, 47));
    try f.expectRect(right, .init(38, 39, 68, 47));
}

test "percent sizes and basis use content box with gap, padding and signed margins" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    try f.engine.setStyle(root, .{ .gap = 8, .padding = .all(.{ .px = 10 }) });
    const a = try f.child(root, .{
        .width = .{ .percent = 50 },
        .height = .{ .percent = 50 },
        .margin = .{ .left = .{ .percent = 5 }, .top = .{ .px = 4 }, .right = .{ .px = 5 } },
    });
    const b = try f.child(root, .{
        .width = .{ .px = 170 },
        .flex_basis = .{ .percent = 25 },
        .margin = .{ .left = .{ .px = -3 } },
    });
    _ = try f.engine.computeLayout(.init(10, 20, 220, 120));
    try f.expectRect(a, .init(30, 34, 100, 50));
    try f.expectRect(b, .init(140, 30, 50, 100));
}

test "root percentages and margins reference the viewport" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    try f.engine.setStyle(root, .{
        .width = .{ .percent = 80 },
        .max_width = .{ .px = 120 },
        .margin = .{ .left = .{ .percent = 5 }, .top = .{ .px = 10 }, .bottom = .{ .px = 20 } },
    });
    _ = try f.engine.computeLayout(.init(7, 9, 200, 100));
    try f.expectRect(root, .init(17, 19, 120, 70));
}

test "grow redistributes after a max clamp" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 20 }, .max_width = .{ .px = 60 }, .flex_grow = 1 });
    const b = try f.child(root, .{ .width = .{ .px = 20 }, .flex_grow = 1 });
    _ = try f.compute(200, 20);
    try f.expectRect(a, .init(0, 0, 60, 20));
    try f.expectRect(b, .init(60, 0, 140, 20));
}

test "mixed violations leave a nonbinding max unfrozen" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 20 }, .min_width = .{ .px = 70 }, .flex_grow = 1 });
    const b = try f.child(root, .{ .width = .{ .px = 80 }, .max_width = .{ .px = 100 }, .flex_grow = 1 });
    const c = try f.child(root, .{ .width = .{ .px = 20 }, .flex_grow = 1 });
    _ = try f.compute(190, 10);
    try f.expectRect(a, .init(0, 0, 70, 10));
    try f.expectRect(b, .init(70, 0, 90, 10));
    try f.expectRect(c, .init(160, 0, 30, 10));
}

test "shrink uses basis times factor and honors a zero factor" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 80 } });
    const b = try f.child(root, .{ .width = .{ .px = 40 }, .flex_shrink = 2 });
    const c = try f.child(root, .{ .width = .{ .px = 10 }, .flex_shrink = 0 });
    _ = try f.compute(90, 10);
    try f.expectRect(a, .init(0, 0, 60, 10));
    try f.expectRect(b, .init(60, 0, 20, 10));
    try f.expectRect(c, .init(80, 0, 10, 10));
}

test "shrink redistributes after min-height clamp in column" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    try f.engine.setStyle(root, .{ .direction = .column });
    const a = try f.child(root, .{ .height = .{ .px = 80 }, .min_height = .{ .percent = 70 } });
    const b = try f.child(root, .{ .height = .{ .px = 80 } });
    _ = try f.compute(20, 100);
    try f.expectRect(a, .init(0, 0, 20, 70));
    try f.expectRect(b, .init(0, 70, 20, 30));
}

test "fractional grow and shrink can leave some free space unallocated" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 40 }, .flex_grow = 0.5, .flex_shrink = 0.25 });
    _ = try f.compute(100, 10);
    try f.expectRect(a, .init(0, 0, 70, 10));
    _ = try f.compute(20, 10);
    try f.expectRect(a, .init(0, 0, 35, 10));
}

test "justify modes distribute leftover space on top of gap" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 20 } });
    const b = try f.child(root, .{ .width = .{ .px = 30 } });
    const cases = [_]struct { mode: layout.JustifyContent, x: f32, y: f32 }{
        .{ .mode = .start, .x = 0, .y = 30 },
        .{ .mode = .center, .x = 20, .y = 50 },
        .{ .mode = .end, .x = 40, .y = 70 },
        .{ .mode = .space_between, .x = 0, .y = 70 },
        .{ .mode = .space_around, .x = 10, .y = 60 },
    };
    for (cases) |case| {
        try f.engine.setStyle(root, .{ .justify_content = case.mode, .gap = 10 });
        _ = try f.compute(100, 10);
        try f.expectRect(a, .init(case.x, 0, 20, 10));
        try f.expectRect(b, .init(case.y, 0, 30, 10));
    }
}

test "space-between with a single item uses start without dividing by zero" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    try f.engine.setStyle(root, .{ .justify_content = .space_between, .gap = 50 });
    const a = try f.child(root, .{ .width = .{ .px = 20 } });
    _ = try f.compute(100, 10);
    try f.expectRect(a, .init(0, 0, 20, 10));
}

test "cross alignment accounts for margins and min/max before positioning" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{
        .width = .{ .px = 20 },
        .margin = .{ .top = .{ .px = 10 }, .bottom = .{ .px = 20 } },
        .min_height = .{ .px = 30 },
        .max_height = .{ .percent = 50 },
    });
    const cases = [_]struct { mode: layout.AlignItems, y: f32, h: f32 }{
        .{ .mode = .stretch, .y = 10, .h = 50 },
        .{ .mode = .start, .y = 10, .h = 30 },
        .{ .mode = .center, .y = 30, .h = 30 },
        .{ .mode = .end, .y = 50, .h = 30 },
    };
    for (cases) |case| {
        try f.engine.setStyle(root, .{ .align_items = case.mode });
        _ = try f.compute(100, 100);
        try f.expectRect(a, .init(0, case.y, 20, case.h));
    }
}

test "padding floors and minimum sizes win over conflicting maxima" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{
        .width = .{ .px = 2 },
        .padding = .all(.{ .px = 8 }),
        .max_width = .{ .px = 10 },
        .min_height = .{ .px = 20 },
        .max_height = .{ .px = 10 },
    });
    _ = try f.compute(6, 8);
    try f.expectRect(a, .init(0, 0, 16, 20));
}

test "dirty pass skips unaffected subtrees and render dirtiness is independent" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 50 } });
    const b = try f.child(root, .{ .width = .{ .px = 50 }, .padding = .all(.{ .percent = 5 }) });
    const aa = try f.child(a, .{ .width = .{ .px = 10 } });
    _ = try f.child(b, .{ .width = .{ .px = 10 } });
    try testing.expectEqual(5, try f.compute(100, 40));
    try testing.expectEqual(0, try f.compute(100, 40));
    try f.engine.setStyle(aa, .{ .width = .{ .px = 20 } });
    f.tree.clearAllDirty();
    try testing.expectEqual(3, try f.compute(100, 40));
    try f.expectRect(aa, .init(0, 0, 20, 40));
    try testing.expect(f.tree.isDirty(aa));
    try testing.expect(!f.tree.isDirty(b));
    try f.engine.setStyle(aa, .{ .width = .{ .px = 20 } });
    try testing.expectEqual(0, try f.compute(100, 40));
}

test "percentage padding responds to input changes even with fixed border box" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 80 }, .padding = .all(.{ .percent = 10 }) });
    const leaf = try f.child(a, .{ .width = .{ .percent = 50 } });
    _ = try f.compute(100, 100);
    try f.expectRect(a, .init(0, 0, 80, 100));
    try f.expectRect(leaf, .init(10, 10, 30, 80));
    try testing.expectEqual(3, try f.compute(200, 100));
    try f.expectRect(a, .init(0, 0, 80, 100));
    try f.expectRect(leaf, .init(20, 20, 20, 60));
}

test "same-sized root reflows percentage padding on viewport changes" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    try f.engine.setStyle(root, .{ .width = .{ .px = 80 }, .padding = .all(.{ .percent = 10 }) });
    const a = try f.child(root, .{ .flex_grow = 1 });
    _ = try f.compute(100, 100);
    try f.expectRect(a, .init(10, 10, 60, 80));
    _ = try f.compute(200, 100);
    try f.expectRect(root, .init(0, 0, 80, 100));
    try f.expectRect(a, .init(20, 20, 40, 60));
}

test "removed subtree and reused slot do not carry old styles or accept stale ids" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const removed = try f.child(root, .{ .width = .{ .px = 40 } });
    const leaf = try f.child(removed, .{ .width = .{ .px = 20 } });
    const survivor = try f.child(root, .{ .width = .{ .px = 10 } });
    _ = try f.compute(100, 20);
    try f.expectRect(survivor, .init(40, 0, 10, 20));
    try testing.expectEqual(2, f.tree.removeSubtree(removed));
    const reused = try f.child(root, .default);
    try testing.expectEqual(removed.index, reused.index);
    try testing.expect(!removed.eql(reused));
    try testing.expectError(error.InvalidHandle, f.engine.getStyle(leaf));
    try testing.expectError(error.InvalidHandle, f.engine.setStyle(removed, .{ .flex_grow = 1 }));
    try testing.expectEqual(layout.Style.default, try f.engine.getStyle(reused));
    _ = try f.compute(100, 20);
    try f.expectRect(survivor, .init(0, 0, 10, 20));
    try f.expectRect(reused, .init(10, 0, 0, 20));
}

test "moving an already dirty subtree invalidates both paths" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 50 } });
    const b = try f.child(root, .{ .width = .{ .px = 50 } });
    const item = try f.child(a, .{ .width = .{ .px = 20 } });
    const other = try f.child(a, .{ .width = .{ .px = 10 } });
    _ = try f.compute(100, 10);
    try f.engine.setStyle(item, .{ .width = .{ .px = 30 } });
    try f.tree.appendChild(item, b);
    try testing.expectEqual(5, try f.compute(100, 10));
    try f.expectRect(item, .init(50, 0, 30, 10));
    try f.expectRect(other, .init(0, 0, 10, 10));
}

test "slot tree rect writes and default style reset trigger repair" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    const a = try f.child(root, .{ .width = .{ .px = 30 } });
    _ = try f.compute(100, 10);
    f.tree.setRect(a, .init(4, 1, 1, 1));
    try testing.expectEqual(2, try f.compute(100, 10));
    try f.expectRect(a, .init(0, 0, 30, 10));
    try f.engine.setStyle(a, .default);
    _ = try f.compute(100, 10);
    try f.expectRect(a, .init(0, 0, 0, 10));
}

test "steady-state dirty and clean frame passes allocate nothing" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    var f: Fixture = .{};
    const root = try f.init(guard.allocator());
    defer f.deinit();
    for (0..16) |_| {
        const a = try f.child(root, .{ .flex_grow = 1 });
        _ = try f.child(a, .{ .width = .{ .percent = 50 } });
    }
    try testing.expectEqual(33, try f.compute(320, 40));
    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..20) |i| {
        const width: f32 = if (i % 2 == 0) 640 else 320;
        try testing.expectEqual(33, try f.compute(width, 40));
        try testing.expectEqual(0, try f.compute(width, 40));
    }
    try testing.expectEqual(baseline, guard.alloc_count);
}

test "out of memory keeps outstanding layout dirty and retryable" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{});
    var f: Fixture = .{};
    const root = try f.init(failing.allocator());
    defer f.deinit();
    const a = try f.child(root, .{ .flex_grow = 1 });
    _ = try f.compute(100, 20);
    const new = try f.child(a, .{ .flex_grow = 1 });
    for (0..32) |_| _ = try f.child(a, .default);
    failing.fail_index = failing.alloc_index;
    failing.resize_fail_index = failing.resize_index;
    try testing.expectError(error.OutOfMemory, f.compute(100, 20));
    try testing.expect(f.tree.get(root).?.layout_dirty);
    try testing.expect(f.tree.get(a).?.layout_dirty);
    failing.fail_index = std.math.maxInt(usize);
    failing.resize_fail_index = std.math.maxInt(usize);
    try testing.expectEqual(35, try f.compute(100, 20));
    try f.expectRect(new, .init(0, 0, 100, 20));
    try testing.expectEqual(0, try f.compute(100, 20));
}

test "property: weighted flex conserves the line budget and mirrors across axes" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    var ids: [6]Id = undefined;
    for (&ids) |*id| id.* = try f.child(root, .default);
    var prng: std.Random.DefaultPrng = .init(0x5742_3031);
    const random = prng.random();
    for (0..100) |_| {
        const gap: f32 = @floatFromInt(random.intRangeAtMost(u8, 0, 12));
        const extent: f32 = @floatFromInt(random.intRangeAtMost(u16, 100, 600));
        for (ids) |id| {
            try f.engine.setStyle(id, .{
                .flex_basis = .{ .px = @floatFromInt(random.intRangeAtMost(u8, 1, 100)) },
                .flex_grow = @floatFromInt(random.intRangeAtMost(u8, 1, 8)),
                .flex_shrink = @floatFromInt(random.intRangeAtMost(u8, 1, 8)),
            });
        }
        try f.engine.setStyle(root, .{ .gap = gap });
        _ = try f.compute(extent, 20);
        var rects: [ids.len]Rect = undefined;
        var end: f32 = -gap;
        for (ids, &rects) |id, *rect| {
            rect.* = f.rect(id);
            try testing.expect(rect.w >= 0);
            try testing.expectApproxEqAbs(end + gap, rect.x, 0.0001);
            end = rect.right();
        }
        try testing.expectApproxEqAbs(extent, end, 0.0001);
        try f.engine.setStyle(root, .{ .direction = .column, .gap = gap });
        _ = try f.compute(20, extent);
        for (ids, rects) |id, rect| try f.expectRect(id, .init(rect.y, rect.x, rect.h, rect.w));
        try testing.expectEqual(0, try f.compute(20, extent));
    }
}

test "property: constrained flexible items converge within bounds and fill feasible budgets" {
    var f: Fixture = .{};
    const root = try f.init(testing.allocator);
    defer f.deinit();
    var ids: [8]Id = undefined;
    for (&ids) |*id| id.* = try f.child(root, .default);
    var prng: std.Random.DefaultPrng = .init(0xC1A0);
    const random = prng.random();
    for (0..100) |_| {
        var minima: [ids.len]f32 = undefined;
        var maxima: [ids.len]f32 = undefined;
        var sum_min: u16 = 0;
        var sum_max: u16 = 0;
        for (ids, &minima, &maxima) |id, *min, *max| {
            const low = random.intRangeAtMost(u16, 1, 50);
            const high = low + random.intRangeAtMost(u16, 0, 50);
            sum_min += low;
            sum_max += high;
            min.* = @floatFromInt(low);
            max.* = @floatFromInt(high);
            try f.engine.setStyle(id, .{
                .flex_basis = .{ .px = @floatFromInt(random.intRangeAtMost(u8, 1, 100)) },
                .min_width = .{ .px = min.* },
                .max_width = .{ .px = max.* },
                .flex_grow = 1,
            });
        }
        const width: f32 = @floatFromInt(random.intRangeAtMost(u16, sum_min, sum_max));
        _ = try f.compute(width, 10);
        for (ids, minima, maxima) |id, min, max| {
            const rect = f.rect(id);
            try testing.expect(rect.w >= min and rect.w <= max);
        }
        try testing.expectApproxEqAbs(width, f.rect(ids[ids.len - 1]).right(), 0.0001);
    }
}
