//! Interprets text typed into the omnibox as a navigation or a web search.
//!
//! Explicit forms (schemes, file paths, internal pages, IP literals) are parsed
//! here with Foundation's escaping and IDN semantics; whether a bare host names
//! a site is host.zig's decision, and whether its TLD exists is tld.zig's.
const std = @import("std");
const o = @import("../objc.zig");
const address = @import("../address.zig");
const host = @import("host.zig");
const Id = o.Id;
pub const Engine = @import("engine.zig").Engine;

pub const Kind = enum {
    navigation,
    search,
    /// Looks like a host, but its TLD is unknown: search, offering `alternate`.
    ambiguous,
};

pub const Destination = struct {
    /// What Enter opens: the address for `.navigation`, otherwise the search.
    url: Id,
    text: []const u8,
    kind: Kind,
    /// For `.ambiguous`, the address the text could also name.
    alternate: Id = null,
    force_search: bool = false,
    /// The text named a site without a scheme, so the "https://" of its
    /// address (`url`, or `alternate` when ambiguous) is Origami's choice. If
    /// the site does not answer it, the user is offered the address over HTTP.
    assumed: bool = false,
};

/// Borrowed NSURL, with Foundation's escaping, Unicode and filesystem semantics.
pub fn resolve(input: []const u8) Id {
    return if (interpret(input)) |destination| destination.url else null;
}

/// Keeps intent separate from the destination host; all returned values are borrowed.
pub fn interpret(input: []const u8) ?Destination {
    return interpretWithEngine(input, .duckduckgo);
}

pub fn interpretWithEngine(input: []const u8, engine: Engine) ?Destination {
    const whitespace = o.send(o.cls("NSCharacterSet"), "whitespaceAndNewlineCharacterSet", Id, .{});
    var trimmed = o.send(o.string(input), "stringByTrimmingCharactersInSet:", Id, .{whitespace});
    var text = o.text(trimmed);
    if (text.len == 0) return null;
    // An explicit search escape hatch for otherwise URL-shaped queries.
    const force_search = text[0] == '?';
    if (force_search) {
        trimmed = o.send(o.string(text[1..]), "stringByTrimmingCharactersInSet:", Id, .{whitespace});
        text = o.text(trimmed);
        if (text.len == 0) return null;
    } else switch (classify(text, trimmed, whitespace)) {
        .navigation => |url| return .{ .url = address.loopback(url), .text = text, .kind = .navigation, .assumed = assumed(text, url) },
        .ambiguous => |url| return .{ .url = engine.target().url(trimmed), .text = text, .kind = .ambiguous, .alternate = address.loopback(url), .assumed = assumed(text, url) },
        .search => {},
    }
    return .{ .url = engine.target().url(trimmed), .text = text, .kind = .search, .force_search = force_search };
}

const Interpretation = union(enum) { search, navigation: Id, ambiguous: Id };

/// Text with a scheme of its own says which one the user wants.
fn assumed(text: []const u8, url: Id) bool {
    return std.mem.indexOf(u8, text, "://") == null and std.ascii.eqlIgnoreCase(o.text(o.send(url, "scheme", Id, .{})), "https");
}

