#!/usr/bin/env bash
# =============================================================================
# check-kernel-quality.sh — style and schema gates for the local kernel patches
#
# The elish kernel carries a local patch series under configs/kernel/patches.
# These checks keep the series honest and maintainable:
#
#   --checkpatch        run scripts/checkpatch.pl --strict --no-signoff on every
#                       patch via stdin, i.e. in patch mode (never on a tracked
#                       file, which checkpatch would treat as a source file and
#                       flag every context line). Any ERROR fails unconditionally;
#                       WARNINGs must be listed in the baseline
#                       (patch|WARNING|message) or the check fails.
#   --w1-log FILE       scan a W=1 kernel build log for warnings in the files the
#                       patch series touches; unbaselined warnings fail.
#   --dt-binding-check  run make dt_binding_check when the series touches
#                       Documentation/devicetree/bindings/ or include/dt-bindings/
#                       (skips with a printed reason otherwise).
#   --dtbs-check        run make CHECK_DTBS=1 restricted to the elish DTBs;
#                       warnings in configs/kernel/dtbs-check-baseline.txt do
#                       not block, and every warning blocks once it is empty.
#
# Usage:
#   check-kernel-quality.sh --checkpatch --tree SRC [--patches DIR] [--baseline FILE]
#   check-kernel-quality.sh --w1-log FILE --patches DIR [--baseline FILE]
#   check-kernel-quality.sh --dt-binding-check --tree SRC --obj OBJ [--patches DIR]
#   check-kernel-quality.sh --dtbs-check --tree SRC --obj OBJ [--baseline FILE] [--dtb NAME]...
#   check-kernel-quality.sh --help
#
# Env: PATCH_DIR (default configs/kernel/patches), KERNEL_PATCH_BASELINE,
#      KERNEL_W1_BASELINE, KERNEL_DTBS_BASELINE, ARCH (default arm64).
# Exit 0 only when the requested checks pass.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PATCH_DIR="${PATCH_DIR:-$REPO_DIR/configs/kernel/patches}"
TREE=""
OBJ=""
LOG=""
BASELINE=""
QUIET=0
MODE=""
ARCH="${ARCH:-arm64}"
declare -a DTBS=()

usage() { sed -n '4,/^# =============/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --checkpatch)       MODE=checkpatch; shift ;;
        --w1-log)           MODE=w1; LOG=${2:?--w1-log needs a file}; shift 2 ;;
        --dt-binding-check) MODE=dtbinding; shift ;;
        --dtbs-check)       MODE=dtbs; shift ;;
        --patches)          PATCH_DIR=${2:?--patches needs a directory}; shift 2 ;;
        --tree)             TREE=${2:?--tree needs a directory}; shift 2 ;;
        --obj)              OBJ=${2:?--obj needs a directory}; shift 2 ;;
        --baseline)         BASELINE=${2:?--baseline needs a file}; shift 2 ;;
        --dtb)              DTBS+=("${2:?--dtb needs a name}"); shift 2 ;;
        --quiet)            QUIET=1; shift ;;
        --help|-h)          usage; exit 0 ;;
        *) echo "[check-kernel-quality] unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

[ -n "$MODE" ] || { usage >&2; echo "[check-kernel-quality] error: choose one of --checkpatch, --w1-log, --dt-binding-check, --dtbs-check" >&2; exit 2; }
[ -d "$PATCH_DIR" ] || { echo "[check-kernel-quality] error: no patch directory: $PATCH_DIR" >&2; exit 2; }

log()  { [ "$QUIET" = 1 ] || printf '[check-kernel-quality] %s\n' "$*"; }
fail() { printf '[check-kernel-quality] FAIL: %s\n' "$*" >&2; }
die()  { printf '[check-kernel-quality] ERROR: %s\n' "$*" >&2; exit 2; }

