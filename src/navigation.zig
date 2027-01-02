//! What happens as a page loads and navigates: the WKNavigationDelegate callbacks
//! and the policy decisions behind them.
const app = @import("app.zig");
const std = @import("std");
const o = @import("objc.zig");
const native_ui = @import("ui_native.zig");
const ui = @import("ui.zig");
const web_host = @import("web_host.zig");
const window_features = @import("window_features.zig");
const agent = @import("agent.zig");
const app_links = @import("app_links.zig");
const a = @import("address.zig");
const model = @import("store.zig");
const policies = @import("policies.zig");
const passkeys = @import("passkeys.zig");
const Id = o.Id;
const send = o.send;
const str = o.string;
const alloc = std.heap.c_allocator;
const origami_web_zoom_discard = app.origami_web_zoom_discard;
extern "c" fn origami_icon_links(Id, Id, ?*anyopaque, *const fn (?*anyopaque, Id) callconv(.c) void) void;
extern "c" fn origami_schedule_icon_check(Id, u64) void;
const command = app.command;
const shift = app.shift;
const option = app.option;
const Tab = app.Tab;
const Window = app.Window;
const syncExtensions = app.syncExtensions;
const notifyInternal = app.notifyInternal;
const eq = app.eq;
const value = app.value;
const report = app.report;
const webFullscreen = app.webFullscreen;
const forWeb = app.forWeb;
const presentWindow = app.presentWindow;
const makeWindowConfigured = app.makeWindowConfigured;
const openApp = app.openApp;
const reconcileActivity = app.reconcileActivity;
const closeWindow = app.closeWindow;

