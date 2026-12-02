"""アナログ風ドラムキット（808 / 909 タイプ）を合成して samples/analog_kit に書き出す。
実機の録音は使わず、アナログのドラムマシンでよく知られた作り方（音程が下がる正弦波・金属的な矩形波の束・
フィルターをかけたノイズ）で一から合成する。できた音は CC0 としてアプリに同梱する。
乱数の種は固定なので、何度実行しても同じ音になる。音を変えたら Godot で .import を keep にすること（CLAUDE.md）。
使い方: python tools/make_analog_kit.py   （numpy が必要）
"""
import math
import os
import struct

import numpy as np

RATE = 44100
OUT = os.path.join(os.path.dirname(__file__), "..", "samples", "analog_kit")
rng = np.random.default_rng(808909)


# ------------------------------------------------------------
# 部品
# ------------------------------------------------------------

def t_axis(sec):
    return np.arange(int(sec * RATE)) / RATE


def env_exp(t, tau):
    return np.exp(-t / tau)


def biquad(x, kind, freq, q=0.707):
    """RBJ のバイクアッド（lp / hp / bp）"""
    w0 = 2 * math.pi * freq / RATE
    alpha = math.sin(w0) / (2 * q)
    cw = math.cos(w0)
    if kind == "lp":
        b = [(1 - cw) / 2, 1 - cw, (1 - cw) / 2]
    elif kind == "hp":
        b = [(1 + cw) / 2, -(1 + cw), (1 + cw) / 2]
    else:  # bp（ピークが 0dB）
        b = [alpha, 0.0, -alpha]
    a = [1 + alpha, -2 * cw, 1 - alpha]
    b0, b1, b2 = b[0] / a[0], b[1] / a[0], b[2] / a[0]
    a1, a2 = a[1] / a[0], a[2] / a[0]
    y = np.zeros_like(x)
    x1 = x2 = y1 = y2 = 0.0
    xs = x.tolist()
    out = [0.0] * len(xs)
    for i, v in enumerate(xs):
        o = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1 = x1, v
        y2, y1 = y1, o
        out[i] = o
    y[:] = out
    return y


def sweep_sine(t, f_start, f_end, tau):
    """周波数が f_start から f_end へ指数的に下がる正弦波（位相は積分して連続に）"""
    f = f_end + (f_start - f_end) * np.exp(-t / tau)
    phase = 2 * math.pi * np.cumsum(f) / RATE
    return np.sin(phase)


def square(t, freq):
    return np.sign(np.sin(2 * math.pi * freq * t + rng.uniform(0, 2 * math.pi)))


def noise(n):
    return rng.uniform(-1, 1, n)


def soft_clip(x, drive):
    return np.tanh(x * drive) / math.tanh(drive)


def fade_out(x, ms=5):
    n = min(len(x), int(RATE * ms / 1000))
    x[-n:] *= np.linspace(1, 0, n)
    return x


def normalize(x, peak=0.89):
    m = np.max(np.abs(x))
    return x * (peak / m) if m > 0 else x


# アナログのハイハット・シンバルでよく使われる、半端な比の 6 つの矩形波
METAL = [205.3, 304.4, 369.6, 522.7, 540.0, 800.0]


def metal(t, scale=1.0):
    return sum(square(t, f * scale) for f in METAL) / len(METAL)


# ------------------------------------------------------------
# 808 タイプ
# ------------------------------------------------------------

def kick_808():
    t = t_axis(0.9)
    body = sweep_sine(t, 140, 50, 0.025) * env_exp(t, 0.22)
    click = biquad(noise(len(t)), "hp", 2000) * env_exp(t, 0.002) * 0.3
    return soft_clip(body + click, 1.3)


def bass_808():
    """長く伸びる 808 ベース（音程楽器として使う。G1 = 49Hz に合わせてある）"""
    t = t_axis(2.5)
    body = sweep_sine(t, 110, 49.0, 0.02) * env_exp(t, 0.9)
    click = biquad(noise(len(t)), "hp", 1500) * env_exp(t, 0.002) * 0.2
    return soft_clip(body + click, 1.8)


