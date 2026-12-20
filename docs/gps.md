# GPS / GNSS (Airoha AG3335)

## Hardware and upstream evidence

The Wi-Fi Xiaomi Pad 5 Pro (`elish`) has no MPSS baseband or SDX55 modem, but
it does carry an Airoha AG3335 GNSS receiver on QUP0 SE5:

- LineageOS `android_device_xiaomi_elish` lists
  `vendor/etc/gnss/ag3335_bootloader.bin`, `gnss_config.bin`,
  `gnss_demo.bin`, `partition_table.bin`, `slave_da_UART.bin`,
  `airoha.hardware.anld` and `android.hardware.gnss@2.1-service-airoha`;
  its init rules give `/dev/ttyHS1` to the GPS user.
- Downstream `elish-sm8250.dtsi` enables `&qupv3_se5_4uart`; downstream
  `kona-qupv3.dtsi` defines `qcom,qup_uart@994000` with `GIC_SPI 606` and
  wake byte `0xFD`. Downstream `kona-pinctrl.dtsi` maps the four-wire UART:
  GPIO12 CTS, GPIO13 RTS, GPIO14 TX, GPIO15 RX.
- Downstream `drivers/airoha/airoha_gps_driver.c` matches the board node
  compatible `bcm4775`, reads `gps-ldo = <&tlmm 46 GPIO_ACTIVE_LOW>` and
  selects `gps_enable_active/suspend` pinctrl states on GPIO158 (high = on,
  low = suspend). It exposes `/dev/airoha_gps` and accepts
  `OPEN`/`CLOSE`/`DI`/`DF` writes; the vendor HAL additionally uses
  ioctls `0xc0ad` (power), `0xc0ae` (host wake) and `0xc0af` (DCXO type;
  type 1 is reported by the public probe on AG3335).
- The downstream `bcm4775` node also applies
  `pinctrl-0 = <&gps_clk_default>`. That state configures **PM8150 GPIO3**
  as `function = "func1"`, `output-low`, `bias-disable`,
  `power-source = <0>`, providing the clock the GNSS firmware needs after
  the bootloader jumps to `gnss_demo.bin`. The mainline kernel supports this
  PMIC pinctrl state; patch 0027 now applies it from the `airoha-gps` node
  (B-220).
- Mainline `uart6` (`serial@998000`, alias `serial0`) is Bluetooth and
  remains `ttyHS0`; `uart5` (`serial@994000`, alias `serial1`) is the
  GNSS port and appears as `ttyHS1`.

## Implementation

### Kernel (patches 0026–0027)

- `0026-gnss-airoha-gps-power.patch` adds `drivers/misc/airoha_gps.c` and
  `Documentation/devicetree/bindings/gnss/airoha,ag3335-gps.yaml`. The driver
  binds `airoha,ag3335-gps`, takes `ldo-gpios` (GPIO46) and
  `enable-gpios` (GPIO158), and creates `/dev/airoha_gps`. It keeps the
  vendor ioctl numbers: `0xc0ad` power on/off (power-up runs LDO then enable,
  power-down reverses the order), `0xc0ae` optional wake line, `0xc0af`
  returns DCXO type 1; writes `OPEN/CLOSE/DI/DF` are accepted for
  compatibility with diagnostic tools. The driver lives under `drivers/misc`
  because `drivers/Makefile` descends into `drivers/gnss/` only when
  `CONFIG_GNSS=y`, while elish keeps the GNSS subsystem modular
  (`CONFIG_GNSS=m`); see bug.md B-219.
- `0027-elish-airoha-gps-dts.patch` adds `uart5: serial@994000` and
  `qup_uart5_default` (GPIO12–15, function `qup5`) to `sm8250.dtsi`,
  enables `&uart5`, adds `serial1 = &uart5`, adds the `airoha-gps` node,
  and adds `gps_clk_default` on `&pm8150_gpios` GPIO3
  (`function = "func1"`, `power-source = <0>`, `bias-disable`,
  `input-disable`, `output-low`); the `airoha-gps` node references that
  state through `pinctrl-names = "default"` and
  `pinctrl-0 = <&gps_clk_default>`. The platform driver core applies the
  default pinctrl state when the driver binds, so the GNSS clock is enabled
  before the receiver is powered on. All four elish DTBs (CSOT/BOE x
  Goodix/FPC) carry the change; CSOT and BOE are independent of GPS.
