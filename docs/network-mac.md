# Network and MAC addresses

Both radios need an address before their stack comes up, and that address must be
unique per device without ever being written into the repository. Documentation
uses `<wlan-mac>` and `<bt-mac>`; real values stay on the device.

| Layer | Symptom | Fix | Source of truth |
|---|---|---|---|
| Wi-Fi init (B-033) | all-zero MAC, interface cannot come up | `wlp-mac.service` writes the derived address before NetworkManager; `wlp-mac.timer` retries idempotently through the cold-boot window (60 s) | `configs/rootfs/usr/local/bin/elish-wlan-mac`, `etc/systemd/system/wlp-mac.service`, `usr/lib/systemd/system/wlp-mac.timer` |
| Wi-Fi association (B-163) | the same device changes address, MAC-bound DHCP breaks | `cloned-mac-address=permanent`: use the interface's own (serial-derived) address | `configs/rootfs/etc/NetworkManager/conf.d/10-mac-random.conf` |
| Wi-Fi scan | idle scans leak the assigned address | `scan-rand-mac-address=yes` (scan only, never the association path) | same |
| Bluetooth (B-047) | `bluetoothctl` shows no controller | run `rfkill unblock bluetooth` and write the derived BD_ADDR before every probe; `elish-bt-mac.timer` triggers it 2 s after boot so the hci0 wait and write are off the boot critical path (B-199) | `configs/rootfs/usr/local/bin/elish-bt-mac`, `etc/systemd/system/elish-bt-mac.timer` |
| Bluetooth reconnect (B-050) | some trusted peripherals never connect | bounded retry in a root unit (default 6 rounds, 5 s apart); `elish-bt-autoconnect.timer` defers it 2 s and the script exits before the 5 s settle when there are no trusted devices (B-199) | `configs/rootfs/usr/local/bin/elish-bt-autoconnect`, `etc/systemd/system/elish-bt-autoconnect.timer` |
| Uniqueness (B-051) | a fixed address causes collisions between units | bootloader serial → SoC serial → machine-id; separate BT/WLAN domains; locally administered unicast | `configs/rootfs/usr/local/bin/elish-mac-address` |

The historical `stable-ssid` policy is retired: it hashed the SSID together with a
`secret_key` that is regenerated on every install, so the address changed between
flashes and between networks, and it only covered connections created by
`elish-wifi-setup` — connections created from the GNOME network menu were never
affected. `elish-wifi-setup` no longer writes a connection template; it reads the
SSID interactively and takes the PSK through `nmcli --ask`, so the password never
appears in `argv` or in the repository.

A derived address only solves initialisation. After a connection activates,
NetworkManager may still change the address, and an explicit MAC in the profile
takes precedence over the global default; verify driver, scan and association
layers separately. The machine-id fallback requires each device to be initialised
independently — never clone an initialised state. Never hardcode a public BD_ADDR.

The `wlp-mac.timer` exists because the address can only be written once the
interface exists; the service drops `RemainAfterExit` so a late interface is
handled on the next timer tick, and the helper is a no-op when the MAC is already
valid and the link is up.

## Verification

```sh
systemctl status wlp-mac wlp-mac.timer elish-bt-mac.timer elish-bt-autoconnect.timer --no-pager
systemctl status elish-bt-mac elish-bt-autoconnect --no-pager
/usr/local/bin/elish-mac-address wlan
/usr/local/bin/elish-mac-address bt
ip link show wlp1s0
bluetoothctl list
btmgmt info
NetworkManager --print-config
```

| Check | Criterion | State |
|---|---|---|
| Wi-Fi cold boot | non-zero address, NetworkManager usable, no manual intervention | device pass |
| Reboot/reconnect | link address stays the same | device pass (after B-163) |
| Different SSID | address unchanged (expected for `permanent`) | logically guaranteed, not compared per network |
| Scan | configuration active | config in tree |
| BT | mgmt index published, derived address stable, peripherals connect | device pass |

Collected real SSIDs, peer addresses and credentials must never enter the
repository. Do not bounce the only wireless remote link; prepare an independent
recovery channel first (see [usb-gadget.md](usb-gadget.md)).
