"""System bench: real protocol programs (sw/examples) on the whole chip at 50 MHz,
checked by independent protocol device models (tb/common/protocols.py).

The host side is the SPI host port, exactly as the demo board's microcontroller would use it.
"""
import cocotb
from cocotb.triggers import Timer, ClockCycles

from pemu_tb import setup, EventWave, Coverage, Checker, to_int
from chip import Chip, REG_IRQ, REG_STATUS
from protocols import (eth10_send, Eth10Monitor, UsbLsMonitor, usb_crc16, usb_ls_send, PinBus, UartMonitor, uart_send, SpiPeripheral, I2cEeprom, SpiControllerModel,
                       ps2_device_send, Ws2812Monitor, JtagTap)
from pemu.iss import Config
from pemu.library import (load_example, clkdiv_for, clkdiv_frac_for, i2c_start, i2c_rstart, i2c_stop, i2c_write, i2c_read,
                          jtag_words, jtag_tdo_bits, jtag_shift_dr_sequence, jtag_shift_ir_sequence)

F_CLK = 50_000_000
PERIOD_NS = 20

BINS = ["usb_ls_tx_data0", "usb_ls_tx_data1_stuffing", "usb_ls_tx_eop", "usb_ls_rx_even", "usb_ls_rx_odd_stuffing",
        "usb_ls_rx_handshake", "usb_ls_rx_bad_crc", "usb_ls_rx_rate_fast", "usb_ls_rx_rate_slow",
        "eth10_frame", "eth10_tp_idl", "eth10_link_pulse", "eth10_link_interval", "eth10_buf_min_frame",
        "eth10_buf_max_frame", "eth10_rx_min_frame", "eth10_rx_odd_frame", "eth10_rx_max_frame", "eth10_rx_rate_fast",
        "eth10_rx_rate_slow", "eth10_loopback", "uart_tx_115200", "uart_tx_1M", "uart_rx_115200", "uart_rx_1M", "uart_rx_framing_error",
        "uart_concurrent", "spi_mode0", "spi_mode1", "spi_mode2", "spi_mode3",
        "i2c_100k", "i2c_400k", "i2c_stretch", "i2c_nack_addr", "i2c_repeated_start",
        "spi_target", "spi_target_filler", "spi_target_rearm", "spi_target_abort", "i2c_stop_after_nack", "uart_autobaud", "ps2_rx", "ps2_bad_parity_seen", "ws2812",
        "jtag_idcode", "jtag_bypass"]

# engine pin assignment used by the system tests
TX, RX = 9, 11              # uo[1], ui[3]
SCK, MOSI, MISO, CS = 0, 1, 2, 3
SDA, SCL = 4, 5
T_MOSI, T_SCK, T_CS, T_MISO = 11, 12, 13, 10   # SPI target: inputs on ui[3..5], MISO on uo[2]
PS2_DATA, PS2_CLK = 11, 12
LED = 15                                        # uo[7]
TDI, TMS, TCK, TDO = 0, 1, 2, 3


async def end(chip, wave, chk, cov):
    chk.check("HOST_ERR (no FIFO overflow or underflow by the host)", await chip.host_err(), 0)
    finish(wave, chk, cov)


_ACT = []


async def start(dut, open_drain=0, period_ns=PERIOD_NS):
    import inspect
    from activity import maybe_start
    mon = maybe_start(dut, inspect.stack()[1].function)     # power-model activity (PEMU_ACTIVITY)
    if mon:
        _ACT.append(mon)
    chip = Chip(dut)
    bus = PinBus(dut, chip, open_drain=open_drain)
    await setup(dut, period_ns=period_ns)
    await ClockCycles(dut.clk, 4)
    return chip, bus, Checker(dut), Coverage(BINS)


def finish(wave, chk, cov):
    while _ACT:
        _ACT.pop().write()
    wave.write()
    cov.write()
    chk.finish()


async def load_uart_tx(chip, eng, baud, origin=0):
    prog = load_example("uart_tx", origin=origin)
    div, frac, _ = clkdiv_frac_for(F_CLK, 8 * baud)      # fractional divider: exact average baud rate
    await chip.load(eng, prog, Config(out_right=1, out_base=TX, set_base=TX, set_count=1), own=1 << TX,
                    clkdiv=div, clkfrac=frac)
    return prog


