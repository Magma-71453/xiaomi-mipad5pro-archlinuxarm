#!/usr/bin/env bash
# =============================================================================
# check-kernel-config.sh — assert resolved symbols in a kernel .config
#
# olddefconfig silently drops a fragment symbol whose dependency is unmet, and a
# missing cooling device or LSM then only shows up as a runtime log line. Assert
# the resolved values instead of trusting the fragment.
#
# Usage:
#   check-kernel-config.sh --config FILE --requirements FILE [--quiet]
#   check-kernel-config.sh --config FILE --expect CONFIG_X=y [--expect ...]
#
# Requirement syntax, one per line (blank lines and '#' comments ignored):
#   CONFIG_FOO=y     resolved value must be exactly y
#   CONFIG_FOO=m     resolved value must be exactly m
#   CONFIG_FOO=n     symbol must be unset ('# CONFIG_FOO is not set' or absent)
#   !CONFIG_FOO=y    symbol must not resolve to y
#
# Exit 0 only when every requirement holds. Without --quiet one line per
# requirement is printed, so a CI log shows what was actually asserted.
# =============================================================================
set -euo pipefail

CONFIG_FILE=""
REQ_FILE=""
QUIET=0
declare -a EXPECTS=()

usage() { sed -n '4,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --config)       CONFIG_FILE=${2:?--config needs a file}; shift 2 ;;
        --requirements) REQ_FILE=${2:?--requirements needs a file}; shift 2 ;;
        --expect)       EXPECTS+=("${2:?--expect needs SYM=VAL}"); shift 2 ;;
        --quiet)        QUIET=1; shift ;;
        --help|-h)      usage; exit 0 ;;
        *)              echo "error: unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

[ -n "$CONFIG_FILE" ] || { echo "error: --config is required" >&2; exit 2; }
[ -f "$CONFIG_FILE" ] || { echo "error: no such config: $CONFIG_FILE" >&2; exit 2; }
[ -s "$CONFIG_FILE" ] || { echo "error: empty config: $CONFIG_FILE" >&2; exit 2; }

check_one() { # $1 = requirement
    local req=$1 sym val neg=0 rc
    case "$req" in
        \!*) neg=1; req=${req#!} ;;
    esac
    case "$req" in
        *=*) ;;
        *) echo "error: requirement without '=': $1" >&2; return 2 ;;
    esac
    sym=${req%%=*}
    val=${req#*=}

    case "$val" in
        y|m|n) ;;
        *) echo "error: requirement value must be y, m or n: $1" >&2; return 2 ;;
    esac
    case "$sym" in
        CONFIG_*) ;;
        *) echo "error: requirement symbol must start with CONFIG_: $1" >&2; return 2 ;;
    esac

    if [ "$neg" = 1 ]; then
        if grep -qx "^$sym=$val" "$CONFIG_FILE"; then rc=1; else rc=0; fi
    elif [ "$val" = n ]; then
        # unset means either absent or the explicit "is not set" comment
        if grep -qE "^$sym=(y|m)$" "$CONFIG_FILE"; then rc=1; else rc=0; fi
    else
        if grep -qx "^$sym=$val" "$CONFIG_FILE"; then rc=0; else rc=1; fi
    fi

    if [ "$rc" -eq 0 ]; then
        [ "$QUIET" = 1 ] || printf '  ok    %s\n' "$1"
    else
        printf '  FAIL  %s\n' "$1" >&2
    fi
    return "$rc"
}

fails=0 total=0
if [ -n "$REQ_FILE" ]; then
    [ -f "$REQ_FILE" ] || { echo "error: no such requirements file: $REQ_FILE" >&2; exit 2; }
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%%#*}
        line=$(printf '%s' "$line" | tr -d '[:space:]')
        [ -n "$line" ] || continue
        total=$((total + 1))
        check_one "$line" || fails=$((fails + 1))
    done < "$REQ_FILE"
fi

for req in ${EXPECTS[@]+"${EXPECTS[@]}"}; do
    total=$((total + 1))
    check_one "$req" || fails=$((fails + 1))
done

[ "$total" -gt 0 ] || { echo "error: no requirements given" >&2; exit 2; }
[ "$fails" -eq 0 ] || { echo "error: $fails of $total kernel-config requirement(s) failed: $CONFIG_FILE" >&2; exit 1; }
[ "$QUIET" = 1 ] || printf '  ok    %d kernel-config requirement(s) hold: %s\n' "$total" "$CONFIG_FILE"
exit 0
