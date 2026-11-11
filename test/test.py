# SPDX-FileCopyrightText: © 2026 The PEMU team
# SPDX-License-Identifier: Apache-2.0
"""Tiny Tapeout test for PEMU, run on the RTL and on the gate-level netlist (make GATES=yes).

It uses only the chip pins: the host SPI port loads a program, and the result is read back
from the pins and the FIFOs. The full verification suite is in ../tb (see docs/03_verification.md).
"""
import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "sw"))
sys.path.insert(0, os.path.join(HERE, "..", "tb", "common"))

from chip import Chip, REG_ID, REG_STATUS          # noqa: E402
from pemu.iss import Config                        # noqa: E402
from pemu.library import load_example, clkdiv_for  # noqa: E402


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())     # 50 MHz
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)


@cocotb.test()
async def test_id_and_program_memory(dut):
    """Host port works: ID register, and a program memory write / read-back on every engine."""
    await reset(dut)
    chip = Chip(dut)
    assert await chip.rd(REG_ID) == 0x5045
    words = [(0x1357 * (k + 1)) & 0xFFFF for k in range(256)]
    await chip.spi.write_imem(0, words)
    assert await chip.spi.read_imem(0, 256) == words
    assert (await chip.rd(REG_STATUS) >> 12) & 1 == 0


@cocotb.test()
async def test_uart_tx_out_of_a_pin(dut):
    """A UART transmitter program sends "PEMU" at 1 Mbaud on uo[1]; the bytes are decoded from the pin."""
    await reset(dut)
    chip = Chip(dut)
    prog = load_example("uart_tx")
    div, _ = clkdiv_for(50_000_000, 8 * 1_000_000)
    await chip.load(0, prog, Config(out_right=1, out_base=9, set_base=9, set_count=1), own=1 << 9, clkdiv=div)
    await chip.start(0b0001)
    trace = []

    async def record():
        while True:
            await RisingEdge(dut.clk)
            trace.append((int(dut.uo_out.value) >> 1) & 1)

    rec = cocotb.start_soon(record())
    data = list(b"PEMU")
    await chip.push(0, data)
    await ClockCycles(dut.clk, 50 * 10 * (len(data) + 1))
    rec.cancel()
    bit = 50                                    # clocks per bit at 1 Mbaud
    got, i = [], 0
    while i < len(trace) - 10 * bit:
        if trace[i] == 1 and trace[i + 1] == 0:
            v = 0
            for k in range(8):
                v |= trace[i + 1 + bit * (k + 1) + bit // 2] << k
            got.append(v)
            i += 10 * bit - bit // 2
        i += 1
    assert got == data, "decoded %r" % got