async def load_uart_rx(chip, eng, baud, origin=0):
    prog = load_example("uart_rx", origin=origin)
    div, frac, _ = clkdiv_frac_for(F_CLK, 8 * baud)
    await chip.load(eng, prog, Config(in_right=1, in_base=RX, jmp_pin=RX), own=0, clkdiv=div, clkfrac=frac)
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
    e1 = dut.eng[1].u_slice.u_eng
    wave = EventWave([("rx", lambda: bus.line(RX)), ("en", lambda: to_int(dut.en)), ("pc1", lambda: to_int(e1.pc)),
                      ("isr1", lambda: to_int(e1.isr)), ("rxc1", lambda: to_int(e1.u_rxf.count)),
                      ("clkdiv1", lambda: to_int(dut.eng[1].u_slice.r_clkdiv))])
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
            await Timer(int(1e9 / f_scl * 4), unit="ns")          # let the STOP finish
            chk.check("bus released (STOP) after the NACK", (bus.line(SDA), bus.line(SCL)), (1, 1))
            chk.check("target saw STOP after the NACK", dev.log[-1] if dev.log else None, "P")
            cov.hit("i2c_stop_after_nack", dev.log and dev.log[-1] == "P")
        await chip.stop(0b0001)
        dev.stop()
    await end(chip, wave, chk, cov)


async def wait_words(chip, eng, n, f_scl):
    """Wait long enough for n bytes of I2C traffic (9 clocks each plus START/STOP)."""
    await Timer(int(1e9 / f_scl * (9 * n + 6)), unit="ns")


