#!/usr/bin/env python3
"""Split the protocol pool into a probe set and a held-out set.

Probe set:    written against the current RTL, to find what limits the chip. It may shape the RTL.
Held-out set: not written, not simulated and not used for any design decision until the RTL is frozen.

The split is a shuffle seeded with the commit the work started from, so it was not picked by hand.
"""
import hashlib, random

SEED_COMMIT = "7e024d7"
PROBES = 12
# None of these had a program or a test in the repository at SEED_COMMIT.
POOL = """
DMX512 transmit|LIN responder|Modbus RTU server|MIDI receive|SBUS receive|IrDA SIR|ISO 7816 character with error signal
Infrared NEC transmit|Infrared NEC receive|Infrared RC5 transmit|Infrared RC6 receive|Infrared SIRC transmit
I2S transmit|I2S receive|TDM audio transmit|PDM microphone receive|S/PDIF transmit
MDIO controller|Microwire EEPROM controller|SSI encoder reader|BiSS-C reader|Quad SPI flash read|SD card in SPI mode
TM1637 display|HX711 load cell reader|DHT22 sensor reader|NES gamepad reader|SMBus with packet error code
DALI transmit|HDMI-CEC follower|Wiegand receive|HDQ controller|EM4100 tag|DCC track signal
SENT receive|DShot600 transmit|Servo pulses, four channels|Quadrature decoder|Stepper step and direction ramp
ARINC 429 transmit|ARINC 429 receive|MIL-STD-1553B remote terminal|HDLC receive|J1850 VPW transmit|PSI5 receive|FlexRay byte coding
HD44780 LCD, 4-bit bus|8080 bus peripheral|IEEE-488 listener|Z80 bus memory|SWIM controller|AVR ISP programmer
""".replace("\n", "|").split("|")
POOL = [p.strip() for p in POOL if p.strip()]


def draw():
    order = list(POOL)
    random.Random(int(hashlib.sha256(SEED_COMMIT.encode()).hexdigest(), 16)).shuffle(order)
    return sorted(order[:PROBES]), sorted(order[PROBES:])


if __name__ == "__main__":
    assert len(set(POOL)) == len(POOL)
    probe, held = draw()
    print("# Protocol draw\n\nPool of %d, seed commit %s. Made by `flex/draw.py`.\n" % (len(POOL), SEED_COMMIT))
    for name, s in (("Probe set (may shape the RTL)", probe), ("Held-out set (sealed until the RTL is frozen)", held)):
        print("## %s: %d\n" % (name, len(s)))
        print("\n".join("%d. %s" % (k + 1, p) for k, p in enumerate(s)) + "\n")
