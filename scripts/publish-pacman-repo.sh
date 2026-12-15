#!/usr/bin/env bash
# =============================================================================
# publish-pacman-repo.sh — build the self-hosted elish pacman repository tree.
#
# Output layout under <out>/aarch64/ (static HTTPS tree; docs/pacman-repo.md):
#   <repo>.db.tar.gz / <repo>.files.tar.gz   repo-add databases (real files)
#   <repo>.db / <repo>.files                 symlinks created by repo-add
#   *.pkg.tar.zst                            packages copied from --pkgdir
#   *.sig                                    with --sign-key / package .sig
#   REPO-INFO                                audit text: repo, UTC date, packages, signed
#
# Database names never carry a date: clients use one fixed Server URL and the
# moving release tag pacman-latest replaces the assets on every publish. The
# UTC publish date is recorded in REPO-INFO instead.
#
# usage: publish-pacman-repo.sh --pkgdir <dir> --out <dir> [--repo elish]
#                               [--sign-key <fpr>] [--help]
#
#   --pkgdir DIR      directory containing the *.pkg.tar.zst files to publish
#   --out DIR         output root; the repository is written to DIR/aarch64/
#   --repo NAME       repository name, default: elish
#   --sign-key FPR    sign the databases with `repo-add -s -k FPR`; without it
#                     the databases stay unsigned and a warning is printed
#   -h, --help        show this help
#
# Exit status: 0 repository built, 1 build/verification failure, 2 usage error.
# =============================================================================
set -euo pipefail

PROG=${0##*/}
PKGDIR=
OUT=
REPO=elish
SIGN_KEY=

usage() {
  sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'
}
say()       { printf '%s\n' "$*"; }
warn()      { printf '%s: warning: %s\n' "$PROG" "$*" >&2; }
die()       { printf '%s: error: %s\n' "$PROG" "$*" >&2; exit 1; }
die_usage() { printf '%s: %s\n' "$PROG" "$*" >&2; printf "Try '%s --help'.\n" "$PROG" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case $1 in
    --pkgdir)   [ $# -ge 2 ] || die_usage '--pkgdir requires a directory'; PKGDIR=$2; shift 2 ;;
    --out)      [ $# -ge 2 ] || die_usage '--out requires a directory'; OUT=$2; shift 2 ;;
    --repo)     [ $# -ge 2 ] || die_usage '--repo requires a name'; REPO=$2; shift 2 ;;
    --sign-key) [ $# -ge 2 ] || die_usage '--sign-key requires a key id/fingerprint'; SIGN_KEY=$2; shift 2 ;;
    -h|--help)  usage; exit 0 ;;
    *)          die_usage "unknown option: $1" ;;
  esac
done

[ -n "$PKGDIR" ] || die_usage '--pkgdir is required'
[ -n "$OUT" ] || die_usage '--out is required'
[ -d "$PKGDIR" ] || die "no such package directory: $PKGDIR"
[[ "$REPO" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die_usage "invalid --repo name: $REPO"
if [ -n "$SIGN_KEY" ]; then
  [[ "$SIGN_KEY" =~ ^[0-9A-Fa-f]{8,40}$ ]] || die_usage "--sign-key must be a hex key id or fingerprint: $SIGN_KEY"
fi

for tool in repo-add bsdtar sha256sum realpath date; do
  command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool (pacman provides repo-add)"
done

shopt -s nullglob
pkgs=("$PKGDIR"/*.pkg.tar.zst)
shopt -u nullglob
[ "${#pkgs[@]}" -gt 0 ] || die "no *.pkg.tar.zst packages in $PKGDIR"
mapfile -d '' -t pkgs < <(printf '%s\0' "${pkgs[@]}" | LC_ALL=C sort -z)
for pkg in "${pkgs[@]}"; do
  bsdtar -xOf "$pkg" .PKGINFO >/dev/null 2>&1 \
    || die "$pkg: no .PKGINFO entry (not a pacman package)"
done

dest=$OUT/aarch64
mkdir -p "$dest"
names=()
for pkg in "${pkgs[@]}"; do
  base=${pkg##*/}
  names+=("$base")
  src=$(realpath -- "$pkg")
  dst=$(realpath -m -- "$dest/$base")
  if [ "$src" != "$dst" ]; then
    cp -p -- "$pkg" "$dest/$base"
  fi
  if [ -f "$pkg.sig" ]; then
    cp -p -- "$pkg.sig" "$dest/$base.sig"
  fi
done

repo_add=(repo-add)
if [ -n "$SIGN_KEY" ]; then
  say "signing databases with key $SIGN_KEY"
  repo_add+=(-s -k "$SIGN_KEY")
else
  warn "no --sign-key given: $REPO.db.tar.gz and $REPO.files.tar.gz will be unsigned; clients need a relaxed SigLevel (docs/pacman-repo.md)"
fi
( cd "$dest" && "${repo_add[@]}" "$REPO.db.tar.gz" "${names[@]}" )

[ -f "$dest/$REPO.db.tar.gz" ] || die "repo-add did not create $REPO.db.tar.gz"
[ -f "$dest/$REPO.files.tar.gz" ] || die "repo-add did not create $REPO.files.tar.gz"
for pair in "$REPO.db:$REPO.db.tar.gz" "$REPO.files:$REPO.files.tar.gz"; do
  link=${pair%%:*}
  target=${pair#*:}
  [ -L "$dest/$link" ] || ln -sfn "$target" "$dest/$link"
done

generated_utc=$(date -u +%Y%m%d)
signed=no
[ -n "$SIGN_KEY" ] && signed=yes
info_tmp=$(mktemp "$dest/.REPO-INFO.XXXXXX")
{
  printf 'repo=%s\n' "$REPO"
  printf 'generated_utc=%s\n' "$generated_utc"
  printf 'signed=%s\n' "$signed"
  [ -z "$SIGN_KEY" ] || printf 'sign_key=%s\n' "$SIGN_KEY"
  for base in "${names[@]}"; do
    sum=$(sha256sum -- "$dest/$base" | awk '{print $1}')
    printf 'package=%s %s\n' "$sum" "$base"
  done
} > "$info_tmp"
chmod 0644 "$info_tmp"
mv -f -- "$info_tmp" "$dest/REPO-INFO"

say "repository written to $dest"
for base in "$REPO.db" "$REPO.db.tar.gz" "$REPO.files" "$REPO.files.tar.gz" \
            "REPO-INFO" "${names[@]}"; do
  say "  $base"
done

base_url=${ELISH_PKG_REPO_URL:-https://example.invalid/elish-pacman}
base_url=${base_url%/}
say ''
if [ -z "${ELISH_PKG_REPO_URL:-}" ]; then
  say "# replace the placeholder base URL with the https host that serves $OUT/"
fi
say '# pacman.conf'
say "[$REPO]"
say 'SigLevel = Required DatabaseOptional'
say "Server = $base_url/aarch64"
if [ -z "$SIGN_KEY" ]; then
  say '# unsigned database: for local-only testing relax to "SigLevel = Optional TrustAll"'
fi
