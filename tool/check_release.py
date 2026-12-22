"""公開用ビルドの前後に、広告の設定・音源・開発機能の残りを確かめる（報告書 99・100）。

  python tool/check_release.py --ads              広告 ID（ソース）
  python tool/check_release.py --audio            音源（assets/audio と tool/audio_sources.json）
  python tool/check_release.py --pets             正式素材（キャラクター・ホーム背景。tool/official_art.json と照合）
  python tool/check_release.py --artifact X.aab   作った AAB・APK・IPA の中身（正式公開用）
  python tool/check_release.py --artifact X.ipa --internal   同じく、内部テスト版（TestFlight）用
  python tool/check_release.py                    --ads・--audio・--pets

NG が 1 つでもあれば終了コード 1。「注意」は公開してよいかを人が判断する。
ファイルは読むだけで、書き換えない。ネットワークも使わない。
--internal は、テスト広告だけで本番の広告 ID がないことを確かめる。仮音源と開発機能は「注意」にとどめる。
**--internal で OK になったファイルは、公開に使わない。**
"""

import argparse
import hashlib
import json
import os
import plistlib
import re
import struct
import sys
import wave
import zipfile

import art_pack

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
PUBLISHER = "7942729921826461"
TEST_PUBLISHER = "3940256099942544"  # Google 公式のテスト広告
UNIT = re.compile(r"^ca-app-pub-(\d{16})/(\d{10})$")
APP = re.compile(r"ca-app-pub-(\d{16})~(\d{10})")
GOOGLE_SKAN = "cstr6suwn9.skadnetwork"
AUDIO_EXT = ("m4a", "wav", "mp3")  # AudioCatalog.extensions と同じ順

# 本番ビルドに残っていてはいけない文字（開発メニュー・開発用データ・特殊アイテムの広告報酬）
DEV_STRINGS = ["開発メニュー", "開発用データで動かす", "dev-species-status", "special-ad-card", "zukan-reveal-all", "dev-satiety-status", "dev-interstitial-trial", "dev-care-status"]


class Report:
    def __init__(self):
        self.ng = 0

    def ok(self, text):
        print(f"  OK    {text}")

    def warn(self, text):
        print(f"  注意  {text}")

    def bad(self, text):
        self.ng += 1
        print(f"  NG    {text}")

    def check(self, cond, good, bad):
        self.ok(good) if cond else self.bad(bad)


def read(*path):
    with open(os.path.join(ROOT, *path), encoding="utf-8") as f:
        return f.read()


def ad_units(source):
    """ad_config.dart の「名前 → ID」"""
    return dict(re.findall(r"static const String (_\w+AdUnitId)\s*=\s*'([^']*)'", source))


def check_ads(r, source=None, plist=None, manifest=None):
    print("広告（ソース）")
    units = ad_units(source if source is not None else read("lib", "core", "config", "ad_config.dart"))
    prod = {k: v for k, v in units.items() if "Test" not in k}
    test = {k: v for k, v in units.items() if "Test" in k}
    r.check(len(prod) == 6 and len(test) == 6, "本番 6 つ・テスト 6 つの枠がある", f"ID の枠の数がちがう（本番 {len(prod)}・テスト {len(test)}）")
    for name, value in prod.items():
        if not value:
            r.warn(f"{name}：未設定（この形式の広告は要求しない）")
            continue
        m = UNIT.match(value)
        if not m:
            r.bad(f"{name}：ID の形がおかしい（{value}）")
        elif m[1] == TEST_PUBLISHER:
            r.bad(f"{name}：本番の枠にテスト ID が入っている")
        elif m[1] != PUBLISHER:
            r.bad(f"{name}：別のアカウントの ID（pub-{m[1]}）")
        else:
            r.ok(f"{name} = {value}")
    for name, value in test.items():
        m = UNIT.match(value)
        r.check(bool(m) and m[1] == TEST_PUBLISHER, f"{name}：公式のテスト ID", f"{name}：公式のテスト ID ではない（{value}）")
    used = [v for v in units.values() if v]
    r.check(len(used) == len(set(used)), "ID の重複なし", "同じ ID が 2 か所以上にある（OS・形式の取り違え）")

    ios = APP.findall(plist if plist is not None else read("ios", "Runner", "Info.plist"))
    android = APP.findall(manifest if manifest is not None else read("android", "app", "src", "main", "AndroidManifest.xml"))
    for label, found in (("iOS", ios), ("Android", android)):
        r.check(len(found) == 1 and found[0][0] == PUBLISHER, f"{label} のアプリ ID = {found}", f"{label} のアプリ ID を確認してください：{found}")
    r.check(set(ios).isdisjoint(android), "iOS と Android のアプリ ID は別", "iOS と Android のアプリ ID が同じ")
    check_skadnetwork(r, plist if plist is not None else read("ios", "Runner", "Info.plist"))
    r.warn("OS の取り違えは ID の形からは分からない。上の一覧を AdMob の管理画面と見比べる")


