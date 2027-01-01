"""Cycle-exact reference model of one PEMU engine, written from docs/src/02_instruction_set.md.

It is used two ways:
  * the engine testbench runs it in lock step with the RTL and compares every register,
    every clock (so the model must match timing exactly, not just results);
  * the system tests and the example programs use it as a simulator ("run my UART
    program and show me the pin trace") without any RTL.

The model is written independently from the RTL, from the spec, so that a mistake in
one is caught by the other.
"""

import copy
import os

M16 = 0xFFFF
IMEM = 256                      # words of memory per engine

# Build parameters, the same as the RTL top level (see src/project.v); the defaults are the
# taped-out chip. Each can be set from the environment as PEMU_<NAME>.
PARAMS = {"NUM_ENGINES": 4, "FIFO_DEPTH": 4, "HAS_PBUF": 1, "HAS_LINE_CODER": 1, "HAS_CRC": 1, "CLKDIV_WIDTH": 16}
for _k in PARAMS:
    PARAMS[_k] = int(os.environ.get("PEMU_" + _k, PARAMS[_k]))
FULL_BUILD = (PARAMS["HAS_LINE_CODER"] and PARAMS["HAS_CRC"] and PARAMS["CLKDIV_WIDTH"] >= 16)


def rev16(v):
    r = 0
    for k in range(16):
        if (v >> k) & 1:
            r |= 1 << (15 - k)
    return r


def mask(n):
    return (1 << n) - 1 if n < 16 else M16


def crc_mask(poly):
    """Bits used by a reflected CRC: everything up to the top set bit of the polynomial."""
    if poly == 0:
        return 0
    return (1 << poly.bit_length()) - 1


def put_bits(vec, val, base, n):
    """Write the low n bits of val into vec starting at pin `base`, wrapping at 16."""
    for k in range(min(n, 16)):
        p = (base + k) & 15
        if (val >> k) & 1:
            vec |= 1 << p
        else:
            vec &= ~(1 << p)
    return vec & M16


class Config:
    """Engine configuration registers (see the register map)."""

    def __init__(self, **kw):
        self.clkdiv = 0
        self.wrap_top = 63
        self.wrap_bot = 0
        self.start = 0
        self.out_base = 0
        self.out_count = 0
        self.set_base = 0
        self.set_count = 0
        self.side_base = 0
        self.side_count = 0
        self.side_dir = 0
        self.in_base = 0
        self.jmp_pin = 0
        self.out_right = 0
        self.in_right = 0
        self.autopull = 0
        self.autopush = 0
        self.pull_thresh = 0       # 0 means 16
        self.push_thresh = 0
        self.crc_on_out = 0
        self.crc_on_in = 0
        self.poly = 0
        self.own = 0
        self.ev_en = 0
        self.ev_pol = 0
        self.ev_pin = 0
        self.ev_pc = 0
        self.ev_src = 0        # event: 0 pin, 1 time-out (TIMER >= Y), 2 stuffing violation, 3 pin or time-out
        self.rel_start = 0     # 1: restart releases the owned pins instead of driving them
        self.tmr_tick = 0      # 1: TIMER counts ticks instead of clocks
        self.clkfrac = 0       # fractional divider: average tick period = clkdiv + 1 + clkfrac / 16
        self.rx_nrzi = 0       # NRZI-decode received bits (also implied by tx_mode = 2)
        self.tx_mode = 0       # line coder: 0 off, 1 serial, 2 NRZI, 3 Manchester
        self.tx_diff = 0
        self.stuff_n = 0
        self.stuff_any = 0
        self.rx_sync = 0
        self.rx_code = 0
        self.out_phase = 0     # pins change half a tick after the instruction (bit boundary with rx_sync)
        for k, v in kw.items():
            if not hasattr(self, k):
                raise KeyError(k)
            setattr(self, k, v)

    @property
    def pull_th(self):
        return self.pull_thresh or 16

    @property
    def push_th(self):
        return self.push_thresh or 16

    def shiftcfg(self):
        return (self.out_right | (self.in_right << 1) | (self.autopull << 2) | (self.autopush << 3)
                | ((self.pull_thresh & 15) << 4) | ((self.push_thresh & 15) << 8)
                | (self.crc_on_out << 12) | (self.crc_on_in << 13))


class Fifo:
    """Same behaviour as the 4-entry hardware FIFO: a push to a full FIFO is dropped."""

    def __init__(self, depth=4):
        self.depth = depth
        self.q = []

    def full(self):
        return len(self.q) >= self.depth

    def empty(self):
        return not self.q

    def head(self):
        return self.q[0] if self.q else 0

    def clock(self, push, din, pop, clear):
        if clear:
            self.q = []
            return
        do_push = push and not self.full()
        do_pop = pop and not self.empty()
        if do_pop:
            self.q.pop(0)
        if do_push:
            self.q.append(din & M16)


