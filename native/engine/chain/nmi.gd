## nmi.gd — the NMI handler 80:823A's logic stores, native (mission port-043).
##
## Transcribed from the disassembly of 80:823A..84C8 (JML 80:823E; REP #$30; PHB/PHK/PLB; A/X/Y/D saved; D = 0; CLI;
## SEP #$10). The handler's DMA / PPU side (the $420C/$2100 writes, the OAM and sprite-chr DMAs at 80:8268..830B,
## the PPU shadow copies at 80:830C..838D, the CGRAM queue DMA, the VRAM queue DMA, the VRAM edit ring words, $420C
## from dp $72, the auto-joypad wait on $4212) stays a named OUTPUT (`out.dma`, one entry per transfer with the WRAM
## cells it names); only the stores to WRAM are made here:
##
##   80:8393  CGRAM queue (when [$0F3E] (8) = 0): X = [$1292] (16); while X != [$1290]: X = X + 7, X = 0 when the
##            sum is not below $E0 (CMP #$E0 / BMI / TDA, D = 0); STX $1292 (16) after the loop.
##   80:83D5  [$0F3C] (8) != 0: the VRAM queues and the edit ring are skipped (JMP 80:8460).
##   80:83DD  VRAM queue: X = [$013B] (16); while X != [$013D]: X = (X + 8) & $1FF; STX $013B (16) after the loop.
##   80:8427  STY $1170 (16) = $000A.
##   80:842D  edit ring: Y = [$1172]; when Y != [$1174]: STA $11F7,Y = $FF (8); Y = [$1174]; the words
##            ([$11F6+Y] address, [$1176+Y] data) are shipped while the next address word is not negative, wrapping
##            once Y reaches $80; STY $1174 (16).
##   80:8460  INC $0100 (16); on zero INC $0102 (16).
##   80:8478  $0104 = [$0EC8] ^ [$0104] ^ $FFFF; pad = the joypad word ($4016 bit 0 -> $4218, bit 8 -> $421A,
##            else 0: an I/O input, `pad`); STA $0EC8 = pad; $0104 = pad & [$0104].
##   80:84A9  [$0128] (16) != 0: STA $0125 (16) = [$0128]; STA $0126 (16) = [$0129]; STZ $0128 (16).
##   80:84BA  PHK / PEA $84C0 / JMP [$0125]: the NMI hook. 80:858B (an RTL) is the idle hook; any other target
##            stops by name (`out.stop`).
## Then PLD/PLY/PLX/PLA/PLB, RTI (the stack side is the interrupt's, outside the logic state).
##
## The memory surface `m` provides rd8(o) / wr8(o, v) on WRAM offsets (bank $7E: 0..$FFFF).
extends RefCounted

const IDLE_HOOK := 0x80858B
## port-096: the joypad word's buttons (the $4218/$4219 layout read as a little-endian word, as stored at $0EC8)
const BUTTON := {"B": 0x8000, "Y": 0x4000, "Select": 0x2000, "Start": 0x1000, "Up": 0x0800, "Down": 0x0400,
		"Left": 0x0200, "Right": 0x0100, "A": 0x0080, "X": 0x0040, "L": 0x0020, "R": 0x0010}


## the button names of a pad word ("Start", "Start+R"; "none" for 0; unnamed low bits as hex)
static func button_names(word: int) -> String:
	var names: Array = []
	var rest := word & 0xFFFF
	for b in BUTTON:
		if rest & int(BUTTON[b]):
			names.append(b)
			rest &= ~int(BUTTON[b])
	if rest != 0:
		names.append("%04X" % rest)
	return "+".join(names) if not names.is_empty() else "none"


static func rd16(m, o: int) -> int:
	return int(m.rd8(o)) | (int(m.rd8(o + 1)) << 8)


static func wr16(m, o: int, v: int) -> void:
	m.wr8(o, v & 0xFF)
	m.wr8(o + 1, (v >> 8) & 0xFF)