@cocotb.test()
async def test_spi_target(dut):
    """The chip as an SPI device: an outside controller sends frames; the host pre-loads the replies,
    and the device answers 0xFF when the host has nothing ready."""
    chip, bus, chk, cov = await start(dut)
    ctl = SpiControllerModel(bus, T_SCK, T_MOSI, T_MISO, T_CS, half_ns=500)        # 1 MHz SCK
    wave = EventWave([("cs", lambda: bus.line(T_CS)), ("sck", lambda: bus.line(T_SCK)),
                      ("mosi", lambda: bus.line(T_MOSI)), ("miso", lambda: bus.line(T_MISO))])
    wave.start()
    prog = load_example("spi_target_mode0")
    await chip.load(0, prog, Config(in_base=T_MOSI, out_base=T_MISO, out_count=1, out_right=0, pull_thresh=8, in_right=0,
                                    ev_en=1, ev_pol=1, ev_pin=T_CS, ev_pc=prog.labels["start"]),
                    own=1 << T_MISO)
    await chip.start(0b0001)
    await chip.push_flow(0, [0xC3, 0x5A, 0x01])
    got = await ctl.frame([0x9F, 0x10, 0x20, 0x30])
    chk.check("MISO from the device", got, [0xC3, 0x5A, 0x01, 0xFF])
    rx = await chip.pop_wait(0, 4)
    chk.check("MOSI bytes seen by the device", rx, [0x9F, 0x10, 0x20, 0x30])
    cov.hit("spi_target", rx == [0x9F, 0x10, 0x20, 0x30] and got[:3] == [0xC3, 0x5A, 0x01])
    cov.hit("spi_target_filler", got[3:] == [0xFF])
    await chip.push_flow(0, [0x77])
    got = await ctl.frame([0xAB])                                                 # second frame
    chk.check("second frame MISO", got, [0x77])
    chk.check("second frame MOSI", await chip.pop_wait(0, 1), [0xAB])
    # third whole frame: proves the one-shot CS event is re-armed by the program after every frame
    await chip.push_flow(0, [0x5A])
    got = await ctl.frame([0x99])
    chk.check("third frame MISO (event re-armed)", got, [0x5A])
    chk.check("third frame MOSI", await chip.pop_wait(0, 1), [0x99])
    cov.hit("spi_target_rearm", got == [0x5A])
    # fourth frame cut off in the middle of its second byte, then a fifth frame: the half-sent
    # reply byte is dropped and the next reply starts clean
    await chip.push_flow(0, [0x11, 0x22])
    part = await ctl.frame_partial([0xC0, 0xDE], bits=12)
    chk.check("aborted frame first reply byte", part[:1], [0x11])
    chk.check("aborted frame: only whole MOSI bytes delivered", await chip.pop_wait(0, 1), [0xC0])
    await chip.push_flow(0, [0x5A])
    got = await ctl.frame([0x99])
    chk.check("frame after an aborted frame starts clean", got, [0x5A])
    chk.check("frame after an aborted frame MOSI", await chip.pop_wait(0, 1), [0x99])
    cov.hit("spi_target_abort", got == [0x5A])
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_uart_autobaud(dut):
    """Measure an unknown baud rate (76800) from a 0x55 sync byte with the cycle timer, then receive
    at the measured rate with uart_rx."""
    chip, bus, chk, cov = await start(dut)
    bus.drive(RX, 1)
    wave = EventWave([("rx", lambda: bus.line(RX))])
    wave.start()
    baud = 76800
    true_clocks = F_CLK / baud                      # 651.04 clocks per bit
    await chip.load(1, load_example("uart_autobaud"), Config(in_base=RX), own=0)
    await chip.start(0b0010)
    await uart_send(bus, RX, [0x55], baud)
    measured = (await chip.pop_wait(1, 1))[0]
    chk.check("measured bit time within 1 clock", abs(measured - true_clocks) <= 1.5, True)
    div = round(measured / 8) - 1
    await chip.load(1, load_example("uart_rx"), Config(in_right=1, in_base=RX, jmp_pin=RX), own=0, clkdiv=div)
    await chip.start(0b0010)
    data = [0x12, 0xEF, 0x80]
    await uart_send(bus, RX, data, baud)
    got = await chip.pop_wait(1, len(data))
    chk.check("bytes at the measured baud", got, data)
    cov.hit("uart_autobaud", got == data)
    dut._log.info("auto-baud: measured %d clocks per bit (true %.2f), CLKDIV %d" % (measured, true_clocks, div))
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_ps2_rx(dut):
    """PS/2 keyboard frames (device-clocked at 16.7 kHz); the host checks start, parity and stop."""
    chip, bus, chk, cov = await start(dut)
    bus.drive(PS2_DATA, 1)
    bus.drive(PS2_CLK, 1)
    wave = EventWave([("clk", lambda: bus.line(PS2_CLK)), ("data", lambda: bus.line(PS2_DATA))])
    wave.start()
    await chip.load(2, load_example("ps2_rx"), Config(in_base=PS2_DATA, in_right=1), own=0)
    await chip.start(0b0100)
    keys = [0x1C, 0xF0, 0x1C]                       # 'A' make, break prefix, 'A' break
    for k in keys:
        await ps2_device_send(bus, PS2_DATA, PS2_CLK, k)
    await ps2_device_send(bus, PS2_DATA, PS2_CLK, 0x5A, bad_parity=True)
    frames = await chip.pop_wait(2, 4)
    decoded, ok = [], []
    for f in frames:
        data = (f >> 1) & 0xFF
        parity_ok = (bin(f & 0x3FE).count("1") & 1) == 1           # data + parity bits: odd
        decoded.append(data)
        ok.append(((f & 1) == 0) and ((f >> 10) & 1) == 1 and parity_ok)
    chk.check("PS/2 data", decoded, keys + [0x5A])
    chk.check("frame checks (last has bad parity)", ok, [True, True, True, False])
    cov.hit("ps2_rx", decoded[:3] == keys)
    cov.hit("ps2_bad_parity_seen", ok[3] is False)
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_ws2812(dut):
    """Two frames of three LEDs (G R B bytes) checked against the WS2812 timing limits."""
    chip, bus, chk, cov = await start(dut)
    mon = Ws2812Monitor(bus, LED)
    wave = EventWave([("din", lambda: bus.line(LED))])
    wave.start()
    div, _ = clkdiv_for(F_CLK, 1 / 120e-9)          # 120 ns tick
    await chip.load(3, load_example("ws2812"), Config(side_base=LED, autopull=1, out_right=0, pull_thresh=8),
                    own=1 << LED, clkdiv=div)
    await chip.start(0b1000)
    frame1 = [0xFF, 0x00, 0x80, 0x01, 0x55, 0xAA, 0x0F, 0xF0, 0x3C]
    await chip.push_flow(3, frame1)
    await Timer(80_000, unit="ns")                  # > 50 us low: LEDs latch
    frame2 = [0x12, 0x34, 0x56]
    await chip.push_flow(3, frame2)
    await Timer(60_000, unit="ns")
    frames = [f for f in mon.frames if f]
    chk.check("LED frames", frames[:2], [frame1, frame2])
    chk.check("timing errors", mon.errors, [])
    cov.hit("ws2812", frames[:2] == [frame1, frame2] and not mon.errors)
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_jtag(dut):
    """JTAG: read the IDCODE of an IEEE 1149.1 TAP model, then select BYPASS and check the one-bit delay."""
    chip, bus, chk, cov = await start(dut)
    tap = JtagTap(bus, TCK, TMS, TDI, TDO, idcode=0x1BA0_0477)
    wave = EventWave([("tck", lambda: bus.line(TCK)), ("tms", lambda: bus.line(TMS)),
                      ("tdi", lambda: bus.line(TDI)), ("tdo", lambda: bus.line(TDO))])
    wave.start()
    div, _ = clkdiv_for(F_CLK, 4 * 1_000_000)       # 4 ticks per TCK: 1 MHz
    await chip.load(0, load_example("jtag"), Config(out_base=TDI, side_base=TCK, in_base=TDO, autopull=1,
                                                    out_right=1, pull_thresh=0, autopush=1, in_right=1,
                                                    push_thresh=8), own=(1 << TDI) | (1 << TMS) | (1 << TCK), clkdiv=div)
    await chip.start(0b0001)
    pairs, first = jtag_shift_dr_sequence(32)
    words = jtag_words(pairs)
    await chip.push_flow(0, words)
    tdo = jtag_tdo_bits(await chip.pop_wait(0, len(words)), len(pairs))
    idcode = sum(b << k for k, b in enumerate(tdo[first:first + 32]))
    chk.check("IDCODE", hex(idcode), hex(0x1BA0_0477))
    cov.hit("jtag_idcode", idcode == 0x1BA0_0477)
    # BYPASS: load IR = 1111, then shift a pattern through the 1-bit bypass register
    pattern = [1, 0, 1, 1, 0, 0, 1, 0]
    pairs = jtag_shift_ir_sequence(0b1111)
    p2, first2 = jtag_shift_dr_sequence(len(pattern) + 1, pattern + [0], from_reset=False)
    words = jtag_words(pairs + p2)
    await chip.push_flow(0, words)
    tdo = jtag_tdo_bits(await chip.pop_wait(0, len(words)), len(pairs) + len(p2))
    shifted = tdo[len(pairs) + first2: len(pairs) + first2 + len(pattern) + 1]
    chk.check("BYPASS: TDO is TDI delayed by one clock", shifted, [0] + pattern)
    cov.hit("jtag_bypass", shifted == [0] + pattern)
    await end(chip, wave, chk, cov)


