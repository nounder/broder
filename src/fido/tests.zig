const std = @import("std");
const cbor = @import("cbor.zig");
const crypto = @import("crypto.zig");
const V = cbor.Value;
const Fixture = struct {
    a: std.mem.Allocator,
    values: std.json.Value,
    fn init(a: std.mem.Allocator) !Fixture {
        return .{ .a = a, .values = (try std.json.parseFromSlice(std.json.Value, a, @import("fido_vectors").json, .{})).value };
    }
    fn bytes(f: Fixture, key: []const u8) ![]const u8 {
        const s = f.values.object.get(key).?.string;
        const out = try f.a.alloc(u8, s.len / 2);
        return std.fmt.hexToBytes(out, s);
    }
};
fn scalar(n: u8) [32]u8 {
    var key: [32]u8 = @splat(0);
    key[31] = n;
    return key;
}
test "FIDO QR, BLE advertisements and Noise match independently generated vectors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    const qr = crypto.QR{ .identity = scalar(1), .secret = (try f.bytes("secret"))[0..16].* };
    try std.testing.expectEqualStrings(f.values.object.get("qr").?.string, try qr.uri(a, false, 1_700_000_000));
    try std.testing.expectEqualSlices(u8, try f.bytes("advertKey"), &qr.advertKey());
    try std.testing.expectEqualSlices(u8, try f.bytes("tunnelID"), &qr.tunnelID());
    const advert = try f.bytes("advert");
    const plain = crypto.decryptAdvert(advert, qr.advertKey()).?;
    try std.testing.expectEqualSlices(u8, try f.bytes("advertPlain"), &plain);
    for (0..20) |i| {
        const bad = try a.dupe(u8, advert);
        bad[i] ^= 1;
        try std.testing.expect(crypto.decryptAdvert(bad, qr.advertKey()) == null);
    }
    try std.testing.expectEqualStrings("cable.wufkweyy3uaxb.com", try crypto.domain(a, 266));
    try std.testing.expectError(error.UnknownTunnelDomain, crypto.domain(a, 255));
    try std.testing.expectEqualStrings("16736865", try crypto.digits(a, &.{ 0x61, 0x62, 0xff }));
    const psk = crypto.derive(32, &qr.secret, &plain, 3);
    try std.testing.expectEqualSlices(u8, try f.bytes("psk"), &psk);
    var h = try crypto.Handshake.init(scalar(1), psk, scalar(2));
    try std.testing.expectEqualSlices(u8, try f.bytes("initial"), try h.initial(a));
    var cipher = try h.finish(a, try f.bytes("response"));
    try std.testing.expectEqualSlices(u8, try f.bytes("readKey"), &cipher.read_key);
    try std.testing.expectEqualSlices(u8, try f.bytes("writeKey"), &cipher.write_key);
    try std.testing.expectEqualSlices(u8, try f.bytes("post"), try cipher.decrypt(a, try f.bytes("encryptedPost")));
    try std.testing.expectEqualSlices(u8, try f.bytes("encryptedCommand"), try cipher.encrypt(a, try std.mem.concat(a, u8, &.{ &.{1}, try f.bytes("command") })));
    _ = try cipher.decrypt(a, try f.bytes("encryptedUpdate"));
    try std.testing.expectEqualSlices(u8, try f.bytes("reply"), try cipher.decrypt(a, try f.bytes("encryptedReply")));
    try std.testing.expectEqualSlices(u8, try f.bytes("encryptedShutdown"), try cipher.encrypt(a, &.{0}));
    try std.testing.expectError(error.AuthenticationFailed, cipher.decrypt(a, try f.bytes("encryptedReply")));
    try std.testing.expectError(error.InvalidHandshake, h.finish(a, try f.bytes("response")));
    try std.testing.expectError(error.HandshakeAlreadyStarted, h.initial(a));
}
test "FIDO CBOR rejects ambiguity, truncation, unbounded and invalid input" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    const qr = try f.bytes("qrCBOR");
    try std.testing.expectEqualSlices(u8, qr, try (try cbor.decode(a, qr)).encode(a));
    for ([_][]const u8{ "a201010102", "a20101180102", "a1010100", "9f01ff", "63ffffff", "5bffffffffffffffff", "c001", "818181818181818181818181818181818100" }) |hex| {
        const input = try std.fmt.hexToBytes(try a.alloc(u8, hex.len / 2), hex);
        if (cbor.decode(a, input)) |_| return error.ExpectedRejection else |_| {}
    }
    for (0..qr.len) |len| {
        if (cbor.decode(a, qr[0..len])) |_| return error.ExpectedRejection else |_| {}
    }
    // A map or an array as a key, while the same values are fine as what a key names.
    try std.testing.expectError(error.CompoundCBORKey, cbor.decode(a, &.{ 0xa1, 0xa1, 0x01, 0x02, 0x03 }));
    try std.testing.expectError(error.CompoundCBORKey, cbor.decode(a, &.{ 0xa1, 0x81, 0x01, 0x03 }));
    try std.testing.expect((try cbor.decode(a, &.{ 0xa2, 0x03, 0xa1, 0x01, 0x02, 0x61, 'k', 0x81, 0x01 })).field("k").contains(V.int(1)));
}

