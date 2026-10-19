//! AppKit/WebKit implementation of Engine. Native delegate policy is supplied
//! by Broder; the portable page interface owns rendering and page lifetime.
const WebKit = @This();
const std = @import("std");
const Engine = @import("../Engine.zig");
const o = @import("../objc.zig");
const observations = @import("../observations.zig");
const inspector = @import("../web_inspector.zig");
const passkeys = @import("../passkeys.zig");
const adblock = @import("../adblock.zig");
const send = o.send;
const allocator = std.heap.c_allocator;

delegate: o.Id = null,
blocker: ?*adblock.Blocker = null,
user_agent: o.Id = null,

pub fn engine(self: *WebKit) Engine {
    return .{ .userdata = self, .vtable = &vtable };
}
const vtable: Engine.VTable = .{
    .name = "WebKit",
    .capabilities = .{ .private_browsing = true, .find = true, .javascript = true, .inspector = true, .bypass_cache_reload = true, .site_permissions = true, .content_blocking = true, .phone_passkeys = true, .managed_downloads = true },
    .create = create,
    .create_private_storage = createPrivateStorage,
    .destroy_private_storage = destroyPrivateStorage,
};
fn createPrivateStorage(_: *anyopaque) Engine.Error!*anyopaque {
    return o.retain(send(o.cls("WKWebsiteDataStore"), "nonPersistentDataStore", o.Id, .{})) orelse error.OutOfMemory;
}
fn destroyPrivateStorage(_: *anyopaque, storage: *anyopaque) void {
    o.release(storage);
}
fn create(raw: *anyopaque, options: Engine.Options) Engine.Error!Engine.Page {
    const self: *WebKit = @ptrCast(@alignCast(raw));
    const configuration = o.new("WKWebViewConfiguration");
    defer o.release(configuration);
    return self.createWithConfiguration(options, configuration);
}
pub fn configure(self: *WebKit, configuration: o.Id, storage: ?Engine.Storage) void {
    broder_geolocation_configure(configuration);
    send(configuration, "_setMediaCaptureEnabled:", void, .{true});
    if (storage) |group| send(configuration, "setWebsiteDataStore:", void, .{group.userdata});
    const preferences = send(configuration, "preferences", o.Id, .{});
    send(preferences, "setElementFullscreenEnabled:", void, .{true});
    _ = inspector.configure(preferences);
    if (self.blocker) |blocker| blocker.apply(send(configuration, "userContentController", o.Id, .{}));
}
/// WebKit requires popups to use the exact configuration provided by its delegate.
pub fn createWithConfiguration(self: *WebKit, options: Engine.Options, configuration: o.Id) Engine.Error!Engine.Page {
    const page = try allocator.create(Page);
    errdefer allocator.destroy(page);
    self.configure(configuration, options.storage);
    const web = send(send(o.cls("BroderWebView"), "alloc", o.Id, .{}), "initWithFrame:configuration:", o.Id, .{ o.rect(0, 0, 1, 1), configuration }) orelse return error.InitializationFailed;
    page.* = .{ .web = web, .events = options.events, .delegate = self.delegate };
    _ = passkeys.register(web);
    _ = inspector.configureWindow(web, self.delegate);
    send(web, "setNavigationDelegate:", void, .{self.delegate});
    send(web, "setUIDelegate:", void, .{self.delegate});
    send(web, "setAllowsBackForwardNavigationGestures:", void, .{true});
    send(web, "setAllowsMagnification:", void, .{true});
    send(web, "setInspectable:", void, .{options.storage == null});
    send(web, "setCustomUserAgent:", void, .{self.user_agent});
    page.observation = observations.broder_observe_web(web, page, changed);
    return page.interface();
}
pub fn owns(page: Engine.Page) bool {
    return page.vtable == &Page.vtable;
}
pub fn notify(page: Engine.Page, event: Engine.Event) void {
    std.debug.assert(owns(page));
    const self: *Page = @ptrCast(@alignCast(page.userdata));
    if (event == .navigation_started) {
        passkeys.cancel(self.web);
        broder_web_zoom_discard(self.web);
    }
    self.events.send(page, event);
}
fn changed(raw: ?*anyopaque, _: o.Id, flags: c_uint) callconv(.c) void {
    const page: *Page = @ptrCast(@alignCast(raw.?));
    // One delivery may include metadata and fullscreen changes. Emit once:
    // an event consumer is allowed to close the page during its callback.
    page.events.send(page.interface(), if (flags & 2 != 0) .fullscreen_changed else .changed);
}

