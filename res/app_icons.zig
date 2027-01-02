//! Keep the Dock artwork and the Settings previews tied to the same allowlist.
const std = @import("std");

pub const Icon = enum {
    classic,
    koi,
    aurora,
    liquid,
    lotus,
    breaker,
    fuji,
    jade,
    moonrise,
    butterfly,

    /// Only standalone builds and tests embed the full-resolution alternates.
    pub fn embeddedAlternate(self: Icon) ?[]const u8 {
        return switch (self) {
            .classic => null,
            inline else => |icon| @embedFile("icons/" ++ @tagName(icon) ++ ".webp"),
        };
    }
};

pub fn preview(key: []const u8) ?[]const u8 {
    inline for (comptime std.enums.values(Icon)) |icon| {
        const path = "settings/icons/" ++ @tagName(icon) ++ ".webp";
        if (std.mem.eql(u8, key, path)) return @embedFile("internal/" ++ path);
    }
    return null;
}