const Request = @import("request.zig").Request;
const Session = @import("session.zig").Session;
const blob = @import("compression.zig");
const e = cbor.entry;
fn t(s: []const u8) V {
    return .{ .text = s };
}
fn b(s: []const u8) V {
    return .{ .bytes = s };
}
fn m(a: std.mem.Allocator, entries: []const cbor.Entry) !V {
    return .{ .map = try a.dupe(cbor.Entry, entries) };
}
fn assertion(a: std.mem.Allocator, rp: []const u8, flags: u8, id: []const u8, user: bool) !V {
    const auth = try std.mem.concat(a, u8, &.{ &crypto.hash(rp), &.{ flags, 0, 0, 0, 1 } });
    const entries = try a.dupe(cbor.Entry, &.{
        e(V.int(1), try m(a, &.{ e(t("id"), b(id)), e(t("type"), t("public-key")) })),
        e(V.int(2), b(auth)),
        e(V.int(3), b(&.{ 0x30, 6, 2, 1, 1, 2, 1, 1 })),
        e(V.int(4), try m(a, &.{ e(t("id"), b(&.{7})), e(t("name"), t("Test account")) })),
    });
    return .{ .map = entries[0..if (user) 4 else 3] };
}
fn registration(a: std.mem.Allocator, rp: []const u8) !V {
    const public = (try crypto.P256.basePoint.mul(scalar(1), .big)).toUncompressedSec1();
    const cose = try (V{ .map = &.{ e(V.int(1), V.int(2)), e(V.int(3), V.int(-7)), e(V.int(-1), V.int(1)), e(V.int(-2), b(public[1..33])), e(V.int(-3), b(public[33..65])) } }).encode(a);
    const aaguid: [16]u8 = @splat(9);
    const auth = try std.mem.concat(a, u8, &.{ &crypto.hash(rp), &.{ 0x45, 0, 0, 0, 1 }, &aaguid, &.{ 0, 3, 1, 2, 3 }, cose });
    return m(a, &.{ e(V.int(1), t("packed")), e(V.int(2), b(auth)), e(V.int(3), try m(a, &.{e(t("alg"), V.int(-7))})) });
}
fn fixtureCipher(f: Fixture) !crypto.Cipher {
    return .{ .read_key = (try f.bytes("readKey"))[0..32].*, .write_key = (try f.bytes("writeKey"))[0..32].* };
}
fn session(f: Fixture, r: Request) !Session {
    return .{ .allocator = f.a, .request = r, .qr = .{ .identity = scalar(1), .secret = (try f.bytes("secret"))[0..16].* }, .cipher = try fixtureCipher(f), .phase = .info };
}
fn peer(f: Fixture) !crypto.Cipher {
    const c = try fixtureCipher(f);
    return .{ .read_key = c.write_key, .write_key = c.read_key };
}
fn ctap(a: std.mem.Allocator, value: V, modern: bool) ![]const u8 {
    return std.mem.concat(a, u8, &.{ if (modern) &.{ 1, 0 } else &.{0}, try value.encode(a) });
}
test "FIDO binds assertion to RP, user verification, allowlist and discoverable user" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    const info = try cbor.decode(a, try f.bytes("info"));
    var r = Request{ .registration = false, .rp = "example.com", .origin = "https://example.com", .client_json = "client", .uv = "required", .credentials = &.{&.{ 1, 2, 3 }} };
    const command = try r.command(a, info);
    try std.testing.expectEqual(@as(u8, 2), command[0]);
    const decoded = try cbor.decode(a, command[1..]);
    try std.testing.expect(decoded.at(1).isText(r.rp));
    try std.testing.expectEqualSlices(u8, &crypto.hash(r.client_json), decoded.at(2).bytes);
    try std.testing.expect(decoded.at(5).field("uv").isTrue());
    try std.testing.expectError(error.PhoneNeedsScreenLock, r.command(a, .{ .map = &.{} }));
    const reply = try assertion(a, r.rp, 5, &.{ 1, 2, 3 }, true);
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3 }, (try r.response(a, reply)).credential);
    for ([_]u8{ 0, 1, 0x15, 0x45 }) |flags| {
        if (r.response(a, try assertion(a, r.rp, flags, &.{ 1, 2, 3 }, true))) |_| return error.ExpectedRejection else |_| {}
    }
    try std.testing.expectError(error.WrongRelyingParty, r.response(a, try assertion(a, "attacker.example", 5, &.{ 1, 2, 3 }, true)));
    r.credentials = &.{&.{4}};
    try std.testing.expectError(error.WrongCredential, r.response(a, reply));
    r.credentials = &.{};
    try std.testing.expectError(error.MissingUserHandle, r.response(a, try assertion(a, r.rp, 5, &.{ 1, 2, 3 }, false)));
}
test "FIDO registration strips unrequested attestation and enforces algorithms and extensions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    var r = Request{ .registration = true, .rp = "example.com", .origin = "https://example.com", .client_json = "client", .user = &.{7}, .name = "Test", .rk = "required" };
    const command = try r.command(a, try cbor.decode(a, try f.bytes("info")));
    try std.testing.expectEqual(@as(u8, 1), command[0]);
    try std.testing.expect((try cbor.decode(a, command[1..])).at(7).field("rk").isTrue());
    const reply = try registration(a, r.rp);
    const result = try r.response(a, reply);
    const object = try cbor.decode(a, result.attestation.?);
    try std.testing.expect(object.field("fmt").isText("none"));
    const zeros: [16]u8 = @splat(0);
    try std.testing.expectEqualSlices(u8, &zeros, object.field("authData").bytes[37..53]);
    try std.testing.expectEqual(@as(usize, 0), object.field("attStmt").map.len);
    r.attestation = "direct";
    const attested = try cbor.decode(a, (try r.response(a, reply)).attestation.?);
    try std.testing.expect(attested.field("fmt").isText("packed"));
    r.algorithms = &.{-257};
    try std.testing.expectError(error.AlgorithmUnsupported, r.response(a, reply));
    r.algorithms = &.{-7};
    r.extensions = try m(a, &.{e(t("largeBlob"), try m(a, &.{e(t("support"), t("required"))}))});
    try std.testing.expectError(error.LargeBlobUnsupported, r.response(a, reply));
}
test "FIDO PRF and raw DEFLATE blobs are bounded and validated" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const compressed = try std.fmt.hexToBytes(try a.alloc(u8, 13), "cb48cdc9c95728cf2fca490100");
    try std.testing.expectEqualStrings("hello world", try blob.decompress(a, compressed, 11));
    try std.testing.expectEqualStrings("hello world", try blob.decompress(a, try blob.compress(a, "hello world"), 11));
    try std.testing.expectEqualStrings("", try blob.decompress(a, try blob.compress(a, ""), 0));
    try std.testing.expectError(error.InvalidBlob, blob.decompress(a, compressed, 10));
    try std.testing.expectError(error.InvalidBlob, blob.decompress(a, try std.mem.concat(a, u8, &.{ compressed, &.{0} }), 11));
    try std.testing.expectError(error.InvalidBlob, blob.decompress(a, compressed, std.math.maxInt(u64)));
    var r = Request{ .registration = false, .rp = "example.com", .origin = "https://example.com", .client_json = "client" };
    r.extensions = try m(a, &.{ e(t("prf"), .{ .map = &.{} }), e(t("largeBlob"), try m(a, &.{e(t("read"), .{ .boolean = true })})) });
    const first: [32]u8 = @splat(7);
    var entries: std.ArrayList(cbor.Entry) = .empty;
    try entries.appendSlice(a, (try assertion(a, r.rp, 5, &.{ 1, 2, 3 }, true)).map);
    try entries.append(a, e(V.int(8), try m(a, &.{
        e(t("prf"), try m(a, &.{e(t("results"), try m(a, &.{e(t("first"), b(&first))}))})),
        e(t("largeBlob"), try m(a, &.{ e(t("blob"), b(compressed)), e(t("originalSize"), V.int(11)) })),
    })));
    const outputs = (try r.response(a, .{ .map = entries.items })).extensions;
    try std.testing.expectEqualSlices(u8, &first, outputs.field("prfFirst").bytes);
    try std.testing.expectEqualStrings("hello world", outputs.field("largeBlobData").bytes);
    entries.items[4].value = try m(a, &.{e(t("prf"), try m(a, &.{e(t("results"), try m(a, &.{e(t("first"), b(&.{7}))}))}))});
    try std.testing.expectError(error.InvalidResponse, r.response(a, .{ .map = entries.items }));
    try r.setExtensions(a, try (try m(a, &.{e(t("largeBlob"), try m(a, &.{e(t("write"), b("hello world"))}))})).encode(a));
    try std.testing.expectEqual(@as(u64, 11), r.extensions.field("largeBlob").field("originalSize").uint);
    try std.testing.expectEqualStrings("hello world", try blob.decompress(a, r.extensions.field("largeBlob").field("write").bytes, 11));
}
test "FIDO modern and legacy sessions enumerate accounts, ignore bounded updates and shut down" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    const r = Request{ .registration = false, .rp = "example.com", .origin = "https://example.com", .client_json = "client" };
    for ([_]bool{ true, false }) |modern| {
        var s = try session(f, r);
        var phone = try peer(f);
        // Consume the same first traffic nonce as the independent post-handshake fixture.
        _ = try phone.encrypt(a, try f.bytes("post"));
        const action = try s.receive(try f.bytes(if (modern) "encryptedPost" else "legacyPost"));
        try std.testing.expect(action == .send);
        try std.testing.expectEqual(@as(u1, if (modern) 1 else 0), s.revision);
        const sent = try phone.decrypt(a, action.send);
        try std.testing.expectEqualSlices(u8, try r.command(a, s.info), if (modern) sent[1..] else sent);
        if (modern) {
            const update = try phone.encrypt(a, &.{ 2, 0xa0 });
            try std.testing.expect(try s.receive(update) == .read);
        }
        var entries: std.ArrayList(cbor.Entry) = .empty;
        try entries.appendSlice(a, (try assertion(a, r.rp, 5, &.{1}, true)).map);
        try entries.append(a, e(V.int(5), V.int(2)));
        const next = try s.receive(try phone.encrypt(a, try ctap(a, .{ .map = entries.items }, modern)));
        try std.testing.expect(next == .send);
        try std.testing.expectEqualSlices(u8, if (modern) &.{ 1, 8 } else &.{8}, try phone.decrypt(a, next.send));
        const completed = try s.receive(try phone.encrypt(a, try ctap(a, try assertion(a, r.rp, 5, &.{2}, true), modern)));
        try std.testing.expect(completed == .complete);
        try std.testing.expectEqual(@as(usize, 2), completed.complete.len);
        if (try s.shutdown()) |shutdown| try std.testing.expectEqualSlices(u8, &.{0}, try phone.decrypt(a, shutdown)) else try std.testing.expect(!modern);
        try std.testing.expectError(error.InvalidState, s.receive(&.{}));
    }
}
test "FIDO rejects handshake tampering, malformed frames, CTAP errors and excessive updates" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    const psk = (try f.bytes("psk"))[0..32].*;
    for ([_]usize{ 0, 20, 65, 80 }) |index| {
        var h = try crypto.Handshake.init(scalar(1), psk, scalar(2));
        _ = try h.initial(a);
        const bad = try a.dupe(u8, try f.bytes("response"));
        bad[index] ^= 1;
        if (h.finish(a, bad)) |_| return error.ExpectedRejection else |_| {}
    }
    var fresh = try fixtureCipher(f);
    const corrupt = try a.dupe(u8, try f.bytes("encryptedPost"));
    corrupt[0] ^= 1;
    try std.testing.expectError(error.AuthenticationFailed, fresh.decrypt(a, corrupt));
    try std.testing.expectEqual(@as(u32, 0), fresh.read_counter);
    const r = Request{ .registration = false, .rp = "example.com", .origin = "https://example.com", .client_json = "client" };
    for ([_][]const u8{ &.{ 1, 0x2e }, &.{0}, &.{ 2, 1 }, &.{ 3, 0 } }) |invalid| {
        var s = try session(f, r);
        var phone = try peer(f);
        _ = try s.receive(try phone.encrypt(a, try f.bytes("post")));
        if (s.receive(try phone.encrypt(a, invalid))) |_| return error.ExpectedRejection else |_| {}
        try std.testing.expect(s.phase == .failed);
    }
    var s = try session(f, r);
    var phone = try peer(f);
    _ = try s.receive(try phone.encrypt(a, try f.bytes("post")));
    for (0..31) |_| try std.testing.expect(try s.receive(try phone.encrypt(a, &.{ 2, 0xa0 })) == .read);
    try std.testing.expectError(error.InvalidUpdate, s.receive(try phone.encrypt(a, &.{ 2, 0xa0 })));
}
