"""Desktop check of the board-only part of pemu_mpy: the bit-banged SPI transport.

A mode-0 target on fake pins samples MOSI on the rising SCK edge and shifts out the byte it received last,
MSB first. The transport must send each byte MSB first, read the target's reply, and frame it with CS.
usage: python sw/micropython/test_host.py
"""
import pemu_mpy as M


class Target:
    def __init__(self):
        self.sck = self.csn = 1
        self.mosi = 0
        self.rx, self.got, self.frames, self.shift, self.n = 0, [], [], 0xA5, 0

    def set(self, name, v):
        old = getattr(self, name)
        setattr(self, name, v)
        if name == "csn" and v == 0:
            self.got, self.n, self.rx = [], 0, 0
        if name == "csn" and v == 1 and old == 0:
            self.frames.append(self.got)
        if name == "sck" and v == 1 and old == 0 and self.csn == 0:      # rising edge: sample MOSI
            self.rx = (self.rx << 1) | self.mosi
            self.n += 1
            if self.n == 8:
                self.got.append(self.rx)
                self.shift, self.rx, self.n = self.rx, 0, 0

    def miso(self):
        return (self.shift >> (7 - self.n)) & 1


class Pin:
    def __init__(self, t, name):
        self.t, self.name = t, name

    def value(self, v=None):
        if v is None:
            return self.t.miso()
        self.t.set(self.name, v)


t = Target()
spi = M.BitBangSpi(Pin(t, "sck"), Pin(t, "csn"), Pin(t, "mosi"), Pin(t, "miso"))
out = spi([0x10, 0x04, 0x12, 0x34])
assert t.frames == [[0x10, 0x04, 0x12, 0x34]], t.frames
assert out == [0xA5, 0x10, 0x04, 0x12], out
assert M.words_to_bytes([0x5045, 0x00FF]) == [0x50, 0x45, 0x00, 0xFF]
c = M.Config(out_right=1, autopull=1, pull_thresh=8, crc_on_in=1)
assert c.shiftcfg() == 1 | 4 | (8 << 4) | (1 << 13)
print("bit-banged SPI transport: frames and replies correct")
