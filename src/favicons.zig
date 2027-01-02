//! Main-thread, session-only LRU cache. Coalesces loads; failed icons expire after 60s.
const std = @import("std");
const o = @import("objc.zig");
const a = @import("address.zig");
const allocator = std.heap.c_allocator;
extern "c" fn origami_icon_fetch(o.Id, ?*anyopaque, *const fn (?*anyopaque, o.Id) callconv(.c) void) o.Id;
extern "c" fn origami_web_icons_attach(o.Id) void;
extern "c" fn origami_web_icon_start(o.Id, ?*anyopaque, *const fn (?*anyopaque, o.Id) callconv(.c) void) void;
pub const max_entries = 128; // 128 × 32 × 32 × 4 = 512 KiB of cached pixels.
pub const max_concurrent = 4;
pub const Result = union(enum) { pending, ready: o.Id };
const Entry = struct {
    owner: ?*Cache,
    request: o.Id = null,
    transport: enum { direct, webkit, both } = .direct,
    key: o.Id,
    image: o.Id = null,
    state: enum { queued, loading, ready } = .queued,
    touched: u64 = 0,
    expiry: f64 = std.math.inf(f64),
    fn destroy(self: *Entry) void {
        o.release(self.request);
        o.release(self.key);
        o.release(self.image);
        allocator.destroy(self);
    }
    fn retire(self: *Entry) void {
        // In-flight callbacks own their entry until they return.
        if (self.state == .loading) {
            self.owner = null;
            o.send(self.request, "invalidateAndCancel", void, .{});
        } else self.destroy();
    }
};
const Page = struct { origin: o.Id, entry: *Entry, touched: u64 };
pub const Cache = struct {
    // Borrow cached entries: origin hints never keep evicted image pixels alive.
    pages: std.ArrayList(Page) = .empty,
    entries: std.ArrayList(*Entry) = .empty,
    active: usize = 0,
    clock: u64 = 0,
    changed: ?*const fn () void = null,
    fetch: *const fn (o.Id, ?*anyopaque, *const fn (?*anyopaque, o.Id) callconv(.c) void) callconv(.c) o.Id = origami_icon_fetch,
    pub fn deinit(self: *Cache) void {
        for (self.pages.items) |page| o.release(page.origin);
        self.pages.deinit(allocator);
        self.pages = .empty;
        for (self.entries.items) |entry| entry.retire();
        self.entries.deinit(allocator);
        self.entries = .empty;
        self.active = 0;
    }
    pub fn get(self: *Cache, url: o.Id, now: f64) Result {
        return self.getWithOffer(url, now, null);
    }
    pub fn attach(self: *Cache, web: o.Id) void {
        if (self.fetch == origami_icon_fetch) origami_web_icons_attach(web);
    }
    /// A WebKit offer is consumed only on a cache miss. The regular queue
    /// bounds both loaders and coalesces tabs requesting the same icon.
    pub fn getWithOffer(self: *Cache, url: o.Id, now: f64, offer: o.Id) Result {
        const scheme = o.text(o.send(url, "scheme", o.Id, .{}));
        if (!std.mem.eql(u8, scheme, "http") and !std.mem.eql(u8, scheme, "https")) return .{ .ready = null };
        self.clock += 1;
        const key = a.absolute(url);
        var replacing_direct = false;
        for (self.entries.items, 0..) |entry, i| if (std.mem.eql(u8, o.text(entry.key), key)) {
            // WebKit may offer a site icon after a slow document triggered
            // the fallback. Prefer its request to a stalled or failed one.
            replacing_direct = offer != null and entry.transport == .direct and entry.image == null and entry.expiry > now;
            if (entry.expiry <= now or replacing_direct) {
                self.remove(i);
                break;
            }
            entry.touched = self.clock;
            return if (entry.state == .ready) .{ .ready = entry.image } else .pending;
        };
        if (self.entries.items.len == max_entries) {
            var oldest: ?usize = null;
            for (self.entries.items, 0..) |entry, i| if (entry.state == .ready and (oldest == null or entry.touched < self.entries.items[oldest.?].touched)) {
                oldest = i;
            };
            if (oldest) |i| self.remove(i) else return .{ .ready = null };
        }
        const entry = allocator.create(Entry) catch return .{ .ready = null };
        entry.* = .{
            .owner = self,
            .key = o.retain(o.string(key)),
            .touched = self.clock,
            .request = o.retain(offer),
            .transport = if (replacing_direct) .both else if (offer != null) .webkit else .direct,
        };
        self.entries.append(allocator, entry) catch {
            entry.destroy();
            return .{ .ready = null };
        };
        self.pump();
        return .pending;
    }
    /// Read a known site's icon without starting a network request. This cache
    /// belongs to the browsing session, including each separate private root.
    pub fn forPage(self: *Cache, url: o.Id) o.Id {
        const origin = a.origin(url) orelse return null;
        for (self.pages.items) |*page| {
            if (!std.mem.eql(u8, o.text(page.origin), o.text(origin))) continue;
            self.clock += 1;
            page.touched = self.clock;
            page.entry.touched = self.clock;
            return page.entry.image;
        }
        return null;
    }

    pub fn rememberPage(self: *Cache, url: o.Id, icon_url: o.Id) void {
        const origin = a.origin(url) orelse return;
        for (self.entries.items) |entry| {
            if (entry.state != .ready or entry.image == null or !std.mem.eql(u8, o.text(entry.key), a.absolute(icon_url))) continue;
            self.clock += 1;
            for (self.pages.items) |*page| {
                if (!std.mem.eql(u8, o.text(page.origin), o.text(origin))) continue;
                page.entry = entry;
                page.touched = self.clock;
                return;
            }
            if (self.pages.items.len == max_entries) {
                var oldest: usize = 0;
                for (self.pages.items, 0..) |page, i| if (page.touched < self.pages.items[oldest].touched) {
                    oldest = i;
                };
                o.release(self.pages.swapRemove(oldest).origin);
            }
            const key = o.retain(origin);
            self.pages.append(allocator, .{ .origin = key, .entry = entry, .touched = self.clock }) catch o.release(key);
            return;
        }
    }

    fn remove(self: *Cache, i: usize) void {
        const entry = self.entries.orderedRemove(i);
        var page_index: usize = 0;
        while (page_index < self.pages.items.len) {
            if (self.pages.items[page_index].entry == entry) {
                o.release(self.pages.swapRemove(page_index).origin);
            } else page_index += 1;
        }
        if (entry.state == .loading) self.active -= 1;
        entry.retire();
    }
    fn pump(self: *Cache) void {
        for (self.entries.items) |entry| {
            if (self.active == max_concurrent) break;
            if (entry.state != .queued) continue;
            entry.state = .loading;
            self.active += 1;
            if (entry.request) |offer| {
                origami_web_icon_start(offer, entry, completed);
            } else {
                entry.request = self.fetch(a.url(o.text(entry.key)), entry, completed);
            }
        }
    }
};
fn completed(context: ?*anyopaque, image: o.Id) callconv(.c) void {
    const entry: *Entry = @ptrCast(@alignCast(context.?));
    const self = entry.owner orelse {
        entry.destroy();
        return;
    };
    o.release(entry.request);
    // A site may only publish one URL. Give the anonymous fetcher a
    // chance at it before caching a failure, keeping the same queue slot.
    if (image == null and entry.transport == .webkit) {
        entry.transport = .both;
        entry.request = self.fetch(a.url(o.text(entry.key)), entry, completed);
        return;
    }
    entry.request = null;
    entry.image = o.retain(image);
    entry.state = .ready;
    entry.expiry = if (image == null) @import("store.zig").now() + 60 else std.math.inf(f64);
    self.active -= 1;
    self.pump();
    if (self.changed) |changed| changed();
}

