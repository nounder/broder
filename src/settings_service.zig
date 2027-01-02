//! Foundation parsing produces owned typed patches. Apply validates and commits
//! one SQL scope without Foundation, callbacks, UI work or nested transactions.
const std = @import("std");
const o = @import("objc.zig");
const j = @import("internal_json.zig");
const sql = @import("database.zig");
const model = @import("store.zig");
const policies = @import("policies.zig");
const appearance = @import("appearance.zig");
const app_links = @import("app_links.zig");
const agent = @import("agent.zig");
const Engine = @import("omnibox/engine.zig").Engine;
const Id = o.Id;
pub const Decision = policies.Decision;
pub const Kind = policies.Kind;
const max_entries = 1024;
const max_text = 4096;
const scalar_keys = 13 + std.meta.tags(SidebarControl).len + appearance.Key.count;
const site_maps = 3; // Zoom, permissions and app links.

pub const SidebarControl = enum { @"tabs.addressBar", @"tabs.navigationButtons", @"tabs.reloadButton" };
pub const SearchDefault = enum { engine, agent };
/// One agent and whether it can answer: a harness needs its executable installed.
pub const AgentStatus = struct { provider: agent.Provider, available: bool };
pub const Status = struct {
    private: bool,
    is_default: bool,
    default_pending: bool,
    default_error: Id,
    passkeys_available: bool,
    adblock_installed: bool,
    adblock_enabled: bool,
    high_refresh_rate: bool,
    /// The window's own tab layout, which a private session may inherit.
    vertical_tabs: bool = false,
    trails: bool = false,
    address_bar: bool = true,
    navigation_buttons: bool = true,
    reload_button: bool = true,
    sidebar_cut: bool = false,
    search_engine: Engine = .duckduckgo,
    search_agent: ?agent.Provider = null,
    search_default: SearchDefault = .engine,
    agents: []const AgentStatus = &.{},
    look: appearance.Look = .{},
    adblock_updating: bool,
    adblock_status: []const u8,
    adblock_summary: Id,
    download_directory: Id,
};

pub fn snapshot(db: sql.Database, status: Status) !Id {
    const result = j.object();
    const values = j.object();
    j.set(result, "values", values);
    j.set(values, "zoom.default", j.number(try model.zoom(db, null)));
    const zoom = j.object();
    const zoom_rows = try db.query("SELECT origin,level FROM site_zoom ORDER BY origin", &.{});
    defer zoom_rows.deinit();
    while (try zoom_rows.next()) j.set(zoom, zoom_rows.text(0), j.number(zoom_rows.real(1)));
    j.set(values, "zoom.sites", zoom);
    inline for (.{ Kind.location, Kind.microphone, Kind.camera }) |kind|
        j.set(values, "permissions." ++ @tagName(kind), o.string(@tagName(try policies.get(db, kind, null))));
    const sites = j.object();
    const rows = try db.query("SELECT permission_sites.origin,permission_overrides.kind,permission_overrides.decision FROM permission_sites LEFT JOIN permission_overrides USING(origin) ORDER BY origin,kind", &.{});
    defer rows.deinit();
    while (try rows.next()) {
        const origin = rows.text(0);
        const item = j.get(sites, origin) orelse blk: {
            const item = j.object();
            j.set(sites, origin, item);
            break :blk item.?;
        };
        if (!rows.isNull(1) and std.meta.stringToEnum(Kind, rows.text(1)) != null and std.meta.stringToEnum(Decision, rows.text(2)) != null)
            j.set(item, rows.text(1), o.string(rows.text(2)));
    }
    j.set(values, "permissions.sites", sites);
    const links = j.object();
    const link_rows = try db.query("SELECT origin,scheme,bundle_id FROM app_link_sites ORDER BY origin,scheme", &.{});
    defer link_rows.deinit();
    while (try link_rows.next()) {
        const origin = link_rows.text(0);
        const item = j.get(links, origin) orelse blk: {
            const item = j.object();
            j.set(links, origin, item);
            break :blk item.?;
        };
        const entry = j.object();
        const app = app_links.appName(link_rows.text(1), if (link_rows.isNull(2)) null else link_rows.text(2));
        j.set(entry, "app", app orelse o.string(""));
        j.set(entry, "default", j.boolean(link_rows.isNull(2)));
        j.set(item, link_rows.text(1), entry);
    }
    j.set(values, "links.sites", links);
    j.set(values, "adblock.enabled", j.boolean(status.adblock_enabled));
    j.set(values, "display.highRefreshRate", j.boolean(status.high_refresh_rate));
    j.set(values, "tabs.vertical", j.boolean(status.vertical_tabs));
    j.set(values, "tabs.trails", j.boolean(status.trails));
    j.set(values, "tabs.addressBar", j.boolean(status.address_bar));
    j.set(values, "tabs.navigationButtons", j.boolean(status.navigation_buttons));
    j.set(values, "tabs.reloadButton", j.boolean(status.reload_button));
    j.set(values, "tabs.sidebarCut", j.boolean(status.sidebar_cut));
    j.set(values, "search.engine", o.string(@tagName(status.search_engine)));
    j.set(values, "search.agent", if (status.search_agent) |provider| o.string(@tagName(provider)) else j.nullValue());
    j.set(values, "search.default", o.string(@tagName(status.search_default)));
    appearance.snapshot(values, status.look);
    const expanded = o.send(status.download_directory orelse o.string("~/Downloads"), "stringByExpandingTildeInPath", Id, .{});
    var resolved: [max_text + 1]u8 = undefined;
    const directory = resolveDirectory(o.text(expanded), &resolved) catch o.text(o.send(expanded, "stringByStandardizingPath", Id, .{}));
    j.set(values, "downloads.directory", o.string(directory));
    const state = j.object();
    j.set(result, "status", state);
    j.set(state, "private", j.boolean(status.private));
    const browser = j.object();
    j.set(browser, "isDefault", j.boolean(status.is_default));
    j.set(browser, "pending", j.boolean(status.default_pending));
    j.set(browser, "error", status.default_error orelse o.string(""));
    j.set(state, "defaultBrowser", browser);
    j.set(state, "passkeysAvailable", j.boolean(status.passkeys_available));
    const adblock = j.object();
    j.set(adblock, "installed", j.boolean(status.adblock_installed));
    j.set(adblock, "updating", j.boolean(status.adblock_updating));
    j.set(adblock, "status", o.string(status.adblock_status));
    j.set(adblock, "summary", status.adblock_summary orelse o.string(""));
    j.set(state, "adblock", adblock);
    const engines = j.array();
    for (std.meta.tags(Engine)) |engine| {
        const item = j.object();
        j.set(item, "id", o.string(@tagName(engine)));
        j.set(item, "name", o.string(engine.target().name));
        j.add(engines, item);
    }
    j.set(state, "engines", engines);
    const agents = j.array();
    for (status.agents) |entry| {
        const item = j.object();
        j.set(item, "id", o.string(@tagName(entry.provider)));
        j.set(item, "name", o.string(entry.provider.title()));
        j.set(item, "available", j.boolean(entry.available));
        j.add(agents, item);
    }
    j.set(state, "agents", agents);
    return result;
}

pub fn searchEngine(db: sql.Database) Engine {
    return std.meta.stringToEnum(Engine, o.text(db.setting("search.engine") catch return .duckduckgo)) orelse .duckduckgo;
}

pub fn searchAgent(db: sql.Database) ?agent.Provider {
    return std.meta.stringToEnum(agent.Provider, o.text(db.setting("search.agent") catch return null));
}

/// The saved preference is independent of agent availability in a given window.
pub fn searchDefault(db: sql.Database) SearchDefault {
    return std.meta.stringToEnum(SearchDefault, o.text(db.setting("search.default") catch return .engine)) orelse .engine;
}

