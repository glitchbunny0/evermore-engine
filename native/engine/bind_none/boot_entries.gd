## boot_entries.gd - thin entries of the bind_none cards over the boot host (mission port-221).
##
## The decompressor's stored-stream arm keeps its source in the direct-page pointer (dp $36 with its bank dp $38) and
## its length in the packed-size cell; the readable arm takes the source as a value.
extends "res://engine/chain/boot_host.gd"


## 8C:9C46 - format 0 of the decompressor: the stored words copied from the header's end to the output. The source is
## the pointer the decompressor holds (dp $36, bank dp $38).
func stored_copy_entry() -> void:
	boot_stored_copy(boot_read("packed_src") | ((boot_read("packed_bank") & 0xFF) << 16))
