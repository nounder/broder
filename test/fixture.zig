//! Origami's test fixture: everything the tests need besides Origami itself, in
//! one program. `zig build test` hands this program to the native tests and
//! runs the tests at the end of this file: the installer, the extension
//! packages and the UI API.
//!
//!   serve [--tls]      The local website the native tests visit: test pages,
//!                      downloads, OAuth redirects, the FIDO WebSocket, the
//!                      fake Codex over a WebSocket and the repository files
//!                      the JavaScript suites load. Prints its port, then
//!                      serves until it is stopped. `--tls` serves HTTPS with
//!                      a throwaway certificate.
//!   app-server         Stand-in for `codex app-server` over stdin and stdout.
//!                      The native tests point ORIGAMI_CODEX_PATH here.
//!   extension-runtime <program> [--tap]
//!                      Runs the extension runtime test program against a
//!                      disposable copy of the test extension.
//!   js <suite>...      Runs JavaScript test suites (paths under test/) in a
//!                      hidden web view and prints each result.
//!
//! A copy named `codesign` stands in for /usr/bin/codesign, and a copy named
//! `Origami` is the app the installer tests install.
const std = @import("std");
const builtin = @import("builtin");
const paths = @import("fixture_paths");
const Io = std.Io;
const c = std.c;
const Allocator = std.mem.Allocator;
const Value = std.json.Value;
const Allocating = Io.Writer.Allocating;
const cwd = Io.Dir.cwd();
const eql = std.mem.eql;
const startsWith = std.mem.startsWith;

/// Set by `main`; the tests use the testing ones.
var io: Io = if (builtin.is_test) std.testing.io else undefined;
var gpa: Allocator = if (builtin.is_test) std.testing.allocator else undefined;

pub fn main(init: std.process.Init) !void {
    io = init.io;
    // Turns and connections outlive whatever started them, up to the exit.
    gpa = std.heap.smp_allocator;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const name = std.fs.path.basename(args[0]);
    if (eql(u8, name, "codesign")) return codesign(init.environ_map, args[1..]);
    if (eql(u8, name, "Origami")) return fakeApp();
    const mode: []const u8 = if (args.len > 1) args[1] else "";
    const rest = args[@min(args.len, 2)..];
    if (eql(u8, mode, "serve")) {
        if (rest.len > 1 or (rest.len == 1 and !eql(u8, rest[0], "--tls"))) usage();
        if (init.environ_map.get("ORIGAMI_WATCH_STDIN") != null) {
            const watcher = try std.Thread.spawn(.{}, watchStdinExit, .{});
            watcher.detach();
        }
        return serve(rest.len == 1);
    }
    if (eql(u8, mode, "app-server")) return codexStdio();
    if (eql(u8, mode, "extension-runtime") and rest.len > 0) std.process.exit(try extensionRuntime(init.environ_map, rest[0], rest[1..]));
    if (eql(u8, mode, "js") and rest.len > 0) return javascriptSuites(rest);
    usage();
}

fn watchStdinExit() void {
    var byte: [1]u8 = undefined;
    while (true) {
        const n = c.read(0, &byte, 1);
        if (n == 0) std.process.exit(0);
        if (n < 0 and std.c._errno().* != @backingInt(std.c.E.INTR)) std.process.exit(0);
    }
}

fn usage() noreturn {
    std.debug.print("usage: origami-test-fixture serve [--tls] | app-server | extension-runtime <program> [--tap] | js <suite>...\n", .{});
    std.process.exit(2);
}

// The local website ----------------------------------------------------------

fn serve(secure: bool) !void {
    var identity: TlsIdentity = undefined;
    if (secure) identity = try .generate();
    const server: Server = try .listen(website, if (secure) &identity else null);
    var line: [8]u8 = undefined;
    try writeFd(1, try std.fmt.bufPrint(&line, "{d}\n", .{server.port}));
    server.run();
}

const OauthCallback = struct { path: []const u8, method: []const u8 };
var oauth_lock: Io.Mutex = .init;
var oauth_callbacks: std.ArrayList(OauthCallback) = .empty;
var oauth_retry = false;
var tab_resource_released: Io.Event = .unset;
var tab_headers_waiting: Io.Event = .unset;
var tab_headers_released: Io.Semaphore = .{};
var held_pdf_released: Io.Event = .unset;
var icon_requests: std.atomic.Value(u32) = .init(0);

fn website(connection: *Connection, request: *const Request, arena: Allocator) !void {
    const target = request.target;
    const path = request.path;
    if (eql(u8, request.method, "PUT") and eql(u8, path, "/codex/thread")) return codexSeed(connection, request, arena);
    if (!eql(u8, request.method, "GET") and !eql(u8, request.method, "POST")) return connection.reply(501, "text/plain", "Unsupported method\n", &.{});
    if (harness_active and startsWith(u8, path, "/harness/")) return harnessReport(connection, request);
    if (startsWith(u8, path, "/fido/")) return fido(connection, request);
    if (eql(u8, path, "/codex")) return codexWebSocket(connection, request, arena);
    if (startsWith(u8, path, "/res/") or startsWith(u8, path, "/test/")) return repositoryFile(connection, path[1..], arena);

    if (eql(u8, path, "/callback")) {
        const copy: OauthCallback = .{ .path = try gpa.dupe(u8, target), .method = try gpa.dupe(u8, request.method) };
        oauth_lock.lockUncancelable(io);
        oauth_callbacks.append(gpa, copy) catch {};
        const retry = oauth_retry;
        oauth_lock.unlock(io);
        var response = request.param(arena, "response") orelse "200";
        // Closing without an answer is how a callback server can fail.
        if (eql(u8, response, "disconnect") or (eql(u8, response, "retry") and !retry)) return;
        if (eql(u8, response, "retry")) response = "200";
        const status = std.fmt.parseInt(u16, response, 10) catch 500;
        return connection.reply(status, "text/html", if (status == 200) "<!doctype html><title>Loopback callback</title><h1>Signed in</h1>" else "", &.{});
    }
    if (eql(u8, path, "/oauth/retry")) {
        const enabled = eql(u8, request.param(arena, "enabled") orelse "1", "1");
        oauth_lock.lockUncancelable(io);
        oauth_retry = enabled;
        oauth_lock.unlock(io);
        return connection.reply(204, "", "", &.{});
    }
    if (eql(u8, path, "/oauth/received")) {
        oauth_lock.lockUncancelable(io);
        const received = std.json.Stringify.valueAlloc(arena, oauth_callbacks.items, .{});
        oauth_lock.unlock(io);
        return connection.reply(200, "application/json", try received, &.{});
    }
    if (startsWith(u8, path, "/oauth/")) {
        const destination = request.param(arena, "target") orelse "/oauth/callback";
        if (eql(u8, path, "/oauth/http")) {
            const status = std.fmt.parseInt(u16, request.param(arena, "status") orelse "302", 10) catch 500;
            return connection.reply(status, "", "", &.{.{ "Location", destination }});
        }
        if (eql(u8, path, "/oauth/javascript")) {
            const method = request.param(arena, "method") orelse "assign";
            const quoted = try std.json.Stringify.valueAlloc(arena, destination, .{});
            const script = if (eql(u8, method, "assign") or eql(u8, method, "replace"))
                try std.fmt.allocPrint(arena, "location.{s}({s})", .{ method, quoted })
            else
                try std.fmt.allocPrint(arena, "location.href={s}", .{quoted});
            return page(connection, try std.fmt.allocPrint(arena, "<!doctype html><title>OAuth redirect</title><script>{s}</script>", .{script}));
        }
        return page(connection, "<!doctype html><title>OAuth callback</title><h1>Callback reached</h1>");
    }

    if (eql(u8, target, "/reload")) return connection.reply(200, "text/plain", request.header("cache-control") orelse "default", &.{});
    if (eql(u8, target, "/playback")) return page(connection,
        \\<!doctype html><title>Playback fixture</title>
        \\<video id="video" src="/playback.mp4" loop playsinline controls></video>
        \\<script>setInterval(() => window.webkit.messageHandlers.playbackProbe.postMessage('tick'), 50)</script>
    );
    if (eql(u8, target, "/playback.mp4")) {
        const video = try cwd.readFileAlloc(io, "test/fixtures/playback.mp4", arena, .limited(64 << 20));
        var first: usize = 0;
        var last = video.len - 1;
        const range = request.header("range");
        if (range) |value| {
            const spec = if (startsWith(u8, value, "bytes=")) value["bytes=".len..] else value;
            const dash = std.mem.indexOfScalar(u8, spec, '-') orelse spec.len;
            first = @min(std.fmt.parseInt(usize, spec[0..dash], 10) catch 0, last);
            if (dash + 1 < spec.len) last = @min(std.fmt.parseInt(usize, spec[dash + 1 ..], 10) catch last, last);
        }
        const content_range = try std.fmt.allocPrint(arena, "bytes {d}-{d}/{d}", .{ first, last, video.len });
        const headers: []const Header = if (range != null) &.{ .{ "Accept-Ranges", "bytes" }, .{ "Content-Range", content_range } } else &.{.{ "Accept-Ranges", "bytes" }};
        return connection.reply(if (range != null) 206 else 200, "video/mp4", video[first .. last + 1], headers);
    }

    // A tab whose page, or whose page's resource, the test holds back.
    if (eql(u8, target, "/tab-loading-pending")) return connection.reply(200, "", if (tab_headers_waiting.isSet()) "1" else "0", &.{.{ "Cache-Control", "no-store" }});
    if (eql(u8, target, "/tab-loading-send-headers")) {
        tab_headers_released.post(io);
        return connection.reply(204, "", "", &.{});
    }
    if (eql(u8, target, "/tab-loading") or eql(u8, target, "/tab-loading-icons") or eql(u8, target, "/tab-loading-cancel") or eql(u8, target, "/tab-loading-wait")) {
        if (eql(u8, target, "/tab-loading-wait")) {
            tab_headers_waiting.set(io);
            tab_headers_released.waitTimeout(io, seconds(15)) catch {};
            tab_headers_waiting.reset();
        }
        tab_resource_released.reset();
        const title = if (eql(u8, target, "/tab-loading-cancel")) "Tab cancellation fixture" else "Tab loading fixture";
        const icons = if (eql(u8, target, "/tab-loading-icons"))
            \\<link rel="apple-touch-icon" href="/touch.png">
            \\<link rel="icon" sizes="96x96" href="/large.png">
            \\<link rel="icon" sizes="16x16" href="/small.png">
            \\<link rel="icon" type="image/svg+xml" href="/icon.svg">
            \\<link rel="shortcut icon" sizes="32x32" href="/icon.png?slow">
        else
            "";
        const body = try std.fmt.allocPrint(arena, "<!doctype html><title>{s}</title>{s}<p>Loading fixture</p><img src=\"/tab-loading-resource\">", .{ title, icons });
        // The tab can cancel while the response headers are held.
        connection.reply(200, "text/html", body, &.{.{ "Cache-Control", "no-store" }}) catch {};
        return;
    }
    if (eql(u8, target, "/tab-loading-resource")) {
        tab_resource_released.waitTimeout(io, seconds(10)) catch {};
        return connection.reply(204, "", "", &.{.{ "Cache-Control", "no-store" }});
    }
    if (eql(u8, target, "/tab-loading-release")) {
        tab_resource_released.set(io);
        return connection.reply(204, "", "", &.{});
    }

    if (startsWith(u8, target, "/basic-auth")) {
        if (!eql(u8, request.header("authorization") orelse "", "Basic dGVzdDpwYXNzd29yZA==")) return connection.reply(401, "", "", &.{.{ "WWW-Authenticate", "Basic realm=\"Origami Tests\"" }});
        return page(connection, "<!doctype html><title>Authenticated</title><h1>Authenticated</h1>");
    }
    if (eql(u8, target, "/dialogs")) return page(connection,
        \\<!doctype html><title>Dialog Checks</title>
        \\<style>body{font:16px system-ui;background:#edf3ff;padding:36px}
        \\button,input,textarea,[contenteditable]{font:16px system-ui;padding:12px;margin:8px;display:block}
        \\[contenteditable]{background:white;border:1px solid #aaa;min-height:50px;width:360px}</style>
        \\<h1>Dialog Checks</h1><button onclick="alert('This is a website alert.')">Show Alert</button>
        \\<button onclick="document.getElementById('result').textContent=confirm('Continue with this action?')">Show Confirmation</button>
        \\<button onclick="document.getElementById('result').textContent=JSON.stringify(prompt('What is your name?', 'Origami'))">Show Prompt</button>
        \\<a href="/basic-auth">Basic Authentication (test / password)</a>
        \\<input value="Native editing menu"><textarea>Textarea editing</textarea>
        \\<div contenteditable>Editable <a href="/two">link text</a></div><p id="result"></p>
    );

    if (eql(u8, target, "/shared-icon")) return page(connection,
        \\<!doctype html><title>Two tabs with the same title</title>
        \\<link rel="icon" sizes="32x32" href="/empty-icon.png"><link rel="icon" href="/icon.png">
    );
    if (eql(u8, target, "/empty-icon.png")) {
        // One transparent pixel: an icon with nothing to show.
        var png: Io.Writer.Allocating = .init(arena);
        try png.writer.writeAll("\x89PNG\r\n\x1a\n");
        try pngChunk(&png.writer, "IHDR", &.{ 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0 }); // 1 × 1, 8-bit RGBA
        try pngChunk(&png.writer, "IDAT", "\x78\x01\x01\x05\x00\xfa\xff\x00\x00\x00\x00\x00\x00\x05\x00\x01");
        try pngChunk(&png.writer, "IEND", "");
        return connection.reply(200, "image/png", png.written(), &.{});
    }
    if (startsWith(u8, target, "/icon.png") or eql(u8, target, "/favicon.ico")) {
        _ = icon_requests.fetchAdd(1, .monotonic);
        if (std.mem.indexOf(u8, target, "slow") != null) sleep(150);
        return connection.reply(200, "image/png", try iconPng(), &.{});
    }
    if (eql(u8, target, "/icon.svg")) return connection.reply(200, "image/svg+xml", "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 512 512\"><rect width=\"512\" height=\"512\" fill=\"blue\"/></svg>", &.{});
    if (eql(u8, target, "/icon-count")) return connection.reply(200, "", try std.fmt.allocPrint(arena, "{d}", .{icon_requests.load(.monotonic)}), &.{});
    if (eql(u8, target, "/icon-oversize")) {
        try connection.head(200, &.{ .{ "Content-Type", "image/png" }, .{ "Content-Length", "1048576" } });
        const filler: [8192]u8 = @splat('x');
        for (0..128) |_| connection.send(&filler) catch return;
        return;
    }

    if (eql(u8, target, "/redirect-isolated") or eql(u8, target, "/redirect-isolated-late")) {
        const location = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/{s}", .{ connection.port, target["/redirect-".len..] });
        return connection.reply(301, "", "", &.{ .{ "Location", location }, .{ "Cache-Control", "private, max-age=31536000" } });
    }
    if (eql(u8, target, "/redirect")) return connection.reply(302, "", "", &.{.{ "Location", "/target" }});
    if (eql(u8, target, "/credentials")) return page(connection,
        \\<!doctype html><title>Native Credentials</title>
        \\<style>body{font:16px system-ui;margin:32px}label{display:block;margin:16px 0}input{font:inherit}</style>
        \\<h1>Native Credentials</h1>
        \\<form onsubmit="event.preventDefault()">
        \\  <label>Username <input id="username" autocomplete="username webauthn"></label>
        \\  <label>Password <input id="password" type="password" autocomplete="current-password"></label>
        \\  <label>Verification code <input id="code" autocomplete="one-time-code"></label>
        \\</form>
        \\<p><a href="/two">Ordinary link</a></p>
        \\<a href="/two"><input id="linked-password" type="password" autocomplete="current-password" aria-label="Password inside link"></a>
        \\<a href="/two"><span id="editable" contenteditable="true">Editable text inside link</span></a>
        \\<div id="shadow"></div>
        \\<script>document.getElementById('shadow').attachShadow({mode:'open'}).innerHTML =
        \\  '<a href="/two"><input id="shadow-password" type="password" autocomplete="current-password"></a>';</script>
    );
    if (eql(u8, target, "/ui-check")) return page(connection,
        \\<!doctype html><title>Type-safe UI Check</title><link rel="icon" href="/icon.png">
        \\<style>body{font:16px system-ui;margin:24px;background:#edf3ff} a{color:#000} a:visited{color:#888}</style>
        \\<h1>Type-safe UI Check</h1><p id="viewport"></p>
        \\<p><a href="/two">Second page</a></p><p>Find this sentence. Find another sentence.</p>
        \\<p><a href="https://app.fastmail.com/mail/Inbox/">Registered Fastmail link</a></p>
        \\<script>let resizes=0;function stats(){document.getElementById('viewport').textContent=
        \\'Viewport: '+innerWidth+' x '+innerHeight+'; Resize events: '+resizes}
        \\addEventListener('resize',()=>{resizes++;stats()});stats()</script>
    );
    if (eql(u8, target, "/visited")) return page(connection,
        \\<!doctype html><title>Visited Links</title>
        \\<style>body {margin: 0} a {display: block; width: 100px; height: 40px}
        \\a:link {background: rgb(255, 0, 0)} a:visited {background: rgb(0, 255, 0)}</style>
        \\<a id="visited-link" href="/redirect">Visit</a>
    );

    if (eql(u8, target, "/download-image.png")) return connection.reply(200, "image/png", try cwd.readFileAlloc(io, "src/fixtures/favicon.png", arena, .limited(1 << 20)), &.{});
    if (eql(u8, target, "/attachment")) return connection.reply(200, "text/plain", "Origami attachment test\n", &.{.{ "Content-Disposition", "attachment; filename=\"attachment.txt\"" }});
    if (eql(u8, target, "/inline-download")) return connection.reply(200, "text/plain", "Origami attachment test\n", &.{});
    if (eql(u8, target, "/download-page")) return page(connection,
        \\<!doctype html><title>Download checks</title>
        \\<a id="attachment" href="/attachment">Download attachment</a>
        \\<script>
        \\function save(url, name) {
        \\  const a = document.createElement('a');
        \\  a.href = url; a.download = name;
        \\  document.body.append(a); a.click(); a.remove();
        \\}
        \\function saveBlob() {
        \\  const url = URL.createObjectURL(new Blob(['Origami blob test\n'], {type:'text/plain'}));
        \\  save(url, 'blob.txt');
        \\  setTimeout(() => URL.revokeObjectURL(url), 30000);
        \\}
        \\</script>
    );
    if (eql(u8, target, "/inline.pdf")) return connection.reply(200, "application/pdf", try samplePdf(arena), &.{});
    if (eql(u8, target, "/held.pdf")) {
        // Half the PDF, then the rest once the test asks for /held.pdf-finish:
        // the PDF is displayed but still loading.
        const pdf = try samplePdf(arena);
        held_pdf_released.reset();
        try connection.head(200, &.{ .{ "Content-Type", "application/pdf" }, .{ "Content-Length", try std.fmt.allocPrint(arena, "{d}", .{pdf.len}) } });
        try connection.send(pdf[0 .. pdf.len / 2]);
        held_pdf_released.waitTimeout(io, seconds(10)) catch {};
        connection.send(pdf[pdf.len / 2 ..]) catch {}; // The browser already stopped the load.
        return;
    }
    if (eql(u8, target, "/held.pdf-finish")) {
        held_pdf_released.set(io);
        return connection.reply(204, "", "", &.{});
    }
    if (eql(u8, target, "/download")) return connection.reply(200, "application/octet-stream", "Origami download test\n", &.{.{ "Content-Disposition", "attachment; filename=\"report.txt\"" }});
    if (eql(u8, target, "/slow")) {
        try connection.head(200, &.{ .{ "Content-Type", "application/octet-stream" }, .{ "Content-Disposition", "attachment; filename=\"slow.bin\"" }, .{ "Content-Length", "8388608" } });
        const filler: [8192]u8 = @splat('x');
        for (0..1024) |_| {
            connection.send(&filler) catch return;
            sleep(10);
        }
        return;
    }
    // A site like YouTube: its service worker leaves navigations to the
    // network, and its pages isolate themselves from their opener.
    if (eql(u8, target, "/worker")) return page(connection, "<!doctype html><title>Worker</title><script>navigator.serviceWorker.register('/worker.js');navigator.serviceWorker.ready.then(() => window.workerActive = true);</script>");
    if (eql(u8, target, "/worker.js")) return connection.reply(200, "application/javascript", "addEventListener('fetch', () => {});", &.{});
    if (eql(u8, target, "/isolated") or eql(u8, target, "/isolated-late")) {
        const body = "<!doctype html><title>Isolated</title><script>window.unprotected = true;</script>";
        try connection.head(200, &.{
            .{ "Content-Type", "text/html" },
            .{ "Content-Length", std.fmt.comptimePrint("{d}", .{body.len}) },
            .{ "Cross-Origin-Opener-Policy", "same-origin" },
            .{ "Content-Security-Policy", "script-src 'none'" },
        });
        // The headers arrive well before any of the page does.
        if (eql(u8, target, "/isolated-late")) sleep(1000);
        return connection.send(body);
    }
    if (eql(u8, target, "/origami-test-ad.js")) return connection.reply(200, "application/javascript", "window.adLoaded = true;", &.{});

    const title = if (eql(u8, target, "/two")) "Two" else "One";
    return page(connection, try std.fmt.allocPrint(arena,
        \\<!doctype html><html><head><title>{0s}</title></head><body>
        \\  <h1>{0s}</h1><a href="/two">Second page</a>
        \\  <a href="/download">Download report</a>
        \\  <a href="/two" target="_blank">Open tab</a>
        \\  <div class="origami-test-ad">Advertisement</div>
        \\</body></html>
    , .{title}));
}

fn page(connection: *Connection, html: []const u8) !void {
    return connection.reply(200, "text/html", html, &.{});
}

/// Repository files for the JavaScript suites, read from the working directory.
fn repositoryFile(connection: *Connection, relative: []const u8, arena: Allocator) !void {
    var parts = std.mem.splitScalar(u8, relative, '/');
    while (parts.next()) |part| if (part.len == 0 or part[0] == '.') return connection.reply(404, "text/plain", "Not found\n", &.{});
    const data = cwd.readFileAlloc(io, relative, arena, .limited(16 << 20)) catch return connection.reply(404, "text/plain", "Not found\n", &.{});
    const types = [_]struct { []const u8, []const u8 }{
        .{ ".html", "text/html" },        .{ ".js", "text/javascript" }, .{ ".css", "text/css" },
        .{ ".json", "application/json" }, .{ ".svg", "image/svg+xml" },  .{ ".png", "image/png" },
        .{ ".webp", "image/webp" },
    };
    var media_type: []const u8 = "application/octet-stream";
    for (types) |entry| if (std.mem.endsWith(u8, relative, entry[0])) {
        media_type = entry[1];
    };
    return connection.reply(200, media_type, data, &.{.{ "Cache-Control", "no-store" }});
}

var icon_lock: Io.Mutex = .init;
var icon_png: ?[]const u8 = null;

/// A deliberately large 512 × 512 icon: the browser must keep only a small
/// thumbnail of it.
fn iconPng() ![]const u8 {
    icon_lock.lockUncancelable(io);
    defer icon_lock.unlock(io);
    if (icon_png) |png| return png;
    const row_length = 1 + 3 * 512;
    const pixels = try gpa.alloc(u8, row_length * 512);
    defer gpa.free(pixels);
    for (0..512) |y| {
        const row = pixels[y * row_length ..][0..row_length];
        row[0] = 0; // no filter
        for (0..512) |x| @memcpy(row[1 + 3 * x ..][0..3], "\x10\x90\xe0");
    }
    var compressed: Io.Writer.Allocating = try .initCapacity(gpa, 64 * 1024);
    defer compressed.deinit();
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var deflate: std.compress.flate.Compress = try .init(&compressed.writer, &window, .zlib, .level_1);
    try deflate.writer.writeAll(pixels);
    try deflate.finish();
    var png: Io.Writer.Allocating = .init(gpa);
    errdefer png.deinit();
    var header: [13]u8 = .{ 0, 0, 2, 0, 0, 0, 2, 0, 8, 2, 0, 0, 0 }; // 512 × 512, 8-bit RGB
    try png.writer.writeAll("\x89PNG\r\n\x1a\n");
    try pngChunk(&png.writer, "IHDR", &header);
    try pngChunk(&png.writer, "IDAT", compressed.written());
    try pngChunk(&png.writer, "IEND", "");
    icon_png = try png.toOwnedSlice();
    return icon_png.?;
}

fn pngChunk(out: *Io.Writer, name: *const [4]u8, data: []const u8) !void {
    try out.writeInt(u32, @intCast(data.len), .big);
    try out.writeAll(name);
    try out.writeAll(data);
    var crc: std.hash.Crc32 = .init();
    crc.update(name);
    crc.update(data);
    try out.writeInt(u32, crc.final(), .big);
}

fn samplePdf(arena: Allocator) ![]const u8 {
    const content = "BT /F1 18 Tf 72 720 Td (Origami PDF test) Tj ET";
    const objects = [_][]const u8{
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        std.fmt.comptimePrint("<< /Length {d} >>\nstream\n{s}\nendstream", .{ content.len, content }),
    };
    var pdf: Io.Writer.Allocating = .init(arena);
    try pdf.writer.writeAll("%PDF-1.4\n");
    var offsets: [objects.len]usize = undefined;
    for (objects, &offsets, 1..) |body, *offset, number| {
        offset.* = pdf.written().len;
        try pdf.writer.print("{d} 0 obj\n{s}\nendobj\n", .{ number, body });
    }
    const xref = pdf.written().len;
    try pdf.writer.print("xref\n0 {d}\n0000000000 65535 f \n", .{objects.len + 1});
    for (offsets) |offset| try pdf.writer.print("{d:0>10} 00000 n \n", .{offset});
    try pdf.writer.print("trailer\n<< /Size {d} /Root 1 0 R >>\nstartxref\n{d}\n%%EOF\n", .{ objects.len + 1, xref });
    return pdf.written();
}

// HTTP on loopback sockets ---------------------------------------------------

const Header = struct { []const u8, []const u8 };
const Handler = *const fn (*Connection, *const Request, Allocator) anyerror!void;

/// Listens on 127.0.0.1 and answers each connection on its own thread, one
/// request per connection.
const Server = struct {
    fd: c.fd_t,
    port: u16,
    handler: Handler,
    identity: ?*const TlsIdentity,

    fn listen(handler: Handler, identity: ?*const TlsIdentity) !Server {
        const fd = c.socket(c.AF.INET, c.SOCK.STREAM, c.IPPROTO.TCP);
        if (fd < 0) return error.SystemResources;
        errdefer _ = c.close(fd);
        closeOnExec(fd);
        var address: c.sockaddr.in = .{ .port = 0, .addr = @bitCast([4]u8{ 127, 0, 0, 1 }) };
        var length: c.socklen_t = @sizeOf(c.sockaddr.in);
        if (c.bind(fd, @ptrCast(&address), length) != 0 or c.listen(fd, 128) != 0) return error.AddressInUse;
        if (c.getsockname(fd, @ptrCast(&address), &length) != 0) return error.SystemResources;
        return .{ .fd = fd, .port = std.mem.bigToNative(u16, address.port), .handler = handler, .identity = identity };
    }

    fn run(server: *const Server) noreturn {
        while (true) {
            const fd = c.accept(server.fd, null, null);
            if (fd < 0) continue;
            closeOnExec(fd);
            const thread = std.Thread.spawn(.{}, answer, .{ server, fd }) catch {
                _ = c.close(fd);
                continue;
            };
            thread.detach();
        }
    }

    fn answer(server: *const Server, fd: c.fd_t) void {
        defer _ = c.close(fd);
        // A client that hangs up mid-response must not stop the fixture.
        const enable: c_int = 1;
        _ = c.setsockopt(fd, c.SOL.SOCKET, c.SO.NOSIGPIPE, &enable, @sizeOf(c_int));
        var connection: Connection = .{ .fd = fd, .port = server.port };
        if (server.identity) |identity| {
            connection.session.handshake(identity, fd) catch return;
            connection.secure = true;
        }
        defer if (connection.secure) connection.session.close();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const request = (connection.receiveRequest(arena.allocator()) catch return) orelse return;
        server.handler(&connection, &request, arena.allocator()) catch {};
    }
};

const Request = struct {
    method: []const u8,
    /// Path and query, as sent.
    target: []const u8,
    path: []const u8,
    query: []const u8,
    /// Header lines, each ending in CRLF.
    headers: []const u8,
    body: []const u8 = "",

    fn header(request: *const Request, name: []const u8) ?[]const u8 {
        var lines = std.mem.splitSequence(u8, request.headers, "\r\n");
        while (lines.next()) |line| {
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..colon], " "), name)) return std.mem.trim(u8, line[colon + 1 ..], " \t");
        }
        return null;
    }

    /// The first non-empty value of a query parameter, decoded as a form value.
    fn param(request: *const Request, arena: Allocator, name: []const u8) ?[]const u8 {
        var pairs = std.mem.splitScalar(u8, request.query, '&');
        while (pairs.next()) |pair| {
            const equals = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
            const key = formDecode(arena, pair[0..equals]) catch return null;
            if (!eql(u8, key, name)) continue;
            const value = formDecode(arena, pair[equals + 1 ..]) catch return null;
            if (value.len > 0) return value;
        }
        return null;
    }
};

