//! zelos_input: PureZig input router, clip-aware hit testing, pointer capture,
//! hover/active state, focus management, and a bounded keyboard/text queue.
const std = @import("std");

pub const hit_test = @import("hit_test.zig");
pub const event_router = @import("event_router.zig");

pub const max_clip_depth = hit_test.max_clip_depth;
pub const Hit = hit_test.Hit;
pub const HitTester = hit_test.HitTester;
pub const hitTest = hit_test.hitTest;

pub const InputError = event_router.InputError;
pub const PointerButton = event_router.PointerButton;
pub const Modifiers = event_router.Modifiers;
pub const KeyCode = event_router.KeyCode;
pub const KeyAction = event_router.KeyAction;
pub const KeyEvent = event_router.KeyEvent;
pub const TextEvent = event_router.TextEvent;
pub const QueuedEvent = event_router.QueuedEvent;
pub const PointerOutcome = event_router.PointerOutcome;
pub const DispatchReport = event_router.DispatchReport;
pub const EventRouter = event_router.EventRouter;

test {
    std.testing.refAllDecls(@This());
}
