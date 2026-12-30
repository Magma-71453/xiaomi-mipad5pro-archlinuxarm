#!/usr/bin/env python3
"""Offline checks for packages/android/os-switch (MIUI -> Linux A/B switcher APK).

Verifies:
  * the tracked APK is a valid zip with classes.dex and assets/bootctl
  * embedded official bootctl helper SHA-256 matches Magisk v28.1's pinned binary
  * APK SHA-256 matches the single whitelist pin in scripts/audit-hygiene.sh
  * MainActivity.java checks the _b slot suffix after set-active and never uses
    qbootctl or hardcoded credentials
"""
import hashlib
import pathlib
import re
import sys
import zipfile

REPO = pathlib.Path(__file__).resolve().parent.parent
APK_REL = "packages/android/os-switch/ElisSwitch.apk"
EXPECTED_APK_SHA = "187aaedaa7c7e95b6b7ba9826a61e9c8241d3c41b0cf54483e42f878c0261745"
EXPECTED_BOOTCTL_SHA = "36b977ecf13424091f3c8c6bb47e98bd318d7908e2070e417efe81a6460cdef6"


def main() -> int:
    apk = REPO / APK_REL
    assert apk.is_file(), f"missing prebuilt APK: {APK_REL}"
    apk_sha = hashlib.sha256(apk.read_bytes()).hexdigest()
    assert apk_sha == EXPECTED_APK_SHA, f"APK sha256 mismatch: {apk_sha}"

    with zipfile.ZipFile(apk) as zf:
        assert zf.testzip() is None, "APK zip CRC test failed"
        names = set(zf.namelist())
        assert "classes.dex" in names, "classes.dex missing from APK"
        assert "assets/bootctl" in names, "assets/bootctl missing from APK"
        boot_sha = hashlib.sha256(zf.read("assets/bootctl")).hexdigest()
        assert boot_sha == EXPECTED_BOOTCTL_SHA, f"embedded bootctl sha256 mismatch: {boot_sha}"
        # No bundled ELF executables outside the official bootctl asset (dex is Dalvik bytecode).
        for info in zf.infolist():
            if info.file_size > 0 and not info.filename.endswith("/"):
                with zf.open(info) as fh:
                    head = fh.read(4)
                assert head != b"\x7fELF" or info.filename == "assets/bootctl", (
                    f"unexpected ELF inside APK: {info.filename}"
                )

    audit = (REPO / "scripts/audit-hygiene.sh").read_text(encoding="utf-8")
    m_path = re.search(r'OS_SWITCH_APK_PATH="([^"]+)"', audit)
    m_sha = re.search(r'OS_SWITCH_APK_SHA256="([0-9a-f]{64})"', audit)
    assert m_path and m_path.group(1) == APK_REL, "audit-hygiene APK path pin drift"
    assert m_sha and m_sha.group(1) == EXPECTED_APK_SHA and m_sha.group(1) == apk_sha, (
        "audit-hygiene APK sha256 pin does not match the tracked APK"
    )

    src = REPO / "packages/android/os-switch/src/org/elish/osswitch/MainActivity.java"
    java = src.read_text(encoding="utf-8")
    assert "_b" in java and 'endsWith("_b")' in java, "MainActivity lacks _b suffix verification"
    assert "qbootctl" not in java, "MainActivity must use bootctl, not qbootctl"
    assert not re.search(r'(?:password|passwd)\s*=\s*"[^"\n]{3,}"', java, re.I), (
        "hardcoded password assignment in MainActivity.java"
    )
    prefixes = ["gh" + "p_", "gh" + "o_", "github" + "_pat_", "BEGIN " + "PRIVATE KEY", "BEGIN RSA " + "PRIVATE KEY"]
    for bad in prefixes:
        assert bad not in java, "suspicious token/key literal in MainActivity.java"

    print("  PASS APK sha256 pin matches repository and audit-hygiene.sh")
    print("  PASS APK valid zip with classes.dex and SHA-pinned official assets/bootctl")
    print("  PASS MainActivity.java verifies _b suffix, uses bootctl only, no hardcoded passwords")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except AssertionError as exc:
        print(f"  FAIL test-android-switcher: {exc}", file=sys.stderr)
        sys.exit(1)
