#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Real NSSound coding/secure archives and public raw-audio pasteboard IO."""
import argparse
import json
import math
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile
import wave


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--build', type=Path, required=True)
    args = parser.parse_args()
    build = args.build.resolve()
    results = []
    with tempfile.TemporaryDirectory(prefix='mine-sound-objects-') as temporary:
        directory = Path(temporary)
        for name, frames in [('long', 57600), ('short', 5760)]:
            with wave.open(str(directory / (name + '.wav')), 'wb') as output:
                output.setparams((2, 2, 48000, frames, 'NONE', 'not compressed'))
                output.writeframes(b''.join(struct.pack('<hh', value, -value)
                    for i in range(frames)
                    for value in [int(12000 * math.sin(i * 2 * math.pi * 397 / 48000))]))

        def run(name, arguments):
            command = [str(args.mine.resolve()), 'run', '--runtime', str(build / 'runtime'),
                       str(build / 'probes' / name), *map(str, arguments)]
            process = subprocess.run(command, capture_output=True, text=True, timeout=15)
            row = dict(command=command, exit=process.returncode,
                       stdout=process.stdout, stderr=process.stderr)
            results.append(row)
            (build / 'nssound-objects-results.json').write_text(json.dumps(results, indent=2) + '\n')
            assert process.returncode == 0, row
            return process.stdout

        long, short = directory / 'long.wav', directory / 'short.wav'
        assert '20 checks' in run('nssound_api', [long])
        assert '22 checks' in run('nssound_coding', [long, short])
        assert '24 checks' in run('nssound_archive', [long, short, directory])
        for name, reference in [('by-data.bplist', False), ('by-reference.bplist', True)]:
            raw = (directory / name).read_bytes()
            assert raw.startswith(b'bplist00')
            archive = plistlib.loads(raw)
            assert archive['$archiver'] == 'NSKeyedArchiver'
            assert archive['$version'] == 100000
            objects = archive['$objects']
            sound = objects[archive['$top']['root'].data]
            assert sound['NSDelegate'] == plistlib.UID(0)
            assert 'NSSoundShouldLoop' in sound
            assert 'NSSoundName' not in sound and 'NSSoundDeviceIdentifier' not in sound
            if not reference:
                assert objects[sound['NSSoundPlaybackDeviceUID'].data] == 'owned-unavailable-device'
            assert ('NSUrl' in sound) == reference
            assert ('NSData' in sound) != reference
            if reference:
                url = objects[sound['NSUrl'].data]
                assert objects[url['$class'].data]['$classname'] == 'NSURL'
                assert url['NS.base'] == plistlib.UID(0)
                assert objects[url['NS.relative'].data].startswith('file:///')
            else:
                assert objects[sound['NSData'].data] == long.read_bytes()
        # Independently construct the native wire schema observed using owned
        # data on macOS 26.6.2. No NSSound writer builds these input fixtures.
        native, reverse = directory / 'native-format', directory / 'reverse'
        native.mkdir()
        reverse.mkdir()
        objects = ['$null', {'$class': plistlib.UID(3),
            'NSDelegate': plistlib.UID(0), 'NSData': plistlib.UID(2),
            'NSSoundShouldLoop': True, 'NSSoundVolume': .375}, long.read_bytes(),
            {'$classname': 'NSSound', '$classes': ['NSSound', 'NSObject']}]
        (native / 'by-data.bplist').write_bytes(plistlib.dumps({
            '$archiver': 'NSKeyedArchiver', '$version': 100000,
            '$objects': objects, '$top': {'root': plistlib.UID(1)}}, fmt=plistlib.FMT_BINARY))
        reference_file = native / 'owned-reference.wav'
        reference_file.write_bytes(long.read_bytes())
        (native / 'short.wav').write_bytes(short.read_bytes())
        reference_objects = ['$null', {'$class': plistlib.UID(5),
            'NSDelegate': plistlib.UID(0), 'NSUrl': plistlib.UID(2),
            'NSSoundShouldLoop': False, 'NSSoundVolume': 1.0},
            {'$class': plistlib.UID(4), 'NS.base': plistlib.UID(0),
             'NS.relative': plistlib.UID(3)}, reference_file.as_uri(),
            {'$classname': 'NSURL', '$classes': ['NSURL', 'NSObject']},
            {'$classname': 'NSSound', '$classes': ['NSSound', 'NSObject']}]
        (native / 'by-reference.bplist').write_bytes(plistlib.dumps({
            '$archiver': 'NSKeyedArchiver', '$version': 100000,
            '$objects': reference_objects, '$top': {'root': plistlib.UID(1)}}, fmt=plistlib.FMT_BINARY))
        for i in range(2):
            (native / f'pasteboard-{i}.bin').write_bytes(plistlib.dumps(
                {'NSData': long.read_bytes()}, fmt=plistlib.FMT_BINARY))
        run('nssound_interop', [native, reverse])
        for i in range(2):
            assert plistlib.loads((reverse / f'pasteboard-{i}.bin').read_bytes()) == {'NSData': long.read_bytes()}
        # Native unresolved conditional references may occupy a nonzero nil slot.
        object_input = directory / 'native-objects'
        object_input.mkdir()
        sound_class = {'$classname': 'NSSound', '$classes': ['NSSound', 'NSObject']}
        solo = ['$null', {'$class': plistlib.UID(5), 'NSDelegate': plistlib.UID(3),
            'NSData': plistlib.UID(2), 'NSSoundShouldLoop': True,
            'NSSoundPlaybackDeviceUID': plistlib.UID(4), 'NSSoundVolume': .375},
            long.read_bytes(), '$null', 'mine-owned-nonexistent-device', sound_class]
        graph = ['$null', {'$class': plistlib.UID(9), 'NS.objects': [plistlib.UID(2), plistlib.UID(5)]},
            {'$class': plistlib.UID(4), 'token': plistlib.UID(3)}, 'owned-delegate-token',
            {'$classname': 'OwnedSoundDelegate', '$classes': ['OwnedSoundDelegate', 'NSObject']},
            {'$class': plistlib.UID(8), 'NSDelegate': plistlib.UID(2), 'NSData': plistlib.UID(6),
             'NSSoundShouldLoop': True, 'NSSoundPlaybackDeviceUID': plistlib.UID(7), 'NSSoundVolume': .375},
            long.read_bytes(), 'mine-owned-nonexistent-device', sound_class,
            {'$classname': 'NSArray', '$classes': ['NSArray', 'NSObject']}]
        for filename, records in [('solo', solo), ('graph', graph)]:
            (object_input / (filename + '.bplist')).write_bytes(plistlib.dumps({
                '$archiver': 'NSKeyedArchiver', '$version': 100000,
                '$objects': records, '$top': {'root': plistlib.UID(1)}}, fmt=plistlib.FMT_BINARY))
        object_result = directory / 'native-objects-result.json'
        run('nssound_native_objects', [object_input, object_result])
        assert json.loads(object_result.read_text()) == {
            'soloOK': True, 'graphOK': True, 'copyOK': True,
            'soloDelegateClass': None, 'device': 'mine-owned-nonexistent-device'}
        result = directory / 'pasteboard.wav'
        run('sound_pasteboard', [result])
        raw = result.read_bytes()
        assert raw[:4] == b'RIFF' and raw[8:12] == b'WAVE'
        assert struct.unpack_from('<I', raw, 4)[0] + 8 == len(raw)
        chunks = {}
        position = 12
        while position < len(raw):
            kind, size = struct.unpack_from('<4sI', raw, position)
            chunks[kind] = raw[position + 8:position + 8 + size]
            position += 8 + size + (size & 1)
        assert struct.unpack_from('<HHIIHH', chunks[b'fmt ']) == (3, 1, 8000, 32000, 4, 32)
        assert struct.unpack('<I', chunks[b'fact']) == (4,)
        assert struct.unpack('<4f', chunks[b'data']) == (0.0, 0.5, -0.5, 32767 / 32768)
    print('nssound: API20 coder22 real-secure-archive24 native-format-read-write pasteboard-WAVE passed')


if __name__ == '__main__':
    main()
