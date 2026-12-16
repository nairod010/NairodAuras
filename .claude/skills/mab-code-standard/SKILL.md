---
name: mab-code-standard
description: How My Aura Bars (My_Aura_Bars / NairodCDM) code is written and structured, with the checks and the baseline every change must keep. Load it whenever you write, move, split, review or merge My Aura Bars Lua/XML code or its .toc; add a file, module, saved setting, hook or pcall; touch secret values or combat code; write a commit; or review a change as Warden.
---

# My Aura Bars code standard

The user set this on 2026-12-16 (T-571), next to the performance standard (mab-perf-standard). Each rule is a row
with an id, a check (a grep, a `build.ps1 -Check` line or a review question) and a baseline.

**The rule of the baseline:** a change adds no new violation of any row, and the baseline numbers only go down.
Code that is already over a limit may be fixed but never made worse (a file over the line limit does not grow).

## Rows (summary)

| Area | Rows | File |
|---|---|---|
| Structure: folders, .toc, LoD parts, NS, globals, saved data, shared helpers | S1–S10 | [references/structure.md](references/structure.md) |
| Size budgets: file lines, function locals | Z1–Z2 | [references/structure.md](references/structure.md) |
| Style: whitespace, encoding, naming, file header, comments | C1–C9 | [references/style.md](references/style.md) |
| Safety: secret values, taint, combat, pcall, flags | K1–K9 | [references/safety.md](references/safety.md) |
| Commits, branches, versions | R1–R4 | [references/checks.md](references/checks.md) |
| Checks today and next, Warden checklist, baseline table | — | [references/checks.md](references/checks.md) |
| Lessons from reviews, as rules with their task | L1– | [references/lessons.md](references/lessons.md) |

## Before you change code

1. Read the rows of the area you touch, and [references/lessons.md](references/lessons.md).
2. Write the change so every row still holds. A rule you cannot keep goes to the Lead before you write code.
3. Run `luac -p` on the changed files and `build.ps1 -Check` (see checks.md). Run the grep of every row you touched.
4. In the report: the rows touched, the check output, and any baseline number that moved (it may only go down).
5. Hand it to Warden. Warden walks the review checklist in checks.md.

## Hard rules (never traded for anything)

- Secret values: never compare, do arithmetic on, concatenate, index or cache them (K1–K3).
- Taint: hooksecurefunc only, no protected calls in combat, Blizzard bars hidden with alpha 0 (K5–K6).
- Only core code writes MyAuraBarsDB; a saved-setting change needs NS.DEFAULTS plus a DEFAULTS.version migration (S7–S8).
- Code sources: no ArcAuras, Ellesmere, DominionTracker or DeadlyBossMods code. Check the licence before borrowing
  from any other addon (licence.closed-addons).

## Changing a rule

A rule changes only with the Lead's or the user's decision. Log it under "Rule changes" in checks.md with the date,
task, row, old and new rule. Never loosen a rule just to let a change pass.
