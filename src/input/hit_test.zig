//! Clip-aware reverse-z hit testing atop `zelos_scene.SlotTree`.
//!
//! The traversal starts with the viewport as the root clip, intersects each
//! node's explicit clip (and every ancestor clip) before descending, and keeps
//! the candidate with the highest `layer`. Equal layers are broken by later
//! preorder submission order, which matches the painter order used by
//! `zelos_draw`. The stack is fixed-size, so steady-state hit testing never
//! allocates.
const std = @import("std");
const agora = @import("agora_core");
const scene = @import("zelos_scene");

/// Maximum supported clip stack depth. Matches the scene tree guard.
pub const max_clip_depth: usize = 512;

/// One successful hit, including the effective clip at the node.
pub const Hit = struct {
    id: scene.NodeId = scene.NodeId.invalid,
    /// Unclipped node rectangle in physical pixels.
    rect: scene.Rect = scene.Rect.zero,
    /// Effective clip after intersecting the viewport and all ancestors.
    clip: scene.Rect = scene.Rect.zero,
    /// Node layer (reverse-z priority).
    layer: u8 = 0,
    /// Hit position relative to the node origin.
    local_x: f32 = 0,
    local_y: f32 = 0,

    pub inline fn localPoint(self: Hit) [2]f32 {
        return .{ self.local_x, self.local_y };
    }
};

const Frame = struct {
    id: scene.NodeId,
    clip: scene.Rect,
};

/// Returns the front-most visible, clip-valid node containing `(x, y)`.
///
/// * invisible nodes prune their whole subtree;
/// * an explicit `clip` intersects the inherited clip and prunes descendants
///   when empty;
/// * the parent rectangle never clips children (drawing and hit testing agree);
/// * higher `layer` wins; ties go to the later preorder node.
pub fn hitTest(tree: *const scene.SlotTree, viewport: scene.Rect, x: f32, y: f32) ?Hit {
    if (!tree.root.isValid()) return null;
    var frames: [max_clip_depth]Frame = undefined;
    var top: usize = 0;
    frames[top] = .{ .id = tree.root, .clip = viewport };
    top += 1;

    var best: ?Hit = null;
    var best_layer: u8 = 0;
    while (top > 0) {
        top -= 1;
        const frame = frames[top];
        const node = tree.get(frame.id) orelse continue;
        if (!node.visible) continue;
        const clip = if (node.clip) |explicit| scene.Rect.intersect(frame.clip, explicit) else frame.clip;
        if (clip.isEmpty()) continue;

        if (clip.contains(x, y) and node.rect.contains(x, y)) {
            if (best == null or node.layer >= best_layer) {
                best = .{
                    .id = frame.id,
                    .rect = node.rect,
                    .clip = clip,
                    .layer = node.layer,
                    .local_x = x - node.rect.x,
                    .local_y = y - node.rect.y,
                };
                best_layer = node.layer;
            }
        }

        // Push children back-to-front so the LIFO stack pops them in preorder.
        var child = node.last_child;
        while (child.isValid()) {
            const child_node = tree.get(child) orelse break;
            if (top >= frames.len) break;
            frames[top] = .{ .id = child, .clip = clip };
            top += 1;
            child = child_node.prev_sibling;
        }
    }
    return best;
}

/// Convenience wrapper binding the tree and viewport once per frame.
pub const HitTester = struct {
    tree: *const scene.SlotTree,
    viewport: scene.Rect,

    pub fn init(tree: *const scene.SlotTree, viewport: scene.Rect) HitTester {
        return .{ .tree = tree, .viewport = viewport };
    }

    pub inline fn hit(self: HitTester, x: f32, y: f32) ?Hit {
        return hitTest(self.tree, self.viewport, x, y);
    }

    pub inline fn hitNode(self: HitTester, x: f32, y: f32) ?scene.NodeId {
        return if (hitTest(self.tree, self.viewport, x, y)) |h| h.id else null;
    }
};

const testing = std.testing;