fn formDecode(arena: Allocator, text: []const u8) ![]const u8 {
    const out = try arena.alloc(u8, text.len);
    var length: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        var byte = text[i];
        if (byte == '+') {
            byte = ' ';
        } else if (byte == '%' and i + 3 <= text.len and std.ascii.isHex(text[i + 1]) and std.ascii.isHex(text[i + 2])) {
            byte = std.fmt.parseInt(u8, text[i + 1 .. i + 3], 16) catch unreachable;
            i += 2;
        }
        out[length] = byte;
        length += 1;
    }
    return out[0..length];
}

const Connection = struct {
    fd: c.fd_t,
    port: u16,
    secure: bool = false,
    session: TlsSession = undefined,
    buffer: [64 * 1024]u8 = undefined,
    start: usize = 0,
    end: usize = 0,

    fn receive(connection: *Connection, out: []u8) !usize {
        if (connection.secure) return connection.session.read(out);
        return readFd(connection.fd, out);
    }

    fn send(connection: *Connection, bytes: []const u8) !void {
        if (connection.secure) return connection.session.writeAll(bytes);
        return writeFd(connection.fd, bytes);
    }

    /// The next `n` bytes (at most the buffer's size), waiting for them.
    fn take(connection: *Connection, n: usize) ![]const u8 {
        std.debug.assert(n <= connection.buffer.len);
        if (connection.buffer.len - connection.start < n) {
            const unread = connection.end - connection.start;
            std.mem.copyForwards(u8, connection.buffer[0..unread], connection.buffer[connection.start..connection.end]);
            connection.start = 0;
            connection.end = unread;
        }
        while (connection.end - connection.start < n) {
            const received = try connection.receive(connection.buffer[connection.end..]);
            if (received == 0) return error.EndOfStream;
            connection.end += received;
        }
        defer connection.start += n;
        return connection.buffer[connection.start..][0..n];
    }

    /// One request, or null if the client left first. Its strings live in
    /// `arena`, so the buffer is free for what follows.
    fn receiveRequest(connection: *Connection, arena: Allocator) !?Request {
        const head_end = while (true) {
            if (std.mem.indexOf(u8, connection.buffer[connection.start..connection.end], "\r\n\r\n")) |at| break connection.start + at + 4;
            if (connection.end == connection.buffer.len) return error.HeadTooLarge;
            const received = try connection.receive(connection.buffer[connection.end..]);
            if (received == 0) return null;
            connection.end += received;
            // A TLS hello sent to the plain server: hang up, as a site that
            // speaks only HTTP does, rather than wait for a request line.
            if (!connection.secure and connection.buffer[connection.start] == 0x16) return null;
        };
        const lines = try arena.dupe(u8, connection.buffer[connection.start..head_end]);
        connection.start = head_end;
        const line_end = std.mem.indexOf(u8, lines, "\r\n").?;
        var words = std.mem.splitScalar(u8, lines[0..line_end], ' ');
        const method = words.next() orelse return error.BadRequest;
        const target = words.next() orelse return error.BadRequest;
        const question = std.mem.indexOfScalar(u8, target, '?');
        var request: Request = .{
            .method = method,
            .target = target,
            .path = target[0 .. question orelse target.len],
            .query = if (question) |at| target[at + 1 ..] else "",
            .headers = lines[line_end + 2 ..],
        };
        if (request.header("content-length")) |text| {
            const length = std.fmt.parseInt(usize, text, 10) catch return error.BadRequest;
            if (length > connection.buffer.len) return error.BodyTooLarge;
            request.body = try arena.dupe(u8, try connection.take(length));
        }
        return request;
    }

    fn head(connection: *Connection, status: u16, headers: []const Header) !void {
        var buffer: [4096]u8 = undefined;
        var out: Io.Writer = .fixed(&buffer);
        try out.print("HTTP/1.1 {d} {s}\r\n", .{ status, reason(status) });
        for (headers) |header| try out.print("{s}: {s}\r\n", .{ header[0], header[1] });
        // One request per connection, so every response ends unambiguously.
        if (status != 101) try out.writeAll("Connection: close\r\n");
        try out.writeAll("\r\n");
        try connection.send(out.buffered());
    }

    /// A whole response. An empty `content_type` sends no Content-Type.
    fn reply(connection: *Connection, status: u16, content_type: []const u8, body: []const u8, extra: []const Header) !void {
        var headers: [12]Header = undefined;
        var count: usize = 0;
        var length: [20]u8 = undefined;
        if (content_type.len > 0) {
            headers[count] = .{ "Content-Type", content_type };
            count += 1;
        }
        if (status != 204) {
            headers[count] = .{ "Content-Length", try std.fmt.bufPrint(&length, "{d}", .{body.len}) };
            count += 1;
        }
        for (extra) |header| {
            headers[count] = header;
            count += 1;
        }
        try connection.head(status, headers[0..count]);
        try connection.send(body);
    }
};

fn reason(status: u16) []const u8 {
    return switch (status) {
        101 => "Switching Protocols",
        200 => "OK",
        204 => "No Content",
        206 => "Partial Content",
        301 => "Moved Permanently",
        302 => "Found",
        303 => "See Other",
        307 => "Temporary Redirect",
        308 => "Permanent Redirect",
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        500 => "Internal Server Error",
        501 => "Not Implemented",
        else => "Status",
    };
}

// WebSockets ------------------------------------------------------------------

fn upgrade(connection: *Connection, request: *const Request, protocol: ?[]const u8) !void {
    var sha: std.crypto.hash.Sha1 = .init(.{});
    sha.update(request.header("sec-websocket-key") orelse "");
    sha.update("258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
    var digest: [20]u8 = undefined;
    sha.final(&digest);
    var accept: [28]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&accept, &digest);
    var headers = [_]Header{ .{ "Upgrade", "websocket" }, .{ "Connection", "Upgrade" }, .{ "Sec-WebSocket-Accept", &accept }, undefined };
    if (protocol) |name| headers[3] = .{ "Sec-WebSocket-Protocol", name };
    try connection.head(101, headers[0..if (protocol != null) 4 else 3]);
}

/// Sends one frame; `first` is its first byte: the FIN bit and the opcode.
fn sendFrame(connection: *Connection, first: u8, payload: []const u8) !void {
    var header: [10]u8 = undefined;
    header[0] = first;
    var length: usize = 2;
    if (payload.len < 126) {
        header[1] = @intCast(payload.len);
    } else if (payload.len <= 0xffff) {
        header[1] = 126;
        std.mem.writeInt(u16, header[2..4], @intCast(payload.len), .big);
        length = 4;
    } else {
        header[1] = 127;
        std.mem.writeInt(u64, header[2..10], payload.len, .big);
        length = 10;
    }
    try connection.send(header[0..length]);
    try connection.send(payload);
}

/// A frame's opcode and unmasked payload, read into `out`.
fn receiveFrame(connection: *Connection, out: *std.ArrayList(u8), arena: Allocator) !struct { fin: bool, opcode: u8 } {
    const header = (try connection.take(2))[0..2].*;
    var size: u64 = header[1] & 127;
    if (size == 126) size = std.mem.readInt(u16, (try connection.take(2))[0..2], .big);
    if (size == 127) size = std.mem.readInt(u64, (try connection.take(8))[0..8], .big);
    if (size > 16 << 20) return error.FrameTooLarge;
    var mask: [4]u8 = @splat(0);
    if (header[1] & 128 != 0) mask = (try connection.take(4))[0..4].*;
    const start = out.items.len;
    var remaining: usize = @intCast(size);
    while (remaining > 0) {
        const piece = try connection.take(@min(remaining, connection.buffer.len));
        try out.appendSlice(arena, piece);
        remaining -= piece.len;
    }
    for (out.items[start..], 0..) |*byte, i| byte.* ^= mask[i % 4];
    return .{ .fin = header[0] & 128 != 0, .opcode = header[0] & 15 };
}

/// The next whole message, or null once the client closes.
fn receiveMessage(connection: *Connection, arena: Allocator) !?[]const u8 {
    var message: std.ArrayList(u8) = .empty;
    while (true) {
        const start = message.items.len;
        const frame = try receiveFrame(connection, &message, arena);
        switch (frame.opcode) {
            8 => return null,
            9 => try sendFrame(connection, 0x8a, message.items[start..]),
            0, 1, 2 => if (frame.fin) return message.items else continue,
            else => {},
        }
        message.shrinkRetainingCapacity(start);
    }
}

/// The FIDO transport test's server. /fido/echo answers each binary message
/// in two frames; /fido/text sends text where binary is expected,
/// /fido/missing-protocol leaves out the fido.cable protocol and
/// /fido/redirect redirects, all of which a client must refuse.
fn fido(connection: *Connection, request: *const Request) !void {
    const name = request.path["/fido/".len..];
    if (eql(u8, name, "redirect")) return connection.reply(302, "", "", &.{.{ "Location", "/fido/echo" }});
    const offered = request.header("sec-websocket-protocol") orelse "";
    try upgrade(connection, request, if (!eql(u8, name, "missing-protocol") and eql(u8, offered, "fido.cable")) "fido.cable" else null);
    if (eql(u8, name, "text")) return connection.send("\x81\x04text");
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    while (true) {
        _ = arena.reset(.retain_capacity);
        var payload: std.ArrayList(u8) = .empty;
        const frame = receiveFrame(connection, &payload, arena.allocator()) catch return;
        if (frame.opcode == 8 or payload.items.len > 4096) return;
        if (frame.opcode == 2) {
            const half = payload.items.len / 2;
            try sendFrame(connection, 0x02, payload.items[0..half]);
            try sendFrame(connection, 0x80, payload.items[half..]);
        }
    }
}

// The fake Codex ---------------------------------------------------------------
//
// Each turn searches for the prompt, then answers "**Echo:** <prompt>". A
// prompt containing "slow" keeps streaming until interrupted, "picture" adds
// an image that cannot load, "fail" fails the turn, "crash" ends the process
// mid-turn and "showcase" answers with commentary, a reasoning summary and
// rich Markdown for screenshots. Threads that are not read-only with
// approvals off are refused, so the tests notice a harness that drops them.
//
// Like Codex, it saves a thread once it has a turn, here in
// `fake-codex-threads` under its working directory, so a later process can
// read and resume it.

