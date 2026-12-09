//! VMD(MikuMikuDance のモーション)を読み、時刻の姿勢を取り出す。
//! 骨と表情の名前は Shift-JIS(15 バイト)なので、使う側が decode で直す(この部品は libc を使わない)
const std = @import("std");
const rot = @import("rot.zig");

pub const BoneKey = struct {
    frame: u32,
    pos: [3]f32,
    /// 四元数 x y z w
    rot: [4]f32,
    /// 補間の曲線: チャンネル(X 移動・Y 移動・Z 移動・回転)ごとに x1 y1 x2 y2(0 … 127)
    curve: [4][4]u8,
};

pub const MorphKey = struct { frame: u32, weight: f32 };

pub const Track = struct { name: []const u8, keys: []BoneKey };
pub const MorphTrack = struct { name: []const u8, keys: []MorphKey };

pub const Motion = struct {
    bones: []Track,
    morphs: []MorphTrack,
    /// いちばん後ろのキーのフレーム(30 フレーム = 1 秒)
    last: u32,

    pub fn bone(self: *const Motion, name: []const u8) ?*const Track {
        for (self.bones) |*t| if (std.mem.eql(u8, t.name, name)) return t;
        return null;
    }

    pub fn morph(self: *const Motion, name: []const u8) ?*const MorphTrack {
        for (self.morphs) |*t| if (std.mem.eql(u8, t.name, name)) return t;
        return null;
    }
};

/// Shift-JIS の名前を、モデルと同じ文字(UTF-8)へ。a で確保して返す
pub const Decode = *const fn (a: std.mem.Allocator, sjis: []const u8) anyerror![]u8;

pub const Error = error{ NotVmd, Truncated } || std.mem.Allocator.Error;

/// a には arena を渡す(Motion は a のものを指すだけで、個別に解放しない)
pub fn parse(a: std.mem.Allocator, data: []const u8, decode: Decode) Error!Motion {
    if (data.len < 50 or !std.mem.startsWith(u8, data, "Vocaloid Motion Data")) return error.NotVmd;
    var pos: usize = 50; // 30 バイトの見出し + 20 バイトのモデル名
    var last: u32 = 0;

    // ---- 骨 ----
    const nb = try count(data, &pos, 111);
    var groups = std.StringArrayHashMap(std.ArrayListUnmanaged(BoneKey)).init(a);
    for (0..nb) |_| {
        const rec = data[pos..][0..111];
        pos += 111;
        const name = try nameOf(a, rec[0..15], decode);
        var k: BoneKey = .{ .frame = rd(u32, rec[15..19]), .pos = undefined, .rot = undefined, .curve = undefined };
        for (0..3) |i| k.pos[i] = rd(f32, rec[19 + i * 4 ..][0..4]);
        for (0..4) |i| k.rot[i] = rd(f32, rec[31 + i * 4 ..][0..4]);
        const ip = rec[47..111];
        for (0..4) |ch| k.curve[ch] = .{ ip[ch], ip[ch + 4], ip[ch + 8], ip[ch + 12] };
        last = @max(last, k.frame);
        const g = try groups.getOrPut(name);
        if (!g.found_existing) g.value_ptr.* = .{};
        try g.value_ptr.append(a, k);
    }
    const bones = try a.alloc(Track, groups.count());
    for (groups.keys(), groups.values(), bones) |n, *v, *t| {
        std.mem.sort(BoneKey, v.items, {}, struct {
            fn lt(_: void, x: BoneKey, y: BoneKey) bool {
                return x.frame < y.frame;
            }
        }.lt);
        t.* = .{ .name = n, .keys = v.items };
    }

    // ---- 表情(無ければ空)----
    var morphs: []MorphTrack = &.{};
    if (pos + 4 <= data.len) {
        const nm = try count(data, &pos, 23);
        var mg = std.StringArrayHashMap(std.ArrayListUnmanaged(MorphKey)).init(a);
        for (0..nm) |_| {
            const rec = data[pos..][0..23];
            pos += 23;
            const name = try nameOf(a, rec[0..15], decode);
            const k: MorphKey = .{ .frame = rd(u32, rec[15..19]), .weight = rd(f32, rec[19..23]) };
            last = @max(last, k.frame);
            const g = try mg.getOrPut(name);
            if (!g.found_existing) g.value_ptr.* = .{};
            try g.value_ptr.append(a, k);
        }
        morphs = try a.alloc(MorphTrack, mg.count());
        for (mg.keys(), mg.values(), morphs) |n, *v, *t| {
            std.mem.sort(MorphKey, v.items, {}, struct {
                fn lt(_: void, x: MorphKey, y: MorphKey) bool {
                    return x.frame < y.frame;
                }
            }.lt);
            t.* = .{ .name = n, .keys = v.items };
        }
    }
    return .{ .bones = bones, .morphs = morphs, .last = last };
}

