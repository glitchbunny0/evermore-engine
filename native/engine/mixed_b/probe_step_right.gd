## probe_step_right.gd — the walk probe's one-step entry for the right (mission port-241, mixed set B).
##
## The one-step probe (8F:9E74) pushes a count of one and picks its direction's border pre-check through the table at
## 8F:A399; the up-right pre-check (8F:9E96) tests the row and falls into the right one, which tests the column. The
## step body and its direction arms are held by the entity host chain (cluster_d/move_probe.gd and the walk probe
## under it); the function below is the readable entry of the right pre-check. The direction comes in X, as the
## probe's table dispatch leaves it (right, or up-right when the row test fell through).
##
## Nothing here is wired into the playthrough: the recorded-call check drives this entry.
extends "res://engine/cluster_d/move_probe.gd"


## 8F:9E9A - the one-step probe's column test toward the right: refused when the cell's column (dp $66) is the last
## one, else the step body takes one step in the direction in X.
func probe_step_toward_right(direction: int) -> bool:
	if rd8(CELL_COLUMN) == GRID_LAST:
		return false
	return walk_steps(direction & 0xFF, 1)
