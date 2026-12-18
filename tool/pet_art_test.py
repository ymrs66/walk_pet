"""pet_art.py の確認：  python tool/pet_art_test.py"""

import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pet_art as a  # noqa: E402


def art(size=512, *, bg=(0, 0, 0, 0), color="red", foot=0.12, dx=0):
    im = Image.new("RGBA", (size, size), bg)
    d = ImageDraw.Draw(im)
    d.ellipse((size * (0.2 + dx), size * 0.25, size * (0.8 + dx), size * (1 - foot) - 1), fill=color)
    return im


class PetArt(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.src = Path(t.name) / "src"
        self.src.mkdir()
        old = a.FINAL
        a.FINAL = Path(t.name) / "final"
        self.addCleanup(lambda: setattr(a, "FINAL", old))
        oldh = a.HOME
        a.HOME = Path(t.name) / "home"
        self.addCleanup(lambda: setattr(a, "HOME", oldh))

    def put(self, name, im=None):
        (im or art()).save(self.src / name)

    def run_(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = a.main([str(x) for x in args])
        return code, out.getvalue()

    def files(self):
        return sorted(p.name for p in a.FINAL.glob("*.webp")) if a.FINAL.exists() else []

    def test_targets(self):
        _, need = a.progress()
        self.assertEqual((need["S"], need["S"] + need["A"]), (36, 75))
        self.assertEqual(len(a.species()), 11)

    def test_check_does_not_write(self):
        self.put("ashipo__child__base__normal.png")
        self.assertEqual(self.run_("check", self.src)[0], 0)
        self.assertFalse(a.FINAL.exists())

    def test_import_and_replace(self):
        n = "ashipo__child__base__normal"
        self.put(f"{n}.png", art(1024))
        code, out = self.run_("import", self.src)
        self.assertEqual((code, self.files()), (0, [f"{n}.webp"]), out)
        self.assertEqual(Image.open(a.FINAL / f"{n}.webp").size, (512, 512))
        self.assertEqual(a.problems(), [])
        before = (a.FINAL / f"{n}.webp").read_bytes()
        self.assertIn("取り込みずみ", self.run_("import", self.src)[1])
        self.put(f"{n}.png", art(color="blue"))
        self.assertIn("--replace", self.run_("import", self.src)[1])
        self.assertEqual((a.FINAL / f"{n}.webp").read_bytes(), before)
        self.run_("import", self.src, "--replace")
        self.assertNotEqual((a.FINAL / f"{n}.webp").read_bytes(), before)
        self.assertEqual(len(a.load()["images"]), 1)
        self.run_("remove", f"{n}.webp")
        self.assertEqual((self.files(), a.load()["images"]), ([], []))

    def test_rejects(self):
        self.put("ashipo__child__base__normal.png", art(bg="white"))
        self.put("ashipo__child__base__happy.png", art(256))
        self.put("ashipo__child__kake__sleep.png")  # こどもに分岐はない
        self.put("ashipo_child_base_eat.png")
        self.put("ashipo__child__base__angry.png", Image.new("RGBA", (512, 512)))
        (self.src / "ashipo__child__base__shy.png").write_bytes(b"broken")
        code, out = self.run_("import", self.src)
        self.assertEqual((code, self.files(), out.count("  NG  ")), (1, [], 6), out)

    def test_warnings(self):
        self.put("ashipo__child__base__normal.png")
        self.put("ashipo__child__base__happy.png")  # normal と同じ絵
        self.put("ashipo__child__base__eat.png", art(color="blue", foot=0.16, dx=0.06))
        out = self.run_("check", self.src)[1]
        for text in ("まったく同じ絵", "足もとが normal と", "左右の中心が normal と"):
            self.assertIn(text, out)

    def test_same_name_twice(self):
        self.put("ashipo__child__base__normal.png")
        self.put("ashipo__child__base__normal.webp")
        self.assertIn("2 つ以上", self.run_("check", self.src)[1])

    def test_waits_for_normal(self):
        self.put("ashipo__child__base__sleep.png")
        self.assertIn("normal がまだない", self.run_("import", self.src)[1])
        self.assertIn("normal 待ち", self.run_("status")[1])

    def test_problems(self):
        self.put("ashipo__child__base__normal.png")
        self.run_("import", self.src)
        (a.FINAL / "extra.webp").write_bytes(b"x")
        (a.FINAL / "ashipo__child__base__normal.webp").unlink()
        self.assertEqual(len(a.problems()), 2)

    def test_prep(self):
        # 原画（1024）：薄いノイズ・うっすら透ける体。表情の画像は normal より少し右下
        def raw(dx=0, dy=0, color=(255, 250, 240)):
            im = Image.new("RGBA", (1024, 1024))
            d = ImageDraw.Draw(im)
            d.ellipse((300 + dx, 200 + dy, 700 + dx, 900 + dy), fill=color + (252,))
            d.point([(50, 50), (60, 900)], fill=(0, 0, 0, 1))
            return im
        raw().save(self.src / "ashipo__baby__base__normal.png")
        raw(10, 6).save(self.src / "ashipo__baby__base__happy.png")
        big = Image.new("RGBA", (1024, 1024))
        ImageDraw.Draw(big).ellipse((100, 0, 900, 1000), fill=(250, 200, 0, 255))
        big.save(self.src / "ashipo__child__base__normal.png")
        out = Path(self.src.parent) / "prep"
        with contextlib.redirect_stdout(io.StringIO()):
            a.prep(self.src, out)
        n = Image.open(out / "ashipo__baby__base__normal.png")
        h = Image.open(out / "ashipo__baby__base__happy.png")
        c = Image.open(out / "ashipo__child__base__normal.png")
        self.assertEqual(n.size, (512, 512))
        bn, bh, bc = a.bbox(n), a.bbox(h), a.bbox(c)
        self.assertAlmostEqual(512 - bn[3], 61, delta=1)
        self.assertAlmostEqual(512 - bc[3], 61, delta=1)
        # 表情は normal と同じだけ動かす（原画のずれ 10px・6px が縮んで残る）
        # 縮める割合は 0.8×512÷1000（いちばん大きい normal の高さ）
        self.assertAlmostEqual(bh[0] - bn[0], 10 * 0.8 * 512 / 1000, delta=1)
        # 大きいほうが 80% に収まり、成長の大きさの差が残る
        self.assertAlmostEqual((bc[3] - bc[1]) / 512, 0.80, delta=0.01)
        self.assertLess(bn[3] - bn[1], (bc[3] - bc[1]) * 0.75)
        alpha = __import__("numpy").array(n)[..., 3]
        self.assertEqual(alpha.max(), 255, "うっすら透けていない")
        self.assertEqual(int((alpha[:40, :40] > 0).sum()), 0, "ノイズを消した")
        # 白い体を消さない
        self.assertEqual(n.getpixel((256, 300))[3], 255)
        with self.assertRaises(SystemExit):
            a.prep(self.src, a.ROOT / "x")

    def figure(self, *, eye="open", legs=None, top=200, foot=900, tint=0, stride=0):
        """目と脚のある原画（1024）。legs：(左の足もと, 右の足もと)"""
        im = Image.new("RGBA", (1024, 1024))
        d = ImageDraw.Draw(im)
        for x, y in zip((430 + stride, 570 + stride), legs or (foot, foot)):
            d.rectangle((x - 20, 780, x + 20, y - 1), fill=(240, 140, 40, 255))
        d.ellipse((300, top, 700, 800), fill=(250, 220 - tint, 120, 255))
        for x in (420, 580):
            if eye == "open":
                d.ellipse((x - 30, 400, x + 30, 460), fill=(60, 40, 30, 255))
            else:
                d.rectangle((x - 30, 440, x + 30, 452), fill=(60, 40, 30, 255))
        return im

    def test_motion(self):
        import numpy as np

        n = "sanpodori__child__base__"
        self.figure().save(self.src / f"{n}normal.png")
        # まばたき：体の色がわずかにちがう絵が届く
        self.figure(eye="closed", tint=6).save(self.src / f"{n}blink.png")
        self.figure(legs=(897, 840)).save(self.src / f"{n}walk.png")
        self.figure(legs=(840, 902), tint=4, stride=45).save(self.src / f"{n}walk2.png")
        # 座り：地面から 28px 浮いた絵
        sit = Image.new("RGBA", (1024, 1024))
        ImageDraw.Draw(sit).ellipse((300, 350, 700, 872), fill=(250, 220, 120, 255))
        sit.save(self.src / f"{n}sit.png")
        out = Path(self.src.parent) / "prep"
        self.assertEqual(self.run_("prep", self.src, out, "--scale", "0.45")[0], 0)
        code, text = self.run_("import", out)
        self.assertEqual(code, 0, text)
        self.assertEqual(len(self.files()), 5)
        self.assertEqual(a.problems(), [])
        px = {x: np.array(Image.open(a.FINAL / f"{n}{x}.webp").convert("RGBA")) for x in ("normal", "blink", "walk", "walk2", "sit")}
        # 目のほかは 1 画素も変わらない
        ys, xs = np.where((px["normal"] != px["blink"]).any(2))
        self.assertGreater(len(ys), 50)
        e = Image.open(out / f"{n}normal.png").getbbox()
        self.assertLess(ys.max() - ys.min(), 60)
        self.assertGreater(xs.min(), e[0] + 10)
        self.assertLess(xs.max(), e[2] - 10)
        # 足もとは全部同じ高さ
        foot = {k: int(np.where((v[..., 3] >= 128).any(1))[0].max()) for k, v in px.items()}
        self.assertEqual(len(set(foot.values())), 1, foot)
        # 歩きの上半身は同じ
        self.assertLess(np.abs(px["walk"][:250].astype(int) - px["walk2"][:250].astype(int)).max(), 24)
        # あとから動きの絵だけを足しても、位置は取り込みずみの normal に合う
        self.assertIn("アプリにある normal に合わせた（+0, +0）", self.run_("prep", self.src, out, "--scale", "0.45")[1])
        # 片方だけ・土台が変わった
        self.run_("remove", f"{n}walk2.webp")
        self.assertTrue(any("2 枚がそろっていない" in x for x in a.problems()))

    def test_blink_needs_normal(self):
        self.figure(eye="closed").resize((512, 512)).save(self.src / "sanpodori__child__base__blink.png")
        code, text = self.run_("import", self.src)
        self.assertEqual(code, 1)
        self.assertIn("normal がない", text)

    def test_home(self):
        im = Image.new("RGB", (1536, 1024), (169, 222, 252))
        ImageDraw.Draw(im).rectangle((0, 600, 1536, 1024), fill=(210, 220, 107))
        im.save(self.src / "sanpodori_home.png")
        Image.new("RGB", (800, 1200)).save(self.src / "ashipo_home.png")  # 縦長
        Image.new("RGB", (1500, 1000)).save(self.src / "nobody_home.png")  # 種族がない
        code, out = self.run_("home", self.src)
        self.assertEqual(code, 0)
        self.assertIn("取り込んだ 1", out)
        m = a.home_load()
        self.assertEqual([e["species"] for e in m["scenes"]], ["sanpodori"])
        e = m["scenes"][0]
        self.assertEqual((e["width"], e["height"]), (1536, 1024))
        self.assertEqual(e["top"], "#A9DEFC")
        self.assertEqual(e["bottom"], "#D2DC6B")
        self.assertEqual(e["sha256"], a.sha((a.HOME / "sanpodori.webp").read_bytes()))
        self.assertEqual(e["source_sha256"], a.sha((self.src / "sanpodori_home.png").read_bytes()))
        w = Image.open(a.HOME / "sanpodori.webp")
        self.assertEqual(w.size, (1536, 1024))
        # 大きすぎる絵は 1536 に縮める（縦横比はそのまま）
        Image.new("RGB", (3072, 2048), (1, 2, 3)).save(self.src / "sanpodori_home.png")
        self.run_("home", self.src)
        self.assertEqual(Image.open(a.HOME / "sanpodori.webp").size, (1536, 1024))
        with self.assertRaises(SystemExit):
            self.run_("home", a.ROOT / "assets")

    def test_refuses_source_inside_repo(self):
        with self.assertRaises(SystemExit):
            self.run_("check", a.ROOT / "assets" / "pets")


if __name__ == "__main__":
    unittest.main()
