"""顔の合成（Phase 6-7 段階2。報告書 125 §7・127）。pet_art.py の import から呼ぶ。

すでにある絵の「目の線」と「くちばし」だけを、ほかの姿勢の絵へ移して 1 枚の絵を作る。
- もとの目は、まわりの肌の色でうめて消す。体の輪郭線には触れない（横顔の奥の目も欠けない）
- 移すのは目の線だけ（四角く切り貼りしない）ので、肌の色の境目が出ない
- 顔のほかは、土台の絵と 1 画素も変わらない（表情が変わっても体がちらつかない）
- 大きさ・位置の数値は、すがたごとに RECIPES に書く（512×512 の絵の中の位置）
"""

from dataclasses import dataclass, field

import numpy as np
from PIL import Image, ImageDraw, ImageFilter


@dataclass(frozen=True)
class Pose:
    """姿勢の絵の顔の位置。eyes：(中心x, 中心y, 横の倍率, 縦の倍率)。beak：(中心x, 中心y, 倍率)。なければ口は変えない"""

    eyes: tuple
    beak: tuple | None = None
    shift: float = 0  # 横顔の奥の目（細い目）を、輪郭から離す分


@dataclass(frozen=True)
class Recipe:
    eyes: tuple  # 正面の絵の、目の中心（左・右）
    eye: tuple  # 目のまわりの (横, 縦) の半分の大きさ
    beak: tuple  # 正面の絵の、くちばしの範囲（左・上・右・下）
    poses: dict
    make: dict = field(default_factory=dict)  # できる絵：(土台, 目をもらう絵, くちばしをもらう絵)


def _arr(im):
    return np.array(im.convert("RGBA")).astype(float)


