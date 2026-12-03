extends SceneTree
## The check path of the Godot demo picture provider (port-047): reads a capture-format-2 dir
## (wram.bin + wram.idx.jsonl as demo_picture_check.DeltaWriter writes them, events.jsonl,
## summary.json with "format": 2), calls provider.gd boundary(b, wram, events) once per record and
## renders each picture in-process through composer.gd (demo.gdshader). frames.jsonl and img/ are
## never opened.
##
## Usage (absolute paths; xvfb + opengl3):
##   xvfb-run -a godot --path native --rendering-driver opengl3 --script res://poweron/demo/record_job.gd -- \
##       cap=<capture dir> gen=<gen root>/42-demo/demo_provider rom=<ROM file> out=<rgb file> \
##       [first=<first picture>] [last=<last picture>] [stream=<DPS1 file>] [census=<json file>] [neg=<spec>]
##
## The events of record b are the rows labelled b (rows labelled before the first record go with it).
## out: per picture 256*224 RGB8. stream (diagnostic): the provider's stores in compose_job.gd's DPS1
## format, for a byte compare against demo_picture_check.py build_stream. census: pictures, the event
## census, sources, cell live ranges, wall times, the refusal.
## neg (the check's negatives, applied to one record before boundary() sees it):
##   cell:B:ADDR[:MASK]  WRAM byte ADDR (hex offset into the 128 KiB image) of record B xor MASK (hex, 01)
##   drop:B:I            event I of record B dropped
##   order:B             record B+1 handed over before record B
##   key:B:I:KEY         key KEY erased from event I of record B
## A provider refusal prints "REFUSED <name>: ..." and exits 2.

const Provider := preload("res://poweron/demo/provider.gd")
const Composer := preload("res://poweron/demo/composer.gd")

var out: FileAccess
var stream: FileAccess
var comp
var prov
var drawn := 0


func _init() -> void:
	var opts := {}
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		var i := s.find("=")
		if i < 0:
			printerr("record_job: bad argument " + s)
			quit(3)
			return
		opts[s.substr(0, i)] = s.substr(i + 1)
	for k in ["cap", "gen", "rom", "out"]:
		if not opts.has(k):
			printerr("record_job: missing " + k + "=")
			quit(3)
			return
	call_deferred("_run", opts)


func _refuse(msg: String, census_path: String, extra: Dictionary) -> void:
	print("REFUSED " + msg)
	if census_path != "":
		extra["refused"] = msg
		var c := FileAccess.open(census_path, FileAccess.WRITE)
		c.store_string(JSON.stringify(extra, " ", true))
		c.close()
	quit(2)


func _sink(picture: int, regs: Dictionary, vram: PackedByteArray, vd: Array, cg: PackedByteArray, cd: Array,
		oam: PackedByteArray) -> void:
	comp.apply(picture, regs, vram, vd, cg, cd, oam)
	if stream != null:
		var ofs: Array = regs["ofs"]
		var vr := _runs(vd)
		var cr := _runs(cd)
		stream.store_32(picture)
		for k in ["inidisp", "tm", "ts", "cgwsel", "cgadsub", "obsel", "bg3prio"]:
			stream.store_8(int(regs[k]))
		stream.store_8(1 if oam.size() == 544 else 0)
		for v in ofs:
			stream.store_16(int(v) & 0xFFFF)
		stream.store_16(int(regs["coldata"]))
		stream.store_16(vr.size())
		stream.store_16(cr.size())
		for r in vr:
			stream.store_16(r[0] & 0x7FFF)
			stream.store_16(r[1] - r[0])
			stream.store_buffer(vram.slice(2 * r[0], 2 * r[1]))
		for r in cr:
			stream.store_16(r[0] & 0xFF)
			stream.store_16(r[1] - r[0])
			stream.store_buffer(cg.slice(2 * r[0], 2 * r[1]))
		if oam.size() == 544:
			stream.store_buffer(oam)


static func _runs(sorted_idx: Array) -> Array:
	var rs := []
	for a in sorted_idx:
		if rs.size() > 0 and rs[-1][1] == a:
			rs[-1][1] = a + 1
		else:
			rs.append([a, a + 1])
	return rs


