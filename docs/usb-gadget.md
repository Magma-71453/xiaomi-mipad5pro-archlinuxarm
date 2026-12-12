# USB gadget (rescue entry point)

A minimal USB network entry point stays available for rescuing a device whose
desktop does not start. There is no automatic service and no always-on debug unit.

| Object | State | Source of truth |
|---|---|---|
| ECM helper | ConfigFS + ECM, binds the first UDC, brings up `usb0` | `configs/rootfs/usr/local/bin/usb-net-up.sh` |
| `usb0` config | `.network` file kept | `configs/rootfs/etc/systemd/network/10-usb0.network` |
| Network stack | NetworkManager by default; the builder removes networkd's enable links and masks it | `scripts/build-rootfs.sh` (`apply_systemd`) |

The script contains a debugging subnet; that is not live connection information and
is not copied into documentation. The presence of a `.network` file does not mean
networkd is running. The script tolerates many failures, so exit code 0 does not
prove that a UDC was bound or that the host enumerated the interface.

## Verification

```sh
ls /sys/class/udc/
cat /sys/kernel/config/usb_gadget/g1/UDC
ip link show usb0
systemctl is-active NetworkManager systemd-networkd
```

| Criterion | Meaning |
|---|---|
| UDC non-empty | the host really enumerated an ECM interface |
| `usb0` address/routes | match the on-site plan, no conflicts |
| After unplugging | check UDC and routes manually; do not assume automatic cleanup |

Confirm on site before enabling the helper, and never blind-change the only remote
link. See [network-mac.md](network-mac.md) and [flash-guide.md](flash-guide.md).
