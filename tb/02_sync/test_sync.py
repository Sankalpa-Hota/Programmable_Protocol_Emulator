"""IP bench for pemu_sync.

The output must equal the input delayed by exactly 2 clocks, bit for bit, and be 0 in reset.
The input is changed at random points inside the clock period (not only at the falling edge),
the way a real asynchronous pin behaves.
"""
import random

import cocotb
from cocotb.triggers import RisingEdge, ReadOnly, Timer, ClockCycles

from pemu_tb import setup, TextWave, Coverage, Checker, to_int

BINS = ["reset_zero", "bit_rise", "bit_fall", "all_bits_toggle", "single_cycle_pulse", "async_change"]


async def check_pipeline(dut, chk, cov, cycles):
    hist = []
    for _ in range(cycles):
        await RisingEdge(dut.clk)
        sampled = to_int(dut.d)          # value the first flop captures at this edge
        await ReadOnly()
        hist.append(sampled)
        if len(hist) >= 3:
            chk.check("q", to_int(dut.q), hist[-2])


@cocotb.test()
async def test_latency(dut):
    """Directed: single bits, all bits, and one-cycle pulses travel with exactly 2 cycles of delay."""
    dut.d.value = 0xFFFF
    wave = TextWave(dut, [("rst_n", dut.rst_n, "b"), ("d", dut.d, "h"), ("meta", dut.meta, "h"), ("q", dut.q, "h")])
    wave.start()
    cov = Coverage(BINS)
    chk = Checker(dut)
    cocotb.start_soon(setup(dut))
    await Timer(25, unit="ns")
    await ReadOnly()
    cov.hit("reset_zero", to_int(dut.q) == 0)
    chk.check("q in reset", to_int(dut.q), 0)
    await RisingEdge(dut.rst_n)
    checker = cocotb.start_soon(check_pipeline(dut, chk, cov, 60))
    for v in [0x0001, 0x0000, 0x8000, 0x0000, 0xFFFF, 0x0000, 0x5555, 0xAAAA]:
        await RisingEdge(dut.clk)
        await Timer(3, unit="ns")
        dut.d.value = v
        cov.hit("bit_rise", v != 0)
        cov.hit("bit_fall", v == 0)
        cov.hit("all_bits_toggle", v == 0xAAAA)
        await ClockCycles(dut.clk, 4)
    await RisingEdge(dut.clk)
    await Timer(3, unit="ns")
    dut.d.value = 0x0100
    await RisingEdge(dut.clk)
    await Timer(3, unit="ns")
    dut.d.value = 0x0000
    cov.hit("single_cycle_pulse")
    await checker
    wave.write()
    cov.write()
    chk.finish()


@cocotb.test()
async def test_random(dut):
    """Random values changing at random times within the clock period."""
    dut.d.value = 0
    wave = TextWave(dut, [("rst_n", dut.rst_n, "b"), ("d", dut.d, "h"), ("meta", dut.meta, "h"), ("q", dut.q, "h")])
    wave.start()
    cov = Coverage(BINS)
    chk = Checker(dut)
    await setup(dut)
    checker = cocotb.start_soon(check_pipeline(dut, chk, cov, 1000))
    for _ in range(900):
        await RisingEdge(dut.clk)
        await Timer(random.choice([1, 2, 4, 6, 8, 9]), unit="ns")
        dut.d.value = random.getrandbits(16)
        cov.hit("async_change")
    await checker
    wave.write()
    cov.write()
    chk.finish()
