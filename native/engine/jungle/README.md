# Jungle opening text

The opening scene uses the existing text and nested-pass engines. `jungle.gd`
provides the bordered window strip and its strided VRAM transfer request. Tile
words are read from the gated ROM's immediate operands, not copied into source.
The memory layout and queues remain shared with the text host.

`text_hosts.gd` invokes the border during the open and close animations, preserves
rectangle scratch around nested passes, and blinks the confirm marker while it
waits on the text input latch. Directions are not filtered by this module: the
original scene state decides when an entity can react to them.

The object-pass host's named hand-over gate is opened by the first bordered text
call after the jungle zone change. Its next striking-box entry stops by name;
it does not use a frame threshold or a pad condition.

## Recorded-call checks

Run `test_jungle.gd` headless with a private job giving `rom` and `calls`. The
calls file contains the original call's entry and exit WRAM images plus its
entry registers. The harness runs the native border, strided queue, or blank
marker and compares the resulting image outside the call's stack scratch.
Capture scripts, jobs, expected images and results live only in the mission's
receipts directory. Preempted calls are not fixtures for this isolated harness;
the full scene replay checks interrupt placement separately.
