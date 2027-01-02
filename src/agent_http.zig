//! Loopback HTTP front door for the agent realm. std.http parses each request
//! on a connection thread; bundled files are answered there, and `/api/`
//! requests are handed to `Handler.request` as plain data to be answered from
//! any thread. Nothing in here knows about agents, WebKit or AppKit.
//!
//! The socket accepts only what an agent tab sends: the exact loopback Host
//! (so a rebound DNS name cannot reach it), nothing a browser says another
//! site's page asked for, GET and POST, and bounded heads and bodies of a
//! stated length.
const std = @import("std");
const Io = std.Io;
const net = Io.net;
const http = std.http;

pub const Header = http.Header;
pub const Asset = struct { content_type: []const u8, body: []const u8 };
pub const max_head = 16 * 1024;
pub const max_body = 1024 * 1024;
/// Concurrent tasks the server needs from its `Io`: one per connection, plus
/// the listener. Further connections are closed, which bounds what idle or
/// stalled clients can hold.
pub const connections = 65;
const head_timeout_seconds = 30;

pub const Handler = struct {
    context: ?*anyopaque = null,
    /// Bundled file for a GET path, answered without leaving the connection thread.
    asset: *const fn (path: []const u8) ?Asset,
    /// Called on a connection thread with one reference to `exchange`. The
    /// receiver calls `respond`, `write` and finally `end`, from any thread.
    request: *const fn (context: ?*anyopaque, exchange: *Exchange) void,
    /// The client left before `end`. Called on a connection thread; the
    /// receiver still owes `end`, and by then `id` may be all it can trust.
    aborted: *const fn (context: ?*anyopaque, id: u64) void,
};

const security_headers = [_]Header{
    .{ .name = "cache-control", .value = "no-store" },
    .{ .name = "x-content-type-options", .value = "nosniff" },
    .{ .name = "referrer-policy", .value = "no-referrer" },
    .{ .name = "cross-origin-resource-policy", .value = "same-origin" },
    .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data: https:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" },
};

/// One request on its way through the realm. The connection thread and the
/// receiver each hold a reference, so an exchange can outlive its server;
/// request fields never change after creation.
pub const Exchange = struct {
    io: Io,
    gpa: std.mem.Allocator,
    id: u64,
    method: []const u8,
    target: []const u8,
    headers: []const Header,
    body: []const u8 = "",
    arena: std.heap.ArenaAllocator,
    mutex: Io.Mutex = .init,
    changed: Io.Condition = .init,
    /// Zero until `respond`.
    status: u16 = 0,
    content_type: []const u8 = "",
    chunks: std.ArrayList([]u8) = .empty,
    ended: bool = false,
    /// The connection is gone; later writes are dropped.
    abandoned: bool = false,
    references: std.atomic.Value(u8) = .init(2),

    /// Only `content-type` reaches the client; every response gets the same
    /// security headers and is never cached.
    pub fn respond(self: *Exchange, status: u16, content_type: []const u8) void {
        const io = self.io;
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        if (self.status != 0 or self.ended) return;
        self.status = if (status >= 200 and status <= 599) status else 502;
        if (headerValue(content_type)) self.content_type = self.arena.allocator().dupe(u8, content_type) catch "";
        self.changed.signal(io);
    }
    pub fn write(self: *Exchange, bytes: []const u8) void {
        if (bytes.len == 0) return;
        const io = self.io;
        const gpa = self.gpa;
        const copy = gpa.dupe(u8, bytes) catch return;
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        if (self.abandoned or self.ended or self.status == 0) return gpa.free(copy);
        self.chunks.append(gpa, copy) catch return gpa.free(copy);
        self.changed.signal(io);
    }
    /// Completes the response and gives up the receiver's reference.
    pub fn end(self: *Exchange) void {
        const io = self.io;
        self.mutex.lockUncancelable(io);
        self.ended = true;
        self.changed.signal(io);
        self.mutex.unlock(io);
        self.release();
    }
    /// The connection is gone, so nobody is left to read an answer.
    pub fn abandonedByClient(self: *Exchange) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.abandoned;
    }
    fn release(self: *Exchange) void {
        if (self.references.fetchSub(1, .acq_rel) != 1) return;
        const gpa = self.gpa;
        for (self.chunks.items) |chunk| gpa.free(chunk);
        self.chunks.deinit(gpa);
        self.arena.deinit();
        gpa.destroy(self);
    }
};

