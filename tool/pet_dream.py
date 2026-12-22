"""ゆめのすがた（妖精・狼男・小人）の取り込み（Ver.2.1。報告書 175・177）。pet_art.py の dream から呼ぶ。

原画は、表情ごとに体の線・色がわずかにちがう（小人は体の大きさも最大 1% ほど）。そのまま切り替えるとちらつくので、
- 表情の絵を ふつうの絵にぴったり重ね（ALIGN）、**変わった顔の部品だけ**を ふつうの絵に移す。顔のほかは 1 画素も変わらない
- 歩き 2 枚は上半身をそろえ、足のいちばん下（地面）を合わせる。妖精は浮いているので、頭の高さを合わせる
- 小人の歩き・座りと、妖精の座りは、顔の向きが立ち絵と同じなので、立ち絵の表情を移して作る（MADE_FACES）。
  狼男の歩き・座りと、妖精の移動は、顔の向きがちがうので作らない（アプリは、合う顔がないとき立ち絵で気持ちを出す）
座標は、原画を 1024×1024 にそろえたときの位置。
"""

import numpy as np
from PIL import Image, ImageFilter

WORK = 1024
FACES = ["blink", "smile", "happy", "delighted", "eat", "sleepy", "sleep", "troubled", "sulky", "angry"]
POSES = ["walk", "walk2", "sit"]

# 表情が変わる範囲（左・上・右・下）
BOX = {"fairy": (380, 268, 652, 474), "werewolf": (326, 240, 660, 528), "dwarf": (452, 290, 700, 524)}
# まばたきで変わる範囲（口は変えない）
EYES = {"fairy": (380, 300, 652, 424), "werewolf": (326, 290, 640, 430), "dwarf": (452, 330, 692, 424)}

# 表情の絵を ふつうの絵に重ねる補正：(倍率, 右へ, 下へ)。体の下半分で合わせて求めた値
ALIGN = {
    "dwarf": {
        "blink": (0.998, -0.5, 2.0),
        "smile": (1.002, -0.5, 0.0),
        "happy": (1.003, 0.0, 2.0),
        "delighted": (1.010, 0.0, 1.0),
        "eat": (1.007, -0.5, 2.5),
        "sleepy": (0.998, -0.5, 1.5),
        "sleep": (1.000, 0.0, 0.5),
        "troubled": (1.004, -0.5, 2.0),
        "sulky": (1.003, -0.5, 2.0),
        "angry": (1.003, -0.5, 0.5),
    },
}
# 歩き 2 枚目を 1 枚目の上半身に重ねる補正：(倍率, 右回りの角度, 右へ, 下へ)
STEP = {"fairy": (1.003, 0, 16, 4), "werewolf": (1.004, 0.2, 8, -3.6), "dwarf": (1, 0, 0, 0)}
HIP = {"werewolf": 720, "dwarf": 800}  # ここより下（脚）だけを伸ばして、地面にそろえる
# 立ち絵の表情を移して作る絵：形 → 頭のずれ（右へ・下へ・角度）
MADE_FACES = {"dwarf": {"walk": (0, 0, 0), "walk2": (0, 0, 0), "sit": (-2, 8, 0.6)}, "fairy": {"sit": (0, 0.8, 0)}}
MADE_SET = ["blink", "smile", "happy", "sleepy", "troubled", "sulky", "angry"]
MADE_SIT = ["delighted"]


def base_of(x):
    """その絵の、顔のほかの土台：表情 → ふつうの絵、walkhappy → walk"""
    return next((p for p in ("walk2", "walk", "sit") if x.startswith(p)), "normal")


def parts_of(x):
    b = base_of(x)
    return f"{b}＋{x[len(b):]}"


def _pre(im):
    return np.array(im.convert("RGBa")).astype(float)


def _img(pre):
    return Image.frombytes("RGBa", pre.shape[1::-1], np.clip(pre.round(), 0, 255).astype(np.uint8).tobytes()).convert("RGBA")


def warp(im, k=1, turn=0, dx=0, dy=0, c=(WORK / 2, WORK / 2)):
    if (k, turn, dx, dy) == (1, 0, 0, 0):
        return im
    t = np.deg2rad(turn)
    a, b = np.cos(t) / k, np.sin(t) / k
    x, y = c[0] + dx, c[1] + dy
    m = (a, b, c[0] - a * x - b * y, -b, a, c[1] + b * x - a * y)
    return im.convert("RGBa").transform(im.size, Image.AFFINE, m, Image.BICUBIC).convert("RGBA")


def _open(mask, n):
    im = Image.fromarray((mask * 255).astype(np.uint8))
    return np.array(im.filter(ImageFilter.MinFilter(n)).filter(ImageFilter.MaxFilter(n))) > 0


