const std = @import("std");
const builtin = @import("builtin");
const o = @import("objc.zig");
const native_ui = @import("ui_native.zig");
const ui = @import("ui.zig");
const palette = @import("palette.zig");
const palette_chrome = @import("palette_chrome.zig");
const tab_cell = @import("tab_cell.zig");
const tab_strip = @import("tab_strip.zig");
const tab_motion = @import("tab_animation.zig");
const favicons = @import("favicons.zig");
var icon_cache = favicons.Cache{ .changed = iconsChanged };
const a = @import("address.zig");
const model = @import("store.zig");
const sql = @import("database.zig");
const policies = @import("policies.zig");
const adblock = @import("adblock.zig");
const downloads = @import("downloads.zig");
const Engine = @import("Engine.zig");
const WebKit = @import("engine/WebKit.zig");
const Ladybird = @import("engine/Ladybird.zig");
var webkit_backend = WebKit{};
var ladybird_backend: ?Ladybird = null;
var chosen_engine: ?Engine = null;
const web_inspector = @import("web_inspector.zig");
const file_types = @import("file_types.zig");
const passkeys = @import("passkeys.zig");
var blocker: ?adblock.Blocker = null;
var download_manager: ?downloads.Manager = null;
extern "c" fn broder_tab_drag_bind(Id, Id, Id, Id, Id) void;
extern "c" fn broder_tab_drag_indicator(Id, f64, bool) void;
extern "c" fn broder_permission(Id, isize) void;
extern "c" fn broder_web_zoom_is_pinching(Id) bool;
extern "c" fn broder_is_default_browser() bool;
extern "c" fn broder_default_browser_pending() bool;
extern "c" fn broder_set_default_browser(*const fn (Id) callconv(.c) void) void;
const Id = o.Id;
const send = o.send;
const str = o.string;
const alloc = std.heap.c_allocator;
extern "c" fn getenv([*:0]const u8) ?[*:0]const u8;
extern "c" fn broder_policy(Id, isize) void;
extern "c" fn broder_block_copy(Id) Id;
extern "c" fn broder_block_release(Id) void;
extern "c" fn broder_alert_done(Id) void;
extern "c" fn broder_confirm_done(Id, bool) void;
extern "c" fn broder_prompt_done(Id, Id) void;
extern "c" fn broder_context_menu_done(Id, Id) void;
extern "c" fn broder_open_panel_done(Id, Id) void;
extern "c" fn broder_open_panel_create(Id, Id, ?*anyopaque, *const fn (?*anyopaque, Id) callconv(.c) void) Id;
extern "c" fn broder_open_panel_begin(Id, Id) void;
extern "c" fn broder_open_panel_cancel(Id) void;
extern "c" fn NSStringFromRect(o.Rect) Id;
extern "c" fn NSRectFromString(Id) o.Rect;
extern "c" var NSRunLoopCommonModes: Id;
extern "c" var NSEventTrackingRunLoopMode: Id;

pub var application: Id = null;
var delegate: Id = null;
var database: ?sql.Database = null;
var windows: std.ArrayList(*Window) = .empty;
var terminating = false;
var ready = false;
var pending_urls: std.ArrayList(Id) = .empty;
var default_browser_error: Id = null;
const command: usize = 1 << 20;
const shift: usize = 1 << 17;
const option: usize = 1 << 19;
const control: usize = 1 << 18;
const content_inset: f64 = 5;
const content_top: f64 = 41;
const content_radius: f64 = 10;
fn contentFrame(size: o.Size) o.Rect {
    return o.rect(content_inset, content_top, @max(0, size.width - content_inset * 2), @max(0, size.height - content_top - content_inset));
}
const Action = enum(isize) { new_tab, new_window, new_private_window, address, palette, close_tab, close_window, close_others, reopen, reopen_tab, reopen_window, back, forward, reload, reload_origin, stop, history, downloads, settings, find, find_next, find_previous, zoom_in, zoom_out, zoom_reset, next_tab, previous_tab, inspector, profile, quit };
fn privateColor(lightness: f64) Id {
    return send(o.cls("NSColor"), "colorWithSRGBRed:green:blue:alpha:", Id, .{ lightness * 1.15, lightness * 0.72, lightness * 1.65, @as(f64, 1) });
}
const Tab = struct {
    id: Id,
    kind: model.Kind,
    web: Id = null,
    page: ?Engine.Page = null,
    url: Id = null,
    title: Id = null,
    draft: Id = null,
    last_url: Id = null,
    visit: ?i64 = null,
    cell: ?tab_cell.Cell = null,
    favicon: Id = null,
    icon_candidates: Id = null,
    icon_candidate: usize = 0,
    icon_generation: u64 = 0,
    fn deinit(self: *Tab) void {
        if (self.cell) |*cell| cell.remove();
        o.release(self.favicon);
        o.release(self.icon_candidates);
        if (self.page) |page| page.deinit();
        o.release(self.id);
        o.release(self.url);
        o.release(self.title);
        o.release(self.draft);
        o.release(self.last_url);
        alloc.destroy(self);
    }
    fn isWebKit(self: *const Tab) bool {
        return if (self.page) |page| WebKit.owns(page) else false;
    }
};
const Result = struct {
    title: Id,
    subtitle: Id,
    symbol: Id,
    action: Id,
    address: Id,
    tab: Id,
    window: Id,
    fn deinit(self: Result) void {
        inline for (.{ "title", "subtitle", "symbol", "action", "address", "tab", "window" }) |field| o.release(@field(self, field));
    }
};
const Dialog = struct { tab: *Tab, block: Id, kind: enum { alert, confirm, prompt, permission }, origin: Id = null, permission_kinds: []const policies.Kind = &.{} };
const FilePanel = struct { tab: *Tab, session: Id };
const WindowAction = struct { window: *Window, action: Action };
fn commandClicked(context: WindowAction, _: ui.Button) void {
    perform(context.window, context.action) catch |err| report(err);
}
fn v(object: Id) ui.View {
    return ui.native.view(object);
}

const SettingsControls = struct {
    group: ui.View,
    checkbox: ui.Checkbox,
    update: ui.Button,
    status: ui.Label,
    summary: ui.Label,
    hint: ui.Label,
};
const Window = struct {
    const DownloadProgress = struct { id: Id, progress: ui.Progress, label: ui.Label };
    const Mode = enum { regular, private };
    mode: Mode = .regular,
    // Window objects remain registered until application shutdown. The owner may
    // have a closed UI while descendants still use its storage; no parent walk.
    storage_owner: ?*Window = null,
    storage_users: usize = 0,
    engine_storage: ?Engine.Storage = null,
    owned_downloads: ?downloads.Manager = null,
    owned_download_host: Id = null,
    owned_icons: favicons.Cache = .{ .changed = iconsChanged },
    private_badge: Id = null,
    ui_scope: ui.Scope,
    native: Id,
    root: Id,
    backdrop: Id,
    window_glass: Id = null,
    strip: Id,
    strip_doc: Id,
    strip_tabs: Id,
    tab_drag_active: bool = false,
    tab_drag_external: bool = false,
    tab_drag_window_hidden: bool = false,
    tab_drop_slot: usize = 0,
    rendered_tab_count: usize = 0,
    new_tab_button: ?ui.Button = null,
    download_progress: std.ArrayList(DownloadProgress) = .empty,
    content: Id,
    native_page: Id = null,
    native_scroll: ?ui.Scroll = null,
    settings_controls: ?SettingsControls = null,
    store: model.Store,
    tabs: std.ArrayList(*Tab) = .empty,
    overlay: Id = null,
    surface: Id = null,
    input: Id = null,
    results_view: Id = null,
    results_scroll: Id = null,
    results: std.ArrayList(Result) = .empty,
    selection: usize = 0,
    palette_rows: ?palette.Rows = null,
    palette_actions: ?palette_chrome.Footer = null,
    footer: Id = null,
    palette_escape: Id = null,
    palette_embedded: bool = false,
    find_panel: Id = null,
    find_input: Id = null,
    find_message: Id = null,
    dialog: ?Dialog = null,
    file_panel: ?FilePanel = null,
    dialog_input: Id = null,
    history_input: Id = null,
    history_list: Id = null,
    rendered_tab: Id = null,
    closed: bool = false,
    attachment_timer: Id = null,
    attachment_expiry: ?f64 = null,

    fn childWindow(self: *Window, url: Id, create_initial: bool) !*Window {
        return makeWindowMode(null, url, create_initial, self.mode, self);
    }
    fn releaseStorage(self: *Window) void {
        const owner = self.storage_owner orelse return;
        self.storage_owner = null;
        std.debug.assert(owner.storage_users > 0);
        owner.storage_users -= 1;
        if (owner.storage_users != 0) return;
        owner.owned_icons.deinit();
        owner.owned_downloads.?.deinit();
        owner.owned_downloads = null;
        o.release(owner.owned_download_host);
        owner.owned_download_host = null;
        if (owner.engine_storage) |storage| storage.deinit();
        owner.engine_storage = null;
        owner.store.db.deinit();
    }
    fn downloadManager(self: *Window) ?*downloads.Manager {
        if (self.closed) return null;
        if (self.mode == .private) {
            const owner = self.storage_owner orelse return null;
            return if (owner.owned_downloads) |*manager| manager else null;
        }
        return if (download_manager) |*manager| manager else null;
    }
    fn iconCache(self: *Window) *favicons.Cache {
        std.debug.assert(!self.closed);
        return if (self.mode == .private) &self.storage_owner.?.owned_icons else &icon_cache;
    }
    fn navigationIcon(self: *Window, tab: *Tab, url: Id) void {
        const cached = self.iconCache().forPage(url);
        const previous_origin = a.origin(a.url(o.text(tab.url)));
        const same_origin = previous_origin != null and eq(previous_origin, a.origin(url));
        if (cached == null and same_origin and tab.favicon != null) return;
        const image = o.retain(cached);
        o.release(tab.favicon);
        tab.favicon = image;
    }
    fn pageOptions(self: *Window) Engine.Options {
        return .{ .events = .{ .emit = pageEvent }, .storage = if (self.mode == .private) self.storage_owner.?.engine_storage else null };
    }
    fn configureWeb(self: *Window, config: Id) void {
        _ = browserEngine();
        webkit_backend.configure(config, self.pageOptions().storage);
    }
    fn createWebView(self: *Window, tab: *Tab, config: Id) !void {
        std.debug.assert(tab.page == null);
        _ = browserEngine();
        tab.page = try webkit_backend.createWithConfiguration(self.pageOptions(), config);
        tab.web = @ptrCast(tab.page.?.nativeView());
    }
    fn ensureWebView(self: *Window, tab: *Tab) !void {
        if (tab.page != null) return;
        tab.page = try browserEngine().create(self.pageOptions());
        tab.web = @ptrCast(tab.page.?.nativeView());
    }
    fn enginePage(self: *Window) ?Engine.Page {
        return if (self.selected()) |tab| tab.page else null;
    }
    fn selected(self: *Window) ?*Tab {
        const id = self.store.selected() catch return null;
        for (self.tabs.items) |tab| if (eq(tab.id, id)) {
            return tab;
        };
        return null;
    }
    fn showingStartPage(self: *Window) bool {
        const tab = self.selected() orelse return false;
        return tab.kind == .web and tab.web == null and o.text(tab.url).len == 0;
    }
    fn web(self: *Window) Id {
        return if (self.selected()) |tab| tab.web else null;
    }
    fn addLinkTab(self: *Window, source: Id, url: Id, select_tab: bool) !Id {
        return self.store.addFrom(source, url, select_tab);
    }
    fn syncTabs(self: *Window) !void {
        const rows = try self.store.rows();
        defer rows.deinit();
        var updated: std.ArrayList(*Tab) = .empty;
        errdefer {
            // Existing tabs still belong to self.tabs until the list commits.
            // New tabs already own WebViews and observers, even before attach.
            for (updated.items) |tab| {
                if (std.mem.indexOfScalar(*Tab, self.tabs.items, tab) == null) tab.deinit();
            }
            updated.deinit(alloc);
        }
        while (try rows.next()) {
            var existing: ?*Tab = null;
            for (self.tabs.items) |tab| {
                if (std.mem.eql(u8, o.text(tab.id), rows.text(0))) {
                    existing = tab;
                    break;
                }
            }
            if (existing) |tab| try updated.append(alloc, tab) else {
                const kind = std.meta.stringToEnum(model.Kind, rows.text(1)) orelse return error.InvalidTabKind;
                const tab = try alloc.create(Tab);
                tab.* = .{ .id = o.retain(str(rows.text(0))), .kind = kind, .url = o.retain(str(rows.text(2))), .title = o.retain(str(rows.text(3))) };
                errdefer tab.deinit();
                if (tab.kind == .web and o.text(tab.url).len > 0) try load(self, tab, a.url(o.text(tab.url)));
                try updated.append(alloc, tab);
            }
        }
        for (self.tabs.items) |tab| {
            var found = false;
            for (updated.items) |item| {
                if (item == tab) {
                    found = true;
                    break;
                }
            }
            if (!found) {
                if (self.file_panel) |panel| if (panel.tab == tab) self.cancelFilePanel();
                if (self.dialog) |d| {
                    if (d.tab == tab) self.finishDialog(false);
                }
                tab.deinit();
            }
        }
        self.tabs.deinit(alloc);
        self.tabs = updated;
    }
    fn sync(self: *Window) !void {
        // Once committed, self.tabs must survive any later attachment/UI error.
        try self.syncTabs();
        const tab = self.selected();
        if (self.file_panel) |panel| if (tab != panel.tab) self.cancelFilePanel();
        self.renderTabs();
        try self.attach();
        const id = if (tab) |t| t.id else null;
        if (!eq(id, self.rendered_tab)) {
            self.dismissFind();
            if (self.dialog) |d| {
                if (tab == null or d.tab != tab.?) self.finishDialog(false);
            }
            self.dismissPalette();
            if (self.native_page != null) {
                native_ui.remove(self.native_page);
                self.native_page = null;
                self.native_scroll = null;
                self.settings_controls = null;
                self.clearDownloadProgress();
            }
            o.release(self.rendered_tab);
            self.rendered_tab = o.retain(id);
            if (tab) |t| {
                if (t.kind != .web) try self.renderNative(t.kind) else if (self.showingStartPage()) self.renderEmpty();
            }
        }
        self.layout();
        if (self.showingStartPage()) {
            if (self.input == null) try self.presentPalette(false);
            self.store.palette = true;
        }
        if (!self.store.palette and self.dialog == null and !webFullscreen(self.web())) _ = send(self.native, "makeFirstResponder:", bool, .{self.web()});
    }
    fn attach(self: *Window) !void {
        if (self.closed) return;
        const current = self.selected();
        const attached = try self.store.attached(model.now());
        defer attached.deinit();
        var ids: [10]Id = @splat(null);
        var n: usize = 0;
        var expiry: ?f64 = null;
        while (try attached.next()) {
            ids[n] = str(attached.text(0));
            n += 1;
            if (!attached.isNull(1)) expiry = @min(expiry orelse std.math.inf(f64), attached.real(1));
        }
        self.scheduleAttachmentExpiry(expiry);
        for (self.tabs.items) |tab| {
            if (tab.web == null) continue;
            // WebKit temporarily replaces this view with a placeholder and owns
            // its parent/frame throughout entry, presentation and exit.
            if (webFullscreen(tab.web)) {
                tab.page.?.setActive(current == tab);
                continue;
            }
            var keep = false;
            for (ids[0..n]) |id| {
                if (eq(id, tab.id)) {
                    keep = true;
                    break;
                }
            }
            if (keep) {
                if (send(tab.web, "superview", Id, .{}) != self.content) native_ui.add(self.content, tab.web);
                send(tab.web, "setHidden:", void, .{current != tab});
                native_ui.frame(tab.web, native_ui.bounds(self.content));
            } else native_ui.remove(tab.web);
            // Native engines need the final host window and screen to update
            // visibility, focus, device scale and refresh rate.
            tab.page.?.setActive(current == tab and !self.store.palette);
        }
    }
    fn cancelAttachmentExpiry(self: *Window) void {
        send(self.attachment_timer, "invalidate", void, .{});
        o.release(self.attachment_timer);
        self.attachment_timer = null;
        self.attachment_expiry = null;
    }
    fn scheduleAttachmentExpiry(self: *Window, expiry: ?f64) void {
        if (self.attachment_expiry == expiry) return;
        self.cancelAttachmentExpiry();
        const at = expiry orelse return;
        self.attachment_expiry = at;
        const date = send(o.cls("NSDate"), "dateWithTimeIntervalSince1970:", Id, .{at});
        self.attachment_timer = o.retain(send(o.cls("NSTimer"), "timerWithTimeInterval:target:selector:userInfo:repeats:", Id, .{ @max(0, at - model.now()), delegate, o.sel("attachmentExpired:"), self.native, false }));
        send(self.attachment_timer, "setFireDate:", void, .{date});
        send(send(o.cls("NSRunLoop"), "mainRunLoop", Id, .{}), "addTimer:forMode:", void, .{ self.attachment_timer, NSRunLoopCommonModes });
    }
    fn renderTabs(self: *Window) void {
        const current = self.selected();
        const animate = self.rendered_tab_count != 0 and self.rendered_tab_count != self.tabs.items.len;
        for (self.tabs.items, 0..) |tab, i| {
            if (tab.cell == null) {
                tab.cell = tab_cell.Cell.init(&self.ui_scope, v(self.strip_tabs), self, tabCallback, tabCloseCallback, tab.kind.symbol());
                tab.cell.?.opening = self.rendered_tab_count != 0;
                const menu = o.new("NSMenu");
                _ = menuItem(menu, "Close Tab", "closeTabItem:", "", 0, @intCast(i));
                _ = menuItem(menu, "Close Other Tabs", "closeOthersItem:", "", 0, @intCast(i));
                _ = menuItem(menu, "Move to New Window", "moveTabItem:", "", 0, @intCast(i));
                _ = menuItem(menu, "Copy Address", "copyTabItem:", "", 0, @intCast(i));
                send(ui.native.id(tab.cell.?.button), "setMenu:", void, .{menu});
                o.release(menu);
            }
            self.updateTab(tab, i, current);
        }
        if (self.new_tab_button == null) {
            const button = self.ui_scope.button(v(self.strip_tabs), .{ .accessibility_label = "New Tab", .on_click = ui.onClick(WindowAction{ .window = self, .action = Action.new_tab }, commandClicked) });
            const icon = ui.image(button.view(), .{ .symbol = "plus", .point_size = 16, .frame = o.rect(6, 7, 16, 16) });
            send(ui.native.id(icon), "setImageScaling:", void, .{@as(usize, 3)}); // Fit the favicon-sized slot, including upscaling.
            send(ui.native.id(button), "setWantsLayer:", void, .{true});
            self.new_tab_button = button;
        }
        self.layoutTabsAnimated(animate);
        self.rendered_tab_count = self.tabs.items.len;
    }
    fn updateTab(self: *Window, tab: *Tab, index: usize, current: ?*Tab) void {
        const title = if (tab == current and tab.kind == .web and o.text(tab.url).len > 0) o.text(tab.url) else o.text(tab.title);
        if (tab.cell) |*cell| {
            cell.setLoading(if (tab.page) |page_| page_.state().loading else false);
            cell.update(index, title, tab == current, tab.favicon, tab.kind.symbol());
            const preview_content = if (tab.kind == .web and o.text(tab.url).len > 0) tab.web else if (tab == current) self.content else null;
            broder_tab_drag_bind(ui.native.id(cell.button), self.strip_doc, tab.id, preview_content, tab.title);
            if (self.mode == .private) {
                cell.setStyle(.classic);
                if (cell.glass != null) {
                    send(cell.glass, "setTintColor:", void, .{privateColor(0.10)});
                } else native_ui.background(ui.native.id(cell.root), if (tab == current) self.contentBackground() else privateColor(0.18), 6);
            }
        }
    }
    fn updateTabMetadata(self: *Window, tab: *Tab) void {
        for (self.tabs.items, 0..) |item, i| if (item == tab) {
            self.updateTab(tab, i, self.selected());
            return;
        };
    }
    fn layoutTabs(self: *Window) void {
        self.layoutTabsAnimated(false);
    }
    fn tabLayout(self: *Window) tab_strip.Layout {
        return tab_strip.Layout.init(native_ui.bounds(self.strip).size.width, self.tabs.items.len + @intFromBool(self.tab_drag_external));
    }
    fn layoutTabsAnimated(self: *Window, animate: bool) void {
        const frame = native_ui.bounds(self.strip);
        if (!std.meta.eql(v(self.strip_doc).frame(), frame)) native_ui.frame(self.strip_doc, frame);
        if (!std.meta.eql(v(self.strip_tabs).frame(), frame)) native_ui.frame(self.strip_tabs, frame);
        const geometry = self.tabLayout();
        for (self.tabs.items) |tab| if (tab.cell) |*cell| cell.layout(geometry, animate);
        if (self.new_tab_button) |button| {
            const target = o.rect(geometry.buttonX(), 5, tab_strip.button_width, 30);
            if (!std.meta.eql(button.view().frame(), target)) tab_motion.frame(ui.native.id(button), target, animate);
        }
    }
    fn contentBackground(self: *Window) Id {
        if (self.mode == .private) return privateColor(0.30);
        const style = if (self.selected()) |tab| if (tab.cell) |cell| cell.style else null else null;
        return tab_cell.selectedBackground(v(self.root), style);
    }
    fn renderEmpty(self: *Window) void {
        // The native palette is the page. Empty tabs allocate no WebKit view.
        const page = native_ui.view("BroderView", native_ui.bounds(self.content));
        native_ui.add(self.content, page);
        o.release(page);
        self.native_page = page;
    }
    fn paletteFrame(self: *Window) o.Rect {
        const size = native_ui.bounds(self.root).size;
        const top = @min(84, size.height * 0.1);
        const width = @min(750, size.width - 48);
        const height = @min(475, size.height - top - 24);
        const frame = o.rect((size.width - width) / 2, top, width, height);
        // Both presentations occupy exactly the same window coordinates.
        return if (self.palette_embedded)
            send(self.native_page, "convertRect:fromView:", o.Rect, .{ frame, self.root })
        else
            frame;
    }
    fn layout(self: *Window) void {
        const size = native_ui.bounds(self.root).size;
        native_ui.frame(self.backdrop, native_ui.bounds(self.root));
        native_ui.frame(self.window_glass, native_ui.bounds(self.root));
        var strip_right = size.width - 12;
        if (self.private_badge != null) {
            const window_control = send(self.native, "standardWindowButton:", Id, .{@as(usize, 2)});
            const control_frame = send(self.root, "convertRect:fromView:", o.Rect, .{ send(window_control, "frame", o.Rect, .{}), send(window_control, "superview", Id, .{}) });
            const margin = @max(0, 82 + tab_cell.inset - control_frame.origin.x - control_frame.size.width);
            const label_size = send(self.private_badge, "fittingSize", o.Size, .{});
            const label_x = size.width - margin - label_size.width;
            native_ui.frame(self.private_badge, o.rect(label_x, (40 - label_size.height) / 2, label_size.width, label_size.height));
            strip_right = label_x - margin;
        }
        native_ui.frame(self.strip, o.rect(82, 0, @max(0, strip_right - 82), 40));
        self.layoutTabs();
        native_ui.frame(self.content, contentFrame(size));
        const start_page = self.showingStartPage();
        const background = if (start_page) native_ui.color("clearColor") else self.contentBackground();
        native_ui.background(self.content, background, if (start_page) 0 else content_radius);
        native_ui.border(self.content, 0.12);
        send(send(self.content, "layer", Id, .{}), "setBorderWidth:", void, .{@as(f64, if (start_page) 0 else 0.5)});
        for (self.tabs.items) |tab| if (tab.web != null and !webFullscreen(tab.web)) {
            native_ui.frame(tab.web, native_ui.bounds(self.content));
        };
        if (self.native_page != null) {
            native_ui.frame(self.native_page, native_ui.bounds(self.content));
            native_ui.background(self.native_page, background, 0);
        }
        if (self.overlay != null) native_ui.frame(self.overlay, o.rect(0, 0, size.width, size.height));
        if (self.surface != null and self.dialog == null) {
            const frame = self.paletteFrame();
            const w = frame.size.width;
            const h = frame.size.height;
            const changed = native_ui.bounds(self.surface).size.width != w or native_ui.bounds(self.surface).size.height != h;
            native_ui.frame(self.surface, frame);
            native_ui.frame(self.input, o.rect(56, 20, w - 130, 32));
            native_ui.frame(self.results_scroll, o.rect(8, 68, w - 16, h - 132));
            native_ui.frame(self.footer, o.rect(16, h - 64, w - 32, 64));
            native_ui.frame(self.palette_escape, o.rect(w - 50, 23, 30, 22));
            if (changed and self.results_view != null) self.renderResults();
        }
        if (self.find_panel != null) native_ui.frame(self.find_panel, o.rect(size.width - 404, 53, 380, 44));
        for (0..3) |i| {
            const button = send(self.native, "standardWindowButton:", Id, .{i});
            var f = send(button, "frame", o.Rect, .{});
            const parent = send(button, "superview", Id, .{});
            f.origin.y = native_ui.bounds(parent).size.height - 20 - f.size.height / 2;
            native_ui.frame(button, f);
        }
    }
    fn dismissPalette(self: *Window) void {
        if (self.dialog != null) return;
        if (self.palette_rows) |*rows| rows.deinit();
        self.palette_rows = null;
        self.palette_actions = null;
        // Embedded surfaces have no modal overlay to own their lifetime.
        native_ui.remove(self.surface);
        if (self.overlay != null) native_ui.remove(self.overlay);
        self.overlay = null;
        self.surface = null;
        self.input = null;
        self.results_view = null;
        self.results_scroll = null;
        self.footer = null;
        self.palette_escape = null;
        self.palette_embedded = false;
        self.store.palette = false;
        for (self.results.items) |r| r.deinit();
        self.results.clearRetainingCapacity();
        if (self.enginePage()) |page_| page_.setActive(true);
        if (!webFullscreen(self.web())) _ = send(self.native, "makeFirstResponder:", bool, .{self.web()});
    }
    fn cancelPalette(self: *Window) void {
        if (!self.palette_embedded) {
            self.dismissPalette();
            return;
        }
        // Escape clears a draft without removing the new tab's native contents.
        ui.native.textField(self.input).setText("");
        self.search() catch |err| report(err);
        _ = send(self.native, "makeFirstResponder:", bool, .{self.input});
    }
    fn presentPalette(self: *Window, edit: bool) !void {
        if (self.dialog != null) return;
        if (self.enginePage()) |page_| page_.setActive(false);
        self.cancelFilePanel();
        if (self.palette_embedded and self.input != null and self.showingStartPage()) {
            _ = send(self.native, "makeFirstResponder:", bool, .{self.input});
            if (edit) ui.native.textField(self.input).selectAll();
            return;
        }
        self.dismissPalette();
        self.store.present();
        self.palette_embedded = self.showingStartPage();
        const parent = if (self.palette_embedded) self.native_page else blk: {
            const overlay = native_ui.view("BroderOverlay", native_ui.bounds(self.root));
            native_ui.background(overlay, native_ui.alpha(native_ui.color("blackColor"), 0.2), 0);
            native_ui.add(self.root, overlay);
            o.release(overlay);
            self.overlay = overlay;
            break :blk overlay;
        };
        const frame = self.paletteFrame();
        const w = frame.size.width;
        const h = frame.size.height;
        const surface = native_ui.view("BroderView", frame);
        native_ui.add(parent, surface);
        o.release(surface);
        self.surface = surface;
        const contents = self.paletteContents(surface);
        const search_icon = ui.image(v(contents), .{ .symbol = "magnifyingglass", .frame = o.rect(20, 22, 24, 24), .point_size = 20 });
        palette_chrome.secondaryImage(search_icon);
        self.input = ui.native.id(self.ui_scope.textField(v(contents), .{ .placeholder = if (self.mode == .private) "Search private tabs, history and commands…" else if (self.palette_embedded) "Search or enter an address…" else "Search tabs, history and commands…", .frame = o.rect(56, 20, w - 130, 32), .on_change = ui.onChange(ui.TextField, self, textChanged), .on_command = ui.onCommand(self, textCommand), .bordered = false, .draws_background = false, .font_size = 20, .accessibility_label = "Command Palette Input" }));
        if (self.palette_embedded) {
            if (self.selected()) |tab| ui.native.textField(self.input).setText(o.text(tab.draft));
        } else if (edit) {
            if (self.selected()) |tab| ui.native.textField(self.input).setText(o.text(tab.url));
        }
        if (!self.palette_embedded) {
            self.palette_escape = ui.native.id(self.ui_scope.button(v(contents), .{ .frame = o.rect(w - 50, 23, 30, 22), .accessibility_label = "Dismiss Command Palette", .tooltip = "Dismiss Command Palette", .on_click = ui.onClick(self, dismissCallback) }));
            _ = palette_chrome.Keycap.init(v(self.palette_escape), .{ .text = "esc" });
        }
        const doc = native_ui.view("BroderView", o.rect(0, 0, w - 16, 0));
        self.results_view = doc;
        self.results_scroll = ui.native.id(ui.scroll(v(contents), v(doc), .{ .frame = o.rect(8, 68, w - 16, h - 132) }));
        send(self.results_scroll, "setScrollerStyle:", void, .{@as(isize, 1)}); // Native overlay thumb, without a permanent track.
        send(self.results_scroll, "setAutohidesScrollers:", void, .{true});
        send(send(self.results_scroll, "verticalScroller", Id, .{}), "setControlSize:", void, .{@as(usize, 1)});
        o.release(doc);
        self.footer = native_ui.view("BroderView", o.rect(16, h - 64, w - 32, 64));
        native_ui.add(contents, self.footer);
        o.release(self.footer);
        self.palette_rows = palette.Rows.init(&self.ui_scope, v(doc), self, resultCallback);
        self.palette_actions = palette_chrome.Footer.init(&self.ui_scope, v(self.footer), self, backgroundCallback, submitCallback);
        try self.search();
        _ = send(self.native, "makeFirstResponder:", bool, .{self.input});
        ui.native.textField(self.input).selectAll();
    }
    fn paletteContents(self: *Window, surface: Id) Id {
        const b = native_ui.bounds(surface);
        if (o.objc_getClass("NSGlassEffectView") != null) {
            const glass = native_ui.view("NSGlassEffectView", b);
            send(glass, "setStyle:", void, .{@as(isize, 0)}); // Regular glass keeps page details subdued behind the palette.
            send(glass, "setCornerRadius:", void, .{@as(f64, 26)});
            if (self.mode == .private) send(glass, "setTintColor:", void, .{privateColor(0.10)});
            send(glass, "setAutoresizingMask:", void, .{@as(usize, 18)});
            const contents = native_ui.view("BroderView", b);
            send(contents, "setAutoresizingMask:", void, .{@as(usize, 18)});
            send(glass, "setContentView:", void, .{contents});
            native_ui.add(surface, glass);
            o.release(contents);
            o.release(glass);
            return contents;
        }
        // Older systems use a native blur without the opaque backing/tint stack.
        native_ui.background(surface, native_ui.color("clearColor"), 26);
        const material = native_ui.material(surface, b, 6, !self.palette_embedded);
        send(material, "setAutoresizingMask:", void, .{@as(usize, 18)});
        native_ui.border(surface, 0.12);
        send(send(surface, "layer", Id, .{}), "setMasksToBounds:", void, .{true});
        return surface;
    }
    fn styleSurface(self: *Window, surface: Id) void {
        const b = native_ui.bounds(surface);
        const material = native_ui.material(surface, b, 13, true);
        send(material, "setAutoresizingMask:", void, .{@as(usize, 18)});
        native_ui.background(surface, native_ui.alpha(native_ui.color("windowBackgroundColor"), 0.85), 26);
        const appearance = send(surface, "effectiveAppearance", Id, .{});
        const names = send(o.cls("NSArray"), "arrayWithObjects:count:", Id, .{ &[_]Id{ str("NSAppearanceNameDarkAqua"), str("NSAppearanceNameAqua") }, @as(usize, 2) });
        const dark = eqText(send(appearance, "bestMatchFromAppearancesWithNames:", Id, .{names}), "NSAppearanceNameDarkAqua");
        const workspace = send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{});
        const reduced = send(workspace, "accessibilityDisplayShouldReduceTransparency", bool, .{});
        const tint = native_ui.view("BroderView", b);
        native_ui.background(tint, if (self.mode == .private) privateColor(0.18) else if (reduced) native_ui.color("windowBackgroundColor") else if (dark) native_ui.alpha(native_ui.color("blackColor"), 0.50) else native_ui.alpha(native_ui.color("whiteColor"), 0.70), 26);
        send(tint, "setAutoresizingMask:", void, .{@as(usize, 18)});
        native_ui.add(surface, tint);
        o.release(tint);
        native_ui.border(surface, 0.12);
        const layer = send(surface, "layer", Id, .{});
        send(layer, "setMasksToBounds:", void, .{true});
    }
    fn search(self: *Window) !void {
        try self.filterResults();
        self.renderResults();
        (ui.Scroll{ .node = v(self.results_scroll) }).scrollTo(.{});
    }
    fn filterResults(self: *Window) !void {
        for (self.results.items) |r| r.deinit();
        self.results.clearRetainingCapacity();
        self.selection = 0;
        const text = ui.native.textField(self.input).text();
        if (self.palette_embedded) {
            if (self.selected()) |tab| {
                const draft = o.retain(str(text));
                o.release(tab.draft);
                tab.draft = draft;
            }
        }
        const destination = a.interpret(text);
        if (destination) |d| if (d.kind == .navigation or d.force_search) try self.suggestion(d.text, d.url, d.kind == .search);
        const rows = try self.store.search(if (destination) |d| d.text else text);
        defer rows.deinit();
        while (try rows.next()) try self.results.append(alloc, .{ .title = o.retain(str(rows.text(1))), .subtitle = o.retain(str(rows.text(2))), .symbol = o.retain(str(rows.text(3))), .action = o.retain(str(rows.text(4))), .address = if (rows.isNull(5)) null else o.retain(str(rows.text(5))), .tab = if (rows.isNull(6)) null else o.retain(str(rows.text(6))), .window = if (rows.isNull(7)) null else o.retain(str(rows.text(7))) });
        if (destination) |d| if (d.kind == .search and !d.force_search) try self.suggestion(d.text, d.url, true);
    }
    fn suggestion(self: *Window, text: []const u8, url: Id, search_: bool) !void {
        var buf: [8192]u8 = undefined;
        const title = try std.fmt.bufPrint(&buf, "{s}{s}{s}", .{ if (search_) "Search for “" else "Go to ", text, if (search_) "”" else "" });
        try self.results.append(alloc, .{ .title = o.retain(str(title)), .subtitle = o.retain(str(if (search_) "DuckDuckGo" else a.absolute(url))), .symbol = o.retain(str(if (search_) "magnifyingglass" else "arrow.right")), .action = o.retain(str("navigate")), .address = o.retain(str(a.absolute(url))), .tab = null, .window = null });
    }
    fn renderResults(self: *Window) void {
        const rows = if (self.palette_rows) |*rows| rows else return;
        std.debug.assert(self.results.items.len <= palette.capacity);
        var entries: [palette.capacity]palette.Entry = undefined;
        for (self.results.items, 0..) |r, i| {
            entries[i] = .{
                .title = o.text(r.title),
                .subtitle = o.text(r.subtitle),
                .symbol = o.text(r.symbol),
                .section = if (eqText(r.action, "tab")) .tabs else if (eqText(r.action, "navigate")) (if (eqText(r.symbol, "magnifyingglass")) .web else .navigation) else if (r.address == null) .commands else .history,
                .tall = r.address != null or r.tab != null,
            };
        }
        send(self.results_scroll, "tile", void, .{});
        const viewport = native_ui.bounds(send(self.results_scroll, "contentView", Id, .{})).size;
        // Reserve a gutter even while the overlay thumb is hidden or expanded.
        rows.update(entries[0..self.results.items.len], self.selection, @max(0, viewport.width - 18), viewport.height);
        self.updatePaletteActions();
    }
    fn updatePaletteActions(self: *Window) void {
        const actions = if (self.palette_actions) |*controls| controls else return;
        var state = palette_chrome.Footer.State{};
        if (self.selection < self.results.items.len) {
            const result = self.results.items[self.selection];
            state = .{
                .enabled = true,
                .has_address = result.address != null,
                .action = if (eqText(result.action, "tab")) .switch_tab else if (result.address == null) .run_command else if (eqText(result.symbol, "magnifyingglass")) .search_web else .open,
            };
        }
        actions.update(state, native_ui.bounds(self.footer).size.width);
    }
    fn activateResult(self: *Window, modifiers: usize) !void {
        if (self.selection >= self.results.items.len) return;
        const r = self.results.items[self.selection];
        if (eqText(r.action, "tab") and modifiers & command == 0) {
            for (windows.items) |other| if (!other.closed and other.store.db.handle == self.store.db.handle and eq(other.store.window, r.window)) {
                try other.store.select(r.tab);
                if (!self.palette_embedded) self.dismissPalette();
                try other.sync();
                presentWindow(other.native);
                return;
            };
        }
        if (r.address) |address| {
            const url = a.url(o.text(address));
            if (modifiers & command != 0) {
                if (modifiers & option != 0) {
                    _ = try self.childWindow(url, true);
                } else {
                    _ = try self.addLinkTab(try self.store.selected(), url, modifiers & shift != 0);
                }
            } else {
                const id = try self.store.navigate(url);
                for (self.tabs.items) |tab| {
                    if (eq(tab.id, id)) try load(self, tab, url);
                }
            }
            self.dismissPalette();
            try self.sync();
        } else {
            const action = o.retain(r.action);
            defer o.release(action);
            if (!self.palette_embedded) self.dismissPalette();
            inline for (.{ .{ "newTab", Action.new_tab }, .{ "newWindow", Action.new_window }, .{ "newPrivateWindow", Action.new_private_window }, .{ "history", Action.history }, .{ "downloads", Action.downloads }, .{ "settings", Action.settings }, .{ "reload", Action.reload }, .{ "back", Action.back }, .{ "forward", Action.forward }, .{ "reopen", Action.reopen }, .{ "reopenTab", Action.reopen_tab }, .{ "reopenWindow", Action.reopen_window }, .{ "find", Action.find }, .{ "inspector", Action.inspector }, .{ "quit", Action.quit } }) |entry| {
                if (eqText(action, entry[0])) {
                    try perform(self, entry[1]);
                    return;
                }
            }
        }
    }
    fn dismissFind(self: *Window) void {
        if (self.find_panel != null) native_ui.remove(self.find_panel);
        self.find_panel = null;
        self.find_input = null;
        self.find_message = null;
    }
    fn showFind(self: *Window) void {
        if (self.web() == null) return;
        self.dismissPalette();
        if (self.find_panel == null) {
            const panel = native_ui.view("BroderView", o.rect(native_ui.bounds(self.root).size.width - 404, 53, 380, 44));
            native_ui.background(panel, native_ui.color("windowBackgroundColor"), 10);
            native_ui.border(panel, 0.12);
            _ = ui.image(v(panel), .{ .symbol = "magnifyingglass", .frame = o.rect(12, 14, 16, 16) });
            self.find_input = ui.native.id(self.ui_scope.textField(v(panel), .{ .placeholder = "Find on this page", .frame = o.rect(38, 10, 220, 24), .on_change = ui.onChange(ui.TextField, self, textChanged), .on_command = ui.onCommand(self, textCommand), .bordered = false, .draws_background = false }));
            self.find_message = ui.native.id(ui.label(v(panel), .{ .text = "", .frame = o.rect(150, 14, 100, 18), .font_size = 11, .color = .secondary }));
            _ = self.ui_scope.button(v(panel), .{ .title = "↑", .frame = o.rect(264, 10, 24, 24), .on_click = ui.onClick(WindowAction{ .window = self, .action = Action.find_previous }, commandClicked) });
            _ = self.ui_scope.button(v(panel), .{ .title = "↓", .frame = o.rect(292, 10, 24, 24), .on_click = ui.onClick(WindowAction{ .window = self, .action = Action.find_next }, commandClicked) });
            _ = self.ui_scope.button(v(panel), .{ .title = "×", .frame = o.rect(330, 10, 30, 24), .tag = 0, .on_click = ui.onClick(self, dismissFindCallback) });
            native_ui.add(self.root, panel);
            o.release(panel);
            self.find_panel = panel;
        }
        _ = send(self.native, "makeFirstResponder:", bool, .{self.find_input});
    }
    fn find(self: *Window, backwards: bool) void {
        if (self.find_input == null) {
            self.showFind();
            return;
        }
        const query = str(ui.native.textField(self.find_input).text());
        if (o.text(query).len == 0) return;
        if (self.enginePage()) |page_| page_.find(.{ .text = o.text(query), .backwards = backwards, .userdata = self, .done = engineFindDone });
    }
    fn renderNative(self: *Window, kind: model.Kind) !void {
        self.clearDownloadProgress();
        self.native_scroll = null;
        self.settings_controls = null;
        const page = native_ui.view("BroderView", native_ui.bounds(self.content));
        native_ui.background(page, self.contentBackground(), 0);
        native_ui.add(self.content, page);
        o.release(page);
        self.native_page = page;
        const width = @min(960, native_ui.bounds(page).size.width);
        const left = (native_ui.bounds(page).size.width - width) / 2;
        _ = ui.image(v(page), .{ .symbol = kind.symbol(), .frame = o.rect(left + 24, 25, 24, 24) });
        _ = ui.label(v(page), .{ .text = kind.title(), .frame = o.rect(left + 60, 22, width - 84, 32), .font_size = 22, .color = .primary });
        if (kind == .history) {
            self.history_input = ui.native.id(self.ui_scope.textField(v(page), .{ .placeholder = "Search history", .frame = o.rect(left + 16, 74, width - 32, 26), .on_change = ui.onChange(ui.TextField, self, textChanged), .on_command = ui.onCommand(self, textCommand) }));
            const doc = native_ui.view("BroderView", o.rect(0, 0, width, 0));
            self.history_list = doc;
            self.native_scroll = ui.scroll(v(page), v(doc), .{ .frame = o.rect(left, 114, width, @max(80, native_ui.bounds(page).size.height - 162)) });
            o.release(doc);
            try self.renderHistory("");
        } else if (kind == .downloads) {
            const directory = if (self.downloadManager()) |m| o.text(send(m.directory(), "path", Id, .{})) else "~/Downloads";
            _ = ui.label(v(page), .{ .text = directory, .frame = o.rect(left + 24, 74, width - 320, 24), .font_size = 13, .color = .secondary });
            _ = self.ui_scope.button(v(page), .{ .title = "Show Folder", .frame = o.rect(left + width - 280, 70, 110, 28), .tag = 0, .on_click = ui.onClick(self, downloadFolder) });
            _ = self.ui_scope.button(v(page), .{ .title = "Clear Finished", .frame = o.rect(left + width - 154, 70, 130, 28), .tag = 0, .on_click = ui.onClick(self, clearDownloads) });
            const doc = native_ui.view("BroderView", o.rect(0, 0, width, 0));
            self.native_scroll = ui.scroll(v(page), v(doc), .{ .frame = o.rect(left, 112, width, @max(0, native_ui.bounds(page).size.height - 112)) });
            o.release(doc);
            const rows = try self.store.db.query("SELECT id,name,status,destination,error,source,received_bytes,total_bytes,fraction,resume_data FROM downloads ORDER BY started_at DESC", &.{});
            defer rows.deinit();
            var y: f64 = 0;
            while (try rows.next()) {
                const downloading = std.mem.eql(u8, rows.text(2), "downloading");
                const completed = std.mem.eql(u8, rows.text(2), "completed");
                _ = ui.image(v(doc), .{ .symbol = if (completed) "doc" else "arrow.down.doc", .frame = o.rect(24, y + 24, 32, 32) });
                _ = ui.label(v(doc), .{ .text = rows.text(1), .frame = o.rect(72, y + 18, width - 340, 24), .font_size = 14, .color = .primary });
                const status = if (rows.isNull(4)) rows.text(2) else rows.text(4);
                if (downloading) {
                    const progress = ui.progress(v(doc), .{ .frame = o.rect(72, y + 48, width - 300, 12), .indeterminate = rows.integer(7) <= 0, .fraction = rows.real(8) });
                    const label = ui.label(v(doc), .{ .text = o.text(downloadBytes(rows.integer(6), rows.integer(7))), .frame = o.rect(72, y + @as(f64, 60), width - 300, 18), .font_size = 12, .color = .secondary });
                    try self.download_progress.append(alloc, .{ .id = o.retain(str(rows.text(0))), .progress = progress, .label = label });
                } else _ = ui.label(v(doc), .{ .text = if (completed) "Completed" else if (std.mem.eql(u8, status, "cancelled")) "Cancelled" else if (std.mem.eql(u8, status, "interrupted")) "Interrupted" else status, .frame = o.rect(72, y + 44, width - 300, 20), .font_size = 12, .color = .secondary });
                _ = ui.label(v(doc), .{ .text = o.text(send(a.url(rows.text(5)), "host", Id, .{})), .frame = o.rect(72, y + 80, width - 300, 18), .font_size = 12, .color = .secondary });
                if (downloading) {
                    _ = self.ui_scope.button(v(doc), .{ .title = "Cancel", .frame = o.rect(width - 110, y + 36, 86, 28), .tag = 0, .on_click = ui.onClick(self, cancelDownload), .identifier = rows.text(0) });
                } else {
                    if (completed and !rows.isNull(3)) {
                        _ = self.ui_scope.button(v(doc), .{ .title = "Open", .frame = o.rect(width - 260, y + 36, 80, 28), .tag = 0, .on_click = ui.onClick(self, openDownload), .identifier = rows.text(0) });
                        _ = self.ui_scope.button(v(doc), .{ .title = "Show in Finder", .frame = o.rect(width - 176, y + 36, 116, 28), .tag = 0, .on_click = ui.onClick(self, revealDownload), .identifier = rows.text(0) });
                    } else if (!rows.isNull(5) or !rows.isNull(9)) {
                        _ = self.ui_scope.button(v(doc), .{ .title = "Retry", .enabled = browserEngine().capabilities().managed_downloads, .frame = o.rect(width - 150, y + 36, 80, 28), .tag = 0, .on_click = ui.onClick(self, retryDownload), .identifier = rows.text(0) });
                    }
                    _ = self.ui_scope.button(v(doc), .{ .title = "×", .frame = o.rect(width - 52, y + 36, 28, 28), .tag = 0, .on_click = ui.onClick(self, removeDownload), .identifier = rows.text(0) });
                }
                y += 112;
            }
            if (y == 0) {
                _ = ui.image(v(doc), .{ .symbol = "arrow.down.circle", .frame = o.rect(width / 2 - 24, 130, 48, 48) });
                _ = ui.label(v(doc), .{ .text = "No Downloads", .frame = o.rect(width / 2 - 200, 195, 400, 30), .font_size = 22, .color = .primary, .alignment = .center });
                _ = ui.label(v(doc), .{ .text = if (!browserEngine().capabilities().managed_downloads) "Downloads are not integrated with this engine." else if (self.mode == .private) "Files remain on disk after private browsing ends." else "Files you download will appear here.", .frame = o.rect(width / 2 - 220, 235, 440, 24), .font_size = 13, .color = .secondary, .alignment = .center });
                y = 330;
            }
            native_ui.frame(doc, o.rect(0, 0, width, y));
        } else if (kind == .settings) try self.renderSettings(page, left, width);
    }
    fn clearDownloadProgress(self: *Window) void {
        for (self.download_progress.items) |row| o.release(row.id);
        self.download_progress.clearRetainingCapacity();
    }
    fn updateDownloadProgress(self: *Window) !void {
        const rows = try self.store.db.query("SELECT id,received_bytes,total_bytes,fraction FROM downloads WHERE status='downloading'", &.{});
        defer rows.deinit();
        while (try rows.next()) for (self.download_progress.items) |row| {
            if (!eqText(row.id, rows.text(0))) continue;
            send(ui.native.id(row.progress), "setIndeterminate:", void, .{rows.integer(2) <= 0});
            row.progress.setFraction(rows.real(3));
            row.label.setText(o.text(downloadBytes(rows.integer(1), rows.integer(2))));
        };
    }
    fn renderHistory(self: *Window, query: []const u8) !void {
        native_ui.clear(self.history_list);
        const width = native_ui.bounds(self.history_list).size.width;
        const rows = try model.history(self.store.db, query, 100, 0);
        defer rows.deinit();
        var y: f64 = 0;
        while (try rows.next()) {
            const b = ui.native.id(self.ui_scope.button(v(self.history_list), .{ .title = "", .frame = o.rect(0, y, width, 80), .tag = @as(isize, @intCast(rows.integer(0))), .on_click = ui.onClick(self, historyEntry) }));
            _ = ui.label(v(b), .{ .text = rows.text(2), .frame = o.rect(16, 12, width - 32, 20), .font_size = 14, .color = .primary });
            _ = ui.label(v(b), .{ .text = rows.text(1), .frame = o.rect(16, 37, width - 32, 18), .font_size = 12, .color = .secondary });
            const date = send(o.cls("NSDate"), "dateWithTimeIntervalSince1970:", Id, .{rows.real(3)});
            const formatted = send(o.cls("NSDateFormatter"), "localizedStringFromDate:dateStyle:timeStyle:", Id, .{ date, @as(usize, 2), @as(usize, 1) });
            _ = ui.label(v(b), .{ .text = o.text(formatted), .frame = o.rect(16, 57, width - 32, 16), .font_size = 10, .color = .secondary });
            y += 81;
        }
        if (y == 0) {
            _ = ui.image(v(self.history_list), .{ .symbol = "clock", .frame = o.rect(width / 2 - 24, 120, 48, 48) });
            _ = ui.label(v(self.history_list), .{ .text = if (query.len == 0) "No History Yet" else "No Results", .frame = o.rect(width / 2 - 200, 190, 400, 32), .font_size = 22, .color = .primary, .alignment = .center });
            _ = ui.label(v(self.history_list), .{ .text = if (query.len == 0) "Pages you visit will appear here." else "Try a different title or address.", .frame = o.rect(width / 2 - 220, 230, 440, 24), .font_size = 13, .color = .secondary, .alignment = .center });
            y = 350;
        }
        native_ui.frame(self.history_list, o.rect(0, 0, width, y));
    }
    fn renderSettings(self: *Window, page: Id, left: f64, width: f64) !void {
        const doc = native_ui.view("BroderView", o.rect(0, 0, width, 1200));
        self.native_scroll = ui.scroll(v(page), v(doc), .{ .frame = o.rect(left, 74, width, @max(0, native_ui.bounds(page).size.height - 74)) });
        o.release(doc);
        var y: f64 = 12;
        const browser = settingsGroup(doc, "Default Browser", width, y, 102);
        y += 126;
        const is_default = broder_is_default_browser();
        const pending = broder_default_browser_pending();
        _ = ui.label(v(browser), .{ .text = if (default_browser_error != null) o.text(default_browser_error) else if (pending) "Waiting for macOS to confirm…" else if (is_default) "Broder opens web links by default." else "Make Broder the app that opens web links.", .frame = o.rect(12, 38, width - 280, 44), .font_size = 13, .color = if (default_browser_error != null) @as(ui.TextColor, .error_text) else .secondary });
        const browser_button = self.ui_scope.button(v(browser), .{ .title = if (is_default) "Default Browser" else "Set as Default Browser", .frame = o.rect(width - 260, 42, 184, 28), .on_click = ui.onClick(self, setDefaultBrowser) });
        browser_button.setEnabled(!is_default and !pending);
        const passkey_group = settingsGroup(doc, "Passkeys", width, y, 130);
        y += 154;
        _ = ui.label(v(passkey_group), .{ .text = if (!browserEngine().capabilities().phone_passkeys) "Phone passkeys are unavailable with this engine." else if (passkeys.available()) "Use phone passkeys by scanning a QR code when a website asks you to sign in." else "Phone passkeys are unavailable on this macOS version.", .frame = o.rect(12, 36, width - 96, 32), .font_size = 13, .color = .primary });
        _ = ui.label(v(passkey_group), .{ .text = "Keep Bluetooth on and your phone nearby. Your phone stores the passkeys; Broder does not save them or pair with your phone.", .frame = o.rect(12, @as(f64, 70), width - 96, 44), .font_size = 13, .color = .secondary });
        const count = try self.store.db.scalar("SELECT count(*) FROM site_zoom", &.{});
        const zoom_box = settingsGroup(doc, "Zoom", width, y, 112 + @as(f64, @floatFromInt(count)) * 38);
        y += 136 + @as(f64, @floatFromInt(count)) * 38;
        _ = ui.label(v(zoom_box), .{ .text = "Default zoom", .frame = o.rect(12, 38, 200, 24), .font_size = 13, .color = .primary });
        self.zoomPicker(zoom_box, "", o.rect(width - 180, 34, 100, 28), try model.zoom(self.store.db, null));
        _ = ui.label(v(zoom_box), .{ .text = "Pinch or ⌘ + scroll to magnify. ⌘+/⌘− sets the saved website zoom; ⌘0 resets both.", .frame = o.rect(12, 76, width - 96, 24), .font_size = 13, .color = .secondary });
        const zoom_rows = try self.store.db.query("SELECT origin,level FROM site_zoom ORDER BY origin", &.{});
        defer zoom_rows.deinit();
        var row_y: f64 = 112;
        while (try zoom_rows.next()) {
            _ = ui.label(v(zoom_box), .{ .text = zoom_rows.text(0), .frame = o.rect(12, row_y + 4, width - 330, 24), .font_size = 13, .color = .primary });
            self.zoomPicker(zoom_box, zoom_rows.text(0), o.rect(width - 250, row_y, 100, 28), zoom_rows.real(1));
            _ = self.ui_scope.button(v(zoom_box), .{ .title = "Reset", .frame = o.rect(width - 140, row_y, 64, 28), .tag = 0, .on_click = ui.onClick(self, resetZoom), .identifier = zoom_rows.text(0) });
            row_y += 38;
        }
        const links = settingsGroup(doc, "Links to Apps", width, y, 102);
        y += 126;
        _ = ui.label(v(links), .{ .text = "Ask before opening links in registered apps. Links opened in a new tab stay in Broder.", .frame = o.rect(12, 40, width - 96, 44), .font_size = 13, .color = .secondary });
        const filter = settingsGroup(doc, "Ad Blocking", width, y, 134);
        self.settings_controls = .{
            .group = v(filter),
            .checkbox = self.ui_scope.checkbox(v(filter), .{ .title = "Enable EasyList", .frame = o.rect(12, 36, 190, 28), .on_change = ui.onChange(ui.Checkbox, self, toggleFilters) }),
            .update = self.ui_scope.button(v(filter), .{ .frame = o.rect(width - 236, 36, 160, 28), .on_click = ui.onClick(self, installFilters) }),
            .status = ui.label(v(filter), .{ .frame = o.rect(12, 74, width - 96, 22), .font_size = 12, .color = .secondary }),
            .summary = ui.label(v(filter), .{ .frame = o.rect(12, 74, width - 96, 22), .font_size = 12, .color = .secondary }),
            .hint = ui.label(v(filter), .{ .text = "Install and update manually here. Changes apply when pages are reloaded.", .frame = o.rect(12, 78, width - 96, 24), .font_size = 13, .color = .secondary }),
        };
        try self.updateBlockerControls();
        y += v(filter).frame().size.height + 24;
        const sites = try self.store.db.scalar("SELECT count(*) FROM permission_sites", &.{});
        const permission_height = 244 + @as(f64, @floatFromInt(sites)) * 150;
        const permissions = settingsGroup(doc, "Website Permissions", width, y, permission_height);
        y += permission_height + 24;
        _ = ui.label(v(permissions), .{ .text = if (browserEngine().capabilities().site_permissions) "Default permissions for websites" else "Website permissions are unavailable with this engine.", .frame = o.rect(12, 36, width - 96, 24), .font_size = 13, .color = .primary });
        inline for (.{ policies.Kind.location, policies.Kind.microphone, policies.Kind.camera }, 0..) |kind, i| {
            self.permissionPicker(permissions, kind, null, width, 68 + @as(f64, @floatFromInt(i)) * 36);
        }
        _ = ui.label(v(permissions), .{ .text = "macOS may also ask for access. Manage system permissions in Privacy & Security.", .frame = o.rect(12, 178, width - 96, 24), .font_size = 13, .color = .secondary });
        _ = self.ui_scope.button(v(permissions), .{ .title = "Open Privacy & Security", .frame = o.rect(12, 210, 210, 28), .tag = 0, .on_click = ui.onClick(self, privacySettings) });
        const origins = try self.store.db.query("SELECT origin FROM permission_sites ORDER BY origin", &.{});
        defer origins.deinit();
        row_y = 254;
        while (try origins.next()) {
            _ = ui.label(v(permissions), .{ .text = origins.text(0), .frame = o.rect(12, row_y, width - 180, 24), .font_size = 13, .color = .primary });
            _ = self.ui_scope.button(v(permissions), .{ .title = "Reset", .frame = o.rect(width - 140, row_y, 64, 28), .tag = 0, .on_click = ui.onClick(self, resetPermission), .identifier = origins.text(0) });
            inline for (.{ policies.Kind.location, policies.Kind.microphone, policies.Kind.camera }, 0..) |kind, i| {
                self.permissionPicker(permissions, kind, origins.text(0), width, row_y + 30 + @as(f64, @floatFromInt(i)) * 36);
            }
            row_y += 150;
        }
        const download_box = settingsGroup(doc, "Downloads", width, y, 106);
        y += 130;
        _ = ui.label(v(download_box), .{ .text = "Save files to", .frame = o.rect(12, 38, 200, 24), .font_size = 13, .color = .primary });
        const directory = if (self.downloadManager()) |m| o.text(send(m.directory(), "path", Id, .{})) else "~/Downloads";
        _ = ui.label(v(download_box), .{ .text = directory, .frame = o.rect(12, @as(f64, 70), width - 250, 24), .font_size = 13, .color = .secondary });
        _ = self.ui_scope.button(v(download_box), .{ .title = "Choose Folder…", .enabled = browserEngine().capabilities().managed_downloads, .frame = o.rect(width - 220, 42, 144, 28), .tag = 0, .on_click = ui.onClick(self, chooseDownloadFolder) });
        const data = settingsGroup(doc, "Browser Data", width, y, 88);
        y += 112;
        _ = ui.label(v(data), .{ .text = if (self.mode == .private) "Private permissions and download records are temporary." else "History, permissions, and download records are saved on this Mac.", .frame = o.rect(12, 40, width - 300, 34), .font_size = 13, .color = .secondary });
        _ = self.ui_scope.button(v(data), .{ .title = "Show Profile Folder", .frame = o.rect(width - 240, 40, 164, 28), .tag = 0, .on_click = ui.onClick(self, showProfile) });
        native_ui.frame(doc, o.rect(0, 0, width, y));
    }
    fn updateBlockerControls(self: *Window) !void {
        const controls = self.settings_controls orelse return;
        const installed = try self.store.db.setting("adblock.identifier") != null;
        controls.checkbox.setEnabled(installed and browserEngine().capabilities().content_blocking);
        controls.checkbox.setChecked(if (blocker) |*b| b.enabled() else false);
        controls.update.setTitle(if (installed) "Update EasyList" else "Install EasyList");
        controls.update.setEnabled(browserEngine().capabilities().content_blocking and if (blocker) |b| !b.updating else false);
        const status = if (!browserEngine().capabilities().content_blocking) "Broder’s ad blocking is unavailable with this engine." else if (blocker) |b| if (b.updating) b.status() else o.text(b.failure) else "";
        const summary = if (blocker) |b| o.text(try b.summary()) else "";
        controls.status.setText(status);
        controls.status.setColor(if (blocker != null and !blocker.?.updating and status.len > 0) .error_text else .secondary);
        controls.status.view().setHidden(status.len == 0);
        controls.summary.setText(summary);
        controls.summary.view().setHidden(summary.len == 0);
        var y: f64 = 74;
        if (status.len > 0) y += 26;
        var summary_frame = controls.summary.view().frame();
        summary_frame.origin.y = y;
        controls.summary.view().setFrame(summary_frame);
        if (summary.len > 0) y += 26;
        var hint = controls.hint.view().frame();
        hint.origin.y = y + 4;
        controls.hint.view().setFrame(hint);
        var group = controls.group.frame();
        const height = y + 60;
        const delta = height - group.size.height;
        if (delta == 0) return;
        const document = send(ui.native.id(controls.group), "superview", Id, .{});
        const children = send(document, "subviews", Id, .{});
        for (0..send(children, "count", usize, .{})) |i| {
            const child = v(send(children, "objectAtIndex:", Id, .{i}));
            var frame = child.frame();
            if (frame.origin.y > group.origin.y) {
                frame.origin.y += delta;
                child.setFrame(frame);
            }
        }
        group.size.height = height;
        controls.group.setFrame(group);
        var frame = v(document).frame();
        frame.size.height += delta;
        v(document).setFrame(frame);
    }
    fn permissionPicker(self: *Window, parent: Id, kind: policies.Kind, origin: ?[]const u8, width: f64, y: f64) void {
        const title = switch (kind) {
            .location => "Location",
            .microphone => "Microphone",
            .camera => "Camera",
        };
        _ = ui.label(v(parent), .{ .text = title, .frame = o.rect(12, y + 4, width - 280, 24), .font_size = 13, .color = .primary });
        const popup = self.ui_scope.picker(v(parent), .{
            .frame = o.rect(width - 220, y, 144, 28),
            .tag = @as(isize, @intCast(@backingInt(kind))),
            .identifier = origin orelse "",
            .accessibility_label = title,
            .on_change = ui.onChange(ui.Picker, self, permissionSetting),
        });
        send(ui.native.id(popup), "setEnabled:", void, .{browserEngine().capabilities().site_permissions});
        inline for (.{ "Ask", "Allow", "Block" }, 0..) |name, i| popup.add(name, @intCast(i));
        _ = popup.select(@intCast(@backingInt(policies.get(self.store.db, kind, origin) catch .ask)));
    }
    fn zoomPicker(self: *Window, parent: Id, origin: []const u8, rect: o.Rect, level: f64) void {
        const popup = self.ui_scope.picker(v(parent), .{
            .frame = rect,
            .identifier = origin,
            .on_change = ui.onChange(ui.Picker, self, zoomSetting),
        });
        const current: usize = @intFromFloat(@round(level * 100));
        var included = false;
        for ([_]usize{ 50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300 }) |percent| {
            var buf: [16]u8 = undefined;
            popup.add(std.fmt.bufPrint(&buf, "{d}%", .{percent}) catch unreachable, @intCast(percent));
            if (percent == current) included = true;
        }
        if (!included) {
            var buf: [16]u8 = undefined;
            popup.add(std.fmt.bufPrint(&buf, "{d}%", .{current}) catch unreachable, @intCast(current));
        }
        _ = popup.select(@intCast(current));
    }

    fn showDialog(self: *Window, tab: *Tab, message: Id, default_text: Id, block: Id, origin: Id, kind: @FieldType(Dialog, "kind")) void {
        self.cancelFilePanel();
        if (self.dialog != null) self.finishDialog(false);
        self.dismissPalette();
        self.dialog = .{ .tab = tab, .block = broder_block_copy(block), .kind = kind, .origin = o.retain(origin) };
        const size = native_ui.bounds(self.root).size;
        const overlay = native_ui.view("BroderOverlay", native_ui.bounds(self.root));
        native_ui.background(overlay, native_ui.alpha(native_ui.color("blackColor"), 0.2), 0);
        native_ui.add(self.root, overlay);
        o.release(overlay);
        self.overlay = overlay;
        const w = @min(520, size.width - 48);
        const h: @TypeOf(w) = if (kind == .prompt) 300 else 250;
        const panel = native_ui.view("BroderView", o.rect((size.width - w) / 2, @min(84, size.height * 0.1), w, h));
        self.styleSurface(panel);
        native_ui.add(overlay, panel);
        o.release(panel);
        self.surface = panel;
        _ = ui.label(v(panel), .{ .text = if (kind == .permission) "Website Permission" else "Website Message", .frame = o.rect(24, 24, w - 48, 26), .font_size = 20, .color = .primary });
        _ = ui.label(v(panel), .{ .text = o.text(message), .frame = o.rect(24, 66, w - 48, 100), .font_size = 14, .color = .primary });
        _ = ui.label(v(panel), .{ .text = o.text(if (kind == .permission) origin else tab.url), .frame = o.rect(24, h - 84, w - 48, 18), .font_size = 11, .color = .secondary });
        if (kind == .prompt) {
            self.dialog_input = ui.native.id(self.ui_scope.textField(v(panel), .{ .placeholder = "Response", .frame = o.rect(24, 160, w - 48, 28), .on_change = ui.onChange(ui.TextField, self, textChanged), .on_command = ui.onCommand(self, textCommand) }));
            ui.native.textField(self.dialog_input).setText(o.text(default_text));
        }
        if (kind == .permission) _ = self.ui_scope.button(v(panel), .{ .title = "Block", .frame = o.rect(24, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, permissionBlock) });
        if (kind != .alert) _ = self.ui_scope.button(v(panel), .{ .title = if (kind == .permission) "Not Now" else "Cancel", .frame = o.rect(w - 210, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, dialogCancel) });
        const accept = ui.native.id(self.ui_scope.button(v(panel), .{ .title = if (kind == .permission) "Allow" else "OK", .frame = o.rect(w - 112, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, dialogAccept), .key = "\r" }));
        _ = send(self.native, "makeFirstResponder:", bool, .{if (kind == .prompt) self.dialog_input else accept});
    }
    fn finishDialog(self: *Window, accepted: bool) void {
        const d = self.dialog orelse return;
        const text = if (accepted and self.dialog_input != null) str(ui.native.textField(self.dialog_input).text()) else null;
        if (d.kind == .permission and accepted) savePermission(self, d, .allow);
        // Release the old UI before completing WebKit's block, which may
        // immediately ask for another permission or navigate this tab.
        self.dialog = null;
        self.dialog_input = null;
        self.dismissPalette();
        switch (d.kind) {
            .alert => broder_alert_done(d.block),
            .confirm => broder_confirm_done(d.block, accepted),
            .prompt => broder_prompt_done(d.block, text),
            .permission => {
                broder_permission(d.block, if (accepted) 1 else 2);
            },
        }
        o.release(d.origin);
        broder_block_release(d.block);
    }
    fn cancelFilePanel(self: *Window) void {
        if (self.file_panel) |panel| broder_open_panel_cancel(panel.session);
    }
};
fn settingsGroup(parent: Id, title: []const u8, width: f64, y: f64, height: f64) Id {
    const box = native_ui.view("BroderView", o.rect(24, y, width - 48, height));
    native_ui.background(box, native_ui.alpha(native_ui.color("labelColor"), 0.025), 8);
    native_ui.border(box, 0.12);
    _ = ui.label(v(box), .{ .text = title, .frame = o.rect(12, 10, width - 72, 20), .font_size = 13, .color = .primary });
    native_ui.add(parent, box);
    o.release(box);
    return box;
}
fn eq(x: Id, y: Id) bool {
    return x == y or (x != null and y != null and send(x, "isEqual:", bool, .{y}));
}
fn eqText(x: Id, y: []const u8) bool {
    return std.mem.eql(u8, o.text(x), y);
}
fn value(x: Id) sql.Value {
    return if (x == null) .null else .{ .text = o.text(x) };
}
fn report(err: anyerror) void {
    std.debug.print("Broder: {s}\n", .{@errorName(err)});
    if (database) |db| std.debug.print("SQLite: {s}\n", .{db.message()});
}
fn active() ?*Window {
    const key = send(application, "keyWindow", Id, .{});
    for (windows.items) |w| if (!w.closed and w.native == key) {
        return w;
    };
    for (windows.items) |w| if (!w.closed) {
        for (w.tabs.items) |tab| if (webFullscreen(tab.web) and send(tab.web, "window", Id, .{}) == key) return w;
    };
    for (windows.items) |w| if (!w.closed) {
        return w;
    };
    return null;
}
fn webFullscreen(web: Id) bool {
    const found = forWeb(web) orelse return false;
    return if (found.tab.page) |page_| page_.state().fullscreen else false;
}
fn forWeb(web: Id) ?struct { window: *Window, tab: *Tab } {
    if (web == null) return null;
    for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| if (tab.web == web) {
            return .{ .window = w, .tab = tab };
        };
    }
    return null;
}
fn forNative(native: Id) ?*Window {
    for (windows.items) |w| if (!w.closed and w.native == native) {
        return w;
    };
    return null;
}
fn userAgent() Id {
    const bundle = send(o.cls("NSBundle"), "bundleWithPath:", Id, .{str("/Applications/Safari.app")});
    const version = send(bundle, "objectForInfoDictionaryKey:", Id, .{str("CFBundleShortVersionString")});
    var buf: [512]u8 = undefined;
    return str(std.fmt.bufPrint(&buf, "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/{s} Safari/605.1.15", .{if (version == null) "26.0" else o.text(version)}) catch unreachable);
}
fn load(w: *Window, tab: *Tab, url: Id) !void {
    try w.ensureWebView(tab);
    if (w.file_panel) |panel| if (panel.tab == tab) w.cancelFilePanel();
    if (w.dialog) |d| if (d.tab == tab) {
        w.finishDialog(false);
    };
    w.navigationIcon(tab, url);
    o.release(tab.url);
    tab.url = o.retain(str(a.absolute(url)));
    w.updateTabMetadata(tab);
    try w.store.db.execute("UPDATE tabs SET url=? WHERE id=?", &.{ value(tab.url), value(tab.id) });
    tab.page.?.setZoom(try model.zoom(w.store.db, url));
    try tab.page.?.load(a.absolute(url));
    if (w.native_page != null and tab == w.selected()) {
        if (w.palette_embedded) w.dismissPalette();
        native_ui.remove(w.native_page);
        w.native_page = null;
        w.native_scroll = null;
        w.settings_controls = null;
        w.clearDownloadProgress();
    }
    if (tab == w.selected()) {
        try w.attach();
        w.layout();
    }
}
fn makeWindow(existing: Id, url: Id) !*Window {
    return makeWindowWithInitial(existing, url, true);
}
fn hiddenTests() bool {
    return builtin.is_test and getenv("BRODER_VISIBLE_TESTS") == null;
}
fn presentWindow(native: Id) void {
    const runloop = send(o.cls("NSRunLoop"), "currentRunLoop", Id, .{});
    if (eq(send(runloop, "currentMode", Id, .{}), NSEventTrackingRunLoopMode)) {
        // NSMenu can reactivate its source while finishing a mouse selection.
        // Present after tracking ends, in the default mode, so that restoration
        // cannot put the requested window behind its source.
        send(delegate, "performSelector:withObject:afterDelay:", void, .{ o.sel("presentWindowAfterTracking:"), native, @as(f64, 0) });
        return;
    }
    // Hidden tests intercept the native presentation boundary.
    send(native, "makeKeyAndOrderFront:", void, .{@as(Id, null)});
}
fn presentWindowAfterTracking(_: Id, _: o.Sel, native: Id) callconv(.c) void {
    // The queued request retains the native window, which may since have closed.
    if (forNative(native) != null) presentWindow(native);
}
fn makeWindowWithInitial(existing: Id, url: Id, create_initial: bool) !*Window {
    return makeWindowMode(existing, url, create_initial, .regular, null);
}
fn makeWindowMode(existing: Id, url: Id, create_initial: bool, mode: Window.Mode, parent: ?*Window) !*Window {
    return makeWindowModeAt(existing, url, create_initial, mode, parent, null);
}
fn makeWindowModeAt(existing: Id, url: Id, create_initial: bool, mode: Window.Mode, parent: ?*Window, initial_frame: ?o.Rect) !*Window {
    if (parent) |p| if (p.closed or p.mode != mode) return error.InvalidParentWindow;
    var registered = false;
    const is_private = mode == .private;
    if (is_private and !browserEngine().capabilities().private_browsing) return error.Unsupported;
    const owner = if (is_private) (if (parent) |p| p.storage_owner else null) else null;
    const db = if (owner) |p| p.store.db else if (is_private) try sql.Database.openEphemeral() else database orelse return error.NoDatabase;
    errdefer if (!registered and is_private and owner == null) db.deinit();
    const w = try alloc.create(Window);
    errdefer if (!registered) alloc.destroy(w);
    const native = send(send(o.cls("BroderWindow"), "alloc", Id, .{}), "initWithContentRect:styleMask:backing:defer:", Id, .{ o.rect(0, 0, 1180, 800), @as(usize, 1 | 2 | 4 | 8 | 32768), @as(usize, 2), false });
    errdefer if (!registered) {
        send(native, "setDelegate:", void, .{@as(Id, null)});
        send(native, "close", void, .{});
        o.release(native);
    };
    send(native, "setReleasedWhenClosed:", void, .{false});
    send(native, "setTitle:", void, .{str(if (is_private) "Broder — Private Browsing" else "Broder")});
    if (is_private) {
        send(native, "setAppearance:", void, .{send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str("NSAppearanceNameDarkAqua")})});
        send(native, "setRestorable:", void, .{false});
        send(native, "setExcludedFromWindowsMenu:", void, .{true});
    }
    send(native, "setTitleVisibility:", void, .{@as(usize, 1)});
    send(native, "setTitlebarAppearsTransparent:", void, .{true});
    send(native, "setTitlebarSeparatorStyle:", void, .{@as(isize, 1)}); // None: tabs float on the window material.
    send(native, "setOpaque:", void, .{false});
    send(native, "setBackgroundColor:", void, .{native_ui.color("clearColor")});
    send(native, "setMinSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    send(native, "setDelegate:", void, .{delegate});
    const root = native_ui.view("BroderRoot", o.rect(0, 0, 1180, 800));
    send(native, "setContentView:", void, .{root});
    o.release(root);
    // One behind-window material surrounds both the floating tabs and the page.
    // AppKit handles active/inactive appearance and Reduce Transparency.
    const backdrop = native_ui.material(root, native_ui.bounds(root), 3, false);
    if (is_private) native_ui.background(backdrop, native_ui.alpha(privateColor(0.20), 0.72), 0);
    // Keep desktop blur beneath the glass so the full window remains frosted.
    const window_glass = native_ui.glassBackdrop(root, native_ui.bounds(root), 16);
    if (is_private) send(window_glass, "setTintColor:", void, .{privateColor(0.08)});
    const strip = native_ui.view("BroderView", o.rect(82, 0, 1086, 40));
    native_ui.add(root, strip);
    o.release(strip);
    const doc = native_ui.view("BroderTabStrip", native_ui.bounds(strip));
    native_ui.add(strip, doc);
    o.release(doc);
    send(send(doc, "layer", Id, .{}), "setMasksToBounds:", void, .{true});
    const tabs = native_ui.view("BroderView", native_ui.bounds(doc));
    native_ui.add(doc, tabs);
    o.release(tabs);
    const content = native_ui.view("BroderView", contentFrame(native_ui.bounds(root).size));
    send(content, "setWantsLayer:", void, .{true});
    const content_layer = send(content, "layer", Id, .{});
    send(content_layer, "setCornerRadius:", void, .{content_radius});
    send(content_layer, "setCornerCurve:", void, .{str("continuous")});
    // Clip live WebKit and built-in pages to the same inset surface.
    send(content_layer, "setMasksToBounds:", void, .{true});
    native_ui.add(root, content);
    o.release(content);
    w.* = .{ .mode = mode, .ui_scope = ui.Scope.init(), .native = native, .root = root, .backdrop = backdrop, .window_glass = window_glass, .strip = strip, .strip_doc = doc, .strip_tabs = tabs, .content = content, .store = try model.Store.init(db, existing) };
    errdefer if (!registered) {
        w.ui_scope.deinit();
        if (w.engine_storage) |storage| storage.deinit();
        if (w.owned_downloads) |*manager| manager.deinit();
        if (existing == null) db.execute("DELETE FROM windows WHERE id=?", &.{value(w.store.window)}) catch {};
        w.store.deinit();
    };
    if (is_private) {
        w.storage_owner = owner orelse w;
        if (owner == null) {
            w.engine_storage = try browserEngine().createPrivateStorage();
            w.owned_downloads = .{ .db = db, .delegate = delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
        }
    }
    if (is_private) {
        w.private_badge = ui.native.id(ui.label(v(root), .{ .text = "Private", .font_size = 12, .alignment = .center }));
    }
    try windows.ensureUnusedCapacity(alloc, 1);
    if (try w.store.count() == 0 and create_initial) {
        _ = try w.store.add(.web, url, true);
    } else if (url != null) {
        _ = try w.store.add(.web, url, true);
    }
    if (initial_frame) |frame| {
        send(native, "setFrame:display:", void, .{ frame, true });
    } else if (try db.string("SELECT frame FROM windows WHERE id=?", &.{value(w.store.window)})) |saved| {
        send(native, "setFrame:display:", void, .{ NSRectFromString(saved), true });
    } else send(native, "center", void, .{});
    if (w.storage_owner) |storage| storage.storage_users += 1;
    windows.appendAssumeCapacity(w);
    registered = true;
    // Registered windows retain stable identity until application shutdown.
    errdefer closeWindow(w);
    try w.sync();
    presentWindow(native);
    return w;
}
fn perform(w: *Window, action: Action) !void {
    switch (action) {
        .new_tab => {
            _ = try w.store.add(.web, null, true);
            try w.sync();
        },
        .new_window => {
            _ = try w.childWindow(null, true);
        },
        .new_private_window => {
            _ = try makeWindowMode(null, null, true, .private, null);
        },
        .address => try w.presentPalette(true),
        .palette => try w.presentPalette(false),
        .close_tab => {
            if (w.tabs.items.len == 1) send(w.native, "performClose:", void, .{@as(Id, null)}) else if (w.selected()) |tab| {
                try w.store.close(tab.id);
                try w.sync();
            }
        },
        .close_window => send(w.native, "performClose:", void, .{@as(Id, null)}),
        .close_others => {
            const keep = o.retain(try w.store.selected());
            defer o.release(keep);
            for (w.tabs.items) |tab| if (!eq(tab.id, keep)) {
                try w.store.close(tab.id);
            };
            try w.sync();
        },
        .reopen => {
            switch ((try model.Store.latestClosed(w.store.db)) orelse return) {
                .tab => {
                    _ = try w.store.reopen();
                    try w.sync();
                },
                .window => try restoreClosedWindow(w),
            }
        },
        .reopen_tab => {
            _ = try w.store.reopen();
            try w.sync();
        },
        .reopen_window => try restoreClosedWindow(w),
        .back => {
            if (w.enginePage()) |page_| page_.go(.back);
        },
        .forward => {
            if (w.enginePage()) |page_| page_.go(.forward);
        },
        .reload => {
            if (w.enginePage()) |page_| try page_.reload(.normal);
        },
        .reload_origin => {
            if (w.enginePage()) |page_| try page_.reload(.bypass_cache);
        },
        .stop => if (w.enginePage()) |page_| page_.stop(),
        .history, .downloads, .settings => {
            _ = try w.store.native(switch (action) {
                .history => .history,
                .downloads => .downloads,
                else => .settings,
            });
            w.dismissPalette();
            try w.sync();
        },
        .find => w.showFind(),
        .find_next => w.find(false),
        .find_previous => w.find(true),
        .zoom_in, .zoom_out, .zoom_reset => {
            if (w.selected()) |tab| {
                if (action == .zoom_reset) {
                    if (tab.page) |page_| page_.resetMagnification();
                }
                const level = if (tab.page) |page_| page_.state().zoom else 1;
                try model.setZoom(w.store.db, a.url(o.text(tab.url)), if (action == .zoom_reset) 1 else level + @as(f64, if (action == .zoom_in) 0.1 else -0.1));
                for (windows.items) |other| {
                    if (other.closed or other.store.db.handle != w.store.db.handle) continue;
                    for (other.tabs.items) |t| if (t.web != null) {
                        t.page.?.setZoom(try model.zoom(w.store.db, a.url(o.text(t.url))));
                    };
                }
            }
        },
        .next_tab, .previous_tab => {
            const tab = w.selected();
            for (w.tabs.items, 0..) |t, i| if (t == tab) {
                const next = if (action == .next_tab) (i + 1) % w.tabs.items.len else (i + w.tabs.items.len - 1) % w.tabs.items.len;
                w.dismissPalette();
                try w.store.select(w.tabs.items[next].id);
                try w.sync();
                break;
            };
        },
        .inspector => {
            if (w.enginePage()) |page_| try page_.inspect();
        },
        .profile => openProfile(),
        .quit => send(application, "terminate:", void, .{@as(Id, null)}),
    }
}
fn restoreClosedWindow(context: ?*Window) !void {
    const db = if (context) |w| w.store.db else database orelse return error.NoDatabase;
    const id = (try model.Store.restoreWindow(db)) orelse return;
    defer o.release(id);
    const mode: Window.Mode = if (context) |w| w.mode else .regular;
    _ = try makeWindowMode(id, null, false, mode, if (mode == .private) context else null);
}
fn menuItem(menu: Id, title: []const u8, action: [*:0]const u8, key: []const u8, modifiers: usize, tag: isize) Id {
    const item = send(send(o.cls("NSMenuItem"), "alloc", Id, .{}), "initWithTitle:action:keyEquivalent:", Id, .{ str(title), o.sel(action), str(key) });
    send(item, "setTarget:", void, .{delegate});
    send(item, "setTag:", void, .{tag});
    send(item, "setKeyEquivalentModifierMask:", void, .{modifiers});
    send(menu, "addItem:", void, .{item});
    o.release(item);
    return item;
}

fn contextHit(element: Id) Id {
    if (!send(element, "respondsToSelector:", bool, .{o.sel("hitTestResult")})) return null;
    return send(element, "hitTestResult", Id, .{});
}

fn contextLink(hit: Id) Id {
    if (send(hit, "respondsToSelector:", bool, .{o.sel("isContentEditable")}) and send(hit, "isContentEditable", bool, .{})) return null;
    if (!send(hit, "respondsToSelector:", bool, .{o.sel("absoluteLinkURL")})) return null;
    return send(hit, "absoluteLinkURL", Id, .{});
}

fn addMediaURLItem(menu: Id, hit: Id) void {
    var url: Id = null;
    var title: []const u8 = "";
    if (send(hit, "respondsToSelector:", bool, .{o.sel("absoluteMediaURL")})) {
        url = send(hit, "absoluteMediaURL", Id, .{});
        if (url != null and send(hit, "respondsToSelector:", bool, .{o.sel("elementType")})) {
            title = switch (send(hit, "elementType", isize, .{})) {
                1 => "Copy Audio URL",
                2 => "Copy Video URL",
                else => "",
            };
        }
    }
    if (title.len == 0 and send(hit, "respondsToSelector:", bool, .{o.sel("absoluteImageURL")})) {
        url = send(hit, "absoluteImageURL", Id, .{});
        if (url != null) title = "Copy Image URL";
    }
    if (url == null or title.len == 0) return;
    const item = menuItem(menu, title, "copyMediaURL:", "", 0, 0);
    // Retain this hit's URL; later menus and tab changes cannot retarget Copy.
    send(item, "setRepresentedObject:", void, .{url});
    send(item, "setEnabled:", void, .{true});
}

fn isNavigationItem(item: Id) bool {
    const tag = send(item, "tag", isize, .{});
    const identifier = send(item, "identifier", Id, .{});
    const action = send(item, "action", ?o.Sel, .{});
    return tag == 9 or tag == 10 or eqText(identifier, "WKMenuItemIdentifierGoBack") or eqText(identifier, "WKMenuItemIdentifierGoForward") or action == o.sel("goBack:") or action == o.sel("goForward:");
}

fn contextMenu(_: Id, _: o.Sel, web: Id, proposed: Id, element: Id, _: Id, completion: Id) callconv(.c) void {
    const hit = contextHit(element);
    if (contextLink(hit)) |url| {
        const menu = o.new("NSMenu");
        defer o.release(menu);
        send(menu, "setAutoenablesItems:", void, .{false});
        send(menu, "setAllowsContextMenuPlugIns:", void, .{false});
        if (send(menu, "respondsToSelector:", bool, .{o.sel("setAutomaticallyInsertsWritingToolsItems:")})) send(menu, "setAutomaticallyInsertsWritingToolsItems:", void, .{false});
        // Keep both the hit URL and the originating web view with each menu.
        // Active windows, selected tabs, and later hit tests cannot retarget it.
        const objects = [_]Id{ web, url };
        const context = send(o.cls("NSArray"), "arrayWithObjects:count:", Id, .{ &objects, objects.len });
        const tab = menuItem(menu, "Open Link in New Tab", "openLinkTab:", "", 0, 0);
        send(tab, "setRepresentedObject:", void, .{context});
        const window = menuItem(menu, "Open Link in New Window", "openLinkWindow:", "", 0, 0);
        send(window, "setRepresentedObject:", void, .{context});
        addMediaURLItem(menu, hit);
        broder_context_menu_done(completion, menu);
        return;
    }
    const menu = if (proposed) |value_| o.retain(value_) else o.new("NSMenu");
    defer o.release(menu);
    // Preserve WebKit's native items/targets, especially Inspect Element's hit
    // node and native editing operations. Replace only its optional navigation.
    var index = send(menu, "numberOfItems", usize, .{});
    while (index > 0) {
        index -= 1;
        if (isNavigationItem(send(menu, "itemAtIndex:", Id, .{index}))) send(menu, "removeItemAtIndex:", void, .{index});
    }
    while (send(menu, "numberOfItems", usize, .{}) > 0 and send(send(menu, "itemAtIndex:", Id, .{@as(usize, 0)}), "isSeparatorItem", bool, .{})) send(menu, "removeItemAtIndex:", void, .{@as(usize, 0)});
    if (send(menu, "numberOfItems", usize, .{}) > 0) send(menu, "insertItem:atIndex:", void, .{ send(o.cls("NSMenuItem"), "separatorItem", Id, .{}), @as(usize, 0) });
    const back = send(send(o.cls("NSMenuItem"), "alloc", Id, .{}), "initWithTitle:action:keyEquivalent:", Id, .{ str("Back"), o.sel("contextBack:"), str("") });
    defer o.release(back);
    send(back, "setTarget:", void, .{delegate});
    send(back, "setRepresentedObject:", void, .{web});
    send(back, "setIdentifier:", void, .{str("WKMenuItemIdentifierGoBack")});
    send(back, "setEnabled:", void, .{pageState(web).can_go_back});
    send(menu, "insertItem:atIndex:", void, .{ back, @as(usize, 0) });
    const forward = send(send(o.cls("NSMenuItem"), "alloc", Id, .{}), "initWithTitle:action:keyEquivalent:", Id, .{ str("Forward"), o.sel("contextForward:"), str("") });
    defer o.release(forward);
    send(forward, "setTarget:", void, .{delegate});
    send(forward, "setRepresentedObject:", void, .{web});
    send(forward, "setIdentifier:", void, .{str("WKMenuItemIdentifierGoForward")});
    send(forward, "setEnabled:", void, .{pageState(web).can_go_forward});
    send(menu, "insertItem:atIndex:", void, .{ forward, @as(usize, 1) });
    addMediaURLItem(menu, hit);
    broder_context_menu_done(completion, menu);
}

fn copyMediaURL(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const url = send(sender, "representedObject", Id, .{}) orelse return;
    const pasteboard = send(o.cls("NSPasteboard"), "generalPasteboard", Id, .{});
    _ = send(pasteboard, "clearContents", isize, .{});
    _ = send(pasteboard, "setString:forType:", bool, .{ send(url, "absoluteString", Id, .{}), str("public.utf8-plain-text") });
}

fn inspectorOpenURL(_: Id, _: o.Sel, inspector: Id, url: Id) callconv(.c) void {
    if (url == null or !send(inspector, "respondsToSelector:", bool, .{o.sel("webView")})) return;
    const web = send(inspector, "webView", Id, .{}) orelse return;
    const found = forWeb(web) orelse return;
    _ = found.window.childWindow(url, true) catch |e| report(e);
}

fn openLinkTab(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const context = send(sender, "representedObject", Id, .{});
    const found = forWeb(send(context, "objectAtIndex:", Id, .{@as(usize, 0)})) orelse return;
    const url = send(context, "objectAtIndex:", Id, .{@as(usize, 1)});
    _ = found.window.addLinkTab(found.tab.id, url, false) catch |e| {
        report(e);
        return;
    };
    found.window.sync() catch |e| report(e);
}

fn openLinkWindow(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const context = send(sender, "representedObject", Id, .{});
    const found = forWeb(send(context, "objectAtIndex:", Id, .{@as(usize, 0)})) orelse return;
    _ = found.window.childWindow(send(context, "objectAtIndex:", Id, .{@as(usize, 1)}), true) catch |e| report(e);
}

fn validateMenuItem(_: Id, _: o.Sel, item: Id) callconv(.c) bool {
    const action = send(item, "action", ?o.Sel, .{});
    if (action == o.sel("contextBack:") or action == o.sel("contextForward:")) {
        const web = send(item, "representedObject", Id, .{});
        if (forWeb(web) == null) return false;
        return if (action == o.sel("contextBack:")) pageState(web).can_go_back else pageState(web).can_go_forward;
    }
    if (action == o.sel("action:") and send(item, "tag", isize, .{}) == @backingInt(Action.inspector)) {
        const w = active() orelse return false;
        return w.enginePage() != null and browserEngine().capabilities().inspector;
    }
    if (action == o.sel("action:")) {
        const tag = send(item, "tag", isize, .{});
        if (tag == @backingInt(Action.new_private_window)) return browserEngine().capabilities().private_browsing;
        if (tag == @backingInt(Action.reload_origin)) return browserEngine().capabilities().bypass_cache_reload;
    }
    return true;
}

fn contextBack(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const web = send(sender, "representedObject", Id, .{});
    if (forWeb(web)) |found| if (found.tab.page) |page_| page_.go(.back);
}

fn contextForward(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const web = send(sender, "representedObject", Id, .{});
    if (forWeb(web)) |found| if (found.tab.page) |page_| page_.go(.forward);
}

fn installMenu() void {
    const main = o.new("NSMenu");
    defer o.release(main);
    const groups = .{
        .{ "Broder", .{ .{ "Settings…", ",", command, Action.settings }, .{ "Quit Broder", "q", command, Action.quit } } },
        .{ "File", .{ .{ "New Tab", "t", command, Action.new_tab }, .{ "New Window", "n", command, Action.new_window }, .{ "New Private Window", "n", command | shift, Action.new_private_window }, .{ "Close Tab", "w", command, Action.close_tab }, .{ "Close Window", "w", command | shift, Action.close_window }, .{ "Close Other Tabs", "w", command | option, Action.close_others }, .{ "Reopen Last Closed", "t", command | shift, Action.reopen }, .{ "Reopen Closed Tab", "", @as(usize, 0), Action.reopen_tab }, .{ "Reopen Closed Window", "", @as(usize, 0), Action.reopen_window } } },
        .{ "View", .{ .{ "Command Palette", "k", command, Action.palette }, .{ "Open Location…", "l", command, Action.address }, .{ "Reload", "r", command, Action.reload }, .{ "Reload from Origin", "r", command | option, Action.reload_origin }, .{ "Stop Loading", ".", command, Action.stop }, .{ "Actual Size", "0", command, Action.zoom_reset }, .{ "Zoom In", "+", command, Action.zoom_in }, .{ "Zoom Out", "-", command, Action.zoom_out } } },
        .{ "History", .{ .{ "Back", "[", command, Action.back }, .{ "Forward", "]", command, Action.forward }, .{ "History", "y", command, Action.history }, .{ "Downloads", "l", command | option, Action.downloads } } },
        .{ "Develop", .{ .{ "Show Web Inspector", "i", command | option, Action.inspector }, .{ "Show Profile Folder", "", @as(usize, 0), Action.profile } } },
        .{ "Window", .{ .{ "Next Tab", "]", command | shift, Action.next_tab }, .{ "Previous Tab", "[", command | shift, Action.previous_tab } } },
    };
    inline for (groups) |group| {
        const menu = o.new("NSMenu");
        const item = menuItem(main, group[0], "noop:", "", 0, 0);
        send(item, "setSubmenu:", void, .{menu});
        inline for (group[1]) |entry| {
            _ = menuItem(menu, entry[0], "action:", entry[1], entry[2], @backingInt(entry[3]));
        }
        if (std.mem.eql(u8, group[0], "Window")) for (1..10) |i| {
            var key: [1]u8 = .{@intCast('0' + i)};
            _ = menuItem(menu, key[0..], "selectNumber:", key[0..], command, @intCast(i));
        };
        o.release(menu);
    }
    const edit = o.new("NSMenu");
    defer o.release(edit);
    const editItem = menuItem(main, "Edit", "noop:", "", 0, 0);
    send(editItem, "setSubmenu:", void, .{edit});
    inline for (.{ .{ "Undo", "undo:", "z" }, .{ "Cut", "cut:", "x" }, .{ "Copy", "copy:", "c" }, .{ "Paste", "paste:", "v" }, .{ "Select All", "selectAll:", "a" } }) |item| {
        const mi = menuItem(edit, item[0], item[1], item[2], command, 0);
        send(mi, "setTarget:", void, .{@as(Id, null)});
    }
    _ = menuItem(edit, "Find…", "action:", "f", command, @backingInt(Action.find));
    _ = menuItem(edit, "Find Next", "action:", "g", command, @backingInt(Action.find_next));
    _ = menuItem(edit, "Find Previous", "action:", "g", command | shift, @backingInt(Action.find_previous));
    send(application, "setMainMenu:", void, .{main});
}

fn windowEvent(self: Id, _: o.Sel, event: Id) callconv(.c) void {
    const kind = send(event, "type", usize, .{});
    // Let the engine intercept zoom before AppKit dispatches to a nested view.
    // Returning false preserves the native view's gesture handling.
    if (kind == 30 or (kind == 22 and send(event, "modifierFlags", usize, .{}) & command != 0)) {
        if (forNative(self)) |w| if (webZoomEvent(w, event)) return;
    }
    if (kind == 25 or kind == 26 or kind == 27) {
        const button = send(event, "buttonNumber", isize, .{});
        if (button == 3 or button == 4) {
            if (kind == 26) {
                if (forNative(self)) |w| perform(w, if (button == 3) .back else .forward) catch |e| report(e);
            }
            return;
        }
    }
    o.superVoid(self, "NSWindow", "sendEvent:", event);
}
fn windowBack(self: Id, _: o.Sel, _: Id) callconv(.c) void {
    if (forNative(self)) |w| perform(w, .back) catch |e| report(e);
}
fn windowForward(self: Id, _: o.Sel, _: Id) callconv(.c) void {
    if (forNative(self)) |w| perform(w, .forward) catch |e| report(e);
}
fn windowKeyDown(self: Id, _: o.Sel, event: Id) callconv(.c) void {
    // WebKit resends keydowns that the page did not cancel. A gallery may
    // handle the matching keyup instead; AppKit's final fallback would beep.
    // WebKit has already had its turn, including native text interpretation.
    if (forNative(self)) |w| if (w.selected()) |tab| if (tab.web) |web| {
        const responder = send(self, "firstResponder", Id, .{});
        if (send(responder, "isKindOfClass:", bool, .{o.cls("NSView")}) and
            send(responder, "isDescendantOf:", bool, .{web})) return;
    };
    o.superVoid(self, "NSWindow", "keyDown:", event);
}
fn swipe(self: Id, _: o.Sel, event: Id) callconv(.c) void {
    const delta = send(event, "deltaX", f64, .{});
    if (delta == 0) {
        o.superVoid(self, "NSWindow", "swipeWithEvent:", event);
        return;
    }
    if (forNative(self)) |w| perform(w, if (delta > 0) .back else .forward) catch |e| report(e);
}
fn keyEquivalent(self: Id, _: o.Sel, event: Id) callconv(.c) bool {
    const w = forNative(self) orelse return o.superBool(self, "NSWindow", "performKeyEquivalent:", event);
    const key = send(event, "keyCode", u16, .{});
    const flags = send(event, "modifierFlags", usize, .{});
    const modifiers = flags & (command | control | option | shift);
    const chars = send(event, "charactersIgnoringModifiers", Id, .{});
    // Resolve privacy-sensitive creation before WebKit/native menu matching.
    if (modifiers == command | shift and (eqText(chars, "n") or eqText(chars, "N"))) {
        perform(w, .new_private_window) catch |e| report(e);
        return true;
    }
    if (modifiers == command | shift and (eqText(chars, "t") or eqText(chars, "T"))) {
        perform(w, .reopen) catch |e| report(e);
        return true;
    }
    if (modifiers == command and eqText(chars, "t")) {
        perform(w, .new_tab) catch |e| report(e);
        return true;
    }
    // Route these to the event's window, before WebKit or the global menu can
    // consume them. Shifted brackets arrive as braces on some keyboard layouts.
    const tab_action: ?Action = if (key == 48 and (modifiers == control or modifiers == control | shift))
        (if (modifiers & shift != 0) .previous_tab else .next_tab)
    else if (modifiers == command | shift and (eqText(chars, "]") or eqText(chars, "}")))
        .next_tab
    else if (modifiers == command | shift and (eqText(chars, "[") or eqText(chars, "{")))
        .previous_tab
    else
        null;
    if (tab_action) |action| {
        perform(w, action) catch |e| report(e);
        return true;
    }
    if (key == 53) {
        if (w.dialog != null) {
            w.finishDialog(false);
            return true;
        }
        if (w.store.palette) {
            w.cancelPalette();
            return true;
        }
        if (w.find_panel != null) {
            w.dismissFind();
            return true;
        }
    }
    if ((key == 36 or key == 76) and flags & command != 0 and w.store.palette) {
        const editor = send(w.input, "currentEditor", Id, .{});
        if (!send(editor, "hasMarkedText", bool, .{})) {
            w.activateResult(flags) catch |e| report(e);
            return true;
        }
    }
    // WebKit can consume command keys even when it has no matching page action.
    // Give the app's menus first refusal, including native editing commands.
    if (flags & (command | control) != 0 and send(send(application, "mainMenu", Id, .{}), "performKeyEquivalent:", bool, .{event})) return true;
    if (flags & command != 0 and eqText(send(event, "charactersIgnoringModifiers", Id, .{}), "=")) {
        perform(w, .zoom_in) catch |e| report(e);
        return true;
    }
    return o.superBool(self, "NSWindow", "performKeyEquivalent:", event);
}
fn webZoomEvent(w: *Window, event: Id) bool {
    if (w.overlay != null or w.file_panel != null) return false;
    const tab = w.selected() orelse return false;
    // Finish a pinch on its original view even if the cursor leaves its bounds.
    if (send(event, "type", usize, .{}) == 30) {
        for (w.tabs.items) |candidate| if (candidate.page) |page_| {
            if (page_.isPinching()) return page_.handleZoomEvent(@ptrCast(event.?));
        };
    }
    const web = tab.web orelse return false;
    const location = send(event, "locationInWindow", o.Point, .{});
    const point = send(web, "convertPoint:fromView:", o.Point, .{ location, @as(Id, null) });
    const bounds = native_ui.bounds(web);
    if (point.x < bounds.origin.x or point.y < bounds.origin.y or point.x >= bounds.origin.x + bounds.size.width or point.y >= bounds.origin.y + bounds.size.height) return false;
    const root = send(w.native, "contentView", Id, .{});
    const root_point = send(root, "convertPoint:fromView:", o.Point, .{ location, @as(Id, null) });
    const hit = send(root, "hitTest:", Id, .{root_point});
    if (!send(hit, "isDescendantOf:", bool, .{web})) return false;

    return tab.page.?.handleZoomEvent(@ptrCast(event.?));
}
fn webDragActions(_: Id, _: o.Sel, web: Id, _: Id) callconv(.c) usize {
    const found = forWeb(web) orelse return 0;
    const w = found.window;
    if (w.selected() != found.tab or w.overlay != null or w.file_panel != null) return 0;
    // WKDragDestinationActionDHTML | WKDragDestinationActionEdit. WebKit owns
    // trusted DOM events, file inputs and sandbox access to dropped files.
    // Keep Load disabled so an unhandled file drop cannot replace the website.
    return 1 | 2;
}
fn rootResize(self: Id, _: o.Sel, _: o.Size) callconv(.c) void {
    for (windows.items) |w| if (!w.closed and w.root == self) {
        w.layout();
    };
}
fn windowForStrip(strip: Id) ?*Window {
    for (windows.items) |w| if (!w.closed and w.strip_doc == strip) return w;
    return null;
}
fn tabForDrag(id: Id) ?struct { window: *Window, index: usize } {
    for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items, 0..) |tab, i| if (eq(tab.id, id)) return .{ .window = w, .index = i };
    }
    return null;
}
export fn broder_tab_drag_accept(strip: Id, source_strip: Id, id: Id) bool {
    const target = windowForStrip(strip) orelse return false;
    const source = windowForStrip(source_strip) orelse return false;
    const found = tabForDrag(id) orelse return false;
    return found.window == source and source.store.db.handle == target.store.db.handle and source.mode == target.mode;
}
export fn broder_tab_drag_cell(strip: Id, id: Id) Id {
    const w = windowForStrip(strip) orelse return null;
    for (w.tabs.items) |tab| if (eq(tab.id, id)) return if (tab.cell) |cell| ui.native.id(cell.root) else null;
    return null;
}
export fn broder_tab_drag_source_moved(strip: Id, id: Id, x: f64, y: f64) void {
    const w = windowForStrip(strip) orelse return;
    if (w.tab_drag_window_hidden or w.tabs.items.len != 1 or !eq(w.tabs.items[0].id, id)) return;
    const frame = v(w.native).frame();
    const outside = x < frame.origin.x or x >= frame.origin.x + frame.size.width or y < frame.origin.y or y >= frame.origin.y + frame.size.height;
    if (!outside) return;
    // Latch for this drag. The old window bounds are no longer a destination;
    // only cancellation may restore the source window.
    w.tab_drag_window_hidden = true;
    if (!hiddenTests()) send(w.native, "orderOut:", void, .{@as(Id, null)});
}
export fn broder_tab_drag_source_end(strip: Id) void {
    const w = windowForStrip(strip) orelse return;
    if (!w.tab_drag_window_hidden) return;
    w.tab_drag_window_hidden = false;
    presentWindow(w.native);
}
export fn broder_tab_drag_detach(strip: Id, id: Id, x: f64, y: f64) Id {
    const w = windowForStrip(strip) orelse return null;
    const found = tabForDrag(id) orelse return null;
    if (found.window != w) return null;
    var frame = v(w.native).frame();
    frame.origin.x = x - (w.tabs.items[found.index].cell.?.root.frame().size.width / 2) - 82;
    frame.origin.y = y - frame.size.height + 20;
    const other = makeWindowModeAt(null, null, false, w.mode, w, frame) catch |err| {
        report(err);
        return null;
    };
    moveTabTo(w, found.index, other, 0, false) catch |err| {
        report(err);
        send(other.native, "performClose:", void, .{@as(Id, null)});
        return null;
    };
    return other.strip_doc;
}
export fn broder_tab_drag_begin(strip: Id, id: Id) void {
    const w = windowForStrip(strip) orelse return;
    w.tab_drag_external = false;
    _ = id;
}
export fn broder_tab_drag_hover(strip: Id, source: Id, pointer_x: f64) void {
    const w = windowForStrip(strip) orelse return;
    w.tab_drag_active = true;
    const geometry = w.tabLayout();
    const x = pointer_x;
    var source_index: ?usize = null;
    for (w.tabs.items, 0..) |tab, i| {
        if (eq(tab.id, source)) {
            source_index = i;
            break;
        }
    }
    w.tab_drop_slot = if (source_index) |index|
        geometry.reorderSlot(x, index, w.tabs.items[index].cell.?.drag_index orelse index)
    else
        geometry.insertionSlot(x);
    w.tab_drag_external = source != null and source_index == null;
    for (w.tabs.items, 0..) |tab, i| if (tab.cell) |*cell| {
        cell.drag_index = if (source_index) |index| tab_strip.reorderedIndex(i, index, w.tab_drop_slot) else if (w.tab_drag_external) i + @intFromBool(i >= w.tab_drop_slot) else null;
    };
    w.layoutTabsAnimated(true);
    const layout = w.tabLayout();
    const marker = if (w.tab_drop_slot >= layout.count) layout.buttonX() - 2.5 else layout.x(w.tab_drop_slot) - layout.gap / 2;
    broder_tab_drag_indicator(strip, std.math.clamp(marker, 1.5, @max(1.5, native_ui.bounds(strip).size.width - 1.5)), source == null);
}
export fn broder_tab_drag_exit(strip: Id) void {
    const w = windowForStrip(strip) orelse return;
    if (!w.tab_drag_active) return;
    w.tab_drag_active = false;
    w.tab_drag_external = false;
    for (w.tabs.items) |tab| if (tab.cell) |*cell| {
        cell.drag_index = null;
    };
    w.layoutTabsAnimated(true);
}
fn commitTabDrop(w: *Window, id: Id, files: Id) !void {
    if (id != null) {
        const source = tabForDrag(id) orelse return error.TabNotFound;
        if (source.window != w) {
            if (source.window.store.db.handle != w.store.db.handle or source.window.mode != w.mode) return error.IncompatibleWindow;
            const slot = w.tab_drop_slot;
            broder_tab_drag_exit(w.strip_doc);
            try moveTabTo(source.window, source.index, w, slot, false);
            return;
        }
        try w.store.dropTab(id, w.tab_drop_slot);
    } else {
        if (send(files, "count", usize, .{}) == 0) return error.NoFiles;
        try w.store.dropFiles(files, w.tab_drop_slot);
        w.dismissPalette();
    }
    w.tab_drag_active = false;
    w.tab_drag_external = false;
    for (w.tabs.items) |tab| if (tab.cell) |*cell| {
        cell.drag_index = null;
    };
    try w.sync();
}
export fn broder_tab_drag_drop(strip: Id, id: Id, files: Id) bool {
    const w = windowForStrip(strip) orelse return false;
    commitTabDrop(w, id, files) catch |err| {
        report(err);
        return false;
    };
    return true;
}
fn overlayDown(_: Id, _: o.Sel, _: Id) callconv(.c) void {
    if (active()) |w| w.dismissPalette();
}
fn actionCallback(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const tag = send(sender, "tag", isize, .{});
    const w = active() orelse {
        if (tag == @backingInt(Action.reopen) or tag == @backingInt(Action.reopen_tab) or tag == @backingInt(Action.reopen_window)) {
            const db = database orelse return;
            const kind = if (tag == @backingInt(Action.reopen)) model.Store.latestClosed(db) catch |e| {
                report(e);
                return;
            } else if (tag == @backingInt(Action.reopen_tab)) model.Store.ClosedKind.tab else model.Store.ClosedKind.window;
            if (kind == .window) {
                restoreClosedWindow(null) catch |e| report(e);
            } else if (kind == .tab) {
                if (db.scalar("SELECT count(*) FROM closed_tabs", &.{}) catch 0 == 0) return;
                const fresh = makeWindowMode(null, null, false, .regular, null) catch |e| {
                    report(e);
                    return;
                };
                perform(fresh, .reopen_tab) catch |e| report(e);
            }
            return;
        }
        _ = makeWindowMode(null, null, true, if (tag == @backingInt(Action.new_private_window)) .private else .regular, null) catch |e| {
            report(e);
        };
        return;
    };
    perform(w, @fromBackingInt(@intCast(tag))) catch |e| report(e);
}
fn tabCallback(w: *Window, sender: ui.Button) void {
    const i = @as(usize, @intCast(sender.tag()));
    if (i >= w.tabs.items.len) return;
    const tab = w.tabs.items[i];
    if (tab == w.selected()) w.presentPalette(true) catch |e| report(e) else {
        w.store.select(tab.id) catch |e| report(e);
        w.sync() catch |e| report(e);
    }
}
fn tabCloseCallback(w: *Window, sender: ui.Button) void {
    const i: usize = @intCast(sender.tag());
    if (i >= w.tabs.items.len) return;
    if (currentModifiers() & option != 0) {
        w.store.select(w.tabs.items[i].id) catch |e| report(e);
        perform(w, .close_others) catch |e| report(e);
    } else {
        w.store.close(w.tabs.items[i].id) catch |e| report(e);
        w.sync() catch |e| report(e);
    }
}
fn numberCallback(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = active() orelse return;
    const n = send(sender, "tag", usize, .{});
    const i = if (n == 9) w.tabs.items.len - 1 else n - 1;
    if (i < w.tabs.items.len) {
        w.store.select(w.tabs.items[i].id) catch |e| report(e);
        w.sync() catch |e| report(e);
    }
}
fn closeItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = active() orelse return;
    const i = send(sender, "tag", usize, .{});
    if (i >= w.tabs.items.len) return;
    w.store.close(w.tabs.items[i].id) catch |e| report(e);
    w.sync() catch |e| report(e);
}
fn closeOthersItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = active() orelse return;
    const i = send(sender, "tag", usize, .{});
    if (i >= w.tabs.items.len) return;
    w.store.select(w.tabs.items[i].id) catch |e| report(e);
    perform(w, .close_others) catch |e| report(e);
}
fn copyItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = active() orelse return;
    const i = send(sender, "tag", usize, .{});
    if (i >= w.tabs.items.len) return;
    const pasteboard = send(o.cls("NSPasteboard"), "generalPasteboard", Id, .{});
    _ = send(pasteboard, "clearContents", isize, .{});
    _ = send(pasteboard, "setString:forType:", bool, .{ w.tabs.items[i].url, str("public.utf8-plain-text") });
}
fn moveItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = active() orelse return;
    const i = send(sender, "tag", usize, .{});
    if (i >= w.tabs.items.len) return;
    moveTab(w, i) catch |e| report(e);
}
fn moveTab(w: *Window, i: usize) !void {
    const other = try w.childWindow(null, false);
    try moveTabTo(w, i, other, other.tabs.items.len, true);
}
fn moveTabTo(w: *Window, i: usize, other: *Window, slot: usize, replace_empty: bool) !void {
    try other.tabs.ensureUnusedCapacity(alloc, 1);
    const tab = w.tabs.items[i];
    try w.store.moveTo(tab.id, &other.store, slot, replace_empty);
    if (w.file_panel) |panel| if (panel.tab == tab) w.cancelFilePanel();
    if (tab.cell) |*cell| cell.remove();
    tab.cell = null;
    _ = w.tabs.orderedRemove(i);
    other.tabs.appendAssumeCapacity(tab);
    if (w.tabs.items.len == 0 and !replace_empty) {
        send(w.native, "performClose:", void, .{@as(Id, null)});
    } else try w.sync();
    try other.sync();
}
fn currentModifiers() usize {
    // Read the event being handled, not the user's current physical keyboard.
    // Besides avoiding a release-before-dispatch race, this isolates local test input.
    return send(send(application, "currentEvent", Id, .{}), "modifierFlags", usize, .{});
}
fn resultCallback(w: *Window, sender: ui.Button) void {
    w.selection = @as(usize, @intCast(sender.tag()));
    w.activateResult(currentModifiers()) catch |e| report(e);
}
fn submitCallback(w: *Window, _: ui.Button) void {
    w.activateResult(currentModifiers()) catch |e| report(e);
}
fn backgroundCallback(w: *Window, _: ui.Button) void {
    w.activateResult(command) catch |e| report(e);
}
fn dismissCallback(w: *Window, _: ui.Button) void {
    w.cancelPalette();
}
fn dismissFindCallback(w: *Window, _: ui.Button) void {
    w.dismissFind();
}
fn dialogAccept(w: *Window, _: ui.Button) void {
    w.finishDialog(true);
}
fn dialogCancel(w: *Window, _: ui.Button) void {
    w.finishDialog(false);
}
fn findDone(context: ?*anyopaque, found: bool) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(context orelse return));
    if (w.closed) return;
    if (w.find_message != null) ui.native.label(w.find_message).setText(if (found) "" else "No matches");
}
fn textChanged(w: *Window, field: ui.TextField) void {
    const id = ui.native.id(field);
    if (id == w.input) w.search() catch |e| report(e) else if (id == w.find_input) w.find(false) else if (id == w.history_input) w.renderHistory(field.text()) catch |e| report(e);
}
fn textCommand(w: *Window, field: ui.TextField, key: ui.Command) bool {
    const id = ui.native.id(field);
    if (key == .cancel) {
        if (w.dialog != null) w.finishDialog(false) else if (id == w.input) w.cancelPalette() else w.dismissFind();
        return true;
    }
    if (id != w.input) {
        if (key == .submit) {
            if (w.dialog != null) w.finishDialog(true) else w.find(currentModifiers() & shift != 0);
            return true;
        }
        return false;
    }
    switch (key) {
        .submit => {
            w.activateResult(currentModifiers()) catch |e| report(e);
            return true;
        },
        .down, .up => {
            if (w.results.items.len > 0) {
                const count = w.results.items.len;
                w.selection = if (key == .down) (w.selection + 1) % count else (w.selection + count - 1) % count;
                if (w.palette_rows) |*rows| rows.select(w.selection);
                w.updatePaletteActions();
            }
            return true;
        },
        .complete => {
            if (w.selection < w.results.items.len) {
                if (w.results.items[w.selection].address) |address| {
                    field.complete(o.text(address));
                    w.search() catch |e| report(e);
                }
            }
            return true;
        },
        .cancel => unreachable,
    }
}

fn historyEntry(w: *Window, sender: ui.Button) void {
    const source = w.selected() orelse return;
    const id = @as(i64, sender.tag());
    const address = w.store.db.string("SELECT url FROM visits WHERE id=?", &.{.{ .integer = id }}) catch |e| {
        report(e);
        return;
    };
    _ = w.addLinkTab(source.id, a.url(o.text(address)), true) catch |e| {
        report(e);
        return;
    };
    w.sync() catch |e| report(e);
}
fn didStart(_: Id, _: o.Sel, web: Id, _: Id) callconv(.c) void {
    const found = forWeb(web) orelse return;
    WebKit.notify(found.tab.page.?, .navigation_started);
}
fn navigationStarted(w: *Window, tab: *Tab) void {
    if (w.file_panel) |panel| if (panel.tab == tab) w.cancelFilePanel();
    if (w.dialog) |d| if (d.tab == tab) w.finishDialog(false);
    if (tab.cell) |*cell| cell.setLoading(tab.page.?.state().loading);
    tab.visit = null;
    tab.icon_generation += 1;
    o.release(tab.icon_candidates);
    tab.icon_candidates = null;
}
fn responsePolicy(_: Id, _: o.Sel, web: Id, response: Id, handler: Id) callconv(.c) void {
    const can_show = send(response, "canShowMIMEType", bool, .{});
    const url = send(send(response, "response", Id, .{}), "URL", Id, .{});
    if (!can_show and send(url, "isFileURL", bool, .{})) {
        // A dropped local document must not turn into a second downloaded copy.
        broder_policy(handler, 0);
        if (send(response, "isForMainFrame", bool, .{})) {
            _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(
                "<!doctype html><meta name=viewport content='width=device-width'><title>Cannot preview this file</title>" ++
                    "<style>:root{color-scheme:light dark}body{font:16px system-ui;max-width:38em;margin:12vh auto;padding:24px}" ++
                    "h1{font-size:24px}p{line-height:1.6}</style><h1>Cannot preview this file</h1>" ++
                    "<p>This file format cannot be displayed in the browser. Open the original file in a compatible application.</p>",
            ), url });
        }
        return;
    }
    const resource = send(response, "response", Id, .{});
    const disposition = if (send(resource, "respondsToSelector:", bool, .{o.sel("valueForHTTPHeaderField:")})) o.text(send(resource, "valueForHTTPHeaderField:", Id, .{str("Content-Disposition")})) else "";
    var parts = std.mem.splitScalar(u8, disposition, ';');
    const attachment = std.ascii.eqlIgnoreCase(std.mem.trim(u8, parts.first(), " \t"), "attachment");
    broder_policy(handler, if (can_show and !attachment) 1 else 2);
}
fn managerForDownload(download: Id) ?*downloads.Manager {
    for (windows.items) |w| {
        if (w.owned_downloads) |*manager| if (manager.contains(download)) return manager;
    }
    if (download_manager) |*manager| if (manager.contains(download)) return manager;
    return null;
}
fn becameDownload(_: Id, _: o.Sel, web: Id, _: Id, download: Id) callconv(.c) void {
    // Route using the originating web view, never the focused window.
    const found = forWeb(web) orelse {
        downloads.discard(download);
        return;
    };
    const manager = found.window.downloadManager() orelse {
        downloads.discard(download);
        return;
    };
    manager.accept(download) catch |e| {
        downloads.discard(download);
        report(e);
        return;
    };
    perform(found.window, .downloads) catch |e| report(e);
    presentWindow(found.window.native);
}
fn contextMenuDownload(_: Id, _: o.Sel, web: Id, download: Id) callconv(.c) void {
    becameDownload(null, o.sel("_webView:contextMenuDidCreateDownload:"), web, null, download);
}
fn saveWebData(_: Id, _: o.Sel, web: Id, data: Id, filename: Id, _: Id, source: Id) callconv(.c) void {
    const found = forWeb(web) orelse return;
    const manager = found.window.downloadManager() orelse return;
    manager.saveData(source, filename, data) catch |e| {
        report(e);
        return;
    };
    perform(found.window, .downloads) catch |e| report(e);
    presentWindow(found.window.native);
}
extern "c" fn broder_destination(Id, Id) void;
fn downloadDestination(_: Id, _: o.Sel, download: Id, _: Id, name: Id, handler: Id) callconv(.c) void {
    if (managerForDownload(download)) |manager| manager.destination(download, name, handler) else broder_destination(handler, null);
}
fn downloadFinished(_: Id, _: o.Sel, download: Id) callconv(.c) void {
    if (managerForDownload(download)) |manager| manager.finish(download) catch |e| report(e);
}
fn downloadFailed(_: Id, _: o.Sel, download: Id, error_: Id, resume_data: Id) callconv(.c) void {
    if (managerForDownload(download)) |manager| manager.fail(download, error_, resume_data) catch |e| report(e);
}
fn refreshNative(kind: model.Kind) void {
    for (windows.items) |w| {
        if (w.closed) continue;
        if (w.selected()) |tab| if (tab.kind == kind) {
            const position = if (w.native_scroll) |scroll| scroll.position() else o.Point{};
            if (w.native_page != null) native_ui.remove(w.native_page);
            w.renderNative(kind) catch |e| report(e);
            if (w.native_scroll) |scroll| scroll.scrollTo(position);
        };
    }
}
var download_host: Id = null;
fn cancelDownload(w: *Window, sender: ui.Button) void {
    if (w.downloadManager()) |m| m.cancel(sender.identifier());
}
fn retryDownload(w: *Window, sender: ui.Button) void {
    if (!browserEngine().capabilities().managed_downloads) return;
    const manager = w.downloadManager() orelse return;
    const host = if (w.storage_owner) |owner| blk: {
        if (owner.owned_download_host == null) {
            const config = o.new("WKWebViewConfiguration");
            defer o.release(config);
            w.configureWeb(config);
            owner.owned_download_host = send(send(o.cls("WKWebView"), "alloc", Id, .{}), "initWithFrame:configuration:", Id, .{ o.rect(0, 0, 1, 1), config });
        }
        break :blk owner.owned_download_host;
    } else blk: {
        if (download_host == null) download_host = o.new("WKWebView");
        break :blk download_host;
    };
    manager.retry(sender.identifier(), host) catch |e| report(e);
}
fn removeDownload(w: *Window, sender: ui.Button) void {
    w.store.db.execute("DELETE FROM downloads WHERE id=? AND status!='downloading'", &.{value(str(sender.identifier()))}) catch |e| report(e);
    downloadsChanged();
}
fn clearDownloads(w: *Window, _: ui.Button) void {
    w.store.db.exec("DELETE FROM downloads WHERE status!='downloading'") catch |e| report(e);
    downloadsChanged();
}
fn downloadFolder(w: *Window, _: ui.Button) void {
    if (w.downloadManager()) |m| {
        _ = send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{m.directory()});
    }
}
fn openDownload(w: *Window, sender: ui.Button) void {
    const db = w.store.db;
    const target = db.string("SELECT destination FROM downloads WHERE id=? AND status='completed'", &.{value(str(sender.identifier()))}) catch return;
    if (target != null) {
        _ = send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{a.url(o.text(target))});
    }
}
fn revealDownload(w: *Window, sender: ui.Button) void {
    const db = w.store.db;
    const target = db.string("SELECT destination FROM downloads WHERE id=?", &.{value(str(sender.identifier()))}) catch return;
    if (target != null) send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "activateFileViewerSelectingURLs:", void, .{send(o.cls("NSArray"), "arrayWithObject:", Id, .{a.url(o.text(target))})});
}
fn downloadBytes(received: i64, total: i64) Id {
    const received_text = send(o.cls("NSByteCountFormatter"), "stringFromByteCount:countStyle:", Id, .{ @as(i64, @max(0, received)), @as(isize, 0) });
    if (total <= 0) return received_text;
    const total_text = send(o.cls("NSByteCountFormatter"), "stringFromByteCount:countStyle:", Id, .{ total, @as(isize, 0) });
    var buffer: [256]u8 = undefined;
    return str(std.fmt.bufPrint(&buffer, "{s} of {s}", .{ o.text(received_text), o.text(total_text) }) catch "Downloading…");
}
fn downloadsProgressChanged() void {
    for (windows.items) |w| {
        if (w.closed or w.native_page == null) continue;
        if (w.selected()) |tab| if (tab.kind == .downloads) w.updateDownloadProgress() catch |e| report(e);
    }
}
fn downloadsChanged() void {
    refreshNative(.downloads);
}
fn blockerChanged() void {
    if (blocker) |*b| for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| if (tab.isWebKit()) {
            b.apply(send(send(tab.web, "configuration", Id, .{}), "userContentController", Id, .{}));
        };
    };
    for (windows.items) |w| {
        if (!w.closed and w.settings_controls != null) w.updateBlockerControls() catch |e| report(e);
    }
}
// Both geolocation selectors use WKPermissionDecision, as does media capture.
// The SPI is needed on macOS 15/26; macOS 27 also exposes the public selector.
fn locationRequest(_: Id, _: o.Sel, web: Id, origin: Id, frame: Id, handler: Id) callconv(.c) void {
    const requester = if (frame != null) send(frame, "securityOrigin", Id, .{}) else origin;
    requestPermission(web, requester, &.{.location}, "Allow this website to use your location? You can change this in Settings.", handler);
}
fn mediaRequest(_: Id, _: o.Sel, web: Id, origin: Id, _: Id, kind: usize, handler: Id) callconv(.c) void {
    const kinds: []const policies.Kind = switch (kind) {
        0 => &.{.camera},
        1 => &.{.microphone},
        2 => &.{ .camera, .microphone },
        else => {
            broder_permission(handler, 2);
            return;
        },
    };
    requestPermission(web, origin, kinds, if (kind == 0) "Allow this website to use your camera? You can change this in Settings." else if (kind == 1) "Allow this website to use your microphone? You can change this in Settings." else "Allow this website to use your camera and microphone? You can change this in Settings.", handler);
}
fn permissionValue(decision: policies.Decision) isize {
    return switch (decision) {
        .ask => 0,
        .allow => 1,
        .block => 2,
    };
}
fn queryPermission(_: Id, _: o.Sel, web: Id, name: Id, origin: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        broder_permission(handler, 2);
        return;
    };
    // Leave notifications and permission types Broder does not manage to WebKit.
    const kind = policies.permissionKind(o.text(name)) orelse {
        broder_permission(handler, 0);
        return;
    };
    const decision = policies.queryDecision(found.window.store.db, &.{kind}, policies.originURL(origin)) catch .block;
    broder_permission(handler, permissionValue(decision));
}
fn requestPermission(web: Id, origin: Id, kinds: []const policies.Kind, message: []const u8, handler: Id) void {
    const found = forWeb(web) orelse {
        broder_permission(handler, 2);
        return;
    };
    const url = policies.originURL(origin);
    const decision = policies.requestDecision(found.window.store.db, kinds, url) catch .block;
    if (decision != .ask) {
        broder_permission(handler, permissionValue(decision));
        return;
    }
    if (found.window.selected() != found.tab) {
        broder_permission(handler, 2);
        return;
    }
    found.window.showDialog(found.tab, str(message), null, handler, a.origin(url), .permission);
    found.window.dialog.?.permission_kinds = kinds;
}
fn savePermission(w: *Window, d: Dialog, decision: policies.Decision) void {
    for (d.permission_kinds) |kind| {
        const old = policies.get(w.store.db, kind, o.text(d.origin)) catch .block;
        if (old == .ask) policies.set(w.store.db, kind, o.text(d.origin), decision) catch |e| report(e);
    }
}
fn permissionBlock(w: *Window, _: ui.Button) void {
    if (w.dialog) |d| {
        savePermission(w, d, .block);
        w.finishDialog(false);
    }
}
fn permissionSetting(w: *Window, sender: ui.Picker) void {
    const kind: policies.Kind = @fromBackingInt(@intCast(@as(usize, @intCast(sender.tag()))));
    const origin = sender.identifier();
    const decision: policies.Decision = @fromBackingInt(@intCast(@as(usize, @intCast(sender.selection() orelse return))));
    policies.set(w.store.db, kind, if (origin.len == 0) null else origin, decision) catch |e| report(e);
    for (windows.items) |other| {
        if (other.closed or other.store.db.handle != w.store.db.handle) continue;
        for (other.tabs.items) |tab| {
            if (!tab.isWebKit()) continue;
            if (kind == .camera) send(tab.web, "setCameraCaptureState:completionHandler:", void, .{ @as(usize, 0), @as(Id, null) });
            if (kind == .microphone) send(tab.web, "setMicrophoneCaptureState:completionHandler:", void, .{ @as(usize, 0), @as(Id, null) });
        }
    }
}
fn zoomSetting(w: *Window, sender: ui.Picker) void {
    const percent = sender.selection() orelse return;
    const origin = str(sender.identifier());
    const level = @as(f64, @floatFromInt(percent)) / 100;
    if (o.text(origin).len == 0) {
        var buf: [32]u8 = undefined;
        w.store.db.setSetting("zoom.default", std.fmt.bufPrint(&buf, "{d}", .{level}) catch return) catch |e| report(e);
    } else model.setZoom(w.store.db, a.url(o.text(origin)), level) catch |e| report(e);
    for (windows.items) |other| {
        if (other.closed or other.store.db.handle != w.store.db.handle) continue;
        for (other.tabs.items) |tab| {
            if (tab.page) |page_| page_.setZoom(model.zoom(w.store.db, a.url(o.text(tab.url))) catch 1);
        }
    }
}
fn resetPermission(w: *Window, sender: ui.Button) void {
    policies.remove(w.store.db, sender.identifier()) catch |e| report(e);
    refreshNative(.settings);
}
fn resetZoom(w: *Window, sender: ui.Button) void {
    w.store.db.execute("DELETE FROM site_zoom WHERE origin=?", &.{value(str(sender.identifier()))}) catch |e| report(e);
    refreshNative(.settings);
}
fn installFilters(_: *Window, _: ui.Button) void {
    if (blocker) |*b| b.update();
}
fn toggleFilters(_: *Window, sender: ui.Checkbox) void {
    if (blocker) |*b| b.setEnabled(sender.checked()) catch |e| report(e);
}
fn chooseDownloadFolder(w: *Window, _: ui.Button) void {
    const manager = w.downloadManager() orelse return;
    const panel = send(o.cls("NSOpenPanel"), "openPanel", Id, .{});
    send(panel, "setCanChooseDirectories:", void, .{true});
    send(panel, "setCanChooseFiles:", void, .{false});
    send(panel, "setCanCreateDirectories:", void, .{true});
    send(panel, "setDirectoryURL:", void, .{manager.directory()});
    if (send(panel, "runModal", isize, .{}) == 1) {
        manager.db.setSetting("downloads.directory", a.absolute(send(panel, "URL", Id, .{}))) catch |e| report(e);
        refreshNative(.settings);
    }
}
fn privacySettings(_: *Window, _: ui.Button) void {
    _ = send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{a.url("x-apple.systempreferences:com.apple.preference.security")});
}
fn setDefaultBrowser(_: *Window, _: ui.Button) void {
    o.release(default_browser_error);
    default_browser_error = null;
    broder_set_default_browser(defaultBrowserChanged);
    refreshNative(.settings);
}
fn defaultBrowserChanged(error_message: Id) callconv(.c) void {
    o.release(default_browser_error);
    default_browser_error = o.retain(error_message);
    refreshNative(.settings);
}
fn showProfile(_: *Window, _: ui.Button) void {
    openProfile();
}
fn openProfile() void {
    const path = profileDirectory();
    _ = send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{send(o.cls("NSURL"), "fileURLWithPath:", Id, .{path})});
}
fn didFinish(_: Id, _: o.Sel, web: Id, _: Id) callconv(.c) void {
    const found = forWeb(web) orelse return;
    WebKit.notify(found.tab.page.?, .navigation_finished);
}
fn navigationFinished(w: *Window, tab: *Tab) void {
    updateMetadata(w, tab) catch |e| report(e);
    tab.visit = model.record(w.store.db, a.url(o.text(tab.url)), o.text(tab.title), model.now(), &.{}) catch |e| blk: {
        report(e);
        break :blk null;
    };
    requestFavicon(tab);
    w.updateTabMetadata(tab);
}
const IconLookup = struct { tab_id: Id, generation: u64 };
fn requestFavicon(tab: *Tab) void {
    tab.icon_generation += 1;
    o.release(tab.icon_candidates);
    tab.icon_candidates = null;
    const context = alloc.create(IconLookup) catch return;
    context.* = .{ .tab_id = o.retain(tab.id), .generation = tab.icon_generation };
    tab.page.?.evaluate(.{ .script = "Array.from(document.querySelectorAll('link[rel~=\"icon\"],link[rel=\"apple-touch-icon\"]')).slice(0,4).map(link=>link.href)", .userdata = context, .done = iconJSON });
}
fn iconAddresses(raw: ?*anyopaque, result: Id, _: Id) callconv(.c) void {
    const context: *IconLookup = @ptrCast(@alignCast(raw.?));
    defer {
        o.release(context.tab_id);
        alloc.destroy(context);
    }
    for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| {
            if (!eq(tab.id, context.tab_id) or tab.icon_generation != context.generation) continue;
            const candidates = o.new("NSMutableArray");
            if (send(result, "isKindOfClass:", bool, .{o.cls("NSArray")})) {
                for (0..@min(4, send(result, "count", usize, .{}))) |i| {
                    const item = send(result, "objectAtIndex:", Id, .{i});
                    if (send(item, "isKindOfClass:", bool, .{o.cls("NSString")})) send(candidates, "addObject:", void, .{item});
                }
            }
            if (a.origin(a.url(o.text(tab.url)))) |origin| {
                const fallback = send(origin, "stringByAppendingString:", Id, .{str("/favicon.ico")});
                if (!send(candidates, "containsObject:", bool, .{fallback})) send(candidates, "addObject:", void, .{fallback});
            }
            o.release(tab.icon_candidates);
            tab.icon_candidates = candidates;
            tab.icon_candidate = 0;
            advanceIcon(w, tab);
            return;
        }
    }
}
fn advanceIcon(w: *Window, tab: *Tab) void {
    const count = send(tab.icon_candidates, "count", usize, .{});
    while (tab.icon_candidate < count) {
        const candidate = send(tab.icon_candidates, "objectAtIndex:", Id, .{tab.icon_candidate});
        switch (w.iconCache().get(a.url(o.text(candidate)), model.now())) {
            .pending => return,
            .ready => |image| {
                tab.icon_candidate += 1;
                if (image != null) {
                    o.release(tab.favicon);
                    tab.favicon = o.retain(image);
                    w.iconCache().rememberPage(a.url(o.text(tab.url)), a.url(o.text(candidate)));
                    tab.icon_candidate = count;
                    w.updateTabMetadata(tab);
                    return;
                }
            },
        }
    }
}
fn iconsChanged() void {
    for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| advanceIcon(w, tab);
    }
}
fn updateMetadata(w: *Window, tab: *Tab) !void {
    const state = (tab.page orelse return).state();
    if (state.url.len == 0) return;
    const url = a.url(state.url);
    const title = str(state.title);
    const text = str(a.absolute(url));
    const url_changed = !eq(tab.url, text);
    const was_empty = o.text(tab.url).len == 0;
    const title_changed = o.text(title).len > 0 and !eq(tab.title, title);
    if (!url_changed and !title_changed) return;
    const next_title = if (title_changed) title else tab.title;
    // Commit tab and history together before updating the cached state. A failed
    // write must remain eligible for the next callback, even if values repeat.
    const db = w.store.db;
    try db.exec("BEGIN IMMEDIATE");
    errdefer db.exec("ROLLBACK") catch {};
    try db.execute("UPDATE tabs SET url=?,title=? WHERE id=?", &.{ value(text), value(next_title), value(tab.id) });
    if (tab.visit) |id| try db.execute("UPDATE visits SET title=? WHERE id=? AND title IS NOT ?", &.{ value(next_title), .{ .integer = id }, value(next_title) });
    try db.exec("COMMIT");
    if (url_changed) {
        tab.icon_generation += 1;
        o.release(tab.icon_candidates);
        tab.icon_candidates = null;
        w.navigationIcon(tab, url);
    }
    o.release(tab.url);
    tab.url = o.retain(text);
    if (title_changed) {
        o.release(tab.title);
        tab.title = o.retain(title);
    }
    w.updateTabMetadata(tab);
    // WebKit-created pages can begin navigating without going through load().
    if (was_empty and url_changed) {
        if (tab == w.selected()) {
            if (w.palette_embedded) w.dismissPalette();
            native_ui.remove(w.native_page);
            w.native_page = null;
            w.layout();
        }
        try w.attach();
    }
}
fn pageState(web: Id) Engine.State {
    const found = forWeb(web) orelse return .{};
    return if (found.tab.page) |page_| page_.state() else .{};
}
fn pageEvent(_: ?*anyopaque, page_: Engine.Page, event: Engine.Event) void {
    const web: Id = @ptrCast(page_.nativeView());
    const found = forWeb(web) orelse return;
    switch (event) {
        .changed => {
            updateMetadata(found.window, found.tab) catch |e| report(e);
            found.window.updateTabMetadata(found.tab);
        },
        .navigation_started => navigationStarted(found.window, found.tab),
        .navigation_finished => navigationFinished(found.window, found.tab),
        .fullscreen_changed => {
            updateMetadata(found.window, found.tab) catch |e| report(e);
            if (!page_.state().fullscreen) found.window.attach() catch |e| report(e);
        },
        .close_requested => webClosed(null, o.sel("engineEvent:"), web),
        .open_url => |request| {
            const url = a.url(request.url) orelse return;
            if (request.new_window) {
                _ = found.window.childWindow(url, true) catch |e| {
                    report(e);
                    return;
                };
            } else {
                _ = found.window.addLinkTab(found.tab.id, url, request.activate) catch |e| {
                    report(e);
                    return;
                };
                found.window.sync() catch |e| report(e);
            }
        },
    }
}
fn engineFindDone(context: ?*anyopaque, result: Engine.Error!bool) void {
    findDone(context, result catch false);
}
fn iconJSON(context: ?*anyopaque, result: Engine.Error![]const u8) void {
    const bytes = result catch {
        iconAddresses(context, null, null);
        return;
    };
    const data = send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ bytes.ptr, bytes.len });
    const parsed = send(o.cls("NSJSONSerialization"), "JSONObjectWithData:options:error:", Id, .{ data, @as(usize, 0), @as(?*Id, null) });
    iconAddresses(context, parsed, null);
}
fn decidePolicy(_: Id, _: o.Sel, web: Id, action: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        broder_policy(handler, 0);
        return;
    };
    const url = send(send(action, "request", Id, .{}), "URL", Id, .{});
    const flags = send(action, "modifierFlags", usize, .{});
    const type_ = send(action, "navigationType", isize, .{});
    if (type_ == 0 and flags & command != 0) {
        if (flags & option != 0) {
            _ = found.window.childWindow(url, true) catch |e| {
                report(e);
            };
        } else {
            _ = found.window.addLinkTab(found.tab.id, url, flags & shift != 0) catch |e| {
                report(e);
            };
            found.window.sync() catch |e| report(e);
        }
        broder_policy(handler, 0);
        return;
    }
    const scheme = o.text(send(url, "scheme", Id, .{}));
    const allowed = std.mem.eql(u8, scheme, "https") or std.mem.eql(u8, scheme, "http") or std.mem.eql(u8, scheme, "file") or std.mem.eql(u8, scheme, "about") or std.mem.eql(u8, scheme, "data") or std.mem.eql(u8, scheme, "blob");
    broder_policy(handler, if (!allowed) 0 else if (send(action, "shouldPerformDownload", bool, .{})) 2 else 3);
}
fn createWeb(_: Id, _: o.Sel, web: Id, configuration: Id, action: Id, _: Id) callconv(.c) Id {
    const found = forWeb(web) orelse return null;
    const id = found.window.addLinkTab(found.tab.id, null, false) catch |e| {
        report(e);
        return null;
    };
    found.window.sync() catch |e| {
        report(e);
        return null;
    };
    for (found.window.tabs.items) |tab| if (eq(tab.id, id)) {
        found.window.createWebView(tab, configuration) catch |e| {
            report(e);
            return null;
        };
        // WebKit starts this request after the delegate returns. Use its known
        // destination now so target=_blank tabs never begin with a cached globe.
        const destination = send(send(action, "request", Id, .{}), "URL", Id, .{});
        if (destination != null) found.window.navigationIcon(tab, destination);
        found.window.updateTabMetadata(tab);
        found.window.attach() catch |e| report(e);
        return tab.web;
    };
    return null;
}
fn webClosed(_: Id, _: o.Sel, web: Id) callconv(.c) void {
    const found = forWeb(web) orelse return;
    const w = found.window;
    if (w.tabs.items.len == 1) {
        send(w.native, "performClose:", void, .{@as(Id, null)});
        return;
    }
    w.store.close(found.tab.id) catch |e| {
        report(e);
        return;
    };
    w.sync() catch |e| report(e);
}
fn alert(_: Id, _: o.Sel, web: Id, message: Id, _: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        broder_alert_done(handler);
        return;
    };
    found.window.showDialog(found.tab, message, null, handler, null, .alert);
}
fn confirm(_: Id, _: o.Sel, web: Id, message: Id, _: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        broder_confirm_done(handler, false);
        return;
    };
    found.window.showDialog(found.tab, message, null, handler, null, .confirm);
}
fn prompt(_: Id, _: o.Sel, web: Id, message: Id, default_text: Id, _: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        broder_prompt_done(handler, null);
        return;
    };
    found.window.showDialog(found.tab, message, default_text, handler, null, .prompt);
}
fn openPanel(_: Id, _: o.Sel, web: Id, parameters: Id, _: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        broder_open_panel_done(handler, null);
        return;
    };
    const w = found.window;
    if (w.selected() != found.tab or w.overlay != null) {
        broder_open_panel_done(handler, null);
        return;
    }
    w.cancelFilePanel();
    const panel = send(o.cls("NSOpenPanel"), "openPanel", Id, .{});
    const directories = send(parameters, "allowsDirectories", bool, .{});
    send(panel, "setCanChooseFiles:", void, .{!directories});
    send(panel, "setCanChooseDirectories:", void, .{directories});
    send(panel, "setAllowsMultipleSelection:", void, .{send(parameters, "allowsMultipleSelection", bool, .{})});
    send(panel, "setCanCreateDirectories:", void, .{false});
    send(panel, "setTreatsFilePackagesAsDirectories:", void, .{directories});
    file_types.configure(panel, parameters, directories);
    const session = broder_open_panel_create(panel, handler, w, filePanelFinished);
    w.file_panel = .{ .tab = found.tab, .session = session };
    broder_open_panel_begin(session, w.native);
}
fn filePanelFinished(context: ?*anyopaque, session: Id) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(context.?));
    if (w.file_panel) |panel| if (panel.session == session) {
        w.file_panel = null;
        o.release(session);
    };
}
fn attachmentExpired(_: Id, _: o.Sel, timer: Id) callconv(.c) void {
    const w = forNative(send(timer, "userInfo", Id, .{})) orelse return;
    if (w.attachment_timer != timer) return;
    w.cancelAttachmentExpiry();
    w.attach() catch |e| report(e);
}
fn activated(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    w.attach() catch |e| report(e);
}
fn resized(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    w.layout();
    w.store.db.execute("UPDATE windows SET frame=? WHERE id=?", &.{ value(NSStringFromRect(send(w.native, "frame", o.Rect, .{}))), value(w.store.window) }) catch |e| report(e);
}
fn closing(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    closeWindow(w);
}
fn closeWindow(w: *Window) void {
    if (w.closed) return;
    w.cancelFilePanel();
    w.cancelAttachmentExpiry();
    if (w.dialog != null) w.finishDialog(false);
    w.dismissPalette();
    w.dismissFind();
    send(w.native, "endEditingFor:", void, .{@as(Id, null)});
    if (w.mode == .private) {
        const editor = send(w.native, "fieldEditor:forObject:", Id, .{ false, @as(Id, null) });
        send(editor, "setString:", void, .{str("")});
    }
    w.ui_scope.cancel();
    if (w.palette_rows) |*rows| rows.deinit();
    w.palette_rows = null;
    w.closed = true;
    for (w.tabs.items) |tab| tab.deinit();
    w.tabs.clearRetainingCapacity();
    if (!terminating) {
        const saved = w.store.snapshotWindow() catch |e| blk: {
            report(e);
            break :blk false;
        };
        if (!saved) w.store.db.execute("DELETE FROM windows WHERE id=?", &.{value(w.store.window)}) catch |e| report(e);
    } else if (w.mode == .private) w.store.db.execute("DELETE FROM windows WHERE id=?", &.{value(w.store.window)}) catch |e| report(e);
    native_ui.clear(w.content);
    w.native_page = null;
    w.clearDownloadProgress();
    w.download_progress.deinit(alloc);
    w.releaseStorage();
}
fn shouldTerminate(_: Id, _: o.Sel, _: Id) callconv(.c) usize {
    terminating = true;
    return 1;
}
fn reopened(_: Id, _: o.Sel, _: Id, _: bool) callconv(.c) bool {
    if (active() == null) {
        _ = makeWindow(null, null) catch |e| {
            report(e);
        };
    }
    if (active()) |w| presentWindow(w.native);
    return true;
}
fn openURLs(_: Id, _: o.Sel, _: Id, urls: Id) callconv(.c) void {
    for (0..send(urls, "count", usize, .{})) |i| {
        const url = send(urls, "objectAtIndex:", Id, .{i});
        pending_urls.append(alloc, url) catch |e| {
            report(e);
            continue;
        };
        _ = o.retain(url);
    }
    if (ready) deliverURLs() catch |e| report(e);
}
fn deliverURLs() !void {
    if (pending_urls.items.len == 0) return;
    const w = active() orelse try makeWindow(null, null);
    while (pending_urls.items.len > 0) {
        _ = try w.store.add(.web, pending_urls.items[0], true);
        o.release(pending_urls.orderedRemove(0));
    }
    w.dismissPalette();
    try w.sync();
    presentWindow(w.native);
}
fn browserEngine() Engine {
    webkit_backend.delegate = delegate;
    webkit_backend.blocker = if (blocker) |*b| b else null;
    webkit_backend.user_agent = userAgent();
    return chosen_engine orelse webkit_backend.engine();
}
fn selectEngine(directory: Id) !void {
    const name = if (getenv("BRODER_ENGINE")) |value_| std.mem.span(value_) else "webkit";
    if (std.mem.eql(u8, name, "webkit")) return;
    if (!std.mem.eql(u8, name, "ladybird")) return error.UnknownBrowserEngine;
    const library = getenv("BRODER_LADYBIRD_LIBRARY") orelse return error.LadybirdLibraryNotConfigured;
    const runtime = getenv("BRODER_LADYBIRD_EXECUTABLE") orelse return error.LadybirdRuntimeNotConfigured;
    const profile = send(directory, "stringByAppendingPathComponent:", Id, .{str("Ladybird")});
    const profile_z = try alloc.dupeSentinel(u8, o.text(profile), 0);
    defer alloc.free(profile_z);
    ladybird_backend = try Ladybird.init(std.mem.span(library), std.mem.span(runtime), profile_z);
    chosen_engine = ladybird_backend.?.engine();
}
fn profileDirectory() Id {
    return if (getenv("BRODER_PROFILE_DIRECTORY")) |path| str(std.mem.span(path)) else send(str("~/Library/Application Support/Broder"), "stringByExpandingTildeInPath", Id, .{});
}
fn noop(_: Id, _: o.Sel, _: Id) callconv(.c) void {}
fn started(_: Id, _: o.Sel, _: Id) callconv(.c) void {
    start() catch |e| {
        report(e);
        const alert_ = o.new("NSAlert");
        defer o.release(alert_);
        send(alert_, "setMessageText:", void, .{str("Broder could not start")});
        send(alert_, "setInformativeText:", void, .{str(@errorName(e))});
        _ = send(alert_, "runModal", isize, .{});
        send(application, "terminate:", void, .{@as(Id, null)});
    };
}
fn start() !void {
    const directory = profileDirectory();
    const manager = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    var error_: Id = null;
    const permissions = send(o.cls("NSNumber"), "numberWithUnsignedLongLong:", Id, .{@as(u64, 0o700)});
    const attributes = send(o.cls("NSDictionary"), "dictionaryWithObject:forKey:", Id, .{ permissions, str("NSFilePosixPermissions") });
    if (!send(manager, "createDirectoryAtPath:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, attributes, &error_ })) return error.ProfileDirectory;
    const path = send(directory, "stringByAppendingPathComponent:", Id, .{str("Broder.sqlite")});
    const z = std.mem.span(send(path, "UTF8String", [*:0]const u8, .{}));
    database = try sql.Database.open(z);
    try selectEngine(directory);
    installMenu();
    const db = database.?;
    blocker = .{ .db = db, .changed = blockerChanged };
    try blocker.?.restore();
    download_manager = .{ .db = db, .delegate = delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    try download_manager.?.restore();
    const rows = try db.query("SELECT id FROM windows ORDER BY position", &.{});
    defer rows.deinit();
    while (try rows.next()) {
        _ = try makeWindow(str(rows.text(0)), null);
    }
    if (windows.items.len == 0) {
        _ = try makeWindow(null, null);
    }
    const active_id = try db.setting("active_window");
    for (windows.items) |w| if (eq(w.store.window, active_id)) {
        presentWindow(w.native);
    };
    const arguments = send(send(o.cls("NSProcessInfo"), "processInfo", Id, .{}), "arguments", Id, .{});
    for (1..send(arguments, "count", usize, .{})) |i| {
        const text = o.text(send(arguments, "objectAtIndex:", Id, .{i}));
        if (std.mem.startsWith(u8, text, "-")) continue;
        if (a.resolve(text)) |url| {
            try pending_urls.append(alloc, url);
            _ = o.retain(url);
        }
    }
    ready = true;
    try deliverURLs();
    if (!hiddenTests()) send(application, "activateIgnoringOtherApps:", void, .{true});
}
pub fn register() void {
    ui.register();
    @import("tab_drag.zig").register();
    @import("tab_hover.zig").register();
    const view = o.cls("BroderView");
    const root = o.objc_allocateClassPair(view, "BroderRoot", 0);
    o.method(root, "resizeSubviewsWithOldSize:", &rootResize, "v@:{CGSize=dd}");
    o.objc_registerClassPair(root);
    const overlay = o.objc_allocateClassPair(view, "BroderOverlay", 0);
    o.method(overlay, "mouseDown:", &overlayDown, "v@:@");
    o.objc_registerClassPair(overlay);
    const window = o.objc_allocateClassPair(o.cls("NSWindow"), "BroderWindow", 0);
    o.method(window, "sendEvent:", &windowEvent, "v@:@");
    o.method(window, "performKeyEquivalent:", &keyEquivalent, "B@:@");
    o.method(window, "keyDown:", &windowKeyDown, "v@:@");
    o.method(window, "goBack:", &windowBack, "v@:@");
    o.method(window, "goForward:", &windowForward, "v@:@");
    o.method(window, "swipeWithEvent:", &swipe, "v@:@");
    o.objc_registerClassPair(window);
    const web = o.objc_allocateClassPair(o.cls("WKWebView"), "BroderWebView", 0);
    o.objc_registerClassPair(web);
    const d = o.objc_allocateClassPair(o.cls("NSObject"), "BroderDelegate", 0);
    o.method(d, "windowDidBecomeKey:", &activated, "v@:@");
    o.method(d, "application:openURLs:", &openURLs, "v@:@@");
    o.method(d, "_webView:getContextMenuFromProposedMenu:forElement:userInfo:completionHandler:", &contextMenu, "v@:@@@@@?");
    o.method(d, "_webView:contextMenuDidCreateDownload:", &contextMenuDownload, "v@:@@");
    o.method(d, "_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:", &saveWebData, "v@:@@@@@");
    o.method(d, "_webView:dragDestinationActionMaskForDraggingInfo:", &webDragActions, "Q@:@@");
    o.method(d, "webViewDidClose:", &webClosed, "v@:@");
    o.method(d, "_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:", &locationRequest, "v@:@@@@?");
    o.method(d, "webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:", &locationRequest, "v@:@@@@?");
    o.method(d, "_webView:queryPermission:forOrigin:completionHandler:", &queryPermission, "v@:@@@@?");
    o.method(d, "openLinkTab:", &openLinkTab, "v@:@");
    o.method(d, "openLinkWindow:", &openLinkWindow, "v@:@");
    o.method(d, "presentWindowAfterTracking:", &presentWindowAfterTracking, "v@:@");
    o.method(d, "copyMediaURL:", &copyMediaURL, "v@:@");
    o.method(d, "inspector:openURLExternally:", &inspectorOpenURL, "v@:@@");
    o.method(d, "contextBack:", &contextBack, "v@:@");
    o.method(d, "contextForward:", &contextForward, "v@:@");
    o.method(d, "validateMenuItem:", &validateMenuItem, "B@:@");
    inline for (.{
        .{ "applicationDidFinishLaunching:", &started, "v@:@" },                                                                    .{ "applicationShouldTerminate:", &shouldTerminate, "Q@:@" },                                              .{ "applicationShouldHandleReopen:hasVisibleWindows:", &reopened, "B@:@B" },
        .{ "action:", &actionCallback, "v@:@" },                                                                                    .{ "selectNumber:", &numberCallback, "v@:@" },                                                             .{ "noop:", &noop, "v@:@" },
        .{ "closeTabItem:", &closeItem, "v@:@" },                                                                                   .{ "closeOthersItem:", &closeOthersItem, "v@:@" },                                                         .{ "copyTabItem:", &copyItem, "v@:@" },
        .{ "moveTabItem:", &moveItem, "v@:@" },                                                                                     .{ "windowDidResize:", &resized, "v@:@" },                                                                 .{ "windowDidMove:", &resized, "v@:@" },
        .{ "windowWillClose:", &closing, "v@:@" },                                                                                  .{ "attachmentExpired:", &attachmentExpired, "v@:@" },                                                     .{ "webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:", &mediaRequest, "v@:@@@Q@?" },
        .{ "webView:decidePolicyForNavigationResponse:decisionHandler:", &responsePolicy, "v@:@@@?" },                              .{ "webView:navigationAction:didBecomeDownload:", &becameDownload, "v@:@@@" },                             .{ "webView:navigationResponse:didBecomeDownload:", &becameDownload, "v@:@@@" },
        .{ "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:", &downloadDestination, "v@:@@@@?" },      .{ "downloadDidFinish:", &downloadFinished, "v@:@" },                                                      .{ "download:didFailWithError:resumeData:", &downloadFailed, "v@:@@@" },
        .{ "webView:didStartProvisionalNavigation:", &didStart, "v@:@@" },                                                          .{ "webView:didFinishNavigation:", &didFinish, "v@:@@" },                                                  .{ "webView:decidePolicyForNavigationAction:decisionHandler:", &decidePolicy, "v@:@@@?" },
        .{ "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:", &createWeb, "@@:@@@@" },                   .{ "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:", &alert, "v@:@@@@?" }, .{ "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:", &confirm, "v@:@@@@?" },
        .{ "webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:", &prompt, "v@:@@@@@?" }, .{ "webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:", &openPanel, "v@:@@@@@?" },
    }) |entry| o.method(d, entry[0], entry[1], entry[2]);
    o.objc_registerClassPair(d);
}
pub fn run() void {
    register();
    application = send(o.cls("NSApplication"), "sharedApplication", Id, .{});
    delegate = o.new("BroderDelegate");
    defer o.release(delegate);
    send(application, "setDelegate:", void, .{delegate});
    _ = send(application, "setActivationPolicy:", bool, .{@as(isize, 0)});
    send(application, "run", void, .{});
}

fn prepareTestApplication() !void {
    if (o.objc_getClass("BroderDelegate") == null) register();
    application = send(o.cls("NSApplication"), "sharedApplication", Id, .{});
    broder_test_prepare(o.cls("BroderWindow"), hiddenTests());
    delegate = o.new("BroderDelegate");
    installMenu();
    database = try sql.Database.open(":memory:");
}
fn finishTestApplication() void {
    send(o.cls("NSObject"), "cancelPreviousPerformRequestsWithTarget:", void, .{delegate});
    icon_cache.deinit();
    terminating = true;
    for (windows.items) |w| closeWindow(w);
    for (windows.items) |w| {
        w.ui_scope.cancel();
        if (w.palette_rows) |*rows| rows.deinit();
        w.palette_rows = null;
        send(w.native, "setDelegate:", void, .{@as(Id, null)});
        send(w.native, "close", void, .{});
        for (w.results.items) |r| r.deinit();
        w.results.deinit(alloc);
        w.tabs.deinit(alloc);
        w.store.deinit();
        o.release(w.rendered_tab);
        w.ui_scope.deinit();
        o.release(w.native);
        alloc.destroy(w);
    }
    windows.deinit(alloc);
    windows = .empty;
    terminating = false;
    database.?.deinit();
    database = null;
    send(application, "setMainMenu:", void, .{@as(Id, null)});
    o.release(delegate);
    delegate = null;
}

test "AppKit window palette and live WebKit tab identity" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    try std.testing.expect(broder_test_desktop_isolated());
    if (getenv("BRODER_PALETTE_BENCHMARK") != null) {
        try benchmarkPalette(w);
        try std.testing.expect(broder_test_desktop_isolated());
        return;
    }
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    try std.testing.expect(w.input != null);
    try std.testing.expectEqual(native_ui.bounds(w.root), native_ui.bounds(w.backdrop));
    try std.testing.expectEqual(@as(f64, 750), native_ui.bounds(w.surface).size.width);
    try std.testing.expect(w.palette_embedded and w.overlay == null);
    try std.testing.expect(w.selected().?.web == null and w.selected().?.page == null);
    // The caret fixture supplies its own address without starting navigation.
    try w.ensureWebView(w.selected().?);
    const original = w.selected().?.web;
    w.dismissPalette();
    try testLongPaletteAddress(w);
    try w.presentPalette(false);
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    ui.native.textField(w.input).setText("example.test");
    try w.search();
    try std.testing.expect(eqText(w.results.items[0].action, "navigate"));
    try std.testing.expectEqualStrings("Open", w.palette_actions.?.primary_label.text());
    // Row identities and the active field editor survive live filtering.
    const palette_input = w.input;
    const editor = send(w.input, "currentEditor", Id, .{});
    try std.testing.expect(editor != null);
    const row = w.palette_rows.?.rows[0].button;
    const footer = w.footer;
    const primary_button = w.palette_actions.?.primary;
    const capsule = w.palette_actions.?.capsule;
    ui.native.textField(w.input).setText("no-such-result");
    try w.search();
    try std.testing.expect(w.input == palette_input and w.footer == footer);
    try std.testing.expectEqual(row, w.palette_rows.?.rows[0].button);
    try std.testing.expect(send(w.input, "currentEditor", Id, .{}) == editor);
    try std.testing.expectEqualStrings("Search Web", w.palette_actions.?.primary_label.text());
    try std.testing.expectEqual(primary_button, w.palette_actions.?.primary);
    try std.testing.expectEqual(capsule, w.palette_actions.?.capsule);
    ui.native.textField(w.input).selectAll();
    try std.testing.expect(broder_test_key(w.native, "x", 0, 7));
    try std.testing.expectEqualStrings("x", ui.native.textField(w.input).text());
    // Text editing must notify the real delegate and filter without calling search here.
    try std.testing.expectEqualStrings("Search for “x”", o.text(w.results.items[w.results.items.len - 1].title));
    try std.testing.expect(send(w.input, "currentEditor", Id, .{}) == editor);
    // Real editing updates both the destination and its visible action.
    for ([_][3][]const u8{
        .{ "immiseration.", "Search for “immiseration.”", "Search Web" },
        .{ "duckduckgo.com", "Go to duckduckgo.com", "Open" },
        .{ "? settings", "Search for “settings”", "Search Web" },
    }) |c| {
        ui.native.textField(w.input).selectAll();
        try testTypeText(w, c[0]);
        try std.testing.expectEqualStrings(c[0], ui.native.textField(w.input).text());
        try std.testing.expectEqualStrings(c[1], o.text(w.results.items[0].title));
        try std.testing.expectEqualStrings(c[2], w.palette_actions.?.primary_label.text());
        try std.testing.expectEqual(@as(usize, 0), w.selection);
        try std.testing.expectEqualStrings(a.absolute(a.resolve(c[0])), o.text(w.results.items[0].address));
    }
    const icon_bytes = @embedFile("fixtures/favicon.png");
    broder_test_icons_start(send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ icon_bytes.ptr, icon_bytes.len }));
    defer broder_test_icons_stop();
    icon_cache.fetch = broder_test_icon_fetch;
    defer {
        icon_cache.fetch = (favicons.Cache{}).fetch;
    }
    // Use local HTML so this test never depends on DNS or a network service.
    ui.native.textField(w.input).setText("about:blank");
    try w.search();
    // Clicking through the decorative Return keycap must hit its owning button.
    const primary_key = ui.native.id(w.palette_actions.?.primary_key.root);
    const key_bounds = native_ui.bounds(primary_key);
    try std.testing.expect(broder_test_click(primary_key, key_bounds.size.width / 2, key_bounds.size.height / 2, ui.native.id(w.palette_actions.?.primary), command));
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expect(w.input == null and w.selected().?.web == original);
    try w.store.close(w.tabs.items[1].id);
    try w.sync();
    try perform(w, .new_tab);
    ui.native.textField(w.input).setText("about:blank");
    try w.search();
    try testClick(ui.native.id(w.palette_actions.?.primary));
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    const moved = w.selected().?;
    _ = send(moved.web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Zig integration fixture</title><link rel=icon href=/missing.png><h1 id='fixture'>Native WebKit</h1>"), a.url("https://broder.test/fixture") });
    const deadline = model.now() + 8;
    while (!eqText(send(moved.web, "title", Id, .{}), "Zig integration fixture") and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Zig integration fixture", o.text(send(moved.web, "title", Id, .{})));
    var evaluation = Evaluation{};
    broder_evaluate(moved.web, str("document.getElementById('fixture').textContent"), &evaluation, evaluated);
    while (!evaluation.done and model.now() < deadline) pump();
    defer o.release(evaluation.result);
    try std.testing.expect(evaluation.done and !evaluation.failed);
    try std.testing.expectEqualStrings("Native WebKit", o.text(evaluation.result));
    const icon_deadline = model.now() + 8;
    while (moved.favicon == null and model.now() < icon_deadline) pump();
    try std.testing.expect(moved.favicon != null);
    try std.testing.expectEqual(@as(c_int, 2), broder_test_icon_requests()); // missing declared icon + root fallback
    const tab_button = moved.cell.?.button;
    const other_button = w.tabs.items[0].cell.?.button;
    const image = moved.favicon;
    requestFavicon(moved);
    const cache_deadline = model.now() + 2;
    while (moved.icon_candidates == null and model.now() < cache_deadline) pump();
    try std.testing.expectEqual(@as(c_int, 2), broder_test_icon_requests());
    try std.testing.expect(moved.favicon == image);
    try std.testing.expectEqual(tab_button, moved.cell.?.button);
    try std.testing.expectEqual(other_button, w.tabs.items[0].cell.?.button);
    const tracker = ui.native.id(moved.cell.?.root);
    if (hiddenTests()) {
        send(tracker, "updateTrackingAreas", void, .{});
        try std.testing.expect(!send(ui.native.id(moved.cell.?.glyph), "isHidden", bool, .{}));
    }
    send(tracker, "mouseEntered:", void, .{@as(Id, null)});
    try std.testing.expect(send(ui.native.id(moved.cell.?.glyph), "isHidden", bool, .{}));
    try std.testing.expect(!send(ui.native.id(moved.cell.?.close), "isHidden", bool, .{}));
    send(tracker, "mouseExited:", void, .{@as(Id, null)});
    try std.testing.expect(!send(ui.native.id(moved.cell.?.glyph), "isHidden", bool, .{}));
    const cell_frame = moved.cell.?.root.frame();
    const hit = send(tracker, "hitTest:", Id, .{o.Point{ .x = cell_frame.origin.x + 18, .y = cell_frame.origin.y + 15 }});
    try std.testing.expect(hit == ui.native.id(moved.cell.?.close));
    send(tracker, "mouseExited:", void, .{@as(Id, null)});
    // Exercise the real window/menu route with WebKit as first responder.
    _ = send(w.native, "makeFirstResponder:", bool, .{moved.web});
    try std.testing.expect(try testShortcut(w, "l", command, 37));
    try std.testing.expect(w.input != null and !w.palette_embedded);
    w.dismissPalette();
    _ = send(w.native, "makeFirstResponder:", bool, .{moved.web});
    try std.testing.expect(try testShortcut(w, "t", command, 17));
    try std.testing.expect(w.input != null and w.palette_embedded);
    try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
    try std.testing.expect(w.web() == null);
    try std.testing.expect(try testShortcut(w, "w", command, 13));
    try std.testing.expect(w.selected() == moved);

    // A persistent close control closes its current tab after indices shift.
    _ = try w.store.add(.web, null, true);
    try w.sync();
    const closing_cell = w.selected().?.cell.?;
    // A click over the favicon/close slot must not be misreported as a tab-body click.
    try std.testing.expect(!broder_test_click(ui.native.id(closing_cell.root), 18, 15, ui.native.id(closing_cell.button), 0));
    try std.testing.expect(broder_test_click(ui.native.id(closing_cell.root), 18, 15, ui.native.id(closing_cell.close), 0));
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expectEqual(tab_button, moved.cell.?.button);
    // Close a disposable third tab, preserving the live WebKit identity fixture.
    _ = try w.store.add(.web, a.url("about:blank"), true);
    try w.sync();
    try std.testing.expect(try testShortcut(w, "w", command, 13));
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expect(w.selected() == moved);
    try moveTab(w, 1);
    const other = windows.items[1];
    try std.testing.expect(other.selected() == moved);
    try std.testing.expectEqual(@as(usize, 1), other.tabs.items.len);
    try std.testing.expect(w.selected().?.web == original);
    try perform(w, .history);
    try std.testing.expect(w.native_page != null);
    try perform(w, .settings);
    try std.testing.expect(w.selected().?.kind == .settings);
    try w.presentPalette(false);
    // Keyboard selection changes the action and URL-only hints in place.
    const action_button = w.palette_actions.?.primary;
    const action_capsule = w.palette_actions.?.capsule;
    try std.testing.expectEqualStrings("Switch to Tab", w.palette_actions.?.primary_label.text());
    try std.testing.expect(send(ui.native.id(w.palette_actions.?.complete), "isHidden", bool, .{}));
    for (w.results.items) |result| {
        const is_tab = eqText(result.action, "tab");
        try std.testing.expectEqualStrings(if (is_tab) "Switch to Tab" else if (result.address == null) "Run Command" else "Open", w.palette_actions.?.primary_label.text());
        try std.testing.expectEqual(result.address == null, send(ui.native.id(w.palette_actions.?.background), "isHidden", bool, .{}));
        try std.testing.expectEqual(result.address == null, send(ui.native.id(w.palette_actions.?.complete), "isHidden", bool, .{}));
        try std.testing.expect(broder_test_key(w.native, "\u{f701}", 0, 125));
        try std.testing.expectEqual(action_button, w.palette_actions.?.primary);
        try std.testing.expectEqual(action_capsule, w.palette_actions.?.capsule);
    }
    try std.testing.expectEqual(@as(usize, 0), w.selection);
    (ui.Scroll{ .node = v(w.results_scroll) }).scrollTo(.{});
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    w.layout();
    try std.testing.expectEqual(@as(f64, 632), native_ui.bounds(w.surface).size.width);
    try std.testing.expectEqual(@as(f64, 408), native_ui.bounds(w.surface).size.height);
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 800 }});
    w.layout();
    send(w.native, "displayIfNeeded", void, .{});
    // Save the actual native view tree, not an HTML approximation.
    if (getenv("BRODER_SNAPSHOT")) |path| {
        try snapshot(w, std.mem.span(path));
        // Capture both URL and command actions, including their shortcut keycaps.
        for ([_]bool{ true, false }) |web_tab| {
            for (w.results.items, 0..) |result, index| {
                if (if (web_tab) eqText(result.action, "tab") and result.address != null else !eqText(result.action, "tab") and result.address == null) {
                    while (w.selection != index) _ = textCommand(w, ui.native.textField(w.input), .down);
                    var filename: [2048]u8 = undefined;
                    try snapshot(w, try std.fmt.bufPrint(&filename, "{s}.{s}.png", .{ std.mem.span(path), if (web_tab) "tab" else "command" }));
                    break;
                }
            }
        }
    }
    // Native events address their owner, independently of the global active window.
    // The test runner may have no key window; exercise that fallback as well.
    try other.presentPalette(false);
    const target = if (active() == other) w else other;
    const untouched = if (target == other) w else other;
    try std.testing.expect(active() != target);
    try testClick(target.palette_escape);
    try std.testing.expect(target.input == null);
    try std.testing.expect(untouched.input != null);

    // Updating settings must preserve control identity and the scroll viewport.
    w.dismissPalette();
    blocker = .{ .db = database.?, .changed = blockerChanged };
    defer {
        blocker.?.deinit();
        blocker = null;
    }
    const controls = w.settings_controls.?;
    const page = w.native_page;
    const scroll = w.native_scroll.?;
    scroll.scrollTo(.{ .y = 300 });
    const position = scroll.position();
    try std.testing.expect(position.y > 0);
    const data = send(str("[{\"trigger\":{\"url-filter\":\"broder-fixture-ad\"},\"action\":{\"type\":\"block\"}}]"), "dataUsingEncoding:", Id, .{@as(usize, 4)});
    try blocker.?.install(data);
    try std.testing.expectEqualStrings("Preparing filters…", o.text(send(ui.native.id(controls.status), "stringValue", Id, .{})));
    const filter_deadline = model.now() + 8;
    while (blocker.?.updating and model.now() < filter_deadline) pump();
    try std.testing.expect(!blocker.?.updating and blocker.?.failure == null);
    const Cleanup = struct {
        extern "c" fn broder_remove_rules(Id) void;
    };
    defer Cleanup.broder_remove_rules(database.?.setting("adblock.identifier") catch null);
    try std.testing.expectEqualStrings("1", o.text(try database.?.setting("adblock.rule_count")));
    const summary = o.text(send(ui.native.id(controls.summary), "stringValue", Id, .{}));
    try std.testing.expect(std.mem.startsWith(u8, summary, "1 rules · Updated "));
    try std.testing.expect(summary.len > "1 rules · Updated ".len);
    try std.testing.expectEqual(position, scroll.position());
    try std.testing.expect(w.native_page == page);
    try std.testing.expectEqual(controls.checkbox, w.settings_controls.?.checkbox);
    try testClick(ui.native.id(controls.checkbox));
    try std.testing.expect(!blocker.?.enabled());
    try std.testing.expectEqual(position, scroll.position());
    try std.testing.expect(w.native_page == page);
    // Structural settings changes still rebuild, but restore the viewport.
    refreshNative(.settings);
    try std.testing.expectEqual(position, w.native_scroll.?.position());
    // LaunchServices can deliver URL events both before and after startup.
    const count_before = w.tabs.items.len;
    const incoming = send(o.cls("NSArray"), "arrayWithObject:", Id, .{a.url("about:blank")});
    send(delegate, "application:openURLs:", void, .{ application, incoming });
    try std.testing.expectEqual(@as(usize, 1), pending_urls.items.len);
    try std.testing.expectEqual(count_before, w.tabs.items.len);
    ready = true;
    defer {
        ready = false;
        for (pending_urls.items) |url| o.release(url);
        pending_urls.deinit(alloc);
        pending_urls = .empty;
    }
    try deliverURLs();
    try std.testing.expectEqual(count_before + 1, w.tabs.items.len);
    try std.testing.expectEqualStrings("about:blank", o.text(w.selected().?.url));
    send(delegate, "application:openURLs:", void, .{ application, incoming });
    try std.testing.expectEqual(count_before + 2, w.tabs.items.len);
    try testNativeNewTabs();
    try testNewWindowPalette(w);
    try testWebMenus(w);
    try testFittingTabs();
    try testTabOpening();
    try testTabLoading();
    try testTabInsertion();
    try testTabDragArtifacts();
    try testWebFileDrops();
    try testWebFilePanels();
    try testPopupClosure();
    try testPageFullscreenOwnership();
    try testMetadataObservations();
    try testTabSyncFailureCleanup();
    try testAttachmentEvents();
    try testDownloadInitiation();
    try testDownloadProgressEvents();
    try testPrivateWindows(w);
    try testTabSelectionPreviews();
    try std.testing.expect(broder_test_desktop_isolated());
}

extern "c" fn CGColorGetAlpha(Id) f64;

// Inspect the native caret without scrolling it from the test: only key events
// may move the viewport. A correct selectedRange alone misses this regression.
extern "c" fn broder_test_caret_rect(Id) o.Rect;
fn expectPaletteCaret(w: *Window, location: usize) !f64 {
    send(w.native, "displayIfNeeded", void, .{});
    const editor = send(w.input, "currentEditor", Id, .{});
    try std.testing.expect(editor != null);
    const range = send(editor, "selectedRange", o.Range, .{});
    try std.testing.expectEqual(o.Range{ .location = location, .length = 0 }, range);
    const visible = native_ui.bounds(w.input);
    // AppKit's borderless field editor extends a few points past the cell.
    const tolerance: f64 = 3;
    var caret = broder_test_caret_rect(w.input);
    const deadline = model.now() + 2;
    while ((caret.size.height <= 0 or caret.origin.x < visible.origin.x - tolerance or caret.origin.x > visible.origin.x + visible.size.width + tolerance) and model.now() < deadline) {
        pump();
        send(w.native, "displayIfNeeded", void, .{});
        caret = broder_test_caret_rect(w.input);
    }
    try std.testing.expect(caret.size.height > 0);
    try std.testing.expect(caret.origin.x >= visible.origin.x - tolerance);
    try std.testing.expect(caret.origin.x + caret.size.width <= visible.origin.x + visible.size.width + tolerance);
    try std.testing.expect(caret.origin.y >= visible.origin.y - 1);
    try std.testing.expect(caret.origin.y + caret.size.height <= visible.origin.y + visible.size.height + 1);
    return send(editor, "visibleRect", o.Rect, .{}).origin.x;
}

fn testLongPaletteAddress(w: *Window) !void {
    const tab = w.selected().?;
    const saved_url = tab.url;
    const saved_size = native_ui.bounds(w.root).size;
    // Seed the selected tab's address without DNS or asynchronous navigation.
    // Cmd+L still takes its production menu, prefill and field-editor path.
    const segment = "long-unbroken-address-segment-0123456789";
    const path = segment ++ segment ++ segment ++ segment ++ segment ++ segment ++ segment ++ segment;
    const address = "https://example.test/" ++ path ++ "?query=tail";
    tab.url = o.retain(str(address));
    defer {
        w.dismissPalette();
        o.release(tab.url);
        tab.url = saved_url;
        send(w.native, "setContentSize:", void, .{saved_size});
        w.layout();
    }
    for ([_]f64{ 1180, 680 }) |width| {
        send(w.native, "setContentSize:", void, .{o.Size{ .width = width, .height = 800 }});
        w.layout();
        try std.testing.expect(broder_test_key(w.native, "l", command, 37));
        try std.testing.expect(w.input != null and !w.palette_embedded);
        try std.testing.expectEqualStrings(address, ui.native.textField(w.input).text());
        const input = w.input;
        const editor = send(input, "currentEditor", Id, .{});
        try std.testing.expectEqual(o.Range{ .location = 0, .length = address.len }, send(editor, "selectedRange", o.Range, .{}));
        // Cmd+Right collapses the initial select-all to the URL's end.
        try std.testing.expect(broder_test_key(w.native, "\u{f703}", command, 124));
        const end_scroll = try expectPaletteCaret(w, address.len);
        try std.testing.expect(end_scroll > 0);
        try std.testing.expect(broder_test_key(w.native, "Z", 0, 6));
        _ = try expectPaletteCaret(w, address.len + 1);
        try std.testing.expectEqualStrings(address ++ "Z", ui.native.textField(w.input).text());
        try std.testing.expect(broder_test_key(w.native, "\u{7f}", 0, 51));
        _ = try expectPaletteCaret(w, address.len);
        try std.testing.expectEqualStrings(address, ui.native.textField(w.input).text());
        // Walk across several viewport widths in both directions. Checking each
        // step catches a stale viewport even when endpoint shortcuts work.
        var location: usize = address.len;
        while (location > 0) {
            try std.testing.expect(broder_test_key(w.native, "\u{f702}", 0, 123));
            location -= 1;
            _ = try expectPaletteCaret(w, location);
        }
        const start_scroll = try expectPaletteCaret(w, 0);
        try std.testing.expect(start_scroll < end_scroll);
        while (location < address.len) {
            try std.testing.expect(broder_test_key(w.native, "\u{f703}", 0, 124));
            location += 1;
            _ = try expectPaletteCaret(w, location);
        }
        try std.testing.expect(broder_test_key(w.native, "\u{f702}", command, 123));
        _ = try expectPaletteCaret(w, 0);
        try std.testing.expect(broder_test_key(w.native, "Q", 0, 12));
        _ = try expectPaletteCaret(w, 1);
        try std.testing.expectEqualStrings("Q" ++ address, ui.native.textField(w.input).text());
        try std.testing.expect(w.input == input and send(input, "currentEditor", Id, .{}) == editor);
        w.dismissPalette();
    }
    try std.testing.expect(broder_test_desktop_isolated());
}

fn testTypeText(w: *Window, text: []const u8) !void {
    for (text) |letter| {
        const character = [_:0]u8{letter};
        try std.testing.expect(broder_test_key(w.native, &character, 0, 0));
    }
}

fn testPaletteGutter(w: *Window) !void {
    send(w.results_scroll, "tile", void, .{});
    const scroller = send(w.results_scroll, "verticalScroller", Id, .{});
    const track = send(w.results_scroll, "convertRect:fromView:", o.Rect, .{ native_ui.bounds(scroller), scroller });
    try std.testing.expect(track.size.width > 0);
    const rows = &w.palette_rows.?;
    for (rows.rows[0..rows.count]) |row| {
        const button = ui.native.id(row.button);
        const frame = send(w.results_scroll, "convertRect:fromView:", o.Rect, .{ native_ui.bounds(button), button });
        try std.testing.expect(frame.origin.x + frame.size.width + 2 <= track.origin.x);
    }
}

fn testNativeNewTabs() !void {
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        try std.testing.expect(w.palette_embedded and w.overlay == null);
        try std.testing.expect(w.web() == null and w.selected().?.page == null);
        try std.testing.expect(send(w.surface, "superview", Id, .{}) == w.native_page);
        const first = w.selected().?;
        try std.testing.expect(try testShortcut(w, "t", command, 17));
        try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
        try std.testing.expect(w.selected() != first and w.web() == null);
        try testClick(ui.native.id(w.new_tab_button.?));
        try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
        try std.testing.expectEqual(@as(usize, 3), try w.store.count());
        const empty = w.selected().?;
        const button = empty.cell.?.button;
        for (w.tabs.items) |tab| try std.testing.expect(tab.web == null and tab.page == null);
        try testTypeText(w, "draft");
        try std.testing.expectEqualStrings("draft", o.text(empty.draft));
        try std.testing.expect(try testShortcut(w, "\t", control | shift, 48));
        try std.testing.expect(w.selected() != empty and w.palette_embedded);
        try std.testing.expect(try testShortcut(w, "\t", control, 48));
        try std.testing.expect(w.selected() == empty and w.palette_embedded);
        try std.testing.expectEqualStrings("draft", ui.native.textField(w.input).text());
        const input = w.input;
        try std.testing.expect(broder_test_key(w.native, "\x1b", 0, 53));
        try std.testing.expect(w.input == input and w.palette_embedded and w.web() == null);
        try std.testing.expectEqualStrings("", ui.native.textField(w.input).text());
        try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
        if (getenv("BRODER_SNAPSHOT")) |path| {
            var filename: [2048]u8 = undefined;
            try snapshot(w, try std.fmt.bufPrint(&filename, "{s}.{s}-new-tab.png", .{ std.mem.span(path), @tagName(mode) }));
        }
        // Embed at the same root coordinates as the modal palette at both sizes.
        var embedded_frames: [2]o.Rect = undefined;
        for ([_]o.Size{ .{ .width = 1180, .height = 800 }, .{ .width = 680, .height = 480 } }, 0..) |size, i| {
            send(w.native, "setContentSize:", void, .{size});
            w.layout();
            try testPaletteGutter(w);
            embedded_frames[i] = send(w.root, "convertRect:fromView:", o.Rect, .{ native_ui.bounds(w.surface), w.surface });
        }
        try testTypeText(w, "about:blank");
        try std.testing.expect(broder_test_key(w.native, "\r", 0, 36));
        try std.testing.expect(w.selected() == empty);
        try std.testing.expectEqual(button, empty.cell.?.button);
        try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
        try std.testing.expect(empty.web != null and empty.page != null);
        try std.testing.expectEqualStrings("about:blank", o.text(empty.url));
        try std.testing.expect(w.input == null and w.native_page == null and !w.palette_embedded);
        const web = empty.web;
        try w.presentPalette(true);
        try std.testing.expect(w.overlay != null);
        ui.native.textField(w.input).setText("");
        try w.search(); // Keep enough results to exercise a visible scrollbar at both sizes.
        for ([_]o.Size{ .{ .width = 1180, .height = 800 }, .{ .width = 680, .height = 480 } }, 0..) |size, i| {
            send(w.native, "setContentSize:", void, .{size});
            w.layout();
            try testPaletteGutter(w);
            const frame = send(w.root, "convertRect:fromView:", o.Rect, .{ native_ui.bounds(w.surface), w.surface });
            try std.testing.expectEqual(embedded_frames[i], frame);
        }
        try std.testing.expect(broder_test_key(w.native, "\x1b", 0, 53));
        try std.testing.expect(w.input == null and empty.web == web);
        try perform(w, .new_tab);
        try testTypeText(w, "move this draft");
        const native_tab = w.selected().?;
        try moveTab(w, w.tabs.items.len - 1);
        const moved = windows.items[windows.items.len - 1];
        defer closeWindow(moved);
        try std.testing.expect(moved.selected() == native_tab and moved.web() == null);
        try std.testing.expect(moved.palette_embedded and moved.overlay == null);
        try std.testing.expectEqualStrings("move this draft", ui.native.textField(moved.input).text());
        // Switching to a result in another window must leave this native page intact.
        try perform(w, .new_tab);
        const source_input = w.input;
        const source_tab = w.selected();
        const target_index = for (w.results.items, 0..) |result, i| {
            if (eq(result.tab, native_tab.id)) break i;
        } else return error.MissingMovedTabResult;
        w.selection = target_index;
        try w.activateResult(0);
        try std.testing.expect(w.input == source_input and w.palette_embedded and w.selected() == source_tab);
        try std.testing.expect(moved.selected() == native_tab and moved.palette_embedded);
    }
}

fn testNewWindowPalette(parent: *Window) !void {
    const parent_count = parent.tabs.items.len;
    const parent_tab = parent.selected();
    for ([_]enum { startup, new_window }{ .startup, .new_window }) |creation| {
        for ([_]bool{ true, false }) |use_return| {
            const window_count = windows.items.len;
            if (creation == .startup) {
                // The fresh-start path uses this same window constructor.
                _ = try makeWindow(null, null);
            } else {
                // Cmd+N follows the actual window/menu action, without desktop input.
                try std.testing.expect(broder_test_key(parent.native, "n", command, 45));
            }
            try std.testing.expectEqual(window_count + 1, windows.items.len);
            const created = windows.items[windows.items.len - 1];
            defer if (!created.closed) send(created.native, "performClose:", void, .{@as(Id, null)});
            try std.testing.expect(created != parent and created.input != null);
            try std.testing.expectEqual(@as(usize, 1), created.tabs.items.len);
            const empty = created.selected().?;
            try std.testing.expect(empty.web == null and empty.page == null);
            try std.testing.expect(created.palette_embedded and created.overlay == null);
            const cell = ui.native.id(empty.cell.?.root);
            try std.testing.expect(empty.kind == .web and o.text(empty.url).len == 0);
            const address = "about:blank";
            // Real field-editor typing must filter through the native delegate;
            // neither search() nor activateResult() is called directly by this test.
            for (address) |letter| {
                const character = [_:0]u8{letter};
                try std.testing.expect(broder_test_key(created.native, &character, 0, 0));
            }
            try std.testing.expectEqualStrings(address, ui.native.textField(created.input).text());
            try std.testing.expect(eqText(created.results.items[0].action, "navigate"));
            try std.testing.expectEqualStrings("Open", created.palette_actions.?.primary_label.text());
            if (use_return) {
                try std.testing.expect(broder_test_key(created.native, "\r", 0, 36));
            } else {
                try testClick(ui.native.id(created.palette_actions.?.primary));
            }
            try std.testing.expectEqual(@as(usize, 1), created.tabs.items.len);
            try std.testing.expectEqual(@as(usize, 1), try created.store.count());
            try std.testing.expect(created.input == null and !created.store.palette);
            try std.testing.expect(created.selected() == empty and empty.web != null);
            try std.testing.expectEqual(cell, ui.native.id(empty.cell.?.root));
            try std.testing.expectEqualStrings(address, o.text(empty.url));
            try std.testing.expect(eq(try created.store.selected(), empty.id));
            const web = empty.web;
            const deadline = model.now() + 8;
            while (!eqText(send(send(web, "URL", Id, .{}), "absoluteString", Id, .{}), address) and model.now() < deadline) pump();
            try std.testing.expectEqualStrings(address, a.absolute(send(web, "URL", Id, .{})));
            try std.testing.expectEqual(parent_count, parent.tabs.items.len);
            try std.testing.expect(parent.selected() == parent_tab);
            try std.testing.expect(broder_test_desktop_isolated());
        }
    }
}

fn expectFittingTabs(w: *Window) !void {
    const width = native_ui.bounds(w.strip).size.width;
    try std.testing.expect(!send(w.strip, "isKindOfClass:", bool, .{o.cls("NSScrollView")}));
    try std.testing.expectEqual(width, native_ui.bounds(w.strip_doc).size.width);
    const tab_width = w.tabs.items[0].cell.?.root.frame().size.width;
    try std.testing.expect(tab_width > 0 and tab_width <= 234);
    var previous_right: f64 = 0;
    for (w.tabs.items, 0..) |tab, i| {
        const cell = tab.cell.?;
        const frame = cell.root.frame();
        try std.testing.expectApproxEqAbs(tab_width, frame.size.width, 0.000001);
        try std.testing.expect(frame.origin.x >= previous_right);
        try std.testing.expect(frame.origin.x + frame.size.width <= width);
        try std.testing.expectEqual(w.strip_tabs, send(ui.native.id(cell.root), "superview", Id, .{}));
        try std.testing.expectEqual(@as(isize, @intCast(i)), cell.button.tag());
        try std.testing.expectEqual(tab_width < 56, send(ui.native.id(cell.title), "isHidden", bool, .{}));
        try std.testing.expectApproxEqAbs(tab_width, cell.button.view().frame().size.width, 0.000001);
        try std.testing.expect(cell.title.view().frame().size.width >= 0);
        try std.testing.expect(send(send(ui.native.id(cell.root), "layer", Id, .{}), "mask", Id, .{}) == null);
        previous_right = frame.origin.x + frame.size.width;
    }
    const button = w.new_tab_button.?.view().frame();
    try std.testing.expect(button.origin.x > previous_right and button.origin.x + button.size.width <= width);
}

fn tabSnapshot(w: *Window, appearance: []const u8, name: []const u8) !void {
    const directory = getenv("BRODER_TAB_SNAPSHOTS") orelse return;
    var filename: [4096]u8 = undefined;
    const path = try std.fmt.bufPrint(&filename, "{s}/{s}-{s}.png", .{ std.mem.span(directory), appearance, name });
    try snapshotRegion(w.root, o.rect(0, 0, native_ui.bounds(w.root).size.width, 112), path);
}

extern "c" fn broder_test_tab_snapshot(Id, [*:0]const u8) bool;

fn tabGolden(w: *Window, appearance: []const u8, name: []const u8) !void {
    try tabGoldenView(w.root, appearance, name);
}

fn tabGoldenView(view: Id, appearance: []const u8, name: []const u8) !void {
    var filename: [256]u8 = undefined;
    const path = try std.fmt.bufPrint(&filename, "{s}-{s}.png\x00", .{ appearance, name });
    try std.testing.expect(broder_test_tab_snapshot(view, @ptrCast(path.ptr)));
}

extern "c" fn broder_test_layer_point_alpha(Id, f64, f64) f64;
extern "c" fn broder_test_favicon_pixels(Id, Id, f64) bool;

fn expectFaviconCenter(cell: tab_cell.Cell) !void {
    const position = send(cell.icon, "position", o.Point, .{});
    const center = o.Point{ .x = tab_cell.glyph_size / 2, .y = tab_cell.glyph_size / 2 };
    try std.testing.expectEqual(center, position);
    try std.testing.expectEqual(o.Point{ .x = 0.5, .y = 0.5 }, send(cell.icon, "anchorPoint", o.Point, .{}));
    try std.testing.expectEqual(tab_cell.icon_size, native_ui.bounds(cell.icon).size.width);
    const scale = send(send(cell.icon, "valueForKeyPath:", Id, .{str("transform.scale")}), "doubleValue", f64, .{});
    try std.testing.expectApproxEqAbs(@as(f64, if (cell.loading) tab_cell.loading_scale else 1), scale, 0.000001);
    const circle = send(cell.loading_ring, "frame", o.Rect, .{});
    try std.testing.expectEqual(center, o.Point{ .x = circle.origin.x + circle.size.width / 2, .y = circle.origin.y + circle.size.height / 2 });
    try std.testing.expectEqual(cell.icon_clip, send(cell.icon, "mask", Id, .{}));
    try std.testing.expectEqual(@as(f64, 1), broder_test_layer_point_alpha(cell.icon_clip, 8, 8));
    if (cell.loading) {
        // 12-point square corners are trimmed by the circle, not resized.
        try std.testing.expect(broder_test_layer_point_alpha(cell.icon_clip, 0, 0) < 0.1);
    } else try std.testing.expectEqual(@as(f64, 1), broder_test_layer_point_alpha(cell.icon_clip, 0, 0));
}

fn expectCenteredFaviconGrowth(cell: tab_cell.Cell) !void {
    const animation = send(cell.icon, "animationForKey:", Id, .{str("broder.favicon-pop")});
    try std.testing.expect(animation != null);
    try std.testing.expectEqualStrings("transform.scale", o.text(send(animation, "keyPath", Id, .{})));
    const values = send(animation, "values", Id, .{});
    try std.testing.expectEqual(@as(usize, 3), send(values, "count", usize, .{}));
    try std.testing.expectEqual(tab_cell.loading_scale, send(send(values, "objectAtIndex:", Id, .{@as(usize, 0)}), "doubleValue", f64, .{}));
    try std.testing.expect(send(send(values, "objectAtIndex:", Id, .{@as(usize, 1)}), "doubleValue", f64, .{}) > 1);
    try std.testing.expectEqual(@as(f64, 1), send(send(values, "objectAtIndex:", Id, .{@as(usize, 2)}), "doubleValue", f64, .{}));
    try std.testing.expectEqual(o.Point{ .x = tab_cell.glyph_size / 2, .y = tab_cell.glyph_size / 2 }, send(cell.icon, "position", o.Point, .{}));
}

fn expectFaviconPixelGrowth(cell: tab_cell.Cell) !void {
    const animation = send(cell.icon, "animationForKey:", Id, .{str("broder.favicon-pop")});
    const values = send(animation, "values", Id, .{});
    var from: f64 = tab_cell.loading_scale;
    for (0..send(values, "count", usize, .{})) |i| {
        const to = send(send(values, "objectAtIndex:", Id, .{i}), "doubleValue", f64, .{});
        // Render keyframes and intermediate scales, including the overshoot.
        try std.testing.expect(broder_test_favicon_pixels(ui.native.id(cell.glyph), cell.icon, (from + to) / 2));
        try std.testing.expect(broder_test_favicon_pixels(ui.native.id(cell.glyph), cell.icon, to));
        from = to;
    }
}

fn testTabLoading() !void {
    var port: c_int = 0;
    const server = broder_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer broder_test_private_server_stop(server);
    const w = try makeWindowWithInitial(null, null, true);
    defer closeWindow(w);
    w.dismissPalette();
    const tab = w.selected().?;
    const cell = &tab.cell.?;
    const button = cell.button;
    var buffer: [160]u8 = undefined;
    const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading", .{port}));
    const release = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-release", .{port}));
    // A held subresource keeps real WebKit loading until the test releases it.
    try load(w, tab, url);
    const deadline = model.now() + 8;
    while ((!cell.loading or !eqText(send(tab.web, "title", Id, .{}), "Tab loading fixture")) and model.now() < deadline) pump();
    try std.testing.expect(cell.loading and send(tab.web, "isLoading", bool, .{}));
    try std.testing.expectEqual(@as(f32, 1), send(cell.loading_ring, "opacity", f32, .{}));
    try std.testing.expectEqualStrings("Loading", o.text(send(ui.native.id(button), "accessibilityValue", Id, .{})));
    try std.testing.expectEqual(tab_cell.icon_size, native_ui.bounds(cell.icon).size.width);
    try expectFaviconCenter(cell.*);
    if (tab_motion.enabled()) try std.testing.expect(send(cell.loading_ring, "animationForKey:", Id, .{str("broder.loading-spin")}) != null);
    _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{release});
    try waitForPath(tab.web, "/tab-loading");
    const settled = model.now() + 3;
    while (cell.loading and model.now() < settled) pump();
    try std.testing.expect(!cell.loading);
    try std.testing.expectEqual(@as(f32, 0), send(cell.loading_ring, "opacity", f32, .{}));
    if (tab_motion.enabled()) {
        try expectCenteredFaviconGrowth(cell.*);
    }
    // A second tab from the same origin must use the known icon before its
    // first frame, throughout loading, and after the URL changes at commit.
    const favicon_deadline = model.now() + 8;
    while (tab.favicon == null and model.now() < favicon_deadline) pump();
    try std.testing.expect(tab.favicon != null);
    const cached_image = tab.favicon;
    const cancel_url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-cancel", .{port}));
    _ = try w.store.add(.web, cancel_url, false);
    try w.sync();
    const duplicate = w.tabs.items[1];
    try std.testing.expectEqual(cached_image, duplicate.favicon);
    try std.testing.expectEqual(cached_image, duplicate.cell.?.image);
    const cancelled = model.now() + 8;
    while ((!duplicate.cell.?.loading or !eqText(send(duplicate.web, "title", Id, .{}), "Tab cancellation fixture")) and model.now() < cancelled) pump();
    try std.testing.expect(duplicate.cell.?.loading);
    try std.testing.expectEqual(cached_image, duplicate.cell.?.image);
    try expectFaviconCenter(duplicate.cell.?);
    // Cancellation must clear the ring too; it has no didFinish callback.
    send(duplicate.web, "stopLoading", void, .{});
    const stopped = model.now() + 3;
    while ((duplicate.cell.?.loading or send(duplicate.web, "isLoading", bool, .{})) and model.now() < stopped) pump();
    try std.testing.expect(!send(duplicate.web, "isLoading", bool, .{}));
    try std.testing.expect(!duplicate.cell.?.loading);
    try std.testing.expectEqual(cached_image, duplicate.cell.?.image);
    try expectFaviconCenter(duplicate.cell.?);
    try std.testing.expectEqual(button, cell.button);
    // WebKit-created target=_blank tabs bypass load(); their navigation action
    // must seed the same cached image before WebKit starts the popup request.
    const popup_script = try std.fmt.bufPrint(&buffer, "window.open('http://127.0.0.1:{d}/tab-loading-cancel'); 'opened'", .{port});
    const opened = try testJavaScript(tab.web, popup_script);
    o.release(opened);
    const popup_deadline = model.now() + 8;
    while (w.tabs.items.len < 3 and model.now() < popup_deadline) pump();
    try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
    const popup = w.tabs.items[1];
    try std.testing.expect(popup != tab and popup != duplicate);
    try std.testing.expectEqual(cached_image, popup.favicon);
    try std.testing.expectEqual(cached_image, popup.cell.?.image);
    try w.store.close(popup.id);
    try w.sync();
    // Deterministic native pictures use the same favicon before/after loading.
    const bytes = @embedFile("fixtures/favicon.png");
    const data = send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ bytes.ptr, bytes.len });
    const image = send(send(o.cls("NSImage"), "alloc", Id, .{}), "initWithData:", Id, .{data});
    defer o.release(image);
    const old_appearance = o.retain(send(application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
    }
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        cell.selected = null;
        cell.update(0, "Loading a page", true, image, "globe");
        for ([_]bool{ true, false }) |loading| {
            cell.setLoading(loading);
            try std.testing.expectEqual(image, send(cell.picture, "contents", Id, .{}));
            try expectFaviconCenter(cell.*);
            try std.testing.expect(broder_test_favicon_pixels(ui.native.id(cell.glyph), cell.icon, if (loading) tab_cell.loading_scale else 1));
            if (!loading and tab_motion.enabled()) {
                try expectCenteredFaviconGrowth(cell.*);
                try expectFaviconPixelGrowth(cell.*);
            }
            try tabGoldenView(ui.native.id(cell.root), appearance_name, if (loading) "favicon-loading" else "favicon-loaded");
            try tabSnapshot(w, appearance_name, if (loading) "favicon-loading" else "favicon-loaded");
        }
        cell.update(0, "Loading a page", false, image, "globe");
        cell.setLoading(true);
        try expectFaviconCenter(cell.*);
        try std.testing.expect(broder_test_favicon_pixels(ui.native.id(cell.glyph), cell.icon, tab_cell.loading_scale));
        try tabGoldenView(ui.native.id(cell.root), appearance_name, "favicon-loading-inactive");
        cell.setStyle(.filled);
        cell.update(0, "Loading a page", true, image, "globe");
        try expectFaviconCenter(cell.*);
        try std.testing.expect(broder_test_favicon_pixels(ui.native.id(cell.glyph), cell.icon, tab_cell.loading_scale));
        try tabGoldenView(ui.native.id(cell.root), appearance_name, "favicon-loading-filled");
        cell.setLoading(false);
        cell.setStyle(.classic);
    }
}

fn testTabSelectionPreviews() !void {
    const directory = getenv("BRODER_SELECTION_SNAPSHOTS") orelse return;
    const w = try makeWindowWithInitial(null, null, false);
    defer send(w.native, "performClose:", void, .{@as(Id, null)});
    for ([_][]const u8{ "ChatGPT", "OpenAI Help Center" }) |title| {
        const id = try w.store.add(.web, null, false);
        try w.store.db.execute("UPDATE tabs SET title=? WHERE id=?", &.{ .{ .text = title }, value(id) });
    }
    try w.sync();
    // Assign addresses after construction so the preview never fetches remote pages.
    for (w.tabs.items, [_][]const u8{ "https://chatgpt.com", "https://help.openai.com/en" }) |tab, url| {
        o.release(tab.url);
        tab.url = o.retain(str(url));
    }
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 700, .height = 480 }});
    const caption_box = native_ui.view("BroderView", o.rect(0, 41, 700, 71));
    native_ui.add(w.root, caption_box);
    o.release(caption_box);
    const caption = ui.label(v(caption_box), .{ .frame = o.rect(20, 10, 660, 22), .font_size = 14, .weight = .medium });
    const detail = ui.label(v(caption_box), .{ .frame = o.rect(20, 36, 660, 20), .font_size = 12, .color = .secondary });
    const old_appearance = o.retain(send(application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
    }
    const Variant = struct { style: tab_cell.SelectionStyle, caption: []const u8, description: []const u8 };
    const variants = [_]Variant{
        .{ .style = .classic, .caption = "Glass · brighter selection", .description = "A frosted selected tab with quieter glass on inactive tabs." },
        .{ .style = .soft, .caption = "Soft gray · Dia-inspired", .description = "A muted gray pill, dark text, and quieter inactive tabs." },
        .{ .style = .contrast, .caption = "1 · Bright surface", .description = "A bright selected tab with dark text; inactive tabs recede." },
        .{ .style = .filled, .caption = "2 · Blue fill", .description = "A solid blue selected tab with white text." },
        .{ .style = .underline, .caption = "3 · Blue underline", .description = "A blue bottom edge identifies the selected tab." },
        .{ .style = .outline, .caption = "4 · Blue outline", .description = "A two-point blue border frames the selected tab." },
    };
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        native_ui.background(caption_box, native_ui.color("windowBackgroundColor"), 0);
        for (variants) |variant| {
            for (w.tabs.items) |tab| tab.cell.?.setStyle(variant.style);
            caption.setText(variant.caption);
            detail.setText(variant.description);
            // Capture either tab selected and exercise native selection/address hit testing.
            for ([_]usize{ 1, 0 }) |selected_index| {
                try w.store.select(w.tabs.items[selected_index].id);
                try w.sync();
                try expectFittingTabs(w);
                const selected_cell = w.tabs.items[selected_index].cell.?;
                try std.testing.expectEqual(variant.style == .underline, !send(selected_cell.indicator, "isHidden", bool, .{}));
                var filename: [4096]u8 = undefined;
                const path = try std.fmt.bufPrint(&filename, "{s}/{s}-{s}-{s}.png", .{ std.mem.span(directory), appearance_name, @tagName(variant.style), if (selected_index == 1) "right" else "left" });
                try snapshotRegion(w.root, o.rect(0, 0, 700, 112), path);
            }
        }
    }
}

fn testFittingTabs() !void {
    const w = try makeWindowWithInitial(null, null, false);
    defer send(w.native, "performClose:", void, .{@as(Id, null)});
    const titles = [_][]const u8{ "Workspace", "Documentation — native browser behavior", "Project notes", "Issues", "Pull requests", "Research — Café, 日本語, Ελληνικά" };
    for (0..24) |i| {
        const id = try w.store.add(.web, null, false);
        try w.store.db.execute("UPDATE tabs SET title=? WHERE id=?", &.{ .{ .text = titles[i % titles.len] }, value(id) });
    }
    try w.sync();
    const original = w.tabs.items[5];
    const original_button = original.cell.?.button;
    const original_web = original.web;
    const old_appearance = o.retain(send(application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
    }
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        for (w.tabs.items) |tab| tab.cell.?.selected = null;
        for ([_]f64{ 1180, 680, 1600, 1180 }) |width| {
            send(w.native, "setContentSize:", void, .{o.Size{ .width = width, .height = 480 }});
            for ([_]usize{ 0, 5, 23 }) |index| {
                try w.store.select(w.tabs.items[index].id);
                try w.sync();
                try expectFittingTabs(w);
            }
        }
        try tabSnapshot(w, appearance_name, "24-tabs");
        try tabGolden(w, appearance_name, "24-tabs");
    }
    try std.testing.expectEqual(original_button, original.cell.?.button);
    try std.testing.expectEqual(original_web, original.web);
    // Every icon-only tab remains selectable, including the final tab.
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    for (0..w.tabs.items.len) |index| {
        const tab = w.tabs.items[index];
        const cell = tab.cell.?;
        try std.testing.expect(broder_test_click(ui.native.id(cell.root), cell.root.frame().size.width - 2, 15, ui.native.id(cell.button), 0));
        try std.testing.expect(w.selected() == tab);
        w.dismissPalette();
        send(ui.native.id(cell.root), "mouseExited:", void, .{@as(Id, null)});
    }
    // Removing tabs expands every surviving cell; controls keep their identities.
    while (w.tabs.items.len > 2) {
        try w.store.close(w.tabs.items[w.tabs.items.len - 1].id);
        try w.sync();
        if (w.tabs.items.len == 12 or w.tabs.items.len == 4 or w.tabs.items.len == 2) {
            for ([_][]const u8{ "dark", "light" }) |appearance_name| {
                const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
                send(application, "setAppearance:", void, .{appearance});
                send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
                for (w.tabs.items) |tab| tab.cell.?.selected = null;
                try w.sync();
                for ([_]f64{ 680, 1180 }) |width| {
                    send(w.native, "setContentSize:", void, .{o.Size{ .width = width, .height = 480 }});
                    try expectFittingTabs(w);
                    var name: [80]u8 = undefined;
                    const label = try std.fmt.bufPrint(&name, "{d}-tabs-{d:.0}pt", .{ w.tabs.items.len, width });
                    try tabSnapshot(w, appearance_name, label);
                    try tabGolden(w, appearance_name, label);
                }
            }
        }
    }
    try std.testing.expectEqual(@as(f64, 234), w.tabs.items[0].cell.?.root.frame().size.width);
    // The close target and New Tab work after all fitting transitions.
    try testClick(ui.native.id(w.tabs.items[0].cell.?.close));
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    try testClick(ui.native.id(w.new_tab_button.?));
    try std.testing.expect(w.input != null and w.palette_embedded);
    w.dismissPalette();
    try std.testing.expect(broder_test_desktop_isolated());
}

fn testTabOpening() !void {
    const w = try makeWindowWithInitial(null, null, false);
    defer closeWindow(w);
    const source = o.retain(try w.store.add(.history, null, true));
    defer o.release(source);
    _ = try w.store.add(.settings, null, false);
    try w.sync();
    const neighbor = w.tabs.items[1];
    const button = neighbor.cell.?.button;
    const old_x = neighbor.cell.?.root.frame().origin.x;
    // With spare room, inserting after the source moves its neighbor a full tab.
    _ = try w.addLinkTab(source, null, false);
    try w.sync();
    const added = w.tabs.items[1];
    try std.testing.expect(w.tabs.items[2] == neighbor);
    try std.testing.expectEqual(button, neighbor.cell.?.button);
    try std.testing.expectApproxEqAbs(old_x + 239, neighbor.cell.?.root.frame().origin.x, 0.00001);
    try expectFittingTabs(w);
    if (tab_motion.enabled()) {
        const layer = send(ui.native.id(added.cell.?.root), "layer", Id, .{});
        const expansion = send(layer, "animationForKey:", Id, .{str("broder.tab-size")});
        try std.testing.expect(expansion != null);
        try std.testing.expectEqual(tab_cell.opening_width, send(send(expansion, "fromValue", Id, .{}), "rectValue", o.Rect, .{}).size.width);
        try std.testing.expectEqual(@as(f64, 234), send(send(expansion, "toValue", Id, .{}), "rectValue", o.Rect, .{}).size.width);
        const icon_layer = send(ui.native.id(added.cell.?.glyph), "layer", Id, .{});
        const icon_appear = send(icon_layer, "animationForKey:", Id, .{str("broder.tab-appear")});
        try std.testing.expect(icon_appear != null);
        const reveal = send(added.cell.?.title_mask, "animationForKey:", Id, .{str("broder.tab-title-reveal")});
        try std.testing.expect(reveal != null);
        try std.testing.expectEqual(@as(f64, 0), send(send(reveal, "fromValue", Id, .{}), "doubleValue", f64, .{}));
        try std.testing.expect(send(reveal, "beginTime", f64, .{}) > 0);
        try std.testing.expectEqual(o.Point{}, send(added.cell.?.title_mask, "anchorPoint", o.Point, .{}));
        const neighbor_layer = send(ui.native.id(neighbor.cell.?.root), "layer", Id, .{});
        try std.testing.expect(send(neighbor_layer, "animationForKey:", Id, .{str("broder.tab-position")}) != null);
    }
    // Metadata updates must preserve the in-flight insertion and title animations.
    w.updateTabMetadata(added);
    if (tab_motion.enabled()) try std.testing.expect(send(added.cell.?.title_mask, "animationForKey:", Id, .{str("broder.tab-title-reveal")}) != null);
    try std.testing.expectEqual(@as(f64, 234), added.cell.?.root.frame().size.width);
    try std.testing.expect(broder_test_desktop_isolated());
}

fn testTabInsertion() !void {
    const w = try makeWindowWithInitial(null, null, false);
    defer send(w.native, "performClose:", void, .{@as(Id, null)});
    for (0..12) |i| {
        const id = try w.store.add(.web, null, false);
        var title: [160]u8 = undefined;
        const text = try std.fmt.bufPrint(&title, "Tab {d} — a long article title about native browser behavior", .{i + 1});
        try w.store.db.execute("UPDATE tabs SET title=? WHERE id=?", &.{ .{ .text = text }, value(id) });
    }
    try w.sync();
    const source = w.tabs.items[5];
    const next = w.tabs.items[6];
    try load(w, source, a.url("about:blank"));
    const source_web = source.web;
    const source_button = source.cell.?.button;
    const old_appearance = o.retain(send(application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
    }
    const caption_box = native_ui.view("BroderView", o.rect(0, 41, 1180, 71));
    native_ui.add(w.root, caption_box);
    o.release(caption_box);
    const caption = ui.label(v(caption_box), .{ .frame = o.rect(20, 10, 1100, 22), .font_size = 14, .weight = .medium });
    const detail = ui.label(v(caption_box), .{ .frame = o.rect(20, 36, 1100, 20), .font_size = 12, .color = .secondary });
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        native_ui.background(caption_box, native_ui.color("windowBackgroundColor"), 0);
        for (w.tabs.items) |tab| tab.cell.?.selected = null;
        const Case = struct { name: []const u8, width: f64 };
        for ([_]Case{
            .{ .name = "narrow", .width = 680 },
            .{ .name = "normal", .width = 1180 },
            .{ .name = "wide", .width = 1800 },
        }) |case| {
            try w.store.select(source.id);
            try w.sync();
            send(w.native, "setContentSize:", void, .{o.Size{ .width = case.width, .height = 480 }});
            try expectFittingTabs(w);
            var name: [80]u8 = undefined;
            var description: [200]u8 = undefined;
            caption.setText(try std.fmt.bufPrint(&description, "Before opening links · selected tab {s}", .{case.name}));
            detail.setText("The sixth tab is the source; new links will be inserted immediately after its group.");
            try tabSnapshot(w, appearance_name, try std.fmt.bufPrint(&name, "insert-{s}-before", .{case.name}));
            const first_menu = broder_test_context_menu(source.web, null, a.url("about:blank#first"), false);
            defer o.release(first_menu);
            send(first_menu, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
            try std.testing.expectEqual(@as(usize, 13), w.tabs.items.len);
            const first = w.tabs.items[6];
            if (tab_motion.enabled()) {
                const root_layer = send(ui.native.id(first.cell.?.root), "layer", Id, .{});
                const expansion = send(root_layer, "animationForKey:", Id, .{str("broder.tab-size")});
                try std.testing.expect(expansion != null);
                const from = send(send(expansion, "fromValue", Id, .{}), "rectValue", o.Rect, .{});
                try std.testing.expectApproxEqAbs(@min(tab_cell.opening_width, first.cell.?.root.frame().size.width), from.size.width, 0.00001);
                try std.testing.expect(send(first.cell.?.title_mask, "animationForKey:", Id, .{str("broder.tab-title-reveal")}) != null);
            }
            try std.testing.expectEqualStrings("about:blank#first", o.text(first.url));
            try std.testing.expect(w.tabs.items[7] == next);
            try expectFittingTabs(w);
            const second_menu = broder_test_context_menu(source.web, null, a.url("about:blank#second"), false);
            defer o.release(second_menu);
            send(second_menu, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
            try std.testing.expectEqual(@as(usize, 14), w.tabs.items.len);
            const second = w.tabs.items[7];
            try std.testing.expect(w.tabs.items[6] == first and w.tabs.items[8] == next);
            try std.testing.expectEqualStrings("about:blank#second", o.text(second.url));
            try std.testing.expect(w.selected() == source);
            try std.testing.expectEqual(source_web, source.web);
            try std.testing.expectEqual(source_button, source.cell.?.button);
            try expectFittingTabs(w);
            try expectFittingTabs(w);
            first.cell.?.title.setText("First opened link — stays first");
            second.cell.?.title.setText("Second opened link — follows first");
            caption.setText(try std.fmt.bufPrint(&description, "After two links · equal widths in a {s} window", .{case.name}));
            detail.setText("Order: source → first link → second link → original neighbor. Selection stays on the source.");
            try tabSnapshot(w, appearance_name, try std.fmt.bufPrint(&name, "insert-{s}-after", .{case.name}));
            try w.store.close(second.id);
            try w.store.close(first.id);
            try w.sync();
        }
    }
    // Command-click and popup delegates must use the originating WebKit tab,
    // even after a different tab becomes selected.
    try std.testing.expect(broder_test_link_policy(source.web, a.url("about:blank#command"), command));
    const first = w.tabs.items[6];
    try std.testing.expectEqualStrings("about:blank#command", o.text(first.url));
    try std.testing.expect(w.selected() == source);
    try w.store.select(w.tabs.items[0].id);
    try w.sync();
    try std.testing.expect(broder_test_link_policy(source.web, a.url("about:blank#foreground"), command | shift));
    try std.testing.expectEqualStrings("about:blank#foreground", o.text(w.tabs.items[7].url));
    try std.testing.expect(w.selected() == w.tabs.items[7]);
    const configuration = o.new("WKWebViewConfiguration");
    defer o.release(configuration);
    const popup = send(delegate, "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:", Id, .{ source.web, configuration, @as(Id, null), @as(Id, null) });
    try std.testing.expect(popup != null and w.tabs.items[8].web == popup);
    try std.testing.expect(w.tabs.items[6] == first and w.tabs.items[9] == next);
    try std.testing.expectEqualStrings(o.text(source.id), o.text(try w.store.db.string("SELECT source_tab_id FROM tab_sources WHERE tab_id=?", &.{value(w.tabs.items[8].id)})));

    // Keystrokes belong to this window, not the global active-window fallback.
    const other = active().?;
    try std.testing.expect(other != w);
    const other_selected = other.selected();
    try w.store.select(w.tabs.items[w.tabs.items.len - 1].id);
    try w.sync();
    _ = send(w.native, "makeFirstResponder:", bool, .{w.web()});
    try std.testing.expect(try testShortcut(w, "\t", control, 48));
    try std.testing.expect(w.selected() == w.tabs.items[0]);
    try std.testing.expect(try testShortcut(w, "\x19", control | shift, 48));
    try std.testing.expect(w.selected() == w.tabs.items[w.tabs.items.len - 1]);
    try std.testing.expect(try testShortcut(w, "}", command | shift, 30));
    try std.testing.expect(w.selected() == w.tabs.items[0]);
    try std.testing.expect(try testShortcut(w, "{", command | shift, 33));
    try std.testing.expect(w.selected() == w.tabs.items[w.tabs.items.len - 1]);
    try w.presentPalette(false);
    try std.testing.expect(try testShortcut(w, "]", command | shift, 30));
    try std.testing.expect(w.selected() == w.tabs.items[0]);
    try std.testing.expect(w.store.palette and w.palette_embedded and w.overlay == null);
    try std.testing.expect(try testShortcut(w, "[", command | shift, 33));
    try std.testing.expect(w.selected() == w.tabs.items[w.tabs.items.len - 1]);
    try std.testing.expect(other.selected() == other_selected);
    while (w.tabs.items.len > 1) {
        try w.store.close(w.tabs.items[0].id);
        try w.sync();
    }
    try std.testing.expect(try testShortcut(w, "\t", control, 48));
    try std.testing.expect(try testShortcut(w, "{", command | shift, 33));
    try std.testing.expect(w.selected() == w.tabs.items[0]);
    try std.testing.expect(broder_test_desktop_isolated());
}

extern "c" fn broder_test_link_policy(Id, Id, usize) bool;
extern "c" fn broder_test_context_menu(Id, Id, Id, bool) Id;
extern "c" fn broder_test_context_media_menu(Id, Id, Id, Id, Id, isize, bool) Id;
extern "c" fn broder_test_clipboard_install(bool) void;
extern "c" fn broder_test_inspector_guard_ready() bool;
extern "c" fn broder_test_inspector_presentation_attempted() bool;

fn testJavaScript(web: Id, script: []const u8) !Id {
    var evaluation = Evaluation{};
    broder_evaluate(web, str(script), &evaluation, evaluated);
    const deadline = model.now() + 8;
    while (!evaluation.done and model.now() < deadline) pump();
    try std.testing.expect(evaluation.done and !evaluation.failed);
    return evaluation.result;
}

extern "c" fn broder_test_key_fallback_install(Id) void;
extern "c" fn broder_test_key_fallback_count() usize;
extern "c" fn broder_test_key_fallback_remove() void;
extern "c" fn broder_test_key_up(Id, [*:0]const u8, usize, u16) bool;

test "recently closed windows share the reopen shortcut and appear in menu and palette" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const extra = try makeWindow(null, null);
    _ = try extra.store.add(.web, a.url("about:blank#second"), true);
    try extra.sync();
    const selected = o.retain(try extra.store.selected());
    defer o.release(selected);
    send(extra.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(extra.closed);
    const file = send(send(send(application, "mainMenu", Id, .{}), "itemWithTitle:", Id, .{str("File")}), "submenu", Id, .{});
    const shared = send(file, "itemWithTitle:", Id, .{str("Reopen Last Closed")});
    try std.testing.expect(shared != null);
    try std.testing.expectEqualStrings("t", o.text(send(shared, "keyEquivalent", Id, .{})));
    try std.testing.expectEqual(command | shift, send(shared, "keyEquivalentModifierMask", usize, .{}));
    try std.testing.expect(send(file, "itemWithTitle:", Id, .{str("Reopen Closed Tab")}) != null);
    try std.testing.expect(send(file, "itemWithTitle:", Id, .{str("Reopen Closed Window")}) != null);
    const recently_closed_tab = try w.store.add(.web, a.url("about:blank#recent"), true);
    try w.store.close(recently_closed_tab);
    try w.sync();
    try std.testing.expect(try testShortcut(w, "T", command | shift, 17));
    try std.testing.expectEqualStrings("about:blank#recent", o.text(try w.store.db.string("SELECT url FROM tabs WHERE id=?", &.{value(try w.store.selected())})));
    try std.testing.expect(try testShortcut(w, "T", command | shift, 17));
    const restored = windows.items[windows.items.len - 1];
    try std.testing.expect(restored != extra and !restored.closed);
    try std.testing.expectEqual(@as(usize, 2), restored.tabs.items.len);
    try std.testing.expect(eq(selected, try restored.store.selected()));
    send(restored.native, "performClose:", void, .{@as(Id, null)});
    try w.presentPalette(false);
    inline for (.{ .{ "Reopen Last Closed", "reopen" }, .{ "Reopen Closed Tab", "reopenTab" }, .{ "Reopen Closed Window", "reopenWindow" } }) |entry| {
        ui.native.textField(w.input).setText(entry[0]);
        try w.search();
        var present = false;
        for (w.results.items) |result| if (eqText(result.action, entry[1])) {
            present = true;
            break;
        };
        try std.testing.expect(present);
    }
    ui.native.textField(w.input).setText("Reopen Closed Window");
    try w.search();
    var found = false;
    for (w.results.items, 0..) |result, i| if (eqText(result.action, "reopenWindow")) {
        w.selection = i;
        found = true;
        break;
    };
    try std.testing.expect(found);
    try w.activateResult(0);
    const restored_regular = windows.items[windows.items.len - 1];
    try std.testing.expectEqual(@as(usize, 2), restored_regular.tabs.items.len);
    const private = try makeWindowMode(null, null, true, .private, null);
    const private_child = try private.childWindow(null, true);
    send(private_child.native, "performClose:", void, .{@as(Id, null)});
    try perform(private, .reopen_window);
    const restored_private = windows.items[windows.items.len - 1];
    try std.testing.expectEqual(Window.Mode.private, restored_private.mode);
    try std.testing.expect(restored_private.store.db.handle == private.store.db.handle);
    send(restored_private.native, "performClose:", void, .{@as(Id, null)});
    send(private.native, "performClose:", void, .{@as(Id, null)});
    send(restored_regular.native, "performClose:", void, .{@as(Id, null)});
    send(w.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(active() == null);
    actionCallback(delegate, o.sel("action:"), shared);
    try std.testing.expect(active() != null);
    try std.testing.expect(broder_test_desktop_isolated());
}

test "WebKit unhandled gallery keys are silent and editing still works" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, a.url("about:blank"));
    w.dismissPalette();
    const web = w.web();
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(@embedFile("fixtures/keyboard.html")), a.url("https://keyboard.broder.test/") });
    const deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), "Keyboard fixture") or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Keyboard fixture", o.text(send(web, "title", Id, .{})));
    try std.testing.expect(send(w.native, "makeFirstResponder:", bool, .{web}));
    broder_test_key_fallback_install(w.native);
    defer broder_test_key_fallback_remove();
    // Prove the probe observes the native path that would normally beep.
    const event = broder_test_key_event(w.native, "\u{f703}", 0, 124);
    defer o.release(event);
    _ = send(w.native, "makeFirstResponder:", bool, .{w.native});
    send(w.native, "keyDown:", void, .{event});
    try std.testing.expectEqual(@as(usize, 1), broder_test_key_fallback_count());
    try std.testing.expect(send(w.native, "makeFirstResponder:", bool, .{web}));
    o.release(try testJavaScript(web, "gallery.focus(); true"));
    try std.testing.expect(broder_test_key(w.native, "\u{f703}", 0, 124));
    o.release(try testJavaScript(web, "String(downs)"));
    try std.testing.expect(broder_test_key_up(w.native, "\u{f703}", 0, 124));
    const result = try testJavaScript(web, "JSON.stringify([downs, ups, slide, canceled])");
    defer o.release(result);
    try std.testing.expectEqualStrings("[1,1,1,false]", o.text(result));
    try std.testing.expectEqual(@as(usize, 1), broder_test_key_fallback_count());
    // Also exercise the final native fallback directly, independent of whether
    // NSApplication resends keyboard events to a hidden window on this OS.
    send(w.native, "keyDown:", void, .{event});
    try std.testing.expectEqual(@as(usize, 1), broder_test_key_fallback_count());

    try std.testing.expect(broder_test_key(w.native, "\u{f702}", 0, 123));
    o.release(try testJavaScript(web, "String(downs)"));
    try std.testing.expect(broder_test_key_up(w.native, "\u{f702}", 0, 123));
    const left = try testJavaScript(web, "JSON.stringify([downs, ups, slide, canceled])");
    defer o.release(left);
    try std.testing.expectEqualStrings("[2,2,0,false]", o.text(left));
    o.release(try testJavaScript(web, "cancelDown = true; true"));
    try std.testing.expect(broder_test_key(w.native, "\u{f703}", 0, 124));
    const canceled = try testJavaScript(web, "String(canceled)");
    defer o.release(canceled);
    try std.testing.expectEqualStrings("true", o.text(canceled));

    for ([_][]const u8{ "input", "editor" }) |element| {
        var script: [256]u8 = undefined;
        o.release(try testJavaScript(web, try std.fmt.bufPrint(&script, "cancelDown = false; document.getElementById('{s}').focus(); true", .{element})));
        try std.testing.expect(broder_test_key(w.native, "a", 0, 0));
        try expectKeyboardText(web, element, "a");
        try std.testing.expect(broder_test_key(w.native, "b", 0, 11));
        try expectKeyboardText(web, element, "ab");
        try std.testing.expect(broder_test_key(w.native, "\u{f702}", 0, 123));
        o.release(try testJavaScript(web, "true"));
        try std.testing.expect(broder_test_key(w.native, "X", shift, 7));
        try expectKeyboardText(web, element, "aXb");
        try std.testing.expect(broder_test_key(w.native, "\u{7f}", 0, 51));
        try expectKeyboardText(web, element, "ab");
    }
    try std.testing.expectEqual(@as(usize, 1), broder_test_key_fallback_count());
    // The native palette must retain normal text editing and arrow navigation.
    try std.testing.expect(broder_test_key(w.native, "l", command, 37));
    try std.testing.expect(w.store.palette);
    ui.native.textField(w.input).selectAll();
    try std.testing.expect(broder_test_key(w.native, "z", 0, 6));
    try std.testing.expectEqualStrings("z", ui.native.textField(w.input).text());
    try std.testing.expect(broder_test_desktop_isolated());
}

fn expectKeyboardText(web: Id, element: []const u8, expected: []const u8) !void {
    var script: [256]u8 = undefined;
    const result = try testJavaScript(web, try std.fmt.bufPrint(&script, "document.getElementById('{s}').{s}", .{ element, if (std.mem.eql(u8, element, "input")) "value" else "textContent" }));
    defer o.release(result);
    try std.testing.expectEqualStrings(expected, o.text(result));
}

extern "c" fn broder_test_scroll_event(Id, f64, f64, f64, bool, usize) Id;
extern "c" fn broder_test_magnify(Id, f64, f64, f64, usize) void;
extern "c" fn broder_test_web_anchor_distance(Id, f64, f64) f64;
fn testScroll(w: *Window, reference: Id, point: o.Point, delta: f64, precise: bool, modifiers: usize) !void {
    const event = broder_test_scroll_event(reference, point.x, point.y, delta, precise, modifiers);
    defer o.release(event);
    try std.testing.expectEqual(@as(usize, 22), send(event, "type", usize, .{}));
    try std.testing.expectEqual(precise, send(event, "hasPreciseScrollingDeltas", bool, .{}));
    const location = send(reference, "convertPoint:fromView:", o.Point, .{ send(event, "locationInWindow", o.Point, .{}), @as(Id, null) });
    try std.testing.expectApproxEqAbs(point.x, location.x, 0.01);
    try std.testing.expectApproxEqAbs(point.y, location.y, 0.01);
    send(w.native, "sendEvent:", void, .{event});
}

fn expectMagnification(web: Id, expected: f64) !void {
    const deadline = model.now() + 3;
    while (@abs(send(web, "magnification", f64, .{}) - expected) > 0.000001 and model.now() < deadline) pump();
    try std.testing.expectApproxEqAbs(expected, send(web, "magnification", f64, .{}), 0.000001);
}

fn expectZoomAnchor(web: Id) !void {
    const deadline = model.now() + 3;
    var distance: f64 = std.math.inf(f64);
    while (model.now() < deadline) {
        distance = broder_test_web_anchor_distance(web, 300, 250);
        if (distance < 2) return;
        pump();
    }
    try std.testing.expectApproxEqAbs(@as(f64, 0), distance, 2);
}

test "WebKit cursor anchored wheel zoom and routed pinch gestures" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const web = w.web();
        try std.testing.expect(send(web, "allowsMagnification", bool, .{}));
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(@embedFile("fixtures/zoom.html")), a.url("https://zoom.broder.test/page") });
        const deadline = model.now() + 8;
        while ((!eqText(send(web, "title", Id, .{}), "Zoom fixture") or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
        try std.testing.expectEqualStrings("Zoom fixture", o.text(send(web, "title", Id, .{})));
        o.release(try testJavaScript(web, "scrollTo(600,700); true"));
        try expectZoomAnchor(web);
        const point = o.Point{ .x = 300, .y = 250 };
        broder_test_magnify(web, point.x, point.y, 0, 1);
        for (0..20) |_| pump();
        broder_test_magnify(web, point.x, point.y, 0.2, 4);
        try expectMagnification(web, 1.2);
        // The end must reach the original page even after leaving its bounds.
        broder_test_magnify(web, -20, -20, 0, 8);
        try std.testing.expect(!broder_web_zoom_is_pinching(web));
        try expectMagnification(web, 1.2);
        try expectZoomAnchor(web);
        try std.testing.expect(try testShortcut(w, "0", command, 29));
        try expectMagnification(web, 1);
        try w.store.db.exec("DELETE FROM site_zoom");
        o.release(try testJavaScript(web, "scrollTo(600,700); true"));
        // Browser wheel zoom must stay native even on pages that cancel DOM
        // gestures; otherwise every frame waits on the page's main thread.
        o.release(try testJavaScript(web, "window.zoomGestureStarts=0; addEventListener('gesturestart', e => { zoomGestureStarts++; e.preventDefault(); }); true"));
        try testScroll(w, web, point, 2, false, command);
        try expectMagnification(web, @exp(@as(f64, 0.2)));
        try expectZoomAnchor(web);
        try testScroll(w, web, point, -2, false, command);
        try expectMagnification(web, 1);
        try expectZoomAnchor(web);

        // Pixel deltas must produce small continuous changes, including during a
        // burst that arrives before the web process has finished drawing.
        for (0..10) |_| try testScroll(w, web, point, 2, true, command);
        try expectMagnification(web, @exp(@as(f64, 0.1)));
        // A burst must be visible interactively, before waiting for the idle
        // commit. The native gesture owns the live scale in the meantime.
        try expectZoomAnchor(web);
        try std.testing.expectEqual(@as(f64, 1), send(web, "pageZoom", f64, .{}));
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM site_zoom", &.{}));
        const gesture_starts = try testJavaScript(web, "zoomGestureStarts");
        defer o.release(gesture_starts);
        try std.testing.expectEqual(@as(isize, 0), send(gesture_starts, "integerValue", isize, .{}));

        try testScroll(w, web, point, 1000, false, command);
        try expectMagnification(web, 3);
        try testScroll(w, web, point, -1000, false, command);
        try expectMagnification(web, 1);
        try testScroll(w, web, point, 2, false, command);
        try expectMagnification(web, @exp(@as(f64, 0.2)));
        // Window routing must leave the toolbar and palette alone, and ordinary
        // scrolling must never change the page's magnification.
        try testScroll(w, w.strip, .{ .x = 10, .y = 20 }, 2, false, command);
        try testScroll(w, web, point, -2, true, 0);
        try expectMagnification(web, @exp(@as(f64, 0.2)));
        try w.presentPalette(false);
        try testScroll(w, web, point, 2, false, command);
        try expectMagnification(web, @exp(@as(f64, 0.2)));
        w.dismissPalette();
        try std.testing.expect(try testShortcut(w, "=", command, 24));
        try std.testing.expectApproxEqAbs(@as(f64, 1.1), send(web, "pageZoom", f64, .{}), 0.000001);
        try std.testing.expectApproxEqAbs(@as(f64, 1.1), try model.zoom(w.store.db, a.url("https://zoom.broder.test/other")), 0.000001);
        try std.testing.expect(try testShortcut(w, "0", command, 29));
        try expectMagnification(web, 1);
        try std.testing.expectEqual(@as(f64, 1), send(web, "pageZoom", f64, .{}));
        // Reset during setup, then immediately start another burst. Neither
        // the delayed geometry reply nor the previous commit may undo it.
        try testScroll(w, web, point, 2, false, command);
        try std.testing.expect(try testShortcut(w, "0", command, 29));
        try testScroll(w, web, point, 2, false, command);
        try expectMagnification(web, @exp(@as(f64, 0.2)));
        try std.testing.expect(try testShortcut(w, "0", command, 29));
        try expectMagnification(web, 1);
        const actual_scale = try testJavaScript(web, "visualViewport.scale");
        defer o.release(actual_scale);
        try std.testing.expectApproxEqAbs(@as(f64, 1), send(actual_scale, "doubleValue", f64, .{}), 0.000001);
        const preferences = send(send(web, "configuration", Id, .{}), "preferences", Id, .{});
        send(preferences, "setJavaScriptCanOpenWindowsAutomatically:", void, .{true});
        o.release(try testJavaScript(web, "window.open('about:blank'); true"));
        try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
        try std.testing.expect(send(w.tabs.items[1].web, "allowsMagnification", bool, .{}));
    }
    try std.testing.expect(broder_test_desktop_isolated());
}

test "WebKit location and website permission checks" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    try std.testing.expect(broder_test_location_source(true));
    defer _ = broder_test_location_source(false);
    // Check the actual registered delegate: a settings-only policy test missed
    // the absent location callback and left WebKit handling it independently.
    try std.testing.expect(send(delegate, "respondsToSelector:", bool, .{o.sel("_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:")}));
    try std.testing.expect(send(delegate, "respondsToSelector:", bool, .{o.sel("_webView:queryPermission:forOrigin:completionHandler:")}));
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const web = o.retain(w.web());
        defer o.release(web);
        send(web, "_setWindowOcclusionDetectionEnabled:", void, .{false});
        const preferences = send(send(web, "configuration", Id, .{}), "preferences", Id, .{});
        send(preferences, "_setMockCaptureDevicesEnabled:", void, .{true});
        send(preferences, "_setMockCaptureDevicesPromptEnabled:", void, .{true});
        send(preferences, "_setGetUserMediaRequiresFocus:", void, .{false});
        const origin = "https://permissions.broder.test";
        try testPermissionPage(web);
        const before = try w.store.db.scalar("SELECT count(*) FROM permission_sites", &.{});
        for ([_][]const u8{ "geolocation", "camera", "microphone" }) |name| {
            try testPermissionQuery(web, name, "prompt");
        }
        try std.testing.expect(w.dialog == null);
        try std.testing.expectEqual(before, try w.store.db.scalar("SELECT count(*) FROM permission_sites", &.{}));

        // All request types use the same prompt and save policy. These native
        // completions deliberately stop before WebKit can start a camera/mic.
        for ([_]isize{ 0, 1, 2, 3, 4 }) |request_type| {
            try policies.remove(w.store.db, origin);
            try testPermissionPrompt(w, origin, request_type, "Not Now", 2);
            try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM permission_overrides", &.{}));
            try testPermissionPrompt(w, origin, request_type, "Block", 2);
            var blocked = PermissionReply{};
            broder_test_permission_call(web, a.url(origin), null, request_type, &blocked, permissionReplied);
            try blocked.expect(2);
            try std.testing.expect(w.dialog == null);
            try policies.remove(w.store.db, origin);
            try testPermissionPrompt(w, origin, request_type, "Allow", 1);
            var allowed = PermissionReply{};
            broder_test_permission_call(web, a.url(origin), null, request_type, &allowed, permissionReplied);
            try allowed.expect(1);
        }
        try policies.remove(w.store.db, origin);
        for ([_]policies.Kind{ .location, .camera, .microphone }) |kind| {
            const name = if (kind == .location) "geolocation" else @tagName(kind);
            try policies.set(w.store.db, kind, null, .block);
            try testNativePermissionQuery(web, origin, name, 2);
            try policies.set(w.store.db, kind, origin, .allow);
            try testNativePermissionQuery(web, origin, name, 1);
            try policies.set(w.store.db, kind, origin, .ask);
            try testNativePermissionQuery(web, origin, name, 0);
            try policies.set(w.store.db, kind, null, .ask);
        }
        try policies.remove(w.store.db, origin);

        broder_test_permission_visibility(w.native, true);
        defer broder_test_permission_visibility(w.native, false);
        // The real JS API reaches Broder's location dialog, then receives the
        // coordinates through Broder's production Core Location provider. Only
        // its CLLocationManager hardware boundary is replaced by the test.
        const initial_starts = broder_test_location_starts();
        o.release(try testJavaScript(web, "locate(); 'started'"));
        const deadline = model.now() + 8;
        while (w.dialog == null and model.now() < deadline) pump();
        try std.testing.expect(w.dialog != null);
        try std.testing.expectEqualStrings(origin, o.text(w.dialog.?.origin));
        send(try permissionButton(w.surface, "Allow"), "performClick:", void, .{@as(Id, null)});
        try testPermissionResult(web, "52.2297,21.0122,5");
        try std.testing.expect(broder_test_location_starts() > initial_starts);
        try std.testing.expectEqual(policies.Decision.allow, try policies.get(w.store.db, .location, origin));
        try testPermissionQuery(web, "geolocation", "granted");
        o.release(try testJavaScript(web, "locate(true); 'started'"));
        try testPermissionResult(web, "52.2297,21.0122,5");
        try std.testing.expect(w.dialog == null);
        try testLocationStopped();
        o.release(try testJavaScript(web, "locate(true, true, true); 'started'"));
        try testPermissionResult(web, "52.2297,21.0122,5");
        try std.testing.expect(broder_test_location_starts() > broder_test_location_stops());
        try testPermissionPage(web);
        try testLocationStopped();

        // Exercise system denial, a source failure, first-use authorization,
        // transient LocationUnknown, disabled services, and high accuracy.
        // A missing production provider previously returned TIMEOUT (3).
        for ([_]isize{ 1, 2, 3, 4, 5 }) |source_mode| {
            broder_test_location_mode(source_mode);
            const authorization_before = broder_test_location_authorization_requests();
            try testPermissionPage(web);
            o.release(try testJavaScript(web, "locate(false, true); 'started'"));
            try testPermissionResult(web, if (source_mode == 3 or source_mode == 4) "52.2297,21.0122,5" else "error:2");
            if (source_mode == 3) try std.testing.expectEqual(authorization_before + 1, broder_test_location_authorization_requests());
            if (source_mode == 3 or source_mode == 4) try std.testing.expect(broder_test_location_high_accuracy());
            try testLocationStopped();
        }
        broder_test_location_mode(0);

        // A new document must obey a changed setting, including watchPosition.
        try policies.set(w.store.db, .location, origin, .block);
        try testPermissionPage(web);
        o.release(try testJavaScript(web, "locate(); 'started'"));
        try testPermissionResult(web, "error:1");
        o.release(try testJavaScript(web, "locate(true); 'started'"));
        try testPermissionResult(web, "error:1");
        try std.testing.expect(w.dialog == null);
        try testPermissionQuery(web, "geolocation", "denied");
        // Real getUserMedia calls use WebKit's mock devices, never TCC or the
        // Mac's camera/microphone. Query state is unmasked after an API request.
        for ([_]policies.Kind{ .camera, .microphone }) |kind| {
            const name = @tagName(kind);
            var capture_script: [128]u8 = undefined;
            try policies.set(w.store.db, kind, origin, .block);
            o.release(try testJavaScript(web, try std.fmt.bufPrint(&capture_script, "capture('{s}'); 'started'", .{name})));
            try testPermissionResult(web, "NotAllowedError");
            try testPermissionQuery(web, name, "denied");
            try policies.set(w.store.db, kind, origin, .allow);
            try testPermissionPage(web);
            o.release(try testJavaScript(web, try std.fmt.bufPrint(&capture_script, "capture('{s}'); 'started'", .{name})));
            try testPermissionResult(web, "captured");
            try testPermissionQuery(web, name, "granted");
        }

        // Navigation, selection changes and closure each resolve retained
        // permission blocks exactly once, without persisting a dismissal.
        try policies.remove(w.store.db, origin);
        var cancelled = PermissionReply{};
        broder_test_permission_call(web, a.url(origin), null, 3, &cancelled, permissionReplied);
        try std.testing.expect(w.dialog != null);
        try load(w, w.selected().?, a.url("about:blank"));
        try cancelled.expect(2);
        try std.testing.expectEqual(policies.Decision.ask, try policies.get(w.store.db, .location, origin));
        var switched = PermissionReply{};
        broder_test_permission_call(web, a.url(origin), null, 3, &switched, permissionReplied);
        _ = try w.store.add(.web, a.url("about:blank"), true);
        try w.sync();
        try switched.expect(2);
        var background = PermissionReply{};
        broder_test_permission_call(web, a.url(origin), null, 3, &background, permissionReplied);
        try background.expect(2);
        try std.testing.expect(w.dialog == null);
        var insecure = PermissionReply{};
        broder_test_permission_call(w.web(), a.url("http://insecure.broder.test"), null, 3, &insecure, permissionReplied);
        try insecure.expect(2);
        var closed = PermissionReply{};
        broder_test_permission_call(w.web(), a.url(origin), null, 3, &closed, permissionReplied);
        broder_test_permission_visibility(w.native, false);
        closeWindow(w);
        try closed.expect(2);
        if (mode == .private) try std.testing.expectEqual(@as(i64, 0), try database.?.scalar("SELECT count(*) FROM permission_overrides", &.{}));
        // The regular window's decisions must not become private defaults.
        if (mode == .regular) try database.?.exec("DELETE FROM permission_sites; DELETE FROM settings WHERE key LIKE 'permission.%'");
    }
    try std.testing.expect(broder_test_desktop_isolated());
}

extern "c" fn broder_test_permission_call(Id, Id, Id, isize, ?*anyopaque, *const fn (?*anyopaque, isize) callconv(.c) void) void;
extern "c" fn broder_test_location_source(bool) bool;
extern "c" fn broder_test_location_mode(isize) void;
extern "c" fn broder_test_location_starts() usize;
extern "c" fn broder_test_location_stops() usize;
extern "c" fn broder_test_location_authorization_requests() usize;
extern "c" fn broder_test_location_high_accuracy() bool;
extern "c" fn broder_test_permission_visibility(Id, bool) void;
fn testLocationStopped() !void {
    const deadline = model.now() + 8;
    while (broder_test_location_starts() != broder_test_location_stops() and model.now() < deadline) pump();
    try std.testing.expectEqual(broder_test_location_starts(), broder_test_location_stops());
}
const PermissionReply = struct {
    calls: usize = 0,
    decision: isize = -1,
    fn expect(self: PermissionReply, decision: isize) !void {
        try std.testing.expectEqual(@as(usize, 1), self.calls);
        try std.testing.expectEqual(decision, self.decision);
    }
};
fn permissionReplied(context: ?*anyopaque, decision: isize) callconv(.c) void {
    const reply: *PermissionReply = @ptrCast(@alignCast(context.?));
    reply.calls += 1;
    reply.decision = decision;
}
fn permissionButton(parent: Id, title: []const u8) !Id {
    const children = send(parent, "subviews", Id, .{});
    for (0..send(children, "count", usize, .{})) |i| {
        const child = send(children, "objectAtIndex:", Id, .{i});
        if (send(child, "isKindOfClass:", bool, .{o.cls("NSButton")}) and eqText(send(child, "title", Id, .{}), title)) return child;
    }
    return error.PermissionButtonMissing;
}
fn testPermissionPrompt(w: *Window, origin: []const u8, request_type: isize, button: []const u8, expected: isize) !void {
    var reply = PermissionReply{};
    defer if (w.dialog != null) w.finishDialog(false);
    broder_test_permission_call(w.web(), a.url(origin), null, request_type, &reply, permissionReplied);
    try std.testing.expectEqual(@as(usize, 0), reply.calls);
    try std.testing.expect(w.dialog != null);
    try std.testing.expectEqualStrings(origin, o.text(w.dialog.?.origin));
    send(try permissionButton(w.surface, button), "performClick:", void, .{@as(Id, null)});
    try reply.expect(expected);
    try std.testing.expect(w.dialog == null);
}
var permission_fixture_sequence: usize = 0;
fn testPermissionPage(web: Id) !void {
    permission_fixture_sequence += 1;
    var title_buffer: [80]u8 = undefined;
    const title = try std.fmt.bufPrint(&title_buffer, "Website permissions fixture {d}", .{permission_fixture_sequence});
    var html_buffer: [4096]u8 = undefined;
    const html = try std.fmt.bufPrint(&html_buffer, "{s}<script>document.title='{s}'</script>", .{ @embedFile("fixtures/permissions.html"), title });
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(html), a.url("https://permissions.broder.test/page") });
    const deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), title) or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings(title, o.text(send(web, "title", Id, .{})));
    try std.testing.expect(!send(web, "isLoading", bool, .{}));
}
fn testNativePermissionQuery(web: Id, origin: []const u8, name: []const u8, expected: isize) !void {
    var reply = PermissionReply{};
    broder_test_permission_call(web, a.url(origin), str(name), -1, &reply, permissionReplied);
    try reply.expect(expected);
}
fn testPermissionQuery(web: Id, name: []const u8, expected: []const u8) !void {
    var buffer: [256]u8 = undefined;
    o.release(try testJavaScript(web, try std.fmt.bufPrint(&buffer, "checkPermission('{s}'); 'started'", .{name})));
    try testPermissionResult(web, expected);
}
fn testPermissionResult(web: Id, expected: []const u8) !void {
    const deadline = model.now() + 8;
    var result: Id = null;
    defer o.release(result);
    while (model.now() < deadline) {
        o.release(result);
        result = try testJavaScript(web, "window.result");
        if (eqText(result, expected)) return;
        pump();
    }
    try std.testing.expectEqualStrings(expected, o.text(result));
}

fn testNavigationMenu(web: Id, back: bool, forward: bool) !Id {
    try std.testing.expectEqual(back, send(web, "canGoBack", bool, .{}));
    try std.testing.expectEqual(forward, send(web, "canGoForward", bool, .{}));
    const menu = broder_test_context_menu(web, null, null, false);
    errdefer o.release(menu);
    try std.testing.expect(menu != null);
    // Auto-validation must not re-enable unavailable navigation commands.
    send(menu, "update", void, .{});
    try std.testing.expectEqual(@as(usize, 2), send(menu, "numberOfItems", usize, .{}));
    const first = send(menu, "itemAtIndex:", Id, .{@as(usize, 0)});
    const second = send(menu, "itemAtIndex:", Id, .{@as(usize, 1)});
    try std.testing.expectEqualStrings("Back", o.text(send(first, "title", Id, .{})));
    try std.testing.expectEqualStrings("Forward", o.text(send(second, "title", Id, .{})));
    try std.testing.expectEqual(back, send(first, "isEnabled", bool, .{}));
    try std.testing.expectEqual(forward, send(second, "isEnabled", bool, .{}));
    return menu;
}

extern "c" fn broder_test_menu_action_while_tracking(Id, usize) bool;
extern "c" fn broder_test_presented_window() Id;
extern "c" fn broder_test_window_presentation_count() usize;

test "context menu new windows request foreground after tracking ends" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = broder_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer broder_test_private_server_stop(server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const source = try makeWindowMode(null, a.url("about:blank#source"), true, mode, null);
        defer closeWindow(source);
        const source_tab = source.selected().?;
        for ([_][]const u8{ "/two", "/redirect", "/tab-loading" }) |path| {
            var buffer: [160]u8 = undefined;
            const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}{s}", .{ port, path }));
            const before_windows = windows.items.len;
            const before_presentations = broder_test_window_presentation_count();
            const menu = broder_test_context_menu(source_tab.web, null, url, false);
            try std.testing.expect(menu != null);
            // A real NSMenu action in AppKit's tracking mode. No website or
            // WindowServer input is needed to reproduce the ordering problem.
            const dispatched = broder_test_menu_action_while_tracking(menu, 1);
            o.release(menu);
            try std.testing.expect(dispatched);
            try std.testing.expectEqual(before_presentations, broder_test_window_presentation_count());
            const deadline = model.now() + 8;
            while ((windows.items.len == before_windows or broder_test_window_presentation_count() == before_presentations) and model.now() < deadline) pump();
            try std.testing.expectEqual(before_windows + 1, windows.items.len);
            const destination = windows.items[windows.items.len - 1];
            defer send(destination.native, "performClose:", void, .{@as(Id, null)});
            try std.testing.expectEqual(mode, destination.mode);
            try std.testing.expect(source.selected() == source_tab);
            if (mode == .private) try std.testing.expect(destination.storage_owner == source.storage_owner);
            try std.testing.expectEqual(before_presentations + 1, broder_test_window_presentation_count());
            try std.testing.expect(broder_test_presented_window() == destination.native);
            if (std.mem.eql(u8, path, "/tab-loading")) {
                while (!eqText(send(destination.web(), "title", Id, .{}), "Tab loading fixture") and model.now() < deadline) pump();
                try std.testing.expect(send(destination.web(), "isLoading", bool, .{}));
                o.release(try testJavaScript(destination.web(), "fetch('/tab-loading-release'); true"));
            }
            try waitForPath(destination.web(), if (std.mem.eql(u8, path, "/redirect")) "/target" else path);
            try std.testing.expect(broder_test_presented_window() == destination.native);
            try std.testing.expect(broder_test_desktop_isolated());
        }
        // Closing a requested window before tracking finishes must not let a
        // retained native window reopen or steal focus from a later request.
        const menu = broder_test_context_menu(source_tab.web, null, a.url("about:blank#queued"), false);
        defer o.release(menu);
        const before_presentations = broder_test_window_presentation_count();
        try std.testing.expect(broder_test_menu_action_while_tracking(menu, 1));
        const cancelled = windows.items[windows.items.len - 1];
        closeWindow(cancelled);
        try std.testing.expect(broder_test_menu_action_while_tracking(menu, 1));
        const surviving = windows.items[windows.items.len - 1];
        defer closeWindow(surviving);
        try std.testing.expect(surviving != cancelled);
        const deadline = model.now() + 2;
        while (broder_test_window_presentation_count() == before_presentations and model.now() < deadline) pump();
        try std.testing.expectEqual(before_presentations + 1, broder_test_window_presentation_count());
        try std.testing.expect(broder_test_presented_window() == surviving.native);
        try std.testing.expect(cancelled.closed);
        try std.testing.expect(broder_test_desktop_isolated());
    }
}

fn testWebMenus(w: *Window) !void {
    _ = try w.store.add(.web, null, true);
    try w.sync();
    const tab = w.selected().?;
    // Context-menu history starts with an unvisited WebView, without an
    // about:blank entry preceding the two real local navigation fixtures.
    try w.ensureWebView(tab);
    w.dismissPalette();
    try w.attach();
    const web = tab.web;
    const empty = try testNavigationMenu(web, false, false);
    o.release(empty);

    const plus = ui.native.id(w.new_tab_button.?);
    const plus_image = send(send(plus, "subviews", Id, .{}), "firstObject", Id, .{});
    try std.testing.expectEqual(o.Size{ .width = 16, .height = 16 }, native_ui.bounds(plus_image).size);
    try std.testing.expectEqual(native_ui.bounds(tab.cell.?.icon).size, native_ui.bounds(plus_image).size);
    try std.testing.expectEqualStrings("New Tab", o.text(send(plus, "accessibilityLabel", Id, .{})));
    _ = send(plus, "scrollRectToVisible:", bool, .{native_ui.bounds(plus)});
    try testClick(plus);
    try std.testing.expect(w.input != null and w.palette_embedded and w.web() == null);
    try perform(w, .close_tab);
    try std.testing.expect(w.selected() == tab);

    // Localized titles, tags, and identifiers must not leave duplicate native
    // navigation. Keep editing and Inspect Element objects/targets untouched.
    const proposed = o.new("NSMenu");
    defer o.release(proposed);
    _ = menuItem(proposed, "Weiter", "noop:", "", 0, 10);
    const old_back = menuItem(proposed, "Zurück", "noop:", "", 0, 0);
    send(old_back, "setIdentifier:", void, .{str("WKMenuItemIdentifierGoBack")});
    send(proposed, "addItem:", void, .{send(o.cls("NSMenuItem"), "separatorItem", Id, .{})});
    const copy = menuItem(proposed, "Copy", "copy:", "", 0, 8);
    send(copy, "setTarget:", void, .{web});
    const inspect = menuItem(proposed, "Inspect Element", "inspectElement:", "", 0, 0);
    send(inspect, "setIdentifier:", void, .{str("WKMenuItemIdentifierInspectElement")});
    send(inspect, "setTarget:", void, .{web});
    const clicked_node = str("native hit-test node");
    send(inspect, "setRepresentedObject:", void, .{clicked_node});
    const page = broder_test_context_menu(web, proposed, null, false);
    defer o.release(page);
    try std.testing.expectEqual(@as(usize, 5), send(page, "numberOfItems", usize, .{}));
    try std.testing.expect(send(page, "itemAtIndex:", Id, .{@as(usize, 3)}) == copy);
    try std.testing.expect(send(page, "itemAtIndex:", Id, .{@as(usize, 4)}) == inspect);
    try std.testing.expect(send(inspect, "target", Id, .{}) == web);
    try std.testing.expect(send(inspect, "action", o.Sel, .{}) == o.sel("inspectElement:"));
    try std.testing.expect(send(inspect, "representedObject", Id, .{}) == clicked_node);

    const link = broder_test_context_menu(web, proposed, a.url("about:blank#clicked-link"), false);
    defer o.release(link);
    try std.testing.expectEqual(@as(usize, 2), send(link, "numberOfItems", usize, .{}));
    try std.testing.expectEqualStrings("Open Link in New Tab", o.text(send(send(link, "itemAtIndex:", Id, .{@as(usize, 0)}), "title", Id, .{})));
    try std.testing.expectEqualStrings("Open Link in New Window", o.text(send(send(link, "itemAtIndex:", Id, .{@as(usize, 1)}), "title", Id, .{})));
    try std.testing.expect(!send(link, "allowsContextMenuPlugIns", bool, .{}));
    const later_link = broder_test_context_menu(web, null, a.url("about:blank#other-link"), false);
    defer o.release(later_link);
    const before_tabs = w.tabs.items.len;
    send(link, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
    try std.testing.expectEqual(before_tabs + 1, w.tabs.items.len);
    try std.testing.expect(w.selected() == tab);
    try std.testing.expectEqualStrings("about:blank#clicked-link", o.text(w.tabs.items[w.tabs.items.len - 1].url));
    const before_windows = windows.items.len;
    send(link, "performActionForItemAtIndex:", void, .{@as(usize, 1)});
    try std.testing.expectEqual(before_windows + 1, windows.items.len);
    const new_window = windows.items[windows.items.len - 1];
    try std.testing.expectEqualStrings("about:blank#clicked-link", o.text(new_window.selected().?.url));
    const other_window_link = broder_test_context_menu(new_window.web(), null, a.url("about:blank#owning-window"), false);
    defer o.release(other_window_link);
    send(other_window_link, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
    try std.testing.expectEqual(@as(usize, 2), new_window.tabs.items.len);
    try std.testing.expectEqualStrings("about:blank#owning-window", o.text(new_window.tabs.items[1].url));
    try std.testing.expectEqual(before_tabs + 1, w.tabs.items.len);
    send(new_window.native, "performClose:", void, .{@as(Id, null)});
    const editable = broder_test_context_menu(web, proposed, a.url("https://broder.test/editable-link"), true);
    defer o.release(editable);
    try std.testing.expectEqual(@as(usize, 5), send(editable, "numberOfItems", usize, .{}));
    try std.testing.expect(send(editable, "itemAtIndex:", Id, .{@as(usize, 3)}) == copy);

    broder_test_clipboard_install(true);
    defer broder_test_clipboard_install(false);
    const pasteboard = send(o.cls("NSPasteboard"), "generalPasteboard", Id, .{});
    const media_cases = .{
        .{ "Copy Image URL", "https://broder.test/image%20one.png?size=2#image", @as(isize, 0) },
        .{ "Copy Video URL", "https://broder.test/movie.mp4?token=123#t=2", @as(isize, 2) },
        .{ "Copy Audio URL", "https://broder.test/sound.ogg?token=456#audio", @as(isize, 1) },
    };
    inline for (media_cases) |case| {
        const url = a.url(case[1]);
        const image = if (case[2] == 0) url else null;
        const media = if (case[2] != 0) url else null;
        for ([_]bool{ false, true }) |linked| {
            const menu = broder_test_context_media_menu(web, if (linked) null else proposed, if (linked) a.url("about:blank#media-link") else null, image, media, case[2], false);
            defer o.release(menu);
            send(menu, "update", void, .{});
            const item = send(menu, "itemWithTitle:", Id, .{str(case[0])});
            // Each production request supplies a fresh proposed menu. Reuse
            // this native-item fixture without keeping the previous Copy item.
            defer if (!linked and item != null) send(menu, "removeItem:", void, .{item});
            try std.testing.expect(item != null and send(item, "isEnabled", bool, .{}));
            try std.testing.expect(!send(item, "isHidden", bool, .{}));
            try std.testing.expectEqual(@as(usize, if (linked) 3 else 6), send(menu, "numberOfItems", usize, .{}));
            if (linked) {
                try std.testing.expectEqualStrings("Open Link in New Tab", o.text(send(send(menu, "itemAtIndex:", Id, .{@as(usize, 0)}), "title", Id, .{})));
            } else {
                try std.testing.expect(send(menu, "itemAtIndex:", Id, .{@as(usize, 3)}) == copy);
                try std.testing.expect(send(menu, "itemAtIndex:", Id, .{@as(usize, 4)}) == inspect);
            }
            // A later hit and another selected tab must not change this URL.
            const later = broder_test_context_media_menu(web, null, null, a.url("https://broder.test/later.png"), null, 0, false);
            o.release(later);
            try w.store.select(w.tabs.items[w.tabs.items.len - 1].id);
            try w.sync();
            const index = send(menu, "indexOfItem:", isize, .{item});
            send(menu, "performActionForItemAtIndex:", void, .{index});
            try std.testing.expectEqualStrings(case[1], o.text(send(pasteboard, "stringForType:", Id, .{str("public.utf8-plain-text")})));
        }
    }
    try w.store.select(tab.id);
    try w.sync();

    // Real document navigations exercise WebKit's back/forward list and its
    // native navigation actions without depending on any external website.
    const manager = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(manager, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(manager, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(manager, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    const one = send(directory, "URLByAppendingPathComponent:", Id, .{str("one.html")});
    const two = send(directory, "URLByAppendingPathComponent:", Id, .{str("two.html")});
    const three = send(directory, "URLByAppendingPathComponent:", Id, .{str("three.html")});
    for ([_]Id{ one, two, three }) |url| {
        const html = str("<!doctype html><title>Context menu fixture</title><h1 id=target>Inspect this element</h1>");
        try std.testing.expect(send(html, "writeToURL:atomically:encoding:error:", bool, .{ url, true, @as(usize, 4), @as(Id, null) }));
        _ = send(web, "loadFileURL:allowingReadAccessToURL:", Id, .{ url, directory });
        try waitForPath(web, o.text(send(url, "path", Id, .{})));
    }
    const last = try testNavigationMenu(web, true, false);
    defer o.release(last);
    send(last, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
    try waitForPath(web, o.text(send(two, "path", Id, .{})));
    const middle = try testNavigationMenu(web, true, true);
    defer o.release(middle);
    send(middle, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
    try waitForPath(web, o.text(send(one, "path", Id, .{})));
    const first = try testNavigationMenu(web, false, true);
    defer o.release(first);
    send(first, "performActionForItemAtIndex:", void, .{@as(usize, 1)});
    try waitForPath(web, o.text(send(two, "path", Id, .{})));

    const develop = send(send(send(application, "mainMenu", Id, .{}), "itemWithTitle:", Id, .{str("Develop")}), "submenu", Id, .{});
    try std.testing.expect(develop != null);
    const inspector_item = send(develop, "itemAtIndex:", Id, .{@as(usize, 0)});
    try std.testing.expectEqualStrings("Show Web Inspector", o.text(send(inspector_item, "title", Id, .{})));
    try std.testing.expectEqualStrings("i", o.text(send(inspector_item, "keyEquivalent", Id, .{})));
    try std.testing.expectEqual(command | option, send(inspector_item, "keyEquivalentModifierMask", usize, .{}));
    try perform(w, .settings);
    send(develop, "update", void, .{});
    try std.testing.expect(!send(inspector_item, "isEnabled", bool, .{}));
    try w.store.select(tab.id);
    try w.sync();
    send(develop, "update", void, .{});
    try std.testing.expect(send(inspector_item, "isEnabled", bool, .{}));
    const preferences = send(send(web, "configuration", Id, .{}), "preferences", Id, .{});
    try std.testing.expect(send(preferences, "_developerExtrasEnabled", bool, .{}));
    const viewport = native_ui.bounds(web);
    const time_origin = try testJavaScript(web, "String(performance.timeOrigin)");
    defer o.release(time_origin);
    // Refuse to exercise show unless the native window suppression is active.
    try std.testing.expect(broder_test_inspector_guard_ready());
    const inspector = o.retain(web_inspector.get(web));
    defer o.release(inspector);
    try std.testing.expect(inspector != null);
    try std.testing.expect(try testShortcut(w, "i", command | option, 34));
    var frontend: Id = null;
    const inspected = model.now() + 12;
    while (model.now() < inspected) {
        frontend = send(inspector, "extensionHostWebView", Id, .{});
        if (frontend != null and send(frontend, "window", Id, .{}) != null and eqText(send(send(frontend, "URL", Id, .{}), "lastPathComponent", Id, .{}), "Main.html") and !send(frontend, "isLoading", bool, .{}) and send(inspector, "isConnected", bool, .{})) break;
        pump();
    }
    try std.testing.expect(frontend != null and send(inspector, "isConnected", bool, .{}));
    try std.testing.expectEqualStrings("Main.html", o.text(send(send(frontend, "URL", Id, .{}), "lastPathComponent", Id, .{})));
    try std.testing.expect(send(frontend, "window", Id, .{}) != null and send(frontend, "window", Id, .{}) != w.native);
    try std.testing.expect(broder_test_inspector_presentation_attempted());
    try std.testing.expectEqual(viewport, native_ui.bounds(web));
    try std.testing.expect(send(web, "window", Id, .{}) == w.native);
    const after_origin = try testJavaScript(web, "String(performance.timeOrigin)");
    defer o.release(after_origin);
    try std.testing.expect(eq(time_origin, after_origin));
    try std.testing.expect(send(inspector, "delegate", Id, .{}) == delegate);
    const before_inspector_windows = windows.items.len;
    const opened = try testJavaScript(frontend, "InspectorFrontendHost.openURLExternally('about:blank#inspector-resource'); true");
    o.release(opened);
    const open_deadline = model.now() + 8;
    while (windows.items.len == before_inspector_windows and model.now() < open_deadline) pump();
    try std.testing.expectEqual(before_inspector_windows + 1, windows.items.len);
    const inspector_window = windows.items[windows.items.len - 1];
    try std.testing.expectEqualStrings("about:blank#inspector-resource", o.text(inspector_window.selected().?.url));
    try std.testing.expectEqual(w.mode, inspector_window.mode);
    send(inspector_window.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(broder_test_desktop_isolated());
    try w.store.close(tab.id);
    try w.sync();
    const closed = model.now() + 8;
    while (send(inspector, "isConnected", bool, .{}) and model.now() < closed) pump();
    try std.testing.expect(!send(inspector, "isConnected", bool, .{}));
    try std.testing.expect(!send(inspector, "isVisible", bool, .{}));
    try std.testing.expect(send(inspector, "delegate", Id, .{}) == null);
}

fn waitForPath(web: Id, path: []const u8) !void {
    const deadline = model.now() + 8;
    while ((!eqText(send(send(web, "URL", Id, .{}), "path", Id, .{}), path) or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings(path, o.text(send(send(web, "URL", Id, .{}), "path", Id, .{})));
    try std.testing.expect(!send(web, "isLoading", bool, .{}));
}

fn snapshot(w: *Window, path: []const u8) !void {
    send(w.native, "displayIfNeeded", void, .{});
    try snapshotRegion(w.root, native_ui.bounds(w.root), path);
}

fn snapshotRegion(view: Id, rect: o.Rect, path: []const u8) !void {
    send(view, "displayIfNeeded", void, .{});
    const bitmap = send(view, "bitmapImageRepForCachingDisplayInRect:", Id, .{rect});
    send(view, "cacheDisplayInRect:toBitmapImageRep:", void, .{ rect, bitmap });
    const properties = o.new("NSDictionary");
    defer o.release(properties);
    const data = send(bitmap, "representationUsingType:properties:", Id, .{ @as(usize, 4), properties });
    try std.testing.expect(send(data, "writeToFile:atomically:", bool, .{ str(path), true }));
}

extern "c" fn broder_test_icon_fetch(Id, ?*anyopaque, *const fn (?*anyopaque, Id) callconv(.c) void) Id;
extern "c" fn broder_test_icons_start(Id) void;
extern "c" fn broder_test_icons_stop() void;
extern "c" fn broder_test_icon_requests() c_int;
extern "c" fn broder_test_prepare(Id, bool) void;
extern "c" fn broder_test_desktop_isolated() bool;
extern "c" fn broder_test_click(Id, f64, f64, Id, usize) bool;
extern "c" fn broder_test_key(Id, [*:0]const u8, usize, u16) bool;
fn testClick(control_: Id) !void {
    const bounds = native_ui.bounds(control_);
    try std.testing.expect(broder_test_click(control_, bounds.origin.x + bounds.size.width / 2, bounds.origin.y + bounds.size.height / 2, control_, 0));
}
extern "c" fn broder_test_key_event(Id, [*:0]const u8, usize, u16) Id;
fn testShortcut(w: *Window, chars: [*:0]const u8, modifiers: usize, code: u16) !bool {
    const event = broder_test_key_event(w.native, chars, modifiers, code);
    defer o.release(event);
    return send(w.native, "performKeyEquivalent:", bool, .{event});
}
extern "c" fn broder_evaluate(Id, Id, ?*anyopaque, *const fn (?*anyopaque, Id, Id) callconv(.c) void) void;
const Evaluation = struct { done: bool = false, failed: bool = false, result: Id = null };
fn evaluated(context: ?*anyopaque, result: Id, error_: Id) callconv(.c) void {
    const e: *Evaluation = @ptrCast(@alignCast(context.?));
    e.* = .{ .done = true, .failed = error_ != null, .result = o.retain(result) };
}
fn pump() void {
    const runloop = send(o.cls("NSRunLoop"), "currentRunLoop", Id, .{});
    const until = send(o.cls("NSDate"), "dateWithTimeIntervalSinceNow:", Id, .{@as(f64, 0.01)});
    _ = send(runloop, "runMode:beforeDate:", bool, .{ str("kCFRunLoopDefaultMode"), until });
}

extern "c" fn broder_test_clock() f64;
fn benchmarkPalette(w: *Window) !void {
    std.debug.print("PALETTE_MODE hidden={any} render=update_and_displayIfNeeded\n", .{hiddenTests()});
    const db = w.store.db;
    const queries = [_][]const u8{ "", "e", "ex", "exa", "example", "example 9", "zz-no-such-page-zz", "example 9", "example", "exa", "ex", "" };
    for ([_]usize{ 1000, 10000, 100000 }) |count| {
        try db.exec("DELETE FROM visits");
        var buffer: [1024]u8 = undefined;
        const insert = try std.fmt.bufPrint(&buffer, "WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i < {d}) INSERT INTO visits(url,title,visited_at) SELECT 'https://example.test/page/' || i,'Example page ' || i,i FROM n", .{count});
        try db.execute(insert, &.{});
        try db.exec("VACUUM");
        const bytes = try db.scalar("PRAGMA page_count", &.{}) * try db.scalar("PRAGMA page_size", &.{});
        std.debug.print("PALETTE_STORAGE visits={d} database_bytes={d}\n", .{ count, bytes });
        var query_ms: [24]f64 = undefined;
        var render_ms: [24]f64 = undefined;
        var total_ms: [24]f64 = undefined;
        // One complete warmup, then two measured typing/backspace sequences.
        for (0..3) |pass| for (queries, 0..) |query, i| {
            const pool = o.pool();
            ui.native.textField(w.input).setText(query);
            const began = broder_test_clock();
            try w.filterResults();
            const searched = broder_test_clock();
            w.renderResults();
            send(w.native, "displayIfNeeded", void, .{});
            const finished = broder_test_clock();
            if (pass == 2) std.debug.print("PALETTE_QUERY query={s} query_ms={d:.3} render_ms={d:.3}\n", .{ query, (searched - began) * 1000, (finished - searched) * 1000 });
            if (pass > 0) {
                const index = (pass - 1) * queries.len + i;
                query_ms[index] = (searched - began) * 1000;
                render_ms[index] = (finished - searched) * 1000;
                total_ms[index] = (finished - began) * 1000;
            }
            o.release(pool);
        };
        inline for (.{ .{ "query", &query_ms }, .{ "render", &render_ms }, .{ "total", &total_ms } }) |entry| {
            std.mem.sort(f64, entry[1], {}, struct {
                fn less(_: void, x: f64, y: f64) bool {
                    return x < y;
                }
            }.less);
            std.debug.print("PALETTE_BENCH visits={d} stage={s} median_ms={d:.3} p95_ms={d:.3} max_ms={d:.3} samples=24\n", .{ count, entry[0], (entry[1][11] + entry[1][12]) / 2, entry[1][22], entry[1][23] });
        }
    }
    try benchmarkScans(w);
}
fn benchmarkScans(w: *Window) !void {
    const queries = [_][]const u8{ "absentneedle", "example", "cafe", "é", "ＴＹＰＥ" };
    for ([_]bool{ false, true }) |unicode| {
        if (unicode) try w.store.db.exec("UPDATE visits SET title='Café Ｔｙｐｅ—safe page '||id");
        for (queries) |query| {
            var samples: [5]f64 = undefined;
            for (0..6) |pass| {
                const pool = o.pool();
                ui.native.textField(w.input).setText(query);
                const began = broder_test_clock();
                try w.filterResults();
                const finished = broder_test_clock();
                if (pass > 0) samples[pass - 1] = (finished - began) * 1000;
                o.release(pool);
            }
            std.mem.sort(f64, &samples, {}, struct {
                fn less(_: void, x: f64, y: f64) bool {
                    return x < y;
                }
            }.less);
            std.debug.print("PALETTE_SCAN visits=100000 unicode={any} query={s} median_ms={d:.3} max_ms={d:.3} samples=5\n", .{ unicode, query, samples[2], samples[4] });
        }
    }
}

extern "c" fn broder_test_cookie_set(Id, [*:0]const u8) bool;
extern "c" fn broder_test_cookie_has(Id, [*:0]const u8) c_int;
extern "c" fn broder_test_private_download() Id;
fn websiteData(web: Id) Id {
    return send(send(web, "configuration", Id, .{}), "websiteDataStore", Id, .{});
}
fn testPrivateWindows(regular: *Window) !void {
    _ = try regular.store.add(.web, a.url("about:blank"), true);
    try regular.sync();
    regular.dismissPalette();
    const disk = regular.store.db;
    const regular_windows = try disk.scalar("SELECT count(*) FROM windows", &.{});
    const regular_visits = try disk.scalar("SELECT count(*) FROM visits", &.{});
    const before_private = windows.items.len;
    try std.testing.expect(try testShortcut(regular, "N", command | shift, 45));
    try std.testing.expectEqual(before_private + 1, windows.items.len);
    const private = windows.items[windows.items.len - 1];
    try std.testing.expectEqual(Window.Mode.private, private.mode);
    try std.testing.expectEqualStrings("Broder — Private Browsing", o.text(send(private.native, "title", Id, .{})));
    defer if (!private.closed) send(private.native, "performClose:", void, .{@as(Id, null)});
    const separate = try makeWindowMode(null, null, true, .private, null);
    defer if (!separate.closed) send(separate.native, "performClose:", void, .{@as(Id, null)});
    // A separately requested private window starts clean; related windows inherit.
    try std.testing.expect(private.store.db.handle != disk.handle);
    try std.testing.expect(private.store.db.handle != separate.store.db.handle);
    try std.testing.expect(!send(private.storage_owner.?.engine_storage.?.userdata, "isPersistent", bool, .{}));
    try std.testing.expect(private.storage_owner.?.engine_storage.?.userdata != separate.storage_owner.?.engine_storage.?.userdata);
    try std.testing.expect(send(websiteData(regular.web()), "isPersistent", bool, .{}));
    const files = try private.store.db.query("PRAGMA database_list", &.{});
    {
        defer files.deinit();
        while (try files.next()) try std.testing.expectEqualStrings("", files.text(2));
    }
    try std.testing.expectEqual(@as(i64, 2), try private.store.db.scalar("PRAGMA temp_store", &.{}));
    try std.testing.expect(broder_test_cookie_set(private.storage_owner.?.engine_storage.?.userdata, "private-secret"));
    try std.testing.expectEqual(@as(c_int, 1), broder_test_cookie_has(private.storage_owner.?.engine_storage.?.userdata, "private-secret"));
    try std.testing.expectEqual(@as(c_int, 0), broder_test_cookie_has(separate.storage_owner.?.engine_storage.?.userdata, "private-secret"));
    try std.testing.expectEqual(@as(c_int, 0), broder_test_cookie_has(websiteData(regular.web()), "private-secret"));

    private.owned_icons.fetch = broder_test_icon_fetch;
    const source = private.selected().?;
    try std.testing.expect(source.web == null and private.palette_embedded);
    try load(private, source, a.url("about:blank"));
    _ = send(source.web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Private sentinel</title><link rel=icon href=https://broder.test/private-only.png><h1>Private fixture</h1>"), a.url("https://private.broder.test/sentinel") });
    const deadline = model.now() + 8;
    while ((!eqText(send(source.web, "title", Id, .{}), "Private sentinel") or send(source.web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Private sentinel", o.text(send(source.web, "title", Id, .{})));
    // Exercise the same completion/recording path as ordinary browsing.
    didFinish(delegate, o.sel("webView:didFinishNavigation:"), source.web, null);
    try std.testing.expect(try private.store.db.scalar("SELECT count(*) FROM visits WHERE title='Private sentinel'", &.{}) > 0);
    const stored = try testJavaScript(source.web, "localStorage.setItem('private-sentinel','secret'); localStorage.getItem('private-sentinel')");
    defer o.release(stored);
    try std.testing.expectEqualStrings("secret", o.text(stored));
    const icon_deadline = model.now() + 8;
    while (source.favicon == null and model.now() < icon_deadline) pump();
    try std.testing.expect(source.favicon != null);
    try std.testing.expect(private.owned_icons.entries.items.len > 0);
    try std.testing.expectEqual(@as(usize, 0), separate.owned_icons.entries.items.len);
    for (icon_cache.entries.items) |entry| try std.testing.expect(!eqText(entry.key, "https://broder.test/private-only.png"));
    separate.owned_icons.fetch = broder_test_icon_fetch;
    try load(separate, separate.selected().?, a.url("about:blank"));
    _ = send(separate.web(), "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Separate private root</title><link rel=icon href=https://broder.test/private-only.png>"), a.url("https://private.broder.test/other") });
    const separate_deadline = model.now() + 8;
    while ((!eqText(send(separate.web(), "title", Id, .{}), "Separate private root") or send(separate.web(), "isLoading", bool, .{})) and model.now() < separate_deadline) pump();
    try std.testing.expectEqualStrings("Separate private root", o.text(send(separate.web(), "title", Id, .{})));
    const isolated_storage = try testJavaScript(separate.web(), "localStorage.getItem('private-sentinel') || ''");
    defer o.release(isolated_storage);
    try std.testing.expectEqualStrings("", o.text(isolated_storage));
    const separate_icon_deadline = model.now() + 8;
    while (separate.selected().?.favicon == null and model.now() < separate_icon_deadline) pump();
    try std.testing.expect(separate.selected().?.favicon != null);
    // Identical icon URLs in independent groups are fetched and decoded separately.
    try std.testing.expect(separate.selected().?.favicon != source.favicon);
    for (icon_cache.entries.items) |entry| try std.testing.expect(!eqText(entry.key, "https://broder.test/private-only.png"));

    const closed = try private.store.add(.web, null, true);
    try private.store.db.execute("UPDATE tabs SET url='https://private.broder.test/closed',title='Closed private sentinel' WHERE id=?", &.{value(closed)});
    try private.store.close(closed);
    const reopened_tab = try private.store.reopen();
    try std.testing.expect(reopened_tab != null);
    try std.testing.expectEqualStrings("https://private.broder.test/closed", o.text(try private.store.db.string("SELECT url FROM tabs WHERE id=?", &.{value(reopened_tab)})));
    // Remove the fixture before sync to avoid contacting any external server.
    try private.store.close(reopened_tab);
    try private.store.select(source.id);
    try private.sync();
    try policies.set(private.store.db, .camera, "https://private.broder.test", .allow);
    try model.setZoom(private.store.db, a.url("https://private.broder.test"), 1.5);
    try std.testing.expectEqual(policies.Decision.ask, try policies.get(disk, .camera, "https://private.broder.test"));
    try std.testing.expectEqual(@as(f64, 1), try model.zoom(separate.store.db, a.url("https://private.broder.test")));
    const results = try regular.store.search("Private sentinel");
    {
        defer results.deinit();
        try std.testing.expect(!try results.next());
    }

    // Context-menu child window retains private storage and survives its parent.
    const menu = broder_test_context_menu(source.web, null, a.url("about:blank#private-child"), false);
    defer o.release(menu);
    send(menu, "performActionForItemAtIndex:", void, .{@as(usize, 1)});
    const child = windows.items[windows.items.len - 1];
    defer if (!child.closed) send(child.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(child.store.db.handle == private.store.db.handle);
    try std.testing.expect(websiteData(child.web()) == websiteData(source.web));
    try std.testing.expectEqual(Window.Mode.private, child.mode);
    try std.testing.expect(child.storage_owner == private);
    try std.testing.expect(child.iconCache() == private.iconCache());
    const child_results = try separate.store.search("Private sentinel");
    {
        defer child_results.deinit();
        while (try child_results.next()) try std.testing.expect(!std.mem.eql(u8, child_results.text(4), "tab"));
    }
    const config = o.new("WKWebViewConfiguration");
    defer o.release(config);
    const popup = createWeb(delegate, o.sel("webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"), source.web, config, null, null);
    try std.testing.expect(popup != null);
    try std.testing.expect(websiteData(popup) == websiteData(source.web));

    // Move the actual live web view; don't reload it or lose its DOM/storage.
    const original_web = source.web;
    try moveTab(private, 0);
    const moved = windows.items[windows.items.len - 1];
    defer if (!moved.closed) send(moved.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(moved.web() == original_web);
    // Inspector resources follow the inspected view after a move and inherit
    // its private session, even when another regular window is active.
    const moved_inspector = web_inspector.get(original_web);
    try std.testing.expect(send(moved_inspector, "delegate", Id, .{}) == delegate);
    send(delegate, "windowDidBecomeKey:", void, .{send(o.cls("NSNotification"), "notificationWithName:object:", Id, .{ str("NSWindowDidBecomeKeyNotification"), regular.native })});
    const before_inspector_windows = windows.items.len;
    send(send(moved_inspector, "delegate", Id, .{}), "inspector:openURLExternally:", void, .{ moved_inspector, a.url("about:blank#private-inspector-resource") });
    try std.testing.expectEqual(before_inspector_windows + 1, windows.items.len);
    const resource_window = windows.items[windows.items.len - 1];
    try std.testing.expectEqualStrings("about:blank#private-inspector-resource", o.text(resource_window.selected().?.url));
    try std.testing.expectEqual(Window.Mode.private, resource_window.mode);
    try std.testing.expect(resource_window.store.db.handle == moved.store.db.handle);
    try std.testing.expect(websiteData(resource_window.web()) == websiteData(original_web));
    send(resource_window.native, "performClose:", void, .{@as(Id, null)});
    const still_stored = try testJavaScript(moved.web(), "localStorage.getItem('private-sentinel')");
    defer o.release(still_stored);
    try std.testing.expectEqualStrings("secret", o.text(still_stored));
    const download = broder_test_private_download();
    defer o.release(download);
    becameDownload(delegate, o.sel("webView:navigationAction:didBecomeDownload:"), moved.web(), null, download);
    try std.testing.expectEqual(@as(i64, 1), try moved.store.db.scalar("SELECT count(*) FROM downloads WHERE source LIKE '%secret-download'", &.{}));
    try std.testing.expectEqual(@as(i64, 0), try disk.scalar("SELECT count(*) FROM downloads WHERE source LIKE '%secret-download'", &.{}));
    downloadFinished(delegate, o.sel("downloadDidFinish:"), download);
    try moved.store.select(source.id);
    try moved.sync();

    send(private.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(private.downloadManager() == null);
    try std.testing.expectEqual(@as(c_int, 1), broder_test_cookie_has(websiteData(child.web()), "private-secret"));
    try std.testing.expect(try child.store.db.scalar("SELECT count(*) FROM visits", &.{}) > 0);
    try std.testing.expectEqual(regular_windows, try disk.scalar("SELECT count(*) FROM windows", &.{}));
    try std.testing.expectEqual(regular_visits, try disk.scalar("SELECT count(*) FROM visits", &.{}));
    try std.testing.expectEqual(@as(i64, 0), try disk.scalar("SELECT count(*) FROM tabs WHERE url LIKE '%private.broder.test%'", &.{}));
    send(child.native, "performClose:", void, .{@as(Id, null)});
    try testPrivateDownload(moved, disk);
    try std.testing.expectEqual(@as(usize, 0), private.storage_users);
    try std.testing.expect(private.engine_storage == null and private.owned_downloads == null);
    try std.testing.expectEqual(@as(usize, 0), private.owned_icons.entries.items.len);
    try std.testing.expectError(error.InvalidParentWindow, makeWindowMode(null, null, true, .private, private));
    const fresh = try makeWindowMode(null, null, true, .private, null);
    defer send(fresh.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expectEqual(@as(c_int, 0), broder_test_cookie_has(fresh.storage_owner.?.engine_storage.?.userdata, "private-secret"));
    try std.testing.expectEqual(@as(i64, 0), try fresh.store.db.scalar("SELECT count(*) FROM visits", &.{}));
    try std.testing.expect(try fresh.store.reopen() == null);
    if (getenv("BRODER_SNAPSHOT")) |path| {
        var screenshot_path: [4096]u8 = undefined;
        try snapshot(fresh, try std.fmt.bufPrint(&screenshot_path, "{s}.private.png", .{std.mem.span(path)}));
        try fresh.presentPalette(false);
        try snapshot(fresh, try std.fmt.bufPrint(&screenshot_path, "{s}.private-palette.png", .{std.mem.span(path)}));
        fresh.dismissPalette();
        // Capture each built-in surface with the same chrome in both modes.
        for ([_]Window.Mode{ .regular, .private }) |mode| {
            const preview = try makeWindowMode(null, null, false, mode, null);
            defer send(preview.native, "performClose:", void, .{@as(Id, null)});
            try snapshot(preview, try std.fmt.bufPrint(&screenshot_path, "{s}.{s}-empty.png", .{ std.mem.span(path), @tagName(mode) }));
            for ([_]model.Kind{ .web, .history, .settings, .downloads }) |kind| {
                _ = try preview.store.add(kind, null, true);
                try preview.sync();
                try snapshot(preview, try std.fmt.bufPrint(&screenshot_path, "{s}.{s}-{s}.png", .{ std.mem.span(path), @tagName(mode), @tagName(kind) }));
            }
        }
    }
    try std.testing.expect(broder_test_desktop_isolated());
}

extern "c" fn broder_test_private_server_start(*c_int) Id;
extern "c" fn broder_test_private_server_stop(Id) void;
extern "c" fn broder_test_context_download(Id, Id) bool;
fn testPrivateDownload(w: *Window, regular: sql.Database) !void {
    const source_web = w.web();
    var port: c_int = 0;
    const server = broder_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer broder_test_private_server_stop(server);
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    try w.store.db.setSetting("downloads.directory", a.absolute(directory));
    var buffer: [128]u8 = undefined;
    const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/download", .{port}));
    try load(w, w.selected().?, url);
    const deadline = model.now() + 10;
    while (try w.store.db.scalar("SELECT count(*) FROM downloads WHERE source=? AND status='completed'", &.{value(str(a.absolute(url)))}) == 0 and model.now() < deadline) pump();
    const destination = try w.store.db.string("SELECT destination FROM downloads WHERE source=? AND status='completed'", &.{value(str(a.absolute(url)))});
    try std.testing.expect(destination != null);
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT received_bytes=21 AND total_bytes=21 AND fraction=1 FROM downloads WHERE source=? AND status='completed'", &.{value(str(a.absolute(url)))}));
    const saved = o.retain(a.url(o.text(destination)));
    defer o.release(saved);
    const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{saved});
    const content = send(send(o.cls("NSString"), "alloc", Id, .{}), "initWithData:encoding:", Id, .{ data, @as(usize, 4) });
    defer o.release(content);
    try std.testing.expectEqualStrings("Broder download test\n", o.text(content));
    try std.testing.expectEqual(@as(i64, 0), try regular.scalar("SELECT count(*) FROM downloads WHERE source=?", &.{value(str(a.absolute(url)))}));
    try w.store.db.execute("INSERT INTO downloads(id,source,name,status,started_at) VALUES ('retry-private',?,'report','failed',0)", &.{value(str(a.absolute(url)))});
    const button = w.ui_scope.button(v(w.content), .{ .identifier = "retry-private" });
    retryDownload(w, button);
    const retried_deadline = model.now() + 10;
    while (!eqText(try w.store.db.string("SELECT status FROM downloads WHERE id='retry-private'", &.{}), "completed") and model.now() < retried_deadline) pump();
    try std.testing.expectEqualStrings("completed", o.text(try w.store.db.string("SELECT status FROM downloads WHERE id='retry-private'", &.{})));
    try std.testing.expect(websiteData(w.storage_owner.?.owned_download_host) == websiteData(source_web));
    try std.testing.expect(!send(websiteData(w.storage_owner.?.owned_download_host), "isPersistent", bool, .{}));
    send(w.native, "performClose:", void, .{@as(Id, null)});
    // Closing private storage forgets the record but never deletes saved files.
    try std.testing.expect(send(files, "fileExistsAtPath:", bool, .{send(saved, "path", Id, .{})}));
}

fn testDownloadInitiation() !void {
    download_manager = .{ .db = database.?, .delegate = delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    defer {
        download_manager.?.deinit();
        download_manager = null;
    }
    var port: c_int = 0;
    const server = broder_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer broder_test_private_server_stop(server);
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        w.dismissPalette();
        // The selected destination need not exist yet.
        const download_directory = send(directory, "URLByAppendingPathComponent:", Id, .{str(@tagName(mode))});
        try w.store.db.setSetting("downloads.directory", a.absolute(download_directory));
        var buffer: [128]u8 = undefined;
        const page_url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/download-page", .{port}));
        try load(w, w.selected().?, page_url);
        try waitForPath(w.web(), "/download-page");
        const source = w.selected().?;
        const web = source.web;
        // Context-menu downloads use a separate WebKit delegate callback.
        // Deliver real image transfers through that registered selector.
        const image_url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/download-image.png", .{port}));
        for (0..2) |attempt| {
            try w.store.select(source.id);
            try w.sync();
            const before = try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{});
            try std.testing.expect(broder_test_context_download(web, image_url));
            const deadline = model.now() + 8;
            while (try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}) == before and model.now() < deadline) pump();
            try std.testing.expectEqual(before + 1, try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}));
            try std.testing.expectEqual(model.Kind.downloads, w.selected().?.kind);
            try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM tabs WHERE window_id=? AND kind='downloads'", &.{value(w.store.window)}));
            const destination = a.url(o.text(try w.store.db.string("SELECT destination FROM downloads WHERE source=? ORDER BY started_at DESC LIMIT 1", &.{value(str(a.absolute(image_url)))})));
            try std.testing.expectEqualStrings(if (attempt == 0) "download-image.png" else "download-image (1).png", o.text(send(destination, "lastPathComponent", Id, .{})));
            const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{destination});
            const expected = @embedFile("fixtures/favicon.png");
            try std.testing.expectEqual(expected.len, send(data, "length", usize, .{}));
            try std.testing.expectEqualSlices(u8, expected, send(data, "bytes", [*]const u8, .{})[0..expected.len]);
            try std.testing.expectEqualStrings("/download-page", o.text(send(send(web, "URL", Id, .{}), "path", Id, .{})));
        }
        const cases = .{
            .{ "document.getElementById('attachment').click(); true", "Broder attachment test\n", "attachment.txt" },
            .{ "save('/inline-download', 'javascript.txt'); true", "Broder attachment test\n", "javascript.txt" },
            .{ "saveBlob(); true", "Broder blob test\n", "blob.txt" },
            .{ "fetch('/inline-download').then(r => r.blob()).then(b => save(URL.createObjectURL(b), 'fetch.txt')); true", "Broder attachment test\n", "fetch.txt" },
            .{ "save('data:text/plain,Broder%20data%20test%0A', 'data.txt'); true", "Broder data test\n", "data.txt" },
        };
        inline for (cases) |case| {
            errdefer std.debug.print("Download fixture failed ({s}): {s}; status={s}; error={s}\n", .{ @tagName(mode), case[0], o.text(w.store.db.string("SELECT status FROM downloads ORDER BY started_at DESC LIMIT 1", &.{}) catch null), o.text(w.store.db.string("SELECT error FROM downloads ORDER BY started_at DESC LIMIT 1", &.{}) catch null) });
            const before = try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{});
            try w.store.select(source.id);
            try w.sync();
            const result = try testJavaScript(web, case[0]);
            o.release(result);
            const deadline = model.now() + 8;
            while (try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}) == before and model.now() < deadline) pump();
            try std.testing.expectEqual(before + 1, try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}));
            const destination = try w.store.db.string("SELECT destination FROM downloads WHERE status='completed' ORDER BY started_at DESC LIMIT 1", &.{});
            try std.testing.expectEqualStrings(case[2], o.text(send(a.url(o.text(destination)), "lastPathComponent", Id, .{})));
            const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{a.url(o.text(destination))});
            const content = send(send(o.cls("NSString"), "alloc", Id, .{}), "initWithData:encoding:", Id, .{ data, @as(usize, 4) });
            defer o.release(content);
            try std.testing.expectEqualStrings(case[1], o.text(content));
            try std.testing.expectEqualStrings("/download-page", o.text(send(send(web, "URL", Id, .{}), "path", Id, .{})));
            try std.testing.expectEqual(model.Kind.downloads, w.selected().?.kind);
            try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM tabs WHERE window_id=? AND kind='downloads'", &.{value(w.store.window)}));
        }
        const pdf_url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/inline.pdf", .{port}));
        try w.store.select(source.id);
        try w.sync();
        try load(w, source, pdf_url);
        try waitForPath(web, "/inline.pdf");
        const pdf_data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{pdf_url});
        try std.testing.expect(send(pdf_data, "length", usize, .{}) > 100);
        for (0..2) |attempt| {
            try w.store.select(source.id);
            try w.sync();
            const before_pdf = try w.store.db.scalar("SELECT count(*) FROM downloads WHERE source=? AND status='completed'", &.{.{ .text = a.absolute(pdf_url) }});
            send(delegate, "_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:", void, .{ web, pdf_data, str("inline.pdf"), str("application/pdf"), pdf_url });
            try std.testing.expectEqual(before_pdf + 1, try w.store.db.scalar("SELECT count(*) FROM downloads WHERE source=? AND status='completed'", &.{.{ .text = a.absolute(pdf_url) }}));
            const saved_pdf = a.url(o.text(try w.store.db.string("SELECT destination FROM downloads WHERE source=? ORDER BY started_at DESC LIMIT 1", &.{.{ .text = a.absolute(pdf_url) }})));
            try std.testing.expectEqualStrings(if (attempt == 0) "inline.pdf" else "inline (1).pdf", o.text(send(saved_pdf, "lastPathComponent", Id, .{})));
            const saved_data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{saved_pdf});
            try std.testing.expectEqual(send(pdf_data, "length", usize, .{}), send(saved_data, "length", usize, .{}));
            try std.testing.expectEqualSlices(u8, send(pdf_data, "bytes", [*]const u8, .{})[0..send(pdf_data, "length", usize, .{})], send(saved_data, "bytes", [*]const u8, .{})[0..send(saved_data, "length", usize, .{})]);
            try std.testing.expectEqual(model.Kind.downloads, w.selected().?.kind);
        }
    }
    try database.?.execute("DELETE FROM settings WHERE key='downloads.directory'", &.{});
}

fn findDownloadButton(view: Id, title: []const u8, id: []const u8) Id {
    if (send(view, "isKindOfClass:", bool, .{o.cls("NSButton")}) and eqText(send(view, "title", Id, .{}), title) and (id.len == 0 or eqText(send(view, "identifier", Id, .{}), id))) return view;
    const children = send(view, "subviews", Id, .{});
    for (0..send(children, "count", usize, .{})) |i| {
        if (findDownloadButton(send(children, "objectAtIndex:", Id, .{i}), title, id)) |button| return button;
    }
    return null;
}

fn testDownloadProgressEvents() !void {
    download_manager = .{ .db = database.?, .delegate = delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    defer {
        download_manager.?.deinit();
        download_manager = null;
    }
    var port: c_int = 0;
    const server = broder_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer broder_test_private_server_stop(server);
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        w.dismissPalette();
        try w.store.db.setSetting("downloads.directory", a.absolute(directory));
        var buffer: [128]u8 = undefined;
        const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/slow", .{port}));
        try load(w, w.selected().?, url);
        const deadline = model.now() + 8;
        const query = "SELECT id FROM downloads WHERE source=? AND status='downloading' AND received_bytes>0 AND total_bytes>received_bytes AND fraction>0 AND fraction<1";
        var id: Id = null;
        while (id == null and model.now() < deadline) {
            pump();
            id = try w.store.db.string(query, &.{value(str(a.absolute(url)))});
        }
        try std.testing.expect(id != null);
        try std.testing.expectEqual(model.Kind.downloads, w.selected().?.kind);
        try std.testing.expectEqual(@as(usize, 1), w.download_progress.items.len);
        const native_page = w.native_page;
        const row = w.download_progress.items[0];
        const initial_fraction = send(ui.native.id(row.progress), "doubleValue", f64, .{});
        const progress_deadline = model.now() + 8;
        while (send(ui.native.id(row.progress), "doubleValue", f64, .{}) <= initial_fraction and model.now() < progress_deadline) pump();
        try std.testing.expect(send(ui.native.id(row.progress), "doubleValue", f64, .{}) > initial_fraction);
        try std.testing.expect(w.native_page == native_page);
        try std.testing.expectEqualStrings(o.text(downloadBytes(try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)}), try w.store.db.scalar("SELECT total_bytes FROM downloads WHERE id=?", &.{value(id)}))), o.text(send(ui.native.id(row.label), "stringValue", Id, .{})));
        const manager = w.downloadManager().?;
        const cancel_button = findDownloadButton(w.native_page, "Cancel", o.text(id));
        try std.testing.expect(cancel_button != null);
        try testClick(cancel_button);
        const cancel_deadline = model.now() + 8;
        while (!eqText(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)}), "cancelled") and model.now() < cancel_deadline) pump();
        try std.testing.expectEqualStrings("cancelled", o.text(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)})));
        // Retry from the source so the fixture need not implement HTTP ranges.
        try w.store.db.execute("UPDATE downloads SET resume_data=NULL WHERE id=?", &.{value(id)});
        const retry_button = findDownloadButton(w.native_page, "Retry", o.text(id));
        try std.testing.expect(retry_button != null);
        try testClick(retry_button);
        const retry_deadline = model.now() + 8;
        const previous_bytes = try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)});
        while (try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)}) == previous_bytes and model.now() < retry_deadline) pump();
        try std.testing.expect(try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)}) != previous_bytes);
        manager.cancel(o.text(id));
        const final_deadline = model.now() + 8;
        while (!eqText(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)}), "cancelled") and model.now() < final_deadline) pump();
        try std.testing.expectEqualStrings("cancelled", o.text(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)})));
        const clear_button = findDownloadButton(w.native_page, "Clear Finished", "");
        try std.testing.expect(clear_button != null);
        try testClick(clear_button);
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM downloads", &.{}));
    }
    try database.?.execute("DELETE FROM settings WHERE key='downloads.directory'", &.{});
}

extern "c" fn broder_test_drag_create(Id, Id, Id, f64) Id;
extern "c" fn broder_test_drag_dispose(Id) void;
extern "c" fn broder_test_drag_location(Id, Id, f64, f64) void;
extern "c" fn broder_test_drag_file_urls_only(Id, Id) void;
extern "c" fn broder_test_drag_target(Id) Id;
extern "c" fn broder_test_drag_images(Id) bool;
extern "c" fn broder_test_tab_drag_start(Id) bool;
extern "c" fn broder_test_tab_ghost_pixels(Id) bool;
extern "c" fn broder_test_tab_drag_fixed_size(Id, bool) bool;
extern "c" fn broder_test_tab_drag_end(Id, bool) void;
extern "c" fn broder_test_tab_drag_release(Id, f64, f64, bool) void;
extern "c" fn broder_test_tab_preview_contents(Id) bool;
extern "c" fn broder_test_tab_drag_move(Id, Id, f64, f64) void;
const DragArtifactWindow = extern struct { native: Id, hidden: bool, closed: bool, tabs: Id };
extern "c" fn broder_test_drag_artifacts_begin() bool;
extern "c" fn broder_test_drag_artifacts_finish(bool) void;
extern "c" fn broder_test_drag_artifact([*:0]const u8, [*:0]const u8, [*:0]const u8, Id, [*]const DragArtifactWindow, usize) bool;

fn testTabDragArtifacts() !void {
    try std.testing.expect(broder_test_drag_artifacts_begin());
    var passed = false;
    defer broder_test_drag_artifacts_finish(passed);
    const old_appearance = o.retain(send(application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_appearance);
        o.release(old_current);
    }
    try testTabGhostAppearance();
    const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str("NSAppearanceNameAqua")});
    send(application, "setAppearance:", void, .{appearance});
    send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
    try testTabDragging();
    try testMultiWindowTabDragging();
    passed = true;
}

fn testTabGhostAppearance() !void {
    const w = try makeWindowWithInitial(null, null, false);
    defer send(w.native, "performClose:", void, .{@as(Id, null)});
    _ = try w.store.add(.web, null, false);
    try w.sync();
    dragFixtureWindow(w, 100, 300);
    const cell = &w.tabs.items[0].cell.?;
    const button = ui.native.id(cell.button);
    const bytes = @embedFile("fixtures/favicon.png");
    const data = send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ bytes.ptr, bytes.len });
    const favicon = send(send(o.cls("NSImage"), "alloc", Id, .{}), "initWithData:", Id, .{data});
    defer o.release(favicon);
    for ([_][:0]const u8{ "dark", "light" }) |name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        send(w.native, "setAppearance:", void, .{appearance});
        cell.selected = null;
        cell.update(0, "Glass tab drag", true, favicon, "globe");
        try std.testing.expect(broder_test_tab_drag_start(button));
        defer broder_test_tab_drag_end(button, false);
        try dragSnapshot("glass-ghost", name, "Actual tab ghost: transparent corners, translucent capsule, opaque favicon and title.", button, &.{w});
        if (cell.glass != null) try std.testing.expect(broder_test_tab_ghost_pixels(button));
        // Render the production ghost panel itself, including its clear
        // background, without ever ordering it onto the desktop.
        const image = send(button, "dragTabImage", Id, .{});
        const size = send(image, "size", o.Size, .{});
        const rect = o.rect(0, 0, size.width, size.height);
        const overlay = @import("tab_drag.zig").broder_tab_overlay_create(rect, image, rect);
        defer o.release(overlay);
        send(overlay, "setAppearance:", void, .{appearance});
        try tabGoldenView(send(overlay, "contentView", Id, .{}), name, "tab-drag-ghost");
    }
}

fn dragSnapshot(scenario: [:0]const u8, stage: [:0]const u8, description: [:0]const u8, source: Id, fixtures: []const *Window) !void {
    if (getenv("BRODER_DRAG_SNAPSHOTS") == null) return;
    var entries: [8]DragArtifactWindow = undefined;
    std.debug.assert(fixtures.len <= entries.len);
    for (fixtures, 0..) |w, i| {
        var buffer: [8192]u8 = undefined;
        var used: usize = 0;
        for (w.tabs.items, 0..) |tab, index| {
            const cell = tab.cell orelse continue;
            const line = try std.fmt.bufPrint(buffer[used..], "[{d}] {s}{s}: x={d:.1}, preview_index={?}, hidden={any}\n", .{
                index,                      o.text(tab.title), if (tab == w.selected()) " (selected)" else "",
                cell.root.frame().origin.x, cell.drag_index,   send(ui.native.id(cell.root), "isHidden", bool, .{}),
            });
            used += line.len;
        }
        entries[i] = .{ .native = w.native, .hidden = w.tab_drag_window_hidden, .closed = w.closed, .tabs = str(buffer[0..used]) };
    }
    try std.testing.expect(broder_test_drag_artifact(scenario.ptr, stage.ptr, description.ptr, source, entries[0..fixtures.len].ptr, fixtures.len));
    try std.testing.expect(broder_test_desktop_isolated());
}

fn dragFixtureWindow(w: *Window, x: f64, y: f64) void {
    send(w.native, "setFrame:display:", void, .{ o.rect(x, y, 900, 540), true });
    send(w.native, "setAppearance:", void, .{send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (w.mode == .private) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")})});
}

fn testTabDragging() !void {
    const w = try makeWindowWithInitial(null, null, false);
    defer send(w.native, "performClose:", void, .{@as(Id, null)});
    for (0..8) |_| _ = try w.store.add(.web, null, false);
    for ([_][]const u8{ "Workspace", "Documentation", "Project", "Issues", "Pull requests", "Notes", "Downloads", "History" }, 0..) |title, index| {
        try w.store.db.execute("UPDATE tabs SET title=? WHERE window_id=? AND position=?", &.{ .{ .text = title }, value(w.store.window), .{ .integer = @intCast(index) } });
    }
    try w.sync();
    dragFixtureWindow(w, 100, 300);
    // Later click regressions need the reordered tab to remain in the viewport.
    send(w.native, "setFrame:display:", void, .{ o.rect(100, 300, 1180, 540), true });
    errdefer dragSnapshot("reordering", "failure", "State at the failing assertion, before fixture teardown.", ui.native.id(w.selected().?.cell.?.button), &.{w}) catch {};
    const first = w.tabs.items[0];
    const second = w.tabs.items[1];
    const third = w.tabs.items[2];
    const button = ui.native.id(first.cell.?.button);
    const web = first.web;
    const cell = ui.native.id(first.cell.?.root);
    const indicator = send(w.strip_doc, "insertion", Id, .{});
    try dragSnapshot("reordering", "before-drag", "Original order. The source is Workspace.", button, &.{w});
    try std.testing.expect(broder_test_tab_drag_start(button));
    try dragSnapshot("reordering", "drag-start", "The source cell is hidden and its tab image becomes the ghost.", button, &.{w});
    try std.testing.expect(broder_test_tab_drag_fixed_size(button, false));
    try std.testing.expect(w.palette_embedded and w.input != null and w.selected() == first);
    try std.testing.expect(send(cell, "isHidden", bool, .{}));
    // Hovering anywhere in the source's gap keeps its current position.
    for ([_]f64{ 0.25, 0.75 }) |fraction| {
        const unchanged = broder_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(0) + w.tabLayout().width * fraction);
        defer broder_test_drag_dispose(unchanged);
        try std.testing.expectEqual(@as(usize, 16), send(w.strip_doc, "draggingUpdated:", usize, .{unchanged}));
        try std.testing.expect(send(indicator, "isHidden", bool, .{}));
    }
    // Entering the next tab's leading edge swaps immediately, while its gutter
    // and the source gap hold the preview steady through repeated updates.
    const boundary = broder_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(1) - 0.1);
    defer broder_test_drag_dispose(boundary);
    broder_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(1) - 0.1, 20);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{boundary});
    try dragSnapshot("reordering", "before-right-boundary", "Just before the next tab's bounds: no reorder.", button, &.{w});
    try std.testing.expectEqual(@as(?usize, 0), first.cell.?.drag_index);
    broder_test_drag_location(boundary, w.strip_doc, w.tabLayout().x(1), 20);
    broder_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(1), 20);
    for (0..3) |_| {
        _ = send(w.strip_doc, "draggingUpdated:", usize, .{boundary});
        try std.testing.expectEqual(@as(?usize, 1), first.cell.?.drag_index);
        try std.testing.expectEqual(w.tabLayout().x(0), second.cell.?.root.frame().origin.x);
    }
    try dragSnapshot("reordering", "at-right-boundary", "At the leading edge: Documentation moves left, without a blue insertion marker.", button, &.{w});
    broder_test_drag_location(boundary, w.strip_doc, w.tabLayout().x(0) + w.tabLayout().width + 0.1, 20);
    broder_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(0) + w.tabLayout().width + 0.1, 20);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{boundary});
    try dragSnapshot("reordering", "gutter-holds-order", "Moving into the gutter retains the preview order.", button, &.{w});
    try std.testing.expectEqual(@as(?usize, 1), first.cell.?.drag_index);
    broder_test_drag_location(boundary, w.strip_doc, w.tabLayout().x(0) + w.tabLayout().width, 20);
    broder_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(0) + w.tabLayout().width, 20);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{boundary});
    try dragSnapshot("reordering", "at-left-boundary", "At the left tab's trailing edge: Workspace returns to its original slot.", button, &.{w});
    try std.testing.expectEqual(@as(?usize, 0), first.cell.?.drag_index);
    const moving = broder_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(2));
    defer broder_test_drag_dispose(moving);
    broder_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(2), 20);
    try std.testing.expectEqual(@as(usize, 16), send(w.strip_doc, "draggingEntered:", usize, .{moving}));
    try dragSnapshot("reordering", "jump-two-slots", "Both neighbors move left; saved order remains unchanged until drop.", button, &.{w});
    try std.testing.expectEqual(@as(usize, 3), w.tab_drop_slot);
    try std.testing.expect(send(indicator, "isHidden", bool, .{}));
    try std.testing.expectEqual(w.tabLayout().x(0), second.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(1), third.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(2), first.cell.?.root.frame().origin.x);
    // Previewing does not mutate the saved order, action tags, selection or page.
    try std.testing.expect(w.tabs.items[0] == first and w.tabs.items[1] == second and w.tabs.items[2] == third);
    try std.testing.expectEqual(@as(isize, 1), send(ui.native.id(second.cell.?.button), "tag", isize, .{}));
    try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT position FROM tabs WHERE id=?", &.{.{ .text = o.text(first.id) }}));
    send(moving, "setAnimatesToDestination:", void, .{true});
    try std.testing.expect(send(w.strip_doc, "prepareForDragOperation:", bool, .{moving}));
    try std.testing.expect(!send(moving, "animatesToDestination", bool, .{}));
    try std.testing.expect(send(w.strip_doc, "performDragOperation:", bool, .{moving}));
    try dragSnapshot("reordering", "drop-before-handoff", "Order is committed while the real source cell remains hidden.", button, &.{w});
    try std.testing.expect(w.tabs.items[0] == second and w.tabs.items[1] == third and w.tabs.items[2] == first);
    try std.testing.expect(w.selected() == first and first.web == web and ui.native.id(first.cell.?.button) == button);
    try std.testing.expect(!w.tab_drag_active and send(indicator, "isHidden", bool, .{}));
    try std.testing.expect(send(cell, "isHidden", bool, .{}));
    broder_test_tab_drag_end(button, true);
    try dragSnapshot("reordering", "drag-end", "The real cell is visible at its new position and the ghost is gone.", button, &.{w});
    try std.testing.expect(!send(cell, "isHidden", bool, .{}));
    // Cancelling and incompatible-window drops cannot change either order.
    try std.testing.expect(broder_test_tab_drag_start(button));
    const cancelled = broder_test_drag_create(w.strip_doc, button, null, 30);
    defer broder_test_drag_dispose(cancelled);
    broder_test_tab_drag_move(button, w.strip_doc, 30, 20);
    _ = send(w.strip_doc, "draggingEntered:", usize, .{cancelled});
    try dragSnapshot("cancellation", "active-reorder", "A second drag previews Workspace at the left edge.", button, &.{w});
    try std.testing.expectEqual(w.tabLayout().x(0), first.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(1), second.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(2), third.cell.?.root.frame().origin.x);
    send(w.strip_doc, "draggingExited:", void, .{cancelled});
    broder_test_tab_drag_move(button, w.root, 400, 200);
    try dragSnapshot("cancellation", "outside-strip", "Leaving the strip restores neighbors while keeping the source cell hidden.", button, &.{w});
    try std.testing.expect(w.tabs.items[2] == first and !w.tab_drag_active);
    try std.testing.expectEqual(w.tabLayout().x(0), second.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(1), third.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(2), first.cell.?.root.frame().origin.x);
    try std.testing.expect(send(indicator, "isHidden", bool, .{}));
    try std.testing.expect(send(cell, "isHidden", bool, .{})); // Still dragging outside.
    // Re-entering and reversing to either side of the source restores its slot.
    for ([_]f64{ 0.25, 0.75 }) |fraction| {
        _ = send(w.strip_doc, "draggingEntered:", usize, .{cancelled});
        try std.testing.expectEqual(w.tabLayout().x(0), first.cell.?.root.frame().origin.x);
        const unchanged = broder_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(2) + w.tabLayout().width * fraction);
        defer broder_test_drag_dispose(unchanged);
        _ = send(w.strip_doc, "draggingUpdated:", usize, .{unchanged});
        try std.testing.expect(send(indicator, "isHidden", bool, .{}));
        try std.testing.expectEqual(w.tabLayout().x(0), second.cell.?.root.frame().origin.x);
        try std.testing.expectEqual(w.tabLayout().x(1), third.cell.?.root.frame().origin.x);
        try std.testing.expectEqual(w.tabLayout().x(2), first.cell.?.root.frame().origin.x);
        try std.testing.expect(send(w.strip_doc, "performDragOperation:", bool, .{unchanged}));
        try std.testing.expect(w.tabs.items[2] == first and send(cell, "isHidden", bool, .{}));
    }
    broder_test_tab_drag_end(button, false);
    try dragSnapshot("cancellation", "cancelled", "Cancellation restores the committed order and reveals the source cell.", button, &.{w});
    try std.testing.expect(!send(cell, "isHidden", bool, .{}));
    // Escape can end the source while the destination still has a live preview.
    // Restore its final frame while hidden, before handing back the real cell.
    try std.testing.expect(broder_test_tab_drag_start(button));
    broder_test_tab_drag_move(button, w.strip_doc, 30, 20);
    _ = send(w.strip_doc, "draggingEntered:", usize, .{cancelled});
    try dragSnapshot("cancellation", "cancel-with-active-preview", "Cancellation can begin with a destination preview still active.", button, &.{w});
    try std.testing.expectEqual(w.tabLayout().x(0), first.cell.?.root.frame().origin.x);
    broder_test_tab_drag_end(button, false);
    try dragSnapshot("cancellation", "active-preview-restored", "The preview is cleared before the real cell is revealed.", button, &.{w});
    try std.testing.expect(!w.tab_drag_active and !send(cell, "isHidden", bool, .{}));
    try std.testing.expect(w.tabs.items[2] == first and first.cell.?.drag_index == null);
    try std.testing.expectEqual(w.tabLayout().x(2), first.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(0), second.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(1), third.cell.?.root.frame().origin.x);
    const other = try makeWindowMode(null, null, false, .private, null);
    defer send(other.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expectEqual(@as(usize, 0), send(other.strip_doc, "draggingEntered:", usize, .{moving}));
    try std.testing.expect(!send(other.strip_doc, "performDragOperation:", bool, .{moving}));
    try std.testing.expectEqual(@as(usize, 0), other.tabs.items.len);
    // Both edges reorder directly, with every cell inside the fixed strip.
    const edge = broder_test_drag_create(w.strip_doc, button, null, 2);
    defer broder_test_drag_dispose(edge);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{edge});
    try std.testing.expectEqual(@as(?usize, 0), first.cell.?.drag_index);
    send(w.strip_doc, "draggingExited:", void, .{edge});
    const right_edge = broder_test_drag_create(w.strip_doc, button, null, native_ui.bounds(w.strip).size.width - 2);
    defer broder_test_drag_dispose(right_edge);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{right_edge});
    try std.testing.expectEqual(@as(?usize, 7), first.cell.?.drag_index);
    try std.testing.expectEqual(native_ui.bounds(w.strip).size.width, native_ui.bounds(w.strip_doc).size.width);
    send(w.strip_doc, "draggingExited:", void, .{right_edge});
    // Files use Foundation URLs and real WebKit loads, including relative assets.
    const manager = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(manager, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(manager, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(manager, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    const html = send(directory, "URLByAppendingPathComponent:", Id, .{str("Café # 100%.html")});
    const text = send(directory, "URLByAppendingPathComponent:", Id, .{str("notes.txt")});
    const script = send(directory, "URLByAppendingPathComponent:", Id, .{str("asset.js")});
    try std.testing.expect(send(str("document.body.dataset.loaded = 'relative asset';"), "writeToURL:atomically:encoding:error:", bool, .{ script, true, @as(usize, 4), @as(Id, null) }));
    try std.testing.expect(send(str("<!doctype html><title>Dropped file</title><body><h1>Local document</h1><script src=asset.js></script>"), "writeToURL:atomically:encoding:error:", bool, .{ html, true, @as(usize, 4), @as(Id, null) }));
    try std.testing.expect(send(str("Dropped plain text"), "writeToURL:atomically:encoding:error:", bool, .{ text, true, @as(usize, 4), @as(Id, null) }));
    const urls = [_]Id{ html, text };
    const files = send(o.cls("NSArray"), "arrayWithObjects:count:", Id, .{ &urls, @as(usize, urls.len) });
    const incoming = broder_test_drag_create(w.strip_doc, null, files, w.tabLayout().x(1) - 5);
    defer broder_test_drag_dispose(incoming);
    const count = w.tabs.items.len;
    try std.testing.expectEqual(@as(usize, 1), send(w.strip_doc, "draggingEntered:", usize, .{incoming}));
    try std.testing.expectEqual(@as(usize, 2), send(incoming, "numberOfValidItemsForDrop", usize, .{}));
    send(w.strip_doc, "updateDraggingItemsForDrag:", void, .{incoming});
    try std.testing.expect(broder_test_drag_images(incoming));
    try tabSnapshot(w, "light", "file-drop-insertion");
    try std.testing.expect(send(w.strip_doc, "performDragOperation:", bool, .{incoming}));
    try std.testing.expectEqual(count + 2, w.tabs.items.len);
    try std.testing.expect(w.tabs.items[0] == second and w.tabs.items[3] == third and w.tabs.items[4] == first);
    const file_tab = w.tabs.items[1];
    try std.testing.expect(w.selected() == file_tab);
    try std.testing.expectEqualStrings(a.absolute(html), o.text(file_tab.url));
    try std.testing.expectEqualStrings(a.absolute(text), o.text(w.tabs.items[2].url));
    try waitForPath(file_tab.web, o.text(send(html, "path", Id, .{})));
    const loaded = try testJavaScript(file_tab.web, "document.body.dataset.loaded");
    defer o.release(loaded);
    try std.testing.expectEqualStrings("relative asset", o.text(loaded));
    try waitForPath(w.tabs.items[2].web, o.text(send(text, "path", Id, .{})));
    const plain = try testJavaScript(w.tabs.items[2].web, "document.body.innerText.trim()");
    defer o.release(plain);
    try std.testing.expectEqualStrings("Dropped plain text", o.text(plain));
    // Unknown binary formats get an explanation at the file URL, never a download.
    const binary = send(directory, "URLByAppendingPathComponent:", Id, .{str("archive.zip")});
    const bytes = [_]u8{ 0x50, 0x4b, 3, 4, 0, 0, 0, 0, 0, 0, 0xff };
    const data = send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ &bytes, @as(usize, bytes.len) });
    try std.testing.expect(send(data, "writeToURL:atomically:", bool, .{ binary, true }));
    const unsupported_files = send(o.cls("NSArray"), "arrayWithObject:", Id, .{binary});
    const unsupported = broder_test_drag_create(other.strip_doc, null, unsupported_files, 30);
    defer broder_test_drag_dispose(unsupported);
    try std.testing.expect(send(other.strip_doc, "performDragOperation:", bool, .{unsupported}));
    const unsupported_web = other.selected().?.web;
    const deadline = model.now() + 8;
    while (!eqText(send(unsupported_web, "title", Id, .{}), "Cannot preview this file") and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Cannot preview this file", o.text(send(unsupported_web, "title", Id, .{})));
    try std.testing.expectEqualStrings(a.absolute(binary), a.absolute(send(unsupported_web, "URL", Id, .{})));
    // Missing files and directories do not manufacture empty tabs.
    const invalid_urls = [_]Id{ directory, send(directory, "URLByAppendingPathComponent:", Id, .{str("missing.html")}) };
    const invalid_files = send(o.cls("NSArray"), "arrayWithObjects:count:", Id, .{ &invalid_urls, @as(usize, 2) });
    const invalid = broder_test_drag_create(w.strip_doc, null, invalid_files, 20);
    defer broder_test_drag_dispose(invalid);
    try std.testing.expectEqual(@as(usize, 0), send(w.strip_doc, "draggingEntered:", usize, .{invalid}));
    try std.testing.expect(!send(w.strip_doc, "performDragOperation:", bool, .{invalid}));
    try std.testing.expectEqual(count + 2, w.tabs.items.len);
    // Existing click behavior and close-button indexing survive a drag/reorder.
    try testClick(button);
    try std.testing.expect(w.selected() == first);
    try testClick(button);
    try std.testing.expect(w.input != null);
    w.dismissPalette();
    try testClick(ui.native.id(first.cell.?.close));
    try std.testing.expectEqual(count + 1, w.tabs.items.len);
    try std.testing.expect(broder_test_desktop_isolated());
}

const TestFiles = struct {
    directory: Id,
    urls: Id,
    fn init() !TestFiles {
        const manager = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
        const directory = send(send(manager, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
        try std.testing.expect(send(manager, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
        const text = send(directory, "URLByAppendingPathComponent:", Id, .{str("Café # 100%.txt")});
        const binary = send(directory, "URLByAppendingPathComponent:", Id, .{str("bytes.bin")});
        try std.testing.expect(send(str("upload"), "writeToURL:atomically:encoding:error:", bool, .{ text, true, @as(usize, 4), @as(Id, null) }));
        const bytes = [_]u8{ 0, 255, 10, 128 };
        const data = send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ &bytes, @as(usize, bytes.len) });
        try std.testing.expect(send(data, "writeToURL:atomically:", bool, .{ binary, true }));
        const urls = [_]Id{ text, binary };
        return .{ .directory = o.retain(directory), .urls = o.retain(send(o.cls("NSArray"), "arrayWithObjects:count:", Id, .{ &urls, @as(usize, urls.len) })) };
    }
    fn deinit(self: TestFiles) void {
        _ = send(send(o.cls("NSFileManager"), "defaultManager", Id, .{}), "removeItemAtURL:error:", bool, .{ self.directory, @as(Id, null) });
        o.release(self.directory);
        o.release(self.urls);
    }
};
var file_fixture_sequence: usize = 0;
fn testFilePage(web: Id) !void {
    file_fixture_sequence += 1;
    var title_buffer: [80]u8 = undefined;
    const title = try std.fmt.bufPrint(&title_buffer, "File integration test {d}", .{file_fixture_sequence});
    var html_buffer: [4096]u8 = undefined;
    const html = try std.fmt.bufPrint(&html_buffer, "{s}<script>document.title='{s}'</script>", .{ @embedFile("fixtures/files.html"), title });
    // A reused title can describe the previous document before navigation
    // starts. Wait for a unique marker from this document's script instead.
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(html), a.url("https://broder.test/files") });
    const deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), title) or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings(title, o.text(send(web, "title", Id, .{})));
    try std.testing.expect(!send(web, "isLoading", bool, .{}));
    o.release(try testJavaScript(web, "document.title='File integration test'; 'ready'"));
    while (!eqText(send(web, "title", Id, .{}), "File integration test") and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("File integration test", o.text(send(web, "title", Id, .{})));
}
fn testFileResult(web: Id, multiple: bool) !void {
    const deadline = model.now() + 8;
    var result: Id = null;
    defer o.release(result);
    while (model.now() < deadline) {
        o.release(result);
        result = try testJavaScript(web, "window.result");
        if (o.text(result).len > 0) break;
        pump();
    }
    const first = "{\"trusted\":true,\"files\":[{\"name\":\"Café # 100%.txt\",\"size\":6,\"type\":\"text/plain\",\"bytes\":[117,112,108,111,97,100]}";
    try std.testing.expectEqualStrings(if (multiple) first ++ ",{\"name\":\"bytes.bin\",\"size\":4,\"type\":\"application/macbinary\",\"bytes\":[0,255,10,128]}]}" else first ++ "]}", o.text(result));
}
fn testDragFixturePage(w: *Window) !void {
    try load(w, w.selected().?, a.url("about:blank"));
    const web = w.selected().?.web;
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Tab drag preview</title><body style='margin:0;background:#176bc0;color:white;height:100vh;font:18px system-ui'><main style='padding:48px'><h1>Live contents</h1><p>This page stays alive while its tab moves between windows.</p><p>The drag preview shows these page pixels, without a title bar.</p></main><script>window.dragSentinel='preserved'</script>"), a.url("https://tab-drag.broder.test/preview") });
    const loaded_deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), "Tab drag preview") or send(web, "isLoading", bool, .{})) and model.now() < loaded_deadline) pump();
    try std.testing.expectEqualStrings("Tab drag preview", o.text(send(web, "title", Id, .{})));
    try w.store.db.execute("UPDATE tabs SET title='Tab drag preview' WHERE id=?", &.{value(w.selected().?.id)});
    try w.sync();
}

fn testMultiWindowTabDragging() !void {
    const source = try makeWindowWithInitial(null, null, true);
    defer if (!source.closed) send(source.native, "performClose:", void, .{@as(Id, null)});
    source.dismissPalette();
    _ = try source.store.add(.web, null, false);
    try source.sync();
    dragFixtureWindow(source, 100, 300);
    errdefer dragSnapshot("cross-window", "failure-source", "Source state at the failing assertion, before teardown.", null, &.{source}) catch {};
    const page = source.selected().?;
    try testDragFixturePage(source);
    const web = page.web;
    const origin = try testJavaScript(web, "String(performance.timeOrigin)");
    defer o.release(origin);
    const button = ui.native.id(page.cell.?.button);
    // Hover and out-of-strip dragging share the same real WebKit snapshot.
    send(button, "mouseEntered:", void, .{@as(Id, null)});
    const preview_deadline = model.now() + 8;
    while (!send(button, "previewReady", bool, .{}) and model.now() < preview_deadline) pump();
    try std.testing.expect(send(button, "previewReady", bool, .{}));
    try std.testing.expect(broder_test_tab_preview_contents(button));
    send(button, "mouseExited:", void, .{@as(Id, null)});
    const destination = try makeWindowWithInitial(null, null, false);
    defer if (!destination.closed) send(destination.native, "performClose:", void, .{@as(Id, null)});
    for (0..2) |_| _ = try destination.store.add(.web, null, false);
    try destination.sync();
    dragFixtureWindow(destination, 1100, 200);
    errdefer dragSnapshot("cross-window", "failure", "Both windows at the failing assertion, before teardown.", button, &.{ source, destination }) catch {};
    const before = destination.tabs.items[0];
    const after = destination.tabs.items[1];
    try dragSnapshot("cross-window", "before-drag", "Two compatible windows; the blue page will move into the right window.", button, &.{ source, destination });
    try std.testing.expect(broder_test_tab_drag_start(button));
    try dragSnapshot("cross-window", "drag-start", "The web tab starts with a normal tab-shaped ghost.", button, &.{ source, destination });
    try std.testing.expect(broder_test_tab_drag_fixed_size(button, true));
    broder_test_tab_drag_move(button, source.root, 450, 220);
    try dragSnapshot("cross-window", "outside-source-strip", "Over page content, the ghost changes to the same titleless WebKit preview used on hover.", button, &.{ source, destination });
    const drop = broder_test_drag_create(destination.strip_doc, button, null, destination.tabLayout().x(1));
    defer broder_test_drag_dispose(drop);
    broder_test_tab_drag_move(button, destination.strip_doc, destination.tabLayout().x(1), 20);
    try std.testing.expectEqual(@as(usize, 16), send(destination.strip_doc, "draggingEntered:", usize, .{drop}));
    try dragSnapshot("cross-window", "destination-enter", "Entering the other tab strip restores the tab image and opens an insertion gap.", button, &.{ source, destination });
    try std.testing.expect(destination.tab_drag_external);
    try std.testing.expectEqual(destination.tabLayout().x(2), after.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(@as(usize, 2), destination.tabs.items.len);
    try std.testing.expect(!send(button, "dragShowingContents", bool, .{}));
    send(destination.strip_doc, "draggingExited:", void, .{drop});
    broder_test_tab_drag_move(button, destination.root, 450, 220);
    try dragSnapshot("cross-window", "destination-exit", "Leaving the destination removes its gap and restores the contents preview.", button, &.{ source, destination });
    try std.testing.expect(send(button, "dragShowingContents", bool, .{}));
    try std.testing.expectEqual(destination.tabLayout().x(1), after.cell.?.root.frame().origin.x);
    broder_test_tab_drag_move(button, destination.strip_doc, destination.tabLayout().x(1), 20);
    _ = send(destination.strip_doc, "draggingEntered:", usize, .{drop});
    try dragSnapshot("cross-window", "destination-reenter", "Re-entry recreates the same tab image and target gap.", button, &.{ source, destination });
    try std.testing.expect(send(destination.strip_doc, "performDragOperation:", bool, .{drop}));
    try dragSnapshot("cross-window", "drop-before-handoff", "The live page has moved; its destination cell stays hidden until the ghost handoff.", button, &.{ source, destination });
    try std.testing.expectEqual(@as(usize, 1), source.tabs.items.len);
    try std.testing.expect(destination.tabs.items[0] == before and destination.tabs.items[1] == page and destination.tabs.items[2] == after);
    try std.testing.expect(destination.selected() == page and page.web == web);
    try std.testing.expect(send(ui.native.id(page.cell.?.root), "isHidden", bool, .{}));
    broder_test_tab_drag_end(button, true);
    try dragSnapshot("cross-window", "drag-end", "The page and its real tab now belong to the destination window; the ghost is gone.", button, &.{ source, destination });
    try std.testing.expect(!send(ui.native.id(page.cell.?.root), "isHidden", bool, .{}));
    const state = try testJavaScript(web, "window.dragSentinel");
    defer o.release(state);
    try std.testing.expectEqualStrings("preserved", o.text(state));
    const moved_origin = try testJavaScript(web, "String(performance.timeOrigin)");
    defer o.release(moved_origin);
    try std.testing.expectEqualStrings(o.text(origin), o.text(moved_origin));
    // Built-in pages keep their normal tab image over the page and outside the
    // window, even when a contents-preview transition is requested.
    for ([_]model.Kind{ .settings, .history, .downloads }) |kind| {
        const native = try makeWindowWithInitial(null, null, false);
        defer if (!native.closed) send(native.native, "performClose:", void, .{@as(Id, null)});
        _ = try native.store.add(kind, null, true);
        try native.sync();
        dragFixtureWindow(native, 100, 300);
        const native_button = ui.native.id(native.selected().?.cell.?.button);
        const scenario: [:0]const u8 = switch (kind) {
            .settings => "native-settings",
            .history => "native-history",
            .downloads => "native-downloads",
            else => unreachable,
        };
        errdefer dragSnapshot(scenario, "failure", "Native-page state at the failing assertion.", native_button, &.{native}) catch {};
        try dragSnapshot(scenario, "before-drag", "A built-in page uses native views.", native_button, &.{native});
        try std.testing.expect(broder_test_tab_drag_start(native_button));
        try dragSnapshot(scenario, "drag-start", "The native page starts with a normal tab ghost.", native_button, &.{native});
        try std.testing.expect(broder_test_tab_drag_fixed_size(native_button, false));
        // The size helper visits outside coordinates; end that session before
        // checking an inside-to-outside sequence with a fresh visibility latch.
        broder_test_tab_drag_end(native_button, false);
        try std.testing.expect(broder_test_tab_drag_start(native_button));
        broder_test_tab_drag_move(native_button, native.root, 450, 220);
        try dragSnapshot(scenario, "outside-strip", "The ghost stays tab-shaped over native page content.", native_button, &.{native});
        const native_frame = v(native.native).frame();
        broder_test_tab_drag_move(native_button, null, native_frame.origin.x - 80, native_frame.origin.y - 80);
        try dragSnapshot(scenario, "outside-window", "The single-tab source hides; its ghost remains a normal tab image.", native_button, &.{native});
        broder_test_tab_drag_end(native_button, false);
        try dragSnapshot(scenario, "cancelled", "Cancellation restores the native-page window and its tab.", native_button, &.{native});
        try std.testing.expect(!native.tab_drag_window_hidden);
    }
    // A one-tab source hides as the cursor exits; Escape restores it. Releasing
    // there creates a window, moves the live page and closes the empty source.
    const solo = try makeWindowWithInitial(null, null, true);
    defer if (!solo.closed) send(solo.native, "performClose:", void, .{@as(Id, null)});
    solo.dismissPalette();
    dragFixtureWindow(solo, 100, 300);
    try testDragFixturePage(solo);
    const single_tab = solo.selected().?;
    const single_web = single_tab.web;
    const single_button = ui.native.id(single_tab.cell.?.button);
    errdefer dragSnapshot("single-tab", "failure", "Single-tab source state at the failing assertion.", single_button, &.{solo}) catch {};
    const frame = v(solo.native).frame();
    const x = frame.origin.x - 80;
    const y = frame.origin.y - 80;
    try dragSnapshot("single-tab", "before-drag", "A one-tab window with a real web page.", single_button, &.{solo});
    try std.testing.expect(broder_test_tab_drag_start(single_button));
    try dragSnapshot("single-tab", "drag-start", "The source window is still present at drag start.", single_button, &.{solo});
    broder_test_tab_drag_move(single_button, solo.root, 450, 220);
    try dragSnapshot("single-tab", "outside-strip-inside-window", "Leaving the strip shows page contents while the source window stays present.", single_button, &.{solo});
    broder_test_tab_drag_move(single_button, null, x, y);
    try dragSnapshot("single-tab", "source-hidden", "Leaving the window latches its hidden state; only the contents ghost remains in the scene.", single_button, &.{solo});
    try std.testing.expect(solo.tab_drag_window_hidden and !solo.closed);
    // Passing through either the old content area or its former tab strip must
    // not make the source reappear while the ghost is still being dragged.
    broder_test_tab_drag_move(single_button, null, frame.origin.x + frame.size.width / 2, frame.origin.y + frame.size.height / 2);
    try dragSnapshot("single-tab", "back-through-old-content", "Returning to the former content area keeps the source window hidden.", single_button, &.{solo});
    try std.testing.expect(solo.tab_drag_window_hidden);
    broder_test_tab_drag_move(single_button, null, frame.origin.x + 200, frame.origin.y + frame.size.height - 20);
    try dragSnapshot("single-tab", "back-through-old-strip", "Returning to the former tab strip also keeps the source hidden.", single_button, &.{solo});
    try std.testing.expect(solo.tab_drag_window_hidden);
    broder_test_tab_drag_move(single_button, null, x, y);
    try std.testing.expect(solo.tab_drag_window_hidden);
    try std.testing.expect(solo.selected() == single_tab);
    const window_count = windows.items.len;
    broder_test_tab_drag_release(single_button, x, y, true);
    try dragSnapshot("single-tab", "escape-restored", "A simulated Escape cancellation restores the original window and removes the ghost.", single_button, &.{solo});
    try std.testing.expect(!solo.tab_drag_window_hidden and !solo.closed);
    try std.testing.expectEqual(window_count, windows.items.len);
    try std.testing.expect(broder_test_tab_drag_start(single_button));
    broder_test_tab_drag_move(single_button, null, frame.origin.x + 200, frame.origin.y + frame.size.height - 20);
    try std.testing.expect(!solo.tab_drag_window_hidden);
    broder_test_tab_drag_move(single_button, null, x, y);
    try dragSnapshot("single-tab", "release-outside-before-drop", "A fresh drag hides the source again before release outside every strip.", single_button, &.{solo});
    try std.testing.expect(solo.tab_drag_window_hidden);
    broder_test_tab_drag_release(single_button, x, y, false);
    try std.testing.expect(solo.closed and solo.tabs.items.len == 0);
    const detached = windows.items[windows.items.len - 1];
    defer if (!detached.closed) send(detached.native, "performClose:", void, .{@as(Id, null)});
    try dragSnapshot("single-tab", "new-window", "Release creates a new window at the drop location and closes the empty source.", null, &.{ solo, detached });
    try std.testing.expectEqual(window_count + 1, windows.items.len);
    try std.testing.expect(detached.selected() == single_tab and single_tab.web == single_web);
    try std.testing.expectEqual(@as(i64, 0), try detached.store.db.scalar("SELECT count(*) FROM windows WHERE id=?", &.{value(solo.store.window)}));
    try std.testing.expectEqual(@as(usize, 1), detached.tabs.items.len);
    // Moving the last private tab must keep its shared storage alive in the
    // destination, and must not expose it to regular or independent windows.
    const private = try makeWindowMode(null, a.url("about:blank"), true, .private, null);
    defer if (!private.closed) send(private.native, "performClose:", void, .{@as(Id, null)});
    const related = try private.childWindow(null, false);
    defer if (!related.closed) send(related.native, "performClose:", void, .{@as(Id, null)});
    private.dismissPalette();
    dragFixtureWindow(private, 100, 300);
    dragFixtureWindow(related, 1100, 200);
    const independent = try makeWindowMode(null, null, true, .private, null);
    defer if (!independent.closed) send(independent.native, "performClose:", void, .{@as(Id, null)});
    const private_tab = private.selected().?;
    const private_web = private_tab.web;
    const private_data = websiteData(private_web);
    try std.testing.expect(!broder_tab_drag_accept(private.strip_doc, destination.strip_doc, page.id));
    try std.testing.expect(!broder_tab_drag_accept(destination.strip_doc, private.strip_doc, private_tab.id));
    try std.testing.expect(!broder_tab_drag_accept(independent.strip_doc, private.strip_doc, private_tab.id));
    try std.testing.expect(broder_tab_drag_accept(related.strip_doc, private.strip_doc, private_tab.id));
    const private_button = ui.native.id(private_tab.cell.?.button);
    try dragSnapshot("private-transfer", "before-drag", "Related private windows can share a live tab; incompatible storage groups are rejected.", private_button, &.{ private, related });
    try std.testing.expect(broder_test_tab_drag_start(private_button));
    const private_drop = broder_test_drag_create(related.strip_doc, private_button, null, 30);
    defer broder_test_drag_dispose(private_drop);
    broder_test_tab_drag_move(private_button, related.strip_doc, 30, 20);
    try std.testing.expectEqual(@as(usize, 16), send(related.strip_doc, "draggingEntered:", usize, .{private_drop}));
    try dragSnapshot("private-transfer", "destination-enter", "The related private destination accepts the normal tab ghost.", private_button, &.{ private, related });
    try std.testing.expect(send(related.strip_doc, "performDragOperation:", bool, .{private_drop}));
    broder_test_tab_drag_end(private_button, true);
    try dragSnapshot("private-transfer", "drag-end", "The empty private source closes while its live tab and shared storage survive in the destination.", null, &.{ private, related });
    try std.testing.expect(private.closed and related.selected() == private_tab);
    try std.testing.expect(private_tab.web == private_web and websiteData(private_web) == private_data);
    try std.testing.expectEqual(@as(usize, 1), private.storage_users);
    try std.testing.expectEqual(@as(usize, 1), try related.store.count());
    try std.testing.expect(broder_test_desktop_isolated());
}

fn testWebFileDrops() !void {
    const files = try TestFiles.init();
    defer files.deinit();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const web = w.web();
        try testFilePage(web);
        try std.testing.expectEqual(@as(usize, 3), send(delegate, "_webView:dragDestinationActionMaskForDraggingInfo:", usize, .{ web, @as(Id, null) }));
        const drag = broder_test_drag_create(web, null, files.urls, 30);
        defer broder_test_drag_dispose(drag);
        broder_test_drag_file_urls_only(drag, files.urls);
        // A cancelled native drag never exposes files to the website.
        _ = send(web, "draggingEntered:", usize, .{drag});
        _ = send(web, "draggingUpdated:", usize, .{drag});
        o.release(try testJavaScript(web, "'flush drag IPC'"));
        send(web, "draggingExited:", void, .{drag});
        const cancelled = try testJavaScript(web, "window.result");
        defer o.release(cancelled);
        try std.testing.expectEqualStrings("", o.text(cancelled));
        try std.testing.expectEqual(@as(usize, 1), send(web, "draggingEntered:", usize, .{drag}));
        const deadline = model.now() + 3;
        while (send(web, "draggingUpdated:", usize, .{drag}) == 0 and model.now() < deadline) pump();
        try std.testing.expect(send(web, "prepareForDragOperation:", bool, .{drag}));
        try std.testing.expect(send(web, "performDragOperation:", bool, .{drag}));
        try testFileResult(web, true);
        try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
        try std.testing.expectEqualStrings("File integration test", o.text(send(web, "title", Id, .{})));
        // A drop outside the website's upload target must not replace the page
        // with a local file. WebKit's default varies with the linked SDK.
        o.release(try testJavaScript(web, "window.result = ''; 'reset'"));
        broder_test_drag_location(drag, web, 30, 300);
        _ = send(web, "draggingEntered:", usize, .{drag});
        _ = send(web, "draggingUpdated:", usize, .{drag});
        o.release(try testJavaScript(web, "'flush drag IPC'"));
        try std.testing.expectEqual(@as(usize, 0), send(web, "draggingUpdated:", usize, .{drag}));
        send(web, "draggingExited:", void, .{drag});
        // Use the original NSURL pasteboard representation for native inputs.
        const single = send(o.cls("NSArray"), "arrayWithObject:", Id, .{send(files.urls, "firstObject", Id, .{})});
        const input_drag = broder_test_drag_create(web, null, single, 30);
        defer broder_test_drag_dispose(input_drag);
        broder_test_drag_location(input_drag, web, 30, 100);
        _ = send(web, "draggingEntered:", usize, .{input_drag});
        const input_deadline = model.now() + 3;
        while (send(web, "draggingUpdated:", usize, .{input_drag}) == 0 and model.now() < input_deadline) pump();
        try std.testing.expect(send(web, "prepareForDragOperation:", bool, .{input_drag}));
        try std.testing.expect(send(web, "performDragOperation:", bool, .{input_drag}));
        try testFileResult(web, false);
        _ = try w.store.add(.web, a.url("about:blank"), true);
        try w.sync();
        try std.testing.expectEqual(@as(usize, 0), send(delegate, "_webView:dragDestinationActionMaskForDraggingInfo:", usize, .{ web, @as(Id, null) }));
        try w.presentPalette(false);
        try std.testing.expectEqual(@as(usize, 0), send(delegate, "_webView:dragDestinationActionMaskForDraggingInfo:", usize, .{ w.web(), @as(Id, null) }));
    }
    try std.testing.expect(broder_test_desktop_isolated());
}

extern "c" fn broder_test_open_panel_install(bool) void;
extern "c" fn broder_test_open_panel() Id;
extern "c" fn broder_test_open_panel_parent() Id;
extern "c" fn broder_test_open_panel_complete(Id, bool) void;
fn testOpenFilePanel(w: *Window, input: enum { single, multiple, directory }, multiple: bool, directories: bool) !void {
    // Hidden WebKit views do not receive WindowServer mouse dispatch. Ask the
    // real HTML input to activate; WebKit must invoke the production delegate.
    o.release(try testJavaScript(w.web(), switch (input) {
        .single => "single.click(); 'clicked'",
        .multiple => "multiple.click(); 'clicked'",
        .directory => "directory.click(); 'clicked'",
    }));
    const deadline = model.now() + 8;
    while (w.file_panel == null and model.now() < deadline) pump();
    try std.testing.expect(w.file_panel != null);
    const panel = broder_test_open_panel();
    try std.testing.expect(panel != null and broder_test_open_panel_parent() == w.native);
    try std.testing.expectEqual(multiple, send(panel, "allowsMultipleSelection", bool, .{}));
    try std.testing.expectEqual(directories, send(panel, "canChooseDirectories", bool, .{}));
    try std.testing.expectEqual(!directories, send(panel, "canChooseFiles", bool, .{}));
    try std.testing.expect(!send(panel, "canCreateDirectories", bool, .{}));
}
fn testWebFilePanels() !void {
    broder_test_open_panel_install(true);
    defer {
        if (broder_test_open_panel() != null) broder_test_open_panel_complete(null, false);
        broder_test_open_panel_install(false);
    }
    const files = try TestFiles.init();
    defer files.deinit();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const web = w.web();
        try testFilePage(web);
        o.release(try testJavaScript(web, "single.accept='.txt,image/*,application/pdf'; 'accept filter'"));
        try testOpenFilePanel(w, .single, false, false);
        const content_types = send(broder_test_open_panel(), "allowedContentTypes", Id, .{});
        try std.testing.expectEqual(@as(usize, 3), send(content_types, "count", usize, .{}));
        inline for (.{ "public.plain-text", "public.image", "com.adobe.pdf" }) |identifier| {
            const type_ = send(o.cls("UTType"), "typeWithIdentifier:", Id, .{str(identifier)});
            try std.testing.expect(send(content_types, "containsObject:", bool, .{type_}));
        }
        const single = send(o.cls("NSArray"), "arrayWithObject:", Id, .{send(files.urls, "firstObject", Id, .{})});
        broder_test_open_panel_complete(single, true);
        try std.testing.expect(w.file_panel == null);
        try testFileResult(web, false);
        o.release(try testJavaScript(web, "window.result=''; 'reset'"));
        try testOpenFilePanel(w, .multiple, true, false);
        try std.testing.expectEqual(@as(usize, 0), send(send(broder_test_open_panel(), "allowedContentTypes", Id, .{}), "count", usize, .{}));
        broder_test_open_panel_complete(files.urls, true);
        try testFileResult(web, true);
        o.release(try testJavaScript(web, "window.result=''; 'reset'"));
        try testOpenFilePanel(w, .single, false, false);
        broder_test_open_panel_complete(null, false);
        const cancelled = try testJavaScript(web, "window.result");
        defer o.release(cancelled);
        try std.testing.expectEqualStrings("", o.text(cancelled));
        inline for (.{
            .{ "single.accept='audio/*,video/*'; 'accept filter'", @as(usize, 2) },
            .{ "single.accept='.txt,text/plain,.txt'; 'accept filter'", @as(usize, 1) },
            .{ "single.accept='application/x-broder-unknown'; 'accept filter'", @as(usize, 0) },
            .{ "single.accept='.broder-test-ext'; 'accept filter'", @as(usize, 1) },
        }) |filter| {
            o.release(try testJavaScript(web, filter[0]));
            try testOpenFilePanel(w, .single, false, false);
            try std.testing.expectEqual(filter[1], send(send(broder_test_open_panel(), "allowedContentTypes", Id, .{}), "count", usize, .{}));
            broder_test_open_panel_complete(null, false);
        }
        o.release(try testJavaScript(web, "directory.accept='.txt'; 'directory filter'"));
        // Selecting a directory is handed to WebKit for recursive enumeration.
        try testOpenFilePanel(w, .directory, false, true);
        try std.testing.expectEqual(@as(usize, 0), send(send(broder_test_open_panel(), "allowedContentTypes", Id, .{}), "count", usize, .{}));
        const directory = send(o.cls("NSArray"), "arrayWithObject:", Id, .{files.directory});
        broder_test_open_panel_complete(directory, true);
        const directory_deadline = model.now() + 8;
        var enumerated = false;
        while (!enumerated and model.now() < directory_deadline) {
            const result = try testJavaScript(web, "String(directory.files.length === 2 && Array.from(directory.files).every(f => f.webkitRelativePath.includes('/')))");
            enumerated = eqText(result, "true");
            o.release(result);
            if (!enumerated) pump();
        }
        try std.testing.expect(enumerated);
        // Cancellation detaches the native callback from the browser before
        // tab changes, navigation, movement, disposal or a late OK response.
        for (0..5) |lifecycle| {
            if (w.web() == null) try load(w, w.selected().?, a.url("about:blank"));
            try testFilePage(w.web());
            try testOpenFilePanel(w, .single, false, false);
            switch (lifecycle) {
                0 => {
                    _ = try w.store.add(.web, a.url("about:blank"), true);
                    try w.sync();
                },
                1 => try load(w, w.selected().?, a.url("about:blank")),
                2 => {
                    const child_index = windows.items.len;
                    const selected = w.selected().?;
                    const index = std.mem.indexOfScalar(*Tab, w.tabs.items, selected).?;
                    try moveTab(w, index);
                    closeWindow(windows.items[child_index]);
                },
                3 => {
                    try w.store.close(w.selected().?.id);
                    try w.sync();
                },
                4 => closeWindow(w),
                else => unreachable,
            }
            try std.testing.expect(w.file_panel == null);
            broder_test_open_panel_complete(files.urls, true);
            pump();
        }
    }
    try std.testing.expect(broder_test_desktop_isolated());
}

fn testPopupClosure() !void {
    const files = try TestFiles.init();
    defer files.deinit();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const source = w.selected().?;
        try testFilePage(source.web);
        const preferences = send(send(source.web, "configuration", Id, .{}), "preferences", Id, .{});
        // Allow the test script to open a popup without WindowServer input.
        send(preferences, "setJavaScriptCanOpenWindowsAutomatically:", void, .{true});
        for (0..3) |scenario| {
            const opened = try testJavaScript(source.web, "window.popup=window.open('about:blank', 'broder-test-popup'); String(!!popup)");
            defer o.release(opened);
            try std.testing.expectEqualStrings("true", o.text(opened));
            const opened_deadline = model.now() + 8;
            while (w.tabs.items.len != 2 and model.now() < opened_deadline) pump();
            try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
            try std.testing.expect(w.selected() == source);
            const popup = w.tabs.items[1];
            const popup_web = o.retain(popup.web);
            defer o.release(popup_web);
            var child: ?*Window = null;
            defer if (child) |other| if (!other.closed) closeWindow(other);
            if (scenario == 1) {
                try w.store.select(popup.id);
                try w.sync();
            } else if (scenario == 2) {
                const next = windows.items.len;
                try moveTab(w, 1);
                child = windows.items[next];
                try std.testing.expect(child.?.web() == popup_web);
            }
            o.release(try testJavaScript(source.web, "popup.close(); 'closed'"));
            const closed_deadline = model.now() + 8;
            while ((forWeb(popup_web) != null or (child != null and !child.?.closed)) and model.now() < closed_deadline) pump();
            try std.testing.expect(forWeb(popup_web) == null);
            try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
            try std.testing.expect(w.selected() == source and !w.closed);
            if (child) |other| try std.testing.expect(other.closed);
            // Duplicate/late delegate delivery cannot close the opener.
            send(delegate, "webViewDidClose:", void, .{popup_web});
            try std.testing.expect(!w.closed and w.tabs.items.len == 1);
        }
        const alive = try testJavaScript(source.web, "document.title");
        defer o.release(alive);
        try std.testing.expectEqualStrings("File integration test", o.text(alive));
        const drag = broder_test_drag_create(source.web, null, files.urls, 30);
        defer broder_test_drag_dispose(drag);
        try std.testing.expect(broder_test_drag_target(drag) == source.web);
    }
    try std.testing.expect(broder_test_desktop_isolated());
}

extern "c" fn broder_test_web_fullscreen_state(Id, isize) void;
fn testMetadataObservations() !void {
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const tab = w.selected().?;
        const web = o.retain(tab.web);
        defer o.release(web);
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Initial event title</title>"), a.url("https://events.broder.test/page") });
        const deadline = model.now() + 8;
        while ((tab.visit == null or !eqText(tab.title, "Initial event title")) and model.now() < deadline) pump();
        try std.testing.expect(tab.visit != null);
        const visit = tab.visit.?;
        _ = try w.store.add(.web, null, true);
        try w.sync(); // Background titles, as well as the selected URL, reach the cell.
        o.release(try testJavaScript(web, "document.title='Title after loading'; history.replaceState({}, '', '/replaced'); 'done'"));
        const changed_deadline = model.now() + 8;
        while ((!eqText(tab.title, "Title after loading") or !eqText(tab.url, "https://events.broder.test/replaced")) and model.now() < changed_deadline) pump();
        try std.testing.expectEqualStrings("Title after loading", o.text(tab.title));
        try std.testing.expectEqualStrings("Title after loading", o.text(send(ui.native.id(tab.cell.?.title), "stringValue", Id, .{})));
        try std.testing.expectEqualStrings("https://events.broder.test/replaced", o.text(try w.store.db.string("SELECT url FROM tabs WHERE id=?", &.{value(tab.id)})));
        try std.testing.expectEqualStrings("Title after loading", o.text(try w.store.db.string("SELECT title FROM visits WHERE id=?", &.{.{ .integer = visit }})));
        // Repeated KVO notifications must not write the same metadata again.
        try w.store.db.exec("CREATE TEMP TABLE metadata_writes(n); CREATE TEMP TRIGGER metadata_write AFTER UPDATE OF url,title ON tabs BEGIN INSERT INTO metadata_writes VALUES (1); END");
        send(web, "willChangeValueForKey:", void, .{str("title")});
        send(web, "didChangeValueForKey:", void, .{str("title")});
        pump();
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM metadata_writes", &.{}));
        try w.store.db.exec("DROP TRIGGER metadata_write; DROP TABLE metadata_writes");
        // A rejected history write must roll back the tab row and leave cached
        // metadata unchanged, so a later delivery of the same values can retry.
        WebKit.setObserving(tab.page.?, false);
        o.release(try testJavaScript(web, "document.title='Recovered metadata'; history.replaceState({}, '', '/recovered'); 'done'"));
        const native_deadline = model.now() + 8;
        while ((!eqText(send(web, "title", Id, .{}), "Recovered metadata") or !std.mem.eql(u8, a.absolute(send(web, "URL", Id, .{})), "https://events.broder.test/recovered")) and model.now() < native_deadline) pump();
        try std.testing.expectEqualStrings("Recovered metadata", o.text(send(web, "title", Id, .{})));
        try std.testing.expectEqualStrings("https://events.broder.test/recovered", a.absolute(send(web, "URL", Id, .{})));
        const generation = tab.icon_generation;
        {
            try w.store.db.exec("CREATE TEMP TRIGGER reject_history BEFORE UPDATE ON visits BEGIN SELECT RAISE(ABORT,'metadata failure fixture'); END");
            defer w.store.db.exec("DROP TRIGGER reject_history") catch {};
            try std.testing.expectError(error.SQLite, updateMetadata(w, tab));
            try std.testing.expectEqualStrings("Title after loading", o.text(tab.title));
            try std.testing.expectEqualStrings("https://events.broder.test/replaced", o.text(tab.url));
            try std.testing.expectEqual(generation, tab.icon_generation);
            try std.testing.expectEqualStrings("Title after loading", o.text(try w.store.db.string("SELECT title FROM tabs WHERE id=?", &.{value(tab.id)})));
            try std.testing.expectEqualStrings("Title after loading", o.text(try w.store.db.string("SELECT title FROM visits WHERE id=?", &.{.{ .integer = visit }})));
        }
        WebKit.setObserving(tab.page.?, true);
        const recovered_deadline = model.now() + 8;
        while (!eqText(tab.title, "Recovered metadata") and model.now() < recovered_deadline) pump();
        try std.testing.expectEqualStrings("Recovered metadata", o.text(tab.title));
        try std.testing.expectEqualStrings("Recovered metadata", o.text(try w.store.db.string("SELECT title FROM visits WHERE id=?", &.{.{ .integer = visit }})));
        {
            try w.store.db.exec("CREATE TEMP TABLE history_writes(n); CREATE TEMP TRIGGER history_write AFTER UPDATE OF title ON visits BEGIN INSERT INTO history_writes VALUES (1); END");
            defer w.store.db.exec("DROP TRIGGER history_write; DROP TABLE history_writes") catch {};
            o.release(try testJavaScript(web, "history.replaceState({}, '', '/url-only'); 'done'"));
            const url_deadline = model.now() + 8;
            while (!eqText(tab.url, "https://events.broder.test/url-only") and model.now() < url_deadline) pump();
            try std.testing.expectEqualStrings("https://events.broder.test/url-only", o.text(tab.url));
            try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM history_writes", &.{}));
        }
        // Moving preserves the registration; callback ownership follows the view.
        try moveTab(w, 0);
        const moved = windows.items[windows.items.len - 1];
        defer if (!moved.closed) closeWindow(moved);
        try std.testing.expect(moved.web() == web and tab.page != null);
        o.release(try testJavaScript(web, "document.title='Moved title'; history.pushState({}, '', '/pushed#hash'); 'done'"));
        const moved_deadline = model.now() + 8;
        while ((!eqText(tab.title, "Moved title") or !eqText(tab.url, "https://events.broder.test/pushed#hash")) and model.now() < moved_deadline) pump();
        try std.testing.expectEqualStrings("Moved title", o.text(try moved.store.db.string("SELECT title FROM tabs WHERE id=?", &.{value(tab.id)})));
        try std.testing.expectEqualStrings("https://events.broder.test/pushed#hash", o.text(send(ui.native.id(tab.cell.?.title), "stringValue", Id, .{})));
        // Popup creation replaces the provisional WebView; the replacement must
        // receive its own metadata observer even before its first navigation.
        const config = o.new("WKWebViewConfiguration");
        defer o.release(config);
        const popup = createWeb(delegate, o.sel("webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"), web, config, null, null);
        try std.testing.expect(popup != null);
        const popup_tab = forWeb(popup).?.tab;
        _ = send(popup, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Popup initial</title>"), a.url("about:blank") });
        const popup_deadline = model.now() + 8;
        while (!eqText(popup_tab.title, "Popup initial") and model.now() < popup_deadline) pump();
        o.release(try testJavaScript(popup, "document.title='Popup callback'; 'done'"));
        const popup_changed_deadline = model.now() + 8;
        while (!eqText(popup_tab.title, "Popup callback") and model.now() < popup_changed_deadline) pump();
        try std.testing.expectEqualStrings("Popup callback", o.text(try moved.store.db.string("SELECT title FROM tabs WHERE id=?", &.{value(popup_tab.id)})));
        // Queue a callback, then close both owners (including private storage)
        // before delivery. The retained WebView can still emit after disposal.
        send(web, "willChangeValueForKey:", void, .{str("title")});
        send(web, "didChangeValueForKey:", void, .{str("title")});
        closeWindow(w);
        closeWindow(moved);
        send(web, "willChangeValueForKey:", void, .{str("URL")});
        send(web, "didChangeValueForKey:", void, .{str("URL")});
        pump();
    }
}

fn testTabSyncFailureCleanup() !void {
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(w);
        const original = w.selected().?;
        const original_page = original.page;
        const added = try w.store.add(.web, a.url("about:blank"), false);
        // Fail after a new WebView and its observer have been created.
        {
            try w.store.db.exec("CREATE TEMP TRIGGER reject_tab_load BEFORE UPDATE OF url ON tabs BEGIN SELECT RAISE(ABORT,'tab load failure fixture'); END");
            defer w.store.db.exec("DROP TRIGGER reject_tab_load") catch {};
            try std.testing.expectError(error.SQLite, w.sync());
            try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
            try std.testing.expect(w.tabs.items[0] == original and original.page.?.userdata == original_page.?.userdata);
        }
        // Fail after one new tab has entered the provisional list, exercising
        // list cleanup as well as cleanup of the currently constructing tab.
        try w.store.db.execute("INSERT INTO tabs(id,window_id,position,kind,title) VALUES ('invalid-event-tab',?,99,'invalid','Invalid fixture')", &.{value(w.store.window)});
        try std.testing.expectError(error.InvalidTabKind, w.sync());
        try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
        try std.testing.expect(w.tabs.items[0] == original);
        try w.store.db.exec("DELETE FROM tabs WHERE id='invalid-event-tab'");
        // Now commit the list, then fail the attachment query. The committed
        // list must stay owned by the window, usable on retry and on closure.
        {
            try w.store.db.exec("ALTER TABLE tab_focus RENAME TO unavailable_focus");
            defer w.store.db.exec("ALTER TABLE unavailable_focus RENAME TO tab_focus") catch {};
            try std.testing.expectError(error.SQLite, w.sync());
            try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
            try std.testing.expect(w.tabs.items[0] == original);
            try std.testing.expect(eq(w.tabs.items[1].id, added));
        }
        try w.sync();
        try std.testing.expect(w.tabs.items[0] == original and original.page.?.userdata == original_page.?.userdata);
        try std.testing.expect(w.tabs.items[1].page != null);
        // Drain callbacks queued by both failed constructions and the live view.
        pump();
        pump();
    }
}

fn testAttachmentEvents() !void {
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        const first = w.selected().?;
        _ = try w.store.add(.web, a.url("about:blank"), true);
        try w.sync();
        try std.testing.expect(send(first.web, "superview", Id, .{}) == w.content);
        try std.testing.expect(send(first.web, "isHidden", bool, .{}));
        try std.testing.expect(w.attachment_timer != null);
        // Bring the actual SQL deadline close without waiting a full minute.
        try w.store.db.execute("UPDATE tab_focus SET last_active_at=? WHERE tab_id=?", &.{ .{ .real = model.now() - 59.9 }, value(first.id) });
        try w.attach();
        const old_timer = o.retain(w.attachment_timer);
        defer o.release(old_timer);
        try w.store.select(first.id);
        try w.sync();
        try std.testing.expect(!send(old_timer, "isValid", bool, .{}));
        try std.testing.expect(!send(first.web, "isHidden", bool, .{}));
        // Only the background tab expires; selected tabs have no deadline.
        const background = w.tabs.items[1];
        try w.store.db.execute("UPDATE tab_focus SET last_active_at=? WHERE tab_id=?", &.{ .{ .real = model.now() - 59.9 }, value(background.id) });
        try w.attach();
        const deadline = model.now() + 2;
        while (send(background.web, "superview", Id, .{}) != null and model.now() < deadline) pump();
        try std.testing.expect(send(background.web, "superview", Id, .{}) == null);
        try std.testing.expect(send(first.web, "superview", Id, .{}) == w.content);
        try std.testing.expect(w.attachment_timer == null and w.attachment_expiry == null);
        try w.store.select(background.id);
        try w.sync();
        try std.testing.expect(send(background.web, "superview", Id, .{}) == w.content);
        const closing_timer = o.retain(w.attachment_timer);
        defer o.release(closing_timer);
        closeWindow(w);
        try std.testing.expect(!send(closing_timer, "isValid", bool, .{}));
        send(closing_timer, "fire", void, .{});
        pump();
    }
}

fn testPageFullscreenOwnership() !void {
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer send(w.native, "performClose:", void, .{@as(Id, null)});
        w.dismissPalette();
        const web = w.web();
        const preferences = send(send(web, "configuration", Id, .{}), "preferences", Id, .{});
        try std.testing.expect(send(preferences, "isElementFullscreenEnabled", bool, .{}));
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(@embedFile("fixtures/fullscreen.html")), a.url("about:blank") });
        const deadline = model.now() + 8;
        while (!eqText(send(web, "title", Id, .{}), "Page fullscreen test") and model.now() < deadline) pump();
        const enabled = try testJavaScript(web, "String(document.fullscreenEnabled)");
        defer o.release(enabled);
        try std.testing.expectEqualStrings("true", o.text(enabled));
        const host = native_ui.view("BroderView", o.rect(0, 0, 1920, 1080));
        defer o.release(host);
        const fullscreen_frame = o.rect(0, 0, 1920, 1080);
        native_ui.add(host, web);
        native_ui.frame(web, fullscreen_frame);
        defer broder_test_web_fullscreen_state(web, 0);
        for ([_]isize{ 1, 2, 3 }) |state| {
            broder_test_web_fullscreen_state(web, state);
            try w.sync(); // Includes attach, layout and focus restoration.
            pump();
            try std.testing.expect(send(web, "superview", Id, .{}) == host);
            try std.testing.expectEqual(fullscreen_frame, send(web, "frame", o.Rect, .{}));
            try std.testing.expect(!send(web, "isHidden", bool, .{}));
        }
        broder_test_web_fullscreen_state(web, 0);
        // Fullscreen KVO alone must restore the normal hierarchy.
        const exit_deadline = model.now() + 2;
        while (send(web, "superview", Id, .{}) != w.content and model.now() < exit_deadline) pump();
        try std.testing.expect(send(web, "superview", Id, .{}) == w.content);
        try std.testing.expectEqual(native_ui.bounds(w.content), send(web, "frame", o.Rect, .{}));
        try std.testing.expect(w.web() == web);
        // Expiry/selection can happen while WebKit owns the view. Even an
        // expired background page remains untouched until the exit callback.
        broder_test_web_fullscreen_state(web, 1);
        native_ui.add(host, web);
        native_ui.frame(web, fullscreen_frame);
        _ = try w.store.add(.web, null, true);
        try w.sync();
        const fullscreen_tab = w.tabs.items[0];
        try w.store.db.execute("UPDATE tab_focus SET last_active_at=? WHERE tab_id=?", &.{ .{ .real = model.now() - 59.9 }, value(fullscreen_tab.id) });
        try w.attach();
        broder_test_web_fullscreen_state(web, 2);
        const expiry_deadline = model.now() + 2;
        while (w.attachment_timer != null and model.now() < expiry_deadline) pump();
        try std.testing.expect(w.attachment_timer == null);
        try std.testing.expect(send(web, "superview", Id, .{}) == host);
        try std.testing.expectEqual(fullscreen_frame, send(web, "frame", o.Rect, .{}));
        try std.testing.expect(!send(web, "isHidden", bool, .{}));
        broder_test_web_fullscreen_state(web, 3);
        try w.attach();
        try std.testing.expect(send(web, "superview", Id, .{}) == host);
        broder_test_web_fullscreen_state(web, 0);
        const detached_deadline = model.now() + 2;
        while (send(web, "superview", Id, .{}) != null and model.now() < detached_deadline) pump();
        try std.testing.expect(send(web, "superview", Id, .{}) == null);
    }
}

test "Engine interface drives tabs with a non-WebKit native view" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    var backend = @import("engine/TestEngine.zig"){};
    chosen_engine = backend.engine();
    defer chosen_engine = null;
    defer finishTestApplication();
    // The engine does not allocate a view for the native start page.
    const w = try makeWindow(null, null);
    try std.testing.expectEqual(@as(usize, 0), backend.created);
    const tab = w.selected().?;
    try load(w, tab, a.url("https://engine.broder.test/first"));
    const page = backend.last.?;
    try std.testing.expect(!tab.isWebKit());
    try std.testing.expectEqualStrings("https://engine.broder.test/first", page.value.url);
    page.finish("Engine-owned page");
    try std.testing.expectEqualStrings("Engine-owned page", o.text(tab.title));
    try std.testing.expect(tab.visit != null);
    try std.testing.expectEqualStrings("Engine-owned page", o.text(try w.store.db.string("SELECT title FROM visits WHERE id=?", &.{.{ .integer = tab.visit.? }})));
    try perform(w, .back);
    try std.testing.expectEqual(Engine.Direction.back, page.last_direction.?);
    try perform(w, .forward);
    try std.testing.expectEqual(Engine.Direction.forward, page.last_direction.?);
    try perform(w, .reload);
    try std.testing.expectEqual(@as(usize, 1), page.reloads);
    try std.testing.expectError(error.Unsupported, perform(w, .reload_origin));
    try perform(w, .zoom_in);
    try std.testing.expectApproxEqAbs(@as(f64, 1.1), page.value.zoom, 0.000001);
    try perform(w, .zoom_reset);
    try std.testing.expectEqual(@as(f64, 1), page.value.zoom);
    const new_tab = try w.store.add(.web, null, true);
    try w.sync();
    try std.testing.expect(!page.active);
    try std.testing.expectEqual(@as(usize, 1), backend.created);
    try w.store.select(tab.id);
    try w.sync();
    try std.testing.expect(page.active);
    // Live moves preserve the owning handle, and late events resolve its new window.
    const other = try makeWindowWithInitial(null, null, false);
    try moveTabTo(w, 0, other, 0, false);
    try std.testing.expect(other.selected().?.page.?.userdata == @as(*anyopaque, @ptrCast(page)));
    page.finish("Title after moving");
    try std.testing.expectEqualStrings("Title after moving", o.text(other.selected().?.title));
    try std.testing.expect(eq(w.selected().?.id, new_tab));
    try std.testing.expectError(error.Unsupported, backend.engine().createPrivateStorage());
    const foreign_storage = try webkit_backend.engine().createPrivateStorage();
    defer foreign_storage.deinit();
    try std.testing.expectError(error.InvalidStorage, backend.engine().create(.{ .events = .{ .emit = pageEvent }, .storage = foreign_storage }));
    try std.testing.expectEqual(@as(usize, 1), backend.created);
    closeWindow(other);
    try std.testing.expectEqual(@as(usize, 1), backend.destroyed);
}

test "Engine WebKit metadata, popup and failed tab creation lifetimes" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    try testMetadataObservations();
    try testTabSyncFailureCleanup();
    try testPopupClosure();
}

// The optional build step supplies a throwaway profile and the real runtime.
// Keep this at the end: Ladybird's native event loop has process lifetime.
test "Engine Ladybird native tab integration" {
    const profile = getenv("BRODER_LADYBIRD_TEST_PROFILE") orelse return error.SkipZigTest;
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer chosen_engine = null;
    defer finishTestApplication();
    try selectEngine(str(std.mem.span(profile)));
    try std.testing.expectEqualStrings("Ladybird", browserEngine().name());
    const w = try makeWindow(null, null);
    const tab = w.selected().?;
    try std.testing.expect(tab.page == null);
    var port: c_int = 0;
    const server = broder_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer broder_test_private_server_stop(server);
    var address: [128]u8 = undefined;
    const fixture = a.url(try std.fmt.bufPrint(&address, "http://127.0.0.1:{d}/engine", .{port}));
    try load(w, tab, fixture);
    try std.testing.expect(!tab.isWebKit());
    try waitForEngineTitle(tab, "Ladybird in Broder");
    const visited_deadline = model.now() + 5;
    while (tab.visit == null and model.now() < visited_deadline) pump();
    try std.testing.expect(tab.visit != null);
    const page = tab.page.?;
    try std.testing.expect(send(tab.web, "superview", Id, .{}) == w.content);
    try perform(w, .zoom_in);
    try std.testing.expectApproxEqAbs(@as(f64, 1.1), page.state().zoom, 0.000001);
    try load(w, tab, a.url("data:text/html,%3Ctitle%3ESecond%3C/title%3E"));
    try waitForEngineTitle(tab, "Second");
    try std.testing.expect(page.state().can_go_back);
    try perform(w, .back);
    try waitForEngineTitle(tab, "Ladybird in Broder");
    const other = try makeWindowWithInitial(null, null, false);
    try moveTabTo(w, 0, other, 0, false);
    try std.testing.expect(other.selected().?.page.?.userdata == page.userdata);
    try std.testing.expect(send(tab.web, "superview", Id, .{}) == other.content);
    const Search = struct {
        done: bool = false,
        found: bool = false,
        fn complete(raw: ?*anyopaque, result: Engine.Error!bool) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.done = true;
            self.found = result catch false;
        }
    };
    var search = Search{};
    page.find(.{ .text = "Broder engine fixture", .userdata = &search, .done = Search.complete });
    const deadline = model.now() + 15;
    while (!search.done and model.now() < deadline) pump();
    try std.testing.expect(search.done and search.found);
    closeWindow(other);
    pump(); // Queued engine events must have been revoked by teardown.
}

fn waitForEngineTitle(tab: *Tab, title: []const u8) !void {
    const deadline = model.now() + 30;
    while ((!eqText(tab.title, title) or tab.page.?.state().loading) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings(title, o.text(tab.title));
    try std.testing.expect(!tab.page.?.state().loading);
}
