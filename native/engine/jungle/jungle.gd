## The jungle's bordered text window. Tile words come from the gated ROM's own operands;
## the native code builds a strip and queues its horizontal and vertical parts.
extends RefCounted


## Write the operand of an LDA-immediate as a word through the WRAM data port.
static func tile(h, site: int, count: int = 1) -> void:
	var word: int = h.rom16(site + 1)
	for k in count:
		h.port_store(0x802180, word & 0xFF, 1, site)
		h.port_store(0x802180, word >> 8, 1, site)


## 80:86B2: a strided transfer (Y low byte gives the VRAM increment mode).
static func queue_stride(h, size: int, mode: int) -> void:
	if h.rd8(0x800106) & 0x80:
		h.text_put_byte(0x800F3C, h.rd8(0x800F3C) + 1)
		h.port_store(0x802115, mode, 1, 0x8086B9)
		h.port_store(0x804315, size, 2, 0x8086B9)
		h.port_store(0x802116, h.rd16(0x2E), 2, 0x8086B9)
		h.port_store(0x804312, h.rd16(0x26), 2, 0x8086B9)
		h.port_store(0x804314, h.rd8(0x28), 1, 0x8086B9)
		h.port_store(0x804310, 0x1801, 2, 0x8086B9)
		h.port_store(0x80420B, 2, 1, 0x8086B9)
		h.text_put_byte(0x800F3C, h.rd8(0x800F3C) - 1)
		return
	var entry: int = h.rd16(0x80013D)
	h.text_put_byte(0x80013F + entry, mode)
	h.text_put_byte(0x800142 + entry, h.rd8(0x28))
	h.text_put(0x800140 + entry, h.rd16(0x26))
	h.text_put(0x800143 + entry, h.rd16(0x2E))
	h.text_put(0x800145 + entry, size)
	h.text_put(0x80013D, (entry + 8) & 0x01FF)


## 8C:B426 / B42F: build the current rectangle's frame and request its uploads.
static func border(h, rec: int) -> void:
	if h.text_field(rec, h.text_BOX_STATE) & h.text_STATE_NO_BORDER:
		return
	if h.has_meta("jungle_zone_change"):
		h.set_meta("jungle_scene_started", true)
	var width: int = h.rd16(0x06)
	var height: int = h.rd16(0x08)
	h.port_store(0x802182, h.rom16(0x8CB430), 2, 0x8CB42F)
	h.port_store(0x802181, h.rom16(0x8CB436), 2, 0x8CB42F)
	var middle: int = ((width >> 1) - 2) & 0xFFFF
	tile(h, 0x8CB43B)
	tile(h, 0x8CB449)
	if middle != 1:
		tile(h, 0x8CB462, middle if middle != 0 else 0x10000)
	if width & 1 == 0:
		tile(h, 0x8CB47A)
		tile(h, 0x8CB48F)
	if middle >= 1 and middle < 0x8000:
		tile(h, 0x8CB4A8, middle)
	tile(h, 0x8CB4B9)
	tile(h, 0x8CB4C7)
	tile(h, 0x8CB4D5)
	var sides: int = (height - 2) & 0xFFFF
	if sides != 0:
		tile(h, 0x8CB4EA, sides)
	tile(h, 0x8CB4FB)
	tile(h, 0x8CB509)
	if sides != 0:
		tile(h, 0x8CB51E, sides)
	tile(h, 0x8CB52F)
	tile(h, 0x8CB53D)
	tile(h, 0x8CB54B)
	if middle >= 1 and middle < 0x8000:
		tile(h, 0x8CB564, middle)
	if width & 1 == 0:
		tile(h, 0x8CB57E)
		tile(h, 0x8CB593)
	if middle >= 1 and middle < 0x8000:
		tile(h, 0x8CB5AC, middle)
	tile(h, 0x8CB5BF)
	tile(h, 0x8CB5CD)
	var product: int = h.text_multiply(((h.rd16(0x04) - 1) & 0xFFFF) | 0x2000)
	h.text_put(0x2E, h.text_sum([(h.rd16(0x02) - 1) & 0xFFFF, product, 0x0800]))
	h.text_put(0x26, h.rom16(0x8CB5F1))
	h.text_put(0x28, 0x007F)
	h.text_put(0x12, (width + 2) << 1)
	h.text_vram_transfer(h.rd16(0x12))
	var sum: int = h.rd16(0x12) + h.rd16(0x26)
	h.text_put(0x26, sum)
	h.text_put(0x2E, h.rd16(0x2E) + 0x20 + (1 if sum > 0xFFFF else 0))
	h.text_put(0x12, height << 1)
	queue_stride(h, h.rd16(0x12), 0x81)
	sum = h.rd16(0x12) + h.rd16(0x26)
	h.text_put(0x26, sum)
	h.text_put(0x2E, width + 1 + h.rd16(0x2E) + (1 if sum > 0xFFFF else 0))
	queue_stride(h, h.rd16(0x12), 0x81)
	h.text_put(0x26, h.rd16(0x12) + h.rd16(0x26))
	product = h.text_multiply(((h.rd16(0x04) + height) & 0xFFFF) | 0x2000)
	h.text_put(0x2E, h.text_sum([(h.rd16(0x02) - 1) & 0xFFFF, product, 0x0800]))
	h.text_vram_transfer((width + 2) << 1)
