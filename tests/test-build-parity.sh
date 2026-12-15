#!/usr/bin/env bash
# tests/test-build-parity.sh — the workflows and a local build must be the same
# build, in the same order (AGENTS.md §9: a workflow that diverges from the local
# command sequence is a defect).
#
# Checked here, offline:
#   1. every scripts/*.sh a workflow calls exists and is executable
#   2. build-full-image.yml keeps the boot-side order kernel -> kernel package ->
#      U-Boot, and the rootfs-side order firmware -> local packages -> hexagonrpcd
#      -> schedplace -> qbootctl -> device overlay -> rootfs -> f2fs -> gate ->
#      manifest
#   3. every build-rootfs.sh call in CI passes --tar-only (sload.f2fs is never a
#      delivery path, B-145) and the rootfs call installs a kernel package
#   4. build-kernel.sh is always followed by the patch-set gate in the same job
#   5. build-release.sh drives the same boot-side scripts in the same order
#   6. docs/rebuild.md mentions each script a workflow runs (warning: docs are
#      rewritten in parallel, so this one reports instead of failing)
#
# Run from tests/run.sh or directly: bash tests/test-build-parity.sh
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

WF=$REPO/.github/workflows
FULL=$WF/build-full-image.yml
BOOT=$WF/build-boot.yml
DOC=$REPO/docs/rebuild.md
RELEASE=$REPO/scripts/build-release.sh

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-parity.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

# One line per call: "<job> <line> <script>". Job names come from the 2-space
# indented keys under jobs:, which is how both workflows are written.
list_calls() { # $1=workflow
    python3 - "$1" <<'PY'
import re, sys
pat = re.compile(r'(?:bash|sh)\s+"?(?:\$\{?[A-Za-z_]+\}?/)?(?:\./)?scripts/([A-Za-z0-9._-]+\.sh)')
job = "-"
for i, line in enumerate(open(sys.argv[1]), 1):
    m = re.match(r'^  ([a-z][a-z0-9-]*):\s*$', line)
    if m:
        job = m.group(1)
    if line.lstrip().startswith("#"):
        continue
    for name in pat.findall(line):
        print(job, i, name)
PY
}

# Position of the first call to a script inside a job; empty when absent.
pos() { # $1=calls file $2=job $3=script
    awk -v j="$2" -v s="$3" '$1 == j && $3 == s { print $2; exit }' "$1"
}

# A shell command in a workflow run block: the physical line plus its backslash
# continuations. A fixed-width window is wrong, because the next step's own
# command sits only a few lines below.
block_of() { # $1=file $2=first line
    awk -v s="$2" 'NR >= s { print; if ($0 !~ /\\[[:space:]]*$/) exit }' "$1"
}

# The calls file without the smoke tests and resolver-only invocations: --help
# builds nothing and --resolve-only only resolves packages, so neither may be
# used to decide build order or the sload rule.
build_calls() { # $1=workflow -> stdout
    local calls=$WORK/$(basename "$1").build
    : >"$calls"
    while read -r job line name; do
        case "$(block_of "$1" "$line")" in
            *--help*|*--resolve-only*) continue ;;
        esac
        printf '%s %s %s\n' "$job" "$line" "$name" >>"$calls"
    done < <(list_calls "$1")
    cat "$calls"
}

before() { # $1=calls file $2=job $3=earlier $4=later $5=description
    local a b
    a=$(pos "$1" "$2" "$3")
    b=$(pos "$1" "$2" "$4")
    if [ -z "$a" ]; then
        bad "$5: $2 does not call $3"
    elif [ -z "$b" ]; then
        bad "$5: $2 does not call $4"
    elif [ "$a" -lt "$b" ]; then
        pass "$5 ($3 line $a before $4 line $b)"
    else
        bad "$5: $4 (line $b) runs before $3 (line $a) in job $2"
    fi
}

# ------------------------------------------------------------ 1) existence -----
emit "every script a workflow calls exists and is executable"
: >"$WORK/all.calls"
for wf in "$FULL" "$BOOT" "$WF/ci.yml" "$WF/publish-pacman.yml"; do
    list_calls "$wf" | sed "s|^|$(basename "$wf") |" >>"$WORK/all.calls"
done
missing=0
while read -r wf job line name; do
    [ -n "${name:-}" ] || continue
    path=$REPO/scripts/$name
    if [ ! -f "$path" ]; then
        bad "$wf job=$job calls scripts/$name, which does not exist"
        missing=$((missing + 1))
    elif [ ! -x "$path" ]; then
        # Every workflow invokes scripts through bash/sh, so a missing +x does not
        # break CI; it does break the documented `scripts/x.sh` local form.
        printf '  WARN %s job=%s calls scripts/%s, which is not executable\n' "$wf" "$job" "$name"
    fi
done <"$WORK/all.calls"
[ "$missing" -eq 0 ] && pass "all workflow script calls resolve to existing files"

# --------------------------------------------------------------- 2) order ------
emit "build-full-image.yml keeps the build order of a local build"
build_calls "$FULL" >"$WORK/full.calls"
before "$WORK/full.calls" build-boot build-kernel.sh build-kernel-pkg.sh \
    "boot: kernel compiled before it is packaged"
