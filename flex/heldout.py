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


CASES = [nec_tx, rc5_tx, sirc_tx, dali_tx, dshot, servo, dcc, irda, stepper, tdm]

if __name__ == "__main__":
    pick = [c for c in CASES if len(sys.argv) < 2 or c.__name__ in sys.argv[1:]]
    from multiprocessing import get_context
    with get_context("fork").Pool(6) as p:
        sys.exit(1 if sum(p.map(_one, pick, 1)) else 0)
