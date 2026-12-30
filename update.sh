#!/usr/bin/env bash
# update.sh — one-line updater for Xiaomi Mi Pad 5 Pro (xiaomi-elish) Arch Linux.
#
# Usage on the tablet:
#   curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | bash
#
# Options:
#   --overwrite        overwrite migrated elish configs & sync [elish] pacman.conf without prompting
#   --no-overwrite     do not modify pacman.conf or pass --overwrite flags
#   -y, --yes          pass --noconfirm to pacman
#   --skip-boot-check  skip the /boot ESP mountpoint check
#   -h, --help         show this help text
set -euo pipefail

main() {
    local REPO_RAW_BASE="https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main"
    local ELISH_REPO_SERVER="https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/releases/download/pacman-latest"
    local ELISH_REPO_KEY_FPR="F8683C036DE997BF9B973EFB9DC2701BE8E86ECF"
    local ELISH_KEY_URL="${REPO_RAW_BASE}/configs/rootfs/etc/pacman.d/elish-repo.key"

    local PACMAN_CONF="${ELISH_UPDATE_PACMAN_CONF:-/etc/pacman.conf}"
    local KEY_PATH="${ELISH_UPDATE_KEY_PATH:-/etc/pacman.d/elish-repo.key}"
    local PACMAN="${ELISH_UPDATE_PACMAN:-pacman}"
    local PACMAN_KEY="${ELISH_UPDATE_PACMAN_KEY:-pacman-key}"
    local TTY_DEV="${ELISH_UPDATE_TTY:-/dev/tty}"
    local SKIP_BOOT_CHECK="${ELISH_UPDATE_SKIP_BOOT_CHECK:-0}"
    local SKIP_KEY_CHECK="${ELISH_UPDATE_SKIP_KEY_CHECK:-0}"
    local SKIP_ARCH_CHECK="${ELISH_UPDATE_SKIP_ARCH_CHECK:-0}"

    local OVERWRITE_MODE="ask"
    local YES=0

    while [ $# -gt 0 ]; do
        case "$1" in
            --overwrite)       OVERWRITE_MODE="yes"; shift ;;
            --no-overwrite)    OVERWRITE_MODE="no"; shift ;;
            -y|--yes)          YES=1; shift ;;
            --skip-boot-check) SKIP_BOOT_CHECK=1; shift ;;
            -h|--help)
                cat <<'EOF'
Usage: update.sh [options]

Recommended on-device command:
  curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | bash

Options:
  --overwrite        overwrite migrated elish config files and sync [elish] in pacman.conf
  --no-overwrite     keep existing config files and pacman.conf untouched
  -y, --yes          pass --noconfirm to pacman
  --skip-boot-check  skip verifying that /boot is mounted
  -h, --help         show this help text
