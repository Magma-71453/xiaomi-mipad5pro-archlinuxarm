# Power and charging

Two fuel gauges, two SC8551 charge pumps (master/slave), the PM8150B SMB5
direct charger and the suspend policy. Fast charging is driven in the kernel
by `sc8551-cp-manager` through the TCPM PPS interface (patch `0013`, fragment
`93-charging-fast.config`). User-facing pause and 50/80/90 % charge limits
are driven by the standalone `elish-charge-control` package (backend, service
and GTK app) and kernel patches `0014`–`0016`; the GTK app and desktop entry
follow the Chinese or English locale. The legacy
`elish-fastcharge` userspace script and service were removed in B-209; do not
reintroduce raw register writes.

| Symptom | Root cause | Handling | Source of truth |
|---|---|---|---|
| Power reported at half | only `bq27z561-0` was read, `-1` missed (B-121) | `dual_fuel_gauge` aggregates both packs into `/sys/class/power_supply/battery`; sum every `type=Battery` when reading raw nodes | `drivers/power/supply/dual_fuel_gauge_class.c`, `configs/kernel/fragments/93-charging-fast.config` |
| PM8150B current too low | linear branch only, no charge pump | never treat the PM8150B value as total pack power; read `/sys/class/power_supply/battery` | same |
| 9 V contract does not engage the pump | a 2:1 pump needs VBUS ≈ 2×VBAT and a PPS contract | `sc8551-cp-manager` exits the fixed contract to PPS and enables master, then slave at target ≥ 3 A | `drivers/power/supply/sc8551_cp_manager.c`, patch `0013` |
| Over-temperature | fast charging raises pack temperature | 50 °C throttle to 2 A; 55 °C hard cutoff stops both pumps, exits PPS, restores SMB5 direct with a static 1.5 A input limit and locks until < 50 °C | same plus DT `max-temp-decidegrees` and the SMB5 ICL override in patch `0013` |
| Gauge read failure | no fresh temperature/pack data | pumps off, SMB5 fallback, warn once | same |
| Suspend/resume leaves pumps armed | driver work continues across suspend | suspend/remove stops the pumps and restores SMB5; resume restarts regulation | same (`pm_sleep_ptr`) |
| Trim blocks reboots | historical `fstrim` `D` state | mask `fstrim.timer` in the rootfs | `scripts/build-rootfs.sh` |
| Power key shuts down unexpectedly (B-097) | grabbing one evdev node cannot cover every power-key source | keep the logind `HandlePowerKey` policy | `configs/rootfs/etc/systemd/logind.conf.d/10-power-key.conf` |

| Safety parameter | Value |
|---|---|
| Throttle | 50.0 °C (`max-temp-decidegrees = <500>`), target pack current capped at 2 A |
| Hard cutoff | 55.0 °C (driver default `max_temp + 50`), pumps off, PPS exited, SMB5 direct at static 1.5 A input; locked until pack temperature < 50.0 °C |
| Topoff | 80 % SOC (`topoff-soc-percent = <80>`), also VBAT ≥ FV + 20 mV or pump power < 8 W above 70 % SOC for 12 s; CV/EOC handed to SMB5; re-arms below `topoff_soc - 5` (75 %) after 120 s dwell |
| Hardware protection | BAT OVP 5.0 V, BUS OVP 12.3 V, AC OVP 13.0 V, BAT OCP 12 A, BUS OCP 4 A per pump (programmed at probe) |
| Charging path | master pump first; slave added only when target ≥ 3 A; SMB5 buck is stopped while pumps run |
| PPS envelope | 8–11 V (DT min/max PDO), input limit 6.2 A; 9 V / 6.1 A observed from the applied PD charger |
| SMB5 ICL control | patch `0013` cancels/disables AICL and latches the software ICL override for SMB5; `pm8150b-charger/current_max` reports the programmed register value (1.5 A during thermal lock, 3 A topoff/fallback) |
| CV target | 4.45 V normal, 4.55 V fast-charge (DT; driver fallback 4.48 V) |
| Regulation / safety tick | 1 s (`SC8551_CPM_REG_MS`) |

The safety cutoffs come from the higher of the two pack temperatures via
`dual_fuel_gauge`. `current_max` on the TCPM source supply is the PPS request
or linear input-current limit, not a "pump unlock" interface. Do not write
registers from a document; the kernel manager owns both pumps.

## Charge pause, charge limit and simulated bypass (7.3.8-13)

