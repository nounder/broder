//! The handlers behind the native bridge of the Settings, History, Bookmarks
//! and Extensions pages.
const app = @import("app.zig");
const std = @import("std");
const o = @import("objc.zig");
const internal_bridge = @import("internal_bridge.zig");
const agent = @import("agent.zig");
const settings_service = @import("settings_service.zig");
const settings_commands = @import("settings_commands.zig");
const history_service = @import("history_service.zig");
const bookmarks_service = @import("bookmarks_service.zig");
const extensions_bridge = @import("extensions_bridge.zig");
const j = @import("internal_json.zig");
const a = @import("address.zig");
const model = @import("store.zig");
const sql = @import("database.zig");
const passkeys = @import("passkeys.zig");
const Id = o.Id;
const send = o.send;
const str = o.string;
const alloc = std.heap.c_allocator;
const ExtensionReply = app.ExtensionReply;
const appearanceChanged = app.appearanceChanged;
const Window = app.Window;
const extensionReply = app.extensionReply;
const pageForKind = app.pageForKind;
const notifyInternal = app.notifyInternal;
const highRefreshRate = app.highRefreshRate;
const agentChanged = app.agentChanged;
const report = app.report;
const forWeb = app.forWeb;
const blockerChanged = app.blockerChanged;
const defaultBrowserChanged = app.defaultBrowserChanged;
const openProfile = app.openProfile;

