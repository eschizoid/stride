//! The slice of HTTP/1.1 the window's requests use: one request per
//! connection, a Content-Length body, and a reply that closes the
//! connection. Pure functions over bytes, so each is tested here.
const std = @import("std");
const protocol = @import("protocol.zig");

pub const Request = struct {
    method: []const u8,
    path: []const u8,
    query: []const u8,
    head: []const u8,
};

/// The index just past the blank line that ends the head, once it has arrived.
pub fn headEnd(bytes: []const u8) ?usize {
    const i = std.mem.indexOf(u8, bytes, "\r\n\r\n") orelse return null;
    return i + 4;
}

pub fn parse(head: []const u8) ?Request {
    const line_end = std.mem.indexOf(u8, head, "\r\n") orelse return null;
    var parts = std.mem.splitScalar(u8, head[0..line_end], ' ');
    const method = parts.next() orelse return null;
    const target = parts.next() orelse return null;
    const http_version = parts.next() orelse return null;
    if (!std.mem.startsWith(u8, http_version, "HTTP/1.") or parts.next() != null) return null;
    const q = std.mem.indexOfScalar(u8, target, '?');
    return .{
        .method = method,
        .path = if (q) |i| target[0..i] else target,
        .query = if (q) |i| target[i + 1 ..] else "",
        .head = head,
    };
}

/// The value of the named header with surrounding spaces trimmed; names
/// compare without regard to case, as HTTP defines them.
pub fn header(head: []const u8, name: []const u8) ?[]const u8 {
    var lines = std.mem.splitSequence(u8, head, "\r\n");
    _ = lines.next();
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        if (std.ascii.eqlIgnoreCase(line[0..colon], name)) return std.mem.trim(u8, line[colon + 1 ..], " \t");
    }
    return null;
}

pub fn queryValue(query: []const u8, name: []const u8) ?[]const u8 {
    var pairs = std.mem.splitScalar(u8, query, '&');
    while (pairs.next()) |pair| {
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (std.mem.eql(u8, pair[0..eq], name)) return pair[eq + 1 ..];
    }
    return null;
}

/// The credential of an `Authorization: Bearer <token>` header.
pub fn bearer(head: []const u8) ?[]const u8 {
    const value = header(head, "authorization") orelse return null;
    const scheme = "Bearer ";
    if (!std.mem.startsWith(u8, value, scheme)) return null;
    return std.mem.trim(u8, value[scheme.len..], " ");
}

pub fn contentLength(head: []const u8) ?usize {
    const value = header(head, "content-length") orelse return 0;
    return std.fmt.parseInt(usize, value, 10) catch null;
}

pub fn replyHead(buf: []u8, status: []const u8, content_type: []const u8, body_len: usize) ![]u8 {
    return std.fmt.bufPrint(buf, "HTTP/1.1 {s}\r\n{s}: {d}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n", .{ status, protocol.version_header, protocol.version, content_type, body_len });
}

const sample = "POST /resize?cols=100&rows=30 HTTP/1.1\r\nHost: 127.0.0.1:9\r\nauthorization:  Bearer 00112233445566778899aabbccddeeff \r\nStride-Term-Protocol: 7\r\nContent-Length: 0\r\n\r\n";

test "a request line splits into method, path and query" {
    const req = parse(sample) orelse return error.Unparsed;
    try std.testing.expectEqualStrings("POST", req.method);
    try std.testing.expectEqualStrings("/resize", req.path);
    try std.testing.expectEqualStrings("100", queryValue(req.query, "cols").?);
    try std.testing.expectEqualStrings("30", queryValue(req.query, "rows").?);
    try std.testing.expect(queryValue(req.query, "gen") == null);
}

test "headers are found without regard to case and trimmed" {
    try std.testing.expectEqualStrings("7", header(sample, "stride-term-protocol").?);
    try std.testing.expectEqualStrings("00112233445566778899aabbccddeeff", bearer(sample).?);
    try std.testing.expectEqual(@as(?usize, 0), contentLength(sample));
}

test "the request line is never read as a header" {
    try std.testing.expect(header("GET /grid:x HTTP/1.1\r\n\r\n", "GET /grid") == null);
}

test "an authorization in another scheme carries no bearer token" {
    try std.testing.expect(bearer("GET / HTTP/1.1\r\nAuthorization: Basic abc\r\n\r\n") == null);
    try std.testing.expect(bearer("GET / HTTP/1.1\r\n\r\n") == null);
}

test "a malformed request line does not parse" {
    try std.testing.expect(parse("GET /grid\r\n\r\n") == null);
    try std.testing.expect(parse("GET /grid SMTP/1.0\r\n\r\n") == null);
    try std.testing.expect(parse("GET /grid HTTP/1.1 extra\r\n\r\n") == null);
}

test "an unreadable content length is refused, an absent one is zero" {
    try std.testing.expect(contentLength("POST / HTTP/1.1\r\nContent-Length: x\r\n\r\n") == null);
    try std.testing.expectEqual(@as(?usize, 0), contentLength("POST / HTTP/1.1\r\n\r\n"));
}

test "the head ends at the first blank line" {
    try std.testing.expectEqual(@as(?usize, sample.len), headEnd(sample ++ "body"));
    try std.testing.expect(headEnd("GET / HTTP/1.1\r\n") == null);
}

test "every reply names the protocol and closes the connection" {
    var buf: [256]u8 = undefined;
    const head = try replyHead(&buf, "204 No Content", "text/plain", 0);
    const want = std.fmt.comptimePrint("{s}: {d}\r\n", .{ protocol.version_header, protocol.version });
    try std.testing.expect(std.mem.indexOf(u8, head, want) != null);
    try std.testing.expect(std.mem.endsWith(u8, head, "Connection: close\r\n\r\n"));
}