- `configs/kernel/fragments/96-gps-airoha.config` sets
  `CONFIG_AIROHA_GPS=y`. `configs/kernel/config-requirements` locks
  `CONFIG_SERIAL_QCOM_GENI=y`, `CONFIG_QCOM_GENI_SE=y`, `CONFIG_GNSS=m`,
  `CONFIG_GNSS_SERIAL=m`; `scripts/build-kernel.sh` checks
  `CONFIG_SERIAL_QCOM_GENI_UART_PORTS=8` and the DTS/driver wiring,
  including the `gps_clk_default` pinctrl.

### Userspace package and GeoClue

`packages/local/elish-airoha-gnss` (1.0.0-2) installs
`/usr/bin/elish-airoha-gnss`, `elish-airoha-gnss.service`, the
`systemd-sleep` hook `/usr/lib/systemd/system-sleep/elish-airoha-gnss`, the
GeoClue drop-in `/etc/geoclue/conf.d/50-airoha-gps.conf`, the five AG3335
firmware images under `/usr/lib/firmware/airoha/`, and an install scriptlet
that enables `elish-airoha-gnss.service`. The service unit runs
`elish-airoha-gnss --ensure-firmware` as `ExecStartPre` so an unprogrammed
receiver is provisioned automatically on first start. The tool has these
modes:

- `--daemon` (default): powers the receiver through `/dev/airoha_gps`, opens
  `/dev/ttyHS1` at **921600** 8N1, sends `$PAIR382,1*2E` until it receives
  `$PAIR001,382,0` (sleep-lock wake, required before other commands), then
  sends `$PAIR002*38` until it receives the final `$PAIR001,002,0` (GNSS
  subsystem/DSP/RF/PE/clock power-on). It then validates NMEA checksums and
  standard talkers (`GN`, `GP`, `GL`, `GA`, `GB`, `BD`, `GQ`,
  `GI`), drops Airoha proprietary debug lines (`$DACFOC_info`, `$PAIR`,
  …) and forwards standard NMEA sentences on
  `/run/elish-airoha-gnss/nmea.sock`. SIGTERM powers the receiver off. It
  exits non-zero with a sanitized serial preview when no NMEA arrives, so
  systemd restarts it with a visible journal error.
- `--probe`: scans baud rates (default `921600,115200,230400,9600`),
  sending the same wake/power-on sequence at each rate, and reports standard
  NMEA/PAIR presence without writing flash; exit 0 when NMEA is seen, 1
  otherwise.
- `--no-write`: performs the BROM handshake, uploads the DA to RAM, syncs
  with the DA (4-byte complement challenge; the vendor DA switches its UART
  to 921600) and prints the 18-byte flash report; never erases or writes
  flash.
- `--provision`: writes `partition_table.bin`, `ag3335_bootloader.bin`,
  `gnss_demo.bin` and `gnss_config.bin` at `0x08000000`, `0x08003000`,
  `0x08013000` and `0x083ff000`, padded with `0xff` to 4 KiB and protected
  by per-packet/whole-image checksums. It only runs with `--confirm-write`;
  `--format` is a separate opt-in that erases the GNSS chip's 4 MiB flash
  before writing; `--bootloader-only` writes only the partition table and
  bootloader.
- `--ensure-firmware`: checks for a running application at 921600 first and
  leaves the flash untouched when the receiver answers `$PAIR382`. If the
  receiver does not answer, it resets once and requires a BROM `0x5f`
  response at 115200 before automatically running the equivalent of
  `--provision --format --confirm-write` with the packaged firmware. This is
  what the service runs as `ExecStartPre`; a receiver that is neither at
  921600 nor in BROM is never written to.
- `--power-on` / `--power-off`: direct control for diagnostics and the
  service stop hook.

`packages/local/elish-airoha-gnss/50-airoha-gps.conf` installs
`/etc/geoclue/conf.d/50-airoha-gps.conf`, enabling GeoClue's
`[network-nmea]` source with `nmea-socket=/run/elish-airoha-gnss/nmea.sock`;
GeoClue 2.8.2 on the device has the `nmea-socket` option and loads
`/etc/geoclue/conf.d/`. Fresh images also enable the service in
`scripts/build-rootfs.sh`; on existing installations the package's
`post_install`/`post_upgrade` runs `systemctl enable` so the next boot starts
it automatically.

