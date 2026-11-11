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
