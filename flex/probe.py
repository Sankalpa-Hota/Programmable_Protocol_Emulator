#!/usr/bin/env python3
"""The probe set: 12 drawn protocols on the present RTL's instruction set. See DRAW.md and FINDINGS.md."""
import random, sys
from rig import Case, Config, Eng, Peer, MHZ, report, run_model

US = MHZ
rnd = random.Random(1)


class Rx429(Peer):
    """ARINC 429 receiver: checks pulse width, bit period and gap, returns 32-bit words."""
    def __init__(self, a, b, bit):
        self.a, self.b, self.bit, self.words, self.err = a, b, bit, [], []
        super().__init__()

    def body(self):
        bits, last = [], None
        while True:
            ok = yield from self.wait(lambda: self.lvl(self.a) or self.lvl(self.b), 3 * self.bit)
            if not ok:
                if bits:
                    self.words.append(sum(v << k for k, v in enumerate(bits)))
                    if len(bits) != 32:
                        self.err.append("%d bits" % len(bits))
                bits, last = [], None
                yield 1
                continue
            t = self.t
            if last is not None and abs(t - last - self.bit) > self.bit * 0.025:
                self.err.append("bit period %d" % (t - last))
            last = t
            v = self.lvl(self.a)
            if self.lvl(self.a) and self.lvl(self.b):
                self.err.append("both legs high")
            yield from self.wait(lambda: not self.lvl(self.a) and not self.lvl(self.b))
            if abs(self.t - t - self.bit / 2) > self.bit * 0.05:
                self.err.append("pulse %d" % (self.t - t))
            bits.append(v)


def arinc_tx():
    ws = [rnd.getrandbits(31) for _ in range(4)]
    ws = [w | ((bin(w).count("1") + 1) & 1) << 31 for w in ws]
    e = Eng("arinc429_tx", Config(set_base=0, set_count=2, out_right=1, autopull=1), own=3, clkdiv=US - 1,
            push=[x for w in ws for x in (w & 0xFFFF, w >> 16)])
    return Case("ARINC 429 transmit, 100 kbit/s", [e], [Rx429(0, 1, 10 * US)], 1700 * US,
                lambda rx, p: p[0].err + ([] if p[0].words == ws else ["words"]), pull=0xFFFC)


class DmxRx(Peer):
    """DMX512 receiver by edge times: break >= 92 us, mark >= 12 us, 4 us bits, two stop bits."""
    def __init__(self, pin):
        self.pin, self.log = pin, []
        super().__init__()

    def body(self):
        last, t = self.lvl(self.pin), 0
        while True:
            yield from self.wait(lambda: self.lvl(self.pin) != last)
            self.log.append((last, self.t - t))
            last, t = self.lvl(self.pin), self.t

    def frames(self):
        out, lv = [], []
        for v, n in self.log[1:]:
            if v == 0 and n >= 88 * US:
                out.append([n / US, None])
                lv = []
                continue
            if out and out[-1][1] is None:
                out[-1][1] = n / US
                continue
            if out:
                lv = lv + [v] * round(n / (4 * US))
                out[-1] = out[-1][:2] + [lv]
        res = []
        for f in out:
            b, by = f[2] + [1] * 12, []
            while 0 in b:
                k = b.index(0)
                if b[k + 9:k + 11] != [1, 1]:
                    return ["framing"]
                by.append(sum(x << i for i, x in enumerate(b[k + 1:k + 9])))
                b = b[k + 11:]
            res.append((f[0] >= 92, f[1] >= 12, by))
        return res


def dmx_tx():
    fr = [[0] + [rnd.getrandbits(8) for _ in range(12)] for _ in range(2)]
    e = Eng("dmx512_tx", Config(set_base=0, set_count=1, out_base=0, out_right=1), own=1, clkdiv=US // 2 - 1,
            push=[(b << 1) | (k == 0) for f in fr for k, b in enumerate(f)])
    return Case("DMX512 transmit, 2 frames", [e], [DmxRx(0)], 1700 * US,
                lambda rx, p: [] if p[0].frames() == [(True, True, f) for f in fr] else [p[0].frames()])


