//! Tests for the PureZig input router: pointer capture/hover, focus
//! management, bounded keyboard/text queue, and ZeroAllocGuard verification.
const std = @import("std");
const agora = @import("agora_core");
const scene = @import("zelos_scene");
const router_mod = @import("event_router.zig");

const Allocator = std.mem.Allocator;
const EventRouter = router_mod.EventRouter;
const KeyCode = router_mod.KeyCode;
const QueuedEvent = router_mod.QueuedEvent;
const NodeId = scene.NodeId;

const testing = std.testing;

fn makeTree(allocator: Allocator) !struct { tree: scene.SlotTree, root: NodeId, a: NodeId, b: NodeId } {
    var tree: scene.SlotTree = .empty;
    errdefer tree.deinit(allocator);
    const root = try tree.createNode(allocator, .{ .rect = scene.Rect.init(0, 0, 200, 100) });
    const a = try tree.createNode(allocator, .{ .parent = root, .rect = scene.Rect.init(0, 0, 100, 100), .layer = 1 });
    const b = try tree.createNode(allocator, .{ .parent = root, .rect = scene.Rect.init(100, 0, 100, 100), .layer = 1 });
    return .{ .tree = tree, .root = root, .a = a, .b = b };
}

test "router: hover enter/leave and pointer exit" {
    const allocator = testing.allocator;
    var fixture = try makeTree(allocator);
    defer fixture.tree.deinit(allocator);
    var router = try EventRouter.init(allocator, std.testing.io, &fixture.tree, scene.Rect.init(0, 0, 200, 100), 8);
    defer router.deinit();

    const first = router.pointerMove(50, 50);
    try testing.expectEqual(fixture.a, first.entered);
    try testing.expect(!first.left.isValid());
    try testing.expectEqual(fixture.a, router.hoveredNode());

    const second = router.pointerMove(150, 50);
    try testing.expectEqual(fixture.a, second.left);
    try testing.expectEqual(fixture.b, second.entered);
    try testing.expectEqual(fixture.b, router.hoveredNode());

    const exit = router.pointerMove(400, 400);
    try testing.expectEqual(fixture.b, exit.left);
    try testing.expect(!exit.entered.isValid());
    try testing.expect(!router.hoveredNode().isValid());
}

test "router: pointer capture routes move and click semantics" {
    const allocator = testing.allocator;
    var fixture = try makeTree(allocator);
    defer fixture.tree.deinit(allocator);
    var router = try EventRouter.init(allocator, std.testing.io, &fixture.tree, scene.Rect.init(0, 0, 200, 100), 8);
    defer router.deinit();

    const down = router.pointerDown(50, 50, .left);
    try testing.expectEqual(fixture.a, down.pressed);
    try testing.expectEqual(fixture.a, router.capturedNode());
    try testing.expectEqual(fixture.a, router.pressedNode());
    try testing.expect(router.isPressed(fixture.a));

    const drag = router.pointerMove(150, 50);
    try testing.expectEqual(fixture.a, drag.target);
    try testing.expectEqual(fixture.b, drag.entered);

    const up = router.pointerUp(150, 50, .left);
    try testing.expectEqual(fixture.a, up.released);
    try testing.expect(!up.clicked.isValid());
    try testing.expect(!router.capturedNode().isValid());
    try testing.expect(!router.isPressed(fixture.a));

    _ = router.pointerDown(60, 50, .left);
    const click = router.pointerUp(70, 50, .left);
    try testing.expectEqual(fixture.a, click.clicked);

    _ = router.pointerDown(60, 50, .left);
    const cancel = router.pointerCancel();
    try testing.expectEqual(fixture.a, cancel.released);
    try testing.expect(!router.capturedNode().isValid());
}

test "router: tab order follows preorder, skips disabled/invisible, and wraps" {
    const allocator = testing.allocator;
    var fixture = try makeTree(allocator);
    defer fixture.tree.deinit(allocator);
    const leaf = try fixture.tree.createNode(allocator, .{ .parent = fixture.a, .rect = scene.Rect.init(0, 0, 10, 10) });
    const hidden = try fixture.tree.createNode(allocator, .{ .parent = fixture.root, .rect = scene.Rect.init(0, 0, 10, 10) });
    fixture.tree.setVisible(hidden, false);

    var router = try EventRouter.init(allocator, std.testing.io, &fixture.tree, scene.Rect.init(0, 0, 200, 100), 8);
    defer router.deinit();
    try router.registerFocusable(fixture.a, true);
    try router.registerFocusable(leaf, true);
    try router.registerFocusable(fixture.b, true);
    try router.registerFocusable(hidden, true);
    try router.registerFocusable(fixture.root, false);

    try testing.expectEqual(fixture.a, router.tabFocus(false).?);
    try testing.expectEqual(leaf, router.tabFocus(false).?);
    try testing.expectEqual(fixture.b, router.tabFocus(false).?);
    // Wrap forward, skipping disabled root and invisible node.
    try testing.expectEqual(fixture.a, router.tabFocus(false).?);
    // Wrap backward.
    try testing.expectEqual(fixture.b, router.tabFocus(true).?);
    try testing.expectEqual(leaf, router.tabFocus(true).?);
}