fn classify(text: []const u8, trimmed: Id, whitespace: Id) Interpretation {
    inline for (.{ "settings", "history", "extensions" }) |page| {
        if (std.mem.eql(u8, text, "origami://" ++ page) or std.mem.eql(u8, text, "origami://" ++ page ++ "/")) return .{ .navigation = address.url("origami://" ++ page ++ "/") };
    }
    if (std.ascii.eqlIgnoreCase(text, "about:blank")) return .{ .navigation = address.url("about:blank") };
    if (std.mem.startsWith(u8, text, "/") or std.mem.startsWith(u8, text, "~/")) {
        return .{ .navigation = o.send(o.cls("NSURL"), "fileURLWithPath:", Id, .{o.send(trimmed, "stringByExpandingTildeInPath", Id, .{})}) };
    }
    if (std.mem.indexOf(u8, text, "://") != null) {
        const candidate = address.url(text);
        const scheme = o.text(o.send(o.send(candidate, "scheme", Id, .{}), "lowercaseString", Id, .{}));
        if (std.mem.eql(u8, scheme, "file") or ((std.mem.eql(u8, scheme, "http") or std.mem.eql(u8, scheme, "https")) and o.text(o.send(candidate, "host", Id, .{})).len > 0)) return .{ .navigation = candidate };
        return .search;
    }
    const range = o.send(trimmed, "rangeOfCharacterFromSet:", o.Range, .{whitespace});
    if (range.location != std.math.maxInt(isize)) return .search;
    for (text) |c| if (std.ascii.isControl(c)) return .search;

    // Only the authority can establish a host. Dots in a path, query or fragment
    // are not evidence of navigation, and bare email addresses are searches.
    const authority_end = std.mem.indexOfAny(u8, text, "/?#") orelse text.len;
    const authority = text[0..authority_end];
    if (authority.len == 0 or std.mem.indexOfAny(u8, authority, "@\\%") != null) return .search;
    const host_end = if (authority[0] == '[')
        (std.mem.indexOfScalar(u8, authority, ']') orelse return .search) + 1
    else
        std.mem.indexOfScalar(u8, authority, ':') orelse authority.len;
    const has_port = host_end < authority.len;
    if (has_port) {
        if (authority[host_end] != ':') return .search;
        const port = authority[host_end + 1 ..];
        if (port.len == 0) return .search;
        for (port) |c| if (!std.ascii.isDigit(c)) return .search;
        _ = std.fmt.parseInt(u16, port, 10) catch return .search;
    }
    const https = withScheme("https://", trimmed);
    // Foundation converts internationalized domains to ASCII before validation.
    const name = o.text(o.send(https, "host", Id, .{}));
    if (name.len == 0) return .search;
    if (std.Io.net.IpAddress.parseLiteral(authority)) |ip| {
        const loopback = switch (ip) {
            .ip4 => |ip4| ip4.bytes[0] == 127 or std.mem.allEqual(u8, &ip4.bytes, 0),
            .ip6 => |ip6| std.mem.eql(u8, &ip6.bytes, &std.Io.net.Ip6Address.loopback(0).bytes) or std.mem.allEqual(u8, &ip6.bytes, 0),
        };
        return .{ .navigation = if (loopback) withScheme("http://", trimmed) else https };
    } else |_| {}
    const rest = text[authority_end..];
    const fragment_at = std.mem.indexOfScalar(u8, rest, '#') orelse rest.len;
    const query_at = std.mem.indexOfScalar(u8, rest[0..fragment_at], '?') orelse fragment_at;
    const path = rest[0..query_at];
    const evidence: host.Evidence = .{
        .port = has_port,
        .trailing_slash = std.mem.endsWith(u8, path, "/"),
        .components = @as(u8, @intFromBool(has_port)) + @intFromBool(path.len > 0) +
            @intFromBool(fragment_at > query_at + 1) + @intFromBool(rest.len > fragment_at + 1),
    };
    const url = if (host.local(name)) withScheme("http://", trimmed) else https;
    return switch (host.classify(name, evidence)) {
        .search => .search,
        .navigation => .{ .navigation = url },
        .ambiguous => .{ .ambiguous = url },
    };
}

fn withScheme(comptime scheme: []const u8, input: Id) Id {
    return o.send(o.cls("NSURL"), "URLWithString:", Id, .{o.send(o.string(scheme), "stringByAppendingString:", Id, .{input})});
}

test "addressesAndSearch" {
    const p = o.pool();
    defer o.release(p);
    const cases = .{
        .{ "  example.com/path  ", "https://example.com/path" },
        .{ "localhost:8080/test", "http://localhost:8080/test" },
        .{ "127.0.0.1:8000", "http://127.0.0.1:8000" },
        .{ "[::1]:8000", "http://[::1]:8000" },
        .{ "https://example.com/a?x=1&y=2", "https://example.com/a?x=1&y=2" },
        .{ "/tmp/test.html", "file:///tmp/test.html" },
        .{ "about:blank", "about:blank" },
    };
    inline for (cases) |c| try std.testing.expectEqualStrings(c[1], address.absolute(resolve(c[0])));
    try std.testing.expect(resolve("  \n") == null);
    try std.testing.expectEqualStrings("https", o.text(o.send(resolve("javascript:alert(1)"), "scheme", Id, .{})));
    const query = resolve("swift & webkit");
    const components = o.send(o.cls("NSURLComponents"), "componentsWithURL:resolvingAgainstBaseURL:", Id, .{ query, false });
    const items = o.send(components, "queryItems", Id, .{});
    try std.testing.expectEqualStrings("swift & webkit", o.text(o.send(o.send(items, "firstObject", Id, .{}), "value", Id, .{})));
}

