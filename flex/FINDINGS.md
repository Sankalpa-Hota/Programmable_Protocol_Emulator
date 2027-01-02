# What the probe programs say about the chip

The 12 probe protocols (DRAW.md) were written against the RTL of commit 7e024d7. All 12 run on it, in 5 to
44 of the 64 program words. So the instruction set is general; the limits are around it. The last column is
the change planned for this RTL revision.

| # | Limit | Seen in | Change |
|---|---|---|---|
| F1 | 64 words per engine. One role of one protocol already takes 44. A device that must parse, decide and answer does not fit. | SWIM (44), I2C controller (44), USB device role | 256 x 16 memory per engine (same macro width, 54 um taller); far jump, call and return |
| F2 | No data memory unless the partner engine is stopped. A device that holds registers (EEPROM, sensor) must ask the host during a transfer. | I2C target, SPI flash role, SWIM target | MEM instructions on the engine's own memory while it runs |
| F3 | No arithmetic. Adding 1 takes three words; a pulse length can only be sent to the host, not judged. | quadrature, ISO 7816, SENT | ADD, SUB, AND, OR, XOR and less-than on X and Y |
| F4 | A WAIT can hang for ever: there is no time-out. | HDQ, SWIM, ISO 7816 with no device | event vector can fire when the cycle timer reaches Y |
| F5 | The cycle timer stops at 65,535 clocks (1.3 ms). Infrared marks last 9 ms. | infrared NEC | the timer can count ticks |
| F6 | Two engines cannot share an open-drain line: the higher engine's release hides the other's low. | SWIM entry sequence, bus watchers | several owners of a pin combine as a wired AND |
| F7 | A flag or an abort inside a stuffed stream is invisible to the line coder, so HDLC had to destuff in software. | HDLC | event vector can fire on a stuffing violation |
| F8 | A clock from outside is followed with WAIT instructions, 6 or more ticks per bit. The SPI target stops at f/24. | HDLC, SPI target | the tick can come from the edges of a pin: one instruction per outside clock edge |
| F9 | Restart drives every owned pin, low, until the first instruction. On a live open-drain bus that is a false START. The model hid it; the chip-level run of the I2C device showed it. | I2C device | OUTCFG bit 10: restart releases the pins |
| F10 | The host learns only "full" or "empty", so it must poll once per word (480 clocks at SCK = clock / 8). I2S and HDLC at 1 Mbit/s, which the engine handles, fail through the real host port. | I2S, HDLC on the chip | Registers 6 and 7 give the number of words in every FIFO: one poll, then a burst |
| F11 | An engine can wait for a shared flag but not look at the flags, so it cannot watch for two things. | USB device | `mov x, irq` |

F8 together with the existing clock recovery gives an engine three time bases: its own divider, the edges
of the data line, or a clock wire.

The hardest role so far is the low-speed USB device (`programs/usb_device_rx.pasm`, `usb_device_tx.pasm`): two
engines check address, endpoint, CRC5 and CRC16, answer ACK, NAK or data, and send a packet again from memory
when the host did not acknowledge it. The host of the chip has no part in the timing. The answer starts 3 to 5.7
bit times after a packet (the bus allows 7.5), with the USB host's clock up to 1.5 % off either way.

# What the held-out programs say about the chip

The 40 held-out protocols were drawn before the RTL was changed and written after it was frozen (DRAW.md). All 40 run,
on the cycle-exact model and on the RTL of the whole chip, and the RTL did not have to change: the logic is that
of the freeze (only two comments were corrected since, see DRAW.md). Each needs one engine (IrDA uses one per direction), so other protocols can run beside it.
The programs are in `programs/`, the outside devices and the checks in `heldout.py`:

    python3 flex/heldout.py                # model, a few seconds
    python3 flex/on_rtl.py heldout         # RTL of the chip, through its host SPI port

