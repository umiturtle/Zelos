const std = @import("std");
const agora = @import("agora_core");
const subject = @import("slot_tree.zig");

const Rect = subject.Rect;
const NodeId = subject.NodeId;
const SlotTree = subject.SlotTree;
const VisibleNode = subject.VisibleNode;
const testing = std.testing;

test "Rect: intersect, union, contains, and array round-trip" {
    const a = Rect.init(10, 20, 100, 50);
    const b = Rect.init(50, 0, 100, 100);
    const i = Rect.intersect(a, b);
    try testing.expectEqual(Rect.init(50, 20, 60, 50), i);
    try testing.expectEqual(Rect.init(10, 0, 140, 100), Rect.unite(a, b));
    try testing.expect(i.contains(50, 20));
    try testing.expect(!i.contains(110, 20));
    try testing.expectEqual(a, Rect.fromArray(a.toArray()));
    try testing.expect(Rect.intersect(a, Rect.init(500, 500, 1, 1)).isEmpty());
}

test "SlotTree: create root, append children, and preserve sibling order" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 800, 600) });
    const a = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(0, 0, 100, 100) });
    const b = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(100, 0, 100, 100) });
    const c = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(200, 0, 100, 100) });
    try testing.expectEqual(@as(u32, 4), tree.count());
    try testing.expectEqual(a, tree.get(root).?.first_child);
    try testing.expectEqual(c, tree.get(root).?.last_child);
    try testing.expectEqual(b, tree.get(a).?.next_sibling);
    try testing.expectEqual(b, tree.get(c).?.prev_sibling);
    try testing.expectEqual(root, tree.get(b).?.parent);
}

test "SlotTree: reparenting detaches from the old parent" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 100, 100) });
    const left = try tree.createNode(allocator, .{ .parent = root });
    const right = try tree.createNode(allocator, .{ .parent = root });
    const child = try tree.createNode(allocator, .{ .parent = left });
    tree.clearAllDirty();
    try tree.appendChild(child, right);
    try testing.expectEqual(NodeId.invalid, tree.get(left).?.first_child);
    try testing.expectEqual(child, tree.get(right).?.first_child);
    try testing.expect(tree.isDirty(left));
    try testing.expect(tree.isDirty(right));
    try testing.expectEqual(@as(u32, 4), tree.dirty_count);

    tree.clearAllDirty();
    try testing.expectEqual(@as(usize, 1), tree.removeSubtree(child));
    try testing.expect(tree.isDirty(right));
    try testing.expect(tree.isDirty(root));
    try testing.expect(!tree.isDirty(left));
}

test "SlotTree: appendChild rejects cycles and invalid handles" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 10, 10) });
    const child = try tree.createNode(allocator, .{ .parent = root });
    const grandchild = try tree.createNode(allocator, .{ .parent = child });
    try testing.expectError(error.Cycle, tree.appendChild(root, grandchild));
    try testing.expectError(error.Cycle, tree.appendChild(child, child));
    try testing.expectError(error.InvalidHandle, tree.appendChild(child, NodeId.invalid));
    try testing.expectEqual(grandchild, tree.get(child).?.first_child);
}

test "SlotTree: removeSubtree releases descendants and invalidates handles" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 100, 100) });
    const child = try tree.createNode(allocator, .{ .parent = root });
    const leaf = try tree.createNode(allocator, .{ .parent = child });
    const sibling = try tree.createNode(allocator, .{ .parent = root });
    try testing.expectEqual(@as(usize, 2), tree.removeSubtree(child));
    try testing.expectEqual(@as(u32, 2), tree.count());
    try testing.expect(tree.get(child) == null);
    try testing.expect(tree.get(leaf) == null);
    try testing.expect(tree.get(root) != null);
    try testing.expect(tree.get(sibling) != null);
    try testing.expectEqual(sibling, tree.get(root).?.first_child);
    try testing.expectEqual(@as(usize, 2), tree.removeSubtree(root));
    try testing.expectEqual(@as(u32, 0), tree.count());
    try testing.expect(!tree.root.isValid());
}

test "SlotTree: dirty flags propagate to ancestors and clear correctly" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 100, 100) });
    const mid = try tree.createNode(allocator, .{ .parent = root });
    const leaf = try tree.createNode(allocator, .{ .parent = mid });
    tree.clearAllDirty();
    try testing.expectEqual(@as(u32, 0), tree.dirty_count);
    try testing.expect(!tree.isDirty(leaf));

    tree.setRect(leaf, Rect.init(5, 5, 20, 20));
    try testing.expect(tree.isDirty(leaf));
    try testing.expect(tree.isDirty(mid));
    try testing.expect(tree.isDirty(root));
    try testing.expectEqual(@as(u32, 3), tree.dirty_count);

    tree.clearDirty(leaf);
    try testing.expectEqual(@as(u32, 2), tree.dirty_count);
    try testing.expect(!tree.isDirty(leaf));

    tree.setClip(mid, Rect.init(0, 0, 50, 50));
    tree.setStyle(mid, .{ .background = agora.Color.white, .radius = 4 });
    try testing.expect(tree.isDirty(mid));
    try testing.expectEqual(@as(u32, 2), tree.dirty_count);
}

