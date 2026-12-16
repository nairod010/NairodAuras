-- Setup (core): what sets a spec up without a window. The guide's build steps (the lists, the
-- resource rows, the cast bar), the quiet build of a new spec (T-308), the "Set up this spec?"
-- watch (T-75, T-163) and the event frame that drives them. No frames of its own except the
-- event frame; UI/Welcome.lua (the window, the steps, the prompt and the toast frames) keeps
-- using the same tables: NS.Setup.state, the same functions under the same names.
--
-- (T-341) Split from UI/Welcome.lua. The core never calls NS.Welcome from here: the prompt and
-- the toast are asked for by events the window part listens to (it is loaded first, out of
-- combat only, NS.EnsureOptions):
--   NS.Fire("setupPrompt", key)       show the "Set up this spec?" prompt for spec `key`
--   NS.Fire("setupToast", rec)        show the message after a quiet build (rec: QuietBuild's record)
--   NS.Fire("setupHidePrompt")        hide the prompt (the core resets its own state)
--   NS.Fire("setupHideToast")         hide the message
--   NS.Fire("setupPromptCombat")      a fight starts: a prompt on screen hides and is asked again after it
-- What the core reads of the window: NS.guideState.shown / .offerShown, NS.optionsShown,
-- NS.GuideActive() (Core.lua).
--
-- "Set up this spec?": a small prompt after a real change to a spec with no groups.
-- Shows only when all of these hold, polled every half second after the change
-- (the bars are rebuilt by Core's own handler of the same event meanwhile):
--   a real change of spec during play (not login, /reload or a loading screen:
--   PLAYER_ENTERING_WORLD forgets any wait; not a profile change either,
--   nothing changes the spec then); the spec is known and the bars are built;
--   this spec's entry exists and has no group (it is only LOOKED at, never made:
--   NS.SpecData would make it, see the "phantom spec 0" in D.Rebuild); another
--   spec of the profile has groups (a new player gets the guide, a player who
--   skipped it is not asked at every change); the spec's noSetup flag is not
--   set; the lists can be read and have something to add; out of combat; and
--   no guide, options, unlock mode or Blizzard settings window is open.
-- With a default style set (and the tick in General > My style on) and a profile that already
-- has auras, the spec is set up with that style without asking (QuietBuild), and a small
-- message says so with Undo / Change... / OK.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Transfer.lua") end    -- (T-505) per-file load mark

local G = {}
NS.Setup = G

-- the lists, in build order, with the words the player sees. prev: what the
-- live preview calls the list (Preview.lua NewLayout)
local CARDS = {
    { key = "essential", prev = "main", title = "Main cooldowns", line = "The spells you press most" },
    { key = "utility", prev = "utility", title = "Utility", line = "Defensives and movement" },
    { key = "buffs", prev = "buffs", title = "Buffs", line = "Procs and buffs while up" },
    { key = "bars", prev = "tracked", title = "Tracked auras", line = "Debuffs and long effects" },
}
G.CARDS = CARDS
local MAX_ENTRIES = 16

-- the guide's state. The window reads and writes the same table. state.look is set by the window
-- (it is the picked style card: "clean" | "compact" | "s:<name>" | "own"; the window starts it at
-- NS.Looks.DEFAULT, the quiet build sets it itself)
local state = {
    step = 1,                                    -- the screen: 1 Setup, 2 What next?
    part = 1,                                    -- of screen 1: 1 Icons and auras, 2 Resources and cast bar
    cast = {},                                   -- what was clicked in part 2: { place = "above" | "below" | "free", gcd = bool }; nil = not clicked
    res = {},                                    -- the resource rows clicked in part 2: choice id -> true / false; nothing else
    resList = nil,                               -- the spec's resources as last read (Resources.Choices), nil when it can't be read
    resTag = nil,                                -- the spec that list is for
    resApplied = false,                          -- the clicked rows were built (a second try of the same build skips them)
    domShow = nil,                               -- the Dominion of Argus display clicked on its chip: "demons" | "timer"; nil = as saved (written by the build)
    resScroll = 0,                               -- how far the list is scrolled (pixels)
    ticks = {},                                  -- key -> true / false
    lists = {},                                  -- key -> { total, fresh, all, have, icon, chip... }
    msg = nil,                                   -- what the last build or click said (one fixed place)
    offFailed = false,                           -- the Manager could not be turned off
    cdmFailed = false,                           -- Blizzard's window would not open
    firstGid = nil,                              -- the first group built here
    look = nil,                                  -- (T-307) the picked style card (see above)
    page = 1,                                    -- (T-307) of screen 1: 1 Style, 2 What to show (the window's steps: 1, 2, and 3 = screen 2)
    done = false,                                -- (T-307) a build has been made: step 3 can be clicked
    setDefault = false,                          -- (T-307) the tick "Use it for new groups" (a style, never "own")
    fresh = true,                                -- the profile has no auras yet
    partial = false,                             -- a build made groups but did not finish
    toFree = {},                                 -- ids of the groups built here that still hang from others
    barsAs = "icons",                            -- "Tracked auras as": "icons" (into the Buffs group) or "bars"
    added = {},                                  -- list key -> entries added by this guide (screen 2)
}
G.state = state

local function Red(text) return "|cffff8080" .. text .. "|r" end
G.Red = Red

-- a build is running (the window greys its buttons). The window keeps a copy through G.onBuilding.
G.building = false
local function SetBuilding(v)
    G.building = v
    if G.onBuilding then G.onBuilding(v) end
end
G.SetBuilding = SetBuilding

-- Is Blizzard's own Advanced Cooldown Settings window open?
local function CooldownWindowShown()
    local cv = _G.CooldownViewerSettings
    return cv ~= nil and cv.IsShown ~= nil and cv:IsShown() == true
end
G.CooldownWindowShown = CooldownWindowShown

-- Make the groups built here plain screen positions (Layouts.lua: nothing may
-- stay anchored after a setup). Called once the look is on, or when the guide
-- closes first; the cast bar too only after a new player's build (withCast).
local function FreeBuilt(withCast)
    local gids = state.toFree
    state.toFree = {}
    if #gids == 0 and not withCast then return end
    local ok, err = pcall(NS.Layouts.Free, gids, { cast = withCast == true })
    if not ok then NS.Error("welcome", err) end
end
G.FreeBuilt = FreeBuilt

----------------------------------------------------------------------------
-- The resources list (part 2)
----------------------------------------------------------------------------

-- Resources.Choices() for the spec played, read again whenever the lists are (the
-- window shows, a spec or talent change, a build). nil when it can't be read (in
-- combat, the spec not known yet): the list then says so and asks again by itself.
-- What was clicked belongs to one spec: another spec starts with nothing clicked.
local function ReadResources()
    local tag = NS.SpecKey()
    if state.resTag ~= nil and state.resTag ~= tag then state.res, state.resScroll, state.domShow = {}, 0, nil end
    state.resTag = tag
    local ok, list = pcall(NS.Resources.Choices)
    if ok and not NS.SpecReady() then list = nil end   -- (the spec is not known yet: not a list for "spec 0")
    if ok and type(list) == "table" then
        state.resList = list
    else
        if not ok then NS.Error("welcome", list) end
        state.resList = nil
    end
end
G.ReadResources = ReadResources

-- the group of one of the two marked extra groups of the spec ("resStacks" for stacks
-- entries, "resTime" for time entries), or nil
local function ExtraGid(key, tag)
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        if g and g.cdmList == key then return gid end
    end
    return nil
end

-- is this entry on in the saved data? bar / points: the entry's own `on`; stacks /
-- time: the aura is a bar of the spec's marked extra group
local function SavedOn(e, tag)
    if e.kind == "stacks" or e.kind == "time" then
        local gid = ExtraGid(e.kind == "stacks" and "resStacks" or "resTime", tag)
        return gid ~= nil and NS.Resources.ChoiceIn(e, gid, tag) ~= nil
    end
    return e.on == true
end

-- What the list shows and a build would do. One row for each entry of Choices(), in
-- its order: saved (what the profile has now), on (what is ticked: what was clicked,
-- else for a new player the entries with core = true, else what is saved) and clicked.
-- Nothing is applied until a click and a build. nil rows when it can't be read.
-- Is the list a new player's (the entries with core = true ticked, every row sent)?
-- Only until the resources were built once: a new player who built only these has
-- no aura yet (still "fresh" for the look and the first build), but the list now
-- shows what is saved, like a profile's. "Once" is a saved mark per spec
-- (resources.guideSet[tag], written when the build succeeded, no default needed), so it
-- holds after the guide is closed and opened again, and after a /reload.
local function ResSet(tag)
    local s = NS.db and NS.db.resources
    return type(s) == "table" and type(s.guideSet) == "table" and s.guideSet[tag] == true
end

local function ResFresh()
    -- (T-308: state.quiet: the quiet build of a new spec sets every row, like a new player's build)
    return (state.fresh or state.quiet == true) and not ResSet(NS.SpecKey())
end
G.ResFresh = ResFresh

-- the Dominion of Argus bar's display: as saved, and as it shows now (the chip's click, until the build)
local function SavedDomDisplay()
    local d = NS.db and NS.db.resources and NS.db.resources.dominion
    return d and d.display == "timer" and "timer" or "demons"
end
local function DomDisplay() return state.domShow or SavedDomDisplay() end
G.DomDisplay = DomDisplay

-- the build writes the clicked display (only when the setup is finished, like the other choices)
-- The two displays have different heights: what hangs above the bar (the cast bar, the GCD
-- bar, the buffs) is laid out again (Layouts.StackChanged; a group the player moved is left
-- alone). afterLook: Styles.Apply has just run, so its Undo takes the display back too.
local function ApplyDomDisplay(afterLook)
    local want = state.domShow
    state.domShow = nil
    local d = NS.db and NS.db.resources and NS.db.resources.dominion
    if want and d and want ~= SavedDomDisplay() then
        local old = d.display
        d.display = want
        local ok, rec = pcall(NS.Layouts.StackChanged)
        if not ok then NS.Error("welcome", rec); rec = nil end
        if afterLook then
            NS.Styles.AttachUndo(function()
                d.display = old
                local okU, errU = pcall(NS.Layouts.UndoStackChange, rec)
                if not okU then NS.Error("welcome", errU) end
                if not rec and NS.Resources and NS.Resources.Layout then pcall(NS.Resources.Layout) end
            end)
        end
    end
end

local function ResView()
    local list = state.resList
    if not list then return { rows = nil, dirty = next(state.res) ~= nil } end
    local tag = NS.SpecKey()
    local rows = {}
    for _, e in ipairs(list) do
        local saved = SavedOn(e, tag)
        local c = state.res[e.id]
        local on = c
        if on == nil then
            if ResFresh() then on = e.core == true else on = saved end
        end
        rows[#rows + 1] = { e = e, saved = saved, on = on == true, clicked = c ~= nil }
    end
    return { rows = rows, dirty = next(state.res) ~= nil }
end
G.ResView = ResView

-- would a build change the resources? A click does; for a new player so do the ticks
-- of the list (what a new player's build sets) when they differ from what is saved.
-- The build buttons also work when only this was changed.
local function ResDirty()
    if next(state.res) ~= nil then return true end
    if state.domShow ~= nil and state.domShow ~= SavedDomDisplay() then return true end
    if ResFresh() then
        for _, r in ipairs(ResView().rows or {}) do
            if r.on ~= r.saved then return true end
        end
    end
    return false
end
G.ResDirty = ResDirty

-- the picks for Layouts.SetResources: only the rows that were clicked; for a new player
-- every row, so that a main power that is not ticked is really off for this spec
local function ResPicks()
    local v = ResView()
    local picks = {}
    for _, r in ipairs(v.rows or {}) do
        if ResFresh() or r.clicked then picks[#picks + 1] = { choice = r.e, on = r.on, saved = r.saved } end
    end
    return picks
end

-- read the four lists again (the spec, the talents or the Manager's data changed)
local function ReadLists()
    NS.Catalog.Dirty()
    ReadResources()
    local tag = NS.SpecKey()
    for _, card in ipairs(CARDS) do
        local info = { fresh = 0, total = 0, all = {}, have = {} }
        local list, why = NS.Layouts.Entries(card.key)
        if not list then
            info.unreadable = true
            info.chip, info.tone = "CAN'T READ NOW", "danger"
            if why == "in combat" then info.chip = "NOT IN COMBAT" end
        else
            info.total = #list
            for _, e in ipairs(list) do
                local item = { name = e.name, icon = e.icon }
                if #info.all < MAX_ENTRIES then info.all[#info.all + 1] = item end
                if NS.HasBar(e, tag) then
                    if #info.have < MAX_ENTRIES then info.have[#info.have + 1] = item end
                else
                    info.fresh = info.fresh + 1
                    if not info.icon and e.icon then info.icon = e.icon end
                end
            end
            info.icon = info.icon or (info.all[1] and info.all[1].icon) or nil
            if info.total == 0 then
                info.chip, info.tone = "NOTHING HERE", "dim"
            elseif info.fresh == 0 then
                info.chip, info.tone = "ADDED", "ok"
            end
        end
        info.enabled = info.chip == nil
        if state.ticks[card.key] == nil then state.ticks[card.key] = true end
        state.lists[card.key] = info
    end
end

-- the lists are read when the window shows and when the game's data changes, not
-- on every tick of a box. Returns true when they were read again.
local function EnsureLists()
    if state.stale or not state.lists.essential then
        ReadLists()
        state.stale = false
        return true
    end
    return false
end
G.EnsureLists = EnsureLists

-- does the profile have an aura anywhere (any spec, any class)? The same rule
-- as the one that makes the guide due (NS.ProfileIsEmpty): groups do not count,
-- so a profile with only empty groups is a new player's too.
-- The bars the resource list put in the marked extra groups (Backdraft, Stagger
-- timers...) do not count: a profile with only those is still a new player's, for the
-- look and for the first build (Core's ProfileIsEmpty counts them; it decides only when
-- the guide appears by itself, and a profile with just those has used part 2 only).
local function HasAuras()
    local db = NS.db
    if NS.ProfileIsEmpty(db) then return false end
    for _, key in ipairs({ "specs", "classes" }) do
        local t = type(db) == "table" and db[key]
        if type(t) == "table" then
            for _, entry in pairs(t) do
                if type(entry) == "table" and type(entry.bars) == "table" then
                    for _, b in ipairs(entry.bars) do
                        local gid = type(b) == "table" and rawget(b, "group")
                        if not (gid and NS.Layouts.IsExtraGroup(gid)) then return true end
                    end
                end
            end
        end
    end
    return false
end
G.HasAuras = HasAuras

----------------------------------------------------------------------------
-- The cast bar section (part 2)
----------------------------------------------------------------------------

-- What part 2 shows now, and what a build would do with it.
--   What is SAVED (Layouts.CastState), for a profile with auras and for a new one
--   alike (a new player's saved cast bar already reads "Above resources" with the
--   GCD tick off; a cast bar that is off or has a place of its own shows no
--   choice), changed only by a click. Nothing is applied until the player clicks.
--   place / gcd: what is shown; dirty: would a build change the cast bar or the GCD
--   bar; gcdOwn: the player has a GCD bar of their own (its tick is greyed and a
--   build never touches it); saved: Layouts.CastState.
local function CastView()
    local saved = NS.Layouts.CastState()
    local c = state.cast
    local v = { saved = saved, gcdOwn = saved.gcdOwn }
    v.place = c.place or saved.place
    v.gcd = saved.gcdAuto
    if c.gcd ~= nil then v.gcd = c.gcd end
    v.dirty = c.place ~= nil or (c.gcd ~= nil and not saved.gcdOwn)
    v.gcdShown = v.place == "above"
    return v
end
G.CastView = CastView

-- would a build change the cast bar or the GCD bar? (the build buttons also work
-- when only this part was changed)
local function CastDirty()
    return CastView().dirty
end
G.CastDirty = CastDirty

-- the cast bar's place and the GCD tick as a build will leave them, for the
-- layout of the groups (buffs hang from what is above the resources): place is
-- nil for a cast bar that stays as it is
local function CastForBuild()
    local v = CastView()
    if not v.dirty then return nil, nil end
    local place = state.cast.place
    if place == nil then place = v.saved.place end
    local gcd = v.gcd
    if v.gcdOwn then gcd = false end
    return place, gcd
end

-- Layouts.SetCast with what was clicked (once the look is on). Returns true, or
-- false after telling the player (state.msg).
-- afterLook: Styles.Apply has just run for this build, so its Undo (the toast, the General
-- page) takes the cast bar's place and the GCD bar back first, then the style.
local function ApplyCast(afterLook)
    local v = CastView()
    if not v.dirty then return true end
    local c = state.cast
    local ok, rec = pcall(NS.Layouts.SetCast, NS.SpecKey(), c.place, c.gcd)
    if not ok then
        NS.Error("welcome", rec)
        state.msg = Red("Something went wrong placing the cast bar.")
        return false
    end
    if rec and afterLook then
        NS.Styles.AttachUndo(function() NS.Layouts.UndoCast(rec) end)
    end
    state.lastCast = rec                         -- (T-308: the quiet build's own record)
    state.cast = {}                              -- done: the window shows what is saved now
    return true
end
G.ApplyCast = ApplyCast

-- Layouts.SetResources with the picks (once the look is on and the bars are as wide
-- as they will be; before the cast bar, which then goes above the extra bars).
-- look: the look the groups of this build got (a look id), or nil (the resource
-- bars' own look is copied). afterLook: Styles.Apply has just run, so its Undo takes the
-- resources back too, after the cast bar's place and before the look.
-- Returns true, or false after telling the player (state.msg). What the "What next?"
-- screen claims is counted from the saved data afterwards, never from the picks.
local function ApplyResources(afterLook, look)
    if state.resApplied then return true end     -- a second try of the same build: already done
    local fresh = ResFresh()                     -- (read before the picks are built: it changes with them)
    local picks = ResPicks()
    if #picks == 0 then ApplyDomDisplay(afterLook); return true end
    local opts = look and look ~= "own" and NS.Looks and { look = NS.Looks.ForBuild(look) } or nil
    local sent = {}
    for i, p in ipairs(picks) do sent[i] = { choice = p.choice, on = p.on } end
    local ok, rec = pcall(NS.Layouts.SetResources, NS.SpecKey(), sent, opts)
    if not ok then
        NS.Error("welcome", rec)
        state.msg = Red("Something went wrong with the resource bars.")
        return false
    end
    if not rec then
        state.msg = Red("The resource bars couldn't be changed now. Try again.")
        return false
    end
    if afterLook then
        NS.Styles.AttachUndo(function() NS.Layouts.UndoResources(rec) end)
    end
    state.lastRes = rec                          -- (T-308: the quiet build's own record)
    -- the groups this build made were hung from the bars as they were before the picks
    -- (a bar switched off is no place to hang from): lay them out again for the bars as
    -- they are now, before the cast bar (and later FreeBuilt) takes their place
    -- (also the groups a look has just laid out and not yet freed: they hung from the bars
    -- as they were)
    do
        local place, gcd = CastForBuild()
        local okR, errR = pcall(NS.Layouts.Replace, state.toFree, NS.SpecKey(),
            place and { castPlace = place, castGcd = gcd } or nil)
        if not okR then NS.Error("welcome", errR) end
    end
    -- what really is there now (the list is read again)
    ReadResources()
    local tag, wrong = NS.SpecKey(), 0
    local now = {}
    for _, e in ipairs(state.resList or {}) do now[e.id] = e end
    for _, p in ipairs(picks) do
        local e = now[p.choice.id]
        local has = e ~= nil and SavedOn(e, tag) or false
        if has == p.on then
            if p.on and (fresh or not p.saved) then state.added.res = (state.added.res or 0) + 1 end
            if not p.on and p.saved then state.added.resOff = (state.added.resOff or 0) + 1 end
        else
            wrong = wrong + 1
        end
    end
    -- (shown on the last screen: W.Go keeps it)
    if wrong > 0 then state.keepMsg = Red("Not every resource bar could be set. You can use the options for the rest.") end
    do
        local s = NS.db.resources
        s.guideSet = type(s.guideSet) == "table" and s.guideSet or {}
        s.guideSet[NS.SpecKey()] = true
    end
    ApplyDomDisplay(afterLook)
    state.res, state.resApplied, state.stale = {}, true, true
    return true
end
G.ApplyResources = ApplyResources

----------------------------------------------------------------------------
-- Building (what the big button does)
----------------------------------------------------------------------------

-- The ticked lists, built in the given look: a look id, a function(style, key)
-- (as Layouts' opts.look takes) or nil (as Layouts makes them without one).
-- Returns "done" (something was built), "nothing" (nothing ticked or nothing
-- new) or "failed" (state.msg says why; whatever was made stays). Out of
-- combat only; a second call only makes what is still missing.
local function RunBuild(look, styleName)
    EnsureLists()
    local keys = {}
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and info.enabled and state.ticks[card.key] then keys[#keys + 1] = card.key end
    end
    state.builtEssential = false                 -- set below: did THIS build make the Essential group?
    if #keys == 0 then return "nothing" end
    SetBuilding(true)
    -- noFree: the groups are freed after the look is on (FreeBuilt), because the
    -- look changes the sizes of the bars they hang from
    -- joinExisting: what the spec already has gets the new auras (no second
    -- group on top of it); a group is made only where there is none
    local opts = { noFree = true, barsAs = state.barsAs, joinExisting = true }
    -- where the cast bar will be, so the buffs hang from what is above the resources
    local castPlace, castGcd = CastForBuild()
    if castPlace then opts.castPlace, opts.castGcd = castPlace, castGcd end
    if type(look) == "function" then opts.look = look
    elseif look and NS.Looks then opts.look = NS.Looks.ForBuild(look)
    elseif styleName then opts.style = styleName end           -- (T-307: Layouts' WithStyle: the groups, places and extras of the style)
    local ok, res = pcall(NS.Layouts.Build, keys, NS.SpecKey(), opts)
    SetBuilding(false)
    state.stale = true                           -- what is tracked has changed
    if not ok then
        NS.Error("welcome", res)
        state.msg = Red("Something went wrong while building. Nothing more was added.")
        return "failed"
    end
    if #res.made > 0 then
        state.partial = true
        if not state.firstGid then state.firstGid = res.made[1].gid end
        for _, m in ipairs(res.made) do
            state.toFree[#state.toFree + 1] = m.gid
            if m.key == "essential" then state.builtEssential = true end
        end
    end
    -- (res.joined: new auras added to a group the spec had, of any list; it is
    -- not freed, not counted as built (Fit/Refit/partial look at res.made only))
    if not state.firstGid and res.joined[1] then state.firstGid = res.joined[1].gid end
    for _, list in ipairs({ res.made, res.joined }) do
        for _, m in ipairs(list) do
            state.added[m.key] = (state.added[m.key] or 0) + (m.added or 0)
        end
    end
    local didSomething = #res.made > 0 or #res.joined > 0
    local problem
    if res.aborted then
        problem = "Couldn't read the Cooldown Manager" .. (res.aborted.why and (" (" .. tostring(res.aborted.why) .. ")") or "") .. ". "
            .. (didSomething and "What was read is built; try again for the rest." or "Nothing was built.")
    else
        for _, s in ipairs(res.skipped) do
            if s.reason == "error" then problem = "Something went wrong building " .. s.name .. "; the others are done." end
        end
    end
    if problem then
        state.msg = Red(problem)
        return "failed"
    end
    return didSomething and "done" or "nothing"
end
G.RunBuild = RunBuild

-- (T-360) "Keep my own look" (the welcome window's build): RunBuild calls this with the NEW group's live
-- style. Copies every key of another spec's style (src; display stays) in place, then makes the sizes
-- right for this kind of group with NS.Looks. Data only. info = { kind = the source group's kind
-- ("utility" | "buffs" | ...), small = the source was a Utility group }.
function G.CopyLook(style, src, key, info)
    if not (style and src) then return end
    local kind, small = info and info.kind, info and info.small
    for k, v in pairs(src) do
        if k ~= "display" then style[k] = type(v) == "table" and NS.CopyTable(v) or v end
    end
    -- The Buffs group's icons are smaller than the main ones (BuffSize). A Buffs group copied
    -- from another spec's Buffs group (or a Utility group) keeps its size as it
    -- is; from a main or plain icon group it becomes the smaller size; and a
    -- main icon group copied from a Buffs group (nothing else to copy) grows back.
    if key == "buffs" then
        if kind == "utility" then
            -- a Utility copy is a step too small: size from this spec's
            -- Essential group (as Layouts does), else add the step back
            local ess = NS.Layouts.CdmGroup("essential", NS.SpecKey())
            local es = ess and NS.StyleOf(ess)
            if es then
                local w = es.iconWidth or es.iconSize or 36
                local h = es.iconHeight or es.iconSize or 36
                NS.Looks.SetIconSize(style, NS.Looks.BuffSize(math.max(w, h)))
            else
                NS.Looks.FromUtility(style)
                NS.Looks.ToBuffs(style)
            end
        elseif kind ~= "buffs" then
            NS.Looks.ToBuffs(style)
        end
    elseif key ~= "bars" and kind == "buffs" then
        NS.Looks.FromBuffs(style)
    elseif key == "essential" and kind == "utility" then
        -- a main group copied from a Utility group (the other spec has
        -- only that): the step back, so it is a main size
        NS.Looks.FromUtility(style)
    end
    -- A Utility group copied from another spec's Utility group is already a
    -- step smaller than that spec's Essential. Layouts takes the step off once
    -- more when this spec has no Essential group to size it from (its own size
    -- is the reference then): add the same step back (NS.Looks.FromUtility,
    -- the step Layouts uses: 5 px, or round(5 * k) on a big screen, or the
    -- held one) so the icons end up the same.
    -- (the same test as Layouts uses: a group with no aura does not count)
    if key == "utility" and small and NS.Layouts.CdmGroup("essential", NS.SpecKey()) == nil then
        NS.Looks.FromUtility(style)
    end
end

----------------------------------------------------------------------------
-- T-308: the quiet build. A spec with no bars, a default style set (and the tick in General > My style
-- on) and a profile that already has auras: the spec is set up with that style without asking, and a
-- small message says so with Undo / Change... / OK. Everything else is the prompt as before.
----------------------------------------------------------------------------

-- takes a quiet build back: the cast bar, the resources, the fit, the style, then the groups the build made
local function QuietUndo(rec)
    if not rec or InCombatLockdown() then return false end
    local function Try(fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then NS.Error("welcome", err) end
    end
    local L = NS.Layouts
    if rec.cast then Try(L.UndoCast, rec.cast) end
    if rec.res then Try(L.UndoResources, rec.res) end
    if rec.fit then Try(L.UndoFit, rec.fit) end
    if rec.styled and NS.Styles.CanUndo() then Try(NS.Styles.Undo) end
    local made = {}
    for _, gid in ipairs(NS.GroupIDs(rec.tag)) do
        if not rec.before[gid] then made[#made + 1] = gid end
    end
    for _, gid in ipairs(made) do Try(NS.RemoveGroup, gid, rec.tag) end
    local s = NS.db and NS.db.resources
    if type(s) == "table" and type(s.guideSet) == "table" then s.guideSet[rec.tag] = nil end
    if NS.Resources and NS.Resources.Layout then Try(NS.Resources.Layout) end
    return true
end
G.QuietUndo = QuietUndo

-- What the Welcome screens and the build read of the player's OTHER specs (moved here
-- unchanged from UI/Welcome.lua; Welcome still has its own copies until its step 2).
-- The display of a style: "icons", "bars", or nil for the resource bars.
local function DisplayOf(style)
    local d = style and style.display
    return d == "icons" and "icons" or (d ~= "resources" and "bars" or nil)
end
G.DisplayOf = DisplayOf

-- the style of one of your groups in ANOTHER spec to copy for a new group of
-- this list, when this spec has no group shown that way (Layouts only looks
-- in the spec it builds in, and would fall back to the plain defaults). The
-- same list first, else any group shown that way; specs in a fixed order.
local function OtherSpecStyle(key)
    local display = key == "bars" and "bars" or "icons"
    local here = NS.SpecKey()
    for _, gid in ipairs(NS.GroupIDs(here)) do
        local g = NS.Group(gid)
        -- (the groups of the resource bars are not the player's own bars or icons)
        if g and not NS.Layouts.IsExtraGroup(g) and DisplayOf(g.style) == display then return nil end    -- Layouts copies from it
    end
    local specs = NS.db and NS.db.specs
    if type(specs) ~= "table" then return nil end
    local names = {}
    for name in pairs(specs) do if tostring(name) ~= here then names[#names + 1] = tostring(name) end end
    table.sort(names)
    local any, plain
    for _, name in ipairs(names) do
        local spec = specs[name] or specs[tonumber(name)]
        for _, gid in ipairs(type(spec) == "table" and spec.groupOrder or {}) do
            local g = NS.Group(gid)
            if g and not NS.Layouts.IsExtraGroup(g) and type(g.style) == "table" and DisplayOf(g.style) == display then
                if g.cdmList == key then return g.style, g.cdmList == "utility", g.cdmList end
                if not any then any = g end
                -- Utility icons are a step smaller and Buffs icons smaller still: neither is
                -- the model of a main icon group while a plain one exists
                if not plain and g.cdmList ~= "utility" and g.cdmList ~= "buffs" then plain = g end
            end
        end
    end
    local pick = plain or any
    if not pick then return nil end
    return pick.style, pick.cdmList == "utility", pick.cdmList
end
G.OtherSpecStyle = OtherSpecStyle

-- The step between Essential and Utility icons of ANOTHER spec of the profile
-- (the sizes "Keep my own look" copies): its real difference, or nil when no
-- spec has both groups (then the step of this screen is used).
function G.SourceStep()
    local specs = NS.db and NS.db.specs
    if type(specs) ~= "table" then return nil end
    local here = NS.SpecKey()
    local names = {}
    for name in pairs(specs) do if tostring(name) ~= here then names[#names + 1] = tostring(name) end end
    table.sort(names)
    local Size = NS.Scale.IconSizeOf
    for _, name in ipairs(names) do
        local spec = specs[name] or specs[tonumber(name)]
        local e, u
        for _, gid in ipairs(type(spec) == "table" and spec.groupOrder or {}) do
            local g = NS.Group(gid)
            if g and type(g.style) == "table" and g.style.display == "icons" then
                if g.cdmList == "essential" and not e then e = Size(g.style) end
                if g.cdmList == "utility" and not u then u = Size(g.style) end
            end
        end
        if e and u and e - u >= 0 then return e - u end
    end
    return nil
end

-- This spec's step between its Essential and Utility icons (>= 0), or nil when it
-- lacks either group (the same rule as the Welcome preview's own look).
function G.StepOf(tag)
    local L = NS.Layouts
    local g, ug = L.CdmGroup("essential", tag), L.CdmGroup("utility", tag)
    if not (g and ug) then return nil end
    local Size = NS.Scale.IconSizeOf
    local d = Size(NS.StyleOf(g)) - Size(NS.StyleOf(ug))
    if d >= 0 then return d end
    return nil
end

-- The build with a style, in its fixed order: the lists (RunBuild), the style, the fit,
-- the resource bars (after the fit, before the cast bar, see ApplyResources), the cast
-- bar, then the groups are freed. Does NOT reset the staged state (state.res / cast):
-- the caller does. Out of combat only; checked first, before anything is written.
-- Returns "done" or "nothing" and the record { fit, res, cast } for the Undo;
-- or nil, step ("build" | "style" | "resources" | "cast"), why, and the record of
-- what was made so far. The building flag is cleared on every way out.
-- When the lists add nothing new it returns "nothing" at once, unless goOnNothing is
-- true: then the style, fit, resources and cast bar still go on and it returns "done"
-- (the guide's part 2 changed, or groups were made by an earlier try).
function G.StyledBuild(name, tag, afterLook, goOnNothing)
    if InCombatLockdown() then return nil, "build", "combat" end
    local S = NS.Styles
    local rec = {}
    local result, step, why
    local was = G.building
    local ok, err = pcall(function()
        step = "build"
        local r = RunBuild(nil, name)
        if r == "failed" then why = tostring(state.msg or "the lists could not be built") return end
        if r == "nothing" and not goOnNothing then result = "nothing" return end
        step = "style"
        local okA, whyA = S.Apply(name, tag)
        if not okA then why = "the style could not be applied (" .. tostring(whyA) .. ")" return end
        local okF, fit = pcall(NS.Layouts.Fit, tag, true)
        if okF then rec.fit = fit else NS.Error("welcome", fit) end
        step = "resources"
        -- (the look behind a preset, nil for a saved style: what the resource groups' look is copied from)
        if not ApplyResources(afterLook, S.PRESETS[name] and name or nil) then
            why = tostring(state.msg or "the resource bars failed") return
        end
        rec.res = state.lastRes
        step = "cast"
        if not ApplyCast(afterLook) then why = tostring(state.msg or "the cast bar failed") return end
        rec.cast = state.lastCast
        FreeBuilt(true)
        result = "done"
    end)
    SetBuilding(was)                             -- (the flag as it was, also after an error)
    if not ok then
        NS.Error("styled build", err)            -- (an error is logged here once: callers only show a message)
        return nil, step, tostring(err), rec
    end
    if why then return nil, step, why, rec end
    return result, rec
end

-- builds the spec `key` (the one played) with the default style, using the guide's own build steps; returns
-- the record for QuietUndo, or nil after an error (what was done is taken back)
local function QuietBuild(key)
    local S = NS.Styles
    local name = S.DefaultName()
    if not (name and S.Get(name)) or InCombatLockdown() then return nil end
    local rec = { tag = key, name = name, before = {} }
    for _, gid in ipairs(NS.GroupIDs(key)) do rec.before[gid] = true end
    state.look = S.PRESETS[name] and name or ("s:" .. name)
    state.cast, state.res, state.resApplied, state.domShow, state.msg = {}, {}, false, nil, nil
    state.partial, state.added, state.toFree, state.firstGid = false, {}, {}, nil
    state.ticks, state.lists, state.stale, state.lastRes, state.lastCast = {}, {}, true, nil, nil
    state.quiet = true                           -- (every resource row is sent, as for a new player)
    local r, got, why, part = G.StyledBuild(name, key, false)
    state.quiet = false
    if r == "done" then
        rec.styled, rec.fit, rec.res, rec.cast = true, got.fit, got.res, got.cast
        return rec
    end
    if r == "nothing" then why = "nothing to build" end
    -- (on a failure `got` is the step; what was made so far is taken back)
    if not r and part then
        rec.styled = got == "resources" or got == "cast"
        rec.fit, rec.res, rec.cast = part.fit, part.res, part.cast
    end
    NS.Error("welcome", tostring(why))
    FreeBuilt(false)
    QuietUndo(rec)
    return nil
end

-- may this spec change be set up quietly? (the checks that need only saved data; PromptCheck has done the rest)
local function QuietWanted()
    local S = NS.Styles
    return S and S.HasDefault() and NS.acct and NS.acct.styleAutoBuild ~= false and HasAuras()
end

----------------------------------------------------------------------------
-- "Set up this spec?" (the watch; the prompt and the toast frames are in UI/Welcome.lua)
----------------------------------------------------------------------------

local PROMPT_POLL, PROMPT_TRIES, PROMPT_NOTHING = 0.5, 40, 3
G.pending = nil                                  -- the spec a change is being watched for (nil: nothing); the prompt clears it too
local pollToken, tries, nothing = 0, 0, 0
local lastSpec                                   -- the spec we saw last (nil: not known yet)

-- is a window in the way? (the guide, the options, unlock mode, Blizzard's settings or its cooldown window)
local function WindowInTheWay()
    if NS.GuideActive() or (NS.guideState and NS.guideState.shown) then return true end
    if NS.optionsShown then return true end
    if NS.Unlock and NS.Unlock.active then return true end
    if SettingsPanel and SettingsPanel:IsShown() then return true end
    if CooldownWindowShown() then return true end
    return false
end
G.WindowInTheWay = WindowInTheWay

-- this spec's entry, only if it already exists (never made by looking)
local function SpecEntry(key)
    local specs = NS.db and NS.db.specs
    local spec = type(specs) == "table" and specs[key] or nil
    if type(spec) == "table" and type(spec.groupOrder) == "table" then return spec end
    return nil
end
G.SpecEntry = SpecEntry

local function OtherSpecHasGroups(key)
    for name, spec in pairs(NS.db.specs) do
        if tostring(name) ~= key and type(spec) == "table" and type(spec.groupOrder) == "table"
            and #spec.groupOrder > 0 then
            return true
        end
    end
    return false
end

-- is there something to add from the Cooldown Manager? true / false, or nil
-- when a list can't be read now
local function SomethingToBuild(key)
    NS.Catalog.Dirty()
    for _, card in ipairs(CARDS) do
        local list = NS.Layouts.Entries(card.key)
        if not list then return nil end
        for _, e in ipairs(list) do
            if not NS.HasBar(e, key) then return true end
        end
    end
    return false
end

-- "show", "wait" (try again soon), "combat" (the end of combat tries again)
-- or "drop" (not for this change)
local function PromptCheck()
    local key = NS.SpecKey()
    if key ~= G.pending then return "drop" end
    if NS.WelcomeDue() then return "drop" end    -- the guide is due: never both
    if InCombatLockdown() then return "combat" end
    if not (NS.SpecReady() and NS.Display and NS.Display.built and NS.db) then return "wait" end
    local spec = SpecEntry(key)
    if not spec then return "wait" end           -- the rebuild has not made it yet
    if #spec.groupOrder > 0 or spec.noSetup == true then return "drop" end
    if not OtherSpecHasGroups(key) then return "drop" end
    if WindowInTheWay() then return "wait" end
    local can = SomethingToBuild(key)
    if can == nil then return "wait" end
    if can == false then
        -- an empty list may only mean the data is not there yet: a few looks
        nothing = nothing + 1
        return nothing >= PROMPT_NOTHING and "drop" or "wait"
    end
    return "show"
end

-- the prompt and the toast are frames of the options part: it is loaded first (out of combat
-- only), then asked by an event
local function ShowPrompt(key)
    if NS.EnsureOptions() then NS.Fire("setupPrompt", key) end
end
local function ShowToast(rec)
    if NS.EnsureOptions() then NS.Fire("setupToast", rec) end
end

local function PromptStep(token)
    if token ~= pollToken or not G.pending then return end
    local r = PromptCheck()
    if r == "show" then
        local key = G.pending
        if QuietWanted() and not InCombatLockdown() and not G.building then
            G.pending = nil
            local rec = QuietBuild(key)
            if rec then ShowToast(rec) return end
            -- (the build failed and was taken back: the prompt asks as it always did)
        end
        ShowPrompt(key)
    elseif r == "wait" then
        tries = tries + 1
        if tries > PROMPT_TRIES then G.pending = nil return end
        C_Timer.After(PROMPT_POLL, function() PromptStep(token) end)
    elseif r == "drop" then
        G.pending = nil
    end
    -- "combat": nothing more until PLAYER_REGEN_ENABLED
end

local function PromptStart()
    pollToken = pollToken + 1
    tries, nothing = 0, 0
    local token = pollToken
    C_Timer.After(PROMPT_POLL, function() PromptStep(token) end)
end

function G.HidePrompt()
    G.pending = nil
    pollToken = pollToken + 1
    local offer = NS.guideState and NS.guideState.offerShown == true
    NS.Fire("setupHidePrompt")                   -- the window part hides the prompt, if it is there
    -- the new-profile offer hidden by something else (options, a game window, combat, a
    -- loading screen): it was not answered, so the guide's watch offers it again when nothing
    -- is in the way (NS.MaybeOpenWelcome asks the same questions)
    if offer then
        NS.guideState.offerShown = false
        NS.welcomeAutoTried = nil
        if NS.GuideWatch then NS.GuideWatch() end
    end
end

local pev = CreateFrame("Frame")
pev:RegisterEvent("PLAYER_ENTERING_WORLD")
pev:RegisterEvent("PLAYER_REGEN_DISABLED")
pev:RegisterEvent("PLAYER_REGEN_ENABLED")
pev:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
pev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- login, /reload, a loading screen: never ask for these
        G.HidePrompt()
        NS.Fire("setupHideToast")
        lastSpec = NS.SpecReady() and NS.SpecKey() or nil
    elseif event == "PLAYER_REGEN_DISABLED" then
        NS.Fire("setupHideToast")
        if NS.guideState and NS.guideState.offerShown then
            G.HidePrompt()                       -- the new-profile offer: the watch brings it back after the fight
        else
            NS.Fire("setupPromptCombat")         -- a spec prompt on screen hides, asks again after combat if it still holds
        end
        pollToken = pollToken + 1                -- no polling during combat
    elseif event == "PLAYER_REGEN_ENABLED" then
        if G.pending then PromptStart() end
    else
        if not NS.SpecReady() then return end
        local key = NS.SpecKey()
        if lastSpec == nil then lastSpec = key return end       -- the first we hear of it
        if key == lastSpec then return end                      -- talents, not a new spec
        lastSpec = key
        G.HidePrompt()
        G.pending = key
        PromptStart()
    end
end)
