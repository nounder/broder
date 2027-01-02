//! Agent search: a local agent answers searches in place of a search engine.
//!
//!   palette ──ask()──────────────┐
//!                                ▼
//!   agent tab ──HTTP──▶ agent_http ──messages──▶ realm ──stdio──▶ harness child
//!              loopback  (std.http)             (hidden WebKit     (codex app-server)
//!                                                page, JavaScript)
//!
//! The realm (res/agent/server) owns the agents, prompts and streaming.
//! Conversations are saved by the agent itself, not here: a chat's address
//! names its thread there, and reopens it after a restart.
//! It has no network and no file access: it can only post messages here. This
//! file is that bridge. It serializes HTTP requests into the realm and the
//! realm's responses back out, and it starts harness processes — from the
//! table below, never from a path or arguments the realm supplies.
//!
//! Everything except the two `Handler` callbacks runs on the main thread.
const std = @import("std");
const o = @import("objc.zig");
const j = @import("internal_json.zig");
const sql = @import("database.zig");
const http = @import("agent_http.zig");
const assets = @import("agent_assets");
const engines = @import("omnibox/engine.zig");
const Id = o.Id;
const send = o.send;
const str = o.string;
const alloc = std.heap.c_allocator;

extern "c" fn getenv([*:0]const u8) ?[*:0]const u8;
extern "c" fn dispatch_async_f(queue: *anyopaque, context: ?*anyopaque, work: *const fn (?*anyopaque) callconv(.c) void) void;
extern "c" var _dispatch_main_q: anyopaque;
extern "c" fn origami_agent_realm_create(Id, *const fn (Id) callconv(.c) Id, *const fn (Id) callconv(.c) void, bool) Id;
extern "c" fn origami_agent_realm_send(Id, Id) void;
extern "c" fn origami_agent_realm_destroy(Id) void;
extern "c" fn origami_agent_process_spawn(c_long, Id, Id, Id, Id, *const fn (c_long, c_int, Id, c_long) callconv(.c) void) Id;
extern "c" fn origami_agent_process_write(c_long, Id) void;
extern "c" fn origami_agent_process_kill(c_long) void;
extern "c" fn origami_agent_processes_stop() void;
extern "c" fn origami_agent_process_count() c_ulong;

/// The agents Origami can launch. The realm names one of these; what runs is
/// decided here alone.
pub const Harness = enum {
    codex,

    pub const all = std.meta.tags(Harness);
    pub fn title(self: Harness) []const u8 {
        return switch (self) {
            .codex => "Codex",
        };
    }
    fn executable(self: Harness) []const u8 {
        return switch (self) {
            .codex => "codex",
        };
    }
    fn arguments(self: Harness) []const []const u8 {
        return switch (self) {
            .codex => &.{"app-server"},
        };
    }
    /// Environment variable naming the executable, ahead of any search.
    fn override(self: Harness) [*:0]const u8 {
        return switch (self) {
            .codex => "ORIGAMI_CODEX_PATH",
        };
    }
};

/// What the Agent setting can name: a harness Origami launches, or a chat
/// website that takes the question in its address and needs nothing installed.
pub const Provider = enum {
    codex,
    duckai,

    pub const all = std.meta.tags(Provider);
    pub fn harness(self: Provider) ?Harness {
        return switch (self) {
            .codex => .codex,
            .duckai => null,
        };
    }
    pub fn site(self: Provider) ?engines.Target {
        return switch (self) {
            .codex => null,
            .duckai => engines.Engine.duckai.target(),
        };
    }
    pub fn title(self: Provider) []const u8 {
        return if (self.harness()) |launched| launched.title() else self.site().?.name;
    }
    pub fn available(self: Provider) bool {
        return if (self.harness()) |launched| installed(launched) else true;
    }
};

