#!/usr/bin/env python3
"""import_zone.py — port-005/port-027 zone world importer (any zone the directory holds).

Reads one zone of the owner ROM behind the shared ROM gate and emits it as
native resources: both map layers as grids of 16x16 tiles, the 8x8 tile atlas
(palette indices), the palette list and a manifest. SNES layouts (map words,
4bpp planes, CGRAM bytes) exist only inside this importer and in the check
(native/checks/zone_check.py); the resources hold native fields only.

The zone law (every constant read from an opcode-checked ROM site, or a named
run-time input carried with its value, reason and spike):

  Directory  $90:8F68: block = long pointer at $A0:FDE5 + 4*zone (zone word $0ADB).
  Block walk $90:8F84..$90:91A7 (Y walks the block from offset 0):
    $0F48 = 2*B(2)                       (row stride in bytes, 90:8FA1)
    Y15 = 15 + W(13); $0F9E = Y15 + 2 + W(Y15)              (90:9054..908A)
    $0FA0 = $0F9E + 2*B($0F9E) + 1; c = B($0FA0); 3-byte entries  (90:9091..90D2)
    ALPHA  $0FA2 = $0FA0 + 1 + 3c + 2; decoded to $7F:C300   (90:90D4..90F9)
           count = W($0FA2+1) >> 1; prefix sums in place      (90:90EB, $90:8E85)
    P1 = $0FA2 + W($0FA2-2); anim bound B(P1); anim table = block+P1+3 (90:9105..911B)
    Y3 = 2*b3 + $0FA4 + (b3>>7), $0FA4 = P1+4+W(P1+1), b3 = B($0FA4-1) (90:911D..9136)
    BETA   $0FA6 = Y3 + 2 (grid, fmt 7, dest $7F:0000)        (90:9139, 90:9192)
    $0FC8 = $0FA6 + W(Y3) + 2; $0FC6 = B($0FC8)              (90:9142, 90:9155)
    GAMMA  $0FA8 = $0FC8 - 2 + W($0FC8-2) + 4 (record table, fmt 3, dest $7F:$0FAA) (90:914A, 90:91A3)
    $0FAC = (W($0FA8+1) // 3) << 2                            (90:915F..9175)
    $0FAA = W($0FA6+1)  (the grid stream's header dest word)  (90:918D..918F)
  Grid     banked soe-re Fmt7 (tools/zone_fmt7_decode.py) with base $0FAA,
           bound $0F48, p0e_init $0FC6 and the identity-init counter y_init =
           $0FAC >> 3 (8C:9F0B LDA $0FAC; LSR x3; TAY; the loop DEY/BPL writes
           y_init + 1 groups; the LSR count is read from the site); grid =
           $7F:0000..$0FAA.
  Table    importer-owned romkit fmt3.decode_stream + table.build_table on
           the GAMMA stream, placed at $7F:$0FAA.
  World    width = $0F48/2 cells, height = $0FAA/$0F48 cells; cell (tx, ty):
           g = word $7F:(2tx + $0F48*ty); BG1 = word $7F:g, BG2 = word $7F:g+2
           (column builder $90:9A35..9A4F, lead S17).
  Tile set the tile loader $8C:CC4F (VMADD = dp $2E, stream = $EF:0000[3*A])
           called by the list loop $90:9350 over [$26] (count A):
           list 1 = $7F:C300 (ALPHA prefix sums, call $90:9274..9287; dp $2E =
           the LDA operand at 90:927E), list 2 = $7F:A000 = frame-0 index w of
           each animation slot, built at $90:A10F..A143 from [$A7] for B(P1) slots.
           Per call the loader writes 64 words: words 0..31 at VMADD = dp $2E,
           then dp $2E |= $0100 (scheme-A 8C:CDC4..CDD2 ORA operand; DMA and
           segment paths INC $2F at 8C:CD07 / 8C:CD6D) and words 32..63 there;
           it exits with dp $2E = dest | $0100. The loop step at 90:9364..9373:
           dest' = exit - $00E0, + $0100 when bit 8 of that is set (operands
           read from the site). Decoders: scheme-A (banked decomp_probe), raw
           (banked raw-pad-fill) and the segment path transcribed here from
           8C:CC83..CD7C (header bit 6: n = (h & $3F) + 1 raw words; second byte
           b < $80 = b words of the fixed-source word at $8C:D023 first, then the
           raw words from header+2, padded with the last raw word to 64; the
           b >= $80 run-fill branch is refused by name, no demo stream uses it).
           Atlas tile 0 = VRAM word of the list start (90:927E) = BG12NBA base
           of the intro PPU setup (8E:E0B0 LDA operand, nibble << 12).
  Palette  CGRAM colours in write order (every upload through 80:85FA: dp $26/$28
           source, dp $2E colour, X bytes):
           intro HUD   8F:86FC: two uploads (C4 sources, colours 8 and 12; the
                       intro's own writes before the loader runs)
           fill        90:CBCD (called 90:8F64): fixed-source DMA, B-bus $22, of the
                       ROM byte at its source operand, $01E0 bytes from colour $10
           zone        90:D043 (called 90:908D after TDC/STA $7E:2437 at 90:9082):
                       start = $7E:2437, n = B(block+$0F9E); k = n - start, 7 when
                       >= 8; record words W(block + $0F9E + 1 + 2*(start+i)); each
                       record = 32 bytes DMA'd from $9D:((w << 5) + $C323 + carry)
                       to WRAM $7E:61A7.., then 32*n bytes uploaded to colour $10
           objects     90:CC1F (called 90:92A9): the 16-colour copier 90:CF5D with the
                       record words in WRAM $0A2F (slot $0C) and $0A79 (slot $0E),
                       upload 90:CFDB: words 1..15 of the record (bank $90) to colour
                       8*slot + $81; then the word $0F52 to colour $BE
           HUD         8C:AFB4: C4:24E4 to colour 0, then C4:W($8C:B03B + $0B17)
                       to colour 4 (8 bytes each)
           The run-time inputs this loader reads — the characters' palette
           record words $0A2F/$0A79 (the character setup's tables, fed by the
           per-zone request state), the word $0F52 (the screen-fade system's
           staging word: at build time the power-on/completed-fade rest value,
           per recording the fade law's word over that recording's own engine
           calls — character_palette.fade_law), the HUD style $0B17 and
           the zone palette start $2437 (the loader's own direct page) — are
           PRODUCED by the sibling character_palette module (port-034) from
           their producers; none is a captured constant.

Native output (--out, a private generated dir, never committed):
  world.json     per layer width x height cells {tile, hflip, vflip, palette, priority}
                 (16x16 tile = atlas tiles n, n+1, n+16, n+17)
  atlas.png      1024 8x8 tiles, 16 per row, one palette index per pixel
  palette.json   256 colours (15-bit BGR words as integers)
  manifest.json  sites, runtime inputs, counts, palette writes, md5s
"""
import argparse
import hashlib
import importlib.util
import json
import os
import struct
import sys
import zlib

