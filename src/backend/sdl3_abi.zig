//! Minimal PureZig SDL 3.2 GPU C-ABI declarations (opaque handles, enums,
//! `extern struct` descriptors, and `callconv(.c)` function pointer table).
//!
//! No link-time `libSDL3` dependency: backends bind these symbols at runtime
//! via `sdl3_loader.Sdl3Library` or test doubles while keeping `link_libc = false`.
const std = @import("std");
pub const pipeline_abi = @import("sdl3_abi_pipeline.zig");

pub const GPUTextureType = pipeline_abi.GPUTextureType;
pub const GPUTextureUsageFlags = pipeline_abi.GPUTextureUsageFlags;
pub const GPUSampleCount = pipeline_abi.GPUSampleCount;
pub const GPUFilter = pipeline_abi.GPUFilter;
pub const GPUSamplerMipmapMode = pipeline_abi.GPUSamplerMipmapMode;
pub const GPUSamplerAddressMode = pipeline_abi.GPUSamplerAddressMode;
pub const GPUCompareOp = pipeline_abi.GPUCompareOp;
pub const GPUFillMode = pipeline_abi.GPUFillMode;
pub const GPUCullMode = pipeline_abi.GPUCullMode;
pub const GPUFrontFace = pipeline_abi.GPUFrontFace;
pub const GPUBlendFactor = pipeline_abi.GPUBlendFactor;
pub const GPUBlendOp = pipeline_abi.GPUBlendOp;
pub const GPUColorComponentFlags = pipeline_abi.GPUColorComponentFlags;
pub const GPUTextureCreateInfo = pipeline_abi.GPUTextureCreateInfo;
pub const GPUTextureTransferInfo = pipeline_abi.GPUTextureTransferInfo;
pub const GPUTextureRegion = pipeline_abi.GPUTextureRegion;
pub const GPUSamplerCreateInfo = pipeline_abi.GPUSamplerCreateInfo;
pub const GPUColorTargetBlendState = pipeline_abi.GPUColorTargetBlendState;
pub const GPUColorTargetDescription = pipeline_abi.GPUColorTargetDescription;
pub const GPUVertexInputState = pipeline_abi.GPUVertexInputState;
pub const GPURasterizerState = pipeline_abi.GPURasterizerState;
pub const GPUMultisampleState = pipeline_abi.GPUMultisampleState;
pub const GPUStencilOpState = pipeline_abi.GPUStencilOpState;
pub const GPUDepthStencilState = pipeline_abi.GPUDepthStencilState;
pub const GPUGraphicsPipelineTargetInfo = pipeline_abi.GPUGraphicsPipelineTargetInfo;
pub const GPUGraphicsPipelineCreateInfo = pipeline_abi.GPUGraphicsPipelineCreateInfo;

// Opaque SDL3 handles.
pub const Window = opaque {};
pub const GPUDevice = opaque {};
pub const GPUCommandBuffer = opaque {};
pub const GPURenderPass = opaque {};
pub const GPUCopyPass = opaque {};
pub const GPUBuffer = opaque {};
pub const GPUTransferBuffer = opaque {};
pub const GPUTexture = opaque {};
pub const GPUSampler = opaque {};
pub const GPUShader = opaque {};
pub const GPUGraphicsPipeline = opaque {};

pub const GPUShaderFormat = packed struct(u32) {
    private: bool = false,
    spirv: bool = false,
    dxbc: bool = false,
    dxil: bool = false,
    msl: bool = false,
    metallib: bool = false,
    _pad: u26 = 0,

    pub const spirv_only: GPUShaderFormat = .{ .spirv = true };

    pub inline fn raw(self: GPUShaderFormat) u32 {
        return @backingInt(self);
    }
};

pub const GPUShaderStage = enum(u32) {
    vertex = 0,
    fragment = 1,
};

