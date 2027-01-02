const std = @import("std");
const builtin = @import("builtin");
const o = @import("objc.zig");
const native_ui = @import("ui_native.zig");
const ui = @import("ui.zig");
const palette = @import("palette.zig");
const palette_chrome = @import("palette_chrome.zig");
const tab_cell = @import("tab_cell.zig");
const tab_colors = @import("tab_colors.zig");
const page_contents = @import("page_contents.zig");
const tab_strip = @import("tab_strip.zig");
const sidebar_ui = @import("sidebar_toolbar.zig");
const tab_trails = @import("tab_trails.zig");
const tab_motion = @import("tab_animation.zig");
const tab_drag = @import("tab_drag.zig");
const favicons = @import("favicons.zig");
const browser_session = @import("browser_session.zig");
const web_host = @import("web_host.zig");
const gpu_process = @import("gpu_process.zig");
const window_features = @import("window_features.zig");
const internal_pages = @import("internal_pages.zig");
const internal_bridge = @import("internal_bridge.zig");
const agent = @import("agent.zig");
const settings_service = @import("settings_service.zig");
const chrome_look = @import("appearance.zig");
const app_links = @import("app_links.zig");
const settings_commands = @import("settings_commands.zig");
const history_service = @import("history_service.zig");
const bookmarks_service = @import("bookmarks_service.zig");
const extensions_bridge = @import("extensions_bridge.zig");
const j = @import("internal_json.zig");
pub var icon_cache = favicons.Cache{ .changed = navigation.iconsChanged };
const a = @import("address.zig");
const bang = @import("omnibox/bang.zig");
const omnibox = @import("omnibox/input.zig");
const model = @import("store.zig");
const activity = @import("activity.zig");
const sql = @import("database.zig");
const policies = @import("policies.zig");
const adblock = @import("adblock.zig");
const downloads = @import("downloads.zig");
const observations = @import("observations.zig");
const web_inspector = @import("web_inspector.zig");
const file_types = @import("file_types.zig");
const passkeys = @import("passkeys.zig");
const internal_requests = @import("internal_requests.zig");
const navigation = @import("navigation.zig");
const menus = @import("menus.zig");
const downloads_page = @import("downloads_page.zig");
const rui_dialogs = @import("rui_dialogs.zig");
const rui_host = @import("rui_host.zig");
pub var blocker: ?adblock.Blocker = null;
pub var download_manager: ?downloads.Manager = null;
pub var extension_manager: Id = null;
pub var website_data: Id = null;
pub const ExtensionReply = *const fn (Id, Id, Id, Id) callconv(.c) void;
pub extern "c" fn origami_extensions_create(Id, Id, *const fn () callconv(.c) void, *const fn (c_int, Id, Id, Id) callconv(.c) Id) Id;
extern "c" fn origami_extensions_destroy(Id) void;
pub extern "c" fn origami_extensions_controller(Id) Id;
extern "c" fn origami_extensions_sync(Id, Id) void;
extern "c" fn origami_extensions_toolbar(Id, Id) Id;
extern "c" fn origami_extensions_toolbar_width(Id, Id) f64;
extern "c" fn origami_extensions_sidebar(Id, Id) Id;
extern "c" fn origami_extensions_sidebar_width(Id, Id) f64;
extern "c" fn origami_extensions_capture_state(Id, Id) c_int;
extern "c" fn origami_extensions_capture_note(Id, Id) Id;
extern "c" fn origami_extensions_capture_menu(Id, Id, Id) void;
extern "c" fn origami_tab_drag_bind(Id, Id, Id, Id, Id) void;
extern "c" fn origami_tab_drag_indicator(Id, f64, bool) void;
extern "c" fn origami_permission(Id, isize) void;
extern "c" fn origami_web_zoom_event(Id, Id) void;
pub extern "c" fn origami_web_zoom_cancel(Id) void;
extern "c" fn origami_web_dismiss_transient_ui(Id) void;
pub extern "c" fn origami_web_zoom_discard(Id) void;
extern "c" fn origami_web_zoom_reset(Id) void;
pub extern "c" fn origami_web_zoom_is_pinching(Id) bool;
const Id = o.Id;
const send = o.send;
const str = o.string;
const alloc = std.heap.c_allocator;
pub extern "c" fn getenv([*:0]const u8) ?[*:0]const u8;
extern "c" fn origami_find(Id, Id, bool, ?*anyopaque, *const fn (?*anyopaque, bool) callconv(.c) void) void;
pub extern "c" fn origami_evaluate(Id, Id, ?*anyopaque, *const fn (?*anyopaque, Id, Id) callconv(.c) void) void;
extern "c" fn origami_block_copy(Id) Id;
extern "c" fn origami_block_release(Id) void;
extern "c" fn origami_alert_done(Id) void;
extern "c" fn origami_confirm_done(Id, bool) void;
extern "c" fn origami_prompt_done(Id, Id) void;
extern "c" fn origami_open_panel_done(Id, Id) void;
extern "c" fn origami_open_panel_create(Id, Id, ?*anyopaque, *const fn (?*anyopaque, Id) callconv(.c) void) Id;
extern "c" fn origami_open_panel_begin(Id, Id) void;
extern "c" fn origami_open_panel_cancel(Id) void;
extern "c" fn origami_document_open(Id, *const fn (Id, Id) callconv(.c) void) void;
extern "c" fn origami_document_save(Id, Id) void;
extern "c" fn origami_document_print(Id, Id) void;
extern "c" fn NSStringFromRect(o.Rect) Id;
pub extern "c" fn NSRectFromString(Id) o.Rect;
extern "c" var NSRunLoopCommonModes: Id;
extern "c" var NSEventTrackingRunLoopMode: Id;
extern "c" var NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification: Id;

