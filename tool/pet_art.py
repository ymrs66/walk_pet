"""正式キャラクター素材の取り込み（Phase 5。報告書 113）。

  python tool/pet_art.py prep   <原画> <出力>         原画（大きい PNG）を 512×512 にそろえる（ノイズを消し、位置を normal に合わせる）
  python tool/pet_art.py check  <フォルダ>            調べるだけ（何も書きかえない）
  python tool/pet_art.py import <フォルダ>            調べて、問題のない画像を WebP にして取り込む
  python tool/pet_art.py import <フォルダ> --replace  取り込みずみの画像も、新しい物に入れ替える
  python tool/pet_art.py status [--csv 一覧.csv]      そろい具合・足りない素材・容量・まちがい
  python tool/pet_art.py sheet  <出力.png> [種族ID]   64・128・200 px で並べた比較画像
  python tool/pet_art.py remove <ファイル名>          取り込んだ画像を外す（仮素材にもどる）
  python tool/pet_art.py faces                        取り込みずみの絵から、顔をかえた絵（座る＋笑顔など）を作り直す
  python tool/pet_art.py dream  <フォルダ>            ゆめのすがた（fairy__normal.png など）を、位置と顔をそろえて取り込む（--write で書く）
  python tool/pet_art.py home   <フォルダ>            ホームの背景（<種族ID>_home.png）を WebP にして取り込む
  python tool/pet_art.py items  <フォルダ>            思い出の品（treasure__fairy__moon_flower.png など）を調べる（--write で取り込む）

- 取り込み先は assets/pets_final/・assets/home_final/・assets/items_final/（.gitignore。リポジトリは公開なので、Git に入れない）
- もとの画像（フォルダの中）は、読むだけで変えない
- 素材を変えたあとは python tool/art_pack.py lock（正しい素材の一覧）も更新する（報告書 117）
- まばたき（blink）は、取り込むときに「取り込みずみの normal ＋ 閉じた目だけ」に作り直す（目のほかは 1 画素も変わらない）
- 歩き（walk・walk2）は、prep で上半身を walk にそろえ、脚だけが動くようにする
- 顔をかえた絵（あくび・歩く笑顔・座る笑顔など）は描かずに、import の最後に合成する（tool/pet_face.py。報告書 127）
- アプリは、すがた（段階・分岐）ごとに normal が届いたら、仮素材から正式素材に切り替える
必要な物：Python 3.10 以上と Pillow・numpy
"""

import argparse
import csv
import hashlib
import io
import json
import re
import subprocess
import sys
from collections import Counter, defaultdict
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pet_dream  # noqa: E402
import pet_face  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
FINAL = ROOT / "assets/pets_final"
REL = "assets/pets_final/"
HOME = ROOT / "assets/home_final"
ITEMS = ROOT / "assets/items_final"
ITEM_SIZE, ITEM_FIT, ITEM_SOURCE = 384, 0.8, 1024  # 絵の大きさ・物の大きさ（まわりを 10% ずつ空ける）・原画の最低の大きさ
HOME_QUALITY, HOME_MAX_W, HOME_GROUND = 82, 1536, 0.68
CANVAS = 512
# lib/domain/pets/asset_check.dart の AssetRules と同じ
FOOT, MAX_W, MAX_H, FOOT_TOL, SIZE_TOL, ALPHA_MIN = 0.12, 0.86, 0.80, 0.03, 0.02, 24
QUALITY = 90
EXPRESSIONS = "normal smile happy delighted eat sleep sleepy angry sulky troubled shy hungry satisfied surprised".split()
MOTION = ["walk", "walk2", "sit"]  # 体の形が変わる絵（Phase 6-6d。報告書 124）。足もとを 1 枚ずつ normal にそろえる
MADE = "yawn walkhappy walk2happy walkblink walk2blink sithappy sitblink sityawn walksleepy walk2sleepy sitsleepy walktroubled walk2troubled sittroubled troubledblink sittroubledblink walksmile walk2smile sitsmile walksulky walk2sulky sitsulky walkangry walk2angry sitangry sitdelighted sulkyblink sitsulkyblink".split()  # 取り込みのときに合成する（描かない）
OPTIONAL = ["blink", *MOTION, *MADE]
FORMS = ["fairy", "werewolf", "dwarf"]  # ゆめのすがた
FIRST = ["sanpodori", "ashipo", "arukinoko"]  # 公開までに正式素材にする種族
STAGES = ["egg", "baby", "child", "adult", "light"]
TIERS = {"S": "最初の 36 枚", "A": "公開までの目標（S と合わせて 75 枚）", "B": "あると良い", "C": "公開後でよい"}


@dataclass(frozen=True)
class Spec:
    """作る画像 1 枚"""

    stem: str
    look: str
    expression: str
    fields: tuple
    tier: str
    label: str


def species():
    """lib/domain/pets/species.dart から：(ID, 名前, [(分岐ID, 名前)])"""
    src = (ROOT / "lib/domain/pets/species.dart").read_text(encoding="utf-8")
    out = []
    for block in re.split(r"SpeciesDef\(\s*\n", src)[1:]:
        sid, name = re.search(r"\bid: '(\w+)'", block), re.search(r"\bname: '([^']+)'", block)
        branches = re.findall(r"BranchDef\(\s*'(\w+)',\s*'([^']+)'", block)
        if sid and name and branches:
            out.append((sid[1], name[1], branches))
    return out


def tier(sid, stage, x):
    if sid not in FIRST:
        return "C"
    if stage == "egg":
        return "A" if x == "normal" else "C"
    if stage == "light" or x in OPTIONAL:
        return "C"
    return "S" if x in ("normal", "happy", "sleep") else "A" if x in ("eat", "hungry", "troubled") else "B"


def specs():
    out = {}
    names = {"egg": "たまご", "baby": "ベビー", "child": "こども", "light": "ひかり"}

    def add(s):
        out[s.stem] = s

    for sid, name, branches in species():
        looks = [("egg", "base", "たまご"), ("baby", "base", "ベビー"), ("child", "base", "こども")]
        looks += [("adult", b, n) for b, n in branches] + [("light", b, f"{names['light']}（{n}）") for b, n in branches]
        for stage, b, n in looks:
            for x in EXPRESSIONS + OPTIONAL:
                add(Spec(f"{sid}__{stage}__{b}__{x}", f"{sid}/{stage}/{b}", x,
                         (("species", sid), ("stage", stage), ("branch", b)), tier(sid, stage, x), f"{name} {n}"))
    for f in FORMS:
        for x in EXPRESSIONS + OPTIONAL:
            add(Spec(f"{f}__{x}", f, x, (("form", f),), "C", f"ゆめのすがた {f}"))
    return out


def sha(data):
    return hashlib.sha256(data).hexdigest()


@dataclass
class Look:
    """画像を調べた結果"""

    image: Image.Image
    errors: list
    warnings: list
    box: tuple | None = None  # 描かれている範囲（0〜1。左・上・右・下）
    pixels: str = ""
    size: str = ""  # もとの大きさ