extern "c" fn origami_extensions_allows_subframe(Id, Id, Id) bool;
extern "c" fn origami_extensions_claims_navigation(Id, Id, Id) bool;
extern "c" fn origami_policy(Id, isize) void;
pub fn didStart(_: Id, _: o.Sel, web: Id, navigation: Id) callconv(.c) void {
    passkeys.cancel(web);
    if (forWeb(web)) |found| {
        // Any other navigation that starts is the page's own, even one that
        // overtakes what the user asked for on its way to the same address.
        if (found.tab.direction != null and navigation != found.tab.direction) {
            found.tab.direct(null);
            updateMetadata(found.window, found.tab) catch |e| report(e);
        }
        found.tab.awaiting_response = true;
        // Only a page that has not been shown yet waits for its first paint.
        // Between pages of one tab, WebKit keeps the old page until the new one
        // replaces it. A hidden view is armed again, since a navigation that
        // starts before its first paint is presented takes that paint over.
        if (send(web, "alphaValue", f64, .{}) == 0) found.tab.awaitPaint();
        found.tab.clearBlockedPopup();
        found.window.updateTabMetadata(found.tab);
        origami_web_zoom_discard(web);
        if (found.window.file_panel) |panel| if (panel.tab == found.tab) found.window.cancelFilePanel();
        if (found.window.dialog) |d| if (d.tab == found.tab) {
            found.window.finishDialog(false);
        };
        found.tab.app_link_dismissed = false;
        found.tab.clearPendingAppLink();
        if (found.tab.cell) |*cell| cell.setLoading(send(web, "isLoading", bool, .{}));
        // A load that recovers a lost response continues the visit it interrupted.
        if (navigation != found.tab.recovery) {
            o.release(found.tab.recovery);
            found.tab.recovery = null;
            found.tab.navigation_source = model.takeVisitSource(found.window.store.db, found.tab.id, found.tab.visit) catch |e| blk: {
                report(e);
                break :blk found.tab.visit;
            };
            found.tab.navigation_recorded = false;
        }
        o.release(found.tab.navigation);
        found.tab.navigation = o.retain(navigation);
        found.tab.navigation_pending = !found.tab.navigation_recorded;
        found.tab.invalidateIconLookup();
    }
}
/// WebKit can ask about a navigation response it no longer has. It moves a page
/// that isolates itself from its opener (Cross-Origin-Opener-Policy) to a new
/// process once the response arrives. If the request came through a redirect
/// that a page's own fetch left in the cache, into a site whose service worker
/// was not running, WebKit is already streaming the response to the old
/// process, which shows the page without its headers, and has nothing left for
/// the new one. Load the page again, once: in place when the old process has
/// shown it, so that it stays one history entry.
fn recoverLostResponse(web: Id, response: Id) void {
    const found = forWeb(web) orelse return;
    const tab = found.tab;
    const url = send(web, "URL", Id, .{});
    if (tab.kind != .web or url == null or (tab.recovery != null and tab.navigation == tab.recovery)) return;
    // Loading again would submit a form twice, or turn it into a plain visit.
    if (send(response, "respondsToSelector:", bool, .{o.sel("_request")})) {
        const method = send(send(response, "_request", Id, .{}), "HTTPMethod", Id, .{});
        if (method != null and !std.ascii.eqlIgnoreCase(o.text(method), "GET")) return;
    }
    const item = send(send(web, "backForwardList", Id, .{}), "currentItem", Id, .{});
    const shown = send(item, "URL", Id, .{});
    const recovery = if (shown != null and send(shown, "isEqual:", bool, .{url}))
        send(web, "goToBackForwardListItem:", Id, .{item})
    else
        send(web, "loadRequest:", Id, .{send(o.cls("NSURLRequest"), "requestWithURL:", Id, .{url})});
    o.release(tab.recovery);
    tab.recovery = o.retain(recovery);
}
pub fn responsePolicy(_: Id, _: o.Sel, web: Id, response: Id, handler: Id) callconv(.c) void {
    const resource = send(response, "response", Id, .{});
    const main = send(response, "isForMainFrame", bool, .{});
    if (resource == null) {
        // Only a response can ask to be downloaded. Without one, a download
        // would fetch the page itself into a file.
        origami_policy(handler, 0);
        if (main) recoverLostResponse(web, response);
        return;
    }
    const can_show = send(response, "canShowMIMEType", bool, .{});
    const url = send(resource, "URL", Id, .{});
    if (!can_show and send(url, "isFileURL", bool, .{})) {
        // A dropped local document must not turn into a second downloaded copy.
        origami_policy(handler, 0);
        if (main) {
            _ = send(web, "loadHTMLString:baseURL:", Id, .{ str(
                "<!doctype html><meta name=viewport content='width=device-width'><title>Cannot preview this file</title>" ++
                    "<style>:root{color-scheme:light dark}body{font:16px system-ui;max-width:38em;margin:12vh auto;padding:24px}" ++
                    "h1{font-size:24px}p{line-height:1.6}</style><h1>Cannot preview this file</h1>" ++
                    "<p>This file format cannot be displayed in the browser. Open the original file in a compatible application.</p>",
            ), url });
        }
        return;
    }
    const disposition = if (send(resource, "respondsToSelector:", bool, .{o.sel("valueForHTTPHeaderField:")})) o.text(send(resource, "valueForHTTPHeaderField:", Id, .{str("Content-Disposition")})) else "";
    var parts = std.mem.splitScalar(u8, disposition, ';');
    const attachment = std.ascii.eqlIgnoreCase(std.mem.trim(u8, parts.first(), " \t"), "attachment");
    origami_policy(handler, if (can_show and !attachment) 1 else 2);
}
fn commitVisit(w: *Window, tab: *Tab) !void {
    // The visit is to the page that arrived, not to one that may be loading next.
    const url = send(tab.web, "_committedURL", Id, .{}) orelse send(tab.web, "URL", Id, .{});
    const title = send(tab.web, "title", Id, .{});
    // An agent chat commits under a provisional address, which stops working when Origami quits.
    const visit = if (agent.owns(url)) null else try model.recordVisit(w.store.db, url, o.text(title), model.now(), &.{}, tab.id, tab.navigation_source);
    tab.visit = visit;
    if (visit != null) notifyInternal(.history, w.store.db);
    tab.navigation_pending = false;
    tab.navigation_recorded = true;
    reconcileActivity(.navigation, false);
    try updateMetadata(w, tab);
}
pub fn didCommit(_: Id, _: o.Sel, web: Id, navigation: Id) callconv(.c) void {
    const found = forWeb(web) orelse return;
    found.tab.page_opened = false;
    // Once a page has arrived, the address the user typed is behind the tab.
    // Origami's error page for it is no arrival: reloading it asks again.
    if (found.tab.assumed != null and send(web, "_unreachableURL", Id, .{}) == null) found.tab.assume(null);
    if (navigation != found.tab.navigation) return;
    found.tab.awaiting_response = false;
    if (found.tab.navigation_recorded) return;
    commitVisit(found.window, found.tab) catch |e| report(e);
    // Slow subresources can hold up both the icon delegate and didFinish.
    if (found.tab.favicon == null) origami_schedule_icon_check(web, found.tab.icon_generation);
}
pub fn didFailNavigation(_: Id, _: o.Sel, web: Id, navigation: Id, failure: Id) callconv(.c) void {
    const found = forWeb(web) orelse return;
    if (navigation != found.tab.navigation) return;
    // A navigation whose response was lost ends here; its recovery carries on.
    if (found.tab.recovery != null and navigation != found.tab.recovery) return;
    if (found.tab.kind == .web and web_host.showFailure(web, failure, web_host.unencryptedAlternative(found.tab.assumed, failure))) return;
    found.tab.awaiting_response = false;
    if (send(web, "_committedURL", Id, .{}) != null) origami_page_presented(web, navigation);
    found.tab.navigation_pending = false;
    found.tab.navigation_source = null;
    updateMetadata(found.window, found.tab) catch |e| report(e);
}
// WebKit's native same-document callback distinguishes push/pop from replace.
// No injected page scripts or URL-based guessing is needed.
pub fn sameDocument(_: Id, _: o.Sel, web: Id, _: Id, kind: isize) callconv(.c) void {
    const found = forWeb(web) orelse return;
    const tab = found.tab;
    const db = found.window.store.db;
    // replaceState keeps this visit; the normal metadata transaction updates URL/title.
    if (kind == 2) return; // _WKSameDocumentNavigationTypeSessionStateReplace
    tab.navigation_source = model.takeVisitSource(db, tab.id, tab.visit) catch |e| {
        report(e);
        return;
    };
    commitVisit(found.window, tab) catch |e| report(e);
}
extern "c" fn origami_present_page(Id, Id) void;

