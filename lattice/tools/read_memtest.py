#!/usr/bin/env python3
"""Show the U2+L memory test's results over JTAG. Runs on the host (USB)."""
import sys, time
from read_probe import Blaster, IDCODE, ER1

STATES = {1: "starting", 2: "calibrating", 3: "testing", 4: "CALIBRATION FAILED"}
KINDS = ["address", "inverted address", "pseudo-random", "all lines toggling", "byte writes"]


def scan(j, address):
    """One 64-bit scan: send the next address, return (address, data) or None."""
    j.shift(ER1, 8, ir=True)
    raw = j.shift(address << 31, 64)    # JTAGG delivers TDI one clock late
    j.clock([(0, 0)] * 6)
    return (raw >> 32 & 0xFF, raw & 0xFFFFFFFF) if raw >> 40 == 0x5CDB2A else (None, raw)


def fetch(j, addresses):
    out, queue = {}, list(addresses)
    scan(j, queue[0])
    for here, then in zip(queue, queue[1:] + queue[:1]):
        got, data = scan(j, then)
        if got != here:
            sys.exit(f"mailbox not answering (wanted word {here:#x}, got {data:#x}); is the memory test loaded?")
        out[here] = data
    return out


def show(j):
    live = fetch(j, range(0xF0, 0xF4))
    w = fetch(j, range(160))
    f = live[0xF0] >> 24
    print(f"clocks: DDR loop ready {f & 1}, start reset {f >> 1 & 1}, system reset {f >> 2 & 1}, "
          f"start counter {live[0xF0] & 0xFFFFFF}, system counter {live[0xF1]}")
    if w[0] != 0x5C128D02:
        print(f"firmware has not started (magic {w[0]:#010x})")
        return
    print(f"state: {STATES.get(w[1], w[1])}, heartbeat {w[2]}, calibration attempts {w[3]}, DLL lock {w[19]}")
    print(f"clock phase: {w[5]} steps, then measured {w[6]:#04x}; half-rate alignment after {w[7]} tries")
    print("calibration, read delay x clock select (burst detects/valids; want 120/240):")
    for rd in (2, 1, 0):
        cells = [w[32 + rd * 8 + s] for s in range(8)]
        print(f"  {rd}: " + " ".join(f"{c & 0xFF:3d}/{c >> 8 & 0xFF:<3d}" if c >> 31 else "   -   " for c in cells))
    c = w[4]
    print(f"  chosen: read delay {c >> 3 & 3}, clock select {c & 7}" if c else "  chosen: none")
    if w[1] == 3:
        k, size = w[15] >> 4, w[16]
        print(f"test: {w[8]} passes done (the first covers {size >> 26} MB), now "
              f"{'reading' if w[15] & 1 else 'writing'} \"{KINDS[min(k, 4)]}\" over {size >> 20} MB")
        print(f"last loop: write {w[17] / 5e4:.0f} ms, read {w[18] / 5e4:.0f} ms")
        print(f"ERRORS: {w[9]}" + (f"; {w[20]} read back correctly the second time; bits {w[14]:#010x}; first at "
              f"{w[10]:#010x}, wanted {w[11]:#010x}, got {w[12]:#010x}, step {w[13]:#x}" if w[9] else ""))


def main():
    j = Blaster()
    try:
        j.reset()
        if (got := j.shift(0, 32)) != IDCODE:
            sys.exit(f"unexpected IDCODE {got:#010x}")
        for i in range(int(sys.argv[1]) if len(sys.argv) > 1 else 1):
            if i:
                time.sleep(5)
                print()
            show(j)
    finally:
        j.close()


if __name__ == "__main__":
    main()
