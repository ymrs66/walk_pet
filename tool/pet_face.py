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

CANVAS = 512
FACE_ONLY = ("sleepy", "troubled", "angry", "smile", "delighted", "sulky")  # 顔だけをもらう絵（transplant）
LINES = ("smile",)  # 目が線だけの顔は、線だけを移す（色の差では移さない）
# 歩き・座りへ移すときの、目のまわりの範囲：(くちばし側の幅, まゆと目の境め)。境めが None なら、まゆも目と一緒に移す
MARKS = {"sulky": (25, -13), "angry": (25, None), "delighted": (20, -26)}
TALL_BEAK = {"delighted": 10}  # 下へ長いくちばし（画素）
DEEPER = {"delighted": 22}  # 口を大きくあけた顔は、あごの下までもらう（下へ広げる画素）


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
    if not eye.any(axis=1)[slice(*(np.where(eye.any(axis=1))[0][[0, -1]]))].all():
        # はなれた まゆ（不満顔）は残して、目だけにする
        eye = np.isin(n, [k for k in inside if yy[n == k].max() > cy])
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


def _put_marks(a, marks, ex, ey, cx, cy, kx, ky, left, rows, inner=20):
    """目・まぶた・まゆ（色が何色もある部品）を重ねる。[marks]：顔の部品を消した絵との差"""
    h, w = a.shape[:2]
    yy, xx = np.mgrid[:h, :w]
    side = (ex - xx) if left else (xx - ex)
    mine = (side < 30) & (side > -inner) & (yy >= ey + rows[0]) & (yy < ey + rows[1])  # くちばしの側はせまく
    back = (1 / kx, 0, ex - cx / kx, 0, 1 / ky, ey - cy / ky)
    d = np.stack(
        [
            np.array(
                Image.fromarray((marks[..., c] * mine).astype(np.float32)).transform((w, h), Image.AFFINE, back, Image.BICUBIC)
            )
            for c in range(3)
        ],
        2,
    ).astype(float)
    d[np.abs(d).max(2) < 5] = 0
    edge = _grow((a[..., :3].max(2) < 150) & (a[..., 3] > 200), 1)  # 体の輪郭線には重ねない
    d[edge | (a[..., 3] != 255)] = 0
    a[..., :3] = np.clip(a[..., :3] + d, 0, 255)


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
    skin = _arr(arts["normal"]) if eyes in FACE_ONLY and eyes not in LINES else None
    for ex, ey in recipe.eyes if skin is not None else ():
        skin = _fill(skin, eye_hole(skin, ex, ey, rx, ry))
    if skin is not None and beak and pose.beak:
        x0, y0, x1, y1 = recipe.beak
        more = TALL_BEAK.get(beak, 0)
        bx, by, k = pose.beak
        _put_beak(a, _arr(arts[beak]), (x0, y0, x1, y1 + more), bx, by + more / 2 * k, k)  # 先に口。となりの目のふちを、ぼかさない
    for (ex, ey), (cx, cy, kx, ky) in zip(recipe.eyes, pose.eyes):
        a = _fill(a, eye_hole(a, cx, cy, round(rx * kx) + 2, round(ry * ky) + 2))
        at = cx + (pose.shift if kx < 1 else 0)
        if skin is not None:
            left = ex < CANVAS / 2
            inner, brow = MARKS.get(eyes, (20, -20))
            _put_marks(a, src - skin, ex, ey, at, cy, kx, ky, left, (-48 if brow is None else brow, 24), inner)
            if brow is None:
                continue
            # 横顔の奥のまゆは、輪郭にかからないように少し内側・下へ
            in_, low = (3, 3) if kx < 1 else (0, 0)
            _put_marks(a, src - skin, ex, ey, at - in_, cy + low, kx, ky, left, (-48, brow), inner)
        else:
            _put_eye(a, *eye_lines(src, ex, ey, rx, ry), at, cy, kx, ky)
    if skin is None and beak and pose.beak:
        _put_beak(a, _arr(arts[beak]), recipe.beak, *pose.beak)
    out = np.clip(a.round(), 0, 255).astype(np.uint8)
    out[..., 3] = before[..., 3].astype(np.uint8)
    return Image.fromarray(out)


def needs(recipe, name):
    more = ("normal",) if recipe.make[name][1] in FACE_ONLY and recipe.make[name][1] not in LINES else ()  # 顔の部品だけを取り出すのに使う
    return [x for x in dict.fromkeys(recipe.make[name] + more) if x]