fn count(data: []const u8, pos: *usize, size: usize) Error!usize {
    if (pos.* + 4 > data.len) return error.Truncated;
    const n: usize = rd(u32, data[pos.*..][0..4]);
    pos.* += 4;
    if (n > (data.len - pos.*) / size) return error.Truncated;
    return n;
}

fn rd(comptime T: type, b: *const [4]u8) T {
    return @bitCast(std.mem.readInt(u32, b, .little));
}

fn nameOf(a: std.mem.Allocator, raw: *const [15]u8, decode: Decode) Error![]const u8 {
    const z = std.mem.indexOfScalar(u8, raw, 0) orelse raw.len;
    return decode(a, raw[0..z]) catch a.dupe(u8, raw[0..z]);
}

pub const Pose = struct { pos: [3]f32, rot: [4]f32 };

/// フレーム f(小数も)の骨の位置と回転。キーの間は VMD の曲線で補間する
pub fn sampleBone(keys: []const BoneKey, f: f32) Pose {
    if (keys.len == 0) return .{ .pos = .{ 0, 0, 0 }, .rot = .{ 0, 0, 0, 1 } };
    const i = upper(BoneKey, keys, f);
    if (i == 0) return .{ .pos = keys[0].pos, .rot = keys[0].rot };
    if (i == keys.len) return .{ .pos = keys[i - 1].pos, .rot = keys[i - 1].rot };
    const k0 = keys[i - 1];
    const k1 = keys[i];
    const span: f32 = @floatFromInt(k1.frame - k0.frame);
    const x = (f - @as(f32, @floatFromInt(k0.frame))) / span;
    var out: Pose = undefined;
    for (0..3) |ch| {
        const s = bezier(k1.curve[ch], x);
        out.pos[ch] = k0.pos[ch] + (k1.pos[ch] - k0.pos[ch]) * s;
    }
    out.rot = slerp(k0.rot, k1.rot, bezier(k1.curve[3], x));
    return out;
}

/// フレーム f の表情の重み(キーの間はまっすぐ)
pub fn sampleMorph(keys: []const MorphKey, f: f32) f32 {
    if (keys.len == 0) return 0;
    const i = upper(MorphKey, keys, f);
    if (i == 0) return keys[0].weight;
    if (i == keys.len) return keys[i - 1].weight;
    const k0 = keys[i - 1];
    const k1 = keys[i];
    const x = (f - @as(f32, @floatFromInt(k0.frame))) / @as(f32, @floatFromInt(k1.frame - k0.frame));
    return k0.weight + (k1.weight - k0.weight) * x;
}

/// f より後ろの最初のキーの番号(二分探索)
fn upper(comptime K: type, keys: []const K, f: f32) usize {
    var lo: usize = 0;
    var hi: usize = keys.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (@as(f32, @floatFromInt(keys[mid].frame)) <= f) lo = mid + 1 else hi = mid;
    }
    return lo;
}

/// VMD の補間曲線: (0,0) (x1,y1) (x2,y2) (1,1) の 3 次ベジェで、横 x のときの縦
pub fn bezier(c: [4]u8, x: f32) f32 {
    const x1 = @as(f32, @floatFromInt(c[0])) / 127;
    const y1 = @as(f32, @floatFromInt(c[1])) / 127;
    const x2 = @as(f32, @floatFromInt(c[2])) / 127;
    const y2 = @as(f32, @floatFromInt(c[3])) / 127;
    if (c[0] == c[1] and c[2] == c[3]) return x; // まっすぐ
    var lo: f32 = 0;
    var hi: f32 = 1;
    var s: f32 = x;
    for (0..24) |_| {
        s = (lo + hi) / 2;
        const bx = cubic(x1, x2, s);
        if (bx < x) lo = s else hi = s;
    }
    return cubic(y1, y2, s);
}

