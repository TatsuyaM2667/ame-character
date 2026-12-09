//! 揺れ物(髪・ベール・スカート)の骨 1 本ぶんのばね。先端の点を verlet で動かし、
//! しぐさの形(target)へ戻す力・空気の抵抗・長さの拘束・当たり判定(カプセル・球)からの押し出しをかける。
//! 座標はワールド(画面に置いた後)。骨の回転への直し方は rot.rotFromTo で(使う側が親の向きで戻す)
const std = @import("std");
const rot = @import("rot.zig");
const dot = rot.dot;

/// 当たり判定。カプセルは a → b の線分に太さ radius(球は a == b)。group は PMX の剛体のグループ(0 … 15)
pub const Collider = struct {
    group: u8,
    radius: f32,
    a: [3]f32 = .{ 0, 0, 0 },
    b: [3]f32 = .{ 0, 0, 0 },
};

pub const Spring = struct {
    len: f32,
    radius: f32,
    /// ぶつかる相手のグループ(PMX の「非衝突グループ」の逆。ビットが立っているグループとぶつかる)
    mask: u16 = 0xffff,
    /// しぐさの形からずれてよい角度(ラジアン)。MMD のジョイントの角度の制限の代わり。鎖が長くても、ずれが骨ごとに積もり過ぎない
    max_angle: f32 = 0.15,
    tip: [3]f32 = .{ 0, 0, 0 },
    prev: [3]f32 = .{ 0, 0, 0 },
    ready: bool = false,
    t: f32 = -1,

    /// 時刻 t(秒)の先端を求める。head: 根元、target: しぐさが作る先端。重力は足さない(モデルの形がもう垂れた形なので、動いたときの遅れだけ)
    /// 初めて・時間が戻った・0.25 秒より空いたときは、target へ置き直す(揺れが飛ばないように)
    pub fn step(self: *Spring, head: [3]f32, target: [3]f32, t: f32, colliders: []const Collider) [3]f32 {
        const dt = t - self.t;
        self.t = t;
        if (!self.ready or dt > 0.25 or dt < 0) {
            self.tip = target;
            self.prev = target;
            self.ready = true;
            return self.tip;
        }
        if (dt == 0) return self.tip;
        const steps: usize = @intFromFloat(@ceil(dt * 60));
        const h = dt / @as(f32, @floatFromInt(steps));
        const keep = 1 - std.math.pow(f32, 1 - 0.22, h * 60); // しぐさの形へ戻る強さ
        const drag = std.math.pow(f32, 1 - 0.25, h * 60);
        for (0..steps) |_| {
            var next: [3]f32 = undefined;
            for (0..3) |k| next[k] = self.tip[k] + (self.tip[k] - self.prev[k]) * drag + (target[k] - self.tip[k]) * keep;
            self.prev = self.tip;
            self.tip = keepLen(head, next, self.len);
            for (colliders) |col| if ((self.mask >> @intCast(col.group & 15)) & 1 == 1 and !inside(head, col, 0) and !inside(target, col, self.radius)) {
                self.tip = pushOut(self.tip, col, self.radius);
            };
            self.tip = cone(head, self.tip, target, self.max_angle, self.len);
        }
        return self.tip;
    }
};

/// 根元から len の距離へ戻す
pub fn keepLen(head: [3]f32, p: [3]f32, len: f32) [3]f32 {
    const d = [3]f32{ p[0] - head[0], p[1] - head[1], p[2] - head[2] };
    const l = @sqrt(dot(d, d));
    if (l < 1e-6) return p;
    return .{ head[0] + d[0] / l * len, head[1] + d[1] / l * len, head[2] + d[2] / l * len };
}

/// 太さ r の点を、当たり判定(カプセル・球)の外へ押し出す
pub fn pushOut(p: [3]f32, col: Collider, r: f32) [3]f32 {
    const ab = [3]f32{ col.b[0] - col.a[0], col.b[1] - col.a[1], col.b[2] - col.a[2] };
    const l2 = dot(ab, ab);
    const u = if (l2 > 1e-8) std.math.clamp(dot(.{ p[0] - col.a[0], p[1] - col.a[1], p[2] - col.a[2] }, ab) / l2, 0, 1) else 0;
    const q = [3]f32{ col.a[0] + ab[0] * u, col.a[1] + ab[1] * u, col.a[2] + ab[2] * u };
    const d = [3]f32{ p[0] - q[0], p[1] - q[1], p[2] - q[2] };
    const dl = @sqrt(dot(d, d));
    const want = col.radius + r;
    if (dl >= want or dl < 1e-6) return p;
    return .{ q[0] + d[0] / dl * want, q[1] + d[1] / dl * want, q[2] + d[2] / dl * want };
}

