const std = @import("std");
const o = @import("objc.zig");
const a = @import("address.zig");
const sql = @import("database.zig");
const model = @import("store.zig");
const observations = @import("observations.zig");
const Id = o.Id;
const alloc = std.heap.c_allocator;
extern "c" fn origami_destination(Id, Id) void;
extern "c" fn origami_download_cancel(Id, ?*anyopaque, *const fn (?*anyopaque, Id) callconv(.c) void) void;
extern "c" fn origami_download_start(Id, Id, Id, ?*anyopaque, *const fn (?*anyopaque, Id) callconv(.c) void) void;
fn value(id: Id) sql.Value {
    return if (id == null) .null else .{ .text = o.text(id) };
}
fn bytes(data: Id) sql.Value {
    if (data == null) return .null;
    const count = o.send(data, "length", usize, .{});
    if (count == 0) return .{ .blob = &.{} };
    return .{ .blob = o.send(data, "bytes", [*]const u8, .{})[0..count] };
}
pub fn discard(download: Id) void {
    o.send(download, "setDelegate:", void, .{@as(Id, null)});
    if (download != null) origami_download_cancel(download, null, ignoredCancellation);
}
fn ignoredCancellation(_: ?*anyopaque, _: Id) callconv(.c) void {}
extern "c" var NSURLQuarantinePropertiesKey: Id;
extern "c" var kLSQuarantineTypeKey: Id;
extern "c" var kLSQuarantineTypeWebDownload: Id;
/// Marks a file Origami wrote itself as a download from the web, so macOS
/// checks it before opening it, as it does the downloads WebKit writes. The
/// mark leaves out the address, which macOS would keep in a list of its own,
/// outside the profile and after a private window has closed. A volume that
/// cannot hold the mark keeps the file without it.
fn quarantine(file: Id) void {
    const record = o.send(o.cls("NSDictionary"), "dictionaryWithObject:forKey:", Id, .{ kLSQuarantineTypeWebDownload, kLSQuarantineTypeKey });
    _ = o.send(file, "setResourceValue:forKey:error:", bool, .{ record, NSURLQuarantinePropertiesKey, @as(Id, null) });
}
pub const Manager = struct {
    db: sql.Database,
    delegate: Id,
    items: std.ArrayList(*Item) = .empty,
    changed: ?*const fn () void = null,
    progress_changed: ?*const fn () void = null,
    pub fn deinit(self: *Manager) void {
        for (self.items.items) |item| {
            item.stopObserving();
            if (item.active) discard(item.download) else o.send(item.download, "setDelegate:", void, .{@as(Id, null)});
            item.manager = null;
            if (!item.pending) item.destroy();
        }
        self.items.deinit(alloc);
    }
    pub fn restore(self: *Manager) !void {
        try self.db.exec("UPDATE downloads SET status='interrupted',error='Download interrupted when Origami quit.' WHERE status='downloading'");
    }
    pub fn directory(self: *Manager) Id {
        const saved = self.db.setting("downloads.directory") catch null;
        return if (saved != null) a.url(o.text(saved)) else o.send(o.cls("NSURL"), "fileURLWithPath:", Id, .{o.send(o.string("~/Downloads"), "stringByExpandingTildeInPath", Id, .{})});
    }
    pub fn accept(self: *Manager, download: Id) !void {
        const item = try alloc.create(Item);
        const source = o.send(o.send(download, "originalRequest", Id, .{}), "URL", Id, .{});
        item.* = .{ .manager = self, .id = o.retain(model.uuid()), .download = o.retain(download) };
        errdefer {
            o.release(item.id);
            o.release(item.download);
            alloc.destroy(item);
        }
        const name = o.send(source, "lastPathComponent", Id, .{});
        try self.db.execute("INSERT INTO downloads(id,source,name,status,started_at) VALUES (?,?,?,'downloading',?)", &.{ value(item.id), if (source == null) .null else .{ .text = a.absolute(source) }, value(if (o.text(name).len == 0) o.string("Download") else name), .{ .real = model.now() } });
        try self.items.append(alloc, item);
        o.send(download, "setDelegate:", void, .{self.delegate});
        item.observe();
        self.notify();
    }
    pub fn contains(self: *Manager, download: Id) bool {
        return self.itemFor(download) != null;
    }
    fn itemFor(self: *Manager, download: Id) ?*Item {
        for (self.items.items) |item| if (item.download == download) {
            return item;
        };
        return null;
    }
    pub fn destination(self: *Manager, download: Id, name: Id, handler: Id) void {
        self.chooseDestination(download, name, handler) catch {
            origami_destination(handler, null);
        };
    }
    fn chooseDestination(self: *Manager, download: Id, name: Id, handler: Id) !void {
        const item = self.itemFor(download) orelse return error.UnknownDownload;
        const chosen = try self.availableDestination(name);
        try self.db.execute("UPDATE downloads SET destination=?,name=? WHERE id=?", &.{ .{ .text = a.absolute(chosen) }, value(o.send(chosen, "lastPathComponent", Id, .{})), value(item.id) });
        origami_destination(handler, chosen);
        self.notify();
    }
    pub fn saveData(self: *Manager, source: Id, name: Id, data: Id) !void {
        if (data == null or o.send(data, "length", usize, .{}) == 0) return error.EmptyDownload;
        const chosen = try self.availableDestination(name);
        const id = model.uuid();
        const size: i64 = @intCast(o.send(data, "length", usize, .{}));
        try self.db.execute("INSERT INTO downloads(id,source,destination,name,status,started_at,received_bytes,total_bytes,fraction) VALUES (?,?,?,?,'downloading',?,?,?,0)", &.{ value(id), if (source == null) .null else .{ .text = a.absolute(source) }, .{ .text = a.absolute(chosen) }, value(o.send(chosen, "lastPathComponent", Id, .{})), .{ .real = model.now() }, .{ .integer = size }, .{ .integer = size } });
        var error_: Id = null;
        if (!o.send(data, "writeToURL:options:error:", bool, .{ chosen, @as(usize, 1), &error_ })) {
            try self.db.execute("UPDATE downloads SET status='failed',error=? WHERE id=?", &.{ value(o.send(error_, "localizedDescription", Id, .{})), value(id) });
            self.notify();
            return error.DownloadWriteFailed;
        }
        quarantine(chosen);
        try self.db.execute("UPDATE downloads SET status='completed',fraction=1 WHERE id=?", &.{value(id)});
        self.notify();
    }
    fn availableDestination(self: *Manager, name: Id) !Id {
        const safe = o.send(name, "lastPathComponent", Id, .{});
        const filename = if (o.text(safe).len == 0 or std.mem.eql(u8, o.text(safe), ".") or std.mem.eql(u8, o.text(safe), "..")) o.string("Download") else safe;
        const base = o.send(filename, "stringByDeletingPathExtension", Id, .{});
        const ext = o.send(filename, "pathExtension", Id, .{});
        const manager = o.send(o.cls("NSFileManager"), "defaultManager", Id, .{});
        const directory_url = self.directory();
        var directory_error: Id = null;
        if (!o.send(manager, "createDirectoryAtURL:withIntermediateDirectories:attributes:error:", bool, .{ directory_url, true, @as(Id, null), &directory_error })) return error.DownloadDirectoryUnavailable;
        var chosen: Id = null;
        var counter: usize = 0;
        while (counter < 100000) : (counter += 1) {
            var buffer: [4096]u8 = undefined;
            const candidate = if (counter == 0) filename else o.string(try std.fmt.bufPrint(&buffer, "{s} ({d}){s}{s}", .{ o.text(base), counter, if (o.text(ext).len == 0) "" else ".", o.text(ext) }));
            const url = o.send(directory_url, "URLByAppendingPathComponent:", Id, .{candidate});
            const exists = o.send(manager, "fileExistsAtPath:", bool, .{o.send(url, "path", Id, .{})});
            const reserved = try self.db.scalar("SELECT count(*) FROM downloads WHERE destination=? AND status='downloading'", &.{.{ .text = a.absolute(url) }});
            if (!exists and reserved == 0) {
                chosen = url;
                break;
            }
        }
        if (chosen == null) return error.NoDownloadDestination;
        return chosen;
    }
    pub fn finish(self: *Manager, download: Id) !void {
        const item = self.itemFor(download) orelse return;
        if (!item.active) return;
        try item.saveProgress();
        try self.db.execute("UPDATE downloads SET status='completed',fraction=1,error=NULL,resume_data=NULL WHERE id=?", &.{value(item.id)});
        item.stopObserving();
        item.active = false;
        self.notify();
    }
    pub fn fail(self: *Manager, download: Id, error_: Id, resume_data: Id) !void {
        const item = self.itemFor(download) orelse return;
        if (!item.active) return;
        try item.saveProgress();
        try self.db.execute("UPDATE downloads SET status='failed',error=?,resume_data=? WHERE id=?", &.{ value(o.send(error_, "localizedDescription", Id, .{})), bytes(resume_data), value(item.id) });
        item.stopObserving();
        item.active = false;
        self.notify();
    }
    pub fn cancel(self: *Manager, id: []const u8) void {
        for (self.items.items) |item| if (item.active and std.mem.eql(u8, o.text(item.id), id)) {
            item.saveProgress() catch |err| std.debug.print("Origami download progress: {s}\n", .{@errorName(err)});
            item.stopObserving();
            item.active = false;
            // A retry's creation callback owns this item until it returns.
            if (item.pending) return;
            item.pending = true;
            origami_download_cancel(item.download, item, cancelled);
            return;
        };
    }
    pub fn retry(self: *Manager, id: []const u8, web: Id) !void {
        const q = try self.db.query("SELECT source,resume_data,status FROM downloads WHERE id=?", &.{.{ .text = id }});
        defer q.deinit();
        if (!try q.next() or std.mem.eql(u8, q.text(2), "downloading") or std.mem.eql(u8, q.text(2), "completed")) return;
        const source = if (q.isNull(0)) null else a.url(q.text(0));
        const resume_data = if (q.blob(1)) |data| o.send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ data.ptr, data.len }) else null;
        if (source == null and resume_data == null) return;
        const item = try alloc.create(Item);
        item.* = .{ .manager = self, .id = o.retain(o.string(id)), .download = null, .pending = true };
        errdefer item.destroy();
        try self.items.append(alloc, item);
        errdefer _ = self.items.pop();
        try self.db.execute("UPDATE downloads SET status='downloading',error=NULL WHERE id=?", &.{value(item.id)});
        self.notify();
        // WebKit can resume from the blob alone; NSURLRequest rejects a nil URL.
        const request = if (source != null) o.send(o.cls("NSURLRequest"), "requestWithURL:", Id, .{source}) else null;
        origami_download_start(web, request, resume_data, item, retried);
    }
    fn notify(self: *Manager) void {
        if (self.changed) |callback| callback();
    }
    fn cancelled(ctx: ?*anyopaque, data: Id) callconv(.c) void {
        const item: *Item = @ptrCast(@alignCast(ctx.?));
        item.pending = false;
        const manager = item.manager orelse {
            item.destroy();
            return;
        };
        manager.db.execute("UPDATE downloads SET status='cancelled',resume_data=?,error=NULL WHERE id=?", &.{ bytes(data), value(item.id) }) catch {};
        manager.notify();
    }
    fn retried(ctx: ?*anyopaque, download: Id) callconv(.c) void {
        const item: *Item = @ptrCast(@alignCast(ctx.?));
        item.pending = false;
        const manager = item.manager orelse {
            discard(download);
            item.destroy();
            return;
        };
        if (!item.active) {
            discard(download);
            manager.db.execute("UPDATE downloads SET status='cancelled',resume_data=NULL WHERE id=?", &.{value(item.id)}) catch {};
            manager.notify();
            return;
        }
        if (download == null) {
            item.active = false;
            manager.db.execute("UPDATE downloads SET status='failed',error='Could not restart download.' WHERE id=?", &.{value(item.id)}) catch {};
            manager.notify();
            return;
        }
        item.download = o.retain(download);
        o.send(download, "setDelegate:", void, .{manager.delegate});
        item.observe();
        manager.notify();
    }
};
const Item = struct {
    manager: ?*Manager,
    id: Id,
    download: Id,
    active: bool = true,
    pending: bool = false,
    observation: Id = null,
    fn observe(self: *Item) void {
        self.stopObserving();
        self.observation = observations.origami_observe_progress(o.send(self.download, "progress", Id, .{}), self, progressChanged);
    }
    fn stopObserving(self: *Item) void {
        observations.origami_observation_stop(self.observation);
        self.observation = null;
    }
    fn saveProgress(self: *Item) !void {
        const manager = self.manager orelse return;
        if (!self.active or self.download == null) return;
        const progress = o.send(self.download, "progress", Id, .{});
        const received: sql.Value = .{ .integer = o.send(progress, "completedUnitCount", i64, .{}) };
        const total: sql.Value = .{ .integer = o.send(progress, "totalUnitCount", i64, .{}) };
        const fraction: sql.Value = .{ .real = o.send(progress, "fractionCompleted", f64, .{}) };
        // KVO dependent keys can deliver the same snapshot more than once.
        try manager.db.execute("UPDATE downloads SET received_bytes=?,total_bytes=?,fraction=? WHERE id=? AND status='downloading' AND (received_bytes IS NOT ? OR total_bytes IS NOT ? OR fraction IS NOT ?)", &.{ received, total, fraction, value(self.id), received, total, fraction });
        if (manager.progress_changed) |callback| callback();
    }
    fn progressChanged(raw: ?*anyopaque, _: Id, _: c_uint) callconv(.c) void {
        std.debug.assert(o.send(o.cls("NSThread"), "isMainThread", bool, .{}));
        const self: *Item = @ptrCast(@alignCast(raw.?));
        self.saveProgress() catch |err| std.debug.print("Origami download progress: {s}\n", .{@errorName(err)});
    }
    fn destroy(self: *Item) void {
        self.stopObserving();
        o.release(self.download);
        o.release(self.id);
        alloc.destroy(self);
    }
};

