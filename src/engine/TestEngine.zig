//! A deliberately non-WebKit view for testing the browser/engine boundary.
const TestEngine = @This();
const std = @import("std");
const Engine = @import("../Engine.zig");
const o = @import("../objc.zig");
const alloc = std.testing.allocator;
created: usize = 0,
destroyed: usize = 0,
last: ?*TestPage = null,

pub fn engine(self: *TestEngine) Engine {
    return .{ .userdata = self, .vtable = &vtable };
}
const vtable: Engine.VTable = .{
    .name = "Test engine",
    .capabilities = .{},
    .create = create,
};
fn create(raw: *anyopaque, options: Engine.Options) Engine.Error!Engine.Page {
    const self: *TestEngine = @ptrCast(@alignCast(raw));
    const page = try alloc.create(TestPage);
    page.* = .{ .owner = self, .view = o.new("NSView").?, .events = options.events };
    self.created += 1;
    self.last = page;
    return page.page();
}

pub const TestPage = struct {
    owner: *TestEngine,
    view: *anyopaque,
    events: Engine.Events,
    url: []const u8 = "",
    value: Engine.State = .{},
    active: bool = false,
    last_direction: ?Engine.Direction = null,
    reloads: usize = 0,
    pub fn page(self: *TestPage) Engine.Page {
        return .{ .userdata = self, .vtable = &TestPage.vtable };
    }
    fn cast(raw: *anyopaque) *TestPage {
        return @ptrCast(@alignCast(raw));
    }
    pub fn emit(self: *TestPage, event: Engine.Event) void {
        self.events.send(self.page(), event);
    }
    pub fn finish(self: *TestPage, title: []const u8) void {
        self.value.title = title;
        self.value.loading = false;
        self.emit(.changed);
        self.emit(.navigation_finished);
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
    };
    fn deinit(raw: *anyopaque) void {
        const self = cast(raw);
        self.owner.destroyed += 1;
        if (self.owner.last == self) self.owner.last = null;
        o.send(self.view, "removeFromSuperview", void, .{});
        o.release(self.view);
        alloc.free(self.url);
        alloc.destroy(self);
    }
    fn nativeView(raw: *anyopaque) *Engine.NativeView {
        return @ptrCast(cast(raw).view);
    }
    fn state(raw: *anyopaque) Engine.State {
        return cast(raw).value;
    }
    fn load(raw: *anyopaque, url: []const u8) Engine.Error!void {
        const self = cast(raw);
        const copy = try alloc.dupe(u8, url);
        alloc.free(self.url);
        self.url = copy;
        self.value.url = copy;
        self.value.loading = true;
    }
    fn go(raw: *anyopaque, direction: Engine.Direction) void {
        cast(raw).last_direction = direction;
    }
    fn reload(raw: *anyopaque, mode: Engine.Reload) Engine.Error!void {
        if (mode == .bypass_cache) return error.Unsupported;
        cast(raw).reloads += 1;
    }
    fn stop(raw: *anyopaque) void {
        cast(raw).value.loading = false;
    }
    fn setZoom(raw: *anyopaque, zoom: f64) void {
        cast(raw).value.zoom = zoom;
    }
    fn setActive(raw: *anyopaque, active: bool) void {
        cast(raw).active = active;
    }
};