def inspect(data):
    """決まりに合うか。errors があれば取り込まない。warnings は人が見て決める"""
    try:
        im = Image.open(io.BytesIO(data))
        im.load()
    except Exception as e:
        return Look(None, [f"画像として読めない（{e}）"], [])
    errors, warnings = [], []
    if getattr(im, "n_frames", 1) > 1:
        errors.append("動く画像は使えない（1 枚絵にする）")
    size = f"{im.width}×{im.height}"
    has_alpha = "A" in im.getbands() or "transparency" in im.info
    im = im.convert("RGBA")
    if im.width != im.height:
        errors.append(f"大きさが {im.width}×{im.height}（正方形の 512×512 にする）")
    elif im.width < CANVAS:
        errors.append(f"大きさが {im.width}×{im.height}（512 より小さい画像は、広げるとぼやける）")
    elif im.width > CANVAS:
        im = im.resize((CANVAS, CANVAS), Image.LANCZOS)
    a = np.array(im)[..., 3]
    if not has_alpha or any(a[y, x] > ALPHA_MIN for y in (0, -1) for x in (0, -1)):
        errors.append("背景が透明ではない")
    ys, xs = np.where(a > ALPHA_MIN)
    if not len(ys):
        return Look(im, errors + ["何も描かれていない"], warnings)
    h, w = a.shape
    box = (xs.min() / w, ys.min() / h, (xs.max() + 1) / w, (ys.max() + 1) / h)
    foot, bw, bh = 1 - box[3], box[2] - box[0], box[3] - box[1]
    if abs(foot - FOOT) > FOOT_TOL:
        warnings.append(f"足もとが下から {foot:.0%}（12% にそろえる）")
    if bw > MAX_W + SIZE_TOL:
        warnings.append(f"幅が {bw:.0%}（86% まで）")
    if bh > MAX_H + SIZE_TOL:
        warnings.append(f"高さが {bh:.0%}（80% まで）")
    if min(box[0], box[1], 1 - box[2], foot) <= 0:
        warnings.append("絵が画像の端に届いている（切れていないか確かめる）")
    # 見えない所の色は比べない
    px = np.array(im)
    px[px[..., 3] == 0] = 0
    return Look(im, errors, warnings, box, sha(px.tobytes()), size)


def drift(box, base, sit=False):
    """同じすがたの normal とくらべた、位置・大きさのずれ（表情が変わったときに跳ねて見える）"""
    out = []
    if abs(box[3] - base[3]) > 0.015:
        out.append(f"足もとが normal と {abs(box[3] - base[3]) * CANVAS:.0f}px ちがう")
    if abs((box[0] + box[2]) - (base[0] + base[2])) / 2 > 0.04:
        out.append(f"左右の中心が normal と {abs((box[0] + box[2]) - (base[0] + base[2])) / 2 * CANVAS:.0f}px ちがう")
    if not sit and abs((box[3] - box[1]) - (base[3] - base[1])) > 0.10:
        out.append(f"高さが normal と {abs((box[3] - box[1]) - (base[3] - base[1])):.0%} ちがう")
    return out


def load():
    p = FINAL / "manifest.json"
    return json.loads(p.read_text(encoding="utf-8")) if p.exists() else {"version": 1, "canvas": CANVAS, "foot": FOOT, "images": []}


def save(m):
    m["images"].sort(key=lambda e: e["file"])
    tmp = FINAL / "manifest.json.tmp"
    tmp.write_text(json.dumps(m, ensure_ascii=False, indent=1) + "\n", encoding="utf-8", newline="\n")
    tmp.replace(FINAL / "manifest.json")


def prototypes():
    m = json.loads((ROOT / "assets/pets/manifest.json").read_text(encoding="utf-8"))
    return {Path(e["file"]).stem: e for e in m["images"]}


def scan(folder):
    """フォルダの画像を調べる：[(パス, Spec か None, Look, もとのバイト)]"""
    known = specs()
    rows = []
    for p in sorted(folder.rglob("*")):
        if not p.is_file() or p.name.startswith("."):
            continue
        if p.suffix.lower() not in (".png", ".webp"):
            print(f"  ―     {p.name}：PNG・WebP ではないので使わない")
            continue
        data = p.read_bytes()
        look = inspect(data)
        s = known.get(p.stem)
        if s is None:
            near = known.get(p.stem.lower().strip())
            look.errors.insert(0, f"名前が決まりとちがう（{'正しくは ' + near.stem if near else '種族ID__形態ID__分岐ID__表情ID にする'}）")
        rows.append((p, s, look, data))
    names = Counter(s.stem for _, s, _, _ in rows if s)
    same = defaultdict(list)
    for p, _, look, _ in rows:
        if look.pixels:
            same[look.pixels].append(p.name)
    for p, s, look, _ in rows:
        if s and names[s.stem] > 1:
            look.errors.append("同じ名前の画像が 2 つ以上ある")
        twins = [n for n in same.get(look.pixels, []) if n != p.name]
        if twins:
            look.warnings.append(f"{'・'.join(twins)} とまったく同じ絵")
    return rows


def clean(im):
    """原画のノイズを消す。色は見ない（白い羽・クリーム色を消さないため）。
    - 体（不透明度 128 以上）から 4px より離れた、薄い点・もやを消す
    - ほぼ不透明（248 以上）は、完全な不透明にする（体がうっすら透けないように）
    返り値：(画像, 消した画素の数)"""
    a = np.array(im.convert("RGBA"))
    alpha = a[..., 3]
    body = Image.fromarray(((alpha >= 128) * 255).astype(np.uint8))
    near = np.array(body.filter(ImageFilter.MaxFilter(9))) > 0
    drop = (alpha > 0) & ~near
    alpha[drop] = 0
    alpha[alpha >= 248] = 255
    a[..., 3] = alpha
    a[alpha == 0] = 0
    return Image.fromarray(a), int(drop.sum())


def bbox(im):
    a = np.array(im)[..., 3]
    ys, xs = np.where(a > ALPHA_MIN)
    return xs.min(), ys.min(), xs.max() + 1, ys.max() + 1


def solid_bottom(im):
    """足のいちばん下（ふちのぼかしは数えない）"""
    return int(np.where((np.array(im)[..., 3] >= 128).any(axis=1))[0].max()) + 1


