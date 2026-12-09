# ame-character

3D のキャラクター(MMD の **PMX** モデル)を動かすための、画面に依存しない部品です。Zig だけで書いています。
[SeoritsuOS](https://github.com/TatsuyaM2667/SeoritsuOS)(Wayland のデスクトップシェル。旧名 ame-shell)の、壁紙の上に立つキャラクターから切り出しました。
描画(OpenGL ES)・しぐさ・画面とのつながりは SeoritsuOS の `src/desktop/character.zig` にあり、この部品を使っています。

## 中身

| モジュール | やること |
|---|---|
| `pmx` | PMX 2.0 / 2.1 を読む(頂点・面・材質・テクスチャ・ボーン・モーフ・剛体)。ボーンは親・先端・回転付与(MMD の「回転付与」)・IK も読む |
| `spring` | 揺れ物(髪・ベール・スカート・リボン)の骨 1 本ぶんのばね。先端の点を verlet で動かし、しぐさの形へ戻す力・重力・空気の抵抗・長さの拘束・カプセルと球の当たり判定からの押し出し・形からずれてよい角度の円錐(MMD のジョイントの角度の制限の代わり)をかける(重力は足さない。モデルの形がもう垂れた形なので、動いたときの遅れだけ) |
| `rot` | 回転の計算(列優先 4x4)。軸と角度(ロドリゲス)・向きから向きへのいちばん小さい回転・回転を w 倍(回転付与の重み) |
| `vmd` | VMD(MMD のモーション)を読み、フレームの骨の位置・回転(VMD の補間の曲線と slerp)と表情の重みを取り出す。名前の Shift-JIS は使う側が直す(decode を渡す) |
| `ik` | IK。ひざ(X だけ曲がる 2 本の鎖)は余弦定理で、ほかは CCD で。回転の範囲(オイラー角)も守る |
| `shellact` | 端末のコマンド行から、キャラクターが演じる操作を決める(`cd` → フォルダを開く、`rm` → ほどく、`git push` → 送り出す、エディタ → 書き込む など) |

## 使い方

```sh
zig fetch --save git+https://github.com/TatsuyaM2667/ame-character
```

```zig
// build.zig
const ch = b.dependency("ame_character", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("ame-character", ch.module("ame-character"));
```

```zig
const ach = @import("ame-character");
const model = try ach.pmx.parse(allocator, bytes);
// 揺れ物: 剛体のうち「物理」(mode 1・2)の骨ごとに Spring、「骨に追従」(mode 0)を Collider に
var s = ach.spring.Spring{ .len = 1.2, .radius = 0.3, .mask = model.rigids[0].mask };
const tip = s.step(head, target, time, colliders);
```

## ビルド

```sh
zig build test   # Zig 0.13。libc も要らない
```

ライセンス: GPL-3.0(SeoritsuOS と同じ)
