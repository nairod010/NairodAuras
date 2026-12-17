# Fidelity rules perf work may never break

The user's goal is to cut memory, peak and average to the limit **with no fidelity loss**. A change that saves
memory or CPU but breaks one of these rules is rejected, whatever the numbers.

## Never change
- **Look:** sizes, fonts, colours, glows, borders, icon and bar layout exactly as before. A pre-styled or cached look
  must give the very same result as a full style.
- **Timers:** bar fill, time text, stacks and charges show the same values at the same moments.
- **Tracking:** every aura, cooldown, item, totem and resource that was tracked stays tracked, in and out of combat.
  **Never cut aura tracking** to save CPU or memory. That includes the combat path through Blizzard's AuraContainer.
- **Responsiveness:** the first visible frame of any change (a proc, a cast, a cooldown start, a target swap) must
  not come later. Visible work cannot be spread over frames; only cuts to its cost are allowed.
- **Cooldown text = the action button** (decision.cd-time-modrate): real time left ÷ modRate; m:ss and h:mm:ss round
  the total seconds up like the game (1:50). Confirmed in game in build Y.

## Hard rules (no exceptions)
- **Secret values:** never compare, do arithmetic on, concatenate or index a secret value, and never cache one.
  Check with issecretvalue (keys too); secrets go only into setters whose docs accept them (ncdm-code-standard K3,
  references/safety.md). A throttle uses GetTime or plain flags only.
- **Combat auras:** in combat, addon Lua cannot read auras. Combat auras go through CustomAuraContainer, configured
  out of combat.
- **Taint:** hooksecurefunc only; no protected calls in combat; Blizzard bars are hidden with alpha 0.
- **Saved data:** a saved-setting change needs NS.DEFAULTS plus a migration through DEFAULTS.version. No table is
  dropped before its replacement is verified, and session-only state never goes into NairodCDMDB.
- **Flags and memos** set around a call are cleared on every path (pcall and restore).
- **Code sources:** no ArcAuras code or methods. Never read Ellesmere code: the comparison uses AddonPulse numbers
  only. Check the licence before borrowing from any other addon.

## How to propose a perf change (checklist)
1. **Name the target row** (B1–B9 in benchmark.md) and the one source you cut. Change one garbage source at a time.
2. **Measure before:** the protocol readouts on the current build, plus `/ncdm perf start alloc` or the probe areas
   for the source itself (never in the comparison fight).
3. **Check fidelity:** walk the rules above; say which rule could be touched and why it isn't.
4. **Syntax and checks:** run `luac -p` on the changed files and `build.ps1 -Check`; an offline harness if saved
   data is involved.
5. **Warden review** before it is merged.
6. **Measure after** with the same protocol; record before and after in the task. It ships only if every benchmark
   row still passes and the look check is "yes".