class Engine:
    def _cfg(self):
        """The configuration as the engine sees it: units left out of the build see a constant."""
        if FULL_BUILD:
            return self.cfg
        c = copy.copy(self.cfg)
        c.clkdiv &= mask(PARAMS["CLKDIV_WIDTH"])
        if not PARAMS["HAS_LINE_CODER"]:
            c.tx_mode = 1 if c.tx_mode else 0
            c.stuff_n = c.rx_nrzi = c.tx_diff = 0
        if not PARAMS["HAS_CRC"]:
            c.poly = c.crc_on_in = c.crc_on_out = 0
        return c

    def __init__(self, cfg, imem, buf=None):
        self.cfg = cfg
        self.imem = imem            # list of 256 words, shared with other engines
        self.buf = buf if buf is not None else [0] * IMEM   # the partner engine's memory (packet buffer)
        self.tx = Fifo(PARAMS["FIFO_DEPTH"])
        self.rx = Fifo(PARAMS["FIFO_DEPTH"])
        self.lend_q = 0             # top level: the partner's memory served this engine at the last clock
        self.lend_q2 = 0            # ... and the clock before
        self.buf_q = 0              # the partner's memory output
        self.buf_q2 = 0             # top level: capture register of that output (taken while lent)
        self.reset()

    def reset(self):
        self.pc = 0
        self.x = 0
        self.y = 0
        self.osr = 0
        self.osr_cnt = 16
        self.isr = 0
        self.isr_cnt = 0
        self.dly = 0
        self.div = 0
        self.fracc = 0
        self.stretch = 0
        self.coder_own = 0
        self.timer = 0
        self.crc = 0
        self.crc_buf = 0
        self.crc_n = 0
        self.last_pins = 0
        self.irq_waiting = 0
        self.stalled = 0
        self.ev_last = 0
        self.ev_arm = 0
        self.pins_out_r = 0
        self.pins_dir_r = 0
        self.po_q = 0                # pin values and directions as driven, with out_phase
        self.pd_q = 0
        self.cbuf = 0
        self.ccnt = 0
        self.cur = 0
        self.mact = 0
        self.line = 0
        self.trun = 0
        self.tlast = 0
        self.coder_lvl = 0
        self.rbuf = 0
        self.rcnt = 0
        self.rprev = 0
        self.rrun = 0
        self.rlast = 0
        self.rx_lvl = 0
        self.bptr = 0               # packet buffer pointer
        self.bmoved = 1             # the pointer changed at the last clock edge
        self.bmoved2 = 1            # ... or at the edge before
        self.link = 0               # return address of CALL
        self.flag = 0               # carry / borrow / bit test of the arithmetic instructions
        self.xt = 0                 # tick source: 0 divider, 1 rising, 2 falling, 3 both edges of JMP_PIN
        self.jp_q = 0               # JMP_PIN at the previous clock
        self.tmo_q = 0              # TIMER had reached Y at the previous clock
        self.viol_q = 0             # a stuffed bit had the wrong value at the previous clock
        self.mbusy = 0              # the engine's own memory was used for data at the previous clock
        self.mread = None           # ... for a read: the word on its way to OSR
        self.bact = 0               # a MEM instruction ran since restart: the partner's memory is asked for

    def _buf_edge(self, buf_ok, write=None):
        """Partner memory at a clock edge: a write (write-through to its output) or a read of the pointer,
        and the top level's capture register, which takes the memory output while it is lent."""
        if self.lend_q:
            self.buf_q2 = self.buf_q
        self.lend_q2 = self.lend_q
        if buf_ok:
            if write is not None:
                self.buf[self.bptr] = write
                self.buf_q = write
            else:
                self.buf_q = self.buf[self.bptr]
        self.lend_q = buf_ok

    @property
    def pins_out(self):
        """Pin values as driven; with out_phase, as taken at the last half tick."""
        return self.po_q if self._cfg().out_phase else self._pins_out_c

    @property
    def pins_dir(self):
        """Pin directions as driven; with out_phase, as taken at the last half tick."""
        return self.pd_q if self._cfg().out_phase else self.pins_dir_r

    @property
    def _pins_out_c(self):
        """Pin values from the engine: the line coder owns OUT_BASE (and OUT_BASE+1 if differential)."""
        c = self._cfg()
        if not c.tx_mode or not self.coder_own:
            return self.pins_out_r
        m0 = 1 << c.out_base
        m1 = (1 << ((c.out_base + 1) & 15)) if c.tx_diff else 0
        v = self.pins_out_r & ~(m0 | m1) & M16
        return v | (m0 if self.coder_lvl else m1)

    def restart(self, pins):
        keep = (self.pins_out_r, self.crc, self.po_q, self.pd_q)
        self.reset()
        self.pins_out_r, self.crc, self.po_q, self.pd_q = keep
        c = self._cfg()
        self.pins_dir_r = 0 if c.rel_start else c.own & 0xFFFF
        self.pc = c.start
        self.div = c.clkdiv                 # first tick on the next clock
        self.last_pins = pins
        self.ev_last = (pins >> c.ev_pin) & 1
        self.ev_arm = 1
        self.jp_q = (pins >> c.jmp_pin) & 1
        self.line = self.coder_lvl = (self.pins_out_r >> c.out_base) & 1
        self.rprev = self.rx_lvl = (pins >> c.in_base) & 1

    def _div_step(self, tick, tgt):
        """Divider: restarts at every tick; with ticks from a pin it stops at its last count."""
        if tick:
            self.div = 0
        elif not (self.xt and self.div == tgt):
            self.div += 1

    def _frac_step(self, tick, c):
        if tick:
            fsum = self.fracc + c.clkfrac
            self.fracc, self.stretch = fsum & 15, fsum >> 4

    # ------------------------------------------------------------------
    def clock(self, enable=1, restart=0, fifo_clear=0, pins=0, irq=0,
              tx_push=0, tx_data=0, rx_pop=0, lend=1):
        """Advance one system clock. Returns (irq_set, irq_clr) driven during this clock.
        lend: the partner engine is stopped and the host is not using its memory (packet buffer)."""
        c = self._cfg()
        half = self.div == (c.clkdiv >> 1)
        pre = (self._pins_out_c, self.pins_dir_r)
        r = self._clock(enable, restart, fifo_clear, pins, irq, tx_push, tx_data, rx_pop, lend)
        if c.out_phase and (not enable or restart or half):
            self.po_q, self.pd_q = pre                   # output phase registers (OUT_PHASE)
        return r

    def _clock(self, enable, restart, fifo_clear, pins, irq, tx_push, tx_data, rx_pop, lend):
        c = self._cfg()
        buf_ok = int(bool(self.bact and lend))
        buf_rvalid = self.lend_q2
        irq_set = 0
        irq_clr = 0
        tx_pop = 0
        rx_push = 0
        rx_data = 0

        mbusy, mread = self.mbusy, self.mread
        self.mbusy, self.mread = 0, None
        jp, jp_q = (pins >> c.jmp_pin) & 1, self.jp_q
        self.jp_q = jp
        tmo_now = int(self.y != 0 and self.timer >= self.y)

        if restart:
            self.tx.clock(tx_push, tx_data, 0, fifo_clear)
            self.rx.clock(0, 0, rx_pop, fifo_clear)
            self._buf_edge(buf_ok)
            self.restart(pins)
            return 0, 0

        ev_level = (pins >> c.ev_pin) & 1
        rx_s = (pins >> c.in_base) & 1
        ev_hit = ((c.ev_src in (0, 3) and ev_level == c.ev_pol and self.ev_last != c.ev_pol)
                  or (c.ev_src in (1, 3) and self.tmo_q) or (c.ev_src == 2 and self.viol_q))
        ev_fire = enable and c.ev_en and self.ev_arm and ev_hit
        # a stuffing violation keeps the time base (the next bits are sampled where they would have been)
        ev_keep = c.ev_src == 2
        tgt = c.clkdiv + self.stretch          # last count of this tick period
        if self.xt:
            tick = enable and jp != jp_q and bool(self.xt & (1 if jp else 2))
        else:
            tick = enable and self.div == tgt
        if mread is not None:
            self.osr, self.osr_cnt = mread, 0          # MEM READ OWN: the word arrives (no instruction runs now)
        manch = c.tx_mode == 3
        # Manchester: only mid-bit edges count (3/4 of a bit since the last one, a whole bit without one,
        # or the start of a packet); each delivers its bit at once and restarts the divider
        rx_win = c.clkdiv - (c.clkdiv >> 2)                 # about 3/4 bit (shift only)
        rx_mid = (not manch) or ev_fire or self.rrun != 0 or self.div >= rx_win
        rx_resync = c.rx_sync and rx_s != self.rx_lvl and rx_mid
        rx_reload = 0 if manch else (c.clkdiv >> 1)
        if ev_fire:
            # pin-event vector: jump, keep data, drop partial input bits; one-shot
            self.ev = ["event", "event_src%d" % c.ev_src]
            self.pc = c.ev_pc
            self.isr, self.isr_cnt, self.dly = 0, 0, 0
            if rx_resync:
                self.div = rx_reload
            elif not ev_keep:
                self.div = tgt                                # run the vector on the next clock
            else:
                self._div_step(tick, tgt)
            if ev_keep:
                self._frac_step(tick, c)
            else:
                self.xt = 0
            self.tmo_q, self.viol_q = tmo_now, 0
            self.ev_arm = 0
            self.coder_own = 0
            self.cbuf = self.ccnt = self.mact = self.trun = self.tlast = 0
            self.coder_lvl = self.line
            self.rbuf = self.rcnt = self.rrun = self.rlast = 0
            if manch and rx_resync and c.rx_code:
                self.rbuf, self.rcnt = rx_s, 1                # Manchester: the edge is the first bit
            self.rprev = self.rx_lvl
            self.rx_lvl = rx_s
            self.irq_waiting, self.stalled = 0, 0
            self.last_pins = pins
            self.ev_last = ev_level
            if self.timer != M16 and (tick or not c.tmr_tick):
                self.timer += 1
            if self.crc_n:
                b = (self.crc ^ self.crc_buf) & 1
                self.crc = ((self.crc >> 1) ^ (c.poly if b else 0)) & crc_mask(c.poly)
                self.crc_buf >>= 1
                self.crc_n -= 1
            self.tx.clock(tx_push, tx_data, 0, fifo_clear)
            self.rx.clock(0, 0, rx_pop, fifo_clear)
            self._buf_edge(buf_ok)
            if PARAMS["HAS_PBUF"]:
                self.bmoved2, self.bmoved = self.bmoved, 0
            return 0, 0
        self.ev_last = ev_level

        execute = tick and self.dly == 0 and not mbusy

        # line coder, combinational part (values before this clock edge)
        tx_on = c.tx_mode != 0
        stuff_due = c.stuff_n != 0 and self.trun == c.stuff_n and (c.stuff_any or self.tlast)
        tx_emit = tick and tx_on and (self.ccnt != 0 or stuff_due)
        c_pop = tx_emit and not stuff_due
        tx_bit = (1 - self.tlast) if stuff_due else (self.cbuf & 1)
        c_base = self.ccnt - (1 if c_pop else 0)
        b_base = (self.cbuf >> 1) if c_pop else self.cbuf
        if manch:
            rx_d = rx_s
        else:
            rx_d = (1 if rx_s == self.rprev else 0) if (c.tx_mode == 2 or c.rx_nrzi) else rx_s
        r_stuff = (not manch) and c.stuff_n != 0 and self.rrun == c.stuff_n and (c.stuff_any or self.rlast)
        rx_sample = (rx_resync and c.rx_code) if manch else (tick and c.rx_code)
        rx_lost = manch and c.rx_code and self.rrun >= 2
        tx_app = None        # (bits, n) appended by OUT PINS
        tx_raw = False       # SET / MOV PINS wrote the coder pin
        rx_take = 0          # bits taken by IN PINS
        ev_arm_wr = None

        new = None           # dict of architectural updates when the instruction completes
        crc_load = None      # (bits, n) handed to the CRC unit
        mark = False
        pins_out = self.pins_out_r
        done = False
        own_mem = 0          # 1 read, 2 write of the engine's own memory

        self.ev = []
        if execute:
            w = self.imem[self.pc]
            op = (w >> 12) & 15
            ds = (w >> 9) & 7
            arg = w & 0x1FF
            sc = c.side_count
            side_val = ds >> (3 - sc)
            dly_field = ds & (7 >> sc)
            side_pdir = self.pins_dir_r
            if c.side_dir:
                side_pdir = put_bits(self.pins_dir_r, side_val, c.side_base, sc)
            else:
                pins_out = put_bits(pins_out, side_val, c.side_base, sc)
            pdir = side_pdir
            nxt = c.wrap_bot if self.pc == c.wrap_top else (self.pc + 1) & 255
            n = (arg & 15) + 1
            new = {"pc": nxt}
            pins_rot = ((pins | (pins << 16)) >> c.in_base) & M16

            def src(sel):
                if sel == 0 and c.rx_code and op == 2:
                    return self.rbuf                      # IN PINS reads the deserializer
                return [pins_rot, self.x, self.y, 0, self.timer, self.crc & M16, self.isr, self.osr][sel]

            ev = self.ev
            ev.append('op_%d' % op)
            if sc:
                ev.append('side_count_%d' % sc)
                if c.side_dir:
                    ev.append('side_dir')
            if dly_field:
                ev.append('delay')
            if self.pc == c.wrap_top and c.wrap_top != 255:
                ev.append('wrap')
            if op == 0:                                   # JMP
                done = True
                cond = (arg >> 6) & 7
                if cond == 0:
                    t = True
                elif cond == 1:
                    t = self.x == 0
                elif cond == 2:
                    t = self.x != 0
                    new["x"] = (self.x - 1) & M16
                elif cond == 3:
                    t = self.y == 0
                elif cond == 4:
                    t = self.y != 0
                    new["y"] = (self.y - 1) & M16
                elif cond == 5:
                    t = self.x != self.y
                elif cond == 6:
                    t = bool((pins >> c.jmp_pin) & 1)
                else:
                    t = self.osr_cnt < c.pull_th
                    if self.osr_cnt == c.pull_th:
                        self.ev.append('jmp7_boundary')
                ev.append('jmp%d_%s' % (cond, 'taken' if t else 'not'))
                if t:
                    new["pc"] = (self.pc & 0xC0) | (arg & 63)      # in the page of the jump

            elif op == 1:                                 # WAIT
                pol = (arg >> 8) & 1
                s = (arg >> 6) & 3
                idx = arg & 15
                if s == 0:
                    done = ((pins >> idx) & 1) == pol
                elif s == 1:
                    done = ((pins >> ((c.in_base + idx) & 15)) & 1) == pol
                elif s == 2:
                    done = ((irq >> (idx & 7)) & 1) == pol
                    if done and pol:
                        irq_clr |= 1 << (idx & 7)
                else:
                    p = (c.in_base + idx) & 15
                    done = ((self.last_pins >> p) & 1) != pol and ((pins >> p) & 1) == pol
                ev.append('wait%d_%s' % (s, 'done' if done else 'stall'))

            elif op == 2:                                 # IN
                s = (arg >> 6) & 7
                v = src(s) & mask(n)
                if c.in_right:
                    isr = ((self.isr >> n) | (v << (16 - n))) & M16
                else:
                    isr = ((self.isr << n) | v) & M16
                cnt = min(self.isr_cnt + n, 16)
                need_crc = c.crc_on_in or s == 5
                will_push = c.autopush and cnt >= c.push_th
                ev.append('in_src%d' % s)
                if need_crc and self.crc_n:
                    done = False
                    ev.append('crc_busy_stall')
                elif c.rx_code and s == 0 and self.rcnt < n:
                    done = False
                    ev.append('rx_code_wait')
                elif will_push and self.rx.full():
                    done = False
                    ev.append('autopush_stall')
                else:
                    done = True
                    if c.rx_code and s == 0:
                        rx_take = n
                        ev.append('rx_code_take')
                    if c.crc_on_in:
                        crc_load = (v, n)
                    if will_push:
                        ev.append('autopush')
                        rx_push = 1
                        rx_data = (isr >> (16 - cnt)) if c.in_right else isr
                        new["isr"], new["isr_cnt"] = 0, 0
                    else:
                        new["isr"], new["isr_cnt"] = isr, cnt

            elif op == 3:                                 # OUT
                d = (arg >> 6) & 7
                refill = c.autopull and self.osr_cnt >= c.pull_th
                osr, cnt = self.osr, self.osr_cnt
                if refill:
                    h = self.tx.head()
                    osr = h if c.out_right else (h << (16 - c.pull_th)) & M16
                    cnt = 0
                if c.out_right:
                    v = osr & mask(n)
                    osr = osr >> n
                else:
                    v = osr >> (16 - n)
                    osr = (osr << n) & M16
                cnt = min(cnt + n, 16)
                need_crc = c.crc_on_out or d == 7
                ev.append('out_dst%d' % d)
                if refill and self.tx.empty():
                    done = False
                    ev.append('autopull_stall')
                elif need_crc and self.crc_n:
                    done = False
                    ev.append('crc_busy_stall')
                elif tx_on and d == 0 and c_base + n > 16:
                    done = False
                    ev.append('tx_code_full')
                else:
                    done = True
                    if refill:
                        tx_pop = 1
                        ev.append('autopull')
                    new["osr"], new["osr_cnt"] = osr, cnt
                    if need_crc:
                        if c.out_right:
                            crc_load = (v, n)
                        else:
                            crc_load = (rev16(v) >> (16 - n), n)
                    if d == 0:
                        if tx_on:
                            wire = v if c.out_right else (rev16(v) >> (16 - n))
                            tx_app = (wire & mask(n), n)
                            ev.append('tx_code_append')
                        else:
                            pins_out = put_bits(pins_out, v, c.out_base, n)
                    elif d == 1:
                        new["x"] = v
                    elif d == 2:
                        new["y"] = v
                    elif d == 4:
                        new["pins_dir_r"] = put_bits(pdir, v, c.out_base, n)
                    elif d == 5:
                        new["pc"] = v & 255
                    elif d == 6:
                        new["isr"], new["isr_cnt"] = v, n

            elif op == 4:                                 # PUSH / PULL
                is_pull = (arg >> 8) & 1
                cond = (arg >> 7) & 1
                block = (arg >> 6) & 1
                ev.append('%s_c%d_b%d' % ('pull' if is_pull else 'push', cond, block))
                if not is_pull:
                    if cond and self.isr_cnt < c.push_th:
                        done = True
                    elif self.rx.full():
                        done = not block
                        if done:
                            new["isr"], new["isr_cnt"] = 0, 0
                    else:
                        done = True
                        rx_push = 1
                        if c.in_right and self.isr_cnt:
                            rx_data = self.isr >> (16 - self.isr_cnt)
                        else:
                            rx_data = self.isr
                        new["isr"], new["isr_cnt"] = 0, 0
                else:
                    if cond and self.osr_cnt < c.pull_th:
                        done = True
                    elif self.tx.empty():
                        done = not block
                        if done:
                            new["osr"], new["osr_cnt"] = self.x, 16      # filler, OSR stays marked empty
                    else:
                        done = True
                        tx_pop = 1
                        h = self.tx.head()
                        new["osr"] = h if c.out_right else (h << (16 - c.pull_th)) & M16
                        new["osr_cnt"] = 0

            elif op == 5:                                 # MOV
                d = (arg >> 6) & 7
                o = (arg >> 4) & 3
                s = arg & 7
                v = src(s)
                if o == 1:
                    v = (~v) & M16
                elif o == 2:
                    v = rev16(v)
                elif o == 3:
                    v = {6: self.isr_cnt, 7: self.osr_cnt, 3: irq & 255}.get(s, v)   # %isr / %osr counters, IRQ flags
                    if s == 3:
                        ev.append('mov_irq')
                ev.append('mov_dst%d' % d)
                ev.append('mov_op%d' % o)
                if (s == 5 or d == 3) and self.crc_n:
                    done = False
                    ev.append('crc_busy_stall')
                elif tx_on and d == 0 and (self.ccnt or stuff_due):
                    done = False
                    ev.append('tx_code_drain')
                else:
                    done = True
                    if d == 0:
                        tx_raw = tx_on
                        pins_out = put_bits(pins_out, v, c.out_base, c.out_count)
                    elif d == 1:
                        new["x"] = v
                    elif d == 2:
                        new["y"] = v
                    elif d == 3:
                        new["crc"] = (((0xFFFF if o == 1 else 0) << 16) | v) & crc_mask(c.poly)
                    elif d == 4:
                        new["pins_dir_r"] = put_bits(pdir, v, c.out_base, c.out_count)
                    elif d == 5:
                        new["pc"] = v & 255
                    elif d == 6:
                        new["isr"], new["isr_cnt"] = v, 0
                    else:
                        new["osr"], new["osr_cnt"] = v, 0

            elif op == 6:                                 # IRQ
                mode = (arg >> 6) & 3
                f = 1 << (arg & 7)
                ev.append('irq_mode%d' % mode)
                if mode == 0:
                    done = True
                    irq_set |= f
                elif mode == 1:
                    done = True
                    irq_clr |= f
                elif mode == 2:
                    if not self.irq_waiting:
                        irq_set |= f
                        new_wait = 1
                    elif not (irq & f):
                        done = True
                        new_wait = 0
                    else:
                        new_wait = 1
                    self._new_wait = new_wait
                else:
                    done = True

            elif op == 7:                                 # SET
                d = (arg >> 6) & 7
                v = arg & 63
                done = not (tx_on and d == 0 and (self.ccnt or stuff_due))
                ev.append('set_dst%d' % d)
                if not done:
                    ev.append('tx_code_drain')
                if d == 0 and done:
                    tx_raw = tx_on
                    pins_out = put_bits(pins_out, v, c.set_base, c.set_count)
                elif d == 3:
                    ev_arm_wr = v & 1
                elif d == 1:
                    new["x"] = v
                elif d == 2:
                    new["y"] = v
                elif d == 4:
                    new["pins_dir_r"] = put_bits(pdir, v, c.set_base, c.set_count)
                elif d == 5:
                    new["xt"] = v & 3
                    ev.append('tick_src%d' % (v & 3))

            elif op == 8:                                 # LDI
                done = True
                new["y" if (arg >> 8) & 1 else "x"] = arg & 0xFF

            elif op == 9:                                 # MARK
                done = True
                mark = True

            elif op == 11 and PARAMS["HAS_PBUF"] and (arg >> 8) & 1 and not (arg >> 7) & 1:
                done = True                               # MEM READ / WRITE on the engine's own memory
                own_mem = 1 + ((arg >> 6) & 1)
                self.ev.append('mem_own_%s' % ('write' if own_mem == 2 else 'read'))

            elif op == 11 and PARAMS["HAS_PBUF"]:          # MEM: packet buffer
                mode = (arg >> 6) & 3
                if mode == 0:                             # READ
                    done = bool(buf_rvalid and not self.bmoved and not self.bmoved2)
                    if done:
                        new["osr"], new["osr_cnt"] = self.buf_q2, 0
                    self.ev.append('mem_read_%s' % ('done' if done else 'stall'))
                elif mode == 1:                           # WRITE
                    done = bool(buf_ok)
                    if done:
                        new["isr"], new["isr_cnt"] = 0, 0
                    self.ev.append('mem_write_%s' % ('done' if done else 'stall'))
                elif mode == 2:                           # SEEK
                    done = True
                    self.ev.append('mem_seek')
                elif arg & 1:                             # SEEK X
                    done = True
                    self.ev.append('mem_seek_x')
                else:                                     # TELL
                    done = True
                    new["x"] = self.bptr
                    self.ev.append('mem_tell')

            elif op == 12:                                # far JMP and CALL
                done = True
                new["pc"] = arg & 255
                if (arg >> 8) & 1:
                    new["link"] = nxt
                ev.append('call' if (arg >> 8) & 1 else 'jmp_far')

            elif op == 13:                                # arithmetic: d = d OP operand
                f, dy, imm = (arg >> 6) & 7, (arg >> 5) & 1, (arg >> 4) & 1
                a = self.y if dy else self.x
                v = arg & 15 if imm else src(arg & 7)
                done = not (not imm and (arg & 7) == 5 and self.crc_n)
                ev.append('alu%d_%s' % (f, 'done' if done else 'stall'))
                res = [a + v, a - v, a & v, a | v, a ^ v, None, v >> 1, None][f]
                fl = {0: a + v > M16, 1: a < v, 5: a < v, 6: v & 1, 7: (a & v) != 0}.get(f, self.flag)
                if res is not None:
                    new["y" if dy else "x"] = res & M16
                new["flag"] = int(bool(fl))

            elif op == 14:                                # RET and the second group of jump conditions
                done = True
                cond = (arg >> 6) & 7
                if cond == 0:
                    new["pc"] = self.link
                t = [False, self.flag == 1, self.flag == 0, not (pins >> c.jmp_pin) & 1, self.tx.empty(),
                     self.rx.full(), self.isr_cnt == 0, False][cond]
                if t:
                    new["pc"] = (self.pc & 0xC0) | (arg & 63)
                ev.append('jx%d_%s' % (cond, 'taken' if t or cond == 0 else 'not'))

            else:                                         # reserved: NOP
                done = True

        # ---------------- clock edge ----------------
        old_crc_busy = self.crc_n != 0
        do_ins = execute and done
        mem_mode = ((arg >> 6) & 3) if (execute and op == 11 and PARAMS["HAS_PBUF"]) else None
        self._buf_edge(buf_ok, self.isr if (do_ins and mem_mode == 1 and not own_mem) else None)
        if own_mem == 2:
            self.imem[self.bptr] = self.isr
            new["isr"], new["isr_cnt"] = 0, 0
        elif own_mem == 1:
            self.mread = self.imem[self.bptr]
        self.mbusy = int(own_mem != 0)
        seek_x = do_ins and mem_mode == 3 and arg & 1
        if do_ins and mem_mode == 2:
            self.bptr = (arg & 63) | (0xC0 if (arg >> 8) & 1 else 0)
        elif seek_x:
            self.bptr = self.x & 255
        elif do_ins and mem_mode in (0, 1):
            self.bptr = (self.bptr + 1) & 255
        if PARAMS["HAS_PBUF"]:                    # without the buffer its state stays as reset left it
            self.bmoved2 = self.bmoved
            self.bmoved = 1 if (do_ins and mem_mode is not None and (mem_mode != 3 or seek_x)) else 0
        if mem_mode is not None and not (arg >> 8) & 1:
            self.bact = 1
        if enable:
            if mark:
                self.timer = 1
            elif self.timer != M16 and (tick or not c.tmr_tick):
                self.timer += 1
            if rx_resync:
                # clock recovery; in Manchester, an edge on a sample clock means that sample took the bit
                self.div = rx_reload                     # clock recovery
            else:
                self._div_step(tick, tgt)
            self._frac_step(tick, c)
        self.tmo_q = 0 if mark else tmo_now
        self.viol_q = int(bool(rx_sample and r_stuff and rx_d == self.rlast))

        # line coder: serializer
        raw = do_ins and tx_raw
        cbuf, ccnt = b_base, c_base
        if do_ins and tx_app is not None:
            cbuf |= tx_app[0] << ccnt
            ccnt += tx_app[1]
        mact = 0 if raw else (1 if tx_emit else (0 if (tick and tx_on) else self.mact))
        cur = tx_bit if tx_emit else self.cur
        if raw:
            line = (pins_out >> c.out_base) & 1
        elif tx_emit:
            line = ((self.line if tx_bit else 1 - self.line) if c.tx_mode == 2 else tx_bit)
        else:
            line = self.line
        half = self.div >= ((c.clkdiv + self.stretch + 1) >> 1)
        if c.tx_mode == 3 and mact:
            self.coder_lvl = cur if half else 1 - cur
        else:
            self.coder_lvl = line
        if raw:
            self.trun, self.tlast = 0, 0
        elif tx_emit:
            self.trun = min(self.trun + 1, 7) if (tx_bit == self.tlast and self.trun) else 1
            self.tlast = tx_bit
            self.ev.append('tx_code_stuff' if stuff_due else 'tx_code_bit')
        self.cbuf, self.ccnt, self.mact, self.cur, self.line = cbuf & M16, ccnt, mact, cur, line
        if raw:
            self.coder_own = 0
        elif tx_emit:
            self.coder_own = 1

        # line coder: deserializer
        rbuf, rcnt = self.rbuf, self.rcnt
        if do_ins and rx_take:
            rbuf >>= rx_take
            rcnt -= rx_take
        appended = False
        if rx_sample:
            if not r_stuff and rcnt < 16:
                rbuf |= rx_d << rcnt
                rcnt += 1
                appended = True
            elif r_stuff:
                self.ev.append('rx_code_destuff')
            self.rprev = rx_s
            if manch:
                self.rrun = 0
            else:
                self.rrun = min(self.rrun + 1, 7) if (rx_d == self.rlast and self.rrun) else 1
            self.rlast = rx_d
        elif manch and c.rx_code and tick:
            self.rrun = min(self.rrun + 1, 7)            # Manchester receive: a bit time without a mid-bit edge
        if rx_lost and not appended and (rcnt != 0 or self.isr_cnt != 0):
            rcnt = 16                                     # end of frame: complete the word with zeros
            self.ev.append('rx_manch_fill')
        self.rbuf, self.rcnt = rbuf & M16, rcnt
        self.rx_lvl = rx_s
        if do_ins and ev_arm_wr is not None:
            self.ev_arm = ev_arm_wr

        if crc_load is not None:
            self.crc_buf, self.crc_n = crc_load[0] & M16, crc_load[1]
        elif old_crc_busy:
            b = (self.crc ^ self.crc_buf) & 1
            self.crc = ((self.crc >> 1) ^ (c.poly if b else 0)) & crc_mask(c.poly)
            self.crc_buf >>= 1
            self.crc_n -= 1

        if tick:
            self.last_pins = pins
            if self.dly:
                self.dly -= 1
            elif not mbusy:
                self.pins_out_r = pins_out
                if op == 6 and ((arg >> 6) & 3) == 2:
                    self.irq_waiting = self._new_wait
                self.stalled = 0 if done else 1
                if done and "pins_dir_r" not in new:
                    new["pins_dir_r"] = side_pdir
                if not done:
                    self.pins_dir_r = side_pdir
                if done:
                    for k, v in new.items():
                        if k == "crc":
                            if crc_load is None and not old_crc_busy:
                                self.crc = v
                        else:
                            setattr(self, k, v)
                    self.dly = dly_field

        self.tx.clock(tx_push, tx_data, tx_pop, fifo_clear)
        self.rx.clock(rx_push, rx_data, rx_pop, fifo_clear)
        return irq_set, irq_clr