def eyes_closed(normal, blink):
    """normal に、blink の閉じた目だけを重ねる。目のほかは normal と 1 画素も変わらない。
    返り値：(画像, 変えた所のマスク)。目が見つからなければ ValueError"""
    n, b = (np.array(im.convert("RGBA")) for im in (normal, blink))
    inside = np.array(Image.fromarray(((n[..., 3] == 255) & (b[..., 3] >= 248)).astype(np.uint8) * 255).filter(ImageFilter.MinFilter(9))) > 0
    diff = (np.abs(n[..., :3].astype(int) - b[..., :3].astype(int)).max(2) > 60) & inside
    # 細い線のずれ（輪郭・くちばし）は捨てて、目のかたまりだけを残す
    core = Image.fromarray(diff.astype(np.uint8) * 255).filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(5))
    if not np.array(core).any():
        raise ValueError("閉じた目が見つからない（normal と同じ目になっている）")
    # 開いた目と閉じた目の、重なって暗い所（差が出ない）も入れる。残すと、目の下にふちが見える
    dark = np.minimum(n[..., :3].max(2), b[..., :3].max(2)) < 215
    core = Image.fromarray(((np.array(core) > 0) | (dark & (np.array(core.filter(ImageFilter.MaxFilter(25))) > 0))).astype(np.uint8) * 255)
    wide = core.filter(ImageFilter.MaxFilter(11))
    area = np.array(wide.filter(ImageFilter.GaussianBlur(1.6))).astype(float) / 255 * inside
    # まわりの肌の色の差を消してから重ねる（目のまわりに四角いあとが出ない）
    ring = (np.array(wide.filter(ImageFilter.MaxFilter(7))) > 0) & (np.array(wide) == 0) & inside
    tone = np.median(n[ring][:, :3].astype(int) - b[ring][:, :3].astype(int), axis=0)
    rgb = n[..., :3] * (1 - area[..., None]) + np.clip(b[..., :3] + tone, 0, 255) * area[..., None]
    out = n.copy()
    mask = area > 0
    out[mask, :3] = np.round(rgb[mask]).astype(np.uint8)
    return Image.fromarray(out), mask


def pair_steps(walk, walk2, ground):
    """歩きの 2 枚：上半身を walk にそろえ、足のいちばん下を [ground] にそろえる（脚の所だけで合わせる）"""
    a, b = (np.array(im).astype(float) for im in (walk, walk2))
    flat = [x[..., :3] * x[..., 3:] / 255 for x in (a, b)]
    differ = (np.abs(flat[0] - flat[1]).max(2) > 40).sum(1) > a.shape[1] * 0.02
    rows = np.where(differ)[0]
    box = bbox(walk)
    if not len(rows) or rows[0] < box[1] + (box[3] - box[1]) * 0.6:
        sys.exit("walk と walk2 の上半身がちがう（脚だけがちがう 2 枚にする）")
    hip = int(rows[0])
    print(f"  歩き  上半身を walk にそろえた（{hip}px より上。つなぎ目 {hip - 40}〜{hip - 10}px）")
    t = np.clip((np.arange(a.shape[0]) - (hip - 40)) / 30, 0, 1)[:, None, None]
    # 透明度を掛けてから混ぜる（ふちに黒い線が出ない）
    pa, pb = (np.dstack([x[..., :3] * x[..., 3:] / 255, x[..., 3]]) for x in (a, b))
    mix = pa * (1 - t) + pb * t
    k = np.maximum(mix[..., 3:], 1e-6) / 255
    two = Image.fromarray(np.clip(np.round(np.dstack([mix[..., :3] / k, mix[..., 3]])), 0, 255).astype(np.uint8))

    def legs(im):
        foot = solid_bottom(im)
        top = hip + round((foot - hip) * 0.35)  # 体の下のふちより下
        if abs(foot - ground) > (foot - top) * 0.06:
            sys.exit(f"歩きの足もとが {foot}px（{ground}px にそろえる。差が大きすぎる）")
        low = im.crop((0, top, im.width, foot)).convert("RGBa").resize((im.width, ground - top), Image.LANCZOS).convert("RGBA")
        out = Image.new("RGBA", im.size, (0, 0, 0, 0))
        out.paste(im.crop((0, 0, im.width, top)), (0, 0))
        out.paste(low, (0, top))
        print(f"  歩き  足もと {foot} → {ground}px")
        return out

    return legs(walk), legs(two)


def put(im, scale, at):
    """縮めて、512×512 の [at] に置く"""
    w = round(im.width * scale)
    small = im.convert("RGBa").resize((w, w), Image.LANCZOS).convert("RGBA")
    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    canvas.alpha_composite(small, at) if min(at) >= 0 else canvas.paste(small, at, small)
    return canvas


def prep(src, out, scale=None):
    """原画を 512×512 にそろえる。
    - 縮める割合は、種族で 1 つ（成長による大きさの差をそのまま残す）。
      決めかた：いちばん大きい normal が、高さ 80%・幅 86% に収まる割合
    - 位置は、同じすがたの normal に合わせる（足もと 61px・左右の中心）。
      表情の画像も同じだけ動かすので、表情を変えても体は動かない"""
    src, out = src.resolve(), out.resolve()
    if out.is_relative_to(ROOT):
        sys.exit("出力は、このプロジェクトの外にする")
    known = specs()
    items = {}
    for p in sorted(src.rglob("*.png")):
        s = known.get(p.stem)
        if s is None:
            print(f"  NG    {p.name}：名前が決まりとちがう")
            continue
        im, dropped = clean(Image.open(p))
        items[s.stem] = (s, im, dropped, p)
    normals = {s.look: im for s, im, _, _ in items.values() if s.expression == "normal"}
    for s, *_ in items.values():
        if s.look not in normals:
            sys.exit(f"{s.stem}：同じすがたの normal がない（位置を合わせられない）。normal も同じフォルダに入れる")
    if scale is None:
        scale = min(
            min(MAX_H * CANVAS / (b[3] - b[1]), MAX_W * CANVAS / (b[2] - b[0]))
            for b in (bbox(im) for im in normals.values())
        )
    print(f"縮める割合：{scale:.4f}（ほかの表情をあとで足すときも --scale {scale:.4f} にする）")
    foot = round(CANVAS * FOOT)
    place = {}
    for look, im in normals.items():
        b = bbox(im)
        place[look] = (round(CANVAS / 2 - (b[0] + b[2]) / 2 * scale), round(CANVAS - foot - b[3] * scale))
        app = FINAL / f"{next(k for k, v in items.items() if v[1] is im)}.webp"
        if app.exists():
            # 取り込みずみの normal があれば、それとぴったり重なる位置にする（端数の丸めで 1px ずれるのを防ぐ）
            x, y = place[look]
            now = np.array(Image.open(app).convert("RGBA"))[..., 3].astype(int)
            near = {(i, j): int(np.abs(np.array(put(im, scale, (x + i, y + j)))[..., 3].astype(int) - now).sum()) for i in range(-3, 4) for j in range(-3, 4)}
            i, j = min(near, key=near.get)
            place[look] = (x + i, y + j)
            print(f"  位置  {look}：アプリにある normal に合わせた（{i:+d}, {j:+d}）")
    for look, im in normals.items():
        pair = [next((k for k, v in items.items() if v[0].look == look and v[0].expression == x), None) for x in ("walk", "walk2")]
        if all(pair):
            done = pair_steps(*(items[k][1] for k in pair), solid_bottom(im))
            for k, x in zip(pair, done):
                items[k] = (items[k][0], x, *items[k][2:])
        elif any(pair):
            sys.exit(f"{look}：歩きは walk と walk2 の 2 枚がそろってから")
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    for stem, (s, im, dropped, p) in sorted(items.items()):
        if s.expression == "sit":
            # 座った絵：拡大・縮小せずに、normal と同じ地面まで下げる
            down = solid_bottom(normals[s.look]) - solid_bottom(im)
            print(f"  座り  {down}px 下げた")
            moved = Image.new("RGBA", im.size, (0, 0, 0, 0))
            moved.paste(im, (0, down))
            im = moved
        canvas, _ = clean(put(im, scale, place[s.look]))
        canvas.save(out / f"{stem}.png")
        b = bbox(canvas)
        rows.append((stem, p.name, im.size, dropped, b))
        print(f"  OK    {stem}：ノイズ {dropped}px を消した・足もと {CANVAS - b[3]}px・幅 {(b[2] - b[0]) / CANVAS:.0%}・高さ {(b[3] - b[1]) / CANVAS:.0%}")
    return rows


