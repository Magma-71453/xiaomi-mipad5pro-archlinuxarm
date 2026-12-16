# Power and charging

Two fuel gauges, the bq2597x charge pump and the suspend policy. Suspend/resume is
device-confirmed; charge rate and temperature rise are not quantified.

| Symptom | Root cause | Handling | Source of truth |
|---|---|---|---|
| Power reported at half | only `bq27z561-0` was read, `-1` missed (B-121) | enumerate every `type=Battery`, sum current and voltage | `configs/rootfs/usr/local/bin/elish-fastcharge` |
| PM8150B current too low | linear branch only, no charge pump | never treat that value as total input power | same |
| 9 V does not engage the pump | a 2:1 pump needs VBUS ≈ 2× VBAT | controlled by `elish-fastcharge.service` | `configs/rootfs/etc/systemd/system/elish-fastcharge.service` |
| Trim blocks reboots | historical `fstrim` `D` state | mask `fstrim.timer` in the rootfs | `scripts/build-rootfs.sh` |
| Power key shuts down unexpectedly (B-097) | grabbing one evdev node cannot cover every power-key source | keep the logind `HandlePowerKey` policy | `configs/rootfs/etc/systemd/logind.conf.d/10-power-key.conf` |

| Parameter | Value |
|---|---|
| Register entry | `/sys/bus/i2c/devices/15-0065/registers` |
| VBUS | ≥ 8,000,000 µV (9 V PDO) |
| VBAT | 3,400,000–4,350,000 µV |
| Temperature ceiling | 420 (42.0 °C) |
| Poll interval / exit | 10 s; pump off on exit |
| Over-current protection | 5 A |

The script's decision comes from a single pack and is not a full thermal-safety
guarantee for both packs. Do not write registers from a document; `current_max` is
the linear-branch input current limit, not a "pump unlock" interface. B-097 is a
power-key protection incident, not a suspend bug.

## Kernel-tree charging drivers (currently disabled, pending evaluation)

`linux-elish-7.3.8` (carried from `qualcomm-sm8250/linux` / `xiaomi-pipa`
heritage; see also `MollySophia/linux-mainline-pipa`, `pipa-mainline`,
`TheMojoMan/xiaomi-pipa`, and `Lw5959/xiaomi-elish-linux-6.18`) already
includes four charging/battery drivers whose matching DT nodes exist in
`sm8250-xiaomi-elish-common.dtsi`:

- `drivers/power/supply/dual_fuel_gauge_class.c` (`CONFIG_DUAL_FUEL_GAUGE`, node `xiaomi,dual-fuelgauge`)
- `drivers/power/supply/sc8551.c` (`CONFIG_CHARGER_SC8551`, nodes `southchip,sc8551-master@65` / `slave@66`)
- `drivers/power/supply/sc8551_cp_manager.c` (`CONFIG_CHARGER_SC8551_CP_MANAGER`, node `xiaomi,sc8551-cp-manager`)
- `drivers/power/supply/qcom_smbx.c` (`CONFIG_CHARGER_QCOM_SMB2`, node `pm8150b_charger` with `xiaomi,pps-enable`; the baseline config still names the retired symbol `CONFIG_CHARGER_QCOM_SMB5=y`)

Source audit details and trade-offs before enabling any of these:

- All four are currently unset in the resolved `.config`, so `elish-fastcharge`
  exits early when `/sys/bus/i2c/devices/15-0065/registers` is absent.
- **`CONFIG_DUAL_FUEL_GAUGE`** is read-only (aggregates `bq27z561_master` +
  `bq27z561_slave` into a single `xiaomi-dual-fuelgauge` power supply: summing
  `CURRENT_NOW`, `CHARGE_NOW`, `CHARGE_FULL`, `CHARGE_FULL_DESIGN`, and
  `CYCLE_COUNT`, taking the `CHARGE_FULL`-weighted average of `CAPACITY`, and
  taking `max()` of single-cell `VOLTAGE_NOW` and `TEMP`) and is lower risk
  than active charging drivers, though UPower's handling of three battery
  supplies (`bq27z561-0`, `bq27z561-1`, plus the aggregator) must be checked on
  hardware to avoid double-counting.
- **`sc8551_cp_manager.c` DT gap:** `sc8551_cpm_probe()` enables
  `auto_mode = true` by default and defers probe until `pm8150b_typec`,
  `pm8150b_charger`, `dual_fuelgauge`, `cp_master`, and `cp_slave` are all
  bound. However, `&pm8150b_typec` in `sm8250-xiaomi-elish-common.dtsi`
  currently only advertises `PDO_FIXED(5000, 3000, ...)` and
  `PDO_VAR(5000, 9000, 3000)` in `sink-pdos` — **there is no `PDO_PPS_APDO`**,
  so TCPM will never negotiate a PPS contract (`TCPM_PSY_PPS_ONLINE`) for the
  manager automatically unless a PPS APDO is added to DT (or debugfs
  `/sys/kernel/debug/sc8551_cp_manager/force` is used for controlled testing).
