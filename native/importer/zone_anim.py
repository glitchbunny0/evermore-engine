#!/usr/bin/env python3
"""zone_anim.py — the zone tile animation system's resource (port-004/006, rebuilt by port-029).

Reads, behind the shared ROM gate, everything the engine's animation system (native/engine/anim/zone_anim.gd)
needs for every zone the demo shows, as native data. No capture-sourced value: the per-zone inputs come from
the zone records the zone loader reads (native/importer/import_zone.py's block walk and tile-loader law, used
unmodified), every engine constant from an opcode-checked ROM site.

The system (transcribed in the engine; the sites below are the law):

  Zone load   the zone-stream parser stores the slot bound $7E:106E = B(P1) (90:9107..910D) and the table
              pointer dp [$A7] = block bank : block + P1 + 3 (90:9110..911B) — import_zone.block_walk's
              cells "106E" / "anim_table". After the tile loader's first list (90:9274..9284, the loader
              loop 90:9350 over the zone's list-1 slots from the list start word at 90:927E), the setup
              90:A0B7 runs (called at 90:9288): tile base $7E:1070 = ((d>>5)&7) | ((d>>6)&$FFF8) of the
              loader's exit d = dp $2E; per slot X below the bound: timer $5018+X = index $4FE6+X = 0 (TDC on
              the loader's direct page 0) and enable $504A+X = $FF; the id table $507D (the slot offset 4X of
              each slot whose id byte differs from the previous one, $FFFF-terminated); enable[bound] = $FF.
  Driver      90:A1B9, once per frame-logic pass (its one call site 90:9846 in the pass routine 90:983E):
              walk X = 0..: enable 0 skips the slot (before the bound test); X == bound ends; the 8-bit timer
              decrements and the slot is due when it goes negative; a due slot advances its index (wrapping at
              the count byte table[4X+1]), reloads the timer with the record's duration byte plus the negative
              timer, counts a finite enable down, and enqueues two transfers (80:8650) of 64 bytes from the
              record's source (the $EF:0000 pointer entry of the record's word w, word + 1) and source + $40 to
              dest = ((t<<5)&$E0)|((t<<6)&$FE00), t = X + base, and dest | $0100. At most the immediate at
              90:A1BF slots fire per call; after the last one the deferral tail 90:A278 decrements the remaining
              slots' timers without firing.
  Retarget    90:A2A7 (the event VM's op 62, 8C:E3D0: id byte, word a, word c): the first id-table slot
              whose id byte matches, then every following slot with that id: index/timer/enable reset by a
              (a = $FF keeps them), enable from c.

Native output (--out, a private/generated directory, never committed):
  zone_anim.json   law (site constants), chr (the native tile mapping), zones (per zone: the setup inputs
                   from its zone record, the slot headers and frame records at the table), atlas
  atlas.png        the transfer sources as native atlas tiles (one grayscale palette index per pixel, SNES
                   4bpp planes; one 16x8 strip cell per distinct transfer source of every zone)
  manifest.json    provenance: gate row, site table, counts
"""
import argparse
import hashlib
import json
import os
import struct
import sys
import zlib

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import import_zone as IZ  # noqa: E402  port-027's zone importer: the zone records, used unmodified

SCHEMA = "zone-anim/2"
ZONES_DEFAULT = (97, 24, 10, 25, 26, 16, 84)

