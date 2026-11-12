# 05 CRC unit

Every PEMU engine has its own CRC unit: a 32-bit shift register with feedback that computes a cyclic redundancy check over the bits the engine sends or receives, one bit per clock, while the program keeps running. This document explains what a CRC is from zero, how the unit is built, how it decides its own width from the polynomial, how it handles CRC5, CRC16, CRC32 and the MSB-first CAN CRC, and how it was verified against a published check value. How OUT and IN feed bits to it is in 04 Shift registers and FIFOs; the stall model is in 03 Engine microarchitecture.

## 1. What a CRC is

When bits travel over a wire, some may flip. A **CRC** (cyclic redundancy check) is a short checksum, for example 16 bits, computed from all the bits of a message and sent after them. The receiver computes the same CRC over the bits it received; if its result does not match, the message was damaged. Unlike a simple sum, a CRC catches every single-bit error, every burst error shorter than the CRC, and almost all other errors.

**The idea, with numbers.** Treat the message bits as a long binary number. Divide it by a fixed binary number called the **polynomial**, using division in which subtraction is replaced by XOR (no carries or borrows). The **remainder** of that division is the CRC. Example with the tiny polynomial 1011 (a 3-bit CRC) and the message 1101, with three 0 bits appended for the remainder:

```
1101000          message followed by 3 zeros
1011             XOR the polynomial under the leading 1
-------
 110000
 1011
 ------
  11100
  1011
  -----
   1010
   1011
   ----
    001          remainder = CRC = 001
```

The sender transmits 1101 followed by 001. Real protocols use longer polynomials (USB data packets use 16 bits, Ethernet 32 bits), an initial value of all ones instead of zeros (so leading zero bits are not invisible), and often invert the final result.

**In hardware** this division is done one bit at a time by a **linear feedback shift register (LFSR)**: a shift register whose input is XORed with the bit that falls out of it, and that feedback is XORed into the positions where the polynomial has a 1. After the last message bit, the register holds the remainder. Each message bit costs one shift.

**Where PEMU uses it.** USB (CRC5 on tokens, CRC16 on data), Ethernet (CRC32), CAN (CRC15), SD cards, Modbus, SMBus and many sensor protocols all end their frames with a CRC. Computing it in a program would cost several instructions per bit; the unit removes that work completely.

## 2. Where it sits

```hflow
OUT (crc_on_out or out crc) | bits in wire order -n bits-> CRC unit | crc, crc_buf, crc_n | you
IN (crc_on_in) | bits as received -n bits-> CRC unit | 1 bit per clock -read-> IN crc, MOV x, crc | low 16 bits to the program
MOV crc, src | write, init -init-> CRC unit | masked to the width -read-> CRC_LO, CRC_HI registers | host reads all 32 bits
```

| Who | How it uses the CRC unit |
|---|---|
| `OUT` | with `CRC_ON_OUT` (SHIFTCFG bit 12) every OUT also feeds its n bits, in the order they leave on the wire; `out crc, n` feeds bits without touching pins |
| `IN` | with `CRC_ON_IN` (SHIFTCFG bit 13) every IN also feeds its n bits |
| `MOV crc, src` | writes the register (initial value); `mov crc, ~null` writes all ones |
| `IN crc, n`, `MOV dst, crc` | read the low 16 bits |
| host | `POLY_LO` / `POLY_HI` set the polynomial; `CRC_LO` / `CRC_HI` read all 32 bits (through `pemu_slice`) |

## 3. How it works: the reflected LFSR

PEMU uses the **reflected** (LSB-first) form, which is the form most serial protocols define, because they send the least significant bit first. For each input bit b:

```
feedback = crc[0] XOR b
crc      = (crc >> 1) XOR (feedback ? POLY : 0)
```

The register shifts toward bit 0. The bit that falls out (bit 0) is XORed with the incoming data bit; if the result is 1, the polynomial is XORed into the shifted register. In reflected form the polynomial is written bit-reversed: for USB CRC5, the textbook polynomial x^5 + x^2 + 1 is 0b00101 (without its top term), and reversed over 5 bits it is 0b10100 = **0x14**.

### Circuit: the CRC5 example

With POLY = 0x14, only bits 4 and 2 receive the feedback. Bit 4 has nothing above it, so it simply takes the feedback; bit 2 takes bit 3 XOR the feedback; the other bits just shift:

