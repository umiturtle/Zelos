//! SDL3 GPU frame command encoder for finalized `zelos_draw.DrawList` frames.
//!
//! `GpuBackend` owns two persistent storage buffers (`QuadInstance[]`,
//! `ClipRect[]`) plus matching upload transfer buffers. A frame maps the
//! transfer buffers, copies the painter-ordered quads and clip table, records a
//! copy pass, then records one render pass: viewport, scissor, pipeline and
//! storage-buffer binds, an unblended opaque draw, and a premultiplied-alpha
//! draw in sorted painter order.
//!
//! All SDL3 calls go through `sdl3_abi.GpuVTable`, so tests drive a recording
//! mock and steady-state frames never touch the heap.
const std = @import("std");
const agora = @import("agora_core");
const draw = @import("zelos_draw");
const abi = @import("sdl3_abi.zig");

/// Two instanced triangles per quad.
pub const vertices_per_quad: u32 = 6;

/// Storage buffers are created with `SDL_GPU_BUFFERUSAGE_GRAPHICS_STORAGE_READ`.
pub const storage_usage: u32 = (abi.GPUBufferUsageFlags{ .graphics_storage_read = true }).raw();

pub const min_buffer_bytes: u32 = 4096;

pub const GpuError = error{
    IncompleteVTable,
    DrawListNotFinalized,
    InvalidClipId,
    MissingPipeline,
    BufferSizeOverflow,
    BufferCreateFailed,
    TransferBufferCreateFailed,
    MapFailed,
    CopyPassFailed,
    RenderPassFailed,
    AcquireFailed,
    SubmitFailed,
};

pub const FrameOptions = struct {
    color_target: *abi.GPUTexture,
    viewport: abi.GPUViewport,
    clear_color: abi.FColor = .{},
    load_op: abi.GPULoadOp = .clear,
    store_op: abi.GPUStoreOp = .store,
    /// Optional explicit scissor; defaults to the viewport rectangle.
    scissor: ?abi.Rect = null,
    /// Pipeline without blending (opaque prefix).
    opaque_pipeline: ?*abi.GPUGraphicsPipeline = null,
    /// Pipeline with premultiplied alpha blending (sorted alpha pass).
    alpha_pipeline: ?*abi.GPUGraphicsPipeline = null,
    glyph_atlas: ?abi.GPUTextureSamplerBinding = null,
};

pub const FrameReport = struct {
    frame_index: u64 = 0,
    opaque_quads: u32 = 0,
    alpha_quads: u32 = 0,
    clip_rects: u32 = 0,
    command_buffers: u32 = 0,
    uploads: u32 = 0,
    draw_calls: u32 = 0,
    bytes_uploaded: u64 = 0,
    resources_created: u32 = 0,
    submitted: bool = false,
};

