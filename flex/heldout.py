#!/usr/bin/env python3
"""The 40 held-out protocols, written after the RTL was frozen. See DRAW.md. Slow protocols run the chip at 5 MHz."""
import random, sys
from rig import Case, Config, Eng, Peer, MHZ, report
from probe import Pulses, _one

US = MHZ
SLOW = 5                        # clocks per microsecond with a 5 MHz chip clock
rnd = random.Random(3)


class Log(Peer):
    """Records every change of the pins in `mask` as (time, level)."""
    def __init__(self, mask):
        self.mask, self.log = mask, []
        super().__init__()

    def step(self, t, pins):
        v = pins & self.mask
        if not self.log or v != self.log[-1][1]:
            self.log.append((t, v))

    def pulses(self, pin):
        """[(level, length)] of one pin, without the open ends."""
        e = []
        for t, v in self.log:
            b = v >> pin & 1
            if not e or b != e[-1][0]:
                e.append((b, t))
        return [(b, e[k + 1][1] - t) for k, (b, t) in enumerate(e[:-1])][1:]

    def demod(self, pin, period, err):
        """Marks and spaces of a modulated carrier, in clocks; checks carrier frequency and duty."""
        out, p = [], self.pulses(pin)
        k = 0
        while k < len(p):
            if p[k][0]:
                n = p[k][1]
                if not 0.2 < n / period < 0.5:
                    err.append("carrier duty %.2f" % (n / period))
                while k + 2 < len(p) and p[k + 1][1] < 1.5 * period:
                    if abs(p[k][1] + p[k + 1][1] - period) > 0.03 * period:
                        err.append("carrier period %d" % (p[k][1] + p[k + 1][1]))
                    n += p[k + 1][1] + p[k + 2][1]
                    k += 2
                out.append((1, n))
            else:
                out.append(p[k])
            k += 1
        return out


def near(n, want, tol):
    return abs(n - want) <= want * tol