def _spread(im, kind, r, step):
    """[r] だけ広げる・縮める（大きい窓は遅いので、小さい窓を重ねる。結果は同じ）"""
    for _ in range(r // step):
        im = im.filter(kind(step * 2 + 1))
    return im


def patch(normal, art, box):
    """[art] の、[normal] とちがう顔の部品：(色, 濃さ)。細い線のずれ・色のゆらぎは数えない"""
    n, e = (np.array(im).astype(float) for im in (normal, art))
    x0, y0, x1, y1 = box
    inside = np.zeros(n.shape[:2], bool)
    inside[y0:y1, x0:x1] = True
    solid = (n[..., 3] > 250) & (e[..., 3] > 250)
    d = np.abs(n[..., :3] - e[..., :3]).max(2)
    same = inside & solid & (d < 30)
    e[..., :3] += np.median((n - e)[..., :3][same], axis=0)  # 肌の色のわずかな差を合わせる
    d = np.abs(n[..., :3] - e[..., :3]).max(2)
    core = _open((d > 26) & inside & solid, 5)
    if not core.any():
        raise ValueError("顔の部品が見つからない（ふつうの絵と同じ顔になっている）")
    # 部品どうしのすき間をうめて、まとめて移す（口の線などを、半分だけ混ぜてにじませない）
    m = Image.fromarray((core * 255).astype(np.uint8))
    m = _spread(_spread(m, ImageFilter.MaxFilter, 25, 5), ImageFilter.MinFilter, 16, 4)
    m = np.array(m.filter(ImageFilter.GaussianBlur(3))).astype(float) / 255
    return np.clip(e, 0, 255), m * solid


def paste(base, rgb, m):
    b = np.array(base).astype(float)
    m = (m * (b[..., 3] > 250))[..., None]
    b[..., :3] = b[..., :3] * (1 - m) + rgb[..., :3] * m
    return Image.fromarray(b.round().astype(np.uint8))


def bottom(im):
    return int(np.where((np.array(im)[..., 3] >= 128).any(axis=1))[0].max()) + 1


def legs(im, hip, ground):
    """[hip] より下だけを、なめらかに伸び縮みさせて、足のいちばん下を [ground] にする"""
    low, a = bottom(im), _pre(im)
    if abs(low - ground) > (ground - hip) * 0.12:
        raise ValueError(f"足もとの差が大きすぎる（{low} と {ground}）")
    y = np.arange(WORK, dtype=float)
    src = np.where(y < hip, y, hip + (y - hip) * (low - hip) / (ground - hip))
    i = np.clip(np.floor(src).astype(int), 0, WORK - 2)
    f = np.clip(src - i, 0, 1)[:, None, None]
    return _img(a[i] * (1 - f) + a[i + 1] * f)


def build(form, arts):
    """[arts]：{表情: 1024×1024 の原画}。取り込む絵を全部作る（まだ 1024×1024・位置は normal のまま）"""
    normal = arts["normal"]
    out, parts = {"normal": normal}, {}
    for x in FACES:
        if x not in arts:
            continue
        k, dx, dy = ALIGN.get(form, {}).get(x, (1, 0, 0))
        parts[x] = patch(normal, warp(arts[x], k, 0, dx, dy), (EYES if x == "blink" else BOX)[form])
        out[x] = paste(normal, *parts[x])
    ground = bottom(normal)
    if "walk" in arts and "walk2" in arts:
        one, two = arts["walk"], warp(arts["walk2"], *STEP[form])
        if form in HIP:  # 地面を歩く
            one, two = (legs(im, HIP[form], ground) for im in (one, two))
        out["walk"], out["walk2"] = one, two
    if "sit" in arts:
        out["sit"] = warp(arts["sit"], dy=ground - bottom(arts["sit"]))
    for pose, (dx, dy, turn) in MADE_FACES.get(form, {}).items():
        if pose not in out:
            continue
        if pose == "sit":
            dy += ground - bottom(arts["sit"])
        x0, y0, x1, y1 = BOX[form]
        c = ((x0 + x1) / 2, (y0 + y1) / 2)
        for x in MADE_SET + (MADE_SIT if pose == "sit" else []):
            if x not in parts:
                continue
            rgb, m = parts[x]
            # 立ち絵の「ふつうの顔」との差ではなく、部品そのものを、頭のずれだけ動かして重ねる
            layer = _img(np.dstack([rgb[..., :3] * m[..., None], m * 255]))
            layer = np.array(warp(layer, 1, turn, dx, dy, c)).astype(float)
            out[pose + x] = paste(out[pose], layer, layer[..., 3] / 255)
    return out
