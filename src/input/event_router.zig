//! PureZig input router: clip-aware pointer routing, capture, hover
//! enter/leave tracking, pointer active/pressed state, focus management, and a
//! bounded keyboard/text event queue.
//!
//! The keyboard/text queue is backed by `agora_core.RingQueue`, pre-sized in
//! `init`, and guarded by an explicit `queue_capacity` so producers can never
//! grow it during a frame. `agora_core.ZeroAllocGuard` locks this in tests.
const std = @import("std");
const agora = @import("agora_core");
const scene = @import("zelos_scene");
const hit_test = @import("hit_test.zig");

const Allocator = std.mem.Allocator;
const NodeId = scene.NodeId;

pub const InputError = error{
    InvalidQueueCapacity,
    QueueFull,
    RegistryFull,
    InvalidHandle,
} || Allocator.Error;

pub const PointerButton = enum(u8) {
    left = 0,
    right = 1,
    middle = 2,
    other = 3,
};

/// Keyboard/text modifiers. `_pad` keeps a stable one-byte ABI for future flags.
pub const Modifiers = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    _pad: u4 = 0,
};

pub const KeyCode = enum(u16) {
    unknown = 0,
    tab = 1,
    enter = 2,
    escape = 3,
    space = 4,
    backspace = 5,
    delete = 6,
    left = 7,
    right = 8,
    up = 9,
    down = 10,
};

pub const KeyAction = enum(u8) {
    press = 0,
    release = 1,
    repeat = 2,
};

pub const KeyEvent = struct {
    action: KeyAction = .press,
    code: KeyCode = .unknown,
    mods: Modifiers = .{},
};

pub const TextEvent = struct {
    /// A single Unicode scalar value (never a surrogate).
    codepoint: u21 = 0,
    mods: Modifiers = .{},
};

pub const QueuedEvent = union(enum) {
    key: KeyEvent,
    text: TextEvent,
};

/// Result of one pointer operation. Invalid IDs mean "none".
pub const PointerOutcome = struct {
    /// Routed target (capture takes precedence over the geometric hit).
    target: NodeId = NodeId.invalid,
    entered: NodeId = NodeId.invalid,
    left: NodeId = NodeId.invalid,
    pressed: NodeId = NodeId.invalid,
    released: NodeId = NodeId.invalid,
    /// Set only when the release lands on the node that was pressed.
    clicked: NodeId = NodeId.invalid,
    hover_changed: bool = false,
};

pub const DispatchReport = struct {
    key_events: u32 = 0,
    text_events: u32 = 0,
    focus_moves: u32 = 0,
    blurs: u32 = 0,
    text_dropped: u32 = 0,
};

const FocusEntry = struct {
    id: NodeId = NodeId.invalid,
    enabled: bool = true,
};

const invalid = NodeId.invalid;

