## sound.gd — the sound senders' main-CPU side, native (mission port-044, charter E2; readable form port-077).
##
## A send (8C:84F1) hands the APU a command byte and a parameter word: the busy count $0E53 goes up for the send
## (by a byte when the caller works on bytes, by a word otherwise) and down again after it (by a word); the handshake
## counter $9F steps by one, zero skipped (the APU echoes the old one first: the echo is the one input of the wait,
## and the native side takes the echo the recordings show at every send); the parameter goes to ports $2140/$2141
## and the word (command : counter) to $2142/$2143. The sender hands that word back.
## A sound effect (8C:8662) keeps the effect number in $0E51 and sends command 4 with it.
## The song load (8C:85E7): $0E4F := the song; the bound check against 81:9901 (a song past it hangs: a named stop);
## commands $1C (parameter $8080) and $1A (parameter 0); the song's table entry 81:(9903 + 3 (n + 1) + song), read
## through the upload pointer $A0..$A2; starting that song (8C:8581); then command 6 with the requested song.
## Starting a song (8C:8581, a new song only: zero or the current song $0E4D returns at once): $0E4D := the song;
## the program's list from 81:9903 + 3 * song (word) and 81:9905 (bank); $0E4D := song | song << 8 while uploading;
## command $0E (8C:8527, the send without the timeout); the echo wait (8C:84D3); the IPL upload (8C:835A); the echo
## wait; command 2; the echo wait; $0E4D := the song. The IPL upload walks the program's block list (ROM, bank | $80,
## the position wrapping to $8000 into the next bank): $0E49 the blocks left (counted down to $FFFF), $0E4B the list
## position, the data pointer $9C..$9E (its bank $9E from each block), per block the APU address to $2142/$2143, the
## NMI enable $4200 := $0E6D & $7F around the transfer (8C:849D: each byte with its counter to $2140/$2141), the next
## counter = last + 4 (zero skipped); the end: $2142 := $0700, $2141 := 0, $2140 := the counter, $9F := 1. Every
## wait of the transfer is for the APU's echo (taken as given, like the send's).
##
## The driver transfer (8C:8417, port-084): before the driver runs, the sound initialization hands the APU's IPL
## the driver program as block lists in ROM: the data pointer $9C..$9E := bank : 0, the wait for the IPL's ready
## signature on ports 0/1 (taken as given, like the echo waits); per block (length word, APU address word) the
## address to $2142/$2143, $2141 := 1 (more follows), $2140 := the kick ($CC for the first block, else the next
## counter), then each byte: its index to $2140, the byte to $2141, each waiting for the echo; the next counter = the
## last index + 4, zero skipped. A zero length ends the list: its address word (the start address) to $2142/$2143,
## $2141 := 0, $2140 := the counter; $9F := 1. The read position reached is handed back.
## The echo (port-084): a send's wait (8C:84F1) for the driver's echo on port 2 runs out after $2800 tries and then
## takes the echo the port shows as the old counter. The driver echoes the last counter it was sent; it starts with
## echo 1 (after a transfer's start jump and after the driver reset, command $48). Only the free run tracks it
## (`echo_law`); a recorded-call replay keeps the recorded law (the echo equals $9F).
##
## The port stores are I/O outputs in the host's `io` log (the check compares them as a sequence). The whole-run
## byte stream (`stream_on`, port-084): every port store as bytes in order (a word store low byte first), each with
## the runner's current timing frame (`stream_frame`).
## The live chip: while the feeder is on, port bytes also go to `Feeder.deliver`,
## in order. Own mode consumes declared handshake/partner/send kinds and wait
## calls. No chip result returns to this module; echo_law remains engine-owned.
##
## Callers enter by value: `sender(h, target, command, argument, byte_caller)` for the senders and, for the boot's
## driver initialization (chain/boot_blocks.gd), `send`, `upload_program` and `echo_wait`.
extends RefCounted

const Feeder = preload("res://audio/feeder.gd")   # port-086: the live sound chip (sound off unless audible.py)
const SEND_BUSY := 0x7E0E53          # sends in progress (word)
const HANDSHAKE := 0x7E009F          # the handshake counter the APU echoes
const EFFECT := 0x7E0E51             # the last sound effect
const LIST_POINTER := 0x7E00A0       # $A0..$A2: the long pointer the song table / block list is read through
const DATA_POINTER := 0x7E009C       # $9C..$9E: the block data pointer (the bank at $9E)
const BLOCKS_LEFT := 0x7E0E49
const LIST_POSITION := 0x7E0E4B
const SONG_PLAYING := 0x7E0E4D
const SONG_REQUESTED := 0x7E0E4F
const NMI_SETTING := 0x7E0E6D
const NMI_ENABLE_PORT := 0x004200
const PORT0 := 0x002140
const PORT1 := 0x002141
const PORT2 := 0x002142
const PORT3 := 0x002143
const SONG_TABLE := 0x819903         # 3-byte entries: the program list (word) and its bank
const SONG_COUNT := 0x819900
const SONG_LIMIT := 0x819901
const COMMAND_EFFECT := 0x04
const COMMAND_PLAY := 0x06
const COMMAND_SILENCE := 0x1C
const COMMAND_STOP := 0x1A
const COMMAND_UPLOAD := 0x0E
const COMMAND_UPLOADED := 0x02
const FIRST_COUNTER := 0xCC
const UPLOAD_END_ADDRESS := 0x0700
const TRANSFER_KICK := 0xCC
const COMMAND_DRIVER_RESET := 0x48
const DRIVER_START_ECHO := 0x01

