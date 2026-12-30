#!/usr/bin/env python3
"""Reproducible build of the MIUI/Android ElisSwitch APK without Gradle.

Requires JDK 11+ (javac, keytool), Android SDK build-tools (aapt2, d8, zipalign)
and platform android-34 android.jar, plus official Magisk v28.1 APK (used solely
to extract its bundled official assets/bootctl helper with pinned SHA-256).
"""
import argparse, hashlib, os, shutil, subprocess, zipfile
from pathlib import Path

MAGISK_URL = "https://github.com/topjohnwu/Magisk/releases/download/v28.1/Magisk-v28.1.apk"
MAGISK_SHA256 = "8bfd3346b3da5814f82eff6f1b1b5fedd0ad585f39a25709b23eb54aac45691d"
BOOTCTL_SHA256 = "36b977ecf13424091f3c8c6bb47e98bd318d7908e2070e417efe81a6460cdef6"
FIXED_ZIP_DATE = (2026, 12, 29, 0, 0, 0)


def sha256_file(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def run(cmd, timeout=120):
    p = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)
    if p.returncode != 0:
        raise SystemExit(f"Command failed ({p.returncode}): {cmd[0]}\n{p.stdout}\n{p.stderr}")
    return p.stdout


def main():
    ap = argparse.ArgumentParser(description="Build and sign ElisSwitch APK reproducibly")
    here = Path(__file__).resolve().parent
    ap.add_argument("--src", type=Path, default=here, help="Directory containing AndroidManifest.xml, res/, src/")
    ap.add_argument("--sdk", type=Path, default=Path(os.environ.get("ANDROID_SDK_ROOT", "")), help="Android SDK root")
    ap.add_argument("--magisk-apk", type=Path, help="Local official Magisk-v28.1.apk (avoids download)")
    ap.add_argument("--out", type=Path, default=here / "ElisSwitch.apk", help="Output signed APK path")
    ap.add_argument("--keystore", type=Path, help="Existing keystore (default: generated local test keystore in build dir)")
    ap.add_argument("--ks-pass", default="android", help="Keystore/key password (default: standard public debug pass 'android')")
    args = ap.parse_args()

    src = args.src.resolve()
    sdk = args.sdk.resolve() if str(args.sdk) else None
    if not sdk or not sdk.exists():
        raise SystemExit("Pass --sdk or set ANDROID_SDK_ROOT")
    bts = sorted((sdk / "build-tools").iterdir(), reverse=True)
    bt = bts[0]
    ajars = sorted((sdk / "platforms").glob("android-*/android.jar"))
    aj = ajars[-1]
    work = here / ".build-apk"
    if work.exists():
        shutil.rmtree(work)
    (work / "classes").mkdir(parents=True)

    # 1. Extract and verify official bootctl helper
    mag = args.magisk_apk
    if not mag:
        raise SystemExit(f"Provide --magisk-apk pointing to official Magisk v28.1 APK ({MAGISK_URL})")
    if sha256_file(mag) != MAGISK_SHA256:
        raise SystemExit("Magisk APK SHA-256 mismatch")
    with zipfile.ZipFile(mag) as z:
        bootctl = z.read("assets/bootctl")
    if hashlib.sha256(bootctl).hexdigest() != BOOTCTL_SHA256:
        raise SystemExit("Embedded bootctl SHA-256 mismatch")
    (work / "assets").mkdir(exist_ok=True)
    (work / "assets/bootctl").write_bytes(bootctl)

    # 2. Compile resources, Java, DEX, link, zipalign
    aapt2 = bt / ("aapt2.exe" if (bt / "aapt2.exe").exists() else "aapt2")
    run([aapt2, "compile", "--dir", src / "res", "-o", work / "res.zip"])
    java_files = [str(p) for p in sorted((src / "src").rglob("*.java"))]
    run(["javac", "-encoding", "UTF-8", "--release", "8", "-cp", aj, "-d", work / "classes"] + java_files)
    classes = [str(p) for p in (work / "classes").rglob("*.class")]
    d8 = bt / ("d8.bat" if (bt / "d8.bat").exists() else "d8")
    run([d8, "--lib", aj, "--output", work] + classes)
    run([aapt2, "link", "-o", work / "unsigned.apk", "-I", aj, "--manifest", src / "AndroidManifest.xml",
         work / "res.zip", "-A", work / "assets", "--java", work / "gen"])
    with zipfile.ZipFile(work / "unsigned.apk", "a", compression=zipfile.ZIP_STORED) as z:
        zi = zipfile.ZipInfo("classes.dex", date_time=FIXED_ZIP_DATE)
        zi.compress_type = zipfile.ZIP_STORED
        z.writestr(zi, (work / "classes.dex").read_bytes())
    run([bt / ("zipalign.exe" if (bt / "zipalign.exe").exists() else "zipalign"), "-f", "4", work / "unsigned.apk", work / "aligned.apk"])

    ks = args.keystore or (Path.home() / ".cache" / "elish-apk-build" / "debug.keystore")
    ks.parent.mkdir(parents=True, exist_ok=True)
    if not ks.exists():
        run(["keytool", "-genkeypair", "-keystore", ks, "-storepass", args.ks_pass, "-keypass", args.ks_pass,
             "-alias", "elish", "-keyalg", "RSA", "-keysize", "2048", "-validity", "3650",
             "-dname", "CN=Elish OS Switch, OU=elish, O=elish"])
    apksigner_jar = bt / "lib" / "apksigner.jar"
    args_out = args.out.resolve()
    args_out.parent.mkdir(parents=True, exist_ok=True)
    if args_out.exists():
        args_out.unlink()
    run(["java", "-jar", apksigner_jar, "sign", "--ks", ks, "--ks-key-alias", "elish",
         "--ks-pass", "pass:" + args.ks_pass, "--key-pass", "pass:" + args.ks_pass,
         "--out", args_out, work / "aligned.apk"])
    run(["java", "-jar", apksigner_jar, "verify", args_out])
    print("APK:", args_out)
    print("SHA256:", sha256_file(args_out))


if __name__ == "__main__":
    main()
