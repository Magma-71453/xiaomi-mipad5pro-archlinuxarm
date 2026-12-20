#!/usr/bin/env bash
# =============================================================================
# publish-pacman-repo.sh — build the self-hosted elish pacman repository tree.
#
# Output layout under <out>/aarch64/ (static HTTPS tree; docs/pacman-repo.md):
#   <repo>.db.tar.gz / <repo>.files.tar.gz   repo-add databases (real files)
#   <repo>.db / <repo>.files                 symlinks created by repo-add
#   <repo>.db.sig / <repo>.files.sig         symlinks to the database .sig files
#   *.pkg.tar.zst                            packages copied from --pkgdir
#   *.sig                                    detached package signatures
#                                            (a ':' from a pkgver epoch is
#                                            normalized to '.' for GitHub; the
#                                            epoch stays in .PKGINFO and the DB)
#   REPO-INFO                                audit text: repo, UTC date, packages,
#                                            signed state, sign key, package hashes
#
# Database names never carry a date: clients use one fixed Server URL and the
# moving release tag pacman-latest replaces the assets on every publish. The
# UTC publish date is recorded in REPO-INFO instead.
#
# usage: publish-pacman-repo.sh --pkgdir <dir> --out <dir> [--repo elish]
#                               [--sign-key <fpr>] [--require-signed]
#                               [--gpg-passphrase-file <file>] [--help]
#
#   --pkgdir DIR      directory containing the *.pkg.tar.zst files to publish
#   --out DIR         output root; the repository is written to DIR/aarch64/
#   --repo NAME       repository name, default: elish
#   --sign-key FPR    sign every package and the databases with key FPR; without
#                     it the databases stay unsigned and a warning is printed
#   --require-signed  fail closed unless --sign-key is also given
#   --gpg-passphrase-file FILE
#                     read the signing key passphrase from FILE (never from the
#                     command line); used for non-interactive loopback signing
#                     of both packages and `repo-add -s -k`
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
REQUIRE_SIGNED=0
GPG_PASSPHRASE_FILE=

usage() {
  sed -n '2,/^# Exit status/p' "$0" | sed 's/^# \{0,1\}//'
}
say()       { printf '%s\n' "$*"; }
warn()      { printf '%s: warning: %s\n' "$PROG" "$*" >&2; }
die()       { printf '%s: error: %s\n' "$PROG" "$*" >&2; exit 1; }
die_usage() { printf '%s: %s\n' "$PROG" "$*" >&2; printf "Try '%s --help'.\n" "$PROG" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case $1 in
    --pkgdir)                [ $# -ge 2 ] || die_usage '--pkgdir requires a directory'; PKGDIR=$2; shift 2 ;;
    --out)                   [ $# -ge 2 ] || die_usage '--out requires a directory'; OUT=$2; shift 2 ;;
    --repo)                  [ $# -ge 2 ] || die_usage '--repo requires a name'; REPO=$2; shift 2 ;;
    --sign-key)              [ $# -ge 2 ] || die_usage '--sign-key requires a key id/fingerprint'; SIGN_KEY=$2; shift 2 ;;
    --require-signed)        REQUIRE_SIGNED=1; shift ;;
    --gpg-passphrase-file)   [ $# -ge 2 ] || die_usage '--gpg-passphrase-file requires a file'; GPG_PASSPHRASE_FILE=$2; shift 2 ;;
    -h|--help)               usage; exit 0 ;;
    *)                       die_usage "unknown option: $1" ;;
  esac
done