const Fake = struct {
    var contexts: [512]?*anyopaque = undefined;
    var count: usize = 0;
    fn fetch(_: o.Id, context: ?*anyopaque, _: *const fn (?*anyopaque, o.Id) callconv(.c) void) callconv(.c) o.Id {
        contexts[count] = context;
        count += 1;
        return null;
    }
};
test "favicon cache coalesces in-flight requests bounds concurrency and memory and expires failures" {
    const pool = o.pool();
    defer o.release(pool);
    Fake.count = 0;
    var cache = Cache{ .fetch = Fake.fetch };
    defer cache.deinit();
    const image = o.send(o.cls("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", o.Id, .{ o.string("globe"), @as(o.Id, null) });
    const now = @import("store.zig").now();
    const url = a.url("https://icons.test/shared.png");
    try std.testing.expect(cache.get(url, now) == .pending);
    try std.testing.expect(cache.get(url, now) == .pending);
    try std.testing.expectEqual(@as(usize, 1), Fake.count);
    completed(Fake.contexts[0], image);
    try std.testing.expectEqual(image, cache.get(url, now).ready);
    for (0..6) |i| {
        var text: [128]u8 = undefined;
        _ = cache.get(a.url(try std.fmt.bufPrint(&text, "https://icons.test/{d}.png", .{i})), now);
    }
    try std.testing.expectEqual(@as(usize, 4), cache.active);
    try std.testing.expectEqual(@as(usize, 5), Fake.count);
    completed(Fake.contexts[1], null);
    try std.testing.expectEqual(@as(usize, 6), Fake.count);
    try std.testing.expectEqual(@as(usize, 4), cache.active);
    for (2..7) |i| completed(Fake.contexts[i], image);
    try std.testing.expectEqual(@as(usize, 0), cache.active);
    try std.testing.expect(cache.get(a.url("https://icons.test/0.png"), now).ready == null);
    const before = Fake.count;
    try std.testing.expect(cache.get(a.url("https://icons.test/0.png"), now + 61) == .pending);
    try std.testing.expectEqual(before + 1, Fake.count);
    completed(Fake.contexts[before], image);
    // Touch shared before filling the LRU, then prove cache remains strictly bounded.
    for (0..max_entries + 5) |i| {
        var text: [128]u8 = undefined;
        const key = a.url(try std.fmt.bufPrint(&text, "https://fill.test/{d}.png", .{i}));
        _ = cache.get(key, now);
        completed(Fake.contexts[Fake.count - 1], image);
        _ = cache.get(url, now);
    }
    try std.testing.expectEqual(@as(usize, max_entries), cache.entries.items.len);
    const requests = Fake.count;
    try std.testing.expectEqual(image, cache.get(url, now).ready);
    try std.testing.expectEqual(requests, Fake.count);
    _ = cache.get(a.url("file:///tmp/icon.png"), now);
    try std.testing.expectEqual(requests, Fake.count);
    _ = cache.get(a.url("https://pending.test/icon.png"), now);
    const pending = Fake.contexts[Fake.count - 1];
    cache.deinit();
    completed(pending, image); // Owner may disappear before networking returns.
}

extern "c" fn origami_icon_decode(o.Id) o.Id;
test "favicon decoding rejects invalid data and retains only a small raster" {
    const pool = o.pool();
    defer o.release(pool);
    const bytes = @embedFile("fixtures/favicon.png");
    const data = o.send(o.cls("NSData"), "dataWithBytes:length:", o.Id, .{ bytes.ptr, bytes.len });
    const image = origami_icon_decode(data);
    defer o.release(image);
    try std.testing.expect(image != null);
    const representations = o.send(image, "representations", o.Id, .{});
    const rep = o.send(representations, "objectAtIndex:", o.Id, .{@as(usize, 0)});
    try std.testing.expect(o.send(rep, "pixelsWide", isize, .{}) <= 32);
    try std.testing.expect(o.send(rep, "pixelsHigh", isize, .{}) <= 32);
    const invalid = o.send(o.string("not an image"), "dataUsingEncoding:", o.Id, .{@as(usize, 4)});
    try std.testing.expect(origami_icon_decode(invalid) == null);
}

test "favicon decoding accepts the formats sites serve as icons and no other" {
    const pool = o.pool();
    defer o.release(pool);
    inline for (.{ "png", "ico", "jpg", "gif", "webp" }) |format| {
        const bytes = @embedFile("fixtures/favicon." ++ format);
        const image = origami_icon_decode(o.send(o.cls("NSData"), "dataWithBytes:length:", o.Id, .{ bytes.ptr, bytes.len }));
        defer o.release(image);
        try std.testing.expect(image != null);
    }
    // macOS can draw each of the following, so only Origami's rule refuses them.
    const png = @embedFile("fixtures/favicon.png");
    const bitmap = o.send(o.cls("NSBitmapImageRep"), "imageRepWithData:", o.Id, .{o.send(o.cls("NSData"), "dataWithBytes:length:", o.Id, .{ png.ptr, png.len })});
    for ([_]usize{ 0, 1, 5 }) |format| { // TIFF, BMP, JPEG 2000
        const data = o.send(bitmap, "representationUsingType:properties:", o.Id, .{ format, o.send(o.cls("NSDictionary"), "dictionary", o.Id, .{}) });
        try std.testing.expect(o.send(o.cls("NSBitmapImageRep"), "imageRepWithData:", o.Id, .{data}) != null);
        try std.testing.expect(origami_icon_decode(data) == null);
    }
    const svg =
        \\<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="blue"/></svg>
    ;
    const data = o.send(o.cls("NSData"), "dataWithBytes:length:", o.Id, .{ svg.ptr, svg.len });
    const drawn = o.send(o.send(o.cls("NSImage"), "alloc", o.Id, .{}), "initWithData:", o.Id, .{data});
    defer o.release(drawn);
    try std.testing.expect(drawn != null and o.send(drawn, "isValid", bool, .{}));
    try std.testing.expect(origami_icon_decode(data) == null);
}

test "known page origins reuse cached favicons without fetching and stay session scoped" {
    const pool = o.pool();
    defer o.release(pool);
    Fake.count = 0;
    var cache = Cache{ .fetch = Fake.fetch };
    defer cache.deinit();
    var separate = Cache{ .fetch = Fake.fetch };
    defer separate.deinit();
    const page = a.url("https://cache.test/article");
    const icon = a.url("https://cdn.test/brand.png");
    const image = o.send(o.cls("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", o.Id, .{ o.string("star"), @as(o.Id, null) });
    try std.testing.expect(cache.get(icon, 0) == .pending);
    cache.rememberPage(page, icon); // An unfinished request cannot become a site hint.
    try std.testing.expect(cache.forPage(page) == null);
    completed(Fake.contexts[0], image);
    cache.rememberPage(page, icon);
    try std.testing.expectEqual(image, cache.forPage(a.url("https://CACHE.test:443/another/path")));
    try std.testing.expect(cache.forPage(a.url("https://other.test/article")) == null);
    try std.testing.expect(cache.forPage(a.url("http://cache.test/article")) == null);
    try std.testing.expect(separate.forPage(page) == null);
    try std.testing.expectEqual(@as(usize, 1), Fake.count);
    // Eviction must drop origin hints without retaining or dereferencing the old entry.
    for (0..max_entries) |i| {
        var buffer: [128]u8 = undefined;
        const url = a.url(try std.fmt.bufPrint(&buffer, "https://other.test/{d}.png", .{i}));
        _ = cache.get(url, 0);
        completed(Fake.contexts[Fake.count - 1], image);
    }
    try std.testing.expect(cache.forPage(page) == null);
    try std.testing.expectEqual(@as(usize, 0), cache.pages.items.len);
    // A shared CDN image cannot create an unbounded map of page origins either.
    const shared = a.url("https://other.test/127.png");
    for (0..max_entries + 5) |i| {
        var buffer: [128]u8 = undefined;
        cache.rememberPage(a.url(try std.fmt.bufPrint(&buffer, "https://site-{d}.test/page", .{i})), shared);
    }
    try std.testing.expectEqual(@as(usize, max_entries), cache.pages.items.len);
    cache.deinit();
    try std.testing.expect(cache.forPage(page) == null);
}