/// Exchange ids stay unique across servers, so a late callback for a stopped
/// server can never name a newer server's exchange.
var sequence: std.atomic.Value(u64) = .init(0);

fn headerValue(value: []const u8) bool {
    if (value.len == 0 or value.len > 256) return false;
    for (value) |c| if (c < 0x20 or c > 0x7e) return false;
    return true;
}

pub const Server = struct {
    gpa: std.mem.Allocator,
    io: Io,
    listener: net.Server,
    port: u16,
    handler: Handler,
    group: Io.Group = .init,
    host: [32]u8 = undefined,
    host_len: usize = 0,
    origin: [40]u8 = undefined,
    origin_len: usize = 0,

    /// Listens on 127.0.0.1, preferring `preferred_port` so that addresses
    /// saved in tabs survive a restart; any free port otherwise. `io` must
    /// offer concurrency for `connections` tasks and outlive every exchange.
    pub fn start(gpa: std.mem.Allocator, io: Io, preferred_port: u16, handler: Handler) !*Server {
        const self = try gpa.create(Server);
        errdefer gpa.destroy(self);
        self.* = .{ .gpa = gpa, .io = io, .listener = undefined, .port = 0, .handler = handler };
        self.listener = (if (preferred_port != 0) listen(preferred_port) else error.AddressInUse) catch try listen(0);
        errdefer self.listener.deinit(self.io);
        self.port = self.listener.socket.address.getPort();
        self.host_len = (try std.fmt.bufPrint(&self.host, "127.0.0.1:{d}", .{self.port})).len;
        self.origin_len = (try std.fmt.bufPrint(&self.origin, "http://127.0.0.1:{d}", .{self.port})).len;
        try self.group.concurrent(self.io, accept, .{self});
        return self;
    }
    /// Binds 127.0.0.1:`port` (0 for any free port) with SO_REUSEADDR alone. A
    /// restart then gets its saved port back while the previous run's
    /// connections linger in TIME_WAIT, yet no second socket can share the
    /// port — which std's `reuse_address` permits by adding SO_REUSEPORT.
    fn listen(port: u16) !net.Server {
        const c = std.c;
        const fd = c.socket(c.AF.INET, c.SOCK.STREAM, c.IPPROTO.TCP);
        if (fd < 0) return error.SystemResources;
        errdefer _ = c.close(fd);
        const enable: c_int = 1;
        if (c.fcntl(fd, c.F.SETFD, @as(c_int, c.FD_CLOEXEC)) < 0 or c.setsockopt(fd, c.SOL.SOCKET, c.SO.REUSEADDR, &enable, @sizeOf(c_int)) != 0) return error.SystemResources;
        var address: c.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = @bitCast([4]u8{ 127, 0, 0, 1 }) };
        var length: c.socklen_t = @sizeOf(c.sockaddr.in);
        if (c.bind(fd, @ptrCast(&address), length) != 0 or c.listen(fd, 128) != 0) return error.AddressInUse;
        if (c.getsockname(fd, @ptrCast(&address), &length) != 0) return error.SystemResources;
        return .{ .socket = .{ .handle = fd, .address = .{ .ip4 = .loopback(std.mem.bigToNative(u16, address.port)) } }, .options = {} };
    }
    /// Stops accepting, drops every connection and joins their threads.
    /// Receivers still owe `end` for the exchanges they hold.
    pub fn stop(self: *Server) void {
        self.group.cancel(self.io);
        self.listener.deinit(self.io);
        self.gpa.destroy(self);
    }
    /// "http://127.0.0.1:<port>", valid while the server runs.
    pub fn originText(self: *const Server) []const u8 {
        return self.origin[0..self.origin_len];
    }

    fn accept(self: *Server) Io.Cancelable!void {
        while (true) {
            const stream = self.listener.accept(self.io) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                error.ConnectionAborted, error.WouldBlock => continue,
                else => return,
            };
            self.group.concurrent(self.io, serve, .{ self, stream }) catch stream.close(self.io);
        }
    }

    fn serve(self: *Server, stream: net.Stream) Io.Cancelable!void {
        defer stream.close(self.io);
        var in: [max_head]u8 = undefined;
        var out: [8 * 1024]u8 = undefined;
        var reader = stream.reader(self.io, &in);
        var writer = stream.writer(self.io, &out);
        var connection: http.Server = .init(&reader.interface, &writer.interface);
        while (true) {
            var request = connection.receiveHead() catch return;
            // A body read leaves the reader ready even when the client asked to close.
            const keep_alive = request.head.keep_alive;
            self.handle(&request) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => return,
            };
            if (!keep_alive or connection.reader.state != .ready) return;
        }
    }

    fn handle(self: *Server, request: *http.Server.Request) !void {
        const method = request.head.method;
        const target = request.head.target;
        if (!self.trusted(request)) return plain(request, .forbidden, "Forbidden\n");
        // Refused before anything answers with the connection kept open, which
        // discards an unread body by reading it. std.http's chunked reader adds
        // to the chunk size a client names without checking for overflow, so
        // one chunk near the largest integer would take the browser down. The
        // agent's pages give every body a length.
        if (request.head.transfer_encoding != .none) return plain(request, .length_required, "Length required\n");
        if (method != .GET and method != .POST) return plain(request, .method_not_allowed, "Method not allowed\n");
        if (target.len == 0 or target[0] != '/' or target.len > 2048) return plain(request, .bad_request, "Bad request\n");
        const path = target[0 .. std.mem.indexOfAny(u8, target, "?#") orelse target.len];
        if (method == .GET) if (self.handler.asset(path)) |asset| {
            const headers = security_headers ++ [_]Header{.{ .name = "content-type", .value = asset.content_type }};
            return request.respond(asset.body, .{ .extra_headers = &headers });
        };
        if (!std.mem.startsWith(u8, path, "/api/")) return plain(request, .not_found, "Not found\n");
        if (request.head.content_length) |length| if (length > max_body) return plain(request, .payload_too_large, "Request too large\n");

        const exchange = try self.gpa.create(Exchange);
        exchange.* = .{ .io = self.io, .gpa = self.gpa, .id = sequence.fetchAdd(1, .monotonic) + 1, .method = @tagName(method), .target = "", .headers = &.{}, .arena = .init(self.gpa) };
        var handed_over = false;
        // Until the receiver takes its reference, this thread owns both.
        defer {
            if (!handed_over) exchange.release();
            exchange.release();
        }
        const arena = exchange.arena.allocator();
        exchange.target = try arena.dupe(u8, target);
        var headers: std.ArrayList(Header) = .empty;
        var iterator = request.iterateHeaders();
        while (iterator.next()) |header| try headers.append(arena, .{ .name = try arena.dupe(u8, header.name), .value = try arena.dupe(u8, header.value) });
        exchange.headers = headers.items;
        if (method == .POST and request.head.content_length != null) {
            // Reading the body invalidates the head's strings, copied above.
            var transfer: [4096]u8 = undefined;
            const body = try request.readerExpectContinue(&transfer);
            exchange.body = body.allocRemaining(arena, .limited(max_body)) catch |err| switch (err) {
                error.StreamTooLong => return plain(request, .payload_too_large, "Request too large\n"),
                else => return err,
            };
        }

        handed_over = true;
        self.handler.request(self.handler.context, exchange);
        self.deliver(request, exchange) catch |err| {
            const io = self.io;
            exchange.mutex.lockUncancelable(io);
            const unfinished = !exchange.ended;
            exchange.abandoned = true;
            exchange.mutex.unlock(io);
            if (unfinished) self.handler.aborted(self.handler.context, exchange.id);
            return err;
        };
    }

    /// Streams the receiver's response: the head as soon as it exists, then
    /// each chunk as it arrives, flushed so event streams stay live.
    fn deliver(self: *Server, request: *http.Server.Request, exchange: *Exchange) !void {
        const io = self.io;
        const gpa = self.gpa;
        const deadline = (Io.Timeout{ .duration = .{ .raw = .fromSeconds(head_timeout_seconds), .clock = .awake } }).toDeadline(io);
        exchange.mutex.lockUncancelable(io);
        while (exchange.status == 0 and !exchange.ended) {
            exchange.changed.waitTimeout(io, &exchange.mutex, deadline) catch |err| {
                exchange.mutex.unlock(io);
                if (err == error.Timeout) plain(request, .gateway_timeout, "The agent server did not answer\n") catch {};
                return err;
            };
        }
        const status = exchange.status;
        const content_type = exchange.content_type;
        exchange.mutex.unlock(io);
        if (status == 0) {
            try plain(request, .bad_gateway, "The agent server did not answer\n");
            return;
        }

        var headers: [security_headers.len + 1]Header = undefined;
        @memcpy(headers[0..security_headers.len], &security_headers);
        var count: usize = security_headers.len;
        if (content_type.len > 0) {
            headers[count] = .{ .name = "content-type", .value = content_type };
            count += 1;
        }
        var buffer: [4096]u8 = undefined;
        var body = try request.respondStreaming(&buffer, .{ .respond_options = .{ .status = @fromBackingInt(@intCast(status)), .extra_headers = headers[0..count] } });
        try body.flush();
        while (true) {
            exchange.mutex.lockUncancelable(io);
            while (exchange.chunks.items.len == 0 and !exchange.ended) {
                exchange.changed.wait(io, &exchange.mutex) catch |err| {
                    exchange.mutex.unlock(io);
                    return err;
                };
            }
            var batch = exchange.chunks;
            exchange.chunks = .empty;
            const ended = exchange.ended;
            exchange.mutex.unlock(io);
            defer batch.deinit(gpa);
            var failure: ?anyerror = null;
            for (batch.items) |chunk| {
                if (failure == null) body.writer.writeAll(chunk) catch |err| {
                    failure = err;
                };
                gpa.free(chunk);
            }
            if (failure) |err| return err;
            if (batch.items.len > 0) {
                try body.writer.flush();
                try body.flush();
            }
            if (ended) break;
        }
        try body.end();
    }

    /// Whether a request is the agent's own pages' or the user's doing, rather
    /// than another site's. The Host must be this server's, whatever name a
    /// page reached it by. A browser then says where each request comes from:
    /// `same-origin` is a chat page, and `none` the user, opening a chat or
    /// restoring its tab. Anything else is a page of another site, which
    /// includes other ports of this Mac: it can neither ask for a chat, which
    /// starts the agent to look for it, nor send a tab to one. Origin says the
    /// same for the requests that carry it.
    fn trusted(self: *const Server, request: *const http.Server.Request) bool {
        var host: ?[]const u8 = null;
        var iterator = request.iterateHeaders();
        while (iterator.next()) |header| {
            if (std.ascii.eqlIgnoreCase(header.name, "host")) {
                if (host != null) return false;
                host = header.value;
            } else if (std.ascii.eqlIgnoreCase(header.name, "origin")) {
                if (!std.mem.eql(u8, header.value, self.originText())) return false;
            } else if (std.ascii.eqlIgnoreCase(header.name, "sec-fetch-site")) {
                if (!std.mem.eql(u8, header.value, "same-origin") and !std.mem.eql(u8, header.value, "none")) return false;
            }
        }
        return std.mem.eql(u8, host orelse return false, self.host[0..self.host_len]);
    }
};