| Protocol | Instructions |
|---|---|
| 8080 bus peripheral, 400 ns strobes | 42 |
| ARINC 429 receive, bad words left out | 36 |
| AVR in-system programmer | 23 |
| BiSS-C encoder, 2.5 MHz | 16 |
| DALI transmit | 15 |
| DCC track signal | 44 |
| DHT22 humidity sensor | 19 |
| DShot600 transmit | 29 |
| EM4100 125 kHz tag | 40 |
| FlexRay frame, 10 Mbit/s | 37 |
| HD44780 display, 4-bit bus | 16 |
| HDMI-CEC follower | 34 |
| HX711 weighing scale | 7 |
| I2S receive, 1.56 MHz, one lost clock | 13 |
| IEEE 488 listener | 30 |
| Infrared NEC transmit | 31 |
| Infrared RC5 transmit | 25 |
| Infrared RC6 receive, remotes 3 % off | 31 |
| Infrared SIRC transmit, three frames | 34 |
| IrDA SIR, 115.2 kbit/s, both ways | 18+16 |
| LIN responder, 19.2 kbit/s, 1.5 % off | 65 |
| MDIO controller, 2.5 MHz | 28 |
| Microwire EEPROM 93C46 | 24 |
| MIDI receive with running status | 21 |
| MIL-STD-1553B remote terminal | 98 |
| Modbus RTU server, 19.2 kbit/s | 113 |
| NES gamepad | 27 |
| PDM microphone with sinc2 decimation | 19 |
| Quad SPI flash, 6 MHz x 4 | 17 |
| S/PDIF transmit, 48 kHz at 49.152 MHz | 60 |
| SBUS receive, 16 channels | 27 |
| SD card in SPI mode, block read with CRC | 31 |
| Servo pulses, four channels | 25 |
| SMBus with packet error check | 48 |
| SSI encoder, 13 bits, Gray to binary | 13 |
| Stepper step and direction ramp | 50 |
| TDM audio transmit, 4 x 16 bit, 48.8 kHz | 5 |
| TM1637 LED display | 19 |
| Wiegand reader, 26, 34 and 32 bits | 23 |
| Z80 bus memory with WAIT, 2.5 MHz | 37 |

Half of the programs have 27 instructions or fewer. Three have more than 64 (LIN, MIL-STD-1553B, Modbus) and would not
have fitted the first version of the chip. The outside devices are models written from the bus rules, not real parts.
As a second opinion the pins of 24 of the cases were given to the protocol decoders of the sigrok project, which read
the same data. They also pointed at two small margins in the programs, now corrected: the CEC acknowledge was 5 us
longer than the 1.7 ms allowed, and the Microwire chip select fell together with the clock.
Protocols with bit times of 50 us and more are simulated with a 5 MHz chip clock to keep the runs short; the divider
reaches the same bit times at 50 MHz.

What the programs do not cover, or could only do with help:

| Protocol | Limit | Reason |
|---|---|---|
| Z80 memory | 4 bytes, a Z80 at 2.5 MHz | the chip has 5 free input pins beside the 8 data pins; the engine needs up to 15 clocks to pull WAIT low |
| IEEE 488 | listener only, no IFC, SRQ or serial poll | pins |
| FlexRay | sending only, the host makes the CRCs | the CRC unit can only start from a 16-bit value or all ones; FlexRay starts its CRC24 from 0xFEDCBA |
| SD card | the host makes the CRC7 of the commands | one CRC polynomial per engine, used for the CRC16 of the data |
| SBUS | parity bit not checked | the frame has a fixed header and a fail-safe flag, the program leaves it to them |
| S/PDIF | 48 kHz needs a 49.152 MHz chip clock | 16 whole clocks per bit; at 50 MHz the rate is 48.8 kHz |
| HDMI-CEC | broadcast messages are not taken | left out of the program |

Things that cost instructions and would be the next changes to the instruction set: a third counter (programs count in
the ISR, in memory or by the OSR shift count), a shift by more than one place, and a 16-bit constant.
