//! The main menu bar, the Tabs and Window menu lists, tab and tab-bar context
//! menus, page context menus, and menu validation.
const app = @import("app.zig");
const std = @import("std");
const o = @import("objc.zig");
const j = @import("internal_json.zig");
const internal_requests = @import("internal_requests.zig");
const ui = @import("ui.zig");
const web_inspector = @import("web_inspector.zig");
const bookmarks_service = @import("bookmarks_service.zig");
const tab_colors = @import("tab_colors.zig");
const Id = o.Id;
const send = o.send;
const str = o.string;
const command = app.command;
const shift = app.shift;
const option = app.option;
const control = app.control;
const Action = app.Action;
const Tab = app.Tab;
const Window = app.Window;
const extensionVisible = app.extensionVisible;
const eq = app.eq;
const eqText = app.eqText;
const report = app.report;
const active = app.active;
const forWeb = app.forWeb;
const forNative = app.forNative;
const presentWindow = app.presentWindow;
const perform = app.perform;

extern "c" fn origami_extensions_tab_menu(Id, Id) Id;
extern "c" fn origami_extensions_capture_menu(Id, Id, Id) void;
extern "c" fn origami_tab_color_row(Id, Id, Id) Id;
/// Marks the row of swatches in a tab's menu.
pub const tab_color_item = "OrigamiTabColor";
/// Marks what extensions add to a tab's menu, which changes with the tab.
const tab_extensions_item = "OrigamiTabExtensions";
extern "c" fn objc_setAssociatedObject(Id, *const anyopaque, Id, usize) void;
var proposed_menu_owner_key: u8 = 0;
extern "c" fn origami_context_menu_done(Id, Id) void;
pub fn menuItem(menu: Id, title: []const u8, action: ?[*:0]const u8, key: []const u8, modifiers: usize, tag: isize) Id {
    const item = send(send(o.cls("NSMenuItem"), "alloc", Id, .{}), "initWithTitle:action:keyEquivalent:", Id, .{ str(title), if (action) |name| o.sel(name) else @as(?o.Sel, null), str(key) });
    send(item, "setTarget:", void, .{app.delegate});
    send(item, "setTag:", void, .{tag});
    send(item, "setKeyEquivalentModifierMask:", void, .{modifiers});
    send(menu, "addItem:", void, .{item});
    o.release(item);
    return item;
}

pub fn separator(menu: Id) void {
    send(menu, "addItem:", void, .{send(o.cls("NSMenuItem"), "separatorItem", Id, .{})});
}

pub fn tabMenuTitle(tab: *Tab) Id {
    if (o.text(tab.title).len > 0) return tab.title;
    if (o.text(tab.url).len > 0) return tab.url;
    return str(if (tab.kind == .web) "New Tab" else tab.kind.title());
}

pub fn selectMenuTab(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const id = send(sender, "representedObject", Id, .{});
    for (app.windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| if (eq(tab.id, id)) {
            w.store.select(tab.id) catch |err| {
                report(err);
                return;
            };
            w.dismissPalette();
            w.sync() catch |err| report(err);
            presentWindow(w.native);
            return;
        };
    }
}

pub fn selectMenuWindow(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = forNative(send(sender, "representedObject", Id, .{})) orelse return;
    send(w.native, "deminiaturize:", void, .{@as(Id, null)});
    presentWindow(w.native);
}

