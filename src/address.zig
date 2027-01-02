//! URL helpers shared across the app: parsing, origins and loopback rewriting.
//! Interpreting typed omnibox text lives in omnibox/input.zig.
const std = @import("std");
const o = @import("objc.zig");
const Id = o.Id;

extern "c" fn inet_aton([*:0]const u8, *u32) c_int;

/// WebKit refuses every load of the unspecified address (0.0.0.0, [::]) so
/// pages cannot reach local services through it. Like Chrome, an address the
/// user typed or opened from another app still reaches the local server: the
/// OS would route it to loopback anyway. Page-initiated loads stay blocked.
pub fn loopback(value: Id) Id {
    const scheme = o.text(o.send(value, "scheme", Id, .{}));
    if (!std.ascii.eqlIgnoreCase(scheme, "http") and !std.ascii.eqlIgnoreCase(scheme, "https")) return value;
    const components = o.send(o.cls("NSURLComponents"), "componentsWithURL:resolvingAgainstBaseURL:", Id, .{ value, false });
    if (components == null) return value;
    const host = o.text(o.send(value, "host", Id, .{}));
    var buffer: [64]u8 = undefined;
    const replacement = if (std.Io.net.Ip6Address.parse(host, 0)) |ip6|
        (if (std.mem.allEqual(u8, &ip6.bytes, 0)) "[::1]" else return value)
    else |_| ipv4: {
        // WebKit's URL parser reads "0", "0x0" and "0.0" as 0.0.0.0, as inet_aton does.
        const name = std.mem.trimEnd(u8, host, ".");
        if (name.len == 0 or name.len >= buffer.len) return value;
        @memcpy(buffer[0..name.len], name);
        buffer[name.len] = 0;
        var address: u32 = undefined;
        if (inet_aton(buffer[0..name.len :0], &address) == 0 or address != 0) return value;
        break :ipv4 "127.0.0.1";
    };
    const string = o.send(components, "string", Id, .{});
    const range = o.send(components, "rangeOfHost", o.Range, .{});
    if (range.location == std.math.maxInt(isize)) return value;
    const rewritten = o.send(string, "stringByReplacingCharactersInRange:withString:", Id, .{ range, o.string(replacement) });
    return o.send(o.cls("NSURL"), "URLWithString:", Id, .{rewritten}) orelse value;
}
pub fn url(text: []const u8) Id {
    return o.send(o.cls("NSURL"), "URLWithString:", Id, .{o.string(text)});
}
pub fn absolute(value: Id) []const u8 {
    return o.text(o.send(value, "absoluteString", Id, .{}));
}
pub fn origin(value: Id) Id {
    const scheme = o.send(o.send(value, "scheme", Id, .{}), "lowercaseString", Id, .{});
    const s = o.text(scheme);
    if (!std.mem.eql(u8, s, "http") and !std.mem.eql(u8, s, "https")) return null;
    const host = o.text(o.send(o.send(value, "host", Id, .{}), "lowercaseString", Id, .{}));
    if (host.len == 0) return null;
    const port = o.send(o.send(value, "port", Id, .{}), "integerValue", isize, .{});
    const standard = port == 0 or (port == 80 and std.mem.eql(u8, s, "http")) or (port == 443 and std.mem.eql(u8, s, "https"));
    var buf: [4096]u8 = undefined;
    const ipv6 = std.mem.indexOfScalar(u8, host, ':') != null and !std.mem.startsWith(u8, host, "[");
    const base = std.fmt.bufPrint(&buf, "{s}://{s}{s}{s}", .{ s, if (ipv6) "[" else "", host, if (ipv6) "]" else "" }) catch return null;
    if (standard) return o.string(base);
    const suffix = std.fmt.bufPrint(buf[base.len..], ":{d}", .{port}) catch return null;
    return o.string(buf[0 .. base.len + suffix.len]);
}
pub fn secure(value: Id) bool {
    const scheme = o.text(o.send(value, "scheme", Id, .{}));
    const host = o.text(o.send(o.send(value, "host", Id, .{}), "lowercaseString", Id, .{}));
    return host.len > 0 and (std.ascii.eqlIgnoreCase(scheme, "https") or (std.ascii.eqlIgnoreCase(scheme, "http") and
        (std.mem.eql(u8, host, "localhost") or std.mem.endsWith(u8, host, ".localhost") or std.mem.eql(u8, host, "127.0.0.1") or std.mem.eql(u8, host, "::1"))));
}
/// The page travels without encryption between this Mac and another computer,
/// so anyone on the way can read or change it. A server on this Mac is not
/// marked, whichever of its own addresses it answers on.
pub fn unencrypted(value: Id) bool {
    if (!std.ascii.eqlIgnoreCase(o.text(o.send(value, "scheme", Id, .{})), "http") or secure(value)) return false;
    const ip = std.Io.net.Ip4Address.parse(o.text(o.send(value, "host", Id, .{})), 0) catch return true;
    return ip.bytes[0] != 127;
}

test "loopback rewrites only unspecified http hosts" {
    const p = o.pool();
    defer o.release(p);
    try std.testing.expectEqualStrings("http://127.0.0.1:4010/", absolute(loopback(url("http://0.0.0.0:4010/"))));
    try std.testing.expectEqualStrings("http://[::1]:80/a", absolute(loopback(url("http://[::]:80/a"))));
    for ([_][]const u8{ "http://0.0.0.1/", "http://10.0.0.0/", "http://[::2]/", "http://example.com/0.0.0.0", "file:///0.0.0.0", "http://0.example/" }) |text|
        try std.testing.expectEqualStrings(text, absolute(loopback(url(text))));
}

test "origins normalize ports case and IPv6; insecure origins stay denied" {
    const p = o.pool();
    defer o.release(p);
    try std.testing.expectEqualStrings("https://example.com", o.text(origin(url("https://Example.COM:443/a"))));
    try std.testing.expectEqualStrings("http://[::1]:8080", o.text(origin(url("http://[::1]:8080/a"))));
    try std.testing.expect(secure(url("https://example.com")));
    try std.testing.expect(secure(url("http://sub.localhost")));
    try std.testing.expect(!secure(url("http://example.com")));
    try std.testing.expect(origin(url("file:///tmp/a")) == null);
    // Only HTTP to another computer is marked: a file or this Mac's own server is not.
    for ([_][]const u8{ "http://example.com/a", "HTTP://Example.com", "http://192.168.1.1/", "http://nas.lan:8080/" }) |text| try std.testing.expect(unencrypted(url(text)));
    for ([_][]const u8{ "https://example.com/", "http://localhost:3000/", "http://app.localhost/", "http://127.0.0.1:8000/", "http://127.0.0.2/", "http://[::1]/", "file:///tmp/a", "about:blank", "data:text/html,a" }) |text| try std.testing.expect(!unencrypted(url(text)));
}
