"""Independent protocol models for the system tests.

They know nothing about PEMU programs: they implement each protocol from its standard,
in real time (nanoseconds), so they check the timing a real device would see.

PinBus      resolves the engine pins on uio / ui: push-pull drives from models,
            open-drain lines with pull-ups (I2C), and the chip's own outputs.
UartMonitor decodes 8N1 frames on any pin and checks the bit time.
uart_send   drives 8N1 frames into a pin.
SpiPeripheral, SpiController, I2cEeprom   device models.
"""
import cocotb
from cocotb.triggers import Timer, Edge, RisingEdge, FallingEdge, First, ReadOnly, NextTimeStep

from pemu_tb import to_int


class PinBus:
    """Engine pins 0-7 are uio (bidirectional), 11-15 are ui[3..7] (inputs), 9-15 are uo[1..7] (outputs)."""

    def __init__(self, dut, chip, open_drain=0, pullup=0xFF):
        self.dut = dut
        self.chip = chip
        self.open_drain = open_drain      # uio pins that are open-drain lines (I2C)
        self.pullup = pullup              # uio pins with a pull-up when nobody drives
        self.model_drive = {}             # pin -> 0/1 (push-pull from a model)
        self.model_low = set()            # open-drain pins a model pulls low
        self.ui_drive = {}                # pins 11-15 -> value
        self.changed = cocotb.triggers.Event()
        cocotb.start_soon(self._run())

    def line(self, p):
        """Current logic level of engine pin p as the outside world sees it."""
        if p >= 8:
            if p >= 11 and p in self.ui_drive:
                return self.ui_drive[p]
            return (to_int(self.dut.uo_out) >> (p - 8)) & 1
        out = to_int(self.dut.uio_out)
        oe = to_int(self.dut.uio_oe)
        chip_drives = (oe >> p) & 1
        if (self.open_drain >> p) & 1:
            low = (chip_drives and not (out >> p) & 1) or p in self.model_low
            return 0 if low else 1
        if chip_drives:
            return (out >> p) & 1
        if p in self.model_drive:
            return self.model_drive[p]
        return (self.pullup >> p) & 1

    def _update(self):
        v = 0
        for p in range(8):
            v |= self.line(p) << p
        self.dut.uio_in.value = v
        ui = 0
        for p, b in self.ui_drive.items():
            ui |= (b & 1) << (p - 8)
        self.chip.set_ui_pins(0xF8, ui)
        self.changed.set()
        self.changed = cocotb.triggers.Event()

    async def _run(self):
        self._update()
        while True:
            await First(Edge(self.dut.uio_out), Edge(self.dut.uio_oe))
            self._update()

    def drive(self, p, v):
        if p >= 11:
            self.ui_drive[p] = v
        else:
            self.model_drive[p] = v
        self._update()

    def pull_low(self, p, on):
        if on:
            self.model_low.add(p)
        else:
            self.model_low.discard(p)
        self._update()

    async def wait_change(self):
        await self.changed.wait()


async def wait_level(bus, p, v, timeout_ns=None):
    """Wait until pin p reads v (polls every 10 ns; fine for these speeds)."""
    t = 0
    while bus.line(p) != v:
        await Timer(10, unit="ns")
        t += 10
        if timeout_ns and t > timeout_ns:
            return False
    return True


class UartMonitor:
    """Receives 8N1 frames on pin `p`, sampling in the middle of each bit. Records bytes and errors."""

    def __init__(self, bus, p, baud, name="uart"):
        self.bus = bus
        self.p = p
        self.bit_ns = 1e9 / baud
        self.bytes = []
        self.errors = []
        self.name = name
        self.task = cocotb.start_soon(self._run())

    async def _run(self):
        await wait_level(self.bus, self.p, 1)
        while True:
            await wait_level(self.bus, self.p, 0)                 # start bit edge (10 ns resolution)
            await Timer(int(self.bit_ns / 2), unit="ns")
            if self.bus.line(self.p) != 0:
                self.errors.append("glitch: start bit not low in its middle")
                continue
            v = 0
            for k in range(8):
                await Timer(int(self.bit_ns), unit="ns")
                v |= self.bus.line(self.p) << k
            await Timer(int(self.bit_ns), unit="ns")
            if self.bus.line(self.p) != 1:
                self.errors.append("framing: stop bit low after byte %02x" % v)
            self.bytes.append(v)
            await wait_level(self.bus, self.p, 1)


async def uart_send(bus, p, data, baud, gap_bits=1, stop_level=1):
    """Drive 8N1 frames into pin p. stop_level=0 makes a framing error on purpose."""
    bit_ns = int(1e9 / baud)
    bus.drive(p, 1)
    await Timer(2 * bit_ns, unit="ns")          # idle line before the first frame, like a real link
    for byte in data:
        bus.drive(p, 0)
        await Timer(bit_ns, unit="ns")
        for k in range(8):
            bus.drive(p, (byte >> k) & 1)
            await Timer(bit_ns, unit="ns")
        bus.drive(p, stop_level)
        await Timer(bit_ns, unit="ns")
        bus.drive(p, 1)
        await Timer(bit_ns * gap_bits, unit="ns")


class SpiPeripheral:
    """SPI peripheral (target) device model for any mode. Records MOSI bytes, answers on MISO.

    The response for byte k of a frame is responses[k % len] (MSB first).
    """

    def __init__(self, bus, sck, mosi, miso, cs, mode=0, responses=(0xA5,)):
        self.bus, self.sck, self.mosi, self.miso, self.cs = bus, sck, mosi, miso, cs
        self.cpol = (mode >> 1) & 1
        self.cpha = mode & 1
        self.responses = list(responses)
        self.frames = []
        self.errors = []
        self.task = cocotb.start_soon(self._run())

    def stop(self):
        self.task.cancel()
        self.bus.model_drive.pop(self.miso, None)
        self.bus._update()

    async def _run(self):
        b = self.bus
        while True:
            await wait_level(b, self.cs, 1)
            await wait_level(b, self.cs, 0)
            frame = []
            nbyte = 0
            idle = b.line(self.sck)
            if idle != self.cpol:
                self.errors.append("SCK idle level %d at CS fall, mode needs %d" % (idle, self.cpol))
            while b.line(self.cs) == 0:
                resp = self.responses[nbyte % len(self.responses)]
                rx = 0
                for k in range(7, -1, -1):
                    if self.cpha == 0:
                        b.drive(self.miso, (resp >> k) & 1)          # valid before the first edge
                        if not await self._edge(lead=True):
                            break
                        rx = (rx << 1) | b.line(self.mosi)           # sample on the leading edge
                        if not await self._edge(lead=False):
                            break
                    else:
                        if not await self._edge(lead=True):
                            break
                        b.drive(self.miso, (resp >> k) & 1)          # shift out on the leading edge
                        if not await self._edge(lead=False):
                            break
                        rx = (rx << 1) | b.line(self.mosi)           # sample on the trailing edge
                else:
                    frame.append(rx)
                    nbyte += 1
                    continue
                break
            self.frames.append(frame)

    async def _edge(self, lead):
        """Wait for the leading (or trailing) SCK edge; returns False if CS rises first."""
        target = (1 - self.cpol) if lead else self.cpol
        while True:
            if self.bus.line(self.cs) == 1:
                return False
            if self.bus.line(self.sck) == target:
                return True
            await Timer(5, unit="ns")


