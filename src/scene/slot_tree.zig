//! Scene slot tree: generational node handles, parent/child/sibling links,
//! dirty propagation, clip-stack traversal, and painter-order hit testing.
//!
//! Steady-state queries do O(1) work per node without heap growth when
//! `collectVisible` has a pre-sized output buffer. Only `createNode` can
//! grow the handle pool.
const std = @import("std");
const agora = @import("agora_core");

/// Strongly typed scene node handle.
pub const NodeId = agora.Handle(.ui_node);

/// Generational slot storage backing every `NodeId`.
pub const NodePool = agora.HandlePool(Node, .ui_node);

pub const SceneError = error{
    InvalidHandle,
    Cycle,
    RootAlreadyExists,
    ClipStackOverflow,
};

/// Axis-aligned rectangle in physical pixels, Y-down (top-left origin).
pub const Rect = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,

    pub const zero: Rect = .{};
    /// Effectively unbounded rectangle used for "no clip".
    pub const infinite: Rect = .{ .x = -1.0e30, .y = -1.0e30, .w = 2.0e30, .h = 2.0e30 };

    pub inline fn init(x: f32, y: f32, w: f32, h: f32) Rect {
        return .{ .x = x, .y = y, .w = w, .h = h };
    }

    pub inline fn fromArray(v: [4]f32) Rect {
        return .{ .x = v[0], .y = v[1], .w = v[2], .h = v[3] };
    }

    pub inline fn toArray(self: Rect) [4]f32 {
        return .{ self.x, self.y, self.w, self.h };
    }

    pub inline fn right(self: Rect) f32 {
        return self.x + self.w;
    }

    pub inline fn bottom(self: Rect) f32 {
        return self.y + self.h;
    }

    pub inline fn isEmpty(self: Rect) bool {
        return !(self.w > 0 and self.h > 0);
    }

    pub inline fn contains(self: Rect, px: f32, py: f32) bool {
        return px >= self.x and py >= self.y and px < self.right() and py < self.bottom();
    }

    pub fn intersect(a: Rect, b: Rect) Rect {
        const x0 = @max(a.x, b.x);
        const y0 = @max(a.y, b.y);
        const x1 = @min(a.right(), b.right());
        const y1 = @min(a.bottom(), b.bottom());
        return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
    }

    pub fn unite(a: Rect, b: Rect) Rect {
        const x0 = @min(a.x, b.x);
        const y0 = @min(a.y, b.y);
        const x1 = @max(a.right(), b.right());
        const y1 = @max(a.bottom(), b.bottom());
        return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
    }
};

/// Immutable-ish visual description applied when the node is drawn.
pub const Style = struct {
    background: agora.Color = agora.Color.transparent,
    opacity: u8 = 255,
    radius: u8 = 0,
    border_width: u8 = 0,
    shadow_blur: u8 = 0,

    pub const default: Style = .{};
};

/// One node in the retained UI tree.
pub const Node = struct {
    parent: NodeId = NodeId.invalid,
    first_child: NodeId = NodeId.invalid,
    last_child: NodeId = NodeId.invalid,
    next_sibling: NodeId = NodeId.invalid,
    prev_sibling: NodeId = NodeId.invalid,

    rect: Rect = Rect.zero,
    clip: ?Rect = null,
    style: Style = .{},
    layer: u8 = 0,
    visible: bool = true,
    dirty: bool = true,
};

/// Creation parameters for `SlotTree.createNode`.
pub const NodeSpec = struct {
    parent: NodeId = NodeId.invalid,
    rect: Rect = Rect.zero,
    clip: ?Rect = null,
    style: Style = .{},
    layer: u8 = 0,
    visible: bool = true,
};

/// One visible node produced by the clip-stack traversal.
pub const VisibleNode = struct {
    id: NodeId,
    rect: Rect,
    clip: Rect,
};