sys.dont_write_bytecode = True

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def _load_character_palette():
    """the sibling character_palette module (port-034), loaded BY PATH so the
    shipped importer and a private-copy negative both pair with their own
    character_palette.py."""
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "character_palette.py")
    spec = importlib.util.spec_from_file_location("character_palette_%d" % id(p), p)
    assert spec and spec.loader, "character_palette.py not loadable next to import_zone.py"
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


cp = _load_character_palette()

# ------- opcode-checked law sites: name -> (address, length, md5 of the exact bytes).
# The stretches are the engine code the law above is read from; the importer
# refuses unless every stretch is byte-identical (md5 over the gated ROM).
SITES = {
    "dir_read": (0x908F68, 18, "acd742745df1c904e1b4c468e0d97ef1"),
    "hdr_bound": (0x908F97, 13, "239d4ccc68771fe3e544859dd0259247"),
    "section_a": (0x909054, 61, "2c98d94b5974b98d65b4e2df2eb8e4cc"),
    "count_prefix": (0x909091, 67, "3dd33fbf3122f59d36e7956372e6e0d1"),
    "stream_chain": (0x9090D4, 211, "ca9d4c3e110c12b7b384c22958daa96b"),
    "prefix_sum": (0x908E85, 15, "5feaa1d491456da9fd4d71abcc5e42b8"),
    "list_call": (0x909274, 20, "b0958acb2c9f126548b56984a4d11f48"),
    "loader_loop": (0x909350, 46, "79abc141e885064fdac010c0ec32ece8"),
    "anim_list": (0x90A10F, 53, "4795492715585b1a304e513f2cc57290"),
    "loader_entry": (0x8CCC4F, 26, "5b704b397d7f7199743330e4fe3af9b8"),
    # port-027: the tile loader's halves and segment path, the palette writers, the PPU base
    "tile_segment": (0x8CCC6C, 272, "072d7bef401cf79b7a29a8d4aebf2ff6"),
    "tile_scheme_a_halves": (0x8CCD83, 90, "cad86691df7ba3d5dd2d227726ed2ebc"),
    "tile_run_store": (0x8CD023, 18, "b7ffd1e5a926505bc6658e1985e49140"),
    "intro_ppu_setup": (0x8EE09A, 27, "4daa84a449760280d093b0b04dc1ff5d"),
    "cgram_upload": (0x8085FA, 45, "7e0b33496a1581df688f2fe31a74b32f"),
    "intro_hud_pal": (0x8F86FC, 44, "79f59b4fe4ff94c266b1b9fb54ad2ad5"),
    "fill_writer": (0x90CBCD, 39, "88855d9ec50d5d501ed4bdaa7eec9bac"),
    "zone_pal_call": (0x909082, 15, "0eee7e2ef15add3e33207c38a96f387c"),
    "zone_pal_loader": (0x90D043, 132, "33dfeddc1ee86c4f1a2d48b3d0f213a7"),
    "obj_pal_loader": (0x90CC1F, 109, "a12045144509655a6732db2d54853987"),
    "obj_pal_copier": (0x90CF5D, 126, "e847288825daea46d2dfa9ba2f46b54f"),
    "obj_pal_upload": (0x90CFDB, 52, "a2a7a787a718fe14ba10e9a448ad105c"),
    "hud_pal_loader": (0x8CAFB4, 67, "ed3a2e1435f41ec310a66ff35df71e63"),
    "loader_call_demo": (0x8CDF82, 7, "5d89275077889673e7b8e25c46d65d0c"),
    "loader_call_intro": (0x8EE4C8, 4, "7be5af8a2f3daf1b2cdc3f05f2989f37"),
    "fmt7_identity_init": (0x8C9EFA, 52, "4d597884b468eed48b4c950bd751c1d1"),
}

