-- Settings (T-357, plan T-354): the one place where saved settings are written for the options
-- part (arch.ownership: only the core writes NairodCDMDB).
-- Owner: Responsive Rita (Core). Load: core, after Core/Pack.lua.
-- Must not: save a secret value (refused), copy a table on write, run the refresh in combat (it waits for PLAYER_REGEN_ENABLED).
-- The part keeps reading the live tables (NS.StyleOf, NS.Group, NS.BarList(tag)[i], NS.db.resources..., NS.acct) and writes through:
--
--   NS.Set(t, key, value, hint)         t[key] = value, in place          -> true | false, why
--   NS.SetEach(list, key, value, hint)  the same value on every table of list -> true, n | false, why
--   NS.Edit(t, fn, hint)                fn(t) under pcall: list add / remove / move, several keys,
--                                       sub-tables made or emptied            -> true | false, why
--   NS.FlushSettings()                  the pending refresh now (for code that reads frames right
--                                       after a write)                        -> true | false, why
--
-- why: "not ready" (no profile loaded yet), "bad table", "bad key", "bad function", "secret",
-- "failed" (Edit's fn raised; what it wrote so far stays and is refreshed), "in combat" / "busy"
-- (Flush only: in combat, or called from inside a refresh step; the refresh stays pending).
--
-- Rules:
-- * In place, never copy-on-write: Styles.Undo (UI/Styles.lua) only puts a table back while it is
--   still the very table its Apply set (identity checks), so the level a caller writes at is kept
--   exactly: Set(cast, "pos", {auto = true}) replaces pos, Set(style, "width", 200) changes style.
-- * No undo stack here: Styles' snapshot, Unlock's K.Capture/K.Commit and the welcome Undo stay
--   where they are; a restore is an ordinary Set.
-- * Secret values are refused (they could never be saved). Edit can't look inside what fn writes:
--   only plain option values belong there (no setting takes a live aura, cooldown or power value).
-- * Combat: the write always happens (saved data is plain Lua, nothing protected; the options
--   window's own OnHide at the start of combat puts dragged values back through here). The refresh
--   never runs in combat: it waits and runs once after PLAYER_REGEN_ENABLED. InCombatLockdown() can
--   still be false inside PLAYER_REGEN_DISABLED handlers (Options/Window.lua hides its window there), so
--   this file keeps its own flag from that event as well.
--
-- hint: what has to be redrawn, a name below or a list of names; nil or "none" = nothing.
-- Marking is cheap and allocates nothing; the refresh is batched: the first mark of a frame queues
-- ONE flush for the next frame (C_Timer.After(0)), so a dragged slider, an "every group" edit or
-- eight textures at once give one StyleAll / Layout per frame. After the work: NS.Fire("settingsChanged").
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Pack.lua") end    -- (T-505) per-file load mark

-- the refresh steps, in the order a flush runs them; each looks its function up when it runs
-- (NS.Preview is in the options part and may not be loaded) and runs under pcall
local STEPS = {
    { flag = "rebuild", mod = "Display",   fn = "Rebuild" },          -- restyles too (RebuildBody: D.StyleAll(true)) and queues the width sync
    { flag = "style",   mod = "Display",   fn = "StyleAll" },         -- skipped when rebuild ran
    { flag = "preview", mod = "Preview",   fn = "RestyleAll" },
    { flag = "res",     mod = "Resources", fn = "Layout" },
    { flag = "cast",    mod = "Castbars",  fn = "Layout" },
    { flag = "blizz",   mod = "Mirror",    fn = "ApplyHide" },
    { flag = "media",   mod = "Media",     fn = "Changed" },
    { flag = "stack",   mod = "Layouts",   fn = "QueueStackChange" }, -- debounced by Layouts itself
    { flag = "sync",    mod = "Unlock",    fn = "QueueSync" },        -- groups matching an anchor's width re-fit
    { flag = "cdrate",  mod = "Display",   fn = "RefreshCdRate" },    -- (T-481) cooldown and item bars fed again for the time-rate option
}

-- hint name -> the step flags it sets (static: a mark makes no garbage)
local HINTS = {
    style   = { "style", "preview", "sync" },     -- Options' Restyle(): a group's look, a look table, an aura's colour
    rebuild = { "rebuild", "preview" },           -- an aura's settings, a group's load / kind: the bars are made again
    text    = { "style", "preview", "sync", "stack" },   -- text positions (the icon stack count leaves room for itself)
    stack   = { "stack" },                        -- something that changes how tall a bar is (the stack above follows)
    res     = { "res", "sync" },                  -- the power bar, class resource and the extra bars
    cast    = { "cast", "sync" },                 -- the cast bar and the GCD bar
    blizz   = { "blizz" },                        -- hide / show Blizzard's Tracked Bars
    cdrate  = { "cdrate" },                       -- (T-481) cooldown time follows the cooldown rate
    media   = { "media" },                        -- the account's own fonts and textures
    none    = {},
}

local pending = {}          -- flag -> true, marked and not flushed yet
local work = {}             -- the flags of the flush that runs (marks made during it wait for the next frame)
local queued = false        -- a C_Timer.After(0) is on its way
local inCombat = false      -- PLAYER_REGEN_DISABLED .. PLAYER_REGEN_ENABLED
local flushing = false      -- a flush is running (a step that writes or flushes again waits for the next frame)
local stats = { sets = 0, flushes = 0, combatSets = 0, lastMs = 0, deferred = false }

local function Fighting() return inCombat or InCombatLockdown() end

local function Secret(v) return issecretvalue ~= nil and issecretvalue(v) == true end

local function AnyPending()
    for _ in pairs(pending) do return true end
    return false
end

-- one flush: the steps whose flags are in `work`, then the event. Runs only out of combat.
local function Flush()
    if flushing then return end
    for k in pairs(pending) do work[k] = true end
    for k in pairs(work) do pending[k] = nil end
    if next(work) == nil then return end
    flushing = true
    local t0 = debugprofilestop()
    for i = 1, #STEPS do
        local s = STEPS[i]
        if work[s.flag] and not (s.flag == "style" and work.rebuild) then
            local m = NS[s.mod]
            local f = type(m) == "table" and m[s.fn]
            if type(f) == "function" then
                local ok, err = pcall(f)
                if not ok then NS.Error("settings " .. s.mod .. "." .. s.fn, err) end
            end
        end
    end
    for k in pairs(work) do work[k] = nil end
    flushing = false
    stats.flushes = stats.flushes + 1
    stats.lastMs = debugprofilestop() - t0
    stats.deferred = false
    NS.Fire("settingsChanged")                    -- (Fire runs each listener under pcall itself)
end

-- the queued call, made once (queuing it again costs no closure)
local function runFlush()
    queued = false
    if Fighting() then
        stats.deferred = AnyPending()             -- kept; the PLAYER_REGEN_ENABLED handler queues it again
        return
    end
    Flush()
end

local function Queue()
    if queued then return end
    queued = true
    C_Timer.After(0, runFlush)
end

local function MarkOne(name)
    local flags = HINTS[name]
    if not flags then
        NS.Error("settings", "unknown refresh hint " .. tostring(name))
        return
    end
    for i = 1, #flags do pending[flags[i]] = true end
end

local function Mark(hint)
    if hint == nil or hint == "none" then return end
    if type(hint) == "table" then
        for i = 1, #hint do MarkOne(hint[i]) end
    else
        MarkOne(hint)
    end
    if next(pending) ~= nil then Queue() end
end

local function Counted(n)
    stats.sets = stats.sets + n
    if Fighting() then stats.combatSets = stats.combatSets + n end
end

-- the checks shared by Set and SetEach (t is checked by the callers)
local function BadKeyOrValue(key, value)
    if Secret(key) or Secret(value) then
        NS.Error("settings", "a secret value was refused")
        return "secret"
    end
    local kt = type(key)
    if kt ~= "string" and kt ~= "number" then return "bad key" end
    return nil
end

function NS.Set(t, key, value, hint)
    if not NS.db then return false, "not ready" end
    if Secret(t) or type(t) ~= "table" then return false, "bad table" end
    local why = BadKeyOrValue(key, value)
    if why then return false, why end
    t[key] = value
    Counted(1)
    Mark(hint)
    return true
end

function NS.SetEach(list, key, value, hint)
    if not NS.db then return false, "not ready" end
    if Secret(list) or type(list) ~= "table" then return false, "bad table" end
    local why = BadKeyOrValue(key, value)
    if why then return false, why end
    local n = 0
    for i = 1, #list do
        local t = list[i]
        if type(t) == "table" then
            t[key] = value
            n = n + 1
        end
    end
    if n > 0 then
        Counted(n)
        Mark(hint)
    end
    return true, n
end

function NS.Edit(t, fn, hint)
    if not NS.db then return false, "not ready" end
    if Secret(t) or type(t) ~= "table" then return false, "bad table" end
    if type(fn) ~= "function" then return false, "bad function" end
    local ok, err = pcall(fn, t)
    Counted(1)
    Mark(hint)                                    -- also after a failure: what fn wrote before it is redrawn
    if not ok then
        NS.Error("settings edit", err)
        return false, "failed"
    end
    return true
end

function NS.FlushSettings()
    if Fighting() then
        stats.deferred = AnyPending()
        return false, "in combat"
    end
    if flushing then return false, "busy" end     -- called from a refresh step: the next frame's flush has it
    Flush()
    return true
end

-- /ncdm debug (Core.lua NS.Debug)
function NS.SettingsDebugLine()
    return ("settings: %d sets, %d flushes, %d set in combat, last flush %.2f ms%s"):format(stats.sets, stats.flushes,
        stats.combatSets, stats.lastMs, stats.deferred and " (a refresh waits for the end of combat)" or "")
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        return
    end
    inCombat = false
    -- once, a frame later (Core.lua's own PLAYER_REGEN_ENABLED work, such as a deferred
    -- Display.Init, runs first); runFlush checks combat again
    if AnyPending() then Queue() end
end)
