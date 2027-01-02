//! Fixed navigation controls: above the tab scroller in the sidebar, or before
//! the tabs in the title bar when tabs are horizontal.
const std = @import("std");
const app = @import("app.zig");
const urls = @import("address.zig");
const ui = @import("ui.zig");
const native = @import("ui_native.zig");
const o = @import("objc.zig");
const send = o.send;
const str = o.string;
const id = ui.native.id;

extern "c" fn origami_appearance_warning_color() o.Id;

const button_width = 28;
/// The side of the square behind a hovered control, which New Tab shares
/// beside horizontal tabs.
pub const hover_size = button_width - 4;
const address_height = 34;
/// The height of a horizontal tab, which the field sits beside.
const strip_address_height = 30;
const strip_address_min = 160;
const strip_address_max = 240;
pub const navigation_width = 2 * button_width;

/// What the address field says about the page, besides where it came from.
pub const Mark = enum {
    none,
    /// The page came over HTTP from another computer.
    insecure,
    /// Origami's own error page stands in for an address that did not load.
    failed,

    fn note(self: Mark) []const u8 {
        return switch (self) {
            .none => "",
            .insecure => "Not Secure",
            .failed => "Not loaded",
        };
    }
    /// What the mark tells the user, in a sentence.
    fn meaning(self: Mark) []const u8 {
        return switch (self) {
            .none => "",
            .insecure => "Not secure: anyone on the network can read or change this page.",
            .failed => "This page did not load.",
        };
    }
    fn tooltip(self: Mark) []const u8 {
        return switch (self) {
            .none => "Open Location (⌘L)",
            inline else => |marked| comptime marked.meaning() ++ " Open Location (⌘L)",
        };
    }
};

pub fn mark(tab: *app.Tab, url: o.Id) Mark {
    const failed = send(tab.web, "_unreachableURL", o.Id, .{});
    if (failed != null and std.mem.eql(u8, urls.absolute(failed), urls.absolute(url))) return .failed;
    return if (urls.unencrypted(url)) .insecure else .none;
}

fn click(w: *app.Window, button: ui.Button) void {
    app.perform(w, @fromBackingInt(@intCast(button.tag()))) catch |err| app.report(err);
}

