"""Title stream decoder subset from soe-re e9b8b4d."""
import decomp_probe
TILE_WORDS = 64

def header_class(h):
    """'scheme-A' (bit 7), 'segment' (bit 6, bit 7 clear), 'raw' (both clear)."""
    if h & 0x80:
        return "scheme-A"
    if h & 0x40:
        return "segment"
    return "raw"


def raw_pad_decode(rom, fo):
    """Named decoder raw-pad-fill: header h (bits 7,6 clear), n = h + 1 words of
    block data, then the last block word repeated to TILE_WORDS words.
    Returns (decoded bytes, consumed length = 1 + 2n)."""
    h = rom[fo]
    if h & 0xC0:
        raise ValueError("raw-pad-fill: header bit 7 or 6 set")
    n = h + 1
    data = bytes(rom[fo + 1: fo + 1 + 2 * n])
    if len(data) != 2 * n:
        raise ValueError("raw-pad-fill: block runs past the ROM end")
    return data + data[-2:] * (TILE_WORDS - n), 1 + 2 * n


def decode_stream(rom, fo):
    """(decoder name, decoded bytes or None, consumed or error text)."""
    if fo is None or fo < 0 or fo >= len(rom):
        return "none", None, "pointer-not-rom"
    cls = header_class(rom[fo])
    if cls == "scheme-A":
        try:
            data, used = decomp_probe.decode_tile(rom, fo)
            return "scheme-A", bytes(data), used
        except Exception as e:                    # noqa: BLE001  named refusal
            return "scheme-A", None, "%s: %s" % (type(e).__name__, e)
    if cls == "raw":
        try:
            data, used = raw_pad_decode(rom, fo)
            return "raw-pad-fill", data, used
        except Exception as e:                    # noqa: BLE001
            return "raw-pad-fill", None, "%s: %s" % (type(e).__name__, e)
    return "segment", None, "segment-path-unmodeled"

