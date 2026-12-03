//! zelos_backend: PureZig SDL3 GPU ABI definitions and deterministic headless backend.
const std = @import("std");

pub const sdl3_abi = @import("sdl3_abi.zig");
pub const headless = @import("headless.zig");

pub const BackendError = headless.BackendError;
pub const FrameStats = headless.FrameStats;
pub const HeadlessBackend = headless.HeadlessBackend;
pub const GpuVTable = sdl3_abi.GpuVTable;

test {
    std.testing.refAllDecls(@This());
}
