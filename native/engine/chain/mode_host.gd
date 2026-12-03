## mode_host.gd — the host the mode entry and the chain run on (mission port-043): the pass host (pass/pass_host.gd,
## composed) with the mode entry's block form (chain/mode_blocks.gd) and what the mode entry needs around it:
##   - the WRAM DMA of 80:8D4C / 80:8D81 (channel registers $43x0..$43x6, the WRAM port address $2181..$2183, the
##     trigger $420B): a transfer to B-bus $80 (the WRAM data port) is made here byte by byte from its source (a
##     fixed source address with $43x0 bit 3); a transfer to any other B-bus port is a named output (`me_out`);
##   - the zone loader 90:8E95: the landed native ZoneLoader (engine/scene/scene_zone.gd) on the pass adapter's
##     scene surface (pass/scene_adapter.gd, composed: its zone staging materialized), run over a copy of the host's
##     WRAM and its stores written back;
##   - the sound sender 8C:84F1: a named event; its WRAM outcome and handed-back registers are consumed from the
##     recording by name (the batch's sibling card makes the senders native), counted in `me_events`;
##   - the NMIs that land inside the mode entry: run natively (chain/nmi.gd) at their TIMING positions: "setup" ones
##     at the zone loader's call, "zone" ones at its return (the zone loader runs with the screen off; no mode-entry
##     instruction between reads an NMI cell, checked by the per-instance comparison);
##   - the carry set (diagnostic): every WRAM cell the mode entry reads before it writes it, with its value.
extends "res://engine/chain/mode_blocks.gd"

const mode_WM_DATA := 0x2180
const mode_DMA_CHANNELS := 0x4300
const mode_DMA_CHANNELS_END := 0x4380
const mode_DMA_STRIDE := 16
const mode_IO_START := 0x2100
const mode_IO_END := 0x4400
const mode_WRAM_SIZE := 0x20000

const SceneAdapter = preload("res://engine/pass/scene_adapter.gd")
const NmiLogic = preload("res://engine/chain/nmi.gd")
const ZoneTiles = preload("res://engine/scene/scene_zone.gd")

var me_sounds: Array = []        # the recorded outcomes of the sound sender calls: {w: [[cell, value]], ret: regs}
var me_sound_i := 0
var me_nmi := {"setup": 0, "zone": 0}
var me_done := false
var me_events: Dictionary = {}   # named events consumed from the recording, by name
var me_out: Array = []           # named outputs: DMA to PPU ports, zone loader presentation events
var me_carry: Dictionary = {}    # cell -> value read before the mode entry wrote it
var me_track := false
var me_nmi_run := 0
var me_stops: Array = []
var mode_dma_channels: Dictionary = {}
var wm_addr := 0
var mode_interrupts_enabled := true   # the interrupt-enable state the mode entry sets (SEI) and the boot path shares
var me_io_on := false            # the DMA model runs inside the mode entry only (the pass systems keep theirs)
var me_sound_native := false     # port-045: the sender 8C:84F1 runs natively (objpass/sound.gd), nothing consumed
var me_wait_nmi := false         # port-045: a frame wait 80:858C takes one native NMI (the title mode's exit)
var me_wait_n := 0
var me_zone_rule := false         # port-091: the zone loader's own frame waits take one NMI each (a rule clock)
var me_zone_waits := 0            # port-091: the zone loader's frame waits in the last mode entry
var me_setup_ran := 0             # port-091: the NMIs the last mode entry ran before / after the zone loader
var me_zone_ran := 0


## the pass adapter's scene surface with the carry-set read hook (diagnostic; reads through r8 only)
class ZoneSc extends "res://engine/pass/scene_adapter.gd":
	var host
	var track := false
	func r8(o: int) -> int:
		if track:
			var k := o & 0x1FFFF
			if not written.has(k) and not host.own.has(k) and not host.me_carry.has(k):
				host.me_carry[k] = int(ram[k])
		return super.r8(o)


class HostMem:
	var h
	func _init(host_):
		h = host_
	func rd8(o: int) -> int:
		if h.own.has(o):
			return int(h.own[o])
		if h.view.has(o):
			return int(h.view[o])
		return int(h.mem.get(o, 0))
	func wr8(o: int, v: int) -> void:
		h.own[o] = v & 0xFF


# seam
func iflag(v: bool) -> void:
	mode_interrupts_enabled = v


# seam
func rd8(bus: int) -> int:
	if me_track:
		var o := wram_off(bus & 0xFFFFFF)
		if o >= 0 and not own.has(o) and not me_carry.has(o):
			me_carry[o] = int(view[o]) if view.has(o) else int(mem.get(o, 0))
	return super.rd8(bus)


