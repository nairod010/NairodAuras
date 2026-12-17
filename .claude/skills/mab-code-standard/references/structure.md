# Structure and size rows

Each row: the rule, how to check it, and today's baseline (master 35f8ffa, 1.48.0, measured 2026-12-16, T-571).
Commands run from the repo root in Git Bash; `luac` is the Lua 5.1 one ("C:\Program Files (x86)\Lua\5.1").

## S: structure

**S1 Folder roles.** Code lives in seven folders, each with one role:
Core (store, settings, events, slash, shared helpers), Sources (game data: auras, CDM mirror, cooldowns, items,
totems, talents, AuraContainer), Render (our bars and their layout), Features (standalone bars: resources, cast/GCD,
class bars), UI (options, guide, previews, unlock, data the options and the core share), Debug (probe and reports),
Media (bundled fonts and textures).
- Check: review: a new file sits in the folder of its role. `git ls-files '*.lua' '*.xml' | cut -d/ -f1 | sort -u`
  lists only these folders.
- Baseline: 47 .lua + 1 .xml, all in the seven folders.

**S2 The .toc is the only file list** (build.manifest-and-testing). Every .lua/.xml is listed once, in load order,
under a `# Section` comment line. No file list anywhere else (no XML includes of Lua, no second .toc in the repo).
- Check: `build.ps1 -Check` (listed files exist, every file listed, none twice). Review: a new block has a comment.
- Baseline: Check passed; 10 commented sections.

**S3 Load-on-demand parts** (split.lod-rules). A part is a `#@module <Name>` … `#@end` block plus one
`## X-Module-<Name>: <Folder>, LoadOnDemand[, CoreOwned]` line. Its first file is the bridge (the NS proxy). A part
is loaded only by Core.lua's LoadPart through NS.EnsureOptions / EnsureDiag / EnsureSetup, never in combat. Part
files register no login events and never use pairs/next/rawget/rawset on NS.
- Check: `build.ps1 -Check` (markers, X-Module lines). `rg -n "pairs\(NS\)|next\(NS\b|rawget\(NS,|rawset\(NS,"`
  and `rg -n 'RegisterEvent\("(ADDON_LOADED|PLAYER_LOGIN|PLAYER_ENTERING_WORLD|VARIABLES_LOADED)'` on part files.
- Baseline: 3 parts (Options 10 files, Diag 2, Setup 5); 0 raw NS uses, 0 login events in parts.

**S4 File opening.** The first code line of every .lua is `local ADDON, NS = ...` (`local _, NS = ...` when ADDON
is unused). State is shared only through NS.
- Check: `rg --files-without-match '^local (ADDON|_), NS = \.\.\.' -g '*.lua'` prints nothing.
- Baseline: 0 files without it (Media/Files.lua uses `_`).

**S5 Module tables and NS names.** A module is one table on NS, PascalCase (NS.Display, NS.Resources), made by its
owner file. A plain NS function or state field is assigned in one file only (lessons.lead.ns-name-overwrite).
- Check: before adding `NS.Name =`, `rg -n "NS\.Name\s*="` shows no other assignment.
  `rg -o --no-filename -N '^NS\.[A-Za-z_]+\s*=' -g '*.lua' | sort | uniq -d` prints nothing.
- Baseline: 0 NS names assigned at file level in two places.

**S6 No globals** except MyAuraBarsDB, SLASH_MYAURABARS1/2 and SlashCmdList.MYAURABARS. Named frames are
globals too: their name starts with `MyAuraBars`.
- Check: `for f in $(git ls-files '*.lua'); do luac -p -l "$f" | grep SETGLOBAL; done` shows only the names above
  (delete luac.out after). `rg -n 'CreateFrame\(\s*"[^"]+"\s*,\s*"' -g '*.lua' | rg -v '"MyAuraBars'` prints nothing.
- Baseline: 0 other globals written; 9 named frames, all `MyAuraBars…`.