fn cubic(p1: f32, p2: f32, s: f32) f32 {
    const u = 1 - s;
    return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s;
}

pub fn slerp(a: [4]f32, b0: [4]f32, t: f32) [4]f32 {
    var b = b0;
    var d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
    if (d < 0) {
        for (&b) |*v| v.* = -v.*;
        d = -d;
    }
    var wa = 1 - t;
    var wb = t;
    if (d < 0.9995) {
        const th = std.math.acos(d);
        const s = @sin(th);
        wa = @sin((1 - t) * th) / s;
        wb = @sin(t * th) / s;
    }
    var q: [4]f32 = undefined;
    for (0..4) |i| q[i] = a[i] * wa + b[i] * wb;
    const l = @sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    for (&q) |*v| v.* /= l;
    return q;
}

/// 四元数(x y z w)→ 回転の行列(列優先)。VMD と PMX は同じ座標なので、そのまま骨の回転に使える
pub fn quatMat(q: [4]f32) rot.Mat {
    const x = q[0];
    const y = q[1];
    const z = q[2];
    const w = q[3];
    return .{
        1 - 2 * (y * y + z * z), 2 * (x * y + w * z),     2 * (x * z - w * y),     0,
        2 * (x * y - w * z),     1 - 2 * (x * x + z * z), 2 * (y * z + w * x),     0,
        2 * (x * z + w * y),     2 * (y * z - w * x),     1 - 2 * (x * x + y * y), 0,
        0,                       0,                       0,                       1,
    };
}

test "VMD を読み、キーの間を補間する" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buf = std.ArrayList(u8).init(t.allocator);
    defer buf.deinit();
    const w = buf.writer();
    var head = [_]u8{0} ** 50;
    @memcpy(head[0..25], "Vocaloid Motion Data 0002");
    try w.writeAll(&head);
    try w.writeInt(u32, 2, .little);
    // 「センター」の骨のキー 2 つ(0 フレームで 0、10 フレームで y = 10・Y 軸 90 度)。後のキーを先に書いて、並べ直すのも見る
    for ([_]u32{ 10, 0 }) |fr| {
        var name = [_]u8{0} ** 15;
        @memcpy(name[0..6], "center");
        try w.writeAll(&name);
        try w.writeInt(u32, fr, .little);
        const y: f32 = if (fr == 10) 10 else 0;
        for ([_]f32{ 0, y, 0 }) |v| try w.writeInt(u32, @bitCast(v), .little);
        const s: f32 = if (fr == 10) @sin(@as(f32, std.math.pi / 4.0)) else 0;
        const c: f32 = if (fr == 10) @cos(@as(f32, std.math.pi / 4.0)) else 1;
        for ([_]f32{ 0, s, 0, c }) |v| try w.writeInt(u32, @bitCast(v), .little);
        var ip = [_]u8{0} ** 64;
        for (0..4) |ch| {
            ip[ch] = 20;
            ip[ch + 4] = 20;
            ip[ch + 8] = 107;
            ip[ch + 12] = 107;
        }
        try w.writeAll(&ip);
    }
    try w.writeInt(u32, 1, .little);
    var mn = [_]u8{0} ** 15;
    @memcpy(mn[0..5], "blink");
    try w.writeAll(&mn);
    try w.writeInt(u32, 4, .little);
    try w.writeInt(u32, @bitCast(@as(f32, 1)), .little);

    const Id = struct {
        fn dec(al: std.mem.Allocator, s: []const u8) anyerror![]u8 {
            return al.dupe(u8, s);
        }
    };
    const m = try parse(a, buf.items, Id.dec);
    try t.expectEqual(@as(u32, 10), m.last);
    const tr = m.bone("center").?;
    try t.expectEqual(@as(u32, 0), tr.keys[0].frame);
    const mid = sampleBone(tr.keys, 5);
    try t.expectApproxEqAbs(@as(f32, 5), mid.pos[1], 1e-3); // 対称な曲線なので真ん中は半分
    const r = quatMat(sampleBone(tr.keys, 10).rot);
    // Y 軸 90 度: X 軸が −Z へ
    try t.expectApproxEqAbs(@as(f32, -1), r[2], 1e-5);
    try t.expectApproxEqAbs(@as(f32, 1), sampleMorph(m.morph("blink").?.keys, 7), 1e-6);
    try t.expectError(error.NotVmd, parse(a, "nope", Id.dec));
}
