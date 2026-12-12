"""仮素材の「ねむり」の絵（目を閉じた絵）を、いまの仮素材から作る（Phase 4o）。

normal の絵の目を、まわりの色でぬりつぶし、閉じた目の線をかくだけ。正式素材が届いたら、
同じファイル名で置きかえて manifest の status を final にする（このスクリプトは final に触らない）。

    python tool/make_sleep_placeholder.py
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "assets/pets/manifest.json"

# 狼男・小人の仮素材は、normal がもともと目を閉じた笑顔なので作らない（normal で代わりになる）。
# 400 px に縮めたときの、左右の目の中心と、ぬりつぶす大きさ（横・縦の半径。目ごとに変えるときは中心の後ろに書く）
EYES = {
    "sanpodori/sanpodori__baby__base": ((147, 166), (251, 166), 17, 19),
    "sanpodori/sanpodori__adult__tabi": ((110, 177), (198, 175), 15, 20),
    "sanpodori/sanpodori__adult__genki": ((232, 124, 14, 13), (284, 122, 9, 9), 9, 9),
    "ashipo/ashipo__child__base": ((142, 204), (233, 204), 18, 24),
    "arukinoko/arukinoko__child__base": ((146, 194), (228, 194), 14, 19),
    "pokke/pokke__child__base": ((132, 158), (218, 158), 15, 19),
    "koromichi/koromichi__child__base": ((138, 239), (235, 239), 16, 20),
    "mofuashi/mofuashi__child__base": ((143, 214), (228, 214), 19, 14),
    "yomichiboshi/yomichiboshi__child__base": ((176, 213), (257, 212), 15, 19),
    "chizurin/chizurin__child__base": ((172, 183), (256, 186), 18, 19),
    "fairy/fairy__child__base": ((160, 203), (215, 201), 14, 10),
    "_forms/fairy_": ((170, 128), (228, 128), 14, 13),
    "_forms/werewolf_": ((137, 132), (202, 132), 16, 16),
}
LIGHT_LINE = {"yomichiboshi/yomichiboshi__child__base"}  # からだが暗い子は、明るい線


# 目のすぐ横に輪かく線がある子は、なめらかに埋めると線の色がにじむので、
# この位置の色 1 色でぬる（くちばしのオレンジは残す）
FLAT = {"sanpodori/sanpodori__adult__genki": (250, 106)}


def fill(px, mask, flat=None):
    """[mask] の中を、まわりの色でなめらかに埋める"""
    if flat:
        keep = px[..., 0].astype(int) - px[..., 2] > 90
        px[mask & ~keep, :3] = px[flat[1], flat[0], :3]
        return
    ys, xs = np.where(mask)
    y0, y1, x0, x1 = ys.min() - 2, ys.max() + 3, xs.min() - 2, xs.max() + 3
    a, m = px[y0:y1, x0:x1, :3].astype(float), mask[y0:y1, x0:x1]
    a[m] = np.median(a[~m], axis=0)
    for _ in range(600):
        p = np.pad(a, ((1, 1), (1, 1), (0, 0)), mode="edge")
        avg = (p[:-2, 1:-1] + p[2:, 1:-1] + p[1:-1, :-2] + p[1:-1, 2:]) / 4
        a[m] = avg[m]
    px[y0:y1, x0:x1, :3] = np.clip(a, 0, 255).astype(np.uint8)


def main():
    data = json.loads(MANIFEST.read_text(encoding="utf-8"))
    by_file = {e["file"]: e for e in data["images"]}
    for key, (left, right, rx, ry) in EYES.items():
        src = f"assets/pets/{key}__normal.webp" if "_forms" not in key else f"assets/pets/{key}_normal.webp"
        dst = src.replace("normal.webp", "sleep.webp")
        if by_file.get(dst, {}).get("status") == "final":
            continue
        im = Image.open(ROOT / src).convert("RGBA")
        s = im.width / 400
        px = np.array(im)
        yy, xx = np.mgrid[: im.height, : im.width]
        for cx, cy, *own in (left, right):
            ex, ey = own or (rx, ry)
            fill(px, ((xx - cx * s) / (ex * s)) ** 2 + ((yy - cy * s) / (ey * s)) ** 2 <= 1,
                 tuple(int(v * s) for v in FLAT[key]) if key in FLAT else None)
        # 線は 4 倍でかいて縮める（ぎざぎざを出さない）
        k = 4
        line = Image.new("RGBA", (im.width * k, im.height * k), (0, 0, 0, 0))
        d = ImageDraw.Draw(line)
        color = (255, 243, 200, 255) if key in LIGHT_LINE else (74, 38, 24, 255)
        r, w = min(rx, 14) * 0.95 * s * k, int(4.4 * s * k)
        for cx, cy, *_ in (left, right):
            x, y = cx * s * k, cy * s * k
            d.arc((x - r, y - r * 0.9, x + r, y + r * 0.7), 15, 165, fill=color, width=w)
        out = Image.alpha_composite(Image.fromarray(px), line.resize(im.size, Image.LANCZOS))
        out.save(ROOT / dst, "WEBP", quality=90, method=6)
        e = dict(by_file[src], file=dst, expression="sleep", status="prototype",
                 source=src, note="normal の目を閉じた仮の絵（tool/make_sleep_placeholder.py）。正式素材への差し替えが必要")
        if dst in by_file:
            by_file[dst].update(e)
        else:
            data["images"].append(e)
    with open(MANIFEST, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(data, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