const codex_showcase =
    \\Read the whole file into memory with `readFileAlloc`, and give it a **size limit**:
    \\
    \\```zig
    \\const std = @import("std");
    \\
    \\pub fn main(init: std.process.Init) !void {
    \\    const text = try std.cwd.readFileAlloc(init.io, "notes.txt", init.gpa, .limited(1 << 20));
    \\    defer init.gpa.free(text);
    \\    std.debug.print("{s}\n", .{text});
    \\}
    \\```
    \\
    \\## Choosing an approach
    \\
    \\| Need | Use | Memory |
    \\|:-----|:----|-------:|
    \\| Whole file | `readFileAlloc` | file size |
    \\| Line by line | `File.Reader` | constant |
    \\
    \\1. Open the directory once and reuse the handle.
    \\2. Always pass a limit, so a huge file cannot exhaust memory:
    \\   - `.limited(n)` stops at *n* bytes
    \\   - `.unlimited` reads everything
    \\3. Free the buffer when you are done.
    \\
    \\> Paths are relative to the directory you opened, not to the process.
    \\
    \\Sources: [Zig standard library](https://ziglang.org/documentation/master/std/) and https://ziglang.org/learn/.
;

const CodexModel = struct { slug: []const u8, name: []const u8, efforts: []const []const u8, default: bool = false, hidden: bool = false };

/// Like Codex's catalog: the workhorse is the default, and Instant (GPT-6
/// Sol) is further down.
const codex_models = [_]CodexModel{
    .{ .slug = "gpt-6.1-sol", .name = "GPT-6.1-Sol", .efforts = &.{ "low", "medium", "high", "xhigh", "max" }, .default = true },
    .{ .slug = "gpt-6-sol", .name = "GPT-6-Sol", .efforts = &.{ "low", "medium", "high", "xhigh" } },
    .{ .slug = "gpt-6-luna", .name = "GPT-6-Luna", .efforts = &.{ "minimal", "low", "medium" } },
    .{ .slug = "gpt-secret", .name = "GPT-Secret", .efforts = &.{ "low", "medium" }, .hidden = true },
};

const CodexModelJson = struct {
    id: []const u8,
    model: []const u8,
    displayName: []const u8,
    description: []const u8,
    hidden: bool,
    isDefault: bool,
    supportedReasoningEfforts: []const struct { reasoningEffort: []const u8, description: []const u8 },
    defaultReasoningEffort: []const u8,
};

const json_empty_list: [0]i32 = .{};
const json_empty_object = struct {}{};

/// One Codex process: over stdin and stdout, or over a WebSocket for the
/// JavaScript suites, where each connection is one process.
const CodexSession = struct {
    lock: Io.Mutex = .init,
    /// Directory of saved threads.
    store: []const u8,
    /// The WebSocket, or null for stdout.
    connection: ?*Connection = null,
    closed: bool = false,
    references: std.atomic.Value(u32) = .init(1),
    /// Thread ids and originators, which live as long as the session.
    arena: std.heap.ArenaAllocator,
    originator: []const u8 = "",
    /// This Codex cannot say what its configuration is.
    unreadable: bool = false,
    loaded: std.StringHashMapUnmanaged([]const u8) = .empty,
    interrupted: std.StringHashMapUnmanaged(void) = .empty,

    fn release(session: *CodexSession) void {
        if (session.references.fetchSub(1, .acq_rel) != 1) return;
        session.arena.deinit();
        gpa.destroy(session);
    }

    /// Passes output on, with the lock held: to stdout or stderr, or as a
    /// WebSocket message {"stdout"|"stderr": text}.
    fn emit(session: *CodexSession, stream: enum { stdout, stderr }, text: []const u8) void {
        const connection = session.connection orelse return writeFd(if (stream == .stdout) 1 else 2, text) catch {};
        if (session.closed) return;
        const message = switch (stream) {
            .stdout => std.json.Stringify.valueAlloc(gpa, .{ .stdout = text }, .{}),
            .stderr => std.json.Stringify.valueAlloc(gpa, .{ .stderr = text }, .{}),
        } catch return;
        defer gpa.free(message);
        sendFrame(connection, 0x81, message) catch {
            session.closed = true;
        };
    }

    fn send(session: *CodexSession, message: anytype) void {
        var line: Io.Writer.Allocating = .init(gpa);
        defer line.deinit();
        std.json.Stringify.value(message, .{}, &line.writer) catch return;
        line.writer.writeByte('\n') catch return;
        session.lock.lockUncancelable(io);
        defer session.lock.unlock(io);
        session.emit(.stdout, line.written());
    }

    fn notify(session: *CodexSession, method: []const u8, params: anytype) void {
        session.send(.{ .method = method, .params = params });
    }

    fn fail(session: *CodexSession, id: Value, code: i32, message: []const u8) void {
        session.send(.{ .id = id, .@"error" = .{ .code = code, .message = message } });
    }

    /// Ends the process mid-turn: the process itself, or for a WebSocket the
    /// connection, after a last message {"exit": 3}.
    fn crash(session: *CodexSession) void {
        session.lock.lockUncancelable(io);
        defer session.lock.unlock(io);
        session.emit(.stderr, "fake codex crashed on purpose\n");
        const connection = session.connection orelse std.process.exit(3);
        if (session.closed) return;
        const message = std.json.Stringify.valueAlloc(gpa, .{ .exit = 3 }, .{}) catch return;
        defer gpa.free(message);
        sendFrame(connection, 0x81, message) catch {};
        session.closed = true;
        _ = c.shutdown(connection.fd, c.SHUT.RDWR);
    }

    fn isInterrupted(session: *CodexSession, turn: []const u8) bool {
        session.lock.lockUncancelable(io);
        defer session.lock.unlock(io);
        return session.interrupted.contains(turn);
    }

    /// Saves `turn` into its thread's file, replacing an earlier version.
    fn record(session: *CodexSession, thread: []const u8, turn: anytype) void {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const value = toValue(arena, turn) catch return;
        const turn_id = jsonText(jsonField(value, "id")) orelse "";
        session.lock.lockUncancelable(io);
        defer session.lock.unlock(io);
        if (!plainName(thread)) return;
        const entry = codexSaved(arena, session.store, thread);
        var turns: std.ArrayList(Value) = .empty;
        if (entry) |saved| for (jsonItems(jsonField(saved, "turns"))) |old| {
            if (!eql(u8, jsonText(jsonField(old, "id")) orelse "", turn_id)) turns.append(arena, old) catch return;
        };
        turns.append(arena, value) catch return;
        const id: Value = if (entry) |saved| jsonField(saved, "id") orelse .null else .{ .string = thread };
        const originator: Value = if (entry) |saved| jsonField(saved, "originator") orelse .null else .{ .string = session.loaded.get(thread) orelse session.originator };
        const text = std.json.Stringify.valueAlloc(arena, .{ .id = id, .originator = originator, .turns = turns.items }, .{}) catch return;
        cwd.createDirPath(io, session.store) catch return;
        const path = std.fmt.allocPrint(arena, "{s}/{s}.json", .{ session.store, thread }) catch return;
        cwd.writeFile(io, .{ .sub_path = path, .data = text }) catch return;
    }
};

/// A saved thread, or null. Ids come from clients, so only plain ones name a file.
fn codexSaved(arena: Allocator, store: []const u8, thread: ?[]const u8) ?Value {
    const name = thread orelse return null;
    if (!plainName(name)) return null;
    const path = std.fmt.allocPrint(arena, "{s}/{s}.json", .{ store, name }) catch return null;
    const text = cwd.readFileAlloc(io, path, arena, .limited(16 << 20)) catch return null;
    const value = std.json.parseFromSliceLeaky(Value, arena, text, .{}) catch return null;
    return if (value == .object) value else null;
}

fn codexRestricted(params: Value) bool {
    return eql(u8, jsonText(jsonField(params, "sandbox")) orelse "", "read-only") and
        eql(u8, jsonText(jsonField(params, "approvalPolicy")) orelse "", "never") and
        !eql(u8, jsonText(jsonField(params, "cwd")) orelse "", "") and
        jsonField(params, "ephemeral") == null and codexToolsOff(params);
}

/// Whether a thread's settings turn off both MCP servers this Codex has, in
/// the one form that can: Codex reads the key "mcp_servers.odd.tools.enabled"
/// as a server `odd` and refuses the thread.
fn codexToolsOff(params: Value) bool {
    const config = jsonField(params, "config");
    if (config == null or config.? != .object) return false;
    for (config.?.object.keys()) |key| {
        if (std.mem.startsWith(u8, key, "mcp_servers.")) return false;
    }
    for ([_][]const u8{ "fake-tools", "odd.tools" }) |server| {
        const enabled = jsonField(jsonField(jsonField(config, "mcp_servers"), server), "enabled") orelse return false;
        if (enabled != .bool or enabled.bool) return false;
    }
    return true;
}

fn codexStdio() !void {
    const session = try gpa.create(CodexSession);
    session.* = .{ .store = "fake-codex-threads", .arena = .init(gpa) };
    var lines: Lines = .{};
    var chunk: [16 * 1024]u8 = undefined;
    while (true) {
        const received = try readFd(0, &chunk);
        if (received == 0) return; // Like Codex, stop with stdin.
        try lines.push(chunk[0..received]);
        while (lines.next()) |line| codexHandle(session, line);
    }
}

/// The JavaScript suites' stand-in for starting a Codex process: the client
/// sends stdin as text messages and receives {"stdout"|"stderr": text} and
/// {"exit": code}. `workspace` names the working directory, and
/// `config=unreadable` makes this Codex fail to read its configuration.
fn codexWebSocket(connection: *Connection, request: *const Request, arena: Allocator) !void {
    const store = (try codexWorkspaceStore(arena, request.param(arena, "workspace") orelse "")) orelse return connection.reply(400, "text/plain", "Bad workspace\n", &.{});
    try upgrade(connection, request, null);
    const session = try gpa.create(CodexSession);
    session.* = .{ .store = undefined, .connection = connection, .arena = .init(gpa), .unreadable = eql(u8, request.param(arena, "config") orelse "", "unreadable") };
    session.store = try session.arena.allocator().dupe(u8, store);
    defer {
        session.lock.lockUncancelable(io);
        session.closed = true;
        session.lock.unlock(io);
        session.release();
    }
    var lines: Lines = .{};
    defer lines.deinit();
    var message_arena: std.heap.ArenaAllocator = .init(gpa);
    defer message_arena.deinit();
    while (true) {
        _ = message_arena.reset(.retain_capacity);
        const message = (receiveMessage(connection, message_arena.allocator()) catch return) orelse return;
        try lines.push(message);
        while (lines.next()) |line| codexHandle(session, line);
    }
}

/// Lets a JavaScript suite leave a thread for a later process to find, as
/// another Codex client would.
fn codexSeed(connection: *Connection, request: *const Request, arena: Allocator) !void {
    const store = (try codexWorkspaceStore(arena, request.param(arena, "workspace") orelse "")) orelse return connection.reply(400, "text/plain", "Bad workspace\n", &.{});
    const thread = request.param(arena, "id") orelse "";
    if (!plainName(thread)) return connection.reply(400, "text/plain", "Bad thread\n", &.{});
    try cwd.createDirPath(io, store);
    try cwd.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/{s}.json", .{ store, thread }), .data = request.body });
    return connection.reply(204, "", "", &.{});
}

/// Where WebSocket clients' workspaces keep their threads: a directory of
/// its own while JavaScript suites run, removed when they finish.
var codex_workspaces: ?[]const u8 = null;

/// A workspace's saved threads.
fn codexWorkspaceStore(arena: Allocator, workspace: []const u8) !?[]const u8 {
    if (!plainName(workspace)) return null;
    if (codex_workspaces) |root| return try std.fmt.allocPrint(arena, "{s}/{s}/fake-codex-threads", .{ root, workspace });
    return try std.fmt.allocPrint(arena, "{s}/origami-fixture/{s}/fake-codex-threads", .{ temporaryRoot(), workspace });
}

fn codexHandle(session: *CodexSession, line: []const u8) void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    codexRequest(session, arena_state.allocator(), line) catch {};
}

fn codexRequest(session: *CodexSession, arena: Allocator, line: []const u8) !void {
    const request = std.json.parseFromSliceLeaky(Value, arena, line, .{}) catch return;
    const method = jsonText(jsonField(request, "method")) orelse "";
    const params: Value = jsonField(request, "params") orelse .{ .object = .empty };
    const id: Value = jsonField(request, "id") orelse .null;
    const lasting = session.arena.allocator();

    if (eql(u8, method, "initialize")) {
        const originator = jsonText(jsonField(jsonField(params, "clientInfo"), "name")) orelse "";
        session.lock.lockUncancelable(io);
        session.originator = lasting.dupe(u8, originator) catch "";
        session.lock.unlock(io);
        return session.send(.{ .id = id, .result = .{ .userAgent = "fake-codex/0", .codexHome = "/tmp", .platformFamily = "unix", .platformOs = "macos" } });
    }
    if (eql(u8, method, "config/read")) {
        if (session.unreadable) return session.fail(id, -32603, "the fake configuration is unreadable");
        return session.send(.{ .id = id, .result = .{ .config = .{ .mcp_servers = .{ .@"fake-tools" = .{ .command = "true" }, .@"odd.tools" = .{ .command = "true" } } } } });
    }
    if (eql(u8, method, "model/list")) {
        // One model a page, so that a reader which stops at the first page is noticed.
        const start = jsonCursor(jsonField(params, "cursor"));
        const hidden = jsonTrue(jsonField(params, "includeHidden"));
        var shown: [codex_models.len]CodexModelJson = undefined;
        var count: usize = 0;
        for (codex_models) |model| {
            if (model.hidden and !hidden) continue;
            const efforts = try arena.alloc(@typeInfo(@FieldType(CodexModelJson, "supportedReasoningEfforts")).pointer.child, model.efforts.len);
            for (efforts, model.efforts) |*effort, name| effort.* = .{ .reasoningEffort = name, .description = name };
            shown[count] = .{ .id = model.slug, .model = model.slug, .displayName = model.name, .description = model.name, .hidden = model.hidden, .isDefault = model.default, .supportedReasoningEfforts = efforts, .defaultReasoningEffort = model.efforts[1] };
            count += 1;
        }
        const next: ?[]const u8 = if (start + 1 < count) try std.fmt.allocPrint(arena, "{d}", .{start + 1}) else null;
        return session.send(.{ .id = id, .result = .{ .data = shown[@min(start, count)..@min(start + 1, count)], .nextCursor = next } });
    }
    if (eql(u8, method, "thread/start")) {
        if (!codexRestricted(params)) return session.fail(id, -32600, "thread/start must be read-only with approvals off and no MCP servers");
        const thread = try uuid(lasting);
        session.lock.lockUncancelable(io);
        session.loaded.put(lasting, thread, session.originator) catch {};
        session.lock.unlock(io);
        return session.send(.{ .id = id, .result = .{ .thread = .{ .id = thread } } });
    }
    if (eql(u8, method, "thread/read")) {
        const thread = jsonText(jsonField(params, "threadId"));
        if (codexSaved(arena, session.store, thread)) |entry| return session.send(.{ .id = id, .result = .{ .thread = .{ .id = jsonField(entry, "id"), .originator = jsonField(entry, "originator") } } });
        session.lock.lockUncancelable(io);
        const originator = if (thread) |name| session.loaded.get(name) else null;
        session.lock.unlock(io);
        if (originator) |name| return session.send(.{ .id = id, .result = .{ .thread = .{ .id = thread.?, .originator = name } } });
        return session.fail(id, -32600, try std.fmt.allocPrint(arena, "thread not loaded: {s}", .{thread orelse "None"}));
    }
    if (eql(u8, method, "thread/turns/list")) {
        // Two turns a page, so that a reader which stops at the first page is noticed.
        const entry = codexSaved(arena, session.store, jsonText(jsonField(params, "threadId")));
        const turns = jsonItems(if (entry) |saved| jsonField(saved, "turns") else null);
        const start = jsonCursor(jsonField(params, "cursor"));
        const next: ?[]const u8 = if (start + 2 < turns.len) try std.fmt.allocPrint(arena, "{d}", .{start + 2}) else null;
        return session.send(.{ .id = id, .result = .{ .data = turns[@min(start, turns.len)..@min(start + 2, turns.len)], .nextCursor = next } });
    }
    if (eql(u8, method, "thread/resume")) {
        const refusal = "thread/resume needs a saved thread, read-only with approvals off and no MCP servers";
        const entry = codexSaved(arena, session.store, jsonText(jsonField(params, "threadId"))) orelse return session.fail(id, -32600, refusal);
        if (!codexRestricted(params)) return session.fail(id, -32600, refusal);
        const thread = jsonText(jsonField(entry, "id")) orelse return session.fail(id, -32600, refusal);
        const originator = try lasting.dupe(u8, jsonText(jsonField(entry, "originator")) orelse "");
        const name = try lasting.dupe(u8, thread);
        session.lock.lockUncancelable(io);
        session.loaded.put(lasting, name, originator) catch {};
        session.lock.unlock(io);
        return session.send(.{ .id = id, .result = .{ .thread = .{ .id = thread } } });
    }
    if (eql(u8, method, "thread/unsubscribe")) {
        // Codex keeps taking turns for a thread it no longer reports on;
        // refusing them here shows up a client that forgets to resume.
        const thread = jsonText(jsonField(params, "threadId")) orelse "";
        session.lock.lockUncancelable(io);
        const known = session.loaded.remove(thread);
        session.lock.unlock(io);
        return session.send(.{ .id = id, .result = .{ .status = if (known) "unsubscribed" else "notSubscribed" } });
    }
    if (eql(u8, method, "turn/start")) {
        const thread = jsonText(jsonField(params, "threadId")) orelse "";
        session.lock.lockUncancelable(io);
        const known = session.loaded.contains(thread);
        session.lock.unlock(io);
        if (!known) return session.fail(id, -32600, try std.fmt.allocPrint(arena, "thread not loaded: {s}", .{thread}));
        const model = jsonText(jsonField(params, "model"));
        if (jsonField(params, "model") != null and jsonField(params, "model").? != .null) {
            const effort = jsonText(jsonField(params, "effort"));
            const allowed = for (codex_models) |entry| {
                if (eql(u8, entry.slug, model orelse "")) break for (entry.efforts) |name| {
                    if (eql(u8, name, effort orelse "")) break true;
                } else false;
            } else false;
            if (!allowed) return session.fail(id, -32600, try std.fmt.allocPrint(arena, "unknown model or effort: {s} {s}", .{ model orelse "None", effort orelse "None" }));
        }
        const prompt = jsonText(jsonField(jsonIndex(jsonField(params, "input"), 0), "text")) orelse "";
        const turn = try gpa.create(CodexTurn);
        turn.* = .{ .session = session, .thread = undefined, .id = undefined, .prompt = undefined, .arena = .init(gpa) };
        const owned = turn.arena.allocator();
        turn.thread = try owned.dupe(u8, thread);
        turn.id = try std.fmt.allocPrint(owned, "turn-{s}", .{try uuid(owned)});
        turn.prompt = try owned.dupe(u8, prompt);
        session.send(.{ .id = id, .result = .{ .turn = .{ .id = turn.id, .status = "inProgress", .items = json_empty_list } } });
        _ = session.references.fetchAdd(1, .monotonic);
        const worker = std.Thread.spawn(.{}, codexRun, .{turn}) catch {
            turn.arena.deinit();
            gpa.destroy(turn);
            session.release();
            return;
        };
        return worker.detach();
    }
    if (eql(u8, method, "turn/interrupt")) {
        const turn = try lasting.dupe(u8, jsonText(jsonField(params, "turnId")) orelse "");
        session.lock.lockUncancelable(io);
        session.interrupted.put(lasting, turn, {}) catch {};
        session.lock.unlock(io);
        return session.send(.{ .id = id, .result = json_empty_object });
    }
    if (id != .null and method.len > 0) return session.fail(id, -32601, try std.fmt.allocPrint(arena, "unsupported: {s}", .{method}));
}

const CodexTurn = struct {
    session: *CodexSession,
    thread: []const u8,
    id: []const u8,
    prompt: []const u8,
    arena: std.heap.ArenaAllocator,
};

fn codexRun(turn: *CodexTurn) void {
    const session = turn.session;
    defer {
        turn.arena.deinit();
        gpa.destroy(turn);
        session.release();
    }
    codexAnswer(session, turn.arena.allocator(), turn.thread, turn.id, turn.prompt) catch {};
}

fn codexAnswer(session: *CodexSession, arena: Allocator, thread: []const u8, turn: []const u8, prompt: []const u8) !void {
    const contains = struct {
        fn f(haystack: []const u8, needle: []const u8) bool {
            return std.mem.indexOf(u8, haystack, needle) != null;
        }
    }.f;
    session.notify("turn/started", .{ .threadId = thread, .turn = .{ .id = turn, .status = "inProgress", .items = json_empty_list } });
    var items: std.ArrayList(Value) = .empty;
    const user = .{ .type = "userMessage", .id = try std.fmt.allocPrint(arena, "{s}-user", .{turn}), .content = .{.{ .type = "text", .text = prompt, .text_elements = json_empty_list }} };
    session.notify("item/started", .{ .item = user, .threadId = thread, .turnId = turn });
    session.notify("item/completed", .{ .item = user, .threadId = thread, .turnId = turn });
    try items.append(arena, try toValue(arena, user));
    session.record(thread, .{ .id = turn, .status = "inProgress", .@"error" = @as(?u8, null), .items = items.items });
    const search_id = try std.fmt.allocPrint(arena, "{s}-search", .{turn});
    session.notify("item/started", .{ .item = .{ .type = "webSearch", .id = search_id, .query = "", .action = @as(?u8, null) }, .threadId = thread, .turnId = turn });
    const search = .{ .type = "webSearch", .id = search_id, .query = prompt, .action = .{ .type = "search", .query = prompt } };
    session.notify("item/completed", .{ .item = search, .threadId = thread, .turnId = turn });
    try items.append(arena, try toValue(arena, search));
    if (contains(prompt, "crash")) return session.crash();
    if (contains(prompt, "fail")) {
        const failure = .{ .message = "The fake agent failed." };
        session.record(thread, .{ .id = turn, .status = "failed", .@"error" = failure, .items = items.items });
        return session.notify("turn/completed", .{ .threadId = thread, .turn = .{ .id = turn, .status = "failed", .@"error" = failure, .items = json_empty_list } });
    }
    const showcase = contains(prompt, "showcase");
    if (showcase) {
        const note_id = try std.fmt.allocPrint(arena, "{s}-note", .{turn});
        session.notify("item/started", .{ .item = .{ .type = "agentMessage", .id = note_id, .text = "", .phase = "commentary" }, .threadId = thread, .turnId = turn });
        const note = .{ .type = "agentMessage", .id = note_id, .text = "I'll check the standard library documentation.", .phase = "commentary" };
        session.notify("item/completed", .{ .item = note, .threadId = thread, .turnId = turn });
        try items.append(arena, try toValue(arena, note));
        const thought_id = try std.fmt.allocPrint(arena, "{s}-thought", .{turn});
        session.notify("item/started", .{ .item = .{ .type = "reasoning", .id = thought_id, .summary = json_empty_list, .content = json_empty_list }, .threadId = thread, .turnId = turn });
        const summary = "**Comparing the options**\n\nReading everything at once is simplest; a reader keeps memory flat.";
        session.notify("item/reasoning/summaryTextDelta", .{ .threadId = thread, .turnId = turn, .itemId = thought_id, .delta = summary, .summaryIndex = 0 });
        const thought = .{ .type = "reasoning", .id = thought_id, .summary = .{summary}, .content = json_empty_list };
        session.notify("item/completed", .{ .item = thought, .threadId = thread, .turnId = turn });
        try items.append(arena, try toValue(arena, thought));
    }
    const message_id = try std.fmt.allocPrint(arena, "{s}-answer", .{turn});
    session.notify("item/started", .{ .item = .{ .type = "agentMessage", .id = message_id, .text = "", .phase = "final_answer" }, .threadId = thread, .turnId = turn });
    var pieces: std.ArrayList([]const u8) = .empty;
    if (showcase) {
        var lines = std.mem.splitScalar(u8, codex_showcase, '\n');
        while (lines.next()) |line| try pieces.append(arena, try std.fmt.allocPrint(arena, "{s}\n", .{line}));
    } else {
        try pieces.append(arena, "**Echo:** ");
        var words = std.mem.tokenizeAny(u8, prompt, " \t\r\n\x0b\x0c");
        while (words.next()) |word| try pieces.append(arena, try std.fmt.allocPrint(arena, "{s} ", .{word}));
    }
    if (contains(prompt, "picture")) try pieces.append(arena, "![Broken](https://127.0.0.1:9/missing.png)");
    var answer: std.ArrayList(u8) = .empty;
    var status: []const u8 = "completed";
    if (contains(prompt, "slow")) {
        // At least one tick, however early the interrupt arrives; at most 20 s.
        var ticks: usize = 0;
        while (ticks == 0 or (!session.isInterrupted(turn) and ticks < 400)) : (ticks += 1) {
            try answer.appendSlice(arena, "tick ");
            session.notify("item/agentMessage/delta", .{ .threadId = thread, .turnId = turn, .itemId = message_id, .delta = "tick " });
            sleep(50);
        }
        status = "interrupted";
    } else for (pieces.items) |piece| {
        try answer.appendSlice(arena, piece);
        session.notify("item/agentMessage/delta", .{ .threadId = thread, .turnId = turn, .itemId = message_id, .delta = piece });
        sleep(2);
    }
    const message = .{ .type = "agentMessage", .id = message_id, .text = std.mem.trimEnd(u8, answer.items, " \t\r\n\x0b\x0c"), .phase = "final_answer" };
    session.notify("item/completed", .{ .item = message, .threadId = thread, .turnId = turn });
    try items.append(arena, try toValue(arena, message));
    session.record(thread, .{ .id = turn, .status = status, .@"error" = @as(?u8, null), .items = items.items });
    session.notify("turn/completed", .{ .threadId = thread, .turn = .{ .id = turn, .status = status, .@"error" = @as(?u8, null), .items = json_empty_list } });
}

/// Splits a byte stream into lines.
const Lines = struct {
    data: std.ArrayList(u8) = .empty,
    start: usize = 0,

    fn push(lines: *Lines, bytes: []const u8) !void {
        const unread = lines.data.items.len - lines.start;
        std.mem.copyForwards(u8, lines.data.items[0..unread], lines.data.items[lines.start..]);
        lines.data.shrinkRetainingCapacity(unread);
        lines.start = 0;
        try lines.data.appendSlice(gpa, bytes);
    }

    fn next(lines: *Lines) ?[]const u8 {
        const rest = lines.data.items[lines.start..];
        const end = std.mem.indexOfScalar(u8, rest, '\n') orelse return null;
        lines.start += end + 1;
        return rest[0..end];
    }

    fn deinit(lines: *Lines) void {
        lines.data.deinit(gpa);
    }
};