test "router: explicit focus and blur on disabled or removed nodes" {
    const allocator = testing.allocator;
    var fixture = try makeTree(allocator);
    defer fixture.tree.deinit(allocator);
    var router = try EventRouter.init(allocator, std.testing.io, &fixture.tree, scene.Rect.init(0, 0, 200, 100), 8);
    defer router.deinit();

    try testing.expect(!router.setFocus(fixture.a));
    try router.registerFocusable(fixture.a, true);
    try testing.expect(router.setFocus(fixture.a));
    try testing.expectEqual(fixture.a, router.focusedNode());

    try router.registerFocusable(fixture.a, false);
    try testing.expect(!router.focusedNode().isValid());

    try router.registerFocusable(fixture.b, true);
    try testing.expect(router.setFocus(fixture.b));
    _ = fixture.tree.removeSubtree(fixture.b);
    router.reconcile();
    try testing.expect(!router.focusedNode().isValid());
    try testing.expect(!router.isFocusable(fixture.b));
}

test "router: bounded queue is FIFO and rejects overflow" {
    const allocator = testing.allocator;
    var fixture = try makeTree(allocator);
    defer fixture.tree.deinit(allocator);
    var router = try EventRouter.init(allocator, std.testing.io, &fixture.tree, scene.Rect.init(0, 0, 200, 100), 3);
    defer router.deinit();

    try router.queueKey(.{ .code = .tab });
    try router.queueText(.{ .codepoint = 'a' });
    try router.queueKey(.{ .code = .escape });
    try testing.expectError(error.QueueFull, router.queueText(.{ .codepoint = 'b' }));
    try testing.expectEqual(@as(usize, 3), router.pendingEvents());

    var scratch: [3]QueuedEvent = undefined;
    const drained = router.drainQueued(&scratch);
    try testing.expectEqual(@as(usize, 3), drained);
    try testing.expectEqual(KeyCode.tab, scratch[0].key.code);
    try testing.expectEqual(@as(u21, 'a'), scratch[1].text.codepoint);
    try testing.expectEqual(KeyCode.escape, scratch[2].key.code);
    try testing.expectEqual(@as(usize, 0), router.pendingEvents());
}

test "router: dispatch applies tab/escape/text and allocates nothing" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const allocator = guard.allocator();
    var fixture = try makeTree(allocator);
    defer fixture.tree.deinit(allocator);
    var router = try EventRouter.init(allocator, std.testing.io, &fixture.tree, scene.Rect.init(0, 0, 200, 100), 8);
    defer router.deinit();
    try router.registerFocusable(fixture.a, true);
    try router.registerFocusable(fixture.b, true);

    var scratch: [8]QueuedEvent = undefined;
    try router.queueKey(.{ .code = .tab });
    try router.queueText(.{ .codepoint = 'Z' });
    _ = router.dispatchQueued(&scratch);
    try testing.expectEqual(fixture.a, router.focusedNode());
    try testing.expectEqualSlices(u21, &.{'Z'}, router.textLog());

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..32) |i| {
        try router.queueKey(.{ .code = .tab, .mods = .{ .shift = (i % 2) == 1 } });
        try router.queueText(.{ .codepoint = 'x' });
        const report = router.dispatchQueued(&scratch);
        try testing.expectEqual(@as(u32, 1), report.key_events);
        try testing.expectEqual(@as(u32, 1), report.text_events);
    }
    try testing.expectEqual(baseline, guard.alloc_count);

    try router.queueKey(.{ .code = .escape });
    const blur_report = router.dispatchQueued(&scratch);
    try testing.expectEqual(@as(u32, 1), blur_report.blurs);
    try testing.expect(!router.focusedNode().isValid());

    router.clearTextLog();
    try testing.expectEqual(@as(usize, 0), router.textLog().len);
}