/// Reusable SDL3 GPU command encoder bound to one device and vtable.
pub const GpuBackend = struct {
    vtable: abi.GpuVTable,
    device: *abi.GPUDevice,
    quad_buffer: ?*abi.GPUBuffer = null,
    clip_buffer: ?*abi.GPUBuffer = null,
    quad_transfer: ?*abi.GPUTransferBuffer = null,
    clip_transfer: ?*abi.GPUTransferBuffer = null,
    quad_bytes: u32 = 0,
    clip_bytes: u32 = 0,
    frame_index: u64 = 0,
    last_report: ?FrameReport = null,

    pub fn init(vtable: abi.GpuVTable, device: *abi.GPUDevice) GpuError!GpuBackend {
        if (!vtable.isComplete()) return error.IncompleteVTable;
        return .{ .vtable = vtable, .device = device };
    }

    pub fn deinit(self: *GpuBackend) void {
        self.releaseQuadResources();
        self.releaseClipResources();
    }

    pub inline fn framesEncoded(self: *const GpuBackend) u64 {
        return self.frame_index;
    }

    pub inline fn lastFrame(self: *const GpuBackend) ?FrameReport {
        return self.last_report;
    }

    /// Encodes and submits one frame. Validates the draw list before touching
    /// the GPU, and reuses pre-sized buffers after the first matching frame.
    pub fn encodeFrame(self: *GpuBackend, list: *const draw.DrawList, opts: FrameOptions) GpuError!FrameReport {
        if (!list.finalized) return error.DrawListNotFinalized;
        const clips = list.clipRects();
        const opaques = list.opaqueQuads();
        const alphas = list.alphaQuads();
        for (opaques) |quad| {
            if (quad.clip_id >= clips.len) return error.InvalidClipId;
        }
        for (alphas) |quad| {
            if (quad.clip_id >= clips.len) return error.InvalidClipId;
        }

        const opaque_count: u32 = @intCast(opaques.len);
        const alpha_count: u32 = @intCast(alphas.len);
        const pipeline_opaque = opts.opaque_pipeline orelse opts.alpha_pipeline;
        const pipeline_alpha = opts.alpha_pipeline orelse opts.opaque_pipeline;
        if (opaque_count > 0 and pipeline_opaque == null) return error.MissingPipeline;
        if (alpha_count > 0 and pipeline_alpha == null) return error.MissingPipeline;

        var report: FrameReport = .{
            .frame_index = self.frame_index,
            .opaque_quads = opaque_count,
            .alpha_quads = alpha_count,
            .clip_rects = @intCast(clips.len),
        };
        report.resources_created = try self.ensureCapacity(opaques.len + alphas.len, clips.len);

        const cmd = self.vtable.acquire_command_buffer.?(self.device) orelse return error.AcquireFailed;
        report.command_buffers = 1;

        if (opaques.len + alphas.len + clips.len > 0) {
            try self.recordCopies(cmd, opaques, alphas, clips, &report);
        }

        const target: abi.GPUColorTargetInfo = .{
            .texture = opts.color_target,
            .clear_color = opts.clear_color,
            .load_op = opts.load_op,
            .store_op = opts.store_op,
        };
        var targets = [1]abi.GPUColorTargetInfo{target};
        const pass = self.vtable.begin_render_pass.?(cmd, &targets, targets.len, null) orelse return error.RenderPassFailed;
        self.vtable.set_viewport.?(pass, &opts.viewport);
        var scissor = opts.scissor orelse viewportScissor(opts.viewport);
        self.vtable.set_scissor.?(pass, &scissor);

        if (opaque_count + alpha_count > 0) {
            var buffers = [2]*abi.GPUBuffer{ self.quad_buffer.?, self.clip_buffer.? };
            self.vtable.bind_vertex_storage_buffers.?(pass, 0, &buffers, buffers.len);
            if (opts.glyph_atlas) |atlas| {
                var samplers = [1]abi.GPUTextureSamplerBinding{atlas};
                self.vtable.bind_fragment_samplers.?(pass, 0, &samplers, samplers.len);
            }
            if (opaque_count > 0) {
                self.vtable.bind_pipeline.?(pass, pipeline_opaque.?);
                var run_scissor = scissorForRun(clips, opaques, scissor);
                self.vtable.set_scissor.?(pass, &run_scissor);
                self.vtable.draw_primitives.?(pass, vertices_per_quad, opaque_count, 0, 0);
                report.draw_calls += 1;
            }
            if (alpha_count > 0) {
                self.vtable.bind_pipeline.?(pass, pipeline_alpha.?);
                var run_scissor = scissorForRun(clips, alphas, scissor);
                self.vtable.set_scissor.?(pass, &run_scissor);
                self.vtable.draw_primitives.?(pass, vertices_per_quad, alpha_count, 0, opaque_count);
                report.draw_calls += 1;
            }
        }

        self.vtable.end_render_pass.?(pass);
        if (!self.vtable.submit_command_buffer.?(cmd)) return error.SubmitFailed;
        report.submitted = true;
        self.frame_index += 1;
        self.last_report = report;
        return report;
    }

    fn ensureCapacity(self: *GpuBackend, quad_count: usize, clip_count: usize) GpuError!u32 {
        var created: u32 = 0;
        if (quad_count > 0) {
            const needed = try nextCapacity(quad_count * @sizeOf(agora.QuadInstance));
            if (needed > self.quad_bytes) {
                self.releaseQuadResources();
                self.quad_buffer = self.vtable.create_buffer.?(self.device, &.{
                    .usage = storage_usage,
                    .size = needed,
                }) orelse return error.BufferCreateFailed;
                created += 1;
                self.quad_transfer = self.vtable.create_transfer_buffer.?(self.device, &.{
                    .usage = .upload,
                    .size = needed,
                }) orelse {
                    self.releaseQuadResources();
                    return error.TransferBufferCreateFailed;
                };
                created += 1;
                self.quad_bytes = needed;
            }
        }
        if (clip_count > 0) {
            const needed = try nextCapacity(clip_count * @sizeOf(agora.ClipRect));
            if (needed > self.clip_bytes) {
                self.releaseClipResources();
                self.clip_buffer = self.vtable.create_buffer.?(self.device, &.{
                    .usage = storage_usage,
                    .size = needed,
                }) orelse return error.BufferCreateFailed;
                created += 1;
                self.clip_transfer = self.vtable.create_transfer_buffer.?(self.device, &.{
                    .usage = .upload,
                    .size = needed,
                }) orelse {
                    self.releaseClipResources();
                    return error.TransferBufferCreateFailed;
                };
                created += 1;
                self.clip_bytes = needed;
            }
        }
        return created;
    }

    fn recordCopies(
        self: *GpuBackend,
        cmd: *abi.GPUCommandBuffer,
        opaques: []const agora.QuadInstance,
        alphas: []const agora.QuadInstance,
        clips: []const agora.ClipRect,
        report: *FrameReport,
    ) GpuError!void {
        const copy_pass = self.vtable.begin_copy_pass.?(cmd) orelse return error.CopyPassFailed;
        const quad_stride = @sizeOf(agora.QuadInstance);
        if (opaques.len + alphas.len > 0) {
            const quad_transfer = self.quad_transfer.?;
            const quad_buffer = self.quad_buffer.?;
            const mapped = self.vtable.map_transfer_buffer.?(self.device, quad_transfer, false) orelse
                return error.MapFailed;
            const bytes: [*]u8 = @ptrCast(mapped);
            const opaque_bytes = std.mem.sliceAsBytes(opaques);
            const alpha_bytes = std.mem.sliceAsBytes(alphas);
            if (opaque_bytes.len > 0) @memcpy(bytes[0..opaque_bytes.len], opaque_bytes);
            if (alpha_bytes.len > 0) @memcpy(bytes[opaque_bytes.len..][0..alpha_bytes.len], alpha_bytes);
            self.vtable.unmap_transfer_buffer.?(self.device, quad_transfer);
            const alpha_offset: u32 = @intCast(opaque_bytes.len);
            if (opaque_bytes.len > 0) {
                self.recordUpload(copy_pass, quad_transfer, 0, quad_buffer, 0, @intCast(opaque_bytes.len));
                report.uploads += 1;
            }
            if (alpha_bytes.len > 0) {
                self.recordUpload(copy_pass, quad_transfer, alpha_offset, quad_buffer, alpha_offset, @intCast(alpha_bytes.len));
                report.uploads += 1;
            }
        }
        if (clips.len > 0) {
            const clip_transfer = self.clip_transfer.?;
            const clip_buffer = self.clip_buffer.?;
            const mapped = self.vtable.map_transfer_buffer.?(self.device, clip_transfer, false) orelse
                return error.MapFailed;
            const bytes: [*]u8 = @ptrCast(mapped);
            const clip_bytes = std.mem.sliceAsBytes(clips);
            if (clip_bytes.len > 0) @memcpy(bytes[0..clip_bytes.len], clip_bytes);
            self.vtable.unmap_transfer_buffer.?(self.device, clip_transfer);
            self.recordUpload(copy_pass, clip_transfer, 0, clip_buffer, 0, @intCast(clip_bytes.len));
            report.uploads += 1;
        }
        const uploaded = (opaques.len + alphas.len) * quad_stride + clips.len * @sizeOf(agora.ClipRect);
        report.bytes_uploaded += uploaded;
        self.vtable.end_copy_pass.?(copy_pass);
    }

    fn recordUpload(
        self: *GpuBackend,
        copy_pass: *abi.GPUCopyPass,
        transfer: *abi.GPUTransferBuffer,
        transfer_offset: u32,
        buffer: *abi.GPUBuffer,
        buffer_offset: u32,
        size: u32,
    ) void {
        var source: abi.GPUTransferBufferLocation = .{ .transfer_buffer = transfer, .offset = transfer_offset };
        var destination: abi.GPUBufferRegion = .{ .buffer = buffer, .offset = buffer_offset, .size = size };
        self.vtable.upload_to_buffer.?(copy_pass, &source, &destination, false);
    }

    fn releaseQuadResources(self: *GpuBackend) void {
        if (self.quad_transfer) |transfer| self.vtable.release_transfer_buffer.?(self.device, transfer);
        if (self.quad_buffer) |buffer| self.vtable.release_buffer.?(self.device, buffer);
        self.quad_transfer = null;
        self.quad_buffer = null;
        self.quad_bytes = 0;
    }

    fn releaseClipResources(self: *GpuBackend) void {
        if (self.clip_transfer) |transfer| self.vtable.release_transfer_buffer.?(self.device, transfer);
        if (self.clip_buffer) |buffer| self.vtable.release_buffer.?(self.device, buffer);
        self.clip_transfer = null;
        self.clip_buffer = null;
        self.clip_bytes = 0;
    }
};

