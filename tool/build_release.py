"""配布用のファイルを、確認 → clean → ビルド → 中身の検査まで続けて作る（報告書 117）。

  python tool/build_release.py ipa --internal --build-number 21        内部テスト（TestFlight）用
  python tool/build_release.py appbundle --production --build-number 21  正式公開用
  python tool/build_release.py ipa --internal --check-only              ビルドせずに、始められるかだけ調べる

- 正式素材がそろっていない、変更が未コミット・未 push なら、ビルドを始めない
- できたファイルの検査が NG なら、名前の後ろに .NG を付ける（まちがって配らないため）
- アップロード・公開はしない
"""

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = {
    "ipa": "build/ios/ipa/*.ipa",
    "appbundle": "build/app/outputs/bundle/release/*.aab",
    "apk": "build/app/outputs/flutter-apk/app-release.apk",
}
# 開発 PC で flutter が書きかえる、iOS・Android に関係しない場所
GENERATED = ("linux/", "macos/", "windows/")


def git(*args):
    r = subprocess.run(["git", "-c", "core.quotepath=false", *args], cwd=ROOT, capture_output=True, text=True, encoding="utf-8")
    return r.stdout.rstrip("\n") if r.returncode == 0 else None


def git_problems(status, head, upstream):
    """ビルドを始めてはいけない理由（なければ空）"""
    if status is None or not head:
        return ["Git の状態を調べられない"]
    out = []
    changed = [x[3:] for x in status.splitlines() if not x[3:].startswith(GENERATED) and not x.endswith(".DS_Store")]
    if changed:
        out.append(f"コミットしていない変更がある：{changed}")
    if not upstream:
        out.append("リモートの枝と結び付いていない（git push -u してから）")
    elif head != upstream:
        out.append(f"手元 {head[:7]} とリモート {upstream[:7]} がちがう（git pull か push をしてから）")
    return out


def flutter():
    fvm = shutil.which("fvm")
    return [fvm, "flutter"] if fvm else [shutil.which("flutter") or "flutter"]


def run(cmd):
    print(f"\n> {' '.join(map(str, cmd))}", flush=True)
    return subprocess.run([str(x) for x in cmd], cwd=ROOT).returncode


def check(*args):
    return run([sys.executable, ROOT / "tool/check_release.py", *args])


def main(argv=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("target", choices=OUT)
    kind = p.add_mutually_exclusive_group(required=True)
    kind.add_argument("--internal", action="store_true")
    kind.add_argument("--production", action="store_true")
    p.add_argument("--build-number", type=int)
    p.add_argument("--check-only", action="store_true")
    a = p.parse_args(argv)
    if not a.build_number and not a.check_only:
        p.error("--build-number を付ける（ストアで使った最大の番号より大きい数）")

    if git("fetch", "--quiet") is None:
        print("リモートの最新を確かめられない（通信か認証）。ビルドは始めない")
        return 1
    print(f"枝：{git('branch', '--show-current')}　コミット：{git('log', '-1', '--format=%h %s')}")
    bad = git_problems(git("status", "--porcelain"), git("rev-parse", "HEAD"), git("rev-parse", "@{u}"))
    for x in bad:
        print(f"  NG    {x}")
    # 公開用は、広告・音源もそろっていなければ始めない
    if check(*(["--pets"] if a.internal else [])) or bad:
        print("\nビルドは始めていない。上の NG を直してからやり直す")
        return 1
    if a.check_only:
        print("\nビルドを始められる")
        return 0

    define = ["--dart-define=WALKPET_INTERNAL_TEST=true"] if a.internal else []
    for args in (["clean"], ["pub", "get"], ["build", a.target, "--release", f"--build-number={a.build_number}", *define]):
        if run([*flutter(), *args]):
            print("\n失敗した。できあがったファイルは使わない")
            return 1
    files = sorted(ROOT.glob(OUT[a.target]))
    if len(files) != 1:
        print(f"\nできあがったファイルが 1 つではない：{files}")
        return 1
    if check("--artifact", files[0], *(["--internal"] if a.internal else [])):
        ng = files[0].with_name(files[0].name + ".NG")
        files[0].replace(ng)
        print(f"\n検査が NG。配布しない：{ng}")
        return 1
    print(f"\nできた（{'内部テスト用。公開に使わない' if a.internal else '正式公開用'}）：{files[0]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