test "downloads restore as interrupted and folder is persisted as a URL" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.open(":memory:");
    defer db.deinit();
    try db.exec("INSERT INTO downloads(id,name,status,started_at) VALUES ('one','file','downloading',1),('two','done','completed',2)");
    var manager = Manager{ .db = db, .delegate = null };
    defer manager.deinit();
    try manager.restore();
    try std.testing.expectEqualStrings("interrupted", o.text(try db.string("SELECT status FROM downloads WHERE id='one'", &.{})));
    try std.testing.expectEqualStrings("completed", o.text(try db.string("SELECT status FROM downloads WHERE id='two'", &.{})));
    try db.setSetting("downloads.directory", "file:///tmp/origami%20downloads/");
    try std.testing.expectEqualStrings("/tmp/origami downloads", o.text(o.send(manager.directory(), "path", Id, .{})));
}

test "download callbacks after window storage closes discard their detached state" {
    const pool = o.pool();
    defer o.release(pool);
    const db = try sql.Database.openEphemeral();
    var manager = Manager{ .db = db, .delegate = null };
    const cancel_item = try alloc.create(Item);
    cancel_item.* = .{ .manager = &manager, .id = o.retain(o.string("cancel")), .download = null, .active = false, .pending = true };
    const retry_item = try alloc.create(Item);
    retry_item.* = .{ .manager = &manager, .id = o.retain(o.string("retry")), .download = null, .pending = true };
    try manager.items.append(alloc, cancel_item);
    try manager.items.append(alloc, retry_item);
    manager.deinit();
    db.deinit();
    try std.testing.expect(cancel_item.manager == null and retry_item.manager == null);
    // These callbacks must neither query the closed database nor notify the UI.
    Manager.cancelled(cancel_item, null);
    Manager.retried(retry_item, null);
}

