"""PEMU host driver for MicroPython (Tiny Tapeout demo board, RP2350).

Same frames and register map as the desktop driver tb/common/chip.py:
    ui[0] SCK, ui[1] CS_N, ui[2] MOSI, uo[0] MISO; SPI mode 0, MSB first, 16-bit words.
    0x10 addr data..  write registers      0x20 addr ..  read registers
    0x30|e data..     push to engine e     0x40|e ..     pop from engine e
    0x50|p addr data..  write program memory 0x60|p addr ..  read program memory
                      (addr = engine << 6 | word, p = 64-word page 0 to 3)

The driver only talks to a transport with one method, xfer(bytes) -> bytes (one CS-low frame).
BitBangSpi below drives the pins on the board; the test bench passes its own transport.
Plain Python, so it also runs under CPython.
"""

REG_CTRL, REG_CMD, REG_IRQ, REG_STATUS, REG_ID, REG_PINS = 0, 1, 2, 3, 4, 5
CHIP_ID = 0x5045
F_CLK = 50_000_000


def eng_base(e):
    return 0x10 * (e + 1)


def words_to_bytes(words):
    out = []
    for v in words:
        out += [(v >> 8) & 0xFF, v & 0xFF]
    return out


class Config:
    """Engine configuration (see 09 Pins, registers and IRQ). Fields as in pemu.iss.Config."""

    FIELDS = dict(clkdiv=0, clkfrac=0, wrap_top=63, wrap_bot=0, start=0, out_base=0, out_count=0, out_phase=0, set_base=0,
                  set_count=0, side_base=0, side_count=0, side_dir=0, in_base=0, jmp_pin=0, out_right=0, in_right=0,
                  autopull=0, autopush=0, pull_thresh=0, push_thresh=0, crc_on_out=0, crc_on_in=0, poly=0,
                  ev_en=0, ev_pol=0, ev_pin=0, ev_pc=0, ev_src=0, tmr_tick=0, rel_start=0, rx_nrzi=0, tx_mode=0, tx_diff=0, stuff_n=0, stuff_any=0,
                  rx_sync=0, rx_code=0)

    def __init__(self, **kw):
        for k, v in self.FIELDS.items():
            setattr(self, k, v)
        for k, v in kw.items():
            if k not in self.FIELDS:
                raise KeyError(k)
            setattr(self, k, v)

    def shiftcfg(self):
        return (self.out_right | (self.in_right << 1) | (self.autopull << 2) | (self.autopush << 3)
                | ((self.pull_thresh & 15) << 4) | ((self.push_thresh & 15) << 8)
                | (self.crc_on_out << 12) | (self.crc_on_in << 13))

    def regs(self, own):
        """The 11 words written from the engine base, then the event word at base + 0xE."""
        c = self
        return [c.clkdiv, (c.wrap_top << 8) | c.wrap_bot, (c.tmr_tick << 14) | (c.clkfrac << 8) | c.start,
                (c.rel_start << 10) | (c.out_phase << 9) | (c.out_count << 4) | c.out_base,
                (c.rx_code << 15) | (c.rx_sync << 14) | (c.stuff_any << 13) | (c.stuff_n << 10)
                | (c.tx_diff << 9) | (c.tx_mode << 7) | (c.set_count << 4) | c.set_base,
                (c.rx_nrzi << 7) | (c.side_dir << 6) | (c.side_count << 4) | c.side_base,
                (c.jmp_pin << 4) | c.in_base, c.shiftcfg(), own, c.poly & 0xFFFF, (c.poly >> 16) & 0xFFFF], \
               (c.ev_en << 15) | (c.ev_pol << 14) | (c.ev_src << 12) | (c.ev_pin << 8) | c.ev_pc


def clkdiv_for(f_tick, f_clk=F_CLK):
    """CLKDIV so that ticks come at about f_tick."""
    return max(1, round(f_clk / f_tick)) - 1


def clkdiv_frac_for(f_tick, f_clk=F_CLK):
    """(CLKDIV, CLKFRAC in sixteenths) for an exact average tick rate."""
    p16 = max(16, round(16 * f_clk / f_tick))
    return p16 // 16 - 1, p16 % 16