def snare_808():
    t = t_axis(0.5)
    tone = (np.sin(2 * math.pi * 185 * t) * env_exp(t, 0.05) * 0.8
            + np.sin(2 * math.pi * 330 * t) * env_exp(t, 0.035) * 0.5)
    snap = biquad(biquad(noise(len(t)), "hp", 1800), "lp", 9000) * env_exp(t, 0.07) * 0.9
    return tone + snap


def clap(bursts, spacing, tail_tau, center):
    t = t_axis(0.6)
    n = noise(len(t))
    e = np.zeros_like(t)
    for k in range(bursts):
        start = k * spacing
        e += np.where(t >= start, np.exp(-(t - start) / 0.006), 0) * (t >= start)
    tail_start = (bursts - 1) * spacing
    e += np.where(t >= tail_start, np.exp(-(t - tail_start) / tail_tau), 0) * 0.6
    x = biquad(n, "bp", center, 1.2) * e
    return biquad(x, "hp", 600)


def clap_808():
    return clap(4, 0.011, 0.11, 1100)


def hat_808(tau, sec):
    t = t_axis(sec)
    x = metal(t)
    x = biquad(biquad(x, "bp", 9000, 1.0), "hp", 6500)
    return x * env_exp(t, tau)


def cowbell_808():
    t = t_axis(0.6)
    x = square(t, 540) + square(t, 800)
    x = biquad(x, "bp", 2600, 2.0) + biquad(x, "bp", 800, 3.0) * 0.6
    e = 0.6 * env_exp(t, 0.015) + 0.4 * env_exp(t, 0.15)
    return x * e


def clave_808():
    t = t_axis(0.15)
    return np.sin(2 * math.pi * 2500 * t) * env_exp(t, 0.018)


def rim_808():
    t = t_axis(0.12)
    x = np.sin(2 * math.pi * 1700 * t) * env_exp(t, 0.006) + np.sin(2 * math.pi * 480 * t) * env_exp(t, 0.01) * 0.6
    return biquad(x, "hp", 300)


def tom_808():
    """タム（C3 に合わせてある。ピアノロールで高さを変えて使う）"""
    t = t_axis(0.8)
    f0 = 130.8
    x = sweep_sine(t, f0 * 1.35, f0, 0.04) * env_exp(t, 0.2)
    x += biquad(noise(len(t)), "bp", 600, 1.0) * env_exp(t, 0.01) * 0.15
    return x


def conga_808():
    t = t_axis(0.4)
    return sweep_sine(t, 420, 330, 0.01) * env_exp(t, 0.08)


# ------------------------------------------------------------
# 909 タイプ
# ------------------------------------------------------------

def kick_909():
    t = t_axis(0.6)
    body = sweep_sine(t, 320, 55, 0.012) * env_exp(t, 0.16)
    punch = biquad(noise(len(t)), "lp", 4000) * env_exp(t, 0.004) * 0.45
    return soft_clip(body * 1.1 + punch, 2.2)


def snare_909():
    t = t_axis(0.45)
    tone = (sweep_sine(t, 240, 190, 0.02) * env_exp(t, 0.04) * 0.7
            + np.sin(2 * math.pi * 345 * t) * env_exp(t, 0.03) * 0.4)
    snap = biquad(biquad(noise(len(t)), "hp", 1200), "lp", 12000) * env_exp(t, 0.11)
    return soft_clip(tone + snap * 1.1, 1.5)


def clap_909():
    return clap(4, 0.009, 0.16, 1400)


def hat_909(tau, sec):
    """909 のハイハットは粗いデジタルの録音だったので、ノイズを混ぜて少しビットを落とす"""
    t = t_axis(sec)
    x = metal(t, 1.6) * 0.6 + noise(len(t)) * 0.5
    x = biquad(biquad(x, "hp", 7500), "bp", 10500, 0.8)
    x = x * env_exp(t, tau)
    x = normalize(x, 1.0)
    return np.round(x * 32) / 32  # 6bit くらいのざらつき


def ride_909():
    t = t_axis(2.2)
    x = metal(t, 2.3) * 0.7 + noise(len(t)) * 0.25
    x = biquad(x, "hp", 5000)
    e = 0.5 * env_exp(t, 0.05) + 0.5 * env_exp(t, 0.9)
    return x * e