[ -n "$PKGDIR" ] || die_usage '--pkgdir is required'
[ -n "$OUT" ] || die_usage '--out is required'
[ -d "$PKGDIR" ] || die "no such package directory: $PKGDIR"
[[ "$REPO" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die_usage "invalid --repo name: $REPO"
if [ -n "$SIGN_KEY" ]; then
  [[ "$SIGN_KEY" =~ ^[0-9A-Fa-f]{8,40}$ ]] || die_usage "--sign-key must be a hex key id or fingerprint: $SIGN_KEY"
fi
if [ "$REQUIRE_SIGNED" -eq 1 ] && [ -z "$SIGN_KEY" ]; then
  die "--require-signed given without --sign-key: refusing to publish an unsigned repository"
fi
if [ -n "$GPG_PASSPHRASE_FILE" ]; then
  [ -n "$SIGN_KEY" ] || die_usage '--gpg-passphrase-file requires --sign-key'
  [ -f "$GPG_PASSPHRASE_FILE" ] || die "no such passphrase file: $GPG_PASSPHRASE_FILE"
  [ -r "$GPG_PASSPHRASE_FILE" ] || die "passphrase file is not readable: $GPG_PASSPHRASE_FILE"
fi

for tool in repo-add bsdtar sha256sum realpath date; do
  command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool (pacman provides repo-add)"
done
if [ -n "$SIGN_KEY" ]; then
  command -v gpg >/dev/null 2>&1 || die "missing required tool: gpg (needed with --sign-key)"
fi
REAL_GPG=
[ -z "$SIGN_KEY" ] || REAL_GPG=$(command -v gpg)

shopt -s nullglob
pkgs=("$PKGDIR"/*.pkg.tar.zst)
shopt -u nullglob
[ "${#pkgs[@]}" -gt 0 ] || die "no *.pkg.tar.zst packages in $PKGDIR"
mapfile -d '' -t pkgs < <(printf '%s\0' "${pkgs[@]}" | LC_ALL=C sort -z)
for pkg in "${pkgs[@]}"; do
  bsdtar -xOf "$pkg" .PKGINFO >/dev/null 2>&1 \
    || die "$pkg: no .PKGINFO entry (not a pacman package)"
done

# repo-add (pacman 7) invokes gpg with a fixed argument vector
# (`--batch --yes --detach-sign --use-agent --no-armor -u KEY`), which cannot
# take --passphrase-file itself. When a passphrase file is supplied, put a
# temporary gpg wrapper first in PATH that adds loopback pinentry only for
# signing invocations; the passphrase itself never appears in any argv.
SIGN_WRAP=
if [ -n "$GPG_PASSPHRASE_FILE" ]; then
  SIGN_WRAP=$(mktemp -d)
  trap 'rm -rf -- "$SIGN_WRAP"' EXIT
  printf -v real_gpg_q '%q' "$REAL_GPG"
  printf -v pass_file_q '%q' "$GPG_PASSPHRASE_FILE"
  cat > "$SIGN_WRAP/gpg" <<WRAPEOF
#!/usr/bin/env bash
for arg in "\$@"; do
  case "\$arg" in
    --detach-sign|--sign|--clearsign|-b|-s)
      exec $real_gpg_q --pinentry-mode loopback --passphrase-file $pass_file_q "\$@"
      ;;
  esac
done
exec $real_gpg_q "\$@"
WRAPEOF
  chmod 700 "$SIGN_WRAP/gpg"
  export PATH="$SIGN_WRAP:$PATH"
fi

dest=$OUT/aarch64
mkdir -p "$dest"
pkgdir_real=$(realpath -- "$PKGDIR")
dest_real=$(realpath -- "$dest")
if [ "$pkgdir_real" != "$dest_real" ]; then
  # Republishing into a reused output tree must not leave stale package files
  # that are not listed in the new REPO-INFO.
  shopt -s nullglob
  stale=("$dest"/*.pkg.tar.zst "$dest"/*.pkg.tar.zst.sig)
  shopt -u nullglob
  if [ "${#stale[@]}" -gt 0 ]; then
    rm -f -- "${stale[@]}"
  fi
fi
names=()
declare -A seen_names=()
for pkg in "${pkgs[@]}"; do
  base=${pkg##*/}
  # GitHub Actions artifacts reject ':' and GitHub Releases rewrite it, while
  # pacman epoch versions put ':' into makepkg's archive filename. Publish the
  # package under the GitHub-safe '.' form; .PKGINFO, the database VERSION and
  # pacman's install logic keep the real epoch (B-216).
  safe_base=${base//:/.}
  if [ -n "${seen_names[$safe_base]+x}" ]; then
    die "package filename collision after normalizing ':': $safe_base"
  fi
  seen_names[$safe_base]=1
  if [ "$base" != "$safe_base" ]; then
    say "normalized package filename for GitHub assets: $base -> $safe_base"
  fi
  names+=("$safe_base")
  src=$(realpath -- "$pkg")
  dst=$(realpath -m -- "$dest/$safe_base")
  if [ "$src" != "$dst" ]; then
    cp -p -- "$pkg" "$dest/$safe_base"
  fi
  if [ -f "$pkg.sig" ]; then
    cp -p -- "$pkg.sig" "$dest/$safe_base.sig"
  fi
  if [ "$base" != "$safe_base" ] && [ "$pkgdir_real" = "$dest_real" ]; then
    rm -f -- "$pkg" "$pkg.sig"
  fi
done

gpg_sign_args=()
verify_sig() { # <sig> <file>
  local status key_upper
  key_upper=$(printf '%s' "$SIGN_KEY" | tr '[:lower:]' '[:upper:]')
  status=$("$REAL_GPG" --batch --status-fd 1 --verify "$1" "$2" 2>/dev/null) || return 1
  awk -v key="$key_upper" '
    $1 == "[GNUPG:]" && $2 == "VALIDSIG" {
      if (index(toupper($3), key) > 0) found = 1
      if (NF >= 12 && index(toupper($12), key) > 0) found = 1
      if (found) exit 0
    }
    END { exit !found }
  ' <<< "$status"
}

if [ -n "$SIGN_KEY" ]; then
  if [ -n "$GPG_PASSPHRASE_FILE" ]; then
    gpg_sign_args=(--pinentry-mode loopback --passphrase-file "$GPG_PASSPHRASE_FILE")
  fi
  say "signing packages with key $SIGN_KEY"
  for base in "${names[@]}"; do
    if [ -f "$dest/$base.sig" ]; then
      if ! verify_sig "$dest/$base.sig" "$dest/$base"; then
        die "existing package signature failed verification: $base.sig"
      fi
      say "verified existing package signature: $base.sig"
    else
      "$REAL_GPG" --batch --yes --detach-sign --local-user "$SIGN_KEY" \
        "${gpg_sign_args[@]}" --output "$dest/$base.sig" "$dest/$base" \
        || die "failed to sign package: $base"
      say "signed package: $base.sig"
    fi
  done
fi

repo_add=(repo-add)
if [ -n "$SIGN_KEY" ]; then
  say "signing databases with key $SIGN_KEY"
  repo_add+=(-s -k "$SIGN_KEY")
else
  warn "no --sign-key given: $REPO.db.tar.gz and $REPO.files.tar.gz will be unsigned; clients need a relaxed SigLevel (docs/pacman-repo.md)"
fi
( cd "$dest" && "${repo_add[@]}" "$REPO.db.tar.gz" "${names[@]}" ) || die "repo-add failed"

[ -f "$dest/$REPO.db.tar.gz" ] || die "repo-add did not create $REPO.db.tar.gz"
[ -f "$dest/$REPO.files.tar.gz" ] || die "repo-add did not create $REPO.files.tar.gz"

links=("$REPO.db:$REPO.db.tar.gz" "$REPO.files:$REPO.files.tar.gz")
if [ -n "$SIGN_KEY" ]; then
  links+=("$REPO.db.sig:$REPO.db.tar.gz.sig" "$REPO.files.sig:$REPO.files.tar.gz.sig")
fi
for pair in "${links[@]}"; do
  link=${pair%%:*}
  target=${pair#*:}
  [ -f "$dest/$target" ] || die "missing repository database file: $target"
  ln -sfn "$target" "$dest/$link"
done

if [ -n "$SIGN_KEY" ]; then
  for base in "${names[@]}"; do
    [ -f "$dest/$base.sig" ] || die "missing package signature: $base.sig"
    verify_sig "$dest/$base.sig" "$dest/$base" \
      || die "signature verification failed for $base.sig"
  done
  for db in "$REPO.db.tar.gz" "$REPO.files.tar.gz"; do
    [ -f "$dest/$db.sig" ] || die "missing database signature: $db.sig"
    verify_sig "$dest/$db.sig" "$dest/$db" \
      || die "database signature verification failed for $db.sig"
  done
  say "verified every package and database signature"
fi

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
    if [ -n "$SIGN_KEY" ]; then
      sig_sum=$(sha256sum -- "$dest/$base.sig" | awk '{print $1}')
      printf 'package_sig=%s %s.sig\n' "$sig_sum" "$base"
    fi
  done
} > "$info_tmp"
chmod 0644 "$info_tmp"
mv -f -- "$info_tmp" "$dest/REPO-INFO"

say "repository written to $dest"
for base in "$REPO.db" "$REPO.db.tar.gz" "$REPO.files" "$REPO.files.tar.gz" \
            "REPO-INFO" "${names[@]}"; do
  say "  $base"
done
if [ -n "$SIGN_KEY" ]; then
  for base in "$REPO.db.sig" "$REPO.db.tar.gz.sig" \
              "$REPO.files.sig" "$REPO.files.tar.gz.sig"; do
    say "  $base"
  done
  for base in "${names[@]}"; do
    say "  $base.sig"
  done
fi

repo_server=${ELISH_PKG_REPO_SERVER:-}
base_url=${ELISH_PKG_REPO_URL:-}
if [ -n "$repo_server" ]; then
  base_url=${repo_server%/}
  url_note=1
elif [ -n "$base_url" ]; then
  base_url="${base_url%/}/aarch64"
  url_note=1
else
  base_url=https://example.invalid/elish-pacman/aarch64
  url_note=0
fi
say ''
if [ "$url_note" -eq 0 ]; then
  say "# replace the placeholder base URL with the https host that serves $OUT/"
fi
say '# pacman.conf'
say "[$REPO]"
say 'SigLevel = Required DatabaseOptional'
say "Server = $base_url"
if [ -z "$SIGN_KEY" ]; then
  say '# unsigned database: for local-only testing relax to "SigLevel = Optional TrustAll"'
fi
