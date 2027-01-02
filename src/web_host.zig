//! Website-only WebKit setup. Privileged internal documents use internal_bridge
//! and never pass through this configuration or receive these website hooks.
const std = @import("std");
const o = @import("objc.zig");
const adblock = @import("adblock.zig");
const inspector = @import("web_inspector.zig");
const passkeys = @import("passkeys.zig");
extern "c" var NSURLErrorDomain: o.Id;
extern "c" var NSURLErrorFailingURLErrorKey: o.Id;
extern "c" var NSURLErrorFailingURLStringErrorKey: o.Id;
extern "c" fn origami_geolocation_configure(o.Id) void;

fn failingURL(failure: o.Id) o.Id {
    const info = o.send(failure, "userInfo", o.Id, .{});
    if (o.send(info, "objectForKey:", o.Id, .{NSURLErrorFailingURLErrorKey})) |url| return url;
    const text = o.send(info, "objectForKey:", o.Id, .{NSURLErrorFailingURLStringErrorKey}) orelse return null;
    return o.send(o.cls("NSURL"), "URLWithString:", o.Id, .{text});
}

fn escaped(text: o.Id) o.Id {
    var result = text;
    inline for (.{ .{ "&", "&amp;" }, .{ "<", "&lt;" }, .{ ">", "&gt;" }, .{ "\"", "&quot;" } }) |replacement| {
        result = o.send(result, "stringByReplacingOccurrencesOfString:withString:", o.Id, .{ o.string(replacement[0]), o.string(replacement[1]) });
    }
    return result;
}

/// Whether two HTTPS addresses name one resource, however each is spelled:
/// WebKit reports "https://example.com" back as "https://example.com/".
fn sameResource(one: o.Id, other: o.Id) bool {
    const Part = struct {
        fn port(url: o.Id) isize {
            const number = o.send(o.send(url, "port", o.Id, .{}), "integerValue", isize, .{});
            return if (number == 443) 0 else number;
        }
        fn path(url: o.Id) []const u8 {
            const text = o.text(o.send(url, "path", o.Id, .{}));
            return if (text.len == 0) "/" else text;
        }
    };
    return std.ascii.eqlIgnoreCase(o.text(o.send(one, "host", o.Id, .{})), o.text(o.send(other, "host", o.Id, .{}))) and
        Part.port(one) == Part.port(other) and std.mem.eql(u8, Part.path(one), Part.path(other)) and
        std.mem.eql(u8, o.text(o.send(one, "query", o.Id, .{})), o.text(o.send(other, "query", o.Id, .{})));
}

/// `assumed` is an address the user typed without a scheme, for which Origami
/// chose "https://". When that very address is what failed, and in a way that
/// leaves HTTP a chance, this is the same address over HTTP, for the error page
/// to offer; otherwise null. A site that cannot be found, or a Mac that is
/// offline, would not answer over HTTP either, and a site that redirected
/// somewhere first does speak HTTPS.
pub fn unencryptedAlternative(assumed: o.Id, failure: o.Id) o.Id {
    if (assumed == null or failure == null or !o.send(o.send(failure, "domain", o.Id, .{}), "isEqualToString:", bool, .{NSURLErrorDomain})) return null;
    switch (o.send(failure, "code", isize, .{})) {
        // Timed out, cannot connect, connection lost; no secure connection, or a certificate that cannot be trusted.
        -1001, -1004, -1005, -1200, -1201, -1202, -1203, -1204 => {},
        else => return null,
    }
    const failed = failingURL(failure);
    if (!std.ascii.eqlIgnoreCase(o.text(o.send(failed, "scheme", o.Id, .{})), "https") or !sameResource(assumed, failed)) return null;
    const components = o.send(o.cls("NSURLComponents"), "componentsWithURL:resolvingAgainstBaseURL:", o.Id, .{ assumed, false });
    o.send(components, "setScheme:", void, .{o.string("http")});
    return o.send(components, "URL", o.Id, .{});
}