def area(recipe, base):
    """変わってよい範囲（顔）。ほかは土台と同じでなければならない"""
    pose = recipe.poses[base]
    rx, ry = recipe.eye
    xs = [v for x, _, k, _ in pose.eyes for v in (x - rx * k - 12, x + rx * k + 12)]
    ys = [v for _, y, _, k in pose.eyes for v in (y - max(ry + 12, 50) * k, y + ry * k + 12)]
    if pose.beak:
        x0, y0, x1, y1 = recipe.beak
        cx, cy, k = pose.beak
        more = max((TALL_BEAK.get(m[2], 0) for m in recipe.make.values() if m[0] == base), default=0)
        ys += [cy + ((y1 - y0) / 2 + more) * k + 3]
    return round(min(xs)), round(min(ys)), round(max(xs)), round(max(ys))


_SIT = 99 / 95  # 座った絵は、顔が少し大きい（目の間隔の比）
RECIPES = {
    "sanpodori/child/base": Recipe(
        eyes=((202.5, 214.5), (297.5, 214.5)),
        eye=(24, 26),
        beak=(222, 196, 278, 262),
        poses={
            "normal": Pose(((202.5, 214.5, 1, 1), (297.5, 214.5, 1, 1)), (250, 229, 1)),
            "troubled": Pose(((202.5, 214.5, 1, 1), (297.5, 214.5, 1, 1))),
            "sittroubled": Pose(((200.5, 295, _SIT, _SIT), (299.5, 295, _SIT, _SIT))),
            "walk": Pose(((274, 216, 1, 1), (346, 210.5, 0.55, 1)), (317, 229, 0.88), shift=-1.5),
            "walk2": Pose(((274, 216, 1, 1), (346, 210.5, 0.55, 1)), (317, 229, 0.88), shift=-1.5),
            "sulky": Pose(((202.5, 214.5, 1, 1), (297.5, 214.5, 1, 1))),
            "sitsulky": Pose(((200.5, 295, _SIT, _SIT), (299.5, 295, _SIT, _SIT))),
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
            "walksleepy": ("walk", "sleepy", None),
            "walk2sleepy": ("walk2", "sleepy", None),
            "sitsleepy": ("sit", "sleepy", None),
            "walktroubled": ("walk", "troubled", "troubled"),
            "walk2troubled": ("walk2", "troubled", "troubled"),
            "sittroubled": ("sit", "troubled", "troubled"),
            "troubledblink": ("troubled", "sleep", None),
            "sittroubledblink": ("sittroubled", "sleep", None),
            "walksmile": ("walk", "smile", None),
            "walk2smile": ("walk2", "smile", None),
            "sitsmile": ("sit", "smile", None),
            "walksulky": ("walk", "sulky", "sulky"),
            "walk2sulky": ("walk2", "sulky", "sulky"),
            "sitsulky": ("sit", "sulky", "sulky"),
            "walkangry": ("walk", "angry", "angry"),
            "walk2angry": ("walk2", "angry", "angry"),
            "sitangry": ("sit", "angry", "angry"),
            "sitdelighted": ("sit", "delighted", "delighted"),
            "sulkyblink": ("sulky", "sleep", None),
            "sitsulkyblink": ("sitsulky", "sleep", None),
        },
    )
}


# ---- 届いた表情の絵（眠い顔・困り顔・怒り顔）から、顔だけをもらう（Phase 6-7 段階3。報告書 128）----

# 正面の絵の顔の範囲（左の目の中心x・右の目の中心x・目の中心y・上の幅・下の幅）。体の輪郭線はふくんでいてもよい
FACES = {
    "sanpodori/baby/base": (212, 305, 267, 46, 44),
    "sanpodori/child/base": (203, 298, 215, 46, 48),
    "sanpodori/adult/genki": (264, 345, 180, 44, 44),
    "sanpodori/adult/tabi": (200, 287, 204, 46, 46),
    "ashipo/baby/base": (220, 292, 349, 42, 28),
    "ashipo/child/base": (202, 303, 299, 50, 34),
    "ashipo/adult/kake": (202, 305, 231, 54, 38),
    "ashipo/adult/nonbiri": (198, 309, 252, 50, 36),
    "arukinoko/baby/base": (223, 291, 335, 36, 30),
    "arukinoko/child/base": (202, 301, 252, 44, 36),
    "arukinoko/adult/mori": (206, 297, 241, 40, 34),
    "arukinoko/adult/yoru": (202, 301, 252, 46, 34),
}

