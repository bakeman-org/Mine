#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise original Intel VLC and compare its actual file-output samples/frames."""
import argparse
import hashlib
from itertools import groupby
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import wave


def read_pcm(path):
    with wave.open(str(path), 'rb') as stream:
        return stream.getparams(), stream.readframes(stream.getnframes())


def compare_h264(run, source, output):
    """Keep FFmpeg a test oracle; VLC uses its own unmodified decoder plug-in."""
    reference = subprocess.run(
        ['ffmpeg', '-v', 'error', '-i', str(source), '-map', '0:v:0',
         '-t', '3', '-pix_fmt', 'yuv420p', '-f', 'framehash',
         '-hash', 'sha256', '-'], capture_output=True, text=True, check=True, timeout=30)
    hashes = [line.rsplit(',', 1)[1].strip() for line in reference.stdout.splitlines()
              if line and not line.startswith('#')]
    # Do not force one avcodec thread: exercise VLC's normal frame threading.
    run('--no-media-library', '-I', 'dummy', '--no-audio', '--no-osd',
        '--no-video-title-show', '--avcodec-hw=none', '--vout=yuv',
        '--yuv-file=' + str(output), '--yuv-chroma=I420', '--no-yuv-yuv4mpeg2',
        '--run-time=2', '--play-and-exit', str(source))
    header, body = output.read_bytes().split(b'\n', 1)
    fields = header.split()
    assert fields[0] == b'I420', header
    width, height = int(fields[1][1:]), int(fields[2][1:])
    numerator, denominator = map(int, fields[3][1:].split(b':'))
    minimum_frames = max(1, 2 * numerator // denominator - 1)
    size = width * height + 2 * ((width + 1) // 2) * ((height + 1) // 2)
    stride = size + len(b'FRAME\n')
    assert len(body) % stride == 0, 'partial decoded frame'
    actual = []
    for offset in range(0, len(body), stride):
        assert body[offset:offset+6] == b'FRAME\n'
        actual.append(hashlib.sha256(body[offset+6:offset+stride]).hexdigest())
    assert len(actual) >= minimum_frames, f'only {len(actual)} decoded frames'
    assert actual == hashes[:len(actual)], 'decoded frames differ from independent FFmpeg'
    return {'input_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
            'width': width, 'height': height, 'frames': len(actual),
            'identical': True, 'avcodec_threads': 'default',
            'hardware_decoding': False, 'sha256': actual}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--h264-file', type=Path,
                        help='also compare two seconds of this H.264 sample with host FFmpeg')
    parser.add_argument('app', type=Path)
    args = parser.parse_args()
    mine, app = args.mine.resolve(), args.app.resolve()
    binary_digest = hashlib.sha256((app / 'Contents/MacOS/VLC').read_bytes()).hexdigest()
    with tempfile.TemporaryDirectory(prefix='mine-vlc-') as directory:
        home = Path(directory)
        env = dict(os.environ, HOME=directory, XDG_CONFIG_HOME=str(home/'config'),
                   XDG_DATA_HOME=str(home/'data'), XDG_CACHE_HOME=str(home/'cache'))
        def run(*options):
            result = subprocess.run([mine, 'run', app, *options], env=env, capture_output=True,
                                    text=True, timeout=30, cwd=home)
            if result.returncode:
                raise RuntimeError(f'{options} returned {result.returncode}: {result.stderr}')
            return result
        version = run('--version').stdout.splitlines()[0]
        assert version.startswith('VLC version 3.0.24 '), version
        help_text = run('--help').stdout
        modules = run('--list').stdout
        assert '--help' in help_text and 'afile' in modules and 'macosx' in modules
        source, target = home / 'input.wav', home / 'output.wav'
        pcm = b''.join(struct.pack('<hh', int(4000*math.sin(i*.05)), int(3000*math.cos(i*.075)))
                       for i in range(48000))
        with wave.open(str(source), 'wb') as writer:
            writer.setparams((2, 2, 48000, 0, 'NONE', 'not compressed'))
            writer.writeframes(pcm)
        result = run('--no-media-library', '-I', 'dummy', '--aout=afile',
                     '--audiofile-file=' + str(target), '--play-and-exit', str(source))
        assert read_pcm(target) == read_pcm(source), 'WAV format, frame count or samples differ'
        # A file video sink exercises the real demux, raw decoder and video output.
        # Repeat each pattern so the presentation clock can hold a frame at EOF.
        patterns = [bytes(32 + 24*i + (x % 16) for x in range(256)) +
                    bytes([90+i])*64 + bytes([160-i])*64 for i in range(6)]
        raw, frames = home / 'frames.raw', home / 'output.yuv'
        raw.write_bytes(b''.join(frame * 3 for frame in patterns))
        video = run('--no-media-library', '-I', 'dummy', '--no-audio', '--no-osd',
                    '--no-video-title-show', '--demux=rawvid', '--rawvid-width=16',
                    '--rawvid-height=16', '--rawvid-fps=6', '--rawvid-chroma=I420',
                    '--vout=yuv', '--yuv-file=' + str(frames), '--yuv-chroma=I420',
                    '--no-yuv-yuv4mpeg2', '--play-and-exit', str(raw))
        header, body = frames.read_bytes().split(b'\n', 1)
        assert header.startswith(b'I420 W16 H16 '), header
        stride = 6 + len(patterns[0])
        assert len(body) % stride == 0
        sequence = []
        for at in range(0, len(body), stride):
            assert body[at:at+6] == b'FRAME\n'
            sequence.append(patterns.index(body[at+6:at+stride]))
        distinct = [frame for frame, _ in groupby(sequence)]
        assert distinct == list(range(6)), distinct
        h264 = (compare_h264(run, args.h264_file.resolve(), home/'h264.yuv')
                if args.h264_file else None)
        print(json.dumps({'executable_sha256': binary_digest, 'version': version,
                          'help_exit': 0, 'list_exit': 0, 'file_playback_exit': result.returncode,
                          'pcm': {'channels': 2, 'sample_rate': 48000, 'frames': 48000,
                                  'sha256': hashlib.sha256(pcm).hexdigest(),
                                  'identical': True},
                          'file_video_exit': video.returncode,
                          'i420_patterns_in_order': distinct, 'screen_output_tested': False,
                          'h264': h264,
                          'playback_stderr': result.stderr}, indent=2))


if __name__ == '__main__':
    main()
