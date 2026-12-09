//! ame-character: 3D のキャラクター(MMD の PMX)を動かす、画面に依存しない部品
pub const pmx = @import("pmx.zig");
pub const rot = @import("rot.zig");
pub const spring = @import("spring.zig");
pub const vmd = @import("vmd.zig");
pub const ik = @import("ik.zig");
pub const shellact = @import("shellact.zig");

test {
    _ = pmx;
    _ = rot;
    _ = spring;
    _ = vmd;
    _ = ik;
    _ = shellact;
}