test "SlotTree: dirty_count equals the number of dirty nodes after creation" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 100, 100) });
    try testing.expectEqual(@as(u32, 1), tree.dirty_count);
    const child = try tree.createNode(allocator, .{ .parent = root });
    try testing.expectEqual(@as(u32, 2), tree.dirty_count);
    const leaf = try tree.createNode(allocator, .{ .parent = child });
    try testing.expectEqual(@as(u32, 3), tree.dirty_count);
    const sibling = try tree.createNode(allocator, .{ .parent = root });
    try testing.expectEqual(@as(u32, 4), tree.dirty_count);

    // Re-marking an already dirty node must not inflate the counter.
    tree.markDirty(leaf);
    try testing.expectEqual(@as(u32, 4), tree.dirty_count);

    // Releasing dirty nodes decrements one per released node.
    try testing.expectEqual(@as(usize, 2), tree.removeSubtree(child));
    try testing.expectEqual(@as(u32, 2), tree.dirty_count);

    tree.clearAllDirty();
    try testing.expectEqual(@as(u32, 0), tree.dirty_count);
    try testing.expectEqual(sibling, tree.get(root).?.first_child);
}

test "SlotTree: collectVisible applies clip stack and visibility" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 100, 100) });
    const inside = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(10, 10, 20, 20) });
    const outside = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(200, 200, 10, 10) });
    const clipped = try tree.createNode(allocator, .{
        .parent = root,
        .rect = Rect.init(10, 10, 30, 30),
        .clip = Rect.init(50, 0, 10, 10),
    });
    const hidden = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(1, 1, 5, 5) });
    tree.setVisible(hidden, false);

    var out: std.ArrayList(VisibleNode) = .empty;
    defer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, 16);
    try tree.collectVisible(allocator, Rect.init(0, 0, 100, 100), &out);

    var found_inside = false;
    var found_outside = false;
    var found_clipped = false;
    var found_hidden = false;
    for (out.items) |v| {
        if (v.id.eql(inside)) found_inside = true;
        if (v.id.eql(outside)) found_outside = true;
        if (v.id.eql(clipped)) found_clipped = true;
        if (v.id.eql(hidden)) found_hidden = true;
    }
    try testing.expect(found_inside);
    try testing.expect(!found_outside);
    try testing.expect(!found_clipped);
    try testing.expect(!found_hidden);
    try testing.expectEqual(@as(usize, 2), out.items.len);
}

test "SlotTree: hitTest returns the front-most clipped node" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 100, 100) });
    const back = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(0, 0, 100, 100) });
    const front = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(20, 20, 30, 30) });
    try testing.expectEqual(@as(?NodeId, front), tree.hitTest(25, 25));
    try testing.expectEqual(@as(?NodeId, back), tree.hitTest(5, 5));
    try testing.expectEqual(@as(?NodeId, null), tree.hitTest(300, 300));

    tree.setClip(front, Rect.init(0, 0, 10, 10));
    try testing.expectEqual(@as(?NodeId, back), tree.hitTest(25, 25));
}

test "SlotTree: child outside its parent draws and wins hit tests by layer" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);
    const viewport = Rect.init(0, 0, 20, 20);
    const root = try tree.createNode(allocator, .{ .rect = viewport });
    const offscreen = try tree.createNode(allocator, .{ .parent = root, .rect = Rect.init(80, 0, 10, 10) });
    const top = try tree.createNode(allocator, .{ .parent = offscreen, .rect = viewport, .layer = 2 });
    const lower = try tree.createNode(allocator, .{ .parent = root, .rect = viewport, .layer = 1 });

    var out: std.ArrayList(VisibleNode) = .empty;
    defer out.deinit(allocator);
    try tree.collectVisible(allocator, viewport, &out);
    try testing.expectEqual(@as(usize, 3), out.items.len);
    try testing.expectEqual(top, out.items[1].id);
    try testing.expectEqual(@as(?NodeId, top), tree.hitTest(10, 10));

    tree.setClip(offscreen, tree.get(offscreen).?.rect);
    try tree.collectVisible(allocator, viewport, &out);
    try testing.expectEqual(@as(usize, 2), out.items.len);
    try testing.expectEqual(@as(?NodeId, lower), tree.hitTest(10, 10));
}

test "SlotTree: deep chain traversal, clip stack, and hit testing" {
    const allocator = testing.allocator;
    var tree: SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = Rect.init(0, 0, 400, 400) });
    var parent = root;
    for (0..64) |i| {
        parent = try tree.createNode(allocator, .{
            .parent = parent,
            .rect = Rect.init(@floatFromInt(i), @floatFromInt(i), 300, 300),
            .clip = Rect.init(0, 0, 390, 390),
        });
    }
    var out: std.ArrayList(VisibleNode) = .empty;
    defer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, 128);
    try tree.collectVisible(allocator, Rect.init(0, 0, 400, 400), &out);
    try testing.expectEqual(@as(usize, 65), out.items.len);
    try testing.expectEqual(@as(?NodeId, parent), tree.hitTest(100, 100));
}

test "SlotTree: pre-warmed traversal and hit testing allocate nothing" {
    const allocator = testing.allocator;
    var guard: agora.ZeroAllocGuard = .init(allocator);
    const a = guard.allocator();
    var tree: SlotTree = .empty;
    defer tree.deinit(a);

    const root = try tree.createNode(a, .{ .rect = Rect.init(0, 0, 800, 600) });
    for (0..32) |i| {
        _ = try tree.createNode(a, .{
            .parent = root,
            .rect = Rect.init(@floatFromInt(i * 16), 0, 16, 16),
            .clip = Rect.init(0, 0, 800, 600),
        });
    }
    var out: std.ArrayList(VisibleNode) = .empty;
    defer out.deinit(a);
    try out.ensureTotalCapacity(a, 64);

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..10) |_| {
        try tree.collectVisible(a, Rect.init(0, 0, 800, 600), &out);
        try testing.expectEqual(@as(usize, 33), out.items.len);
        try testing.expect(tree.hitTest(17, 8) != null);
    }
    try testing.expectEqual(baseline, guard.alloc_count);
}
