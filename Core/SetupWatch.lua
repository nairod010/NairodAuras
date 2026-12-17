-- SetupWatch (core, T-507): the half of the setup that has to run without the setup part.
-- Owner: Responsive Rita (Core). Load: core, after Core/Scale.lua.
-- Must not: call NS.Welcome (it asks through NS.Fire), prompt or quiet-build in combat, make the spec entry it looks at.
-- The tables the guide's build and its window share (NS.Setup = G: G.CARDS, G.state, Red, SetBuilding,
-- CooldownWindowShown, HasAuras), and the "Set up this spec?" watch (T-75, T-163) with its event frame.
-- The build steps themselves (the lists, the resource rows, the cast bar, the quiet build of a new spec, T-308) are Core/Setup.lua, in the
-- setup part (the .toc's #@module Setup: NairodCDM_Setup, LoadOnDemand), loaded out of combat only by
-- NS.EnsureSetup (Core.lua) before the first one runs. UI/Welcome.lua (the window and the steps; the prompt and the
-- toast frames are UI/SetupPrompt.lua) keeps using the same tables: NS.Setup.state, the same functions under the same names.
--
-- (T-341) Split from UI/Welcome.lua. The core never calls NS.Welcome from here: the prompt and
-- the toast are asked for by events UI/SetupPrompt.lua (core, T-646) listens to; no part is loaded for them:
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
-- has auras, the spec is set up with that style without asking (QuietBuild, in the setup part:
-- loaded first, out of combat, which the watch already is when it gets there), and a small
-- message says so with Undo / Change... / OK.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Scale.lua") end    -- (T-505) per-file load mark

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
    -- (T-538) spec lists kept packed (Core/Core.lua's store): only reached when no live list answered (the spec
    -- played is live, so the common path never unpacks). A list is read back once through NS.PeekSpec (it then
    -- stays live until the logout sweep); one that can't be read counts by its saved bar count.
    local ps = type(db) == "table" and rawget(db, "packedSpecs")
    if type(ps) == "table" then
        local keys = {}
        for k, slot in pairs(ps) do
            if type(slot) == "table" and rawget(slot, "staged") ~= true then keys[#keys + 1] = k end
        end
        for _, k in ipairs(keys) do
            local spec = NS.PeekSpec(k)
            local bars = type(spec) == "table" and rawget(spec, "bars")
            if type(bars) == "table" then
                for _, b in ipairs(bars) do
                    local gid = type(b) == "table" and rawget(b, "group")
                    if not (gid and NS.Layouts.IsExtraGroup(gid)) then return true end
                end
            end
            local slot = rawget(ps, k)
            local n = type(slot) == "table" and rawget(slot, "n")
            if type(slot) == "table" and (type(n) ~= "number" or n > 0) then return true end   -- unreadable: it had bars
        end
    end
    return false
end
G.HasAuras = HasAuras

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

-- (T-646) the prompt and the toast are core frames (UI/SetupPrompt.lua): asked by an event, no part is
-- loaded first. Out of combat only, as before (EnsureOptions used to refuse in a fight).
local function ShowPrompt(key)
    if not InCombatLockdown() then NS.Fire("setupPrompt", key) end
end
local function ShowToast(rec)
    if not InCombatLockdown() then NS.Fire("setupToast", rec) end
end

-- (T-507) the quiet build is in the setup part: loaded here first (PromptCheck said "show", so out of
-- combat). nil when the part can't be loaded: the prompt asks as it does after a failed build.
local function QuietBuild(key)
    if not NS.EnsureSetup() then return nil end
    local QB = G.QuietBuild
    if type(QB) ~= "function" then return nil end
    return QB(key)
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