# seam: inherited byte-store surface.
func wr8(bus: int, v: int) -> void:
	mode_port_write(bus, v)
	super.wr8(bus, v)

func mode_port_write(bus: int, v: int) -> void:
	bus &= 0xFFFFFF
	var bank := (bus >> 16) & 0xFF
	var off := bus & 0xFFFF
	if me_io_on and (bank & 0x40) == 0 and off >= mode_IO_START and off < mode_IO_END:
		if off >= mode_DMA_CHANNELS and off < mode_DMA_CHANNELS_END:
			mode_dma_channels[off] = v & 0xFF
		elif off == mode_WM_ADDRESS:
			wm_addr = (wm_addr & 0x1FF00) | (v & 0xFF)
		elif off == mode_WM_ADDRESS + 1:
			wm_addr = (wm_addr & 0x100FF) | ((v & 0xFF) << 8)
		elif off == mode_WM_BANK:
			wm_addr = (wm_addr & 0x0FFFF) | ((v & 1) << 16)
		elif off == mode_WM_DATA:
			own[wm_addr] = v & 0xFF
			wm_addr = (wm_addr + 1) & 0x1FFFF
		elif off == mode_DMA_START:
			_dma(v & 0xFF)


func _dma(chans: int) -> void:
	for ch in range(8):
		if (chans & (1 << ch)) == 0:
			continue
		var b := mode_DMA_CHANNELS + mode_DMA_STRIDE * ch
		var ctrl := int(mode_dma_channels.get(b, 0xFF))
		var port := int(mode_dma_channels.get(b + 1, 0xFF))
		var src := int(mode_dma_channels.get(b + 2, 0)) | (int(mode_dma_channels.get(b + 3, 0)) << 8)
		var sbank := int(mode_dma_channels.get(b + 4, 0))
		var n := int(mode_dma_channels.get(b + 5, 0)) | (int(mode_dma_channels.get(b + 6, 0)) << 8)
		if n == 0:
			n = 0x10000
		if port != 0x80 or (ctrl & 0x80) != 0 or (ctrl & 0x07) != 0:
			me_out.append(["dma", ch, ctrl, port, (sbank << 16) | src, n])
			continue
		var step := 0 if (ctrl & 0x08) != 0 else 1
		for i in range(n):
			var val := super.rd8((sbank << 16) | src)
			own[wm_addr] = val & 0xFF
			wm_addr = (wm_addr + 1) & 0x1FFFF
			src = (src + step) & 0xFFFF
		mode_dma_channels[b + 2] = src & 0xFF
		mode_dma_channels[b + 3] = (src >> 8) & 0xFF
		mode_dma_channels[b + 5] = 0
		mode_dma_channels[b + 6] = 0


# seam: shared named-event counter.
func _count(name: String) -> void:
	me_events[name] = int(me_events.get(name, 0)) + 1


func me_sound(site: int, command: int, argument: int) -> void:
	if me_sound_native:
		_count("sound_native")
		if Sound.sender(self, 0x8C84F1, command, argument, false).is_empty():
			stop("sound sender 8C:84F1 at %06X: native sender failed" % site)
		return
	if me_sound_i >= me_sounds.size():
		stop("sound sender 8C:84F1 at %06X: no recorded event left" % site)
		return
	var ev: Dictionary = me_sounds[me_sound_i]
	me_sound_i += 1
	_count("sound")
	for p in ev.w:
		own[int(p[0])] = int(p[1])
	# the recorded call's handed-back registers are not read by the mode code after a send


# seam: public NMI timing surface, also called by the boot host.
func run_nmis(n: int, where: String) -> void:
	mode_run_nmis(n, where)

func mode_run_nmis(n: int, where: String) -> void:
	var hm := HostMem.new(self)
	for k in range(n):
		if where != "wait" and mode_clock_gate(where) == 2:
			stop("clock: NMI withheld (%s): no NMI ends the frame" % where)
			return
		if has_meta("bnd_hook"):             # port-048: the boundary record of this NMI (before its logic runs)
			get_meta("bnd_hook").call(self, where)
		set_meta("nmi_where", where)         # port-099: the name screen's NMI log names its kind
		# port-096: the pad word of this NMI's frame (the runner's recorded input; 0 without one)
		var pad := int(get_meta("nmi_input").call()) if has_meta("nmi_input") else 0
		var res: Dictionary = NmiLogic.run(hm, pad)
		if has_meta("nmi_dma"):              # port-099: the name screen's upload log (the transfers this NMI made)
			get_meta("nmi_dma").call(hm, res.dma)
		if has_meta("nmi_after"):
			get_meta("nmi_after").call(hm)
		if has_meta("native_events"):
			get_meta("native_events").append(["nmi", where, res.dma.size()])
		me_nmi_run += 1
		if str(res.stop) != "":
			me_stops.append("nmi %s: %s" % [where, str(res.stop)])


