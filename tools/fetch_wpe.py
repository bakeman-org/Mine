#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Prepare the optional locked WPE runtime prefix; never install system packages."""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import urllib.request

ROOT=Path(__file__).resolve().parents[1]

def sha256(path:Path)->str:
    digest=hashlib.sha256()
    with path.open('rb')as source:
        for block in iter(lambda:source.read(1024*1024),b''):digest.update(block)
    return digest.hexdigest()

def validate_host(prefix:Path)->None:
    environment=dict(os.environ)
    environment['LD_LIBRARY_PATH']=str(prefix/'lib')+(':'+environment['LD_LIBRARY_PATH']if environment.get('LD_LIBRARY_PATH')else'')
    result=subprocess.run(['ldd','-r',str(prefix/'lib/libWPEWebKit-2.0.so.1')],env=environment,capture_output=True,text=True,timeout=30)
    missing=[line.strip()for line in(result.stdout+'\n'+result.stderr).splitlines()if'not found'in line or'undefined symbol'in line]
    if result.returncode or missing:
        raise RuntimeError('The locked Arch Linux WPE binary does not match this host; use a system WPE >=2.54 or a compatible MINE_WPE_PREFIX. '+('; '.join(missing[:8])))

def main()->int:
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cache',type=Path,default=ROOT/'.cache/host-wpe')
    parser.add_argument('--archive',type=Path,help='Use an already downloaded archive with the locked SHA256')
    args=parser.parse_args()
    lock=json.loads((ROOT/'tools/dependencies/wpewebkit.json').read_text())
    if platform.system()!='Linux'or platform.machine()not in('x86_64','amd64'):
        parser.error('The locked binary prefix is for x86_64 Linux; use a system WPE installation on other hosts.')
    cache=args.cache.resolve();cache.mkdir(parents=True,exist_ok=True)
    destination=cache/(lock['package']+'-'+lock['version']+'-x86_64')
    marker=destination/'MINE-WPE-DEPENDENCY.json'
    if marker.exists()and json.loads(marker.read_text()).get('sha256')==lock['sha256']:
        validate_host(destination/lock['prefix'])
        print(destination/lock['prefix']);return 0
    archive=args.archive.resolve()if args.archive else cache/lock['archive']
    if not archive.exists():
        failure=None
        for url in lock['urls']:
            temporary=cache/(lock['archive']+'.part')
            try:
                with urllib.request.urlopen(url,timeout=45)as source,temporary.open('wb')as output:
                    shutil.copyfileobj(source,output)
                if temporary.stat().st_size!=lock['bytes']or sha256(temporary)!=lock['sha256']:
                    raise ValueError('WPE archive does not match the locked size and SHA256')
                temporary.replace(archive);break
            except Exception as error:
                temporary.unlink(missing_ok=True);failure=error
        else:raise RuntimeError('Could not fetch the locked WPE dependency')from failure
    if archive.stat().st_size!=lock['bytes']or sha256(archive)!=lock['sha256']:
        raise ValueError('WPE archive does not match the locked size and SHA256')
    listing=subprocess.check_output(['tar','--zstd','-tf',str(archive)],text=True)
    for member in listing.splitlines():
        path=Path(member)
        if path.is_absolute()or'..'in path.parts:raise ValueError('Invalid WPE archive member')
    with tempfile.TemporaryDirectory(prefix='extract-',dir=cache)as temporary:
        stage=Path(temporary)
        subprocess.run(['tar','--zstd','--no-same-owner','-xf',str(archive),'-C',str(stage)],check=True)
        prefix=stage/lock['prefix']
        if not(prefix/'lib/libWPEWebKit-2.0.so.1').exists()or not(prefix/'lib/wpe-webkit-2.0/WPEWebProcess').exists():
            raise ValueError('WPE archive lacks its public library or web process')
        validate_host(prefix)
        (stage/'MINE-WPE-DEPENDENCY.json').write_text(json.dumps(lock,indent=2)+'\n')
        if destination.exists():shutil.rmtree(destination)
        stage.rename(destination)
    print(destination/lock['prefix']);return 0

if __name__=='__main__':raise SystemExit(main())
