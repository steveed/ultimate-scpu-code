#!/usr/bin/env python3
"""Read the U2+L probe's status over JTAG with an Altera-style USB-Blaster.

Runs on the host because it needs USB. Only reads: it shifts IDCODE and the
ER1 user register. Needs libftdi (installed with openFPGALoader)."""
import ctypes as c, ctypes.util, sys, time

IDCODE, ER1, NBITS, MAGIC = 0x41111043, 0x32, 288, 0x5C128B01
TCK, TMS, TDI, BASE, READ = 0x01, 0x02, 0x10, 0x2C, 0x40
PINS = ["CAS_SENSE", "CAS_MOTOR", "IO2n", "IO1n", "ROMLn", "ROMHn", "GAMEn", "EXROMn",
        "NMIn", "IRQn", "RWn", "DMAn", "BA", "RSTn", "VCC", "BUTTON0", "BUTTON1", "BUTTON2",
        "REV0n", "REV1n", "REV2n", "REV3n", "REV4n"]


class Blaster:
    def __init__(self):
        lib = ctypes.util.find_library("ftdi1") or "/opt/homebrew/lib/libftdi1.dylib"
        f = self.f = c.CDLL(lib)
        f.ftdi_new.restype = c.c_void_p
        f.ftdi_get_error_string.restype = c.c_char_p
        for name, extra in (("ftdi_get_error_string", []), ("ftdi_usb_open", [c.c_int, c.c_int]),
                            ("ftdi_usb_reset", []), ("ftdi_tcioflush", []), ("ftdi_usb_close", []),
                            ("ftdi_free", []), ("ftdi_set_latency_timer", [c.c_ubyte]),
                            ("ftdi_write_data", [c.c_char_p, c.c_int]),
                            ("ftdi_read_data", [c.c_char_p, c.c_int])):
            getattr(f, name).argtypes = [c.c_void_p] + extra
        self.h = f.ftdi_new()
        if f.ftdi_usb_open(self.h, 0x09FB, 0x6001) < 0:
            sys.exit("cannot open USB-Blaster: " + f.ftdi_get_error_string(self.h).decode())
        f.ftdi_usb_reset(self.h)
        f.ftdi_set_latency_timer(self.h, 2)
        f.ftdi_tcioflush(self.h)
        self.write([0x0C] * 64)         # leave any byte-shift mode
        time.sleep(0.05)
        f.ftdi_tcioflush(self.h)

    def write(self, data):
        if self.f.ftdi_write_data(self.h, bytes(data), len(data)) != len(data):
            sys.exit("USB write failed")

    def close(self):
        self.write([0x0C])
        self.f.ftdi_usb_close(self.h)
        self.f.ftdi_free(self.h)

    def clock(self, bits):
        """Clock (tms, tdi) pairs; return TDO sampled before each rising edge."""
        out = []
        for i in range(0, len(bits), 32):       # stay inside the FT245 FIFO
            part, data = bits[i:i + 32], []
            for tms, tdi in part:
                b = BASE | (TMS if tms else 0) | (TDI if tdi else 0)
                data += [b, b | READ, b | TCK]
            self.write(data + [BASE])
            got, buf, end = b"", c.create_string_buffer(64), time.time() + 1
            while len(got) < len(part):
                n = self.f.ftdi_read_data(self.h, buf, len(part) - len(got))
                if n < 0 or time.time() > end:
                    sys.exit("USB read failed")
                got += buf.raw[:n]
            out += [g & 1 for g in got]
        return out

    def reset(self):
        self.clock([(1, 0)] * 6 + [(0, 0)])

    def shift(self, value, n, ir=False):
        self.clock([(1, 0)] * (2 if ir else 1) + [(0, 0)] * 2)
        got = self.clock([(i == n - 1, value >> i & 1) for i in range(n)])
        self.clock([(1, 0), (0, 0)])
        return sum(b << i for i, b in enumerate(got))


def read_status(j):
    j.shift(ER1, 8, ir=True)
    raw = j.shift(0, NBITS + 8)
    for skew in range(8):                       # tolerate a bit of pipeline skew
        if raw >> skew & 0xFFFFFFFF == MAGIC:
            return raw >> skew & (1 << NBITS) - 1
    sys.exit(f"probe not answering (ER1 = {raw:#x}); is it loaded?")


def main():
    j = Blaster()
    try:
        j.reset()
        got = j.shift(0, 32)
        if got != IDCODE:
            sys.exit(f"unexpected IDCODE {got:#010x}")
        for i in range(int(sys.argv[1]) if len(sys.argv) > 1 else 3):
            if i:
                time.sleep(1.1)
            s = read_status(j)
            w = lambda lo, n=32: s >> lo & (1 << n) - 1
            phi2, lo, dot, c50, osc = (w(32 + 32 * k) for k in range(5))
            pins = w(224, 24)
            print(f"#{w(248, 8):3d} PHI2 {phi2} Hz, high {lo / 5e5:.1f}% (board pin is inverted), "
                  f"period {w(192, 16) * 20}-{w(208, 16) * 20} ns")
            print(f"     DOTCLK {dot} Hz, CLOCK_50 {c50 * 16} Hz, OSC {osc} Hz, OSC count {w(256)}")
            print("     high:", " ".join(n for b, n in enumerate(PINS) if pins >> b & 1))
            print("     low: ", " ".join(n for b, n in enumerate(PINS) if not pins >> b & 1))
    finally:
        j.close()


if __name__ == "__main__":
    main()
