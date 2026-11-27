#!/usr/bin/env python3
"""Verify Metal event handoff between independent guests and Vulkan devices."""
import argparse
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mine', type=Path)
    parser.add_argument('runtime', type=Path)
    parser.add_argument('producer', type=Path)
    parser.add_argument('--consumer', type=Path)
    parser.add_argument('--producer-arch', default='x86_64')
    parser.add_argument('--consumer-arch', default='x86_64')
    parser.add_argument('--consumer-driver')
    parser.add_argument('--consumer-vendor')
    args = parser.parse_args()
    env = dict(os.environ, MINE_GPU_UI='0')
    consumer_env = env.copy()
    if args.consumer_driver:
        consumer_env['VK_DRIVER_FILES'] = args.consumer_driver
    if args.consumer_vendor:
        consumer_env['MINE_METAL_DEVICE_VENDOR'] = args.consumer_vendor
    processes = []

    def command(mode, archive, producer=False):
        probe = args.producer if producer else args.consumer or args.producer
        arch = args.producer_arch if producer else args.consumer_arch
        return [args.mine, 'run', '--arch', arch, '--runtime', args.runtime, probe, mode, archive]

    def spawn(mode, archive):
        log = archive.with_name(f'{mode}.log')
        with log.open('wb') as stream:
            process = subprocess.Popen(command(mode, archive, mode == 'produce'),
                                       stdin=subprocess.PIPE, stdout=stream,
                                       env=env if mode == 'produce' else consumer_env)
        processes.append((process, log))
        return process, log

    def wait_for(actor, phase):
        process, log = actor
        until = time.monotonic() + 12
        while time.monotonic() < until:
            if phase in log.read_text().splitlines():
                print(phase, flush=True)
                return 0
            if process.poll() is not None:
                return process.returncode or 1
            time.sleep(0.01)
        raise TimeoutError(phase)

    def proceed(actor):
        actor[0].stdin.write(b'g')
        actor[0].stdin.flush()

    with tempfile.TemporaryDirectory(prefix='mine-shared-event-') as directory:
        archive = Path(directory) / 'event.bplist'
        try:
            producer = spawn('produce', archive)
            status = wait_for(producer, 'archived')
            if status:
                return status

            plist = plistlib.loads(archive.read_bytes())
            objects = plist['$objects']
            root = objects[plist['$top']['root'].data]
            token_index = root['mineEventCapability'].data
            token = objects[token_index]
            assert len(token) == 40
            objects[token_index] = token[:-1] + bytes([token[-1] ^ 1])
            tampered = archive.with_name('tampered.bplist')
            tampered.write_bytes(plistlib.dumps(plist, fmt=plistlib.FMT_BINARY))
            subprocess.run(command('invalid', tampered), env=env, timeout=12, check=True)
            del root['mineEventCapability']
            root['mineEventHandle'] = 1
            legacy = archive.with_name('legacy.bplist')
            legacy.write_bytes(plistlib.dumps(plist, fmt=plistlib.FMT_BINARY))
            subprocess.run(command('invalid', legacy), env=env, timeout=12, check=True)

            consumer = spawn('consume', archive)
            assert wait_for(consumer, 'waiting') == 0
            proceed(producer)
            assert wait_for(producer, 'producer complete') == 0
            assert producer[0].wait(timeout=12) == 0
            assert wait_for(consumer, 'consumer complete') == 0
            subprocess.run(command('invalid', archive), env=env, timeout=12, check=True)
            proceed(consumer)
            assert wait_for(consumer, 'import survived source exit') == 0
            status = consumer[0].wait(timeout=12)
            if status or args.consumer_driver or args.consumer_vendor:
                return status
            dual = subprocess.run(command('dual-device', archive, producer=True), env=env,
                                  timeout=12, check=False)
            return 0 if dual.returncode == 77 else dual.returncode
        finally:
            for process, log in processes:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                if process.returncode and process.returncode != 77:
                    print(log.read_text(), flush=True)
                process.stdin.close()


if __name__ == '__main__':
    raise SystemExit(main())
