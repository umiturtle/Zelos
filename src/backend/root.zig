//! zelos_backend: PureZig SDL3 GPU ABI definitions, the SDL3 GPU frame command
//! encoder, and the deterministic headless backend.
const std = @import("std");

pub const sdl3_abi = @import("sdl3_abi.zig");
pub const sdl3_gpu = @import("sdl3_gpu.zig");
pub const headless = @import("headless.zig");

pub const BackendError = headless.BackendError;
pub const FrameStats = headless.FrameStats;
pub const HeadlessBackend = headless.HeadlessBackend;
pub const GpuVTable = sdl3_abi.GpuVTable;

pub const GpuError = sdl3_gpu.GpuError;
pub const FrameOptions = sdl3_gpu.FrameOptions;
pub const FrameReport = sdl3_gpu.FrameReport;
pub const GpuBackend = sdl3_gpu.GpuBackend;
pub const FrameEncoder = sdl3_gpu.FrameEncoder;
pub const vertices_per_quad = sdl3_gpu.vertices_per_quad;

test {
    std.testing.refAllDecls(@This());
}