pub fn renderingProgress(_: Id, _: o.Sel, web: Id, _: usize) callconv(.c) void {
    const found = forWeb(web) orelse return;
    if (!found.tab.awaiting_response) origami_present_page(web, found.tab.navigation);
}
export fn origami_page_presented(web: Id, navigation: Id) void {
    const found = forWeb(web) orelse return;
    if (found.tab.navigation != navigation or found.tab.awaiting_response) return;
    send(web, "setAlphaValue:", void, .{@as(f64, 1)});
    // A view that comes on screen without a page of its own shows what its
    // opener wrote, and no longer says where it was going.
    if (found.tab.kind == .web) updateMetadata(found.window, found.tab) catch |e| report(e);
    if (found.window.selected() == found.tab) found.window.layout();
}
pub fn didFinish(_: Id, _: o.Sel, web: Id, navigation: Id) callconv(.c) void {
    const found = forWeb(web) orelse return;
    const tab = found.tab;
    const w = found.window;
    if (navigation != tab.navigation) return;
    // Empty documents can finish without a visually nonempty layout.
    tab.awaiting_response = false;
    origami_present_page(web, navigation);
    if (!tab.navigation_recorded) commitVisit(w, tab) catch |e| report(e);
    updateMetadata(w, tab) catch |e| report(e);
    if (!tab.web_icon_offered) requestFavicon(tab);
    w.updateTabMetadata(tab);
}
const IconLookup = struct { tab_id: Id, generation: u64 };
export fn origami_check_loading_icon(web: Id, generation: u64) void {
    const found = forWeb(web) orelse return;
    if (found.tab.icon_generation == generation and found.tab.favicon == null) requestFavicon(found.tab);
}
export fn origami_web_icon(web: Id, url: Id, offer: Id) void {
    const found = forWeb(web) orelse return;
    const tab = found.tab;
    if (tab.awaiting_response or tab.web_icon_offered or tab.kind != .web) return;
    tab.invalidateIconLookup();
    tab.web_icon_offered = true;
    tab.icon_candidates = o.retain(send(o.cls("NSArray"), "arrayWithObject:", Id, .{send(url, "absoluteString", Id, .{})}));
    advanceIcon(found.window, tab, offer);
}

