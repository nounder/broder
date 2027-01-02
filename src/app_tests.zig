//! Integration tests for app.zig that drive real hidden AppKit windows.
const app = @import("app.zig");
const internal_requests = @import("internal_requests.zig");
const navigation = @import("navigation.zig");
const menus = @import("menus.zig");
const std = @import("std");
const o = @import("objc.zig");
const native_ui = @import("ui_native.zig");
const ui = @import("ui.zig");
const tab_cell = @import("tab_cell.zig");
const tab_colors = @import("tab_colors.zig");
const page_contents = @import("page_contents.zig");
const tab_strip = @import("tab_strip.zig");
const tab_trails = @import("tab_trails.zig");
const tab_motion = @import("tab_animation.zig");
const favicons = @import("favicons.zig");
const web_host = @import("web_host.zig");
const gpu_process = @import("gpu_process.zig");
const window_features = @import("window_features.zig");
const agent = @import("agent.zig");
const j = @import("internal_json.zig");
const a = @import("address.zig");
const omnibox = @import("omnibox/input.zig");
const model = @import("store.zig");
const sql = @import("database.zig");
const policies = @import("policies.zig");
const adblock = @import("adblock.zig");
const web_inspector = @import("web_inspector.zig");
const Id = o.Id;
const send = o.send;
const str = o.string;
const alloc = std.heap.c_allocator;
const Action = app.Action;
const Tab = app.Tab;
const Dialog = app.Dialog;
const Window = app.Window;
const command = app.command;
const shift = app.shift;
const option = app.option;
const control = app.control;
const content_top = app.content_top;
const loadLook = app.loadLook;
const v = app.v;
const stopExtensions = app.stopExtensions;
const extensionsChanged = app.extensionsChanged;
const extensionNavigate = app.extensionNavigate;
const performExtensionNavigation = app.performExtensionNavigation;
const settingsSnapshot = internal_requests.settingsSnapshot;
const highRefreshRate = app.highRefreshRate;
const patchSettings = internal_requests.patchSettings;
const eq = app.eq;
const eqText = app.eqText;
const value = app.value;
const active = app.active;
const forWeb = app.forWeb;
const collectWebViews = app.collectWebViews;
const load = app.load;
const makeWindow = app.makeWindow;
const hiddenTests = app.hiddenTests;
const makeWindowWithInitial = app.makeWindowWithInitial;
const makeWindowMode = app.makeWindowMode;
const makeWindowConfigured = app.makeWindowConfigured;
const perform = app.perform;
const menuItem = menus.menuItem;
const documentFilesChosen = app.documentFilesChosen;
const selectMenuTab = menus.selectMenuTab;
const selectMenuWindow = menus.selectMenuWindow;
const menuNeedsUpdate = menus.menuNeedsUpdate;
const toggleVerticalTabs = menus.toggleVerticalTabs;
const openLinkTab = menus.openLinkTab;
const validateMenuItem = menus.validateMenuItem;
const installMenu = menus.installMenu;
const tabForDrag = app.tabForDrag;
const origami_tab_drag_accept = app.origami_tab_drag_accept;
const origami_tab_drag_hover = app.origami_tab_drag_hover;
const origami_tab_drag_exit = app.origami_tab_drag_exit;
const origami_tab_drag_drop = app.origami_tab_drag_drop;
const origami_tab_drag_begin = app.origami_tab_drag_begin;
const origami_tab_drag_source_end = app.origami_tab_drag_source_end;
const actionCallback = app.actionCallback;
const openBlockedPopupClicked = app.openBlockedPopupClicked;
const openBlockedPopup = app.openBlockedPopup;
const closeItem = app.closeItem;
const moveTab = app.moveTab;
const moveTabTo = app.moveTabTo;
const textCommand = app.textCommand;
const didStart = navigation.didStart;
const becameDownload = app.becameDownload;
const downloadFinished = app.downloadFinished;
const downloadBytes = app.downloadBytes;
const downloadsProgressChanged = app.downloadsProgressChanged;
const downloadsChanged = app.downloadsChanged;
const blockerChanged = app.blockerChanged;
const didFailNavigation = navigation.didFailNavigation;
const didFinish = navigation.didFinish;
const requestFavicon = navigation.requestFavicon;
const updateMetadata = navigation.updateMetadata;
const createWeb = navigation.createWeb;
const activityClock = app.activityClock;
const activityChanged = app.activityChanged;
const startActivity = app.startActivity;
const stopActivity = app.stopActivity;
const closeWindow = app.closeWindow;
const deliverURLs = app.deliverURLs;
const register = app.register;
const origami_extensions_create = app.origami_extensions_create;
const origami_extensions_controller = app.origami_extensions_controller;
const origami_web_zoom_cancel = app.origami_web_zoom_cancel;
const origami_web_zoom_is_pinching = app.origami_web_zoom_is_pinching;
const getenv = app.getenv;
const NSRectFromString = app.NSRectFromString;
const origami_evaluate = app.origami_evaluate;

fn prepareTestApplication() !void {
    if (o.objc_getClass("OrigamiDelegate") == null) register();
    app.application = send(o.cls("NSApplication"), "sharedApplication", Id, .{});
    origami_test_prepare(o.cls("OrigamiWindow"), hiddenTests());
    app.delegate = o.new("OrigamiDelegate");
    app.website_data = o.retain(send(o.cls("WKWebsiteDataStore"), "nonPersistentDataStore", Id, .{}));
    installMenu();
    app.database = try sql.Database.open(":memory:");
    loadLook();
}
fn finishTestApplication() void {
    stopActivity();
    stopExtensions();
    send(o.cls("NSObject"), "cancelPreviousPerformRequestsWithTarget:", void, .{app.delegate});
    app.icon_cache.deinit();
    app.terminating = true;
    for (app.windows.items) |w| closeWindow(w);
    for (app.windows.items) |w| {
        w.ui_scope.cancel();
        if (w.palette_ui) |*palette_ui| palette_ui.deinit();
        w.palette_ui = null;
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
    app.windows.deinit(alloc);
    app.windows = .empty;
    app.terminating = false;
    o.release(app.website_data);
    app.website_data = null;
    app.database.?.deinit();
    app.database = null;
    send(app.application, "setMainMenu:", void, .{@as(Id, null)});
    o.release(app.delegate);
    app.delegate = null;
}

test "AppKit window palette and live WebKit tab identity" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    try std.testing.expect(origami_test_desktop_isolated());
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    try std.testing.expect(w.input != null);
    try std.testing.expect(send(w.native, "isOpaque", bool, .{}));
    try std.testing.expectEqual(@as(f64, 750), native_ui.bounds(w.surface).size.width);
    try std.testing.expect(w.palette_embedded and w.overlay == null);
    try std.testing.expect(w.selected().?.web == null and w.selected().?.observation == null);
    // The caret fixture supplies its own address without starting navigation.
    w.ensureWebView(w.selected().?);
    const original = w.selected().?.web;
    w.dismissPalette();
    try testLongPaletteAddress(w);
    try w.presentPalette(false);
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    ui.native.textField(w.input).setText("example.test");
    try w.search();
    try std.testing.expect(eqText(w.results.items[0].action, "navigate"));
    try std.testing.expectEqualStrings("Open", w.palette_ui.?.primaryTitle());
    // Row identities and the active field editor survive live filtering.
    const palette_input = w.input;
    const editor = send(w.input, "currentEditor", Id, .{});
    try std.testing.expect(editor != null);
    const host_view = w.palette_ui.?.view();
    const node_count = w.palette_ui.?.host.runtime.next_id;
    ui.native.textField(w.input).setText("no-such-result");
    try w.search();
    try std.testing.expect(w.input == palette_input and w.palette_ui.?.view() == host_view);
    try std.testing.expectEqual(node_count, w.palette_ui.?.host.runtime.next_id);
    try std.testing.expect(send(w.input, "currentEditor", Id, .{}) == editor);
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
    ui.native.textField(w.input).selectAll();
    try std.testing.expect(origami_test_key(w.native, "x", 0, 7));
    try std.testing.expectEqualStrings("x", ui.native.textField(w.input).text());
    // Text editing must notify the real delegate and filter without calling search here.
    // Searching follows matching commands and precedes tabs and history.
    var leading_commands: usize = 0;
    while (w.results.items[leading_commands].address == null and w.results.items[leading_commands].tab == null) leading_commands += 1;
    try std.testing.expectEqualStrings("Search for “x”", o.text(w.results.items[leading_commands].title));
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
        try std.testing.expectEqualStrings(c[2], w.palette_ui.?.primaryTitle());
        try std.testing.expectEqual(@as(usize, 0), w.selection);
        try std.testing.expectEqualStrings(a.absolute(omnibox.resolve(c[0])), o.text(w.results.items[0].address));
    }
    // An unknown TLD searches by default and keeps the address as the next row.
    ui.native.textField(w.input).selectAll();
    try testTypeText(w, "Io.Writer.Allocating");
    try std.testing.expectEqualStrings("Search for “Io.Writer.Allocating”", o.text(w.results.items[0].title));
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
    try std.testing.expectEqualStrings("Go to Io.Writer.Allocating", o.text(w.results.items[1].title));
    try std.testing.expectEqualStrings("https://Io.Writer.Allocating", o.text(w.results.items[1].address));
    const icon_bytes = @embedFile("fixtures/favicon.png");
    origami_test_icons_start(send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ icon_bytes.ptr, icon_bytes.len }));
    defer origami_test_icons_stop();
    app.icon_cache.fetch = origami_test_icon_fetch;
    defer {
        app.icon_cache.fetch = (favicons.Cache{}).fetch;
    }
    // Use local HTML so this test never depends on DNS or a network service.
    ui.native.textField(w.input).setText("about:blank");
    try w.search();
    w.palette_ui.?.triggerBackground();
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expect(w.input == null and w.selected().?.web == original);
    try w.store.close(w.tabs.items[1].id);
    try w.sync();
    try perform(w, .new_tab);
    ui.native.textField(w.input).setText("about:blank");
    try w.search();
    w.palette_ui.?.triggerPrimary();
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    const moved = w.selected().?;
    _ = send(moved.web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Zig integration fixture</title><link rel=icon href=/missing.png><h1 id='fixture'>Native WebKit</h1>"), a.url("https://origami.test/fixture") });
    const deadline = model.now() + 8;
    while (!eqText(send(moved.web, "title", Id, .{}), "Zig integration fixture") and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Zig integration fixture", o.text(send(moved.web, "title", Id, .{})));
    var evaluation = Evaluation{};
    origami_evaluate(moved.web, str("document.getElementById('fixture').textContent"), &evaluation, evaluated);
    while (!evaluation.done and model.now() < deadline) pump();
    defer o.release(evaluation.result);
    try std.testing.expect(evaluation.done and !evaluation.failed);
    try std.testing.expectEqualStrings("Native WebKit", o.text(evaluation.result));
    const icon_deadline = model.now() + 8;
    while (moved.favicon == null and model.now() < icon_deadline) pump();
    try std.testing.expect(moved.favicon != null);
    try std.testing.expectEqual(@as(c_int, 2), origami_test_icon_requests()); // missing declared icon + root fallback
    const tab_button = moved.cell.?.button;
    const other_button = w.tabs.items[0].cell.?.button;
    const image = moved.favicon;
    requestFavicon(moved);
    const cache_deadline = model.now() + 2;
    while (moved.icon_candidates == null and model.now() < cache_deadline) pump();
    try std.testing.expectEqual(@as(c_int, 2), origami_test_icon_requests());
    try std.testing.expect(moved.favicon == image);
    try std.testing.expectEqual(tab_button, moved.cell.?.button);
    try std.testing.expectEqual(other_button, w.tabs.items[0].cell.?.button);
    const tracker = ui.native.id(moved.cell.?.root);
    if (hiddenTests()) {
        send(tracker, "updateTrackingAreas", void, .{});
        try std.testing.expect(!send(ui.native.id(moved.cell.?.contents.glyph), "isHidden", bool, .{}));
    }
    // A wide tab keeps its favicon while hovered and shows close at its
    // trailing edge; the title makes way for it.
    send(tracker, "mouseEntered:", void, .{@as(Id, null)});
    try std.testing.expect(!send(ui.native.id(moved.cell.?.contents.glyph), "isHidden", bool, .{}));
    try std.testing.expect(!send(ui.native.id(moved.cell.?.close), "isHidden", bool, .{}));
    const cell_frame = moved.cell.?.root.frame();
    const close_frame = moved.cell.?.close.view().frame();
    try std.testing.expect(close_frame.origin.x > cell_frame.size.width / 2);
    try std.testing.expect(close_frame.origin.x + close_frame.size.width <= cell_frame.size.width);
    const hovered_title = moved.cell.?.contents.title.view().frame();
    try std.testing.expect(hovered_title.origin.x + hovered_title.size.width <= close_frame.origin.x);
    send(tracker, "mouseExited:", void, .{@as(Id, null)});
    try std.testing.expect(!send(ui.native.id(moved.cell.?.contents.glyph), "isHidden", bool, .{}));
    try std.testing.expect(send(ui.native.id(moved.cell.?.close), "isHidden", bool, .{}));
    try std.testing.expect(moved.cell.?.contents.title.view().frame().size.width > hovered_title.size.width);
    // A click that comes without the pointer moving in first lands on what was
    // shown, the tab's title, not on the close button hovering would show there.
    const close_point = o.Point{ .x = cell_frame.origin.x + close_frame.origin.x + close_frame.size.width / 2, .y = cell_frame.origin.y + 15 };
    const shown = send(tracker, "hitTest:", Id, .{close_point});
    try std.testing.expect(shown == ui.native.id(moved.cell.?.button) or shown == ui.native.id(moved.cell.?.contents.title));
    try std.testing.expect(send(tracker, "hitTest:", Id, .{close_point}) == ui.native.id(moved.cell.?.close));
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
    // The favicon belongs to the tab body; a click at the trailing edge closes.
    const closing_frame = closing_cell.root.frame();
    send(ui.native.id(closing_cell.root), "mouseEntered:", void, .{@as(Id, null)});
    try std.testing.expect(!origami_test_click(ui.native.id(closing_cell.root), 18, 15, ui.native.id(closing_cell.close), 0));
    try std.testing.expect(!origami_test_click(ui.native.id(closing_cell.root), closing_frame.size.width - 14, 15, ui.native.id(closing_cell.button), 0));
    try std.testing.expect(origami_test_click(ui.native.id(closing_cell.root), closing_frame.size.width - 14, 15, ui.native.id(closing_cell.close), 0));
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    // A middle click closes the tab it was pressed and released on, selected or not.
    _ = try w.store.add(.web, null, false);
    try w.sync();
    const middle_tab = w.tabs.items[w.tabs.items.len - 1];
    try std.testing.expect(middle_tab != w.selected().?);
    const middle_root = ui.native.id(middle_tab.cell.?.root);
    const on_tab = send(middle_root, "convertPoint:toView:", o.Point, .{ o.Point{ .x = 40, .y = 15 }, @as(Id, null) });
    const on_page = send(w.content, "convertPoint:toView:", o.Point, .{ o.Point{ .x = 200, .y = 200 }, @as(Id, null) });
    try std.testing.expect(!w.middleMouse(true, on_page) and !w.middleMouse(false, on_page));
    try std.testing.expect(w.middleMouse(true, on_tab) and w.middleMouse(false, on_page));
    try std.testing.expect(!w.middleMouse(false, on_tab));
    try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
    try std.testing.expect(w.middleMouse(true, on_tab) and w.middleMouse(false, on_tab));
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expectEqual(tab_button, moved.cell.?.button);
    // Close a disposable third tab, preserving the live WebKit identity fixture.
    _ = try w.store.add(.web, a.url("about:blank"), true);
    try w.sync();
    try std.testing.expect(try testShortcut(w, "w", command, 13));
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expect(w.selected() == moved);
    try moveTab(w, 1);
    const other = app.windows.items[1];
    try std.testing.expect(other.selected() == moved);
    try std.testing.expectEqual(@as(usize, 1), other.tabs.items.len);
    try std.testing.expect(w.selected().?.web == original);
    try perform(w, .history);
    try std.testing.expect(w.native_page == null and w.web() != null);
    try perform(w, .settings);
    try std.testing.expect(w.selected().?.kind == .settings);
    try w.presentPalette(false);
    // Keyboard selection changes the action and URL-only hints in place.
    const modal_host_view = w.palette_ui.?.view();
    const modal_node_count = w.palette_ui.?.host.runtime.next_id;
    try std.testing.expectEqualStrings("Switch to Tab", w.palette_ui.?.primaryTitle());
    try std.testing.expect(!w.palette_ui.?.hasAddress());
    for (w.results.items) |result| {
        const is_tab = eqText(result.action, "tab");
        try std.testing.expectEqualStrings(if (is_tab) "Switch to Tab" else if (result.address == null) "Run Command" else "Open", w.palette_ui.?.primaryTitle());
        try std.testing.expectEqual(result.address != null, w.palette_ui.?.hasAddress());
        try std.testing.expect(origami_test_key(w.native, "\u{f701}", 0, 125));
        try std.testing.expectEqual(modal_host_view, w.palette_ui.?.view());
        try std.testing.expectEqual(modal_node_count, w.palette_ui.?.host.runtime.next_id);
    }
    try std.testing.expectEqual(@as(usize, 0), w.selection);
    w.palette_ui.?.resetScroll();
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    w.layout();
    try std.testing.expectEqual(@as(f64, 632), native_ui.bounds(w.surface).size.width);
    try std.testing.expectEqual(@as(f64, 408), native_ui.bounds(w.surface).size.height);
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 800 }});
    w.layout();
    send(w.native, "displayIfNeeded", void, .{});
    // Save the actual native view tree, not an HTML approximation.
    if (getenv("ORIGAMI_SNAPSHOT")) |path| {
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
    app.blocker = .{ .db = app.database.?, .changed = blockerChanged };
    defer {
        app.blocker.?.deinit();
        app.blocker = null;
    }
    const settings_web = w.web();
    const initial_settings = try testInternalRequest(settings_web, "settings.get", "{}");
    o.release(initial_settings);
    try testWaitScript(settings_web, "document.getElementById('settings')?.hidden === false");
    o.release(try testJavaScript(settings_web, "window.savedControl=document.getElementById('adblock-enabled');scrollTo(0,300);true"));
    const data = send(str("[{\"trigger\":{\"url-filter\":\"origami-fixture-ad\"},\"action\":{\"type\":\"block\"}}]"), "dataUsingEncoding:", Id, .{@as(usize, 4)});
    try app.blocker.?.install(data);
    const filter_deadline = model.now() + 8;
    while (app.blocker.?.updating and model.now() < filter_deadline) pump();
    try std.testing.expect(!app.blocker.?.updating and app.blocker.?.failure == null);
    const Cleanup = struct {
        extern "c" fn origami_remove_rules(Id) void;
    };
    defer Cleanup.origami_remove_rules(app.database.?.setting("adblock.identifier") catch null);
    try std.testing.expectEqualStrings("1", o.text(try app.database.?.setting("adblock.rule_count")));
    try testWaitScript(settings_web, "document.getElementById('adblock-summary').textContent.startsWith('1 rules · Updated ')");
    o.release(try testJavaScript(settings_web, "document.getElementById('adblock-enabled').click();true"));
    try testWaitScript(settings_web, "document.getElementById('adblock-enabled').disabled === false && document.getElementById('adblock-enabled').checked === false");
    try std.testing.expect(!app.blocker.?.enabled());
    try testWaitScript(settings_web, "window.savedControl === document.getElementById('adblock-enabled') && scrollY === 300");
    // WebKit fixes rendering cadence when it creates a view; new tabs below check it.
    try std.testing.expect(!highRefreshRate());
    o.release(try testJavaScript(settings_web, "document.getElementById('high-refresh-rate').click();true"));
    try testWaitScript(settings_web, "document.getElementById('high-refresh-rate').disabled === false && document.getElementById('high-refresh-rate').checked === true");
    try std.testing.expect(highRefreshRate());
    try std.testing.expect(w.web() == settings_web and w.native_page == null);
    // LaunchServices can deliver URL events both before and after startup.
    const count_before = w.tabs.items.len;
    const incoming = send(o.cls("NSArray"), "arrayWithObject:", Id, .{a.url("about:blank")});
    send(app.delegate, "application:openURLs:", void, .{ app.application, incoming });
    try std.testing.expectEqual(@as(usize, 1), app.pending_urls.items.len);
    try std.testing.expectEqual(count_before, w.tabs.items.len);
    app.ready = true;
    defer {
        app.ready = false;
        for (app.pending_urls.items) |url| o.release(url);
        app.pending_urls.deinit(alloc);
        app.pending_urls = .empty;
    }
    try deliverURLs();
    try std.testing.expectEqual(count_before + 1, w.tabs.items.len);
    try std.testing.expectEqualStrings("about:blank", o.text(w.selected().?.url));
    try std.testing.expect(!testPrefersNear60FPS(w.selected().?.web));
    try app.database.?.setSetting("display.highRefreshRate", null);
    send(app.delegate, "application:openURLs:", void, .{ app.application, incoming });
    try std.testing.expectEqual(count_before + 2, w.tabs.items.len);
    try std.testing.expect(testPrefersNear60FPS(w.selected().?.web));
    try testNewWindowPalette(w);
    try testWebMenus(w);
    try std.testing.expect(origami_test_desktop_isolated());
}

fn runIsolated(comptime body: fn () anyerror!void) !void {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    try body();
    try std.testing.expect(origami_test_desktop_isolated());
}

test "native start-page tabs embed palette without creating a web view" {
    try runIsolated(testNativeNewTabs);
}

fn expectSolidWindow(w: *Window) !void {
    try std.testing.expect(send(w.native, "isOpaque", bool, .{}));
    try std.testing.expectEqual(@as(f64, 1), send(send(w.native, "backgroundColor", Id, .{}), "alphaComponent", f64, .{}));
    try std.testing.expect(w.backdrop == null and w.window_glass == null);
    // Check AppKit's own background behind the content view as well as ours.
    for ([_]Id{ w.background, w.root, send(w.root, "superview", Id, .{}) }) |parent| {
        const children = send(parent, "subviews", Id, .{});
        for (0..send(children, "count", usize, .{})) |i| {
            const child = send(children, "objectAtIndex:", Id, .{i});
            try std.testing.expect(!j.is(child, "NSVisualEffectView") and !j.is(child, "NSGlassEffectView"));
        }
    }
}

fn expectRegularGlass(w: *Window, reduced: bool) !void {
    if (reduced) return expectSolidWindow(w);
    try std.testing.expect(send(w.native, "isOpaque", bool, .{}));
    try std.testing.expect(w.backdrop != null and w.window_glass != null);
    try std.testing.expectEqual(@as(isize, 0), send(w.window_glass, "style", isize, .{}));
    try std.testing.expectEqual(native_ui.bounds(w.root), v(w.window_glass).frame());
    try std.testing.expectEqual(native_ui.bounds(w.root), v(w.backdrop).frame());
}

test "window glass defaults to regular and switching it off removes desktop effects from every window" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const regular = try makeWindow(null, null);
    const private = try makeWindowMode(null, null, true, .private, null);
    const popup = try makeWindowConfigured(null, null, true, .regular, regular, .{ .popup = true });
    const windows = [_]*Window{ regular, private, popup };
    const input = regular.input;
    const web = popup.web();
    const workspace = send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{});
    const reduced = send(workspace, "accessibilityDisplayShouldReduceTransparency", bool, .{});
    try std.testing.expectEqual(.regular, app.look.glass);
    for (windows) |w| {
        try expectRegularGlass(w, reduced);
        try std.testing.expect(w.tint_view == null and w.grain_view == null and w.frame_shadow == null);
    }
    const patch = testSettingsPatch("appearance.glass", str("clear"));
    j.set(patch, "appearance.frost", j.number(0.55));
    j.set(patch, "appearance.tint", str("#123456"));
    j.set(patch, "appearance.grain", j.number(0.25));
    j.set(patch, "appearance.frameShadow", j.number(0.3));
    try patchSettings(private, patch);
    for (windows) |w| {
        try std.testing.expectEqual(w.mode == .regular, w.tint_view != null);
        try std.testing.expectEqual(!reduced, w.grain_view != null);
        try std.testing.expect(w.frame_shadow != null);
        if (reduced) {
            try expectSolidWindow(w);
            continue;
        }
        try std.testing.expect(!send(w.native, "isOpaque", bool, .{}));
        const children = send(w.background, "subviews", Id, .{});
        try std.testing.expectEqual(w.backdrop, send(children, "objectAtIndex:", Id, .{@as(usize, 0)}));
        try std.testing.expectEqual(w.window_glass, send(children, "objectAtIndex:", Id, .{@as(usize, 1)}));
        try std.testing.expectEqual(native_ui.bounds(w.root), native_ui.bounds(w.backdrop));
        try std.testing.expectEqual(@as(f64, 0.55), send(w.backdrop, "alphaValue", f64, .{}));
        try std.testing.expectEqual(@as(isize, 1), send(w.window_glass, "style", isize, .{}));
    }
    const glass = regular.window_glass;
    try patchSettings(regular, testSettingsPatch("appearance.frost", j.number(0)));
    try std.testing.expect(regular.backdrop == null and regular.window_glass == glass);
    try patchSettings(regular, testSettingsPatch("appearance.frost", j.number(0.7)));
    try patchSettings(regular, testSettingsPatch("appearance.glass", str("regular")));
    if (!reduced) {
        try std.testing.expect(regular.backdrop != null and regular.window_glass == glass);
        try std.testing.expectEqual(@as(isize, 0), send(glass, "style", isize, .{}));
    }
    try patchSettings(regular, testSettingsPatch("appearance.glass", str("none")));
    for (windows) |w| try expectSolidWindow(w);
    try std.testing.expect(regular.tint_view != null and private.tint_view == null);
    for ([_][]const u8{ "appearance.glass", "appearance.frost", "appearance.tint", "appearance.grain", "appearance.frameShadow" }) |key| j.set(patch, key, j.nullValue());
    try patchSettings(regular, patch);
    for (windows) |w| {
        try expectRegularGlass(w, reduced);
        try std.testing.expect(w.tint_view == null and w.grain_view == null and w.frame_shadow == null);
    }
    try std.testing.expect(input == regular.input and web == popup.web());
}

fn sublayerNamed(layer: Id, name: []const u8) !Id {
    const layers = send(layer, "sublayers", Id, .{});
    for (0..send(layers, "count", usize, .{})) |i| {
        const child = send(layers, "objectAtIndex:", Id, .{i});
        if (eqText(send(child, "name", Id, .{}), name)) return child;
    }
    return error.MissingFrameLayer;
}

fn expectPageCorners(w: *Window, expected: f64) !void {
    const layer = send(w.content, "layer", Id, .{});
    try std.testing.expect(send(layer, "masksToBounds", bool, .{}));
    try std.testing.expectEqualStrings("continuous", o.text(send(layer, "cornerCurve", Id, .{})));
    try std.testing.expectEqual(expected, send(layer, "cornerRadius", f64, .{}));
    if (w.window_glass) |glass| try std.testing.expectEqual(w.window_radius, send(glass, "cornerRadius", f64, .{}));
    if (w.frame_shadow) |shadow| {
        const casting = try sublayerNamed(send(shadow, "layer", Id, .{}), "OrigamiShadow");
        try std.testing.expectEqual(@max(0, expected - 2), send(casting, "cornerRadius", f64, .{}));
    }
    if (app.look.frame_border == .gradient) {
        const rim = try sublayerNamed(layer, "OrigamiRim");
        try std.testing.expect(send(rim, "zPosition", f64, .{}) > 0);
        try std.testing.expectEqual(@max(0, expected - 0.5), send(send(rim, "mask", Id, .{}), "cornerRadius", f64, .{}));
    }
}

test "page corners follow the native window shape, padding and manual override" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const outer = send(send(w.root, "effectiveCornerRadii", Id, .{}), "topLeft", f64, .{});
    try std.testing.expect(outer > 0);
    try expectPageCorners(w, 0);
    try load(w, w.selected().?, a.url("about:blank"));
    const web = w.web();
    const deadline = model.now() + 6;
    while (send(web, "alphaValue", f64, .{}) == 0 and model.now() < deadline) pump();
    try std.testing.expectEqual(@as(f64, 1), send(web, "alphaValue", f64, .{}));
    try std.testing.expectEqual(@as(f64, 3), app.content_inset);
    try expectPageCorners(w, outer);

    const patch = testSettingsPatch("appearance.frameBorder", str("gradient"));
    j.set(patch, "appearance.frameShadow", j.number(0.4));
    j.set(patch, "appearance.frameCorners", str("concentric"));
    j.set(patch, "appearance.frameRadius", j.number(12));
    try patchSettings(w, patch);
    for ([_]bool{ false, true }) |vertical| {
        try w.setVerticalTabs(vertical);
        for ([_]f64{ 0, 20, 8 }) |padding| {
            try patchSettings(w, testSettingsPatch("appearance.framePadding", j.number(padding)));
            try expectPageCorners(w, @max(0, outer - padding));
        }
    }
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 840, .height = 540 }});
    try expectPageCorners(w, @max(0, outer - 8));
    try patchSettings(w, testSettingsPatch("appearance.frameCorners", str("custom")));
    try expectPageCorners(w, 12);
    try patchSettings(w, testSettingsPatch("appearance.frameCorners", str("window")));
    try expectPageCorners(w, outer);
    const style = send(w.native, "styleMask", usize, .{});
    send(w.native, "setStyleMask:", void, .{@as(usize, 0)});
    try expectPageCorners(w, 0);
    send(w.native, "setStyleMask:", void, .{style});
    try expectPageCorners(w, outer);
    try patchSettings(w, testSettingsPatch("appearance.frameCorners", j.nullValue()));
    try expectPageCorners(w, outer);
    try std.testing.expect(web == w.web());
}

test "tab strip fitting and compression across window widths" {
    try runIsolated(testFittingTabs);
}

test "tab opening insertion order and opener relationships" {
    try runIsolated(testTabOpening);
}

test "vertical tab trails nest opened tabs, fold from hover and follow drops" {
    try runIsolated(testTabTrails);
}

test "a color picked from a tab's menu tints the tab and its trail" {
    try runIsolated(testTabColors);
}

test "vertical tab trails align same-origin siblings sharing a favicon" {
    try runIsolated(testSiblingFavicons);
}

test "tab loading indicator and favicon transitions" {
    try runIsolated(testTabLoading);
}

test "tab insertion animations and layout" {
    try runIsolated(testTabInsertion);
}

test "tab drag ghost appearances in light and dark mode" {
    try runIsolated(testTabDragAppearances);
}

test "web view file drag-and-drop handling" {
    try runIsolated(testWebFileDrops);
}

test "web view file upload open panels" {
    try runIsolated(testWebFilePanels);
}

test "popup window closure and cleanup" {
    try runIsolated(testPopupClosure);
}

test "page fullscreen ownership across regular and private windows" {
    try runIsolated(testPageFullscreenOwnership);
}

test "tab sync failure rolls back observer and view state" {
    try runIsolated(testTabSyncFailureCleanup);
}

test "tab attachment and detachment events" {
    try runIsolated(testAttachmentEvents);
}

test "download initiation and response policy routing" {
    try runIsolated(testDownloadInitiation);
}

test "private browsing windows isolate database cookies history and downloads" {
    try runIsolated(testPrivateWindows);
}

extern "c" fn CGColorGetAlpha(Id) f64;

fn testPrefersNear60FPS(web: Id) bool {
    std.debug.assert(web != null);
    const preferences = send(send(web, "configuration", Id, .{}), "preferences", Id, .{});
    return send(preferences, "_isEnabledForFeature:", bool, .{web_host.near60FPSFeature().?});
}

// Inspect the native caret without scrolling it from the test: only key events
// may move the viewport. A correct selectedRange alone misses this regression.
extern "c" fn origami_test_caret_rect(Id) o.Rect;
fn expectPaletteCaret(w: *Window, location: usize) !f64 {
    send(w.native, "layoutIfNeeded", void, .{});
    const editor = send(w.input, "currentEditor", Id, .{});
    try std.testing.expect(editor != null);
    const range = send(editor, "selectedRange", o.Range, .{});
    try std.testing.expectEqual(o.Range{ .location = location, .length = 0 }, range);

    // The borderless editor overhangs the field by different amounts on each
    // side. Measure both rectangles in editor coordinates as AppKit scrolls.
    const deadline = model.now() + 2;
    while (true) {
        const caret = origami_test_caret_rect(editor);
        const visible = send(editor, "visibleRect", o.Rect, .{});
        if (caret.size.height > 0 and
            caret.origin.x >= visible.origin.x and caret.origin.x <= visible.origin.x + visible.size.width and
            caret.origin.y >= visible.origin.y and caret.origin.y + caret.size.height <= visible.origin.y + visible.size.height)
            return visible.origin.x;
        if (model.now() >= deadline) {
            std.debug.print("Caret at offset {d} outside the visible editor. Caret {any}, viewport {any}\n", .{ location, caret, visible });
            return error.CaretNotVisible;
        }
        pump();
        send(w.native, "displayIfNeeded", void, .{});
    }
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
        try std.testing.expect(origami_test_key(w.native, "l", command, 37));
        try std.testing.expect(w.input != null and !w.palette_embedded);
        try std.testing.expectEqualStrings(address, ui.native.textField(w.input).text());
        const input = w.input;
        const editor = send(input, "currentEditor", Id, .{});
        try std.testing.expectEqual(o.Range{ .location = 0, .length = address.len }, send(editor, "selectedRange", o.Range, .{}));
        // Cmd+Right collapses the initial select-all to the URL's end.
        try std.testing.expect(origami_test_key(w.native, "\u{f703}", command, 124));
        const end_scroll = try expectPaletteCaret(w, address.len);
        try std.testing.expect(end_scroll > 0);
        try std.testing.expect(origami_test_key(w.native, "Z", 0, 6));
        _ = try expectPaletteCaret(w, address.len + 1);
        try std.testing.expectEqualStrings(address ++ "Z", ui.native.textField(w.input).text());
        try std.testing.expect(origami_test_key(w.native, "\u{7f}", 0, 51));
        _ = try expectPaletteCaret(w, address.len);
        try std.testing.expectEqualStrings(address, ui.native.textField(w.input).text());
        // Walk across several viewport widths in both directions. Checking each
        // step catches a stale viewport even when endpoint shortcuts work.
        var location: usize = address.len;
        while (location > 0) {
            try std.testing.expect(origami_test_key(w.native, "\u{f702}", 0, 123));
            location -= 1;
            _ = try expectPaletteCaret(w, location);
        }
        const start_scroll = try expectPaletteCaret(w, 0);
        try std.testing.expect(start_scroll < end_scroll);
        while (location < address.len) {
            try std.testing.expect(origami_test_key(w.native, "\u{f703}", 0, 124));
            location += 1;
            _ = try expectPaletteCaret(w, location);
        }
        try std.testing.expect(origami_test_key(w.native, "\u{f702}", command, 123));
        _ = try expectPaletteCaret(w, 0);
        try std.testing.expect(origami_test_key(w.native, "Q", 0, 12));
        _ = try expectPaletteCaret(w, 1);
        try std.testing.expectEqualStrings("Q" ++ address, ui.native.textField(w.input).text());
        try std.testing.expect(w.input == input and send(input, "currentEditor", Id, .{}) == editor);
        w.dismissPalette();
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "bang shortcuts require typing and scope the palette search" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const field = ui.native.textField(w.input);
    try testTypeText(w, "use !g here");
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
    field.selectAll();
    const editor = send(w.input, "currentEditor", Id, .{});
    const pasteboard = send(o.cls("NSPasteboard"), "pasteboardWithUniqueName", Id, .{});
    defer send(pasteboard, "releaseGlobally", void, .{});
    try std.testing.expect(send(pasteboard, "setString:forType:", bool, .{ str("!g"), str("public.utf8-plain-text") }));
    try std.testing.expect(send(editor, "readSelectionFromPasteboard:", bool, .{pasteboard}));
    try testTypeText(w, " example");
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());

    field.selectAll();
    try std.testing.expect(send(pasteboard, "setString:forType:", bool, .{ str("cats!gh"), str("public.utf8-plain-text") }));
    try std.testing.expect(send(editor, "readSelectionFromPasteboard:", bool, .{pasteboard}));
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
    field.selectAll();
    try testTypeText(w, "cats!g");
    try std.testing.expectEqualStrings("Search Google", w.palette_ui.?.primaryTitle());
    try std.testing.expectEqualStrings("https://www.google.com/search?q=cats", o.text(w.results.items[0].address));
    send(editor, "setSelectedRange:", void, .{o.Range{ .location = 0, .length = 1 }});
    try testTypeText(w, "h");
    try std.testing.expectEqualStrings("https://www.google.com/search?q=hats", o.text(w.results.items[0].address));
    send(editor, "setSelectedRange:", void, .{o.Range{ .location = field.text().len, .length = 0 }});
    try testTypeText(w, "ood");
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
    field.selectAll();
    try testTypeText(w, "c++ & zig !g");
    try std.testing.expectEqualStrings("Search Google", w.palette_ui.?.primaryTitle());
    try std.testing.expectEqualStrings("https://www.google.com/search?q=c%2B%2B%20%26%20zig", o.text(w.results.items[0].address));
    try testTypeText(w, "h ");
    try std.testing.expectEqualStrings("Search GitHub", w.palette_ui.?.primaryTitle());
    try std.testing.expectEqualStrings("https://github.com/search?q=c%2B%2B%20%26%20zig", o.text(w.results.items[0].address));
    send(editor, "setSelectedRange:", void, .{o.Range{ .location = 0, .length = 1 }});
    try testTypeText(w, "C");
    try std.testing.expectEqualStrings("https://github.com/search?q=C%2B%2B%20%26%20zig", o.text(w.results.items[0].address));
    send(editor, "setSelectedRange:", void, .{o.Range{ .location = field.text().len, .length = 0 }});
    try testTypeText(w, "also");
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());

    field.selectAll();
    try testTypeText(w, "!g");
    try std.testing.expectEqualStrings("Search Google", w.palette_ui.?.primaryTitle());
    try testTypeText(w, " ");
    try std.testing.expectEqualStrings("", field.text());
    try std.testing.expectEqualStrings("Search Google", o.text(send(w.input, "placeholderString", Id, .{})));
    try std.testing.expectEqual(@as(usize, 0), w.results.items.len);
    try testTypeText(w, "c++ & zig");
    try std.testing.expectEqualStrings("https://www.google.com/search?q=c%2B%2B%20%26%20zig", o.text(w.results.items[0].address));
    try std.testing.expectEqualStrings("Google", o.text(w.results.items[0].subtitle));
    w.dismissPalette();
    try w.presentPalette(false);
    try std.testing.expectEqualStrings("Search Google", w.palette_ui.?.primaryTitle());

    try std.testing.expect(origami_test_key(w.native, "\x1b", 0, 53));
    try testTypeText(w, "!w ");
    try std.testing.expectEqualStrings("Search Wikipedia", w.palette_ui.?.primaryTitle());
    try std.testing.expect(origami_test_key(w.native, "\x7f", 0, 51));
    try testTypeText(w, "example.com");
    try std.testing.expectEqualStrings("Open", w.palette_ui.?.primaryTitle());
    // A one-off shortcut and the saved engine send the same encoded query.
    inline for (.{
        .{ "brave", "!brave", "Brave Search", "https://search.brave.com/search" },
        .{ "kagi", "!kagi", "Kagi", "https://kagi.com/search" },
        .{ "ecosia", "!ecosia", "Ecosia", "https://www.ecosia.org/search" },
        .{ "google", "!g", "Google", "https://www.google.com/search" },
        .{ "duckai", "!ai", "Duck.ai", "https://duck.ai/chat" },
    }) |case| {
        // Duck.ai is told to take the query as a prompt and to send it.
        const address = case[3] ++ "?q=c%2B%2B" ++ if (comptime std.mem.eql(u8, case[0], "duckai")) "&bang=true&prompt=1" else "";
        const input = ui.native.textField(w.input);
        input.selectAll();
        try testTypeText(w, "c++ " ++ case[1]);
        try std.testing.expectEqualStrings("Search " ++ case[2], w.palette_ui.?.primaryTitle());
        try std.testing.expectEqualStrings(address, o.text(w.results.items[0].address));
        try patchSettings(w, testSettingsPatch("search.engine", str(case[0])));
        input.selectAll();
        try testTypeText(w, "c++");
        try std.testing.expectEqualStrings(case[2], o.text(w.results.items[0].subtitle));
        try std.testing.expectEqualStrings(address, o.text(w.results.items[0].address));
    }
}

fn testTypeText(w: *Window, text: []const u8) !void {
    for (text) |letter| {
        const character = [_:0]u8{letter};
        try std.testing.expect(origami_test_key(w.native, &character, 0, 0));
    }
}

fn testPaletteGutter(w: *Window) !void {
    const palette_ui = &w.palette_ui.?;
    send(palette_ui.view(), "layoutSubtreeIfNeeded", void, .{});
    const surface_bounds = native_ui.bounds(w.surface);
    const host_frame = send(palette_ui.view(), "frame", o.Rect, .{});
    try std.testing.expectEqual(@as(f64, 68), host_frame.origin.y);
    try std.testing.expectEqual(surface_bounds.size.width, host_frame.size.width);
    try std.testing.expectEqual(surface_bounds.size.height - 68, host_frame.size.height);
    try std.testing.expectEqual(w.results.items.len, palette_ui.count);
}

fn testNativeNewTabs() !void {
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        try std.testing.expect(w.palette_embedded and w.overlay == null);
        try std.testing.expect(w.web() == null and w.selected().?.observation == null);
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
        for (w.tabs.items) |tab| try std.testing.expect(tab.web == null and tab.observation == null);
        try testTypeText(w, "draft");
        try std.testing.expectEqualStrings("draft", o.text(empty.draft));
        try std.testing.expect(try testShortcut(w, "\t", control | shift, 48));
        try std.testing.expect(w.selected() != empty and w.palette_embedded);
        try std.testing.expect(try testShortcut(w, "\t", control, 48));
        try std.testing.expect(w.selected() == empty and w.palette_embedded);
        try std.testing.expectEqualStrings("draft", ui.native.textField(w.input).text());
        const input = w.input;
        try std.testing.expect(origami_test_key(w.native, "\x1b", 0, 53));
        try std.testing.expect(w.input == input and w.palette_embedded and w.web() == null);
        try std.testing.expectEqualStrings("", ui.native.textField(w.input).text());
        try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
        if (getenv("ORIGAMI_SNAPSHOT")) |path| {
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
        try std.testing.expect(origami_test_key(w.native, "\r", 0, 36));
        try std.testing.expect(w.selected() == empty);
        try std.testing.expectEqual(button, empty.cell.?.button);
        try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
        try std.testing.expect(empty.web != null and empty.observation != null);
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
        try std.testing.expect(origami_test_key(w.native, "\x1b", 0, 53));
        try std.testing.expect(w.input == null and empty.web == web);
        try perform(w, .new_tab);
        try testTypeText(w, "move this draft");
        const native_tab = w.selected().?;
        try moveTab(w, w.tabs.items.len - 1);
        const moved = app.windows.items[app.windows.items.len - 1];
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
            const window_count = app.windows.items.len;
            if (creation == .startup) {
                // The fresh-start path uses this same window constructor.
                _ = try makeWindow(null, null);
            } else {
                // Cmd+N follows the actual window/menu action, without desktop input.
                try std.testing.expect(origami_test_key(parent.native, "n", command, 45));
            }
            try std.testing.expectEqual(window_count + 1, app.windows.items.len);
            const created = app.windows.items[app.windows.items.len - 1];
            defer if (!created.closed) send(created.native, "performClose:", void, .{@as(Id, null)});
            try std.testing.expect(created != parent and created.input != null);
            try std.testing.expectEqual(@as(usize, 1), created.tabs.items.len);
            const empty = created.selected().?;
            try std.testing.expect(empty.web == null and empty.observation == null);
            try std.testing.expect(created.palette_embedded and created.overlay == null);
            const cell = ui.native.id(empty.cell.?.root);
            try std.testing.expect(empty.kind == .web and o.text(empty.url).len == 0);
            const address = "about:blank";
            // Real field-editor typing must filter through the native delegate;
            // neither search() nor activateResult() is called directly by this test.
            for (address) |letter| {
                const character = [_:0]u8{letter};
                try std.testing.expect(origami_test_key(created.native, &character, 0, 0));
            }
            try std.testing.expectEqualStrings(address, ui.native.textField(created.input).text());
            try std.testing.expect(eqText(created.results.items[0].action, "navigate"));
            try std.testing.expectEqualStrings("Open", created.palette_ui.?.primaryTitle());
            if (use_return) {
                try std.testing.expect(origami_test_key(created.native, "\r", 0, 36));
            } else {
                created.palette_ui.?.triggerPrimary();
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
            try std.testing.expect(origami_test_desktop_isolated());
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
        try std.testing.expect(frame.origin.x >= previous_right - 0.000001);
        try std.testing.expect(frame.origin.x + frame.size.width <= width);
        try std.testing.expectEqual(w.strip_tabs, send(ui.native.id(cell.root), "superview", Id, .{}));
        try std.testing.expectEqual(@as(isize, @intCast(i)), cell.button.tag());
        try std.testing.expectEqual(tab_width < 56, send(ui.native.id(cell.contents.title), "isHidden", bool, .{}));
        try std.testing.expectApproxEqAbs(tab_width, cell.button.view().frame().size.width, 0.000001);
        try std.testing.expect(cell.contents.title.view().frame().size.width >= 0);
        try std.testing.expect(send(send(ui.native.id(cell.root), "layer", Id, .{}), "mask", Id, .{}) == null);
        previous_right = frame.origin.x + frame.size.width;
    }
    const button = w.new_tab_button.?.view().frame();
    try std.testing.expect(button.origin.x > previous_right and button.origin.x + button.size.width <= width);
}

fn tabSnapshot(w: *Window, appearance: []const u8, name: []const u8) !void {
    const directory = getenv("ORIGAMI_TAB_SNAPSHOTS") orelse return;
    var filename: [4096]u8 = undefined;
    const path = try std.fmt.bufPrint(&filename, "{s}/{s}-{s}.png", .{ std.mem.span(directory), appearance, name });
    try snapshotRegion(w.root, o.rect(0, 0, native_ui.bounds(w.root).size.width, 112), path);
}

extern "c" fn origami_test_tab_snapshot(Id, [*:0]const u8) bool;

fn tabGolden(w: *Window, appearance: []const u8, name: []const u8) !void {
    try tabGoldenView(w.root, appearance, name);
}

fn tabGoldenView(view: Id, appearance: []const u8, name: []const u8) !void {
    var filename: [256]u8 = undefined;
    const path = try std.fmt.bufPrint(&filename, "{s}-{s}.png\x00", .{ appearance, name });
    try std.testing.expect(origami_test_tab_snapshot(view, @ptrCast(path.ptr)));
}

extern "c" fn origami_test_tab_snapshot_rect(Id, o.Rect, [*:0]const u8) bool;

/// Where the vertical tabs sidebar's first rows sit in a window.
const sidebar_rows = o.rect(0, 0, 300, 300);

/// Compares the sidebar with its checked-in pictures in dark and light. A
/// hidden test window forgets the pointer, so `hovered` is hovered again.
fn sidebarGolden(w: *Window, name: []const u8, hovered: Id) !void {
    try regionGolden(w, sidebar_rows, name, hovered);
}

/// The same for a horizontal tab strip, across the top of the window.
fn stripGolden(w: *Window, name: []const u8) !void {
    try regionGolden(w, o.rect(0, 0, native_ui.bounds(w.root).size.width, 40), name, null);
}

fn regionGolden(w: *Window, region: o.Rect, name: []const u8, hovered: Id) !void {
    const old_appearance = o.retain(send(app.application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(app.application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
        recolorTabs(w);
    }
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(app.application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        recolorTabs(w);
        if (hovered != null) send(hovered, "mouseEntered:", void, .{@as(Id, null)});
        var filename: [256]u8 = undefined;
        const path = try std.fmt.bufPrint(&filename, "{s}-{s}.png\x00", .{ appearance_name, name });
        try std.testing.expect(origami_test_tab_snapshot_rect(w.root, region, @ptrCast(path.ptr)));
    }
}

fn recolorTabs(w: *Window) void {
    for (w.tabs.items) |tab| if (tab.cell) |*cell| {
        cell.selected = null;
        w.updateTabMetadata(tab);
    };
}

extern "c" fn origami_test_layer_point_alpha(Id, f64, f64) f64;
extern "c" fn origami_test_favicon_pixels(Id, Id, f64) bool;

fn expectFaviconCenter(contents: page_contents.Contents) !void {
    const position = send(contents.icon, "position", o.Point, .{});
    const center = o.Point{ .x = tab_cell.glyph_size / 2, .y = tab_cell.glyph_size / 2 };
    try std.testing.expectEqual(center, position);
    try std.testing.expectEqual(o.Point{ .x = 0.5, .y = 0.5 }, send(contents.icon, "anchorPoint", o.Point, .{}));
    try std.testing.expectEqual(tab_cell.icon_size, native_ui.bounds(contents.icon).size.width);
    const scale = send(send(contents.icon, "valueForKeyPath:", Id, .{str("transform.scale")}), "doubleValue", f64, .{});
    try std.testing.expectApproxEqAbs(@as(f64, if (contents.loading) tab_cell.loading_scale else 1), scale, 0.000001);
    const circle = send(contents.loading_ring, "frame", o.Rect, .{});
    try std.testing.expectEqual(center, o.Point{ .x = circle.origin.x + circle.size.width / 2, .y = circle.origin.y + circle.size.height / 2 });
    try std.testing.expectEqual(contents.icon_clip, send(contents.icon, "mask", Id, .{}));
    try std.testing.expectEqual(@as(f64, 1), origami_test_layer_point_alpha(contents.icon_clip, 8, 8));
    if (contents.loading) {
        // 12-point square corners are trimmed by the circle, not resized.
        try std.testing.expect(origami_test_layer_point_alpha(contents.icon_clip, 0, 0) < 0.1);
    } else try std.testing.expectEqual(@as(f64, 1), origami_test_layer_point_alpha(contents.icon_clip, 0, 0));
}

fn expectCenteredFaviconGrowth(cell: tab_cell.Cell) !void {
    const animation = send(cell.contents.icon, "animationForKey:", Id, .{str("origami.favicon-pop")});
    try std.testing.expect(animation != null);
    try std.testing.expectEqualStrings("transform.scale", o.text(send(animation, "keyPath", Id, .{})));
    const values = send(animation, "values", Id, .{});
    try std.testing.expectEqual(@as(usize, 3), send(values, "count", usize, .{}));
    try std.testing.expectEqual(tab_cell.loading_scale, send(send(values, "objectAtIndex:", Id, .{@as(usize, 0)}), "doubleValue", f64, .{}));
    try std.testing.expect(send(send(values, "objectAtIndex:", Id, .{@as(usize, 1)}), "doubleValue", f64, .{}) > 1);
    try std.testing.expectEqual(@as(f64, 1), send(send(values, "objectAtIndex:", Id, .{@as(usize, 2)}), "doubleValue", f64, .{}));
    try std.testing.expectEqual(o.Point{ .x = tab_cell.glyph_size / 2, .y = tab_cell.glyph_size / 2 }, send(cell.contents.icon, "position", o.Point, .{}));
}

fn expectFaviconPixelGrowth(cell: tab_cell.Cell) !void {
    const animation = send(cell.contents.icon, "animationForKey:", Id, .{str("origami.favicon-pop")});
    const values = send(animation, "values", Id, .{});
    var from: f64 = tab_cell.loading_scale;
    for (0..send(values, "count", usize, .{})) |i| {
        const to = send(send(values, "objectAtIndex:", Id, .{i}), "doubleValue", f64, .{});
        // Render keyframes and intermediate scales, including the overshoot.
        try std.testing.expect(origami_test_favicon_pixels(ui.native.id(cell.contents.glyph), cell.contents.icon, (from + to) / 2));
        try std.testing.expect(origami_test_favicon_pixels(ui.native.id(cell.contents.glyph), cell.contents.icon, to));
        from = to;
    }
}

test "tabs show the new-tab backdrop only until their first page paints in light and dark appearances" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);

    const w = try makeWindow(null, null);
    var buffer: [160]u8 = undefined;
    const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-wait", .{port}));
    const pending = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-pending", .{port}));
    const headers = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-send-headers", .{port}));
    const release = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-release", .{port}));
    const layer = send(w.content, "layer", Id, .{});
    for ([_][]const u8{ "NSAppearanceNameDarkAqua", "NSAppearanceNameAqua" }) |appearance| {
        send(w.native, "setAppearance:", void, .{send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(appearance)})});
        try perform(w, .new_tab);
        const tab = w.selected().?;
        for (0..3) |visit| {
            try load(w, tab, url);
            const requested = model.now() + 5;
            while (true) {
                pump();
                const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{pending});
                if (send(data, "length", usize, .{}) == 1 and send(data, "bytes", [*]const u8, .{})[0] == '1') break;
                if (model.now() > requested) return error.RequestDidNotReachServer;
            }
            if (visit == 0) {
                // A new tab shows its backdrop until the first page paints.
                if (w.window_glass) |glass| try std.testing.expectEqual(native_ui.bounds(w.root), v(glass).frame());
                try std.testing.expectEqual(@as(f64, 0), send(tab.web, "alphaValue", f64, .{}));
                try std.testing.expectEqual(@as(f64, 0), origami_test_layer_point_alpha(layer, 100, 100));
            } else {
                // Later pages replace the shown one without uncovering the backdrop.
                try std.testing.expectEqual(@as(f64, 1), send(tab.web, "alphaValue", f64, .{}));
                try std.testing.expect(CGColorGetAlpha(send(layer, "backgroundColor", Id, .{})) > 0);
            }
            if (visit == 2) {
                send(tab.web, "stopLoading", void, .{});
                const cancelled = model.now() + 3;
                while (send(tab.web, "isLoading", bool, .{}) and model.now() < cancelled) pump();
                try std.testing.expectEqual(@as(f64, 1), send(tab.web, "alphaValue", f64, .{}));
                _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{headers});
                break;
            }
            _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{headers});
            const deadline = model.now() + 6;
            while (send(tab.web, "alphaValue", f64, .{}) == 0 and model.now() < deadline) pump();
            try std.testing.expectEqual(@as(f64, 1), send(tab.web, "alphaValue", f64, .{}));
            try std.testing.expect(send(tab.web, "isLoading", bool, .{}));
            if (w.window_glass) |glass| try std.testing.expectEqual(native_ui.bounds(w.root), v(glass).frame());
            try std.testing.expect(CGColorGetAlpha(send(layer, "backgroundColor", Id, .{})) > 0);
            _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{release});
            try waitForPath(tab.web, "/tab-loading-wait");
        }
    }
    send(w.native, "setAppearance:", void, .{send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str("NSAppearanceNameDarkAqua")})});
    for ([_]Action{ .new_tab, .settings }) |action| {
        try perform(w, action);
        if (action == .new_tab) try load(w, w.selected().?, a.url("about:blank"));
        const web = w.web();
        try std.testing.expectEqual(@as(f64, 0), send(web, "alphaValue", f64, .{}));
        const deadline = model.now() + 6;
        while (send(web, "alphaValue", f64, .{}) == 0 and model.now() < deadline) pump();
        try std.testing.expectEqual(@as(f64, 1), send(web, "alphaValue", f64, .{}));
        try std.testing.expect(CGColorGetAlpha(send(layer, "backgroundColor", Id, .{})) > 0);
    }
}

fn testTabLoading() !void {
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const w = try makeWindowWithInitial(null, null, true);
    defer closeWindow(w);
    w.dismissPalette();
    const tab = w.selected().?;
    const cell = &tab.cell.?;
    const button = cell.button;
    var buffer: [160]u8 = undefined;
    const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-icons", .{port}));
    const release = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-release", .{port}));
    // A held subresource keeps real WebKit loading until the test releases it.
    try load(w, tab, url);
    const deadline = model.now() + 8;
    while ((!cell.contents.loading or !eqText(send(tab.web, "title", Id, .{}), "Tab loading fixture")) and model.now() < deadline) pump();
    try std.testing.expect(cell.contents.loading and send(tab.web, "isLoading", bool, .{}));
    try std.testing.expectEqual(@as(f32, 1), send(cell.contents.loading_ring, "opacity", f32, .{}));
    try std.testing.expectEqualStrings("Loading", o.text(send(ui.native.id(button), "accessibilityValue", Id, .{})));
    try std.testing.expectEqual(tab_cell.icon_size, native_ui.bounds(cell.contents.icon).size.width);
    try expectFaviconCenter(cell.contents);
    if (tab_motion.enabled()) try std.testing.expect(send(cell.contents.loading_ring, "animationForKey:", Id, .{str("origami.loading-spin")}) != null);
    // The icon must arrive before the slow subresource releases didFinish.
    // The tab-sized icon comes after several larger and touch icons.
    while (tab.icon_candidates == null and model.now() < deadline) pump();
    try std.testing.expect(send(tab.icon_candidates, "count", usize, .{}) >= 1);
    try std.testing.expect(std.mem.endsWith(u8, o.text(send(tab.icon_candidates, "objectAtIndex:", Id, .{@as(usize, 0)})), "/icon.png?slow"));
    if (!tab.web_icon_offered) {
        try std.testing.expect(send(tab.icon_candidates, "count", usize, .{}) >= 2);
        // The SVG listed between them is not a candidate.
        try std.testing.expect(std.mem.endsWith(u8, o.text(send(tab.icon_candidates, "objectAtIndex:", Id, .{@as(usize, 1)})), "/small.png"));
    }
    const generation = tab.icon_generation;
    o.release(try testJavaScript(tab.web, "history.replaceState(null, '', '#updated'); true"));
    while ((tab.favicon == null or !std.mem.endsWith(u8, o.text(tab.url), "#updated")) and model.now() < deadline) pump();
    try std.testing.expectEqual(generation, tab.icon_generation);
    try std.testing.expect(std.mem.endsWith(u8, o.text(tab.url), "#updated"));
    try std.testing.expect(tab.favicon != null and tab.favicon == cell.contents.image);
    try std.testing.expect(cell.contents.loading);
    const cached_image = tab.favicon;
    _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{release});
    try waitForPath(tab.web, "/tab-loading-icons");
    const settled = model.now() + 3;
    while (cell.contents.loading and model.now() < settled) pump();
    try std.testing.expect(!cell.contents.loading);
    try std.testing.expectEqual(@as(f32, 0), send(cell.contents.loading_ring, "opacity", f32, .{}));
    if (tab_motion.enabled()) {
        try expectCenteredFaviconGrowth(cell.*);
    }
    // A second tab from the same origin must use the known icon before its
    // first frame, throughout loading, and after the URL changes at commit.
    try std.testing.expectEqual(cached_image, tab.favicon);
    const cancel_url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-cancel", .{port}));
    _ = try w.store.add(.web, cancel_url, false);
    try w.sync();
    const duplicate = w.tabs.items[1];
    try std.testing.expectEqual(cached_image, duplicate.favicon);
    try std.testing.expectEqual(cached_image, duplicate.cell.?.contents.image);
    const cancelled = model.now() + 8;
    while ((!duplicate.cell.?.contents.loading or !eqText(send(duplicate.web, "title", Id, .{}), "Tab cancellation fixture")) and model.now() < cancelled) pump();
    try std.testing.expect(duplicate.cell.?.contents.loading);
    try std.testing.expectEqual(cached_image, duplicate.cell.?.contents.image);
    try expectFaviconCenter(duplicate.cell.?.contents);
    // Cancellation must clear the ring too; it has no didFinish callback.
    send(duplicate.web, "stopLoading", void, .{});
    const stopped = model.now() + 3;
    while ((duplicate.cell.?.contents.loading or send(duplicate.web, "isLoading", bool, .{})) and model.now() < stopped) pump();
    try std.testing.expect(!send(duplicate.web, "isLoading", bool, .{}));
    try std.testing.expect(!duplicate.cell.?.contents.loading);
    try std.testing.expectEqual(cached_image, duplicate.cell.?.contents.image);
    try expectFaviconCenter(duplicate.cell.?.contents);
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
    try std.testing.expectEqual(cached_image, popup.cell.?.contents.image);
    try w.store.close(popup.id);
    try w.sync();
    // Deterministic native pictures use the same favicon before/after loading.
    const bytes = @embedFile("fixtures/favicon.png");
    const data = send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ bytes.ptr, bytes.len });
    const image = send(send(o.cls("NSImage"), "alloc", Id, .{}), "initWithData:", Id, .{data});
    defer o.release(image);
    const old_appearance = o.retain(send(app.application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(app.application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
    }
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(app.application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        cell.selected = null;
        cell.update(0, "Loading a page", true, image, "globe");
        for ([_]bool{ true, false }) |loading| {
            cell.setLoading(loading);
            try std.testing.expectEqual(image, send(cell.contents.picture, "contents", Id, .{}));
            try expectFaviconCenter(cell.contents);
            try std.testing.expect(origami_test_favicon_pixels(ui.native.id(cell.contents.glyph), cell.contents.icon, if (loading) tab_cell.loading_scale else 1));
            if (!loading and tab_motion.enabled()) {
                try expectCenteredFaviconGrowth(cell.*);
                try expectFaviconPixelGrowth(cell.*);
            }
            try tabGoldenView(ui.native.id(cell.root), appearance_name, if (loading) "favicon-loading" else "favicon-loaded");
            try tabSnapshot(w, appearance_name, if (loading) "favicon-loading" else "favicon-loaded");
        }
        cell.update(0, "Loading a page", false, image, "globe");
        cell.setLoading(true);
        try expectFaviconCenter(cell.contents);
        try std.testing.expect(origami_test_favicon_pixels(ui.native.id(cell.contents.glyph), cell.contents.icon, tab_cell.loading_scale));
        try tabGoldenView(ui.native.id(cell.root), appearance_name, "favicon-loading-inactive");
        cell.setStyle(.filled);
        cell.update(0, "Loading a page", true, image, "globe");
        try expectFaviconCenter(cell.contents);
        try std.testing.expect(origami_test_favicon_pixels(ui.native.id(cell.contents.glyph), cell.contents.icon, tab_cell.loading_scale));
        try tabGoldenView(ui.native.id(cell.root), appearance_name, "favicon-loading-filled");
        cell.setLoading(false);
        cell.setStyle(.classic);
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
    const old_appearance = o.retain(send(app.application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(app.application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
    }
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(app.application, "setAppearance:", void, .{appearance});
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
    // Only the selected tab shows its glass; another shows a quieter one while hovered.
    for (w.tabs.items) |tab| if (tab.cell.?.glass) |glass| {
        const root = ui.native.id(tab.cell.?.root);
        const selected = tab == w.selected();
        try std.testing.expectEqual(selected, send(glass, "superview", Id, .{}) == root);
        send(root, "mouseEntered:", void, .{@as(Id, null)});
        try std.testing.expect(send(glass, "superview", Id, .{}) == root);
        try std.testing.expectEqual(@as(f64, if (selected) 1 else 0.25), send(glass, "alphaValue", f64, .{}));
        send(root, "mouseExited:", void, .{@as(Id, null)});
        try std.testing.expectEqual(selected, send(glass, "superview", Id, .{}) == root);
    };
    // Every icon-only tab remains selectable, including the final tab.
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    for (0..w.tabs.items.len) |index| {
        const tab = w.tabs.items[index];
        const cell = tab.cell.?;
        try std.testing.expect(origami_test_click(ui.native.id(cell.root), cell.root.frame().size.width - 2, 15, ui.native.id(cell.button), 0));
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
                send(app.application, "setAppearance:", void, .{appearance});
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
    try testCloseClick(w.tabs.items[0].cell.?);
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    try testClick(ui.native.id(w.new_tab_button.?));
    try std.testing.expect(w.input != null and w.palette_embedded);
    w.dismissPalette();
    try std.testing.expect(origami_test_desktop_isolated());
}

fn expectTrail(w: *Window, depths: []const ?usize) !void {
    try std.testing.expectEqual(depths.len, w.tabs.items.len);
    var row: usize = 0;
    for (w.tabs.items, depths) |tab, depth| {
        const cell = tab.cell.?;
        const folded = depth == null;
        try std.testing.expectEqual(folded, send(ui.native.id(cell.root), "isHidden", bool, .{}));
        try std.testing.expectEqual(if (folded) null else row, cell.row);
        if (folded) continue;
        const frame = cell.root.frame();
        try std.testing.expectEqual(depth.?, cell.depth);
        try std.testing.expectApproxEqAbs(tab_strip.inset + tab_trails.indentation(depth.?), frame.origin.x, 0.001);
        try std.testing.expectApproxEqAbs(w.tabLayout().width - tab_trails.indentation(depth.?), frame.size.width, 0.001);
        try std.testing.expectApproxEqAbs(w.tabLayout().x(row), frame.origin.y, 0.001);
        row += 1;
    }
    try std.testing.expectEqual(row, w.tabLayout().count);
}
/// Moves the tab strip's pointer into the gap above the tab at `below`.
fn pointTrailGap(w: *Window, below: usize) !void {
    const above = w.tabs.items[below - 1].cell.?.root.frame();
    const under = w.tabs.items[below].cell.?.root.frame();
    const point = o.Point{ .x = 20, .y = (above.origin.y + above.size.height + under.origin.y) / 2 };
    try std.testing.expect(point.y > above.origin.y + above.size.height and point.y < under.origin.y);
    app.origami_tab_strip_pointer(w.strip_doc, send(w.strip_doc, "convertPoint:fromView:", o.Point, .{ point, w.strip_tabs }), true);
}
fn expectFolds(w: *Window, folds: []const tab_cell.Fold) !void {
    for (w.tabs.items, folds) |tab, fold| {
        try std.testing.expectEqual(fold, tab.cell.?.fold);
        try std.testing.expectEqual(fold == .none, send(ui.native.id(tab.cell.?.trail), "isHidden", bool, .{}));
    }
}
/// The row of swatches in a tab's menu, as the menu shows it when it opens.
fn tabColorRow(tab: *Tab) Id {
    const menu = send(ui.native.id(tab.cell.?.button), "menu", Id, .{});
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), menu);
    for (0..send(menu, "numberOfItems", usize, .{})) |i| {
        const item = send(menu, "itemAtIndex:", Id, .{i});
        if (eqText(send(item, "identifier", Id, .{}), menus.tab_color_item)) return send(item, "view", Id, .{});
    }
    return null;
}
fn tintCount(w: *Window) usize {
    const views = send(w.strip_tabs, "subviews", Id, .{});
    var count: usize = 0;
    for (0..send(views, "count", usize, .{})) |i| count += @intFromBool(send(send(views, "objectAtIndex:", Id, .{i}), "isKindOfClass:", bool, .{o.cls("OrigamiTabTint")}));
    return count;
}
/// The color each tab shows, its own or its trail's, on its glass too.
fn expectShownColors(w: *Window, colors: []const ?tab_colors.Color) !void {
    try std.testing.expectEqual(colors.len, w.tabs.items.len);
    for (w.tabs.items, colors, 0..) |tab, color, i| {
        try std.testing.expectEqual(color, w.tabColor(i));
        const glass = tab.cell.?.glass;
        if (glass != null) try std.testing.expectEqual(color != null, send(glass, "tintColor", Id, .{}) != null);
    }
}
/// The tab at `index` has a tint behind its row and the rows through that of
/// the tab at `last`, reaching `margin` above and below them.
fn expectTint(w: *Window, index: usize, last: usize, margin: f64) !void {
    const cell = w.tabs.items[index].cell.?;
    try std.testing.expect(cell.tint != null);
    const first = cell.root.frame();
    const end = w.tabs.items[last].cell.?.root.frame();
    const frame = send(cell.tint, "frame", o.Rect, .{});
    try std.testing.expectApproxEqAbs(first.origin.x, frame.origin.x, 0.001);
    try std.testing.expectApproxEqAbs(first.size.width, frame.size.width, 0.001);
    try std.testing.expectApproxEqAbs(first.origin.y - margin, frame.origin.y, 0.001);
    try std.testing.expectApproxEqAbs(end.origin.y + end.size.height + margin, frame.origin.y + frame.size.height, 0.001);
    try std.testing.expectEqual(tab_strip.row_height / 2 + margin, send(send(cell.tint, "layer", Id, .{}), "cornerRadius", f64, .{}));
    // A tint lies behind every tab and takes no clicks from them.
    const views = send(w.strip_tabs, "subviews", Id, .{});
    const place = send(views, "indexOfObjectIdenticalTo:", usize, .{cell.tint});
    for (w.tabs.items) |tab| try std.testing.expect(place < send(views, "indexOfObjectIdenticalTo:", usize, .{ui.native.id(tab.cell.?.root)}));
    try std.testing.expect(send(cell.tint, "hitTest:", Id, .{o.Point{ .x = frame.origin.x + 20, .y = frame.origin.y + 10 }}) == null);
}
fn testTabColors() !void {
    const w = try makeWindowWithInitial(null, null, true);
    defer closeWindow(w);
    const root = o.retain(w.selected().?.id);
    defer o.release(root);
    const child = o.retain(try w.addLinkTab(root, null, false));
    defer o.release(child);
    const grandchild = o.retain(try w.addLinkTab(child, null, false));
    defer o.release(grandchild);
    const sibling = o.retain(try w.addLinkTab(root, null, false));
    defer o.release(sibling);
    const other = o.retain(try w.store.add(.web, null, false));
    defer o.release(other);
    try w.setTrails(true);
    try w.sync();
    w.dismissPalette();
    try expectTrail(w, &.{ 0, 1, 2, 1, 0 });
    for (w.tabs.items, [_][]const u8{ "Hacker News", "Show HN: A browser with trails", "Comments on the trails launch", "Ask HN: How do you manage tabs?", "Zig Language Reference" }) |tab, title| {
        o.release(tab.title);
        tab.title = o.retain(str(title));
        w.updateTabMetadata(tab);
    }
    const margin = tab_cell.tint_margin;

    // A tab has no color until its menu gives it one.
    try expectShownColors(w, &.{ null, null, null, null, null });
    try std.testing.expectEqual(@as(usize, 0), tintCount(w));
    const row = tabColorRow(w.tabs.items[0]);
    try std.testing.expect(row != null);
    try std.testing.expectEqual(tab_colors.all.len + 1, send(send(row, "swatches", Id, .{}), "count", usize, .{}));
    try std.testing.expectEqual(@as(isize, 0), send(row, "chosen", isize, .{}));
    send(row, "pick:", void, .{tab_colors.choice(.purple)});
    try std.testing.expectEqual(tab_colors.Color.purple, w.tabs.items[0].color.?);
    try std.testing.expectEqualStrings("purple", o.text(try w.store.db.string("SELECT color FROM tabs WHERE id=?", &.{value(root)})));
    // The tabs of its trail show the color without having one of their own.
    try expectShownColors(w, &.{ .purple, .purple, .purple, .purple, null });
    for (w.tabs.items, 0..) |tab, i| {
        try std.testing.expectEqual(i == 0, tab.color != null);
        try std.testing.expectEqual(if (i == 0) tab_colors.choice(.purple) else 0, send(tabColorRow(tab), "chosen", isize, .{}));
    }
    // One tint lies behind the whole trail.
    try std.testing.expectEqual(@as(usize, 1), tintCount(w));
    try expectTint(w, 0, 3, margin);

    // A colored tab inside the trail tints its own trail, on top of that.
    app.origami_tab_color_picked(child, tab_colors.choice(.orange));
    app.origami_tab_color_picked(other, tab_colors.choice(.green));
    try expectShownColors(w, &.{ .purple, .orange, .orange, .purple, .green });
    try std.testing.expectEqual(@as(usize, 3), tintCount(w));
    try expectTint(w, 0, 3, margin);
    try expectTint(w, 1, 2, margin);
    try expectTint(w, 4, 4, margin);
    const views = send(w.strip_tabs, "subviews", Id, .{});
    try std.testing.expect(send(views, "indexOfObjectIdenticalTo:", usize, .{w.tabs.items[0].cell.?.tint}) < send(views, "indexOfObjectIdenticalTo:", usize, .{w.tabs.items[1].cell.?.tint}));
    try sidebarGolden(w, "trail-colors", null);

    // A fold takes the rows it hides out of the tint, and the tints of the
    // tabs it hides away.
    try app.toggleTrail(w, 1);
    try expectTrail(w, &.{ 0, 1, null, 1, 0 });
    try expectTint(w, 0, 3, margin);
    try expectTint(w, 1, 1, margin);
    try app.toggleTrail(w, 0);
    try expectTrail(w, &.{ 0, null, null, null, 0 });
    try expectTint(w, 0, 0, margin);
    try std.testing.expect(w.tabs.items[1].cell.?.tint == null);
    try std.testing.expectEqual(@as(usize, 2), tintCount(w));
    try app.toggleTrail(w, 0);
    try app.toggleTrail(w, 1);
    try expectTrail(w, &.{ 0, 1, 2, 1, 0 });
    try expectTint(w, 0, 3, margin);
    try expectTint(w, 1, 2, margin);

    // No Color takes a tab's own color away; it shows its trail's again.
    send(tabColorRow(w.tabs.items[1]), "pick:", void, .{tab_colors.choice(null)});
    try std.testing.expect(w.tabs.items[1].color == null and w.tabs.items[1].cell.?.tint == null);
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT color IS NULL FROM tabs WHERE id=?", &.{value(child)}));
    try expectShownColors(w, &.{ .purple, .purple, .purple, .purple, .green });
    try std.testing.expectEqual(@as(usize, 2), tintCount(w));

    // Without trails on screen only the tab that has the color shows it.
    try w.setTrails(false);
    try expectTrail(w, &.{ 0, 0, 0, 0, 0 });
    try expectShownColors(w, &.{ .purple, null, null, null, .green });
    try expectTint(w, 0, 0, margin);
    try expectTint(w, 4, 4, margin);
    try w.setVerticalTabs(false);
    try expectShownColors(w, &.{ .purple, null, null, null, .green });
    try expectTint(w, 0, 0, 0);
    try expectTint(w, 4, 4, 0);
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    try w.sync();
    try expectTint(w, 4, 4, 0);
    try stripGolden(w, "tab-colors");
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 800 }});
    try w.setTrails(true);
    try expectShownColors(w, &.{ .purple, .purple, .purple, .purple, .green });
    try expectTint(w, 0, 3, margin);

    // The color goes with a tab to another window, and its tint with it.
    try moveTab(w, 4);
    const moved = app.windows.items[app.windows.items.len - 1];
    try std.testing.expect(moved != w and eq(moved.tabs.items[0].id, other));
    try std.testing.expectEqual(@as(usize, 1), tintCount(w));
    try std.testing.expectEqual(@as(usize, 1), tintCount(moved));
    try expectShownColors(moved, &.{.green});
    try expectTint(moved, 0, 0, margin);
    try moveTabTo(moved, 0, w, w.tabs.items.len, false, null);
    try expectShownColors(w, &.{ .purple, .purple, .purple, .purple, .green });
    try expectTint(w, 4, 4, margin);
    // So does it with a tab that is closed and reopened.
    try w.store.close(other);
    try w.sync();
    try expectShownColors(w, &.{ .purple, .purple, .purple, .purple });
    try std.testing.expectEqual(@as(usize, 1), tintCount(w));
    try perform(w, .reopen_tab);
    w.dismissPalette();
    try std.testing.expectEqual(@as(usize, 5), w.tabs.items.len);
    try std.testing.expectEqual(@as(usize, 2), tintCount(w));
    var green: usize = 0;
    for (w.tabs.items) |tab| green += @intFromBool(tab.color == tab_colors.Color.green and tab.cell.?.tint != null);
    try std.testing.expectEqual(@as(usize, 1), green);

    // A color this build does not know, from a newer one, shows as none and is kept.
    try w.store.db.execute("UPDATE tabs SET color='teal' WHERE id=?", &.{value(root)});
    try w.sync();
    const first = w.tabs.items[tabForDrag(root).?.index];
    try std.testing.expect(first.color == null and first.cell.?.tint == null);
    try std.testing.expectEqual(@as(isize, 0), send(tabColorRow(first), "chosen", isize, .{}));
    try std.testing.expectEqualStrings("teal", o.text(try w.store.db.string("SELECT color FROM tabs WHERE id=?", &.{value(root)})));
    // A swatch of a menu left open past its tab does nothing.
    app.origami_tab_color_picked(str("no such tab"), tab_colors.choice(.red));
    try std.testing.expectEqual(@as(usize, 1), tintCount(w));
}
fn testSiblingFavicons() !void {
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const w = try makeWindowWithInitial(null, null, true);
    defer closeWindow(w);
    try w.setTrails(true);
    const parent = w.selected().?;
    var buffer: [128]u8 = undefined;
    try load(w, parent, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/ui-check", .{port})));
    try waitForPath(parent.web, "/ui-check");
    const deadline = model.now() + 8;
    while (parent.favicon == null and model.now() < deadline) pump();
    try std.testing.expect(parent.favicon != null);
    // A linked tab and a separate copy both start with the site's cached PNG.
    const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/shared-icon", .{port}));
    _ = try w.addLinkTab(parent.id, url, false);
    const separate = o.retain(try w.store.add(.web, url, false));
    defer o.release(separate);
    try w.sync();
    try expectTrail(w, &.{ 0, 1, 0 });
    for (w.tabs.items[1..]) |tab| try std.testing.expectEqual(parent.favicon, tab.favicon);
    for (w.tabs.items[1..]) |tab| {
        try waitForPath(tab.web, "/shared-icon");
        // Let the page's own icon lookup finish, including the empty first candidate.
        const lookup = model.now() + 8;
        while (tab.icon_candidate < 2 and model.now() < lookup) pump();
        try std.testing.expect(tab.icon_candidate >= 2);
        try std.testing.expectEqualStrings("Two tabs with the same title", tab.cell.?.contents.title.text());
    }
    try std.testing.expectEqual(parent.favicon, w.iconCache().forPage(url));
    for (w.tabs.items) |tab| {
        const contents = tab.cell.?.contents;
        try std.testing.expectEqual(parent.favicon, contents.image);
        try std.testing.expect(!send(ui.native.id(contents.glyph), "isHidden", bool, .{}));
        try std.testing.expect(origami_test_favicon_pixels(ui.native.id(contents.glyph), contents.icon, 1));
    }
    // Dropping the separate tab before the linked one makes them siblings.
    origami_tab_drag_hover(w.strip_doc, separate, w.tabLayout().x(1));
    try std.testing.expect(origami_tab_drag_drop(w.strip_doc, separate, null));
    try expectTrail(w, &.{ 0, 1, 1 });
    const first = w.tabs.items[1].cell.?.contents;
    const second = w.tabs.items[2].cell.?.contents;
    try std.testing.expectEqual(first.glyph.frame(), second.glyph.frame());
    try std.testing.expectEqual(first.title.view().frame(), second.title.view().frame());
}

fn testTabTrails() !void {
    const w = try makeWindowWithInitial(null, null, true);
    defer closeWindow(w);
    const root = o.retain(w.selected().?.id);
    defer o.release(root);
    const child = o.retain(try w.addLinkTab(root, null, false));
    defer o.release(child);
    const grandchild = o.retain(try w.addLinkTab(child, null, false));
    defer o.release(grandchild);
    const sibling = o.retain(try w.addLinkTab(root, null, false));
    defer o.release(sibling);
    const other = o.retain(try w.store.add(.web, null, false));
    defer o.release(other);
    try w.sync();
    for (w.tabs.items, [_]Id{ root, child, grandchild, sibling, other }) |tab, id| try std.testing.expect(eq(tab.id, id));
    // Horizontal tabs have no trails.
    try std.testing.expect(!w.vertical_tabs and !w.trailsShown());
    for (w.tabs.items) |tab| try std.testing.expectEqual(@as(usize, 0), tab.cell.?.depth);
    // Trails live in the sidebar: the tab bar menu's Trails item turns them on and shows vertical tabs.
    const menu = send(w.strip_doc, "menu", Id, .{});
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), menu);
    const trails_item = send(menu, "itemWithTitle:", Id, .{str("Trails")});
    try std.testing.expect(trails_item != null);
    send(menu, "performActionForItemAtIndex:", void, .{send(menu, "indexOfItem:", isize, .{trails_item})});
    try std.testing.expectEqual(@as(isize, 1), send(trails_item, "state", isize, .{}));
    try std.testing.expect(w.vertical_tabs and w.trailsShown());
    try std.testing.expectEqualStrings("1", o.text(try w.store.db.setting("tabs.trails")));
    try expectTrail(w, &.{ 0, 1, 2, 1, 0 });
    try expectFolds(w, &.{ .none, .none, .none, .none, .none });
    for (w.tabs.items, [_][]const u8{ "Hacker News", "Show HN: A browser with trails", "Comments on the trails launch", "Ask HN: How do you manage tabs?", "Zig Language Reference" }) |tab, title| {
        o.release(tab.title);
        tab.title = o.retain(str(title));
        w.updateTabMetadata(tab);
    }
    try sidebarGolden(w, "trails", null);

    // A trail's fold control shows, in place of the favicon, while the pointer
    // is over the trail: the tab that opened it or any tab in it.
    const grandchild_root = ui.native.id(w.tabs.items[2].cell.?.root);
    send(grandchild_root, "mouseEntered:", void, .{@as(Id, null)});
    try expectFolds(w, &.{ .open, .open, .none, .none, .none });
    for (w.tabs.items, 0..) |tab, i| {
        const cell = tab.cell.?;
        try std.testing.expectEqual(i < 2, !send(ui.native.id(cell.trail), "isHidden", bool, .{}));
        try std.testing.expectEqual(i < 2, send(ui.native.id(cell.contents.glyph), "isHidden", bool, .{}));
        const glyph = cell.contents.glyph.frame();
        const trail = cell.trail.view().frame();
        try std.testing.expectApproxEqAbs(glyph.origin.x + glyph.size.width / 2, trail.origin.x + trail.size.width / 2, 0.001);
        try std.testing.expect(cell.contents.title.view().frame().origin.x >= trail.origin.x + trail.size.width);
    }
    try std.testing.expect(!send(ui.native.id(w.tabs.items[2].cell.?.close), "isHidden", bool, .{}));
    try sidebarGolden(w, "trails-hover", grandchild_root);
    try expectFolds(w, &.{ .open, .open, .none, .none, .none });
    send(grandchild_root, "mouseExited:", void, .{@as(Id, null)});
    try expectFolds(w, &.{ .none, .none, .none, .none, .none });
    for (w.tabs.items) |tab| try std.testing.expect(!send(ui.native.id(tab.cell.?.contents.glyph), "isHidden", bool, .{}));
    // The gaps between a trail's tabs belong to it too, so the controls stay
    // put while the pointer moves from tab to tab, and go when it leaves.
    try pointTrailGap(w, 2);
    try expectFolds(w, &.{ .open, .open, .none, .none, .none });
    try pointTrailGap(w, 1);
    try expectFolds(w, &.{ .open, .none, .none, .none, .none });
    try pointTrailGap(w, 4);
    try expectFolds(w, &.{ .none, .none, .none, .none, .none });
    try pointTrailGap(w, 2);
    app.origami_tab_strip_pointer(w.strip_doc, .{}, false);
    try expectFolds(w, &.{ .none, .none, .none, .none, .none });
    // Over the tab that opened a trail, the trails it is in show theirs.
    const child_root = ui.native.id(w.tabs.items[1].cell.?.root);
    send(child_root, "mouseEntered:", void, .{@as(Id, null)});
    try expectFolds(w, &.{ .open, .open, .none, .none, .none });
    send(child_root, "mouseExited:", void, .{@as(Id, null)});
    const root_cell = ui.native.id(w.tabs.items[0].cell.?.root);
    send(root_cell, "mouseEntered:", void, .{@as(Id, null)});
    try expectFolds(w, &.{ .open, .none, .none, .none, .none });
    send(root_cell, "mouseExited:", void, .{@as(Id, null)});

    // Folding a trail hides it, and the rows below move up.
    send(child_root, "mouseEntered:", void, .{@as(Id, null)});
    try testClick(ui.native.id(w.tabs.items[1].cell.?.trail));
    try std.testing.expect(w.tabs.items[1].collapsed);
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT collapsed FROM tabs WHERE id=?", &.{value(child)}));
    try expectTrail(w, &.{ 0, 1, null, 1, 0 });
    // A folded trail's control points right. (A hidden test window forgets
    // the pointer on every layout, so hover again.)
    send(child_root, "mouseEntered:", void, .{@as(Id, null)});
    try expectFolds(w, &.{ .open, .folded, .none, .none, .none });
    try sidebarGolden(w, "trails-folded", child_root);
    try expectFolds(w, &.{ .open, .folded, .none, .none, .none });
    send(child_root, "mouseExited:", void, .{@as(Id, null)});
    // Next Tab skips the folded tab.
    try w.store.select(child);
    try w.sync();
    try perform(w, .next_tab);
    try std.testing.expect(eq(w.selected().?.id, sibling));
    // Selecting a tab inside a folded trail unfolds it.
    try w.store.select(grandchild);
    try w.sync();
    try std.testing.expect(!w.tabs.items[1].collapsed);
    try expectTrail(w, &.{ 0, 1, 2, 1, 0 });
    // Folding away the selected tab selects the tab whose trail it was in.
    try app.toggleTrail(w, 1);
    try std.testing.expect(eq(w.selected().?.id, child));
    try expectTrail(w, &.{ 0, 1, null, 1, 0 });
    // Opening a tab from a folded trail unfolds it.
    const opened = o.retain(try w.addLinkTab(child, null, false));
    defer o.release(opened);
    try w.sync();
    try std.testing.expect(!w.tabs.items[1].collapsed);
    try expectTrail(w, &.{ 0, 1, 2, 2, 1, 0 });
    // Closing a tab moves the tabs it opened up a level.
    try w.store.close(child);
    try w.sync();
    try expectTrail(w, &.{ 0, 1, 1, 1, 0 });

    // A tab dropped into a trail joins it; dropped below the last row it is at the top level.
    origami_tab_drag_hover(w.strip_doc, other, w.tabLayout().x(1));
    try std.testing.expectEqual(@as(usize, 1), w.tab_drop_slot);
    try std.testing.expect(origami_tab_drag_drop(w.strip_doc, other, null));
    try std.testing.expect(eq(w.tabs.items[1].id, other));
    try std.testing.expect(eqText(try w.store.db.string("SELECT source_tab_id FROM tabs WHERE id=?", &.{value(other)}), o.text(root)));
    try expectTrail(w, &.{ 0, 1, 1, 1, 1 });
    origami_tab_drag_hover(w.strip_doc, other, w.tabLayout().x(4) + tab_strip.row_height + 10);
    try std.testing.expect(origami_tab_drag_drop(w.strip_doc, other, null));
    try std.testing.expect(eq(w.tabs.items[4].id, other));
    try expectTrail(w, &.{ 0, 1, 1, 1, 0 });

    // A dragged tab carries its trail, folded into it while it moves.
    origami_tab_drag_begin(w.strip_doc, root);
    try expectTrail(w, &.{ 0, null, null, null, 0 });
    origami_tab_drag_hover(w.strip_doc, root, w.tabLayout().x(1) + tab_strip.row_height + 10);
    try std.testing.expectEqual(@as(usize, 2), w.tab_drop_slot);
    try std.testing.expect(origami_tab_drag_drop(w.strip_doc, root, null));
    origami_tab_drag_source_end(w.strip_doc);
    try std.testing.expect(eq(w.tabs.items[0].id, other) and eq(w.tabs.items[1].id, root));
    try expectTrail(w, &.{ 0, 0, 1, 1, 1 });
    try std.testing.expect(!w.tabs.items[1].collapsed);
    // A drag that ends without a drop unfolds the trail where it was.
    origami_tab_drag_begin(w.strip_doc, root);
    try expectTrail(w, &.{ 0, 0, null, null, null });
    origami_tab_drag_source_end(w.strip_doc);
    try expectTrail(w, &.{ 0, 0, 1, 1, 1 });
    // Moved to another window, the trail goes along, and comes back the same way.
    try moveTab(w, 1);
    const moved_window = app.windows.items[app.windows.items.len - 1];
    try std.testing.expect(moved_window != w and eq(moved_window.tabs.items[0].id, root));
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    try expectTrail(moved_window, &.{ 0, 1, 1, 1 });
    try moveTabTo(moved_window, 0, w, 0, false, null);
    try std.testing.expect(eq(w.tabs.items[0].id, root));
    try expectTrail(w, &.{ 0, 1, 1, 1, 0 });

    // Folded trails stay folded but show in full without trails.
    try app.toggleTrail(w, 0);
    try expectTrail(w, &.{ 0, null, null, null, 0 });
    try w.setVerticalTabs(false);
    try std.testing.expect(!w.trailsShown());
    for (w.tabs.items) |tab| {
        try std.testing.expectEqual(@as(usize, 0), tab.cell.?.depth);
        try std.testing.expect(!send(ui.native.id(tab.cell.?.root), "isHidden", bool, .{}));
    }
    try std.testing.expectEqual(@as(usize, 5), w.tabLayout().count);
    try w.setVerticalTabs(true);
    try expectTrail(w, &.{ 0, null, null, null, 0 });
    try w.setTrails(false);
    try expectTrail(w, &.{ 0, 0, 0, 0, 0 });
    try std.testing.expect(w.vertical_tabs);
    try std.testing.expect(origami_test_desktop_isolated());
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
    try std.testing.expectApproxEqAbs(old_x + tab_strip.max_width, neighbor.cell.?.root.frame().origin.x, 0.00001);
    try expectFittingTabs(w);
    if (tab_motion.enabled()) {
        const layer = send(ui.native.id(added.cell.?.root), "layer", Id, .{});
        const expansion = send(layer, "animationForKey:", Id, .{str("origami.tab-size")});
        try std.testing.expect(expansion != null);
        try std.testing.expectEqual(tab_cell.opening_width, send(send(expansion, "fromValue", Id, .{}), "rectValue", o.Rect, .{}).size.width);
        try std.testing.expectEqual(@as(f64, 234), send(send(expansion, "toValue", Id, .{}), "rectValue", o.Rect, .{}).size.width);
        const icon_layer = send(ui.native.id(added.cell.?.contents.glyph), "layer", Id, .{});
        const icon_appear = send(icon_layer, "animationForKey:", Id, .{str("origami.tab-appear")});
        try std.testing.expect(icon_appear != null);
        const reveal = send(added.cell.?.contents.title_mask, "animationForKey:", Id, .{str("origami.tab-title-reveal")});
        try std.testing.expect(reveal != null);
        try std.testing.expectEqual(@as(f64, 0), send(send(reveal, "fromValue", Id, .{}), "doubleValue", f64, .{}));
        try std.testing.expect(send(reveal, "beginTime", f64, .{}) > 0);
        try std.testing.expectEqual(o.Point{}, send(added.cell.?.contents.title_mask, "anchorPoint", o.Point, .{}));
        const neighbor_layer = send(ui.native.id(neighbor.cell.?.root), "layer", Id, .{});
        try std.testing.expect(send(neighbor_layer, "animationForKey:", Id, .{str("origami.tab-position")}) != null);
    }
    // Metadata updates must preserve the in-flight insertion and title animations.
    w.updateTabMetadata(added);
    if (tab_motion.enabled()) try std.testing.expect(send(added.cell.?.contents.title_mask, "animationForKey:", Id, .{str("origami.tab-title-reveal")}) != null);
    try std.testing.expectEqual(@as(f64, 234), added.cell.?.root.frame().size.width);
    try std.testing.expect(origami_test_desktop_isolated());
}

fn testTabInsertion() !void {
    const other_window = try makeWindow(null, null);
    defer closeWindow(other_window);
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
    const old_appearance = o.retain(send(app.application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(app.application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_current);
        o.release(old_appearance);
    }
    const caption_box = native_ui.view("OrigamiView", o.rect(0, 41, 1180, 71));
    native_ui.add(w.root, caption_box);
    o.release(caption_box);
    const caption = ui.label(v(caption_box), .{ .frame = o.rect(20, 10, 1100, 22), .font_size = 14, .weight = .medium });
    const detail = ui.label(v(caption_box), .{ .frame = o.rect(20, 36, 1100, 20), .font_size = 12, .color = .secondary });
    for ([_][]const u8{ "dark", "light" }) |appearance_name| {
        const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (std.mem.eql(u8, appearance_name, "dark")) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
        send(app.application, "setAppearance:", void, .{appearance});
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
            const first_menu = origami_test_context_menu(source.web, null, a.url("about:blank#first"), false);
            defer o.release(first_menu);
            send(first_menu, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
            try std.testing.expectEqual(@as(usize, 13), w.tabs.items.len);
            const first = w.tabs.items[6];
            if (tab_motion.enabled()) {
                const root_layer = send(ui.native.id(first.cell.?.root), "layer", Id, .{});
                const expansion = send(root_layer, "animationForKey:", Id, .{str("origami.tab-size")});
                try std.testing.expect(expansion != null);
                const from = send(send(expansion, "fromValue", Id, .{}), "rectValue", o.Rect, .{});
                try std.testing.expectApproxEqAbs(@min(tab_cell.opening_width, first.cell.?.root.frame().size.width), from.size.width, 0.00001);
                try std.testing.expect(send(first.cell.?.contents.title_mask, "animationForKey:", Id, .{str("origami.tab-title-reveal")}) != null);
            }
            try std.testing.expectEqualStrings("about:blank#first", o.text(first.url));
            try std.testing.expect(w.tabs.items[7] == next);
            try expectFittingTabs(w);
            const second_menu = origami_test_context_menu(source.web, null, a.url("about:blank#second"), false);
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
            first.cell.?.contents.title.setText("First opened link — stays first");
            second.cell.?.contents.title.setText("Second opened link — follows first");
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
    try std.testing.expect(origami_test_link_policy(source.web, a.url("about:blank#command"), command));
    const first = w.tabs.items[6];
    try std.testing.expectEqualStrings("about:blank#command", o.text(first.url));
    try std.testing.expect(w.selected() == source);
    try w.store.select(w.tabs.items[0].id);
    try w.sync();
    try std.testing.expect(origami_test_link_policy(source.web, a.url("about:blank#foreground"), command | shift));
    try std.testing.expectEqualStrings("about:blank#foreground", o.text(w.tabs.items[7].url));
    try std.testing.expect(w.selected() == w.tabs.items[7]);
    const configuration = o.new("WKWebViewConfiguration");
    defer o.release(configuration);
    const popup = send(app.delegate, "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:", Id, .{ source.web, configuration, @as(Id, null), @as(Id, null) });
    try std.testing.expect(popup != null and w.tabs.items[8].web == popup);
    try std.testing.expect(w.tabs.items[6] == first and w.tabs.items[9] == next);
    try std.testing.expectEqualStrings(o.text(source.id), o.text(try w.store.db.string("SELECT source_tab_id FROM tabs WHERE id=?", &.{value(w.tabs.items[8].id)})));
    // A middle click on a link is a Command-click; a plain click stays in its tab.
    const foreground = w.selected();
    try std.testing.expect(origami_test_middle_link_policy(source.web, a.url("about:blank#middle"), 0));
    try std.testing.expectEqualStrings("about:blank#middle", o.text(w.tabs.items[9].url));
    try std.testing.expect(w.selected() == foreground and w.tabs.items[10] == next);
    try std.testing.expect(origami_test_middle_link_policy(source.web, a.url("about:blank#middle-foreground"), shift));
    try std.testing.expectEqualStrings("about:blank#middle-foreground", o.text(w.tabs.items[10].url));
    try std.testing.expect(w.selected() == w.tabs.items[10] and w.tabs.items[11] == next);
    try std.testing.expect(!origami_test_link_policy(source.web, a.url("about:blank#plain"), 0));
    try std.testing.expect(!origami_test_link_policy(source.web, a.url("about:blank#plain"), shift));
    try std.testing.expect(w.tabs.items[11] == next);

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
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_link_policy(Id, Id, usize) bool;
extern "c" fn origami_test_middle_link_policy(Id, Id, usize) bool;
extern "c" fn origami_test_middle_click(Id, f64, f64) void;

test "a real middle click on a page link opens it in a background tab" {
    try runIsolated(testMiddleClickLink);
}

/// The policy tests above name the middle button as WebKit does. This one
/// holds WebKit to that: a real click, from the page's own link.
fn testMiddleClickLink() !void {
    const w = try makeWindow(null, a.url("about:blank"));
    w.dismissPalette();
    const source = w.selected().?;
    const web = source.web;
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<title>Links</title><a href='about:blank#middle' style='position:fixed;inset:0'>link</a>"), a.url("https://links.origami.test/") });
    try testWaitScript(web, "document.title === 'Links' && document.readyState === 'complete'");
    origami_test_middle_click(web, 100, 100);
    const deadline = model.now() + 8;
    while (w.tabs.items.len < 2 and model.now() < deadline) pump();
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expectEqualStrings("about:blank#middle", o.text(w.tabs.items[1].url));
    try std.testing.expectEqualStrings(o.text(source.id), o.text(w.tabs.items[1].source));
    // The page that was clicked keeps its document and the selection.
    try std.testing.expect(w.selected() == source);
    try testWaitScript(web, "document.title === 'Links' && location.href === 'https://links.origami.test/'");
}
extern "c" fn origami_test_playback_probe(Id) Id;
extern "c" fn origami_test_playback_ticks(Id) usize;

/// Loads the test video in the selected tab and returns once it plays: its page
/// says so, WebKit says that the tab makes sound, and the page's timer has run.
/// A busy Mac can be slow to start a video, and WebKit may refuse or pause one
/// that it was asked to play too early, so a paused video is asked again.
fn testPlayingVideo(w: *Window, port: c_int) !Id {
    const tab = w.selected().?;
    w.ensureWebView(tab);
    const probe = origami_test_playback_probe(tab.web);
    errdefer o.release(probe);
    var buffer: [128]u8 = undefined;
    try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/playback", .{port})));
    try w.sync();
    try waitForPath(tab.web, "/playback");
    o.release(try testJavaScript(tab.web, "video.volume=0.01; video.play().catch(e => window.playbackError=String(e)); true"));
    const deadline = model.now() + 20;
    var asked = model.now();
    while (model.now() < deadline) {
        const result = try testJavaScript(tab.web, "!video.paused && video.currentTime > 0.1 && video.videoWidth > 0");
        const playing = send(result, "boolValue", bool, .{});
        o.release(result);
        if (playing and send(tab.web, "_isPlayingAudio", bool, .{}) and origami_test_playback_ticks(probe) > 1) return probe;
        if (model.now() > asked + 2) {
            asked = model.now();
            o.release(try testJavaScript(tab.web, "if (video.paused) video.play().catch(e => window.playbackError=String(e)); true"));
        }
        pump();
    }
    const state = testJavaScript(tab.web, "JSON.stringify({paused:video.paused,time:video.currentTime,width:video.videoWidth,ready:video.readyState,network:video.networkState,error:video.error && video.error.message,refused:window.playbackError})") catch null;
    defer o.release(state);
    std.debug.print("The test video did not start: {s}; tab makes sound={}, timer ran {d} times\n", .{ o.text(state), send(tab.web, "_isPlayingAudio", bool, .{}), origami_test_playback_ticks(probe) });
    return error.VideoDidNotStart;
}

test "direct video URLs play inline and support context downloads" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    app.download_manager = .{ .db = app.database.?, .delegate = app.delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    defer {
        app.download_manager.?.deinit();
        app.download_manager = null;
    }
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        w.dismissPalette();
        try w.store.db.setSetting("downloads.directory", a.absolute(directory));
        var buffer: [160]u8 = undefined;
        const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/playback.mp4", .{port}));
        const tab = w.selected().?;
        try load(w, tab, url);
        try w.sync();
        try waitForPath(tab.web, "/playback.mp4");
        try testWaitScript(tab.web, "!!document.querySelector('video') && document.querySelector('video').videoWidth > 0");
        try testWaitScript(tab.web, "!document.querySelector('video').paused && document.querySelector('video').currentTime > 0.1");
        try std.testing.expect(w.selected() == tab);
        try testWaitScript(tab.web, "document.querySelector('video').controls");
        // Exercise the same real WKDownload and delegate callback used by
        // WebKit's preserved Download Video context-menu action.
        try std.testing.expect(origami_test_context_download(tab.web, url));
        const deadline = model.now() + 10;
        while (try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}) == 0 and model.now() < deadline) pump();
        try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}));
        const destination = a.url(o.text(try w.store.db.string("SELECT destination FROM downloads WHERE status='completed'", &.{})));
        const saved = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{destination});
        const original = send(o.cls("NSData"), "dataWithContentsOfFile:", Id, .{str("test/fixtures/playback.mp4")});
        try std.testing.expect(saved != null and send(saved, "isEqualToData:", bool, .{original}));
        try std.testing.expectEqualStrings("/playback.mp4", o.text(send(send(tab.web, "URL", Id, .{}), "path", Id, .{})));
        try w.store.db.execute("DELETE FROM settings WHERE key='downloads.directory'", &.{});
    }
}

test "closing playing tabs and windows stops media and renderer activity" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        for (0..3) |route| {
            const w = try makeWindowMode(null, null, true, mode, null);
            defer closeWindow(w);
            const probe = try testPlayingVideo(w, port);
            defer o.release(probe);
            const tab = w.selected().?;
            // A snapshot, inspector, native event, or another client may still
            // retain the view. Closing must dispose of the page independently.
            const web = o.retain(tab.web);
            defer o.release(web);
            defer if (!send(web, "_isClosed", bool, .{})) send(web, "_close", void, .{}); // Stop the fixture even on regression failure.
            if (route == 0) {
                try std.testing.expect(try testShortcut(w, "w", command, 13));
            } else if (route == 1) {
                _ = try w.store.add(.web, a.url("about:blank#survivor"), true);
                try w.sync();
                try testCloseClick(tab.cell.?);
                try std.testing.expect(w.tabs.items.len == 1);
                const alive = try testJavaScript(w.web(), "'alive'");
                defer o.release(alive);
                try std.testing.expectEqualStrings("alive", o.text(alive));
            } else {
                send(w.native, "performClose:", void, .{@as(Id, null)});
                try std.testing.expect(w.closed);
            }
            // Allow already-delivered IPC to drain, then observe a full second.
            const drain = model.now() + 0.2;
            while (model.now() < drain) pump();
            const ticks = origami_test_playback_ticks(probe);
            const deadline = model.now() + 1;
            while (model.now() < deadline) pump();
            try std.testing.expectEqual(ticks, origami_test_playback_ticks(probe));
            try std.testing.expect(send(web, "_isClosed", bool, .{}));
            try std.testing.expect(!send(web, "_isPlayingAudio", bool, .{}));
            var evaluation = Evaluation{};
            origami_evaluate(web, str("'still running'"), &evaluation, evaluated);
            const evaluated_by = model.now() + 5;
            while (!evaluation.done and model.now() < evaluated_by) pump();
            defer o.release(evaluation.result);
            try std.testing.expect(evaluation.done and evaluation.failed);
        }
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_gpu_connection_count(Id, ?*anyopaque, *const fn (?*anyopaque, isize) callconv(.c) void) void;
const ConnectionCount = struct {
    done: bool = false,
    value: isize = -1,
    fn counted(context: ?*anyopaque, connections: isize) callconv(.c) void {
        const self: *ConnectionCount = @ptrCast(@alignCast(context.?));
        self.* = .{ .done = true, .value = connections };
    }
};
fn testVideoTime(web: Id) !f64 {
    const result = try testJavaScript(web, "video.error ? -1 : video.currentTime");
    defer o.release(result);
    return send(result, "doubleValue", f64, .{});
}

test "recycling the GPU process keeps pages and playback running" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const w = try makeWindowMode(null, null, true, .regular, null);
    defer closeWindow(w);
    const probe = try testPlayingVideo(w, port);
    defer o.release(probe);
    const tab = w.selected().?;

    var views: std.ArrayList(Id) = .empty;
    defer views.deinit(alloc);
    collectWebViews(&views);
    try std.testing.expect(std.mem.indexOfScalar(Id, views.items, tab.web) != null);
    try std.testing.expect(gpu_process.busy(views.items));

    // Without a leak, every connection belongs to a web process WebKit counts.
    // Pages closed by earlier tests may take a moment to disconnect.
    var count = ConnectionCount{};
    const settled_by = model.now() + 10;
    while (model.now() < settled_by) {
        count = .{};
        origami_gpu_connection_count(tab.web, &count, ConnectionCount.counted);
        const counted_by = model.now() + 5;
        while (!count.done and model.now() < counted_by) pump();
        try std.testing.expect(count.done);
        if (count.value >= 1 and count.value <= gpu_process.webProcesses().?) break;
        pump();
    }
    try std.testing.expect(count.value >= 1);
    try std.testing.expect(count.value <= gpu_process.webProcesses().?);

    const page_process = send(tab.web, "_webProcessIdentifier", c_int, .{});
    const before = gpu_process.gpuProcess(tab.web) orelse return error.NoGPUProcess;
    try std.testing.expect(gpu_process.recycle(tab.web));
    const relaunched_by = model.now() + 10;
    while (model.now() < relaunched_by) {
        if (gpu_process.gpuProcess(tab.web)) |pid| if (pid != before) break;
        pump();
    }
    const after = gpu_process.gpuProcess(tab.web) orelse return error.NoGPUProcess;
    try std.testing.expect(after != before);
    // The page keeps its web process and its media element recovers.
    try std.testing.expectEqual(page_process, send(tab.web, "_webProcessIdentifier", c_int, .{}));
    // The fixture loops, so require playback to advance rather than grow.
    const settle = model.now() + 2;
    while (model.now() < settle) pump();
    const resumed = try testVideoTime(tab.web);
    const later_by = model.now() + 0.5;
    while (model.now() < later_by) pump();
    const later = try testVideoTime(tab.web);
    try std.testing.expect(resumed >= 0 and later >= 0 and later != resumed);
    const playing = try testJavaScript(tab.web, "!video.paused && !video.error");
    defer o.release(playing);
    try std.testing.expect(send(playing, "boolValue", bool, .{}));
    try std.testing.expect(origami_test_desktop_isolated());
}

test "closing a tab recycles a leaking GPU process once playback stops" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const saved = gpu_process.policy;
    defer gpu_process.policy = saved;
    defer gpu_process.enabled = false;
    // Without YouTube, treat every connection as stale. Only a busy tab defers.
    gpu_process.policy = .{ .soft = 0, .hard = std.math.maxInt(usize), .cooldown = 0, .recheck = 0.2 };
    gpu_process.enabled = true;
    const w = try makeWindowMode(null, null, true, .regular, null);
    defer closeWindow(w);
    const probe = try testPlayingVideo(w, port);
    defer o.release(probe);
    const survivor = w.selected().?;
    const closing_id = try w.store.add(.web, a.url("about:blank#closing"), true);
    try w.sync();
    const closing_tab = w.selected().?;
    try std.testing.expect(eq(closing_tab.id, closing_id));
    w.ensureWebView(closing_tab);
    const rendered = try testJavaScript(closing_tab.web, "document.body.style.background='red'; 1");
    o.release(rendered);
    const before = gpu_process.gpuProcess(survivor.web) orelse return error.NoGPUProcess;
    try w.store.close(closing_id);
    try w.sync();
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    // The check runs, but waits while the surviving tab plays audio.
    try std.testing.expect(send(survivor.web, "_isPlayingAudio", bool, .{}));
    const deferred_until = model.now() + gpu_process.check_delay + 1.5;
    while (model.now() < deferred_until) pump();
    try std.testing.expect(send(survivor.web, "_isPlayingAudio", bool, .{}));
    try std.testing.expectEqual(before, gpu_process.gpuProcess(survivor.web).?);
    // Once playback stops, a recheck recycles without another tab closing.
    o.release(try testJavaScript(survivor.web, "video.pause(); true"));
    const recycled_by = model.now() + 10;
    while (model.now() < recycled_by) {
        if (gpu_process.gpuProcess(survivor.web)) |pid| if (pid != before) break;
        pump();
    }
    const after = gpu_process.gpuProcess(survivor.web) orelse return error.NoGPUProcess;
    try std.testing.expect(after != before);
    const alive = try testJavaScript(survivor.web, "'alive'");
    defer o.release(alive);
    try std.testing.expectEqualStrings("alive", o.text(alive));
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_context_menu(Id, Id, Id, bool) Id;

fn pageSilenced(tab: *Tab) bool {
    return send(tab.web, "_mediaMutedState", isize, .{}) & 1 != 0;
}
fn hidden(view: ui.View) bool {
    return send(ui.native.id(view), "isHidden", bool, .{});
}
/// What a tab's menu holds while nothing records it and no extension adds
/// to it. A separator counts as an empty title.
const tab_menu_titles = [_][]const u8{ "Close Tab", "Close Other Tabs", "", "Move to New Window", "Copy Address", "", "Tab Color" };
fn expectMenuTitles(menu: Id, titles: []const []const u8) !void {
    try std.testing.expectEqual(titles.len, send(menu, "numberOfItems", usize, .{}));
    for (titles, 0..) |title, i| {
        const item = send(menu, "itemAtIndex:", Id, .{i});
        try std.testing.expectEqualStrings(title, if (send(item, "isSeparatorItem", bool, .{})) "" else o.text(send(item, "title", Id, .{})));
    }
}
fn tabMenuTitle(tab: *Tab, index: usize) []const u8 {
    const menu = send(ui.native.id(tab.cell.?.button), "menu", Id, .{});
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), menu);
    return o.text(send(send(menu, "itemAtIndex:", Id, .{index}), "title", Id, .{}));
}
fn chooseTabMenuItem(tab: *Tab, index: usize) void {
    const item = send(send(ui.native.id(tab.cell.?.button), "menu", Id, .{}), "itemAtIndex:", Id, .{index});
    _ = send(app.application, "sendAction:to:from:", bool, .{ send(item, "action", o.Sel, .{}), send(item, "target", Id, .{}), item });
}

test "an extension's recording silences every other tab and marks them" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    defer finishTestApplication();
    const Capture = struct {
        extern "c" fn origami_test_extension_capture(Id, Id, bool) void;
    };
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    app.extension_manager = origami_extensions_create(files.directory, app.website_data, extensionsChanged, extensionNavigate);
    try std.testing.expect(app.extension_manager != null);
    const w = try makeWindow(null, a.url("about:blank#recorded"));
    defer closeWindow(w);
    const recorded = w.selected().?;
    _ = try w.store.add(.web, a.url("about:blank#beside"), true);
    try w.sync();
    const beside = w.selected().?;
    var buffer: [128]u8 = undefined;
    try load(w, beside, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/playback", .{port})));
    try w.sync();
    try waitForPath(beside.web, "/playback");
    o.release(try testJavaScript(beside.web,
        \\window.audioContext=new AudioContext(); window.gain=audioContext.createGain(); gain.gain.value=0.001;
        \\window.osc=audioContext.createOscillator(); osc.connect(gain).connect(audioContext.destination);
        \\osc.start(); audioContext.resume(); true
    ));
    try testAudioIndicator(beside, true);
    const private = try makeWindowMode(null, a.url("about:blank#private"), true, .private, null);
    defer closeWindow(private);
    const secret = private.selected().?;
    app.syncExtensions();
    try std.testing.expect(recorded.web != null and secret.web != null);
    try std.testing.expect(!pageSilenced(recorded) and !pageSilenced(beside) and !pageSilenced(secret) and !gpu_process.recording);

    // Pictures alone: the tab says it is recorded, and every page still sounds.
    Capture.origami_test_extension_capture(app.extension_manager, recorded.id, false);
    try std.testing.expectEqual(page_contents.Capture.recorded, recorded.cell.?.contents.capture);
    try std.testing.expectEqual(page_contents.Capture.none, beside.cell.?.contents.capture);
    try std.testing.expect(!pageSilenced(beside) and !pageSilenced(secret) and gpu_process.recording);
    try std.testing.expectEqualStrings("Stop Recorder Recording", tabMenuTitle(recorded, 0));
    try std.testing.expectEqualStrings("Close Tab", tabMenuTitle(beside, 0));
    chooseTabMenuItem(recorded, 0);
    try std.testing.expectEqual(page_contents.Capture.none, recorded.cell.?.contents.capture);
    try std.testing.expect(!gpu_process.recording);
    try std.testing.expectEqualStrings("Close Tab", tabMenuTitle(recorded, 0));

    // Sound too: only the recorded tab may sound, in every window.
    Capture.origami_test_extension_capture(app.extension_manager, recorded.id, true);
    try std.testing.expect(!pageSilenced(recorded) and pageSilenced(beside) and pageSilenced(secret) and gpu_process.recording);
    const mark = &recorded.cell.?.contents;
    // The recorded tab shows its mark although it plays nothing.
    try std.testing.expect(!mark.playing_audio and mark.capture == .recorded and !hidden(mark.audio) and !hidden(mark.capture_button.?.view()));
    try std.testing.expectEqualStrings("Recorder is recording this tab", o.text(send(ui.native.id(mark.capture_button.?), "toolTip", Id, .{})));
    try std.testing.expectEqualStrings("Being recorded", o.text(send(ui.native.id(recorded.cell.?.button), "accessibilityValue", Id, .{})));
    // A silenced page still counts as playing, so its tab can say that it is muted.
    const muted = &beside.cell.?.contents;
    try std.testing.expect(send(beside.web, "_isPlayingAudio", bool, .{}) and muted.playing_audio and muted.capture == .silenced and !hidden(muted.audio));
    try std.testing.expectEqualStrings("Muted while Recorder records another tab", o.text(send(ui.native.id(muted.capture_button.?), "toolTip", Id, .{})));
    try std.testing.expectEqualStrings("Muted during a recording", o.text(send(ui.native.id(beside.cell.?.button), "accessibilityValue", Id, .{})));
    // The mark answers a click itself; the rest of the tab still selects it.
    const cell = &beside.cell.?;
    const slot = muted.audio.frame();
    const origin = cell.root.frame().origin;
    try std.testing.expect(send(ui.native.id(cell.root), "hitTest:", Id, .{o.Point{ .x = origin.x + slot.origin.x + slot.size.width / 2, .y = origin.y + 15 }}) == ui.native.id(muted.capture_button.?));
    // Hovered now: the mark made way for close, and answers where it moved.
    const shown = muted.audio.frame();
    try std.testing.expect(shown.origin.x < slot.origin.x);
    try std.testing.expect(send(ui.native.id(cell.root), "hitTest:", Id, .{o.Point{ .x = origin.x + shown.origin.x + shown.size.width / 2, .y = origin.y + 15 }}) == ui.native.id(muted.capture_button.?));
    try std.testing.expect(send(ui.native.id(cell.root), "hitTest:", Id, .{o.Point{ .x = origin.x + shown.origin.x - 12, .y = origin.y + 15 }}) != ui.native.id(muted.capture_button.?));
    send(ui.native.id(cell.root), "mouseExited:", void, .{@as(Id, null)});
    // A silent tab that plays nothing shows no mark.
    try std.testing.expect(secret.cell.?.contents.capture == .silenced and hidden(secret.cell.?.contents.audio) and hidden(secret.cell.?.contents.capture_button.?.view()));

    // Tabs opened during the recording are silent from the start.
    _ = try w.store.add(.web, a.url("about:blank#late"), true);
    try w.sync();
    const late = w.selected().?;
    _ = try private.store.add(.web, a.url("about:blank#late-private"), true);
    try private.sync();
    try std.testing.expect(late != beside and late.web != null and pageSilenced(late) and pageSilenced(private.selected().?));

    // What the user can do about it, from any tab's menu.
    try std.testing.expectEqualStrings("Unmute This Tab and Record It Too", tabMenuTitle(beside, 0));
    try std.testing.expectEqualStrings("Stop Recorder Recording", tabMenuTitle(beside, 1));
    try std.testing.expectEqualStrings("Close Tab", tabMenuTitle(beside, 3));
    try std.testing.expectEqualStrings("Stop Recorder Recording", tabMenuTitle(recorded, 0));
    try std.testing.expectEqualStrings("Stop Recorder Recording", tabMenuTitle(secret, 0));
    try std.testing.expectEqualStrings("Close Tab", tabMenuTitle(secret, 2));
    chooseTabMenuItem(beside, 0);
    try std.testing.expect(!pageSilenced(beside) and muted.capture == .recorded and pageSilenced(late) and pageSilenced(secret));
    try std.testing.expectEqualStrings("Recorder is recording the sound of this tab too", o.text(send(ui.native.id(muted.capture_button.?), "toolTip", Id, .{})));
    try std.testing.expectEqualStrings("Mute This Tab Again", tabMenuTitle(beside, 0));
    chooseTabMenuItem(beside, 0);
    try std.testing.expect(pageSilenced(beside) and muted.capture == .silenced);
    try std.testing.expectEqualStrings("Unmute This Tab and Record It Too", tabMenuTitle(beside, 0));
    chooseTabMenuItem(beside, 0);
    try std.testing.expect(!pageSilenced(beside));

    // Stopping, here from a private tab, lets every page sound and forgets who was let in.
    _ = tabMenuTitle(secret, 0);
    chooseTabMenuItem(secret, 0);
    try std.testing.expect(!pageSilenced(recorded) and !pageSilenced(beside) and !pageSilenced(late) and !pageSilenced(secret) and !gpu_process.recording);
    try std.testing.expect(mark.capture == .none and hidden(mark.audio) and muted.capture == .none and !hidden(muted.audio) and hidden(muted.capture_button.?.view()));
    try std.testing.expectEqualStrings("Playing audio", o.text(send(ui.native.id(beside.cell.?.button), "accessibilityValue", Id, .{})));
    try std.testing.expectEqualStrings("Close Tab", tabMenuTitle(beside, 0));
    Capture.origami_test_extension_capture(app.extension_manager, recorded.id, true);
    try std.testing.expect(pageSilenced(beside) and muted.capture == .silenced);
    try w.store.db.execute("UPDATE tab_focus SET last_active_at=0 WHERE tab_id=?", &.{value(recorded.id)});
    try w.attach();
    try std.testing.expect(send(recorded.web, "superview", Id, .{}) == w.content);
    try std.testing.expectEqualStrings("Stop Recorder Recording", tabMenuTitle(recorded, 0));

    // What the runtime has Origami tell the user when macOS lets it record no sound.
    try std.testing.expect(try performExtensionNavigation(8, w.native, recorded.id, str("macOS does not let Origami record sound, so Recorder cannot record this tab. Allow Origami under System Settings › Privacy & Security › Screen & System Audio Recording, then start the recording again.")) == null);
    try std.testing.expect(w.dialog != null and w.dialog.?.kind == .notice and send(w.dialog_ui.?.view(), "frame", o.Rect, .{}).size.height > 170 and w.dialog_ui.?.click("OK"));
    try std.testing.expect(w.dialog == null);

    // Extensions that stop in mid-recording leave no tab silent, release expired background views, and strip capture menu items.
    stopExtensions();
    try std.testing.expect(!pageSilenced(beside) and !pageSilenced(secret) and muted.capture == .none and mark.capture == .none and !gpu_process.recording);
    try std.testing.expect(send(recorded.web, "superview", Id, .{}) == null);
    try std.testing.expectEqualStrings("Close Tab", tabMenuTitle(recorded, 0));
    try std.testing.expect(origami_test_desktop_isolated());
}

fn testAudioIndicator(tab: *Tab, playing: bool) !void {
    const deadline = model.now() + 8;
    while ((tab.cell.?.contents.playing_audio != playing or send(tab.web, "_isPlayingAudio", bool, .{}) != playing) and model.now() < deadline) pump();
    try std.testing.expectEqual(playing, send(tab.web, "_isPlayingAudio", bool, .{}));
    try std.testing.expectEqual(playing, tab.cell.?.contents.playing_audio);
    try std.testing.expectEqual(!playing, send(ui.native.id(tab.cell.?.contents.audio), "isHidden", bool, .{}));
    try std.testing.expectEqualStrings(if (playing) "Playing audio" else "", o.text(send(ui.native.id(tab.cell.?.button), "accessibilityValue", Id, .{})));
}

test "tab audio indicator follows real playback in background and moved tabs" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        try std.testing.expect(!w.selected().?.cell.?.contents.playing_audio);
        const probe = try testPlayingVideo(w, port);
        defer o.release(probe);
        const tab = w.selected().?;
        try testAudioIndicator(tab, true);
        const cell = &tab.cell.?;
        for ([_]f64{ 234, 90, 56, 50, 24, 8 }) |width| {
            cell.layout(.{ .count = 1, .width = width, .gap = 0 }, false);
            const root = ui.native.id(cell.root);
            const frame = cell.root.frame();
            // While close shows, the speaker stays clear of it and of the favicon:
            // close follows it on a wide tab and takes the favicon's place on a narrow one.
            send(root, "mouseEntered:", void, .{@as(Id, null)});
            const audio = cell.contents.audio.frame();
            const glyph = cell.contents.glyph.frame();
            const close = cell.close.view().frame();
            try std.testing.expect(audio.origin.x >= glyph.origin.x + glyph.size.width);
            if (width >= tab_cell.trailing_close_width) {
                try std.testing.expect(audio.origin.x + audio.size.width <= close.origin.x);
            } else try std.testing.expect(audio.origin.x >= close.origin.x + close.size.width);
            try std.testing.expect(audio.origin.x + audio.size.width <= width);
            // The speaker is decoration: clicking its slot still selects the tab,
            // and showing close must not hide it.
            const hit = send(root, "hitTest:", Id, .{o.Point{ .x = frame.origin.x + audio.origin.x + audio.size.width / 2, .y = frame.origin.y + 15 }});
            try std.testing.expect(hit == ui.native.id(cell.button));
            try std.testing.expect(!send(ui.native.id(cell.contents.audio), "isHidden", bool, .{}));
            send(root, "mouseExited:", void, .{@as(Id, null)});
            if (width >= 90) {
                const title = cell.contents.title.view().frame();
                try std.testing.expect(title.origin.x + title.size.width < cell.contents.audio.frame().origin.x);
            }
        }
        w.layoutTabs();
        if (getenv("ORIGAMI_SNAPSHOT")) |path| {
            var buffer: [1024]u8 = undefined;
            try snapshotRegion(w.root, o.rect(0, 0, native_ui.bounds(w.root).size.width, 50), try std.fmt.bufPrint(&buffer, "{s}.{s}-audio.png", .{ std.mem.span(path), @tagName(mode) }));
        }
        _ = try w.store.add(.web, a.url("about:blank#silent"), true);
        try w.sync();
        try std.testing.expect(!w.selected().?.cell.?.contents.playing_audio);
        try testAudioIndicator(tab, true);
        // No explicit render/sync calls: each transition must arrive through KVO.
        for ([_]struct { script: []const u8, playing: bool }{
            .{ .script = "video.pause(); true", .playing = false },
            .{ .script = "video.play(); true", .playing = true },
            .{ .script = "video.muted=true; true", .playing = false },
            .{ .script = "video.muted=false; true", .playing = true },
            .{ .script = "video.volume=0; true", .playing = false },
            // WebKit can suspend silent video in an unordered/background view.
            .{ .script = "video.pause(); video.volume=0.01; video.play(); true", .playing = true },
            .{ .script = "video.loop=false; video.currentTime=video.duration-0.1; true", .playing = false },
            .{ .script = "video.loop=true; video.currentTime=0; video.play(); true", .playing = true },
        }) |transition| {
            errdefer {
                const state = testJavaScript(tab.web, "JSON.stringify({paused:video.paused,muted:video.muted,time:video.currentTime,ended:video.ended,error:window.playbackError})") catch null;
                defer o.release(state);
                std.debug.print("Audio transition failed ({s}): {s}; state={s}\n", .{ @tagName(mode), transition.script, o.text(state) });
            }
            o.release(try testJavaScript(tab.web, transition.script));
            try testAudioIndicator(tab, transition.playing);
        }
        try moveTab(w, 0);
        const moved = forWeb(tab.web).?.window;
        defer closeWindow(moved);
        try std.testing.expect(moved != w and moved.mode == mode);
        try testAudioIndicator(tab, true);
        o.release(try testJavaScript(tab.web, "video.pause(); true"));
        try testAudioIndicator(tab, false);
        // Web Audio has no <audio>/<video> play event; the native state must
        // still identify it, including when the context belongs to a subframe.
        o.release(try testJavaScript(tab.web,
            \\window.frame=document.createElement('iframe'); document.body.append(frame);
            \\window.audioContext=new frame.contentWindow.AudioContext();
            \\window.osc=audioContext.createOscillator(); window.gain=audioContext.createGain();
            \\gain.gain.value=0.001; osc.connect(gain).connect(audioContext.destination);
            \\osc.start(); audioContext.resume(); true
        ));
        try testAudioIndicator(tab, true);
        try load(moved, tab, a.url("about:blank#navigated"));
        try waitForPath(tab.web, "");
        try std.testing.expectEqualStrings("about:blank#navigated", a.absolute(send(tab.web, "URL", Id, .{})));
        try testAudioIndicator(tab, false);
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_context_media_menu(Id, Id, Id, Id, Id, isize, bool) Id;
extern "c" fn origami_test_clipboard_install(bool) void;
extern "c" fn origami_test_inspector_guard_ready() bool;
extern "c" fn origami_test_inspector_presentation_attempted() bool;

fn testWaitScript(web: Id, expression: []const u8) !void {
    const deadline = model.now() + 10;
    while (model.now() < deadline) {
        const result = testJavaScript(web, expression) catch {
            pump();
            continue;
        };
        defer o.release(result);
        if (send(result, "boolValue", bool, .{})) return;
        pump();
    }
    std.debug.print("Internal page timed out: {s}\n", .{expression});
    return error.InternalPageTimeout;
}
fn testInternalRequest(web: Id, method: []const u8, params: []const u8) !Id {
    try testWaitScript(web, "typeof window.__origamiDocument === 'string' && typeof window.__origamiChanged === 'function'");
    // Test inputs here are source-controlled JSON or decimal visit IDs.
    var buffer: [4096]u8 = undefined;
    const script = try std.fmt.bufPrint(&buffer, "window.testReply=null;webkit.messageHandlers.origami.postMessage({{version:1,id:'native-test',document:window.__origamiDocument,method:'{s}',params:{s}}}).then(r=>window.testReply=r,e=>window.testReply={{error:{{message:String(e)}}}});true", .{ method, params });
    o.release(try testJavaScript(web, script));
    try testWaitScript(web, "window.testReply !== null");
    const reply = try testJavaScript(web, "window.testReply");
    defer o.release(reply);
    if (j.get(reply, "error") != null) {
        std.debug.print("Internal request {s}: {s}\n", .{ method, o.text(send(j.get(reply, "error"), "description", Id, .{})) });
        return error.InternalRequestFailed;
    }
    return o.retain(j.get(reply, "result"));
}
fn testOpenHistory(w: *Window, visit: i64) !void {
    try perform(w, .history);
    var buffer: [64]u8 = undefined;
    o.release(try testInternalRequest(w.web(), "history.open", try std.fmt.bufPrint(&buffer, "{{\"id\":\"{d}\"}}", .{visit})));
}

test "page controls relinquish focus for tab switches and the command palette" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const tab = w.selected().?;
    w.ensureWebView(tab);
    w.dismissPalette();
    const web = tab.web;
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Transient controls</title>" ++
        "<select id=select><option>Original</option><option>Other</option></select>" ++
        "<input id=input list=choices value=Original><datalist id=choices><option value=Original><option value=Other></datalist>" ++
        "<iframe sandbox=allow-scripts srcdoc=\"<input id=child list=choices value=Original><datalist id=choices><option value=Original></datalist><script>onmessage=()=>{child.focus();parent.postMessage('focused','*')};child.onblur=()=>parent.postMessage('blurred','*')</script>\"></iframe>" ++
        "<script>window.events=[];addEventListener('message',e=>events.push(e.data));</script>"), a.url("https://controls.origami.test/") });
    try testWaitScript(web, "document.title === 'Transient controls' && document.readyState === 'complete'");
    try w.sync();
    for ([_][]const u8{ "select", "input" }) |id| {
        var buffer: [512]u8 = undefined;
        const focus = try std.fmt.bufPrint(&buffer, "document.getElementById('{s}').focus(); document.activeElement.id === '{s}'", .{ id, id });
        const focused = try testJavaScript(web, focus);
        defer o.release(focused);
        try std.testing.expect(send(focused, "boolValue", bool, .{}));
        try w.presentPalette(false);
        try testWaitScript(web, "document.activeElement === document.body");
        try std.testing.expect(w.input != null and w.overlay != null);
        try std.testing.expect(send(w.native, "firstResponder", Id, .{}) != web);
        w.dismissPalette();

        o.release(try testJavaScript(web, focus));
        const other = try w.store.add(.web, null, true);
        try w.sync();
        try testWaitScript(web, "document.activeElement === document.body");
        try std.testing.expect(send(web, "isHidden", bool, .{}));
        try w.store.select(tab.id);
        try w.store.close(other);
        try w.sync();
        try std.testing.expect(w.web() == web);
        try testWaitScript(web, "select.value === 'Original' && input.value === 'Original'");
    }
    // An opaque-origin frame cannot be reached through the main document's JS.
    o.release(try testJavaScript(web, "document.querySelector('iframe').contentWindow.postMessage('focus','*'); true"));
    try testWaitScript(web, "events.includes('focused')");
    try w.presentPalette(false);
    try testWaitScript(web, "events.includes('blurred')");
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_web_zoom_is_idle(Id) bool;
extern "c" fn origami_web_wait_presentation(Id, *bool) void;

fn waitPresentation(web: Id) void {
    var done = false;
    origami_web_wait_presentation(web, &done);
    const deadline = model.now() + 2;
    while (!done and model.now() < deadline) pump();
}

test "page focus after loading keeps the command palette focused" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const tab = w.selected().?;
    const pages = [_][]const u8{
        // Autofocus processed once the document finishes parsing.
        "<!doctype html><title>Loaded</title><input id=field autofocus>",
        // A script focusing a field after the load event.
        "<!doctype html><title>Loaded</title><input id=field><script>addEventListener('load',()=>setTimeout(()=>field.focus(),200))</script>",
        // window.focus() before focusing the field, as some sign-in pages do.
        "<!doctype html><title>Loaded</title><input id=field><script>addEventListener('load',()=>setTimeout(()=>{window.focus();field.focus()},200))</script>",
    };
    const focused = "document.readyState === 'complete' && document.activeElement && document.activeElement.id === 'field'";
    for (pages) |page| for ([_]bool{ true, false }) |new_tab| {
        w.ensureWebView(tab);
        const web = tab.web;
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(page), a.url("https://focus.origami.test/") });
        try w.sync();
        _ = send(w.native, "makeFirstResponder:", bool, .{web});
        // Use the real shortcuts while the page is still loading: Command-T
        // hides this tab behind a new one, Command-K covers the visible page.
        try std.testing.expect(try testShortcut(w, if (new_tab) "t" else "k", command, if (new_tab) 17 else 40));
        try std.testing.expect(w.input != null and w.palette_embedded == new_tab);
        const editor = send(w.input, "currentEditor", Id, .{});
        try std.testing.expect(editor != null and send(w.native, "firstResponder", Id, .{}) == editor);
        try testWaitScript(web, focused);
        const deadline = model.now() + 0.5;
        while (model.now() < deadline) pump();
        try std.testing.expect(send(w.native, "firstResponder", Id, .{}) == editor);
        try std.testing.expect(send(w.input, "currentEditor", Id, .{}) == editor);
        if (new_tab) {
            try w.store.close(try w.store.selected());
            try w.store.select(tab.id);
            try w.sync();
        } else w.dismissPalette();
        // Returning to the page gives its focused field the keyboard again.
        try std.testing.expect(w.input == null and w.web() == web);
        try std.testing.expect(send(w.native, "firstResponder", Id, .{}) == web);
        try testWaitScript(web, focused);
    };
    try std.testing.expect(origami_test_desktop_isolated());
}

fn testJavaScript(web: Id, script: []const u8) !Id {
    var evaluation = Evaluation{};
    origami_evaluate(web, str(script), &evaluation, evaluated);
    const deadline = model.now() + 8;
    while (!evaluation.done and model.now() < deadline) pump();
    try std.testing.expect(evaluation.done and !evaluation.failed);
    return evaluation.result;
}

extern "c" fn origami_test_key_fallback_install(Id) void;
extern "c" fn origami_test_key_fallback_count() usize;
extern "c" fn origami_test_key_fallback_remove() void;
extern "c" fn origami_test_key_up(Id, [*:0]const u8, usize, u16) bool;

test "Control-Shift-R reloads the selected page from origin" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var buffer: [128]u8 = undefined;
    const w = try makeWindow(null, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/reload", .{port})));
    defer closeWindow(w);
    const tab = w.selected().?;
    const initial = try waitForVisit(tab, null);
    try std.testing.expect(try testShortcut(w, "R", control | shift, 15));
    _ = try waitForVisit(tab, initial);
    const header = try testJavaScript(tab.web, "document.body.textContent");
    defer o.release(header);
    try std.testing.expectEqualStrings("no-cache", o.text(header));
}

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
    const file = send(send(send(app.application, "mainMenu", Id, .{}), "itemWithTitle:", Id, .{str("File")}), "submenu", Id, .{});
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
    const restored = app.windows.items[app.windows.items.len - 1];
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
    const restored_regular = app.windows.items[app.windows.items.len - 1];
    try std.testing.expectEqual(@as(usize, 2), restored_regular.tabs.items.len);
    const private = try makeWindowMode(null, null, true, .private, null);
    const private_child = try private.childWindow(null, true);
    send(private_child.native, "performClose:", void, .{@as(Id, null)});
    try perform(private, .reopen_window);
    const restored_private = app.windows.items[app.windows.items.len - 1];
    try std.testing.expectEqual(Window.Mode.private, restored_private.mode);
    try std.testing.expect(restored_private.store.db.handle == private.store.db.handle);
    send(restored_private.native, "performClose:", void, .{@as(Id, null)});
    send(private.native, "performClose:", void, .{@as(Id, null)});
    send(restored_regular.native, "performClose:", void, .{@as(Id, null)});
    send(w.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(active() == null);
    actionCallback(app.delegate, o.sel("action:"), shared);
    try std.testing.expect(active() != null);
    try std.testing.expect(origami_test_desktop_isolated());
}

test "WebKit unhandled gallery keys are silent and editing still works" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, a.url("about:blank"));
    w.dismissPalette();
    const web = w.web();
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(@embedFile("fixtures/keyboard.html")), a.url("https://keyboard.origami.test/") });
    const deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), "Keyboard fixture") or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Keyboard fixture", o.text(send(web, "title", Id, .{})));
    try std.testing.expect(send(w.native, "makeFirstResponder:", bool, .{web}));
    origami_test_key_fallback_install(w.native);
    defer origami_test_key_fallback_remove();
    // Prove the probe observes the native path that would normally beep.
    const event = origami_test_key_event(w.native, "\u{f703}", 0, 124);
    defer o.release(event);
    _ = send(w.native, "makeFirstResponder:", bool, .{w.native});
    send(w.native, "keyDown:", void, .{event});
    try std.testing.expectEqual(@as(usize, 1), origami_test_key_fallback_count());
    try std.testing.expect(send(w.native, "makeFirstResponder:", bool, .{web}));
    o.release(try testJavaScript(web, "gallery.focus(); true"));
    try std.testing.expect(origami_test_key(w.native, "\u{f703}", 0, 124));
    o.release(try testJavaScript(web, "String(downs)"));
    try std.testing.expect(origami_test_key_up(w.native, "\u{f703}", 0, 124));
    const result = try testJavaScript(web, "JSON.stringify([downs, ups, slide, canceled])");
    defer o.release(result);
    try std.testing.expectEqualStrings("[1,1,1,false]", o.text(result));
    try std.testing.expectEqual(@as(usize, 1), origami_test_key_fallback_count());
    // Also exercise the final native fallback directly, independent of whether
    // NSApplication resends keyboard events to a hidden window on this OS.
    send(w.native, "keyDown:", void, .{event});
    try std.testing.expectEqual(@as(usize, 1), origami_test_key_fallback_count());

    try std.testing.expect(origami_test_key(w.native, "\u{f702}", 0, 123));
    o.release(try testJavaScript(web, "String(downs)"));
    try std.testing.expect(origami_test_key_up(w.native, "\u{f702}", 0, 123));
    const left = try testJavaScript(web, "JSON.stringify([downs, ups, slide, canceled])");
    defer o.release(left);
    try std.testing.expectEqualStrings("[2,2,0,false]", o.text(left));
    o.release(try testJavaScript(web, "cancelDown = true; true"));
    try std.testing.expect(origami_test_key(w.native, "\u{f703}", 0, 124));
    const canceled = try testJavaScript(web, "String(canceled)");
    defer o.release(canceled);
    try std.testing.expectEqualStrings("true", o.text(canceled));

    for ([_][]const u8{ "input", "editor" }) |element| {
        var script: [256]u8 = undefined;
        o.release(try testJavaScript(web, try std.fmt.bufPrint(&script, "cancelDown = false; document.getElementById('{s}').focus(); true", .{element})));
        try std.testing.expect(origami_test_key(w.native, "a", 0, 0));
        try expectKeyboardText(web, element, "a");
        try std.testing.expect(origami_test_key(w.native, "b", 0, 11));
        try expectKeyboardText(web, element, "ab");
        try std.testing.expect(origami_test_key(w.native, "\u{f702}", 0, 123));
        o.release(try testJavaScript(web, "true"));
        try std.testing.expect(origami_test_key(w.native, "X", shift, 7));
        try expectKeyboardText(web, element, "aXb");
        try std.testing.expect(origami_test_key(w.native, "\u{7f}", 0, 51));
        try expectKeyboardText(web, element, "ab");
    }
    try std.testing.expectEqual(@as(usize, 1), origami_test_key_fallback_count());
    // The native palette must retain normal text editing and arrow navigation.
    try std.testing.expect(origami_test_key(w.native, "l", command, 37));
    try std.testing.expect(w.store.palette);
    ui.native.textField(w.input).selectAll();
    try std.testing.expect(origami_test_key(w.native, "z", 0, 6));
    try std.testing.expectEqualStrings("z", ui.native.textField(w.input).text());
    try std.testing.expect(origami_test_desktop_isolated());
}

fn expectKeyboardText(web: Id, element: []const u8, expected: []const u8) !void {
    var script: [256]u8 = undefined;
    const result = try testJavaScript(web, try std.fmt.bufPrint(&script, "document.getElementById('{s}').{s}", .{ element, if (std.mem.eql(u8, element, "input")) "value" else "textContent" }));
    defer o.release(result);
    try std.testing.expectEqualStrings(expected, o.text(result));
}

extern "c" fn origami_test_send_scroll(Id, Id) void;
extern "c" fn origami_test_scroll_event(Id, f64, f64, f64, bool, usize) Id;
extern "c" fn origami_test_trackpad_event(Id, f64, f64, f64, usize, i64, i64) Id;
extern "c" fn origami_test_magnify(Id, f64, f64, f64, usize) void;
extern "c" fn origami_test_web_anchor_distance(Id, f64, f64) f64;
fn testScroll(w: *Window, reference: Id, point: o.Point, delta: f64, precise: bool, modifiers: usize) !void {
    const event = origami_test_scroll_event(reference, point.x, point.y, delta, precise, modifiers);
    defer o.release(event);
    try std.testing.expectEqual(@as(usize, 22), send(event, "type", usize, .{}));
    try std.testing.expectEqual(precise, send(event, "hasPreciseScrollingDeltas", bool, .{}));
    const location = send(reference, "convertPoint:fromView:", o.Point, .{ send(event, "locationInWindow", o.Point, .{}), @as(Id, null) });
    try std.testing.expectApproxEqAbs(point.x, location.x, 0.01);
    try std.testing.expectApproxEqAbs(point.y, location.y, 0.01);
    origami_test_send_scroll(w.native, event);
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
        distance = origami_test_web_anchor_distance(web, 300, 250);
        if (distance < 2) return;
        pump();
    }
    try std.testing.expectApproxEqAbs(@as(f64, 0), distance, 2);
}

fn expectZoomEventCount(web: Id, expression: []const u8, expected: isize) !void {
    const deadline = model.now() + 3;
    var count: isize = 0;
    while (model.now() < deadline) {
        const result = try testJavaScript(web, expression);
        count = send(result, "integerValue", isize, .{});
        o.release(result);
        if (count >= expected) break;
        pump();
    }
    try std.testing.expectEqual(expected, count);
}

fn waitZoomIdle(web: Id) !void {
    const deadline = model.now() + 2;
    while (!origami_web_zoom_is_idle(web) and model.now() < deadline) pump();
    try std.testing.expect(origami_web_zoom_is_idle(web));
    waitPresentation(web);
}

fn loadZoomInput(w: *Window, claimed: bool) !Id {
    w.dismissPalette();
    const web = w.web();
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(@embedFile("fixtures/zoom-input.html")), a.url("https://zoom.origami.test/input") });
    const deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), "Zoom input regression") or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Zoom input regression", o.text(send(web, "title", Id, .{})));
    try std.testing.expect(send(w.native, "makeFirstResponder:", bool, .{web}));
    o.release(try testJavaScript(web, if (claimed) "claimZoom=true;scrollTo(600,700);true" else "scrollTo(600,700);true"));
    try expectZoomAnchor(web);
    // Wait for WebKit to publish the page's wheel-event regions.
    waitPresentation(web);
    return web;
}

fn expectZoomNumber(web: Id, expression: []const u8, expected: f64) !void {
    const result = try testJavaScript(web, expression);
    defer o.release(result);
    try std.testing.expectApproxEqAbs(expected, send(result, "doubleValue", f64, .{}), 0.00001);
}

fn expectPageZoom(web: Id, expected: f64) !void {
    const deadline = model.now() + 3;
    while (@abs(send(web, "pageZoom", f64, .{}) - expected) > 0.000001 and model.now() < deadline) pump();
    try std.testing.expectApproxEqAbs(expected, send(web, "pageZoom", f64, .{}), 0.000001);
}

test "zoom input keyboard page cancellation and browser fallback" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        for ([_]bool{ false, true }) |claimed| {
            const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
            defer if (!w.closed) closeWindow(w);
            try w.store.db.exec("DELETE FROM site_zoom");
            const web = try loadZoomInput(w, claimed);
            // One native key-down/up pair per shortcut. Any retry must come
            // from WebKit itself via NSApp, never from the test.
            inline for (.{
                .{ "=", @as(u16, 24), command, @as(f64, 1.1) },
                .{ "+", @as(u16, 24), command | shift, @as(f64, 1.2) },
                .{ "-", @as(u16, 27), command, @as(f64, 1.1) },
                .{ "0", @as(u16, 29), command, @as(f64, 1) },
            }, 0..) |key, index| {
                try std.testing.expect(origami_test_key(w.native, key[0], key[2], key[1]));
                try std.testing.expect(origami_test_key_up(w.native, key[0], key[2], key[1]));
                try expectZoomEventCount(web, "keys.length", index + 1);
                try expectPageZoom(web, if (claimed) 1 else key[3]);
                try expectZoomNumber(web, "appZoom", if (claimed) key[3] else 1);
            }
            const settled = model.now() + 0.3;
            while (model.now() < settled) pump();
            try expectZoomEventCount(web, "keys.length", 4);
            try expectZoomNumber(web, "keys.filter(e=>e[2] && e[1]===claimZoom).length", 4);
            try std.testing.expectEqual(@as(i64, if (claimed) 0 else 1), try w.store.db.scalar("SELECT count(*) FROM site_zoom", &.{}));
            try std.testing.expect(origami_test_desktop_isolated());
        }
    }
}

test "zoom input local HTML shortcuts use document zoom without site settings" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    const url = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("Local zoom # 100%.html")});
    try std.testing.expect(send(str(@embedFile("fixtures/zoom-input.html")), "writeToURL:atomically:encoding:error:", bool, .{ url, true, @as(usize, 4), @as(Id, null) }));
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, url, true, mode, null);
        defer closeWindow(w);
        const source = w.selected().?;
        const web = source.web;
        try testWaitScript(web, "document.title === 'Zoom input regression' && document.readyState === 'complete'");
        try std.testing.expect(send(send(web, "URL", Id, .{}), "isFileURL", bool, .{}));
        try std.testing.expect(send(w.native, "makeFirstResponder:", bool, .{web}));
        for ([_]bool{ false, true }) |claimed| {
            o.release(try testJavaScript(web, if (claimed) "keys=[];claimZoom=true;true" else "keys=[];claimZoom=false;true"));
            inline for (.{
                .{ "=", @as(u16, 24), command, @as(f64, 1.1) },
                .{ "+", @as(u16, 24), command | shift, @as(f64, 1.2) },
                .{ "-", @as(u16, 27), command, @as(f64, 1.1) },
                .{ "0", @as(u16, 29), command, @as(f64, 1) },
            }, 0..) |key, index| {
                try std.testing.expect(origami_test_key(w.native, key[0], key[2], key[1]));
                try std.testing.expect(origami_test_key_up(w.native, key[0], key[2], key[1]));
                try expectZoomEventCount(web, "keys.length", index + 1);
                try expectPageZoom(web, if (claimed) 1 else key[3]);
                try expectZoomNumber(web, "appZoom", if (claimed) key[3] else 1);
            }
        }
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM site_zoom", &.{}));
        try std.testing.expectEqual(@as(f64, 1), try model.zoom(w.store.db, null));
        o.release(try testJavaScript(web, "claimZoom=false;true"));
        try testUnhandledZoomShortcut(w, "=", 24);
        const other_id = try w.store.add(.web, url, true);
        try w.sync();
        const other_web = w.web();
        try testWaitScript(other_web, "document.title === 'Zoom input regression' && document.readyState === 'complete'");
        try expectPageZoom(other_web, 1);
        try std.testing.expect(send(w.native, "makeFirstResponder:", bool, .{other_web}));
        try testUnhandledZoomShortcut(w, "-", 27);
        try expectPageZoom(web, 1.1);
        _ = try w.store.add(.web, a.url("about:blank"), true);
        try w.sync();
        _ = try loadZoomInput(w, false);
        try testUnhandledZoomShortcut(w, "=", 24);
        try expectPageZoom(web, 1.1);
        try expectPageZoom(other_web, 0.9);
        try w.store.select(other_id);
        try w.sync();
        try perform(w, .zoom_reset);
        try expectPageZoom(other_web, 1);
        try expectPageZoom(web, 1.1);
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

fn sendZoomInput(w: *Window, web: Id, point: o.Point, source: usize, direction: f64) !void {
    switch (source) {
        0 => try testScroll(w, web, point, 2 * direction, false, command),
        1 => {
            // CoreGraphics scroll phases, including a zero-delta end.
            for ([_]i64{ 1, 2, 2, 2, 4 }) |phase| {
                const event = origami_test_trackpad_event(web, point.x, point.y, if (phase == 4) 0 else 10 * direction, command, phase, 0);
                origami_test_send_scroll(w.native, event);
                o.release(event);
            }
        },
        2 => {
            // Mac Mouse Fix delivers a native pinch, not a wheel. Send the
            // entire burst without pumping between begin/change/end.
            origami_test_magnify(web, point.x, point.y, 0, 1);
            origami_test_magnify(web, point.x, point.y, @exp(0.2 * direction) - 1, 4);
            origami_test_magnify(web, -20, -20, 0, 8);
        },
        else => unreachable,
    }
}

test "zoom input raw wheels and remapped pinches share page and browser handling" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        for ([_]bool{ false, true }) |claimed| {
            // Each input source starts with the same scrollable document and
            // handlers. There is no dependency on an installed mouse utility.
            for (0..3) |source| {
                const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
                defer if (!w.closed) closeWindow(w);
                const web = try loadZoomInput(w, claimed);
                const point = o.Point{ .x = 300, .y = 250 };
                try sendZoomInput(w, web, point, source, 1);
                try waitZoomIdle(web);
                try expectMagnification(web, if (claimed) 1 else @exp(@as(f64, 0.2)));
                try expectPageZoom(web, 1);
                try expectZoomNumber(web, "appZoom", if (claimed) @exp(@as(f64, 0.2)) else 1);
                try expectZoomNumber(web, "wheels.length", 0);
                if (claimed) {
                    try expectZoomNumber(web, "scrollY", 700);
                    try expectZoomNumber(web, "gestures.filter(e=>e[0]==='gestureend' && e[2]).length", 1);
                    try expectZoomNumber(web, "gestures.filter(e=>!e[2] || (e[0]!=='gestureend' && !e[1])).length", 0);
                } else try expectZoomAnchor(web);
                try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM site_zoom", &.{}));
                try std.testing.expect(!origami_web_zoom_is_pinching(web));
                // Reverse the same input after commit; both directions must
                // work without carrying gesture state across bursts.
                try sendZoomInput(w, web, point, source, -1);
                try waitZoomIdle(web);
                try expectMagnification(web, 1);
                try expectZoomNumber(web, "appZoom", 1);
                // A nested scroller must not consume Command-wheel either.
                o.release(try testJavaScript(web, "nested.scrollTop=400;true"));
                try sendZoomInput(w, web, .{ .x = 80, .y = 80 }, source, 1);
                try waitZoomIdle(web);
                try expectMagnification(web, if (claimed) 1 else @exp(@as(f64, 0.2)));
                try expectZoomNumber(web, "nested.scrollTop", 400);
                // Ordinary wheel input must still scroll and never zoom.
                const before = try testJavaScript(web, "scrollY");
                const scroll_before = send(before, "doubleValue", f64, .{});
                o.release(before);
                try testScroll(w, web, point, -2, false, 0);
                try expectZoomEventCount(web, "wheels.length", 1);
                const scroll_deadline = model.now() + 2;
                var scrolled = false;
                while (!scrolled and model.now() < scroll_deadline) {
                    const after = try testJavaScript(web, "scrollY");
                    scrolled = send(after, "doubleValue", f64, .{}) > scroll_before;
                    o.release(after);
                    if (!scrolled) pump();
                }
                try std.testing.expect(scrolled);
                try expectMagnification(web, if (claimed) 1 else @exp(@as(f64, 0.2)));
                try std.testing.expect(origami_test_desktop_isolated());
            }
        }
    }
}

test "WebKit canvas wheel and remapped pinch zoom belong to the page" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const web = w.web();
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(@embedFile("fixtures/canvas-wheel.html")), a.url("https://zoom.origami.test/canvas") });
        const deadline = model.now() + 8;
        while ((!eqText(send(web, "title", Id, .{}), "Canvas wheel fixture") or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
        try std.testing.expectEqualStrings("Canvas wheel fixture", o.text(send(web, "title", Id, .{})));
        waitPresentation(web);
        try testScroll(w, web, .{ .x = 300, .y = 250 }, 2, false, command);
        try expectZoomEventCount(web, "gestureEvents.length", 3);
        try waitZoomIdle(web);
        try expectZoomNumber(web, "canvasZoom", @exp(@as(f64, 0.2)));
        try expectZoomEventCount(web, "wheelEvents.length", 0);
        try expectMagnification(web, 1);
        o.release(try testJavaScript(web, "gestureEvents=[];true"));
        // Mac Mouse Fix's Command-wheel mapping arrives as native magnify
        // events. Figma's Safari path cancels DOM gestures at document level.
        // A wheel-only fixture never exercises this route.
        o.release(try testJavaScript(web, "canvasZoom=1;true"));
        origami_test_magnify(web, 300, 250, 0, 1);
        try std.testing.expect(origami_web_zoom_is_pinching(web));
        try expectZoomEventCount(web, "gestureEvents.length", 1);
        origami_test_magnify(web, 300, 250, 0.2, 4);
        try expectZoomEventCount(web, "gestureEvents.length", 2);
        origami_test_magnify(web, -20, -20, 0, 8);
        try std.testing.expect(!origami_web_zoom_is_pinching(web));
        try expectZoomEventCount(web, "gestureEvents.length", 3);
        try waitZoomIdle(web);
        const gestures = try testJavaScript(web, "JSON.stringify(gestureEvents)");
        defer o.release(gestures);
        try std.testing.expectEqualStrings("[[\"gesturestart\",1,\"canvas\",true,true],[\"gesturechange\",1.2,\"canvas\",true,true],[\"gestureend\",1.2,\"canvas\",false,true]]", o.text(gestures));
        const canvas_zoom = try testJavaScript(web, "canvasZoom");
        defer o.release(canvas_zoom);
        try std.testing.expectApproxEqAbs(@as(f64, 1.2), send(canvas_zoom, "doubleValue", f64, .{}), 0.000001);
        try expectMagnification(web, 1);
        try std.testing.expectEqual(@as(f64, 1), send(web, "pageZoom", f64, .{}));
        const viewport_scale = try testJavaScript(web, "visualViewport.scale");
        defer o.release(viewport_scale);
        try std.testing.expectEqual(@as(f64, 1), send(viewport_scale, "doubleValue", f64, .{}));
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM site_zoom", &.{}));
        // Cancelling an in-progress page gesture must release native routing.
        origami_test_magnify(web, 300, 250, 0, 1);
        try expectZoomEventCount(web, "gestureEvents.length", 4);
        origami_web_zoom_cancel(web);
        try expectZoomEventCount(web, "gestureEvents.length", 5);
        try std.testing.expect(!origami_web_zoom_is_pinching(web));
        // Switching from raw wheel to a remapped pinch closes the first
        // stream before starting the next, even during asynchronous setup.
        try testScroll(w, web, .{ .x = 300, .y = 250 }, 2, true, command);
        origami_test_magnify(web, 300, 250, 0, 1);
        origami_test_magnify(web, 300, 250, 0.2, 4);
        origami_test_magnify(web, 300, 250, 0, 8);
        try expectZoomEventCount(web, "gestureEvents.length", 11);
        const queued_gestures = try testJavaScript(web, "JSON.stringify(gestureEvents.slice(-3))");
        defer o.release(queued_gestures);
        try std.testing.expectEqualStrings("[[\"gesturestart\",1,\"canvas\",true,true],[\"gesturechange\",1.2,\"canvas\",true,true],[\"gestureend\",1.2,\"canvas\",false,true]]", o.text(queued_gestures));
        try std.testing.expect(origami_test_desktop_isolated());
    }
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
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(@embedFile("fixtures/zoom.html")), a.url("https://zoom.origami.test/page") });
        const deadline = model.now() + 8;
        while ((!eqText(send(web, "title", Id, .{}), "Zoom fixture") or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
        try std.testing.expectEqualStrings("Zoom fixture", o.text(send(web, "title", Id, .{})));
        o.release(try testJavaScript(web, "scrollTo(600,700); true"));
        try expectZoomAnchor(web);
        const point = o.Point{ .x = 300, .y = 250 };
        o.release(try testJavaScript(web, "window.gestures=0;window.pageGesture=e=>{gestures++;e.preventDefault()};addEventListener('gesturestart',pageGesture);addEventListener('gesturechange',pageGesture);true"));
        try testScroll(w, web, point, 2, false, command);
        try expectZoomEventCount(web, "gestures", 2);
        try expectMagnification(web, 1);
        const gesture_end = model.now() + 0.3;
        while (model.now() < gesture_end) pump();
        o.release(try testJavaScript(web, "removeEventListener('gesturestart',pageGesture);removeEventListener('gesturechange',pageGesture);true"));
        origami_test_magnify(web, point.x, point.y, 0, 1);
        for (0..20) |_| pump();
        origami_test_magnify(web, point.x, point.y, 0.2, 4);
        try expectMagnification(web, 1.2);
        // The end must reach the original page even after leaving its bounds.
        origami_test_magnify(web, -20, -20, 0, 8);
        try std.testing.expect(!origami_web_zoom_is_pinching(web));
        try expectMagnification(web, 1.2);
        try expectZoomAnchor(web);
        try testUnhandledZoomShortcut(w, "0", 29);
        try expectMagnification(web, 1);
        try w.store.db.exec("DELETE FROM site_zoom");
        o.release(try testJavaScript(web, "scrollTo(600,700); true"));
        // The document remains scrollable. Command-wheel must magnify
        // about the marker rather than being consumed as a default scroll.
        try testScroll(w, web, point, 2, false, command);
        try expectMagnification(web, @exp(@as(f64, 0.2)));
        try testUnhandledZoomShortcut(w, "0", 29);
        try expectMagnification(web, 1);
        try w.store.db.exec("DELETE FROM site_zoom");
        o.release(try testJavaScript(web, "scrollTo(600,700);true"));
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
        o.release(try testJavaScript(web, "window.pageZoomKeys=0; window.pageZoomKey=e=>{if(e.metaKey && e.key==='='){pageZoomKeys++;e.preventDefault()}}; addEventListener('keydown',pageZoomKey); true"));
        try std.testing.expect(try testShortcut(w, "=", command, 24));
        const key_count = try testJavaScript(web, "pageZoomKeys");
        defer o.release(key_count);
        try std.testing.expectEqual(@as(isize, 1), send(key_count, "integerValue", isize, .{}));
        try std.testing.expectEqual(@as(f64, 1), send(web, "pageZoom", f64, .{}));
        o.release(try testJavaScript(web, "removeEventListener('keydown',pageZoomKey); true"));
        try testUnhandledZoomShortcut(w, "=", 24);
        try std.testing.expectApproxEqAbs(@as(f64, 1.1), send(web, "pageZoom", f64, .{}), 0.000001);
        try std.testing.expectApproxEqAbs(@as(f64, 1.1), try model.zoom(w.store.db, a.url("https://zoom.origami.test/other")), 0.000001);
        try testUnhandledZoomShortcut(w, "-", 27);
        try std.testing.expectEqual(@as(f64, 1), send(web, "pageZoom", f64, .{}));
        try testUnhandledZoomShortcut(w, "+", 24);
        try std.testing.expectApproxEqAbs(@as(f64, 1.1), send(web, "pageZoom", f64, .{}), 0.000001);
        try testUnhandledZoomShortcut(w, "0", 29);
        try expectMagnification(web, 1);
        try std.testing.expectEqual(@as(f64, 1), send(web, "pageZoom", f64, .{}));
        // Reset during setup, then immediately start another burst. Neither
        // the delayed geometry reply nor the previous commit may undo it.
        try testScroll(w, web, point, 2, false, command);
        try testUnhandledZoomShortcut(w, "0", 29);
        try testScroll(w, web, point, 2, false, command);
        try expectMagnification(web, @exp(@as(f64, 0.2)));
        try testUnhandledZoomShortcut(w, "0", 29);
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
    try std.testing.expect(origami_test_desktop_isolated());
}

test "WebKit location and website permission checks" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    try std.testing.expect(origami_test_location_source(true));
    defer _ = origami_test_location_source(false);
    // Check the actual registered delegate: a settings-only policy test missed
    // the absent location callback and left WebKit handling it independently.
    try std.testing.expect(send(app.delegate, "respondsToSelector:", bool, .{o.sel("webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:")}));
    try std.testing.expect(send(app.delegate, "respondsToSelector:", bool, .{o.sel("_webView:queryPermission:forOrigin:completionHandler:")}));
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const web = o.retain(w.web());
        defer o.release(web);
        send(web, "_setWindowOcclusionDetectionEnabled:", void, .{false});
        const preferences = send(send(web, "configuration", Id, .{}), "preferences", Id, .{});
        send(preferences, "_setMockCaptureDevicesEnabled:", void, .{true});
        send(preferences, "_setMockCaptureDevicesPromptEnabled:", void, .{true});
        send(preferences, "_setGetUserMediaRequiresFocus:", void, .{false});
        const origin = "https://permissions.origami.test";
        try testPermissionPage(web);
        const before = try w.store.db.scalar("SELECT count(*) FROM permission_sites", &.{});
        for ([_][]const u8{ "geolocation", "camera", "microphone" }) |name| {
            try testPermissionQuery(web, name, "prompt");
        }
        try std.testing.expect(w.dialog == null);
        try std.testing.expectEqual(before, try w.store.db.scalar("SELECT count(*) FROM permission_sites", &.{}));

        // All request types use the same prompt and save policy. These native
        // completions deliberately stop before WebKit can start a camera/mic.
        for ([_]isize{ 0, 1, 2, 3 }) |request_type| {
            try policies.remove(w.store.db, origin);
            try testPermissionPrompt(w, origin, request_type, "Not Now", 2);
            try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM permission_overrides", &.{}));
            // A page that only asked is not listed in Settings. An answer lists it.
            try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM permission_sites WHERE origin=?", &.{.{ .text = origin }}));
            try testPermissionPrompt(w, origin, request_type, "Block", 2);
            try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM permission_sites WHERE origin=?", &.{.{ .text = origin }}));
            var blocked = PermissionReply{};
            origami_test_permission_call(web, a.url(origin), null, request_type, &blocked, permissionReplied);
            try blocked.expect(2);
            try std.testing.expect(w.dialog == null);
            try policies.remove(w.store.db, origin);
            try testPermissionPrompt(w, origin, request_type, "Allow", 1);
            var allowed = PermissionReply{};
            origami_test_permission_call(web, a.url(origin), null, request_type, &allowed, permissionReplied);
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

        origami_test_permission_visibility(w.native, true);
        defer origami_test_permission_visibility(w.native, false);
        // The real JS API reaches Origami's location dialog, then receives the
        // coordinates through Origami's production Core Location provider. Only
        // its CLLocationManager hardware boundary is replaced by the test.
        const initial_starts = origami_test_location_starts();
        o.release(try testJavaScript(web, "locate(); 'started'"));
        const deadline = model.now() + 8;
        while (w.dialog == null and model.now() < deadline) pump();
        try std.testing.expect(w.dialog != null);
        try std.testing.expectEqualStrings(origin, o.text(w.dialog.?.origin));
        try triggerPermissionButton(w, "Allow");
        try testPermissionResult(web, "52.2297,21.0122,5");
        try std.testing.expect(origami_test_location_starts() > initial_starts);
        try std.testing.expectEqual(policies.Decision.allow, try policies.get(w.store.db, .location, origin));
        try testPermissionQuery(web, "geolocation", "granted");
        o.release(try testJavaScript(web, "locate(true); 'started'"));
        try testPermissionResult(web, "52.2297,21.0122,5");
        try std.testing.expect(w.dialog == null);
        try testLocationStopped();
        o.release(try testJavaScript(web, "locate(true, true, true); 'started'"));
        try testPermissionResult(web, "52.2297,21.0122,5");
        try std.testing.expect(origami_test_location_starts() > origami_test_location_stops());
        try testPermissionPage(web);
        try testLocationStopped();

        // Exercise system denial, a source failure, first-use authorization,
        // transient LocationUnknown, disabled services, and high accuracy.
        // A missing production provider previously returned TIMEOUT (3).
        for ([_]isize{ 1, 2, 3, 4, 5 }) |source_mode| {
            origami_test_location_mode(source_mode);
            const authorization_before = origami_test_location_authorization_requests();
            try testPermissionPage(web);
            o.release(try testJavaScript(web, "locate(false, true); 'started'"));
            try testPermissionResult(web, if (source_mode == 3 or source_mode == 4) "52.2297,21.0122,5" else "error:2");
            if (source_mode == 3) try std.testing.expectEqual(authorization_before + 1, origami_test_location_authorization_requests());
            if (source_mode == 3 or source_mode == 4) try std.testing.expect(origami_test_location_high_accuracy());
            try testLocationStopped();
        }
        origami_test_location_mode(0);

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
        origami_test_permission_call(web, a.url(origin), null, 3, &cancelled, permissionReplied);
        try std.testing.expect(w.dialog != null);
        try load(w, w.selected().?, a.url("about:blank"));
        try cancelled.expect(2);
        try std.testing.expectEqual(policies.Decision.ask, try policies.get(w.store.db, .location, origin));
        var switched = PermissionReply{};
        origami_test_permission_call(web, a.url(origin), null, 3, &switched, permissionReplied);
        _ = try w.store.add(.web, a.url("about:blank"), true);
        try w.sync();
        try switched.expect(2);
        var background = PermissionReply{};
        origami_test_permission_call(web, a.url(origin), null, 3, &background, permissionReplied);
        try background.expect(2);
        try std.testing.expect(w.dialog == null);
        // The new tab asks once its page has arrived: a view that has shown
        // nothing yet is refused without a prompt.
        var early = PermissionReply{};
        if (w.selected().?.awaitsPage()) {
            origami_test_permission_call(w.web(), a.url(origin), null, 3, &early, permissionReplied);
            try early.expect(2);
            try std.testing.expect(w.dialog == null);
        }
        try testWaitScript(w.web(), "document.readyState === 'complete'");
        try std.testing.expect(!w.selected().?.awaitsPage());
        var insecure = PermissionReply{};
        origami_test_permission_call(w.web(), a.url("http://insecure.origami.test"), null, 3, &insecure, permissionReplied);
        try insecure.expect(2);
        var closed = PermissionReply{};
        origami_test_permission_call(w.web(), a.url(origin), null, 3, &closed, permissionReplied);
        try std.testing.expect(w.dialog != null);
        origami_test_permission_visibility(w.native, false);
        closeWindow(w);
        try closed.expect(2);
        if (mode == .private) try std.testing.expectEqual(@as(i64, 0), try app.database.?.scalar("SELECT count(*) FROM permission_overrides", &.{}));
        // The regular window's decisions must not become private defaults.
        if (mode == .regular) try app.database.?.exec("DELETE FROM permission_sites; DELETE FROM settings WHERE key LIKE 'permission.%'");
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_permission_call(Id, Id, Id, isize, ?*anyopaque, *const fn (?*anyopaque, isize) callconv(.c) void) void;
extern "c" fn origami_test_location_source(bool) bool;
extern "c" fn origami_test_location_mode(isize) void;
extern "c" fn origami_test_location_starts() usize;
extern "c" fn origami_test_location_stops() usize;
extern "c" fn origami_test_location_authorization_requests() usize;
extern "c" fn origami_test_location_high_accuracy() bool;
extern "c" fn origami_test_permission_visibility(Id, bool) void;
fn testLocationStopped() !void {
    const deadline = model.now() + 8;
    while (origami_test_location_starts() != origami_test_location_stops() and model.now() < deadline) pump();
    try std.testing.expectEqual(origami_test_location_starts(), origami_test_location_stops());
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
/// Clicks a button of a permission prompt that has stood long enough for
/// Allow to count, without waiting that long.
fn triggerPermissionButton(w: *Window, title: []const u8) !void {
    if (w.dialog) |*d| d.shown -= app.permission_delay;
    if (w.dialog_ui) |*dialog_ui| {
        if (dialog_ui.click(title)) return;
    }
    return error.PermissionButtonMissing;
}
fn testPermissionPrompt(w: *Window, origin: []const u8, request_type: isize, button: []const u8, expected: isize) !void {
    var reply = PermissionReply{};
    defer if (w.dialog != null) w.finishDialog(false);
    origami_test_permission_call(w.web(), a.url(origin), null, request_type, &reply, permissionReplied);
    try std.testing.expectEqual(@as(usize, 0), reply.calls);
    try std.testing.expect(w.dialog != null);
    try std.testing.expectEqualStrings(origin, o.text(w.dialog.?.origin));
    if (std.mem.eql(u8, button, "Allow")) {
        // The page chooses when the prompt comes up, so at first Allow does
        // nothing: a click aimed at what stood there a moment before grants
        // nothing, and nothing is saved.
        try std.testing.expect(w.dialog_ui.?.click("Allow"));
        try std.testing.expectEqual(@as(usize, 0), reply.calls);
        try std.testing.expect(w.dialog != null and w.dialog.?.kind == .permission);
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM permission_overrides WHERE origin=?", &.{.{ .text = origin }}));
        // Return answers a page's message. It never grants a permission,
        // however long the prompt has stood.
        w.dialog.?.shown -= app.permission_delay;
        try std.testing.expect(try testShortcut(w, "\r", 0, 36));
        try std.testing.expectEqual(@as(usize, 0), reply.calls);
        try std.testing.expect(w.dialog != null and w.dialog.?.kind == .permission);
        w.dialog.?.shown += app.permission_delay;
    }
    try triggerPermissionButton(w, button);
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
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(html), a.url("https://permissions.origami.test/page") });
    const deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), title) or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings(title, o.text(send(web, "title", Id, .{})));
    try std.testing.expect(!send(web, "isLoading", bool, .{}));
}
fn testNativePermissionQuery(web: Id, origin: []const u8, name: []const u8, expected: isize) !void {
    var reply = PermissionReply{};
    origami_test_permission_call(web, a.url(origin), str(name), -1, &reply, permissionReplied);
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

extern "c" fn origami_test_message_call(Id, Id, bool, isize, ?*anyopaque, *const fn (?*anyopaque, isize) callconv(.c) void) void;
/// Whether one of the dialog panel's own labels reads `text`.
fn panelShows(panel: Id, text: []const u8) bool {
    const views = send(panel, "subviews", Id, .{});
    for (0..send(views, "count", usize, .{})) |i| {
        const view = send(views, "objectAtIndex:", Id, .{i});
        if (send(view, "isKindOfClass:", bool, .{o.cls("NSTextField")}) and eqText(send(view, "stringValue", Id, .{}), text)) return true;
    }
    return false;
}

test "a page's message shows only over its own tab and names the frame that asked" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, a.url("about:blank"));
    defer closeWindow(w);
    w.dismissPalette();
    const tab = w.selected().?;
    try testPermissionPage(tab.web);
    const page = "https://permissions.origami.test/page";
    const site = "https://permissions.origami.test";
    try std.testing.expectEqualStrings(page, o.text(tab.url));

    // The dialog names the site of the frame that asked. The tab's address
    // would lend the page's name to another site's frame embedded in it.
    for ([_]struct { frame: []const u8, main: bool, named: []const u8 }{
        .{ .frame = page, .main = true, .named = site },
        .{ .frame = "https://permissions.origami.test/inner", .main = false, .named = site },
        .{ .frame = "https://ads.origami.test:8443/banner", .main = false, .named = "Embedded page at https://ads.origami.test:8443" },
        // A frame of no website is named by its own address.
        .{ .frame = "file:///tmp/origami-message.html", .main = true, .named = "file:///tmp/origami-message.html" },
        .{ .frame = "file:///tmp/origami-message.html", .main = false, .named = "Embedded page at file:///tmp/origami-message.html" },
    }) |case| {
        for ([_]isize{ 0, 1, 2 }) |kind| {
            var reply = PermissionReply{};
            origami_test_message_call(tab.web, a.url(case.frame), case.main, kind, &reply, permissionReplied);
            try std.testing.expectEqual(@as(usize, 0), reply.calls);
            const d = w.dialog orelse return error.MissingDialog;
            try std.testing.expect(d.tab == tab and d.kind == @as(@FieldType(Dialog, "kind"), switch (kind) {
                0 => .alert,
                1 => .confirm,
                else => .prompt,
            }));
            try std.testing.expectEqualStrings(case.named, o.text(d.origin));
            // A prompt is laid out in labels, which can be read back.
            if (kind == 2) {
                try std.testing.expect(panelShows(w.surface, case.named));
                try std.testing.expect(!panelShows(w.surface, page));
            }
            // Return answers a message; see the permission prompt for what it does not.
            if (kind == 2) w.finishDialog(true) else try std.testing.expect(try testShortcut(w, "\r", 0, 36));
            try reply.expect(if (kind == 0) 0 else 1);
            try std.testing.expect(w.dialog == null);
        }
    }

    // A message covers the window. From a tab the user is not looking at it
    // would appear over the one they are, so it is refused, unanswered.
    _ = try w.store.add(.web, a.url("about:blank"), true);
    try w.sync();
    try std.testing.expect(w.selected() != tab);
    for ([_]isize{ 0, 1, 2 }) |kind| {
        var refused = PermissionReply{};
        origami_test_message_call(tab.web, a.url(page), true, kind, &refused, permissionReplied);
        try refused.expect(0);
        try std.testing.expect(w.dialog == null);
    }
    // The page's own script gets the same answer, and is not left waiting.
    const answer = try testJavaScript(tab.web, "[String(confirm('From the tab behind')), String(prompt('From the tab behind')), String(alert('From the tab behind'))].join()");
    defer o.release(answer);
    try std.testing.expectEqualStrings("false,null,undefined", o.text(answer));
    try std.testing.expect(w.dialog == null);
    // Selected again, it can speak.
    try w.store.select(tab.id);
    try w.sync();
    var heard = PermissionReply{};
    origami_test_message_call(tab.web, a.url(page), true, 1, &heard, permissionReplied);
    try std.testing.expect(w.dialog != null and w.dialog.?.tab == tab);
    w.finishDialog(false);
    try heard.expect(0);
    try std.testing.expect(origami_test_desktop_isolated());
}

fn testNavigationMenu(web: Id, back: bool, forward: bool) !Id {
    try std.testing.expectEqual(back, send(web, "canGoBack", bool, .{}));
    try std.testing.expectEqual(forward, send(web, "canGoForward", bool, .{}));
    const menu = origami_test_context_menu(web, null, null, false);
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

extern "c" fn origami_test_menu_action_while_tracking(Id, usize) bool;
extern "c" fn origami_test_presented_window() Id;
extern "c" fn origami_test_window_presentation_count() usize;
extern "c" fn origami_test_external_urls_install(bool) void;
extern "c" fn origami_test_external_url_count() usize;
extern "c" fn origami_test_external_url() Id;
extern "c" fn origami_test_external_app() Id;
extern "c" fn origami_test_external_default() Id;
extern "c" fn origami_test_external_lookup_count() usize;
extern "c" fn origami_test_external_installed(isize) void;
extern "c" fn origami_test_external_open_fails(bool) void;
extern "c" fn origami_test_navigation_policy(Id, Id, bool, bool) isize;

fn testDialog(w: *Window, tab: *Tab, kind: @FieldType(Dialog, "kind")) !Dialog {
    const deadline = model.now() + 8;
    while ((w.dialog == null or w.dialog.?.kind != kind) and model.now() < deadline) pump();
    const d = w.dialog orelse return error.MissingDialog;
    try std.testing.expect(d.kind == kind and d.tab == tab);
    return d;
}
/// Accepts the app prompt and checks the link reached the app.
fn testOpenAppLink(w: *Window, tab: *Tab, expected: []const u8) !void {
    _ = try testDialog(w, tab, .app_link);
    const before = origami_test_external_url_count();
    w.finishDialog(true);
    try std.testing.expectEqual(before + 1, origami_test_external_url_count());
    try std.testing.expectEqualStrings(expected, a.absolute(origami_test_external_url()));
}
fn testSettle() void {
    const settle = model.now() + 0.5;
    while (model.now() < settle) pump();
}

test "OAuth app callback routing preserves frame and popup boundaries" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    origami_test_external_urls_install(true);
    defer origami_test_external_urls_install(false);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(w);
        const tab = w.selected().?;
        try waitForPath(tab.web, "");
        try testWaitScript(tab.web, "document.readyState === 'complete'");
        const callback = a.url("origami-oauth-test://callback?code=fixture%2Btoken%2F%3D&state=roundtrip#done");
        const before = origami_test_external_url_count();
        const lookups = origami_test_external_lookup_count();
        try std.testing.expectEqual(@as(isize, 0), origami_test_navigation_policy(tab.web, callback, false, false));
        try std.testing.expectEqual(@as(isize, 0), origami_test_navigation_policy(tab.web, callback, true, true));
        for ([_][]const u8{ "origami://settings/", "ORIGAMI://history/", "webkit-extension://fixture/page.html", "WEBKIT-EXTENSION://fixture/page.html", "chrome-extension://fixture/page.html", "CHROME-EXTENSION://fixture/page.html" }) |blocked| {
            try std.testing.expectEqual(@as(isize, 0), origami_test_navigation_policy(tab.web, a.url(blocked), true, false));
        }
        try std.testing.expectEqual(lookups, origami_test_external_lookup_count());
        // Pages probe for apps without a gesture; nothing explains a missing one.
        try std.testing.expectEqual(@as(isize, 0), origami_test_navigation_policy(tab.web, a.url("origami-unregistered-test://callback"), true, false));
        try std.testing.expectEqual(lookups + 1, origami_test_external_lookup_count());
        try std.testing.expect(w.dialog == null);
        try std.testing.expectEqual(before, origami_test_external_url_count());
        for ([_]usize{ command, command | shift, command | option }) |flags| {
            try std.testing.expect(origami_test_link_policy(tab.web, callback, flags));
            const d = try testDialog(w, tab, .app_link);
            // An opaque origin cannot be remembered.
            try std.testing.expect(d.app_link.?.always == null and d.app_link.?.picker != null);
            try testOpenAppLink(w, tab, "origami-oauth-test://callback?code=fixture%2Btoken%2F%3D&state=roundtrip#done");
            try std.testing.expectEqualStrings("TextEdit.app", o.text(origami_test_external_app()));
        }
        try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);

        const preferences = send(send(tab.web, "configuration", Id, .{}), "preferences", Id, .{});
        send(preferences, "setJavaScriptCanOpenWindowsAutomatically:", void, .{true});
        o.release(try testJavaScript(tab.web, "window.open('origami-oauth-test://callback?state=popup'); true"));
        try testOpenAppLink(w, tab, "origami-oauth-test://callback?state=popup");
        try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);

        const opened = try testJavaScript(tab.web, "window.popup=window.open('', 'oauth-popup'); String(!!popup)");
        defer o.release(opened);
        try std.testing.expectEqualStrings("true", o.text(opened));
        try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
        const popup = for (w.tabs.items) |candidate| {
            if (candidate != tab) break candidate;
        } else unreachable;
        o.release(try testJavaScript(tab.web, "popup.location.href='origami-oauth-test://callback?state=blank-popup'; true"));
        const deadline = model.now() + 8;
        while (popup.pending_app_link == null and model.now() < deadline) pump();
        // A background tab's prompt waits until the user selects the tab.
        try std.testing.expect(popup.pending_app_link != null and w.dialog == null);
        try std.testing.expect(w.selected() == tab);
        try w.store.select(popup.id);
        try w.sync();
        try std.testing.expect(popup.pending_app_link == null);
        try testOpenAppLink(w, popup, "origami-oauth-test://callback?state=blank-popup");
        try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);

        // Navigation discards a waiting prompt.
        try w.store.select(tab.id);
        try w.sync();
        o.release(try testJavaScript(tab.web, "popup.location.href='origami-oauth-test://callback?state=discarded'; true"));
        const discard_deadline = model.now() + 8;
        while (popup.pending_app_link == null and model.now() < discard_deadline) pump();
        try std.testing.expect(popup.pending_app_link != null);
        try load(w, popup, a.url("data:text/html,navigated"));
        const navigation_deadline = model.now() + 8;
        while (popup.pending_app_link != null and model.now() < navigation_deadline) pump();
        try std.testing.expect(popup.pending_app_link == null);
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "frames hand off app URLs only from user gestures" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    origami_test_external_urls_install(true);
    defer origami_test_external_urls_install(false);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(w);
        const tab = w.selected().?;
        try waitForPath(tab.web, "");
        try testWaitScript(tab.web, "document.readyState === 'complete'");
        // Script evaluation runs as a user gesture, like a download button's click handler.
        o.release(try testJavaScript(tab.web, "var f=document.createElement('iframe');f.style.display='none';f.src='origami-oauth-test://callback?state=frame';document.body.appendChild(f);true"));
        try testOpenAppLink(w, tab, "origami-oauth-test://callback?state=frame");

        const before = origami_test_external_url_count();
        o.release(try testJavaScript(tab.web, "var g=document.createElement('iframe');g.srcdoc='<a href=\"origami-oauth-test://callback?state=unprompted\">x</a>';g.onload=()=>{g.contentDocument.querySelector('a').click();window.unprompted=true};document.body.appendChild(g);true"));
        try testWaitScript(tab.web, "window.unprompted === true");
        testSettle();
        try std.testing.expect(w.dialog == null and tab.pending_app_link == null);
        try std.testing.expectEqual(before, origami_test_external_url_count());
        try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "app link prompts remember sites, choose apps and recover when apps change" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    origami_test_external_urls_install(true);
    defer origami_test_external_urls_install(false);
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var buffer: [128]u8 = undefined;
    const origin = try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}", .{port});
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        origami_test_external_installed(0);
        origami_test_external_open_fails(false);
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        const tab = w.selected().?;
        var page: [128]u8 = undefined;
        try load(w, tab, a.url(try std.fmt.bufPrint(&page, "{s}/oauth/page", .{origin})));
        try testWaitScript(tab.web, "location.pathname === '/oauth/page' && document.readyState === 'complete'");
        const open_link = "location.href='origami-oauth-test://site'; true";

        o.release(try testJavaScript(tab.web, open_link));
        const first = (try testDialog(w, tab, .app_link)).app_link.?;
        try std.testing.expectEqualStrings("Open \u{201C}TextEdit\u{201D}?", first.title.text());
        try std.testing.expect(first.always != null and first.picker != null and !first.always.?.checked());
        try std.testing.expect(send(ui.native.id(first.make_default.?), "isHidden", bool, .{}));
        const before = origami_test_external_url_count();
        w.finishDialog(false);
        try std.testing.expect(tab.app_link_dismissed);
        // After a cancel, only a user gesture can ask again.
        try std.testing.expectEqual(@as(isize, 0), origami_test_navigation_policy(tab.web, a.url("origami-oauth-test://site"), true, false));
        try std.testing.expect(w.dialog == null);

        o.release(try testJavaScript(tab.web, open_link));
        const second = (try testDialog(w, tab, .app_link)).app_link.?;
        try std.testing.expect(second.picker.?.select(1));
        w.updateAppLink();
        try std.testing.expectEqualStrings("Open \u{201C}Preview\u{201D}?", second.title.text());
        try std.testing.expect(!send(ui.native.id(second.make_default.?), "isHidden", bool, .{}));
        second.always.?.setChecked(true);
        second.make_default.?.setChecked(true);
        w.finishDialog(true);
        try std.testing.expect(!tab.app_link_dismissed);
        try std.testing.expectEqual(before + 1, origami_test_external_url_count());
        try std.testing.expectEqualStrings("Preview.app", o.text(origami_test_external_app()));
        try std.testing.expectEqualStrings("origami-oauth-test Preview.app", o.text(origami_test_external_default()));
        try std.testing.expectEqualStrings("com.apple.Preview", o.text(try w.store.db.string("SELECT bundle_id FROM app_link_sites WHERE origin=? AND scheme='origami-oauth-test'", &.{.{ .text = origin }})));

        // The remembered site opens its chosen app without asking.
        o.release(try testJavaScript(tab.web, open_link));
        testSettle();
        try std.testing.expect(w.dialog == null);
        try std.testing.expectEqual(before + 2, origami_test_external_url_count());
        try std.testing.expectEqualStrings("Preview.app", o.text(origami_test_external_app()));

        const settings = try settingsSnapshot(w);
        const remembered = j.get(j.get(j.get(j.get(settings, "values"), "links.sites"), origin), "origami-oauth-test");
        try std.testing.expectEqualStrings("Preview", try j.string(j.get(remembered, "app")));

        // The chosen app was removed: forget it and ask again.
        origami_test_external_installed(1);
        o.release(try testJavaScript(tab.web, open_link));
        const third = (try testDialog(w, tab, .app_link)).app_link.?;
        try std.testing.expect(third.picker == null and third.make_default == null);
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM app_link_sites", &.{}));
        third.always.?.setChecked(true);
        w.finishDialog(true);
        try std.testing.expectEqualStrings("TextEdit.app", o.text(origami_test_external_app()));
        try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM app_link_sites WHERE bundle_id IS NULL", &.{}));

        // Allowing the default app follows a later change of default.
        origami_test_external_installed(3);
        const count = origami_test_external_url_count();
        o.release(try testJavaScript(tab.web, open_link));
        testSettle();
        try std.testing.expect(w.dialog == null);
        try std.testing.expectEqual(count + 1, origami_test_external_url_count());
        try std.testing.expectEqualStrings("Preview.app", o.text(origami_test_external_app()));

        // No app can open the link anymore.
        origami_test_external_installed(2);
        o.release(try testJavaScript(tab.web, open_link));
        const missing = try testDialog(w, tab, .notice);
        try std.testing.expect(missing.app_link == null);
        w.finishDialog(true);
        try std.testing.expectEqual(count + 1, origami_test_external_url_count());
        try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM app_link_sites", &.{}));

        // The app fails to launch.
        origami_test_external_installed(0);
        origami_test_external_open_fails(true);
        o.release(try testJavaScript(tab.web, open_link));
        _ = try testDialog(w, tab, .notice);
        w.finishDialog(true);
        origami_test_external_open_fails(false);

        // Mail links open in the default mail app without asking, like Chrome.
        o.release(try testJavaScript(tab.web, "location.href='mailto:someone@example.test'; true"));
        testSettle();
        try std.testing.expect(w.dialog == null);
        try std.testing.expectEqualStrings("mailto:someone@example.test", a.absolute(origami_test_external_url()));

        const removal = j.object();
        const sites = j.object();
        j.set(sites, origin, j.nullValue());
        j.set(removal, "links.sites", sites);
        try patchSettings(w, removal);
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM app_link_sites", &.{}));
        o.release(try testJavaScript(tab.web, open_link));
        _ = try testDialog(w, tab, .app_link);
        w.finishDialog(false);
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "OAuth HTTP and JavaScript redirects hand off app callbacks" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    origami_test_external_urls_install(true);
    defer origami_test_external_urls_install(false);
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        const tab = w.selected().?;
        for ([_][]const u8{ "http?status=302", "http?status=307", "javascript?method=assign", "javascript?method=replace", "javascript?method=href" }) |redirect| {
            var buffer: [512]u8 = undefined;
            const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/{s}&target=origami-oauth-test%3A%2F%2Fcallback%3Fcode%3Dfixture%252Btoken%252F%253D%26state%3Droundtrip%23done", .{ port, redirect }));
            try load(w, tab, url);
            errdefer std.debug.print("App callback failed ({s}): {s}\n", .{ @tagName(mode), redirect });
            try testOpenAppLink(w, tab, "origami-oauth-test://callback?code=fixture%2Btoken%2F%3D&state=roundtrip#done");
            try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
        }
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "OAuth HTTP and JavaScript redirects reach local callbacks" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var callback_port: c_int = 0;
    const callback_server = origami_test_private_server_start(&callback_port);
    try std.testing.expect(callback_server != null);
    defer origami_test_private_server_stop(callback_server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        const tab = w.selected().?;
        for ([_][]const u8{
            "http?status=301",          "http?status=302",           "http?status=303",        "http?status=307", "http?status=308",
            "javascript?method=assign", "javascript?method=replace", "javascript?method=href",
        }) |redirect| {
            errdefer std.debug.print("OAuth redirect failed ({s}): {s}; URL={s}\n", .{ @tagName(mode), redirect, a.absolute(send(tab.web, "URL", Id, .{})) });
            var buffer: [512]u8 = undefined;
            const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/{s}&target=http%3A%2F%2Flocalhost%3A{d}%2Foauth%2Fcallback%3Fcode%3Dfixture%252Btoken%252F%253D%26state%3Droundtrip%23done", .{ port, redirect, callback_port }));
            try load(w, tab, url);
            try waitForPath(tab.web, "/oauth/callback");
            try testWaitScript(tab.web, "document.title === 'OAuth callback'");
            const expected = try std.fmt.bufPrint(&buffer, "http://localhost:{d}/oauth/callback?code=fixture%2Btoken%2F%3D&state=roundtrip#done", .{callback_port});
            try std.testing.expectEqualStrings(expected, a.absolute(send(tab.web, "URL", Id, .{})));
            try std.testing.expectEqualStrings(expected, o.text(tab.url));
            try std.testing.expectEqualStrings("OAuth callback", o.text(send(tab.web, "title", Id, .{})));
            try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
        }
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_https_server_start(*c_int) Id;
extern "c" fn origami_test_tls_delegate(Id, c_int) Id;

test "OAuth 303 redirects from a loaded provider page reach IPv4 callbacks" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var tls_port: c_int = 0;
    const tls_server = origami_test_https_server_start(&tls_port);
    try std.testing.expect(tls_server != null);
    defer origami_test_private_server_stop(tls_server);
    var callback_port: c_int = 0;
    const callbacks = origami_test_private_server_start(&callback_port);
    try std.testing.expect(callbacks != null);
    defer origami_test_private_server_stop(callbacks);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(w);
        const tab = w.selected().?;
        const tls_delegate = origami_test_tls_delegate(tab.web, tls_port);
        defer {
            send(tab.web, "setNavigationDelegate:", void, .{app.delegate});
            o.release(tls_delegate);
        }
        for ([_][]const u8{ "http", "https" }) |scheme| {
            const source_port = if (std.mem.eql(u8, scheme, "https")) tls_port else port;
            for ([_][]const u8{ "GET", "POST" }) |method| {
                var buffer: [1024]u8 = undefined;
                try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "{s}://localhost:{d}/oauth/provider", .{ scheme, source_port })));
                try waitForPath(tab.web, "/oauth/provider");
                const redirect = a.url(try std.fmt.bufPrint(&buffer, "{s}://localhost:{d}/oauth/http?status=303&target=http%3A%2F%2F127.0.0.1%3A{d}%2Fcallback%3Fstate%3Dabc%26iss%3Dhttps%253A%252F%252Fadex.page%26code%3Dfixture%252Btoken%252F%253D", .{ scheme, source_port, callback_port }));
                const request = send(o.cls("NSMutableURLRequest"), "requestWithURL:", Id, .{redirect});
                send(request, "setHTTPMethod:", void, .{str(method)});
                if (std.mem.eql(u8, method, "POST")) send(request, "setHTTPBody:", void, .{send(str("login=fixture"), "dataUsingEncoding:", Id, .{@as(usize, 4)})});
                _ = send(tab.web, "loadRequest:", Id, .{request});
                try waitForPath(tab.web, "/callback");
                try testWaitScript(tab.web, "document.title === 'Loopback callback'");
                const expected = try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/callback?state=abc&iss=https%3A%2F%2Fadex.page&code=fixture%2Btoken%2F%3D", .{callback_port});
                try std.testing.expectEqualStrings(expected, a.absolute(send(tab.web, "URL", Id, .{})));
                try std.testing.expectEqualStrings(expected, o.text(tab.url));
                try w.presentPalette(true);
                try std.testing.expectEqualStrings(expected, ui.native.textField(w.input).text());
                w.dismissPalette();
            }
        }
    }
    var buffer: [128]u8 = undefined;
    const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/received", .{callback_port}))});
    const received = send(o.cls("NSJSONSerialization"), "JSONObjectWithData:options:error:", Id, .{ data, @as(usize, 0), @as(Id, null) });
    try std.testing.expectEqual(@as(usize, 8), send(received, "count", usize, .{}));
    for (0..send(received, "count", usize, .{})) |i| {
        try std.testing.expectEqualStrings("GET", o.text(send(send(received, "objectAtIndex:", Id, .{i}), "objectForKey:", Id, .{str("method")})));
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "OAuth 303 redirects keep the callback destination when its connection fails" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var unavailable_port: c_int = 0;
    const unavailable = origami_test_private_server_start(&unavailable_port);
    try std.testing.expect(unavailable != null);
    origami_test_private_server_stop(unavailable);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, null, true, mode, null);
        defer closeWindow(w);
        const tab = w.selected().?;
        for ([_][]const u8{ "disconnect", "refused", "retry" }) |response| {
            var buffer: [1024]u8 = undefined;
            _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/retry?enabled=0", .{port}))});
            try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/provider", .{port})));
            try waitForPath(tab.web, "/oauth/provider");
            const provider_visit = tab.visit.?;
            const callback_port = if (std.mem.eql(u8, response, "refused")) unavailable_port else port;
            const redirect = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/http?status=303&target=http%3A%2F%2F127.0.0.1%3A{d}%2Fcallback%3Fstate%3Dabc%26iss%3Dhttps%253A%252F%252Fadex.page%26code%3Dfixture%26response%3D{s}", .{ port, callback_port, response }));
            _ = send(tab.web, "loadRequest:", Id, .{send(o.cls("NSURLRequest"), "requestWithURL:", Id, .{redirect})});
            try testWaitScript(tab.web, "document.title === 'Unable to open this page' && document.readyState === 'complete'");
            const expected = try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/callback?state=abc&iss=https%3A%2F%2Fadex.page&code=fixture&response={s}", .{ callback_port, response });
            try std.testing.expectEqualStrings(expected, a.absolute(send(tab.web, "URL", Id, .{})));
            try std.testing.expectEqualStrings(expected, o.text(tab.url));
            try w.presentPalette(true);
            try std.testing.expectEqualStrings(expected, ui.native.textField(w.input).text());
            w.dismissPalette();
            try std.testing.expect(!tab.navigation_pending);
            try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/provider", .{port}), o.text(try w.store.db.string("SELECT url FROM visits WHERE id=?", &.{.{ .integer = provider_visit }})));
            if (std.mem.eql(u8, response, "retry")) {
                _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/oauth/retry?enabled=1", .{port}))});
                try perform(w, .reload);
                try testWaitScript(tab.web, "document.title === 'Loopback callback'");
                try std.testing.expectEqualStrings("/callback", o.text(send(send(tab.web, "URL", Id, .{}), "path", Id, .{})));
                try std.testing.expectEqualStrings("state=abc&iss=https%3A%2F%2Fadex.page&code=fixture&response=retry", o.text(send(send(tab.web, "URL", Id, .{}), "query", Id, .{})));
            }
        }
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "OAuth failure pages preserve error addresses without replacing canceled navigation" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, a.url("about:blank"));
    const tab = w.selected().?;
    try waitForPath(tab.web, "");
    try std.testing.expect(!web_host.showFailure(tab.web, null, null));
    const missing_url = send(o.cls("NSError"), "errorWithDomain:code:userInfo:", Id, .{ str("NSURLErrorDomain"), @as(isize, -1004), @as(Id, null) });
    try std.testing.expect(!web_host.showFailure(tab.web, missing_url, null));
    const info = j.object();
    j.set(info, "NSErrorFailingURLStringKey", str("http://127.0.0.1:4455/callback?state=abc&iss=https%3A%2F%2Fadex.page&code=fixture"));
    j.set(info, "NSLocalizedDescription", str("Connection failed <script>window.injected=true</script> & closed."));
    for ([_]struct { domain: []const u8, code: isize }{
        .{ .domain = "NSURLErrorDomain", .code = -999 },
        .{ .domain = "WebKitErrorDomain", .code = 102 },
        .{ .domain = "WebKitErrorDomain", .code = 204 },
    }) |ignored| {
        const failure = send(o.cls("NSError"), "errorWithDomain:code:userInfo:", Id, .{ str(ignored.domain), ignored.code, info });
        try std.testing.expect(!web_host.showFailure(tab.web, failure, null));
    }
    const failure = send(o.cls("NSError"), "errorWithDomain:code:userInfo:", Id, .{ str("NSURLErrorDomain"), @as(isize, -1004), info });
    try std.testing.expect(web_host.showFailure(tab.web, failure, null));
    try testWaitScript(tab.web, "document.title === 'Unable to open this page' && document.readyState === 'complete'");
    try std.testing.expectEqualStrings("http://127.0.0.1:4455/callback?state=abc&iss=https%3A%2F%2Fadex.page&code=fixture", o.text(tab.url));
    try testWaitScript(tab.web, "!window.injected && !document.querySelector('script') && document.querySelector('p').textContent === 'Connection failed <script>window.injected=true</script> & closed.'");
    try std.testing.expect(origami_test_desktop_isolated());
}

test "a web page's link menu does not open local files" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const files = try TestFiles.init();
    defer files.deinit();
    const local = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("local.html")});
    try std.testing.expect(send(str("<!doctype html><title>Local page</title>"), "writeToURL:atomically:encoding:error:", bool, .{ local, true, @as(usize, 4), @as(Id, null) }));
    const other = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("other.html")});
    var buffer: [128]u8 = undefined;
    const site = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/two", .{port}));
    const w = try makeWindowWithInitial(null, site, true);
    defer closeWindow(w);
    const tab = w.selected().?;
    try waitForPath(tab.web, "/two");
    const windows = app.windows.items.len;
    {
        const menu = origami_test_context_menu(tab.web, null, local, false);
        defer o.release(menu);
        for (0..2) |i| try std.testing.expect(!send(send(menu, "itemAtIndex:", Id, .{i}), "isEnabled", bool, .{}));
        // Neither action opens it, however it is reached.
        openLinkTab(app.delegate, o.sel("openLinkTab:"), send(menu, "itemAtIndex:", Id, .{@as(usize, 0)}));
        menus.openLinkWindow(app.delegate, o.sel("openLinkWindow:"), send(menu, "itemAtIndex:", Id, .{@as(usize, 1)}));
        try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
        try std.testing.expectEqual(windows, app.windows.items.len);
        // The same page's links to the web stay available.
        const web_menu = origami_test_context_menu(tab.web, null, site, false);
        defer o.release(web_menu);
        for (0..2) |i| try std.testing.expect(send(send(web_menu, "itemAtIndex:", Id, .{i}), "isEnabled", bool, .{}));
    }
    // A local page may link to its neighbours, as it can by following the link.
    try load(w, tab, local);
    try testWaitScript(tab.web, "document.title === 'Local page' && document.readyState === 'complete'");
    const menu = origami_test_context_menu(tab.web, null, other, false);
    defer o.release(menu);
    for (0..2) |i| try std.testing.expect(send(send(menu, "itemAtIndex:", Id, .{i}), "isEnabled", bool, .{}));
    send(menu, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    try std.testing.expectEqualStrings(a.absolute(other), o.text(w.tabs.items[1].url));
}

test "context menu new windows request foreground after tracking ends" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const source = try makeWindowMode(null, a.url("about:blank#source"), true, mode, null);
        defer closeWindow(source);
        const source_tab = source.selected().?;
        for ([_][]const u8{ "/two", "/redirect", "/tab-loading" }) |path| {
            var buffer: [160]u8 = undefined;
            const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}{s}", .{ port, path }));
            const before_windows = app.windows.items.len;
            const before_presentations = origami_test_window_presentation_count();
            const menu = origami_test_context_menu(source_tab.web, null, url, false);
            try std.testing.expect(menu != null);
            // A real NSMenu action in AppKit's tracking mode. No website or
            // WindowServer input is needed to reproduce the ordering problem.
            const dispatched = origami_test_menu_action_while_tracking(menu, 1);
            o.release(menu);
            try std.testing.expect(dispatched);
            try std.testing.expectEqual(before_presentations, origami_test_window_presentation_count());
            const deadline = model.now() + 8;
            while ((app.windows.items.len == before_windows or origami_test_window_presentation_count() == before_presentations) and model.now() < deadline) pump();
            try std.testing.expectEqual(before_windows + 1, app.windows.items.len);
            const destination = app.windows.items[app.windows.items.len - 1];
            defer send(destination.native, "performClose:", void, .{@as(Id, null)});
            try std.testing.expectEqual(mode, destination.mode);
            try std.testing.expect(source.selected() == source_tab);
            if (mode == .private) try std.testing.expect(destination.session == source.session);
            try std.testing.expectEqual(before_presentations + 1, origami_test_window_presentation_count());
            try std.testing.expect(origami_test_presented_window() == destination.native);
            if (std.mem.eql(u8, path, "/tab-loading")) {
                while (!eqText(send(destination.web(), "title", Id, .{}), "Tab loading fixture") and model.now() < deadline) pump();
                try std.testing.expect(send(destination.web(), "isLoading", bool, .{}));
                o.release(try testJavaScript(destination.web(), "fetch('/tab-loading-release'); true"));
            }
            try waitForPath(destination.web(), if (std.mem.eql(u8, path, "/redirect")) "/target" else path);
            try std.testing.expect(origami_test_presented_window() == destination.native);
            try std.testing.expect(origami_test_desktop_isolated());
        }
        // Closing a requested window before tracking finishes must not let a
        // retained native window reopen or steal focus from a later request.
        const menu = origami_test_context_menu(source_tab.web, null, a.url("about:blank#queued"), false);
        defer o.release(menu);
        const before_presentations = origami_test_window_presentation_count();
        try std.testing.expect(origami_test_menu_action_while_tracking(menu, 1));
        const cancelled = app.windows.items[app.windows.items.len - 1];
        closeWindow(cancelled);
        try std.testing.expect(origami_test_menu_action_while_tracking(menu, 1));
        const surviving = app.windows.items[app.windows.items.len - 1];
        defer closeWindow(surviving);
        try std.testing.expect(surviving != cancelled);
        const deadline = model.now() + 2;
        while (origami_test_window_presentation_count() == before_presentations and model.now() < deadline) pump();
        try std.testing.expectEqual(before_presentations + 1, origami_test_window_presentation_count());
        try std.testing.expect(origami_test_presented_window() == surviving.native);
        try std.testing.expect(cancelled.closed);
        try std.testing.expect(origami_test_desktop_isolated());
    }
}

fn testWebMenus(w: *Window) !void {
    _ = try w.store.add(.web, null, true);
    try w.sync();
    const tab = w.selected().?;
    // Context-menu history starts with an unvisited WebView, without an
    // about:blank entry preceding the two real local navigation fixtures.
    w.ensureWebView(tab);
    w.dismissPalette();
    try w.attach();
    const web = tab.web;
    const empty = try testNavigationMenu(web, false, false);
    o.release(empty);

    const plus = ui.native.id(w.new_tab_button.?);
    // The symbol lies over the hover square, which is the button's first subview beside horizontal tabs.
    const plus_image = ui.native.id(w.new_tab_icon.?);
    try std.testing.expect(send(plus_image, "superview", Id, .{}) == plus);
    try std.testing.expectEqual(o.Size{ .width = 16, .height = 16 }, native_ui.bounds(plus_image).size);
    try std.testing.expectEqual(native_ui.bounds(tab.cell.?.contents.icon).size, native_ui.bounds(plus_image).size);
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
    _ = menuItem(proposed, "Weiter", null, "", 0, 10);
    const old_back = menuItem(proposed, "Zurück", null, "", 0, 0);
    send(old_back, "setIdentifier:", void, .{str("WKMenuItemIdentifierGoBack")});
    send(proposed, "addItem:", void, .{send(o.cls("NSMenuItem"), "separatorItem", Id, .{})});
    const copy = menuItem(proposed, "Copy", "copy:", "", 0, 8);
    send(copy, "setTarget:", void, .{web});
    const inspect = menuItem(proposed, "Inspect Element", "inspectElement:", "", 0, 0);
    send(inspect, "setIdentifier:", void, .{str("WKMenuItemIdentifierInspectElement")});
    send(inspect, "setTarget:", void, .{web});
    const clicked_node = str("native hit-test node");
    send(inspect, "setRepresentedObject:", void, .{clicked_node});
    const page = origami_test_context_menu(web, proposed, null, false);
    defer o.release(page);
    try std.testing.expectEqual(@as(usize, 5), send(page, "numberOfItems", usize, .{}));
    try std.testing.expect(send(page, "itemAtIndex:", Id, .{@as(usize, 3)}) == copy);
    try std.testing.expect(send(page, "itemAtIndex:", Id, .{@as(usize, 4)}) == inspect);
    try std.testing.expect(send(inspect, "target", Id, .{}) == web);
    try std.testing.expect(send(inspect, "action", o.Sel, .{}) == o.sel("inspectElement:"));
    try std.testing.expect(send(inspect, "representedObject", Id, .{}) == clicked_node);

    const duplicate_window = menuItem(proposed, "Neues Fenster", null, "", 0, 0);
    send(duplicate_window, "setIdentifier:", void, .{str("WKMenuItemIdentifierOpenLinkInNewWindow")});
    const link = origami_test_context_menu(web, proposed, a.url("about:blank#clicked-link"), false);
    defer o.release(link);
    try std.testing.expect(send(link, "numberOfItems", usize, .{}) >= 5);
    const link_inspect = send(link, "itemWithTitle:", Id, .{str("Inspect Element")});
    try std.testing.expect(link_inspect != null and send(link_inspect, "target", Id, .{}) == web);
    try std.testing.expect(send(link_inspect, "representedObject", Id, .{}) == clicked_node);
    try std.testing.expect(send(link, "itemWithTitle:", Id, .{str("Neues Fenster")}) == null);
    send(proposed, "removeItem:", void, .{duplicate_window});
    try std.testing.expectEqualStrings("Open Link in New Tab", o.text(send(send(link, "itemAtIndex:", Id, .{@as(usize, 0)}), "title", Id, .{})));
    try std.testing.expectEqualStrings("Open Link in New Window", o.text(send(send(link, "itemAtIndex:", Id, .{@as(usize, 1)}), "title", Id, .{})));
    try std.testing.expect(!send(link, "allowsContextMenuPlugIns", bool, .{}));
    const later_link = origami_test_context_menu(web, null, a.url("about:blank#other-link"), false);
    defer o.release(later_link);
    const before_tabs = w.tabs.items.len;
    send(link, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
    try std.testing.expectEqual(before_tabs + 1, w.tabs.items.len);
    try std.testing.expect(w.selected() == tab);
    try std.testing.expectEqualStrings("about:blank#clicked-link", o.text(w.tabs.items[w.tabs.items.len - 1].url));
    const before_windows = app.windows.items.len;
    send(link, "performActionForItemAtIndex:", void, .{@as(usize, 1)});
    try std.testing.expectEqual(before_windows + 1, app.windows.items.len);
    const new_window = app.windows.items[app.windows.items.len - 1];
    try std.testing.expectEqualStrings("about:blank#clicked-link", o.text(new_window.selected().?.url));
    const other_window_link = origami_test_context_menu(new_window.web(), null, a.url("about:blank#owning-window"), false);
    defer o.release(other_window_link);
    send(other_window_link, "performActionForItemAtIndex:", void, .{@as(usize, 0)});
    try std.testing.expectEqual(@as(usize, 2), new_window.tabs.items.len);
    try std.testing.expectEqualStrings("about:blank#owning-window", o.text(new_window.tabs.items[1].url));
    try std.testing.expectEqual(before_tabs + 1, w.tabs.items.len);
    send(new_window.native, "performClose:", void, .{@as(Id, null)});
    const editable = origami_test_context_menu(web, proposed, a.url("https://origami.test/editable-link"), true);
    defer o.release(editable);
    try std.testing.expectEqual(@as(usize, 5), send(editable, "numberOfItems", usize, .{}));
    try std.testing.expect(send(editable, "itemAtIndex:", Id, .{@as(usize, 3)}) == copy);

    origami_test_clipboard_install(true);
    defer origami_test_clipboard_install(false);
    const pasteboard = send(o.cls("NSPasteboard"), "generalPasteboard", Id, .{});
    const media_cases = .{
        .{ "Copy Image URL", "https://origami.test/image%20one.png?size=2#image", @as(isize, 0) },
        .{ "Copy Video URL", "https://origami.test/movie.mp4?token=123#t=2", @as(isize, 2) },
        .{ "Copy Audio URL", "https://origami.test/sound.ogg?token=456#audio", @as(isize, 1) },
    };
    inline for (media_cases) |case| {
        const url = a.url(case[1]);
        const image = if (case[2] == 0) url else null;
        const media = if (case[2] != 0) url else null;
        for ([_]bool{ false, true }) |linked| {
            const menu = origami_test_context_media_menu(web, if (linked) null else proposed, if (linked) a.url("about:blank#media-link") else null, image, media, case[2], false);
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
            const later = origami_test_context_media_menu(web, null, null, a.url("https://origami.test/later.png"), null, 0, false);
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

    const develop = send(send(send(app.application, "mainMenu", Id, .{}), "itemWithTitle:", Id, .{str("Develop")}), "submenu", Id, .{});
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
    try std.testing.expect(origami_test_inspector_guard_ready());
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
    try std.testing.expect(origami_test_inspector_presentation_attempted());
    try std.testing.expectEqual(viewport, native_ui.bounds(web));
    try std.testing.expect(send(web, "window", Id, .{}) == w.native);
    const after_origin = try testJavaScript(web, "String(performance.timeOrigin)");
    defer o.release(after_origin);
    try std.testing.expect(eq(time_origin, after_origin));
    try std.testing.expect(send(inspector, "delegate", Id, .{}) == app.delegate);
    const before_inspector_windows = app.windows.items.len;
    const opened = try testJavaScript(frontend, "InspectorFrontendHost.openURLExternally('about:blank#inspector-resource'); true");
    o.release(opened);
    const open_deadline = model.now() + 8;
    while (app.windows.items.len == before_inspector_windows and model.now() < open_deadline) pump();
    try std.testing.expectEqual(before_inspector_windows + 1, app.windows.items.len);
    const inspector_window = app.windows.items[app.windows.items.len - 1];
    try std.testing.expectEqualStrings("about:blank#inspector-resource", o.text(inspector_window.selected().?.url));
    try std.testing.expectEqual(w.mode, inspector_window.mode);
    send(inspector_window.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(origami_test_desktop_isolated());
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

extern "c" fn origami_test_icon_fetch(Id, ?*anyopaque, *const fn (?*anyopaque, Id) callconv(.c) void) Id;
extern "c" fn origami_test_icons_start(Id) void;
extern "c" fn origami_test_icons_stop() void;
extern "c" fn origami_test_icon_requests() c_int;
extern "c" fn origami_test_prepare(Id, bool) void;
extern "c" fn origami_test_desktop_isolated() bool;
extern "c" fn origami_test_click(Id, f64, f64, Id, usize) bool;
extern "c" fn origami_sidebar_resize(Id, f64, bool) void;
extern "c" fn origami_test_key(Id, [*:0]const u8, usize, u16) bool;
fn testClick(control_: Id) !void {
    const bounds = native_ui.bounds(control_);
    try std.testing.expect(origami_test_click(control_, bounds.origin.x + bounds.size.width / 2, bounds.origin.y + bounds.size.height / 2, control_, 0));
}
/// Close shows only while the pointer is over the tab, which comes first.
fn testCloseClick(cell: tab_cell.Cell) !void {
    send(ui.native.id(cell.root), "mouseEntered:", void, .{@as(Id, null)});
    try testClick(ui.native.id(cell.close));
}
extern "c" fn origami_test_wait_keys(Id) bool;
extern "c" fn origami_test_key_event(Id, [*:0]const u8, usize, u16) Id;
fn testShortcut(w: *Window, chars: [*:0]const u8, modifiers: usize, code: u16) !bool {
    const event = origami_test_key_event(w.native, chars, modifiers, code);
    defer o.release(event);
    return send(w.native, "performKeyEquivalent:", bool, .{event});
}
fn testUnhandledZoomShortcut(w: *Window, chars: [*:0]const u8, code: u16) !void {
    const level = send(w.web(), "pageZoom", f64, .{});
    const expected = if (std.mem.eql(u8, std.mem.span(chars), "0")) 1 else level + @as(f64, if (std.mem.eql(u8, std.mem.span(chars), "-")) -0.1 else 0.1);
    try std.testing.expect(origami_test_key(w.native, chars, command, code));
    try std.testing.expect(origami_test_key_up(w.native, chars, command, code));
    try std.testing.expect(origami_test_wait_keys(w.web()));
    try expectPageZoom(w.web(), expected);
    // Reset can leave pageZoom unchanged while magnification commits.
    if (std.mem.eql(u8, std.mem.span(chars), "0")) try expectMagnification(w.web(), 1);
}
const Evaluation = struct { done: bool = false, failed: bool = false, result: Id = null };
fn evaluated(context: ?*anyopaque, result: Id, error_: Id) callconv(.c) void {
    const e: *Evaluation = @ptrCast(@alignCast(context.?));
    e.* = .{ .done = true, .failed = error_ != null, .result = o.retain(result) };
}
fn openWindowCount() usize {
    var count: usize = 0;
    for (app.windows.items) |w| {
        if (!w.closed) count += 1;
    }
    return count;
}
fn pump() void {
    const runloop = send(o.cls("NSRunLoop"), "currentRunLoop", Id, .{});
    const until = send(o.cls("NSDate"), "dateWithTimeIntervalSinceNow:", Id, .{@as(f64, 0.01)});
    _ = send(runloop, "runMode:beforeDate:", bool, .{ str("kCFRunLoopDefaultMode"), until });
}

extern "c" fn origami_test_cookie_set(Id, [*:0]const u8) bool;
extern "c" fn origami_test_cookie_has(Id, [*:0]const u8) c_int;
extern "c" fn origami_test_remove_data_store(Id) void;
extern "c" fn origami_test_private_download() Id;
fn websiteData(web: Id) Id {
    return send(send(web, "configuration", Id, .{}), "websiteDataStore", Id, .{});
}
fn testPrivateWindows() !void {
    const icon_bytes = @embedFile("fixtures/favicon.png");
    origami_test_icons_start(send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ icon_bytes.ptr, icon_bytes.len }));
    defer origami_test_icons_stop();
    const store_id = o.retain(send(o.cls("NSUUID"), "UUID", Id, .{}));
    defer o.release(store_id);
    const previous_data = app.website_data;
    app.website_data = o.retain(send(o.cls("WKWebsiteDataStore"), "dataStoreForIdentifier:", Id, .{store_id}));
    defer {
        o.release(app.website_data);
        app.website_data = previous_data;
        origami_test_remove_data_store(store_id);
    }
    const regular = try makeWindow(null, null);
    defer if (!regular.closed) closeWindow(regular);
    _ = try regular.store.add(.web, a.url("about:blank"), true);
    try regular.sync();
    regular.dismissPalette();
    const disk = regular.store.db;
    const regular_windows = try disk.scalar("SELECT count(*) FROM windows", &.{});
    const regular_visits = try disk.scalar("SELECT count(*) FROM visits", &.{});
    const before_private = app.windows.items.len;
    try std.testing.expect(try testShortcut(regular, "N", command | shift, 45));
    try std.testing.expectEqual(before_private + 1, app.windows.items.len);
    const private = app.windows.items[app.windows.items.len - 1];
    try std.testing.expectEqual(Window.Mode.private, private.mode);
    try std.testing.expectEqualStrings("New Tab — Origami — Private Browsing", o.text(send(private.native, "title", Id, .{})));
    defer if (!private.closed) send(private.native, "performClose:", void, .{@as(Id, null)});
    const separate = try makeWindowMode(null, null, true, .private, null);
    defer if (!separate.closed) send(separate.native, "performClose:", void, .{@as(Id, null)});
    // A separately requested private window starts clean; related windows inherit.
    try std.testing.expect(private.store.db.handle != disk.handle);
    try std.testing.expect(private.store.db.handle != separate.store.db.handle);
    try std.testing.expect(!send(private.session.?.website_data, "isPersistent", bool, .{}));
    try std.testing.expect(private.session.?.website_data != separate.session.?.website_data);
    try std.testing.expect(send(websiteData(regular.web()), "isPersistent", bool, .{}));
    const files = try private.store.db.query("PRAGMA database_list", &.{});
    {
        defer files.deinit();
        while (try files.next()) try std.testing.expectEqualStrings("", files.text(2));
    }
    try std.testing.expectEqual(@as(i64, 2), try private.store.db.scalar("PRAGMA temp_store", &.{}));
    try std.testing.expect(origami_test_cookie_set(private.session.?.website_data, "private-secret"));
    try std.testing.expectEqual(@as(c_int, 1), origami_test_cookie_has(private.session.?.website_data, "private-secret"));
    try std.testing.expectEqual(@as(c_int, 0), origami_test_cookie_has(separate.session.?.website_data, "private-secret"));
    try std.testing.expectEqual(@as(c_int, 0), origami_test_cookie_has(websiteData(regular.web()), "private-secret"));

    private.session.?.icons.fetch = origami_test_icon_fetch;
    const source = private.selected().?;
    try std.testing.expect(source.web == null and private.palette_embedded);
    try load(private, source, a.url("about:blank"));
    _ = send(source.web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Private sentinel</title><link rel=icon href=https://origami.test/private-only.png><h1>Private fixture</h1>"), a.url("https://private.origami.test/sentinel") });
    const deadline = model.now() + 8;
    while ((!eqText(send(source.web, "title", Id, .{}), "Private sentinel") or send(source.web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Private sentinel", o.text(send(source.web, "title", Id, .{})));
    // Exercise the same completion/recording path as ordinary browsing.
    didFinish(app.delegate, o.sel("webView:didFinishNavigation:"), source.web, source.navigation);
    try std.testing.expect(try private.store.db.scalar("SELECT count(*) FROM visits WHERE title='Private sentinel'", &.{}) > 0);
    const stored = try testJavaScript(source.web, "localStorage.setItem('private-sentinel','secret'); localStorage.getItem('private-sentinel')");
    defer o.release(stored);
    try std.testing.expectEqualStrings("secret", o.text(stored));
    const icon_deadline = model.now() + 8;
    while (source.favicon == null and model.now() < icon_deadline) pump();
    try std.testing.expect(source.favicon != null);
    try std.testing.expect(private.session.?.icons.entries.items.len > 0);
    try std.testing.expectEqual(@as(usize, 0), separate.session.?.icons.entries.items.len);
    for (app.icon_cache.entries.items) |entry| try std.testing.expect(!eqText(entry.key, "https://origami.test/private-only.png"));
    separate.session.?.icons.fetch = origami_test_icon_fetch;
    try load(separate, separate.selected().?, a.url("about:blank"));
    _ = send(separate.web(), "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Separate private root</title><link rel=icon href=https://origami.test/private-only.png>"), a.url("https://private.origami.test/other") });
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
    for (app.icon_cache.entries.items) |entry| try std.testing.expect(!eqText(entry.key, "https://origami.test/private-only.png"));

    const closed = try private.store.add(.web, null, true);
    try private.store.db.execute("UPDATE tabs SET url='https://private.origami.test/closed',title='Closed private sentinel' WHERE id=?", &.{value(closed)});
    try private.store.close(closed);
    const reopened_tab = try private.store.reopen();
    try std.testing.expect(reopened_tab != null);
    try std.testing.expectEqualStrings("https://private.origami.test/closed", o.text(try private.store.db.string("SELECT url FROM tabs WHERE id=?", &.{value(reopened_tab)})));
    // Remove the fixture before sync to avoid contacting any external server.
    try private.store.close(reopened_tab);
    try private.store.select(source.id);
    try private.sync();
    try policies.set(private.store.db, .camera, "https://private.origami.test", .allow);
    try model.setZoom(private.store.db, a.url("https://private.origami.test"), 1.5);
    try std.testing.expectEqual(policies.Decision.ask, try policies.get(disk, .camera, "https://private.origami.test"));
    try std.testing.expectEqual(@as(f64, 1), try model.zoom(separate.store.db, a.url("https://private.origami.test")));
    const results = try regular.store.search("Private sentinel");
    {
        defer results.deinit();
        try std.testing.expect(!try results.next());
    }

    // Context-menu child window retains private storage and survives its parent.
    const menu = origami_test_context_menu(source.web, null, a.url("about:blank#private-child"), false);
    defer o.release(menu);
    send(menu, "performActionForItemAtIndex:", void, .{@as(usize, 1)});
    const child = app.windows.items[app.windows.items.len - 1];
    defer if (!child.closed) send(child.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(child.store.db.handle == private.store.db.handle);
    try std.testing.expect(websiteData(child.web()) == websiteData(source.web));
    try std.testing.expectEqual(Window.Mode.private, child.mode);
    try std.testing.expect(child.session == private.session);
    try std.testing.expect(child.iconCache() == private.iconCache());
    const child_results = try separate.store.search("Private sentinel");
    {
        defer child_results.deinit();
        while (try child_results.next()) try std.testing.expect(!std.mem.eql(u8, child_results.text(4), "tab"));
    }
    const config = o.new("WKWebViewConfiguration");
    defer o.release(config);
    const popup = createWeb(app.delegate, o.sel("webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"), source.web, config, null, null);
    try std.testing.expect(popup != null);
    try std.testing.expect(websiteData(popup) == websiteData(source.web));

    // Move the actual live web view; don't reload it or lose its DOM/storage.
    const original_web = source.web;
    try moveTab(private, 0);
    const moved = app.windows.items[app.windows.items.len - 1];
    defer if (!moved.closed) send(moved.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(moved.web() == original_web);
    // Inspector resources follow the inspected view after a move and inherit
    // its private session, even when another regular window is active.
    const moved_inspector = web_inspector.get(original_web);
    try std.testing.expect(send(moved_inspector, "delegate", Id, .{}) == app.delegate);
    send(app.delegate, "windowDidBecomeKey:", void, .{send(o.cls("NSNotification"), "notificationWithName:object:", Id, .{ str("NSWindowDidBecomeKeyNotification"), regular.native })});
    const before_inspector_windows = app.windows.items.len;
    send(send(moved_inspector, "delegate", Id, .{}), "inspector:openURLExternally:", void, .{ moved_inspector, a.url("about:blank#private-inspector-resource") });
    try std.testing.expectEqual(before_inspector_windows + 1, app.windows.items.len);
    const resource_window = app.windows.items[app.windows.items.len - 1];
    try std.testing.expectEqualStrings("about:blank#private-inspector-resource", o.text(resource_window.selected().?.url));
    try std.testing.expectEqual(Window.Mode.private, resource_window.mode);
    try std.testing.expect(resource_window.store.db.handle == moved.store.db.handle);
    try std.testing.expect(websiteData(resource_window.web()) == websiteData(original_web));
    send(resource_window.native, "performClose:", void, .{@as(Id, null)});
    const still_stored = try testJavaScript(moved.web(), "localStorage.getItem('private-sentinel')");
    defer o.release(still_stored);
    try std.testing.expectEqualStrings("secret", o.text(still_stored));
    const download = origami_test_private_download();
    defer o.release(download);
    becameDownload(app.delegate, o.sel("webView:navigationAction:didBecomeDownload:"), moved.web(), null, download);
    try std.testing.expectEqual(@as(i64, 1), try moved.store.db.scalar("SELECT count(*) FROM downloads WHERE source LIKE '%secret-download'", &.{}));
    try std.testing.expectEqual(@as(i64, 0), try disk.scalar("SELECT count(*) FROM downloads WHERE source LIKE '%secret-download'", &.{}));
    downloadFinished(app.delegate, o.sel("downloadDidFinish:"), download);
    try moved.store.select(source.id);
    try moved.sync();

    send(private.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expect(private.downloadManager() == null);
    try std.testing.expectEqual(@as(c_int, 1), origami_test_cookie_has(websiteData(child.web()), "private-secret"));
    try std.testing.expect(try child.store.db.scalar("SELECT count(*) FROM visits", &.{}) > 0);
    try std.testing.expectEqual(regular_windows, try disk.scalar("SELECT count(*) FROM windows", &.{}));
    try std.testing.expectEqual(regular_visits, try disk.scalar("SELECT count(*) FROM visits", &.{}));
    try std.testing.expectEqual(@as(i64, 0), try disk.scalar("SELECT count(*) FROM tabs WHERE url LIKE '%private.origami.test%'", &.{}));
    send(child.native, "performClose:", void, .{@as(Id, null)});
    try testPrivateDownload(moved, disk);
    try std.testing.expect(private.session == null and child.session == null and moved.session == null);
    try std.testing.expectError(error.InvalidParentWindow, makeWindowMode(null, null, true, .private, private));
    const fresh = try makeWindowMode(null, null, true, .private, null);
    defer send(fresh.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expectEqual(@as(c_int, 0), origami_test_cookie_has(fresh.session.?.website_data, "private-secret"));
    try std.testing.expectEqual(@as(i64, 0), try fresh.store.db.scalar("SELECT count(*) FROM visits", &.{}));
    try std.testing.expect(try fresh.store.reopen() == null);
    if (getenv("ORIGAMI_SNAPSHOT")) |path| {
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
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_private_server_start(*c_int) Id;
extern "c" fn origami_test_private_server_stop(Id) void;
extern "c" fn origami_test_context_download(Id, Id) bool;
fn testPrivateDownload(w: *Window, regular: sql.Database) !void {
    const source_web = w.web();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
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
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT received_bytes=22 AND total_bytes=22 AND fraction=1 FROM downloads WHERE source=? AND status='completed'", &.{value(str(a.absolute(url)))}));
    const saved = o.retain(a.url(o.text(destination)));
    defer o.release(saved);
    const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{saved});
    const content = send(send(o.cls("NSString"), "alloc", Id, .{}), "initWithData:encoding:", Id, .{ data, @as(usize, 4) });
    defer o.release(content);
    try std.testing.expectEqualStrings("Origami download test\n", o.text(content));
    try std.testing.expectEqual(@as(i64, 0), try regular.scalar("SELECT count(*) FROM downloads WHERE source=?", &.{value(str(a.absolute(url)))}));
    try w.store.db.execute("INSERT INTO downloads(id,source,name,status,started_at) VALUES ('retry-private',?,'report','failed',0)", &.{value(str(a.absolute(url)))});
    app.retryDownloadById(w, "retry-private");
    const retried_deadline = model.now() + 10;
    while (!eqText(try w.store.db.string("SELECT status FROM downloads WHERE id='retry-private'", &.{}), "completed") and model.now() < retried_deadline) pump();
    try std.testing.expectEqualStrings("completed", o.text(try w.store.db.string("SELECT status FROM downloads WHERE id='retry-private'", &.{})));
    try std.testing.expect(websiteData(w.session.?.download_host) == websiteData(source_web));
    try std.testing.expect(!send(websiteData(w.session.?.download_host), "isPersistent", bool, .{}));
    send(w.native, "performClose:", void, .{@as(Id, null)});
    // Closing private storage forgets the record but never deletes saved files.
    try std.testing.expect(send(files, "fileExistsAtPath:", bool, .{send(saved, "path", Id, .{})}));
}

extern "c" var NSURLQuarantinePropertiesKey: Id;
fn testDownloadInitiation() !void {
    app.download_manager = .{ .db = app.database.?, .delegate = app.delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    defer {
        app.download_manager.?.deinit();
        app.download_manager = null;
    }
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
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
            try std.testing.expect(origami_test_context_download(web, image_url));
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
            .{ "document.getElementById('attachment').click(); true", "Origami attachment test\n", "attachment.txt" },
            .{ "save('/inline-download', 'javascript.txt'); true", "Origami attachment test\n", "javascript.txt" },
            .{ "saveBlob(); true", "Origami blob test\n", "blob.txt" },
            .{ "fetch('/inline-download').then(r => r.blob()).then(b => save(URL.createObjectURL(b), 'fetch.txt')); true", "Origami attachment test\n", "fetch.txt" },
            .{ "save('data:text/plain,Origami%20data%20test%0A', 'data.txt'); true", "Origami data test\n", "data.txt" },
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
            send(app.delegate, "_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:", void, .{ web, pdf_data, str("inline.pdf"), str("application/pdf"), pdf_url });
            try std.testing.expectEqual(before_pdf + 1, try w.store.db.scalar("SELECT count(*) FROM downloads WHERE source=? AND status='completed'", &.{.{ .text = a.absolute(pdf_url) }}));
            const saved_pdf = a.url(o.text(try w.store.db.string("SELECT destination FROM downloads WHERE source=? ORDER BY started_at DESC LIMIT 1", &.{.{ .text = a.absolute(pdf_url) }})));
            try std.testing.expectEqualStrings(if (attempt == 0) "inline.pdf" else "inline (1).pdf", o.text(send(saved_pdf, "lastPathComponent", Id, .{})));
            const saved_data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{saved_pdf});
            try std.testing.expectEqual(send(pdf_data, "length", usize, .{}), send(saved_data, "length", usize, .{}));
            try std.testing.expectEqualSlices(u8, send(pdf_data, "bytes", [*]const u8, .{})[0..send(pdf_data, "length", usize, .{})], send(saved_data, "bytes", [*]const u8, .{})[0..send(saved_data, "length", usize, .{})]);
            // Origami writes this file itself, and marks it as WebKit marks the downloads above.
            var quarantine: Id = null;
            try std.testing.expect(send(saved_pdf, "getResourceValue:forKey:error:", bool, .{ &quarantine, NSURLQuarantinePropertiesKey, @as(Id, null) }));
            try std.testing.expect(eqText(send(quarantine, "objectForKey:", Id, .{str("LSQuarantineType")}), "LSQuarantineTypeWebDownload"));
            try std.testing.expectEqual(model.Kind.downloads, w.selected().?.kind);
        }
    }
    try app.database.?.execute("DELETE FROM settings WHERE key='downloads.directory'", &.{});
}

fn testDownloadProgressEvents() !void {
    app.download_manager = .{ .db = app.database.?, .delegate = app.delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    defer {
        app.download_manager.?.deinit();
        app.download_manager = null;
    }
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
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
        const page = w.downloads_page orelse return error.MissingDownloadsPage;
        try std.testing.expectEqual(@as(usize, 1), page.activeDownloadCount());
        const native_page = w.native_page;
        const initial_fraction = (page.progressFor(o.text(id)) orelse return error.MissingDownloadRow).fraction;
        const progress_deadline = model.now() + 8;
        while (((page.progressFor(o.text(id)) orelse return error.MissingDownloadRow).fraction <= initial_fraction) and model.now() < progress_deadline) pump();
        const updated = page.progressFor(o.text(id)) orelse return error.MissingDownloadRow;
        try std.testing.expect(updated.fraction > initial_fraction);
        try std.testing.expect(w.native_page == native_page);
        try std.testing.expect(w.downloads_page == page);
        try std.testing.expectEqualStrings(o.text(downloadBytes(try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)}), try w.store.db.scalar("SELECT total_bytes FROM downloads WHERE id=?", &.{value(id)}))), updated.label);
        const manager = w.downloadManager().?;
        try std.testing.expect(page.host.click("Cancel"));
        const cancel_deadline = model.now() + 8;
        while (!eqText(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)}), "cancelled") and model.now() < cancel_deadline) pump();
        try std.testing.expectEqualStrings("cancelled", o.text(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)})));
        // Retry from the source so the fixture need not implement HTTP ranges.
        try w.store.db.execute("UPDATE downloads SET resume_data=NULL WHERE id=?", &.{value(id)});
        try std.testing.expect(page.host.click("Retry"));
        const retry_deadline = model.now() + 8;
        const previous_bytes = try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)});
        while (try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)}) == previous_bytes and model.now() < retry_deadline) pump();
        try std.testing.expect(try w.store.db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(id)}) != previous_bytes);
        manager.cancel(o.text(id));
        const final_deadline = model.now() + 8;
        while (!eqText(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)}), "cancelled") and model.now() < final_deadline) pump();
        try std.testing.expectEqualStrings("cancelled", o.text(try w.store.db.string("SELECT status FROM downloads WHERE id=?", &.{value(id)})));
        try std.testing.expect(page.host.click("Clear Finished"));
        try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM downloads", &.{}));
        try std.testing.expect(w.downloads_page == page);
    }
    try app.database.?.execute("DELETE FROM settings WHERE key='downloads.directory'", &.{});
}

test "rui downloads page adapts to narrow windows and appearance changes" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    defer closeWindow(w);
    // A real sidebar brings the content below the window's minimum width.
    try w.setVerticalTabs(true);
    const sidebar_and_insets = 680 - 400;
    const previous_width = app.sidebar_width;
    defer app.sidebar_width = previous_width;
    origami_sidebar_resize(w.native, sidebar_and_insets - 2 * app.content_inset, false);
    try perform(w, .downloads);
    const page = w.downloads_page orelse return error.MissingDownloadsPage;
    for ([_]bool{ false, true }) |populated| {
        if (populated) {
            try w.store.db.exec(
                \\INSERT INTO downloads(id,source,destination,name,status,started_at,received_bytes,total_bytes,fraction,error) VALUES
                \\('finished','https://documents.research.example.test/report.pdf','file:///tmp/report.pdf','Annual report and supporting documents for the research programme.pdf','completed',3,2048,2048,1,NULL),
                \\('active','https://media.example.test/seaside.mov',NULL,'Seaside.mov','downloading',2,3145728,8388608,0.375,NULL),
                \\('failed','https://files.example.test/archive.zip',NULL,'Archive.zip','failed',1,0,0,0,'The network connection was lost.');
            );
            downloadsChanged();
        }
        for ([_]bool{ false, true }) |dark| {
            const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(if (dark) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua")});
            send(w.native, "setAppearance:", void, .{appearance});
            for ([_]f64{ 1100, 400 }) |width| {
                send(w.native, "setContentSize:", void, .{o.Size{ .width = width + sidebar_and_insets, .height = 720 }});
                w.layout();
                send(page.view(), "layoutSubtreeIfNeeded", void, .{});
                try std.testing.expect(w.downloads_page == page);
                try std.testing.expectEqual(width, native_ui.bounds(page.view()).size.width);
                try std.testing.expectEqual(native_ui.bounds(w.content), v(page.view()).frame());
                try std.testing.expectEqual(@as(usize, @intFromBool(populated)), page.activeDownloadCount());
                if (getenv("ORIGAMI_SNAPSHOT")) |path| {
                    var file: [4096]u8 = undefined;
                    const name = try std.fmt.bufPrint(&file, "{s}.{s}-{s}-{s}.png", .{
                        std.mem.span(path),
                        if (dark) "dark" else "light",
                        if (width < 520) "narrow" else "wide",
                        if (populated) "populated" else "empty",
                    });
                    for (0..5) |_| pump();
                    try snapshotRegion(w.content, native_ui.bounds(w.content), name);
                }
            }
        }
    }
    try std.testing.expect(page.host.click("Clear Finished"));
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM downloads", &.{}));
    try std.testing.expectEqual(@as(f64, 0.375), page.progressFor("active").?.fraction);
    try std.testing.expect(origami_test_desktop_isolated());
}

test "rui downloads page and notice dialog work live in Origami" {
    const p = o.pool();
    defer o.release(p);
    try prepareTestApplication();
    defer finishTestApplication();
    try testDownloadProgressEvents();
    const w = try makeWindow(null, a.url("about:blank"));
    defer closeWindow(w);
    w.dismissPalette();
    w.showNotice(w.selected().?, "Notice Title", "Notice body");
    try std.testing.expect(w.dialog != null and w.dialog.?.kind == .notice);
    try std.testing.expect(w.dialog_ui != null);
    try std.testing.expect(w.dialog_ui.?.click("OK"));
    try std.testing.expect(w.dialog == null);
    try std.testing.expect(w.dialog_ui == null);
}

extern "c" fn origami_test_drag_create(Id, Id, Id, f64) Id;
extern "c" fn origami_test_drag_dispose(Id) void;
extern "c" fn origami_test_drag_location(Id, Id, f64, f64) void;
extern "c" fn origami_test_drag_file_urls_only(Id, Id) void;
extern "c" fn origami_test_drag_target(Id) Id;
extern "c" fn origami_test_drag_images(Id) bool;
extern "c" fn origami_test_tab_drag_start(Id) bool;
extern "c" fn origami_test_tab_ghost_pixels(Id) bool;
extern "c" fn origami_test_tab_drag_fixed_size(Id, bool) bool;
extern "c" fn origami_test_tab_drag_end(Id, bool) void;
extern "c" fn origami_test_tab_drag_release(Id, f64, f64, bool) void;
extern "c" fn origami_test_tab_preview_contents(Id) bool;
extern "c" fn origami_test_tab_drag_move(Id, Id, f64, f64) void;

fn testTabDragAppearances() !void {
    const old_appearance = o.retain(send(app.application, "appearance", Id, .{}));
    const old_current = o.retain(send(o.cls("NSAppearance"), "currentAppearance", Id, .{}));
    defer {
        send(app.application, "setAppearance:", void, .{old_appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{old_current});
        o.release(old_appearance);
        o.release(old_current);
    }
    try testTabGhostAppearance();
    const appearance = send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str("NSAppearanceNameAqua")});
    send(app.application, "setAppearance:", void, .{appearance});
    send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
    try testTabDragging();
    try testMultiWindowTabDragging();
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
        send(app.application, "setAppearance:", void, .{appearance});
        send(o.cls("NSAppearance"), "setCurrentAppearance:", void, .{appearance});
        send(w.native, "setAppearance:", void, .{appearance});
        cell.selected = null;
        cell.update(0, "Glass tab drag", true, favicon, "globe");
        try std.testing.expect(origami_test_tab_drag_start(button));
        defer origami_test_tab_drag_end(button, false);
        if (cell.glass != null) try std.testing.expect(origami_test_tab_ghost_pixels(button));
        // Render the production ghost panel itself, including its clear
        // background, without ever ordering it onto the desktop.
        const image = send(button, "dragTabImage", Id, .{});
        const size = send(image, "size", o.Size, .{});
        const rect = o.rect(0, 0, size.width, size.height);
        const overlay = @import("tab_drag.zig").origami_tab_overlay_create(rect, image, rect);
        defer o.release(overlay);
        send(overlay, "setAppearance:", void, .{appearance});
        try tabGoldenView(send(overlay, "contentView", Id, .{}), name, "tab-drag-ghost");
    }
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
    const first = w.tabs.items[0];
    const second = w.tabs.items[1];
    const third = w.tabs.items[2];
    const button = ui.native.id(first.cell.?.button);
    const web = first.web;
    const cell = ui.native.id(first.cell.?.root);
    const indicator = send(w.strip_doc, "insertion", Id, .{});
    try std.testing.expect(origami_test_tab_drag_start(button));
    try std.testing.expect(origami_test_tab_drag_fixed_size(button, false));
    try std.testing.expect(w.palette_embedded and w.input != null and w.selected() == first);
    try std.testing.expect(send(cell, "isHidden", bool, .{}));
    // Hovering anywhere in the source's gap keeps its current position.
    for ([_]f64{ 0.25, 0.75 }) |fraction| {
        const unchanged = origami_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(0) + w.tabLayout().width * fraction);
        defer origami_test_drag_dispose(unchanged);
        try std.testing.expectEqual(@as(usize, 16), send(w.strip_doc, "draggingUpdated:", usize, .{unchanged}));
        try std.testing.expect(send(indicator, "isHidden", bool, .{}));
    }
    // Entering the next tab's leading edge swaps immediately and holds the
    // preview steady through repeated updates.
    const boundary = origami_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(1) - 0.1);
    defer origami_test_drag_dispose(boundary);
    origami_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(1) - 0.1, 20);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{boundary});
    try std.testing.expectEqual(@as(?usize, 0), first.cell.?.drag_index);
    origami_test_drag_location(boundary, w.strip_doc, w.tabLayout().x(1), 20);
    origami_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(1), 20);
    for (0..3) |_| {
        _ = send(w.strip_doc, "draggingUpdated:", usize, .{boundary});
        try std.testing.expectEqual(@as(?usize, 1), first.cell.?.drag_index);
        try std.testing.expectEqual(w.tabLayout().x(0), second.cell.?.root.frame().origin.x);
    }
    // Horizontal tabs touch, so just before that edge is the left tab again.
    origami_test_drag_location(boundary, w.strip_doc, w.tabLayout().x(1) - 0.1, 20);
    origami_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(1) - 0.1, 20);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{boundary});
    try std.testing.expectEqual(@as(?usize, 0), first.cell.?.drag_index);
    const moving = origami_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(2));
    defer origami_test_drag_dispose(moving);
    origami_test_tab_drag_move(button, w.strip_doc, w.tabLayout().x(2), 20);
    try std.testing.expectEqual(@as(usize, 16), send(w.strip_doc, "draggingEntered:", usize, .{moving}));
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
    try std.testing.expect(w.tabs.items[0] == second and w.tabs.items[1] == third and w.tabs.items[2] == first);
    try std.testing.expect(w.selected() == first and first.web == web and ui.native.id(first.cell.?.button) == button);
    try std.testing.expect(!w.tab_drag_active and send(indicator, "isHidden", bool, .{}));
    try std.testing.expect(send(cell, "isHidden", bool, .{}));
    origami_test_tab_drag_end(button, true);
    try std.testing.expect(!send(cell, "isHidden", bool, .{}));
    // Cancelling and incompatible-window drops cannot change either order.
    try std.testing.expect(origami_test_tab_drag_start(button));
    const cancelled = origami_test_drag_create(w.strip_doc, button, null, 30);
    defer origami_test_drag_dispose(cancelled);
    origami_test_tab_drag_move(button, w.strip_doc, 30, 20);
    _ = send(w.strip_doc, "draggingEntered:", usize, .{cancelled});
    try std.testing.expectEqual(w.tabLayout().x(0), first.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(1), second.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(w.tabLayout().x(2), third.cell.?.root.frame().origin.x);
    send(w.strip_doc, "draggingExited:", void, .{cancelled});
    origami_test_tab_drag_move(button, w.root, 400, 200);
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
        const unchanged = origami_test_drag_create(w.strip_doc, button, null, w.tabLayout().x(2) + w.tabLayout().width * fraction);
        defer origami_test_drag_dispose(unchanged);
        _ = send(w.strip_doc, "draggingUpdated:", usize, .{unchanged});
        try std.testing.expect(send(indicator, "isHidden", bool, .{}));
        try std.testing.expectEqual(w.tabLayout().x(0), second.cell.?.root.frame().origin.x);
        try std.testing.expectEqual(w.tabLayout().x(1), third.cell.?.root.frame().origin.x);
        try std.testing.expectEqual(w.tabLayout().x(2), first.cell.?.root.frame().origin.x);
        try std.testing.expect(send(w.strip_doc, "performDragOperation:", bool, .{unchanged}));
        try std.testing.expect(w.tabs.items[2] == first and send(cell, "isHidden", bool, .{}));
    }
    origami_test_tab_drag_end(button, false);
    try std.testing.expect(!send(cell, "isHidden", bool, .{}));
    // Escape can end the source while the destination still has a live preview.
    // Restore its final frame while hidden, before handing back the real cell.
    try std.testing.expect(origami_test_tab_drag_start(button));
    origami_test_tab_drag_move(button, w.strip_doc, 30, 20);
    _ = send(w.strip_doc, "draggingEntered:", usize, .{cancelled});
    try std.testing.expectEqual(w.tabLayout().x(0), first.cell.?.root.frame().origin.x);
    origami_test_tab_drag_end(button, false);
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
    const edge = origami_test_drag_create(w.strip_doc, button, null, 2);
    defer origami_test_drag_dispose(edge);
    _ = send(w.strip_doc, "draggingUpdated:", usize, .{edge});
    try std.testing.expectEqual(@as(?usize, 0), first.cell.?.drag_index);
    send(w.strip_doc, "draggingExited:", void, .{edge});
    const right_edge = origami_test_drag_create(w.strip_doc, button, null, native_ui.bounds(w.strip).size.width - 2);
    defer origami_test_drag_dispose(right_edge);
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
    const incoming = origami_test_drag_create(w.strip_doc, null, files, w.tabLayout().x(1) - 5);
    defer origami_test_drag_dispose(incoming);
    const count = w.tabs.items.len;
    try std.testing.expectEqual(@as(usize, 1), send(w.strip_doc, "draggingEntered:", usize, .{incoming}));
    try std.testing.expectEqual(@as(usize, 2), send(incoming, "numberOfValidItemsForDrop", usize, .{}));
    send(w.strip_doc, "updateDraggingItemsForDrag:", void, .{incoming});
    try std.testing.expect(origami_test_drag_images(incoming));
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
    const unsupported = origami_test_drag_create(other.strip_doc, null, unsupported_files, 30);
    defer origami_test_drag_dispose(unsupported);
    try std.testing.expect(send(other.strip_doc, "performDragOperation:", bool, .{unsupported}));
    const unsupported_web = other.selected().?.web;
    const deadline = model.now() + 8;
    while (!eqText(send(unsupported_web, "title", Id, .{}), "Cannot preview this file") and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Cannot preview this file", o.text(send(unsupported_web, "title", Id, .{})));
    try std.testing.expectEqualStrings(a.absolute(binary), a.absolute(send(unsupported_web, "URL", Id, .{})));
    // Missing files and directories do not manufacture empty tabs.
    const invalid_urls = [_]Id{ directory, send(directory, "URLByAppendingPathComponent:", Id, .{str("missing.html")}) };
    const invalid_files = send(o.cls("NSArray"), "arrayWithObjects:count:", Id, .{ &invalid_urls, @as(usize, 2) });
    const invalid = origami_test_drag_create(w.strip_doc, null, invalid_files, 20);
    defer origami_test_drag_dispose(invalid);
    try std.testing.expectEqual(@as(usize, 0), send(w.strip_doc, "draggingEntered:", usize, .{invalid}));
    try std.testing.expect(!send(w.strip_doc, "performDragOperation:", bool, .{invalid}));
    try std.testing.expectEqual(count + 2, w.tabs.items.len);
    // Existing click behavior and close-button indexing survive a drag/reorder.
    try testClick(button);
    try std.testing.expect(w.selected() == first);
    try testClick(button);
    try std.testing.expect(w.input != null);
    w.dismissPalette();
    try testCloseClick(first.cell.?);
    try std.testing.expectEqual(count + 1, w.tabs.items.len);
    try std.testing.expect(origami_test_desktop_isolated());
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
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(html), a.url("https://origami.test/files") });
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
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Tab drag preview</title><body style='margin:0;background:#176bc0;color:white;height:100vh;font:18px system-ui'><main style='padding:48px'><h1>Live contents</h1><p>This page stays alive while its tab moves between windows.</p><p>The drag preview shows these page pixels, without a title bar.</p></main><script>window.dragSentinel='preserved'</script>"), a.url("https://tab-drag.origami.test/preview") });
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
    try std.testing.expect(origami_test_tab_preview_contents(button));
    send(button, "mouseExited:", void, .{@as(Id, null)});
    const destination = try makeWindowWithInitial(null, null, false);
    defer if (!destination.closed) send(destination.native, "performClose:", void, .{@as(Id, null)});
    for (0..2) |_| _ = try destination.store.add(.web, null, false);
    try destination.sync();
    dragFixtureWindow(destination, 1100, 200);
    const before = destination.tabs.items[0];
    const after = destination.tabs.items[1];
    try std.testing.expect(origami_test_tab_drag_start(button));
    try std.testing.expect(origami_test_tab_drag_fixed_size(button, true));
    origami_test_tab_drag_move(button, source.root, 450, 220);
    const drop = origami_test_drag_create(destination.strip_doc, button, null, destination.tabLayout().x(1));
    defer origami_test_drag_dispose(drop);
    origami_test_tab_drag_move(button, destination.strip_doc, destination.tabLayout().x(1), 20);
    try std.testing.expectEqual(@as(usize, 16), send(destination.strip_doc, "draggingEntered:", usize, .{drop}));
    try std.testing.expect(destination.tab_drag_external);
    try std.testing.expectEqual(destination.tabLayout().x(2), after.cell.?.root.frame().origin.x);
    try std.testing.expectEqual(@as(usize, 2), destination.tabs.items.len);
    try std.testing.expect(!send(button, "dragShowingContents", bool, .{}));
    send(destination.strip_doc, "draggingExited:", void, .{drop});
    origami_test_tab_drag_move(button, destination.root, 450, 220);
    try std.testing.expect(send(button, "dragShowingContents", bool, .{}));
    try std.testing.expectEqual(destination.tabLayout().x(1), after.cell.?.root.frame().origin.x);
    origami_test_tab_drag_move(button, destination.strip_doc, destination.tabLayout().x(1), 20);
    _ = send(destination.strip_doc, "draggingEntered:", usize, .{drop});
    try std.testing.expect(send(destination.strip_doc, "performDragOperation:", bool, .{drop}));
    try std.testing.expectEqual(@as(usize, 1), source.tabs.items.len);
    try std.testing.expect(destination.tabs.items[0] == before and destination.tabs.items[1] == page and destination.tabs.items[2] == after);
    try std.testing.expect(destination.selected() == page and page.web == web);
    try std.testing.expect(send(ui.native.id(page.cell.?.root), "isHidden", bool, .{}));
    origami_test_tab_drag_end(button, true);
    try std.testing.expect(!send(ui.native.id(page.cell.?.root), "isHidden", bool, .{}));
    const state = try testJavaScript(web, "window.dragSentinel");
    defer o.release(state);
    try std.testing.expectEqualStrings("preserved", o.text(state));
    const moved_origin = try testJavaScript(web, "String(performance.timeOrigin)");
    defer o.release(moved_origin);
    try std.testing.expectEqualStrings(o.text(origin), o.text(moved_origin));
    // Internal webpages use content previews; native Downloads keeps its tab image.
    for ([_]model.Kind{ .settings, .history, .downloads }) |kind| {
        const native = try makeWindowWithInitial(null, null, false);
        defer if (!native.closed) send(native.native, "performClose:", void, .{@as(Id, null)});
        _ = try native.store.add(kind, null, true);
        try native.sync();
        dragFixtureWindow(native, 100, 300);
        if (native.web() != null) try testWaitScript(native.web(), "document.readyState === 'complete'");
        const native_button = ui.native.id(native.selected().?.cell.?.button);
        try std.testing.expect(origami_test_tab_drag_start(native_button));
        try std.testing.expect(origami_test_tab_drag_fixed_size(native_button, kind != .downloads));
        // The size helper visits outside coordinates; end that session before
        // checking an inside-to-outside sequence with a fresh visibility latch.
        origami_test_tab_drag_end(native_button, false);
        try std.testing.expect(origami_test_tab_drag_start(native_button));
        origami_test_tab_drag_move(native_button, native.root, 450, 220);
        const native_frame = v(native.native).frame();
        origami_test_tab_drag_move(native_button, null, native_frame.origin.x - 80, native_frame.origin.y - 80);
        origami_test_tab_drag_end(native_button, false);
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
    const frame = v(solo.native).frame();
    const x = frame.origin.x - 80;
    const y = frame.origin.y - 80;
    try std.testing.expect(origami_test_tab_drag_start(single_button));
    origami_test_tab_drag_move(single_button, solo.root, 450, 220);
    origami_test_tab_drag_move(single_button, null, x, y);
    try std.testing.expect(solo.tab_drag_window_hidden and !solo.closed);
    // Passing through either the old content area or its former tab strip must
    // not make the source reappear while the ghost is still being dragged.
    origami_test_tab_drag_move(single_button, null, frame.origin.x + frame.size.width / 2, frame.origin.y + frame.size.height / 2);
    try std.testing.expect(solo.tab_drag_window_hidden);
    origami_test_tab_drag_move(single_button, null, frame.origin.x + 200, frame.origin.y + frame.size.height - 20);
    try std.testing.expect(solo.tab_drag_window_hidden);
    origami_test_tab_drag_move(single_button, null, x, y);
    try std.testing.expect(solo.tab_drag_window_hidden);
    try std.testing.expect(solo.selected() == single_tab);
    const window_count = app.windows.items.len;
    origami_test_tab_drag_release(single_button, x, y, true);
    try std.testing.expect(!solo.tab_drag_window_hidden and !solo.closed);
    try std.testing.expectEqual(window_count, app.windows.items.len);
    try std.testing.expect(origami_test_tab_drag_start(single_button));
    origami_test_tab_drag_move(single_button, null, frame.origin.x + 200, frame.origin.y + frame.size.height - 20);
    try std.testing.expect(!solo.tab_drag_window_hidden);
    origami_test_tab_drag_move(single_button, null, x, y);
    try std.testing.expect(solo.tab_drag_window_hidden);
    origami_test_tab_drag_release(single_button, x, y, false);
    try std.testing.expect(solo.closed and solo.tabs.items.len == 0);
    const detached = app.windows.items[app.windows.items.len - 1];
    defer if (!detached.closed) send(detached.native, "performClose:", void, .{@as(Id, null)});
    try std.testing.expectEqual(window_count + 1, app.windows.items.len);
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
    try std.testing.expect(!origami_tab_drag_accept(private.strip_doc, destination.strip_doc, page.id));
    try std.testing.expect(!origami_tab_drag_accept(destination.strip_doc, private.strip_doc, private_tab.id));
    try std.testing.expect(!origami_tab_drag_accept(independent.strip_doc, private.strip_doc, private_tab.id));
    try std.testing.expect(origami_tab_drag_accept(related.strip_doc, private.strip_doc, private_tab.id));
    const private_button = ui.native.id(private_tab.cell.?.button);
    try std.testing.expect(origami_test_tab_drag_start(private_button));
    const private_drop = origami_test_drag_create(related.strip_doc, private_button, null, 30);
    defer origami_test_drag_dispose(private_drop);
    origami_test_tab_drag_move(private_button, related.strip_doc, 30, 20);
    try std.testing.expectEqual(@as(usize, 16), send(related.strip_doc, "draggingEntered:", usize, .{private_drop}));
    try std.testing.expect(send(related.strip_doc, "performDragOperation:", bool, .{private_drop}));
    origami_test_tab_drag_end(private_button, true);
    try std.testing.expect(private.closed and related.selected() == private_tab);
    try std.testing.expect(private_tab.web == private_web and websiteData(private_web) == private_data);
    try std.testing.expect(private.session == null);
    try std.testing.expectEqual(@as(usize, 1), related.session.?.users);
    try std.testing.expectEqual(@as(usize, 1), try related.store.count());
    try std.testing.expect(origami_test_desktop_isolated());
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
        try std.testing.expectEqual(@as(usize, 3), send(app.delegate, "_webView:dragDestinationActionMaskForDraggingInfo:", usize, .{ web, @as(Id, null) }));
        const drag = origami_test_drag_create(web, null, files.urls, 30);
        defer origami_test_drag_dispose(drag);
        origami_test_drag_file_urls_only(drag, files.urls);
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
        origami_test_drag_location(drag, web, 30, 300);
        _ = send(web, "draggingEntered:", usize, .{drag});
        _ = send(web, "draggingUpdated:", usize, .{drag});
        o.release(try testJavaScript(web, "'flush drag IPC'"));
        try std.testing.expectEqual(@as(usize, 0), send(web, "draggingUpdated:", usize, .{drag}));
        send(web, "draggingExited:", void, .{drag});
        // Use the original NSURL pasteboard representation for native inputs.
        const single = send(o.cls("NSArray"), "arrayWithObject:", Id, .{send(files.urls, "firstObject", Id, .{})});
        const input_drag = origami_test_drag_create(web, null, single, 30);
        defer origami_test_drag_dispose(input_drag);
        origami_test_drag_location(input_drag, web, 30, 100);
        _ = send(web, "draggingEntered:", usize, .{input_drag});
        const input_deadline = model.now() + 3;
        while (send(web, "draggingUpdated:", usize, .{input_drag}) == 0 and model.now() < input_deadline) pump();
        try std.testing.expect(send(web, "prepareForDragOperation:", bool, .{input_drag}));
        try std.testing.expect(send(web, "performDragOperation:", bool, .{input_drag}));
        try testFileResult(web, false);
        _ = try w.store.add(.web, a.url("about:blank"), true);
        try w.sync();
        try std.testing.expectEqual(@as(usize, 0), send(app.delegate, "_webView:dragDestinationActionMaskForDraggingInfo:", usize, .{ web, @as(Id, null) }));
        try w.presentPalette(false);
        try std.testing.expectEqual(@as(usize, 0), send(app.delegate, "_webView:dragDestinationActionMaskForDraggingInfo:", usize, .{ w.web(), @as(Id, null) }));
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_open_panel_install(bool) void;
extern "c" fn origami_test_open_panel() Id;
extern "c" fn origami_test_open_panel_parent() Id;
extern "c" fn origami_test_open_panel_complete(Id, bool) void;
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
    const panel = origami_test_open_panel();
    try std.testing.expect(panel != null and origami_test_open_panel_parent() == w.native);
    try std.testing.expectEqual(multiple, send(panel, "allowsMultipleSelection", bool, .{}));
    try std.testing.expectEqual(directories, send(panel, "canChooseDirectories", bool, .{}));
    try std.testing.expectEqual(!directories, send(panel, "canChooseFiles", bool, .{}));
    try std.testing.expect(!send(panel, "canCreateDirectories", bool, .{}));
}
fn testWebFilePanels() !void {
    origami_test_open_panel_install(true);
    defer {
        if (origami_test_open_panel() != null) origami_test_open_panel_complete(null, false);
        origami_test_open_panel_install(false);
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
        const content_types = send(origami_test_open_panel(), "allowedContentTypes", Id, .{});
        try std.testing.expectEqual(@as(usize, 3), send(content_types, "count", usize, .{}));
        inline for (.{ "public.plain-text", "public.image", "com.adobe.pdf" }) |identifier| {
            const type_ = send(o.cls("UTType"), "typeWithIdentifier:", Id, .{str(identifier)});
            try std.testing.expect(send(content_types, "containsObject:", bool, .{type_}));
        }
        const single = send(o.cls("NSArray"), "arrayWithObject:", Id, .{send(files.urls, "firstObject", Id, .{})});
        origami_test_open_panel_complete(single, true);
        try std.testing.expect(w.file_panel == null);
        try testFileResult(web, false);
        o.release(try testJavaScript(web, "window.result=''; 'reset'"));
        try testOpenFilePanel(w, .multiple, true, false);
        try std.testing.expectEqual(@as(usize, 0), send(send(origami_test_open_panel(), "allowedContentTypes", Id, .{}), "count", usize, .{}));
        origami_test_open_panel_complete(files.urls, true);
        try testFileResult(web, true);
        o.release(try testJavaScript(web, "window.result=''; 'reset'"));
        try testOpenFilePanel(w, .single, false, false);
        origami_test_open_panel_complete(null, false);
        const cancelled = try testJavaScript(web, "window.result");
        defer o.release(cancelled);
        try std.testing.expectEqualStrings("", o.text(cancelled));
        inline for (.{
            .{ "single.accept='audio/*,video/*'; 'accept filter'", @as(usize, 2) },
            .{ "single.accept='.txt,text/plain,.txt'; 'accept filter'", @as(usize, 1) },
            .{ "single.accept='application/x-origami-unknown'; 'accept filter'", @as(usize, 0) },
            .{ "single.accept='.origami-test-ext'; 'accept filter'", @as(usize, 1) },
        }) |filter| {
            o.release(try testJavaScript(web, filter[0]));
            try testOpenFilePanel(w, .single, false, false);
            try std.testing.expectEqual(filter[1], send(send(origami_test_open_panel(), "allowedContentTypes", Id, .{}), "count", usize, .{}));
            origami_test_open_panel_complete(null, false);
        }
        o.release(try testJavaScript(web, "directory.accept='.txt'; 'directory filter'"));
        // Selecting a directory is handed to WebKit for recursive enumeration.
        try testOpenFilePanel(w, .directory, false, true);
        try std.testing.expectEqual(@as(usize, 0), send(send(origami_test_open_panel(), "allowedContentTypes", Id, .{}), "count", usize, .{}));
        const directory = send(o.cls("NSArray"), "arrayWithObject:", Id, .{files.directory});
        origami_test_open_panel_complete(directory, true);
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
                    const child_index = app.windows.items.len;
                    const selected = w.selected().?;
                    const index = std.mem.indexOfScalar(*Tab, w.tabs.items, selected).?;
                    try moveTab(w, index);
                    closeWindow(app.windows.items[child_index]);
                },
                3 => {
                    try w.store.close(w.selected().?.id);
                    try w.sync();
                },
                4 => closeWindow(w),
                else => unreachable,
            }
            try std.testing.expect(w.file_panel == null);
            origami_test_open_panel_complete(files.urls, true);
            pump();
        }
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "WebKit popup windows honor features preserve opener sessions and restore presentation" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var buffer: [256]u8 = undefined;
    const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/target", .{port}));
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const source = try makeWindowMode(null, url, true, mode, null);
        defer if (!source.closed) closeWindow(source);
        try waitForPath(source.web(), "/target");
        const opener = source.selected().?;
        const preferences = send(send(opener.web, "configuration", Id, .{}), "preferences", Id, .{});
        send(preferences, "setJavaScriptCanOpenWindowsAutomatically:", void, .{true});
        // Popup layout must stay compact even when the session uses a sidebar.
        try source.setVerticalTabs(true);
        const before = app.windows.items.len;
        o.release(try testJavaScript(opener.web, "sessionStorage.setItem('popup-test','inherited'); window.received=''; addEventListener('message', e => window.received=e.data);" ++
            "window.popup=window.open('about:blank','origami-popup','popup,width=420,height=300,left=120,top=80'); !!popup"));
        try std.testing.expectEqual(before + 1, app.windows.items.len);
        const popup = app.windows.items[before];
        defer if (!popup.closed) closeWindow(popup);
        try std.testing.expect(popup.popup and popup.mode == mode and popup.session == source.session);
        try std.testing.expectEqual(@as(usize, 1), source.tabs.items.len);
        try std.testing.expect(source.selected() == opener);
        try std.testing.expect(popup.popup_header != null and popup.new_tab_button == null);
        try std.testing.expect(send(popup.strip, "isHidden", bool, .{}));
        try std.testing.expect(popup.input == null and popup.native_page == null);
        const web = o.retain(popup.web());
        defer o.release(web);
        try testWaitScript(web, "document.readyState === 'complete'");
        try std.testing.expectEqual(o.Size{ .width = 420, .height = 300 }, native_ui.bounds(web).size);
        try testWaitScript(web, "innerWidth === 420 && innerHeight === 300");
        try std.testing.expectEqual(app.content_inset, v(popup.content).frame().origin.x);
        try std.testing.expect(send(send(web, "configuration", Id, .{}), "websiteDataStore", Id, .{}) == send(send(opener.web, "configuration", Id, .{}), "websiteDataStore", Id, .{}));
        try testWaitScript(web, "!!opener && sessionStorage.getItem('popup-test') === 'inherited'");
        o.release(try testJavaScript(web, "document.title='Popup title'; opener.postMessage('popup-ready', '*'); true"));
        try testWaitScript(opener.web, "received === 'popup-ready'");
        const title_deadline = model.now() + 8;
        while (!eqText(popup.selected().?.title, "Popup title") and model.now() < title_deadline) pump();
        try std.testing.expectEqualStrings("Popup title", o.text(popup.selected().?.title));
        // WebKit must reuse the existing named browsing context.
        const reused = try testJavaScript(opener.web, "window.open('', 'origami-popup', 'popup') === popup");
        defer o.release(reused);
        try std.testing.expect(send(reused, "boolValue", bool, .{}));
        try std.testing.expectEqual(before + 1, app.windows.items.len);
        // A normal new-window link opened from a popup needs a visible tab strip
        // of its own, while keeping the popup's context and selection intact.
        o.release(try testJavaScript(web, "window.link=window.open('about:blank'); true"));
        try std.testing.expectEqual(before + 2, app.windows.items.len);
        const linked = app.windows.items[before + 1];
        try std.testing.expect(!linked.popup and linked.session == source.session and linked.mode == mode);
        try std.testing.expectEqual(@as(usize, 1), popup.tabs.items.len);
        o.release(try testJavaScript(web, "link.close(); true"));
        const link_deadline = model.now() + 8;
        while (!linked.closed and model.now() < link_deadline) pump();
        try std.testing.expect(linked.closed and !popup.closed);
        o.release(try testJavaScript(web, "window.close(); true"));
        const close_deadline = model.now() + 8;
        while (!popup.closed and model.now() < close_deadline) pump();
        try std.testing.expect(popup.closed and !source.closed and forWeb(web) == null);
        try testWaitScript(opener.web, "popup.closed");
        // Restore the closed native popup with the same compact shell and size.
        const restored_id = (try model.Store.restoreWindow(source.store.db)).?;
        defer o.release(restored_id);
        const restored = try makeWindowMode(restored_id, null, false, mode, source);
        defer if (!restored.closed) closeWindow(restored);
        try std.testing.expect(restored.popup and send(restored.strip, "isHidden", bool, .{}));
        try std.testing.expect(restored.popup_header != null and restored.input == null and restored.native_page == null and !restored.store.palette);
        try std.testing.expectEqual(o.Size{ .width = 420, .height = 300 }, native_ui.bounds(restored.content).size);
        // Popup presentation survives browser commands as well as restoration.
        try perform(restored, .new_tab);
        try std.testing.expect(restored.popup and send(restored.strip, "isHidden", bool, .{}));
        try std.testing.expectEqual(@as(usize, 1), restored.tabs.items.len);
        try std.testing.expectEqual(@as(i64, 1), try restored.store.db.scalar("SELECT popup FROM windows WHERE id=?", &.{value(restored.store.window)}));
        const cases = .{
            .{ "", false },
            .{ "noopener", false },
            .{ "noreferrer", false },
            .{ "popup=no,width=420,height=300", false },
            .{ "width=420,height=300", true },
            .{ "popup=yes", true },
            .{ "toolbar=no", true },
            .{ "popup,noopener,width=420,height=300", true },
            .{ "popup,width=1,height=1", true },
            .{ "popup,width=2147483647,height=2147483647,left=-2147483648,top=2147483647", true },
            .{ "popup,width=-100,height=-100,left=-999999,top=-999999", true },
            .{ "popup,width=NaN,height=Infinity,left=Infinity,top=NaN", true },
            .{ "popup,width=999999999999999999999999999999,height=999999999999999999999999999999", true },
            .{ "popup,width=1,height=1,location=no,menubar=no,toolbar=no,resizable=no,fullscreen=yes", true },
        };
        inline for (cases) |case| {
            const count = app.windows.items.len;
            o.release(try testJavaScript(opener.web, "window.open('about:blank','_blank','" ++ case[0] ++ "'); true"));
            if (case[1]) {
                try std.testing.expectEqual(count + 1, app.windows.items.len);
                const child = app.windows.items[count];
                try std.testing.expect(child.popup);
                try std.testing.expectEqual(@as(usize, 1), source.tabs.items.len);
                const native_frame = send(child.native, "frame", o.Rect, .{});
                const visible = send(send(child.native, "screen", Id, .{}) orelse send(o.cls("NSScreen"), "mainScreen", Id, .{}), "visibleFrame", o.Rect, .{});
                try std.testing.expectEqual(native_frame, window_features.constrain(native_frame, visible, visible, send(child.native, "minSize", o.Size, .{})).?);
                const style = send(child.native, "styleMask", usize, .{});
                try std.testing.expect(style & (1 | 2 | 8) == 1 | 2 | 8); // Titled, closable, resizable.
                try std.testing.expect(style & (1 << 14) == 0); // A fullscreen feature cannot enter native fullscreen.
                try std.testing.expect(child.popup_header != null and !send(ui.native.id(child.popup_header.?.root), "isHidden", bool, .{}));
                if (comptime std.mem.eql(u8, case[0], "popup,width=-100,height=-100,left=-999999,top=-999999")) {
                    try testWaitScript(child.web(), "document.readyState === 'complete'");
                    o.release(try testJavaScript(child.web(), "resizeTo(2147483647,2147483647); moveTo(-2147483648,2147483647); true"));
                    pump();
                    const after = send(child.native, "frame", o.Rect, .{});
                    try std.testing.expectEqual(after, window_features.constrain(after, visible, visible, send(child.native, "minSize", o.Size, .{})).?);
                }
                if (comptime std.mem.eql(u8, case[0], "popup,width=1,height=1")) {
                    try testWaitScript(child.web(), "document.readyState === 'complete'");
                    o.release(try testJavaScript(child.web(), "setTimeout(() => prompt('Popup message', 'reply'), 0); true"));
                    const dialog_deadline = model.now() + 8;
                    while (child.dialog == null and model.now() < dialog_deadline) pump();
                    try std.testing.expect(child.dialog != null);
                    const surface = v(child.surface).frame();
                    const root_size = native_ui.bounds(child.root).size;
                    try std.testing.expect(surface.origin.x >= 0 and surface.origin.y + surface.size.height <= root_size.height);
                    child.finishDialog(false);
                }
                send(child.native, "performClose:", void, .{@as(Id, null)});
            } else {
                try std.testing.expectEqual(count, app.windows.items.len);
                try std.testing.expectEqual(@as(usize, 2), source.tabs.items.len);
                try source.store.close(source.tabs.items[1].id);
                try source.sync();
            }
        }
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "popup tab actions are disabled without opening or retargeting another window" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    defer origami_test_activity_reset();
    origami_test_open_panel_install(true);
    defer origami_test_open_panel_install(false);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const source = try makeWindowMode(null, a.url("about:blank#source"), true, mode, null);
        defer if (!source.closed) closeWindow(source);
        const closed = try source.store.add(.web, a.url("about:blank#closed"), false);
        try source.store.close(closed);
        const popup = try makeWindowConfigured(null, a.url("about:blank#popup"), true, mode, source, .{ .popup = true });
        defer closeWindow(popup);
        const page = popup.selected().?;
        try testWaitScript(page.web, "document.readyState === 'complete'");
        const frame = send(popup.native, "frame", o.Rect, .{});
        const before = app.windows.items.len;
        const presentations = origami_test_window_presentation_count();
        const source_page = source.selected().?;
        // Even with a normal window focused, keyboard events belong to their
        // popup and must not fall through to global menu dispatch.
        origami_test_activity_state(source.native, true, true);
        try std.testing.expect(try testShortcut(popup, "t", command, 17));
        try std.testing.expect(try testShortcut(popup, "T", command | shift, 17));
        try std.testing.expect(try testShortcut(popup, "o", command, 31));
        try std.testing.expect(try testShortcut(popup, "l", command, 37));
        try std.testing.expect(try testShortcut(popup, "k", command, 40));
        try std.testing.expect(try testShortcut(popup, "L", command, 37));
        try std.testing.expect(try testShortcut(popup, "K", command, 40));
        try std.testing.expect(source.input == null);
        try std.testing.expect(origami_test_open_panel_parent() == null);
        origami_test_activity_state(popup.native, true, true);
        const menu = o.new("NSMenu");
        defer o.release(menu);
        for ([_]Action{ .address, .palette, .new_tab, .reopen, .reopen_tab, .open_file, .history, .downloads, .settings, .extensions, .toggle_tab_orientation, .next_tab, .previous_tab, .close_others }) |action| {
            const item = menuItem(menu, "Popup action", "action:", "", 0, @backingInt(action));
            try std.testing.expect(!validateMenuItem(app.delegate, o.sel("validateMenuItem:"), item));
            try perform(popup, action);
        }
        const link = a.url("about:blank#link");
        const link_menu = origami_test_context_menu(page.web, null, link, false);
        defer o.release(link_menu);
        const tab_item = send(link_menu, "itemAtIndex:", Id, .{@as(usize, 0)});
        try std.testing.expect(!send(tab_item, "isEnabled", bool, .{}));
        openLinkTab(app.delegate, o.sel("openLinkTab:"), tab_item);
        try std.testing.expect(origami_test_link_policy(page.web, link, command));
        try std.testing.expect(origami_test_link_policy(page.web, link, command | shift));
        try std.testing.expectError(error.PopupWindowFull, popup.addLinkTab(page.id, link, false));
        const urls = send(o.cls("NSArray"), "arrayWithObject:", Id, .{omnibox.resolve("/tmp/popup-file.html")});
        documentFilesChosen(popup.native, urls);
        try std.testing.expect(!origami_tab_drag_accept(popup.strip_doc, source.strip_doc, source_page.id));
        try std.testing.expect(!origami_tab_drag_drop(popup.strip_doc, source_page.id, null));
        try std.testing.expect(!origami_tab_drag_drop(popup.strip_doc, null, urls));
        if (mode == .regular) for ([_]c_int{ 1, 5, 6 }) |op| {
            try std.testing.expectError(error.PopupWindowFull, performExtensionNavigation(op, popup.native, null, link));
        };
        try std.testing.expectEqual(frame, send(popup.native, "frame", o.Rect, .{}));
        // Direct presentation and activation cannot bypass the popup policy.
        try popup.presentPalette(false);
        try popup.presentPalette(true);
        try popup.webSuggestion(0, "different address", a.url("https://example.test/popup-link"), null);
        try popup.activateResult(0);
        try popup.activateResult(command);
        origami_test_activity_reset();
        try testClick(ui.native.id(popup.popup_header.?.root));
        try std.testing.expect(popup.input == null and popup.overlay == null and !popup.store.palette);
        try std.testing.expectEqualStrings("about:blank#popup", o.text(page.url));
        try std.testing.expectEqual(frame, send(popup.native, "frame", o.Rect, .{}));
        try std.testing.expectEqual(before, app.windows.items.len);
        try std.testing.expectEqual(presentations, origami_test_window_presentation_count());
        try std.testing.expectEqual(@as(usize, 1), popup.tabs.items.len);
        try std.testing.expectEqual(@as(usize, 1), try popup.store.count());
        try std.testing.expectEqual(@as(usize, 1), source.tabs.items.len);
        try std.testing.expect(popup.selected() == page and source.selected() == source_page);
        try std.testing.expect(popup.popup and popup.new_tab_button == null and page.cell == null);
        try std.testing.expect(send(popup.strip, "isHidden", bool, .{}));
        try std.testing.expectEqual(@as(i64, 1), try popup.store.db.scalar("SELECT popup FROM windows WHERE id=?", &.{value(popup.store.window)}));
        try std.testing.expectEqual(@as(i64, 1), try popup.store.db.scalar("SELECT count(*) FROM closed_tabs", &.{}));
        // No fallback browser window is created when the opener no longer exists.
        closeWindow(source);
        try std.testing.expect(try testShortcut(popup, "t", command, 17));
        try std.testing.expectEqual(before, app.windows.items.len);
        try std.testing.expect(popup.selected() == page and !popup.closed);
    }
    origami_test_activity_reset();
    try std.testing.expect(origami_test_desktop_isolated());
}

test "popup headers share only page contents without capsules or location editing" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const source = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(source);
        const popup = try makeWindowConfigured(null, null, true, mode, source, .{ .popup = true });
        defer if (!popup.closed) closeWindow(popup);
        const tab = popup.selected().?;
        const header = &popup.popup_header.?;
        const body = ui.native.id(header.root);
        try testWaitScript(tab.web, "document.readyState === 'complete'");
        try std.testing.expectEqualStrings("about:blank", header.title.text());
        try std.testing.expect(!popup.showingStartPage() and popup.native_page == null and popup.input == null and !popup.store.palette);
        try std.testing.expect(!send(body, "isKindOfClass:", bool, .{o.cls("NSControl")}));
        try std.testing.expect(!send(body, "acceptsFirstResponder", bool, .{}));
        try std.testing.expect(!send(body, "respondsToSelector:", bool, .{o.sel("performClick:")}));
        try std.testing.expect(!send(body, "isKindOfClass:", bool, .{o.cls("OrigamiTabButton")}));
        try std.testing.expectEqualStrings("AXStaticText", o.text(send(body, "accessibilityRole", Id, .{})));
        try std.testing.expect(!send(ui.native.id(header.title), "isEditable", bool, .{}));
        const layer = send(body, "layer", Id, .{});
        try std.testing.expectEqual(@as(f64, 0), send(layer, "cornerRadius", f64, .{}));
        try std.testing.expectEqual(@as(f64, 0), send(layer, "borderWidth", f64, .{}));
        try std.testing.expect(send(layer, "backgroundColor", Id, .{}) == null);
        const children = send(body, "subviews", Id, .{});
        for (0..send(children, "count", usize, .{})) |i| {
            const child = send(children, "objectAtIndex:", Id, .{i});
            if (child != ui.native.id(header.popup_button.?) and child != ui.native.id(header.capture_button.?)) try std.testing.expect(!send(child, "isKindOfClass:", bool, .{o.cls("NSButton")}));
            if (o.objc_getClass("NSGlassEffectView")) |glass| try std.testing.expect(!send(child, "isKindOfClass:", bool, .{glass}));
        }
        try std.testing.expectEqual(source.selected().?.cell.?.contents.glyph.frame(), header.glyph.frame());
        // A real pending resource drives the same spinner and icon scaling as a tab.
        var buffer: [160]u8 = undefined;
        const loading_url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading", .{port}));
        try load(popup, tab, loading_url);
        const loading_deadline = model.now() + 8;
        while ((!header.loading or !eqText(send(tab.web, "title", Id, .{}), "Tab loading fixture")) and model.now() < loading_deadline) pump();
        try std.testing.expect(header.loading);
        try std.testing.expectEqual(@as(f32, 1), send(header.loading_ring, "opacity", f32, .{}));
        try expectFaviconCenter(header.*);
        const release = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-release", .{port}));
        _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{release});
        try waitForPath(tab.web, "/tab-loading");
        const icon_deadline = model.now() + 8;
        while ((header.loading or tab.favicon == null) and model.now() < icon_deadline) pump();
        try std.testing.expect(!header.loading and tab.favicon != null);
        try std.testing.expectEqual(tab.favicon, header.image);
        try std.testing.expectEqualStrings(o.text(tab.url), header.title.text());
        const initial_image = header.image;
        const probe = try testPlayingVideo(popup, port);
        defer o.release(probe);
        try std.testing.expectEqual(initial_image, header.image);
        for ([_]struct { script: []const u8, playing: bool }{
            .{ .script = "true", .playing = true },
            .{ .script = "video.pause(); true", .playing = false },
            .{ .script = "video.play(); true", .playing = true },
            .{ .script = "video.muted=true; true", .playing = false },
            .{ .script = "video.muted=false; true", .playing = true },
        }) |transition| {
            o.release(try testJavaScript(tab.web, transition.script));
            const deadline = model.now() + 8;
            while ((header.playing_audio != transition.playing or send(tab.web, "_isPlayingAudio", bool, .{}) != transition.playing) and model.now() < deadline) pump();
            try std.testing.expectEqual(transition.playing, header.playing_audio);
            try std.testing.expectEqual(!transition.playing, send(ui.native.id(header.audio), "isHidden", bool, .{}));
            try std.testing.expectEqualStrings(if (transition.playing) "Playing audio" else "", o.text(send(body, "accessibilityValue", Id, .{})));
        }
        try std.testing.expect(header.title.view().frame().origin.x + header.title.view().frame().size.width < header.audio.frame().origin.x);
        try std.testing.expect(header.audio.frame().origin.x + header.audio.frame().size.width <= header.root.frame().size.width);
        if (getenv("ORIGAMI_SNAPSHOT")) |path| {
            var output: [1024]u8 = undefined;
            try snapshotRegion(popup.root, o.rect(0, 0, native_ui.bounds(popup.root).size.width, 50), try std.fmt.bufPrint(&output, "{s}.{s}-popup-header.png", .{ std.mem.span(path), @tagName(mode) }));
        }
        // Website navigation updates the read-only URL, retaining the header's
        // identity and leaving browser-driven editing unavailable.
        o.release(try testJavaScript(tab.web, "history.pushState({}, '', '#updated'); true"));
        const address_deadline = model.now() + 3;
        while (!std.mem.endsWith(u8, header.title.text(), "#updated") and model.now() < address_deadline) pump();
        try std.testing.expect(std.mem.endsWith(u8, header.title.text(), "#updated"));
        try std.testing.expectEqualStrings(o.text(tab.url), header.title.text());
        try std.testing.expectEqual(body, ui.native.id(header.root));
        try testClick(body);
        try perform(popup, .address);
        try perform(popup, .palette);
        try std.testing.expect(popup.input == null and popup.overlay == null and popup.tabs.items.len == 1);
        closeWindow(popup);
        try std.testing.expect(popup.popup_header == null);
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

fn alertTexts(panel: Id) struct { message: []const u8, detail: []const u8 } {
    return .{ .message = o.text(send(panel, "messageText", Id, .{})), .detail = o.text(send(panel, "informativeText", Id, .{})) };
}

test "startup alert for a newer profile tells the user to update Origami" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const panel = app.startupAlert(error.NewerProfileVersion);
    defer o.release(panel);
    const texts = alertTexts(panel);
    try std.testing.expectEqualStrings("Origami could not start", texts.message);
    try std.testing.expect(std.mem.startsWith(u8, texts.detail, "This profile was last used by a newer version of Origami. Update Origami to open it."));
    try std.testing.expect(std.mem.indexOf(u8, texts.detail, "\n\nProfile folder: /") != null);
    try std.testing.expect(std.mem.endsWith(u8, texts.detail, "\n\nError: NewerProfileVersion"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, texts.detail, "NewerProfileVersion"));
}

test "startup alert names unexpected errors and passes on SQLite's message" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const generic_panel = app.startupAlert(error.ExtensionRuntimeUnavailable);
    defer o.release(generic_panel);
    const generic = alertTexts(generic_panel);
    try std.testing.expectEqualStrings("Origami could not start", generic.message);
    try std.testing.expect(std.mem.startsWith(u8, generic.detail, "An unexpected problem stopped Origami from starting.\n\nProfile folder: /"));
    try std.testing.expect(std.mem.endsWith(u8, generic.detail, "\n\nError: ExtensionRuntimeUnavailable"));
    try std.testing.expectError(error.SQLite, app.database.?.exec("SELECT * FROM startup_alert_missing_table"));
    const database_panel = app.startupAlert(error.SQLite);
    defer o.release(database_panel);
    const database = alertTexts(database_panel);
    try std.testing.expect(std.mem.startsWith(u8, database.detail, "The profile database could not be opened or upgraded. SQLite reported: “no such table: startup_alert_missing_table”."));
    try std.testing.expect(std.mem.endsWith(u8, database.detail, "\n\nError: SQLite"));
}

fn savedTestWindow(db: sql.Database, tabs: usize, popup: bool) !Id {
    var store = try model.Store.init(db, null);
    defer store.deinit();
    for (0..tabs) |i| _ = try store.add(.web, a.url("about:blank"), i == 0);
    // A popup holds one tab, so a saved popup with two is rejected by Window.sync.
    if (popup) try db.execute("UPDATE windows SET popup=1 WHERE id=?", &.{value(store.window)});
    return o.retain(store.window);
}

fn openTestWindows() usize {
    var count: usize = 0;
    for (app.windows.items) |w| count += @intFromBool(!w.closed);
    return count;
}

test "restoring saved windows skips one that cannot be restored and opens the rest" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const db = app.database.?;
    const bad = try savedTestWindow(db, 2, true);
    defer o.release(bad);
    const good = try savedTestWindow(db, 1, false);
    defer o.release(good);
    try app.restoreWindows(db);
    try std.testing.expectEqual(@as(usize, 1), openTestWindows());
    const restored = active().?;
    try std.testing.expect(eq(restored.store.window, good));
    try std.testing.expectEqual(@as(usize, 1), restored.tabs.items.len);
    // The rejected window keeps its tabs as a reopenable closed window.
    try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM windows WHERE id=?", &.{value(bad)}));
    try std.testing.expectEqual(@as(i64, 2), try db.scalar("SELECT count(*) FROM closed_window_tabs", &.{}));
}

test "restoring saved windows opens a fresh window when the only saved one fails" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const db = app.database.?;
    const probe = try savedTestWindow(db, 2, true);
    defer o.release(probe);
    try std.testing.expectError(error.PopupWindowFull, makeWindow(probe, null));
    const bad = try savedTestWindow(db, 2, true);
    defer o.release(bad);
    try app.restoreWindows(db);
    try std.testing.expectEqual(@as(usize, 1), openTestWindows());
    const fresh = active().?;
    try std.testing.expect(!eq(fresh.store.window, bad) and !eq(fresh.store.window, probe));
    try std.testing.expect(!fresh.popup);
    try std.testing.expectEqual(@as(usize, 1), fresh.tabs.items.len);
}

test "popup restore constrains stale frames before creating native windows" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const parent = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(parent);
        for ([_][]const u8{ "{{-999999, 999999}, {999999, 999999}}", "{{999999, -999999}, {1, 1}}", "malformed frame" }) |saved| {
            var store = try model.Store.init(parent.store.db, null);
            defer store.deinit();
            _ = try store.add(.web, a.url("about:blank"), true);
            try store.db.execute("UPDATE windows SET popup=1,frame=? WHERE id=?", &.{ value(str(saved)), value(store.window) });
            const restored = try makeWindowMode(store.window, null, false, mode, parent);
            defer closeWindow(restored);
            const frame = send(restored.native, "frame", o.Rect, .{});
            const visible = send(send(restored.native, "screen", Id, .{}) orelse send(o.cls("NSScreen"), "mainScreen", Id, .{}), "visibleFrame", o.Rect, .{});
            try std.testing.expect(window_features.validBounds(frame));
            try std.testing.expectEqual(frame, window_features.constrain(frame, visible, visible, send(restored.native, "minSize", o.Size, .{})).?);
            try std.testing.expectEqual(frame, NSRectFromString(try store.db.string("SELECT frame FROM windows WHERE id=?", &.{value(store.window)})));
        }
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "popup policy blocks unsolicited page scripts while user gestures can open windows" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const source = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(source);
        const web = source.web();
        const preferences = send(send(web, "configuration", Id, .{}), "preferences", Id, .{});
        try std.testing.expect(send(preferences, "javaScriptCanOpenWindowsAutomatically", bool, .{}));
        const before = app.windows.items.len;
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><script>window.blocked = window.open('about:blank', '_blank', 'popup,width=10000,height=10000') === null;</script>"), a.url("https://popup-policy.origami.test/") });
        try testWaitScript(web, "window.blocked === true");
        try std.testing.expectEqual(before, app.windows.items.len);
        try std.testing.expectEqual(@as(usize, 1), source.tabs.items.len);
        // The icon of a blocked window opens only what the page's own
        // window.open would have. Origami's own load of the address would
        // reach a file on this Mac or a data: page, which WebKit refuses a
        // website, so neither is kept for the icon; a local file that a local
        // file asked for is, and so is a web address.
        const tab = source.selected().?;
        inline for (.{
            .{ "https://popup-policy.origami.test/", "file:///etc/hosts", false },
            .{ "https://popup-policy.origami.test/", "data:text/html,<p>page", false },
            .{ "file:///tmp/origami-popup-policy.html", "file:///etc/hosts", true },
            .{ "file:///tmp/origami-popup-policy.html", "data:text/html,<p>page", false },
            .{ "https://popup-policy.origami.test/", "https://popup-policy.origami.test/next", true },
        }, 0..) |case, index| {
            _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(std.fmt.comptimePrint("<!doctype html><script>window.blocked{d} = window.open('{s}') === null;</script>", .{ index, case[1] })), a.url(case[0]) });
            try testWaitScript(web, std.fmt.comptimePrint("window.blocked{d} === true", .{index}));
            try std.testing.expectEqual(before, app.windows.items.len);
            try std.testing.expectEqual(@as(usize, 1), source.tabs.items.len);
            try std.testing.expectEqual(case[2], tab.blocked_popup != null);
        }
        // evaluateJavaScript runs with WebKit's user-gesture indicator. Keep the
        // native popup policy active while exercising a permitted open.
        o.release(try testJavaScript(web, "window.child=window.open('about:blank', '_blank', 'popup,width=420,height=300'); true"));
        try std.testing.expectEqual(before + 1, app.windows.items.len);
        const child = app.windows.items[before];
        try std.testing.expect(child.popup);
        try std.testing.expect(send(send(send(child.web(), "configuration", Id, .{}), "preferences", Id, .{}), "javaScriptCanOpenWindowsAutomatically", bool, .{}));
        // Child pages must also route unsolicited requests through our blocker.
        _ = send(child.web(), "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><script>window.blocked = window.open('about:blank') === null;</script>"), a.url("https://popup-policy.origami.test/child") });
        try testWaitScript(child.web(), "window.blocked === true");
        try std.testing.expectEqual(before + 1, app.windows.items.len);
        send(child.native, "performClose:", void, .{@as(Id, null)});
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

test "blocked popup notice opens downloads once and follows its source tab" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    app.download_manager = .{ .db = app.database.?, .delegate = app.delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    defer {
        app.download_manager.?.deinit();
        app.download_manager = null;
    }
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer closeWindow(w);
        try w.store.db.setSetting("downloads.directory", a.absolute(directory));
        const source = w.selected().?;
        const web = source.web;
        var buffer: [128]u8 = undefined;
        const base = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/popup-source", .{port}));
        const before = try w.store.db.scalar("SELECT count(*) FROM downloads", &.{});
        const html = str("<!doctype html><title>Source</title><script>window.blocked = window.open('/attachment', '_blank') === null;</script>");
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ html, base });
        try testWaitScript(web, "window.blocked === true");
        try std.testing.expect(source.blocked_popup != null);
        try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
        try std.testing.expectEqual(before, try w.store.db.scalar("SELECT count(*) FROM downloads", &.{}));
        try std.testing.expectEqualStrings("Pop-up Window Blocked", source.cell.?.contents.title.text());
        const button = source.cell.?.contents.popup_button.?;
        try std.testing.expect(!send(ui.native.id(button), "isHidden", bool, .{}));
        if (mode == .regular) if (getenv("ORIGAMI_SNAPSHOT")) |path| {
            try snapshotRegion(ui.native.id(source.cell.?.root), native_ui.bounds(ui.native.id(source.cell.?.root)), std.mem.span(path));
            send(ui.native.id(button), "mouseEntered:", void, .{@as(Id, null)});
            var hover_path: [4096]u8 = undefined;
            try snapshotRegion(ui.native.id(source.cell.?.root), native_ui.bounds(ui.native.id(source.cell.?.root)), try std.fmt.bufPrint(&hover_path, "{s}.hover.png", .{std.mem.span(path)}));
            send(ui.native.id(button), "mouseExited:", void, .{@as(Id, null)});
        };
        // The icon stays reachable in a narrow tab, without opening the palette.
        for ([_]f64{ 234, 56, 40, 24, 8 }) |width| {
            source.cell.?.layoutFrame(o.rect(0, 5, width, 30), false);
            const frame = source.cell.?.root.frame();
            const slot = button.view().frame();
            try std.testing.expect(slot.size.width > 0 and slot.origin.x >= 0);
            const hit = send(ui.native.id(source.cell.?.root), "hitTest:", Id, .{o.Point{ .x = frame.origin.x + slot.origin.x + slot.size.width / 2, .y = frame.origin.y + 15 }});
            try std.testing.expectEqual(ui.native.id(button), hit);
        }
        w.layoutTabs();
        const notice_deadline = model.now() + 6;
        while (source.cell.?.contents.popup_notice and model.now() < notice_deadline) pump();
        try std.testing.expect(!source.cell.?.contents.popup_notice);
        try std.testing.expect(source.blocked_popup != null);
        try std.testing.expect(!send(ui.native.id(button), "isHidden", bool, .{}));
        // Selection and rebuilding the cell must not lose the pending request.
        _ = try w.store.add(.web, a.url("about:blank"), true);
        try w.sync();
        try std.testing.expect(source.blocked_popup != null);
        send(ui.native.id(button), "performClick:", void, .{@as(Id, null)});
        try std.testing.expect(source.blocked_popup == null);
        const deadline = model.now() + 8;
        while (try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}) <= before and model.now() < deadline) pump();
        try std.testing.expectEqual(before + 1, try w.store.db.scalar("SELECT count(*) FROM downloads WHERE status='completed'", &.{}));
        try std.testing.expectEqualStrings("/popup-source", o.text(send(send(web, "URL", Id, .{}), "path", Id, .{})));
        const destination = try w.store.db.string("SELECT destination FROM downloads WHERE status='completed' ORDER BY started_at DESC LIMIT 1", &.{});
        const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{a.url(o.text(destination))});
        const expected = "Origami attachment test\n";
        try std.testing.expectEqualSlices(u8, expected, send(data, "bytes", [*]const u8, .{})[0..send(data, "length", usize, .{})]);
        // A repeated action cannot create another request or child.
        const tabs_after = w.tabs.items.len;
        try openBlockedPopup(w, source);
        try std.testing.expectEqual(tabs_after, w.tabs.items.len);
        try std.testing.expect(send(ui.native.id(button), "isHidden", bool, .{}));
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Reloaded source</title><script>window.blocked = window.open('/attachment', '_blank') === null;</script>"), base });
        try testWaitScript(web, "document.title === 'Reloaded source' && window.blocked === true");
        try std.testing.expect(source.blocked_popup != null);
        for (w.tabs.items, 0..) |tab, index| if (tab == source) {
            try moveTab(w, index);
            break;
        };
        const moved = forWeb(web).?.window;
        try std.testing.expect(moved != w);
        try std.testing.expect(source.blocked_popup != null);
        const moved_button = source.cell.?.contents.popup_button.?;
        try std.testing.expect(!send(ui.native.id(moved_button), "isHidden", bool, .{}));
        // A stale action from the old window cannot open the moved request.
        openBlockedPopupClicked(w, button);
        try std.testing.expect(source.blocked_popup != null);
        // Navigate away: an old page's request must no longer be openable.
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Next page</title>"), base });
        try testWaitScript(web, "document.title === 'Next page'");
        try std.testing.expect(source.blocked_popup == null);
        try std.testing.expect(send(ui.native.id(moved_button), "isHidden", bool, .{}));
    }
    try std.testing.expect(origami_test_desktop_isolated());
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
            const opened = try testJavaScript(source.web, "window.popup=window.open('about:blank', 'origami-test-popup'); String(!!popup)");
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
                const next = app.windows.items.len;
                try moveTab(w, 1);
                child = app.windows.items[next];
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
            send(app.delegate, "webViewDidClose:", void, .{popup_web});
            try std.testing.expect(!w.closed and w.tabs.items.len == 1);
        }
        const alive = try testJavaScript(source.web, "document.title");
        defer o.release(alive);
        try std.testing.expectEqualStrings("File integration test", o.text(alive));
        const drag = origami_test_drag_create(source.web, null, files.urls, 30);
        defer origami_test_drag_dispose(drag);
        try std.testing.expect(origami_test_drag_target(drag) == source.web);
    }
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_web_fullscreen_state(Id, isize) void;
fn testMetadataObservations() !void {
    for ([_]Window.Mode{ .regular, .private }) |mode| {
        const w = try makeWindowMode(null, a.url("about:blank"), true, mode, null);
        defer if (!w.closed) closeWindow(w);
        w.dismissPalette();
        const tab = w.selected().?;
        const web = o.retain(tab.web);
        defer o.release(web);
        _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Initial event title</title>"), a.url("https://events.origami.test/page") });
        const deadline = model.now() + 8;
        while ((tab.visit == null or !eqText(tab.title, "Initial event title")) and model.now() < deadline) pump();
        try std.testing.expect(tab.visit != null);
        const visit = tab.visit.?;
        _ = try w.store.add(.web, null, true);
        try w.sync();
        o.release(try testJavaScript(web, "document.title='Title after loading'; history.replaceState({}, '', '/replaced'); 'done'"));
        const changed_deadline = model.now() + 8;
        while ((!eqText(tab.title, "Title after loading") or !eqText(tab.url, "https://events.origami.test/replaced")) and model.now() < changed_deadline) pump();
        try std.testing.expectEqualStrings("Title after loading", o.text(tab.title));
        try std.testing.expectEqualStrings("Title after loading", tab.cell.?.contents.title.text());
        try w.store.select(tab.id);
        try w.sync();
        try std.testing.expectEqualStrings("Title after loading", tab.cell.?.contents.title.text());
        try std.testing.expectEqualStrings("https://events.origami.test/replaced", o.text(try w.store.db.string("SELECT url FROM tabs WHERE id=?", &.{value(tab.id)})));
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
        tab.stopObserving();
        o.release(try testJavaScript(web, "document.title='Recovered metadata'; history.replaceState({}, '', '/recovered'); 'done'"));
        const native_deadline = model.now() + 8;
        while ((!eqText(send(web, "title", Id, .{}), "Recovered metadata") or !std.mem.eql(u8, a.absolute(send(web, "URL", Id, .{})), "https://events.origami.test/recovered")) and model.now() < native_deadline) pump();
        try std.testing.expectEqualStrings("Recovered metadata", o.text(send(web, "title", Id, .{})));
        try std.testing.expectEqualStrings("https://events.origami.test/recovered", a.absolute(send(web, "URL", Id, .{})));
        const generation = tab.icon_generation;
        {
            try w.store.db.exec("CREATE TEMP TRIGGER reject_history BEFORE UPDATE ON visits BEGIN SELECT RAISE(ABORT,'metadata failure fixture'); END");
            defer w.store.db.exec("DROP TRIGGER reject_history") catch {};
            try std.testing.expectError(error.SQLite, updateMetadata(w, tab));
            try std.testing.expectEqualStrings("Title after loading", o.text(tab.title));
            try std.testing.expectEqualStrings("https://events.origami.test/replaced", o.text(tab.url));
            try std.testing.expectEqual(generation, tab.icon_generation);
            try std.testing.expectEqualStrings("Title after loading", o.text(try w.store.db.string("SELECT title FROM tabs WHERE id=?", &.{value(tab.id)})));
            try std.testing.expectEqualStrings("Title after loading", o.text(try w.store.db.string("SELECT title FROM visits WHERE id=?", &.{.{ .integer = visit }})));
        }
        tab.observe();
        const recovered_deadline = model.now() + 8;
        while (!eqText(tab.title, "Recovered metadata") and model.now() < recovered_deadline) pump();
        try std.testing.expectEqualStrings("Recovered metadata", o.text(tab.title));
        try std.testing.expectEqualStrings("Recovered metadata", o.text(try w.store.db.string("SELECT title FROM visits WHERE id=?", &.{.{ .integer = visit }})));
        {
            try w.store.db.exec("CREATE TEMP TABLE history_writes(n); CREATE TEMP TRIGGER history_write AFTER UPDATE OF title ON visits BEGIN INSERT INTO history_writes VALUES (1); END");
            defer w.store.db.exec("DROP TRIGGER history_write; DROP TABLE history_writes") catch {};
            o.release(try testJavaScript(web, "history.replaceState({}, '', '/url-only'); 'done'"));
            const url_deadline = model.now() + 8;
            while (!eqText(tab.url, "https://events.origami.test/url-only") and model.now() < url_deadline) pump();
            try std.testing.expectEqualStrings("https://events.origami.test/url-only", o.text(tab.url));
            try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM history_writes", &.{}));
        }
        // Moving preserves the registration; callback ownership follows the view.
        try moveTab(w, 0);
        const moved = app.windows.items[app.windows.items.len - 1];
        defer if (!moved.closed) closeWindow(moved);
        try std.testing.expect(moved.web() == web and tab.observation != null);
        o.release(try testJavaScript(web, "document.title='Moved title'; history.pushState({}, '', '/pushed#hash'); 'done'"));
        const moved_deadline = model.now() + 8;
        while ((!eqText(tab.title, "Moved title") or !eqText(tab.url, "https://events.origami.test/pushed#hash")) and model.now() < moved_deadline) pump();
        try std.testing.expectEqualStrings("Moved title", o.text(try moved.store.db.string("SELECT title FROM tabs WHERE id=?", &.{value(tab.id)})));
        try std.testing.expectEqualStrings("https://events.origami.test/pushed#hash", o.text(tab.url));
        try std.testing.expectEqualStrings("Moved title", tab.cell.?.contents.title.text());
        // Popup creation replaces the provisional WebView; the replacement must
        // receive its own metadata observer even before its first navigation.
        const config = o.new("WKWebViewConfiguration");
        defer o.release(config);
        const popup = createWeb(app.delegate, o.sel("webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"), web, config, null, null);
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
        const original_observer = original.observation;
        const added = try w.store.add(.web, a.url("about:blank"), false);
        // Fail after a new WebView and its observer have been created.
        {
            try w.store.db.exec("CREATE TEMP TRIGGER reject_tab_load BEFORE UPDATE OF url ON tabs BEGIN SELECT RAISE(ABORT,'tab load failure fixture'); END");
            defer w.store.db.exec("DROP TRIGGER reject_tab_load") catch {};
            try std.testing.expectError(error.SQLite, w.sync());
            try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
            try std.testing.expect(w.tabs.items[0] == original and original.observation == original_observer);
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
        try std.testing.expect(w.tabs.items[0] == original and original.observation == original_observer);
        try std.testing.expect(w.tabs.items[1].observation != null);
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
        const detached_frame = v(background.web).frame();
        send(w.native, "setContentSize:", void, .{o.Size{ .width = 900, .height = 600 }});
        try std.testing.expect(!std.meta.eql(detached_frame, native_ui.bounds(w.content)));
        try std.testing.expectEqual(native_ui.bounds(w.content), v(first.web).frame());
        try std.testing.expectEqual(detached_frame, v(background.web).frame());
        try w.store.select(background.id);
        try w.sync();
        try std.testing.expect(send(background.web, "superview", Id, .{}) == w.content);
        try std.testing.expectEqual(native_ui.bounds(w.content), v(background.web).frame());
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
        const host = native_ui.view("OrigamiView", o.rect(0, 0, 1920, 1080));
        defer o.release(host);
        const fullscreen_frame = o.rect(0, 0, 1920, 1080);
        native_ui.add(host, web);
        native_ui.frame(web, fullscreen_frame);
        defer origami_test_web_fullscreen_state(web, 0);
        for ([_]isize{ 1, 2, 3 }) |state| {
            origami_test_web_fullscreen_state(web, state);
            try w.sync(); // Includes attach, layout and focus restoration.
            pump();
            try std.testing.expect(send(web, "superview", Id, .{}) == host);
            try std.testing.expectEqual(fullscreen_frame, send(web, "frame", o.Rect, .{}));
            try std.testing.expect(!send(web, "isHidden", bool, .{}));
        }
        origami_test_web_fullscreen_state(web, 0);
        // Fullscreen KVO alone must restore the normal hierarchy.
        const exit_deadline = model.now() + 2;
        while (send(web, "superview", Id, .{}) != w.content and model.now() < exit_deadline) pump();
        try std.testing.expect(send(web, "superview", Id, .{}) == w.content);
        try std.testing.expectEqual(native_ui.bounds(w.content), send(web, "frame", o.Rect, .{}));
        try std.testing.expect(w.web() == web);
        // Expiry/selection can happen while WebKit owns the view. Even an
        // expired background page remains untouched until the exit callback.
        origami_test_web_fullscreen_state(web, 1);
        native_ui.add(host, web);
        native_ui.frame(web, fullscreen_frame);
        _ = try w.store.add(.web, null, true);
        try w.sync();
        const fullscreen_tab = w.tabs.items[0];
        try w.store.db.execute("UPDATE tab_focus SET last_active_at=? WHERE tab_id=?", &.{ .{ .real = model.now() - 59.9 }, value(fullscreen_tab.id) });
        try w.attach();
        origami_test_web_fullscreen_state(web, 2);
        const expiry_deadline = model.now() + 2;
        while (w.attachment_timer != null and model.now() < expiry_deadline) pump();
        try std.testing.expect(w.attachment_timer == null);
        try std.testing.expect(send(web, "superview", Id, .{}) == host);
        try std.testing.expectEqual(fullscreen_frame, send(web, "frame", o.Rect, .{}));
        try std.testing.expect(!send(web, "isHidden", bool, .{}));
        origami_test_web_fullscreen_state(web, 3);
        try w.attach();
        try std.testing.expect(send(web, "superview", Id, .{}) == host);
        origami_test_web_fullscreen_state(web, 0);
        const detached_deadline = model.now() + 2;
        while (send(web, "superview", Id, .{}) != null and model.now() < detached_deadline) pump();
        try std.testing.expect(send(web, "superview", Id, .{}) == null);
    }
}

extern "c" fn origami_test_activity_state(Id, bool, bool) void;
extern "c" fn origami_test_activity_reset() void;
extern "c" fn origami_test_activity_input(Id) void;
fn waitForVisit(tab: *Tab, previous: ?i64) !i64 {
    const deadline = model.now() + 8;
    while ((tab.visit == null or tab.visit == previous or send(tab.web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expect(tab.visit != null and tab.visit != previous);
    return tab.visit.?;
}
fn postActivityNotification(name: []const u8) void {
    send(send(o.cls("NSNotificationCenter"), "defaultCenter", Id, .{}), "postNotificationName:object:", void, .{ str(name), if (std.mem.startsWith(u8, name, "NSWindow")) send(app.application, "keyWindow", Id, .{}) else app.application });
}

test "AppKit visit events native activation idle navigation origins and private teardown" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    const url = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("visits.html")});
    try std.testing.expect(send(str("<!doctype html><title>Visit fixture</title><p>Activity</p>"), "writeToURL:atomically:encoding:error:", bool, .{ url, true, @as(usize, 4), @as(Id, null) }));
    const w = try makeWindow(null, url);
    defer if (!w.closed) closeWindow(w);
    const first = w.selected().?;
    const original = try waitForVisit(first, null);
    const db = w.store.db;
    startActivity();
    defer stopActivity();
    origami_test_activity_state(w.native, true, true);
    defer origami_test_activity_reset();
    postActivityNotification("NSApplicationDidBecomeActiveNotification");
    try std.testing.expectEqual(original, app.activity_tracker.?.active.?.visit);
    origami_test_activity_state(w.native, false, true);
    postActivityNotification("NSApplicationDidResignActiveNotification");
    postActivityNotification("NSApplicationDidResignActiveNotification");
    try std.testing.expect(app.activity_tracker.?.active == null);
    origami_test_activity_state(w.native, true, true);
    postActivityNotification("NSApplicationDidBecomeActiveNotification");
    try std.testing.expectEqual(@as(i64, 3), try db.scalar("SELECT count(*) FROM visit_events", &.{}));
    var expired = activityClock();
    expired.monotonic -= 301;
    expired.wall -= 301;
    app.activity_tracker.?.last_input = expired;
    activityChanged(0);
    try std.testing.expectEqualStrings("idle", o.text(try db.string("SELECT reason FROM visit_events ORDER BY id DESC LIMIT 1", &.{})));
    origami_test_activity_input(w.native);
    try std.testing.expect(app.activity_tracker.?.active != null);
    try std.testing.expectEqual(@as(i64, 5), try db.scalar("SELECT count(*) FROM visit_events", &.{}));
    activityChanged(4); // sleep
    activityChanged(5); // wake
    postActivityNotification("NSApplicationDidBecomeActiveNotification");
    try std.testing.expect(app.activity_tracker.?.active == null);
    origami_test_activity_input(w.native);
    try std.testing.expect(app.activity_tracker.?.active != null);
    // A background child carries the original visit even if the opener navigates.
    const child_id = try w.addLinkTab(first.id, url, false);
    try w.sync();
    const child = w.tabs.items[1];
    o.release(try testJavaScript(first.web, "history.pushState({}, '', '#next'); true"));
    const pushed = try waitForVisit(first, original);
    const child_visit = try waitForVisit(child, null);
    try std.testing.expectEqual(original, try db.scalar("SELECT source_visit_id FROM visits WHERE id=?", &.{.{ .integer = pushed }}));
    try std.testing.expectEqual(original, try db.scalar("SELECT source_visit_id FROM visits WHERE id=?", &.{.{ .integer = child_visit }}));
    try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM visit_events WHERE visit_id=?", &.{.{ .integer = child_visit }}));
    o.release(try testJavaScript(first.web, "history.replaceState({}, '', '#replacement'); true"));
    pump();
    try std.testing.expectEqual(pushed, first.visit.?);
    // The history row's ID, rather than the currently selected page, is the origin.
    try testOpenHistory(w, original);
    const reopened_tab = w.selected().?;
    const reopened_visit = try waitForVisit(reopened_tab, null);
    try std.testing.expectEqual(original, try db.scalar("SELECT source_visit_id FROM visits WHERE id=?", &.{.{ .integer = reopened_visit }}));
    try w.store.select(child_id);
    try w.sync();
    try std.testing.expectEqual(child_visit, app.activity_tracker.?.active.?.visit);
    // A failed provisional request leaves the displayed visit and its focus intact.
    didStart(null, o.sel("webView:didStartProvisionalNavigation:"), child.web, null);
    didFailNavigation(null, o.sel("webView:didFailProvisionalNavigation:withError:"), child.web, null, null);
    try std.testing.expectEqual(child_visit, child.visit.?);
    try std.testing.expectEqual(child_visit, app.activity_tracker.?.active.?.visit);
    try perform(w, .close_tab);
    try std.testing.expectEqualStrings("close", o.text(try db.string("SELECT reason FROM visit_events WHERE visit_id=? AND type='blur' ORDER BY id DESC LIMIT 1", &.{.{ .integer = child_visit }})));
    try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT count(*) FROM visits WHERE id=?", &.{.{ .integer = child_visit }}));
    // Palette history preserves the selected history ID when opening a window.
    const palette_url = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("palette.html")});
    try std.testing.expect(send(str("<!doctype html><title>Palette origin</title>"), "writeToURL:atomically:encoding:error:", bool, .{ palette_url, true, @as(usize, 4), @as(Id, null) }));
    const palette_origin = (try model.record(db, palette_url, "Palette origin", model.now(), &.{})).?;
    try w.presentPalette(false);
    ui.native.textField(w.input).setText("Palette origin");
    try w.search();
    var found_history = false;
    for (w.results.items, 0..) |result, index| if (result.source_visit == palette_origin) {
        w.selection = index;
        found_history = true;
        break;
    };
    try std.testing.expect(found_history);
    try w.activateResult(command | option);
    const opened_window = app.windows.items[app.windows.items.len - 1];
    const palette_visit = try waitForVisit(opened_window.selected().?, null);
    try std.testing.expectEqual(palette_origin, try db.scalar("SELECT source_visit_id FROM visits WHERE id=?", &.{.{ .integer = palette_visit }}));
    closeWindow(opened_window);
    const reloaded = w.selected().?;
    const before_reload = reloaded.visit;
    try perform(w, .reload);
    const after_reload = try waitForVisit(reloaded, before_reload);
    try std.testing.expectEqual(before_reload.?, try db.scalar("SELECT source_visit_id FROM visits WHERE id=?", &.{.{ .integer = after_reload }}));
    const count = try db.scalar("SELECT count(*) FROM visits", &.{});
    didFinish(null, o.sel("webView:didFinishNavigation:"), reloaded.web, reloaded.navigation);
    try std.testing.expectEqual(count, try db.scalar("SELECT count(*) FROM visits", &.{}));
    const private = try makeWindowMode(null, url, true, .private, null);
    defer if (!private.closed) closeWindow(private);
    const private_visit = try waitForVisit(private.selected().?, null);
    origami_test_activity_state(private.native, true, true);
    postActivityNotification("NSWindowDidBecomeKeyNotification");
    try std.testing.expectEqual(private_visit, app.activity_tracker.?.active.?.visit);
    try std.testing.expect(app.activity_tracker.?.active.?.db.handle != db.handle);
    closeWindow(private);
    try std.testing.expect(app.activity_tracker.?.active == null);
    // Observation callbacks after private teardown cannot use its closed database.
    activityChanged(0);
    origami_test_activity_state(w.native, true, false);
    activityChanged(1);
    try std.testing.expect(app.activity_tracker.?.active == null);
    origami_test_activity_reset();
    stopActivity();
    try testMetadataObservations();
    try std.testing.expect(origami_test_desktop_isolated());
}

test "AppKit upgrade restores saved tabs and can open legacy history" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    const profile_url = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("upgrade.sqlite")});
    const path = std.mem.span(send(send(profile_url, "path", Id, .{}), "UTF8String", [*:0]const u8, .{}));
    try sql.testVersionSevenProfile(path);
    const upgraded = try sql.Database.open(path);
    app.database.?.deinit();
    app.database = upgraded;
    const db = app.database.?;
    const window = try makeWindow(str("saved"), null);
    try std.testing.expectEqual(@as(usize, 3), window.tabs.items.len);
    try std.testing.expect(eqText(window.tabs.items[0].id, "page"));
    try std.testing.expect(eqText(window.tabs.items[1].id, "empty"));
    try std.testing.expect(window.tabs.items[1].web == null);
    try std.testing.expectEqual(model.Kind.history, window.tabs.items[2].kind);
    try std.testing.expect(eqText(window.selected().?.id, "page"));
    try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM visit_events", &.{}));
    // Simulate a normal quit: persisted windows survive and restore a second time.
    app.terminating = true;
    closeWindow(window);
    app.terminating = false;
    const restored = try makeWindow(str("saved"), null);
    try std.testing.expectEqual(@as(usize, 3), restored.tabs.items.len);
    try std.testing.expect(eqText(restored.selected().?.id, "page"));
    // An old row with unknown provenance can still be opened and become an origin.
    const page = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("legacy.html")});
    try std.testing.expect(send(str("<!doctype html><title>Legacy history</title>"), "writeToURL:atomically:encoding:error:", bool, .{ page, true, @as(usize, 4), @as(Id, null) }));
    try db.execute("UPDATE visits SET url=? WHERE id=42", &.{value(str(a.absolute(page)))});
    try testOpenHistory(restored, 42);
    const visit = try waitForVisit(restored.selected().?, null);
    try std.testing.expectEqual(@as(i64, 42), try db.scalar("SELECT source_visit_id FROM visits WHERE id=?", &.{.{ .integer = visit }}));
    try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT count(*) FROM visits WHERE id=42 AND tab_id IS NULL AND source_visit_id IS NULL", &.{}));
    try std.testing.expect(origami_test_desktop_isolated());
}

test "settings page resets to three points of padding and matching window corners in both tab layouts" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    try w.setVerticalTabs(true);
    try perform(w, .settings);
    const web = w.web();
    try testWaitScript(web, "document.getElementById('settings')?.hidden === false");
    // The Settings controls can be ready before WebKit presents the first frame.
    const deadline = model.now() + 6;
    while (send(web, "alphaValue", f64, .{}) == 0 and model.now() < deadline) pump();
    try std.testing.expectEqual(@as(f64, 1), send(web, "alphaValue", f64, .{}));
    const workspace = send(o.cls("NSWorkspace"), "sharedWorkspace", Id, .{});
    const reduced = send(workspace, "accessibilityDisplayShouldReduceTransparency", bool, .{});
    for ([_]bool{ true, false }) |vertical| {
        if (vertical != w.vertical_tabs) try w.setVerticalTabs(vertical);
        o.release(try testJavaScript(web, "[...document.querySelectorAll('.preset')].find(b => b.textContent === 'Liquid').click();true"));
        try testWaitScript(web, "document.getElementById('appearance-frame-padding').value === '10' && !document.getElementById('appearance-reset').disabled");
        o.release(try testJavaScript(web, "document.getElementById('appearance-reset').click();true"));
        try testWaitScript(web, "document.getElementById('appearance-frame-padding-value').textContent === '3 pt' && document.getElementById('appearance-frame-corners').value === 'window' && document.getElementById('appearance-reset').disabled");
        try std.testing.expectEqual(@as(f64, 1), send(web, "alphaValue", f64, .{}));
        try std.testing.expectEqual(vertical, w.vertical_tabs);
        try std.testing.expect(w.frame_shadow == null and w.tint_view == null and w.grain_view == null);
        try expectRegularGlass(w, reduced);
        const bounds = native_ui.bounds(w.root);
        const page = v(w.content).frame();
        const padding: f64 = 3;
        try std.testing.expectEqual(if (vertical) padding else content_top, page.origin.y);
        try std.testing.expectEqual(if (vertical) tab_strip.sidebar_width + 2 * padding else padding, page.origin.x);
        try std.testing.expectEqual(bounds.size.width - padding, page.origin.x + page.size.width);
        try std.testing.expectEqual(bounds.size.height - padding, page.origin.y + page.size.height);
        try expectPageCorners(w, w.window_radius);
        send(w.native, "setContentSize:", void, .{o.Size{ .width = if (vertical) 900 else 1000, .height = 600 }});
        try expectRegularGlass(w, reduced);
    }
}

test "settings page switches vertical tabs and trails in every window of its profile" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const other = try makeWindow(null, null);
    const private = try makeWindowMode(null, null, true, .private, null);
    try perform(w, .settings);
    const web = w.web();
    try testWaitScript(web, "document.getElementById('settings')?.hidden === false && document.getElementById('trails').checked === false && document.getElementById('vertical-tabs').checked === false");
    // Trails show in the sidebar, so the Trails checkbox turns on vertical tabs too.
    o.release(try testJavaScript(web, "document.getElementById('trails').click();true"));
    try testWaitScript(web, "document.getElementById('trails').disabled === false && document.getElementById('trails').checked === true && document.getElementById('vertical-tabs').checked === true");
    try std.testing.expect(w.trailsShown() and other.trailsShown());
    try std.testing.expect(!private.vertical_tabs and !private.trails);
    try std.testing.expectEqualStrings("1", o.text(try app.database.?.setting("tabs.trails")));
    try std.testing.expectEqualStrings("1", o.text(try app.database.?.setting("tabs.vertical")));
    // The tab bar menu's switches show on the page.
    try other.setTrails(false);
    try testWaitScript(web, "document.getElementById('trails').checked === false && document.getElementById('vertical-tabs').checked === true");
    o.release(try testJavaScript(web, "document.getElementById('vertical-tabs').click();true"));
    try testWaitScript(web, "document.getElementById('vertical-tabs').disabled === false && document.getElementById('vertical-tabs').checked === false");
    try std.testing.expect(!w.vertical_tabs and !other.vertical_tabs and !w.trails);
    try std.testing.expect(origami_test_desktop_isolated());
}

// AppKit can update the existing NSImage in place. Compare its rendered contents.
fn dockIconData() Id {
    return send(send(app.application, "applicationIconImage", Id, .{}), "TIFFRepresentation", Id, .{});
}

test "internal pages app icon picker loads all previews and updates the Dock across sessions" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const regular = try makeWindow(null, null);
    const private = try makeWindowMode(null, null, true, .private, null);
    try perform(regular, .settings);
    try perform(private, .settings);
    try testWaitScript(regular.web(),
        \\document.querySelector('#app-icons input:checked')?.value === 'classic' &&
        \\document.querySelectorAll('#app-icons img').length === 10 &&
        \\[...document.querySelectorAll('#app-icons img')].every(img => img.naturalWidth === 128)
    );
    try testWaitScript(private.web(), "document.querySelector('#app-icons input:checked')?.value === 'classic'");
    const original = dockIconData();
    o.release(try testJavaScript(private.web(), "document.querySelector('#app-icons input[value=koi]').click(); true"));
    try testWaitScript(regular.web(), "document.querySelector('#app-icons input:checked').value === 'koi'");
    try std.testing.expectEqualStrings("koi", o.text(try app.database.?.setting("appearance.appIcon")));
    const koi = dockIconData();
    try std.testing.expect(koi != null and !eq(koi, original));
    // Simulate the initial appearance load after restarting with a saved icon.
    send(app.application, "setApplicationIconImage:", void, .{@as(Id, null)});
    app.look = .{};
    loadLook();
    try std.testing.expectEqual(.koi, app.look.app_icon);
    try std.testing.expect(eq(koi, dockIconData()));
    o.release(try testJavaScript(regular.web(), "document.querySelector('#app-icons input[value=classic]').click(); true"));
    try testWaitScript(private.web(), "document.querySelector('#app-icons input:checked').value === 'classic'");
    try std.testing.expectEqual(.classic, app.look.app_icon);
    try std.testing.expect(eq(original, dockIconData()));
}

test "internal pages preserve session scope tab identity restore and website isolation" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const regular = try makeWindow(null, null);
    const private = try makeWindowMode(null, null, true, .private, null);
    const related = try private.childWindow(null, true);
    const separate = try makeWindowMode(null, null, true, .private, null);
    try perform(regular, .settings);
    const regular_settings = regular.selected().?;
    try perform(private, .settings);
    const private_settings = private.selected().?;
    try perform(related, .settings);
    try perform(separate, .settings);
    o.release(try testInternalRequest(regular_settings.web, "settings.patch", "{\"zoom.default\":1.25}"));
    o.release(try testInternalRequest(private_settings.web, "settings.patch", "{\"zoom.default\":1.5}"));
    try testWaitScript(related.web(), "document.getElementById('default-zoom')?.value === '1.5'");
    try testWaitScript(separate.web(), "document.getElementById('default-zoom')?.value === '1'");
    try testWaitScript(regular_settings.web, "document.getElementById('default-zoom')?.value === '1.25'");
    try testWaitScript(private_settings.web, "document.getElementById('profile-reveal')?.disabled === true");
    try std.testing.expectEqual(@as(f64, 1), send(private_settings.web, "pageZoom", f64, .{}));
    try std.testing.expect(!send(websiteData(regular_settings.web), "isPersistent", bool, .{}));
    try std.testing.expect(websiteData(private_settings.web) != private.session.?.website_data);
    try std.testing.expect(send(send(regular_settings.web, "configuration", Id, .{}), "webExtensionController", Id, .{}) == null);
    const website = try regular.store.add(.web, a.url("about:blank"), true);
    try regular.sync();
    try testWaitScript(regular.web(), "document.readyState === 'complete'");
    const ordinary_bridge = try testJavaScript(regular.web(), "Boolean(window.webkit?.messageHandlers?.origami)");
    defer o.release(ordinary_bridge);
    try std.testing.expect(!send(ordinary_bridge, "boolValue", bool, .{}));
    const ordinary_web = regular.web();
    // Real bridge validation rejects the whole patch before DB or live-view effects.
    o.release(try testJavaScript(regular_settings.web,
        \\webkit.messageHandlers.origami.postMessage({version:1,id:'invalid-patch',document:__origamiDocument,method:'settings.patch',params:{'zoom.default':2,'permissions.camera':'invalid'}}).then(r=>window.invalidPatchRejected=!!r.error);true
    ));
    try testWaitScript(regular_settings.web, "window.invalidPatchRejected === true");
    try std.testing.expectEqual(@as(f64, 1.25), try model.zoom(regular.store.db, null));
    try std.testing.expectEqual(@as(f64, 1.25), send(ordinary_web, "pageZoom", f64, .{}));
    o.release(try testInternalRequest(regular_settings.web, "settings.patch", "{\"zoom.default\":1.375,\"permissions.camera\":\"block\"}"));
    try std.testing.expectEqual(@as(f64, 1.375), send(ordinary_web, "pageZoom", f64, .{}));
    try std.testing.expectEqual(@as(f64, 1), send(regular_settings.web, "pageZoom", f64, .{}));
    const patched = try testInternalRequest(regular_settings.web, "settings.get", "{}");
    defer o.release(patched);
    try std.testing.expectEqualStrings("block", try j.string(j.get(j.get(patched, "values"), "permissions.camera")));
    try std.testing.expectEqual(@as(f64, 1.375), try j.numeric(j.get(j.get(patched, "values"), "zoom.default")));
    try regular.store.select(regular_settings.id);
    try regular.sync();
    try std.testing.expect(regular.web() == regular_settings.web);
    // Typed addresses take the same browser command, keeping one Settings tab.
    try regular.presentPalette(true);
    ui.native.textField(regular.input).setText("origami://settings/");
    try regular.search();
    try regular.activateResult(0);
    try std.testing.expect(regular.selected() == regular_settings);
    // A moved page resolves its current session/window at message delivery.
    const target = try makeWindowWithInitial(null, null, false);
    const settings_web = regular_settings.web;
    var index: usize = 0;
    for (regular.tabs.items, 0..) |tab, i| if (tab == regular_settings) {
        index = i;
        break;
    };
    try moveTabTo(regular, index, target, 0, false, null);
    try std.testing.expect(target.web() == settings_web);
    o.release(try testInternalRequest(settings_web, "settings.patch", "{\"zoom.default\":1.1}"));
    try std.testing.expectEqual(@as(f64, 1.1), try model.zoom(target.store.db, null));
    // The parent's UI can close while the related private session stays alive.
    closeWindow(private);
    try std.testing.expect(private.session == null and related.session.?.users == 1);
    const related_snapshot = try testInternalRequest(related.web(), "settings.get", "{}");
    defer o.release(related_snapshot);
    try std.testing.expectEqual(@as(f64, 1.5), try j.numeric(j.get(j.get(related_snapshot, "values"), "zoom.default")));
    try std.testing.expectEqual(@as(i64, 0), try related.store.db.scalar("SELECT count(*) FROM visits", &.{}));
    try std.testing.expectEqual(@as(i64, 0), try app.database.?.scalar("SELECT count(*) FROM visits WHERE url LIKE 'origami:%'", &.{}));
    // Old persisted kinds reopen as internal views without changing their IDs/schema.
    const saved_window = o.retain(target.store.window);
    defer o.release(saved_window);
    const saved_tab = o.retain(regular_settings.id);
    defer o.release(saved_tab);
    app.terminating = true;
    closeWindow(target);
    app.terminating = false;
    const restored = try makeWindow(saved_window, null);
    try std.testing.expect(eq(restored.selected().?.id, saved_tab));
    try std.testing.expectEqual(model.Kind.settings, restored.selected().?.kind);
    o.release(try testInternalRequest(restored.web(), "settings.get", "{}"));
    const previous_document = try testJavaScript(restored.web(), "window.__origamiDocument");
    defer o.release(previous_document);
    try perform(restored, .reload);
    const reload_deadline = model.now() + 10;
    while (model.now() < reload_deadline) {
        const document = testJavaScript(restored.web(), "window.__origamiDocument || ''") catch {
            pump();
            continue;
        };
        defer o.release(document);
        if (o.text(document).len > 0 and !eq(document, previous_document)) break;
        pump();
    }
    o.release(try testInternalRequest(restored.web(), "settings.get", "{}"));
    try std.testing.expectEqual(sql.Database.version, try app.database.?.scalar("PRAGMA user_version", &.{}));
    _ = website;
    try std.testing.expect(origami_test_desktop_isolated());
}

test "internal pages extensions runtime stays outside private sessions and privileged pages" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    defer finishTestApplication();
    const data_store = send(o.cls("WKWebsiteDataStore"), "nonPersistentDataStore", Id, .{});
    app.extension_manager = origami_extensions_create(files.directory, data_store, extensionsChanged, extensionNavigate);
    try std.testing.expect(app.extension_manager != null);
    const regular = try makeWindow(null, a.url("about:blank"));
    const website = regular.web();
    const website_id = regular.selected().?.id;
    try testWaitScript(website, "document.readyState === 'complete'");
    try std.testing.expect(send(send(website, "configuration", Id, .{}), "webExtensionController", Id, .{}) == origami_extensions_controller(app.extension_manager));
    try std.testing.expect(regular.extension_toolbar != null);
    const private = try makeWindowMode(null, a.url("about:blank"), true, .private, null);
    try std.testing.expect(private.extension_toolbar == null);
    try std.testing.expect(send(send(private.web(), "configuration", Id, .{}), "webExtensionController", Id, .{}) == null);
    // Reused configurations must not carry a regular extension controller into private popups.
    const config = o.new("WKWebViewConfiguration");
    defer o.release(config);
    send(config, "setWebExtensionController:", void, .{origami_extensions_controller(app.extension_manager)});
    private.configureWeb(config);
    try std.testing.expect(send(config, "webExtensionController", Id, .{}) == null);
    try perform(regular, .extensions);
    const management = regular.web();
    try std.testing.expect(send(send(management, "configuration", Id, .{}), "webExtensionController", Id, .{}) == null);
    // WebKit drops every tab of a window whose selected tab it was not told
    // about, so the Extensions page is reported: as a tab with nothing to read.
    const reported = send(app.extensionSnapshot(), "firstObject", Id, .{});
    const reported_tabs = j.get(reported, "tabs");
    try std.testing.expectEqual(@as(usize, 2), send(reported_tabs, "count", usize, .{}));
    try std.testing.expect(eq(j.get(reported, "selected"), regular.selected().?.id));
    for (0..2) |index| {
        const entry = send(reported_tabs, "objectAtIndex:", Id, .{index});
        const internal = eq(j.get(entry, "id"), regular.selected().?.id);
        try std.testing.expectEqual(internal, j.get(entry, "url") == null);
        try std.testing.expectEqual(internal, j.get(entry, "web") == null);
        try std.testing.expect(!internal or j.get(entry, "title") == null);
    }
    const extension_snapshot = try testInternalRequest(management, "extensions.get", "{}");
    defer o.release(extension_snapshot);
    try std.testing.expect(!try j.boolValue(j.get(extension_snapshot, "private")));
    try std.testing.expectEqual(@as(usize, 0), send(j.get(extension_snapshot, "items"), "count", usize, .{}));
    try perform(private, .extensions);
    const private_snapshot = try testInternalRequest(private.web(), "extensions.get", "{}");
    defer o.release(private_snapshot);
    try std.testing.expect(try j.boolValue(j.get(private_snapshot, "private")));
    try std.testing.expectEqual(@as(usize, 0), send(j.get(private_snapshot, "items"), "count", usize, .{}));
    try std.testing.expectError(error.InvalidParameters, performExtensionNavigation(0, regular.native, website_id, a.url("origami://settings/")));
    try std.testing.expectError(error.InvalidParameters, performExtensionNavigation(1, regular.native, null, a.url("file:///etc/hosts")));
    try std.testing.expectError(error.NotAvailable, performExtensionNavigation(1, private.native, null, a.url("https://example.test/")));
    try std.testing.expectError(error.NotAvailable, performExtensionNavigation(2, regular.native, regular.selected().?.id, null));
    // Native blank tabs have stable IDs before they allocate a WebView.
    const blank_id = o.retain(try regular.store.add(.web, null, false));
    defer o.release(blank_id);
    try regular.sync();
    try std.testing.expect(try performExtensionNavigation(2, regular.native, blank_id, null) != null);
    try std.testing.expect(regular.selected().?.web == null);
    try std.testing.expect(try performExtensionNavigation(0, regular.native, blank_id, a.url("about:blank")) != null);
    try std.testing.expect(regular.selected().?.web != null);
    const background = try performExtensionNavigation(6, regular.native, null, a.url("about:blank#background"));
    try std.testing.expect(background != null);
    try std.testing.expect(eq(regular.selected().?.id, blank_id));
    try std.testing.expect(send(send(background, "configuration", Id, .{}), "webExtensionController", Id, .{}) == origami_extensions_controller(app.extension_manager));
    const FramePolicy = struct {
        extern "c" fn origami_test_frame_policy(Id, Id, bool) isize;
    };
    for ([_][]const u8{ "webkit-extension", "chrome-extension" }) |scheme| {
        const address = try std.fmt.allocPrint(std.testing.allocator, "{s}://abcdefghijklmnopabcdefghijklmnop/popup.html", .{scheme});
        defer std.testing.allocator.free(address);
        const extension_resource = a.url(address);
        try std.testing.expectEqual(@as(isize, 0), FramePolicy.origami_test_frame_policy(background, extension_resource, true));
        try std.testing.expectEqual(@as(isize, 0), FramePolicy.origami_test_frame_policy(background, extension_resource, false));
    }
    try std.testing.expect(try performExtensionNavigation(3, regular.native, blank_id, null) != null);
    try std.testing.expect(origami_test_desktop_isolated());
}

test "internal pages extension sign-in window ends at its redirect address" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    defer finishTestApplication();
    const SignIn = struct {
        extern "c" fn origami_test_extension_sign_in(Id, Id) bool;
        extern "c" fn origami_test_extension_sign_in_result() Id;
    };
    app.extension_manager = origami_extensions_create(files.directory, app.website_data, extensionsChanged, extensionNavigate);
    try std.testing.expect(app.extension_manager != null);
    const regular = try makeWindow(null, a.url("about:blank"));
    const redirect = a.url("https://abcdefghijklmnopabcdefghijklmnop.chromiumapp.org/oauth2?code=fixture");
    // Nothing is waiting for a sign-in yet, so the address is an ordinary one.
    try std.testing.expect(origami_test_navigation_policy(regular.web(), redirect, true, false) != 0);
    const open_windows = openWindowCount();
    try std.testing.expect(SignIn.origami_test_extension_sign_in(app.extension_manager, a.url("http://127.0.0.1:9/authorize")));
    try std.testing.expectEqual(open_windows + 1, openWindowCount());
    const sign_in = app.windows.items[app.windows.items.len - 1];
    const page = sign_in.web();
    try std.testing.expect(page != null and page != regular.web());
    // A pop-up of its own: no tab joins the window the sign-in was asked from.
    try std.testing.expect(sign_in.popup and !regular.popup);
    try std.testing.expectEqual(@as(usize, 1), regular.tabs.items.len);
    try std.testing.expectEqual(@as(usize, 1), sign_in.tabs.items.len);
    // The page's own navigations go ahead; another tab reaching the address,
    // or a frame inside the page, does not end the sign-in.
    try std.testing.expect(origami_test_navigation_policy(page, a.url("https://accounts.example.test/consent"), true, false) != 0);
    try std.testing.expect(origami_test_navigation_policy(regular.web(), redirect, true, false) != 0);
    try std.testing.expect(origami_test_navigation_policy(page, redirect, false, false) != 0);
    try std.testing.expect(SignIn.origami_test_extension_sign_in_result() == null);
    try std.testing.expectEqual(@as(isize, 0), origami_test_navigation_policy(page, redirect, true, false));
    try std.testing.expectEqualStrings("https://abcdefghijklmnopabcdefghijklmnop.chromiumapp.org/oauth2?code=fixture", o.text(SignIn.origami_test_extension_sign_in_result()));
    // The window was opened for the sign-in alone and closes with it.
    var turns: usize = 0;
    while (openWindowCount() != open_windows and turns < 200) : (turns += 1) pump();
    try std.testing.expectEqual(open_windows, openWindowCount());
    // Closing the window instead is how the user declines.
    try std.testing.expect(SignIn.origami_test_extension_sign_in(app.extension_manager, a.url("http://127.0.0.1:9/authorize")));
    const declined = app.windows.items[app.windows.items.len - 1];
    try std.testing.expect(declined != regular and !declined.closed);
    closeWindow(declined);
    try std.testing.expectEqualStrings("error: The user did not approve access.", o.text(SignIn.origami_test_extension_sign_in_result()));
    try std.testing.expect(origami_test_desktop_isolated());
}

test "internal pages native blocker updates preserve extension owned content rules" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const own_db = try sql.Database.openEphemeral();
    defer own_db.deinit();
    const foreign_db = try sql.Database.openEphemeral();
    defer foreign_db.deinit();
    var own = adblock.Blocker{ .db = own_db };
    defer own.deinit();
    var foreign = adblock.Blocker{ .db = foreign_db };
    defer foreign.deinit();
    const own_rules = str("[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"css-display-none\",\"selector\":\".own\"}}]");
    const foreign_rules = str("[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"css-display-none\",\"selector\":\".foreign\"}}]");
    try own.install(send(own_rules, "dataUsingEncoding:", Id, .{@as(usize, 4)}));
    try foreign.install(send(foreign_rules, "dataUsingEncoding:", Id, .{@as(usize, 4)}));
    const deadline = model.now() + 10;
    while ((own.updating or foreign.updating) and model.now() < deadline) pump();
    try std.testing.expect(own.list != null and foreign.list != null);
    const Cleanup = struct {
        extern "c" fn origami_remove_rules(Id) void;
    };
    defer Cleanup.origami_remove_rules(own_db.setting("adblock.identifier") catch null);
    defer Cleanup.origami_remove_rules(foreign_db.setting("adblock.identifier") catch null);
    const w = try makeWindow(null, a.url("about:blank"));
    const web = w.web();
    const controller = send(send(web, "configuration", Id, .{}), "userContentController", Id, .{});
    send(controller, "addContentRuleList:", void, .{foreign.list});
    own.apply(controller);
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<html><body><div class='own'>Own</div><div class='foreign'>Foreign</div></body></html>"), a.url("https://rules.fixture.test/first") });
    try testWaitScript(web, "!!document.querySelector('.own') && getComputedStyle(document.querySelector('.own')).display === 'none' && getComputedStyle(document.querySelector('.foreign')).display === 'none'");
    try own.setEnabled(false);
    own.apply(controller);
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<html><body><div class='own'>Own</div><div class='foreign'>Foreign</div><div id='second'></div></body></html>"), a.url("https://rules.fixture.test/second") });
    try testWaitScript(web, "!!document.getElementById('second') && getComputedStyle(document.querySelector('.own')).display !== 'none' && getComputedStyle(document.querySelector('.foreign')).display === 'none'");
}

test "internal pages history checkbox ranges delete only selected session visits" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const regular = try makeWindow(null, null);
    const private = try makeWindowMode(null, null, true, .private, null);
    const related = try private.childWindow(null, true);
    for ([_]sql.Database{ regular.store.db, private.store.db }) |db| {
        try db.exec("INSERT INTO visits(id,url,title,visited_at) VALUES(1,'https://example.test/one','One',1),(2,'https://example.test/two','Two',2),(3,'https://example.test/three','Three',3),(4,'https://example.test/four','Four',4)");
    }
    try perform(regular, .settings);
    try testWaitScript(regular.web(), "typeof window.__origamiDocument === 'string'");
    o.release(try testJavaScript(regular.web(),
        \\webkit.messageHandlers.origami.postMessage({version:1,id:'forbidden-delete',document:__origamiDocument,method:'history.delete',params:{ids:['1']}}).then(r=>window.deleteDenied=!!r.error); true
    ));
    try testWaitScript(regular.web(), "window.deleteDenied === true");
    try perform(private, .history);
    try perform(related, .history);
    const web = private.web();
    try testWaitScript(web, "document.querySelectorAll('.history-item input').length === 4");
    try testWaitScript(related.web(), "document.querySelectorAll('.history-item input').length === 4");
    try testWaitScript(web, "document.getElementById('delete-selected').disabled");
    o.release(try testJavaScript(web,
        \\window.boxes = [...document.querySelectorAll('.history-item input')];
        \\boxes[0].click(); boxes[2].dispatchEvent(new MouseEvent('click', {bubbles:true, shiftKey:true})); true
    ));
    try testWaitScript(web, "boxes.map(b=>b.checked).join() === 'true,true,true,false' && !document.getElementById('delete-selected').disabled");
    o.release(try testJavaScript(web,
        \\boxes[0].dispatchEvent(new MouseEvent('click', {bubbles:true, shiftKey:true})); true
    ));
    try testWaitScript(web, "boxes.every(b=>!b.checked) && document.getElementById('delete-selected').disabled");
    o.release(try testJavaScript(web,
        \\boxes[1].click(); boxes[2].dispatchEvent(new MouseEvent('click', {bubbles:true, shiftKey:true})); document.getElementById('delete-selected').click(); true
    ));
    try testWaitScript(web, "document.querySelectorAll('.history-item input').length === 2 && document.getElementById('status').textContent === '2 visits' && document.getElementById('delete-selected').disabled");
    try testWaitScript(related.web(), "document.querySelectorAll('.history-item input').length === 2");
    try std.testing.expectEqual(@as(i64, 2), try private.store.db.scalar("SELECT count(*) FROM visits WHERE id IN (1,4)", &.{}));
    try std.testing.expectEqual(@as(i64, 0), try private.store.db.scalar("SELECT count(*) FROM visits WHERE id IN (2,3)", &.{}));
    try std.testing.expectEqual(@as(i64, 4), try regular.store.db.scalar("SELECT count(*) FROM visits", &.{}));
    try testWaitScript(web, "[...document.querySelectorAll('.history-url, .history-info button')].every(e=>getComputedStyle(e).whiteSpace === 'nowrap')");
}

test "typing an open tab's title searches before offering to switch to it" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const video = try w.store.add(.web, a.url("https://video.test/steve"), false);
    try w.store.db.execute("UPDATE tabs SET title='Steve Jobs interview' WHERE id=?", &.{value(video)});
    ui.native.textField(w.input).setText("steve jobs");
    try w.search();
    try std.testing.expectEqualStrings("Search for “steve jobs”", o.text(w.results.items[0].title));
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
    try std.testing.expect(eqText(w.results.items[1].action, "tab") and eq(w.results.items[1].tab, video));
}
test "an unknown TLD with a full page of history fits the palette" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    try w.store.db.exec("WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i < 20) INSERT INTO visits(url,title,visited_at) SELECT 'https://effect.webdocs.test/' || i,'Effect docs ' || i,i FROM n");
    // Both the search and the address suggestion join a full page of history matches.
    ui.native.textField(w.input).setText("effect.webdocs");
    try w.search();
    try std.testing.expectEqual(@as(usize, model.Store.search_matches + 2), w.results.items.len);
    try std.testing.expectEqualStrings("Go to effect.webdocs", o.text(w.results.items[1].title));
}
extern "c" fn setenv([*:0]const u8, [*:0]const u8, c_int) c_int;
extern "c" fn unsetenv([*:0]const u8) c_int;
fn testSettingsPatch(key: []const u8, val: Id) Id {
    const patch = j.object();
    j.set(patch, key, val);
    return patch;
}
test "settings page changes the default agent search in open palettes" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const settings = try makeWindow(null, null);
    const regular = try makeWindow(null, null);
    const private = try makeWindowMode(null, null, true, .private, null);
    for ([_]*Window{ regular, private }) |w| {
        ui.native.textField(w.input).setText("c++ & zig");
        try w.search();
    }
    try perform(settings, .settings);
    const web = settings.web();
    try testWaitScript(web, "document.getElementById('settings')?.hidden === false");
    o.release(try testJavaScript(web,
        \\const provider = document.getElementById('search-agent'), preference = document.getElementById('search-default');
        \\provider.value = 'duckai'; provider.dispatchEvent(new Event('change')); true
    ));
    try testWaitScript(web, "preference.value === 'engine' && !preference.querySelector('[value=agent]').disabled");
    o.release(try testJavaScript(web, "preference.value = 'agent'; preference.dispatchEvent(new Event('change')); true"));
    try testWaitScript(web, "!preference.disabled && preference.value === 'agent'");
    try std.testing.expectEqualStrings("agent", o.text(try app.database.?.setting("search.default")));
    for ([_]*Window{ regular, private }) |w| {
        try std.testing.expectEqualStrings("Ask Agent", w.palette_ui.?.primaryTitle());
        try std.testing.expectEqualStrings("Duck.ai", o.text(w.results.items[0].subtitle));
        try std.testing.expectEqualStrings("c++ & zig", o.text(w.results.items[0].address));
        try std.testing.expect(textCommand(w, ui.native.textField(w.input), .down));
        try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
        try std.testing.expectEqualStrings("https://duckduckgo.com/?q=c%2B%2B%20%26%20zig", o.text(w.results.items[w.selection].address));
    }
    // Disabling the provider falls back to the engine without losing the preference.
    try patchSettings(private, testSettingsPatch("search.agent", j.nullValue()));
    try std.testing.expectEqualStrings("Search Web", regular.palette_ui.?.primaryTitle());
    try patchSettings(private, testSettingsPatch("search.agent", str("duckai")));
    try std.testing.expectEqualStrings("Ask Agent", regular.palette_ui.?.primaryTitle());
    try patchSettings(private, testSettingsPatch("search.default", str("engine")));
    try std.testing.expectEqualStrings("Search Web", regular.palette_ui.?.primaryTitle());
    try testWaitScript(web, "preference.value === 'engine' && provider.value === 'duckai'");
}
test "agent search asks a chat website in regular and private windows" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    try app.database.?.setSetting("search.agent", "duckai");
    const question = "why is the sky blue";
    // Nothing is installed or started for a website, and it has no account to keep out of private windows.
    for ([_]*Window{ try makeWindow(null, null), try makeWindowMode(null, null, true, .private, null) }) |w| {
        ui.native.textField(w.input).setText(question);
        try w.search();
        try std.testing.expectEqualStrings("DuckDuckGo", o.text(w.results.items[0].subtitle));
        try std.testing.expectEqualStrings("Ask “why is the sky blue”", o.text(w.results.items[1].title));
        try std.testing.expectEqualStrings("Duck.ai", o.text(w.results.items[1].subtitle));
        try std.testing.expect(eqText(w.results.items[1].action, "ask"));
        try std.testing.expectEqualStrings("https://duck.ai/chat?q=why%20is%20the%20sky%20blue&bang=true&prompt=1", a.absolute(w.askAgent(question)));
        try std.testing.expect(!agent.owns(w.askAgent(question)));
    }
    try std.testing.expectEqual(@as(usize, 0), agent.processes());
    // With Duck.ai as the engine too, Return already asks it.
    const w = try makeWindow(null, null);
    try patchSettings(w, testSettingsPatch("search.engine", str("duckai")));
    ui.native.textField(w.input).setText(question);
    try w.search();
    try std.testing.expectEqualStrings("Duck.ai", o.text(w.results.items[0].subtitle));
    try std.testing.expectEqualStrings("https://duck.ai/chat?q=why%20is%20the%20sky%20blue&bang=true&prompt=1", o.text(w.results.items[0].address));
    for (w.results.items) |result| try std.testing.expect(!eqText(result.action, "ask"));
    try patchSettings(w, testSettingsPatch("search.default", str("agent")));
    try std.testing.expectEqual(@as(usize, 1), w.results.items.len);
    try std.testing.expectEqualStrings("Ask Agent", w.palette_ui.?.primaryTitle());
    ui.native.textField(w.input).setText("? example.com");
    try w.search();
    try std.testing.expect(textCommand(w, ui.native.textField(w.input), .complete));
    try std.testing.expectEqualStrings("? example.com", ui.native.textField(w.input).text());
    try std.testing.expectEqualStrings("Ask Agent", w.palette_ui.?.primaryTitle());
    ui.native.textField(w.input).selectAll();
    try testTypeText(w, "!g red pandas");
    try std.testing.expectEqualStrings("Search Google", w.palette_ui.?.primaryTitle());
    try std.testing.expectEqualStrings("https://www.google.com/search?q=red%20pandas", o.text(w.results.items[0].address));
}
test "agent server answers a request whose header name is not text" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const profile = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ profile, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ profile, @as(Id, null) });
    // Nothing below may reach a real Codex install and the developer's account.
    const fake = str(std.mem.span(@import("tests.zig").origami_test_fixture()));
    try std.testing.expectEqual(@as(c_int, 0), setenv("ORIGAMI_CODEX_PATH", send(fake, "UTF8String", [*:0]const u8, .{}), 1));
    defer _ = unsetenv("ORIGAMI_CODEX_PATH");
    agent.start(app.database.?, send(profile, "path", Id, .{}));
    defer agent.stop();
    const port = try std.fmt.parseInt(u16, o.text(try app.database.?.setting("agent.port")), 10);
    // Any program on this Mac can send the server bytes that no browser would.
    // The second request shows it still serves after the first.
    const c = std.c;
    for ([_][]const u8{ "\xff", "x-plain" }) |name| {
        const socket = c.socket(c.AF.INET, c.SOCK.STREAM, c.IPPROTO.TCP);
        defer _ = std.c.close(socket);
        var address: c.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = @bitCast([4]u8{ 127, 0, 0, 1 }) };
        try std.testing.expectEqual(@as(c_int, 0), c.connect(socket, @ptrCast(&address), @sizeOf(c.sockaddr.in)));
        var buffer: [128]u8 = undefined;
        const request = try std.fmt.bufPrint(&buffer, "GET /api/unknown HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\n{s}: a\r\nConnection: close\r\n\r\n", .{ port, name });
        try std.testing.expectEqual(@as(isize, @intCast(request.len)), c.write(socket, request.ptr, request.len));
        // The realm answers on the main thread, so the reply needs the run loop.
        var reply: [64]u8 = undefined;
        var received: isize = -1;
        const deadline = model.now() + 8;
        while (received <= 0 and model.now() < deadline) {
            pump();
            received = c.recv(socket, &reply, reply.len, c.MSG.DONTWAIT);
        }
        try std.testing.expect(received > 0);
        try std.testing.expect(std.mem.startsWith(u8, reply[0..@intCast(received)], "HTTP/1.1 404 Not Found\r\n"));
    }
}

/// Whether anything listens on this Mac's `port`.
fn testListening(port: u16) bool {
    const c = std.c;
    const socket = c.socket(c.AF.INET, c.SOCK.STREAM, c.IPPROTO.TCP);
    defer _ = c.close(socket);
    var address: c.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = @bitCast([4]u8{ 127, 0, 0, 1 }) };
    return c.connect(socket, @ptrCast(&address), @sizeOf(c.sockaddr.in)) == 0;
}
test "agent server listens only while an agent that needs it is chosen" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    // The server starts in the profile, which here must not be the developer's.
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const profile = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ profile, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ profile, @as(Id, null) });
    try std.testing.expectEqual(@as(c_int, 0), setenv("ORIGAMI_PROFILE_DIRECTORY", send(send(profile, "path", Id, .{}), "UTF8String", [*:0]const u8, .{}), 1));
    defer _ = unsetenv("ORIGAMI_PROFILE_DIRECTORY");
    // Nor may anything reach a real Codex install and the developer's account.
    const fake = str(std.mem.span(@import("tests.zig").origami_test_fixture()));
    try std.testing.expectEqual(@as(c_int, 0), setenv("ORIGAMI_CODEX_PATH", send(fake, "UTF8String", [*:0]const u8, .{}), 1));
    defer _ = unsetenv("ORIGAMI_CODEX_PATH");
    defer agent.stop();
    const w = try makeWindow(null, null);
    try std.testing.expect(!agent.ready(.codex));
    try patchSettings(w, testSettingsPatch("search.agent", str("codex")));
    try std.testing.expect(agent.ready(.codex));
    const port = try std.fmt.parseInt(u16, o.text(try app.database.?.setting("agent.port")), 10);
    try std.testing.expect(testListening(port));
    // An agent that answers on its own site needs no server here, and neither does none.
    for ([_]Id{ str("duckai"), j.nullValue() }) |other| {
        try patchSettings(w, testSettingsPatch("search.agent", other));
        try std.testing.expect(!agent.ready(.codex));
        try std.testing.expect(!testListening(port));
        // Chosen again, it is back at the address its chats were saved under.
        try patchSettings(w, testSettingsPatch("search.agent", str("codex")));
        try std.testing.expect(agent.ready(.codex) and testListening(port));
        try std.testing.expectEqual(port, try std.fmt.parseInt(u16, o.text(try app.database.?.setting("agent.port")), 10));
    }
}

test "agent server refuses what the pages of other sites ask of it" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const profile = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ profile, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ profile, @as(Id, null) });
    // Nothing below may reach a real Codex install and the developer's account.
    const fake = str(std.mem.span(@import("tests.zig").origami_test_fixture()));
    try std.testing.expectEqual(@as(c_int, 0), setenv("ORIGAMI_CODEX_PATH", send(fake, "UTF8String", [*:0]const u8, .{}), 1));
    defer _ = unsetenv("ORIGAMI_CODEX_PATH");
    agent.start(app.database.?, send(profile, "path", Id, .{}));
    defer agent.stop();
    const port = try std.fmt.parseInt(u16, o.text(try app.database.?.setting("agent.port")), 10);
    var site_port: c_int = 0;
    const site = origami_test_private_server_start(&site_port);
    try std.testing.expect(site != null);
    defer origami_test_private_server_stop(site);
    const w = try makeWindowMode(null, a.url("about:blank"), true, .regular, null);
    defer closeWindow(w);
    const tab = w.selected().?;
    var buffer: [1024]u8 = undefined;
    const chat = "00000000-0000-4000-8000-000000000000";
    const refused = "location.port !== '' && document.body?.innerText.trim() === 'Forbidden'";
    // Asking for a chat makes the agent look for it, which starts its process. A page
    // elsewhere must not get that far: on another site, or on another port of this Mac.
    for ([_][]const u8{ "localhost", "127.0.0.1" }) |name| {
        try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "http://{s}:{d}/oauth/provider", .{ name, site_port })));
        try waitForPath(tab.web, "/oauth/provider");
        o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&buffer, "window.asked = false; const stream = 'http://127.0.0.1:{d}/api/chats/{s}/stream'; Promise.allSettled([fetch(stream, {{ mode: 'no-cors' }}), new Promise(done => {{ const image = new Image(); image.onload = image.onerror = done; image.src = stream; }})]).then(() => {{ window.asked = true; }}); true", .{ port, chat })));
        try testWaitScript(tab.web, "window.asked");
        try std.testing.expectEqual(@as(usize, 0), agent.processes());
        // Nor can it send the tab to a chat, whose own page would then ask.
        o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&buffer, "location.href = 'http://127.0.0.1:{d}/codex/threads/{s}'; true", .{ port, chat })));
        try testWaitScript(tab.web, refused);
        try std.testing.expectEqual(@as(usize, 0), agent.processes());
    }
    // A site the user opens can answer by sending the tab on to a chat. To the server that
    // is the user's own navigation, so Origami does not follow it: the tab stays where it was.
    try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/oauth/provider", .{site_port})));
    try waitForPath(tab.web, "/oauth/provider");
    const before = o.retain(tab.url);
    defer o.release(before);
    try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/oauth/http?status=302&target=http%3A%2F%2F127.0.0.1%3A{d}%2Fcodex%2Fthreads%2F{s}", .{ site_port, port, chat })));
    const settled = model.now() + 8;
    while ((tab.navigation_pending or send(tab.web, "isLoading", bool, .{}) or !eq(tab.url, before)) and model.now() < settled) pump();
    try std.testing.expectEqualStrings(o.text(before), o.text(tab.url));
    try waitForPath(tab.web, "/oauth/provider");
    try std.testing.expectEqual(@as(usize, 0), agent.processes());
    // The user opening that address is let in, and the agent is asked: it knows no such conversation.
    try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/codex/threads/{s}", .{ port, chat })));
    const shown = "location.pathname.startsWith('/codex/threads/') && document.getElementById('notice')?.textContent === 'This conversation has ended.'";
    try testWaitScript(tab.web, shown);
    try std.testing.expectEqual(@as(usize, 1), agent.processes());
    // So is going back to it from a site opened in its tab.
    try load(w, tab, a.url(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/oauth/provider", .{site_port})));
    try waitForPath(tab.web, "/oauth/provider");
    try perform(w, .back);
    try testWaitScript(tab.web, shown);
}

test "agent search asks the chosen agent in a chat tab and streams its answer" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const profile = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ profile, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ profile, @as(Id, null) });
    // A stand-in for `codex app-server`, selected the way an install is overridden.
    const fake = str(std.mem.span(@import("tests.zig").origami_test_fixture()));
    try std.testing.expectEqual(@as(c_int, 0), setenv("ORIGAMI_CODEX_PATH", send(fake, "UTF8String", [*:0]const u8, .{}), 1));
    defer _ = unsetenv("ORIGAMI_CODEX_PATH");
    // Nothing below may reach a real Codex install and the developer's account.
    try std.testing.expectEqualStrings(o.text(fake), o.text(agent.locate(.codex)));
    try std.testing.expect(agent.installed(.codex) and !agent.ready(.codex));
    // The agent's process is kept for half an hour after its last use; here, for a moment.
    try std.testing.expectEqual(@as(c_int, 0), setenv("ORIGAMI_AGENT_IDLE", "0.2", 1));
    defer _ = unsetenv("ORIGAMI_AGENT_IDLE");
    agent.start(app.database.?, send(profile, "path", Id, .{}));
    defer agent.stop();
    try std.testing.expect(agent.ready(.codex));
    try std.testing.expectEqual(@as(usize, 0), agent.processes());

    const w = try makeWindow(null, null);
    const question = "why is the sky blue";
    // Searches use the search engine until an agent is chosen, and always in private windows.
    ui.native.textField(w.input).setText(question);
    try w.search();
    try std.testing.expectEqualStrings("Search for “why is the sky blue”", o.text(w.results.items[0].title));
    try app.database.?.setSetting("search.agent", "codex");
    const private = try makeWindowMode(null, null, true, .private, null);
    ui.native.textField(private.input).setText(question);
    try private.search();
    try std.testing.expectEqualStrings("Search for “why is the sky blue”", o.text(private.results.items[0].title));
    for (private.results.items) |result| try std.testing.expect(!eqText(result.action, "ask"));
    try patchSettings(private, testSettingsPatch("search.engine", str("brave")));
    try std.testing.expectEqualStrings("Brave Search", o.text(private.results.items[0].subtitle));
    try std.testing.expectEqualStrings("https://search.brave.com/search?q=why%20is%20the%20sky%20blue", o.text(w.results.items[0].address));
    try std.testing.expectEqualStrings("Codex", o.text(w.results.items[1].subtitle));
    for ([_][]const u8{ "effect.webdocs", "? settings" }) |query| {
        ui.native.textField(w.input).setText(query);
        try w.search();
        try std.testing.expectEqualStrings("Brave Search", o.text(w.results.items[0].subtitle));
        try std.testing.expectEqualStrings("Codex", o.text(w.results.items[1].subtitle));
        if (query[0] != '?') try std.testing.expectEqualStrings("Go to effect.webdocs", o.text(w.results.items[2].title));
    }
    try patchSettings(w, testSettingsPatch("search.engine", j.nullValue()));
    // A typed service overrides the chosen agent even for URL-shaped queries.
    ui.native.textField(w.input).selectAll();
    try testTypeText(w, "!gh example.com");
    try std.testing.expectEqualStrings("Search GitHub", w.palette_ui.?.primaryTitle());
    try std.testing.expectEqualStrings("https://github.com/search?q=example.com", o.text(w.results.items[0].address));
    try std.testing.expect(origami_test_key(w.native, "\x1b", 0, 53));
    // A command that matches comes first, with the question below it: nothing is started for that.
    ui.native.textField(w.input).setText("settings");
    try w.search();
    try std.testing.expect(!eqText(w.results.items[0].action, "ask"));
    var offered = false;
    for (w.results.items) |row| offered = offered or eqText(row.action, "ask");
    try std.testing.expect(offered);
    for (0..40) |_| pump();
    try std.testing.expectEqual(@as(usize, 0), agent.processes());
    ui.native.textField(w.input).setText(question);
    try w.search();
    try std.testing.expectEqualStrings("DuckDuckGo", o.text(w.results.items[0].subtitle));
    try std.testing.expectEqualStrings("https://duckduckgo.com/?q=why%20is%20the%20sky%20blue", o.text(w.results.items[0].address));
    try std.testing.expectEqualStrings("Search Web", w.palette_ui.?.primaryTitle());
    try std.testing.expectEqualStrings("Ask “why is the sky blue”", o.text(w.results.items[1].title));
    try std.testing.expectEqualStrings("Codex", o.text(w.results.items[1].subtitle));
    try std.testing.expectEqual(@as(usize, 0), agent.processes());
    try std.testing.expect(textCommand(w, ui.native.textField(w.input), .down));
    try std.testing.expectEqualStrings("Ask Agent", w.palette_ui.?.primaryTitle());
    try std.testing.expect(w.palette_ui.?.hasAddress());
    // Selecting the agent prepares it before Return opens the chat.
    const warm_deadline = model.now() + 10;
    while (agent.processes() == 0 and model.now() < warm_deadline) pump();
    try std.testing.expectEqual(@as(usize, 1), agent.processes());
    // Agent first applies to ordinary and forced searches. Private windows still exclude Codex.
    try patchSettings(w, testSettingsPatch("search.default", str("agent")));
    try std.testing.expectEqualStrings("Search Web", private.palette_ui.?.primaryTitle());
    for ([_][]const u8{ "effect.webdocs", "? settings" }) |query| {
        ui.native.textField(w.input).setText(query);
        try w.search();
        try std.testing.expectEqualStrings("Codex", o.text(w.results.items[0].subtitle));
        try std.testing.expectEqualStrings("DuckDuckGo", o.text(w.results.items[1].subtitle));
        if (query[0] != '?') try std.testing.expectEqualStrings("Go to effect.webdocs", o.text(w.results.items[2].title));
    }
    // Addresses still navigate; only what would have been searched is asked.
    ui.native.textField(w.input).setText("example.com");
    try w.search();
    try std.testing.expectEqualStrings("Go to example.com", o.text(w.results.items[0].title));
    ui.native.textField(w.input).setText(question);
    try w.search();
    try std.testing.expectEqualStrings("Ask Agent", w.palette_ui.?.primaryTitle());
    try std.testing.expect(textCommand(w, ui.native.textField(w.input), .submit));
    try patchSettings(w, testSettingsPatch("search.default", j.nullValue()));
    const tab = w.selected().?;
    try std.testing.expect(agent.owns(a.url(o.text(tab.url))));
    try std.testing.expect(std.mem.indexOf(u8, o.text(tab.url), "/codex/threads/") != null);
    const minted = o.retain(tab.url);
    defer o.release(minted);
    const settled = "!document.getElementById('send').classList.contains('stop') && document.getElementById('thread').getAttribute('aria-busy') === 'false'";
    var buffer: [1024]u8 = undefined;
    errdefer if (testJavaScript(tab.web, "`${location.href} ${document.readyState} ${document.title}\n${document.body?.innerText}`")) |page| {
        std.debug.print("agent chat page: {s}\n", .{o.text(page)});
        o.release(page);
    } else |_| {};
    // The answer streams into the page as Markdown, after the agent's search.
    try testWaitScript(tab.web, "document.querySelector('.user .bubble')?.textContent === 'why is the sky blue'");
    try testWaitScript(tab.web, try std.fmt.bufPrint(&buffer, "{s} && document.querySelector('.assistant')?.textContent === 'Echo: why is the sky blue'", .{settled}));
    try testWaitScript(tab.web, "document.querySelector('.assistant strong')?.textContent === 'Echo:' && document.querySelector('.activity .label').textContent === 'Searched the web' && document.title === 'why is the sky blue'");
    // The selected chat tab shows its question, not its loopback address.
    const titled = model.now() + 5;
    while (!std.mem.eql(u8, tab.cell.?.contents.title.text(), "why is the sky blue") and model.now() < titled) pump();
    try std.testing.expectEqualStrings("why is the sky blue", tab.cell.?.contents.title.text());
    // The picker shows ChatGPT's Instant; its slider picks the effort for later turns.
    try testWaitScript(tab.web, "!document.getElementById('model').hidden && document.getElementById('model').innerText.replace(/\\s+/g, ' ').trim() === 'GPT-6 Sol Low'");
    o.release(try testJavaScript(tab.web, "document.getElementById('model').click(); true"));
    try testWaitScript(tab.web, "document.getElementById('models').matches(':popover-open') && document.getElementById('model-select').options.length === 3 && document.getElementById('model-select').value === 'gpt-6-sol' && document.getElementById('effort').max === '3'");
    o.release(try testJavaScript(tab.web, "const range = document.getElementById('effort'); range.value = '1'; range.dispatchEvent(new Event('input')); range.dispatchEvent(new Event('change')); true"));
    // While the picker is open only its own labels show the choice: the button just says "Effort".
    try testWaitScript(tab.web, "document.getElementById('effort-value').value === 'Medium' && document.getElementById('model').innerText.replace(/\\s+/g, ' ').trim() === 'Effort'");
    try testWaitScript(tab.web, "(pick => pick.lastElementChild.id === 'effort-value' && pick.querySelectorAll('svg').length === 1 && pick.querySelector('select + svg') !== null && pick.getBoundingClientRect().right - pick.lastElementChild.getBoundingClientRect().right < 1)(document.querySelector('.models .pick'))");
    o.release(try testJavaScript(tab.web, "document.getElementById('models').hidePopover(); true"));
    try testWaitScript(tab.web, "document.getElementById('model').innerText.replace(/\\s+/g, ' ').trim() === 'GPT-6 Sol Medium'");
    // Chats are not browsing history.
    try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM visits", &.{}));
    try std.testing.expect(tab.visit == null);

    // A follow-up typed into the page continues the same conversation. Its answer has an
    // image, which is offered and not loaded: nothing is asked of the image's site.
    o.release(try testJavaScript(tab.web, "const input = document.getElementById('input'); input.value = 'a picture at sunset'; input.dispatchEvent(new Event('input')); document.getElementById('composer').requestSubmit(); true"));
    try testWaitScript(tab.web, try std.fmt.bufPrint(&buffer, "{s} && document.querySelectorAll('.user').length === 2 && [...document.querySelectorAll('.assistant')].at(-1).innerText.replace(/\\s+/g, ' ').trim() === 'Echo: a picture at sunset Show image Broken · 127.0.0.1:9' && document.getElementById('input').value === ''", .{settled}));
    try testWaitScript(tab.web, "(() => { const offer = [...document.querySelectorAll('.assistant')].at(-1).querySelector('button.image-offer'); return offer?.title === 'https://127.0.0.1:9/missing.png' && !document.querySelector('img, .image') && !performance.getEntriesByType('resource').some(entry => entry.name.includes('missing.png')); })()");
    // Asked for, it loads. This one cannot, so it becomes a link to the image.
    o.release(try testJavaScript(tab.web, "document.querySelector('button.image-offer').click(); true"));
    try testWaitScript(tab.web, "(() => { const answer = [...document.querySelectorAll('.assistant')].at(-1); const link = answer.querySelector('a'); return !answer.querySelector('img, .image, .image-offer') && link?.textContent === 'Broken' && link.href === 'https://127.0.0.1:9/missing.png' && link.target === '_blank' && answer.textContent === 'Echo: a picture at sunset Broken'; })()");
    // Both answers came from one agent process. Left alone it stops, and the next message
    // starts another, which resumes the conversation.
    try std.testing.expectEqual(@as(usize, 1), agent.processes());
    const idle_deadline = model.now() + 20;
    while (agent.processes() > 0 and model.now() < idle_deadline) pump();
    try std.testing.expectEqual(@as(usize, 0), agent.processes());
    // A running answer can be stopped from the page.
    o.release(try testJavaScript(tab.web, "input.value = 'a slow one'; input.dispatchEvent(new Event('input')); document.getElementById('composer').requestSubmit(); true"));
    try testWaitScript(tab.web, "document.getElementById('send').classList.contains('stop') && [...document.querySelectorAll('.assistant')].at(-1).textContent.includes('tick')");
    o.release(try testJavaScript(tab.web, "document.getElementById('composer').requestSubmit(); true"));
    try testWaitScript(tab.web, try std.fmt.bufPrint(&buffer, "{s} && document.querySelectorAll('.user').length === 3", .{settled}));

    // Reloading shows the same conversation without asking again.
    o.release(try testJavaScript(tab.web, "window.beforeReload = true"));
    try perform(w, .reload);
    try testWaitScript(tab.web, try std.fmt.bufPrint(&buffer, "window.beforeReload === undefined && {s} && document.querySelectorAll('.user').length === 3 && document.querySelectorAll('.assistant').length === 3 && document.querySelector('.assistant strong')?.textContent === 'Echo:'", .{settled}));
    // The page cannot mint chats or reach other routes, and other origins are refused.
    o.release(try testJavaScript(tab.web, "window.probe = null; Promise.all(['/api/chats', '/api/chats/00000000-0000-4000-8000-000000000000/messages', '/server/main.js', '/ui/chat.js'].map(path => fetch(path, path.startsWith('/api/') ? {method: 'POST', body: '{}'} : {}).then(response => response.status, error => String(error)))).then(all => window.probe = all.join()); true"));
    try testWaitScript(tab.web, "window.probe !== null");
    const probe = try testJavaScript(tab.web, "window.probe");
    defer o.release(probe);
    try std.testing.expectEqualStrings("404,404,404,200", o.text(probe));

    // The chat's address is by now its saved thread, which a restarted server reads back.
    try std.testing.expect(!eq(tab.url, minted) and agent.owns(a.url(o.text(tab.url))));
    const address = o.retain(tab.url);
    defer o.release(address);
    agent.stop();
    agent.start(app.database.?, send(profile, "path", Id, .{}));
    try std.testing.expect(agent.owns(a.url(o.text(address))));
    o.release(try testJavaScript(tab.web, "window.beforeReload = true"));
    try perform(w, .reload);
    try testWaitScript(tab.web, try std.fmt.bufPrint(&buffer, "window.beforeReload === undefined && {s} && document.querySelectorAll('.user').length === 3 && document.querySelectorAll('.assistant').length === 3 && document.querySelector('.user .bubble').textContent === 'why is the sky blue' && document.getElementById('notice').hidden && !document.getElementById('input').disabled", .{settled}));
    try std.testing.expectEqualStrings(o.text(address), o.text(tab.url));
    // The conversation continues where it left off.
    o.release(try testJavaScript(tab.web, "input.value = 'after a restart'; input.dispatchEvent(new Event('input')); document.getElementById('composer').requestSubmit(); true"));
    try testWaitScript(tab.web, try std.fmt.bufPrint(&buffer, "{s} && document.querySelectorAll('.user').length === 4 && [...document.querySelectorAll('.assistant')].at(-1).textContent === 'Echo: after a restart'", .{settled}));

    // A second question opens its own chat, in a background tab with ⌘↵.
    try perform(w, .palette);
    ui.native.textField(w.input).setText("another question");
    try w.search();
    try std.testing.expect(textCommand(w, ui.native.textField(w.input), .down));
    try w.activateResult(command);
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    const other = w.tabs.items[1];
    try std.testing.expect(other != tab and agent.owns(a.url(o.text(other.url))) and !eq(other.url, address));
    try testWaitScript(other.web, try std.fmt.bufPrint(&buffer, "{s} && document.querySelector('.assistant')?.textContent === 'Echo: another question'", .{settled}));
    // An address that names no saved conversation says so: the first one did not outlive the restart.
    send(other.web, "loadRequest:", void, .{send(o.cls("NSURLRequest"), "requestWithURL:", Id, .{a.url(o.text(minted))})});
    try testWaitScript(other.web, "document.getElementById('notice')?.textContent === 'This conversation has ended.' && document.getElementById('input').disabled && document.querySelectorAll('.user').length === 0");
    // Closing a tab ends its chat: the answer nobody is reading is stopped rather than
    // finished, and the conversation it leaves behind still reopens.
    try perform(w, .palette);
    ui.native.textField(w.input).setText("a slow one, left unread");
    try w.search();
    try std.testing.expect(textCommand(w, ui.native.textField(w.input), .down));
    try w.activateResult(command);
    try std.testing.expectEqual(@as(usize, 3), w.tabs.items.len);
    const unread = w.tabs.items[2];
    const provisional = o.retain(unread.url);
    defer o.release(provisional);
    try testWaitScript(unread.web, "document.getElementById('send').classList.contains('stop') && [...document.querySelectorAll('.assistant')].at(-1)?.textContent.includes('tick')");
    const renamed = model.now() + 10;
    while (eq(unread.url, provisional) and model.now() < renamed) pump();
    try std.testing.expect(!eq(unread.url, provisional));
    const unread_address = o.retain(unread.url);
    defer o.release(unread_address);
    try w.store.close(unread.id);
    try w.sync();
    try std.testing.expectEqual(@as(usize, 2), w.tabs.items.len);
    const record = send(send(send(profile, "path", Id, .{}), "stringByAppendingPathComponent:", Id, .{str("Agent/workspace/fake-codex-threads")}), "stringByAppendingPathComponent:", Id, .{send(send(a.url(o.text(unread_address)), "lastPathComponent", Id, .{}), "stringByAppendingPathExtension:", Id, .{str("json")})});
    const stopped = model.now() + 15;
    var interrupted = false;
    while (!interrupted and model.now() < stopped) {
        pump();
        const saved = send(o.cls("NSString"), "stringWithContentsOfFile:encoding:error:", Id, .{ record, @as(usize, 4), @as(Id, null) });
        interrupted = saved != null and send(saved, "containsString:", bool, .{str("\"interrupted\"")});
    }
    try std.testing.expect(interrupted);
    send(other.web, "loadRequest:", void, .{send(o.cls("NSURLRequest"), "requestWithURL:", Id, .{a.url(o.text(unread_address))})});
    try testWaitScript(other.web, try std.fmt.bufPrint(&buffer, "{s} && document.getElementById('notice').hidden && document.querySelector('.user .bubble')?.textContent === 'a slow one, left unread' && /^(tick ?)+$/.test([...document.querySelectorAll('.assistant')].at(-1)?.textContent ?? '')", .{settled}));
    try std.testing.expect(origami_test_desktop_isolated());

    // -Dsnapshot=<path> saves the palette row and the chat page, light and dark.
    if (getenv("ORIGAMI_SNAPSHOT")) |path| {
        send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 800 }});
        w.layout();
        try perform(w, .palette);
        ui.native.textField(w.input).setText("how do I read a file in zig (showcase)");
        try w.search();
        try std.testing.expect(textCommand(w, ui.native.textField(w.input), .down));
        try snapshot(w, try std.fmt.bufPrint(&buffer, "{s}.agent-palette.png", .{std.mem.span(path)}));
        try w.activateResult(0);
        try testWaitScript(tab.web, try std.fmt.bufPrint(&buffer, "{s} && document.querySelector('.assistant table') !== null", .{settled}));
        // A hidden window draws no frames, so entry transitions would never finish.
        o.release(try testJavaScript(tab.web, "document.styleSheets[0].insertRule('* { transition: none !important; }', document.styleSheets[0].cssRules.length); true"));
        for ([_][2][]const u8{ .{ "NSAppearanceNameAqua", "light" }, .{ "NSAppearanceNameDarkAqua", "dark" } }) |look_| {
            send(w.native, "setAppearance:", void, .{send(o.cls("NSAppearance"), "appearanceNamed:", Id, .{str(look_[0])})});
            try testWaitScript(tab.web, if (std.mem.eql(u8, look_[1], "dark")) "matchMedia('(prefers-color-scheme: dark)').matches" else "!matchMedia('(prefers-color-scheme: dark)').matches");
            for ([_][2][]const u8{ .{ "0", "top" }, .{ "end", "bottom" } }) |position| {
                o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&buffer, "document.getElementById('scroller').scrollTop = {s}; true", .{if (std.mem.eql(u8, position[1], "top")) "0" else "document.getElementById('scroller').scrollHeight"})));
                for (0..20) |_| pump();
                try std.testing.expect(origami_test_web_png(tab.web, str(try std.fmt.bufPrint(&buffer, "{s}.agent-chat-{s}-{s}.png", .{ std.mem.span(path), look_[1], position[1] }))));
            }
        }
        // The model picker, open.
        o.release(try testJavaScript(tab.web, "document.getElementById('model').click(); true"));
        try testWaitScript(tab.web, "document.getElementById('models').matches(':popover-open')");
        for (0..20) |_| pump();
        try std.testing.expect(origami_test_web_png(tab.web, str(try std.fmt.bufPrint(&buffer, "{s}.agent-chat-picker.png", .{std.mem.span(path)}))));
        o.release(try testJavaScript(tab.web, "document.getElementById('models').hidePopover(); true"));
        // Mid-answer: the stop button, the streaming dot and work in progress.
        o.release(try testJavaScript(tab.web, "document.getElementById('input').value = 'a slow one'; document.getElementById('input').dispatchEvent(new Event('input')); document.getElementById('composer').requestSubmit(); true"));
        try testWaitScript(tab.web, "document.getElementById('send').classList.contains('stop') && [...document.querySelectorAll('.assistant')].at(-1).textContent.includes('tick tick')");
        try std.testing.expect(origami_test_web_png(tab.web, str(try std.fmt.bufPrint(&buffer, "{s}.agent-chat-streaming.png", .{std.mem.span(path)}))));
        o.release(try testJavaScript(tab.web, "document.getElementById('composer').requestSubmit(); true"));
        try testWaitScript(tab.web, settled);
    }
}
extern "c" fn origami_test_web_png(Id, Id) bool;
fn sidebarSnapshot(w: *Window, suffix: []const u8) !void {
    const path = getenv("ORIGAMI_SNAPSHOT") orelse return;
    var file: [4096]u8 = undefined;
    const frame = send(w.root, "superview", Id, .{});
    const region = o.rect(0, 0, app.content_inset + w.sidebarWidth(), 225);
    const rect = send(frame, "convertRect:fromView:", o.Rect, .{ region, w.root });
    try snapshotRegion(frame, rect, try std.fmt.bufPrint(&file, "{s}.{s}.png", .{ std.mem.span(path), suffix }));
}

fn checkSidebarHover(w: *Window, button: Id, suffix: []const u8) !void {
    send(button, "mouseEntered:", void, .{@as(Id, null)});
    defer send(button, "mouseExited:", void, .{@as(Id, null)});
    const hover = send(button, "hoverBackground", Id, .{});
    try std.testing.expect(hover != null and !send(hover, "isHidden", bool, .{}));
    try std.testing.expect(eq(send(button, "contentTintColor", Id, .{}), native_ui.color("labelColor")));
    const rect = v(hover).frame();
    const bounds = native_ui.bounds(button);
    try std.testing.expectEqual(bounds.size.width, 2 * rect.origin.x + rect.size.width);
    try std.testing.expectEqual(bounds.size.height, 2 * rect.origin.y + rect.size.height);
    try sidebarSnapshot(w, suffix);
}

test "vertical sidebar reload stops the selected tab while it is loading" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const w = try makeWindow(null, null);
    defer closeWindow(w);
    try w.setVerticalTabs(true);
    const tab = w.selected().?;
    const toolbar = w.sidebar_toolbar.?;
    const button = ui.native.id(toolbar.reload);
    const frame = toolbar.reload.view().frame();
    try std.testing.expectEqual(toolbar.bar.frame().size.height, 2 * frame.origin.y + frame.size.height);
    var buffer: [128]u8 = undefined;
    const url = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading", .{port}));
    const release = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/tab-loading-release", .{port}));
    defer _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{release});

    // Let the first visit finish normally. On reload, only Stop can end
    // the held request before the fixture's ten-second timeout.
    for ([_]bool{ false, true }) |reload| {
        const previous = tab.visit;
        if (reload) try testClick(button) else try load(w, tab, url);
        const deadline = model.now() + 6;
        while ((tab.visit == previous or !eqText(send(button, "toolTip", Id, .{}), "Stop Loading")) and model.now() < deadline) pump();
        try std.testing.expect(tab.visit != null and tab.visit != previous);
        try std.testing.expect(send(tab.web, "isLoading", bool, .{}));
        try std.testing.expectEqualStrings("Stop Loading", o.text(send(button, "accessibilityLabel", Id, .{})));
        try std.testing.expectEqualStrings("Stop Loading", o.text(send(button, "toolTip", Id, .{})));
        if (reload) {
            try perform(w, .new_tab);
            try std.testing.expect(!send(button, "isEnabled", bool, .{}));
            try std.testing.expectEqualStrings("Reload", o.text(send(button, "accessibilityLabel", Id, .{})));
            try perform(w, .previous_tab);
            try std.testing.expect(w.selected() == tab and send(button, "isEnabled", bool, .{}));
            try std.testing.expectEqualStrings("Stop Loading", o.text(send(button, "accessibilityLabel", Id, .{})));
            try checkSidebarHover(w, button, "stop");
            try testClick(button);
        } else {
            _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{release});
        }
        const settled = model.now() + 3;
        while ((send(tab.web, "isLoading", bool, .{}) or !eqText(send(button, "toolTip", Id, .{}), "Reload")) and model.now() < settled) pump();
        try std.testing.expect(!send(tab.web, "isLoading", bool, .{}));
        try std.testing.expect(send(button, "isEnabled", bool, .{}));
        try std.testing.expectEqualStrings("Reload", o.text(send(button, "accessibilityLabel", Id, .{})));
        try std.testing.expectEqualStrings("Reload", o.text(send(button, "toolTip", Id, .{})));
    }
}

test "vertical sidebar address opens the full URL and navigation buttons follow WebKit history" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const w = try makeWindow(null, null);
    defer closeWindow(w);
    try w.setVerticalTabs(true);
    const toolbar = w.sidebar_toolbar.?;
    const back = ui.native.id(toolbar.back);
    const forward = ui.native.id(toolbar.forward);
    const reload = ui.native.id(toolbar.reload);
    const glyph = ui.native.id(toolbar.glyph);
    const search_frame = toolbar.label.view().frame();
    try std.testing.expect(!send(glyph, "isHidden", bool, .{}));
    for ([_]Id{ back, forward, reload }) |button| {
        try std.testing.expect(!send(button, "isEnabled", bool, .{}));
        const hover = send(button, "hoverBackground", Id, .{});
        send(button, "mouseEntered:", void, .{@as(Id, null)});
        defer send(button, "mouseExited:", void, .{@as(Id, null)});
        try std.testing.expect(send(hover, "isHidden", bool, .{}));
        // History and tab changes can enable or disable a stationary pointer's target.
        send(button, "setEnabled:", void, .{true});
        try std.testing.expect(!send(hover, "isHidden", bool, .{}));
        send(button, "setEnabled:", void, .{false});
        try std.testing.expect(send(hover, "isHidden", bool, .{}));
    }

    // Two loopback hosts make a stale address visible after each history move.
    var buffer: [128]u8 = undefined;
    const one = a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/one", .{port}));
    const two = a.url(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/two", .{port}));
    const tab = w.selected().?;
    try load(w, tab, one);
    const first = try waitForVisit(tab, null);
    try std.testing.expect(send(glyph, "isHidden", bool, .{}));
    const domain_frame = toolbar.label.view().frame();
    try std.testing.expect(domain_frame.origin.x < search_frame.origin.x);
    try std.testing.expectEqual(search_frame.origin.x + search_frame.size.width, domain_frame.origin.x + domain_frame.size.width);
    w.layout();
    try std.testing.expectEqual(domain_frame, toolbar.label.view().frame());
    try std.testing.expect(send(reload, "isEnabled", bool, .{}));
    try std.testing.expect(!send(back, "isEnabled", bool, .{}));
    try load(w, tab, two);
    _ = try waitForVisit(tab, first);
    try std.testing.expect(send(back, "isEnabled", bool, .{}));
    try std.testing.expect(!send(forward, "isEnabled", bool, .{}));
    try testClick(back);
    try waitForPath(tab.web, "/one");
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buffer, "127.0.0.1:{d}", .{port}), toolbar.label.text());
    try std.testing.expect(!send(back, "isEnabled", bool, .{}));
    try std.testing.expect(send(forward, "isEnabled", bool, .{}));
    try checkSidebarHover(w, forward, "forward");
    try testClick(forward);
    try waitForPath(tab.web, "/two");
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buffer, "localhost:{d}", .{port}), toolbar.label.text());
    try std.testing.expect(!send(forward, "isEnabled", bool, .{}));
    try testClick(ui.native.id(toolbar.address));
    try std.testing.expect(w.input != null and !w.palette_embedded);
    try std.testing.expectEqualStrings(a.absolute(two), ui.native.textField(w.input).text());
    w.dismissPalette();
    const visit = tab.visit;
    try testClick(reload);
    _ = try waitForVisit(tab, visit);
    try std.testing.expectEqualStrings(a.absolute(two), o.text(tab.url));
    try sidebarSnapshot(w, "web");
    try checkSidebarHover(w, back, "back");
    try checkSidebarHover(w, reload, "reload");

    try perform(w, .settings);
    try std.testing.expectEqualStrings("origami://settings", toolbar.label.text());
    try std.testing.expect(!send(glyph, "isHidden", bool, .{}));
    try std.testing.expectEqual(search_frame, toolbar.label.view().frame());
    try std.testing.expect(!send(back, "isEnabled", bool, .{}));
    try std.testing.expect(!send(forward, "isEnabled", bool, .{}));
    try sidebarSnapshot(w, "settings");

    // At minimum width Private moves below the arrows and above the field.
    const private = try makeWindowMode(null, null, true, .private, null);
    defer closeWindow(private);
    origami_sidebar_resize(w.native, 10, true);
    const controls = private.sidebar_toolbar.?;
    const badge = v(private.private_badge).frame();
    const next = controls.forward.view().frame();
    try std.testing.expect(next.origin.x + next.size.width <= controls.root.frame().size.width);
    try std.testing.expect(next.origin.y + next.size.height <= badge.origin.y);
    try std.testing.expect(badge.origin.y + badge.size.height <= controls.bar.frame().origin.y);
    try sidebarSnapshot(private, "private");

    // Changing one private preference keeps the session's original layout
    // even after the regular window has switched back to horizontal tabs.
    try w.setVerticalTabs(false);
    try patchSettings(w, testSettingsPatch("tabs.navigationButtons", j.boolean(false)));
    try patchSettings(private, testSettingsPatch("tabs.addressBar", j.boolean(false)));
    try std.testing.expect(private.vertical_tabs and private.navigation_buttons and !private.address_bar);
    try std.testing.expect(!w.vertical_tabs and !w.navigation_buttons and w.address_bar);
    const child = try private.childWindow(null, true);
    defer closeWindow(child);
    try std.testing.expect(child.vertical_tabs and child.navigation_buttons and !child.address_bar);
    try std.testing.expect(origami_test_desktop_isolated());
}

/// Waits until the tab is on its way to `path`, then long enough for Origami
/// to have heard of it: address changes reach it a turn of the run loop later.
fn waitForDeparture(tab: *Tab, path: []const u8) !void {
    const deadline = model.now() + 8;
    while (!eqText(send(send(tab.web, "URL", Id, .{}), "path", Id, .{}), path) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings(path, o.text(send(send(tab.web, "URL", Id, .{}), "path", Id, .{})));
    const settled = model.now() + 0.3;
    while (model.now() < settled) pump();
    try std.testing.expect(send(tab.web, "isLoading", bool, .{}));
}
/// The tab `w` gained since `known` was copied from its tabs.
fn openedTab(w: *Window, known: []const *Tab) !*Tab {
    const deadline = model.now() + 8;
    while (w.tabs.items.len == known.len and model.now() < deadline) pump();
    for (w.tabs.items) |tab| if (std.mem.indexOfScalar(*Tab, known, tab) == null) return tab;
    return error.NoTabOpened;
}

test "a tab shows where it is going only when the user sent it there" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    // One address accepts connections and never answers, so a navigation to it
    // stays on its way; the other refuses them, so a navigation to it fails.
    const c = std.c;
    var length: c.socklen_t = @sizeOf(c.sockaddr.in);
    var ports: [2]u16 = undefined;
    var sockets: [2]c_int = undefined;
    for (&ports, &sockets) |*bound, *socket| {
        socket.* = c.socket(c.AF.INET, c.SOCK.STREAM, c.IPPROTO.TCP);
        var address: c.sockaddr.in = .{ .port = 0, .addr = @bitCast([4]u8{ 127, 0, 0, 1 }) };
        try std.testing.expect(c.bind(socket.*, @ptrCast(&address), length) == 0 and c.getsockname(socket.*, @ptrCast(&address), &length) == 0);
        bound.* = std.mem.bigToNative(u16, address.port);
    }
    try std.testing.expectEqual(@as(c_int, 0), c.listen(sockets[0], 16));
    defer _ = std.c.close(sockets[0]);
    _ = std.c.close(sockets[1]);
    const silent = ports[0];
    const refusing = ports[1];

    var home_buffer: [96]u8 = undefined;
    const home = try std.fmt.bufPrint(&home_buffer, "http://127.0.0.1:{d}/ui-check", .{port});
    var site_buffer: [32]u8 = undefined;
    const site = try std.fmt.bufPrint(&site_buffer, "127.0.0.1:{d}", .{port});
    var silent_buffer: [32]u8 = undefined;
    const silent_site = try std.fmt.bufPrint(&silent_buffer, "localhost:{d}", .{silent});
    const w = try makeWindowWithInitial(null, a.url(home), true);
    defer closeWindow(w);
    try w.setVerticalTabs(true);
    const toolbar = w.sidebar_toolbar.?;
    const tab = w.selected().?;
    try waitForPath(tab.web, "/ui-check");
    try std.testing.expectEqualStrings(site, toolbar.label.text());
    var script: [256]u8 = undefined;
    var buffer: [96]u8 = undefined;

    // A page that sends itself somewhere stays on screen until that place
    // answers, so the tab keeps saying where the page on screen came from.
    o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&script, "location.href='http://localhost:{d}/elsewhere'; 1", .{silent})));
    try waitForDeparture(tab, "/elsewhere");
    try std.testing.expectEqualStrings(home, o.text(tab.url));
    try std.testing.expectEqualStrings(site, toolbar.label.text());

    // Where the user sends the tab shows at once.
    var chosen_buffer: [64]u8 = undefined;
    const chosen = try std.fmt.bufPrint(&chosen_buffer, "http://localhost:{d}/chosen", .{silent});
    try load(w, tab, a.url(chosen));
    try waitForDeparture(tab, "/chosen");
    try std.testing.expectEqualStrings(chosen, o.text(tab.url));
    try std.testing.expectEqualStrings(silent_site, toolbar.label.text());
    // The page cannot borrow that: its own navigation shows the page again,
    // even when it overtakes the user's on the way to the very same address.
    o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&script, "location.href='{s}'; 1", .{chosen})));
    const overtaken = model.now() + 8;
    while (tab.direction != null and model.now() < overtaken) pump();
    try std.testing.expect(tab.direction == null);
    try waitForDeparture(tab, "/chosen");
    try std.testing.expectEqualStrings(home, o.text(tab.url));
    try std.testing.expectEqualStrings(site, toolbar.label.text());

    // Stopping a navigation the user started returns to the page that is still there.
    try perform(w, .stop);
    try load(w, tab, a.url(chosen));
    try waitForDeparture(tab, "/chosen");
    try std.testing.expectEqualStrings(silent_site, toolbar.label.text());
    try perform(w, .stop);
    const stopped = model.now() + 8;
    while ((send(tab.web, "isLoading", bool, .{}) or tab.direction != null) and model.now() < stopped) pump();
    try std.testing.expect(tab.direction == null);
    try std.testing.expectEqualStrings(home, o.text(tab.url));
    try std.testing.expectEqualStrings(site, toolbar.label.text());
    // WebKit can also start a page's navigation in place of the user's without
    // the tab ever pausing in between. Deliver such a start as WebKit does.
    try load(w, tab, a.url(chosen));
    try waitForDeparture(tab, "/chosen");
    try std.testing.expect(tab.direction != null);
    const other = o.new("NSObject");
    defer o.release(other);
    send(app.delegate, "webView:didStartProvisionalNavigation:", void, .{ tab.web, other });
    try std.testing.expect(tab.direction == null);
    try std.testing.expectEqualStrings(home, o.text(tab.url));
    try std.testing.expectEqualStrings(site, toolbar.label.text());
    try perform(w, .stop);

    // An address that fails keeps showing while Origami's error page for it
    // replaces the page, whoever asked for it.
    const failing = try std.fmt.bufPrint(&buffer, "http://localhost:{d}/failing", .{refusing});
    try load(w, tab, a.url(failing));
    const failed = model.now() + 8;
    while ((send(tab.web, "isLoading", bool, .{}) or !std.mem.eql(u8, a.absolute(send(tab.web, "_committedURL", Id, .{})), failing)) and model.now() < failed) {
        try std.testing.expectEqualStrings(failing, o.text(tab.url));
        pump();
    }
    try std.testing.expectEqualStrings(failing, a.absolute(send(tab.web, "_committedURL", Id, .{})));
    try std.testing.expectEqualStrings(failing, o.text(tab.url));
    try std.testing.expect(tab.direction == null);
    try load(w, tab, a.url(home));
    try waitForPath(tab.web, "/ui-check");
    const unreachable_address = try std.fmt.bufPrint(&buffer, "http://localhost:{d}/unreachable", .{refusing});
    o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&script, "location.href='{s}'; 1", .{unreachable_address})));
    const replaced = model.now() + 8;
    while ((send(tab.web, "isLoading", bool, .{}) or !std.mem.eql(u8, a.absolute(send(tab.web, "_committedURL", Id, .{})), unreachable_address)) and model.now() < replaced) pump();
    try std.testing.expectEqualStrings(unreachable_address, o.text(tab.url));

    // Back is the user's own navigation, and its record ends when the page arrives.
    try load(w, tab, a.url(home));
    try waitForPath(tab.web, "/ui-check");
    try perform(w, .back);
    try std.testing.expect(tab.direction != null);
    const returned = model.now() + 8;
    while ((send(tab.web, "isLoading", bool, .{}) or tab.direction != null) and model.now() < returned) pump();
    try std.testing.expect(tab.direction == null);
    try load(w, tab, a.url(home));
    try waitForPath(tab.web, "/ui-check");

    // History does not record where the tab is going before it gets there
    // either: a visit the page adds meanwhile is a visit to the page.
    try load(w, tab, a.url(chosen));
    try waitForDeparture(tab, "/chosen");
    const visit = tab.visit;
    o.release(try testJavaScript(tab.web, "history.pushState(null, '', '/pushed'); 1"));
    const recorded = model.now() + 8;
    while (tab.visit == visit and model.now() < recorded) pump();
    try std.testing.expect(tab.visit != null and tab.visit != visit);
    var pushed: [96]u8 = undefined;
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&pushed, "http://127.0.0.1:{d}/pushed", .{port}), o.text(try w.store.db.string("SELECT url FROM visits WHERE id=?", &.{.{ .integer = tab.visit.? }})));
    try std.testing.expectEqualStrings(chosen, o.text(tab.url));
    try perform(w, .stop);

    // A page an opener can write into is no different: sent somewhere that
    // never answers, it still says it is the empty page the opener made.
    const preferences = send(send(tab.web, "configuration", Id, .{}), "preferences", Id, .{});
    send(preferences, "setJavaScriptCanOpenWindowsAutomatically:", void, .{true});
    var known: [4]*Tab = undefined;
    @memcpy(known[0..w.tabs.items.len], w.tabs.items);
    o.release(try testJavaScript(tab.web, "window.empty=window.open(''); empty.document.body.textContent='written by the opener'; 1"));
    const empty = try openedTab(w, known[0..1]);
    o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&script, "empty.location.href='http://localhost:{d}/from-empty'; 1", .{silent})));
    try waitForDeparture(empty, "/from-empty");
    try std.testing.expectEqualStrings("about:blank", o.text(empty.url));
    // A tab opened straight onto an address has no page of its own to show, and
    // stays hidden until it has one, so it can say where it is going.
    @memcpy(known[0..w.tabs.items.len], w.tabs.items);
    o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&script, "window.direct=window.open('http://localhost:{d}/opened'); direct.document.body.textContent='written by the opener'; 1", .{silent})));
    const opened = try openedTab(w, known[0..2]);
    try waitForDeparture(opened, "/opened");
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/opened", .{silent}), o.text(opened.url));
    try std.testing.expectEqual(@as(f64, 0), send(opened.web, "alphaValue", f64, .{}));
    try std.testing.expect(send(opened.web, "_committedURL", Id, .{}) == null);
    // While it says where it is going, nothing in it may ask the user
    // anything: the document in it is the opener's, not that address's.
    try w.store.select(opened.id);
    try w.sync();
    try std.testing.expect(w.selected() == opened and opened.awaitsPage());
    try std.testing.expectEqualStrings(silent_site, toolbar.label.text());
    var early = PermissionReply{};
    origami_test_permission_call(opened.web, a.url("https://permissions.origami.test"), null, 0, &early, permissionReplied);
    try early.expect(2);
    for ([_]isize{ 0, 1, 2 }) |kind| {
        var refused = PermissionReply{};
        origami_test_message_call(opened.web, a.url(home), true, kind, &refused, permissionReplied);
        try refused.expect(0);
    }
    try std.testing.expect(w.dialog == null);

    // The opener can end that navigation. The tab stops saying where it was
    // going as soon as it is not going there.
    o.release(try testJavaScript(tab.web, "direct.stop(); 1"));
    const ended = model.now() + 8;
    while (!eqText(opened.url, "about:blank") and model.now() < ended) pump();
    try std.testing.expectEqualStrings("about:blank", o.text(opened.url));
    try std.testing.expectEqualStrings("about:blank", toolbar.label.text());
    try std.testing.expectEqualStrings("about:blank", o.text(try w.store.db.string("SELECT url FROM tabs WHERE id=?", &.{value(opened.id)})));

    // It can also write a page of its own into a tab it opened and stopped,
    // which brings the tab on screen: as the empty page the opener wrote
    // into, not as the address it was opened onto.
    @memcpy(known[0..w.tabs.items.len], w.tabs.items);
    o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&script, "window.taken=window.open('http://localhost:{d}/taken'); 1", .{silent})));
    const taken = try openedTab(w, known[0..3]);
    try waitForDeparture(taken, "/taken");
    try w.store.select(taken.id);
    try w.sync();
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/taken", .{silent}), o.text(taken.url));
    o.release(try testJavaScript(tab.web, "taken.stop(); 1"));
    const halted = model.now() + 8;
    while (!eqText(taken.url, "about:blank") and model.now() < halted) pump();
    try std.testing.expectEqualStrings("about:blank", o.text(taken.url));
    try std.testing.expectEqual(@as(f64, 0), send(taken.web, "alphaValue", f64, .{}));
    // Enough of a page for WebKit to count it as one worth showing.
    o.release(try testJavaScript(tab.web, "taken.document.body.innerHTML='<h1>Sign in</h1><div style=\"width:400px;height:300px;background:teal\"></div><p>'+'written by the opener '.repeat(40)+'</p>'; 1"));
    const presented = model.now() + 8;
    while (send(taken.web, "alphaValue", f64, .{}) == 0 and model.now() < presented) pump();
    try std.testing.expectEqual(@as(f64, 1), send(taken.web, "alphaValue", f64, .{}));
    try std.testing.expectEqualStrings("about:blank", o.text(taken.url));
    try std.testing.expectEqualStrings("about:blank", toolbar.label.text());
    // What it asks now is asked in the name of the page that wrote it.
    o.release(try testJavaScript(tab.web, "taken.setTimeout(() => taken.prompt('Enter your password'), 0); 1"));
    const asked = try testDialog(w, taken, .prompt);
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}", .{port}), o.text(asked.origin));
    try std.testing.expect(panelShows(w.surface, o.text(asked.origin)));
    w.finishDialog(false);
    // Sent on to an address that never answers, it is on screen already and
    // keeps saying what it shows.
    o.release(try testJavaScript(tab.web, try std.fmt.bufPrint(&script, "taken.location.href='http://localhost:{d}/again'; 1", .{silent})));
    try waitForDeparture(taken, "/again");
    try std.testing.expectEqualStrings("about:blank", o.text(taken.url));
    try std.testing.expectEqualStrings("about:blank", toolbar.label.text());
    try std.testing.expect(send(taken.web, "_committedURL", Id, .{}) == null);
}

test "the controls stand before horizontal tabs and give way as the window narrows" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    defer closeWindow(w);
    for (0..3) |_| _ = try w.store.add(.web, null, true);
    try w.sync();
    const toolbar = w.sidebar_toolbar.?;
    try std.testing.expect(!w.vertical_tabs and !send(ui.native.id(toolbar.root), "isHidden", bool, .{}));
    for ([_]struct { window: f64, field: f64 }{ .{ .window = 1180, .field = 240 }, .{ .window = 900, .field = 225 }, .{ .window = 680, .field = 160 } }) |size| {
        send(w.native, "setContentSize:", void, .{o.Size{ .width = size.window, .height = 480 }});
        // Back and Forward follow the window's buttons, then the field, as high as a tab.
        try std.testing.expectEqual(o.rect(82, 6, 28, 28), toolbar.back.view().frame());
        try std.testing.expectEqual(o.rect(110, 6, 28, 28), toolbar.forward.view().frame());
        const bar = toolbar.bar.frame();
        try std.testing.expectEqual(o.rect(140, 5, size.field, 30), bar);
        const reload = toolbar.reload.view().frame();
        try std.testing.expectEqual(bar.size.height, 2 * reload.origin.y + reload.size.height);
        try std.testing.expectEqual(toolbar.address.view().frame().size.width, reload.origin.x);
        // The tabs start where the field ends, and every one of them still fits.
        const strip = v(w.strip).frame();
        try std.testing.expectEqual(bar.origin.x + bar.size.width + 6, strip.origin.x);
        try std.testing.expectEqual(size.window - 12, strip.origin.x + strip.size.width);
        try expectFittingTabs(w);
    }
    // A click on the field opens the address, as it does in the sidebar.
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 480 }});
    w.dismissPalette();
    try testClick(ui.native.id(toolbar.address));
    try std.testing.expect(w.input != null);
    w.dismissPalette();

    // New Tab hovers as Back and Forward do: the same square, around its symbol and level with theirs.
    const plus = ui.native.id(w.new_tab_button.?);
    const back_square = send(ui.native.id(toolbar.back), "hoverBackground", Id, .{});
    {
        const square = send(plus, "hoverBackground", Id, .{});
        try std.testing.expect(square != null and square == w.new_tab_hover and send(square, "isHidden", bool, .{}));
        send(plus, "mouseEntered:", void, .{@as(Id, null)});
        try std.testing.expect(!send(square, "isHidden", bool, .{}));
        const around = v(square).frame();
        const symbol = w.new_tab_icon.?.view().frame();
        try std.testing.expectEqual(v(back_square).frame().size, around.size);
        try std.testing.expectEqual(symbol.origin.x + symbol.size.width / 2, around.origin.x + around.size.width / 2);
        try std.testing.expectEqual(symbol.origin.y + symbol.size.height / 2, around.origin.y + around.size.height / 2);
        const in_window = send(w.root, "convertRect:fromView:", o.Rect, .{ around, plus });
        const back_in_window = send(w.root, "convertRect:fromView:", o.Rect, .{ v(back_square).frame(), ui.native.id(toolbar.back) });
        try std.testing.expectEqual(back_in_window.origin.y, in_window.origin.y);
        // A click on the square is a click on the button.
        try testClick(plus);
        try std.testing.expectEqual(@as(usize, 5), w.tabs.items.len);
        w.dismissPalette();
        send(plus, "mouseExited:", void, .{@as(Id, null)});
        try std.testing.expect(send(square, "isHidden", bool, .{}));
    }
    // With vertical tabs the row's backdrop takes its place; the square returns with the strip, uncut.
    try w.setVerticalTabs(true);
    try std.testing.expectEqual(native_ui.bounds(plus).size, v(w.new_tab_hover).frame().size);
    try w.setVerticalTabs(false);
    try std.testing.expectEqual(v(back_square).frame().size, v(w.new_tab_hover).frame().size);
    try std.testing.expectEqual(w.new_tab_hover, send(plus, "hoverBackground", Id, .{}));
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    try regionGolden(w, o.rect(0, 0, 680, 40), "new-tab-hover", plus);
    send(plus, "mouseExited:", void, .{@as(Id, null)});
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 480 }});

    // Each switch returns its room to the tabs.
    try patchSettings(w, testSettingsPatch("tabs.reloadButton", j.boolean(false)));
    try std.testing.expect(send(ui.native.id(toolbar.reload), "isHidden", bool, .{}));
    try std.testing.expectEqual(toolbar.bar.frame().size.width, toolbar.address.view().frame().size.width);
    try patchSettings(w, testSettingsPatch("tabs.navigationButtons", j.boolean(false)));
    try std.testing.expect(send(ui.native.id(toolbar.back), "isHidden", bool, .{}) and send(ui.native.id(toolbar.forward), "isHidden", bool, .{}));
    try std.testing.expectEqual(o.rect(84, 5, 240, 30), toolbar.bar.frame());
    try std.testing.expectEqual(@as(f64, 84 + 240 + 6), v(w.strip).frame().origin.x);
    try patchSettings(w, testSettingsPatch("tabs.addressBar", j.boolean(false)));
    try std.testing.expect(send(ui.native.id(toolbar.bar), "isHidden", bool, .{}));
    try std.testing.expectEqual(@as(f64, 82), v(w.strip).frame().origin.x);
    try patchSettings(w, testSettingsPatch("tabs.navigationButtons", j.boolean(true)));
    try std.testing.expectEqual(@as(f64, 82 + 56), v(w.strip).frame().origin.x);
    try expectFittingTabs(w);
    try patchSettings(w, testSettingsPatch("tabs.addressBar", j.boolean(true)));
    try patchSettings(w, testSettingsPatch("tabs.reloadButton", j.boolean(true)));
    try std.testing.expectEqual(o.rect(140, 5, 240, 30), toolbar.bar.frame());

    // A popup window shows its own address in place of tabs and has no controls.
    const popup = try makeWindowConfigured(null, a.url("about:blank#popup"), true, .regular, w, .{ .popup = true });
    defer closeWindow(popup);
    popup.layout();
    try std.testing.expect(popup.sidebar_toolbar == null and popup.headerMenu(.{ .x = 100, .y = 20 }) == null);
    try std.testing.expect(origami_test_desktop_isolated());
}

test "the address field marks a page that came without encryption" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var buffer: [128]u8 = undefined;
    const w = try makeWindowWithInitial(null, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/one", .{port})), true);
    defer closeWindow(w);
    const tab = w.selected().?;
    try waitForPath(tab.web, "/one");
    // The pictures below show the tab too, so wait for its title.
    const titled = model.now() + 8;
    while (!eqText(tab.title, "One") and model.now() < titled) pump();
    try std.testing.expectEqualStrings("One", o.text(tab.title));
    const toolbar = w.sidebar_toolbar.?;
    const bar = ui.native.id(toolbar.bar);
    const glyph = ui.native.id(toolbar.glyph);
    const note = ui.native.id(toolbar.note);
    const address = ui.native.id(toolbar.address);
    // A server on this Mac is reached without a network in between: no mark.
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buffer, "127.0.0.1:{d}", .{port}), toolbar.label.text());
    try std.testing.expect(send(glyph, "isHidden", bool, .{}) and send(note, "isHidden", bool, .{}) and !send(bar, "warned", bool, .{}));

    // Show the tab at addresses no test may load: the field reads the tab's address.
    const Shown = struct {
        fn at(window: *Window, shown: *Tab, text: []const u8) void {
            o.release(shown.url);
            shown.url = o.retain(str(text));
            window.updateWindowTitle();
        }
    };
    for ([_]bool{ false, true }) |vertical| {
        try w.setVerticalTabs(vertical);
        send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 480 }});
        Shown.at(w, tab, "https://example.org/forum/latest");
        try std.testing.expectEqualStrings("example.org", toolbar.label.text());
        try std.testing.expectEqualStrings("", toolbar.note.text());
        try std.testing.expect(send(glyph, "isHidden", bool, .{}) and send(note, "isHidden", bool, .{}) and !send(bar, "warned", bool, .{}));
        try std.testing.expectEqualStrings("example.org", o.text(send(address, "accessibilityValue", Id, .{})));
        const secure_label = toolbar.label.view().frame();

        // Over HTTP from another computer: a glyph, the words, a tinted field and the site's name.
        Shown.at(w, tab, "http://example.org/forum/latest");
        try std.testing.expectEqualStrings("example.org", toolbar.label.text());
        try std.testing.expectEqualStrings("Not Secure", toolbar.note.text());
        try std.testing.expect(!send(glyph, "isHidden", bool, .{}) and !send(note, "isHidden", bool, .{}) and send(bar, "warned", bool, .{}));
        try std.testing.expectEqualStrings("Not Secure, example.org", o.text(send(address, "accessibilityValue", Id, .{})));
        try std.testing.expect(std.mem.startsWith(u8, o.text(send(address, "toolTip", Id, .{})), "Not secure"));
        const words = toolbar.note.view().frame();
        const name = toolbar.label.view().frame();
        try std.testing.expect(words.origin.x >= toolbar.glyph.view().frame().origin.x + 16 and words.origin.x + words.size.width <= name.origin.x);
        try std.testing.expectEqual(secure_label.origin.x + secure_label.size.width, name.origin.x + name.size.width);
        if (getenv("ORIGAMI_SNAPSHOT")) |path| {
            var file: [4096]u8 = undefined;
            try snapshot(w, try std.fmt.bufPrint(&file, "{s}.not-secure-{s}.png", .{ std.mem.span(path), if (vertical) "vertical" else "horizontal" }));
        }
        if (vertical) try sidebarGolden(w, "address-not-secure-sidebar", null) else try stripGolden(w, "address-not-secure");

        // A long name keeps its letters: the words go, the glyph and the tint stay.
        Shown.at(w, tab, "http://accounts.department.university.example.org/sign-in");
        try std.testing.expectEqualStrings("Not Secure", toolbar.note.text());
        try std.testing.expect(!send(glyph, "isHidden", bool, .{}) and send(note, "isHidden", bool, .{}) and send(bar, "warned", bool, .{}));
        try std.testing.expectEqual(toolbar.glyph.view().frame().origin.x + 21, toolbar.label.view().frame().origin.x);
        try std.testing.expectEqualStrings("Not Secure, accounts.department.university.example.org", o.text(send(address, "accessibilityValue", Id, .{})));

        // This Mac's own names and a local file are not marked, whatever the layout.
        inline for (.{ "http://localhost:3000/", "http://app.localhost/", "http://127.0.0.2:8080/", "http://[::1]:8000/" }) |own| {
            Shown.at(w, tab, own);
            try std.testing.expect(send(glyph, "isHidden", bool, .{}) and send(note, "isHidden", bool, .{}) and !send(bar, "warned", bool, .{}));
        }
        Shown.at(w, tab, "file:///tmp/invoice.html");
        try std.testing.expectEqualStrings("invoice.html", toolbar.label.text());
        try std.testing.expect(!send(glyph, "isHidden", bool, .{}) and send(note, "isHidden", bool, .{}) and !send(bar, "warned", bool, .{}));
        try std.testing.expectEqualStrings("Open Location (⌘L)", o.text(send(address, "toolTip", Id, .{})));
    }
    try w.setVerticalTabs(false);
    // Beside horizontal tabs in a narrow window the field has no room for the words either.
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    Shown.at(w, tab, "http://example.org/forum/latest");
    try std.testing.expectEqual(@as(f64, 160), toolbar.bar.frame().size.width);
    try std.testing.expect(!send(glyph, "isHidden", bool, .{}) and send(note, "isHidden", bool, .{}) and send(bar, "warned", bool, .{}));
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 480 }});
    try std.testing.expect(!send(note, "isHidden", bool, .{}));
    try std.testing.expect(origami_test_desktop_isolated());
}

test "a popup window marks its address as the address field does" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const w = try makeWindow(null, null);
    defer closeWindow(w);
    const popup = try makeWindowConfigured(null, a.url("about:blank#popup"), true, .regular, w, .{ .popup = true });
    defer closeWindow(popup);
    send(popup.native, "setContentSize:", void, .{o.Size{ .width = 520, .height = 400 }});
    const tab = popup.selected().?;
    const settled = model.now() + 8;
    while (send(tab.web, "isLoading", bool, .{}) and model.now() < settled) pump();
    const header = &popup.popup_header.?;
    const marked = &popup.popup_mark.?;
    const sign = ui.native.id(marked.glyph);
    const words = ui.native.id(marked.note);
    try std.testing.expect(send(ui.native.id(marked.root), "isHidden", bool, .{}));
    try std.testing.expectEqual(@as(f64, 82), header.root.frame().origin.x);
    const end = header.root.frame().origin.x + header.root.frame().size.width;

    // Show the popup at addresses no test may load: the mark reads the tab's address.
    const Shown = struct {
        fn at(window: *Window, shown: *Tab, text: []const u8) void {
            o.release(shown.url);
            shown.url = o.retain(str(text));
            window.updateTabMetadata(shown);
        }
    };
    Shown.at(popup, tab, "https://example.org/sign-in");
    try std.testing.expect(send(ui.native.id(marked.root), "isHidden", bool, .{}));
    try std.testing.expectEqual(@as(f64, 82), header.root.frame().origin.x);

    // Over HTTP from another computer: the sign and the words, then the whole address.
    Shown.at(popup, tab, "http://example.org/sign-in");
    try std.testing.expect(!send(ui.native.id(marked.root), "isHidden", bool, .{}) and !send(sign, "isHidden", bool, .{}) and !send(words, "isHidden", bool, .{}));
    try std.testing.expectEqualStrings("Not Secure", marked.note.text());
    try std.testing.expectEqualStrings("http://example.org/sign-in", header.title.text());
    try std.testing.expectEqualStrings("Not Secure", o.text(send(ui.native.id(marked.root), "accessibilityLabel", Id, .{})));
    try std.testing.expectEqualStrings("Not secure: anyone on the network can read or change this page.", o.text(send(ui.native.id(marked.root), "toolTip", Id, .{})));
    const mark_frame = marked.root.frame();
    try std.testing.expectEqual(@as(f64, 82), mark_frame.origin.x);
    try std.testing.expectEqual(mark_frame.size.width, marked.note.view().frame().origin.x + marked.note.view().frame().size.width);
    try std.testing.expectEqual(mark_frame.origin.x + mark_frame.size.width + 6, header.root.frame().origin.x);
    try std.testing.expectEqual(end, header.root.frame().origin.x + header.root.frame().size.width);
    try stripGolden(popup, "popup-not-secure");

    // A popup as small as a page may ask for keeps the sign and gives the words' room to the address.
    send(popup.native, "setContentSize:", void, .{o.Size{ .width = 250, .height = 206 }});
    try std.testing.expect(!send(ui.native.id(marked.root), "isHidden", bool, .{}) and !send(sign, "isHidden", bool, .{}) and send(words, "isHidden", bool, .{}));
    try std.testing.expectEqual(@as(f64, 82 + 16 + 6), header.root.frame().origin.x);
    send(popup.native, "setContentSize:", void, .{o.Size{ .width = 520, .height = 400 }});
    try std.testing.expect(!send(words, "isHidden", bool, .{}));

    // This Mac's own names are not marked, and the address has the header to itself again.
    inline for (.{ "http://localhost:3000/", "http://127.0.0.2:8080/", "file:///tmp/invoice.html" }) |own| {
        Shown.at(popup, tab, own);
        try std.testing.expect(send(ui.native.id(marked.root), "isHidden", bool, .{}));
        try std.testing.expectEqual(@as(f64, 82), header.root.frame().origin.x);
    }

    // An address that does not load says so: the test server speaks only HTTP.
    var buffer: [64]u8 = undefined;
    const secure = try std.fmt.bufPrint(&buffer, "https://127.0.0.1:{d}/one", .{port});
    try load(popup, tab, a.url(secure));
    const failing = model.now() + 8;
    while ((marked.state != .failed or send(tab.web, "isLoading", bool, .{})) and model.now() < failing) pump();
    try std.testing.expectEqualStrings("Not loaded", marked.note.text());
    try std.testing.expect(!send(ui.native.id(marked.root), "isHidden", bool, .{}) and !send(words, "isHidden", bool, .{}));
    try std.testing.expectEqualStrings(secure, header.title.text());
    try std.testing.expectEqualStrings("This page did not load.", o.text(send(ui.native.id(marked.root), "toolTip", Id, .{})));
    // The page that loads takes the mark away.
    var plain_buffer: [64]u8 = undefined;
    try load(popup, tab, a.url(try std.fmt.bufPrint(&plain_buffer, "http://127.0.0.1:{d}/one", .{port})));
    try waitForPath(tab.web, "/one");
    const arrived = model.now() + 8;
    while (!send(ui.native.id(marked.root), "isHidden", bool, .{}) and model.now() < arrived) pump();
    try std.testing.expect(send(ui.native.id(marked.root), "isHidden", bool, .{}));
    try std.testing.expectEqual(@as(f64, 82), header.root.frame().origin.x);
    try std.testing.expect(origami_test_desktop_isolated());
}

test "a popup window shows the end of its site's name however long the address" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    // Where the site's name stands in an address, and which addresses have one.
    const Site = page_contents.Site;
    try std.testing.expectEqual(@as(?Site, .{ .authority = 8, .start = 8, .end = 19 }), page_contents.site("https://example.org/sign-in"));
    try std.testing.expectEqual(@as(?Site, .{ .authority = 7, .start = 7, .end = 23 }), page_contents.site("HTTP://example.org:8080?next=/"));
    try std.testing.expectEqual(@as(?Site, .{ .authority = 8, .start = 31, .end = 44 }), page_contents.site("https://accounts.example.com:x@attacker.test/"));
    try std.testing.expectEqual(@as(?Site, .{ .authority = 13, .start = 13, .end = 24 }), page_contents.site("blob:https://example.org/0b1f"));
    for ([_][]const u8{ "about:blank", "file:///tmp/invoice.html", "data:text/html,https://example.org/", "https:///path", "" }) |none|
        try std.testing.expectEqual(@as(?Site, null), page_contents.site(none));

    const w = try makeWindow(null, null);
    defer closeWindow(w);
    const popup = try makeWindowConfigured(null, a.url("about:blank#popup"), true, .regular, w, .{ .popup = true });
    defer closeWindow(popup);
    send(popup.native, "setContentSize:", void, .{o.Size{ .width = 520, .height = 400 }});
    const tab = popup.selected().?;
    const settled = model.now() + 8;
    while (send(tab.web, "isLoading", bool, .{}) and model.now() < settled) pump();
    const header = &popup.popup_header.?;
    const label = ui.native.id(header.title);
    const Shown = struct {
        fn at(window: *Window, shown: *Tab, text: []const u8) void {
            o.release(shown.url);
            shown.url = o.retain(str(text));
            window.updateTabMetadata(shown);
        }
    };
    const tail: usize = 4;
    const head: usize = 3;

    // An address whose site's name fits shows whole, and is cut at its end if at all.
    const long_path = "https://example.org/sign-in/with/a/path/that/is/far/too/long/to/show/in/the/header/of/a/popup/window";
    Shown.at(popup, tab, long_path);
    try std.testing.expectEqualStrings(long_path, header.title.text());
    try std.testing.expectEqual(tail, send(label, "lineBreakMode", usize, .{}));
    try std.testing.expectEqual(header.title_room, header.title.view().frame().size.width);

    // A name too long for the header would lose its end to that cut, and the
    // start that stayed would read as another site's. The name shows alone
    // and is cut at its start, within the part of the title that does not fade.
    const name = "accounts.example.com." ++ @as([80]u8, @splat('a')) ++ ".attacker.test";
    for ([_][]const u8{ "https://" ++ name ++ "/sign-in", "http://" ++ name, "blob:https://" ++ name ++ "/0b1f" }) |address| {
        Shown.at(popup, tab, address);
        try std.testing.expectEqualStrings(name, header.title.text());
        try std.testing.expectEqual(head, send(label, "lineBreakMode", usize, .{}));
        const width = header.title.view().frame().size.width;
        try std.testing.expect(width > 0 and width <= header.title_room and width <= 0.85 * (header.title_room + 40));
        // The whole address stays a pointer's rest away, and VoiceOver reads it.
        try std.testing.expectEqualStrings(address, o.text(send(ui.native.id(header.root), "toolTip", Id, .{})));
        try std.testing.expectEqualStrings(address, o.text(send(ui.native.id(header.root), "accessibilityLabel", Id, .{})));
    }
    // It stays so as the header's room changes, and a wide enough window shows the address whole again.
    send(popup.native, "setContentSize:", void, .{o.Size{ .width = 250, .height = 206 }});
    try std.testing.expectEqualStrings(name, header.title.text());
    try std.testing.expectEqual(head, send(label, "lineBreakMode", usize, .{}));
    const short = "https://example.org/sign-in";
    Shown.at(popup, tab, short);
    send(popup.native, "setContentSize:", void, .{o.Size{ .width = 520, .height = 400 }});
    try std.testing.expectEqualStrings(short, header.title.text());
    try std.testing.expectEqual(tail, send(label, "lineBreakMode", usize, .{}));
    try std.testing.expectEqual(header.title_room, header.title.view().frame().size.width);

    // A user name before the site's reads as a site's name too, and is left out.
    Shown.at(popup, tab, "https://accounts.example.com@attacker.test/sign-in");
    try std.testing.expectEqualStrings("https://attacker.test/sign-in", header.title.text());
    try std.testing.expectEqual(tail, send(label, "lineBreakMode", usize, .{}));
    // An address of no website is shown as it is, from its start.
    const data = "data:text/html,https://accounts.example.com/" ++ @as([120]u8, @splat('a'));
    Shown.at(popup, tab, data);
    try std.testing.expectEqualStrings(data, header.title.text());
    try std.testing.expectEqual(tail, send(label, "lineBreakMode", usize, .{}));
    try std.testing.expect(origami_test_desktop_isolated());
}

test "an address typed without a scheme is offered over HTTP when HTTPS fails for it" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);

    // What failed, and how, decides whether HTTP is worth offering.
    const Failure = struct {
        fn make(code: isize, address: []const u8) Id {
            const info = j.object();
            j.set(info, "NSErrorFailingURLStringKey", str(address));
            return send(o.cls("NSError"), "errorWithDomain:code:userInfo:", Id, .{ str("NSURLErrorDomain"), code, info });
        }
    };
    const typed = a.url("https://example.com:8443/a?x=1");
    for ([_]isize{ -1001, -1004, -1005, -1200, -1202 }) |code| {
        try std.testing.expectEqualStrings("http://example.com:8443/a?x=1", a.absolute(web_host.unencryptedAlternative(typed, Failure.make(code, "https://EXAMPLE.com:8443/a?x=1"))));
    }
    // WebKit spells the address it reports in its own way.
    try std.testing.expectEqualStrings("http://example.com", a.absolute(web_host.unencryptedAlternative(a.url("https://example.com"), Failure.make(-1004, "https://example.com/"))));
    try std.testing.expectEqualStrings("http://example.com:443/", a.absolute(web_host.unencryptedAlternative(a.url("https://example.com:443/"), Failure.make(-1004, "https://example.com/"))));
    // A site that cannot be found, a Mac that is offline and a stopped load would fare no better over HTTP.
    for ([_]isize{ -1003, -1009, -999, -1206 }) |code| try std.testing.expect(web_host.unencryptedAlternative(typed, Failure.make(code, "https://example.com:8443/a?x=1")) == null);
    // Another address failing, such as one the site redirected to, is not the one the user typed.
    for ([_][]const u8{ "https://www.example.com:8443/a?x=1", "https://example.com:8443/b?x=1", "https://example.com:8443/a?x=2", "https://example.com/a?x=1", "http://example.com:8443/a?x=1" }) |other| {
        try std.testing.expect(web_host.unencryptedAlternative(typed, Failure.make(-1004, other)) == null);
    }
    try std.testing.expect(web_host.unencryptedAlternative(null, Failure.make(-1004, "https://example.com:8443/a?x=1")) == null);
    try std.testing.expect(web_host.unencryptedAlternative(typed, null) == null);

    // Typed text without a scheme gets "https://", and its row remembers that it was Origami's choice.
    const w = try makeWindow(null, null);
    defer closeWindow(w);
    for ([_]struct { text: []const u8, address: []const u8, assumed: bool }{
        .{ .text = "example.com", .address = "https://example.com", .assumed = true },
        .{ .text = "https://example.com", .address = "https://example.com", .assumed = false },
        .{ .text = "http://example.com", .address = "http://example.com", .assumed = false },
    }) |case| {
        ui.native.textField(w.input).setText(case.text);
        try w.search();
        try std.testing.expectEqualStrings(case.address, o.text(w.results.items[0].address));
        try std.testing.expectEqual(case.assumed, w.results.items[0].assumed);
    }

    // The test server speaks only HTTP, so HTTPS to it fails as it does for an
    // old site. Stand in for the typing: such a row, at the server's address.
    var secure_buffer: [64]u8 = undefined;
    const secure = try std.fmt.bufPrint(&secure_buffer, "https://127.0.0.1:{d}/one", .{port});
    var plain_buffer: [64]u8 = undefined;
    const plain = try std.fmt.bufPrint(&plain_buffer, "http://127.0.0.1:{d}/one", .{port});
    var script: [256]u8 = undefined;
    const offered = try std.fmt.bufPrint(&script, "document.title === 'Unable to open this page' && document.readyState === 'complete' && !window.seen && document.querySelector('#unencrypted a').href === '{s}'", .{plain});
    for (w.results.items) |r| r.deinit();
    w.results.clearRetainingCapacity();
    try w.webSuggestion(0, "typed", a.url(secure), null);
    w.results.items[0].assumed = true;
    w.selection = 0;
    try w.activateResult(0);
    const tab = w.selected().?;
    try std.testing.expectEqualStrings(secure, a.absolute(tab.assumed));
    // Nothing loads over HTTP by itself: the error page asks.
    try testWaitScript(tab.web, offered);
    try std.testing.expectEqualStrings(secure, o.text(tab.url));
    const toolbar = w.sidebar_toolbar.?;
    try std.testing.expectEqualStrings("Not loaded", toolbar.note.text());
    try std.testing.expect(!send(ui.native.id(toolbar.glyph), "isHidden", bool, .{}) and !send(ui.native.id(toolbar.bar), "warned", bool, .{}));
    var site: [32]u8 = undefined;
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&site, "127.0.0.1:{d}", .{port}), toolbar.label.text());
    if (getenv("ORIGAMI_SNAPSHOT")) |path| {
        var file: [4096]u8 = undefined;
        try snapshot(w, try std.fmt.bufPrint(&file, "{s}.not-loaded.png", .{std.mem.span(path)}));
    }
    // The error page is no arrival: reloading it fails and asks again.
    o.release(try testJavaScript(tab.web, "window.seen = true; 1"));
    try perform(w, .reload);
    try testWaitScript(tab.web, offered);
    try std.testing.expect(tab.assumed != null);
    // The link is the answer. The page arrives over HTTP, and the question is behind the tab.
    o.release(try testJavaScript(tab.web, "document.querySelector('#unencrypted a').click(); 1"));
    try testWaitScript(tab.web, "location.protocol === 'http:' && document.readyState === 'complete' && !document.querySelector('#unencrypted')");
    const arrived = model.now() + 8;
    while ((tab.assumed != null or !eqText(tab.url, plain)) and model.now() < arrived) pump();
    try std.testing.expect(tab.assumed == null);
    try std.testing.expectEqualStrings(plain, o.text(tab.url));
    try std.testing.expectEqualStrings("", toolbar.note.text());

    // An address with a scheme of its own gets no offer, and neither does a failure after leaving the typed one.
    try load(w, tab, a.url(secure));
    try std.testing.expect(tab.assumed == null);
    try testWaitScript(tab.web, "document.title === 'Unable to open this page' && document.readyState === 'complete' && !document.querySelector('#unencrypted')");
    try std.testing.expectEqualStrings("Not loaded", toolbar.note.text());
    try std.testing.expect(origami_test_desktop_isolated());
}

test "the controls beside the tabs show the bar menu and palette switches both orientations" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    // Before horizontal tabs the controls are part of the bar; the tabs and the page are not.
    const strip_menu = send(w.strip_doc, "menu", Id, .{});
    const tabs_start = v(w.strip).frame().origin.x;
    try std.testing.expect(tabs_start > 300);
    try std.testing.expectEqual(strip_menu, w.headerMenu(.{ .x = 100, .y = 20 }));
    try std.testing.expectEqual(strip_menu, w.headerMenu(.{ .x = tabs_start - 1, .y = 20 }));
    try std.testing.expect(w.headerMenu(.{ .x = tabs_start + 1, .y = 20 }) == null);
    try std.testing.expect(w.headerMenu(.{ .x = 100, .y = content_top + 15 }) == null);
    ui.native.textField(w.input).setText("Switch to Vertical Tabs");
    try w.search();
    var found = false;
    for (w.results.items, 0..) |result, i| if (eqText(result.action, "toggleTabOrientation")) {
        try std.testing.expectEqualStrings("Switch to Vertical Tabs", o.text(result.title));
        w.selection = i;
        found = true;
        break;
    };
    try std.testing.expect(found);
    try w.activateResult(0);
    try std.testing.expect(w.vertical_tabs);
    try std.testing.expectEqualStrings("1", o.text(try w.store.db.setting("tabs.vertical")));
    // The header is part of the bar, not of the selected tab.
    const bar_menu = send(w.strip_doc, "menu", Id, .{});
    try std.testing.expect(bar_menu != null and bar_menu != send(ui.native.id(w.selected().?.cell.?.button), "menu", Id, .{}));
    try std.testing.expectEqual(bar_menu, w.headerMenu(.{ .x = 100, .y = 20 }));
    try std.testing.expect(w.headerMenu(.{ .x = 300, .y = 20 }) == null);
    try std.testing.expectEqual(bar_menu, w.headerMenu(.{ .x = 100, .y = content_top + 15 }));
    try std.testing.expect(w.headerMenu(.{ .x = 100, .y = v(w.strip).frame().origin.y + 15 }) == null);

    const other = try makeWindow(null, null);
    const target_id = o.retain(try other.store.add(.web, null, true));
    defer o.release(target_id);
    try other.sync();
    const header_menu = other.headerMenu(.{ .x = 100, .y = 20 });
    try std.testing.expectEqual(send(other.strip_doc, "menu", Id, .{}), header_menu);
    // The second tab's position must not turn Reload Button into Address Bar.
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), header_menu);
    try std.testing.expect(send(header_menu, "itemWithTitle:", Id, .{str("Close Tab")}) == null);
    const reload = send(header_menu, "itemWithTitle:", Id, .{str("Reload Button")});
    try std.testing.expect(reload != null and validateMenuItem(app.delegate, o.sel("validateMenuItem:"), reload));
    send(header_menu, "performActionForItemAtIndex:", void, .{send(header_menu, "indexOfItem:", isize, .{reload})});
    try std.testing.expect(other.address_bar and other.navigation_buttons and !other.reload_button);
    const toolbar = other.sidebar_toolbar.?;
    try std.testing.expect(!send(ui.native.id(toolbar.bar), "isHidden", bool, .{}));
    try std.testing.expect(send(ui.native.id(toolbar.reload), "isHidden", bool, .{}));
    try std.testing.expectEqualStrings("0", o.text(try other.store.db.setting("tabs.reloadButton")));

    // A tab's menu keeps to its tab wherever the tab moves and whichever is selected.
    const close = o.retain(send(send(ui.native.id(other.selected().?.cell.?.button), "menu", Id, .{}), "itemWithTitle:", Id, .{str("Close Tab")}));
    defer o.release(close);
    try std.testing.expect(close != null);
    _ = try other.store.add(.web, null, true);
    try other.store.dropTab(target_id, 0, 0, null);
    try other.sync();
    try std.testing.expectEqual(header_menu, other.headerMenu(.{ .x = 100, .y = 20 }));
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), header_menu);
    send(header_menu, "performActionForItemAtIndex:", void, .{send(header_menu, "indexOfItem:", isize, .{reload})});
    try std.testing.expect(other.address_bar and other.navigation_buttons and other.reload_button);
    try std.testing.expect(!send(ui.native.id(toolbar.reload), "isHidden", bool, .{}));
    closeItem(app.delegate, o.sel("closeTabItem:"), close);
    try std.testing.expectEqual(@as(usize, 2), other.tabs.items.len);
    try std.testing.expectEqual(@as(usize, 1), w.tabs.items.len);
    try std.testing.expect(tabForDrag(target_id) == null);

    ui.native.textField(w.input).setText("horizontal");
    try w.search();
    found = false;
    for (w.results.items, 0..) |result, i| if (eqText(result.action, "toggleTabOrientation")) {
        try std.testing.expectEqualStrings("Switch to Horizontal Tabs", o.text(result.title));
        w.selection = i;
        found = true;
        break;
    };
    try std.testing.expect(found);
    try w.activateResult(0);
    try std.testing.expect(!w.vertical_tabs and !other.vertical_tabs);
    try std.testing.expectEqual(bar_menu, w.headerMenu(.{ .x = 100, .y = 20 }));
    try std.testing.expect(w.headerMenu(.{ .x = 100, .y = content_top + 15 }) == null);
    try std.testing.expectEqualStrings("0", o.text(try w.store.db.setting("tabs.vertical")));
    ui.native.textField(w.input).setText("horizontal");
    try w.search();
    for (w.results.items) |result| try std.testing.expect(!eqText(result.action, "toggleTabOrientation"));
    ui.native.textField(w.input).setText("vertical");
    try w.search();
    found = false;
    for (w.results.items) |result| if (eqText(result.action, "toggleTabOrientation")) {
        try std.testing.expectEqualStrings("Switch to Vertical Tabs", o.text(result.title));
        found = true;
    };
    try std.testing.expect(found);
    try std.testing.expect(origami_test_desktop_isolated());
}

test "cutting unused sidebar space is off until chosen, then leaves it out of the window" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    w.ensureWebView(w.selected().?);
    w.dismissPalette();
    const mask = struct {
        fn of(view: Id) Id {
            return send(send(view, "layer", Id, .{}), "mask", Id, .{});
        }
    }.of;
    // Off by default: vertical tabs keep the whole window, which AppKit paints.
    try w.setVerticalTabs(true);
    try std.testing.expect(!app.sidebar_cut and w.cut == null and mask(w.background) == null);
    try std.testing.expect(send(w.cut_tracker, "isHidden", bool, .{}));
    try std.testing.expect(send(w.native, "isOpaque", bool, .{}));

    // Horizontal tabs have no sidebar to cut.
    try w.setVerticalTabs(false);
    try patchSettings(w, testSettingsPatch("tabs.sidebarCut", j.boolean(true)));
    try std.testing.expectEqualStrings("1", o.text(try app.database.?.setting("tabs.sidebarCut")));
    try std.testing.expect(app.sidebar_cut and w.cut == null and mask(w.background) == null);
    try std.testing.expect(send(w.native, "isOpaque", bool, .{}));

    try w.setVerticalTabs(true);
    // The cut starts below the New Tab row and takes the rest of the column.
    const size = native_ui.bounds(w.root).size;
    const rows = v(w.strip).frame().origin.y + w.new_tab_button.?.view().frame().origin.y + tab_strip.row_height;
    try std.testing.expectEqual(o.rect(0, rows + 8, app.content_inset + tab_strip.sidebar_width, size.height - rows - 8), w.cut.?);
    try std.testing.expect(mask(w.background) != null);
    // AppKit would paint a solid window across the cut, so the background view paints the color.
    try std.testing.expect(!send(w.native, "isOpaque", bool, .{}));
    try std.testing.expectEqual(@as(f64, 0), send(send(w.native, "backgroundColor", Id, .{}), "alphaComponent", f64, .{}));
    try std.testing.expectEqual(@as(f64, 1), send(send(w.background, "fill", Id, .{}), "alphaComponent", f64, .{}));
    // Clicks in the cut go to whatever shows there.
    try std.testing.expect(!send(w.cut_tracker, "isHidden", bool, .{}));
    try std.testing.expectEqual(w.cut.?, v(w.cut_tracker).frame());
    // Every window follows, and a new one starts with the cut.
    const other = try makeWindow(null, null);
    try std.testing.expect(other.vertical_tabs and other.cut != null and mask(other.background) != null);

    // The palette dims the window in its shape and keeps the clicks on itself.
    try w.presentPalette(true);
    try std.testing.expect(w.overlay != null and mask(w.scrim) != null);
    try std.testing.expectEqual(native_ui.bounds(w.root), v(w.scrim).frame());
    try std.testing.expect(send(w.cut_tracker, "isHidden", bool, .{}));
    w.dismissPalette();
    try std.testing.expect(w.scrim == null and !send(w.cut_tracker, "isHidden", bool, .{}));

    // Nothing shows behind a full-screen window.
    w.full_screen = true;
    w.layout();
    try std.testing.expect(w.cut == null and mask(w.background) == null);
    try std.testing.expect(send(w.native, "isOpaque", bool, .{}));
    w.full_screen = false;
    w.layout();
    try std.testing.expect(w.cut != null);

    // Each tab moves the cut down a row, until the tabs reach the bottom.
    const top = w.cut.?.origin.y;
    _ = try w.store.add(.web, null, true);
    try w.sync();
    try std.testing.expectEqual(top + 35, w.cut.?.origin.y);
    for (0..30) |_| _ = try w.store.add(.web, null, true);
    try w.sync();
    try std.testing.expect(w.cut == null and mask(w.background) == null);
    try std.testing.expect(send(w.cut_tracker, "isHidden", bool, .{}));
    try std.testing.expect(send(w.native, "isOpaque", bool, .{}));

    // Switching it off makes every window whole again.
    try patchSettings(w, testSettingsPatch("tabs.sidebarCut", j.nullValue()));
    try std.testing.expectEqualStrings("0", o.text(try app.database.?.setting("tabs.sidebarCut")));
    try std.testing.expect(!app.sidebar_cut and other.cut == null and mask(other.background) == null);
    try std.testing.expect(send(other.cut_tracker, "isHidden", bool, .{}));
    try std.testing.expect(send(other.native, "isOpaque", bool, .{}));
}

test "vertical tabs menu toggles layout scrolling drag axis and isolated preferences" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    defer finishTestApplication();
    app.extension_manager = origami_extensions_create(files.directory, app.website_data, extensionsChanged, extensionNavigate);
    try std.testing.expect(app.extension_manager != null);
    const w = try makeWindow(null, null);
    const tab = w.selected().?;
    w.ensureWebView(tab);
    w.dismissPalette();
    const web = tab.web;
    const cell = ui.native.id(tab.cell.?.root);
    const original_content = v(w.content).frame();
    const original_toolbar = v(w.extension_toolbar).frame();
    // A tab's menu holds what concerns that tab, anywhere in its cell.
    const tab_menu = send(ui.native.id(tab.cell.?.button), "menu", Id, .{});
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), tab_menu);
    try expectMenuTitles(tab_menu, &tab_menu_titles);
    try std.testing.expectEqual(tab_menu, send(cell, "menu", Id, .{}));
    // The bar's menu, around the tabs, holds their layout.
    const menu = send(w.strip_doc, "menu", Id, .{});
    try std.testing.expect(menu != tab_menu);
    for ([_]Id{ w.strip, w.strip_tabs, w.strip_scroll }) |view| try std.testing.expectEqual(menu, send(view, "menu", Id, .{}));
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), menu);
    // The controls stand before horizontal tabs too, so the menu offers them in both layouts.
    const bar_menu_titles = [_][]const u8{ "Extensions", "", "Vertical Tabs", "Trails", "", "Back and Forward", "Address Bar", "Reload Button" };
    try expectMenuTitles(menu, &bar_menu_titles);
    const toggle = send(menu, "itemWithTitle:", Id, .{str("Vertical Tabs")});
    const trails_item = send(menu, "itemWithTitle:", Id, .{str("Trails")});
    try std.testing.expectEqual(@as(isize, 0), send(toggle, "state", isize, .{}));
    try std.testing.expectEqual(@as(isize, 0), send(trails_item, "state", isize, .{}));

    const other = try makeWindow(null, null);
    const other_menu = send(other.strip_doc, "menu", Id, .{});
    const initial_private = try makeWindowMode(null, null, true, .private, null);
    // A menu acts on its owning window even when a different window is active.
    send(menu, "performActionForItemAtIndex:", void, .{send(menu, "indexOfItem:", isize, .{toggle})});
    try std.testing.expect(w.vertical_tabs and other.vertical_tabs);
    try std.testing.expect(!initial_private.vertical_tabs);
    const initial_private_child = try initial_private.childWindow(null, true);
    try std.testing.expect(!initial_private_child.vertical_tabs);
    try std.testing.expectEqualStrings("1", o.text(try app.database.?.setting("tabs.vertical")));
    try std.testing.expect(w.selected() == tab and tab.web == web);
    try std.testing.expectEqual(cell, ui.native.id(tab.cell.?.root));
    try std.testing.expectEqual(@as(f64, tab_strip.sidebar_width), v(w.strip).frame().size.width);
    // The bar of every window exposes the navigation controls, and a tab none
    // of them. A menu updates the profile that owns it, even with a private
    // window in front.
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), tab_menu);
    try expectMenuTitles(tab_menu, &tab_menu_titles);
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), menu);
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), other_menu);
    try expectMenuTitles(menu, &bar_menu_titles);
    const buttons = send(menu, "indexOfItemWithTitle:", isize, .{str("Back and Forward")});
    try std.testing.expect(buttons > 0);
    try std.testing.expect(send(send(menu, "itemAtIndex:", Id, .{buttons - 1}), "isSeparatorItem", bool, .{}));
    const reload_item = send(menu, "itemWithTitle:", Id, .{str("Reload Button")});
    const toolbar = w.sidebar_toolbar.?;
    for ([_][]const u8{ "Back and Forward", "Address Bar", "Reload Button" }) |title| {
        const item = send(menu, "itemWithTitle:", Id, .{str(title)});
        const other_item = send(other_menu, "itemWithTitle:", Id, .{str(title)});
        try std.testing.expect(item != null and other_item != null);
        try std.testing.expectEqual(@as(isize, 1), send(item, "state", isize, .{}));
        send(menu, "performActionForItemAtIndex:", void, .{send(menu, "indexOfItem:", isize, .{item})});
        try std.testing.expectEqual(@as(isize, 0), send(item, "state", isize, .{}));
        try std.testing.expectEqual(other.address_bar, w.address_bar);
        try std.testing.expectEqual(other.navigation_buttons, w.navigation_buttons);
        try std.testing.expectEqual(other.reload_button, w.reload_button);
        try std.testing.expect(initial_private.address_bar and initial_private.navigation_buttons and initial_private.reload_button);
        try std.testing.expectEqual(!w.navigation_buttons, send(ui.native.id(toolbar.back), "isHidden", bool, .{}));
        try std.testing.expectEqual(!w.navigation_buttons, send(ui.native.id(toolbar.forward), "isHidden", bool, .{}));
        try std.testing.expectEqual(!w.address_bar, send(ui.native.id(toolbar.bar), "isHidden", bool, .{}));
        try std.testing.expectEqual(!w.reload_button, send(ui.native.id(toolbar.reload), "isHidden", bool, .{}));
        if (!w.reload_button) try std.testing.expectEqual(toolbar.bar.frame().size.width, toolbar.address.view().frame().size.width);
        if (!w.address_bar) {
            try std.testing.expectEqual(app.content_top, v(w.strip).frame().origin.y);
            try std.testing.expect(w.reload_button);
            try std.testing.expect(!validateMenuItem(app.delegate, o.sel("validateMenuItem:"), reload_item));
        }
        menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), other_menu);
        try std.testing.expectEqual(@as(isize, 0), send(other_item, "state", isize, .{}));
        send(other_menu, "performActionForItemAtIndex:", void, .{send(other_menu, "indexOfItem:", isize, .{other_item})});
        try std.testing.expect(w.address_bar and w.navigation_buttons and w.reload_button);
        menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), menu);
        try std.testing.expect(validateMenuItem(app.delegate, o.sel("validateMenuItem:"), reload_item));
    }
    // Dragging the sidebar's edge resizes it in every window, within limits, and is saved.
    const resizer = v(w.sidebar_resizer);
    try std.testing.expect(!send(w.sidebar_resizer, "isHidden", bool, .{}));
    try std.testing.expectEqual(v(w.strip).frame().origin.x + tab_strip.sidebar_width - 3, resizer.frame().origin.x);
    origami_sidebar_resize(w.native, app.content_inset + 320, false);
    try std.testing.expectEqual(@as(f64, 320), v(w.strip).frame().size.width);
    try std.testing.expectEqual(app.content_inset * 2 + 320, v(w.content).frame().origin.x);
    try std.testing.expect(try app.database.?.setting("tabs.sidebarWidth") == null);
    origami_sidebar_resize(w.native, 10, true);
    try std.testing.expectEqual(app.sidebar_min, v(w.strip).frame().size.width);
    try std.testing.expectEqual(app.sidebar_min, v(other.strip).frame().size.width);
    try std.testing.expectEqualStrings("140", o.text(try app.database.?.setting("tabs.sidebarWidth")));
    loadLook();
    try std.testing.expectEqual(app.sidebar_min, app.sidebar_width);
    origami_sidebar_resize(w.native, std.math.nan(f64), true);
    try std.testing.expectEqual(@as(f64, tab_strip.sidebar_width), v(w.strip).frame().size.width);
    try std.testing.expect(send(w.strip, "clipsToBounds", bool, .{}));
    try std.testing.expect(v(w.content).frame().origin.x >= v(w.strip).frame().origin.x + v(w.strip).frame().size.width);
    try std.testing.expectEqual(app.content_inset, v(w.content).frame().origin.y);
    try std.testing.expectEqual(original_content.size.height + content_top - app.content_inset, v(w.content).frame().size.height);
    const toolbar_frame = v(w.extension_toolbar).frame();
    const last_control = send(w.native, "standardWindowButton:", Id, .{@as(usize, 2)});
    const control_frame = send(w.root, "convertRect:fromView:", o.Rect, .{ send(last_control, "frame", o.Rect, .{}), send(last_control, "superview", Id, .{}) });
    try std.testing.expect(toolbar_frame.origin.x >= control_frame.origin.x + control_frame.size.width);
    try std.testing.expect(toolbar_frame.origin.x + toolbar_frame.size.width <= v(w.strip).frame().origin.x + v(w.strip).frame().size.width);
    try std.testing.expectEqual(@as(f64, 0), toolbar_frame.origin.y);
    try std.testing.expectEqual(native_ui.bounds(w.content), v(web).frame());
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), other_menu);
    const other_toggle = send(other_menu, "itemWithTitle:", Id, .{str("Vertical Tabs")});
    try std.testing.expectEqual(@as(isize, 1), send(other_toggle, "state", isize, .{}));
    const later = try makeWindow(null, null);
    try std.testing.expect(later.vertical_tabs);

    for (0..30) |_| _ = try w.store.add(.web, null, true);
    try w.sync();
    const last_menu = w.headerMenu(.{ .x = 100, .y = 20 });
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), last_menu);
    const last_reload = send(last_menu, "itemWithTitle:", Id, .{str("Reload Button")});
    try std.testing.expect(last_reload != null and validateMenuItem(app.delegate, o.sel("validateMenuItem:"), last_reload));
    try std.testing.expect(native_ui.bounds(w.strip_doc).size.height > native_ui.bounds(w.strip).size.height);
    try std.testing.expect(send(w.strip_scroll, "hasVerticalScroller", bool, .{}));
    const visible = send(w.strip_doc, "visibleRect", o.Rect, .{});
    try std.testing.expect(visible.origin.y > 0);
    const selected_frame = w.selected().?.cell.?.root.frame();
    try std.testing.expect(selected_frame.origin.y >= visible.origin.y);
    try std.testing.expect(selected_frame.origin.y + selected_frame.size.height <= visible.origin.y + visible.size.height);
    for (w.tabs.items, 0..) |item, i| {
        const frame = item.cell.?.root.frame();
        try std.testing.expectEqual(@as(f64, tab_strip.inset), frame.origin.x);
        try std.testing.expectEqual(@as(f64, 5) + @as(f64, @floatFromInt(i)) * 35, frame.origin.y);
        try std.testing.expectEqual(@as(f64, 30), frame.size.height);
        try std.testing.expect(!send(ui.native.id(item.cell.?.contents.title), "isHidden", bool, .{}));
    }
    // New Tab stays reachable at the end of the scrollable document.
    _ = send(w.strip_doc, "scrollRectToVisible:", bool, .{w.new_tab_button.?.view().frame()});
    const plus_icon = w.new_tab_icon.?.view().frame();
    const favicon_slot = tab.cell.?.contents.glyph.frame();
    try std.testing.expectEqual(favicon_slot.origin.x + favicon_slot.size.width / 2, plus_icon.origin.x + plus_icon.size.width / 2);
    try std.testing.expectEqual(tab.cell.?.contents.title.view().frame().origin.x, w.new_tab_title.?.view().frame().origin.x);
    try std.testing.expectEqual(native_ui.bounds(ui.native.id(tab.cell.?.root)).size, v(w.new_tab_hover).frame().size);
    if (getenv("ORIGAMI_SNAPSHOT")) |path| {
        var filename: [4096]u8 = undefined;
        try snapshot(w, try std.fmt.bufPrint(&filename, "{s}.new-tab.png", .{std.mem.span(path)}));
        send(ui.native.id(w.new_tab_button.?), "mouseEntered:", void, .{@as(Id, null)});
        try snapshot(w, try std.fmt.bufPrint(&filename, "{s}.new-tab-hover.png", .{std.mem.span(path)}));
        send(ui.native.id(w.new_tab_button.?), "mouseExited:", void, .{@as(Id, null)});
    }
    try testClick(ui.native.id(w.new_tab_button.?));
    try std.testing.expectEqual(@as(usize, 32), w.tabs.items.len);
    try std.testing.expect(w.palette_embedded and w.input != null);
    const palette_frame = send(w.root, "convertRect:fromView:", o.Rect, .{ native_ui.bounds(w.surface), w.surface });
    try std.testing.expect(palette_frame.origin.x >= v(w.content).frame().origin.x);
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 680, .height = 480 }});
    w.layout();
    try std.testing.expect(v(w.content).frame().size.width >= 400);
    try std.testing.expect(native_ui.bounds(w.surface).size.width <= native_ui.bounds(w.content).size.width - 48);
    const resized_visible = send(w.strip_doc, "visibleRect", o.Rect, .{});
    const resized_selected = w.selected().?.cell.?.root.frame();
    try std.testing.expect(resized_selected.origin.y >= resized_visible.origin.y);
    try std.testing.expect(resized_selected.origin.y + resized_selected.size.height <= resized_visible.origin.y + resized_visible.size.height);
    if (getenv("ORIGAMI_SNAPSHOT")) |path| try snapshot(w, std.mem.span(path));
    send(w.native, "setContentSize:", void, .{o.Size{ .width = 1180, .height = 800 }});
    w.layout();

    try w.store.select(tab.id);
    try w.sync();
    // Native drag coordinates must use y, including after scrolling the list.
    const drag = origami_test_drag_create(w.strip_doc, ui.native.id(tab.cell.?.button), null, 10);
    defer origami_test_drag_dispose(drag);
    origami_test_drag_location(drag, w.strip_doc, 10, w.tabLayout().x(2) + 1);
    try std.testing.expectEqual(@as(usize, 16), send(w.strip_doc, "draggingUpdated:", usize, .{drag}));
    try std.testing.expectEqual(@as(usize, 3), w.tab_drop_slot);
    try std.testing.expect(origami_tab_drag_drop(w.strip_doc, tab.id, null));
    try std.testing.expect(w.tabs.items[2] == tab and tab.web == web);
    origami_tab_drag_hover(w.strip_doc, null, w.tabLayout().x(1));
    const indicator = send(send(w.strip_doc, "insertion", Id, .{}), "frame", o.Rect, .{});
    try std.testing.expectEqual(@as(f64, 3), indicator.size.height);
    try std.testing.expect(indicator.size.width > indicator.size.height);
    origami_tab_drag_exit(w.strip_doc);
    // Moving a live page between vertical strips preserves its WebView.
    try std.testing.expect(origami_tab_drag_accept(other.strip_doc, w.strip_doc, tab.id));
    origami_tab_drag_hover(other.strip_doc, tab.id, other.tabLayout().x(0));
    try std.testing.expect(origami_tab_drag_drop(other.strip_doc, tab.id, null));
    try std.testing.expect(other.selected() == tab and tab.web == web);
    origami_tab_drag_hover(w.strip_doc, tab.id, w.tabLayout().x(2));
    try std.testing.expect(origami_tab_drag_drop(w.strip_doc, tab.id, null));
    try std.testing.expect(w.selected() == tab and tab.web == web);

    const private = try makeWindowMode(null, null, true, .private, null);
    try std.testing.expect(private.vertical_tabs);
    const private_menu = send(private.strip_doc, "menu", Id, .{});
    const private_toggle = o.retain(send(private_menu, "itemWithTitle:", Id, .{str("Vertical Tabs")}));
    defer o.release(private_toggle);
    toggleVerticalTabs(app.delegate, o.sel("toggleVerticalTabs:"), private_toggle);
    try std.testing.expect(!private.vertical_tabs and w.vertical_tabs);
    try std.testing.expectEqualStrings("1", o.text(try app.database.?.setting("tabs.vertical")));
    const private_child = try private.childWindow(null, true);
    try std.testing.expect(!private_child.vertical_tabs);
    toggleVerticalTabs(app.delegate, o.sel("toggleVerticalTabs:"), other_toggle);
    try std.testing.expect(!w.vertical_tabs and !other.vertical_tabs and !later.vertical_tabs);
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), other_menu);
    try expectMenuTitles(other_menu, &bar_menu_titles);
    try std.testing.expectEqual(original_content, v(w.content).frame());
    try std.testing.expectEqual(original_toolbar, v(w.extension_toolbar).frame());
    try std.testing.expectEqual(@as(f64, 0), send(w.strip_doc, "visibleRect", o.Rect, .{}).origin.y);
    try std.testing.expect(!send(w.strip_scroll, "hasVerticalScroller", bool, .{}));
    try expectFittingTabs(w);
    closeWindow(private_child);
    closeWindow(private);
    closeWindow(initial_private_child);
    closeWindow(initial_private);
    try std.testing.expect(!validateMenuItem(app.delegate, o.sel("validateMenuItem:"), private_toggle));
    try std.testing.expect(origami_test_desktop_isolated());
}

test "browser menus track live tab identities titles and windows" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    for (0..11) |i| {
        var buffer: [80]u8 = undefined;
        const title = try std.fmt.bufPrint(&buffer, "Page {d} — Café", .{i});
        const id = try w.store.add(.web, null, true);
        try w.store.db.execute("UPDATE tabs SET title=? WHERE id=?", &.{ .{ .text = title }, value(id) });
    }
    try w.sync();
    const main = send(app.application, "mainMenu", Id, .{});
    const tabs = send(send(main, "itemWithTitle:", Id, .{str("Tabs")}), "submenu", Id, .{});
    const window_menu = send(send(main, "itemWithTitle:", Id, .{str("Window")}), "submenu", Id, .{});
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), tabs);
    try std.testing.expectEqual(w.tabs.items.len + 3, send(tabs, "numberOfItems", usize, .{}));
    const selected = w.selected().?;
    const last = send(tabs, "itemAtIndex:", Id, .{w.tabs.items.len + 2});
    try std.testing.expectEqualStrings("Page 10 — Café", o.text(send(last, "title", Id, .{})));
    try std.testing.expectEqualStrings("9", o.text(send(last, "keyEquivalent", Id, .{})));
    try std.testing.expectEqual(@as(isize, 1), send(last, "state", isize, .{}));
    const first = o.retain(send(tabs, "itemAtIndex:", Id, .{@as(usize, 3)}));
    defer o.release(first);
    // A menu item addresses a tab by identity even after its index changes.
    const first_id = o.retain(send(first, "representedObject", Id, .{}));
    defer o.release(first_id);
    try w.store.db.execute("UPDATE tabs SET position=position+1 WHERE window_id=?", &.{value(w.store.window)});
    try w.store.db.execute("UPDATE tabs SET position=0 WHERE id=?", &.{value(selected.id)});
    try w.sync();
    selectMenuTab(app.delegate, o.sel("selectMenuTab:"), first);
    try std.testing.expect(eq(first_id, try w.store.selected()));
    try std.testing.expect(try testShortcut(w, "9", command, 25));
    try std.testing.expect(w.selected() == w.tabs.items[w.tabs.items.len - 1]);
    const other = try makeWindowMode(null, null, true, .private, null);
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), window_menu);
    try std.testing.expectEqual(@as(usize, 6), send(window_menu, "numberOfItems", usize, .{}));
    const private_item = o.retain(send(window_menu, "itemAtIndex:", Id, .{@as(usize, 5)}));
    defer o.release(private_item);
    try std.testing.expect(std.mem.indexOf(u8, o.text(send(private_item, "title", Id, .{})), "Private Browsing") != null);
    closeWindow(other);
    try std.testing.expect(!validateMenuItem(app.delegate, o.sel("validateMenuItem:"), private_item));
    selectMenuWindow(app.delegate, o.sel("selectMenuWindow:"), private_item);
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), window_menu);
    try std.testing.expectEqual(@as(usize, 5), send(window_menu, "numberOfItems", usize, .{}));
    try w.store.close(first_id);
    try w.sync();
    try std.testing.expect(!validateMenuItem(app.delegate, o.sel("validateMenuItem:"), first));
    const count = w.tabs.items.len;
    selectMenuTab(app.delegate, o.sel("selectMenuTab:"), first);
    try std.testing.expectEqual(count, w.tabs.items.len);
    menuNeedsUpdate(app.delegate, o.sel("menuNeedsUpdate:"), tabs);
    try std.testing.expectEqual(w.tabs.items.len + 3, send(tabs, "numberOfItems", usize, .{}));
    try std.testing.expect(origami_test_desktop_isolated());
}

test "browser menus open files through the native shortcut without retargeting windows" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    origami_test_open_panel_install(true);
    defer origami_test_open_panel_install(false);
    const w = try makeWindow(null, null);
    const other = try makeWindow(null, null);
    const count = w.tabs.items.len;
    const other_count = other.tabs.items.len;
    try std.testing.expect(try testShortcut(w, "o", command, 31));
    try std.testing.expect(origami_test_open_panel_parent() == w.native);
    try std.testing.expect(send(origami_test_open_panel(), "allowsMultipleSelection", bool, .{}));
    origami_test_open_panel_complete(files.urls, true);
    try std.testing.expectEqual(count + 2, w.tabs.items.len);
    try std.testing.expectEqual(other_count, other.tabs.items.len);
    try std.testing.expect(eq(a.url(o.text(w.selected().?.url)), send(files.urls, "objectAtIndex:", Id, .{@as(usize, 0)})));
    try std.testing.expect(try testShortcut(w, "o", command, 31));
    origami_test_open_panel_complete(files.urls, false);
    try std.testing.expectEqual(count + 2, w.tabs.items.len);
    try std.testing.expect(try testShortcut(w, "o", command, 31));
    closeWindow(w);
    origami_test_open_panel_complete(files.urls, true);
    try std.testing.expectEqual(other_count, other.tabs.items.len);
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_documents_install(Id, bool) void;
extern "c" fn origami_test_document_save_panel() Id;
extern "c" fn origami_test_document_save_complete(Id, bool) void;
extern "c" fn origami_test_document_print_window() Id;
extern "c" fn origami_test_document_print_panel() bool;

test "browser menus save a captured archive or PDF and construct a native print operation" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const files = try TestFiles.init();
    defer files.deinit();
    const w = try makeWindow(null, a.url("about:blank"));
    origami_test_activity_state(w.native, true, true);
    defer origami_test_activity_reset();
    const web = w.web();
    _ = send(web, "loadHTMLString:baseURL:", Id, .{ str("<!doctype html><title>Archive fixture</title><p>Captured original document</p>"), a.url("about:blank") });
    const deadline = model.now() + 8;
    while ((!eqText(send(web, "title", Id, .{}), "Archive fixture") or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
    try std.testing.expectEqualStrings("Archive fixture", o.text(send(web, "title", Id, .{})));
    origami_test_documents_install(web, true);
    defer origami_test_documents_install(web, false);
    try std.testing.expect(try testShortcut(w, "s", command, 1));
    while (origami_test_document_save_panel() == null and model.now() < deadline) pump();
    try std.testing.expect(origami_test_document_save_panel() != null);
    try std.testing.expectEqualStrings("Archive fixture.webarchive", o.text(send(origami_test_document_save_panel(), "nameFieldStringValue", Id, .{})));
    const destination = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("saved.webarchive")});
    // The pending Save panel belongs to its captured page, even if that page
    // changes before the user chooses a filename.
    o.release(try testJavaScript(web, "document.body.textContent='Changed after capture'; true"));
    origami_test_document_save_complete(destination, true);
    const data = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{destination});
    try std.testing.expect(data != null);
    const archive = send(o.cls("NSPropertyListSerialization"), "propertyListWithData:options:format:error:", Id, .{ data, @as(usize, 0), @as(Id, null), @as(Id, null) });
    const resource = send(archive, "objectForKey:", Id, .{str("WebMainResource")});
    const html_data = send(resource, "objectForKey:", Id, .{str("WebResourceData")});
    const html = send(send(o.cls("NSString"), "alloc", Id, .{}), "initWithData:encoding:", Id, .{ html_data, @as(usize, 4) });
    defer o.release(html);
    try std.testing.expect(std.mem.indexOf(u8, o.text(html), "Captured original document") != null);
    try std.testing.expect(std.mem.indexOf(u8, o.text(html), "Changed after capture") == null);
    try std.testing.expect(try testShortcut(w, "p", command, 35));
    const print_deadline = model.now() + 8;
    while (origami_test_document_print_window() == null and model.now() < print_deadline) pump();
    try std.testing.expect(origami_test_document_print_window() == w.native);
    try std.testing.expect(origami_test_document_print_panel());
    // Cancelling a second save does not overwrite the earlier archive.
    try std.testing.expect(try testShortcut(w, "s", command, 1));
    const cancel_deadline = model.now() + 8;
    while (origami_test_document_save_panel() == null and model.now() < cancel_deadline) pump();
    try std.testing.expect(origami_test_document_save_panel() != null);
    origami_test_document_save_complete(destination, false);
    try std.testing.expect(send(data, "isEqualToData:", bool, .{send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{destination})}));
    // A displayed PDF saves its original bytes as a PDF, not as a web archive
    // of WebKit's plugin wrapper page.
    const text_view = send(send(o.cls("NSTextView"), "alloc", Id, .{}), "initWithFrame:", Id, .{o.rect(0, 0, 200, 200)});
    defer o.release(text_view);
    send(text_view, "setString:", void, .{str("PDF fixture")});
    const pdf_data = send(text_view, "dataWithPDFInsideRect:", Id, .{o.rect(0, 0, 200, 200)});
    const pdf_url = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("Quarterly report.PDF")});
    try std.testing.expect(send(pdf_data, "writeToURL:atomically:", bool, .{ pdf_url, true }));
    _ = send(web, "loadFileURL:allowingReadAccessToURL:", Id, .{ pdf_url, files.directory });
    const pdf_deadline = model.now() + 8;
    while ((!send(web, "_isDisplayingPDF", bool, .{}) or send(web, "isLoading", bool, .{})) and model.now() < pdf_deadline) pump();
    try std.testing.expect(send(web, "_isDisplayingPDF", bool, .{}));
    try std.testing.expect(try testShortcut(w, "s", command, 1));
    while (origami_test_document_save_panel() == null and model.now() < pdf_deadline) pump();
    try std.testing.expect(origami_test_document_save_panel() != null);
    try std.testing.expectEqualStrings("Quarterly report.pdf", o.text(send(origami_test_document_save_panel(), "nameFieldStringValue", Id, .{})));
    const pdf_destination = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("saved.pdf")});
    origami_test_document_save_complete(pdf_destination, true);
    try std.testing.expect(send(pdf_data, "isEqualToData:", bool, .{send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{pdf_destination})}));
    try testUnfinishedPDFSave(w, files);
    origami_test_activity_reset();
    try std.testing.expect(origami_test_desktop_isolated());
}

extern "c" fn origami_test_document_alert() Id;

// WebKit's copy of a PDF is incomplete while it loads and empty after the load
// is stopped, so saving is refused until a complete PDF is there.
fn testUnfinishedPDFSave(w: *Window, files: TestFiles) !void {
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    var buffer: [128]u8 = undefined;
    const held = o.retain(a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/held.pdf", .{port})));
    defer o.release(held);
    const page = o.retain(a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/one", .{port})));
    defer o.release(page);
    const finish = o.retain(a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/held.pdf-finish", .{port})));
    defer o.release(finish);
    const expected = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/inline.pdf", .{port}))});
    try std.testing.expect(send(expected, "length", usize, .{}) > 100);
    const web = w.web();
    inline for (.{ "finish", "stop" }) |outcome| {
        // Leave the previous PDF first: it stays on screen while the next load
        // is pending, and the PDF saved below must be the one still loading.
        try load(w, w.selected().?, page);
        const deadline = model.now() + 8;
        while ((send(web, "_isDisplayingPDF", bool, .{}) or send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
        try std.testing.expect(!send(web, "_isDisplayingPDF", bool, .{}) and !send(web, "isLoading", bool, .{}));
        try load(w, w.selected().?, held);
        while (!(send(web, "_isDisplayingPDF", bool, .{}) and send(web, "isLoading", bool, .{})) and model.now() < deadline) pump();
        try std.testing.expect(send(web, "_isDisplayingPDF", bool, .{}) and send(web, "isLoading", bool, .{}));
        try std.testing.expect(try testShortcut(w, "s", command, 1));
        const loading = origami_test_document_alert();
        defer o.release(loading);
        try std.testing.expect(loading != null);
        try std.testing.expectEqualStrings("The PDF can't be saved while the page is loading.", o.text(loading));
        try std.testing.expect(origami_test_document_save_panel() == null);
        if (comptime std.mem.eql(u8, outcome, "stop")) send(web, "stopLoading", void, .{});
        _ = send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{finish});
        while (send(web, "isLoading", bool, .{}) and model.now() < deadline) pump();
        // A stopped PDF stays on screen, but there is nothing complete to save.
        try std.testing.expect(send(web, "_isDisplayingPDF", bool, .{}) and !send(web, "isLoading", bool, .{}));
        try std.testing.expect(try testShortcut(w, "s", command, 1));
        if (comptime std.mem.eql(u8, outcome, "finish")) {
            while (origami_test_document_save_panel() == null and model.now() < deadline) pump();
            try std.testing.expect(origami_test_document_save_panel() != null);
            try std.testing.expectEqualStrings("held.pdf", o.text(send(origami_test_document_save_panel(), "nameFieldStringValue", Id, .{})));
            const destination = send(files.directory, "URLByAppendingPathComponent:", Id, .{str("held.pdf")});
            origami_test_document_save_complete(destination, true);
            try std.testing.expect(send(expected, "isEqualToData:", bool, .{send(o.cls("NSData"), "dataWithContentsOfURL:", Id, .{destination})}));
            const message = origami_test_document_alert();
            defer o.release(message);
            try std.testing.expect(message == null);
        } else {
            var message: Id = null;
            defer o.release(message);
            while (message == null and model.now() < deadline) : (pump()) message = origami_test_document_alert();
            try std.testing.expect(message != null);
            try std.testing.expectEqualStrings("The PDF wasn't saved because it didn't finish loading.", o.text(message));
            try std.testing.expect(origami_test_document_save_panel() == null);
        }
    }
}

test "browser menus route redo and selected text into page find" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, a.url("about:blank"));
    origami_test_activity_state(w.native, true, true);
    defer origami_test_activity_reset();
    const web = w.web();
    try testFilePage(web);
    w.dismissPalette();
    _ = send(w.native, "makeFirstResponder:", bool, .{web});
    o.release(try testJavaScript(web, "document.body.innerHTML='<div id=edit contenteditable=true>Original</div>'; let edit=document.querySelector('#edit'); edit.focus(); let range=document.createRange(); range.selectNodeContents(edit); let selection=getSelection(); selection.removeAllRanges(); selection.addRange(range); document.execCommand('insertText',false,'Replacement'); true"));
    try std.testing.expect(try testShortcut(w, "z", command, 6));
    const undo_deadline = model.now() + 8;
    while (model.now() < undo_deadline) {
        const text = try testJavaScript(web, "document.querySelector('#edit').textContent");
        defer o.release(text);
        if (eqText(text, "Original")) break;
        pump();
    }
    const undone = try testJavaScript(web, "document.querySelector('#edit').textContent");
    defer o.release(undone);
    try std.testing.expectEqualStrings("Original", o.text(undone));
    try std.testing.expect(try testShortcut(w, "Z", command | shift, 6));
    const redo_deadline = model.now() + 8;
    while (model.now() < redo_deadline) {
        const text = try testJavaScript(web, "document.querySelector('#edit').textContent");
        defer o.release(text);
        if (eqText(text, "Replacement")) break;
        pump();
    }
    const redone = try testJavaScript(web, "document.querySelector('#edit').textContent");
    defer o.release(redone);
    try std.testing.expectEqualStrings("Replacement", o.text(redone));
    o.release(try testJavaScript(web, "(()=>{let range=document.createRange(); range.selectNodeContents(document.querySelector('#edit')); let selection=getSelection(); selection.removeAllRanges(); selection.addRange(range); return true})()"));
    // Native selection export reads WebKit's asynchronously delivered editor
    // state. Wait for the same range state used to validate Copy in AppKit.
    const selection_deadline = model.now() + 8;
    while (send(web, "_selectionAttributes", usize, .{}) & 2 == 0 and model.now() < selection_deadline) pump();
    try std.testing.expect(send(web, "_selectionAttributes", usize, .{}) & 2 != 0);
    try std.testing.expect(try testShortcut(w, "e", command, 14));
    const find_deadline = model.now() + 8;
    while (w.find_input == null and model.now() < find_deadline) pump();
    try std.testing.expect(w.find_input != null);
    try std.testing.expectEqualStrings("Replacement", ui.native.textField(w.find_input).text());
    origami_test_activity_reset();
    try std.testing.expect(origami_test_desktop_isolated());
}

fn dialogButton(view: Id, title: []const u8) Id {
    const children = send(view, "subviews", Id, .{});
    for (0..send(children, "count", usize, .{})) |i| {
        const child = send(children, "objectAtIndex:", Id, .{i});
        if (send(child, "isKindOfClass:", bool, .{o.cls("NSButton")}) and eqText(send(child, "title", Id, .{}), title)) return child;
        if (dialogButton(child, title)) |found| return found;
    }
    return null;
}
fn bookmarkGroup(w: *app.Window) Id {
    return w.dialog.?.bookmark.?.group;
}
test "bookmark dialog names groups edits and removes the selected page" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, null);
    const url = "file:///tmp/origami-bookmark-dialog.html";
    const id = try w.store.add(.web, a.url(url), true);
    try w.store.db.execute("UPDATE tabs SET title='Saved page' WHERE id=?", &.{value(id)});
    try w.sync();
    try perform(w, .bookmark_page);
    try std.testing.expect(w.dialog != null and w.dialog.?.kind == .bookmark);
    try std.testing.expectEqualStrings("Saved page", ui.native.textField(w.dialog_input).text());
    try std.testing.expect(dialogButton(w.surface, "Remove") == null);
    if (getenv("ORIGAMI_SNAPSHOT")) |path| try snapshotRegion(w.surface, native_ui.bounds(w.surface), std.mem.span(path));
    ui.native.textField(w.dialog_input).setText("My page");
    send(bookmarkGroup(w), "setStringValue:", void, .{str("Reading")});
    send(dialogButton(w.surface, "Add"), "performClick:", void, .{@as(Id, null)});
    try std.testing.expect(w.dialog == null);
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM bookmarks AS b JOIN bookmarks AS g ON g.id=b.parent_id WHERE b.url=? AND b.title='My page' AND g.title='Reading'", &.{.{ .text = url }}));
    // Editing shows the saved values; Cancel keeps them.
    try perform(w, .bookmark_page);
    try std.testing.expectEqualStrings("My page", ui.native.textField(w.dialog_input).text());
    try std.testing.expectEqualStrings("Reading", o.text(send(bookmarkGroup(w), "stringValue", Id, .{})));
    try std.testing.expectEqual(@as(isize, 1), send(bookmarkGroup(w), "numberOfItems", isize, .{}));
    if (getenv("ORIGAMI_SNAPSHOT")) |path| {
        var edit_path: [4096]u8 = undefined;
        try snapshotRegion(w.surface, native_ui.bounds(w.surface), try std.fmt.bufPrint(&edit_path, "{s}.edit.png", .{std.mem.span(path)}));
    }
    ui.native.textField(w.dialog_input).setText("Discarded");
    send(dialogButton(w.surface, "Cancel"), "performClick:", void, .{@as(Id, null)});
    try std.testing.expectEqualStrings("My page", o.text(try w.store.db.string("SELECT title FROM bookmarks WHERE url=?", &.{.{ .text = url }})));
    try perform(w, .bookmark_page);
    send(dialogButton(w.surface, "Remove"), "performClick:", void, .{@as(Id, null)});
    try std.testing.expect(w.dialog == null);
    try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM bookmarks WHERE type='link'", &.{}));
}

test "a response WebKit loses in a process swap reloads the page instead of downloading it" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    app.download_manager = .{ .db = app.database.?, .delegate = app.delegate, .changed = downloadsChanged, .progress_changed = downloadsProgressChanged };
    defer {
        app.download_manager.?.deinit();
        app.download_manager = null;
    }
    var port: c_int = 0;
    const server = origami_test_private_server_start(&port);
    try std.testing.expect(server != null);
    defer origami_test_private_server_stop(server);
    const files = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const directory = send(send(files, "temporaryDirectory", Id, .{}), "URLByAppendingPathComponent:", Id, .{model.uuid()});
    try std.testing.expect(send(files, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory, true, @as(Id, null), @as(Id, null) }));
    defer _ = send(files, "removeItemAtURL:error:", bool, .{ directory, @as(Id, null) });
    // The redirect is cached on disk, which a private window does not have.
    const w = try makeWindow(null, a.url("about:blank"));
    defer closeWindow(w);
    try w.store.db.setSetting("downloads.directory", a.absolute(directory));
    var buffer: [128]u8 = undefined;
    try load(w, w.selected().?, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/worker", .{port})));
    const site = w.web();
    try testWaitScript(site, "window.workerActive === true");
    // The regular profile's registrations outlive the test process.
    defer {
        o.release(testJavaScript(site, "navigator.serviceWorker.getRegistrations().then(all => Promise.all(all.map(r => r.unregister()))).then(() => window.workerActive = false); true") catch null);
        testWaitScript(site, "window.workerActive === false") catch {};
    }
    // As youtube.com redirects to www.youtube.com: another origin redirects to
    // the worker's site, and WebKit caches that from a request other than a
    // navigation.
    _ = try w.store.add(.web, a.url(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/one", .{port})), true);
    try w.sync();
    try testWaitScript(w.web(), "document.title === 'One'");
    const fetcher = w.selected().?;
    o.release(try testJavaScript(fetcher.web, "Promise.allSettled(['/redirect-isolated', '/redirect-isolated-late'].map(path => fetch(path, {mode: 'no-cors'}))).then(() => window.cached = true); true"));
    try testWaitScript(fetcher.web, "window.cached === true");
    // As after a launch: the site's worker is registered but not running.
    send(send(send(site, "configuration", Id, .{}), "processPool", Id, .{}), "_terminateServiceWorkers", void, .{});
    _ = try w.store.add(.web, a.url(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/redirect-isolated", .{port})), true);
    try w.sync();
    const tab = w.selected().?;
    // The page is shown under its own response: its policy forbids the script
    // that runs when WebKit commits the page without one.
    try testWaitScript(tab.web, "document.title === 'Isolated' && window.unprotected !== true");
    try std.testing.expect(w.selected() == tab);
    try std.testing.expectEqualStrings("/isolated", o.text(send(send(tab.web, "URL", Id, .{}), "path", Id, .{})));
    try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM downloads", &.{}));
    // The copy WebKit showed first and its replacement are one visit and one history entry.
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM visits WHERE tab_id=?", &.{value(tab.id)}));
    try std.testing.expectEqual(@as(usize, 0), send(send(send(tab.web, "backForwardList", Id, .{}), "backList", Id, .{}), "count", usize, .{}));
    // A page whose content arrives late is lost before WebKit has shown any of
    // it, while the tab still shows the page it is leaving.
    _ = try w.store.add(.web, a.url(try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/two", .{port})), true);
    try w.sync();
    const leaving = w.selected().?;
    try testWaitScript(leaving.web, "document.title === 'Two'");
    const left = leaving.visit.?;
    send(send(send(site, "configuration", Id, .{}), "processPool", Id, .{}), "_terminateServiceWorkers", void, .{});
    try load(w, leaving, a.url(try std.fmt.bufPrint(&buffer, "http://localhost:{d}/redirect-isolated-late", .{port})));
    try testWaitScript(leaving.web, "document.title === 'Isolated' && window.unprotected !== true");
    try std.testing.expectEqualStrings("/isolated-late", o.text(send(send(leaving.web, "URL", Id, .{}), "path", Id, .{})));
    try std.testing.expectEqual(@as(i64, 0), try w.store.db.scalar("SELECT count(*) FROM downloads", &.{}));
    try std.testing.expectEqual(@as(i64, 1), try w.store.db.scalar("SELECT count(*) FROM visits WHERE tab_id=? AND source_visit_id=? AND url LIKE '%/isolated-late'", &.{ value(leaving.id), .{ .integer = left } }));
    try std.testing.expectEqual(@as(i64, 2), try w.store.db.scalar("SELECT count(*) FROM visits WHERE tab_id=?", &.{value(leaving.id)}));
    try std.testing.expectEqual(@as(usize, 1), send(send(send(leaving.web, "backForwardList", Id, .{}), "backList", Id, .{}), "count", usize, .{}));
}

extern "c" fn origami_test_lost_response([*:0]const u8) Id;
extern "c" fn origami_test_response_policy(*isize) Id;
test "a lost response to a form submission is cancelled without submitting the form again" {
    const pool = o.pool();
    defer o.release(pool);
    try prepareTestApplication();
    defer finishTestApplication();
    const w = try makeWindow(null, a.url("about:blank"));
    defer closeWindow(w);
    const tab = w.selected().?;
    try testWaitScript(tab.web, "document.readyState === 'complete'");
    for ([_][*:0]const u8{ "POST", "GET" }) |method| {
        var policy: isize = -1;
        const response = origami_test_lost_response(method);
        defer o.release(response);
        const handler = origami_test_response_policy(&policy);
        defer o.release(handler);
        navigation.responsePolicy(null, o.sel("webView:decidePolicyForNavigationResponse:decisionHandler:"), tab.web, response, handler);
        // Neither is downloaded; only the request that is safe to repeat loads again.
        try std.testing.expectEqual(@as(isize, 0), policy);
        try std.testing.expectEqual(std.mem.eql(u8, std.mem.span(method), "GET"), tab.recovery != null);
    }
}
