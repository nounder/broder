//! Origami's native Downloads page built on `rui` and hosted via `rui_host.Host`.
const std = @import("std");
const rui = @import("rui");
const rui_host = @import("rui_host.zig");
const o = @import("objc.zig");
const a = @import("address.zig");
const app = @import("app.zig");

const alloc = std.heap.c_allocator;

// Use the built-in pages' CSS palette at compile time. The native Downloads
// page can follow both appearances without spinning up a WebKit process.
fn pageColor(comptime name: []const u8) rui.Color {
    @setEvalBranchQuota(5000);
    const css = @import("internal_assets").style_css;
    const token = "--" ++ name ++ ": #";
    const light = std.mem.indexOf(u8, css, token).? + token.len;
    const dark = std.mem.indexOfPos(u8, css, light, token).? + token.len;
    return .adaptive(cssColor(css[light..]), cssColor(css[dark..]));
}

fn cssColor(comptime value: []const u8) rui.Color {
    const hex = value[0..std.mem.indexOfScalar(u8, value, ';').?];
    const rgb = if (hex.len == 3) &[_]u8{ hex[0], hex[0], hex[1], hex[1], hex[2], hex[2] } else hex;
    return .hex(std.fmt.parseInt(u24, rgb, 16) catch @compileError("Invalid built-in page color"));
}

const background = pageColor("background");
const surface = pageColor("surface");
const text = pageColor("text");
const secondary = pageColor("secondary");
const border = pageColor("border");

const Row = struct {
    id: []const u8,
    name: []const u8,
    status: []const u8,
    host: []const u8,
    downloading: bool,
    completed: bool,
    can_open: bool,
    can_retry: bool,
    indeterminate: bool,
    fraction: f64,
};

const RowContext = struct {
    window: *app.Window,
    row: rui.Record(Row),
};

pub const ProgressSnapshot = struct {
    fraction: f64,
    indeterminate: bool,
    label: []const u8,
};

