# Checks, commits, the Warden checklist and the baseline

## X: checks

**X1 Today, before every hand-off:** `luac -p` (Lua 5.1, "C:\Program Files (x86)\Lua\5.1\luac") on the changed files,
then `powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Check`. Delete luac.out after; never commit it.
`build.ps1 -Check` runs today:
- every .toc file exists, every .lua/.xml is listed, none twice, markers and X-Module lines well formed (S2, S3);
- `luac -p` on all 47 files when a Lua 5.1 luac is on PATH;
- guard check: a core line calling a part's NS table (NS.Options.Open()) without a guard on the line (warning);
- settings writes: an Options/Diag line writing saved settings not through NS.Set / SetEach / Edit (error, S7);
- packed-store reads: a part line indexing `.profiles[` / `.specs[` outside PeekSpec / ProfileTable (warning).

**Next (a follow-up task for the Lead, build.ps1 owner; each skipped with a warning when its tool is missing):**
- **X2 luacheck** with a `.luacheckrc` (std lua51, our globals allow-list, ignore unused args): undefined names,
  accidental globals, shadowing (C8), unreachable code.
- **X3 LuaLS headless** (`lua-language-server --check`) with the .vscode settings as `.luarc.json` and the Ketho
  annotations: misspelled or removed 12.x API names.
- **X4 Globals allow-list** in `.luarc.json` / `.luacheckrc`: write MyAuraBarsDB, SLASH_MYAURABARS1/2,
  SlashCmdList.MYAURABARS, MyAuraBars* frame names; read the Blizzard API by name (S6).
- **X5 Code-standard scan in -Check:** files over 2500 lines that grew (Z1), `local ADDON, NS = ...` (S4), tabs and
  trailing whitespace (C1, C2), SETGLOBAL from `luac -l` (S6), `-- Owner:` header on new files (C4), Blizzard
  assignments (K5). It fails only on a NEW violation against the baseline below.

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
- Baseline: 0 version strings in Lua; .toc 1.48.0.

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
   test (K1, K2)? Secret values only into accepting setters, in pcall, with a fallback (K3)?
8. Combat: aura reads out of combat only, container work out of combat or staged (K4)? Protected or game-owned
   frame work behind InCombatLockdown with a queue (K6)? Deferred work still flushed at combat start (K9)?
9. Taint: hooksecurefunc / HookScript only, no Blizzard assignment, no SetScript on Blizzard frames (K5)?
10. Errors: every new pcall around our code reports with NS.Error (K7)? Flags restored on every path (K8)?
11. Lessons: the lessons.md rules of the touched area hold?
12. Commit: `(T-NNN)` (R1), right branch (R2), no version string (R3), nothing private (R4). Perf work also passes
    mab-perf-standard.

## Baseline (master 35f8ffa, 1.48.0, 2026-12-16, T-571)

The standard is "no new violations; the baseline only goes down". Record a lower number here when a task cuts one.

| Row | What is counted | Baseline |
|---|---|---|
| Z1 | .lua files over 2500 lines (2000–2500 band) | 6 (3): Options 5968, Container 3496, Preview 3379, Bars 3150, StyleDesigner 2576, Resources 2509 (Welcome 2462, Core 2241, Probe 2184) |
| Z2 | functions at ≥ 180 luac slots | 1: SD.New 182 slots, 25 locals free |
| C4 | .lua files without the `-- Owner:` header | 47 of 47 |
| C1 | tab-indented lines | 0 |
| C2 | non-LF files in git / trailing-whitespace lines / no final newline / BOM | 0 / 0 / 0 / 0 |
| C3 | file names off the rule | 0 |
| C6 | commented-out code lines | 0 |
| C7 | lines over 160 characters (over 120) | 68 (688) |
| S4 | .lua files without `local ADDON, NS = ...` | 0 |
| S5 | NS names assigned at file level in two places | 0 |
| S6 | globals written besides the allowed ones / unprefixed frame names | 0 / 0 |
| S7 | direct saved writes in Options/Diag (build.ps1) / files naming MyAuraBarsDB besides Core.lua | 0 / 0 |
| S3 | raw NS access or login events in part files | 0 / 0 |
| K5 | Blizzard tables or methods assigned | 0 |
| K7 | closure pcalls without NS.Error in or right after the body | 21 of 40 (to review; pure reads allowed) |
| R1 | last 200 master commits without `(T-NNN)` | 7 (none after the T-537 work) |
| R3 | version strings in Lua | 0 |

How the numbers were taken: the command in each row's "Check", plus a read-only Python count for Z2 (luac -l slots)
and K7 (closure pcalls: NS.Error searched from the pcall to 4 lines after the closing `end)`).

## Rule changes
A rule changes only by the Lead's or the user's decision. Never loosen a rule just to let a change pass.

| Date | Task | Row | Old rule | New rule | Decided by |
|---|---|---|---|---|---|
| 2026-12-16 | T-573 | Z1 | proposed: ≤ 3000 lines, plan the split from 2500 | ≤ 2500 lines, plan the split from 2000 | user |