pub var application: Id = null;
pub var delegate: Id = null;
pub var database: ?sql.Database = null;
pub var windows: std.ArrayList(*Window) = .empty;
pub var activity_tracker: ?activity.Tracker = null;
var activity_session: Id = null;
var activity_observer: Id = null;
var activity_suspended: u8 = 0;
var activity_needs_input = false;
extern "c" fn origami_activity_start(*const fn (c_uint) callconv(.c) void) Id;
extern "c" fn origami_activity_stop(Id) void;
pub var terminating = false;
pub var ready = false;
pub var pending_urls: std.ArrayList(Id) = .empty;
pub var default_browser_error: Id = null;
pub const command: usize = 1 << 20;
pub const shift: usize = 1 << 17;
pub const option: usize = 1 << 19;
pub const control: usize = 1 << 18;
// Application-wide window appearance; padding and radius follow its frame knobs.
pub var look: chrome_look.Look = .{};
pub var content_inset: f64 = (chrome_look.Look{}).frame_padding;
pub const content_top: f64 = 41;
extern "c" fn origami_appearance_window_color() Id;
extern "c" fn origami_appearance_tint(Id, f64, f64, f64, f64, f64, f64, f64, f64) void;
extern "c" fn origami_appearance_grain(Id, f64) void;
extern "c" fn origami_appearance_fill(Id) void;
extern "c" fn origami_appearance_frame(Id, Id, c_long, f64, bool, f64, f64, f64, f64, f64, f64, f64) void;
fn channels(color: chrome_look.Color) [3]f64 {
    return .{ @as(f64, @floatFromInt(color.r)) / 255, @as(f64, @floatFromInt(color.g)) / 255, @as(f64, @floatFromInt(color.b)) / 255 };
}
fn newAppIcon(icon: chrome_look.AppIcon) Id {
    // Passing nil to AppKit restores the bundle's Classic icon.
    if (icon == .classic) return null;
    if (@import("build_options").bundle_icons) {
        const bundle = send(o.cls("NSBundle"), "mainBundle", Id, .{});
        const resource = send(bundle, "URLForResource:withExtension:subdirectory:", Id, .{ str(@tagName(icon)), str("webp"), str("AppIcons") }) orelse return null;
        return send(send(o.cls("NSImage"), "alloc", Id, .{}), "initWithContentsOfURL:", Id, .{resource});
    }
    const bytes = icon.embeddedAlternate() orelse return null;
    const data = send(o.cls("NSData"), "dataWithBytesNoCopy:length:freeWhenDone:", Id, .{ bytes.ptr, bytes.len, false });
    return send(send(o.cls("NSImage"), "alloc", Id, .{}), "initWithData:", Id, .{data});
}
fn setAppIcon(icon: chrome_look.AppIcon) void {
    const image = newAppIcon(icon);
    defer o.release(image);
    send(application, "setApplicationIconImage:", void, .{image});
}
pub fn loadLook() void {
    const previous_icon = look.app_icon;
    look = if (database) |db| chrome_look.load(db) else .{};
    if (previous_icon != look.app_icon) setAppIcon(look.app_icon);
    content_inset = look.frame_padding;
    const saved = if (database) |db| std.fmt.parseFloat(f64, o.text(db.setting("tabs.sidebarWidth") catch null)) catch tab_strip.sidebar_width else tab_strip.sidebar_width;
    sidebar_width = std.math.clamp(saved, sidebar_min, sidebar_max);
    sidebar_cut = if (database) |db| eqText(db.setting("tabs.sidebarCut") catch null, "1") else false;
}
/// Whether a window with vertical tabs ends its sidebar below the last row,
/// so whatever is behind the window shows through the rest of that column.
/// Off unless chosen in Settings; application-wide like the sidebar's width.
pub var sidebar_cut: bool = false;
/// Width of the vertical tab sidebar, application-wide like the window
/// appearance. Dragging the sidebar's edge sets it.
pub var sidebar_width: f64 = tab_strip.sidebar_width;
pub const sidebar_min: f64 = 140;
pub const sidebar_max: f64 = 600;
extern "c" fn origami_sidebar_resizer(Id) Id;
extern "c" fn origami_window_background(Id) Id;
extern "c" fn origami_window_background_fill(Id, Id) void;
extern "c" fn origami_sidebar_cut(Id) Id;
extern "c" fn origami_sidebar_cut_shape(Id, o.Rect, f64, f64, bool) void;
/// Space kept below the New Tab row before the sidebar is cut away.
const sidebar_cut_margin: f64 = 8;
/// A cut shorter than this would be a notch rather than a view of the desktop.
const sidebar_cut_min: f64 = 80;
/// The sidebar's edge was dragged to `x` in the window's root view, or
/// double-clicked (`x` is NaN) to restore the default width. Every window
/// follows; the width is saved once the drag ends.
export fn origami_sidebar_resize(native: Id, x: f64, finished: bool) void {
    const w = forNative(native) orelse return;
    const wanted = if (std.math.isNan(x)) tab_strip.sidebar_width else x - content_inset;
    sidebar_width = std.math.clamp(wanted, sidebar_min, sidebar_max);
    for (windows.items) |window| if (!window.closed and window.vertical_tabs and (window == w or finished)) window.layout();
    if (!finished) return;
    var buffer: [16]u8 = undefined;
    const db = database orelse return;
    db.setSetting("tabs.sidebarWidth", std.fmt.bufPrint(&buffer, "{d:.0}", .{sidebar_width}) catch return) catch |e| report(e);
}
pub fn appearanceChanged() void {
    loadLook();
    refreshWindowAppearance();
}
fn displayOptionsChanged(_: Id, _: o.Sel, _: Id) callconv(.c) void {
    refreshWindowAppearance();
}
fn refreshWindowAppearance() void {
    for (windows.items) |w| if (!w.closed) {
        w.applyLook();
        w.layout();
    };
}
fn contentFrame(size: o.Size) o.Rect {
    return o.rect(content_inset, content_top, @max(0, size.width - content_inset * 2), @max(0, size.height - content_top - content_inset));
}
pub const Action = enum(isize) { new_tab, new_window, new_private_window, address, palette, close_tab, close_window, close_others, reopen, reopen_tab, reopen_window, back, forward, reload, reload_origin, stop, history, downloads, settings, extensions, find, find_selection, find_next, find_previous, zoom_in, zoom_out, zoom_reset, next_tab, previous_tab, inspector, profile, open_file, save_page, print_page, fullscreen, minimize, quit, toggle_tab_orientation, bookmarks, bookmark_page, toggle_trails };
fn privateColor(lightness: f64) Id {
    return send(o.cls("NSColor"), "colorWithSRGBRed:green:blue:alpha:", Id, .{ lightness * 1.15, lightness * 0.72, lightness * 1.65, @as(f64, 1) });
}
// One retained request per document bounds unsolicited popup state. Returning
// nil to WebKit keeps window.open() synchronous and correctly returns null.
const BlockedPopup = struct {
    configuration: Id,
    request: Id,
    features: Id,
    notice_until: f64,
    fn deinit(self: BlockedPopup) void {
        o.release(self.configuration);
        o.release(self.request);
        o.release(self.features);
    }
};
const PendingAppLink = struct {
    url: Id,
    scheme: Id,
    origin: Id,
    fn deinit(self: PendingAppLink) void {
        o.release(self.url);
        o.release(self.scheme);
        o.release(self.origin);
    }
};
pub const Tab = struct {
    id: Id,
    kind: model.Kind,
    web: Id = null,
    observation: Id = null,
    url: Id = null,
    title: Id = null,
    draft: Id = null,
    draft_bang: bang.Input = .{},
    last_url: Id = null,
    visit: ?i64 = null,
    navigation: Id = null,
    /// The navigation the user started through Origami (an address, a bookmark,
    /// Back or Forward), until another one starts or the tab stops loading.
    /// Only this one shows where the tab is going before it gets there; see
    /// `navigation.shownURL`.
    direction: Id = null,
    /// The address the tab was last sent to, when the user typed it without a
    /// scheme and Origami chose "https://" for it, until a page arrives. If
    /// that address fails, the error page offers it over HTTP.
    assumed: Id = null,
    navigation_source: ?i64 = null,
    awaiting_response: bool = false,
    navigation_pending: bool = false,
    navigation_recorded: bool = false,
    cell: ?tab_cell.Cell = null,
    /// The tab this one was opened from, when it was opened from one.
    source: Id = null,
    /// The trail of tabs opened from this one is folded.
    collapsed: bool = false,
    /// The color the user gave the tab. Its trail shows it too.
    color: ?tab_colors.Color = null,
    favicon: Id = null,
    icon_candidates: Id = null,
    icon_candidate: usize = 0,
    icon_generation: u64 = 0,
    web_icon_offered: bool = false,
    blocked_popup: ?BlockedPopup = null,
    /// Set when the user cancels an app prompt. The document can ask again only
    /// from a user gesture, so a script cannot reopen the prompt in a loop.
    app_link_dismissed: bool = false,
    /// An app link requested while the tab was in the background. Like Chrome's
    /// tab-modal prompt, it is shown when the user selects the tab, unless the
    /// tab navigates first.
    pending_app_link: ?PendingAppLink = null,
    /// The load that replaces a navigation whose response WebKit lost.
    recovery: Id = null,
    /// A page opened this tab's view, and no page of its own has arrived in
    /// it: the view holds the empty document its opener can write into.
    page_opened: bool = false,
    /// The view has shown nothing yet: no page has arrived in it, and it is
    /// still hidden. Such a tab can say where it is going, so nothing in it
    /// may ask the user anything under that address.
    pub fn awaitsPage(self: *Tab) bool {
        return self.web != null and send(self.web, "_committedURL", Id, .{}) == null and send(self.web, "alphaValue", f64, .{}) == 0;
    }
    pub fn clearBlockedPopup(self: *Tab) void {
        if (self.blocked_popup) |popup| popup.deinit();
        self.blocked_popup = null;
    }
    pub fn clearPendingAppLink(self: *Tab) void {
        if (self.pending_app_link) |link| link.deinit();
        self.pending_app_link = null;
    }
    /// `asked` is what WebKit returned for a navigation the user asked Origami
    /// for, or null when none is on its way any more.
    pub fn direct(self: *Tab, asked: Id) void {
        _ = o.retain(asked);
        o.release(self.direction);
        self.direction = asked;
    }
    /// `url` is an address whose "https://" Origami supplied, or null.
    pub fn assume(self: *Tab, url: Id) void {
        _ = o.retain(url);
        o.release(self.assumed);
        self.assumed = url;
    }
    fn deinit(self: *Tab) void {
        agent.left(o.text(self.url), "");
        self.clearBlockedPopup();
        self.clearPendingAppLink();
        origami_web_zoom_discard(self.web);
        self.stopObserving();
        if (self.cell) |*cell| cell.remove();
        o.release(self.favicon);
        o.release(self.icon_candidates);
        o.release(self.recovery);
        if (self.web != null) {
            if (pageForKind(self.kind) != null) internal_bridge.dispose(self.web) else passkeys.unregister(self.web);
            web_inspector.close(self.web);
            send(self.web, "stopLoading", void, .{});
            send(self.web, "setNavigationDelegate:", void, .{@as(Id, null)});
            send(self.web, "setUIDelegate:", void, .{@as(Id, null)});
            native_ui.remove(self.web);
            // stopLoading only cancels navigation. Close the page even when a
            // native event, inspector, or pending snapshot still retains its view.
            send(self.web, "_close", void, .{});
            o.release(self.web);
            // WebKit's GPU process can keep a closed page's surfaces.
            gpu_process.scheduleCheck(collectWebViews);
        }
        o.release(self.id);
        o.release(self.source);
        o.release(self.url);
        o.release(self.title);
        o.release(self.draft);
        o.release(self.last_url);
        o.release(self.navigation);
        o.release(self.direction);
        o.release(self.assumed);
        alloc.destroy(self);
    }
    pub fn stopObserving(self: *Tab) void {
        observations.origami_observation_stop(self.observation);
        self.observation = null;
    }
    pub fn invalidateIconLookup(self: *Tab) void {
        self.icon_generation += 1;
        self.web_icon_offered = false;
        o.release(self.icon_candidates);
        self.icon_candidates = null;
        self.icon_candidate = 0;
    }
    fn observeNewPage(self: *Tab) void {
        self.awaitPaint();
        self.observe();
    }
    pub fn awaitPaint(self: *Tab) void {
        // WebKit can composite a blank surface while the server is still responding.
        // Keep the view attached so it can deliver its first painted frame.
        send(self.web, "setAlphaValue:", void, .{@as(f64, 0)});
        // _WKRenderingProgressEventFirstVisuallyNonEmptyLayout
        send(self.web, "_setObservedRenderingProgressEvents:", void, .{@as(usize, 1 << 1)});
    }
    pub fn observe(self: *Tab) void {
        self.stopObserving();
        self.observation = observations.origami_observe_web(self.web, null, navigation.webChanged);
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
    source_visit: ?i64 = null,
    /// The address is typed text to which Origami added "https://".
    assumed: bool = false,
    pub fn deinit(self: Result) void {
        inline for (.{ "title", "subtitle", "symbol", "action", "address", "tab", "window" }) |field| o.release(@field(self, field));
    }
};
const AppLink = struct {
    url: Id,
    scheme: Id,
    apps: Id,
    icon: Id,
    title: ui.Label,
    accept: ui.Button,
    picker: ?ui.Picker = null,
    always: ?ui.Checkbox = null,
    make_default: ?ui.Checkbox = null,
    fn app(self: AppLink) Id {
        const index: usize = if (self.picker) |picker| @intCast(picker.selection() orelse 0) else 0;
        return send(self.apps, "objectAtIndex:", Id, .{index});
    }
    fn deinit(self: AppLink) void {
        o.release(self.url);
        o.release(self.scheme);
        o.release(self.apps);
    }
};
const BookmarkPrompt = struct {
    url: Id,
    /// An editable combo box: pick a group, type a new one, or leave it empty.
    group: Id,
    fn deinit(self: BookmarkPrompt) void {
        o.release(self.url);
    }
};
/// `origin` is who asks: the site for a permission or an app link, and the
/// frame a page's message or prompt came from. `shown` is the system uptime at
/// which the dialog appeared.
pub const Dialog = struct { tab: *Tab, block: Id, kind: enum { alert, confirm, prompt, permission, app_link, notice, bookmark }, origin: Id = null, permission_kinds: []const policies.Kind = &.{}, app_link: ?AppLink = null, bookmark: ?BookmarkPrompt = null, shown: f64 = 0 };
/// How long a permission prompt ignores Allow after it appears, in seconds. A
/// page decides when the prompt comes up, so a click or a key the user aimed
/// at whatever stood there a moment before must not grant anything.
pub const permission_delay: f64 = 0.5;
fn uptime() f64 {
    return send(send(o.cls("NSProcessInfo"), "processInfo", Id, .{}), "systemUptime", f64, .{});
}
const FilePanel = struct { tab: *Tab, session: Id };
const WindowAction = struct { window: *Window, action: Action };
fn commandClicked(context: WindowAction, _: ui.Button) void {
    perform(context.window, context.action) catch |err| report(err);
}
pub fn v(object: Id) ui.View {
    return ui.native.view(object);
}

pub const Window = struct {
    pub const Mode = enum { regular, private };
    mode: Mode = .regular,
    popup: bool = false,
    popup_header: ?page_contents.Contents = null,
    /// "Not Secure" or "Not loaded", before the popup's address.
    popup_mark: ?sidebar_ui.PopupMark = null,
    session: ?*browser_session.Session = null,
    private_badge: Id = null,
    extension_toolbar: Id = null,
    ui_scope: ui.Scope,
    native: Id,
    root: Id,
    window_radius: f64 = 0,
    /// Holds the backdrop, glass, tint and grain, so one mask shapes them all.
    background: Id = null,
    /// The look paints a solid window color behind everything.
    solid: bool = true,
    /// The part of the sidebar below the last tab row, which the window
    /// leaves out so whatever is behind it shows. In root coordinates.
    cut: ?o.Rect = null,
    /// Desktop blur beneath the window glass.
    backdrop: Id = null,
    window_glass: Id = null,
    /// Gradient tint and film grain above the window glass.
    tint_view: Id = null,
    grain_view: Id = null,
    /// Casts the content frame's shadow; content itself clips to its corners.
    frame_shadow: Id = null,
    strip: Id,
    strip_scroll: Id,
    strip_doc: Id,
    strip_tabs: Id,
    vertical_tabs: bool = false,
    sidebar_toolbar: ?sidebar_ui.Toolbar = null,
    navigation_buttons: bool = true,
    address_bar: bool = true,
    reload_button: bool = true,
    /// Vertical tabs nest each tab under the one it was opened from.
    trails: bool = false,
    trail_tree: tab_trails.Trails = .{},
    /// The pointer over the tab strip, in the tabs' coordinates; none outside it.
    strip_pointer: ?o.Point = null,
    /// Dragged to resize the vertical tab sidebar; owned by the root view.
    sidebar_resizer: Id = null,
    /// Lets clicks in the cut reach whatever shows there; owned by the root view.
    cut_tracker: Id = null,
    /// The tab a middle button was pressed on, until its release.
    middle_tab: Id = null,
    /// The tab being dragged with its trail, which is folded into it meanwhile.
    drag_trail: Id = null,
    tab_drag_active: bool = false,
    tab_drag_external: bool = false,
    tab_drag_window_hidden: bool = false,
    tab_drop_slot: usize = 0,
    rendered_tab_count: usize = 0,
    rendered_row_count: usize = 0,
    new_tab_button: ?ui.Button = null,
    new_tab_icon: ?ui.Image = null,
    new_tab_title: ?ui.Label = null,
    new_tab_vertical: ?bool = null,
    new_tab_hover: Id = null,
    content: Id,
    native_page: Id = null,
    downloads_page: ?*downloads_page.DownloadsPage = null,
    dialog_ui: ?rui_host.Host = null,
    store: model.Store,
    tabs: std.ArrayList(*Tab) = .empty,
    overlay: Id = null,
    /// Dims the window inside the overlay, in the window's shape.
    scrim: Id = null,
    /// Entering or showing full screen, where nothing is behind the window.
    full_screen: bool = false,
    surface: Id = null,
    input: Id = null,
    results: std.ArrayList(Result) = .empty,
    selection: usize = 0,
    palette_ui: ?palette.View = null,
    palette_escape: Id = null,
    palette_embedded: bool = false,
    bang_input: bang.Input = .{},
    find_panel: Id = null,
    find_input: Id = null,
    find_message: Id = null,
    dialog: ?Dialog = null,
    file_panel: ?FilePanel = null,
    dialog_input: Id = null,
    rendered_tab: Id = null,
    closed: bool = false,
    attachment_timer: Id = null,
    attachment_expiry: ?f64 = null,

    pub fn childWindow(self: *Window, url: Id, create_initial: bool) !*Window {
        return self.childWindowFrom(url, create_initial, if (self.selected()) |tab| tab.visit else null);
    }
    pub fn childWindowFrom(self: *Window, url: Id, create_initial: bool, source: ?i64) !*Window {
        const child = try makeWindowMode(null, null, false, self.mode, self);
        errdefer closeWindow(child);
        if (create_initial or url != null) {
            const id = try child.store.add(.web, url, true);
            try model.setVisitSource(child.store.db, id, source);
            try child.sync();
        }
        return child;
    }
    pub fn supportsAction(self: *Window, action: Action) bool {
        if (!self.popup) return true;
        return switch (action) {
            .address, .palette, .new_tab, .reopen, .reopen_tab, .open_file, .history, .downloads, .settings, .extensions, .bookmarks, .toggle_tab_orientation, .toggle_trails, .next_tab, .previous_tab, .close_others => false,
            else => true,
        };
    }
    fn releaseStorage(self: *Window) void {
        const session = self.session orelse return;
        self.session = null;
        session.release();
    }
    pub fn downloadManager(self: *Window) ?*downloads.Manager {
        if (self.closed) return null;
        if (self.session) |session| return &session.download_manager;
        return if (download_manager) |*manager| manager else null;
    }
    pub fn iconCache(self: *Window) *favicons.Cache {
        std.debug.assert(!self.closed);
        return if (self.session) |session| &session.icons else &icon_cache;
    }
    pub fn navigationIcon(self: *Window, tab: *Tab, url: Id) void {
        const cached = self.iconCache().forPage(url);
        const previous_origin = a.origin(a.url(o.text(tab.url)));
        const same_origin = previous_origin != null and eq(previous_origin, a.origin(url));
        // A hash change or pushState keeps the document's pending icon.
        // A new document invalidates it separately in didStart.
        if (!same_origin) tab.invalidateIconLookup();
        if (cached == null and same_origin and tab.favicon != null) return;
        const image = o.retain(cached);
        o.release(tab.favicon);
        tab.favicon = image;
    }
    pub fn configureWeb(self: *Window, config: Id) void {
        std.debug.assert(!self.closed);
        web_host.configure(config, if (self.session) |session| session.website_data else website_data, if (blocker) |*b| b else null, highRefreshRate());
        // Explicitly clear inherited controllers in private popup configurations.
        send(config, "setWebExtensionController:", void, .{if (self.mode == .regular and extension_manager != null) origami_extensions_controller(extension_manager) else @as(Id, null)});
    }
    pub fn createWebView(self: *Window, tab: *Tab, config: Id) void {
        std.debug.assert(tab.web == null and tab.kind == .web);
        self.configureWeb(config);
        tab.web = web_host.create(native_ui.bounds(self.content), config, delegate, self.mode == .private, userAgent());
        tab.page_opened = false;
        self.iconCache().attach(tab.web);
        tab.observeNewPage();
        self.syncCapture(tab);
    }
    /// Applies what an extension's recording means for the tab: its page is
    /// silent while the sound of another tab is recorded, and its cell says so.
    pub fn syncCapture(self: *Window, tab: *Tab) void {
        const state = captureState(tab);
        if (tab.web != null) {
            // _WKMediaAudioMuted is 1. What WebKit mutes of the page's camera and microphone stays as it is.
            const muted = send(tab.web, "_mediaMutedState", isize, .{});
            const wanted = if (state & 2 != 0) muted | 1 else muted & ~@as(isize, 1);
            if (wanted != muted) send(tab.web, "_setPageMuted:", void, .{wanted});
        }
        const contents = if (self.popup) (if (self.popup_header) |*header| header else return) else (if (tab.cell) |*cell| &cell.contents else return);
        contents.setCapture(if (state & 1 != 0) .recorded else if (state & 2 != 0) .silenced else .none, if (state != 0) origami_extensions_capture_note(extension_manager, tab.id) else null);
        if (!self.popup) if (tab.cell) |*cell| cell.layoutClose();
    }
    pub fn ensureWebView(self: *Window, tab: *Tab) void {
        if (tab.web != null) return;
        const config = o.new("WKWebViewConfiguration");
        defer o.release(config);
        self.createWebView(tab, config);
    }
    pub fn selected(self: *Window) ?*Tab {
        const id = self.store.selected() catch return null;
        for (self.tabs.items) |tab| if (eq(tab.id, id)) {
            return tab;
        };
        return null;
    }
    pub fn showingStartPage(self: *Window) bool {
        if (self.popup) return false;
        const tab = self.selected() orelse return false;
        return tab.kind == .web and tab.web == null and o.text(tab.url).len == 0;
    }
    /// The selected website tab when its address can be bookmarked.
    pub fn bookmarkableTab(self: *Window) ?*Tab {
        const tab = self.selected() orelse return null;
        if (tab.kind != .web) return null;
        return if (bookmarks_service.state(self.store.db, o.text(tab.url)) == .unavailable) null else tab;
    }
    pub fn web(self: *Window) Id {
        return if (self.selected()) |tab| tab.web else null;
    }
    pub fn addLinkTab(self: *Window, source: Id, url: Id, select_tab: bool) !Id {
        var source_visit: ?i64 = null;
        for (self.tabs.items) |tab| if (eq(tab.id, source)) {
            source_visit = tab.visit;
            break;
        };
        return self.addLinkTabFrom(source, url, select_tab, source_visit);
    }
    pub fn addLinkTabFrom(self: *Window, source: Id, url: Id, select_tab: bool, source_visit: ?i64) !Id {
        if (self.popup) return error.PopupWindowFull;
        const id = try self.store.addFrom(source, url, select_tab);
        try model.setVisitSource(self.store.db, id, source_visit);
        return id;
    }
    pub fn syncTabs(self: *Window) !void {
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
                if (pageForKind(tab.kind)) |page| {
                    o.release(tab.url);
                    tab.url = o.retain(str(internal_pages.url(page)));
                    tab.web = internal_bridge.create(native_ui.bounds(self.content), "OrigamiWebView", page, internal_requests.internalDispatch);
                    if (tab.web == null) return error.InternalPageUnavailable;
                    tab.observeNewPage();
                } else if (tab.kind == .web and o.text(tab.url).len > 0) try load(self, tab, a.url(o.text(tab.url)));
                try updated.append(alloc, tab);
            }
            const tab = updated.items[updated.items.len - 1];
            if (!eqText(tab.source, if (rows.isNull(4)) "" else rows.text(4))) {
                o.release(tab.source);
                tab.source = if (rows.isNull(4)) null else o.retain(str(rows.text(4)));
            }
            tab.collapsed = rows.integer(5) != 0;
            tab.color = if (rows.isNull(6)) null else tab_colors.Color.parse(rows.text(6));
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
                endTabActivity(self, tab, .close);
                tab.deinit();
            }
        }
        self.tabs.deinit(alloc);
        self.tabs = updated;
    }
    /// Trails show in vertical tabs only, where a row has room to indent.
    pub fn trailsShown(self: *Window) bool {
        return self.trails and self.vertical_tabs and !self.popup;
    }
    /// Works out where each tab sits in its trail. The selected tab is never
    /// folded away: the trails above it unfold.
    fn computeTrails(self: *Window) !void {
        if (!self.trailsShown()) {
            self.trail_tree.clear();
            return;
        }
        const inputs = try alloc.alloc(tab_trails.Input, self.tabs.items.len);
        defer alloc.free(inputs);
        for (self.tabs.items, inputs) |tab, *input| input.* = .{ .id = o.text(tab.id), .source = if (tab.source == null) null else o.text(tab.source), .collapsed = tab.collapsed or eq(tab.id, self.drag_trail) };
        try self.trail_tree.build(alloc, inputs);
        const tab = self.selected() orelse return;
        const index = std.mem.indexOfScalar(*Tab, self.tabs.items, tab) orelse return;
        if (!self.trail_tree.node(index).hidden) return;
        var current = self.trail_tree.node(index).parent;
        while (current) |p| : (current = self.trail_tree.node(p).parent) {
            const above = self.tabs.items[p];
            if (!above.collapsed) continue;
            try self.store.setCollapsed(above.id, false);
            above.collapsed = false;
            inputs[p].collapsed = false;
        }
        try self.trail_tree.build(alloc, inputs);
    }
    fn refreshTrails(self: *Window) !void {
        if (self.popup) return;
        try self.computeTrails();
        self.renderTabs();
        self.revealSelectedTab();
    }
    /// How many tabs after the one at index are in its trail, shown or folded.
    pub fn trailLength(self: *Window, index: usize) usize {
        const depth = self.trail_tree.node(index).depth;
        var end = index + 1;
        while (end < self.tabs.items.len and self.trail_tree.node(end).depth > depth) end += 1;
        return end - index - 1;
    }
    /// The color a tab shows: its own, or else that of the nearest colored
    /// tab whose trail it is in.
    pub fn tabColor(self: *Window, index: usize) ?tab_colors.Color {
        var at = index;
        while (true) {
            if (self.tabs.items[at].color) |color| return color;
            at = self.trail_tree.node(at).parent orelse return null;
        }
    }
    fn visibleRowCount(self: *Window) usize {
        var count: usize = 0;
        for (0..self.tabs.items.len) |i| count += @intFromBool(!self.trail_tree.node(i).hidden);
        return count;
    }
    /// A trail's fold control shows, in place of the favicon, while the
    /// pointer is anywhere over the trail: the tab that opened it, the tabs in
    /// it and the gaps between them.
    fn updateTrailControls(self: *Window) void {
        if (self.popup) return;
        const tabs = self.tabs.items;
        for (tabs, 0..) |tab, i| if (tab.cell) |*cell| {
            const node = self.trail_tree.node(i);
            var shown = false;
            if (node.children and !node.hidden) {
                const top = cell.root.frame().origin.y;
                var bottom = top;
                // The tabs in a trail follow the tab that opened it, deeper.
                var k = i;
                while (k < tabs.len and (k == i or self.trail_tree.node(k).depth > node.depth)) : (k += 1) {
                    const inner = tabs[k].cell orelse continue;
                    if (self.trail_tree.node(k).hidden) continue;
                    const frame = inner.root.frame();
                    bottom = @max(bottom, frame.origin.y + frame.size.height);
                    shown = shown or inner.hovering;
                }
                if (self.strip_pointer) |pointer| shown = shown or (pointer.y >= top and pointer.y < bottom);
            }
            cell.setFold(if (!shown) .none else if (tab.collapsed) .folded else .open);
        };
    }
    /// Where a drop at the current drop slot lands: before which tab, and in
    /// whose trail.
    fn dropTarget(self: *Window, dragged: Id) !DropTarget {
        const rows = try self.trail_tree.rows(alloc, self.tabs.items.len);
        defer alloc.free(rows);
        var dragged_index: ?usize = null;
        for (self.tabs.items, 0..) |tab, i| if (eq(tab.id, dragged)) {
            dragged_index = i;
            break;
        };
        const parent = self.trail_tree.dropParent(rows, self.tab_drop_slot, dragged_index);
        return .{
            .slot = if (self.tab_drop_slot < rows.len) rows[self.tab_drop_slot] else self.tabs.items.len,
            .parent = if (parent) |p| self.tabs.items[p].id else null,
        };
    }
    pub fn sync(self: *Window) !void {
        if (self.popup and try self.store.count() > 1) return error.PopupWindowFull;
        // Once committed, self.tabs must survive any later attachment/UI error.
        try self.syncTabs();
        try self.computeTrails();
        if (self.popup) {
            self.store.palette = false;
            // Restored blank popups still get a web document, never an editable
            // start page. Related WebKit windows already supply their own view.
            if (self.selected()) |tab| if (tab.kind == .web and tab.web == null) try load(self, tab, a.url("about:blank"));
        }
        reconcileActivity(.tab_switch, false);
        const tab = self.selected();
        if (self.file_panel) |panel| if (tab != panel.tab) self.cancelFilePanel();
        self.renderTabs();
        self.updateWindowTitle();
        try self.attach();
        const id = if (tab) |t| t.id else null;
        if (!eq(id, self.rendered_tab)) {
            self.dismissFind();
            if (self.dialog) |d| {
                if (tab == null or d.tab != tab.?) self.finishDialog(false);
            }
            self.dismissPalette();
            self.clearNativePage();
            o.release(self.rendered_tab);
            self.rendered_tab = o.retain(id);
            if (tab) |t| {
                if (t.kind == .downloads) try self.renderNative(t.kind) else if (self.showingStartPage()) self.renderEmpty();
            }
        }
        syncExtensions();
        self.layout();
        self.revealSelectedTab();
        if (self.showingStartPage()) {
            if (self.input == null) try self.presentPalette(false);
            self.store.palette = true;
        }
        if (tab) |t| if (t.pending_app_link) |link| if (self.dialog == null and !self.store.palette) {
            t.pending_app_link = null;
            defer link.deinit();
            // The apps can change while the tab waits in the background.
            const apps = app_links.handlers(link.url);
            if (send(apps, "count", usize, .{}) > 0) self.showAppLink(t, link.url, o.text(link.scheme), link.origin, apps);
        };
        if (!self.store.palette and self.dialog == null and !webFullscreen(self.web())) _ = send(self.native, "makeFirstResponder:", bool, .{self.web()});
    }
    pub fn attach(self: *Window) !void {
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
        const bounds = native_ui.bounds(self.content);
        for (self.tabs.items) |tab| {
            if (tab.web == null) continue;
            if (current != tab) {
                passkeys.cancel(tab.web);
                origami_web_zoom_cancel(tab.web);
                if (!send(tab.web, "isHidden", bool, .{})) origami_web_dismiss_transient_ui(tab.web);
            }
            // WebKit temporarily replaces this view with a placeholder and owns
            // its parent/frame throughout entry, presentation and exit.
            if (webFullscreen(tab.web)) continue;
            // A recorded background tab stays in the window so WebKit keeps its painting and media live.
            var keep = captureState(tab) & 1 != 0;
            for (ids[0..n]) |id| {
                if (eq(id, tab.id)) {
                    keep = true;
                    break;
                }
            }
            if (keep) {
                if (send(tab.web, "superview", Id, .{}) != self.content) native_ui.add(self.content, tab.web);
                send(tab.web, "setHidden:", void, .{current != tab});
                if (!std.meta.eql(v(tab.web).frame(), bounds)) native_ui.frame(tab.web, bounds);
            } else native_ui.remove(tab.web);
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
        if (self.popup) {
            if (self.selected()) |tab| self.updateTab(tab, 0, tab);
            return;
        }
        const current = self.selected();
        var row: usize = 0;
        for (self.tabs.items, 0..) |tab, i| {
            if (tab.cell == null) {
                tab.cell = tab_cell.Cell.init(&self.ui_scope, v(self.strip_tabs), self, tabCallback, tabCloseCallback, tabTrailCallback, tab.kind.symbol());
                tab.cell.?.observeHover(tabHoverChanged, self);
                tab.cell.?.contents.configurePopupAction(&self.ui_scope, tab.cell.?.root, self, openBlockedPopupClicked);
                tab.cell.?.contents.configureCaptureAction(&self.ui_scope, tab.cell.?.root, self, captureMarkClicked);
                tab.cell.?.opening = self.rendered_tab_count != 0;
                const menu = o.new("NSMenu");
                send(menu, "setDelegate:", void, .{delegate});
                _ = menus.menuItem(menu, "Close Tab", "closeTabItem:", "", 0, 0);
                _ = menus.menuItem(menu, "Close Other Tabs", "closeOthersItem:", "", 0, 0);
                menus.separator(menu);
                _ = menus.menuItem(menu, "Move to New Window", "moveTabItem:", "", 0, 0);
                _ = menus.menuItem(menu, "Copy Address", "copyTabItem:", "", 0, 0);
                for (0..send(menu, "numberOfItems", usize, .{})) |item_index| {
                    const item = send(menu, "itemAtIndex:", Id, .{item_index});
                    if (!send(item, "isSeparatorItem", bool, .{})) send(item, "setRepresentedObject:", void, .{tab.id});
                }
                menus.separator(menu);
                menus.addTabColorRow(menu, tab.id);
                // The whole cell shows the tab's menu, its close and fold
                // controls too. The gaps between cells show the bar's.
                send(ui.native.id(tab.cell.?.root), "setMenu:", void, .{menu});
                send(ui.native.id(tab.cell.?.button), "setMenu:", void, .{menu});
                if (tab.cell.?.contents.capture_button) |capture| send(ui.native.id(capture), "setMenu:", void, .{menu});
                o.release(menu);
            }
            self.updateTab(tab, i, current);
            const node = self.trail_tree.node(i);
            const cell = &tab.cell.?;
            cell.depth = node.depth;
            cell.row = if (node.hidden) null else row;
            cell.setVisible(!node.hidden);
            row += @intFromBool(!node.hidden);
        }
        self.updateTrailControls();
        const animate = self.rendered_tab_count != 0 and (self.rendered_tab_count != self.tabs.items.len or self.rendered_row_count != row);
        if (self.new_tab_button == null) {
            const button = ui.native.button(&self.ui_scope, v(self.strip_tabs), "OrigamiUIHoverButton", .{ .accessibility_label = "New Tab", .on_click = ui.onClick(WindowAction{ .window = self, .action = Action.new_tab }, commandClicked) });
            const icon = ui.image(button.view(), .{ .symbol = "plus", .point_size = 16, .frame = o.rect(6, 7, 16, 16) });
            send(ui.native.id(icon), "setImageScaling:", void, .{@as(usize, 3)}); // Fit the favicon-sized slot, including upscaling.
            send(ui.native.id(button), "setWantsLayer:", void, .{true});
            self.new_tab_button = button;
            self.new_tab_icon = icon;
            self.new_tab_title = ui.label(button.view(), .{ .text = "New Tab", .font_size = 13, .color = .secondary });
        }
        self.layoutTabsAnimated(animate);
        self.rendered_tab_count = self.tabs.items.len;
        self.rendered_row_count = row;
    }
    fn updateTab(self: *Window, tab: *Tab, index: usize, current: ?*Tab) void {
        self.syncCapture(tab);
        const contents = if (self.popup) (if (self.popup_header) |*header| header else return) else (if (tab.cell) |*cell| &cell.contents else return);
        contents.setPopupBlocked(tab.blocked_popup != null, if (tab.blocked_popup) |popup| model.now() < popup.notice_until else false);
        contents.setLoading(tab.web != null and send(tab.web, "isLoading", bool, .{}));
        contents.setPlayingAudio(send(tab.web, "respondsToSelector:", bool, .{o.sel("_isPlayingAudio")}) and send(tab.web, "_isPlayingAudio", bool, .{}));
        if (self.popup) {
            send(ui.native.id(contents.root), "setAccessibilityRole:", void, .{str(if (tab.blocked_popup != null) "AXGroup" else "AXStaticText")});
            const address = o.text(tab.url);
            contents.updateAddress(if (address.len > 0) address else "about:blank", tab.favicon, tab.kind.symbol());
            if (self.popup_mark) |*marked| if (marked.update(tab)) self.layout();
            return;
        }
        if (tab.cell) |*cell| {
            cell.update(index, o.text(tab.title), tab == current, tab.favicon, tab.kind.symbol());
            const preview_content = if (tab.web != null) tab.web else if (tab == current) self.content else null;
            origami_tab_drag_bind(ui.native.id(cell.button), self.strip_doc, tab.id, preview_content, tab.title);
            if (self.mode == .private) {
                cell.setStyle(.classic);
                if (cell.glass == null) native_ui.background(ui.native.id(cell.root), if (tab == current) self.contentBackground(current) else privateColor(0.18), 6);
            }
            cell.setCapsuleColor(self.tabColor(index), if (self.mode == .private) privateColor(0.10) else null);
        }
    }
    pub fn updateWindowTitle(self: *Window) void {
        const current = self.selected();
        if (self.sidebar_toolbar) |toolbar| toolbar.update(current);
        const title = if (current) |tab| menus.tabMenuTitle(tab) else str("Origami");
        const suffix = if (self.mode == .private) " — Origami — Private Browsing" else " — Origami";
        send(self.native, "setTitle:", void, .{send(title, "stringByAppendingString:", Id, .{str(suffix)})});
    }
    pub fn updateTabMetadata(self: *Window, tab: *Tab) void {
        if (tab == self.selected()) self.updateWindowTitle();
        for (self.tabs.items, 0..) |item, i| if (item == tab) {
            self.updateTab(tab, i, self.selected());
            return;
        };
    }
    pub fn layoutTabs(self: *Window) void {
        self.layoutTabsAnimated(false);
    }
    pub fn tabLayout(self: *Window) tab_strip.Layout {
        const count = self.visibleRowCount() + @intFromBool(self.tab_drag_external);
        const width = send(self.strip_scroll, "contentSize", o.Size, .{}).width;
        return if (self.vertical_tabs) tab_strip.Layout.initVertical(width, count) else tab_strip.Layout.init(width, count);
    }
    fn layoutTabsAnimated(self: *Window, animate: bool) void {
        if (self.popup) return;
        const geometry = self.tabLayout();
        const viewport = send(self.strip_scroll, "contentSize", o.Size, .{});
        const frame = o.rect(0, 0, viewport.width, geometry.documentHeight(viewport.height));
        if (!std.meta.eql(v(self.strip_doc).frame(), frame)) native_ui.frame(self.strip_doc, frame);
        if (!std.meta.eql(v(self.strip_tabs).frame(), frame)) native_ui.frame(self.strip_tabs, frame);
        for (self.tabs.items) |tab| if (tab.cell) |*cell| cell.layout(geometry, animate);
        self.layoutTints(geometry, animate);
        if (self.new_tab_button) |button| {
            if (self.new_tab_vertical != self.vertical_tabs) {
                self.new_tab_vertical = self.vertical_tabs;
                self.new_tab_icon.?.view().setFrame(o.rect(if (self.vertical_tabs) page_contents.leading + (page_contents.glyph_size - page_contents.icon_size) / 2 else 6, 7, 16, 16));
                send(ui.native.id(self.new_tab_icon.?), "setContentTintColor:", void, .{if (self.vertical_tabs) native_ui.color("secondaryLabelColor") else native_ui.color("labelColor")});
                self.new_tab_title.?.view().setHidden(!self.vertical_tabs);
                // The button hovers as its neighbors do: with a row's backdrop in
                // the sidebar, with the controls' square beside horizontal tabs.
                send(ui.native.id(button), "setHoverBackground:", void, .{@as(Id, null)});
                native_ui.remove(self.new_tab_hover);
                if (self.vertical_tabs) {
                    native_ui.background(ui.native.id(button), native_ui.color("clearColor"), 15);
                    send(send(ui.native.id(button), "layer", Id, .{}), "setMasksToBounds:", void, .{true});
                    self.new_tab_hover = tab_cell.hoverBackdrop(button.view());
                    if (self.mode == .private) send(self.new_tab_hover, "setTintColor:", void, .{privateColor(0.10)});
                } else {
                    self.new_tab_hover = native_ui.view("OrigamiHoverSquare", .{});
                    native_ui.add(ui.native.id(button), self.new_tab_hover);
                    o.release(self.new_tab_hover);
                }
                send(self.new_tab_hover, "setHidden:", void, .{true});
                send(ui.native.id(button), "addSubview:positioned:relativeTo:", void, .{ self.new_tab_hover, @as(isize, -1), ui.native.id(self.new_tab_icon.?) });
                send(ui.native.id(button), "setHoverBackground:", void, .{self.new_tab_hover});
            }
            self.new_tab_title.?.view().setFrame(o.rect(page_contents.title_x, 6, @max(0, geometry.width - page_contents.title_x - page_contents.trailing), 18));
            const target = o.rect(if (geometry.vertical) tab_strip.inset else geometry.buttonX(), if (geometry.vertical) geometry.buttonX() else 5, if (geometry.vertical) geometry.width else tab_strip.button_width, 30);
            if (!std.meta.eql(button.view().frame(), target)) tab_motion.frame(ui.native.id(button), target, animate);
            const hover = sidebar_ui.hover_size;
            native_ui.frame(self.new_tab_hover, if (geometry.vertical) native_ui.bounds(ui.native.id(button)) else o.rect((target.size.width - hover) / 2, (target.size.height - hover) / 2, hover, hover));
        }
        self.cutSidebar(animate);
    }
    /// A colored tab has one tint behind it and the rows of its trail. With
    /// no trails on screen it lies behind that tab alone.
    fn layoutTints(self: *Window, geometry: tab_strip.Layout, animate: bool) void {
        const tabs = self.tabs.items;
        for (tabs, 0..) |tab, i| {
            const cell = if (tab.cell) |*value_| value_ else continue;
            const own = (if (tab.color != null) cell.place(geometry) else null) orelse {
                cell.layoutTint(null, .{}, 0, null, false, false);
                continue;
            };
            var left = own.origin.x;
            var top = own.origin.y;
            var right = left + own.size.width;
            var bottom = top + own.size.height;
            for (tabs[i + 1 ..][0..self.trailLength(i)]) |inner| {
                const row = (inner.cell orelse continue).place(geometry) orelse continue;
                left = @min(left, row.origin.x);
                top = @min(top, row.origin.y);
                right = @max(right, row.origin.x + row.size.width);
                bottom = @max(bottom, row.origin.y + row.size.height);
            }
            // A colored tab inside a colored trail lies on that trail's tint.
            var under: Id = null;
            var above = self.trail_tree.node(i).parent;
            while (above) |p| : (above = self.trail_tree.node(p).parent) {
                const outer = tabs[p].cell orelse continue;
                if (outer.tint == null) continue;
                under = outer.tint;
                break;
            }
            const margin: f64 = if (geometry.vertical) tab_cell.tint_margin else 0;
            cell.layoutTint(tab.color, o.rect(left, top - margin, right - left, bottom - top + margin * 2), tab_strip.row_height / 2 + margin, under, animate, self.rendered_tab_count != 0);
        }
    }
    /// The sidebar ends below its last row and the window leaves the rest of
    /// that column out, so whatever is behind the window shows.
    fn sidebarCut(self: *Window) ?o.Rect {
        if (!sidebar_cut or !self.vertical_tabs or self.popup or self.full_screen) return null;
        const size = native_ui.bounds(self.root).size;
        const top = v(self.strip).frame().origin.y + self.tabLayout().buttonX() + tab_strip.row_height + sidebar_cut_margin;
        if (size.height - top < sidebar_cut_min) return null;
        return o.rect(0, top, content_inset + self.sidebarWidth(), size.height - top);
    }
    fn cutSidebar(self: *Window, animate: bool) void {
        const cut = self.sidebarCut();
        const changed = (cut == null) != (self.cut == null);
        self.cut = cut;
        if (changed) self.paintWindow();
        const shape = cut orelse o.Rect{};
        const moving = animate and tab_motion.enabled();
        origami_sidebar_cut_shape(self.background, shape, self.window_radius, self.window_radius, moving);
        if (self.scrim != null) {
            native_ui.frame(self.scrim, native_ui.bounds(self.root));
            origami_sidebar_cut_shape(self.scrim, shape, self.window_radius, self.window_radius, moving);
        }
        // The palette and dialogs can lie across the cut and keep their clicks.
        const passes = cut != null and self.overlay == null;
        send(self.cut_tracker, "setHidden:", void, .{!passes});
        if (passes) native_ui.frame(self.cut_tracker, cut.?);
    }
    /// AppKit paints a window's color across its whole frame, so a window
    /// with a cut is clear and its background view paints the color instead.
    fn paintWindow(self: *Window) void {
        const clear = native_ui.color("clearColor");
        const color = if (!self.solid) clear else if (self.mode == .private) privateColor(0.20) else origami_appearance_window_color();
        const whole = self.cut == null;
        send(self.native, "setBackgroundColor:", void, .{if (whole) color else clear});
        send(self.native, "setOpaque:", void, .{self.solid and whole});
        origami_window_background_fill(self.background, if (whole) clear else color);
    }
    /// Covers the window beneath the palette or a dialog. The dimming is a
    /// child, so it takes the window's shape without clipping the panel.
    fn dim(self: *Window) Id {
        const overlay = native_ui.view("OrigamiOverlay", native_ui.bounds(self.root));
        native_ui.add(self.root, overlay);
        o.release(overlay);
        const scrim = native_ui.view("OrigamiDecoration", native_ui.bounds(overlay));
        native_ui.background(scrim, native_ui.alpha(native_ui.color("blackColor"), 0.2), 0);
        native_ui.add(overlay, scrim);
        o.release(scrim);
        self.overlay = overlay;
        self.scrim = scrim;
        self.cutSidebar(false);
        return overlay;
    }
    fn configureTabScroller(self: *Window) void {
        send(self.strip_scroll, "setHasVerticalScroller:", void, .{self.vertical_tabs});
        if (self.vertical_tabs) {
            const scroller = send(self.strip_scroll, "verticalScroller", Id, .{});
            send(scroller, "setControlSize:", void, .{@as(usize, 1)}); // NSControlSizeSmall
            send(scroller, "setAlphaValue:", void, .{@as(f64, 0.35)});
            send(self.strip_scroll, "tile", void, .{});
        }
    }
    fn revealSelectedTab(self: *Window) void {
        if (!self.vertical_tabs or self.tab_drag_active) return;
        const tab = self.selected() orelse return;
        if (tab.cell) |cell| _ = send(self.strip_doc, "scrollRectToVisible:", bool, .{cell.root.frame()});
    }
    /// What a right-click on the bar shows, away from any tab: the header of
    /// the sidebar and the space around the tabs.
    fn addTabBarMenuItems(self: *Window, menu: Id) void {
        const extensions_item = menus.menuItem(menu, "Extensions", "tabBarExtensions:", "", 0, 0);
        send(extensions_item, "setIdentifier:", void, .{str("OrigamiExtensionMenu")});
        send(extensions_item, "setRepresentedObject:", void, .{self.store.window});
        menus.separator(menu);
        const toggle = menus.menuItem(menu, "Vertical Tabs", "toggleVerticalTabs:", "", 0, 0);
        send(toggle, "setRepresentedObject:", void, .{self.store.window});
        send(toggle, "setState:", void, .{@as(isize, if (self.vertical_tabs) 1 else 0)});
        const trails = menus.menuItem(menu, "Trails", "toggleTrails:", "", 0, 0);
        send(trails, "setRepresentedObject:", void, .{self.store.window});
        send(trails, "setState:", void, .{@as(isize, if (self.trails) 1 else 0)});
        menus.updateSidebarMenu(menu, self);
    }
    /// The tab whose cell is under `location`, in window coordinates.
    fn tabAt(self: *Window, location: o.Point) ?*Tab {
        for (self.tabs.items) |tab| if (tab.cell) |*cell| {
            // The visible rect leaves out what the strip clips or a fold hides.
            const root = ui.native.id(cell.root);
            if (tab_drag.contains(send(root, "convertPoint:fromView:", o.Point, .{ location, @as(Id, null) }), send(root, "visibleRect", o.Rect, .{}))) return tab;
        };
        return null;
    }
    /// A middle click on a tab closes it, wherever in its cell it lands. The
    /// press and the release must name the same tab; anything else, such as a
    /// middle click in the page, is left to its view.
    pub fn middleMouse(self: *Window, down: bool, location: o.Point) bool {
        const pressed = self.middle_tab;
        defer o.release(pressed);
        self.middle_tab = null;
        if (self.overlay != null or self.file_panel != null) return false;
        const tab = self.tabAt(location) orelse return pressed != null;
        if (down) {
            self.middle_tab = o.retain(tab.id);
            return true;
        }
        if (!eq(pressed, tab.id)) return pressed != null;
        self.store.close(tab.id) catch |e| report(e);
        self.sync() catch |e| report(e);
        return true;
    }
    /// The sidebar keeps its chosen width while the page beside it has room.
    pub fn sidebarWidth(self: *Window) f64 {
        const available = native_ui.bounds(self.root).size.width - content_inset * 2 - 240;
        return @max(sidebar_min, @min(sidebar_width, available));
    }
    /// The bar's own menu, for a point of the bar that is outside the tabs:
    /// above them in the sidebar, before them in the title bar.
    pub fn headerMenu(self: *Window, point: o.Point) Id {
        if (self.popup or self.overlay != null or self.file_panel != null) return null;
        const strip = v(self.strip).frame();
        const header = if (self.vertical_tabs) o.rect(0, 0, content_inset + self.sidebarWidth(), strip.origin.y) else o.rect(0, 0, strip.origin.x, strip.size.height);
        return if (tab_drag.contains(point, header)) send(self.strip_doc, "menu", Id, .{}) else null;
    }
    pub fn setVerticalTabs(self: *Window, vertical: bool) !void {
        try self.store.db.setSetting("tabs.vertical", if (vertical) "1" else "0");
        try self.showVerticalTabs(vertical);
        notifyInternal(.settings, self.store.db);
    }
    fn showVerticalTabs(self: *Window, vertical: bool) !void {
        // Private windows share only their session's in-memory preference.
        for (windows.items) |other| {
            if (other.closed or other.store.db.handle != self.store.db.handle) continue;
            origami_tab_drag_exit(other.strip_doc);
            other.vertical_tabs = vertical;
            send(other.strip_doc, "setVertical:", void, .{vertical});
            other.configureTabScroller();
            try other.refreshTrails();
            const clip = send(other.strip_scroll, "contentView", Id, .{});
            send(clip, "scrollToPoint:", void, .{o.Point{}});
            send(other.strip_scroll, "reflectScrolledClipView:", void, .{clip});
            other.layout();
            other.revealSelectedTab();
            if (other.input != null and other.dialog == null) try other.search();
        }
    }
    /// Trails live in the sidebar, so turning them on shows vertical tabs.
    pub fn setTrails(self: *Window, on: bool) !void {
        try self.store.db.setSetting("tabs.trails", if (on) "1" else "0");
        try self.showTrails(on);
        if (on and !self.vertical_tabs) try self.setVerticalTabs(true) else notifyInternal(.settings, self.store.db);
    }
    fn showTrails(self: *Window, on: bool) !void {
        // Private windows share only their session's in-memory preference.
        for (windows.items) |other| {
            if (other.closed or other.store.db.handle != self.store.db.handle) continue;
            other.trails = on;
            try other.refreshTrails();
        }
    }
    fn contentBackground(self: *Window, current: ?*Tab) Id {
        if (self.mode == .private) return privateColor(0.30);
        const style = if (current) |tab| if (tab.cell) |cell| cell.style else null else null;
        return tab_cell.selectedBackground(v(self.root), style);
    }
    fn renderEmpty(self: *Window) void {
        // The native palette is the page. Empty tabs allocate no WebKit view.
        const page = native_ui.view("OrigamiView", native_ui.bounds(self.content));
        native_ui.add(self.content, page);
        o.release(page);
        self.native_page = page;
    }
    fn paletteFrame(self: *Window) o.Rect {
        const size = native_ui.bounds(self.root).size;
        const top = @min(84, size.height * 0.1);
        // Centered on the window, the palette would hang over a sidebar cut.
        const page = if ((self.palette_embedded or self.cut != null) and self.vertical_tabs and !self.popup) v(self.content).frame() else native_ui.bounds(self.root);
        const width = @min(750, page.size.width - 48);
        const height = @min(475, size.height - top - 24);
        const frame = o.rect(page.origin.x + (page.size.width - width) / 2, top, width, height);
        // Both presentations occupy exactly the same window coordinates.
        return if (self.palette_embedded)
            send(self.native_page, "convertRect:fromView:", o.Rect, .{ frame, self.root })
        else
            frame;
    }
    pub fn layout(self: *Window) void {
        const bounds = native_ui.bounds(self.root);
        const size = bounds.size;
        const vertical = self.vertical_tabs and !self.popup;
        const tabs_width = self.sidebarWidth();
        // The padding exposes all four edges, even when a page is opaque.
        // A bar-sized glass view ends in a visible seam across that padding.
        for ([_]Id{ self.background, self.backdrop, self.window_glass }) |view| {
            if (view != null and !std.meta.eql(v(view).frame(), bounds)) native_ui.frame(view, bounds);
        }
        if (self.grain_view) |view| native_ui.frame(view, bounds);
        if (self.tint_view) |view| {
            native_ui.frame(view, bounds);
            origami_appearance_fill(view);
        }
        var strip_right = size.width - 12;
        var strip_top = content_top;
        const accessory_x: f64 = if (vertical and self.navigation_buttons) 82 + sidebar_ui.navigation_width else 82;
        const sidebar_right = content_inset + tabs_width;
        if (self.private_badge != null) {
            const window_control = send(self.native, "standardWindowButton:", Id, .{@as(usize, 2)});
            const control_frame = send(self.root, "convertRect:fromView:", o.Rect, .{ send(window_control, "frame", o.Rect, .{}), send(window_control, "superview", Id, .{}) });
            const margin = @max(0, 82 + tab_cell.inset - control_frame.origin.x - control_frame.size.width);
            const label_size = send(self.private_badge, "fittingSize", o.Size, .{});
            const wrap = vertical and accessory_x + label_size.width + 8 > sidebar_right;
            const label_x = if (vertical) (if (wrap) content_inset + 10 else accessory_x + 4) else size.width - margin - label_size.width;
            const label_y = if (wrap) strip_top else (40 - label_size.height) / 2;
            native_ui.frame(self.private_badge, o.rect(label_x, label_y, label_size.width, label_size.height));
            if (wrap) strip_top += label_size.height + 4;
            strip_right = label_x - margin;
        }
        if (!self.popup and self.extension_toolbar != null and extension_manager != null) {
            const desired = origami_extensions_toolbar_width(extension_manager, self.native);
            // The extension overflow button needs at least one 30 pt slot plus its inset.
            const wrap = vertical and desired > 0 and sidebar_right - accessory_x < 36;
            const left = if (wrap) content_inset else accessory_x;
            // Beside horizontal tabs, the controls before them keep their room too.
            const available = if (vertical) sidebar_right - left else strip_right - 200 - sidebar_ui.Toolbar.stripMinimum(self);
            const width = @min(@max(0, available), desired);
            native_ui.frame(self.extension_toolbar, o.rect(if (vertical) left else strip_right - width, if (wrap) strip_top else 0, width, 40));
            if (wrap) strip_top += 40;
            if (!vertical) strip_right -= width;
        }
        if (!self.popup and self.sidebar_toolbar == null) {
            self.sidebar_toolbar = sidebar_ui.Toolbar.init(self);
            self.sidebar_toolbar.?.update(self.selected());
        }
        var strip_left: f64 = 82;
        if (self.sidebar_toolbar) |toolbar| {
            // A popup window shows its address in place of tabs and has no controls.
            toolbar.root.setHidden(self.popup);
            if (vertical) strip_top = toolbar.layout(self, tabs_width, strip_top) else if (!self.popup) strip_left = toolbar.layoutStrip(self, strip_right);
        }
        if (self.popup_header) |*header| {
            const left = if (self.popup_mark) |marked| marked.layout(82, strip_right) else 82;
            const frame = o.rect(left, 5, @max(0, strip_right - left), 30);
            header.root.setFrame(frame);
            header.layout(frame.size.width);
        }
        native_ui.frame(self.strip, if (vertical)
            o.rect(content_inset, strip_top, tabs_width, @max(0, size.height - strip_top - content_inset))
        else
            o.rect(strip_left, 0, @max(0, strip_right - strip_left), 40));
        native_ui.frame(self.strip_scroll, native_ui.bounds(self.strip));
        // The grip covers the gap between the sidebar and the page, and a little of each.
        send(self.sidebar_resizer, "setHidden:", void, .{!vertical});
        native_ui.frame(self.sidebar_resizer, o.rect(content_inset + tabs_width - 3, content_top, content_inset + 6, @max(0, size.height - content_top - content_inset)));
        self.layoutTabs();
        var page_frame = contentFrame(size);
        if (vertical) {
            page_frame.origin.x += tabs_width + content_inset;
            page_frame.size.width = @max(0, page_frame.size.width - tabs_width - content_inset);
            page_frame.origin.y = content_inset;
            page_frame.size.height = @max(0, size.height - content_inset * 2);
        }
        if (!self.popup and self.mode == .regular and extension_manager != null) {
            if (origami_extensions_sidebar(extension_manager, self.native)) |sidebar| {
                const width = @min(origami_extensions_sidebar_width(extension_manager, self.native), @max(0, page_frame.size.width - 240));
                if (send(sidebar, "superview", Id, .{}) != self.root) native_ui.add(self.root, sidebar);
                native_ui.frame(sidebar, o.rect(page_frame.origin.x + page_frame.size.width - width, page_frame.origin.y, width, page_frame.size.height));
                page_frame.size.width = @max(0, page_frame.size.width - width - content_inset);
            }
        }
        const old_size = native_ui.bounds(self.content).size;
        native_ui.frame(self.content, page_frame);
        const current = self.selected();
        const clear_surface = if (current) |tab|
            if (tab.web) |web_view| send(web_view, "alphaValue", f64, .{}) == 0 else tab.kind == .web
        else
            true;
        const radius = if (clear_surface) 0 else look.pageRadius(self.window_radius);
        const background = if (clear_surface) native_ui.color("clearColor") else self.contentBackground(current);
        native_ui.background(self.content, background, radius);
        native_ui.border(self.content, if (look.frame_border == .gradient) 0.08 else 0.12);
        send(send(self.content, "layer", Id, .{}), "setBorderWidth:", void, .{@as(f64, if (clear_surface or look.frame_border == .none) 0 else 0.5)});
        self.layoutFrame(page_frame, !clear_surface);
        // The selected page can be awaiting attachment. Detached background
        // pages catch up in attach() instead of resizing with every drag.
        const page_bounds = native_ui.bounds(self.content);
        if (!std.meta.eql(old_size, page_bounds.size)) {
            for (self.tabs.items) |tab| {
                if (tab.web == null or (tab != current and send(tab.web, "superview", Id, .{}) != self.content)) continue;
                if (!webFullscreen(tab.web)) native_ui.frame(tab.web, page_bounds);
            }
        }
        if (self.native_page != null) {
            native_ui.frame(self.native_page, page_bounds);
            native_ui.background(self.native_page, background, 0);
            if (self.downloads_page) |page| page.setFrame(native_ui.bounds(self.native_page));
        }
        if (self.overlay != null) native_ui.frame(self.overlay, o.rect(0, 0, size.width, size.height));
        if (self.surface != null and self.dialog != null) {
            if (self.dialog_ui) |*dialog_ui| dialog_ui.setFrame(native_ui.bounds(self.surface));
        }
        if (self.surface != null and self.dialog == null) {
            const frame = self.paletteFrame();
            const w = frame.size.width;
            const h = frame.size.height;
            native_ui.frame(self.surface, frame);
            native_ui.frame(self.input, o.rect(56, 20, w - 130, 32));
            if (self.palette_ui) |*palette_ui| palette_ui.setFrame(o.rect(0, 68, w, h - 68));
            native_ui.frame(self.palette_escape, o.rect(w - 50, 23, 30, 22));
        }
        if (self.find_panel != null) native_ui.frame(self.find_panel, o.rect(size.width - 404, page_frame.origin.y + 12, 380, 44));
        for (0..3) |i| {
            const button = send(self.native, "standardWindowButton:", Id, .{i});
            var f = send(button, "frame", o.Rect, .{});
            const parent = send(button, "superview", Id, .{});
            f.origin.y = native_ui.bounds(parent).size.height - 20 - f.size.height / 2;
            native_ui.frame(button, f);
        }
    }
    fn layoutFrame(self: *Window, page_frame: o.Rect, visible: bool) void {
        if (self.frame_shadow) |view| native_ui.frame(view, page_frame);
        const first = if (look.tint) |c| channels(c) else [3]f64{ 1, 1, 1 };
        const second = if (look.tint_secondary) |c| channels(c) else first;
        const tinted = look.tint != null and self.mode == .regular;
        origami_appearance_frame(self.content, self.frame_shadow, @backingInt(look.frame_border), look.frame_shadow, visible, first[0], first[1], first[2], second[0], second[1], second[2], if (tinted) 1 else 0);
    }
    /// Adds or removes a background layer, below a sibling or above them all.
    fn decoration(self: *Window, slot: *Id, enabled: bool, below: Id) void {
        if (!enabled) {
            native_ui.remove(slot.*);
            slot.* = null;
        } else if (slot.* == null) {
            slot.* = native_ui.view("OrigamiDecoration", native_ui.bounds(self.root));
            if (below != null) native_ui.addBelow(self.background, slot.*, below) else native_ui.add(self.background, slot.*);
            o.release(slot.*);
        }
    }
    fn updateWindowRadius(self: *Window) bool {
        const radii = send(self.root, "effectiveCornerRadii", Id, .{}) orelse return false;
        // The full-window root requests a uniform radius, so every corner agrees.
        const radius = send(radii, "topLeft", f64, .{});
        if (self.window_radius == radius) return false;
        self.window_radius = radius;
        send(self.window_glass, "setCornerRadius:", void, .{radius});
        return true;
    }
    /// Keep the desktop blur below the glass and both below the chrome.
    /// Removing an effect also releases its backing layers when switched off.
    fn applyWindowGlass(self: *Window, style: chrome_look.Glass) void {
        self.solid = style == .none or look.fullyFrosted();
        self.paintWindow();
        if (style == .none or look.frost == 0) {
            native_ui.remove(self.backdrop);
            self.backdrop = null;
        }
        if (style == .none) {
            native_ui.remove(self.window_glass);
            self.window_glass = null;
            return;
        }
        if (self.window_glass == null) {
            self.window_glass = native_ui.glassBackdrop(self.background, native_ui.bounds(self.background), self.window_radius);
            if (self.mode == .private) send(self.window_glass, "setTintColor:", void, .{privateColor(0.08)});
        }
        send(self.window_glass, "setStyle:", void, .{@as(isize, if (style == .clear) 1 else 0)});
        if (look.frost > 0 and self.backdrop == null) {
            self.backdrop = native_ui.material(self.background, native_ui.bounds(self.background), 3, false);
            if (self.mode == .private) native_ui.background(self.backdrop, native_ui.alpha(privateColor(0.20), 0.72), 0);
        }
        send(self.backdrop, "setAlphaValue:", void, .{look.frost});
    }
    fn applyLook(self: *Window) void {
        const workspace = send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{});
        const reduced = send(workspace, "accessibilityDisplayShouldReduceTransparency", bool, .{});
        self.applyWindowGlass(if (reduced) .none else look.glass);
        self.decoration(&self.grain_view, look.grain > 0 and !reduced, self.frame_shadow);
        if (self.grain_view != null) origami_appearance_grain(self.grain_view, look.grain);
        // Private windows keep their own purple tint.
        self.decoration(&self.tint_view, self.mode == .regular and look.tint != null and look.tint_strength > 0, self.grain_view orelse self.frame_shadow);
        if (self.tint_view != null) {
            const first = channels(look.tint.?);
            const second = if (look.tint_secondary) |c| channels(c) else first;
            origami_appearance_tint(self.tint_view, first[0], first[1], first[2], second[0], second[1], second[2], look.tint_strength, look.gradient_angle);
        }
        // The shadow shares the mask: spilling into the cut, it would give the
        // window a second, ragged outline there.
        self.decoration(&self.frame_shadow, look.frame_shadow > 0, null);
    }
    fn configurePresentation(self: *Window) void {
        send(self.strip, "setHidden:", void, .{self.popup});
        send(self.extension_toolbar, "setHidden:", void, .{self.popup});
        send(self.native, "setTabbingMode:", void, .{@as(isize, 2)}); // Disallowed: Origami owns tabs.
        const minimum = if (self.popup) o.Size{ .width = 250, .height = 206 } else o.Size{ .width = 680, .height = 480 };
        send(self.native, "setMinSize:", void, .{minimum});
        if (self.popup and self.popup_header == null) {
            const header = native_ui.view("OrigamiView", o.rect(82, 5, 234, 30));
            native_ui.add(self.root, header);
            o.release(header);
            send(header, "setWantsLayer:", void, .{true});
            send(send(header, "layer", Id, .{}), "setMasksToBounds:", void, .{true});
            send(header, "setAccessibilityRole:", void, .{str("AXStaticText")});
            send(header, "setAccessibilityElement:", void, .{true});
            self.popup_header = page_contents.Contents.init(v(header), "globe");
            self.popup_header.?.configurePopupAction(&self.ui_scope, v(header), self, openBlockedPopupClicked);
            self.popup_header.?.configureCaptureAction(&self.ui_scope, v(header), self, captureMarkClicked);
            self.popup_mark = sidebar_ui.PopupMark.init(self.root);
        }
        if (!self.popup) {
            var frame = send(self.native, "frame", o.Rect, .{});
            frame.size.width = @max(frame.size.width, minimum.width);
            frame.size.height = @max(frame.size.height, minimum.height);
            send(self.native, "setFrame:display:", void, .{ frame, true });
        }
    }
    fn ensurePanelSpace(self: *Window) void {
        if (!self.popup or webFullscreen(self.web())) return;
        // Browser controls and three-button permission prompts must remain
        // reachable even in a site-requested miniature popup.
        var frame = send(self.native, "frame", o.Rect, .{});
        if (frame.size.width >= 460 and frame.size.height >= 400) return;
        const height = @max(frame.size.height, 400);
        frame.origin.y -= height - frame.size.height;
        frame.size = .{ .width = @max(frame.size.width, 460), .height = height };
        const screen = send(self.native, "screen", Id, .{}) orelse send(o.cls("NSScreen"), "mainScreen", Id, .{});
        frame = window_features.constrain(frame, send(self.native, "frame", o.Rect, .{}), send(screen, "visibleFrame", o.Rect, .{}), send(self.native, "minSize", o.Size, .{})) orelse return;
        send(self.native, "setFrame:display:", void, .{ frame, true });
        self.layout();
    }
    pub fn dismissPalette(self: *Window) void {
        if (self.dialog != null) return;
        if (self.palette_ui) |*palette_ui| palette_ui.deinit();
        self.palette_ui = null;
        // Embedded surfaces have no modal overlay to own their lifetime.
        native_ui.remove(self.surface);
        if (self.overlay != null) native_ui.remove(self.overlay);
        const covered = self.overlay != null;
        self.overlay = null;
        self.scrim = null;
        if (covered) self.cutSidebar(false);
        self.surface = null;
        self.input = null;
        self.bang_input = .{};
        self.palette_escape = null;
        self.palette_embedded = false;
        self.store.palette = false;
        for (self.results.items) |r| r.deinit();
        self.results.clearRetainingCapacity();
        if (!webFullscreen(self.web())) _ = send(self.native, "makeFirstResponder:", bool, .{self.web()});
    }
    fn blocksWebResponder(self: *Window, responder: Id) bool {
        if (responder == null or !send(responder, "isKindOfClass:", bool, .{o.cls("NSView")})) return false;
        for (self.tabs.items) |tab| {
            if (tab.web == null or !send(responder, "isDescendantOf:", bool, .{tab.web})) continue;
            return self.input != null or self.dialog != null or send(tab.web, "isHiddenOrHasHiddenAncestor", bool, .{});
        }
        return false;
    }
    fn cancelPalette(self: *Window) void {
        if (!self.palette_embedded) {
            self.dismissPalette();
            return;
        }
        // Escape clears a draft without removing the new tab's native contents.
        self.bang_input = .{};
        ui.native.textField(self.input).setText("");
        self.search() catch |err| report(err);
        _ = send(self.native, "makeFirstResponder:", bool, .{self.input});
    }
    pub fn presentPalette(self: *Window, edit: bool) !void {
        if (self.popup or self.dialog != null) return;
        self.ensurePanelSpace();
        origami_web_zoom_cancel(self.web());
        origami_web_dismiss_transient_ui(self.web());
        self.cancelFilePanel();
        if (self.palette_embedded and self.input != null and self.showingStartPage()) {
            _ = send(self.native, "makeFirstResponder:", bool, .{self.input});
            if (edit) ui.native.textField(self.input).selectAll();
            return;
        }
        self.dismissPalette();
        self.store.present();
        self.palette_embedded = self.showingStartPage();
        const parent = if (self.palette_embedded) self.native_page else self.dim();
        const frame = self.paletteFrame();
        const w = frame.size.width;
        const h = frame.size.height;
        const surface = native_ui.view("OrigamiView", frame);
        native_ui.add(parent, surface);
        o.release(surface);
        self.surface = surface;
        const contents = self.paletteContents(surface);
        const search_icon = ui.image(v(contents), .{ .symbol = "magnifyingglass", .frame = o.rect(20, 22, 24, 24), .point_size = 20 });
        palette_chrome.secondaryImage(search_icon);
        self.input = ui.native.id(self.ui_scope.textField(v(contents), .{ .placeholder = self.palettePlaceholder(), .frame = o.rect(56, 20, w - 130, 32), .on_change = ui.onChange(ui.TextField, self, textChanged), .on_command = ui.onCommand(self, textCommand), .bordered = false, .draws_background = false, .font_size = 20, .accessibility_label = "Command Palette Input" }));
        send(self.input, "setIdentifier:", void, .{str("OrigamiPaletteInput")});
        if (self.palette_embedded) {
            if (self.selected()) |tab| {
                self.bang_input = tab.draft_bang;
                ui.native.textField(self.input).setText(o.text(tab.draft));
            }
        } else if (edit) {
            if (self.selected()) |tab| ui.native.textField(self.input).setText(o.text(tab.url));
        }
        if (!self.palette_embedded) {
            self.palette_escape = ui.native.id(self.ui_scope.button(v(contents), .{ .frame = o.rect(w - 50, 23, 30, 22), .accessibility_label = "Dismiss Command Palette", .tooltip = "Dismiss Command Palette", .on_click = ui.onClick(self, dismissCallback) }));
            _ = palette_chrome.Keycap.init(v(self.palette_escape), .{ .text = "esc" });
        }
        var palette_ui = palette.View.init(alloc, self, resultCallback, backgroundCallback, submitCallback);
        palette_ui.setFrame(o.rect(0, 68, w, h - 68));
        native_ui.add(contents, palette_ui.view());
        self.palette_ui = palette_ui;
        try self.search();
        _ = send(self.native, "makeFirstResponder:", bool, .{self.input});
        ui.native.textField(self.input).selectAll();
    }
    fn palettePlaceholder(self: *Window) []const u8 {
        return if (self.mode == .private) "Search private tabs, history and commands…" else if (self.palette_embedded) "Search or enter an address…" else "Search tabs, history and commands…";
    }
    fn paletteContents(self: *Window, surface: Id) Id {
        const b = native_ui.bounds(surface);
        if (o.objc_getClass("NSGlassEffectView") != null) {
            const glass = native_ui.view("NSGlassEffectView", b);
            send(glass, "setStyle:", void, .{@as(isize, 0)}); // Regular glass keeps page details subdued behind the palette.
            send(glass, "setCornerRadius:", void, .{@as(f64, 26)});
            if (self.mode == .private) send(glass, "setTintColor:", void, .{privateColor(0.10)});
            send(glass, "setAutoresizingMask:", void, .{@as(usize, 18)});
            const contents = native_ui.view("OrigamiView", b);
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
        const dark = native_ui.isDark(surface);
        const workspace = send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{});
        const reduced = send(workspace, "accessibilityDisplayShouldReduceTransparency", bool, .{});
        const tint = native_ui.view("OrigamiView", b);
        native_ui.background(tint, if (self.mode == .private) privateColor(0.18) else if (reduced) native_ui.color("windowBackgroundColor") else if (dark) native_ui.alpha(native_ui.color("blackColor"), 0.50) else native_ui.alpha(native_ui.color("whiteColor"), 0.70), 26);
        send(tint, "setAutoresizingMask:", void, .{@as(usize, 18)});
        native_ui.add(surface, tint);
        o.release(tint);
        native_ui.border(surface, 0.12);
        const layer = send(surface, "layer", Id, .{});
        send(layer, "setMasksToBounds:", void, .{true});
    }
    pub fn search(self: *Window) !void {
        try self.filterResults();
        self.renderResults();
        if (self.palette_ui) |*palette_ui| palette_ui.resetScroll();
    }
    pub fn filterResults(self: *Window) !void {
        for (self.results.items) |r| r.deinit();
        self.results.clearRetainingCapacity();
        self.selection = 0;
        const text = ui.native.textField(self.input).text();
        if (self.palette_embedded) {
            if (self.selected()) |tab| {
                const draft = o.retain(str(text));
                o.release(tab.draft);
                tab.draft = draft;
                tab.draft_bang = self.bang_input;
            }
        }
        if (self.bang_input.match(text)) |m| {
            if (m.query.len != 0) {
                const target = m.service.target();
                const url = target.url(str(m.query));
                try self.webSuggestion(0, m.query, url, target.name);
            }
            return;
        }
        const engine = searchEngine();
        const destination = omnibox.interpretWithEngine(text, engine);
        if (destination) |d| {
            if (d.kind == .navigation) {
                try self.webSuggestion(0, d.text, d.url, null);
                self.results.items[0].assumed = d.assumed;
            }
            if (d.force_search) try self.searchSuggestions(0, d.text, d.url, engine);
        }
        const rows = try self.store.searchWithTabMode(if (destination) |d| d.text else text, self.vertical_tabs, self.trails);
        defer rows.deinit();
        // Typed queries return matching commands first; searching outranks
        // switching to an open tab or reopening history.
        var search_at: ?usize = null;
        while (try rows.next()) {
            if (search_at == null and !std.mem.startsWith(u8, rows.text(0), "command-")) search_at = self.results.items.len;
            if (commandAction(rows.text(4))) |action| {
                if (!self.supportsAction(action)) continue;
                if (action == .bookmark_page and self.bookmarkableTab() == null) continue;
            }
            try self.results.append(alloc, .{ .title = o.retain(str(rows.text(1))), .subtitle = o.retain(str(rows.text(2))), .symbol = o.retain(str(rows.text(3))), .action = o.retain(str(rows.text(4))), .address = if (rows.isNull(5)) null else o.retain(str(rows.text(5))), .tab = if (rows.isNull(6)) null else o.retain(str(rows.text(6))), .window = if (rows.isNull(7)) null else o.retain(str(rows.text(7))), .source_visit = if (std.mem.startsWith(u8, rows.text(0), "history-")) std.fmt.parseInt(i64, rows.text(0)[8..], 10) catch null else null });
        }
        if (destination) |d| if (d.kind != .navigation and !d.force_search) {
            const at = search_at orelse self.results.items.len;
            // Search choices precede the alternate address for an unknown TLD.
            if (d.kind == .ambiguous) {
                try self.webSuggestion(at, d.text, d.alternate, null);
                self.results.items[at].assumed = d.assumed;
            }
            try self.searchSuggestions(at, d.text, d.url, engine);
        };
    }
    fn searchSuggestions(self: *Window, index: usize, text: []const u8, url: Id, engine: omnibox.Engine) !void {
        const target = engine.target();
        const provider = self.searchAgent() orelse return self.webSuggestion(index, text, url, target.name);
        const agent_first = searchDefault() == .agent;
        // When both choices open the same chat, keep only the preferred action.
        const same_site = if (provider.site()) |site| std.mem.eql(u8, site.endpoint, target.endpoint) else false;
        if (!agent_first or !same_site) try self.webSuggestion(index, text, url, target.name);
        if (agent_first or !same_site) try self.agentSuggestion(if (agent_first) index else index + 1, text, provider);
    }
    fn agentSuggestion(self: *Window, index: usize, text: []const u8, provider: agent.Provider) !void {
        // Carry the question until the user activates the result.
        const title = try std.fmt.allocPrint(alloc, "Ask “{s}”", .{text});
        defer alloc.free(title);
        try self.results.insert(alloc, index, .{ .title = o.retain(str(title)), .subtitle = o.retain(str(provider.title())), .symbol = o.retain(str("sparkles")), .action = o.retain(str("ask")), .address = o.retain(str(text)), .tab = null, .window = null });
    }
    pub fn webSuggestion(self: *Window, index: usize, text: []const u8, url: Id, service: ?[]const u8) !void {
        const search_ = service != null;
        const title = if (search_) try std.fmt.allocPrint(alloc, "Search for “{s}”", .{text}) else try std.fmt.allocPrint(alloc, "Go to {s}", .{text});
        defer alloc.free(title);
        try self.results.insert(alloc, index, .{ .title = o.retain(str(title)), .subtitle = o.retain(str(service orelse a.absolute(url))), .symbol = o.retain(str(if (search_) "magnifyingglass" else "arrow.right")), .action = o.retain(str("navigate")), .address = o.retain(str(a.absolute(url))), .tab = null, .window = null });
    }
    /// A harness chat uses the user's account, so private windows offer only chat websites.
    fn searchAgent(self: *Window) ?agent.Provider {
        const provider = settings_service.searchAgent(database orelse return null) orelse return null;
        const harness = provider.harness() orelse return provider;
        return if (self.mode == .regular and agent.ready(harness)) provider else null;
    }
    /// Opens a chat for the question. If the agent went away since the row was
    /// offered, the question is searched instead.
    pub fn askAgent(self: *Window, question: []const u8) Id {
        if (self.searchAgent()) |provider| {
            if (provider.site()) |site| return site.url(str(question));
            if (agent.ask(provider.harness().?, question)) |chat| return chat;
        }
        return searchEngine().target().url(str(question));
    }
    fn computeFooterState(self: *Window, previous: ?palette.FooterState) palette.FooterState {
        var state = palette.FooterState{};
        if (self.selection < self.results.items.len) {
            const result = self.results.items[self.selection];
            if (eqText(result.action, "ask")) if (self.searchAgent()) |provider| if (provider.harness()) |harness| agent.warm(harness);
            state = .{
                .enabled = true,
                .has_address = result.address != null,
                .action = if (eqText(result.action, "tab")) .switch_tab else if (eqText(result.action, "ask")) .ask_agent else if (result.address == null) .run_command else if (eqText(result.symbol, "magnifyingglass")) .search_web else .open,
            };
        }
        if (self.bang_input.match(ui.native.textField(self.input).text())) |m| state.service = m.service;
        if (previous == null or previous.?.service != state.service) {
            send(self.input, "setPlaceholderString:", void, .{str(if (state.service) |service| service.prompt() else self.palettePlaceholder())});
        }
        return state;
    }
    pub fn renderResults(self: *Window) void {
        const palette_ui = if (self.palette_ui) |*ui_view| ui_view else return;
        std.debug.assert(self.results.items.len <= palette.capacity);
        var entries: [palette.capacity]palette.Entry = undefined;
        for (self.results.items, 0..) |r, i| {
            entries[i] = .{
                .title = o.text(r.title),
                .subtitle = o.text(r.subtitle),
                .symbol = o.text(r.symbol),
                .section = if (eqText(r.action, "tab")) .tabs else if (eqText(r.action, "bookmark")) .bookmarks else if (eqText(r.action, "ask")) .agent else if (eqText(r.action, "navigate")) (if (eqText(r.symbol, "magnifyingglass")) .web else .navigation) else if (r.address == null) .commands else .history,
                .tall = r.address != null or r.tab != null,
            };
        }
        const footer = self.computeFooterState(palette_ui.footer_state);
        palette_ui.update(entries[0..self.results.items.len], self.selection, footer);
    }
    fn updatePaletteActions(self: *Window) void {
        const palette_ui = if (self.palette_ui) |*ui_view| ui_view else return;
        const footer = self.computeFooterState(palette_ui.footer_state);
        palette_ui.updateFooter(footer);
    }
    pub fn activateResult(self: *Window, modifiers: usize) !void {
        if (self.popup) return;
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
            const url = if (eqText(r.action, "ask")) self.askAgent(o.text(address)) orelse return else a.url(o.text(address));
            if (internal_pages.classify(a.absolute(url))) |page| {
                try perform(self, switch (page) {
                    .settings => .settings,
                    .history => .history,
                    .extensions => .extensions,
                    .bookmarks => .bookmarks,
                });
                return;
            }
            // Wherever the address opens, its tab remembers that "https://" was Origami's choice.
            const assumed: Id = if (r.assumed) url else null;
            if (modifiers & command != 0) {
                if (modifiers & option != 0) {
                    const child = try self.childWindowFrom(url, true, r.source_visit orelse if (self.selected()) |tab| tab.visit else null);
                    if (child.selected()) |tab| tab.assume(assumed);
                    self.dismissPalette();
                    return self.sync();
                }
                const id = try self.addLinkTabFrom(try self.store.selected(), url, modifiers & shift != 0, r.source_visit orelse if (self.selected()) |tab| tab.visit else null);
                self.dismissPalette();
                try self.sync();
                for (self.tabs.items) |tab| if (eq(tab.id, id)) tab.assume(assumed);
                return;
            }
            const origin = r.source_visit orelse if (self.selected()) |tab| tab.visit else null;
            const id = try self.store.navigate(url);
            try model.setVisitSource(self.store.db, id, origin);
            for (self.tabs.items) |tab| if (eq(tab.id, id)) {
                try load(self, tab, url);
                tab.assume(assumed);
            };
            self.dismissPalette();
            try self.sync();
        } else {
            const action = o.retain(r.action);
            defer o.release(action);
            if (!self.palette_embedded) self.dismissPalette();
            if (commandAction(o.text(action))) |command_action| try perform(self, command_action);
        }
    }
    fn dismissFind(self: *Window) void {
        if (self.find_panel != null) native_ui.remove(self.find_panel);
        self.find_panel = null;
        self.find_input = null;
        self.find_message = null;
    }
    fn showFind(self: *Window) void {
        self.ensurePanelSpace();
        if (self.web() == null) return;
        self.dismissPalette();
        if (self.find_panel == null) {
            const panel = native_ui.view("OrigamiView", o.rect(native_ui.bounds(self.root).size.width - 404, v(self.content).frame().origin.y + 12, 380, 44));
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
        const view = self.web() orelse return;
        origami_find(view, query, backwards, view, findDone);
    }
    pub fn clearNativePage(self: *Window) void {
        if (self.downloads_page) |page| {
            page.destroy();
            self.downloads_page = null;
        }
        if (self.native_page != null) {
            native_ui.remove(self.native_page);
            self.native_page = null;
        }
    }
    fn clearDialogUi(self: *Window) void {
        if (self.dialog_ui) |*dialog_ui| {
            dialog_ui.deinit();
            self.dialog_ui = null;
        }
    }
    fn renderNative(self: *Window, kind: model.Kind) !void {
        self.clearNativePage();
        const page = native_ui.view("OrigamiView", native_ui.bounds(self.content));
        native_ui.background(page, self.contentBackground(self.selected()), 0);
        native_ui.add(self.content, page);
        o.release(page);
        self.native_page = page;
        if (kind == .downloads) {
            const dl_page = try downloads_page.DownloadsPage.create(self);
            errdefer dl_page.destroy();
            dl_page.setFrame(native_ui.bounds(page));
            native_ui.add(page, dl_page.view());
            self.downloads_page = dl_page;
            return;
        }
        const width = @min(960, native_ui.bounds(page).size.width);
        const left = (native_ui.bounds(page).size.width - width) / 2;
        _ = ui.image(v(page), .{ .symbol = kind.symbol(), .frame = o.rect(left + 24, 25, 24, 24) });
        _ = ui.label(v(page), .{ .text = kind.title(), .frame = o.rect(left + 60, 22, width - 84, 32), .font_size = 22, .color = .primary });
    }
    fn updateDownloadProgress(self: *Window) !void {
        if (self.downloads_page) |page| try page.updateProgress();
    }
    fn presentDialog(self: *Window, dialog: Dialog, height: f64) struct { panel: Id, width: f64 } {
        self.cancelFilePanel();
        if (self.dialog != null) self.finishDialog(false);
        self.dismissPalette();
        self.ensurePanelSpace();
        self.dialog = dialog;
        self.dialog.?.shown = uptime();
        const size = native_ui.bounds(self.root).size;
        const overlay = self.dim();
        const w = @min(520, size.width - 48);
        const panel = native_ui.view("OrigamiView", o.rect((size.width - w) / 2, @min(84, size.height * 0.1), w, height));
        self.styleSurface(panel);
        native_ui.add(overlay, panel);
        o.release(panel);
        self.surface = panel;
        return .{ .panel = panel, .width = w };
    }
    fn showDialog(self: *Window, tab: *Tab, message: Id, default_text: Id, block: Id, origin: Id, kind: @FieldType(Dialog, "kind")) void {
        const h: f64 = if (kind == .prompt) 300 else 250;
        const surface = self.presentDialog(.{ .tab = tab, .block = origami_block_copy(block), .kind = kind, .origin = o.retain(origin) }, h);
        const panel = surface.panel;
        const w = surface.width;
        if (kind == .alert or kind == .confirm or kind == .permission) {
            const dialog_kind: rui_dialogs.WebDialogKind = switch (kind) {
                .alert => .alert,
                .confirm => .confirm,
                .permission => .permission,
                else => unreachable,
            };
            const dialog_ui = rui_dialogs.webDialog(self, dialog_kind, o.text(message), o.text(origin));
            dialog_ui.setFrame(native_ui.bounds(panel));
            native_ui.add(panel, dialog_ui.view());
            self.dialog_ui = dialog_ui;
            _ = send(self.native, "makeFirstResponder:", bool, .{dialog_ui.view()});
            return;
        }
        _ = ui.label(v(panel), .{ .text = "Website Message", .frame = o.rect(24, 24, w - 48, 26), .font_size = 20, .color = .primary });
        _ = ui.label(v(panel), .{ .text = o.text(message), .frame = o.rect(24, 66, w - 48, 100), .font_size = 14, .color = .primary });
        _ = ui.label(v(panel), .{ .text = o.text(origin), .frame = o.rect(24, h - 84, w - 48, 18), .font_size = 11, .color = .secondary });
        self.dialog_input = ui.native.id(self.ui_scope.textField(v(panel), .{ .placeholder = "Response", .frame = o.rect(24, 160, w - 48, 28), .on_change = ui.onChange(ui.TextField, self, textChanged), .on_command = ui.onCommand(self, textCommand) }));
        ui.native.textField(self.dialog_input).setText(o.text(default_text));
        _ = self.ui_scope.button(v(panel), .{ .title = "Cancel", .frame = o.rect(w - 210, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, dialogCancel) });
        _ = self.ui_scope.button(v(panel), .{ .title = "OK", .frame = o.rect(w - 112, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, dialogAccept), .key = "\r" });
        _ = send(self.native, "makeFirstResponder:", bool, .{self.dialog_input});
    }
    pub fn showNotice(self: *Window, tab: *Tab, title: []const u8, message: []const u8) void {
        const height: f64 = @min(260, 170 + @as(f64, @floatFromInt(message.len / 65)) * 18);
        const surface = self.presentDialog(.{ .tab = tab, .block = null, .kind = .notice }, height);
        const dialog_ui = rui_dialogs.notice(self, title, message);
        dialog_ui.setFrame(native_ui.bounds(surface.panel));
        native_ui.add(surface.panel, dialog_ui.view());
        self.dialog_ui = dialog_ui;
        _ = send(self.native, "makeFirstResponder:", bool, .{dialog_ui.view()});
    }
    /// Names the selected page's bookmark and picks or types its group. An
    /// existing bookmark is edited and can be removed; Cancel changes nothing.
    pub fn showBookmark(self: *Window, tab: *Tab) !void {
        const url = o.text(tab.url);
        const saved = try bookmarks_service.find(self.store.db, url);
        const titles = try bookmarks_service.groupTitles(self.store.db);
        const h: f64 = 222;
        const surface = self.presentDialog(.{ .tab = tab, .block = null, .kind = .bookmark }, h);
        const panel = surface.panel;
        const w = surface.width;
        _ = ui.label(v(panel), .{ .text = if (saved != null) "Edit Bookmark" else "Bookmark This Page", .frame = o.rect(24, 24, w - 48, 26), .font_size = 20, .color = .primary });
        const link = ui.label(v(panel), .{ .text = url, .frame = o.rect(24, 54, w - 48, 16), .font_size = 11, .monospaced = true, .color = .secondary });
        send(ui.native.id(link), "setLineBreakMode:", void, .{@as(usize, 4)});
        send(ui.native.id(link), "setToolTip:", void, .{str(url)});
        _ = ui.label(v(panel), .{ .text = "Name", .frame = o.rect(24, 89, 60, 18), .font_size = 13, .color = .primary });
        const name = self.ui_scope.textField(v(panel), .{ .placeholder = url, .accessibility_label = "Name", .frame = o.rect(84, 84, w - 108, 28), .on_command = ui.onCommand(self, textCommand) });
        name.setText(o.text(if (saved) |s| s.title else tab.title));
        _ = ui.label(v(panel), .{ .text = "Group", .frame = o.rect(24, 129, 60, 18), .font_size = 13, .color = .primary });
        const group = native_ui.view("NSComboBox", o.rect(84, 124, w - 108, 28));
        send(group, "addItemsWithObjectValues:", void, .{titles});
        send(group, "setCompletes:", void, .{true});
        send(group, "setPlaceholderString:", void, .{str(if (send(titles, "count", usize, .{}) == 0) "No group · type a name to create one" else "No group")});
        send(group, "setAccessibilityLabel:", void, .{str("Group")});
        send(group, "setNumberOfVisibleItems:", void, .{@as(isize, 8)});
        if (saved) |s| send(group, "setStringValue:", void, .{s.group});
        native_ui.add(panel, group);
        o.release(group);
        if (saved != null) _ = self.ui_scope.button(v(panel), .{ .title = "Remove", .frame = o.rect(24, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, bookmarkRemove) });
        _ = self.ui_scope.button(v(panel), .{ .title = "Cancel", .frame = o.rect(w - 210, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, dialogCancel) });
        _ = self.ui_scope.button(v(panel), .{ .title = if (saved != null) "Save" else "Add", .frame = o.rect(w - 112, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, dialogAccept), .key = "\r" });
        self.dialog.?.bookmark = .{ .url = o.retain(str(url)), .group = group };
        self.dialog_input = ui.native.id(name);
        _ = send(self.native, "makeFirstResponder:", bool, .{self.dialog_input});
        ui.native.textField(self.dialog_input).selectAll();
    }
    /// Chrome-style confirmation before a page opens another app. The user can
    /// pick among the apps that open the link, make that app the default, and
    /// let the requesting site open these links without asking again.
    pub fn showAppLink(self: *Window, tab: *Tab, url: Id, scheme: []const u8, origin: Id, apps: Id) void {
        const choices = send(apps, "count", usize, .{});
        const host = if (origin != null) send(a.url(o.text(origin)), "host", Id, .{}) else null;
        var h: f64 = 162;
        if (choices > 1) h += 72;
        if (origin != null) h += 30;
        const surface = self.presentDialog(.{ .tab = tab, .block = null, .kind = .app_link, .origin = o.retain(origin) }, h);
        const panel = surface.panel;
        const w = surface.width;
        const image = send(o.cls("NSImageView"), "imageViewWithImage:", Id, .{app_links.icon(send(apps, "objectAtIndex:", Id, .{@as(usize, 0)}))});
        native_ui.frame(image, o.rect(24, 24, 48, 48));
        native_ui.add(panel, image);
        var buffer: [512]u8 = undefined;
        const title = ui.label(v(panel), .{ .text = "", .frame = o.rect(84, 24, w - 108, 26), .font_size = 20, .color = .primary });
        const requester = if (origin != null) o.text(origin) else "This page";
        _ = ui.label(v(panel), .{ .text = std.fmt.bufPrint(&buffer, "{s} wants to open this link in an app.", .{requester}) catch requester, .frame = o.rect(84, 54, w - 108, 20), .font_size = 13, .color = .secondary });
        const link = ui.label(v(panel), .{ .text = a.absolute(url), .frame = o.rect(84, 78, w - 108, 16), .font_size = 11, .monospaced = true, .color = .secondary });
        send(ui.native.id(link), "setLineBreakMode:", void, .{@as(usize, 4)});
        send(ui.native.id(link), "setToolTip:", void, .{str(a.absolute(url))});
        var y: f64 = 108;
        var picker: ?ui.Picker = null;
        var make_default: ?ui.Checkbox = null;
        if (choices > 1) {
            _ = ui.label(v(panel), .{ .text = "Open with", .frame = o.rect(24, y + 5, 80, 18), .font_size = 13, .color = .primary });
            picker = self.ui_scope.picker(v(panel), .{ .frame = o.rect(108, y, w - 132, 28), .accessibility_label = "Open with", .on_change = ui.onChange(ui.Picker, self, navigation.appLinkPicked) });
            for (0..choices) |i| {
                const choice = app_links.name(send(apps, "objectAtIndex:", Id, .{i}));
                picker.?.add(if (i == 0) std.fmt.bufPrint(&buffer, "{s} (default)", .{o.text(choice)}) catch o.text(choice) else o.text(choice), @intCast(i));
            }
            _ = picker.?.select(0);
            y += 42;
        }
        var always: ?ui.Checkbox = null;
        if (origin != null) {
            always = self.ui_scope.checkbox(v(panel), .{ .title = std.fmt.bufPrint(&buffer, "Always allow {s} to open {s}: links in this app", .{ o.text(host), scheme }) catch "Always allow this site to open these links", .frame = o.rect(22, y, w - 46, 22) });
            y += 30;
        }
        // Last, so while hidden it only adds space above the buttons.
        if (choices > 1) make_default = self.ui_scope.checkbox(v(panel), .{ .title = "", .frame = o.rect(22, y, w - 46, 22) });
        _ = self.ui_scope.button(v(panel), .{ .title = "Cancel", .frame = o.rect(w - 300, h - 54, 88, 32), .tag = 0, .on_click = ui.onClick(self, dialogCancel) });
        const accept = self.ui_scope.button(v(panel), .{ .title = "", .frame = o.rect(w - 204, h - 54, 180, 32), .tag = 0, .on_click = ui.onClick(self, dialogAccept), .key = "\r" });
        self.dialog.?.app_link = .{ .url = o.retain(url), .scheme = o.retain(str(scheme)), .apps = o.retain(apps), .icon = image, .title = title, .accept = accept, .picker = picker, .always = always, .make_default = make_default };
        self.updateAppLink();
        _ = send(self.native, "makeFirstResponder:", bool, .{ui.native.id(accept)});
    }
    pub fn updateAppLink(self: *Window) void {
        const link = (self.dialog orelse return).app_link orelse return;
        const choice = o.text(app_links.name(link.app()));
        send(link.icon, "setImage:", void, .{app_links.icon(link.app())});
        var buffer: [512]u8 = undefined;
        link.title.setText(std.fmt.bufPrint(&buffer, "Open \u{201C}{s}\u{201D}?", .{choice}) catch choice);
        link.accept.setTitle(std.fmt.bufPrint(&buffer, "Open {s}", .{choice}) catch "Open");
        if (link.make_default) |box| {
            const chosen_default = (link.picker.?.selection() orelse 0) == 0;
            box.view().setHidden(chosen_default);
            if (chosen_default) box.setChecked(false);
            send(ui.native.id(box), "setTitle:", void, .{str(std.fmt.bufPrint(&buffer, "Always use {s} for {s}: links", .{ choice, o.text(link.scheme) }) catch "Always use this app")});
        }
    }
    pub fn finishDialog(self: *Window, accepted: bool) void {
        const d = self.dialog orelse return;
        if (accepted and d.kind == .permission and uptime() - d.shown < permission_delay) return;
        const text = if (accepted and self.dialog_input != null) str(ui.native.textField(self.dialog_input).text()) else null;
        if (d.kind == .permission and accepted) savePermission(self, d, .allow);
        if (d.app_link) |link| {
            // Read the prompt's controls before its UI is released.
            d.tab.app_link_dismissed = !accepted;
            if (accepted) acceptAppLink(self, d.tab, link, d.origin);
        }
        if (d.bookmark) |editor| if (accepted) {
            bookmarks_service.save(self.store.db, o.text(editor.url), o.text(text), o.text(send(editor.group, "stringValue", Id, .{}))) catch |err| report(err);
            notifyInternal(.bookmarks, self.store.db);
        };
        // Release the old UI before completing WebKit's block, which may
        // immediately ask for another permission or navigate this tab.
        self.dialog = null;
        self.dialog_input = null;
        self.clearDialogUi();
        self.dismissPalette();
        switch (d.kind) {
            .alert => origami_alert_done(d.block),
            .confirm => origami_confirm_done(d.block, accepted),
            .prompt => origami_prompt_done(d.block, text),
            .permission => {
                origami_permission(d.block, if (accepted) 1 else 2);
            },
            .app_link, .notice, .bookmark => {},
        }
        if (d.app_link) |link| link.deinit();
        if (d.bookmark) |editor| editor.deinit();
        o.release(d.origin);
        origami_block_release(d.block);
    }
    pub fn cancelFilePanel(self: *Window) void {
        if (self.file_panel) |panel| origami_open_panel_cancel(panel.session);
    }
};
pub fn stopExtensions() void {
    const manager = extension_manager;
    extension_manager = null;
    if (manager != null) origami_extensions_destroy(manager);
    syncCaptures();
}
fn captureState(tab: *Tab) c_int {
    return if (extension_manager != null) origami_extensions_capture_state(extension_manager, tab.id) else 0;
}
fn syncCaptures() void {
    gpu_process.recording = false;
    for (windows.items) |w| if (!w.closed) {
        for (w.tabs.items) |tab| {
            if (captureState(tab) != 0) gpu_process.recording = true;
            w.syncCapture(tab);
        }
        w.attach() catch |e| report(e);
    };
}
pub fn extensionReply(token: Id, result: Id, code: Id, message: Id) callconv(.c) void {
    defer o.release(token);
    if (!internal_bridge.valid(token)) return;
    if (code != null) internal_bridge.reject(token, o.text(code), o.text(message)) else internal_bridge.reply(token, result);
}
pub fn extensionsChanged() callconv(.c) void {
    notifyInternal(.extensions, null);
    syncCaptures();
    for (windows.items) |w| if (!w.closed) w.layout();
}
pub fn extensionVisible(tab: *Tab) bool {
    if (tab.kind != .web) return false;
    const text = o.text(tab.url);
    if (text.len == 0 or std.mem.eql(u8, text, "about:blank") or std.mem.startsWith(u8, text, "about:blank#")) return true;
    const scheme = o.text(send(a.url(text), "scheme", Id, .{}));
    return std.ascii.eqlIgnoreCase(scheme, "http") or std.ascii.eqlIgnoreCase(scheme, "https");
}
pub fn syncExtensions() void {
    if (extension_manager == null) return;
    origami_extensions_sync(extension_manager, extensionSnapshot());
}
/// The regular windows and their tabs, as the extension runtime is told of them.
pub fn extensionSnapshot() Id {
    const window_snapshot = j.array();
    const key = send(application, "keyWindow", Id, .{});
    for (windows.items) |w| {
        if (w.closed or w.mode == .private) continue;
        const item = j.object();
        j.set(item, "id", w.store.window);
        j.set(item, "native", w.native);
        j.set(item, "popup", j.boolean(w.popup));
        j.set(item, "focused", j.boolean(w.native == key));
        j.set(item, "selected", if (w.selected()) |tab| tab.id else null);
        const tabs = j.array();
        for (w.tabs.items) |tab| {
            const entry = j.object();
            j.set(entry, "id", tab.id);
            // WebKit drops every tab of a window whose selected tab it was not
            // told about, so an internal page still counts as a tab: one with
            // no page, address or title for an extension to read.
            if (extensionVisible(tab)) {
                j.set(entry, "web", tab.web);
                j.set(entry, "url", tab.url);
                j.set(entry, "title", tab.title);
            }
            j.add(tabs, entry);
        }
        j.set(item, "tabs", tabs);
        j.add(window_snapshot, item);
    }
    return window_snapshot;
}
pub fn extensionNavigate(op: c_int, native: Id, tab_id: Id, url: Id) callconv(.c) Id {
    return performExtensionNavigation(op, native, tab_id, url) catch |err| {
        report(err);
        return null;
    };
}
pub fn performExtensionNavigation(op: c_int, native: Id, tab_id: Id, url: Id) !Id {
    const owner = forNative(native);
    if (owner) |w| if (w.closed or w.mode != .regular) return error.NotAvailable;
    if (op == 8) {
        const w = owner orelse return error.NotAvailable;
        w.showNotice(w.selected() orelse return error.NotAvailable, "Couldn\u{2019}t Record Sound", o.text(url));
        return null;
    }
    if (op == 5) {
        const w = owner orelse return error.NotAvailable;
        if (w.popup) return error.PopupWindowFull;
        try perform(w, .extensions);
        return w.web();
    }
    if (op == 0 or op == 1 or op == 4 or op == 6 or op == 7) {
        // Never confer internal-page, filesystem or external-application access.
        const scheme = o.text(send(url, "scheme", Id, .{}));
        const absolute = a.absolute(url);
        const blank = std.mem.eql(u8, absolute, "about:blank") or std.mem.startsWith(u8, absolute, "about:blank#");
        if (!std.ascii.eqlIgnoreCase(scheme, "https") and !std.ascii.eqlIgnoreCase(scheme, "http") and !blank) return error.InvalidParameters;
    }
    if (op == 4 or op == 7) {
        // A sign-in page gets what a website's own sign-in pop-up gets: a small
        // window over the one it was asked from, showing only the page's address.
        const w = if (op == 7) try makeWindowConfigured(null, url, true, .regular, owner, .{ .popup = true }) else try makeWindow(null, url);
        syncExtensions();
        return w.native;
    }
    const w = owner orelse return error.NotAvailable;
    if (op == 1 or op == 6) {
        if (w.popup) return error.PopupWindowFull;
        const id = try w.store.add(.web, url, op == 1);
        try w.sync();
        for (w.tabs.items) |tab| if (eq(tab.id, id)) return tab.web;
        return error.NotAvailable;
    }
    const tab = for (w.tabs.items) |candidate| {
        if (eq(candidate.id, tab_id) and extensionVisible(candidate)) break candidate;
    } else return error.NotAvailable;
    switch (op) {
        0 => try load(w, tab, url),
        2 => {
            try w.store.select(tab.id);
            try w.sync();
        },
        3 => {
            if (w.tabs.items.len == 1) send(w.native, "performClose:", void, .{@as(Id, null)}) else {
                try w.store.close(tab.id);
                try w.sync();
            }
            syncExtensions();
            return native;
        },
        else => return error.InvalidParameters,
    }
    syncExtensions();
    return tab.web orelse tab.id;
}
pub fn pageForKind(kind: model.Kind) ?internal_pages.Page {
    return switch (kind) {
        .settings => .settings,
        .history => .history,
        .extensions => .extensions,
        .bookmarks => .bookmarks,
        else => null,
    };
}
/// Only committed changes are published, and profile changes never cross sessions.
pub fn notifyInternal(page: internal_pages.Page, db: ?sql.Database) void {
    for (windows.items) |w| {
        if (w.closed) continue;
        if (db) |scope| if (w.store.db.handle != scope.handle) continue;
        for (w.tabs.items) |tab| if (pageForKind(tab.kind) == page and tab.web != null) internal_bridge.notify(tab.web, page);
    }
}
/// A private session without its own choice follows the regular profile.
fn tabSetting(db: sql.Database, key: []const u8, default: bool) !bool {
    if (try db.setting(key)) |choice| return eqText(choice, "1");
    if (database) |regular| if (regular.handle != db.handle) {
        if (try regular.setting(key)) |choice| return eqText(choice, "1");
    };
    return default;
}
/// Only read changed keys. A private window keeps the defaults it inherited
/// when it opened, even if the regular profile has since changed them.
pub fn loadSidebarControls(w: *Window, changed: std.EnumSet(settings_service.SidebarControl)) !void {
    var it = changed.iterator();
    while (it.next()) |key| {
        const field = switch (key) {
            .@"tabs.addressBar" => &w.address_bar,
            .@"tabs.navigationButtons" => &w.navigation_buttons,
            .@"tabs.reloadButton" => &w.reload_button,
        };
        field.* = try tabSetting(w.store.db, @tagName(key), true);
    }
}
/// Settings wrote tabs.vertical or tabs.trails. Apply them to this profile.
pub fn tabSettingsChanged(db: sql.Database) !void {
    for (windows.items) |w| if (!w.closed and w.store.db.handle == db.handle) {
        try w.showTrails(try tabSetting(db, "tabs.trails", false));
        try w.showVerticalTabs(try tabSetting(db, "tabs.vertical", false));
        return;
    };
}
/// Application-wide, stored in the regular profile like ad blocking.
pub fn highRefreshRate() bool {
    const db = database orelse return false;
    return std.mem.eql(u8, o.text(db.setting("display.highRefreshRate") catch null), "1");
}
pub fn searchEngine() omnibox.Engine {
    return settings_service.searchEngine(database orelse return .duckduckgo);
}
pub fn searchDefault() settings_service.SearchDefault {
    return settings_service.searchDefault(database orelse return .engine);
}
/// The agent server costs a web process and a listening port, so it runs only
/// while an agent that needs it is chosen to answer searches: choosing none,
/// or one that answers on its own site, stops it and closes the port. A chat
/// left open says that it lost the agent when it next asks, and reloads into
/// the same conversation once the agent is chosen again. The agent's own
/// process comes and goes with use.
pub fn agentChanged() void {
    const db = database orelse return;
    const provider = settings_service.searchAgent(db);
    if (provider != null and provider.?.harness() != null) agent.start(db, profileDirectory()) else agent.stop();
}
pub fn eq(x: Id, y: Id) bool {
    return x == y or (x != null and y != null and send(x, "isEqual:", bool, .{y}));
}
pub fn eqText(x: Id, y: []const u8) bool {
    return std.mem.eql(u8, o.text(x), y);
}
pub fn value(x: Id) sql.Value {
    return if (x == null) .null else .{ .text = o.text(x) };
}
pub fn report(err: anyerror) void {
    std.debug.print("Origami: {s}\n", .{@errorName(err)});
    if (database) |db| std.debug.print("SQLite: {s}\n", .{db.message()});
}
pub fn active() ?*Window {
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
pub fn webFullscreen(web: Id) bool {
    return send(web, "fullscreenState", usize, .{}) != 0;
}
pub fn forWeb(web: Id) ?struct { window: *Window, tab: *Tab } {
    if (web == null) return null;
    for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| if (tab.web == web) {
            return .{ .window = w, .tab = tab };
        };
    }
    return null;
}
pub fn collectWebViews(views: *std.ArrayList(Id)) void {
    for (windows.items) |w| if (!w.closed) {
        for (w.tabs.items) |tab| if (tab.web != null) views.append(alloc, tab.web) catch return;
    };
}
pub fn forNative(native: Id) ?*Window {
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
pub fn load(w: *Window, tab: *Tab, url: Id) !void {
    try model.ensureVisitSource(w.store.db, tab.id, tab.visit);
    w.ensureWebView(tab);
    if (w.file_panel) |panel| if (panel.tab == tab) w.cancelFilePanel();
    if (w.dialog) |d| if (d.tab == tab) {
        w.finishDialog(false);
    };
    w.navigationIcon(tab, url);
    tab.assume(null);
    o.release(tab.url);
    tab.url = o.retain(str(a.absolute(url)));
    w.updateTabMetadata(tab);
    try w.store.db.execute("UPDATE tabs SET url=? WHERE id=?", &.{ value(tab.url), value(tab.id) });
    send(tab.web, "setPageZoom:", void, .{try model.zoom(w.store.db, url)});
    if (send(url, "isFileURL", bool, .{})) {
        tab.direct(send(tab.web, "loadFileURL:allowingReadAccessToURL:", Id, .{ url, send(url, "URLByDeletingLastPathComponent", Id, .{}) }));
    } else {
        const request = send(o.cls("NSURLRequest"), "requestWithURL:", Id, .{url});
        tab.direct(send(tab.web, "loadRequest:", Id, .{request}));
    }
    if (w.native_page != null and tab == w.selected()) {
        if (w.palette_embedded) w.dismissPalette();
        w.clearNativePage();
    }
    if (tab == w.selected()) {
        try w.attach();
        w.layout();
    }
}
pub fn makeWindow(existing: Id, url: Id) !*Window {
    return makeWindowWithInitial(existing, url, true);
}
pub fn hiddenTests() bool {
    return builtin.is_test and getenv("ORIGAMI_VISIBLE_TESTS") == null;
}
pub fn presentWindow(native: Id) void {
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
pub fn makeWindowWithInitial(existing: Id, url: Id, create_initial: bool) !*Window {
    return makeWindowMode(existing, url, create_initial, .regular, null);
}
pub fn makeWindowMode(existing: Id, url: Id, create_initial: bool, mode: Window.Mode, parent: ?*Window) !*Window {
    return makeWindowModeAt(existing, url, create_initial, mode, parent, null);
}
fn makeWindowModeAt(existing: Id, url: Id, create_initial: bool, mode: Window.Mode, parent: ?*Window, initial_frame: ?o.Rect) !*Window {
    return makeWindowConfigured(existing, url, create_initial, mode, parent, .{ .frame = initial_frame });
}
const WindowOptions = struct { frame: ?o.Rect = null, popup: bool = false, features: Id = null, present: bool = true };
fn popupFrame(native: Id, parent: Id, features: Id, requested: ?o.Rect) !o.Rect {
    const geometry = window_features.Geometry.read(features);
    const screens = send(o.cls("NSScreen"), "screens", Id, .{});
    const primary = send(send(screens, "firstObject", Id, .{}), "frame", o.Rect, .{});
    const primary_top = primary.origin.y + primary.size.height;
    var screen = send(parent, "screen", Id, .{}) orelse send(o.cls("NSScreen"), "mainScreen", Id, .{});
    const parent_frame = send(parent orelse native, "frame", o.Rect, .{});
    // Honor placement on another connected display, including negative x.
    const point = if (requested) |frame| o.Point{ .x = frame.origin.x, .y = frame.origin.y + frame.size.height } else o.Point{ .x = geometry.x orelse parent_frame.origin.x, .y = if (geometry.y) |y| primary_top - y else parent_frame.origin.y + parent_frame.size.height };
    for (0..send(screens, "count", usize, .{})) |index| {
        const candidate = send(screens, "objectAtIndex:", Id, .{index});
        const frame = send(candidate, "frame", o.Rect, .{});
        if (point.x >= frame.origin.x and point.x < frame.origin.x + frame.size.width and point.y >= frame.origin.y and point.y <= frame.origin.y + frame.size.height) {
            screen = candidate;
            break;
        }
    }
    const outer = send(native, "frameRectForContentRect:", o.Rect, .{o.rect(0, 0, 600, 600)});
    const chrome = o.Size{
        .width = outer.size.width - 600 + content_inset * 2,
        .height = outer.size.height - 600 + content_top + content_inset,
    };
    const visible = send(screen, "visibleFrame", o.Rect, .{});
    const fallback = geometry.frame(parent_frame, visible, primary_top, chrome) orelse return error.InvalidPopupScreen;
    const minimum = window_features.minimumSize(visible, chrome);
    const result = if (requested) |frame| window_features.constrain(frame, fallback, visible, minimum) orelse return error.InvalidPopupScreen else fallback;
    // AppKit must not expand a clamped frame beyond a small display's work area.
    send(native, "setMinSize:", void, .{minimum});
    return result;
}
pub fn makeWindowConfigured(existing: Id, url: Id, create_initial: bool, mode: Window.Mode, parent: ?*Window, options: WindowOptions) !*Window {
    if (parent) |p| if (p.closed or p.mode != mode) return error.InvalidParentWindow;
    var registered = false;
    const is_private = mode == .private;
    const session: ?*browser_session.Session = if (is_private)
        (if (parent) |p| p.session.?.retain() else try browser_session.Session.create(delegate, downloadsChanged, downloadsProgressChanged, navigation.iconsChanged))
    else
        null;
    errdefer if (!registered) {
        if (session) |shared| shared.release();
    };
    const db = if (session) |shared| shared.db else database orelse return error.NoDatabase;
    const w = try alloc.create(Window);
    errdefer if (!registered) alloc.destroy(w);
    const native = send(send(o.cls("OrigamiWindow"), "alloc", Id, .{}), "initWithContentRect:styleMask:backing:defer:", Id, .{ o.rect(0, 0, 1180, 800), @as(usize, 1 | 2 | 4 | 8 | 32768), @as(usize, 2), false });
    errdefer if (!registered) {
        send(native, "setDelegate:", void, .{@as(Id, null)});
        send(native, "close", void, .{});
        o.release(native);
    };
    send(native, "setReleasedWhenClosed:", void, .{false});
    send(native, "setTitle:", void, .{str(if (is_private) "Origami — Private Browsing" else "Origami")});
    if (is_private) {
        send(native, "setAppearance:", void, .{send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str("NSAppearanceNameDarkAqua")})});
        send(native, "setRestorable:", void, .{false});
        send(native, "setExcludedFromWindowsMenu:", void, .{true});
    }
    send(native, "setTitleVisibility:", void, .{@as(usize, 1)});
    send(native, "setTitlebarAppearsTransparent:", void, .{true});
    send(native, "setTitlebarSeparatorStyle:", void, .{@as(isize, 1)}); // None: tabs float on the window material.
    send(native, "setMinSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    send(native, "setDelegate:", void, .{delegate});
    const root = native_ui.view("OrigamiRoot", o.rect(0, 0, 1180, 800));
    send(native, "setContentView:", void, .{root});
    o.release(root);
    const strip = native_ui.view("OrigamiView", o.rect(82, 0, 1086, 40));
    send(strip, "setClipsToBounds:", void, .{true});
    send(strip, "setWantsLayer:", void, .{true});
    send(send(strip, "layer", Id, .{}), "setMasksToBounds:", void, .{true});
    native_ui.add(root, strip);
    o.release(strip);
    const doc = native_ui.view("OrigamiTabStrip", native_ui.bounds(strip));
    const strip_scroll = native_ui.scroll(strip, native_ui.bounds(strip), doc, false);
    send(strip_scroll, "setBorderType:", void, .{@as(usize, 0)});
    send(strip_scroll, "setScrollerStyle:", void, .{@as(usize, 1)}); // Overlay: tab widths stay stable.
    send(strip_scroll, "setAutohidesScrollers:", void, .{true});
    send(strip_scroll, "setHorizontalScrollElasticity:", void, .{@as(isize, 1)}); // None
    send(strip_scroll, "setVerticalScrollElasticity:", void, .{@as(isize, 1)});
    o.release(doc);
    send(send(doc, "layer", Id, .{}), "setMasksToBounds:", void, .{true});
    const tabs = native_ui.view("OrigamiView", native_ui.bounds(doc));
    native_ui.add(doc, tabs);
    o.release(tabs);
    const content = native_ui.view("OrigamiView", contentFrame(native_ui.bounds(root).size));
    send(content, "setWantsLayer:", void, .{true});
    const content_layer = send(content, "layer", Id, .{});
    send(content_layer, "setCornerCurve:", void, .{str("continuous")});
    // Clip live WebKit and built-in pages to the same inset surface.
    send(content_layer, "setMasksToBounds:", void, .{true});
    native_ui.add(root, content);
    o.release(content);
    w.* = .{ .mode = mode, .session = session, .ui_scope = ui.Scope.init(), .native = native, .root = root, .strip = strip, .strip_scroll = strip_scroll, .strip_doc = doc, .strip_tabs = tabs, .content = content, .store = try model.Store.init(db, existing) };
    w.background = origami_window_background(root);
    errdefer if (!registered) {
        w.ui_scope.deinit();
        if (existing == null) db.execute("DELETE FROM windows WHERE id=?", &.{value(w.store.window)}) catch {};
        w.store.deinit();
    };
    if (existing == null and options.popup) try db.execute("UPDATE windows SET popup=1 WHERE id=?", &.{value(w.store.window)});
    w.popup = try db.scalar("SELECT popup FROM windows WHERE id=?", &.{value(w.store.window)}) != 0;
    // A child window the session has no choice for keeps its parent's tabs.
    w.vertical_tabs = if (parent != null and try db.setting("tabs.vertical") == null) parent.?.vertical_tabs else try tabSetting(db, "tabs.vertical", false);
    w.trails = if (parent != null and try db.setting("tabs.trails") == null) parent.?.trails else try tabSetting(db, "tabs.trails", false);
    if (parent) |p| {
        w.address_bar = p.address_bar;
        w.navigation_buttons = p.navigation_buttons;
        w.reload_button = p.reload_button;
    } else try loadSidebarControls(w, .full);
    send(doc, "setVertical:", void, .{w.vertical_tabs});
    w.configureTabScroller();
    const strip_menu = o.new("NSMenu");
    send(strip_menu, "setDelegate:", void, .{delegate});
    w.addTabBarMenuItems(strip_menu);
    // Both empty space and the New Tab button inherit the bar's menu.
    for ([_]Id{ strip, doc, tabs, strip_scroll }) |view| send(view, "setMenu:", void, .{strip_menu});
    o.release(strip_menu);
    w.sidebar_resizer = origami_sidebar_resizer(root);
    w.cut_tracker = origami_sidebar_cut(root);
    if (is_private) {
        w.private_badge = ui.native.id(ui.label(v(root), .{ .text = "Private", .font_size = 12, .alignment = .center }));
    } else if (extension_manager != null) {
        w.extension_toolbar = origami_extensions_toolbar(extension_manager, native);
        native_ui.add(root, w.extension_toolbar);
        o.release(w.extension_toolbar); // root view owns its lifetime
    }
    try windows.ensureUnusedCapacity(alloc, 1);
    if (try w.store.count() == 0 and create_initial) {
        _ = try w.store.add(.web, url, true);
    } else if (url != null) {
        _ = try w.store.add(.web, url, true);
    }
    w.configurePresentation();
    w.applyLook();
    const saved = try db.string("SELECT frame FROM windows WHERE id=?", &.{value(w.store.window)});
    if (w.popup) {
        // Validate before AppKit sees any coordinates, including session restore
        // after a monitor was unplugged or its resolution/work area changed.
        const requested = options.frame orelse if (saved != null) NSRectFromString(saved) else null;
        const frame = try popupFrame(native, if (parent) |p| p.native else null, options.features, requested);
        send(native, "setFrame:display:", void, .{ frame, true });
    } else if (options.frame) |frame| {
        send(native, "setFrame:display:", void, .{ frame, true });
    } else if (saved != null) {
        send(native, "setFrame:display:", void, .{ NSRectFromString(saved), true });
    } else send(native, "center", void, .{});
    if (w.popup) try db.execute("UPDATE windows SET frame=? WHERE id=?", &.{ value(NSStringFromRect(send(native, "frame", o.Rect, .{}))), value(w.store.window) });
    windows.appendAssumeCapacity(w);
    registered = true;
    // Registered windows retain stable identity until application shutdown.
    errdefer closeWindow(w);
    _ = w.updateWindowRadius();
    try w.sync();
    if (options.present) presentWindow(native);
    return w;
}
fn commandAction(name: []const u8) ?Action {
    inline for (.{ .{ "newTab", Action.new_tab }, .{ "newWindow", Action.new_window }, .{ "newPrivateWindow", Action.new_private_window }, .{ "history", Action.history }, .{ "downloads", Action.downloads }, .{ "settings", Action.settings }, .{ "extensions", Action.extensions }, .{ "bookmarks", Action.bookmarks }, .{ "bookmarkPage", Action.bookmark_page }, .{ "toggleTabOrientation", Action.toggle_tab_orientation }, .{ "toggleTrails", Action.toggle_trails }, .{ "reload", Action.reload }, .{ "back", Action.back }, .{ "forward", Action.forward }, .{ "reopen", Action.reopen }, .{ "reopenTab", Action.reopen_tab }, .{ "reopenWindow", Action.reopen_window }, .{ "find", Action.find }, .{ "openFile", Action.open_file }, .{ "savePage", Action.save_page }, .{ "print", Action.print_page }, .{ "fullscreen", Action.fullscreen }, .{ "minimize", Action.minimize }, .{ "inspector", Action.inspector }, .{ "quit", Action.quit } }) |entry| {
        if (std.mem.eql(u8, name, entry[0])) return entry[1];
    }
    return null;
}
pub fn perform(w: *Window, action: Action) !void {
    if (!w.supportsAction(action)) return;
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
        .toggle_tab_orientation => try w.setVerticalTabs(!w.vertical_tabs),
        .toggle_trails => try w.setTrails(!w.trails),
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
                .tab => try perform(w, .reopen_tab),
                .window => try restoreClosedWindow(w),
            }
        },
        .reopen_tab => {
            _ = try w.store.reopen();
            try w.sync();
        },
        .reopen_window => try restoreClosedWindow(w),
        .back => if (w.selected()) |tab| tab.direct(send(tab.web, "goBack", Id, .{})),
        .forward => if (w.selected()) |tab| tab.direct(send(tab.web, "goForward", Id, .{})),
        .reload, .reload_origin => {
            if (w.selected()) |tab| {
                if (pageForKind(tab.kind)) |page| internal_bridge.load(tab.web, page) else {
                    _ = if (action == .reload) send(tab.web, "reload", Id, .{}) else send(tab.web, "reloadFromOrigin", Id, .{});
                }
            }
        },
        .stop => send(w.web(), "stopLoading", void, .{}),
        .history, .downloads, .settings, .extensions, .bookmarks => {
            _ = try w.store.native(switch (action) {
                .history => .history,
                .downloads => .downloads,
                .extensions => .extensions,
                .bookmarks => .bookmarks,
                else => .settings,
            });
            w.dismissPalette();
            try w.sync();
        },
        .bookmark_page => try w.showBookmark(w.bookmarkableTab() orelse return),
        .find => w.showFind(),
        .find_selection => {
            const selector = o.sel("writeSelectionToPasteboard:types:");
            const responder = send(w.native, "firstResponder", Id, .{});
            const source = if (send(responder, "respondsToSelector:", bool, .{selector})) responder else w.web();
            if (!send(source, "respondsToSelector:", bool, .{selector})) return;
            const pasteboard = send(o.cls("NSPasteboard"), "pasteboardWithUniqueName", Id, .{});
            defer send(pasteboard, "releaseGlobally", void, .{});
            // WebKit's native selection exporter expects the legacy string type;
            // the modern UTI takes its binary-data path and returns no text.
            const types = send(o.cls("NSArray"), "arrayWithObject:", Id, .{str("NSStringPboardType")});
            _ = send(pasteboard, "clearContents", isize, .{});
            if (!send(source, "writeSelectionToPasteboard:types:", bool, .{ pasteboard, types })) return;
            const query = send(pasteboard, "stringForType:", Id, .{str("NSStringPboardType")});
            if (o.text(query).len == 0) return;
            w.showFind();
            if (w.find_input != null) {
                ui.native.textField(w.find_input).setText(o.text(query));
                w.find(false);
            }
        },
        .find_next => w.find(false),
        .find_previous => w.find(true),
        .zoom_in, .zoom_out, .zoom_reset => {
            if (w.selected()) |tab| {
                if (pageForKind(tab.kind) != null) {
                    send(tab.web, "setPageZoom:", void, .{model.clampZoom(if (action == .zoom_reset) 1 else send(tab.web, "pageZoom", f64, .{}) + @as(f64, if (action == .zoom_in) 0.1 else -0.1))});
                    return;
                }
                if (action == .zoom_reset) {
                    origami_web_zoom_reset(tab.web);
                }
                const level = send(tab.web, "pageZoom", f64, .{});
                const next = model.clampZoom(if (action == .zoom_reset) 1 else level + @as(f64, if (action == .zoom_in) 0.1 else -0.1));
                const url = a.url(o.text(tab.url));
                if (a.origin(url) == null) {
                    // Local files and other originless documents have no site
                    // preference. Apply zoom to this WebView directly.
                    send(tab.web, "setPageZoom:", void, .{next});
                    return;
                }
                try model.setZoom(w.store.db, url, next);
                notifyInternal(.settings, w.store.db);
                for (windows.items) |other| {
                    if (other.closed or other.store.db.handle != w.store.db.handle) continue;
                    for (other.tabs.items) |t| if (t.kind == .web and t.web != null) {
                        const site_url = a.url(o.text(t.url));
                        if (a.origin(site_url) != null) send(t.web, "setPageZoom:", void, .{try model.zoom(w.store.db, site_url)});
                    };
                }
            }
        },
        .next_tab, .previous_tab => {
            const tab = w.selected();
            for (w.tabs.items, 0..) |t, i| if (t == tab) {
                const count = w.tabs.items.len;
                var next = i;
                // Tabs folded away in a trail are skipped.
                while (true) {
                    next = if (action == .next_tab) (next + 1) % count else (next + count - 1) % count;
                    if (next == i or !w.trail_tree.node(next).hidden) break;
                }
                w.dismissPalette();
                try w.store.select(w.tabs.items[next].id);
                try w.sync();
                break;
            };
        },
        .inspector => {
            if (w.selected()) |tab| if (tab.kind == .web) {
                _ = web_inspector.show(tab.web, delegate);
            };
        },
        .profile => try openProfile(),
        .open_file => origami_document_open(w.native, documentFilesChosen),
        .save_page, .print_page => {
            const tab = w.selected() orelse return;
            if (tab.kind != .web or w.showingStartPage()) return;
            if (action == .save_page) origami_document_save(tab.web, w.native) else origami_document_print(tab.web, w.native);
        },
        .fullscreen => send(w.native, "toggleFullScreen:", void, .{@as(Id, null)}),
        .minimize => send(w.native, "performMiniaturize:", void, .{@as(Id, null)}),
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
pub fn documentFilesChosen(native: Id, urls: Id) callconv(.c) void {
    const w = forNative(native) orelse return;
    if (w.popup or send(urls, "count", usize, .{}) == 0) return;
    for (0..send(urls, "count", usize, .{})) |i| {
        _ = w.store.add(.web, send(urls, "objectAtIndex:", Id, .{i}), i == 0) catch |err| {
            report(err);
            continue;
        };
    }
    w.dismissPalette();
    w.sync() catch |err| report(err);
}

