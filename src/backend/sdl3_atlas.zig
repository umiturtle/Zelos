//! Persistent R8 glyph-atlas GPU texture, linear sampler, and dirty-rect upload
//! manager for `GpuBackend`.
//!
//! Keeps a reusable R8 `2d_array` texture + staging transfer buffer so steady-state
//! frames perform zero heap allocations and upload only mutated dirty sub-rects.
const std = @import("std");
const abi = @import("sdl3_abi.zig");

pub const AtlasError = error{
    InvalidAtlasRegion,
    TextureCreateFailed,
    SamplerCreateFailed,
    TransferBufferCreateFailed,
    MapFailed,
    CopyPassFailed,
};

/// Sub-rectangle in atlas texels. Layout-compatible with `zelos_text.DirtyRect`.
pub const AtlasDirtyRect = struct {
    x: u16,
    y: u16,
    w: u16,
    h: u16,
};

/// Result of a `GlyphAtlasSync.uploadRegion` / `syncGlyphAtlas` call.
pub const AtlasSyncReport = struct {
    uploaded: bool = false,
    resources_created: u32 = 0,
    bytes_uploaded: u32 = 0,
    region: AtlasDirtyRect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
};

/// Persistent GPU R8 texture-array + sampler + upload transfer buffer for glyph atlases.
pub const GlyphAtlasSync = struct {
    texture: ?*abi.GPUTexture = null,
    sampler: ?*abi.GPUSampler = null,
    transfer: ?*abi.GPUTransferBuffer = null,
    width: u16 = 0,
    height: u16 = 0,
    layers: u16 = 0,
    transfer_bytes: u32 = 0,

    pub fn binding(self: *const GlyphAtlasSync) ?abi.GPUTextureSamplerBinding {
        const tex = self.texture orelse return null;
        const smp = self.sampler orelse return null;
        return .{ .texture = tex, .sampler = smp };
    }

    pub fn deinit(self: *GlyphAtlasSync, vtable: *const abi.GpuVTable, device: *abi.GPUDevice) void {
        if (self.transfer) |tb| vtable.release_transfer_buffer.?(device, tb);
        if (self.sampler) |smp| vtable.release_sampler.?(device, smp);
        if (self.texture) |tex| vtable.release_texture.?(device, tex);
        self.* = .{};
    }

    /// Uploads a single dirty sub-rectangle from a tightly-packed `width * height`
    /// R8 CPU atlas page into `layer` of the persistent GPU `2d_array` texture.
    pub fn uploadRegion(
        self: *GlyphAtlasSync,
        vtable: *const abi.GpuVTable,
        device: *abi.GPUDevice,
        cmd: *abi.GPUCommandBuffer,
        atlas_width: u16,
        atlas_height: u16,
        pixels: []const u8,
        region: AtlasDirtyRect,
        layer: u16,
    ) AtlasError!AtlasSyncReport {
        if (atlas_width == 0 or atlas_height == 0) return error.InvalidAtlasRegion;
        const page_bytes: usize = @as(usize, atlas_width) * @as(usize, atlas_height);
        if (pixels.len < page_bytes) return error.InvalidAtlasRegion;
        if (region.w == 0 or region.h == 0) return .{ .uploaded = false };
        if (@as(u32, region.x) + @as(u32, region.w) > atlas_width or
            @as(u32, region.y) + @as(u32, region.h) > atlas_height)
        {
            return error.InvalidAtlasRegion;
        }

        if (layer == std.math.maxInt(u16)) return error.InvalidAtlasRegion;
        const needed_layers: u16 = layer + 1;
        var created: u32 = 0;

        if (self.texture == null or self.width != atlas_width or self.height != atlas_height or self.layers < needed_layers) {
            if (self.texture) |old| vtable.release_texture.?(device, old);
            self.texture = null;
            const usage = (abi.GPUTextureUsageFlags{ .sampler = true }).raw();
            self.texture = vtable.create_texture.?(device, &.{
                .type = .@"2d_array",
                .format = .r8_unorm,
                .usage = usage,
                .width = atlas_width,
                .height = atlas_height,
                .layer_count_or_depth = needed_layers,
                .num_levels = 1,
                .sample_count = .@"1",
            }) orelse return error.TextureCreateFailed;
            self.width = atlas_width;
            self.height = atlas_height;
            self.layers = needed_layers;
            created += 1;
        }

        if (self.sampler == null) {
            self.sampler = vtable.create_sampler.?(device, &.{
                .min_filter = .linear,
                .mag_filter = .linear,
                .mipmap_mode = .nearest,
                .address_mode_u = .clamp_to_edge,
                .address_mode_v = .clamp_to_edge,
                .address_mode_w = .clamp_to_edge,
            }) orelse return error.SamplerCreateFailed;
            created += 1;
        }

        const region_bytes: u32 = @as(u32, region.w) * @as(u32, region.h);
        if (self.transfer == null or region_bytes > self.transfer_bytes) {
            if (self.transfer) |old| vtable.release_transfer_buffer.?(device, old);
            self.transfer = null;
            const alloc_bytes: u32 = @max(region_bytes, @as(u32, atlas_width) * @as(u32, atlas_height));
            self.transfer = vtable.create_transfer_buffer.?(device, &.{
                .usage = .upload,
                .size = alloc_bytes,
            }) orelse return error.TransferBufferCreateFailed;
            self.transfer_bytes = alloc_bytes;
            created += 1;
        }

        const mapped = vtable.map_transfer_buffer.?(device, self.transfer.?, false) orelse return error.MapFailed;
        const dst: [*]u8 = @ptrCast(mapped);
        const stride: usize = atlas_width;
        const row_w: usize = region.w;
        for (0..region.h) |row| {
            const src_off = (@as(usize, region.y) + row) * stride + @as(usize, region.x);
            const dst_off = row * row_w;
            @memcpy(dst[dst_off .. dst_off + row_w], pixels[src_off .. src_off + row_w]);
        }
        vtable.unmap_transfer_buffer.?(device, self.transfer.?);

        const copy_pass = vtable.begin_copy_pass.?(cmd) orelse return error.CopyPassFailed;
        var src_info: abi.GPUTextureTransferInfo = .{
            .transfer_buffer = self.transfer.?,
            .offset = 0,
            .pixels_per_row = region.w,
            .rows_per_layer = region.h,
        };
        var dst_region: abi.GPUTextureRegion = .{
            .texture = self.texture.?,
            .mip_level = 0,
            .layer = layer,
            .x = region.x,
            .y = region.y,
            .z = 0,
            .w = region.w,
            .h = region.h,
            .d = 1,
        };
        vtable.upload_to_texture.?(copy_pass, &src_info, &dst_region, false);
        vtable.end_copy_pass.?(copy_pass);

        return .{
            .uploaded = true,
            .resources_created = created,
            .bytes_uploaded = region_bytes,
            .region = region,
        };
    }
};