USB_DP, USB_DM = 4, 5       # uio[4] = D+, uio[5] = D-


@cocotb.test()
async def test_usb_ls_tx(dut):
    """Low-speed USB (1.5 Mbit/s) packets from engine 0: NRZI, bit stuffing, SYNC, PID, CRC16 computed
    on the chip, end of packet. Decoded by an independent USB receiver model (UsbLsMonitor)."""
    chip, bus, chk, cov = await start(dut)
    e = dut.eng[0].u_slice.u_eng
    wave = EventWave([("d+", lambda: bus.line(USB_DP)), ("d-", lambda: bus.line(USB_DM)),
                      ("coder_owns_pins", lambda: to_int(e.coder_own))])
    wave.start()
    mon = UsbLsMonitor(bus, USB_DP, USB_DM)
    prog = load_example("usb_ls_tx")
    div, frac, _ = clkdiv_frac_for(F_CLK, 1.5e6)        # one bit per tick
    await chip.load(0, prog, Config(out_right=1, autopull=1, out_base=USB_DP, set_base=USB_DP, set_count=2,
                                    tx_mode=2, tx_diff=1, stuff_n=6, stuff_any=0, crc_on_out=1, poly=0xA001),
                    own=(1 << USB_DP) | (1 << USB_DM), clkdiv=div, clkfrac=frac)
    await chip.start(0b0001)
    packets = [(0xC3, [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]),     # DATA0
               (0x4B, [0xFF, 0xFF, 0x7E, 0x3F, 0x00, 0xFF])]                  # DATA1: forces bit stuffing
    for pid, data in packets:
        padded = data + [0] * (len(data) % 2)
        words = [len(data) - 1, (pid << 8) | 0x80] + [padded[i] | (padded[i + 1] << 8) for i in range(0, len(padded), 2)]
        await chip.push_flow(0, words)
        bits = 8 * (len(data) + 4) * 7 // 6 + 6                               # SYNC, PID, data, CRC, stuffing, EOP
        await Timer(int(1e9 / 1.5e6 * bits) + 20_000, unit="ns")
    chk.check("USB packets decoded", mon.packets, packets)
    chk.check("USB receiver errors", mon.errors, [])
    cov.hit("usb_ls_tx_data0", any(p == packets[0] for p in mon.packets))
    cov.hit("usb_ls_tx_data1_stuffing", any(p == packets[1] for p in mon.packets))
    cov.hit("usb_ls_tx_eop", len(mon.packets) == 2 and not mon.errors)
    mon.task.cancel()
    await chip.stop(0b0001)
    await end(chip, wave, chk, cov)


