//! Browser engine interface. Like std.Io, an implementation is a context and a
//! vtable; callers never switch on the backend. All operations run on the UI
//! thread. An Engine must outlive its pages. Page is an owning handle: copying
//! it does not retain it, and deinit must be called exactly once.
const Engine = @This();

userdata: *anyopaque,
vtable: *const VTable,

pub const Error = error{ OutOfMemory, Unavailable, Unsupported, InvalidURL, InvalidStorage, InitializationFailed };
pub const NativeView = opaque {};
pub const NativeEvent = opaque {};
pub const Capabilities = struct {
    private_browsing: bool = false,
    find: bool = false,
    javascript: bool = false,
    inspector: bool = false,
    bypass_cache_reload: bool = false,
    site_permissions: bool = false,
    content_blocking: bool = false,
    phone_passkeys: bool = false,
    managed_downloads: bool = false,
};
pub const Options = struct {
    events: Events,
    /// Null selects persistent storage. A private group must outlive its pages.
    storage: ?Storage = null,
};
pub const VTable = struct {
    name: []const u8,
    capabilities: Capabilities = .{},
    create: *const fn (*anyopaque, Options) Error!Page,
    create_private_storage: *const fn (*anyopaque) Error!*anyopaque = unsupportedStorage,
    destroy_private_storage: *const fn (*anyopaque, *anyopaque) void = noStorage,
};
fn unsupportedStorage(_: *anyopaque) Error!*anyopaque {
    return error.Unsupported;
}
fn noStorage(_: *anyopaque, _: *anyopaque) void {
    unreachable;
}

pub fn name(engine: Engine) []const u8 {
    return engine.vtable.name;
}
pub fn capabilities(engine: Engine) Capabilities {
    return engine.vtable.capabilities;
}
pub fn create(engine: Engine, options: Options) Error!Page {
    if (options.storage) |storage| {
        if (storage.engine.userdata != engine.userdata or storage.engine.vtable != engine.vtable) return error.InvalidStorage;
        if (!engine.capabilities().private_browsing) return error.Unsupported;
    }
    return engine.vtable.create(engine.userdata, options);
}
pub fn createPrivateStorage(engine: Engine) Error!Storage {
    if (!engine.capabilities().private_browsing) return error.Unsupported;
    return .{ .engine = engine, .userdata = try engine.vtable.create_private_storage(engine.userdata) };
}
/// Owning storage group. Copying does not retain it; destroy after its pages.
pub const Storage = struct {
    engine: Engine,
    userdata: *anyopaque,
    pub fn deinit(storage: Storage) void {
        storage.engine.vtable.destroy_private_storage(storage.engine.userdata, storage.userdata);
    }
};

/// Strings in State and Event are borrowed until the next engine operation or
/// callback. Copy them before retaining them or pumping the event loop.
pub const State = struct {
    url: []const u8 = "",
    title: []const u8 = "",
    loading: bool = false,
    can_go_back: bool = false,
    can_go_forward: bool = false,
    fullscreen: bool = false,
    zoom: f64 = 1,
};
pub const Event = union(enum) {
    changed,
    navigation_started,
    navigation_finished,
    fullscreen_changed,
    close_requested,
    open_url: struct { url: []const u8, activate: bool = true, new_window: bool = false },
};
pub const Events = struct {
    userdata: ?*anyopaque = null,
    emit: *const fn (?*anyopaque, Page, Event) void,
    pub fn send(events: Events, page: Page, event: Event) void {
        events.emit(events.userdata, page, event);
    }
};
pub const Direction = enum { back, forward };
pub const Reload = enum { normal, bypass_cache };
pub const Find = struct {
    text: []const u8,
    backwards: bool = false,
    userdata: ?*anyopaque,
    done: *const fn (?*anyopaque, Error!bool) void,
};
pub const Evaluation = struct {
    script: []const u8,
    userdata: ?*anyopaque,
    /// JSON is borrowed for the duration of the callback. Undefined is "null".
    done: *const fn (?*anyopaque, Error![]const u8) void,
};

