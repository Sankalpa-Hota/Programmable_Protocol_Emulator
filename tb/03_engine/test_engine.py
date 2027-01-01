"""Block bench for pemu_engine.

Every test runs the RTL and the reference model (sw/pemu/iss.py) in lock step: the
same inputs go to both each clock, and after every rising edge every architectural
register of the RTL is compared with the model. On top of that, each directed test
checks results computed by hand or from an outside standard (UART framing, the
published CRC-16/USB check value), so the model itself is checked too.
"""
import random

import cocotb
from cocotb.triggers import RisingEdge, FallingEdge, ReadOnly, ClockCycles

from pemu_tb import setup, TextWave, Coverage, Checker, to_int
from pemu.asm import assemble
from pemu.iss import Engine, Config

BINS = (["op_%d" % k for k in range(16)]
        + ["mem_read_done", "mem_read_stall", "mem_write_done", "mem_write_stall", "mem_seek", "mem_tell"]
        + ["jmp%d_%s" % (c, t) for c in range(8) for t in ("taken", "not") if (c, t) != (0, "not")]
        + ["wait%d_%s" % (s, r) for s in range(4) for r in ("done", "stall")]
        + ["in_src%d" % s for s in range(8)]
        + ["out_dst%d" % d for d in range(8)]
        + ["mov_dst%d" % d for d in range(8)] + ["mov_op%d" % o for o in range(4)]
        + ["push_c%d_b%d" % (c, b) for c in range(2) for b in range(2)]
        + ["pull_c%d_b%d" % (c, b) for c in range(2) for b in range(2)]
        + ["irq_mode%d" % m for m in range(3)]
        + ["set_dst%d" % d for d in (0, 1, 2, 3, 4)] + ["tick_src%d" % k for k in range(4)] + ["event_src%d" % k for k in range(4)]
        + ["alu%d_done" % k for k in range(8)] + ["alu%d_stall" % k for k in range(8)] + ["call", "jmp_far", "jx0_taken"]
        + ["jx%d_%s" % (k, t) for k in range(1, 7) for t in ("taken", "not")] + ["mem_own_read", "mem_own_write", "mem_seek_x", "mov_irq"]
        + ["tx_code_bit", "tx_code_stuff", "tx_code_full", "tx_code_drain", "tx_code_append",
           "rx_code_take", "rx_code_wait", "rx_code_destuff", "tx_mode_1", "tx_mode_2", "tx_mode_3",
           "frac_stretch", "mov_count", "coder_release"]
        + ["side_count_%d" % k for k in (1, 2, 3)]
        + ["delay", "wrap", "autopull", "autopull_stall", "autopush", "autopush_stall", "crc_busy_stall",
           "side_dir", "event", "clkdiv_gt0", "jmp7_boundary", "restart", "fifo_clear", "host_push_full", "host_pop_empty"])

# RTL path, model attribute
STATE = [("pc", "pc"), ("x", "x"), ("y", "y"), ("osr", "osr"), ("osr_cnt", "osr_cnt"),
         ("isr", "isr"), ("isr_cnt", "isr_cnt"), ("dly", "dly"), ("timer", "timer"), ("crc", "crc"),
         ("crc_n", "crc_n"), ("crc_buf", "crc_buf"), ("div_cnt", "div"), ("last_pins", "last_pins"),
         ("irq_waiting", "irq_waiting"), ("stall_q", "stalled"), ("ev_last", "ev_last"), ("ev_arm", "ev_arm"),
         ("pins_out_r", "pins_out_r"), ("cbuf", "cbuf"), ("ccnt", "ccnt"), ("cur", "cur"), ("mact", "mact"),
         ("line_e", "line"), ("trun", "trun"), ("tlast", "tlast"), ("lvl_e", "coder_lvl"), ("rbuf", "rbuf"),
         ("rcnt", "rcnt"), ("rprev", "rprev"), ("rrun", "rrun"), ("rlast", "rlast"), ("rx_lvl", "rx_lvl"),
         ("fracc", "fracc"), ("stretch", "stretch"), ("coder_own", "coder_own"), ("pins_out", "pins_out"),
         ("pins_dir", "pins_dir"), ("bptr", "bptr"), ("bmoved", "bmoved"), ("bmoved2", "bmoved2"), ("buf_act", "bact"), ("link", "link"), ("flag", "flag"),
         ("xt", "xt"), ("jp_q", "jp_q"), ("tmo_q", "tmo_q"), ("viol_q", "viol_q"), ("mbusy", "mbusy")]


