"""Read package and bootstrap tar archives with the host's zstd command."""

from contextlib import contextmanager
import subprocess
import tarfile


@contextmanager
def open_package_archive(path):
    if not str(path).endswith('.zst'):
        with tarfile.open(path, 'r|*') as archive:
            yield archive
        return

    command = ['zstd', '-dc', '--', path]
    with subprocess.Popen(command, stdout=subprocess.PIPE) as decoder:
        try:
            with tarfile.open(fileobj=decoder.stdout, mode='r|') as archive:
                yield archive
            while decoder.stdout.read(65536):
                pass
        except BaseException:
            decoder.kill()
            raise
        if decoder.wait():
            raise subprocess.CalledProcessError(decoder.returncode, command)
