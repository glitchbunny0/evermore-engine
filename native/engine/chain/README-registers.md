# Register traffic of the chain fence (mission port-076)

## Normal-pass text cuts (port-162)

The runner consumes the tape's recorded text-step split positions during normal passes as well as ring work.
The host reports glyph-buffer stores, enqueues and fills before executing them; it knows no tape or clock policy.
The runner maps the next queued NMI's input frame to its closed-frame label, checks the native step counts at that split,
and consumes the existing outside-wait run entry at the cut. Native memory is shipped there; recorded memory,
glyphs and pixels are not copied into the run. Nested polls still own their usual NMIs when no concrete text cut
owns the next entry. Frame waits and other-work splits retain their existing placement. The native clock has no
recorded splits and keeps its own points. Synthetic cut and queue-ownership checks live in `test_native_flight.gd`.

The chain's runner, boot and mode entry pass values as parameters and return values. Since port-079 no line in
`native/engine/chain/` works a 65816 register, flag, stack or instruction (`native/checks/register_census.py`:
measure 0 and strict 0 in every file); the sections below "Rewritten" and "Deleted and set aside" record port-076's
step and name functions port-079 deleted since (see "port-079").

## port-079

- No CPU state crosses the chain any more. The runner writes memory only: `apply_seg` applies recorded cells, every
  `host.reset()` takes no registers, and the pass-entry and mode-entry-start registers print as a diagnostic
  (`diag entry_registers not_modelled`, `joined diag start_registers not_modelled` in `chain_check.py`); the game
  memory compare is unchanged (same cells, same full-compare cadence, cells below the recorded pass-entry top
  excluded: `runner.gd` `excluded_stack_top` / `excluded_stack_floor`).
- Return frames the recording shows read later are explicit stores at their fixed stack-page addresses:
  `boot_mode_call` stores the boot's two call frames (`mode_store_return`), `m_run(entry, caller_return)` runs the
  mode setup with its caller as an argument, `mode_begin_pass(pass_frame)` stores the pass loop's return at the frame
  top the scene call fixes, and `mode_prepare_attract_setup` stores the attract dispatcher's return.
- The data bank the mode setup and the pass run on is a constant (`mode_DISPATCHER_BANK`, the bank the dispatcher
  sets); the pass loop (`pass_loop.gd`) calls the pass without registers.
- Deleted: `chain_mode_entry_state`, `chain_pass_entry_state`, `chain_word_widths`, `chain_cpu_state`,
  `mode_flush_result`, `mode_hook_result`, `mode_return_to_dispatcher`, the members `mode_pointer_overflow` and
  `_m_s0`, and the runner's register state (`creg`, `term_regs`, `host_regs`, per-call register compares).
- The engine root is `engine/entity/memory_host.gd` (memory and I/O only); the former register-file host is
  `native/checks/reference/entity/entity_host.gd`, and harnesses take registers from the overlays in
  `native/checks/cpu/` (written by `make_overlays.py`).

## Rewritten

- `mode_random_word` (mode_blocks.gd): the RNG step 80:859B, formerly nine blocks run through `mode_block_call` on
  the original stack, is four rounds of `engine/rng.gd`'s law over the state words $0133..$0139 read and stored
  through the WRAM surface; it returns the new first word and the bit the last round spills (the spawn timer adds
  both). No register or flag is set: the bit going in is a value (none, as 8F:DEBE's sums leave it).
- `mode_start_zone_scripts` returns the thread slot and the caller's data bank instead of leaving them in registers
  (`mode_script_result` is gone); `mode_begin_pass(thread, no_modal_request)` hands them to
  `chain_pass_entry_state`, the one place the first pass entry's CPU state is set from named values
  (`chain_PASS_LOOP_COUNT`, `chain_PASS_RETURN`).
- `mode_enter_scene`: the scene's sends run at the word widths the setup leaves (`chain_word_widths`, K2: the sender
  works at its caller's widths), formerly a side effect of the RNG block's entry.
- `boot_mode_call` (boot_host.gd): the mode entry's call frame and inputs from named values
  (`chain_BOOT_STACK_TOP`, `chain_BOOT_CALL_RETURNS`, `chain_BOOT_DATA_BANK`, `chain_BOOT_SOUND_COMMAND`,
  `chain_BOOT_SOUND_ARGUMENT`) through `chain_mode_entry_state`; no instruction helper (`rep`, `ldy`, `lda`) remains.
- `boot_io` (boot_blocks.gd): the provider row takes the stored value and width; no accumulator or width write.
- `rows.gd` `io` / `store_row` / `chain_store`: a native store row carries `v` (the stored value) and `w` (its width
  in bytes); `io` derives the capture-format columns (a/x/y/mf/xf) from them instead of reading the host's
  registers; `store_row` (the frozen entry other fences call with columns) derives `v` / `w` by op.
  `native/poweron/demo/provider.gd` `_store` reads `v` / `w` when a row has them; recorded rows keep their columns
  and the derivation by op.
- `runner.gd`: the six boundary snapshots of the host's CPU state are one function, `chain_cpu_state` (K3).
- `records_job.gd` `_init`: the run's result is `result_code` (the local `rc` read as a register mirror).

## Deleted and set aside

- Deleted (no caller left): `mode_block_call`, `mode_script_result`, `_x_80858F` with `mode_wait_counter` (no
  block table installs it since the boot's block form went), `_m_rts`, the `m_run` stack-height exit.
- Set aside (their table entries stop by name; bodies parked unchanged at the end of
  `native/checks/reference/setaside/chain/mode_blocks.gd`): `_m_808D81` (`set aside: routine_808D81 80:8D81`),
  `_m_8CB96B` with `mode_window_corner` (`set aside: routine_8CB96B 8C:B96B`), `_m_8CBB0A` with
  `mode_prepare_text_scene` (`set aside: routine_8CBB0A 8C:BB0A`). The only entry into them is `m_run` reaching
  their address, and every remaining `m_run` pc is 80:8CC1 or its two return continuations; the mission's
  chain, mode and demo runs (receipts) pass with the stops in place.

## Boundary manifest

K1 return-frame protocol, K2 register marshalling at a cross-fence call, K3 pass-boundary CPU state compared at every
pass entry. "left": a strict line whose only reader is inside this fence (the mode entry's start state, compared by
`runner.gd` `run_boot` / `run_mode_joined` and `chain_check.py modes`), kept so that both mode entries stay exact.

Empty since port-079: no engine line works a 65816 register, flag, stack or instruction any more (native/checks/register_census.py: measure 0 and strict 0 in every file). The rows this manifest listed were deleted, moved to the harness side (native/checks/cpu/ register-file overlays, test_*.gd adapters) or became plain calls with named arguments and returned values.