pub const GPUTextureFormat = enum(u32) {
    invalid = 0,
    a8_unorm = 1,
    r8_unorm = 2,
    r8g8_unorm = 3,
    r8g8b8a8_unorm = 4,
    b8g8r8a8_unorm = 12,
    r8g8b8a8_unorm_srgb = 52,
    b8g8r8a8_unorm_srgb = 53,
};

pub const GPUBufferUsageFlags = packed struct(u32) {
    vertex: bool = false,
    index: bool = false,
    indirect: bool = false,
    graphics_storage_read: bool = false,
    compute_storage_read: bool = false,
    compute_storage_write: bool = false,
    _pad: u26 = 0,

    pub inline fn raw(self: GPUBufferUsageFlags) u32 {
        return @backingInt(self);
    }
};

pub const GPUTransferBufferUsage = enum(u32) {
    upload = 0,
    download = 1,
};

pub const GPULoadOp = enum(u32) {
    load = 0,
    clear = 1,
    dont_care = 2,
};

pub const GPUStoreOp = enum(u32) {
    store = 0,
    dont_care = 1,
    resolve = 2,
    resolve_and_store = 3,
};

pub const GPUPrimitiveType = enum(u32) {
    triangle_list = 0,
    triangle_strip = 1,
    line_list = 2,
    line_strip = 3,
    point_list = 4,
};

pub const FColor = extern struct {
    r: f32 = 0.0,
    g: f32 = 0.0,
    b: f32 = 0.0,
    a: f32 = 1.0,
};

pub const Rect = extern struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
};

pub const GPUViewport = extern struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    min_depth: f32 = 0.0,
    max_depth: f32 = 1.0,
};

pub const GPUShaderCreateInfo = extern struct {
    code_size: usize,
    code: [*]const u8,
    entrypoint: [*:0]const u8,
    format: u32,
    stage: GPUShaderStage,
    num_samplers: u32 = 0,
    num_storage_textures: u32 = 0,
    num_storage_buffers: u32 = 0,
    num_uniform_buffers: u32 = 0,
    props: u32 = 0,
};

pub const GPUBufferCreateInfo = extern struct {
    usage: u32,
    size: u32,
    props: u32 = 0,
};

pub const GPUTransferBufferCreateInfo = extern struct {
    usage: GPUTransferBufferUsage,
    size: u32,
    props: u32 = 0,
};

pub const GPUTransferBufferLocation = extern struct {
    transfer_buffer: *GPUTransferBuffer,
    offset: u32 = 0,
};

pub const GPUBufferRegion = extern struct {
    buffer: *GPUBuffer,
    offset: u32 = 0,
    size: u32,
};

/// `SDL_GPUBufferLocation`: 16 bytes on 64-bit targets (pointer + Uint32).
pub const GPUBufferLocation = extern struct {
    buffer: *GPUBuffer,
    offset: u32 = 0,
};

/// `SDL_GPUTextureSamplerBinding`: two pointers (16 bytes on 64-bit targets).
pub const GPUTextureSamplerBinding = extern struct {
    texture: *GPUTexture,
    sampler: *GPUSampler,
};

pub const GPUColorTargetInfo = extern struct {
    texture: *GPUTexture,
    mip_level: u32 = 0,
    layer_or_depth_plane: u32 = 0,
    clear_color: FColor = .{},
    load_op: GPULoadOp = .clear,
    store_op: GPUStoreOp = .store,
    resolve_texture: ?*GPUTexture = null,
    resolve_mip_level: u32 = 0,
    resolve_layer: u32 = 0,
    cycle: bool = false,
    cycle_resolve_texture: bool = false,
    _pad1: u8 = 0,
    _pad2: u8 = 0,
};

// Runtime-bindable SDL3 GPU function pointer signatures.
pub const CreateGPUDeviceFn = *const fn (
    format_flags: u32,
    debug_mode: bool,
    name: ?[*:0]const u8,
) callconv(.c) ?*GPUDevice;