def encode(im, lossless=False):
    b = io.BytesIO()
    if lossless:
        im.save(b, "WEBP", lossless=True, exact=True, quality=100, method=6)
        return b.getvalue()
    im.save(b, "WEBP", quality=QUALITY, alpha_quality=100, method=6)
    return b.getvalue()


def stem_of(s, expression):
    """同じすがたの、ほかの表情の名前"""
    return s.stem[: -len(s.expression)] + expression


def take(folder, write, replace):
    if not folder.is_dir():
        sys.exit(f"フォルダがない：{folder}")
    folder = folder.resolve()
    if folder.is_relative_to(ROOT):
        sys.exit("もとの画像は、このプロジェクトの外に置く（公開リポジトリに入るのを防ぐため）")
    rows = scan(folder)
    m = load()
    have = {Path(e["file"]).stem: e for e in m["images"]}
    # ずれは、いっしょに届いた normal → 取り込みずみの normal の順でくらべる
    base = {s.look: look.box for _, s, look, _ in rows if s and s.expression == "normal" and look.box and not look.errors}
    for stem, e in have.items():
        s = specs().get(stem)
        if s and s.expression == "normal" and s.look not in base and (FINAL / f"{stem}.webp").exists():
            base[s.look] = inspect((FINAL / f"{stem}.webp").read_bytes()).box
    done = bad = skipped = 0
    fresh = {}  # いっしょに届いた normal（変換ずみ）
    rows.sort(key=lambda x: not (x[1] and x[1].expression == "normal"))
    for p, s, look, data in rows:
        if s and look.box and base.get(s.look) and s.expression != "normal":
            look.warnings += drift(look.box, base[s.look], s.expression == "sit")
        if look.errors:
            bad += 1
            print(f"  NG    {p.name}：{'、'.join(look.errors + look.warnings)}")
            continue
        if s.look in FORMS:
            bad += 1
            print(f"  NG    {p.name}：ゆめのすがたは dream で取り込む（表情ごとの体のずれを直すため）")
            continue
        if s.expression in MADE:
            bad += 1
            print(f"  NG    {p.name}：この絵は、取り込みのときに合成する（描いた絵は使わない）")
            continue
        old = have.get(s.stem)
        if old and old["source_sha256"] == sha(data):
            skipped += 1
            print(f"  同じ  {p.name}：取り込みずみ")
            continue
        if old and not replace:
            skipped += 1
            print(f"  注意  {p.name}：取り込みずみの画像と中身がちがう（入れ替えるなら --replace）")
            continue
        if s.expression == "blink":
            # アプリに入っている normal（変換ずみ）を土台にする。normal を入れ替えたら、blink も取り込みなおす
            n = fresh.get(s.look) or ((FINAL / f"{stem_of(s, 'normal')}.webp").read_bytes() if (FINAL / f"{stem_of(s, 'normal')}.webp").exists() else None)
            try:
                if n is None:
                    raise ValueError("同じすがたの normal がない")
                out = encode(eyes_closed(Image.open(io.BytesIO(n)), look.image)[0], lossless=True)
            except ValueError as e:
                bad += 1
                print(f"  NG    {p.name}：{e}")
                continue
        elif face_only(s):
            # 顔の部品だけを、アプリに入っている normal（変換ずみ）に移す。体・輪郭は normal と 1 画素も変わらない
            n = fresh.get(s.look) or ((FINAL / f"{stem_of(s, 'normal')}.webp").read_bytes() if (FINAL / f"{stem_of(s, 'normal')}.webp").exists() else None)
            try:
                if n is None:
                    raise ValueError("同じすがたの normal がない")
                art = pet_face.soften(s.look, look.image) if s.expression == "sleepy" else look.image
                out = encode(pet_face.transplant(s.look, Image.open(io.BytesIO(n)).convert("RGBA"), art, s.expression), lossless=True)
            except ValueError as e:
                bad += 1
                print(f"  NG    {p.name}：{e}")
                continue
        else:
            out = encode(look.image)
        if s.expression == "normal":
            fresh[s.look] = out
        done += 1
        print(f"  {'注意' if look.warnings else 'OK  '}  {p.name}（{look.size}）→ 512×512・{len(out) / 1024:.0f}KB{'：' + '、'.join(look.warnings) if look.warnings else ''}")
        if write:
            FINAL.mkdir(parents=True, exist_ok=True)
            (FINAL / f"{s.stem}.webp").write_bytes(out)
            have[s.stem] = {
                **dict(s.fields), "expression": s.expression, "file": f"{REL}{s.stem}.webp", "status": "final",
                "source": p.name, "source_sha256": sha(data), "sha256": sha(out), "size_bytes": len(out),
            }
    if write and done:
        m["images"] = list(have.values())
        save(m)
    if write:
        faces()
        have = {Path(e["file"]).stem: e for e in load()["images"]}
    print(f"\n{'取り込んだ' if write else '取り込める'} {done}　そのまま {skipped}　NG {bad}")
    looks = defaultdict(set)
    for stem in set(have) | {s.stem for _, s, look, _ in rows if s and not look.errors}:
        if stem in specs():
            looks[specs()[stem].look].add(specs()[stem].expression)
    for look, xs in sorted(looks.items()):
        if "normal" not in xs:
            print(f"  注意  {look}：normal がまだないので、アプリではまだ仮素材のまま（届いている：{' '.join(sorted(xs))}）")
    return 1 if bad else 0


def face_only(s):
    """顔だけをもらう絵か（眠い顔・困り顔・怒り顔・笑顔・不満顔。顔の場所を登録したすがただけ）"""
    return s.expression in pet_face.FACE_ONLY and s.look in pet_face.FACES


