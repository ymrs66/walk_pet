"""check_release.py の確認：  python tool/check_release_test.py"""

import contextlib
import hashlib
import io
import json
import os
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import art_pack  # noqa: E402
import check_release as c  # noqa: E402

SOURCE = c.read("lib", "core", "config", "ad_config.dart")


def run(fn, *args):
    r = c.Report()
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        fn(r, *args)
    return r.ng, out.getvalue()


class Ads(unittest.TestCase):
    def test_current(self):
        self.assertEqual(run(c.check_ads)[0], 0)

    def test_mistakes(self):
        banner = "ca-app-pub-7942729921826461/8037537268"
        for wrong in (
            "ca-app-pub-3940256099942544/2934735716",  # テスト ID
            "ca-app-pub-1111111111111111/8037537268",  # 別のアカウント
            "ca-app-pub-7942729921826461~7246232178",  # アプリ ID を入れた
            "ca-app-pub-7942729921826461/2943738047",  # Android の ID（重複）
        ):
            self.assertGreater(run(c.check_ads, SOURCE.replace(banner, wrong))[0], 0, wrong)

    def test_same_app_id(self):
        same = "ca-app-pub-7942729921826461~7246232178"
        self.assertGreater(run(c.check_ads, SOURCE, same, same)[0], 0)


class Audio(unittest.TestCase):
    def check(self, files, **sound):
        base = {"name": "se_tap", "use": "", "loop": False, "required": True, "status": "final", "maker": "m",
                "created": "2026-12-12", "license": "l", "commercial_ok": True, "volume_adjusted": True,
                "sha256": hashlib.sha256(b"x").hexdigest()}
        with tempfile.TemporaryDirectory() as d:
            for f in files:
                with open(os.path.join(d, f), "wb") as h:
                    h.write(b"x")
            return run(c.check_audio, d, {"sounds": [{**base, **sound}]})[0]

    def test_audio(self):
        self.assertEqual(self.check(["se_tap.m4a"]), 0)
        self.assertEqual(self.check(["se_tap.m4a"], status="placeholder"), 1)
        self.assertEqual(self.check(["se_tap.m4a"], commercial_ok=False), 1)
        self.assertEqual(self.check(["se_tap.m4a"], sha256="別"), 1)
        self.assertEqual(self.check([]), 1)
        self.assertEqual(self.check([], required=False), 0)
        # 任意の音源がないだけでは止めない。仮・採用候補が入っていれば、任意でも止める
        self.assertEqual(self.check([], required=False, status="planned"), 0)
        self.assertEqual(self.check(["se_tap.wav"], required=False, status="placeholder"), 1)
        self.assertEqual(self.check(["se_tap.m4a"], required=False, status="candidate"), 1)
        self.assertEqual(self.check(["se_tap.m4a"], commercial_ok=None), 1)
        # 短い音は正式なら wav でもよい。ループする曲は m4a だけ
        self.assertEqual(self.check(["se_tap.wav"]), 0)
        self.assertEqual(self.check(["se_tap.wav"], status="candidate"), 1)
        self.assertEqual(self.check(["se_tap.wav"], loop=True), 1)
        self.assertEqual(self.check(["se_tap.m4a", "se_tap.wav"]), 1)
        self.assertEqual(self.check(["se_tap.m4a", "song.mp3"]), 1)


class SkAdNetwork(unittest.TestCase):
    def test_plist(self):
        plist = c.read("ios", "Runner", "Info.plist")
        self.assertEqual(run(c.check_skadnetwork, plist)[0], 0)
        self.assertEqual(plist.count("<key>SKAdNetworkIdentifier</key>"), 50)
        google = "cstr6suwn9.skadnetwork"
        self.assertEqual(run(c.check_skadnetwork, plist.replace(google, "aaaaaaaaaa.skadnetwork"))[0], 1)
        self.assertEqual(run(c.check_skadnetwork, plist.replace(google, google.upper()))[0], 1)
        self.assertEqual(run(c.check_skadnetwork, plist.replace("4fzdc2evr5", "cstr6suwn9"))[0], 1)
        self.assertEqual(run(c.check_skadnetwork, "<plist")[0], 1)


class Ledger(unittest.TestCase):
    """いまの台帳そのもの"""

    def test_required(self):
        sounds = json.loads(c.read("tool", "audio_sources.json"))["sounds"]
        self.assertEqual({s["name"] for s in sounds if s["required"]}, {"bgm_home", "bgm_island"})
        for s in sounds:
            # 確かめていない利用条件を「可」にしない
            if s["status"] == "candidate":
                self.assertIsNone(s["commercial_ok"], s["name"])
            # 加入していた時期で利用条件が変わる曲は、確かめた日と内容を残す
            if s["status"] == "final" and s["maker"] == "Suno":
                self.assertTrue(s.get("license_checked"), s["name"])
            if s["status"] in ("candidate", "final"):
                suno = ("title", "source_file", "source_sha256") if s["maker"] == "Suno" else ()
                for key in (*suno, "sha256", "duration_sec", "size_bytes", "maker"):
                    self.assertTrue(s.get(key), (s["name"], key))

    def test_codec(self):
        opus = b"....stsd" + bytes(8) + b"\0\0\0\x30Opus"
        self.assertEqual(c.codec(opus), "Opus")
        done = {"status": "final", "maker": "m", "created": "c", "license": "l", "commercial_ok": True, "sha256": hashlib.sha256(opus).hexdigest()}
        self.assertEqual(len(c.audio_problems(done, "a.m4a", opus)), 1)


