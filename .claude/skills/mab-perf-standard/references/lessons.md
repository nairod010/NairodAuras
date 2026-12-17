# What the perf push learned

One or two lines each, with the source task. Team memory keys are given where one exists; read the full note with
recall before changing that area.

## Measuring
- **The AddonPulse peak is a moving average** (perf.addonpulse-peak, T-446). CPU peak is the max of
  RecentAverageTime, not of one frame's time. It matches the game profiler max, so cut the cost of bursts (cooldown
  passes, cast start, target-swap rebuilds), not single frames.
- **Compare only in a clean fight** (perf.measure-addonpulse-clean, T-444/T-450). Any `/ncdm perf start` window adds
  about 0.011 ms per frame to our average, so close it before an AddonPulse comparison.
- **Count our addon only** (perf.measure-addon-only). Use UpdateAddOnMemoryUsage + GetAddOnMemoryUsage("NairodCDM"),
  never collectgarbage("count"), which is every addon. Read memory after the fight: the collect is charged to us.
- **Where live memory sits** (perf.live-memory-sources, T-523/T-526). Code and static data are about 1.6 MB in a
  32-bit measure. The client is 64-bit: the `/ncdm perf mem` calibration chunk (111.43 KB in 32-bit) gives a ratio of
  about 1.33. With about 1100 small functions, only whole unused areas are worth cutting.
- **Load marks are not file sizes** (perf.live-memory-sources). A "loaded: X" mark sits at the top of the next file
  and includes that file's compile, about 3.9 KB of heap and 0.02 ms per KB of source.
- **Probe modes** (perf.probe-window-modes, T-457). `/ncdm perf start` is light; `detail` adds per-frame reads and
  costs more. Probe wrappers inside a cooldown pass show up as that pass's "rest".
- **Load peak traps** (core.load-build-flow, T-499/T-519). PeakTime survives a /reload (and a logout to the
  character screen). Only ADDON_LOADED work escapes it, and the events before the first OnUpdate count as one tick.
- **The loading-screen tick** (core.load-build-flow, T-569). No OnUpdate runs during a loading screen, so the
  spec-ready build, PLAYER_ENTERING_WORLD and LOADING_SCREEN_DISABLED land in one profiler tick (build Z2 login
  16.4 ms). On a login the first OnUpdate after PEW is a later tick and still runs before the first drawn frame, so
  work that must be on screen at once can move there; on a /reload it may share the loading tick.
- **"load frames" rows lag by one** (T-569). The LastTime on row K is the tick of the frame whose "ours" are on row
  K−1 (rows 3→4, 6→7, 11→12 match within 1 ms in build Z2). Build Z2's reload "frame 2: 11.8 ms" was the loading
  tick (the build plus the PEW work), not 7 ms of untimed catch-up work.

## Combat (CPU and garbage)
- **Hot paths are done** (perf.combat-hot-paths, T-516/T-518):
  - a cooldown spellID index with memos per pass;
  - one shared bar driver that sleeps between due times;
  - wakes instead of OnUpdates;
  - time text through SetFormattedText.

  Our own Lua makes almost no garbage per frame.
- **Cooldown feed cadence** (sources.cd-feed-flow-combat, T-548). In combat, secret bars are fed every 0.5 s by the
  sweep and plain bars are refed every 2 s. Don't make it faster, and don't drop the secret sweep.
- **Blizzard's floor** (perf.combat-hot-paths, container.template-cost). Most fight garbage left is game tables:
  AuraData about 1.3 KB, SpellCooldownInfo and ChargeInfo about 0.4 KB, duration objects, and AuraContainer work.
  It cannot be cut from our side without cutting tracking.
- **AuraContainer cost** (container.template-cost, T-503). UNIT_AURA checks every enabled aura group, and a target
  swap or UNIT_FLAGS rebuilds everything. A group hands out only the last N of its first 10-button batch, so build
  only those buttons in full. A hidden container gets no events; one with alpha 0 does.
- **One source at a time** (perf.priority, T-332). Fix garbage sources one at a time, with before/after numbers;
  the rest only if the numbers say so.
- **Layout** (T-388). Reuse the layout tables (placed / slots / list pools), run at most one light layout per frame,
  and skip layouts a flip cannot change.

## Load and memory
- **Load-on-demand parts** (split.lod-rules, T-505/T-507/T-513). Options, Diag (Probe, report printers) and Setup
  (export/import, setup builder) load on demand, out of combat only, through NS.EnsureOptions/EnsureDiag/EnsureSetup.
  The core stays small.
- **Pre-made load** (core.load-build-flow, T-514/T-519/T-527):
  - at ADDON_LOADED: pre-make the bars and pre-style them for the predicted spec (LastSpec), and pre-create the
    containers;
  - the build waits for initialized spec data;
  - later adds are staged in 5 ms slices.

  The wrong spec at ADDON_LOADED is a known trap.
- **Class-resource code cuts, −218 KB** (Lead's figure; T-529 and T-536). The resource and castbar sample painters
  moved to the Options part (T-529). The Demon Hunter souls, shaman Doom Winds bar, Death Knight runes and mage
  Salvo blocks moved to class-gated files (T-536).
- **C2 packing** (core.data-specs-groups-bars, design T-528, T-535…T-543, T-550, about 120 KB):
  - profiles not in use and the bar lists of specs not played are kept as verified strings (Core/Pack.lua,
    PackVerified before any table is dropped);
  - the account's first session only stages copies;
  - readers go through PeekSpec / ProfileTable (`build.ps1 -Check` flags direct `.profiles[` / `.specs[` reads in
    parts).
- **Logout facts** (T-550):
  - C_SpecializationInfo.IsInitialized() is not true at PLAYER_LOGOUT, so the logout keep set comes from what the
    session recorded (played, built, predicted specs);
  - NS.Error entries are lost at logout, so the logout writes one diagnostic line, shown by `/ncdm perf mem`.
- **Saved scale prediction** (T-522, T-550, T-566). The pre-style uses the saved screen scale of the session's first
  (load) build. With EllesmereUI the scale is 0.64 at the load build and 0.5333 later (set without a scale event),
  so a save at PEW + 3 s or by a later build predicted wrong and re-styled every bar at the next load (+1.7–2.3 ms).
