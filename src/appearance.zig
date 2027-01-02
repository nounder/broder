//! App icon and window appearance: optional frosted glass, a gradient
//! tint with film grain, and the frame around web content. Values are
//! application-wide settings stored as canonical text under `appearance.*`.
//! This file is Foundation-free except for the snapshot/parse helpers.
const std = @import("std");
const o = @import("objc.zig");
const j = @import("internal_json.zig");
const sql = @import("database.zig");
const Id = o.Id;

pub const AppIcon = @import("app_icons").Icon;
pub const Glass = enum { regular, clear, none };
pub const Border = enum { none, subtle, gradient };
pub const Corners = enum { concentric, window, custom };
pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,
    pub fn parse(text: []const u8) !Color {
        if (text.len != 7 or text[0] != '#') return error.InvalidParameters;
        for (text[1..]) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return error.InvalidParameters;
        return .{
            .r = std.fmt.parseInt(u8, text[1..3], 16) catch unreachable,
            .g = std.fmt.parseInt(u8, text[3..5], 16) catch unreachable,
            .b = std.fmt.parseInt(u8, text[5..7], 16) catch unreachable,
        };
    }
};

pub const Look = struct {
    app_icon: AppIcon = .classic,
    glass: Glass = .regular,
    /// Opacity of the desktop blur when window glass is enabled.
    frost: f64 = 1,
    /// Null keeps the system window material untinted.
    tint: ?Color = null,
    /// Null paints the tint as a solid color instead of a gradient.
    tint_secondary: ?Color = null,
    tint_strength: f64 = 0.4,
    gradient_angle: f64 = 135,
    grain: f64 = 0,
    frame_padding: f64 = 3,
    frame_corners: Corners = .window,
    frame_radius: f64 = 10,
    frame_border: Border = .subtle,
    frame_shadow: f64 = 0,

    pub fn fullyFrosted(self: Look) bool {
        return self.glass == .regular and self.frost == 1;
    }

    pub fn pageRadius(self: Look, window_radius: f64) f64 {
        return switch (self.frame_corners) {
            // Use the page padding on every corner, even when a tab bar or
            // extension sidebar separates one edge from the window.
            .concentric => @max(0, window_radius - self.frame_padding),
            .window => window_radius,
            .custom => self.frame_radius,
        };
    }
};

const Kind = union(enum) {
    number: struct { min: f64, max: f64, step: f64 },
    app_icon,
    glass,
    border,
    corners,
    color,
};
pub const Key = enum {
    appIcon,
    glass,
    frost,
    tint,
    tintSecondary,
    tintStrength,
    gradientAngle,
    grain,
    framePadding,
    frameCorners,
    frameRadius,
    frameBorder,
    frameShadow,

    pub const count = @typeInfo(Key).@"enum".field_names.len;
    pub fn settingName(comptime self: Key) []const u8 {
        return "appearance." ++ @tagName(self);
    }
    fn kind(self: Key) Kind {
        const unit: Kind = .{ .number = .{ .min = 0, .max = 1, .step = 0.01 } };
        return switch (self) {
            .appIcon => .app_icon,
            .glass => .glass,
            .frameBorder => .border,
            .frameCorners => .corners,
            .tint, .tintSecondary => .color,
            .frost, .tintStrength, .grain, .frameShadow => unit,
            .gradientAngle => .{ .number = .{ .min = 0, .max = 360, .step = 1 } },
            .framePadding => .{ .number = .{ .min = 0, .max = 20, .step = 1 } },
            .frameRadius => .{ .number = .{ .min = 0, .max = 28, .step = 1 } },
        };
    }
    fn field(comptime self: Key) []const u8 {
        return switch (self) {
            .appIcon => "app_icon",
            .glass => "glass",
            .frost => "frost",
            .tint => "tint",
            .tintSecondary => "tint_secondary",
            .tintStrength => "tint_strength",
            .gradientAngle => "gradient_angle",
            .grain => "grain",
            .framePadding => "frame_padding",
            .frameCorners => "frame_corners",
            .frameRadius => "frame_radius",
            .frameBorder => "frame_border",
            .frameShadow => "frame_shadow",
        };
    }
};

/// Returns the key for a dotted settings name such as `appearance.frost`.
pub fn key(name: []const u8) ?Key {
    if (!std.mem.startsWith(u8, name, "appearance.")) return null;
    return std.meta.stringToEnum(Key, name["appearance.".len..]);
}

/// Canonical stored text, short enough to live inline in a settings mutation.
pub const Text = struct {
    buffer: [16]u8 = undefined,
    len: u8 = 0,
    pub fn slice(self: *const Text) []const u8 {
        return self.buffer[0..self.len];
    }
    fn from(text: []const u8) Text {
        var result: Text = .{ .len = @intCast(text.len) };
        @memcpy(result.buffer[0..text.len], text);
        return result;
    }
};

/// Validates a typed value and produces its canonical stored text.
pub fn canonical(k: Key, text: []const u8) !Text {
    switch (k.kind()) {
        .app_icon => _ = std.meta.stringToEnum(AppIcon, text) orelse return error.InvalidParameters,
        .glass => _ = std.meta.stringToEnum(Glass, text) orelse return error.InvalidParameters,
        .border => _ = std.meta.stringToEnum(Border, text) orelse return error.InvalidParameters,
        .corners => _ = std.meta.stringToEnum(Corners, text) orelse return error.InvalidParameters,
        .color => _ = try Color.parse(text),
        .number => return canonicalNumber(k, std.fmt.parseFloat(f64, text) catch return error.InvalidParameters),
    }
    if (text.len > 16) return error.InvalidParameters;
    return Text.from(text);
}
pub fn canonicalNumber(k: Key, n: f64) !Text {
    const range = switch (k.kind()) {
        .number => |range| range,
        else => return error.InvalidParameters,
    };
    if (!std.math.isFinite(n) or n < range.min or n > range.max) return error.InvalidParameters;
    const snapped = @round(n / range.step) * range.step;
    var result: Text = .{};
    result.len = @intCast((std.fmt.bufPrint(&result.buffer, "{d}", .{@round(snapped * 100) / 100}) catch return error.InvalidParameters).len);
    return result;
}

