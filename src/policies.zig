const std = @import("std");
const o = @import("objc.zig");
const a = @import("address.zig");
const sql = @import("database.zig");
pub const Kind = enum { location, microphone, camera };
pub const Decision = enum { ask, allow, block };
pub fn permissionKind(name: []const u8) ?Kind {
    if (std.mem.eql(u8, name, "geolocation")) return .location;
    if (std.mem.eql(u8, name, "camera")) return .camera;
    if (std.mem.eql(u8, name, "microphone")) return .microphone;
    return null;
}

/// WKSecurityOrigin uses an integer port (zero for the default port).
pub fn originURL(origin: o.Id) o.Id {
    const scheme = o.text(o.send(origin, "protocol", o.Id, .{}));
    const host = o.text(o.send(origin, "host", o.Id, .{}));
    const port = o.send(origin, "port", isize, .{});
    if (host.len == 0 or port < 0 or port > 65535) return null;
    var buffer: [4096]u8 = undefined;
    const ipv6 = std.mem.indexOfScalar(u8, host, ':') != null and !std.mem.startsWith(u8, host, "[");
    const text = std.fmt.bufPrint(&buffer, "{s}://{s}{s}{s}:{d}", .{ scheme, if (ipv6) "[" else "", host, if (ipv6) "]" else "", port }) catch return null;
    return a.url(text);
}
pub fn get(db: sql.Database, kind: Kind, origin: ?[]const u8) !Decision {
    if (origin) |site| {
        const saved = try db.string("SELECT decision FROM permission_overrides WHERE origin=? AND kind=?", &.{ .{ .text = site }, .{ .text = @tagName(kind) } });
        if (saved != null) if (std.meta.stringToEnum(Decision, o.text(saved))) |decision| return decision;
    }
    var key: [64]u8 = undefined;
    const saved = try db.setting(try std.fmt.bufPrint(&key, "permission.{s}", .{@tagName(kind)}));
    return std.meta.stringToEnum(Decision, o.text(saved)) orelse .ask;
}
pub fn set(db: sql.Database, kind: Kind, origin: ?[]const u8, decision: Decision) !void {
    if (origin) |site| {
        try db.exec("BEGIN IMMEDIATE");
        errdefer db.exec("ROLLBACK") catch {};
        try db.execute("INSERT OR IGNORE INTO permission_sites(origin) VALUES (?)", &.{.{ .text = site }});
        try db.execute("INSERT INTO permission_overrides(origin,kind,decision) VALUES (?,?,?) ON CONFLICT(origin,kind) DO UPDATE SET decision=excluded.decision", &.{ .{ .text = site }, .{ .text = @tagName(kind) }, .{ .text = @tagName(decision) } });
        try db.exec("COMMIT");
    } else {
        var key: [64]u8 = undefined;
        try db.setSetting(try std.fmt.bufPrint(&key, "permission.{s}", .{@tagName(kind)}), @tagName(decision));
    }
}
/// What is saved for a site, for a page that asks whether it may and for one
/// that asks to. Neither lists the site in Settings or changes a decision: any
/// page can ask, so a site is listed once the user decides something for it.
pub fn queryDecision(db: sql.Database, kinds: []const Kind, url: o.Id) !Decision {
    if (!a.secure(url) or kinds.len == 0) return .block;
    const origin = a.origin(url) orelse return .block;
    var result: Decision = .allow;
    for (kinds) |kind| {
        const decision = try get(db, kind, o.text(origin));
        if (decision == .block) return .block;
        if (decision == .ask) result = .ask;
    }
    return result;
}
pub fn remove(db: sql.Database, origin: []const u8) !void {
    try db.execute("DELETE FROM permission_sites WHERE origin=?", &.{.{ .text = origin }});
}

test "permissions persist and site decisions override defaults including ask" {
    const p = o.pool();
    defer o.release(p);
    const db = try sql.Database.open(":memory:");
    defer db.deinit();
    try std.testing.expectEqual(Decision.ask, try get(db, .camera, null));
    try set(db, .camera, null, .block);
    try set(db, .camera, "https://example.test", .allow);
    try set(db, .microphone, "https://example.test", .ask);
    try std.testing.expectEqual(Decision.allow, try get(db, .camera, "https://example.test"));
    try std.testing.expectEqual(Decision.block, try get(db, .camera, "https://other.test"));
    try std.testing.expectEqual(Decision.ask, try queryDecision(db, &.{ .camera, .microphone }, a.url("https://example.test/a")));
    try set(db, .microphone, "https://example.test", .block);
    try std.testing.expectEqual(Decision.block, try queryDecision(db, &.{ .camera, .microphone }, a.url("https://example.test")));
    try remove(db, "https://example.test");
    try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM permission_overrides", &.{}));
}
test "insecure origins cannot inherit an allow default" {
    const p = o.pool();
    defer o.release(p);
    const db = try sql.Database.open(":memory:");
    defer db.deinit();
    try set(db, .location, null, .allow);
    try std.testing.expectEqual(Decision.block, try queryDecision(db, &.{.location}, a.url("http://example.test")));
    try std.testing.expectEqual(Decision.allow, try queryDecision(db, &.{.location}, a.url("http://localhost:8000")));
}

test "reading a site's permissions lists nothing and covers every supported kind" {
    const p = o.pool();
    defer o.release(p);
    const db = try sql.Database.open(":memory:");
    defer db.deinit();
    const url = a.url("https://example.test:443/path");
    inline for (.{ Kind.location, Kind.camera, Kind.microphone }) |kind| {
        try std.testing.expectEqual(Decision.ask, try queryDecision(db, &.{kind}, url));
        try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM permission_sites", &.{}));
        try set(db, kind, null, .allow);
        try std.testing.expectEqual(Decision.allow, try queryDecision(db, &.{kind}, url));
        try set(db, kind, "https://example.test", .block);
        try std.testing.expectEqual(Decision.block, try queryDecision(db, &.{kind}, url));
        try set(db, kind, "https://example.test", .ask);
        try std.testing.expectEqual(Decision.ask, try queryDecision(db, &.{kind}, url));
        try remove(db, "https://example.test");
        try std.testing.expectEqual(Decision.allow, try queryDecision(db, &.{kind}, url));
        for ([_][]const u8{ "http://example.test", "file:///tmp/location.html", "about:blank" }) |insecure| {
            try std.testing.expectEqual(Decision.block, try queryDecision(db, &.{kind}, a.url(insecure)));
        }
        try std.testing.expectEqual(Decision.block, try queryDecision(db, &.{kind}, null));
    }
    try std.testing.expectEqual(Decision.block, try queryDecision(db, &.{}, url));
    try std.testing.expectEqual(Kind.location, permissionKind("geolocation").?);
    try std.testing.expectEqual(Kind.camera, permissionKind("camera").?);
    try std.testing.expectEqual(Kind.microphone, permissionKind("microphone").?);
    try std.testing.expect(permissionKind("notifications") == null);
    try std.testing.expect(permissionKind("unsupported") == null);
}
