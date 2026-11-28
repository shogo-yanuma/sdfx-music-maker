"""外部のサンプル（WAV）を同梱用に整える。

- 16bit に変換（チャンネル数・サンプルレートはそのまま）
- 先頭と末尾の無音を切り、末尾に短いフェードアウトを付ける
- 長すぎるものは max_sec で切ってフェードアウト
- ピークを -1dBFS に正規化
- --detect-pitch を付けると基本周波数を推定して MIDI 番号を表示する（原音の鍵盤の確認用）

    python -I tools/import_samples.py SRC.wav DST.wav [--max-sec 6] [--detect-pitch]
"""

import argparse
import math
import struct
import sys
import wave


def read_wav(path: str) -> tuple[list[list[float]], int]:
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise ValueError("not a WAV file")
    pos, fmt, raw = 12, None, None
    while pos + 8 <= len(data):
        cid, size = data[pos:pos + 4], struct.unpack("<I", data[pos + 4:pos + 8])[0]
        body = data[pos + 8:pos + 8 + size]
        if cid == b"fmt ":
            fmt = struct.unpack("<HHIIHH", body[:16])
        elif cid == b"data":
            raw = body
        pos += 8 + size + (size & 1)
    if fmt is None or raw is None:
        raise ValueError("missing fmt/data")
    tag, ch, rate, _, _, bits = fmt
    if tag not in (1, 0xFFFE) or bits not in (16, 24):
        raise ValueError(f"unsupported format tag={tag} bits={bits}")
    bps = bits // 8
    n = len(raw) // (bps * ch)
    chans = [[0.0] * n for _ in range(ch)]
    for i in range(n):
        for c in range(ch):
            o = (i * ch + c) * bps
            if bits == 16:
                v = struct.unpack_from("<h", raw, o)[0] / 32768.0
            else:
                b = raw[o:o + 3]
                v = int.from_bytes(b, "little", signed=True) / 8388608.0
            chans[c][i] = v
    return chans, rate


def write_wav(path: str, chans: list[list[float]], rate: int) -> None:
    n = len(chans[0])
    out = bytearray()
    for i in range(n):
        for c in chans:
            out += struct.pack("<h", int(max(-1.0, min(1.0, c[i])) * 32767))
    with wave.open(path, "wb") as w:
        w.setnchannels(len(chans))
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(bytes(out))


def detect_midi(mono: list[float], rate: int) -> float:
    """YIN 法で基本周波数を推定する（アタック直後の 80ms 以降を使う）。
    自己相関の最大ピークを取る方法は打楽器系の音でオクターブを誤りやすかったため。"""
    start = int(rate * 0.08)
    w = 2048
    seg = mono[start:start + w * 2]
    if len(seg) < w * 2:
        seg = (mono + [0.0] * (w * 2))[:w * 2]
    max_tau = min(w, int(rate / 30))
    d = [0.0] * max_tau
    for tau in range(1, max_tau):
        s = 0.0
        for i in range(w):
            diff = seg[i] - seg[i + tau]
            s += diff * diff
        d[tau] = s
    # 累積平均で正規化
    cmnd = [1.0] * max_tau
    running = 0.0
    for tau in range(1, max_tau):
        running += d[tau]
        cmnd[tau] = d[tau] * tau / running if running > 0 else 1.0
    tau = 0
    for t in range(int(rate / 4000), max_tau - 1):
        if cmnd[t] < 0.15:
            while t + 1 < max_tau and cmnd[t + 1] < cmnd[t]:
                t += 1
            tau = t
            break
    if tau == 0:
        tau = min(range(int(rate / 4000), max_tau), key=lambda t: cmnd[t])
    a, b, c = cmnd[tau - 1], cmnd[tau], cmnd[tau + 1] if tau + 1 < max_tau else cmnd[tau]
    denom = a - 2 * b + c
    frac = 0.5 * (a - c) / denom if denom != 0 else 0.0
    freq = rate / (tau + frac)
    return 69 + 12 * math.log2(freq / 440.0)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--max-sec", type=float, default=6.0)
    ap.add_argument("--detect-pitch", action="store_true")
    args = ap.parse_args()

    chans, rate = read_wav(args.src)
    n = len(chans[0])
    amp = [max(abs(c[i]) for c in chans) for i in range(n)]
    thresh = 10 ** (-60 / 20)
    first = next((i for i in range(n) if amp[i] > thresh), 0)
    last = next((i for i in range(n - 1, -1, -1) if amp[i] > thresh), n - 1)
    first = max(0, first - int(rate * 0.001))  # アタックの直前 1ms は残す
    end = min(last + 1, first + int(rate * args.max_sec))
    chans = [c[first:end] for c in chans]
    n = len(chans[0])

    fade = min(n, int(rate * (0.3 if end < last + 1 else 0.01)))
    for c in chans:
        for i in range(fade):
            c[n - fade + i] *= 1.0 - (i + 1) / fade

    peak = max(max(abs(x) for x in c) for c in chans) or 1.0
    g = 10 ** (-1 / 20) / peak
    chans = [[x * g for x in c] for c in chans]
    write_wav(args.dst, chans, rate)

    info = f"{args.dst}: {len(chans)}ch {rate}Hz {n / rate:.2f}s"
    if args.detect_pitch:
        mono = [sum(c[i] for c in chans) / len(chans) for i in range(n)]
        info += f"  pitch~MIDI {detect_midi(mono, rate):.2f}"
    print(info)
    return 0


if __name__ == "__main__":
    sys.exit(main())