EOF
                return 0
                ;;
            *)
                echo "error: unknown option: $1 (try --help)" >&2
                return 2
                ;;
        esac
    done

    local -a MIGRATED_PATHS=(
        "etc/libcamera/configuration.yaml"
        "usr/share/libcamera/ipa/simple/ov13b10.yaml"
        "usr/share/libcamera/ipa/simple/ov8856.yaml"
        "etc/modules-load.d/elish-v4l2loopback.conf"
        "etc/modprobe.d/60-elish-v4l2loopback.conf"
        "etc/wireplumber/wireplumber.conf.d/62-elish-v4l2loopback-hide.conf"
        "usr/lib/udev/rules.d/82-elish-camera-hw.rules"
        "usr/local/bin/elish-hdr"
        "usr/local/bin/elish-autorotate"
        "usr/lib/systemd/user/elish-autorotate.service"
        "usr/lib/tmpfiles.d/elish-pcie-aspm.conf"
        "usr/lib/elish/elish-bt-le-latency"
        "usr/lib/systemd/system/elish-bt-le-latency.service"
        "usr/lib/systemd/system/bluetooth.service.d/10-elish-ble-latency.conf"
        "usr/share/glib-2.0/schemas/99-elish-shell.gschema.override"
        "usr/local/bin/elish-powerprofiles"
        "etc/systemd/system/multi-user.target.wants/elish-powerprofiles.service"
        "etc/samba/smb.conf"
    )

    local -a SUDO_CMD=()
    if [ "${ELISH_UPDATE_SUDO+set}" = "set" ]; then
        if [ -n "$ELISH_UPDATE_SUDO" ]; then
            read -r -a SUDO_CMD <<< "$ELISH_UPDATE_SUDO"
        fi
    elif [ "$(id -u)" -ne 0 ]; then
        if ! command -v sudo >/dev/null 2>&1; then
            echo "error: sudo is required when not running as root." >&2
            return 1
        fi
        SUDO_CMD=(sudo)
    fi

    run_root() {
        if [ "${#SUDO_CMD[@]}" -gt 0 ]; then
            "${SUDO_CMD[@]}" "$@"
        else
            "$@"
        fi
    }

    run_root_tty() {
        if [ -r "$TTY_DEV" ] && [ -w "$TTY_DEV" ]; then
            run_root "$@" <"$TTY_DEV"
        else
            run_root "$@"
        fi
    }

    # 1. Pre-flight checks
    if ! command -v "$PACMAN" >/dev/null 2>&1 && [ ! -x "$PACMAN" ]; then
        echo "error: pacman command not found: $PACMAN" >&2
        return 1
    fi

    if [ "$SKIP_ARCH_CHECK" -eq 0 ]; then
        local arch
        arch=$(uname -m)
        if [ "$arch" != "aarch64" ]; then
            echo "error: expected aarch64 (xiaomi-elish), got '$arch'." >&2
            echo "       Set ELISH_UPDATE_SKIP_ARCH_CHECK=1 only for testing." >&2
            return 1
        fi
    fi

    if [ "$SKIP_BOOT_CHECK" -eq 0 ]; then
        if ! mountpoint -q /boot; then
            echo "error: /boot is not mounted (ESP)." >&2
            echo "错误：/boot (ESP 分区) 未挂载！请先挂载 ESP 到 /boot 后再更新内核和系统。" >&2
            echo "       Mount example: sudo mount /dev/disk/by-partlabel/esp /boot" >&2
            return 1
        fi
    fi

    if [ "${#SUDO_CMD[@]}" -gt 0 ] && [ "$SKIP_ARCH_CHECK" -eq 0 ]; then
        if [ -r "$TTY_DEV" ]; then
            "${SUDO_CMD[@]}" -v <"$TTY_DEV"
        else
            "${SUDO_CMD[@]}" -v
        fi
    fi

    # 2. Ask user whether to overwrite migrated config files & sync [elish]
    local DO_OVERWRITE=0
    if [ "$OVERWRITE_MODE" = "yes" ]; then
        DO_OVERWRITE=1
    elif [ "$OVERWRITE_MODE" = "no" ]; then
        DO_OVERWRITE=0
    else
        echo "=================================================================="
        echo " xiaomi-elish Arch Linux 更新脚本 (Update)"
        echo " 以下旧版独立配置/脚本现已收入 [elish] 软件包管理："
        for p in "${MIGRATED_PATHS[@]}"; do
            echo "   /$p"
        done
        echo "=================================================================="
        local reply=""
        if [ -r "$TTY_DEV" ]; then
            printf '是否允许覆盖上述旧版配置文件并同步 /etc/pacman.conf 中的 [elish] 软件源配置？[Y/n] (Overwrite migrated elish config files and sync [elish] pacman.conf? [Y/n]): '
            if ! IFS= read -r reply <"$TTY_DEV"; then
                reply=""
            fi
        elif [ -t 0 ]; then
            printf '是否允许覆盖上述旧版配置文件并同步 /etc/pacman.conf 中的 [elish] 软件源配置？[Y/n] (Overwrite migrated elish config files and sync [elish] pacman.conf? [Y/n]): '
            if ! IFS= read -r reply; then
                reply=""
            fi
        else
            echo "error: no interactive tty available for prompt; pass --overwrite or --no-overwrite." >&2
            return 1
        fi
        case "$reply" in
            ""|y|Y|yes|YES|Yes)
                DO_OVERWRITE=1
                ;;
            n|N|no|NO|No)
                DO_OVERWRITE=0
                ;;
            *)
                echo "未识别输入 '$reply'，按不覆盖处理 (treating as No)。"
                DO_OVERWRITE=0
                ;;
        esac
    fi

    local -a OVERWRITE_ARGS=()
    local -a NOCONFIRM_ARGS=()
    if [ "$YES" -eq 1 ]; then
        NOCONFIRM_ARGS=(--noconfirm)
    fi

    if [ "$DO_OVERWRITE" -eq 1 ]; then
        echo "==> 已选择覆盖迁移配置并同步 [elish] 软件源。"

        # 3a. Ensure [elish] GPG key is installed & trusted
        if [ "$SKIP_KEY_CHECK" -eq 0 ]; then
            if [ ! -s "$KEY_PATH" ]; then
                echo "==> 正在下载 [elish] 软件源公钥..."
                local tmpkey
                tmpkey=$(mktemp)
                if ! curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 60 \
                        -o "$tmpkey" "$ELISH_KEY_URL"; then
                    rm -f "$tmpkey"
                    echo "error: failed to download [elish] repo key from $ELISH_KEY_URL" >&2
                    return 1
                fi
                local got_fprs
                got_fprs=$(gpg --batch --no-options --no-autostart --no-default-keyring \
                    --show-keys --with-colons "$tmpkey" 2>/dev/null | \
                    awk -F: '$1 == "fpr" { print toupper($10) }')
                if ! printf '%s\n' "$got_fprs" | grep -qx "$ELISH_REPO_KEY_FPR"; then
                    rm -f "$tmpkey"
                    echo "error: downloaded key fingerprint does not match $ELISH_REPO_KEY_FPR" >&2
                    return 1
                fi
                run_root install -d -m0755 "$(dirname "$KEY_PATH")"
                run_root install -m0644 "$tmpkey" "$KEY_PATH"
                rm -f "$tmpkey"
            fi
            if ! run_root "$PACMAN_KEY" --list-keys "$ELISH_REPO_KEY_FPR" >/dev/null 2>&1; then
                echo "==> 正在导入并本地签名 [elish] 公钥..."
                run_root "$PACMAN_KEY" --add "$KEY_PATH"
                run_root "$PACMAN_KEY" --lsign-key "$ELISH_REPO_KEY_FPR"
            fi
        fi

        # 3b. Atomically update pacman.conf (insert [elish], drop local IgnorePkg,
        #     drop obsolete libcamera tuning NoExtract entries)
        if [ ! -f "$PACMAN_CONF" ]; then
            echo "error: pacman.conf not found at $PACMAN_CONF" >&2
            return 1
        fi
        local tmpconf changed
        tmpconf=$(mktemp)
        changed=$(python3 - "$PACMAN_CONF" "$tmpconf" "$ELISH_REPO_SERVER" <<'PYEOF'
import re
import sys

conf_path, out_path, server = sys.argv[1], sys.argv[2], sys.argv[3]
with open(conf_path, "r", encoding="utf-8") as fh:
    orig_lines = fh.readlines()

lines = list(orig_lines)

# Drop ONLY the locally built packages IgnorePkg line; preserve kernel guards.
local_pkg_names = (
    r"(?:libssc|iio-sensor-proxy|libgtop|libfprint|pipewire-pulse|wireplumber|libpulse|libcamera|libcamera-ipa|gnome-control-center|gnome-keybindings)"
)
ignore_re = re.compile(
    r"^\s*IgnorePkg\s*=\s*" + local_pkg_names +
    r"(?:\s+" + local_pkg_names + r")*\s*$"
)
lines = [line for line in lines if not ignore_re.match(line.rstrip("\n"))]

# Remove obsolete NoExtract entries for ov13b10.yaml / ov8856.yaml now owned by libcamera.
obsolete_noextract = {
    "usr/share/libcamera/ipa/simple/ov13b10.yaml",
    "usr/share/libcamera/ipa/simple/ov8856.yaml",
}
new_lines = []
for line in lines:
    stripped = line.rstrip("\n")
    m = re.match(r"^(\s*NoExtract\s*=\s*)(.+)$", stripped)
    if m:
        tokens = m.group(2).split()
        kept = [t for t in tokens if t not in obsolete_noextract]
        if len(kept) != len(tokens):
            if kept:
                new_lines.append(m.group(1) + " ".join(kept) + "\n")
            continue
    new_lines.append(line)
lines = new_lines

# Insert [elish] immediately before [core] if absent.
if not any(re.match(r"^\s*\[elish\]\s*$", line) for line in lines):
    try:
        idx = next(i for i, line in enumerate(lines) if re.match(r"^\s*\[core\]\s*$", line))
    except StopIteration:
        sys.exit("error: [core] section not found in " + conf_path)
    block = [
        "[elish]\n",
        "# Self-hosted update repository (docs/pacman-repo.md)\n",
        "SigLevel = Required DatabaseOptional\n",
        "Server = %s\n" % server,
        "\n",
    ]
    lines[idx:idx] = block

with open(out_path, "w", encoding="utf-8") as fh:
    fh.writelines(lines)

print("1" if lines != orig_lines else "0")
PYEOF
)
        if [ "$changed" = "1" ]; then
            echo "==> 正在备份并更新 $PACMAN_CONF (备份: ${PACMAN_CONF}.elish.bak)"
            run_root cp -a "$PACMAN_CONF" "${PACMAN_CONF}.elish.bak"
            run_root install -m0644 "$tmpconf" "$PACMAN_CONF"
        else
            echo "==> $PACMAN_CONF 已是最新状态。"
        fi
        rm -f "$tmpconf"

        for p in "${MIGRATED_PATHS[@]}"; do
            OVERWRITE_ARGS+=(--overwrite "$p")
        done
    else
        echo "==> 已选择不覆盖配置文件，跳过 pacman.conf 修改与 --overwrite。"
        if [ -f "$PACMAN_CONF" ] && ! grep -Eq '^\s*\[elish\]\s*$' "$PACMAN_CONF"; then
            echo "WARN: $PACMAN_CONF 中未检测到 [elish] 软件源，仅执行普通 pacman -Syu。" >&2
        fi
    fi

    # 4. Sync package databases
    echo "==> 同步软件包数据库 (pacman -Sy)..."
    local -a pacman_cfg_args=()
    if [ "$PACMAN_CONF" != "/etc/pacman.conf" ]; then
        pacman_cfg_args=(--config "$PACMAN_CONF")
    fi
    run_root_tty "$PACMAN" "${pacman_cfg_args[@]}" -Sy "${NOCONFIRM_ARGS[@]}"

    # 5. Compute [elish] packages while preserving opt-in choices
    local -a ELISH_PKGS=()
    if [ -f "$PACMAN_CONF" ] && grep -Eq '^\s*\[elish\]\s*$' "$PACMAN_CONF"; then
        local dsp_installed=0
        if "$PACMAN" "${pacman_cfg_args[@]}" -Q elish-speaker-dsp >/dev/null 2>&1; then
            dsp_installed=1
        fi
        local pkg
        while IFS= read -r pkg; do
            [ -n "$pkg" ] || continue
            case "$pkg" in
                mesa-turnip-git|elish-speaker-dsp)
                    continue
                    ;;
                elish-speaker-compressor)
                    [ "$dsp_installed" -eq 1 ] && continue
                    ;;
            esac
            ELISH_PKGS+=("$pkg")
        done < <("$PACMAN" "${pacman_cfg_args[@]}" -Slq elish 2>/dev/null || true)
    fi

    # 6. Perform full upgrade and install newly packaged elish components
    echo "==> 执行系统更新 (pacman -Syu --needed)..."
    run_root_tty "$PACMAN" "${pacman_cfg_args[@]}" -Syu --needed \
        "${NOCONFIRM_ARGS[@]}" \
        "${OVERWRITE_ARGS[@]}" \
        "${ELISH_PKGS[@]}"

    echo
    echo "=================================================================="
    echo " 更新完成！(Update complete.)"
    echo " 请重启设备以使新内核、v4l2loopback、60Hz 触控同步与服务生效："
    echo "   sudo reboot"
    echo " （若仅更新音频/摄像头桥接等用户态组件并暂缓重启，可执行：systemctl --user restart wireplumber elish-camera-bridge）"
    echo "=================================================================="
}

main "$@"