def check_skadnetwork(r, plist):
    """iOS の SKAdNetworkItems：Google の ID があり、形が正しく、重なりがない"""
    try:
        items = plistlib.loads(plist.encode("utf-8")).get("SKAdNetworkItems", [])
    except Exception as e:  # 壊れた plist は、どんな壊れ方でも NG にする
        r.bad(f"Info.plist が読めない：{e}")
        return
    ids = [i.get("SKAdNetworkIdentifier", "") for i in items]
    wrong = [i for i in ids if not re.fullmatch(r"[a-z0-9]{10}\.skadnetwork", i)]
    r.check(
        GOOGLE_SKAN in ids and not wrong and len(ids) == len(set(ids)),
        f"SKAdNetworkItems {len(ids)} 件（Google を含む・重複なし）",
        f"SKAdNetworkItems がおかしい（{len(ids)} 件、形のちがう物 {wrong}）",
    )


def duration(path):
    """再生時間（秒）。分からなければ None"""
    try:
        if path.endswith(".wav"):
            with wave.open(path) as w:
                return w.getnframes() / w.getframerate()
        if path.endswith(".m4a"):
            with open(path, "rb") as f:
                data = f.read()
            i = data.find(b"mvhd")
            if i < 0:
                return None
            if data[i + 4] == 1:
                scale, length = struct.unpack(">IQ", data[i + 24 : i + 36])
            else:
                scale, length = struct.unpack(">II", data[i + 16 : i + 24])
            return length / scale
    except (OSError, EOFError, IndexError, struct.error, wave.Error, ZeroDivisionError):
        pass
    return None


def codec(data):
    """m4a の中身の形式（mp4a = AAC、Opus など）。分からなければ None"""
    i = data.find(b"stsd")
    return data[i + 16 : i + 20].decode("latin-1") if i >= 0 else None


def audio_problems(s, filename, data):
    """公開用に入れてはいけない理由（なければ空）"""
    if s["status"] in ("placeholder", "planned"):
        return ["仮音源（公開用のビルドでは assets/audio から外す）"]
    problems = []
    if filename.endswith(".wav") and not s["loop"]:
        pass  # 短い音は wav でよい（すぐ鳴る。圧縮しなくても小さい）。曲は m4a だけ
    elif not filename.endswith(".m4a"):
        problems.append("m4a ではない")
    elif codec(data) == "Opus":
        problems.append("中身が Opus（iOS 16 以前で鳴らないおそれ。AAC に変換する）")
    for key in ("maker", "created", "license"):
        if not s.get(key):
            problems.append(f"台帳の {key} が空")
    if s["status"] != "final":
        problems.append("採用候補（正式と決まっていない）")
    if s.get("commercial_ok") is not True:
        problems.append("商用利用の確認がまだ")
    digest = hashlib.sha256(data).hexdigest()
    if s.get("sha256") != digest:
        problems.append(f"台帳の sha256 とちがう（このファイル：{digest}）")
    return problems