pub fn Update(comptime T: type) type {
    return union(enum) { reset, set: T };
}
pub const PermissionValues = struct {
    location: ?Update(Decision) = null,
    microphone: ?Update(Decision) = null,
    camera: ?Update(Decision) = null,
};
pub const Mutation = union(enum) {
    zoom_default: Update(f64),
    zoom_site: struct { origin: []const u8, level: ?f64 },
    permission_default: struct { kind: Kind, value: Update(Decision) },
    permission_site: struct { origin: []const u8, values: ?PermissionValues },
    /// Removes one remembered scheme, or every scheme when null.
    link_site: struct { origin: []const u8, scheme: ?[]const u8 },
    adblock_enabled: Update(bool),
    /// Application-wide; WebKit reads it only when a web view is created.
    high_refresh_rate: Update(bool),
    /// Per profile, like the tab bar menu's Vertical Tabs and Trails.
    vertical_tabs: Update(bool),
    /// Trails show only in vertical tabs, so turning them on turns those on.
    trails: Update(bool),
    /// Visibility is remembered even while the corresponding controls are hidden.
    sidebar_control: struct { key: SidebarControl, value: Update(bool) },
    /// Application-wide, like the sidebar's width.
    sidebar_cut: Update(bool),
    search_engine: ?Engine,
    search_agent: ?agent.Provider,
    search_default: ?SearchDefault,
    /// Application-wide window chrome; null resets to the default.
    appearance: struct { key: appearance.Key, value: ?appearance.Text },
    /// Absolute resolved directory; persisted as a file URL by apply.
    download_directory: Update([]const u8),

    fn deinit(self: Mutation, allocator: std.mem.Allocator) void {
        switch (self) {
            .zoom_site => |site| allocator.free(site.origin),
            .permission_site => |site| allocator.free(site.origin),
            .link_site => |site| {
                allocator.free(site.origin);
                if (site.scheme) |scheme| allocator.free(scheme);
            },
            .download_directory => |value| switch (value) {
                .set => |path| allocator.free(path),
                .reset => {},
            },
            else => {},
        }
    }
};
pub const Patch = struct {
    allocator: std.mem.Allocator,
    operations: []const Mutation,
    /// Preserve explicitly supplied empty profile maps for scope validation.
    profile_scope: bool = false,
    pub fn deinit(self: *Patch) void {
        for (self.operations) |operation| operation.deinit(self.allocator);
        self.allocator.free(self.operations);
        self.operations = &.{};
    }
};
pub const Changes = struct {
    zoom: bool = false,
    camera: bool = false,
    microphone: bool = false,
    permissions: bool = false,
    location: bool = false,
    adblock: bool = false,
    display: bool = false,
    tabs: bool = false,
    sidebar_controls: std.EnumSet(SidebarControl) = .empty,
    search: bool = false,
    appearance: bool = false,
    downloads: bool = false,
    links: bool = false,

    fn permission(self: *Changes, kind: Kind) void {
        self.permissions = true;
        switch (kind) {
            .camera => self.camera = true,
            .microphone => self.microphone = true,
            .location => self.location = true,
        }
    }
};

fn keys(value: Id, maximum: usize) !Id {
    if (!j.is(value, "NSDictionary") or o.send(value, "count", usize, .{}) > maximum) return error.InvalidParameters;
    return o.send(value, "allKeys", Id, .{});
}
fn keyAt(list: Id, index: usize) ![]const u8 {
    return j.string(o.send(list, "objectAtIndex:", Id, .{index}));
}
fn validateZoom(level: f64) !void {
    if (!std.math.isFinite(level) or level < 0.5 or level > 3) return error.InvalidParameters;
}
fn parseZoom(value: Id) !Update(f64) {
    if (value == j.nullValue()) return .reset;
    const level = try j.numeric(value);
    try validateZoom(level);
    return .{ .set = level };
}
fn parseDecision(value: Id) !Update(Decision) {
    if (value == j.nullValue()) return .reset;
    return .{ .set = std.meta.stringToEnum(Decision, try j.string(value)) orelse return error.InvalidParameters };
}
fn validateText(text: []const u8) !void {
    if (text.len == 0 or text.len > max_text or std.mem.indexOfScalar(u8, text, 0) != null or !std.unicode.utf8ValidateSlice(text)) return error.InvalidParameters;
}

/// Foundation-free canonical origins: ASCII lowercase hosts, no userinfo/path,
/// no query/fragment and no default ports. IDNs must already be IDNA encoded.
fn validateOrigin(text: []const u8) !void {
    try validateText(text);
    const secure = std.mem.startsWith(u8, text, "https://");
    const prefix: usize = if (secure) 8 else if (std.mem.startsWith(u8, text, "http://")) 7 else return error.InvalidParameters;
    const authority = text[prefix..];
    if (authority.len == 0 or std.mem.indexOfAny(u8, authority, "/?#@\\%") != null) return error.InvalidParameters;
    const end = if (authority[0] == '[') (std.mem.indexOfScalar(u8, authority, ']') orelse return error.InvalidParameters) + 1 else std.mem.indexOfScalar(u8, authority, ':') orelse authority.len;
    const host = authority[0..end];
    if (host.len == 0) return error.InvalidParameters;
    if (host[0] == '[') {
        _ = std.Io.net.Ip6Address.parse(host[1 .. host.len - 1], 0) catch return error.InvalidParameters;
        for (host) |c| if (std.ascii.isUpper(c)) return error.InvalidParameters;
    } else {
        if (host.len > 253 or host[0] == '.' or std.mem.indexOf(u8, host, "..") != null) return error.InvalidParameters;
        for (host) |c| if (!std.ascii.isLower(c) and !std.ascii.isDigit(c) and c != '.' and c != '-' and c != '_') return error.InvalidParameters;
    }
    if (end != authority.len) {
        if (authority[end] != ':') return error.InvalidParameters;
        const digits = authority[end + 1 ..];
        if (digits.len == 0 or digits[0] == '0') return error.InvalidParameters;
        for (digits) |c| if (!std.ascii.isDigit(c)) return error.InvalidParameters;
        const port = std.fmt.parseInt(u16, digits, 10) catch return error.InvalidParameters;
        if (port == (if (secure) @as(u16, 443) else @as(u16, 80))) return error.InvalidParameters;
    }
}

extern "c" fn realpath([*:0]const u8, [*]u8) ?[*:0]u8;
extern "c" fn close(c_int) c_int;
fn resolveDirectory(path: []const u8, buffer: *[max_text + 1]u8) ![]const u8 {
    try validateText(path);
    if (path[0] != '/') return error.InvalidParameters;
    var terminated: [max_text + 1]u8 = undefined;
    @memcpy(terminated[0..path.len], path);
    terminated[path.len] = 0;
    const resolved = realpath(terminated[0..path.len :0], buffer) orelse return error.InvalidParameters;
    const fd = std.c.open(resolved, .{ .DIRECTORY = true, .CLOEXEC = true });
    if (fd < 0) return error.InvalidParameters;
    _ = close(fd);
    return std.mem.span(resolved);
}

/// Application-wide values are stored in the regular profile even from private windows.
fn globalKey(name: []const u8) bool {
    return std.mem.eql(u8, name, "adblock.enabled") or std.mem.eql(u8, name, "display.highRefreshRate") or std.mem.eql(u8, name, "tabs.sidebarCut") or
        std.mem.eql(u8, name, "search.engine") or std.mem.eql(u8, name, "search.agent") or std.mem.eql(u8, name, "search.default") or appearance.key(name) != null;
}

fn append(allocator: std.mem.Allocator, list: *std.ArrayList(Mutation), operation: Mutation) !void {
    errdefer operation.deinit(allocator);
    try list.append(allocator, operation);
}

