"""System bench: real protocol programs (sw/examples) on the whole chip at 50 MHz,
checked by independent protocol device models (tb/common/protocols.py).

The host side is the SPI host port, exactly as the demo board's microcontroller would use it.
"""
import cocotb
from cocotb.triggers import Timer, ClockCycles

from pemu_tb import setup, EventWave, Coverage, Checker, to_int
from chip import Chip, REG_IRQ
from protocols import PinBus, UartMonitor, uart_send, SpiPeripheral, I2cEeprom
from pemu.iss import Config
from pemu.library import load_example, clkdiv_for, i2c_start, i2c_rstart, i2c_stop, i2c_write, i2c_read

F_CLK = 50_000_000
PERIOD_NS = 20

BINS = ["uart_tx_115200", "uart_tx_1M", "uart_rx_115200", "uart_rx_1M", "uart_rx_framing_error",
        "uart_concurrent", "spi_mode0", "spi_mode1", "spi_mode2", "spi_mode3",
        "i2c_100k", "i2c_400k", "i2c_stretch", "i2c_nack_addr", "i2c_repeated_start"]

# engine pin assignment used by the system tests
TX, RX = 9, 11              # uo[1], ui[3]
SCK, MOSI, MISO, CS = 0, 1, 2, 3
SDA, SCL = 4, 5


async def end(chip, wave, chk, cov):
    chk.check("HOST_ERR (no FIFO overflow or underflow by the host)", await chip.host_err(), 0)
    finish(wave, chk, cov)


async def start(dut, open_drain=0):
    chip = Chip(dut)
    bus = PinBus(dut, chip, open_drain=open_drain)
    await setup(dut, period_ns=PERIOD_NS)
    await ClockCycles(dut.clk, 4)
    return chip, bus, Checker(dut), Coverage(BINS)


def finish(wave, chk, cov):
    wave.write()
    cov.write()
    chk.finish()


async def load_uart_tx(chip, eng, baud, origin=0):
    prog = load_example("uart_tx", origin=origin)
    div, _ = clkdiv_for(F_CLK, 8 * baud)
    await chip.load(eng, prog, Config(out_right=1, out_base=TX, set_base=TX, set_count=1), own=1 << TX, clkdiv=div)
    return prog


async def load_uart_rx(chip, eng, baud, origin=0):
    prog = load_example("uart_rx", origin=origin)
    div, _ = clkdiv_for(F_CLK, 8 * baud)
    await chip.load(eng, prog, Config(in_right=1, in_base=RX, jmp_pin=RX), own=0, clkdiv=div)
    return prog