The standalone `elish-charge-control` package (published by the self-hosted
`[elish]` repository) ships the GNOME app **Charging Control**
(`/usr/local/bin/elish-charge-control-app`, desktop entry
`org.elish.ChargingControl.desktop`) and the service. The app edits three
values: the master enable switch, a pause-charging switch, and a charge limit
restricted to 50, 80 or 90 percent. The controls are a draft until the top-right **Apply**
button is pressed; no control writes sysfs or debugfs directly. The interface
follows the session locale (`zh_CN`/`zh` Chinese, otherwise English; desktop
entry localized with `Name[zh_CN]`; `ELISH_CHARGE_CONTROL_LANG=zh|en` is a
testing override).

The package lives at `packages/local/elish-charge-control` (package version
`1.0.0-2`, `arch=('aarch64')`) and was published signed in `pacman-latest` on
2026-12-19.
Its six payload files keep the original runtime paths
(`/usr/local/bin/elish-charge-control{,-app}`,
`/etc/systemd/system/elish-charge-control.service`,
`/etc/dbus-1/system.d/org.elish.ChargeControl.conf`,
`/usr/share/applications/org.elish.ChargingControl.desktop`,
`/etc/elish-charge-control.conf`, the last protected by `backup=`), so
`configs/rootfs` no longer duplicates them. Its `depends` explicitly include
`python`, `python-gobject`, `glib2`, `gtk4` and `libadwaita`: clean-chroot
namcap reports the GLib/Gio Python imports as missing without `glib2`, even
though `python-gobject` is present. The service backend uses
`GLib.unix_signal_add` instead of `GLibUnix.signal_add`, which is absent on
Ubuntu 24.04 PyGObject and crashed the CI D-Bus service checks;
`tests/test-charge-control.sh` (94 checks) asserts the portable API, the
dependency list and the UI/D-Bus behaviour. The tablet was not re-synced or
installed with the published package during this verification.

The system-level `elish-charge-control.service` owns
`/etc/elish-charge-control.conf` (root:root 0644, `enabled`, `paused`,
`limit`) and applies it to the SC8551 manager debugfs files. It exposes
`org.elish.ChargeControl` (path `/org/elish/ChargeControl`, interface
`org.elish.ChargeControl1`) on the system bus with `GetStatus`,
`Apply(enabled, paused, limit)` and `Reload`; `GetStatus` also returns
`Held`/`HoldReason` and `Bypass`/`BypassIcl`. The D-Bus policy is
`/etc/dbus-1/system.d/org.elish.ChargeControl.conf`. `ExecReload` sends
SIGHUP to re-read the config file; `systemctl stop` restores the default
(no hold) instead of leaving charging paused. Only 50, 80 and 90 are accepted
by both the service and the app.

Kernel patch `0014` adds debugfs `charge_limit` (0 disables, 1..100 sets the
hold SOC), `charge_paused`, read-only `charge_hold` (0 allowed, 1 paused,
2 limit, 3 suspend hold), and patch `0015` adds read-only `charge_bypass`
and `bypass_icl`. When a hold is active the manager stops both pumps and
exits PPS to the fixed contract. With a charger present, patch `0015` then
keeps SMB5 online as a **simulated bypass** instead of suspending its input:
SMB5 starts at 500 mA, waits four regulation ticks for the pack current to
settle, and then adjusts `current_max` each second using pack current and
measured VBUS. The target window is -150 to +50 mA battery current (slightly
discharging, no sustained charging), ICL range 50 mA..3 A, 50 mA steps and a
maximum 250 mA adjustment per ICL write with a two-tick holdoff afterwards.
Patch `0016` lets this use fast feedback: BQ27Z561 reports Current() (0x0C)
through `current_now` and AverageCurrent() (0x14) through the standard
`current_avg` property (other gauges unchanged); `dual_fuel_gauge` sums both.
If system load exceeds the 3 A input limit, the battery supplements the
shortfall. A gauge failure, manual
suspend and driver removal still suspend SMB5 input fail-safe; releasing the
hold restores the 3 A SMB5 path and lets the state machine renegotiate PPS.
The limit re-arms 2 percentage points below the selected limit, complements
the existing 80 % CV/topoff handoff (reaching topoff while held arms it so
resume uses SMB5), and keeps the gauge/thermal safety path active.

While a charge policy is configured, manual suspend keeps the pumps and SMB5
off rather than letting SMB5 charge autonomously past a limit in s2idle; the
first regulation tick after resume restores simulated bypass while the hold
remains, or normal charging when the config allows it. Normal plugged-in idle is not suspended (`sleep-inactive-ac-timeout=0`),
so screen-off charging still works. `systemctl stop` or disabling the app
switch clears `charge_limit` and `charge_paused` (`enabled=false` is the
normal charging path).

