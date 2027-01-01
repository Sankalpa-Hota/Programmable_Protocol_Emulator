; SENT (SAE J2716) receiver front end: the time between falling edges in clocks, one word per pulse.
; IN_BASE = the line, AUTOPUSH (16). The host divides by the calibration pulse (56 ticks).
.program sent_rx
    wait 0 edge 0
    mark
.wrap_target
    wait 0 edge 0
    in timer, 16
    mark
.wrap