/// Alias emphasizing the per-frame command-encoding role.
pub const FrameEncoder = GpuBackend;

fn nextCapacity(needed: usize) GpuError!u32 {
    if (needed == 0) return 0;
    if (needed > std.math.maxInt(u32)) return error.BufferSizeOverflow;
    const raw: u32 = @intCast(needed);
    return std.math.ceilPowerOfTwo(u32, @max(raw, min_buffer_bytes)) catch error.BufferSizeOverflow;
}

/// Converts the viewport rectangle into a conservative pixel scissor.
pub fn viewportScissor(viewport: abi.GPUViewport) abi.Rect {
    const x0 = std.math.lossyCast(i32, @floor(viewport.x));
    const y0 = std.math.lossyCast(i32, @floor(viewport.y));
    const x1 = std.math.lossyCast(i32, @ceil(viewport.x + viewport.w));
    const y1 = std.math.lossyCast(i32, @ceil(viewport.y + viewport.h));
    return rectFromEdges(x0, y0, x1, y1);
}

/// Union of every clip referenced by `quads`, clamped to `fallback`.
pub fn scissorForRun(clips: []const agora.ClipRect, quads: []const agora.QuadInstance, fallback: abi.Rect) abi.Rect {
    var union_rect: ?abi.Rect = null;
    for (quads) |quad| {
        if (quad.clip_id >= clips.len) continue;
        const rect = clipScissor(clips[quad.clip_id]);
        union_rect = if (union_rect) |current| rectUnion(current, rect) else rect;
    }
    const result = union_rect orelse return fallback;
    const x0 = @max(result.x, fallback.x);
    const y0 = @max(result.y, fallback.y);
    const result_x1: i64 = @as(i64, result.x) + @as(i64, result.w);
    const result_y1: i64 = @as(i64, result.y) + @as(i64, result.h);
    const fallback_x1: i64 = @as(i64, fallback.x) + @as(i64, fallback.w);
    const fallback_y1: i64 = @as(i64, fallback.y) + @as(i64, fallback.h);
    return rectFromEdges(x0, y0, @min(result_x1, fallback_x1), @min(result_y1, fallback_y1));
}