- Do **not** enable `CONFIG_CHARGER_SC8551_CP_MANAGER` or
  `CONFIG_CHARGER_QCOM_SMB2` blindly: active PPS/charge-pump control requires
  supervised real-device thermal and current verification (and re-checking
  suspend/resume) before replacing or retiring `elish-fastcharge`.

## Wireless stylus charging and magnetic accessories

- **Wireless pen charger (`idtp9418`):** not present in `linux-elish-7.3.8`
  (no driver or DT node). Sister-device reusable source:
  `nik012003/idtp9418-mainline` (ported from Xiaomi BSP for `xiaomi-nabu` /
  `xiaomi-elish` / `xiaomi-pipa`; I2C client exposing
  `/sys/class/power_supply/idtp9418`, magnetic Hall attachment, wireless pen
  charging, and pen Bluetooth MAC readback). Gated on confirming elish's I2C
  bus/address/IRQ/enable GPIOs from vendor DT and testing with a physical
  Xiaomi Smart Pen.
- **WGP stylus digitizer:** already built and wired (`CONFIG_TOUCHSCREEN_NT36523_SPI=m`,
  `drivers/input/touchscreen/nt36523/nt36xxx.c`, with `novatek,pen-support` and
  `novatek,wgp-stylus` in `sm8250-xiaomi-elish-common.dtsi`).
- **Magnetic pogo-pin keyboard (`hid-xiaomi-elish`):** `linux-elish-7.3.8`
  already ships `drivers/hid/hid-xiaomi-elish.c` (`CONFIG_HID_XIAOMI_ELISH`,
  USB `3206:3ffc`, wired into `drivers/hid/usbhid/hid-core.c` and
  `hid-quirks.c`) plus `&usb_2_hsphy` pinctrl (`gpio127`/`gpio155`). It is
  currently unset (`# CONFIG_HID_XIAOMI_ELISH is not set`): when enabled, it
  withholds phantom HID input from the always-present internal pogo MCU until a
  checksummed `A2` connection reply confirms the cover is physically attached.
  Enabling it changes `usbhid` group assignment for `3206:3ffc` on every boot
  and must be tested on hardware (cover attach/detach, OSK interaction, and
  suspend/resume) before turning on in a config fragment.

## Verification

```sh
ls /sys/class/power_supply/
grep -H . /sys/class/power_supply/*/type
cat /sys/class/power_supply/bq27z561-0/uevent
cat /sys/class/power_supply/bq27z561-1/uevent
systemctl status elish-fastcharge upower --no-pager
systemctl is-enabled fstrim.timer     # expect masked
```

Voltages and currents are usually µV/µA; convert to V×A and sum both packs with
the correct sign.

Device read-only observation (CSOT, 2026-12-17, 7.3.8 kernel `0849efbc…`, T6;
no driver load/unload): `/sys/class/power_supply` exposes three nodes:

- `bq27z561-0`: type=Battery, status=Discharging, capacity=59%,
  capacity_level=Normal, current_now=-565,000 µA, voltage_now=3,898,000 µV,
  temp=295, cycle_count=373.
- `bq27z561-1`: type=Battery, status=Discharging, capacity=60%,
  current_now=-572,000 µA, voltage_now=3,895,000 µV, temp=294,
  cycle_count=379.
- `tcpm-source-psy-…`: type=USB, online=0, current_now=0, current_max=0,
  voltage_now=0, voltage_max=0, voltage_min=0,
  usb_type=`[C] PD PD_PPS PD_SPR_AVS PD_PPS_SPR_AVS`, waiting_for_supplier=0.

`/sys/class/typec/port0` reports data_role=host [device], orientation=unknown,
port_type=[dual] source sink, power_operation_mode=default, power_role=source
[sink], preferred_role=sink, select_usb_power_delivery=[pd0],
supported_accessory_modes=none, usb_power_delivery_revision=3.0,
usb_typec_revision=1.2, vconn_source=no, waiting_for_supplier=0. No
partner/cable nodes are exposed and `/sys/class/extcon` is empty. This is a
read-only observation with the cable offline and both packs discharging;
charging remains not quantified and was not tested.

| Acceptance | Criterion | State |
|---|---|---|
| Dual-pack display | GNOME/UPower shows both packs | summation in tree, display not separately checked |
| Suspend/resume | power key wakes, session usable | device pass |
| Charging | PD contract, both packs, temperature observed together; pump stops when unplugged | not quantified (2026-12-17 read-only observation only: discharging, tcpm online=0) |
| Timer | `fstrim.timer` masked | device pass |

Prepare an on-site recovery path before suspending, and never inject `KEY_POWER`
remotely.
