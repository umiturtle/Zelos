//! SDL 3.2 GPU texture, sampler, and graphics-pipeline C-ABI descriptors.
//!
//! Kept in a companion file to `sdl3_abi.zig` so every backend module stays
//! well under the 800-line limit while matching the exact C layout of SDL 3.2.
const std = @import("std");
const abi = @import("sdl3_abi.zig");

pub const GPUTextureType = enum(u32) {
    @"2d" = 0,
    @"2d_array" = 1,
    @"3d" = 2,
    cube = 3,
    cube_array = 4,
};

pub const GPUTextureUsageFlags = packed struct(u32) {
    sampler: bool = false,
    color_target: bool = false,
    depth_stencil_target: bool = false,
    graphics_storage_read: bool = false,
    compute_storage_read: bool = false,
    compute_storage_write: bool = false,
    compute_storage_simultaneous_read_write: bool = false,
    _pad: u25 = 0,

    pub inline fn raw(self: GPUTextureUsageFlags) u32 {
        return @backingInt(self);
    }
};

pub const GPUSampleCount = enum(u32) {
    @"1" = 0,
    @"2" = 1,
    @"4" = 2,
    @"8" = 3,
};

pub const GPUFilter = enum(u32) {
    nearest = 0,
    linear = 1,
};

pub const GPUSamplerMipmapMode = enum(u32) {
    nearest = 0,
    linear = 1,
};

pub const GPUSamplerAddressMode = enum(u32) {
    repeat = 0,
    mirrored_repeat = 1,
    clamp_to_edge = 2,
};

pub const GPUCompareOp = enum(u32) {
    invalid = 0,
    never = 1,
    less = 2,
    equal = 3,
    less_or_equal = 4,
    greater = 5,
    not_equal = 6,
    greater_or_equal = 7,
    always = 8,
};

pub const GPUFillMode = enum(u32) {
    fill = 0,
    line = 1,
};

pub const GPUCullMode = enum(u32) {
    none = 0,
    front = 1,
    back = 2,
};

pub const GPUFrontFace = enum(u32) {
    counter_clockwise = 0,
    clockwise = 1,
};

pub const GPUBlendFactor = enum(u32) {
    invalid = 0,
    zero = 1,
    one = 2,
    src_color = 3,
    one_minus_src_color = 4,
    dst_color = 5,
    one_minus_dst_color = 6,
    src_alpha = 7,
    one_minus_src_alpha = 8,
    dst_alpha = 9,
    one_minus_dst_alpha = 10,
    constant_color = 11,
    one_minus_constant_color = 12,
    src_alpha_saturate = 13,
};

pub const GPUBlendOp = enum(u32) {
    invalid = 0,
    add = 1,
    subtract = 2,
    reverse_subtract = 3,
    min = 4,
    max = 5,
};

pub const GPUColorComponentFlags = packed struct(u8) {
    r: bool = false,
    g: bool = false,
    b: bool = false,
    a: bool = false,
    _pad: u4 = 0,

    pub const all: GPUColorComponentFlags = .{ .r = true, .g = true, .b = true, .a = true };

    pub inline fn raw(self: GPUColorComponentFlags) u8 {
        return @backingInt(self);
    }
};

/// `SDL_GPUTextureCreateInfo` (36 bytes).
pub const GPUTextureCreateInfo = extern struct {
    type: GPUTextureType = .@"2d",
    format: abi.GPUTextureFormat = .r8_unorm,
    usage: u32 = 0,
    width: u32,
    height: u32,
    layer_count_or_depth: u32 = 1,
    num_levels: u32 = 1,
    sample_count: GPUSampleCount = .@"1",
    props: u32 = 0,
};

/// `SDL_GPUTextureTransferInfo` (24 bytes on 64-bit targets).
pub const GPUTextureTransferInfo = extern struct {
    transfer_buffer: *abi.GPUTransferBuffer,
    offset: u32 = 0,
    pixels_per_row: u32 = 0,
    rows_per_layer: u32 = 0,
};

/// `SDL_GPUTextureRegion` (40 bytes on 64-bit targets).
pub const GPUTextureRegion = extern struct {
    texture: *abi.GPUTexture,
    mip_level: u32 = 0,
    layer: u32 = 0,
    x: u32 = 0,
    y: u32 = 0,
    z: u32 = 0,
    w: u32,
    h: u32,
    d: u32 = 1,
};

/// `SDL_GPUSamplerCreateInfo` (52 bytes).
pub const GPUSamplerCreateInfo = extern struct {
    min_filter: GPUFilter = .linear,
    mag_filter: GPUFilter = .linear,
    mipmap_mode: GPUSamplerMipmapMode = .nearest,
    address_mode_u: GPUSamplerAddressMode = .clamp_to_edge,
    address_mode_v: GPUSamplerAddressMode = .clamp_to_edge,
    address_mode_w: GPUSamplerAddressMode = .clamp_to_edge,
    mip_lod_bias: f32 = 0.0,
    max_anisotropy: f32 = 1.0,
    compare_op: GPUCompareOp = .never,
    min_lod: f32 = 0.0,
    max_lod: f32 = 0.0,
    enable_anisotropy: bool = false,
    enable_compare: bool = false,
    _pad1: u8 = 0,
    _pad2: u8 = 0,
    props: u32 = 0,
};

