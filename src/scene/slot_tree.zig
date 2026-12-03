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
    layout_dirty: bool = true,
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
            .layout_dirty = false,
        });
        if (!spec.parent.isValid()) {
            self.root = id;
            self.markDirty(id);
            self.markLayoutDirty(id);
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
        // A moved child may already be layout-dirty under its old ancestry.
        child_node.layout_dirty = true;
        self.markLayoutDirty(parent);
        if (!old_parent.eql(parent)) {
            self.markDirty(old_parent);
            self.markLayoutDirty(old_parent);
        }
    }

    /// Detaches and releases `id` plus every descendant. Returns the released count.
    pub fn removeSubtree(self: *SlotTree, id: NodeId) usize {
        const parent = (self.pool.get(id) orelse return 0).parent;
        self.detach(id);
        if (id.eql(self.root)) self.root = NodeId.invalid;
        self.markDirty(parent);
        self.markLayoutDirty(parent);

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
            self.markLayoutDirty(id);
        }
    }

    /// Invalidates geometry independently of the scene/render dirty flags.
    pub fn markLayoutDirty(self: *SlotTree, id: NodeId) void {
        var cursor = id;
        while (self.pool.getPtr(cursor)) |node| : (cursor = node.parent) {
            if (node.layout_dirty) break;
            node.layout_dirty = true;
        }
    }

    /// A layout pass clears nodes in postorder after updating the subtree.
    pub fn clearLayoutDirty(self: *SlotTree, id: NodeId) void {
        const node = self.pool.getPtr(id) orelse return;
        node.layout_dirty = false;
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

test {
    _ = @import("slot_tree_test.zig");
}