# ------- law sites: name -> (address, length, md5 of the exact bytes). The engine bytes at these addresses
# ARE the law; the importer refuses unless every stretch is byte-identical (md5 over the gated ROM; no ROM
# byte is written here, the same form as import_zone.py's table).
SITES = {
    # the driver 90:A1B9
    "budget_imm": (0x90A1BF, 3, "c962358c908ec672dec839796f1f9e20"),  # lda #$000A : sta $02 (fires/call)
    "walk_start": (0x90A1C4, 3, "09c895a91871a582b7b20b5cebb1e72b"),  # ldx #$ffff
    "a8_sep": (0x90A1C7, 2, "06cfc54dd36323b71dcb4b9a3a85292b"),
    "slot_enable": (0x90A1CA, 3, "111f39d4c4839699380c4760af86c82a"),  # lda $504a,x
    "slot_skip": (0x90A1CD, 2, "c628ccc82f83707e5531fea896393da6"),  # beq (enable 0 -> skip)
    "bound_test": (0x90A1CF, 3, "9029148b19b14fc7b1075df8061e7ec9"),  # cpx $106e (the bound cell)
    "slot_timer": (0x90A1D4, 3, "232266524c51b040f15cec2a21f91384"),  # dec $5018,x
    "slot_wait": (0x90A1D7, 2, "947c17bc10056a1128b4bc02094151b6"),  # bpl (not due yet)
    "count_read": (0x90A1E7, 2, "757c5ec79bdfaf37984ded4fba880138"),  # lda [$a7],y : sta $12
    "idx_cell": (0x90A1EB, 3, "e4172528dc027ef47d01b0e948f11548"),  # lda $4fe6,x
    "idx_wrap": (0x90A1EE, 6, "aa16086818d458e495e7a0cfa88aef3b"),  # inc a : cmp $12 : bne : tdc
    "a16_rep": (0x90A1F7, 2, "23fddacc26aff9934b1ba467f461864d"),
    "rec_offset": (0x90A1FE, 7, "223c403a448d5720fb9ae0e194e594ea"),  # asl : adc $12 : iny : adc [$a7],y : tay (group + 3*idx)
    "timer_reload": (0x90A205, 10, "a28cd63920fa89d9bb810241d6b9f290"),  # lda [$a7],y : adc $5018,x : sta $5018,x
    "enable_count": (0x90A20F, 11, "99d5b1c8ad70bd03357c28aac355e319"),  # finite enable counts down per fire
    "dest_rep": (0x90A21B, 2, "c1591878cfc049b6f1b6bef2622dcc3c"),  # rep #$31 (carry cleared)
    "dest_txa": (0x90A21D, 1, "1d948537445132ebf746bd33d5494b70"),
    "dest_base": (0x90A21E, 3, "a7dd520ca9d27303ce0b4d513eb49d7b"),  # adc $1070 (the tile-base cell)
    "dest_asl5": (0x90A221, 5, "cc9067c2ee470dc248b14b194209a34e"),
    "dest_and_e0": (0x90A228, 3, "cf8729da8c34c23726869e2090f50009"),
    "dest_sta": (0x90A22B, 2, "ea0fa4e2ac5ab0ffa8c2f419109348d7"),
    "dest_and_fe": (0x90A230, 3, "222e67c4ec8730b3bfe48619b8f2cf71"),
    "dest_tsb": (0x90A233, 2, "bbc29b542dab7d12343cebb9825271e9"),
    "w_x3": (0x90A236, 5, "ea8eb676353a5de1be3e2ad05732093a"),  # lda [$a7],y : asl : adc -> 3*w
    "w_tax": (0x90A23B, 1, "9fe0f7244a7da1d3f5b3d21f9b1e1ea8"),
    "ef_hi": (0x90A23C, 4, "bebf3923fa3f77538d2738f466755764"),  # lda $ef0001,x
    "ef_sta27": (0x90A240, 2, "5496acd76d94e3668ed390affa994547"),  # ($27/$28 = hi/bank)
    "ef_lo": (0x90A242, 4, "0d9145cbe440809a26df93cba6bb3fb9"),  # lda $ef0000,x
    "src_inc": (0x90A246, 1, "bebe43a13d6320b4c6751958bf5398a7"),  # inc a (source word + 1)
    "src_sta26": (0x90A247, 2, "286e0d35f034aeb9b7fd9500a55bec56"),
    "size_imm": (0x90A249, 3, "f02768a2770e08a697c6a790cf1693d5"),  # ldx #$0040 (64 B)
    "enqueue1": (0x90A24C, 4, "39cb049e94a923f0994196010c39f3d4"),  # jsl $808650
    "src_step": (0x90A252, 3, "f245cc7cf5b5805c2d14d1c09363e105"),  # adc #$0040 (2nd-half source)
    "dest_bit": (0x90A257, 3, "8d6119cf47ef4315fcaa4c628e5d6313"),  # lda #$0100
    "dest_tsb2": (0x90A25A, 2, "bbc29b542dab7d12343cebb9825271e9"),  # tsb $2e (2nd-half dest)
    "size_imm2": (0x90A25C, 3, "f02768a2770e08a697c6a790cf1693d5"),
    "enqueue2": (0x90A25F, 4, "39cb049e94a923f0994196010c39f3d4"),
    "budget_dec": (0x90A266, 2, "73052119b00fee8505506350dba86911"),  # dec $02
    "budget_beq": (0x90A268, 2, "4ccb0a7f745792551fd241da97ae4fce"),
    "loop_jmp": (0x90A26A, 3, "eec2c2d6eb2d672b272826ae897808cc"),  # jmp $a1c9 (walk head)
    "defer_tail": (0x90A278, 16, "0cad63d64795a0704e007f36c791dca5"),  # the tail: decrement, never fire
    "queue_carry": (0x8086A6, 5, "3feaa2de86294a1adec9f987c6d0983a"),  # txa : clc : adc #$0008 (the ring step; carry out 0)
    "ring_src": (0x808699, 3, "83244cae6ed107c10b30c9d099cddccc"),  # sta $0140,x (ring cell)
    "drain_vmadd": (0x8083EE, 3, "4b8f8d89d0b7d0be8e2d3f450e7502c3"),  # sty $2116 (VMADD = Y)
    "drain_trigger": (0x80840B, 3, "0e875fb3af9d96484d174805a753455f"),  # sta $420b
    "driver_call": (0x909846, 4, "d13a84d12821fbcec0a7e3e23d6bd420"),  # jsl $90a1b9 in the pass routine 90:983E
    # the zone load: parser part and the setup 90:A0B7
    "parser_bound": (0x909107, 9, "a5ccb7c8d5565ee52b5bd6959cc22b9c"),  # lda [$8b],y : iny : and #$ff : sta $106e
    "parser_ptr": (0x909110, 10, "50307ed6b90f91bd9ba32d5275a9ef6e"),  # lda $8c : sta $a8 : tya : clc : adc #2 : adc $8b..
    "parser_ptr_sta": (0x90911B, 2, "50718316d4b78fafee9ee9e2a2189e5c"),
    "setup_call": (0x909284, 8, "d69608acfc10095b8fed8dec15b59d9a"),  # jsl $909350 (list 1) : jsl $90a0b7 (the setup)
    "setup_base": (0x90A0C4, 22, "0731510156e067b45428cd21a9fec2e3"),
    "setup_ids": (0x90A0E5, 24, "a98833bcf0ec78ef3915607dbd232665"),
    "setup_slot": (0x90A100, 13, "b897e352c4b9dd31b3307b30f6df7202"),
    "setup_term": (0x90A123, 16, "11fca1c640e8c275f6f1e71abf36cdfd"),
    # the retarget 90:A2A7 and its caller, the VM's op 62
    "rt_search": (0x90A2A7, 26, "fb93a036ab8108e0f07c03dd8c90f2bf"),
    "rt_slot": (0x90A2C1, 22, "7e8ce358b0429b661fab99839198ea3f"),
    "rt_index": (0x90A2D7, 24, "e4eb981a4985241cffc811b161fd668b"),
    "rt_reset": (0x90A2EF, 11, "86d9c723c69a3e317b824514bb1a4eb9"),
    "rt_enable": (0x90A2FA, 43, "48dc589397fb8edc0b0cc463e64a817c"),
    "op62": (0x8CE3D0, 29, "ddce5790150790c9a9236549025679c3"),
}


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
        got = bytes(rom[fo(addr):fo(addr) + n])
        if md5b(got) != want:
            raise ImportRefusal("site %s (%06X): bytes differ from the law" % (name, addr))
        rows.append({"site": "%06X" % addr, "name": name, "bytes": n, "md5": want})
    return rows


