#!/usr/bin/env bash
# =============================================================================
# fetch-gpu-firmware.sh — 下载 elish（SM8250 / Adreno 650）initramfs 早期加载所需的 GPU 固件
#
#   为什么需要：CONFIG_DRM_MSM=y 在内核早期（rootfs 挂载前，实测 ~1.4s）请求
#   qcom/a650_gmu.bin、qcom/a650_sqe.fw 与 DT 指定的
#   qcom/sm8250/xiaomi/elish/a650_zap.mbn；initramfs 缺这些文件时 request_firmware
#   返回 -2，GPU/DRM 起不来（bug.md B-058；2026-10-24 真机记录）。
#
#   来源：
#     qcom/a650_gmu.bin、qcom/a650_sqe.fw
#       linux-firmware（kernel.org cgit，二进制原文件）
#       备选源：官方 GitLab 镜像 kernel-firmware/linux-firmware，同一份内容、同一 sha256
#       （git.kernel.org 从部分 CI 出口不可达，见下方 --connect-timeout / --max-time）
#     qcom/sm8250/xiaomi/elish/a650_zap.mbn
#       lujianhua/xiaomi-elish-firmware（elish 内核维护者的设备固件镜像）
#
#   输出：默认 <repo>/.build/firmware/elish-gpu/（可用 FW_DIR 或 --out 覆盖）。
#   每个文件下载后按 sha256 校验，不匹配即退出。--rootfs-out 另生成完整设备叠加树，
#   包含触控、DSP、venus、Cirrus 与 hexagonfs 数据；不要把这棵树打入 initramfs。
#
# 用法:
#   scripts/fetch-gpu-firmware.sh [--out GPU_DIR] [--rootfs-out ROOTFS_DIR] [--force]
#   FW_DIR=/path/to/dir scripts/fetch-gpu-firmware.sh
# =============================================================================
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD=${BUILD:-$REPO_DIR/.build}
FW_DIR=${FW_DIR:-$BUILD/firmware/elish-gpu}
ROOTFS_OUT=
FORCE=0

usage() { sed -n '/^# 用法:/,/^# ===/{ /^# ===/d; s/^# \{0,1\}//; p; }' "${BASH_SOURCE[0]}"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
log() { printf '[fetch-gpu-firmware] %s\n' "$*"; }

while [ $# -gt 0 ]; do
    case "$1" in
        --out)        FW_DIR=${2:?missing GPU_DIR}; shift 2 ;;
        --rootfs-out) ROOTFS_OUT=${2:?missing ROOTFS_DIR}; shift 2 ;;
        --force) FORCE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

command -v curl >/dev/null 2>&1 || die "缺少 curl"
command -v sha256sum >/dev/null 2>&1 || die "缺少 sha256sum"
if [ -n "$ROOTFS_OUT" ]; then
    gpu=$(realpath -m "$FW_DIR")
    out=$(realpath -m "$ROOTFS_OUT")
    [[ $gpu != / && $out != / && $gpu/ != "$out/"* && $out/ != "$gpu/"* ]] || die "GPU 与 rootfs 固件目录不能重叠或指向 /"
fi

commit=51e9ac8cd91d88de43fb016530b9421a2713467a
linux_fw=https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/qcom
# git.kernel.org cgit 从部分 CI 出口（含 GitHub Actions 的 Azure 节点）连不上，实测
# curl 28 超时 136 s 后失败。这里补一个官方 GitLab 镜像作为备选源；两个源都是同一份
# linux-firmware 20260916 内容，落盘前一律按下面的 sha256 固定值校验，源本身不被信任。
linux_fw_mirror=https://gitlab.com/kernel-firmware/linux-firmware/-/raw/20260916/qcom
# 条目格式: 相对路径 | 候选 URL（';' 分隔，按顺序尝试） | sha256
files=(
  "qcom/a650_gmu.bin|$linux_fw/a650_gmu.bin?h=20260916;$linux_fw_mirror/a650_gmu.bin|df79fa8482fcc7587bb239b9c9e2b24bce4729893b990fe3f82b30da8175b01c"
  "qcom/a650_sqe.fw|$linux_fw/a650_sqe.fw?h=20260916;$linux_fw_mirror/a650_sqe.fw|c863ceac3a823af215205d7803776bfdc68098c2c2a5d2fd05b4aa77cd336b4b"
  "qcom/sm8250/xiaomi/elish/a650_zap.mbn|https://raw.githubusercontent.com/lujianhua/xiaomi-elish-firmware/$commit/sm8250/a650_zap.mbn|eafea874e09a0f3a12050d34590ba6c9b787cdee1c9df2fefa468c740dc8e2ad"
)

