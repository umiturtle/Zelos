//! Minimal PureZig SDL 3.2 GPU C-ABI declarations (opaque handles, enums,
//! `extern struct` descriptors, and `callconv(.c)` function pointer table).
//!
//! No link-time `libSDL3` dependency: backends can bind these symbols at
//! runtime via dynamic loading or test doubles while keeping `link_libc = false`.
const std = @import("std");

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

// Transfer, copy, render-state, and bind entry points added for the frame encoder.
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

pub const CopyGPUBufferToBufferFn = *const fn (
    pass: *GPUCopyPass,
    source: *const GPUBufferLocation,
    destination: *const GPUBufferLocation,
    size: u32,
    cycle: bool,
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
    copy_buffer_to_buffer: ?CopyGPUBufferToBufferFn = null,
    set_viewport: ?SetGPUViewportFn = null,
    set_scissor: ?SetGPUScissorFn = null,
    bind_pipeline: ?BindGPUGraphicsPipelineFn = null,
    bind_vertex_storage_buffers: ?BindGPUVertexStorageBuffersFn = null,
    bind_fragment_samplers: ?BindGPUFragmentSamplersFn = null,

    /// True when every function pointer required by `GpuBackend` is bound.
    pub fn isComplete(self: *const GpuVTable) bool {
        return self.create_device != null and
            self.destroy_device != null and
            self.acquire_command_buffer != null and
            self.submit_command_buffer != null and
            self.create_shader != null and
            self.release_shader != null and
            self.create_buffer != null and
            self.release_buffer != null and
            self.begin_render_pass != null and
            self.end_render_pass != null and
            self.draw_primitives != null and
            self.create_transfer_buffer != null and
            self.release_transfer_buffer != null and
            self.map_transfer_buffer != null and
            self.unmap_transfer_buffer != null and
            self.begin_copy_pass != null and
            self.end_copy_pass != null and
            self.upload_to_buffer != null and
            self.copy_buffer_to_buffer != null and
            self.set_viewport != null and
            self.set_scissor != null and
            self.bind_pipeline != null and
            self.bind_vertex_storage_buffers != null and
            self.bind_fragment_samplers != null;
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
