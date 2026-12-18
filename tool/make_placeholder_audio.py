"""仮の BGM・SE を作る（Phase 4c）。

正式音源（Suno など）が届くまでの確認用。外部の素材は使わず、この場で正弦波から合成する
（利用条件の心配がない自作の音）。出力は assets/audio/*.wav（.gitignore で除外。リポジトリには入れない）。
正式音源（同じ名前の .m4a）を置けば、アプリはそちらを優先する。

使い方:  python tool/make_placeholder_audio.py
"""

import json
import math
import os
import struct
import sys
import wave

RATE = 22050
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "audio")

# ド・レ・ミ・ソ・ラ（やさしい五音音階）
C4, D4, E4, G4, A4, C5, D5, E5 = 261.63, 293.66, 329.63, 392.00, 440.00, 523.25, 587.33, 659.25


def tone(freq, dur, vol=0.25, attack=0.01, decay=None, harmonics=(1.0, 0.3, 0.1)):
    """木琴のような、すぐに減っていく音"""
    n = int(RATE * dur)
    decay = decay or dur
    out = []
    for i in range(n):
        t = i / RATE
        env = min(1.0, t / attack) * math.exp(-3.0 * t / decay)
        s = sum(a * math.sin(2 * math.pi * freq * (k + 1) * t) for k, a in enumerate(harmonics))
        out.append(vol * env * s / sum(harmonics))
    return out


def mix_at(buf, start, samples):
    i0 = int(start * RATE)
    need = i0 + len(samples) - len(buf)
    if need > 0:
        buf.extend([0.0] * need)
    for i, s in enumerate(samples):
        buf[i0 + i] += s


def melody(notes, beat, bass=None, total_beats=None, vol=0.22):
    """notes: (拍, 周波数, 長さ拍) の並び。ループのつなぎ目は無音に近づける"""
    total = (total_beats or max(b + l for b, _, l in notes)) * beat
    buf = [0.0] * int(RATE * total)
    for b, f, l in notes:
        mix_at(buf, b * beat, tone(f, l * beat * 1.6, vol=vol, decay=l * beat))
    for b, f, l in bass or []:
        mix_at(buf, b * beat, tone(f / 2, l * beat, vol=vol * 0.6, decay=l * beat * 1.5, harmonics=(1.0,)))
    buf = buf[: int(RATE * total)]
    # 最後の 0.05 秒で 0 に（ループで「ぷつっ」と鳴らない）
    fade = int(RATE * 0.05)
    for i in range(fade):
        buf[-1 - i] *= i / fade
    return buf


def write(name, samples):
    if os.path.exists(os.path.join(OUT, name + ".m4a")):
        print(f"{name}: m4a があるので作らない（2 つとも同梱されてしまうため）")
        return
    with open(os.path.join(os.path.dirname(__file__), "audio_sources.json"), encoding="utf-8") as f:
        status = next((s["status"] for s in json.load(f)["sounds"] if s["name"] == name), "placeholder")
    if status in ("candidate", "final"):
        print(f"{name}: 台帳では {status} なので作らない（仮の音で上書きしないため）")
        return
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, name + ".wav")
    peak = max(1e-9, max(abs(s) for s in samples))
    scale = min(1.0, 0.9 / peak)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(s * scale * 32767)) for s in samples))
    print(f"{path}  {os.path.getsize(path) // 1024} KB")


def main():
    beat = 60 / 92  # ゆったり 92 BPM
    home = [(0, E4, 1), (1, G4, 1), (2, A4, 2), (4, G4, 1), (5, E4, 1), (6, D4, 2),
            (8, C4, 1), (9, D4, 1), (10, E4, 1), (11, G4, 1), (12, E4, 2), (14, D4, 2)]
    home_bass = [(0, C4, 4), (4, A4 / 2, 4), (8, D4, 4), (12, G4 / 2, 4)]
    write("bgm_home", melody(home, beat, home_bass, 16))

    beat_n = 60 / 72
    night = [(0, C5, 2), (2, A4, 2), (4, G4, 4), (8, E4, 2), (10, D4, 2), (12, C4, 4)]
    # 夜の曲は、あると夜のホームで必ず使われる。仮の音で昼の曲をさえぎらないよう、頼まれたときだけ作る
    if "--night" in sys.argv:
        write("bgm_home_night", melody(night, beat_n, [(0, C4, 8), (8, A4 / 2, 8)], 16, vol=0.15))

    beat_i = 60 / 100
    island = [(0, G4, 1), (1, A4, 1), (2, C5, 1), (3, D5, 1), (4, E5, 2), (6, D5, 2),
              (8, C5, 1), (9, A4, 1), (10, G4, 2), (12, A4, 1), (13, C5, 1), (14, D5, 2)]
    write("bgm_island", melody(island, beat_i, [(0, G4 / 2, 4), (4, C4, 4), (8, A4 / 2, 4), (12, D4, 4)], 16))

    write("bgm_evolve", melody([(0, C5, 1), (0.5, E5, 1), (1, G4 * 2, 1), (1.5, C5 * 2, 3)], 0.25, total_beats=6))

    write("se_tap", tone(E5 * 2, 0.08, vol=0.3, decay=0.05))
    write("se_feed", melody([(0, G4, 1), (1, C5, 1.5)], 0.09, total_beats=3))
    write("se_love", melody([(0, C5, 1), (1, E5, 1), (2, G4 * 2, 2)], 0.08, total_beats=5))
    write("se_reward", melody([(0, G4, 1), (1, C5, 1), (2, E5, 1), (3, C5 * 2, 3)], 0.09, total_beats=7))
    write("se_pet", tone(A4 * 2, 0.15, vol=0.25, decay=0.1))
    write("se_area_open", melody([(0, C5, 2), (2, G4, 2), (4, C5 * 2, 4)], 0.1, total_beats=9))
    write("se_hatch", melody([(0, E5, 1), (1, G4 * 2, 2)], 0.08, total_beats=4))


if __name__ == "__main__":
    main()
