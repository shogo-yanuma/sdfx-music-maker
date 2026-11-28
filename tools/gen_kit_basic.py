"""検証用の簡易ドラムキット（＋音程付きの音源1つ）を合成して WAV で書き出す。

外部素材を使わずに数式だけで作っているので、ライセンス上の制約はない（CC0 扱い）。
本格的な音色のフリー素材に差し替えるまでのつなぎ。

    python tools/gen_kit_basic.py            # samples/kit_basic/ に出力
"""

import math
import random
import struct
import sys
import wave
from pathlib import Path

RATE = 44100


def write_wav(path: Path, samples: list[float]) -> None:
    peak = max(1e-9, max(abs(s) for s in samples))
    gain = 0.89 / peak  # -1dBFS 程度に正規化
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1.0, min(1.0, s * gain)) * 32767)) for s in samples))


def env_exp(t: float, decay: float) -> float:
    return math.exp(-t / decay)


def attack(i: int, n: int = 32) -> float:
    """クリック防止の短いフェードイン"""
    return min(1.0, i / n)


def kick() -> list[float]:
    n = int(RATE * 0.45)
    out, phase = [], 0.0
    for i in range(n):
        t = i / RATE
        freq = 45 + 110 * math.exp(-t / 0.035)
        phase += 2 * math.pi * freq / RATE
        click = math.exp(-t / 0.002) * 0.4
        out.append((math.sin(phase) * env_exp(t, 0.16) + click) * attack(i, 8))
    return out


def snare(rng: random.Random) -> list[float]:
    n = int(RATE * 0.3)
    out, phase, lp = [], 0.0, 0.0
    for i in range(n):
        t = i / RATE
        phase += 2 * math.pi * (185 + 40 * math.exp(-t / 0.01)) / RATE
        noise = rng.uniform(-1, 1)
        lp += 0.6 * (noise - lp)
        body = math.sin(phase) * env_exp(t, 0.05) * 0.7
        out.append((body + lp * env_exp(t, 0.09)) * attack(i, 8))
    return out


def clap(rng: random.Random) -> list[float]:
    n = int(RATE * 0.35)
    out, lp, prev = [], 0.0, 0.0
    bursts = [0.0, 0.011, 0.022, 0.034]
    for i in range(n):
        t = i / RATE
        e = sum(math.exp(-(t - b) / 0.006) for b in bursts if t >= b) * 0.5
        e += math.exp(-max(0.0, t - 0.034) / 0.12) * (t >= 0.034) * 0.6
        noise = rng.uniform(-1, 1)
        lp += 0.35 * (noise - lp)  # 簡易バンドパス（LP した後に 1次 HP）
        bp = lp - prev
        prev = lp
        out.append(bp * e * attack(i, 8))
    return out


def hihat(rng: random.Random, decay: float, length: float) -> list[float]:
    n = int(RATE * length)
    out, prev = [], 0.0
    ratios = [2.0, 3.0, 4.16, 5.43, 6.79, 8.21]  # 金属的な非整数倍音
    phases = [0.0] * len(ratios)
    for i in range(n):
        t = i / RATE
        metal = 0.0
        for k, r in enumerate(ratios):
            phases[k] += 2 * math.pi * 400 * r / RATE
            metal += 1.0 if math.sin(phases[k]) > 0 else -1.0
        x = metal / len(ratios) * 0.5 + rng.uniform(-1, 1) * 0.5
        hp = x - prev  # 1次ハイパス
        prev = x
        out.append(hp * env_exp(t, decay) * attack(i, 8))
    return out


def tom() -> list[float]:
    n = int(RATE * 0.4)
    out, phase = [], 0.0
    for i in range(n):
        t = i / RATE
        phase += 2 * math.pi * (110 + 60 * math.exp(-t / 0.05)) / RATE
        out.append(math.sin(phase) * env_exp(t, 0.14) * attack(i, 8))
    return out


def rim() -> list[float]:
    n = int(RATE * 0.08)
    out = []
    for i in range(n):
        t = i / RATE
        s = math.sin(2 * math.pi * 1700 * t) * 0.6 + math.sin(2 * math.pi * 820 * t) * 0.4
        out.append(s * env_exp(t, 0.012) * attack(i, 4))
    return out


def pluck_c4() -> list[float]:
    """C4(MIDI 60) を原音にした、音程付きの検証用音源。ノコギリ波＋減衰"""
    n = int(RATE * 1.2)
    f = 261.6256
    out = []
    for i in range(n):
        t = i / RATE
        s = sum(math.sin(2 * math.pi * f * h * t) / h * math.exp(-t * h * 1.5) for h in range(1, 12))
        out.append(s * env_exp(t, 0.5) * attack(i, 32))
    return out


def main() -> int:
    out_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "samples" / "kit_basic"
    out_dir.mkdir(parents=True, exist_ok=True)
    rng = random.Random(1234)  # 毎回同じ音になるよう固定
    kit = {
        "kick.wav": kick(),
        "snare.wav": snare(rng),
        "clap.wav": clap(rng),
        "hat_closed.wav": hihat(rng, 0.025, 0.12),
        "hat_open.wav": hihat(rng, 0.18, 0.6),
        "tom.wav": tom(),
        "rim.wav": rim(),
        "pluck_c4.wav": pluck_c4(),
    }
    for name, data in kit.items():
        write_wav(out_dir / name, data)
        print(f"wrote {out_dir / name} ({len(data) / RATE:.2f}s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
