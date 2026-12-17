# Benchmark: the limits every build must pass

Baseline: build Y (feat/perf-11, 3041f3b). The fights were recorded around builds X and Y on 2026-12-16. Builds X
and Y differ only in time-text formatting (T-555), which does not change memory or CPU. A build passes when every
row B1–B9 passes. Each limit sits above the baseline by a band that comes from the run-to-run spread seen below. No
limit is looser than the build before the perf push ended (build S).

## Observed data (the source of the limits)

AddonPulse v1.1.0, fight "5 Enemies, 2 Minutes, Stacked", 2026-12-16, PTR 71509, with !!AddonProfiler loaded:

| Fight | My_Aura_Bars Mem / CPU peak / avg | EllesmereUICooldownManager Mem / CPU peak / avg | Frames > 10 ms |
|---|---|---|---|
| 15:50 | 2.3 MB / 0.07 / 0.02 | 3.0 MB / 0.16 / 0.03 | 0 |
| 15:52 | 2.9 MB / 0.13 / 0.03 (a garbage swing for every addon) | 4.6 MB / 0.12 / 0.03 | 0 |

`/mab perf mem` at 17:04 (build X, packing on):
- live 2328 KB after a full collect, with 26 bars;
- saved tables 198 KB: this spec 35, 4 other specs 39, rest of the profile 93, account 31;
- packed: 1 profile 20 KB, 1 spec list 5 KB.

Earlier builds (for context, not limits):
- build N: 2.94 MB live, CPU avg 0.02–0.03, peak 0.05–0.07, login 23.9 ms;
- build S: 2.62 MB live, peak 0.07–0.08, login peak 12.1 ms (PeakTime), slowest reload tick 10.6 ms (T-524);
- build V: login peak 13.8 ms, caused by a wrong saved-scale prediction (see B6).

## Rows

### B1 Live memory after a collect
- **Baseline** 2328 KB. **Limit ≤ 2510 KB** (2.45 MB, about +8%).
- **Measure:** `/mab perf mem`, the first line: "perf mem: My_Aura_Bars live N KB after a full collect". It uses
  GetAddOnMemoryUsage after a full collect, so it counts our addon only.
- **Conditions:** the reference character with its usual bar setup (26 bars at baseline), in a steady session, i.e.
  not the account's first session after a packing migration. A migration session keeps staged copies next to the
  live tables, so it reads higher by design.
- **Noise:** about ±50 KB between sessions (pools, string interning). The band above covers that plus a little room
  for new features. Growth past the limit needs a measured reason and a cut, not a new limit.
- **Why:** the code and static data are about 1.6 MB (32-bit measure), which leaves little room. This row catches
  code or runtime growth.

### B2 Memory in a clean fight (AddonPulse Mem)
- **Baseline** 2.3 MB (15:50). **Limit ≤ 2.5 MB.**
- **Measure:** AddonPulse, the My_Aura_Bars row, Mem column, at the end of the fight.
- **Noise:** this figure includes garbage that has not been collected yet. In the 15:52 fight every addon rose
  together (ours 2.9, Ellesmere 3.0 → 4.6): that is a collector swing, not ours. **Repeat rule:** if B2 is over and
  the other addons rose too, repeat the fight once and score the repeat. It fails only if the repeat is over as well.

### B3 CPU average
- **Baseline** 0.02 (0.02–0.03 over the runs). **Limit ≤ 0.03.**
- **Measure:** AddonPulse CPU avg, our row. It shows two decimals; 0.03 passes and 0.04 fails.
- **Noise:** 0.02 ↔ 0.03 between fights. Never measure while `/mab perf start` is running: the probe adds about
  0.011 ms per frame.

### B4 CPU peak
- **Baseline** 0.07. **Limit ≤ 0.10.** A single fight up to 0.13 is allowed only if a repeat fight reads ≤ 0.10.
- **Measure:** AddonPulse CPU peak, our row. It is the highest value of a moving average (RecentAverageTime), not of
  one frame. It moves when a burst lasting a fraction of a second gets more expensive, so cut bursts, not single
  frames.
- **Noise:** 0.07 → 0.13 in the same session (15:50 vs 15:52, the garbage-swing fight). Build S ran 0.07–0.08.

### B5 Frames over 10 ms
- **Baseline** 0. **Limit 0** in the benchmark fight.
- **Measure:** AddonPulse spikes, frames over 10 ms attributed to My_Aura_Bars.
- **Noise:** none accepted. A spike is a real stall the player feels.