def crash_909():
    t = t_axis(2.5)
    x = metal(t, 1.9) * 0.5 + noise(len(t)) * 0.7
    x = biquad(biquad(x, "hp", 3500), "lp", 14000)
    e = env_exp(t, 0.7) * (1 - np.exp(-t / 0.002))
    return x * e


def rim_909():
    t = t_axis(0.1)
    x = np.sin(2 * math.pi * 1900 * t) * env_exp(t, 0.005) + biquad(noise(len(t)), "bp", 3000, 2.0) * env_exp(t, 0.004)
    return biquad(x, "hp", 400)


def tom_909():
    t = t_axis(0.7)
    f0 = 130.8
    x = sweep_sine(t, f0 * 1.6, f0, 0.03) * env_exp(t, 0.16)
    x += biquad(noise(len(t)), "lp", 3000) * env_exp(t, 0.006) * 0.3
    return soft_clip(x, 1.4)


# ------------------------------------------------------------
# 書き出し
# ------------------------------------------------------------

KIT = [
    # ファイル名, 関数, 音量（ピーク）
    ("808_kick.wav", kick_808, 0.89),
    ("808_bass.wav", bass_808, 0.89),
    ("808_snare.wav", snare_808, 0.8),
    ("808_clap.wav", clap_808, 0.8),
    ("808_hat_closed.wav", lambda: hat_808(0.035, 0.25), 0.55),
    ("808_hat_open.wav", lambda: hat_808(0.28, 1.0), 0.5),
    ("808_cowbell.wav", cowbell_808, 0.6),
    ("808_clave.wav", clave_808, 0.6),
    ("808_rim.wav", rim_808, 0.6),
    ("808_tom.wav", tom_808, 0.8),
    ("808_conga.wav", conga_808, 0.7),
    ("909_kick.wav", kick_909, 0.89),
    ("909_snare.wav", snare_909, 0.8),
    ("909_clap.wav", clap_909, 0.8),
    ("909_hat_closed.wav", lambda: hat_909(0.04, 0.25), 0.55),
    ("909_hat_open.wav", lambda: hat_909(0.3, 1.0), 0.5),
    ("909_ride.wav", ride_909, 0.5),
    ("909_crash.wav", crash_909, 0.55),
    ("909_rim.wav", rim_909, 0.6),
    ("909_tom.wav", tom_909, 0.8),
]

CFG = """; 原音の鍵盤・ワンショット・リリース（秒）。書かれていないものは C4・ワンショット
; tools/make_analog_kit.py が作る
[808_bass.wav]
root_key=31
one_shot=false
release=0.08

[808_tom.wav]
root_key=48

[909_tom.wav]
root_key=48
"""

README = """# analog_kit

808 / 909 タイプのアナログ風ドラムキット。`tools/make_analog_kit.py` で一から合成した音で、
実機の録音は使っていない。

ライセンス: CC0 1.0（パブリックドメイン）。自由に使い、配ってよい。

- 808_bass.wav は長く伸びる 808 ベース（G1 に合わせてある。ピアノロールで音程をつけて使う）
- 808_tom.wav / 909_tom.wav は C3 に合わせてある
"""


def write_wav(path, x):
    pcm = np.clip(np.round(x * 32767), -32768, 32767).astype("<i2").tobytes()
    with open(path, "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 36 + len(pcm)) + b"WAVE")
        f.write(b"fmt " + struct.pack("<IHHIIHH", 16, 1, 1, RATE, RATE * 2, 2, 16))
        f.write(b"data" + struct.pack("<I", len(pcm)) + pcm)


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, fn, peak in KIT:
        x = fade_out(normalize(fn().astype(np.float64), peak))
        write_wav(os.path.join(OUT, name), x)
        print(f"  {name}  {len(x) / RATE:.2f}s")
    with open(os.path.join(OUT, "samples.cfg"), "w", encoding="utf-8", newline="\n") as f:
        f.write(CFG)
    with open(os.path.join(OUT, "README.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write(README)
    print("作りました:", os.path.normpath(OUT))


if __name__ == "__main__":
    main()
