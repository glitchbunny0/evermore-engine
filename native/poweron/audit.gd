extends RefCounted
## Power-on file-open audit registry (anti-playback guard).
##
## The ONE sanctioned way the power-on runner and every scene segment log a
## file open (pattern: native/scripts/title_scene.gd _audit_open). The
## runner collects the entries and writes them to the file named by
## POWERON_OPEN_LOG when it finishes; measure.py refuses the whole run
## (value 0, exit 4) if any logged path lies inside the oracle reference
## store or another forbidden directory.
##
## A segment that opens a file WITHOUT logging it here is a contract
## violation of the segment interface (native/poweron/segments/README.md).

static var opened: Array = []

## log one file open (path as given to the FileAccess/DirAccess call)
static func log_open(path: String, purpose: String) -> void:
	opened.append({"path": path, "purpose": purpose})

## drop every logged entry (the runner calls this before the first frame)
static func reset() -> void:
	opened = []
