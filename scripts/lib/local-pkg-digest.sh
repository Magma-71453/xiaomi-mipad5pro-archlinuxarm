#!/usr/bin/env bash
# Shared formula for "was this local package built from the sources in the tree?".
# Sourced by scripts/build-local-pkgs.sh (writes the digest) and
# scripts/check-local-pkgs-cache.sh (compares it). One formula, two callers: a
# second implementation would let a cache look fresh while the sources changed.
#
# The digest covers every file in the package directory except .opt-in (PKGBUILD,
# patches and local payload files), in filename order, plus the shared makepkg
# profile. A pkgver/pkgrel bump or a payload edit invalidates the cache too.

local_pkg_source_digest() { # $1=packages/local/<name>  -> prints the sha256
    local dir=$1 f base cfg="$1/../../../configs/makepkg/90-elish.conf"
    {
        while IFS= read -r -d '' f; do
            base=${f##*/}
            [ "$base" = ".opt-in" ] && continue
            printf 'file %s\n' "$base"
            cat "$f"
        done < <(find "$dir" -maxdepth 1 -type f -print0 | LC_ALL=C sort -z)
        if [ -f "$cfg" ]; then
            printf 'makepkg.conf.d 90-elish.conf\n'
            cat "$cfg"
        fi
    } | sha256sum | cut -d' ' -f1
}

# The package file for <name> in a cache directory. Callers must not build their
# own glob: the check verifies one file and the rootfs installs one file, and two
# globs disagree on sidecars (<pkg>.sig, <pkg>.sha256 sort last) and on sibling
# packages that only share the name prefix (libssc vs libssc-extra).
local_pkg_file() { # $1=cache dir  $2=name -> prints every matching package file
    local dir=$1 name=$2 f base
    for f in "$dir/$name"-[0-9]*.pkg.tar.zst "$dir/$name"-[0-9]*.pkg.tar.xz "$dir/$name"-[0-9]*.pkg.tar.gz; do
        [ -f "$f" ] || continue
        base=${f##*/}
        case $base in *-debug-*) continue ;; esac
        # Exactly pkgname-pkgver-pkgrel-arch.pkg.tar.<ext>; anything else (a
        # sidecar, a sibling package) has different fields and is dropped.
        [[ $base =~ ^$name-[^-]+-[^-]+-[^-]+[.]pkg[.]tar[.](zst|xz|gz)$ ]] || continue
        printf '%s\n' "$f"
    done
}

# Read the provenance record that build-local-pkgs.sh writes next to the cache:
#   source <sha256 of PKGBUILD + patches>
#   file   <package basename>
#   package <sha256 of the package file>
# The check and the rootfs install must act on the same file, so both read the
# record through here instead of parsing it themselves (they took the last and
# the first "file" line respectively). Returns 1 when the record is unusable:
# missing, a repeated key (which line would be true?), an unknown key, or a "file"
# line that is not a package of this name — a path, a sidecar, a foreign build.
local_pkg_record() { # $1=cache dir  $2=name -> prints "source file package"
    local dir=$1 name=$2 rec=$1/.source-$2 key value src="" file="" pkg="" seen=" "
    [ -f "$rec" ] || return 1
    while read -r key value; do
        case $key in
            source|file|package)
                case $seen in *" $key "*) return 1 ;; esac
                seen="$seen$key "
                case $key in
                    source)  src=$value ;;
                    file)    file=$value ;;
                    package) pkg=$value ;;
                esac
                ;;
            '') continue ;;
            *) return 1 ;;
        esac
    done <"$rec"
    [ -n "$src" ] && [ -n "$file" ] && [ -n "$pkg" ] || return 1
    case $file in */*|.*) return 1 ;; esac
    [[ $file =~ ^$name-[^-]+-[^-]+-[^-]+[.]pkg[.]tar[.](zst|xz|gz)$ ]] || return 1
    printf '%s %s %s\n' "$src" "$file" "$pkg"
}

# Print every pkgname produced by packages/local/<dir>/PKGBUILD (one per line).
# Handles both single packages (pkgname=foo) and split packages
# (pkgname=('libcamera' 'libcamera-ipa')). Falls back to the directory basename.
local_pkg_names() { # $1=packages/local/<name> -> prints pkgnames
    local dir=$1 pb=$1/PKGBUILD out
    if [ -f "$pb" ]; then
        out=$(bash -c 'pkgname=(); source "$1" >/dev/null 2>&1 || exit 1; printf "%s\n" "${pkgname[@]}"' _ "$pb" 2>/dev/null || true)
        if [ -n "$out" ]; then
            printf '%s\n' "$out"
            return 0
        fi
    fi
    basename "$dir"
}

# Patch files that the PKGBUILD does not really apply. A file listed in source=()
# but never passed to patch(1) builds a package that silently lacks the fix, which
# looks exactly like a successful build. A PKGBUILD that loops over patches/*.patch
# counts as applying all of them.
local_pkg_unapplied_patches() { # $1=packages/local/<name> -> prints basenames
    local dir=$1 p name refs
    grep -q 'patches/\*\.patch' "$dir/PKGBUILD" && return 0
    for p in "$dir"/*.patch; do
        [ -f "$p" ] || continue
        name=$(basename "$p")
        refs=$(grep -cF -- "$name" "$dir/PKGBUILD" || true)
        # source=(...) plus the patch command: fewer than two mentions means the
        # file is shipped but not applied.
        [ "${refs:-0}" -ge 2 ] || printf '%s\n' "$name"
    done
}