**S7 Only the core writes saved data** (arch.ownership, split.core-setters). MyAuraBarsDB is named only in
Core/Core.lua. Options/Diag code writes settings only through NS.Set / NS.SetEach / NS.Edit (Core/Settings.lua).
Parts never migrate or hook. Setup is CoreOwned (core logic loaded on demand).
- Check: `build.ps1 -Check` "settings writes: 0". `rg -n MyAuraBarsDB -g '*.lua'` only in Core/Core.lua.
- Baseline: 0 direct writes in parts; MyAuraBarsDB on 2 lines, both Core/Core.lua.

**S8 Defaults and migrations.** A new or changed saved setting gets its default in NS.DEFAULTS and, when old saves
need it, a step under a new DEFAULTS.version number. A step is idempotent (running it twice changes nothing), only
reads plain values, keeps no table dropped before its replacement is verified, and never stores session state.
Account-level keys are listed in ACCOUNT_KEYS.
- Check: review: diff of NS.DEFAULTS and the migration block; the reviewer asks "what does a second run do?".
- Baseline: DEFAULTS.version 12.

**S9 One home per shared helper** (split.duplicates, arch.shared-helper-scope). Pure helpers (table copy, pixel snap,
plain-number tests, time text) live in the core's first files, Core/Core.lua and Core/Data.lua; media helpers in
Media/Media.lua; options-only widgets in UI/UIKit.lua. Use the owner listed in split.duplicates; never paste a copy
into a module. Share a helper only between callers doing the same job: no flag table that switches it per caller.
- Check: before writing a helper, `rg -n "function [A-Za-z_.:]*<Name>"` and read split.duplicates. Review question:
  "is this a copy of an existing helper?"
- Baseline: the owners in split.duplicates; the copies kept on purpose are listed there.

**S10 One feature, one owner file.** A feature's state lives on its module table, its events are registered in its
own file, and another file calls it through NS (or NS.Fire/NS.On for core → UI, split.bridge), never by reaching
into its locals.
- Check: review question: "which file owns this, and does any other file now write its state?"
- Baseline: as in arch.ownership; no measured count.

## Z: size budgets

**Z1 File length ≤ 2500 lines** (user, T-573). From 2000 lines, plan the split before adding a feature. A file
over 2500 never grows: new code goes into a new file (registered in the .toc in its order) or a split.
- Check: `wc -l $(git ls-files '*.lua') | sort -n | tail` (line count of the stored file).
- Baseline: 0 files over 2500 (the last one, Render/Bars.lua 3150, was split in T-622).
  In the 2000–2500 band: UI/Welcome.lua 2462, Core/Core.lua 2241, Features/Resources.lua 2197,
  Debug/Probe.lua 2184, UI/StyleDesigner.lua 2170. Total 49,352 lines in 69 files (UI/Options.lua split into
  UI/Options/, 11 files, T-577; Sources/Container.lua split into Sources/Container/, 9 files, T-594;
  UI/StyleDesignerControls.lua, T-607; Features/Res_DominionBar.lua, T-614; UI/PreviewLayout.lua, T-618;
  Render/BarsBuild.lua, T-622).

**Z2 Function locals headroom** (the 200-active-locals limit; lessons.lead.styledesigner-locals-limit, T-382).
A function keeps at least 20 locals free. Screen with the stack slots luac reports; measure a flagged function by a
dummy-local binary search (add N `local _xN` lines until luac fails), not by `luac -l -l` counts. When near the
limit, move groups of locals into sub-tables or a new file; never cram.
- Check: `luac -p -l <file> | grep -E '^[0-9]+\+? params?, [0-9]+ slots'`: any function at 180 slots or more needs
  the measured headroom written in the review.
- Baseline: 0 functions at ≥ 180 slots. The largest is SD.New (UI/StyleDesigner.lua:177), 169 slots, 38 locals free (T-607).
