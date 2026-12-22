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
        oldi = a.ITEMS
        a.ITEMS = Path(t.name) / "items"
        self.addCleanup(lambda: setattr(a, "ITEMS", oldi))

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

    def face_art(self, body, eyes, *, mouth=False, edge=None):
        """512 の絵。eyes：[(中心x, 中心y, 横, 縦)]。mouth：開いた口。edge：奥の目のすぐ横の輪郭線"""
        im = Image.new("RGBA", (512, 512))
        d = ImageDraw.Draw(im)
        d.ellipse((120, 100, 400, 450), fill=(250, 215, 120, 255), outline=(110, 60, 20, 255), width=8)
        if edge:
            d.line((edge, 150, edge, 300), fill=(110, 60, 20, 255), width=6)
        for x, y, w, h in eyes:
            d.ellipse((x - w, y - h, x + w, y + h), fill=(60, 40, 30, 255))
        d.polygon(body, fill=(250, 150, 50, 255))
        if mouth:
            d.ellipse((238, 232, 262, 256), fill=(180, 50, 40, 255))
        return im

    def test_face_only(self):
        """眠い顔・困り顔・怒り顔：顔の部品だけをもらい、体・輪郭・肌の色は normal のまま"""
        import numpy as np

        n = "sanpodori__child__base__"
        front = [(225, 228), (250, 205), (275, 228)]
        normal = self.face_art(front, [(202, 214, 14, 15), (297, 214, 14, 15)])
        art = self.face_art([(225, 224), (250, 205), (275, 224), (250, 240)], [(202, 219, 14, 10), (297, 219, 14, 10)])
        d = ImageDraw.Draw(art)
        for x in (202, 297):
            d.line((x - 20, 209, x + 20, 209), fill=(60, 40, 30, 255), width=3)
        # 生成した絵は、色と輪郭がわずかにちがう
        px = np.array(art)
        px[..., 2] = np.clip(px[..., 2].astype(int) + 12 * (px[..., 2] > 100), 0, 255)
        art = Image.fromarray(np.roll(px, 1, axis=1))
        art.save(self.src / f"{n}sleepy.png")
        self.assertIn("同じすがたの normal がない", self.run_("import", self.src)[1])
        normal.save(self.src / f"{n}normal.png")
        code, out = self.run_("import", self.src)
        self.assertEqual((code, len(self.files())), (0, 2), out)
        self.assertEqual(a.problems(), [])
        p = {x: np.array(Image.open(a.FINAL / f"{n}{x}.webp").convert("RGBA")).astype(int) for x in ("normal", "sleepy")}
        self.assertTrue((p["normal"][..., 3] == p["sleepy"][..., 3]).all(), "輪郭は変わらない")
        diff = np.abs(p["normal"] - p["sleepy"]).max(2)
        self.assertEqual(diff[270:].max(), 0, "体は 1 画素も変わらない")
        self.assertGreater(p["sleepy"][202, 202, :3].sum(), 450, "もとの目の上半分は消えている")
        self.assertLess(p["sleepy"][220, 202, :3].sum(), 250, "新しい目がある")
        self.assertLess(diff[190:194, 240:260].max(), 6, "肌の色は normal に合わせる")
        # 体まで変わった絵を、こっそり入れても見つける
        bad = Image.open(a.FINAL / f"{n}sleepy.webp").convert("RGBA")
        bad.putpixel((250, 400), (1, 2, 3, 255))
        data = a.encode(bad, lossless=True)
        (a.FINAL / f"{n}sleepy.webp").write_bytes(data)
        self.assertTrue(any("顔のほかが normal とちがう" in x for x in a.problems()))

    def test_faces(self):
        import numpy as np

        n = "sanpodori__child__base__"
        front, side = [(225, 228), (250, 205), (275, 228)], [(296, 228), (308, 212), (326, 228)]
        low = [(225, 308), (250, 285), (275, 308)]
        opened, closed = [(202, 214, 14, 15), (297, 214, 14, 15)], [(202, 214, 18, 4), (297, 214, 18, 4)]
        walk = [(274, 216, 15, 15), (346, 210, 7, 12)]
        arts = {
            "normal": self.face_art(front, opened),
            "happy": self.face_art(front, [(202, 210, 19, 5), (297, 210, 19, 5)], mouth=True),
            "sleep": self.face_art(front, closed),
            "eat": self.face_art(front, opened, mouth=True),
            "walk": self.face_art(side, walk, edge=362),
            "walk2": self.face_art(side, walk, edge=362),
            "sit": self.face_art(low, [(200, 295, 15, 16), (299, 295, 15, 16)]),
        }
        arts["walk2"].putpixel((250, 420), (1, 2, 3, 255))  # walk と同じ絵にしない
        for x in ("normal", "walk", "walk2"):
            arts[x].save(self.src / f"{n}{x}.png")
        code, out = self.run_("import", self.src)
        self.assertEqual((code, len(self.files())), (0, 3), out)  # 材料がないうちは作らない
        for x, im in arts.items():
            im.save(self.src / f"{n}{x}.png")
        code, out = self.run_("import", self.src)
        self.assertEqual((code, len(self.files()), out.count("  合成  ")), (0, 15, 8), out)
        self.assertEqual(a.problems(), [])
        px = lambda x: np.array(Image.open(a.FINAL / f"{n}{x}.webp").convert("RGBA")).astype(int)
        w, h = px("walk"), px("walkhappy")
        self.assertTrue((w[..., 3] == h[..., 3]).all(), "輪郭は変わらない")
        self.assertLess(np.abs(w[150:300, 359:365] - h[150:300, 359:365]).max(), 1, "奥の目の横の輪郭線を欠かさない")
        self.assertGreater(h[222, 274, :3].sum(), 450, "もとの目は消えている")
        # 2 回目は何もしない
        self.assertIn("合成した 0", self.run_("faces")[1])
        # 描いた絵では取り込まない
        arts["normal"].save(self.src / f"{n}yawn.png")
        self.assertIn("取り込みのときに合成する", self.run_("check", self.src)[1])
        (self.src / f"{n}yawn.png").unlink()
        # 材料を入れ替えたら、作り直す（忘れない）
        before = (a.FINAL / f"{n}sithappy.webp").read_bytes()
        self.face_art(low, [(200, 295, 15, 16), (299, 295, 15, 16)], mouth=True).save(self.src / f"{n}sit.png")
        self.assertEqual(self.run_("import", self.src, "--replace")[1].count("  合成  "), 3)
        self.assertNotEqual((a.FINAL / f"{n}sithappy.webp").read_bytes(), before)
        # 材料を外すと、まちがいに出る → faces で片づく
        self.run_("remove", f"{n}sit.webp")
        self.assertEqual(sum("もとの絵がない" in x for x in a.problems()), 3)
        self.run_("faces")
        self.assertEqual((a.problems(), len(self.files())), ([], 11))

    def test_smile_and_sulky(self):
        """笑顔・不満・怒り（報告書 130）：歩き・座りにも移る。体・輪郭・ほおは変わらない"""
        import numpy as np

        n = "sanpodori__child__base__"
        front, side = [(225, 228), (250, 205), (275, 228)], [(296, 228), (308, 212), (326, 228)]
        low = [(225, 308), (250, 285), (275, 308)]
        opened = [(202, 214, 14, 15), (297, 214, 14, 15)]
        walk = [(274, 216, 15, 15), (346, 210, 7, 12)]
        dark = (60, 40, 30, 255)
        arts = {
            "normal": self.face_art(front, opened),
            "smile": self.face_art(front, [(202, 210, 19, 5), (297, 210, 19, 5)]),
            "sulky": self.face_art(front, [(202, 219, 14, 10), (297, 219, 14, 10)]),
            "angry": self.face_art(front, opened),
            "sleep": self.face_art(front, [(202, 214, 18, 4), (297, 214, 18, 4)]),
            "walk": self.face_art(side, walk, edge=362),
            "walk2": self.face_art(side, walk, edge=362),
            "sit": self.face_art(low, [(200, 295, 15, 16), (299, 295, 15, 16)]),
        }
        arts["walk2"].putpixel((250, 420), (1, 2, 3, 255))
        for x in (202, 297):
            ImageDraw.Draw(arts["sulky"]).line((x - 20, 194, x + 20, 194), fill=dark, width=4)  # 目からはなれた まゆ
            s = 1 if x < 250 else -1
            ImageDraw.Draw(arts["angry"]).line((x - 16 * s, 188, x + 16 * s, 198), fill=dark, width=5)
        for x, im in arts.items():
            im.save(self.src / f"{n}{x}.png")
        code, out = self.run_("import", self.src)
        made = {p.stem.split("__")[-1] for p in a.FINAL.glob("*.webp")} - set(arts)
        self.assertEqual(code, 0, out)
        for pose in ("walk", "walk2", "sit"):
            self.assertLessEqual({pose + x for x in ("smile", "sulky", "angry")}, made)
        self.assertLessEqual({"sulkyblink", "sitsulkyblink"}, made)
        self.assertNotIn("sitdelighted", made, "もとの絵がない物は作らない")
        self.assertEqual(a.problems(), [])
        px = lambda x: np.array(Image.open(a.FINAL / f"{n}{x}.webp").convert("RGBA")).astype(int)
        for x in ("smile", "sulky", "angry", "sulkyblink"):
            self.assertTrue((px("normal")[..., 3] == px(x)[..., 3]).all(), "輪郭は変わらない")
            self.assertEqual(np.abs(px("normal") - px(x))[270:].max(), 0, "体は変わらない")
        self.assertGreater(px("walksmile")[222, 274, :3].sum(), 450, "もとの目は消えている")
        blink = px("sulkyblink")
        self.assertLess(blink[194, 202, :3].sum(), 300, "まばたきしても、まゆは残る")
        self.assertGreater(blink[226, 202, :3].sum(), 450, "開いた目は消えている")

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

    def test_items(self):
        names = a.item_names()
        self.assertEqual((len(names), len(set(names))), (15, 15))
        self.assertIn("treasure__fairy__moon_flower", names)
        self.assertIn("keepsake__first_eggshell", names)

        def draw(name, box, size=1254, mode="RGBA"):
            im = Image.new(mode, (size, size))
            ImageDraw.Draw(im).ellipse(box, fill=(200, 120, 60, 255)[: len(mode)])
            im.save(self.src / f"{name}.png")

        draw(names[0], (100, 300, 700, 1100))  # かたよっていて、小さめ
        code, out = self.run_("items", self.src)
        self.assertEqual(code, 0)
        self.assertIn("まだない 14", out)
        self.assertFalse(a.ITEMS.exists(), "調べるだけのときは書かない")
        self.assertEqual(self.run_("items", self.src, "--write")[0], 0)
        im = Image.open(a.ITEMS / f"{names[0]}.webp")
        self.assertEqual((im.size, im.mode), ((384, 384), "RGBA"))
        x0, y0, x1, y1 = a.bbox(im)
        self.assertLessEqual(abs((x0 + x1) - 384), 3)  # まん中・まわりを 10% 空ける
        self.assertLessEqual(abs((y1 - y0) - 307), 3)
        self.assertEqual(a.item_problems(), [])
        # だめな物が 1 つでもあれば、良い物も書かない
        draw(names[1], (100, 100, 900, 900))
        for bad in (lambda: draw("treasure__fairy__nobody", (9, 9, 900, 900)), lambda: draw(names[2], (9, 9, 500, 500), 512), lambda: draw(names[2], (99, 99, 900, 900), mode="RGB")):
            bad()
            self.assertEqual(self.run_("items", self.src, "--write")[0], 1)
            self.assertEqual(len(a.item_load()["items"]), 1)
            for f in ("treasure__fairy__nobody", names[2]):
                (self.src / f"{f}.png").unlink(missing_ok=True)
        (a.ITEMS / "extra.webp").write_bytes(b"x")
        self.assertEqual(len(a.item_problems()), 1)
        with self.assertRaises(SystemExit):
            self.run_("items", a.ROOT / "assets")

    def test_dream_needs_normal_and_big_originals(self):
        self.put("fairy__smile.png", art(1254))
        ng, packed, _, _ = a.dream_form(self.src, "fairy")
        self.assertIn("fairy：normal がない", ng)
        self.assertEqual(packed, {})
        self.put("fairy__normal.png", art(512))
        ng, _, _, _ = a.dream_form(self.src, "fairy")
        self.assertTrue(any("1024 より小さい" in x for x in ng))
        # ほかの種族の取り込み方では入れない（体のずれが残るため）
        with self.assertRaises(SystemExit):
            self.run_("dream", a.ROOT / "assets")

    def test_calm_keeps_same_pixels_same(self):
        x, y = art(64, color=(201, 98, 33)), art(64, color=(201, 98, 33))
        y.putpixel((32, 40), (0, 0, 0, 255))
        differ = (a.np.array(a.calm(x)) != a.np.array(a.calm(y))).any(2)
        self.assertEqual(int(differ.sum()), 1)
        gap = abs(a.np.array(a.calm(x)).astype(int) - a.np.array(x).astype(int))[..., :3]
        self.assertLessEqual(int(gap[a.np.array(x)[..., 3] > 0].max()), 2)

    def test_refuses_source_inside_repo(self):
        with self.assertRaises(SystemExit):
            self.run_("check", a.ROOT / "assets" / "pets")


if __name__ == "__main__":
    unittest.main()
