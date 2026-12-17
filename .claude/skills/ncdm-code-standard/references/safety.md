# Safety rows (secret values, combat, taint, errors)

These are the project's hard rules written as code rules. Warden reviews every change against them; a change that
breaks one is sent back whatever else it fixes. Baseline: master 35f8ffa, 2026-12-16 (T-571).

"Possibly secret" means any value the game can make secret in combat: aura data and durations, cooldown and charge
info, totem info, unit power and health, a game-driven region's IsShown, text the game writes, and anything
computed from them. In doubt, treat it as secret.

**K1 Never operate on a possibly secret value.** No compare with a value of its own type (`==`, `~=`, `<`, `>`), no
arithmetic, no `..`, no use as a table key or index, no `#`, no `tostring`/`format` of it, no truth test of a secret
boolean (K2), and no caching it past the call that read it. Test first with `issecretvalue(x)` (files alias it as `local issecret = issecretvalue or
function() return false end`). A throttle or memo uses GetTime or plain flags only.
- Check: review question for every new game read: "can this be secret in combat, and is every use behind issecret?"
  Aid: `rg -n "issecret" <file>` near each new read.
- Baseline: 26 of 47 files test with issecret / issecretvalue.

**K2 Nil tests and shown tests** (lessons.warden.nil-test-on-secret, secrets.nil-check-order,
lessons.lead.isshown-can-be-secret). Write `issecret(x) or x ~= nil` on a possibly secret value, in every disjunct of
a condition. Since 12.0 a bare nil test on a secret no longer errors, so this is house style and not a send-back on
its own. A truth test on a secret boolean is wrong, though: `if x then` treats any secret as true. `Region:IsShown()`
on a game-driven region can return a secret boolean, so guard it with issecret before any and/or/if test.
- Check: review: every `IsShown()` and boolean read of game data in a changed line; every `~= nil` / `== nil` on it.
- Baseline: not counted (review rule).

**K3 Secret values go only into setters whose docs accept them**, inside pcall, with a plain fallback. The doc is
the setter's `SecretArguments` field in the read-only export (_xptr_\BlizzardInterfaceCode\Interface\AddOns\
Blizzard_APIDocumentationGenerated); addon code is tainted, so `AllowedWhenUntainted` means "never a secret from us":
- FontString SetText / SetFormattedText: `AllowedWhenTainted` (SimpleFontStringAPIDocumentation.lua:664-667, 539-542).
- StatusBar SetValue / SetMinMaxValues: `AllowedWhenTaintedIfTagged`, only a secret carrying the required tag
  (`SecretArgumentsRequiredTags = { Enum.SecretTag.Quantity }`, the call adds `Enum.SecretAspect.BarValue`):
  SimpleStatusBarAPIDocumentation.lua:360-362 (SetValue) and 232-234 (SetMinMaxValues). An untagged secret is refused.
- StatusBar SetTimerDuration and Cooldown SetCooldownFromDurationObject take the game's LuaDurationObject (from the
  duration APIs), never a secret number: their secret arguments are `AllowedWhenUntainted`
  (SimpleStatusBarAPIDocumentation.lua:337-345, FrameAPICooldownDocumentation.lua:308-316).
Our feeds: Render/Bars.lua Feed* (render.bars-layout-rebuild). If the setter refuses, fall back to plain start/length,
then to text only.
- Check: review: a new feed path names the setter's SecretArguments line, has the pcall and the fallback.
- Baseline: the Bar Feed* methods (Render/Bars.lua). The "SinkOK" gate named in older rules is this pattern; no
  function of that name exists in the code.

**K4 Combat auras go through Blizzard's CustomAuraContainer** (Sources/Container/), set up out of combat
(groups added, options configured), refreshed with UpdateAllAuras on PLAYER_TARGET_CHANGED. Addon Lua never reads
auras in combat; Sources/Auras.lua reads them out of combat only. Never cut aura tracking to save CPU.
- Check: review: a new C_UnitAuras read is on an out-of-combat path; a new AddAuraGroup/configure call checks
   InCombatLockdown() or runs in the staged path (Sources/Container/Stage.lua K.stage).
- Baseline: 169 InCombatLockdown() checks.

**K5 Hooks: hooksecurefunc (or HookScript) only.** Never assign to a Blizzard table, method or global function,
never SetScript on a Blizzard frame. A hooked function of ours becomes a C function: pass `function() X.F() end`
to C_Timer, not X.F (lessons.tracker.hooked-fn-is-c-function).
- Check: `rg -n '^\s*[A-Z][A-Za-z_]*(Frame|Viewer|Mixin|Button|Bar)\s*[.:]\s*\w+\s*=' -g '*.lua'` prints nothing;
  review every `SetScript(` and `hooksecurefunc(` in the diff.
- Baseline: 0 Blizzard assignments; 8 hooksecurefunc call sites.

**K6 No protected work in combat.** Anchoring, showing or configuring secure or game-owned frames (aura containers,
their buttons, Blizzard frames) only when `not InCombatLockdown()`; otherwise queue it for PLAYER_REGEN_ENABLED, and
flush queued work at PLAYER_REGEN_DISABLED (InCombatLockdown is still false there). Blizzard bars are hidden with
SetAlpha(0), never Hide() or SetParent (Sources/Mirror.lua).
- Check: review: each new call on a game-owned frame has the combat test and a queue path.
- Baseline: Mirror hides with SetAlpha(0) only.

**K7 A pcall reports what it catches** (lessons.warden.pcall-must-log, lessons.stylist.pcall-wrapper-logs-error,
lessons.lead.pcall-hides-missing-ui). A pcall around our own code logs the error with `NS.Error(where, err)` (it
feeds /ncdm debug and BugSack). A silent pcall is allowed only around one game-API read whose failure means "no value":
`pcall(C_Spell.GetX, id)`, `pcall(f.GetLeft, f)` or a closure that only returns game reads.
- Check: `rg -n 'pcall\(\s*function' -g '*.lua'`: each closure that does more than return game reads has
  `NS.Error` in its error branch. Review every new pcall.
- Baseline: 550 pcall lines; 242 call a game API directly; 40 wrap a closure, 21 of them with no NS.Error in or right
  after the body (to review: some are pure reads, e.g. Core/Position.lua:457).

**K8 A flag set around a call is cleared on every path** (lessons.warden.hold-flag-pcall,
lessons.stylist.restore-shared-flag-pcall). Run the call under pcall and restore the flag after it, or clear it at
the callee's top.
- Check: review: each `flag = true … call … flag = false` has the restore outside the call's error path.
- Baseline: not counted (review rule).

**K9 Deferred or narrowed work keeps its flush** (lessons.warden.preempted-pass). Work moved to a later frame, a
slice or a narrower pass still runs on every path that needs it: combat start (PLAYER_REGEN_DISABLED flush), a
cancel by a newer rebuild, a skipped event.
- Check: review question: "which path skips this, and who does the work then?"
- Baseline: the staged adds and NS.LoadLater flush at PLAYER_REGEN_DISABLED (Sources/Container/Stage.lua K.StageFlush).