async def usb_rx_collect(chip, eng, timeout_polls=2000):
    """Host side of usb_ls_rx: pop words while they arrive, until IRQ flag 0 (packet complete) is set
    and the RX FIFO is empty; then clear the flag."""
    words = []
    done = False
    for _ in range(timeout_polls):
        if (await chip.rd(REG_STATUS) >> (4 + eng)) & 1:
            words += await chip.pop(eng, 1)
        elif done:
            break
        else:
            done = bool(await chip.rd(REG_IRQ) & 1)     # the flag is set after the last push
    await chip.wr(REG_IRQ, 0x0001)
    return words


def usb_rx_unpack(words):
    """(PID, SYNC byte, bytes after the PID, CRC16 register) from the words of one packet."""
    if len(words) < 3:
        return None
    head, body, odd, crc = words[0], words[1:-2], words[-2], words[-1]
    data = [b for w in body for b in (w & 0xFF, w >> 8)]
    if odd == 8:
        data = data[:-1]                                # the last word's high byte is padding
    return head >> 8, head & 0xFF, data, crc


@cocotb.test()
async def test_usb_ls_rx(dut):
    """Low-speed USB (1.5 Mbit/s) packets into engine 0 from an independent USB sender model: clock
    recovery, NRZI decode and de-stuffing in the line coder, end of packet found by the program, CRC16
    residue computed on the chip. Includes a handshake (no data), a bad CRC and the +-1.5% rate limits."""
    chip, bus, chk, cov = await start(dut)
    bus.drive(USB_DP, 0)                                # idle J before the engine starts
    bus.drive(USB_DM, 1)
    e = dut.eng[0].u_slice.u_eng
    wave = EventWave([("d+", lambda: bus.line(USB_DP)), ("d-", lambda: bus.line(USB_DM)), ("pc", lambda: to_int(e.pc))])
    wave.start()
    prog = load_example("usb_ls_rx")
    div, frac, _ = clkdiv_frac_for(F_CLK, 1.5e6)        # one bit per tick
    await chip.load(0, prog, Config(in_base=USB_DP, in_right=1, out_right=1, out_base=12, autopush=1,
                                    tx_mode=2, stuff_n=6, stuff_any=0, rx_sync=1, rx_code=1, crc_on_in=1,
                                    poly=0xA001, ev_en=1, ev_pol=1, ev_pin=USB_DP, ev_pc=prog.labels["sop"]),
                    own=0, clkdiv=div, clkfrac=frac)
    await chip.start(0b0001)
    await Timer(5000, unit="ns")
    cases = [("usb_ls_rx_even", 0xC3, [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08], 1.5e6, False),
             ("usb_ls_rx_odd_stuffing", 0x4B, [0xFF, 0xFF, 0x7E, 0x3F, 0x00], 1.5e6, False),
             ("usb_ls_rx_handshake", 0xD2, [], 1.5e6, False),                   # ACK: PID only
             ("usb_ls_rx_bad_crc", 0xC3, [0xA5, 0x5A], 1.5e6, True),
             ("usb_ls_rx_rate_fast", 0x4B, [0x00, 0xFF, 0x80, 0x7F, 0x55], 1.5e6 * 1.015, False),
             ("usb_ls_rx_rate_slow", 0xC3, [0xFE, 0x01, 0xAA, 0xFF, 0xFF, 0x3C], 1.5e6 * 0.985, False)]
    for bin_, pid, data, rate, bad in cases:
        sender = cocotb.start_soon(usb_ls_send(bus, USB_DP, USB_DM, pid, data, bitrate=rate, crc_error=bad))
        got = usb_rx_unpack(await usb_rx_collect(chip, 0))
        await sender
        if (pid & 0x3) == 0x3:
            crc = usb_crc16(data) ^ (1 if bad else 0)
            want_bytes, want_crc = data + [crc & 0xFF, crc >> 8], (0xB001 if not bad else None)
        else:
            want_bytes, want_crc = [], 0xFFFF                                   # no data: CRC stays at its start value
        ok = got is not None and got[:3] == (pid, 0x80, want_bytes)
        chk.check("%s: PID, SYNC and bytes" % bin_, got[:3] if got else None, (pid, 0x80, want_bytes))
        if bad:
            ok = ok and got[3] != 0xB001
            chk.check("%s: CRC16 residue shows the error" % bin_, got[3] != 0xB001 if got else None, True)
        else:
            ok = ok and got[3] == want_crc
            chk.check("%s: CRC16 register" % bin_, got[3] if got else None, want_crc)
        cov.hit(bin_, ok)
        await Timer(10_000, unit="ns")                                          # idle J between packets
    await chip.stop(0b0001)
    await end(chip, wave, chk, cov)


