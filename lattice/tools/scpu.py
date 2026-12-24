#!/usr/bin/env python3
"""Talk to the U2+L SuperCPU image over JTAG. Runs on the host (USB).

  scpu.py status        what it is doing
  scpu.py load ROM      send the SuperCPU DOS ROM and check it; drives nothing
  scpu.py run           let it take over the C128, then follow its trace
  scpu.py trace         follow the trace
  scpu.py release       let go of the C128 at once

Loading the image alone drives nothing: only "run" sends the arm command."""
import hashlib, struct, sys, time
from read_probe import Blaster, IDCODE, ER1, BASE, TCK, TMS, TDI
from read_memtest import fetch

MAGIC, KEY, ROM_AT, ROM_SIZE = 0x5C128C01, 0xC128D21E, 0x00F00000, 131072
ROM_SHA256 = "30314d1ce44a8d262ef8adf0ecf2552d9b20b13763686381c57a697bd56039f3"   # DOS 2.04, unmodified
ADDRESS, WORD, CHECK, RUN, ARM = 0x10, 0x11, 0x12, 0x13, 0xA7
STATES = {1: "starting", 2: "calibrating the DDR2", 3: "DDR2 CALIBRATION FAILED",
          4: "waiting for the ROM and permission", 5: "running"}
M_STATE, M_ATTEMPTS, M_CHOICE, M_STEPS, M_TOGGLES, M_POINTER, M_WORDS, M_SUM, M_OVERRUN = range(1, 10)
RING, RING_SIZE = 0x80, 448


def message(kind, data):
    """The 64 bits to send. JTAGG delivers TDI one clock late, hence the shift."""
    return (0xA5 << 56 | kind << 48 | data << 1) >> 1


def send(j, messages):
    """Send without reading back, which over USB would take minutes."""
    j.shift(ER1, 8, ir=True)
    out = bytearray()
    for kind, data in messages:
        v = message(kind, data)
        tms = [1, 0, 0] + [0] * 63 + [1, 1] + [0] * 6
        tdi = [0, 0, 0] + [v >> i & 1 for i in range(64)] + [0] * 7
        for m, d in zip(tms, tdi):
            b = BASE | (TMS if m else 0) | (TDI if d else 0)
            out += bytes((b, b | TCK))
        if len(out) > 32768:
            j.write(out)
            out.clear()
    out.append(BASE)
    j.write(out)


def state(j):
    w = fetch(j, range(10))
    if w[0] != MAGIC:
        sys.exit(f"the firmware has not started (magic {w[0]:#010x})")
    return w


def status(j):
    w, live = state(j), fetch(j, range(0xF0, 0xF4))
    c, bus, core = w[M_CHOICE], live[0xF1], live[0xF2]
    print(f"state: {STATES.get(w[M_STATE], w[M_STATE])}")
    print(f"DDR2: attempts {w[M_ATTEMPTS]}, phase {w[M_STEPS]} steps, half-rate {w[M_TOGGLES]} tries, "
          + (f"read delay {c >> 3 & 3}, clock select {c & 7}" if c else "not calibrated"))
    print(f"armed {live[0xF0] >> 18 & 1}, gate {live[0xF0] >> 16 & 1}, C128 stopped {bus >> 1 & 1}")
    print(f"bus: address {bus >> 16:04X}, data {bus >> 8 & 0xFF:02X}, PHI2 {bus >> 7 & 1}, BA {bus >> 6 & 1}, "
          f"R/W {bus >> 5 & 1}, RESET {bus >> 4 & 1}, IRQ {bus >> 3 & 1}, NMI {bus >> 2 & 1}")
    print(f"core: C64 mode {core >> 12 & 1}, running {core >> 11 & 1}, halted {core >> 10 & 1}, enabled {core >> 9 & 1}")


def load(j, path):
    rom = open(path, "rb").read()
    if hashlib.sha256(rom).hexdigest() != ROM_SHA256:
        sys.exit(f"{path} is not an unmodified SuperCPU DOS 2.04 ROM, the only one the firmware supports")
    if state(j)[M_STATE] != 4:
        sys.exit("not waiting for a ROM; load the image again")
    words, total = struct.unpack(f"<{ROM_SIZE // 4}I", rom), 0
    for x in words:
        total = ((total << 1 | total >> 31) + x) & 0xFFFFFFFF
    # A number that differs each time, to recognise the answer by.
    ticket = int(time.time()) & 0x7FFFFFFF | 1
    start = time.time()
    send(j, [(ADDRESS, ROM_AT)] + [(WORD, x) for x in words] + [(CHECK, ticket)])
    while state(j)[M_WORDS] != ticket:
        if time.time() - start > 180:
            sys.exit("no answer after sending the ROM")
        time.sleep(0.2)
    w = state(j)
    if w[M_SUM] != total or w[M_OVERRUN] or w[M_POINTER] != ROM_AT:
        sys.exit(f"the ROM did not arrive intact (sum {w[M_SUM]:08x}, wanted {total:08x}, overrun {w[M_OVERRUN]})")
    print(f"ROM loaded and read back correctly in {time.time() - start:.0f} s")


def trace(j, seen=0):
    print("trace (Ctrl-C to stop):")
    try:
        while True:
            count = fetch(j, [0xF0, 0xF1])[0xF0] & 0xFFFF
            total = (count >> 9) * RING_SIZE + (count & 511)
            if total < seen:
                seen = 0
            if total > seen:
                ring = fetch(j, range(RING, RING + RING_SIZE // 4))
                text = b"".join(struct.pack("<I", ring[a]) for a in sorted(ring))
                first = max(seen, total - RING_SIZE)
                print(bytes(text[i % RING_SIZE] for i in range(first, total)).decode("latin-1"), end="", flush=True)
                seen = total
            time.sleep(0.1)
    except KeyboardInterrupt:
        print()


def run(j):
    w = state(j)
    if w[M_STATE] != 4:
        sys.exit("not waiting to run; load the image again")
    if not w[M_WORDS] or w[M_POINTER] != ROM_AT:
        sys.exit("load the ROM first")
    send(j, [(ARM, KEY), (RUN, 0)])
    time.sleep(0.1)
    if state(j)[M_STATE] != 5:
        send(j, [(ARM, 0)])
        sys.exit("it did not start; disarmed again")
    trace(j)


def main():
    commands = {"status": (status, 0), "load": (load, 1), "run": (run, 0), "trace": (trace, 0),
                "release": (lambda j: send(j, [(ARM, 0)]), 0)}
    if len(sys.argv) < 2 or sys.argv[1] not in commands or len(sys.argv) - 2 != commands[sys.argv[1]][1]:
        sys.exit(__doc__)
    j = Blaster()
    try:
        j.reset()
        if (got := j.shift(0, 32)) != IDCODE:
            sys.exit(f"unexpected IDCODE {got:#010x}")
        commands[sys.argv[1]][0](j, *sys.argv[2:])
    finally:
        j.close()


if __name__ == "__main__":
    main()