def check_audio(r, folder=None, ledger=None):
    print("音源（assets/audio）")
    folder = folder or os.path.join(ROOT, "assets", "audio")
    sounds = (ledger or json.loads(read("tool", "audio_sources.json")))["sounds"]
    files = sorted(f for f in os.listdir(folder) if f != ".gitkeep")
    known = {s["name"] for s in sounds}
    for f in files:
        if os.path.splitext(f)[0] not in known:
            r.bad(f"{f}：台帳にない（アプリに入ってしまう）")
    absent = []
    for s in sounds:
        name = s["name"]
        have = [f"{name}.{e}" for e in AUDIO_EXT if f"{name}.{e}" in files]
        if not have:
            if s["required"]:
                r.bad(f"{name}：公開に必要な音源がない")
            else:
                absent.append(name)
            continue
        if len(have) > 1:
            r.bad(f"{name}：2 つ以上ある {have}（使わないほうも同梱される。古いほうを消す）")
        path = os.path.join(folder, have[0])
        with open(path, "rb") as f:
            data = f.read()
        sec = duration(path)
        info = f"{have[0]}  {len(data) / 1024:.0f}KB  {'？' if sec is None else f'{sec:.1f}'}秒  {'ループ' if s['loop'] else '1回'}"
        problems = audio_problems(s, have[0], data)
        if problems:
            r.bad(f"{info}：{'、'.join(problems)}")
        else:
            r.ok(info)
            if not s.get("volume_adjusted"):
                r.warn(f"{name}：音量の調整がまだ")
    if absent:
        r.ok(f"なくてもよい音源で、まだない物 {len(absent)}：{' '.join(absent)}")


def check_art(r, files, where, fix):
    """正式素材が、Git にある一覧（名前・SHA-256）とすべて同じか。0 枚でも「0 枚で正しい」とはしない"""
    want = art_pack.expected()
    files = {n: d for n, d in files.items() if n.rsplit("/", 1)[-1] not in art_pack.IGNORE}
    bad = art_pack.problems(files, want)
    for x in bad[:10]:
        r.bad(x)
    if len(bad) > 10:
        r.bad(f"ほかに {len(bad) - 10} 件")
    (a, b, c), (wa, wb, wc) = art_pack.count(files), art_pack.count(want)
    text = f"{where}の正式素材：キャラクター {a}/{wa} 枚・ホーム背景 {b}/{wb} 枚・思い出の品 {c}/{wc} 枚・manifest"
    r.check(not bad, f"{text}（名前・中身とも一覧と同じ）", f"{text}。{fix}")


def check_pets(r):
    print("正式素材（assets/pets_final・assets/home_final・assets/items_final）")
    check_art(r, art_pack.on_disk(), "手元", "python tool/art_pack.py unpack <素材の ZIP> で置き直す")
    try:
        import pet_art
    except ImportError as e:
        r.warn(f"画像の中身（大きさ・位置）は調べていない（{e.name} がない）。一覧との照合は上のとおり")
        return

    bad = pet_art.problems() + pet_art.item_problems()
    for x in bad:
        r.bad(x)
    if not bad:
        r.ok("名前・中身・一覧が合っている。Git にも入っていない")
    n, all_items = len(pet_art.item_load()["items"]), len(pet_art.item_names())
    r.check(n == all_items, f"思い出の品 {n} 枚がそろっている", f"思い出の品が {n}/{all_items} 枚（python tool/pet_art.py items <フォルダ> で取り込む。足りない分は絵文字で出る）")
    done, need = pet_art.progress()
    s, all_ = done["S"], done["S"] + done["A"]
    r.check(s == need["S"], f"最初の {s} 枚がそろっている", f"最初の {need['S']} 枚のうち {need['S'] - s} 枚がまだ（python tool/pet_art.py status）")
    if all_ < need["S"] + need["A"]:
        r.warn(f"公開までの目標：{all_} / {need['S'] + need['A']} 枚（足りない分は仮素材・近い表情で出る。公開してよいかは人が決める）")


def contains(data, text):
    """Dart の AOT は、日本語を UTF-16 で持つ"""
    return text.encode("utf-8") in data or text.encode("utf-16-le") in data