pub const DestroyGPUDeviceFn = *const fn (device: *GPUDevice) callconv(.c) void;
pub const AcquireGPUCommandBufferFn = *const fn (device: *GPUDevice) callconv(.c) ?*GPUCommandBuffer;
pub const SubmitGPUCommandBufferFn = *const fn (cmd: *GPUCommandBuffer) callconv(.c) bool;

pub const CreateGPUShaderFn = *const fn (
    device: *GPUDevice,
    create_info: *const GPUShaderCreateInfo,
) callconv(.c) ?*GPUShader;
pub const ReleaseGPUShaderFn = *const fn (device: *GPUDevice, shader: *GPUShader) callconv(.c) void;

pub const CreateGPUBufferFn = *const fn (
    device: *GPUDevice,
    create_info: *const GPUBufferCreateInfo,
) callconv(.c) ?*GPUBuffer;
pub const ReleaseGPUBufferFn = *const fn (device: *GPUDevice, buffer: *GPUBuffer) callconv(.c) void;

pub const CreateGPUTextureFn = *const fn (
    device: *GPUDevice,
    create_info: *const GPUTextureCreateInfo,
) callconv(.c) ?*GPUTexture;
pub const ReleaseGPUTextureFn = *const fn (device: *GPUDevice, texture: *GPUTexture) callconv(.c) void;

pub const CreateGPUSamplerFn = *const fn (
    device: *GPUDevice,
    create_info: *const GPUSamplerCreateInfo,
) callconv(.c) ?*GPUSampler;
pub const ReleaseGPUSamplerFn = *const fn (device: *GPUDevice, sampler: *GPUSampler) callconv(.c) void;

pub const CreateGPUGraphicsPipelineFn = *const fn (
    device: *GPUDevice,
    create_info: *const GPUGraphicsPipelineCreateInfo,
) callconv(.c) ?*GPUGraphicsPipeline;
pub const ReleaseGPUGraphicsPipelineFn = *const fn (device: *GPUDevice, pipeline: *GPUGraphicsPipeline) callconv(.c) void;

pub const BeginGPURenderPassFn = *const fn (
    cmd: *GPUCommandBuffer,
    color_target_infos: ?[*]const GPUColorTargetInfo,
    num_color_targets: u32,
    depth_stencil_target_info: ?*const anyopaque,
) callconv(.c) ?*GPURenderPass;
pub const EndGPURenderPassFn = *const fn (pass: *GPURenderPass) callconv(.c) void;

pub const DrawGPUPrimitivesFn = *const fn (
    pass: *GPURenderPass,
    num_vertices: u32,
    num_instances: u32,
    first_vertex: u32,
    first_instance: u32,
) callconv(.c) void;

pub const CreateGPUTransferBufferFn = *const fn (
    device: *GPUDevice,
    create_info: *const GPUTransferBufferCreateInfo,
) callconv(.c) ?*GPUTransferBuffer;
pub const ReleaseGPUTransferBufferFn = *const fn (device: *GPUDevice, buffer: *GPUTransferBuffer) callconv(.c) void;

pub const MapGPUTransferBufferFn = *const fn (
    device: *GPUDevice,
    buffer: *GPUTransferBuffer,
    cycle: bool,
) callconv(.c) ?*anyopaque;
pub const UnmapGPUTransferBufferFn = *const fn (device: *GPUDevice, buffer: *GPUTransferBuffer) callconv(.c) void;

pub const BeginGPUCopyPassFn = *const fn (cmd: *GPUCommandBuffer) callconv(.c) ?*GPUCopyPass;
pub const EndGPUCopyPassFn = *const fn (pass: *GPUCopyPass) callconv(.c) void;

pub const UploadToGPUBufferFn = *const fn (
    pass: *GPUCopyPass,
    source: *const GPUTransferBufferLocation,
    destination: *const GPUBufferRegion,
    cycle: bool,
) callconv(.c) void;

