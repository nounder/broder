//! Optional Ladybird AppKit bridge. Loading is explicit and never falls back to
//! WebKit. Keep this object and the loaded library alive until process exit:
//! Ladybird installs a process-wide Core/AppKit event loop implementation.
const Ladybird = @This();
const std = @import("std");
const Engine = @import("../Engine.zig");
const c = @import("ladybird_abi");
const allocator = std.heap.c_allocator;

api: *const c.struct_broder_lb_api,
library: *anyopaque,

pub fn init(library_path: [:0]const u8, runtime_executable: [:0]const u8, profile: [:0]const u8) Engine.Error!Ladybird {
    const library = dlopen(library_path, 2 | 4) orelse {
        if (dlerror()) |message| std.debug.print("Ladybird: {s}\n", .{message});
        return error.Unavailable;
    };
    // Do not unload after initialize: Core registers process-wide callbacks.
    const symbol = dlsym(library, "broder_ladybird_api") orelse return error.Unavailable;
    const get_api: *const fn () callconv(.c) ?*const c.struct_broder_lb_api = @ptrCast(@alignCast(symbol));
    const api = get_api() orelse return error.Unavailable;
    if (api.abi_version != c.BRODER_LADYBIRD_ABI or api.struct_size != @sizeOf(c.struct_broder_lb_api)) return error.Unavailable;
    if (api.initialize == null or api.create == null or api.destroy == null or api.native_view == null or api.state == null or api.load == null or api.go == null or api.reload == null or api.stop == null or api.set_zoom == null or api.set_active == null or api.find == null) return error.Unavailable;
    var message: [1024]u8 = @splat(0);
    if (!api.initialize.?(runtime_executable, profile, &message, message.len)) {
        std.debug.print("Ladybird: {s}\n", .{std.mem.sliceTo(&message, 0)});
        return error.InitializationFailed;
    }
    return .{ .api = api, .library = library };
}
pub fn engine(self: *Ladybird) Engine {
    return .{ .userdata = self, .vtable = &vtable };
}
const vtable: Engine.VTable = .{
    .name = "Ladybird",
    .capabilities = .{ .find = true },
    .create = create,
};
fn create(raw: *anyopaque, options: Engine.Options) Engine.Error!Engine.Page {
    const self: *Ladybird = @ptrCast(@alignCast(raw));
    if (options.storage != null) return error.Unsupported;
    const page = try allocator.create(Page);
    errdefer allocator.destroy(page);
    // The bridge does not emit events until create returns and navigation starts.
    page.* = .{ .backend = self, .events = options.events, .handle = undefined };
    page.handle = self.api.create.?(page, event) orelse return error.InitializationFailed;
    return page.interface();
}
fn event(raw: ?*anyopaque, kind: c_uint, url: [*c]const u8, activate: bool, new_window: bool) callconv(.c) void {
    const page: *Page = @ptrCast(@alignCast(raw.?));
    const notification: Engine.Event = switch (kind) {
        c.BRODER_LB_CHANGED => .changed,
        c.BRODER_LB_NAVIGATION_STARTED => .navigation_started,
        c.BRODER_LB_NAVIGATION_FINISHED => .navigation_finished,
        c.BRODER_LB_FULLSCREEN_CHANGED => .fullscreen_changed,
        c.BRODER_LB_CLOSE_REQUESTED => .close_requested,
        c.BRODER_LB_OPEN_URL => .{ .open_url = .{ .url = span(url), .activate = activate, .new_window = new_window } },
        else => return,
    };
    page.events.send(page.interface(), notification);
}
fn span(value: [*c]const u8) []const u8 {
    return if (value == null) "" else std.mem.span(value);
}
const Page = struct {
    backend: *Ladybird,
    handle: *anyopaque,
    events: Engine.Events,
    fn interface(self: *Page) Engine.Page {
        return .{ .userdata = self, .vtable = &Page.vtable };
    }
    fn cast(raw: *anyopaque) *Page {
        return @ptrCast(@alignCast(raw));
    }
    const vtable: Engine.Page.VTable = .{
        .deinit = deinit,
        .native_view = nativeView,
        .state = state,
        .load = load,
        .go = go,
        .reload = reload,
        .stop = stop,
        .set_zoom = setZoom,
        .set_active = setActive,
        .find = find,
    };
    fn deinit(raw: *anyopaque) void {
        const self = cast(raw);
        self.backend.api.destroy.?(self.handle);
        allocator.destroy(self);
    }
    fn nativeView(raw: *anyopaque) *Engine.NativeView {
        const self = cast(raw);
        return @ptrCast(self.backend.api.native_view.?(self.handle).?);
    }
    fn state(raw: *anyopaque) Engine.State {
        const self = cast(raw);
        const value = self.backend.api.state.?(self.handle);
        return .{ .url = span(value.url), .title = span(value.title), .loading = value.loading, .can_go_back = value.can_go_back, .can_go_forward = value.can_go_forward, .fullscreen = value.fullscreen, .zoom = value.zoom };
    }
    fn load(raw: *anyopaque, url: []const u8) Engine.Error!void {
        if (std.mem.indexOfScalar(u8, url, 0) != null) return error.InvalidURL;
        const self = cast(raw);
        const z = try allocator.dupeSentinel(u8, url, 0);
        defer allocator.free(z);
        if (!self.backend.api.load.?(self.handle, z)) return error.InvalidURL;
    }
    fn go(raw: *anyopaque, direction: Engine.Direction) void {
        const self = cast(raw);
        self.backend.api.go.?(self.handle, direction == .forward);
    }
    fn reload(raw: *anyopaque, mode: Engine.Reload) Engine.Error!void {
        if (mode == .bypass_cache) return error.Unsupported;
        const self = cast(raw);
        self.backend.api.reload.?(self.handle, mode == .bypass_cache);
    }
    fn stop(raw: *anyopaque) void {
        const self = cast(raw);
        self.backend.api.stop.?(self.handle);
    }
    fn setZoom(raw: *anyopaque, zoom: f64) void {
        const self = cast(raw);
        self.backend.api.set_zoom.?(self.handle, zoom);
    }
    fn setActive(raw: *anyopaque, active: bool) void {
        const self = cast(raw);
        self.backend.api.set_active.?(self.handle, active);
    }
    fn find(raw: *anyopaque, request: Engine.Find) void {
        const self = cast(raw);
        const z = allocator.dupeSentinel(u8, request.text, 0) catch {
            request.done(request.userdata, error.OutOfMemory);
            return;
        };
        defer allocator.free(z);
        const context = allocator.create(Engine.Find) catch {
            request.done(request.userdata, error.OutOfMemory);
            return;
        };
        context.* = request;
        self.backend.api.find.?(self.handle, z, request.backwards, context, findDone);
    }
    fn findDone(raw: ?*anyopaque, found: bool) callconv(.c) void {
        const request: *Engine.Find = @ptrCast(@alignCast(raw.?));
        defer allocator.destroy(request);
        request.done(request.userdata, found);
    }
};
extern "c" fn dlopen([*:0]const u8, c_int) ?*anyopaque;
extern "c" fn dlsym(*anyopaque, [*:0]const u8) ?*anyopaque;
extern "c" fn dlerror() ?[*:0]const u8;
