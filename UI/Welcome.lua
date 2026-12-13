-- Welcome: the setup guide, one window of two screens. It builds a new
-- player's bars and icons in one go, or adds a spec's missing auras to a
-- profile that already has some.
-- (T-307) Three steps, shown in a step bar in the header: 1 Style (the style cards of UI/LookPicker.lua:
-- Clean, Compact, your saved styles and, for a profile that has auras, "Keep my own look"; a tick makes the
-- style the default for new groups), 2 What to show (screen 1's lists and, in a second part, the
-- resources and the cast bar, with "Build everything") and 3 What next (screen 2). Steps 1 and 2 are
-- state.page of screen 1; step 3 is screen 2 and can be clicked once a build was made. A build with a style
-- passes it to Layouts (opts.style: the groups, places and extras) and puts it on the bars with
-- NS.Styles.Apply (which Undo takes back); "Keep my own look" is KeepLook as before. W.Open(which): 1, 2, 3 =
-- the steps; "welcome" / "choose" / "look" = 1; "resources" / "cast" = 2; "place" / "done" = 3.
-- (The text below still speaks of "screen 1, parts 1 and 2": those are step 2's two parts.)
--   Screen 1, "Setup": on the left the live preview (NS.Preview.NewLayout: the
--   whole layout with your own spells, in the look you click, changing at once
--   with every tick, look and Icons | Bars choice) and the looks (a profile that
--   already has auras also gets "Keep my own look", picked at first); on the
--   right what to show: four lists to tick (Main cooldowns, Utility, Buffs,
--   Tracked auras shown as icons or as bars), Blizzard's Cooldown Manager, and
--   "Build everything". A new player's build makes the groups in the look,
--   then the resource, cast and GCD bars (BuildNew); in a profile with auras it
--   adds what is ticked and keeps your look (KeepLook), or puts a look on every
--   group of the spec after a confirm (UseLook). "Cooldown settings" opens
--   Blizzard's Advanced Cooldown Settings: the guide hides and comes back on
--   this screen, the lists read again. Building never needs it. The Cooldown
--   Manager is never turned off without its click.
--   Screen 1 has two parts, two tabs on the right (the left side stays): "1 Icons
--   and auras" (everything above) and "2 Resources and cast bar": the cast bar's
--   place, one of three ("Above resources", "Below utility", "Centre, free";
--   choosing one also switches the cast bar on) and, with "Above resources", a
--   tick for the GCD bar above it (Layouts.lua SetCast). A new player starts with
--   "Above resources" and the tick off; a profile that has auras shows what is
--   saved (a cast bar with a place of its own: no choice selected) and changes
--   NOTHING until a choice or the tick is clicked and a build is made ("Build
--   now" in part 1, "Build everything" in part 2: both build the ticks of both
--   parts). Above the cast bar part 2 has the list "RESOURCES AS BARS": one row for
--   each entry of NS.Resources.Choices() (tick, icon or colour square, name, chip BAR /
--   POINTS / STACKS / TIME), about six visible, the wheel scrolls the rest. A new
--   player sees the core entries ticked; a profile with auras sees what is really
--   there (bar / points: entry.on; stacks / time: the aura is a bar of the spec's
--   marked extra group). NOTHING changes until a row is clicked and a build is made,
--   the same model as the cast bar (state.res holds only what was clicked). A build
--   passes the clicked rows to Layouts.SetResources (a new player's build every row),
--   after the look and the widths and before the cast bar's place; the look's Undo
--   takes them back too. A spec that is new in a profile that already has auras is
--   not "fresh" (part 1's rule): it shows what is saved for it, and changes only what
--   is clicked. Choices() that can't be read (combat, spec not known) gives one line
--   and is read again by itself, and after a spec or talent change.
--   Screen 2, "What next?": the result in the same preview, what was added, and
--   three ways on: Move my bars (unlock mode, it comes back here), Change the
--   setup (screen 1) and Open the options. Finish closes it. The bars show
--   sample timers while it is open (W.WantsPreview).
-- It is offered by itself whenever it is due (NS.WelcomeDue in Core.lua: the active
-- profile has no aura at all and the player has not closed the guide for it;
-- NS.MaybeOpenWelcome): the small "Set up this spec?" prompt comes first (W.OfferGuide,
-- the end of the file), for every new empty profile too once the options window is
-- closed, and "Set it up" opens the guide. It opens directly from /mab welcome, the General page and the
-- prompt "Set up this spec?" (end of the file) by hand. W.Open(which): a number
-- (1, 2) or an id: "welcome", "choose", "look" = screen 1, "place", "done" =
-- screen 2. The window can be dragged by its header (the place is not saved).
--
-- How it closes, and what that does to the "closed" mark (NS.WelcomeDone sets
-- db.guideClosed, only while the profile is still empty):
--   the X, Skip setup, Finish, Open options   closed: it doesn't come by itself
--                                         again for this empty profile
--   Esc, the options window opening      only hidden: not closed (it comes
--                                         again at the next login)
--   the GAME closing special frames (every loading screen, losing control,
--   dying, showing the interface again, and the player opening a Blizzard
--   window such as the game menu or Edit Mode): not closed; a guide that had
--   opened by itself comes back (NS.GuideClosedByGame, at most 3 times a
--   session), but only when no such window is open (NS.MaybeOpenWelcome).
--   Esc is told apart by the key being down (IsKeyDown) when it hides.
--   (Blizzard's settings window opening hides it for a while and brings it
--   back when that window closes, see WaitForSettings.)
--   combat starting, Blizzard's settings or Advanced Cooldown Settings window
--   being open, unlock mode ("Move my bars")
--                                         hidden for a while, back on the same
--                                         screen with the same ticks when it ends
-- It takes no keyboard focus and has no full-screen catcher, so movement and
-- spells keep working. Nothing is built in combat.
local ADDON, NS = ...
local UI = NS.UI
local C = UI.C

local W = {}
NS.Welcome = W

local WIN_W, WIN_H = 920, 640
local LEFT_W, HEAD_H = 510, 52
local LP_X, LP_W = 24, LEFT_W - 48                 -- the left pane's content
local RP_X, RP_W = LEFT_W + 24, WIN_W - LEFT_W - 48    -- the right pane's content
local PREVIEW = { x = 12, y = HEAD_H + 22, w = LEFT_W - 24, h = 268 }
local FOOT_Y = 598                                 -- the bottom line: version, notes, Skip

-- The one optional picture of the last screen: the layout in a fight. A
-- picture that is set takes the preview's place there; nil draws the preview.
-- { file = "Interface\\AddOns\\...", w = 486, h = 268, texW = 512, texH = 512 }
W.PICTURES = { fight = nil }

-- the lists, in build order, with the words the player sees. prev: what the
-- live preview calls the list (Preview.lua NewLayout)
local CARDS = {
    { key = "essential", prev = "main", title = "Main cooldowns", line = "The spells you press most" },
    { key = "utility", prev = "utility", title = "Utility", line = "Defensives and movement" },
    { key = "buffs", prev = "buffs", title = "Buffs", line = "Procs and buffs while up" },
    { key = "bars", prev = "tracked", title = "Tracked auras", line = "Debuffs and long effects" },
}
local MAX_ENTRIES = 16
local CDM_BTN_W = 124                              -- the two buttons of the Cooldown Manager box

local F                                          -- the window, built on first use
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
    look = NS.Looks.DEFAULT,                     -- (T-307) the picked style card: "clean" | "compact" | "s:<name>" | "own" (keep my own look)
    page = 1,                                    -- (T-307) of screen 1: 1 Style, 2 What to show (the window's steps: 1, 2, and 3 = screen 2)
    done = false,                                -- (T-307) a build has been made: step 3 can be clicked
    setDefault = false,                          -- (T-307) the tick "Use it for new groups" (a style, never "own")
    fresh = true,                                -- the profile has no auras yet
    partial = false,                             -- a build made groups but did not finish
    toFree = {},                                 -- ids of the groups built here that still hang from others
    barsAs = "icons",                            -- "Tracked auras as": "icons" (into the Buffs group) or "bars"
    added = {},                                  -- list key -> entries added by this guide (screen 2)
}

-- (T-307) The window's styles: the picked card (state.look) is a style key. One table for the helpers
-- (this file is near Lua's limit of locals).
--   ST.Name()        the style's name for NS.Styles ("clean", "compact", a saved name), nil for "own"
--   ST.Get()         a copy of the picked style, or nil (own, or a saved style that is gone)
--   ST.LookId()      the look behind a preset ("clean" / "compact"), nil for a saved style: what
--                    the resource groups' look is copied from
--   ST.Preview(o)    puts the picked style on the preview's arguments, as the Style designer maps it
--   ST.Note()        after a build: the tick "Use it for new groups" sets the default style
local ST = {}
function ST.Name(key)
    key = key or state.look
    if type(key) ~= "string" or key == "own" then return nil end
    return key:match("^s:(.+)$") or key
end
function ST.Get(key)
    local name = ST.Name(key)
    return name and NS.Styles and NS.Styles.Get(name) or nil
end
function ST.LookId(key)
    local name = ST.Name(key)
    return (name and NS.Styles and NS.Styles.PRESETS[name]) and name or nil
end
function ST.Note()
    local name = ST.Name()
    if state.setDefault and name and NS.Styles then
        local ok, why = NS.Styles.SetDefault(name)
        if not ok then NS.Error("welcome", why) end
    end
end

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
local active = false                             -- open, or waiting to come back
local resume = nil                               -- nil | "combat" | "settings" | "cdm" | "unlock" ...
local hiding = false                             -- we are hiding it ourselves
local building = false
local HidePrompt = function() end                -- the "Set up this spec?" prompt (end of the file)

-- T-327: the core reads flags, never this module: NS.guideState.shown (the window is on
-- screen) and NS.previewWanted (its last screen shows sample timers; W.WantsPreview).
-- Set from the places the window shows / hides / changes screen, and just before
-- every UpdatePreview of the bars (PreviewNow).
local function SyncFlags()
    local shown = F ~= nil and F:IsShown() == true
    if NS.guideState then NS.guideState.shown = shown end
    NS.previewWanted = shown and state.step == 2
end
local function PreviewNow()
    SyncFlags()
    NS.Display.UpdatePreview()
end

local ev = CreateFrame("Frame")
local EVENTS = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "CVAR_UPDATE",
    "COOLDOWN_VIEWER_DATA_LOADED", "COOLDOWN_VIEWER_TABLE_HOTFIXED", "TRAIT_CONFIG_UPDATED" }

local function EventOK(name)
    return C_EventUtils == nil or C_EventUtils.IsEventValid == nil or C_EventUtils.IsEventValid(name)
end

local function Listen(on)
    if on then
        for _, e in ipairs(EVENTS) do
            if EventOK(e) then ev:RegisterEvent(e) end
        end
        ev:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
    else
        ev:UnregisterAllEvents()
    end
end

----------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------

-- text width at the window's own scale and font
local function TextW(text, size)
    UI.SetFont(F.measure, size or 12)
    F.measure:SetText(text)
    return math.ceil(F.measure:GetStringWidth())
end

local function At(region, parent, x, y)
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

-- a wrapped paragraph of at most `lines` lines
local function Para(parent, size, color, width, lines)
    local fs = UI.Text(parent, "", size or 12, color or C.dim)
    fs:SetWordWrap(true)
    fs:SetJustifyV("TOP")
    fs:SetWidth(width)
    if lines then fs:SetMaxLines(lines) end
    return fs
end

local function Label(globalName, fallback)
    local v = _G[globalName]
    return type(v) == "string" and v or fallback
end

local function Red(text) return "|cffff8080" .. text .. "|r" end

local function Version()
    local v = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version")
    if not v and GetAddOnMetadata then v = GetAddOnMetadata(ADDON, "Version") end
    return type(v) == "string" and v or ""
end

----------------------------------------------------------------------------
-- Blizzard's Cooldown Manager
----------------------------------------------------------------------------

-- where to find the setting by hand (names from the game's own strings)
local function FindHint()
    return ("Open the game menu, then Options > %s > %s, and untick \"%s\"."):format(
        Label("SETTING_GROUP_GAMEPLAY", "Gameplay"), Label("ADVANCED_OPTIONS_LABEL", "Advanced Options"),
        Label("ENABLE_COOLDOWN_VIEWER", "Enable Cooldown Manager"))
end

local function CooldownManagerState()
    local M = NS.Mirror
    if M and M.CooldownManagerState then
        local ok, s, why = pcall(M.CooldownManagerState)
        if ok then return s, why end
    end
    return "unknown", nil
end

-- "Turn it off": only on the click, never by itself, and not in combat
local function TurnOff()
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return
    end
    state.msg = nil
    local M = NS.Mirror
    if M and M.TurnOffCooldownManager then
        local ok, off = pcall(M.TurnOffCooldownManager)
        state.offFailed = not (ok and off == true)
    else
        state.offFailed = true
    end
    W.Update()
end

-- Is Blizzard's own Advanced Cooldown Settings window open?
local function CooldownWindowShown()
    local cv = _G.CooldownViewerSettings
    return cv ~= nil and cv.IsShown ~= nil and cv:IsShown() == true
end

-- "Cooldown settings": the guide hides (our own hide, not finished: resume =
-- "cdm", the same way as for "Move my bars") and comes back on screen 1 when
-- Blizzard's window closes (W.AfterCooldownSettings).
local function OpenAdvanced()
    if building then return end
    local M = NS.Mirror
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return
    end
    if not (M and M.OpenCooldownSettings) then
        state.cdmFailed = true
        state.msg = "Blizzard's window couldn't be opened here. You can open it from the General page in /mab."
        W.Update()
        return
    end
    state.msg = nil
    local from = state.step
    state.step, state.stale = 1, true            -- where it comes back to (also after combat)
    resume, hiding = "cdm", true
    F:Hide()
    hiding = false
    local ok, opened = pcall(M.OpenCooldownSettings, function() W.AfterCooldownSettings() end)
    if not (ok and opened == true) then          -- it would not open: stay where we were
        resume = nil
        state.step, state.cdmFailed = from, true
        state.msg = "Blizzard's window couldn't be opened here. You can open it from the General page in /mab."
        if active and not F:IsShown() then F:Show() end
        return
    end
    PreviewNow()
    W.WatchCooldownWindow()
end

-- what the Manager box says: title, one short line, and whether "Turn it off" shows
local function CdmInfo()
    local st, reason = CooldownManagerState()
    if st == "on" then
        local sub = "You would see its icons next to yours."
        if state.offFailed then sub = FindHint() end
        return { title = "It is on", sub = sub, off = true }
    elseif st == "off" then
        return { title = "It is off", sub = "Your icons take its place." }
    elseif st == "unknown" and type(reason) == "string" then
        local why = reason:match("^unavailable: (.+)$")
        if why then return { title = "Not available", sub = why, bad = true } end
    end
    return { title = "Can't tell if it is on", sub = "Nothing here needs it." }
end

----------------------------------------------------------------------------
-- The lists to build
----------------------------------------------------------------------------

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

-- the Dominion of Argus bar's display: as saved, and as it shows now (the chip's click, until the build)
local function SavedDomDisplay()
    local d = NS.db and NS.db.resources and NS.db.resources.dominion
    return d and d.display == "timer" and "timer" or "demons"
end
local function DomDisplay() return state.domShow or SavedDomDisplay() end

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

local function AnyTicked()
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and info.enabled and state.ticks[card.key] then return true end
    end
    return false
end

-- is every list that has something to add ticked? (and is there one)
local function AllTicked()
    local any = false
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and info.enabled then
            any = true
            if not state.ticks[card.key] then return false end
        end
    end
    return any
end

-- how many lists have something to add
local function Addable()
    local n = 0
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and info.enabled then n = n + 1 end
    end
    return n
end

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

-- would a build change the cast bar or the GCD bar? (the build buttons also work
-- when only this part was changed)
local function CastDirty()
    return CastView().dirty
end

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
    local opts = look and look ~= "own" and { look = NS.Looks.ForBuild(look) } or nil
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
    building = true
    -- noFree: the groups are freed after the look is on (FreeBuilt), because the
    -- look changes the sizes of the bars they hang from
    -- joinExisting: what the spec already has gets the new auras (no second
    -- group on top of it); a group is made only where there is none
    local opts = { noFree = true, barsAs = state.barsAs, joinExisting = true }
    -- where the cast bar will be, so the buffs hang from what is above the resources
    local castPlace, castGcd = CastForBuild()
    if castPlace then opts.castPlace, opts.castGcd = castPlace, castGcd end
    if type(look) == "function" then opts.look = look
    elseif look then opts.look = NS.Looks.ForBuild(look)
    elseif styleName then opts.style = styleName end           -- (T-307: Layouts' WithStyle: the groups, places and extras of the style)
    local ok, res = pcall(NS.Layouts.Build, keys, NS.SpecKey(), opts)
    building = false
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

-- common start of the three builds: nothing in combat, one at a time
local function CanBuild()
    if building then return false end
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return false
    end
    state.msg = nil
    return true
end

-- a new player: build what is ticked in the look, then the same look for the
-- resource, cast and GCD bars
local function BuildNew()
    if not CanBuild() then return end
    -- a retry after a partial build: the groups made before may have another
    -- look (a different one was picked meanwhile), so the whole spec gets it
    local again = state.partial
    -- (T-307) the picked style: its groups, places and extras (Layouts' opts.style), then the style on the
    -- bars below. A style that is gone since (deleted meanwhile) builds as Clean.
    local styleName = ST.Name()
    if styleName and not NS.Styles.Get(styleName) then state.look = NS.Looks.DEFAULT; styleName = ST.Name() end
    local r = RunBuild(nil, styleName)
    if r == "failed" then W.Update() return end
    -- (nothing ticked in part 1, but part 2 was changed: the look chosen still goes on the
    -- resource, cast and GCD bars, as for any new player's build)
    if r == "nothing" and not state.partial and not (CastDirty() or ResDirty()) then
        state.msg = Red("Nothing new to add.")
        W.Update()
        return
    end
    -- (T-307) NS.Styles.Apply puts the style on the groups, the resource, cast and GCD bars and, where the
    -- style has them, the places (resPos, castPlace, castPos, the texts); its Undo is the options' "Undo"
    local ok, why = NS.Styles.Apply(styleName, NS.SpecKey())
    if not ok then
        state.msg = Red("Your bars are built, but the style couldn't be set on the resource and cast bars (" .. tostring(why) .. "). Try again.")
        W.Update()
        return
    end
    -- the bars as wide as the main icon row, the class resource a pixel above the
    -- power bar (what the look has not already done); then everything is freed
    local okF, errF = pcall(NS.Layouts.Fit, NS.SpecKey(), true)
    if not okF then NS.Error("welcome", errF) end
    -- the extra resource bars (between the points and the cast bar), then the cast bar's
    -- place and the GCD bar (the bars are as wide as they will be now): the buffs and
    -- the cast bar end up above the extras in one go
    if not ApplyResources(again, ST.LookId()) then W.Update() return end
    if not ApplyCast(again) then W.Update() return end
    FreeBuilt(true)                             -- the look is on: now they can be plain places
    ST.Note()
    W.Go(2)
end

-- "bars" or "icons" (a resource group is neither): what Layouts matches on
local function DisplayOf(style)
    local d = style and style.display
    return d == "icons" and "icons" or (d ~= "resources" and "bars" or nil)
end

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

-- The step between Essential and Utility icons of ANOTHER spec of the profile
-- (the sizes "Keep my own look" copies): its real difference, or nil when no
-- spec has both groups (then the step of this screen is used).
local function SourceStep()
    local specs = NS.db and NS.db.specs
    if type(specs) ~= "table" then return nil end
    local here = NS.SpecKey()
    local names = {}
    for name in pairs(specs) do if tostring(name) ~= here then names[#names + 1] = tostring(name) end end
    table.sort(names)
    local function Size(s) return math.max(s.iconWidth or s.iconSize or 36, s.iconHeight or s.iconSize or 36) end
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

-- does this spec have an Essential group? (Layouts sizes Utility from it)
local function HasEssential()
    -- the same test as Layouts uses: a group with no aura does not count
    return NS.Layouts.CdmGroup("essential", NS.SpecKey()) ~= nil
end

-- groups exist, "Keep my own look": build what is ticked with the look you
-- already have: a spec with no group of a kind takes it from your other specs
local function KeepLook()
    if not CanBuild() then return end
    local sources, small, kinds = {}, {}, {}     -- found before building, so a new group is never one
    for _, card in ipairs(CARDS) do
        local style, isUtility, kind = OtherSpecStyle(card.key)
        sources[card.key], small[card.key], kinds[card.key] = style or false, isUtility == true, kind
    end
    local function Copy(style, key)
        local src = sources[key]
        if not src then return end
        for k, v in pairs(src) do
            if k ~= "display" then style[k] = type(v) == "table" and NS.CopyTable(v) or v end
        end
        -- The Buffs group's icons are smaller than the main ones (BuffSize). A Buffs group copied
        -- from another spec's Buffs group (or a Utility group) keeps its size as it
        -- is; from a main or plain icon group it becomes the smaller size; and a
        -- main icon group copied from a Buffs group (nothing else to copy) grows back.
        if key == "buffs" then
            if kinds[key] == "utility" then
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
            elseif kinds[key] ~= "buffs" then
                NS.Looks.ToBuffs(style)
            end
        elseif key ~= "bars" and kinds[key] == "buffs" then
            NS.Looks.FromBuffs(style)
        elseif key == "essential" and kinds[key] == "utility" then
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
        if key == "utility" and small[key] and not HasEssential() then
            NS.Looks.FromUtility(style)
        end
    end
    -- the copied sizes keep the step they have between Essential and Utility
    -- (Layouts Place and the add-back above both use the held step)
    NS.Looks.UseStep(SourceStep())
    local okR, r = pcall(RunBuild, Copy)
    NS.Looks.UseStep(nil)
    if not okR then
        building = false
        NS.Error("welcome", r)
        state.msg = Red("Something went wrong while building. Nothing more was added.")
        r = "failed"
    end
    if r == "failed" then W.Update() return end
    -- another spec of a profile the guide set up: the main icons as wide as the
    -- bars (nothing for a profile made before this: Refit needs the record).
    -- Only when this build made the Essential group: icons the player already
    -- has are not resized by "keep my look". The sizes were copied, not picked
    -- at this screen's factor: the record's factor holds (Fit's "copied").
    if state.builtEssential then
        local okF, errF = pcall(NS.Layouts.Refit, NS.SpecKey(), true)
        if not okF then NS.Error("welcome", errF) end
    end
    if not ApplyResources(false, nil) then FreeBuilt(false) W.Update() return end
    if not ApplyCast() then FreeBuilt(false) W.Update() return end
    FreeBuilt(false)
    W.Go(2)
end

-- only part 2 changed (nothing ticked to add, and "Keep my own look"): the resource
-- bars that were clicked, the cast bar's place or the GCD tick; the same as a build
-- without lists. Nothing of the groups or the look is touched.
local function CastOnly()
    if not CanBuild() then return end
    if not ApplyResources(false, nil) then W.Update() return end
    if not ApplyCast() then W.Update() return end
    W.Go(2)
end

-- groups exist, a look picked: after the player agrees, build what is ticked
-- and put the look on every group of this spec and the profile's bars
local function UseLook()
    if building then return end
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return
    end
    -- (T-307) a preset or a saved style: after the player agrees, build what is ticked and put the style
    -- on every group of this spec and the profile's bars (NS.Styles.Apply, which Undo takes back)
    local name = ST.Name()
    if not (name and NS.Styles.Get(name)) then
        state.msg = Red("That style isn't there any more. Pick another.")
        state.look = NS.Looks.DEFAULT
        W.Update()
        return
    end
    local shown = NS.Styles.PRESETS[name] and (name:sub(1, 1):upper() .. name:sub(2)) or name
    UI.Dialog({
        owner = F,
        title = "Apply this style?",
        text = "Apply " .. shown .. " to every group of this spec? This replaces the look (fonts, textures, colours and sizes) of all of them and of the resource, cast and GCD bars. Your spells stay, and so do groups you moved. You can undo it in the options (General).",
        accept = "Apply",
        cancel = "Cancel",
        danger = true,
        onAccept = function()
            if not (F and F:IsShown() and active) then return end
            if not CanBuild() then return end
            if RunBuild(nil) == "failed" then W.Update() return end
            local ok, why = NS.Styles.Apply(name, NS.SpecKey())
            if not ok then
                state.msg = Red("The style couldn't be set (" .. tostring(why) .. "). Try again.")
                W.Update()
                return
            end
            if not ApplyResources(true, ST.LookId()) then FreeBuilt(false) W.Update() return end
            if not ApplyCast(true) then FreeBuilt(false) W.Update() return end
            FreeBuilt(false)                     -- (groups made before were freed again by Styles.Apply)
            ST.Note()
            W.Go(2)
        end,
    })
end

-- is every list unreadable now (the Cooldown Manager's data not loaded, or combat)?
local function AllUnreadable()
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if not info or not info.unreadable then return false end
    end
    return true
end

-- "Tracked auras as": the player's choice while the list has something to add;
-- else the way the spec has them already (a "Tracked bars" group that is not
-- icons = bars). Second return: can the choice still be made?
local function TrackedAs()
    local info = state.lists.bars
    if info and info.enabled then return state.barsAs, true end
    local g = NS.Layouts.CdmGroup("bars", NS.SpecKey())
    if g and NS.StyleOf(g).display ~= "icons" then return "bars", false end
    return "icons", false
end

-- the big button: what it says, whether it works, what it does
local function BuildButton()
    if state.partial then
        -- a build made groups but did not finish: the same build again makes
        -- what is missing (every list may read ADDED by now)
        local act = state.fresh and BuildNew or (state.look == "own" and KeepLook or UseLook)
        return "Try again", act, not building
    end
    if AllUnreadable() then return "Build everything", nil, false end
    if state.fresh then
        -- nothing to add, or nothing ticked: only the cast bar's place / the GCD tick
        -- clicked in part 2 can still be applied
        if (Addable() == 0 or not AnyTicked()) and (CastDirty() or ResDirty()) then return "Apply", BuildNew, not building end
        if Addable() == 0 then return "Continue", function() W.Go(2) end, true end
        return AllTicked() and "Build everything" or "Build selected", BuildNew,
            AnyTicked() and not building
    end
    if not AnyTicked() then
        -- nothing to add (or nothing ticked): the look alone, or on; or only the
        -- cast bar's place / the GCD tick that was clicked in part 2
        if state.look == "own" then
            if CastDirty() or ResDirty() then return "Apply", CastOnly, not building end
            return "Continue", function() W.Go(2) end, true
        end
        return "Apply this style", UseLook, not building
    end
    return AllTicked() and "Build everything" or "Build selected",
        state.look == "own" and KeepLook or UseLook, not building
end

----------------------------------------------------------------------------
-- Move my bars (unlock mode)
----------------------------------------------------------------------------

local function ClearHint()
    if NS.Unlock and NS.Unlock.SetHint then NS.Unlock.SetHint(nil) end
end

-- Is there something of this spec on screen to move? A group counts only when
-- it is live (not switched off) and holds an aura that is loaded: switched on
-- and its talent condition met, the rule of Render/Bars.lua for o.loaded. Saved
-- data only (never a live aura or a built frame). Used by the last screen, its
-- preview and "Move my bars", so the three agree.
local function AnyVisibleGroup()
    local tag = NS.SpecKey()
    for _, b in ipairs(NS.SpecData(tag).bars) do
        if b.enabled and NS.IsLiveGroup(NS.GroupOf(b, tag)) then
            local pass = true
            if NS.Talents and NS.Talents.Pass then
                local ok, p = pcall(NS.Talents.Pass, b)
                if ok then pass = p ~= nil and p ~= false end
            end
            if pass then return true end
        end
    end
    return false
end

-- something to show on the last screen: a group of the spec, or resource bars this
-- guide built (a spec can have only those)
local function SomethingOnScreen()
    return AnyVisibleGroup() or (state.added.res or 0) > 0
end

-- Hide the guide ourselves (not finished, the same screen afterwards) and open
-- unlock mode with its one-line hint. The guide comes back from
-- W.AfterUnlock, which U.Exit calls however unlock mode ends.
local function MoveBars()
    if building then return end
    local U = NS.Unlock
    if not (U and U.SetHint and U.OnExit) then return end
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return
    end
    state.msg = nil
    resume, hiding = "unlock", true
    F:Hide()
    hiding = false
    U.SetHint("Drag a group, then press Lock & save.")
    NS.Display.SetLocked(false)
    if not U.active then                         -- it would not open: stay as we were
        ClearHint()
        resume = nil
        if active and not F:IsShown() then F:Show() end
    end
end

----------------------------------------------------------------------------
-- What the preview shows
----------------------------------------------------------------------------

-- Your own look, for "Keep my own look": the style of this spec's Essential (else
-- first icon) group, or of your other specs, the first bar group's, and the
-- profile's resource and cast bars. What a spec lacks falls back to the default look.
local function OwnStyle()
    local tag = NS.SpecKey()
    local icons, bars, iconsKind
    local g = NS.Layouts.CdmGroup("essential", tag)
    if g then icons, iconsKind = NS.StyleOf(g), "essential" end
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local st = NS.StyleOf(gid)
        if NS.Layouts.IsExtraGroup(gid) then
            -- (the groups of the resource bars are not the player's own bars or icons)
        elseif st.display == "icons" then
            if not icons then icons, iconsKind = st, NS.Group(gid).cdmList end
        elseif st.display ~= "resources" then
            bars = bars or st
        end
    end
    local fromOther = false
    if not icons then
        local other, _, kind = OtherSpecStyle("essential")
        icons, iconsKind = other, kind
        fromOther = icons ~= nil
    end
    bars = bars or OtherSpecStyle("bars")
    local look = NS.Looks.DEFAULT
    if icons then
        -- The preview draws Utility one step smaller than the main icons. For a
        -- look the step is 5 (its sizes are the unscaled ones); for the player's
        -- own sizes, which are real saved numbers, it is the real difference
        -- between this spec's Essential and Utility groups when it has both, else
        -- the step a setup would use here (NS.Looks.UtilityStep). (A copy: the
        -- player's own style table is never written to.)
        local own = {}
        for key, v in pairs(icons) do own[key] = v end
        -- the model of the main row is a Buffs group (no Essential group): the
        -- build makes main icons at the main size, so the preview draws that
        local utilStep
        if iconsKind == "buffs" then
            NS.Looks.FromBuffs(own)
        elseif iconsKind == "utility" then
            -- the model is a Utility group (this spec has no Essential): the
            -- build makes a main group a step bigger (Looks.FromUtility; another
            -- spec's sizes with the step they have: KeepLook holds it too), so
            -- the preview draws that, and Utility the same step below it
            if fromOther then NS.Looks.UseStep(SourceStep()) end
            utilStep = NS.Looks.UtilityStep()
            NS.Looks.FromUtility(own)
            if fromOther then NS.Looks.UseStep(nil) end
        end
        local step = utilStep or NS.Looks.UtilityStep()
        local ug = NS.Layouts.CdmGroup("utility", tag)
        if g and ug then
            local es, us = NS.StyleOf(g), NS.StyleOf(ug)
            local e = math.max(es.iconWidth or es.iconSize or 36, es.iconHeight or es.iconSize or 36)
            local u = math.max(us.iconWidth or us.iconSize or 36, us.iconHeight or us.iconSize or 36)
            if e - u >= 0 then step = e - u end
        end
        own.utilityStep = step
        -- The Buffs row: this spec's own Buffs group at its real size; else
        -- another spec's Buffs group exactly (what "Keep my own look" copies);
        -- else nothing: the preview takes BuffSize of the main icons.
        local bg = NS.Layouts.CdmGroup("buffs", tag)
        local bst = bg and NS.StyleOf(bg)
        if not bst then
            local other, _, kind = OtherSpecStyle("buffs")
            if other and kind == "buffs" then bst = other end
        end
        if bst and DisplayOf(bst) == "icons" then
            own.buffW = bst.iconWidth or bst.iconSize
            own.buffH = bst.iconHeight or bst.iconSize
        end
        icons = own
    end
    return {
        icons = icons or NS.Looks.StyleFor(look, "icons"),
        bars = bars or NS.Looks.StyleFor(look, "bars"),
        res = NS.db.resources, cast = NS.db.castbars and NS.db.castbars.cast,
        gcd = NS.db.castbars and NS.db.castbars.gcd,
    }
end

-- The arguments of NS.Preview NewLayout:Set: the ticked lists with everything
-- in them, the unticked ones with what the spec has already, a list that can't
-- be read as samples, an empty one not at all.
-- (T-307) the preview arguments for a style, mapped as the Style designer does: its Essential icon slot and
-- its bars slot as complete group styles, its res / cast / gcd values with the sizes scaled to this screen
function ST.Preview(o, style)
    local L = NS.Looks
    local k = L.ScreenFactor()
    local function Scale(t)
        local out = {}
        for key, v in pairs(t or {}) do
            if type(v) == "table" then
                out[key] = NS.CopyTable(v)
            elseif type(v) == "number" and L.SCALED[key] then
                out[key] = L.Scaled(v, k, key)
            else
                out[key] = v
            end
        end
        return out
    end
    local icons, res = NS.LookPicker.CardInput(style)
    local bars = L.StyleFor("clean", "bars")
    local slot = NS.Styles.SlotsByRole(style).bars
    if slot and type(slot.style) == "table" then
        for key, v in pairs(Scale(slot.style)) do bars[key] = v end
        bars.display = "bars"
    end
    local clean = L.Get("clean").data
    o.style = { icons = icons, bars = bars, res = Scale(res), cast = Scale(style.cast or clean.cast),
        gcd = Scale(style.gcd or clean.gcd) }
    o.k = k
end

local function PreviewArgs()
    local lists, show = {}, {}
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if not info or info.unreadable then
            show[card.prev] = true
        else
            local list = (info.enabled and state.ticks[card.key]) and info.all or info.have
            lists[card.prev] = list
            show[card.prev] = #list > 0
        end
    end
    local o = { lists = lists, show = show, trackedAs = TrackedAs(), maxScale = 1.3,
        box = { w = PREVIEW.w, h = PREVIEW.h },
        castIcon = true, barTexts = true }                      -- (T-311) the cast bar's spell icon as the style / your cast bar says
    if state.look == "own" and not state.fresh then
        o.style = OwnStyle()
        o.k = NS.Looks.ScreenFactor()            -- the bars' width limits follow it (as Fit)
    else
        -- (T-307) the picked style, drawn as the build will make it; a style that is gone: Clean
        local st = ST.Get()
        if st then ST.Preview(o, st) else o.look = NS.Looks.DEFAULT end
        o.styleDef = st
    end
    -- the cast bar where it is (or will be) and the GCD bar above it; a place that
    -- was clicked, or a new player's, also means "cast bar on"
    local v = CastView()
    o.castPlace = v.place
    o.gcd = v.place == "above" and v.gcd == true
    -- (T-307) a style with a cast bar of its own place / GCD tick shows it until something is clicked
    local sd = o.styleDef
    o.styleDef = nil
    if sd then
        if state.cast.place == nil and sd.castPlace then
            o.castPlace = sd.castPlace
            if sd.castPlace == "free" and type(sd.castPos) == "table" then o.castPos = sd.castPos end
        end
        if state.cast.gcd == nil and sd.gcdOn ~= nil and not v.gcdOwn then o.gcd = o.castPlace == "above" and sd.gcdOn == true end
    end
    if state.cast.place ~= nil then o.bars = { cast = true } end
    -- the resources as they are ticked (saved data until something is clicked): the main
    -- power and the points follow their ticks, the extra bars (stacks, time bars,
    -- Stagger, extra mana) are rows between the points and the cast bar. A list that
    -- can't be read leaves the preview as it was.
    local rv = ResView()
    if rv.rows then
        o.bars = o.bars or {}
        o.bars.power, o.bars.class = false, false
        o.class = false
        local extras = {}
        for _, r in ipairs(rv.rows) do
            local e = r.e
            if e.id == "power" then
                o.bars.power = r.on
                if e.color then o.powerColor = e.color end
            elseif e.id == "class" then
                o.bars.class = r.on
                if r.on then o.class = { n = e.max, color = e.color } end
            elseif r.on then
                if e.id == "dominion" then
                    -- (a copy: the display the player clicked, not yet saved; the list's entry stays as read)
                    local c = {}
                    for k, v in pairs(e) do c[k] = v end
                    c.display = DomDisplay()
                    e = c
                end
                extras[#extras + 1] = e
            end
        end
        o.extras = extras
    end
    return o
end

----------------------------------------------------------------------------
-- The window: header, the two screens, the bottom line
----------------------------------------------------------------------------

-- "DEMONOLOGY WARLOCK": the spec played and the class
local function SpecLine()
    local name
    if NS.SpecReady and NS.SpecReady() then
        local ok, n = pcall(NS.SpecName, NS.SpecKey())
        if ok and type(n) == "string" and not n:find("^spec ") then name = n end
    end
    local class = UnitClass("player")
    local parts = {}
    if name then parts[#parts + 1] = name end
    if type(class) == "string" then parts[#parts + 1] = class end
    return (table.concat(parts, " ")):upper()
end

local function SectionLabel(parent, text, x, y)
    local fs = UI.Text(parent, text, 10, C.dim)
    At(fs, parent, x, y)
    return fs
end

-- a small accent bar and a caption in the accent colour ("LOOK: CLEAN", "DONE")
local function Caption(parent, x, y)
    local bar = UI.Tex(parent, "ARTWORK", C.accent)
    bar:SetSize(2, 12)
    At(bar, parent, x, y)
    local fs = UI.Text(parent, "", 11, C.accent)
    At(fs, parent, x + 10, y)
    fs:SetWidth(LP_W - 10)
    return fs
end

local function Segments(parent, x, y, w)
    local segs = {}
    local gap = 6
    local sw = math.floor((w - 3 * gap) / 4)
    for i = 1, 4 do
        local t = UI.Tex(parent, "ARTWORK", C.off)
        t:SetSize(sw, 3)
        At(t, parent, x + (i - 1) * (sw + gap), y)
        segs[i] = t
    end
    return segs
end

-- one of the four lists: a click anywhere on the row ticks it
local function NewRow(S, card)
    local b = CreateFrame("Button", nil, S)
    b:SetSize(RP_W, 46)
    b.bg = UI.Tex(b, "BACKGROUND", { 1, 1, 1, 0.04 })
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
    b.mark = UI.Tex(b, "ARTWORK", C.accent)
    b.mark:SetPoint("TOPLEFT", 0, 0)
    b.mark:SetPoint("BOTTOMLEFT", 0, 0)
    b.mark:SetWidth(3)
    b.box = CreateFrame("Frame", nil, b)
    b.box:SetSize(20, 20)
    b.box:SetPoint("LEFT", 14, 0)
    UI.Tex(b.box, "BACKGROUND", C.field):SetAllPoints()
    b.boxLine = UI.Outline(b.box, C.edge)
    b.tick = {}
    for i, spec in ipairs({ { 7, -45, -3, -2 }, { 13, 55, 3, 0.5 } }) do
        local t = UI.Tex(b.box, "OVERLAY", C.accent)
        t:SetSize(spec[1], 2)
        t:SetRotation(math.rad(spec[2]))
        t:SetPoint("CENTER", b.box, "CENTER", spec[3], spec[4])
        b.tick[i] = t
    end
    b.iconBg = UI.Tex(b, "ARTWORK", { 0, 0, 0, 0.6 })
    b.iconBg:SetSize(30, 30)
    b.iconBg:SetPoint("LEFT", 46, 0)
    b.icon = b:CreateTexture(nil, "OVERLAY")
    b.icon:SetPoint("TOPLEFT", b.iconBg, "TOPLEFT", 1, -1)
    b.icon:SetPoint("BOTTOMRIGHT", b.iconBg, "BOTTOMRIGHT", -1, 1)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.name = UI.Text(b, card.title, 13, C.text)
    b.name:SetPoint("TOPLEFT", 88, -8)
    b.line = UI.Text(b, card.line, 11, C.dim)
    b.line:SetPoint("TOPLEFT", 88, -26)
    b.chip = UI.Chip(b)
    b.chip:SetPoint("RIGHT", -10, 0)
    b:SetScript("OnClick", function()
        local info = state.lists[card.key]
        if not (info and info.enabled) or building then return end
        state.ticks[card.key] = not state.ticks[card.key]
        W.Update()
    end)
    return b
end

-- one of the three big rows of screen 2
local function NewBigRow(S, title, line, onClick)
    local b = CreateFrame("Button", nil, S)
    b:SetSize(RP_W, 62)
    b.bg = UI.Tex(b, "BACKGROUND", { 1, 1, 1, 0.04 })
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
    b.title = UI.Text(b, title, 14, C.text)
    b.title:SetPoint("TOPLEFT", 16, -13)
    b.title:SetWidth(RP_W - 56)
    b.line = UI.Text(b, line, 11, C.dim)
    b.line:SetPoint("TOPLEFT", 16, -35)
    b.line:SetWidth(RP_W - 56)
    b.arrow = UI.Text(b, ">", 16, C.accent, "RIGHT")
    b.arrow:SetPoint("RIGHT", -16, 0)
    b:SetScript("OnClick", function() if b.enabled ~= false then onClick() end end)
    function b:Enable(on)
        b.enabled = on
        b:SetAlpha(on and 1 or 0.4)
    end
    return b
end

-- a ticked row for part 2 (the GCD bar): a click anywhere on it ticks it
local function NewTickRow(parent, title, line, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(RP_W, 46)
    b.bg = UI.Tex(b, "BACKGROUND", { 1, 1, 1, 0.04 })
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
    b.mark = UI.Tex(b, "ARTWORK", C.accent)
    b.mark:SetPoint("TOPLEFT", 0, 0)
    b.mark:SetPoint("BOTTOMLEFT", 0, 0)
    b.mark:SetWidth(3)
    b.box = CreateFrame("Frame", nil, b)
    b.box:SetSize(20, 20)
    b.box:SetPoint("LEFT", 14, 0)
    UI.Tex(b.box, "BACKGROUND", C.field):SetAllPoints()
    b.boxLine = UI.Outline(b.box, C.edge)
    b.tick = {}
    for i, spec in ipairs({ { 7, -45, -3, -2 }, { 13, 55, 3, 0.5 } }) do
        local t = UI.Tex(b.box, "OVERLAY", C.accent)
        t:SetSize(spec[1], 2)
        t:SetRotation(math.rad(spec[2]))
        t:SetPoint("CENTER", b.box, "CENTER", spec[3], spec[4])
        b.tick[i] = t
    end
    b.name = UI.Text(b, title, 13, C.text)
    b.name:SetPoint("TOPLEFT", 46, -8)
    b.name:SetWidth(RP_W - 60)
    b.line = UI.Text(b, line, 11, C.dim)
    b.line:SetPoint("TOPLEFT", 46, -26)
    b.line:SetWidth(RP_W - 60)
    b:SetScript("OnClick", function() if b.usable then onClick() end end)
    -- on: ticked; usable: can be clicked (greyed when not)
    function b:Set(on, usable, text)
        b.usable = usable
        b:SetAlpha(usable and 1 or 0.5)
        b.mark:SetShown(on)
        for _, t in ipairs(b.tick) do t:SetShown(on) end
        b.boxLine(on and C.accent or C.edge)
        b.bg:SetVertexColor(1, 1, 1, on and 0.07 or 0.04)
        if text then b.line:SetText(text) end
    end
    return b
end

-- Where part 2's cast bar section starts: below the list of resources. S.resSlot is the
-- frame of that list at the top of part 2 (width RP_W): UpdateResources sets its
-- height (the label, about six rows, a gap), and the cast bar section moves down by
-- that much. The section, the message and the buttons below stay in the window with
-- any number of rows: the list never grows past its six rows, it scrolls.
local PART2_Y = 130
local function PartTwoTop()
    local S = F and F.s1
    local h = S and S.resSlot and S.resSlot.height or 0
    return PART2_Y + h
end

local RES_ROW_H, RES_STEP, RES_VIEW_ROWS = 28, 30, 6
local RES_CHIP = { bar = "BAR", points = "POINTS", stacks = "STACKS", time = "TIME" }

-- the part of the list that shows: moved by the wheel
local function PlaceResRows(S)
    local n = S.resCount or 0
    local total = n * RES_STEP - (RES_STEP - RES_ROW_H)
    local viewH = S.resViewH or 0
    local maxScroll = math.max(0, total - viewH)
    state.resScroll = math.max(0, math.min(maxScroll, state.resScroll))
    S.resRows:ClearAllPoints()
    S.resRows:SetPoint("TOPLEFT", S.resView, "TOPLEFT", 0, state.resScroll)
    local more = maxScroll > 0
    S.resTrack:SetShown(more)
    S.resThumb:SetShown(more)
    if more then
        local th = math.max(18, math.floor(viewH * viewH / total))
        S.resThumb:SetHeight(th)
        S.resThumb:ClearAllPoints()
        S.resThumb:SetPoint("TOPRIGHT", S.resView, "TOPRIGHT", 0, -math.floor((viewH - th) * state.resScroll / maxScroll))
    end
end

local function ScrollRes(delta)
    local S = F and F.s1
    if not S then return end
    state.resScroll = state.resScroll - delta * RES_STEP
    PlaceResRows(S)
end

-- what the Doom Winds bar shows, in plain words, by game version (NS.DoomWinds.Get().mode:
-- "deck" on live, "since" on 12.2; the file may be missing)
local function DoomWindsTip()
    local D = NS.DoomWinds
    local ok, g = pcall(function() return D and D.Get and D.Get() end)
    local mode = ok and type(g) == "table" and g.mode or nil
    local what
    if mode == "since" then
        what = "Shows the stacks spent since the last Doom Winds proc, with marks at 20 and 60 and an estimated chance."
    else
        what = "Shows the 600 cards of the proc deck (3 of them are procs): cards left, procs left and the chance of the next one."
    end
    return what .. " Needs the talents Ascendance and Feral Spirit or Rolling Thunder."
end

-- the words under the mouse for the rows that need some, by entry id (a function when the
-- text depends on the game version)
local RES_TIPS = {
    doomwinds = DoomWindsTip,
    souls = "Shows your Soul Fragments in one bar right above the Fury bar. It fills until Void Metamorphosis can be used; "
        .. "during Metamorphosis it shows the souls towards Collapsing Star. All its options are in /mab > Resources.",
    dominion = "Shows the demons that come through the Dominion of Argus portal, one segment each, with the time they have left. "
        .. "A half filled segment means one more Hand of Gul'dan brings a demon. "
        .. "Once ticked, click the chip to switch between DEMONS (segments and the timer) and TIMER (one bar with the portal's seconds and the demons summoned). "
        .. "All its options are in /mab > Resources.",
}
local function ResTip(id)
    local t = RES_TIPS[id]
    if type(t) == "function" then return t() end
    return t
end

-- one row: tick, icon (a colour square when there is none), name, chip; a click
-- anywhere on it toggles it
local function NewResRow(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(RP_W, RES_ROW_H)
    b.bg = UI.Tex(b, "BACKGROUND", { 1, 1, 1, 0.04 })
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
    b.mark = UI.Tex(b, "ARTWORK", C.accent)
    b.mark:SetPoint("TOPLEFT", 0, 0)
    b.mark:SetPoint("BOTTOMLEFT", 0, 0)
    b.mark:SetWidth(3)
    b.box = CreateFrame("Frame", nil, b)
    b.box:SetSize(16, 16)
    b.box:SetPoint("LEFT", 12, 0)
    UI.Tex(b.box, "BACKGROUND", C.field):SetAllPoints()
    b.boxLine = UI.Outline(b.box, C.edge)
    b.tick = {}
    for i, spec in ipairs({ { 5, -45, -2, -1.5 }, { 10, 55, 2, 0.5 } }) do
        local t = UI.Tex(b.box, "OVERLAY", C.accent)
        t:SetSize(spec[1], 2)
        t:SetRotation(math.rad(spec[2]))
        t:SetPoint("CENTER", b.box, "CENTER", spec[3], spec[4])
        b.tick[i] = t
    end
    b.swatch = UI.Tex(b, "ARTWORK", { 0, 0, 0, 0.6 })
    b.swatch:SetSize(20, 20)
    b.swatch:SetPoint("LEFT", 38, 0)
    b.icon = b:CreateTexture(nil, "OVERLAY")
    b.icon:SetPoint("TOPLEFT", b.swatch, "TOPLEFT", 1, -1)
    b.icon:SetPoint("BOTTOMRIGHT", b.swatch, "BOTTOMRIGHT", -1, 1)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.name = UI.Text(b, "", 13, C.text)
    b.name:SetPoint("LEFT", 68, 0)
    b.chip = UI.Chip(b)
    b.chip:SetPoint("RIGHT", -8, 0)
    b:EnableMouseWheel(true)
    b:SetScript("OnMouseWheel", function(_, delta) ScrollRes(delta) end)
    -- a few words under the mouse for the rows in RES_TIPS (the other rows say it all)
    b:SetScript("OnEnter", function()
        local r = b.row
        local tip = r and ResTip(r.e.id) or nil
        if tip and GameTooltip then
            GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
            GameTooltip:SetText(r.e.name or "", 1, 1, 1)
            GameTooltip:AddLine(tip, 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    b:SetScript("OnClick", function()
        local r = b.row
        if not r or building then return end
        local want = not r.on
        -- clicking back to what is saved is no change (a new player's build sets every row anyway)
        if not ResFresh() and want == r.saved then state.res[r.e.id] = nil else state.res[r.e.id] = want end
        state.resApplied = false
        W.Update()
    end)
    -- the Dominion of Argus row, once ticked: its chip is a two-way switch, DEMONS / TIMER (the
    -- display; written by the build, the preview follows at once). Hidden for every other row.
    b.chipBtn = CreateFrame("Button", nil, b)
    b.chipBtn:SetAllPoints(b.chip)
    b.chipBtn:Hide()
    b.chipBtn:EnableMouseWheel(true)
    b.chipBtn:SetScript("OnMouseWheel", function(_, delta) ScrollRes(delta) end)
    b.chipBtn:SetScript("OnEnter", b:GetScript("OnEnter"))
    b.chipBtn:SetScript("OnLeave", b:GetScript("OnLeave"))
    b.chipBtn:SetScript("OnClick", function()
        local r = b.row
        if not r or building or r.e.id ~= "dominion" or not r.on then return end
        state.domShow = DomDisplay() == "timer" and "demons" or "timer"
        state.resApplied = false                 -- (like the row's click: a retry of a failed build writes it)
        W.Update()
    end)
    return b
end

-- the list's frames, at the top of part 2 (R2)
local function BuildResources(S, R2)
    local slot = S.resSlot
    S.resLabel = SectionLabel(slot, "RESOURCES AS BARS", 0, 0)
    S.resLabel:ClearAllPoints()
    S.resLabel:SetPoint("TOPLEFT", slot, "TOPLEFT", 0, 0)
    S.resNote = UI.Text(slot, "only what your spec has", 10, C.dim, "RIGHT")
    S.resNote:SetPoint("TOPRIGHT", slot, "TOPRIGHT", 0, 0)
    S.resView = CreateFrame("Frame", nil, slot)
    S.resView:SetClipsChildren(true)
    S.resView:EnableMouseWheel(true)
    S.resView:SetScript("OnMouseWheel", function(_, delta) ScrollRes(delta) end)
    S.resRows = CreateFrame("Frame", nil, S.resView)
    S.resRows:SetSize(RP_W, 1)
    S.resRowList = {}
    S.resTrack = UI.Tex(S.resView, "OVERLAY", { 1, 1, 1, 0.08 })
    S.resTrack:SetPoint("TOPRIGHT", S.resView, "TOPRIGHT", 0, 0)
    S.resTrack:SetPoint("BOTTOMRIGHT", S.resView, "BOTTOMRIGHT", 0, 0)
    S.resTrack:SetWidth(4)
    S.resThumb = UI.Tex(S.resView, "OVERLAY", C.accent)
    S.resThumb:SetWidth(4)
    S.resMsg = Para(slot, 11, C.dim, RP_W, 2)
    S.resMsg:SetPoint("TOPLEFT", slot, "TOPLEFT", 0, -20)
    S.resCount, S.resViewH = 0, 0
end

local CAST_CHOICES = {
    { id = "above", label = "Above resources", line = "Right above your resource bars." },
    { id = "below", label = "Below utility", line = "Under your last row of icons." },
    { id = "free", label = "Centre, free", line = "In the middle of the screen. Move it whenever you want." },
}

local function BuildScreen1()
    local S = CreateFrame("Frame", nil, F)
    S:SetAllPoints()
    -- right: two tabs, then part 1 (R1) or part 2 (R2)
    S.setupLabel = SectionLabel(S, "WHAT TO SHOW", RP_X, 68)
    S.setupLabel:SetTextColor(unpack(C.accent))
    local tw = math.floor((RP_W - 6) / 2)
    S.tab1 = UI.Choice(S, "1  Icons and auras", tw, 32, function()
        if building then return end
        state.part = 1
        W.Update()
    end)
    S.tab2 = UI.Choice(S, "2  Resources and cast bar", tw, 32, function()
        if building then return end
        state.part = 2
        W.Update()
    end)
    At(S.tab1, S, RP_X, 86)
    At(S.tab2, S, RP_X + tw + 6, 86)
    local R1 = CreateFrame("Frame", nil, S)
    R1:SetAllPoints(S)
    S.R1 = R1
    S.asLabel = UI.Text(R1, "Tracked auras as", 12, C.dim)
    At(S.asLabel, R1, RP_X, 142)
    S.asIcons = UI.Choice(R1, "Icons", 112, 28, function() state.barsAs = "icons"; W.Update() end)
    S.asBars = UI.Choice(R1, "Bars", 112, 28, function() state.barsAs = "bars"; W.Update() end)
    At(S.asIcons, R1, RP_X + RP_W - 228, 136)
    At(S.asBars, R1, RP_X + RP_W - 112, 136)
    SectionLabel(R1, "COOLDOWNS", RP_X, 178)
    SectionLabel(R1, "BUFFS AND DEBUFFS", RP_X, 298)
    S.rows = {}
    local ys = { 194, 242, 314, 362 }
    for i, card in ipairs(CARDS) do
        S.rows[i] = NewRow(R1, card)
        At(S.rows[i], R1, RP_X, ys[i])
    end
    SectionLabel(R1, "BLIZZARD'S COOLDOWN MANAGER", RP_X, 412)
    S.cdm = CreateFrame("Frame", nil, R1)
    S.cdm:SetSize(RP_W, 84)
    At(S.cdm, R1, RP_X, 426)
    S.cdmBg = UI.Tex(S.cdm, "BACKGROUND", { 1, 1, 1, 0.04 })
    S.cdmBg:SetAllPoints()
    S.cdmLine = UI.Outline(S.cdm, C.edge)
    S.cdmTitle = UI.Text(S.cdm, "", 13, C.text)
    S.cdmTitle:SetPoint("TOPLEFT", 12, -9)
    S.cdmSub = Para(S.cdm, 11, C.dim, RP_W - 24 - CDM_BTN_W - 8, 4)
    S.cdmSub:SetPoint("TOPLEFT", 12, -28)
    -- the two buttons share the right column: "Turn it off" on top (when it
    -- shows), "Cooldown settings" under it
    S.off = UI.Button(S.cdm, "Turn it off", CDM_BTN_W, 24, TurnOff, "accent")
    S.settings = UI.Button(S.cdm, "Cooldown settings", CDM_BTN_W, 24, OpenAdvanced)

    -- part 2: the list of resources (S.resSlot), then the cast bar
    local R2 = CreateFrame("Frame", nil, S)
    R2:SetAllPoints(S)
    S.R2 = R2
    S.resSlot = CreateFrame("Frame", nil, R2)
    S.resSlot:SetSize(RP_W, 1)
    S.resSlot.height = 0
    At(S.resSlot, R2, RP_X, PART2_Y)
    BuildResources(S, R2)
    S.castLabel = SectionLabel(R2, "CAST BAR", RP_X, PART2_Y)
    S.castChoices = {}
    local cw3 = math.floor((RP_W - 12) / 3)
    for i, ch in ipairs(CAST_CHOICES) do
        local b = UI.Choice(R2, ch.label, cw3, 30, function()
            if building then return end
            state.cast.place = ch.id
            W.Update()
        end)
        b.id = ch.id
        S.castChoices[i] = b
    end
    S.gcdRow = NewTickRow(R2, "GCD bar above the cast bar", "10 high, grows with your UI scale", function()
        if building then return end
        local v = CastView()
        state.cast.gcd = not v.gcd
        W.Update()
    end)
    S.castNote = Para(R2, 11, C.dim, RP_W, 3)

    -- the bottom of the right pane: the message, the two buttons, the note
    S.msg = Para(S, 11, C.text, RP_W, 2)
    At(S.msg, S, RP_X, 514)
    -- (T-307) the bottom row: Back, (Build now), and the main button: Next / the build (placed by UpdateScreen1)
    S.build = UI.Button(S, "Next: resources", 222, 42, function() if S.build.onClick then S.build.onClick() end end, "accent")
    At(S.build, S, RP_X, 548)
    S.now = UI.Button(S, "Build now", 108, 42, function() if S.now.onClick then S.now.onClick() end end)
    At(S.now, S, RP_X + 90, 548)
    S.back = UI.Button(S, "Back", 84, 42, function()
        if building then return end
        if state.page == 2 and state.part == 2 then
            state.part = 1
        else
            state.page = 1
        end
        W.Update()
    end)
    At(S.back, S, RP_X, 548)

    -- (T-307) step 1, "Style": the style cards (Clean, Compact, saved ones, and "Keep my own look" for a profile that
    -- has auras), then the tick that makes the style the default for new groups
    local P1 = CreateFrame("Frame", nil, S)
    P1:SetAllPoints(S)
    S.P1 = P1
    SectionLabel(P1, "PICK A STYLE", RP_X, 68):SetTextColor(unpack(C.accent))
    S.picker = NS.LookPicker.New(P1, {
        cols = 2, rows = 2, gap = 12, cardW = math.floor((RP_W - 12) / 2), previewH = 64, selected = state.look, own = true,
        onSelect = function(key)
            if building then return end
            state.look = key
            W.Update()
        end,
    })
    S.picker.frame:SetPoint("TOPLEFT", S, "TOPLEFT", RP_X, -90)
    S.defaultRow = NewTickRow(P1, "Use it for new groups", "Groups you make later start from this style", function()
        if building then return end
        state.setDefault = not state.setDefault
        W.Update()
    end)
    At(S.defaultRow, P1, RP_X, 90 + S.picker.height + 8)
    S.note = UI.Text(S, "", 11, C.dim, "RIGHT")
    S.note:SetPoint("TOPRIGHT", S, "TOPLEFT", WIN_W - 24, -FOOT_Y)
    S.note:SetWidth(RP_W)

    -- left: the look
    S.lookCaption = Caption(S, LP_X, 366)
    S.lookName = UI.Text(S, "", 16, C.text)
    At(S.lookName, S, LP_X, 386)
    S.lookName:SetWidth(LP_W)
    S.lookHint = Para(S, 12, C.dim, LP_W, 2)
    At(S.lookHint, S, LP_X, 412)
    return S
end

local function BuildScreen2()
    local S = CreateFrame("Frame", nil, F)
    S:SetAllPoints()
    -- right: what next
    S.eyebrow = SectionLabel(S, "YOU'RE ALL SET", RP_X, 68)
    local title = UI.Text(S, "What next?", 20, C.text)
    At(title, S, RP_X, 86)
    S.segs = Segments(S, RP_X, 120, RP_W)
    S.move = NewBigRow(S, "Move my bars", "Drag everything where you want it", MoveBars)
    S.change = NewBigRow(S, "Change the setup", "Back to the styles and the lists", function() W.Go(1) end)
    S.options = NewBigRow(S, "Open the options", "Single auras, glows, sounds, profiles", function() W.OpenOptions() end)
    At(S.move, S, RP_X, 146)
    At(S.change, S, RP_X, 216)
    At(S.options, S, RP_X, 286)
    SectionLabel(S, "ADDED", RP_X, 372)
    S.added = {}
    for i = 1, 6 do
        local name = UI.Text(S, "", 13, C.text)
        At(name, S, RP_X, 390 + (i - 1) * 20)
        name:SetWidth(RP_W - 50)
        local num = UI.Text(S, "", 13, C.accent, "RIGHT")
        num:SetPoint("TOPRIGHT", S, "TOPLEFT", RP_X + RP_W, -(390 + (i - 1) * 20))
        num:SetWidth(44)
        S.added[i] = { name = name, num = num }
    end
    S.msg = Para(S, 11, C.text, RP_W, 2)
    At(S.msg, S, RP_X, 508)
    S.finish = UI.Button(S, "Finish", RP_W, 42, function() W.Finish() end, "accent")
    At(S.finish, S, RP_X, 540)
    S.note = UI.Text(S, "You can open this again from the General page.", 11, C.dim, "RIGHT")
    S.note:SetPoint("TOPRIGHT", S, "TOPLEFT", WIN_W - 24, -FOOT_Y)
    S.note:SetWidth(RP_W)

    -- left: done
    S.caption = Caption(S, LP_X, 366)
    S.head = UI.Text(S, "", 18, C.text)
    At(S.head, S, LP_X, 388)
    S.head:SetWidth(LP_W)
    S.lines = {}
    for i = 1, 3 do
        local fs = Para(S, 12, C.dim, LP_W, 2)
        At(fs, S, LP_X, 424 + (i - 1) * 22)
        fs:SetWidth(LP_W)
        S.lines[i] = fs
    end
    return S
end

----------------------------------------------------------------------------
-- Drawing the screens
----------------------------------------------------------------------------

local function ShowMsg(S)
    if state.msg then
        S.msg:SetText(state.msg)
        S.msg:Show()
    else
        S.msg:Hide()
    end
end

-- part 2's list of resources from ResView: one row each (the ticks are what was clicked,
-- else a new player's core entries, else what is saved), about six visible, the wheel
-- scrolls. Sets the height of S.resSlot, which the cast bar section follows.
local function UpdateResources(S)
    local v = ResView()
    local slot = S.resSlot
    local R = v.rows
    if not R or #R == 0 then
        S.resView:Hide()
        S.resTrack:Hide()
        S.resThumb:Hide()
        S.resCount, S.resViewH = 0, 0
        if not R then
            S.resMsg:SetText("Your resources can't be read right now. This list updates by itself when they can.")
            -- read again by itself, like the lists of part 1 (the game's own events do too)
            if not W.resRetry then
                W.resRetry = true
                C_Timer.After(2, function()
                    W.resRetry = false
                    if F and F:IsShown() and state.step == 1 and state.part == 2 and not building then
                        state.stale = true
                        W.Update()
                    end
                end)
            end
        else
            S.resMsg:SetText("Your spec has no resources to show here.")
        end
        S.resMsg:Show()
        slot.height = 16 + 34 + 10
        slot:SetSize(RP_W, slot.height)
        return
    end
    S.resMsg:Hide()
    local n = #R
    local visible = math.min(n, RES_VIEW_ROWS)
    local viewH = visible * RES_STEP - (RES_STEP - RES_ROW_H)
    local more = n > RES_VIEW_ROWS
    local rowW = RP_W - (more and 8 or 0)
    S.resCount, S.resViewH = n, viewH
    S.resView:SetSize(RP_W, viewH)
    S.resView:ClearAllPoints()
    S.resView:SetPoint("TOPLEFT", slot, "TOPLEFT", 0, -16)
    S.resView:Show()
    S.resRows:SetSize(RP_W, n * RES_STEP)
    for i, r in ipairs(R) do
        local b = S.resRowList[i]
        if not b then
            b = NewResRow(S.resRows)
            S.resRowList[i] = b
        end
        b.row = r
        b:Show()
        b:SetSize(rowW, RES_ROW_H)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", S.resRows, "TOPLEFT", 0, -(i - 1) * RES_STEP)
        local on = r.on
        b.mark:SetShown(on)
        for _, t in ipairs(b.tick) do t:SetShown(on) end
        b.boxLine(on and C.accent or C.edge)
        b.bg:SetVertexColor(1, 1, 1, on and 0.07 or 0.04)
        b.name:SetText(r.e.name or "")
        if r.e.icon then
            b.swatch:SetVertexColor(0, 0, 0, 0.6)
            b.icon:SetTexture(r.e.icon)
            b.icon:Show()
        else
            -- no icon (a power): a square in its colour
            local col = r.e.color or { 0.5, 0.5, 0.5 }
            b.swatch:SetVertexColor(col[1], col[2], col[3], 1)
            b.icon:Hide()
        end
        local isDom = r.e.id == "dominion" and on
        local chipText = r.e.charges and "CHARGES" or RES_CHIP[r.e.kind] or ""
        if isDom then chipText = DomDisplay() == "timer" and "TIMER" or "DEMONS" end
        b.chip:Set(chipText, on and "accent" or "dim")
        b.chipBtn:SetShown(isDom)
        b.chip:ClearAllPoints()
        b.chip:SetPoint("RIGHT", -8, 0)
        b.name:SetWidth(math.max(40, rowW - 68 - b.chip.width - 16))
    end
    for i = n + 1, #S.resRowList do
        S.resRowList[i].row = nil
        S.resRowList[i]:Hide()
    end
    PlaceResRows(S)
    slot.height = 16 + viewH + 14
    slot:SetSize(RP_W, slot.height)
end

-- part 2: the list of resources, the cast bar's three places and the GCD tick, from
-- CastView (saved data for a profile that has auras, until something is clicked)
local function UpdatePart2(S)
    UpdateResources(S)
    local v = CastView()
    local R2 = S.R2
    local y0 = PartTwoTop()
    At(S.castLabel, R2, RP_X, y0)
    local cw3 = math.floor((RP_W - 12) / 3)
    for i, b in ipairs(S.castChoices) do
        At(b, R2, RP_X + (i - 1) * (cw3 + 6), y0 + 16)
        b:SetSelected(v.place == b.id)
    end
    local y = y0 + 56
    S.gcdRow:SetShown(v.gcdShown)
    if v.gcdShown then
        At(S.gcdRow, R2, RP_X, y)
        if v.gcdOwn then
            S.gcdRow:Set(false, false, "Your GCD bar has a place of its own. It stays as it is.")
        else
            S.gcdRow:Set(v.gcd == true, not building, "10 high, grows with your UI scale")
        end
        y = y + 54
    end
    local line
    for _, ch in ipairs(CAST_CHOICES) do if ch.id == v.place then line = ch.line end end
    if not line then
        line = "Your cast bar is off or has a place of its own. Nothing changes unless you pick one of these."
    end
    S.castNote:SetText(line)
    At(S.castNote, R2, RP_X, y)
end

local function UpdateScreen1()
    local S = F.s1
    -- the lists: the row, and the segment that is lit when it is ticked
    for i, card in ipairs(CARDS) do
        local b, info = S.rows[i], state.lists[card.key]
        local on = info.enabled and state.ticks[card.key] == true
        b:SetAlpha(info.enabled and 1 or 0.5)
        b.mark:SetShown(on)
        for _, t in ipairs(b.tick) do t:SetShown(on) end
        b.boxLine(on and C.accent or C.edge)
        b.bg:SetVertexColor(1, 1, 1, on and 0.07 or 0.04)
        local chip = info.chip
        local tone = info.tone
        if info.enabled then
            chip, tone = ("%d TO ADD"):format(info.fresh), on and "accent" or "dim"
        end
        b.chip:Set(chip, tone)
        b.chip:ClearAllPoints()
        b.chip:SetPoint("RIGHT", -10, 0)
        -- the texts keep clear of the chip, whatever its width
        local avail = math.max(40, RP_W - 88 - b.chip.width - 22)
        b.name:SetWidth(avail)
        b.line:SetWidth(avail)
        b.icon:SetShown(info.icon ~= nil)
        b.iconBg:SetShown(info.icon ~= nil)
        if info.icon then b.icon:SetTexture(info.icon) end
    end
    local as, canChoose = TrackedAs()
    S.asIcons:SetSelected(as ~= "bars")
    S.asBars:SetSelected(as == "bars")
    S.asIcons:Enable(canChoose)
    S.asBars:Enable(canChoose)

    -- Blizzard's Cooldown Manager
    local cdm = CdmInfo()
    S.cdmBg:SetVertexColor(unpack(cdm.bad and { 0.94, 0.38, 0.38, 0.10 } or { 1, 1, 1, 0.04 }))
    S.cdmLine(cdm.bad and { 0.94, 0.38, 0.38, 0.55 } or C.edge)
    S.cdmTitle:SetText(cdm.title)
    -- the buttons share the right column ("Turn it off" on top while it shows,
    -- "Cooldown settings" under it, or on top without it); the texts take the rest
    local showOff = cdm.off == true and not state.offFailed
    local textW = RP_W - 24 - CDM_BTN_W - 8
    S.cdmTitle:SetWidth(textW)
    S.cdmSub:SetWidth(textW)
    S.cdmSub:SetMaxLines(4)
    S.cdmSub:ClearAllPoints()
    S.cdmSub:SetPoint("TOPLEFT", 12, -28)
    S.cdmSub:SetText(cdm.sub)
    S.off:ClearAllPoints()
    S.off:SetPoint("TOPRIGHT", -12, -8)
    S.off:SetShown(showOff)
    S.settings:ClearAllPoints()
    S.settings:SetPoint("TOPRIGHT", -12, showOff and -40 or -8)

    -- (T-307) the style: a profile that has auras also offers "Keep my own look"; a new one never
    if state.fresh and state.look == "own" then state.look = NS.Looks.DEFAULT end
    if state.look ~= "own" and not ST.Get() then state.look = NS.Looks.DEFAULT end    -- (a saved style deleted meanwhile)
    local own = state.look == "own" and not state.fresh
    local name, line, hint
    if own then
        name, line = "YOUR OWN", "Your own fonts, textures and sizes stay as they are."
        hint = "Building adds what is ticked and keeps your look. Pick a style to replace it."
    else
        local st = ST.Get()
        local key = ST.Name()
        local look = NS.Looks.Get(key)
        name = (st and st.name or key):upper()
        line = look and NS.Styles.PRESETS[key] and look.desc or "A style you saved."
        hint = state.fresh and "Click a style to see it above. You can change it later, and undo it, in the options."
            or "Building applies the style to this spec's groups. You are asked first, and can undo it in the options."
    end
    S.lookCaption:SetText("STYLE: " .. name)
    S.lookName:SetText(line)
    S.lookHint:SetText(hint)

    -- the three steps: 1 Style (page 1), 2 What to show (page 2: two parts, two tabs), 3 What next (the other screen)
    local page = state.page == 2 and 2 or 1
    local part = state.part == 2 and 2 or 1
    S.P1:SetShown(page == 1)
    S.setupLabel:SetShown(page == 2)
    S.R1:SetShown(page == 2 and part == 1)
    S.R2:SetShown(page == 2 and part == 2)
    S.tab1:SetShown(page == 2)
    S.tab2:SetShown(page == 2)
    S.tab1:SetSelected(part == 1)
    S.tab2:SetSelected(part == 2)
    if page == 1 then
        if S.picker.own ~= not state.fresh then
            S.picker.own = not state.fresh
            S.picker:Invalidate()
        end
        S.picker:SetSelected(state.look)
        S.picker:Refresh()
        S.defaultRow:Set(state.setDefault and not own, not own,
            own and "Your own look isn't a style to keep for new groups" or "Groups you make later start from this style")
    end
    -- the bottom row: Back, (Build now), and the main button
    local label, action, enabled = BuildButton()
    local function Bottom(a, b)                   -- widths of Back / Build now (0 hides it); the main button takes the rest
        S.back:SetShown(a > 0)
        S.now:SetShown(b > 0)
        local x = RP_X
        if a > 0 then At(S.back, S, x, 548); S.back:SetWidth(a); x = x + a + 6 end
        if b > 0 then At(S.now, S, x, 548); S.now:SetWidth(b); x = x + b + 6 end
        At(S.build, S, x, 548)
        S.build:SetWidth(RP_X + RP_W - x)
    end
    S.back:Enable(not building)
    if page == 1 then
        Bottom(0, 0)
        S.build:SetLabel("Next: what to show")
        S.build.onClick = function() state.page = 2; W.Update() end
        S.build:Enable(not building)
        S.note:SetText("Step 1 of 3. Nothing is built until step 2.")
    elseif part == 1 then
        Bottom(84, 108)
        S.build:SetLabel("Next: resources")
        S.build.onClick = function() state.part = 2; W.Update() end
        S.build:Enable(not building)
        S.now:SetLabel((label == "Build everything" or label == "Build selected") and "Build now" or label)
        S.now.onClick = action
        S.now:Enable(enabled == true)
        S.note:SetText("\"Build now\" uses the ticks of both parts.")
    else
        Bottom(84, 0)
        S.build:SetLabel(label)
        S.build.onClick = action
        S.build:Enable(enabled == true)
        S.note:SetText("No reload needed. You can change all of this later.")
        UpdatePart2(S)
    end
    if AllUnreadable() and not state.msg then
        S.msg:SetText("Your spells can't be read right now. This screen updates by itself when they can.")
        S.msg:Show()
        -- the game's own events (data loaded, talents, spec) read the lists
        -- again; this look every 2 seconds covers the rest
        if not W.retryQueued then
            W.retryQueued = true
            C_Timer.After(2, function()
                W.retryQueued = false
                if F and F:IsShown() and state.step == 1 and not building then
                    state.stale = true
                    W.Update()
                end
            end)
        end
    else
        ShowMsg(S)
    end
end

local function UpdateScreen2()
    local S = F.s2
    local groups = AnyVisibleGroup()
    -- resource bars this guide just built count too (a spec can have only those)
    local shown = SomethingOnScreen()
    S.move:Enable(shown and not building)
    -- the words and colours are set for both cases every time: going back to
    -- screen 1 and building again always shows the right ones
    local lines
    if shown then
        S.eyebrow:SetText("YOU'RE ALL SET")
        S.eyebrow:SetTextColor(0.45, 0.88, 0.55, 1)
        S.caption:SetText("DONE")
        S.head:SetText(groups and "Your icons are on the screen." or "Your resource bars are on the screen.")
        lines = {
            "|cff4fc3f7/mab|r opens the options.",
            "Click an aura in the list to change it.",
            "Each spec has its own layout.",
        }
    else
        S.eyebrow:SetText("NOTHING BUILT YET")
        S.eyebrow:SetTextColor(unpack(C.dim))
        S.caption:SetText("NOTHING YET")
        S.head:SetText("Nothing to show for this spec yet.")
        lines = {
            "|cff4fc3f7/mab|r opens the options, where you can add auras yourself.",
            "Or try again later: your spells may not be loaded yet.",
        }
    end
    for _, t in ipairs(S.segs) do
        if shown then t:SetVertexColor(0.35, 0.80, 0.45, 1) else t:SetVertexColor(unpack(C.off)) end
    end
    for i, fs in ipairs(S.lines) do
        fs:SetShown(lines[i] ~= nil)
        if lines[i] then fs:SetText(lines[i]) end
    end
    -- what this guide added, with numbers
    local rows = {}
    local a = state.added
    local function Add(text, n) if (n or 0) > 0 then rows[#rows + 1] = { text, n } end end
    Add("Main cooldowns", a.essential)
    Add("Utility", a.utility)
    if TrackedAs() == "bars" then
        Add("Buffs", a.buffs)
        Add("Tracked bars", a.bars)
    else
        Add("Buffs and tracked auras", (a.buffs or 0) + (a.bars or 0))
    end
    Add("Resource bars", a.res)
    Add("Resource bars switched off", a.resOff)
    for i, r in ipairs(S.added) do
        local row = rows[i]
        r.name:SetShown(row ~= nil)
        r.num:SetShown(row ~= nil)
        if row then
            r.name:SetText(row[1])
            r.num:SetText(tostring(row[2]))
        end
    end
    if #rows == 0 then
        S.added[1].name:SetText("Nothing new this time.")
        S.added[1].name:SetTextColor(unpack(C.dim))
        S.added[1].name:Show()
    else
        S.added[1].name:SetTextColor(unpack(C.text))
    end
    ShowMsg(S)
end

-- the live preview (or the picture of the last screen, when one is set)
local function UpdatePreview()
    -- nothing built and nothing on screen: no sample icons that look like a result
    local empty = state.step == 2 and not SomethingOnScreen()
    F.previewLabel:SetShown(not empty)
    if empty then
        F.lay.frame:Hide()
        F.pic:Hide()
        return
    end
    local def = state.step == 2 and W.PICTURES.fight
    if type(def) == "table" and type(def.file) == "string" then
        F.lay.frame:Hide()
        local boxW, boxH = PREVIEW.w, PREVIEW.h
        local k = math.min(boxW / def.w, boxH / def.h)
        F.pic:SetSize(math.floor(def.w * k), math.floor(def.h * k))
        F.pic.tex:SetTexture(def.file)
        F.pic.tex:SetTexCoord(0, def.w / (def.texW or def.w), 0, def.h / (def.texH or def.h))
        F.pic:Show()
        return
    end
    F.pic:Hide()
    F.lay.frame:Show()
    local ok, err = pcall(F.lay.Set, F.lay, PreviewArgs())
    if not ok then NS.Error("welcome", err) end
end

-- the header: the spec played, and where the tab goes after the widest text
local function UpdateHeader()
    local spec = SpecLine()
    F.spec:SetText(spec)
    local w = math.max(TextW("NairodCDM", 17), TextW(spec, 9) + 4)
    local x = 58 + w + 36
    F.tab:ClearAllPoints()
    F.tab:SetPoint("TOPLEFT", F, "TOPLEFT", x, -17)
    F.tabLine:ClearAllPoints()
    F.tabLine:SetPoint("BOTTOMLEFT", F, "TOPLEFT", x - 8, -HEAD_H)
    F.tabLine:SetWidth(TextW("Setup", 13) + 16)
end

-- the window scale from the options (as the options window), smaller when the
-- window would not fit the screen (a small UI)
local function FitScale()
    local want = NS.acct and NS.acct.optScale or 1
    local h, w = F:GetHeight(), F:GetWidth()
    local room = UIParent:GetHeight() - 80      -- the window sits 70 below the top
    local s = math.min(want, room / math.max(1, h), (UIParent:GetWidth() - 40) / math.max(1, w))
    s = math.max(0.5, s)
    if math.abs(F:GetScale() - s) > 0.001 then F:SetScale(s) end
end

-- redraw the current screen
function W.Update()
    if not F then return end
    SyncFlags()
    EnsureLists()
    if not state.partial then state.fresh = not HasAuras() end
    F.s1:SetShown(state.step == 1)
    F.s2:SetShown(state.step == 2)
    F.skip:SetShown(state.step == 1)
    F.version:SetText(("v%s  /mab opens the options"):format(Version()))
    UpdateHeader()
    -- (T-307) the step bar: where we are; step 3 can be clicked once a build was made (or when it is open)
    local at = state.step == 2 and 3 or (state.page == 2 and 2 or 1)
    for i, b in ipairs(F.steps) do
        b:SetSelected(i == at)
        b:Enable(not building and (i < 3 or state.done or at == 3))
    end
    if state.step == 1 then UpdateScreen1() else UpdateScreen2() end
    FitScale()
    -- after the window has its final scale (the preview snaps to screen pixels)
    UpdatePreview()
end

function W.Go(i)
    if i < 1 or i > 2 then return end
    state.step = i
    if i == 1 then state.part = 1 end
    if i == 2 then state.done = true end            -- (T-307) step 3 was reached
    state.msg, state.stale, state.partial = i == 2 and state.keepMsg or nil, true, false
    state.keepMsg, state.resApplied = nil, false
    W.Update()
    PreviewNow()
end

-- (T-307) a click on the step bar: 1 Style, 2 What to show, 3 What next (only once reached)
function W.Step(n)
    if building or n < 1 or n > 3 then return end
    if n == 3 then
        if state.step ~= 2 and state.done then W.Go(2) end
        return
    end
    state.page = n
    if state.step == 2 then W.Go(1) else W.Update() end
end

-- the result is shown with sample timers while the last screen is open
function W.WantsPreview()
    return F ~= nil and F:IsShown() and state.step == 2
end

----------------------------------------------------------------------------
-- Closing
----------------------------------------------------------------------------

-- how it was last closed, in plain words, for /mab debug
local function Closed(how)
    if NS.guideState then NS.guideState.closed = how end
    NS.guideAuto = nil
end

local function Finished(how)
    NS.WelcomeDone()
    Closed(how)
end

-- closes the window for good (the flag is set by the caller)
local function Close()
    ClearHint()
    resume, hiding = nil, true
    if F then F:Hide() end
    hiding = false
    active = false
    Listen(false)
    PreviewNow()
    FreeBuilt(false)                             -- a partial build left unfinished: nothing stays anchored
end

-- Esc or the game? Esc comes with the key held down (the game menu's Esc
-- handler closes the special windows on the key press). The game closes them on
-- PLAYER_ENTERING_WORLD, PLAYER_CONTROL_LOST, PLAYER_DEAD, when the interface is
-- shown again and when the player opens a Blizzard window such as the game menu
-- or Edit Mode: then an automatic guide comes back (NS.GuideClosedByGame), but
-- not while such a window is open (NS.MaybeOpenWelcome waits for it to close).
-- When the key cannot be read, it counts as the player's (it does not come back).
local function GuideGone(how)
    resume = nil
    active = false
    Listen(false)
    PreviewNow()
    FreeBuilt(false)                             -- (a guide the game closes may come back: the groups are free all the same)
    local okKey, esc = pcall(IsKeyDown, "ESCAPE")
    if how == nil and (not okKey or esc) then
        Closed("Esc by the player")
    else
        local auto = NS.guideAuto
        Closed(how or "by the game (a loading screen, losing control, dying, or a Blizzard window opening)")
        if auto then
            NS.guideAuto = auto
            NS.GuideClosedByGame()
        end
    end
end

-- hidden from outside (Esc, special frames, Blizzard's settings window): not finished
local function Dropped()
    -- (hiding the whole interface, Alt+Z or a cutscene, runs OnHide too while
    -- the frame is still "shown": that is not a close)
    if hiding or F:IsShown() then return end
    GuideGone()
end

-- The guide could not be opened (an error inside W.Open): leave it as if it had
-- never been opened, so that the next try starts clean.
function W.OpenFailed()
    resume, active = nil, false
    Listen(false)
    if F and F:IsShown() then
        hiding = true
        F:Hide()
        hiding = false
    end
end

function W.Finish()
    Finished("Finish or X by the player")
    Close()
end

function W.Skip()
    Finished("Skip by the player")
    Close()
    NS.Print("welcome guide skipped. You can bring it back from the General page in /mab.")
end

function W.OpenOptions()
    Finished("Open options by the player")
    Close()
    if NS.Options then
        local gid = state.firstGid
        if gid and NS.HasGroup and NS.HasGroup(gid, NS.SpecKey()) and NS.Options.EditGroup then
            NS.Options.EditGroup(gid)
        else
            NS.Options.Open()
        end
    end
end

-- close without finishing (the options window opened)
function W.Hide()
    HidePrompt()                                 -- the options opened: never two windows
    if not active then return end
    resume = nil
    Closed("hidden because the options window opened")
    Close()
end

function W.IsShown() return F ~= nil and F:IsShown() end

----------------------------------------------------------------------------
-- The window
----------------------------------------------------------------------------

local function BuildWindow()
    F = CreateFrame("Frame", "MyAuraBarsWelcome", UIParent)
    F:SetSize(WIN_W, WIN_H)
    F:SetFrameStrata("DIALOG")
    F:SetToplevel(true)
    F:SetClampedToScreen(true)
    F:SetMovable(true)
    F:EnableMouse(true)
    F:Hide()
    tinsert(UISpecialFrames, "MyAuraBarsWelcome")
    for i = 1, 8 do
        local sh = F:CreateTexture(nil, "BACKGROUND", nil, -8)
        sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.007)
        sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
        sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
    end
    UI.Tex(F, "BACKGROUND", C.bg):SetAllPoints()
    -- the right pane a shade darker; the preview on a soft gradient
    local right = UI.Tex(F, "BACKGROUND", C.side, 1)
    right:SetPoint("TOPLEFT", F, "TOPLEFT", LEFT_W, -HEAD_H)
    right:SetPoint("BOTTOMRIGHT", F, "BOTTOMRIGHT", 0, 0)
    local grad = F:CreateTexture(nil, "BACKGROUND", nil, 1)
    grad:SetTexture("Interface\\Buttons\\WHITE8X8")
    grad:SetPoint("TOPLEFT", F, "TOPLEFT", 0, -HEAD_H)
    grad:SetSize(LEFT_W, PREVIEW.h + 44)
    grad:SetGradient("VERTICAL", CreateColor(0.03, 0.035, 0.045, 0.9), CreateColor(0.10, 0.12, 0.16, 0.9))
    UI.Outline(F, { 1, 1, 1, 0.09 })
    local topLine = F:CreateTexture(nil, "OVERLAY")
    topLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    topLine:SetPoint("TOPLEFT", 1, -1)
    topLine:SetPoint("TOPRIGHT", -1, -1)
    topLine:SetHeight(2)
    topLine:SetGradient("HORIZONTAL", CreateColor(0.31, 0.76, 0.97, 1), CreateColor(0.31, 0.76, 0.97, 0.05))

    F.measure = F:CreateFontString(nil, "OVERLAY")
    UI.SetFont(F.measure, 12)
    F.measure:SetWordWrap(false)
    F.measure:SetAlpha(0)

    -- the header: the mark, the name, the spec; drag the window by it
    local head = CreateFrame("Frame", nil, F)
    head:SetPoint("TOPLEFT")
    head:SetPoint("TOPRIGHT")
    head:SetHeight(HEAD_H)
    head:EnableMouse(true)
    head:RegisterForDrag("LeftButton")
    head:SetScript("OnDragStart", function() F:StartMoving() end)
    head:SetScript("OnDragStop", function() F:StopMovingOrSizing() end)
    local line = UI.Tex(head, "ARTWORK", C.line)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)
    local mark = CreateFrame("Frame", nil, head)
    mark:SetSize(30, 30)
    mark:SetPoint("TOPLEFT", 16, -11)
    UI.Tex(mark, "BACKGROUND", C.accentSoft):SetAllPoints()
    UI.Outline(mark, C.accent)
    local n = UI.Text(mark, "N", 18, C.accent, "CENTER")
    n:SetPoint("CENTER", 0, 0)
    local name = UI.Text(head, "Nairod|cff4fc3f7CDM|r", 17, C.text)
    name:SetPoint("TOPLEFT", 58, -9)
    F.spec = UI.Text(head, "", 9, C.dim)
    F.spec:SetPoint("TOPLEFT", 58, -30)
    F.tab = UI.Text(head, "Setup", 13, C.text)
    F.tabLine = UI.Tex(head, "OVERLAY", C.accent)
    F.tabLine:SetHeight(2)
    -- (T-307) the step bar replaces the one "Setup" tab: 1 Style, 2 What to show, 3 What next
    F.tab:Hide()
    F.tabLine:Hide()
    F.steps = {}
    for i, label in ipairs({ "1  Style", "2  What to show", "3  What next" }) do
        local b = UI.Choice(head, label, 140, 28, function() W.Step(i) end)
        b:SetPoint("TOPLEFT", head, "TOPLEFT", 236 + (i - 1) * 146, -12)
        F.steps[i] = b
    end
    F.optionsButton = UI.Button(head, "Options", 70, 26, function() W.OpenOptions() end)
    F.optionsButton:SetPoint("TOPRIGHT", -52, -13)
    F.close = UI.Button(head, "x", 26, 26, function() W.Finish() end)
    F.close:SetPoint("TOPRIGHT", -14, -13)

    -- the live preview, shared by both screens, and the picture that may replace it
    F.lay = NS.Preview.NewLayout(F)
    F.lay.frame:SetPoint("TOPLEFT", F, "TOPLEFT", PREVIEW.x, -PREVIEW.y)
    F.lay.frame:SetSize(PREVIEW.w, PREVIEW.h)
    F.previewLabel = UI.Text(F, "LIVE PREVIEW, WITH YOUR OWN SPELLS", 10, C.dim)
    F.previewLabel:SetPoint("TOPLEFT", F, "TOPLEFT", LP_X, -(HEAD_H + 12))
    F.pic = CreateFrame("Frame", nil, F)
    F.pic:SetPoint("TOP", F, "TOPLEFT", LEFT_W / 2, -PREVIEW.y)
    F.pic.tex = F.pic:CreateTexture(nil, "ARTWORK")
    F.pic.tex:SetAllPoints()
    F.pic:Hide()

    F.s1 = BuildScreen1()
    F.s2 = BuildScreen2()

    -- the bottom line of the left pane
    F.version = UI.Text(F, "", 11, C.dim)
    F.version:SetPoint("TOPLEFT", F, "TOPLEFT", LP_X, -FOOT_Y)
    F.skip = UI.Button(F, "Skip setup", 96, 24, function() W.Skip() end)
    F.skip:SetPoint("TOPRIGHT", F, "TOPLEFT", LEFT_W - 24, -(FOOT_Y - 6))

    -- any hide we didn't do ourselves is a "not finished" close
    F:SetScript("OnHide", function() Dropped() PreviewNow() end)
    F:SetScript("OnShow", function()
        state.stale = true                       -- read the lists again when it shows
        PreviewNow()
        W.Update()
    end)
end

local function Place0()
    F:SetScale(NS.acct and NS.acct.optScale or 1)
    -- near the top: the default layout sits at the centre bottom of the screen
    F:ClearAllPoints()
    F:SetPoint("TOP", UIParent, "TOP", 0, -70)
end

-- Open the guide (at a screen: a number or an id). The options close first.
function W.Open(which)
    HidePrompt()
    NS.welcomeRequested = nil                    -- a request is met once it is open
    NS.guideWanted = nil                         -- (before the options close: no second opening)
    NS.guideAuto = nil                           -- (NS.MaybeOpenWelcome sets it after)
    if not F then BuildWindow() end
    if NS.Options and NS.Options.IsShown and NS.Options.IsShown() and NS.Options.Close then NS.Options.Close() end
    -- (T-307) the steps: 1 Style, 2 What to show, 3 What next. "welcome" / "choose" / "look" open step 1,
    -- "place" / "done" step 3, "resources" / "cast" step 2 at its second part; a number is the step
    local i = 1
    if type(which) == "number" then i = math.max(1, math.min(3, math.floor(which)))
    elseif which == "place" or which == "done" then i = 3
    elseif which == "resources" or which == "cast" then i = 2 end
    state.step = i >= 3 and 2 or 1
    state.page = i == 2 and 2 or 1
    state.done = i >= 3
    state.setDefault = false
    state.part = (which == "resources" or which == "cast") and 2 or 1
    state.cast = {}                              -- nothing clicked yet: a profile's cast bar shows as saved
    state.res, state.resApplied, state.resScroll, state.keepMsg = {}, false, 0, nil   -- (and its resources)
    state.domShow = nil
    state.msg, state.offFailed, state.cdmFailed, state.stale, state.partial = nil, false, false, true, false
    state.added = {}
    -- a profile that has auras starts on "Keep my own look"; a new one on the default look
    if HasAuras() then
        state.look = "own"
    elseif state.look == "own" then
        state.look = NS.Looks.DEFAULT
    end
    Place0()
    ClearHint()
    resume = nil
    active = true
    Listen(true)
    if F:IsShown() then W.Update() else F:Show() end
    F:Raise()
    -- "tried" only now that it is really shown (an error above leaves it for
    -- another try); however it was opened, it does not come a second time by itself
    NS.welcomeAutoTried = true
end

-- is the guide open, or hidden for a while and coming back? (NS.MaybeOpenWelcome
-- does not open it a second time)
-- A guide that is "active" with nothing hidden by us (no resume) and no window on
-- screen is gone: the game may have hidden it without an OnHide reaching us (the
-- interface hidden or just shown again). It is cleaned up here, the same way as
-- a hide from outside, and reported as not active.
function W.IsActive()
    if active and not resume and not hiding and F and not F:IsShown() then
        GuideGone("by the game (the window was found gone)")
    end
    return active == true
end

-- Blizzard's settings window has closed. Its close then opens the game menu,
-- and that closes every special frame (ours too) in the same call: so we wait
-- a frame and decide then, not inside its OnHide.
function W.AfterSettings()
    C_Timer.After(0, function()
        if resume ~= "settings" then return end
        if not active then resume = nil return end
        if SettingsPanel and SettingsPanel:IsShown() then return end   -- opened again
        resume = nil
        if InCombatLockdown() then resume = "combat" return end
        if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then
            active = false
            Listen(false)
            return
        end
        if not F:IsShown() then F:Show() end
    end)
end

-- Wait for Blizzard's settings window (it is open now) to close: the hook that
-- brings the guide back (W.AfterSettings) is put on it once, whichever path
-- starts the wait.
local function WaitForSettings()
    resume = "settings"
    if not W.settingsHooked and SettingsPanel then
        W.settingsHooked = true
        SettingsPanel:HookScript("OnHide", function() W.AfterSettings() end)
    end
end

-- Unlock mode has ended (U.Exit calls this, however it ended: Lock & save,
-- Exit, Escape, /mab lock, right-click, combat, a profile change, a cog menu
-- entry). Back on the same screen, unless we are in combat (it comes back with
-- PLAYER_REGEN_ENABLED) or the options took over (they close the guide as
-- not finished). It waits one frame, as after Blizzard's settings: a cog
-- menu's "Group options" exits first and opens the options right after.
function W.AfterUnlock(wasActive)
    if resume ~= "unlock" or not wasActive then return end
    ClearHint()
    if not active then resume = nil return end
    if InCombatLockdown() then resume = "combat" return end
    resume = "unlocked"
    C_Timer.After(0, function()
        if resume ~= "unlocked" then return end
        resume = nil
        if not active then return end
        if InCombatLockdown() then resume = "combat" return end
        if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then
            active = false
            Listen(false)
            return
        end
        if SettingsPanel and SettingsPanel:IsShown() then
            WaitForSettings()                    -- comes back when it closes (W.AfterSettings)
            return
        end
        state.stale = true
        if not F:IsShown() then F:Show() end
    end)
end
if NS.Unlock and NS.Unlock.OnExit then NS.Unlock.OnExit(function(was) W.AfterUnlock(was) end) end

-- Blizzard's Advanced Cooldown Settings window has closed (the callback we
-- gave to Mirror.OpenCooldownSettings, or our own watcher below). Back on
-- screen 1 with the lists read again, one frame later as after Blizzard's
-- settings (its close may also close special frames in the same call), unless
-- we are in combat (it comes back with PLAYER_REGEN_ENABLED) or the options
-- took over (they close the guide as not finished). Hiding the whole
-- interface (Alt+Z) runs the window's OnHide too while it still counts as
-- shown: that is not a close, the watcher waits for the real one.
function W.AfterCooldownSettings()
    if resume ~= "cdm" then return end
    if CooldownWindowShown() then return end
    resume = "cdmback"
    C_Timer.After(0, function()
        if resume ~= "cdmback" then return end
        resume = nil
        if not active then return end
        if InCombatLockdown() then resume = "combat" return end
        if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then
            active = false
            Listen(false)
            return
        end
        if SettingsPanel and SettingsPanel:IsShown() then
            WaitForSettings()
            return
        end
        if CooldownWindowShown() then            -- opened again meanwhile
            resume = "cdm"
            W.WatchCooldownWindow()
            return
        end
        state.step, state.stale = 1, true
        if not F:IsShown() then F:Show() end
    end)
end

-- While we wait for that window: look every half second whether it is gone, in
-- case its close callback never comes. Stops by itself when we stop waiting.
local watching = false
function W.WatchCooldownWindow()
    if watching then return end
    watching = true
    local function Tick()
        if resume ~= "cdm" then watching = false return end
        local cv = _G.CooldownViewerSettings
        if cv and cv.IsShown and not cv:IsShown() then
            watching = false
            W.AfterCooldownSettings()
            return
        end
        C_Timer.After(0.5, Tick)
    end
    C_Timer.After(0.5, Tick)
end

local reloadToken = 0
local function QueueReload()
    reloadToken = reloadToken + 1
    local mine = reloadToken
    state.stale = true
    C_Timer.After(0.3, function()
        if mine == reloadToken and F and F:IsShown() and not building then W.Update() end
    end)
end

ev:SetScript("OnEvent", function(_, event, arg1)
    if not active then return end
    if event == "PLAYER_REGEN_DISABLED" then
        if F and F:IsShown() then
            resume, hiding = "combat", true
            F:Hide()
            hiding = false
            PreviewNow()
        elseif resume == "settings" or resume == "unlocked" or resume == "cdm" or resume == "cdmback" then
            resume = "combat"
        end
        -- (resume == "unlock": unlock mode only pauses on this event: it stays active,
        -- tells nobody, and brings its movers back at PLAYER_REGEN_ENABLED)
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- unlock mode is gone but never told us (it can't happen, but never wait forever)
        if resume == "unlock" and not (NS.Unlock and NS.Unlock.active) then
            ClearHint()
            resume = "combat"
        end
        if resume == "combat" then
            resume = nil
            if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then
                active = false
                Listen(false)
            elseif SettingsPanel and SettingsPanel:IsShown() then
                WaitForSettings()
            elseif CooldownWindowShown() then
                resume = "cdm"                   -- Blizzard's window is still open: wait for it
                W.WatchCooldownWindow()
            else
                F:Show()
            end
        end
    elseif event == "CVAR_UPDATE" then
        if arg1 == "cooldownViewerEnabled" and F and F:IsShown() then W.Update() end
    else
        QueueReload()
    end
end)

----------------------------------------------------------------------------
-- "Set up this spec?": a small prompt after a real change to a spec with no
-- groups. It lives here (its own event frame) and not in Core.lua: the guide
-- already owns the questions "is it busy", "is a window in the way" and "what
-- is there to build", and Core's spec-change code stays as it is.
--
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
-- It takes no keyboard focus and has no catcher; it hides when combat starts
-- (and comes back after it if the spec and the rest still hold).
--
-- The same prompt is also what comes BY ITSELF for a new or empty profile (T-163,
-- promptKind "profile", W.OfferGuide called by NS.MaybeOpenWelcome in Core.lua once
-- nothing is in the way): body "This profile is new and has no bars yet.", the same
-- three buttons. "Set it up" opens the guide at its first screen, "Not now" hides it for
-- this session only (nothing is saved: it comes again at the next login or /reload and with
-- the next new profile), "Don't ask again" is the guide's Skip (NS.WelcomeDone, this
-- profile for good). Something else hiding it unanswered (options, a game window, unlock
-- mode, a fight, a loading screen) re-arms the watch in Core.lua, which offers it again.
----------------------------------------------------------------------------

local PROMPT_POLL, PROMPT_TRIES, PROMPT_NOTHING = 0.5, 40, 3
local prompt, promptSpec                         -- the frame, the spec it asks about
local promptKind = "spec"                        -- "spec" (a spec change) or "profile" (T-163: a new / empty profile)
local profileOffer = false                       -- the new-profile offer is showing and not answered
local function SetOffer(v)                       -- (the core reads NS.guideState.offerShown)
    profileOffer = v
    if NS.guideState then NS.guideState.offerShown = v == true end
end
local lastSpec                                   -- the spec we saw last (nil: not known yet)
local pending, pollToken, tries, nothing = nil, 0, 0, 0

local function WindowInTheWay()
    if W.IsActive() or resume or (F and F:IsShown()) then return true end
    if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then return true end
    if NS.Unlock and NS.Unlock.active then return true end
    if SettingsPanel and SettingsPanel:IsShown() then return true end
    if CooldownWindowShown() then return true end
    return false
end

-- this spec's entry, only if it already exists (never made by looking)
local function SpecEntry(key)
    local specs = NS.db and NS.db.specs
    local spec = type(specs) == "table" and specs[key] or nil
    if type(spec) == "table" and type(spec.groupOrder) == "table" then return spec end
    return nil
end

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
    if key ~= pending then return "drop" end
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

local function BuildPrompt()
    local P = CreateFrame("Frame", "MyAuraBarsSetupPrompt", UIParent)
    P:SetFrameStrata("DIALOG")
    P:SetToplevel(true)
    P:SetClampedToScreen(true)
    P:EnableMouse(true)                          -- only over itself: no catcher, no keyboard
    P:Hide()
    for i = 1, 6 do
        local sh = P:CreateTexture(nil, "BACKGROUND", nil, -8)
        sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.009)
        sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
        sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
    end
    UI.Tex(P, "BACKGROUND", C.bg):SetAllPoints()
    UI.Outline(P, { 1, 1, 1, 0.09 })
    local top = UI.Tex(P, "OVERLAY", C.accent)
    top:SetPoint("TOPLEFT", 1, -1)
    top:SetPoint("TOPRIGHT", -1, -1)
    top:SetHeight(2)
    P.measure = P:CreateFontString(nil, "OVERLAY")
    UI.SetFont(P.measure, 12)
    P.measure:SetWordWrap(false)
    P.measure:SetAlpha(0)
    P.title = UI.Text(P, "Set up this spec?", 14, C.text)
    P.body = UI.Text(P, "This spec has no bars yet.", 12, C.dim)
    P.body:SetWordWrap(true)
    P.body:SetJustifyV("TOP")

    local function Answer(fn)
        return function()
            local key = promptSpec
            pending = nil
            SetOffer(false)                      -- (answered: nothing to bring back)
            P:Hide()
            fn(key)
        end
    end
    -- (T-163: the same buttons answer the new-profile offer, promptKind "profile")
    P.yes = UI.Button(P, "Set it up", 90, 26, function()
        if InCombatLockdown() then
            -- the click came in a fight: the offer waits for its end like any other hiding
            if profileOffer then HidePrompt() end
            return
        end
        Answer(function()
            local ok, err = pcall(W.Open, "choose")
            if not ok then NS.Error("welcome", err) end
        end)()
    end, "accent")
    -- "Not now": for this session only. Nothing is saved: the offer comes again at the next
    -- login or /reload (a new Lua session) and with the next new profile (NS.GuideMayBeDue).
    P.later = UI.Button(P, "Not now", 90, 26, Answer(function() end))
    P.never = UI.Button(P, "Don't ask again", 90, 26, Answer(function(key)
        if promptKind == "profile" then
            NS.WelcomeDone()                      -- like the guide's Skip: this profile, for good
            return
        end
        local spec = key and SpecEntry(key)       -- kept in the spec's own entry
        if spec then spec.noSetup = true end
    end))

    -- stays only while it still holds: the same spec, no group, no window in the way
    local acc = 0
    P:SetScript("OnUpdate", function(self, dt)
        acc = acc + dt
        if acc < 0.5 then return end
        acc = 0
        if promptKind == "profile" then
            -- the new-profile offer: gone when the profile is no longer due (auras, closed);
            -- hidden and brought back by the watch when a window or a fight comes in the way
            if not NS.WelcomeDue() then
                SetOffer(false)
                self:Hide()
            elseif WindowInTheWay() or InCombatLockdown() then
                HidePrompt()
            end
            return
        end
        local spec = SpecEntry(NS.SpecKey())
        if NS.SpecKey() ~= promptSpec or not spec or #spec.groupOrder > 0 or WindowInTheWay() then
            pending = nil
            self:Hide()
        end
    end)
    return P
end

local function ShowPrompt(key, kind)
    prompt = prompt or BuildPrompt()
    local P = prompt
    promptSpec = key
    promptKind = kind or "spec"
    P:SetScale(NS.acct and NS.acct.optScale or 1)
    local function W12(text)
        P.measure:SetText(text)
        return math.ceil(P.measure:GetStringWidth()) + 28
    end
    local w1, w2, w3 = math.max(80, W12("Set it up")), math.max(80, W12("Not now")), math.max(80, W12("Don't ask again"))
    P.yes:SetWidth(w1); P.later:SetWidth(w2); P.never:SetWidth(w3)
    local width = math.max(320, w1 + w2 + w3 + 16 + 32)
    P:SetWidth(width)
    P.title:ClearAllPoints()
    P.title:SetPoint("TOPLEFT", 16, -16)
    P.title:SetPoint("RIGHT", P, "RIGHT", -16, 0)
    P.body:ClearAllPoints()
    P.body:SetPoint("TOPLEFT", 16, -42)
    P.body:SetWidth(width - 32)
    P.body:SetText(promptKind == "profile" and "This profile is new and has no bars yet." or "This spec has no bars yet.")
    local bodyH = math.ceil(P.body:GetStringHeight()) + 2
    P.yes:ClearAllPoints()
    P.yes:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", 16, 16)
    P.later:ClearAllPoints()
    P.later:SetPoint("LEFT", P.yes, "RIGHT", 8, 0)
    P.never:ClearAllPoints()
    P.never:SetPoint("LEFT", P.later, "RIGHT", 8, 0)
    P:SetHeight(42 + bodyH + 14 + 26 + 16)
    -- near the top of the screen, like the guide: not in the middle
    P:ClearAllPoints()
    P:SetPoint("TOP", UIParent, "TOP", 0, -110)
    P:Show()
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
    local ok, err = pcall(function()
        local r = RunBuild(nil, name)
        if r == "failed" then error(tostring(state.msg or "the lists could not be built")) end
        if r == "nothing" then error("nothing to build") end
        local okA, whyA = S.Apply(name, key)
        if not okA then error("the style could not be applied (" .. tostring(whyA) .. ")") end
        rec.styled = true
        local okF, fit = pcall(NS.Layouts.Fit, key, true)
        if okF then rec.fit = fit else NS.Error("welcome", fit) end
        if not ApplyResources(false, ST.LookId()) then error(tostring(state.msg or "the resource bars failed")) end
        rec.res = state.lastRes
        if not ApplyCast(false) then error(tostring(state.msg or "the cast bar failed")) end
        rec.cast = state.lastCast
        FreeBuilt(true)
    end)
    state.quiet = false
    building = false
    if not ok then
        NS.Error("welcome", err)
        FreeBuilt(false)
        QuietUndo(rec)
        return nil
    end
    return rec
end

local toast                                      -- the message after a quiet build

local function HideToast()
    if toast and toast:IsShown() then toast:Hide() end
end

local function ShowToast(rec)
    if not toast then
        local T = CreateFrame("Frame", "MyAuraBarsSetupToast", UIParent)
        T:SetFrameStrata("DIALOG")
        T:SetToplevel(true)
        T:SetClampedToScreen(true)
        T:EnableMouse(true)
        T:Hide()
        for i = 1, 6 do
            local sh = T:CreateTexture(nil, "BACKGROUND", nil, -8)
            sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.009)
            sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
            sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
        end
        UI.Tex(T, "BACKGROUND", C.bg):SetAllPoints()
        UI.Outline(T, { 1, 1, 1, 0.09 })
        local top = UI.Tex(T, "OVERLAY", C.accent)
        top:SetPoint("TOPLEFT", 1, -1)
        top:SetPoint("TOPRIGHT", -1, -1)
        top:SetHeight(2)
        T.title = UI.Text(T, "Spec set up", 14, C.text)
        T.title:SetPoint("TOPLEFT", 16, -16)
        T.body = UI.Text(T, "", 12, C.dim)
        T.body:SetWordWrap(true)
        T.body:SetJustifyV("TOP")
        T.body:SetPoint("TOPLEFT", 16, -42)
        T.undo = UI.Button(T, "Undo", 80, 26, function()
            if InCombatLockdown() then return end
            local r = T.rec
            T:Hide()
            if r and QuietUndo(r) then NS.Print("the new spec's setup was undone.") end
        end, "accent")
        T.change = UI.Button(T, "Change...", 90, 26, function()
            if InCombatLockdown() then return end
            T:Hide()
            local ok, err = pcall(W.Open, 2)
            if not ok then NS.Error("welcome", err) end
        end)
        T.ok = UI.Button(T, "OK", 70, 26, function() T:Hide() end)
        T.undo:SetPoint("BOTTOMLEFT", T, "BOTTOMLEFT", 16, 16)
        T.change:SetPoint("LEFT", T.undo, "RIGHT", 8, 0)
        T.ok:SetPoint("LEFT", T.change, "RIGHT", 8, 0)
        -- it closes by itself after about 20 seconds, and when a fight starts
        T:SetScript("OnUpdate", function(self, dt)
            self.left = (self.left or 0) - dt
            if self.left <= 0 or InCombatLockdown() then self:Hide() end
        end)
        toast = T
    end
    local T = toast
    T.rec, T.left = rec, 20
    T:SetScale(NS.acct and NS.acct.optScale or 1)
    local okN, spec = pcall(NS.SpecName, rec.tag)
    local style = NS.Styles.PRESETS[rec.name] and (rec.name:sub(1, 1):upper() .. rec.name:sub(2)) or rec.name
    T:SetWidth(380)
    T.body:SetWidth(348)
    T.body:SetText(("Set up %s with %s."):format(okN and tostring(spec) or "this spec", style))
    local bodyH = math.ceil(T.body:GetStringHeight()) + 2
    T:SetHeight(42 + bodyH + 14 + 26 + 16)
    T:ClearAllPoints()
    T:SetPoint("TOP", UIParent, "TOP", 0, -110)
    T:Show()
end

-- may this spec change be set up quietly? (the checks that need only saved data; PromptCheck has done the rest)
local function QuietWanted()
    local S = NS.Styles
    return S and S.HasDefault() and NS.acct and NS.acct.styleAutoBuild ~= false and HasAuras()
end

local function PromptStep(token)
    if token ~= pollToken or not pending then return end
    local r = PromptCheck()
    if r == "show" then
        local key = pending
        if QuietWanted() and not InCombatLockdown() and not building then
            pending = nil
            local rec = QuietBuild(key)
            if rec then ShowToast(rec) return end
            -- (the build failed and was taken back: the prompt asks as it always did)
        end
        ShowPrompt(key)
    elseif r == "wait" then
        tries = tries + 1
        if tries > PROMPT_TRIES then pending = nil return end
        C_Timer.After(PROMPT_POLL, function() PromptStep(token) end)
    elseif r == "drop" then
        pending = nil
    end
    -- "combat": nothing more until PLAYER_REGEN_ENABLED
end

local function PromptStart()
    pollToken = pollToken + 1
    tries, nothing = 0, 0
    local token = pollToken
    C_Timer.After(PROMPT_POLL, function() PromptStep(token) end)
end

HidePrompt = function()
    pending = nil
    pollToken = pollToken + 1
    if prompt and prompt:IsShown() then prompt:Hide() end
    -- the new-profile offer hidden by something else (options, a game window, combat, a
    -- loading screen): it was not answered, so the guide's watch offers it again when nothing
    -- is in the way (NS.MaybeOpenWelcome asks the same questions)
    if profileOffer then
        SetOffer(false)
        NS.welcomeAutoTried = nil
        if NS.GuideWatch then NS.GuideWatch() end
    end
end

-- T-163: what comes by itself for a new or empty profile (NS.MaybeOpenWelcome, once
-- everything is clear: combat, world, options, unlock mode, game windows): not the guide but
-- the small "Set up this spec?" prompt, whose "Set it up" opens the guide at its first screen.
-- Returns true when the prompt is shown. /mab welcome and the General page still open the
-- guide itself (NS.welcomeRequested).
function W.OfferGuide()
    if profileOffer and prompt and prompt:IsShown() then return true end
    HidePrompt()                                 -- a spec-change prompt gives way: never two
    ShowPrompt(nil, "profile")
    SetOffer(prompt ~= nil and prompt:IsShown())
    if profileOffer then NS.welcomeAutoTried = true end   -- shown: the watch stops (HidePrompt re-arms)
    return profileOffer
end
function W.OfferShown() return profileOffer == true end

local pev = CreateFrame("Frame")
pev:RegisterEvent("PLAYER_ENTERING_WORLD")
pev:RegisterEvent("PLAYER_REGEN_DISABLED")
pev:RegisterEvent("PLAYER_REGEN_ENABLED")
pev:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
pev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- login, /reload, a loading screen: never ask for these
        HidePrompt()
        HideToast()
        lastSpec = NS.SpecReady() and NS.SpecKey() or nil
    elseif event == "PLAYER_REGEN_DISABLED" then
        HideToast()
        if profileOffer then
            HidePrompt()                         -- the new-profile offer: the watch brings it back after the fight
        elseif prompt and prompt:IsShown() then
            pending = promptSpec                 -- asks again after combat if it still holds
            prompt:Hide()
        end
        pollToken = pollToken + 1                -- no polling during combat
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pending then PromptStart() end
    else
        if not NS.SpecReady() then return end
        local key = NS.SpecKey()
        if lastSpec == nil then lastSpec = key return end       -- the first we hear of it
        if key == lastSpec then return end                      -- talents, not a new spec
        lastSpec = key
        HidePrompt()
        pending = key
        PromptStart()
    end
end)
