#!/usr/bin/env bash
# =============================================================================
# check-package-quality.sh — metadata + namcap gate for built elish packages.
#
# Usage: check-package-quality.sh --pkg <file> [--pkg <file> ...]
#                                  [--pkg-dir <dir>] [--require-namcap]
#                                  [--allow-missing-namcap] [--help]
#
#   --pkg FILE             a .pkg.tar.zst to check; repeatable
#   --pkg-dir DIR          check every *.pkg.tar.zst directly inside DIR
#   --require-namcap       namcap is mandatory (the default when neither flag
#                          is given); its absence is exit 2
#   --allow-missing-namcap absent namcap prints the skip reason and still
#                          returns 0 after the .PKGINFO checks pass
#   --help                 this text
#
# Every package must carry a non-empty .PKGINFO pkgdesc, url and license.
# namcap runs twice: once with -i (all default rules plus information) and once
# with -r sodepends (namcap(1): -r takes a comma-separated RULELIST of rule
# names, and sodepends is the shared-library dependency rule; the old 'depends'
# spelling is not a rule name in namcap 3.6). Any E: line fails the gate and every W: line is
# printed. Accepted findings are listed in scripts/lib/namcap-allowlist.txt as
# `tag fragment|reason`, one per line; the fragment is matched as a substring of
# the namcap line.
#
# namcap is looked up on PATH first. When the host is native aarch64 and the
# build chroot (.build/aarch64-chroot, or $CHROOT) carries /usr/bin/namcap, it
# runs the same binary inside that chroot through scripts/chroot-dev.sh (so the
# package list handed to make-aarch64-chroot.sh must include namcap). On an
# x86_64 host without binfmt the chroot binary cannot run: that is the missing-
# namcap case, not a failure of the metadata gate.
#
# Exit codes: 0 pass or skipped namcap with --allow-missing-namcap; 1 quality
# failure (empty metadata, namcap E:, crash); 2 usage error or required namcap
# missing.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ALLOWLIST="${ALLOWLIST:-$REPO_DIR/scripts/lib/namcap-allowlist.txt}"
CHROOT="${CHROOT:-$REPO_DIR/.build/aarch64-chroot}"
# namcap(1): -r takes a comma-separated RULELIST of rule names (see namcap -L),
# not a flag on its own. sodepends is the runtime shared-library rule and is the
# useful second pass for a packaged kernel.
NAMCAP_RULES="sodepends"

usage() { cat <<'EOF'
usage: check-package-quality.sh --pkg <file> [--pkg <file> ...] [--pkg-dir <dir>]
                                 [--require-namcap | --allow-missing-namcap] [--help]

  --pkg FILE            package to check (.pkg.tar.zst); repeatable
  --pkg-dir DIR         check every *.pkg.tar.zst directly inside DIR
  --require-namcap      fail with exit 2 when namcap is missing (default)
  --allow-missing-namcap  print the skip reason and return 0 when namcap is
                        missing (the .PKGINFO checks still run)
  --help                this text

Checks: .PKGINFO pkgdesc/url/license are non-empty; namcap -i and
namcap -r sodepends produce no un-allowlisted E: lines (W: lines are printed).
Allowlist: scripts/lib/namcap-allowlist.txt, one `tag fragment|reason` per line.
EOF
}

log() { printf '[check-package-quality] %s\n' "$*"; }
usage_error() { printf 'check-package-quality: %s\n' "$*" >&2; exit 2; }

trim() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

PKGS=()
REQUIRE_NAMCAP=0
ALLOW_MISSING=0