## The zone loader 90:8E95 (the scene engine's zone_load over a copy of the host's memory; it takes no argument).
func me_zone(_site: int) -> void:
	mode_load_zone()

func mode_load_zone() -> void:
	var tr := me_track
	me_track = false
	me_setup_ran = int(me_nmi.get("setup", 0))
	me_zone_ran = 0
	me_zone_waits = 0
	run_nmis(me_setup_ran, "setup")
	var sc = ZoneSc.new()
	sc.host = self
	sc.track = tr
	sc.ram.resize(mode_WRAM_SIZE)
	for o in range(mode_WRAM_SIZE):
		sc.ram[o] = int(own[o]) if own.has(o) else (int(view[o]) if view.has(o) else int(mem.get(o, 0)))
	sc.rom = rom
	for bank in range(rom.size() >> 16):
		sc.rom_banks[bank] = bank
	sc.zone_images = get_meta("scene_zones", {})
	var before: PackedByteArray = sc.ram.duplicate()
	sc.zone_load()
	if sc.stopped != "" or not sc.todo_hits.is_empty():
		stop("zone loader 90:8E95: %s %s" % [sc.stopped, str(sc.todo_hits)])
		return
	for o in range(mode_WRAM_SIZE):
		if sc.written.has(o) or sc.ram[o] != before[o]:
			own[o] = sc.ram[o]
	me_out.append(["zone_load", r16w(mode_ZONE), sc.events.size()])
	_count("zone_load_native")
	if has_meta("native_events"):
		get_meta("native_events").append_array(sc.events)
	set_meta("zone_inert", sc.first_inert)      # port-048 (law 2): the loader's inert-phase image for its NMIs
	set_meta("zone_inert_at", sc.first_inert_at)
	var zn := int(me_nmi.get("zone", 0))
	me_zone_waits = sc.wait_imgs.size()
	if me_zone_rule:
		# port-091 the rule: each of the loader's own frame waits takes one NMI (placed with the loader's other NMIs at
		# its return, as the timing's zone count always was); the timing's zone count is then the part beyond them
		for w in me_zone_waits:
			var gw := mode_clock_gate("zone_wait")
			if gw == 2:
				stop("clock: NMI withheld at a zone loader frame wait")
				return
			if gw == 0:
				zn += 1
	me_zone_ran = zn
	run_nmis(zn, "zone")
	remove_meta("zone_inert")
	me_track = tr


func r16w(o: int) -> int:
	var lo: int = int(own[o]) if own.has(o) else int(mem.get(o, 0))
	var hi: int = int(own[o + 1]) if own.has(o + 1) else int(mem.get(o + 1, 0))
	return lo | (hi << 8)


# seam: first-pass boundary event.
func me_pass(site: int) -> void:
	me_done = true


## The mode entry from its start (the dispatcher's JSL 80:8CC1 taken by the caller whose return address minus one is
## `caller_return`: boot_host.gd chain_BOOT_SETUP_CALLER or mode_blocks.gd mode_ATTRACT_SETUP_CALLER) to the first
## pass call. Returns "" or the stop.
func mode_entry(entry_pc: int, caller_return: int) -> String:
	return mode_run_entry(entry_pc, caller_return)

func mode_run_entry(entry_pc: int, caller_return: int) -> String:
	me_done = false
	me_sound_i = 0
	me_io_on = true
	var pc := m_run(entry_pc, caller_return)
	me_io_on = false
	if not errors.is_empty():
		return str(errors[0])
	if not me_done:
		return "mode entry ended at %d without the pass call" % pc
	if not me_sound_native and me_sound_i != me_sounds.size():
		return "recorded sound events %d consumed %d" % [me_sounds.size(), me_sound_i]
	return ""


# seam: the public title-exit interval. The implementation follows the game's phases, not instruction addresses.
func exit_run(entry: int, stop_pc: int) -> String:
	if entry != 0x8EE533 or stop_pc != 0x808CC1:
		return "mode exit interval not supported"
	me_wait_nmi = true
	me_wait_n = 0
	me_io_on = true
	mode_exit_title()
	me_io_on = false
	me_wait_nmi = false
	return str(errors[0]) if not errors.is_empty() else ""


## port-091: the rule clock's gate for the mode host's NMIs (runner.gd clk_mode_gate; 0 without a rule clock)
func mode_clock_gate(where: String) -> int:
	return int(get_meta("clock_gate").call(where)) if has_meta("clock_gate") else 0