/// Decodes one JSON patch value; null means reset to the default.
pub fn parse(k: Key, value: Id) !?Text {
    if (value == j.nullValue()) return null;
    return switch (k.kind()) {
        .number => try canonicalNumber(k, try j.numeric(value)),
        else => blk: {
            const text = try j.string(value);
            // Accept #RRGGBB in either case; store lowercase.
            if (k.kind() == .color and text.len == 7) {
                var lower: [7]u8 = undefined;
                _ = std.ascii.lowerString(&lower, text);
                break :blk try canonical(k, &lower);
            }
            break :blk try canonical(k, text);
        },
    };
}

fn assign(look: *Look, comptime k: Key, text: []const u8) void {
    const ptr = &@field(look, k.field());
    switch (comptime k.kind()) {
        .app_icon => ptr.* = std.meta.stringToEnum(AppIcon, text) orelse return,
        .glass => ptr.* = std.meta.stringToEnum(Glass, text) orelse return,
        .border => ptr.* = std.meta.stringToEnum(Border, text) orelse return,
        .corners => ptr.* = std.meta.stringToEnum(Corners, text) orelse return,
        .color => ptr.* = Color.parse(text) catch return,
        .number => |range| {
            const n = std.fmt.parseFloat(f64, text) catch return;
            if (std.math.isFinite(n)) ptr.* = std.math.clamp(n, range.min, range.max);
        },
    }
}

/// Unknown or corrupt stored values fall back to defaults rather than failing.
pub fn load(db: sql.Database) Look {
    var look: Look = .{};
    inline for (comptime std.enums.values(Key)) |k| {
        const stored = db.setting(comptime k.settingName()) catch null;
        if (stored != null) assign(&look, k, o.text(stored));
    }
    return look;
}

/// Adds every appearance value, defaults included, to a settings snapshot.
pub fn snapshot(values: Id, look: Look) void {
    inline for (comptime std.enums.values(Key)) |k| {
        const name = comptime k.settingName();
        const current = @field(look, k.field());
        switch (comptime k.kind()) {
            .app_icon, .glass, .border, .corners => j.set(values, name, o.string(@tagName(current))),
            .number => j.set(values, name, j.number(current)),
            .color => if (current) |c| {
                var buffer: [7]u8 = undefined;
                j.set(values, name, o.string(std.fmt.bufPrint(&buffer, "#{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b }) catch unreachable));
            } else j.set(values, name, j.nullValue()),
        }
    }
}

test "settings mutations appearance values canonicalize and reject out of range" {
    try std.testing.expectEqualStrings("0.35", (try canonicalNumber(.frost, 0.3512)).slice());
    try std.testing.expectEqualStrings("12", (try canonicalNumber(.framePadding, 11.6)).slice());
    try std.testing.expectError(error.InvalidParameters, canonicalNumber(.framePadding, 21));
    try std.testing.expectError(error.InvalidParameters, canonicalNumber(.frost, -0.01));
    try std.testing.expectError(error.InvalidParameters, canonicalNumber(.frost, std.math.nan(f64)));
    try std.testing.expectError(error.InvalidParameters, canonicalNumber(.glass, 1));
    try std.testing.expectEqualStrings("clear", (try canonical(.glass, "clear")).slice());
    try std.testing.expectError(error.InvalidParameters, canonical(.glass, "frosted"));
    try std.testing.expectError(error.InvalidParameters, canonical(.frameBorder, "thick"));
    try std.testing.expectEqualStrings("#7b5cff", (try canonical(.tint, "#7b5cff")).slice());
    try std.testing.expectError(error.InvalidParameters, canonical(.tint, "#7B5CFF"));
    try std.testing.expectError(error.InvalidParameters, canonical(.tint, "7b5cff"));
    try std.testing.expectError(error.InvalidParameters, canonical(.tint, "#7b5cf"));
    try std.testing.expectEqual(Key.frameShadow, key("appearance.frameShadow").?);
    try std.testing.expect(key("appearance.unknown") == null);
    try std.testing.expect(key("display.frost") == null);
}

test "settings mutations appearance load falls back to defaults for corrupt values" {
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    try db.setSetting("appearance.appIcon", "unknown");
    try db.setSetting("appearance.glass", "clear");
    try db.setSetting("appearance.frost", "0.5");
    try db.setSetting("appearance.framePadding", "999");
    try db.setSetting("appearance.frameBorder", "bogus");
    try db.setSetting("appearance.tint", "#112233");
    const look = load(db);
    try std.testing.expectEqual(AppIcon.classic, look.app_icon);
    try std.testing.expectEqual(Glass.clear, look.glass);
    try std.testing.expectEqual(@as(f64, 0.5), look.frost);
    try std.testing.expectEqual(@as(f64, 20), look.frame_padding);
    try std.testing.expectEqual(Border.subtle, look.frame_border);
    try std.testing.expectEqual(Color{ .r = 0x11, .g = 0x22, .b = 0x33 }, look.tint.?);
    try std.testing.expect(look.tint_secondary == null);
}
