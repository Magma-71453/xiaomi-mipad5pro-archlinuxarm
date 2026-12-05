#!/usr/bin/env python3
"""Offline dependency resolver for drzee repositories (core/extra/forge).

Reads <repo>.db.tar.gz (desc + depends members), resolves the dependency closure
of the requested packages and prints one TSV row per package to add:
    repo TAB filename TAB name TAB version TAB csize TAB sha256
Argument 2 is the base's pacman local directory (including exact SONAME provides),
a legacy installed-package list, or '-' for an empty base.
"""
from pathlib import Path
import sys, os, tarfile, re

REPO_PRIO = {"core": 0, "extra": 1, "forge": 2, "alarm": 3}
# Virtual dependency names must never drag in a foreign GPU-vendor package.
PREFER = {"opengl-driver": "mesa", "libva-driver": "mesa", "libgl": "libglvnd",
          "libegl": "libglvnd", "libgles": "libglvnd"}
DENY = {"nvidia-utils", "nvidia-open-dkms", "nvidia-settings", "mesa-amber",
        "vulkan-asahi", "vulkan-broadcom", "vulkan-dzn", "vulkan-gfxstream",
        "vulkan-intel", "vulkan-nouveau", "vulkan-radeon", "vulkan-swrast",
        "vulkan-virtio", "vulkan-huawei", "vulkan-panfrost", "vulkan-powervr"}


def parse_fields(text):
    rec, cur = {}, None
    for line in text.splitlines():
        if len(line) > 2 and line.startswith("%") and line.endswith("%"):
            cur = line.strip("%")
            rec[cur] = []
        elif line.strip() == "":
            cur = None
        elif cur is not None:
            rec[cur].append(line.strip())
    return rec


def load_db(dbdir):
    pkgs = {}
    for repo in REPO_PRIO:
        path = os.path.join(dbdir, repo + ".db.tar.gz")
        if not os.path.exists(path):
            continue
        entries = {}
        with tarfile.open(path, "r:gz") as tf:
            for m in tf.getmembers():
                if not (m.name.endswith("/desc") or m.name.endswith("/depends")):
                    continue
                base = m.name.rpartition("/")[0]
                try:
                    txt = tf.extractfile(m).read().decode("utf-8", "replace")
                except Exception:
                    continue
                entries.setdefault(base, {}).update(parse_fields(txt))
        for base, rec in entries.items():
            name = rec.get("NAME", [None])[0]
            if not name:
                continue
            rec["_repo"] = repo
            rec["_dir"] = base
            pkgs.setdefault(name.lower(), []).append(rec)
    return pkgs


def segs(v):
    return re.findall(r"[0-9]+|[A-Za-z]+", v)


def cmp_segs(sa, sb):
    for i in range(max(len(sa), len(sb))):
        x = sa[i] if i < len(sa) else "0"
        y = sb[i] if i < len(sb) else "0"
        if x.isdigit() and y.isdigit():
            if int(x) != int(y):
                return -1 if int(x) < int(y) else 1
        elif x != y:
            return -1 if x < y else 1
    return 0


def vercmp(a, b):
    def split(v):
        epoch = 0
        if ":" in v:
            e, v = v.split(":", 1)
            epoch = int(e)
        rel = None
        if "-" in v:
            v, rel = v.rsplit("-", 1)
        return epoch, segs(v), rel

    ea, sa, ra = split(a)
    eb, sb, rb = split(b)
    if ea != eb:
        return -1 if ea < eb else 1
    c = cmp_segs(sa, sb)
    if c:
        return c
    if ra and rb:
        return cmp_segs(segs(ra), segs(rb))
    return 0


def check_constraint(ver, depstr):
    m = re.match(r"^([^<>=]+?)(>=|<=|=|>|<)(.+)$", depstr)
    if not m:
        return True
    c = vercmp(ver, m.group(3))
    return {"=": c == 0, ">=": c >= 0, "<=": c <= 0, ">": c > 0, "<": c < 0}[m.group(2)]


def dep_base(dep):
    m = re.match(r"^([^<>=]+?)(>=|<=|=|>|<).*$", dep)
    return m.group(1) if m else dep


def build_provides_index(pkgs):
    idx = {}
    for name, recs in pkgs.items():
        for rec in recs:
            for p in rec.get("PROVIDES", []):
                idx.setdefault(re.split(r"[=<>]", p)[0].lower(), []).append(rec)
    return idx