/// Own every string and validate the whole object before mutation. Null means
/// reset; optional permission fields distinguish omitted keys from resets.
pub fn parsePatch(allocator: std.mem.Allocator, params: Id) !Patch {
    const fields = try keys(params, scalar_keys + site_maps);
    var list: std.ArrayList(Mutation) = .empty;
    var profile_scope = false;
    errdefer {
        for (list.items) |operation| operation.deinit(allocator);
        list.deinit(allocator);
    }
    for (0..o.send(fields, "count", usize, .{})) |i| {
        const name = try keyAt(fields, i);
        const value = j.get(params, name);
        if (!globalKey(name)) profile_scope = true;
        if (std.mem.eql(u8, name, "zoom.default")) {
            try append(allocator, &list, .{ .zoom_default = try parseZoom(value) });
        } else if (std.mem.eql(u8, name, "zoom.sites")) {
            const origins = try keys(value, max_entries);
            for (0..o.send(origins, "count", usize, .{})) |index| {
                const origin = try keyAt(origins, index);
                try validateOrigin(origin);
                const level = try parseZoom(j.get(value, origin));
                try append(allocator, &list, .{ .zoom_site = .{ .origin = try allocator.dupe(u8, origin), .level = switch (level) {
                    .reset => null,
                    .set => |n| n,
                } } });
            }
        } else if (std.mem.eql(u8, name, "permissions.sites")) {
            const origins = try keys(value, max_entries);
            for (0..o.send(origins, "count", usize, .{})) |index| {
                const origin = try keyAt(origins, index);
                try validateOrigin(origin);
                const entry = j.get(value, origin);
                var changes: ?PermissionValues = null;
                if (entry != j.nullValue()) {
                    const kinds = try keys(entry, 3);
                    changes = .{};
                    for (0..o.send(kinds, "count", usize, .{})) |k| {
                        const kind_name = try keyAt(kinds, k);
                        const kind = std.meta.stringToEnum(Kind, kind_name) orelse return error.InvalidParameters;
                        const decision = try parseDecision(j.get(entry, kind_name));
                        switch (kind) {
                            .location => changes.?.location = decision,
                            .microphone => changes.?.microphone = decision,
                            .camera => changes.?.camera = decision,
                        }
                    }
                }
                try append(allocator, &list, .{ .permission_site = .{ .origin = try allocator.dupe(u8, origin), .values = changes } });
            }
        } else if (std.mem.eql(u8, name, "links.sites")) {
            const origins = try keys(value, max_entries);
            var removals: usize = 0;
            for (0..o.send(origins, "count", usize, .{})) |index| {
                const origin = try keyAt(origins, index);
                try validateOrigin(origin);
                const entry = j.get(value, origin);
                if (entry == j.nullValue()) {
                    try append(allocator, &list, .{ .link_site = .{ .origin = try allocator.dupe(u8, origin), .scheme = null } });
                    removals += 1;
                    continue;
                }
                const schemes = try keys(entry, max_entries);
                for (0..o.send(schemes, "count", usize, .{})) |k| {
                    const scheme = try keyAt(schemes, k);
                    // Sites are allowed only from the prompt; settings can only remove them.
                    if (!app_links.validScheme(scheme) or j.get(entry, scheme) != j.nullValue()) return error.InvalidParameters;
                    const owned_origin = try allocator.dupe(u8, origin);
                    const owned_scheme = allocator.dupe(u8, scheme) catch |e| {
                        allocator.free(owned_origin);
                        return e;
                    };
                    try append(allocator, &list, .{ .link_site = .{ .origin = owned_origin, .scheme = owned_scheme } });
                    removals += 1;
                }
            }
            if (removals > max_entries) return error.InvalidParameters;
        } else if (std.mem.startsWith(u8, name, "permissions.")) {
            const kind = std.meta.stringToEnum(Kind, name["permissions.".len..]) orelse return error.InvalidParameters;
            try append(allocator, &list, .{ .permission_default = .{ .kind = kind, .value = try parseDecision(value) } });
        } else if (std.mem.eql(u8, name, "adblock.enabled")) {
            try append(allocator, &list, .{ .adblock_enabled = if (value == j.nullValue()) .reset else .{ .set = try j.boolValue(value) } });
        } else if (std.mem.eql(u8, name, "display.highRefreshRate")) {
            try append(allocator, &list, .{ .high_refresh_rate = if (value == j.nullValue()) .reset else .{ .set = try j.boolValue(value) } });
        } else if (std.mem.eql(u8, name, "tabs.vertical")) {
            try append(allocator, &list, .{ .vertical_tabs = if (value == j.nullValue()) .reset else .{ .set = try j.boolValue(value) } });
        } else if (std.mem.eql(u8, name, "tabs.trails")) {
            try append(allocator, &list, .{ .trails = if (value == j.nullValue()) .reset else .{ .set = try j.boolValue(value) } });
        } else if (std.meta.stringToEnum(SidebarControl, name)) |key| {
            try append(allocator, &list, .{ .sidebar_control = .{
                .key = key,
                .value = if (value == j.nullValue()) .reset else .{ .set = try j.boolValue(value) },
            } });
        } else if (std.mem.eql(u8, name, "tabs.sidebarCut")) {
            try append(allocator, &list, .{ .sidebar_cut = if (value == j.nullValue()) .reset else .{ .set = try j.boolValue(value) } });
        } else if (std.mem.eql(u8, name, "search.engine")) {
            try append(allocator, &list, .{ .search_engine = if (value == j.nullValue()) null else std.meta.stringToEnum(Engine, try j.string(value)) orelse return error.InvalidParameters });
        } else if (std.mem.eql(u8, name, "search.agent")) {
            try append(allocator, &list, .{ .search_agent = if (value == j.nullValue()) null else std.meta.stringToEnum(agent.Provider, try j.string(value)) orelse return error.InvalidParameters });
        } else if (std.mem.eql(u8, name, "search.default")) {
            try append(allocator, &list, .{ .search_default = if (value == j.nullValue()) null else std.meta.stringToEnum(SearchDefault, try j.string(value)) orelse return error.InvalidParameters });
        } else if (appearance.key(name)) |k| {
            try append(allocator, &list, .{ .appearance = .{ .key = k, .value = try appearance.parse(k, value) } });
        } else if (std.mem.eql(u8, name, "downloads.directory")) {
            var path: Update([]const u8) = .reset;
            if (value != j.nullValue()) {
                var buffer: [max_text + 1]u8 = undefined;
                path = .{ .set = try allocator.dupe(u8, try resolveDirectory(try j.string(value), &buffer)) };
            }
            try append(allocator, &list, .{ .download_directory = path });
        } else return error.InvalidParameters;
    }
    return .{ .allocator = allocator, .operations = try list.toOwnedSlice(allocator), .profile_scope = profile_scope };
}

fn sameTarget(first: Mutation, second: Mutation) bool {
    if (std.meta.activeTag(first) != std.meta.activeTag(second)) return false;
    return switch (first) {
        .zoom_site => |site| std.mem.eql(u8, site.origin, second.zoom_site.origin),
        .permission_site => |site| std.mem.eql(u8, site.origin, second.permission_site.origin),
        .link_site => |site| std.mem.eql(u8, site.origin, second.link_site.origin) and std.mem.eql(u8, site.scheme orelse "", second.link_site.scheme orelse ""),
        .permission_default => |permission| permission.kind == second.permission_default.kind,
        .sidebar_control => |control| control.key == second.sidebar_control.key,
        .appearance => |value| value.key == second.appearance.key,
        else => true,
    };
}

fn validatePatch(patch: Patch) !void {
    if (patch.operations.len > site_maps * max_entries + scalar_keys) return error.InvalidParameters;
    for (patch.operations, 0..) |operation, index|
        for (patch.operations[0..index]) |previous| {
            if (sameTarget(operation, previous)) return error.InvalidParameters;
        };
    for (patch.operations) |operation| switch (operation) {
        .zoom_default => |level| switch (level) {
            .set => |n| try validateZoom(n),
            .reset => {},
        },
        .zoom_site => |site| {
            try validateOrigin(site.origin);
            if (site.level) |n| try validateZoom(n);
        },
        .permission_site => |site| try validateOrigin(site.origin),
        .appearance => |value| if (value.value) |text| {
            if (!std.mem.eql(u8, (try appearance.canonical(value.key, text.slice())).slice(), text.slice())) return error.InvalidParameters;
        },
        .link_site => |site| {
            try validateOrigin(site.origin);
            if (site.scheme) |scheme| if (!app_links.validScheme(scheme)) return error.InvalidParameters;
        },
        .download_directory => |value| switch (value) {
            .reset => {},
            .set => |path| {
                var buffer: [max_text + 1]u8 = undefined;
                const resolved = try resolveDirectory(path, &buffer);
                if (!std.mem.eql(u8, resolved, path)) return error.InvalidParameters;
            },
        },
        else => {},
    };
}

fn fileURL(path: []const u8, buffer: *[3 * max_text + 8]u8) []const u8 {
    @memcpy(buffer[0..7], "file://");
    var used: usize = 7;
    const hex = "0123456789ABCDEF";
    for (path) |c| {
        if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "/-._~", c) != null) {
            buffer[used] = c;
            used += 1;
        } else {
            buffer[used] = '%';
            buffer[used + 1] = hex[c >> 4];
            buffer[used + 2] = hex[c & 15];
            used += 3;
        }
    }
    return buffer[0..used];
}

