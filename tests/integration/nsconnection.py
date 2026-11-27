#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Actual named two-process NSConnection RPC, nested callbacks and stopped-peer send timeout."""
import argparse
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import uuid

p=argparse.ArgumentParser()
p.add_argument('--mine',type=Path,required=True)
p.add_argument('--runtime',type=Path,required=True)
p.add_argument('--probe',type=Path,required=True)
p.add_argument('--arch',choices=('x86_64','arm64'))
a=p.parse_args()
command=[str(a.mine.resolve()),'run']
if a.arch:
    command+=['--arch',a.arch]
command+=['--runtime',str(a.runtime.resolve()),str(a.probe.resolve())]
name='mine-do-regression-'+str(uuid.uuid4())
server=subprocess.Popen([*command,'server',name],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,start_new_session=True)
try:
    assert select.select([server.stdout],[],[],12)[0], 'No registered server'
    assert server.stdout.readline().strip()=='ready', 'Server failed to register'
    client=subprocess.run([*command,'client',name],capture_output=True,text=True,timeout=20)
    assert client.returncode==0, (client.returncode,client.stdout,client.stderr)
    assert 'failures=0' in client.stdout, client.stdout
    stdout,stderr=server.communicate(timeout=4)
    assert server.returncode==0, (server.returncode,stdout,stderr)
    print(json.dumps({'client_exit':client.returncode,'server_exit':server.returncode,'stdout':client.stdout,'client_stderr':client.stderr,'server_stderr':stderr}))
finally:
    if server.poll() is None:
        try:
            os.killpg(server.pid,signal.SIGCONT)
            os.killpg(server.pid,signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            server.communicate(timeout=3)
        except subprocess.TimeoutExpired:
            os.killpg(server.pid,signal.SIGKILL)
            server.communicate()