def imm16(rom, addr):
    return rom[fo(addr) + 1] | rom[fo(addr) + 2] << 8


def operand24(rom, addr):
    return rom[fo(addr) + 1] | rom[fo(addr) + 2] << 8 | rom[fo(addr) + 3] << 16


def rb(rom, a):
    return rom[fo(a & 0xFFFFFF)]


def rw(rom, a):
    return rb(rom, a) | rb(rom, a + 1) << 8


def loader_exit(rom, walk, law):
    """dp $2E after the tile loader's first list (90:9274..9284): the list start word (90:927E), stepped by
    the loader loop's law (90:9364..9373, import_zone.tile_law) once per list-1 slot."""
    dest = law["start"]
    for _ in range(walk["cells"]["alpha_count"]):
        nxt = ((dest | law["half"]) - law["step"]) & 0xFFFF
        if nxt & law["bit"]:
            nxt = (nxt + law["add"]) & 0xFFFF
        dest = nxt
    return dest


def ef_source(rom, ef_base, w):
    """the source of record word w: the $EF entry at 3w (16-bit index), word + 1 in its bank"""
    x = (3 * w) & 0xFFFF
    e = (ef_base & 0xFF0000) | ((ef_base + x) & 0xFFFF)
    lo, hi, bk = rb(rom, e), rb(rom, e + 1), rb(rom, e + 2)
    return (((lo | hi << 8) + 1) & 0xFFFF) | bk << 16


