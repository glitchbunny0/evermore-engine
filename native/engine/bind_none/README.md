# bind_none - thin entries (mission port-221)

Readable engine routines that were already in the engine but had no registry row, bound on their recorded calls by
`native/checks/calls/registry/bind_none.json`. A row points straight at the existing function when the call boundary
(registers in, cells and returns out) is the original's. Where it is not, one small entry here seats the original's
entry state (cells and registers the original reads) and calls the existing model; nothing is copied.

| file | host chain it extends | entries |
| --- | --- | --- |
| `pass_entries.gd` | the frame-logic pass host | colour blend, the map-rectangle fill (two entries) |
| `scene_entries.gd` | the scene change host | the zone loader's animated tiles |
| `vm_entries.gd` | the event VM's one-handler host | the property dispatch opcode, the object animation call |
| `entity_entries.gd` | the entity host | the per-head experience arms, the gated sting |
| `ring_entries.gd` | the ring's helper | the target list's carry form |
| `flight_entries.gd` | the flight helper | the mode-seven high-byte upload |
| `boot_entries.gd` | the boot host | the stored-stream copy of the decompressor |

The playthrough never calls these entries; the recorded-call check drives them.
