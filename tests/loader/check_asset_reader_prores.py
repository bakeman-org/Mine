#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare ProRes decoding, passthrough and x422 encoding to native FFmpeg."""

from array import array
from fractions import Fraction
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


WIDTH, HEIGHT, FRAMES, FPS = 128, 80, 8, 24
PIXELS = WIDTH * HEIGHT
FRAME_BYTES = PIXELS * 4
COLOR = {"color_primaries": "bt709", "color_space": "bt709", "color_transfer": "bt709", "color_range": "tv"}


def read_words(data):
    words = array("H")
    words.frombytes(data)
    if sys.byteorder != "little":
        words.byteswap()
    return words


def little_endian(words):
    if sys.byteorder != "little":
        words.byteswap()
    return words.tobytes()


def native_encode(ffmpeg, inputs, path, tag, alpha):
    subprocess.run([
        ffmpeg, "-v", "error", "-nostdin", *inputs,
        "-vf", "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
        "-c:v", "prores_ks", "-profile:v", "4" if alpha else "3",
        "-alpha_bits", "16" if alpha else "0", "-threads", "1", "-color_range", "tv",
        "-color_primaries", "bt709", "-colorspace", "bt709", "-color_trc", "bt709",
        "-movflags", "+write_colr", "-video_track_timescale", "24000", "-tag:v", tag, path,
    ], check=True, timeout=25)


def fixture(ffmpeg, scratch, tag, alpha):
    raw = scratch / f"{tag}.yuv"
    with raw.open("wb") as output:
        for frame in range(FRAMES):
            chroma = WIDTH if alpha else WIDTH // 2
            for width, offset, period, x_step, y_step in (
                    (WIDTH, 98, 788, 5, 9), (chroma, 204, 615, 13, 19), (chroma, 222, 578, 17, 11)):
                words = array("H", (offset + (x_step * x + y_step * y + 31 * frame) % period
                                    for y in range(HEIGHT) for x in range(width)))
                output.write(little_endian(words))
            if alpha:
                words = array("H", ((19 * x + 11 * y + 53 * frame) & 1023
                                    for y in range(HEIGHT) for x in range(WIDTH)))
                output.write(little_endian(words))
    path = scratch / f"{tag}.mov"
    native_encode(ffmpeg, [
        "-f", "rawvideo",
        "-pixel_format", "yuva444p10le" if alpha else "yuv422p10le",
        "-video_size", f"{WIDTH}x{HEIGHT}", "-framerate", str(FPS), "-i", raw,
    ], path, tag, alpha)
    raw.unlink()
    return path


def native_decode(ffmpeg, movie, alpha):
    if alpha:
        filters = ["-vf", "scale=in_color_matrix=bt709:in_range=tv:out_range=pc:flags=bilinear,format=bgra"]
        pixels = "bgra"
    else:
        filters = []
        pixels = "yuv422p10le"
    raw = subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-filter_threads", "1",
        "-i", movie, "-map", "0:v:0", *filters, "-pix_fmt", pixels,
        "-threads", "1", "-f", "rawvideo", "-",
    ], timeout=15)
    if len(raw) != FRAMES * FRAME_BYTES:
        raise RuntimeError(f"{movie.name}: native decoder returned {len(raw)} bytes")
    if alpha:
        values = raw[3::4]
        if min(values) > 24 or max(values) < 231 or len(set(values)) < 100:
            raise RuntimeError(f"{movie.name}: fixture lacks substantial per-pixel alpha")
        return raw

    # Repack independent software decoder output into the CoreVideo x422
    # layout: high-aligned luma, then interleaved Cb/Cr at full frame height.
    expected = bytearray()
    for start in range(0, len(raw), FRAME_BYTES):
        frame = read_words(raw[start:start + FRAME_BYTES])
        expected.extend(little_endian(array("H", (value << 6 for value in frame[:PIXELS]))))
        chroma = zip(frame[PIXELS:PIXELS + PIXELS // 2], frame[PIXELS + PIXELS // 2:])
        expected.extend(little_endian(array("H", (value << 6 for pair in chroma for value in pair))))
    return bytes(expected)


def probe(ffprobe, movie, tag, alpha):
    data = movie.read_bytes()
    description = data.find(b"stsd\0\0\0\0\0\0\0\1")
    entry = description + 12
    if (description < 0 or data[entry + 4:entry + 8] != tag.encode() or
            int.from_bytes(data[entry + 82:entry + 84], "big") != (32 if alpha else 24)):
        raise RuntimeError(f"{movie.name}: unexpected MOV visual sample-entry depth")
    info = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_packets",
        "-show_data_hash", "sha256", "-show_entries",
        "stream=codec_name,codec_tag_string,profile,pix_fmt,width,height,time_base,"
        "color_primaries,color_space,color_transfer,color_range:packet=pts,dts,duration,flags,data_hash",
        "-of", "json", movie,
    ], timeout=15))
    streams = info["streams"]
    if len(streams) != 1:
        raise RuntimeError(f"{movie.name}: expected a single video stream, got {streams}")
    stream = streams[0]
    expected = dict(COLOR, codec_name="prores", codec_tag_string=tag, width=WIDTH, height=HEIGHT,
                    profile="4444" if alpha else "HQ")
    if any(stream.get(key) != value for key, value in expected.items()):
        raise RuntimeError(f"{movie.name}: unexpected ProRes stream metadata: {stream}")
    if ((alpha and not stream["pix_fmt"].startswith("yuva444p")) or
            (not alpha and stream["pix_fmt"] != "yuv422p10le")):
        raise RuntimeError(f"{movie.name}: unexpected decoded format: {stream['pix_fmt']}")
    base = Fraction(stream["time_base"])
    packets = info["packets"]
    if len(packets) != FRAMES:
        raise RuntimeError(f"{movie.name}: got {len(packets)} packets")
    hashes = []
    for index, packet in enumerate(packets):
        timestamp = Fraction(index, FPS)
        digest = packet["data_hash"]
        if ("K" not in packet["flags"] or not digest.startswith("SHA256:") or
                int(packet["pts"]) * base != timestamp or int(packet["dts"]) * base != timestamp or
                int(packet["duration"]) * base != Fraction(1, FPS)):
            raise RuntimeError(f"{movie.name} packet {index}: unexpected timing/hash: {packet}")
        hashes.append(digest)
    return stream["pix_fmt"], hashes


