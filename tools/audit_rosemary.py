#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Offline reference audit. Emits locations and public interface names, never source.
This is a maintainer tool; the product, build, install and tests do not call it.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess

REVISION = "3e747288d1ef52a0ed301d482bc32fac1d5df83c"
GROUPS = {
    "objc": {
        "message-dispatch": "msg sel nsobject shorthand",
        "object-metadata": "api class object property protocol encoding",
        "ownership-blocks": "arc allocator block imp_block",
        "runtime-plumbing": "address census debug lib",
    },
    "foundation": {
        "strings-values": "string strings attributed_string cf_attributed_string characterset decimal geometry value constant uuid",
        "collections-query": "collections enumeration indexset sort predicate objectify",
        "filesystem-bundle-preferences": "filemanager filehandle bundle paths defaults processinfo task",
        "archive-serialization": "serialization json unarchiver",
        "key-observation-runtime": "kvc kvo notification distributed signature runtime transformer error exception pool thread",
        "time-format-scheduling": "operation block timer locale timezone formatter",
        "network-urls": "url urlcomponents urlsession cookies proxy",
        "other-foundation-plumbing": "appleevent calculate boxed define lib",
    },
    "appkit": {
        "application-events": "application event nsevent responder monitor button cursor keymap textinput input_context script uchr",
        "windows-controllers": "window window_controller window_fullscreen_tests view_controller sheet screen decor displaylink",
        "views-layout": "view layout cassowary visual_format scroll split geometry transform bindings",
        "controls-menus-text": "controls cell menu matrix popup segmented slider tab table table_views text label paragraph status",
        "resource-loading": "nib classes decode catalog metadata icon",
        "drawing-text-images": "cgcontext cgpath cgpaint cgfont graphics quartz raster bezier image color aqua icc hitheme font ctdraw ctline pdf backing",
        "animation-gpu": "animation coreanimation layer view_animation visual_effect opengl",
        "desktop-integration": "about accessibility alert appearance cgevent dialog dock launch launchservices panel pasteboard pasteboard_manager workspace",
        "appkit-plumbing": "props define lib",
    },
}
# A lower bound: only literal selector-to-IMP registrations carrying a type
# encoding. Loops, helper calls, inherited members and C exports need a separate
# trace. A named method or a #[test] declaration is not proof of behaviour.
SELECTOR = re.compile(r'"([A-Za-z_][A-Za-z0-9_:]*)"\s*=>\s*[A-Za-z_][\w:]*\s*,\s*c"[^"]+"\s*;')
C_ENTRY = re.compile(r'\bpub\s+(?:unsafe\s+)?extern\s+"C"\s+fn\s+(\w+)')
TEST = re.compile(r'^\s*#\[test\]', re.M)

def inventory(repo):
    def git(*args):
        return subprocess.check_output(["git", "-C", str(repo), *args])
    tree = git("ls-tree", "-r", REVISION, "--", *["crates/"+c+"/src" for c in GROUPS])
    files = []
    for line in tree.decode().splitlines():
        meta, path = line.split("\t")
        if not path.endswith(".rs"):
            continue
        crate = path.split("/")[1]
        unit = Path(path).stem
        group, = [name for name, members in GROUPS[crate].items() if unit in members.split()]
        blob = meta.split()[2]
        raw = git("cat-file", "blob", blob)
        if hashlib.sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw).hexdigest() != blob:
            raise ValueError("incorrect Git blob: "+path)
        src = raw.decode()
        methods = [[m.group(1), src.count("\n", 0, m.start()) + 1] for m in SELECTOR.finditer(src)]
        entries = [[m.group(1), src.count("\n", 0, m.start()) + 1] for m in C_ENTRY.finditer(src)]
        files.append(dict(path=path, git_blob=blob, area=group,
                          rust_test_attributes=len(TEST.findall(src)), literal_selector_sites=methods,
                          public_extern_c_definitions=entries))
    copies = sum(len(members.split()) for areas in GROUPS.values() for members in areas.values())
    if len(files) != copies:
        raise ValueError("classification does not match the pinned source tree")
    return dict(schema=1, project="microlift/rosemary", revision=REVISION,
                scope="Static inventory of Rust units in crates/{objc,foundation,appkit}/src. Direct literal selector sites and public extern C function definitions are partial indices, not a list of supported APIs. No upstream tests or apps executed.",
                source_used_by_mine_build=False,
                files_by_crate=dict(sorted(Counter(row["path"].split("/")[1] for row in files).items())),
                files=files)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repo", type=Path, help="separate local Git reference checkout containing the revision")
    parser.add_argument("output", type=Path, help="JSON audit output")
    args = parser.parse_args()
    result = inventory(args.repo)
    args.output.write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":"))+"\n")
    print(result["files_by_crate"])
