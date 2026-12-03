extends RefCounted
## The demo path's shared state (port-049), a static holder like poweron/title/frame_state.gd:
##   title_exit    the frame the native title run leaves the title (30-title.gd publishes it at the main loop's
##                 load of the post scene, 80:8C74 -> 80:8CC1; 20-intro.gd ends on that frame)
##   demo          the 40-demo census (records taken, pictures, pipe waits and depth, the end-of-stream boundary
##                 and reason, a stop by name); the runner writes it into the open log (key "demo")
##   replay        the splash replay's census (its begin frame, the tape offset, the segments it re-ran)

static var title_exit := -1
static var demo := {}
static var replay := {}


static func reset() -> void:
	title_exit = -1
	demo = {}
	replay = {}
