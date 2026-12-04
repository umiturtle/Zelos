//! Mock-vtable tests for the SDL3 GPU frame command encoder, uniform pushes,
//! dirty glyph-atlas uploads, image-atlas binding, and UI pipeline creation.
const std = @import("std");
const agora = @import("agora_core");
const draw = @import("zelos_draw");
const abi = @import("sdl3_abi.zig");
const gpu = @import("sdl3_gpu.zig");
const mock_mod = @import("sdl3_gpu_mock.zig");
const pipeline_mod = @import("sdl3_pipelines.zig");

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
        .pixel_density = 2.0,
        .time_sec = 1.5,
        .apply_srgb_encode = true,
        .aa_sharpness = 1.25,
    };
}

fn fakeSpirv() [20]u8 {
    var blob: [20]u8 = @splat(0);
    std.mem.writeInt(u32, blob[0..4], pipeline_mod.spirv_magic, .little);
    return blob;
}

test "gpu: ABI descriptors for encoder calls keep C sizes" {
    try testing.expectEqual(@as(usize, 16), @sizeOf(abi.GPUTransferBufferLocation));
    try testing.expectEqual(@as(usize, 16), @sizeOf(abi.GPUBufferRegion));
    try testing.expectEqual(@as(usize, 16), @sizeOf(abi.GPUBufferLocation));
    try testing.expectEqual(@as(usize, 64), @sizeOf(abi.GPUColorTargetInfo));
    try testing.expectEqual(@as(u32, 1 << 3), gpu.storage_usage);
    try testing.expectEqual(@as(u32, 6), gpu.vertices_per_quad);
}

test "gpu: full frame records uploads, uniforms, scissor, binds, and both draws" {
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
    try testing.expectEqual(@as(u32, 2), report.uniform_pushes);
    try testing.expectEqual(@as(u32, 2), report.draw_calls);
    try testing.expectEqual(@as(u64, 304), report.bytes_uploaded);
    try testing.expectEqual(@as(u32, 4), report.resources_created);
    try testing.expect(report.submitted);

    try testing.expectEqual(@as(usize, 1), mock.count(.push_vertex_uniform_data));
    try testing.expectEqual(@as(usize, 1), mock.count(.push_fragment_uniform_data));
    const vu: agora.VertexUniforms = std.mem.bytesToValue(agora.VertexUniforms, mock.vertexUniformBytes()[0..@sizeOf(agora.VertexUniforms)]);
    try testing.expectEqual([2]f32{ 800, 600 }, vu.viewport_px);
    try testing.expectApproxEqAbs(@as(f32, 1.0 / 800.0), vu.inv_viewport[0], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 1.0 / 600.0), vu.inv_viewport[1], 1e-6);
    try testing.expectEqual(@as(f32, 2.0), vu.pixel_density);
    try testing.expectEqual(@as(f32, 1.5), vu.time_sec);

    const fu: agora.FragmentUniforms = std.mem.bytesToValue(agora.FragmentUniforms, mock.fragmentUniformBytes()[0..@sizeOf(agora.FragmentUniforms)]);
    try testing.expectEqual(@as(u32, 1), fu.apply_srgb_encode);
    try testing.expectEqual(@as(u32, 0), fu.color_matrix_id);
    try testing.expectEqual(@as(f32, 1.25), fu.aa_sharpness);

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

    const second = try backend.encodeFrame(&list, options(&mock));
    try testing.expectEqual(@as(u32, 0), second.resources_created);
    try testing.expectEqual(@as(u32, 2), second.draw_calls);
    try testing.expectEqual(@as(u64, 2), backend.framesEncoded());
}

test "gpu: binds both glyph atlas (slot 0) and image atlas (slot 1) together" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());
    defer backend.deinit();

    var list = try buildQuadFrame(allocator, 1);
    defer list.deinit(allocator);

    var opts = options(&mock);
    opts.image_atlas = .{ .texture = mock.texture(), .sampler = mock.sampler() };
    _ = try backend.encodeFrame(&list, opts);

    const bind = mock.nth(.bind_fragment_samplers, 0).?.bind_fragment_samplers;
    try testing.expectEqual(@as(u32, 0), bind.first_slot);
    try testing.expectEqual(@as(u32, 2), bind.count);
}