def read_zone(rom, zone, ef_base, law, chr_base, src_step, dest_bit):
    walk = IZ.block_walk(rom, zone)
    c = walk["cells"]
    bound = c["106E"]
    ptr = c["anim_table"]
    exit_ = loader_exit(rom, walk, law)
    base = ((exit_ >> 5) & 7) | ((exit_ >> 6) & 0xFFF8)
    headers, slots = [], []
    for x in range(bound + 1):          # the bound slot's id byte is the retarget walk's last read
        headers.append({"x": x, "id": rb(rom, ptr + 4 * x), "count": rb(rom, ptr + 4 * x + 1),
                        "group": rw(rom, ptr + 4 * x + 2)})
    for x in range(bound):
        h = headers[x]
        frames = []
        for i in range(h["count"]):
            o = ptr + h["group"] + 3 * i
            w = rw(rom, o + 1)
            frames.append({"idx": i, "duration": rb(rom, o), "w": w,
                           "src": "%06X" % ef_source(rom, ef_base, w)})
        t = (x + base) & 0xFFFF
        dest = ((t << 5) & 0xE0) | ((t << 6) & 0xFE00)
        if dest < chr_base or (dest - chr_base) % 16:
            raise ImportRefusal("zone %d slot %d dest %04X is not a native tile at %04X" % (zone, x, dest, chr_base))
        slots.append({"x": x, "frames": frames, "native_tile": (dest - chr_base) // 16,
                      "native_tile_second": ((dest | dest_bit) - chr_base) // 16,
                      "period": sum(f["duration"] for f in frames)})
    return {"zone": zone, "block": "%06X" % walk["block"],
            "setup": {"bound": bound, "table_ptr": ptr, "loader_exit": exit_,
                      "sources": {"bound": "B(P1) of the zone block (90:9107..910D; import_zone 106E)",
                                  "table_ptr": "block bank : block + P1 + 3 (90:9110..911B; import_zone anim_table)",
                                  "loader_exit": "dp $2E after list 1 (90:927E start, 90:9364..9373 step, "
                                                 "%d list-1 slots)" % c["alpha_count"]}},
            "headers": headers, "slots": slots}