# 眠い顔の補正（まぶたの外側を下げる傾き・口の大きさ）。水平のまぶた＋大きな笑い口は、すまし顔・じと目に見えるため
DROWSY = {
    "sanpodori/baby/base": (0.14, 1),
    "sanpodori/child/base": (0.14, 1),
    "sanpodori/adult/genki": (0.24, 1),
    "ashipo/baby/base": (0.14, 0.7),
    "ashipo/child/base": (0.12, 0.7),
    "ashipo/adult/kake": (0.14, 0.7),
    "ashipo/adult/nonbiri": (0.12, 0.7),
    "arukinoko/baby/base": (0.26, 0.7),
    "arukinoko/child/base": (0.24, 0.7),
    "arukinoko/adult/mori": (0.26, 0.7),
    "arukinoko/adult/yoru": (0.26, 0.7),
}


def soften(look, art):
    """眠い顔の、まぶたの傾きと口の大きさだけを直す（目の下半分・体は動かさない）"""
    tilt, mouth = DROWSY.get(look, (0, 1))
    a = _arr(art)
    l, r, y, _, down = FACES[look]
    h, w = a.shape[:2]
    yy, xx = np.mgrid[:h, :w].astype(float)
    sy, sx = yy.copy(), xx.copy()
    bird = look.startswith("sanpodori")
    top = 25 if bird else 20  # まぶたの色の所まで／帽子のふちに届かせない
    for cx, out in ((l, -1), (r, 1)):
        side = (xx - cx) * out  # 外側が正
        inner = (r - l) / 2 - (23 if bird else 6)  # くちばし・反対の目まで届かせない
        near = np.clip((34 - side) / 8, 0, 1) * np.clip((inner + side) / 3, 0, 1) * np.clip((y + 16 - yy) / 12, 0, 1) * np.clip((yy - y + top) / 6, 0, 1)
        sy -= tilt * np.clip(xx - cx, -24, 24) * out * near
    if mouth != 1:
        # 口は、目と目の間の小さな範囲。まん中へ縮める
        mx = (l + r) / 2
        ids = _parts((a[..., :3].max(2) < 165) & (np.abs(xx - mx) < 60) & (yy > y - 30) & (yy < y + down))
        found = [np.where(ids == i) for i in range(1, ids.max() + 1) if (ids == i).sum() > 20]
        ys, xs = min(found, key=lambda v: abs(v[1].min() + v[1].max() - 2 * mx))
        my = (ys.min() + ys.max()) / 2
        rx, ry = np.ptp(xs) / 2 + 3, np.ptp(ys) / 2 + 3
        far = np.maximum(np.abs(xx - mx) / rx, np.abs(yy - my) / ry)
        k = 1 + (1 / mouth - 1) * np.clip((1.35 - far) / 0.35, 0, 1)
        sx, sy = (
            np.where(far < 1.35, np.clip(mx + (xx - mx) * k, mx - rx, mx + rx), sx),
            np.where(far < 1.35, np.clip(my + (yy - my) * k, my - ry, my + ry), sy),
        )
    x0, y0 = np.clip(np.floor(sx).astype(int), 0, w - 2), np.clip(np.floor(sy).astype(int), 0, h - 2)
    fx, fy = (sx - x0)[..., None], (sy - y0)[..., None]
    out = (a[y0, x0] * (1 - fx) + a[y0, x0 + 1] * fx) * (1 - fy) + (a[y0 + 1, x0] * (1 - fx) + a[y0 + 1, x0 + 1] * fx) * fy
    return Image.fromarray(np.clip(out.round(), 0, 255).astype(np.uint8))


def face_box(look, expression=None):
    l, r, y, up, down = FACES[look]
    return l - 34, y - up, r + 34, y + down + DEEPER.get(expression, 0)


def _blur(v, r):
    """まわり r 画素の平均（たて・よこ。外は 0）"""
    for _ in range(2):
        c = np.cumsum(np.pad(v, ((r + 1, r), (0, 0))), axis=0)
        v = ((c[2 * r + 1 :] - c[: -2 * r - 1]) / (2 * r + 1)).T
    return v


# 肉ひげのある すがた：大きくあけた くちばしだけをもらう（まん中からの幅・下の端・ここより下だけ）
WATTLE = {"sanpodori/adult/genki": (25, 221, 198)}
BILL_SAME = 260  # くちばしの色のちがいが、この画素数までなら「閉じたまま」


def _solid(mask):
    """囲まれた穴（開いた口の中など）をうめる"""
    ids = _parts(~mask)
    rim = np.unique(np.concatenate([ids[0], ids[-1], ids[:, 0], ids[:, -1]]))
    return mask | (ids > 0) & ~np.isin(ids, rim)