/// A refusal closes the connection, so a refused body is never read.
fn plain(request: *http.Server.Request, status: http.Status, text: []const u8) !void {
    const headers = security_headers ++ [_]Header{.{ .name = "content-type", .value = "text/plain; charset=utf-8" }};
    try request.respond(text, .{ .status = status, .keep_alive = false, .extra_headers = &headers });
}

const Echo = struct {
    aborted: std.atomic.Value(u64) = .init(0),
    fn asset(path: []const u8) ?Asset {
        return if (std.mem.eql(u8, path, "/ui/app.js")) .{ .content_type = "text/javascript; charset=utf-8", .body = "export {};\n" } else null;
    }
    /// Answers on another thread, like the main-thread realm does.
    fn request(context: ?*anyopaque, exchange: *Exchange) void {
        _ = context;
        const thread = std.Thread.spawn(.{}, answer, .{exchange}) catch {
            exchange.end();
            return;
        };
        thread.detach();
    }
    fn answer(exchange: *Exchange) void {
        if (std.mem.eql(u8, exchange.target, "/api/silent")) return exchange.end();
        exchange.respond(if (std.mem.eql(u8, exchange.target, "/api/missing")) 404 else 200, "text/event-stream; charset=utf-8");
        exchange.write(exchange.method);
        exchange.write(" ");
        exchange.write(exchange.target);
        exchange.write(" ");
        exchange.write(exchange.body);
        exchange.end();
    }
    fn gone(context: ?*anyopaque, id: u64) void {
        const self: *Echo = @ptrCast(@alignCast(context.?));
        self.aborted.store(id, .release);
    }
};