def read_law(rom, zones):
    site_rows = check_sites(rom)
    IZ.check_sites(rom)
    tlaw = IZ.tile_law(rom)
    budget = imm16(rom, SITES["budget_imm"][0])
    size = imm16(rom, SITES["size_imm"][0])
    src_step = imm16(rom, SITES["src_step"][0])
    dest_bit = imm16(rom, SITES["dest_bit"][0])
    ef_base = operand24(rom, SITES["ef_lo"][0])
    if operand24(rom, SITES["ef_hi"][0]) != ef_base + 1:
        raise ImportRefusal("the $EF hi load is not one byte past the lo load")
    if tlaw["chr_base"] != tlaw["start"]:
        raise ImportRefusal("BG12NBA base %04X is not the loader's list start %04X" % (tlaw["chr_base"],
                                                                                       tlaw["start"]))
    chr_base = tlaw["start"]
    out_zones = {}
    atlas_src = set()
    for z in zones:
        zr = read_zone(rom, z, ef_base, tlaw, chr_base, src_step, dest_bit)
        out_zones[str(z)] = zr
        for s in zr["slots"]:
            for fr in s["frames"]:
                src = int(fr["src"], 16)
                atlas_src.add(src)
                atlas_src.add((src & 0xFF0000) | ((src + src_step) & 0xFFFF))
    records = [{"src": "%06X" % s, "tiles": [2 * i, 2 * i + 1]} for i, s in enumerate(sorted(atlas_src))]
    return {
        "schema": SCHEMA,
        "mission": "port-029 zone tile animation system (setup, driver, retarget) for zones %s"
                   % " ".join(str(z) for z in zones),
        "law": {
            "budget_slot_fires_per_call": budget,
            "transfer_bytes": size,
            "second_half_source_step": src_step,
            "second_half_dest_bit": dest_bit,
            "ef_pointer_table": "%06X" % ef_base,
            "ef_entry": {"width": 3, "layout": "lo,hi,bank", "source": "word+1", "index": "3*w (16 bit)"},
            "dest_formula": "((t<<5)&0xE0)|((t<<6)&0xFE00) with t = X + base (the $1070 cell)",
            "base_formula": "((d>>5)&7)|((d>>6)&0xFFF8) of the loader exit d (90:A0C4..A0D7)",
            "fire_cost_00D8": "12 per fire, $00D8 floored at 0 (90:A288..A2A2; not ported, engine README)",
            "sites": site_rows,
        },
        "chr": {"base_word": chr_base,
                "site": "90:927E LDA #$%04X (the tile loader's list start); equals the BG12NBA base of the "
                        "intro PPU setup 8E:E0B0 (#$%02X)" % (tlaw["start"], tlaw["bg12nba"]),
                "native_tile": "(dest - base_word) / 16"},
        "zones": out_zones,
        "atlas": {"file": "atlas.png", "records": records,
                  "key": "transfer source address (every frame-record source of every zone and its second "
                         "half at +second_half_source_step)",
                  "tile": "8x8 grayscale, one palette index per pixel, 4bpp SNES planes, record = tiles [0,1]"},
        "counts": {"zones": len(out_zones),
                   "slots": sum(len(z["slots"]) for z in out_zones.values()),
                   "frame_records": sum(len(s["frames"]) for z in out_zones.values() for s in z["slots"]),
                   "distinct_sources": len(records)},
    }


def decode_record(rom, src):
    """The 64 bytes at a transfer source are two 4bpp 8x8 tiles (SNES layout: planes 0/1 row-interleaved at
    bytes 2y+p, planes 2/3 the same at 16..31; pixel x = bit 7-x)."""
    out = []
    for k in range(2):
        a = (src & 0xFF0000) | ((src + 32 * k) & 0xFFFF)
        b = bytes(rb(rom, a + j) for j in range(32))
        px = []
        for y in range(8):
            row = []
            for xco in range(8):
                v = 0
                for p in range(4):
                    bit = (b[16 * (p >> 1) + 2 * y + (p & 1)] >> (7 - xco)) & 1
                    v |= bit << p
                row.append(v)
            px.append(row)
        out.append(px)
    return out


