"""正式素材（Git に入れない画像）の照合と受け渡し（報告書 117）。

  python tool/art_pack.py verify            手元の素材が、決めた一覧と 1 バイトも違わないか調べる
  python tool/art_pack.py pack   <出力.zip>  アプリ用の素材を 1 つの ZIP にまとめる（Mac へ渡す・控え用）
  python tool/art_pack.py unpack <ZIP>       ZIP を調べてから、決められた場所に置く
  python tool/art_pack.py lock              いまの素材を「正しい物」として一覧を書き直す（素材を変えたときだけ）

- 一覧は tool/official_art.json（ファイル名と SHA-256 だけ。画像は入らないので Git に入れる）
- 一覧が Git にあるので、素材のコピーを丸ごと忘れても「0 枚で正しい」とはならない
- Python の標準の機能だけで動く（Mac で追加のインストールは要らない）
"""

import argparse
import hashlib
import json
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIRS = ("assets/pets_final", "assets/home_final", "assets/items_final")  # 思い出の品は Ver.2.1 から（報告書 180）
LOCK = "tool/official_art.json"
IGNORE = {".gitkeep", ".DS_Store"}  # .DS_Store は Mac が作る。アプリの表示には関係しない


def sha(data):
    return hashlib.sha256(data).hexdigest()


def expected(root=None):
    """決めた一覧：{場所: SHA-256}"""
    return json.loads(((root or ROOT) / LOCK).read_text(encoding="utf-8"))["files"]


def on_disk(root=None):
    root = root or ROOT
    return {
        f"{d}/{p.name}": p.read_bytes()
        for d in DIRS
        if (root / d).is_dir()
        for p in sorted((root / d).iterdir())
        if p.is_file() and p.name not in IGNORE
    }


def compare(files, want):
    """files：{場所: 中身}。まちがいの一覧（なければ空）"""
    out = [f"{n}：ない" for n in sorted(want.keys() - files.keys())]
    out += [f"{n}：一覧にない物が入っている" for n in sorted(files.keys() - want.keys())]
    out += [f"{n}：中身が違う（壊れたか、古い物）" for n in sorted(want.keys() & files.keys()) if sha(files[n]) != want[n]]
    return out


def manifest_problems(files):
    """manifest.json の中身と、画像のファイルが合っているか"""
    out = []
    for d, key in zip(DIRS, ("images", "scenes", "items")):
        name = f"{d}/manifest.json"
        if name not in files:
            if d == DIRS[2] and not any(n.startswith(d + "/") for n in files):
                continue  # 思い出の品は、届くまで 1 枚もなくてよい（足りないことは check_release.py が知らせる）
            out.append(f"{name}：ない")
            continue
        try:
            rows = {f"{d}/{e['file'].rsplit('/', 1)[-1]}": e["sha256"] for e in json.loads(files[name])[key]}
        except (ValueError, KeyError, TypeError) as e:
            out.append(f"{name}：読めない（{type(e).__name__}）")
            continue
        images = {n for n in files if n.startswith(d + "/") and n.endswith(".webp")}
        out += [f"{n}：manifest にあるのに、画像がない" for n in sorted(rows.keys() - images)]
        out += [f"{n}：画像があるのに、manifest にない" for n in sorted(images - rows.keys())]
        out += [f"{n}：manifest の SHA-256 と違う" for n in sorted(images & rows.keys()) if sha(files[n]) != rows[n]]
    return out


def problems(files, want):
    return compare(files, want) + manifest_problems(files)


def count(names):
    """(キャラクター, 背景, 思い出の品) の枚数"""
    return tuple(sum(n.startswith(d + "/") and n.endswith(".webp") for n in names) for d in DIRS)


def report(files, want, where):
    bad = problems(files, want)
    for x in bad:
        print(f"  NG    {x}")
    a, b, c = count(files)
    wa, wb, wc = count(want)
    print(f"{where}：キャラクター {a}/{wa} 枚・背景 {b}/{wb} 枚・思い出の品 {c}/{wc} 枚・manifest　→ {'OK' if not bad else f'NG {len(bad)} 件'}")
    return 1 if bad else 0


def read_zip(path):
    with zipfile.ZipFile(path) as z:
        return {i.filename: z.read(i) for i in z.infolist() if not i.is_dir()}


def lock():
    files = on_disk()
    bad = manifest_problems(files)
    if bad:
        print("\n".join(f"  NG    {x}" for x in bad))
        return 1
    text = json.dumps({"version": 1, "files": {n: sha(files[n]) for n in sorted(files)}}, ensure_ascii=False, indent=1)
    (ROOT / LOCK).write_text(text + "\n", encoding="utf-8", newline="\n")
    print(f"書いた：{LOCK}（キャラクター {count(files)[0]} 枚・背景 {count(files)[1]} 枚・思い出の品 {count(files)[2]} 枚）")
    return 0


def pack(out):
    files = on_disk()
    if report(files, expected(), "手元の素材"):
        return 1
    if out.resolve().is_relative_to(ROOT):
        sys.exit("ZIP はリポジトリの外に書く（公開リポジトリに入れないため）")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED) as z:
        for n, data in files.items():
            z.writestr(zipfile.ZipInfo(n, (2026, 1, 1, 0, 0, 0)), data)
    print(f"書いた：{out}（{out.stat().st_size:,} バイト）\nSHA-256：{sha(out.read_bytes())}")
    return report(read_zip(out), expected(), "ZIP の中身")


def unpack(path):
    """中身が一覧とすべて合うときだけ書く（合わなければ、手元の素材は変えない）"""
    files, want = read_zip(path), expected()
    if report(files, want, "ZIP の中身"):
        print("手元の素材は変えていない")
        return 1
    extra = on_disk().keys() - want.keys()
    if extra:
        print("\n".join(f"  NG    {n}：一覧にない物がすでにある。別の場所に移してからやり直す" for n in sorted(extra)))
        return 1
    for n, data in files.items():
        (ROOT / n).parent.mkdir(parents=True, exist_ok=True)
        (ROOT / n).write_bytes(data)
    return report(on_disk(), want, "手元の素材")


def main(argv=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("verify")
    sub.add_parser("lock")
    for c in ("pack", "unpack"):
        sub.add_parser(c).add_argument("zip", type=Path)
    a = p.parse_args(argv)
    if a.cmd == "verify":
        return report(on_disk(), expected(), "手元の素材")
    return lock() if a.cmd == "lock" else {"pack": pack, "unpack": unpack}[a.cmd](a.zip)


if __name__ == "__main__":
    sys.exit(main())
