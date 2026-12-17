# Checks, commits, the Warden checklist and the baseline

## X: checks

**X1 Today, before every hand-off:** `luac -p` (Lua 5.1, "C:\Program Files (x86)\Lua\5.1\luac") on the changed files,
then `powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Check`. Delete luac.out after; never commit it.
`build.ps1 -Check` runs today:
- every .toc file exists, every .lua/.xml is listed, none twice, markers and X-Module lines well formed (S2, S3);
- `luac -p` on all 47 files when a Lua 5.1 luac is on PATH;
- **X4 globals written** (`luac -l` SETGLOBAL): any global set besides NairodCDMDB, SLASH_NAIRODCDM1/2 fails,
  file:line each (S6). The same allow-list, plus the Blizzard API we read, is in `.luarc.json` and `.luacheckrc`;
- **X2 luacheck** (`.luacheckrc`, std lua51; found via NCDM_LUACHECK, then MAB_LUACHECK, then PATH): syntax errors (E*) and globals
  (W111, W112, W113, W121, W122) fail; every other code is a warning (shadowing W42x/W43x, C8). On the build PC:
  luacheck 1.2.0 in C:\Tools\luacheck, found via NCDM_LUACHECK (T-624). Missing: skipped with a warning;
- **X3 LuaLS headless** (`.luarc.json` with Ketho's WoW API annotations; found via NCDM_LUALS, then MAB_LUALS, then PATH, then the
  newest VS Code sumneko.lua-*; about 20 s): undefined-global and lowercase-global fail; every other code is counted
  per file|code against `.lint-baseline.json`. A count above its baseline fails and lists that pair's findings; a
  count below it warns to shrink the baseline. Not found: skipped with a warning;
- guard check: a core line calling a part's NS table (NS.Options.Open()) without a guard on the line (warning);
- settings writes: an Options/Diag line writing saved settings not through NS.Set / SetEach / Edit (error, S7);
- packed-store reads: a part line indexing `.profiles[` / `.specs[` outside PeekSpec / ProfileTable (warning).

Switches: `-SkipLint` skips luacheck and LuaLS (quick runs only; a hand-off runs them). `-UpdateLintBaseline`
rewrites `.lint-baseline.json` from today's LuaLS findings: run it only after fixing findings, so it shrinks; Warden
checks that no count in its diff went up. The dot files (.editorconfig, .luarc.json, .luacheckrc, .lint-baseline.json)
never go into the build or the zip.

**Next (a follow-up task for the Lead, build.ps1 owner):**
- **X5 Code-standard scan in -Check:** files over 2500 lines that grew (Z1), `local ADDON, NS = ...` (S4), tabs and
  trailing whitespace (C1, C2), `-- Owner:` header on new files (C4), Blizzard assignments (K5). It fails only on a
  NEW violation against the baseline below.

## R: commits, branches, versions