fetch() { # $1=dest  $2=候选 URL 列表（';' 分隔）  $3=sha256
    local dest=$1 urls=$2 want=$3 got url
    local -a candidates=()
    if [ "$FORCE" -eq 0 ] && [ -s "$dest" ]; then
        got=$(sha256sum "$dest" | cut -d' ' -f1)
        if [ "$got" = "$want" ]; then
            log "复用 $dest (sha256 ok)"
            return 0
        fi
    fi
    mkdir -p "$(dirname "$dest")"
    IFS=';' read -r -a candidates <<< "$urls"
    for url in "${candidates[@]}"; do
        [ -n "$url" ] || continue
        log "下载 $url"
        # --connect-timeout/--max-time: 不可达的源要快速放弃并换下一个，而不是卡满整个 job。
        if ! curl -fL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 120 \
                -o "$tmp/download" "$url"; then
            log "源不可用，尝试下一个: $url"
            continue
        fi
        got=$(sha256sum "$tmp/download" | cut -d' ' -f1)
        if [ "$got" != "$want" ]; then
            log "sha256 不匹配（got=$got want=$want），尝试下一个: $url"
            continue
        fi
        mv "$tmp/download" "$dest"
        return 0
    done
    die "所有候选源都失败: $dest (want sha256 $want)"
}

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
for entry in "${files[@]}"; do
    IFS='|' read -r rel url want <<< "$entry"
    fetch "$FW_DIR/$rel" "$url" "$want"
done
log "GPU 固件: $FW_DIR"

if [ -n "$ROOTFS_OUT" ]; then
    archive=$BUILD/dl/elish-firmware-${commit:0:7}.tar.gz
    fetch "$archive" "https://codeload.github.com/lujianhua/xiaomi-elish-firmware/tar.gz/$commit" \
        81461fdb0892528a988ba1aada06e8b91de1665ce764a22d08abd7c0ad6f77f8
    tar -xzf "$archive" -C "$tmp"
    src=$tmp/xiaomi-elish-firmware-$commit
    fw=$tmp/rootfs/usr/lib/firmware
    dsp=$tmp/rootfs/usr/share/qcom/sm8250/Xiaomi/elish
    mkdir -p "$fw/qcom/sm8250/xiaomi/elish" "$dsp" "$ROOTFS_OUT"
    cp -a "$FW_DIR/qcom/"{a650_gmu.bin,a650_sqe.fw} "$fw/qcom/"
    cp -a "$src/sm8250/." "$fw/qcom/sm8250/xiaomi/elish/"
    cp -a "$src/novatek" "$src/cirrus" "$fw/"
    # Complete hexagonfs (socinfo, sensors, dsp, acdb): build-rootfs.sh installs
    # this tree as the single source and only falls back to fetch-hexagonfs.sh
    # when an older cache lacks it. A sensors/socinfo-only copy is not usable.
    cp -a "$src/hexagonfs/." "$dsp/"
    sums=$(realpath "$ROOTFS_OUT").SHA256SUMS
    (cd "$tmp/rootfs" && find usr -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum) > "$sums"
    cp -a "$tmp/rootfs/usr" "$ROOTFS_OUT/"
    (cd "$ROOTFS_OUT" && sha256sum --quiet -c "$sums")
    log "rootfs 固件: $ROOTFS_OUT；已校验 $(wc -l < "$sums") 个文件"
fi