pub fn menuNeedsUpdate(_: Id, _: o.Sel, menu: Id) callconv(.c) void {
    const title = send(menu, "title", Id, .{});
    if (eqText(title, "Tabs")) {
        while (send(menu, "numberOfItems", usize, .{}) > 2) send(menu, "removeItemAtIndex:", void, .{@as(usize, 2)});
        const w = active() orelse return;
        if (w.popup) return;
        separator(menu);
        for (w.tabs.items, 0..) |tab, i| {
            var key: [1]u8 = .{if (i < 8) @intCast('1' + i) else '9'};
            const numbered = i < 8 or i == w.tabs.items.len - 1;
            const item = menuItem(menu, o.text(tabMenuTitle(tab)), "selectMenuTab:", if (numbered) &key else "", if (numbered) command else 0, 0);
            send(item, "setRepresentedObject:", void, .{tab.id});
            send(item, "setState:", void, .{@as(isize, if (tab == w.selected()) 1 else 0)});
        }
        return;
    }
    if (eqText(title, "Window")) {
        while (send(menu, "numberOfItems", usize, .{}) > 3) send(menu, "removeItemAtIndex:", void, .{@as(usize, 3)});
        separator(menu);
        for (app.windows.items) |w| {
            if (w.closed) continue;
            w.updateWindowTitle();
            const item = menuItem(menu, o.text(send(w.native, "title", Id, .{})), "selectMenuWindow:", "", 0, 0);
            send(item, "setRepresentedObject:", void, .{w.native});
            send(item, "setState:", void, .{@as(isize, if (w == active()) 1 else 0)});
        }
        return;
    }
    if (send(menu, "itemWithTitle:", Id, .{str("Vertical Tabs")})) |toggle| {
        const w = tabBarMenuWindow(toggle) orelse return;
        send(toggle, "setState:", void, .{@as(isize, if (w.vertical_tabs) 1 else 0)});
        send(send(menu, "itemWithTitle:", Id, .{str("Trails")}), "setState:", void, .{@as(isize, if (w.trails) 1 else 0)});
        updateSidebarMenu(menu, w);
        return;
    }
    for (app.windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| {
            const cell = tab.cell orelse continue;
            if (send(ui.native.id(cell.button), "menu", Id, .{}) == menu) return updateTabMenu(menu, w, tab);
        }
    }
}

/// A tab's menu holds what concerns that tab alone. The bar has its own, for
/// the layout of the tabs and the controls beside them.
fn updateTabMenu(menu: Id, w: *Window, tab: *Tab) void {
    // A recording silences private tabs too, and any tab can stop it.
    origami_extensions_capture_menu(app.extension_manager, tab.id, menu);
    var index = send(menu, "numberOfItems", usize, .{});
    while (index > 0) {
        index -= 1;
        const item = send(menu, "itemAtIndex:", Id, .{index});
        const identifier = send(item, "identifier", Id, .{});
        if (eqText(identifier, tab_color_item)) send(send(item, "view", Id, .{}), "setChosen:", void, .{tab_colors.choice(tab.color)});
        if (eqText(identifier, tab_extensions_item)) send(menu, "removeItemAtIndex:", void, .{index});
    }
    if (app.extension_manager == null or w.mode != .regular or !extensionVisible(tab)) return;
    const extensions = origami_extensions_tab_menu(app.extension_manager, tab.id) orelse return;
    defer o.release(extensions);
    if (send(extensions, "numberOfItems", usize, .{}) == 0) return;
    // Only what extensions offer for this tab. Their page opens from the bar.
    const divider = send(o.cls("NSMenuItem"), "separatorItem", Id, .{});
    send(divider, "setIdentifier:", void, .{str(tab_extensions_item)});
    send(menu, "addItem:", void, .{divider});
    const item = menuItem(menu, "Extensions", null, "", 0, 0);
    send(item, "setIdentifier:", void, .{str(tab_extensions_item)});
    send(item, "setSubmenu:", void, .{extensions});
}

/// The row of swatches that gives the tab a color, or takes it away.
pub fn addTabColorRow(menu: Id, tab: Id) void {
    var natives: [tab_colors.all.len]Id = undefined;
    var titles: [tab_colors.all.len]Id = undefined;
    for (tab_colors.all, &natives, &titles) |color, *native, *title| {
        native.* = color.native();
        title.* = str(color.title());
    }
    const arrays = o.cls("NSArray");
    const row = origami_tab_color_row(tab, send(arrays, "arrayWithObjects:count:", Id, .{ &natives, natives.len }), send(arrays, "arrayWithObjects:count:", Id, .{ &titles, titles.len }));
    defer o.release(row);
    // The title is for assistive apps: the row draws its own.
    const item = menuItem(menu, "Tab Color", null, "", 0, 0);
    send(item, "setIdentifier:", void, .{str(tab_color_item)});
    send(item, "setView:", void, .{row});
}

fn tabBarMenuWindow(item: Id) ?*Window {
    const id = send(item, "representedObject", Id, .{});
    for (app.windows.items) |w| if (!w.closed and eq(w.store.window, id)) return w;
    return null;
}

pub fn tabBarExtensions(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = tabBarMenuWindow(sender) orelse return;
    perform(w, .extensions) catch |err| report(err);
}