## 2026-12-19 charging evaluation (CSOT, 7.3.8)

Pre-enablement observation with a PD charger attached and no charging driver
bound: `tcpm-source-psy-…` negotiated 9 V / 3 A (27 W ceiling) but both packs
together took only ~0.70 A at 3.864 V ≈ 2.65 W (`power_avg` 1.33 + 1.32 W,
`time_to_full_now` ≈ 6.8 h). The 9 V contract was not proof of fast charging.

After building the four drivers and loading them on the running 7.3.8 kernel
(before the safety patch was built in), the manager switched TCPM to PPS and
enabled both pumps: pack current reached 9.1 A at 4.29 V ≈ 39 W, master and
slave each drew ~2.9 A / 2.35 A at ~9.0 V input, pack temperature 36–37 °C,
`faults=0`.

Final package `linux-elish 7.3.8-8` (kernel `7.3.8 #15`) was built
incrementally with patchset `355062e89ccb663e5ab428dbd26701385a8d3f701a33bc7ed208ff90f89970cc`
and installed with `pacman -U`; both sc8551 ICs probed as part id `0x51` and
`sc8551 CP manager ready` was logged. Device verification on CSOT 2026-12-19:

- Fast charge (PPS online=2, `cp_master=1 cp_slave=1 smb5=2`): pack current
  reached 9.06 A at 4.527 V ≈ 41.0 W at SOC 72 %, pack temperature 40.4 °C,
  `faults=0`; 7.3.8-7 reached 9.679 A at 4.302 V with master/slave input
  2.92 A / 2.35 A at ~9.0 V. The reset/recovery regressions were verified
  on 7.3.8-7 (`sc8551_cp_manager.c` unchanged in 7.3.8-8): a controlled
  10 A → 4 A → 10 A target dip recovered instead of sticking near 5 A;
  injecting a 3 A TCPM current limit was corrected back to 5.4 A within one
  regulation tick; and a forced 11 V idle-pump condition restarted at
  8.24 V with switching current restored.
- Thermal protection (debugfs thresholds, defaults restored afterwards):
  `max_temp=300 cutoff_temp=450` throttled the target to 2 A / 1.4 A input
  with pumps still on and `lock=0`; `cutoff_temp=320` produced `cp=000`,
  TCPM fixed 9 V / 3 A, `lock=1`, `pm8150b-charger/current_max=1500000`,
  measured SMB5 input current ≈ 1.49 A and pack current ≈ 1.65 A at 4.24 V
  (≈ 7 W), `faults=0`. Restoring `cutoff_temp=550` then `max_temp=500` cleared
  the lock, re-entered PPS and restarted the pumps.
- Topoff (default `topoff_soc=80`): handoff logs occurred at SOC 74 %
  (low-power condition) and SOC 77 % (VBAT 4572 mV), then the 120 s dwell
  re-armed fast charge at SOC 76 % after `topoff_soc` was briefly raised to
  83 and immediately restored to 80. At SOC 80–81 % with the default 80 %
  threshold the manager stayed on the SMB5/topoff path; that state is
  recorded without a further pass/fail interpretation.
- Suspend/resume: with the pump active (`tcpm=2/8.88 V/2.2 A`, `cp=110`),
  `systemctl suspend` logged `PM: suspend entry (s2idle)` and the user woke
  the device with the power key (`PM: suspend exit`); post-resume state was
  `tcpm=2/9.0 V/4.15 A`, `cp=111`, `pps=1`, `faults=0`, after which
  `topoff_soc` was restored to 80 and the SMB5/topoff path applied at SOC 81 %.

Known platform behavior retained as-is: if the charger stays connected across
a reboot, TCPM can report a non-PD/fixed 5 V source after boot until the cable
is unplugged and reinserted. This is existing behavior, not a defect of this
change; tests replug the PD charger after boot. The SMB5 static ICL fix in
patch `0013` disables AICL and latches the software override so the 1.5 A
thermal fallback is actually enforced rather than overwritten to ~3 A.

The old userspace script was a gated restart loop (B-209: 5355 restarts) and
was removed together with its unit and static wants link; no userspace code
writes charger registers any more. `elish-charge-control` only writes the
SC8551 manager's debugfs controls, and `elish-charge-control-app` only talks
to that service.

## Kernel-tree charging drivers (enabled in 93-charging-fast.config)

