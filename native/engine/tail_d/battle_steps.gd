## battle_steps.gd — the capture timer and its damage arm (mission port-225, tail D).
##
## The 91:B35A / 91:B503 component: the capture hold on an entity counts frames in two words behind the
## direct-page pointers dp $60 (the held count) and dp $62 (the hold's release count), both pointing into the
## entity's record. The step 91:B35A counts the hold up and, once the release count reaches $01E0, releases the
## entity: the link word's bit 0 clears, the spread byte of the word behind the record's +$60 (read through the
## low work-RAM mirror at $000F) and a random draw pick a damage amount, the sting applies it (91:B503, which
## runs the readable direct apply 8F:C0D8 of the entity chain), and the release count resets. The damage arm
## 91:B503 holds the amount in dp $12 and skips entities whose flags word +$10 carries bit $20.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries. They run
## over the shared memory host on their own; the damage goes through the entity chain's readable apply.
extends "res://engine/hub/helpers.gd"

const B597 = preload("res://engine/entity/b597.gd")

const WRAM := 0x7E0000
const HELD_PTR := 0x0060
const RELEASE_PTR := 0x0062
const MIRROR_BASE := 0x8E000F
const DAMAGE_ARG := 0x0012


## 91:B503 - apply the damage `amount` to the entity `slot` through the sting's direct apply (8F:C0D8), unless
## the entity's flags word +$10 has bit $20 set (an immune marker): the amount is held in dp $12 as the caller
## hands it over.
func sting_apply(slot: int, amount: int) -> void:
	store(WRAM | DAMAGE_ARG, amount & 0xFFFF, 2)
	if rd16(WRAM | (slot + 0x10)) & 0x0020 != 0:
		return
	var chain = B597.new()
	chain.adopt(self)
	chain.apply_direct_damage(slot, amount & 0xFFFF)


## 91:B35A - one step of the capture hold on the entity `slot`, counting from `count`: the held count behind
## the dp $60 pointer takes count + 1, and while the release count behind the dp $62 pointer is below $01E0 it
## counts up and comes back as the new count. At $01E0 or past it the hold releases: the link word +$16 loses
## bit 0, the spread byte (the word at the mirror cell $000F + the record's +$60 word, shifted right four)
## and a random draw pick the damage amount, the sting applies it to the entity (91:B503) and the release
## count resets to zero. Returns zero after a release.
func capture_timer_step(count: int, slot: int, held_cell: int, release_cell: int) -> int:
	store(WRAM | (held_cell & 0xFFFF), (count + 1) & 0xFFFF, 2)
	var release := rd16(WRAM | (release_cell & 0xFFFF))
	if release < 0x01E0:
		store(WRAM | (release_cell & 0xFFFF), (release + 1) & 0xFFFF, 2)
		return (release + 1) & 0xFFFF
	store(WRAM | (slot + 0x16), rd16(WRAM | (slot + 0x16)) & 0xFFFE, 2)
	var link := rd16(WRAM | (slot + 0x60))
	var spread_word := rd16((MIRROR_BASE + link) & 0xFFFFFF)
	var spread := spread_word >> 4
	var drawn := random_step(((spread_word >> 3) & 1) == 1)
	var amount := ((int(drawn.value) & 3) - 2 + spread + (1 if drawn.carry else 0)) & 0xFFFF
	sting_apply(slot, amount)
	store(WRAM | (release_cell & 0xFFFF), 0, 2)
	return 0