test "gpu: syncGlyphAtlasRegion uploads packed dirty sub-rect and reuses GPU texture" {
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());

    var pixels: [16 * 16]u8 = @splat(0);
    // Paint a 3x2 dirty patch at (x=4, y=2) with unique byte values.
    pixels[2 * 16 + 4] = 10;
    pixels[2 * 16 + 5] = 20;
    pixels[2 * 16 + 6] = 30;
    pixels[3 * 16 + 4] = 40;
    pixels[3 * 16 + 5] = 50;
    pixels[3 * 16 + 6] = 60;

    const first = try backend.syncGlyphAtlasRegion(
        mock.commandBuffer(),
        16,
        16,
        &pixels,
        .{ .x = 4, .y = 2, .w = 3, .h = 2 },
        0,
    );
    try testing.expect(first.uploaded);
    try testing.expectEqual(@as(u32, 3), first.resources_created);
    try testing.expectEqual(@as(u32, 6), first.bytes_uploaded);
    try testing.expect(backend.glyphAtlasBinding() != null);

    const tex = mock.nth(.create_texture, 0).?.create_texture;
    try testing.expectEqual(abi.GPUTextureType.@"2d_array", tex.type);
    try testing.expectEqual(abi.GPUTextureFormat.r8_unorm, tex.format);
    try testing.expectEqual(@as(u32, 16), tex.width);
    try testing.expectEqual(@as(u32, 16), tex.height);

    const up = mock.nth(.upload_to_texture, 0).?.upload_to_texture;
    try testing.expectEqual(@as(u32, 4), up.x);
    try testing.expectEqual(@as(u32, 2), up.y);
    try testing.expectEqual(@as(u32, 3), up.w);
    try testing.expectEqual(@as(u32, 2), up.h);
    try testing.expectEqualSlices(u8, &[_]u8{ 10, 20, 30, 40, 50, 60 }, mock.transferBytes(up.transfer_index, 0, 6));

    // Second dirty upload reuses texture, sampler, and transfer buffer.
    const second = try backend.syncGlyphAtlasRegion(
        mock.commandBuffer(),
        16,
        16,
        &pixels,
        .{ .x = 0, .y = 0, .w = 2, .h = 2 },
        0,
    );
    try testing.expect(second.uploaded);
    try testing.expectEqual(@as(u32, 0), second.resources_created);
    try testing.expectEqual(@as(usize, 1), mock.count(.create_texture));
    try testing.expectEqual(@as(usize, 1), mock.count(.create_sampler));

    // Out-of-bounds dirty region and overflowing layer index rejected cleanly.
    try testing.expectError(
        error.InvalidAtlasRegion,
        backend.syncGlyphAtlasRegion(mock.commandBuffer(), 16, 16, &pixels, .{ .x = 15, .y = 0, .w = 4, .h = 1 }, 0),
    );
    try testing.expectError(
        error.InvalidAtlasRegion,
        backend.syncGlyphAtlasRegion(mock.commandBuffer(), 16, 16, &pixels, .{ .x = 0, .y = 0, .w = 2, .h = 2 }, std.math.maxInt(u16)),
    );

    backend.deinit();
    try testing.expectEqual(@as(usize, 1), mock.count(.release_texture));
    try testing.expectEqual(@as(usize, 1), mock.count(.release_sampler));
    try testing.expectEqual(@as(usize, 1), mock.count(.release_transfer_buffer));
}

test "gpu: createUiPipelines validates SPIR-V, configures blend, and releases temp shaders" {
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());
    defer backend.deinit();

    const spv = fakeSpirv();
    var bad = spv;
    bad[0] = 0;
    try testing.expectError(error.InvalidSpirv, backend.createUiPipelines(.{
        .vertex_spirv = &bad,
        .fragment_spirv = &spv,
    }));

    var pipes = try backend.createUiPipelines(.{
        .vertex_spirv = &spv,
        .fragment_spirv = &spv,
        .color_format = .r8g8b8a8_unorm_srgb,
    });
    try testing.expectEqual(@as(usize, 2), mock.count(.create_shader));
    try testing.expectEqual(@as(usize, 2), mock.count(.release_shader));
    try testing.expectEqual(@as(usize, 2), mock.count(.create_graphics_pipeline));

    const vs = mock.nth(.create_shader, 0).?.create_shader;
    try testing.expectEqual(abi.GPUShaderStage.vertex, vs.stage);
    try testing.expectEqual(@as(u32, 2), vs.num_storage_buffers);
    try testing.expectEqual(@as(u32, 1), vs.num_uniform_buffers);

    const fs = mock.nth(.create_shader, 1).?.create_shader;
    try testing.expectEqual(abi.GPUShaderStage.fragment, fs.stage);
    try testing.expectEqual(@as(u32, 2), fs.num_samplers);
    try testing.expectEqual(@as(u32, 1), fs.num_uniform_buffers);

    const op = mock.nth(.create_graphics_pipeline, 0).?.create_graphics_pipeline;
    try testing.expect(!op.enable_blend);
    const al = mock.nth(.create_graphics_pipeline, 1).?.create_graphics_pipeline;
    try testing.expect(al.enable_blend);
    try testing.expectEqual(abi.GPUBlendFactor.one, al.src_color);
    try testing.expectEqual(abi.GPUBlendFactor.one_minus_src_alpha, al.dst_color);

    backend.destroyUiPipelines(&pipes);
    try testing.expectEqual(@as(usize, 2), mock.count(.release_graphics_pipeline));

    // Partial failure when creating the second pipeline releases the first cleanly.
    mock.fail_create_pipeline_after = 3;
    try testing.expectError(error.PipelineCreateFailed, backend.createUiPipelines(.{
        .vertex_spirv = &spv,
        .fragment_spirv = &spv,
    }));
    try testing.expectEqual(@as(usize, 3), mock.count(.release_graphics_pipeline));
}