# ==================================================================================== the status screen's bar opcode
## port-147: the object script opcode 90:8D7E the status screen's stat bars run (the mode host's screens are its
## only users; objpass.gd's dispatch reaches it through run_handler). A recorded feed of it (a test's `fed`) keeps
## precedence.
func run_handler(target: int, opcode: int, slot: int, tick_end: bool) -> void:
	if target == mode_BAR_OPCODE and not fed.has(target):
		mode_script_bar(slot)
		return
	super.run_handler(target, opcode, slot, tick_end)


const mode_BAR_OPCODE := 0x908D7E
const mode_BAR_VALUE := 0x10            # the object's bar: its value, length, x and y
const mode_BAR_LENGTH := 0x12
const mode_BAR_X := 0x14
const mode_BAR_Y := 0x16
const mode_BAR_ATTRIBUTE := 0x0C
const mode_BAR_PIECES := 0x30           # the script's 16 sprite pointers (3 bytes each) after the opcode
const mode_BAR_COUNT := 0x42            # dp: the full pieces left

## 90:8D7E: a bar of the object's value over its length in sixteenths (value x $100 x 3/8 divided by the length,
## the hardware divider): a full piece (the script's first sprite pointer) every 16 pixels for the whole
## sixteenths' sixteens, then the piece of the rest (the script's pointer of that many sixteenths), each drawn by
## 80:9032 with the object's attribute bits and $30; the script goes on past its 16 pointers.
func mode_script_bar(slot: int) -> void:
	var scaled: int = (((slot16(slot, mode_BAR_VALUE) & 0xFF) << 8) | ((slot16(slot, mode_BAR_VALUE) >> 8) & 0xFF)) >> 2
	put16(0x0012, scaled)
	divide(w16((scaled >> 1) + scaled), get8(slot + mode_BAR_LENGTH))
	put16(0x0002, slot16(slot, mode_BAR_X))
	put16(0x0004, slot16(slot, mode_BAR_Y))
	var quotient: int = rd16(0x804214)
	var full: int = quotient >> 4
	if full != 0:
		put16(mode_BAR_COUNT, full)
		mode_bar_piece_pointer(get16(SCRIPT_PTR))
		while true:
			put16(0x0006, slot16(slot, mode_BAR_ATTRIBUTE) | 0x0030)
			SpriteSys.run(self, 0x809032)
			if not errors.is_empty():
				return
			put16(0x0002, w16(get16(0x0002) + 0x0010))
			put16(mode_BAR_COUNT, w16(get16(mode_BAR_COUNT) - 1))
			if get16(mode_BAR_COUNT) == 0:
				break
	var rest: int = quotient & 0x000F
	if rest != 0:
		var at: int = w16(rest * 3 + get16(SCRIPT_PTR))
		put16(0x0012, at)
		put16(0x0014, get16(SCRIPT_PTR + 2))
		mode_bar_piece_pointer(at)
		put16(0x0012, w16(at + 1))
		put16(0x0006, slot16(slot, mode_BAR_ATTRIBUTE) | 0x0030)
		SpriteSys.run(self, 0x809032)
		if not errors.is_empty():
			return
	advance_script(mode_BAR_PIECES)


## The sprite pointer (3 script bytes at `at` in the script's bank) into the emit's record (dp $26..$28): two
## overlapping word reads, as the original makes them.
func mode_bar_piece_pointer(at: int) -> void:
	var bank: int = get8(SCRIPT_PTR + 2) << 16
	put16(0x0026, rd16(bank | at))
	put16(0x0027, rd16(bank | w16(at + 1)))


## port-147: the zone's tiles again (90:92CC's middle, scene/scene_zone.gd tiles_again) on a ZoneSc over a copy of
## the host's WRAM, its stores written back and its presentation events handed on, as the zone loader's call.
func mode_zone_tiles(carry: int) -> void:
	var sc = ZoneSc.new()
	sc.host = self
	sc.ram.resize(mode_WRAM_SIZE)
	for o in range(mode_WRAM_SIZE):
		sc.ram[o] = int(own[o]) if own.has(o) else (int(view[o]) if view.has(o) else int(mem.get(o, 0)))
	sc.rom = rom
	for bank in range(rom.size() >> 16):
		sc.rom_banks[bank] = bank
	sc.zone_images = get_meta("scene_zones", {})
	var before: PackedByteArray = sc.ram.duplicate()
	ZoneTiles.new(sc).tiles_again(carry)
	if sc.stopped != "" or not sc.todo_hits.is_empty():
		stop("zone tiles 90:92F5: %s %s" % [sc.stopped, str(sc.todo_hits)])
		return
	for o in range(mode_WRAM_SIZE):
		if sc.written.has(o) or sc.ram[o] != before[o]:
			own[o] = sc.ram[o]
	if has_meta("native_events"):
		get_meta("native_events").append_array(sc.events)
