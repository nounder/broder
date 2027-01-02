// Objective-C translation units reference these exported callbacks regardless of
// the selected test filter. Import their containers outside filtered test bodies
// so Zig's lazy analysis always emits the native ABI entry points.
/// test/fixture.zig's program, for the native tests to start: a whole path,
/// since the build gives one relative to the repository.
pub export fn origami_test_fixture() [*:0]const u8 {
    const resolved = struct {
        var path: [std.fs.max_path_bytes:0]u8 = undefined;
        var once = false;
    };
    if (!resolved.once) {
        const relative = std.fmt.comptimePrint("{s}", .{@import("test_fixture").path});
        if (std.c.realpath(relative, @ptrCast(&resolved.path)) == null) @panic("the test fixture program is missing: " ++ relative);
        resolved.once = true;
    }
    return &resolved.path;
}
const std = @import("std");

comptime {
    _ = @import("app.zig");
    _ = @import("tab_drag.zig");
    _ = @import("webauthn.zig");
    _ = @import("passkeys.zig");
    _ = @import("rui_host.zig");
}

test {
    _ = @import("internal_pages.zig");
    _ = @import("internal_bridge.zig");
    _ = @import("settings_service.zig");
    _ = @import("appearance.zig");
    _ = @import("settings_commands.zig");
    _ = @import("extensions_bridge.zig");
    _ = @import("history_service.zig");
    _ = @import("bookmarks_service.zig");
    _ = @import("objc.zig");
    _ = @import("ui_tests.zig");
    _ = @import("tab_hover_tests.zig");
    _ = @import("address.zig");
    _ = @import("omnibox/input.zig");
    _ = @import("omnibox/host.zig");
    _ = @import("tld.zig");
    _ = @import("database.zig");
    _ = @import("store.zig");
    _ = @import("tab_trails.zig");
    _ = @import("tab_colors.zig");
    _ = @import("activity.zig");
    _ = @import("app_tests.zig");
    _ = @import("agent.zig");
    _ = @import("agent_http.zig");
    _ = @import("policies.zig");
    _ = @import("app_links.zig");
    _ = @import("adblock.zig");
    _ = @import("downloads.zig");
    _ = @import("gpu_process.zig");
    _ = @import("passkeys.zig");
    _ = @import("rui_host.zig");
}
