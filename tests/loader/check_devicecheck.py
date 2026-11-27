#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- verify DeviceCheck persistence and attestation.

"""Verify the DeviceCheck framework end to end.

The probe itself asserts supported=YES, a 32-byte stable token, real P-256
attestation/assertion signatures that verify through an independently
imported Security-framework public key, and both error contracts. This
checker exercises concurrent first use and reuse of a stored token. An
independent state directory must mint a different token.

Usage: check_devicecheck.py MINE RUNTIME PROBE
"""
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def run(mine, runtime, probe, state):
    environment = dict(os.environ, MINE_RUNTIME=str(runtime), XDG_STATE_HOME=str(state))
    return subprocess.run([str(mine), "run", str(probe)], capture_output=True,
                           text=True, timeout=60, env=environment)


def token_of(output):
    for line in output.splitlines():
        if line.startswith("TOKEN="):
            return line[len("TOKEN="):].strip()
    return None


def verified_token(result):
    if result.returncode or "DEVICECHECK_OK" not in result.stdout:
        sys.stderr.write(result.stderr)
        raise RuntimeError(f"devicecheck probe failed: rc={result.returncode}")
    token = token_of(result.stdout)
    if not token or len(token) != 64:
        raise RuntimeError("probe printed no 32-byte token")
    return token


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    mine, runtime, probe = (Path(p).resolve() for p in sys.argv[1:4])
    with tempfile.TemporaryDirectory(prefix="mine-devicecheck-") as base:
        durable = Path(base) / "state"
        with ThreadPoolExecutor(max_workers=6) as pool:
            first = [pool.submit(run, mine, runtime, probe, durable) for _ in range(6)]
            tokens = {verified_token(result.result()) for result in first}
        if len(tokens) != 1:
            raise RuntimeError("concurrent first use returned different device tokens")
        token = tokens.pop()
        if verified_token(run(mine, runtime, probe, durable)) != token:
            raise RuntimeError("the durable token changed between processes")
        if verified_token(run(mine, runtime, probe, Path(base) / "other-state")) == token:
            raise RuntimeError("a fresh install minted the same device token")
        print(json.dumps({"devicecheck_supported": True,
                          "token_bytes": 32,
                          "token_consistent_on_concurrent_first_use": True,
                          "token_durable_across_processes": True,
                          "token_unique_per_install": True,
                          "attestation_assertion_ecdsa_verified": True,
                          "error_contracts": True}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
