//! IK(CCD)。足首を足ＩＫの位置へ届かせるように、ひざ・足を回す
const std = @import("std");
const rot = @import("rot.zig");
const Mat = rot.Mat;

/// 鎖を解く。links[k] の親は links[k + 1]、いちばん根の links[n-1] の親の変換が base。
/// offs[k]: links[k] の位置 − 親の位置(休んだ姿勢)。eff_off: 先端(足首)の位置 − links[0] の位置。
/// rots[k]: links[k] の回転(親から見た。読み書き)。goal: 届かせたい点(base と同じ座標)。
/// limits[k]: 回転の範囲(オイラー角 X Y Z。Y と Z が 0 ならひざと同じく X だけ回す)
pub fn solve(base: Mat, offs: []const [3]f32, eff_off: [3]f32, rots: []Mat, goal: [3]f32, loops: u32, angle: f32, limits: []const ?[2][3]f32) void {
    const n = rots.len;
    var g: [8]Mat = undefined;
    if (n == 0 or n > g.len) return;
    for (0..@max(loops, 1)) |_| {
        // ひざ(X だけ曲がる 2 本の鎖): 曲がる角度は、根から goal までの長さで決まる(余弦定理)。まっすぐな脚は CCD では曲がり出せない
        const knee = n >= 2 and xOnly(limits[0]);
        if (knee) {
            chain(base, offs, rots, &g);
            const hip = [3]f32{ g[1][12], g[1][13], g[1][14] };
            const l1 = @sqrt(rot.dot(offs[0], offs[0]));
            const l2 = @sqrt(rot.dot(eff_off, eff_off));
            const dv = [3]f32{ goal[0] - hip[0], goal[1] - hip[1], goal[2] - hip[2] };
            const d2 = rot.dot(dv, dv);
            const bend = std.math.pi - std.math.acos(std.math.clamp((l1 * l1 + l2 * l2 - d2) / (2 * l1 * l2), -1, 1));
            const lim = limits[0].?;
            rots[0] = rot.euler(std.math.clamp(if (lim[0][0] < 0) -bend else bend, lim[0][0], lim[1][0]), 0, 0);
        }
        for (0..n) |k| {
            if (knee and k == 0) continue;
            chain(base, offs, rots, &g);
            const e = xform(g[0], eff_off);
            const p = [3]f32{ g[k][12], g[k][13], g[k][14] };
            const parent = if (k + 1 < n) g[k + 1] else base;
            const v1 = rot.dir3T(parent, .{ e[0] - p[0], e[1] - p[1], e[2] - p[2] });
            const v2 = rot.dir3T(parent, .{ goal[0] - p[0], goal[1] - p[1], goal[2] - p[2] });
            if (rot.dot(v1, v1) < 1e-10 or rot.dot(v2, v2) < 1e-10) continue;
            const a = rot.norm(v1);
            const b = rot.norm(v2);
            const ax = rot.cross(a, b);
            const al = @sqrt(rot.dot(ax, ax));
            if (al < 1e-7) continue;
            const ang = @min(std.math.acos(std.math.clamp(rot.dot(a, b), -1, 1)), angle);
            rots[k] = mul(rot.rotAxis(.{ ax[0] / al, ax[1] / al, ax[2] / al }, ang), rots[k]);
            if (limits[k]) |lim| rots[k] = clampEuler(rots[k], lim);
        }
        chain(base, offs, rots, &g);
        const e = xform(g[0], eff_off);
        const d = [3]f32{ e[0] - goal[0], e[1] - goal[1], e[2] - goal[2] };
        if (rot.dot(d, d) < 1e-8) break;
    }
}

fn xOnly(l: ?[2][3]f32) bool {
    const lim = l orelse return false;
    return lim[0][1] == 0 and lim[1][1] == 0 and lim[0][2] == 0 and lim[1][2] == 0;
}

fn chain(base: Mat, offs: []const [3]f32, rots: []const Mat, g: []Mat) void {
    var parent = base;
    var k = rots.len;
    while (k > 0) {
        k -= 1;
        g[k] = mul(mul(parent, translate(offs[k])), rots[k]);
        parent = g[k];
    }
}

/// 回転を範囲へ。Y・Z が動かない範囲(ひざ)は X の角度だけを取り出して(180 度近くまで曲がるように)
fn clampEuler(r: Mat, lim: [2][3]f32) Mat {
    const lo = lim[0];
    const hi = lim[1];
    if (xOnly(lim)) {
        const x = std.math.clamp(std.math.atan2(r[6], r[5]), lo[0], hi[0]);
        return rot.euler(x, 0, 0);
    }
    // Ry・Rx・Rz の順に分ける
    const x = std.math.asin(std.math.clamp(-r[9], -1, 1));
    const y = std.math.atan2(r[8], r[10]);
    const z = std.math.atan2(r[1], r[5]);
    return rot.euler(std.math.clamp(x, lo[0], hi[0]), std.math.clamp(y, lo[1], hi[1]), std.math.clamp(z, lo[2], hi[2]));
}

fn mul(a: Mat, b: Mat) Mat {
    var r: Mat = undefined;
    for (0..4) |col| for (0..4) |row| {
        var s: f32 = 0;
        for (0..4) |k| s += a[k * 4 + row] * b[col * 4 + k];
        r[col * 4 + row] = s;
    };
    return r;
}

fn translate(v: [3]f32) Mat {
    var r = rot.ident();
    r[12] = v[0];
    r[13] = v[1];
    r[14] = v[2];
    return r;
}

fn xform(m: Mat, v: [3]f32) [3]f32 {
    return .{ m[0] * v[0] + m[4] * v[1] + m[8] * v[2] + m[12], m[1] * v[0] + m[5] * v[1] + m[9] * v[2] + m[13], m[2] * v[0] + m[6] * v[1] + m[10] * v[2] + m[14] };
}

test "足を上げると、ひざが前へ曲がって足首が届く" {
    const t = std.testing;
    // 足(根)→ ひざ → 足首。腿もすねも長さ 4、真下へ
    const offs = [_][3]f32{ .{ 0, -4, 0 }, .{ 0, 0, 0 } }; // [ひざ, 足]
    var rots = [_]Mat{ rot.ident(), rot.ident() };
    const lims = [_]?[2][3]f32{ .{ .{ -std.math.pi, 0, 0 }, .{ -0.008, 0, 0 } }, null };
    const goal = [3]f32{ 0, -6, 0 }; // 足首を 2 だけ上げる
    solve(rot.ident(), &offs, .{ 0, -4, 0 }, &rots, goal, 40, 2.0, &lims);
    var g: [8]Mat = undefined;
    chain(rot.ident(), &offs, &rots, &g);
    const e = xform(g[0], .{ 0, -4, 0 });
    try t.expectApproxEqAbs(@as(f32, -6), e[1], 0.05);
    try t.expectApproxEqAbs(@as(f32, 0), e[0], 0.05);
    // ひざは前(MMD の前は −Z)へ出る: ひざの位置の z が負
    try t.expect(g[0][14] < 0);
}
