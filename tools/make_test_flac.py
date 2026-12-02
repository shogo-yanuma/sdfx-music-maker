"""テスト用の FLAC（tests/fixtures/sine_440_660.flac）を作る。
圧縮しない VERBATIM のサブフレームだけで書く最小の FLAC エンコーダー（外部ライブラリ不要）。
左 440Hz・右 660Hz、振幅 0.5、44.1kHz / 16bit、8820 フレーム（0.2 秒）。
使い方: python tools/make_test_flac.py
"""
import math, os, struct

RATE, FRAMES, BPS, BLOCK = 44100, 8820, 16, 4096
OUT = os.path.join(os.path.dirname(__file__), "..", "tests", "fixtures", "sine_440_660.flac")


def samples():
    left = [int(round(0.5 * math.sin(2 * math.pi * 440 * i / RATE) * 32767)) for i in range(FRAMES)]
    right = [int(round(0.5 * math.sin(2 * math.pi * 660 * i / RATE) * 32767)) for i in range(FRAMES)]
    return left, right


class Bits:
    def __init__(self):
        self.out = bytearray()
        self.acc = 0
        self.n = 0

    def put(self, value, bits):
        for i in range(bits - 1, -1, -1):
            self.acc = (self.acc << 1) | ((value >> i) & 1)
            self.n += 1
            if self.n == 8:
                self.out.append(self.acc)
                self.acc = 0
                self.n = 0

    def align(self):
        while self.n:
            self.put(0, 1)


def crc8(data):
    c = 0
    for b in data:
        c ^= b
        for _ in range(8):
            c = ((c << 1) ^ 0x07) & 0xFF if c & 0x80 else (c << 1) & 0xFF
    return c


def crc16(data):
    c = 0
    for b in data:
        c ^= b << 8
        for _ in range(8):
            c = ((c << 1) ^ 0x8005) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
    return c


def frame(index, chans):
    n = len(chans[0])
    b = Bits()
    b.put(0b11111111111110, 14)  # 同期
    b.put(0, 1)
    b.put(0, 1)  # 固定ブロック長
    b.put(0b0111, 4)  # ブロック長は後ろの 16bit
    b.put(0b0000, 4)  # サンプルレートは STREAMINFO
    b.put(len(chans) - 1, 4)  # 独立したチャンネル
    b.put(0b100, 3)  # 16bit
    b.put(0, 1)
    assert index < 128
    b.put(index, 8)  # フレーム番号（UTF-8 風、1 バイト）
    b.put(n - 1, 16)
    b.put(crc8(b.out), 8)
    for ch in chans:
        b.put(0, 1)
        b.put(0b000001, 6)  # VERBATIM
        b.put(0, 1)
        for s in ch:
            b.put(s & 0xFFFF, BPS)
    b.align()
    b.put(crc16(b.out), 16)
    return bytes(b.out)


def main():
    left, right = samples()
    info = Bits()
    info.put(BLOCK, 16)
    info.put(BLOCK, 16)
    info.put(0, 24)
    info.put(0, 24)
    info.put(RATE, 20)
    info.put(1, 3)  # 2ch
    info.put(BPS - 1, 5)
    info.put(FRAMES, 36)
    info.put(0, 64)
    info.put(0, 64)  # MD5 は省略（0）
    data = bytearray(b"fLaC")
    data += struct.pack(">I", (1 << 31) | (0 << 24) | len(info.out))
    data += info.out
    for k, start in enumerate(range(0, FRAMES, BLOCK)):
        data += frame(k, [left[start:start + BLOCK], right[start:start + BLOCK]])
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "wb") as f:
        f.write(data)
    print("作りました:", os.path.normpath(OUT), len(data), "バイト")


if __name__ == "__main__":
    main()