extern "c" fn origami_test_private_download() Id;
extern "c" fn origami_test_progress_background(Id, i64, i64) void;
extern "c" fn origami_test_resume_web(Id) Id;
fn drainProgressCallbacks() void {
    const until = o.send(o.cls("NSDate"), "dateWithTimeIntervalSinceNow:", Id, .{@as(f64, 0.03)});
    o.send(o.send(o.cls("NSRunLoop"), "mainRunLoop", Id, .{}), "runUntilDate:", void, .{until});
}
test "retry uses resume data without manufacturing a request for a missing source URL" {
    const pool = o.pool();
    defer o.release(pool);
    for ([_]bool{ false, true }) |private| {
        const db = if (private) try sql.Database.openEphemeral() else try sql.Database.open(":memory:");
        defer db.deinit();
        var manager = Manager{ .db = db, .delegate = null };
        defer manager.deinit();
        try db.exec("INSERT INTO downloads(id,name,status,started_at,resume_data) VALUES ('resume-only','report','interrupted',0,X'726573756d65'),('no-source','report','failed',0,NULL)");
        const download = origami_test_private_download();
        defer o.release(download);
        const web = origami_test_resume_web(download);
        defer o.release(web);
        try manager.retry("no-source", web);
        try std.testing.expectEqual(@as(usize, 0), manager.items.items.len);
        try manager.retry("resume-only", web);
        try std.testing.expectEqual(@as(usize, 1), manager.items.items.len);
        try std.testing.expect(manager.contains(download));
        try std.testing.expectEqualStrings("resume", bytes(o.send(web, "resumeData", Id, .{})).blob);
        origami_test_progress_background(o.send(download, "progress", Id, .{}), 45, 100);
        drainProgressCallbacks();
        try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT received_bytes=45 AND status='downloading' FROM downloads WHERE id='resume-only'", &.{}));
        manager.cancel("resume-only");
        try std.testing.expectEqualStrings("cancelled", o.text(try db.string("SELECT status FROM downloads WHERE id='resume-only'", &.{})));
    }
}