```schemdraw
def box(cx, cy, w, h, text, fs=10):
    p = [elm.IcPin(name='', side='left', anchorname='L'), elm.IcPin(name='', side='right', anchorname='R')]
    return d.add(elm.Ic(pins=p, size=(w, h), leadlen=0).right().at((cx, cy)).anchor('center').label(text, 'center', fontsize=fs))
b4 = box(2.0, 0, 1.2, 1.0, 'bit 4')
b3 = box(4.2, 0, 1.2, 1.0, 'bit 3')
d.add(elm.Line().at(b4.R).to(b3.L))
x2 = d.add(logic.Xor().right().at((8.2, 0)).anchor('out'))
d.add(elm.Line().at(b3.R).tox(x2.in2[0] - 0.4))
d.add(elm.Line().toy(x2.in2[1]))
d.add(elm.Line().to(x2.in2))
b2 = box(9.6, 0, 1.2, 1.0, 'bit 2')
d.add(elm.Line().at(x2.out).to(b2.L))
b1 = box(11.8, 0, 1.2, 1.0, 'bit 1')
d.add(elm.Line().at(b2.R).to(b1.L))
b0 = box(14.0, 0, 1.2, 1.0, 'bit 0')
d.add(elm.Line().at(b1.R).to(b0.L))
d.add(elm.Line().at(b0.R).right(0.6))
x1 = d.add(logic.Xor().right().anchor('in1'))
d.add(elm.Line().at(x1.in2).left(0.3))
d.add(elm.Line().down(1.0))
d.add(elm.Dot(open=True).label('data bit in', 'bottom'))
d.add(elm.Line().at(x1.out).right(0.6))
d.add(elm.Dot().label('feedback', 'right'))
d.add(elm.Line().toy(2.0))
d.add(elm.Line().tox(0.6))
d.add(elm.Line().toy(0))
d.add(elm.Line().to(b4.L))
d.add(elm.Dot().at((x2.in1[0] - 0.4, 2.0)))
d.add(elm.Line().toy(x2.in1[1]))
d.add(elm.Line().to(x2.in1))
```

Each box is one flip-flop, all clocked together. The PEMU hardware is the general version of this drawing: because POLY is a register, not wiring, every one of the 32 bits has an XOR with "feedback AND POLY[k]" in front of it, so any polynomial up to 32 bits works without changing the circuit:

```
crc_step = ((crc >> 1) ^ ((crc[0] ^ crc_buf[0]) ? poly : 32'd0)) & crc_mask;
```

### One bit per clock, and when the engine waits for it

An `OUT 8` with the CRC enabled hands 8 bits to the CRC unit at once, but the unit processes them one per system clock. So the unit has a small input buffer:

| Register | Meaning |
|---|---|
| `crc` (32 bits) | the CRC value |
| `crc_buf` (16 bits) | bits still to be processed, next bit in bit 0 |
| `crc_n` (5 bits) | how many bits are still in `crc_buf`; the unit is **busy** while it is not 0 |

When an instruction that feeds the CRC completes, `crc_buf` and `crc_n` are loaded with its n bits (in wire order). On each following clock the unit performs one `crc_step`, shifts `crc_buf` right and counts `crc_n` down. The steps run on every clock, independent of the engine's ticks, of delays, of stalls and even of a pin-event jump, so no fed bit is ever lost.

**The stall rule:** an instruction stalls while the CRC unit is busy if it feeds the CRC (`OUT` or `IN` with feeding enabled, `out crc`), reads it (`IN crc`, `MOV dst, crc`) or writes it (`MOV crc, src`). Anything else runs in parallel. So a program can never read a half-updated CRC or overwrite bits that are still being processed.

When does it matter? n bits need n clocks. If the engine ticks every `CLKDIV + 1` clocks, the CRC is idle again before the next feeding instruction as soon as the time between them is at least n clocks. A UART at 115200 baud (`CLKDIV = 53`, 54 clocks per tick) never stalls; a program running at `CLKDIV = 0` that feeds 8 bits per instruction does.

### Waveform

