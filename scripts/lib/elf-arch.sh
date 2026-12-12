#!/usr/bin/env bash
# ELF e_machine reader for the kernel-headers gates. Source, do not execute.
# The exported Kbuild helpers (fixdep, modpost, genksyms) execute on the device,
# so a build-host copy is invisible until the first out-of-tree module build.
# od instead of readelf/file keeps binutils out of the build dependency list.
elf_arch() { # $1=file -> aarch64 | x86-64 | unknown
    local lo hi
    [ "$(head -c4 -- "$1" 2>/dev/null)" = $'\177ELF' ] || { printf 'unknown\n'; return 0; }
    # e_machine is a little-endian u16 at offset 18; every supported host is LE.
    read -r lo hi <<<"$(od -An -tu1 -j18 -N2 -- "$1" 2>/dev/null)"
    case "$lo:$hi" in
        183:0) printf 'aarch64\n' ;;   # EM_AARCH64
        62:0)  printf 'x86-64\n' ;;    # EM_X86_64
        *)     printf 'unknown\n' ;;
    esac
}
