//! Mock-vtable tests for the SDL3 GPU frame command encoder.
const std = @import("std");
const agora = @import("agora_core");
const draw = @import("zelos_draw");
const abi = @import("sdl3_abi.zig");
const gpu = @import("sdl3_gpu.zig");
const mock_mod = @import("sdl3_gpu_mock.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const GpuBackend = gpu.GpuBackend;
const MockGpu = mock_mod.MockGpu;

const viewport: abi.GPUViewport = .{ .x = 0, .y = 0, .w = 800, .h = 600 };

fn buildStyledFrame(allocator: Allocator) !draw.DrawList {
    var list = draw.DrawList.init();
    errdefer list.deinit(allocator);
    try list.pushRect(allocator, .{ .rect = .{ 0, 0, 800, 600 }, .color_tl = agora.Color.black });
    try list.pushRect(allocator, .{ .rect = .{ 10, 10, 100, 50 }, .color_tl = agora.Color.white });
    const wide = try list.pushClip(allocator, .{ .x0 = 0, .y0 = 0, .x1 = 400, .y1 = 300 });
    try testing.expectEqual(@as(u16, 1), wide);
    try list.pushRect(allocator, .{ .rect = .{ 20, 20, 100, 100 }, .color_tl = agora.Color.rgba(255, 0, 0, 128) });
    list.popClip();
    _ = try list.pushClip(allocator, .{ .x0 = 50, .y0 = 50, .x1 = 60, .y1 = 60 });
    try list.pushRect(allocator, .{ .rect = .{ 50, 50, 10, 10 }, .color_tl = agora.Color.rgba(0, 0, 255, 128) });
    list.popClip();
    list.finalize();
    return list;
}

fn buildQuadFrame(allocator: Allocator, quad_count: usize) !draw.DrawList {
    var list = draw.DrawList.init();
    errdefer list.deinit(allocator);
    for (0..quad_count) |i| {
        try list.pushRect(allocator, .{
            .rect = .{ @floatFromInt(i % 32), 0, 8, 8 },
            .color_tl = agora.Color.white,
        });
    }
    list.finalize();
    return list;
}

fn options(mock: *MockGpu) gpu.FrameOptions {
    return .{
        .color_target = mock.texture(),
        .viewport = viewport,
        .clear_color = .{ .r = 0.1, .g = 0.2, .b = 0.3, .a = 1.0 },
        .opaque_pipeline = mock.pipeline(0),
        .alpha_pipeline = mock.pipeline(1),
        .glyph_atlas = .{ .texture = mock.texture(), .sampler = mock.sampler() },
    };
}

test "gpu: ABI descriptors for encoder calls keep C sizes" {
    try testing.expectEqual(@as(usize, 16), @sizeOf(abi.GPUTransferBufferLocation));
    try testing.expectEqual(@as(usize, 16), @sizeOf(abi.GPUBufferRegion));
    try testing.expectEqual(@as(usize, 16), @sizeOf(abi.GPUBufferLocation));
    try testing.expectEqual(@as(usize, 64), @sizeOf(abi.GPUColorTargetInfo));
    try testing.expectEqual(@as(u32, 1 << 3), gpu.storage_usage);
    try testing.expectEqual(@as(u32, 6), gpu.vertices_per_quad);
}

test "gpu: full frame records uploads, scissor, binds, and both draws" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    const vtable = mock.install();
    var backend = try GpuBackend.init(vtable, mock.device());
    defer backend.deinit();

    var list = try buildStyledFrame(allocator);
    defer list.deinit(allocator);

    const report = try backend.encodeFrame(&list, options(&mock));
    try testing.expectEqual(@as(u32, 2), report.opaque_quads);
    try testing.expectEqual(@as(u32, 2), report.alpha_quads);
    try testing.expectEqual(@as(u32, 3), report.clip_rects);
    try testing.expectEqual(@as(u32, 1), report.command_buffers);
    try testing.expectEqual(@as(u32, 3), report.uploads);
    try testing.expectEqual(@as(u32, 2), report.draw_calls);
    try testing.expectEqual(@as(u64, 304), report.bytes_uploaded);
    try testing.expectEqual(@as(u32, 4), report.resources_created);
    try testing.expect(report.submitted);

    try testing.expectEqual(@as(usize, 2), mock.count(.create_buffer));
    try testing.expectEqual(@as(usize, 2), mock.count(.create_transfer_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.acquire_command_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.begin_copy_pass));
    try testing.expectEqual(@as(usize, 1), mock.count(.end_copy_pass));
    try testing.expectEqual(@as(usize, 3), mock.count(.upload_to_buffer));
    try testing.expectEqual(@as(usize, 2), mock.count(.map_transfer_buffer));
    try testing.expectEqual(@as(usize, 2), mock.count(.unmap_transfer_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.begin_render_pass));
    try testing.expectEqual(@as(usize, 1), mock.count(.set_viewport));
    try testing.expectEqual(@as(usize, 3), mock.count(.set_scissor));
    try testing.expectEqual(@as(usize, 1), mock.count(.bind_vertex_storage_buffers));
    try testing.expectEqual(@as(usize, 1), mock.count(.bind_fragment_samplers));
    try testing.expectEqual(@as(usize, 2), mock.count(.bind_pipeline));
    try testing.expectEqual(@as(usize, 2), mock.count(.draw));
    try testing.expectEqual(@as(usize, 1), mock.count(.end_render_pass));
    try testing.expectEqual(@as(usize, 1), mock.count(.submit_command_buffer));

    const buffer = mock.nth(.create_buffer, 0).?.create_buffer;
    try testing.expectEqual(gpu.storage_usage, buffer.usage);
    try testing.expectEqual(gpu.min_buffer_bytes, buffer.size);
    const render = mock.nth(.begin_render_pass, 0).?.begin_render_pass;
    try testing.expectEqual(@as(u32, 1), render.num_color_targets);
    try testing.expectEqual(abi.GPULoadOp.clear, render.load_op);
    try testing.expectEqual(@as(f32, 0.2), render.clear_color.g);

    const scissor_full = mock.nth(.set_scissor, 0).?.set_scissor;
    try testing.expectEqual(abi.Rect{ .x = 0, .y = 0, .w = 800, .h = 600 }, scissor_full);
    const scissor_alpha = mock.nth(.set_scissor, 2).?.set_scissor;
    try testing.expectEqual(abi.Rect{ .x = 0, .y = 0, .w = 400, .h = 300 }, scissor_alpha);

    const first_draw = mock.nth(.draw, 0).?.draw;
    try testing.expectEqual(@as(u32, 6), first_draw.num_vertices);
    try testing.expectEqual(@as(u32, 2), first_draw.num_instances);
    try testing.expectEqual(@as(u32, 0), first_draw.first_instance);
    const second_draw = mock.nth(.draw, 1).?.draw;
    try testing.expectEqual(@as(u32, 2), second_draw.num_instances);
    try testing.expectEqual(@as(u32, 2), second_draw.first_instance);

    const opaque_bytes = std.mem.sliceAsBytes(list.opaqueQuads());
    try testing.expectEqualSlices(u8, opaque_bytes, mock.transferBytes(0, 0, opaque_bytes.len));
    const alpha_bytes = std.mem.sliceAsBytes(list.alphaQuads());
    try testing.expectEqualSlices(u8, alpha_bytes, mock.transferBytes(0, opaque_bytes.len, alpha_bytes.len));
    const clip_bytes = std.mem.sliceAsBytes(list.clipRects());
    try testing.expectEqualSlices(u8, clip_bytes, mock.transferBytes(1, 0, clip_bytes.len));

    // Second identical frame reuses every GPU resource.
    const second = try backend.encodeFrame(&list, options(&mock));
    try testing.expectEqual(@as(u32, 0), second.resources_created);
    try testing.expectEqual(@as(u32, 2), second.draw_calls);
    try testing.expectEqual(@as(usize, 2), mock.count(.create_buffer));
    try testing.expectEqual(@as(u64, 2), backend.framesEncoded());
}

