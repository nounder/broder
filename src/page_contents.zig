//! Favicon, title/address, loading and audio indicators shared by page surfaces.
//! The host owns its background, selection, hover, close and drag behavior.
const std = @import("std");
const ui = @import("ui.zig");
const o = @import("objc.zig");
const n = @import("ui_native.zig");
const motion = @import("tab_animation.zig");
extern "c" fn CGPathCreateWithEllipseInRect(o.Rect, ?*const anyopaque) o.Id;
extern "c" fn CGPathRelease(o.Id) void;
extern "c" fn CGPathRetain(o.Id) o.Id;

pub const glyph_size: f64 = 24;
pub const icon_size: f64 = 16;
pub const loading_icon_size: f64 = 12;
pub const spinner_diameter: f64 = 18;
pub const spinner_stroke: f64 = 1.5;
pub const spinner_gap: f64 = 1;
pub const loading_scale = loading_icon_size / icon_size;
// Express the spinner's inner clearance in the unscaled 16-point image space.
pub const loading_clip_diameter = (spinner_diameter - spinner_stroke - spinner_gap * 2) / loading_scale;
/// Room between a page surface's edge and its favicon's box, and between its
/// title and the other edge. Tabs sit edge to edge with only the selected one
/// in a capsule, so the two together are the space from one tab's title to the
/// next tab's favicon.
pub const leading: f64 = 6;
pub const trailing: f64 = 8;
pub const title_x: f64 = leading + glyph_size + 4;

/// What an extension recording a tab means for a page: it is recorded, or it
/// is kept silent so that the recording of another tab holds none of its sound.
pub const Capture = enum { none, recorded, silenced };

fn addHover(button: ui.Button) ui.View {
    const hover = ui.native.view(n.view("OrigamiDecoration", o.rect(0, 3, 24, 24)));
    n.add(ui.native.id(button), ui.native.id(hover));
    o.release(ui.native.id(hover));
    n.background(ui.native.id(hover), n.alpha(n.color("labelColor"), 0.12), 5);
    hover.setHidden(true);
    o.send(ui.native.id(button), "setHoverBackground:", void, .{ui.native.id(hover)});
    return hover;
}

fn iconClipPath(loading: bool) o.Id {
    const diameter = if (loading) loading_clip_diameter else glyph_size;
    const inset_ = (icon_size - diameter) / 2;
    return CGPathCreateWithEllipseInRect(o.rect(inset_, inset_, diameter, diameter), null);
}

/// Where the name of the site stands in an address: `authority` follows the
/// scheme, `start` follows any user name, and `end` is where the path begins.
pub const Site = struct { authority: usize, start: usize, end: usize };
/// Null for an address that names no website, such as a file or a `data:` page.
pub fn site(address: []const u8) ?Site {
    const inner: usize = if (std.ascii.startsWithIgnoreCase(address, "blob:")) 5 else 0;
    const authority = for ([_][]const u8{ "https://", "http://" }) |scheme| {
        if (std.ascii.startsWithIgnoreCase(address[inner..], scheme)) break inner + scheme.len;
    } else return null;
    const end = std.mem.indexOfAnyPos(u8, address, authority, "/?#") orelse address.len;
    const start = if (std.mem.lastIndexOfScalar(u8, address[authority..end], '@')) |at| authority + at + 1 else authority;
    return if (start < end) .{ .authority = authority, .start = start, .end = end } else null;
}
fn textWidth(font: o.Id, text: []const u8) f64 {
    const attributes = o.send(o.cls("NSDictionary"), "dictionaryWithObject:forKey:", o.Id, .{ font, o.string("NSFont") });
    return @ceil(o.send(o.string(text), "sizeWithAttributes:", o.Size, .{attributes}).width);
}

