## tail_f/camera_modes.gd — the camera and zone-mode setters of the map pass (mission port-227).
##
## Five small bank-$90 routines the map pass and the zone loader call: the plain camera-mode copy of the shown
## scroll into the shadow registers, the start of the camera shake, and the three zone-mode setups that seat the
## parallax rates and origin. The plain copy is the map pass chain's own readable model; the rest are written here.
##
## The zone-mode setups run on the loader's data bank ($90): their word stores to $2417 / $2419 are written at that
## bank, so on the board they land in the I/O window and not in the work RAM cells of the same low address
## (the stores to $14E6 fall in the low RAM mirror, which every bank sees). The bank is the loader's own (the caller
## sets it from its code bank), kept as a constant here and written through the host's bus store.
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over the map pass host.
extends "res://engine/mappass/mappass.gd"

const TF_WRAM := 0x7E0000
const TF_ZONE_LOADER_BANK := 0x90          # the data bank the zone-mode setups run on
const TF_SHAKE_COUNTER := 0xC3             # dp: the shake's enable word
const TF_SHAKE_REACH_X := 0x2409           # the shake's horizontal and vertical reach
const TF_SHAKE_REACH_Y := 0x240B
const TF_SHAKE_REACH := 4
const TF_RATE_X := 0x22FA                  # the signed rates the parallax multiplier takes
const TF_RATE_Y := 0x22FB
const TF_ORIGIN_X := 0x2417                # the parallax origin
const TF_ORIGIN_Y := 0x2419
const TF_ZONE_FLAG := 0x14E6               # the zone-mode flag word


func _tf_store_word(bank_bus: int, value: int) -> void:
	store(bank_bus, value & 0xFFFF, 2)


func _tf_zone_rates(rate: int) -> void:
	store(TF_WRAM + TF_RATE_X, rate, 1)
	store(TF_WRAM + TF_RATE_Y, rate, 1)


## 90:989C - start the camera shake: the shake's enable word (dp $C3) steps up by one and both reaches become four.
func camera_shake_start() -> void:
	store(TF_SHAKE_COUNTER, (rd16(TF_SHAKE_COUNTER) + 1) & 0xFFFF, 2)
	store(TF_WRAM + TF_SHAKE_REACH_X, TF_SHAKE_REACH, 2)
	store(TF_WRAM + TF_SHAKE_REACH_Y, TF_SHAKE_REACH, 2)


## 90:9A86 - zone mode with a fixed origin: both parallax rates become $10 and both origin words clear (the origin
## stores go out on the loader's data bank).
func zone_mode_fixed_origin() -> void:
	_tf_zone_rates(0x10)
	_tf_store_word((TF_ZONE_LOADER_BANK << 16) | TF_ORIGIN_X, 0)
	_tf_store_word((TF_ZONE_LOADER_BANK << 16) | TF_ORIGIN_Y, 0)


## 90:9A9D - the plain camera mode: the shown scroll (dp $59 / $5B less one line) copied into both backgrounds'
## shadow scroll registers. The routine is the map pass chain's scroll_copy, named here by its address.
func camera_mode_plain_copy() -> void:
	scroll_copy()


## 90:9AAF - zone mode with an offset origin: the zone flag becomes one, both parallax rates $10, and the origin
## words take $FEA0 and $FEB0. This setup stores the origin by long address, so the words reach the work RAM cells
## whatever the data bank (the flag store is bank-relative like the other setups').
func zone_mode_offset_origin() -> void:
	_tf_store_word((TF_ZONE_LOADER_BANK << 16) | TF_ZONE_FLAG, 1)
	_tf_zone_rates(0x10)
	_tf_store_word(TF_WRAM + TF_ORIGIN_X, 0xFEA0)
	_tf_store_word(TF_WRAM + TF_ORIGIN_Y, 0xFEB0)


## 90:9B40 - zone mode with a fast rate: the zone flag becomes one, both parallax rates $14, and both origin words
## clear (on the loader's data bank).
func zone_mode_fast_rate() -> void:
	_tf_store_word((TF_ZONE_LOADER_BANK << 16) | TF_ZONE_FLAG, 1)
	_tf_zone_rates(0x14)
	_tf_store_word((TF_ZONE_LOADER_BANK << 16) | TF_ORIGIN_X, 0)
	_tf_store_word((TF_ZONE_LOADER_BANK << 16) | TF_ORIGIN_Y, 0)
