//! PureZig runtime dynamic loader for `libSDL3` (zero link-time dependency,
//! `link_libc = false`).
//!
//! Resolves every SDL 3.2 GPU entry point in `sdl3_abi.GpuVTable` via
//! `std.DynLib` on Linux/macOS/BSD and Win32 `kernel32` (`LoadLibraryW` /
//! `GetProcAddress` / `FreeLibrary`) on Windows.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("sdl3_abi.zig");

pub const LoadError = error{
    LibraryNotFound,
    MissingSymbol,
    UnsupportedPlatform,
};

pub const SymbolMapping = struct {
    field: []const u8,
    symbol: [:0]const u8,
};

/// Exact 1-to-1 mapping from every `abi.GpuVTable` field to its SDL 3.2 C symbol.
pub const vtable_symbols = [_]SymbolMapping{
    .{ .field = "create_device", .symbol = "SDL_CreateGPUDevice" },
    .{ .field = "destroy_device", .symbol = "SDL_DestroyGPUDevice" },
    .{ .field = "acquire_command_buffer", .symbol = "SDL_AcquireGPUCommandBuffer" },
    .{ .field = "submit_command_buffer", .symbol = "SDL_SubmitGPUCommandBuffer" },
    .{ .field = "create_shader", .symbol = "SDL_CreateGPUShader" },
    .{ .field = "release_shader", .symbol = "SDL_ReleaseGPUShader" },
    .{ .field = "create_buffer", .symbol = "SDL_CreateGPUBuffer" },
    .{ .field = "release_buffer", .symbol = "SDL_ReleaseGPUBuffer" },
    .{ .field = "create_texture", .symbol = "SDL_CreateGPUTexture" },
    .{ .field = "release_texture", .symbol = "SDL_ReleaseGPUTexture" },
    .{ .field = "create_sampler", .symbol = "SDL_CreateGPUSampler" },
    .{ .field = "release_sampler", .symbol = "SDL_ReleaseGPUSampler" },
    .{ .field = "create_graphics_pipeline", .symbol = "SDL_CreateGPUGraphicsPipeline" },
    .{ .field = "release_graphics_pipeline", .symbol = "SDL_ReleaseGPUGraphicsPipeline" },
    .{ .field = "begin_render_pass", .symbol = "SDL_BeginGPURenderPass" },
    .{ .field = "end_render_pass", .symbol = "SDL_EndGPURenderPass" },
    .{ .field = "draw_primitives", .symbol = "SDL_DrawGPUPrimitives" },
    .{ .field = "create_transfer_buffer", .symbol = "SDL_CreateGPUTransferBuffer" },
    .{ .field = "release_transfer_buffer", .symbol = "SDL_ReleaseGPUTransferBuffer" },
    .{ .field = "map_transfer_buffer", .symbol = "SDL_MapGPUTransferBuffer" },
    .{ .field = "unmap_transfer_buffer", .symbol = "SDL_UnmapGPUTransferBuffer" },
    .{ .field = "begin_copy_pass", .symbol = "SDL_BeginGPUCopyPass" },
    .{ .field = "end_copy_pass", .symbol = "SDL_EndGPUCopyPass" },
    .{ .field = "upload_to_buffer", .symbol = "SDL_UploadToGPUBuffer" },
    .{ .field = "upload_to_texture", .symbol = "SDL_UploadToGPUTexture" },
    .{ .field = "copy_buffer_to_buffer", .symbol = "SDL_CopyGPUBufferToBuffer" },
    .{ .field = "push_vertex_uniform_data", .symbol = "SDL_PushGPUVertexUniformData" },
    .{ .field = "push_fragment_uniform_data", .symbol = "SDL_PushGPUFragmentUniformData" },
    .{ .field = "set_viewport", .symbol = "SDL_SetGPUViewport" },
    .{ .field = "set_scissor", .symbol = "SDL_SetGPUScissor" },
    .{ .field = "bind_pipeline", .symbol = "SDL_BindGPUGraphicsPipeline" },
    .{ .field = "bind_vertex_storage_buffers", .symbol = "SDL_BindGPUVertexStorageBuffers" },
    .{ .field = "bind_fragment_samplers", .symbol = "SDL_BindGPUFragmentSamplers" },
    .{ .field = "claim_window_for_gpu_device", .symbol = "SDL_ClaimWindowForGPUDevice" },
    .{ .field = "release_window_from_gpu_device", .symbol = "SDL_ReleaseWindowFromGPUDevice" },
    .{ .field = "acquire_swapchain_texture", .symbol = "SDL_WaitAndAcquireGPUSwapchainTexture" },
};

comptime {
    const info = @typeInfo(abi.GpuVTable).@"struct";
    if (vtable_symbols.len != info.field_names.len) {
        @compileError("vtable_symbols length must match abi.GpuVTable field count");
    }
    for (info.field_names, 0..) |name, i| {
        if (!std.mem.eql(u8, vtable_symbols[i].field, name)) {
            @compileError("vtable_symbols order mismatch at field " ++ name);
        }
    }
}

