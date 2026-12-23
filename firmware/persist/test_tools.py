#!/usr/bin/env python3
# Process-level test of pack_app + verify_app: CLI parsing (incl. sign/whitespace/
# overflow rejection), pack self-validation against the SCPU policy, and verify
# rejections. Portable: runs identically from PowerShell (MinGW) and Git Bash; uses
# only Python's stdlib (no sh/head/dd). Requires the tools built (`make all`).
import os, sys, subprocess, tempfile, shutil

HERE = os.path.dirname(os.path.abspath(__file__))
EXE = ".exe" if os.name == "nt" else ""

def tool(name):
    p = os.path.join(HERE, name + EXE)
    return p if os.path.exists(p) else os.path.join(HERE, name)

PACK, VERIFY = tool("pack_app"), tool("verify_app")
fails = 0

def run(name, want, prog, *args):
    global fails
    r = subprocess.run([prog, *args], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if r.returncode == want:
        print("  PASS  %s" % name)
    else:
        print("  FAIL  %s (exit %d want %d)" % (name, r.returncode, want)); fails += 1

def writef(path, n):
    with open(path, "wb") as f:
        f.write(bytes((i * 7 + 3) & 0xFF for i in range(n)))

d = tempfile.mkdtemp(prefix="ttool_")
try:
    rt   = os.path.join(d, "runtime.bin");  writef(rt, 2048)
    rom  = os.path.join(d, "rom.bin");      writef(rom, 0x20000)      # exactly 128 KiB
    big  = os.path.join(d, "big.bin");      writef(big, 40000)        # > 0x8000
    romx = os.path.join(d, "romx.bin");     writef(romx, 0x20001)     # wrong rom length
    emp  = os.path.join(d, "empty.bin");    open(emp, "wb").close()
    ok   = os.path.join(d, "ok.app")

    print("process-level pack_app/verify_app tests:")
    run("pack valid",             0, PACK, ok, "--entry", "0x0", "0x0:"+rt, "0x04f00000:"+rom)
    run("verify valid",           0, VERIFY, ok)
    # CLI parse failures (blocker #3: signs / leading whitespace / overflow)
    run("pack junk dest xyz",     2, PACK, d+"/x.app", "--entry", "0x0", "xyz:"+rt)
    run("pack bad --entry zz",    2, PACK, d+"/x.app", "--entry", "zz",  "0x0:"+rt)
    run("pack neg entry -0",      2, PACK, d+"/x.app", "--entry", "-0",  "0x0:"+rt, "0x04f00000:"+rom)
    run("pack neg dest -0",       2, PACK, d+"/x.app", "--entry", "0x0", "-0:"+rt,  "0x04f00000:"+rom)
    run("pack neg dest -1",       2, PACK, d+"/x.app", "--entry", "0x0", "-1:"+rt,  "0x04f00000:"+rom)
    run("pack leading-space dest",2, PACK, d+"/x.app", "--entry", "0x0", " 0x0:"+rt, "0x04f00000:"+rom)
    run("pack dest overflow",     2, PACK, d+"/x.app", "--entry", "0x0", "0x100000000:"+rt, "0x04f00000:"+rom)
    run("pack empty input",       2, PACK, d+"/x.app", "--entry", "0x0", "0x0:"+emp, "0x04f00000:"+rom)
    run("pack missing entry",     2, PACK, d+"/x.app",                "0x0:"+rt, "0x04f00000:"+rom)
    # pack self-validation refuses invalid target images
    run("pack runtime too big",   2, PACK, d+"/x.app", "--entry", "0x0", "0x0:"+big, "0x04f00000:"+rom)
    run("pack wrong rom length",  2, PACK, d+"/x.app", "--entry", "0x0", "0x0:"+rt,  "0x04f00000:"+romx)
    run("pack rom wrong dest",    2, PACK, d+"/x.app", "--entry", "0x0", "0x0:"+rt,  "0x05000000:"+rom)
    run("pack entry not in rt",   2, PACK, d+"/x.app", "--entry", "0x04f00000", "0x0:"+rt, "0x04f00000:"+rom)
    # verify rejects corrupted / truncated / empty / missing
    corrupt = os.path.join(d, "corrupt.app"); shutil.copyfile(ok, corrupt)
    with open(corrupt, "r+b") as f: f.seek(60000); f.write(b"\xff")
    run("verify corrupted",       1, VERIFY, corrupt)
    trunc = os.path.join(d, "trunc.app")
    with open(ok, "rb") as s, open(trunc, "wb") as t: t.write(s.read()[:-1])
    run("verify truncated",       1, VERIFY, trunc)
    run("verify empty file",      1, VERIFY, emp)
    run("verify missing file",    2, VERIFY, os.path.join(d, "nope.app"))
finally:
    shutil.rmtree(d, ignore_errors=True)

print("ALL PASS" if fails == 0 else "FAILED (%d)" % fails)
sys.exit(1 if fails else 0)
