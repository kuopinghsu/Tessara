#!/usr/bin/env python3
"""Debugger test of the SoC over JTAG, with the library of the core: identification, memory through all paths, a program in the DDR4,
reset of the system.  usage: jtag_soc.py simulator"""
import os, re, subprocess, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tessara-RV64", "sim"))
import jtag
p = subprocess.Popen([sys.argv[1], "--jtag", "0", "--limit", "1e9", "--no-picture"], stdout=subprocess.PIPE, text=True)
port = int(re.search(r"port (\d+)", p.stdout.readline()).group(1))
bad = 0
def eq(a, b, what):
    global bad
    ok = a == b; bad += not ok; print("  %-5s %s%s" % ("ok" if ok else "FAIL", what, "" if ok else ": %#x, not %#x" % (a, b)), flush=True)
try:
    d = jtag.Debugger(port); d.attach(); d.halt()
    eq(d.mem(0x00100100, size=4), 0x41525354, "SoC identification")
    eq(d.mem(0x0010010C, size=4), 4096, "size of the memory")
    boot = d.mem(0x180000000); eq(boot & 3, 3, "boot memory has a program")
    for a in (0x80001000, 0x17FFFFFF8): d.mem(a, 0x1122334455667788 ^ a); eq(d.mem(a), 0x1122334455667788 ^ a, "DDR4 through the cache at %#x" % a)
    d.mem(0x43000008, 0xCAFE0001, 4); eq(d.mem(0xC3000008, size=4), 0xCAFE0001, "uncached window")
    # addi a0,a0,1 ; j -4 at 0x8000_2000: loaded by the debugger, started, stopped, read
    d.mem(0x80002000, 0xBFFD0505, 4); d.program(0x0000100F); d.execute()                  # c.addi a0,1 ; c.j -2, fence.i
    d.x(10, 0); d.reg(jtag.DPC, 0x80002000); d.resume(); d.t.idle(400); d.halt()
    n = d.x(10); eq(int(n > 20), 1, "a program in the DDR4 runs (%d rounds)" % n)
    eq(int(d.reg(jtag.DPC) in (0x80002000, 0x80002002)), 1, "it stopped in its loop")
    # reset of everything but the debug module, the CPU stops at its first instruction
    d.wr(jtag.CONTROL, 1 << 31 | 1); d.wr(jtag.CONTROL, 1 << 3 | 1); d.wr(jtag.CONTROL, 1 << 1 | 1); d.t.idle(400); d.wr(jtag.CONTROL, 1 | 1 << 28)
    d.wait(d.halted, "halt after the reset"); eq(d.reg(jtag.DPC), 0x180000000, "stops at the first instruction after a reset")
    d.wr(jtag.CONTROL, 1 << 2 | 1); d.wr(jtag.CONTROL, 1)
    eq(d.mem(0x180000000), boot, "boot memory is unchanged"); eq(d.mem(0xC3000008, size=4), 0xCAFE0001, "the DDR4 keeps its data")
    d.t.close()
except Exception as e: print("  FAIL  %s: %s" % (type(e).__name__, e)); bad += 1
finally: p.kill()
print("JTAG: " + ("FAIL" if bad else "PASS")); sys.exit(bad != 0)
