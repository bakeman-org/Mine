#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check DNS-SD callback reentrancy and cleanup against an existing Avahi daemon.

Exit 0 means all three guest cases passed; 1 means a test failed; 2 means
invalid input; 3 means the publisher/host daemon was unavailable. This runner
never starts or stops the host daemon and only withdraws its own random service.
"""
import argparse
import json
import os
from pathlib import Path
import queue
import shutil
import signal
import subprocess
import threading
import time
import uuid


def run_probe(command, env):
    started = time.monotonic()
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               text=True, encoding="utf-8", errors="replace", env=env,
                               start_new_session=True)
    timed_out = False
    try:
        try:
            stdout, stderr = process.communicate(timeout=8)
        except subprocess.TimeoutExpired:
            timed_out = True
            # The group was created by this runner; it includes Mine's guest child.
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            stdout, stderr = process.communicate()
    finally:
        if process.poll() is None:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait()
    return {"command": command, "exit": process.returncode, "timed_out": timed_out,
            "seconds": time.monotonic() - started, "stdout": stdout, "stderr": stderr}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mine", required=True, type=Path, help="Mine executable")
    parser.add_argument("--runtime", required=True, type=Path, help="guest runtime directory")
    parser.add_argument("--probe", required=True, type=Path, help="compiled netservice_callbacks guest")
    parser.add_argument("--output", type=Path, help="write complete JSON evidence here")
    args = parser.parse_args()
    env = dict(os.environ, LC_ALL="C")
    result = {"status": "failed", "exit_code": 1, "cases": [], "publisher": {}}
    publisher = None
    reader = None
    publisher_lines = []
    try:
        mine, runtime, probe = (p.resolve() for p in (args.mine, args.runtime, args.probe))
        if not mine.is_file() or not os.access(mine, os.X_OK):
            raise ValueError("--mine must name an executable file")
        if not runtime.is_dir():
            raise ValueError("--runtime must name a directory")
        if not probe.is_file():
            raise ValueError("--probe must name a compiled guest file")
        result["inputs"] = {"mine": str(mine), "runtime": str(runtime), "probe": str(probe)}
        binary = shutil.which("avahi-publish-service")
        if not binary:
            result.update(status="unavailable", exit_code=3,
                          reason="avahi-publish-service is not available in PATH")
        else:
            name = "MineCallbacks-" + uuid.uuid4().hex
            service_type = "_minecbfix._tcp."
            command = [binary, name, service_type[:-1], "18999", "token=" + uuid.uuid4().hex]
            result["publisher"] = {"command": command, "name": name, "type": service_type,
                                   "ready": False, "locale": "C"}
            publisher = subprocess.Popen(command, stdout=subprocess.PIPE,
                                         stderr=subprocess.STDOUT, text=True, encoding="utf-8",
                                         errors="replace", bufsize=1, env=env)
            result["publisher"]["pid"] = publisher.pid
            lines = queue.Queue()

            def read_publisher():
                for line in publisher.stdout:
                    publisher_lines.append(line)
                    lines.put(line)

            reader = threading.Thread(target=read_publisher, daemon=True)
            reader.start()
            deadline = time.monotonic() + 8
            established = "Established under name '" + name + "'"
            while time.monotonic() < deadline:
                if publisher.poll() is not None:
                    break
                try:
                    line = lines.get(timeout=min(.1, max(0, deadline - time.monotonic())))
                except queue.Empty:
                    continue
                if established in line and publisher.poll() is None:
                    result["publisher"]["ready"] = True
                    break
            if not result["publisher"]["ready"]:
                result.update(status="unavailable", exit_code=3,
                              reason="owned Avahi publisher did not establish the requested service")
            else:
                passed = True
                base = [str(mine), "run", "--runtime", str(runtime), str(probe)]
                cases = [("restart", "error_stop_restart_actual_avahi_find", [service_type, name]),
                         ("operation-throw", "operation-throw", []),
                         ("notice-throw", "notice-throw", [])]
                for mode, expected_case, extra in cases:
                    if publisher.poll() is not None:
                        passed = False
                        result["reason"] = "owned publisher exited before guest checks completed"
                        break
                    record = run_probe(base + [mode] + extra, env)
                    record["case"] = mode
                    events = []
                    for line in record["stdout"].split("\n"):
                        try:
                            event = json.loads(line)
                        except ValueError:
                            continue
                        if isinstance(event, dict):
                            events.append(event)
                    record["events"] = events
                    record["pass"] = (record["exit"] == 0 and not record["timed_out"]
                                      and any(e.get("case") == expected_case and e.get("pass") == 1
                                              for e in events))
                    passed = passed and record["pass"]
                    result["cases"].append(record)
                if publisher.poll() is not None:
                    passed = False
                    result["reason"] = "owned publisher exited before test cleanup"
                if passed and len(result["cases"]) == 3:
                    result.update(status="passed", exit_code=0)
    except ValueError as error:
        result.update(status="invalid_input", exit_code=2, reason=str(error))
    except OSError as error:
        result.update(status="failed", exit_code=1, reason=str(error))
    except KeyboardInterrupt:
        result.update(status="interrupted", exit_code=130)
    finally:
        if publisher is not None:
            if publisher.poll() is None:
                publisher.terminate()
            try:
                publisher.wait(timeout=3)
            except subprocess.TimeoutExpired:
                publisher.kill()
                publisher.wait()
            if reader is not None:
                reader.join(timeout=1)
            publisher.stdout.close()
            result["publisher"].update(exit=publisher.returncode, output="".join(publisher_lines))
    evidence = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(evidence)
    print(evidence, end="")
    return result["exit_code"]


if __name__ == "__main__":
    raise SystemExit(main())
