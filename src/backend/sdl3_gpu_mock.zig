//! Recording `sdl3_abi.GpuVTable` test double for `GpuBackend`.
//!
//! Every command-buffer, buffer/transfer creation, map/unmap, copy/upload,
//! render pass, viewport/scissor, bind, draw, and submit call is appended to a
//! fixed-size call log. Handles are stable pointers into the mock, and mapped
//! transfer buffers expose per-slot arenas so tests can verify uploaded bytes.
const std = @import("std");
const abi = @import("sdl3_abi.zig");

pub const max_calls: usize = 512;
pub const max_buffers: usize = 8;
pub const max_transfers: usize = 8;
pub const arena_slot_bytes: usize = 8192;

pub const BufferCreate = struct {
    usage: u32,
    size: u32,
    index: usize,
};

pub const TransferCreate = struct {
    usage: abi.GPUTransferBufferUsage,
    size: u32,
    index: usize,
};

pub const MapCall = struct {
    index: usize,
    cycle: bool,
};

pub const UploadCall = struct {
    transfer_index: usize,
    buffer_index: usize,
    transfer_offset: u32,
    buffer_offset: u32,
    size: u32,
};

pub const CopyCall = struct {
    source_offset: u32,
    destination_offset: u32,
    size: u32,
    cycle: bool,
};

pub const RenderBegin = struct {
    clear_color: abi.FColor,
    load_op: abi.GPULoadOp,
    num_color_targets: u32,
};

pub const BindBuffers = struct {
    first_slot: u32,
    count: u32,
    first_buffer_index: usize,
};

pub const BindSamplers = struct {
    first_slot: u32,
    count: u32,
};

pub const DrawCall = struct {
    num_vertices: u32,
    num_instances: u32,
    first_vertex: u32,
    first_instance: u32,
};

pub const Call = union(enum) {
    acquire_command_buffer,
    submit_command_buffer: bool,
    create_buffer: BufferCreate,
    release_buffer: usize,
    create_transfer_buffer: TransferCreate,
    release_transfer_buffer: usize,
    map_transfer_buffer: MapCall,
    unmap_transfer_buffer: usize,
    begin_copy_pass,
    end_copy_pass,
    upload_to_buffer: UploadCall,
    copy_buffer_to_buffer: CopyCall,
    begin_render_pass: RenderBegin,
    end_render_pass,
    set_viewport: abi.GPUViewport,
    set_scissor: abi.Rect,
    bind_pipeline: usize,
    bind_vertex_storage_buffers: BindBuffers,
    bind_fragment_samplers: BindSamplers,
    draw: DrawCall,
};

var active: ?*MockGpu = null;
var map_arenas: [max_transfers][arena_slot_bytes]u8 = @splat(@splat(0));

pub const MockGpu = struct {
    device_storage: u64 = 0,
    command_storage: u64 = 0,
    pass_storage: u64 = 0,
    copy_storage: u64 = 0,
    texture_storage: [4]u64 = @splat(0),
    pipeline_storage: [4]u64 = @splat(0),
    sampler_storage: u64 = 0,
    buffer_storage: [max_buffers]u64 = @splat(0),
    transfer_storage: [max_transfers]u64 = @splat(0),
    buffers_created: usize = 0,
    transfers_created: usize = 0,
    calls: [max_calls]Call = undefined,
    call_count: usize = 0,
    overflow: usize = 0,
    fail_create_buffer: bool = false,
    fail_create_transfer: bool = false,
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
            .copy_buffer_to_buffer = copyBufferToBuffer,
            .set_viewport = setViewport,
            .set_scissor = setScissor,
            .bind_pipeline = bindPipeline,
            .bind_vertex_storage_buffers = bindVertexStorageBuffers,
            .bind_fragment_samplers = bindFragmentSamplers,
        };
    }

    pub fn device(self: *MockGpu) *abi.GPUDevice {
        return @ptrCast(&self.device_storage);
    }

    pub fn texture(self: *MockGpu) *abi.GPUTexture {
        return @ptrCast(&self.texture_storage[0]);
    }

    pub fn pipeline(self: *MockGpu, index: usize) *abi.GPUGraphicsPipeline {
        return @ptrCast(&self.pipeline_storage[index]);
    }

    pub fn sampler(self: *MockGpu) *abi.GPUSampler {
        return @ptrCast(&self.sampler_storage);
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

    /// Reads bytes the encoder wrote into the mapped upload arena for `slot`.
    pub fn transferBytes(self: *const MockGpu, slot: usize, offset: usize, len: usize) []const u8 {
        _ = self;
        if (slot >= max_transfers or offset + len > arena_slot_bytes) return &.{};
        return map_arenas[slot][offset .. offset + len];
    }

    fn record(self: *MockGpu, call: Call) void {
        if (self.call_count >= max_calls) {
            self.overflow += 1;
            return;
        }
        self.calls[self.call_count] = call;
        self.call_count += 1;
    }

    fn bufferIndex(self: *const MockGpu, buffer: *abi.GPUBuffer) usize {
        const address = @intFromPtr(buffer);
        for (&self.buffer_storage, 0..) |*slot, index| {
            if (@intFromPtr(slot) == address) return index;
        }
        return max_buffers;
    }

    fn transferIndex(self: *const MockGpu, transfer: *abi.GPUTransferBuffer) usize {
        const address = @intFromPtr(transfer);
        for (&self.transfer_storage, 0..) |*slot, index| {
            if (@intFromPtr(slot) == address) return index;
        }
        return max_transfers;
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

    fn createShader(_: *abi.GPUDevice, _: *const abi.GPUShaderCreateInfo) callconv(.c) ?*abi.GPUShader {
        return null;
    }

    fn releaseShader(_: *abi.GPUDevice, _: *abi.GPUShader) callconv(.c) void {}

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
        self.record(.{ .release_buffer = self.bufferIndex(buffer) });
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
        self.record(.{ .release_transfer_buffer = self.transferIndex(transfer) });
    }

    fn mapTransferBuffer(
        _: *abi.GPUDevice,
        transfer: *abi.GPUTransferBuffer,
        cycle: bool,
    ) callconv(.c) ?*anyopaque {
        const self = active orelse return null;
        const index = self.transferIndex(transfer);
        self.record(.{ .map_transfer_buffer = .{ .index = index, .cycle = cycle } });
        if (self.fail_map or index >= max_transfers) return null;
        return @ptrCast(&map_arenas[index][0]);
    }

    fn unmapTransferBuffer(_: *abi.GPUDevice, transfer: *abi.GPUTransferBuffer) callconv(.c) void {
        const self = active orelse return;
        self.record(.{ .unmap_transfer_buffer = self.transferIndex(transfer) });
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
            .transfer_index = self.transferIndex(source.transfer_buffer),
            .buffer_index = self.bufferIndex(destination.buffer),
            .transfer_offset = source.offset,
            .buffer_offset = destination.offset,
            .size = destination.size,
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
        const address = @intFromPtr(bound_pipeline);
        var index: usize = 0;
        for (&self.pipeline_storage, 0..) |*slot, i| {
            if (@intFromPtr(slot) == address) index = i;
        }
        self.record(.{ .bind_pipeline = index });
    }

    fn bindVertexStorageBuffers(
        _: *abi.GPURenderPass,
        first_slot: u32,
        buffers: [*]const *abi.GPUBuffer,
        num_bindings: u32,
    ) callconv(.c) void {
        const self = active orelse return;
        const first_index = if (num_bindings > 0) self.bufferIndex(buffers[0]) else max_buffers;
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
};