def _art():
    """正式素材の作り物（キャラクター 1・背景 1 と、それぞれの manifest）"""
    out = {}
    for d, key, n in zip(art_pack.DIRS, ("images", "scenes"), ("x.webp", "h.webp")):
        out[f"{d}/{n}"] = n.encode()
        out[f"{d}/manifest.json"] = json.dumps({key: [{"file": n, "sha256": art_pack.sha(n.encode())}]}).encode()
    return out


ART = _art()


class Artifact(unittest.TestCase):
    def check(self, code, audio, art=None, internal=False):
        """正式音源（台帳が final）がそろった状態で、できあがったファイルを調べる。
        [art]：ファイルに入っている正式素材（既定は、一覧と同じ物）"""
        ledger = json.loads(c.read("tool", "audio_sources.json"))
        for s in ledger["sounds"]:
            if s["required"]:
                s.update(status="final", license="確認ずみ", commercial_ok=True, sha256=hashlib.sha256(b"x").hexdigest())
        read, expected = c.read, art_pack.expected
        c.read = lambda *p: json.dumps(ledger) if p[-1] == "audio_sources.json" else read(*p)
        art_pack.expected = lambda root=None: {n: art_pack.sha(d) for n, d in ART.items()}
        try:
            with tempfile.TemporaryDirectory() as d:
                path = os.path.join(d, "a.aab")
                with zipfile.ZipFile(path, "w") as z:
                    z.writestr("base/lib/arm64-v8a/libapp.so", code)
                    for a in audio:
                        z.writestr(f"base/assets/flutter_assets/assets/audio/{a}", b"x")
                    for n, data in {**(ART if art is None else art), "assets/pets_final/.gitkeep": b""}.items():
                        z.writestr(f"base/assets/flutter_assets/{n}", data)
                return run(lambda r, p: c.check_artifact(r, p, internal), path)[0]
        finally:
            c.read = read
            art_pack.expected = expected

    def test_artifact(self):
        units = [v for k, v in c.ad_units(SOURCE).items() if k.startswith("_android") and "Test" not in k]
        self.assertEqual(len(units), 3)
        prod = " ".join(units).encode()
        good = ["bgm_home.m4a", "bgm_island.m4a"]  # 任意の音源がなくても公開できる
        self.assertEqual(self.check(prod, good), 0)
        self.assertEqual(self.check(prod + b"ca-app-pub-3940256099942544/1", good), 1)
        self.assertEqual(self.check(prod + "開発メニュー".encode("utf-16-le"), good), 1)
        self.assertEqual(self.check(prod, good + ["se_tap.wav"]), 1)
        self.assertEqual(self.check(prod, good + ["song.m4a"]), 1)
        self.assertEqual(self.check(prod, []), 1)
        self.assertEqual(self.check(" ".join(units[:2]).encode(), good), 1)  # 1 形式だけ抜けている

    def test_official_art(self):
        prod = " ".join(v for k, v in c.ad_units(SOURCE).items() if k.startswith("_android") and "Test" not in k).encode()
        good = ["bgm_home.m4a", "bgm_island.m4a"]
        check = lambda art: self.check(prod, good, art=art)  # noqa: E731
        self.assertEqual(check(ART), 0)
        # 素材のコピーを丸ごと忘れた・flutter clean なしで作った
        self.assertGreater(check({}), 0)
        x = "assets/pets_final/x.webp"
        # 1 枚足りない・枚数は同じで中身が違う・枚数は同じで名前が違う・余分がある
        self.assertGreater(check({k: v for k, v in ART.items() if k != x}), 0)
        self.assertGreater(check({**ART, x: b"old"}), 0)
        self.assertGreater(check({("assets/pets_final/z.webp" if k == x else k): v for k, v in ART.items()}), 0)
        self.assertGreater(check({**ART, "assets/home_final/extra.webp": b"x"}), 0)

    def test_internal(self):
        prod = " ".join(v for k, v in c.ad_units(SOURCE).items() if k.startswith("_android") and "Test" not in k).encode()
        inner = b"ca-app-pub-3940256099942544/1" + "開発メニュー".encode("utf-16-le")
        good = ["bgm_home.m4a", "bgm_island.m4a"]
        self.assertEqual(self.check(inner, good, internal=True), 0)
        self.assertEqual(self.check(inner, good + ["se_tap.wav"], internal=True), 0)  # 仮音源は注意だけ
        self.assertGreater(self.check(inner + prod, good, internal=True), 0)  # 本番の広告 ID
        self.assertEqual(self.check(prod, good, internal=True), 3)  # 指定の付け忘れ
        self.assertGreater(self.check(inner, good, art={}, internal=True), 0)
        self.assertGreater(self.check(inner, good), 0)  # 内部テスト版を公開用として調べる


if __name__ == "__main__":
    unittest.main()
