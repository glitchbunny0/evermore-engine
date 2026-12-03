"""ROM-free known answers for the importer-owned ROM kit."""
import ast
import importlib.util
from pathlib import Path
import struct
import sys
import types

import pytest

HERE = Path(__file__).resolve().parent
TOOLS = HERE / "tools"


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_gate_refuses_unknown_bytes_by_name():
    gate = load(TOOLS / "rom_gate.py", "kit_gate")
    with pytest.raises(gate.RomGateRefusal, match="synthetic-input: md5 .* matches none"):
        gate.gate_bytes(b"synthetic-not-a-cartridge", source="synthetic-input")
    assert sorted(gate.known_revisions().values()) == ["E", "F", "G", "S", "U"]


def pack_bits(bits):
    bits += "0" * (-len(bits) % 8)
    return bytes(int(bits[i:i + 8], 2) for i in range(0, len(bits), 8))


def test_fmt3_literal_and_overlapping_ring_copy():
    codec = load(TOOLS / "fmt3.py", "kit_fmt3")
    # Literal Q, then copy four bytes from ring position zero, then end.
    bits = "1" + format(ord("Q"), "08b") + "0" + format(0x12, "016b") + "0" + "0" * 16
    result = codec.decode_stream(bytes([3, 5, 0]) + pack_bits(bits))
    assert result.out == b"QQQQQ"
    assert (result.literals, result.copies, result.copy_bytes, result.stale_reads) == (1, 1, 4, 0)
    assert result.ring_end[:5] == result.out


def test_table_plane_major_known_answer():
    codec = load(TOOLS / "table.py", "kit_table")
    payload = struct.pack("<6H", 11, 12, 21, 22, 31, 32)
    table, count, residue = codec.build_table(payload)
    assert (count, residue) == (2, 0)
    assert table == struct.pack("<8H", 11, 21, 31, 0, 12, 22, 32, 0)
    assert codec.field_of(13) == (1, "w2", 1)
    with pytest.raises(codec.TableError, match="not a whole number"):
        codec.build_table(payload + b"x")


def test_tools_import_only_stdlib_or_sibling():
    local = {p.stem for p in TOOLS.glob("*.py")}
    for path in TOOLS.glob("*.py"):
        for node in ast.walk(ast.parse(path.read_text())):
            if isinstance(node, ast.Import):
                names = [a.name.split(".")[0] for a in node.names]
            elif isinstance(node, ast.ImportFrom):
                names = [(node.module or "").split(".")[0]]
            else:
                continue
            assert all(n in sys.stdlib_module_names or n in local for n in names), (path, names)


def test_codec_paths_ignore_repin_portpin_and_module_cache(monkeypatch, tmp_path):
    importer = HERE.parent
    # A cached or path-shadowing codec must never win over this importer's file.
    for name in ("fmt3", "table"):
        monkeypatch.setitem(sys.modules, name, types.ModuleType(name))
        (tmp_path / (name + ".py")).write_text("raise AssertionError('foreign codec')\n")
    monkeypatch.syspath_prepend(str(tmp_path))
    zone = load(importer / "import_zone.py", "kit_zone")
    monkeypatch.syspath_prepend(str(TOOLS))
    mods, paths = zone.import_banked(str(HERE))
    assert Path(mods["fmt3"].__file__).resolve() == TOOLS / "fmt3.py"
    assert Path(mods["table"].__file__).resolve() == TOOLS / "table.py"
    splash = load(importer / "import_splash.py", "kit_splash")
    codec, path = splash.import_fmt3(str(tmp_path))
    assert Path(path).resolve() == TOOLS / "fmt3.py"
    assert Path(codec.__file__).resolve() == TOOLS / "fmt3.py"


def test_build_default_belongs_to_its_repo():
    build = load(HERE.parents[1] / "poweron" / "build.py", "kit_build")
    assert Path(build.RE_PIN_DEFAULT) == HERE