def div(clocks):
    """Divider settings for a tick of so many clocks."""
    s = round(clocks * 16)
    return dict(clkdiv=s // 16 - 1, clkfrac=s % 16)


def nec_tx():
    keys = [(0x04, 0x08), (0xA5, 0x3C)]
    e = Eng("ir_nec_tx", Config(set_base=0, set_count=1, out_right=1, autopull=1), own=1, **div(SLOW * 1e3 / 38 / 4),
            push=[x for a, c in keys for x in (a | (a ^ 255) << 8, c | (c ^ 255) << 8)])

    def check(rx, p):
        err = []
        m = [(b, n / SLOW) for b, n in p[0].demod(0, SLOW * 1e3 / 38, err)]
        got = []
        while len(m) >= 67:
            if not (near(m[0][1], 9000, .05) and near(m[1][1], 4500, .05)):
                err.append("leader %s" % m[:2])
            v = 0
            for k in range(32):
                (_, a), (_, b) = m[2 + 2 * k], m[3 + 2 * k]
                if not near(a, 562, .08) or not (near(b, 562, .08) or near(b, 1687, .05)):
                    err.append("bit %d %d" % (a, b))
                v |= (b > 1100) << k
            got.append((v & 255, v >> 16 & 255))
            if (v ^ v >> 8) & 0xFF00FF != 0xFF00FF:
                err.append("complement")
            m = m[68:]
        return err[:4] + ([] if got == keys else [got, len(m)])
    return Case("Infrared NEC transmit", [e], [Log(1)], 200000 * SLOW, check, pull=0)


def rc5_tx():
    ws = [0b11 << 12 | t << 11 | a << 6 | c for t, a, c in ((0, 5, 35), (1, 0, 63))]
    e = Eng("ir_rc5_tx", Config(set_base=0, set_count=1, pull_thresh=14), own=1, **div(SLOW * 1e3 / 36 / 12), push=ws)

    def check(rx, p):
        err, got, cur = [], [], None
        T = 888.9
        seq = [(b, n / SLOW) for b, n in p[0].demod(0, SLOW * 1e3 / 36, err)] + [(0, 9e9)]
        halves = [0]
        for b, n in seq:
            k = round(n / T)
            if n < 5000 and not near(n, k * T, .06):
                err.append("half bits %.2f" % (n / T))
            halves += [b] * min(k, 4)
            if n >= 5000:
                h = halves[:28]
                got.append(sum((h[2 * i + 1] and not h[2 * i]) << 13 - i for i in range(14)))
                if any(h[2 * i] == h[2 * i + 1] for i in range(14)):
                    err.append("not Manchester")
                halves = [0]
        return err[:4] + ([] if got == ws else [got, ws])
    return Case("Infrared RC5 transmit", [e], [Log(1)], 200000 * SLOW, check, pull=0)


def sirc_tx():
    w = 0x15 | 0x01 << 7
    e = Eng("ir_sirc_tx", Config(set_base=0, set_count=1, out_right=1, tmr_tick=1), own=1, **div(SLOW * 1e3 / 40 / 4), push=[w])

    def check(rx, p):
        err, got = [], []
        m = [(b, n / SLOW) for b, n in p[0].demod(0, SLOW * 1e3 / 40, err)]
        for f in range(3):
            g = m[f * 26:f * 26 + 25]
            if len(g) < 25 or not near(g[0][1], 2400, .04):
                return ["header", g[:2], len(m)]
            for k in range(12):
                if not near(g[1 + 2 * k][1], 600, .06) or not (near(g[2 + 2 * k][1], 600, .06) or near(g[2 + 2 * k][1], 1200, .04)):
                    err.append(g[1 + 2 * k:3 + 2 * k])
            got.append(sum((g[2 + 2 * k][1] > 900) << k for k in range(12)))
            if f < 2 and not near(sum(n for _, n in m[f * 26:f * 26 + 26]), 45000, .01):
                err.append("frame period")
        return err[:4] + ([] if got == [w] * 3 else [got])
    return Case("Infrared SIRC transmit, three frames", [e], [Log(1)], 135000 * SLOW, check, pull=0)


def dali_tx():
    ws = [0x01FE, 0xFF05]
    e = Eng("dali_tx", Config(set_base=0, out_base=0, set_count=1, tx_mode=3), own=1, **div(SLOW * 1e6 / 1200), push=ws)

    def check(rx, p):
        err, T = [], 416.7
        h, got = [], []
        for b, n in p[0].pulses(0) + [(1, 9e9)]:
            k = n / SLOW / T
            if k > 4:
                if h:
                    h = h + [1] * (34 - len(h))
                    got.append(sum(h[2 * i + 1] << 16 - i for i in range(17)))
                    if len(h) != 34 or any(h[2 * i] == h[2 * i + 1] for i in range(17)):
                        err.append("frame of %d half bits" % len(h))
                    if k < 4 + 2 / 3 * 11:
                        err.append("pause of %.0f half bits" % k)
                h = []
                continue
            if abs(k - round(k)) > .1:
                err.append("half bit %.2f" % k)
            h += [b] * round(k)
        return err[:4] + ([] if got == [1 << 16 | w for w in ws] else [[hex(g) for g in got]])
    return Case("DALI transmit", [e], [Log(1)], 60000 * SLOW, check)


def dshot():
    vs = [1046 << 1, 2047 << 1 | 1, 48 << 1]
    e = Eng("dshot_tx", Config(set_base=0, set_count=1), own=1, **div(US * 1e3 / 600 / 8), push=vs)

    def check(rx, p):
        err, bits = [], []
        q = p[0].pulses(0)
        for (b, n), (_, m) in zip(q, q[1:] + [(0, 9e9)]):
            if b:
                if not (near(n / US, 1.25, .03) or near(n / US, .625, .03)):
                    err.append("high %.2f us" % (n / US))
                bits.append(int(n / US > .9))
                if m < 2 * US and not near((n + m) / US, 1.667, .02):
                    err.append("bit %.2f us" % ((n + m) / US))
                if m >= 2 * US and len(bits) % 16:
                    err.append("gap inside a frame")
        got = [int("".join(map(str, bits[k:k + 16])), 2) for k in range(0, len(bits), 16)]
        want = [v << 4 | (v ^ v >> 4 ^ v >> 8) & 15 for v in vs]
        return err[:4] + ([] if got == want else [got, want])
    return Case("DShot600 transmit", [e], [Log(1)], 130 * US, check, pull=0)


def servo():
    a, b = [1000, 1250, 1777, 2000], [1500, 1001, 1999, 1333]
    d = [1500] * 4                                        # from the program memory until the host has sent its words
    e = Eng("servo4", Config(out_base=0, out_count=4, tmr_tick=1), own=15, clkdiv=SLOW - 1, push=a + b)

    def check(rx, p):
        err = []
        for c in range(4):
            q = p[0].pulses(c)
            hi = [n / SLOW for v, n in q if v]
            seq = [a[c], b[c], b[c]] if near(hi[0], a[c], .002) else [d[c], a[c], b[c]]     # the host may be first
            if len(hi) < 3 or any(abs(x - y) > 1 for x, y in zip(hi, seq)):
                err.append([c, hi[:4]])
            per = [(q[k][1] + q[k + 1][1]) / SLOW for k in range(1 - q[0][0], len(q) - 1, 2)]
            if any(not near(x, 20000, .01) for x in per):
                err.append(["period", per])
        return err
    return Case("Servo pulses, four channels", [e], [Log(15)], 62000 * SLOW, check, pull=0)


def dcc():
    pk = [[0x03, 0x68], [0xC4, 0xD2, 0x3F, 0x81]]
    e = Eng("dcc_tx", Config(set_base=0, set_count=2, pull_thresh=9), own=3, clkdiv=SLOW - 1,
            push=[b << 1 | (k < len(f) - 1) for f in pk for k, b in enumerate(f)])

    def check(rx, p):
        err, bits, got = [], [], []
        if any(v in (0, 3) for t, v in p[0].log[3:]):
            err.append("track wires not opposite")
        q = [n / SLOW for _, n in p[0].pulses(0)]
        q = q[p[0].pulses(0)[0][0] ^ 1:]
        for a, b in zip(q[::2], q[1::2]):
            one = a < 80
            if one and not (55 <= a <= 61 and 55 <= b <= 61 and abs(a - b) <= 3) or not one and not (95 <= a <= 9900 and 95 <= b <= 9900):
                err.append("halves %.1f %.1f" % (a, b))
            bits.append(int(one))
        ones, k = 0, 0
        while k < len(bits):
            if bits[k]:
                ones += 1
                k += 1
                continue
            if ones < 14:
                err.append("preamble %d" % ones)
            by = []
            while k + 9 <= len(bits) and bits[k] == 0:
                by.append(int("".join(map(str, bits[k + 1:k + 9])), 2))
                k += 9
            got.append(by)
            ones = 0
        want = [f + [__import__("functools").reduce(lambda x, y: x ^ y, f)] for f in pk]
        return err[:4] + ([] if got == want else [got, want])
    return Case("DCC track signal", [e], [Log(3)], 19000 * SLOW, check, pull=0)


def irda():
    tx, sent = [0x55, 0x00, 0xFF, 0xA3], [0x3C, 0x00, 0xFF, 0x81]
    bit = US * 1e6 / 115200
    seq = [(0, 20 * US)]
    for k, b in enumerate(sent):
        T = bit * (1 + 0.0087 * (-1) ** k)                # the tolerance of the standard
        for v in [0] + [b >> i & 1 for i in range(8)] + [1, 1]:
            seq += [(0, T)] if v else [(1, 1.5 * US), (0, T - 1.5 * US)]
    t = Eng("irda_tx", Config(set_base=0, set_count=1, out_right=1), own=1, **div(bit / 16), push=tx)
    r = Eng("irda_rx", Config(in_base=1, jmp_pin=1, in_right=1), **div(bit / 16))

    def check(rx, p):
        err, got, t0 = [], [], None
        ts = [(a, b[0] - a) for (a, v), b in zip(p[0].log, p[0].log[1:]) if v]
        for a, n in ts:
            if not 1.41 <= n / US <= 2.23:
                err.append("pulse %.2f us" % (n / US))
            if t0 is None or a - t0 > 9.4 * bit:
                t0 = a
                got.append(0xFF)
                continue
            k = (a - t0) / bit
            if abs(k - round(k)) > .06:
                err.append("pulse at %.2f bits" % k)
            if round(k) < 9:
                got[-1] &= ~(1 << round(k) - 1)
        return err[:4] + ([] if got == tx else [got]) + ([] if rx[1] == sent else [rx[1]])
    return Case("IrDA SIR, 115.2 kbit/s, both ways", [t, r], [Log(1), Pulses(1, seq, 0)], 480 * US, check, pull=0)


def stepper():
    mv = [(1, 60, 1000, 700), (0, 11, 900, 300)]
    e = Eng("stepper", Config(set_base=0, set_count=1, out_base=1), own=3, push=[x for d, n, a, b in mv for x in (d << 15 | n, a, b)])
    want = []
    for d, n, a, b in mv:
        ramp = 0
        for left in range(n - 1, -1, -1):
            if left < ramp:
                a += 15
            elif a - 15 >= b:
                a, ramp = a - 15, ramp + 1
            want.append((d, a))

    def check(rx, p):
        got, t0, last = [], None, 0
        for t, v in p[0].log[1:]:
            if v & 1 and not last:
                if t0 is not None:
                    got.append((d, t - t0))
                t0, d = t, v >> 1
            last = v & 1
        if len(got) != len(want) - 1:
            return ["steps", len(got) + 1, len(want)]
        n0 = mv[0][1] - 1
        bad = [(g, w) for k, (g, w) in enumerate(zip(got, want)) if k != n0 and (g[0] != w[0] or not 0 <= g[1] - w[1] <= 12)]
        return bad[:4]
    return Case("Stepper step and direction ramp", [e], [Log(3)], 71 * 1000 + 2000, check, pull=0)


def tdm():
    s = [rnd.getrandbits(16) for _ in range(40)]
    e = Eng("tdm_tx", Config(side_base=0, out_base=2, autopull=1), own=7, clkdiv=7, push=s)

    def check(rx, p):
        b = [(v >> 1 & 1, v >> 2 & 1) for (_, u), (_, v) in zip(p[0].log, p[0].log[1:]) if v & 1 and not u & 1]
        i = [k for k, (f, _) in enumerate(b) if f]
        err = [] if i and all(y - x == 64 for x, y in zip(i, i[1:])) else ["frame sync at %s" % i]
        got = [int("".join(str(x) for _, x in b[k + 1 + 16 * n:k + 17 + 16 * n]), 2) for k in i for n in range(4) if k + 17 + 16 * n <= len(b)]
        return err + ([] if len(got) >= 28 and got[:32] == s[4:4 + len(got[:32])] else [len(got), i, [k for k, (x, y) in enumerate(zip(got, s[4:])) if x != y][:3]])
    return Case("TDM audio transmit, 4 x 16 bit, 48.8 kHz", [e], [Log(7)], 185 * US, check, pull=0, host_gap=250)


def idle_play(pin, seq, idle=1, lead=2000):
    return Pulses(pin, seq, idle, lead)


def uart(data, bit, parity=None, stop=1, inv=0):
    """(level, clocks) of UART characters."""
    seq = []
    for b in data:
        v = [0] + [b >> i & 1 for i in range(8)]
        if parity is not None:
            v.append((bin(b).count("1") + parity) & 1)
        seq += [(x ^ inv, bit) for x in v + [1] * stop]
    return seq


class Dht(Peer):
    """DHT22 on an open-drain wire."""
    def __init__(self, pin, words):
        self.pin, self.words, self.err = pin, words, []
        super().__init__()

    def body(self):
        p = self.pin
        for w in self.words:
            yield from self.wait(lambda: not self.lvl(p))
            t = self.t
            yield from self.wait(lambda: self.lvl(p))
            if not 1000 <= (self.t - t) / SLOW <= 10000:
                self.err.append("request %d us" % ((self.t - t) / SLOW))
            yield 30 * SLOW
            for lo, hi in [(80, 80)] + [(50, 70 if w >> i & 1 else 26) for i in range(39, -1, -1)] + [(50, 0)]:
                self.drive[p] = 0
                yield lo * SLOW
                self.drive[p] = None
                yield hi * SLOW + 1


def dht22():
    ws = [0x028C, 0x015F], [0x0301, 0x8065]
    fr = [(a << 24 | b << 8 | ((a >> 8) + a + (b >> 8) + b) & 255) for a, b in ws]
    e = Eng("dht22_rx", Config(set_base=0, set_count=1, in_base=0, autopush=1, rel_start=1), own=1, clkdiv=SLOW - 1, push=[1, 1])
    want = [x for f in fr for x in (f >> 24, f >> 8 & 0xFFFF, f & 255)]
    return Case("DHT22 humidity sensor", [e], [Dht(0, fr)], 17000 * SLOW,
                lambda rx, p: p[0].err + ([] if rx[0] == want else [rx[0], want]), od=1)


class Hx711(Peer):
    def __init__(self, sck, dout, vals):
        self.sck, self.dout, self.vals, self.gain = sck, dout, vals, []
        super().__init__()

    def body(self):
        for v in self.vals:
            self.drive[self.dout] = 1
            yield 100 * US
            self.drive[self.dout] = 0
            n, last = 0, None
            while True:
                ok = yield from self.edge(self.sck, 1, None if n == 0 else 30 * US)
                if not ok:
                    break
                n += 1
                yield 5                                          # 0.1 us
                self.drive[self.dout] = v >> (24 - n) & 1 if n <= 24 else 1
            self.gain.append(n)


def hx711():
    vs = [0x123456, 0xFFF001, 0x800000]
    e = Eng("hx711_rx", Config(side_base=0, in_base=1, autopush=1), own=1, clkdiv=US - 1)
    want = [x for v in vs for x in (v >> 8, v & 255)]
    return Case("HX711 weighing scale", [e], [Hx711(0, 1, vs)], 800 * US,
                lambda rx, p: ([] if p[0].gain == [25] * 3 else ["clocks", p[0].gain]) + ([] if rx[0] == want else [rx[0]]))


class I2sSource(Peer):
    """Makes BCLK, WS and SD; leaves out one clock in the frame `lost`."""
    def __init__(self, sd, frames, half, lost):
        self.sd, self.frames, self.half, self.lost = sd, frames, half, lost
        super().__init__()

    def body(self):
        sd, bck, ws = self.sd, self.sd + 1, self.sd + 2
        self.drive.update({sd: 0, bck: 0, ws: 1})
        yield 500
        last = 0
        for n, (l, r) in enumerate(self.frames):
            w = l << 16 | r
            for k in range(32):                                  # WS and data change on the falling edge
                if n == self.lost and k == 9:
                    continue
                self.drive.update({bck: 0, ws: k >> 4, sd: last if k == 0 else w >> (32 - k) & 1})
                yield self.half
                self.drive[bck] = 1
                yield self.half
            last = w & 1


def i2s_rx():
    fr = [(rnd.getrandbits(16), rnd.getrandbits(16)) for _ in range(12)]
    e = Eng("i2s_rx", Config(in_base=0, jmp_pin=2, autopush=1))
    flat = [x for f in fr for x in f]

    def check(rx, p):
        g = rx[0]                                                # frame 5 is damaged, the next ones may be lost once
        tail = flat[14:-1]
        return [] if g[:10] == flat[:10] and g[-len(tail):] == tail else [g, flat]
    return Case("I2S receive, 1.56 MHz, one lost clock", [e], [I2sSource(0, fr, 16, 5)], 600 + 12 * 32 * 32 + 500, check, pull=0, host_gap=250)


def rc6():
    keys = [(0, 0, 0x04, 0x0C), (0, 1, 0xA7, 0x3D)]
    seq, T = [], 444.4
    for k, (m, tg, a, c) in enumerate(keys):
        s = SLOW * (1.03 if k else 0.97)
        fr = [(0, 6 * T), (1, 2 * T), (0, T), (1, T)]
        for b, w in [(m >> 2 & 1, 1), (m >> 1 & 1, 1), (m & 1, 1), (tg, 2)] + [((a << 8 | c) >> i & 1, 1) for i in range(15, -1, -1)]:
            fr += [(1 - b, w * T), (b, w * T)]
        seq += [(v, n * s) for v, n in fr + [(1, 6 * T)]]
    e = Eng("ir_rc6_rx", Config(in_base=0, jmp_pin=0), **div(SLOW * T / 16))
    want = [x for m, tg, a, c in keys for x in (m << 1 | tg, a << 8 | c)]
    return Case("Infrared RC6 receive, remotes 3 % off", [e], [idle_play(0, seq)], 52000 * SLOW,
                lambda rx, p: [] if rx[0] == want else [rx[0], want])


def midi():
    data = [0x90, 60, 100, 0xF8, 64, 0xFE, 101, 0x80, 60, 0xFF, 0, 0xE3, 0, 64]
    e = Eng("midi_rx", Config(in_base=0, in_right=1), clkdiv=SLOW * 2 - 1)
    want = [0x9000 | 60, 0x9000 | 100, 0x9000 | 64, 0x9000 | 101, 0x8000 | 60, 0x8000, 0xE300, 0xE300 | 64]
    return Case("MIDI receive with running status", [e], [idle_play(0, uart(data, 32 * SLOW * 1.01))], 5000 * SLOW,
                lambda rx, p: [] if rx[0] == want else [[hex(x) for x in rx[0]]])


def sbus():
    fr = [([rnd.getrandbits(11) for _ in range(16)], fl) for fl in (0x00, 0x0C)]
    seq = []
    for ch, fl in fr:
        v = sum(c << 11 * k for k, c in enumerate(ch))
        seq += uart([0x0F] + [v >> 8 * k & 255 for k in range(22)] + [fl, 0], 10 * SLOW, parity=0, stop=2, inv=1) + [(0, 4000 * SLOW)]
    e = Eng("sbus_rx", Config(in_base=0, jmp_pin=0, in_right=1, autopush=1, push_thresh=11), **div(10 * SLOW / 16))
    want = [x for ch, fl in fr for x in ch + [fl]]
    return Case("SBUS receive, 16 channels", [e], [idle_play(0, seq, 0, 1000 * SLOW)], 15500 * SLOW,
                lambda rx, p: [] if rx[0] == want else [rx[0], want], pull=0)


class Wiegand(Peer):
    def __init__(self, d0, cards):
        self.d0, self.cards = d0, cards
        super().__init__()

    def body(self):
        self.drive.update({self.d0: 1, self.d0 + 1: 1})
        yield 1000 * SLOW
        for c in self.cards:
            for b in c:
                self.drive[self.d0 + b] = 0
                yield 50 * SLOW
                self.drive[self.d0 + b] = 1
                yield 950 * SLOW
            yield 6000 * SLOW


def wiegand():
    cards = [[rnd.getrandbits(1) for _ in range(n)] for n in (26, 34, 32)]
    e = Eng("wiegand_rx", Config(in_base=0, autopush=1, tmr_tick=1), clkdiv=SLOW - 1, push=[3001])
    want = []
    for c in cards:
        want += [int("".join(map(str, c[k:k + 16])), 2) for k in range(0, len(c), 16)] + [len(c)]
    return Case("Wiegand reader, 26, 34 and 32 bits", [e], [Wiegand(0, cards)], 112000 * SLOW,
                lambda rx, p: [] if rx[0] == want else [rx[0], want])


class Arinc(Peer):
    def __init__(self, a, words):
        self.a, self.words = a, words
        super().__init__()

    def body(self):
        self.drive.update({self.a: 0, self.a + 1: 0})
        yield 1000
        for w, n in self.words:
            for k in range(n):
                p = self.a + 1 - (w >> k & 1)
                self.drive[p] = 1
                yield 5 * US
                self.drive[p] = 0
                yield 5 * US
            yield 40 * US


def arinc_rx():
    def odd(v):
        return v | (~bin(v).count("1") & 1) << 31
    good = [odd(0x12345678 & 0x7FFFFFFF), odd(0x7FFFFFFF), odd(0x000000D1)]
    ws = [(good[0], 32), (good[1] ^ 1 << 9, 32), (good[1], 32), (0x1555, 20), (good[2], 32)]
    e = Eng("arinc429_rx", Config(in_base=0, in_right=1, tmr_tick=1), clkdiv=9)
    want = [x for g in good for x in (g & 0xFFFF, g >> 16)]
    return Case("ARINC 429 receive, bad words left out", [e], [Arinc(0, ws)], 1850 * US,
                lambda rx, p: [] if rx[0] == want else [[hex(x) for x in rx[0]], [hex(x) for x in want]], pull=0)


class PdmMic(Peer):
    """A sigma-delta microphone: a new bit after every rising clock edge."""
    def __init__(self, clk, dat, f):
        self.clk, self.dat, self.f, self.bits, self.per = clk, dat, f, [], set()
        super().__init__()

    def body(self):
        s1 = s2 = n = t = 0
        self.drive[self.dat] = 0
        while True:
            yield from self.edge(self.clk, 0)
            if n > 1:
                self.per.add(self.t - t)
            t = self.t
            b = 1 if s2 >= 0 else 0
            s1 += self.f(n) - (2 * b - 1)
            s2 += s1 - (2 * b - 1)
            n += 1
            yield 5
            self.drive[self.dat] = b
            self.bits.append(b)


def pdm():
    import math
    f = lambda n: 0.5 * math.sin(2 * math.pi * n / 1024)
    e = Eng("pdm_rx", Config(side_base=0, jmp_pin=1, tmr_tick=1), own=1, clkdiv=2, push=[64 * 16 - 16])

    def check(rx, p):
        g, m = rx[0], p[0]
        y = [(g[k] - 2 * g[k - 1] + g[k - 2]) & 0xFFFF for k in range(2, len(g))]
        b = m.bits
        best = []
        for off in range(-3, 4):                                 # the same filter over the microphone's own bits
            z = []
            for k in range(2, len(g)):
                e1 = 64 * (k + 1) + off
                z.append(sum(b[e1 - 1 - j] * (j + 1 if j < 64 else 127 - j) for j in range(127) if 0 <= e1 - 1 - j < len(b)))
            best.append(sum(abs(a - c) for a, c in zip(y[1:], z[1:])))
        err = [] if m.per == {48} else ["clock periods", m.per]
        pp = max(y) - min(y)
        return err + ([] if min(best) == 0 and len(y) > 30 else ["filter", best, len(y)]) + ([] if 1700 < pp < 2100 else ["amplitude", pp])
    return Case("PDM microphone with sinc2 decimation", [e], [PdmMic(0, 1, f)], 64 * 48 * 40, check)


class SsiEncoder(Peer):
    def __init__(self, clk, dat, vals, n):
        self.clk, self.dat, self.vals, self.n, self.err = clk, dat, vals, n, []
        super().__init__()

    def body(self):
        self.drive[self.dat] = 1
        for v in self.vals:
            g = v ^ v >> 1
            yield from self.edge(self.clk, 0)
            k = 0
            while (yield from self.edge(self.clk, 1, 16 * US)):
                yield 10                                         # 0.2 us
                k += 1
                self.drive[self.dat] = g >> (self.n - k) & 1 if k <= self.n else 0
            if k != self.n + 1:
                self.err.append("clocks %d" % k)
            self.drive[self.dat] = 1


def ssi():
    vs = [0, 0x1FFF, 0x0A5C, 0x1001]
    e = Eng("ssi_rx", Config(side_base=0, jmp_pin=1), own=1, **div(US / 8), push=[12] * 4)
    return Case("SSI encoder, 13 bits, Gray to binary", [e], [SsiEncoder(0, 1, vs, 13)], 180 * US,
                lambda rx, p: p[0].err + ([] if rx[0] == vs else [rx[0]]))


def crc6(v, n):
    r = 0
    for k in range(n - 1, -1, -1):
        f = (r >> 5 ^ v >> k) & 1
        r = (r << 1 & 63) ^ (3 if f else 0)
    return r


class Biss(Peer):
    """BiSS-C encoder: acknowledge from the second rising edge, start, control bit, data, inverted CRC6, time-out."""
    def __init__(self, ma, slo, frames):
        self.ma, self.slo, self.frames = ma, slo, frames
        super().__init__()

    def body(self):
        self.drive[self.slo] = 1
        for v, busy, flip in self.frames:
            bits = [1] + [0] * busy + [1, 0] + [v >> k & 1 for k in range(15, -1, -1)]
            c = crc6(v, 16) ^ 63 ^ flip
            bits += [c >> k & 1 for k in range(5, -1, -1)] + [0]
            for b in bits:
                yield from self.edge(self.ma, 1)
                yield 4
                self.drive[self.slo] = b
            yield 10 * US
            self.drive[self.slo] = 1


def biss():
    vs = [(0x1234 << 2 | 3, 3, 0), (0x3FFF << 2 | 2, 9, 0), (0x0F0F << 2 | 3, 5, 8)]
    e = Eng("biss_c", Config(side_base=0, in_base=1, jmp_pin=1, autopush=1, crc_on_in=1, poly=0x30), own=1, clkdiv=4, push=[1] * 3)

    def check(rx, p):
        g = rx[0]
        ok = len(g) == 6 and g[::2] == [v & 0xFFFF for v, _, _ in vs] and g[1] == g[3] != g[5] and g[1] == GOOD
        return [] if ok else [[hex(x) for x in g]]
    r = 0                                                        # what the inverted CRC leaves in the unit
    for _ in range(6):
        r = r >> 1 ^ (0x30 if (r ^ 1) & 1 else 0)
    GOOD = r
    return Case("BiSS-C encoder, 2.5 MHz", [e], [Biss(0, 1, vs)], 90 * US, check)


class Pad(Peer):
    def __init__(self, latch, dat, states, n):
        self.latch, self.dat, self.states, self.n, self.polls = latch, dat, states, n, []
        super().__init__()

    def body(self):
        for s in self.states:
            yield from self.edge(self.latch, 1)
            self.polls.append(self.t)
            self.drive[self.dat] = 1 - (s & 1)
            for k in range(1, self.n + 1):
                yield from self.edge(self.latch + 1, 1)
                self.drive[self.dat] = 1 - (s >> k & 1)


def nes():
    st = [0, 0, 0x81, 0x81, 0x18, 0]
    e = Eng("nes_pad", Config(set_base=0, set_count=2, in_base=2, in_right=1), own=3, clkdiv=SLOW - 1, push=[7])

    def check(rx, p):
        d = [(b - a) / SLOW for a, b in zip(p[0].polls, p[0].polls[1:])]
        return ([] if all(near(x, 16600, .02) for x in d) and len(d) == 5 else ["poll period", d]) + \
               ([] if rx[0] == [0x8100, 0x1800, 0] else [[hex(x) for x in rx[0]]])
    return Case("NES gamepad", [e], [Pad(0, 2, st, 8)], 95000 * SLOW, check)


def bits(v, n):
    return [v >> k & 1 for k in range(n - 1, -1, -1)]


def num(b):
    return int("".join(map(str, b)), 2) if b else 0


class Lcd(Peer):
    """HD44780: takes D4..D7 and RS at the falling E, checks its busy times, keeps the text."""
    def __init__(self):
        self.text, self.cmds, self.err, self.half, self.n, self.free, self.e, self.up = "", [], [], None, 0, 0, 0, 0
        super().__init__()

    def step(self, t, pins):
        e = pins >> 5 & 1
        if e and not self.e:
            self.up = t
            if t < self.free:
                self.err.append("busy at %d" % t)
        if self.e and not e:
            if t - self.up < 0.45 * SLOW:
                self.err.append("E too short")
            v, rs = pins & 15, pins >> 4 & 1
            self.n += 1
            if self.n <= 4:                                      # 8-bit bus until the fourth half
                self.free = t + [4100, 100, 100, 37][self.n - 1] * SLOW
                self.cmds.append(v)
            elif self.half is None:
                self.half = v
            else:
                b, self.half = self.half << 4 | v, None
                self.free = t + (1520 if not rs and b < 4 else 37) * SLOW
                if rs:
                    self.text += chr(b)
                else:
                    self.cmds.append(b)
        self.e = e


def lcd():
    w = lambda b, rs=0, slow=0: slow << 15 | rs << 14 | (b >> 4) << 10 | rs << 9 | (b & 15) << 5
    msg = "PEMU 4 engines"
    e = Eng("hd44780", Config(out_base=0, out_count=5, side_base=5), own=63, clkdiv=SLOW - 1,
            push=[w(0x33, 0, 1), w(0x32, 0, 1), w(0x28), w(0x0C), w(0x06), w(1, 0, 1)] + [w(ord(c), 1) for c in msg])

    def check(rx, p):
        ok = p[0].text == msg and p[0].cmds == [3, 3, 3, 2, 0x28, 0x0C, 6, 1]
        return p[0].err[:3] + ([] if ok else [p[0].text, p[0].cmds])
    return Case("HD44780 display, 4-bit bus", [e], [Lcd()], 34000 * SLOW, check, pull=0)


class TwoWire(Peer):
    """The device side of a two-wire bus. byte(v, first) -> take it?; read() -> next byte to send."""
    def __init__(self, sda, scl, lsb=0, stretch=0):
        self.a, self.c, self.lsb, self.stretch = sda, scl, lsb, stretch
        self.state, self.n, self.v, self.frames, self.pa, self.pc, self.until = "idle", 0, 0, [], 1, 1, 0
        super().__init__()

    def byte(self, v, first):
        return True

    def reading(self):
        return False

    def read(self):
        return 0xFF

    def load(self):
        self.state, self.n, self.v = "tx", 0, self.read()
        self.drive[self.a] = None if self.v >> 7 else 0

    def step(self, t, pins):
        if self.until and t >= self.until:
            self.until, self.drive[self.c] = 0, None
        a, c = pins >> self.a & 1, pins >> self.c & 1
        if c and self.pc and a != self.pa:
            if a:
                self.frames[-1].append("P")
                self.state = "idle"
            else:
                self.frames.append([])
                self.state, self.n, self.v = "rx", 0, 0
        elif c and not self.pc and self.state != "idle":
            if self.state == "rx" and self.n < 8:
                self.v = self.v | a << self.n if self.lsb else self.v << 1 | a
            elif self.state == "tx" and self.n == 8:
                self.more = not a
            self.n += 1
        elif self.pc and not c and self.state != "idle":
            if self.state == "rx" and self.n == 8:
                f = self.frames[-1]
                f.append(self.v)
                self.ok = self.byte(self.v, len(f) == 1)
                self.drive[self.a] = 0 if self.ok else None
            elif self.state == "rx" and self.n == 9:
                self.drive[self.a] = None
                self.n = self.v = 0
                if self.stretch:
                    self.drive[self.c], self.until = 0, t + self.stretch
                if not self.ok:
                    self.state = "idle"
                elif self.reading():
                    self.load()
            elif self.state == "tx":
                if self.n < 8:
                    self.drive[self.a] = None if self.v >> (7 - self.n) & 1 else 0
                elif self.n == 8:
                    self.drive[self.a] = None
                elif self.more:
                    self.load()
                else:
                    self.state = "idle"
        self.pa, self.pc = a, c


def tm1637():
    fr = [[0x40], [0xC0, 0x3F, 0x86, 0x5B, 0x4F], [0x8F]]
    e = Eng("tm1637", Config(side_base=0, side_dir=1, out_base=1, set_base=1, set_count=1, jmp_pin=1, out_right=1, rel_start=1), own=3,
            clkdiv=US - 1, push=[b | (k == len(f) - 1) << 8 for f in fr for k, b in enumerate(f)])
    want = [f + ["P"] for f in fr]
    return Case("TM1637 LED display", [e], [TwoWire(1, 0, lsb=1)], 700 * US,
                lambda rx, p: [] if p[0].frames == want else [p[0].frames], od=3)


class Eeprom(Peer):
    """93C46, 64 x 16."""
    def __init__(self):
        self.mem, self.wen, self.b, self.cs, self.sk, self.err, self.busy, self.out = [0xFFFF] * 64, 0, [], 0, 0, [], 0, []
        super().__init__()
        self.drive[3] = None

    def step(self, t, pins):
        cs, sk, di = pins & 1, pins >> 1 & 1, pins >> 2 & 1
        if cs and not self.cs:
            self.b, self.out, self.up = [], [], t
            self.drive[3] = (0 if t < self.busy else 1) if self.busy else None
        if self.busy and cs:
            self.drive[3] = int(t >= self.busy)
        if cs and sk and not self.sk:
            self.busy = 0 if t >= self.busy else self.busy
            if self.out:
                self.drive[3] = self.out.pop(0)
            else:
                self.b.append(di)
                if len(self.b) == 9:
                    a = num(self.b[3:])
                    if self.b[:3] == [1, 1, 0]:
                        self.out, self.drive[3] = bits(self.mem[a], 16), 0
        if self.cs and not cs:
            self.drive[3] = None
            b = self.b
            if len(b) == 9 and b[:5] == [1, 0, 0, 1, 1]:
                self.wen = 1
            if len(b) == 25 and b[:3] == [1, 0, 1] and self.wen:
                self.mem[num(b[3:9])] = num(b[9:])
                self.busy = t + 300 * US
        self.cs, self.sk = cs, sk


def microwire():
    c = lambda kind, op, a: kind << 14 | (4 | op) << 11 | a << 5
    e = Eng("microwire", Config(set_base=0, set_count=1, side_base=1, out_base=2, in_base=3), own=7, clkdiv=12,
            push=[c(2, 1, 5), 0x1111, c(0, 0, 0x30), c(2, 1, 5), 0xBEEF, c(2, 1, 63), 0x1234, c(1, 2, 5), c(1, 2, 63), c(1, 2, 6)])
    # the first write comes before the write enable and must not change the cell
    return Case("Microwire EEPROM 93C46", [e], [Eeprom()], 1000 * US,
                lambda rx, p: [] if rx[0][-3:] == [0xBEEF, 0x1234, 0xFFFF] and p[0].mem[5] == 0xBEEF and len(rx[0]) == 6 else [[hex(x) for x in rx[0]]])


class Phy(Peer):
    """Ethernet PHY, clause 22; its data comes 300 ns after the clock edge."""
    def __init__(self, addr):
        self.addr, self.reg, self.b, self.mdc, self.q, self.err = addr, [0x100 + k for k in range(32)], [], 1, [], []
        self.later = None
        self.last = -1000
        super().__init__()

    def step(self, t, pins):
        mdc, d = pins & 1, pins >> 1 & 1
        if self.later and t >= self.later[0]:
            self.drive[1], self.later = self.later[1], None
        if mdc and not self.mdc:
            if t - self.last < 0.39 * US:
                self.err.append("clock too fast")
            self.last = t
            if self.q:
                self.later = (t + 15, self.q.pop(0))
            else:
                self.b.append(d)
                b = self.b
                if len(b) > 32 and b[-14:-12] == [0, 1] and all(b[-46:-14]) and len(b) >= 46:
                    op, a, r = num(b[-12:-10]), num(b[-10:-5]), num(b[-5:])
                    if op == 2 and a == self.addr:
                        self.q = [0] + bits(self.reg[r], 16) + [None]
                        self.b = []
                if len(b) >= 64 and b[-32:-28] == [0, 1, 0, 1] and all(b[-64:-32]):
                    if num(b[-28:-23]) == self.addr and b[-18:-16] == [1, 0]:
                        self.reg[num(b[-23:-18])] = num(b[-16:])
                    self.b = []
        self.mdc = mdc


def mdio():
    c = lambda op, a, r: 1 << 14 | op << 12 | a << 7 | r << 2 | (2 if op == 1 else 0)
    e = Eng("mdio_ctrl", Config(side_base=0, out_base=1, set_base=1, set_count=1, in_base=1), own=3, clkdiv=4,
            push=[c(2, 7, 2), c(1, 7, 4), 0x91E1, c(2, 7, 4), c(1, 3, 2), 0, c(2, 7, 2), c(2, 6, 2)])
    want = [0x102, 0x91E1, 0x102, 0xFFFF]                        # no PHY 6: the pull-up reads as ones
    return Case("MDIO controller, 2.5 MHz", [e], [Phy(7)], 190 * US,
                lambda rx, p: p[0].err[:2] + ([] if rx[0] == want else [[hex(x) for x in rx[0]]]))


class Avr(Peer):
    """AVR in serial programming mode; misses the first attempt."""
    def __init__(self):
        self.sck = self.rst = 1
        self.b, self.o, self.tries, self.on, self.page, self.flash, self.low = [], [], 0, 0, {}, {}, 0
        super().__init__()

    def answer(self):
        """The level for the next bit: every byte echoes the one before, the fourth one carries data."""
        n = len(self.b)
        by = [num(self.b[k:k + 8]) for k in range(0, n - 7, 8)]
        if n < 8 or not self.tries:
            return 0
        v = by[n // 8 - 1]
        if n >= 24:
            a = (by[1] << 8 | by[2]) * 2 + (by[0] >> 3 & 1)
            v = {0x20: self.flash.get(a, 0xFF), 0x28: self.flash.get(a, 0xFF), 0x30: [0x1E, 0x95, 0x0F, 0][by[2] & 3]}.get(by[0], v)
        return v >> (7 - n % 8) & 1

    def step(self, t, pins):
        sck, mosi, rst = pins & 1, pins >> 1 & 1, pins >> 3 & 1
        if self.rst and not rst:
            self.b, self.low, self.on = [], t, 0
        if not rst and t - self.low > 20000 * SLOW:
            if sck and not self.sck:
                self.b.append(mosi)
                if len(self.b) == 32:
                    b = [num(self.b[k:k + 8]) for k in range(0, 32, 8)]
                    if b[:2] == [0xAC, 0x53]:
                        self.tries += 1
                        self.on = int(self.tries > 1)
                    elif self.on and b[0] in (0x40, 0x48):
                        self.page[b[2] * 2 + (b[0] >> 3 & 1)] = b[3]
                    elif self.on and b[0] == 0x4C:
                        base = (b[1] << 8 | b[2]) * 2
                        self.flash.update({base + k: v for k, v in self.page.items()})
                    self.last, self.b = self.b, []
            if self.sck and not sck:
                self.drive[2] = self.answer()
        else:
            self.drive[2] = 1
        self.sck, self.rst = sck, rst


def avr():
    ins = [0x30000100, 0x40000112, 0x48000134, 0x4C002000, 0x20002100, 0x28002100, 0x20002200]
    e = Eng("avr_isp", Config(side_base=0, out_base=1, in_base=2, set_base=3, set_count=1), own=11, clkdiv=5,
            push=[x for i in ins for x in (i >> 16, i & 0xFFFF)])

    def check(rx, p):
        g = [x & 255 for x in rx[0][2::2]]
        return [] if len(rx[0]) == 15 and [g[0], g[4], g[5], g[6]] == [0x95, 0x12, 0x34, 0xFF] and p[0].tries == 2 else [len(rx[0]), [hex(x) for x in g], p[0].tries]
    return Case("AVR in-system programmer", [e], [Avr()], 56000 * SLOW, check)


def crc16(data):
    r = 0
    for b in data:
        r ^= b << 8
        for _ in range(8):
            r = (r << 1 ^ (0x1021 if r >> 15 else 0)) & 0xFFFF
    return r


class SdCard(Peer):
    def __init__(self):
        self.sck, self.idle, self.b, self.q, self.err, self.cmds = 0, 0, [], [], [], []
        super().__init__()

    def data(self, a):
        return [(a * 7 + k * 13 + (k >> 8)) & 255 for k in range(512)]

    def step(self, t, pins):
        sck, mosi, cs = pins & 1, pins >> 1 & 1, pins >> 3 & 1
        if cs:
            self.b, self.q, self.drive[2] = [], [], None
            self.idle += sck and not self.sck
        elif sck and not self.sck:
            self.b.append(mosi)
            if len(self.b) == 48:
                c = [num(self.b[k:k + 8]) for k in range(0, 48, 8)]
                if self.idle < 74:
                    self.err.append("only %d clocks before the first command" % self.idle)
                self.cmds.append(c[0])
                if c[0] == 0x40 and c[5] == 0x95:
                    r = [0xFF, 0x01]
                else:
                    a = num(self.b[8:40])
                    d = self.data(a)
                    r = [0xFF, 0xFF, 0x00] + [0xFF] * 5 + [0xFE] + d
                    k = crc16(d) ^ (a == 9)                      # block 9 has a bad CRC
                    r += [k >> 8, k & 255]
                self.q = [x for v in r for x in bits(v, 8)]
        elif self.sck and not sck:
            self.drive[2] = self.q.pop(0) if self.q else 1
        self.sck = sck


def sd():
    c = lambda n, a, crc=0xFF: [0x4000 | n << 8 | a >> 24, a >> 8 & 0xFFFF, (a & 255) << 8 | crc]
    e = Eng("sd_spi", Config(side_base=0, out_base=1, out_count=1, in_base=2, jmp_pin=2, set_base=3, set_count=1,
                             autopull=1, autopush=1, crc_on_in=1, poly=0x8408), own=11, clkdiv=4,
            push=[0] + c(0, 0, 0x95) + [256] + c(17, 5) + [256] + c(17, 9))

    def check(rx, p):
        g, w = rx[0], [1]
        for a in (5, 9):
            d = p[0].data(a)
            w += [0] + [d[k] << 8 | d[k + 1] for k in range(0, 512, 2)] + [crc16(d) ^ (a == 9)]
            w.append(0 if a == 5 else None)
        bad = [k for k, (x, y) in enumerate(zip(g, w)) if (x == 0 if y is None else x != y)]
        return p[0].err + ([] if len(g) == len(w) and not bad else [len(g), len(w), bad[:5]])
    return Case("SD card in SPI mode, block read with CRC", [e], [SdCard()], 3600 * US, check, host_gap=280)


class QuadFlash(Peer):
    def __init__(self):
        self.sck, self.n, self.b, self.log = 0, 0, [], []
        super().__init__()

    def data(self, a):
        return (a * 29 + (a >> 8) * 3 + 7) & 255

    def step(self, t, pins):
        cs, sck, io = pins >> 4 & 1, pins >> 5 & 1, pins & 15
        if cs:
            self.n, self.b = 0, []
            for k in range(4):
                self.drive[k] = None
        elif sck and not self.sck:
            self.n += 1
            if self.n <= 8:
                self.b.append(io & 1)
            elif self.n <= 16:
                self.b += bits(io, 4)
                if self.n == 16:
                    self.log.append((num(self.b[:8]), num(self.b[8:32]), num(self.b[32:])))
        elif self.sck and not sck and self.n >= 20 and self.log[-1][0] == 0xEB:
            k = self.n - 20
            v = self.data(self.log[-1][1] + k // 2) >> (0 if k & 1 else 4) & 15
            for i in range(4):
                self.drive[i] = v >> i & 1
        self.sck = sck


def qspi():
    rd = [(0x012345, 6), (0xFFFF00, 1)]
    e = Eng("qspi_read", Config(out_base=0, out_count=4, set_base=0, set_count=4, in_base=0, side_base=4, autopull=1, autopush=1), own=63,
            clkdiv=1, push=[x for a, n in rd for x in (0xEB00 | n - 1, a >> 8, (a & 255) << 8 | 0xFF)])

    def check(rx, p):
        f = p[0]
        want = [f.data(a + 2 * k) << 8 | f.data(a + 2 * k + 1) for a, n in rd for k in range(n)]
        return [] if rx[0] == want and f.log == [(0xEB, a, 0xFF) for a, _ in rd] else [f.log, [hex(x) for x in rx[0]], [hex(x) for x in want]]
    return Case("Quad SPI flash, 6 MHz x 4", [e], [QuadFlash()], 80 * US, check)


class EmReader(Peer):
    """Makes the 125 kHz carrier and looks at the coil switch once per period."""
    def __init__(self, carrier, coil):
        self.c, self.p, self.s = carrier, coil, []
        super().__init__()

    def body(self):
        yield 20
        while True:
            self.drive[self.c] = 1
            yield 20
            self.drive[self.c] = 0
            self.s.append(self.lvl(self.p))
            yield 20


def em4100():
    tag = 0x0600A3C1F7
    e = Eng("em4100_tag", Config(out_base=0, out_count=1, jmp_pin=1, crc_on_in=1, poly=1), own=1, clkdiv=0,
            push=[tag >> 24, tag >> 8 & 0xFFFF, (tag & 255) << 8])
    nb = [tag >> 4 * k & 15 for k in range(9, -1, -1)]
    col = 0
    for x in nb:
        col ^= x
    want = [1] * 9 + [b for x in nb for b in bits(x, 4) + [bin(x).count("1") & 1]] + bits(col, 4) + [0]

    def check(rx, p):
        s = p[0].s
        run = [k for k in range(1, len(s)) if s[k] != s[k - 1]]
        lens = {b - a for a, b in zip(run[1:], run[2:])}
        k0 = next((k for k in run if s[k]), 0)                   # first half bit of the header: 0, second half: 1
        b = [(s[k], s[k + 32]) for k in range(k0 - 16, len(s) - 40, 64)]
        g = [y for x, y in b]
        err = [] if lens <= {32, 64} else ["half bits", lens]
        return err + ([] if all(x != y for x, y in b) and g[:64] == want and g[64:128] == want else ["bits", [k for k, (x, y) in enumerate(zip(g, want * 2)) if x != y], len(g)])
    return Case("EM4100 125 kHz tag", [e], [EmReader(1, 0)], 40 * 64 * 132, check, pull=0)


def spdif():
    n = 404
    ws = [rnd.getrandbits(16) for _ in range(n)]
    e = Eng("spdif_tx", Config(out_base=0, out_count=1, set_base=0, set_count=1, in_base=0, out_right=1, crc_on_out=1, poly=1), own=1, push=ws)

    def check(rx, p):
        log = [t for t, _ in p[0].log[1:]]
        if p[0].log[0][1]:                                       # the first cells were out before the log began
            log.insert(0, log[0] - 24)
        d = [(b - a) / 8 for a, b in zip(log, log[1:])]
        if any(x not in (1, 2, 3) for x in d):
            return ["cell lengths", sorted(set(d))[:8]]
        sub, k = [], 0
        while k < len(d):
            if d[k] != 3:
                return ["preamble expected", k]
            kind = {(3, 1, 1, 3): "B", (3, 3, 1, 1): "M", (3, 2, 1, 2): "W"}.get(tuple(d[k:k + 4]))
            k, b = k + 4, []
            while len(b) < 28 and k < len(d):
                b.append(1 if d[k] == 1 else 0)
                if d[k] == 1 and k + 1 < len(d) and d[k + 1] != 1:
                    return ["half bit alone", len(sub), len(b)]
                k += 1 + (d[k] == 1)
            if len(b) == 28:
                sub.append((kind, sum(x << i for i, x in enumerate(b[8:24])), sum(b) & 1, any(b[:8] + b[24:27])))
        want = [("W" if i & 1 else "M" if i % 384 else "B", w, 0, False) for i, w in enumerate(ws)]
        bad = [i for i, (x, y) in enumerate(zip(sub, want)) if x != y]
        return [] if len(sub) >= 390 and not bad else [len(sub), [(i, sub[i], want[i]) for i in bad[:2]]]
    return Case("S/PDIF transmit, 48 kHz at 49.152 MHz", [e], [Log(1)], 512 * 393 + 600, check, pull=0)


def flexray():
    fr = [[rnd.getrandbits(16) for _ in range(n)] for n in (4, 9)]
    e = Eng("flexray_tx", Config(out_base=0, set_base=0, set_count=2, tx_mode=1), own=3, clkdiv=4, push=[x for f in fr for x in [len(f) - 1] + f])

    def check(rx, p):
        err, got, L = [], [], p[0].log
        at = lambda t: next(v for a, v in reversed(L) if a <= t)
        on = [t for (t, v), (_, u) in zip(L[1:], L) if not v & 2 and u & 2]
        off = [t for (t, v), (_, u) in zip(L[1:], L) if v & 2 and not u & 2 and t > on[0]]
        for a, b in zip(on, off):
            r = next(t for t, v in L if t > a and v & 1)         # frame start
            if not 15 <= r - a <= 75:
                err.append("transmission start %d" % (r - a))
            n = (b - r) // 5
            s = [at(r + 5 * k + 2) & 1 for k in range(n)] + [None]
            if any((t - r) % 5 for t, v in L if r < t < b):
                err.append("bit grid")
            by, k = [], 1
            while s[k:k + 2] == [1, 0]:
                by.append(num(s[k + 2:k + 10]))
                k += 10
            if s[0] != 1 or s[k:k + 2] != [0, 1] or n - k > 5:
                err.append("frame end")
            got.append([by[k] << 8 | by[k + 1] for k in range(0, len(by) - 1, 2)])
        return err[:3] + ([] if got == fr else [got, fr])
    return Case("FlexRay frame, 10 Mbit/s", [e], [Log(3)], 130 * US, check)


def crc8(data):
    r = 0
    for b in data:
        r ^= b
        for _ in range(8):
            r = (r << 1 ^ (7 if r >> 7 else 0)) & 255
    return r


class SmbusDevice(TwoWire):
    """A battery gauge at address 0x0B with word registers and PEC; bad: sends a wrong PEC for register 0x0A."""
    def __init__(self, sda, scl, stretch):
        self.reg, self.bad, self.out = {0x09: 0x2EE0, 0x0A: 0x1234}, 0, []
        super().__init__(sda, scl, 0, stretch)

    def byte(self, v, first):
        f = self.frames[-1]
        if first:
            if v >> 1 != 0x0B:
                return False
            if v & 1:
                w = self.reg[self.frames[-2][1]]
                h = self.frames[-2] + [v, w & 255, w >> 8]
                self.out = [w & 255, w >> 8, crc8(h) ^ (self.frames[-2][1] == 0x0A)]
        elif len(f) == 5:
            if crc8(f):
                self.bad += 1
                return False
            self.reg[f[1]] = f[2] | f[3] << 8
        return True

    def reading(self):
        return self.frames[-1][0] & 1

    def read(self):
        return self.out.pop(0) if self.out else 0xFF


def smbus():
    e = Eng("smbus_pec", Config(out_base=0, out_count=1, set_base=0, set_count=1, in_base=0, jmp_pin=0, side_base=1, side_dir=1,
                                rel_start=1, crc_on_in=1, poly=0xE0), own=3, clkdiv=124)
    a = e.prog.labels
    c = lambda name, b=0: a[name] << 8 | b
    rd = lambda r: [c("start", 0x16), c("send", r), c("restart", 0x17), c("read"), c("read"), c("read_pec")]
    e.push = rd(0x09) + [c("start", 0x16), c("send", 0x0C), c("send", 0xCD), c("send", 0xAB), c("write_pec")] + rd(0x0C) + rd(0x0A) + [c("start", 0x40)] + rd(0x09)

    def check(rx, p):
        g = rx[0]
        ok = g[:3] == [0xE0, 0x2E, 0] and g[3:6] == [0xCD, 0xAB, 0] and g[6:8] == [0x34, 0x12] and g[8] and g[9:] == [0xFFFF, 0xE0, 0x2E, 0]
        return [] if ok and not p[0].bad and sum(f[-1] == "P" for f in p[0].frames) == 6 else [[hex(x) for x in g], p[0].frames, p[0].bad]
    return Case("SMBus with packet error check", [e], [SmbusDevice(0, 1, 20 * US)], 5600 * US, check, od=3)


class Bus8080(Peer):
    """An 8080-style processor: 400 ns strobes, data sampled at their end, written data held for 80 ns."""
    def __init__(self, todo):
        self.todo, self.got = todo, []
        super().__init__()

    def data(self, v):
        for k in range(8):
            self.drive[k] = None if v is None else v >> k & 1

    def access(self, wr, a, v=0):
        self.drive.update({11: 0, 14: a})
        yield 5
        if wr:
            self.data(v)
        self.drive[13 if wr else 12] = 0
        yield 20
        r = self.pins & 255
        self.drive[13 if wr else 12] = 1
        yield 4
        self.data(None)
        self.drive[11] = 1
        yield 20
        return r

    def body(self):
        self.drive.update({11: 1, 12: 1, 13: 1, 14: 0})
        yield 2000
        for wr, a, v in self.todo:
            r = yield from self.access(wr, a, v)
            if not wr:
                self.got.append(r)


def i8080():
    todo = [(0, 1, 0), (0, 0, 0), (0, 0, 0), (0, 1, 0), (1, 0, 0x41), (1, 1, 0x99), (1, 0, 0xFE), (0, 1, 0)]
    e = Eng("i8080_device", Config(out_base=0, out_count=8, in_base=11), own=255, push=[0x12, 0xA5])

    def check(rx, p):
        g = p[0].got
        return [] if g == [3, 0x12, 0xA5, 2, 2] and rx[0] == [0x41, 0x199, 0xFE] else [g, rx[0]]
    return Case("8080 bus peripheral, 400 ns strobes", [e], [Bus8080(todo)], 6000, check)


class Z80(Peer):
    """Z80 memory cycles at 2.5 MHz: MREQ and RD from the middle of T1, WR from the middle of T2, WAIT sampled there."""
    T = 20

    def __init__(self, todo):
        self.todo, self.got, self.waits = todo, [], 0
        super().__init__()

    def body(self):
        self.drive.update({11: 1, 12: 1, 13: 1, 14: 0, 15: 0})
        yield 2000
        T = self.T
        for wr, a, v in self.todo:
            self.drive.update({14: a & 1, 15: a >> 1})
            yield T // 2
            self.drive[11] = 0
            if wr:
                self.drive.update({k: v >> k & 1 for k in range(8)})
            else:
                self.drive[12] = 0
            yield T
            if wr:
                self.drive[13] = 0
            while not self.lvl(9):
                self.waits += 1
                yield T
            yield T
            if not wr:
                self.got.append(self.pins & 255)
            self.drive.update({11: 1, 12: 1, 13: 1})
            yield T // 2
            self.drive.update({k: None for k in range(8)})


def z80():
    todo = [(0, 0, 0), (0, 1, 0), (1, 2, 0x77), (0, 2, 0), (1, 0, 0x18), (1, 1, 0xFE), (0, 1, 0), (0, 0, 0), (0, 3, 0)]
    e = Eng("z80_memory", Config(out_base=0, out_count=8, set_base=9, set_count=1, in_base=11), own=0x2FF)

    def check(rx, p):
        g = p[0].got
        ok = g == [0xC3, 0x5A, 0x77, 0xFE, 0x18, 0xFF] and rx[0] == [0x277, 0x018, 0x1FE]
        return [] if ok and p[0].waits <= 12 else [[hex(x) for x in g], [hex(x) for x in rx[0]], p[0].waits]
    return Case("Z80 bus memory with WAIT, 2.5 MHz", [e], [Z80(todo)], 5000, check)


class GpibTalker(Peer):
    """Controller and talker with the three-wire handshake; low = 1 on every line."""
    def __init__(self, todo):
        self.todo, self.err, self.done = todo, [], 0
        super().__init__()

    def body(self):
        self.drive.update({k: 1 for k in list(range(8)) + [11, 12, 13]})
        yield 1000
        for atn, eoi, v in self.todo:
            self.drive.update({k: 1 - (v >> k & 1) for k in range(8)})
            self.drive.update({12: 1 - atn, 13: 1 - eoi})
            yield 100                                            # 2 us settling
            yield from self.wait(lambda: self.lvl(14))
            if self.lvl(15):
                self.err.append("NDAC high before DAV")
            self.drive[11] = 0
            yield from self.wait(lambda: self.lvl(15))
            if self.lvl(14):
                self.err.append("NRFD high at the end of the handshake")
            self.drive[11] = 1
            yield from self.wait(lambda: not self.lvl(15))
            self.done += 1


def gpib():
    msg = b"MEAS 1.25"
    todo = [(0, 0, 0x55), (1, 0, 0x3F), (1, 0, 0x24)] + [(0, int(k == len(msg) - 1), c) for k, c in enumerate(msg)]
    todo += [(1, 0, 0x3F), (1, 0, 0x25), (0, 1, 0x66), (1, 0, 0x24), (0, 1, 0x77)]
    want = [c | (k == len(msg) - 1) << 8 for k, c in enumerate(msg)] + [0x177]
    e = Eng("gpib_listener", Config(in_base=0, set_base=14, set_count=2), own=0xC000)
    return Case("IEEE 488 listener", [e], [GpibTalker(todo)], 500 * US,
                lambda rx, p: p[0].err[:2] + ([] if rx[0] == want and p[0].done == len(todo) else [rx[0], p[0].done]), host_gap=1500)


class CecInitiator(Peer):
    def __init__(self, pin, msgs, k):
        self.p, self.msgs, self.k, self.acks, self.err = pin, msgs, k * SLOW, [], []
        super().__init__()

    def low(self, us, total):
        self.drive[self.p] = 0
        yield us * self.k
        self.drive[self.p] = None
        yield (total - us) * self.k

    def body(self):
        yield 3000 * SLOW
        for m in self.msgs:
            yield from self.low(3700, 4500)
            a = []
            for n, b in enumerate(m):
                for x in bits(b, 8) + [int(n == len(m) - 1)]:
                    yield from self.low(600 if x else 1500, 2400)
                self.drive[self.p] = 0
                yield 600 * self.k
                self.drive[self.p] = None
                yield 450 * self.k
                a.append(self.lvl(self.p))
                t = self.t
                yield from self.wait(lambda: self.lvl(self.p))
                low = (self.t - t + 1050 * self.k) / SLOW        # allowed: 1.3 to 1.7 ms
                if not a[-1] and not 1300 < low < 1700:
                    self.err.append("acknowledge %d us long" % low)
                yield 1350 * self.k - (self.t - t)
                if a[-1]:
                    break
            self.acks.append(a)
            yield 7 * 2400 * SLOW


def cec():
    ms = [[0x04, 0x82, 0x10], [0x05, 0x36], [0x04]]
    e = Eng("cec_follower", Config(in_base=0, jmp_pin=0, set_base=0, set_count=1, rel_start=1), own=1, clkdiv=25 * SLOW - 1)
    want = [0x04 << 1, 0x82 << 1, 0x10 << 1 | 1, 0x04 << 1 | 1]
    return Case("HDMI-CEC follower", [e], [CecInitiator(0, ms, 1.02)], 205000 * SLOW,
                lambda rx, p: p[0].err[:2] + ([] if rx[0] == want and p[0].acks == [[0, 0, 0], [1], [0]] else [rx[0], p[0].acks]), od=1)


class LinCommander(Peer):
    def __init__(self, pin, frames, bit):
        self.p, self.frames, self.bit, self.got = pin, frames, bit, []
        super().__init__()

    def send(self, bs):
        t = self.t
        for k, b in enumerate(bs):
            self.drive[self.p] = None if b else 0
            yield round(t + (k + 1) * self.bit) - self.t

    def body(self):
        p, T = self.p, self.bit
        yield 20 * T
        for pid, data in self.frames:
            yield from self.send([0] * 13 + [1])
            for b in [0x55, pid] + data:
                yield from self.send([0] + bits(b, 8)[::-1] + [1])
            r = []
            while (yield from self.wait(lambda: not self.lvl(p), 12 * T)):
                yield 1.5 * T
                v = 0
                for k in range(8):
                    v |= self.lvl(p) << k
                    yield T
                r.append(v if self.lvl(p) else -1)
            self.got.append(r)


def lin():
    def ck(d):
        s = sum(d)
        while s > 255:
            s = (s & 255) + (s >> 8)
        return 255 - s
    T = SLOW * 1e6 / 19200
    new = [0xF0, 0x81, 0xFF, 0x7E]
    d = [0x12, 0xAB]
    fr = [(0xA3, []), (0x50, d + [ck([0x50] + d)]), (0xE2, []), (0xA3, [])]
    e = Eng("lin_responder", Config(in_base=0, jmp_pin=0, set_base=0, set_count=1, out_base=0, rel_start=1, out_right=1, in_right=1), own=1,
            **div(T / 8), push=new)
    old = [0x11, 0x22, 0x33, 0x44]                               # from the program, if the first frame is before the host
    ans, first = [x + [ck([0xA3] + x)] for x in (new, old)]
    return Case("LIN responder, 19.2 kbit/s, 1.5 % off", [e], [LinCommander(0, fr, T * 1.015)], round(480 * T),
                lambda rx, p: [] if p[0].got[0] in (ans, first) and p[0].got[1:] == [[], [], ans] and rx[0] == fr[1][1] else [p[0].got, rx[0]], od=1)


def crc_modbus(d):
    r = 0xFFFF
    for b in d:
        r ^= b
        for _ in range(8):
            r = r >> 1 ^ (0xA001 if r & 1 else 0)
    return [r & 255, r >> 8]


class ModbusClient(Peer):
    def __init__(self, tx, rx, reqs, bit):
        self.i, self.o, self.reqs, self.bit, self.got, self.err = tx, rx, reqs, bit, [], []
        super().__init__()

    def body(self):
        T = self.bit
        self.drive[self.o] = 1
        yield 40 * T
        for q in self.reqs:
            for b in q:
                for x in [0] + bits(b, 8)[::-1] + [1]:
                    self.drive[self.o] = x
                    yield T
            r, t = [], self.t
            while (yield from self.wait(lambda: self.lvl(self.i + 1) and not self.lvl(self.i), 60 * T)):
                if not r and self.t - t < 34 * T:
                    self.err.append("answer after %.1f bits" % ((self.t - t) / T))
                yield 1.5 * T
                v = 0
                for k in range(8):
                    v |= self.lvl(self.i) << k
                    yield T
                r.append(v if self.lvl(self.i) and self.lvl(self.i + 1) else -1)
                t = self.t
            if self.lvl(self.i + 1):
                self.err.append("driver still on")
            self.got.append(r)


def modbus():
    f = lambda *d: list(d) + crc_modbus(d)
    bad = f(17, 3, 0, 1, 0, 1)
    bad[7] ^= 0x10
    qs = [f(17, 3, 0, 3, 0, 2), f(17, 6, 0, 5, 0xBE, 0xEF), bad, f(18, 3, 0, 1, 0, 1), f(17, 3, 0, 4, 0, 3), f(17, 4, 0, 0, 0, 1)]
    want = [f(17, 3, 4, 0x16, 0x17, 0x18, 0x19), qs[1], [], [], f(17, 3, 6, 0x18, 0x19, 0xBE, 0xEF, 0x1C, 0x1D), f(17, 0x84, 1)]
    T = SLOW * 1e6 / 19200
    e = Eng("modbus_server", Config(set_base=0, set_count=2, out_base=0, in_base=2, jmp_pin=2, out_right=1, in_right=1, crc_on_in=1, poly=0xA001),
            own=3, **div(T / 8))
    return Case("Modbus RTU server, 19.2 kbit/s", [e], [ModbusClient(0, 2, qs, T)], round(1400 * T),
                lambda rx, p: p[0].err[:2] + ([] if p[0].got == want else [p[0].got]))


class BusController(Peer):
    """MIL-STD-1553B: plays messages of (is command, word, parity error) and keeps what the terminal sends."""
    def __init__(self, msgs):
        self.msgs, self.end = msgs, []
        super().__init__()

    def body(self):
        self.drive.update({2: 0, 3: 0})
        yield 300 * US
        for m in self.msgs:
            for cmd, w, bad in m:
                h = [1] * 3 + [0] * 3 if cmd else [0] * 3 + [1] * 3
                for b in bits(w, 16) + [(bin(w).count("1") + 1 + bad) & 1]:
                    h += [b, 1 - b]
                for x in h:
                    self.drive.update({2: x, 3: 1 - x})
                    yield 25
            self.end.append(self.t - 25)                         # middle of the parity bit
            self.drive.update({2: 0, 3: 0})
            yield 100 * US


def mil1553():
    cmd = lambda rt, tr, n: rt << 11 | tr << 10 | 1 << 5 | n
    d = [0x1234, 0xFF00, 0x0000]
    mem = [0xA5A5, 0x0001, 0xFFFF, 0x7E57]
    ms = [[(1, cmd(5, 0, 3), 0)] + [(0, x, 0) for x in d], [(1, cmd(5, 1, 4), 0)], [(1, cmd(6, 1, 1), 0)], [(1, cmd(5, 1, 1), 1)],
          [(1, cmd(5, 1, 1), 0)]]
    e = Eng("mil1553_rt", Config(in_base=2, jmp_pin=2, set_base=0, set_count=2, crc_on_in=1, crc_on_out=1, poly=1), own=3, clkdiv=4, push=mem)

    def check(rx, p):
        L, err, got = p[1].log, [], []
        k = 0
        while k < len(L):
            if L[k][1] in (0, 3):
                k += 1
                continue
            a = L[k][0]
            j = k
            while j < len(L) and L[j][1]:
                j += 1
            if j == len(L):
                break
            n = (L[j][0] - a) / 25
            h, i = [], k
            for q in range(round(n)):
                while i + 1 < j and L[i + 1][0] <= a + 25 * q + 12:
                    i += 1
                h.append(L[i][1] & 1)
            if n % 40 or any((t - a) % 25 for t, _ in L[k:j]):
                err.append("timing %.2f" % n)
            ws = []
            for q in range(0, len(h) - 39, 40):
                w = h[q:q + 40]
                b = w[6::2]
                if any(x == y for x, y in zip(b, w[7::2])) or w[:6] != ([0, 0, 0, 1, 1, 1] if ws else [1, 1, 1, 0, 0, 0]) or not sum(b) & 1:
                    err.append("word")
                ws.append(num(b[:16]))
            gap = min(a + 75 - x for x in p[0].end if x < a) / US
            if not 4 <= gap <= 12:
                err.append("answer after %.1f us" % gap)
            got.append(ws)
            k = j
        ok = got == [[5 << 11], [5 << 11] + mem, [5 << 11, mem[0]]]
        want = [cmd(5, 0, 3) << 5 & 0xFFFF] + d + [cmd(5, 1, 4) << 5 & 0xFFFF, cmd(5, 1, 1) << 5 & 0xFFFF]
        return err[:3] + ([] if ok else [[[hex(x) for x in g] for g in got]]) + ([] if rx[0] == want else [[hex(x) for x in rx[0]]])
    return Case("MIL-STD-1553B remote terminal", [e], [BusController(ms), Log(3)], 1100 * US, check, pull=0)


CASES = [nec_tx, rc5_tx, sirc_tx, dali_tx, dshot, servo, dcc, irda, stepper, tdm,
         dht22, hx711, i2s_rx, rc6, midi, sbus, wiegand, arinc_rx, pdm, ssi, biss, nes,
         lcd, tm1637, microwire, mdio, avr, sd, qspi, em4100, spdif, flexray, smbus,
         i8080, z80, gpib, cec, lin, modbus, mil1553]

if __name__ == "__main__":
    pick = [c for c in CASES if len(sys.argv) < 2 or c.__name__ in sys.argv[1:]]
    from multiprocessing import get_context
    with get_context("fork").Pool(6) as p:
        sys.exit(1 if sum(p.map(_one, pick, 1)) else 0)