// The extension runtime test ---------------------------------------------------

/// Runs test/extensions/runtime.m, built by build.zig as `program`, against a
/// disposable copy of the test extension, with a local page to visit, then
/// removes the WebKit data it leaves behind. `--tap` also listens to the
/// test's own sound for a minute; macOS may ask whether the app that started
/// the test may record system audio. Returns the program's exit code.
fn extensionRuntime(environ: *std.process.Environ.Map, program: []const u8, options: []const [:0]const u8) !u8 {
    var tap = false;
    for (options) |option| {
        if (!eql(u8, option, "--tap")) usage();
        tap = true;
    }
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try temporaryDirectory(arena, "origami-runtime");
    defer cwd.deleteTree(io, root) catch {};
    const fixture = try std.fs.path.join(arena, &.{ root, "fixture" });
    const profile = try std.fs.path.join(arena, &.{ root, "profile" });
    try copyTree("test/extensions/fixture", fixture);
    try prepareTestExtension(arena, fixture);

    const server = try arena.create(Server);
    server.* = try .listen(extensionPage, null);
    (try std.Thread.spawn(.{}, Server.run, .{server})).detach();
    var child_environ = try environ.clone(arena);
    _ = child_environ.swapRemove("ORIGAMI_TEST_TAP");
    if (tap) try child_environ.put("ORIGAMI_TEST_TAP", "1");
    const visit = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{server.port});
    var child = try std.process.spawn(io, .{ .argv = &.{ program, profile, fixture, visit }, .environ_map = &child_environ });
    var finished: std.atomic.Value(bool) = .init(false);
    (try std.Thread.spawn(.{}, watchdog, .{ child.id.?, @as(u32, if (tap) 360 else 180), &finished })).detach();
    const term = try child.wait(io);
    finished.store(true, .release);
    removeWebKitData(arena, environ, program, profile);
    return switch (term) {
        .exited => |code| code,
        else => 1,
    };
}

/// The test extension with every API the runtime test exercises, and the
/// regression probes wired into its background worker and popup.
fn prepareTestExtension(arena: Allocator, fixture: []const u8) !void {
    var dir = try cwd.openDir(io, fixture, .{});
    defer dir.close(io);
    var manifest = try std.json.parseFromSliceLeaky(Value, arena, try dir.readFileAlloc(io, "manifest.json", arena, .limited(1 << 20)), .{});
    try manifest.object.put(arena, "options_ui", try toValue(arena, .{ .page = "popup.html", .open_in_tab = true }));
    const permissions = &manifest.object.getPtr("permissions").?.array;
    for ([_][]const u8{ "contextMenus", "cookies", "sidePanel", "identity", "offscreen", "idle", "system.display", "notifications", "tabCapture" }) |name| try permissions.append(.{ .string = name });
    try manifest.object.getPtr("host_permissions").?.array.append(.{ .string = "https://cookies.example.test/*" });
    try manifest.object.put(arena, "side_panel", try toValue(arena, .{ .default_path = "popup.html" }));
    try manifest.object.put(arena, "web_accessible_resources", try toValue(arena, .{.{ .resources = .{ "popup.html", "popup.js" }, .matches = .{"http://127.0.0.1/*"} }}));
    try dir.writeFile(io, .{ .sub_path = "manifest.json", .data = try std.json.Stringify.valueAlloc(arena, manifest, .{}) });

    const listener = "browser.runtime.onMessage.addListener(async (message) => {";
    const background = try std.mem.replaceOwned(u8, arena, try dir.readFileAlloc(io, "background.js", arena, .limited(1 << 22)), listener, listener ++
        "\n  if (typeof message === \"string\" && message.startsWith(\"regression-\")) return (await compatRegressionMessage(message)) ?? runtimeRegressionMessage(message);");
    var worker: Io.Writer.Allocating = .init(arena);
    try worker.writer.writeAll(background);
    for ([_][]const u8{ "runtime-regressions.js", "cookie-regressions.js", "compat-regressions.js" }) |name| {
        try worker.writer.writeByte('\n');
        try worker.writer.writeAll(try dir.readFileAlloc(io, name, arena, .limited(1 << 22)));
    }
    try dir.writeFile(io, .{ .sub_path = "background.js", .data = worker.written() });
    const popup = try std.mem.concat(arena, u8, &.{ try dir.readFileAlloc(io, "popup.js", arena, .limited(1 << 22)), "\n", try dir.readFileAlloc(io, "runtime-popup-regressions.js", arena, .limited(1 << 22)) });
    try dir.writeFile(io, .{ .sub_path = "popup.js", .data = popup });
}

fn extensionPage(connection: *Connection, _: *const Request, _: Allocator) !void {
    return page(connection, "<!doctype html><html><head><title>Fixture</title></head><body>Original local fixture</body></html>");
}

fn watchdog(pid: std.process.Child.Id, limit_seconds: u32, finished: *std.atomic.Value(bool)) void {
    for (0..limit_seconds * 10) |_| {
        if (finished.load(.acquire)) return;
        sleep(100);
    }
    if (finished.load(.acquire)) return;
    std.debug.print("extension runtime: no result after {d} s, stopping it\n", .{limit_seconds});
    _ = c.kill(pid, c.SIG.KILL);
}

/// WebKit keeps the extension controller's data and its website data outside
/// the profile, under ~/Library/WebKit/<program name>. The test records the
/// two identifiers it used; remove only those.
fn removeWebKitData(arena: Allocator, environ: *std.process.Environ.Map, program: []const u8, profile: []const u8) void {
    const cleanup = std.fs.path.join(arena, &.{ profile, "lifecycle-cleanup.json" }) catch return;
    const owned = std.json.parseFromSliceLeaky(Value, arena, cwd.readFileAlloc(io, cleanup, arena, .limited(1 << 16)) catch return, .{}) catch return;
    const home = environ.get("HOME") orelse return;
    const kinds = [_]struct { []const u8, []const u8, bool }{ .{ "controller", "WebExtensions", true }, .{ "website", "WebsiteDataStore", false } };
    for (kinds) |kind| {
        const identifier = jsonText(jsonField(owned, kind[0])) orelse continue;
        if (!isUuid(identifier)) continue;
        const name = (if (kind[2]) std.ascii.allocUpperString(arena, identifier) else std.ascii.allocLowerString(arena, identifier)) catch return;
        const target = std.fs.path.join(arena, &.{ home, "Library/WebKit", std.fs.path.basename(program), kind[1], name }) catch return;
        cwd.deleteTree(io, target) catch {};
    }
}

fn isUuid(text: []const u8) bool {
    if (text.len != 36) return false;
    for (text, 0..) |char, i| {
        const dash = i == 8 or i == 13 or i == 18 or i == 23;
        if (if (dash) char != '-' else !std.ascii.isHex(char)) return false;
    }
    return true;
}

// JavaScript suites in a web view ----------------------------------------------
//
// test/runner.html runs the suites with test/harness.js, which posts each
// result here. A test that never ends is cut off by the harness; a page that
// stops reporting altogether, by the watchdog.

var harness_active = false;
var harness_lock: Io.Mutex = .init;
var harness_count: u32 = 0;
var harness_failed: u32 = 0;
var harness_heard: std.atomic.Value(u32) = .init(0);

fn javascriptSuites(suites: []const [:0]const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    const arena = arena_state.allocator();
    codex_workspaces = try temporaryDirectory(arena, "origami-agent-workspaces");
    harness_active = true;
    const server = try arena.create(Server);
    server.* = try .listen(website, null);
    (try std.Thread.spawn(.{}, Server.run, .{server})).detach();
    var url: Allocating = .init(arena);
    try url.writer.print("http://127.0.0.1:{d}/test/runner.html", .{server.port});
    for (suites, 0..) |suite, i| try url.writer.print("{s}suite={s}", .{ if (i == 0) "?" else "&", suite });
    (try std.Thread.spawn(.{}, harnessWatchdog, .{})).detach();
    try showInWebView(try url.toOwnedSliceSentinel(0));
}

/// /harness/log, /harness/report {name, ok, error} and /harness/done, whose
/// body is empty or why the suites could not run.
fn harnessReport(connection: *Connection, request: *const Request) !void {
    _ = harness_heard.fetchAdd(1, .monotonic);
    var text: Allocating = .init(gpa);
    defer text.deinit();
    const out = &text.writer;
    harness_lock.lockUncancelable(io);
    defer harness_lock.unlock(io);
    const kind = request.path["/harness/".len..];
    if (eql(u8, kind, "log")) {
        var lines = std.mem.splitScalar(u8, request.body, '\n');
        while (lines.next()) |line| try out.print("# {s}\n", .{line});
    } else if (eql(u8, kind, "report")) {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const result = try std.json.parseFromSliceLeaky(struct { name: []const u8, ok: bool, @"error": []const u8 }, arena_state.allocator(), request.body, .{});
        harness_count += 1;
        if (!result.ok) harness_failed += 1;
        try out.print("{s} {d} - {s}\n", .{ if (result.ok) "ok" else "not ok", harness_count, result.name });
        var lines = std.mem.splitScalar(u8, result.@"error", '\n');
        if (!result.ok) while (lines.next()) |line| try out.print("    {s}\n", .{line});
    } else if (eql(u8, kind, "done")) {
        if (request.body.len > 0) try out.print("Bail out! {s}\n", .{request.body});
        try out.print("1..{d}\n# {d} passed, {d} failed\n", .{ harness_count, harness_count - harness_failed, harness_failed });
        try writeFd(1, text.written());
        connection.reply(204, "", "", &.{}) catch {};
        harnessExit(if (request.body.len > 0 or harness_failed > 0 or harness_count == 0) 1 else 0);
    }
    try writeFd(1, text.written());
    return connection.reply(204, "", "", &.{});
}

fn harnessExit(code: u8) noreturn {
    if (codex_workspaces) |root| cwd.deleteTree(io, root) catch {};
    std.process.exit(code);
}

/// Each test has 30 s; a minute without word from the page means it is stuck.
fn harnessWatchdog() void {
    var last: u32 = 0;
    while (true) {
        sleep(60_000);
        const heard = harness_heard.load(.monotonic);
        if (heard != last) {
            last = heard;
            continue;
        }
        std.debug.print("Bail out! The test page has not reported for a minute.\n", .{});
        harnessExit(1);
    }
}

const ObjcId = ?*anyopaque;
const NSRect = extern struct { x: f64, y: f64, width: f64, height: f64 };

/// The Objective-C runtime, found once WebKit has loaded it.
var objc: struct {
    msgSend: *const anyopaque,
    getClass: *const fn ([*:0]const u8) callconv(.c) ObjcId,
    registerName: *const fn ([*:0]const u8) callconv(.c) ObjcId,
    allocateClassPair: *const fn (ObjcId, [*:0]const u8, usize) callconv(.c) ObjcId,
    registerClassPair: *const fn (ObjcId) callconv(.c) void,
    addMethod: *const fn (ObjcId, ObjcId, *const anyopaque, [*:0]const u8) callconv(.c) bool,
} = undefined;

fn objcSymbol(comptime T: type, name: [*:0]const u8) !T {
    const everywhere: ?*anyopaque = @ptrFromInt(@as(usize, @bitCast(@as(isize, -2)))); // RTLD_DEFAULT
    return @ptrCast(@alignCast(c.dlsym(everywhere, name) orelse return error.MissingObjcRuntime));
}

/// [receiver selector:args...], with `args` of the method's exact types.
fn send(comptime Return: type, receiver: ObjcId, selector: [*:0]const u8, args: anytype) Return {
    const types = comptime @typeInfo(@TypeOf(args)).@"struct".field_types;
    const name = objc.registerName(selector);
    return switch (types.len) {
        0 => @as(*const fn (ObjcId, ObjcId) callconv(.c) Return, @ptrCast(@alignCast(objc.msgSend)))(receiver, name),
        1 => @as(*const fn (ObjcId, ObjcId, types[0]) callconv(.c) Return, @ptrCast(@alignCast(objc.msgSend)))(receiver, name, args[0]),
        2 => @as(*const fn (ObjcId, ObjcId, types[0], types[1]) callconv(.c) Return, @ptrCast(@alignCast(objc.msgSend)))(receiver, name, args[0], args[1]),
        4 => @as(*const fn (ObjcId, ObjcId, types[0], types[1], types[2], types[3]) callconv(.c) Return, @ptrCast(@alignCast(objc.msgSend)))(receiver, name, args[0], args[1], args[2], args[3]),
        else => @compileError("no send for this many arguments"),
    };
}

fn objcClass(name: [*:0]const u8) ObjcId {
    return objc.getClass(name);
}

fn nsString(text: [*:0]const u8) ObjcId {
    return send(ObjcId, objcClass("NSString"), "stringWithUTF8String:", .{text});
}

fn windowVisible(_: ObjcId, _: ObjcId) callconv(.c) bool {
    return true;
}

fn windowOcclusion(_: ObjcId, _: ObjcId) callconv(.c) usize {
    return 2; // NSWindowOcclusionStateVisible
}

/// Opens `url` in a web view and runs the app until the harness exits.
/// The window is never put on screen, but tells WebKit it is visible, so
/// that the page's timers run at full speed. Nothing is stored on disk.
fn showInWebView(url: [:0]const u8) !void {
    if (c.dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", .{ .LAZY = true, .GLOBAL = true }) == null) return error.MissingWebKit;
    objc = .{
        .msgSend = try objcSymbol(*const anyopaque, "objc_msgSend"),
        .getClass = try objcSymbol(@FieldType(@TypeOf(objc), "getClass"), "objc_getClass"),
        .registerName = try objcSymbol(@FieldType(@TypeOf(objc), "registerName"), "sel_registerName"),
        .allocateClassPair = try objcSymbol(@FieldType(@TypeOf(objc), "allocateClassPair"), "objc_allocateClassPair"),
        .registerClassPair = try objcSymbol(@FieldType(@TypeOf(objc), "registerClassPair"), "objc_registerClassPair"),
        .addMethod = try objcSymbol(@FieldType(@TypeOf(objc), "addMethod"), "class_addMethod"),
    };
    const app = send(ObjcId, objcClass("NSApplication"), "sharedApplication", .{});
    // No Dock icon, and never the active app.
    _ = send(bool, app, "setActivationPolicy:", .{@as(isize, 2)});
    // App Nap would slow down the timers the tests wait on.
    const process = send(ObjcId, objcClass("NSProcessInfo"), "processInfo", .{});
    _ = send(ObjcId, process, "beginActivityWithOptions:reason:", .{ @as(u64, 0x00FFFFFF | 0xFF00000000), nsString("Running tests.") });

    const configuration = send(ObjcId, send(ObjcId, objcClass("WKWebViewConfiguration"), "alloc", .{}), "init", .{});
    send(void, configuration, "setWebsiteDataStore:", .{send(ObjcId, objcClass("WKWebsiteDataStore"), "nonPersistentDataStore", .{})});
    const preferences = send(ObjcId, configuration, "preferences", .{});
    for ([_][*:0]const u8{ "_setHiddenPageDOMTimerThrottlingEnabled:", "_setHiddenPageDOMTimerThrottlingAutoIncreases:", "_setPageVisibilityBasedProcessSuppressionEnabled:" }) |selector| {
        if (send(bool, preferences, "respondsToSelector:", .{objc.registerName(selector)})) send(void, preferences, selector, .{false});
    }
    const frame: NSRect = .{ .x = 0, .y = 0, .width = 1024, .height = 768 };
    const web_view = send(ObjcId, send(ObjcId, objcClass("WKWebView"), "alloc", .{}), "initWithFrame:configuration:", .{ frame, configuration });

    const window_class = objc.allocateClassPair(objcClass("NSWindow"), "OrigamiFixtureWindow", 0);
    _ = objc.addMethod(window_class, objc.registerName("isVisible"), @ptrCast(&windowVisible), "B@:");
    _ = objc.addMethod(window_class, objc.registerName("occlusionState"), @ptrCast(&windowOcclusion), "Q@:");
    objc.registerClassPair(window_class);
    const borderless: usize = 0;
    const buffered: usize = 2;
    const window = send(ObjcId, send(ObjcId, window_class, "alloc", .{}), "initWithContentRect:styleMask:backing:defer:", .{ frame, borderless, buffered, false });
    send(void, window, "setContentView:", .{web_view});

    const address = send(ObjcId, objcClass("NSURL"), "URLWithString:", .{nsString(url)});
    _ = send(ObjcId, web_view, "loadRequest:", .{send(ObjcId, objcClass("NSURLRequest"), "requestWithURL:", .{address})});
    send(void, app, "run", .{});
}

// Stand-ins for the installer tests -------------------------------------------

/// The fake app's build number. The installer tests make build 2 by rewriting
/// the last character in a copy of this program, which the packager then
/// signs again.
export var app_version = "origami-fixture-app-version=1".*;

/// Origami.app's executable, for the installer tests: it reports its build,
/// then answers each byte on stdin until stdin closes.
fn fakeApp() !void {
    const version: *const volatile [app_version.len]u8 = &app_version;
    const build = version[app_version.len - 1];
    try writeFd(1, &.{ 'r', 'e', 'a', 'd', 'y', '-', build, '\n' });
    var byte: [1]u8 = undefined;
    while (try readFd(0, &byte) == 1) try writeFd(1, &.{ 'r', 'u', 'n', 'n', 'i', 'n', 'g', '-', build, '\n' });
}

/// /usr/bin/codesign, except that it rejects every signature it is asked to
/// verify while ORIGAMI_TEST_CODESIGN_FAILURE=1.
fn codesign(environ: *std.process.Environ.Map, args: []const [:0]const u8) !void {
    if (eql(u8, environ.get("ORIGAMI_TEST_CODESIGN_FAILURE") orelse "", "1") and args.len > 0 and eql(u8, args[0], "--verify")) std.process.exit(65);
    const argv = try gpa.alloc([]const u8, args.len + 1);
    argv[0] = "/usr/bin/codesign";
    for (args, argv[1..]) |arg, *slot| slot.* = arg;
    return std.process.replace(io, .{ .argv = argv });
}

// Small helpers ------------------------------------------------------------------

fn readFd(fd: c.fd_t, buffer: []u8) !usize {
    while (true) {
        const received = c.read(fd, buffer.ptr, buffer.len);
        if (received >= 0) return @intCast(received);
        if (std.posix.errno(received) != .INTR) return error.ReadFailed;
    }
}

fn writeFd(fd: c.fd_t, bytes: []const u8) !void {
    var rest = bytes;
    while (rest.len > 0) {
        const written = c.write(fd, rest.ptr, rest.len);
        if (written < 0) {
            if (std.posix.errno(written) == .INTR) continue;
            return error.WriteFailed;
        }
        rest = rest[@intCast(written)..];
    }
}

fn closeOnExec(fd: c.fd_t) void {
    _ = c.fcntl(fd, c.F.SETFD, @as(c_int, c.FD_CLOEXEC));
}

fn sleep(milliseconds: i64) void {
    io.sleep(.fromMilliseconds(milliseconds), .awake) catch {};
}

fn seconds(count: i64) Io.Timeout {
    return .{ .duration = .{ .raw = .fromSeconds(count), .clock = .awake } };
}

/// Non-empty, letters, digits and dashes, with at least one letter or digit.
fn plainName(name: []const u8) bool {
    var alphanumeric = false;
    for (name) |char| {
        if (std.ascii.isAlphanumeric(char)) alphanumeric = true else if (char != '-') return false;
    }
    return alphanumeric;
}

fn uuid(arena: Allocator) ![]const u8 {
    var bytes: [16]u8 = undefined;
    io.random(&bytes);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = std.fmt.bytesToHex(bytes, .lower);
    return std.fmt.allocPrint(arena, "{s}-{s}-{s}-{s}-{s}", .{ hex[0..8], hex[8..12], hex[12..16], hex[16..20], hex[20..32] });
}

fn temporaryRoot() []const u8 {
    return std.mem.trimEnd(u8, std.mem.span(c.getenv("TMPDIR") orelse "/tmp"), "/");
}

fn temporaryDirectory(arena: Allocator, prefix: []const u8) ![]const u8 {
    var random: [8]u8 = undefined;
    io.random(&random);
    const path = try std.fmt.allocPrint(arena, "{s}/{s}-{s}", .{ temporaryRoot(), prefix, std.fmt.bytesToHex(random, .lower) });
    try cwd.createDirPath(io, path);
    return path;
}

/// Copies a directory of directories and plain files.
fn copyTree(source: []const u8, destination: []const u8) !void {
    var from = try cwd.openDir(io, source, .{ .iterate = true });
    defer from.close(io);
    try cwd.createDirPath(io, destination);
    var to = try cwd.openDir(io, destination, .{});
    defer to.close(io);
    var walker = try from.walk(gpa);
    defer walker.deinit();
    while (try walker.next(io)) |entry| switch (entry.kind) {
        .directory => try to.createDirPath(io, entry.path),
        .file => try from.copyFile(entry.path, to, entry.path, io, .{}),
        else => return error.UnexpectedFileKind,
    };
}

fn jsonField(value: ?Value, name: []const u8) ?Value {
    const object = value orelse return null;
    return if (object == .object) object.object.get(name) else null;
}

fn jsonIndex(value: ?Value, index: usize) ?Value {
    const items = jsonItems(value);
    return if (index < items.len) items[index] else null;
}

fn jsonText(value: ?Value) ?[]const u8 {
    const text = value orelse return null;
    return if (text == .string) text.string else null;
}

fn jsonItems(value: ?Value) []const Value {
    const list = value orelse return &.{};
    return if (list == .array) list.array.items else &.{};
}

fn jsonTrue(value: ?Value) bool {
    const flag = value orelse return false;
    return flag == .bool and flag.bool;
}

/// A page cursor: a number, or a number in a string.
fn jsonCursor(value: ?Value) usize {
    const cursor = value orelse return 0;
    return switch (cursor) {
        .integer => |number| std.math.cast(usize, number) orelse 0,
        .string => |text| std.fmt.parseInt(usize, text, 10) catch 0,
        else => 0,
    };
}

fn toValue(arena: Allocator, value: anytype) !Value {
    return std.json.parseFromSliceLeaky(Value, arena, try std.json.Stringify.valueAlloc(arena, value, .{}), .{ .allocate = .alloc_always });
}

// TLS -----------------------------------------------------------------------------
const tls = std.crypto.tls;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Hmac = std.crypto.auth.hmac.sha2.HmacSha256;
const Hkdf = std.crypto.kdf.hkdf.HkdfSha256;
const Aes = std.crypto.aead.aes_gcm.Aes128Gcm;
const Ecdsa = std.crypto.sign.ecdsa.EcdsaP256Sha256;
const X25519 = std.crypto.dh.X25519;
const expandLabel = tls.hkdfExpandLabel;

/// The certificate and key the server proves itself with.
const TlsIdentity = struct {
    key: Ecdsa.KeyPair,
    /// DER: self-signed X.509 v3 for CN=localhost, naming localhost and
    /// 127.0.0.1, valid from a day ago to a day from now.
    certificate: []const u8,

    fn generate() !TlsIdentity {
        const key = Ecdsa.KeyPair.generate(io);
        var serial: [16]u8 = undefined;
        io.random(&serial);
        serial[0] = (serial[0] & 0x7f) | 0x40; // positive and without a leading zero byte
        const now = std.Io.Timestamp.now(io, .real).toSeconds();
        var not_before: [13]u8 = undefined;
        var not_after: [13]u8 = undefined;
        const ecdsa_with_sha256 = [_]u8{ 0x30, 0x0a, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02 };
        const name = [_]u8{ 0x30, 0x14, 0x31, 0x12, 0x30, 0x10, 0x06, 0x03, 0x55, 0x04, 0x03, 0x0c, 0x09 } ++ "localhost".*;
        const public_key = key.public_key.toUncompressedSec1();

        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const tbs = try derElement(a, 0x30, &.{
            &.{ 0xa0, 0x03, 0x02, 0x01, 0x02 }, // version 3
            try derElement(a, 0x02, &.{&serial}),
            &ecdsa_with_sha256,
            &name,
            try derElement(a, 0x30, &.{ try derElement(a, 0x17, &.{utcTime(&not_before, now - 86400)}), try derElement(a, 0x17, &.{utcTime(&not_after, now + 86400)}) }),
            &name,
            try derElement(a, 0x30, &.{
                // id-ecPublicKey, prime256v1
                &.{ 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07 },
                try derElement(a, 0x03, &.{ &.{0}, &public_key }),
            }),
            try derElement(a, 0xa3, &.{try derElement(a, 0x30, &.{
                // subjectAltName: DNS localhost, IP 127.0.0.1
                try derElement(a, 0x30, &.{ &.{ 0x06, 0x03, 0x55, 0x1d, 0x11 }, try derElement(a, 0x04, &.{try derElement(a, 0x30, &.{ &.{ 0x82, 0x09 }, "localhost", &.{ 0x87, 0x04, 127, 0, 0, 1 } })}) }),
                // extendedKeyUsage: serverAuth
                &.{ 0x30, 0x13, 0x06, 0x03, 0x55, 0x1d, 0x25, 0x04, 0x0c, 0x30, 0x0a, 0x06, 0x08, 0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01 },
            })}),
        });
        var signature: [Ecdsa.Signature.der_encoded_length_max]u8 = undefined;
        const signed = (try key.sign(tbs, null)).toDer(&signature);
        const certificate = try derElement(a, 0x30, &.{ tbs, &ecdsa_with_sha256, try derElement(a, 0x03, &.{ &.{0}, signed }) });
        return .{ .key = key, .certificate = try gpa.dupe(u8, certificate) };
    }
};

/// One DER element: `tag`, its length, then `parts` concatenated.
fn derElement(a: std.mem.Allocator, tag: u8, parts: []const []const u8) ![]u8 {
    var len: usize = 0;
    for (parts) |part| len += part.len;
    var out: std.ArrayList(u8) = .empty;
    try out.append(a, tag);
    if (len < 0x80) {
        try out.append(a, @intCast(len));
    } else if (len < 0x100) {
        try out.appendSlice(a, &.{ 0x81, @intCast(len) });
    } else {
        try out.appendSlice(a, &.{ 0x82, @intCast(len >> 8), @truncate(len) });
    }
    for (parts) |part| try out.appendSlice(a, part);
    return out.items;
}

/// "YYMMDDHHMMSSZ", the UTCTime form X.509 uses for dates before 2050.
fn utcTime(buffer: *[13]u8, timestamp: i64) []const u8 {
    const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(timestamp) };
    const year_day = epoch.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day = epoch.getDaySeconds();
    return std.fmt.bufPrint(buffer, "{d:0>2}{d:0>2}{d:0>2}{d:0>2}{d:0>2}{d:0>2}Z", .{
        year_day.year % 100,   month_day.month.numeric(), month_day.day_index + 1,
        day.getHoursIntoDay(), day.getMinutesIntoHour(),  day.getSecondsIntoMinute(),
    }) catch unreachable;
}

