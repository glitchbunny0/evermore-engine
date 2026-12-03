"""fmt3.py -- clean-room decoder for the title stage-1 LZ stream (fmt 3).

Part of soe-port/staging (M350). Built-in modules only. Imports NOTHING from the
soe-re project: the stream law below was written from the stream format
documented in soe-re docs/decompression.md (section 21) and checked by the
M350 receipts, not copied from a banked decoder module.

Stream law (all integers big-endian within the bit stream, bits read
most-significant first, one continuous bit stream after the header):

  header (3 bytes at the stream start in the ROM):
      byte 0      format id; must be 3 for this decoder
      bytes 1..2  output length, little-endian (bytes of decoded output)
  body (starts at header + 3):
      repeat until a terminator:
        1 flag bit
        flag = 1 : literal    -> next 8 bits are one output byte
        flag = 0 : copy      -> next 16 bits are a token tok:
                                  top 12 bits  t = tok >> 4
                                  low 4 bits   c = tok & 15
                                  t == 0 -> terminator (stream ends here)
                                  otherwise copy (c + 2) bytes from the
                                  ring at index (t - 1 + k) mod 4096, k = 0..
      The ring is 4096 bytes. Every output byte is also written to the ring
      at index (output position mod 4096), so the ring always holds the
      most recent 4096 output bytes of this call. A copy source cell that
      this call has not yet written reads the ring's initial content; the
      decoder counts those reads (stale_reads). For the stage-1 stream of
      this mission the count must be 0, which makes the output independent
      of the initial ring.

The decoder refuses (raises Fmt3Error) rather than guessing: wrong format
id, a bit read past the end of the body, output length mismatch, or output
overrunning the header length.
"""

RING_SIZE = 4096
FORMAT_ID = 3


class Fmt3Error(Exception):
    """Named refusal of the stage-1 decoder. partial holds the bytes decoded before the refusal."""

    def __init__(self, msg, partial=b""):
        Exception.__init__(self, msg)
        self.partial = bytes(partial)


class Fmt3Result(object):
    """Outcome of one decode. All fields are plain numbers or bytes."""

    def __init__(self):
        self.out = b""
        self.header_format = 0
        self.header_len = 0
        self.bit_end = 0             # bit position just after the terminator
        self.body_bytes = 0          # ceil(bit_end / 8), body bytes touched
        self.literals = 0
        self.copies = 0
        self.copy_bytes = 0
        self.stale_reads = 0         # copy-source cells not written by this call
        self.ring_end = b""          # ring contents after the last byte


def _read_bits(body, pos, n):
    """Read n bits MSB-first starting at bit position pos of body."""
    value = 0
    for i in range(n):
        q = pos + i
        byte_index = q >> 3
        if byte_index >= len(body):
            raise Fmt3Error("bit read past end of stream at bit %d" % q)  # partial output lost here
        value = (value << 1) | ((body[byte_index] >> (7 - (q & 7))) & 1)
    return value


def decode_stream(stream, ring_init=None):
    """Decode a whole stream (header + body) and return an Fmt3Result.

    stream: bytes starting at the 3-byte header.
    ring_init: optional 4096-byte initial ring (default: all zero).
    """
    if len(stream) < 4:
        raise Fmt3Error("stream shorter than its header")
    fmt = stream[0]
    if fmt != FORMAT_ID:
        raise Fmt3Error("format id %d is not %d" % (fmt, FORMAT_ID))
    out_len = stream[1] | (stream[2] << 8)
    body = stream[3:]

    if ring_init is None:
        ring = bytearray(RING_SIZE)
    else:
        if len(ring_init) != RING_SIZE:
            raise Fmt3Error("ring_init must be %d bytes" % RING_SIZE)
        ring = bytearray(ring_init)

    res = Fmt3Result()
    res.header_format = fmt
    res.header_len = out_len
    out = bytearray()

    pos = 0
    while True:
        flag = _read_bits(body, pos, 1)
        pos += 1
        if flag:
            lit = _read_bits(body, pos, 8)
            pos += 8
            if len(out) >= out_len:
                raise Fmt3Error("output exceeds header length %d" % out_len, out)
            ring[len(out) % RING_SIZE] = lit
            out.append(lit)
            res.literals += 1
            continue

        tok = _read_bits(body, pos, 16)
        pos += 16
        top = tok >> 4
        if top == 0:
            break                              # terminator
        count = (tok & 0xF) + 2
        if len(out) + count > out_len:
            raise Fmt3Error("copy overruns header length %d" % out_len, out)
        res.copies += 1
        res.copy_bytes += count
        for k in range(count):
            cell = (top - 1 + k) % RING_SIZE
            if len(out) < RING_SIZE and cell >= len(out):
                res.stale_reads += 1           # cell not written by this call
            b = ring[cell]
            ring[len(out) % RING_SIZE] = b
            out.append(b)

    res.bit_end = pos
    res.body_bytes = (pos + 7) // 8
    if len(out) != out_len:
        raise Fmt3Error("decoded %d bytes, header says %d" % (len(out), out_len))
    res.out = bytes(out)
    res.ring_end = bytes(ring)
    return res


def decode(stream, ring_init=None):
    """Convenience: decoded output bytes only."""
    return decode_stream(stream, ring_init).out
