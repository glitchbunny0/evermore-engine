## test_rng.gd — headless job runner and self-tests for native/engine/rng.gd (mission port-007).
##
## usage: godot --headless --path native --script res://engine/test_rng.gd -- JOB.json OUT.json
##
## JOB.json keys (all optional):
##   seed            explicit four words (overrides resource)
##   resource        path of the seed resource (rng_seed.json); seed = seed_from_power_on(resource)
##   carries         [c0, c1, ...] entry carries; chain[k] = state before call k (chain[0] = seed); chain has
##                   len(carries)+1 entries, the last one is the state after the last call
##   pairs           [[[w0,w1,w2,w3], carry], ...]; pair_next[k] = step_words(state_k, carry_k)
##   synthetic       same shape as pairs (synthetic cases for the second method)
##   boot_cases      [boot dictionary, ...]; boot_c16[k] = NativeRng.boot_c16(boot_cases[k])
## OUT.json keys: selftests [[name, pass], ...], seed, c16 (boot value), chain, pair_next, synthetic_next, boot_c16.
extends SceneTree

const NativeRng = preload("res://engine/rng.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- JOB.json OUT.json")
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		printerr("job unreadable: " + args[0])
		quit(2)
		return
	var out := {"selftests": _selftests()}
	var seed := PackedInt32Array()
	if job.has("seed"):
		seed = _words(job.seed)
	elif job.has("resource"):
		var rng := NativeRng.new()
		seed = rng.seed_from_power_on(str(job.resource))
		if seed.size() != 4:
			out["error"] = "seed refused"
			_write(args[1], out)
			quit(3)
			return
		var res := NativeRng.load_seed_resource(str(job.resource))
		out["c16"] = NativeRng.boot_c16(res.boot)
	out["seed"] = _arr(seed)
	if job.has("carries") and seed.size() == 4:
		var chain := []
		var st := seed
		chain.append(_arr(st))
		for c in job.carries:
			st = NativeRng.step_words(st, int(c))
			chain.append(_arr(st))
		out["chain"] = chain
	if job.has("pairs"):
		out["pair_next"] = _next(job.pairs)
	if job.has("synthetic"):
		out["synthetic_next"] = _next(job.synthetic)
	if job.has("boot_cases"):
		var vals := []
		for b in job.boot_cases:
			vals.append(NativeRng.boot_c16(b))
		out["boot_c16"] = vals
	_write(args[1], out)
	quit(0)


func _next(cases: Array) -> Array:
	var res := []
	for case in cases:
		res.append(_arr(NativeRng.step_words(_words(case[0]), int(case[1]))))
	return res


func _words(values: Array) -> PackedInt32Array:
	var words := PackedInt32Array()
	for v in values:
		words.append(int(v))
	return words


func _arr(p: PackedInt32Array) -> Array:
	var a := []
	for v in p:
		a.append(int(v))
	return a


func _write(path: String, out: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()


## Known answers that need no ROM constants: a hand-run of the four rounds on zeros.
func _selftests() -> Array:
	var r := []
	# zeros, carry 0 -> zeros
	var z := PackedInt32Array([0, 0, 0, 0])
	r.append(["zeros_carry0", NativeRng.step_words(z, 0) == PackedInt32Array([0, 0, 0, 0])])
	# zeros, carry 1: round 1 stores 1 into word 3; round 4 adds word 3 into word 0 -> [1, 0, 0, 1]
	r.append(["zeros_carry1", NativeRng.step_words(z, 1) == PackedInt32Array([1, 0, 0, 1])])
	# word 0 = 0x8000, carry 0: round 2 copies 0x8000 into word 2, round 3 into word 1 (both through the adds);
	# round 4 rotates out 1 -> word 3 += 1 (0 -> 1), then word 0 = 0 + 1 + 1 = 2
	var t := PackedInt32Array([0x8000, 0, 0, 0])
	r.append(["rot_out_inc", NativeRng.step_words(t, 0) == PackedInt32Array([2, 0x8000, 0x8000, 1])])
	# the value returned by step() is word 0 after the call
	var rng := NativeRng.new()
	rng.set_words(PackedInt32Array([0, 0, 0, 0]))
	r.append(["step_returns_w0", rng.step(1) == 1])
	return r