pub fn requestFavicon(tab: *Tab) void {
    if (tab.kind != .web or tab.web == null) return;
    tab.invalidateIconLookup();
    const context = alloc.create(IconLookup) catch return;
    context.* = .{ .tab_id = o.retain(tab.id), .generation = tab.icon_generation };
    origami_icon_links(tab.web, str(@embedFile("favicon_candidates.js")), context, iconAddresses);
}
fn iconAddresses(raw: ?*anyopaque, result: Id) callconv(.c) void {
    const context: *IconLookup = @ptrCast(@alignCast(raw.?));
    defer {
        o.release(context.tab_id);
        alloc.destroy(context);
    }
    for (app.windows.items) |w| {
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
            advanceIcon(w, tab, null);
            return;
        }
    }
}
fn advanceIcon(w: *Window, tab: *Tab, offer: Id) void {
    const count = send(tab.icon_candidates, "count", usize, .{});
    while (tab.icon_candidate < count) {
        const candidate = a.url(o.text(send(tab.icon_candidates, "objectAtIndex:", Id, .{tab.icon_candidate})));
        switch (w.iconCache().getWithOffer(candidate, model.now(), offer)) {
            .pending => return,
            .ready => |image| {
                tab.icon_candidate += 1;
                if (image != null) {
                    o.release(tab.favicon);
                    tab.favicon = o.retain(image);
                    w.iconCache().rememberPage(a.url(o.text(tab.url)), candidate);
                    tab.icon_candidate = count;
                    w.updateTabMetadata(tab);
                    return;
                }
                // A failed offer can still have other sizes or a usable root icon.
                if (tab.web_icon_offered) return requestFavicon(tab);
            },
        }
    }
}
pub fn iconsChanged() void {
    for (app.windows.items) |w| {
        if (w.closed) continue;
        for (w.tabs.items) |tab| advanceIcon(w, tab, null);
    }
}
/// The address a tab shows, saves and reports. A page can start a navigation
/// that never arrives and stay on screen meanwhile, so a page's own navigation
/// shows the page until the destination replaces it. Where the tab is going
/// shows only for a navigation the user started through Origami, for a view
/// that has no page yet and stays hidden until it has one, and for Origami's
/// own error page for an address that failed.
///
/// A view a page opened holds, until a page of its own arrives, the empty
/// document its opener can write into. It says where it is going only while
/// it is hidden and on its way there. Once the navigation has ended, or the
/// opener's writing has brought the view on screen, it says about:blank,
/// whatever address it was opened onto or is sent to next.
fn shownURL(tab: *Tab) Id {
    const active = send(tab.web, "URL", Id, .{});
    if (tab.direction != null) return active;
    const committed = send(tab.web, "_committedURL", Id, .{});
    if (committed == null) {
        // A view of the user's own has nothing to show but what it was sent
        // for, and keeps that address when the load stops or its page is lost.
        if (!tab.page_opened) return active;
        if (!tab.awaitsPage()) return a.url("about:blank");
        // Still hidden. Before WebKit starts the request the view was opened
        // for, there is nothing to say yet.
        return active orelse if (tab.navigation != null) a.url("about:blank") else null;
    }
    const failed = send(tab.web, "_unreachableURL", Id, .{});
    return if (failed != null and send(failed, "isEqual:", bool, .{active})) active else committed;
}
pub fn updateMetadata(w: *Window, tab: *Tab) !void {
    const url = shownURL(tab);
    const title = send(tab.web, "title", Id, .{});
    if (url == null) return;
    const text = str(a.absolute(url));
    const url_changed = !eq(tab.url, text);
    const was_empty = o.text(tab.url).len == 0;
    const title_changed = o.text(title).len > 0 and !eq(tab.title, title);
    if (!url_changed and !title_changed) return;
    const next_title = if (title_changed) title else tab.title;
    // URL KVO can arrive before didStart marks a new load pending. Only the
    // committed document may update an existing visit during that interval.
    const update_visit = !tab.navigation_pending and eq(url, send(tab.web, "_committedURL", Id, .{}));
    // Commit tab and history together before updating the cached state. A failed
    // write must remain eligible for the next callback, even if values repeat.
    const db = w.store.db;
    try db.exec("BEGIN IMMEDIATE");
    errdefer db.exec("ROLLBACK") catch {};
    try db.execute("UPDATE tabs SET url=?,title=? WHERE id=?", &.{ value(text), value(next_title), value(tab.id) });
    if (update_visit) if (tab.visit) |id| {
        try db.execute("UPDATE visits SET title=? WHERE id=? AND title IS NOT ?", &.{ value(next_title), .{ .integer = id }, value(next_title) });
        if (url_changed) try db.execute("UPDATE visits SET url=? WHERE id=? AND url IS NOT ?", &.{ value(text), .{ .integer = id }, value(text) });
    };
    try db.exec("COMMIT");
    if (update_visit and tab.visit != null) notifyInternal(.history, db);
    if (url_changed) w.navigationIcon(tab, url);
    // A chat page that gives way to another page, even another chat, is over;
    // one that renames itself to its thread is not, which the realm can tell.
    if (url_changed) agent.left(o.text(tab.url), o.text(text));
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
            w.clearNativePage();
            w.layout();
        }
        try w.attach();
    }
}
pub fn webChanged(_: ?*anyopaque, web: Id, changes: c_uint) callconv(.c) void {
    std.debug.assert(send(o.cls("NSThread"), "isMainThread", bool, .{}));
    // Resolve ownership at delivery time: a live WebView can move to a child
    // window, and a replaced/closed WebView must never update its old tab.
    const found = forWeb(web) orelse return;
    // Nothing the user asked for is on its way once the tab has stopped loading.
    if (found.tab.direction != null and !send(web, "isLoading", bool, .{})) found.tab.direct(null);
    // Audio alone changes only the speaker and the space it takes in this
    // tab. Leave the other tabs, extension toolbars and page layout alone.
    if (changes == 4) {
        const playing = send(web, "_isPlayingAudio", bool, .{});
        if (found.window.popup_header) |*header| {
            header.setPlayingAudio(playing);
        } else if (found.tab.cell) |*cell| cell.setPlayingAudio(playing);
        return;
    }
    if (found.tab.kind == .web and changes & 1 != 0) {
        updateMetadata(found.window, found.tab) catch |e| report(e);
    }
    // Loading also changes on cancellation and failed provisional navigation.
    if (changes & (1 | 4) != 0) found.window.updateTabMetadata(found.tab);
    if (changes & 2 != 0 and !webFullscreen(web)) found.window.attach() catch |e| report(e);
    if (found.tab.kind == .web) {
        syncExtensions();
        found.window.layout();
    }
}
pub fn websiteURL(url: Id) bool {
    const scheme = o.text(send(url, "scheme", Id, .{}));
    inline for (.{ "https", "http", "file", "about", "data", "blob" }) |allowed| {
        if (std.ascii.eqlIgnoreCase(scheme, allowed)) return true;
    }
    return false;
}
/// Whether the icon of a blocked window may open `url` for the frame that
/// asked. Origami loads that address itself, and WebKit lets such a load reach
/// what it refuses a page: a file on this Mac, or a `data:` page that stands
/// under no site's name. The icon opens only what the page's own window.open
/// would have: web addresses, and a local file for a page that is one itself.
fn opensFromIcon(action: Id, url: Id) bool {
    const scheme = o.text(send(url, "scheme", Id, .{}));
    inline for (.{ "https", "http", "about", "blob" }) |allowed| {
        if (std.ascii.eqlIgnoreCase(scheme, allowed)) return true;
    }
    if (!std.ascii.eqlIgnoreCase(scheme, "file")) return false;
    const source = send(action, "sourceFrame", Id, .{});
    return source != null and std.ascii.eqlIgnoreCase(o.text(send(send(source, "securityOrigin", Id, .{}), "protocol", Id, .{})), "file");
}
fn userInitiated(action: Id) bool {
    return send(action, "respondsToSelector:", bool, .{o.sel("_isUserInitiated")}) and send(action, "_isUserInitiated", bool, .{});
}
fn redirected(action: Id) bool {
    return send(action, "respondsToSelector:", bool, .{o.sel("_isRedirect")}) and send(action, "_isRedirect", bool, .{});
}
fn openExternalNavigation(w: *Window, tab: *Tab, action: Id, url: Id) void {
    const scheme_name = send(send(url, "scheme", Id, .{}), "lowercaseString", Id, .{});
    const scheme = o.text(scheme_name);
    if (tab.kind != .web or scheme.len == 0 or std.mem.eql(u8, scheme, "origami") or extensionScheme(scheme)) return;
    const frame = send(action, "targetFrame", Id, .{});
    const gesture = userInitiated(action);
    // Download buttons often launch handlers such as magnet: through a hidden
    // iframe. Only a user gesture lets a frame open an app, never an embedded ad.
    if ((frame != null and !send(frame, "isMainFrame", bool, .{}) and !gesture) or send(action, "shouldPerformDownload", bool, .{})) return;
    if (tab.app_link_dismissed and !gesture) return;
    // A page cannot swap the link behind a prompt the user is about to answer.
    if (w.dialog) |d| if (d.tab == tab) return;
    const apps = app_links.handlers(url);
    const source = send(action, "sourceFrame", Id, .{});
    const origin = if (source != null) a.origin(policies.originURL(send(source, "securityOrigin", Id, .{}))) else null;
    const remembered = app_links.remembered(w.store.db, if (origin != null) o.text(origin) else null, scheme, apps) catch |e| blk: {
        report(e);
        break :blk app_links.Remembered{};
    };
    if (remembered.forgotten) notifyInternal(.settings, w.store.db);
    if (send(apps, "count", usize, .{}) == 0) {
        var buffer: [256]u8 = undefined;
        // Pages probe for installed apps; only explain a link the user chose.
        if (gesture and w.selected() == tab) w.showNotice(tab, "Can\u{2019}t Open Link", std.fmt.bufPrint(&buffer, "No app on this Mac can open {s}: links.", .{scheme}) catch "No app on this Mac can open this link.");
        return;
    }
    if (remembered.app != null or app_links.trusted(scheme)) {
        openApp(tab, url, remembered.app orelse send(apps, "objectAtIndex:", Id, .{@as(usize, 0)}));
        return;
    }
    if (w.selected() != tab) {
        tab.clearPendingAppLink();
        tab.pending_app_link = .{ .url = o.retain(url), .scheme = o.retain(scheme_name), .origin = o.retain(origin) };
        return;
    }
    w.showAppLink(tab, url, scheme, origin, apps);
}
pub fn appLinkPicked(w: *Window, _: ui.Picker) void {
    w.updateAppLink();
}
/// Extensions installed before Origami adopted Chromium's scheme keep WebKit's.
fn extensionScheme(scheme: []const u8) bool {
    return std.ascii.eqlIgnoreCase(scheme, "webkit-extension") or std.ascii.eqlIgnoreCase(scheme, "chrome-extension");
}
pub fn decidePolicy(_: Id, _: o.Sel, web: Id, action: Id, handler: Id) callconv(.c) void {
    const found = forWeb(web) orelse {
        origami_policy(handler, 0);
        return;
    };
    const url = send(send(action, "request", Id, .{}), "URL", Id, .{});
    const scheme = o.text(send(url, "scheme", Id, .{}));
    if (std.ascii.eqlIgnoreCase(scheme, "origami")) {
        origami_policy(handler, 0);
        return;
    }
    if (extensionScheme(scheme)) {
        const frame = send(action, "targetFrame", Id, .{});
        const allowed = found.window.mode == .regular and app.extension_manager != null and frame != null and
            !send(frame, "isMainFrame", bool, .{}) and origami_extensions_allows_subframe(app.extension_manager, web, url);
        origami_policy(handler, if (allowed) 3 else 0);
        return;
    }
    // A sign-in window an extension opened ends at a redirect address that
    // names no real site. The extension gets the address; nothing loads it.
    if (found.window.mode == .regular and app.extension_manager != null) {
        const frame = send(action, "targetFrame", Id, .{});
        if (frame != null and send(frame, "isMainFrame", bool, .{}) and origami_extensions_claims_navigation(app.extension_manager, web, url)) {
            origami_policy(handler, 0);
            return;
        }
    }
    if (!websiteURL(url)) {
        // Resolve app callbacks for links, script navigation and HTTP redirects
        // alike. Cancel WebKit's load before handing off the original URL.
        _ = o.retain(url);
        defer o.release(url);
        origami_policy(handler, 0);
        openExternalNavigation(found.window, found.tab, action, url);
        return;
    }
    // The agent's server never redirects, so a redirect to one of its chats is
    // another site's doing, and the chat page would go on to ask the agent for
    // that chat. The server cannot tell: a browser reports where a navigation
    // began, and this one began with the user opening the other site.
    if (agent.owns(url) and redirected(action)) {
        origami_policy(handler, 0);
        return;
    }
    const flags = send(action, "modifierFlags", usize, .{});
    const type_ = send(action, "navigationType", isize, .{});
    // A middle click on a link opens it as a Command-click does. WebKit numbers
    // the buttons of a navigation action 1 (left), 2 (right) and 4 (middle).
    const middle = send(action, "buttonNumber", isize, .{}) == 4;
    if (type_ == 0 and (flags & command != 0 or middle)) {
        if (flags & option != 0) {
            _ = found.window.childWindowFrom(url, true, found.tab.visit) catch |e| {
                report(e);
            };
        } else if (!found.window.popup) {
            _ = found.window.addLinkTab(found.tab.id, url, flags & shift != 0) catch |e| {
                report(e);
            };
            found.window.sync() catch |e| report(e);
        }
        origami_policy(handler, 0);
        return;
    }
    origami_policy(handler, if (send(action, "shouldPerformDownload", bool, .{})) 2 else 3);
}
pub fn createWeb(_: Id, _: o.Sel, web: Id, configuration: Id, action: Id, features: Id) callconv(.c) Id {
    const requested = send(send(action, "request", Id, .{}), "URL", Id, .{});
    const found = forWeb(web) orelse return null;
    if (action != null and !userInitiated(action)) {
        // WebKit's automatic-window preference is enabled only to observe these
        // requests. Block here before external handoff or any UI allocation.
        const previous_notice = if (found.tab.blocked_popup) |popup| popup.notice_until else null;
        found.tab.clearBlockedPopup();
        if (requested != null and opensFromIcon(action, requested)) {
            found.tab.blocked_popup = .{ .configuration = o.retain(configuration), .request = o.retain(send(action, "request", Id, .{})), .features = o.retain(features), .notice_until = previous_notice orelse model.now() + 4 };
            // Repeated requests replace the pending request without queuing a
            // timer for every blocked window or extending the notice forever.
            if (previous_notice == null) send(app.delegate, "performSelector:withObject:afterDelay:", void, .{ o.sel("popupNoticeExpired:"), web, @as(f64, 4) });
        }
        found.window.updateTabMetadata(found.tab);
        return null;
    }
    if (requested != null and a.absolute(requested).len != 0 and !websiteURL(requested)) {
        // New-window requests can reach the UI delegate before navigation
        // policy. Hand off app URLs here without allocating an empty tab.
        openExternalNavigation(found.window, found.tab, action, requested);
        return null;
    }
    return createRequestedWeb(found.window, found.tab, configuration, requested, features) catch |e| {
        report(e);
        return null;
    };
}
pub fn popupNoticeExpired(_: Id, _: o.Sel, web: Id) callconv(.c) void {
    if (forWeb(web)) |found| found.window.updateTabMetadata(found.tab);
}
pub fn createRequestedWeb(source: *Window, opener: *Tab, configuration: Id, requested: Id, features: Id) !Id {
    const popup = window_features.wantsPopup(features);
    // Ordinary links from a popup get a normal browser window. Never turn an
    // OAuth dialog into an invisible multi-tab container.
    const separate = popup or source.popup;
    const destination = if (separate) try makeWindowConfigured(null, null, false, source.mode, source, .{ .popup = popup, .features = features, .present = false }) else source;
    errdefer if (separate) {
        closeWindow(destination);
        send(destination.native, "close", void, .{});
    };
    const id = if (separate) try destination.store.add(.web, null, true) else try destination.addLinkTab(opener.id, null, false);
    errdefer {
        destination.store.db.execute("DELETE FROM tabs WHERE id=?", &.{value(id)}) catch {};
        if (!separate) destination.sync() catch {};
    }
    try model.setVisitSource(destination.store.db, id, opener.visit);
    // Construct the related WebView before sync can show the empty-tab palette.
    // WebKit's supplied configuration preserves window.opener, named targets,
    // sessionStorage and POST bodies; WebKit performs navigation after return.
    try destination.syncTabs();
    for (destination.tabs.items) |tab| if (eq(tab.id, id)) {
        destination.createWebView(tab, configuration);
        tab.page_opened = true;
        // WebKit starts this request after the delegate returns. Use its known
        // destination now so target=_blank tabs never begin with a cached globe.
        if (requested != null) destination.navigationIcon(tab, requested);
        try destination.sync();
        if (separate) presentWindow(destination.native);
        return tab.web;
    };
    return error.MissingCreatedTab;
}
pub fn webClosed(_: Id, _: o.Sel, web: Id) callconv(.c) void {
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
