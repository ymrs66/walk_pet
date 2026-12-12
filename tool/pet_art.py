"""正式キャラクター素材の取り込み（Phase 5。報告書 113）。

  python tool/pet_art.py check  <フォルダ>            調べるだけ（何も書きかえない）
  python tool/pet_art.py import <フォルダ>            調べて、問題のない画像を WebP にして取り込む
  python tool/pet_art.py import <フォルダ> --replace  取り込みずみの画像も、新しい物に入れ替える
  python tool/pet_art.py status [--csv 一覧.csv]      そろい具合・足りない素材・容量・まちがい
  python tool/pet_art.py sheet  <出力.png> [種族ID]   64・128・200 px で並べた比較画像
  python tool/pet_art.py remove <ファイル名>          取り込んだ画像を外す（仮素材にもどる）

- 取り込み先は assets/pets_final/（.gitignore。リポジトリは公開なので、Git に入れない）
- もとの画像（フォルダの中）は、読むだけで変えない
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
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
FINAL = ROOT / "assets/pets_final"
REL = "assets/pets_final/"
CANVAS = 512
# lib/domain/pets/asset_check.dart の AssetRules と同じ
FOOT, MAX_W, MAX_H, FOOT_TOL, SIZE_TOL, ALPHA_MIN = 0.12, 0.86, 0.80, 0.03, 0.02, 24
QUALITY = 90
EXPRESSIONS = "normal happy delighted eat sleep sleepy angry troubled shy hungry satisfied surprised".split()
OPTIONAL = ["blink"]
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


def drift(box, base):
    """同じすがたの normal とくらべた、位置・大きさのずれ（表情が変わったときに跳ねて見える）"""
    out = []
    if abs(box[3] - base[3]) > 0.015:
        out.append(f"足もとが normal と {abs(box[3] - base[3]) * CANVAS:.0f}px ちがう")
    if abs((box[0] + box[2]) - (base[0] + base[2])) / 2 > 0.04:
        out.append(f"左右の中心が normal と {abs((box[0] + box[2]) - (base[0] + base[2])) / 2 * CANVAS:.0f}px ちがう")
    if abs((box[3] - box[1]) - (base[3] - base[1])) > 0.10:
        out.append(f"高さが normal と {abs((box[3] - box[1]) - (base[3] - base[1])):.0%} ちがう")
    return out


def load():
    p = FINAL / "manifest.json"
    return json.loads(p.read_text(encoding="utf-8")) if p.exists() else {"version": 1, "canvas": CANVAS, "foot": FOOT, "images": []}


def save(m):
    m["images"].sort(key=lambda e: e["file"])
    tmp = FINAL / "manifest.json.tmp"
    tmp.write_text(json.dumps(m, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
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


def encode(im):
    b = io.BytesIO()
    im.save(b, "WEBP", quality=QUALITY, alpha_quality=100, method=6)
    return b.getvalue()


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
    for p, s, look, data in rows:
        if s and look.box and base.get(s.look) and s.expression != "normal":
            look.warnings += drift(look.box, base[s.look])
        if look.errors:
            bad += 1
            print(f"  NG    {p.name}：{'、'.join(look.errors + look.warnings)}")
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
        out = encode(look.image)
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
    print(f"\n{'取り込んだ' if write else '取り込める'} {done}　そのまま {skipped}　NG {bad}")
    looks = defaultdict(set)
    for stem in set(have) | {s.stem for _, s, look, _ in rows if s and not look.errors}:
        if stem in specs():
            looks[specs()[stem].look].add(specs()[stem].expression)
    for look, xs in sorted(looks.items()):
        if "normal" not in xs:
            print(f"  注意  {look}：normal がまだないので、アプリではまだ仮素材のまま（届いている：{' '.join(sorted(xs))}）")
    return 1 if bad else 0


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
    if FINAL.exists():
        for p in sorted(FINAL.iterdir()):
            if p.name not in listed | {".gitkeep", "manifest.json"}:
                out.append(f"{p.name}：一覧にない（アプリに入ってしまう。import で取り込むか消す）")
    r = subprocess.run(["git", "ls-files", REL], cwd=ROOT, capture_output=True, text=True, encoding="utf-8")
    out += [f"{f}：Git に登録されている（公開される。git rm --cached で外す）" for f in r.stdout.split() if not f.endswith(".gitkeep")]
    return out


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
    looks = defaultdict(list)
    for s in specs().values():
        if only and not s.look.startswith(only):
            continue
        e = final.get(s.stem) or proto.get(s.stem)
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


def main(argv=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    for c in ("check", "import"):
        q = sub.add_parser(c)
        q.add_argument("folder", type=Path)
        q.add_argument("--replace", action="store_true")
    sub.add_parser("status").add_argument("--csv")
    q = sub.add_parser("sheet")
    q.add_argument("out")
    q.add_argument("species", nargs="?")
    sub.add_parser("remove").add_argument("name")
    a = p.parse_args(argv)
    if a.cmd in ("check", "import"):
        return take(a.folder, a.cmd == "import", a.replace)
    return {"status": lambda: status(a.csv), "sheet": lambda: sheet(a.out, a.species), "remove": lambda: remove(a.name)}[a.cmd]()


if __name__ == "__main__":
    sys.exit(main())
