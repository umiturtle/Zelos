//! Recording `sdl3_abi.GpuVTable` test double for `GpuBackend`.
//!
//! Records command-buffer, buffer/texture/sampler/shader/pipeline creation,
//! transfer map/unmap, buffer/texture upload, uniform push, render pass,
//! viewport/scissor, bind, draw, swapchain, and submit calls into a fixed-size
//! log with per-slot mapped upload arenas and captured uniform buffers.
const std = @import("std");
const abi = @import("sdl3_abi.zig");

pub const max_calls: usize = 512;
pub const max_buffers: usize = 8;
pub const max_transfers: usize = 8;
pub const max_textures: usize = 8;
pub const max_samplers: usize = 4;
pub const max_shaders: usize = 8;
pub const max_pipelines: usize = 8;
pub const arena_slot_bytes: usize = 16384;
pub const max_uniform_bytes: usize = 64;

pub const BufferCreate = struct { usage: u32, size: u32, index: usize };
pub const TransferCreate = struct { usage: abi.GPUTransferBufferUsage, size: u32, index: usize };
pub const TextureCreate = struct {
    type: abi.GPUTextureType,
    format: abi.GPUTextureFormat,
    width: u32,
    height: u32,
    layers: u32,
    index: usize,
};
pub const ShaderCreate = struct {
    stage: abi.GPUShaderStage,
    num_samplers: u32,
    num_storage_buffers: u32,
    num_uniform_buffers: u32,
    index: usize,
};
pub const PipelineCreate = struct {
    color_format: abi.GPUTextureFormat,
    enable_blend: bool,
    src_color: abi.GPUBlendFactor,
    dst_color: abi.GPUBlendFactor,
    index: usize,
};
pub const MapCall = struct { index: usize, cycle: bool };
pub const UploadCall = struct {
    transfer_index: usize,
    buffer_index: usize,
    transfer_offset: u32,
    buffer_offset: u32,
    size: u32,
};
pub const TextureUploadCall = struct {
    transfer_index: usize,
    texture_index: usize,
    layer: u32,
    x: u32,
    y: u32,
    w: u32,
    h: u32,
    pixels_per_row: u32,
    rows_per_layer: u32,
};
pub const CopyCall = struct { source_offset: u32, destination_offset: u32, size: u32, cycle: bool };
pub const UniformPush = struct { slot: u32, length: u32 };
pub const RenderBegin = struct { clear_color: abi.FColor, load_op: abi.GPULoadOp, num_color_targets: u32 };
pub const BindBuffers = struct { first_slot: u32, count: u32, first_buffer_index: usize };
pub const BindSamplers = struct { first_slot: u32, count: u32 };
pub const DrawCall = struct { num_vertices: u32, num_instances: u32, first_vertex: u32, first_instance: u32 };

pub const Call = union(enum) {
    acquire_command_buffer,
    submit_command_buffer: bool,
    create_shader: ShaderCreate,
    release_shader: usize,
    create_buffer: BufferCreate,
    release_buffer: usize,
    create_texture: TextureCreate,
    release_texture: usize,
    create_sampler: usize,
    release_sampler: usize,
    create_graphics_pipeline: PipelineCreate,
    release_graphics_pipeline: usize,
    create_transfer_buffer: TransferCreate,
    release_transfer_buffer: usize,
    map_transfer_buffer: MapCall,
    unmap_transfer_buffer: usize,
    begin_copy_pass,
    end_copy_pass,
    upload_to_buffer: UploadCall,
    upload_to_texture: TextureUploadCall,
    copy_buffer_to_buffer: CopyCall,
    push_vertex_uniform_data: UniformPush,
    push_fragment_uniform_data: UniformPush,
    begin_render_pass: RenderBegin,
    end_render_pass,
    set_viewport: abi.GPUViewport,
    set_scissor: abi.Rect,
    bind_pipeline: usize,
    bind_vertex_storage_buffers: BindBuffers,
    bind_fragment_samplers: BindSamplers,
    draw: DrawCall,
    claim_window: bool,
    release_window,
    acquire_swapchain: bool,
};