/// Validates native typed callers, then commits all operations in one database.
/// Global-only patches use global_db; private mixed-scope patches fail first.
/// Empty patches return all-false; touched categories become true after commit.
pub fn apply(db: sql.Database, global_db: sql.Database, patch: Patch) !Changes {
    try validatePatch(patch);
    var global = false;
    var profile = patch.profile_scope;
    var enabling = false;
    for (patch.operations) |operation| switch (operation) {
        .adblock_enabled => |value| {
            global = true;
            if (value == .set and value.set) enabling = true;
        },
        .high_refresh_rate, .sidebar_cut, .search_engine, .search_agent, .search_default, .appearance => global = true,
        else => profile = true,
    };
    if (global and profile and db.handle != global_db.handle) return error.MixedScopes;
    var changes: Changes = .{};
    if (patch.operations.len == 0) return changes;
    var trails_on = false;
    const target = if (global) global_db else db;
    try target.exec("BEGIN IMMEDIATE");
    errdefer target.exec("ROLLBACK") catch {};
    if (enabling and try target.scalar("SELECT count(*) FROM settings WHERE key='adblock.identifier' AND length(value)>0", &.{}) == 0) return error.NotAvailable;
    for (patch.operations) |operation| switch (operation) {
        .zoom_default => |value| {
            var buffer: [64]u8 = undefined;
            try target.setSetting("zoom.default", switch (value) {
                .reset => null,
                .set => |n| try std.fmt.bufPrint(&buffer, "{d}", .{n}),
            });
            changes.zoom = true;
        },
        .zoom_site => |site| {
            if (site.level) |level| try target.execute("INSERT INTO site_zoom(origin,level) VALUES (?,?) ON CONFLICT(origin) DO UPDATE SET level=excluded.level", &.{ .{ .text = site.origin }, .{ .real = level } }) else try target.execute("DELETE FROM site_zoom WHERE origin=?", &.{.{ .text = site.origin }});
            changes.zoom = true;
        },
        .permission_default => |permission| {
            var buffer: [64]u8 = undefined;
            try target.setSetting(try std.fmt.bufPrint(&buffer, "permission.{s}", .{@tagName(permission.kind)}), switch (permission.value) {
                .reset => null,
                .set => |decision| @tagName(decision),
            });
            changes.permission(permission.kind);
        },
        .permission_site => |site| {
            changes.permissions = true;
            if (site.values) |values| {
                try target.execute("INSERT OR IGNORE INTO permission_sites(origin) VALUES (?)", &.{.{ .text = site.origin }});
                inline for (.{ Kind.location, Kind.microphone, Kind.camera }) |kind| if (@field(values, @tagName(kind))) |value| {
                    switch (value) {
                        .reset => try target.execute("DELETE FROM permission_overrides WHERE origin=? AND kind=?", &.{ .{ .text = site.origin }, .{ .text = @tagName(kind) } }),
                        .set => |decision| try target.execute("INSERT INTO permission_overrides(origin,kind,decision) VALUES (?,?,?) ON CONFLICT(origin,kind) DO UPDATE SET decision=excluded.decision", &.{ .{ .text = site.origin }, .{ .text = @tagName(kind) }, .{ .text = @tagName(decision) } }),
                    }
                    changes.permission(kind);
                };
            } else {
                try target.execute("DELETE FROM permission_sites WHERE origin=?", &.{.{ .text = site.origin }});
                changes.camera = true;
                changes.microphone = true;
                changes.location = true;
            }
        },
        .link_site => |site| {
            try app_links.forget(target, site.origin, site.scheme);
            changes.links = true;
        },
        .adblock_enabled => |value| {
            try target.setSetting("adblock.enabled", if (value == .set and value.set) "1" else "0");
            changes.adblock = true;
        },
        .high_refresh_rate => |value| {
            try target.setSetting("display.highRefreshRate", if (value == .set and value.set) "1" else "0");
            changes.display = true;
        },
        .vertical_tabs => |value| {
            try target.setSetting("tabs.vertical", if (value == .set) if (value.set) "1" else "0" else null);
            changes.tabs = true;
        },
        .trails => |value| {
            try target.setSetting("tabs.trails", if (value == .set) if (value.set) "1" else "0" else null);
            trails_on = value == .set and value.set;
            changes.tabs = true;
        },
        .sidebar_control => |control| {
            try target.setSetting(@tagName(control.key), switch (control.value) {
                .reset => null,
                .set => |visible| if (visible) "1" else "0",
            });
            changes.sidebar_controls.insert(control.key);
        },
        .sidebar_cut => |value| {
            try target.setSetting("tabs.sidebarCut", if (value == .set and value.set) "1" else "0");
            changes.appearance = true;
        },
        .search_engine => |engine| {
            try target.setSetting("search.engine", if (engine) |chosen| @tagName(chosen) else null);
            changes.search = true;
        },
        .search_agent => |provider| {
            try target.setSetting("search.agent", if (provider) |chosen| @tagName(chosen) else null);
            changes.search = true;
        },
        .search_default => |preference| {
            try target.setSetting("search.default", if (preference) |chosen| @tagName(chosen) else null);
            changes.search = true;
        },
        .appearance => |value| {
            var buffer: [64]u8 = undefined;
            try target.setSetting(try std.fmt.bufPrint(&buffer, "appearance.{s}", .{@tagName(value.key)}), if (value.value) |text| text.slice() else null);
            changes.appearance = true;
        },
        .download_directory => |value| {
            var buffer: [3 * max_text + 8]u8 = undefined;
            try target.setSetting("downloads.directory", switch (value) {
                .reset => null,
                .set => |path| fileURL(path, &buffer),
            });
            changes.downloads = true;
        },
    };
    if (trails_on) try target.setSetting("tabs.vertical", "1");
    try target.exec("COMMIT");
    return changes;
}

fn testJSON(text: []const u8) !Id {
    const data = o.send(o.string(text), "dataUsingEncoding:", Id, .{@as(usize, 4)});
    var failure: Id = null;
    return o.send(o.cls("NSJSONSerialization"), "JSONObjectWithData:options:error:", Id, .{ data, @as(usize, 4), &failure }) orelse error.InvalidTestJSON;
}
fn testApply(db: sql.Database, global_db: sql.Database, text: []const u8) !Changes {
    var patch = try parsePatch(std.testing.allocator, try testJSON(text));
    defer patch.deinit();
    return apply(db, global_db, patch);
}
fn testStatus() Status {
    return .{
        .private = false,
        .is_default = false,
        .default_pending = false,
        .default_error = null,
        .passkeys_available = true,
        .adblock_installed = true,
        .adblock_enabled = false,
        .high_refresh_rate = false,
        .adblock_updating = false,
        .adblock_status = "",
        .adblock_summary = null,
        .download_directory = o.string("/tmp"),
    };
}
fn testZoom(db: sql.Database, expected: []const u8) !void {
    try std.testing.expectEqualStrings(expected, o.text(try db.setting("zoom.default")));
}