**R1 Every commit subject carries the task tag** `(T-NNN)`, merges included ("Merge fix/T-566-rc-load into
feat/perf-11 (T-567)"). The body says why. It ends with the attribution lines the session gives.
- Check: `git log --format=%s <base>..HEAD | grep -vc '(T-[0-9]'` → 0.
- Baseline: 7 of the last 200 master commits without it (4 merges, 3 release commits "NairodCDM 1.46.x/1.47.0");
  every commit after the T-537 merge of origin/fix/T-534-diag-printers has one.

**R2 One branch per fix** (process.branches, process.shared-worktree): `fix/T-NNN-<slug>` from the base the task
names, in its own worktree `.work/T-NNN`, pushed, never merged by its author. A release merges branches into a
staging branch for the user's test, then master and a tag. The main folder stays on the branch the user tests.
- Check: `git branch --show-current` matches the task; review: one task per branch.
- Baseline: not counted (the rule in process.branches; review per task).

**R3 The version lives only in the .toc** (`## Version:`), changed only by a release task. Lua reads it with
C_AddOns.GetAddOnMetadata; no version string is written in Lua.
- Check: `rg -n "[\"']\d+\.\d+\.\d+[\"']" -g '*.lua'` prints nothing.
- Baseline: 0 version strings in Lua; .toc 2.0.0.

**R4 Nothing private or generated is committed:** no luac.out, no _scratch, no SavedVariables, no account names,
e-mails or account folders (a WTF path without the account folder is fine).
- Check: `git status --short` before the commit lists only the task's files.
- Baseline: .gitignore covers _scratch/, .work/, *.log, zips.

## Warden review checklist (walk it for every change)

1. Rows touched are named in the report, with the check output (X1 at least). No baseline number went up.
2. Structure: new file in the right folder and .toc section, header (C4), `local ADDON, NS = ...` (S4)? Part rules (S3)?
3. Names: a new NS name assigned only once (S5)? No new global or unprefixed frame name (S6)?
4. Saved data: only core writes it (S7)? A new setting has a default and, if needed, an idempotent migration (S8)?
5. Helpers: is any new function a copy of an owner in split.duplicates (S9)?
6. Size: did a file over 2500 lines grow (Z1)? A function near the locals limit measured (Z2)?
7. Secret values: every new game read checked with issecret before any compare, math, concat, index, nil or shown
   test (K1, K2)? Secret values only into setters whose docs accept them, in pcall, with a fallback (K3)?
8. Combat: aura reads out of combat only, container work out of combat or staged (K4)? Protected or game-owned
   frame work behind InCombatLockdown with a queue (K6)? Deferred work still flushed at combat start (K9)?
9. Taint: hooksecurefunc / HookScript only, no Blizzard assignment, no SetScript on Blizzard frames (K5)?
10. Errors: every new pcall around our code reports with NS.Error (K7)? Flags restored on every path (K8)?
11. Lessons: the lessons.md rules of the touched area hold?
12. Commit: `(T-NNN)` (R1), right branch (R2), no version string (R3), nothing private (R4). Perf work also passes
    mab-perf-standard. A `.lint-baseline.json` change only lowers counts (X3).

## Baseline (master 35f8ffa, 1.48.0, 2026-12-16, T-571; lint rows d5bb6c9, T-575; Z2, X3 rows db8799f, T-608; C7 row fa93451, T-619; Z1, C4 rows 6a4c4c6, T-623; X2 row 52dcc02, T-624; X2, X3, S6, S7 rows after the NairodCDM rename 6b31834, 2.0.0, T-627)

The standard is "no new violations; the baseline only goes down". Record a lower number here when a task cuts one.

| Row | What is counted | Baseline |
|---|---|---|
| Z1 | .lua files over 2500 lines (2000–2500 band) | 0 (5): none (Welcome 2462, Core 2241, Resources 2197, Probe 2184, StyleDesigner 2170) |
| Z2 | functions at ≥ 180 luac slots | 0 (largest: SD.New 169 slots, 38 locals free) |
| C4 | .lua files without the `-- Owner:` header | 0 of 69 |
| C1 | tab-indented lines | 0 |
| C2 | non-LF files in git / trailing-whitespace lines / no final newline / BOM | 0 / 0 / 0 / 0 |
| C3 | file names off the rule | 0 |
| C6 | commented-out code lines | 0 |
| C7 | lines over 160 characters (over 120) | 68 (800; 93 of them in the C4 file headers, 3 from the T-618 split) |
| S4 | .lua files without `local ADDON, NS = ...` | 0 |
| S5 | NS names assigned at file level in two places | 0 |
| S6 | globals written besides the allowed ones (X4) / unprefixed frame names | 0 / 0 |
| S7 | direct saved writes in Options/Diag (build.ps1) / files naming NairodCDMDB besides Core.lua | 0 / 0 |
| S3 | raw NS access or login events in part files | 0 / 0 |
| K5 | Blizzard tables or methods assigned | 0 |
| K7 | closure pcalls without NS.Error in or right after the body | 21 of 40 (to review; pure reads allowed) |
| X3 | LuaLS findings (.lint-baseline.json, may only shrink) / undefined-global | 129 in 44 file+code pairs / 0 |
| X2 | luacheck findings | 0 failing / 143 warnings (W211 77: 62 the unused ADDON header name; W431 40; 26 other) |
| R1 | last 200 master commits without `(T-NNN)` | 7 (none after the T-537 work) |
| R3 | version strings in Lua | 0 |

How the numbers were taken: the command in each row's "Check", plus a read-only Python count for Z2 (luac -l slots)
and K7 (closure pcalls: NS.Error searched from the pcall to 4 lines after the closing `end)`). X3 and X4: the
`build.ps1 -Check` output on master d5bb6c9 (X3 again on db8799f, T-608).

## Rule changes
A rule changes only by the Lead's or the user's decision. Never loosen a rule just to let a change pass.

| Date | Task | Row | Old rule | New rule | Decided by |
|---|---|---|---|---|---|
| 2026-12-16 | T-573 | Z1 | proposed: ≤ 3000 lines, plan the split from 2500 | ≤ 2500 lines, plan the split from 2000 | user |
