## memory_host.gd — the memory surface the engine's systems run over (port-079: the memory and I/O part of the former
## entity/entity_host.gd; its 65816 register file and instruction helpers are gone from the engine and live with the
## harnesses, native/checks/cpu/).
##
## The state keeps the original's layout: WRAM by bus address (bank $7E/$7F and the bank-0 mirror of $0000..$1FFF),
## the direct page at its bank-0 cells, the entity slots by handle, the decoded map grid at $7F:0000 and the hardware
## math unit: the multiplier ($4202/$4203 -> $4216) and (port-219) the divider ($4204/$4205 dividend, $4206 divisor ->
## quotient $4214, remainder $4216). Every system takes its inputs as arguments and from this memory and hands its
## results back as values.
##
## port-219, the read seam (`io_seam`, empty in play mode and for every check row without `reads`): a recorded call's
## reads outside WRAM and ROM. The save memory ($30-$3F:6000..7FFF, 8 KiB) is served from the call's entry image
## (`sram`), the call's own stores to it kept in `sram_own` (the exit image is the entry image with them applied);
## every other register read (the math unit's results excepted) consumes the call's next recorded read event
## [step, bus address, width, value] in order - a read at another address or width than the next event, or past the
## last one, is a host error by name. Without the seam such a read is the `I/O read` error, as before.
##
## Memory: `mem` (WRAM offset -> byte) is the state a call runs over. A check loads it with a recorded call's read
## set; the chain supplies its own image. A read of a WRAM byte that is neither in `mem` nor written by the call is an
## error by name (`unrecorded`), so a replay consumes exactly the recorded reads. ROM bytes come from the gated ROM
## image the caller hands in (tables by address; no cartridge byte lives in this file). Sound senders and the RNG
## step are named events.
extends RefCounted

const Rows = preload("res://engine/chain/rows.gd")   # port-051: the provider's rows (off unless the job sets them)

var mem: Dictionary = {}          # WRAM offset -> byte (inputs)
var own: Dictionary = {}          # WRAM offset -> byte (the routine's own stores)
var view: Dictionary = {}         # WRAM offset -> byte a named event leaves (the RNG state after a draw; port-036)
var rom: PackedByteArray
var io: Array = []                # I/O stores: [bus address, width, value]
var events: Array = []            # named host events: [name, args...]
var errors: Array = []
var unrecorded: Dictionary = {}
var trace: Array = []             # block labels (optional, for the first-divergence naming)
var tracing := false
var draw: Callable                # the RNG step 80:859B (the tape's draw); returns the drawn value
var mul_a := 0xFF
var mul_b := 0xFF
var product := 0
var mode := -1                    # 8F:AD02 movement mode (dp $04 / 2 at the dispatch 8F:AD12)
var div_dividend := 0xFFFF        # port-219: the divider's dividend ($4204/$4205)
var div_quotient := 0             # port-219: its quotient ($4214/$4215)
var io_seam: Dictionary = {}      # port-219: the read seam {events, n, sram, sram_own} (empty: play mode)


## A new call on this host: the logs cleared (the memory tables stay as the caller set them). `_entry` is accepted
## for the harnesses' register-file hosts (native/checks/cpu/) and ignored here.
func reset(_entry: Dictionary = {}) -> void:
	own = {}
	view = {}
	io = []
	events = []
	errors = []
	unrecorded = {}
	trace = []
	mode = -1


## Take over another host's state (port-036: an engine system runs a call over the caller's host by composition).
## Dictionaries and arrays are shared, so stores land in the caller's tables.
const STATE := ["mem", "own", "view", "rom", "io", "events", "errors", "unrecorded", "trace", "tracing", "draw",
		"mul_a", "mul_b", "product", "mode"]

const STATE_IO := ["div_dividend", "div_quotient", "io_seam"]   # port-219 (shared only with a host that has them)

func adopt(other: Object) -> void:
	for k in STATE:
		set(k, other.get(k))
	for k in STATE_IO:
		if k in other:
			set(k, other.get(k))


# ---------------------------------------------------------------------------------------------------- memory
## WRAM offset of a bus address (bank $7E -> 0.., bank $7F -> $10000..), -1 for I/O and ROM.
static func wram_off(bus: int) -> int:
	var bank := (bus >> 16) & 0xFF
	var off := bus & 0xFFFF
	if bank == 0x7E or bank == 0x7F:
		return ((bank - 0x7E) << 16) | off
	if (bank & 0x40) == 0 and off < 0x2000:
		return off
	return -1


func rd8(bus: int) -> int:
	bus &= 0xFFFFFF
	var o := wram_off(bus)
	if o >= 0:
		if own.has(o):
			return own[o]
		if view.has(o):
			return view[o]
		if mem.has(o):
			return mem[o]
		unrecorded[o] = true
		return 0
	var bank := (bus >> 16) & 0xFF
	var off := bus & 0xFFFF
	if (bank & 0x40) == 0 and off < 0x8000:
		if off == 0x4216:
			return product & 0xFF
		if off == 0x4217:
			return (product >> 8) & 0xFF
		if off == 0x4214:
			return div_quotient & 0xFF
		if off == 0x4215:
			return (div_quotient >> 8) & 0xFF
		if not io_seam.is_empty():
			if io_sram(bus):
				return io_sram_rd(off & 0x1FFF)
			return io_event(bus, 1)
		errors.append("I/O read %06X" % bus)
		return 0
	return rom[rom_offset(bus)]