test "only an address typed without a scheme has its https assumed" {
    const p = o.pool();
    defer o.release(p);
    inline for (.{ "example.com", "example.com/path?x=1", "my-site.example:8443/a", "192.168.1.1", "nas.lan" }) |text| try std.testing.expect(interpret(text).?.assumed);
    // A scheme the user typed is their choice; local names never had https; a search has no address.
    inline for (.{ "https://example.com", "http://example.com", "localhost:3000", "intranet/", "127.0.0.1:8000", "/tmp/a.html", "about:blank", "origami://settings", "swift webkit", "? example.com" }) |text| try std.testing.expect(!interpret(text).?.assumed);
}

fn expectSearchFor(destination: Destination, query: []const u8) !void {
    try std.testing.expectEqualStrings("duckduckgo.com", o.text(o.send(destination.url, "host", Id, .{})));
    const components = o.send(o.cls("NSURLComponents"), "componentsWithURL:resolvingAgainstBaseURL:", Id, .{ destination.url, false });
    const items = o.send(components, "queryItems", Id, .{});
    try std.testing.expectEqual(@as(usize, 1), o.send(items, "count", usize, .{}));
    try std.testing.expectEqualStrings(query, o.text(o.send(o.send(items, "firstObject", Id, .{}), "value", Id, .{})));
}

test "address heuristics search ambiguous text without losing punctuation" {
    const p = o.pool();
    defer o.release(p);
    const queries = [_][]const u8{
        "immiseration.",      "immiseration...",           "hello!",       "what?",             "e.g.",                "3.14",                    "1.2.3",             "v1.2.3",
        "user@example.com",   "user:password@example.com", "example.com,", "example.com!",      "\"example.com\"",     ".com",                    "example..com",      "example.com..",
        "-example.com",       "example-.com",              "example.c",    "example.c0m",       "example_com",         "example_com.test",        "example.com:",      "example.com:abc",
        "example.com:65536",  "example.com:+80",           "localhost:",   "localhost:nope",    "localhost:8080:90",   "256.1.2.3",               "127.1",             "[word]",
        "[::1",               "[::gg]",                    "[::1]extra",   "[::1]:65536",       "word/path.com",       "word?site=example.com",   "word#example.com",  "two words.com",
        "example.com\tquery", "example.com\u{a0}query",    "foo\\bar.com", "java%20script.com", "javascript:alert(1)", "mailto:user@example.com", "ftp://example.com", "https://",
        "C++ & C#",           "100%",                      "site.invalid", "12:30",
        "猫。",
    };
    for (queries) |query| {
        const destination = interpret(query).?;
        errdefer std.debug.print("misclassified search: {s}\n", .{query});
        try std.testing.expectEqual(.search, destination.kind);
        try std.testing.expectEqualStrings(query, destination.text);
        try expectSearchFor(destination, query);
    }
}

test "dotted text with an unknown TLD searches and offers the address second" {
    const p = o.pool();
    defer o.release(p);
    const cases = [_][2][]const u8{
        .{ "Io.Writer.Allocating", "https://Io.Writer.Allocating" },
        .{ "browser.tabs.closeButtons", "https://browser.tabs.closeButtons" },
        .{ "java.awt.event", "https://java.awt.event" },
        .{ "std.Io.Writer/Allocating", "https://std.Io.Writer/Allocating" },
        .{ "nas.lan", "https://nas.lan" },
        .{ "nas.lan?x=1", "https://nas.lan?x=1" },
    };
    for (cases) |c| {
        const destination = interpret(c[0]).?;
        errdefer std.debug.print("misclassified ambiguous: {s}\n", .{c[0]});
        try std.testing.expectEqual(.ambiguous, destination.kind);
        try std.testing.expectEqualStrings(c[0], destination.text);
        try expectSearchFor(destination, c[0]);
        try std.testing.expectEqualStrings(c[1], address.absolute(destination.alternate));
        try std.testing.expectEqualStrings(address.absolute(destination.url), address.absolute(resolve(c[0])));
    }
}