## One NMI. `pad` is the joypad word the handler reads (I/O input). Returns {"dma": [...], "hook": int, "stop": ""}.
static func run(m, pad: int = 0) -> Dictionary:
	var out := {"dma": [], "hook": IDLE_HOOK, "stop": ""}
	var f3c: int = m.rd8(0x0F3C)                       # 80:825C LDX $0F3C (X 8-bit)
	if f3c == 0 and rd16(m, 0x00D9) != 0:          # 80:8261 LDA $D9 (16-bit)
		out.dma.append(["oam_chr", 0x15D8, 0x163E, 0xAC42])
	out.dma.append(["ppu_shadows", 0x0106, 0x0108, 0x010A, 0x010E, 0x0124])
	# 80:838E the CGRAM queue
	if m.rd8(0x0F3E) == 0:
		var x := rd16(m, 0x1292)
		var end := rd16(m, 0x1290)
		if x != end:
			var guard := 0
			while true:
				out.dma.append(["cgram", x])
				x = x + 7
				if x - 0xE0 >= 0:                  # CMP #$E0 / BMI: N clear -> TDA (D = 0)
					x = 0
				guard += 1
				if x == end:
					break
				if guard > 0x100:
					out.stop = "cgram queue 80:839B never reaches $1290"
					return out
			wr16(m, 0x1292, x)                       # 80:83D2 STX $1292
	# 80:83D5
	if f3c == 0:
		var x2 := rd16(m, 0x013B)
		var end2 := rd16(m, 0x013D)
		if x2 != end2:
			var guard2 := 0
			while true:
				out.dma.append(["vram", x2])
				x2 = (x2 + 8) & 0x1FF
				guard2 += 1
				if x2 == end2:
					break
				if guard2 > 0x100:
					out.stop = "vram queue 80:83E5 never reaches $013D"
					return out
			wr16(m, 0x013B, x2)                      # 80:841F STX $013B
		wr16(m, 0x1170, 0x000A)                      # 80:842A STY $1170
		var y := rd16(m, 0x1172)
		if y != rd16(m, 0x1174):
			m.wr8((0x11F7 + y) & 0xFFFF, 0xFF)       # 80:8437 STA $11F7,Y (8-bit)
			y = rd16(m, 0x1174)
			var xw := rd16(m, (0x11F6 + y) & 0xFFFF)
			var guard3 := 0
			while true:
				out.dma.append(["edit", xw, rd16(m, (0x1176 + y) & 0xFFFF)])     # 80:8440 / 8443
				y = (y + 2) & 0xFFFF
				xw = rd16(m, (0x11F6 + y) & 0xFFFF)
				guard3 += 1
				if guard3 > 0x100:
					out.stop = "edit ring 80:8440 never ends"
					return out
				if (xw & 0x8000) == 0:
					continue
				if y < 0x80:
					break
				y = 0
				xw = rd16(m, 0x11F6)
				if (xw & 0x8000) == 0:
					continue
				break
			wr16(m, 0x1174, y)                       # 80:845D STY $1174
	# 80:8460 the frame counter
	var c := (rd16(m, 0x0100) + 1) & 0xFFFF
	wr16(m, 0x0100, c)
	if c == 0:
		wr16(m, 0x0102, (rd16(m, 0x0102) + 1) & 0xFFFF)
	# 80:847A the joypad word
	var a := rd16(m, 0x0EC8) ^ rd16(m, 0x0104) ^ 0xFFFF
	wr16(m, 0x0104, a)
	wr16(m, 0x0EC8, pad & 0xFFFF)
	wr16(m, 0x0104, pad & a & 0xFFFF)
	# 80:84A9 the hook latch
	var h := rd16(m, 0x0128)
	if h != 0:
		wr16(m, 0x0125, h)
		wr16(m, 0x0126, rd16(m, 0x0129))
		wr16(m, 0x0128, 0)
	var hook: int = rd16(m, 0x0125) | (int(m.rd8(0x0127)) << 16)
	out.hook = hook
	if hook != IDLE_HOOK:
		out.stop = "NMI hook %06X (only the idle hook 80:858B is transcribed)" % hook
	return out
