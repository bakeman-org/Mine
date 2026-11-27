#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise the persistent keychain using synthetic credentials and no session bus."""

from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import shutil
import stat
import struct
import subprocess
import sys
import tempfile


def build(clang, linker, runtime, arch, work):
    sdk = Path(__file__).resolve().parents[2] / "sdk/include"
    source = Path(__file__).with_name("guest") / "security_persistence.m"
    resource = subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()
    build_dir = (runtime.parent if arch == "x86_64" else runtime.parent.parent / "arm64-objects")
    obj, image = work / f"{arch}.o", work / arch
    subprocess.run([clang, "-target", f"{arch}-apple-macos11.0", "-nostdinc",
                    "-isystem", sdk, "-isystem", build_dir / "objc-headers",
                    "-isystem", Path(resource) / "include", "-fblocks",
                    "-c", source, "-o", obj], check=True)
    subprocess.run([linker, "-arch", arch, "-platform_version", "macos", "11.0", "15.6",
                    "-no_fixup_chains", "-Z", "-syslibroot", runtime, obj,
                    "-F", runtime / "System/Library/Frameworks",
                    "-framework", "Foundation", "-framework", "Security",
                    "-framework", "CoreFoundation", runtime / "usr/lib/libobjc.A.dylib",
                    runtime / "usr/lib/libSystem.B.dylib", "-o", image], check=True)
    return image


def legacy_record():
    def string(data):
        return struct.pack("<I", len(data)) + data

    data = b"mine-secret-legacy"
    return (struct.pack("<IIII", 0x4D4B4631, 1, 0, 2) + string(b"") + string(b"legacy")
            + string(b"account") + string(b"legacy")
            + string(b"service") + string(b"mine-persistence-probe")
            + struct.pack("<IIQQ", 0x4D4B5031, 0, 0, len(data)) + data)


def run_guest(mine, runtime, image, env, action, account="test", *files):
    result = subprocess.run([mine, "run", "--arch", image.name, "--runtime",
                             runtime, image, action, account, *files], env=env,
                            capture_output=True, text=True, timeout=20)
    if result.returncode:
        raise RuntimeError(f"{image.name} {action} {account}: {result.stderr}")


def check_references(run, x86, arm, work, restart=lambda: None):
    first = work / "first.ref"
    second = work / "second.ref"
    run("ref-add", "first-ref", x86, first)
    run("ref-add", "second-ref", arm, second)
    restart()
    run("ref-check", "first-ref", arm, first)
    run("ref-list", "first-ref", x86, first, second)
    run("ref-rename", "first-ref", arm, first)
    run("ref-check-renamed", "renamed-first-ref", x86, first)
    run("ref-delete", "renamed-first-ref", arm, first)
    run("ref-add", "renamed-first-ref", x86, work / "new.ref")
    if (work / "new.ref").read_bytes() == first.read_bytes():
        raise RuntimeError("reinserted password reused its predecessor's persistent reference")
    run("ref-stale", "renamed-first-ref", arm, first)
    run("ref-check", "renamed-first-ref", arm, work / "new.ref")
    run("ref-delete", "renamed-first-ref", x86, work / "new.ref")
    run("ref-delete", "second-ref", x86, second)

    for image, peer in ((x86, arm), (arm, x86)):
        account = f"internet-{image.name}"
        token = work / f"{account}.ref"
        run("ref-add", account, image, token)
        run("ref-stale", account, peer, token)
        run("ref-rename", account, image, token)
        run("ref-check-renamed", f"renamed-{account}", image, token)
        run("ref-delete", account, image, token)
        run("ref-stale", account, image, token)


def check_legacy_passwords(run, x86, arm, restart=lambda: None):
    run("classic-add", "legacy-api", x86)
    for image in (x86, arm):
        run("classic-add", f"internet-legacy-{image.name}", image)
    restart()
    run("classic-change", "legacy-api", arm)
    run("classic-missing", "legacy-api", x86)
    run("classic-check", "renamed-legacy-api", x86)
    run("classic-delete", "renamed-legacy-api", arm)
    run("classic-missing", "renamed-legacy-api", x86)
    run("classic-empty", "legacy-empty", arm)
    for image, peer in ((x86, arm), (arm, x86)):
        account = f"internet-legacy-{image.name}"
        run("classic-missing", account, peer)
        run("classic-change", account, image)
        run("classic-missing", account, image)
        run("classic-check", f"renamed-{account}", image)
        run("classic-delete", f"renamed-{account}", image)
        run("classic-missing", f"renamed-{account}", image)