/// Keep a failed redirect's destination attached to WebKit's error document,
/// instead of displaying the previous page under the attempted address.
/// `unencrypted` is the address to offer in its place, from
/// `unencryptedAlternative`, or null.
pub fn showFailure(web: o.Id, failure: o.Id, unencrypted: o.Id) bool {
    if (failure == null) return false;
    const code = o.send(failure, "code", isize, .{});
    const domain = o.send(failure, "domain", o.Id, .{});
    if (code == -999 and o.send(domain, "isEqualToString:", bool, .{NSURLErrorDomain})) return false; // NSURLErrorCancelled
    // WebKit reports a media-document handoff as WebKitErrorPlugInHandledLoad
    // (204). Replacing that document with an error page destroys its player.
    if ((code == 102 or code == 204) and o.send(domain, "isEqualToString:", bool, .{o.string("WebKitErrorDomain")})) return false;
    const url = failingURL(failure) orelse return false;
    const scheme = o.send(url, "scheme", o.Id, .{});
    if (!o.send(scheme, "isEqualToString:", bool, .{o.string("http")}) and !o.send(scheme, "isEqualToString:", bool, .{o.string("https")})) return false;
    const selector = o.sel("_loadAlternateHTMLString:baseURL:forUnreachableURL:");
    if (!o.send(web, "respondsToSelector:", bool, .{selector})) return false;
    const html = o.new("NSMutableString");
    defer o.release(html);
    const append = struct {
        fn text(to: o.Id, value: o.Id) void {
            o.send(to, "appendString:", void, .{value});
        }
    }.text;
    append(html, o.string(
        "<!doctype html><meta charset=utf-8>" ++
            "<meta http-equiv=Content-Security-Policy content=\"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\">" ++
            "<title>Unable to open this page</title>" ++
            "<style>:root{color-scheme:light dark}body{font:16px system-ui;max-width:38em;margin:12vh auto;padding:24px}h1{font-size:24px}p{line-height:1.6}" ++
            "#unencrypted{margin-top:2.5em;padding-top:1em;border-top:1px solid color-mix(in srgb,currentColor 18%,transparent)}</style>" ++
            "<h1>Unable to open this page</h1><p>",
    ));
    append(html, escaped(o.send(failure, "localizedDescription", o.Id, .{})));
    append(html, o.string("</p><p>Check the connection and reload to try again.</p>"));
    if (unencrypted != null) {
        // The link is the question: nothing loads over HTTP until the user follows it.
        const address = escaped(o.send(unencrypted, "absoluteString", o.Id, .{}));
        append(html, o.string("<div id=unencrypted><p>You typed this address without http:// or https://, so Origami tried the encrypted one, and the site did not answer it. " ++
            "Some older sites only work without encryption. Anyone on the network can read or change what such a page shows and what you send to it.</p><p><a href=\""));
        append(html, address);
        append(html, o.string("\">Open "));
        append(html, address);
        append(html, o.string(" without encryption</a></p></div>"));
    }
    o.send(web, "_loadAlternateHTMLString:baseURL:forUnreachableURL:", void, .{ html, url, url });
    return true;
}

/// WebKit throttles page rendering to ~60fps on ProMotion displays unless this
/// feature is off. It is read only when a web view is created.
pub fn near60FPSFeature() o.Id {
    const Cache = struct {
        var resolved = false;
        var feature: o.Id = null;
    };
    if (Cache.resolved) return Cache.feature;
    Cache.resolved = true;
    const preferences = o.cls("WKPreferences");
    if (!o.send(preferences, "respondsToSelector:", bool, .{o.sel("_features")})) return null;
    if (!o.send(preferences, "instancesRespondToSelector:", bool, .{o.sel("_setEnabled:forFeature:")})) return null;
    const features = o.send(preferences, "_features", o.Id, .{});
    for (0..o.send(features, "count", usize, .{})) |i| {
        const feature = o.send(features, "objectAtIndex:", o.Id, .{i});
        if (!o.send(feature, "respondsToSelector:", bool, .{o.sel("key")})) continue;
        if (o.send(o.send(feature, "key", o.Id, .{}), "isEqualToString:", bool, .{o.string("PreferPageRenderingUpdatesNear60FPSEnabled")})) {
            Cache.feature = o.retain(feature);
            break;
        }
    }
    return Cache.feature;
}
pub fn configure(config: o.Id, website_data: o.Id, blocker: ?*adblock.Blocker, high_refresh_rate: bool) void {
    origami_geolocation_configure(config);
    o.send(config, "_setMediaCaptureEnabled:", void, .{true});
    if (website_data != null) o.send(config, "setWebsiteDataStore:", void, .{website_data});
    const preferences = o.send(config, "preferences", o.Id, .{});
    // Capture unsolicited requests in our UI delegate so the source tab can
    // offer an explicit open action. The delegate blocks before allocating UI.
    o.send(preferences, "setJavaScriptCanOpenWindowsAutomatically:", void, .{true});
    o.send(preferences, "setElementFullscreenEnabled:", void, .{true});
    _ = inspector.configure(preferences);
    if (near60FPSFeature()) |feature| o.send(preferences, "_setEnabled:forFeature:", void, .{ !high_refresh_rate, feature });
    if (blocker) |b| b.apply(o.send(config, "userContentController", o.Id, .{}));
}
pub fn create(frame: o.Rect, config: o.Id, delegate: o.Id, private: bool, user_agent: o.Id) o.Id {
    const web = o.send(o.send(o.cls("OrigamiWebView"), "alloc", o.Id, .{}), "initWithFrame:configuration:", o.Id, .{ frame, config });
    _ = passkeys.register(web);
    _ = inspector.configureWindow(web, delegate);
    o.send(web, "setNavigationDelegate:", void, .{delegate});
    o.send(web, "setUIDelegate:", void, .{delegate});
    o.send(web, "setAllowsBackForwardNavigationGestures:", void, .{true});
    o.send(web, "setAllowsMagnification:", void, .{true});
    o.send(web, "setInspectable:", void, .{!private});
    o.send(web, "setCustomUserAgent:", void, .{user_agent});
    return web;
}