static var sends := 0               # 8C:84F1 sends (all hosts)
static var calls := 0               # sender calls (8C:84F1 / 8C:8662 entries from a caller)
static var by_target: Dictionary = {}
static var apu: Array = []          # the APU port stores in order: [port, width, value] (the check compares them)
static var echo_law := false        # the free run tracks the driver's echo (a send's wait may run out)
static var driver_echo := DRIVER_START_ECHO
static var stream_on := false       # collect the whole-run byte stream
static var stream_frame := 0:
	set(value):
		stream_frame = value
		Feeder.engine_frame(value)
static var stream: Array = []       # [frame, port 0-3, byte]


## An APU port store (I/O output): the host's I/O log and the sequence `apu`.
static func _port(h, bus: int, v: int, w: int, kind: String = "plain") -> void:
	var mask := 0xFF if w == 1 else 0xFFFF
	h.store(bus, v & mask, w)
	apu.append([bus & 0xFFFF, w, v & mask])
	if stream_on:
		for k in w:
			stream.append([stream_frame, ((bus & 0xFFFF) - PORT0 + k) & 3, ((v & mask) >> (8 * k)) & 0xFF])
	if Feeder.on:
		for k in w:
			var byte_kind := "partner" if kind == "handshake" and k == 1 else kind
			Feeder.deliver(((bus & 0xFFFF) - PORT0 + k) & 3, ((v & mask) >> (8 * k)) & 0xFF, byte_kind)


static func _get16(h, cell: int) -> int:
	return h.rd16(cell)


static func _put16(h, cell: int, v: int) -> void:
	h.wr8(cell, v & 0xFF)
	h.wr8(cell + 1, (v >> 8) & 0xFF)


## A sender call by value: `target` 8C:84F1 (send `command` with `argument`; `byte_caller`: the caller works on
## bytes), 8C:8662 (the effect `command`) or 8C:85E7 (load the song `command`). Returns the sender's outcome by
## name: `handshake` (the word the APU echoes), and for the song load `requested`, `not_below`, `overflow`; an empty
## dictionary on a named stop.
static func sender(h, target: int, command: int, argument: int, byte_caller: bool) -> Dictionary:
	var outcome := {}
	match target:
		0x8C84F1:
			outcome = {"handshake": send(h, command & 0xFF, argument & 0xFFFF, byte_caller)}
		0x8C8662:
			outcome = {"handshake": play_effect(h, command & 0xFFFF)}
		0x8C85E7:
			outcome = load_song(h, command & 0xFFFF)
			if outcome.is_empty():
				return outcome
		_:
			h.errors.append("sound sender %06X not transcribed (named stop)" % target)
			return outcome
	by_target[target] = int(by_target.get(target, 0)) + 1
	calls += 1
	return outcome


## 8C:84F1: send `command` with `parameter`; `byte_caller` = the caller works on bytes (its busy count step is a
## byte). Returns the handshake word (command : counter).
static func send(h, command: int, parameter: int, byte_caller: bool) -> int:
	sends += 1
	if byte_caller:
		h.wr8(SEND_BUSY, (h.rd8(SEND_BUSY) + 1) & 0xFF)
	else:
		_put16(h, SEND_BUSY, _get16(h, SEND_BUSY) + 1)
	var old: int = h.rd8(HANDSHAKE)
	if echo_law and driver_echo != old:
		old = driver_echo           # the wait ran out: the echo on port 2 is the old counter
	var counter: int = (old + 1) & 0xFF
	if counter == 0:
		counter = 1
	h.wr8(HANDSHAKE, counter)
	var handshake: int = ((command & 0xFF) << 8) | counter
	Feeder.begin_send()
	_port(h, PORT0, parameter & 0xFF, 1, "send")
	_port(h, PORT1, (parameter >> 8) & 0xFF, 1, "send")
	_port(h, PORT2, handshake, 2, "send")
	_put16(h, SEND_BUSY, _get16(h, SEND_BUSY) - 1)
	driver_echo = DRIVER_START_ECHO if (command & 0xFF) == COMMAND_DRIVER_RESET else counter
	return handshake


