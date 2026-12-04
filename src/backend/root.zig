//! zelos_backend: PureZig SDL3 GPU ABI definitions, runtime dynamic loader,
//! SDL3 GPU frame command encoder + dirty glyph atlas uploader + UI pipelines,
//! and the deterministic headless backend.
const std = @import("std");

pub const sdl3_abi = @import("sdl3_abi.zig");
pub const sdl3_abi_pipeline = @import("sdl3_abi_pipeline.zig");
pub const sdl3_atlas = @import("sdl3_atlas.zig");
pub const sdl3_pipelines = @import("sdl3_pipelines.zig");
pub const sdl3_loader = @import("sdl3_loader.zig");
pub const sdl3_gpu = @import("sdl3_gpu.zig");
pub const headless = @import("headless.zig");

pub const BackendError = headless.BackendError;
pub const FrameStats = headless.FrameStats;
pub const HeadlessBackend = headless.HeadlessBackend;
pub const GpuVTable = sdl3_abi.GpuVTable;

pub const AtlasError = sdl3_atlas.AtlasError;
pub const AtlasDirtyRect = sdl3_atlas.AtlasDirtyRect;
pub const AtlasSyncReport = sdl3_atlas.AtlasSyncReport;
pub const GlyphAtlasSync = sdl3_atlas.GlyphAtlasSync;

pub const PipelineError = sdl3_pipelines.PipelineError;
pub const UiPipelineDesc = sdl3_pipelines.UiPipelineDesc;
pub const UiPipelines = sdl3_pipelines.UiPipelines;

pub const LoadError = sdl3_loader.LoadError;
pub const Sdl3Library = sdl3_loader.Sdl3Library;

pub const GpuError = sdl3_gpu.GpuError;
pub const FrameOptions = sdl3_gpu.FrameOptions;
pub const FrameReport = sdl3_gpu.FrameReport;
pub const GpuBackend = sdl3_gpu.GpuBackend;
pub const FrameEncoder = sdl3_gpu.FrameEncoder;
pub const vertices_per_quad = sdl3_gpu.vertices_per_quad;
pub const MockGpu = @import("sdl3_gpu_mock.zig").MockGpu;

test {
    std.testing.refAllDecls(@This());
}
