"""Tile stream decoder subset from soe-re e9b8b4d (SoETilesViewer algorithm).

No file reads, signature scans, table walker, cross-test or CLI.
"""

def decode_tile(rom: bytes, dataaddr: int, uncompressed_size: int = 128):
    """Port of SoETilesViewer Tile::loadPixels compressed branch.

    rom: raw dump bytes; dataaddr: FILE offset of the tile's header byte.
    Returns (decompressed bytes, compressed byte count). Raises on overrun.
    """
    out = bytearray()
    tile_info = rom[dataaddr]
    if not tile_info & 0x80:
        raise ValueError("tile not compressed (bit 7 clear)")
    data_ptr = dataaddr + (tile_info & 0x7F)
    cmd_ptr = dataaddr + 1
    cmd_second_half = False

    def read4():
        nonlocal cmd_ptr, cmd_second_half
        v = rom[cmd_ptr]
        v = (v & 0x0F) if cmd_second_half else (v >> 4)
        if cmd_second_half:
            cmd_ptr += 1
        cmd_second_half = not cmd_second_half
        return v

    while len(out) < uncompressed_size:
        flags = rom[data_ptr]; data_ptr += 1
        for _ in range(8):
            if not flags & 0x80:
                out += rom[data_ptr:data_ptr + 2]; data_ptr += 2
            else:
                mode = read4()
                if mode == 0:   out += b"\x00\x00"
                elif mode == 1: out += b"\xff\x00"
                elif mode == 2: out += b"\x00\xff"
                elif mode == 3: out += b"\xff\xff"
                elif mode == 4: out += bytes([rom[data_ptr]]) + b"\x00"; data_ptr += 1
                elif mode == 5: out += bytes([rom[data_ptr]]) + b"\xff"; data_ptr += 1
                elif mode == 6: out += b"\x00" + bytes([rom[data_ptr]]); data_ptr += 1
                elif mode == 7: out += b"\xff" + bytes([rom[data_ptr]]); data_ptr += 1
                elif mode == 8:
                    v = rom[data_ptr]; data_ptr += 1; out += bytes([v, v])
                elif mode in (9, 10, 11):
                    n = mode - 9 + 1
                    for _ in range(n):
                        out += out[-2:] if len(out) >= 2 else b"\x00\x00"
                elif mode == 12:
                    n = 4 + read4()
                    for _ in range(n):
                        out += out[-2:] if len(out) >= 2 else b"\x00\x00"
                elif mode == 13:
                    prev = out[-2] if len(out) >= 2 else 0
                    out += bytes([prev, rom[data_ptr]]); data_ptr += 1
                elif mode == 14:
                    out += bytes([rom[data_ptr]]); data_ptr += 1
                    out += bytes([out[-2] if len(out) >= 2 else 0])
                elif mode == 15:
                    v = rom[data_ptr]; data_ptr += 1
                    out += bytes([v, v ^ 0xFF])
            if len(out) >= uncompressed_size:
                break
            flags <<= 1
    return bytes(out[:uncompressed_size]), data_ptr - dataaddr

