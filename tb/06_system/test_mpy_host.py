"""The MicroPython host driver (sw/micropython/pemu_mpy.py) against the RTL.

The board code is synchronous; here it runs in a thread (cocotb bridge) and each SPI frame it sends is
carried out on the chip pins by the bench's SPI controller (resume). So the same module, the same
programs.py and the same demo settings are checked against the chip and an independent device model.
"""
import os
import sys

import cocotb
from cocotb.task import bridge, resume

from test_system import start, end, EventWave, TX, TDI, TMS, TCK, TDO
from protocols import UartMonitor, JtagTap

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "sw", "micropython"))
import pemu_mpy as M            # noqa: E402
from programs import PROGRAMS   # noqa: E402


def board(chip):
    """A pemu_mpy.Pemu whose transport is the bench's SPI controller on the real host pins."""
    return M.Pemu(lambda data: resume(chip.spi.xfer)(list(data)))


@cocotb.test()
async def test_mpy_uart_hello(dut):
    """demos/uart_hello.py settings: ID read, load uart_tx, send PEMU at 115200 baud, decoded on uo[1]."""
    chip, bus, chk, cov = await start(dut)
    wave = EventWave([("tx", lambda: bus.line(TX))])
    wave.start()
    p = board(chip)

    @bridge
    def setup_host():
        ident = p.chip_id()
        div, frac = M.clkdiv_frac_for(8 * 115200)
        p.load(0, PROGRAMS["uart_tx"], M.Config(out_right=1, out_base=TX, set_base=TX, set_count=1),
               own=1 << TX, clkdiv=div, clkfrac=frac)
        back = p.read_imem(0, len(PROGRAMS["uart_tx"]["words"]))
        p.start(0b0001)
        return ident, back

    @bridge
    def send():
        p.push(0, b"PEMU\r\n")

    ident, back = await setup_host()
    mon = UartMonitor(bus, TX, 115200)          # TX now idles high: start the receiver
    await send()
    await cocotb.triggers.Timer(int(1e9 / 115200 * 10 * 8), unit="ns")
    chk.check("chip ID through pemu_mpy", hex(ident), hex(M.CHIP_ID))
    chk.check("program memory read back", back, PROGRAMS["uart_tx"]["words"])
    chk.check("UART bytes on uo[1]", bytes(mon.bytes), b"PEMU\r\n")
    chk.check("UART errors", mon.errors, [])
    mon.task.cancel()
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_mpy_jtag_idcode(dut):
    """demos/jtag_idcode.py settings against an IEEE 1149.1 TAP model."""
    chip, bus, chk, cov = await start(dut)
    JtagTap(bus, TCK, TMS, TDI, TDO, idcode=0x1BA0_0477)
    wave = EventWave([("tck", lambda: bus.line(TCK)), ("tdo", lambda: bus.line(TDO))])
    wave.start()

    @bridge
    def host():
        p = board(chip)
        p.load(0, PROGRAMS["jtag"], M.Config(out_base=TDI, side_base=TCK, in_base=TDO, autopull=1, out_right=1,
                                             pull_thresh=0, autopush=1, in_right=1, push_thresh=8),
               own=(1 << TDI) | (1 << TMS) | (1 << TCK), clkdiv=M.clkdiv_for(4 * 1_000_000))
        p.start(0b0001)
        pairs, first = M.jtag_idcode_sequence()
        words = M.jtag_words(pairs)
        p.push(0, words)
        tdo = []
        for w in p.pop(0, len(words)):
            tdo += [(w >> k) & 1 for k in range(8)]
        return sum(b << k for k, b in enumerate(tdo[first:first + 32]))

    chk.check("IDCODE through pemu_mpy", hex(await host()), hex(0x1BA0_0477))
    await end(chip, wave, chk, cov)