## Firmware handling

The package carries these proprietary AG3335 images under
`/usr/lib/firmware/airoha/`:

- `slave_da_UART.bin` (RAM download agent used for provisioning)
- `partition_table.bin` (flash layout at 0x08000000)
- `ag3335_bootloader.bin` (0x08003000)
- `gnss_demo.bin` (GNSS firmware, 0x08013000)
- `gnss_config.bin` (configuration, 0x083ff000)

The blobs are never tracked in git (AGENTS.md hard constraint 3 and
`tests/test-gps-airoha.sh` enforce this). `scripts/build-local-pkgs.sh`
downloads them during the package build from the pinned public vendor mirror
`web1n/proprietary_vendor_xiaomi_elish` at commit
`c4163907a263f4568b62ba1412f719b501cf7dab`; `makepkg` verifies the SHA-256
sums recorded in the package `PKGBUILD` before installing them into the
package. This was explicitly authorised for the Airoha images so a fresh
image or `pacman -S elish-airoha-gnss` no longer depends on manually copying
vendor files. `NOTICE` records their proprietary provenance.

On startup, `elish-airoha-gnss.service` runs
`elish-airoha-gnss --ensure-firmware` (with failure ignored so the daemon
still reports its own diagnostic): it first tries the running firmware at
921600 and exits without writing when `$PAIR382` is acknowledged. Only when
that fails and the receiver answers the BROM handshake at 115200 does it run
automatic `--provision --format --confirm-write` from the packaged files;
this makes a blank AG3335 flash usable out of the box. If the receiver is
neither at 921600 nor in BROM, no flash write happens. Manual `--provision`
still requires `--confirm-write` and `--no-write` remains available for a
read-only report. On the test unit the untouched flash was provisioned
manually before this automation existed; `--no-write` reported
`manufacturer=00ef device=0060/0016 mount=00000000 base=08000000
size=00400000`, after which the bootloader logged at 921600
(`set CP10 and CP11 Full Access`, `hal_clock_set_pll_dcm_init`,
`hal_emi_configure`, `rising freq to 384m`, `hal_flash_init`,
`Jump to addr 0x8013000`) and the GNSS firmware identified itself as
`AG3335M_V1.3.0.tms_1_20210628`.

## Operation and verification

On the tablet:

```sh
# stop the daemon first: --probe power-cycles the receiver and reopens ttyHS1
systemctl stop elish-airoha-gnss.service
# non-destructive probe (wake + power on at 921600 baud, checks standard NMEA)
elish-airoha-gnss --probe --verbose
systemctl start elish-airoha-gnss.service
# BROM/DA report only (no flash write)
elish-airoha-gnss --no-write
# automatic path used by the service: only writes when BROM is confirmed
elish-airoha-gnss --ensure-firmware --verbose
# manual provisioning (still requires explicit confirmation):
elish-airoha-gnss --provision --format --confirm-write --verbose
systemctl status elish-airoha-gnss.service
journalctl -b -u elish-airoha-gnss.service --no-pager
# NMEA socket test while the service is running
python3 - <<'PY'
import socket, time
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(5)
s.connect("/run/elish-airoha-gnss/nmea.sock")
end = time.time() + 4
data = b""
while time.time() < end and data.count(b"\n") < 4:
    data += s.recv(4096)
print(data.decode("ascii", "replace")[:2000])
PY
```

The 2026-12-21 bring-up on the CSOT unit:

- 7.3.8-16 boot: `ttyHS1` appeared (`994000.serial`), GPIO12–15 were claimed
  by `qup5`, and `ttyHS0`/Bluetooth stayed healthy, but `/dev/airoha_gps`
  was missing (B-219).
- 7.3.8-17 boot: `airoha_gps` bound, `/dev/airoha_gps` existed, the receiver
  was in BROM/no valid firmware. After user-approved provisioning, the
  bootloader and GNSS firmware ran at 921600; NMEA initially stayed silent
  because PM8150 GPIO3 was still `normal/input` (B-220).