// An app opened from Finder has a bare PATH, so common install locations are
// searched too, and handed on to the harness for the tools it runs.
const install_directories = [_][]const u8{ "~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "~/.npm-global/bin", "~/.bun/bin", "~/.volta/bin", "~/.nix-profile/bin", "/run/current-system/sw/bin" };

const Located = struct { path: Id = null, checked: f64 = -std.math.inf(f64) };
var located: [Harness.all.len]Located = @splat(.{});

fn uptime() f64 {
    return send(send(o.cls("NSProcessInfo"), "processInfo", Id, .{}), "systemUptime", f64, .{});
}
fn runnable(path: Id) bool {
    const manager = send(o.cls("NSFileManager"), "defaultManager", Id, .{});
    var directory = false;
    return send(manager, "fileExistsAtPath:isDirectory:", bool, .{ path, &directory }) and !directory and send(manager, "isExecutableFileAtPath:", bool, .{path});
}
fn inDirectory(directory: []const u8, name: []const u8) Id {
    if (directory.len == 0) return null;
    const expanded = send(str(directory), "stringByExpandingTildeInPath", Id, .{});
    const path = send(expanded, "stringByAppendingPathComponent:", Id, .{str(name)});
    return if (runnable(path)) path else null;
}
fn search(harness: Harness) Id {
    if (getenv("PATH")) |path| {
        var directories = std.mem.splitScalar(u8, std.mem.span(path), ':');
        while (directories.next()) |directory| if (inDirectory(directory, harness.executable())) |found| return found;
    }
    for (install_directories) |directory| if (inDirectory(directory, harness.executable())) |found| return found;
    return null;
}
/// Path of the harness executable, or null when it is not installed. An
/// override names the only candidate and is never cached; a search is repeated
/// every couple of seconds, so installing a harness needs no restart.
pub fn locate(harness: Harness) Id {
    if (getenv(harness.override())) |path| {
        const chosen = str(std.mem.span(path));
        return if (runnable(chosen)) chosen else null;
    }
    const entry = &located[@backingInt(harness)];
    const now = uptime();
    if (now - entry.checked < 2) return entry.path;
    const found = o.retain(search(harness));
    o.release(entry.path);
    entry.* = .{ .path = found, .checked = now };
    return found;
}

const State = struct {
    server: *http.Server,
    realm: Id,
    workspace: Id,
    origin: Id,
    /// Requests the realm has yet to finish answering.
    exchanges: std.AutoHashMapUnmanaged(u64, *http.Exchange) = .empty,
    /// When each harness was last told that a question is about to be asked.
    warmed: [Harness.all.len]f64 = @splat(-std.math.inf(f64)),
};
var state: ?State = null;
// Exchanges can outlive a stopped server, so their Io lives for the process.
var threaded: std.Io.Threaded = undefined;
var threaded_ready = false;

/// Starts the server and the realm, once. A failure leaves agent search
/// unavailable and searches on the search engine.
pub fn start(db: sql.Database, profile: Id) void {
    if (state != null) return;
    run(db, profile) catch |err| std.debug.print("Origami agent: {s}\n", .{@errorName(err)});
}
fn run(db: sql.Database, profile: Id) !void {
    if (!threaded_ready) {
        threaded = .init(alloc, .{ .concurrent_limit = .limited(http.connections) });
        threaded_ready = true;
    }
    // Agents work in an empty directory of their own, never in the user's files.
    const workspace = send(profile, "stringByAppendingPathComponent:", Id, .{str("Agent/workspace")});
    const permissions = send(o.cls("NSNumber"), "numberWithUnsignedLongLong:", Id, .{@as(u64, 0o700)});
    const attributes = send(o.cls("NSDictionary"), "dictionaryWithObject:forKey:", Id, .{ permissions, str("NSFilePosixPermissions") });
    var failure: Id = null;
    if (!send(send(o.cls("NSFileManager"), "defaultManager", Id, .{}), "createDirectoryAtPath:withIntermediateDirectories:attributes:error:", bool, .{ workspace, true, attributes, &failure })) return error.AgentWorkspace;

    const saved = std.fmt.parseInt(u16, o.text(try db.setting("agent.port")), 10) catch 0;
    const server = try http.Server.start(alloc, threaded.io(), saved, .{ .asset = pageAsset, .request = requested, .aborted = aborted });
    errdefer server.stop();
    if (server.port != saved) {
        var buffer: [8]u8 = undefined;
        try db.setSetting("agent.port", try std.fmt.bufPrint(&buffer, "{d}", .{server.port}));
    }
    const origin = str(server.originText());
    const bundle = send(o.cls("NSBundle"), "mainBundle", Id, .{});
    const version = send(bundle, "objectForInfoDictionaryKey:", Id, .{str("CFBundleShortVersionString")});
    const config = j.object();
    j.set(config, "origin", origin);
    j.set(config, "workspace", workspace);
    j.set(config, "version", if (version != null) version else str("0.0.0"));
    // How long an unused agent process is kept, in seconds, when the default does not suit.
    if (getenv("ORIGAMI_AGENT_IDLE")) |text| {
        const seconds = std.fmt.parseFloat(f64, std.mem.span(text)) catch 0;
        if (seconds > 0 and seconds <= 86400) j.set(config, "idle", j.number(seconds * 1000));
    }
    const realm = origami_agent_realm_create(config, realmAsset, receive, getenv("ORIGAMI_AGENT_DEBUG") != null) orelse return error.AgentRealmUnavailable;
    state = .{ .server = server, .realm = realm, .workspace = o.retain(workspace), .origin = o.retain(origin) };
}
pub fn stop() void {
    var s = state orelse return;
    state = null;
    origami_agent_processes_stop();
    origami_agent_realm_destroy(s.realm);
    s.server.stop();
    var exchanges = s.exchanges.valueIterator();
    while (exchanges.next()) |exchange| exchange.*.end();
    s.exchanges.deinit(alloc);
    o.release(s.workspace);
    o.release(s.origin);
    for (&located) |*entry| {
        o.release(entry.path);
        entry.* = .{};
    }
}

pub fn installed(harness: Harness) bool {
    return locate(harness) != null;
}
pub fn ready(harness: Harness) bool {
    return state != null and installed(harness);
}
/// One agent process runs per harness in use, and none once it has been idle.
pub fn processes() usize {
    return origami_agent_process_count();
}
/// A question for `harness` is about to be asked: its process is started, or
/// kept, and a thread is prepared, so the answer begins without delay. Cheap to
/// repeat for every keystroke; the realm hears of it every few seconds at most.
pub fn warm(harness: Harness) void {
    const s = if (state) |*running| running else return;
    const last = &s.warmed[@backingInt(harness)];
    const now = uptime();
    if (now - last.* < 5) return;
    last.* = now;
    const message = j.object();
    j.set(message, "type", str("warm"));
    j.set(message, "harness", str(@tagName(harness)));
    origami_agent_realm_send(s.realm, message);
}
/// Starts a chat that asks `prompt`, and returns the address a tab loads to
/// follow it. The address is the only handle to the chat and cannot be guessed;
/// the page replaces it with the address of the saved conversation.
pub fn ask(harness: Harness, prompt: []const u8) Id {
    const s = if (state) |*running| running else return null;
    const text = str(prompt) orelse return null;
    const id = send(send(send(o.cls("NSUUID"), "UUID", Id, .{}), "UUIDString", Id, .{}), "lowercaseString", Id, .{});
    const message = j.object();
    j.set(message, "type", str("chat.open"));
    j.set(message, "id", id);
    j.set(message, "harness", str(@tagName(harness)));
    j.set(message, "prompt", text);
    origami_agent_realm_send(s.realm, message);
    var path: [64]u8 = undefined;
    const prefix = std.fmt.bufPrint(&path, "/{s}/threads/", .{@tagName(harness)}) catch return null;
    const address = send(send(s.origin, "stringByAppendingString:", Id, .{str(prefix)}), "stringByAppendingString:", Id, .{id});
    return send(o.cls("NSURL"), "URLWithString:", Id, .{address});
}
/// A tab stopped showing `address`: it closed (`next` is empty) or went to
/// `next`. The realm ends a chat a moment later, stopping its answer and
/// releasing its thread, unless a tab asks for it again or `next` names the
/// same chat, as when the page renames itself to its thread. The saved
/// conversation is kept, and the address reopens it.
pub fn left(address: []const u8, next: []const u8) void {
    const s = if (state) |*running| running else return;
    const id = chatId(s, address) orelse return;
    const message = j.object();
    j.set(message, "type", str("chat.close"));
    j.set(message, "id", str(id));
    if (chatId(s, next)) |shown| j.set(message, "next", str(shown));
    origami_agent_realm_send(s.realm, message);
}
/// The chat `address` names, if it is a chat page of this server.
fn chatId(s: *const State, address: []const u8) ?[]const u8 {
    const origin = o.text(s.origin);
    if (!std.mem.startsWith(u8, address, origin)) return null;
    const path = address[origin.len..];
    if (!chatAddress(path)) return null;
    return path[std.mem.lastIndexOfScalar(u8, path, '/').? + 1 ..];
}
/// Whether `url` is one of this server's pages.
pub fn owns(url: Id) bool {
    const s = state orelse return false;
    const prefix = send(s.origin, "stringByAppendingString:", Id, .{str("/")});
    return url != null and send(send(url, "absoluteString", Id, .{}), "hasPrefix:", bool, .{prefix});
}

fn contentType(name: []const u8) []const u8 {
    inline for (.{ .{ ".html", "text/html; charset=utf-8" }, .{ ".css", "text/css; charset=utf-8" }, .{ ".svg", "image/svg+xml" } }) |entry| {
        if (std.mem.endsWith(u8, name, entry[0])) return entry[1];
    }
    return "text/javascript; charset=utf-8";
}
fn chatPath(id: []const u8) bool {
    if (id.len < 16 or id.len > 64) return false;
    for (id) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return false;
    return true;
}
/// Whether `path` is `/<harness>/threads/<chat>`, the address of a chat.
fn chatAddress(path: []const u8) bool {
    inline for (Harness.all) |harness| {
        const prefix = "/" ++ @tagName(harness) ++ "/threads/";
        if (std.mem.startsWith(u8, path, prefix) and chatPath(path[prefix.len..])) return true;
    }
    return false;
}
/// The chat page: `/<harness>/threads/<chat>` is the document, `/ui/…` its
/// files. Called on connection threads; touches only embedded data.
fn pageAsset(path: []const u8) ?http.Asset {
    const name = if (chatAddress(path))
        "index.html"
    else if (std.mem.startsWith(u8, path, "/ui/") and !std.mem.eql(u8, path, "/ui/index.html"))
        path[4..]
    else
        return null;
    for (assets.ui) |file| if (std.mem.eql(u8, file.name, name)) return .{ .content_type = contentType(name), .body = file.body };
    return null;
}
fn realmAsset(key: Id) callconv(.c) Id {
    const name = o.text(key);
    for (assets.server) |file| if (std.mem.eql(u8, file.name, name)) return send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ file.body.ptr, file.body.len });
    return null;
}

