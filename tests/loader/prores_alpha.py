# SPDX-License-Identifier: MIT
"""Recover coded 16-bit alpha from one progressive ProRes 4444 packet."""


def _uint(data, offset, size):
    return int.from_bytes(data[offset:offset + size], "big")


def _decode_slice_alpha(data, count):
    position = 0

    def read(size):
        nonlocal position
        end = position + size
        if end > len(data) * 8:
            raise ValueError("truncated ProRes alpha bitstream")
        word = _uint(data, position // 8, (end + 7) // 8 - position // 8)
        position = end
        return (word >> (-end % 8)) & ((1 << size) - 1)

    alpha = 0xFFFF
    samples = []
    while len(samples) < count:
        if read(1):
            delta = read(16)
        else:
            encoded = read(7)
            magnitude = (encoded >> 1) + 1
            delta = -magnitude if encoded & 1 else magnitude
        alpha = (alpha + delta) & 0xFFFF
        samples.append(alpha)
        if len(samples) == count:
            break
        # A set bit means that the next delta follows immediately.
        if not read(1):
            run = read(4) or read(11)
            if not run or len(samples) + run > count:
                raise ValueError("invalid ProRes alpha run length")
            samples.extend([alpha] * run)
    return samples


def decode_alpha(packet: bytes) -> list[int]:
    """Return width * height 16-bit samples in display row order."""
    frame = memoryview(packet)
    if len(frame) < 36 or frame[4:8] != b"icpf" or _uint(frame, 0, 4) != len(frame):
        raise ValueError("invalid ProRes frame atom")
    header = frame[8:]
    header_size = _uint(header, 0, 2)
    matrix_bytes = 64 * (header[19] & 3).bit_count()
    if not 20 + matrix_bytes <= header_size <= len(header) - 8:
        raise ValueError("invalid ProRes frame header size")
    if _uint(header, 2, 2) > 1 or header[12] & 0xCC != 0xC0 or header[17] & 15 != 2:
        raise ValueError("expected progressive ProRes 4444 with 16-bit alpha")
    width, height = _uint(header, 8, 2), _uint(header, 10, 2)
    if not width or not height:
        raise ValueError("invalid ProRes frame dimensions")

    picture = header[header_size:]
    picture_header_size = picture[0] >> 3
    log2_width, log2_height = picture[7] >> 4, picture[7] & 15
    if (not 8 <= picture_header_size <= len(picture) or
            _uint(picture, 1, 4) != len(picture) or log2_width > 3 or log2_height):
        raise ValueError("invalid progressive ProRes picture header")
    mb_width, mb_height = (width + 15) // 16, (height + 15) // 16
    slice_width = 1 << log2_width
    full, tail = divmod(mb_width, slice_width)
    row_widths = [slice_width] * full
    row_widths.extend(1 << bit for bit in reversed(range(log2_width)) if (tail >> bit) & 1)
    # The slice count follows from the picture dimensions and slice geometry.
    slice_count = mb_height * len(row_widths)
    offset = picture_header_size + 2 * slice_count
    if offset + 9 * slice_count > len(picture):
        raise ValueError("truncated ProRes slice index or slice data")

    samples = [0] * (width * height)
    entry = picture_header_size
    for mb_y in range(mb_height):
        mb_x = 0
        for mb_count in row_widths:
            end = offset + _uint(picture, entry, 2)
            if not offset + 8 < end <= len(picture):
                raise ValueError("invalid ProRes slice size")
            slice_data = picture[offset:end]
            size = slice_data[0] >> 3
            plane_bytes = [_uint(slice_data, i, 2) for i in (2, 4, 6)]
            alpha_offset = size + sum(plane_bytes)
            if size < 8 or not all(plane_bytes) or alpha_offset >= len(slice_data):
                raise ValueError("invalid ProRes slice plane offsets")
            stride = mb_count * 16
            alpha = _decode_slice_alpha(slice_data[alpha_offset:], stride * 16)
            x, y = mb_x * 16, mb_y * 16
            visible_width = min(stride, width - x)
            for row in range(min(16, height - y)):
                dst, src = (y + row) * width + x, row * stride
                samples[dst:dst + visible_width] = alpha[src:src + visible_width]
            mb_x += mb_count
            offset, entry = end, entry + 2
    if offset != len(picture):
        raise ValueError("unexpected bytes following ProRes slices")
    return samples