/// `SDL_GPUColorTargetBlendState` (28 bytes).
pub const GPUColorTargetBlendState = extern struct {
    src_color_blendfactor: GPUBlendFactor = .one,
    dst_color_blendfactor: GPUBlendFactor = .one_minus_src_alpha,
    color_blend_op: GPUBlendOp = .add,
    src_alpha_blendfactor: GPUBlendFactor = .one,
    dst_alpha_blendfactor: GPUBlendFactor = .one_minus_src_alpha,
    alpha_blend_op: GPUBlendOp = .add,
    color_write_mask: u8 = GPUColorComponentFlags.all.raw(),
    enable_blend: bool = false,
    enable_color_write_mask: bool = false,
    _pad: u8 = 0,
};

/// `SDL_GPUColorTargetDescription` (32 bytes).
pub const GPUColorTargetDescription = extern struct {
    format: abi.GPUTextureFormat,
    blend_state: GPUColorTargetBlendState = .{},
};

/// `SDL_GPUVertexInputState` (32 bytes on 64-bit targets).
pub const GPUVertexInputState = extern struct {
    vertex_buffer_descriptions: ?*const anyopaque = null,
    num_vertex_buffers: u32 = 0,
    vertex_attributes: ?*const anyopaque = null,
    num_vertex_attributes: u32 = 0,
};

/// `SDL_GPURasterizerState` (28 bytes).
pub const GPURasterizerState = extern struct {
    fill_mode: GPUFillMode = .fill,
    cull_mode: GPUCullMode = .none,
    front_face: GPUFrontFace = .counter_clockwise,
    depth_bias_constant_factor: f32 = 0.0,
    depth_bias_clamp: f32 = 0.0,
    depth_bias_slope_factor: f32 = 0.0,
    enable_depth_bias: bool = false,
    enable_depth_clip: bool = false,
    _pad1: u8 = 0,
    _pad2: u8 = 0,
};

/// `SDL_GPUMultisampleState` (12 bytes).
pub const GPUMultisampleState = extern struct {
    sample_count: GPUSampleCount = .@"1",
    sample_mask: u32 = 0,
    enable_mask: bool = false,
    _pad1: u8 = 0,
    _pad2: u8 = 0,
    _pad3: u8 = 0,
};

/// `SDL_GPUStencilOpState` (16 bytes).
pub const GPUStencilOpState = extern struct {
    fail_op: u32 = 0,
    pass_op: u32 = 0,
    depth_fail_op: u32 = 0,
    compare_op: GPUCompareOp = .invalid,
};

/// `SDL_GPUDepthStencilState` (44 bytes).
pub const GPUDepthStencilState = extern struct {
    compare_op: GPUCompareOp = .always,
    back_stencil_state: GPUStencilOpState = .{},
    front_stencil_state: GPUStencilOpState = .{},
    compare_mask: u8 = 0,
    write_mask: u8 = 0,
    enable_depth_test: bool = false,
    enable_depth_write: bool = false,
    enable_stencil_test: bool = false,
    _pad1: u8 = 0,
    _pad2: u8 = 0,
    _pad3: u8 = 0,
};

/// `SDL_GPUGraphicsPipelineTargetInfo` (24 bytes on 64-bit targets).
pub const GPUGraphicsPipelineTargetInfo = extern struct {
    color_target_descriptions: ?[*]const GPUColorTargetDescription = null,
    num_color_targets: u32 = 0,
    depth_stencil_format: abi.GPUTextureFormat = .invalid,
    has_depth_stencil_target: bool = false,
    _pad1: u8 = 0,
    _pad2: u8 = 0,
    _pad3: u8 = 0,
};

/// `SDL_GPUGraphicsPipelineCreateInfo`.
pub const GPUGraphicsPipelineCreateInfo = extern struct {
    vertex_shader: *abi.GPUShader,
    fragment_shader: *abi.GPUShader,
    vertex_input_state: GPUVertexInputState = .{},
    primitive_type: abi.GPUPrimitiveType = .triangle_list,
    rasterizer_state: GPURasterizerState = .{},
    multisample_state: GPUMultisampleState = .{},
    depth_stencil_state: GPUDepthStencilState = .{},
    target_info: GPUGraphicsPipelineTargetInfo = .{},
    props: u32 = 0,
};

const testing = std.testing;

test "sdl3_abi_pipeline: extern struct sizes match SDL 3.2 C-ABI" {
    try testing.expectEqual(@as(u32, 1), @backingInt(GPUTextureType.@"2d_array"));
    try testing.expectEqual(@as(u32, 1 << 0), (GPUTextureUsageFlags{ .sampler = true }).raw());
    try testing.expectEqual(@as(u8, 0x0f), GPUColorComponentFlags.all.raw());
    try testing.expectEqual(@as(usize, 36), @sizeOf(GPUTextureCreateInfo));
    try testing.expectEqual(@as(usize, 52), @sizeOf(GPUSamplerCreateInfo));
    try testing.expectEqual(@as(usize, 28), @sizeOf(GPUColorTargetBlendState));
    try testing.expectEqual(@as(usize, 32), @sizeOf(GPUColorTargetDescription));
    try testing.expectEqual(@as(usize, 28), @sizeOf(GPURasterizerState));
    try testing.expectEqual(@as(usize, 12), @sizeOf(GPUMultisampleState));
    try testing.expectEqual(@as(usize, 16), @sizeOf(GPUStencilOpState));
    try testing.expectEqual(@as(usize, 44), @sizeOf(GPUDepthStencilState));
    if (@sizeOf(usize) == 8) {
        try testing.expectEqual(@as(usize, 24), @sizeOf(GPUTextureTransferInfo));
        try testing.expectEqual(@as(usize, 40), @sizeOf(GPUTextureRegion));
        try testing.expectEqual(@as(usize, 32), @sizeOf(GPUVertexInputState));
        try testing.expectEqual(@as(usize, 24), @sizeOf(GPUGraphicsPipelineTargetInfo));
    }
}