ETH_TDP, ETH_TDN = 4, 5     # uio[4] = TD+, uio[5] = TD-
ETH_PERIOD_NS = 25          # 40 MHz: 4 clocks per 100 ns bit, Manchester halves of 2 clocks


@cocotb.test()
async def test_eth10_tx(dut):
    """10BASE-T frame burst at 40 MHz from engine 0: Manchester line code, preamble and start frame
    delimiter, data, start of idle (TP_IDL). Decoded by an independent receiver model (Eth10Monitor).
    The host link (clk / 8) is slower than the 10 Mbit/s line, so the burst is what the OSR, the 4-word
    FIFO and the host's streaming push can hold: 7 words (preamble and delimiter, 6 data bytes); with
    8 words the line underruns. See 19 Stretch goals, section 2."""
    chip, bus, chk, cov = await start(dut, period_ns=ETH_PERIOD_NS)
    wave = EventWave([("td+", lambda: bus.line(ETH_TDP)), ("td-", lambda: bus.line(ETH_TDN))])
    wave.start()
    prog = load_example("eth10_tx")
    await chip.load(0, prog, Config(out_right=1, autopull=1, out_base=ETH_TDP, set_base=ETH_TDP, set_count=2,
                                    tx_mode=3, tx_diff=1, stuff_n=0),
                    own=(1 << ETH_TDP) | (1 << ETH_TDN), clkdiv=3)
    await chip.start(0b0001)
    await chip.wait(20)
    mon = Eth10Monitor(bus, ETH_TDP, ETH_TDN)           # from here the engine drives the pair (idle: both low)
    data = [0xFF, 0x00, 0xA5, 0x3C, 0x12, 0x34]          # 6 bytes: the longest burst the host link feeds (8 underrun)
    words = [0x5555, 0x5555, 0x5555, 0xD555] + [data[i] | (data[i + 1] << 8) for i in range(0, len(data), 2)]
    await chip.push(0, [len(words) - 1] + words[:5])  # count and first word (taken into the OSR) and 4 more
    await chip.wait(200)
    await chip.wr(REG_IRQ, 1 << 9)                      # start
    await chip.push(0, words[5:])
    await Timer(len(words) * 16 * 100 + 5000, unit="ns")
    chk.check("10BASE-T frames decoded", mon.frames, [data])
    chk.check("10BASE-T receiver errors", mon.errors, [])
    cov.hit("eth10_frame", mon.frames == [data] and not mon.errors)
    cov.hit("eth10_tp_idl", len(mon.idle_ns) == 1 and 250 <= mon.idle_ns[0] <= 450)
    mon.task.cancel()
    await chip.stop(0b0001)
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_eth10_link_pulses(dut):
    """10BASE-T normal link pulses at 40 MHz: one 100 ns positive pulse per period of 3 + 8 x (G + 1)
    ticks. Checked here with G = 99 (80.3 us, so the test is short); the timing is cycle exact, so
    G = 19999 gives 16.0003 ms, inside the 16 +- 8 ms that clause 14 allows."""
    chip, bus, chk, cov = await start(dut, period_ns=ETH_PERIOD_NS)
    wave = EventWave([("td+", lambda: bus.line(ETH_TDP)), ("td-", lambda: bus.line(ETH_TDN))])
    wave.start()
    prog = load_example("eth10_nlp")
    await chip.load(0, prog, Config(set_base=ETH_TDP, set_count=2), own=(1 << ETH_TDP) | (1 << ETH_TDN), clkdiv=3)
    await chip.start(0b0001)
    mon = Eth10Monitor(bus, ETH_TDP, ETH_TDN)           # the pair stays low until the first pulse
    g = 99
    await chip.push(0, [g])
    period_ns = (3 + 8 * (g + 1)) * 100
    await Timer(4 * period_ns + 2000, unit="ns")
    widths = [w for _, w in mon.pulses]
    gaps = [b[0] - a[0] for a, b in zip(mon.pulses, mon.pulses[1:])]
    chk.check("link pulses seen", len(mon.pulses) >= 4, True)
    chk.check("link pulse widths (ns)", sorted(set(widths)), [100])
    chk.check("link pulse periods (ns)", sorted(set(gaps)), [period_ns])
    chk.check("receiver errors", mon.errors, [])
    period_16ms = (3 + 8 * (19999 + 1)) * 100e-9
    chk.check("G = 19999 gives a period inside 16 +- 8 ms", 8e-3 <= period_16ms <= 24e-3, True)
    cov.hit("eth10_link_pulse", sorted(set(widths)) == [100] and not mon.errors)
    cov.hit("eth10_link_interval", sorted(set(gaps)) == [period_ns])
    mon.task.cancel()
    await chip.stop(0b0001)
    await end(chip, wave, chk, cov)