# ------- run-time inputs: WRAM state the loader reads that no ROM site of THIS
# loader fixes. Every one is produced by the sibling character_palette module
# (its own opcode-checked sites over the character setup, the character boot,
# the event-VM word store and the loader's dp restore); the check prints each
# produced cell beside the oracle's WRAM at loader completion.
TILE_WORDS = 64


class ImportRefusal(Exception):
    """Named refusal of the importer (before any output is written)."""


def md5b(b):
    return hashlib.md5(b).hexdigest()


def md5_file(p):
    with open(p, "rb") as f:
        return md5b(f.read())


def fo(a):
    return a & 0x3FFFFF


def check_sites(rom):
    rows = []
    for name, (addr, n, want) in sorted(SITES.items()):
        got = rom[fo(addr):fo(addr) + n]
        if md5b(bytes(got)) != want:
            raise ImportRefusal("site %s (%06X): bytes differ from the law" % (name, addr))
        rows.append({"site": "%06X" % addr, "name": name, "bytes": n})
    return rows


def opnd(rom, site, off, opcode, n):
    """the n-byte operand at site+off whose opcode byte (at site+off-1) must be `opcode`."""
    a = fo(SITES[site][0]) + off
    if rom[a - 1] != opcode:
        raise ImportRefusal("site %s +%X: opcode %02X is not %02X" % (site, off - 1, rom[a - 1], opcode))
    v = 0
    for i in range(n):
        v |= rom[a + i] << (8 * i)
    return v


# ------- banked modules (imported unmodified)
def import_banked(re_pin):
    if not re_pin:
        raise ImportRefusal("--re-pin (soe-re pin export root) is required")
    tools = os.path.join(re_pin, "tools")
    for m in ("rom_gate.py", "zone_fmt7_decode.py", "title_decoder_bind.py", "decomp_probe.py"):
        if not os.path.isfile(os.path.join(tools, m)):
            raise ImportRefusal("tools/%s not found under pin %s" % (m, re_pin))
    if tools not in sys.path:
        sys.path.insert(0, tools)
    codec_tools = os.path.join(os.path.dirname(os.path.abspath(__file__)), "romkit", "tools")
    import rom_gate              # noqa: E402
    import zone_fmt7_decode      # noqa: E402
    import title_decoder_bind    # noqa: E402
    # Load by absolute path, not sys.path or a cached module from a re-pin.
    codecs = {}
    for name in ("fmt3", "table"):
        path = os.path.join(codec_tools, name + ".py")
        spec = importlib.util.spec_from_file_location("romkit_" + name, path)
        assert spec and spec.loader, "romkit codec not loadable: " + path
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        codecs[name] = mod
    fmt3, table = codecs["fmt3"], codecs["table"]
    mods = {"rom_gate": rom_gate, "fmt7": zone_fmt7_decode, "tdb": title_decoder_bind,
            "fmt3": fmt3, "table": table}
    paths = {"rom_gate.py": os.path.join(tools, "rom_gate.py"),
             "zone_fmt7_decode.py": os.path.join(tools, "zone_fmt7_decode.py"),
             "title_decoder_bind.py": os.path.join(tools, "title_decoder_bind.py"),
             "decomp_probe.py": os.path.join(tools, "decomp_probe.py"),
             # Historical provenance keys stay stable; bytes now live in romkit.
             "staging/fmt3.py": os.path.join(codec_tools, "fmt3.py"),
             "staging/table.py": os.path.join(codec_tools, "table.py")}
    return mods, paths


# ------- the block walk
def operand24(rom, addr):
    return rom[fo(addr)] | rom[fo(addr) + 1] << 8 | rom[fo(addr) + 2] << 16


def directory_entry(rom, zone, zone_shift=0):
    """block pointer of `zone` (zone_shift: the check's off-by-one negative only)."""
    dir_base = operand24(rom, SITES["dir_read"][0] + 7)       # lda $A0FDE5,x
    if operand24(rom, SITES["dir_read"][0] + 13) != dir_base + 1:
        raise ImportRefusal("directory bank read is not one byte past the low read")
    z = zone + zone_shift
    if z < 0 or (dir_base & 0xFFFF) + 4 * z + 3 > 0xFFFF:
        raise ImportRefusal("zone %d is outside the directory bank" % zone)
    ent = fo(dir_base) + 4 * z
    block = rom[ent] | rom[ent + 1] << 8 | rom[ent + 2] << 16
    bank, off = block >> 16, block & 0xFFFF
    if not (bank >= 0xC0 or (0x80 <= bank < 0xC0 and off >= 0x8000)):
        raise ImportRefusal("zone %d: directory entry %06X is not a ROM block" % (zone, block))
    return dir_base, block


