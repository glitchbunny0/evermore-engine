# The ring menu (`ring.gd`)

Mission port-146. In the jungle a Y press opens the ring of commands of the character you control: the pass loop
between two frame-logic passes (8E:E514..E538, `chain/pass_loop.gd`) finds the Y request bit of `$05A9` and takes its
ring arm (8E:E4E1 for the boy, 8E:E500 for the dog). `chain/runner.gd` (`run_ring_menu`) runs the arm natively with
`ring.gd` on the chain's host, then the loop goes on with the next pass (the arm's `JMP E514`).

## What runs

| Original | `ring.gd` | What it does |
| --- | --- | --- |
| 8E:E4E1 / 8E:E500 | `pass_loop_arm` | the character's ring table (dp `$97`) and the character (`$05A7`) |
| 8E:A091 | `gate` | no ring while the screen is blanked or dimmer than brightness 8, or the rings are locked |
| 8C:C906 / 8C:C920 | `open_text_record` / `close_text_record` | the text record's open bit around the ring |
| 8E:A0B3 | `run_ring` | the ring: gathering, palettes, dimming, icons, the opening, the title box, the handler, the closing |
| 8E:99D2 | `gather_items` | the item entries of the rings |
| 8E:9B6F, 8C:C7BB, 8C:C7DE | `gather_spells`, `count_flags`, `sum_counters` | the spell entries |
| 8E:9B3A | `gather_allies` | the ally entries |
| 90:CCD8 / 90:CC8C | `reset_sprite_palettes` / `restore_sprite_palettes` | the characters' sprite palettes for the ring and back |
| 90:D013 | `dim_screen` | the staged colours halved and queued: the dimmed screen |
| 90:D043 | `zone_colours` | the zone's colour records back into the staging buffer, queued |
| 8E:AEBC, 90:CF10, 90:CFDB | `create_icons`, `palette_slot`, `load_palette` | one icon object per entry, its palette slot |
| 8E:B0CF / 8E:B1DA | `open_spin` / `close_spin` | the ring shrinks in turning / grows out turning |
| 8E:A3EB | `ring_handler` | per entry: the title box cleared (8C:B2F2) and the entry's name drawn (8C:A198) |
| 8E:ADBC | `input` | frames until a button: Right spins, Y leaves, Up/Down with one ring do nothing |
| 8E:AF1E | `spin` | the cursor one entry back (wrapping), the ring turns to it |
| 8E:AE85 | `frame` | one ring frame: map step, centre sprite, icons, sprite pass, frame wait |
| 90:987B | `map_step` | the map pass's camera, camera mode, streaming and edits (`mappass/system.gd` routines) |
| 8E:B520 | `centre_sprite` | the sprite at the ring's centre |
| 8E:B33D, 90:81BD | `place_icons`, `emit_object` | the icons on the ring from the sine table, their scripts and sprites |
| 8E:A0DE | `ring_around_character` | (port-147) the ring around its owner at the owner's ring position: icons, opening, title box |
| 8E:A201 | `ring_commands` | (port-147) the ring's handler by ring and what its answer asks: Down, Up, X, the close |
| 8E:A216 / 8E:A25A | `next_ring` | (port-147) the character's next / previous ring with entries (the table wraps) |
| 8E:B19B | `step_in` | (port-147) Down: a frame at radius $15 before the next ring's opening spin |
| 8E:B232 | `switch_spin` | (port-147) Up: the new ring in three frames (radius $15, $2A, $2C), resting at $2A |
| 8E:A32E | `ring_commands` | (port-147) X: the other character's ring (its owner and ring table), on at 8E:A0DE |
| 90:CD0F | `free_palette_slots` | (port-147) the three ring palette slots free |
| 8E:A456 | `weapon_handler` | (port-147) the weapon ring: the name and the attack of the weapon in hand `->` the entry's |
| 80:B255 / 80:B2B9 | `number_text` / `number_bcd` | (port-147) a number as decimal text (groups of three) / its BCD digits |
| 8E:B458 | `icon_mark` | (port-147) the mark beside the entry in hand / worn on a ring with flags `$7C` |
| 8E:92AE | `status_screen` | (port-147) B on the first entry: the ring's level left, the fade, the map buffer cleared, the status screen's picture (8C:BB0A), draw and loop, and leaving it (`status_leave`) |
| 8D:9F56 / 8D:A068 | `status_draw` / `status_draw_rows` | (port-147) the status screen's boxes, the name and its possessive, the row titles, the counters, health, stats, experience, the weapon's name and the stat values (blanked: the NMIs of the frames it outlasts come inside it, `status_nmi_point`) |
| 8D:A50F | `status_loop` | (port-147) the five colour loads, the stat bars' objects, the weapon's icon and the cursor object; a frame at a time until Y or START |
| 8D:AF3E / 8D:A78B | `status_loop` | (port-158) R inside a status screen: the fade out, a frame, the map buffer cleared, the other character acting (`$4C`) and its status drawn (the boy's from the dog's screen, the dog's from the boy's), the screen on again, and the other character's loop from its head (the original jumps to it), so the screens keep swapping while R is pressed |
| 8E:92F1 | `status_leave` | (port-147) leaving the status screen: the fade, a frame, the map buffer cleared, the display registers (8E:E08B); the zone's picture again (90:92CC) stops by name |
| 90:817B / 8D:AF6C / 8C:BA02 | `script_record` / `status_frame_sprite` / `status_frame` | (port-147) an object's script record; the screen's frame sprite; the brightness step and the frame wait |
| 8E:E53B / 80:85D8 | `fade_out` / `blank_screen` | (port-147) the screen fades out a step a frame, then blanks |
| 8C:B2EA | `clear_map` | (port-147) the map buffer from the PPU product (8C:B3B2), queued (8C:B397) |
| 8E:AE05 / 8E:AE79 | `input` | (port-147) B leaves with the entry's command; X leaves for the other character's ring |
| 8E:AE13 / 8E:AE42 | `input` | (port-159) on a ring with flag bit 1: B on an entry not marked marks it (`$0BFB`, the cursor's index; the input goes on), B on the marked one takes the mark back and answers B; Y with an entry marked takes the mark back (the input goes on), Y with none marked leaves (the latch cleared by the mark's word, `$FFFF`: every button) |
| 8E:A514 / 8E:91AC | `weapon_take` | (port-159) B answered on the weapon ring: the sound `$12`, the entry's weapon stored for play (`$7E2441`) and the ring left straight to play (`ring_leave_to_play`, 8E:AD67); the empty hand (`$1A`: 8E:9A2F) stops by name |
| 8D:8600 / 8D:867F | `windows.gd` `behaviour_step` | (port-159) Down or Right / Up or Left in the behaviour window: the sound 3, then the selected row's setting one step on or back: the boy's marker (`$0B09`, row 0: 8D:861B / 8D:869A) and the dog's (`$0B0D`, row 2: 8D:862D / 8D:86A9) below 7 / not below 0, the boy's scale (`$0B0B`, row 4: 8D:863F / 8D:86B8) and the dog's (`$0B0F`, row 6: 8D:865E / 8D:86C8) by 2 up to twice the level plus 2 (the weapon in hand's level, the dog's `$0B08`) / not below 0 |
| 8D:86DD | `windows.gd` `behaviour_loop` | (port-159) B in the behaviour window: the sound `$12` and the next row (`$0D13` + 2, round the four rows) |
| 8E:AFF4 | `spin_back` | (port-149) Left: the cursor one entry on (wrapping), the ring turns the other way; held, a further step |
| 8E:A43E | `ring_handler` | (port-149) B: the entry's command by the table 8E:A444 (status screen, weapon skills, behaviour, window design, target) |
| 8E:939C / 8E:9450 / 8E:9534 | `weapon_skills` / `behaviour_window` / `window_design` | (port-149) the full screens' shared head (`full_screen_enter`), their draw and loop (`windows.gd`), the status screen's leave |
| 8D:88C6 / 8D:8B80 / 8D:90F6 | `windows.gd` `skills_frame` / `sword_page` / `skills_loop` | (port-149) the weapon-skill window: frame, panels and boxes; the sword page (names, levels, progress); the loop (icons, hint 8D:9202, hand icon 8D:936A, header sprites 8D:93B4, highlight 8C:BA8C) until Y or START |
| 8D:8274 / 8D:8584 | `windows.gd` `behaviour_frame` / `behaviour_loop` | (port-149) the behaviour window: colours, panels, boxes, title, hint, digit columns; the loop (markers 8D:8734, arrows 8D:870E, header 8D:8817, labels 8D:8851) until Y or START |
| 8E:917A | `target_choice` | (port-149) the target choice's mode and list; the choice itself (8C:8C6A) stops by name |
| 8E:94C2 | `controller_edit` | (port-151) B on the controller entry: the full screens' head, the controller edit's draw and loop (`windows.gd`), the status screen's leave |
| 8D:9C9E / 8D:9E06 | `windows.gd` `controls_draw` / `controls_name` | (port-151) the controller edit: layout, panels, title, the configuration's name box and hint; the configuration's name by `$0B21` |
| 8D:9E23 / 8D:9EEC | `windows.gd` `controls_loop` / `controls_masks` | (port-151) a frame at a time the pad's picture (8D:9E8A, by the configuration's routine 8D:9EAD), the sound mode's sprite (8D:9F23), the back sprite (8D:9F06); a direction switches the configuration (`$0B21` bit 1) and the buttons the control code reads (`$0B25` the special action, `$0B23` running: `objpass/anim.gd` reads both); SELECT switches the sound mode (bit 0 of `$30:6000`) and sends command `$16` (8C:84F1, `objpass/sound.gd`); Y or START leave |
| 8D:9A71 | `windows.gd` `design_draw` | (port-151) the window design screen: the pattern's tile (C4:`[$0B15]` to VRAM `$1F78`), the frame (8C:AFDD by `$0B17`), panels, the sample box (8C:B3C3) and its frame (8C:B42F, `sample_frame`), title and hint |
| 8D:9BBB / 8D:9C64 | `windows.gd` `design_loop` / `design_sprites` | (port-151) Left / Right the pattern (`$0B15`, `$10` a step, wrapping), Up / Down the frame (`$0B17`, 2 a step, wrapping); Y or START leave (the original leaves on START: measured) |
| 8C:AFDD | `windows.gd` `frame_load` | (port-151) the frame's colours and tiles by `$0B17` (`chain/mode_blocks.gd` `mode_init_text_windows` reads the same on every later full screen and on the way back to play) |
| 8E:A2CF | `ring_commands` | (port-151) a command back to its ring (the target choice's Y): the palette slots free, the icons, the switch spin, the same ring's handler |
| 8C:8C6A | `choose_target` | (port-151) the target choice: the cursor object, its colours, the first target (8C:8AB7); per frame the banner (8C:8D7D), the cursors (8C:8C2D) and a pass of play under the banner (8E:E48C, `play_under_banner`); Up / Left the previous target (8C:8B00), Down / Right the next (8C:8AD3), Y back to the ring, B the target chosen |
| 8C:89F6 / 8C:8AE8 | `can_target` / `scan_targets` | (port-151) whether an entity can be chosen under the mode `$05AD`; the first that can along the entity list |
| 8C:8B39 | `all_targets` | (port-203) the target choice over every target in view: the list filled with every entity that can be chosen (at most eight); with one, the first target (8C:8AB7); the group choice 8C:8B95 stops by name |
| 90:9D4A | `wave_camera` | (port-203) the waving background's camera mode in the ring's map step: the scroll copies and the line table by the step tables |
| 80:AD27 / 80:ACF4 | `product_wide` / `product_byte` | (port-203) the wide product of a word and dp `$06` by two byte products on the hardware multiplier |
| 8E:AD67 | `ring_leave_to_play` | (port-151) a chosen target: the ring left straight to play (no closing spin) |
| 8E:E48C | `play_under_banner` | (port-152) a pass of play under the banner: 8C:CA8E, the camera step 90:987B (`camera_call`, the ring's `map_step`), the sprite pass 8F:C5B3 / 80:96BA / 80:8FED, the entity loop 8F:97C8, the direct-page word `$7E` kept around them; each call a top-level call of the pass skeleton's kind (`pass/skeleton.gd` `call_system`) with the host's call hooks |
| 8E:9325 | `dog_status_screen` | (port-156) B on the dog's first entry: the status screen's head and leave with the dog acting (`$4C`), the dog's draw and loop |
| 8D:A7B9 / 8D:A8CB / 8D:ABD8 | `status_draw(true)` / `status_draw_rows(true)` / `status_dog_column` | (port-156) the dog's status screen: the boy's draw without the boxes' layout bit, the dog's name, level, experience, threshold and stats with the dog's own operand sites; the left column: the dog's worn piece's name, the attack level's title, the attack level and the hundredths of its progress (the hardware multiplier) after a colon |
| 8D:AD91 | `status_loop(true)` | (port-156) the dog's loop: four colour loads, the bars by the dog's stats, the dog's worn piece's icon (object `$06C3`), the cursor object; a frame at a time until Y or START |
| 8D:85BE | `windows.gd` `behaviour_loop` | (port-156) the selected row from the dog's ring: the dog's behaviour (row 2); the controller edit (8E:94C2), the window design (8E:9534) and the target choice (8E:917A) read no owner and run from the dog's ring as from the boy's |

The text boxes (8C:B051, 8C:B2F2, 8C:A198, 8C:B1AC) run in `pass/text_hosts.gd`, the icon scripts in
`objpass/objpass.gd` (`run_scripts`; the stat bars' opcode 90:8D7E in `chain/mode_host.gd` `mode_script_bar`), the sprite pass in `sprites/system.gd`, the sound effects in `objpass/sound.gd`,
the ring entries' rebuild 8E:9A86 in `chain/mode_blocks.gd` (`mode_init_menu_rings`).

Arms no recorded ring runs stop by name (`ring menu: <address> (...) is not brought back`): the entry's commands
after B (8E:A43E) not listed above, the target choice's group choice (8C:8B95), the
pad picture of an unknown configuration (8D:9EAA), the weapon-skill window's row moves, R and B arms, the zone's picture again with the screen on (90:92CC), the status screen's
unrecorded rows (a name ending in s, level 99, an empty hand, a worn piece; the dog's worn piece 8D:ABE5 / 8D:AE68), B on the weapon ring's empty
hand (8E:9A2F), an empty ring at
the character's ring position, an inner ring and the way back from it, a text record with a pending run.

The recorded-call check seats the readable heads of `ring.gd` and `windows.gd` with the helper form
(`script.new(host)` over the mode host): `windows.gd` builds a fresh ring of that host when it is handed the host
alone. The heads whose original answers in the carry have a carry-form function beside the positive one:
8C:89F6 `cannot_target` (beside `can_target`), 8C:8AB7 `no_first_target` (beside `first_target`); 8C:A761 is
`status_char` (the character in A, the record in Y; `status_line` puts a line feed).

## The shop (port-170)

The fetch operator's modal arm (8C:F3BE, `engine/pass/vm_fetch.gd`) calls 8E:9FA8, the shop ring's entry; the
runner's `run_story_shop` runs it as `shop` on the chain's host, with the ring's NMIs like the field ring's.

| Original | `ring.gd` | What it does |
| --- | --- | --- |
| 8E:9FA8 | `shop` | the price class's entries, dimming, palettes, the money box, then the shared ring level |
| 8E:9BF4 | `gather_shop_entries` | the first price class's ring entries from the terminated shop list |
| 90:CCC7 | `clear_shop_palettes` | frees the three sprite palette slots (the field's palettes stay) |
| 8E:A0DE | `ring_body` | the shared ring level (the field ring enters it from `run_ring`) |
| 8E:A1BD | (in `ring_around_character`) | a ring with flag bit 0: the strip beside the title cleared and queued |
| 8E:A9AB | `shop_handler` | the entry's name, the owned count and the asking price, then the ring's input |
| 8E:8E39 | `shop_attempt` | the purchase: too little money sets bit 4 of `$05A9` and leaves the ring |

The ring keeps its position below the fetch caller's stack (`level_stack`), not at the field ring's level. On the tape
clock the ring's NMIs take the call's run rows like the name screen's; the steps the ring makes after its last
NMI are counted (`runner.gd` `story_tail`) and carried into the call's run position, so the VM's next frame
wait takes its recorded row. B on
an entry the money cannot pay leaves the ring with bit 4 set; the VM draws the refusal box and opens the shop
again; Y leaves it with neither bit, and the farewell boxes follow in the VM. The other price classes
(8E:9BC1, 8E:9C28) and a purchase with enough money (8E:8E92) are reached by no recording of the beat and stop
by name. The window icons of the shop's ring (90:8CF3, 90:8D32) are object-script handlers in
`engine/objpass/objpass.gd`.

## Frames and NMIs

Every frame wait (80:858C) is the pass host's interrupt point `wait`; the runner (`ring_point`) records the
boundary and runs the native NMI there (a rule clock's gate decides as at any frame wait), then 80:8F84 runs
(`mode_flush_sprite_requests`). The frame after a title text: the original's text drawing overran its frame, so
that frame's NMI comes inside the next frame's work; `ring.gd` takes it after the frame's sprite emission, before
80:8FED (`overrun_point`, the point `ring_overrun`). On the tape clock the ring's NMIs fill the frames the tape counts
between the two passes.

Whether a frame takes its NMI inside its work is a CPU-time race of the original (port-147): the same title draw
overruns its frame or not by the frame's other work (the jungle's objects). On a recorded clock the tape's NMI-wait
column decides (the runner's `ring_overrun_due`: the frame whose logic never entered 80:858C took its NMI inside its
work); on the native clock the ring's own guess does (the frame after a title text). The weapon ring's name overruns
inside the drawing: the NMI comes while the name's last VRAM request is queued (`nmi_before_last_request`: the queue
end `$013D` is one request short for that NMI). `test_ring.gd` reads the same from the recorded images' frames.

Where inside the drawing the frame's NMI comes is CPU time too (port-150): a long title or window text takes the
NMI between two tile-buffer stores of one glyph row, or inside a request enqueue. On the tape clock with the tape's
`text_nmi_splits` column the runner takes such a frame's NMI at the recorded native step (`runner.gd` `ring_point`,
the steps `split_store` / `split_enqueue` / `split_fill`; chain/README-mode.md), and for a split inside the text the
frame's `ring_overrun` points stand aside; frames without a record keep the points above. On the native clock the ring keeps its own guesses (`overrun_point`,
`nmi_before_last_request`, `windows.gd` `text_run_with_nmi`).

The pass of play under the banner (port-152) takes its frame's NMI like a frame pass: inside its entity loop after
the loop's round count (the NMI at that poll, before the tick read), or at a call's end / before a call when the
original took it there. The round count is CPU time: on a recorded clock it comes from the tape's `banner_passes`
column (one row per banner pass, the frame its NMI ends; `checks/combined_capture.py` from the capture's
banner.jsonl, `checks/pass_check.py`); the runner (`banner_begin`, chain/README-mode.md) places the pass's NMIs from
the row and counts them as the ring's. A recorded clock meeting a banner pass with no row stops by name, naming the
frame. On the native clock the entity loop keeps its own round (the clock's poll round, as in every pass).

## Set-aside seam

Every routine here asks the mode host's block table at its head (`mode_routine_refused`, `chain/mode_blocks.gd`):
a set-aside refusal listed there for that address stops the run by its name. The candidate lists none for the
routines above; putting one back makes the ring stop by name at the Y press.

## Tests

`test_ring.gd` (no job: synthetic selftests of the ring's arithmetic). With a job (written by
`native/checks/ring_menu_check.py check` from a `capture`): the leaf replays (each recorded call of a wait-free
routine from its entry image, its register inputs by value: the changed cells and the result compared) and the
composed replay (port-147: `native/checks/ring_command_check.py` records every ring session of a press script, its
leaves per routine and ring kind; the whole ring from the original's WRAM at the arm, native NMIs with the session's pad words: the
WRAM at every frame wait and at the loop's next pass call compared, stack page excepted).