test "settings mutations reject unknown keys wrong types and malformed entire patches" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    try db.setSetting("zoom.default", "1.25");
    const cases = [_][]const u8{
        "null",                                                                                                "[]",                                                                                      "1",
        "{\"zoom.default\":2,\"unknown\":true}",                                                               "{\"zoom.default\":true}",                                                                 "{\"zoom.default\":\"2\"}",
        "{\"zoom.default\":0.49}",                                                                             "{\"zoom.default\":3.01}",                                                                 "{\"zoom.default\":2,\"zoom.sites\":null}",
        "{\"zoom.default\":2,\"permissions.sites\":null}",                                                     "{\"zoom.default\":2,\"zoom.sites\":{\"https://example.test\":true}}",                     "{\"zoom.default\":2,\"permissions.sites\":{\"https://example.test\":true}}",
        "{\"zoom.default\":2,\"permissions.sites\":{\"https://example.test\":{\"notifications\":\"allow\"}}}", "{\"zoom.default\":2,\"permissions.sites\":{\"https://example.test\":{\"camera\":true}}}", "{\"zoom.default\":2,\"permissions.camera\":\"yes\"}",
        "{\"zoom.default\":2,\"permissions.camera\":\"allow\\u0000ignored\"}",                                 "{\"zoom.default\":2,\"permissions.camera\":false}",                                       "{\"zoom.default\":2,\"adblock.enabled\":1}",
        "{\"zoom.default\":2,\"adblock.enabled\":\"false\"}",                                                  "{\"zoom.default\":2,\"display.highRefreshRate\":1}",                                      "{\"zoom.default\":2,\"downloads.directory\":\"\"}",
        "{\"zoom.default\":2,\"downloads.directory\":\"~/Downloads\"}",                                        "{\"zoom.default\":2,\"downloads.directory\":\"file:///tmp\"}",                            "{\"zoom.default\":2,\"downloads.directory\":\"https://example.test\"}",
        "{\"zoom.default\":2,\"downloads.directory\":\"/etc/hosts\"}",                                         "{\"zoom.default\":2,\"downloads.directory\":\"/tmp\\u0000ignored\"}",                     "{\"zoom.default\":2,\"downloads.directory\":\"/origami-nonexistent-directory-fixture/child\"}",
        "{\"zoom.default\":2,\"zoom.sites\":{\"https://example.test/path\":1}}",                               "{\"zoom.default\":2,\"zoom.sites\":{\"https://example.test\\u0000evil\":1}}",             "{\"zoom.default\":2,\"zoom.sites\":{\"HTTPS://example.test\":1}}",
        "{\"zoom.default\":2,\"zoom.sites\":{\"https://Example.test\":1}}",                                    "{\"zoom.default\":2,\"zoom.sites\":{\"https://example.test:443\":1}}",                    "{\"zoom.default\":2,\"zoom.sites\":{\"https://example.test:0443\":1}}",
        "{\"zoom.default\":2,\"zoom.sites\":{\"https://example.test:65536\":1}}",                              "{\"zoom.default\":2,\"zoom.sites\":{\"https://user@example.test\":1}}",                   "{\"zoom.default\":2,\"zoom.sites\":{\"origami://settings\":1}}",
        "{\"zoom.default\":2,\"zoom.sites\":{\"https://[::gg]\":1}}",                                          "{\"zoom.default\":2,\"search.agent\":\"google\"}",                                        "{\"zoom.default\":2,\"search.agent\":true}",
    };
    for (cases) |text| {
        errdefer std.debug.print("invalid settings patch accepted: {s}\n", .{text});
        try std.testing.expectError(error.InvalidParameters, testApply(db, db, text));
        try testZoom(db, "1.25");
        try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM site_zoom", &.{}));
        try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM permission_sites", &.{}));
    }
    for ([_]f64{ std.math.nan(f64), std.math.inf(f64), -std.math.inf(f64) }) |number| {
        const params = j.object();
        j.set(params, "zoom.default", j.number(number));
        try std.testing.expectError(error.InvalidParameters, parsePatch(std.testing.allocator, params));
    }
    const invalid_key = j.object();
    j.set(invalid_key, "zoom.default\x00suffix", j.number(2));
    try std.testing.expectError(error.InvalidParameters, parsePatch(std.testing.allocator, invalid_key));
}

test "settings mutations revalidate native typed values and reject duplicate targets" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    try db.setSetting("zoom.default", "1.25");
    const bad_operations = [_]Mutation{
        .{ .zoom_site = .{ .origin = "https://example.test/path", .level = 1 } },
        .{ .zoom_site = .{ .origin = "https://example.test", .level = 9 } },
        .{ .zoom_site = .{ .origin = "https://example.test", .level = std.math.nan(f64) } },
        .{ .permission_site = .{ .origin = "https://example.test\x00tail", .values = .{} } },
        .{ .download_directory = .{ .set = "/etc/hosts" } },
    };
    for (bad_operations) |operation| {
        const operations = [_]Mutation{ .{ .zoom_default = .{ .set = 2 } }, operation };
        const patch: Patch = .{ .allocator = std.testing.allocator, .operations = &operations };
        try std.testing.expectError(error.InvalidParameters, apply(db, db, patch));
        try testZoom(db, "1.25");
    }
    const targets = [_]Mutation{
        .{ .zoom_default = .{ .set = 2 } },
        .{ .zoom_site = .{ .origin = "https://example.test", .level = 1.5 } },
        .{ .permission_default = .{ .kind = .camera, .value = .{ .set = .block } } },
        .{ .permission_site = .{ .origin = "https://example.test", .values = .{} } },
        .{ .adblock_enabled = .{ .set = false } },
        .{ .high_refresh_rate = .{ .set = true } },
        .{ .sidebar_control = .{ .key = .@"tabs.addressBar", .value = .reset } },
        .{ .search_engine = .brave },
        .{ .search_agent = .codex },
        .{ .search_default = .agent },
        .{ .appearance = .{ .key = .frost, .value = null } },
        .{ .download_directory = .reset },
    };
    for (targets) |operation| {
        const operations = [_]Mutation{ operation, operation };
        try std.testing.expectError(error.InvalidParameters, apply(db, db, .{ .allocator = std.testing.allocator, .operations = &operations }));
    }
    for ([_]f64{ 0.49, 3.01, std.math.nan(f64), std.math.inf(f64) }) |level| {
        const operations = [_]Mutation{.{ .zoom_default = .{ .set = level } }};
        try std.testing.expectError(error.InvalidParameters, apply(db, db, .{ .allocator = std.testing.allocator, .operations = &operations }));
    }
    try testZoom(db, "1.25");
}

test "settings mutations merge maps reset fields and preserve omitted values and known sites" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    try db.setSetting("adblock.identifier", "installed-fixture");
    const initial = try testApply(db, db,
        \\{"zoom.default":1.25,"zoom.sites":{"https://a.test":1.5,"https://b.test":2},"permissions.camera":"block","permissions.location":"allow","permissions.microphone":"ask","permissions.sites":{"https://a.test":{"camera":"allow","microphone":"block"},"https://b.test":{}},"adblock.enabled":true,"display.highRefreshRate":true,"downloads.directory":"/tmp"}
    );
    try std.testing.expect(initial.zoom and initial.camera and initial.microphone and initial.location and initial.permissions and initial.adblock and initial.display and initial.downloads);
    try std.testing.expectEqualStrings("1", o.text(try db.setting("display.highRefreshRate")));
    try std.testing.expectEqual(Decision.allow, try policies.get(db, .camera, "https://a.test"));
    const before = try snapshot(db, testStatus());
    const before_values = j.get(before, "values");
    const known = j.get(j.get(before_values, "permissions.sites"), "https://b.test");
    try std.testing.expect(known != null);
    try std.testing.expectEqual(@as(usize, 0), o.send(known, "count", usize, .{}));
    try std.testing.expect(j.get(j.get(before, "status"), "private") != null);
    try std.testing.expect(j.get(before, "private") == null);

    _ = try testApply(db, db,
        \\{"zoom.default":null,"zoom.sites":{"https://a.test":null,"https://c.test":0.75},"permissions.camera":null,"permissions.sites":{"https://a.test":{"camera":null,"location":"allow"},"https://b.test":null,"https://c.test":{}},"adblock.enabled":null,"display.highRefreshRate":null,"downloads.directory":null}
    );
    try std.testing.expectEqualStrings("0", o.text(try db.setting("display.highRefreshRate")));
    try std.testing.expectEqual(@as(f64, 1), try model.zoom(db, null));
    try std.testing.expectEqual(Decision.ask, try policies.get(db, .camera, null));
    try std.testing.expectEqual(Decision.allow, try policies.get(db, .location, null));
    try std.testing.expectEqual(Decision.block, try policies.get(db, .microphone, "https://a.test"));
    try std.testing.expectEqualStrings("0", o.text(try db.setting("adblock.enabled")));
    try std.testing.expect(try db.setting("downloads.directory") == null);
    const after = try snapshot(db, testStatus());
    const values = j.get(after, "values");
    const zoom = j.get(values, "zoom.sites");
    try std.testing.expect(j.get(zoom, "https://a.test") == null);
    try std.testing.expectEqual(@as(f64, 2), try j.numeric(j.get(zoom, "https://b.test")));
    try std.testing.expectEqual(@as(f64, 0.75), try j.numeric(j.get(zoom, "https://c.test")));
    const sites = j.get(values, "permissions.sites");
    try std.testing.expect(j.get(sites, "https://b.test") == null);
    try std.testing.expect(j.get(sites, "https://c.test") != null);
    const a_site = j.get(sites, "https://a.test");
    try std.testing.expect(j.get(a_site, "camera") == null);
    try std.testing.expectEqualStrings("block", try j.string(j.get(a_site, "microphone")));
    try std.testing.expectEqualStrings("allow", try j.string(j.get(a_site, "location")));
    _ = try testApply(db, db, "{\"permissions.sites\":{\"https://a.test\":{\"location\":null,\"microphone\":null}}}");
    try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT count(*) FROM permission_sites WHERE origin='https://a.test'", &.{}));
    try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM permission_overrides WHERE origin='https://a.test'", &.{}));
    try std.testing.expectEqual(Changes{}, try testApply(db, db, "{}"));
    try std.testing.expectEqual(Changes{}, try testApply(db, db, "{\"zoom.sites\":{},\"permissions.sites\":{}}"));
}

