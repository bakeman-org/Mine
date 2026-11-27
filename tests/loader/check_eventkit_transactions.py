#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise EventKit using independent Mach-O clients and a temporary profile."""

import os
from pathlib import Path
import select
import signal
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-eventkit-") as temporary:
        scratch = Path(temporary)
        x86 = build(x86_clang, linker, runtime, "x86_64", scratch,
                    "eventkit_transactions.m", ("EventKit",))
        arm = build(arm_clang, linker, runtime / "arm64", "arm64", scratch,
                    "eventkit_transactions.m", ("EventKit",))

        def command(image, mode, *args):
            return [mine, "run", "--arch", image.name, "--runtime", runtime, image, mode, *args]

        for index, (writer, reader) in enumerate(((x86, arm), (arm, x86))):
            profile = scratch / f"profile{index}"
            database = profile / "mine" / "eventkit.sqlite"
            database.parent.mkdir(parents=True)
            with sqlite3.connect(database) as connection:
                connection.executescript("""
                    CREATE TABLE events (id TEXT PRIMARY KEY,calendar_id TEXT,title TEXT,
                        location TEXT,notes TEXT,url TEXT,all_day INTEGER,start_ts REAL,end_ts REAL);
                    INSERT INTO events VALUES ('legacy-event','old-removed-calendar','Legacy item',
                        NULL,NULL,NULL,0,1,2);
                """)
            env = dict(os.environ, XDG_STATE_HOME=str(profile))

            def run(image, mode, *args):
                result = subprocess.run(command(image, mode, *args), env=env,
                                        capture_output=True, text=True, timeout=15)
                if result.returncode:
                    raise RuntimeError(f"{image.name} {mode}: exit {result.returncode}\n"
                                       f"{result.stdout}{result.stderr}")

            def while_staged(mode, inspect, *args):
                with subprocess.Popen(command(writer, mode, *args), env=env,
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE, text=True, start_new_session=True) as process:
                    try:
                        if not select.select([process.stdout], [], [], 15)[0]:
                            raise RuntimeError(f"{writer.name} {mode} failed to become ready")
                        ready = process.stdout.readline().split()
                        if len(ready) != 4 or ready[0] != "READY":
                            raise RuntimeError(f"{writer.name} {mode}: {ready}\n{process.stderr.read()}")
                        inspect(*ready[1:])
                        stdout, stderr = process.communicate(input="c\n", timeout=15)
                        if process.returncode:
                            raise RuntimeError(f"{writer.name} {mode}: exit {process.returncode}\n"
                                               f"{stdout}{stderr}")
                        return ready[1:]
                    finally:
                        if process.poll() is None:
                            os.killpg(process.pid, signal.SIGKILL)
                            process.wait(timeout=10)

            run(writer, "legacy")
            record = while_staged("stage", lambda *keys: run(reader, "absent", *keys))
            run(reader, "read", *record)

            def remove_during_commit(calendar_id, event_id, reminder_id):
                run(reader, "read", *record)
                run(reader, "delete", calendar_id)
                run(reader, "absent", calendar_id, event_id, reminder_id)

            rejected = while_staged("conflict", remove_during_commit, record[0])
            run(reader, "absent", *rejected)
            run(writer, "deleted", *record)
            run(writer, "query")
            run(reader, "legacy")
    print("EventKit transaction isolation, rollback, migration, and date queries passed on x86_64 and arm64.")


if __name__ == "__main__":
    main()
