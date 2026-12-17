# Lessons from reviews, as code rules

Each row came from a send-back or a bug. The memory key holds the full story (read it with recall before changing
that area). The check is what a reviewer does. Safety lessons that became rows K1–K9 (safety.md) are not repeated.

## State, caches and flags
- **L1 Pooled objects reset every new field** (lessons.warden.pooled-state-reset, T-464). A new per-bar cache or
  stale field is cleared in Bar:Release or Bind. Check: grep the field in Release/Bind.
- **L2 A cache emptied by events is also emptied where those events are unregistered**
  (lessons.warden.cache-vs-unregistered-events, T-465). Check: grep the cache in SyncEvents / Clear.
- **L3 A "written once / already empty" skip flag is trusted only after every writer was found**, including
  dispatch helpers that pick the region by argument (lessons.warden.written-once-flags, T-436;
  lessons.stylist.list-all-writers-before-flag). Check: the review lists the writers.
- **L4 An "already applied" early-out remembers every input of the skipped function**
  (lessons.stylist.skip-guard-all-inputs, T-416). Check: the review lists the inputs and where each is compared.
- **L5 Shared slots: release all old links first, then assign** (lessons.tracker.release-before-assign, T-58); the
  combat early-return path releases too. Check: review of the assignment loop.

## Shared code and names
- **L6 A Bar method may run on Container parts**: every new read in Bar:Style / StyleNow / StyleIcon / TickCache
  may be secret, and style helpers can create spec data (lessons.warden.shared-bar-methods, T-399, T-514).
  Check: grep `StyleParts` and `setmetatable(..., Bar)`; trace the helpers a style calls.
- **L7 A new default in a shared helper is opt-in per caller**; grep every caller first
  (lessons.tracker.shared-default-path-check-all-callers, T-267). A new account-level default changes nothing until
  the player sets it (lessons.tracker.new-default-must-be-opt-in, T-267). Check: the caller list in the review.
- **L8 Grep a new NS name and a new global before using them**: `NS.<Name> =` assigned elsewhere replaces it
  (lessons.lead.ns-name-overwrite, T-361); `luac -p` misses an undefined global such as `issecret` for
  `issecretvalue` (lessons.stylist.check-globals-and-api-shape, T-204). Check: the two greps in the review.
- **L9 An API from an unmerged task**: grep every branch; if it is absent, write the assumed signature into the
  review for the Lead (lessons.warden.unmerged-api-contract, T-428; lessons.responsive-rita.parallel-contracts,
  T-423). Never invent keys.
- **L10 A reused name in a long function**: grep the function before adding a local
  (lessons.lead.review-shadowed-locals, T-236, T-313, T-363). Check: C8.

## Events, combat and timing
- **L11 InCombatLockdown() is still false inside PLAYER_REGEN_DISABLED**: use the event as the signal or defer one
  frame (lessons.warden.regen-disabled-lockdown, T-385). Check: review of REGEN_DISABLED handlers.
- **L12 A container shown again after Hide has no events**: follow the Show with one UpdateAllAuras out of combat,
  logged with NS.Error (lessons.tracker.hidden-container-refetch, T-452).
- **L13 A hooked function of ours is a C function**: C_Timer refuses it; pass `function() X.F() end`
  (lessons.tracker.hooked-fn-is-c-function, T-121).
- **L14 A rule chosen by game version is picked at file load**, not when a feature first turns on
  (lessons.tracker.pick-version-rule-at-load, T-131).
- **L15 Saved data**: no live game folder is written by tests; a new copy is verified before the old one is
  dropped; no session flags in the DB; logout decides from session notes (lessons.responsive-rita.live-game-folders,
  T-550).

## Errors and UI
- **L16 A pcall-wrapped draw hides a missing part**: read every branch of UI code under pcall; each FontString
  has a font before SetText (lessons.lead.pcall-hides-missing-ui, T-197; lessons.warden.pcall-must-log, T-377).
  A caller that shows a failure message clears the old message first. Check: K7 plus the branch read.
- **L17 Harness tests are strict**: a FontString without a font raises on SetText, nil/NaN sizes and circular
  anchors raise, C_Timer refuses non-Lua functions (lessons.stylist.strict-fontstring-harness,
  lessons.tracker.hooked-fn-is-c-function). Check: the harness stubs in the task.

## Tooling and diagnostics
- **L18 Files change only with Edit/Write**, never sed -i, redirects or rewrite scripts; line endings are never
  converted with shell tools (lessons.tracker.edit-tool-only, T-390; process.line-endings). Check: C2, C9.
- **L19 A driver moved off a lasting OnUpdate** (to NS.NewWake, C_Timer or a one-frame flush) is still found by
  Probe.lua's driver list (lessons.warden.probe-driver-drift, T-427). Check: grep Probe.lua for the driver.
- **L20 Size limits are measured, not guessed**: a function near the locals limit is measured by a dummy-local
  binary search (lessons.lead.styledesigner-locals-limit, T-382). Check: Z2.
