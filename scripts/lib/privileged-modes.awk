# Filter a LC_ALL=C "bsdtar -tvf" listing down to the entries that carry a
# set-user-ID or set-group-ID bit, and print the chmod specification plus the
# path: "<spec>\t<path>" with spec being u+s, g+s or u+s,g+s.
#
# chown(2) clears those bits even when the owner does not change, so the tree-wide
# "chown -hR 0:0" in build-rootfs.sh removes them from every package binary. The
# build re-applies them from the package archives instead of trusting the tree.
length($1) == 10 && substr($1, 1, 1) ~ /^[-d]$/ {
    u = substr($1, 4, 1)
    g = substr($1, 7, 1)
    if (u != "s" && u != "S" && g != "s" && g != "S") next
    spec = ""
    if (u == "s" || u == "S") spec = "u+s"
    if (g == "s" || g == "S") spec = (spec == "" ? "g+s" : spec ",g+s")
    path = $0
    sub(/^([^ \t]+[ \t]+){8}/, "", path)   # mode uid user group size mon day time
    print spec "\t" path
}