From `tb/03_engine/logs/test_crc16_usb_s1_wave.txt`, log cycles 13 to 33 (shown as 0 to 20), `CLKDIV = 0`, POLY = 0xA001 (CRC-16/USB). In cycle 0 `mov crc, ~null` sets the CRC to 0xFFFF (only 16 bits: section 4). In cycle 2 `out null, 8` autopulls the byte "1" (0x31) and loads it into the CRC unit (`crc_n` = 8). From cycle 3 the unit takes one bit per clock: the first bit of 0x31 (LSB first) is 1, and `0xFFFF` has bit 0 = 1, so the feedback is 0 and the register just shifts to 0x7FFF; the next bit is 0, the feedback is 1, so the result is `(0x7FFF >> 1) ^ 0xA001` = 0x9FFE. Meanwhile the JMP (cycle 3) runs, and the next OUT stalls from cycle 4 to cycle 10. In cycle 11 the unit is idle and the next byte ("2") is loaded.

```wave
clk         | ppppppppppppppppppppp
pc          | ====.......==.......= | 01 02 03 02 03 02 03
stall       | 000011111110011111110
crc_n       | =.=================== | 0 8 7 6 5 4 3 2 1 0 8 7 6 5 4 3 2 1 0 8
crc         | =..========.========. | ffff 7fff 9ffe 4fff 87fe e3fe d1fe 68ff 947e 4a3f 251f b28e 5947 2ca3 1651 ab29 f595
```

The same 8 values for the first byte (0x7FFF, 0x9FFE, 0x4FFF, 0x87FE, 0xE3FE, 0xD1FE, 0x68FF, 0x947E) come out of a plain Python loop of the textbook bitwise CRC-16/USB algorithm, so the hardware matches the definition bit by bit, not only at the end.

## 4. Width taken from the polynomial (mask smear)

### The problem (issue I2)

The CRC register is 32 bits, but most CRCs are shorter. A 16-bit CRC must behave like a 16-bit register: bits 31 to 16 must stay 0. They did not. `mov crc, ~null` set all 32 bits to 1, and on the first step bit 16 shifted down into bit 15 and corrupted the result. CRC-16/USB of the ASCII string "123456789" came out as 0xB4D3 instead of the published check value 0xB4C8. The RTL and the reference model agreed with each other (both had the same gap in the specification), so only the outside reference in `test_crc16_usb` caught it.

### The fix: derive the width from POLY

In reflected form, the top set bit of POLY is always bit (width - 1): the x^0 term of every CRC polynomial is 1, and it lands at the top after the reversal. So the width is already in POLY. The hardware **smears** that top bit to the right, which gives a mask of ones over exactly the CRC's bits:

```
crc_mask = poly | (poly >> 1) | (poly >> 2) | ... | (poly >> 31);
```

In gates this is a **suffix OR**: bit i of the mask is the OR of POLY bits 31 down to i. The RTL builds it as a chain, `crc_mask[31] = poly[31]` and `crc_mask[i] = crc_mask[i + 1] | poly[i]`: 31 two-input OR gates. The literal formula above asks the synthesis tool for 32 shifted copies ORed together (up to 32 inputs per bit), which it may not fully share. The chain is long (31 gates) but POLY is configuration that changes only when the host writes it, so the depth never matters for timing.

Every CRC step and every `MOV crc` write is ANDed with `crc_mask`, so bits above the width are always 0.

| CRC | Textbook polynomial | POLY (reflected) | `crc_mask` | Width |
|---|---|---|---|---|
| USB CRC5 | 0x05 (x^5 + x^2 + 1) | 0x00000014 | 0x0000001F | 5 |
| CAN CRC15 | 0x4599 | 0x00004CD1 | 0x00007FFF | 15 |
| USB CRC16 | 0x8005 | 0x0000A001 | 0x0000FFFF | 16 |
| Ethernet CRC32 | 0x04C11DB7 | 0xEDB88320 | 0xFFFFFFFF | 32 |

So one instruction, `mov crc, ~null`, initialises every one of these correctly (0x1F, 0x7FFF, 0xFFFF, 0xFFFFFFFF), and no width register exists that could be set wrong.

| Option | Cost or problem |
|---|---|
| A separate CRC width register | One more register to program and to get wrong; it must agree with POLY. |
| Programs clear the upper bits by hand | Two more instructions per frame and an easy mistake. |
| Fixed CRC16 and CRC32 modes | Less general: CRC5, CRC7, CRC8, CRC15 would not fit. |
| **Mask derived from POLY (chosen)** | A chain of about 31 OR gates per engine; it cannot be misconfigured. |

The general lesson from the issue log: when a register is wider than the value it holds, ask what the unused bits do on every operation; shifts move unused bits into used ones.