def block_walk(rom, zone, zone_shift=0):
    dir_base, block = directory_entry(rom, zone, zone_shift)
    bo = fo(block)
    B = lambda o: rom[bo + o]
    W = lambda o: rom[bo + o] | rom[bo + o + 1] << 8
    c = {}
    c["0F48"] = 2 * B(2)
    y15 = 15 + W(13)
    c["0F9E"] = y15 + 2 + W(y15)
    c["0FA0"] = c["0F9E"] + 2 * B(c["0F9E"]) + 1
    n_entries = B(c["0FA0"])
    c["0FA2"] = c["0FA0"] + 1 + 3 * n_entries + 2
    p1 = c["0FA2"] + W(c["0FA2"] - 2)
    c["P1"] = p1
    c["106E"] = B(p1)                                          # anim slot bound
    c["anim_table"] = (block & 0xFF0000) | ((block + p1 + 3) & 0xFFFF)
    y = p1 + 3 + W(p1 + 1)
    b3 = B(y)
    c["0FA4"] = y + 1
    y3 = 2 * b3 + c["0FA4"] + (b3 >> 7)
    c["0FA6"] = y3 + 2
    y4 = c["0FA6"] + W(y3)
    c["0FC8"] = y4 + 2
    c["0FA8"] = y4 + W(y4) + 4
    c["0FC6"] = B(c["0FC8"])
    c["0FAC"] = (W(c["0FA8"] + 1) // 3) << 2
    c["0FAA"] = W(c["0FA6"] + 1)
    c["alpha_count"] = W(c["0FA2"] + 1) >> 1
    c["entries"] = n_entries
    return {"dir_base": dir_base, "block": block, "cells": c, "zone": zone}


def fmt7_init_lsr(rom):
    """the LSR count between LDA $0FAC and TAY in the identity init (8C:9F0B..9F11)."""
    S = "fmt7_identity_init"
    if opnd(rom, S, 0x12, 0xAD, 2) != 0x0FAC:
        raise ImportRefusal("identity init does not load $0FAC")
    a = fo(SITES[S][0]) + 0x14
    k = 0
    while rom[a + k] == 0x4A:
        k += 1
    if rom[a + k] != 0xA8:
        raise ImportRefusal("identity init counter is not LSR* TAY")
    return k


def decode_world(rom, mods, walk, y_init_shift=0, table_shift=0, mutate=None):
    """grid + record table as the $7F image (importer-internal SNES layout).
    y_init_shift / table_shift / mutate exist for the check's negatives and
    mutation control only; the CLI never sets them."""
    c = walk["cells"]
    block = walk["block"]
    bank = block >> 16
    beta = (block + c["0FA6"]) & 0xFFFF
    gamma = (block + c["0FA8"]) & 0xFFFF
    span = c["0FA8"] - c["0FA6"]
    f7 = mods["fmt7"]
    header = f7.rom_bank_read(rom, bank, beta, 3)
    if header[0] != 7:
        raise ImportRefusal("grid stream header is not format 7")
    stream = f7.rom_bank_read(rom, bank, beta + 3, span - 3)
    mem = bytearray(0x10000)
    y_init = (c["0FAC"] >> fmt7_init_lsr(rom)) << y_init_shift
    m = f7.Fmt7(mem, stream, c["0FAA"], c["0F48"], y_init, c["0FC6"])
    m.run()
    grid = bytes(mem[0:c["0FAA"]])
    gfo = fo((bank << 16) | gamma)
    if rom[gfo] != 3:
        raise ImportRefusal("record-table stream header is not format 3")
    res = mods["fmt3"].decode_stream(rom[gfo:])
    payload = bytes(res.out)
    tb = bytes(mods["table"].build_table(payload)[0])
    if table_shift:
        tb = tb[8 * table_shift:] + bytes(8 * table_shift)
    world = bytearray(0x10000)
    world[0:len(grid)] = grid
    world[c["0FAA"]:c["0FAA"] + len(tb)] = tb
    if mutate is not None:
        off, val = mutate
        world[off] = val & 0xFF
        world[off + 1] = val >> 8 & 0xFF
    return grid, tb, world


def map_words(walk, world, bg2_offset=2):
    """per layer list of rows of 16-bit map words (SNES layout, importer-internal)."""
    c = walk["cells"]
    width = c["0F48"] // 2
    height = c["0FAA"] // c["0F48"]
    W = lambda a: world[a] | world[a + 1] << 8
    layers = [[], []]
    gs = []
    for ty in range(height):
        r1, r2, rg = [], [], []
        for tx in range(width):
            g = W(2 * tx + c["0F48"] * ty)
            r1.append(W(g))
            r2.append(W(g + bg2_offset))
            rg.append(g)
        layers[0].append(r1)
        layers[1].append(r2)
        gs.append(rg)
    return width, height, layers, gs


def native_cell(e):
    return {"tile": e & 0x3FF, "palette": e >> 10 & 7, "priority": e >> 13 & 1,
            "hflip": e >> 14 & 1, "vflip": e >> 15 & 1}


# ------- tile set
def loader_list(rom, walk, mods):
    c = walk["cells"]
    block = walk["block"]
    alpha = fo((block & 0xFF0000) | ((block + c["0FA2"]) & 0xFFFF))
    if rom[alpha] != 3:
        raise ImportRefusal("ALPHA stream header is not format 3")
    dec = bytes(mods["fmt3"].decode_stream(rom[alpha:]).out)
    n = c["alpha_count"]
    if len(dec) < 2 * n:
        raise ImportRefusal("ALPHA decode shorter than its count")
    slots, s = [], 0
    for i in range(n):
        s = (s + (dec[2 * i] | dec[2 * i + 1] << 8)) & 0xFFFF
        slots.append(s)
    tab = fo(c["anim_table"])
    anim = []
    for x in range(c["106E"]):
        grp = rom[tab + 4 * x + 2] | rom[tab + 4 * x + 3] << 8
        anim.append(rom[tab + grp + 1] | rom[tab + grp + 2] << 8)
    return slots, anim


def tile_law(rom):
    """the loader's VRAM placement constants, read from their sites."""
    start = opnd(rom, "list_call", 0x0B, 0xA9, 2)                  # 90:927E LDA #$2000 -> dp $2E
    half = opnd(rom, "tile_scheme_a_halves", 0x49, 0x09, 2)        # 8C:CDCB ORA #$0100
    half_n = opnd(rom, "tile_scheme_a_halves", 0x52, 0xA2, 2) + 1  # 8C:CDD4 LDX #$001F -> 32 words
    for off in (0x9B, 0x101):                                      # 8C:CD07 / 8C:CD6D INC $2F
        if opnd(rom, "tile_segment", off + 1, 0xE6, 1) != 0x2F:
            raise ImportRefusal("tile loader half step is not INC $2F")
    step = opnd(rom, "loader_loop", 0x18, 0xE9, 2)                 # 90:9367 SBC #$00E0
    bit = opnd(rom, "loader_loop", 0x1B, 0x89, 2)                  # 90:936A BIT #$0100
    add = opnd(rom, "loader_loop", 0x21, 0x69, 2)                  # 90:9370 ADC #$0100
    seg_fill_word = rom[fo(SITES["tile_run_store"][0])] | rom[fo(SITES["tile_run_store"][0]) + 1] << 8
    if opnd(rom, "tile_segment", 0x50, 0xA2, 2) != SITES["tile_run_store"][0] & 0xFFFF:   # 8C:CCBB LDX #$D023
        raise ImportRefusal("segment fill source is not the run-store word")
    nba = opnd(rom, "intro_ppu_setup", 0x17, 0xA9, 1)              # 8E:E0B0 LDA #$22 -> BG12NBA
    if opnd(rom, "intro_ppu_setup", 0x19, 0x8D, 2) != 0x210B:
        raise ImportRefusal("intro PPU setup does not store BG12NBA")
    return {"start": start, "half": half, "half_words": half_n, "step": step, "bit": bit, "add": add,
            "seg_fill_word": seg_fill_word, "chr_base": (nba & 0x0F) << 12, "bg12nba": nba}


def segment_decode(rom, p, fill_word):
    """the segment path (header bit 6, bit 7 clear) of 8C:CC83..CD7C -> 64 words."""
    h = rom[p]
    if h & 0xC0 != 0x40:
        raise ImportRefusal("segment header class")
    n_raw = (h & 0x3F) + 1
    b = rom[p + 1]
    if b & 0x80:
        raise ImportRefusal("segment run-fill branch (second byte %02X) not transcribed" % b)
    raw = [rom[p + 2 + 2 * i] | rom[p + 3 + 2 * i] << 8 for i in range(n_raw)]
    words = [fill_word] * b + raw
    if len(words) > TILE_WORDS:
        raise ImportRefusal("segment longer than a tile")
    words += [raw[-1]] * (TILE_WORDS - len(words))
    return struct.pack("<64H", *words), 2 + 2 * n_raw


def tile_vram(rom, mods, slots, law=None):
    """VRAM word image $0000..$7FFF of the loader calls (importer-internal) + per-call rows."""
    law = law or tile_law(rom)
    ef = operand24(rom, SITES["loader_entry"][0] + 13)        # lda $EF0000,x
    vram = [0] * 0x8000
    rows = []
    dest = law["start"]
    hw = law["half_words"]
    for i, a in enumerate(slots):
        o = fo(ef) + 3 * a
        p = rom[o] | rom[o + 1] << 8 | rom[o + 2] << 16
        if rom[fo(p)] & 0xC0 == 0x40:
            data, used = segment_decode(rom, fo(p), law["seg_fill_word"])
            name = "segment"
        else:
            name, data, used = mods["tdb"].decode_stream(rom, fo(p))
        if data is None:
            raise ImportRefusal("slot %04X stream %06X not decodable (%s)" % (a, p, used))
        if dest & law["half"]:
            raise ImportRefusal("call %d dest %04X has the half bit set" % (i, dest))
        words = struct.unpack("<64H", data[:128])
        second = dest | law["half"]
        for k in range(hw):
            vram[dest + k] = words[k]
            vram[second + k] = words[hw + k]
        rows.append({"i": i, "slot": a, "src": "%06X" % p, "decoder": name, "dest": dest})
        nxt = (second - law["step"]) & 0xFFFF
        if nxt & law["bit"]:
            nxt = (nxt + law["add"]) & 0xFFFF
        dest = nxt
    return vram, rows


def atlas_from_vram(vram, base=0x2000, ntiles=1024):
    tiles = []
    for t in range(ntiles):
        w = vram[base + 16 * t: base + 16 * t + 16]
        b = b"".join(struct.pack("<H", x) for x in w)
        px = []
        for r in range(8):
            p0, p1, p2, p3 = b[2 * r], b[2 * r + 1], b[16 + 2 * r], b[16 + 2 * r + 1]
            for col in range(8):
                s = 7 - col
                px.append((p0 >> s & 1) | (p1 >> s & 1) << 1 | (p2 >> s & 1) << 2 | (p3 >> s & 1) << 3)
        tiles.append(px)
    return tiles


def write_png_gray(path, w, h, pix):
    raw = b"".join(b"\x00" + bytes(pix[y * w:(y + 1) * w]) for y in range(h))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(png)


def atlas_pixels(tiles, per_row=16):
    rows = len(tiles) // per_row
    w, h = 8 * per_row, 8 * rows
    pix = [0] * (w * h)
    for t, px in enumerate(tiles):
        tx, ty = t % per_row, t // per_row
        for r in range(8):
            for col in range(8):
                pix[(8 * ty + r) * w + 8 * tx + col] = px[8 * r + col]
    return w, h, pix


# ------- palette (the CGRAM writes, in order)
def rom_bytes(rom, addr, n):
    a = fo(addr)
    return bytes(rom[a:a + n])


def upload_site(rom, site, off):
    """one `LDA #lo; STA $26; LDA #bank; STA $28; LDA #col; STA $2E; LDX #n; JSL 80:85FA` block."""
    lo = opnd(rom, site, off + 1, 0xA9, 2)
    bank = opnd(rom, site, off + 6, 0xA9, 2)
    col = opnd(rom, site, off + 11, 0xA9, 2)
    n = opnd(rom, site, off + 16, 0xA2, 2)
    if opnd(rom, site, off + 19, 0x22, 3) != SITES["cgram_upload"][0]:
        raise ImportRefusal("site %s +%X: not a CGRAM upload call" % (site, off))
    return (bank << 16) | lo, col, n


def zone_records(rom, walk, start, record_shift=0):
    """90:D043: (record words, staged bytes, upload byte count)."""
    S = "zone_pal_loader"
    if opnd(rom, S, 1, 0xAF, 3) != 0x7E2437:
        raise ImportRefusal("zone palette start cell is not $7E:2437")
    cap_cmp = opnd(rom, S, 0x18, 0xC9, 2)
    cap_val = opnd(rom, S, 0x1D, 0xA9, 2)
    staging = opnd(rom, S, 0x2A, 0xA9, 2)
    base = opnd(rom, S, 0x46, 0x69, 2)
    size = opnd(rom, S, 0x4C, 0xA9, 2)
    bank = opnd(rom, S, 0x5A, 0xA9, 1)
    col = opnd(rom, S, 0x7A, 0xA9, 2)
    bo = fo(walk["block"])
    y0 = walk["cells"]["0F9E"]
    n = rom[bo + y0]
    k = n - start
    if k <= 0:
        return {"n": n, "k": 0, "words": [], "colour": col, "bytes": b"", "staging": staging, "beyond": None}
    if k >= cap_cmp:
        k = cap_val
    y = 2 * start + 1 + y0
    words, staged = [], b""
    for i in range(k):
        w = rom[bo + y] | rom[bo + y + 1] << 8
        y += 2
        w = (w + record_shift) & 0xFFFF
        src = (((w << 5) & 0xFFFF) + base + (w >> 11 & 1)) & 0xFFFF
        words.append(w)
        staged += rom_bytes(rom, (bank << 16) | src, size)
    up = 2 * 16 * n                                     # Y = n*16, X = 2*Y bytes
    # an upload longer than the staged records (n > 7) ships the WRAM after the staging
    # ($7E:61A7 + 32k..): run-time state, listed as undetermined colours, never invented
    beyond = None
    if up > len(staged):
        beyond = {"colour": col + len(staged) // 2, "words": (up - len(staged)) // 2,
                  "wram": "7E%04X" % (staging + len(staged))}
    return {"n": n, "k": k, "words": words, "colour": col, "bytes": staged[:up], "staging": staging,
            "beyond": beyond}


def palette_law(rom, walk, zone, record_shift=0):
    """the 256 CGRAM words at loader completion + the write rows (colour, words, source).

    The run-time cells come from cp.runtime_cells(rom, zone) — the character
    setup's produced record words, the unwritten cells' zeros and the loader's
    own direct page. A zone without a produced character state is refused by
    name (never a captured constant)."""
    cells, prov = cp.runtime_cells(rom, zone)
    if cells["0A2F"] is None:
        raise ImportRefusal("zone %d: no produced character state (not on the demo law)" % zone)
    cg = bytearray(512)
    rows = []

    def put(col, data, label):
        cg[2 * col:2 * col + len(data)] = data
        rows.append({"colour": col, "words": len(data) // 2, "source": label})

    # the intro HUD uploads (8F:86FC), written before the loader runs
    for off in (0x00, 0x16):
        src, col, n = upload_site(rom, "intro_hud_pal", off)
        put(col, rom_bytes(rom, src, n), "8F:%04X %06X" % ((SITES["intro_hud_pal"][0] + off) & 0xFFFF, src))
    # the fill (90:CBCD)
    S = "fill_writer"
    fsrc = opnd(rom, S, 3, 0xA9, 2) | opnd(rom, S, 9, 0xA2, 1) << 16
    fcol = opnd(rom, S, 0x0E, 0xA2, 1)
    bbus = opnd(rom, S, 0x13, 0xA2, 1)
    fn = opnd(rom, S, 0x18, 0xA9, 2)
    ctrl = opnd(rom, S, 0x1E, 0xA2, 1)
    if bbus != 0x22 or not ctrl & 0x08 or ctrl & 0x07:
        raise ImportRefusal("fill writer is not a fixed-source CGRAM DMA")
    put(fcol, bytes([rom[fo(fsrc)]]) * fn, "90:CBCD fixed %06X" % fsrc)
    # the zone's records (90:D043), from the produced palette start $2437
    zr = zone_records(rom, walk, cells["2437"], record_shift)
    if zr["bytes"]:
        put(zr["colour"], zr["bytes"], "90:D043 $9D records %s" % ",".join("%03X" % w for w in zr["words"]))
    undetermined = []
    if zr["beyond"]:
        undetermined.append(dict(zr["beyond"], source="90:D043 upload past the staged records"))
    # the objects (90:CC1F -> 90:CF5D -> 90:CFDB), the produced record words
    O = "obj_pal_loader"
    U = "obj_pal_upload"
    first_count = opnd(rom, U, 3, 0xA0, 2)
    first, count = first_count >> 8, first_count & 0xFF
    obase = opnd(rom, U, 0x24, 0x69, 2)
    obank = opnd(rom, U, 0x1B, 0xA9, 2)
    for cell_off, slot_off in ((0x34, 0x37), (0x41, 0x44)):
        cell = opnd(rom, O, cell_off, 0xAD, 2)
        slot = opnd(rom, O, slot_off, 0xA2, 2)
        col = 8 * slot + obase + first
        rec = cells["%04X" % cell]
        put(col, rom_bytes(rom, (obank << 16) | (rec + 2 * first), 2 * count),
            "90:CF5D record %02X:%04X (WRAM $%04X)" % (obank, rec, cell))
    wcell = opnd(rom, O, 0x4E, 0xAD, 2)
    wcol = opnd(rom, O, 0x5E, 0xA9, 2)
    put(wcol, struct.pack("<H", cells["%04X" % wcell]), "90:CC6C WRAM $%04X" % wcell)
    # the HUD (8C:AFB4, 8C:AFDD), the produced style index $0B17
    H = "hud_pal_loader"
    lo = opnd(rom, H, 3, 0xA9, 2)
    bank = opnd(rom, H, 8, 0xA9, 2)
    col = opnd(rom, H, 0x0D, 0xA9, 2)
    n = opnd(rom, H, 0x12, 0xA2, 2)
    put(col, rom_bytes(rom, (bank << 16) | lo, n), "8C:AFB4 %02X:%04X" % (bank, lo))
    if opnd(rom, H, 0x2A, 0xAE, 2) != 0x0B17:
        raise ImportRefusal("HUD style cell is not $0B17")
    tab = opnd(rom, H, 0x2D, 0xBF, 3)
    x = cells["0B17"]
    lo2 = rom[fo(tab + x)] | rom[fo(tab + x) + 1] << 8
    bank2 = opnd(rom, H, 0x33, 0xA9, 2)
    col2 = opnd(rom, H, 0x38, 0xA9, 2)
    n2 = opnd(rom, H, 0x3D, 0xA2, 2)
    put(col2, rom_bytes(rom, (bank2 << 16) | lo2, n2), "8C:AFDD %02X:%04X" % (bank2, lo2))
    rt = {"cells": cells, "provenance": prov}
    return bytes(cg), rows, zr, undetermined, rt


def build(rom, mods, zone, zone_shift=0, record_shift=0):
    site_rows = check_sites(rom) + cp.check_sites(rom)
    walk = block_walk(rom, zone, zone_shift)
    grid, tb, world = decode_world(rom, mods, walk)
    width, height, layers, gs = map_words(walk, world)
    if width * height == 0:
        raise ImportRefusal("zone %d: world %dx%d outside the loader's bounds" % (zone, width, height))
    slots, anim = loader_list(rom, walk, mods)
    law = tile_law(rom)
    if law["chr_base"] != law["start"]:
        raise ImportRefusal("BG12NBA base %04X is not the loader's list start %04X" % (law["chr_base"], law["start"]))
    vram, calls = tile_vram(rom, mods, slots + anim, law)
    tiles = atlas_from_vram(vram, law["chr_base"])
    cg, pal_rows, zr, undetermined, rt = palette_law(rom, walk, zone, record_shift)
    palette = [cg[2 * i] | cg[2 * i + 1] << 8 for i in range(256)]
    world_native = {
        "zone": zone, "width": width, "height": height, "tile_px": 16,
        "tile16": "atlas tiles n, n+1, n+16, n+17 (left, right, below-left, below-right before flips)",
        "layers": [{"name": "bg1", "cells": [[native_cell(e) for e in row] for row in layers[0]]},
                   {"name": "bg2", "cells": [[native_cell(e) for e in row] for row in layers[1]]}],
    }
    c = walk["cells"]
    info = {
        "sites": site_rows,
        "directory": {"base": "%06X" % walk["dir_base"], "zone": zone, "block": "%06X" % walk["block"]},
        "block_cells": {k: c[k] for k in sorted(c) if k != "anim_table"},
        "anim_table": "%06X" % c["anim_table"],
        "decoder_parameters": {
            "base_0FAA": {"value": c["0FAA"], "site": "90:918D-918F W($0FA6+1), grid header dest word"},
            "y_init_0FAC": {"value": c["0FAC"], "site": "90:915F-9175 (W($0FA8+1)//3)<<2"},
            "fmt7_y_init": {"value": c["0FAC"] >> fmt7_init_lsr(rom), "site": "8C:9F0B-9F11 $0FAC >> LSR count"},
            "bound_0F48": {"value": c["0F48"], "site": "90:8F97-8FA3 2*B(2)"},
            "p0e_0FC6": {"value": c["0FC6"], "site": "90:914D-9157 B($0FC8)"},
        },
        "tile_law": {k: v for k, v in sorted(law.items())},
        "palette_writes": pal_rows,
        "runtime_inputs": rt,
        "zone_palette": {"n": zr["n"], "staged": zr["k"], "words": zr["words"], "colour": zr["colour"]},
        "palette_undetermined": undetermined,
        "counts": {"grid_bytes": len(grid), "table_bytes": len(tb), "width": width, "height": height,
                   "cells_per_layer": width * height, "loader_calls": len(calls),
                   "list1_slots": len(slots), "list2_anim_slots": len(anim),
                   "decoders": {d: sum(1 for r in calls if r["decoder"] == d)
                                for d in sorted(set(r["decoder"] for r in calls))},
                   "atlas_tiles": len(tiles), "palette_colours": len(palette),
                   "distinct_records_used": len(set(g for row in gs for g in row))},
        "loader_calls": calls,
    }
    return world_native, tiles, palette, info


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", required=True)
    ap.add_argument("--re-pin", required=True, help="soe-re pin export root (banked tools)")
    ap.add_argument("--zone", type=int, default=97)
    ap.add_argument("--out", required=True, help="generated native resources dir (private)")
    args = ap.parse_args(argv)
    try:
        mods, paths = import_banked(args.re_pin)
    except ImportRefusal as e:
        sys.stderr.write("REFUSED: %s\n" % e)
        return 2
    RG = mods["rom_gate"]
    try:
        rom, rev, rom_md5 = RG.gate_file(args.rom)[:3]
    except RG.RomGateRefusal as e:
        sys.stderr.write("%s: %s\n" % (RG.REFUSAL_PREFIX, e))
        return 2
    try:
        world_native, tiles, palette, info = build(rom, mods, args.zone)
    except ImportRefusal as e:
        sys.stderr.write("%s: %s\n" % (RG.REFUSAL_PREFIX, e))
        return 2
    os.makedirs(args.out, exist_ok=True)
    pw = os.path.join(args.out, "world.json")
    with open(pw, "w") as f:
        json.dump(world_native, f, sort_keys=True, separators=(",", ":"))
    w, h, pix = atlas_pixels(tiles)
    pa = os.path.join(args.out, "atlas.png")
    write_png_gray(pa, w, h, pix)
    pp = os.path.join(args.out, "palette.json")
    with open(pp, "w") as f:
        json.dump({"format": "15-bit BGR word per colour (bits 0-4 red, 5-9 green, 10-14 blue)",
                   "colours": palette}, f, sort_keys=True)
    man = {
        "mission": "port-005/port-027 zone world (zone %d)" % args.zone,
        "rom": {"md5": rom_md5, "revision": rev},
        "tools": {k: md5_file(v) for k, v in sorted(paths.items())},
        "importer_md5": md5_file(os.path.abspath(__file__)),
        "character_palette_md5": md5_file(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                       "character_palette.py")),
        "site_count": len(SITES) + len(cp.SITES),
        "native_resources": {"world.json": md5_file(pw), "atlas.png": md5_file(pa),
                             "palette.json": md5_file(pp)},
        "atlas": {"tiles": len(tiles), "per_row": 16, "tile_px": 8, "pixel": "palette index 0..15"},
    }
    man.update(info)
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK:", args.out)
    rtc = info["runtime_inputs"]["cells"]
    print("sites", len(SITES) + len(cp.SITES), "checked; runtime inputs",
          ",".join("%s=%04X" % (k, rtc[k]) for k in sorted(rtc)),
          "; cells/layer", info["counts"]["cells_per_layer"], "; loader calls",
          info["counts"]["loader_calls"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