class I2cEeprom:
    """I2C target model: a 256-byte EEPROM-style device at address `addr` (7-bit).

    Write: S addr+W [A] ptr [A] data [A]... P.   Read: S addr+R [A] data (A from controller)... NA P.
    Optionally stretches SCL for `stretch_ns` after each ACK it gives.
    """

    def __init__(self, bus, sda, scl, addr=0x50, stretch_ns=0):
        self.bus, self.sda, self.scl, self.addr = bus, sda, scl, addr
        self.mem = [0xFF] * 256
        self.ptr = 0
        self.stretch_ns = stretch_ns
        self.log = []
        self.errors = []
        self.task = cocotb.start_soon(self._run())

    def stop(self):
        self.task.cancel()
        self.bus.pull_low(self.sda, False)
        self.bus.pull_low(self.scl, False)

    async def _scl(self, v):
        await wait_level(self.bus, self.scl, v)

    async def _run(self):
        b = self.bus
        while True:
            # START: SDA falls while SCL is high
            await wait_level(b, self.sda, 1)
            await wait_level(b, self.sda, 0)
            if b.line(self.scl) != 1:
                continue
            self.log.append("S")
            await self._scl(0)                      # the first data bit starts after SCL falls
            await self._transaction()

    async def _read_byte(self):
        """Read 8 bits, each sampled when SCL is high. Entry: SCL low, or just released after a stretch.
        Returns (byte, None) or (None, 'S'/'P') if a START or STOP happens instead."""
        b = self.bus
        v = 0
        for k in range(8):
            await self._scl(1)
            bit = b.line(self.sda)
            while b.line(self.scl) == 1:            # SDA must not change while SCL is high
                if b.line(self.sda) != bit:
                    return None, ("P" if bit == 0 else "S")
                await Timer(10, unit="ns")
            v = (v << 1) | bit
        return v, None

    async def _watch_stop(self):
        """After a NACK the target stays off the bus but still records the controller's STOP."""
        b = self.bus
        await self._scl(0)
        while True:
            await self._scl(1)
            level = b.line(self.sda)
            while b.line(self.scl) == 1:
                if b.line(self.sda) != level:
                    self.log.append("P" if level == 0 else "S")
                    return
                await Timer(10, unit="ns")

    async def _ack(self, ack=True, first_bit=None):
        """Drive the ACK bit (SCL is low on entry), then optionally stretch the clock after it.
        first_bit: for a read, the first data bit is put on SDA before SCL is released."""
        b = self.bus
        await Timer(50, unit="ns")
        b.pull_low(self.sda, ack)
        await self._scl(1)
        await self._scl(0)
        if self.stretch_ns:
            b.pull_low(self.scl, True)              # hold SCL low: the controller must wait
            await Timer(50, unit="ns")
            b.pull_low(self.sda, False if first_bit is None else first_bit == 0)
            await Timer(self.stretch_ns, unit="ns")
            b.pull_low(self.scl, False)
        else:
            await Timer(50, unit="ns")
            b.pull_low(self.sda, False)

    async def _transaction(self):
        first = True
        got_ptr = False
        while True:
            v, ev = await self._read_byte()
            if ev:
                self.log.append(ev)
                if ev == "P":
                    return
                first = True                        # repeated START
                await self._scl(0)
                continue
            if first:
                first = False
                if (v >> 1) != self.addr:
                    self.log.append("addr %02x NACK" % (v >> 1))
                    await self._watch_stop()
                    return
                self.log.append("addr %02x %s" % (v >> 1, "R" if v & 1 else "W"))
                if v & 1:
                    first = (self.mem[self.ptr] >> 7) & 1
                    await self._ack(True, first_bit=first)
                    await self._send_bytes(first_ready=bool(self.stretch_ns))
                    return
                await self._ack(True)
                got_ptr = False
                continue
            if not got_ptr:
                self.ptr = v
                got_ptr = True
                self.log.append("ptr %02x" % v)
            else:
                self.mem[self.ptr] = v
                self.log.append("w %02x=%02x" % (self.ptr, v))
                self.ptr = (self.ptr + 1) & 0xFF
            await self._ack(True)

    async def _send_bytes(self, first_ready=False):
        """Send bytes MSB first; each bit is changed while SCL is low. Stops after the controller's NACK."""
        b = self.bus
        while True:
            v = self.mem[self.ptr]
            for k in range(7, -1, -1):
                if first_ready:
                    first_ready = False             # bit 7 was set up during the clock stretch
                else:
                    await self._scl(0)
                    await Timer(50, unit="ns")
                    b.pull_low(self.sda, ((v >> k) & 1) == 0)
                await self._scl(1)
            await self._scl(0)
            await Timer(50, unit="ns")
            b.pull_low(self.sda, False)                 # release SDA for the controller's ACK
            await self._scl(1)
            ack = b.line(self.sda) == 0
            self.log.append("r %02x=%02x %s" % (self.ptr, v, "A" if ack else "NA"))
            self.ptr = (self.ptr + 1) & 0xFF
            if not ack:
                return


class SpiControllerModel:
    """SPI controller (mode 0) that drives a PEMU acting as an SPI target."""

    def __init__(self, bus, sck, mosi, miso, cs, half_ns=500):
        self.bus, self.sck, self.mosi, self.miso, self.cs = bus, sck, mosi, miso, cs
        self.half = half_ns
        bus.drive(cs, 1)
        bus.drive(sck, 0)
        bus.drive(mosi, 0)

    async def frame_partial(self, data, bits):
        """Like frame(), but CS rises after `bits` bits (an aborted frame)."""
        b = self.bus
        b.drive(self.cs, 0)
        await Timer(2 * self.half, unit="ns")
        got, n = [], 0
        for byte in data:
            rx = 0
            for k in range(7, -1, -1):
                if n == bits:
                    break
                b.drive(self.mosi, (byte >> k) & 1)
                await Timer(self.half, unit="ns")
                rx = (rx << 1) | b.line(self.miso)
                b.drive(self.sck, 1)
                await Timer(self.half, unit="ns")
                b.drive(self.sck, 0)
                n += 1
            got.append(rx)
            if n == bits:
                break
        await Timer(self.half, unit="ns")
        b.drive(self.cs, 1)
        await Timer(4 * self.half, unit="ns")
        return got

    async def frame(self, data):
        b = self.bus
        b.drive(self.cs, 0)
        await Timer(2 * self.half, unit="ns")
        got = []
        for byte in data:
            rx = 0
            for k in range(7, -1, -1):
                b.drive(self.mosi, (byte >> k) & 1)
                await Timer(self.half, unit="ns")
                rx = (rx << 1) | b.line(self.miso)        # sample MISO at the rising edge
                b.drive(self.sck, 1)
                await Timer(self.half, unit="ns")
                b.drive(self.sck, 0)
            got.append(rx)
            await Timer(self.half, unit="ns")
        await Timer(self.half, unit="ns")
        b.drive(self.cs, 1)
        await Timer(4 * self.half, unit="ns")
        return got