fn exchangeText(server: *Server, gpa: std.mem.Allocator, request: []const u8) ![]u8 {
    var address: net.IpAddress = .{ .ip4 = .loopback(server.port) };
    const stream = try address.connect(server.io, .{ .mode = .stream });
    defer stream.close(server.io);
    var out: [1024]u8 = undefined;
    var writer = stream.writer(server.io, &out);
    try writer.interface.writeAll(request);
    try writer.interface.flush();
    var in: [1024]u8 = undefined;
    var reader = stream.reader(server.io, &in);
    return reader.interface.allocRemaining(gpa, .limited(64 * 1024));
}

test "agent http serves assets bridges API requests and refuses foreign hosts origins sites and methods" {
    const gpa = std.testing.allocator;
    var threaded: Io.Threaded = .init(gpa, .{ .concurrent_limit = .limited(connections) });
    defer threaded.deinit();
    var echo: Echo = .{};
    const handler: Handler = .{ .context = &echo, .asset = Echo.asset, .request = Echo.request, .aborted = Echo.gone };
    var buffer: [512]u8 = undefined;
    // A restarted server gets its port back, even right after serving on it.
    const previous = try Server.start(gpa, threaded.io(), 0, handler);
    const port = previous.port;
    try std.testing.expect(port != 0);
    gpa.free(try exchangeText(previous, gpa, try std.fmt.bufPrint(&buffer, "GET /ui/app.js HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nConnection: close\r\n\r\n", .{port})));
    previous.stop();
    const server = try Server.start(gpa, threaded.io(), port, handler);
    defer server.stop();
    try std.testing.expectEqual(port, server.port);
    // While it runs the port cannot be shared: asking for it again yields another one.
    const second = try Server.start(gpa, threaded.io(), port, handler);
    try std.testing.expect(second.port != 0 and second.port != port);
    second.stop();
    const host = server.host[0..server.host_len];

    const asset = try exchangeText(server, gpa, try std.fmt.bufPrint(&buffer, "GET /ui/app.js HTTP/1.1\r\nHost: {s}\r\nConnection: close\r\n\r\n", .{host}));
    defer gpa.free(asset);
    try std.testing.expect(std.mem.startsWith(u8, asset, "HTTP/1.1 200 OK\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, asset, "content-type: text/javascript; charset=utf-8\r\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, asset, "content-security-policy: default-src 'none'") != null);
    try std.testing.expect(std.mem.endsWith(u8, asset, "\r\n\r\nexport {};\n"));

    const posted = try exchangeText(server, gpa, try std.fmt.bufPrint(&buffer, "POST /api/chats/x/messages?a=1 HTTP/1.1\r\nHost: {s}\r\nOrigin: http://{s}\r\nContent-Type: application/json\r\nContent-Length: 13\r\nConnection: close\r\n\r\n{{\"text\":\"hi\"}}", .{ host, host }));
    defer gpa.free(posted);
    try std.testing.expect(std.mem.startsWith(u8, posted, "HTTP/1.1 200 OK\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, posted, "transfer-encoding: chunked\r\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, posted, "content-type: text/event-stream; charset=utf-8\r\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, posted, "cache-control: no-store\r\n") != null);
    // The body arrives in transfer chunks; the handler's pieces stay in order.
    for ([_][]const u8{ "POST", "/api/chats/x/messages?a=1", "{\"text\":\"hi\"}" }) |piece| try std.testing.expect(std.mem.indexOf(u8, posted, piece) != null);

    // Browsers reuse a connection: a streamed reply must leave it ready for the next request.
    const reused = try exchangeText(server, gpa, try std.fmt.bufPrint(&buffer, "POST /api/first HTTP/1.1\r\nHost: {s}\r\nContent-Length: 3\r\n\r\noneGET /api/second HTTP/1.1\r\nHost: {s}\r\nConnection: close\r\n\r\n", .{ host, host }));
    defer gpa.free(reused);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, reused, "HTTP/1.1 200 OK\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, reused, "/api/first").? < std.mem.indexOf(u8, reused, "/api/second").?);

    const missing = try exchangeText(server, gpa, try std.fmt.bufPrint(&buffer, "GET /api/missing HTTP/1.1\r\nHost: {s}\r\nConnection: close\r\n\r\n", .{host}));
    defer gpa.free(missing);
    try std.testing.expect(std.mem.startsWith(u8, missing, "HTTP/1.1 404 Not Found\r\n"));
    const silent = try exchangeText(server, gpa, try std.fmt.bufPrint(&buffer, "GET /api/silent HTTP/1.1\r\nHost: {s}\r\nConnection: close\r\n\r\n", .{host}));
    defer gpa.free(silent);
    try std.testing.expect(std.mem.startsWith(u8, silent, "HTTP/1.1 502 Bad Gateway\r\n"));

    const answers = [_]struct { []const u8, []const u8 }{
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: evil.example\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        .{ "GET /nowhere HTTP/1.1\r\nHost: {s}\r\nConnection: close\r\n\r\n", "404 Not Found" },
        .{ "POST /ui/app.js HTTP/1.1\r\nHost: {s}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", "404 Not Found" },
        .{ "DELETE /api/chats/x HTTP/1.1\r\nHost: {s}\r\nConnection: close\r\n\r\n", "405 Method Not Allowed" },
        .{ "POST /api/chats/x/messages HTTP/1.1\r\nHost: {s}\r\nOrigin: https://evil.example\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        // What another site's page asks for carries no Origin when it is an image or a navigation.
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: {s}\r\nSec-Fetch-Site: cross-site\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: {s}\r\nsec-fetch-site: same-site\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        .{ "GET /ui/app.js HTTP/1.1\r\nHost: {s}\r\nSec-Fetch-Site: cross-site\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: {s}\r\nSec-Fetch-Site: same-origin\r\nSec-Fetch-Site: cross-site\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: {s}\r\nSec-Fetch-Site: same-origin, cross-site\r\nConnection: close\r\n\r\n", "403 Forbidden" },
        // A chat page's own requests, and the user opening a chat.
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: {s}\r\nSec-Fetch-Site: same-origin\r\nConnection: close\r\n\r\n", "200 OK" },
        .{ "GET /ui/app.js HTTP/1.1\r\nHost: {s}\r\nSec-Fetch-Site: none\r\nConnection: close\r\n\r\n", "200 OK" },
        .{ "POST /api/chats/x/messages HTTP/1.1\r\nHost: {s}\r\nContent-Length: 1048577\r\nConnection: close\r\n\r\n", "413 Payload Too Large" },
        // A chunked body is refused unread, whether the request would have
        // read it or discarded it to keep the connection: this chunk size
        // overflows std.http's reader once a byte of the chunk has arrived.
        .{ "POST /api/chats/x/messages HTTP/1.1\r\nHost: {s}\r\nTransfer-Encoding: chunked\r\n\r\nffffffffffffffff\r\nx", "411 Length Required" },
        .{ "GET /ui/app.js HTTP/1.1\r\nHost: {s}\r\nTransfer-Encoding: chunked\r\n\r\nffffffffffffffff\r\nx", "411 Length Required" },
        .{ "GET /api/chats/x/stream HTTP/1.1\r\nHost: {s}\r\nTransfer-Encoding: chunked\r\n\r\nffffffffffffffff\r\nx", "411 Length Required" },
    };
    for (answers) |case| {
        var text: [512]u8 = undefined;
        const length = std.mem.replacementSize(u8, case[0], "{s}", host);
        _ = std.mem.replace(u8, case[0], "{s}", host, &text);
        const reply = try exchangeText(server, gpa, text[0..length]);
        defer gpa.free(reply);
        errdefer std.debug.print("unexpected reply to {s}: {s}\n", .{ case[0], reply });
        try std.testing.expect(std.mem.startsWith(u8, reply, "HTTP/1.1 "));
        try std.testing.expect(std.mem.startsWith(u8, reply["HTTP/1.1 ".len..], case[1]));
    }
}