test "ばねは動きに遅れてついていき、円錐の外へは出ず、長さを保ち、当たり判定の外にいる" {
    const t = std.testing;
    var s = Spring{ .len = 1, .radius = 0.1 };
    const head = [3]f32{ 0, 0, 0 };
    const cols = [_]Collider{.{ .group = 2, .radius = 0.3, .a = .{ 0.5, -0.9, -1 }, .b = .{ 0.5, -0.9, 1 } }};
    _ = s.step(head, .{ 0, -1, 0 }, 0, &cols);
    // 形が急に横へ振れても、1 コマでは max_angle までしか遅れない
    var tip = s.step(head, .{ 1, 0, 0 }, 1.0 / 60.0, &cols);
    try t.expect(dot(tip, .{ 1, 0, 0 }) >= @cos(s.max_angle) - 1e-4);
    var i: usize = 2;
    while (i <= 120) : (i += 1) tip = s.step(head, .{ 1, 0, 0 }, @as(f32, @floatFromInt(i)) / 60, &cols);
    try t.expectApproxEqAbs(@as(f32, 1), tip[0], 1e-3); // 止まれば形どおり
    try t.expectApproxEqAbs(@as(f32, 1), @sqrt(dot(tip, tip)), 1e-4);
    // ぶつからないグループ(mask のビットが無い)は押し出さない
    try t.expectEqual(@as(f32, 0), pushOut(.{ 0, 0, 0 }, .{ .group = 1, .radius = 1 }, 0)[0]);
    // 当たり判定の中の点は外へ
    const out = pushOut(.{ 0.5, -0.8, 0 }, cols[0], 0.1);
    try t.expectApproxEqAbs(@as(f32, -0.5), out[1], 1e-4);
}

/// 点 p(太さ r)が当たり判定の中にある。根元がもう中(スカートの根が腰の中など)なら、中から押し出すと向きが裏返る。
/// しぐさの形(target)がもう中なら、モデルがその形に作ってある(当たり判定が見た目より太い)ので押し出さない。どちらもその当たり判定は見ない
fn inside(head: [3]f32, col: Collider, r: f32) bool {
    const ab = [3]f32{ col.b[0] - col.a[0], col.b[1] - col.a[1], col.b[2] - col.a[2] };
    const l2 = dot(ab, ab);
    const u = if (l2 > 1e-8) std.math.clamp(dot(.{ head[0] - col.a[0], head[1] - col.a[1], head[2] - col.a[2] }, ab) / l2, 0, 1) else 0;
    const d = [3]f32{ head[0] - col.a[0] - ab[0] * u, head[1] - col.a[1] - ab[1] * u, head[2] - col.a[2] - ab[2] * u };
    return dot(d, d) < (col.radius + r) * (col.radius + r);
}

/// 先端を、根元から target への向きを軸にした角度 max の円錐の中へ戻し、長さを len にする
pub fn cone(head: [3]f32, p: [3]f32, target: [3]f32, max: f32, len: f32) [3]f32 {
    const d = rot.norm(.{ p[0] - head[0], p[1] - head[1], p[2] - head[2] });
    const td = rot.norm(.{ target[0] - head[0], target[1] - head[1], target[2] - head[2] });
    const c = dot(d, td);
    if (c >= @cos(max)) return keepLen(head, p, len);
    // td を d の側へ max だけ倒した向き(d が真逆なら、どちらへ倒しても同じなので td のまま)
    const ax = rot.cross(td, d);
    const al = @sqrt(dot(ax, ax));
    if (al < 1e-6) return .{ head[0] + td[0] * len, head[1] + td[1] * len, head[2] + td[2] * len };
    const perp = rot.cross(.{ ax[0] / al, ax[1] / al, ax[2] / al }, td);
    const cs = @cos(max);
    const sn = @sin(max);
    return .{ head[0] + (td[0] * cs + perp[0] * sn) * len, head[1] + (td[1] * cs + perp[1] * sn) * len, head[2] + (td[2] * cs + perp[2] * sn) * len };
}

test "円錐の外へは出ない・根元が中にある当たり判定は見ない" {
    const t = std.testing;
    // 真横(90 度)の点を、真下を軸にした 0.3 の円錐へ
    const p = cone(.{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 0, -1, 0 }, 0.3, 2);
    try t.expectApproxEqAbs(@sin(@as(f32, 0.3)) * 2, p[0], 1e-5);
    try t.expectApproxEqAbs(-@cos(@as(f32, 0.3)) * 2, p[1], 1e-5);
    try t.expect(inside(.{ 0, 0, 0 }, .{ .group = 0, .radius = 0.5 }, 0));
    try t.expect(!inside(.{ 1, 0, 0 }, .{ .group = 0, .radius = 0.5 }, 0));
}
