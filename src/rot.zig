//! 回転の計算(列優先 4x4 の行列 m[列 * 4 + 行]。回転部分だけを使う)
const std = @import("std");

pub const Mat = [16]f32;

pub fn ident() Mat {
    return .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
}

pub fn dot(a: [3]f32, b: [3]f32) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

pub fn cross(a: [3]f32, b: [3]f32) [3]f32 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

pub fn norm(v: [3]f32) [3]f32 {
    const l = @sqrt(dot(v, v));
    return if (l > 0) .{ v[0] / l, v[1] / l, v[2] / l } else v;
}

/// 行列の回転部分で向きを回す
pub fn dir3(mm: Mat, v: [3]f32) [3]f32 {
    return .{ mm[0] * v[0] + mm[4] * v[1] + mm[8] * v[2], mm[1] * v[0] + mm[5] * v[1] + mm[9] * v[2], mm[2] * v[0] + mm[6] * v[1] + mm[10] * v[2] };
}

/// 行列の回転部分の逆で向きを回す
pub fn dir3T(mm: Mat, v: [3]f32) [3]f32 {
    return .{ mm[0] * v[0] + mm[1] * v[1] + mm[2] * v[2], mm[4] * v[0] + mm[5] * v[1] + mm[6] * v[2], mm[8] * v[0] + mm[9] * v[1] + mm[10] * v[2] };
}

/// 軸 a の周りに角度 ang 回す(ロドリゲス)
pub fn rotAxis(a: [3]f32, ang: f32) Mat {
    const c0 = @cos(ang);
    const s0 = @sin(ang);
    const k = 1 - c0;
    var r = ident();
    // 列優先: r[列 * 4 + 行]
    r[0] = c0 + a[0] * a[0] * k;
    r[1] = a[1] * a[0] * k + a[2] * s0;
    r[2] = a[2] * a[0] * k - a[1] * s0;
    r[4] = a[0] * a[1] * k - a[2] * s0;
    r[5] = c0 + a[1] * a[1] * k;
    r[6] = a[2] * a[1] * k + a[0] * s0;
    r[8] = a[0] * a[2] * k + a[1] * s0;
    r[9] = a[1] * a[2] * k - a[0] * s0;
    r[10] = c0 + a[2] * a[2] * k;
    return r;
}

/// 向き a を向き b へ回す、いちばん小さい回転(どちらも長さ 1)
pub fn rotFromTo(a: [3]f32, b: [3]f32) Mat {
    const c0 = std.math.clamp(dot(a, b), -1, 1);
    const ax = cross(a, b);
    const l = @sqrt(dot(ax, ax));
    if (l < 1e-6) return ident(); // 同じ向き(真逆は揺れでは起きない)
    return rotAxis(.{ ax[0] / l, ax[1] / l, ax[2] / l }, std.math.acos(c0));
}

/// 回転を w 倍する(軸はそのまま、角度だけ)
pub fn scaleRot(r: Mat, w: f32) Mat {
    if (w == 1) return r;
    const tr0 = r[0] + r[5] + r[10];
    const ang = std.math.acos(std.math.clamp((tr0 - 1) / 2, -1, 1));
    if (ang < 1e-5) return ident();
    const s2 = 2 * @sin(ang);
    if (@abs(s2) < 1e-5) return ident();
    const ax = [3]f32{ (r[6] - r[9]) / s2, (r[8] - r[2]) / s2, (r[1] - r[4]) / s2 };
    return rotAxis(norm(ax), ang * w);
}

test "rotFromTo と rotAxis" {
    const r = rotFromTo(.{ 0, -1, 0 }, .{ 1, 0, 0 });
    const v = dir3(r, .{ 0, -1, 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 1), v[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), v[1], 1e-5);
    const h = scaleRot(rotAxis(.{ 0, 0, 1 }, 1.0), 0.5);
    const u = dir3(h, .{ 1, 0, 0 });
    try std.testing.expectApproxEqAbs(@cos(@as(f32, 0.5)), u[0], 1e-5);
    try std.testing.expectApproxEqAbs(@sin(@as(f32, 0.5)), u[1], 1e-5);
    const back = dir3(scaleRot(rotAxis(.{ 0, 0, 1 }, 1.0), -1), .{ 1, 0, 0 });
    try std.testing.expectApproxEqAbs(@sin(@as(f32, -1.0)), back[1], 1e-5);
}

/// オイラー角(Ry・Rx・Rz の順に掛けたもの)
pub fn euler(x: f32, y: f32, z: f32) Mat {
    const cx = @cos(x);
    const sx = @sin(x);
    const cy = @cos(y);
    const sy = @sin(y);
    const cz = @cos(z);
    const sz = @sin(z);
    // Rx·Rz の各行に Ry を掛ける(列優先 m[列 * 4 + 行])
    return .{
        cy * cz + sy * sx * sz,  cx * sz, -sy * cz + cy * sx * sz, 0,
        -cy * sz + sy * sx * cz, cx * cz, sy * sz + cy * sx * cz,  0,
        sy * cx,                 -sx,     cy * cx,                 0,
        0,                       0,       0,                       1,
    };
}

test "euler は X だけなら rotAxis(X) と同じ" {
    const a = euler(0.7, 0, 0);
    const b = rotAxis(.{ 1, 0, 0 }, 0.7);
    for (a, b) |x, y| try std.testing.expectApproxEqAbs(y, x, 1e-6);
    const c = euler(0, 0.4, 0);
    const d = rotAxis(.{ 0, 1, 0 }, 0.4);
    for (c, d) |x, y| try std.testing.expectApproxEqAbs(y, x, 1e-6);
}
