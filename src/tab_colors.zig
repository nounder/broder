//! The colors a tab can be given from its menu. The profile stores the name.
const std = @import("std");
const o = @import("objc.zig");

pub const Color = enum {
    blue,
    purple,
    pink,
    red,
    orange,
    yellow,
    green,

    /// A name this build does not know, from a newer one, is no color.
    pub fn parse(name: []const u8) ?Color {
        return std.meta.stringToEnum(Color, name);
    }

    pub fn title(self: Color) []const u8 {
        return switch (self) {
            .blue => "Blue",
            .purple => "Purple",
            .pink => "Pink",
            .red => "Red",
            .orange => "Orange",
            .yellow => "Yellow",
            .green => "Green",
        };
    }

    /// The system's color of that name, which follows the appearance.
    pub fn native(self: Color) o.Id {
        const colors = o.cls("NSColor");
        return switch (self) {
            .blue => o.send(colors, "systemBlueColor", o.Id, .{}),
            .purple => o.send(colors, "systemPurpleColor", o.Id, .{}),
            .pink => o.send(colors, "systemPinkColor", o.Id, .{}),
            .red => o.send(colors, "systemRedColor", o.Id, .{}),
            .orange => o.send(colors, "systemOrangeColor", o.Id, .{}),
            .yellow => o.send(colors, "systemYellowColor", o.Id, .{}),
            .green => o.send(colors, "systemGreenColor", o.Id, .{}),
        };
    }
};

pub const all = std.enums.values(Color);

/// The menu's swatches count from one; zero is "No Color".
pub fn choice(color: ?Color) isize {
    return if (color) |value| @as(isize, @intFromEnum(value)) + 1 else 0;
}

pub fn chosen(index: isize) ?Color {
    return if (index >= 1 and index <= all.len) all[@intCast(index - 1)] else null;
}

test "tab colors keep their stored names and menu places" {
    try std.testing.expectEqual(@as(usize, 7), all.len);
    for (all) |color| {
        try std.testing.expectEqual(color, Color.parse(@tagName(color)).?);
        try std.testing.expectEqual(color, chosen(choice(color)).?);
        try std.testing.expect(color.title().len > 0);
    }
    try std.testing.expectEqual(@as(?Color, null), Color.parse("teal"));
    try std.testing.expectEqual(@as(?Color, null), Color.parse(""));
    try std.testing.expectEqual(@as(isize, 0), choice(null));
    try std.testing.expectEqual(@as(?Color, null), chosen(0));
    try std.testing.expectEqual(@as(?Color, null), chosen(8));
    try std.testing.expectEqual(@as(?Color, null), chosen(-1));
    try std.testing.expectEqual(Color.blue, chosen(1).?);
}