test "cutting unused sidebar space is application-wide and off until chosen" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    var status = testStatus();
    try std.testing.expect(!try j.boolValue(j.get(j.get(try snapshot(regular, status), "values"), "tabs.sidebarCut")));
    status.sidebar_cut = true;
    try std.testing.expect(try j.boolValue(j.get(j.get(try snapshot(regular, status), "values"), "tabs.sidebarCut")));
    // A private window's choice is stored for every window, and redraws them.
    const on = try testApply(private, regular, "{\"tabs.sidebarCut\":true}");
    try std.testing.expect(on.appearance and !on.tabs);
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("tabs.sidebarCut")));
    try std.testing.expect(try private.setting("tabs.sidebarCut") == null);
    _ = try testApply(regular, regular, "{\"tabs.sidebarCut\":null}");
    try std.testing.expectEqualStrings("0", o.text(try regular.setting("tabs.sidebarCut")));
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"tabs.sidebarCut\":true,\"tabs.vertical\":true}"));
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"tabs.sidebarCut\":1}"));
}

test "settings mutations private patches route global values and reject mixed scopes before writes" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    try regular.setSetting("adblock.identifier", "installed-fixture");
    _ = try testApply(regular, regular, "{\"zoom.default\":1.25,\"adblock.enabled\":true}");
    _ = try testApply(private, regular, "{\"zoom.default\":1.5}");
    const changed = try testApply(private, regular, "{\"adblock.enabled\":false}");
    try std.testing.expect(changed.adblock and !changed.zoom);
    try std.testing.expectEqualStrings("0", o.text(try regular.setting("adblock.enabled")));
    try std.testing.expect(try private.setting("adblock.enabled") == null);
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"adblock.enabled\":true,\"zoom.default\":2}"));
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"adblock.enabled\":true,\"zoom.sites\":{}}"));
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"adblock.enabled\":null,\"permissions.sites\":{}}"));
    const display = try testApply(private, regular, "{\"display.highRefreshRate\":true,\"adblock.enabled\":false}");
    try std.testing.expect(display.display and display.adblock and !display.zoom);
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("display.highRefreshRate")));
    try std.testing.expect(try private.setting("display.highRefreshRate") == null);
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"display.highRefreshRate\":false,\"zoom.default\":2}"));
    try testZoom(regular, "1.25");
    try testZoom(private, "1.5");
    try std.testing.expectEqualStrings("0", o.text(try regular.setting("adblock.enabled")));
}

test "settings mutations rollback earlier profile and global writes on SQLite failure" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    try db.setSetting("adblock.identifier", "installed-fixture");
    try db.setSetting("adblock.enabled", "0");
    try db.setSetting("zoom.default", "1.25");
    try db.exec("CREATE TRIGGER settings_fixture_failure BEFORE INSERT ON permission_sites BEGIN SELECT RAISE(ABORT,'fixture write failure'); END");
    const operations = [_]Mutation{
        .{ .zoom_default = .{ .set = 2 } },
        .{ .adblock_enabled = .{ .set = true } },
        .{ .permission_site = .{ .origin = "https://example.test", .values = .{ .camera = .{ .set = .block } } } },
    };
    try std.testing.expectError(error.SQLite, apply(db, db, .{ .allocator = std.testing.allocator, .operations = &operations }));
    try testZoom(db, "1.25");
    try std.testing.expectEqualStrings("0", o.text(try db.setting("adblock.enabled")));
    try std.testing.expectEqual(@as(i64, 0), try db.scalar("SELECT count(*) FROM permission_sites", &.{}));
    // A failed patch must leave the connection ready for a new transaction.
    _ = try testApply(db, db, "{\"zoom.default\":1.75}");
    try testZoom(db, "1.75");
}

test "settings mutations require installed blocking rules only when enabling" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    try db.setSetting("zoom.default", "1.25");
    try std.testing.expectError(error.NotAvailable, testApply(db, db, "{\"zoom.default\":2,\"adblock.enabled\":true}"));
    try testZoom(db, "1.25");
    try std.testing.expect(try db.setting("adblock.enabled") == null);
    _ = try testApply(db, db, "{\"adblock.enabled\":false}");
    _ = try testApply(db, db, "{\"adblock.enabled\":null}");
    try db.setSetting("adblock.identifier", "");
    try std.testing.expectError(error.NotAvailable, testApply(db, db, "{\"adblock.enabled\":true}"));
    try db.setSetting("adblock.identifier", "fixture");
    _ = try testApply(db, db, "{\"adblock.enabled\":true}");
    try std.testing.expectEqualStrings("1", o.text(try db.setting("adblock.enabled")));
}

test "settings mutations own parsed strings and preserve file URL storage with resolved paths" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    var patch: Patch = undefined;
    {
        const inner = o.pool();
        defer o.release(inner);
        const params = j.object();
        const sites = j.object();
        j.set(sites, "https://example.test", j.number(1.125));
        j.set(params, "zoom.sites", sites);
        const path = o.send(o.cls("NSMutableString"), "stringWithString:", Id, .{o.string("/tmp")});
        j.set(params, "downloads.directory", path);
        patch = try parsePatch(std.testing.allocator, params);
        o.send(path, "setString:", void, .{o.string("/does-not-exist")});
        o.send(sites, "removeAllObjects", void, .{});
    }
    defer patch.deinit();
    const changed = try apply(db, db, patch);
    try std.testing.expect(changed.zoom and changed.downloads);
    const rows = try db.query("SELECT level FROM site_zoom WHERE origin='https://example.test'", &.{});
    defer rows.deinit();
    try std.testing.expect(try rows.next());
    try std.testing.expectEqual(@as(f64, 1.125), rows.real(0));
    var resolved: [max_text + 1]u8 = undefined;
    const expected = try resolveDirectory("/tmp", &resolved);
    const stored = try db.setting("downloads.directory");
    const url = @import("address.zig").url(o.text(stored));
    try std.testing.expectEqualStrings(expected, o.text(o.send(url, "path", Id, .{})));
    try std.testing.expect(o.send(url, "isFileURL", bool, .{}));
    const values = j.get(try snapshot(db, testStatus()), "values");
    try std.testing.expectEqualStrings(expected, try j.string(j.get(values, "downloads.directory")));

    var encoded: [3 * max_text + 8]u8 = undefined;
    const special = "/tmp/Café # 100% ? folder";
    const special_url = @import("address.zig").url(fileURL(special, &encoded));
    try std.testing.expectEqualStrings(special, o.text(o.send(special_url, "path", Id, .{})));
}

test "settings mutations canonical origins match existing address origins" {
    const pool = o.pool();
    defer o.release(pool);
    const address = @import("address.zig");
    const cases = [_][]const u8{
        "https://example.test",      "http://localhost",           "http://localhost:8080",
        "https://example.test:8443", "https://xn--bcher-kva.de",   "http://[::1]",
        "http://[::1]:8080",         "https://[2001:db8::1]:8443", "https://[0:0:0:0:0:0:0:1]",
        "http://127.0.0.1",          "https://example.test.",
    };
    for (cases) |origin| {
        try validateOrigin(origin);
        try std.testing.expectEqualStrings(origin, o.text(address.origin(address.url(origin))));
    }
}

