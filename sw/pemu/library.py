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