pub const EventRouter = struct {
    pub const max_focusables: usize = 128;
    pub const max_queue_capacity: usize = 4096;
    pub const text_log_capacity: usize = 256;

    allocator: Allocator,
    io: std.Io,
    tree: *const scene.SlotTree,
    viewport: scene.Rect,
    queue: agora.RingQueue(QueuedEvent) = .empty,
    queue_capacity: usize = 0,
    pending: usize = 0,
    hovered: NodeId = invalid,
    active: NodeId = invalid,
    captured: NodeId = invalid,
    focused: NodeId = invalid,
    active_button: ?PointerButton = null,
    focus_entries: [max_focusables]FocusEntry = @splat(.{}),
    focus_count: usize = 0,
    text_log: [text_log_capacity]u21 = @splat(0),
    text_log_len: usize = 0,

    /// Pre-sizes the event queue. Only `init` and `deinit` touch the heap.
    pub fn init(
        allocator: Allocator,
        io: std.Io,
        tree: *const scene.SlotTree,
        viewport: scene.Rect,
        queue_capacity: usize,
    ) InputError!EventRouter {
        if (queue_capacity == 0 or queue_capacity > max_queue_capacity) return error.InvalidQueueCapacity;
        var self: EventRouter = .{
            .allocator = allocator,
            .io = io,
            .tree = tree,
            .viewport = viewport,
            .queue_capacity = queue_capacity,
        };
        try self.queue.ensureTotalCapacity(io, allocator, queue_capacity);
        return self;
    }

    pub fn deinit(self: *EventRouter) void {
        self.queue.deinit(self.allocator);
    }

    pub fn setViewport(self: *EventRouter, viewport: scene.Rect) void {
        self.viewport = viewport;
    }

    pub inline fn pendingEvents(self: *const EventRouter) usize {
        return self.pending;
    }

    pub inline fn hoveredNode(self: *const EventRouter) NodeId {
        return self.hovered;
    }

    pub inline fn capturedNode(self: *const EventRouter) NodeId {
        return self.captured;
    }

    pub inline fn pressedNode(self: *const EventRouter) NodeId {
        return self.active;
    }

    pub inline fn focusedNode(self: *const EventRouter) NodeId {
        return self.focused;
    }

    pub inline fn isPressed(self: *const EventRouter, id: NodeId) bool {
        return self.active.isValid() and self.active.eql(id);
    }

    // ---------------------------------------------------------------- focus

    /// Registers (or updates) a focus participant. Disabling the focused node
    /// blurs it immediately; disabled nodes are skipped by Tab traversal.
    pub fn registerFocusable(self: *EventRouter, id: NodeId, enabled: bool) InputError!void {
        if (!id.isValid() or self.tree.get(id) == null) return error.InvalidHandle;
        for (self.focus_entries[0..self.focus_count]) |*entry| {
            if (entry.id.eql(id)) {
                entry.enabled = enabled;
                if (!enabled and self.focused.eql(id)) self.focused = invalid;
                return;
            }
        }
        if (self.focus_count >= max_focusables) return error.RegistryFull;
        self.focus_entries[self.focus_count] = .{ .id = id, .enabled = enabled };
        self.focus_count += 1;
        if (!enabled and self.focused.eql(id)) self.focused = invalid;
    }

    pub fn isFocusable(self: *const EventRouter, id: NodeId) bool {
        if (!id.isValid()) return false;
        if (self.tree.get(id) == null) return false;
        for (self.focus_entries[0..self.focus_count]) |entry| {
            if (entry.id.eql(id)) return entry.enabled;
        }
        return false;
    }

    /// Explicit focus. Rejects unknown, unregistered, and disabled nodes.
    pub fn setFocus(self: *EventRouter, id: NodeId) bool {
        self.reconcile();
        if (!self.isFocusable(id)) return false;
        self.focused = id;
        return true;
    }

    /// Clears focus and reports whether anything was focused.
    pub fn clearFocus(self: *EventRouter) bool {
        const had_focus = self.focused.isValid();
        self.focused = invalid;
        return had_focus;
    }

    /// Moves focus to the next (`forward`) or previous focusable in scene
    /// preorder, wrapping around. Returns the new focus, or null.
    pub fn tabFocus(self: *EventRouter, backward: bool) ?NodeId {
        self.reconcile();
        const target = self.nextFocusable(backward) orelse return null;
        self.focused = target;
        return target;
    }

    /// Drops hover/press/capture/focus references to removed nodes, prunes
    /// removed focusables, and blurs a now-disabled focused node.
    pub fn reconcile(self: *EventRouter) void {
        var write: usize = 0;
        for (self.focus_entries[0..self.focus_count]) |entry| {
            if (self.tree.get(entry.id) != null) {
                self.focus_entries[write] = entry;
                write += 1;
            }
        }
        self.focus_count = write;

        if (self.focused.isValid() and !self.isFocusable(self.focused)) self.focused = invalid;
        if (self.hovered.isValid()) {
            const node = self.tree.get(self.hovered);
            if (node == null or !node.?.visible) self.hovered = invalid;
        }
        if (self.active.isValid() and self.tree.get(self.active) == null) {
            self.active = invalid;
            self.active_button = null;
        }
        if (self.captured.isValid() and self.tree.get(self.captured) == null) self.captured = invalid;
    }

    fn nextFocusable(self: *const EventRouter, backward: bool) ?NodeId {
        var cursor = self.tree.root;
        if (!cursor.isValid()) return null;
        var first: NodeId = invalid;
        var last: NodeId = invalid;
        var previous: NodeId = invalid;
        var after: NodeId = invalid;
        var found = false;
        var before_from = true;
        while (cursor.isValid()) {
            const node = self.tree.get(cursor) orelse break;
            if (cursor.eql(self.focused)) {
                found = true;
                before_from = false;
            }
            if (node.visible and self.isFocusable(cursor)) {
                if (!first.isValid()) first = cursor;
                if (before_from) {
                    previous = cursor;
                } else if (!cursor.eql(self.focused) and !after.isValid()) {
                    after = cursor;
                }
                last = cursor;
            }
            cursor = nextPreorder(self.tree, cursor) orelse break;
        }
        if (backward) {
            if (!found) return if (last.isValid()) last else null;
            return if (previous.isValid()) previous else (if (last.isValid()) last else null);
        }
        if (!found) return if (first.isValid()) first else null;
        return if (after.isValid()) after else (if (first.isValid()) first else null);
    }

    fn nextPreorder(tree: *const scene.SlotTree, id: NodeId) ?NodeId {
        const node = tree.get(id) orelse return null;
        if (node.first_child.isValid()) return node.first_child;
        var cursor = id;
        while (tree.get(cursor)) |current| {
            if (current.next_sibling.isValid()) return current.next_sibling;
            cursor = current.parent;
            if (!cursor.isValid()) return null;
        }
        return null;
    }

    // -------------------------------------------------------------- pointer

    /// Routes a move. Capture overrides the routed target; hover enter/leave
    /// still follows the geometric hit so callers can restyle the element
    /// under the cursor during a drag.
    pub fn pointerMove(self: *EventRouter, x: f32, y: f32) PointerOutcome {
        self.reconcile();
        var out: PointerOutcome = .{};
        const hover_id = self.hitId(x, y);
        out.target = if (self.captured.isValid()) self.captured else hover_id;
        self.updateHover(hover_id, &out);
        return out;
    }

    pub fn pointerDown(self: *EventRouter, x: f32, y: f32, button: PointerButton) PointerOutcome {
        self.reconcile();
        var out: PointerOutcome = .{};
        const hover_id = self.hitId(x, y);
        self.updateHover(hover_id, &out);
        out.target = hover_id;
        if (!hover_id.isValid()) return out;

        self.active = hover_id;
        self.captured = hover_id;
        self.active_button = button;
        out.pressed = hover_id;
        if (self.isFocusable(hover_id)) self.focused = hover_id;
        return out;
    }

    pub fn pointerUp(self: *EventRouter, x: f32, y: f32, button: PointerButton) PointerOutcome {
        self.reconcile();
        var out: PointerOutcome = .{};
        const hover_id = self.hitId(x, y);
        self.updateHover(hover_id, &out);
        out.target = if (self.captured.isValid()) self.captured else hover_id;

        if (self.active_button) |active_button| {
            if (active_button != button) return out;
        }
        if (self.active.isValid()) {
            out.released = self.active;
            if (hover_id.eql(self.active)) out.clicked = self.active;
        }
        self.active = invalid;
        self.active_button = null;
        self.captured = invalid;
        return out;
    }

    pub fn pointerCancel(self: *EventRouter) PointerOutcome {
        var out: PointerOutcome = .{ .target = self.captured };
        out.released = self.active;
        self.active = invalid;
        self.active_button = null;
        self.captured = invalid;
        return out;
    }

    /// Explicit pointer capture (e.g. a drag handle). The node must exist.
    pub fn setCapture(self: *EventRouter, id: NodeId) bool {
        if (self.tree.get(id) == null) return false;
        self.captured = id;
        return true;
    }

    pub fn releaseCapture(self: *EventRouter) NodeId {
        const previous = self.captured;
        self.captured = invalid;
        return previous;
    }

    fn hitId(self: *const EventRouter, x: f32, y: f32) NodeId {
        return if (hit_test.hitTest(self.tree, self.viewport, x, y)) |hit| hit.id else invalid;
    }

    fn updateHover(self: *EventRouter, id: NodeId, out: *PointerOutcome) void {
        if (id.eql(self.hovered)) return;
        out.left = self.hovered;
        out.entered = id;
        out.hover_changed = true;
        self.hovered = id;
    }

    // ------------------------------------------------------- keyboard queue

    /// Enqueues a key event without allocating while `pending < capacity`.
    pub fn queueKey(self: *EventRouter, event: KeyEvent) InputError!void {
        try self.enqueue(.{ .key = event });
    }

    /// Enqueues a text input event without allocating while `pending < capacity`.
    pub fn queueText(self: *EventRouter, event: TextEvent) InputError!void {
        try self.enqueue(.{ .text = event });
    }

    fn enqueue(self: *EventRouter, event: QueuedEvent) InputError!void {
        if (self.pending >= self.queue_capacity) return error.QueueFull;
        _ = self.queue.push(self.allocator, self.io, event) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Closed => return error.QueueFull,
        };
        self.pending += 1;
    }

    /// Drains up to `out.len` queued events in FIFO order without allocating.
    pub fn drainQueued(self: *EventRouter, out: []QueuedEvent) usize {
        const drained = self.queue.drain(self.io, out);
        self.pending -= drained;
        return drained;
    }

    /// Drains and applies one frame of keyboard/text input. Tab and Shift+Tab
    /// move focus, Escape blurs, and text scalars land in the bounded log.
    pub fn dispatchQueued(self: *EventRouter, scratch: []QueuedEvent) DispatchReport {
        self.reconcile();
        var report: DispatchReport = .{};
        if (scratch.len == 0) return report;
        const drained = self.drainQueued(scratch);
        for (scratch[0..drained]) |event| switch (event) {
            .key => |key| {
                report.key_events += 1;
                if (key.action == .release) continue;
                switch (key.code) {
                    .tab => {
                        const before = self.focused;
                        _ = self.tabFocus(key.mods.shift);
                        if (!self.focused.eql(before)) report.focus_moves += 1;
                    },
                    .escape => {
                        if (self.clearFocus()) report.blurs += 1;
                    },
                    else => {},
                }
            },
            .text => |text_event| {
                report.text_events += 1;
                if (!self.appendText(text_event.codepoint)) report.text_dropped += 1;
            },
        };
        return report;
    }

    fn appendText(self: *EventRouter, codepoint: u21) bool {
        if (self.text_log_len >= text_log_capacity) return false;
        self.text_log[self.text_log_len] = codepoint;
        self.text_log_len += 1;
        return true;
    }

    pub inline fn textLog(self: *const EventRouter) []const u21 {
        return self.text_log[0..self.text_log_len];
    }

    pub fn clearTextLog(self: *EventRouter) void {
        self.text_log_len = 0;
    }
};

test {
    _ = @import("event_router_test.zig");
}