fn requested(_: ?*anyopaque, exchange: *http.Exchange) void {
    dispatch_async_f(&_dispatch_main_q, exchange, requestedOnMain);
}
fn aborted(_: ?*anyopaque, id: u64) void {
    // Only the id crosses: the exchange may already be finished and freed.
    dispatch_async_f(&_dispatch_main_q, @ptrFromInt(id), abortedOnMain);
}
fn reject(exchange: *http.Exchange, status: u16) void {
    exchange.respond(status, "text/plain; charset=utf-8");
    exchange.end();
}
fn requestedOnMain(context: ?*anyopaque) callconv(.c) void {
    const exchange: *http.Exchange = @ptrCast(@alignCast(context.?));
    const s = if (state) |*running| running else return reject(exchange, 503);
    if (exchange.abandonedByClient()) return exchange.end();
    const pool = o.pool();
    defer o.release(pool);
    const message = j.object();
    j.set(message, "type", str("http.request"));
    j.set(message, "id", j.number(@floatFromInt(exchange.id)));
    j.set(message, "method", str(exchange.method));
    j.set(message, "url", str(exchange.target) orelse return reject(exchange, 400));
    const headers = j.object();
    for (exchange.headers) |header| {
        var name: [64]u8 = undefined;
        if (header.name.len == 0 or header.name.len > name.len) continue;
        const value = str(header.value) orelse continue;
        // std.http passes any bytes through as a name; one that is not text names nothing.
        const key = str(std.ascii.lowerString(&name, header.name)) orelse continue;
        send(headers, "setObject:forKey:", void, .{ value, key });
    }
    j.set(message, "headers", headers);
    if (exchange.body.len > 0) j.set(message, "body", str(exchange.body) orelse return reject(exchange, 400));
    s.exchanges.put(alloc, exchange.id, exchange) catch return reject(exchange, 503);
    origami_agent_realm_send(s.realm, message);
}
fn abortedOnMain(context: ?*anyopaque) callconv(.c) void {
    const s = if (state) |*running| running else return;
    const id: u64 = @intFromPtr(context);
    const entry = s.exchanges.fetchRemove(id) orelse return;
    const message = j.object();
    j.set(message, "type", str("http.abort"));
    j.set(message, "id", j.number(@floatFromInt(id)));
    origami_agent_realm_send(s.realm, message);
    entry.value.end();
}