- With PM8150 GPIO3 temporarily set to `func1` + `output-low`, the helper
  woke the receiver with `$PAIR382,1*2E`, powered it on with `$PAIR002*38`,
  and streamed standard NMEA (`$GNGGA`, `$GNRMC`, `$GNGLL`, `$GNGSA`,
  `$GSV`, `$GNVTG`, `$GNZDA`; no-fix state indoors) on
  `/run/elish-airoha-gnss/nmea.sock`; the daemon filtered proprietary debug
  lines and stayed active.
- Patch 0027 now applies `gps_clk_default` permanently from the
  `airoha-gps` node. After the 7.3.8-18 reboot (Image sha256 `42a537e1…`,
  CSOT FPC DTB sha256 `4231468d…`), `/sys/kernel/debug/gpio` reports
  `gpio3 : out low func1 vin-0 no pull push-pull low atest-1 dtest-0`
  without any helper, the enabled `elish-airoha-gnss.service` starts at boot
  and serves NMEA on `/run/elish-airoha-gnss/nmea.sock`, and stopping it
  removes the socket and drives GPIO46/GPIO158 low (starting restores both
  high and the NMEA stream). `--probe` with the service stopped reports NMEA
  at 921600 and exits 0. Bluetooth `hci0`/`bluetooth`, NetworkManager and GDM
  remain active with zero failed systemd units.
- `elish-airoha-gnss 1.0.0-2` (packaged firmware, GeoClue drop-in, install
  enable hook and `ExecStartPre --ensure-firmware`) was installed on the CSOT
  unit; restarting the service logged `GNSS firmware already running; no
  flash write needed` and returned to an active NMEA stream (`NMEA_OK`).
- An indoor GPS-only capture (60 s socket + direct 20 s serial probe) found
  zero visible satellites across GPS/GLONASS/Galileo/BeiDou and no fix;
  search mode `$PAIR067,1,1,1,1,1,0`, elevation mask 5° and min SNR 9 dB-Hz
  were confirmed. Outdoor fix acquisition is still pending (see
  `docs/device-verification.md`).
- GeoClue consumes the socket when GNOME Location Services are enabled:
  `gsettings set org.gnome.system.location enabled true` is required because
  the shipped GNOME default is `false` (`where-am-i` otherwise fails with
  `AccessDenied: Geolocation disabled for UID 1000`). In a temporary test the
  daemon logged `client connected` and GeoClue returned its GeoIP/WiFi
  fallback location (no GNSS fix indoors), after which the default location
  setting was restored to `false`. Recorded in
  `docs/device-verification.md`.

Host verification is covered by `tests/test-gps-airoha.sh` (PTY emulation of
the daemon wake/power-on protocol, NMEA filtering, BROM/DA sync and
provisioning, `--ensure-firmware` fast-path and BROM auto-provision paths,
plus static kernel/service/GeoClue checks),
`scripts/check-kernel-quality.sh` (checkpatch, dt-binding, dtbs_check),
`scripts/check-kernel-config.sh`, and the package/cache quality gates. Device
verification is recorded in `docs/device-verification.md`.

## Risks and boundaries

- The AG3335 may ship with empty or non-bootable flash; the service's
  `ExecStartPre --ensure-firmware` now handles a confirmed BROM receiver
  automatically from the packaged images. Manual `--provision` still requires
  explicit `--confirm-write`; a receiver that does not answer at 921600 or in
  BROM is never written to.
- GPIO polarity/sequence follows the downstream Airoha driver (GPIO46 and
  GPIO158 active-high); the PMIC GPIO3 clock state is mandatory for firmware
  boot. Never probe unrelated GPIOs or buses.
- GPS applies to all elish DTBs; CSOT/BOE remain separate ESP images and the
  three-entry panel-specific boot menus. BOE users flash `esp-boe.img` (the
  kernel package always carries all four DTBs).
- Automatic provisioning happens only inside the service's
  `--ensure-firmware` pre-start and only after a BROM response; the daemon
  exits with a diagnostic preview when NMEA is absent, so a failed bring-up
  does not block GNSS startup or other location sources. GNOME Location
  Services default to off; enable them in Settings → Privacy → Location
  Services (or `gsettings set org.gnome.system.location enabled true`) for
  apps to receive locations.
- `--probe` power-cycles the receiver and reopens `/dev/ttyHS1`; stop
  `elish-airoha-gnss.service` before running it, then start the service
  again.