fn clipScissor(clip: agora.ClipRect) abi.Rect {
    const x0 = std.math.lossyCast(i32, @floor(clip.x0));
    const y0 = std.math.lossyCast(i32, @floor(clip.y0));
    const x1 = std.math.lossyCast(i32, @ceil(clip.x1));
    const y1 = std.math.lossyCast(i32, @ceil(clip.y1));
    return rectFromEdges(x0, y0, x1, y1);
}

fn rectUnion(a: abi.Rect, b: abi.Rect) abi.Rect {
    const x0 = @min(@as(i64, a.x), @as(i64, b.x));
    const y0 = @min(@as(i64, a.y), @as(i64, b.y));
    const x1 = @max(@as(i64, a.x) + @as(i64, a.w), @as(i64, b.x) + @as(i64, b.w));
    const y1 = @max(@as(i64, a.y) + @as(i64, a.h), @as(i64, b.y) + @as(i64, b.h));
    return rectFromEdges(x0, y0, x1, y1);
}

fn rectFromEdges(x0: i64, y0: i64, x1: i64, y1: i64) abi.Rect {
    const w = std.math.clamp(x1 - x0, 0, std.math.maxInt(i32));
    const h = std.math.clamp(y1 - y0, 0, std.math.maxInt(i32));
    return .{
        .x = std.math.lossyCast(i32, x0),
        .y = std.math.lossyCast(i32, y0),
        .w = @intCast(w),
        .h = @intCast(h),
    };
}

test {
    _ = @import("sdl3_gpu_test.zig");
}
