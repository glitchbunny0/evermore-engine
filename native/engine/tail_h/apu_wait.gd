## apu_wait.gd - the sound driver's echo wait (mission port-230, tail H).
##
## 8C:84D3 (Apu_EchoWaitResync) spins on the APU's port $2142 until it answers the last value the driver left
## in dp $9F, at most $10000 tries (the 5-NOP pace of the loop's own instructions); an exhausted wait adopts
## the port's value into dp $9F. The port read is an event the port-219 recorder notes without a value (the
## original tests it with CMP, which keeps only flags), so the read seam cannot serve this head's calls: it
## stays unregistered, the model kept here for the seam that will serve flag-only reads.
extends "res://engine/chain/boot_blocks.gd"


## The echo wait (8C:84D3): the APU's port $2142 read until it matches dp $9F, or $10000 reads and the port's
## value adopted.
func apu_echo_wait() -> void:
	var expected := rd8(0x9F)
	for _try in range(0x10000):
		if rd8(0x2142) == expected:
			return
	wr8(0x9F, rd8(0x2142))