def eth_frame(dst, src, ethertype, payload):
    """Ethernet frame bytes with the frame check sequence (CRC32, sent least significant byte first)."""
    import zlib
    body = list(dst) + list(src) + [ethertype >> 8, ethertype & 0xFF] + list(payload)
    fcs = zlib.crc32(bytes(body))
    return body + [(fcs >> (8 * k)) & 0xFF for k in range(4)]


@cocotb.test()
async def test_eth10_tx_buf(dut):
    """10BASE-T full frames at 40 MHz from the packet buffer: engine 0 sends, engine 1 is stopped and lends
    its program memory. The host writes each frame into that memory, then starts it with one word.
    A minimum frame (64 bytes) and the largest that fits (120 bytes: preamble and frame fill all 64 words).
    The receiver model decodes them; the frame check sequence is checked with zlib's CRC32."""
    import zlib
    chip, bus, chk, cov = await start(dut, period_ns=ETH_PERIOD_NS)
    wave = EventWave([("td+", lambda: bus.line(ETH_TDP)), ("td-", lambda: bus.line(ETH_TDN))])
    wave.start()
    prog = load_example("eth10_tx_buf")
    await chip.load(0, prog, Config(out_right=1, out_base=ETH_TDP, set_base=ETH_TDP, set_count=2,
                                    tx_mode=3, tx_diff=1, stuff_n=0),
                    own=(1 << ETH_TDP) | (1 << ETH_TDN), clkdiv=3)
    await chip.stop(0b0010)                             # engine 1 lends its memory
    await chip.start(0b0001)
    await chip.wait(20)
    mon = Eth10Monitor(bus, ETH_TDP, ETH_TDN)
    dst, src = [0xFF] * 6, [0x02, 0x00, 0x00, 0x00, 0x00, 0x01]
    frames = [("eth10_buf_min_frame", eth_frame(dst, src, 0x0800, [(k * 7 + 3) & 0xFF for k in range(46)])),
              ("eth10_buf_max_frame", eth_frame(dst, src, 0x88B5, [(k * 29 + 0x5A) & 0xFF for k in range(102)]))]
    for bin_, frame in frames:
        words = [0x5555, 0x5555, 0x5555, 0xD555] + [frame[i] | (frame[i + 1] << 8) for i in range(0, len(frame), 2)]
        await chip.spi.write_imem(1 << 6, words)          # into engine 1's memory, from word 0
        n0 = len(mon.frames)
        await chip.push(0, [len(words) - 1])
        await Timer(len(words) * 16 * 100 + 5000, unit="ns")
        got = mon.frames[n0:]
        fcs_ok = len(got) == 1 and len(got[0]) >= 4 and \
            zlib.crc32(bytes(got[0][:-4])) == int.from_bytes(bytes(got[0][-4:]), "little")
        chk.check("%s: %d words, frame decoded" % (bin_, len(words)), got, [frame])
        chk.check("%s: frame check sequence" % bin_, fcs_ok, True)
        cov.hit(bin_, got == [frame] and fcs_ok)
    chk.check("10BASE-T receiver errors", mon.errors, [])
    mon.task.cancel()
    await chip.stop(0b0001)
    await end(chip, wave, chk, cov)


ETH_RDP, ETH_RDN = 6, 7     # uio[6] = RD+, uio[7] = RD-
PREAMBLE = [0x55] * 7 + [0xD5]


async def load_eth10_rx(chip, eng, clkdiv):
    prog = load_example("eth10_rx_buf")
    await chip.load(eng, prog, Config(in_base=ETH_RDP, in_right=1, out_right=1, out_base=12, tx_mode=3,
                                      rx_sync=1, rx_code=1, ev_en=1, ev_pol=1, ev_pin=ETH_RDP,
                                      ev_pc=prog.labels["sof"]), own=0, clkdiv=clkdiv)


async def eth10_rx_frame(chip, eng):
    """Host side of eth10_rx_buf: wait for the word count, read the partner's memory, drop the preamble,
    and return the frame bytes (the length is the one whose frame check sequence is correct: an odd
    last byte arrives with a zero byte after it)."""
    import zlib
    n = await chip.pop_wait(eng, 1)
    if not n:
        return None, None
    words = await chip.spi.read_imem((eng ^ 1) << 6, n[0] or 64)   # the 6-bit pointer wraps: 0 means 64
    raw = [b for w in words for b in (w & 0xFF, w >> 8)]
    if raw[:8] != PREAMBLE:
        return words, None
    body = raw[8:]
    for length in (len(body), len(body) - 1):
        f = body[:length]
        if length > 4 and zlib.crc32(bytes(f[:-4])) == int.from_bytes(bytes(f[-4:]), "little"):
            return words, f
    return words, body