## 8C:8662: sound effect `effect` (command 4 with the effect as its parameter). Returns the handshake word.
static func play_effect(h, effect: int) -> int:
	h.wr8(EFFECT, effect & 0xFF)
	return send(h, COMMAND_EFFECT, effect, false)


## The echo wait: the APU hands the counter back (the recorded law).
static func echo_wait(h) -> int:
	Feeder.echo_wait(h.rd8(HANDSHAKE))
	return h.rd8(HANDSHAKE)


## 8C:8417: the driver transfer of the block list at `list_position` in ROM bank `bank`. Returns the read position
## reached (past the end entry).
static func transfer_driver(h, bank: int, list_position: int) -> int:
	Feeder.ipl_ready()
	h.wr8(DATA_POINTER, 0)
	h.wr8(DATA_POINTER + 1, 0)
	h.wr8(DATA_POINTER + 2, bank)
	var position := list_position
	var counter := TRANSFER_KICK
	while true:
		var length: int = _bank_word(h, bank, position)
		var address: int = _bank_word(h, bank, position + 2)
		position = (position + 4) & 0xFFFF
		_port(h, PORT2, address, 2)
		_port(h, PORT1, 1 if length != 0 else 0, 1)
		_port(h, PORT0, counter, 1, "handshake")
		if length == 0:
			break
		var index := 0
		for i in length:
			index = i & 0xFF
			_port(h, PORT0, index, 1, "handshake")
			_port(h, PORT1, h.rom8((bank << 16) | position), 1, "partner")
			position = (position + 1) & 0xFFFF
		counter = (index + 4) & 0xFF
		while counter == 0:
			counter = (counter + 4) & 0xFF
	h.wr8(HANDSHAKE, 1)
	driver_echo = DRIVER_START_ECHO
	return position


static func _bank_word(h, bank: int, position: int) -> int:
	return h.rom8((bank << 16) | (position & 0xFFFF)) | (h.rom8((bank << 16) | ((position + 1) & 0xFFFF)) << 8)


## One step along a ROM read position: past $FFFF it wraps to $8000 and the bank in `bank_cell` steps by one (a
## word step when `wide_bank`).
static func _advance(h, position: int, bank_cell: int, wide_bank: bool) -> int:
	position = (position + 1) & 0xFFFF
	if position != 0:
		return position
	if wide_bank:
		_put16(h, bank_cell, _get16(h, bank_cell) + 1)
	else:
		h.wr8(bank_cell, (h.rd8(bank_cell) + 1) & 0xFF)
	return 0x8000


static func _skip_word(h, position: int) -> int:
	return _advance(h, _advance(h, position, LIST_POINTER + 2, true), LIST_POINTER + 2, true)


static func _list_byte(h, position: int) -> int:
	var base: int = h.rd8(LIST_POINTER) | (h.rd8(LIST_POINTER + 1) << 8)
	return h.rom8((h.rd8(LIST_POINTER + 2) << 16) | ((base + position) & 0xFFFF))


static func _list_word(h, position: int) -> int:
	var base: int = (h.rd8(LIST_POINTER + 2) << 16) | (h.rd8(LIST_POINTER) | (h.rd8(LIST_POINTER + 1) << 8))
	var lo: int = h.rom8((base & 0xFF0000) | ((base + position) & 0xFFFF))
	var hi: int = h.rom8((base & 0xFF0000) | ((base + position + 1) & 0xFFFF))
	return lo | (hi << 8)


