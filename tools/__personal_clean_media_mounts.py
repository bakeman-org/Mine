import os
import subprocess
import sys


def unescape(value):
    out = []
    index = 0
    table = {"040": " ", "011": "\t", "012": "\n", "134": "\\"}
    while index < len(value):
        if value[index] == "\\" and value[index + 1:index + 4] in table:
            out.append(table[value[index + 1:index + 4]])
            index += 4
        else:
            out.append(value[index])
            index += 1
    return "".join(out)


def attached():
    result = []
    with open("/proc/mounts", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            fields = line.split()
            if len(fields) < 2:
                continue
            target = unescape(fields[1])
            if target.startswith("/media/etcix/"):
                result.append((fields[0], target))
    return result


def run(*command):
    return subprocess.run(command, capture_output=True, text=True)


def mounted(target):
    probe = run("/usr/bin/findmnt", "-rno", "SOURCE", "--target", target)
    return probe.returncode == 0 and probe.stdout.strip() != ""


released = 0
blocked = []
for device, target in attached():
    run("/usr/bin/udisksctl", "unmount", "--no-user-interaction", "-b", device)
    if mounted(target):
        run("/usr/bin/umount", target)
    if mounted(target):
        blocked.append(target)
        continue
    if device.startswith("/dev/loop"):
        run("/usr/bin/udisksctl", "loop-delete", "--no-user-interaction", "-b", device)
        run("/usr/sbin/losetup", "-d", device)
    released += 1

print("released", released)
print("blocked", len(blocked))
for target in blocked:
    print("still-mounted", target)
sys.exit(0)