def check_artifact(r, path, internal=False):
    print(f"できあがったファイル（{'内部テスト版' if internal else '正式公開用'}）：{path}")
    prod = {k: v for k, v in ad_units(read("lib", "core", "config", "ad_config.dart")).items() if "Test" not in k}
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        code = [n for n in names if n.endswith("/libapp.so") or n.endswith("App.framework/App")]
        r.check(bool(code), f"Dart のコード {len(code)} つ", "Dart のコードがない（リリースビルドではない）")
        for n in code:
            data = z.read(n)
            if internal:
                left = [v for v in prod.values() if v and contains(data, v)]
                r.check(contains(data, f"ca-app-pub-{TEST_PUBLISHER}"), f"{n}：テスト広告の ID あり", f"{n}：テスト広告の ID がない（WALKPET_INTERNAL_TEST=true の付け忘れ）")
                r.check(not left, f"{n}：本番の広告 ID なし", f"{n}：本番の広告 ID がある {left}（配布しない）")
                r.check(contains(data, DEV_STRINGS[0]), f"{n}：開発メニューあり（内部テスト版）", f"{n}：開発メニューがない（WALKPET_INTERNAL_TEST=true の付け忘れ）")
                continue
            r.check(not contains(data, f"ca-app-pub-{TEST_PUBLISHER}"), f"{n}：テスト広告の ID なし", f"{n}：テスト広告の ID がある（USE_TEST_ADS／WALKPET_INTERNAL_TEST を付けたビルド）")
            mine = "_android" if n.endswith(".so") else "_ios"
            for name, unit in prod.items():
                if name.startswith(mine):
                    r.check(bool(unit) and contains(data, unit), f"{n}：{name} = {unit}", f"{n}：{name} がない（{unit or '未設定'}）")
            left = [s for s in DEV_STRINGS if contains(data, s)]
            r.check(not left, f"{n}：開発機能の文字なし", f"{n}：開発機能が残っている {left}")
        audio = {n.rsplit("/", 1)[1]: n for n in names if "flutter_assets/assets/audio/" in n and not n.endswith((".gitkeep", "/"))}
        check_art(r, {n.split("flutter_assets/", 1)[1]: z.read(n) for n in names if "flutter_assets/assets/" in n and n.split("flutter_assets/", 1)[1].startswith(art_pack.DIRS) and not n.endswith("/")}, "できあがったファイル", "flutter clean をしてから作り直す")
        sounds = {s["name"]: s for s in json.loads(read("tool", "audio_sources.json"))["sounds"]}
        missing = [n for n, s in sounds.items() if s["required"] and f"{n}.m4a" not in audio]
        r.check(not missing, f"必要な音源（m4a）がすべて入っている（{len(audio)} ファイル）", f"必要な音源（m4a）が入っていない：{missing}")
        for file, n in sorted(audio.items()):
            s = sounds.get(os.path.splitext(file)[0])
            problems = audio_problems(s, file, z.read(n)) if s else ["台帳にない"]
            if problems and internal and s:
                r.warn(f"{file}：{'、'.join(problems)}（内部テスト版なので可）")
            else:
                r.check(not problems, f"{file}：正式音源", f"{file}：{'、'.join(problems)}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--ads", action="store_true")
    p.add_argument("--audio", action="store_true")
    p.add_argument("--pets", action="store_true")
    p.add_argument("--artifact")
    p.add_argument("--internal", action="store_true")
    a = p.parse_args()
    if a.internal and not a.artifact:
        p.error("--internal は --artifact と一緒に使う")
    sys.stdout.reconfigure(encoding="utf-8")
    r = Report()
    everything = not (a.ads or a.audio or a.pets or a.artifact)
    if a.ads or everything:
        check_ads(r)
    if a.audio or everything:
        check_audio(r)
    if a.pets or everything:
        check_pets(r)
    if a.artifact:
        check_artifact(r, a.artifact, a.internal)
    print(f"\n結果：{'OK' if r.ng == 0 else f'NG {r.ng} 件'}")
    return 1 if r.ng else 0


if __name__ == "__main__":
    sys.exit(main())
