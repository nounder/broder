//! Isolated privileged WKWebViews. All calls and dispatches are main-thread only.
//! create returns an owned view. dispose revokes authority; caller then releases it.
//! Reply tokens are borrowed during dispatch. Retain/release tokens for async work;
//! cancellation makes retained tokens inert and valid() false.
const o = @import("objc.zig");
const pages = @import("internal_pages.zig");
const assets = @import("internal_assets");
pub const Dispatch = *const fn (o.Id, o.Id, o.Id, o.Id) callconv(.c) void;
pub const DirectoryCompletion = *const fn (o.Id, o.Id, o.Id) callconv(.c) void;
extern "c" fn origami_internal_create(o.Rect, ?[*:0]const u8, o.Id, Dispatch, *const fn (o.Id) callconv(.c) o.Id) o.Id;
extern "c" fn origami_internal_dispose(o.Id) void;
extern "c" fn origami_internal_load(o.Id, o.Id) void;
extern "c" fn origami_internal_notify(o.Id, o.Id) void;
extern "c" fn origami_internal_reply(o.Id, o.Id, o.Id, o.Id) void;
extern "c" fn origami_internal_token_valid(o.Id) bool;
extern "c" fn origami_internal_choose_directory(o.Id, o.Id, o.Id, DirectoryCompletion) void;
pub fn create(frame: o.Rect, class_name: ?[*:0]const u8, page: pages.Page, dispatch: Dispatch) o.Id {
    return origami_internal_create(frame, class_name, o.string(pages.url(page)), dispatch, asset);
}
pub fn dispose(web: o.Id) void {
    origami_internal_dispose(web);
}
pub fn load(web: o.Id, page: pages.Page) void {
    origami_internal_load(web, o.string(pages.url(page)));
}
pub fn notify(web: o.Id, page: pages.Page) void {
    origami_internal_notify(web, o.string(@tagName(page)));
}
pub fn reply(token: o.Id, result: o.Id) void {
    origami_internal_reply(token, result, null, null);
}
pub fn reject(token: o.Id, code: []const u8, message: []const u8) void {
    origami_internal_reply(token, null, o.string(code), o.string(message));
}
pub fn valid(token: o.Id) bool {
    return origami_internal_token_valid(token);
}
pub fn chooseDirectory(web: o.Id, token: o.Id, initial: o.Id, completion: DirectoryCompletion) void {
    origami_internal_choose_directory(web, token, initial, completion);
}
fn asset(key: o.Id) callconv(.c) o.Id {
    const value = o.text(key);
    const entries = .{
        .{ "settings/index.html", assets.settings_html },     .{ "settings/page.js", assets.settings_js },
        .{ "history/index.html", assets.history_html },       .{ "history/page.js", assets.history_js },
        .{ "extensions/index.html", assets.extensions_html }, .{ "extensions/page.js", assets.extensions_js },
        .{ "bookmarks/index.html", assets.bookmarks_html },   .{ "bookmarks/page.js", assets.bookmarks_js },
        .{ "shared/client.js", assets.client_js },            .{ "shared/style.css", assets.style_css },
    };
    inline for (entries) |entry| {
        if (@import("std").mem.eql(u8, value, entry[0])) return o.send(o.cls("NSData"), "dataWithBytes:length:", o.Id, .{ entry[1].ptr, entry[1].len });
    }
    if (@import("app_icons").preview(value)) |bytes| return o.send(o.cls("NSData"), "dataWithBytes:length:", o.Id, .{ bytes.ptr, bytes.len });
    return null;
}
extern "c" fn origami_test_internal_host() bool;
test "internal host real WebKit transport CSP authorization and cancellation" {
    try @import("std").testing.expect(origami_test_internal_host());
}