pub const UploadToGPUTextureFn = *const fn (
    pass: *GPUCopyPass,
    source: *const GPUTextureTransferInfo,
    destination: *const GPUTextureRegion,
    cycle: bool,
) callconv(.c) void;

pub const CopyGPUBufferToBufferFn = *const fn (
    pass: *GPUCopyPass,
    source: *const GPUBufferLocation,
    destination: *const GPUBufferLocation,
    size: u32,
    cycle: bool,
) callconv(.c) void;

pub const PushGPUUniformDataFn = *const fn (
    cmd: *GPUCommandBuffer,
    slot_index: u32,
    data: *const anyopaque,
    length: u32,
) callconv(.c) void;

pub const SetGPUViewportFn = *const fn (pass: *GPURenderPass, viewport: *const GPUViewport) callconv(.c) void;
pub const SetGPUScissorFn = *const fn (pass: *GPURenderPass, scissor: *const Rect) callconv(.c) void;

pub const BindGPUGraphicsPipelineFn = *const fn (
    pass: *GPURenderPass,
    pipeline: *GPUGraphicsPipeline,
) callconv(.c) void;

pub const BindGPUVertexStorageBuffersFn = *const fn (
    pass: *GPURenderPass,
    first_slot: u32,
    buffers: [*]const *GPUBuffer,
    num_bindings: u32,
) callconv(.c) void;

pub const BindGPUFragmentSamplersFn = *const fn (
    pass: *GPURenderPass,
    first_slot: u32,
    bindings: [*]const GPUTextureSamplerBinding,
    num_bindings: u32,
) callconv(.c) void;

pub const ClaimWindowForGPUDeviceFn = *const fn (device: *GPUDevice, window: *Window) callconv(.c) bool;
pub const ReleaseWindowFromGPUDeviceFn = *const fn (device: *GPUDevice, window: *Window) callconv(.c) void;

pub const AcquireGPUSwapchainTextureFn = *const fn (
    cmd: *GPUCommandBuffer,
    window: *Window,
    swapchain_texture: *?*GPUTexture,
    swapchain_texture_width: ?*u32,
    swapchain_texture_height: ?*u32,
) callconv(.c) bool;

/// Dispatch table populated dynamically when an SDL3 GPU driver is loaded.
pub const GpuVTable = struct {
    create_device: ?CreateGPUDeviceFn = null,
    destroy_device: ?DestroyGPUDeviceFn = null,
    acquire_command_buffer: ?AcquireGPUCommandBufferFn = null,
    submit_command_buffer: ?SubmitGPUCommandBufferFn = null,
    create_shader: ?CreateGPUShaderFn = null,
    release_shader: ?ReleaseGPUShaderFn = null,
    create_buffer: ?CreateGPUBufferFn = null,
    release_buffer: ?ReleaseGPUBufferFn = null,
    create_texture: ?CreateGPUTextureFn = null,
    release_texture: ?ReleaseGPUTextureFn = null,
    create_sampler: ?CreateGPUSamplerFn = null,
    release_sampler: ?ReleaseGPUSamplerFn = null,
    create_graphics_pipeline: ?CreateGPUGraphicsPipelineFn = null,
    release_graphics_pipeline: ?ReleaseGPUGraphicsPipelineFn = null,
    begin_render_pass: ?BeginGPURenderPassFn = null,
    end_render_pass: ?EndGPURenderPassFn = null,
    draw_primitives: ?DrawGPUPrimitivesFn = null,
    create_transfer_buffer: ?CreateGPUTransferBufferFn = null,
    release_transfer_buffer: ?ReleaseGPUTransferBufferFn = null,
    map_transfer_buffer: ?MapGPUTransferBufferFn = null,
    unmap_transfer_buffer: ?UnmapGPUTransferBufferFn = null,
    begin_copy_pass: ?BeginGPUCopyPassFn = null,
    end_copy_pass: ?EndGPUCopyPassFn = null,
    upload_to_buffer: ?UploadToGPUBufferFn = null,
    upload_to_texture: ?UploadToGPUTextureFn = null,
    copy_buffer_to_buffer: ?CopyGPUBufferToBufferFn = null,
    push_vertex_uniform_data: ?PushGPUUniformDataFn = null,
    push_fragment_uniform_data: ?PushGPUUniformDataFn = null,
    set_viewport: ?SetGPUViewportFn = null,
    set_scissor: ?SetGPUScissorFn = null,
    bind_pipeline: ?BindGPUGraphicsPipelineFn = null,
    bind_vertex_storage_buffers: ?BindGPUVertexStorageBuffersFn = null,
    bind_fragment_samplers: ?BindGPUFragmentSamplersFn = null,
    claim_window_for_gpu_device: ?ClaimWindowForGPUDeviceFn = null,
    release_window_from_gpu_device: ?ReleaseWindowFromGPUDeviceFn = null,
    acquire_swapchain_texture: ?AcquireGPUSwapchainTextureFn = null,

    /// True when every function pointer in `GpuVTable` is bound.
    pub fn isComplete(self: *const GpuVTable) bool {
        inline for (@typeInfo(GpuVTable).@"struct".field_names) |name| {
            if (@field(self, name) == null) return false;
        }
        return true;
    }
};

