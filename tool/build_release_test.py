"""build_release.py の確認：  python tool/build_release_test.py"""

import contextlib
import io
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_release as b  # noqa: E402


class BuildRelease(unittest.TestCase):
    def test_git_problems(self):
        self.assertEqual(b.git_problems("", "a" * 40, "a" * 40), [])
        self.assertEqual(b.git_problems(" M macos/Flutter/x.swift\n?? .DS_Store", "a", "a"), [])
        self.assertEqual(len(b.git_problems(" M lib/main.dart", "a", "a")), 1)
        self.assertEqual(len(b.git_problems("", "a", "b")), 1)
        self.assertEqual(len(b.git_problems("", "a", None)), 1)
        self.assertEqual(len(b.git_problems(None, "a", "a")), 1)

    def go(self, *argv, pets=0, artifact=0, files=("a.ipa",)):
        """外のコマンドを置きかえて、実行した順を記録する"""
        import tempfile

        log, old = [], {k: getattr(b, k) for k in ("git", "run", "check", "ROOT")}
        with tempfile.TemporaryDirectory() as d:
            b.ROOT = Path(d)
            out = b.ROOT / "build/ios/ipa"
            b.git = lambda *a: {"fetch": "", "status": "", "rev-parse": "abc"}.get(a[0], "x")

            def run(cmd):
                log.append(next(x for x in cmd if x in ("clean", "pub", "build")))
                if log[-1] == "build":
                    log.append(" ".join(map(str, cmd)))
                    out.mkdir(parents=True)
                    for f in files:
                        (out / f).touch()
                return 0

            def check(*a):
                log.append(a[0] if a else "all")
                return artifact if "--artifact" in a else pets

            b.run, b.check = run, check
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    code = b.main(list(argv))
                return code, log, sorted(p.name for p in out.iterdir()) if out.exists() else []
            finally:
                for k, v in old.items():
                    setattr(b, k, v)

    def test_order(self):
        code, log, files = self.go("ipa", "--internal", "--build-number", "21")
        self.assertEqual((code, files), (0, ["a.ipa"]))
        self.assertEqual([x for x in log if " " not in x], ["--pets", "clean", "pub", "build", "--artifact"])
        self.assertIn("WALKPET_INTERNAL_TEST=true", log[4])
        # 公開用は全部を調べ、内部テストの指定を付けない
        _, log, _ = self.go("ipa", "--production", "--build-number", "21")
        self.assertEqual(log[0], "all")
        self.assertNotIn("INTERNAL", log[4])

    def test_stops(self):
        code, log, _ = self.go("ipa", "--internal", "--build-number", "21", pets=1)
        self.assertEqual((code, log), (1, ["--pets"]))  # 素材不足ならビルドしない
        code, _, files = self.go("ipa", "--internal", "--build-number", "21", artifact=1)
        self.assertEqual((code, files), (1, ["a.ipa.NG"]))


if __name__ == "__main__":
    unittest.main()