def faces():
    """取り込みずみの絵から、顔をかえた絵を作る。材料がそろった物だけ。材料が変わっていなければ何もしない。
    顔のほかが土台と 1 画素も変わらないように、可逆で保存する。返り値：作った枚数"""
    m = load()
    have = {Path(e["file"]).stem: e for e in m["images"]}
    done = 0
    for look, recipe in pet_face.RECIPES.items():
        sid, stage, branch = look.split("/")
        stem = f"{sid}__{stage}__{branch}__"
        for x in recipe.make:
            parts = {p: have.get(stem + p) for p in pet_face.needs(recipe, x)}
            if not all(parts.values()):
                if stem + x in have:  # 材料を外したら、できた絵も外す
                    del have[stem + x]
                    (FINAL / f"{stem}{x}.webp").unlink(missing_ok=True)
                    done += 1
                continue
            made = made_from(recipe, x, parts)
            old = have.get(stem + x)
            if old and old["source_sha256"] == made and (FINAL / f"{stem}{x}.webp").exists():
                continue
            arts = {p: Image.open(FINAL / f"{stem}{p}.webp").convert("RGBA") for p in parts}
            out = encode(pet_face.compose(recipe, arts, x), lossless=True)
            (FINAL / f"{stem}{x}.webp").write_bytes(out)
            have[stem + x] = {
                "species": sid, "stage": stage, "branch": branch, "expression": x, "file": f"{REL}{stem}{x}.webp", "status": "final",
                "source": "合成：" + "＋".join(parts), "source_sha256": made, "sha256": sha(out), "size_bytes": len(out),
            }
            done += 1
            print(f"  合成  {stem}{x}（{'＋'.join(parts)}）{len(out) / 1024:.0f}KB")
    if done:
        m["images"] = list(have.values())
        save(m)
    return done


def made_from(recipe, x, parts):
    """材料の絵・位置の数値・作り方のどれかが変わったら、別の値になる"""
    how = (Path(pet_face.__file__).read_text(encoding="utf-8"), recipe.make[x], [parts[p]["sha256"] for p in parts])
    return sha(repr(how).encode())


def problems():
    """取り込み先のまちがい（check_release.py からも使う）"""
    out, known, seen = [], specs(), {}
    listed = set()
    for e in load()["images"]:
        name = Path(e["file"]).name
        listed.add(name)
        p = FINAL / name
        if e["file"] != REL + name or Path(name).stem not in known:
            out.append(f"{name}：一覧の名前・場所がおかしい")
        elif not p.exists():
            out.append(f"{name}：一覧にあるのに、ファイルがない")
        else:
            data = p.read_bytes()
            if sha(data) != e["sha256"]:
                out.append(f"{name}：取り込んだときと中身がちがう（import でやり直す）")
            look = inspect(data)
            out += [f"{name}：{x}" for x in look.errors]
            if look.pixels in seen:
                out.append(f"{name}：{seen[look.pixels]} とまったく同じ絵")
            seen.setdefault(look.pixels, name)
        if e.get("status") != "final":
            out.append(f"{name}：status が final ではない")
        s = known.get(Path(name).stem)
        if s and s.expression == "blink" and p.exists() and (FINAL / f"{stem_of(s, 'normal')}.webp").exists():
            n, b = (np.array(Image.open(q).convert("RGBA")) for q in (FINAL / f"{stem_of(s, 'normal')}.webp", p))
            if n.shape != b.shape or (n[..., 3] != b[..., 3]).any() or (n != b).any(2).mean() > 0.03:
                out.append(f"{name}：目のほかが normal とちがう（blink を import しなおす）")
        if s and face_only(s) and p.exists() and (FINAL / f"{stem_of(s, 'normal')}.webp").exists():
            n, b = (np.array(Image.open(q).convert("RGBA")) for q in (FINAL / f"{stem_of(s, 'normal')}.webp", p))
            x0, y0, x1, y1 = pet_face.face_box(s.look, s.expression)
            differ = (n != b).any(2)
            differ[y0:y1, x0:x1] = False
            if differ.any() or (n[..., 3] != b[..., 3]).any():
                out.append(f"{name}：顔のほかが normal とちがう（{s.expression} を import --replace でやり直す）")
        if s and s.look in FORMS:
            if p.exists():
                out += [f"{name}：{x}" for x in dream_problems(s, p)]
        elif s and s.expression in MADE and p.exists():
            out += [f"{name}：{x}" for x in face_problems(s, e)]
        if s and s.expression in ("walk", "walk2"):
            pair = stem_of(s, "walk2" if s.expression == "walk" else "walk")
            if not (FINAL / f"{pair}.webp").exists():
                out.append(f"{name}：歩きの 2 枚がそろっていない（{pair} がない）")
    if FINAL.exists():
        for p in sorted(FINAL.iterdir()):
            if p.name not in listed | {".gitkeep", "manifest.json"}:
                out.append(f"{p.name}：一覧にない（アプリに入ってしまう。import で取り込むか消す）")
    r = subprocess.run(["git", "ls-files", REL], cwd=ROOT, capture_output=True, text=True, encoding="utf-8")
    out += [f"{f}：Git に登録されている（公開される。git rm --cached で外す）" for f in r.stdout.split() if not f.endswith(".gitkeep")]
    return out


