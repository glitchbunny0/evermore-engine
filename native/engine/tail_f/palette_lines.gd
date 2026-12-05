## tail_f/palette_lines.gd — the sprite palette cache's release routines (mission port-227).
##
## The object lists (active at $3DDF, inactive at $3DE1; each object's next link at +$5E) carry a palette line in
## +$75 and the working pair +$74 / +$0C. Three routines keep the cache's four record words ($127A..) honest:
## freeing the lines no listed object uses, and handing the objects drawn with line four back to their own line.
## Each head is one readable function named by what it does; the freeing pass is the entity chain's own readable
## model (entity/palette_request.gd), named here by its address.
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over the object pass host.
extends "res://engine/objpass/objpass.gd"

const TF_FIXED_LINE := 4                   # the cache line the release hands back
const TF_LINE_OWN := 0x75                  # object: the palette line the object itself owns
const TF_LINE_PAIR := 0x74                 # object: the line in use (low byte of the working pair)
const TF_LINE_DRAW := 0x0C                 # object: the line the draw reads
const TF_LIST_NEXT := 0x5E                 # object: the next link of its list


## 90:CE43 - free the palette lines no listed object uses: the use mask starts from the seed word at $1434, every
## listed object adds its line's mask from the table at 80:A8A0, and a cache record whose line bit is still clear
## is emptied. The routine is the entity chain's free_unused_palette_lines, named here by its address.
func release_unused_palette_lines() -> void:
	free_unused_palette_lines()


## 90:CED9 - hand line four back for both lists: every object of the active list and then of the inactive list
## goes through the one-list release (the index registers come back as they went in).
func release_line_four_from_both_lists() -> void:
	var active_first := get16(ACTIVE_HEAD)
	if active_first != 0:
		release_line_four_in_list(active_first)
	var inactive_first := get16(INACTIVE_HEAD)
	if inactive_first != 0:
		release_line_four_in_list(inactive_first)


## 90:CEF9 - walk one object list from `first` (a nonzero link): each object drawn with line four takes its own
## line (+$75) as both its working line (+$74) and its draw line (+$0C), and the walk follows the next link
## (+$5E) until it reaches zero. The body runs once before the first link is tested, as the original's does.
func release_line_four_in_list(first: int) -> void:
	var listed := first
	while true:
		if get8(listed + TF_LINE_PAIR) == TF_FIXED_LINE:
			var own := get8(listed + TF_LINE_OWN)
			put8(listed + TF_LINE_PAIR, own)
			put8(listed + TF_LINE_DRAW, own)
		listed = get16(listed + TF_LIST_NEXT)
		if listed == 0:
			break