func _run(opts: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var cap: String = opts["cap"]
	var census_path: String = opts.get("census", "")
	var summ = JSON.parse_string(FileAccess.get_file_as_string(cap.path_join("summary.json")))
	if typeof(summ) != TYPE_DICTIONARY or int(summ.get("format", 0)) != 2:
		_refuse("capture-format: %s is not capture format 2" % cap, census_path, {})
		return
	if summ.has("provider") and not (String(summ["provider"]) in ["native", "recorded"]):
		_refuse("capture-format: %s provider '%s' is neither native nor recorded" % [cap, summ["provider"]],
			census_path, {})
		return
	prov = Provider.new()
	var why: String = prov.setup(opts["gen"], opts["rom"])
	if why != "":
		_refuse(why, census_path, {})
		return
	prov.first_picture = int(opts.get("first", "0"))
	prov.last_picture = int(opts.get("last", "-1"))
	comp = Composer.new()
	comp.setup(root)
	prov.sink = Callable(self, "_sink")
	out = FileAccess.open(opts["out"], FileAccess.WRITE)
	if opts.has("stream"):
		stream = FileAccess.open(opts["stream"], FileAccess.WRITE)
		stream.store_buffer("DPS1".to_ascii_buffer())
	# the records' events, by label
	var idx := []
	for line in FileAccess.get_file_as_string(cap.path_join("wram.idx.jsonl")).split("\n", false):
		idx.append(JSON.parse_string(line))
	var first_b := int(idx[0]["f"])
	var evs := {}
	var nev := 0
	for line in FileAccess.get_file_as_string(cap.path_join("events.jsonl")).split("\n", false):
		var e = JSON.parse_string(line)
		var lab := int(e["f"])
		if lab < first_b:
			lab = first_b
		if not evs.has(lab):
			evs[lab] = []
		evs[lab].append(e)
		nev += 1
	var t_parse := Time.get_ticks_msec() - t0
	var neg := String(opts.get("neg", ""))
	var np := neg.split(":")
	var nk := np[0] if neg != "" else ""
	var nb := int(np[1]) if np.size() > 1 else -1
	var held := []          # the order negative's held-back record
	var wf := FileAccess.open(cap.path_join("wram.bin"), FileAccess.READ)
	var cur := PackedByteArray()
	var zero := PackedByteArray()
	zero.resize(1024)
	zero.fill(0)
	var last_rec := -1
	for r in idx:
		var b := int(r["f"])
		if prov.last_picture >= 0 and b + 1 > prov.last_picture:
			break
		wf.seek(int(r["off"]))
		var x := wf.get_buffer(int(r["len"])).decompress(0x20000, FileAccess.COMPRESSION_DEFLATE)
		if x.size() != 0x20000:
			_refuse("capture-wram: record b%d decompresses to %d bytes" % [b, x.size()], census_path, {})
			return
		if cur.size() == 0:
			cur = x
		else:
			for c in range(128):
				var o := c * 1024
				if x.slice(o, o + 1024) != zero:
					for j in range(0, 1024, 8):
						cur.encode_s64(o + j, cur.decode_s64(o + j) ^ x.decode_s64(o + j))
		var rec_w := cur
		var rec_e: Array = evs.get(b, [])
		if nk == "cell" and b == nb:
			rec_w = cur.duplicate()
			var addr := np[2].hex_to_int()
			var mask := np[3].hex_to_int() if np.size() > 3 else 1
			print("NEG %s: record b%d WRAM byte %05X %02X -> %02X (picture f%d)" % [neg, b, addr, rec_w[addr],
				rec_w[addr] ^ mask, b + 1])
			rec_w[addr] = rec_w[addr] ^ mask
		elif nk == "drop" and b == nb:
			rec_e = rec_e.duplicate()
			var i := int(np[2])
			print("NEG %s: record b%d event %d of %d dropped: %s" % [neg, b, i, rec_e.size(), JSON.stringify(rec_e[i]).left(160)])
			rec_e.remove_at(i)
		elif nk == "key" and b == nb:
			rec_e = rec_e.duplicate(true)
			var i := int(np[2])
			print("NEG %s: record b%d event %d (%s) key '%s' erased" % [neg, b, i, rec_e[i]["kind"], np[3]])
			rec_e[i].erase(np[3])
		var batch := [[b, rec_w, rec_e]]
		if nk == "order" and b == nb:
			held = [b, rec_w.duplicate(), rec_e]
			print("NEG %s: record b%d held back, record b%d handed over first" % [neg, b, b + 1])
			continue
		if held.size() > 0:
			batch.append(held)
			held = []
		for rec in batch:
			var before: int = prov.pictures
			prov.boundary(rec[0], rec[1], rec[2])
			if prov.error != "":
				_refuse(prov.error, census_path, {"census": prov.census, "pictures": prov.pictures})
				return
			last_rec = rec[0]
			if prov.pictures > before:
				await RenderingServer.frame_post_draw
				out.store_buffer(comp.image())
				drawn += 1
	out.close()
	if stream != null:
		stream.close()
	var wall := Time.get_ticks_msec() - t0
	var info := {"pictures": drawn, "first_picture": prov.first_picture, "last_record": last_rec,
		"events_read": nev, "census": prov.census, "sources": prov.sources, "live": prov.live,
		"stats": prov.stats, "parse_ms": t_parse, "wall_ms": wall, "pending_text": prov.tq.size()}
	if census_path != "":
		var c := FileAccess.open(census_path, FileAccess.WRITE)
		c.store_string(JSON.stringify(info, " ", true))
		c.close()
	print("record_job: pictures %d last_record b%d events %d parse_ms %d wall_ms %d" % [drawn, last_rec, nev,
		t_parse, wall])
	quit(0)
