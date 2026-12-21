"""Compare the hidden macOS panel across release builds without installing either app."""
import ctypes as c
from statistics import median
import subprocess as sp
import sys
import time

from compare import usage

tb = (c.c_uint32 * 2)()
c.CDLL("/usr/lib/libSystem.B.dylib").mach_timebase_info(c.byref(tb))
seconds_per_tick = tb[0] / tb[1] / 1e9
if len(sys.argv) < 2:
    raise SystemExit("usage: panel.py [baseline] preview")
times = {exe: [] for exe in sys.argv[1:]}
deferred = sys.argv[-1] + " (deferred)"
times[deferred] = []


def start(exe, duration):
    t0 = time.perf_counter_ns()
    cmd = [sys.argv[-1], str(duration), "--deferred"] if exe == deferred else [exe, str(duration)]
    p = sp.Popen(cmd, stdout=sp.PIPE)
    if p.stdout.readline() != b"ready\n":
        raise RuntimeError(f"Panel failed to start: {exe}")
    return p, (time.perf_counter_ns() - t0) / 1e6


for i in range(9):
    for exe in (list(times) if i % 2 == 0 else list(reversed(times))):
        proc, ms = start(exe, 0.05)
        if proc.wait(timeout=10) != 0:
            raise RuntimeError(f"Panel failed to exit: {exe}")
        if i > 0:
            times[exe].append(ms)

procs = {exe: start(exe, 35)[0] for exe in times}
time.sleep(2)
initial = {exe: usage(p.pid) for exe, p in procs.items()}
t0 = time.monotonic()
time.sleep(30)
for exe, p in procs.items():
    mem, cpu = usage(p.pid)
    delta = (cpu - initial[exe][1]) * seconds_per_tick
    pct = 100 * delta / (time.monotonic() - t0)
    print(f"{exe}  ready {median(times[exe]):.1f} ms  footprint {mem:.2f} MiB  CPU {pct:.3f}%")
for p in procs.values():
    if p.wait(timeout=10) != 0:
        raise RuntimeError("Panel failed to exit")