var active: ?*MockGpu = null;
var map_arenas: [max_transfers][arena_slot_bytes]u8 = @splat(@splat(0));

pub const MockGpu = struct {
    device_storage: u64 = 0,
    command_storage: u64 = 0,
    pass_storage: u64 = 0,
    copy_storage: u64 = 0,
    window_storage: u64 = 0,
    texture_storage: [max_textures]u64 = @splat(0),
    sampler_storage: [max_samplers]u64 = @splat(0),
    shader_storage: [max_shaders]u64 = @splat(0),
    pipeline_storage: [max_pipelines]u64 = @splat(0),
    buffer_storage: [max_buffers]u64 = @splat(0),
    transfer_storage: [max_transfers]u64 = @splat(0),
    buffers_created: usize = 0,
    transfers_created: usize = 0,
    textures_created: usize = 1, // slot 0 reserved for default swapchain target
    samplers_created: usize = 1, // slot 0 reserved for default test sampler
    shaders_created: usize = 0,
    pipelines_created: usize = 2, // slots 0..1 reserved for pre-built mock pipelines
    calls: [max_calls]Call = undefined,
    call_count: usize = 0,
    overflow: usize = 0,
    last_vertex_uniforms: [max_uniform_bytes]u8 = @splat(0),
    last_vertex_uniforms_len: usize = 0,
    last_fragment_uniforms: [max_uniform_bytes]u8 = @splat(0),
    last_fragment_uniforms_len: usize = 0,
    fail_create_buffer: bool = false,
    fail_create_transfer: bool = false,
    fail_create_texture: bool = false,
    fail_create_sampler: bool = false,
    fail_create_shader: bool = false,
    fail_create_pipeline_after: ?usize = null,
    fail_map: bool = false,
    fail_acquire: bool = false,
    submit_result: bool = true,

    pub fn install(self: *MockGpu) abi.GpuVTable {
        self.* = .{};
        active = self;
        @memset(std.mem.asBytes(&map_arenas), 0);
        return .{
            .create_device = createDevice,
            .destroy_device = destroyDevice,
            .acquire_command_buffer = acquireCommandBuffer,
            .submit_command_buffer = submitCommandBuffer,
            .create_shader = createShader,
            .release_shader = releaseShader,
            .create_buffer = createBuffer,
            .release_buffer = releaseBuffer,
            .create_texture = createTexture,
            .release_texture = releaseTexture,
            .create_sampler = createSampler,
            .release_sampler = releaseSampler,
            .create_graphics_pipeline = createGraphicsPipeline,
            .release_graphics_pipeline = releaseGraphicsPipeline,
            .begin_render_pass = beginRenderPass,
            .end_render_pass = endRenderPass,
            .draw_primitives = drawPrimitives,
            .create_transfer_buffer = createTransferBuffer,
            .release_transfer_buffer = releaseTransferBuffer,
            .map_transfer_buffer = mapTransferBuffer,
            .unmap_transfer_buffer = unmapTransferBuffer,
            .begin_copy_pass = beginCopyPass,
            .end_copy_pass = endCopyPass,
            .upload_to_buffer = uploadToBuffer,
            .upload_to_texture = uploadToTexture,
            .copy_buffer_to_buffer = copyBufferToBuffer,
            .push_vertex_uniform_data = pushVertexUniformData,
            .push_fragment_uniform_data = pushFragmentUniformData,
            .set_viewport = setViewport,
            .set_scissor = setScissor,
            .bind_pipeline = bindPipeline,
            .bind_vertex_storage_buffers = bindVertexStorageBuffers,
            .bind_fragment_samplers = bindFragmentSamplers,
            .claim_window_for_gpu_device = claimWindow,
            .release_window_from_gpu_device = releaseWindow,
            .acquire_swapchain_texture = acquireSwapchainTexture,
        };
    }

    pub fn device(self: *MockGpu) *abi.GPUDevice {
        return @ptrCast(&self.device_storage);
    }

    pub fn commandBuffer(self: *MockGpu) *abi.GPUCommandBuffer {
        return @ptrCast(&self.command_storage);
    }

    pub fn window(self: *MockGpu) *abi.Window {
        return @ptrCast(&self.window_storage);
    }

    pub fn texture(self: *MockGpu) *abi.GPUTexture {
        return @ptrCast(&self.texture_storage[0]);
    }

    pub fn pipeline(self: *MockGpu, index: usize) *abi.GPUGraphicsPipeline {
        return @ptrCast(&self.pipeline_storage[index]);
    }

    pub fn sampler(self: *MockGpu) *abi.GPUSampler {
        return @ptrCast(&self.sampler_storage[0]);
    }

    pub fn count(self: *const MockGpu, tag: std.meta.Tag(Call)) usize {
        var total: usize = 0;
        for (self.calls[0..self.call_count]) |call| {
            if (std.meta.activeTag(call) == tag) total += 1;
        }
        return total;
    }

    pub fn nth(self: *const MockGpu, tag: std.meta.Tag(Call), index: usize) ?Call {
        var seen: usize = 0;
        for (self.calls[0..self.call_count]) |call| {
            if (std.meta.activeTag(call) != tag) continue;
            if (seen == index) return call;
            seen += 1;
        }
        return null;
    }

    pub fn transferBytes(self: *const MockGpu, slot: usize, offset: usize, len: usize) []const u8 {
        _ = self;
        if (slot >= max_transfers or offset + len > arena_slot_bytes) return &.{};
        return map_arenas[slot][offset .. offset + len];
    }

    pub fn vertexUniformBytes(self: *const MockGpu) []const u8 {
        return self.last_vertex_uniforms[0..self.last_vertex_uniforms_len];
    }

    pub fn fragmentUniformBytes(self: *const MockGpu) []const u8 {
        return self.last_fragment_uniforms[0..self.last_fragment_uniforms_len];
    }

    fn record(self: *MockGpu, call: Call) void {
        if (self.call_count >= max_calls) {
            self.overflow += 1;
            return;
        }
        self.calls[self.call_count] = call;
        self.call_count += 1;
    }

    fn slotIndex(comptime N: usize, storage: *const [N]u64, ptr: *const anyopaque) usize {
        const address = @intFromPtr(ptr);
        for (storage, 0..) |*slot, i| {
            if (@intFromPtr(slot) == address) return i;
        }
        return N;
    }

    fn createDevice(_: u32, _: bool, _: ?[*:0]const u8) callconv(.c) ?*abi.GPUDevice {
        const self = active orelse return null;
        return self.device();
    }

    fn destroyDevice(_: *abi.GPUDevice) callconv(.c) void {}

    fn acquireCommandBuffer(_: *abi.GPUDevice) callconv(.c) ?*abi.GPUCommandBuffer {
        const self = active orelse return null;
        self.record(.acquire_command_buffer);
        if (self.fail_acquire) return null;
        return @ptrCast(&self.command_storage);
    }

    fn submitCommandBuffer(_: *abi.GPUCommandBuffer) callconv(.c) bool {
        const self = active orelse return false;
        self.record(.{ .submit_command_buffer = self.submit_result });
        return self.submit_result;
    }

    fn createShader(_: *abi.GPUDevice, info: *const abi.GPUShaderCreateInfo) callconv(.c) ?*abi.GPUShader {
        const self = active orelse return null;
        const index = self.shaders_created;
        self.record(.{ .create_shader = .{
            .stage = info.stage,
            .num_samplers = info.num_samplers,
            .num_storage_buffers = info.num_storage_buffers,
            .num_uniform_buffers = info.num_uniform_buffers,
            .index = index,
        } });
        if (self.fail_create_shader or index >= max_shaders) return null;
        self.shaders_created += 1;
        return @ptrCast(&self.shader_storage[index]);
    }

    fn releaseShader(_: *abi.GPUDevice, shader: *abi.GPUShader) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .release_shader = slotIndex(max_shaders, &self.shader_storage, shader) });
    }

    fn createBuffer(_: *abi.GPUDevice, info: *const abi.GPUBufferCreateInfo) callconv(.c) ?*abi.GPUBuffer {
        const self = active orelse return null;
        const index = self.buffers_created;
        self.record(.{ .create_buffer = .{ .usage = info.usage, .size = info.size, .index = index } });
        if (self.fail_create_buffer or index >= max_buffers) return null;
        self.buffers_created += 1;
        return @ptrCast(&self.buffer_storage[index]);
    }

    fn releaseBuffer(_: *abi.GPUDevice, buffer: *abi.GPUBuffer) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .release_buffer = slotIndex(max_buffers, &self.buffer_storage, buffer) });
    }

    fn createTexture(_: *abi.GPUDevice, info: *const abi.GPUTextureCreateInfo) callconv(.c) ?*abi.GPUTexture {
        const self = active orelse return null;
        const index = self.textures_created;
        self.record(.{ .create_texture = .{
            .type = info.type,
            .format = info.format,
            .width = info.width,
            .height = info.height,
            .layers = info.layer_count_or_depth,
            .index = index,
        } });
        if (self.fail_create_texture or index >= max_textures) return null;
        self.textures_created += 1;
        return @ptrCast(&self.texture_storage[index]);
    }

    fn releaseTexture(_: *abi.GPUDevice, tex: *abi.GPUTexture) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .release_texture = slotIndex(max_textures, &self.texture_storage, tex) });
    }

    fn createSampler(_: *abi.GPUDevice, _: *const abi.GPUSamplerCreateInfo) callconv(.c) ?*abi.GPUSampler {
        const self = active orelse return null;
        const index = self.samplers_created;
        self.record(.{ .create_sampler = index });
        if (self.fail_create_sampler or index >= max_samplers) return null;
        self.samplers_created += 1;
        return @ptrCast(&self.sampler_storage[index]);
    }

    fn releaseSampler(_: *abi.GPUDevice, smp: *abi.GPUSampler) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .release_sampler = slotIndex(max_samplers, &self.sampler_storage, smp) });
    }

    fn createGraphicsPipeline(
        _: *abi.GPUDevice,
        info: *const abi.GPUGraphicsPipelineCreateInfo,
    ) callconv(.c) ?*abi.GPUGraphicsPipeline {
        const self = active orelse return null;
        const created_so_far = self.pipelines_created - 2;
        const index = self.pipelines_created;
        const target = if (info.target_info.color_target_descriptions) |desc|
            desc[0]
        else
            abi.GPUColorTargetDescription{ .format = .invalid };
        self.record(.{ .create_graphics_pipeline = .{
            .color_format = target.format,
            .enable_blend = target.blend_state.enable_blend,
            .src_color = target.blend_state.src_color_blendfactor,
            .dst_color = target.blend_state.dst_color_blendfactor,
            .index = index,
        } });
        if (self.fail_create_pipeline_after) |limit| {
            if (created_so_far >= limit) return null;
        }
        if (index >= max_pipelines) return null;
        self.pipelines_created += 1;
        return @ptrCast(&self.pipeline_storage[index]);
    }

    fn releaseGraphicsPipeline(_: *abi.GPUDevice, pipe: *abi.GPUGraphicsPipeline) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .release_graphics_pipeline = slotIndex(max_pipelines, &self.pipeline_storage, pipe) });
    }

    fn beginRenderPass(
        _: *abi.GPUCommandBuffer,
        targets: ?[*]const abi.GPUColorTargetInfo,
        num_targets: u32,
        _: ?*const anyopaque,
    ) callconv(.c) ?*abi.GPURenderPass {
        const self = active orelse return null;
        const first = if (targets) |list| list[0] else abi.GPUColorTargetInfo{ .texture = @ptrCast(&self.texture_storage[0]) };
        self.record(.{ .begin_render_pass = .{
            .clear_color = first.clear_color,
            .load_op = first.load_op,
            .num_color_targets = num_targets,
        } });
        return @ptrCast(&self.pass_storage);
    }

    fn endRenderPass(_: *abi.GPURenderPass) callconv(.c) void {
        const self = active orelse return;
        self.record(.end_render_pass);
    }

    fn drawPrimitives(
        _: *abi.GPURenderPass,
        num_vertices: u32,
        num_instances: u32,
        first_vertex: u32,
        first_instance: u32,
    ) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .draw = .{
            .num_vertices = num_vertices,
            .num_instances = num_instances,
            .first_vertex = first_vertex,
            .first_instance = first_instance,
        } });
    }

    fn createTransferBuffer(
        _: *abi.GPUDevice,
        info: *const abi.GPUTransferBufferCreateInfo,
    ) callconv(.c) ?*abi.GPUTransferBuffer {
        const self = active orelse return null;
        const index = self.transfers_created;
        self.record(.{ .create_transfer_buffer = .{ .usage = info.usage, .size = info.size, .index = index } });
        if (self.fail_create_transfer or index >= max_transfers) return null;
        self.transfers_created += 1;
        return @ptrCast(&self.transfer_storage[index]);
    }

    fn releaseTransferBuffer(_: *abi.GPUDevice, transfer: *abi.GPUTransferBuffer) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .release_transfer_buffer = slotIndex(max_transfers, &self.transfer_storage, transfer) });
    }

    fn mapTransferBuffer(
        _: *abi.GPUDevice,
        transfer: *abi.GPUTransferBuffer,
        cycle: bool,
    ) callconv(.c) ?*anyopaque {
        const self = active orelse return null;
        const index = slotIndex(max_transfers, &self.transfer_storage, transfer);
        self.record(.{ .map_transfer_buffer = .{ .index = index, .cycle = cycle } });
        if (self.fail_map or index >= max_transfers) return null;
        return @ptrCast(&map_arenas[index][0]);
    }

    fn unmapTransferBuffer(_: *abi.GPUDevice, transfer: *abi.GPUTransferBuffer) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .unmap_transfer_buffer = slotIndex(max_transfers, &self.transfer_storage, transfer) });
    }

    fn beginCopyPass(_: *abi.GPUCommandBuffer) callconv(.c) ?*abi.GPUCopyPass {
        const self = active orelse return null;
        self.record(.begin_copy_pass);
        return @ptrCast(&self.copy_storage);
    }

    fn endCopyPass(_: *abi.GPUCopyPass) callconv(.c) void {
        const self = active orelse return;
        self.record(.end_copy_pass);
    }

    fn uploadToBuffer(
        _: *abi.GPUCopyPass,
        source: *const abi.GPUTransferBufferLocation,
        destination: *const abi.GPUBufferRegion,
        _: bool,
    ) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .upload_to_buffer = .{
            .transfer_index = slotIndex(max_transfers, &self.transfer_storage, source.transfer_buffer),
            .buffer_index = slotIndex(max_buffers, &self.buffer_storage, destination.buffer),
            .transfer_offset = source.offset,
            .buffer_offset = destination.offset,
            .size = destination.size,
        } });
    }

    fn uploadToTexture(
        _: *abi.GPUCopyPass,
        source: *const abi.GPUTextureTransferInfo,
        destination: *const abi.GPUTextureRegion,
        _: bool,
    ) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .upload_to_texture = .{
            .transfer_index = slotIndex(max_transfers, &self.transfer_storage, source.transfer_buffer),
            .texture_index = slotIndex(max_textures, &self.texture_storage, destination.texture),
            .layer = destination.layer,
            .x = destination.x,
            .y = destination.y,
            .w = destination.w,
            .h = destination.h,
            .pixels_per_row = source.pixels_per_row,
            .rows_per_layer = source.rows_per_layer,
        } });
    }

    fn copyBufferToBuffer(
        _: *abi.GPUCopyPass,
        source: *const abi.GPUBufferLocation,
        destination: *const abi.GPUBufferLocation,
        size: u32,
        cycle: bool,
    ) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .copy_buffer_to_buffer = .{
            .source_offset = source.offset,
            .destination_offset = destination.offset,
            .size = size,
            .cycle = cycle,
        } });
    }

    fn pushVertexUniformData(
        _: *abi.GPUCommandBuffer,
        slot_index: u32,
        data: *const anyopaque,
        length: u32,
    ) callconv(.c) void {
        const self = active orelse return;
        const copy_len = @min(@as(usize, length), max_uniform_bytes);
        const src: [*]const u8 = @ptrCast(data);
        @memcpy(self.last_vertex_uniforms[0..copy_len], src[0..copy_len]);
        self.last_vertex_uniforms_len = copy_len;
        self.record(.{ .push_vertex_uniform_data = .{ .slot = slot_index, .length = length } });
    }

    fn pushFragmentUniformData(
        _: *abi.GPUCommandBuffer,
        slot_index: u32,
        data: *const anyopaque,
        length: u32,
    ) callconv(.c) void {
        const self = active orelse return;
        const copy_len = @min(@as(usize, length), max_uniform_bytes);
        const src: [*]const u8 = @ptrCast(data);
        @memcpy(self.last_fragment_uniforms[0..copy_len], src[0..copy_len]);
        self.last_fragment_uniforms_len = copy_len;
        self.record(.{ .push_fragment_uniform_data = .{ .slot = slot_index, .length = length } });
    }

    fn setViewport(_: *abi.GPURenderPass, viewport: *const abi.GPUViewport) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .set_viewport = viewport.* });
    }

    fn setScissor(_: *abi.GPURenderPass, scissor: *const abi.Rect) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .set_scissor = scissor.* });
    }

    fn bindPipeline(_: *abi.GPURenderPass, bound_pipeline: *abi.GPUGraphicsPipeline) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .bind_pipeline = slotIndex(max_pipelines, &self.pipeline_storage, bound_pipeline) });
    }

    fn bindVertexStorageBuffers(
        _: *abi.GPURenderPass,
        first_slot: u32,
        buffers: [*]const *abi.GPUBuffer,
        num_bindings: u32,
    ) callconv(.c) void {
        const self = active orelse return;
        const first_index = if (num_bindings > 0)
            slotIndex(max_buffers, &self.buffer_storage, buffers[0])
        else
            max_buffers;
        self.record(.{ .bind_vertex_storage_buffers = .{
            .first_slot = first_slot,
            .count = num_bindings,
            .first_buffer_index = first_index,
        } });
    }

    fn bindFragmentSamplers(
        _: *abi.GPURenderPass,
        first_slot: u32,
        bindings: [*]const abi.GPUTextureSamplerBinding,
        num_bindings: u32,
    ) callconv(.c) void {
        _ = bindings;
        const self = active orelse return;
        self.record(.{ .bind_fragment_samplers = .{ .first_slot = first_slot, .count = num_bindings } });
    }

    fn claimWindow(_: *abi.GPUDevice, _: *abi.Window) callconv(.c) bool {
        const self = active orelse return false;
        self.record(.{ .claim_window = true });
        return true;
    }

    fn releaseWindow(_: *abi.GPUDevice, _: *abi.Window) callconv(.c) void {
        const self = active orelse return;
        self.record(.release_window);
    }

    fn acquireSwapchainTexture(
        _: *abi.GPUCommandBuffer,
        _: *abi.Window,
        out_tex: *?*abi.GPUTexture,
        out_w: ?*u32,
        out_h: ?*u32,
    ) callconv(.c) bool {
        const self = active orelse return false;
        out_tex.* = self.texture();
        if (out_w) |w| w.* = 800;
        if (out_h) |h| h.* = 600;
        self.record(.{ .acquire_swapchain = true });
        return true;
    }
};