test "progress observations persist on main, deduplicate and stop at every terminal lifecycle" {
    const pool = o.pool();
    defer o.release(pool);
    for ([_]bool{ false, true }) |private| {
        const db = if (private) try sql.Database.openEphemeral() else try sql.Database.open(":memory:");
        var manager = Manager{ .db = db, .delegate = null };
        var disposed = false;
        defer if (!disposed) {
            manager.deinit();
            db.deinit();
        };
        try db.exec("CREATE TEMP TABLE progress_writes(n); CREATE TEMP TRIGGER progress_write AFTER UPDATE OF received_bytes,total_bytes,fraction ON downloads BEGIN INSERT INTO progress_writes VALUES (1); END");
        const download = origami_test_private_download();
        defer o.release(download);
        const progress = o.send(download, "progress", Id, .{});
        try manager.accept(download);
        const item = manager.itemFor(download).?;
        // Several KVO keys and worker-thread notifications produce one snapshot.
        origami_test_progress_background(progress, 25, 100);
        drainProgressCallbacks();
        try std.testing.expectEqual(@as(i64, 25), try db.scalar("SELECT received_bytes FROM downloads", &.{}));
        try std.testing.expectEqual(@as(i64, 100), try db.scalar("SELECT total_bytes FROM downloads", &.{}));
        try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT count(*) FROM progress_writes", &.{}));
        origami_test_progress_background(progress, 25, 100);
        drainProgressCallbacks();
        try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT count(*) FROM progress_writes", &.{}));
        // Capture bytes synchronously in the terminal callback, before queued KVO.
        origami_test_progress_background(progress, 100, 100);
        try manager.finish(download);
        try std.testing.expect(item.observation == null and !item.active);
        origami_test_progress_background(progress, 12, 200);
        drainProgressCallbacks();
        try std.testing.expectEqual(@as(i64, 100), try db.scalar("SELECT received_bytes FROM downloads", &.{}));
        try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT fraction=1 AND status='completed' FROM downloads", &.{}));

        const failed = origami_test_private_download();
        defer o.release(failed);
        try manager.accept(failed);
        const failed_item = manager.itemFor(failed).?;
        const failed_progress = o.send(failed, "progress", Id, .{});
        origami_test_progress_background(failed_progress, 37, 100);
        const resume_data = o.send(o.cls("NSData"), "dataWithBytes:length:", Id, .{ "resume".ptr, @as(usize, 6) });
        try manager.fail(failed, null, resume_data);
        origami_test_progress_background(failed_progress, 99, 100);
        drainProgressCallbacks();
        try std.testing.expect(failed_item.observation == null);
        try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT received_bytes=37 AND status='failed' AND length(resume_data)=6 FROM downloads WHERE id=?", &.{value(failed_item.id)}));

        // Exercise the retry completion callback with a different progress object.
        const retry_item = try alloc.create(Item);
        retry_item.* = .{ .manager = &manager, .id = o.retain(failed_item.id), .download = null, .pending = true };
        try manager.items.append(alloc, retry_item);
        try db.execute("UPDATE downloads SET status='downloading' WHERE id=?", &.{value(retry_item.id)});
        const retry_download = origami_test_private_download();
        defer o.release(retry_download);
        Manager.retried(retry_item, retry_download);
        try std.testing.expect(retry_item.observation != null);
        origami_test_progress_background(o.send(retry_download, "progress", Id, .{}), 42, 100);
        drainProgressCallbacks();
        try std.testing.expectEqual(@as(i64, 42), try db.scalar("SELECT received_bytes FROM downloads WHERE id=?", &.{value(retry_item.id)}));
        manager.cancel(o.text(retry_item.id));
        try std.testing.expect(retry_item.observation == null);
        // Late finish/failure/progress may not resurrect a cancelled attempt.
        try manager.finish(retry_download);
        try manager.fail(retry_download, null, null);
        origami_test_progress_background(o.send(retry_download, "progress", Id, .{}), 100, 100);
        drainProgressCallbacks();
        try std.testing.expectEqual(@as(i64, 1), try db.scalar("SELECT received_bytes=42 AND status='cancelled' FROM downloads WHERE id=?", &.{value(retry_item.id)}));

        const pending_item = try alloc.create(Item);
        pending_item.* = .{ .manager = &manager, .id = o.retain(failed_item.id), .download = null, .pending = true };
        try manager.items.append(alloc, pending_item);
        try db.execute("UPDATE downloads SET status='downloading' WHERE id=?", &.{value(pending_item.id)});
        manager.cancel(o.text(pending_item.id));
        const cancelled_retry = origami_test_private_download();
        defer o.release(cancelled_retry);
        Manager.retried(pending_item, cancelled_retry);
        try std.testing.expect(pending_item.observation == null and !pending_item.active);
        try std.testing.expectEqualStrings("cancelled", o.text(try db.string("SELECT status FROM downloads WHERE id=?", &.{value(pending_item.id)})));

        const closing = origami_test_private_download();
        defer o.release(closing);
        try manager.accept(closing);
        const closing_progress = o.send(closing, "progress", Id, .{});
        origami_test_progress_background(closing_progress, 10, 100);
        manager.deinit();
        db.deinit();
        disposed = true;
        // A queued delivery and fresh worker-thread changes after storage closes.
        origami_test_progress_background(closing_progress, 20, 100);
        drainProgressCallbacks();
    }
}