def check_data_protection(run, x86, arm, work, protected_store):
    account = "protected-generic"
    x86_ref = work / "protected-x86.ref"
    arm_ref = work / "protected-arm.ref"
    run("add", account, x86)
    run("protected-add", account, x86, x86_ref)
    other = work / "other"
    other.mkdir()
    other_x86 = other / x86.name
    shutil.copy2(x86, other_x86)
    run("protected-missing", account, other_x86, x86_ref)
    run("protected-missing", account, arm, x86_ref)
    run("protected-add", account, arm, arm_ref)
    sealed = protected_store.read_bytes()
    if not sealed.startswith(struct.pack("<I", 0x4D4B4632)) or b"mine-secret-protected" in sealed:
        raise RuntimeError("data protection keychain did not encrypt its records")
    run("protected-read", account, arm, arm_ref)
    run("protected-update", account, x86, x86_ref)
    run("protected-read-updated", f"{account}-updated", x86, x86_ref)
    run("0", account, arm)
    run("protected-delete", f"{account}-updated", x86, x86_ref)
    run("protected-missing", f"{account}-updated", x86, x86_ref)
    run("protected-delete", account, arm, arm_ref)

    internet = "internet-protected"
    run("protected-add", internet, arm, arm_ref)
    run("protected-missing", internet, x86, arm_ref)
    run("protected-read", internet, arm, arm_ref)
    run("protected-delete", internet, arm, arm_ref)


def main():
    mine, runtime, clang, arm_clang, linker = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory(prefix="mine-keychain-test-") as temp:
        work = Path(temp)
        x86 = build(clang, linker, runtime, "x86_64", work)
        arm = build(arm_clang, linker, runtime / "arm64", "arm64", work)
        env = dict(os.environ, HOME=str(work), XDG_STATE_HOME=str(work / "state"),
                   DBUS_SESSION_BUS_ADDRESS=f"unix:path={work}/absent-bus")
        env.pop("MINE_SECRET_FIXTURE", None)
        env.pop("MINE_SECRET_COLLECTION_PATH", None)

        def run(action, account="test", image=x86, *files):
            run_guest(mine, runtime, image, env, action, account, *files)

        legacy_state = env["XDG_STATE_HOME"]
        env["XDG_STATE_HOME"] = str(work / "fresh-state")
        run("add", "fresh", arm)
        run("0", "fresh")
        env["XDG_STATE_HOME"] = legacy_state
        store = Path(legacy_state) / "mine/security/keychain.v1"
        key = store.with_name("keychain.key")
        store.parent.mkdir(mode=0o700, parents=True)
        store.touch(mode=0o600)
        store.write_bytes(legacy_record())
        run("2", "legacy")
        if not store.read_bytes().startswith(struct.pack("<I", 0x4D4B4632)):
            raise RuntimeError("first read did not migrate the legacy format")
        run("2", "legacy", arm)
        legacy_ref = work / "legacy.ref"
        run("ref-capture", "legacy", x86, legacy_ref)
        run("ref-check-legacy", "legacy", arm, legacy_ref)
        env["XDG_STATE_HOME"] = str(work / "fresh-state")
        run("ref-stale", "legacy", arm, legacy_ref)
        env["XDG_STATE_HOME"] = legacy_state
        run("missing")
        run("add")
        run("0", image=arm)
        run("update", image=arm)
        run("1")
        with ThreadPoolExecutor(max_workers=4) as pool:
            list(pool.map(lambda i: run("add", f"concurrent-{i}"), range(8)))
        for i in range(8):
            run("0", f"concurrent-{i}")

        run("add", "changing")
        run("rename", "changing", arm)
        run("missing", "changing")
        run("1", "renamed-changing")
        run("add", "collision")
        run("add", "renamed-collision")
        run("rename-duplicate", "collision", arm)
        run("0", "collision")
        run("0", "renamed-collision")
        run("rename-internet", image=x86)
        run("rename-internet", image=arm)
        check_references(run, x86, arm, work)
        check_legacy_passwords(run, x86, arm)
        protected_store = store.with_name("data-protection-keychain.v1")
        protected_key = key.with_name("data-protection-keychain.key")
        check_data_protection(run, x86, arm, work, protected_store)

        sealed = store.read_bytes()
        if b"mine-secret-" in sealed or b"mine-persistence-probe" in sealed:
            raise RuntimeError("plaintext credentials in persisted keychain")
        for file in (store, key, protected_store, protected_key):
            if stat.S_IMODE(file.stat().st_mode) != 0o600:
                raise RuntimeError(f"incorrect permissions on {file.name}")
        store.write_bytes(sealed[:-1] + bytes([sealed[-1] ^ 1]))
        run("corrupt")
        store.write_bytes(sealed)
        key.rename(key.with_suffix(".saved"))
        run("unavailable")
        if key.exists() or store.read_bytes() != sealed:
            raise RuntimeError("access without the key modified the keychain")
        key.with_suffix(".saved").rename(key)
        run("delete", image=arm)
        run("missing")
    print("Keychain round trip, data protection, references, legacy APIs, rename, concurrency, migration and authentication passed")


if __name__ == "__main__":
    main()