fn inspectorOpenURL(_: Id, _: o.Sel, inspector: Id, url: Id) callconv(.c) void {
    if (url == null or !send(inspector, "respondsToSelector:", bool, .{o.sel("webView")})) return;
    const web = send(inspector, "webView", Id, .{}) orelse return;
    const found = forWeb(web) orelse return;
    _ = found.window.childWindowFrom(url, true, found.tab.visit) catch |e| report(e);
}

fn windowEvent(self: Id, _: o.Sel, event: Id) callconv(.c) void {
    const kind = send(event, "type", usize, .{});
    if (kind == 3 or (kind == 1 and send(event, "modifierFlags", usize, .{}) & control != 0)) {
        if (forNative(self)) |w| {
            const point = send(w.root, "convertPoint:fromView:", o.Point, .{ send(event, "locationInWindow", o.Point, .{}), @as(Id, null) });
            if (w.headerMenu(point)) |menu| {
                _ = o.retain(menu);
                defer o.release(menu);
                send(o.cls("NSMenu"), "popUpContextMenu:withEvent:forView:", void, .{ menu, event, w.root });
                return;
            }
        }
    }
    // Normalize Command-wheel and physical/remapped pinches into one WebKit
    // magnification stream, including page cancellation and native fallback.
    if (kind == 30 or (kind == 22 and send(event, "modifierFlags", usize, .{}) & command != 0)) {
        if (forNative(self)) |w| if (webZoomEvent(w, event)) return;
    }
    if (kind == 25 or kind == 26 or kind == 27) {
        const button = send(event, "buttonNumber", isize, .{});
        if (button == 2 and kind != 27) {
            if (forNative(self)) |w| if (w.middleMouse(kind == 25, send(event, "locationInWindow", o.Point, .{}))) return;
        }
        if (button == 3 or button == 4) {
            if (kind == 26) {
                if (forNative(self)) |w| perform(w, if (button == 3) .back else .forward) catch |e| report(e);
            }
            return;
        }
    }
    o.superVoid(self, "NSWindow", "sendEvent:", event);
}
// WebKit asks the window for first responder whenever a page focuses an
// element, including autofocus in a hidden background tab and pages that
// finish loading beneath the command palette. Those requests must not take
// keyboard focus from Origami's palette or dialogs. The page keeps its DOM focus
// and WebKit restores it once Origami focuses the visible web view again.
fn windowMakeFirstResponder(self: Id, _: o.Sel, responder: Id) callconv(.c) bool {
    if (forNative(self)) |w| if (w.blocksWebResponder(responder)) return false;
    return o.superBool(self, "NSWindow", "makeFirstResponder:", responder);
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
            send(responder, "isDescendantOf:", bool, .{web}))
        {
            if (zoomKeyAction(event)) |action| perform(w, action) catch |e| report(e);
            return;
        }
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
fn zoomKeyAction(event: Id) ?Action {
    const modifiers = send(event, "modifierFlags", usize, .{}) & (command | control | option | shift);
    if (modifiers != command and modifiers != command | shift) return null;
    const chars = send(event, "charactersIgnoringModifiers", Id, .{});
    if (eqText(chars, "+") or eqText(chars, "=")) return .zoom_in;
    if (eqText(chars, "-")) return .zoom_out;
    if (eqText(chars, "0")) return .zoom_reset;
    return null;
}
fn keyEquivalent(self: Id, _: o.Sel, event: Id) callconv(.c) bool {
    const w = forNative(self) orelse return o.superBool(self, "NSWindow", "performKeyEquivalent:", event);
    const key = send(event, "keyCode", u16, .{});
    const flags = send(event, "modifierFlags", usize, .{});
    const modifiers = flags & (command | control | option | shift);
    const chars = send(event, "charactersIgnoringModifiers", Id, .{});
    // Consume popup location/palette shortcuts before global menu dispatch can
    // target another window. Website navigation remains WebKit's responsibility.
    if (w.popup and modifiers == command and (std.ascii.eqlIgnoreCase(o.text(chars), "l") or std.ascii.eqlIgnoreCase(o.text(chars), "k"))) return true;
    const document_action: ?Action = if (modifiers == command and eqText(chars, "o")) .open_file else if (modifiers == command and eqText(chars, "s")) .save_page else if (modifiers == command and eqText(chars, "p")) .print_page else if (modifiers == command and eqText(chars, "m")) .minimize else if (modifiers == command | control and eqText(chars, "f")) .fullscreen else null;
    if (document_action) |action| {
        perform(w, action) catch |err| report(err);
        return true;
    }
    if (modifiers == control | shift and std.ascii.eqlIgnoreCase(o.text(chars), "r")) {
        perform(w, .reload_origin) catch |e| report(e);
        return true;
    }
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
    if (modifiers == command and o.text(chars).len == 1 and o.text(chars)[0] >= '1' and o.text(chars)[0] <= '9') {
        if (w.popup) return true;
        const n = o.text(chars)[0] - '0';
        if (w.tabs.items.len > 0) {
            const i = if (n == 9) w.tabs.items.len - 1 else n - 1;
            if (i < w.tabs.items.len) {
                w.store.select(w.tabs.items[i].id) catch |err| report(err);
                w.sync() catch |err| report(err);
            }
        }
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
    if ((key == 36 or key == 76) and flags == 0 and w.dialog_ui != null) {
        // Return answers a page's message, so it must not also grant a
        // permission that comes up in the message's place.
        if (w.dialog) |d| if (d.kind == .permission) return true;
        w.finishDialog(true);
        return true;
    }
    if ((key == 36 or key == 76) and flags & command != 0 and w.store.palette) {
        const editor = send(w.input, "currentEditor", Id, .{});
        if (!send(editor, "hasMarkedText", bool, .{})) {
            w.activateResult(flags) catch |e| report(e);
            return true;
        }
    }
    // WebKit owns asynchronous cancellation and recognizes its own resends.
    // Offer the page one turn, then apply browser zoom in this window.
    if (zoomKeyAction(event)) |action| {
        if (w.selected()) |tab| if (tab.web) |web| {
            if (send(self, "firstResponder", Id, .{}) == web and send(web, "performKeyEquivalent:", bool, .{event})) return true;
        };
        perform(w, action) catch |e| report(e);
        return true;
    }
    // Keep the native menu as fallback for unhandled page shortcuts.
    if (flags & (command | control) != 0 and send(send(application, "mainMenu", Id, .{}), "performKeyEquivalent:", bool, .{event})) return true;
    return o.superBool(self, "NSWindow", "performKeyEquivalent:", event);
}
fn webZoomEvent(w: *Window, event: Id) bool {
    if (w.overlay != null or w.file_panel != null) return false;
    const tab = w.selected() orelse return false;
    // Finish a pinch on its original view even if the cursor leaves its bounds.
    if (send(event, "type", usize, .{}) == 30) {
        for (w.tabs.items) |candidate| if (origami_web_zoom_is_pinching(candidate.web)) {
            origami_web_zoom_event(candidate.web, event);
            return true;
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

    origami_web_zoom_event(web, event);
    return true;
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
// Ask AppKit for the enclosing window shape. The root spans the title bar,
// so its concentric corners give us the actual outer radius with no inset.
fn rootCornerConfiguration(_: Id, _: o.Sel) callconv(.c) Id {
    const radius = send(o.cls("NSViewCornerRadius"), "containerConcentricRadius", Id, .{});
    return send(o.cls("NSViewCornerConfiguration"), "configurationWithUniformRadius:", Id, .{radius});
}
fn rootCornersChanged(self: Id, _: o.Sel) callconv(.c) void {
    o.superVoidNoArgs(self, "OrigamiView", "viewDidChangeEffectiveCornerRadii");
    for (windows.items) |w| if (!w.closed and w.root == self) {
        if (w.updateWindowRadius()) w.layout();
        return;
    };
}
fn rootResize(self: Id, _: o.Sel, _: o.Size) callconv(.c) void {
    for (windows.items) |w| if (!w.closed and w.root == self) {
        w.layout();
        w.revealSelectedTab();
    };
}
fn windowForStrip(strip: Id) ?*Window {
    for (windows.items) |w| if (!w.closed and !w.popup and w.strip_doc == strip) return w;
    return null;
}
/// The pointer moved over the tab strip, or left it.
pub export fn origami_tab_strip_pointer(strip: Id, point: o.Point, inside: bool) void {
    const w = windowForStrip(strip) orelse return;
    w.strip_pointer = if (inside) send(w.strip_tabs, "convertPoint:fromView:", o.Point, .{ point, strip }) else null;
    w.updateTrailControls();
}
pub fn tabForDrag(id: Id) ?struct { window: *Window, index: usize } {
    for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items, 0..) |tab, i| if (eq(tab.id, id)) return .{ .window = w, .index = i };
    }
    return null;
}
pub export fn origami_tab_drag_accept(strip: Id, source_strip: Id, id: Id) bool {
    const target = windowForStrip(strip) orelse return false;
    const source = windowForStrip(source_strip) orelse return false;
    const found = tabForDrag(id) orelse return false;
    return found.window == source and source.store.db.handle == target.store.db.handle and source.mode == target.mode;
}
export fn origami_tab_drag_cell(strip: Id, id: Id) Id {
    const w = windowForStrip(strip) orelse return null;
    for (w.tabs.items) |tab| if (eq(tab.id, id)) return if (tab.cell) |cell| ui.native.id(cell.root) else null;
    return null;
}
export fn origami_tab_drag_source_moved(strip: Id, id: Id, x: f64, y: f64) void {
    const w = windowForStrip(strip) orelse return;
    // Its last tab, with the trail it carries, is leaving the window.
    if (w.tab_drag_window_hidden or w.tabs.items.len != 1 + w.trailLength(0) or !eq(w.tabs.items[0].id, id)) return;
    const frame = v(w.native).frame();
    const outside = x < frame.origin.x or x >= frame.origin.x + frame.size.width or y < frame.origin.y or y >= frame.origin.y + frame.size.height;
    if (!outside) return;
    // Latch for this drag. The old window bounds are no longer a destination;
    // only cancellation may restore the source window.
    w.tab_drag_window_hidden = true;
    if (!hiddenTests()) send(w.native, "orderOut:", void, .{@as(Id, null)});
}
pub export fn origami_tab_drag_source_end(strip: Id) void {
    endTrailDrag();
    const w = windowForStrip(strip) orelse return;
    if (!w.tab_drag_window_hidden) return;
    w.tab_drag_window_hidden = false;
    presentWindow(w.native);
}
export fn origami_tab_drag_detach(strip: Id, id: Id, x: f64, y: f64) Id {
    const w = windowForStrip(strip) orelse return null;
    const found = tabForDrag(id) orelse return null;
    if (found.window != w) return null;
    var frame = v(w.native).frame();
    frame.origin.x = x - (w.tabs.items[found.index].cell.?.root.frame().size.width / 2) - (if (w.vertical_tabs) content_inset + tab_strip.inset else v(w.strip).frame().origin.x);
    frame.origin.y = y - frame.size.height + (if (w.vertical_tabs) v(w.strip).frame().origin.y + 20 else @as(f64, 20));
    const other = makeWindowModeAt(null, null, false, w.mode, w, frame) catch |err| {
        report(err);
        return null;
    };
    moveTabTo(w, found.index, other, 0, false, null) catch |err| {
        report(err);
        send(other.native, "performClose:", void, .{@as(Id, null)});
        return null;
    };
    return other.strip_doc;
}
pub export fn origami_tab_drag_begin(strip: Id, id: Id) void {
    const w = windowForStrip(strip) orelse return;
    w.tab_drag_external = false;
    // A dragged tab carries its trail, folded into it until the drag ends.
    for (w.tabs.items, 0..) |tab, i| if (eq(tab.id, id)) {
        if (w.trailLength(i) == 0 or tab.collapsed) return;
        o.release(w.drag_trail);
        w.drag_trail = o.retain(tab.id);
        w.refreshTrails() catch |err| report(err);
        return;
    };
}
/// Unfolds the trail a drag carried, wherever it went.
fn endTrailDrag() void {
    for (windows.items) |w| if (w.drag_trail != null) {
        o.release(w.drag_trail);
        w.drag_trail = null;
        if (!w.closed) w.refreshTrails() catch |err| report(err);
    };
}
pub export fn origami_tab_drag_hover(strip: Id, source: Id, pointer_x: f64) void {
    const w = windowForStrip(strip) orelse return;
    w.tab_drag_active = true;
    const geometry = w.tabLayout();
    const x = pointer_x;
    // Slots count the rows shown: a folded trail is one row.
    const rows = w.trail_tree.rows(alloc, w.tabs.items.len) catch return;
    defer alloc.free(rows);
    var local = false;
    for (w.tabs.items) |tab| local = local or eq(tab.id, source);
    var source_row: ?usize = null;
    for (rows, 0..) |index, row| if (eq(w.tabs.items[index].id, source)) {
        source_row = row;
        break;
    };
    w.tab_drop_slot = if (source_row) |row|
        geometry.reorderSlot(x, row, w.tabs.items[rows[row]].cell.?.drag_index orelse row)
    else
        geometry.insertionSlot(x);
    w.tab_drag_external = source != null and !local;
    for (rows, 0..) |index, row| if (w.tabs.items[index].cell) |*cell| {
        cell.drag_index = if (source_row) |r| tab_strip.reorderedIndex(row, r, w.tab_drop_slot) else if (w.tab_drag_external) row + @intFromBool(row >= w.tab_drop_slot) else null;
    };
    w.layoutTabsAnimated(true);
    const layout = w.tabLayout();
    const marker = if (w.tab_drop_slot >= layout.count) layout.buttonX() - 2.5 else layout.x(w.tab_drop_slot) - layout.gap / 2;
    const extent = if (w.vertical_tabs) native_ui.bounds(strip).size.height else native_ui.bounds(strip).size.width;
    origami_tab_drag_indicator(strip, std.math.clamp(marker, 1.5, @max(1.5, extent - 1.5)), source == null);
}
pub export fn origami_tab_drag_exit(strip: Id) void {
    const w = windowForStrip(strip) orelse return;
    if (!w.tab_drag_active) return;
    w.tab_drag_active = false;
    w.tab_drag_external = false;
    for (w.tabs.items) |tab| if (tab.cell) |*cell| {
        cell.drag_index = null;
    };
    w.layoutTabsAnimated(true);
}
const DropTarget = struct { slot: usize, parent: Id };
fn commitTabDrop(w: *Window, id: Id, files: Id) !void {
    if (w.popup) return error.PopupWindowFull;
    const target = try w.dropTarget(id);
    if (id != null) {
        const source = tabForDrag(id) orelse return error.TabNotFound;
        if (source.window != w) {
            if (source.window.store.db.handle != w.store.db.handle or source.window.mode != w.mode) return error.IncompatibleWindow;
            origami_tab_drag_exit(w.strip_doc);
            try moveTabTo(source.window, source.index, w, target.slot, false, target.parent);
            return;
        }
        try w.store.dropTab(id, w.trailLength(source.index), target.slot, target.parent);
        endTrailDrag();
    } else {
        if (send(files, "count", usize, .{}) == 0) return error.NoFiles;
        try w.store.dropFiles(files, target.slot, target.parent);
        w.dismissPalette();
    }
    w.tab_drag_active = false;
    w.tab_drag_external = false;
    for (w.tabs.items) |tab| if (tab.cell) |*cell| {
        cell.drag_index = null;
    };
    try w.sync();
}
pub export fn origami_tab_drag_drop(strip: Id, id: Id, files: Id) bool {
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
pub fn actionCallback(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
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
        if (tag == @backingInt(Action.quit)) {
            send(application, "terminate:", void, .{@as(Id, null)});
            return;
        }
        const fresh = makeWindowMode(null, null, true, if (tag == @backingInt(Action.new_private_window)) .private else .regular, null) catch |e| {
            report(e);
            return;
        };
        if (tag != @backingInt(Action.new_window) and tag != @backingInt(Action.new_private_window) and tag != @backingInt(Action.new_tab)) perform(fresh, @fromBackingInt(@intCast(tag))) catch |e| report(e);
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
/// The tab whose recording mark was clicked gets the menu of what to do about it.
pub fn captureMarkClicked(w: *Window, sender: ui.Button) void {
    if (w.closed or extension_manager == null) return;
    for (w.tabs.items) |tab| {
        const contents = if (w.popup) (if (w.popup_header) |*header| header else continue) else (if (tab.cell) |*cell| &cell.contents else continue);
        const button = contents.capture_button orelse continue;
        if (ui.native.id(button) != ui.native.id(sender)) continue;
        const menu = o.new("NSMenu");
        defer o.release(menu);
        origami_extensions_capture_menu(extension_manager, tab.id, menu);
        if (send(menu, "numberOfItems", usize, .{}) == 0) return;
        _ = send(menu, "popUpMenuPositioningItem:atLocation:inView:", bool, .{ @as(Id, null), o.Point{ .x = 0, .y = 30 }, ui.native.id(sender) });
        return;
    }
}
pub fn openBlockedPopupClicked(w: *Window, sender: ui.Button) void {
    if (w.closed) return;
    for (w.tabs.items) |tab| {
        const contents = if (w.popup) (if (w.popup_header) |*header| header else continue) else (if (tab.cell) |*cell| &cell.contents else continue);
        if (contents.popup_button) |button| if (ui.native.id(button) == ui.native.id(sender)) {
            openBlockedPopup(w, tab) catch |e| report(e);
            return;
        };
    }
}
pub fn openBlockedPopup(w: *Window, tab: *Tab) !void {
    const popup = tab.blocked_popup orelse return;
    tab.blocked_popup = null;
    defer popup.deinit();
    w.updateTabMetadata(tab);
    const url = send(popup.request, "URL", Id, .{});
    // Never turn a script's blocked external-app launch into an implicit open.
    // Ordinary website requests retain their HTTP method, body and referrer.
    if (!navigation.websiteURL(url)) return;
    const web = try navigation.createRequestedWeb(w, tab, popup.configuration, url, popup.features);
    _ = send(web, "loadRequest:", Id, .{popup.request});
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
fn tabTrailCallback(w: *Window, sender: ui.Button) void {
    toggleTrail(w, @intCast(sender.tag())) catch |e| report(e);
}
/// Folds or unfolds the trail of tabs opened from the tab at index.
pub fn toggleTrail(w: *Window, index: usize) !void {
    if (index >= w.tabs.items.len) return;
    const tab = w.tabs.items[index];
    const collapse = !tab.collapsed;
    try w.store.setCollapsed(tab.id, collapse);
    // Folding away the selected tab selects the tab whose trail it was in.
    if (collapse) if (w.selected()) |current| if (std.mem.indexOfScalar(*Tab, w.tabs.items, current)) |at| {
        if (w.trail_tree.holds(index, at)) try w.store.select(tab.id);
    };
    try w.sync();
}
fn tabHoverChanged(context: ?*anyopaque, host: Id, hovering: bool) callconv(.c) void {
    for (windows.items) |w| {
        if (@as(*anyopaque, @ptrCast(w)) != context or w.closed) continue;
        for (w.tabs.items) |tab| if (tab.cell) |*cell| if (ui.native.id(cell.root) == host) cell.setHovering(hovering);
        w.updateTrailControls();
        return;
    }
}
/// The user picked a swatch of a tab's menu: no color, or a color's place.
pub export fn origami_tab_color_picked(id: Id, choice: isize) void {
    const target = tabForDrag(id) orelse return;
    const w = target.window;
    w.store.setColor(w.tabs.items[target.index].id, if (tab_colors.chosen(choice)) |color| @tagName(color) else null) catch |e| return report(e);
    w.sync() catch |e| report(e);
}
pub fn closeItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const target = tabForDrag(send(sender, "representedObject", Id, .{})) orelse return;
    const w = target.window;
    const i = target.index;
    w.store.close(w.tabs.items[i].id) catch |e| report(e);
    w.sync() catch |e| report(e);
}
fn closeOthersItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const target = tabForDrag(send(sender, "representedObject", Id, .{})) orelse return;
    const w = target.window;
    const i = target.index;
    w.store.select(w.tabs.items[i].id) catch |e| report(e);
    perform(w, .close_others) catch |e| report(e);
}
fn copyItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const target = tabForDrag(send(sender, "representedObject", Id, .{})) orelse return;
    const w = target.window;
    const i = target.index;
    const pasteboard = send(o.cls("NSPasteboard"), "generalPasteboard", Id, .{});
    _ = send(pasteboard, "clearContents", isize, .{});
    _ = send(pasteboard, "setString:forType:", bool, .{ w.tabs.items[i].url, str("public.utf8-plain-text") });
}
fn moveItem(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const target = tabForDrag(send(sender, "representedObject", Id, .{})) orelse return;
    moveTab(target.window, target.index) catch |e| report(e);
}
pub fn moveTab(w: *Window, i: usize) !void {
    const other = try w.childWindow(null, false);
    try moveTabTo(w, i, other, other.tabs.items.len, true, null);
}
/// Parent is the tab of the destination whose trail the moved tab joins.
/// The tab carries its trail along.
pub fn moveTabTo(w: *Window, i: usize, other: *Window, slot: usize, replace_empty: bool, parent: Id) !void {
    const trail = w.trailLength(i);
    try other.tabs.ensureUnusedCapacity(alloc, trail + 1);
    try w.store.moveTo(w.tabs.items[i].id, trail, &other.store, slot, replace_empty, parent);
    for (w.tabs.items[i .. i + trail + 1]) |tab| {
        if (w.file_panel) |panel| if (panel.tab == tab) w.cancelFilePanel();
        if (tab.cell) |*cell| cell.remove();
        tab.cell = null;
        other.tabs.appendAssumeCapacity(tab);
    }
    w.tabs.replaceRangeAssumeCapacity(i, trail + 1, &.{});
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
fn resultCallback(w: *Window, index: usize) void {
    w.selection = index;
    w.activateResult(currentModifiers()) catch |e| report(e);
}
fn submitCallback(w: *Window) void {
    w.activateResult(currentModifiers()) catch |e| report(e);
}
fn backgroundCallback(w: *Window) void {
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
fn bookmarkRemove(w: *Window, _: ui.Button) void {
    const editor = (w.dialog orelse return).bookmark orelse return;
    bookmarks_service.remove(w.store.db, o.text(editor.url)) catch |err| report(err);
    notifyInternal(.bookmarks, w.store.db);
    w.finishDialog(false);
}
fn findDone(context: ?*anyopaque, found: bool) callconv(.c) void {
    const entry = forWeb(@ptrCast(context)) orelse return;
    const w = entry.window;
    if (w.selected() != entry.tab) return;
    if (w.find_message != null) ui.native.label(w.find_message).setText(if (found) "" else "No matches");
}
fn textChanged(w: *Window, field: ui.TextField) void {
    const id = ui.native.id(field);
    if (id == w.input) {
        const event = send(application, "currentEvent", Id, .{});
        const editor = send(id, "currentEditor", Id, .{});
        const selection = send(editor, "selectedRange", o.Range, .{});
        const length = send(send(editor, "string", Id, .{}), "length", usize, .{});
        const typed = editor != null and selection.length == 0 and
            send(event, "type", usize, .{}) == 10 and
            send(event, "modifierFlags", usize, .{}) & (control | command) == 0 and
            !send(editor, "hasMarkedText", bool, .{});
        const key = if (typed) o.text(send(event, "characters", Id, .{})) else "";
        if (w.bang_input.edit(field.text(), key, length -| (selection.location +| selection.length))) field.complete("");
        w.search() catch |e| report(e);
    } else if (id == w.find_input) w.find(false);
}
pub fn textCommand(w: *Window, field: ui.TextField, key: ui.Command) bool {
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
                if (w.palette_ui) |*palette_ui| palette_ui.select(w.selection);
                w.updatePaletteActions();
            }
            return true;
        },
        .complete => {
            if (w.selection < w.results.items.len) {
                const result = w.results.items[w.selection];
                // An agent's prompt is already in the field. Replacing it would drop a leading '?'.
                if (eqText(result.action, "ask")) return true;
                if (result.address) |address| {
                    w.bang_input = .{};
                    field.complete(o.text(address));
                    w.search() catch |e| report(e);
                }
            }
            return true;
        },
        .delete_backward => {
            if (w.bang_input.selected == null or field.text().len != 0) return false;
            w.bang_input = .{};
            w.search() catch |e| report(e);
            return true;
        },
        .cancel => unreachable,
    }
}

fn managerForDownload(download: Id) ?*downloads.Manager {
    for (windows.items) |w| {
        if (!w.closed) if (w.session) |session| if (session.download_manager.contains(download)) return &session.download_manager;
    }
    if (download_manager) |*manager| if (manager.contains(download)) return manager;
    return null;
}
pub fn becameDownload(_: Id, _: o.Sel, web: Id, _: Id, download: Id) callconv(.c) void {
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
extern "c" fn origami_destination(Id, Id) void;
fn downloadDestination(_: Id, _: o.Sel, download: Id, _: Id, name: Id, handler: Id) callconv(.c) void {
    if (managerForDownload(download)) |manager| manager.destination(download, name, handler) else origami_destination(handler, null);
}
pub fn downloadFinished(_: Id, _: o.Sel, download: Id) callconv(.c) void {
    if (managerForDownload(download)) |manager| manager.finish(download) catch |e| report(e);
}
fn downloadFailed(_: Id, _: o.Sel, download: Id, error_: Id, resume_data: Id) callconv(.c) void {
    if (managerForDownload(download)) |manager| manager.fail(download, error_, resume_data) catch |e| report(e);
}
fn refreshNative(kind: model.Kind) void {
    for (windows.items) |w| {
        if (w.closed) continue;
        if (w.selected()) |tab| if (tab.kind == kind) {
            if (kind == .downloads) {
                if (w.downloads_page) |page| {
                    page.sync() catch |e| report(e);
                    continue;
                }
            }
            w.clearNativePage();
            w.renderNative(kind) catch |e| report(e);
        };
    }
}
var download_host: Id = null;
pub fn cancelDownloadById(w: *Window, id: []const u8) void {
    if (w.downloadManager()) |m| m.cancel(id);
}
pub fn retryDownloadById(w: *Window, id: []const u8) void {
    const manager = w.downloadManager() orelse return;
    const host = if (w.session) |owner| blk: {
        if (owner.download_host == null) {
            const config = o.new("WKWebViewConfiguration");
            defer o.release(config);
            w.configureWeb(config);
            owner.download_host = send(send(o.cls("WKWebView"), "alloc", Id, .{}), "initWithFrame:configuration:", Id, .{ o.rect(0, 0, 1, 1), config });
        }
        break :blk owner.download_host;
    } else blk: {
        if (download_host == null) {
            const config = o.new("WKWebViewConfiguration");
            defer o.release(config);
            w.configureWeb(config);
            download_host = send(send(o.cls("WKWebView"), "alloc", Id, .{}), "initWithFrame:configuration:", Id, .{ o.rect(0, 0, 1, 1), config });
        }
        break :blk download_host;
    };
    manager.retry(id, host) catch |e| report(e);
}
pub fn removeDownloadById(w: *Window, id: []const u8) void {
    w.store.db.execute("DELETE FROM downloads WHERE id=? AND status!='downloading'", &.{value(str(id))}) catch |e| report(e);
    downloadsChanged();
}
pub fn clearFinishedDownloads(w: *Window) void {
    w.store.db.exec("DELETE FROM downloads WHERE status!='downloading'") catch |e| report(e);
    downloadsChanged();
}
pub fn openDownloadFolder(w: *Window) void {
    if (w.downloadManager()) |m| {
        _ = send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{m.directory()});
    }
}
pub fn openDownloadById(w: *Window, id: []const u8) void {
    const db = w.store.db;
    const target = db.string("SELECT destination FROM downloads WHERE id=? AND status='completed'", &.{value(str(id))}) catch return;
    if (target != null) {
        _ = send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{a.url(o.text(target))});
    }
}
pub fn revealDownloadById(w: *Window, id: []const u8) void {
    const db = w.store.db;
    const target = db.string("SELECT destination FROM downloads WHERE id=?", &.{value(str(id))}) catch return;
    if (target != null) send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "activateFileViewerSelectingURLs:", void, .{send(o.cls("NSArray"), "arrayWithObject:", Id, .{a.url(o.text(target))})});
}
pub fn downloadBytes(received: i64, total: i64) Id {
    const received_text = send(o.cls("NSByteCountFormatter"), "stringFromByteCount:countStyle:", Id, .{ @as(i64, @max(0, received)), @as(isize, 0) });
    if (total <= 0) return received_text;
    const total_text = send(o.cls("NSByteCountFormatter"), "stringFromByteCount:countStyle:", Id, .{ total, @as(isize, 0) });
    var buffer: [256]u8 = undefined;
    return str(std.fmt.bufPrint(&buffer, "{s} of {s}", .{ o.text(received_text), o.text(total_text) }) catch "Downloading…");
}
pub fn downloadsProgressChanged() void {
    for (windows.items) |w| {
        if (w.closed or w.native_page == null) continue;
        if (w.selected()) |tab| if (tab.kind == .downloads) w.updateDownloadProgress() catch |e| report(e);
    }
}
pub fn downloadsChanged() void {
    refreshNative(.downloads);
}
pub fn blockerChanged() void {
    if (blocker) |*b| for (windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| if (tab.kind == .web and tab.web != null) {
            b.apply(send(send(tab.web, "configuration", Id, .{}), "userContentController", Id, .{}));
        };
    };
    notifyInternal(.settings, null);
}
// macOS 27 provides the public geolocation permission delegate. The location
// provider bridge remains separate and is still required for WebKit delivery.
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
            origami_permission(handler, 2);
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
        origami_permission(handler, 2);
        return;
    };
    // Leave notifications and permission types Origami does not manage to WebKit.
    const kind = policies.permissionKind(o.text(name)) orelse {
        origami_permission(handler, 0);
        return;
    };
    const decision = policies.queryDecision(found.window.store.db, &.{kind}, policies.originURL(origin)) catch .block;
    origami_permission(handler, permissionValue(decision));
}
fn requestPermission(web: Id, origin: Id, kinds: []const policies.Kind, message: []const u8, handler: Id) void {
    const found = forWeb(web) orelse {
        origami_permission(handler, 2);
        return;
    };
    const url = policies.originURL(origin);
    const decision = policies.queryDecision(found.window.store.db, kinds, url) catch {
        origami_permission(handler, 2);
        return;
    };
    if (decision != .ask) {
        origami_permission(handler, permissionValue(decision));
        return;
    }
    if (!mayAsk(found.window, found.tab)) {
        origami_permission(handler, 2);
        return;
    }
    found.window.showDialog(found.tab, str(message), null, handler, a.origin(url), .permission);
    found.window.dialog.?.permission_kinds = kinds;
}
fn savePermission(w: *Window, d: Dialog, decision: policies.Decision) void {
    var changed = false;
    for (d.permission_kinds) |kind| {
        const old = policies.get(w.store.db, kind, o.text(d.origin)) catch .block;
        if (old == .ask) {
            policies.set(w.store.db, kind, o.text(d.origin), decision) catch |e| {
                report(e);
                continue;
            };
            changed = true;
        }
    }
    if (changed) notifyInternal(.settings, w.store.db);
}
pub fn blockPermissionDialog(w: *Window) void {
    if (w.dialog) |d| {
        savePermission(w, d, .block);
        w.finishDialog(false);
    }
}
pub fn defaultBrowserChanged(error_message: Id) callconv(.c) void {
    o.release(default_browser_error);
    default_browser_error = o.retain(error_message);
    notifyInternal(.settings, null);
}
pub fn openProfile() !void {
    const path = profileDirectory();
    if (!send(send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{}), "openURL:", bool, .{send(o.cls("NSURL"), "fileURLWithPath:", Id, .{path})})) return error.NotAvailable;
}
fn acceptAppLink(w: *Window, tab: *Tab, link: AppLink, origin: Id) void {
    const app = link.app();
    const chosen_default = if (link.picker) |picker| (picker.selection() orelse 0) == 0 else true;
    if (link.always) |box| if (box.checked() and origin != null) {
        // Following the default lets a later change of default app apply here too.
        const bundle = if (chosen_default) null else app_links.identifier(app);
        if (chosen_default or bundle != null) {
            app_links.remember(w.store.db, o.text(origin), o.text(link.scheme), if (bundle != null) o.text(bundle) else null) catch |e| report(e);
            notifyInternal(.settings, w.store.db);
        }
    };
    if (link.make_default) |box| if (box.checked()) app_links.setDefault(app, link.scheme);
    openApp(tab, link.url, app);
}
pub fn openApp(tab: *Tab, url: Id, app: Id) void {
    // The tab can close before the app launches; resolve it again on failure.
    const context = send(o.cls("NSArray"), "arrayWithObjects:count:", Id, .{ &[_]Id{ tab.id, app_links.name(app) }, @as(usize, 2) });
    app_links.open(url, app, o.retain(context), appOpened);
}
fn appOpened(context: ?*anyopaque, failure: Id) callconv(.c) void {
    const details: Id = @ptrCast(context);
    defer o.release(details);
    if (failure == null) return;
    const tab_id = send(details, "objectAtIndex:", Id, .{@as(usize, 0)});
    for (windows.items) |w| if (!w.closed) for (w.tabs.items) |tab| if (eq(tab.id, tab_id)) {
        if (w.selected() != tab or w.dialog != null) return;
        var title: [256]u8 = undefined;
        w.showNotice(tab, std.fmt.bufPrint(&title, "Couldn\u{2019}t Open {s}", .{o.text(send(details, "objectAtIndex:", Id, .{@as(usize, 1)}))}) catch "Couldn\u{2019}t Open App", o.text(failure));
        return;
    };
}
/// Whether a tab's page may put a message, a prompt or a file panel before the
/// user. Each covers the window, so only the page the user is looking at may:
/// one from another tab would appear over this one. A view that has shown
/// nothing yet may not either. It can say where it is going, and the empty
/// document in it belongs to the page that opened it.
fn mayAsk(w: *Window, tab: *Tab) bool {
    return w.selected() == tab and !tab.awaitsPage();
}
/// Who a page's message or prompt is from: the site of the frame that asked.
/// The tab's address does not say. It is the address of the page, which can
/// embed another site's frame, and it can be where the tab is going. A frame
/// of no website, such as a file, is named by its own address.
fn asker(web: Id, frame: Id) Id {
    const origin = a.origin(policies.originURL(send(frame, "securityOrigin", Id, .{})));
    const address = a.absolute(send(send(frame, "request", Id, .{}), "URL", Id, .{}));
    const source = origin orelse str(if (address.len > 0) address else "about:blank");
    if (frame == null or send(frame, "isMainFrame", bool, .{})) return source;
    if (origin != null and eq(origin, a.origin(send(web, "_committedURL", Id, .{})))) return source;
    return send(str("Embedded page at "), "stringByAppendingString:", Id, .{source});
}
fn alert(_: Id, _: o.Sel, web: Id, message: Id, frame: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        origami_alert_done(handler);
        return;
    };
    if (!mayAsk(found.window, found.tab)) return origami_alert_done(handler);
    found.window.showDialog(found.tab, message, null, handler, asker(web, frame), .alert);
}
fn confirm(_: Id, _: o.Sel, web: Id, message: Id, frame: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        origami_confirm_done(handler, false);
        return;
    };
    if (!mayAsk(found.window, found.tab)) return origami_confirm_done(handler, false);
    found.window.showDialog(found.tab, message, null, handler, asker(web, frame), .confirm);
}
fn prompt(_: Id, _: o.Sel, web: Id, message: Id, default_text: Id, frame: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        origami_prompt_done(handler, null);
        return;
    };
    if (!mayAsk(found.window, found.tab)) return origami_prompt_done(handler, null);
    found.window.showDialog(found.tab, message, default_text, handler, asker(web, frame), .prompt);
}
fn openPanel(_: Id, _: o.Sel, web: Id, parameters: Id, _: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        origami_open_panel_done(handler, null);
        return;
    };
    const w = found.window;
    if (!mayAsk(w, found.tab) or w.overlay != null) {
        origami_open_panel_done(handler, null);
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
    const session = origami_open_panel_create(panel, handler, w, filePanelFinished);
    w.file_panel = .{ .tab = found.tab, .session = session };
    origami_open_panel_begin(session, w.native);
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
pub fn activityClock() activity.Clock {
    return .{ .wall = model.now(), .monotonic = send(send(o.cls("NSProcessInfo"), "processInfo", Id, .{}), "systemUptime", f64, .{}) };
}
fn activityTarget(w: *Window) ?activity.Target {
    if (w.closed) return null;
    const tab = w.selected() orelse return null;
    return .{ .db = w.store.db, .visit = tab.visit orelse return null, .window = @intFromPtr(w) };
}
fn foregroundActivity() ?activity.Target {
    if (terminating or activity_suspended != 0 or !send(application, "isActive", bool, .{})) return null;
    // active() deliberately falls back to another window for commands; attention
    // must never use that fallback when an inspector/panel/another app has focus.
    const native = send(application, "keyWindow", Id, .{});
    const w = forNative(native) orelse fullscreen: {
        for (windows.items) |candidate| {
            if (candidate.closed) continue;
            if (candidate.selected()) |tab| if (webFullscreen(tab.web) and send(tab.web, "window", Id, .{}) == native) break :fullscreen candidate;
        }
        return null;
    };
    if (!send(native, "isVisible", bool, .{}) or send(native, "isMiniaturized", bool, .{})) return null;
    if (send(native, "occlusionState", usize, .{}) & 2 == 0) return null;
    return activityTarget(w);
}
pub fn reconcileActivity(reason: activity.Reason, input: bool) void {
    if (activity_tracker) |*tracker| tracker.update(foregroundActivity(), reason, activityClock(), input and activity_suspended == 0) catch |e| report(e);
}
fn endTabActivity(w: *Window, tab: *Tab, reason: activity.Reason) void {
    if (activity_tracker) |*tracker| if (tracker.active) |target| {
        if (target.db.handle == w.store.db.handle and target.visit == tab.visit) {
            tracker.expire(activityClock()) catch |e| report(e);
            tracker.transition(null, reason, activityClock()) catch |e| report(e);
            // A closing private profile is about to release its connection.
            tracker.active = null;
        }
    };
}
const NativeActivity = enum(c_uint) { state, input, activated, deactivated, sleep, wake, screens_sleep, screens_wake, session_out, session_in };
pub fn activityChanged(code: c_uint) callconv(.c) void {
    const event: NativeActivity = @fromBackingInt(@intCast(code));
    switch (event) {
        .sleep, .screens_sleep, .session_out => {
            activity_needs_input = true;
            activity_suspended |= @as(u8, 1) << @as(u3, if (event == .sleep) 0 else if (event == .screens_sleep) 1 else 2);
            if (activity_tracker) |*tracker| tracker.pause(if (event == .session_out) .session_inactive else .sleep, activityClock()) catch |e| report(e);
        },
        .wake, .screens_wake, .session_in => {
            activity_suspended &= ~(@as(u8, 1) << @as(u3, if (event == .wake) 0 else if (event == .screens_wake) 1 else 2));
            reconcileActivity(.window_switch, false);
        },
        .deactivated => {
            if (activity_tracker) |*tracker| tracker.update(null, .app_background, activityClock(), false) catch |e| report(e);
        },
        .activated => reconcileActivity(.window_switch, !activity_needs_input),
        .input => {
            if (activity_suspended == 0) activity_needs_input = false;
            reconcileActivity(.window_switch, true);
        },
        .state => reconcileActivity(if (send(application, "isActive", bool, .{})) .window_switch else .app_background, false),
    }
}
pub fn startActivity() void {
    if (activity_tracker != null) return;
    activity_session = o.retain(model.uuid());
    activity_tracker = .{ .session = o.text(activity_session), .last_input = activityClock() };
    activity_observer = origami_activity_start(activityChanged);
}
pub fn stopActivity() void {
    origami_activity_stop(activity_observer);
    activity_observer = null;
    activity_tracker = null;
    activity_suspended = 0;
    activity_needs_input = false;
    o.release(activity_session);
    activity_session = null;
}
fn extensionFocusChanged(_: Id, _: o.Sel, _: Id) callconv(.c) void {
    syncExtensions();
}
fn activated(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    syncExtensions();
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    w.attach() catch |e| report(e);
}
fn fullScreenEntering(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    w.full_screen = true;
    w.layout();
}
fn fullScreenLeft(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    w.full_screen = false;
    w.layout();
}
fn backingChanged(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    w.layout();
}
// The content view already laid out its children in rootResize. A move on
// the same display only changes the frame saved for session restore.
fn saveWindowFrame(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    w.store.db.execute("UPDATE windows SET frame=? WHERE id=?", &.{ value(NSStringFromRect(send(w.native, "frame", o.Rect, .{}))), value(w.store.window) }) catch |e| report(e);
}
fn closing(_: Id, _: o.Sel, notification: Id) callconv(.c) void {
    const w = forNative(send(notification, "object", Id, .{})) orelse return;
    closeWindow(w);
}
pub fn closeWindow(w: *Window) void {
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
    if (w.palette_ui) |*palette_ui| palette_ui.deinit();
    w.palette_ui = null;
    for (w.tabs.items) |tab| endTabActivity(w, tab, if (terminating) .quit else .close);
    w.closed = true;
    syncExtensions();
    for (w.tabs.items) |tab| tab.deinit();
    w.tabs.clearRetainingCapacity();
    w.trail_tree.deinit(alloc);
    w.trail_tree = .{};
    o.release(w.drag_trail);
    w.drag_trail = null;
    if (w.popup_header) |*header| {
        header.root.remove();
        header.deinit();
    }
    w.popup_header = null;
    if (w.popup_mark) |marked| marked.root.remove();
    w.popup_mark = null;
    if (!terminating) {
        const saved = w.store.snapshotWindow() catch |e| blk: {
            report(e);
            break :blk false;
        };
        if (!saved) w.store.db.execute("DELETE FROM windows WHERE id=?", &.{value(w.store.window)}) catch |e| report(e);
    } else if (w.mode == .private) w.store.db.execute("DELETE FROM windows WHERE id=?", &.{value(w.store.window)}) catch |e| report(e);
    w.clearDialogUi();
    w.clearNativePage();
    native_ui.clear(w.content);
    w.releaseStorage();
}
fn shouldTerminate(_: Id, _: o.Sel, _: Id) callconv(.c) usize {
    if (activity_tracker) |*tracker| tracker.pause(.quit, activityClock()) catch |e| report(e);
    stopActivity();
    terminating = true;
    stopExtensions();
    agent.stop();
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
        const url = a.loopback(send(urls, "objectAtIndex:", Id, .{i}));
        pending_urls.append(alloc, url) catch |e| {
            report(e);
            continue;
        };
        _ = o.retain(url);
    }
    if (ready) deliverURLs() catch |e| report(e);
}
pub fn deliverURLs() !void {
    if (pending_urls.items.len == 0) return;
    const source = active() orelse try makeWindow(null, null);
    // OS-delivered URLs are external opens, not tab commands from the popup.
    const w = if (source.popup) try source.childWindow(null, false) else source;
    while (pending_urls.items.len > 0) {
        _ = try w.store.add(.web, pending_urls.items[0], true);
        o.release(pending_urls.orderedRemove(0));
    }
    w.dismissPalette();
    try w.sync();
    presentWindow(w.native);
}
fn profileDirectory() Id {
    return if (getenv("ORIGAMI_PROFILE_DIRECTORY")) |path| str(std.mem.span(path)) else send(str("~/Library/Application Support/Origami"), "stringByExpandingTildeInPath", Id, .{});
}
fn started(_: Id, _: o.Sel, _: Id) callconv(.c) void {
    start() catch |e| {
        report(e);
        const panel = startupAlert(e);
        defer o.release(panel);
        send(application, "activateIgnoringOtherApps:", void, .{true});
        _ = send(panel, "runModal", isize, .{});
        send(application, "terminate:", void, .{@as(Id, null)});
    };
}
pub fn startupAlert(err: anyerror) Id {
    const reason = switch (err) {
        error.NewerProfileVersion => "This profile was last used by a newer version of Origami. Update Origami to open it.",
        error.ProfileDirectory => "The profile folder could not be created. Check that its location exists and that you can write to it.",
        error.SQLiteOpen, error.SQLite, error.InvalidProfileReferences => "The profile database could not be opened or upgraded.",
        else => "An unexpected problem stopped Origami from starting.",
    };
    const sqlite = if (database) |db| (if (err == error.SQLite) db.message() else "") else "";
    var buf: [4096]u8 = undefined;
    const detail = std.fmt.bufPrint(&buf, "{s}{s}{s}{s}\n\nProfile folder: {s}\n\nError: {s}", .{ reason, if (sqlite.len > 0) " SQLite reported: “" else "", sqlite, if (sqlite.len > 0) "”." else "", o.text(profileDirectory()), @errorName(err) }) catch reason;
    const panel = o.new("NSAlert");
    send(panel, "setAlertStyle:", void, .{@as(usize, 2)}); // Critical
    send(panel, "setMessageText:", void, .{str("Origami could not start")});
    send(panel, "setInformativeText:", void, .{str(detail)});
    _ = send(panel, "addButtonWithTitle:", Id, .{str("Quit")});
    return panel;
}
pub fn restoreWindows(db: sql.Database) !void {
    const rows = try db.query("SELECT id FROM windows ORDER BY position", &.{});
    defer rows.deinit();
    while (try rows.next()) {
        // One unrestorable saved window must not keep the others from opening.
        _ = makeWindow(str(rows.text(0)), null) catch |e| report(e);
    }
    if (active() == null) _ = try makeWindow(null, null);
}
fn start() !void {
    const directory = profileDirectory();
    const manager = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    var error_: Id = null;
    const permissions = send(o.cls("NSNumber"), "numberWithUnsignedLongLong:", Id, .{@as(u64, 0o700)});
    const attributes = send(o.cls("NSDictionary"), "dictionaryWithObject:forKey:", Id, .{ permissions, str("NSFilePosixPermissions") });
    if (!send(manager, "createDirectoryAtPath:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, attributes, &error_ })) return error.ProfileDirectory;
    const path = send(directory, "stringByAppendingPathComponent:", Id, .{str("Origami.sqlite")});
    const z = std.mem.span(send(path, "UTF8String", [*:0]const u8, .{}));
    database = try sql.Database.open(z);
    loadLook();
    const workspace = send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{});
    send(send(workspace, "notificationCenter", Id, .{}), "addObserver:selector:name:object:", void, .{ delegate, o.sel("displayOptionsChanged:"), NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification, @as(Id, null) });
    agentChanged();
    const profile_url = send(o.cls("NSURL"), "fileURLWithPath:isDirectory:", Id, .{ directory, true });
    extension_manager = origami_extensions_create(profile_url, send(o.cls("WKWebsiteDataStore"), "defaultDataStore", Id, .{}), extensionsChanged, extensionNavigate);
    if (extension_manager == null) return error.ExtensionRuntimeUnavailable;
    startActivity();
    menus.installMenu();
    const db = database.?;
    blocker = .{ .db = db, .changed = blockerChanged };
    try blocker.?.restore();
    download_manager = .{ .db = db, .delegate = delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    try download_manager.?.restore();
    try restoreWindows(db);
    const active_id = try db.setting("active_window");
    for (windows.items) |w| if (eq(w.store.window, active_id)) {
        presentWindow(w.native);
    };
    const arguments = send(send(o.cls("NSProcessInfo"), "processInfo", Id, .{}), "arguments", Id, .{});
    for (1..send(arguments, "count", usize, .{})) |i| {
        const text = o.text(send(arguments, "objectAtIndex:", Id, .{i}));
        if (std.mem.startsWith(u8, text, "-")) continue;
        if (omnibox.interpretWithEngine(text, searchEngine())) |destination| {
            try pending_urls.append(alloc, destination.url);
            _ = o.retain(destination.url);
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
    const view = o.cls("OrigamiView");
    const root = o.objc_allocateClassPair(view, "OrigamiRoot", 0);
    o.method(root, "cornerConfiguration", &rootCornerConfiguration, "@@:");
    o.method(root, "viewDidChangeEffectiveCornerRadii", &rootCornersChanged, "v@:");
    o.method(root, "resizeSubviewsWithOldSize:", &rootResize, "v@:{CGSize=dd}");
    o.objc_registerClassPair(root);
    const overlay = o.objc_allocateClassPair(view, "OrigamiOverlay", 0);
    o.method(overlay, "mouseDown:", &overlayDown, "v@:@");
    o.objc_registerClassPair(overlay);
    const window = o.objc_allocateClassPair(o.cls("NSWindow"), "OrigamiWindow", 0);
    o.method(window, "sendEvent:", &windowEvent, "v@:@");
    o.method(window, "performKeyEquivalent:", &keyEquivalent, "B@:@");
    o.method(window, "keyDown:", &windowKeyDown, "v@:@");
    o.method(window, "makeFirstResponder:", &windowMakeFirstResponder, "B@:@");
    o.method(window, "goBack:", &windowBack, "v@:@");
    o.method(window, "goForward:", &windowForward, "v@:@");
    o.method(window, "swipeWithEvent:", &swipe, "v@:@");
    o.objc_registerClassPair(window);
    const web = o.objc_allocateClassPair(o.cls("WKWebView"), "OrigamiWebView", 0);
    o.objc_registerClassPair(web);
    const d = o.objc_allocateClassPair(o.cls("NSObject"), "OrigamiDelegate", 0);
    o.method(d, "displayOptionsChanged:", &displayOptionsChanged, "v@:@");
    o.method(d, "windowDidBecomeKey:", &activated, "v@:@");
    o.method(d, "windowDidResignKey:", &extensionFocusChanged, "v@:@");
    o.method(d, "menuNeedsUpdate:", &menus.menuNeedsUpdate, "v@:@");
    o.method(d, "toggleVerticalTabs:", &menus.toggleVerticalTabs, "v@:@");
    o.method(d, "toggleTrails:", &menus.toggleTrails, "v@:@");
    o.method(d, "toggleSidebarControl:", &menus.toggleSidebarControl, "v@:@");
    o.method(d, "tabBarExtensions:", &menus.tabBarExtensions, "v@:@");
    o.method(d, "_webView:renderingProgressDidChange:", &navigation.renderingProgress, "v@:@Q");
    o.method(d, "webView:didCommitNavigation:", &navigation.didCommit, "v@:@@");
    o.method(d, "webView:didFailProvisionalNavigation:withError:", &navigation.didFailNavigation, "v@:@@@");
    o.method(d, "webView:didFailNavigation:withError:", &navigation.didFailNavigation, "v@:@@@");
    o.method(d, "_webView:navigation:didSameDocumentNavigation:", &navigation.sameDocument, "v@:@@q");
    o.method(d, "application:openURLs:", &openURLs, "v@:@@");
    o.method(d, "_webView:getContextMenuFromProposedMenu:forElement:userInfo:completionHandler:", &menus.contextMenu, "v@:@@@@@?");
    o.method(d, "_webView:contextMenuDidCreateDownload:", &contextMenuDownload, "v@:@@");
    o.method(d, "_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:", &saveWebData, "v@:@@@@@");
    o.method(d, "_webView:dragDestinationActionMaskForDraggingInfo:", &webDragActions, "Q@:@@");
    o.method(d, "webViewDidClose:", &navigation.webClosed, "v@:@");
    o.method(d, "webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:", &locationRequest, "v@:@@@@?");
    o.method(d, "_webView:queryPermission:forOrigin:completionHandler:", &queryPermission, "v@:@@@@?");
    o.method(d, "selectMenuTab:", &menus.selectMenuTab, "v@:@");
    o.method(d, "selectMenuWindow:", &menus.selectMenuWindow, "v@:@");
    o.method(d, "openLinkTab:", &menus.openLinkTab, "v@:@");
    o.method(d, "openLinkWindow:", &menus.openLinkWindow, "v@:@");
    o.method(d, "presentWindowAfterTracking:", &presentWindowAfterTracking, "v@:@");
    o.method(d, "copyMediaURL:", &menus.copyMediaURL, "v@:@");
    o.method(d, "inspector:openURLExternally:", &inspectorOpenURL, "v@:@@");
    o.method(d, "contextBack:", &menus.contextBack, "v@:@");
    o.method(d, "contextForward:", &menus.contextForward, "v@:@");
    o.method(d, "validateMenuItem:", &menus.validateMenuItem, "B@:@");
    inline for (.{
        .{ "popupNoticeExpired:", &navigation.popupNoticeExpired, "v@:@" },
        .{ "applicationDidFinishLaunching:", &started, "v@:@" },
        .{ "applicationShouldTerminate:", &shouldTerminate, "Q@:@" },
        .{ "applicationShouldHandleReopen:hasVisibleWindows:", &reopened, "B@:@B" },
        .{ "action:", &actionCallback, "v@:@" },
        .{ "closeTabItem:", &closeItem, "v@:@" },
        .{ "closeOthersItem:", &closeOthersItem, "v@:@" },
        .{ "copyTabItem:", &copyItem, "v@:@" },
        .{ "moveTabItem:", &moveItem, "v@:@" },
        .{ "windowDidChangeBackingProperties:", &backingChanged, "v@:@" },
        .{ "windowWillEnterFullScreen:", &fullScreenEntering, "v@:@" },
        .{ "windowDidFailToEnterFullScreen:", &fullScreenLeft, "v@:@" },
        .{ "windowDidExitFullScreen:", &fullScreenLeft, "v@:@" },
        .{ "windowDidResize:", &saveWindowFrame, "v@:@" },
        .{ "windowDidMove:", &saveWindowFrame, "v@:@" },
        .{ "windowWillClose:", &closing, "v@:@" },
        .{ "attachmentExpired:", &attachmentExpired, "v@:@" },
        .{ "webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:", &mediaRequest, "v@:@@@Q@?" },
        .{ "webView:decidePolicyForNavigationResponse:decisionHandler:", &navigation.responsePolicy, "v@:@@@?" },
        .{ "webView:navigationAction:didBecomeDownload:", &becameDownload, "v@:@@@" },
        .{ "webView:navigationResponse:didBecomeDownload:", &becameDownload, "v@:@@@" },
        .{ "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:", &downloadDestination, "v@:@@@@?" },
        .{ "downloadDidFinish:", &downloadFinished, "v@:@" },
        .{ "download:didFailWithError:resumeData:", &downloadFailed, "v@:@@@" },
        .{ "webView:didStartProvisionalNavigation:", &navigation.didStart, "v@:@@" },
        .{ "webView:didFinishNavigation:", &navigation.didFinish, "v@:@@" },
        .{ "webView:decidePolicyForNavigationAction:decisionHandler:", &navigation.decidePolicy, "v@:@@@?" },
        .{ "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:", &navigation.createWeb, "@@:@@@@" },
        .{ "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:", &alert, "v@:@@@@?" },
        .{ "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:", &confirm, "v@:@@@@?" },
        .{ "webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:", &prompt, "v@:@@@@@?" },
        .{ "webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:", &openPanel, "v@:@@@@@?" },
    }) |entry| o.method(d, entry[0], entry[1], entry[2]);
    o.objc_registerClassPair(d);
}
pub fn run() void {
    register();
    application = send(o.cls("NSApplication"), "sharedApplication", Id, .{});
    delegate = o.new("OrigamiDelegate");
    defer o.release(delegate);
    send(application, "setDelegate:", void, .{delegate});
    _ = send(application, "setActivationPolicy:", bool, .{@as(isize, 0)});
    send(application, "run", void, .{});
}
