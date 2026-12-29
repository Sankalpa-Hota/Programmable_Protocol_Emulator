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


def crc5(v):
    c = 31
    for k in range(11):
        c = (c >> 1) ^ (0x14 if (v >> k ^ c) & 1 else 0)
    return v | (c ^ 31) << 11


def crc16(data):
    c = 0xFFFF
    for b in data:
        c ^= b
        for _ in range(8):
            c = (c >> 1) ^ (0xA001 if c & 1 else 0)
    return c ^ 0xFFFF


class UsbHost(Peer):
    """Low-speed USB host by the bus rules: D+ pin 0, D- pin 1. Two bit times between packets (the
    minimum), 18 bit times until "no answer". tol: how far its clock is off (1.5 % is allowed).
    Script: ("tok", pid, address), ("data", pid, bytes, damage), ("hs", pid), ("get",).
    log: every answer as (pid, bytes), or None; turn: bit times from the end of a packet to the answer."""
    SETUP, OUT, IN, D0, D1, ACK, NAK = 0x2D, 0xE1, 0x69, 0xC3, 0x4B, 0xD2, 0x5A

    def __init__(self, script, tol):
        self.script, self.bit, self.log, self.turn, self.bad = script, MHZ / 1.5 * (1 + tol), [], [], []
        super().__init__()

    def send(self, data):
        bits, ones, lvl, end = [], 0, 0, self.t
        for b in [(v >> k) & 1 for v in [0x80] + data for k in range(8)]:
            bits.append(b)
            ones = ones + 1 if b else 0
            if ones == 6:
                bits.append(0)
                ones = 0
        for b in bits + ["0", "0", "J"]:
            if b in (0, 1):
                lvl ^= 1 - b
                self.drive = {0: lvl, 1: 1 - lvl}
            else:
                self.drive = {0: 0, 1: int(b == "J")}
            end += self.bit
            yield end - self.t
        self.drive = {}

    def get(self):
        """One packet from the line, decoded from the times between its edges."""
        t0 = self.t - self.bit                                  # the line went back to J one bit ago
        if not (yield from self.wait(lambda: self.lvl(0), 18 * self.bit)):
            self.log.append(None)
            return
        self.turn.append(round((self.t - t0) / self.bit, 2))
        raw, last, t = [], 1, self.t
        while True:
            yield from self.wait(lambda: self.pins & 3 != (1 if last else 2))
            n = (self.t - t) / self.bit
            if abs(n - round(n)) > 0.25 or round(n) < 1:
                self.bad.append("edge at %.2f bits" % n)
            raw += [0] + [1] * (round(n) - 1)
            last, t = 1 - last, self.t
            if not self.pins & 3:
                break
        yield from self.wait(lambda: self.pins & 3)
        if not 1.75 < (self.t - t) / self.bit < 2.25 or self.pins & 3 != 2:
            self.bad.append("end of packet")
        yield self.bit
        bits, ones = [], 0
        for b in raw:
            if ones == 6:
                if b:
                    self.bad.append("bit stuffing")
                ones = 0
                continue
            bits.append(b)
            ones = ones + 1 if b else 0
        by = [sum(b << k for k, b in enumerate(bits[i:i + 8])) for i in range(0, len(bits), 8)]
        if by[0] != 0x80 or len(bits) % 8:
            self.bad.append("framing")
        if len(by) > 2:
            if len(by) < 4 or by[-2] | by[-1] << 8 != crc16(by[2:-2]):
                self.bad.append("CRC16")
            by = by[:-2]
        self.log.append((by[1], by[2:]))

    def body(self):
        yield 40 * self.bit
        for s in self.script:
            if s[0] == "tok":
                v = crc5(s[2]) ^ (s[3] if len(s) > 3 else 0)
                yield from self.send([s[1], v & 255, v >> 8])
            elif s[0] == "data":
                c = crc16(s[2]) ^ s[3]
                yield from self.send([s[1]] + s[2] + [c & 255, c >> 8])
            elif s[0] == "hs":
                yield from self.send([s[1]])
            elif s[0] == "idle":
                yield s[1] * self.bit
            else:
                yield from self.get()
            yield self.bit                                      # with the J bit above: two bit times
        self.log.append("end")