def write_atlas_png(path, records, rom):
    """One grayscale PNG strip; record i sits at strip cell i (16x8: tiles [0,1] side by side)."""
    n = len(records)
    w, h = 16 * max(n, 1), 8
    px = bytearray(w * h)
    for i, rec in enumerate(records):
        tiles = decode_record(rom, int(rec["src"], 16))
        for ty in range(8):
            for tx in range(8):
                px[ty * w + 16 * i + tx] = tiles[0][ty][tx]
                px[ty * w + 16 * i + 8 + tx] = tiles[1][ty][tx]

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0)
    raw = b"".join(b"\x00" + bytes(px[y * w:(y + 1) * w]) for y in range(h))
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9))
           + chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(png)


def resolve_module(pin, rel):
    if pin:
        p = os.path.join(pin, rel)
        if os.path.isfile(p):
            return p
        raise ImportRefusal("%s not found under pin %s" % (rel, pin))
    return os.path.normpath(os.path.join(HERE, "..", "..", "..", rel))


def import_rom_gate(re_pin):
    path = resolve_module(re_pin, os.path.join("tools", "rom_gate.py"))
    if not os.path.isfile(path):
        raise ImportRefusal("tools/rom_gate.py not found at %s" % path)
    directory = os.path.dirname(path)
    if directory not in sys.path:
        sys.path.insert(0, directory)
    import rom_gate  # noqa: E402  the shared banked gate, imported unmodified
    return rom_gate, path


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", required=True)
    ap.add_argument("--re-pin", default=None, help="soe-re pin export root (banked rom_gate)")
    ap.add_argument("--zones", default=",".join(str(z) for z in ZONES_DEFAULT),
                    help="comma-separated zone numbers (default: zone 97 and the six demo zones)")
    ap.add_argument("--out", required=True, help="generated native resources dir (private)")
    args = ap.parse_args(argv)
    try:
        ROM_GATE, gate_path = import_rom_gate(args.re_pin)
    except ImportRefusal as e:
        sys.stderr.write("REFUSED: %s\n" % e)
        return 2
    try:
        rom, rev, rom_md5 = ROM_GATE.gate_file(args.rom)
    except ROM_GATE.RomGateRefusal as e:
        sys.stderr.write("%s: %s\n" % (ROM_GATE.REFUSAL_PREFIX, e))
        return 2
    try:
        zones = [int(z) for z in args.zones.split(",") if z.strip()]
        law = read_law(rom, zones)
    except (ImportRefusal, IZ.ImportRefusal, ValueError) as e:
        sys.stderr.write("%s: %s\n" % (ROM_GATE.REFUSAL_PREFIX, e))
        return 2
    law["rom"] = {"md5": rom_md5, "revision": rev}
    law["tools"] = {"rom_gate.py": {"md5": md5_file(gate_path)},
                    "zone_anim.py": {"md5": md5_file(os.path.abspath(__file__))},
                    "import_zone.py": {"md5": md5_file(os.path.join(HERE, "import_zone.py"))}}
    os.makedirs(args.out, exist_ok=True)
    pa = os.path.join(args.out, "atlas.png")
    write_atlas_png(pa, law["atlas"]["records"], rom)
    law["atlas"]["md5"] = md5_file(pa)
    pj = os.path.join(args.out, "zone_anim.json")
    with open(pj, "w") as f:
        json.dump(law, f, indent=1, sort_keys=True)
    man = {"mission": law["mission"], "schema": SCHEMA, "rom": law["rom"], "tools": law["tools"],
           "site_counts": {"opcode_checked_law_sites": len(SITES)},
           "counts": law["counts"],
           "native_resources": {"zone_anim.json": md5_file(pj), "atlas.png": law["atlas"]["md5"]}}
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK:", args.out)
    print("law sites", len(SITES), "checked; zones", len(zones), "; slots", law["counts"]["slots"],
          "; sources", law["counts"]["distinct_sources"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