// Keep the command, symbol, and VoiceOver label in sync on the same button.
fn setCommand(button: ui.Button, action: app.Action) void {
    const title, const symbol = switch (action) {
        .back => .{ "Back", "chevron.left" },
        .forward => .{ "Forward", "chevron.right" },
        .reload => .{ "Reload", "arrow.clockwise" },
        .stop => .{ "Stop Loading", "xmark" },
        else => unreachable,
    };
    const image = send(o.cls("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", o.Id, .{ str(symbol), str(title) });
    send(id(button), "setImage:", void, .{image});
    send(id(button), "setTag:", void, .{@backingInt(action)});
    send(id(button), "setToolTip:", void, .{str(title)});
    button.setAccessibilityLabel(title);
}

fn iconButton(w: *app.Window, parent: ui.View, action: app.Action, x: f64, y: f64) ui.Button {
    const button = ui.native.button(&w.ui_scope, parent, "OrigamiUIHoverButton", .{
        .frame = o.rect(x, y, button_width, button_width),
        .on_click = ui.onClick(w, click),
    });
    setCommand(button, action);
    const config = send(o.cls("NSImageSymbolConfiguration"), "configurationWithPointSize:weight:", o.Id, .{ @as(f64, if (action == .reload) 13 else 15), @as(f64, 0.23) });
    send(id(button), "setImagePosition:", void, .{@as(usize, 1)});
    send(id(button), "setSymbolConfiguration:", void, .{config});
    send(id(button), "setContentTintColor:", void, .{native.color("labelColor")});
    // AppKit's toolbar bezel shifts the symbol and uses the system accent
    // on hover. Give the icon and the neutral hover surface one center.
    const hover = native.view("OrigamiHoverSquare", o.rect(2, 2, hover_size, hover_size));
    defer o.release(hover);
    native.add(id(button), hover);
    send(hover, "setHidden:", void, .{true});
    send(id(button), "setHoverBackground:", void, .{hover});
    return button;
}

/// The mark of a popup window. A popup shows its whole address where other
/// windows have tabs, and the sign and the words stand before that address.
pub const PopupMark = struct {
    root: ui.View,
    glyph: ui.Image,
    note: ui.Label,
    state: Mark = .none,

    /// The room the address keeps, at the least, before the words give way.
    const address_min = 120;

    pub fn init(parent: o.Id) PopupMark {
        const root = native.view("OrigamiView", .{});
        native.add(parent, root);
        defer o.release(root);
        send(root, "setHidden:", void, .{true});
        send(root, "setAccessibilityElement:", void, .{true});
        send(root, "setAccessibilityRole:", void, .{str("AXStaticText")});
        const glyph = ui.image(app.v(root), .{ .symbol = "exclamationmark.triangle", .point_size = 13, .frame = o.rect(0, 7, 16, 16) });
        const note = ui.label(app.v(root), .{ .font_size = 12, .weight = .medium });
        inline for (.{ note, glyph }) |part| send(id(part), "setAccessibilityElement:", void, .{false});
        return .{ .root = app.v(root), .glyph = glyph, .note = note };
    }

    /// Whether the mark changed, and with it the room left for the address.
    pub fn update(self: *PopupMark, tab: *app.Tab) bool {
        const raw = o.text(tab.url);
        const state: Mark = if (raw.len == 0 or tab.kind != .web) .none else mark(tab, urls.url(raw));
        if (state == self.state) return false;
        self.state = state;
        self.root.setHidden(state == .none);
        if (state == .none) return true;
        const color = if (state == .insecure) origami_appearance_warning_color() else native.color("secondaryLabelColor");
        self.glyph.setSymbol(if (state == .insecure) "exclamationmark.triangle" else "exclamationmark.circle");
        send(id(self.glyph), "setContentTintColor:", void, .{color});
        self.note.setText(state.note());
        send(id(self.note), "setTextColor:", void, .{color});
        send(id(self.root), "setAccessibilityLabel:", void, .{str(state.note())});
        send(id(self.root), "setToolTip:", void, .{str(state.meaning())});
        return true;
    }

    /// Lays the mark out from `left` in a header that ends at `right`, and
    /// returns where the address starts.
    pub fn layout(self: PopupMark, left: f64, right: f64) f64 {
        if (self.state == .none) return left;
        const note_width = @ceil(send(id(self.note), "fittingSize", o.Size, .{}).width);
        // In a small popup the words give way to the address; the sign stays.
        const worded = right - left - 16 - 4 - note_width - 6 >= address_min;
        self.note.view().setHidden(!worded);
        const width = if (worded) 16 + 4 + note_width else 16;
        self.root.setFrame(o.rect(left, 5, width, 30));
        self.note.view().setFrame(o.rect(20, 7, note_width, 18));
        return left + width + 6;
    }
};

pub const Toolbar = struct {
    root: ui.View,
    back: ui.Button,
    forward: ui.Button,
    bar: ui.View,
    address: ui.Button,
    label: ui.Label,
    /// The words of a mark. They are empty when the page has none, and hidden
    /// when the field is too narrow for them and the whole site name.
    note: ui.Label,
    glyph: ui.Image,
    reload: ui.Button,

    pub fn init(w: *app.Window) Toolbar {
        // Keep the header behind the window's overlays, even when enabled
        // while a palette is already open.
        const root = native.view("OrigamiView", .{});
        native.addBelow(w.root, root, w.strip);
        defer o.release(root);
        const bar = native.view("OrigamiSidebarAddress", .{});
        native.add(root, bar);
        defer o.release(bar);
        const glyph = ui.image(app.v(bar), .{ .symbol = "magnifyingglass", .point_size = 13, .frame = o.rect(10, 9, 16, 16) });
        send(id(glyph), "setContentTintColor:", void, .{native.color("secondaryLabelColor")});
        const note = ui.label(app.v(bar), .{ .font_size = 12, .weight = .medium });
        note.view().setHidden(true);
        const label = ui.label(app.v(bar), .{ .font_size = 13 });
        inline for (.{ label, note, glyph }) |part| send(id(part), "setAccessibilityElement:", void, .{false});
        const address = w.ui_scope.button(app.v(bar), .{
            .accessibility_label = "Address Bar",
            .tooltip = Mark.none.tooltip(),
            .tag = @backingInt(app.Action.address),
            .on_click = ui.onClick(w, click),
        });
        return .{
            .root = app.v(root),
            .back = iconButton(w, app.v(root), .back, 82, 6),
            .forward = iconButton(w, app.v(root), .forward, 82 + button_width, 6),
            .bar = app.v(bar),
            .address = address,
            .label = label,
            .note = note,
            .glyph = glyph,
            .reload = iconButton(w, app.v(bar), .reload, 0, 0),
        };
    }

    /// The room the controls need before horizontal tabs, at the least.
    pub fn stripMinimum(w: *app.Window) f64 {
        return (if (w.navigation_buttons) @as(f64, navigation_width) else 0) + (if (w.address_bar) @as(f64, strip_address_min + 8) else 0);
    }

    /// Above vertical tabs. The bar stays pinned even when the selected tab
    /// scrolls out of view. Returns where the tabs start.
    pub fn layout(self: Toolbar, w: *app.Window, width: f64, top: f64) f64 {
        self.showControls(w);
        const bottom = top + if (w.address_bar) @as(f64, address_height + 6) else 0;
        self.root.setFrame(o.rect(0, 0, app.content_inset + width, bottom));
        if (w.address_bar) {
            self.bar.setFrame(o.rect(app.content_inset + 3, top + 1, width - 8, address_height));
            self.layoutField(w);
        }
        return bottom;
    }

    /// Before horizontal tabs, which end at `right`. Returns where they start.
    pub fn layoutStrip(self: Toolbar, w: *app.Window, right: f64) f64 {
        self.showControls(w);
        var x: f64 = 82;
        if (w.navigation_buttons) x += navigation_width;
        if (w.address_bar) {
            // The field gives way to the tabs as the window narrows.
            const width = @min(strip_address_max, @max(strip_address_min, @floor((right - x) * 0.3)));
            self.bar.setFrame(o.rect(x + 2, (40 - strip_address_height) / 2, width, strip_address_height));
            self.layoutField(w);
            x += width + 8;
        }
        self.root.setFrame(o.rect(0, 0, x, 40));
        return x;
    }

    fn showControls(self: Toolbar, w: *app.Window) void {
        self.back.view().setHidden(!w.navigation_buttons);
        self.forward.view().setHidden(!w.navigation_buttons);
        self.bar.setHidden(!w.address_bar);
    }

    fn layoutField(self: Toolbar, w: *app.Window) void {
        const size = self.bar.frame().size;
        const right = size.width - 3 - button_width;
        self.address.view().setFrame(o.rect(0, 0, if (w.reload_button) right else size.width, size.height));
        self.glyph.view().setFrame(o.rect(10, (size.height - 16) / 2, 16, 16));
        self.layoutLabel();
        self.reload.view().setHidden(!w.reload_button);
        self.reload.view().setFrame(o.rect(right, (size.height - button_width) / 2, button_width, button_width));
    }

    fn layoutLabel(self: Toolbar) void {
        const field = self.address.view().frame().size;
        const y = (field.height - 18) / 2;
        var left: f64 = if (send(id(self.glyph), "isHidden", bool, .{})) 10 else 31;
        const note_width = @ceil(send(id(self.note), "fittingSize", o.Size, .{}).width);
        // The words give way before the site's name loses a letter; the glyph
        // and the field's tint still carry the mark.
        const worded = self.note.text().len != 0 and field.width - left - 5 >= note_width + 5 + @ceil(send(id(self.label), "fittingSize", o.Size, .{}).width);
        self.note.view().setHidden(!worded);
        if (worded) {
            // One point lower: the smaller type then shares the name's baseline.
            self.note.view().setFrame(o.rect(left, y + 1, note_width, 18));
            left += note_width + 5;
        }
        self.label.view().setFrame(o.rect(left, y, @max(0, field.width - left - 5), 18));
    }

    pub fn update(self: Toolbar, tab: ?*app.Tab) void {
        const web = if (tab) |t| t.web else null;
        self.back.setEnabled(send(web, "canGoBack", bool, .{}));
        self.forward.setEnabled(send(web, "canGoForward", bool, .{}));
        const raw = if (tab) |t| o.text(t.url) else "";
        const loading = send(web, "isLoading", bool, .{});
        const action: app.Action = if (loading) .stop else .reload;
        if (self.reload.tag() != @backingInt(action)) setCommand(self.reload, action);
        self.reload.setEnabled(loading or (web != null and raw.len != 0));

        // Clicking the compact origin opens the full, editable address in
        // Open Location, sharing its suggestions and keyboard behavior.
        const empty = raw.len == 0;
        const internal = tab != null and tab.?.kind != .web;
        const url = if (empty or internal) null else urls.url(raw);
        const file = send(url, "isFileURL", bool, .{});
        const state: Mark = if (url == null) .none else mark(tab.?, url);
        const symbol: ?[]const u8 = if (internal) "paperplane" else if (empty) "magnifyingglass" else switch (state) {
            .insecure => "exclamationmark.triangle",
            .failed => "exclamationmark.circle",
            .none => if (file) "doc" else null,
        };
        const text = if (internal)
            (if (empty) tab.?.kind.title() else std.mem.trimEnd(u8, raw, "/"))
        else if (empty)
            "Search or enter address"
        else if (urls.origin(url)) |origin| blk: {
            const value = o.text(origin);
            break :blk value[std.mem.indexOf(u8, value, "://").? + 3 ..];
        } else if (file)
            o.text(send(url, "lastPathComponent", o.Id, .{}))
        else
            raw;
        const note = state.note();
        if (send(id(self.glyph), "isHidden", bool, .{}) == (symbol == null) and std.mem.eql(u8, self.label.text(), text) and std.mem.eql(u8, self.note.text(), note)) return;
        self.glyph.view().setHidden(symbol == null);
        if (symbol) |name| self.glyph.setSymbol(name);
        const warning = origami_appearance_warning_color();
        send(id(self.glyph), "setContentTintColor:", void, .{if (state == .insecure) warning else native.color("secondaryLabelColor")});
        // Keep the domain suffix visible, even in a narrow sidebar.
        send(id(self.label), "setLineBreakMode:", void, .{@as(usize, if (empty) 4 else 5)});
        self.label.setText(text);
        self.label.setColor(if ((empty and !internal) or state == .failed) .secondary else .primary);
        self.note.setText(note);
        send(id(self.note), "setTextColor:", void, .{if (state == .insecure) warning else native.color("secondaryLabelColor")});
        send(id(self.bar), "setWarned:", void, .{state == .insecure});
        self.layoutLabel();
        var buffer: [512]u8 = undefined;
        const spoken = if (note.len == 0) text else std.fmt.bufPrint(&buffer, "{s}, {s}", .{ note, text }) catch text;
        send(id(self.address), "setAccessibilityValue:", void, .{str(spoken)});
        send(id(self.address), "setToolTip:", void, .{str(state.tooltip())});
    }
};