def pick(recs, base=None):
    recs = [r for r in recs if r["NAME"][0] not in DENY]
    if not recs:
        return None
    want = PREFER.get(base)
    if want:
        for r in recs:
            if r["NAME"][0] == want:
                return r
    return sorted(recs, key=lambda r: (REPO_PRIO.get(r["_repo"], 9), r["NAME"][0]))[0]


def main():
    dbdir, installed_file, requested = sys.argv[1], sys.argv[2], sys.argv[3:]
    pkgs = load_db(dbdir)
    prov = build_provides_index(pkgs)
    groups = {}
    for name, recs in pkgs.items():
        rec = pick(recs)
        if rec:
            for group in rec.get("GROUPS", []):
                groups.setdefault(group.lower(), set()).add(name)
    installed, base_provides = {}, {}
    local_db = Path(installed_file)
    has_metadata = local_db.is_dir()
    if has_metadata:
        for desc in local_db.glob("*/desc"):
            rec = parse_fields(desc.read_text())
            name = rec["NAME"][0].lower()
            installed[name] = rec["VERSION"][0]
            for capability in rec.get("PROVIDES", []):
                base_provides.setdefault(capability, set()).add(name)
    elif installed_file != "-":
        for line in open(installed_file):
            line = line.strip()
            if line:
                n, _, v = line.partition(" ")
                installed[n.lower()] = v

    chosen, warnings, seen = {}, [], set()
    queue = [name for req in requested
             for name in (sorted(groups[req.lower()])
                          if req.lower() in groups and req.lower() not in pkgs else [req])]
    while queue:
        dep = queue.pop(0)
        if dep in seen:
            continue
        seen.add(dep)
        base = dep_base(dep).lower()
        if base.startswith("cmd:"):
            base = base[4:]
        if base in chosen:
            if not check_constraint(chosen[base]["VERSION"][0], dep):
                sys.exit("selected package does not satisfy " + dep)
            continue
        if base in installed and check_constraint(installed[base], dep):
            continue
        rec = None
        soname = ".so=" in dep
        if soname:
            if base_provides.get(dep, set()) - chosen.keys():
                continue
            rec = pick([r for r in prov.get(base, []) if dep in r["PROVIDES"]], base)
            if rec is None:
                sys.exit("no package provides required ABI: " + dep)
        elif base in pkgs:
            rec = pick([r for r in pkgs[base] if check_constraint(r["VERSION"][0], dep)], base)
            if rec is None and re.search(r"[<>=]", dep):
                sys.exit("no package satisfies " + dep)
        elif base in prov:
            rec = pick([r for r in prov[base]
                        if any(dep_base(p).lower() == base and
                               (dep == base or ("=" in p and check_constraint(p.split("=", 1)[1], dep)))
                               for p in r["PROVIDES"])], base)
        if rec is None:
            if base in installed:
                sys.exit("no replacement satisfies " + dep)
            warnings.append("UNRESOLVED " + dep)
            continue
        name = rec["NAME"][0]
        if name in chosen or (name in installed and name != base and not soname):
            continue
        chosen[name] = rec
        if name in installed:
            # Recheck requirements previously met by the version being replaced.
            revisit = {d for d in seen if dep_base(d).lower() == name or name in base_provides.get(d, ())}
            seen.difference_update(revisit)
            queue.extend(sorted(revisit))
        for d in rec.get("DEPENDS", []):
            queue.append(d)

    total, rows = 0, []
    for name in sorted(chosen):
        rec = chosen[name]
        cs = (rec.get("CSIZE", ["0"])[0] or "0").strip() or "0"
        total += int(cs)
        rows.append("\t".join([rec["_repo"], rec.get("FILENAME", [""])[0], name,
                               rec.get("VERSION", [""])[0], cs,
                               rec.get("SHA256SUM", [""])[0]]))
    for w in sorted(set(warnings)):
        print(w, file=sys.stderr)
    if warnings:
        sys.exit("could not resolve the complete package set; use package or group names from the configured repositories")
    print("SUMMARY packages=%d csize_bytes=%d" % (len(rows), total), file=sys.stderr)
    sys.stdout.write("\n".join(rows) + ("\n" if rows else ""))


if __name__ == "__main__":
    main()