pub fn toggleVerticalTabs(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = tabBarMenuWindow(sender) orelse return;
    perform(w, .toggle_tab_orientation) catch |err| report(err);
    send(sender, "setState:", void, .{@as(isize, if (w.vertical_tabs) 1 else 0)});
}

pub fn toggleTrails(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = tabBarMenuWindow(sender) orelse return;
    perform(w, .toggle_trails) catch |err| report(err);
    send(sender, "setState:", void, .{@as(isize, if (w.trails) 1 else 0)});
}

const SidebarOption = struct {
    title: []const u8,
    key: []const u8,
    checked: bool,
    enabled: bool = true,

    fn update(self: SidebarOption, item: Id) void {
        send(item, "setState:", void, .{@as(isize, @intFromBool(self.checked))});
        send(item, "setEnabled:", void, .{self.enabled});
    }
};

fn sidebarOptions(w: *Window) [3]SidebarOption {
    return .{
        .{ .title = "Back and Forward", .key = "tabs.navigationButtons", .checked = w.navigation_buttons },
        .{ .title = "Address Bar", .key = "tabs.addressBar", .checked = w.address_bar },
        .{ .title = "Reload Button", .key = "tabs.reloadButton", .checked = w.reload_button, .enabled = w.address_bar },
    };
}

// The controls stand above vertical tabs and before horizontal ones, so the
// bar's menu offers them in both.
pub fn updateSidebarMenu(menu: Id, w: *Window) void {
    const options = sidebarOptions(w);
    const first = send(menu, "indexOfItemWithTitle:", isize, .{str(options[0].title)});
    if (first < 0) separator(menu);
    for (options, 0..) |option_, i| {
        const index: isize = @intCast(i);
        const item = if (first < 0) menuItem(menu, option_.title, "toggleSidebarControl:", "", 0, index) else send(menu, "itemAtIndex:", Id, .{first + index});
        send(item, "setRepresentedObject:", void, .{w.store.window});
        option_.update(item);
    }
}