test "gpu: growing quad count recreates storage buffers and releases the old pair" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    const vtable = mock.install();
    var backend = try GpuBackend.init(vtable, mock.device());
    defer backend.deinit();

    var small = try buildQuadFrame(allocator, 1);
    defer small.deinit(allocator);
    var large = try buildQuadFrame(allocator, 100);
    defer large.deinit(allocator);

    _ = try backend.encodeFrame(&small, options(&mock));
    try testing.expectEqual(@as(usize, 2), mock.count(.create_buffer));
    const grown = try backend.encodeFrame(&large, options(&mock));
    try testing.expectEqual(@as(u32, 2), grown.resources_created);
    try testing.expectEqual(@as(usize, 3), mock.count(.create_buffer));
    try testing.expectEqual(@as(usize, 3), mock.count(.create_transfer_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.release_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.release_transfer_buffer));
    const quad_resource = mock.nth(.create_buffer, 2).?.create_buffer;
    try testing.expect(quad_resource.size >= @sizeOf(agora.QuadInstance) * 100);
}

test "gpu: empty frame clears through one render pass and submits" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    const vtable = mock.install();
    var backend = try GpuBackend.init(vtable, mock.device());
    defer backend.deinit();

    var list = draw.DrawList.init();
    defer list.deinit(allocator);
    list.finalize();

    const report = try backend.encodeFrame(&list, .{ .color_target = mock.texture(), .viewport = viewport });
    try testing.expectEqual(@as(u32, 0), report.draw_calls);
    try testing.expectEqual(@as(u32, 0), report.uploads);
    try testing.expectEqual(@as(u32, 0), report.resources_created);
    try testing.expectEqual(@as(usize, 0), mock.count(.create_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.begin_render_pass));
    try testing.expectEqual(@as(usize, 1), mock.count(.set_viewport));
    try testing.expectEqual(@as(usize, 1), mock.count(.set_scissor));
    try testing.expectEqual(@as(usize, 0), mock.count(.bind_pipeline));
    try testing.expectEqual(@as(usize, 0), mock.count(.bind_fragment_samplers));
    try testing.expectEqual(@as(usize, 0), mock.count(.draw));
    try testing.expectEqual(@as(usize, 1), mock.count(.submit_command_buffer));
}

