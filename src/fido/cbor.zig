//! Bounded CTAP CBOR. Values borrow their input; containers belong to the caller's arena.
const std = @import("std");
const A = std.mem.Allocator;
pub const Value = union(enum) {
    uint: u64,
    negative: u64,
    bytes: []const u8,
    text: []const u8,
    array: []const Value,
    map: []const Value.Entry,
    boolean: bool,
    null,
    pub const Entry = struct { key: Value, value: Value };
    pub fn int(n: i64) Value {
        return if (n >= 0) .{ .uint = @intCast(n) } else .{ .negative = @intCast(-(n + 1)) };
    }
    pub fn get(self: Value, key: Value) Value {
        if (self == .map) for (self.map) |e| {
            if (equal(e.key, key)) return e.value;
        };
        return .null;
    }
    pub fn at(self: Value, n: i64) Value {
        return self.get(int(n));
    }
    pub fn field(self: Value, name: []const u8) Value {
        return self.get(.{ .text = name });
    }
    pub fn isText(self: Value, s: []const u8) bool {
        return self == .text and std.mem.eql(u8, self.text, s);
    }
    pub fn isTrue(self: Value) bool {
        return self == .boolean and self.boolean;
    }
    pub fn number(self: Value, fallback: u64) u64 {
        return if (self == .uint) self.uint else fallback;
    }
    pub fn contains(self: Value, value: Value) bool {
        if (self == .array) for (self.array) |v| {
            if (equal(v, value)) return true;
        };
        return false;
    }
    pub fn encode(self: Value, a: A) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try write(self, a, &out);
        return out.toOwnedSlice(a);
    }
};
pub const Entry = Value.Entry;
pub fn entry(key: Value, value: Value) Entry {
    return .{ .key = key, .value = value };
}
pub fn equal(a: Value, b: Value) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        .uint => |v| v == b.uint,
        .negative => |v| v == b.negative,
        .bytes => |v| std.mem.eql(u8, v, b.bytes),
        .text => |v| std.mem.eql(u8, v, b.text),
        .boolean => |v| v == b.boolean,
        .null => true,
        .array => |v| blk: {
            if (v.len != b.array.len) break :blk false;
            for (v, b.array) |x, y| if (!equal(x, y)) break :blk false;
            break :blk true;
        },
        .map => |v| blk: {
            if (v.len != b.map.len) break :blk false;
            for (v) |x| {
                var found = false;
                for (b.map) |y| if (equal(x.key, y.key) and equal(x.value, y.value)) {
                    found = true;
                    break;
                };
                if (!found) break :blk false;
            }
            break :blk true;
        },
    };
}
fn head(a: A, out: *std.ArrayList(u8), major: u8, n: u64) !void {
    if (n < 24) return out.append(a, major << 5 | @as(u8, @intCast(n)));
    const width: usize = if (n <= 0xff) 1 else if (n <= 0xffff) 2 else if (n <= 0xffffffff) 4 else 8;
    try out.append(a, major << 5 | @as(u8, if (width == 1) 24 else if (width == 2) 25 else if (width == 4) 26 else 27));
    for (0..width) |i| try out.append(a, @truncate(n >> @as(u6, @intCast((width - i - 1) * 8))));
}
fn write(v: Value, a: A, out: *std.ArrayList(u8)) anyerror!void {
    switch (v) {
        .uint => |n| try head(a, out, 0, n),
        .negative => |n| try head(a, out, 1, n),
        .bytes, .text => |s| {
            try head(a, out, if (v == .bytes) 2 else 3, s.len);
            try out.appendSlice(a, s);
        },
        .array => |values| {
            try head(a, out, 4, values.len);
            for (values) |x| try write(x, a, out);
        },
        .map => |entries| {
            const Encoded = struct { key: []const u8, value: Value };
            const sorted = try a.alloc(Encoded, entries.len);
            defer a.free(sorted);
            var initialized: usize = 0;
            defer for (sorted[0..initialized]) |e| a.free(e.key);
            for (entries, 0..) |e, i| {
                sorted[i] = .{ .key = try e.key.encode(a), .value = e.value };
                initialized += 1;
            }
            std.mem.sort(Encoded, sorted, {}, struct {
                fn less(_: void, x: Encoded, y: Encoded) bool {
                    return if (x.key.len != y.key.len) x.key.len < y.key.len else std.mem.order(u8, x.key, y.key) == .lt;
                }
            }.less);
            try head(a, out, 5, entries.len);
            for (sorted) |e| {
                try out.appendSlice(a, e.key);
                try write(e.value, a, out);
            }
        },
        .boolean => |b| try out.append(a, if (b) 0xf5 else 0xf4),
        .null => try out.append(a, 0xf6),
    }
}
pub const Decoded = struct { value: Value, consumed: usize };
pub fn decode(a: A, bytes: []const u8) !Value {
    const result = try prefix(a, bytes);
    if (result.consumed != bytes.len) return error.TrailingCBOR;
    return result.value;
}
pub fn prefix(a: A, bytes: []const u8) !Decoded {
    if (bytes.len > 1_048_576) return error.OversizedCBOR;
    var r = Reader{ .a = a, .bytes = bytes };
    const v = try r.read(0);
    return .{ .value = v, .consumed = r.offset };
}
const Reader = struct {
    a: A,
    bytes: []const u8,
    offset: usize = 0,
    fn take(r: *Reader, n: usize) ![]const u8 {
        if (n > r.bytes.len - r.offset) return error.TruncatedCBOR;
        defer r.offset += n;
        return r.bytes[r.offset..][0..n];
    }
    fn read(r: *Reader, depth: usize) anyerror!Value {
        if (depth >= 16) return error.DeepCBOR;
        const byte = (try r.take(1))[0];
        const major = byte >> 5;
        const additional = byte & 31;
        if (major == 7) return switch (additional) {
            20 => .{ .boolean = false },
            21 => .{ .boolean = true },
            22 => .null,
            else => error.InvalidCBOR,
        };
        var n: u64 = additional;
        if (additional >= 24) {
            if (additional > 27) return error.IndefiniteCBOR;
            n = 0;
            for (try r.take(@as(usize, 1) << @as(u6, @intCast(additional - 24)))) |b| n = n << 8 | b;
        }
        if (major == 0) return .{ .uint = n };
        if (major == 1) return .{ .negative = n };
        if (n > r.bytes.len) return error.InvalidCBORLength;
        const count: usize = @intCast(n);
        switch (major) {
            2 => return .{ .bytes = try r.take(count) },
            3 => {
                const s = try r.take(count);
                if (!std.unicode.utf8ValidateSlice(s)) return error.InvalidUTF8;
                return .{ .text = s };
            },
            4 => {
                if (count > 4096) return error.OversizedCBOR;
                const values = try r.a.alloc(Value, count);
                for (values) |*v| v.* = try r.read(depth + 1);
                return .{ .array = values };
            },
            5 => {
                if (count > 1024) return error.OversizedCBOR;
                const values = try r.a.alloc(Entry, count);
                for (values, 0..) |*v, i| {
                    v.key = try r.read(depth + 1);
                    // CTAP keys are numbers and text. A map or an array here would be
                    // compared entry by entry with every key before it.
                    if (v.key == .map or v.key == .array) return error.CompoundCBORKey;
                    for (values[0..i]) |previous| if (equal(v.key, previous.key)) return error.DuplicateCBORKey;
                    v.value = try r.read(depth + 1);
                }
                return .{ .map = values };
            },
            else => return error.InvalidCBOR,
        }
    }
};