test "address heuristics preserve URLs local hosts IP literals and international domains" {
    const p = o.pool();
    defer o.release(p);
    const cases = [_][2][]const u8{
        .{ "example.com?x=1.2&y=3", "https://example.com?x=1.2&y=3" },
        .{ "example.com#section", "https://example.com#section" },
        .{ "example.com./path", "https://example.com./path" },
        .{ "my-site.example:8443/a", "https://my-site.example:8443/a" },
        .{ "example.technology", "https://example.technology" },
        .{ "bücher.de", "https://xn--bcher-kva.de" },
        .{ "例子.中国", "https://xn--fsqu00a.xn--fiqs8s" },
        .{ "localhost?x=1", "http://localhost?x=1" },
        .{ "LOCALHOST:3000#top", "http://LOCALHOST:3000#top" },
        .{ "app.localhost:3000/", "http://app.localhost:3000/" },
        .{ "devbox:3000/", "http://devbox:3000/" },
        .{ "intranet/", "http://intranet/" },
        .{ "127.0.0.2:8000", "http://127.0.0.2:8000" },
        .{ "192.168.1.1", "https://192.168.1.1" },
        .{ "127.example.com", "https://127.example.com" },
        .{ "[::1]?x=1", "http://[::1]?x=1" },
        .{ "[0:0:0:0:0:0:0:1]:8080", "http://[0:0:0:0:0:0:0:1]:8080" },
        .{ "[2001:db8::1]:443/path", "https://[2001:db8::1]:443/path" },
        .{ "http://intranet/", "http://intranet/" },
        .{ "http://immiseration./", "http://immiseration./" },
        .{ "https://example.com/a b", "https://example.com/a%20b" },
        .{ "file:///tmp/a%20b.html", "file:///tmp/a%20b.html" },
        .{ "duckduckgo.com", "https://duckduckgo.com" },
        .{ "https://duckduckgo.com/?q=hello", "https://duckduckgo.com/?q=hello" },
        .{ "Io.Writer.Allocating/", "https://Io.Writer.Allocating/" },
        .{ "https://Io.Writer.Allocating", "https://Io.Writer.Allocating" },
        .{ "nas.lan:8080", "https://nas.lan:8080" },
        .{ "nas.lan/admin?tab=1", "https://nas.lan/admin?tab=1" },
        .{ "printer.local", "https://printer.local" },
        .{ "api.internal", "https://api.internal" },
    };
    for (cases) |c| {
        const destination = interpret(c[0]).?;
        errdefer std.debug.print("misclassified address: {s}\n", .{c[0]});
        try std.testing.expectEqual(.navigation, destination.kind);
        try std.testing.expectEqualStrings(c[1], address.absolute(destination.url));
    }
}

test "address heuristics support explicit search and trim surrounding Unicode whitespace" {
    const p = o.pool();
    defer o.release(p);
    const cases = [_][2][]const u8{
        .{ "? example.com", "example.com" },
        .{ "?https://example.com", "https://example.com" },
        .{ "? /tmp/file.html", "/tmp/file.html" },
        .{ " \u{a0}? C++ & C# \u{2003}", "C++ & C#" },
    };
    for (cases) |c| {
        const destination = interpret(c[0]).?;
        try std.testing.expectEqual(.search, destination.kind);
        try std.testing.expect(destination.force_search);
        try std.testing.expectEqualStrings(c[1], destination.text);
        try expectSearchFor(destination, c[1]);
    }
    try std.testing.expectEqualStrings("immiseration.", interpret(" \u{a0}immiseration.\u{2003}\n").?.text);
    try std.testing.expect(interpret(" \u{a0}? \n") == null);
}

test "unspecified addresses the user types reach loopback" {
    const p = o.pool();
    defer o.release(p);
    const typed = [_][2][]const u8{
        .{ "0.0.0.0:4010", "http://127.0.0.1:4010" },
        .{ "0.0.0.0:4010/app?x=1#top", "http://127.0.0.1:4010/app?x=1#top" },
        .{ "[::]:4010/", "http://[::1]:4010/" },
        .{ "http://0.0.0.0:4010/", "http://127.0.0.1:4010/" },
        .{ "https://0.0.0.0/", "https://127.0.0.1/" },
        .{ "http://0:4010/", "http://127.0.0.1:4010/" },
        .{ "http://[0:0:0:0:0:0:0:0]:80/a", "http://[::1]:80/a" },
        .{ "http://user@0.0.0.0:1/", "http://user@127.0.0.1:1/" },
    };
    for (typed) |c| {
        errdefer std.debug.print("unspecified address: {s}\n", .{c[0]});
        const destination = interpret(c[0]).?;
        try std.testing.expectEqual(.navigation, destination.kind);
        try std.testing.expectEqualStrings(c[1], address.absolute(destination.url));
    }
}

test "trusted address input canonicalizes only known internal pages" {
    const pool = o.pool();
    defer o.release(pool);
    try std.testing.expectEqualStrings("origami://settings/", address.absolute(resolve("origami://settings")));
    try std.testing.expectEqualStrings("origami://history/", address.absolute(resolve("origami://history/")));
    try std.testing.expectEqualStrings("origami://extensions/", address.absolute(resolve("origami://extensions")));
    for ([_][]const u8{ "origami://settings/evil", "origami://user@settings/", "origami://settings.evil/", "origami://settings/?profile=regular" }) |input|
        try std.testing.expectEqual(.search, interpret(input).?.kind);
}