test "hitTest: respects explicit and inherited clips" {
    const allocator = testing.allocator;
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = scene.Rect.init(0, 0, 100, 100) });
    const clipped_parent = try tree.createNode(allocator, .{
        .parent = root,
        .rect = scene.Rect.init(0, 0, 100, 100),
        .clip = scene.Rect.init(0, 0, 10, 10),
    });
    const child = try tree.createNode(allocator, .{
        .parent = clipped_parent,
        .rect = scene.Rect.init(0, 0, 100, 100),
        .layer = 5,
    });

    const inside = hitTest(&tree, scene.Rect.init(0, 0, 100, 100), 5, 5);
    try testing.expect(inside != null);
    try testing.expectEqual(child, inside.?.id);
    try testing.expectEqual(scene.Rect.init(0, 0, 10, 10), inside.?.clip);

    const outside_child = hitTest(&tree, scene.Rect.init(0, 0, 100, 100), 50, 50);
    try testing.expect(outside_child != null);
    try testing.expectEqual(root, outside_child.?.id);
    try testing.expectEqual(@as(f32, 50), outside_child.?.local_x);
}

test "hitTest: invisible nodes and empty clips prune their subtree" {
    const allocator = testing.allocator;
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = scene.Rect.init(0, 0, 50, 50) });
    const hidden = try tree.createNode(allocator, .{ .parent = root, .rect = scene.Rect.init(0, 0, 50, 50) });
    _ = try tree.createNode(allocator, .{ .parent = hidden, .rect = scene.Rect.init(0, 0, 50, 50), .layer = 9 });
    tree.setVisible(hidden, false);

    const hit = hitTest(&tree, scene.Rect.init(0, 0, 50, 50), 10, 10);
    try testing.expectEqual(root, hit.?.id);
}

test "hitTest: layer wins and equal layers use later submission order" {
    const allocator = testing.allocator;
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = scene.Rect.init(0, 0, 100, 100) });
    const back = try tree.createNode(allocator, .{ .parent = root, .rect = scene.Rect.init(0, 0, 100, 100) });
    const middle = try tree.createNode(allocator, .{ .parent = root, .rect = scene.Rect.init(0, 0, 100, 100), .layer = 3 });
    const top_same_layer = try tree.createNode(allocator, .{
        .parent = root,
        .rect = scene.Rect.init(0, 0, 100, 100),
        .layer = 3,
    });

    const hit = hitTest(&tree, scene.Rect.init(0, 0, 100, 100), 20, 20);
    try testing.expectEqual(top_same_layer, hit.?.id);
    try testing.expect(!back.eql(hit.?.id));
    try testing.expect(!middle.eql(hit.?.id));
}

test "hitTest: viewport bounds reject off-screen points" {
    const allocator = testing.allocator;
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(allocator);

    _ = try tree.createNode(allocator, .{ .rect = scene.Rect.init(-20, -20, 200, 200) });
    const viewport = scene.Rect.init(0, 0, 40, 40);
    try testing.expect(hitTest(&tree, viewport, 20, 20) != null);
    try testing.expect(hitTest(&tree, viewport, 60, 20) == null);
    try testing.expect(hitTest(&tree, viewport, -5, 20) == null);
}

test "hitTest: deep clip chain stays within the fixed stack" {
    const allocator = testing.allocator;
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(allocator);

    var parent = try tree.createNode(allocator, .{ .rect = scene.Rect.init(0, 0, 400, 400) });
    for (0..128) |i| {
        parent = try tree.createNode(allocator, .{
            .parent = parent,
            .rect = scene.Rect.init(0, 0, 400, 400),
            .clip = scene.Rect.init(0, 0, 399 - @as(f32, @floatFromInt(i % 2)), 399),
        });
    }
    const hit = hitTest(&tree, scene.Rect.init(0, 0, 400, 400), 100, 100);
    try testing.expect(hit != null);
    try testing.expectEqual(parent, hit.?.id);
}

test "hitTest: steady-state picks allocate nothing" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const allocator = guard.allocator();
    var tree: scene.SlotTree = .empty;
    defer tree.deinit(allocator);

    const root = try tree.createNode(allocator, .{ .rect = scene.Rect.init(0, 0, 800, 600) });
    for (0..16) |i| {
        _ = try tree.createNode(allocator, .{
            .parent = root,
            .rect = scene.Rect.init(@floatFromInt(i * 40), 0, 40, 40),
            .clip = scene.Rect.init(0, 0, 800, 600),
            .layer = @intCast(i % 3),
        });
    }
    const viewport = scene.Rect.init(0, 0, 800, 600);

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    var hits: usize = 0;
    for (0..20) |i| {
        const x: f32 = @floatFromInt((i * 37) % 800);
        if (hitTest(&tree, viewport, x, 20) != null) hits += 1;
    }
    try testing.expect(hits > 0);
    try testing.expectEqual(baseline, guard.alloc_count);
}
