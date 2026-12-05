# Cluster C: the map screen's per-frame pass

> port-212. One closed component of fifteen routines under the map screen pass's root 90:983E, the code the map
> screen runs once per frame while it is open. This folder holds the readable entry of every head; the registry
> `native/checks/calls/registry/cluster_c.json` binds the heads that the fixed sessions actually call to the
> recorded-call check. The four heads no session ever enters (the three camera-effect arms 80:8E51, 91:BCB3,
> 91:BCF4 and the edit-script step 90:A73E) have their readable entries here but no registry row: no recorded
> call of them can exist.

The component in one walk: the palette gate (90:CBB8) reloads the zone's colours when the palette generation
moved on and ages the colour cycles; the edit scheduler (90:A421) starts due map edits; the zone animation
(90:A1B9, outside this folder) steps; the edit-script scanner (90:A6F4) walks its slot cursor, running the
changed-cell step (90:A73E) for a pending script; the camera shake (90:98AA) draws its two offsets; a nonzero
camera effect takes one of three arms (80:8E51 empties the sprite cache's free rings, 91:BCB3 fills the
line-scroll noise table, 91:BCF4 advances it); the followed camera (90:9E98) publishes the shown scroll through
its dead-zone follow (90:9FCE); the camera mode dispatches through the table at $90:8E6D (the plain copy
90:9A9D or the parallax copies, both outside this folder); the visible map streams into its row and column
buffers (90:98FF through 90:99A1 and 90:9A00); and the edits apply (90:A4AB, outside this folder).

Entries whose readable model already lives on the map pass chain run that model and say so in their doc
comment; the arms that model stops on are written here from the original's disassembly and call the readable
callees they name across the engine (the ring's zone colours, the small pass's colour blend, the sprite
system's palette upload, the flight helper's cache release). The hardware multiplier stores of the shake and
the streaming go through the chain's port seam; no entry of this component writes a PPU, DMA or APU register
(the census's hardware flags on 90:98AA, 90:99A1, 90:9A00 and 91:BCB3 are data-bank-relative absolute stores:
the multiplier mirrors through bank $8E and the shake's line table lives in WRAM at $7E:2110).

Nothing here is wired into the engine's dispatch: the live playthrough keeps running the map pass through
`engine/mappass/` and the ring.