const TlsGroup = enum(u16) { secp256r1 = 0x0017, x25519 = 0x001d };

/// Keys for one direction of traffic. The record number is mixed into the
/// nonce, so it restarts whenever the keys change.
const TlsDirection = struct {
    secret: [32]u8 = undefined,
    key: [Aes.key_length]u8 = undefined,
    iv: [Aes.nonce_length]u8 = undefined,
    sequence: u64 = 0,

    fn init(secret: [32]u8) TlsDirection {
        return .{ .secret = secret, .key = expandLabel(Hkdf, secret, "key", "", Aes.key_length), .iv = expandLabel(Hkdf, secret, "iv", "", Aes.nonce_length) };
    }
    fn nonce(d: *TlsDirection) [Aes.nonce_length]u8 {
        var n = d.iv;
        const sequence = std.mem.toBytes(std.mem.nativeToBig(u64, d.sequence));
        for (n[4..], sequence) |*byte, s| byte.* ^= s;
        d.sequence += 1;
        return n;
    }
    fn finishedKey(d: TlsDirection) [Hmac.key_length]u8 {
        return expandLabel(Hkdf, d.secret, "finished", "", Hmac.key_length);
    }
};

const TlsError = error{ TlsFailure, ConnectionClosed, ReadFailed, WriteFailed };

/// One server-side connection. Lives wherever the caller keeps it (a
/// connection thread's stack, typically: it holds about 50 KiB of buffers).
const TlsSession = struct {
    fd: c.fd_t = -1,
    /// Keys are in use once the server has sent its ServerHello.
    encrypted: bool = false,
    client: TlsDirection = .{},
    server: TlsDirection = .{},
    transcript: Sha256 = .init(.{}),
    /// Handshake messages may share a record or span several.
    handshake_bytes: [16 * 1024]u8 = undefined,
    handshake_start: usize = 0,
    handshake_end: usize = 0,
    /// One whole record as received, then decrypted in place.
    record: [tls.max_ciphertext_record_len]u8 = undefined,
    /// Decrypted application data not yet returned by `read`.
    pending: []const u8 = &.{},
    /// Outgoing record being assembled.
    out: [tls.max_ciphertext_record_len]u8 = undefined,
    closed: bool = false,

    /// Runs the whole handshake on `fd`, blocking until the client's Finished
    /// has been checked or the handshake fails.
    fn handshake(self: *TlsSession, identity: *const TlsIdentity, fd: c.fd_t) TlsError!void {
        self.* = .{ .fd = fd };

        var hello = try self.readHandshake(.client_hello);
        var offer = try tlsParseHello(hello);
        if (offer.share == null) {
            // No usable key share: ask once more, for the group we prefer
            // among those offered. The transcript then starts from a digest
            // of the first ClientHello.
            const group = offer.retry orelse return error.TlsFailure;
            var first: [32]u8 = undefined;
            self.transcript.final(&first);
            self.transcript = .init(.{});
            self.transcript.update(&.{ @backingInt(tls.HandshakeType.message_hash), 0, 0, 32 });
            self.transcript.update(&first);
            const extensions = tls.extension(.supported_versions, tls.int(u16, 0x0304)) ++ tls.extension(.key_share, tls.int(u16, @backingInt(group)));
            try self.sendServerHello(tls.hello_retry_request_sequence, offer.session_id, &extensions);
            if (offer.session_id.len > 0) try self.sendCompatibilityChange();
            hello = try self.readHandshake(.client_hello);
            offer = try tlsParseHello(hello);
            offer.retried = true;
            const share = offer.share orelse return error.TlsFailure;
            if (share.group != group) return error.TlsFailure;
        }
        const share = offer.share.?;

        // Our half of the key exchange, and the secret both sides now share.
        var shared: [32]u8 = undefined;
        var public: [65]u8 = undefined;
        const public_len: usize = switch (share.group) {
            .x25519 => blk: {
                const pair = X25519.KeyPair.generate(io);
                shared = X25519.scalarmult(pair.secret_key, share.key[0..32].*) catch return error.TlsFailure;
                public[0..32].* = pair.public_key;
                break :blk 32;
            },
            .secp256r1 => blk: {
                const pair = Ecdsa.KeyPair.generate(io);
                const point = std.crypto.ecc.P256.fromSec1(share.key) catch return error.TlsFailure;
                const product = point.mulPublic(pair.secret_key.bytes, .big) catch return error.TlsFailure;
                shared = product.affineCoordinates().x.toBytes(.big);
                public = pair.public_key.toUncompressedSec1();
                break :blk 65;
            },
        };
        var random: [32]u8 = undefined;
        io.random(&random);
        var extensions: [6 + 8 + 65]u8 = undefined;
        const extensions_len = 6 + 8 + public_len;
        extensions[0..6].* = tls.extension(.supported_versions, tls.int(u16, 0x0304));
        extensions[6..10].* = tls.int(u16, @backingInt(tls.ExtensionType.key_share)) ++ tls.int(u16, @intCast(4 + public_len));
        extensions[10..14].* = tls.int(u16, @backingInt(share.group)) ++ tls.int(u16, @intCast(public_len));
        @memcpy(extensions[14..extensions_len], public[0..public_len]);
        try self.sendServerHello(random, offer.session_id, extensions[0..extensions_len]);
        if (offer.session_id.len > 0 and !offer.retried) try self.sendCompatibilityChange();

        // RFC 8446 section 7.1: handshake keys from the shared secret.
        const zeroes: [32]u8 = @splat(0);
        const empty = tls.emptyHash(Sha256);
        const early = Hkdf.extract(&[1]u8{0}, &zeroes);
        const handshake_secret = Hkdf.extract(&expandLabel(Hkdf, early, "derived", &empty, 32), &shared);
        const master = Hkdf.extract(&expandLabel(Hkdf, handshake_secret, "derived", &empty, 32), &zeroes);
        var hash = self.transcriptHash();
        self.client = .init(expandLabel(Hkdf, handshake_secret, "c hs traffic", &hash, 32));
        self.server = .init(expandLabel(Hkdf, handshake_secret, "s hs traffic", &hash, 32));
        self.encrypted = true;

        try self.sendHandshake(.encrypted_extensions, &.{ 0, 0 });
        var certificate: [8 * 1024]u8 = undefined;
        if (identity.certificate.len + 9 > certificate.len) return error.TlsFailure;
        const length: u24 = @intCast(identity.certificate.len);
        certificate[0..7].* = [1]u8{0} ++ tls.int(u24, length + 5) ++ tls.int(u24, length);
        @memcpy(certificate[7..][0..length], identity.certificate);
        certificate[7 + length ..][0..2].* = .{ 0, 0 };
        try self.sendHandshake(.certificate, certificate[0 .. 9 + length]);

        // The signature covers the transcript so far, behind a fixed prefix
        // that keeps it from being reused in any other context.
        hash = self.transcriptHash();
        const spaces: [64]u8 = @splat(0x20);
        const prefix = spaces ++ "TLS 1.3, server CertificateVerify".* ++ [1]u8{0};
        const signature = identity.key.sign(&(prefix ++ hash), null) catch return error.TlsFailure;
        var signature_der: [Ecdsa.Signature.der_encoded_length_max]u8 = undefined;
        const encoded = signature.toDer(&signature_der);
        var verify: [4 + Ecdsa.Signature.der_encoded_length_max]u8 = undefined;
        verify[0..4].* = tls.int(u16, @backingInt(tls.SignatureScheme.ecdsa_secp256r1_sha256)) ++ tls.int(u16, @intCast(encoded.len));
        @memcpy(verify[4..][0..encoded.len], encoded);
        try self.sendHandshake(.certificate_verify, verify[0 .. 4 + encoded.len]);

        hash = self.transcriptHash();
        try self.sendHandshake(.finished, &tls.hmac(Hmac, &hash, self.server.finishedKey()));

        // Application keys cover everything up to the server's Finished; the
        // client's Finished must match the same transcript.
        hash = self.transcriptHash();
        const client_application = expandLabel(Hkdf, master, "c ap traffic", &hash, 32);
        const server_application = expandLabel(Hkdf, master, "s ap traffic", &hash, 32);
        const finished = try self.readHandshake(.finished);
        const expected = tls.hmac(Hmac, &hash, self.client.finishedKey());
        if (finished.len != 4 + expected.len or !std.crypto.timing_safe.eql([32]u8, finished[4..][0..32].*, expected)) return error.TlsFailure;
        self.client = .init(client_application);
        self.server = .init(server_application);
    }

    /// Decrypted application data, waiting for more when none is buffered.
    /// Returns 0 once the client has closed its side.
    fn read(self: *TlsSession, buffer: []u8) TlsError!usize {
        while (self.pending.len == 0) {
            if (self.closed) return 0;
            const content, const body = (try self.readRecord()) orelse {
                self.closed = true;
                return 0;
            };
            switch (content) {
                .application_data => self.pending = body,
                .handshake => try self.postHandshake(body),
                else => return error.TlsFailure,
            }
        }
        const n = @min(buffer.len, self.pending.len);
        @memcpy(buffer[0..n], self.pending[0..n]);
        self.pending = self.pending[n..];
        return n;
    }

    fn writeAll(self: *TlsSession, bytes: []const u8) TlsError!void {
        var rest = bytes;
        while (rest.len > 0) {
            const n = @min(rest.len, tls.max_ciphertext_inner_record_len);
            try self.sendRecord(.application_data, rest[0..n]);
            rest = rest[n..];
        }
    }

    /// Tells the client no more data follows. The socket stays open.
    fn close(self: *TlsSession) void {
        if (!self.encrypted) return;
        self.sendRecord(.alert, &.{ @backingInt(tls.Alert.Level.warning), @backingInt(tls.Alert.Description.close_notify) }) catch {};
    }

    /// After the handshake the client may only update its keys; session
    /// tickets are a server's to send.
    fn postHandshake(self: *TlsSession, body: []const u8) TlsError!void {
        if (body.len != 5 or body[0] != @backingInt(tls.HandshakeType.key_update)) return error.TlsFailure;
        self.client = .init(expandLabel(Hkdf, self.client.secret, "traffic upd", "", 32));
        if (body[4] == @backingInt(tls.KeyUpdateRequest.update_requested)) {
            try self.sendRecord(.handshake, &.{ @backingInt(tls.HandshakeType.key_update), 0, 0, 1, @backingInt(tls.KeyUpdateRequest.update_not_requested) });
            self.server = .init(expandLabel(Hkdf, self.server.secret, "traffic upd", "", 32));
        }
    }

    fn transcriptHash(self: *const TlsSession) [32]u8 {
        var copy = self.transcript;
        return copy.finalResult();
    }

    /// The next whole handshake message, header included, which must be of
    /// type `expected`. It is added to the transcript.
    fn readHandshake(self: *TlsSession, expected: tls.HandshakeType) TlsError![]const u8 {
        while (true) {
            const available = self.handshake_bytes[self.handshake_start..self.handshake_end];
            if (available.len >= 4) {
                const len = 4 + @as(usize, std.mem.readInt(u24, available[1..4], .big));
                if (len > self.handshake_bytes.len) return error.TlsFailure;
                if (available.len >= len) {
                    if (available[0] != @backingInt(expected)) return error.TlsFailure;
                    self.handshake_start += len;
                    self.transcript.update(available[0..len]);
                    return available[0..len];
                }
            }
            const content, const body = (try self.readRecord()) orelse return error.ConnectionClosed;
            if (content != .handshake) return error.TlsFailure;
            // Move what is left to the front before appending.
            std.mem.copyForwards(u8, &self.handshake_bytes, available);
            self.handshake_start = 0;
            self.handshake_end = available.len;
            if (self.handshake_end + body.len > self.handshake_bytes.len) return error.TlsFailure;
            @memcpy(self.handshake_bytes[self.handshake_end..][0..body.len], body);
            self.handshake_end += body.len;
        }
    }

    /// The next record's content type and (decrypted) body, or null at end of
    /// stream or close_notify. Compatibility ChangeCipherSpec records are
    /// skipped; other alerts end the connection with an error.
    fn readRecord(self: *TlsSession) TlsError!?struct { tls.ContentType, []const u8 } {
        while (true) {
            if (!try tlsReadExactly(self.fd, self.record[0..tls.record_header_len])) return null;
            const header = self.record[0..tls.record_header_len];
            const len = std.mem.readInt(u16, header[3..5], .big);
            if (len > tls.max_ciphertext_len) return error.TlsFailure;
            const body = self.record[tls.record_header_len..][0..len];
            if (!try tlsReadExactly(self.fd, body)) return error.ConnectionClosed;
            var content: tls.ContentType = @fromBackingInt(header[0]);
            var plain: []u8 = body;
            if (content == .change_cipher_spec) {
                if (body.len != 1 or body[0] != 1) return error.TlsFailure;
                continue;
            }
            if (self.encrypted and content == .application_data) {
                if (len < Aes.tag_length + 1) return error.TlsFailure;
                plain = body[0 .. len - Aes.tag_length];
                Aes.decrypt(plain, plain, body[len - Aes.tag_length ..][0..Aes.tag_length].*, header, self.client.nonce(), self.client.key) catch return error.TlsFailure;
                // The real content type is the last byte that is not padding.
                const end = std.mem.findLastNone(u8, plain, &.{0}) orelse return error.TlsFailure;
                content = @fromBackingInt(plain[end]);
                plain = plain[0..end];
            } else if (self.encrypted and content != .alert) return error.TlsFailure;
            if (content == .alert) {
                if (plain.len != 2) return error.TlsFailure;
                if (plain[1] == @backingInt(tls.Alert.Description.close_notify)) return null;
                return error.ConnectionClosed;
            }
            return .{ content, plain };
        }
    }

    fn sendServerHello(self: *TlsSession, random: [32]u8, session_id: []const u8, extensions: []const u8) TlsError!void {
        var body: [2 + 32 + 33 + 3 + 2 + 128]u8 = undefined;
        var n: usize = 0;
        for ([_][]const u8{ &tls.int(u16, 0x0303), &random, &.{@intCast(session_id.len)}, session_id, &tls.int(u16, @backingInt(tls.CipherSuite.AES_128_GCM_SHA256)), &.{0}, &tls.int(u16, @intCast(extensions.len)), extensions }) |part| {
            @memcpy(body[n..][0..part.len], part);
            n += part.len;
        }
        try self.sendHandshake(.server_hello, body[0..n]);
    }

    fn sendCompatibilityChange(self: *TlsSession) TlsError!void {
        try writeFd(self.fd, &.{ @backingInt(tls.ContentType.change_cipher_spec), 3, 3, 0, 1, 1 });
    }

    /// Sends one handshake message in its own record and adds it to the transcript.
    fn sendHandshake(self: *TlsSession, kind: tls.HandshakeType, body: []const u8) TlsError!void {
        var message: [12 * 1024]u8 = undefined;
        if (body.len + 4 > message.len) return error.TlsFailure;
        message[0..4].* = [1]u8{@backingInt(kind)} ++ tls.int(u24, @intCast(body.len));
        @memcpy(message[4..][0..body.len], body);
        self.transcript.update(message[0 .. 4 + body.len]);
        try self.sendRecord(.handshake, message[0 .. 4 + body.len]);
    }

    /// One record of at most 16 KiB of content: in the clear until keys
    /// exist, then sealed as application data with the real type inside.
    fn sendRecord(self: *TlsSession, content: tls.ContentType, bytes: []const u8) TlsError!void {
        std.debug.assert(bytes.len <= tls.max_ciphertext_inner_record_len);
        const out = &self.out;
        if (!self.encrypted) {
            out[0..5].* = [1]u8{@backingInt(content)} ++ tls.int(u16, 0x0303) ++ tls.int(u16, @intCast(bytes.len));
            @memcpy(out[5..][0..bytes.len], bytes);
            return writeFd(self.fd, out[0 .. 5 + bytes.len]);
        }
        const sealed = bytes.len + 1 + Aes.tag_length;
        out[0..5].* = [1]u8{@backingInt(tls.ContentType.application_data)} ++ tls.int(u16, 0x0303) ++ tls.int(u16, @intCast(sealed));
        const plain = out[5..][0 .. bytes.len + 1];
        @memcpy(plain[0..bytes.len], bytes);
        plain[bytes.len] = @backingInt(content);
        Aes.encrypt(plain, out[5 + plain.len ..][0..Aes.tag_length], plain, out[0..5], self.server.nonce(), self.server.key);
        try writeFd(self.fd, out[0 .. 5 + sealed]);
    }
};

const TlsShare = struct { group: TlsGroup, key: []const u8 };
const TlsOffer = struct {
    session_id: []const u8,
    share: ?TlsShare = null,
    /// A group to ask for when no key share is usable.
    retry: ?TlsGroup = null,
    retried: bool = false,
};

