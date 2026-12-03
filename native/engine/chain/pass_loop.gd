## pass_loop.gd — the pass loop 8E:E514..E538 between two frame-logic passes, native (mission port-043).
##
## Transcribed from the disassembly: the pass 8E:E3EF returns (RTL) to 8E:E518, then
##   8E:E518  LDA $7E22EA / BIT #$0008 / BEQ E538; LDA $7E22EA / BIT #$0010 / BEQ E538; LDA $7E22EA / BIT #$0020 /
##            BEQ E538; JSL 8E:E563; RTL            (the mode's exit: stops here by name)
##   8E:E538  JMP E4D9
##   8E:E4D9  LDA #$0002 / TRB $05A9 / BEQ E4F8      (the taken arm 8E:E4E1 sets dp $97/$98, $05A7, JSL 8E:A091:
##            stops by name)
##   8E:E4F8  LDA #$0004 / TRB $05A9 / BEQ E514      (the taken arm 8E:E500: stops by name)
##   8E:E514  JSL 8E:E3EF                           (return address 8E:E517 pushed)
## The absolute operands read bank $80's low-WRAM mirror (the pass returns on the dispatcher's data bank $80).
## The memory surface `m` provides rd8(o) / wr8(o, v) on WRAM offsets.
extends RefCounted


static func rd16(m, o: int) -> int:
	return int(m.rd8(o)) | (int(m.rd8(o + 1)) << 8)


## One pass loop between two passes on the memory surface `m`. Returns {"stop": "" or the arm that leaves the loop}.
## The pass loop's JSL 8E:E514 stores its return address 8E:E517 where the mode entry's first one left it
## (mode_blocks.gd mode_begin_pass): the same three bytes at the same place, so the chain's memory already holds them.
static func run(m) -> Dictionary:
	var a := rd16(m, 0x22EA)                                     # 8E:E518
	if (a & 0x0008) != 0 and (a & 0x0010) != 0 and (a & 0x0020) != 0:
		return {"stop": "8E:E533 JSL 8E:E563 (the mode's exit)"}
	# 8E:E4D9 LDA #2 / TRB $05A9 (16-bit read-modify-write)
	var w := rd16(m, 0x05A9)
	var z := (w & 0x0002) == 0
	w &= ~0x0002 & 0xFFFF
	m.wr8(0x05A9, w & 0xFF)
	m.wr8(0x05AA, (w >> 8) & 0xFF)
	if not z:
		return {"stop": "8E:E4E1 ($05A9 bit 1 arm: JSL 8E:A091)"}
	# 8E:E4F8 LDA #4 / TRB $05A9
	w = rd16(m, 0x05A9)
	z = (w & 0x0004) == 0
	w &= ~0x0004 & 0xFFFF
	m.wr8(0x05A9, w & 0xFF)
	m.wr8(0x05AA, (w >> 8) & 0xFF)
	if not z:
		return {"stop": "8E:E500 ($05A9 bit 2 arm: JSL 8E:A091)"}
	return {"stop": ""}