fn integer(message: Id, key: []const u8) ?u64 {
    const number = j.numeric(j.get(message, key)) catch return null;
    if (number < 1 or number > 9007199254740991 or @floor(number) != number) return null;
    return @intFromFloat(number);
}
/// A message from the realm. Unknown or malformed ones are ignored.
fn receive(message: Id) callconv(.c) void {
    const s = if (state) |*running| running else return;
    const op = j.string(j.get(message, "op")) catch return;
    if (std.mem.eql(u8, op, "http.head")) {
        const exchange = s.exchanges.get(integer(message, "id") orelse return) orelse return;
        const status = integer(message, "status") orelse 502;
        exchange.respond(if (status <= 599) @intCast(status) else 502, j.string(j.get(j.get(message, "headers"), "content-type")) catch "");
    } else if (std.mem.eql(u8, op, "http.body")) {
        const exchange = s.exchanges.get(integer(message, "id") orelse return) orelse return;
        exchange.write(j.string(j.get(message, "data")) catch return);
    } else if (std.mem.eql(u8, op, "http.end")) {
        if (s.exchanges.fetchRemove(integer(message, "id") orelse return)) |entry| entry.value.end();
    } else if (std.mem.eql(u8, op, "process.spawn")) {
        const process = integer(message, "process") orelse return;
        spawn(s, @intCast(process), j.string(j.get(message, "harness")) catch "");
    } else if (std.mem.eql(u8, op, "process.write")) {
        const data = j.get(message, "data");
        if (j.is(data, "NSString")) origami_agent_process_write(@intCast(integer(message, "process") orelse return), data);
    } else if (std.mem.eql(u8, op, "process.kill")) {
        origami_agent_process_kill(@intCast(integer(message, "process") orelse return));
    } else if (std.mem.eql(u8, op, "log")) {
        const level = j.string(j.get(message, "level")) catch "info";
        if (!std.mem.eql(u8, level, "debug") or getenv("ORIGAMI_AGENT_DEBUG") != null)
            std.debug.print("Origami agent [{s}]: {s}\n", .{ level, j.string(j.get(message, "message")) catch "" });
    } else if (std.mem.eql(u8, op, "reset")) {
        // The realm crashed and restarts empty: its children and answers are void.
        origami_agent_processes_stop();
        var exchanges = s.exchanges.valueIterator();
        while (exchanges.next()) |exchange| exchange.*.end();
        s.exchanges.clearRetainingCapacity();
    }
}