pub const Contents = struct {
    root: ui.View, // Borrowed host; the contents never style or replace it.
    icon: o.Id, // Owned by glyph's layer, with a fixed center and anchor.
    picture: o.Id,
    icon_clip: o.Id,
    glyph: ui.View,
    audio: ui.View,
    audio_icon: ui.Image,
    playing_audio: bool = false,
    capture: Capture = .none,
    /// Lies over the audio slot while a recording concerns the page.
    capture_button: ?ui.Button = null,
    capture_hover: ?ui.View = null,
    popup_button: ?ui.Button = null,
    popup_icon: ?ui.Image = null,
    popup_decoration: ?ui.View = null,
    popup_hover: ?ui.View = null,
    popup_blocked: bool = false,
    popup_notice: bool = false,
    loading_ring: o.Id,
    title_mask: o.Id,
    loading: bool = false,
    laid_out: bool = false,
    /// Room the host keeps at the trailing edge for its own controls.
    reserve: f64 = 0,
    title: ui.Label,
    /// The room the title has, which `fitAddress` can leave part of unused.
    title_room: f64 = 0,
    /// The whole address a popup window shows in place of a title. Owned.
    address: o.Id = null,
    image: o.Id = null, // Borrowed from picture.contents.
    pub fn init(parent: ui.View, symbol: []const u8) Contents {
        const audio = ui.native.view(n.view("OrigamiDecoration", o.rect(210, 7, 16, 16)));
        n.add(ui.native.id(parent), ui.native.id(audio));
        o.release(ui.native.id(audio));
        const audio_icon = ui.image(audio, .{ .symbol = "speaker.wave.2.fill", .point_size = 13, .frame = o.rect(0, 0, 16, 16) });
        audio.setHidden(true);
        const glyph = ui.native.view(n.view("OrigamiDecoration", o.rect(leading, 3, glyph_size, glyph_size)));
        n.add(ui.native.id(parent), ui.native.id(glyph));
        o.release(ui.native.id(glyph));
        o.send(ui.native.id(glyph), "setWantsLayer:", void, .{true});
        const icon = o.new("CALayer");
        o.send(icon, "setBounds:", void, .{o.rect(0, 0, icon_size, icon_size)});
        o.send(icon, "setAnchorPoint:", void, .{o.Point{ .x = 0.5, .y = 0.5 }});
        o.send(icon, "setPosition:", void, .{o.Point{ .x = glyph_size / 2, .y = glyph_size / 2 }});
        o.send(o.send(ui.native.id(glyph), "layer", o.Id, .{}), "addSublayer:", void, .{icon});
        o.release(icon);
        const picture = o.new("CALayer");
        o.send(picture, "setFrame:", void, .{o.rect(0, 0, icon_size, icon_size)});
        o.send(picture, "setContentsGravity:", void, .{o.string("resizeAspect")});
        o.send(icon, "addSublayer:", void, .{picture});
        o.release(picture);
        const icon_clip = o.new("CAShapeLayer");
        o.send(icon_clip, "setFrame:", void, .{o.rect(0, 0, icon_size, icon_size)});
        const full_icon = iconClipPath(false);
        defer CGPathRelease(full_icon);
        o.send(icon_clip, "setPath:", void, .{full_icon});
        o.send(icon_clip, "setFillColor:", void, .{o.send(n.color("blackColor"), "CGColor", o.Id, .{})});
        o.send(icon, "setMask:", void, .{icon_clip});
        o.release(icon_clip);
        const ring = o.new("CAShapeLayer");
        const spinner_box = spinner_diameter + 2;
        const spinner_inset = (glyph_size - spinner_box) / 2;
        o.send(ring, "setFrame:", void, .{o.rect(spinner_inset, spinner_inset, spinner_box, spinner_box)});
        const path = CGPathCreateWithEllipseInRect(o.rect(1, 1, spinner_diameter, spinner_diameter), null);
        defer CGPathRelease(path);
        o.send(ring, "setPath:", void, .{path});
        o.send(ring, "setFillColor:", void, .{@as(o.Id, null)});
        o.send(ring, "setLineWidth:", void, .{spinner_stroke});
        o.send(ring, "setLineCap:", void, .{o.string("round")});
        o.send(ring, "setStrokeEnd:", void, .{@as(f64, 0.72)});
        o.send(ring, "setOpacity:", void, .{@as(f32, 0)});
        o.send(o.send(ui.native.id(glyph), "layer", o.Id, .{}), "addSublayer:", void, .{ring});
        o.release(ring);
        const title = ui.label(parent, .{ .frame = o.rect(title_x, 6, 188, 18), .font_size = 13 });
        o.send(ui.native.id(title), "setWantsLayer:", void, .{true});
        const title_mask = o.new("CAGradientLayer");
        o.send(title_mask, "setAnchorPoint:", void, .{o.Point{}});
        o.send(title_mask, "setStartPoint:", void, .{o.Point{ .x = 0, .y = 0.5 }});
        o.send(title_mask, "setEndPoint:", void, .{o.Point{ .x = 1, .y = 0.5 }});
        const solid = o.send(n.color("blackColor"), "CGColor", o.Id, .{});
        const clear = o.send(n.color("clearColor"), "CGColor", o.Id, .{});
        const colors = [_]o.Id{ solid, solid, clear };
        const stops = [_]o.Id{ motion.number(0), motion.number(0.85), motion.number(1) };
        o.send(title_mask, "setColors:", void, .{o.send(o.cls("NSArray"), "arrayWithObjects:count:", o.Id, .{ &colors, @as(usize, colors.len) })});
        o.send(title_mask, "setLocations:", void, .{o.send(o.cls("NSArray"), "arrayWithObjects:count:", o.Id, .{ &stops, @as(usize, stops.len) })});
        // Retain via the label's layer, with the feather beyond the final text.
        o.send(o.send(ui.native.id(title), "layer", o.Id, .{}), "setMask:", void, .{title_mask});
        o.release(title_mask);
        var contents = Contents{ .root = parent, .icon = icon, .picture = picture, .icon_clip = icon_clip, .glyph = glyph, .audio = audio, .audio_icon = audio_icon, .loading_ring = ring, .title_mask = title_mask, .title = title };
        contents.setPicture(null, symbol);
        contents.setAppearance(n.color("labelColor"), n.color("systemBlueColor"), 0);
        return contents;
    }
    pub fn configurePopupAction(self: *Contents, scope: *ui.Scope, parent: ui.View, context: anytype, comptime callback: anytype) void {
        const button = ui.native.button(scope, parent, "OrigamiUIHoverButton", .{ .frame = o.rect(200, 0, 28, 30), .accessibility_label = "Open Blocked Pop-up", .tooltip = "Open Blocked Pop-up", .on_click = ui.onClick(context, callback) });
        self.popup_hover = addHover(button);
        const decoration = ui.native.view(n.view("OrigamiDecoration", o.rect(0, 0, 28, 30)));
        n.add(ui.native.id(button), ui.native.id(decoration));
        o.release(ui.native.id(decoration));
        self.popup_decoration = decoration;
        self.popup_icon = ui.image(decoration, .{ .symbol = "macwindow.on.rectangle", .point_size = 14, .frame = o.rect(6, 7, 16, 16) });
        // Fill the same 16-point image box as the favicon; SF Symbols' natural
        // image size otherwise leaves this action noticeably smaller.
        o.send(ui.native.id(self.popup_icon.?), "setImageScaling:", void, .{@as(usize, 3)});
        button.view().setHidden(true);
        self.popup_button = button;
    }
    /// A click on the mark of a recording asks what the user wants done about it.
    pub fn configureCaptureAction(self: *Contents, scope: *ui.Scope, parent: ui.View, context: anytype, comptime callback: anytype) void {
        const button = ui.native.button(scope, parent, "OrigamiUIHoverButton", .{ .frame = o.rect(200, 0, 24, 30), .on_click = ui.onClick(context, callback) });
        self.capture_hover = addHover(button);
        button.view().setHidden(true);
        self.capture_button = button;
    }
    /// The note says in a sentence what the mark means.
    pub fn setCapture(self: *Contents, capture: Capture, note: o.Id) void {
        if (self.capture_button) |button| {
            o.send(ui.native.id(button), "setToolTip:", void, .{note});
            o.send(ui.native.id(button), "setAccessibilityLabel:", void, .{note});
        }
        if (self.capture == capture) return;
        self.capture = capture;
        self.audio_icon.setSymbol(switch (capture) {
            .none => "speaker.wave.2.fill",
            .recorded => "record.circle.fill",
            .silenced => "speaker.slash.fill",
        });
        o.send(ui.native.id(self.audio_icon), "setContentTintColor:", void, .{self.audioTint(o.send(ui.native.id(self.title), "textColor", o.Id, .{}))});
        self.updateAccessibilityValue();
        self.layout(self.root.frame().size.width);
    }
    fn audioTint(self: *Contents, foreground: o.Id) o.Id {
        return if (self.capture == .recorded) n.color("systemRedColor") else foreground;
    }
    /// A recorded page shows it whether or not it sounds. A silenced one shows
    /// that only while it would sound.
    pub fn marked(self: *const Contents) bool {
        return self.playing_audio or self.capture == .recorded;
    }
    pub fn setPopupBlocked(self: *Contents, blocked: bool, notice: bool) void {
        if (self.popup_blocked == blocked and self.popup_notice == notice) return;
        self.popup_blocked = blocked;
        self.popup_notice = notice;
        if (self.popup_button) |button| button.view().setHidden(!blocked);
        self.layout(self.root.frame().size.width);
    }
    fn setPicture(self: *Contents, image: o.Id, symbol: []const u8) void {
        o.send(o.cls("CATransaction"), "begin", void, .{});
        defer o.send(o.cls("CATransaction"), "commit", void, .{});
        o.send(o.cls("CATransaction"), "setDisableActions:", void, .{true});
        o.send(self.picture, "setContents:", void, .{image});
        o.send(self.picture, "setBackgroundColor:", void, .{@as(o.Id, null)});
        if (image != null) {
            o.send(self.picture, "setMask:", void, .{@as(o.Id, null)});
        } else {
            const template = o.send(o.cls("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", o.Id, .{ o.string(symbol), @as(o.Id, null) });
            const mask = o.new("CALayer");
            o.send(mask, "setFrame:", void, .{o.rect(0, 0, icon_size, icon_size)});
            o.send(mask, "setContentsGravity:", void, .{o.string("resizeAspect")});
            o.send(mask, "setContentsScale:", void, .{o.send(self.picture, "contentsScale", f64, .{})});
            o.send(mask, "setContents:", void, .{template});
            o.send(self.picture, "setMask:", void, .{mask});
            o.release(mask);
            o.send(self.picture, "setBackgroundColor:", void, .{o.send(o.send(ui.native.id(self.title), "textColor", o.Id, .{}), "CGColor", o.Id, .{})});
        }
        self.image = image;
    }

    pub fn setAppearance(self: *Contents, foreground: o.Id, accent: o.Id, weight: f64) void {
        o.send(ui.native.id(self.title), "setTextColor:", void, .{foreground});
        o.send(ui.native.id(self.audio_icon), "setContentTintColor:", void, .{self.audioTint(foreground)});
        if (self.popup_icon) |icon| o.send(ui.native.id(icon), "setContentTintColor:", void, .{foreground});
        inline for (.{ self.popup_hover, self.capture_hover }) |slot| if (slot) |hover| n.background(ui.native.id(hover), n.alpha(foreground, 0.12), 5);
        o.send(self.loading_ring, "setStrokeColor:", void, .{o.send(accent, "CGColor", o.Id, .{})});
        if (self.image == null) o.send(self.picture, "setBackgroundColor:", void, .{o.send(foreground, "CGColor", o.Id, .{})});
        o.send(ui.native.id(self.title), "setFont:", void, .{o.send(o.cls("NSFont"), "systemFontOfSize:weight:", o.Id, .{ @as(f64, 13), weight })});
    }
    pub fn layout(self: *Contents, width: f64) void {
        o.send(o.cls("CATransaction"), "begin", void, .{});
        defer o.send(o.cls("CATransaction"), "commit", void, .{});
        o.send(o.cls("CATransaction"), "setDisableActions:", void, .{true});
        self.laid_out = true;
        const backing_scale = @max(1, o.send(o.send(ui.native.id(self.glyph), "window", o.Id, .{}), "backingScaleFactor", f64, .{}));
        o.send(self.picture, "setContentsScale:", void, .{backing_scale});
        o.send(self.icon_clip, "setContentsScale:", void, .{backing_scale});
        o.send(self.loading_ring, "setContentsScale:", void, .{backing_scale});
        const template = o.send(self.picture, "mask", o.Id, .{});
        if (template != null) o.send(template, "setContentsScale:", void, .{backing_scale});
        const compact = width < 56;
        const paired = compact and (self.marked() or self.popup_blocked);
        const slot = @min(glyph_size, @max(0, if (paired) (width - 6) / 2 else width - 4));
        const glyph_x = if (paired) @min(2, width / 4) else if (compact) (width - slot) / 2 else leading;
        self.glyph.setFrame(o.rect(glyph_x, (30 - slot) / 2, slot, slot));
        o.send(ui.native.id(self.glyph), "setBounds:", void, .{o.rect(0, 0, glyph_size, glyph_size)});
        const audio_size = @min(16, @max(0, if (compact) (width - 6) / 2 else 16));
        const right = width - self.reserve;
        self.audio.setFrame(o.rect(@max(0, right - (if (compact) @min(2, width / 4) else trailing) - audio_size - (if (self.popup_blocked and !compact) glyph_size + leading else 0)), (30 - audio_size) / 2, audio_size, audio_size));
        self.audio_icon.view().setFrame(o.rect(0, 0, audio_size, audio_size));
        const unmarked = !self.marked() or (compact and self.popup_blocked);
        self.audio.setHidden(unmarked);
        if (self.capture_button) |button| {
            const audio = self.audio.frame();
            const margin: f64 = if (compact) 0 else 4;
            button.view().setFrame(o.rect(audio.origin.x - margin, 0, audio.size.width + 2 * margin, 30));
            if (self.capture_hover) |hover| hover.setFrame(o.rect(0, 3, audio.size.width + 2 * margin, 24));
            button.view().setHidden(unmarked or self.capture == .none);
        }
        if (self.popup_button) |button| {
            const slot_width = if (compact) width / 2 else glyph_size;
            const inset = if (compact) @as(f64, 0) else leading;
            button.view().setFrame(o.rect(@max(0, right - inset - slot_width), 0, slot_width, 30));
            if (self.popup_hover) |hover| hover.setFrame(o.rect(0, 3, slot_width, 24));
            if (self.popup_decoration) |decoration| decoration.setFrame(o.rect(0, 0, slot_width, 30));
            if (self.popup_icon) |icon| {
                const size = @min(16, @max(0, slot_width - 2));
                icon.view().setFrame(o.rect((slot_width - size) / 2, (30 - size) / 2, size, size));
            }
        }
        self.title_room = @max(0, right - title_x - trailing - (if (self.marked()) @as(f64, 24) else 0) - (if (self.popup_blocked) glyph_size + leading else 0));
        self.title.view().setFrame(o.rect(title_x, 6, self.title_room, 18));
        self.title.view().setHidden(compact);
        o.send(self.title_mask, "setFrame:", void, .{o.rect(0, 0, self.title_room + 40, 18)});
        self.fitAddress();
    }

    /// Shows a popup window's address where a tab shows its title.
    pub fn updateAddress(self: *Contents, address: []const u8, image: o.Id, symbol: []const u8) void {
        if (self.address == null or !std.mem.eql(u8, o.text(self.address), address)) {
            o.release(self.address);
            self.address = o.retain(o.string(address));
        }
        self.update(address, image, symbol);
        self.fitAddress();
    }
    /// The title cuts a long text at its end, and for an address the cut must
    /// not fall inside the site's name: what stays of a name such as
    /// accounts.example.com.more.attacker.test reads as another site's. While
    /// the name fits, with a sign that the address goes on after it, the whole
    /// address shows. When it does not, the name shows alone and is cut at its
    /// start, so that its end is always in view. A user name before the site's
    /// is left out either way, since it reads as a site's name too.
    fn fitAddress(self: *Contents) void {
        if (self.address == null) return;
        const address = o.text(self.address);
        // The title fades out towards its end. The name keeps to the part that does not.
        const solid = @min(self.title_room, 0.85 * (self.title_room + 40));
        var lead_buffer: [1024]u8 = undefined;
        var whole_buffer: [4096]u8 = undefined;
        var text: []const u8 = if (self.popup_notice) "Pop-up Window Blocked" else address;
        var name_only = false;
        if (!self.popup_notice) if (site(address)) |found| {
            const name = address[found.start..found.end];
            const scheme = address[0..found.authority];
            const lead = std.fmt.bufPrint(&lead_buffer, "{s}{s}/\u{2026}", .{ scheme, name }) catch "";
            const whole: ?[]const u8 = if (found.start == found.authority) address else std.fmt.bufPrint(&whole_buffer, "{s}{s}", .{ scheme, address[found.start..] }) catch null;
            // Four points are the label's own margins.
            const fits = lead.len > 0 and whole != null and textWidth(o.send(ui.native.id(self.title), "font", o.Id, .{}), lead) + 4 <= solid;
            name_only = !fits;
            text = if (fits) whole.? else name;
        };
        if (!std.mem.eql(u8, self.title.text(), text)) self.title.setText(text);
        // NSLineBreakByTruncatingHead is 3, and NSLineBreakByTruncatingTail 4.
        o.send(ui.native.id(self.title), "setLineBreakMode:", void, .{@as(usize, if (name_only) 3 else 4)});
        self.title.view().setFrame(o.rect(title_x, 6, if (name_only) solid else self.title_room, 18));
    }
    pub fn deinit(self: *Contents) void {
        o.release(self.address);
        self.address = null;
    }

    pub fn setReserve(self: *Contents, reserve: f64) void {
        if (self.reserve == reserve) return;
        self.reserve = reserve;
        self.layout(self.root.frame().size.width);
    }

    fn updateAccessibilityValue(self: *Contents) void {
        const sound = switch (self.capture) {
            .none => if (self.playing_audio) "Playing audio" else "",
            .recorded => "Being recorded",
            .silenced => if (self.playing_audio) "Muted during a recording" else "",
        };
        var buffer: [48]u8 = undefined;
        const value = if (self.loading and sound.len > 0) std.fmt.bufPrint(&buffer, "Loading, {s}", .{sound}) catch unreachable else if (self.loading) "Loading" else sound;
        o.send(ui.native.id(self.root), "setAccessibilityValue:", void, .{o.string(value)});
    }

    pub fn setPlayingAudio(self: *Contents, playing: bool) void {
        if (self.playing_audio == playing) return;
        self.playing_audio = playing;
        self.updateAccessibilityValue();
        self.layout(self.root.frame().size.width);
    }

    pub fn setLoading(self: *Contents, loading: bool) void {
        if (self.loading == loading) return;
        self.loading = loading;
        o.send(o.cls("CATransaction"), "begin", void, .{});
        defer o.send(o.cls("CATransaction"), "commit", void, .{});
        o.send(o.cls("CATransaction"), "setDisableActions:", void, .{true});
        self.updateAccessibilityValue();
        const previous_clip = CGPathRetain(o.send(self.icon_clip, "path", o.Id, .{}));
        defer CGPathRelease(previous_clip);
        const path = iconClipPath(loading);
        defer CGPathRelease(path);
        o.send(self.icon_clip, "removeAllAnimations", void, .{});
        o.send(self.icon_clip, "setPath:", void, .{path});
        o.send(self.icon, "setValue:forKeyPath:", void, .{ motion.number(if (loading) loading_scale else 1), o.string("transform.scale") });
        o.send(self.icon, "removeAnimationForKey:", void, .{o.string("origami.favicon-pop")});
        o.send(self.loading_ring, "setOpacity:", void, .{@as(f32, if (loading) 1 else 0)});
        o.send(self.loading_ring, "removeAllAnimations", void, .{});
        if (!motion.enabled()) return;
        if (loading) {
            const spin = o.send(o.cls("CABasicAnimation"), "animationWithKeyPath:", o.Id, .{o.string("transform.rotation.z")});
            o.send(spin, "setFromValue:", void, .{motion.number(0)});
            o.send(spin, "setToValue:", void, .{motion.number(std.math.pi * 2)});
            o.send(spin, "setDuration:", void, .{@as(f64, 0.9)});
            o.send(spin, "setRepeatCount:", void, .{std.math.inf(f32)});
            o.send(self.loading_ring, "addAnimation:forKey:", void, .{ spin, o.string("origami.loading-spin") });
        } else {
            // Keep the clearance mask and loading size until the stroke is gone.
            const fade = 0.06;
            motion.scalar(self.loading_ring, "opacity", "origami.loading-fade", 1, 0, fade, 0);
            _ = motion.basic(self.icon_clip, "path", "origami.favicon-unclip", previous_clip, path, 0.14, fade);
            motion.pop(self.icon, loading_scale, fade);
        }
    }
    pub fn update(self: *Contents, page_title: []const u8, image: o.Id, symbol: []const u8) void {
        const title = if (self.popup_notice) "Pop-up Window Blocked" else page_title;
        if (!std.mem.eql(u8, self.title.text(), title)) {
            self.title.setText(title);
            o.send(ui.native.id(self.root), "setAccessibilityLabel:", void, .{o.string(title)});
            o.send(ui.native.id(self.root), "setToolTip:", void, .{o.string(title)});
        }
        if (self.image != image) {
            self.setPicture(image, symbol);
            if (image != null and !self.loading and self.laid_out and motion.enabled() and o.send(self.icon, "animationForKey:", o.Id, .{o.string("origami.favicon-pop")}) == null) motion.pop(self.icon, loading_scale, 0);
        }
    }
};