extern "c" fn origami_extensions_request(Id, Id, Id, Id, ExtensionReply) void;
extern "c" fn origami_is_default_browser() bool;
extern "c" fn origami_default_browser_pending() bool;
extern "c" fn origami_set_default_browser(*const fn (Id) callconv(.c) void) void;
pub fn settingsSnapshot(w: *Window) !Id {
    var agents: [agent.Provider.all.len]settings_service.AgentStatus = undefined;
    for (agent.Provider.all, &agents) |provider, *entry| entry.* = .{ .provider = provider, .available = provider.available() };
    return settings_service.snapshot(w.store.db, .{
        .private = w.mode == .private,
        .is_default = origami_is_default_browser(),
        .default_pending = origami_default_browser_pending(),
        .default_error = app.default_browser_error,
        .passkeys_available = passkeys.available(),
        .adblock_installed = if (app.blocker) |*b| try b.db.setting("adblock.identifier") != null else false,
        .adblock_enabled = if (app.blocker) |*b| b.enabled() else false,
        .high_refresh_rate = highRefreshRate(),
        .vertical_tabs = w.vertical_tabs,
        .trails = w.trails,
        .address_bar = w.address_bar,
        .navigation_buttons = w.navigation_buttons,
        .reload_button = w.reload_button,
        .sidebar_cut = app.sidebar_cut,
        .search_engine = app.searchEngine(),
        .search_agent = if (app.database) |db| settings_service.searchAgent(db) else null,
        .search_default = app.searchDefault(),
        .agents = &agents,
        .look = app.look,
        .adblock_updating = if (app.blocker) |b| b.updating else false,
        .adblock_status = if (app.blocker) |b| if (b.updating) b.status() else o.text(b.failure) else "",
        .adblock_summary = if (app.blocker) |b| try b.summary() else null,
        .download_directory = if (w.downloadManager()) |m| send(m.directory(), "path", Id, .{}) else send(str("~/Downloads"), "stringByExpandingTildeInPath", Id, .{}),
    });
}
fn applySettingsChanges(db: sql.Database, changes: settings_service.Changes) void {
    const sidebar_changed = changes.sidebar_controls.count() != 0;
    for (app.windows.items) |w| {
        if (w.closed or w.store.db.handle != db.handle) continue;
        if (sidebar_changed) {
            app.loadSidebarControls(w, changes.sidebar_controls) catch |err| report(err);
            // An orientation change below already lays out all affected windows.
            if (!changes.tabs) w.layout();
        }
        for (w.tabs.items) |tab| {
            if (tab.kind != .web or tab.web == null) continue;
            if (changes.zoom) send(tab.web, "setPageZoom:", void, .{model.zoom(db, a.url(o.text(tab.url))) catch 1});
            if (changes.camera) send(tab.web, "setCameraCaptureState:completionHandler:", void, .{ @as(usize, 0), @as(Id, null) });
            if (changes.microphone) send(tab.web, "setMicrophoneCaptureState:completionHandler:", void, .{ @as(usize, 0), @as(Id, null) });
        }
    }
    if (changes.tabs) app.tabSettingsChanged(db) catch |err| report(err);
    if (changes.adblock) blockerChanged();
    if (changes.appearance) appearanceChanged();
    if (changes.search) {
        agentChanged();
        for (app.windows.items) |w| {
            if (!w.closed and w.input != null) w.search() catch |err| report(err);
        }
    }
    if (changes.display or changes.appearance or changes.search) notifyInternal(.settings, null);
    if (changes.zoom or changes.camera or changes.microphone or changes.permissions or changes.location or changes.downloads or changes.links or changes.tabs or sidebar_changed) notifyInternal(.settings, db);
}
pub fn patchSettings(w: *Window, params: Id) !void {
    var patch = try settings_service.parsePatch(alloc, params);
    defer patch.deinit();
    const changes = try settings_service.apply(w.store.db, app.database orelse return error.NotAvailable, patch);
    // No WebKit effects or invalidations until all database writes commit.
    applySettingsChanges(w.store.db, changes);
}
pub fn internalDispatch(web: Id, method: Id, params: Id, token: Id) callconv(.c) void {
    dispatchInternal(web, o.text(method), params, token) catch |err| {
        internal_bridge.reject(token, @errorName(err), switch (err) {
            error.InvalidParameters, error.InvalidParams, error.InvalidCursor, error.InvalidVisitID, error.InvalidBookmarkID => "The request is invalid.",
            error.NotAvailable => "This action is unavailable in this browsing session.",
            error.MixedScopes => "Patch application-wide and private-session settings separately.",
            error.UnknownCommand => "This command is not supported.",
            error.MissingVisit => "This history entry no longer exists.",
            error.MissingBookmark => "This bookmark or group no longer exists.",
            else => "The action could not be completed.",
        });
        report(err);
    };
}
fn dispatchInternal(web: Id, method: []const u8, params: Id, token: Id) !void {
    if (!internal_bridge.valid(token)) return;
    const found = forWeb(web) orelse return error.NotAvailable;
    const w = found.window;
    const page = pageForKind(found.tab.kind) orelse return error.NotAvailable;
    if (page == .extensions) {
        const request = try extensions_bridge.parse(method, params);
        if (w.mode == .private) {
            if (request != .get) return error.NotAvailable;
            const result = j.object();
            j.set(result, "private", j.boolean(true));
            j.set(result, "items", j.array());
            j.set(result, "busy", j.boolean(false));
            j.set(result, "pending", j.nullValue());
            j.set(result, "installError", str(""));
            j.set(result, "logPath", j.nullValue());
            internal_bridge.reply(token, result);
            return;
        }
        if (request == .openStore) {
            _ = try w.store.add(.web, a.url("https://chromewebstore.google.com/"), true);
            try w.sync();
            internal_bridge.reply(token, j.object());
            return;
        }
        if (app.extension_manager == null) return error.NotAvailable;
        _ = o.retain(token);
        origami_extensions_request(app.extension_manager, str(method), params, token, extensionReply);
        return;
    }
    if (page == .history) {
        if (std.mem.eql(u8, method, "history.query")) {
            internal_bridge.reply(token, try history_service.query(w.store.db, params, w.mode == .private));
            return;
        }
        if (std.mem.eql(u8, method, "history.open")) {
            try j.keys(params, &.{"id"});
            const visit = try history_service.resolve(w.store.db, j.get(params, "id")) orelse return error.MissingVisit;
            _ = try w.addLinkTabFrom(found.tab.id, visit.url, true, visit.id);
            try w.sync();
            internal_bridge.reply(token, j.object());
            return;
        }
        if (std.mem.eql(u8, method, "history.delete")) {
            try history_service.delete(w.store.db, params);
            internal_bridge.reply(token, j.object());
            notifyInternal(.history, w.store.db);
            return;
        }
        return error.UnknownMethod;
    }
    if (page == .bookmarks) {
        if (std.mem.eql(u8, method, "bookmarks.get")) {
            internal_bridge.reply(token, try bookmarks_service.snapshot(w.store.db, params, w.mode == .private));
            return;
        }
        if (std.mem.eql(u8, method, "bookmarks.open")) {
            try j.keys(params, &.{"id"});
            const url = try bookmarks_service.resolve(w.store.db, j.get(params, "id")) orelse return error.MissingBookmark;
            _ = try w.addLinkTabFrom(found.tab.id, url, true, null);
            try w.sync();
            internal_bridge.reply(token, j.object());
            return;
        }
        const result = if (std.mem.eql(u8, method, "bookmarks.createGroup"))
            try bookmarks_service.createGroup(w.store.db, params)
        else if (std.mem.eql(u8, method, "bookmarks.update")) result: {
            try bookmarks_service.update(w.store.db, params);
            break :result j.object();
        } else if (std.mem.eql(u8, method, "bookmarks.delete")) result: {
            try bookmarks_service.delete(w.store.db, params);
            break :result j.object();
        } else return error.UnknownMethod;
        internal_bridge.reply(token, result);
        notifyInternal(.bookmarks, w.store.db);
        return;
    }
    if (std.mem.eql(u8, method, "settings.get")) {
        try j.keys(params, &.{});
        internal_bridge.reply(token, try settingsSnapshot(w));
        return;
    }
    if (std.mem.eql(u8, method, "settings.patch")) {
        try patchSettings(w, params);
    } else if (std.mem.eql(u8, method, "commands.execute")) {
        switch (try settings_commands.parse(params)) {
            .@"adblock.update" => {
                if (app.blocker) |*b| b.update() else return error.NotAvailable;
            },
            .@"downloads.chooseDirectory" => {
                const manager = w.downloadManager() orelse return error.NotAvailable;
                internal_bridge.chooseDirectory(web, token, manager.directory(), downloadDirectoryChosen);
                return;
            },
            .@"browser.setDefault" => {
                o.release(app.default_browser_error);
                app.default_browser_error = null;
                origami_set_default_browser(defaultBrowserChanged);
                notifyInternal(.settings, null);
            },
            .@"system.openPrivacy" => {
                if (!send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{a.url("x-apple.systempreferences:com.apple.preference.security")})) return error.NotAvailable;
            },
            .@"profile.reveal" => {
                if (w.mode == .private) return error.NotAvailable;
                try openProfile();
            },
        }
    } else return error.UnknownMethod;
    internal_bridge.reply(token, j.object());
}
fn downloadDirectoryChosen(web: Id, token: Id, url: Id) callconv(.c) void {
    if (!internal_bridge.valid(token)) return;
    const found = forWeb(web) orelse {
        internal_bridge.reject(token, "cancelled", "The page was closed.");
        return;
    };
    if (url != null) {
        const patch = j.object();
        j.set(patch, "downloads.directory", send(url, "path", Id, .{}));
        patchSettings(found.window, patch) catch {
            internal_bridge.reject(token, "storage", "The folder could not be saved.");
            return;
        };
    }
    const result = j.object();
    j.set(result, "cancelled", j.boolean(url == null));
    internal_bridge.reply(token, result);
}