def transplant(look, normal, art, expression=None):
    """[art]（同じすがたの、ほかの表情の絵）の目・まゆ・口だけを [normal] に移す。
    生成した絵は体の線や色がわずかにちがうので、顔の部品のほかは normal をそのまま使う"""
    n, e = _arr(normal), _arr(art)
    if n.shape != e.shape:
        raise ValueError("大きさがちがう")
    h, w = n.shape[:2]
    x0, y0, x1, y1 = face_box(look, expression)
    box = np.zeros((h, w), bool)
    box[y0:y1, x0:x1] = True
    parts = np.zeros((h, w), bool)
    outline = np.zeros((h, w), bool)
    for a in (n, e):
        ids = _parts((a[..., :3].max(2) < 125) & (a[..., 3] > 200) & _grow(box, 12))
        out = np.unique(ids[~box])
        outline |= np.isin(ids, out[out > 0])
        parts |= (ids > 0) & ~np.isin(ids, out)
    # まぶたの色・くちばし：線ではないが、はっきり変わった所。細い線のずれは数えない
    # 目の中の白い光もふくめる
    parts = np.array(Image.fromarray((parts * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(13)).filter(ImageFilter.MinFilter(13))) > 0
    later = expression in ("smile", "delighted", "sulky", "angry")  # 報告書 130 で足した分の細かい決まり
    if later:
        parts = _solid(parts & box)
    tint = _tint(n, e, box, parts)
    core = np.abs(tint).max(2) > 22
    core = np.array(Image.fromarray((core * 255).astype(np.uint8)).filter(ImageFilter.MinFilter(3)).filter(ImageFilter.MaxFilter(3))) > 0
    if look.startswith("sanpodori"):
        # くちばしは、変わったなら丸ごと入れ替える（もとのふちを残さない）
        bill = np.zeros_like(box)
        for a in (n, e):
            bill |= (a[..., 0] > 190) & (a[..., 1] > 115) & (a[..., 1] < 192) & (a[..., 2] < 112)
        l, r, y, _, _ = FACES[look]
        bill[:, : (l + r) // 2 - 32] = bill[:, (l + r) // 2 + 32 :] = False
        if later:
            # ほおは、もとのまま（位置のわずかなずれで、ふちが欠けるのを防ぐ）
            side = np.ones_like(box)
            side[:, (l + r) // 2 - 32 : (l + r) // 2 + 32] = False
            side[: y + 8] = False  # まゆ・まぶたは別
            for a in (n, e):
                core &= ~(_grow((a[..., 0] > 225) & (a[..., 0] - a[..., 1] > 28) & (a[..., 2] > 112), 4) & side)
            # くちばしがほぼ同じなら、触らない（下のふちに、あとを残さない）
            if (core & bill).sum() <= BILL_SAME:
                core &= ~_grow(bill, 2)
                parts &= ~_grow(bill, 2)
            else:
                core |= _solid(bill & box)
        elif (core & bill).sum() > 150:
            core |= bill
    else:
        core[:] = False  # 線のほかに変わる部品はない（帽子の影のふちのずれを拾わない）
    core = (core | parts) & box & ~_grow(outline, 1)
    if expression == "delighted" and look in WATTLE:
        wide, low, top = WATTLE[look]
        yy, xx = np.mgrid[:h, :w]
        core &= (yy <= top) | (np.abs(xx - (FACES[look][0] + FACES[look][1]) / 2) <= wide - (yy - top)) & (yy <= low)
    if not parts.any():
        raise ValueError("目・口が見つからない")
    mask = _grow(core, 3) & box & ~_grow(outline, 1) & (n[..., 3] == 255) & (e[..., 3] == 255)
    soft = np.array(Image.fromarray((mask * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1))).astype(float) / 255
    soft = (soft * _grow(mask, 1) * box * ~outline * (n[..., 3] == 255))[..., None]
    out = n.copy()
    out[..., :3] = n[..., :3] * (1 - soft) + np.clip(e[..., :3] + _shift(n, e, mask, box, outline), 0, 255) * soft
    out = np.clip(out.round(), 0, 255).astype(np.uint8)
    return Image.fromarray(out)


def _shift(n, e, hole, box, outline):
    """肌の色のちがい（normal − 届いた絵）。部品の外の肌で測って、なめらかに広げる"""
    d = n[..., :3] - e[..., :3]
    ok = _grow(box, 10) & ~hole & ~_grow(outline, 3) & (n[..., 3] == 255) & (e[..., 3] == 255) & (np.abs(d).max(2) < 30)
    k = ok.astype(float)
    weight = _blur(_blur(k, 12), 12)
    return np.stack([_blur(_blur(d[..., c] * k, 12), 12) / np.maximum(weight, 1e-3) for c in range(3)], 2) * (weight > 1e-3)[..., None]


def _tint(n, e, box, parts):
    return e[..., :3] + _shift(n, e, _grow(parts, 4), box, np.zeros_like(parts)) - n[..., :3]
