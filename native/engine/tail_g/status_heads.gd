## status_heads.gd - the dog's status screen loop (mission port-228, tail G).
##
## The status screen of the dog (8E:9325 draws it with 8D:A7B9, 8D:AD91 runs it) is the boy's screen with the dog's
## cells; ring/ring.gd holds the loop for both (`status_loop`). This file gives the dog's loop its entry over the
## mode host, the way the original's caller enters it. Nothing here is wired into the engine's dispatch.
extends "res://engine/ring/ring.gd"


## 8D:AD91 - the dog's status loop: four colour records, the dog's stats on the bars, its worn piece's icon (object
## $06C3) in place of the weapon's, the cursor object; then a frame at a time the bars, the objects' scripts and
## sprites and the frame end until Y or START (R swaps to the boy's screen). Returns false when the loop stopped.
func dog_status_loop() -> bool:
	return status_loop(true)
