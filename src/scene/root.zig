//! zelos_scene: retained UI tree with generational node handles.
const std = @import("std");

pub const slot_tree = @import("slot_tree.zig");

pub const NodeId = slot_tree.NodeId;
pub const NodePool = slot_tree.NodePool;
pub const Node = slot_tree.Node;
pub const NodeSpec = slot_tree.NodeSpec;
pub const Style = slot_tree.Style;
pub const Rect = slot_tree.Rect;
pub const VisibleNode = slot_tree.VisibleNode;
pub const SlotTree = slot_tree.SlotTree;
pub const SceneError = slot_tree.SceneError;

test {
    std.testing.refAllDecls(@This());
}
