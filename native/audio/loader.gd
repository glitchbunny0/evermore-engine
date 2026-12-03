## loader.gd — the sound chip extension at run time (mission port-086; the web, port-117).
##
## The SoeAudio extension (audio/godot-host: the embedded bsnes SMP + DSP behind the module's C API) is loaded with
## GDExtensionManager.load_extension from native/audio/soe_audio.gdextension when its library exists; no editor
## import and no `.godot` directory are needed. `load_chip()` returns {"chip": a SoeAudio instance or null,
## "reason": why there is none}. A missing library, a failed load or a library without the bindings the feeder
## calls (an older build) all give null with the reason named.
##
## The web (port-117): the SAME extension as a web side module (audio/godot-host/build.sh --web, emscripten 4.0.20)
## inside Godot's official dlink web exports — the export itself loads it at startup
## (variant/extensions_support=true), so when the class already exists load_chip() takes it as loaded. When it does
## not, the loader names the library the running feature set needs (res://audio/bin/, the directory the manifest
## names: libsoe_audio.web.template_release.wasm32.so with the threads feature, its .nothreads.so without) and why
## there is no chip: the library is missing from the export (not built: run audio/godot-host/build.sh --web), or it
## is in the export but the export's own load failed (a library that is not a web side module, a template without
## extensions support — the browser console names the load error). load_extension stays a desktop path: on the web
## the export's startup load is the only one.
extends RefCounted

const MANIFEST := "res://audio/soe_audio.gdextension"
const LIBRARY := "res://audio/bin/libsoe_audio.linux.template_debug.x86_64.so"
const LIBRARY_WEB_THREADS := "res://audio/bin/libsoe_audio.web.template_release.wasm32.so"
const LIBRARY_WEB_NOTHREADS := "res://audio/bin/libsoe_audio.web.template_release.wasm32.nothreads.so"
const CLASS := "SoeAudio"
const NEEDED := ["power", "port_write", "set_dsp_fast", "point_blob", "point_smp_len", "run_bounded", "stall_pc",
		"guard_max_samples", "tap_arm", "tap_dump", "tap_total", "tap_pending", "tap_push", "tap_test", "tap_take"]


static func load_chip() -> Dictionary:
	if not ClassDB.class_exists(CLASS):
		if OS.get_name() == "Web":
			var lib := LIBRARY_WEB_THREADS if OS.has_feature("threads") else LIBRARY_WEB_NOTHREADS
			if not FileAccess.file_exists(lib):
				return {"chip": null, "reason": "extension not built (%s missing from the export; run audio/godot-host/build.sh --web)" % lib}
			return {"chip": null, "reason": "the export did not load the extension (web library %s is in the export but the class is missing; the browser console names the load error)" % lib}
		if not FileAccess.file_exists(LIBRARY):
			return {"chip": null, "reason": "extension not built (%s missing; run audio/godot-host/build.sh)" % LIBRARY}
		var status := GDExtensionManager.load_extension(MANIFEST)
		if not ClassDB.class_exists(CLASS):
			return {"chip": null, "reason": "extension did not load (load status %d)" % status}
	var chip = ClassDB.instantiate(CLASS)
	if chip == null:
		return {"chip": null, "reason": "extension class could not be instantiated"}
	for m in NEEDED:
		if not chip.has_method(m):
			chip.free()
			return {"chip": null, "reason": "extension lacks %s (an older build: run audio/godot-host/build.sh)" % m}
	return {"chip": chip, "reason": ""}