fn spawn(s: *State, process: c_long, name: []const u8) void {
    const harness = std.meta.stringToEnum(Harness, name) orelse return processEvent(process, 2, str("Unknown agent."), -1);
    const path = locate(harness) orelse {
        var buffer: [96]u8 = undefined;
        return processEvent(process, 2, str(std.fmt.bufPrint(&buffer, "{s} is not installed.", .{harness.title()}) catch "The agent is not installed."), -1);
    };
    const arguments = send(o.cls("NSMutableArray"), "array", Id, .{});
    for (harness.arguments()) |argument| send(arguments, "addObject:", void, .{str(argument)});
    const environment = send(o.cls("NSMutableDictionary"), "dictionaryWithDictionary:", Id, .{send(send(o.cls("NSProcessInfo"), "processInfo", Id, .{}), "environment", Id, .{})});
    const search_path = send(o.cls("NSMutableArray"), "arrayWithObject:", Id, .{send(path, "stringByDeletingLastPathComponent", Id, .{})});
    const inherited = send(environment, "objectForKey:", Id, .{str("PATH")});
    if (inherited != null) send(search_path, "addObject:", void, .{inherited});
    for (install_directories) |directory| send(search_path, "addObject:", void, .{send(str(directory), "stringByExpandingTildeInPath", Id, .{})});
    send(search_path, "addObject:", void, .{str("/usr/bin:/bin:/usr/sbin:/sbin")});
    send(environment, "setObject:forKey:", void, .{ send(search_path, "componentsJoinedByString:", Id, .{str(":")}), str("PATH") });
    const failure = origami_agent_process_spawn(process, path, arguments, environment, s.workspace, processEvent);
    if (failure != null) processEvent(process, 2, failure, -1);
}
/// Output (0 stdout, 1 stderr) or the end (2) of a harness child.
fn processEvent(process: c_long, kind: c_int, data: Id, code: c_long) callconv(.c) void {
    const s = if (state) |*running| running else return;
    const message = j.object();
    j.set(message, "type", str("process"));
    j.set(message, "process", j.number(@floatFromInt(process)));
    j.set(message, "event", str(switch (kind) {
        0 => "stdout",
        1 => "stderr",
        else => "exit",
    }));
    if (data != null) j.set(message, if (kind == 2) "message" else "data", data);
    if (kind == 2 and code >= 0) j.set(message, "code", j.number(@floatFromInt(code)));
    origami_agent_realm_send(s.realm, message);
}

test "agent page assets resolve chat documents and bundled files only" {
    try std.testing.expectEqualStrings("text/html; charset=utf-8", pageAsset("/codex/threads/0f8fad5b-d9cb-469f-a165-70867728950e").?.content_type);
    try std.testing.expectEqualStrings("text/css; charset=utf-8", pageAsset("/ui/chat.css").?.content_type);
    try std.testing.expectEqualStrings("text/javascript; charset=utf-8", pageAsset("/ui/chat.js").?.content_type);
    for ([_][]const u8{ "/", "/codex/threads/", "/codex/threads/short", "/codex/threads/0f8fad5b-d9cb-469f-a165-70867728950e/extra", "/codex/threads/../ui/chat.js", "/c/0f8fad5b-d9cb-469f-a165-70867728950e", "/claude/threads/0f8fad5b-d9cb-469f-a165-70867728950e", "/codex/0f8fad5b-d9cb-469f-a165-70867728950e", "/ui/", "/ui/index.html", "/ui/../server/main.js", "/server/main.js", "/api/chats" }) |path| {
        errdefer std.debug.print("unexpected agent asset: {s}\n", .{path});
        try std.testing.expect(pageAsset(path) == null);
    }
}