def crc16x25(bits):
    c = 0xFFFF
    for b in bits:
        c = (c >> 1) ^ (0x8408 if (c ^ b) & 1 else 0)
    return c


class HdlcTx(Peer):
    def __init__(self, d, ck, frames, half):
        self.d, self.ck, self.half = d, ck, half
        flag = [0, 1, 1, 1, 1, 1, 1, 0]
        s = flag * 2
        for f in frames:
            bits = [(b >> k) & 1 for b in f for k in range(8)]
            c = crc16x25(bits) ^ 0xFFFF
            bits += [(c >> k) & 1 for k in range(16)]
            run = 0
            for b in bits:
                s.append(b)
                run = run + 1 if b else 0
                if run == 5:
                    s.append(0)
                    run = 0
            s += flag
        self.s = s + flag
        super().__init__()

    def body(self):
        self.drive = {self.d: 0, self.ck: 0}
        yield 200
        for b in self.s:
            self.drive = {self.d: b, self.ck: 0}
            yield self.half
            self.drive = {self.d: b, self.ck: 1}
            yield self.half


def hdlc_rx():
    fr = [[0xFF, 0x03, 0x7E, 0xFF, 0xFF, 0x1F], [rnd.getrandbits(8) for _ in range(20)]]
    e = Eng("hdlc_rx", Config(in_base=0, jmp_pin=0, in_right=1, autopush=1, push_thresh=8, crc_on_in=1, poly=0x8408))

    def check(rx, p):
        good, cur, k, w = crc16x25([0] * 0), [], 0, rx[0]
        want = 0xF0B8
        for b in (0, 1, 1, 1, 1, 1):
            want = (want >> 1) ^ (0x8408 if (want ^ b) & 1 else 0)
        out = []
        while k < len(w):
            if w[k] >= 0xFFF8:
                out.append((cur[:-2], w[k], w[k + 1] if k + 1 < len(w) else None))
                cur, k = [], k + 2
            else:
                cur.append(w[k])
                k += 1
        full = [o for o in out if o[0]]
        return [] if full == [(f, 0xFFFF - 6, want) for f in fr] else [full, hex(want)]
    return Case("HDLC receive, 1 Mbit/s", [e], [HdlcTx(0, 1, fr, US // 2)], 400 * US, check, host_gap=250)


class I2sRx(Peer):
    def __init__(self, ck, ws, sd):
        self.ck, self.ws, self.sd, self.out, self.per = ck, ws, sd, [], set()
        super().__init__()

    def body(self):
        last, cur, t = None, [], None
        while True:
            yield from self.edge(self.ck, 1)
            if t is not None:
                self.per.add(self.t - t)
            t = self.t
            ws, b = self.lvl(self.ws), self.lvl(self.sd)
            cur.append(b)                       # the bit sampled with the new WS is the previous word's LSB
            if last is not None and ws != last:
                self.out.append((last, sum(v << (len(cur) - 1 - k) for k, v in enumerate(cur)), len(cur)))
                cur = []
            last = ws


def i2s_tx():
    s = [rnd.getrandbits(16) for _ in range(24)]
    e = Eng("i2s_tx", Config(side_base=0, out_base=2, autopull=1), own=7, clkdiv=7, push=s)

    def check(rx, p):
        got = [w for w in p[0].out if w[2] == 16]
        n = 20
        return [] if [w[1] for w in got[:n]] == s[:n] or [w[1] for w in got[:n]] == s[1:n + 1] else [len(got), "sent, received: " + " ".join("%x,%x" % (a, w[1]) for a, w in zip(s, got))]
    return Case("I2S transmit, 16 bit, 48.8 kHz", [e], [I2sRx(0, 1, 2)], 230 * US, check, pull=0xFFF8, host_gap=250)


class HdqGauge(Peer):
    """HDQ slave with a register file; checks the break and every bit's low time and period."""
    def __init__(self, pin):
        self.pin, self.regs, self.err, self.log = pin, {k: (k * 37 + 5) & 255 for k in range(128)}, [], []
        super().__init__()

    def _byte(self):
        v = 0
        for k in range(8):
            yield from self.edge(self.pin, 0)
            t = self.t
            yield from self.edge(self.pin, 1)
            n = (self.t - t) / US
            if n >= 190:
                return None
            if not (17 <= n <= 50 or 86 <= n <= 145):
                self.err.append("bit low %.0f us" % n)
            v |= (n <= 50) << k
            self.last = t
            yield from self.wait(lambda: False, t + 190 * US - self.t)
            if not self.lvl(self.pin):
                self.err.append("bit shorter than 190 us")
        return v

    def body(self):
        while True:
            c = yield from self._byte()
            if c is None:
                continue
            if c & 0x80:
                d = yield from self._byte()
                self.regs[c & 127] = d
                self.log.append(("w", c & 127, d))
                continue
            self.log.append(("r", c))
            yield 200 * US
            for k in range(8):
                low = 40 if (self.regs[c] >> k) & 1 else 110
                self.drive[self.pin] = 0
                yield low * US
                self.drive[self.pin] = None
                yield (210 - low) * US


def hdq():
    w = lambda b, brk, rd: brk | b << 1 | rd << 9
    push = [w(0x12, 1, 1), w(0x80 | 0x33, 1, 0), w(0xA6, 0, 0), w(0x33, 1, 1)]
    e = Eng("hdq_ctrl", Config(set_base=0, set_count=1, in_base=0, out_right=1, in_right=1), own=1, clkdiv=2 * US - 1, push=push)

    def check(rx, p):
        ok = rx[0] == [(0x12 * 37 + 5) & 255, 0xA6] and p[0].log == [("r", 0x12), ("w", 0x33, 0xA6), ("r", 0x33)]
        return p[0].err + ([] if ok else [rx[0], p[0].log])
    return Case("HDQ controller, write and read", [e], [HdqGauge(0)], 13500 * US, check, od=1)


class Card(Peer):
    """T = 0 smart card receiver that refuses chosen characters once by pulling the line low."""
    def __init__(self, pin, etu, refuse):
        self.pin, self.etu, self.refuse, self.got, self.err, self.n = pin, etu, set(refuse), [], [], 0
        super().__init__()

    def body(self):
        while True:
            yield from self.edge(self.pin, 0)
            t = self.t
            b = []
            for k in range(1, 10):
                yield from self.wait(lambda: False, t + int((k + 0.5) * self.etu) - self.t)
                b.append(self.lvl(self.pin))
            if sum(b) & 1:
                self.err.append("parity")
            if self.n in self.refuse:
                self.refuse.discard(self.n)
                yield from self.wait(lambda: False, t + int(10.5 * self.etu) - self.t)
                self.drive[self.pin] = 0
                yield int(1.5 * self.etu)
                self.drive[self.pin] = None
            else:
                self.got.append(sum(v << k for k, v in enumerate(b[:8])))
                self.n += 1


def iso7816():
    data = [0x3B, 0x00, 0xFF, 0xA4, 0x81]
    etu = 5200                                       # 372 clocks of 3.579 MHz
    e = Eng("iso7816_tx", Config(set_base=0, set_count=1, out_base=0, in_base=0, jmp_pin=0, out_right=1, crc_on_out=1, poly=1),
            own=1, clkdiv=etu // 8 - 1, push=[b ^ 0xFF for b in data])
    return Case("ISO 7816 character with error signal", [e], [Card(0, etu, [1, 3])], 9 * 15 * etu,
                lambda rx, p: p[0].err + ([] if p[0].got == data and rx[0] == [0, 1, 0, 1, 0] else [p[0].got, rx[0]]), od=1)


class Pulses(Peer):
    """Plays (level, clocks) pairs on one pin, starting after `lead` clocks."""
    def __init__(self, pin, seq, idle, lead=2000):
        self.pin, self.seq, self.idle, self.lead = pin, seq, idle, lead
        super().__init__()

    def body(self):
        self.drive[self.pin] = self.idle
        yield self.lead
        for v, n in self.seq:
            self.drive[self.pin] = v
            yield max(1, round(n))
        self.drive[self.pin] = self.idle


def nec_rx():
    keys, seq = [(0x04, 0x08), (0xA5, 0x3C)], []
    for k, (a, c) in enumerate(keys):
        s = 1 + 0.06 * (1 if k else -1)              # remotes are up to some percent off
        v = a | (a ^ 255) << 8 | c << 16 | (c ^ 255) << 24
        fr = [(0, 9000), (1, 4500)]
        for b in range(32):
            fr += [(0, 562), (1, 1687 if (v >> b) & 1 else 562)]
        seq += [(l, n * s * US) for l, n in fr + [(0, 562), (1, 9000), (0, 9000), (1, 2250), (0, 562), (1, 9000)]]
    e = Eng("ir_nec_rx", Config(in_base=0, jmp_pin=0, in_right=1, autopush=1), clkdiv=20 * US - 1)
    want = [x for a, c in keys for x in (a | (a ^ 255) << 8, c | (c ^ 255) << 8)]
    return Case("Infrared NEC receive, remotes 6 % off", [e], [Pulses(0, seq, 1)], int(sum(n for _, n in seq)) + 5000,
                lambda rx, p: [] if rx[0] == want else [[hex(x) for x in rx[0]]])


class VpwRx(Peer):
    """J1850 VPW receiver by pulse lengths (SAE limits for the receiver)."""
    def __init__(self, pin):
        self.pin, self.frames, self.err = pin, [], []
        super().__init__()

    def body(self):
        lv, t, cur = 0, 0, None
        while True:
            ch = yield from self.wait(lambda: self.lvl(self.pin) != lv, 239 * US)
            n = (self.t - t) / US
            if not ch:
                if cur is not None:
                    self.frames.append(cur)
                    cur = None
                yield from self.wait(lambda: self.lvl(self.pin) != lv)
                lv, t = 1 - lv, self.t
                continue
            if lv and cur is None:
                cur = [] if 163 < n <= 239 else self.err.append("SOF %.0f" % n)
            elif cur is not None:
                long = 96 < n <= 163
                if not long and not 34 < n <= 96:
                    self.err.append("pulse %.0f" % n)
                cur.append(int(long != bool(lv)))
            lv, t = 1 - lv, self.t


def j1850():
    fr = [[0x68, 0x6A, 0xF1, 0x01, 0x00, 0x17], [0x48, 0x6B, 0x10, 0x41, 0x0C, 0x1A, 0xF8, 0xC4]]
    push = []
    for f in fr:
        push += [len(f) * 4 - 1] + [f[k] << 8 | f[k + 1] for k in range(0, len(f), 2)]
    e = Eng("j1850_vpw_tx", Config(set_base=0, set_count=1, autopull=1), own=1, clkdiv=8 * US - 1, push=push)

    def check(rx, p):
        got = [[int("".join(map(str, f[k:k + 8])), 2) for k in range(0, len(f), 8)] for f in p[0].frames]
        return p[0].err + ([] if got == fr else [got])
    return Case("J1850 VPW transmit", [e], [VpwRx(0)], 13500 * US, check, pull=0xFFFE)


def crc3(bits):
    c = 7
    for b in bits + [0, 0, 0]:                       # x^3 + x + 1, seed 111, augmented
        c = ((c << 1) | b) ^ (0b1011 if c & 4 else 0)
        c &= 7
    return c


def psi5():
    vals, seq = [0x000, 0x3FF, 0x155, 0x2C7], []
    for k, v in enumerate(vals):
        d = [(v >> i) & 1 for i in range(10)]
        c = crc3(d)
        half = 4 * US * (1.02 if k & 1 else 0.98)
        for b in [0, 0] + d + [c >> 2 & 1, c >> 1 & 1, c & 1]:
            seq += [(b, half), (1 - b, half)]        # 0 = rising edge in mid-bit
        seq += [(0, 40 * US)]
    e = Eng("psi5_rx", Config(tx_mode=3, rx_code=1, rx_sync=1, in_right=1, ev_en=1, ev_pol=1, ev_pc=1), clkdiv=8 * US - 1)

    def check(rx, p):
        out = []
        for w in rx[0]:
            d = [(w >> (2 + i)) & 1 for i in range(10)]
            c = (w >> 12 & 1) << 2 | (w >> 13 & 1) << 1 | (w >> 14 & 1)
            out.append((w & 3, w >> 2 & 0x3FF, c == crc3(d)))
        return [] if out == [(0, v, True) for v in vals] else [out, [hex(x) for x in rx[0]]]
    return Case("PSI5 receive, 125 kbit/s, 2 % off", [e], [Pulses(0, seq, 0)], 800 * US, check, pull=0)


class Encoder(Peer):
    def __init__(self, a, b, moves, gap):
        self.a, self.b, self.moves, self.gap = a, b, moves, gap
        super().__init__()

    def body(self):
        g, k = [0, 1, 3, 2], 0
        self.drive = {self.a: 0, self.b: 0}
        yield 100
        for m in self.moves:
            for _ in range(abs(m)):
                k += 1 if m > 0 else -1
                self.drive = {self.a: g[k & 3] & 1, self.b: g[k & 3] >> 1}
                yield self.gap


def quad():
    mv = [37, -80, 300, -5, 5, -57]
    e = Eng("quadrature", Config(in_base=0), start="start")
    c = Case("Quadrature decoder, 4 M counts/s", [e], [Encoder(0, 1, mv, 12)], sum(map(abs, mv)) * 12 + 400, None, pull=0)
    c.check = lambda rx, p: [] if c.x[0] == sum(mv) & 0xFFFF else ["count", c.x[0], sum(mv)]
    return c


def crc4_sent(n):
    c = 5
    for x in n + [0]:
        for i in range(3, -1, -1):
            t = c >> 3
            c = ((c << 1) & 15 | (x >> i & 1)) ^ (0xD if t else 0)
    return c


def sent():
    fr = [[0, 15, 0, 7, 8, 3, 1], [4, 9, 10, 5, 12, 0, 15]]
    seq = []
    for k, f in enumerate(fr):
        tick = 3 * US * (1.18 if k else 0.85)        # senders may be 20 % off
        for n in [56] + [12 + x for x in f + [crc4_sent(f)]] + ([77] if k == 0 else []):
            seq += [(0, 5 * tick), (1, (n - 5) * tick)]
    seq += [(0, 500), (1, 100)]
    e = Eng("sent_rx", Config(in_base=0, autopush=1), push=())

    def check(rx, p):
        out, w = [], rx[0]
        k = 0
        while k + 8 < len(w) + 0 and k + 9 <= len(w):
            t = w[k] / 56
            nb = [round(x / t) - 12 for x in w[k + 1:k + 9]]
            out.append((nb[:7], nb[7] == crc4_sent(nb[:7])))
            k += 10
        return [] if out == [(f, True) for f in fr] else [out, w]
    return Case("SENT receive, 3 us ticks, senders off by 18 %", [e], [Pulses(0, seq, 1)], int(sum(n for _, n in seq)) + 4000, check)


class Stm8(Peer):
    """SWIM target: checks the entry sequence, then ROTF and WOTF on a small memory. 8 MHz clock."""
    def __init__(self, pin):
        self.pin, self.mem, self.err, self.log = pin, {0x7F80: 0xA0, 0x100: 0x5A, 0x101: 0xC3}, [], []
        super().__init__()

    def _pulse(self):
        yield from self.edge(self.pin, 0)
        t = self.fall = self.t
        yield from self.edge(self.pin, 1)
        return (self.t - t) / US * 8

    def _bits(self, n):
        out = []
        for _ in range(n):
            w = yield from self._pulse()
            if not (1.5 <= w <= 4 or 16 <= w <= 24):
                self.err.append("low %.1f" % w)
            out.append(int(w < 10))
        return out

    def _send(self, bits):
        for b in bits:
            self.drive[self.pin] = 0
            yield round((2 if b else 20) * US / 8)
            self.drive[self.pin] = None
            yield round((20 if b else 2) * US / 8)

    def _frame(self, n):
        b = yield from self._bits(n + 2)
        ok = b[0] == 0 and sum(b[1:]) % 2 == 0
        if not ok:
            self.err.append("frame %s" % b)
        yield max(1, self.fall + round(26 * US / 8) - self.t)      # after the whole bit, 22 clocks from its start
        yield from self._send([1 if ok else 0])
        return int("".join(map(str, b[1:1 + n])), 2)

    def body(self):
        w = yield from self._pulse()
        if w < 16 * 8:
            self.err.append("entry low %.0f" % w)
        for k in range(8):
            t = self.t
            w = yield from self._pulse()
            if abs(w / 8 - (500 if k < 4 else 250)) > 25:
                self.err.append("entry pulse %.0f us" % (w / 8))
        self.log.append("entry")
        while True:
            c = yield from self._frame(3)
            n = yield from self._frame(8)
            a = 0
            for _ in range(3):
                a = a << 8 | (yield from self._frame(8))
            self.log.append((c, n, a))
            for i in range(n):
                if c == 2:
                    self.mem[a + i] = yield from self._frame(8)
                else:
                    v = self.mem.get(a + i, 0)
                    yield 4 * US
                    yield from self._send([1] + [v >> k & 1 for k in range(7, -1, -1)] + [bin(v).count("1") & 1])
                    ack = yield from self._bits(1)
                    if ack != [1]:
                        self.err.append("host acknowledge")


def swim():
    par = lambda v: bin(v).count("1") & 1
    fr = lambda v, n: (n + 1) << 10 | (v << 1 | par(v)) << (9 - n - 1)
    pulse = lambda us: 0x8000 | (us - 1)
    push = [pulse(20)] + [pulse(500)] * 4 + [pulse(250)] * 4
    push += [fr(2, 3), fr(2, 8), fr(0, 8), fr(1, 8), fr(0, 8), fr(0x5E, 8), fr(0xFF, 8)]
    push += [fr(1, 3), fr(2, 8), fr(0, 8), fr(1, 8), fr(0, 8), 1 << 14, 1 << 14]
    e = Eng("swim_ctrl", Config(set_base=0, set_count=1, in_base=0), own=1, clkdiv=5, clkfrac=4, push=push)

    def check(rx, p):
        rd = [(w >> 1 & 255) for w in rx[0][-2:]]
        ok = rx[0][:12] == [1] * 12 and rd == [0x5E, 0xFF] and p[0].log == ["entry", (2, 2, 0x100), (1, 2, 0x100)]
        return p[0].err + ([] if ok else [rx[0], p[0].log])
    return Case("SWIM controller: entry, write, read back", [e], [Stm8(0)], 7300 * US, check, od=1)


CASES = [arinc_tx, dmx_tx, hdlc_rx, hdq, i2s_tx, iso7816, nec_rx, j1850, psi5, quad, sent, swim]


def _one(f):
    return report([f()])


if __name__ == "__main__":
    pick = [c for c in CASES if len(sys.argv) < 2 or any(a in c.__name__ for a in sys.argv[1:])]
    from multiprocessing import get_context
    with get_context("fork").Pool(8) as p:
        sys.exit(1 if sum(p.map(_one, pick, 1)) else 0)