`linux-elish-7.3.8` (carried from `qualcomm-sm8250/linux` / `xiaomi-pipa`
heritage; see also `MollySophia/linux-mainline-pipa`, `pipa-mainline`,
`TheMojoMan/xiaomi-pipa`, and `Lw5959/xiaomi-elish-linux-6.18`) includes four
charging/battery drivers whose matching DT nodes exist in
`sm8250-xiaomi-elish-common.dtsi`. All four are built in (`=y`):

- `drivers/power/supply/dual_fuel_gauge_class.c` (`CONFIG_DUAL_FUEL_GAUGE`, node `xiaomi,dual-fuelgauge`)
- `drivers/power/supply/sc8551.c` (`CONFIG_CHARGER_SC8551`, nodes `southchip,sc8551-master@65` / `slave@66`)
- `drivers/power/supply/sc8551_cp_manager.c` (`CONFIG_CHARGER_SC8551_CP_MANAGER`, node `xiaomi,sc8551-cp-manager`)
- `drivers/power/supply/qcom_smbx.c` (`CONFIG_CHARGER_QCOM_SMB2`, node `pm8150b_charger`; the baseline config's `CONFIG_CHARGER_QCOM_SMB5=y` is a retired symbol not present in this Kconfig)

Source audit details:

- **`CONFIG_DUAL_FUEL_GAUGE`** is read-only: it aggregates `bq27z561_master` +
  `bq27z561_slave` into one `battery` power supply (summing `CURRENT_NOW`,
  `CHARGE_NOW`, `CHARGE_FULL`, `CHARGE_FULL_DESIGN`, `CYCLE_COUNT`, taking the
  `CHARGE_FULL`-weighted average of `CAPACITY`, and `max()` of cell voltage and
  temperature). UPower's handling of the two raw packs plus the aggregator
  should be checked in the desktop UI; the kernel side is authoritative.
- **PPS negotiation works with this charger.** The earlier note about
  `sink-pdos` lacking `PDO_PPS_APDO` was not a blocker: the PPS APDO comes from
  the source partner, and TCPM negotiated `TCPM_PSY_PPS_ONLINE` (online=2) at
  9 V / up to 6.1 A on 2026-12-19. The DT `sink-pdos` list only advertises what
  elish offers as a source.
- **Patch `0013`** adds the safety layer in `sc8551_cp_manager.c` and
  `sc8551.c`, plus the SMB5 static ICL control in `qcom_smbx.c`; DT sets
  throttle 50 °C and topoff 80 %. The hard cutoff defaults to throttle + 5 °C
  (55 °C) and can be overridden by DT `cutoff-temp-decidegrees`. The manager
  re-asserts the live PPS operating current after a TCPM reset, restarts an
  idle pump at the safe startup voltage, caps regulation against measured
  VBUS, and re-arms topoff after its dwell. Gauge failure and suspend force
  SMB5 fallback; removal of the driver also hands back to SMB5. `debugfs`
  exposes `thermal` (`max_temp`, `cutoff_temp`, `lock`, `sensor_fault`) for
  diagnostics and writable `max_temp` / `cutoff_temp` / `topoff_soc` /
  `target_fcc` test controls (restore `500` / `550` / `80` / `10000000`).
- **Patch `0014`** adds the user-facing debugfs controls `charge_limit`,
   `charge_paused` and read-only `charge_hold`; limit hysteresis is 2
   percentage points and suspend keeps charging off while a policy is set.
   **Patch `0015`** replaces the hold's SMB5 suspend with simulated bypass
   when a charger is present: SMB5 stays online and its ICL is regulated
   from fast pack current (via patch `0016`) in 50 mA steps to hold battery
   current near zero; gauge failure, suspend and remove still suspend SMB5.
   **Patch `0016`** reports BQ27Z561 Current() as `current_now` and
   AverageCurrent() as `current_avg`, aggregated by `dual_fuel_gauge`.
   Thermal monitoring and the existing fallback lock state are preserved.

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

Run on the device (`linux-elish` includes the drivers built in):

```sh
ls /sys/class/power_supply/
cat /sys/class/power_supply/battery/uevent
cat /sys/class/power_supply/bq27z561-0/uevent
cat /sys/class/power_supply/bq27z561-1/uevent
cat /sys/class/power_supply/tcpm-source-psy-*/uevent
cat /sys/kernel/debug/sc8551_cp_manager/caps
cat /sys/kernel/debug/sc8551_cp_manager/thermal
for f in cp cp_master cp_slave smb5 pps topoff_soc max_temp cutoff_temp target_fcc faults; do
  printf '%s=' "$f"; cat /sys/kernel/debug/sc8551_cp_manager/$f; done
# user charge controls (patches 0014/0015); hold/bypass fields are read-only:
# charge_hold: 0 allowed, 1 paused, 2 limit hold, 3 suspend hold
for f in charge_limit charge_paused charge_hold charge_bypass bypass_icl; do
  printf '%s=' "$f"; cat /sys/kernel/debug/sc8551_cp_manager/$f; done
cat /sys/class/power_supply/battery/current_now
cat /sys/class/power_supply/battery/current_avg
dmesg | grep -E 'sc8551|smb5|cp-manager|dual_fuel_gauge'
systemctl is-enabled fstrim.timer     # expect masked
systemctl status elish-charge-control --no-pager
elish-charge-control --status
```

Voltages and currents are µV/µA; convert to V×A and sum both packs when reading
the raw fuel gauges. The `battery` node already sums current and reports the
higher pack temperature. `cp_master=1 cp_slave=1` and pack current near 9 A at
9 V PPS are the fast-charge state; `cp=0 smb5=1` with `online=1` is the SMB5
fallback. `thermal` reports `max_temp=500 cutoff_temp=550 lock=0` by default.

### Historical read-only observation (CSOT, 2026-12-17, 7.3.8, no charging driver)

`/sys/class/power_supply` exposed three nodes:

- `bq27z561-0`: type=Battery, status=Discharging, capacity=59%,
  current_now=-565,000 µA, voltage_now=3,898,000 µV, temp=295, cycle_count=373.
- `bq27z561-1`: type=Battery, status=Discharging, capacity=60%,
  current_now=-572,000 µA, voltage_now=3,895,000 µV, temp=294, cycle_count=379.
- `tcpm-source-psy-…`: type=USB, online=0, current_now=0, current_max=0,
  voltage_now=0, voltage_max=0, voltage_min=0,
  usb_type=`[C] PD PD_PPS PD_SPR_AVS PD_PPS_SPR_AVS`.

No `pm8150b-charger` power supply existed without the SMB2/SMB5 driver;
charging was not quantified then.

| Acceptance | Criterion | State |
|---|---|---|
| Dual-pack display | aggregator exposes both packs | `battery` node present; GNOME/UPower display not separately checked |
| Fast charge | PPS 9 V, both pumps on, ≈ 9 A / 41 W pack-side, faults 0 | device-verified on 7.3.8-8 (9.06 A at 4.527 V, 40.4 °C); see [device-verification.md](device-verification.md) |
| Thermal safety | 50 °C throttle / 55 °C cutoff and SMB5 1.5 A fallback | device-verified on 7.3.8-8 with debugfs thresholds (`max_temp=300`, `cutoff_temp=450` then `320`); actual 55 °C not heated; see device-verification.md |
| Topoff | 80 % SOC default handoff and 120 s dwell re-arm | observed handoff logs at SOC 74 % (low-power) and 77 % (VBAT 4572 mV); re-arm after dwell verified at SOC 76 % with `topoff_soc` briefly nudged to 83 and restored to 80; at SOC 80–81 % with default 80 % the SMB5/topoff path held (recorded neutrally) |
| Suspend/resume | power key wakes, pumps resume after suspend | device-verified on 7.3.8-8 (s2idle entry/exit, power-key wake, PPS/pumps resumed, faults 0; see device-verification.md) |
| Charge pause | pause switch stops pumps/PPS; SMB5 stays online in simulated bypass so the charger powers the tablet and battery current stays near zero; resume restores charging | device-verified on 7.3.8-13: pause at SOC 80 (hold=1, bypass=1, ICL 500→300 mA, current_now 2.75 A→0.03 A, faults=0); disable releases bypass and ramps back to 4.37 A |
| Charge limit | 50/80/90 limit stops charging at threshold via simulated bypass and resumes when raised/disabled | device-verified on 7.3.8-13: natural limit 80 hold at SOC 80 (hold=2, bypass=1, ICL 250 mA, current_now +4 mA, `current_avg` settles to Discharging); release to 90 resumes 4.38 A; limit 50 and natural hold verified earlier on 7.3.8-9 |
| Charge-control app/service | system systemd service + GTK4/libadwaita app with pause/limit/enable, top-right Apply, Chinese/English UI and bypass status | device-verified on 7.3.8-13: D-Bus GetStatus shows Bypass/BypassIcl; GNOME 51.2 session windows titled `Charging Control` (en) and `充电控制` (zh) verified via accessibility; Denial-wayland touch Apply verified on 7.3.8-9 |
| Timer | `fstrim.timer` masked | device pass |

Prepare an on-site recovery path before suspending, and never inject `KEY_POWER`
remotely.
