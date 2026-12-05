## sprite_entries.gd — the object bank's two sprite request walks over the sprite pipeline's host (mission
## port-224, tail C).
##
## The sprite pass asks every object in play for its draw requests (8F:C5B3: each object's handler by its type
## word, then the two status panels at the screen's corners) and an object's request list is its own walk
## (8F:C801: the list's parts become draw requests around the object's placed position). The pipeline of the
## engine (sprites/requests.gd and the chain under it: the request records and their depth-sorted insert, the
## frame emit) holds both walks; the functions below are their readable entries.
##
## Nothing here is wired into the engine's dispatch.
extends "res://engine/sprites/tasks.gd"


## 8F:C5B3 - the draw requests of the sprite pass: every object in play (the active list from 7E:3DDF) runs the
## request handler of its type (written for the object, placed and gated, or with its request list), then the
## status panels the interface flags ask for (7E:0B77 enabled, 7E:0B29 bit 0, 7E:2261 bits 1 and 0 hiding the
## boy's and the dog's) are emitted at their corner positions.
func sprite_pass_requests() -> void:
	write_requests()


## 8F:C801 - the draw requests of a request list (the record in X: the part count at +2 and the 14-byte parts
## from +4): each part with a drawable key becomes a request record at the object's placed position plus the
## part's offsets, inserted by depth (80:9609).
func object_request_list(list: int) -> void:
	request_list(list)
