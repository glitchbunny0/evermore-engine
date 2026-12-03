"""M138 known-revision ROM gate: default-on, cannot be disabled.

Shared helper for the CLI entry points that read a user ROM. A ROM passes
only if its whole-file md5 is one of the five known retail revisions listed
in docs/rom-info.md (parsed here at runtime, never retyped). A caller may bind
the gate to one expected revision letter (for example the revision a --tag
names). Nothing can switch the gate off, and an unknown expectation is refused.

Refusal shape (CLI): one stderr line "REFUSED rom-hash-gate: <reason>" and
exit status 2, emitted before any output is written. Library callers catch
RomGateRefusal. Same refusal name as tools/music_source.py (M124-R).

Stdlib only, with no imports from tools.*, so a CLI script can import it in
either script mode or package mode without an import cycle.
"""
import hashlib
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROM_INFO = os.path.join(REPO, "docs", "rom-info.md")
REFUSAL_PREFIX = "REFUSED rom-hash-gate"
REVISIONS = ("E", "F", "G", "S", "U")
_REGION_LETTER = {"France": "F", "Spain": "S"}   # region names without a letter
_known = None


class RomGateRefusal(Exception):
    """Named refusal of the known-revision gate."""


def _parse_rom_info(path=ROM_INFO):
    """{md5: revision letter} from the MD5 rows of docs/rom-info.md."""
    out = {}
    cur = None
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.startswith("## "):
                cur = None
                m = re.search(r"\((\w+)\)", line)
                if m:
                    cur = _REGION_LETTER.get(m.group(1), m.group(1))
            m2 = re.match(r"\|\s*MD5\s*\|\s*([0-9A-Fa-f]{32})\s*\|", line)
            if m2 and cur:
                out[m2.group(1).lower()] = cur
    return out


def known_revisions():
    """{md5: letter} for the five retail revisions. Raises if the doc disagrees."""
    global _known
    if _known is None:
        table = _parse_rom_info()
        if sorted(table.values()) != sorted(REVISIONS) or len(table) != len(REVISIONS):
            raise RuntimeError("docs/rom-info.md does not yield the five known "
                               "revisions: %r" % sorted(table.values()))
        _known = table
    return _known


def gate_bytes(data, source="rom", expect=None):
    """Return (letter, md5) or raise RomGateRefusal. expect pins one letter."""
    if expect is not None and expect not in REVISIONS:
        raise ValueError("expect must be one of %s, got %r" % (REVISIONS, expect))
    md5 = hashlib.md5(data).hexdigest()
    known = known_revisions()
    if md5 not in known:
        raise RomGateRefusal("%s: md5 %s matches none of the five known "
                             "revisions (docs/rom-info.md)" % (source, md5))
    rev = known[md5]
    if expect is not None and rev != expect:
        raise RomGateRefusal("%s: md5 %s is revision %s; this tool needs "
                             "revision %s" % (source, md5, rev, expect))
    return rev, md5


def gate_file(path, expect=None):
    """Read path, gate it, return (bytes, letter, md5). Raises RomGateRefusal."""
    if not os.path.isfile(path):
        raise RomGateRefusal("%s: ROM not present" % path)
    with open(path, "rb") as f:
        data = f.read()
    rev, md5 = gate_bytes(data, path, expect)
    return data, rev, md5


def cli_gate(path, expect=None):
    """CLI-side gate: returns (bytes, letter, md5) or prints the named refusal, exit 2."""
    try:
        return gate_file(path, expect)
    except RomGateRefusal as e:
        sys.stderr.write("%s: %s\n" % (REFUSAL_PREFIX, e))
        sys.exit(2)
