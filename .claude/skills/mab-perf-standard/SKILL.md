---
name: mab-perf-standard
description: The My Aura Bars performance standard and the benchmark every build must pass before it is deployed. Load it whenever you build, package, install, stage or deploy a My Aura Bars (My_Aura_Bars / NairodCDM) build; plan, make or review a performance change (memory, CPU, garbage, load time); run or read perf tests (/mab perf, /mab perf mem, /mab perf load, AddonPulse, Addon Profiler); or compare with Ellesmere / EllesmereUI Cooldown Manager.
---

# My Aura Bars performance standard

The user decided this on 2026-12-16 (T-557): the performance of **build Y** (feat/perf-11, 3041f3b, 1.47.0) is the
standard from now on. Every build runs the perf test below and must pass the benchmark **before it is deployed**.

## Benchmark (summary)

Full rows (how to measure, noise, repeat rules, justification): [references/benchmark.md](references/benchmark.md).

| # | Metric | Baseline | Pass limit | Measured with |
|---|---|---|---|---|
| B1 | Live memory after a collect | 2328 KB | ≤ 2510 KB (2.45 MB) | `/mab perf mem`, "live … after a full collect" |
| B2 | Memory in a clean fight | 2.3 MB | ≤ 2.5 MB | AddonPulse Mem, My_Aura_Bars row |
| B3 | CPU average | 0.02 | ≤ 0.03 | AddonPulse CPU avg |
| B4 | CPU peak | 0.07 | ≤ 0.10 (one fight ≤ 0.13 if a repeat is ≤ 0.10) | AddonPulse CPU peak |
| B5 | Frames over 10 ms | 0 | 0 | AddonPulse spikes (frames > 10 ms) |
| B6 | Login load peak | 12.1 ms (build S) | ≤ 12.7 ms | `/mab perf load` after a full game restart and login, "peak X ms: …" |
| B7 | Reload load peak | 10.6 ms (build S, slowest tick) | ≤ 11.1 ms | `/mab perf load` after `/reload`, the first "slowest ticks" line (user, T-568) |
| B8 | Against EllesmereUI CDM, same fight | below in Mem and peak, not above in avg | the same | AddonPulse, both rows |
| B9 | Packing works | 1 profile, 1 spec list packed | other profiles and unplayed specs packed | `/mab perf mem`, "packed:" and "specs logout:" lines |

## Test (only the user can run the game)

Run `/reload`, then the AddonPulse dummy fight **without** `/mab perf start` running, and read AddonPulse. Only after
that, run `/mab perf mem`. Then quit the game fully, start it, log in and run `/mab perf load` (a logout to the
character screen counts as a reload), then `/reload` and run `/mab perf load` again. Paste the short readouts into
`C:\ui examples\perf results.txt` and save with Ctrl+S. The steps, the report template and how the Lead scores it
are in [references/protocol.md](references/protocol.md).

## Before any perf change

1. Read [references/lessons.md](references/lessons.md): what the perf push learned, each lesson with its source task.
2. Read [references/fidelity.md](references/fidelity.md). Look, timers, tracking and responsiveness never change.
   Never cut aura tracking. Cooldown text matches the action button. The secret-value and taint rules are hard rules.
3. Measure before and after with the protocol. Change one garbage source at a time and keep the numbers in the task.
4. Hand it to Warden for review. A change that fails any benchmark row does not ship.

## Raising a limit

A limit may go up **only** for a fidelity fix the user approved. Log it under "Limit changes" in
[references/benchmark.md](references/benchmark.md) with the date, task, old and new limit, and the reason. Never
raise a limit just to let a build pass. A change in how a row is read (not its limit) goes under "Measurement
changes" in the same file.