test "settings mutations permission changes expose only affected capture categories" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    const location = try testApply(db, db, "{\"permissions.location\":\"block\"}");
    try std.testing.expect(location.permissions and location.location and !location.camera and !location.microphone);
    const camera = try testApply(db, db, "{\"permissions.sites\":{\"https://example.test\":{\"camera\":\"allow\"}}}");
    try std.testing.expect(camera.permissions and camera.camera and !camera.location and !camera.microphone);
    const microphone = try testApply(db, db, "{\"permissions.sites\":{\"https://example.test\":{\"microphone\":null}}}");
    try std.testing.expect(microphone.permissions and microphone.microphone and !microphone.location and !microphone.camera);
    const empty = try testApply(db, db, "{\"permissions.sites\":{\"https://empty.test\":{}}}");
    try std.testing.expect(empty.permissions and !empty.location and !empty.camera and !empty.microphone);
    const removed = try testApply(db, db, "{\"permissions.sites\":{\"https://example.test\":null}}");
    try std.testing.expect(removed.permissions and removed.location and removed.camera and removed.microphone);
}

test "settings mutations revalidate directory existence before any typed patch write" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    const manager = o.send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    const unique = o.send(o.send(o.cls("NSUUID"), "UUID", Id, .{}), "UUIDString", Id, .{});
    const path = o.send(o.string("/tmp/origami-settings-"), "stringByAppendingString:", Id, .{unique});
    var failure: Id = null;
    try std.testing.expect(o.send(manager, "createDirectoryAtPath:withIntermediateDirectories:attributes:error:", bool, .{ path, false, @as(Id, null), &failure }));
    defer _ = o.send(manager, "removeItemAtPath:error:", bool, .{ path, &failure });
    const params = j.object();
    j.set(params, "zoom.default", j.number(2));
    j.set(params, "downloads.directory", path);
    var patch = try parsePatch(std.testing.allocator, params);
    defer patch.deinit();
    try std.testing.expect(o.send(manager, "removeItemAtPath:error:", bool, .{ path, &failure }));
    try std.testing.expectError(error.InvalidParameters, apply(db, db, patch));
    try std.testing.expect(try db.setting("zoom.default") == null);
    try std.testing.expect(try db.setting("downloads.directory") == null);
}

test "settings mutations appearance patches are global canonical and validated" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    const changes = try testApply(private, regular,
        \\{"appearance.glass":"clear","appearance.frost":0.456,"appearance.tint":"#7B5CFF","appearance.tintSecondary":null,"appearance.framePadding":8,"appearance.frameCorners":"window","appearance.frameBorder":"gradient","display.highRefreshRate":false}
    );
    try std.testing.expect(changes.appearance and changes.display and !changes.zoom);
    try std.testing.expectEqualStrings("clear", o.text(try regular.setting("appearance.glass")));
    try std.testing.expectEqualStrings("0.46", o.text(try regular.setting("appearance.frost")));
    try std.testing.expectEqualStrings("#7b5cff", o.text(try regular.setting("appearance.tint")));
    try std.testing.expectEqualStrings("8", o.text(try regular.setting("appearance.framePadding")));
    try std.testing.expect(try private.setting("appearance.glass") == null);
    const look = appearance.load(regular);
    try std.testing.expectEqual(appearance.Border.gradient, look.frame_border);
    var status = testStatus();
    status.look = look;
    const values = j.get(try snapshot(regular, status), "values");
    try std.testing.expectEqualStrings("window", try j.string(j.get(values, "appearance.frameCorners")));
    try std.testing.expectEqualStrings("#7b5cff", try j.string(j.get(values, "appearance.tint")));
    try std.testing.expect(j.get(values, "appearance.tintSecondary") == j.nullValue());
    try std.testing.expectEqual(@as(f64, 0.46), try j.numeric(j.get(values, "appearance.frost")));
    try std.testing.expectEqual(@as(f64, 135), try j.numeric(j.get(values, "appearance.gradientAngle")));
    _ = try testApply(regular, regular, "{\"appearance.glass\":null,\"appearance.tint\":null}");
    try std.testing.expect(try regular.setting("appearance.glass") == null);
    try std.testing.expect(appearance.load(regular).tint == null);
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"appearance.frost\":1,\"zoom.default\":2}"));
    for ([_][]const u8{
        "{\"appearance.glass\":\"frosted\"}", "{\"appearance.frost\":1.5}",              "{\"appearance.frost\":\"0.5\"}",
        "{\"appearance.tint\":\"red\"}",      "{\"appearance.tint\":\"#12345\"}",        "{\"appearance.framePadding\":-1}",
        "{\"appearance.frameRadius\":40}",    "{\"appearance.frameBorder\":true}",       "{\"appearance.unknown\":1}",
        "{\"appearance.gradientAngle\":361}", "{\"appearance.frameCorners\":\"round\"}",
    }) |text| {
        errdefer std.debug.print("invalid appearance patch accepted: {s}\n", .{text});
        try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, text));
    }
    try std.testing.expectEqualStrings("0.46", o.text(try regular.setting("appearance.frost")));
    var two: appearance.Text = .{ .len = 1 };
    two.buffer[0] = '2';
    const forged = [_]Mutation{.{ .appearance = .{ .key = .frost, .value = two } }};
    try std.testing.expectError(error.InvalidParameters, apply(regular, regular, .{ .allocator = std.testing.allocator, .operations = &forged }));
}

test "settings mutations app icon persists across windows and resets to Classic" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    var status = testStatus();
    status.private = true;
    try std.testing.expectEqual(appearance.AppIcon.classic, appearance.load(regular).app_icon);
    for (std.enums.values(appearance.AppIcon)) |icon| {
        var buffer: [64]u8 = undefined;
        const patch = try std.fmt.bufPrint(&buffer, "{{\"appearance.appIcon\":\"{s}\"}}", .{@tagName(icon)});
        const changes = try testApply(private, regular, patch);
        try std.testing.expect(changes.appearance);
        status.look = appearance.load(regular);
        const values = j.get(try snapshot(private, status), "values");
        try std.testing.expectEqualStrings(@tagName(icon), try j.string(j.get(values, "appearance.appIcon")));
    }
    try std.testing.expect(try private.setting("appearance.appIcon") == null);
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"appearance.appIcon\":\"../koi\"}"));
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"appearance.appIcon\":1}"));
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"appearance.appIcon\":null,\"zoom.default\":2}"));
    try std.testing.expectEqual(status.look.app_icon, appearance.load(regular).app_icon);
    _ = try testApply(regular, regular, "{\"appearance.appIcon\":null}");
    try std.testing.expect(try regular.setting("appearance.appIcon") == null);
    try std.testing.expectEqual(appearance.AppIcon.classic, appearance.load(regular).app_icon);
}

test "settings mutations choose who answers searches application-wide" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    try std.testing.expect(searchAgent(regular) == null);
    const chosen = try testApply(private, regular, "{\"search.agent\":\"codex\"}");
    try std.testing.expect(chosen.search and !chosen.zoom and !chosen.display);
    try std.testing.expectEqual(agent.Provider.codex, searchAgent(regular).?);
    try std.testing.expect(try private.setting("search.agent") == null);
    var status = testStatus();
    status.search_agent = searchAgent(regular);
    status.agents = &.{.{ .provider = .codex, .available = true }};
    const snapshot_ = try snapshot(regular, status);
    try std.testing.expectEqualStrings("codex", try j.string(j.get(j.get(snapshot_, "values"), "search.agent")));
    const listed = o.send(j.get(j.get(snapshot_, "status"), "agents"), "firstObject", Id, .{});
    try std.testing.expectEqualStrings("codex", try j.string(j.get(listed, "id")));
    try std.testing.expectEqualStrings("Codex", try j.string(j.get(listed, "name")));
    try std.testing.expect(try j.boolValue(j.get(listed, "available")));
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"search.agent\":null,\"zoom.default\":2}"));
    try std.testing.expectEqual(Engine.duckduckgo, searchEngine(regular));
    _ = try testApply(private, regular, "{\"search.engine\":\"brave\"}");
    try std.testing.expectEqual(Engine.brave, searchEngine(regular));
    try std.testing.expectEqual(agent.Provider.codex, searchAgent(regular).?);
    try std.testing.expect(try private.setting("search.engine") == null);
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"search.engine\":\"codex\"}"));
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"search.agent\":\"brave\"}"));
    // A chat website is an agent and an engine under the same id.
    _ = try testApply(regular, regular, "{\"search.agent\":\"duckai\"}");
    try std.testing.expectEqual(agent.Provider.duckai, searchAgent(regular).?);
    try std.testing.expectEqualStrings("Duck.ai", searchAgent(regular).?.title());
    try std.testing.expect(searchAgent(regular).?.available());
    _ = try testApply(regular, regular, "{\"search.agent\":null}");
    try std.testing.expect(searchAgent(regular) == null);
    try std.testing.expectEqual(Engine.brave, searchEngine(regular));
    _ = try testApply(regular, regular, "{\"search.engine\":null}");
    try std.testing.expectEqual(Engine.duckduckgo, searchEngine(regular));
    // An unknown saved value, such as a harness removed in a later version, searches.
    try regular.setSetting("search.agent", "retired-agent");
    try std.testing.expect(searchAgent(regular) == null);
}

