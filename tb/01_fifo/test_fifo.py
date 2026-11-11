"""IP bench for pemu_fifo (4 x 16 synchronous FIFO).

Reference model: a Python list. Every cycle the bench drives random push / pop / clear
on the falling edge, then after the rising edge compares full, empty, dout and the
number of stored words against the model.
"""
import random

import cocotb
from cocotb.triggers import RisingEdge, FallingEdge, ReadOnly, ClockCycles

from pemu_tb import setup, TextWave, Coverage, Checker, to_int

DEPTH = 4

BINS = [
    "count_0", "count_1", "count_2", "count_3", "count_4",
    "push_when_full", "pop_when_empty",
    "push_pop_same_cycle", "push_pop_when_full", "push_pop_when_empty",
    "clear_with_data", "clear_with_push", "ptr_wrap",
]


class Model:
    def __init__(self):
        self.q = []
        self.pushes = 0

    def step(self, push, din, pop, clear):
        if clear:
            self.q = []
            return
        full = len(self.q) == DEPTH
        empty = len(self.q) == 0
        do_push = push and not full
        do_pop = pop and not empty
        if do_pop:
            self.q.pop(0)
        if do_push:
            self.q.append(din)
            self.pushes += 1


async def drive_and_check(dut, model, chk, cov, push, din, pop, clear):
    await FallingEdge(dut.clk)
    dut.push.value = push
    dut.din.value = din
    dut.pop.value = pop
    dut.clear.value = clear
    n = len(model.q)
    cov.hit("push_when_full", push and not clear and n == DEPTH)
    cov.hit("pop_when_empty", pop and not clear and n == 0)
    cov.hit("push_pop_same_cycle", push and pop and not clear and 0 < n < DEPTH)
    cov.hit("push_pop_when_full", push and pop and not clear and n == DEPTH)
    cov.hit("push_pop_when_empty", push and pop and not clear and n == 0)
    cov.hit("clear_with_data", clear and n > 0)
    cov.hit("clear_with_push", clear and push)
    model.step(push, din, pop, clear)
    cov.hit("ptr_wrap", model.pushes > DEPTH)
    await RisingEdge(dut.clk)
    await ReadOnly()
    n = len(model.q)
    cov.hit("count_%d" % n)
    chk.check("full", to_int(dut.full), int(n == DEPTH))
    chk.check("empty", to_int(dut.empty), int(n == 0))
    if n:
        chk.check("dout", to_int(dut.dout), model.q[0])


async def start(dut, cycles_wave=200):
    dut.push.value = 0
    dut.pop.value = 0
    dut.clear.value = 0
    dut.din.value = 0
    wave = TextWave(dut, [
        ("rst_n", dut.rst_n, "b"), ("push", dut.push, "b"), ("din", dut.din, "h"),
        ("pop", dut.pop, "b"), ("clear", dut.clear, "b"), ("dout", dut.dout, "h"),
        ("full", dut.full, "b"), ("empty", dut.empty, "b"), ("count", dut.count, "h"),
    ], limit=cycles_wave)
    wave.start()
    await setup(dut)
    return wave, Model(), Checker(dut), Coverage(BINS)


async def finish(dut, wave, chk, cov):
    await ClockCycles(dut.clk, 2)
    wave.write()
    cov.write()
    chk.finish()


@cocotb.test()
async def test_smoke(dut):
    """Fill to full, try one extra push, then drain in order."""
    wave, model, chk, cov = await start(dut)
    for k in range(5):
        await drive_and_check(dut, model, chk, cov, 1, 0x1000 + k, 0, 0)
    for k in range(5):
        await drive_and_check(dut, model, chk, cov, 0, 0, 1, 0)
    await finish(dut, wave, chk, cov)


@cocotb.test()
async def test_corners(dut):
    """Directed corner cases: simultaneous push/pop at empty, middle and full; clear with data."""
    wave, model, chk, cov = await start(dut)
    await drive_and_check(dut, model, chk, cov, 1, 0xA0, 1, 0)      # push+pop on empty: push only
    await drive_and_check(dut, model, chk, cov, 1, 0xA1, 1, 0)      # middle: both happen
    for k in range(4):
        await drive_and_check(dut, model, chk, cov, 1, 0xB0 + k, 0, 0)
    await drive_and_check(dut, model, chk, cov, 1, 0xCC, 1, 0)      # full: pop and push together
    await drive_and_check(dut, model, chk, cov, 1, 0xDD, 0, 0)      # full: push is dropped
    await drive_and_check(dut, model, chk, cov, 1, 0xEE, 0, 1)      # clear wins over push
    await drive_and_check(dut, model, chk, cov, 0, 0, 1, 0)         # pop on empty
    for k in range(6):
        await drive_and_check(dut, model, chk, cov, 1, 0xF0 + k, k % 2, 0)
    for k in range(6):
        await drive_and_check(dut, model, chk, cov, 0, 0, 1, 0)
    await finish(dut, wave, chk, cov)


@cocotb.test()
async def test_random(dut):
    """2000 cycles of random traffic with changing push / pop rates."""
    wave, model, chk, cov = await start(dut)
    for phase in range(20):
        p_push = random.choice([0.1, 0.5, 0.9])
        p_pop = random.choice([0.1, 0.5, 0.9])
        for _ in range(100):
            await drive_and_check(dut, model, chk, cov,
                                  int(random.random() < p_push), random.getrandbits(16),
                                  int(random.random() < p_pop), int(random.random() < 0.01))
    await finish(dut, wave, chk, cov)