patch_files() {
    shopt -s nullglob
    local files=("$PATCH_DIR"/*.patch)
    shopt -u nullglob
    [ "${#files[@]}" -gt 0 ] || die "no *.patch files in $PATCH_DIR"
    printf '%s\n' "${files[@]}"
}

patched_paths() { # every b/ path the series touches
    local p
    while IFS= read -r p; do
        grep '^+++ ' "$p" | sed -n 's|^+++ b/||p'
    done < <(patch_files) | LC_ALL=C sort -u
}

baseline_keys() { # $1 = baseline file; prints patch|WARNING|message keys
    local line key
    [ -n "$1" ] && [ -f "$1" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        key=$(printf '%s\n' "$line" | awk -F'|' '{printf "%s|%s|%s\n", $1, $2, $3}' | sed 's/[[:space:]]*$//')
        case "$key" in
            *\|WARNING\|*) printf '%s\n' "$key" ;;
            *\|ERROR\|*)
                printf '[check-kernel-quality] NOTE: ignoring ERROR baseline entry (ERROR is unconditional): %s\n' "$key" >&2
                ;;
            *)
                printf '[check-kernel-quality] NOTE: ignoring baseline entry with unsupported level: %s\n' "$key" >&2
                ;;
        esac
    done < "$1"
}

dtbs_baseline_keys() { # $1 = baseline file; prints dtb|message keys
    local line
    [ -n "$1" ] && [ -f "$1" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        # The message itself may contain '|' (regex alternations); the reason
        # is the last field, so join every field between the dtb and it.
        printf '%s\n' "$line" | awk -F'|' '
            NF >= 2 {
                msg = $2
                for (i = 3; i < NF; i++) msg = msg "|" $i
                printf "%s|%s\n", $1, msg
            }'
    done < "$1"
}

mode_checkpatch() {
    [ -n "$TREE" ] || die "--checkpatch needs --tree (where scripts/checkpatch.pl lives)"
    local cp="$TREE/scripts/checkpatch.pl"
    [ -f "$cp" ] || die "checkpatch.pl not found at $cp"
    [ -n "$BASELINE" ] || BASELINE="${KERNEL_PATCH_BASELINE:-$REPO_DIR/configs/kernel/checkpatch-baseline.txt}"
    [ -f "$BASELINE" ] || die "baseline missing: $BASELINE (every finding must be listed with a reason)"

    local tmp keys new=0 errors=0 baselined=0
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/elish-kq.XXXXXX")
    trap 'rm -rf -- "$tmp"' RETURN
    baseline_keys "$BASELINE" > "$tmp/allowed"
    : > "$tmp/seen"

    local p base line level msg key
    while IFS= read -r p; do
        base=$(basename "$p")
        # stdin keeps checkpatch in patch mode: a tracked path would be read as a
        # source file and flag every context line as trailing whitespace.
        # checkpatch exits 1 when it reports style problems; anything above that
        # means it could not parse the patch at all.
        set +e
        perl "$cp" --no-tree --strict --no-signoff --terse - < "$p" > "$tmp/out" 2>&1
        local rc=$?
        set -e
        if [ "$rc" -gt 1 ]; then
            cat "$tmp/out" >&2
            fail "checkpatch could not run on $base (rc=$rc)"
            errors=$((errors + 1))
            continue
        fi
        while IFS= read -r line; do
            case "$line" in
                *': ERROR: '*)   level=ERROR;   msg=${line#*: ERROR: } ;;
                *': WARNING: '*) level=WARNING; msg=${line#*: WARNING: } ;;
                *) continue ;;
            esac
            key="$base|$level|$msg"
            printf '%s\n' "$key" >> "$tmp/seen"
            if [ "$level" = ERROR ]; then
                fail "$base: $level: $msg"
                new=$((new + 1))
                errors=$((errors + 1))
            elif grep -Fqx -- "$key" "$tmp/allowed"; then
                baselined=$((baselined + 1))
            else
                fail "$base: $level: $msg"
                new=$((new + 1))
            fi
        done < <(grep -E ':( ERROR| WARNING):' "$tmp/out" || true)
    done < <(patch_files)

    # stale baseline entries: a finding that disappeared should be removed from
    # the baseline instead of silently allowing a future regression.
    local stale=0
    while IFS= read -r key; do
        [ -n "$key" ] || continue
        if ! grep -Fqx -- "$key" "$tmp/seen"; then
            printf '[check-kernel-quality] NOTE: baseline entry no longer found: %s\n' "$key" >&2
            stale=$((stale + 1))
        fi
    done < "$tmp/allowed"

    log "checkpatch: $(wc -l < "$tmp/seen" | tr -d ' ') finding(s), $baselined baselined, $new new, $stale stale"
    [ "$errors" -eq 0 ] && [ "$new" -eq 0 ]
}

mode_w1() {
    [ -f "$LOG" ] || die "no such build log: $LOG"
    [ -n "$BASELINE" ] || BASELINE="${KERNEL_W1_BASELINE:-$REPO_DIR/configs/kernel/w1-baseline.txt}"
    local tmp
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/elish-w1.XXXXXX")
    trap 'rm -rf -- "$tmp"' RETURN
    : > "$tmp/allowed"
    if [ -f "$BASELINE" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in ''|'#'*) continue ;; esac
            printf '%s\n' "$line" | awk -F'|' '{gsub(/[[:space:]]+$/, "", $1); gsub(/[[:space:]]+$/, "", $2); printf "%s|%s\n", $1, $2}'
        done < "$BASELINE" > "$tmp/allowed"
    fi
    patched_paths > "$tmp/touched"
    local line path msg hits=0 baselined=0 new=0
    while IFS= read -r line; do
        case "$line" in *': warning: '*) ;; *) continue ;; esac
        path=${line%%:*}
        msg=${line#*: warning: }
        msg=${msg%% [-W*}
        msg=${msg%% [*]}
        # match the path suffix against a file the series touches
        local hit=""
        while IFS= read -r touched; do
            case "$path" in
                *"/$touched"|"$touched") hit="$touched"; break ;;
            esac
        done < "$tmp/touched"
        [ -n "$hit" ] || continue
        hits=$((hits + 1))
        if grep -Fqx -- "$hit|$msg" "$tmp/allowed"; then
            baselined=$((baselined + 1))
        else
            fail "$hit: $msg"
            new=$((new + 1))
        fi
    done < "$LOG"
    log "w=1: $hits warning(s) in patched files, $baselined baselined, $new new"
    [ "$new" -eq 0 ]
}

need_dt_tools() {
    python3 -c 'import dtschema' 2>/dev/null || \
        die "dt-schema missing (install python-dtschema; CI needs the same package)"
    command -v yamllint >/dev/null 2>&1 || die "yamllint missing (install yamllint)"
}

mode_dtbinding() {
    [ -n "$TREE" ] && [ -n "$OBJ" ] || die "--dt-binding-check needs --tree and --obj"
    local touch
    touch=$(patched_paths | grep -E '^(Documentation/devicetree/bindings/|include/dt-bindings/)' || true)
    if [ -z "$touch" ]; then
        log "dt_binding_check: SKIP (patch series touches no devicetree bindings)"
        return 0
    fi
    need_dt_tools
    local schema_files
    schema_files=$(printf '%s\n' "$touch" | paste -sd: -)
    log "dt_binding_check: bindings touched: $(printf '%s' "$touch" | tr '\n' ' ')"
    make -C "$TREE" O="$OBJ" ARCH="$ARCH" LLVM=1 \
        DT_SCHEMA_FILES="$schema_files" dt_binding_check
}

mode_dtbs() {
    [ -n "$TREE" ] && [ -n "$OBJ" ] || die "--dtbs-check needs --tree and --obj"
    need_dt_tools
    if [ "${#DTBS[@]}" -eq 0 ]; then
        DTBS=(qcom/sm8250-xiaomi-elish-csot.dtb qcom/sm8250-xiaomi-elish-boe.dtb
              qcom/sm8250-xiaomi-elish-csot-fpc.dtb qcom/sm8250-xiaomi-elish-boe-fpc.dtb)
    fi
    [ -n "$BASELINE" ] || BASELINE="${KERNEL_DTBS_BASELINE:-$REPO_DIR/configs/kernel/dtbs-check-baseline.txt}"
    [ -f "$BASELINE" ] || die "dtbs baseline missing: $BASELINE"

    local tmp rc=0
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/elish-dtbs.XXXXXX")
    trap 'rm -rf -- "$tmp"' RETURN
    dtbs_baseline_keys "$BASELINE" > "$tmp/allowed"

    # Kbuild skips a target whose saved command is unchanged; drop only the
    # per-DTB command file so every invocation actually runs dt-validate.
    local dtb target cmd
    for dtb in "${DTBS[@]}"; do
        case "$dtb" in *..*) continue ;; esac
        case "$dtb" in
            arch/*) target="$OBJ/$dtb" ;;
            *)      target="$OBJ/arch/$ARCH/boot/dts/$dtb" ;;
        esac
        cmd="$(dirname "$target")/.$(basename "$target").cmd"
        rm -f -- "$cmd"
    done

    log "dtbs_check: CHECK_DTBS=1 ${DTBS[*]}"
    set +e
    make -C "$TREE" O="$OBJ" ARCH="$ARCH" LLVM=1 CHECK_DTBS=y "${DTBS[@]}" 2>&1 | tee "$tmp/out"
    rc=${PIPESTATUS[0]}
    set -e
    if [ "$rc" -ne 0 ]; then
        fail "dtbs_check could not run (make rc=$rc)"
    fi

    # dt-validate prints one finding per unindented DTB line; the indented
    # continuation lines describe the finding above, not separate warnings.
    awk '
        /^[[:space:]]/ { next }
        {
            i = index($0, ".dtb: ")
            if (i == 0) next
            path = substr($0, 1, i + 3)
            msg = substr($0, i + 6)
            n = split(path, parts, "/")
            printf "%s|%s\n", parts[n], msg
        }
    ' "$tmp/out" | LC_ALL=C sort -u > "$tmp/seen"

    local key new=0 baselined=0 stale=0
    while IFS= read -r key; do
        [ -n "$key" ] || continue
        if grep -Fqx -- "$key" "$tmp/allowed"; then
            baselined=$((baselined + 1))
        else
            fail "dtbs_check: $key"
            new=$((new + 1))
        fi
    done < "$tmp/seen"

    while IFS= read -r key; do
        [ -n "$key" ] || continue
        if ! grep -Fqx -- "$key" "$tmp/seen"; then
            printf '[check-kernel-quality] NOTE: dtbs baseline entry no longer found: %s\n' "$key" >&2
            stale=$((stale + 1))
        fi
    done < "$tmp/allowed"

    log "dtbs_check: $(wc -l < "$tmp/seen" | tr -d ' ') finding(s), $baselined baselined, $new new, $stale stale"
    [ "$rc" -eq 0 ] && [ "$new" -eq 0 ]
}

case "$MODE" in
    checkpatch) mode_checkpatch ;;
    w1)         mode_w1 ;;
    dtbinding)  mode_dtbinding ;;
    dtbs)       mode_dtbs ;;
esac
