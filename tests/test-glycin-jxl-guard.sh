#!/usr/bin/env bash
# Offline regression test for the glycin-jxl CPU/nice guard (bug.md B-228).
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TWEAKS="$REPO/packages/local/elish-system-tweaks"
WRAPPER="$TWEAKS/elish-glycin-jxl"
CONF="$TWEAKS/glycin-jxl.conf"
PKGBUILD="$TWEAKS/PKGBUILD"
INSTALL="$TWEAKS/elish-system-tweaks.install"
BUILD_ROOTFS="$REPO/scripts/build-rootfs.sh"

CHECKS=0
PASS=0
FAIL=0

ok() {
    CHECKS=$((CHECKS + 1))
    PASS=$((PASS + 1))
    printf '  PASS %s\n' "$1"
}

bad() {
    CHECKS=$((CHECKS + 1))
    FAIL=$((FAIL + 1))
    printf '  FAIL %s\n' "$1"
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

printf '== test-glycin-jxl-guard: static checks ==\n'

if [ -x "$WRAPPER" ]; then
    ok "elish-glycin-jxl is executable"
else
    bad "elish-glycin-jxl is missing or not executable"
fi

if sh -n "$WRAPPER"; then
    ok "elish-glycin-jxl passes sh -n"
else
    bad "elish-glycin-jxl failed sh -n"
fi

if [ "$(head -n 1 "$WRAPPER")" = '#!/usr/bin/sh' ]; then
    ok "elish-glycin-jxl uses #!/usr/bin/sh"
else
    bad "elish-glycin-jxl must start with #!/usr/bin/sh"
fi

if grep -q '/usr/lib/glycin-loaders/2+/glycin-jxl' "$WRAPPER" \
    && ! grep -q '/usr/libexec/' "$WRAPPER"; then
    ok "elish-glycin-jxl targets Arch /usr/lib/glycin-loaders/2+/glycin-jxl (no /usr/libexec/)"
else
    bad "elish-glycin-jxl binary path wrong or references /usr/libexec/"
fi

if grep -qE '^exec /usr/bin/taskset --cpu-list 0 \\' "$WRAPPER" \
    && grep -qE '^[[:space:]]*/usr/bin/nice -n 10 \\' "$WRAPPER" \
    && grep -qE '^[[:space:]]*/usr/lib/glycin-loaders/2\+/glycin-jxl "\$@"$' "$WRAPPER" \
    && ! grep -q '/usr/bin/timeout' "$WRAPPER"; then
    ok "elish-glycin-jxl execs taskset(cpu 0) -> nice(-n 10) without wall-clock timeout"
else
    bad "elish-glycin-jxl exec chain mismatch (must use taskset+nice and no /usr/bin/timeout)"
fi

printf '== test-glycin-jxl-guard: config checks ==\n'

if grep -qx '\[loader:image/jxl\]' "$CONF" \
    && grep -qx '\[editor:image/jxl\]' "$CONF"; then
    ok "glycin-jxl.conf defines [loader:image/jxl] and [editor:image/jxl]"
else
    bad "glycin-jxl.conf missing loader or editor section"
fi

exec_count=$(grep -cx 'Exec=/usr/lib/elish/elish-glycin-jxl' "$CONF" || true)
if [ "$exec_count" -eq 2 ]; then
    ok "glycin-jxl.conf has exactly 2 Exec=/usr/lib/elish/elish-glycin-jxl lines"
else
    bad "glycin-jxl.conf expected 2 Exec lines, got $exec_count"
fi

if grep -qxF 'Identifiers=0:\\xFF\\x0A;0:\\x00\\x00\\x00\\x0CJXL\\x20\\x0D\\x0A\\x87\\x0A;' "$CONF" \
    && grep -qx 'Extension=jxl' "$CONF" \
    && grep -qx 'Creator=true' "$CONF" \
    && grep -qx 'CreatorEncodingQuality=true' "$CONF" \
    && grep -qx 'CreatorMemoryFormats=R8g8b8' "$CONF"; then
    ok "glycin-jxl.conf preserves Arch glycin 2.2.6 loader/editor keys"
else
    bad "glycin-jxl.conf missing expected loader/editor keys"
fi

printf '== test-glycin-jxl-guard: packaging checks ==\n'

if grep -qx 'pkgrel=5' "$PKGBUILD" \
    && grep -q 'install -Dm755 "\$srcdir/elish-glycin-jxl"' "$PKGBUILD" \
    && grep -q '"\$pkgdir/usr/lib/elish/elish-glycin-jxl"' "$PKGBUILD" \
    && grep -q 'install -Dm644 "\$srcdir/glycin-jxl.conf"' "$PKGBUILD" \
    && grep -q '"\$pkgdir/usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf"' "$PKGBUILD" \
    && ! grep -q '/usr/share/glycin-loaders/' "$PKGBUILD"; then
    ok "PKGBUILD installs zero-conflict /usr/local/share override without touching /usr/share/glycin-loaders/"
else
    bad "PKGBUILD packaging check failed"
fi

if python3 - "$TWEAKS" <<'PY'; then
import hashlib, os, re, sys
d = sys.argv[1]
txt = open(os.path.join(d, "PKGBUILD"), encoding="utf-8").read()
sources = re.findall(r"'([^']+)'", txt.split("source=(", 1)[1].split(")", 1)[0])
sums = re.findall(r"'([0-9a-f]{64})'", txt.split("sha256sums=(", 1)[1].split(")", 1)[0])
assert sources and len(sources) == len(sums), (sources, sums)
for name, expected in zip(sources, sums):
    actual = hashlib.sha256(open(os.path.join(d, name), "rb").read()).hexdigest()
    assert actual == expected, f"{name}: {actual} != {expected}"
assert "elish-glycin-jxl" in sources and "glycin-jxl.conf" in sources
PY
    ok "PKGBUILD sha256sums match every source() file byte-for-byte"
else
    bad "PKGBUILD sha256sums mismatch"
fi

if grep -q 'glycin-jxl guard' "$INSTALL"; then
    ok "elish-system-tweaks.install mentions glycin-jxl guard"
else
    bad "elish-system-tweaks.install does not mention glycin-jxl guard"
fi

if python3 - "$BUILD_ROOTFS" <<'PY'; then
import sys
txt = open(sys.argv[1], encoding="utf-8").read()
fn = txt.split("verify_rootfs_payload()", 1)[1].split("\ncustomise()", 1)[0]
blk = fn.split('if [ "$SKIP_LOCAL_PKGS" -eq 0 ]; then', 1)[1]
for needle in [
    "usr/lib/elish/elish-glycin-jxl",
    "usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf",
    "Exec=/usr/lib/elish/elish-glycin-jxl",
    "usr/bin/taskset",
    "usr/bin/nice",
]:
    assert needle in blk, f"missing {needle!r} in verify_rootfs_payload()"
assert "usr/bin/timeout" not in blk, "verify_rootfs_payload() must not require /usr/bin/timeout for glycin-jxl"
PY
    ok "scripts/build-rootfs.sh verify_rootfs_payload() guards wrapper, conf, and tools"
else
    bad "scripts/build-rootfs.sh verify_rootfs_payload() missing glycin-jxl guards"
fi

printf '== test-glycin-jxl-guard: behavioral checks ==\n'

if python3 - "$WRAPPER" "$WORK" <<'PY'; then
import json, os, subprocess, sys

wrapper_src = open(sys.argv[1], encoding="utf-8").read()
work = sys.argv[2]

probe = os.path.join(work, "probe-jxl")
with open(probe, "w", encoding="utf-8") as f:
    f.write(
        "#!/usr/bin/env python3\n"
        "import json, os, sys\n"
        "print(json.dumps({'argv': sys.argv[1:], 'affinity': sorted(os.sched_getaffinity(0)), 'nice': os.nice(0)}))\n"
    )
os.chmod(probe, 0o755)

probe_wrapper = os.path.join(work, "wrap-probe")
patched = wrapper_src.replace("/usr/lib/glycin-loaders/2+/glycin-jxl", probe)
assert patched != wrapper_src
with open(probe_wrapper, "w", encoding="utf-8") as f:
    f.write(patched)
os.chmod(probe_wrapper, 0o755)

parent_nice = os.nice(0)
res = subprocess.run([probe_wrapper, "--dbus-fd", "13"], capture_output=True, text=True, check=True)
data = json.loads(res.stdout.strip())
assert data["argv"] == ["--dbus-fd", "13"], data
assert data["affinity"] == [0], data
expected_nice = min(parent_nice + 10, 19)
assert data["nice"] == expected_nice, (data, parent_nice, expected_nice)
PY
    ok "behavioral probe: argv intact, affinity={0}, nice+10"
else
    bad "behavioral probe failed"
fi

printf '== test-glycin-jxl-guard: %d checks, %d passed, %d failed ==\n' "$CHECKS" "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