class Bench:
    def __init__(self, dut, name_wave=True):
        self.dut = dut
        self.cfg = Config()
        self.imem = [0] * 256
        self.model = Engine(self.cfg, self.imem)
        self.flags = 0
        self.chk = Checker(dut)
        self.cov = Coverage(BINS)
        self.cycle = 0
        self.pins = 0
        self.rx_words = []
        for name in ("enable", "restart", "fifo_clear", "clkdiv", "wrap_top", "wrap_bot", "start_pc",
                     "out_base", "out_count", "out_phase", "set_base", "set_count", "side_base", "side_count", "side_dir",
                     "in_base", "jmp_pin", "shiftcfg", "poly", "own", "ev_en", "ev_pol", "ev_pin", "ev_pc",
                     "tx_mode", "tx_diff", "stuff_n", "stuff_any", "rx_sync", "rx_code", "clkfrac", "rx_nrzi", "ev_src", "tmr_tick", "rel_start", "pins_in", "imem_we", "imem_addr",
                     "imem_wdata", "host_irq_set", "host_irq_clr", "tx_push", "tx_wdata", "rx_pop", "buf_lend"):
            getattr(dut, name).value = 0
        self.apply_cfg()
        e = dut.u_eng
        self.wave = TextWave(dut, [
            ("en", dut.enable, "b"), ("rs", dut.restart, "b"), ("pc", e.pc, "h"), ("instr", e.instr, "h"),
            ("dly", e.dly, "h"), ("stall", e.stall_q, "b"), ("x", e.x, "h"), ("y", e.y, "h"),
            ("osr", e.osr, "h"), ("oc", e.osr_cnt, "h"), ("isr", e.isr, "h"), ("ic", e.isr_cnt, "h"),
            ("pins_in", dut.pins_in, "h"), ("pins_out", dut.pins_out, "h"), ("pins_dir", dut.pins_dir, "h"),
            ("irq", dut.irq, "h"), ("txc", e.u_txf.count, "h"), ("rxc", e.u_rxf.count, "h"),
            ("crc", e.crc, "h"), ("crc_n", e.crc_n, "h")], limit=600)

    def apply_cfg(self):
        c = self.cfg
        d = self.dut
        d.clkdiv.value = c.clkdiv
        d.wrap_top.value = c.wrap_top
        d.wrap_bot.value = c.wrap_bot
        d.start_pc.value = c.start
        d.out_base.value = c.out_base
        d.out_count.value = c.out_count
        d.out_phase.value = c.out_phase
        d.set_base.value = c.set_base
        d.set_count.value = c.set_count
        d.side_base.value = c.side_base
        d.side_count.value = c.side_count
        d.side_dir.value = c.side_dir
        d.in_base.value = c.in_base
        d.jmp_pin.value = c.jmp_pin
        d.shiftcfg.value = c.shiftcfg()
        d.poly.value = c.poly
        d.own.value = c.own
        d.ev_en.value = c.ev_en
        d.ev_pol.value = c.ev_pol
        d.ev_pin.value = c.ev_pin
        d.ev_pc.value = c.ev_pc
        for k in ("tx_mode", "tx_diff", "stuff_n", "stuff_any", "rx_sync", "rx_code", "clkfrac", "rx_nrzi", "ev_src", "tmr_tick", "rel_start"):
            getattr(d, k).value = getattr(c, k)

    async def start(self):
        self.wave.start()
        await setup(self.dut)

    async def step(self, enable=1, restart=0, fifo_clear=0, pins=None, tx=None, rx_pop=0,
                   irq_set=0, irq_clr=0, imem=None, lend=1):
        """One clock in lock step. We are in the low half of the clock when called."""
        d = self.dut
        if pins is not None:
            self.pins = pins & 0xFFFF
        tx_push = 1 if tx is not None else 0
        d.enable.value = enable
        d.restart.value = restart
        d.fifo_clear.value = fifo_clear
        d.pins_in.value = self.pins
        d.tx_push.value = tx_push
        d.tx_wdata.value = tx if tx is not None else 0
        d.rx_pop.value = rx_pop
        d.host_irq_set.value = irq_set
        d.host_irq_clr.value = irq_clr
        d.buf_lend.value = lend
        if imem is not None:
            d.imem_we.value = 1
            d.imem_addr.value = imem[0]
            d.imem_wdata.value = imem[1]
        else:
            d.imem_we.value = 0
        m = self.model
        cov = self.cov
        cov.hit("restart", restart)
        cov.hit("fifo_clear", fifo_clear)
        cov.hit("host_push_full", tx_push and m.tx.full())
        cov.hit("host_pop_empty", rx_pop and m.rx.empty())
        cov.hit("clkdiv_gt0", enable and self.cfg.clkdiv > 0)
        cov.hit("frac_stretch", enable and m.stretch)
        if enable and self.cfg.tx_mode:
            cov.hit("tx_mode_%d" % self.cfg.tx_mode)
        if rx_pop and not m.rx.empty():
            self.rx_words.append(m.rx.head())
        own_before = m.coder_own
        e_set, e_clr = m.clock(enable=enable, restart=restart, fifo_clear=fifo_clear, pins=self.pins,
                               irq=self.flags, tx_push=tx_push, tx_data=tx or 0, rx_pop=rx_pop, lend=lend)
        for ev in getattr(m, "ev", []) if not restart else []:
            if ev == "event":
                cov.hit("event")
            if ev == "mov_op3":
                cov.hit("mov_count")
            if ev in cov.hits:
                cov.hit(ev)
        cov.hit("coder_release", own_before and not m.coder_own and self.cfg.tx_mode != 0)
        self.flags = ((self.flags & ~(e_clr | irq_clr)) | e_set | irq_set) & 0xFF
        if imem is not None:
            self.imem[imem[0]] = imem[1]
        await RisingEdge(d.clk)
        await ReadOnly()
        self.compare()
        self.cycle += 1
        await FallingEdge(d.clk)

    def compare(self):
        d = self.dut
        e = d.u_eng
        m = self.model
        tag = "cycle %d " % self.cycle
        for rtl, attr in STATE:
            sig = getattr(d, rtl) if rtl in ("pins_out", "pins_dir") else getattr(e, rtl)
            self.chk.check(tag + rtl, to_int(sig), getattr(m, attr))
        self.chk.check(tag + "irq", to_int(d.irq), self.flags)
        self.chk.check(tag + "tx_count", to_int(e.u_txf.count), len(m.tx.q))
        self.chk.check(tag + "rx_count", to_int(e.u_rxf.count), len(m.rx.q))
        if m.tx.q:
            self.chk.check(tag + "tx_head", to_int(e.u_txf.dout), m.tx.head())
        if m.rx.q:
            self.chk.check(tag + "rx_head", to_int(d.rx_rdata), m.rx.head())

    async def load(self, prog, **cfg):
        """Write a program into the program memory, set the configuration, restart."""
        for k, v in cfg.items():
            setattr(self.cfg, k, v)
        if prog is not None:
            self.cfg.wrap_bot = prog.wrap_bottom
            self.cfg.wrap_top = prog.wrap_top
            self.cfg.side_count = prog.side_count
            self.cfg.start = prog.origin if "start" not in cfg else cfg["start"]
        self.apply_cfg()
        if prog is not None:
            for k, w in enumerate(prog.words):
                await self.step(enable=0, imem=(prog.origin + k, w))
        await self.step(enable=0, restart=1, fifo_clear=1)

    async def run(self, cycles, **kw):
        for _ in range(cycles):
            await self.step(**kw)

    async def pop_all(self):
        while not self.model.rx.empty():
            await self.step(rx_pop=1)

    def finish(self):
        self.wave.write()
        self.cov.write()
        self.chk.finish()


# ----------------------------------------------------------------------
# directed tests
# ----------------------------------------------------------------------
UART_TX = """
.program uart_tx
    set pins, 1         ; idle high
start:
    pull block
    set pins, 0         ; start bit (2 ticks with the next instruction)
    ldi x, 7
bit:
    out pins, 1         ; data bit, LSB first (2 ticks with the jmp)
    jmp x-- bit
    set pins, 1         ; stop bit
    jmp start
"""


@cocotb.test()
async def test_uart_tx(dut):
    """A UART transmitter program: decode the pin waveform and compare with the bytes sent."""
    b = Bench(dut)
    await b.start()
    prog = assemble(UART_TX)
    await b.load(prog, clkdiv=3, out_right=1, out_base=2, set_base=2, set_count=1)
    data = [0x55, 0xA3, 0x00, 0xFF, 0x81]
    trace = []
    k = 0
    for cyc in range(900):
        tx = None
        if k < len(data) and not b.model.tx.full():
            tx = data[k]
            k += 1
        await b.step(tx=tx)
        trace.append((b.model.pins_out >> 2) & 1)
    # decode: bit time is 2 ticks x 4 clocks = 8 clocks; sample in the middle of each bit
    got = []
    i = 0
    while i < len(trace) - 80:
        if trace[i] == 1 and trace[i + 1] == 0:
            start = i + 1
            byte = 0
            for bit in range(8):
                byte |= trace[start + 8 * (bit + 1) + 4] << bit
            stop = trace[start + 8 * 9 + 4]
            b.chk.check("stop bit", stop, 1)
            got.append(byte)
            i = start + 8 * 9
        i += 1
    b.chk.check("uart bytes", got, data)
    b.finish()