/// What we need from a ClientHello: the session id to echo, and a key share
/// we can use. Anything we cannot serve fails the handshake.
fn tlsParseHello(message: []const u8) TlsError!TlsOffer {
    var r: TlsReader = .{ .bytes = message[4..] };
    _ = try r.take(2 + 32); // legacy version, random
    var offer: TlsOffer = .{ .session_id = try r.vector(u8) };
    if (offer.session_id.len > 32) return error.TlsFailure;
    var suites: TlsReader = .{ .bytes = try r.vector(u16) };
    var aes = false;
    while (suites.bytes.len >= 2) {
        if (try suites.int(u16) == @backingInt(tls.CipherSuite.AES_128_GCM_SHA256)) aes = true;
    }
    _ = try r.vector(u8); // compression methods
    var extensions: TlsReader = .{ .bytes = try r.vector(u16) };
    var tls13 = false;
    var signs = false;
    var groups: [2]bool = .{ false, false };
    while (extensions.bytes.len > 0) {
        const kind = try extensions.int(u16);
        var data: TlsReader = .{ .bytes = try extensions.vector(u16) };
        switch (@as(tls.ExtensionType, @fromBackingInt(kind))) {
            .supported_versions => {
                var versions: TlsReader = .{ .bytes = try data.vector(u8) };
                while (versions.bytes.len >= 2) {
                    if (try versions.int(u16) == 0x0304) tls13 = true;
                }
            },
            .signature_algorithms => {
                var schemes: TlsReader = .{ .bytes = try data.vector(u16) };
                while (schemes.bytes.len >= 2) {
                    if (try schemes.int(u16) == @backingInt(tls.SignatureScheme.ecdsa_secp256r1_sha256)) signs = true;
                }
            },
            .supported_groups => {
                var list: TlsReader = .{ .bytes = try data.vector(u16) };
                while (list.bytes.len >= 2) switch (try list.int(u16)) {
                    @backingInt(TlsGroup.x25519) => groups[0] = true,
                    @backingInt(TlsGroup.secp256r1) => groups[1] = true,
                    else => {},
                };
            },
            .key_share => {
                var shares: TlsReader = .{ .bytes = try data.vector(u16) };
                while (shares.bytes.len > 0) {
                    const group = try shares.int(u16);
                    const key = try shares.vector(u16);
                    const usable: ?TlsGroup = if (group == @backingInt(TlsGroup.x25519) and key.len == 32) .x25519 else if (group == @backingInt(TlsGroup.secp256r1) and key.len == 65) .secp256r1 else null;
                    // Prefer x25519 when both are offered.
                    if (usable) |g| if (offer.share == null or g == .x25519) {
                        offer.share = .{ .group = g, .key = key };
                    };
                }
            },
            else => {},
        }
    }
    if (!aes or !tls13 or !signs) return error.TlsFailure;
    offer.retry = if (groups[0]) .x25519 else if (groups[1]) .secp256r1 else null;
    return offer;
}

/// Bounds-checked reading of TLS's length-prefixed fields.
const TlsReader = struct {
    bytes: []const u8,

    fn take(r: *TlsReader, n: usize) TlsError![]const u8 {
        if (r.bytes.len < n) return error.TlsFailure;
        defer r.bytes = r.bytes[n..];
        return r.bytes[0..n];
    }
    fn int(r: *TlsReader, comptime T: type) TlsError!T {
        return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .big);
    }
    /// A field preceded by its length as a `Len`.
    fn vector(r: *TlsReader, comptime Len: type) TlsError![]const u8 {
        return r.take(try r.int(Len));
    }
};

/// Fills `buffer`; false when the peer closed before sending anything.
fn tlsReadExactly(fd: c.fd_t, buffer: []u8) TlsError!bool {
    var n: usize = 0;
    while (n < buffer.len) {
        const got = c.read(fd, buffer[n..].ptr, buffer.len - n);
        if (got < 0) {
            if (c.errno(got) == .INTR) continue;
            return error.ReadFailed;
        }
        if (got == 0) {
            if (n == 0) return false;
            return error.ConnectionClosed;
        }
        n += @intCast(got);
    }
    return true;
}

// Tests: the installer ----------------------------------------------------------
// lib/package.zig signs Origami.app, then publishes it over the installed
// copy. These tests install a stand-in, a copy of this program that answers
// to the name Origami, into a temporary Applications folder; the user's own
// Origami is never involved.

const internal_assets = [_][]const u8{
    "settings/index.html",   "settings/page.js",   "history/index.html",   "history/page.js",
    "extensions/index.html", "extensions/page.js", "bookmarks/index.html", "bookmarks/page.js",
    "shared/client.js",      "shared/style.css",
};

/// One installer test's folder: the stand-in app at `origami`, the codesign
/// wrapper at `tools/codesign`, the signed app the packager caches at
/// `signed.app` and the installed one in `Applications`.
const Installation = struct {
    work: Work,
    codesign: []const u8,
    signed: []const u8,
    bundle: []const u8,
    executable: []const u8,

    fn init() !Installation {
        var work: Work = try .init();
        errdefer work.deinit();
        const tools = try work.path("tools");
        try cwd.createDirPath(io, tools);
        const codesign_path = try std.fs.path.join(work.alloc(), &.{ tools, "codesign" });
        // Build paths are relative to the repository; the link needs a whole one.
        try cwd.symLink(io, try cwd.realPathFileAlloc(io, paths.fixture, work.alloc()), codesign_path, .{});
        const bundle = try work.path("Applications/Origami.app");
        return .{
            .work = work,
            .codesign = codesign_path,
            .signed = try work.path("signed.app"),
            .bundle = bundle,
            .executable = try std.fs.path.join(work.alloc(), &.{ bundle, "Contents/MacOS/Origami" }),
        };
    }

    fn deinit(it: *Installation) void {
        it.work.deinit();
    }

    /// Build `version` of the stand-in app: this program with its version
    /// marker set.
    fn build(it: *Installation, version: u8) !void {
        const program = try cwd.readFileAlloc(io, paths.fixture, it.work.alloc(), .limited(64 << 20));
        const marker = "origami-fixture-app-version=";
        const at = std.mem.indexOf(u8, program, marker) orelse return fail("no version marker in {s}", .{paths.fixture});
        if (std.mem.indexOfPos(u8, program, at + 1, marker) != null) return fail("two version markers in {s}", .{paths.fixture});
        program[at + marker.len] = '0' + version;
        try cwd.writeFile(io, .{ .sub_path = try it.work.path("origami"), .data = program, .flags = .{ .permissions = .executable_file } });
    }

    /// The packager's environment, without anything that would change how it signs.
    fn environment(it: *Installation, failing_verification: bool) !std.process.Environ.Map {
        var map = try std.testing.environ.createMap(it.work.alloc());
        _ = map.swapRemove("PROVISIONING_PROFILE");
        _ = map.swapRemove("ORIGAMI_TEST_CODESIGN_FAILURE");
        if (failing_verification) try map.put("ORIGAMI_TEST_CODESIGN_FAILURE", "1");
        return map;
    }

    fn packager(it: *Installation, args: []const []const u8, failing_verification: bool) !HelperOutput {
        var map = try it.environment(failing_verification);
        var argv: [7][]const u8 = undefined;
        argv[0] = paths.packager;
        @memcpy(argv[1..][0..args.len], args);
        const result = try std.process.run(it.work.alloc(), io, .{ .argv = argv[0 .. args.len + 1], .environ_map = &map, .timeout = seconds(60) });
        return .{ .code = switch (result.term) {
            .exited => |code| code,
            else => 255,
        }, .stdout = result.stdout, .stderr = result.stderr };
    }

    const Install = struct { failing_verification: bool = false, asset: ?struct { name: []const u8, data: []const u8 } = null };

    /// Lays out the unsigned app as the build does, signs it into
    /// `signed.app` and publishes that into Applications.
    fn install(it: *Installation, options: Install) !HelperOutput {
        const unsigned = try it.work.path("unsigned");
        try cwd.deleteTree(io, unsigned);
        try cwd.deleteTree(io, it.signed);
        const files = [_]struct { []const u8, []const u8 }{
            .{ try it.work.path("origami"), "Contents/MacOS/Origami" },
            .{ "res/Info.plist", "Contents/Info.plist" },
            .{ "res/AppIcon.icns", "Contents/Resources/AppIcon.icns" },
            .{ "src/unicode/LICENSE.txt", "Contents/Resources/Unicode-LICENSE.txt" },
        };
        for (files) |file| try cwd.copyFile(file[0], cwd, try std.fs.path.join(it.work.alloc(), &.{ unsigned, file[1] }), io, .{ .make_path = true });
        for (internal_assets) |asset| {
            const target = try std.fs.path.join(it.work.alloc(), &.{ unsigned, "Contents/Resources/internal", asset });
            const replacement = if (options.asset) |change| if (eql(u8, change.name, asset)) change.data else null else null;
            if (replacement) |data| {
                try cwd.createDirPath(io, std.fs.path.dirname(target).?);
                try cwd.writeFile(io, .{ .sub_path = target, .data = data });
            } else try cwd.copyFile(try std.fs.path.join(it.work.alloc(), &.{ "res/internal", asset }), cwd, target, io, .{ .make_path = true });
        }
        try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(it.work.alloc(), &.{ unsigned, "Contents/PkgInfo" }), .data = "APPL????" });
        const signing = try it.packager(&.{ "sign", unsigned, "res/Origami.entitlements", "-", it.signed, it.codesign }, options.failing_verification);
        if (signing.code != 0) return signing;
        const before = try bundleHashes(it.work.alloc(), it.signed);
        const publishing = try it.packager(&.{ "publish", it.signed, it.bundle, it.codesign }, options.failing_verification);
        // The packager keeps signed.app to publish again later.
        try std.testing.expectEqualStrings(before, try bundleHashes(it.work.alloc(), it.signed));
        return publishing;
    }

    fn inode(it: *Installation) !std.Io.File.INode {
        return (try cwd.statFile(io, it.executable, .{})).inode;
    }
};

fn expectSuccess(output: HelperOutput) !void {
    if (output.code != 0) return fail("the packager exited {d}:\n{s}{s}", .{ output.code, output.stdout, output.stderr });
}

/// Each file under `directory` with its SHA-256, one "path hash" per line, sorted.
fn bundleHashes(arena: Allocator, directory: []const u8) ![]const u8 {
    var dir = try cwd.openDir(io, directory, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(arena);
    defer walker.deinit();
    var lines: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(try dir.readFileAlloc(io, entry.path, arena, .limited(64 << 20)), &digest, .{});
        try lines.append(arena, try std.fmt.allocPrint(arena, "{s} {s}\n", .{ entry.path, std.fmt.bytesToHex(digest, .lower) }));
    }
    std.mem.sort([]const u8, lines.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);
    return std.mem.concat(arena, u8, lines.items);
}

/// A line of `bundleHashes` output: the hash of `name`.
fn hashOf(hashes: []const u8, name: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, hashes, '\n');
    while (lines.next()) |line| {
        if (line.len > name.len and startsWith(u8, line, name) and line[name.len] == ' ') return line[name.len + 1 ..];
    }
    return null;
}

/// Leftovers of an interrupted publish next to the installed app.
fn expectNoStagedBundles(it: *Installation) !void {
    var applications = try cwd.openDir(io, std.fs.path.dirname(it.bundle).?, .{ .iterate = true });
    defer applications.close(io);
    var entries = applications.iterate();
    while (try entries.next(io)) |entry| {
        if (startsWith(u8, entry.name, ".origami-bundle-")) return fail("{s} was left in Applications", .{entry.name});
    }
}

/// A line from a pipe, at most 64 bytes, read a byte at a time so nothing
/// after it is consumed.
fn readLine(fd: c.fd_t, buffer: *[64]u8) ![]const u8 {
    var length: usize = 0;
    while (length < buffer.len) {
        if (try readFd(fd, buffer[length..][0..1]) == 0) break;
        length += 1;
        if (buffer[length - 1] == '\n') break;
    }
    return buffer[0..length];
}

test "installer: a rebuild leaves the running app alone" {
    var it: Installation = try .init();
    defer it.deinit();
    try it.build(1);
    try expectSuccess(try it.install(.{}));
    const original_inode = try it.inode();
    // Holding the installed executable open shows whether its bytes change.
    const original = try cwd.openFile(io, it.executable, .{});
    defer original.close(io);
    const original_contents = try cwd.readFileAlloc(io, it.executable, it.work.alloc(), .limited(64 << 20));
    var running = try std.process.spawn(io, .{ .argv = &.{it.executable}, .stdin = .pipe, .stdout = .pipe, .stderr = .ignore });
    defer {
        if (running.stdin) |stdin| stdin.close(io);
        running.stdin = null;
        if (running.stdout) |stdout| stdout.close(io);
        running.stdout = null;
        _ = running.wait(io) catch {};
    }
    var line: [64]u8 = undefined;
    try std.testing.expectEqualStrings("ready-1\n", try readLine(running.stdout.?.handle, &line));

    try it.build(2);
    try expectSuccess(try it.install(.{}));
    // Replaced, not overwritten: the old file is what the running app maps.
    try std.testing.expect(original_inode != try it.inode());
    var kept: Io.Writer.Allocating = .init(it.work.alloc());
    var reader = original.reader(io, &.{});
    _ = try reader.interface.streamRemaining(&kept.writer);
    try std.testing.expectEqualSlices(u8, original_contents, kept.written());

    try writeFd(running.stdin.?.handle, "\n");
    try std.testing.expectEqualStrings("running-1\n", try readLine(running.stdout.?.handle, &line));
    const fresh = try std.process.run(it.work.alloc(), io, .{ .argv = &.{it.executable}, .timeout = seconds(10) });
    try std.testing.expect(fresh.term.success());
    try std.testing.expectEqualStrings("ready-2\n", fresh.stdout);
}

test "installer: a build that fails verification is not installed" {
    var it: Installation = try .init();
    defer it.deinit();
    try it.build(1);
    try expectSuccess(try it.install(.{}));
    const original_inode = try it.inode();
    const original_contents = try cwd.readFileAlloc(io, it.executable, it.work.alloc(), .limited(64 << 20));
    try it.build(2);
    const failed = try it.install(.{ .failing_verification = true });
    try std.testing.expect(failed.code != 0);
    try std.testing.expectEqual(original_inode, try it.inode());
    try std.testing.expectEqualSlices(u8, original_contents, try cwd.readFileAlloc(io, it.executable, it.work.alloc(), .limited(64 << 20)));
}

test "installer: the app's identity, resources and URL registration" {
    var it: Installation = try .init();
    defer it.deinit();
    try it.build(1);
    try expectSuccess(try it.install(.{}));
    const arena = it.work.alloc();
    const info_path = try std.fs.path.join(arena, &.{ it.bundle, "Contents/Info.plist" });
    const converted = try std.process.run(arena, io, .{ .argv = &.{ "/usr/bin/plutil", "-convert", "json", "-o", "-", info_path }, .timeout = test_timeout });
    if (!converted.term.success()) return fail("plutil failed: {s}", .{converted.stderr});
    const info = try std.json.parseFromSliceLeaky(Value, arena, converted.stdout, .{});
    try std.testing.expectEqualStrings("org.libred.origami", try requireString(try requireField(info, "CFBundleIdentifier")));
    try std.testing.expectEqualStrings("Origami", try requireString(try requireField(info, "CFBundleName")));
    try std.testing.expectEqualStrings("Origami", try requireString(try requireField(info, "CFBundleExecutable")));
    try std.testing.expectEqualStrings("27.0", try requireString(try requireField(info, "LSMinimumSystemVersion")));
    const url_types = try requireArray(try requireField(info, "CFBundleURLTypes"));
    if (url_types.len == 0) return fail("no CFBundleURLTypes", .{});
    try expectStrings(try requireField(url_types[0], "CFBundleURLSchemes"), &.{ "http", "https" });

    const icon = try std.fs.path.join(arena, &.{ it.bundle, "Contents/Resources/AppIcon.icns" });
    try std.testing.expectEqualSlices(u8, try cwd.readFileAlloc(io, "res/AppIcon.icns", arena, .limited(16 << 20)), try cwd.readFileAlloc(io, icon, arena, .limited(16 << 20)));
    try std.testing.expect(pathExists(try std.fs.path.join(arena, &.{ it.bundle, "Contents/Resources/Unicode-LICENSE.txt" })));
    const assets = try std.fs.path.join(arena, &.{ it.bundle, "Contents/Resources/internal" });
    // Exactly the internal assets, each as in the repository.
    const installed_assets = try bundleHashes(arena, assets);
    try std.testing.expectEqual(internal_assets.len, std.mem.count(u8, installed_assets, "\n"));
    for (internal_assets) |asset| {
        const source = try cwd.readFileAlloc(io, try std.fs.path.join(arena, &.{ "res/internal", asset }), arena, .limited(16 << 20));
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
        const got = hashOf(installed_assets, asset) orelse return fail("{s} is missing from the app", .{asset});
        try std.testing.expectEqualStrings(&std.fmt.bytesToHex(digest, .lower), got);
    }
    const installed = try bundleHashes(arena, it.bundle);
    try std.testing.expectEqualStrings(try bundleHashes(arena, it.signed), installed);
    var lines = std.mem.splitScalar(u8, installed, '\n');
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, ".png ") != null) return fail("the app holds a PNG: {s}", .{line});
    }
    try expectNoStagedBundles(&it);
}

test "installer: an update of assets alone is signed and keeps the previous signed app" {
    var it: Installation = try .init();
    defer it.deinit();
    const arena = it.work.alloc();
    try it.build(1);
    try expectSuccess(try it.install(.{}));
    const previous = try it.work.path("previous-cached.app");
    try copyTree(it.signed, previous);
    const previous_hashes = try bundleHashes(arena, previous);
    const asset = "shared/style.css";
    const updated = try std.mem.concat(arena, u8, &.{ try cwd.readFileAlloc(io, "res/internal/" ++ asset, arena, .limited(16 << 20)), "\n/* asset-only fixture update */\n" });
    try expectSuccess(try it.install(.{ .asset = .{ .name = asset, .data = updated } }));
    try std.testing.expectEqualStrings(updated, try cwd.readFileAlloc(io, try std.fs.path.join(arena, &.{ it.bundle, "Contents/Resources/internal", asset }), arena, .limited(16 << 20)));
    const seal = "Contents/_CodeSignature/CodeResources";
    const installed = try bundleHashes(arena, it.bundle);
    // The signature seals the new contents.
    try std.testing.expect(!eql(u8, hashOf(installed, seal) orelse "", hashOf(previous_hashes, seal) orelse ""));
    try std.testing.expectEqualStrings(previous_hashes, try bundleHashes(arena, previous));
    const verified = try std.process.run(arena, io, .{ .argv = &.{ "/usr/bin/codesign", "--verify", "--strict", previous }, .timeout = seconds(30) });
    if (!verified.term.success()) return fail("the previous signed app no longer verifies:\n{s}", .{verified.stderr});
}

test "installer: a changed asset is refused before it is published" {
    var it: Installation = try .init();
    defer it.deinit();
    const arena = it.work.alloc();
    try it.build(1);
    try expectSuccess(try it.install(.{}));
    const installed = try bundleHashes(arena, it.bundle);
    const asset = try std.fs.path.join(arena, &.{ it.signed, "Contents/Resources/internal/shared/client.js" });
    try cwd.writeFile(io, .{ .sub_path = asset, .data = try std.mem.concat(arena, u8, &.{ try cwd.readFileAlloc(io, asset, arena, .limited(16 << 20)), "\n/* unsigned modification */\n" }) });
    const tampered = try bundleHashes(arena, it.signed);
    var map = try it.environment(false);
    const result = try std.process.run(arena, io, .{ .argv = &.{ paths.packager, "publish", it.signed, it.bundle, "/usr/bin/codesign" }, .environ_map = &map, .timeout = seconds(60) });
    if (result.term.success()) return fail("a changed asset was published", .{});
    try std.testing.expectEqualStrings(installed, try bundleHashes(arena, it.bundle));
    try std.testing.expectEqualStrings(tampered, try bundleHashes(arena, it.signed));
    try expectNoStagedBundles(&it);
}

// Tests: the UI API ---------------------------------------------------------------
// src/ui.zig promises that a mistake in a UI description is a compile error
// that names it. Each case is a small program compiled against it.