pub fn toggleSidebarControl(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const w = tabBarMenuWindow(sender) orelse return;
    const options = sidebarOptions(w);
    const index = send(sender, "tag", usize, .{});
    if (index >= options.len or !options[index].enabled) return;
    const patch = j.object();
    j.set(patch, options[index].key, j.boolean(!options[index].checked));
    internal_requests.patchSettings(w, patch) catch |err| report(err);
    updateSidebarMenu(send(sender, "menu", Id, .{}), w);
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

/// Whether the link menu of the page in `web` may open `url`. WebKit checks
/// where a page may send the user only when the page follows a link itself. A
/// local file is loaded with access to its whole folder, so only a page that
/// is itself a local file may have one opened from its menu.
fn opensLink(web: Id, url: Id) bool {
    return !send(url, "isFileURL", bool, .{}) or send(send(web, "_committedURL", Id, .{}), "isFileURL", bool, .{});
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

pub fn contextMenu(_: Id, _: o.Sel, web: Id, proposed: Id, element: Id, _: Id, completion: Id) callconv(.c) void {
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
        send(tab, "setEnabled:", void, .{opensLink(web, url) and if (forWeb(web)) |found| !found.window.popup else false});
        const window = menuItem(menu, "Open Link in New Window", "openLinkWindow:", "", 0, 0);
        send(window, "setRepresentedObject:", void, .{context});
        send(window, "setEnabled:", void, .{opensLink(web, url)});
        addMediaURLItem(menu, hit);
        // WebKit owns extension actions and their hit-test context. Preserve
        // its proposed items (including extension submenus) on links as well.
        if (send(proposed, "numberOfItems", usize, .{}) > 0) {
            // Some native menu targets are weak; keep their original menu alive
            // while copied items are displayed in Origami's link menu.
            objc_setAssociatedObject(menu, &proposed_menu_owner_key, proposed, 1);
            send(menu, "addItem:", void, .{send(o.cls("NSMenuItem"), "separatorItem", Id, .{})});
            const items = send(send(proposed, "itemArray", Id, .{}), "copy", Id, .{});
            defer o.release(items);
            for (0..send(items, "count", usize, .{})) |i| {
                const item = send(items, "objectAtIndex:", Id, .{i});
                if (isNavigationItem(item) or eqText(send(item, "identifier", Id, .{}), "WKMenuItemIdentifierOpenLinkInNewWindow")) continue;
                const item_copy = send(item, "copy", Id, .{});
                send(menu, "addItem:", void, .{item_copy});
                o.release(item_copy);
            }
        }
        origami_context_menu_done(completion, menu);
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
    send(back, "setTarget:", void, .{app.delegate});
    send(back, "setRepresentedObject:", void, .{web});
    send(back, "setIdentifier:", void, .{str("WKMenuItemIdentifierGoBack")});
    send(back, "setEnabled:", void, .{send(web, "canGoBack", bool, .{})});
    send(menu, "insertItem:atIndex:", void, .{ back, @as(usize, 0) });
    const forward = send(send(o.cls("NSMenuItem"), "alloc", Id, .{}), "initWithTitle:action:keyEquivalent:", Id, .{ str("Forward"), o.sel("contextForward:"), str("") });
    defer o.release(forward);
    send(forward, "setTarget:", void, .{app.delegate});
    send(forward, "setRepresentedObject:", void, .{web});
    send(forward, "setIdentifier:", void, .{str("WKMenuItemIdentifierGoForward")});
    send(forward, "setEnabled:", void, .{send(web, "canGoForward", bool, .{})});
    send(menu, "insertItem:atIndex:", void, .{ forward, @as(usize, 1) });
    addMediaURLItem(menu, hit);
    origami_context_menu_done(completion, menu);
}

pub fn copyMediaURL(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const url = send(sender, "representedObject", Id, .{}) orelse return;
    const pasteboard = send(o.cls("NSPasteboard"), "generalPasteboard", Id, .{});
    _ = send(pasteboard, "clearContents", isize, .{});
    _ = send(pasteboard, "setString:forType:", bool, .{ send(url, "absoluteString", Id, .{}), str("public.utf8-plain-text") });
}

pub fn openLinkTab(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const context = send(sender, "representedObject", Id, .{});
    const found = forWeb(send(context, "objectAtIndex:", Id, .{@as(usize, 0)})) orelse return;
    const url = send(context, "objectAtIndex:", Id, .{@as(usize, 1)});
    if (found.window.popup or !opensLink(found.tab.web, url)) return;
    _ = found.window.addLinkTab(found.tab.id, url, false) catch |e| {
        report(e);
        return;
    };
    found.window.sync() catch |e| report(e);
}

pub fn openLinkWindow(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const context = send(sender, "representedObject", Id, .{});
    const found = forWeb(send(context, "objectAtIndex:", Id, .{@as(usize, 0)})) orelse return;
    const url = send(context, "objectAtIndex:", Id, .{@as(usize, 1)});
    if (!opensLink(found.tab.web, url)) return;
    _ = found.window.childWindowFrom(url, true, found.tab.visit) catch |e| report(e);
}

pub fn validateMenuItem(_: Id, _: o.Sel, item: Id) callconv(.c) bool {
    const action = send(item, "action", ?o.Sel, .{});
    if (action == o.sel("toggleSidebarControl:")) {
        const w = tabBarMenuWindow(item) orelse return false;
        const options = sidebarOptions(w);
        const index = send(item, "tag", usize, .{});
        return index < options.len and options[index].enabled;
    }
    if (action == o.sel("toggleVerticalTabs:") or action == o.sel("toggleTrails:") or action == o.sel("tabBarExtensions:")) {
        const w = tabBarMenuWindow(item) orelse return false;
        if (action == o.sel("toggleVerticalTabs:")) send(item, "setState:", void, .{@as(isize, if (w.vertical_tabs) 1 else 0)});
        if (action == o.sel("toggleTrails:")) send(item, "setState:", void, .{@as(isize, if (w.trails) 1 else 0)});
        return true;
    }
    if (action == o.sel("contextBack:") or action == o.sel("contextForward:")) {
        const web = send(item, "representedObject", Id, .{});
        if (forWeb(web) == null) return false;
        return if (action == o.sel("contextBack:")) send(web, "canGoBack", bool, .{}) else send(web, "canGoForward", bool, .{});
    }
    if (action == o.sel("selectMenuWindow:")) return forNative(send(item, "representedObject", Id, .{})) != null;
    if (action == o.sel("selectMenuTab:")) {
        const id = send(item, "representedObject", Id, .{});
        for (app.windows.items) |w| {
            if (w.closed) continue;
            for (w.tabs.items) |tab| if (eq(tab.id, id)) return true;
        }
        return false;
    }
    if (action == o.sel("action:")) {
        const tag: Action = @fromBackingInt(@intCast(send(item, "tag", isize, .{})));
        const w = active();
        if (w) |owner| if (!owner.supportsAction(tag)) return false;
        switch (tag) {
            .save_page, .print_page => {
                const owner = w orelse return false;
                const tab = owner.selected() orelse return false;
                return tab.kind == .web and tab.web != null and !owner.showingStartPage() and send(owner.native, "attachedSheet", Id, .{}) == null;
            },
            .minimize, .fullscreen => {
                const owner = w orelse return false;
                if (tag == .fullscreen) {
                    const full = send(owner.native, "styleMask", usize, .{}) & (1 << 14) != 0;
                    send(item, "setTitle:", void, .{str(if (full) "Exit Full Screen" else "Enter Full Screen")});
                }
                return true;
            },
            .bookmark_page => {
                const owner = w orelse return false;
                const tab = owner.bookmarkableTab() orelse return false;
                const present = bookmarks_service.state(owner.store.db, o.text(tab.url)) == .present;
                send(item, "setTitle:", void, .{str(if (present) "Edit Bookmark…" else "Bookmark This Page…")});
                return true;
            },
            .inspector => {
                const owner = w orelse return false;
                const tab = owner.selected() orelse return false;
                return tab.kind == .web and web_inspector.available(tab.web);
            },
            else => {},
        }
    }
    return true;
}

pub fn contextBack(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const web = send(sender, "representedObject", Id, .{});
    if (forWeb(web)) |found| found.tab.direct(send(web, "goBack", Id, .{}));
}

pub fn contextForward(_: Id, _: o.Sel, sender: Id) callconv(.c) void {
    const web = send(sender, "representedObject", Id, .{});
    if (forWeb(web)) |found| found.tab.direct(send(web, "goForward", Id, .{}));
}

pub fn installMenu() void {
    const main = o.new("NSMenu");
    defer o.release(main);
    const groups = .{
        .{ "Origami", .{ .{ "Settings…", ",", command, Action.settings }, .{ "Extensions…", "", @as(usize, 0), Action.extensions }, .{ "Quit Origami", "q", command, Action.quit } } },
        .{ "File", .{ .{ "New Tab", "t", command, Action.new_tab }, .{ "New Window", "n", command, Action.new_window }, .{ "New Private Window", "n", command | shift, Action.new_private_window }, .{ "Close Tab", "w", command, Action.close_tab }, .{ "Close Window", "w", command | shift, Action.close_window }, .{ "Close Other Tabs", "w", command | option, Action.close_others }, .{ "Reopen Last Closed", "t", command | shift, Action.reopen }, .{ "Reopen Closed Tab", "", @as(usize, 0), Action.reopen_tab }, .{ "Reopen Closed Window", "", @as(usize, 0), Action.reopen_window }, .{ "Open File…", "o", command, Action.open_file }, .{ "Save Page As…", "s", command, Action.save_page }, .{ "Print…", "p", command, Action.print_page } } },
        .{ "View", .{ .{ "Command Palette", "k", command, Action.palette }, .{ "Open Location…", "l", command, Action.address }, .{ "Reload", "r", command, Action.reload }, .{ "Reload from Origin", "r", command | option, Action.reload_origin }, .{ "Stop Loading", ".", command, Action.stop }, .{ "Actual Size", "0", command, Action.zoom_reset }, .{ "Zoom In", "+", command, Action.zoom_in }, .{ "Zoom Out", "-", command, Action.zoom_out } } },
        .{ "History", .{ .{ "Back", "[", command, Action.back }, .{ "Forward", "]", command, Action.forward }, .{ "History", "y", command, Action.history }, .{ "Downloads", "l", command | option, Action.downloads } } },
        .{ "Bookmarks", .{ .{ "Bookmark This Page…", "d", command, Action.bookmark_page }, .{ "Show Bookmarks", "b", command | option, Action.bookmarks } } },
        .{ "Develop", .{ .{ "Show Web Inspector", "i", command | option, Action.inspector }, .{ "Show Profile Folder", "", @as(usize, 0), Action.profile } } },
        .{ "Tabs", .{ .{ "Next Tab", "]", command | shift, Action.next_tab }, .{ "Previous Tab", "[", command | shift, Action.previous_tab } } },
    };
    inline for (groups) |group| {
        const menu = o.new("NSMenu");
        send(menu, "setTitle:", void, .{str(group[0])});
        if (comptime std.mem.eql(u8, group[0], "Tabs")) send(menu, "setDelegate:", void, .{app.delegate});
        // Do not register noop: for headings: AppKit uses that selector for
        // unbound keys, and WebKit would treat it as a handled page shortcut.
        const item = menuItem(main, group[0], null, "", 0, 0);
        send(item, "setSubmenu:", void, .{menu});
        inline for (group[1]) |entry| {
            _ = menuItem(menu, entry[0], "action:", entry[1], entry[2], @backingInt(entry[3]));
        }
        o.release(menu);
    }
    const app_menu = send(send(main, "itemWithTitle:", Id, .{str("Origami")}), "submenu", Id, .{});
    inline for (.{ .{ "Hide Origami", "hide:", "h", command }, .{ "Hide Others", "hideOtherApplications:", "h", command | option }, .{ "Show All", "unhideAllApplications:", "", @as(usize, 0) } }) |entry| {
        const item = menuItem(app_menu, entry[0], entry[1], entry[2], entry[3], 0);
        send(item, "setTarget:", void, .{app.application});
    }
    const quit_item = o.retain(send(app_menu, "itemWithTitle:", Id, .{str("Quit Origami")}));
    send(app_menu, "removeItem:", void, .{quit_item});
    send(app_menu, "addItem:", void, .{send(o.cls("NSMenuItem"), "separatorItem", Id, .{})});
    send(app_menu, "addItem:", void, .{quit_item});
    o.release(quit_item);
    const window_menu = o.new("NSMenu");
    defer o.release(window_menu);
    send(window_menu, "setTitle:", void, .{str("Window")});
    send(window_menu, "setDelegate:", void, .{app.delegate});
    send(menuItem(main, "Window", null, "", 0, 0), "setSubmenu:", void, .{window_menu});
    _ = menuItem(window_menu, "Minimize", "action:", "m", command, @backingInt(Action.minimize));
    _ = menuItem(window_menu, "Enter Full Screen", "action:", "f", command | control, @backingInt(Action.fullscreen));
    const front = menuItem(window_menu, "Bring All to Front", "arrangeInFront:", "", 0, 0);
    send(front, "setTarget:", void, .{app.application});
    const edit = o.new("NSMenu");
    defer o.release(edit);
    const editItem = menuItem(main, "Edit", null, "", 0, 0);
    send(editItem, "setSubmenu:", void, .{edit});
    _ = o.retain(editItem);
    send(main, "removeItem:", void, .{editItem});
    send(main, "insertItem:atIndex:", void, .{ editItem, @as(usize, 2) });
    o.release(editItem);
    inline for (.{ .{ "Undo", "undo:", "z" }, .{ "Cut", "cut:", "x" }, .{ "Copy", "copy:", "c" }, .{ "Paste", "paste:", "v" }, .{ "Select All", "selectAll:", "a" } }) |item| {
        const mi = menuItem(edit, item[0], item[1], item[2], command, 0);
        send(mi, "setTarget:", void, .{@as(Id, null)});
    }
    inline for (.{ .{ "Redo", "redo:", "z", command | shift }, .{ "Paste and Match Style", "pasteAsPlainText:", "v", command | option | shift } }) |entry| {
        const item = menuItem(edit, entry[0], entry[1], entry[2], entry[3], 0);
        send(item, "setTarget:", void, .{@as(Id, null)});
    }
    _ = menuItem(edit, "Use Selection for Find", "action:", "e", command, @backingInt(Action.find_selection));
    _ = menuItem(edit, "Find…", "action:", "f", command, @backingInt(Action.find));
    _ = menuItem(edit, "Find Next", "action:", "g", command, @backingInt(Action.find_next));
    _ = menuItem(edit, "Find Previous", "action:", "g", command | shift, @backingInt(Action.find_previous));
    send(app.application, "setMainMenu:", void, .{main});
}