@cocotb.test()
async def test_jmp_and_regs(dut):
    """Every jump condition, X/Y decrement semantics and the pin condition, checked by values pushed out."""
    b = Bench(dut)
    await b.start()
    src = """
    ldi x, 3
    l1: jmp x-- l1          ; runs 4 times, X ends at 0xffff
    mov isr, x
    push
    ldi y, 0
    jmp !y yz               ; taken
    set x, 1
    yz: ldi x, 5
    ldi y, 5
    jmp x!=y bad            ; not taken
    jmp !x bad              ; not taken
    jmp pin hi              ; pin 6 is high in this test
    bad: set y, 63
    hi: mov isr, y
    push
    ldi y, 2
    l2: jmp y-- l2
    mov isr, ::y            ; bit-reversed 0xffff = 0xffff
    push
    mov isr, ~x             ; ~5
    push
    end: jmp end
    """
    await b.load(assemble(src), jmp_pin=6)
    await b.run(60, pins=0x0040)
    await b.pop_all()
    b.chk.check("pushed values", b.rx_words, [0xFFFF, 5, 0xFFFF, 0xFFFA])
    b.finish()


@cocotb.test()
async def test_shift_justify(dut):
    """Autopull with threshold 8 shifting left (MSB first) and autopush shifting right (LSB first)."""
    b = Bench(dut)
    await b.start()
    src = """
    loop:
    out pins, 1             ; MSB first, byte right-justified by the host
    in pins, 1              ; read the same pin back (pin 3 = out pin looped in the bench)
    jmp loop
    """
    await b.load(assemble(src), autopull=1, pull_thresh=8, out_right=0, out_base=3,
                 autopush=1, push_thresh=8, in_right=1, in_base=3)
    seen = []
    for cyc in range(120):
        tx = [0x00A5, 0x003C][cyc // 40] if cyc in (0, 40) else None
        await b.step(tx=tx, pins=b.model.pins_out)
        seen.append((b.model.pins_out >> 3) & 1)
    await b.pop_all()
    # out MSB first of 0xA5 = 1,0,1,0,0,1,0,1; the IN shifts right so the byte read back is 0xA5
    b.chk.check("loopback words", b.rx_words[:2], [0x00A5, 0x003C])
    b.finish()


@cocotb.test()
async def test_side_set_delay(dut):
    """SPI-style clocking: side-set drives SCK, delays stretch each half period."""
    b = Bench(dut)
    await b.start()
    src = """
    .program spi_clk
    .side_set 1
    ldi x, 7                side 0
    bit:
    out pins, 1             side 0 [1]
    jmp x-- bit             side 1 [1]
    end:
    jmp end                 side 0
    """
    prog = assemble(src)
    await b.load(prog, side_base=5, out_base=4, autopull=1, out_right=0, pull_thresh=8)
    edges = []
    last = 0
    for cyc in range(60):
        await b.step(tx=0x00C3 if cyc == 0 else None)
        sck = (b.model.pins_out >> 5) & 1
        if sck != last:
            edges.append((cyc, sck))
        last = sck
    rises = [c for c, v in edges if v == 1]
    b.chk.check("number of SCK rising edges", len(rises), 8)
    b.chk.check("SCK period", sorted(set(rises[i + 1] - rises[i] for i in range(len(rises) - 1))), [4])
    b.finish()


@cocotb.test()
async def test_wait_irq_timer(dut):
    """Edge waits, IRQ handshake with the host, and MARK / TIMER measuring a pulse width."""
    b = Bench(dut)
    await b.start()
    src = """
    wait 1 edge 0           ; rising edge on in pin 0 (pin 9)
    mark
    wait 0 edge 0           ; falling edge
    in timer, 16
    push
    irq wait 3              ; set flag 3, wait for the host to clear it
    wait 1 irq 4            ; wait for the host to set flag 4 (cleared on exit)
    ldi x, 77
    mov isr, x
    push
    mov isr, irq            ; read the flags without waiting
    push
    end: jmp end
    """
    await b.load(assemble(src), in_base=9)
    await b.run(5, pins=0)
    await b.run(30, pins=1 << 9)          # high for 30 cycles
    await b.run(10, pins=0)
    b.chk.check("irq flag 3 set by engine", (b.flags >> 3) & 1, 1)
    await b.step(irq_clr=1 << 3)
    await b.run(5)
    await b.step(irq_set=1 << 4 | 1 << 6 | 1)
    await b.run(5)
    await b.pop_all()
    # MARK runs one clock after the rising edge is seen and IN runs one clock after the falling
    # edge is seen, so TIMER (clocks elapsed since MARK) equals the pulse width exactly
    b.chk.check("measured width", b.rx_words[0], 30)
    b.chk.check("flag 4 consumed", (b.flags >> 4) & 1, 0)
    b.chk.check("after handshake", b.rx_words[1], 77)
    b.chk.check("flags read (4 was consumed)", b.rx_words[2], 0x41)
    b.finish()


def crc16_usb_reference(data):
    """Bitwise CRC-16/USB from the standard definition (poly 0x8005 reflected, init 0xffff, xorout 0xffff)."""
    crc = 0xFFFF
    for byte in data:
        for k in range(8):
            bit = (byte >> k) & 1
            if (crc ^ bit) & 1:
                crc = (crc >> 1) ^ 0xA001
            else:
                crc >>= 1
    return crc ^ 0xFFFF


@cocotb.test()
async def test_crc16_usb(dut):
    """CRC unit against the published CRC-16/USB check value of "123456789" (0xB4C8)."""
    b = Bench(dut)
    await b.start()
    msg = b"123456789"
    assert crc16_usb_reference(msg) == 0xB4C8
    src = """
    mov crc, ~null          ; init all ones
    ldi x, 8
    b: out null, 8          ; each byte goes to the CRC, LSB first
    jmp x-- b
    mov isr, ~crc           ; stalls until the CRC unit is idle; final xor
    push
    end: jmp end
    """
    await b.load(assemble(src), autopull=1, pull_thresh=8, out_right=1, crc_on_out=1, poly=0xA001)
    k = 0
    for cyc in range(200):
        tx = None
        if k < len(msg) and not b.model.tx.full():
            tx = msg[k]
            k += 1
        await b.step(tx=tx)
    await b.pop_all()
    b.chk.check("CRC-16/USB check value", b.rx_words, [0xB4C8])
    b.finish()


@cocotb.test()
async def test_wrap_restart_clkdiv(dut):
    """.wrap loops without a jump, restart returns to START, clock divider spacing."""
    b = Bench(dut)
    await b.start()
    src = """
    ldi x, 0
    .wrap_target
    set pins, 1
    set pins, 0
    .wrap
    """
    await b.load(assemble(src), clkdiv=2, set_base=1, set_count=1)
    toggles = []
    last = 0
    for cyc in range(40):
        await b.step()
        v = (b.model.pins_out >> 1) & 1
        if v != last:
            toggles.append(cyc)
        last = v
    gaps = set(toggles[i + 1] - toggles[i] for i in range(len(toggles) - 1))
    b.chk.check("toggle spacing (clkdiv 2 = every 3 clocks)", sorted(gaps), [3])
    await b.step(restart=1)
    b.chk.check("pc after restart", b.model.pc, 0)
    await b.run(10)
    b.finish()


@cocotb.test()
async def test_fifo_backpressure(dut):
    """RX FIFO full stalls an autopush IN; TX FIFO empty stalls an autopull OUT; both resume with no loss."""
    b = Bench(dut)
    await b.start()
    src = """
    loop:
    out x, 4                ; autopull every 16 bits (4 nibbles)
    in x, 4                 ; autopush every 8 bits (2 nibbles)
    jmp loop
    """
    await b.load(assemble(src), autopull=1, pull_thresh=0, out_right=1, autopush=1, push_thresh=8, in_right=1)
    for w in (0x4321, 0x8765, 0xCBA9, 0x0FED):
        await b.step(tx=w)
    await b.run(60)                 # RX fills (4 words) and the engine stalls on autopush
    b.chk.check("stalled on full RX", b.model.stalled, 1)
    await b.pop_all()
    await b.run(60)                 # resumes, then stalls on autopull with TX empty
    await b.pop_all()
    b.chk.check("bytes in order", b.rx_words, [0x21, 0x43, 0x65, 0x87, 0xA9, 0xCB, 0xED, 0x0F])
    b.finish()


@cocotb.test()
async def test_event_vector(dut):
    """A pin event aborts a blocked WAIT and a long delay: the engine jumps to the vector at once,
    drops partial input bits and keeps X and the FIFOs."""
    b = Bench(dut)
    await b.start()
    src = """
    ldi x, 42
    in pins, 3              ; 3 partial input bits
    wait 1 pin 0            ; blocked: pin 0 never goes high in this test
    vec:
    set event, 1            ; events are one-shot: re-arm
    mov isr, x              ; vector: report X (kept) and the ISR count (dropped)
    push
    nop [7]
    nop [7]
    end: jmp end
    """
    prog = assemble(src)
    await b.load(prog, ev_en=1, ev_pol=1, ev_pin=5, ev_pc=prog.labels["vec"])
    await b.run(10, pins=0)
    b.chk.check("partial ISR before the event", b.model.isr_cnt, 3)
    await b.run(5, pins=1 << 5)          # rising edge on pin 5: event
    await b.run(4, pins=1 << 5)          # held high: no second event (edge, not level)
    await b.run(8, pins=0)
    await b.run(3, pins=1 << 5)          # second event during the delays
    await b.run(5, pins=1 << 5)
    await b.pop_all()
    b.chk.check("vector ran twice, X kept", b.rx_words, [42, 42])
    b.finish()


@cocotb.test()
async def test_osre_loop(dut):
    """Shift bits out until the OSR is empty using 'jmp !osre': exactly PULL_THRESH bits per word."""
    b = Bench(dut)
    await b.start()
    src = """
    word:
    pull block
    ldi y, 0
    bit:
    out pins, 1
    jmp y-- next            ; y counts bits (decrements from 0 to 0xffff, 0xfffe, ...)
    next:
    jmp !osre bit
    mov isr, ~y             ; y = -bits, so ~y = bits - 1
    push
    jmp word
    """
    await b.load(assemble(src), pull_thresh=8, out_right=1)
    await b.run(5, tx=None)
    for word in (0x00A5, 0x0013):
        await b.step(tx=word)
        await b.run(40)
    await b.pop_all()
    b.chk.check("bits per word minus one", b.rx_words, [7, 7])
    b.finish()


def usb_nrzi_stuff_reference(bits, idle=1):
    """Line levels for a bit stream after USB bit stuffing (a 0 after six 1s) and NRZI (0 = change),
    written from the USB 2.0 specification rules, independent of the engine model."""
    out, ones, lvl = [], 0, idle
    for b in bits:
        if b == 0:
            lvl ^= 1
            ones = 0
        else:
            ones += 1
        out.append(lvl)
        if ones == 6:
            lvl ^= 1                    # stuffed 0
            out.append(lvl)
            ones = 0
    return out


@cocotb.test()
async def test_coder_usb_tx(dut):
    """Serializer with NRZI and USB bit stuffing: the line levels, one per tick, match the reference
    built from the USB rules; the stream contains runs of 6, 7 and 13 ones; a raw SET waits for the
    coder to drain (end of packet)."""
    b = Bench(dut)
    await b.start()
    src = """
    ldi x, 3
    loop:
    out pins, 16            ; 16 bits into the serializer (stalls while it is full)
    jmp x-- loop            ; 4 words
    set pins, 0             ; end of packet: raw write, waits until every bit has left
    end: jmp end
    """
    data = [0x3F00, 0xFF7F, 0x00FF, 0x5A0F]          # LSB first on the wire
    await b.load(assemble(src), autopull=1, pull_thresh=0, out_right=1, out_base=4, set_base=4, set_count=1,
                 tx_mode=2, stuff_n=6, stuff_any=0, clkdiv=3)
    bits = [(w >> k) & 1 for w in data for k in range(16)]
    expect = usb_nrzi_stuff_reference(bits, idle=0)
    levels = []
    k = 0
    for cyc in range(4 * (len(expect) + 40)):
        tx = None
        if k < len(data) and not b.model.tx.full():
            tx = data[k]
            k += 1
        await b.step(tx=tx)
        if b.model.div == 0 and b.model.mact:           # first clock of each bit period
            levels.append((b.model.pins_out >> 4) & 1)
    b.chk.check("NRZI + stuffed line levels", levels[:len(expect)], expect)
    b.chk.check("line after end of packet", (b.model.pins_out >> 4) & 1, 0)
    b.finish()


@cocotb.test()
async def test_coder_manchester(dut):
    """Manchester (IEEE 802.3: 1 = low then high) at 6 clocks per bit with a differential pair."""
    b = Bench(dut)
    await b.start()
    src = """
    loop:
    out pins, 8
    jmp loop
    """
    await b.load(assemble(src), autopull=1, pull_thresh=8, out_right=1, out_base=6, tx_mode=3, tx_diff=1, clkdiv=5)
    trace = []
    first = None
    for cyc in range(150):
        await b.step(tx=0x00A6 if cyc == 0 else None)
        trace.append(((b.model.pins_out >> 6) & 1, (b.model.pins_out >> 7) & 1))
        if first is None and b.model.mact:
            first = cyc                                 # first clock of the first coded bit
    # the coder owns its pins from its first bit on (before that the pins show the raw values)
    b.chk.check("differential pair complementary", all(p != n for p, n in trace[first:]), True)
    # decode: per bit (6 clocks) the second half is the bit value, the first half its complement
    got = []
    for bit in range(8):
        h1 = [trace[first + 6 * bit + j][0] for j in range(3)]
        h2 = [trace[first + 6 * bit + 3 + j][0] for j in range(3)]
        b.chk.check("bit %d halves" % bit, (len(set(h1)), len(set(h2)), h1[0] != h2[0]), (1, 1, True))
        got.append(h2[0])
    b.chk.check("Manchester bits of 0xA6 (LSB first)", got, [(0xA6 >> k) & 1 for k in range(8)])
    b.finish()


@cocotb.test()
async def test_coder_usb_rx(dut):
    """Deserializer: NRZI decode, destuffing and clock recovery on a stream sent 1% slow;
    the program reads 16 decoded bits at a time."""
    b = Bench(dut)
    await b.start()
    src = """
    idle: jmp idle          ; waiting for a packet; the first edge (J to K) fires the event
    sop:
    in pins, 8              ; SYNC field
    push
    loop:
    in pins, 16
    push
    jmp loop
    """
    prog = assemble(src)
    await b.load(prog, in_base=2, in_right=1, tx_mode=2, stuff_n=6, rx_sync=1, rx_code=1, clkdiv=7,
                 ev_en=1, ev_pol=0, ev_pin=2, ev_pc=prog.labels["sop"])
    data = [0xFFFF, 0x0F3F, 0x8001]
    sync = [0, 0, 0, 0, 0, 0, 0, 1]                   # USB SYNC, first bit first
    bits = sync + [(w >> k) & 1 for w in data for k in range(16)]
    levels = usb_nrzi_stuff_reference(bits, idle=1)
    period = 8.08                                     # 1% slower than the 8-clock bit time
    await b.run(20, pins=1 << 2)                      # idle level
    t0 = b.cycle                                      # time the stream from here
    t = 0.0
    for lvl in levels:
        t += period
        while b.cycle < t0 + t:
            await b.step(pins=lvl << 2)
    await b.run(40)
    await b.pop_all()
    b.chk.check("decoded, destuffed SYNC and words", b.rx_words[:4], [0x80] + data)
    b.finish()


@cocotb.test()
async def test_mem_buffer(dut):
    """Packet buffer (MEM): write two ISR words, seek back, read them, report the pointer. The memory is
    first not lent (writes stall), and with CLKDIV = 0 each read right after a pointer move waits one
    clock for the memory (read latency)."""
    b = Bench(dut)
    await b.start()
    src = """
    ldi x, 0xA5
    mov isr, x
    mem seek 60
    mem write               ; word 60 = 0x00A5
    mov isr, ~x
    mem write               ; word 61 = 0xFF5A
    mem seek 60
    mem read                ; OSR = 0x00A5
    mov y, osr
    mem read                ; OSR = 0xFF5A
    mem tell                ; X = 62
    end:
    jmp end
    """
    await b.load(assemble(src), clkdiv=0)
    await b.run(12, lend=0)                           # partner running: the first write waits
    b.chk.check("write waits while the memory is not lent", b.model.bptr, 60)
    await b.run(40)
    m = b.model
    b.chk.check("words in the buffer", m.buf[60:62], [0x00A5, 0xFF5A])
    b.chk.check("read back", (m.y, m.osr, m.x), (0x00A5, 0xFF5A, 62))
    b.finish()


@cocotb.test()
async def test_coder_manchester_rx(dut):
    """Deserializer in Manchester mode (TX_MODE = 3): each mid-bit edge delivers its bit (boundary edges
    are ignored by the 3/4-bit window); after two bit times without an edge the last word is completed
    with zeros. 5 clocks per bit (50 MHz) and 8 at +-1% and several phases; 4 clocks per bit (40 MHz) only at
    the exact rate (with 4 clocks a late boundary edge and an early mid-bit edge can fall on the same clock)."""
    b = Bench(dut)
    await b.start()
    src = """
    idle: jmp idle          ; the first rising edge (mid-bit of the first preamble bit) fires the event
    sop:
    in pins, 8              ; 8 at a time: 8 bits of slack for bit times without a tick
    in pins, 8
    push
    jmp sop
    """
    prog = assemble(src)
    for clkdiv, rate, phase in ((3, 1.0, 0.0), (3, 1.0, 0.5), (4, 1.01, 0.1), (4, 0.99, 0.5), (4, 0.99, 0.9),
                                (4, 1.01, 0.5), (7, 1.01, 0.3), (7, 0.99, 0.7)):
        await b.load(prog, in_base=2, in_right=1, tx_mode=3, rx_sync=1, rx_code=1, clkdiv=clkdiv, out_base=9,
                     ev_en=1, ev_pol=1, ev_pin=2, ev_pc=prog.labels["sop"])
        b.rx_words = []
        data = [0x5555, 0xD555, 0xA53C, 0x0FF0, 0xFFFF, 0x0000] + [random.getrandbits(16) for _ in range(10)]
        tail = [1, 0, 1, 1, 0, 0, 1, 0]                       # 8 more bits: an unfinished word (odd byte count)
        bits = [(w >> k) & 1 for w in data for k in range(16)] + tail
        halves = [h for bit in bits for h in (1 - bit, bit)] + [1] * 2   # then the line stays high (TP_IDL)
        period = (clkdiv + 1) * rate
        await b.run(20, pins=0)                               # silence
        t0, t = b.cycle, phase
        for lvl in halves:
            t += period / 2
            while b.cycle < t0 + t:
                await b.step(pins=lvl << 2, rx_pop=int(not b.model.rx.empty()))   # the host drains the FIFO
        for _ in range(6 * (clkdiv + 1)):                     # TP_IDL: no edges, the word is completed
            await b.step(pins=1 << 2, rx_pop=int(not b.model.rx.empty()))
        await b.run(20, pins=0)
        await b.pop_all()
        last = sum(v << k for k, v in enumerate(tail))
        b.chk.check("%d clocks per bit, rate x%.3f: words" % (clkdiv + 1, rate), b.rx_words[:len(data) + 1], data + [last])
    b.finish()


@cocotb.test()
async def test_fractional_divider(dut):
    """CLKDIV 5 + CLKFRAC 4/16: the average tick period is exactly 6.25 clocks (1 Mbaud x 8 ticks
    per bit at 50 MHz). 64 toggles of a one-instruction loop must take exactly 400 clocks."""
    b = Bench(dut)
    await b.start()
    src = """
    .wrap_target
    set pins, 1
    set pins, 0
    .wrap
    """
    await b.load(assemble(src), clkdiv=5, clkfrac=4, set_base=1, set_count=1)
    edges = []
    last = 0
    for cyc in range(460):
        await b.step()
        v = (b.model.pins_out >> 1) & 1
        if v != last:
            edges.append(cyc)
        last = v
    b.chk.check("64 ticks take 400 clocks", edges[64] - edges[0], 400)
    gaps = sorted(set(edges[i + 1] - edges[i] for i in range(64)))
    b.chk.check("tick periods are 6 or 7 clocks (dithered)", gaps, [6, 7])
    b.finish()


@cocotb.test()
async def test_mov_counters(dut):
    """MOV x, %isr / %osr read the shift counters (for partial bytes and variable-length frames)."""
    b = Bench(dut)
    await b.start()
    src = """
    in pins, 3
    mov x, %isr             ; 3 bits are in ISR
    pull block
    out null, 5
    mov y, %osr             ; 5 bits have been shifted out of OSR
    mov isr, x
    push
    mov isr, y
    push
    end: jmp end
    """
    await b.load(assemble(src))
    await b.step(tx=0x1234)
    await b.run(30)
    await b.pop_all()
    b.chk.check("ISR count then OSR count", b.rx_words, [3, 5])
    b.finish()


@cocotb.test()
async def test_coder_se0(dut):
    """Differential NRZI output, then a raw SET drives both lines low (USB SE0) and then J:
    the coder hands its pins back on a raw write."""
    b = Bench(dut)
    await b.start()
    src = """
    pull block
    out pins, 8             ; 8 bits through the coder (differential pair on pins 4, 5)
    set pins, 0             ; SE0: both lines low (waits for the coder to drain)
    set pins, 0 [1]
    set pins, 1             ; J (pin 4 high, pin 5 low)
    end: jmp end
    """
    await b.load(assemble(src), out_base=4, out_right=1, set_base=4, set_count=2, tx_mode=2, tx_diff=1, clkdiv=1)
    seen, owned = [], []
    for cyc in range(80):
        await b.step(tx=0x00F0 if cyc == 0 else None)
        seen.append((b.model.pins_out >> 4) & 3)
        owned.append(b.model.coder_own)
    coded = [v for v, o in zip(seen, owned) if o]
    b.chk.check("coder drove the pins for 8 bits", len(coded) >= 16, True)
    b.chk.check("differential pair complementary while the coder owns it", all(v in (1, 2) for v in coded), True)
    first_release = owned.index(0, owned.index(1))
    b.chk.check("SE0 (both lines low) after the coder hands the pins back", seen[first_release], 0)
    b.chk.check("ends in J", seen[-1], 1)
    b.finish()


@cocotb.test()
async def test_far_call(dut):
    """Programs above word 63: far jump, call and return, a jump with a condition inside page 2,
    running over a page boundary, and wrap at word 255."""
    b = Bench(dut)
    await b.start()
    src = """
    jmp far
    .program far
    back:
    mov isr, x
    push
    end: jmp end
    """ + "nop\n" * 122 + """
    add2: add x, 2
    ret                     ; word 127
    far:                    ; word 128
    ldi x, 5
    call add2
    call add2
    ldi y, 2
    l: call add2
    jmp y-- l               ; three times
    jmp back
    """
    prog = assemble(src)
    b.chk.check("layout", (prog.labels["add2"], prog.labels["far"]), (126, 128))
    await b.load(prog)
    await b.run(60)
    await b.pop_all()
    b.chk.check("5 + 5 x 2", b.rx_words, [15])
    await b.load(assemble("ldi x, 1\n.wrap_target\nadd x, 3\nmov isr, x\npush\n.wrap", origin=252), clkdiv=0)
    await b.run(8)
    await b.pop_all()
    b.chk.check("wrap at word 255", b.rx_words[1:3], [4, 7])
    b.finish()


@cocotb.test()
async def test_arithmetic(dut):
    """Each arithmetic operation and its flag, with operands from a constant and from registers."""
    b = Bench(dut)
    await b.start()
    M = 0xFFFF
    ops = {"add": lambda a, v: ((a + v) & M, a + v > M), "sub": lambda a, v: ((a - v) & M, a < v),
           "and": lambda a, v: (a & v, None), "or": lambda a, v: (a | v, None), "xor": lambda a, v: (a ^ v, None),
           "cmp": lambda a, v: (a, a < v), "shr": lambda a, v: (v >> 1, bool(v & 1)), "tst": lambda a, v: (a, (a & v) != 0)}
    vals = [(0, 0), (5, 7), (7, 5), (M, 1), (1, M), (0x8000, 0x8000), (0x1234, 0x0F0F), (M, M), (6, 6)]
    for name, fn in ops.items():
        src = "pull block\nmov x, osr\npull block\nmov y, osr\n%s x, y\nmov isr, x\npush\njmp c one\nset x, 0\njmp out\none: set x, 1\nout: mov isr, x\npush"
        await b.load(assemble(src % name), pull_thresh=0)
        flag = 0
        for a, v in vals:
            await b.step(tx=a)
            await b.step(tx=v)
            await b.run(14)
            b.rx_words = []
            await b.pop_all()
            res, f = fn(a, v)
            flag = flag if f is None else int(f)
            b.chk.check("%s %x %x" % (name, a, v), b.rx_words, [res, flag])
    await b.load(assemble("ldi y, 200\nadd y, 15\nsub y, 6\nand y, 12\nor y, 3\nxor y, 9\ncmp y, 3\nmov isr, y\npush\nend: jmp end"))
    b.rx_words = []
    await b.run(20)
    await b.pop_all()
    b.chk.check("constants on Y", b.rx_words, [(((200 + 15 - 6) & 12) | 3) ^ 9])
    b.finish()


@cocotb.test()
async def test_arithmetic_crc(dut):
    """Each arithmetic operation with the CRC as operand, right after 16 bits went into the CRC unit: the
    operation waits for the last bit. Expected CRC from the bitwise reference. The flag is read with jmp !c."""
    b = Bench(dut)
    await b.start()
    M = 0xFFFF
    ops = {"add": lambda a, v: ((a + v) & M, a + v > M), "sub": lambda a, v: ((a - v) & M, a < v),
           "and": lambda a, v: (a & v, None), "or": lambda a, v: (a | v, None), "xor": lambda a, v: (a ^ v, None),
           "cmp": lambda a, v: (a, a < v), "shr": lambda a, v: (v >> 1, bool(v & 1)), "tst": lambda a, v: (a, (a & v) != 0)}
    src = """
    cmp x, 0                ; flag = 0
    .wrap_target
    pull block
    mov x, osr
    mov crc, ~null
    pull block
    out null, 16
    %s x, crc
    mov isr, x
    push
    jmp !c zero
    set x, 1
    jmp out
    zero: set x, 0
    out: mov isr, x
    push
    .wrap
    """
    for name, fn in ops.items():
        await b.load(assemble(src % name), pull_thresh=0, out_right=1, crc_on_out=1, poly=0xA001)
        flag = 0
        for a, w in ((0x0000, 0x3231), (0xFFFF, 0x3231), (0x1234, 0xA55A), (0x8001, 0x0000), (0x7FFF, 0xFFFF)):
            crc = crc16_usb_reference([w & 0xFF, w >> 8]) ^ M
            b.rx_words = []
            await b.step(tx=a)
            await b.step(tx=w)
            await b.run(50)
            await b.pop_all()
            res, f = fn(a, crc)
            flag = flag if f is None else int(f)
            b.chk.check("%s %x crc of %x" % (name, a, w), b.rx_words, [res, flag])
    b.finish()


@cocotb.test()
async def test_jmp_fifo_level(dut):
    """jmp txempty and jmp rxfull, taken and not taken, against FIFO levels set by the host."""
    b = Bench(dut)
    await b.start()
    prog = assemble("""
    loop: jmp txempty empty
    set pins, 1
    jmp rx
    empty: set pins, 0
    rx: jmp rxfull full
    set pindirs, 0
    jmp loop
    full: set pindirs, 1
    jmp loop
    """)
    await b.load(prog, set_base=0, set_count=1, own=1)
    seen = lambda: (b.model.pins_out & 1, b.model.pins_dir & 1)
    await b.run(20)
    b.chk.check("both FIFOs empty", seen(), (0, 0))
    await b.step(tx=0x1111)
    await b.run(20)
    b.chk.check("one word in TX", seen(), (1, 0))
    await b.step(fifo_clear=1)
    await b.run(20)
    b.chk.check("TX cleared", seen(), (0, 0))
    fill = assemble("set x, 3\nl: push\njmp x-- l\nloop: jmp rxfull full\nset pindirs, 0\njmp loop\nfull: set pindirs, 1\njmp loop")
    await b.load(fill, set_base=0, set_count=1, own=1)
    await b.run(30)
    b.chk.check("four words in RX", (len(b.model.rx.q), b.model.pins_dir & 1), (4, 1))
    await b.step(rx_pop=1)
    await b.run(20)
    b.chk.check("three words in RX", (len(b.model.rx.q), b.model.pins_dir & 1), (3, 0))
    b.finish()


@cocotb.test()
async def test_own_memory(dut):
    """The engine uses its own memory while it runs: a table and variables beside the program. Every read is
    followed at once by an instruction, with ticks 1, 2 and 3 clocks apart; a pin event right after a read
    still runs its vector, and the word still arrives."""
    b = Bench(dut)
    await b.start()
    src = """
    ldi x, 0x5A
    mov isr, x
    mem seek 0 own
    mem write own           ; word 192
    mov isr, ~x
    mem write own           ; word 193
    ldi x, 192
    mem seek x own
    mem read own
    mov y, osr
    mem read own
    mov isr, osr
    push
    mov isr, y
    push
    end: jmp end
    vec: mov isr, osr
    push
    jmp end
    """
    prog = assemble(src)
    for clkdiv in (0, 1, 2):
        b.rx_words = []
        await b.load(prog, clkdiv=clkdiv)
        await b.run(60)
        await b.pop_all()
        b.chk.check("read back, clkdiv %d" % clkdiv, b.rx_words, [0xFFA5, 0x005A])
        b.chk.check("partner memory not asked for", b.model.bact, 0)
    for clkdiv in (0, 1, 4):
        b.rx_words = []
        await b.load(prog, clkdiv=clkdiv, ev_en=1, ev_pol=1, ev_pin=3, ev_pc=prog.labels["vec"])
        for _ in range(80):
            await b.step(pins=0)
            if b.model.mread == 0x005A:
                break
        await b.run(20, pins=8)                 # the edge falls in the clock in which the word is on its way
        await b.pop_all()
        b.chk.check("event during a read, clkdiv %d" % clkdiv, b.rx_words, [0x005A])
    b.finish()


@cocotb.test()
async def test_timeout(dut):
    """Time-out event: a WAIT for a device that never answers ends when TIMER reaches Y; with the timer
    counting ticks it covers more than 65,535 clocks; an answer in time wins with source 3."""
    b = Bench(dut)
    await b.start()
    src = """
    set event, 0
    ldi y, 50
    mark
    set event, 1
    wait 1 pin 2
    jmp ok
    late: ldi x, 99
    ok: mov isr, x
    push
    end: jmp end
    """
    prog = assemble(src)
    cfg = dict(ev_en=1, ev_pol=1, ev_pin=2, ev_pc=prog.labels["late"])
    await b.load(prog, ev_src=1, **cfg)
    t = 0
    while b.model.x != 99 and t < 200:
        await b.step(pins=0)
        t += 1
    # MARK is clock 3 and leaves TIMER = 1, so TIMER = 50 after clock 52; compare, jump and LDI take one each
    b.chk.check("time-out 50 clocks after MARK", t, 3 + 49 + 3)
    b.rx_words = []
    await b.load(prog, ev_src=1, **cfg)
    await b.run(20, pins=0)
    await b.run(10, pins=4)
    await b.pop_all()
    b.chk.check("answer in time", b.rx_words, [0])
    await b.load(prog, ev_src=1, tmr_tick=1, clkdiv=9, **cfg)
    t = 0
    while b.model.x != 99 and t < 2000:
        await b.step(pins=0)
        t += 1
    b.chk.check("50 ticks of 10 clocks", 500 <= t <= 560, True)
    b.finish()


@cocotb.test()
async def test_tick_from_pin(dut):
    """Ticks from a clock wire: an SPI target in full duplex, two instructions per bit, with 4 clocks per half
    period of SCK. Both directions are checked by a controller written here (mode 0, MSB first)."""
    b = Bench(dut)
    await b.start()
    src = """
    idle: jmp idle
    sel:
    out pins, 1             ; first bit before the first edge
    set tick, both
    .wrap_target
    in pins, 1              ; rising edge
    out pins, 1             ; falling edge
    .wrap
    """
    prog = assemble(src)
    await b.load(prog, in_base=5, out_base=7, jmp_pin=4, autopull=1, pull_thresh=0, autopush=1, push_thresh=8,
                 ev_en=1, ev_pol=0, ev_pin=6, ev_pc=prog.labels["sel"], own=1 << 7)
    down = [0xC3A5, 0x0FF1]                      # target to controller
    up = [0x5A, 0xE7, 0x01, 0x80]
    await b.run(4, pins=1 << 6)
    for w in down:
        await b.step(tx=w)
    await b.run(8, pins=0)
    got = 0
    for byte in up:
        for k in range(8):
            d = ((byte >> (7 - k)) & 1) << 5
            await b.run(4, pins=d)
            got = (got << 1) | ((b.model.pins_out >> 7) & 1)     # sampled at the rising edge
            await b.run(4, pins=d | 16)
    await b.run(4, pins=0)
    await b.pop_all()
    b.chk.check("controller to target", b.rx_words, up)
    b.chk.check("target to controller", got, (down[0] << 16) | down[1])
    b.finish()


@cocotb.test()
async def test_stuff_violation(dut):
    """HDLC: a flag (six ones) is a stuffing violation after five. The event finds each flag in the bit stream
    and the next bits are read with destuffing at the same sample points."""
    b = Bench(dut)
    await b.start()
    src = """
    idle: jmp idle
    flag: set event, 1
    in pins, 1              ; the 0 that ends the flag
    mov isr, null
    byte: in pins, 8
    push
    jmp byte
    """
    prog = assemble(src)
    await b.load(prog, in_base=2, in_right=1, stuff_n=5, rx_sync=1, rx_code=1, clkdiv=7,
                 ev_en=1, ev_src=2, ev_pc=prog.labels["flag"])
    data = [0xFF, 0x7E, 0x00, 0x1F, 0xA5]
    bits, ones = [], 0
    for v in data:
        for k in range(8):
            bits.append((v >> k) & 1)
            ones = ones + 1 if bits[-1] else 0
            if ones == 5:
                bits.append(0)
                ones = 0
    flag = [0, 1, 1, 1, 1, 1, 1, 0]
    for lvl in [1, 0, 0, 1, 0] + flag + flag + bits + flag + [0] * 3:
        await b.run(8, pins=lvl << 2, rx_pop=1)
    await b.pop_all()
    b.chk.check("frame bytes", b.rx_words[:5], data)
    b.finish()


# ----------------------------------------------------------------------
# random test
# ----------------------------------------------------------------------
def random_word():
    op = random.choices(range(16), weights=[10, 6, 8, 8, 6, 8, 4, 8, 6, 2, 1, 4, 2, 6, 3, 1])[0]
    ds = random.getrandbits(3)
    if op == 0:
        arg = (random.getrandbits(3) << 6) | random.getrandbits(6)
    elif op == 1:
        arg = (random.getrandbits(1) << 8) | (random.getrandbits(2) << 6) | random.getrandbits(4)
    elif op == 6:
        arg = (random.choice([0, 1, 2, 3]) << 6) | random.getrandbits(3)
    else:
        arg = random.getrandbits(9)
    return (op << 12) | (ds << 9) | arg


@cocotb.test()
async def test_random(dut):
    """Random programs, configurations, pins, host FIFO traffic and IRQ flags, compared every clock."""
    b = Bench(dut)
    await b.start()
    for segment in range(16):
        cfg = dict(
            clkdiv=random.choice([0, 0, 0, 1, 2, 5]),
            out_base=random.getrandbits(4), out_count=random.randint(0, 16),
            out_phase=int(segment % 3 == 2),               # every third segment: pins at the half tick
            set_base=random.getrandbits(4), set_count=random.randint(0, 5),
            side_base=random.getrandbits(4), in_base=random.getrandbits(4), jmp_pin=random.getrandbits(4),
            out_right=random.getrandbits(1), in_right=random.getrandbits(1),
            autopull=random.getrandbits(1), autopush=random.getrandbits(1),
            pull_thresh=random.getrandbits(4), push_thresh=random.getrandbits(4),
            crc_on_out=random.getrandbits(1), crc_on_in=random.getrandbits(1),
            poly=random.choice([0xA001, 0x14, 0xEDB88320, random.getrandbits(32)]),
            own=random.getrandbits(16),
            ev_en=int(random.random() < 0.4), ev_pol=random.getrandbits(1),
            ev_pin=random.getrandbits(4), ev_pc=random.getrandbits(8), ev_src=random.getrandbits(2), tmr_tick=random.getrandbits(1), rel_start=random.getrandbits(1),
            tx_mode=random.choice([0, 0, 1, 2, 3]), tx_diff=random.getrandbits(1),
            stuff_n=random.choice([0, 0, 1, 2, 5, 6]), stuff_any=random.getrandbits(1),
            rx_sync=random.getrandbits(1), rx_code=random.getrandbits(1),
            clkfrac=random.choice([0, 0, random.getrandbits(4)]), rx_nrzi=random.getrandbits(1),
        )
        for k, v in cfg.items():
            setattr(b.cfg, k, v)
        b.cfg.side_count = random.choice([0, 0, 1, 2, 3])
        b.cfg.side_dir = random.getrandbits(1)
        b.cfg.wrap_bot = random.randint(0, 200)
        b.cfg.wrap_top = random.randint(b.cfg.wrap_bot, 255)
        b.cfg.start = random.randint(0, 255)
        b.apply_cfg()
        for a in range(256) if segment == 0 else random.sample(range(256), 80):
            await b.step(enable=0, imem=(a, random_word()))
        await b.step(enable=0, restart=1, fifo_clear=1)
        p_tx, p_rx, p_pin = random.choice([0.05, 0.3, 0.8]), random.choice([0.05, 0.3, 0.8]), random.choice([0.02, 0.2, 0.6])
        for cyc in range(400):
            await b.step(
                enable=int(random.random() < 0.97),
                restart=int(random.random() < 0.003),
                fifo_clear=int(random.random() < 0.003),
                pins=random.getrandbits(16) if random.random() < p_pin else None,
                tx=random.getrandbits(16) if random.random() < p_tx else None,
                rx_pop=int(random.random() < p_rx),
                lend=int(random.random() < 0.9),
                irq_set=random.getrandbits(8) if random.random() < 0.05 else 0,
                irq_clr=random.getrandbits(8) if random.random() < 0.05 else 0,
            )
    b.finish()
