//! Typed internal-page boundary. Store installation starts from a native action
//! on a verified Chrome Web Store tab; pages cannot submit download URLs.
const std = @import("std");
const o = @import("objc.zig");
const j = @import("internal_json.zig");
pub const Method = enum { get, install, cancel, setEnabled, remove, options, allowPermissions, declinePermissions, openStore, revealLog };
pub const Request = union(Method) {
    get,
    install: []const u8,
    cancel: []const u8,
    setEnabled: struct { id: []const u8, enabled: bool },
    remove: []const u8,
    options: []const u8,
    /// Allows every permission waiting on the extension, or kept off for it.
    /// Native code knows which.
    allowPermissions: []const u8,
    /// Keeps off every permission waiting on the extension.
    declinePermissions: []const u8,
    openStore,
    revealLog: ?[]const u8,
};
fn identifier(value: o.Id) ![]const u8 {
    const text = try j.string(value);
    if (text.len != 32) return error.InvalidParameters;
    for (text) |c| if (c < 'a' or c > 'p') return error.InvalidParameters;
    return text;
}
fn token(value: o.Id) ![]const u8 {
    const text = try j.string(value);
    if (text.len == 0 or text.len > 128) return error.InvalidParameters;
    for (text) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return error.InvalidParameters;
    return text;
}
/// Borrowed strings are consumed synchronously; the native async host copies.
pub fn parse(method: []const u8, params: o.Id) !Request {
    const prefix = "extensions.";
    if (!std.mem.startsWith(u8, method, prefix)) return error.UnknownMethod;
    const action = std.meta.stringToEnum(Method, method[prefix.len..]) orelse return error.UnknownMethod;
    switch (action) {
        .revealLog => {
            const value = j.get(params, "id");
            if (value != null) {
                try j.keys(params, &.{"id"});
                return .{ .revealLog = try identifier(value) };
            }
            try j.keys(params, &.{});
            return .{ .revealLog = null };
        },
        .get, .openStore => {
            try j.keys(params, &.{});
            return if (action == .get) .get else .openStore;
        },
        .install, .cancel => {
            try j.keys(params, &.{"token"});
            const value = try token(j.get(params, "token"));
            return if (action == .install) .{ .install = value } else .{ .cancel = value };
        },
        .setEnabled => {
            try j.keys(params, &.{ "id", "enabled" });
            const id = try identifier(j.get(params, "id"));
            const enabled = try j.boolValue(j.get(params, "enabled"));
            return .{ .setEnabled = .{ .id = id, .enabled = enabled } };
        },
        .remove, .options, .allowPermissions, .declinePermissions => {
            try j.keys(params, &.{"id"});
            const value = try identifier(j.get(params, "id"));
            return switch (action) {
                .remove => .{ .remove = value },
                .options => .{ .options = value },
                .allowPermissions => .{ .allowPermissions = value },
                else => .{ .declinePermissions = value },
            };
        },
    }
}
test "extension requests reject unknown methods malformed IDs and extra fields" {
    const pool = o.pool();
    defer o.release(pool);
    const params = j.object();
    try std.testing.expectEqual(Request.get, try parse("extensions.get", params));
    try std.testing.expect((try parse("extensions.revealLog", params)).revealLog == null);
    try std.testing.expectError(error.UnknownMethod, parse("extensions.prepare", params));
    j.set(params, "id", o.string("abcdefghijklmnopabcdefghijklmnop"));
    j.set(params, "enabled", j.boolean(true));
    const parsed = try parse("extensions.setEnabled", params);
    try std.testing.expect(parsed.setEnabled.enabled);
    try std.testing.expectError(error.UnknownMethod, parse("extensions.setStorageQuotaUnlimited", params));
    j.set(params, "enabled", j.number(1));
    try std.testing.expectError(error.InvalidParameters, parse("extensions.setEnabled", params));
    j.set(params, "id", o.string("../../escape"));
    try std.testing.expectError(error.InvalidParameters, parse("extensions.setEnabled", params));
    const approval = j.object();
    j.set(approval, "token", o.string("1234-ABCD"));
    _ = try parse("extensions.install", approval);
    j.set(approval, "source", o.string("https://evil.example"));
    try std.testing.expectError(error.InvalidParameters, parse("extensions.install", approval));
    const invalid = j.object();
    j.set(invalid, "token", o.string("ok\x00tail"));
    try std.testing.expectError(error.InvalidParameters, parse("extensions.cancel", invalid));
    const allow = j.object();
    j.set(allow, "id", o.string("abcdefghijklmnopabcdefghijklmnop"));
    try std.testing.expectEqualStrings("abcdefghijklmnopabcdefghijklmnop", (try parse("extensions.allowPermissions", allow)).allowPermissions);
    // The page names the extension only; it cannot choose what is allowed.
    j.set(allow, "permissions", j.array());
    try std.testing.expectError(error.InvalidParameters, parse("extensions.allowPermissions", allow));
    try std.testing.expectError(error.InvalidParameters, parse("extensions.declinePermissions", allow));
    const decline = j.object();
    j.set(decline, "id", o.string("abcdefghijklmnopabcdefghijklmnop"));
    try std.testing.expectEqualStrings("abcdefghijklmnopabcdefghijklmnop", (try parse("extensions.declinePermissions", decline)).declinePermissions);
    const reveal = j.object();
    j.set(reveal, "path", o.string("/etc/passwd"));
    try std.testing.expectError(error.InvalidParameters, parse("extensions.revealLog", reveal));
}