const testing = std.testing;

test "sdl3_abi: flags and enums match SDL3 C-ABI backing values" {
    try testing.expectEqual(@as(u32, 1 << 1), GPUShaderFormat.spirv_only.raw());
    const storage_read: GPUBufferUsageFlags = .{ .graphics_storage_read = true };
    try testing.expectEqual(@as(u32, 1 << 3), storage_read.raw());
    try testing.expectEqual(@as(u32, 0), @backingInt(GPUShaderStage.vertex));
    try testing.expectEqual(@as(u32, 1), @backingInt(GPUShaderStage.fragment));
    try testing.expectEqual(@as(u32, 2), @backingInt(GPUTextureFormat.r8_unorm));
    try testing.expectEqual(@as(u32, 52), @backingInt(GPUTextureFormat.r8g8b8a8_unorm_srgb));
    try testing.expectEqual(@as(u32, 53), @backingInt(GPUTextureFormat.b8g8r8a8_unorm_srgb));
}

test "sdl3_abi: extern structs have C-compatible sizes and zero-init VTable is incomplete" {
    try testing.expectEqual(@as(usize, 16), @sizeOf(FColor));
    try testing.expectEqual(@as(usize, 16), @sizeOf(Rect));
    try testing.expectEqual(@as(usize, 24), @sizeOf(GPUViewport));
    try testing.expectEqual(@as(usize, 12), @sizeOf(GPUBufferCreateInfo));
    try testing.expectEqual(@as(usize, 12), @sizeOf(GPUTransferBufferCreateInfo));
    try testing.expectEqual(@as(usize, 16), @sizeOf(GPUTransferBufferLocation));
    try testing.expectEqual(@as(usize, 16), @sizeOf(GPUBufferRegion));
    try testing.expectEqual(@as(usize, 16), @sizeOf(GPUBufferLocation));
    try testing.expectEqual(@as(usize, 16), @sizeOf(GPUTextureSamplerBinding));
    try testing.expectEqual(@as(usize, 64), @sizeOf(GPUColorTargetInfo));
    try testing.expectEqual(@as(usize, 0), @offsetOf(GPUTextureSamplerBinding, "texture"));
    try testing.expectEqual(@as(usize, 8), @offsetOf(GPUTextureSamplerBinding, "sampler"));
    const empty_vt: GpuVTable = .{};
    try testing.expect(!empty_vt.isComplete());
}

test {
    _ = pipeline_abi;
}