@cocotb.test()
async def test_uart_tx(dut):
    """UART TX at 115200 and 1 Mbaud, decoded by an independent UART receiver model."""
    chip, bus, chk, cov = await start(dut)
    wave = EventWave([("tx", lambda: bus.line(TX))])
    wave.start()
    for baud, bin_ in ((115200, "uart_tx_115200"), (1_000_000, "uart_tx_1M")):
        mon = UartMonitor(bus, TX, baud)
        await load_uart_tx(chip, 0, baud)
        await chip.start(0b0001)
        data = [0x00, 0xFF, 0x55, 0xA3, 0x7E, 0x81]
        await chip.push_flow(0, data)
        await Timer(int(1e9 / baud * 10 * (len(data) + 2)), unit="ns")
        chk.check("UART TX %d bytes" % baud, mon.bytes, data)
        chk.check("UART TX %d errors" % baud, mon.errors, [])
        cov.hit(bin_, mon.bytes == data)
        mon.task.cancel()
        await chip.stop(0b0001)
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_uart_rx(dut):
    """UART RX at 115200 and 1 Mbaud from a UART transmitter model, plus a framing error."""
    chip, bus, chk, cov = await start(dut)
    bus.drive(RX, 1)
    e1 = dut.eng[1].u_eng
    wave = EventWave([("rx", lambda: bus.line(RX)), ("en", lambda: to_int(dut.en)), ("pc1", lambda: to_int(e1.pc)),
                      ("isr1", lambda: to_int(e1.isr)), ("rxc1", lambda: to_int(e1.u_rxf.count)),
                      ("clkdiv1", lambda: to_int(dut.r_clkdiv[1]))])
    wave.start()
    for baud, bin_ in ((115200, "uart_rx_115200"), (1_000_000, "uart_rx_1M")):
        await load_uart_rx(chip, 1, baud)
        await chip.start(0b0010)
        data = [0x31, 0xC4, 0x00, 0xFF]
        await uart_send(bus, RX, data, baud)
        got = await chip.pop_wait(1, len(data))
        chk.check("UART RX %d" % baud, got, data)
        cov.hit(bin_, got == data)
    # framing error: stop bit low -> IRQ flag 0, byte dropped, receiver recovers
    await uart_send(bus, RX, [0x5A], 1_000_000, stop_level=0)
    await Timer(3000, unit="ns")
    irq = await chip.rd(REG_IRQ)
    chk.check("framing error flag", irq & 1, 1)
    await chip.wr(REG_IRQ, 0x0001)
    await uart_send(bus, RX, [0x77], 1_000_000)
    got = await chip.pop_wait(1, 1)
    chk.check("byte after framing error", got, [0x77])
    cov.hit("uart_rx_framing_error", (irq & 1) and got == [0x77])
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_uart_concurrent_loopback(dut):
    """Engine 0 transmits and engine 1 receives at the same time, with TX wired to RX outside the chip."""
    chip, bus, chk, cov = await start(dut)
    baud = 1_000_000
    bus.drive(RX, 1)
    wave = EventWave([("tx", lambda: bus.line(TX)), ("rx", lambda: bus.line(RX))])
    wave.start()

    async def wire():
        while True:
            bus.drive(RX, bus.line(TX))
            await Timer(20, unit="ns")

    w = cocotb.start_soon(wire())
    await load_uart_tx(chip, 0, baud, origin=0)
    await load_uart_rx(chip, 1, baud, origin=8)
    await chip.start(0b0011)
    data = [0x10, 0x20, 0x30, 0xFE]
    await chip.push_flow(0, data)
    got = await chip.pop_wait(1, len(data))
    chk.check("looped bytes", got, data)
    cov.hit("uart_concurrent", got == data)
    w.cancel()
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_spi_modes(dut):
    """SPI controller in modes 0-3 at 2.5 MHz SCK against a SPI peripheral model."""
    chip, bus, chk, cov = await start(dut)
    wave = EventWave([("cs", lambda: bus.line(CS)), ("sck", lambda: bus.line(SCK)),
                      ("mosi", lambda: bus.line(MOSI)), ("miso", lambda: bus.line(MISO))])
    wave.start()
    for mode in range(4):
        prog = load_example("spi_controller_mode%d" % mode, origin=16)
        div, _ = clkdiv_for(F_CLK, 4 * 2_500_000)          # 4 ticks per SCK period
        dev = SpiPeripheral(bus, SCK, MOSI, MISO, CS, mode=mode, responses=[0x3C, 0xA5, 0x96])
        await chip.load(2, prog, Config(side_base=SCK, out_base=MOSI, in_base=MISO, set_base=CS, set_count=1,
                                        out_right=0, pull_thresh=8, in_right=0),
                        own=(1 << SCK) | (1 << MOSI) | (1 << CS), clkdiv=div)
        await chip.start(0b0100)
        frame = [0x9F, 0x00, 0x5A]
        await chip.push_flow(2, [len(frame) - 1] + frame)
        await Timer(20_000, unit="ns")
        got = await chip.pop(2, len(frame))
        chk.check("mode %d MOSI bytes at the device" % mode, dev.frames[-1] if dev.frames else None, frame)
        chk.check("mode %d MISO bytes at the host" % mode, got, [0x3C, 0xA5, 0x96])
        chk.check("mode %d device errors" % mode, dev.errors, [])
        cov.hit("spi_mode%d" % mode, got == [0x3C, 0xA5, 0x96])
        await chip.stop(0b0100)
        dev.stop()
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_i2c_eeprom(dut):
    """I2C controller at 100 kHz and 400 kHz writing and reading an EEPROM model, with clock
    stretching, a repeated START, and a NACK on a wrong address."""
    chip, bus, chk, cov = await start(dut, open_drain=(1 << SDA) | (1 << SCL))
    wave = EventWave([("scl", lambda: bus.line(SCL)), ("sda", lambda: bus.line(SDA))])
    wave.start()
    prog = load_example("i2c_controller", origin=0)
    for f_scl, stretch, bin_ in ((100_000, 0, "i2c_100k"), (400_000, 3000, "i2c_400k")):
        dev = I2cEeprom(bus, SDA, SCL, addr=0x50, stretch_ns=stretch)
        div, _ = clkdiv_for(F_CLK, 8 * f_scl)
        await chip.load(0, prog, Config(out_base=SDA, set_base=SDA, set_count=1, in_base=SDA,
                                        side_base=SCL, side_dir=1, out_right=0, in_right=0),
                        own=(1 << SDA) | (1 << SCL), clkdiv=div)
        await chip.start(0b0001)
        # write 3 bytes at pointer 0x10
        await chip.push_flow(0, [i2c_start(prog), i2c_write(prog, 0x50 << 1), i2c_write(prog, 0x10)])
        await chip.push_flow(0, [i2c_write(prog, 0xDE), i2c_write(prog, 0xAD), i2c_write(prog, 0x42), i2c_stop(prog)])
        acks = await chip.pop_wait(0, 5)
        chk.check("%d Hz write ACKs" % f_scl, acks, [0, 0, 0, 0, 0])
        chk.check("%d Hz EEPROM contents" % f_scl, dev.mem[0x10:0x13], [0xDE, 0xAD, 0x42])
        # random read: set pointer, repeated START, read 3 bytes (ACK, ACK, NACK)
        await chip.push_flow(0, [i2c_start(prog), i2c_write(prog, 0x50 << 1), i2c_write(prog, 0x10), i2c_rstart(prog)])
        await chip.push_flow(0, [i2c_write(prog, (0x50 << 1) | 1), i2c_read(prog, True), i2c_read(prog, True)])
        await chip.push_flow(0, [i2c_read(prog, False), i2c_stop(prog)])
        got = await chip.pop_wait(0, 6)
        chk.check("%d Hz read" % f_scl, got, [0, 0, 0, 0xDE, 0xAD, 0x42])
        cov.hit(bin_, got == [0, 0, 0, 0xDE, 0xAD, 0x42])
        cov.hit("i2c_repeated_start", "S" in dev.log)
        cov.hit("i2c_stretch", stretch > 0 and got[3:] == [0xDE, 0xAD, 0x42])
        if f_scl == 100_000:
            # wrong address: the target does not ACK
            await chip.push_flow(0, [i2c_start(prog), i2c_write(prog, 0x23 << 1), i2c_stop(prog)])
            nack = await chip.pop_wait(0, 1)
            chk.check("NACK on wrong address", nack, [1])
            cov.hit("i2c_nack_addr", nack == [1])
        await chip.stop(0b0001)
        dev.stop()
    await end(chip, wave, chk, cov)


async def wait_words(chip, eng, n, f_scl):
    """Wait long enough for n bytes of I2C traffic (9 clocks each plus START/STOP)."""
    await Timer(int(1e9 / f_scl * (9 * n + 6)), unit="ns")
