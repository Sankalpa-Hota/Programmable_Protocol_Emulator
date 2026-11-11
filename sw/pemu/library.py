"""Host-side helpers for the example programs in sw/examples.

They turn high-level requests (send these bytes over I2C, run an SPI frame) into the
FIFO words each program expects, and compute clock dividers for a given speed.
"""
import os

from .asm import assemble

EXAMPLES = os.path.join(os.path.dirname(__file__), "..", "examples")


def load_example(name, origin=None):
    with open(os.path.join(EXAMPLES, name + ".pasm")) as f:
        return assemble(f.read(), origin=origin)


def clkdiv_frac_for(f_clk, f_tick):
    """CLKDIV and CLKFRAC (sixteenths) so that the average tick rate is f_tick; returns (clkdiv, clkfrac, actual rate).
    Example: 50 MHz and 8 MHz (1 Mbaud x 8 ticks per bit) gives (5, 4, 8.0 MHz): 6.25 clocks per tick."""
    period16 = max(16, round(16 * f_clk / f_tick))
    div, frac = period16 // 16 - 1, period16 % 16
    return div, frac, f_clk / (period16 / 16)


def clkdiv_for(f_clk, f_tick):
    """CLKDIV value so that ticks come at (about) f_tick; returns (clkdiv, actual tick rate)."""
    div = max(1, round(f_clk / f_tick))
    return div - 1, f_clk / div


# ---- I2C controller (i2c_controller.pasm) ----
def i2c_cmd(prog, routine, payload=0):
    return (prog.labels[routine] << 10) | (payload & 0x3FF)


def i2c_start(prog):
    return i2c_cmd(prog, "start")


def i2c_rstart(prog):
    return i2c_cmd(prog, "rstart")


def i2c_stop(prog):
    return i2c_cmd(prog, "stop")


def i2c_write(prog, byte):
    return i2c_cmd(prog, "write", ((~byte) & 0xFF) << 2)


def i2c_read(prog, ack):
    return i2c_cmd(prog, "read", (1 if ack else 0) << 9)


# ---- JTAG (jtag.pasm) ----
def jtag_words(pairs):
    """Pack (tms, tdi) pairs, 8 per FIFO word: bit 2k = TDI, bit 2k+1 = TMS (first pair in bits 1:0).
    The caller pads to a multiple of 8 with pairs that keep the TAP in a stable state."""
    assert len(pairs) % 8 == 0, "pad the sequence to a multiple of 8 TCK cycles"
    words = []
    for k in range(0, len(pairs), 8):
        w = 0
        for j, (tms, tdi) in enumerate(pairs[k:k + 8]):
            w |= (tdi & 1) << (2 * j) | (tms & 1) << (2 * j + 1)
        words.append(w)
    return words


def jtag_tdo_bits(words, n):
    """Unpack the TDO words pushed by jtag.pasm (8 samples per word, first sample in bit 0)."""
    bits = []
    for w in words:
        bits += [(w >> k) & 1 for k in range(8)]
    return bits[:n]


def jtag_shift_dr_sequence(nbits, tdi_bits=None, from_reset=True):
    """TAP sequence: (optional reset), go to Shift-DR, shift nbits, return to Run-Test/Idle.
    Returns (pairs, index of the first TDO sample that holds DR bit 0)."""
    tdi_bits = tdi_bits or [0] * nbits
    pairs = []
    if from_reset:
        pairs += [(1, 0)] * 5                       # Test-Logic-Reset
    pairs += [(0, 0), (1, 0), (0, 0), (0, 0)]       # RTI, Select-DR, Capture-DR, Shift-DR
    first = len(pairs)                              # TDO now shows DR bit 0, sampled at the next edge
    for k in range(nbits):
        pairs.append((1 if k == nbits - 1 else 0, tdi_bits[k]))   # last bit leaves to Exit1-DR
    pairs += [(1, 0), (0, 0)]                       # Update-DR, Run-Test/Idle
    while len(pairs) % 8:
        pairs.append((0, 0))                        # stay in Run-Test/Idle
    return pairs, first


def jtag_shift_ir_sequence(ir_value, ir_len=4):
    """TAP sequence from Run-Test/Idle: load the IR and return to Run-Test/Idle."""
    pairs = [(1, 0), (1, 0), (0, 0), (0, 0)]        # Select-DR, Select-IR, Capture-IR, Shift-IR
    for k in range(ir_len):
        pairs.append((1 if k == ir_len - 1 else 0, (ir_value >> k) & 1))
    pairs += [(1, 0), (0, 0)]                       # Update-IR, Run-Test/Idle
    while len(pairs) % 8:
        pairs.append((0, 0))
    return pairs