@cocotb.test()
async def test_eth10_rx_buf(dut):
    """10BASE-T receive at 50 MHz (5 clocks per bit) into the packet buffer: engine 0 receives, engine 1
    is stopped and lends its memory. An independent 10BASE-T sender model sends a minimum frame, a frame
    with an odd number of bytes, the largest frame that fits (120 bytes), and frames 1% fast and 1% slow.
    The host reads each frame from engine 1's memory and checks its bytes and frame check sequence."""
    chip, bus, chk, cov = await start(dut)
    bus.drive(ETH_RDP, 0)
    bus.drive(ETH_RDN, 0)                                # silence
    wave = EventWave([("rd+", lambda: bus.line(ETH_RDP)), ("rd-", lambda: bus.line(ETH_RDN))])
    wave.start()
    await load_eth10_rx(chip, 0, clkdiv=4)
    await chip.stop(0b0010)
    await chip.start(0b0001)
    dst, src = [0xFF] * 6, [0x02, 0x00, 0x00, 0x00, 0x00, 0x02]
    cases = [("eth10_rx_min_frame", eth_frame(dst, src, 0x0800, [(k * 7 + 3) & 0xFF for k in range(46)]), 100.0),
             ("eth10_rx_odd_frame", eth_frame(dst, src, 0x0800, [(k * 13 + 1) & 0xFF for k in range(47)]), 100.0),
             ("eth10_rx_max_frame", eth_frame(dst, src, 0x88B5, [(k * 29 + 0x5A) & 0xFF for k in range(102)]), 100.0),
             ("eth10_rx_rate_fast", eth_frame(dst, src, 0x0800, [0xFF, 0x00] * 23), 99.0),
             ("eth10_rx_rate_slow", eth_frame(dst, src, 0x0800, [0x0F, 0xF0] * 23), 101.0)]
    for bin_, frame, bit_ns in cases:
        sender = cocotb.start_soon(eth10_send(bus, ETH_RDP, ETH_RDN, PREAMBLE + frame, bit_ns=bit_ns))
        words, got = await eth10_rx_frame(chip, 0)
        await sender
        chk.check("%s: frame bytes" % bin_, got, frame)
        cov.hit(bin_, got == frame)
        await Timer(5000, unit="ns")
    await chip.stop(0b0001)
    await end(chip, wave, chk, cov)


@cocotb.test()
async def test_eth10_loopback(dut):
    """Two engines exchange a 10BASE-T frame at 50 MHz: engine 0 sends it from engine 1's memory
    (eth10_tx_buf), the pair is wired outside the chip to engine 2, which receives it into engine 3's
    memory (eth10_rx_buf). Engines 1 and 3 are stopped and lend their memories."""
    chip, bus, chk, cov = await start(dut)
    wave = EventWave([("td+", lambda: bus.line(ETH_TDP)), ("rd+", lambda: bus.line(ETH_RDP))])
    wave.start()

    async def wire():
        while True:
            bus.drive(ETH_RDP, bus.line(ETH_TDP))
            bus.drive(ETH_RDN, bus.line(ETH_TDN))
            await bus.wait_change()
    w = cocotb.start_soon(wire())
    prog = load_example("eth10_tx_buf")
    await chip.load(0, prog, Config(out_right=1, out_base=ETH_TDP, set_base=ETH_TDP, set_count=2,
                                    tx_mode=3, tx_diff=1, stuff_n=0),
                    own=(1 << ETH_TDP) | (1 << ETH_TDN), clkdiv=4)
    await load_eth10_rx(chip, 2, clkdiv=4)
    await chip.stop(0b1010)
    await chip.start(0b0101)
    frame = eth_frame([0x02, 0, 0, 0, 0, 0x02], [0x02, 0, 0, 0, 0, 0x01], 0x0800, [(k * 5 + 9) & 0xFF for k in range(60)])
    data = PREAMBLE + frame
    words = [data[i] | (data[i + 1] << 8) for i in range(0, len(data), 2)]
    await chip.spi.write_imem(1 << 6, words)
    await chip.push(0, [len(words) - 1])
    _, got = await eth10_rx_frame(chip, 2)
    chk.check("frame received by engine 2", got, frame)
    cov.hit("eth10_loopback", got == frame)
    w.cancel()
    await chip.stop(0b0101)
    await end(chip, wave, chk, cov)

