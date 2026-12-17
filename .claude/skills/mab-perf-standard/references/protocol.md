# Perf test protocol (run before every deploy)

Only the user can run the game. Agents prepare the build, list these steps for the user, and score the pasted results
against [benchmark.md](benchmark.md).

## Setup
- The build to test is installed in the PTR AddOns folder, and the game has been restarted or `/reload` was run once
  after copying.
- AddonPulse and !!AddonProfiler are loaded, as in the baseline runs.
- The reference character, with its usual bar setup.
- Not the account's first session after a packing migration. If it is, log out and in once first (see B1/B9).

## Steps
1. `/reload` and wait about 10 seconds until the bars are built.
2. Go to the training dummies. AddonPulse fight: "5 Enemies, 2 Minutes, Stacked".
3. Make sure **no** `/ncdm perf start` window is running: the probe adds about 0.011 ms per frame to our average. Run
   the AddonPulse fight.
4. Read AddonPulse at the end. For NairodCDM and EllesmereUICooldownManager, read Mem, CPU peak and CPU avg,
   plus frames over 10 ms.
5. If B2, B4 or B8 is over its limit, run the fight once more (step 3) and note both fights.
6. Only now run `/ncdm perf mem`. Its full garbage collect is charged to our addon and would raise the AddonPulse peak
   if it ran before or during the fight. Copy the lines: "live … after a full collect", "saved data, measured …",
   "packed: …", "specs logout: …" and "specs a logout now: …".
7. **Quit the game fully** (Exit Game, or close the client) and start it again, then log in to the reference
   character. A logout to the character screen is not enough: it keeps the session's PeakTime and counts as a
   reload. After about 10 seconds, run `/ncdm perf load` and copy the line "peak X ms: …" (B6). If it says "already
   there at the first mark", the game was not fully restarted: repeat step 7.
8. `/reload`, wait about 10 seconds, run `/ncdm perf load` and copy the first line under "slowest ticks": "X ms, the
   tick of frame K" (B7, by the user's decision T-568).
9. Paste everything into `C:\ui examples\perf results.txt` using the template below, and save with **Ctrl+S**.

## Rules for the readouts
- Short readouts only: the lines named above, at most about 12 lines per command. Never paste the full `/ncdm debug`
  output, and never `/dump NS.*`.
- Perf test builds skip the dungeon and full function checks; only the perf output, AddonPulse and a look check are
  asked for. A release candidate adds the dungeon test.
- Any `/run` line given to the user must be at most 255 characters (the chat limit).
- A traced load (`/ncdm perf load trace`, then `/reload`) is for attribution only: it reads about 1 ms higher, so B7
  is scored on an untraced reload.

## Report template (the user fills it in)

```
PERF TEST  build: ________  date: ________  character/spec: ________
B2-B5,B8 AddonPulse fight 1 (5 Enemies, 2 Minutes, Stacked):
  NairodCDM                Mem ____ MB  CPU peak ____  CPU avg ____  frames>10ms ____
  EllesmereUICooldownMgr   Mem ____ MB  CPU peak ____  CPU avg ____
  fight 2 (only if needed): ours ____ / ____ / ____   theirs ____ / ____ / ____
B1,B9 /ncdm perf mem (after the fight):
  (paste: live line, saved data line, packed: line, specs logout: line, specs a logout now: line)
B6 login after a full game restart, /ncdm perf load: (paste the "peak X ms: ..." line)
B7 reload /ncdm perf load: (paste the first "slowest ticks" line: "X ms, the tick of frame K")
Look check: bars, timers and cooldown text look and behave as before? yes / no: ________
```

## How the Lead scores it
For each row B1–B9, compare the pasted value with the limit in benchmark.md and write PASS or FAIL, adding the value
and the limit, e.g. "B4 PASS 0.08 ≤ 0.10".
- Apply the repeat rules (B2, B4, B8 with fight 2; B6 with a second full restart; B7 with a second untraced reload).
  Score the repeat when one was allowed.
- Any FAIL blocks the deploy. Open a task with the failing row, the numbers and the change suspected, and measure
  that change before and after.
- If the look check is "no", that is a fidelity failure and blocks the deploy too, whatever the numbers.
- Write the scored table into the build's task, and the build's B6 / B7 into the "Recording the builds' own load
  numbers" table in benchmark.md.