const ui_prelude =
    \\const ui = @import("ui");
    \\const Context = struct { count: usize = 0 };
    \\fn clicked(context: *Context, _: ui.Button) void { context.count += 1; }
    \\fn changed(_: *Context, _: ui.TextField) void {}
    \\fn command(_: *Context, _: ui.TextField, _: ui.Command) bool { return true; }
    \\fn badCommand(_: *Context, _: ui.TextField, _: ui.Command) void {}
    \\export fn check(scope: *ui.Scope, parent_ptr: *ui.View, context: *Context) void {
    \\    const parent = parent_ptr.*;
    \\
;

/// A program's name, its body and the diagnostic it must fail with, or null
/// if it must compile.
const ui_cases = [_]struct { []const u8, []const u8, ?[]const u8 }{
    .{
        "valid",
        \\    const button = scope.button(parent, .{ .title = "Open", .enabled = true, .alignment = .left, .on_click = ui.onClick(context, clicked) });
        \\    _ = scope.textField(parent, .{ .on_change = ui.onChange(ui.TextField, context, changed), .on_command = ui.onCommand(context, command) });
        \\    _ = ui.label(button.view(), .{ .text = "Child" });
        ,
        null,
    },
    .{
        "unknown_property",
        \\    _ = context;
        \\    _ = scope.button(parent, .{ .titel = "Typo" });
        ,
        "unknown UI property 'titel'",
    },
    .{
        "wrong_property_type",
        \\    _ = context;
        \\    _ = scope.button(parent, .{ .enabled = "yes" });
        ,
        "expected type 'bool'",
    },
    .{
        "raw_callback",
        \\    _ = context;
        \\    _ = scope.button(parent, .{ .on_click = clicked });
        ,
        "UI event requires a typed handler",
    },
    .{
        "wrong_return",
        \\    _ = scope.textField(parent, .{ .on_command = ui.onCommand(context, badCommand) });
        ,
        "return type 'void' cannot cast into return type 'bool'",
    },
    .{
        "wrong_sender",
        \\    _ = scope.button(parent, .{ .on_click = ui.onClick(context, changed) });
        ,
        "parameter 1 'ui.TextField' cannot cast into 'ui.Button'",
    },
    .{
        "wrong_context",
        \\    _ = scope.button(parent, .{ .on_click = ui.onClick(context.*, clicked) });
        ,
        "parameter 0 '*wrong_context.Context' cannot cast into 'wrong_context.Context'",
    },
    .{
        "wrong_event",
        \\    _ = scope.textField(parent, .{ .on_change = ui.onClick(context, clicked) });
        ,
        "UI handler does not match this control/event",
    },
    .{
        "wrong_parent",
        \\    const button = scope.button(parent, .{ .on_click = ui.onClick(context, clicked) });
        \\    _ = ui.label(button, .{ .text = "Must explicitly use button.view()" });
        ,
        "expected type 'ui.View', found 'ui.Button'",
    },
    .{
        "unsupported_event",
        \\    _ = scope.button(parent, .{ .on_change = ui.onChange(ui.TextField, context, changed) });
        ,
        "unknown UI property 'on_change'",
    },
    .{
        "unhandled_layout_error",
        \\    _ = scope; _ = context;
        \\    const row = ui.layout.row(parent, .{});
        \\    row.arrange(&.{});
        ,
        "!void' is ignored",
    },
};

test "UI API: valid programs compile and mistakes fail with their own diagnostic" {
    var work: Work = try .init();
    defer work.deinit();
    const arena = work.alloc();
    const ui_module = try std.fmt.allocPrint(arena, "-Mui={s}", .{try cwd.realPathFileAlloc(io, "src/ui.zig", arena)});

    const CaseJob = struct {
        index: usize,
        root_arg: []const u8,
        ui_module: []const u8,
        message: ?[]const u8 = null,

        fn run(job: *@This()) void {
            const name, _, const diagnostic = ui_cases[job.index];
            const alloc = std.heap.page_allocator;
            const result = std.process.run(alloc, io, .{
                .argv = &.{ paths.zig, "build-obj", "-fno-emit-bin", "--dep", "ui", job.root_arg, job.ui_module, "-lc" },
                .timeout = seconds(120),
            }) catch |err| {
                job.message = std.fmt.allocPrint(alloc, "{s}: failed to run zig: {s}", .{ name, @errorName(err) }) catch "zig failed";
                return;
            };
            defer alloc.free(result.stdout);
            defer alloc.free(result.stderr);
            const output = std.mem.concat(alloc, u8, &.{ result.stdout, result.stderr }) catch "out of memory";
            defer alloc.free(output);
            if (diagnostic) |expected| {
                if (result.term.success()) {
                    job.message = std.fmt.allocPrint(alloc, "{s}: the mistake compiled", .{name}) catch "mistake compiled";
                } else if (std.mem.indexOf(u8, output, expected) == null) {
                    job.message = std.fmt.allocPrint(alloc, "{s}: expected \"{s}\", got:\n{s}", .{ name, expected, output }) catch "unexpected diagnostic";
                }
            } else if (!result.term.success()) {
                job.message = std.fmt.allocPrint(alloc, "{s}: a valid program was rejected:\n{s}", .{ name, output }) catch "valid program rejected";
            }
        }
    };

    var jobs: [ui_cases.len]CaseJob = undefined;
    var threads: [ui_cases.len]std.Thread = undefined;
    for (ui_cases, 0..) |case, i| {
        const name, const body, _ = case;
        const program = try work.path(try std.fmt.allocPrint(arena, "{s}.zig", .{name}));
        try cwd.writeFile(io, .{ .sub_path = program, .data = try std.mem.concat(arena, u8, &.{ ui_prelude, body, "\n}\n" }) });
        jobs[i] = .{
            .index = i,
            .root_arg = try std.fmt.allocPrint(arena, "-Mroot={s}", .{program}),
            .ui_module = ui_module,
        };
        threads[i] = try std.Thread.spawn(.{}, CaseJob.run, .{&jobs[i]});
    }
    for (&threads) |*t| t.join();
    for (jobs) |job| {
        if (job.message) |msg| return fail("{s}", .{msg});
    }
}

// Tests: extension packages ---------------------------------------------------------
// Extension packages: original signed CRX3 files, made here and often broken
// on purpose, are handed to Origami's package code through `paths.package_helper`.
// No extension code runs and no profile is used.

const KeyAlgorithm = enum { rsa, ec };

/// A developer key: ECDSA P-256 keys are generated and signed directly in Zig;
/// RSA keys use openssl since Zig's std has no RSA signer. Made once per test run.
const DeveloperKey = struct { private: []const u8 = "", public: []const u8, ec: ?Ecdsa.KeyPair = null };
var rsa_key: ?DeveloperKey = null;
var ec_key: ?DeveloperKey = null;

fn developerKey(algorithm: KeyAlgorithm) !DeveloperKey {
    const slot = switch (algorithm) {
        .rsa => &rsa_key,
        .ec => &ec_key,
    };
    if (slot.* == null) slot.* = try makeDeveloperKey(algorithm);
    return slot.*.?;
}

fn makeDeveloperKey(algorithm: KeyAlgorithm) !DeveloperKey {
    // The keys outlive every test, so they stay out of the leak-checked allocator.
    const lasting = std.heap.page_allocator;
    if (algorithm == .ec) {
        const key = Ecdsa.KeyPair.generate(io);
        const public_sec1 = key.public_key.toUncompressedSec1();
        var arena: std.heap.ArenaAllocator = .init(lasting);
        defer arena.deinit();
        const a = arena.allocator();
        const spki = try derElement(a, 0x30, &.{
            // id-ecPublicKey, prime256v1
            &.{ 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07 },
            try derElement(a, 0x03, &.{ &.{0}, &public_sec1 }),
        });
        return .{ .public = try lasting.dupe(u8, spki), .ec = key };
    }
    var work: Work = try .init();
    defer work.deinit();
    const private = try work.path("key.pem");
    const public = try work.path("key.der");
    try openssl(&.{ "genrsa", "-out", private, "2048" });
    try openssl(&.{ "pkey", "-in", private, "-pubout", "-outform", "DER", "-out", public });
    return .{
        .private = try cwd.readFileAlloc(io, private, lasting, .limited(1 << 16)),
        .public = try cwd.readFileAlloc(io, public, lasting, .limited(1 << 16)),
    };
}

/// One test's scratch space: an arena for everything it allocates and a
/// fresh directory holding the package, signing files and staging root.
const Work = struct {
    arena: std.heap.ArenaAllocator,
    tmp: std.testing.TmpDir,
    dir: []const u8,
    staging: []const u8,

    fn init() !Work {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        errdefer arena.deinit();
        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const dir = try arena.allocator().dupe(u8, buffer[0..try tmp.dir.realPath(io, &buffer)]);
        const staging = try std.fs.path.join(arena.allocator(), &.{ dir, "staging" });
        return .{ .arena = arena, .tmp = tmp, .dir = dir, .staging = staging };
    }
    fn deinit(w: *Work) void {
        w.tmp.cleanup();
        w.arena.deinit();
    }
    fn alloc(w: *Work) std.mem.Allocator {
        return w.arena.allocator();
    }
    fn path(w: *Work, name: []const u8) ![]const u8 {
        return std.fs.path.join(w.alloc(), &.{ w.dir, name });
    }
    fn print(w: *Work, comptime format: []const u8, args: anytype) ![]const u8 {
        return std.fmt.allocPrint(w.alloc(), format, args);
    }
    fn json(w: *Work, value: anytype) ![]const u8 {
        return std.json.Stringify.valueAlloc(w.alloc(), value, .{});
    }
};

const test_timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(15), .clock = .awake } };

fn openssl(args: []const []const u8) !void {
    var argv: [12][]const u8 = undefined;
    argv[0] = "/usr/bin/openssl";
    @memcpy(argv[1..][0..args.len], args);
    const result = try std.process.run(std.testing.allocator, io, .{ .argv = argv[0 .. args.len + 1], .timeout = test_timeout });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    if (!result.term.success()) {
        std.debug.print("openssl {s} failed:\n{s}\n", .{ args[0], result.stderr });
        return error.OpensslFailed;
    }
}

const HelperOutput = struct { code: u8, stdout: []const u8, stderr: []const u8 };

const HelperServer = struct {
    stdin: c.fd_t,
    stdout: c.fd_t,
    buf: std.ArrayList(u8) = .empty,
    start: usize = 0,
};
var helper_server: ?HelperServer = null;

fn packageHelper(w: *Work, args: []const []const u8) !HelperOutput {
    if (helper_server == null) {
        const child = try std.process.spawn(io, .{
            .argv = &.{ paths.package_helper, "--serve" },
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .inherit,
        });
        closeOnExec(child.stdin.?.handle);
        closeOnExec(child.stdout.?.handle);
        helper_server = .{ .stdin = child.stdin.?.handle, .stdout = child.stdout.?.handle };
    }
    const server = &helper_server.?;
    var req: Allocating = .init(w.alloc());
    try std.json.Stringify.value(args, .{}, &req.writer);
    try req.writer.writeByte('\n');
    try writeFd(server.stdin, req.written());
    while (true) {
        const unread = server.buf.items[server.start..];
        if (std.mem.indexOfScalar(u8, unread, '\n')) |nl| {
            const line = unread[0..nl];
            server.start += nl + 1;
            const parsed = try std.json.parseFromSliceLeaky(struct { code: u8, stdout: []const u8 }, w.alloc(), line, .{ .allocate = .alloc_always });
            return .{ .code = parsed.code, .stdout = parsed.stdout, .stderr = "" };
        }
        if (server.start > 0) {
            std.mem.copyForwards(u8, server.buf.items[0..unread.len], unread);
            server.buf.shrinkRetainingCapacity(unread.len);
            server.start = 0;
        }
        var chunk: [4096]u8 = undefined;
        const received = try readFd(server.stdout, &chunk);
        if (received == 0) {
            helper_server = null;
            return error.HelperCrashed;
        }
        try server.buf.appendSlice(std.heap.page_allocator, chunk[0..received]);
    }
}

const HelperResult = struct { code: u8, json: Value };

/// Runs a helper request that answers with one JSON object: exit 0 on
/// success and 1 on refusal. Anything else is a crash, not an answer.
fn helperAnswer(w: *Work, args: []const []const u8) !HelperResult {
    const output = try packageHelper(w, args);
    if (output.code > 1) {
        std.debug.print("package helper exited {d}:\n{s}\n", .{ output.code, output.stderr });
        return error.HelperCrashed;
    }
    return .{ .code = output.code, .json = try std.json.parseFromSliceLeaky(Value, w.alloc(), output.stdout, .{ .allocate = .alloc_always }) };
}

/// The extension id Chromium derives from a public key: the first 16
/// bytes of its SHA-256, one letter a–p per nibble.
fn extensionId(public: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(public, &digest, .{});
    var id: [32]u8 = undefined;
    for (digest[0..16], 0..) |byte, i| {
        id[2 * i] = 'a' + (byte >> 4);
        id[2 * i + 1] = 'a' + (byte & 15);
    }
    return id;
}

// Protocol buffer length-delimited fields, the only kind a CRX3 header uses.
fn protobufVarint(out: *std.Io.Writer, value: u64) !void {
    var rest = value;
    while (rest > 127) : (rest >>= 7) try out.writeByte(@as(u8, @truncate(rest)) | 128);
    try out.writeByte(@intCast(rest));
}
fn protobufField(out: *std.Io.Writer, number: u64, data: []const u8) !void {
    try protobufVarint(out, number * 8 + 2);
    try protobufVarint(out, data.len);
    try out.writeAll(data);
}

const default_package_manifest =
    \\{"manifest_version": 3, "name": "Original package fixture", "version": "1.2.3", "permissions": ["storage", "activeTab"], "host_permissions": ["https://example.test/*", "file:///*", "<all_urls>"], "optional_permissions": ["nativeMessaging"], "optional_host_permissions": ["https://optional.test/*"]}
;

const ZipEntry = struct { name: []const u8, data: []const u8 = "", symlink: bool = false };

/// A zip with a fixed layout, since the tests below
/// flip bytes at fixed offsets: local header flags at 6 and CRC at 14,
/// central directory flags at +8 and CRC at +16. Files are deflated
/// (the bomb must really be small) and a symlink is stored.
fn zipArchive(w: *Work, entries: []const ZipEntry, manifest: ?[]const u8) ![]u8 {
    var out: Allocating = .init(w.alloc());
    var central: Allocating = .init(w.alloc());
    const all = try std.mem.concat(w.alloc(), ZipEntry, &.{ &.{.{ .name = "manifest.json", .data = manifest orelse default_package_manifest }}, entries });
    const dos_date: u16 = (2026 - 1980) << 9 | 1 << 5 | 1;
    for (all) |entry| {
        const data = if (entry.symlink) entry.data else try zipDeflate(w, entry.data);
        const method: u16 = if (entry.symlink) 0 else 8;
        const flags: u16 = for (entry.name) |char| {
            if (char >= 0x80) break 0x800; // the name is UTF-8
        } else 0;
        const crc = std.hash.Crc32.hash(entry.data);
        const offset: u32 = @intCast(out.written().len);
        const local = &out.writer;
        try local.writeAll("PK\x03\x04");
        for ([_]u16{ 20, flags, method, 0, dos_date }) |value| try local.writeInt(u16, value, .little);
        for ([_]u32{ crc, @intCast(data.len), @intCast(entry.data.len) }) |value| try local.writeInt(u32, value, .little);
        for ([_]u16{ @intCast(entry.name.len), 0 }) |value| try local.writeInt(u16, value, .little);
        try local.writeAll(entry.name);
        try local.writeAll(data);
        const record = &central.writer;
        try record.writeAll("PK\x01\x02");
        try record.writeAll(&.{ 20, 3 }); // made by version 2.0 on Unix
        for ([_]u16{ 20, flags, method, 0, dos_date }) |value| try record.writeInt(u16, value, .little);
        for ([_]u32{ crc, @intCast(data.len), @intCast(entry.data.len) }) |value| try record.writeInt(u32, value, .little);
        for ([_]u16{ @intCast(entry.name.len), 0, 0, 0, 0 }) |value| try record.writeInt(u16, value, .little);
        const mode: u32 = if (entry.symlink) std.posix.S.IFLNK | 0o777 else 0o600;
        for ([_]u32{ mode << 16, offset }) |value| try record.writeInt(u32, value, .little);
        try record.writeAll(entry.name);
    }
    const directory_offset: u32 = @intCast(out.written().len);
    try out.writer.writeAll(central.written());
    try out.writer.writeAll("PK\x05\x06");
    for ([_]u16{ 0, 0, @intCast(all.len), @intCast(all.len) }) |value| try out.writer.writeInt(u16, value, .little);
    for ([_]u32{ @intCast(central.written().len), directory_offset }) |value| try out.writer.writeInt(u32, value, .little);
    try out.writer.writeInt(u16, 0, .little);
    return out.written();
}

fn zipDeflate(w: *Work, data: []const u8) ![]const u8 {
    var out: Allocating = try .initCapacity(w.alloc(), 64);
    // Freed at once, not with the work's arena: one archive has 8193 entries.
    const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
    defer gpa.free(window);
    var compress: std.compress.flate.Compress = try .init(&out.writer, window, .raw, .default);
    try compress.writer.writeAll(data);
    try compress.finish();
    return out.written();
}

const Signing = struct { algorithm: KeyAlgorithm = .ec, claimed: ?[]const u8 = null };

/// A CRX3: the payload signed by a developer key, whose header claims
/// the id `claimed` (by default the one the key really has).
fn signedCrx(w: *Work, payload: ?[]const u8, options: Signing) ![]u8 {
    const developer = try developerKey(options.algorithm);
    const zip = payload orelse try zipArchive(w, &.{}, null);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(developer.public, &digest, .{});
    var signed_header: Allocating = .init(w.alloc());
    try protobufField(&signed_header.writer, 1, options.claimed orelse digest[0..16]);
    var message: Allocating = .init(w.alloc());
    try message.writer.writeAll("CRX3 SignedData\x00");
    try message.writer.writeInt(u32, @intCast(signed_header.written().len), .little);
    try message.writer.writeAll(signed_header.written());
    try message.writer.writeAll(zip);
    var ec_der: [Ecdsa.Signature.der_encoded_length_max]u8 = undefined;
    const signature: []const u8 = if (developer.ec) |ec|
        (try ec.sign(message.written(), null)).toDer(&ec_der)
    else blk: {
        const key_path = try w.path("developer.pem");
        const message_path = try w.path("signed-data");
        const signature_path = try w.path("signature");
        try cwd.writeFile(io, .{ .sub_path = key_path, .data = developer.private });
        try cwd.writeFile(io, .{ .sub_path = message_path, .data = message.written() });
        try openssl(&.{ "dgst", "-sha256", "-sign", key_path, "-out", signature_path, message_path });
        break :blk try cwd.readFileAlloc(io, signature_path, w.alloc(), .limited(4096));
    };
    var proof: Allocating = .init(w.alloc());
    try protobufField(&proof.writer, 1, developer.public);
    try protobufField(&proof.writer, 2, signature);
    var header: Allocating = .init(w.alloc());
    try protobufField(&header.writer, if (options.algorithm == .rsa) 2 else 3, proof.written());
    try protobufField(&header.writer, 10000, signed_header.written());
    return crxFile(w, 3, @intCast(header.written().len), header.written(), zip);
}

fn crxFile(w: *Work, version: u32, header_len: u32, header: []const u8, payload: []const u8) ![]u8 {
    var out: Allocating = .init(w.alloc());
    try out.writer.writeAll("Cr24");
    try out.writer.writeInt(u32, version, .little);
    try out.writer.writeInt(u32, header_len, .little);
    try out.writer.writeAll(header);
    try out.writer.writeAll(payload);
    return out.written();
}

const PrepareOptions = struct { algorithm: KeyAlgorithm = .ec, expected: ?[]const u8 = null, publisher: bool = false, staging: ?[]const u8 = null };

fn preparePackage(w: *Work, data: []const u8, options: PrepareOptions) !HelperResult {
    const package_path = try w.path("fixture.crx");
    try cwd.writeFile(io, .{ .sub_path = package_path, .data = data });
    const expected = extensionId((try developerKey(options.algorithm)).public);
    return helperAnswer(w, &.{ if (options.publisher) "--publisher" else "--fixture", package_path, options.expected orelse &expected, options.staging orelse w.staging });
}

/// The package is refused with an error and nothing is left staged.
fn expectRefused(w: *Work, data: []const u8, options: PrepareOptions) !void {
    const result = try preparePackage(w, data, options);
    if (result.code != 1 or !hasErrorField(result.json)) return fail("package was not refused: {f}", .{std.json.fmt(result.json, .{})});
    if (!try isEmptyDir(options.staging orelse w.staging)) return fail("a refused package left files staged", .{});
}

fn checkPatterns(w: *Work, request: []const u8) !HelperResult {
    return helperAnswer(w, &.{ "--patterns-inline", request });
}

fn expectPatternsRefused(w: *Work, request: []const u8) !void {
    const result = try checkPatterns(w, request);
    if (result.code != 1 or !hasErrorField(result.json)) return fail("patterns were not refused: {s}", .{request});
}

fn storeId(w: *Work, source: []const u8) !?[]const u8 {
    const output = try packageHelper(w, &.{ "--id", source });
    return switch (output.code) {
        0 => std.mem.trim(u8, output.stdout, " \n"),
        1 => null,
        else => fail("--id {s} exited {d}", .{ source, output.code }),
    };
}

fn downloadAllowed(w: *Work, url: []const u8) !bool {
    return switch ((try packageHelper(w, &.{ "--download-url", url })).code) {
        0 => true,
        1 => false,
        else => fail("--download-url {s} crashed", .{url}),
    };
}

fn isEmptyDir(path: []const u8) !bool {
    var dir = cwd.openDir(io, path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return true,
        else => return err,
    };
    defer dir.close(io);
    var entries = dir.iterate();
    return try entries.next(io) == null;
}

fn pathExists(path: []const u8) bool {
    cwd.access(io, path, .{}) catch return false;
    return true;
}

fn fail(comptime format: []const u8, args: anytype) error{TestUnexpectedResult} {
    std.debug.print(format ++ "\n", args);
    return error.TestUnexpectedResult;
}

fn hasErrorField(json: Value) bool {
    return json == .object and json.object.get("error") != null;
}

fn requireField(json: Value, name: []const u8) !Value {
    if (json != .object) return fail("expected an object holding \"{s}\", got {f}", .{ name, std.json.fmt(json, .{}) });
    return json.object.get(name) orelse fail("missing \"{s}\" in {f}", .{ name, std.json.fmt(json, .{}) });
}

fn requireString(json: Value) ![]const u8 {
    return if (json == .string) json.string else fail("expected a string, got {f}", .{std.json.fmt(json, .{})});
}

fn requireArray(json: Value) ![]const Value {
    return if (json == .array) json.array.items else fail("expected an array, got {f}", .{std.json.fmt(json, .{})});
}

fn expectStrings(json: Value, expected: []const []const u8) !void {
    const items = try requireArray(json);
    errdefer std.debug.print("expected {d} strings, got {f}\n", .{ expected.len, std.json.fmt(json, .{}) });
    try std.testing.expectEqual(expected.len, items.len);
    for (items, expected) |item, want| try std.testing.expectEqualStrings(want, try requireString(item));
}

/// The same strings in any order.
fn expectStringSet(json: Value, expected: []const []const u8) !void {
    const items = try requireArray(json);
    errdefer std.debug.print("expected the set of {d}, got {f}\n", .{ expected.len, std.json.fmt(json, .{}) });
    try std.testing.expectEqual(expected.len, items.len);
    for (expected) |want| {
        for (items) |item| {
            if (std.mem.eql(u8, try requireString(item), want)) break;
        } else return fail("missing {s}", .{want});
    }
}

fn expectSome(json: Value, needle: []const u8) !void {
    for (try requireArray(json)) |item| {
        if (std.mem.indexOf(u8, try requireString(item), needle) != null) return;
    }
    return fail("no entry mentions {s}: {f}", .{ needle, std.json.fmt(json, .{}) });
}

