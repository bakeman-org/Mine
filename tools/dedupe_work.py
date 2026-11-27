#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Replace byte-identical files in work/ install trees with hard links.

Each frozen experiment keeps a full install prefix, so the same locked upstream
sources are copied dozens of times. Evidence manifests record sha256 and size,
never inode or mtime, so identical content can share one inode without changing
any recorded identity.

Only immutable subtrees are considered by default. lib/ is excluded because a
reinstall into an existing prefix truncates files in place, which would also
change every prefix hard-linked to that inode.
"""
import argparse
import collections
import gzip
import hashlib
import json
import os
import sys
import time
from pathlib import Path

DEFAULT_SUBTREES = ("share/mine/upstream", "share/mine/sdk", "share/licenses")


def file_digest(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def prefix_roots(work):
    roots = []
    for directory, names, _ in os.walk(work):
        if os.path.basename(directory) == "prefix":
            roots.append(Path(directory))
            names[:] = []
    return sorted(roots)


def collect(roots, subtrees):
    """Group candidate files by content plus the attributes a hard link shares."""
    groups = collections.defaultdict(list)
    skipped = collections.Counter()
    total = 0
    seen = set()
    for root in roots:
        for subtree in subtrees:
            base = root / subtree
            if not base.is_dir():
                continue
            for directory, names, files in os.walk(base):
                for name in files:
                    path = Path(directory) / name
                    if path.is_symlink():
                        skipped["symlink"] += 1
                        continue
                    try:
                        status = path.lstat()
                    except OSError:
                        skipped["stat_error"] += 1
                        continue
                    # A prefix may symlink share/ or lib/ at another install
                    # tree. Walk resolves that, so the same physical file would
                    # be collected twice and then be "deduplicated" against
                    # itself. Identity is the inode, not the path.
                    identity = (status.st_dev, status.st_ino)
                    if identity in seen:
                        skipped["already_collected"] += 1
                        continue
                    seen.add(identity)
                    total += status.st_size
                    # Mode is shared by a hard link, so a differing mode is a
                    # different result and must stay a separate inode.
                    groups[(status.st_dev, status.st_size, status.st_mode)].append(path)
    return groups, total, skipped


def resolve(groups, dry_run):
    """Hash within (device, size, mode) buckets, then link duplicates."""
    linked = 0
    reclaimed = 0
    journal = []
    failures = collections.Counter()
    skipped = collections.Counter()
    for key in sorted(groups):
        paths = groups[key]
        if len(paths) < 2:
            continue
        device, size, mode = key
        by_digest = collections.defaultdict(list)
        for path in paths:
            try:
                by_digest[file_digest(path)].append(path)
            except OSError:
                failures["read_error"] += 1
        for digest, identical in sorted(by_digest.items()):
            if len(identical) < 2:
                continue
            keeper = identical[0]
            keeper_identity = keeper.lstat()
            keeper_key = (keeper_identity.st_dev, keeper_identity.st_ino)
            for duplicate in identical[1:]:
                try:
                    duplicate_key = duplicate.lstat()
                    already = (duplicate_key.st_dev, duplicate_key.st_ino) == keeper_key
                except OSError:
                    failures["stat_error"] += 1
                    continue
                if already:
                    skipped["already_linked"] += 1
                    continue
                if dry_run:
                    linked += 1
                    reclaimed += size
                    journal.append({"keep": str(keeper), "link": str(duplicate),
                                    "sha256": digest, "size": size})
                    continue
                temporary = duplicate.with_name(duplicate.name + ".dedupe-tmp")
                try:
                    if temporary.exists():
                        temporary.unlink()
                    os.link(keeper, temporary)
                    # rename over a distinct inode is an atomic replace; over
                    # the same inode POSIX leaves both names, which is why the
                    # inode check above gates this path.
                    os.replace(temporary, duplicate)
                except OSError as error:
                    failures[error.errno] += 1
                    try:
                        temporary.unlink()
                    except OSError:
                        pass
                    continue
                linked += 1
                reclaimed += size
                journal.append({"keep": str(keeper), "link": str(duplicate),
                                "sha256": digest, "size": size})
    return linked, reclaimed, journal, failures, skipped


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--work", type=Path, default=Path("work"))
    parser.add_argument("--subtree", action="append", default=None,
                        help=f"prefix-relative subtree; default {', '.join(DEFAULT_SUBTREES)}")
    parser.add_argument("--apply", action="store_true",
                        help="create links; without it nothing is modified")
    parser.add_argument("--journal", type=Path, default=None,
                        help="write every link to this path (gzip when it ends in .gz)")
    parser.add_argument("--no-journal", action="store_true",
                        help="skip the per-link journal; the summary is always printed")
    arguments = parser.parse_args()

    if not arguments.work.is_dir():
        parser.error(f"not a directory: {arguments.work}")
    roots = prefix_roots(arguments.work)
    subtrees = tuple(arguments.subtree or DEFAULT_SUBTREES)
    print(f"{len(roots)} prefixes, subtrees: {', '.join(subtrees)}", flush=True)

    started = time.monotonic()
    groups, total, skipped = collect(roots, subtrees)
    print(f"scanned {total / 2**30:.2f} GB in {len(groups)} size/mode buckets "
          f"({time.monotonic() - started:.0f}s), skipped {dict(skipped)}", flush=True)

    linked, reclaimed, journal, failures, skipped_links = resolve(groups, not arguments.apply)
    verb = "would link" if not arguments.apply else "linked"
    print(f"{verb} {linked} files, reclaiming {reclaimed / 2**30:.2f} GB, "
          f"failures {dict(failures) or 'none'}, "
          f"already linked {skipped_links['already_linked']}", flush=True)

    if journal and not arguments.no_journal:
        destination = arguments.journal or Path(
            f"work/dedupe-journal-{time.strftime('%Y%m%d-%H%M%S')}"
            f"{'.json.gz' if not arguments.journal else ''}")
        payload = {
            "schema": 1,
            "applied": arguments.apply,
            "subtrees": list(subtrees),
            "prefixes": len(roots),
            "linked": linked,
            "reclaimed_bytes": reclaimed,
            "failures": {str(k): v for k, v in failures.items()},
            "links": journal,
        }
        try:
            if destination.suffix == ".gz":
                with gzip.open(destination, "wt") as handle:
                    json.dump(payload, handle, indent=1)
                    handle.write("\n")
            else:
                destination.write_text(json.dumps(payload, indent=1) + "\n")
            print(f"journal: {destination} "
                  f"({destination.stat().st_size / 2**20:.1f} MB)", flush=True)
        except OSError as error:
            print(f"warning: could not write journal: {error}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
