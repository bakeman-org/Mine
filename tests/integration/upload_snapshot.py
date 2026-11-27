#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Validate detachable upload snapshots through the public Foundation API."""
import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import select
import stat
import subprocess
import tempfile
import zipfile

from file_coordination import expect, guest, run


@contextmanager
def upload(command, source, target, mode, *more, temporary=None):
    env = os.environ.copy()
    if temporary is not None:
        env["TMPDIR"] = str(temporary)
    with subprocess.Popen([*command, "--upload", source, target, mode, *more],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          env=env, bufsize=0) as reader:
        try:
            if not select.select([reader.stdout], [], [], 10)[0]:
                raise AssertionError(f"Upload did not enter its accessor: {source}")
            line = reader.stdout.readline().strip()
            assert line.startswith(b"snapshot "), (line, reader.poll(), reader.stderr.read() if reader.poll() is not None else b"")
            snapshot = Path(os.fsdecode(line[len(b"snapshot "):]))
            assert snapshot.is_file() and snapshot != source
            yield snapshot
            reader.stdin.write(b"c")
            expect(reader, "upload complete")
            assert reader.wait(timeout=5) == 0, reader.stderr.read()
            assert not snapshot.exists() and not snapshot.parent.exists()
        finally:
            if reader.poll() is None:
                reader.kill()
                reader.wait(timeout=4)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("mine", "runtime", "probe"):
        parser.add_argument("--" + flag, required=True, type=Path)
    parser.add_argument("--arch", choices=("x86_64", "arm64"))
    args = parser.parse_args()
    command = [str(args.mine.resolve()), "run"]
    if args.arch:
        command += ["--arch", args.arch]
    command += ["--runtime", str(args.runtime.resolve()), str(args.probe.resolve())]

    with tempfile.TemporaryDirectory(prefix="mine-upload-suite-") as tmp:
        root = Path(tmp)
        source, target, other = root / "source.bin", root / "output.bin", root / "other.bin"
        for mode in ("sync", "async", "pair", "relocate", "resolve"):
            target.unlink(missing_ok=True)
            source.write_bytes(b"initial content\0")
            read = source
            if mode == "resolve":
                read = root / "link"
                read.symlink_to(source.name)
            extra = [other] if mode == "pair" else []
            with upload(command, read, target, mode, *extra) as snapshot:
                # This separate guest must finish while the accessor is waiting.
                run(command, "--remote", source, "write")
                assert source.read_bytes() == b"client wrote"
                assert snapshot.read_bytes() == b"initial content\0"
            assert target.read_bytes() == b"initial content\0"
        assert other.read_bytes() == b"paired write"

        with guest(command, "--hold", source, "write", "30000") as writer:
            if not select.select([writer.stdout], [], [], 8)[0]:
                raise AssertionError("The test writer did not acquire the source")
            assert writer.stdout.readline().startswith(b"begin ")
            with guest(command, "--upload", source, target, "cancel") as cancelled:
                expect(cancelled, "upload pending")
                cancelled.stdin.write(b"c")
                expect(cancelled, "cancel requested", "upload cancelled")
                assert cancelled.wait(timeout=4) == 0
            writer.kill()
            writer.wait(timeout=4)

        sparse, sparse_saved = root / "sparse.bin", root / "sparse-saved.bin"
        with sparse.open("wb") as stream:
            stream.seek(32 * 1024 * 1024)
            stream.write(b"extent")
            stream.truncate(64 * 1024 * 1024)
        with upload(command, sparse, sparse_saved, "relocate") as snapshot:
            assert snapshot.stat().st_size == 64 * 1024 * 1024
            assert snapshot.stat().st_blocks * 512 < 1024 * 1024
            print(f"sparse snapshot logical={snapshot.stat().st_size} allocated={snapshot.stat().st_blocks * 512}")
        with sparse_saved.open("rb") as stream:
            stream.seek(32 * 1024 * 1024 - 2)
            assert stream.read(8) == b"\0\0extent"

        package = root / "package"
        package.mkdir()
        (package / "Empty").mkdir()
        existing = package / "子目录"
        existing.mkdir()
        item = existing / "résumé.txt"
        item.write_bytes(b"before")
        (package / "alias").symlink_to("子目录/résumé.txt")
        zipped = root / "out.zip"
        with upload(command, package, zipped, "sync", temporary=package) as snapshot:
            assert snapshot.suffix == ".zip"
            run(command, "--remote", item, "write")
        with zipfile.ZipFile(zipped) as archive:
            assert archive.testzip() is None
            assert set(archive.namelist()) == {"Empty/", "子目录/", "子目录/résumé.txt", "alias"}
            assert archive.read("子目录/résumé.txt") == b"before"
            assert stat.S_ISLNK(archive.getinfo("alias").external_attr >> 16)
            assert archive.read("alias") == "子目录/résumé.txt".encode()
        assert item.read_bytes() == b"client wrote"

        os.mkfifo(package / "pipe")
        refused = run(command, "--upload", package, root / "refused.zip", "error")
        assert "snapshot rejected" in refused
        assert not (root / "refused.zip").exists()

        with guest(command, "--present", source, "normal") as presenter:
            expect(presenter, "registered")
            destination = root / "presented.bin"
            with upload(command, source, destination, "sync") as snapshot:
                expect(presenter, "save", "reader", "reacquired")
                assert snapshot.read_bytes() == b"presenter saved"
            assert destination.read_bytes() == b"presenter saved"
            presenter.stdin.close()
            assert presenter.wait(timeout=4) == 0
    print("upload snapshots passed with concurrent writers, ZIP integrity, sparse files, FD lifetime, cleanup and remote presentation")


if __name__ == "__main__":
    main()