### B6 Login load peak
- **Baseline** 12.1 ms (build S; build Y's own figure is recorded at the first protocol run, see below).
  **Limit ≤ 12.7 ms** (+5%).
- **Measure:** quit the game fully and start it again (a logout to the character screen is NOT a login here: it
  keeps the session's PeakTime and behaves like a reload). Log in, wait about 10 s, run `/mab perf load` and read
  the line "peak X ms: set in a tick between mark … and mark …". That is the addon's PeakTime for this load.
- **What the tick holds:** no frame runs during a loading screen, so every event from the spec-ready build to
  LOADING_SCREEN_DISABLED is one profiler tick (build Z2: the cold build, the PEW handler and the loading-screen
  events, 16.4 ms). Work moved to the first OnUpdate after PEW is a later tick on a login and is still done before
  the first drawn frame.
- **Noise:** about ±0.5 ms between logins. **Repeat rule:** if it is over, quit and log in once more; it fails only
  if both logins are over. If the load timeline shows "pre-style refresh at build: 26 bars" (or "deferred …
  (predicted …)"), the saved screen scale was wrong for this load, e.g. the first load after an update that changed
  how it is saved (build Z2: 2.3 ms). It still counts; report it with the result, and the repeat login shows the
  value without it.

### B7 Reload load peak
- **Baseline** 10.6 ms (build S, the slowest reload tick). **Limit ≤ 11.1 ms** (+5%).
- **Measure:** `/reload` right after the B6 login, wait about 10 s, run `/mab perf load` and read the first line
  under "slowest ticks (of N seen during the load)": "X ms, the tick of frame K". That X is B7. (PeakTime survives
  a /reload, so the reload's "peak X ms" line only shows a rise over the carried peak; it is not B7.)
- **Reading the "load frames" lines:** the LastTime printed on row K is the tick of the frame whose "ours" are on
  row K−1 (the profiler's last finished tick when row K is sampled). Build Z2's reload "frame 2: 11.8 ms" is the
  loading tick (ours on row 1: the build and the PEW work), not untimed work of frame 2.
- **Noise and repeat rule:** about ±1 ms; a traced load (`/mab perf load trace`) reads about 1 ms higher. If it is
  over, `/reload` once more untraced; it fails only if both reloads are over.

### B8 Against EllesmereUI Cooldown Manager, in the same fight
- **Limit:** our Mem < theirs, our CPU peak < theirs, and our CPU avg ≤ theirs, all in the same AddonPulse fight.
- **Measure:** AddonPulse, the two rows, read in the same fight.
- **Repeat rule:** as for B2 and B4. The 15:52 fight (our peak 0.13 vs their 0.12) would need a repeat.
- The comparison uses AddonPulse numbers only. Never read Ellesmere code.

### B9 Packing works
- **Limit:** from the account's second session on, `/mab perf mem` shows the profiles not in use and the specs not
  played as packed. The "specs logout:" line shows no "no spec known" and no "refused" or "unreadable" counts.
- **Measure:** `/mab perf mem`, the lines "packed: …", "specs logout: …" and "specs a logout now: …".
- **Baseline:** 1 profile (20 KB) and 1 spec list (5 KB) packed, with the played spec kept live.

## Info rows (watched, not pass/fail)
- Saved tables (`/mab perf mem`, "saved data, measured"): baseline 198 KB. They grow with the user's own bars, so
  they are not a limit. A jump without new bars is worth a look.
- Code calibration (`/mab perf mem`, code-calibration line): it gives the client's 64-bit to 32-bit ratio (about
  1.33) for reading code-size changes.

## Recording the builds' own load numbers
The first protocol run of a build writes its B6 and B7 values here. If they are below build S, they become the
baseline and the limits are recomputed as baseline + 5%.

| Date | Build | B6 login peak | B7 reload peak (slowest tick) | Note |
|---|---|---|---|---|
| | Y 3041f3b | | | no login readout recorded |
| 2026-12-16 | Z2 00e112e | 16.4 ms | 11.8 ms traced / 10.6 ms | login = first load after the update, with a 2.3 ms one-off pre-style refresh (saved scale from the old code); no repeat login run. Fails B6 → T-569 |

## Measurement changes
How a row is read, changed by the user's decision. These are not limit raises: the limit stays.

| Date | Task | Row | Old reading | New reading | Decided by |
|---|---|---|---|---|---|
| 2026-12-16 | T-568 | B7 | the reload's "peak X ms" line (PeakTime) | the slowest reload tick ("slowest ticks" line), as build S's 10.6 ms baseline was read; limit 11.1 ms unchanged | user, T-568 |
| 2026-12-16 | T-569 | B6 | logout to the character screen, then log in | a full game exit and restart, then log in (a logout keeps PeakTime, like a reload) | Lead, T-569 |

## Limit changes
A limit goes up only for a fidelity fix the user approved. Never raise one just to let a build pass.

| Date | Task | Row | Old limit | New limit | Reason (the fidelity fix the user approved) |
|---|---|---|---|---|---|
| — | — | — | — | — | none yet |