class Pemu:
    def __init__(self, xfer):
        self.xfer = xfer            # xfer(list of bytes) -> list of bytes, one frame
        self.enabled = 0

    # ---- registers ----
    def wr(self, addr, *vals):
        self.xfer([0x10, addr] + words_to_bytes(vals))

    def rd(self, addr, n=1):
        r = self.xfer([0x20, addr] + [0] * (2 * n))
        v = [(r[2 + 2 * k] << 8) | r[3 + 2 * k] for k in range(n)]
        return v if n > 1 else v[0]

    def chip_id(self):
        return self.rd(REG_ID)

    def status(self):
        return self.rd(REG_STATUS)

    def levels(self):
        """Words waiting: ([TX FIFO of engine 0..3], [RX FIFO of engine 0..3]), read in one frame."""
        t, r = self.rd(6, 2)
        return [(t >> 4 * e) & 15 for e in range(4)], [(r >> 4 * e) & 15 for e in range(4)]

    # ---- program memory ----
    # addr = engine << 8 | word; the 64-word page travels in the command byte
    def write_imem(self, addr, words):
        self.xfer([0x50 | (addr >> 6) & 3, (addr >> 2) & 0xC0 | addr & 63] + words_to_bytes(words))

    def read_imem(self, addr, n):
        r = self.xfer([0x60 | (addr >> 6) & 3, (addr >> 2) & 0xC0 | addr & 63] + [0] * (2 * n))
        return [(r[2 + 2 * k] << 8) | r[3 + 2 * k] for k in range(n)]

    # ---- engines ----
    def load(self, eng, prog, cfg=None, own=0, clkdiv=0, clkfrac=0):
        """Load prog (an entry of programs.PROGRAMS) into engine eng and configure it.
        Wrap, side count and start come from the program, as in chip.py."""
        cfg = cfg or Config()
        cfg.wrap_bot, cfg.wrap_top = prog["wrap_bottom"], prog["wrap_top"]
        cfg.side_count, cfg.start = prog["side_count"], prog["origin"]
        cfg.clkdiv, cfg.clkfrac = clkdiv, clkfrac
        self.stop(1 << eng)                 # program memory is written only while the engine is stopped
        self.write_imem((eng << 8) | prog["origin"], prog["words"])
        regs, ev = cfg.regs(own)
        self.wr(eng_base(eng), *regs)
        self.wr(eng_base(eng) + 0xE, ev)
        return cfg

    def start(self, mask):
        """Restart and clear the FIFOs of the engines in mask, then enable them (others keep running)."""
        self.wr(REG_CMD, (mask << 4) | mask)
        self.enabled |= mask
        self.wr(REG_CTRL, self.enabled)

    def stop(self, mask):
        self.enabled &= ~mask
        self.wr(REG_CTRL, self.enabled)

    def push(self, eng, words, max_polls=100_000):
        """Push with flow control: wait for space in the TX FIFO before each word."""
        for w in words:
            n = 0
            while (self.status() >> eng) & 1:
                n += 1
                if n > max_polls:
                    raise OSError("engine %d TX FIFO stays full" % eng)
            self.xfer([0x30 | eng] + words_to_bytes([w]))

    def pop(self, eng, n, max_polls=100_000):
        """Pop n words, waiting for each one. Returns what arrived before max_polls status reads."""
        out = []
        for _ in range(n):
            k = 0
            while not (self.status() >> (4 + eng)) & 1:
                k += 1
                if k > max_polls:
                    return out
            r = self.xfer([0x40 | eng, 0, 0])
            out.append((r[1] << 8) | r[2])
        return out


# ---- example-program helpers (as in sw/pemu/library.py) ----
def i2c_cmd(prog, routine, payload=0):
    return (prog["labels"][routine] << 10) | (payload & 0x3FF)


def i2c_start(prog):
    return i2c_cmd(prog, "start")


def i2c_stop(prog):
    return i2c_cmd(prog, "stop")


def i2c_write(prog, byte):
    return i2c_cmd(prog, "write", ((~byte) & 0xFF) << 2)


def i2c_read(prog, ack):
    return i2c_cmd(prog, "read", (1 if ack else 0) << 9)


def jtag_words(pairs):
    """Pack (tms, tdi) pairs, 8 per FIFO word: bit 2k = TDI, bit 2k+1 = TMS."""
    words = []
    for k in range(0, len(pairs), 8):
        w = 0
        for j, (tms, tdi) in enumerate(pairs[k:k + 8]):
            w |= (tdi & 1) << (2 * j) | (tms & 1) << (2 * j + 1)
        words.append(w)
    return words


def jtag_idcode_sequence():
    """Reset, Shift-DR for 32 bits, back to Run-Test/Idle. Returns (pairs, first TDO sample of the IDCODE)."""
    pairs = [(1, 0)] * 5 + [(0, 0), (1, 0), (0, 0), (0, 0)]
    first = len(pairs)
    pairs += [(1 if k == 31 else 0, 0) for k in range(32)] + [(1, 0), (0, 0)]
    while len(pairs) % 8:
        pairs.append((0, 0))
    return pairs, first


# ---- transport on the demo board ----
class BitBangSpi:
    """SPI mode 0 controller on three output pins and one input pin.

    sck, csn, mosi: objects with .value(v); miso: object with .value() -> 0/1 (machine.Pin works).
    PEMU samples its inputs through a synchroniser, so SCK must stay below clk / 8: at 50 MHz,
    bit-banged MicroPython (well under 1 MHz) is always slow enough.
    """

    def __init__(self, sck, csn, mosi, miso):
        self.sck, self.csn, self.mosi, self.miso = sck, csn, mosi, miso
        csn.value(1)
        sck.value(0)
        mosi.value(0)

    def __call__(self, data):
        sck, mosi, miso = self.sck, self.mosi, self.miso
        self.csn.value(0)
        out = []
        for byte in data:
            rx = 0
            for k in range(7, -1, -1):
                mosi.value((byte >> k) & 1)
                rx = (rx << 1) | miso.value()      # MISO is valid before the rising edge
                sck.value(1)
                sck.value(0)
            out.append(rx)
        self.csn.value(1)
        return out


def demo_board(project="tt_um_pemu_protocol_emulator", f_clk=F_CLK):
    """Select PEMU on the demo board, clock it and return a Pemu on its host pins.

    Assumption, to be checked on the board: the Tiny Tapeout MicroPython SDK (ttboard) gives
    DemoBoard.get(), tt.shuttle.<project>.enable(), tt.clock_project_PWM(hz), tt.reset_project(bool),
    and the project pins as tt.pins.ui_in0.. / tt.pins.uo_out0 (machine.Pin-like). Only this function
    depends on the SDK.
    """
    from ttboard.demoboard import DemoBoard
    from ttboard.mode import RPMode
    tt = DemoBoard.get()
    tt.mode = RPMode.ASIC_RP_CONTROL        # the RP2350 drives ui_in
    getattr(tt.shuttle, project).enable()
    tt.clock_project_PWM(f_clk)
    tt.reset_project(True)
    tt.reset_project(False)
    p = tt.pins
    return Pemu(BitBangSpi(p.ui_in0, p.ui_in1, p.ui_in2, p.uo_out0))