/// Retained scene tree backed by `agora.HandlePool`.
pub const SlotTree = struct {
    pool: NodePool = .empty,
    root: NodeId = NodeId.invalid,
    dirty_count: u32 = 0,

    pub const empty: SlotTree = .{};

    pub fn deinit(self: *SlotTree, allocator: std.mem.Allocator) void {
        self.pool.deinit(allocator);
        self.* = .empty;
    }

    pub fn ensureTotalCapacity(self: *SlotTree, allocator: std.mem.Allocator, nodes: usize) !void {
        try self.pool.ensureTotalCapacity(allocator, nodes);
    }

    pub inline fn count(self: *const SlotTree) u32 {
        return self.pool.count();
    }

    pub inline fn get(self: *const SlotTree, id: NodeId) ?*const Node {
        return self.pool.get(id);
    }

    /// Use the tree's methods for link and dirty-state changes.
    pub inline fn getPtr(self: *SlotTree, id: NodeId) ?*Node {
        return self.pool.getPtr(id);
    }

    /// Creates a node and (when `spec.parent` is valid) links it as the last child.
    pub fn createNode(self: *SlotTree, allocator: std.mem.Allocator, spec: NodeSpec) !NodeId {
        if (spec.parent.isValid() and self.pool.getPtr(spec.parent) == null) return error.InvalidHandle;
        if (!spec.parent.isValid() and self.root.isValid()) return error.RootAlreadyExists;
        // `dirty = false` so that the single `markDirty` below owns the
        // `dirty_count` bookkeeping (a pre-dirtied node would be skipped and
        // silently under-counted).
        const id = try self.pool.acquire(allocator, .{
            .rect = spec.rect,
            .clip = spec.clip,
            .style = spec.style,
            .layer = spec.layer,
            .visible = spec.visible,
            .dirty = false,
        });
        if (!spec.parent.isValid()) {
            self.root = id;
            self.markDirty(id);
            return id;
        }
        self.appendChild(id, spec.parent) catch |err| {
            _ = self.pool.release(id) catch unreachable;
            return err;
        };
        return id;
    }

    fn detach(self: *SlotTree, id: NodeId) void {
        const node = self.pool.getPtr(id) orelse return;
        const parent_id = node.parent;
        if (!parent_id.isValid()) {
            node.parent = NodeId.invalid;
            return;
        }
        const parent = self.pool.getPtr(parent_id) orelse return;
        if (node.prev_sibling.isValid()) {
            if (self.pool.getPtr(node.prev_sibling)) |prev| prev.next_sibling = node.next_sibling;
        } else {
            parent.first_child = node.next_sibling;
        }
        if (node.next_sibling.isValid()) {
            if (self.pool.getPtr(node.next_sibling)) |next| next.prev_sibling = node.prev_sibling;
        } else {
            parent.last_child = node.prev_sibling;
        }
        node.parent = NodeId.invalid;
        node.next_sibling = NodeId.invalid;
        node.prev_sibling = NodeId.invalid;
    }

    /// Links `child` as the last child of `parent`, rejecting cycles.
    pub fn appendChild(self: *SlotTree, child: NodeId, parent: NodeId) SceneError!void {
        const child_node = self.pool.getPtr(child) orelse return error.InvalidHandle;
        const parent_node = self.pool.getPtr(parent) orelse return error.InvalidHandle;
        if (child.eql(parent)) return error.Cycle;

        var ancestor = parent;
        while (ancestor.isValid()) {
            if (ancestor.eql(child)) return error.Cycle;
            const node = self.pool.get(ancestor) orelse break;
            ancestor = node.parent;
        }

        const old_parent = child_node.parent;
        self.detach(child);
        child_node.parent = parent;
        child_node.prev_sibling = parent_node.last_child;
        if (parent_node.last_child.isValid()) {
            self.pool.getPtr(parent_node.last_child).?.next_sibling = child;
        } else {
            parent_node.first_child = child;
        }
        parent_node.last_child = child;
        self.markDirty(child);
        if (!old_parent.eql(parent)) self.markDirty(old_parent);
    }

    /// Detaches and releases `id` plus every descendant. Returns the released count.
    pub fn removeSubtree(self: *SlotTree, id: NodeId) usize {
        const parent = (self.pool.get(id) orelse return 0).parent;
        self.detach(id);
        if (id.eql(self.root)) self.root = NodeId.invalid;
        self.markDirty(parent);

        // Walk in postorder using the existing links, so deleting a deep
        // subtree needs neither heap storage nor an unbounded call stack.
        var released: usize = 0;
        var cursor = id;
        while (true) {
            while (self.pool.get(cursor).?.first_child.isValid()) {
                cursor = self.pool.get(cursor).?.first_child;
            }
            while (true) {
                const node = self.pool.get(cursor).?;
                const next = node.next_sibling;
                const up = node.parent;
                if (node.dirty) self.dirty_count -= 1;
                _ = self.pool.release(cursor) catch unreachable;
                released += 1;

                if (next.isValid()) {
                    cursor = next;
                    break;
                }
                if (!up.isValid()) return released;
                cursor = up;
            }
        }
    }

    pub fn setRect(self: *SlotTree, id: NodeId, rect: Rect) void {
        const node = self.pool.getPtr(id) orelse return;
        if (!std.meta.eql(node.rect, rect)) {
            node.rect = rect;
            self.markDirty(id);
        }
    }

    pub fn setClip(self: *SlotTree, id: NodeId, clip: ?Rect) void {
        const node = self.pool.getPtr(id) orelse return;
        node.clip = clip;
        self.markDirty(id);
    }

    pub fn setStyle(self: *SlotTree, id: NodeId, style: Style) void {
        const node = self.pool.getPtr(id) orelse return;
        node.style = style;
        self.markDirty(id);
    }

    pub fn setVisible(self: *SlotTree, id: NodeId, visible: bool) void {
        const node = self.pool.getPtr(id) orelse return;
        if (node.visible != visible) {
            node.visible = visible;
            self.markDirty(id);
        }
    }

    /// Marks a node and every ancestor dirty (cheap change propagation).
    pub fn markDirty(self: *SlotTree, id: NodeId) void {
        var cursor = id;
        while (cursor.isValid()) {
            const node = self.pool.getPtr(cursor) orelse break;
            if (!node.dirty) {
                node.dirty = true;
                self.dirty_count += 1;
            }
            cursor = node.parent;
        }
    }

    pub fn clearDirty(self: *SlotTree, id: NodeId) void {
        const node = self.pool.getPtr(id) orelse return;
        if (node.dirty) {
            node.dirty = false;
            if (self.dirty_count > 0) self.dirty_count -= 1;
        }
    }

    pub fn clearAllDirty(self: *SlotTree) void {
        var it = self.pool.iterator();
        while (it.next()) |entry| entry.value_ptr.*.dirty = false;
        self.dirty_count = 0;
    }

    pub inline fn isDirty(self: *const SlotTree, id: NodeId) bool {
        const node = self.pool.get(id) orelse return false;
        return node.dirty;
    }

    /// Depth-first submission order, before sorting by layer. Only explicit
    /// clips (or invisibility) prune a subtree, not the parent's own geometry.
    /// Pre-size `out` for allocation-free steady-state frames.
    pub fn collectVisible(
        self: *const SlotTree,
        allocator: std.mem.Allocator,
        viewport: Rect,
        out: *std.ArrayList(VisibleNode),
    ) !void {
        out.clearRetainingCapacity();
        if (!self.root.isValid()) return;
        try self.collectRec(self.root, viewport, out, allocator, 0);
    }

    const max_depth = 512;

    fn collectRec(
        self: *const SlotTree,
        id: NodeId,
        clip: Rect,
        out: *std.ArrayList(VisibleNode),
        allocator: std.mem.Allocator,
        depth: u32,
    ) !void {
        if (depth > max_depth) return error.ClipStackOverflow;
        const node = self.pool.get(id) orelse return;
        if (!node.visible) return;
        const node_clip = if (node.clip) |c| Rect.intersect(clip, c) else clip;
        if (node_clip.isEmpty()) return;
        if (!Rect.intersect(node.rect, node_clip).isEmpty()) {
            try out.append(allocator, .{ .id = id, .rect = node.rect, .clip = node_clip });
        }
        var child = node.first_child;
        while (child.isValid()) {
            const next = self.pool.get(child).?.next_sibling;
            try self.collectRec(child, node_clip, out, allocator, depth + 1);
            child = next;
        }
    }

    /// Returns the highest-layer visible node at the point, breaking ties
    /// with the last node in submission order. Apply the viewport separately.
    pub fn hitTest(self: *const SlotTree, px: f32, py: f32) ?NodeId {
        var cursor = self.root;
        var best: ?NodeId = null;
        var best_layer: u8 = 0;
        while (self.pool.get(cursor)) |node| {
            if (node.visible and (node.clip == null or node.clip.?.contains(px, py))) {
                if (node.rect.contains(px, py) and node.layer >= best_layer) {
                    best = cursor;
                    best_layer = node.layer;
                }
                if (node.first_child.isValid()) {
                    cursor = node.first_child;
                    continue;
                }
            }
            cursor = self.nextAfterSubtree(cursor);
        }
        return best;
    }

    fn nextAfterSubtree(self: *const SlotTree, id: NodeId) NodeId {
        var cursor = id;
        while (self.pool.get(cursor)) |node| {
            if (node.next_sibling.isValid()) return node.next_sibling;
            cursor = node.parent;
        }
        return NodeId.invalid;
    }
};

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