before "$WORK/full.calls" build-boot build-kernel-pkg.sh build-uboot.sh \
    "boot: kernel package before U-Boot"
before "$WORK/full.calls" build-boot build-kernel.sh check-kernel-patches.sh \
    "boot: patch-set gate after the kernel build"

R=build-rootfs-and-image
before "$WORK/full.calls" $R fetch-gpu-firmware.sh build-rootfs.sh \
    "rootfs: firmware fetched before the rootfs needs it"
before "$WORK/full.calls" $R build-local-pkgs.sh build-rootfs.sh \
    "rootfs: local packages before the rootfs installs them"
before "$WORK/full.calls" $R build-hexagonrpcd.sh build-rootfs.sh \
    "rootfs: hexagonrpcd before the rootfs"
before "$WORK/full.calls" $R build-schedplace.sh make-device-overlay.sh \
    "rootfs: schedplace before the overlay merges it"
before "$WORK/full.calls" $R build-qbootctl.sh make-device-overlay.sh \
    "rootfs: qbootctl before the overlay merges it"
before "$WORK/full.calls" $R make-device-overlay.sh build-rootfs.sh \
    "rootfs: device overlay before the rootfs"
before "$WORK/full.calls" $R build-rootfs.sh make-f2fs-image-root.sh \
    "rootfs: archive/ESP before the f2fs image"
before "$WORK/full.calls" $R make-f2fs-image-root.sh collect-manifest.sh \
    "rootfs: manifest after the gated loop image"
before "$WORK/full.calls" $R build-local-pkgs.sh build-hexagonrpcd.sh \
    "rootfs: local packages before the chroot-built daemons (shared chroot)"

# ------------------------------------------------------------- 3) no sload ----
emit "CI never takes the sload.f2fs path and always installs a kernel package"
sload_free=0
rootfs_calls=0
while read -r wf job line name; do
    [ "${name:-}" = build-rootfs.sh ] || continue
    block=$(block_of "$REPO/.github/workflows/$wf" "$line")
    # --help and --resolve-only build nothing; the sload rule is about assembling a
    # rootfs.
    case "$block" in *--help*|*--resolve-only*) continue ;; esac
    rootfs_calls=$((rootfs_calls + 1))
    case "$block" in
        *--with-sload*) bad "$wf job=$job passes --with-sload (sload corrupts large files, B-145)" ;;
        *--tar-only*)   sload_free=$((sload_free + 1)) ;;
        *)              bad "$wf job=$job calls build-rootfs.sh without --tar-only" ;;
    esac
done <"$WORK/all.calls"
[ "$rootfs_calls" -gt 0 ] || bad "no build-rootfs.sh call found in the workflows"
[ "$rootfs_calls" -gt 0 ] && [ "$sload_free" -eq "$rootfs_calls" ] \
    && pass "all $rootfs_calls build-rootfs.sh call(s) are --tar-only"
rootfs_line=$(pos "$WORK/full.calls" "$R" build-rootfs.sh)
block_of "$FULL" "${rootfs_line:-0}" > "$WORK/rootfs-call"
for arg in '--kernel-pkg' '--firmware "$GITHUB_WORKSPACE/.build/firmware/elish-rootfs"' '--overlay'; do
    assert_contains "rootfs assembly receives $arg" "$arg" "$WORK/rootfs-call"
done

# ------------------------------------------------- 4) gate after every build ---
emit "every job that compiles the kernel also runs the patch-set gate"
for wf in build-full-image.yml build-boot.yml publish-pacman.yml; do
    build_calls "$WF/$wf" >"$WORK/one.calls"
    while read -r job line name; do
        [ "${name:-}" = build-kernel.sh ] || continue
        before "$WORK/one.calls" "$job" build-kernel.sh check-kernel-patches.sh \
            "$wf: compiled tree checked before upload"
    done <"$WORK/one.calls"
done

# ------------------------------------------------------- 5) local release -----
emit "build-release.sh drives the same boot-side scripts in the same order"
list_calls "$RELEASE" > "$WORK/local.calls"
before "$WORK/local.calls" - build-kernel.sh build-kernel-pkg.sh "local: compile before packaging"
before "$WORK/local.calls" - build-kernel-pkg.sh build-uboot.sh "local: kernel package before U-Boot"

emit "boot deliverables include the patch proof named by SHA256SUMS"
for wf in "$FULL" "$BOOT"; do
    assert_contains "$(basename "$wf") ships the kernel patchset" \
        'output/${{ env.OUTPUT_DATE }}/kernel/elish-patchset' "$wf"
done

# -------------------------------------------------------------- 6) docs -------
emit "docs/rebuild.md documents every script CI runs"
undocumented=""
while read -r wf job line name; do
    [ -n "${name:-}" ] || continue
    grep -qF "scripts/$name" "$DOC" || undocumented="$undocumented $name"
done <"$WORK/all.calls"
undocumented=$(printf '%s\n' $undocumented | awk 'NF && !seen[$0]++')
if [ -z "$undocumented" ]; then
    pass "every workflow script appears in docs/rebuild.md"
else
    printf '  WARN docs/rebuild.md does not mention:%s\n' "$undocumented"
    pass "documentation gap reported (warning only, docs are owned elsewhere)"
fi

summary "build parity"