/// Percent-encodes everything but letters, digits and `_.~-`.
fn percentEncode(w: *Work, text: []const u8) ![]const u8 {
    var out: Allocating = .init(w.alloc());
    for (text) |char| {
        if (std.ascii.isAlphanumeric(char) or std.mem.indexOfScalar(u8, "_.~-", char) != null) {
            try out.writer.writeByte(char);
        } else try out.writer.print("%{X:0>2}", .{char});
    }
    return out.written();
}

test "extension package: patterns normalize and match identically during review and restore" {
    var w: Work = try .init();
    defer w.deinit();
    const Case = struct { raw: []const []const u8, normalized: []const []const u8, urls: []const []const u8, matches: []const bool };
    const cases = [_]Case{
        .{ .raw = &.{"<all_urls>"}, .normalized = &.{ "http://*/*", "https://*/*" }, .urls = &.{ "http://example.test/", "https://other.test/a", "file:///secret", "origami://settings/" }, .matches = &.{ true, true, false, false } },
        .{ .raw = &.{"*://*.EXAMPLE.test/a*"}, .normalized = &.{ "http://*.example.test/a*", "https://*.example.test/a*" }, .urls = &.{ "https://example.test/abc", "http://sub.example.test/a/b", "https://example.test/other", "https://example.test.evil/a" }, .matches = &.{ true, true, false, false } },
        .{ .raw = &.{ "https://BÜCHER.de/*", "https://xn--bcher-kva.de/*" }, .normalized = &.{"https://xn--bcher-kva.de/*"}, .urls = &.{ "https://bücher.de/a", "https://xn--bcher-kva.de/a", "https://books.de/" }, .matches = &.{ true, true, false } },
        .{ .raw = &.{"http://[::1]/*"}, .normalized = &.{"http://[::1]/*"}, .urls = &.{ "http://[::1]:8000/a", "http://[::2]/a" }, .matches = &.{ true, false } },
        .{ .raw = &.{"https://example.test/%2F*"}, .normalized = &.{"https://example.test/%2F*"}, .urls = &.{ "https://example.test/%2Ffile", "https://example.test/elsewhere" }, .matches = &.{ true, false } },
    };
    for (cases) |case| for ([_]bool{ false, true }) |background| {
        errdefer std.debug.print("patterns {s}, parsed in the background: {}\n", .{ case.raw[0], background });
        const request = try w.json(.{ .manifest = .{ .host_permissions = case.raw }, .reviewed = case.raw, .urls = case.urls, .background = background });
        const result = try checkPatterns(&w, request);
        try std.testing.expectEqual(0, result.code);
        const metadata = try requireField(result.json, "metadata");
        try expectStrings(try requireField(metadata, "grants"), case.normalized);
        try expectStrings(try requireField(metadata, "resolved"), case.normalized);
        const matches = try requireArray(try requireField(metadata, "matches"));
        try std.testing.expectEqual(case.matches.len, matches.len);
        for (matches, case.matches) |got, want| try std.testing.expectEqual(Value{ .bool = want }, got);
    };
}

test "extension package: optional, excluded and non-web patterns never become grants" {
    var w: Work = try .init();
    defer w.deinit();
    const manifest =
        \\{"permissions": ["storage", "https://legacy.test/*"], "host_permissions": ["file:///*", "ftp://files.test/*"],
        \\ "optional_permissions": ["https://optional-legacy.test/*"], "optional_host_permissions": ["https://optional.test/*"],
        \\ "content_scripts": [{"matches": ["https://content.test/*"], "exclude_matches": ["https://content.test/private/*"]}]}
    ;
    const result = try checkPatterns(&w, try w.print("{{\"manifest\": {s}}}", .{manifest}));
    try std.testing.expectEqual(0, result.code);
    const metadata = try requireField(result.json, "metadata");
    try expectStrings(try requireField(metadata, "grants"), &.{ "https://legacy.test/*", "https://content.test/*" });
    try expectStringSet(try requireField(metadata, "optional"), &.{ "https://optional.test/*", "https://optional-legacy.test/*" });
    try std.testing.expectEqual(2, (try requireArray(try requireField(metadata, "warnings"))).len);
    for ([_][]const u8{ "file:///*", "ftp://files.test/*", "https://optional.test/*", "https://optional-legacy.test/*", "https://unrequested.test/*", "<all_urls>" }) |grant| {
        try expectPatternsRefused(&w, try w.print("{{\"manifest\": {s}, \"reviewed\": [\"{s}\"]}}", .{ manifest, grant }));
    }
}

test "extension package: malformed patterns are rejected at every pattern boundary" {
    var w: Work = try .init();
    defer w.deinit();
    // JSON values, since some are not strings at all.
    const invalid = [_][]const u8{
        "\"\"",                                               "\"https://example.test\"",            "\"https://user@example.test/*\"",
        "\"https://example.test:443/*\"",                     "\"https://bad*host/*\"",              "\"https://exa%6dple.test/*\"",
        "\"https://example.test?query/*\"",                   "\"https://example.test#fragment/*\"", "\"https://example.test/\\u0000*\"",
        "\"https://example.test/\\n*\"",                      "\"file://missing-path\"",             "\"origami://settings/*\"",
        "\"https://" ++ @as([1024]u8, @splat('a')) ++ "/*\"", "true",                                "null",
        "{}",
    };
    const variants = [_][]const u8{
        "{{\"manifest\": {{\"host_permissions\": [{s}]}}}}",
        "{{\"manifest\": {{\"optional_host_permissions\": [{s}]}}}}",
        "{{\"manifest\": {{\"content_scripts\": [{{\"matches\": [{s}]}}]}}}}",
        "{{\"manifest\": {{\"content_scripts\": [{{\"matches\": [\"https://example.test/*\"], \"exclude_matches\": [{s}]}}]}}}}",
        "{{\"manifest\": {{\"host_permissions\": [\"https://example.test/*\"]}}, \"reviewed\": [\"https://example.test/*\", {s}]}}",
    };
    for (invalid) |pattern| {
        inline for (variants) |variant| try expectPatternsRefused(&w, try w.print(variant, .{pattern}));
    }
    var many: std.Io.Writer.Allocating = .init(w.alloc());
    try many.writer.writeByte('[');
    for (0..2049) |i| try many.writer.writeAll(if (i == 0) "\"https://example.test/*\"" else ", \"https://example.test/*\"");
    try many.writer.writeByte(']');
    for ([_][]const u8{ "null", "{}", "\"https://example.test/*\"", many.written() }) |value| {
        const result = try checkPatterns(&w, try w.print("{{\"manifest\": {{\"host_permissions\": {s}}}}}", .{value}));
        if (result.code != 1) return fail("host_permissions {s} were accepted", .{value[0..@min(value.len, 40)]});
    }
}

test "extension package: signed packages use the shared pattern validation and normalization" {
    var w: Work = try .init();
    defer w.deinit();
    const host_permissions =
        \\"manifest_version": 3, "name": "Patterns", "version": "1", "host_permissions": ["*://BÜCHER.de/*", "https://xn--bcher-kva.de/*"]
    ;
    const result = try preparePackage(&w, try signedCrx(&w, try zipArchive(&w, &.{}, "{" ++ host_permissions ++ "}"), .{}), .{});
    try std.testing.expectEqual(0, result.code);
    try expectStrings(try requireField(try requireField(result.json, "metadata"), "grantableHostPermissions"), &.{ "http://xn--bcher-kva.de/*", "https://xn--bcher-kva.de/*" });
    try cwd.deleteTree(io, w.staging);
    const optional = "{" ++ host_permissions ++ ", \"optional_host_permissions\": [\"https://bad*host/*\"]}";
    try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, &.{}, optional), .{}), .{});
}

test "extension package: RSA and EC developer proofs extract and enumerate permissions" {
    var w: Work = try .init();
    defer w.deinit();
    for ([_]KeyAlgorithm{ .rsa, .ec }) |algorithm| {
        errdefer std.debug.print("{t} developer key\n", .{algorithm});
        const result = try preparePackage(&w, try signedCrx(&w, null, .{ .algorithm = algorithm }), .{ .algorithm = algorithm });
        try std.testing.expectEqual(0, result.code);
        const metadata = try requireField(result.json, "metadata");
        try std.testing.expectEqualStrings(&extensionId((try developerKey(algorithm)).public), try requireString(try requireField(metadata, "id")));
        try std.testing.expectEqual(Value{ .bool = false }, try requireField(metadata, "publisherVerified"));
        try expectStrings(try requireField(metadata, "permissions"), &.{ "storage", "activeTab" });
        try expectStrings(try requireField(metadata, "optionalPermissions"), &.{"nativeMessaging"});
        // The optional host is left out; so is file://, which only warns.
        try expectStringSet(try requireField(metadata, "grantableHostPermissions"), &.{ "https://example.test/*", "http://*/*", "https://*/*" });
        const warnings = try requireField(metadata, "warnings");
        try expectSome(warnings, "file://");
        try expectSome(warnings, "nativeMessaging");
        try std.testing.expectEqual(64, (try requireString(try requireField(metadata, "packageSHA256"))).len);
        const extracted = try requireString(try requireField(result.json, "directory"));
        if (!std.mem.startsWith(u8, extracted, w.staging) or !std.mem.startsWith(u8, extracted[w.staging.len..], "/"))
            return fail("extracted to {s}, outside {s}", .{ extracted, w.staging });
        const manifest_path = try std.fs.path.join(w.alloc(), &.{ extracted, "manifest.json" });
        const manifest = try std.json.parseFromSliceLeaky(Value, w.alloc(), try cwd.readFileAlloc(io, manifest_path, w.alloc(), .limited(1 << 16)), .{});
        try std.testing.expectEqual(Value{ .integer = 3 }, try requireField(manifest, "manifest_version"));
    }
}

test "extension package: production requires the store publisher even with a valid developer" {
    var w: Work = try .init();
    defer w.deinit();
    try expectRefused(&w, try signedCrx(&w, null, .{}), .{ .publisher = true });
}

test "extension package: tampering, a wrong identity, no signature and corrupt headers" {
    var w: Work = try .init();
    defer w.deinit();
    const valid = try signedCrx(&w, null, .{});
    const tampered = try w.alloc().dupe(u8, valid);
    tampered[tampered.len - 1] ^= 1;
    try expectRefused(&w, tampered, .{});
    try expectRefused(&w, valid, .{ .expected = &@as([32]u8, @splat('a')) });
    try expectRefused(&w, try signedCrx(&w, null, .{ .claimed = &@as([16]u8, @splat(0)) }), .{ .expected = &@as([32]u8, @splat('a')) });
    const zip = try zipArchive(&w, &.{}, null);
    try expectRefused(&w, try crxFile(&w, 3, 0, "", zip), .{});
    try expectRefused(&w, try crxFile(&w, 2, 0, "", zip), .{});
    try expectRefused(&w, try crxFile(&w, 3, 0xffffffff, "", zip), .{});
    try expectRefused(&w, try std.mem.concat(w.alloc(), u8, &.{ "PK", valid[2..] }), .{});
}

test "extension package: signed path traversal, absolute paths, backslashes and symlinks" {
    var w: Work = try .init();
    defer w.deinit();
    for ([_][]const u8{ "../escaped", "/absolute", "dir/../../escaped", "dir\\escaped", "dir//empty", "./dot", "file:scheme" }) |path| {
        errdefer std.debug.print("entry {s}\n", .{path});
        try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, &.{.{ .name = path, .data = "unsafe" }}, null), .{}), .{});
    }
    try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, &.{.{ .name = "link", .data = "../../escaped", .symlink = true }}, null), .{}), .{});
    try std.testing.expect(!pathExists(try w.path("escaped")));
}

test "extension package: duplicates, case collisions and files where a directory belongs" {
    var w: Work = try .init();
    defer w.deinit();
    const cases = [_][2]ZipEntry{
        .{ .{ .name = "Name.js", .data = "a" }, .{ .name = "name.js", .data = "b" } },
        .{ .{ .name = "dir", .data = "file" }, .{ .name = "dir/child.js", .data = "child" } },
        .{ .{ .name = "same.js", .data = "a" }, .{ .name = "same.js", .data = "b" } },
    };
    for (&cases) |*entries| {
        errdefer std.debug.print("entries {s} and {s}\n", .{ entries[0].name, entries[1].name });
        try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, entries, null), .{}), .{});
    }
}

test "extension package: encryption, CRC disagreement, truncation and expansion limits" {
    var w: Work = try .init();
    defer w.deinit();
    const zip = try zipArchive(&w, &.{}, null);
    const central = std.mem.indexOf(u8, zip, "PK\x01\x02").?;
    const encrypted = try w.alloc().dupe(u8, zip);
    encrypted[6] |= 1; // the encrypted flag, in the local header and the central directory
    encrypted[central + 8] |= 1;
    try expectRefused(&w, try signedCrx(&w, encrypted, .{}), .{});
    const local_crc = try w.alloc().dupe(u8, zip);
    local_crc[14] ^= 1;
    try expectRefused(&w, try signedCrx(&w, local_crc, .{}), .{});
    const both_crcs = try w.alloc().dupe(u8, zip);
    both_crcs[14] ^= 1;
    both_crcs[central + 16] ^= 1;
    try expectRefused(&w, try signedCrx(&w, both_crcs, .{}), .{});
    try expectRefused(&w, try signedCrx(&w, zip[0 .. zip.len - 8], .{}), .{});
    const bomb = try w.alloc().alloc(u8, 2 * 1024 * 1024);
    @memset(bomb, '0');
    try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, &.{.{ .name = "bomb.txt", .data = bomb }}, null), .{}), .{});
    const crowd = try w.alloc().alloc(ZipEntry, 8193);
    for (crowd, 0..) |*entry, i| entry.* = .{ .name = try w.print("entries/{d}", .{i}) };
    try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, crowd, null), .{}), .{});
}

test "extension package: manifest version, permissions and resources are validated" {
    var w: Work = try .init();
    defer w.deinit();
    for ([_][]const u8{
        \\{"manifest_version": 2, "name": "Old", "version": "1"}
        ,
        \\{"manifest_version": true, "name": "Boolean", "version": "1"}
        ,
        \\{"manifest_version": 3, "name": "Version", "version": "01.0"}
        ,
        \\{"manifest_version": 3, "name": "Permission", "version": "1", "permissions": [true]}
        ,
        \\{"manifest_version": 3, "name": "Worker", "version": "1", "background": {"service_worker": "../worker.js"}}
        ,
        \\{"manifest_version": 3, "name": "Missing", "version": "1", "background": {"service_worker": "missing.js"}}
        ,
        \\{"manifest_version": 3, "name": "Host", "version": "1", "host_permissions": ["https://user@example.test/*"]}
    }) |manifest| {
        errdefer std.debug.print("manifest {s}\n", .{manifest});
        try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, &.{}, manifest), .{}), .{});
    }
}

test "extension package: localized metadata and an unknown permission warning" {
    var w: Work = try .init();
    defer w.deinit();
    const manifest =
        \\{"manifest_version": 3, "name": "__MSG_name__", "version": "1", "description": "__MSG_description__", "default_locale": "en", "permissions": ["fontSettings"], "action": {"default_popup": ""}}
    ;
    // Message names are matched without regard to case.
    const messages =
        \\{"Name": {"message": "Localized fixture"}, "description": {"message": "Localized description"}}
    ;
    const localized = try zipArchive(&w, &.{ .{ .name = "_locales/en/messages.json", .data = messages }, .{ .name = "assets/żółw.txt", .data = "utf8" } }, manifest);
    const result = try preparePackage(&w, try signedCrx(&w, localized, .{}), .{});
    try std.testing.expectEqual(0, result.code);
    const metadata = try requireField(result.json, "metadata");
    try std.testing.expectEqualStrings("Localized fixture", try requireString(try requireField(metadata, "name")));
    try std.testing.expectEqualStrings("Localized description", try requireString(try requireField(metadata, "description")));
    try expectSome(try requireField(metadata, "warnings"), "fontSettings");
    try cwd.deleteTree(io, w.staging);
    // Without its messages, and with a locale outside _locales.
    try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, &.{}, manifest), .{}), .{});
    const escaping = try std.mem.replaceOwned(u8, w.alloc(), manifest, "\"en\"", "\"../en\"");
    try expectRefused(&w, try signedCrx(&w, try zipArchive(&w, &.{}, escaping), .{}), .{});
    // Plain names need no messages, even next to that locale.
    const plain =
        \\{"manifest_version": 3, "name": "Fixture", "version": "1", "description": "", "default_locale": "../en", "permissions": ["fontSettings"], "action": {"default_popup": ""}}
    ;
    const unlocalized = try preparePackage(&w, try signedCrx(&w, try zipArchive(&w, &.{}, plain), .{}), .{});
    try std.testing.expectEqual(0, unlocalized.code);
    try std.testing.expectEqualStrings("", try requireString(try requireField(try requireField(unlocalized.json, "metadata"), "description")));
}

test "extension package: a symlinked or world-writable staging root is refused" {
    var w: Work = try .init();
    defer w.deinit();
    const real = try w.path("real");
    const linked = try w.path("linked");
    try cwd.createDir(io, real, .default_dir);
    try cwd.symLink(io, real, linked, .{ .is_directory = true });
    try expectRefused(&w, try signedCrx(&w, null, .{}), .{ .staging = linked });
    try cwd.setFilePermissions(io, real, @fromBackingInt(0o777), .{});
    try expectRefused(&w, try signedCrx(&w, null, .{}), .{ .staging = real });
    try std.testing.expect(try isEmptyDir(real));
}

test "extension package: store listing and redirect allowlists" {
    var w: Work = try .init();
    defer w.deinit();
    const id = extensionId((try developerKey(.ec)).public);
    const valid = [_][]const u8{
        &id,
        "https://chromewebstore.google.com/detail/original-fixture/" ++ id,
        "https://chromewebstore.google.com/detail/original-fixture/" ++ id ++ "?hl=en",
        "https://chrome.google.com/webstore/detail/original-fixture/" ++ id,
    };
    for (valid) |source| {
        errdefer std.debug.print("listing {s}\n", .{source});
        try std.testing.expectEqualStrings(&id, try storeId(&w, source) orelse return error.TestUnexpectedResult);
    }
    const upper = std.ascii.upperString(try w.alloc().alloc(u8, id.len), &id);
    const refused = [_][]const u8{
        upper,
        &@as([32]u8, @splat('z')),
        "http://chromewebstore.google.com/detail/name/" ++ id,
        "https://chromewebstore.google.com.evil.test/detail/name/" ++ id,
        "https://user@chromewebstore.google.com/detail/name/" ++ id,
        "https://chromewebstore.google.com:444/detail/name/" ++ id,
        "https://chromewebstore.google.com/detail/name/" ++ id ++ "/extra",
        "https://chromewebstore.google.com/detail/name/" ++ id ++ "#fragment",
        "https://chromewebstore.google.com/detail/%2f../" ++ id,
        "https://chromewebstore.google.com/detail/../" ++ id,
        "https://chromewebstore.google.com/detail/./" ++ id,
    };
    for (refused) |source| {
        if (try storeId(&w, source) != null) return fail("listing {s} was accepted", .{source});
    }
    for ([_][]const u8{
        "https://clients2.google.com/service/update2/crx?x=sample",
        "https://clients2.googleusercontent.com/crx/blobs/example/crx",
    }) |url| if (!try downloadAllowed(&w, url)) return fail("download {s} was refused", .{url});
    for ([_][]const u8{
        "http://clients2.google.com/service/update2/crx",
        "https://clients2.google.com.evil.test/service/update2/crx",
        "https://evil.googleusercontent.com/crx/blobs/crx",
        "https://user@clients2.googleusercontent.com/crx/blobs/crx",
        "https://clients2.googleusercontent.com/other/crx",
    }) |url| if (try downloadAllowed(&w, url)) return fail("download {s} was allowed", .{url});
}

test "extension package: Unicode listing names keep strict origin and path boundaries" {
    var w: Work = try .init();
    defer w.deinit();
    const id = "nmgcefdhjpjefhgcpocffdlibknajbmj";
    for ([_][]const u8{ "mymind-—-an-extension-for", "żółw-日本語", "cafe\u{301}", "bookmark-🧠" }) |slug| {
        for ([_][]const u8{ slug, try percentEncode(&w, slug) }) |name| {
            for ([_][]const u8{ "https://chromewebstore.google.com/detail", "https://chrome.google.com/webstore/detail" }) |base| {
                const source = try w.print("{s}/{s}/{s}?hl=en-US", .{ base, name, id });
                errdefer std.debug.print("listing {s}\n", .{source});
                try std.testing.expectEqualStrings(id, try storeId(&w, source) orelse return error.TestUnexpectedResult);
            }
        }
    }
    for ([_][]const u8{ "%2F", "%5C", "%252F", "%2E", "%2E%2E", "%00", "%0A", "%C0%AF", "%FF", "%GG", "name%3Fquery", "name%23fragment", "name%20space" }) |name| {
        const source = try w.print("https://chromewebstore.google.com/detail/{s}/{s}", .{ name, id });
        if (try storeId(&w, source) != null) return fail("listing {s} was accepted", .{source});
    }
}

test "extension package: cancellation finishes once without staging a package" {
    var w: Work = try .init();
    defer w.deinit();
    const output = try packageHelper(&w, &.{ "--cancel", "eimadpbcbfnmbkopoojfekhnkhdbieeh", w.staging });
    if (output.code != 1) return fail("--cancel exited {d}:\n{s}", .{ output.code, output.stderr });
    try std.testing.expectEqual(1, std.mem.count(u8, std.mem.trimEnd(u8, output.stdout, "\n"), "\n") + 1);
    const result = try std.json.parseFromSliceLeaky(Value, w.alloc(), output.stdout, .{});
    const message = try std.ascii.allocLowerString(w.alloc(), try requireString(try requireField(result, "error")));
    try std.testing.expect(std.mem.indexOf(u8, message, "cancel") != null);
    try std.testing.expect(try isEmptyDir(w.staging));
}
