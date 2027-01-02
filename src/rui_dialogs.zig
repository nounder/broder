//! Origami's native Notice and Website Message/Confirm/Permission dialogs built on `rui`.
const std = @import("std");
const rui = @import("rui");
const rui_host = @import("rui_host.zig");
const app = @import("app.zig");

pub const WebDialogKind = enum { alert, confirm, permission };

pub fn notice(window: *app.Window, title: []const u8, message: []const u8) rui_host.Host {
    const runtime = rui.Runtime.create(std.heap.c_allocator);
    const scope = runtime.rootScope();
    runtime.setRoot(panel(scope, .{
        rui.Text(scope, .{ .text = title, .size = 20, .weight = .semibold }),
        rui.Text(scope, .{ .text = message, .size = 13, .color = .secondary }),
        rui.Spacer(scope),
        rui.Row(scope, .{ .spacing = 8, .alignment = .center }, .{
            rui.Spacer(scope),
            rui.Button(scope, .{ .text = "OK", .style = .prominent, .on_click = scope.action(window, accept) }, .{}),
        }),
    }));
    return .init(runtime);
}

pub fn webDialog(window: *app.Window, kind: WebDialogKind, message: []const u8, origin: []const u8) rui_host.Host {
    const runtime = rui.Runtime.create(std.heap.c_allocator);
    const scope = runtime.rootScope();
    const permission = kind == .permission;
    runtime.setRoot(panel(scope, .{
        rui.Text(scope, .{ .text = if (permission) "Website Permission" else "Website Message", .size = 20, .weight = .semibold }),
        rui.Text(scope, .{ .text = message, .size = 14 }),
        rui.Spacer(scope),
        rui.Text(scope, .{ .text = origin, .size = 11, .color = .secondary, .line_limit = 1 }),
        // A page decides when its messages appear and when it asks for a
        // permission, and all of these dialogs share a place in the window. A
        // user answering one message after another must not find Allow where
        // OK or Cancel stood: it stands alone at the other end of the row,
        // and the two places a message's buttons take both refuse.
        rui.Row(scope, .{ .spacing = 10, .alignment = .center }, .{
            if (permission) rui.Button(scope, .{
                .text = "Allow",
                .style = .prominent,
                .on_click = scope.action(window, accept),
            }, .{}) else null,
            rui.Spacer(scope),
            if (permission) rui.Button(scope, .{
                .text = "Block",
                .color = .destructive,
                .style = .bordered,
                .on_click = scope.action(window, app.blockPermissionDialog),
            }, .{}) else null,
            if (kind != .alert) rui.Button(scope, .{
                .text = if (permission) "Not Now" else "Cancel",
                .style = .bordered,
                .on_click = scope.action(window, cancel),
            }, .{}) else null,
            if (!permission) rui.Button(scope, .{
                .text = "OK",
                .style = .prominent,
                .on_click = scope.action(window, accept),
            }, .{}) else null,
        }),
    }));
    return .init(runtime);
}

fn panel(scope: *rui.Scope, children: anytype) rui.Node {
    return rui.Column(scope, .{
        .spacing = 12,
        .alignment = .leading,
        .padding = 24,
        .max_width = rui.infinity,
        .max_height = rui.infinity,
    }, children);
}

fn accept(window: *app.Window) void {
    window.finishDialog(true);
}

fn cancel(window: *app.Window) void {
    window.finishDialog(false);
}