while [ $# -gt 0 ]; do
    case "$1" in
        --pkg)
            [ $# -ge 2 ] || usage_error "--pkg needs a package file"
            PKGS+=("$2"); shift 2 ;;
        --pkg-dir)
            [ $# -ge 2 ] || usage_error "--pkg-dir needs a directory"
            [ -d "$2" ] || usage_error "--pkg-dir: no such directory: $2"
            shopt -s nullglob
            found=("$2"/*.pkg.tar.zst)
            shopt -u nullglob
            [ "${#found[@]}" -gt 0 ] || usage_error "--pkg-dir: no *.pkg.tar.zst in $2"
            PKGS+=("${found[@]}"); shift 2 ;;
        --require-namcap)
            REQUIRE_NAMCAP=1; shift ;;
        --allow-missing-namcap)
            ALLOW_MISSING=1; shift ;;
        -h|--help)
            usage; exit 0 ;;
        *)
            printf 'check-package-quality: unknown argument: %s\n' "$1" >&2
            usage >&2; exit 2 ;;
    esac
done

[ "${#PKGS[@]}" -gt 0 ] || usage_error "no packages given (use --pkg or --pkg-dir)"
[ "$REQUIRE_NAMCAP" -eq 1 ] && [ "$ALLOW_MISSING" -eq 1 ] &&
    usage_error "--require-namcap and --allow-missing-namcap are mutually exclusive"
command -v bsdtar >/dev/null 2>&1 || usage_error "bsdtar is required (libarchive)"
for pkg in "${PKGS[@]}"; do
    [ -f "$pkg" ] || usage_error "no such package: $pkg"
done

FAIL=0
declare -a LABEL=()

# ------------------------------------------------------------ .PKGINFO --------
for pkg in "${PKGS[@]}"; do
    if ! info=$(bsdtar -xOf "$pkg" .PKGINFO 2>/dev/null); then
        printf 'FAIL %s: cannot read .PKGINFO (not a pacman package?)\n' "$pkg"
        LABEL+=("$(basename "$pkg")")
        FAIL=1
        continue
    fi
    pkgname=$(printf '%s\n' "$info" | sed -n 's/^pkgname = //p' | head -n 1)
    label="${pkgname:-$(basename "$pkg")}"
    LABEL+=("$label")
    missing=""
    for key in pkgdesc url license; do
        value=$(printf '%s\n' "$info" | sed -n "s/^$key = //p" | head -n 1)
        value=$(trim "$value")
        if [ -z "${value//[[:space:]]/}" ]; then
            printf 'FAIL %s: .PKGINFO %s is empty\n' "$label" "$key"
            FAIL=1
            missing="$missing $key"
        fi
    done
    [ -z "$missing" ] && printf 'ok   %s: .PKGINFO pkgdesc/url/license present\n' "$label"
done

# ------------------------------------------------------------- namcap --------
NAM_E=""
NAM_W=""
if [ -n "${NAMCAP:-}" ]; then
    if [ -x "$NAMCAP" ] || command -v "$NAMCAP" >/dev/null 2>&1; then
        NAM_E=$(command -v "$NAMCAP" 2>/dev/null || printf '%s' "$NAMCAP")
    fi
elif command -v namcap >/dev/null 2>&1; then
    NAM_E=$(command -v namcap)
fi

MODE=""
SUDO=()
[ "$(id -u)" -eq 0 ] || SUDO=(sudo)
if [ -n "$NAM_E" ]; then
    MODE=host
elif [ "$(uname -m)" = aarch64 ] && [ -x "$CHROOT/usr/bin/namcap" ]; then
    MODE=chroot
    CHROOT=$(cd -P "$CHROOT" && pwd) || usage_error "cannot resolve chroot path: $CHROOT"
    [ "$(id -u)" -eq 0 ] || command -v sudo >/dev/null 2>&1 ||
        usage_error "chroot namcap needs root or sudo: $CHROOT/usr/bin/namcap"
fi

if [ -z "$MODE" ]; then
    why="no namcap on PATH and no native-aarch64 chroot namcap at $CHROOT/usr/bin/namcap (host $(uname -m))"
    if [ "$ALLOW_MISSING" -eq 1 ]; then
        log "SKIP namcap: $why; --allow-missing-namcap given"
        [ "$FAIL" -eq 0 ] && exit 0 || exit 1
    fi
    printf 'check-package-quality: namcap is required but unavailable: %s\n' "$why" >&2
    printf 'check-package-quality: install namcap or pass --allow-missing-namcap\n' >&2
    exit 2
fi

# ---------------------------------------------------------- allowlist --------
ALLOW_FRAG=()
ALLOW_REASON=()
if [ -f "$ALLOWLIST" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        case "$line" in
            *'|'*) ;;
            *) printf 'check-package-quality: %s: malformed allowlist line (want "fragment|reason"): %s\n' "$ALLOWLIST" "$line" >&2; exit 2 ;;
        esac
        frag=$(trim "${line%%|*}")
        reason=$(trim "${line#*|}")
        if [ -z "$frag" ] || [ -z "$reason" ]; then
            printf 'check-package-quality: %s: allowlist line needs a non-empty fragment and reason: %s\n' "$ALLOWLIST" "$line" >&2
            exit 2
        fi
        ALLOW_FRAG+=("$frag")
        ALLOW_REASON+=("$reason")
    done < "$ALLOWLIST"
else
    log "no namcap allowlist at $ALLOWLIST"
fi

# allowlisted LINE -> sets ALLOW_HIT; returns 0 when a fragment matched
ALLOW_HIT=""
allowlisted() {
    local i
    ALLOW_HIT=""
    [ "${#ALLOW_FRAG[@]}" -gt 0 ] || return 1
    for i in "${!ALLOW_FRAG[@]}"; do
        case "$1" in
            *"${ALLOW_FRAG[$i]}"*)
                ALLOW_HIT="${ALLOW_REASON[$i]}"
                return 0 ;;
        esac
    done
    return 1
}

classify() { # $1=label $2=output
    local label="$1" out="$2" line kind
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        kind=""
        if [[ "$line" =~ (^|[[:space:]])E: ]]; then kind=E
        elif [[ "$line" =~ (^|[[:space:]])W: ]]; then kind=W
        else kind=I
        fi
        printf 'namcap %s: %s\n' "$label" "$line"
        if [ "$kind" = E ]; then
            if allowlisted "$line"; then
                printf '     allowlisted E: %s\n' "$ALLOW_HIT"
            else
                printf 'FAIL %s: namcap error not in %s\n' "$label" "$ALLOWLIST"
                FAIL=1
            fi
        elif [ "$kind" = W ]; then
            if allowlisted "$line"; then
                printf '     allowlisted W: %s\n' "$ALLOW_HIT"
            fi
        fi
    done <<< "$out"
}

STAGE_HOST=""
cleanup() {
    [ -n "$STAGE_HOST" ] || return 0
    "${SUDO[@]}" rm -rf -- "$STAGE_HOST" 2>/dev/null || true
}
trap cleanup EXIT

if [ "$MODE" = chroot ]; then
    [ -d "$CHROOT/tmp" ] || usage_error "chroot has no /tmp: $CHROOT"
    STAGE_HOST=$("${SUDO[@]}" mktemp -d "$CHROOT/tmp/elish-pkgcheck.XXXXXX") ||
        usage_error "cannot create a staging directory inside $CHROOT/tmp"
fi

run_namcap() { # $1=package path (host when MODE=host, inside chroot otherwise), rest=namcap options
    local pkg="$1"; shift
    if [ "$MODE" = chroot ]; then
        "${SUDO[@]}" bash "$REPO_DIR/scripts/chroot-dev.sh" "$CHROOT" -- /usr/bin/namcap "$@" "$pkg"
    else
        "$NAM_E" "$@" "$pkg"
    fi
}

for idx in "${!PKGS[@]}"; do
    pkg="${PKGS[$idx]}"
    label="${LABEL[$idx]}"
    target="$pkg"
    if [ "$MODE" = chroot ]; then
        base=$(basename "$pkg")
        "${SUDO[@]}" cp -- "$pkg" "$STAGE_HOST/$base" ||
            usage_error "cannot stage $pkg into $CHROOT/tmp"
        target="${STAGE_HOST#"$CHROOT"}/$base"
    fi
    log "namcap -i $label"
    out=$(run_namcap "$target" -i 2>&1); rc=$?
    classify "$label" "$out"
    if [ "$rc" -ne 0 ] && ! printf '%s\n' "$out" | grep -Eq '(^|[[:space:]])[EW]:'; then
        printf 'FAIL %s: namcap -i exited %d without a finding\n' "$label" "$rc"
        FAIL=1
    fi
    log "namcap -r $NAMCAP_RULES $label"
    out=$(run_namcap "$target" -r "$NAMCAP_RULES" 2>&1); rc=$?
    classify "$label" "$out"
    if [ "$rc" -ne 0 ] && ! printf '%s\n' "$out" | grep -Eq '(^|[[:space:]])[EW]:'; then
        printf 'FAIL %s: namcap -r %s exited %d without a finding\n' "$label" "$NAMCAP_RULES" "$rc"
        FAIL=1
    fi
done

if [ "$FAIL" -ne 0 ]; then
    log "FAIL: ${#PKGS[@]} package(s) checked, quality gate failed"
    exit 1
fi
log "OK: ${#PKGS[@]} package(s) passed .PKGINFO and namcap checks"
exit 0
