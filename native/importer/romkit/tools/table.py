"""table.py -- stage-2 table builder for the title stage-1 payload (soe-port/staging, M350).

Stdlib only; imports nothing from the soe-re project.

Stage-1 payload law (decompression.md section 21, M295): the decoded stream
is a plane-major array of 16-bit little-endian words with 3 words per
record:  record r has words w0, w1, w2 taken from planes 0, 1, 2; plane p
holds word R*p + r, where R = len(payload) // 6 is the record count.

Stage-2 table law (M295, same section): 8-byte records, record r at table
offset 8*r. Bytes 0-1 = w0, 2-3 = w1, 4-5 = w2 (little-endian), bytes 6-7 =
w3, which is zero.

The table is a pure function of the payload; nothing here reads a file.
"""

PAYLOAD_STRIDE = 6          # bytes per record (3 words)
TABLE_STRIDE = 8            # bytes per stage-2 record
WORD_BYTES = 2


class TableError(Exception):
    """Named refusal of the table builder."""


def build_table(payload, stride=PAYLOAD_STRIDE, allow_residue=False):
    """Return (table_bytes, record_count, residue) for a payload of the given stride.

    By default a payload whose length is not a whole number of records is
    refused by name (a stride error surfaces here, not as silent garbage).
    The planted-stride controls (N1) pass allow_residue=True: they build with
    the wrong stride on purpose and must then fail the per-destination
    compare by name.
    """
    if stride <= 0:
        raise TableError("stride must be positive")
    residue = len(payload) % stride
    if residue and not allow_residue:
        raise TableError("payload length %d is not a whole number of %d-byte "
                         "records (residue %d)" % (len(payload), stride, residue))
    rec_count = len(payload) // stride
    words_per_plane = rec_count
    table = bytearray(TABLE_STRIDE * rec_count)
    for r in range(rec_count):
        for p in range(3):
            word_index = words_per_plane * p + r
            base = TABLE_STRIDE * r + WORD_BYTES * p
            off = word_index * WORD_BYTES
            if off + 1 >= len(payload):
                # Planted-stride mode only: words past the payload read as zero
                # (the control counts them independently in controls.py).
                if not allow_residue:
                    raise TableError("word %d past payload end" % word_index)
                continue
            table[base] = payload[off]
            table[base + 1] = payload[off + 1]
        # w3 (bytes 6-7) stays zero
    return bytes(table), rec_count, residue



def field_of(table_index):
    """Name the field of a table byte: (record, field, byte-in-word)."""
    rec, within = divmod(table_index, TABLE_STRIDE)
    names = ["w0", "w0", "w1", "w1", "w2", "w2", "w3", "w3"]
    return rec, names[within], within % 2