test "gpu: growing quad count recreates storage buffers and releases the old pair" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());
    defer backend.deinit();

    var small = try buildQuadFrame(allocator, 1);
    defer small.deinit(allocator);
    var large = try buildQuadFrame(allocator, 100);
    defer large.deinit(allocator);

    _ = try backend.encodeFrame(&small, options(&mock));
    const grown = try backend.encodeFrame(&large, options(&mock));
    try testing.expectEqual(@as(u32, 2), grown.resources_created);
    try testing.expectEqual(@as(usize, 3), mock.count(.create_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.release_buffer));
    try testing.expectEqual(@as(usize, 1), mock.count(.release_transfer_buffer));
}

test "gpu: empty frame clears through one render pass and submits" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());
    defer backend.deinit();

    var list = draw.DrawList.init();
    defer list.deinit(allocator);
    list.finalize();

    const report = try backend.encodeFrame(&list, .{ .color_target = mock.texture(), .viewport = viewport });
    try testing.expectEqual(@as(u32, 0), report.draw_calls);
    try testing.expectEqual(@as(u32, 0), report.uploads);
    try testing.expectEqual(@as(u32, 0), report.uniform_pushes);
    try testing.expectEqual(@as(usize, 1), mock.count(.begin_render_pass));
    try testing.expectEqual(@as(usize, 1), mock.count(.submit_command_buffer));
}

test "gpu: validation and GPU errors surface cleanly without corrupting state" {
    const allocator = testing.allocator;
    var mock: MockGpu = undefined;
    _ = mock.install();
    try testing.expectError(error.IncompleteVTable, GpuBackend.init(.{}, mock.device()));

    var backend = try GpuBackend.init(mock.install(), mock.device());
    defer backend.deinit();
    var list = draw.DrawList.init();
    defer list.deinit(allocator);
    try testing.expectError(error.DrawListNotFinalized, backend.encodeFrame(&list, options(&mock)));
    try testing.expectEqual(@as(usize, 0), mock.call_count);

    var good = try buildQuadFrame(allocator, 1);
    defer good.deinit(allocator);
    try testing.expectError(error.MissingPipeline, backend.encodeFrame(&good, .{
        .color_target = mock.texture(),
        .viewport = viewport,
    }));

    mock.fail_acquire = true;
    try testing.expectError(error.AcquireFailed, backend.encodeFrame(&good, options(&mock)));
    mock.fail_acquire = false;
    mock.fail_map = true;
    try testing.expectError(error.MapFailed, backend.encodeFrame(&good, options(&mock)));
    mock.fail_map = false;
    mock.submit_result = false;
    try testing.expectError(error.SubmitFailed, backend.encodeFrame(&good, options(&mock)));
}

test "gpu: steady-state frames + clean atlas sync allocate nothing under ZeroAllocGuard" {
    var guard: agora.ZeroAllocGuard = .init(testing.allocator);
    const allocator = guard.allocator();
    var mock: MockGpu = undefined;
    var backend = try GpuBackend.init(mock.install(), mock.device());
    defer backend.deinit();

    var list = try buildStyledFrame(allocator);
    defer list.deinit(allocator);

    var pixels: [32 * 32]u8 = @splat(0x80);
    _ = try backend.syncGlyphAtlasRegion(mock.commandBuffer(), 32, 32, &pixels, .{ .x = 0, .y = 0, .w = 8, .h = 8 }, 0);

    var opts = options(&mock);
    opts.glyph_atlas = null; // exercises automatic binding of synced glyph atlas
    const warmup = try backend.encodeFrame(&list, opts);
    try testing.expectEqual(@as(u32, 4), warmup.resources_created);

    guard.deny_alloc = true;
    const baseline = guard.alloc_count;
    for (0..10) |frame| {
        const up = try backend.syncGlyphAtlasRegion(mock.commandBuffer(), 32, 32, &pixels, .{ .x = 0, .y = 0, .w = 4, .h = 4 }, 0);
        try testing.expectEqual(@as(u32, 0), up.resources_created);
        const report = try backend.encodeFrame(&list, opts);
        try testing.expectEqual(@as(u32, 0), report.resources_created);
        try testing.expectEqual(@as(u32, 2), report.uniform_pushes);
        try testing.expectEqual(@as(u64, frame + 1), report.frame_index);
    }
    try testing.expectEqual(baseline, guard.alloc_count);
    try testing.expectEqual(@as(usize, 0), mock.overflow);
}
