#!/usr/bin/env python3
"""Run the benchmark images from build_all.sh on the board, one by one, and save the UART logs.

    python bench/run_board.py /dev/ttyACM0                     all images in bench/out
    python bench/run_board.py /dev/ttyACM0 --only sched,swap   only these
    python bench/run_board.py /dev/ttyACM0 --attempts 5

Needs pyserial: run it from zephyrPort/ (direnv loads shell.nix) or through
`nix-shell shell.nix --run "python bench/run_board.py ..."`.

For every image:
  1. asks you to toggle the rst switch and waits for the boot ROM's ready byte 0x27
     (bootC/boot.c sends it after reset, then waits for an image);
  2. sends the image with the bootC loader protocol (same as bootC/loader/rp2040_bridge/uart.sh):
     magic 0xA55AAA55, number of words, the words, CRC32, all little-endian.
     0x72 = loaded and started, 0x27 = rejected (bad CRC), the ROM waits again;
  3. records the output until the benchmark's end marker, a crash, a timeout or silence.
A run that does not end with the success marker is repeated from step 1, up to --attempts times.
The log of the last attempt is kept either way, and the summary at the end lists every result.
"""
import argparse
import re
import sys
import time
import zlib
from pathlib import Path

try:
    import serial
except ImportError:
    sys.exit("pyserial is missing: run from zephyrPort/ with direnv, or through nix-shell shell.nix")

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
LOGS = HERE.parent.parent / "docs" / "zephyr" / "logs"   # riscv/docs/zephyr/logs

READY = 0x27      # boot ROM: waiting for an image (after reset and after a rejected image)
LOADED = 0x72     # boot ROM: CRC ok, jumping to 0x8000_0000
MAGIC = 0xA55AAA55

BOOT_BANNER = "*** Booting Zephyr OS"
CRASH = re.compile(r"ZEPHYR FATAL ERROR|>>> ZEPHYR FATAL|Halting system|mcause:")
PASS = "PROJECT EXECUTION SUCCESSFUL"
FAIL = "PROJECT EXECUTION FAILED"

# How each benchmark ends. Default: the ztest / TC_END_REPORT line.
#   ("text", s)       success when s appears
#   ("line", s)       success when a line is exactly s
#   ("count", s, n)   success when s appeared n times (thread_metric never stops by itself)
END = {
    "sched": ("line", "fin"),
    "swap": ("text", "SWAP samples="),
}
TM_PERIODS = 3    # thread_metric: measurement periods to collect (as in its tests.yaml)
# Images that are only built, never run (footprints is read from the build, not from the board).
NOT_RUN = {"footprints", "footprints_pm"}


def end_rule(name):
    if name.startswith("tm_"):
        return ("count", "Time Period Total", TM_PERIODS)
    return END.get(name, ("text", PASS))


def say(msg):
    print(msg, flush=True)


class Board:
    def __init__(self, port):
        self.s = serial.Serial(port, 115200, timeout=0.05)

    def drain(self, quiet=0.3):
        """Throw away whatever is still arriving, until the line is quiet."""
        end = time.monotonic() + quiet
        while time.monotonic() < end:
            if self.s.read(4096):
                end = time.monotonic() + quiet

    def wait_ready(self, timeout):
        """Wait for an isolated 0x27: the byte alone, with silence before and after it,
        so an apostrophe in the text of a program that is still printing does not count."""
        end = time.monotonic() + timeout
        last_rx = time.monotonic()
        while time.monotonic() < end:
            b = self.s.read(1)
            if not b:
                continue
            quiet_before = time.monotonic() - last_rx > 0.3
            last_rx = time.monotonic()
            if b[0] == READY and quiet_before:
                after = self.s.read(1) if self._wait_any(0.3) else b""
                if not after:
                    return True
                last_rx = time.monotonic()
        return False

    def _wait_any(self, t):
        end = time.monotonic() + t
        while time.monotonic() < end:
            if self.s.in_waiting:
                return True
            time.sleep(0.01)
        return False

    def load(self, image):
        """Send the image once. Returns 'ok', 'rejected' or 'silent'."""
        data = image + b"\0" * (-len(image) % 4)
        n = len(data) // 4
        frame = (MAGIC.to_bytes(4, "little") + n.to_bytes(4, "little") + data
                 + zlib.crc32(data).to_bytes(4, "little"))
        self.s.reset_input_buffer()
        self.s.write(frame)
        self.s.flush()
        end = time.monotonic() + 3 + len(frame) / 11520 + 2
        while time.monotonic() < end:
            b = self.s.read(1)
            if b and b[0] == LOADED:
                return "ok"
            if b and b[0] == READY:
                return "rejected"
        return "silent"

    def record(self, rule, log, boot_timeout, idle_timeout, total_timeout):
        """Read lines until the end rule holds. Returns (status, text)."""
        text, line = [], b""
        hits = 0
        booted = False
        start = last = time.monotonic()
        while True:
            now = time.monotonic()
            if not booted and now - start > boot_timeout:
                return "no boot banner", text
            if now - last > idle_timeout:
                return f"silent for {idle_timeout} s", text
            if now - start > total_timeout:
                return f"timeout {total_timeout} s", text
            chunk = self.s.read(4096)
            if not chunk:
                continue
            last = now
            line += chunk
            while b"\n" in line:
                raw, line = line.split(b"\n", 1)
                s = raw.decode("utf-8", "replace").rstrip("\r")
                text.append(s)
                log.write(s + "\n")
                log.flush()
                say("    | " + s)
                if BOOT_BANNER in s:
                    booted = True
                if CRASH.search(s):
                    self._tail(text, log)
                    return "crash", text
                if FAIL in s:
                    return "FAILED (test result)", text
                if rule[0] == "text" and rule[1] in s:
                    return "ok", text
                if rule[0] == "line" and s.strip() == rule[1]:
                    return "ok", text
                if rule[0] == "count" and rule[1] in s:
                    hits += 1
                    if hits >= rule[2]:
                        return "ok", text

    def _tail(self, text, log):
        """Keep the rest of a crash dump (registers) in the log."""
        end = time.monotonic() + 1.0
        while time.monotonic() < end:
            chunk = self.s.read(4096)
            if chunk:
                s = chunk.decode("utf-8", "replace")
                log.write(s)
                text.append(s)
                end = time.monotonic() + 0.5