func rd16(bus: int) -> int:
	if not io_seam.is_empty() and io_register(bus & 0xFFFFFF) and io_register((bus + 1) & 0xFFFFFF):
		return io_event(bus & 0xFFFFFF, 2)        # port-219: one 16-bit register read is one event
	return rd8(bus) | (rd8(bus + 1) << 8)


# ---------------------------------------------------------------------------------------------------- read seam
## port-219: is `bus` the save memory (banks $30-$3F and $B0-$BF, $6000..$7FFF)?
static func io_sram(bus: int) -> bool:
	var bank := (bus >> 16) & 0x7F
	var off := bus & 0xFFFF
	return bank >= 0x30 and bank < 0x40 and off >= 0x6000 and off < 0x8000


## port-219: a register read the seam serves from the events: outside WRAM and ROM, not the save memory, not the
## math unit's results ($4214..$4217, modelled).
static func io_register(bus: int) -> bool:
	var off := bus & 0xFFFF
	if wram_off(bus) >= 0 or ((bus >> 16) & 0x40) != 0 or off >= 0x8000:
		return false
	return not io_sram(bus) and not (off >= 0x4214 and off < 0x4218)


func io_sram_rd(o: int) -> int:
	var own_s: Dictionary = io_seam.get("sram_own", {})
	if own_s.has(o):
		return int(own_s[o])
	var img = io_seam.get("sram", PackedByteArray())
	if o < img.size():
		return int(img[o])
	errors.append("save memory read %04X without the call's image" % (0x6000 + o))
	return 0


## port-219: the call's next recorded register read; it must be at this address with this width.
func io_event(bus: int, w: int) -> int:
	var evs: Array = io_seam.get("events", [])
	var n: int = int(io_seam.get("n", 0))
	io_seam["n"] = n + 1
	if n >= evs.size():
		errors.append("register read %06X width %d past the %d recorded" % [bus, w, evs.size()])
		return 0
	var e: Array = evs[n]
	if (int(e[1]) & 0xFFFF) != (bus & 0xFFFF) or int(e[2]) != w:
		errors.append("register read %d at %06X width %d, recorded %06X width %d" % [n, bus, w, int(e[1]), int(e[2])])
		return 0
	if e[3] == null:
		errors.append("register read %d at %06X: the recorded value is not known" % [n, bus])
		return 0
	return int(e[3]) & (0xFF if w == 1 else 0xFFFF)


func wr8(bus: int, v: int) -> void:
	bus &= 0xFFFFFF
	var o := wram_off(bus)
	if o >= 0:
		own[o] = v & 0xFF
		return
	var off := bus & 0xFFFF
	if not io_seam.is_empty() and io_sram(bus):
		var own_s: Dictionary = io_seam.get("sram_own", {})
		own_s[off & 0x1FFF] = v & 0xFF                 # port-219: a store to the save memory (compared at exit)
		io_seam["sram_own"] = own_s
		return
	if off == 0x4202:
		mul_a = v & 0xFF
	elif off == 0x4203:
		mul_b = v & 0xFF
		product = mul_a * mul_b
		div_quotient = mul_b                           # the unit leaves the multiplier in its quotient register
	elif off == 0x4204:
		div_dividend = (div_dividend & 0xFF00) | (v & 0xFF)
	elif off == 0x4205:
		div_dividend = ((v & 0xFF) << 8) | (div_dividend & 0x00FF)
	elif off == 0x4206:
		var divisor := v & 0xFF                        # port-219: the divider; dividing by zero gives $FFFF
		div_quotient = 0xFFFF if divisor == 0 else div_dividend / divisor
		product = div_dividend if divisor == 0 else div_dividend % divisor
	else:
		pass


## A store instruction: WRAM bytes, or one I/O store event with its width.
func store(bus: int, v: int, w: int) -> void:
	bus &= 0xFFFFFF
	if wram_off(bus) < 0:
		io.append([bus, w, v & (0xFF if w == 1 else 0xFFFF)])
	wr8(bus, v & 0xFF)
	if w == 2:
		wr8(bus + 1, (v >> 8) & 0xFF)


## The cartridge's address mapping: bus bank bits 0..5 select a 64 KiB file bank, and a 3 MiB image is mirrored
## the way the board decodes a non-power-of-two ROM (the top megabyte of the 4 MiB window repeats the image's
## third megabyte, so $F0:0000 reads file $200000).
func rom_offset(bus: int) -> int:
	var offset := bus & 0x3FFFFF
	var size := rom.size()
	if offset < size or size == 0:
		return offset
	var base := 0
	var mask := 0x400000
	while offset >= size:
		while (offset & mask) == 0:
			mask >>= 1
		offset -= mask
		if size > mask:
			size -= mask
			base += mask
		mask >>= 1
	return base + offset


func rom8(bus: int) -> int:
	return rom[rom_offset(bus)]


func rom16(bus: int) -> int:
	return rom8(bus) | (rom8(bus + 1) << 8)


func stop(what: String) -> void:
	errors.append(what)