def compare_pixels(actual, expected, alpha, label):
    if len(actual) != len(expected):
        raise RuntimeError(f"{label}: guest wrote {len(actual)} of {len(expected)} expected bytes")
    if not alpha:
        if actual != expected:
            raise RuntimeError(f"{label}: x422 SHA-256 {hashlib.sha256(actual).hexdigest()} != "
                               f"{hashlib.sha256(expected).hexdigest()}")
        return

    rgb_error = alpha_error = 0
    for index, (got, want) in enumerate(zip(actual, expected)):
        difference = abs(got - want)
        if index % 4 == 3:
            alpha_error = max(alpha_error, difference)
        else:
            rgb_error = max(rgb_error, difference)
    # Separate conversion builds may round by one when reducing 12-bit values.
    if rgb_error > 2 or alpha_error > 1:
        raise RuntimeError(f"{label}: BGRA max RGB error {rgb_error}, alpha error {alpha_error}")
    print(f"{label}: BGRA maximum difference RGB={rgb_error} alpha={alpha_error}")


def compare_encode(actual, reference, label):
    decoded = read_words(actual)
    expected = read_words(reference)
    for frame, start in enumerate(range(0, len(decoded), 2 * PIXELS)):
        for plane, offset in (("luma", start), ("chroma", start + PIXELS)):
            items = decoded[offset:offset + PIXELS]
            if sum(bool(value & 0xC0) for value in items) < PIXELS // 3:
                raise RuntimeError(f"{label}: frame {frame} {plane} lost the low two 10-bit sample bits")
            differences = [abs(got - want) >> 6 for got, want in zip(items, expected[offset:offset + PIXELS])]
            average = sum(differences) / PIXELS
            if average > 2 or max(differences) > 32:
                raise RuntimeError(f"{label}: frame {frame} {plane} mean 10-bit error {average:.3f}, "
                                   f"maximum {max(differences)} versus native re-encode")


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if (not ffmpeg or not ffprobe or "prores_ks" not in subprocess.check_output(
            [ffmpeg, "-hide_banner", "-encoders"], text=True, timeout=10)):
        print("ProRes reader regression requires native ffmpeg with prores_ks and ffprobe")
        return 77
    with TemporaryDirectory(prefix="mine-prores-") as directory:
        scratch = Path(directory)
        movies = []
        for tag, alpha in (("apch", False), ("ap4h", True)):
            movie = fixture(ffmpeg, scratch, tag, alpha)
            movies.append((movie, tag, alpha, probe(ffprobe, movie, tag, alpha),
                           native_decode(ffmpeg, movie, alpha)))
        reference_encode = scratch / "native-encode.mov"
        native_encode(ffmpeg, ["-threads", "1", "-i", movies[0][0]], reference_encode, "apch", False)
        expected_encode = native_decode(ffmpeg, reference_encode, False)
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, scratch, "asset_reader_prores.m",
                          ("CoreFoundation", "CoreVideo", "CoreMedia", "AVFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            for movie, tag, alpha, metadata, expected in movies:
                rendered = scratch / f"{arch}-{tag}-passthrough.mov"
                encoded = scratch / f"{arch}-x422-encode.mov"
                result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime,
                                         image, movie, tag, rendered, *([] if alpha else [encoded])],
                                        capture_output=True, timeout=25)
                if result.returncode:
                    raise RuntimeError(f"{arch} {tag}: guest exit {result.returncode}\n"
                                       f"{result.stderr.decode(errors='replace')}")
                compare_pixels(result.stdout, expected, alpha, f"{arch} {tag}")
                if probe(ffprobe, rendered, tag, alpha) != metadata:
                    raise RuntimeError(f"{arch} {tag}: source-hinted MOV changed the packet SHA-256")
                if native_decode(ffmpeg, rendered, alpha) != expected:
                    raise RuntimeError(f"{arch} {tag}: source-hinted MOV changed decoded frames")
                print(f"{arch} {tag}: {FRAMES} decoded frames and {FRAMES} byte-identical compressed packets")
                if not alpha:
                    probe(ffprobe, encoded, "apch", False)
                    compare_encode(native_decode(ffmpeg, encoded, False), expected_encode, arch)
                    print(f"{arch}: x422 adaptor encoded {FRAMES} native-decodable 10-bit ProRes 422 HQ frames")
    return 0


if __name__ == "__main__":
    sys.exit(main())