## 5. MSB-first CRCs such as CAN: same register, mirror image

Some protocols define their CRC MSB first and not reflected, CAN being the best-known. The unit only has the reflected form, but it still computes them, for a simple reason: a normal (MSB-first) LFSR and a reflected LFSR are the same circuit drawn in mirror image. If the bits are fed **in the order they travel on the wire** and the polynomial is bit-reversed, the reflected register holds the textbook CRC **bit-reversed**.

The engine already feeds bits in wire order: for an MSB-first `OUT` it reverses the shifted-out bits before handing them to the CRC unit (`wire_bits`, see 04 Shift registers and FIFOs, section 6). So for CAN: set POLY = 0x4CD1 (0x4599 reversed over 15 bits), initial value 0, feed the frame bits as they are sent. Then:

- to **send** the CRC, which CAN transmits MSB first: the textbook bit 14 is the reflected register's bit 0, so the program moves the CRC into the OSR and shifts it out **LSB first**, 15 bits, with no reversal;
- to **compare** with a textbook value, reverse 15 bits. For the standard test string "123456789" fed MSB first, the reflected register ends at 0x3CD0; reversed over 15 bits that is 0x059E, the published CRC-15/CAN check value.

The CAN numbers above, and the CRC5 (0x19) and CRC32 (0xCBF43926) check values of "123456789", were computed with the unit's step equation in Python for this document; they match the published catalogue values. They were not run on the RTL bench, which checks CRC-16/USB against its published value and all polynomials against the reference model. One caution: a CRC whose initial value is not all zeros or all ones must have that initial value bit-reversed too.

The planted bug `BUG_CRC_MSB_ORDER` feeds MSB-first OUT bits to the CRC in register order instead of wire order; it is caught by `test_random` (first mismatch: cycle 1043, `crc_buf` got 0x8000 expected 0x1).

## 6. Why one bit per clock

| Option | Cost or problem |
|---|---|
| CRC in software (a program loop per bit) | Several instructions per bit; most protocols could not keep their bit rate. |
| A parallel CRC (n bits per clock) | With a programmable polynomial, n steps must be chained in one clock: about n copies of the 32-bit step logic and a long XOR path. |
| A bit per tick instead of per clock | At slow tick rates the CRC would fall behind the data, and every program would have to wait n ticks after each OUT. |
| **One bit per system clock, with a small buffer and a busy stall (chosen)** | One copy of the step logic. The unit finishes n bits in n clocks, which is invisible unless an engine ticks almost every clock. Measured cost of the whole unit: 4,622 um^2 per engine (ablation `no_crc`: 61,939 against 66,561 um^2, `reports/synth/ablation/results.txt`), about 7 % of an engine. |

The RP2040 PIO has no CRC hardware at all; PEMU's per-engine unit with a programmable polynomial is one of the features listed in 02 Design decisions, D12.

## 7. How it was verified

**Outside reference:** `test_crc16_usb` (`tb/03_engine`) runs this program with POLY = 0xA001, `CRC_ON_OUT`, autopull with threshold 8, shift right:

```
mov crc, ~null      ; init all ones
ldi x, 8
b: out null, 8      ; each byte goes to the CRC, LSB first
jmp x-- b
mov isr, ~crc       ; stalls until the CRC unit is idle; final XOR
push
end: jmp end
```

and the host pushes "123456789". The pushed result must be **0xB4C8**, the published CRC-16/USB check value; the bench also asserts that its own bitwise reference function gives 0xB4C8. The final CRC register in the log is 0x4B37, whose inverse is 0xB4C8. This test caught issue I2.

**Reference model:** in every engine test the RTL's `crc`, `crc_buf` and `crc_n` are compared with `sw/pemu/iss.py` every clock. `test_random` uses POLY 0xA001, 0x14, 0xEDB88320 or a random 32-bit value, with random feeding from OUT and IN, so the mask smear is exercised for random widths. The coverage bin `crc_busy_stall` proves that the busy stall was reached.

**Planted bug:** `BUG_CRC_MSB_ORDER` (section 5), caught by `test_random`.

**Not yet covered by a test:** CRC5 and CRC32 against their published check values on the RTL, and the CAN-style MSB-first use with an outside reference. The issue log suggests these as further checks; the values in sections 4 and 5 come from the Python calculation described there.
