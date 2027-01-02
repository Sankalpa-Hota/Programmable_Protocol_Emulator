# Protocol draw

Pool of 52, seed commit 7e024d7. Made by `flex/draw.py`.

## Probe set (may shape the RTL): 12

1. ARINC 429 transmit
2. DMX512 transmit
3. HDLC receive
4. HDQ controller
5. I2S transmit
6. ISO 7816 character with error signal
7. Infrared NEC receive
8. J1850 VPW transmit
9. PSI5 receive
10. Quadrature decoder
11. SENT receive
12. SWIM controller

## Held-out set (sealed until the RTL is frozen): 40

1. 8080 bus peripheral
2. ARINC 429 receive
3. AVR ISP programmer
4. BiSS-C reader
5. DALI transmit
6. DCC track signal
7. DHT22 sensor reader
8. DShot600 transmit
9. EM4100 tag
10. FlexRay byte coding
11. HD44780 LCD, 4-bit bus
12. HDMI-CEC follower
13. HX711 load cell reader
14. I2S receive
15. IEEE-488 listener
16. Infrared NEC transmit
17. Infrared RC5 transmit
18. Infrared RC6 receive
19. Infrared SIRC transmit
20. IrDA SIR
21. LIN responder
22. MDIO controller
23. MIDI receive
24. MIL-STD-1553B remote terminal
25. Microwire EEPROM controller
26. Modbus RTU server
27. NES gamepad reader
28. PDM microphone receive
29. Quad SPI flash read
30. S/PDIF transmit
31. SBUS receive
32. SD card in SPI mode
33. SMBus with packet error code
34. SSI encoder reader
35. Servo pulses, four channels
36. Stepper step and direction ramp
37. TDM audio transmit
38. TM1637 display
39. Wiegand receive
40. Z80 bus memory

## RTL freeze

The behaviour of the RTL was frozen at tag `rtl-v3-freeze` before any held-out program was written
(`cat src/*.v | shasum -a 256` starts with 2c37d6f07b8617ac). Work on the layout may still change flow settings. If a held-out
protocol shows a fault in the RTL, the fault, the fix and the new freeze are recorded in FINDINGS.md.

After the study two comments in `src/project.v` and `src/pemu_engine.v` were corrected (the file names of two documents).
No logic changed. With these comments the hash starts with 7c989c3212b56044.