test "settings mutations remember the default search action across windows independently of providers" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    try std.testing.expectEqual(SearchDefault.engine, searchDefault(regular));
    const changes = try testApply(private, regular, "{\"search.default\":\"agent\"}");
    try std.testing.expect(changes.search);
    try std.testing.expect(try private.setting("search.default") == null);
    try std.testing.expect(searchAgent(regular) == null);
    var status = testStatus();
    status.private = true;
    status.search_default = searchDefault(regular);
    const values = j.get(try snapshot(private, status), "values");
    try std.testing.expectEqualStrings("agent", try j.string(j.get(values, "search.default")));

    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"search.default\":\"engine\",\"zoom.default\":2}"));
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"search.default\":\"codex\"}"));
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"search.default\":true}"));
    _ = try testApply(regular, regular, "{\"search.agent\":\"duckai\",\"search.engine\":\"brave\"}");
    try std.testing.expectEqual(SearchDefault.agent, searchDefault(regular));
    _ = try testApply(regular, regular, "{\"search.default\":\"engine\"}");
    try std.testing.expectEqual(SearchDefault.engine, searchDefault(regular));
    try std.testing.expectEqual(agent.Provider.duckai, searchAgent(regular).?);
    try std.testing.expectEqual(Engine.brave, searchEngine(regular));
    _ = try testApply(regular, regular, "{\"search.default\":null}");
    try std.testing.expect(try regular.setting("search.default") == null);
    try regular.setSetting("search.default", "retired");
    try std.testing.expectEqual(SearchDefault.engine, searchDefault(regular));
}

test "settings list sites allowed to open app links and only remove them" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    defer db.deinit();
    try app_links.remember(db, "https://a.test", "magnet", null);
    try app_links.remember(db, "https://a.test", "x-origami-fixture", "com.apple.TextEdit");
    try app_links.remember(db, "https://b.test", "magnet", "org.origami.missing-fixture");
    try app_links.remember(db, "https://c.test", "magnet", null);
    const links = j.get(j.get(try snapshot(db, testStatus()), "values"), "links.sites");
    const a_site = j.get(links, "https://a.test");
    try std.testing.expect(try j.boolValue(j.get(j.get(a_site, "magnet"), "default")));
    const chosen = j.get(a_site, "x-origami-fixture");
    try std.testing.expectEqualStrings("TextEdit", try j.string(j.get(chosen, "app")));
    try std.testing.expect(!try j.boolValue(j.get(chosen, "default")));
    try std.testing.expectEqualStrings("", try j.string(j.get(j.get(j.get(links, "https://b.test"), "magnet"), "app")));

    for ([_][]const u8{
        "{\"links.sites\":null}",                                        "{\"links.sites\":{\"https://a.test\":{\"magnet\":true}}}",
        "{\"links.sites\":{\"https://a.test\":{\"magnet\":\"allow\"}}}", "{\"links.sites\":{\"https://a.test\":{\"Magnet\":null}}}",
        "{\"links.sites\":{\"https://a.test\":{\"bad scheme\":null}}}",  "{\"links.sites\":{\"https://a.test/path\":null}}",
        "{\"links.sites\":{\"https://a.test\":\"magnet\"}}",
    }) |text| {
        try std.testing.expectError(error.InvalidParameters, testApply(db, db, text));
        try std.testing.expectEqual(@as(i64, 4), try db.scalar("SELECT count(*) FROM app_link_sites", &.{}));
    }
    try std.testing.expect((try testApply(db, db, "{\"links.sites\":{\"https://a.test\":{\"magnet\":null},\"https://b.test\":null}}")).links);
    try std.testing.expectEqual(@as(i64, 2), try db.scalar("SELECT count(*) FROM app_link_sites", &.{}));
    try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT count(*) FROM app_link_sites WHERE origin='https://a.test' AND scheme='x-origami-fixture'", &.{}));
    try std.testing.expectEqual(Changes{}, try testApply(db, db, "{\"links.sites\":{}}"));
}

test "settings switch vertical tabs and trails per profile, and trails turn on vertical tabs" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    var status = testStatus();
    status.vertical_tabs = true;
    const values = j.get(try snapshot(regular, status), "values");
    try std.testing.expect(try j.boolValue(j.get(values, "tabs.vertical")));
    try std.testing.expect(!try j.boolValue(j.get(values, "tabs.trails")));
    const on = try testApply(regular, regular, "{\"tabs.trails\":true}");
    try std.testing.expect(on.tabs and !on.display);
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("tabs.trails")));
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("tabs.vertical")));
    // Turning trails on wins over turning vertical tabs off in the same patch.
    _ = try testApply(regular, regular, "{\"tabs.vertical\":false,\"tabs.trails\":true}");
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("tabs.vertical")));
    _ = try testApply(regular, regular, "{\"tabs.vertical\":false}");
    try std.testing.expectEqualStrings("0", o.text(try regular.setting("tabs.vertical")));
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("tabs.trails")));
    _ = try testApply(regular, regular, "{\"tabs.trails\":null}");
    try std.testing.expect(try regular.setting("tabs.trails") == null);
    // A private window keeps its own choice, so it may mix with application-wide values only from the regular profile.
    _ = try testApply(private, regular, "{\"tabs.vertical\":true}");
    try std.testing.expectEqualStrings("1", o.text(try private.setting("tabs.vertical")));
    try std.testing.expectEqualStrings("0", o.text(try regular.setting("tabs.vertical")));
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"tabs.trails\":true,\"adblock.enabled\":false}"));
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"tabs.trails\":1}"));
}

test "settings mutations remember sidebar controls per profile without changing orientation" {
    const pool = o.pool();
    defer o.release(pool);
    const regular = try sql.Database.openEphemeral();
    defer regular.deinit();
    const private = try sql.Database.openEphemeral();
    defer private.deinit();
    const values = j.get(try snapshot(regular, testStatus()), "values");
    for (std.meta.tags(SidebarControl)) |key| try std.testing.expect(try j.boolValue(j.get(values, @tagName(key))));
    const changes = try testApply(regular, regular,
        \\{"tabs.addressBar":false,"tabs.navigationButtons":false,"tabs.reloadButton":true}
    );
    try std.testing.expectEqual(@as(usize, 3), changes.sidebar_controls.count());
    try std.testing.expect(!changes.tabs and !changes.appearance);
    try std.testing.expectEqualStrings("0", o.text(try regular.setting("tabs.addressBar")));
    try std.testing.expectEqualStrings("0", o.text(try regular.setting("tabs.navigationButtons")));
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("tabs.reloadButton")));
    try std.testing.expect(try regular.setting("tabs.vertical") == null);
    _ = try testApply(private, regular, "{\"tabs.reloadButton\":false}");
    try std.testing.expectEqualStrings("0", o.text(try private.setting("tabs.reloadButton")));
    try std.testing.expectEqualStrings("1", o.text(try regular.setting("tabs.reloadButton")));
    _ = try testApply(private, regular, "{\"tabs.reloadButton\":null}");
    try std.testing.expect(try private.setting("tabs.reloadButton") == null);
    try std.testing.expectError(error.MixedScopes, testApply(private, regular, "{\"tabs.addressBar\":true,\"tabs.sidebarCut\":true}"));
    try std.testing.expectError(error.InvalidParameters, testApply(regular, regular, "{\"tabs.navigationButtons\":1}"));
}
