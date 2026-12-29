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