async def ps2_device_send(bus, data_pin, clk_pin, byte, clk_period_ns=60_000, bad_parity=False):
    """PS/2 device sending one byte: start 0, 8 data bits LSB first, odd parity, stop 1.
    The device drives the clock; data changes while the clock is high and is read on the falling edge."""
    parity = 1 ^ (bin(byte).count("1") & 1)
    if bad_parity:
        parity ^= 1
    bits = [0] + [(byte >> k) & 1 for k in range(8)] + [parity, 1]
    half = clk_period_ns // 2
    for bit in bits:
        bus.drive(data_pin, bit)
        await Timer(half // 2, unit="ns")
        bus.drive(clk_pin, 0)
        await Timer(half, unit="ns")
        bus.drive(clk_pin, 1)
        await Timer(half - half // 2, unit="ns")
    bus.drive(data_pin, 1)
    await Timer(2 * clk_period_ns, unit="ns")


class Ws2812Monitor:
    """Decodes a WS2812 data line: classifies each high pulse as 0 or 1 and checks the timing limits
    (T0H 400 +- 150 ns, T1H 800 +- 150 ns, bit period 1.25 us +- 600 ns). A low time over 50 us ends a frame."""

    def __init__(self, bus, pin):
        self.bus = bus
        self.pin = pin
        self.frames = [[]]
        self.bits = []
        self.errors = []
        self.task = cocotb.start_soon(self._run())

    async def _run(self):
        from cocotb.utils import get_sim_time
        b = self.bus
        last_rise = None
        while True:
            await wait_level(b, self.pin, 1)
            t_rise = get_sim_time("ns")
            if last_rise is not None:
                period = t_rise - last_rise
                if period > 50_000:
                    self._flush()
                elif not 650 <= period <= 1850:
                    self.errors.append("bit period %d ns" % period)
            last_rise = t_rise
            await wait_level(b, self.pin, 0)
            high = get_sim_time("ns") - t_rise
            if 250 <= high <= 550:
                self.bits.append(0)
            elif 650 <= high <= 950:
                self.bits.append(1)
            else:
                self.errors.append("high time %d ns" % high)
            if len(self.bits) == 8:
                v = 0
                for bit in self.bits:
                    v = (v << 1) | bit
                self.frames[-1].append(v)
                self.bits = []

    def _flush(self):
        if self.frames[-1]:
            self.frames.append([])


class JtagTap:
    """IEEE 1149.1 TAP controller model with a 4-bit IR. IDCODE (0b0001, selected after reset), USER (0b1000,
    a 16-bit read/write data register: captured on Capture-DR, loaded on Update-DR) and BYPASS (0b1111). TDI / TMS are sampled on the rising TCK edge, TDO changes on the falling edge."""

    NEXT = {  # state: (next if TMS=0, next if TMS=1)
        "TLR": ("RTI", "TLR"), "RTI": ("RTI", "SDS"), "SDS": ("CDR", "SIS"), "CDR": ("SDR", "E1D"),
        "SDR": ("SDR", "E1D"), "E1D": ("PDR", "UDR"), "PDR": ("PDR", "E2D"), "E2D": ("SDR", "UDR"),
        "UDR": ("RTI", "SDS"), "SIS": ("CIR", "TLR"), "CIR": ("SIR", "E1I"), "SIR": ("SIR", "E1I"),
        "E1I": ("PIR", "UIR"), "PIR": ("PIR", "E2I"), "E2I": ("SIR", "UIR"), "UIR": ("RTI", "SDS"),
    }

    def __init__(self, bus, tck, tms, tdi, tdo, idcode=0x1BA0_0477):
        self.bus, self.tck, self.tms, self.tdi, self.tdo = bus, tck, tms, tdi, tdo
        self.idcode = idcode
        self.state = "TLR"
        self.ir = 0b0001
        self.ir_sh = 0
        self.dr = 0
        self.dr_len = 32
        self.user = 0
        self.trace = []
        bus.drive(tdo, 1)
        self.task = cocotb.start_soon(self._run())

    async def _run(self):
        b = self.bus
        while True:
            await wait_level(b, self.tck, 0)
            await wait_level(b, self.tck, 1)              # rising edge
            tms, tdi = b.line(self.tms), b.line(self.tdi)
            if self.state == "SDR":
                self.dr = (self.dr >> 1) | (tdi << (self.dr_len - 1))
            elif self.state == "SIR":
                self.ir_sh = (self.ir_sh >> 1) | (tdi << 3)
            self.state = self.NEXT[self.state][tms]
            self.trace.append(self.state)
            if self.state == "TLR":
                self.ir = 0b0001
            elif self.state == "CDR":
                if self.ir == 0b0001:
                    self.dr, self.dr_len = self.idcode, 32
                elif self.ir == 0b1000:
                    self.dr, self.dr_len = self.user, 16
                else:
                    self.dr, self.dr_len = 0, 1           # BYPASS: one-bit register, captures 0
            elif self.state == "CIR":
                self.ir_sh = 0b0001                       # IR capture value ends in 01
            elif self.state == "UIR":
                self.ir = self.ir_sh
            elif self.state == "UDR" and self.ir == 0b1000:
                self.user = self.dr
            await wait_level(b, self.tck, 0)              # falling edge: update TDO
            if self.state == "SDR":
                b.drive(self.tdo, self.dr & 1)
            elif self.state == "SIR":
                b.drive(self.tdo, self.ir_sh & 1)


def usb_crc16(data):
    """USB CRC16 (USB 2.0 section 8.3.5): polynomial x^16 + x^15 + x^2 + 1, LSB first, initial value
    all ones, result inverted. Written from the specification, independent of the chip's CRC unit."""
    crc = 0xFFFF
    for byte in data:
        for k in range(8):
            bit = (byte >> k) & 1
            if (crc ^ bit) & 1:
                crc = (crc >> 1) ^ 0xA001
            else:
                crc >>= 1
    return crc ^ 0xFFFF


def usb_ls_levels(pid, data, crc_error=False):
    """Bits of a low-speed USB packet on D+ (1 = K, D+ high), first bit first: SYNC, PID, data and, for
    data PIDs, the CRC16 (bit 0 flipped with crc_error), all LSB first, a 0 stuffed after six 1s,
    NRZI coded from idle J (D+ low)."""
    raw = [0, 0, 0, 0, 0, 0, 0, 1] + [(pid >> k) & 1 for k in range(8)]
    body = list(data)
    if (pid & 0x3) == 0x3:
        crc = usb_crc16(body) ^ (1 if crc_error else 0)
        body += [crc & 0xFF, crc >> 8]
    raw += [(b >> k) & 1 for b in body for k in range(8)]
    stuffed, ones = [], 0
    for b in raw:
        stuffed.append(b)
        ones = ones + 1 if b else 0
        if ones == 6:
            stuffed.append(0)
            ones = 0
    levels, lvl = [], 0
    for b in stuffed:
        if b == 0:
            lvl ^= 1
        levels.append(lvl)
    return levels


async def usb_ls_send(bus, dp, dm, pid, data, bitrate=1.5e6, crc_error=False):
    """Drive one low-speed USB packet on D+ and D-: the bits of usb_ls_levels, then end of packet
    (SE0 for two bit times) and J. Times are kept on an absolute schedule (ps) so they do not drift."""
    from cocotb.utils import get_sim_time
    t_bit = 1e12 / bitrate
    t0 = get_sim_time("ps")
    states = [(l, 1 - l) for l in usb_ls_levels(pid, data, crc_error)] + [(0, 0), (0, 0), (0, 1)]
    for k, (p, m) in enumerate(states):
        bus.drive(dp, p)
        bus.drive(dm, m)
        await Timer(max(1, round(t0 + (k + 1) * t_bit - get_sim_time("ps"))), unit="ps")


class UsbLsMonitor:
    """Low-speed USB receiver model (USB 2.0 chapter 7): watches D+ and D-, recovers the bits from the
    times between transitions (NRZI: a transition is a 0, a bit cell without one is a 1), removes the
    stuffed 0 after six 1s, checks SYNC, the PID check nibble, the CRC16 of data packets and the end of
    packet (SE0 for about two bit times, then J). Low speed: J = D- high, K = D+ high."""

    def __init__(self, bus, dp, dm, bitrate=1.5e6):
        self.bus, self.dp, self.dm = bus, dp, dm
        self.t_bit = 1e9 / bitrate
        self.packets = []           # (pid, payload bytes) of packets that passed every check
        self.errors = []
        self.task = cocotb.start_soon(self._run())

    def _state(self):
        p, m = self.bus.line(self.dp), self.bus.line(self.dm)
        if p and m:
            return "SE1"
        if not p and not m:
            return "SE0"
        return "K" if p else "J"

    async def _run(self):
        from cocotb.utils import get_sim_time
        while True:
            while self._state() != "K":                 # idle J until start of packet
                await self.bus.wait_change()
            edges = [(get_sim_time("ns"), "K")]
            while True:
                await self.bus.wait_change()
                s = self._state()
                if s == edges[-1][1]:
                    continue
                edges.append((get_sim_time("ns"), s))
                if s == "SE1":
                    self.errors.append("SE1 (D+ and D- both high)")
                if s == "SE0":
                    break
            t_se0 = edges[-1][0]
            while self._state() == "SE0":
                await self.bus.wait_change()
            se0_bits = (get_sim_time("ns") - t_se0) / self.t_bit
            if not 1.5 <= se0_bits <= 2.5:
                self.errors.append("end of packet SE0 lasted %.2f bit times" % se0_bits)
            if self._state() != "J":
                self.errors.append("line after SE0 is %s, not J" % self._state())
            self._decode(edges, se0_bits)

    def _decode(self, edges, se0_bits):
        raw = []
        for (t0, _), (t1, _) in zip(edges, edges[1:]):
            n = round((t1 - t0) / self.t_bit)
            if n < 1:
                self.errors.append("pulse shorter than one bit (%.0f ns)" % (t1 - t0))
                return
            raw += [0] + [1] * (n - 1)
        bits, ones, k = [], 0, 0
        while k < len(raw):
            b = raw[k]
            bits.append(b)
            ones = ones + 1 if b else 0
            if ones == 6:                               # the next bit is a stuffed 0
                k += 1
                if k < len(raw) and raw[k] != 0:
                    self.errors.append("missing stuffed 0 after six 1s")
                ones = 0
            k += 1
        if bits[:8] != [0, 0, 0, 0, 0, 0, 0, 1]:
            self.errors.append("bad SYNC %s" % bits[:8])
            return
        body = bits[8:]
        nbytes = len(body) // 8
        data = [sum(body[8 * i + j] << j for j in range(8)) for i in range(nbytes)]
        if len(body) % 8:
            self.errors.append("%d bits after the last whole byte" % (len(body) % 8))
        if not data:
            self.errors.append("no PID")
            return
        pid = data[0]
        if (pid >> 4) != (~pid & 0xF):
            self.errors.append("PID check nibble wrong: 0x%02X" % pid)
        payload = data[1:]
        if (pid & 0x3) == 0x3:                          # DATA0/DATA1/DATA2/MDATA: CRC16 on the payload
            if len(payload) < 2:
                self.errors.append("data packet without CRC16")
                return
            crc = payload[-2] | (payload[-1] << 8)
            if crc != usb_crc16(payload[:-2]):
                self.errors.append("CRC16 0x%04X, expected 0x%04X" % (crc, usb_crc16(payload[:-2])))
            payload = payload[:-2]
        self.packets.append((pid, payload))


class Eth10Monitor:
    """10BASE-T transmit-pair receiver model (IEEE 802.3 clause 14) on TD+ and TD-. Line states: '+' (TD+
    high, TD- low), '-' (TD+ low, TD- high), '0' (both low: silence). Each burst of activity is either
    - a link pulse: a single '+' of about one bit time (nominal 100 ns; the clause 14 template allows up
      to 1.3 bit times), recorded with its start time, or
    - a frame: Manchester bits, recovered by following the mid-bit transitions (rising = 1, falling = 0;
      each found transition re-times the next one), checked for the 7-byte preamble and the start frame
      delimiter (0x55 x 7, 0xD5, LSB first), then whole bytes, then the start of idle (TP_IDL): a '+'
      lasting 2.5 to 4.5 bit times before silence."""

    def __init__(self, bus, tdp, tdn, bit_ns=100.0):
        self.bus, self.tdp, self.tdn = bus, tdp, tdn
        self.t_bit = bit_ns
        self.frames = []            # bytes after the start frame delimiter
        self.pulses = []            # (start ns, width ns) of link pulses
        self.idle_ns = []           # TP_IDL length of each frame
        self.errors = []
        self.task = cocotb.start_soon(self._run())

    def _state(self):
        p, n = self.bus.line(self.tdp), self.bus.line(self.tdn)
        if p and n:
            return "X"
        return "+" if p else ("-" if n else "0")

    async def _run(self):
        from cocotb.utils import get_sim_time
        while True:
            while self._state() == "0":
                await self.bus.wait_change()
            edges = [(get_sim_time("ns"), self._state())]
            while edges[-1][1] != "0":
                await self.bus.wait_change()
                s = self._state()
                if s == edges[-1][1]:
                    continue
                edges.append((get_sim_time("ns"), s))
                if s == "X":
                    self.errors.append("TD+ and TD- both high")
            self._classify(edges)

    def _classify(self, edges):
        T = self.t_bit
        if [s for _, s in edges] == ["+", "0"]:
            width = edges[1][0] - edges[0][0]
            if not 0.8 * T <= width <= 1.3 * T:
                self.errors.append("link pulse %.0f ns wide" % width)
            self.pulses.append((edges[0][0], width))
            return
        trans = edges[1:-1]                             # transitions between '+' and '-'
        bits, mid, used = [], edges[0][0] + T / 2, -1
        while True:
            near = [k for k, (t, _) in enumerate(trans) if k > used and abs(t - mid) <= T / 4]
            if not near:
                break
            used = near[0]
            t, s = trans[used]
            bits.append(1 if s == "+" else 0)
            mid = t + T                                 # re-time on every mid-bit transition
        t_last = trans[used][0] if used >= 0 else edges[0][0]
        after = trans[used + 1:]
        if len(after) > 1 or (after and (after[0][1] != "+" or abs(after[0][0] - (t_last + T / 2)) > T / 4)):
            self.errors.append("transitions after the last bit: %s" % after)
            return
        idle_start = after[0][0] if after else t_last  # TP_IDL is the last '+' level
        if bits and bits[-1] == 0 and not after:
            self.errors.append("frame ends low, no TP_IDL")
            return
        idle = edges[-1][0] - idle_start
        self.idle_ns.append(idle)
        if not 2.5 * T <= idle <= 4.5 * T:
            self.errors.append("TP_IDL %.0f ns" % idle)
        head = [1, 0] * 28 + [1, 0, 1, 0, 1, 0, 1, 1]
        if bits[:64] != head:
            self.errors.append("bad preamble or start frame delimiter: %s" % bits[:64])
            return
        body = bits[64:]
        if len(body) % 8:
            self.errors.append("%d bits after the last whole byte" % (len(body) % 8))
        self.frames.append([sum(body[8 * i + j] << j for j in range(8)) for i in range(len(body) // 8)])


async def eth10_send(bus, tdp, tdn, data, bit_ns=100.0, idle_ns=300.0):
    """Drive one 10BASE-T frame on a pair (IEEE 802.3 clause 14): the bytes in data (preamble and start
    frame delimiter included), LSB first, Manchester coded (first half of a bit its complement, second
    half its value), then the start of idle (high for idle_ns) and silence (both wires low).
    Times are kept on an absolute schedule (ps)."""
    from cocotb.utils import get_sim_time
    bits = [(b >> k) & 1 for b in data for k in range(8)]
    levels = [h for b in bits for h in (1 - b, b)]
    t0 = get_sim_time("ps")
    t_half = bit_ns * 500.0
    steps = [(l, t_half) for l in levels] + [(1, idle_ns * 1000.0)]
    t = 0.0
    for l, d in steps:
        bus.drive(tdp, l)
        bus.drive(tdn, 1 - l)
        t += d
        await Timer(max(1, round(t0 + t - get_sim_time("ps"))), unit="ps")
    bus.drive(tdp, 0)
    bus.drive(tdn, 0)



class Par8Device:
    """8-bit parallel bus device on D0..D7 (engine pins 0 to 7) with active-low WR and RD strobes and CS.

    WR: the bus is latched on the rising edge of WR; the data must not change while WR is low.
    RD: the device drives the next response (or, with readback, the bytes it was given) t_drive ns after RD
    falls and releases the bus when RD rises. The chip must not drive while the device does (bus fight).
    """

    def __init__(self, bus, wr, rd, cs, responses=(), readback=False, t_drive_ns=40):
        self.bus, self.wr, self.rd, self.cs = bus, wr, rd, cs
        self.responses, self.readback, self.t_drive = list(responses), readback, t_drive_ns
        self.written, self.read, self.errors = [], [], []
        self.task = cocotb.start_soon(self._run())

    def stop(self):
        self.task.cancel()
        self._release()

    def data(self):
        return sum(self.bus.line(p) << p for p in range(8))

    def chip_oe(self):
        return to_int(self.bus.dut.uio_oe) & 0xFF

    def _release(self):
        for p in range(8):
            self.bus.model_drive.pop(p, None)
        self.bus._update()

    async def _run(self):
        b = self.bus
        wr, rd = b.line(self.wr), b.line(self.rd)
        latched, driving, t_low, nrd = None, False, 0, 0
        while True:
            await Timer(10, unit="ns")
            w, r = b.line(self.wr), b.line(self.rd)
            if w != wr:
                if b.line(self.cs) != 0:
                    self.errors.append("WR strobe with CS high")
                if w == 0:
                    latched = self.data()
                    nrd = 0                                 # a write starts a new block for readback
                else:
                    if latched is not None:
                        self.written.append(latched)
                    latched = None
                wr = w
            elif w == 0 and latched is not None and self.data() != latched:
                self.errors.append("data changed while WR low: 0x%02X then 0x%02X" % (latched, self.data()))
                latched = self.data()
            if r != rd:
                if b.line(self.cs) != 0:
                    self.errors.append("RD strobe with CS high")
                if r == 0:
                    t_low = 0
                else:
                    if driving:
                        self.read.append(self.data())
                    self._release()
                    driving = False
                    nrd += 1
                rd = r
            elif r == 0 and b.line(self.cs) == 0:
                t_low += 10
                if not driving and t_low >= self.t_drive:
                    src = self.written if self.readback else self.responses
                    v = src[nrd % len(src)] if src else 0xFF
                    for p in range(8):
                        b.drive(p, (v >> p) & 1)
                    driving = True
            if driving and self.chip_oe():
                self.errors.append("bus fight: chip output enable 0x%02X while the device drives" % self.chip_oe())
                driving = False


def can_crc15(bits):
    """CRC-15/CAN (polynomial 0x4599, start 0, MSB first) over a list of bits."""
    crc = 0
    for b in bits:
        top = (crc >> 14) & 1
        crc = (crc << 1) & 0x7FFF
        if top ^ b:
            crc ^= 0x4599
    return crc


def can_frame_bits(ident, data):
    """Bits of a standard data frame from SOF to the end of the CRC, before stuffing."""
    bits = [0] + [(ident >> k) & 1 for k in range(10, -1, -1)] + [0, 0, 0]
    bits += [(len(data) >> k) & 1 for k in range(3, -1, -1)]
    for d in data:
        bits += [(d >> k) & 1 for k in range(7, -1, -1)]
    crc = can_crc15(bits)
    return bits + [(crc >> k) & 1 for k in range(14, -1, -1)]


def can_stuff(bits):
    out, run, last = [], 0, None
    for b in bits:
        out.append(b)
        if b == last:
            run += 1
        else:
            run, last = 1, b
        if run == 5:
            out.append(1 - b)
            run, last = 1, 1 - b
    return out


async def can_send(bus, pin, ident, data, bitrate=1e6, result=None, profile=None):
    """Send one data frame as the other node on a wired-AND bus (dominant = pull low). Records in result
    whether the ACK slot was dominant at its sample point (75 percent of the bit). With profile (a list), it
    also records the bus level every 2 percent of a bit through the CRC delimiter, the ACK slot and the ACK
    delimiter: profile[k] is the level at (k / 50) bits from the start of the CRC delimiter."""
    bit_ns = 1e9 / bitrate
    for b in can_stuff(can_frame_bits(ident, data)):
        bus.pull_low(pin, b == 0)
        await Timer(int(bit_ns), unit="ns")
    bus.pull_low(pin, False)                        # CRC delimiter
    if profile is None:
        await Timer(int(bit_ns), unit="ns")
        await Timer(int(bit_ns * 0.75), unit="ns")  # ACK slot: sample
        acked = bus.line(pin) == 0
        await Timer(int(bit_ns * 0.25), unit="ns")
    else:
        step = bit_ns / 50
        for k in range(150):                        # CRC delimiter, ACK slot, ACK delimiter
            profile.append(bus.line(pin))
            await Timer(int(round((k + 1) * step) - round(k * step)), unit="ns")
        acked = profile[50 + 37] == 0               # 75 percent of the ACK slot
    await Timer(int(bit_ns * (10 if profile is None else 9)), unit="ns")   # (rest of) ACK delimiter, EOF, intermission
    if result is not None:
        result.append(acked)
    return acked


def can_ack_window(profile):
    """From a can_send profile: (first, last) dominant sample in the ACK slot as fractions of the bit, and
    whether every other node reads the ACK right: dominant at every sample point a node may use (50 to 90
    percent of the bit) in the ACK slot, recessive there in the CRC and ACK delimiters, and one pulse of
    one bit within 20 percent."""
    slot = profile[50:100]
    dom = [k for k, v in enumerate(slot) if v == 0]
    first, last = (dom[0] / 50, (dom[-1] + 1) / 50) if dom else (None, None)
    run = [k for k, v in enumerate(profile) if v == 0]
    one_pulse = bool(run) and run == list(range(run[0], run[-1] + 1)) and 40 <= len(run) <= 60
    ok = (one_pulse and all(v == 0 for v in slot[25:45]) and all(v == 1 for v in profile[25:45])
          and all(v == 1 for v in profile[125:145]))
    return first, last, ok


class CanMonitor:
    """The other node on a CAN-style bus: finds the start of frame, samples at 75 percent of each bit, removes
    stuff bits, checks the CRC-15 and the delimiters and, with ack, pulls the ACK slot dominant.
    frames: (identifier, data, crc_ok). errors: strings."""

    def __init__(self, bus, pin, bitrate=1e6, ack=True):
        self.bus, self.pin, self.bit_ns, self.ack = bus, pin, 1e9 / bitrate, ack
        self.frames, self.errors = [], []
        self.task = cocotb.start_soon(self._run())

    def stop(self):
        self.task.cancel()
        self.bus.pull_low(self.pin, False)

    async def _run(self):
        b, p = self.bus, self.pin
        while True:
            await wait_level(b, p, 1)
            await wait_level(b, p, 0)                               # start of frame
            t_edge = cocotb.utils.get_sim_time("ns")
            raw, bits, run, last, n = [], [], 0, None, 0
            need = 15 + 4                                           # up to and including the DLC

            async def sample():
                nonlocal n
                n += 1
                target = t_edge + (n - 1) * self.bit_ns + 0.75 * self.bit_ns
                await Timer(int(target - cocotb.utils.get_sim_time("ns")), unit="ns")
                return b.line(p)

            while len(bits) < need:
                v = await sample()
                if run == 5:
                    if v == last:
                        self.errors.append("stuff error at bit %d" % n)
                    run, last = 1, v
                    continue
                bits.append(v)
                if v == last:
                    run += 1
                else:
                    run, last = 1, v
                if len(bits) == 19:
                    dlc = int("".join(map(str, bits[15:19])), 2)
                    need = 19 + 8 * dlc + 15
            ident = int("".join(map(str, bits[1:12])), 2)
            dlc = int("".join(map(str, bits[15:19])), 2)
            data = [int("".join(map(str, bits[19 + 8 * k:27 + 8 * k])), 2) for k in range(dlc)]
            crc = int("".join(map(str, bits[-15:])), 2)
            crc_ok = crc == can_crc15(bits[:-15])
            if await sample() != 1:
                self.errors.append("CRC delimiter not recessive")
            n += 1                                                  # ACK slot
            if self.ack:
                await Timer(int(t_edge + (n - 1) * self.bit_ns - cocotb.utils.get_sim_time("ns")), unit="ns")
                b.pull_low(p, True)
                await Timer(int(self.bit_ns), unit="ns")
                b.pull_low(p, False)
            else:
                await Timer(int(t_edge + n * self.bit_ns - cocotb.utils.get_sim_time("ns")), unit="ns")
            for k in range(8):                                      # ACK delimiter and EOF
                if await sample() != 1:
                    self.errors.append("bit %d after the ACK slot not recessive" % k)
            self.frames.append((ident, data, crc_ok))


def can_bits(v, n):
    return [(v >> (n - 1 - k)) & 1 for k in range(n)]


def can_stuffed(ident, data):
    """Bits a CAN node sends for a data frame (11-bit identifier): SOF to CRC with stuff bits after five equal
    bits, then CRC delimiter, ACK slot, ACK delimiter and EOF, all recessive."""
    bits = [0] + can_bits(ident, 11) + [0, 0, 0] + can_bits(len(data), 4)
    for d in data:
        bits += can_bits(d, 8)
    bits += can_bits(can_crc15(bits), 15)
    out, run, last = [], 0, None
    for b in bits:
        out.append(b)
        run, last = (run + 1, b) if b == last else (1, b)
        if run == 5:
            out.append(1 - b)
            run, last = 1, 1 - b
    return out + [1] * 10


class CanArbNode:
    """A second CAN node behind its own transceiver: the bus is the AND of the chip's TX pin and this node's
    output, and the result is driven onto the chip's RX pin. The node hard-syncs on the chip's start of frame,
    sends its own frame in the same bit times and arbitrates like a CAN controller: it backs off when it sends
    recessive and samples dominant during SOF, identifier and RTR. As a receiver it destuffs the bus, checks the
    CRC-15 and acknowledges. samples: (chip TX, node TX, bus) at 75 percent of every bit.
    frame: (identifier, data, crc_ok) of the frame that was on the bus. lost_at: bit where this node backed off."""

    def __init__(self, bus, tx, rx, ident, data, bitrate=1e6):
        self.bus, self.tx, self.rx, self.bit_ns = bus, tx, rx, 1e9 / bitrate
        self.stream = can_stuffed(ident, data)
        self.node = 1
        self.samples, self.errors = [], []
        self.frame, self.lost_at, self.done = None, None, False
        self.bus.drive(rx, 1)
        self.link = cocotb.start_soon(self._link())
        self.task = cocotb.start_soon(self._run())

    def _set(self, v):
        self.node = v
        self.bus.drive(self.rx, self.bus.line(self.tx) & v)

    async def _link(self):
        while True:
            v = self.bus.line(self.tx) & self.node
            if self.bus.model_drive.get(self.rx) != v:
                self.bus.drive(self.rx, v)
            await self.bus.wait_change()

    def stop(self):
        self.task.cancel()
        self.link.cancel()
        self.bus.drive(self.rx, 1)

    async def _run(self):
        b, T = self.bus, self.bit_ns
        await wait_level(b, self.tx, 1)
        await wait_level(b, self.tx, 0)                           # the chip's SOF: hard sync, start our frame
        t0 = cocotb.utils.get_sim_time("ns")
        bits, run, last, need, n = [], 0, None, 19, 0

        async def at(t):
            d = int(t0 + t - cocotb.utils.get_sim_time("ns"))
            if d > 0:
                await Timer(d, unit="ns")

        while len(bits) < need:
            await at(n * T)
            self._set(self.stream[n] if self.lost_at is None and n < len(self.stream) else 1)
            await at(n * T + 0.75 * T)
            chip, v = b.line(self.tx), b.line(self.tx) & self.node
            self.samples.append((chip, self.node, v))
            n += 1
            if run == 5:                                          # stuff bit
                if v == last:
                    self.errors.append("stuff error at bit %d" % n)
                run, last = 1, v
                continue
            if self.lost_at is None and len(bits) <= 12 and self.node == 1 and v == 0:
                self.lost_at = n - 1                              # arbitration lost: receiver from now on
                self._set(1)
            bits.append(v)
            run, last = (run + 1, v) if v == last else (1, v)
            if len(bits) == 19:
                need = 19 + 8 * int("".join(map(str, bits[15:19])), 2) + 15
        ident = int("".join(map(str, bits[1:12])), 2)
        dlc = int("".join(map(str, bits[15:19])), 2)
        data = [int("".join(map(str, bits[19 + 8 * k:27 + 8 * k])), 2) for k in range(dlc)]
        self.frame = (ident, data, int("".join(map(str, bits[-15:])), 2) == can_crc15(bits[:-15]))
        await at(n * T)                                           # CRC delimiter
        self._set(1)
        await at((n + 1) * T)                                     # ACK slot
        self._set(0 if self.lost_at is not None else 1)
        await at((n + 2) * T)
        self._set(1)
        for k in range(8):                                        # ACK delimiter and EOF: chip TX recessive
            await at((n + 2 + k) * T + 0.75 * T)
            self.samples.append((b.line(self.tx), 1, b.line(self.tx)))
        self.done = True


class Par8Camera:
    """Camera-style source: D0..D7 on engine pins 0-7, a free-running pixel clock and a line-valid signal.
    Data changes on the falling PCLK edge and is stable around the rising edge. HSYNC rises on a falling edge
    before the first pixel and falls on the falling edge after the last one, so it is low at the next rise."""

    def __init__(self, bus, pclk, hsync, period_ns):
        self.bus, self.pclk, self.hsync, self.half = bus, pclk, hsync, period_ns // 2
        self.lines = []
        self.queue = []
        self.done = cocotb.triggers.Event()
        self.bus.drive(pclk, 0)
        self.bus.drive(hsync, 0)
        for p in range(8):
            self.bus.drive(p, 0)
        self.task = cocotb.start_soon(self._run())

    def send_line(self, pixels, gap_clocks):
        self.queue.append((list(pixels), gap_clocks))

    def _data(self, v):
        for p in range(8):
            self.bus.drive(p, (v >> p) & 1)

    async def _cycle(self):
        await Timer(self.half, unit="ns")
        self.bus.drive(self.pclk, 1)              # rising edge: the chip samples
        await Timer(self.half, unit="ns")
        self.bus.drive(self.pclk, 0)              # falling edge: data and HSYNC may change

    async def _run(self):
        while True:
            if not self.queue:
                await self._cycle()
                continue
            pixels, gap = self.queue.pop(0)
            for v in pixels:
                self.bus.drive(self.hsync, 1)
                self._data(v)
                await self._cycle()
            self.bus.drive(self.hsync, 0)
            self._data(0xA5)                      # junk on the bus between lines
            self.lines.append(pixels)
            for _ in range(gap):
                await self._cycle()
            if not self.queue:
                self.done.set()

    def stop(self):
        self.task.cancel()


class Par8ReadyDevice:
    """Write-only 8-bit bus device with a READY output. It latches D0..D7 on the rising edge of WR (while CS is
    low), then drops READY for a busy time chosen per byte and raises it again. Errors: WR falling while READY
    is low, data changing while WR is low. waited: bytes where the writer held its data until READY rose."""

    def __init__(self, bus, wr, cs, ready, busy_ns):
        self.bus, self.wr, self.cs, self.ready = bus, wr, cs, ready
        self.busy = list(busy_ns)
        self.got, self.errors = [], []
        self.waited = 0
        self.t_ready = 0
        self.bus.drive(ready, 1)
        self.task = cocotb.start_soon(self._run())

    def data(self):
        v = 0
        for p in range(8):
            v |= self.bus.line(p) << p
        return v

    async def _run(self):
        b = self.bus
        while True:
            await wait_level(b, self.wr, 1)
            await wait_level(b, self.wr, 0)
            if b.line(self.cs):
                continue
            now = cocotb.utils.get_sim_time("ns")
            if b.ui_drive.get(self.ready, 1) == 0:
                self.errors.append("WR fell while READY was low at %d ns" % now)
            if self.t_ready and now - self.t_ready < 300:
                self.waited += 1
            v = self.data()
            while b.line(self.wr) == 0:
                if self.data() != v:
                    self.errors.append("data changed while WR was low at %d ns" % cocotb.utils.get_sim_time("ns"))
                    break
                await Timer(10, unit="ns")
            self.got.append(v)
            t = self.busy[(len(self.got) - 1) % len(self.busy)]
            if t:
                b.drive(self.ready, 0)
                await Timer(t, unit="ns")
                b.drive(self.ready, 1)
                self.t_ready = cocotb.utils.get_sim_time("ns")

    def stop(self):
        self.task.cancel()


def swd_request(apndp, rnw, addr):
    """8-bit SWD request, bit 0 first: start, APnDP, RnW, A2, A3, parity, stop, park."""
    a2, a3 = (addr >> 2) & 1, (addr >> 3) & 1
    bits = [1, apndp, rnw, a2, a3, apndp ^ rnw ^ a2 ^ a3, 0, 1]
    return sum(b << i for i, b in enumerate(bits))


def parity32(v):
    return bin(v & 0xFFFFFFFF).count("1") & 1


class SwdTarget:
    """SW-DP target model. On every rising SWCLK edge it samples SWDIO, or, when it owns the line, drives the next
    bit right after the edge. It checks the request (start, parity, stop, park) and the write-data parity, answers
    ACK OK, and holds DP registers: DPIDR (0x0, read only) and a read/write register at 0x8.
    errors: protocol errors and bus fights. log: (op, addr, data) of every transfer it accepted."""

    def __init__(self, bus, clk, dio, dpidr=0x2BA01477):
        self.bus, self.clk, self.dio = bus, clk, dio
        self.regs = {0x0: dpidr, 0x8: 0}
        self.errors, self.log = [], []
        self.task = cocotb.start_soon(self._run())

    async def _rise(self):
        await wait_level(self.bus, self.clk, 0)
        await wait_level(self.bus, self.clk, 1)

    def _chip_drives(self):
        return (to_int(self.bus.dut.uio_oe) >> self.dio) & 1

    def _drive(self, v):
        if self._chip_drives():
            self.errors.append("bus fight on SWDIO at %d ns" % cocotb.utils.get_sim_time("ns"))
        self.bus.drive(self.dio, v)

    def _release(self):
        self.bus.model_drive.pop(self.dio, None)
        self.bus._update()

    async def _run(self):
        b = self.bus
        while True:
            await self._rise()
            if b.line(self.dio) != 1:                     # wait for a start bit
                continue
            req = [1]
            for _ in range(7):
                await self._rise()
                req.append(b.line(self.dio))
            apndp, rnw, a2, a3, par, stop, park = req[1:]
            addr = (a3 << 3) | (a2 << 2)
            if par != apndp ^ rnw ^ a2 ^ a3 or stop != 0 or park != 1:
                self.errors.append("bad request %s" % req)
                continue
            await self._rise()                            # turnaround
            for bit in (1, 0, 0):                         # ACK OK, first bit first
                await self._rise()
                self._drive(bit)
            if rnw:
                v = self.regs.get(addr, 0)
                for k in range(32):
                    await self._rise()
                    self._drive((v >> k) & 1)
                await self._rise()
                self._drive(parity32(v))
                await self._rise()                        # turnaround: give the line back
                self._release()
                self.log.append(("read", addr, v))
            else:
                await self._rise()                        # turnaround
                self._release()
                v = 0
                for k in range(32):
                    await self._rise()
                    v |= b.line(self.dio) << k
                await self._rise()
                if b.line(self.dio) != parity32(v):
                    self.errors.append("write parity error for 0x%08X" % v)
                elif addr == 0x0:
                    self.errors.append("write to read-only DPIDR")
                else:
                    self.regs[addr] = v
                self.log.append(("write", addr, v))

    def stop(self):
        self.task.cancel()
        self._release()


def crc8_maxim(data):
    """Dallas/Maxim 1-Wire CRC-8 (x^8 + x^5 + x^4 + 1, reflected 0x8C)."""
    c = 0
    for b in data:
        for _ in range(8):
            mix = (c ^ b) & 1
            c >>= 1
            if mix:
                c ^= 0x8C
            b >>= 1
    return c


class OneWireDevice:
    """1-Wire slave at standard speed, a DS18B20-like scratchpad. It times every low pulse on the open-drain
    line: 480 us or more is a reset (answered with a 120 us presence pulse 30 us after the release when present),
    1 to 15 us starts a write-1 or read slot, 60 to 120 us is a write 0. It samples writes 30 us into the slot and
    holds the line low until 30 us for a 0 it sends. Commands: 0xCC skip ROM, 0x4E write scratchpad (3 bytes),
    0xBE read scratchpad (9 bytes, last one the CRC). errors: timing and protocol errors."""

    def __init__(self, bus, pin, present=True):
        self.bus, self.pin, self.present = bus, pin, present
        self.scratch = [0x50, 0x05, 0x4B, 0x46, 0x7F, 0xFF, 0x0C, 0x10]
        self.errors, self.got = [], []
        self.tx = []
        self.task = cocotb.start_soon(self._run())

    def now(self):
        return cocotb.utils.get_sim_time("ns")

    def pad(self):
        return self.scratch + [crc8_maxim(self.scratch)]

    async def _byte_in(self):
        v = 0
        for k in range(8):
            v |= (await self._slot(None)) << k
        return v

    async def _slot(self, send):
        """One time slot. send: None to receive a bit, else the bit to send. Returns the received bit."""
        b = self.bus
        await wait_level(b, self.pin, 0)
        t0 = self.now()
        if send == 0:
            b.pull_low(self.pin, True)
            await Timer(30_000, unit="ns")
            b.pull_low(self.pin, False)
            await wait_level(b, self.pin, 1)
            low = self.now() - t0
            bit = 0
        else:
            t_rise = None
            while self.now() - t0 < 30_000:               # time the controller's low pulse
                await Timer(10, unit="ns")
                if t_rise is None and b.line(self.pin) == 1:
                    t_rise = self.now()
            bit = b.line(self.pin) if send is None else send   # sample 30 us into the slot
            if t_rise is None:
                await wait_level(b, self.pin, 1)
                t_rise = self.now()
            low = t_rise - t0
        if send is None and not (1000 <= low <= 15_000 or 60_000 <= low <= 120_000):
            self.errors.append("write slot with a %d ns low pulse" % low)
        if send is not None and not 1000 <= low <= 15_000 + (30_000 if send == 0 else 0):
            self.errors.append("read slot with a %d ns low pulse" % low)
        if 400_000 <= low:
            raise _Reset()
        return bit

    async def _run(self):
        b = self.bus
        while True:
            await wait_level(b, self.pin, 0)
            t0 = self.now()
            await wait_level(b, self.pin, 1)
            low = self.now() - t0
            if low < 480_000:
                continue                                  # not a reset: ignore until the next reset
            while True:
                try:
                    await self._transaction()
                    break
                except _Reset:
                    continue

    async def _transaction(self):
        b = self.bus
        if self.present:
            await Timer(30_000, unit="ns")
            b.pull_low(self.pin, True)
            await Timer(120_000, unit="ns")
            b.pull_low(self.pin, False)
        else:
            return
        rom = await self._byte_in()
        if rom != 0xCC:
            self.errors.append("ROM command 0x%02X, expected 0xCC" % rom)
            return
        fn = await self._byte_in()
        if fn == 0x4E:
            vals = [await self._byte_in() for _ in range(3)]
            self.scratch[2:5] = vals
            self.got.append(vals)
        elif fn == 0xBE:
            for v in self.pad():
                for k in range(8):
                    await self._slot((v >> k) & 1)
        else:
            self.errors.append("function command 0x%02X" % fn)

    def stop(self):
        self.task.cancel()
        self.bus.pull_low(self.pin, False)


class _Reset(Exception):
    pass


class Ps2Device:
    """PS/2 keyboard on open-drain CLK and DATA. It sends queued scancode frames, and accepts host commands:
    it checks the inhibit time (at least 100 us), the request to send, the odd parity and the stop bit, then
    clocks in the frame and drives the ACK bit. Replies: 0xFF reset -> 0xFA 0xAA, 0xED set LEDs -> 0xFA, then
    the LED byte -> 0xFA. errors: protocol and timing errors. cmds: every byte received from the host."""

    HALF_NS = 30_000                                    # 16.7 kHz clock

    def __init__(self, bus, data, clk):
        self.bus, self.data, self.clk = bus, data, clk
        self.queue, self.cmds, self.errors = [], [], []
        self.leds = None
        self._want_leds = False
        self._low_since = None                          # when the host last pulled CLK low
        self.task = cocotb.start_soon(self._run())
        self.watch = cocotb.start_soon(self._watch_clk())

    async def _watch_clk(self):
        while True:
            host_low = self.bus.line(self.clk) == 0 and self.clk not in self.bus.model_low
            if host_low and self._low_since is None:
                self._low_since = cocotb.utils.get_sim_time("ns")
            elif not host_low:
                self._low_since = None
            await Timer(500, unit="ns")

    def send(self, byte, bad_parity=False):
        self.queue.append((byte, bad_parity))

    def stop(self):
        self.task.cancel()
        self.watch.cancel()
        self.bus.pull_low(self.data, False)
        self.bus.pull_low(self.clk, False)

    def _set(self, pin, v):
        self.bus.pull_low(pin, v == 0)

    async def _pulse(self):
        self._set(self.clk, 0)
        await Timer(self.HALF_NS, unit="ns")
        self._set(self.clk, 1)

    async def _send_frame(self, byte, bad_parity):
        parity = 1 ^ (bin(byte).count("1") & 1) ^ int(bad_parity)
        for bit in [0] + [(byte >> k) & 1 for k in range(8)] + [parity, 1]:
            self._set(self.data, bit)
            await Timer(self.HALF_NS // 2, unit="ns")
            await self._pulse()
            await Timer(self.HALF_NS // 2, unit="ns")
        self._set(self.data, 1)
        await Timer(2 * self.HALF_NS, unit="ns")

    async def _receive(self):
        bits = []
        for _ in range(10):                             # 8 data, parity, stop: sampled on the rising edge
            await Timer(self.HALF_NS // 2, unit="ns")
            await self._pulse()
            bits.append(self.bus.line(self.data))
            await Timer(self.HALF_NS // 2, unit="ns")
        byte = sum(b << k for k, b in enumerate(bits[:8]))
        if bits[8] != 1 ^ (bin(byte).count("1") & 1):
            self.errors.append("bad parity on host byte 0x%02X" % byte)
        if bits[9] != 1:
            self.errors.append("missing stop bit on host byte 0x%02X" % byte)
        self._set(self.data, 0)                         # ACK
        await Timer(self.HALF_NS // 2, unit="ns")
        await self._pulse()
        await Timer(self.HALF_NS // 2, unit="ns")
        self._set(self.data, 1)
        await Timer(2 * self.HALF_NS, unit="ns")
        return byte

    async def _run(self):
        b = self.bus
        while True:
            if b.line(self.clk) == 0:                   # the host inhibits
                t0 = self._low_since or cocotb.utils.get_sim_time("ns")
                await wait_level(b, self.clk, 1)
                low_ns = cocotb.utils.get_sim_time("ns") - t0
                if b.line(self.data) != 0:
                    continue                            # inhibit only, no request to send
                if low_ns < 100_000:
                    self.errors.append("inhibit only %d ns before the request to send" % low_ns)
                byte = await self._receive()
                self.cmds.append(byte)
                if self._want_leds:
                    self.leds, self._want_leds = byte, False
                    self.queue.insert(0, (0xFA, False))
                elif byte == 0xFF:
                    self.queue[:0] = [(0xFA, False), (0xAA, False)]
                elif byte == 0xED:
                    self._want_leds = True
                    self.queue.insert(0, (0xFA, False))
                else:
                    self.queue.insert(0, (0xFE, False))  # resend: unknown command
            elif self.queue and b.line(self.data) == 1:
                await Timer(50_000, unit="ns")          # idle time before a frame
                if b.line(self.clk) == 1:
                    await self._send_frame(*self.queue.pop(0))
            else:
                await Timer(1_000, unit="ns")
