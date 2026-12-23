#!/usr/bin/env bash
# Host-side tests for the elish Airoha AG3335 GNSS service.
# Uses a PTY to emulate NMEA output and the BROM/DA firmware protocol; no
# hardware, no real firmware blobs and no flash writes are involved.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
SRC="$REPO/packages/local/elish-airoha-gnss/elish-airoha-gnss.c"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/elish-gps-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

fail() { printf '  FAIL %s\n' "$*" >&2; exit 1; }
ok() { printf '  ok  %s\n' "$*"; }

[ -f "$SRC" ] || fail "missing $SRC"
command -v cc >/dev/null 2>&1 || fail "cc not available for host test compile"
cc -O2 -Wall -Wextra -Werror -o "$TMP/elish-airoha-gnss" "$SRC"

python3 - "$TMP/elish-airoha-gnss" "$TMP" <<'PY'
import os, pty, select, signal, socket, struct, subprocess, sys, time
from pathlib import Path

binary, tmp = sys.argv[1], Path(sys.argv[2])

def checksum(body: str) -> str:
    x = 0
    for c in body:
        x ^= ord(c)
    return f"{x:02X}"

def sentence(body: str) -> bytes:
    return ("$" + body + "*" + checksum(body) + "\r\n").encode()

VALID = sentence("GNGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,")
NOFIX = sentence("GNGGA,123520,4807.038,N,01131.000,E,0,00,9.9,,M,,M,,")
RMC = sentence("GNRMC,123519,A,4807.038,N,01131.000,E,0.0,0.0,200126,,,A")
BAD = b"$GNGGA,bad,data*00\r\n"

def open_pty():
    master, slave = pty.openpty()
    return master, os.ttyname(slave), slave

def read_exact(fd: int, n: int, timeout: float = 3.0) -> bytes:
    out = b""
    end = time.time() + timeout
    while len(out) < n and time.time() < end:
        r, _, _ = select.select([fd], [], [], max(0, end - time.time()))
        if not r:
            break
        data = os.read(fd, n - len(out))
        if not data:
            break
        out += data
    if len(out) != n:
        raise AssertionError(f"expected {n} bytes, got {out!r}")
    return out

def write_master(master: int, data: bytes):
    os.write(master, data)

