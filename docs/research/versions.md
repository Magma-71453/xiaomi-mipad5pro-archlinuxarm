# Software versions and trust snapshot

drzee is a rolling repository; the table below is a snapshot of one resolution, not
a pin. The GNOME target is 51.2, which does not require every component to share a
version number.

| Component | Version |
|---|---|
| gnome-shell | `1:51.2-1` |
| gdm | `51.2-1` |
| mutter | `51.2-1` |
| gnome-session | `51.0-1` |
| pipewire | `1.6.12` |
| wireplumber | `0.5.19` |
| alsa-ucm-conf | `1.2.16.1` (the device UCM comes from the repository overlay) |
| log2ram | vendored 1.7.2 |
| Architecture / repositories | aarch64; core/extra/forge |
| Default kernel tag | `elish-7.3.8`, overridable (source release upload pending, D-022); the CSOT device runs 7.3.8 |
| Kernel packages | `linux-elish`, `linux-elish-headers` (`7.3.8`) |

The package list is authoritative in `configs/rootfs/packages.list`. Resolve
dynamically with `bash scripts/build-rootfs.sh --resolve-only`; see
[rebuild](../rebuild.md). Never treat a local kernel cache as a release version.

| Bootstrap snapshot | Value |
|---|---|
| URL | https://arch-linux-repo.drzee.net/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst |
| Size | 144,127,187 B |
| SHA256 | `3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10` |
| Fingerprint | `9B2C213B21883BB65CE2FB900CF25682E6BA0751` |
| Resolution | 126 bootstrap records; 451 packages pending; 0 of 52 direct packages missing |

`latest` rolls: after an update, re-verify the signature and record the new digest.
Never disable signatures and never mix repositories.

| Build tool pin | Value |
|---|---|
| U-Boot | `v2026.10` |
| f2fs-tools | `1.17.0-1` (fetched and SHA256-verified by the build) |
| hexagonfs | commit `51e9ac8` |
| hexagonrpc | pinned commit in `scripts/build-hexagonrpcd.sh` |