const Page = struct {
    web: *anyopaque,
    delegate: o.Id,
    events: Engine.Events,
    observation: o.Id = null,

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
        .reset_magnification = resetMagnification,
        .handle_zoom_event = handleZoomEvent,
        .is_pinching = isPinching,
        .find = find,
        .evaluate = evaluate,
        .inspect = inspect,
    };
    fn deinit(raw: *anyopaque) void {
        const self = cast(raw);
        observations.broder_observation_stop(self.observation);
        broder_web_zoom_discard(self.web);
        passkeys.unregister(self.web);
        inspector.close(self.web);
        send(self.web, "setNavigationDelegate:", void, .{@as(o.Id, null)});
        send(self.web, "setUIDelegate:", void, .{@as(o.Id, null)});
        send(self.web, "stopLoading", void, .{});
        send(self.web, "removeFromSuperview", void, .{});
        o.release(self.web);
        allocator.destroy(self);
    }
    fn nativeView(raw: *anyopaque) *Engine.NativeView {
        return @ptrCast(cast(raw).web);
    }
    fn state(raw: *anyopaque) Engine.State {
        const web = cast(raw).web;
        return .{
            .url = o.text(send(send(web, "URL", o.Id, .{}), "absoluteString", o.Id, .{})),
            .title = o.text(send(web, "title", o.Id, .{})),
            .loading = send(web, "isLoading", bool, .{}),
            .can_go_back = send(web, "canGoBack", bool, .{}),
            .can_go_forward = send(web, "canGoForward", bool, .{}),
            .fullscreen = send(web, "fullscreenState", usize, .{}) != 0,
            .zoom = send(web, "pageZoom", f64, .{}),
        };
    }
    fn load(raw: *anyopaque, address: []const u8) Engine.Error!void {
        const url = send(o.cls("NSURL"), "URLWithString:", o.Id, .{o.string(address)}) orelse return error.InvalidURL;
        const web = cast(raw).web;
        if (send(url, "isFileURL", bool, .{})) {
            _ = send(web, "loadFileURL:allowingReadAccessToURL:", o.Id, .{ url, send(url, "URLByDeletingLastPathComponent", o.Id, .{}) });
        } else {
            const request = send(o.cls("NSURLRequest"), "requestWithURL:", o.Id, .{url});
            _ = send(web, "loadRequest:", o.Id, .{request});
        }
    }
    fn go(raw: *anyopaque, direction: Engine.Direction) void {
        switch (direction) {
            .back => _ = send(cast(raw).web, "goBack", o.Id, .{}),
            .forward => _ = send(cast(raw).web, "goForward", o.Id, .{}),
        }
    }
    fn reload(raw: *anyopaque, mode: Engine.Reload) Engine.Error!void {
        switch (mode) {
            .normal => _ = send(cast(raw).web, "reload", o.Id, .{}),
            .bypass_cache => _ = send(cast(raw).web, "reloadFromOrigin", o.Id, .{}),
        }
    }
    fn stop(raw: *anyopaque) void {
        send(cast(raw).web, "stopLoading", void, .{});
    }
    fn setZoom(raw: *anyopaque, zoom: f64) void {
        send(cast(raw).web, "setPageZoom:", void, .{zoom});
    }
    fn setActive(raw: *anyopaque, active: bool) void {
        if (!active) {
            passkeys.cancel(cast(raw).web);
            broder_web_zoom_cancel(cast(raw).web);
        }
    }
    fn resetMagnification(raw: *anyopaque) void {
        broder_web_zoom_reset(cast(raw).web);
    }
    fn handleZoomEvent(raw: *anyopaque, event: *Engine.NativeEvent) bool {
        broder_web_zoom_event(cast(raw).web, @ptrCast(event));
        return true;
    }
    fn isPinching(raw: *anyopaque) bool {
        return broder_web_zoom_is_pinching(cast(raw).web);
    }
    fn find(raw: *anyopaque, request: Engine.Find) void {
        const context = allocator.create(Engine.Find) catch {
            request.done(request.userdata, error.OutOfMemory);
            return;
        };
        context.* = request;
        broder_find(cast(raw).web, o.string(request.text), request.backwards, context, findDone);
    }
    fn findDone(raw: ?*anyopaque, found: bool) callconv(.c) void {
        const request: *Engine.Find = @ptrCast(@alignCast(raw.?));
        defer allocator.destroy(request);
        request.done(request.userdata, found);
    }
    fn evaluate(raw: *anyopaque, request: Engine.Evaluation) void {
        const context = allocator.create(Engine.Evaluation) catch {
            request.done(request.userdata, error.OutOfMemory);
            return;
        };
        context.* = request;
        broder_evaluate_json(cast(raw).web, o.string(request.script), context, evaluationDone);
    }
    fn evaluationDone(raw: ?*anyopaque, json: ?[*]const u8, len: usize) callconv(.c) void {
        const request: *Engine.Evaluation = @ptrCast(@alignCast(raw.?));
        defer allocator.destroy(request);
        request.done(request.userdata, if (json) |bytes| bytes[0..len] else error.Unavailable);
    }
    fn inspect(raw: *anyopaque) Engine.Error!void {
        const self = cast(raw);
        if (!inspector.show(self.web, self.delegate)) return error.Unsupported;
    }
};

extern "c" fn broder_geolocation_configure(o.Id) void;
extern "c" fn broder_web_zoom_discard(o.Id) void;
extern "c" fn broder_web_zoom_cancel(o.Id) void;
extern "c" fn broder_web_zoom_reset(o.Id) void;
extern "c" fn broder_web_zoom_event(o.Id, o.Id) void;
extern "c" fn broder_web_zoom_is_pinching(o.Id) bool;
extern "c" fn broder_find(o.Id, o.Id, bool, ?*anyopaque, *const fn (?*anyopaque, bool) callconv(.c) void) void;
extern "c" fn broder_evaluate_json(o.Id, o.Id, ?*anyopaque, *const fn (?*anyopaque, ?[*]const u8, usize) callconv(.c) void) void;

/// Test hook for exercising coalesced notifications around live tab moves.
pub fn setObserving(page: Engine.Page, enabled: bool) void {
    std.debug.assert(owns(page));
    const self: *Page = @ptrCast(@alignCast(page.userdata));
    observations.broder_observation_stop(self.observation);
    self.observation = if (enabled) observations.broder_observe_web(self.web, self, changed) else null;
}
