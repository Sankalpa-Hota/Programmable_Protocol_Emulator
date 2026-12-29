#!/usr/bin/env python3
"""Device roles that the first RTL could not hold: they decide and answer on their own. See FINDINGS.md."""
import random, sys
from rig import Case, Config, Eng, Peer, MHZ, report
from probe import _one

US = MHZ
rnd = random.Random(2)


class I2cController(Peer):
    """I2C controller by the bus rules (fast mode: SCL low 1.3 us, high 0.6 us). Takes a list of
    ("S",), ("P",), ("w", byte), ("r", ack); log: the ACK bit of each write and each byte read."""
    def __init__(self, sda, scl, script, k=1.0):
        self.a, self.c, self.script, self.log, self.k = sda, scl, script, [], k
        super().__init__()

    def bit(self, v):
        self.drive[self.a] = None if v else 0
        yield 0.9 * US * self.k
        self.drive[self.c] = None
        yield 0.3 * US * self.k
        got = self.lvl(self.a)
        yield 0.35 * US * self.k
        self.drive[self.c] = 0
        yield 0.4 * US * self.k
        return got

    def body(self):
        yield 20 * US
        for s in self.script:
            if s[0] == "S":
                self.drive[self.a] = None
                yield 0.7 * US
                self.drive[self.c] = None
                yield 0.7 * US
                self.drive[self.a] = 0
                yield 0.7 * US
                self.drive[self.c] = 0
                yield 0.4 * US
            elif s[0] == "P":
                self.drive[self.a] = 0
                yield 1.3 * US
                self.drive[self.c] = None
                yield 0.7 * US
                self.drive[self.a] = None
                yield 2 * US
            elif s[0] == "w":
                for k in range(7, -1, -1):
                    yield from self.bit((s[1] >> k) & 1)
                self.log.append((yield from self.bit(1)))
            else:
                v = 0
                for _ in range(8):
                    v = v << 1 | (yield from self.bit(1))
                yield from self.bit(0 if s[1] else 1)
                self.log.append(v)
        self.log.append("end")


def i2c_device():
    d = [rnd.getrandbits(8) for _ in range(4)]
    W, R = ("w", 0xA0), ("w", 0xA1)
    sc = [("S",), W, ("w", 3)] + [("w", v) for v in d] + [("P",),
          ("S",), ("w", 0xA2), ("w", 0), ("P",),                                    # another device: no ACK
          ("S",), W, ("w", 4), ("S",), R, ("r", 1), ("r", 1), ("r", 0), ("P",),     # repeated START
          ("S",), W, ("w", 3), ("w", 0x11), ("P",), ("S",), W, ("w", 3), ("S",), R, ("r", 0), ("P",)]
    want = [0] * 6 + [1, 1] + [0, 0, 0] + d[1:] + [0, 0, 0] + [0, 0, 0, 0x11] + ["end"]
    e = Eng("i2c_device", Config(rel_start=1, ev_en=1, ev_pol=0, ev_pin=0, in_base=0, out_base=0, set_base=0, set_count=1), own=1, clkdiv=2)
    e.cfg.ev_pc = e.prog.labels["start"]
    return Case("I2C device, 16 registers, 400 kbit/s", [e], [I2cController(0, 1, sc)], 900 * US,
                lambda rx, p: [] if p[0].log == want else [p[0].log, want], od=3)


class SpiController(Peer):
    """SPI controller, any mode; half = clocks per half period of SCK."""
    def __init__(self, mode, half, frames):
        self.cpol, self.cpha, self.half, self.frames, self.got = mode >> 1, mode & 1, half, frames, []
        super().__init__()
        self.drive = {0: 1, 1: self.cpol, 2: 0}         # CS, SCK, MOSI; MISO = pin 3

    def body(self):
        yield 100
        for f in self.frames:
            self.drive[0] = 0
            yield 12
            for byte in f:
                v = 0
                for k in range(7, -1, -1):
                    b = (byte >> k) & 1
                    if not self.cpha:
                        self.drive[2] = b
                        yield self.half
                        v = v << 1 | self.lvl(3)
                        self.drive[1] = 1 - self.cpol
                        yield self.half
                        self.drive[1] = self.cpol
                    else:
                        self.drive[1], self.drive[2] = 1 - self.cpol, b
                        yield self.half
                        v = v << 1 | self.lvl(3)
                        self.drive[1] = self.cpol
                        yield self.half
                self.got.append(v)
            yield 12
            self.drive[0] = 1
            yield 5000


def spi_device(mode):
    up, down = [[rnd.getrandbits(8) for _ in range(6)] for _ in range(2)], [rnd.getrandbits(16) for _ in range(7)]
    e = Eng("spi_device_cpha%d" % (mode & 1), Config(in_base=2, out_base=3, jmp_pin=1, autopull=1, autopush=1, 
            ev_en=1, ev_pol=0, ev_pin=0), own=8, clkdiv=0, push=down)
    e.cfg.ev_pc = e.prog.labels["select"]
    half = 5

    def check(rx, p):
        bits = lambda ws, n: "".join(format(w, "0%db" % n) for w in ws)
        err = [] if [b for w in rx[0] for b in (w >> 8, w & 255)] == sum(up, []) else ["to device", rx[0], sum(up, [])]
        sent, got = bits(down, 16), bits(p[0].got, 8)
        # CPHA 0 puts one more bit out after the last edge of a frame; it is not seen by the controller
        skip = 0 if mode & 1 else 1
        want = sent[:48] + sent[48 + skip:96 + skip]
        return err + ([] if got == want else ["from device", got, want])
    return Case("SPI device, mode %d, 5 Mbit/s both ways" % mode, [e], [SpiController(mode, half, up)], 14000, check)


def spi_m0(): return spi_device(0)
def spi_m1(): return spi_device(1)
def spi_m2(): return spi_device(2)
def spi_m3(): return spi_device(3)


CASES = [i2c_device, spi_m0, spi_m1, spi_m2, spi_m3]

if __name__ == "__main__":
    pick = [c for c in CASES if len(sys.argv) < 2 or any(a in c.__name__ for a in sys.argv[1:])]
    from multiprocessing import get_context
    with get_context("fork").Pool(5) as p:
        sys.exit(1 if sum(p.map(_one, pick, 1)) else 0)