def run_one(board, name, image, a):
    rule = end_rule(name)
    total = a.tm_timeout if name.startswith("tm_") else a.timeout
    status = "not run"
    for attempt in range(1, a.attempts + 1):
        say(f"\n[{name}] attempt {attempt}/{a.attempts}")
        board.drain()
        say("    toggle rst on the board (on and off) ...")
        if not board.wait_ready(a.reset_wait):
            status = f"no 0x27 from the boot ROM in {a.reset_wait} s (reset not done? loader not in ROM? TX/RX?)"
            say("    " + status)
            continue
        say(f"    boot ROM ready, sending {len(image)} bytes")
        res = board.load(image)
        for _ in range(a.attempts - 1):
            if res != "rejected":
                break
            say("    rejected (bad CRC), sending again")
            res = board.load(image)
        if res != "ok":
            status = "image rejected (CRC)" if res == "rejected" else "no answer to the image"
            say("    " + status)
            continue
        say("    loaded, output:")
        with open(LOGS / f"{name}.log", "w") as log:
            status, _ = board.record(rule, log, a.boot_wait, a.idle, total)
        say(f"    -> {status}")
        if status == "ok" or status.startswith("FAILED"):
            break      # a failed test is a result of the CPU, running it again gives the same
    return status


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("port", help="serial port of the UART bridge, e.g. /dev/ttyACM0")
    p.add_argument("--only", help="comma-separated image names (bench/out/<name>)")
    p.add_argument("--skip", default="", help="comma-separated image names to leave out")
    p.add_argument("--attempts", type=int, default=3, help="tries per image (reset + load + run), default 3")
    p.add_argument("--reset-wait", type=float, default=20, help="seconds to wait for the reset, default 20")
    p.add_argument("--boot-wait", type=float, default=10, help="seconds from load to the Zephyr banner, default 10")
    p.add_argument("--idle", type=float, default=60, help="seconds without output that end a run, default 60")
    p.add_argument("--timeout", type=float, default=900, help="max seconds per run, default 900")
    p.add_argument("--tm-timeout", type=float, default=300, help="max seconds per thread_metric run, default 300")
    a = p.parse_args()

    images = sorted(d.name for d in OUT.iterdir() if (d / "zephyr" / "zephyr.bin").is_file())
    if a.only:
        want = a.only.split(",")
        missing = [n for n in want if n not in images]
        if missing:
            sys.exit(f"not built: {', '.join(missing)} (run bench/build_all.sh)")
        images = want
    else:
        images = [n for n in images if n not in NOT_RUN]
    images = [n for n in images if n not in a.skip.split(",")]
    if not images:
        sys.exit("no images in bench/out (run bench/build_all.sh)")

    LOGS.mkdir(parents=True, exist_ok=True)
    say(f"{len(images)} images, logs -> {LOGS}")
    board = Board(a.port)
    results = {}
    try:
        for name in images:
            image = (OUT / name / "zephyr" / "zephyr.bin").read_bytes()
            results[name] = run_one(board, name, image, a)
    except KeyboardInterrupt:
        say("\ninterrupted")

    lines = [f"{n:28} {results.get(n, 'not run')}" for n in images]
    say("\nsummary:\n" + "\n".join(lines))
    (LOGS / "summary.txt").write_text("\n".join(lines) + "\n")
    sys.exit(0 if all(results.get(n) == "ok" for n in images) else 1)


if __name__ == "__main__":
    main()