def calm(im):
    """色を 4 きざみに丸める（差は 2 以内で、目では分からない）。可逆のまま、大きさが約 4 割へる。
    どの絵も同じ丸め方なので、顔のほかが 1 画素も変わらないことは、そのまま"""
    a = np.array(im)
    a[..., :3] = np.minimum((a[..., :3].astype(int) + 2) // 4 * 4, 255)
    a[a[..., 3] == 0] = 0
    return Image.fromarray(a)


def dream_form(folder, form):
    """1 人分を、調べて・そろえて・縮めて・圧縮する。返り値：(問題, {表情: WebP}, {表情: (もとの名前, SHA)}, 説明)"""
    arts, src, ng = {}, {}, []
    for p in sorted(folder.glob(f"{form}__*.png")):
        x = p.stem.split("__")[1]
        data = p.read_bytes()
        look = inspect(data)
        if x not in ["normal", *pet_dream.FACES, *pet_dream.POSES]:
            look.errors.append("使わない名前")
        if look.image is not None and Image.open(io.BytesIO(data)).width < pet_dream.WORK:
            look.errors.append(f"{pet_dream.WORK} より小さい")
        if look.errors:
            ng.append(f"{p.name}：{'、'.join(look.errors)}")
            continue
        im = Image.open(io.BytesIO(data)).convert("RGBa").resize((pet_dream.WORK,) * 2, Image.LANCZOS).convert("RGBA")
        arts[x], src[x] = clean(im)[0], (p.name, sha(data))
    if not arts and not ng:
        return [], {}, {}, ""
    if "normal" not in arts:
        ng.append(f"{form}：normal がない")
    if ng:
        return ng, {}, {}, ""
    try:
        done = pet_dream.build(form, arts)
    except ValueError as e:
        return [f"{form}：{e}"], {}, {}, ""
    b = bbox(done["normal"])
    scale = min(MAX_H * CANVAS / (b[3] - b[1]), MAX_W * CANVAS / (b[2] - b[0]))
    at = (round(CANVAS / 2 - (b[0] + b[2]) / 2 * scale), round(CANVAS - round(CANVAS * FOOT) - b[3] * scale))
    with ThreadPoolExecutor(4) as pool:  # 可逆の圧縮は遅いので、4 枚ずつ
        packed = dict(zip(done, pool.map(lambda im: encode(calm(put(im, scale, at)), lossless=True), done.values())))
    kb = sum(map(len, packed.values())) / 1024
    return [], packed, src, f"届いた絵 {len(arts)}・合成 {len(done) - len(arts)}・{kb:.0f}KB（縮める割合 {scale:.4f}・位置 {at}）"


def dream(folder, write):
    """ゆめのすがたを取り込む。原画（1024 以上の正方形）→ 位置・顔をそろえる（pet_dream）→ 512×512 の可逆 WebP。
    1 枚でも決まりに合わなければ、何も書かない"""
    folder = folder.resolve()
    if not folder.is_dir():
        sys.exit(f"フォルダがない：{folder}")
    if folder.is_relative_to(ROOT):
        sys.exit("もとの画像は、このプロジェクトの外に置く（公開リポジトリに入るのを防ぐため）")
    known, m = specs(), load()
    how = sha((Path(pet_dream.__file__).read_text(encoding="utf-8")).encode())
    bad, files = 0, {}
    with ProcessPoolExecutor(3) as pool:  # 3 人は、たがいに関係がないので同時に
        results = list(pool.map(dream_form, [folder] * len(FORMS), FORMS))
    for form, (ng, packed, src, note) in zip(FORMS, results):
        if ng:
            bad += len(ng)
            print("\n".join(f"  NG    {x}" for x in ng))
            continue
        if not packed:
            continue
        kept = [e for e in m["images"] if e.get("form") != form]
        for x, out in packed.items():
            stem = f"{form}__{x}"
            made = x not in src
            kept.append({
                **dict(known[stem].fields), "expression": x, "file": f"{REL}{stem}.webp", "status": "final",
                "source": "合成：" + pet_dream.parts_of(x) if made else src[x][0],
                "source_sha256": sha(repr((how, sorted(src.values()))).encode()) if made else src[x][1],
                "sha256": sha(out), "size_bytes": len(out),
            })
            files[f"{stem}.webp"] = out
        for e in m["images"]:  # 前に取り込んで、もう作らない絵（None）
            if e.get("form") == form:
                files.setdefault(Path(e["file"]).name, None)
        m["images"] = kept
        print(f"  OK    {form}：{note}")
    if write and not bad:  # 全部そろってから書く（途中で止めて、一覧と食いちがわないように）
        FINAL.mkdir(parents=True, exist_ok=True)
        for name, out in files.items():
            if out is None:
                (FINAL / name).unlink(missing_ok=True)
            else:
                (FINAL / name).write_bytes(out)
        save(m)
    return 1 if bad else 0


def dream_problems(s, p):
    """表情の絵は、顔のほかが、もとの絵（ふつう・歩き・座り）と 1 画素も変わらないか"""
    base = pet_dream.base_of(s.expression)
    q = FINAL / f"{s.look}__{base}.webp"
    if base == s.expression:
        return []
    if not q.exists():
        return [f"もとの絵（{base}）がない"]
    a, b = (np.array(Image.open(x).convert("RGBA")) for x in (q, p))
    differ = (a != b).any(2)
    if (a[..., 3] != b[..., 3]).any() or differ.mean() > 0.09:
        return [f"顔のほかが {base} とちがう（dream でやり直す）"]
    return []


def face_problems(s, e):
    recipe = pet_face.RECIPES.get(s.look)
    if recipe is None or s.expression not in recipe.make:
        return ["合成の決まりがない"]
    have = {Path(i["file"]).stem: i for i in load()["images"]}
    parts = {p: have.get(stem_of(s, p)) for p in pet_face.needs(recipe, s.expression)}
    if not all(parts.values()):
        return ["合成のもとの絵がない（faces で作り直す）"]
    if e["source_sha256"] != made_from(recipe, s.expression, parts):
        return ["もとの絵が変わっている（faces で作り直す）"]
    base = recipe.make[s.expression][0]
    if not (FINAL / f"{stem_of(s, base)}.webp").exists():
        return []
    a, b = (np.array(Image.open(FINAL / f"{stem_of(s, x)}.webp").convert("RGBA")) for x in (base, s.expression))
    x0, y0, x1, y1 = pet_face.area(recipe, base)
    differ = (a != b).any(2) & ((a[..., 3] > 0) | (b[..., 3] > 0))
    differ[y0:y1, x0:x1] = False
    return ["顔のほかが、もとの絵とちがう"] if differ.any() else []


def progress():
    """優先度ごとの (できた, 全部)"""
    final = {Path(e["file"]).stem for e in load()["images"]}
    need, done = Counter(), Counter()
    for s in specs().values():
        need[s.tier] += 1
        done[s.tier] += s.stem in final
    return done, need


def status(csv_path):
    known, proto = specs(), prototypes()
    final = {Path(e["file"]).stem: e for e in load()["images"]}
    done, need = progress()
    for t, label in TIERS.items():
        print(f"  {t}  {done[t]:>3} / {need[t]:<3} {label}")
    missing = defaultdict(list)
    for s in known.values():
        if s.stem not in final and s.tier in "SA":
            missing[(s.tier, s.label, s.look)].append(s.expression)
    print("\n足りない素材（S・A）")
    for (t, label, look), xs in sorted(missing.items(), key=lambda kv: kv[0][0] != "S"):
        print(f"  {t}  {label}（{look.replace('/', '__')}）：{' '.join(xs)}")
    if not missing:
        print("  なし")
    looks = {known[s].look for s in final if s in known and known[s].expression == "normal"}
    waiting = sorted(s for s in final if s in known and known[s].look not in looks)
    if waiting:
        print(f"\nnormal 待ちで、まだ使われていない：{' '.join(waiting)}")
    f_size = sum((FINAL / Path(e["file"]).name).stat().st_size for e in final.values() if (FINAL / Path(e["file"]).name).exists())
    p_size = sum((ROOT / e["file"]).stat().st_size for e in proto.values())
    unused = sum((ROOT / e["file"]).stat().st_size for k, e in proto.items() if k in known and known[k].look in looks)
    print(f"\n容量：正式 {len(final)} 枚 {f_size / 1024:.0f}KB（平均 {f_size / 1024 / max(1, len(final)):.0f}KB）　仮 {len(proto)} 枚 {p_size / 1024:.0f}KB（うち正式に替わって使わない分 {unused / 1024:.0f}KB）")
    bad = problems()
    for x in bad:
        print(f"  NG    {x}")
    print(f"まちがい：{len(bad) or 'なし'}")
    if csv_path:
        with open(csv_path, "w", encoding="utf-8-sig", newline="") as h:
            w = csv.writer(h)
            w.writerow(["優先度", "名前", "表情ID", "ファイル名", "状態", "KB"])
            for s in sorted(known.values(), key=lambda s: ("SABC".index(s.tier), FIRST.index(s.look.split("/")[0]) if s.look.split("/")[0] in FIRST else 9)):
                e = final.get(s.stem)
                w.writerow([s.tier, s.label, s.expression, f"{s.stem}.png", "正式" if e else "仮" if s.stem in proto else "なし", round(e["size_bytes"] / 1024) if e else ""])
        print(f"一覧を書いた：{csv_path}")
    return 1 if bad else 0


def sheet(out, only):
    """すがたごとに、表情を 64・128・200 px で並べる（左：明るい背景、右：夜の背景）"""
    proto, final = prototypes(), {Path(e["file"]).stem: e for e in load()["images"]}
    # normal が正式になったすがたは、アプリと同じく仮素材を使わない
    ready = {specs()[s].look for s in final if s in specs() and specs()[s].expression == "normal"}
    looks = defaultdict(list)
    for s in specs().values():
        if only and not s.look.startswith(only):
            continue
        e = final.get(s.stem) or (None if s.look in ready else proto.get(s.stem))
        if e:
            looks[s.look].append((s.expression, s.stem in final, Image.open(ROOT / e["file"]).convert("RGBA")))
    if not looks:
        sys.exit("並べる画像がない")
    cell, line = 64 + 128 + 200 + 24, 224
    cols = max(len(v) for v in looks.values())
    im = Image.new("RGB", (cols * cell, len(looks) * (line * 2 + 16)), "white")
    d = ImageDraw.Draw(im)
    for r, (look, items) in enumerate(looks.items()):
        for dark in (0, 1):
            y = r * (line * 2 + 16) + dark * line
            d.rectangle((0, y, im.width, y + line - 2), fill="#2B3158" if dark else "#F4F8EE")
            for c, (x, ok, art) in enumerate(items):
                left = c * cell + 6
                d.text((left, y + 4), f"{look}  {x}  {'FINAL' if ok else 'prototype'}", fill="white" if dark else "black")
                for size in (64, 128, 200):
                    small = art.resize((size, size), Image.LANCZOS)
                    im.paste(small, (left, y + line - 4 - size), small)
                    left += size + 4
    im.save(out)
    print(f"書いた：{out}（{im.width}×{im.height}）")
    return 0


def remove(name):
    stem, m = Path(name).stem, load()
    keep = [e for e in m["images"] if Path(e["file"]).stem != stem]
    if len(keep) == len(m["images"]):
        sys.exit(f"取り込まれていない：{stem}")
    m["images"] = keep
    save(m)
    (FINAL / f"{stem}.webp").unlink(missing_ok=True)
    print(f"外した：{stem}（もとの画像は、そのまま残っている）")
    return 0


def home_load():
    p = HOME / "manifest.json"
    return json.loads(p.read_text(encoding="utf-8")) if p.exists() else {"version": 1, "scenes": []}


def edge(a, rows):
    """端の数行の平均の色（背景の上下を、この色でつなぐ）"""
    c = a[rows].reshape(-1, 3).mean(axis=0)
    return "#%02X%02X%02X" % tuple(int(round(v)) for v in c)


def home(folder, write=True):
    """ホームの背景を取り込む。<種族ID>_home.png → assets/home_final/<種族ID>.webp（横長のまま。縦横比を変えない）"""
    if not folder.is_dir():
        sys.exit(f"フォルダがない：{folder}")
    folder = folder.resolve()
    if folder.is_relative_to(ROOT):
        sys.exit("原画はリポジトリの外に置く（公開リポジトリに入れないため）")
    known = {s[0] for s in species()}
    m = home_load()
    keep = {e["species"]: e for e in m["scenes"]}
    done = 0
    for p in sorted(folder.glob("*_home.png")):
        sid = p.name[: -len("_home.png")]
        if sid not in known:
            print(f"  NG    {p.name}：種族 {sid} がない")
            continue
        data = p.read_bytes()
        im = Image.open(io.BytesIO(data)).convert("RGB")
        w, h = im.size
        if w <= h:
            print(f"  NG    {p.name}：横長ではない（{w}×{h}）")
            continue
        if w > HOME_MAX_W:
            im = im.resize((HOME_MAX_W, round(h * HOME_MAX_W / w)), Image.LANCZOS)
        b = io.BytesIO()
        im.save(b, "WEBP", quality=HOME_QUALITY, method=6)
        out = b.getvalue()
        a = np.asarray(im, dtype=np.float32)
        e = {
            "species": sid,
            "file": f"{sid}.webp",
            "width": im.size[0],
            "height": im.size[1],
            "top": edge(a, slice(0, 6)),
            "bottom": edge(a, slice(-6, None)),
            "ground": keep.get(sid, {}).get("ground", HOME_GROUND),
            "source": p.name,
            "source_size": f"{w}x{h}",
            "source_bytes": len(data),
            "source_sha256": sha(data),
            "sha256": sha(out),
            "size_bytes": len(out),
        }
        print(f"  OK    {p.name}：{w}×{h} {len(data) // 1024}KB → {e['file']} {im.size[0]}×{im.size[1]} {len(out) // 1024}KB　上 {e['top']}・下 {e['bottom']}")
        if write:
            HOME.mkdir(exist_ok=True)
            (HOME / e["file"]).write_bytes(out)
            keep[sid] = e
            done += 1
    if write and done:
        m["scenes"] = sorted(keep.values(), key=lambda e: e["species"])
        tmp = HOME / "manifest.json.tmp"
        tmp.write_text(json.dumps(m, ensure_ascii=False, indent=1) + "\n", encoding="utf-8", newline="\n")
        tmp.replace(HOME / "manifest.json")
    print(f"取り込んだ {done}")
    return 0


def item_names():
    """アプリの一覧（lib/domain/collection/collection.dart）にある、思い出の品の画像の名前"""
    src = (ROOT / "lib/domain/collection/collection.dart").read_text(encoding="utf-8")
    out = []
    for kind, item, body in re.findall(r"CollectItem\.(treasure|keepsake)\(\s*'(\w+)',(.*?)\n    \)", src, re.S):
        form = re.search(r"\bform: '(\w+)'", body)
        out.append("__".join(x for x in (kind, form and form[1], item) if x))
    return out


def item_load():
    p = ITEMS / "manifest.json"
    return json.loads(p.read_text(encoding="utf-8")) if p.exists() else {"version": 1, "items": []}


def item_art(data):
    """原画 → (384×384 の絵, だめな点, 気になる点)。物を まん中・同じ大きさにそろえる"""
    try:
        im = Image.open(io.BytesIO(data))
        im.load()
    except Exception as e:
        return None, [f"画像として読めない（{e}）"], []
    has_alpha = "A" in im.getbands() or "transparency" in im.info
    im, dust = clean(im)
    a = np.array(im)[..., 3]
    errors, warnings = [], []
    if im.width != im.height or im.width < ITEM_SOURCE:
        errors.append(f"大きさが {im.width}×{im.height}（正方形の {ITEM_SOURCE}×{ITEM_SOURCE} 以上にする）")
    if not has_alpha or any(a[y, x] > ALPHA_MIN for y in (0, -1) for x in (0, -1)):
        errors.append("背景が透明ではない")
    if not (a > ALPHA_MIN).any():
        errors.append("何も描かれていない")
    if errors:
        return None, errors, warnings
    x0, y0, x1, y1 = bbox(im)
    if min(x0, y0) <= 0 or x1 >= im.width or y1 >= im.height:
        warnings.append("絵が画像の端に届いている（切れていないか確かめる）")
    if dust:
        warnings.append(f"離れた薄い点を消した（{dust} 画素）")
    k = ITEM_SIZE * ITEM_FIT / max(x1 - x0, y1 - y0)
    if k > 1:
        warnings.append("物が小さすぎる（広げるので、ぼやける）")
    part = im.crop((x0, y0, x1, y1))
    part = part.resize((max(1, round(part.width * k)), max(1, round(part.height * k))), Image.LANCZOS)
    out = Image.new("RGBA", (ITEM_SIZE, ITEM_SIZE))
    out.paste(part, ((ITEM_SIZE - part.width) // 2, (ITEM_SIZE - part.height) // 2))
    return out, errors, warnings


def items(folder, write=False):
    """思い出の品を調べて取り込む。だめな物が 1 つでもあれば、何も書かない"""
    if not folder.is_dir():
        sys.exit(f"フォルダがない：{folder}")
    folder = folder.resolve()
    if folder.is_relative_to(ROOT):
        sys.exit("原画はリポジトリの外に置く（公開リポジトリに入れないため）")
    known, m = item_names(), item_load()
    keep = {Path(e["file"]).stem: e for e in m["items"]}
    ng, new = 0, {}
    for p in sorted(folder.glob("*.png")):
        if p.stem not in known:
            print(f"  NG    {p.name}：一覧にない名前")
            ng += 1
            continue
        data = p.read_bytes()
        im, errors, warnings = item_art(data)
        for x in errors:
            print(f"  NG    {p.name}：{x}")
        for x in warnings:
            print(f"  注意  {p.name}：{x}")
        if errors:
            ng += 1
            continue
        out = encode(im)
        new[p.stem] = out, {
            "file": f"{p.stem}.webp",
            "source": p.name,
            "source_bytes": len(data),
            "source_sha256": sha(data),
            "sha256": sha(out),
            "size_bytes": len(out),
            "status": "final",
        }
        print(f"  OK    {p.name}：{len(data) // 1024}KB → {len(out) // 1024}KB")
    left = [n for n in known if n not in keep and n not in new]
    if left:
        print(f"まだない {len(left)}：{' '.join(left)}")
    if ng or not write:
        print(f"調べた {len(new) + ng}・NG {ng}（何も書いていない{'' if ng else '。--write で取り込む'}）")
        return 1 if ng else 0
    ITEMS.mkdir(parents=True, exist_ok=True)
    for stem, (out, e) in new.items():
        (ITEMS / e["file"]).write_bytes(out)
        keep[stem] = e
    if new:
        m["items"] = [keep[k] for k in sorted(keep)]
        tmp = ITEMS / "manifest.json.tmp"
        tmp.write_text(json.dumps(m, ensure_ascii=False, indent=1) + "\n", encoding="utf-8", newline="\n")
        tmp.replace(ITEMS / "manifest.json")
    print(f"取り込んだ {len(new)}（{len(keep)}/{len(known)} 枚）")
    return 0


def item_problems():
    """思い出の品のまちがい（check_release.py からも使う）。まだ届いていない分は、まちがいに数えない"""
    out, known, listed, seen = [], item_names(), set(), {}
    for e in item_load()["items"]:
        name = e["file"]
        listed.add(name)
        p = ITEMS / name
        if Path(name).stem not in known:
            out.append(f"{name}：アプリの一覧にない")
        if not p.exists():
            out.append(f"{name}：一覧にあるのに、ファイルがない")
            continue
        data = p.read_bytes()
        if sha(data) != e["sha256"]:
            out.append(f"{name}：取り込んだときと中身がちがう")
            continue
        if sha(data) in seen:
            out.append(f"{name}：{seen[sha(data)]} とまったく同じ絵")
        seen[sha(data)] = name
        im = Image.open(io.BytesIO(data))
        if im.size != (ITEM_SIZE, ITEM_SIZE) or im.mode != "RGBA":
            out.append(f"{name}：大きさ・透明がちがう（{im.size}・{im.mode}）")
    if ITEMS.exists():
        out += [f"{p.name}：一覧にない（アプリに入ってしまう）" for p in sorted(ITEMS.iterdir()) if p.name not in listed | {".gitkeep", "manifest.json", ".DS_Store"}]
    r = subprocess.run(["git", "ls-files", "assets/items_final"], cwd=ROOT, capture_output=True, text=True, encoding="utf-8")
    return out + [f"{f}：Git に登録されている（公開される）" for f in r.stdout.split() if not f.endswith(".gitkeep")]


def main(argv=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    for c in ("check", "import"):
        q = sub.add_parser(c)
        q.add_argument("folder", type=Path)
        q.add_argument("--replace", action="store_true")
    q = sub.add_parser("prep")
    q.add_argument("src", type=Path)
    q.add_argument("out", type=Path)
    q.add_argument("--scale", type=float)
    sub.add_parser("status").add_argument("--csv")
    q = sub.add_parser("sheet")
    q.add_argument("out")
    q.add_argument("species", nargs="?")
    sub.add_parser("remove").add_argument("name")
    sub.add_parser("faces")
    sub.add_parser("home").add_argument("folder", type=Path)
    q = sub.add_parser("dream")
    q.add_argument("folder", type=Path)
    q.add_argument("--write", action="store_true")
    q = sub.add_parser("items")
    q.add_argument("folder", type=Path)
    q.add_argument("--write", action="store_true")
    a = p.parse_args(argv)
    if a.cmd == "items":
        return items(a.folder, a.write)
    if a.cmd == "dream":
        return dream(a.folder, a.write)
    if a.cmd == "home":
        return home(a.folder)
    if a.cmd == "faces":
        print(f"合成した {faces()}")
        bad = problems()
        print("\n".join(f"  NG    {x}" for x in bad) or "まちがい：なし")
        return 1 if bad else 0
    if a.cmd == "prep":
        prep(a.src, a.out, a.scale)
        return 0
    if a.cmd in ("check", "import"):
        return take(a.folder, a.cmd == "import", a.replace)
    return {"status": lambda: status(a.csv), "sheet": lambda: sheet(a.out, a.species), "remove": lambda: remove(a.name)}[a.cmd]()


if __name__ == "__main__":
    sys.exit(main())
