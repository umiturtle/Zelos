//! Retained, single-line flexbox for a scene SlotTree. Layout styles are
//! separate from render styles. Node rectangles are absolute pixel boxes.
const std = @import("std");
const scene = @import("zelos_scene");
const types = @import("types.zig");
const flex = @import("flex.zig");

pub const Style = types.Style;
pub const Length = types.Length;
pub const Edges = types.Edges;
pub const FlexDirection = types.FlexDirection;
pub const JustifyContent = types.JustifyContent;
pub const AlignItems = types.AlignItems;

/// Owns styles and reusable traversal/line scratch for one retained tree.
/// Keep that tree at a stable address and do not reset it in place while
/// this engine is alive. Remove nodes through SlotTree to preserve generations.
pub const Layout = struct {
    tree: *scene.SlotTree,
    allocator: std.mem.Allocator,
    // Key by slot to bound storage across removals and reuse; verify the
    // full handle before using any entry, including on getStyle/setStyle.
    styles: std.AutoHashMapUnmanaged(u24, Styled) = .empty,
    items: std.ArrayList(flex.Item) = .empty,
    stack: std.ArrayList(Frame) = .empty,
    initialized: bool = false,

    const Styled = struct {
        id: scene.NodeId,
        style: Style,
        padding_reference: ?f64 = null,

        fn needsPaddingLayout(self: Styled, width: f64) bool {
            const p = self.style.padding;
            return self.padding_reference != width and
                (p.left == .percent or p.top == .percent or p.right == .percent or p.bottom == .percent);
        }
    };

    const Frame = struct {
        id: scene.NodeId,
        next_child: scene.NodeId,
        content_width: f64,
    };

    pub fn init(allocator: std.mem.Allocator, tree: *scene.SlotTree) Layout {
        return .{ .tree = tree, .allocator = allocator };
    }

    pub fn deinit(self: *Layout) void {
        self.styles.deinit(self.allocator);
        self.items.deinit(self.allocator);
        self.stack.deinit(self.allocator);
        self.* = undefined;
    }

    fn styled(self: *Layout, id: scene.NodeId) ?*Styled {
        const entry = self.styles.getPtr(id.index) orelse return null;
        return if (entry.id.eql(id)) entry else null;
    }

    fn styleFor(self: *Layout, id: scene.NodeId) Style {
        return if (self.styled(id)) |entry| entry.style else .default;
    }

    pub fn getStyle(self: *Layout, id: scene.NodeId) scene.SceneError!Style {
        if (self.tree.get(id) == null) return error.InvalidHandle;
        return self.styleFor(id);
    }

    /// Set an authored style; use Style.default to remove the override.
    /// May allocate on first assignment, but not when editing an existing entry.
    pub fn setStyle(self: *Layout, id: scene.NodeId, style: Style) !void {
        if (self.tree.get(id) == null) return error.InvalidHandle;
        if (std.meta.eql(self.styleFor(id), style)) return;
        if (std.meta.eql(style, Style.default)) {
            _ = self.styles.remove(id.index);
        } else {
            try self.styles.put(self.allocator, id.index, .{ .id = id, .style = style });
        }
        self.tree.markLayoutDirty(id);
    }

    fn invalidatePercentPadding(self: *Layout, id: scene.NodeId, containing_width: f64) void {
        const entry = self.styled(id) orelse return;
        if (entry.needsPaddingLayout(containing_width)) self.tree.markLayoutDirty(id);
    }

    fn begin(self: *Layout, id: scene.NodeId, containing_width: f64) !void {
        const node = self.tree.get(id).?;
        var line = flex.Line.init(self.styleFor(id), node.rect, containing_width);
        try self.stack.append(self.allocator, .{
            .id = id,
            .next_child = node.first_child,
            .content_width = line.contentWidth(),
        });
        self.items.clearRetainingCapacity();
        var child = node.first_child;
        while (self.tree.get(child)) |child_node| : (child = child_node.next_sibling) {
            try self.items.append(self.allocator, line.measure(child, self.styleFor(child)));
        }
        line.solve(self.items.items);
        for (self.items.items) |item| {
            self.tree.setRect(item.id, line.place(item));
            self.invalidatePercentPadding(item.id, line.contentWidth());
        }
        if (self.styled(id)) |entry| entry.padding_reference = containing_width;
    }

    /// Recompute dirty containers and nodes whose assigned geometry changes.
    /// Returns the number of nodes visited (zero on a clean frame). Uses no
    /// heap growth once scratch has seen the needed depth and sibling count.
    /// On allocation failure some rects may have been updated; pending paths
    /// remain dirty so the caller can retry. Render dirtiness is not consumed.
    pub fn computeLayout(self: *Layout, viewport: scene.Rect) std.mem.Allocator.Error!usize {
        const root = self.tree.root;
        if (self.tree.get(root) == null) return 0;
        const containing_width = @max(0, viewport.w);
        self.tree.setRect(root, flex.rootRect(self.styleFor(root), viewport));
        self.invalidatePercentPadding(root, containing_width);
        if (self.initialized and !self.tree.get(root).?.layout_dirty) return 0;

        self.stack.clearRetainingCapacity();
        try self.begin(root, containing_width);
        var visited: usize = 1;
        while (self.stack.items.len != 0) {
            const frame = &self.stack.items[self.stack.items.len - 1];
            const child = frame.next_child;
            if (self.tree.get(child)) |node| {
                frame.next_child = node.next_sibling;
                if (!self.initialized or node.layout_dirty) {
                    try self.begin(child, frame.content_width);
                    visited += 1;
                }
            } else {
                // Clear in postorder so a failed descent never loses the
                // dirty path from the root to outstanding work.
                self.tree.clearLayoutDirty(frame.id);
                _ = self.stack.pop();
            }
        }
        self.initialized = true;
        return visited;
    }
};

test {
    _ = @import("layout_test.zig");
}