/// Default SDL3 shared-library names probed by `Sdl3Library.loadDefault`.
pub const default_library_names: []const []const u8 = switch (builtin.os.tag) {
    .linux => &.{ "libSDL3.so.0", "libSDL3.so" },
    .macos => &.{
        "libSDL3.0.dylib",
        "libSDL3.dylib",
        "/opt/homebrew/lib/libSDL3.dylib",
        "/usr/local/lib/libSDL3.dylib",
    },
    .windows => &.{"SDL3.dll"},
    else => &.{ "libSDL3.so.0", "libSDL3.so" },
};

const NativeHandle = switch (builtin.os.tag) {
    .linux, .macos, .freebsd, .netbsd, .openbsd, .dragonfly, .illumos => struct {
        lib: std.DynLib,

        fn open(path: []const u8) LoadError!@This() {
            const lib = std.DynLib.open(path) catch return error.LibraryNotFound;
            return .{ .lib = lib };
        }

        fn close(self: *@This()) void {
            self.lib.close();
        }

        fn lookup(self: *@This(), comptime T: type, symbol: [:0]const u8) ?T {
            return self.lib.lookup(T, symbol);
        }
    },
    .windows => struct {
        handle: *anyopaque,

        extern "kernel32" fn LoadLibraryW(lpLibFileName: [*:0]const u16) callconv(.winapi) ?*anyopaque;
        extern "kernel32" fn GetProcAddress(hModule: *anyopaque, lpProcName: [*:0]const u8) callconv(.winapi) ?*anyopaque;
        extern "kernel32" fn FreeLibrary(hLibModule: *anyopaque) callconv(.winapi) i32;

        fn open(path: []const u8) LoadError!@This() {
            var wide_buf: [512:0]u16 = undefined;
            const len = std.unicode.utf8ToUtf16Le(wide_buf[0 .. wide_buf.len - 1], path) catch
                return error.LibraryNotFound;
            wide_buf[len] = 0;
            const handle = LoadLibraryW(wide_buf[0..len :0].ptr) orelse return error.LibraryNotFound;
            return .{ .handle = handle };
        }

        fn close(self: *@This()) void {
            _ = FreeLibrary(self.handle);
        }

        fn lookup(self: *@This(), comptime T: type, symbol: [:0]const u8) ?T {
            const raw = GetProcAddress(self.handle, symbol.ptr) orelse return null;
            return @ptrCast(@alignCast(raw));
        }
    },
    else => struct {
        fn open(_: []const u8) LoadError!@This() {
            return error.UnsupportedPlatform;
        }
        fn close(_: *@This()) void {}
        fn lookup(_: *@This(), comptime T: type, _: [:0]const u8) ?T {
            return null;
        }
    },
};

/// Owns a dynamically loaded `libSDL3` handle and its resolved `GpuVTable`.
pub const Sdl3Library = struct {
    handle: NativeHandle,
    vtable: abi.GpuVTable,

    /// Opens SDL3 from an explicit library path and resolves all GPU symbols.
    pub fn loadPath(path: []const u8) LoadError!Sdl3Library {
        if (path.len == 0) return error.LibraryNotFound;
        var handle = try NativeHandle.open(path);
        errdefer handle.close();

        const info = @typeInfo(abi.GpuVTable).@"struct";
        var vtable: abi.GpuVTable = .{};
        inline for (info.field_names, info.field_types, 0..) |name, FieldType, i| {
            const FnType = @typeInfo(FieldType).optional.child;
            const resolved = handle.lookup(FnType, vtable_symbols[i].symbol) orelse
                return error.MissingSymbol;
            @field(vtable, name) = resolved;
        }
        return .{ .handle = handle, .vtable = vtable };
    }

    /// Tries each OS-standard SDL3 shared-library name until one loads.
    pub fn loadDefault() LoadError!Sdl3Library {
        var saw_missing_symbol = false;
        for (default_library_names) |candidate| {
            return loadPath(candidate) catch |err| switch (err) {
                error.LibraryNotFound => continue,
                error.MissingSymbol => {
                    saw_missing_symbol = true;
                    continue;
                },
                error.UnsupportedPlatform => return error.UnsupportedPlatform,
            };
        }
        return if (saw_missing_symbol) error.MissingSymbol else error.LibraryNotFound;
    }

    pub fn close(self: *Sdl3Library) void {
        self.handle.close();
        self.* = undefined;
    }
};

const testing = std.testing;

test "sdl3_loader: symbol table covers every GpuVTable field with SDL_ prefix" {
    try testing.expectEqual(@typeInfo(abi.GpuVTable).@"struct".field_names.len, vtable_symbols.len);
    for (vtable_symbols) |entry| {
        try testing.expect(std.mem.startsWith(u8, entry.symbol, "SDL_"));
    }
    try testing.expect(default_library_names.len >= 1);
}

test "sdl3_loader: nonexistent library path returns LibraryNotFound" {
    try testing.expectError(error.LibraryNotFound, Sdl3Library.loadPath(""));
    try testing.expectError(error.LibraryNotFound, Sdl3Library.loadPath("nonexistent_libSDL3_zelos_test.so"));
}