## 8C:835A: upload the song program whose block list starts at `list_position` in ROM bank `bank` | $80.
## Returns the read position reached and the last transferred byte : 1.
static func upload_program(h, bank: int, list_position: int) -> Dictionary:
	h.wr8(LIST_POINTER + 2, bank | 0x80)
	h.wr8(LIST_POINTER + 1, 0)
	h.wr8(LIST_POINTER, 0)
	_put16(h, LIST_POSITION, list_position)
	var position := list_position
	_put16(h, BLOCKS_LEFT, _list_word(h, position))
	position = _skip_word(h, position)
	_put16(h, LIST_POSITION, position)
	for cell in [DATA_POINTER, DATA_POINTER + 1, DATA_POINTER + 1, DATA_POINTER + 2]:   # the pointer cleared by words
		h.wr8(cell, 0)
	var counter := FIRST_COUNTER
	var last_byte := 0x00
	while true:
		var left: int = (_get16(h, BLOCKS_LEFT) - 1) & 0xFFFF
		_put16(h, BLOCKS_LEFT, left)
		if (left & 0x8000) != 0:
			break
		position = _get16(h, LIST_POSITION)
		var length: int = _list_word(h, position)
		if length == 0:
			# an empty entry: the next one is seven bytes on, stepping the list's bank past $FFFF
			position += 7
			if position > 0xFFFF:
				_put16(h, LIST_POINTER + 2, _get16(h, LIST_POINTER + 2) + 1)
				position = (position & 0xFFFF) | 0x8000
			_put16(h, LIST_POSITION, position)
			last_byte = (position >> 8) & 0xFF
			continue
		position = _skip_word(h, position)
		var source: int = _list_word(h, position)
		position = _skip_word(h, position)
		h.wr8(DATA_POINTER + 2, _list_byte(h, position))
		position = _advance(h, position, LIST_POINTER + 2, false)
		_port(h, PORT2, _list_byte(h, position), 1)
		position = _advance(h, position, LIST_POINTER + 2, false)
		_port(h, PORT3, _list_byte(h, position), 1)
		position = _advance(h, position, LIST_POINTER + 2, false)
		_put16(h, LIST_POSITION, position)
		position = source
		var nmi: int = h.rd8(NMI_SETTING)
		h.store(NMI_ENABLE_PORT, nmi & 0x7F, 1)
		_port(h, PORT1, 1, 1)
		_port(h, PORT0, counter, 1, "handshake")
		# 8C:849D: byte i with counter i, then the next counter (four on, zero skipped)
		var index := 0
		var data := 0
		var remaining := length
		while true:
			data = h.rom8((h.rd8(DATA_POINTER + 2) << 16) | position)
			position = _advance(h, position, DATA_POINTER + 2, false)
			_port(h, PORT0, (data << 8) | index, 2, "handshake")
			remaining = (remaining - 1) & 0xFFFF
			if remaining == 0:
				break
			index = (index + 1) & 0xFF
		counter = (index + 4) & 0xFF
		while counter == 0:
			counter = (counter + 4) & 0xFF
		h.store(NMI_ENABLE_PORT, nmi, 1)
		last_byte = data
	_port(h, PORT2, UPLOAD_END_ADDRESS, 2)
	_port(h, PORT1, 0, 1)
	_port(h, PORT0, counter, 1, "handshake")
	h.wr8(HANDSHAKE, 1)
	driver_echo = DRIVER_START_ECHO
	return {"position": position, "last": (last_byte << 8) | 0x01}


## 8C:8581: start song `song` if it is new; `parameter` = the parameter word of the upload command. Returns null
## for song zero, else whether the song is at or past the current one.
static func start_song(h, song: int, parameter: int) -> Variant:
	if song == 0:
		return null
	song &= 0xFF
	var current: int = _get16(h, SONG_PLAYING)
	if song == current:
		return true
	_put16(h, SONG_PLAYING, song)
	var entry: int = SONG_TABLE + 3 * song
	var list: int = h.rom16(entry)
	var bank: int = h.rom8(entry + 2)
	_put16(h, SONG_PLAYING, (song << 8) | song)
	send(h, COMMAND_UPLOAD, parameter, false)
	echo_wait(h)
	var upload := upload_program(h, bank, list)
	echo_wait(h)
	send(h, COMMAND_UPLOADED, upload.position, false)
	echo_wait(h)
	_put16(h, SONG_PLAYING, _get16(h, SONG_PLAYING) & 0xFF)
	return song >= current


## 8C:85E7: load song `song`. Returns {} on the bound stop, else the final send's handshake word, the requested
## song, whether the loaded song is at or past the playing one (for song zero: whether the table index passed
## $FFFF) and the table index's signed overflow.
static func load_song(h, song: int) -> Dictionary:
	_put16(h, SONG_REQUESTED, song)
	if (song & 0xFF) > h.rom8(SONG_LIMIT):
		h.errors.append("8C:85F6 song %02X past the bound (the original hangs): named stop" % (song & 0xFF))
		return {}
	send(h, COMMAND_SILENCE, 0x8080, false)
	send(h, COMMAND_STOP, 0x0000, false)
	var count: int = (h.rom8(SONG_COUNT) + 1) & 0xFFFF
	_put16(h, LIST_POINTER, count)
	var table: int = (3 * count + (SONG_TABLE & 0xFFFF)) & 0xFFFF
	var sum: int = table + song
	var index: int = sum & 0xFFFF
	var overflow: bool = ((table ^ index) & (song ^ index) & 0x8000) != 0
	_put16(h, LIST_POINTER, index)
	h.wr8(LIST_POINTER + 2, 0x81)
	var at_or_past: Variant = start_song(h, h.rom8(0x810000 | index), 0x0000)
	var requested: int = _get16(h, SONG_REQUESTED)
	var handshake := send(h, COMMAND_PLAY, requested, false)
	return {"handshake": handshake, "requested": requested, "overflow": overflow,
			"not_below": (sum > 0xFFFF) if at_or_past == null else bool(at_or_past)}