def usb_device(tol=0.0):
    H, r = UsbHost, lambda n: [rnd.getrandbits(8) for _ in range(n)]
    a, b, c, big, other = r(8), r(8), r(3), [0xFF] * 8, r(8)
    G, ack = ("get",), ("hs", H.ACK)
    sc = [("tok", H.SETUP, 5), ("data", H.D0, a, 0), G,
          ("tok", H.IN, 5), G, ack, ("tok", H.IN, 5), G,                                    # second one: our ACK gets lost
          ("tok", H.IN, 5), G, ack, ("tok", H.IN, 5), G, ack, ("tok", H.IN, 5), G,          # again, empty packet, NAK
          ("tok", H.OUT, 5), ("data", H.D1, [], 0), G,
          ("tok", H.OUT, 9), ("data", H.D0, other, 0), G, ("tok", H.IN, 9), G,              # another device
          ("tok", H.IN, 9), ("data", H.D0, other, 0), ack, ("tok", H.IN, 5), G,
          ("tok", H.OUT, 5), ("data", H.D0, big, 4), G, ("tok", H.IN, 5, 0x1000), G,        # damaged data, damaged token
          ("tok", H.OUT, 5), ("data", H.D0, big, 0), G,
          ("tok", H.SETUP, 0x105), ("data", H.D0, a, 0), G]                                 # endpoint 2: not ours
    A, N = (H.ACK, []), (H.NAK, [])
    want = [A, (H.D1, b), (H.D0, c), (H.D0, c), (H.D1, []), N, A, None, None, N, None, None, A, None, "end"]
    pk = lambda p, d: [p << 8 | len(d)] + [(d + [0])[k] | (d + [0])[k + 1] << 8 for k in range(0, len(d), 2)]
    rate = dict(tx_mode=2, stuff_n=6, poly=0xA001, ev_en=1)
    rx = Eng("usb_device_rx", Config(in_base=0, out_base=4, rx_sync=1, rx_code=1, crc_on_in=1, ev_pol=1, ev_pin=0, **rate),
             clkdiv=32, clkfrac=5)
    tx = Eng("usb_device_tx", Config(out_base=0, set_base=0, set_count=2, side_base=0, side_dir=1, tx_diff=1, out_right=1,
             crc_on_out=1, rel_start=1, ev_src=1, tmr_tick=1, **rate), own=3, clkdiv=32, clkfrac=5,
             push=pk(H.D1, b) + pk(H.D0, c) + pk(H.D1, []))
    rx.cfg.ev_pc, tx.cfg.ev_pc = rx.prog.labels["sop"], tx.prog.labels["have"]
    good = lambda pid, d, t: [0x8000 | pid] + d + [crc16(d) & 255, t]
    exp = good(0x3C, a, 0x80D2) + good(0xB4, [], 0x801E) + [0x803C] + big + [crc16(big) & 255 ^ 4] + good(0x3C, big, 0x801E)

    def check(got, p):
        h, err = p[0], []
        if h.log != want:
            err.append(["bus", h.log, want])
        if got[0] != exp:
            err.append(["received", [hex(v) for v in got[0]], [hex(v) for v in exp]])
        if not h.turn or min(h.turn) < 2 or max(h.turn) > 7.5:
            err.append(["answer after bit times", h.turn])
        return err + h.bad
    return Case("USB low-speed device, host clock %+.1f %%" % (100 * tol), [rx, tx], [UsbHost(sc, tol)], 90000, check, pull=0xFFFE)


def usb_dev(): return usb_device()
def usb_dev_fast(): return usb_device(-0.015)
def usb_dev_slow(): return usb_device(0.015)


CASES = [usb_dev, usb_dev_fast, usb_dev_slow, i2c_device, spi_m0, spi_m1, spi_m2, spi_m3]

if __name__ == "__main__":
    pick = [c for c in CASES if len(sys.argv) < 2 or any(a in c.__name__ for a in sys.argv[1:])]
    from multiprocessing import get_context
    with get_context("fork").Pool(5) as p:
        sys.exit(1 if sum(p.map(_one, pick, 1)) else 0)