test "gpu: validation failures never touch the GPU" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    const vtable = mock.install();
    var backend = try GpuBackend.init(vtable, mock.device());
    defer backend.deinit();
    var list = draw.DrawList.init();
    defer list.deinit(allocator);

    try testing.expectError(error.DrawListNotFinalized, backend.encodeFrame(&list, options(&mock)));
    try testing.expectEqual(@as(usize, 0), mock.call_count);

    const bad_quad: agora.QuadInstance = .{
        .rect = .{ 0, 0, 10, 10 },
        .uv_or_aux = @splat(0),
        .color_tl = agora.Color.white.toPremultipliedRgbaU32(),
        .color_br = agora.Color.white.toPremultipliedRgbaU32(),
        .radii_packed = 0,
        .border_shadow = 0,
        .clip_id = 99,
        .mask_id = 0,
        .flags = (agora.QuadFlags{ .kind = .solid_sdf, .is_opaque = true }).raw(),
    };
    try list.pushQuad(allocator, bad_quad, 0);
    list.finalize();
    try testing.expectError(error.InvalidClipId, backend.encodeFrame(&list, options(&mock)));
    try testing.expectEqual(@as(usize, 0), mock.call_count);

    var good = try buildQuadFrame(allocator, 1);
    defer good.deinit(allocator);
    try testing.expectError(error.MissingPipeline, backend.encodeFrame(&good, .{
        .color_target = mock.texture(),
        .viewport = viewport,
    }));
    try testing.expectEqual(@as(usize, 0), mock.call_count);
}

test "gpu: incomplete vtable and GPU failures surface as errors" {
    var mock: MockGpu = undefined;
    _ = mock.install();
    try testing.expectError(error.IncompleteVTable, GpuBackend.init(.{}, mock.device()));

    const allocator = testing.allocator;
    var list = try buildQuadFrame(allocator, 1);
    defer list.deinit(allocator);

    {
        var failing: MockGpu = undefined;
        var backend = try GpuBackend.init(failing.install(), failing.device());
        defer backend.deinit();
        failing.fail_acquire = true;
        try testing.expectError(error.AcquireFailed, backend.encodeFrame(&list, options(&failing)));
        try testing.expectEqual(@as(usize, 0), failing.count(.submit_command_buffer));
    }
    {
        var failing: MockGpu = undefined;
        var backend = try GpuBackend.init(failing.install(), failing.device());
        defer backend.deinit();
        failing.fail_map = true;
        try testing.expectError(error.MapFailed, backend.encodeFrame(&list, options(&failing)));
        try testing.expectEqual(@as(usize, 0), failing.count(.begin_render_pass));
    }
    {
        var failing: MockGpu = undefined;
        var backend = try GpuBackend.init(failing.install(), failing.device());
        defer backend.deinit();
        failing.submit_result = false;
        try testing.expectError(error.SubmitFailed, backend.encodeFrame(&list, options(&failing)));
        try testing.expectEqual(@as(usize, 1), failing.count(.end_render_pass));
    }
    {
        var failing: MockGpu = undefined;
        var backend = try GpuBackend.init(failing.install(), failing.device());
        defer backend.deinit();
        failing.fail_create_buffer = true;
        try testing.expectError(error.BufferCreateFailed, backend.encodeFrame(&list, options(&failing)));
        try testing.expectEqual(@as(usize, 0), failing.count(.acquire_command_buffer));
    }
}

test "gpu: deinit releases the persistent buffer and transfer pairs" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());
    var list = try buildStyledFrame(allocator);
    defer list.deinit(allocator);
    _ = try backend.encodeFrame(&list, options(&mock));
    backend.deinit();
    try testing.expectEqual(@as(usize, 2), mock.count(.release_buffer));
    try testing.expectEqual(@as(usize, 2), mock.count(.release_transfer_buffer));
}

test "gpu: steady-state frames allocate nothing under ZeroAllocGuard" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const allocator = guard.allocator();
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());
    defer backend.deinit();

    var list = try buildStyledFrame(allocator);
    defer list.deinit(allocator);

    const warmup = try backend.encodeFrame(&list, options(&mock));
    try testing.expectEqual(@as(u32, 4), warmup.resources_created);

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..12) |frame| {
        const report = try backend.encodeFrame(&list, options(&mock));
        try testing.expectEqual(@as(u32, 0), report.resources_created);
        try testing.expectEqual(warmup.opaque_quads, report.opaque_quads);
        try testing.expectEqual(warmup.alpha_quads, report.alpha_quads);
        try testing.expectEqual(warmup.bytes_uploaded, report.bytes_uploaded);
        try testing.expectEqual(@as(u64, frame + 1), report.frame_index);
    }
    try testing.expectEqual(baseline, guard.alloc_count);
    try testing.expectEqual(@as(u64, 13), backend.framesEncoded());
    try testing.expectEqual(@as(usize, 0), mock.overflow);
}
