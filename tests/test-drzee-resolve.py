#!/usr/bin/env python3
"""Exercise drzee repo priority, minimal bootstrap, and dependency ABI handling."""
import io
from pathlib import Path
import subprocess
import sys
import tarfile
from tempfile import TemporaryDirectory

resolver = Path(__file__).resolve().parents[1] / 'scripts/lib/alarm-resolve.py'


def record(name, version, abi):
    return f'%NAME%\n{name}\n\n%VERSION%\n{version}\n\n%PROVIDES%\nlibssl.so={abi}-64\n'


with TemporaryDirectory() as tmp:
    root = Path(tmp)
    base = root / 'local' / 'openssl-3.6-1'
    base.mkdir(parents=True)
    (base / 'desc').write_text(record('openssl', '3.6-1', 3))
    with tarfile.open(root / 'core.db.tar.gz', 'w:gz') as db:
        for name, version, abi in [('openssl', '4.1-1', 4), ('openssl-3', '3.5-1', 3)]:
            data = record(name, version, abi).encode()
            info = tarfile.TarInfo(f'{name}-{version}/desc')
            info.size = len(data)
            db.addfile(info, io.BytesIO(data))

    command = [sys.executable, str(resolver), str(root), str(base.parent)]
    for requirements, expected in [(['openssl>=3.0'], set()),
                                   (['openssl>=4.0'], {'openssl'}),
                                   (['libssl.so=3-64'], set()),
                                   (['libssl.so=4-64'], {'openssl'}),
                                   (['libssl.so=3-64', 'libssl.so=4-64'], {'openssl', 'openssl-3'})]:
        rows = subprocess.check_output(command + requirements, text=True).splitlines()
        assert {row.split('\t')[2] for row in rows} == expected, rows
    for requirements in [['libssl.so=9-64'], ['openssl>=5'],
                         ['openssl<4', 'openssl>=4'], ['openssl>=4', 'openssl<4']]:
        failure = subprocess.run(command + requirements, capture_output=True, text=True)
        assert failure.returncode and any(dep in failure.stderr for dep in requirements), failure



def write_db(root, repo, records):
    with tarfile.open(root / f'{repo}.db.tar.gz', 'w:gz') as db:
        for name, fields in records.items():
            record = {'NAME': [name], 'VERSION': ['1-1'], **fields}
            data = '\n\n'.join(f'%{key}%\n' + '\n'.join(values)
                                 for key, values in record.items()).encode()
            info = tarfile.TarInfo(f'{name}-1-1/desc')
            info.size = len(data)
            db.addfile(info, io.BytesIO(data))


with TemporaryDirectory() as tmp:
    root = Path(tmp)
    empty_local = root / 'root.aarch64' / 'var/lib/pacman/local'
    empty_local.mkdir(parents=True)
    core = ['filesystem', 'glibc', 'bash', 'coreutils', 'pacman', 'systemd', 'shadow', 'sudo', 'openssh']
    write_db(root, 'core', {**{p: {} for p in core}, 'base': {'DEPENDS': core}})
    write_db(root, 'extra', {'bash': {}, 'gdm': {'DEPENDS': ['base', 'helper', 'libfoo.so=2-64'],
                                                'GROUPS': ['desktop']},
                            'libfoo': {'PROVIDES': ['libfoo.so=2-64']}})
    write_db(root, 'forge', {'gdm': {}, 'helper': {}})
    write_db(root, 'alarm', {'helper': {}, 'legacy-only': {}})
    command = [sys.executable, str(resolver), str(root), str(empty_local)]
    rows = subprocess.check_output(command + ['desktop', 'legacy-only'], text=True).splitlines()
    rows = {name: repo for repo, _, name, *_ in (row.split('\t') for row in rows)}
    assert rows == ({p: 'core' for p in core + ['base']} |
                    {'gdm': 'extra', 'libfoo': 'extra', 'helper': 'forge', 'legacy-only': 'alarm'}), rows
    failure = subprocess.run(command + ['missing-group'], capture_output=True, text=True)
    assert failure.returncode != 0 and 'package or group names' in failure.stderr, failure

print('drzee resolver: repository priority, empty bootstrap, groups and SONAME checks passed')
