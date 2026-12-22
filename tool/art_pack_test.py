"""art_pack.py の確認：  python tool/art_pack_test.py"""

import contextlib
import io
import json
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import art_pack as a  # noqa: E402


class ArtPack(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = Path(t.name)
        old = a.ROOT
        self.addCleanup(lambda: setattr(a, "ROOT", old))
        a.ROOT = self.tmp / "repo"
        (a.ROOT / "tool").mkdir(parents=True)
        for d, key, names in ((a.DIRS[0], "images", ["x.webp", "y.webp"]), (a.DIRS[1], "scenes", ["h.webp"])):
            (a.ROOT / d).mkdir(parents=True)
            (a.ROOT / d / ".gitkeep").touch()
            rows = []
            for n in names:
                (a.ROOT / d / n).write_bytes(n.encode())
                rows.append({"file": n, "sha256": a.sha(n.encode())})
            (a.ROOT / d / "manifest.json").write_text(json.dumps({key: rows}))
        (a.ROOT / a.DIRS[2]).mkdir()  # 思い出の品は、届くまで空のフォルダ
        (a.ROOT / a.DIRS[2] / ".gitkeep").touch()
        self.assertEqual(self.run_("lock")[0], 0)

    def run_(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = a.main([str(x) for x in args])
        return code, out.getvalue()

    def test_verify(self):
        self.assertEqual(self.run_("verify")[0], 0)
        x = a.ROOT / a.DIRS[0] / "x.webp"
        x.write_bytes(b"old")  # 枚数は同じで中身だけ違う
        self.assertIn("中身が違う", self.run_("verify")[1])
        x.rename(x.with_name("z.webp"))  # 枚数は同じで名前が違う
        code, out = self.run_("verify")
        self.assertEqual(code, 1)
        self.assertIn("x.webp：ない", out)
        self.assertIn("z.webp：一覧にない", out)

    def test_copy_forgotten(self):
        for d in a.DIRS:
            for p in (a.ROOT / d).iterdir():
                p.unlink()
        code, out = self.run_("verify")
        self.assertEqual(code, 1)
        self.assertIn("キャラクター 0/2 枚・背景 0/1 枚", out)

    def test_items(self):
        d = a.ROOT / a.DIRS[2]  # 届くまでは 1 枚もなくてよい（setUp）
        self.assertEqual(self.run_("verify")[0], 0)
        (d / "t.webp").write_bytes(b"t")
        self.assertIn("manifest.json：ない", self.run_("verify")[1])
        (d / "manifest.json").write_text(json.dumps({"items": [{"file": "t.webp", "sha256": a.sha(b"t")}]}))
        self.assertEqual(self.run_("verify")[0], 1, "一覧を更新するまでは通さない")
        self.assertEqual(self.run_("lock")[0], 0)
        self.assertIn("思い出の品 1/1 枚", self.run_("verify")[1])
        for p in d.iterdir():
            p.unlink()
        self.assertEqual(self.run_("verify")[0], 1, "取り込んだあとに忘れたら通さない")

    def test_lock_refuses_mismatched_manifest(self):
        (a.ROOT / a.DIRS[1] / "h.webp").write_bytes(b"new")
        before = (a.ROOT / a.LOCK).read_bytes()
        self.assertEqual(self.run_("lock")[0], 1)
        self.assertEqual((a.ROOT / a.LOCK).read_bytes(), before)

    def test_pack_and_unpack(self):
        z = self.tmp / "art.zip"
        self.assertEqual(self.run_("pack", z)[0], 0)
        with self.assertRaises(SystemExit):
            self.run_("pack", a.ROOT / "art.zip")
        good = a.on_disk()
        for n in good:
            (a.ROOT / n).unlink()
        self.assertEqual(self.run_("unpack", z)[0], 0)
        self.assertEqual(a.on_disk(), good)
        # 壊れた ZIP では、手元を変えない。外へ書こうとする名前も同じ
        for name, data in (("assets/pets_final/x.webp", b"bad"), ("../evil.txt", b"x")):
            bad = self.tmp / "bad.zip"
            with zipfile.ZipFile(bad, "w") as f:
                for n, d in {**good, name: data}.items():
                    f.writestr(n, d)
            self.assertEqual(self.run_("unpack", bad)[0], 1)
            self.assertEqual(a.on_disk(), good)
        self.assertFalse((self.tmp / "evil.txt").exists())


if __name__ == "__main__":
    unittest.main()