pub const Page = struct {
    userdata: *anyopaque,
    vtable: *const Page.VTable,

    pub const VTable = struct {
        deinit: *const fn (*anyopaque) void,
        native_view: *const fn (*anyopaque) *NativeView,
        state: *const fn (*anyopaque) State,
        load: *const fn (*anyopaque, []const u8) Error!void,
        go: *const fn (*anyopaque, Direction) void,
        reload: *const fn (*anyopaque, Reload) Error!void,
        stop: *const fn (*anyopaque) void,
        set_zoom: *const fn (*anyopaque, f64) void,
        set_active: *const fn (*anyopaque, bool) void = Page.ignoreActive,
        reset_magnification: *const fn (*anyopaque) void = Page.ignoreMagnification,
        handle_zoom_event: *const fn (*anyopaque, *NativeEvent) bool = Page.unhandledZoomEvent,
        is_pinching: *const fn (*anyopaque) bool = Page.notPinching,
        find: *const fn (*anyopaque, Find) void = Page.unsupportedFind,
        evaluate: *const fn (*anyopaque, Evaluation) void = Page.unsupportedEvaluation,
        inspect: *const fn (*anyopaque) Error!void = Page.unsupportedInspector,
    };
    fn ignoreActive(_: *anyopaque, _: bool) void {}
    fn ignoreMagnification(_: *anyopaque) void {}
    fn unhandledZoomEvent(_: *anyopaque, _: *NativeEvent) bool {
        return false;
    }
    fn notPinching(_: *anyopaque) bool {
        return false;
    }
    fn unsupportedFind(_: *anyopaque, request: Find) void {
        request.done(request.userdata, error.Unsupported);
    }
    fn unsupportedEvaluation(_: *anyopaque, request: Evaluation) void {
        request.done(request.userdata, error.Unsupported);
    }
    fn unsupportedInspector(_: *anyopaque) Error!void {
        return error.Unsupported;
    }

    /// Revoke events before freeing native state. Async request callbacks still
    /// complete exactly once (including cancellation), so their contexts can be
    /// released. They must not assume the Page is still alive.
    pub fn deinit(page: Page) void {
        page.vtable.deinit(page.userdata);
    }
    /// Borrowed platform surface, owned by the Page. AppKit may attach, resize,
    /// focus, or hide it; browser operations must go through this interface.
    pub fn nativeView(page: Page) *NativeView {
        return page.vtable.native_view(page.userdata);
    }
    pub fn state(page: Page) State {
        return page.vtable.state(page.userdata);
    }
    pub fn load(page: Page, url: []const u8) Error!void {
        return page.vtable.load(page.userdata, url);
    }
    pub fn go(page: Page, direction: Direction) void {
        page.vtable.go(page.userdata, direction);
    }
    pub fn reload(page: Page, mode: Reload) Error!void {
        return page.vtable.reload(page.userdata, mode);
    }
    pub fn stop(page: Page) void {
        page.vtable.stop(page.userdata);
    }
    pub fn setZoom(page: Page, zoom: f64) void {
        if (!@import("std").math.isFinite(zoom)) return;
        page.vtable.set_zoom(page.userdata, @min(5, @max(0.25, zoom)));
    }
    pub fn setActive(page: Page, active: bool) void {
        page.vtable.set_active(page.userdata, active);
    }
    pub fn resetMagnification(page: Page) void {
        page.vtable.reset_magnification(page.userdata);
    }
    pub fn handleZoomEvent(page: Page, event: *NativeEvent) bool {
        return page.vtable.handle_zoom_event(page.userdata, event);
    }
    pub fn isPinching(page: Page) bool {
        return page.vtable.is_pinching(page.userdata);
    }
    pub fn find(page: Page, request: Find) void {
        page.vtable.find(page.userdata, request);
    }
    pub fn evaluate(page: Page, request: Evaluation) void {
        page.vtable.evaluate(page.userdata, request);
    }
    pub fn inspect(page: Page) Error!void {
        return page.vtable.inspect(page.userdata);
    }
};