pub const DownloadsPage = struct {
    window: *app.Window,
    host: rui_host.Host,
    directory: rui.Signal([]const u8),
    rows: rui.List(Row),
    side_padding: rui.Signal(f64),
    top_padding: rui.Signal(f64),
    section_padding: rui.Signal(f64),

    pub fn create(window: *app.Window) !*DownloadsPage {
        const runtime = rui.Runtime.create(alloc);
        const scope = runtime.rootScope();
        const self = scope.create(DownloadsPage);
        self.* = .{
            .window = window,
            .host = undefined,
            .directory = scope.signal([]const u8, ""),
            .rows = .init(scope),
            .side_padding = scope.signal(f64, 28),
            .top_padding = scope.signal(f64, 38),
            .section_padding = scope.signal(f64, 20),
        };
        runtime.setRoot(self.buildView(scope));
        self.host = .init(runtime);
        errdefer self.destroy();
        try self.sync();
        return self;
    }

    pub fn view(self: *const DownloadsPage) o.Id {
        return self.host.view();
    }

    pub fn setFrame(self: *const DownloadsPage, frame: o.Rect) void {
        // Match the narrow layout in shared/style.css.
        const compact = frame.size.width <= 520;
        self.host.runtime.beginBatch();
        self.side_padding.set(if (compact) 16 else 28);
        self.top_padding.set(if (compact) 24 else 38);
        self.section_padding.set(if (compact) 16 else 20);
        self.host.runtime.endBatch();
        self.host.setFrame(frame);
    }

    pub fn destroy(self: *DownloadsPage) void {
        // The page lives in the runtime's root scope, so it is gone once the host is.
        var host = self.host;
        host.deinit();
    }

    pub fn activeDownloadCount(self: *const DownloadsPage) usize {
        var count: usize = 0;
        for (0..self.rows.count()) |index| count += @intFromBool(self.rows.at(index).field(.downloading).get());
        return count;
    }

    pub fn progressFor(self: *const DownloadsPage, id: []const u8) ?ProgressSnapshot {
        const row = self.find(id) orelse return null;
        return .{
            .fraction = row.field(.fraction).get(),
            .indeterminate = row.field(.indeterminate).get(),
            .label = row.field(.status).get(),
        };
    }

    fn find(self: *const DownloadsPage, id: []const u8) ?rui.Record(Row) {
        for (0..self.rows.count()) |index| {
            const row = self.rows.at(index);
            if (std.mem.eql(u8, row.field(.id).get(), id)) return row;
        }
        return null;
    }

    /// Makes the page show the downloads table; a download that is still listed keeps its row.
    pub fn sync(self: *DownloadsPage) !void {
        var arena_state = std.heap.ArenaAllocator.init(alloc);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        const query = try self.window.store.db.query(
            "SELECT id,name,status,destination,error,source,received_bytes,total_bytes,fraction,resume_data FROM downloads ORDER BY started_at DESC",
            &.{},
        );
        defer query.deinit();

        var rows: std.ArrayList(Row) = .empty;
        while (try query.next()) {
            const state = query.text(2);
            const downloading = std.mem.eql(u8, state, "downloading");
            const completed = std.mem.eql(u8, state, "completed");
            const outcome = if (query.isNull(4)) state else query.text(4);
            const can_open = completed and !query.isNull(3);
            try rows.append(arena, .{
                .id = try arena.dupe(u8, query.text(0)),
                .name = try arena.dupe(u8, query.text(1)),
                .status = try arena.dupe(u8, if (downloading)
                    o.text(app.downloadBytes(query.integer(6), query.integer(7)))
                else if (completed)
                    "Completed"
                else if (std.mem.eql(u8, outcome, "cancelled"))
                    "Cancelled"
                else if (std.mem.eql(u8, outcome, "interrupted"))
                    "Interrupted"
                else
                    outcome),
                .host = try arena.dupe(u8, o.text(o.send(a.url(query.text(5)), "host", o.Id, .{}))),
                .downloading = downloading,
                .completed = completed,
                .can_open = can_open,
                .can_retry = !downloading and !can_open and (!query.isNull(5) or !query.isNull(9)),
                .indeterminate = query.integer(7) <= 0,
                .fraction = query.real(8),
            });
        }

        const runtime = self.host.runtime;
        runtime.beginBatch();
        defer runtime.endBatch();
        self.directory.set(if (self.window.downloadManager()) |manager| o.text(o.send(manager.directory(), "path", o.Id, .{})) else "~/Downloads");
        self.rows.reconcile(rows.items, .id);
    }

    pub fn updateProgress(self: *DownloadsPage) !void {
        const query = try self.window.store.db.query(
            "SELECT id,received_bytes,total_bytes,fraction FROM downloads WHERE status='downloading'",
            &.{},
        );
        defer query.deinit();

        const runtime = self.host.runtime;
        runtime.beginBatch();
        defer runtime.endBatch();
        while (try query.next()) {
            const row = self.find(query.text(0)) orelse continue;
            row.field(.indeterminate).set(query.integer(2) <= 0);
            row.field(.fraction).set(query.real(3));
            row.field(.status).set(o.text(app.downloadBytes(query.integer(1), query.integer(2))));
        }
    }

    fn buildView(self: *DownloadsPage, scope: *rui.Scope) rui.Node {
        const heading = rui.Column(scope, .{ .spacing = 5, .alignment = .leading, .max_width = rui.infinity }, .{
            rui.Text(scope, .{ .text = "Downloads", .size = 29, .weight = .bold, .color = text, .min_height = 43.5 }),
            rui.Text(scope, .{ .text = self.directory, .size = 14, .color = secondary, .min_height = 21, .selectable = true }),
        });
        const actions = rui.Row(scope, .{ .spacing = 8 }, .{
            button(scope, "Show Folder", scope.action(self.window, app.openDownloadFolder)),
            rui.If(scope, scope.computed(bool, self.rows, hasFinished), .{
                .then = button(scope, "Clear Finished", scope.action(self.window, app.clearFinishedDownloads)),
            }),
        });
        const empty = rui.Column(scope, .{
            .spacing = 8,
            .alignment = .leading,
            .padding = self.section_padding,
            .max_width = rui.infinity,
            .background = surface,
            .border_color = border,
            .corner_radius = 12,
        }, .{
            rui.Text(scope, .{ .text = "No downloads yet", .size = 15, .weight = .semibold, .color = text }),
            rui.Text(scope, .{
                .text = if (self.window.mode == .private) "Files remain on disk after private browsing ends." else "Files you download will appear here.",
                .size = 14,
                .color = secondary,
            }),
        });
        // Keep the entire page scrollable, including the header at short heights.
        const main = rui.Column(scope, .{
            .alignment = .leading,
            .spacing = 26,
            .padding_h = self.side_padding,
            .padding_v = self.top_padding,
            .max_width = 850,
        }, .{
            heading,
            rui.Column(scope, .{ .spacing = 16, .alignment = .leading, .max_width = rui.infinity }, .{
                actions,
                rui.If(scope, scope.computed(bool, self.rows, hasRows), .{
                    .then = rui.ForEach(scope, self.rows, self, renderRow),
                    .otherwise = empty,
                }),
            }),
        });
        return rui.Scroll(scope, .{ .max_width = rui.infinity, .max_height = rui.infinity, .background = background }, .{
            rui.Column(scope, .{ .alignment = .center, .max_width = rui.infinity }, .{main}),
        });
    }

    fn button(scope: *rui.Scope, title: []const u8, action: rui.Action) rui.Node {
        const hovered = scope.signal(bool, false);
        return rui.Button(scope, .{
            .text = title,
            .style = .plain,
            .hovered = hovered,
            .on_click = action,
            .background = surface,
            .border_color = scope.computed(rui.Color, hovered, buttonBorder),
            .corner_radius = 7,
        }, .{
            rui.Text(scope, .{ .text = title, .size = 14, .color = text, .padding_h = 11, .padding_v = 6, .min_height = 33 }),
        });
    }

    fn buttonBorder(hovered: rui.Signal(bool)) rui.Color {
        return if (hovered.get()) secondary else border;
    }

    fn renderRow(self: *DownloadsPage, scope: *rui.Scope, _: u64, row: rui.Record(Row)) rui.Node {
        const context: RowContext = .{ .window = self.window, .row = row };
        const file = rui.Row(scope, .{ .spacing = 12, .alignment = .center }, .{
            rui.Icon(scope, .{ .icon = scope.computed([]const u8, row, rowIcon), .size = 22, .color = secondary }),
            rui.Column(scope, .{ .spacing = 4, .alignment = .leading, .max_width = rui.infinity }, .{
                rui.Text(scope, .{ .text = row.field(.name), .tooltip = row.field(.name), .size = 15, .weight = .semibold, .color = text, .line_limit = 1 }),
                rui.Text(scope, .{ .text = row.field(.host), .size = 13, .color = secondary, .line_limit = 1 }),
            }),
            rui.If(scope, row.field(.downloading), .{
                .otherwise = rui.Button(scope, .{
                    .icon = "xmark",
                    .style = .plain,
                    .color = secondary,
                    .width = 28,
                    .height = 28,
                    .accessibility_label = "Remove Download",
                    .tooltip = "Remove from list",
                    .on_click = scope.action(context, onRow(app.removeDownloadById)),
                }, .{}),
            }),
        });
        const status = rui.Column(scope, .{ .spacing = 6, .alignment = .leading, .max_width = rui.infinity }, .{
            rui.If(scope, row.field(.downloading), .{
                .then = rui.Progress(scope, .{ .fraction = row.field(.fraction), .indeterminate = row.field(.indeterminate) }),
            }),
            rui.Text(scope, .{ .text = row.field(.status), .size = 13, .color = secondary }),
        });
        return rui.Column(scope, .{
            .spacing = 14,
            .alignment = .leading,
            .padding = self.section_padding,
            .max_width = rui.infinity,
            .background = surface,
            .border_color = border,
            .corner_radius = 12,
        }, .{
            file,
            rui.Row(scope, .{ .spacing = 8, .alignment = .center }, .{
                status,
                rui.If(scope, row.field(.downloading), .{
                    .then = button(scope, "Cancel", scope.action(context, onRow(app.cancelDownloadById))),
                    .otherwise = rui.If(scope, row.field(.can_open), .{
                        .then = rui.Row(scope, .{ .spacing = 8, .min_width = 186 }, .{
                            button(scope, "Open", scope.action(context, onRow(app.openDownloadById))),
                            button(scope, "Show in Finder", scope.action(context, onRow(app.revealDownloadById))),
                        }),
                        .otherwise = rui.If(scope, row.field(.can_retry), .{
                            .then = button(scope, "Retry", scope.action(context, onRow(app.retryDownloadById))),
                        }),
                    }),
                }),
            }),
        });
    }

    fn hasFinished(rows: rui.List(Row)) bool {
        for (0..rows.count()) |index| if (!rows.at(index).field(.downloading).get()) return true;
        return false;
    }

    fn hasRows(rows: rui.List(Row)) bool {
        return rows.count() > 0;
    }

    fn rowIcon(row: rui.Record(Row)) []const u8 {
        return if (row.field(.completed).get()) "doc" else "arrow.down.doc";
    }

    /// An action that runs `function` on the download a row shows.
    fn onRow(comptime function: fn (*app.Window, []const u8) void) fn (RowContext) void {
        return struct {
            fn call(context: RowContext) void {
                function(context.window, context.row.field(.id).get());
            }
        }.call;
    }
};