def start_daemon(tty, sock, wait="5", extra=()):
    return subprocess.Popen(
        [binary, "--daemon", "--no-power", "--tty", tty,
         "--socket", str(sock), "--wait", wait, *extra],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

def serve_airoha_init(master):
    buf = b""
    end = time.time() + 4
    while b"$PAIR382,1*2E\r\n" not in buf and time.time() < end:
        r, _, _ = select.select([master], [], [], 0.1)
        if r:
            buf += os.read(master, 4096)
    assert b"$PAIR382,1*2E\r\n" in buf, f"missing wake command: {buf!r}"
    write_master(master, b"$PAIR001,382,0*32\r\n")
    buf = b""
    end = time.time() + 4
    while b"$PAIR002*38\r\n" not in buf and time.time() < end:
        r, _, _ = select.select([master], [], [], 0.1)
        if r:
            buf += os.read(master, 4096)
    assert b"$PAIR002*38\r\n" in buf, f"missing power-on command: {buf!r}"
    write_master(master, b"$PAIR001,002,1*38\r\n$PAIR001,002,0*39\r\n")

# 1. daemon: valid NMEA forwarded, invalid dropped, socket removed on SIGTERM
master, tty, slave = open_pty()
sock = tmp / "nmea.sock"
proc = start_daemon(tty, sock, wait="5")
try:
    serve_airoha_init(master)
    deadline = time.time() + 3
    while not sock.exists() and time.time() < deadline:
        time.sleep(0.05)
    assert sock.exists(), "daemon did not create socket"
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(3)
    client.connect(str(sock))
    time.sleep(0.2)
    write_master(master, BAD)
    write_master(master, b"\x00\x71H..noise\xff\r\n" + sentence("DACFOC_info, 1, 2, 3"))
    write_master(master, NOFIX)
    write_master(master, VALID)
    write_master(master, RMC)
    data = b""
    while VALID not in data or RMC not in data:
        chunk = client.recv(1024)
        assert chunk, "socket closed before NMEA"
        data += chunk
    assert BAD not in data, f"invalid NMEA was forwarded: {data!r}"
    assert b"DACFOC" not in data, f"proprietary debug line forwarded: {data!r}"
    assert NOFIX in data and VALID in data and RMC in data, data
    client.close()
    proc.send_signal(signal.SIGTERM)
    rc = proc.wait(timeout=5)
    assert rc == 0, f"daemon SIGTERM exit {rc}: {proc.stderr.read()}"
    assert not sock.exists(), "socket was not unlinked"
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  daemon forwards valid NMEA and drops invalid sentences")

# 2. daemon timeout with boot log preview
master, tty, slave = open_pty()
sock = tmp / "timeout.sock"
proc = start_daemon(tty, sock, wait="1")
try:
    serve_airoha_init(master)
    deadline = time.time() + 2
    while not sock.exists() and time.time() < deadline:
        time.sleep(0.05)
    write_master(master, b"Boot failed\r\nSystem halt!\r\n")
    rc = proc.wait(timeout=5)
    err = proc.stderr.read()
    assert rc == 1, f"expected timeout exit 1, got {rc}: {err}"
    assert "no NMEA" in err and "System halt" in err, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  daemon reports no NMEA and previews boot log")

# 3. probe detects NMEA and returns 0
master, tty, slave = open_pty()
proc = subprocess.Popen(
    [binary, "--probe", "--no-power", "--tty", tty, "--bauds", "115200",
     "--seconds", "1", "--settle", "0"],
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    for _ in range(5):
        time.sleep(0.15)
        try:
            write_master(master, VALID)
        except OSError:
            break
    rc = proc.wait(timeout=5)
    err = proc.stderr.read()
    assert rc == 0, f"probe with NMEA exit {rc}: {err}"
    assert "NMEA detected" in err, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  probe detects NMEA")

# 4. probe without NMEA returns 1
master, tty, slave = open_pty()
proc = subprocess.Popen(
    [binary, "--probe", "--no-power", "--tty", tty, "--bauds", "115200",
     "--seconds", "1", "--settle", "0"],
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    rc = proc.wait(timeout=5)
    err = proc.stderr.read()
    assert rc == 1, f"probe without NMEA exit {rc}: {err}"
    assert "no NMEA" in err, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  probe returns 1 when no NMEA is present")

# 5. provision must refuse without --confirm-write
fwdir = tmp / "fw"
fwdir.mkdir()
(fwdir / "slave_da_UART.bin").write_bytes(b"da")
proc = subprocess.run(
    [binary, "--provision", "--no-power", "--tty", "/dev/null",
     "--firmware-dir", str(fwdir)],
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
assert proc.returncode == 2 and "confirm-write" in proc.stderr, (proc.returncode, proc.stderr)
print("ok  provision refuses nonvolatile writes without --confirm-write")

# 6. no-write BROM/DA emulation (must never see erase 0xd4 or write 0xb2)
fwdir = tmp / "fw2"
fwdir.mkdir()
da = bytes(range(1, 33))
(fwdir / "slave_da_UART.bin").write_bytes(da)
master, tty, slave = open_pty()
proc = subprocess.Popen(
    [binary, "--no-write", "--no-power", "--tty", tty,
     "--firmware-dir", str(fwdir)],
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    assert read_exact(master, 1) == b"\xa0"
    write_master(master, b"\x5f")
    assert read_exact(master, 1) == b"\x0a"
    write_master(master, b"\xf5")
    assert read_exact(master, 1) == b"\x50"
    write_master(master, b"\xaf")
    assert read_exact(master, 1) == b"\x05"
    write_master(master, b"\xfa")
    assert read_exact(master, 1) == b"\xd2"
    write_master(master, b"\xd2")
    w = read_exact(master, 4); write_master(master, w)
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    w = read_exact(master, 2); write_master(master, w)
    write_master(master, b"\x00\x00")
    assert read_exact(master, 1) == b"\xd7"
    write_master(master, b"\xd7")
    w = read_exact(master, 4); write_master(master, w)
    ln = read_exact(master, 4); write_master(master, ln)
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    n = int.from_bytes(ln, "big")
    payload = read_exact(master, n)
    assert payload == da
    csum = 0
    for i in range(0, len(da), 2):
        if i + 1 < len(da):
            csum ^= da[i] | (da[i + 1] << 8)
        else:
            csum ^= da[i]
    write_master(master, csum.to_bytes(2, "big"))
    write_master(master, b"\x00\x00")
    assert read_exact(master, 1) == b"\xd5"
    write_master(master, b"\xd5")
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    # DA challenge: host answers each byte with its one's complement
    challenge = b"\xc0\x0c\x3f\xf3"
    for byte in challenge:
        write_master(master, bytes([byte]))
        assert read_exact(master, 1) == bytes([byte ^ 0xff])
    write_master(master, b"\x5a")
    assert read_exact(master, 1) == b"\x00"; write_master(master, b"\x69\x69")
    assert read_exact(master, 2) == b"\x5a\x00"; write_master(master, b"\x69")
    assert read_exact(master, 1) == b"\x5a"; write_master(master, b"\x69")
    assert read_exact(master, 1) == b"\x5a"
    assert read_exact(master, 1) == b"\xc0"; write_master(master, b"\xc0")
    assert read_exact(master, 1) == b"\x5a"; write_master(master, b"\x5a\x69")
    assert read_exact(master, 1) == b"\x5a"
    report = struct.pack(">HHHIII", 0x00ef, 0x0060, 0x0016, 0,
                         0x08000000, 0x00400000)
    write_master(master, report + b"\x5a")
    assert read_exact(master, 1) == b"\x5a"
    rc = proc.wait(timeout=5)
    err = proc.stderr.read()
    assert rc == 0, f"no-write exit {rc}: {err}"
    assert "flash report" in err and "no-write probe complete" in err, err
    assert "base=08000000" in err, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  --no-write completes BROM/DA handshake and flash report without writes")
def serve_brom_provision(master, da, part, boot, demo, cfg):
    assert read_exact(master, 1) == b"\xa0"; write_master(master, b"\x5f")
    assert read_exact(master, 1) == b"\x0a"; write_master(master, b"\xf5")
    assert read_exact(master, 1) == b"\x50"; write_master(master, b"\xaf")
    assert read_exact(master, 1) == b"\x05"; write_master(master, b"\xfa")
    assert read_exact(master, 1) == b"\xd2"; write_master(master, b"\xd2")
    w = read_exact(master, 4); write_master(master, w)
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    w = read_exact(master, 2); write_master(master, w)
    write_master(master, b"\x00\x00")
    assert read_exact(master, 1) == b"\xd7"; write_master(master, b"\xd7")
    w = read_exact(master, 4); write_master(master, w)
    ln = read_exact(master, 4); write_master(master, ln)
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    payload = read_exact(master, int.from_bytes(ln, "big"))
    assert payload == da
    csum = 0
    for i in range(0, len(da), 2):
        csum ^= da[i] | (da[i + 1] << 8) if i + 1 < len(da) else da[i]
    write_master(master, csum.to_bytes(2, "big") + b"\x00\x00")
    assert read_exact(master, 1) == b"\xd5"; write_master(master, b"\xd5")
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    for byte in b"\xc0\x0c\x3f\xf3":
        write_master(master, bytes([byte]))
        assert read_exact(master, 1) == bytes([byte ^ 0xff])
    write_master(master, b"\x5a")
    assert read_exact(master, 1) == b"\x00"; write_master(master, b"\x69\x69")
    assert read_exact(master, 2) == b"\x5a\x00"; write_master(master, b"\x69")
    assert read_exact(master, 1) == b"\x5a"; write_master(master, b"\x69")
    assert read_exact(master, 1) == b"\x5a"
    assert read_exact(master, 1) == b"\xc0"; write_master(master, b"\xc0")
    assert read_exact(master, 1) == b"\x5a"; write_master(master, b"\x5a\x69")
    assert read_exact(master, 1) == b"\x5a"
    report = struct.pack(">HHHIII", 0x00ef, 0x0060, 0x0016, 0,
                         0x08000000, 0x00400000)
    write_master(master, report + b"\x5a")
    assert read_exact(master, 1) == b"\x5a"
    assert read_exact(master, 2) == b"\xd4\x00"
    assert read_exact(master, 4) == struct.pack(">I", 0x08000000)
    assert read_exact(master, 4) == struct.pack(">I", 0x00400000)
    write_master(master, b"\x5a\x5a")
    for v in range(1, 100):
        write_master(master, struct.pack(">I", 0x00000BCD) + bytes([v]))
        assert read_exact(master, 1) == b"\x5a"
    write_master(master, struct.pack(">I", 0) + b"\x64")
    assert read_exact(master, 1) == b"\x5a"
    write_master(master, b"\x5a")

    def check_image(addr, blob, bootloader):
        total = (len(blob) + 4095) // 4096 * 4096
        padded = blob + b"\xff" * (total - len(blob))
        assert read_exact(master, 1) == b"\xb2"
        assert read_exact(master, 4) == struct.pack(">I", addr)
        assert read_exact(master, 4) == struct.pack(">I", total)
        assert read_exact(master, 4) == struct.pack(">I", 4096)
        write_master(master, b"\x5a\x5a")
        whole = 0
        for off in range(0, total, 4096):
            pkt = read_exact(master, 4096)
            assert pkt == padded[off:off + 4096], f"bad payload at {off:#x}"
            got = read_exact(master, 4)
            want = sum(pkt) & 0xffffffff
            assert got == struct.pack(">I", want)
            whole = (whole + want) & 0xffffffff
            if off + 4096 == total:
                write_master(master, b"\x69\x5a")
            else:
                write_master(master, b"\x69")
        assert read_exact(master, 4) == struct.pack(">I", whole)
        write_master(master, b"\x5a")
        assert read_exact(master, 1) == (b"\x5a" if bootloader else b"\xa5")
        write_master(master, b"\x5a")

    check_image(0x08000000, part, False)
    check_image(0x08003000, boot, True)
    check_image(0x08013000, demo, False)
    check_image(0x083ff000, cfg, False)
    assert read_exact(master, 1) == b"\xdb"
    assert read_exact(master, 2) == b"\x00\x05"
    write_master(master, b"\x5a")

# 7. provision --confirm-write --format writes all images and pads to 4K
fwdir = tmp / "fw3"
fwdir.mkdir()
da = bytes(range(33, 65))
part = b"PTBL"
boot = b"BOOT"
demo = bytes([0xaa]) * 5000
cfg = b"CFG!"
for name, blob in (("slave_da_UART.bin", da),
                   ("partition_table.bin", part),
                   ("ag3335_bootloader.bin", boot),
                   ("gnss_demo.bin", demo),
                   ("gnss_config.bin", cfg)):
    (fwdir / name).write_bytes(blob)

master, tty, slave = open_pty()
proc = subprocess.Popen(
    [binary, "--provision", "--confirm-write", "--format", "--no-power",
     "--tty", tty, "--firmware-dir", str(fwdir)],
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    assert read_exact(master, 1) == b"\xa0"
    write_master(master, b"\x5f")
    assert read_exact(master, 1) == b"\x0a"; write_master(master, b"\xf5")
    assert read_exact(master, 1) == b"\x50"; write_master(master, b"\xaf")
    assert read_exact(master, 1) == b"\x05"; write_master(master, b"\xfa")
    assert read_exact(master, 1) == b"\xd2"; write_master(master, b"\xd2")
    w = read_exact(master, 4); write_master(master, w)
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    w = read_exact(master, 2); write_master(master, w)
    write_master(master, b"\x00\x00")
    assert read_exact(master, 1) == b"\xd7"; write_master(master, b"\xd7")
    w = read_exact(master, 4); write_master(master, w)
    ln = read_exact(master, 4); write_master(master, ln)
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    payload = read_exact(master, int.from_bytes(ln, "big"))
    assert payload == da
    csum = 0
    for i in range(0, len(da), 2):
        csum ^= da[i] | (da[i + 1] << 8) if i + 1 < len(da) else da[i]
    write_master(master, csum.to_bytes(2, "big") + b"\x00\x00")
    assert read_exact(master, 1) == b"\xd5"; write_master(master, b"\xd5")
    w = read_exact(master, 4); write_master(master, w)
    write_master(master, b"\x00\x00")
    for byte in b"\xc0\x0c\x3f\xf3":
        write_master(master, bytes([byte]))
        assert read_exact(master, 1) == bytes([byte ^ 0xff])
    write_master(master, b"\x5a")
    assert read_exact(master, 1) == b"\x00"; write_master(master, b"\x69\x69")
    assert read_exact(master, 2) == b"\x5a\x00"; write_master(master, b"\x69")
    assert read_exact(master, 1) == b"\x5a"; write_master(master, b"\x69")
    assert read_exact(master, 1) == b"\x5a"
    assert read_exact(master, 1) == b"\xc0"; write_master(master, b"\xc0")
    assert read_exact(master, 1) == b"\x5a"; write_master(master, b"\x5a\x69")
    assert read_exact(master, 1) == b"\x5a"
    report = struct.pack(">HHHIII", 0x00ef, 0x0060, 0x0016, 0,
                         0x08000000, 0x00400000)
    write_master(master, report + b"\x5a")
    assert read_exact(master, 1) == b"\x5a"
    assert read_exact(master, 2) == b"\xd4\x00"
    assert read_exact(master, 4) == struct.pack(">I", 0x08000000)
    assert read_exact(master, 4) == struct.pack(">I", 0x00400000)
    write_master(master, b"\x5a\x5a")
    for v in range(1, 100):
        write_master(master, struct.pack(">I", 0x00000BCD) + bytes([v]))
        assert read_exact(master, 1) == b"\x5a"
    write_master(master, struct.pack(">I", 0) + b"\x64")
    assert read_exact(master, 1) == b"\x5a"
    write_master(master, b"\x5a")

    def check_image(addr, blob, bootloader):
        total = (len(blob) + 4095) // 4096 * 4096
        padded = blob + b"\xff" * (total - len(blob))
        assert read_exact(master, 1) == b"\xb2"
        assert read_exact(master, 4) == struct.pack(">I", addr)
        assert read_exact(master, 4) == struct.pack(">I", total)
        assert read_exact(master, 4) == struct.pack(">I", 4096)
        write_master(master, b"\x5a\x5a")
        whole = 0
        for off in range(0, total, 4096):
            pkt = read_exact(master, 4096)
            assert pkt == padded[off:off + 4096], f"bad payload at {off:#x}"
            got = read_exact(master, 4)
            want = sum(pkt) & 0xffffffff
            assert got == struct.pack(">I", want)
            whole = (whole + want) & 0xffffffff
            if off + 4096 == total:
                write_master(master, b"\x69\x5a")
            else:
                write_master(master, b"\x69")
        assert read_exact(master, 4) == struct.pack(">I", whole)
        write_master(master, b"\x5a")
        assert read_exact(master, 1) == (b"\x5a" if bootloader else b"\xa5")
        write_master(master, b"\x5a")

    check_image(0x08000000, part, False)
    check_image(0x08003000, boot, True)
    check_image(0x08013000, demo, False)
    check_image(0x083ff000, cfg, False)
    assert read_exact(master, 1) == b"\xdb"
    assert read_exact(master, 2) == b"\x00\x05"
    write_master(master, b"\x5a")
    rc = proc.wait(timeout=10)
    err = proc.stderr.read()
    assert rc == 0, f"provision exit {rc}: {err}"
    assert "firmware write complete" in err, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  provision writes partition table, bootloader, firmware and config")

# 8. --ensure-firmware skips flash writes when the firmware is already running
master, tty, slave = open_pty()
proc = subprocess.Popen(
    [binary, "--ensure-firmware", "--no-power", "--tty", tty,
     "--firmware-dir", str(fwdir)],
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    buf = b""
    end = time.time() + 4
    while b"$PAIR382,1*2E\r\n" not in buf and time.time() < end:
        r, _, _ = select.select([master], [], [], 0.1)
        if r:
            buf += os.read(master, 4096)
    assert b"$PAIR382,1*2E\r\n" in buf, f"missing wake command: {buf!r}"
    write_master(master, b"$PAIR001,382,0*32\r\n")
    rc = proc.wait(timeout=5)
    err = proc.stderr.read()
    assert rc == 0, f"ensure-firmware exit {rc}: {err}"
    assert "already running" in err and "no flash write needed" in err, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  --ensure-firmware skips flash writes when firmware is running")

# 9. --ensure-firmware auto-provisions when the chip is stuck in BROM
master, tty, slave = open_pty()
proc = subprocess.Popen(
    [binary, "--ensure-firmware", "--no-power", "--tty", tty,
     "--firmware-dir", str(fwdir)],
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    buf = b""
    end = time.time() + 6
    idx = -1
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.1)
        if r:
            buf += os.read(master, 4096)
        if b"\xa0" in buf:
            idx = buf.index(b"\xa0")
            break
    assert idx >= 0, "no BROM probe after the 921600 wake failure"
    write_master(master, b"\x5f")
    serve_brom_provision(master, da, part, boot, demo, cfg)
    rc = proc.wait(timeout=15)
    err = proc.stderr.read()
    assert rc == 0, f"ensure-firmware BROM exit {rc}: {err}"
    assert "GNSS is in BROM" in err, err
    assert "automatic GNSS firmware provisioning complete" in err, err
    assert "firmware write complete" in err, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  --ensure-firmware auto-provisions a BROM receiver")

# 9. on-demand daemon: standby at start, wakes on client, powers off on idle, re-wakes
master, tty, slave = open_pty()
sock = tmp / "ondemand.sock"
proc = start_daemon(tty, sock, wait="5", extra=("--idle-timeout", "1"))
try:
    deadline = time.time() + 3
    while not sock.exists() and time.time() < deadline:
        time.sleep(0.05)
    assert sock.exists(), "on-demand daemon did not create socket"
    # Verify no init traffic sent while idle in standby
    r, _, _ = select.select([master], [], [], 0.3)
    assert not r, "on-demand daemon touched tty before any client connected"
    # First client connects -> wakes receiver and gets NMEA
    c1 = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    c1.settimeout(4)
    c1.connect(str(sock))
    serve_airoha_init(master)
    time.sleep(0.2)
    write_master(master, VALID)
    data = b""
    while VALID not in data:
        data += c1.recv(1024)
    c1.close()
    # Wait past idle timeout (1s) so daemon deactivates receiver
    time.sleep(2.2)
    # Second client connects -> wakes receiver again and gets NMEA
    c2 = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    c2.settimeout(4)
    c2.connect(str(sock))
    serve_airoha_init(master)
    time.sleep(0.2)
    write_master(master, RMC)
    data2 = b""
    while RMC not in data2:
        data2 += c2.recv(1024)
    c2.close()
    proc.send_signal(signal.SIGTERM)
    rc = proc.wait(timeout=5)
    err = proc.stderr.read()
    assert rc == 0, f"on-demand daemon SIGTERM exit {rc}: {err}"
    assert "serving NMEA on-demand" in err, err
    assert "powering off GNSS receiver" in err, err
    assert err.count("activating GNSS receiver for client") >= 2, err
finally:
    if proc.poll() is None:
        proc.kill()
    os.close(master); os.close(slave)
print("ok  on-demand daemon stays off at start, powers off on idle, and re-wakes")

PY

PAT="$REPO/configs/kernel/patches"
p26="$PAT/0026-gnss-airoha-gps-power.patch"
p27="$PAT/0027-elish-airoha-gps-dts.patch"
grep -q 'compatible = "airoha,ag3335-gps"' "$p26" || fail "0026 missing airoha compatible"
grep -q 'AIROHA_GPS_POWER_CTRL' "$p26" || fail "0026 missing power ioctl"
grep -q 'Documentation/devicetree/bindings/gnss/airoha,ag3335-gps.yaml' "$p26" || fail "0026 missing binding"
grep -q 'drivers/misc/airoha_gps.c' "$p26" || fail "0026 driver must live under drivers/misc (built-in with CONFIG_GNSS=m)"
grep -q 'obj-$(CONFIG_AIROHA_GPS)' "$p26" || fail "0026 missing drivers/misc Makefile wiring"
grep -q 'uart5: serial@994000' "$p27" || fail "0027 missing uart5 node"
grep -q 'qup_uart5_default' "$p27" || fail "0027 missing qup_uart5_default"
grep -q 'serial1 = &uart5;' "$p27" || fail "0027 missing serial1 alias"
grep -q 'ldo-gpios = <&tlmm 46 GPIO_ACTIVE_HIGH>;' "$p27" || fail "0027 missing ldo-gpios"
grep -q 'enable-gpios = <&tlmm 158 GPIO_ACTIVE_HIGH>;' "$p27" || fail "0027 missing enable-gpios"
grep -q 'gps_clk_default: gps-clk-default-state' "$p27" || fail "0027 missing PM8150 GPIO3 GNSS clock state"
grep -q 'pinctrl-0 = <&gps_clk_default>;' "$p27" || fail "0027 airoha-gps missing gps_clk_default pinctrl"
grep -q 'function = "func1";' "$p27" || fail "0027 gps_clk_default missing func1"
grep -q 'PAIR382,1\*2E' "$SRC" || fail "gnss helper missing PAIR382 wake"
grep -q 'PAIR002\*38' "$SRC" || fail "gnss helper missing PAIR002 power-on"
grep -q 'DEFAULT_BAUD.*921600' "$SRC" || fail "gnss helper default baud is not 921600"
grep -qx 'CONFIG_AIROHA_GPS=y' "$REPO/configs/kernel/fragments/96-gps-airoha.config" || fail "missing gps config fragment"
grep -qx 'CONFIG_AIROHA_GPS=y' "$REPO/configs/kernel/config-requirements" || fail "missing CONFIG_AIROHA_GPS requirement"
grep -q 'serial1 = &uart5;' "$REPO/scripts/build-kernel.sh" || fail "build-kernel missing GPS guard"
grep -q 'nmea-socket=/run/elish-airoha-gnss/nmea.sock' "$REPO/packages/local/elish-airoha-gnss/50-airoha-gps.conf" || fail "missing geoclue nmea socket drop-in"
grep -q "ExecStartPre=-/usr/bin/elish-airoha-gnss --ensure-firmware" "$REPO/packages/local/elish-airoha-gnss/elish-airoha-gnss.service" || fail "service missing auto-provision pre-start"
grep -q "install='elish-airoha-gnss.install'" "$REPO/packages/local/elish-airoha-gnss/PKGBUILD" || fail "PKGBUILD missing install script"
grep -q "systemctl enable elish-airoha-gnss.service" "$REPO/packages/local/elish-airoha-gnss/elish-airoha-gnss.install" || fail "install script does not enable the service"
for fw in ag3335_bootloader.bin gnss_config.bin gnss_demo.bin partition_table.bin slave_da_UART.bin; do
    grep -q "$fw" "$REPO/packages/local/elish-airoha-gnss/PKGBUILD" || fail "PKGBUILD missing firmware $fw"
done
grep -q "web1n/proprietary_vendor_xiaomi_elish" "$REPO/scripts/build-local-pkgs.sh" || fail "build-local-pkgs missing pinned Airoha firmware source"
grep -q 'usr/lib/firmware/airoha' "$REPO/packages/local/elish-airoha-gnss/PKGBUILD" || fail "PKGBUILD does not install the Airoha firmware tree"
grep -q '/etc/geoclue/conf.d/50-airoha-gps.conf' "$REPO/packages/local/elish-airoha-gnss/PKGBUILD" || fail "PKGBUILD does not install the GeoClue drop-in"
grep -q 'NOTICE' "$REPO/packages/local/elish-airoha-gnss/PKGBUILD" || fail "PKGBUILD missing firmware NOTICE"
if [ -e "$REPO/configs/rootfs/etc/geoclue/conf.d/50-airoha-gps.conf" ]; then fail "GeoClue drop-in must be package-owned, not duplicated in rootfs overlay"; fi
grep -q 'ExecStopPost=-/usr/bin/elish-airoha-gnss --power-off' "$REPO/packages/local/elish-airoha-gnss/elish-airoha-gnss.service" || fail "service missing power-off stop hook"
grep -q 'systemctl stop elish-airoha-gnss.service' "$REPO/packages/local/elish-airoha-gnss/elish-airoha-gnss-sleep" || fail "sleep hook missing pre stop"
grep -q '^geoclue$' "$REPO/configs/rootfs/packages.list" || fail "geoclue not listed explicitly"
if git -C "$REPO" ls-files | grep -Ei 'airoha.*\.(bin|mbn|elf)$|firmware/airoha/' >/dev/null; then
    fail "Airoha firmware blobs must not be tracked"
fi
ok "static GPS kernel, service and GeoClue wiring"
echo "  all GPS tests passed"
