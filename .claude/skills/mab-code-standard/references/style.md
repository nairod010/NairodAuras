# Style rows

Pins today's style (no switch to tabs, no reformat). Baseline: master 35f8ffa, measured 2026-12-16 (T-571).
Commands run from the repo root in Git Bash. The working tree is CRLF on Windows (core.autocrlf=true) while git
stores LF, so the greps use `--crlf` and the line-ending check reads git's index.

**C1 Indentation: 4 spaces, never tabs.**
- Check: `rg -n '^ *\t' -g '*.lua' -g '*.xml'` prints nothing.
- Baseline: 0 tab-indented lines.

**C2 Encoding and line ends:** UTF-8 without BOM, LF in git, a final newline, no trailing whitespace. Files are
changed only with Edit/Write; line endings are never converted with shell tools (process.line-endings,
lessons.tracker.edit-tool-only).
- Check: `git ls-files --eol -- '*.lua' '*.xml' '*.toc' | grep -vc 'i/lf'` → 0;
  `rg --crlf -n '[ \t]+$' -g '*.lua'` → nothing; `rg -U --files-without-match '\n\z' -g '*.lua'` → nothing;
  `grep -rl $'^\xEF\xBB\xBF' --include='*.lua' .` → nothing.
- Baseline: 0 non-LF files of 49, 0 trailing-whitespace lines, 0 files without a final newline, 0 BOMs.

**C3 Naming.**
- Module tables on NS and their functions: PascalCase (NS.Display, D.Rebuild); methods `Bar:Style`.
- Locals and fields: camelCase (`loadPewDone`, `preScale`).
- Constants: UPPER_SNAKE locals (`local STAGE_MS = 5`).
- Files: PascalCase.lua; class-gated resource files use `Res_<Name>.lua`.
- Named frames: `MyAuraBars…` (S6).
- Check: `git ls-files '*.lua' | rg -v '/[A-Z][A-Za-z]*(_[A-Z][A-Za-z]*)?\.lua$'` prints nothing. Review for the rest.
- Baseline: 0 file names off the rule (4 `Res_` files).

**C4 File header.** Every .lua starts with this block, before `local ADDON, NS = ...`:

```lua
-- <File>: <what it does, one or two lines>.
-- Owner: <agent> (<folder>). Load: <core | part Options / Diag / Setup>, after <file before it in the .toc>.
-- Must not: <what it never does, e.g. write MyAuraBarsDB, run in combat, read auras in combat, call protected API>.
-- <free notes: the design, its T- tags and memory keys>
local ADDON, NS = ...
```

Owner by folder (Lead decision, T-571): Core/ = Responsive Rita; Sources/, Features/, Debug/ = Tracker;
Render/, UI/, Media/ = Stylist. A new file has the header from its first commit. An existing file gets it when its owner
next changes the file.
- Check: `rg --files-without-match '^-- Owner: ' -g '*.lua'` lists the files still without it.
- Baseline: 0 of 69 without the template (every file has the header). Stays 0: a new file starts with it.

**C5 Comments say why.** A comment explains a decision, a trap or a game rule, not what the next line plainly does.
A non-obvious decision or fix carries its task tag `(T-NNN)` and, where one exists, the memory key. No chat in
comments (no "as asked", no names, no dates except in a decision record).
- Check: review question: "would a reader know why without the task?"
- Baseline: 1037 `(T-NNN)` tags.

**C6 No commented-out code.** Usage examples in a header stay, written `--   local x = Module.New(...)`.
- Check: `rg -n '^\s*--\s?(local \w+ =|if .* then$|for .* do$|end\)?$|return \w)' -g '*.lua'` shows only `--   ` usage lines.
- Baseline: 0 commented-out code lines (5 usage examples).

**C7 Line length: no new line over 160 characters;** 120 is the aim.
- Check: `rg --crlf -n '^.{161,}$' -g '*.lua'` on the changed files (compare with the count before).
- Baseline: 68 lines over 160, 800 over 120 (93 of them in the C4 file headers, 3 from the T-618 split; T-619).

**C8 No reused names in a long function** (lessons.lead.review-shadowed-locals). Before a new local in a function
over ~100 lines, grep the function for the name.
- Check: review; luacheck's shadowing warnings W421, W423, W431, W433 (checks.md, X2).
- Baseline: 48 shadowing warnings (W431 40, W421 6, W423 1, W433 1; luacheck 1.2.0, T-624).

**C9 Small diffs.** A change touches only what its task needs: no reformat, no renames on the side, no moved blocks
without a reason in the commit.
- Check: review of `git diff --stat`: every file in it belongs to the task.
- Baseline: n/a (per change).
