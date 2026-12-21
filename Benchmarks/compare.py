"""Run from the repository root on macOS. Requires Rust, Go 1.21+ and Python 3.9+."""
import ctypes as c
from pathlib import Path
from statistics import median
import subprocess as sp
import time

out = Path(".build/bench")
proc = c.CDLL("/usr/lib/libproc.dylib", use_errno=True)


def usage(pid):
    info = (c.c_uint64 * 12)()
    if proc.proc_pid_rusage(pid, 0, c.byref(info)) != 0:
        raise OSError(c.get_errno(), "proc_pid_rusage")
    # rusage_info_v0 reports physical footprint in bytes and CPU time in ticks.
    return info[9] / 2**20, info[2] + info[3]


def build():
    out.mkdir(parents=True, exist_ok=True)
    sp.run(["cargo", "build", "--release", "--locked", "--manifest-path",
            "engine/Cargo.toml", "--target-dir", str(out / "engine")], check=True)
    sp.run(["rustc", "--edition=2021", "-O", "-C", "strip=symbols", "--extern",
            f"reframe_core={out}/engine/release/libreframe_core.rlib",
            "Benchmarks/snap.rs", "-o", out / "rust"], check=True)
    sp.run(["go", "build", "-trimpath", "-ldflags=-s -w", "-o", out / "go",
            "Benchmarks/snap.go"], check=True)


def measure(exe, count):
    start = time.perf_counter_ns()
    with sp.Popen([exe], stdin=sp.PIPE, stdout=sp.PIPE) as p:
        assert p.stdout.readline() == b"ready\n"
        ready = (time.perf_counter_ns() - start) / 1e6
        time.sleep(0.03)
        mem, _ = usage(p.pid)
        result, _ = p.communicate(f"{count}\n".encode(), timeout=30)
        assert p.returncode == 0
    checksum, ns = map(int, result.split())
    return checksum, (ready, mem, ns / count)


if __name__ == "__main__":
    build()
    checksums = set()
    runs = {"rust": [], "go": []}
    for i in range(12):
        for name in (list(runs) if i % 2 == 0 else list(reversed(runs))):
            value, sample = measure(out / name, 3_000_000)
            checksums.add(value)
            if i >= 2:
                runs[name].append(sample)
    if len(checksums) != 1:
        raise RuntimeError(f"Different outputs: {checksums}")
    print("Checksum", checksums.pop())
    for name, samples in runs.items():
        ms, mb, ns = map(median, zip(*samples))
        print(f"{name}  ready {ms:.3f} ms  footprint {mb:.3f} MiB  "
              f"snap {ns:.2f} ns  executable {(out / name).stat().st_size:,} bytes")