def _grow(mask, n):
    return np.array(Image.fromarray((mask * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(n * 2 + 1))) > 0


def _parts(mask):
    """つながった所ごとに番号を付ける"""
    out, n = np.zeros(mask.shape, int), 0
    for y, x in zip(*np.where(mask)):
        if out[y, x]:
            continue
        n += 1
        stack = [(y, x)]
        out[y, x] = n
        while stack:
            b, a = stack.pop()
            for q, p in ((b + 1, a), (b - 1, a), (b, a + 1), (b, a - 1)):
                if 0 <= q < mask.shape[0] and 0 <= p < mask.shape[1] and mask[q, p] and not out[q, p]:
                    out[q, p] = n
                    stack.append((q, p))
    return out


def _fill(a, hole):
    """hole を、まわりの肌の色でなめらかにうめる。ほお・線・くちばしの色は使わない（にじませない）"""
    ys, xs = np.where(hole)
    if not len(ys):
        return a.copy()
    y0, y1, x0, x1 = ys.min() - 2, ys.max() + 3, xs.min() - 2, xs.max() + 3
    o = a.copy()
    c, h = o[y0:y1, x0:x1, :3], hole[y0:y1, x0:x1]
    ring = _grow(h, 2) & ~h
    tone = np.median(c[ring], axis=0)
    skin = ~h & (np.abs(c - tone).max(2) < 14)
    c[h] = tone
    use = (h | skin).astype(float)[..., None]
    use[[0, -1]] = use[:, [0, -1]] = 0
    total = sum(np.roll(use, d, ax) for d, ax in ((1, 0), (-1, 0), (1, 1), (-1, 1)))
    for _ in range(1500):
        m = sum(np.roll(c * use, d, ax) for d, ax in ((1, 0), (-1, 0), (1, 1), (-1, 1))) / np.maximum(total, 1)
        c[h] = m[h]
    o[y0:y1, x0:x1, :3] = c
    return o


def eye_hole(a, cx, cy, rx, ry):
    """(cx, cy) の目（線・白い光もふくむ）の範囲。体の輪郭線・くちばしには広げない"""
    h, w = a.shape[:2]
    yy, xx = np.mgrid[:h, :w]
    near = (np.abs(xx - cx) <= rx) & (np.abs(yy - cy) <= ry)
    dark = (a[..., :3].max(2) < 150) & (a[..., 3] > 200)
    n = _parts(dark & _grow(near, 14))
    inside = [k for k in np.unique(n[near]) if k and (np.abs(xx - cx) <= rx + 2)[n == k].all() and (np.abs(yy - cy) <= ry + 2)[n == k].all()]
    if not inside:
        raise ValueError(f"目が見つからない（{cx}, {cy}）")
    eye = np.isin(n, inside)
    ys, xs = np.where(eye)
    # 目の中の白い光も消す（いちばん外の線の内側をうめる）
    solid = np.zeros_like(eye)
    for y in range(ys.min(), ys.max() + 1):
        r = xs[ys == y]
        solid[y, r.min() : r.max() + 1] = True
    keep = _grow(dark & ~eye, 2)  # ほかの線と、そのふち
    # ほお（赤みのある明るい色）は、ふちまで残す
    cheek = (a[..., 0] > 225) & (a[..., 0] - a[..., 1] > 55) & ~_grow(solid, 1)
    return _grow(solid, 4) & ~keep & ~cheek & (a[..., 3] == 255)


def eye_lines(a, cx, cy, rx, ry):
    """目の線だけを取り出す：(色, 濃さ) と、切り出した左上・中心からの位置"""
    hole = eye_hole(a, cx, cy, rx, ry)
    skin = _fill(a, hole)
    line = np.median(a[hole & (a[..., :3].max(2) < 95)][:, :3], axis=0)
    gap = np.linalg.norm(skin[..., :3] - line, axis=2)
    k = np.clip(np.linalg.norm(skin[..., :3] - a[..., :3], axis=2) / np.maximum(gap, 1), 0, 1) * hole
    k[k < 0.06] = 0
    y, x, r = round(cy), round(cx), max(rx, ry) + 8
    return line, k[y - r : y + r, x - r : x + r]


def _put_eye(a, line, k, cx, cy, kx, ky):
    im = Image.fromarray((k * 255).astype(np.uint8))
    z = 8  # 位置を 1/8 画素まで合わせる
    big = Image.new("L", (a.shape[1], a.shape[0]), 0)
    w, h = im.width * kx, im.height * ky
    # 出力 → もと の対応（拡大と移動を一度に。ぼけが少ない）
    sup = im.resize((im.width * z, im.height * z), Image.BICUBIC)
    sx, sy = im.width * z / w, im.height * z / h
    big = sup.transform(
        (a.shape[1] * 2, a.shape[0] * 2),
        Image.AFFINE,
        (sx / 2, 0, -(cx - w / 2) * sx, 0, sy / 2, -(cy - h / 2) * sy),
        Image.BICUBIC,
    ).resize((a.shape[1], a.shape[0]), Image.BOX)
    m = np.array(big).astype(float)[..., None] / 255
    m *= a[..., 3:] == 255
    a[..., :3] = a[..., :3] * (1 - m) + line * m


def _put_beak(a, src, box, cx, cy, k):
    """くちばしを、肌の色を合わせて重ねる（ふちはぼかす）"""
    x0, y0, x1, y1 = box
    part = Image.fromarray(src[y0:y1, x0:x1].round().astype(np.uint8))
    mask = Image.new("L", part.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((4, 4, part.width - 5, part.height - 5), 12, fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(2))
    size = (round(part.width * k), round(part.height * k))
    part, mask = part.resize(size, Image.LANCZOS), mask.resize(size, Image.LANCZOS)
    x, y = round(cx - size[0] / 2), round(cy - size[1] / 2)
    p, m = np.array(part).astype(float), np.array(mask).astype(float) / 255
    here = a[y : y + size[1], x : x + size[0]]
    ring = (m > 0.15) & (m < 0.85)
    p[..., :3] += np.median(here[ring][:, :3] - p[ring][:, :3], axis=0)
    m = m[..., None] * (here[..., 3:] == 255)
    here[..., :3] = here[..., :3] * (1 - m) + np.clip(p[..., :3], 0, 255) * m


def compose(recipe, arts, name):
    """[arts]：{表情: 画像}。できる絵 name を作る"""
    base, eyes, beak = recipe.make[name]
    pose = recipe.poses[base]
    a = _arr(arts[base])
    before = a.copy()
    rx, ry = recipe.eye
    src = _arr(arts[eyes])
    for (ex, ey), (cx, cy, kx, ky) in zip(recipe.eyes, pose.eyes):
        line, k = eye_lines(src, ex, ey, rx, ry)
        a = _fill(a, eye_hole(a, cx, cy, round(rx * kx) + 2, round(ry * ky) + 2))
        _put_eye(a, line, k, cx + (pose.shift if kx < 1 else 0), cy, kx, ky)
    if beak and pose.beak:
        _put_beak(a, _arr(arts[beak]), recipe.beak, *pose.beak)
    out = np.clip(a.round(), 0, 255).astype(np.uint8)
    out[..., 3] = before[..., 3].astype(np.uint8)
    return Image.fromarray(out)


def needs(recipe, name):
    return [x for x in dict.fromkeys(recipe.make[name]) if x]


def area(recipe, base):
    """変わってよい範囲（顔）。ほかは土台と同じでなければならない"""
    pose = recipe.poses[base]
    rx, ry = recipe.eye
    xs = [v for x, _, k, _ in pose.eyes for v in (x - rx * k - 12, x + rx * k + 12)]
    ys = [v for _, y, _, k in pose.eyes for v in (y - ry * k - 12, y + ry * k + 12)]
    if pose.beak:
        x0, y0, x1, y1 = recipe.beak
        cx, cy, k = pose.beak
        ys += [cy + (y1 - y0) / 2 * k + 3]
    return round(min(xs)), round(min(ys)), round(max(xs)), round(max(ys))


_SIT = 99 / 95  # 座った絵は、顔が少し大きい（目の間隔の比）
RECIPES = {
    "sanpodori/child/base": Recipe(
        eyes=((202.5, 214.5), (297.5, 214.5)),
        eye=(24, 26),
        beak=(222, 196, 278, 262),
        poses={
            "normal": Pose(((202.5, 214.5, 1, 1), (297.5, 214.5, 1, 1)), (250, 229, 1)),
            "walk": Pose(((274, 216, 1, 1), (346, 210.5, 0.55, 1)), shift=-1.5),
            "walk2": Pose(((274, 216, 1, 1), (346, 210.5, 0.55, 1)), shift=-1.5),
            "sit": Pose(((200.5, 295, _SIT, _SIT), (299.5, 295, _SIT, _SIT)), (250, 310, _SIT)),
        },
        make={
            "yawn": ("normal", "sleep", "eat"),
            "walkhappy": ("walk", "happy", None),
            "walk2happy": ("walk2", "happy", None),
            "walkblink": ("walk", "sleep", None),
            "walk2blink": ("walk2", "sleep", None),
            "sithappy": ("sit", "happy", "happy"),
            "sitblink": ("sit", "sleep", None),
            "sityawn": ("sit", "sleep", "eat"),
        },
    )
}
