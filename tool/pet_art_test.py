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

    def test_refuses_source_inside_repo(self):
        with self.assertRaises(SystemExit):
            self.run_("check", a.ROOT / "assets" / "pets")


if __name__ == "__main__":
    unittest.main()
