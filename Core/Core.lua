-- Core: saved settings, per-spec bar lists, events and the slash command.
local ADDON, NS = ...

NS.TITLE = "|cff4fc3f7NairodCDM|r"

function NS.Print(...)
    print(NS.TITLE .. ":", ...)
end

-- Errors from code that handles secret values: BugGrabber can't record them
-- (the game refuses error reports whose locals hold secrets), so the message
-- text alone is kept here, counted, and shown by /mab debug.
NS.errors = {}
function NS.Error(where, err)
    local msg = where .. ": " .. ((issecretvalue and issecretvalue(err)) and "<secret>" or tostring(err))
    local e = NS.errors[msg]
    if e then
        e.n = e.n + 1
    else
        NS.errors[msg] = { n = 1 }
        if #NS.errors < 20 then NS.errors[#NS.errors + 1] = msg end
    end
end

-- Groups (each with its own position and look) are shared by every spec;
-- the bar list is per spec, because the Tracked Bars (and their cooldown
-- IDs) are. Each bar names the group it sits in.
NS.DEFAULTS = {
    version = 3,
    locked = true,
    hideBlizzard = true,
    -- a new group's starting position and look
    pos = { point = "CENTER", x = 0, y = -180 },
    style = {
        width = 220,
        height = 22,
        spacing = 2,
        grow = "DOWN",          -- "DOWN" | "UP"
        hideIdle = true,        -- hide a bar while its aura is not up
        collapse = true,        -- hidden bars give up their slot

        texture = "Blizzard",
        bgTexture = "Flat",
        fillColor = { 0.30, 0.65, 1.00, 1 },
        bgColor = { 0, 0, 0, 0.55 },
        classColor = false,
        reverseFill = false,
        spark = true,

        border = true,
        borderSize = 1,
        borderColor = { 0, 0, 0, 1 },

        showIcon = true,
        iconSide = "LEFT",      -- "LEFT" | "RIGHT"

        font = "Friz Quadrata TT",
        fontSize = 12,
        outline = "OUTLINE",    -- "" | "OUTLINE" | "THICKOUTLINE"
        showName = true,
        showTime = true,
        timeFormat = "dec1",    -- "dec1" | "dec0" | "blizzard"
        showStacks = true,
        stackSize = 13,

        display = "bars",       -- "bars" | "icons"
        iconSize = 36,
        iconZoom = 7,           -- % cropped off the icon art (on top of the rim trim, Data.lua NS.IconCoords)
        iconSpacing = 4,
        perRow = 8,
        growH = "RIGHT",        -- icons: "RIGHT" | "LEFT" | "CENTER" (columns: new columns "RIGHT" | "LEFT")
        growV = "DOWN",         -- icon rows: "DOWN" | "UP" (columns: icons "DOWN" | "UP" | "CENTER")
        -- iconFlow = "COLUMN": icons in columns instead of rows (Data.lua NS.IconLayout)
        iconSwipe = true,
        -- buffs' and debuffs' swipe starts clear and darkens as the aura runs
        -- out (the Cooldown widget's reverse); cooldowns, items and totems start dark
        buffSwipeReverse = true,
        iconTimeText = true,
        iconDesaturate = true,
        -- a cooldown icon the game swapped for another, ready spell (a talent or
        -- buff turns Summon Darkglare into something else) stays in colour
        iconSwapColor = true,
        bigStackSize = 0,      -- big stack numbers: 0 = half the icon size

        pandemicStyle = "border",   -- "border" | "dots" | "flash"
        pandemicColor = { 1, 0.85, 0.1, 1 },
        pandemicThickness = 2,
        pandemicLines = 4,      -- pixel glow / autocast marks
        pandemicLength = 0,     -- pixel glow line length in px (0: auto)
    },
    specs = {},
    -- where name / duration / stacks sit: one layout for all bars, one for all
    -- icons (Text layout page). pos: a point, "ABOVE*", "BELOW*", "OUTLEFT",
    -- "OUTRIGHT", or (bars) "ICON:<point>" for a spot on the bar's icon
    textLayout = {
        bars = {
            name = { pos = "LEFT", x = 4, y = 0 },
            time = { pos = "RIGHT", x = -4, y = 0 },
            stacks = { pos = "ICON:BOTTOMRIGHT", x = -1, y = 2 },
        },
        icons = {
            name = { pos = "BELOW", x = 0, y = -2, show = false },
            time = { pos = "CENTER", x = 0, y = 0 },
            stacks = { pos = "BOTTOMRIGHT", x = -1, y = 2 },
        },
    },
    -- the glow and pandemic looks, global (the defaults; groups and auras may have their own)
    glowLook = { style = "proc", color = { 1, 0.85, 0.1, 1 }, thickness = 2, lines = 4, length = 0, lap = 3 },
    pandemicLook = { style = "border", color = { 1, 0.85, 0.1, 1 }, thickness = 2, lines = 4, length = 0, lap = 3 },
    -- the player's power bar and class resource (Resources.lua)
    resources = {
        visibility = "always",      -- "always" | "combat" | "combatOrTarget"
        smooth = true,
        texture = "MAB Smooth",
        bgTexture = "Flat",
        bgColor = { 0, 0, 0, 0.6 },
        border = true,
        borderSize = 1,
        borderColor = { 0, 0, 0, 1 },
        font = "Fira Sans",
        fontSize = 12,
        outline = "OUTLINE",
        power = { enabled = true, width = 240, height = 14, text = "auto", textPos = "CENTER",
            colorByType = true, color = { 0.30, 0.65, 1.00, 1 }, pos = { point = "CENTER", x = 0, y = -210 } },
        class = { enabled = true, width = 240, height = 10, gap = 3, showText = false, textPos = "CENTER",
            colorByType = true, color = { 1.00, 0.82, 0.20, 1 }, pos = { point = "CENTER", x = 0, y = -192 } },
    },
    -- the player cast bar and the GCD bar (Castbars.lua)
    castbars = {
        cast = {
            enabled = true, keepBlizzard = false, alwaysShow = false,
            -- no pos: above the resource bars (Castbars.lua CB.CastPos); not a
            -- default table, which would be merged into a position set by hand
            width = 240, height = 20,
            showIcon = true, iconRight = false, iconDivider = true, iconSize = 0, iconX = 0, iconY = 0,
            texture = "MAB Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 },
            classColor = false, color = { 0.90, 0.73, 0.27, 1 }, fillAlpha = 1,
            gradient = false, gradientColor = { 0.20, 0.20, 0.80, 1 }, gradientDir = "HORIZONTAL",
            spark = true,
            border = true, borderSize = 1, borderColor = { 0, 0, 0, 1 },
            font = "Fira Sans", outline = "OUTLINE",
            showName = true, nameSize = 11, nameX = 0, nameY = 0, nameSide = "LEFT", nameColor = { 1, 1, 1, 1 },
            showRank = false, fitName = false,
            showTimer = true, timerSize = 11, timerX = 0, timerY = 0, timerSide = "RIGHT", timerColor = { 1, 1, 1, 1 },
            totalTime = false,
            ticks = true, tickColor = { 1, 1, 1, 0.7 }, lastTick = false, lastTickColor = { 1, 0.82, 0, 0.95 },
            tickCounts = {},
            gcdLine = false, gcdLineColor = { 1, 0.82, 0, 0.95 },
            empowerColors = false, rangeGray = false,
            channelColorOn = false, channelColor = { 0.30, 0.80, 0.30, 1 },
            lockedColorOn = false, lockedColor = { 0.50, 0.50, 0.50, 1 },
            latency = false, latencyText = false, latencyColor = { 0.84, 0.29, 0.29, 1 },
            craftTotal = false, craftMerge = false,
        },
        gcd = {
            enabled = false, alwaysShow = false, instanceOnly = false, instantOnly = false,
            width = 240, height = 6, pos = { point = "CENTER", x = 0, y = -268 },
            orientation = "HORIZONTAL", deplete = false,
            texture = "MAB Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 },
            classColor = false, color = { 0.27, 0.73, 0.90, 1 }, fillAlpha = 1,
            gradient = false, gradientColor = { 0.20, 0.20, 0.80, 1 }, gradientDir = "HORIZONTAL",
            spark = false, border = true, borderSize = 1, borderColor = { 0, 0, 0, 1 }, strata = "MEDIUM",
        },
    },
    -- groups[id] = { name, pos, style }; each spec lists its own (Data.lua)
    groups = {},
    nextGroup = 1,
    classes = {},
    nextUID = 1,
}

local function Merge(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            -- colour arrays are copied whole only when missing
            if #v > 0 then
                if #dst[k] == 0 then for i = 1, #v do dst[k][i] = v[i] end end
            else
                Merge(dst[k], v)
            end
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

NS.Merge = Merge

function NS.CopyTable(t)
    local c = {}
    for k, v in pairs(t) do c[k] = type(v) == "table" and NS.CopyTable(v) or v end
    return c
end

----------------------------------------------------------------------------
-- Profiles
--   MyAuraBarsDB = {
--       profiles = { [name] = { every setting: groups, auras, looks... } },
--       chars    = { ["Name - Realm"] = profile name },
--       optScale, unlock      -- interface preferences, account-wide
--   }
-- NS.db is the active profile, NS.acct the whole table. A character with no
-- profile picked uses "Default".
----------------------------------------------------------------------------

-- welcome: an old account key (the welcome window used to be due by it). It is
-- no longer used and is cleared at load; it stays in this list so that an old
-- save without a profiles table does not move it into the profile. Whether the
-- welcome window is due now comes from the profile: NS.WelcomeDue, below.
local ACCOUNT_KEYS = { optScale = true, uiFont = true, customMedia = true, unlock = true, probe = true, profiles = true, chars = true,
    welcome = true }

local function CharKey()
    return (UnitName("player") or "?") .. " - " .. (GetRealmName() or "?")
end

-- T-84: summons saved as target / player aura bars become totem bars, once per
-- profile. Done here, not in Data.lua's per-bar Upgrade (which only sees the
-- spec being played): every spec and class list of the profile is reached. The
-- flag stops a later choice by the player being undone; a profile that is
-- imported or copied in has the flag of its source, so an old one is repaired.
function NS.FixSummons(p)
    if p.summonsFixed83 or not (NS.RepairSummonBars and NS.Catalog) then return end
    p.summonsFixed83 = true
    NS.RepairSummonBars(p)
end

-- defaults and migrations for one profile
local function Prepare(p)
    Merge(p, NS.DEFAULTS)
    NS.DataInit(p)
    -- 1.5: the pandemic look was per group: keep the first group's
    if not p.lookMoved15 then
        p.lookMoved15 = true
        local first
        for _, g in pairs(p.groups) do first = first or g end
        local s = first and first.style
        if s and s.pandemicStyle then
            local L = p.pandemicLook
            L.style, L.thickness = s.pandemicStyle, s.pandemicThickness or L.thickness
            L.lines, L.length, L.lap = s.pandemicLines or L.lines, s.pandemicLength or L.length, s.pandemicLap or L.lap
            if s.pandemicColor then L.color = NS.CopyTable(s.pandemicColor) end
        end
    end
    NS.FixSummons(p)
    return p
end

local function LoadStore()
    local root = MyAuraBarsDB or {}
    MyAuraBarsDB = root
    if type(root.profiles) ~= "table" then
        -- 1.10: everything saved so far becomes the "Default" profile
        local old = {}
        for k, v in pairs(root) do
            if not ACCOUNT_KEYS[k] then old[k] = v end
        end
        for k in pairs(old) do root[k] = nil end
        root.profiles = { Default = old }
    end
    root.welcome = nil                          -- the old account flag (see ACCOUNT_KEYS)
    root.chars = root.chars or {}
    -- every saved profile, not only this character's: they are not prepared
    -- until a character uses them
    for _, prof in pairs(root.profiles) do
        if type(prof) == "table" then NS.FixSummons(prof) end
    end
    NS.acct = root
    NS.charKey = CharKey()
    local name = root.chars[NS.charKey]
    if not root.profiles[name] then name = "Default" end
    root.profiles[name] = root.profiles[name] or {}
    root.chars[NS.charKey] = name
    NS.db = Prepare(root.profiles[name])
    -- a profile with an aura is no longer "empty": a "closed" mark from when it
    -- was empty is forgotten (building and later removing everything makes the
    -- guide due again)
    if not NS.ProfileIsEmpty(NS.db) then NS.db.guideClosed = nil end
end

function NS.ProfileName() return NS.acct.chars[NS.charKey] end

-- The welcome guide: when it is due, and when it comes by itself.
--
-- It is due when ALL of these hold: the account has no profile with a name
-- other than "Default"; that profile has no aura at all (groups do not count,
-- nor do the resource, cast and GCD bars); and the player has not closed the
-- guide for this empty profile (db.guideClosed, set by the guide's X, Skip,
-- Finish and Open options while the profile is still empty). It opens by
-- itself at login, /reload and after a loading screen (NS.MaybeOpenWelcome),
-- once per session, and again once after resetting the profile, deleting a
-- profile or switching to Default (NS.GuideMayBeDue). /mab welcome and the
-- General page open it by hand.

-- Has this profile no aura? Reads the tables as they are: NS.SpecData,
-- NS.BarList and NS.GroupIDs would make entries for specs that do not exist.
function NS.ProfileIsEmpty(p)
    if type(p) ~= "table" then return true end
    for _, key in ipairs({ "specs", "classes" }) do
        local t = p[key]
        if type(t) == "table" then
            for _, entry in pairs(t) do
                if type(entry) == "table" and type(entry.bars) == "table" and next(entry.bars) ~= nil then
                    return false
                end
            end
        end
    end
    return true
end

function NS.WelcomeDue()
    local acct, db = NS.acct, NS.db
    if not (acct and db and type(acct.profiles) == "table") then return false end
    for name in pairs(acct.profiles) do
        if name ~= "Default" then return false end
    end
    if not NS.ProfileIsEmpty(db) then
        db.guideClosed = nil                    -- it has auras now: an old "closed" mark is gone
        return false
    end
    return db.guideClosed ~= true
end

-- The guide was closed for good (X, Skip, Finish, Open options): remembered for
-- this profile only while it is still empty, so it is respected, but a profile
-- that is reset or emptied later gets the guide again.
function NS.WelcomeDone()
    local db = NS.db
    if not db then return end
    if NS.ProfileIsEmpty(db) then db.guideClosed = true else db.guideClosed = nil end
end

-- Opens the welcome window when it is due and nothing is in the way:
-- UI/Welcome.lua defines NS.Welcome.Open (the addon loads without it), the spec
-- is known, the bars are built and the player is out of combat. By itself once
-- per session while it is due (NS.WelcomeDue); /mab welcome asks for it
-- (NS.welcomeRequested, set in combat) whatever the rule says. Never over the
-- options window or the guide itself.
function NS.MaybeOpenWelcome()
    local W = NS.Welcome
    if not (W and type(W.Open) == "function") then return end
    if InCombatLockdown() or NS.waitingForCombat then return end
    if not (NS.SpecReady() and NS.Display and NS.Display.built) then return end
    if W.IsActive and W.IsActive() then
        NS.welcomeRequested = nil                -- the guide is here or coming back: the request is met
        return
    end
    local auto = not NS.welcomeAutoTried and NS.WelcomeDue()
    if not (NS.welcomeRequested or auto) then return end
    -- the automatic one doesn't open over the options window or unlock mode
    -- (it then waits for the next login)
    if not NS.welcomeRequested then
        if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then return end
        if NS.Unlock and NS.Unlock.active then return end
    end
    NS.welcomeRequested = nil
    NS.welcomeAutoTried = true
    local ok, err = pcall(W.Open)
    if not ok then NS.Error("welcome", err) end
end

-- Resetting the profile, deleting a profile or switching to Default can make
-- the guide due during play. Then it may open again once: as soon as the
-- options window is really closed (NS.OptionsClosed, one frame later). Only
-- these three do this; deleting the last aura by hand waits for the next
-- login, so the guide does not jump up while somebody is rearranging things.
function NS.GuideMayBeDue()
    if not NS.WelcomeDue() then return end
    NS.welcomeAutoTried = nil
    NS.guideWanted = true
    if not (NS.Options and NS.Options.IsShown and NS.Options.IsShown()) then NS.OptionsClosed() end
end

-- The options window was closed (called from its OnHide when it is really not
-- shown). The guide, if it is wanted, comes a frame later, once.
function NS.OptionsClosed()
    if not NS.guideWanted then return end
    C_Timer.After(0, function()
        if not NS.guideWanted then return end
        if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then return end
        -- in combat it stays wanted: the end of the fight asks again
        if InCombatLockdown() or NS.waitingForCombat then return end
        NS.guideWanted = nil
        NS.MaybeOpenWelcome()
    end)
end

function NS.ProfileList()
    local out = {}
    for name in pairs(NS.acct.profiles) do out[#out + 1] = name end
    table.sort(out)
    return out
end

-- the characters using a profile
function NS.ProfileUsers(name)
    local out = {}
    for char, p in pairs(NS.acct.chars) do
        if p == name then out[#out + 1] = char end
    end
    table.sort(out)
    return out
end

-- after the active profile changed (or its contents were replaced)
local function Reload()
    if NS.Unlock and NS.Unlock.active then NS.Unlock.Exit() end
    NS.Catalog.Dirty()
    NS.Display.Rebuild()
    NS.Mirror.ApplyHide()
    NS.Resources.QueueLayout()
    NS.Castbars.Layout()
    if NS.Options and NS.Options.ProfileChanged then NS.Options.ProfileChanged() end
end

local function CanChange()
    if InCombatLockdown() then
        NS.Print("profiles can't be changed in combat.")
        return false
    end
    return true
end

local function ValidName(name)
    name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
    if name == "" then return nil end
    return name
end

-- Switch this character to a profile (made empty if it doesn't exist).
function NS.SetProfile(name)
    name = ValidName(name)
    if not name or not CanChange() then return false end
    NS.acct.profiles[name] = NS.acct.profiles[name] or {}
    NS.acct.chars[NS.charKey] = name
    NS.db = Prepare(NS.acct.profiles[name])
    Reload()
    NS.Print("profile: " .. name)
    if name == "Default" then NS.GuideMayBeDue() end   -- an empty Default: the guide may come
    return true
end

-- A new profile, empty or a copy of another; this character switches to it.
function NS.NewProfile(name, copyFrom)
    name = ValidName(name)
    if not name then return false end
    if NS.acct.profiles[name] then
        NS.Print("a profile named " .. name .. " already exists.")
        return false
    end
    if not CanChange() then return false end
    local src = copyFrom and NS.acct.profiles[copyFrom]
    NS.acct.profiles[name] = src and NS.CopyTable(src) or {}
    return NS.SetProfile(name)
end

-- Replace the active profile's contents with a copy of another's.
function NS.CopyProfileFrom(from)
    local src = NS.acct.profiles[from]
    if not src or from == NS.ProfileName() or not CanChange() then return false end
    local p = NS.db
    wipe(p)
    for k, v in pairs(NS.CopyTable(src)) do p[k] = v end
    Prepare(p)
    Reload()
    NS.Print("copied " .. from .. " into " .. NS.ProfileName())
    return true
end

-- Replace the active profile's contents with `data` (an imported profile).
function NS.ReplaceProfile(data)
    if type(data) ~= "table" or not CanChange() then return false end
    local p = NS.db
    wipe(p)
    for k, v in pairs(NS.CopyTable(data)) do p[k] = v end
    Prepare(p)
    Reload()
    return true
end

function NS.ProfileExists(name)
    name = ValidName(name)
    return name ~= nil and NS.acct.profiles[name] ~= nil
end

function NS.ResetProfile()
    if not CanChange() then return false end
    wipe(NS.db)
    Prepare(NS.db)
    Reload()
    NS.Print("profile " .. NS.ProfileName() .. " reset")
    NS.GuideMayBeDue()                          -- reset wiped the "closed" mark too
    return true
end

function NS.RenameProfile(old, new)
    new = ValidName(new)
    local P = NS.acct.profiles
    if not (new and P[old]) or new == old then return false end
    if P[new] then
        NS.Print("a profile named " .. new .. " already exists.")
        return false
    end
    P[new], P[old] = P[old], nil
    for char, p in pairs(NS.acct.chars) do
        if p == old then NS.acct.chars[char] = new end
    end
    if NS.Options and NS.Options.ProfileChanged then NS.Options.ProfileChanged() end
    return true
end

-- Delete a profile other than the active one; characters on it go back to Default.
function NS.DeleteProfile(name)
    local P = NS.acct.profiles
    if not P[name] or name == NS.ProfileName() then return false end
    P[name] = nil
    for char, p in pairs(NS.acct.chars) do
        if p == name then NS.acct.chars[char] = nil end
    end
    if NS.Options and NS.Options.ProfileChanged then NS.Options.ProfileChanged() end
    NS.GuideMayBeDue()                          -- the last other profile may be gone
    return true
end

-- events

local ev = CreateFrame("Frame")
NS.EventFrame = ev

local function Safe(name)
    return C_EventUtils == nil or C_EventUtils.IsEventValid == nil or C_EventUtils.IsEventValid(name)
end

ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        self:UnregisterEvent("ADDON_LOADED")
        LoadStore()
        -- plain frames: fine to make in combat too
        NS.Resources.Init()
        NS.Castbars.Init()
        -- Never set up in combat (a reload mid-fight): the game locks the aura
        -- buttons then, and a half-built display shows odd frames. Wait for
        -- combat to end.
        if InCombatLockdown() then
            NS.waitingForCombat = true
            NS.Print("you're in combat: the bars will load when combat ends.")
        else
            NS.Display.Init()
        end
        self:RegisterEvent("PLAYER_ENTERING_WORLD")
        self:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
        for _, e in ipairs({ "COOLDOWN_VIEWER_DATA_LOADED", "COOLDOWN_VIEWER_TABLE_HOTFIXED", "TRAIT_CONFIG_UPDATED" }) do
            if Safe(e) then self:RegisterEvent(e) end
        end
        self:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        if NS.waitingForCombat then
            NS.waitingForCombat = nil
            NS.Display.Init()
            NS.Mirror.ApplyHide()
        end
        if NS.openAfterCombat then
            -- the options first; a welcome window asked for meanwhile waits for
            -- the next chance (never both at once)
            NS.openAfterCombat = nil
            NS.Options.Open()
        else
            NS.MaybeOpenWelcome()
        end
        NS.Catalog.Dirty()
        NS.Mirror.Sync()
        NS.Auras.UpdateAll()
        return
    end
    -- the viewer may have rebuilt its items, or the spec's list changed
    NS.Catalog.Dirty()
    -- (or the bars still wait for the game to report the spec)
    if event == "PLAYER_SPECIALIZATION_CHANGED" or event == "PLAYER_ENTERING_WORLD" or not NS.Display.built then
        NS.Display.Rebuild()
    else
        NS.Mirror.Sync()
    end
    NS.Mirror.ApplyHide()
    if NS.Options and NS.Options.Refresh then NS.Options.Refresh() end
    -- the first run: once the spec is known and the bars are built; not while the
    -- loading screen is still going, so a moment after entering the world
    if event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(1.5, NS.MaybeOpenWelcome)
    else
        NS.MaybeOpenWelcome()
    end
end)

-- slash

SLASH_MYAURABARS1 = "/mab"
SLASH_MYAURABARS2 = "/myaurabars"
SlashCmdList.MYAURABARS = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "lock" then
        NS.Display.SetLocked(true)
    elseif msg == "unlock" then
        NS.Display.SetLocked(false)
    elseif msg == "debug" then
        NS.Debug()
    elseif msg == "probe" then
        NS.Probe()
    elseif msg == "perf" then
        -- times our rebuild and layout passes (out of combat); see Debug/Probe.lua
        NS.Perf()
    elseif msg == "docs" then
        NS.ProbeTool.SaveDocs()
    elseif msg == "trace" then
        NS.Auras.trace = not NS.Auras.trace
        NS.Print("aura trace " .. (NS.Auras.trace and "ON: every target/player aura check is printed" or "off"))
    elseif msg == "welcome" then
        if not (NS.Welcome and type(NS.Welcome.Open) == "function") then
            NS.Print("the welcome window is not available.")
        elseif InCombatLockdown() then
            NS.welcomeRequested = true
            NS.Print("the welcome window opens when combat ends.")
        else
            NS.welcomeRequested = nil
            local ok, err = pcall(NS.Welcome.Open)
            if not ok then NS.Error("welcome", err) end
        end
    elseif msg == "reset" then
        -- every group back near the centre, stacked so none overlap
        for i, id in ipairs(NS.GroupIDs()) do
            local pos = NS.CopyTable(NS.DEFAULTS.pos)
            pos.y = pos.y - (i - 1) * 120
            NS.db.groups[id].pos = pos
        end
        NS.Display.ApplyPositions()
        NS.Print("group positions reset")
    else
        -- the options window doesn't open in combat; it opens when combat ends
        if InCombatLockdown() and not NS.Options.IsShown() then
            NS.openAfterCombat = true
            NS.Print("the options open when combat ends.")
        else
            NS.Options.Toggle()
        end
    end
end

function NS.Debug()
    local P = NS.Print
    local v = _G[NS.Mirror.VIEWER]
    P("Tracked Bars viewer:", v and "found" or "MISSING", "| items watched:", NS.Mirror.Count())
    local lists, why = NS.Catalog.Lists()
    P("catalog: bars", #lists.bars, "buffs", #lists.buffs, why and ("(" .. why .. ")") or "")
    local target = UnitExists("target") and (UnitName("target") or "?") or "none"
    P("target:", target, "| auras secret now:",
        tostring(C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()))
    local okD, lines = pcall(NS.Containers.Describe)
    for _, line in ipairs(okD and lines or { "aura container: (describe failed)" }) do P(line) end
    for _, o in ipairs(NS.Display.objs) do
        local b = o.cfg
        local extra
        if o.viaContainer then
            extra = "via Blizzard aura container, ids=" .. table.concat(b.spellIDs or {}, ",")
        elseif b.source == "item" then
            extra = ("item %s%s: %s"):format(tostring(NS.Items.ItemOf(b)), b.slot and (" (slot " .. b.slot .. ")") or "",
                tostring(NS.Items.state[o]))
        elseif b.source == "totem" then
            extra = ("summon of %s: slot %s, timer via %s, length %s"):format(tostring(NS.Cooldowns.SpellOf(b)),
                tostring(o.totemSlot or "-"), tostring(o.cdPath or "-"), tostring(b.totemDur or "unknown"))
        elseif b.source == "cooldown" then
            extra = ("cooldown of %s (checks %s): %s%s via %s, text: %s"):format(tostring(NS.Cooldowns.SpellOf(b)),
                table.concat(NS.Cooldowns.Candidates(b), ","), tostring(NS.Cooldowns.state[o]),
                o.cdSpell and (" on " .. o.cdSpell) or "", tostring(o.cdPath or "-"), tostring(o.textPath or "-"))
        elseif b.source == "cdm" then
            extra = "item=" .. tostring(b.id and NS.Mirror.HasItem(b.id))
        else
            local ids = {}
            for i, id in ipairs(b.spellIDs or {}) do
                local sec = C_Secrets and C_Secrets.ShouldSpellAuraBeSecret
                local ok, s = pcall(sec or function() return "?" end, id)
                ids[i] = id .. (ok and (issecretvalue and issecretvalue(s) and "(?)" or (s == true and "(secret)" or "")) or "(err)")
            end
            extra = "FALLBACK direct lookup=" .. tostring(NS.Auras.state[o]) .. " ids=" .. table.concat(ids, ",")
        end
        local g = NS.Group(NS.GroupOf(b))
        P(("  %s [%s] group=%s %s active=%s %s"):format(tostring(b.name), b.source, g and g.name or "?",
            b.enabled and "" or "(off)", tostring(o.active == true), extra))
        if b.id and NS.Catalog and NS.Catalog.DescribeFlags then
            -- a bar from a Cooldown Manager entry: the game's plain flags for it
            -- (out of combat; tells whether hasAura can be trusted)
            local okF, flags = pcall(NS.Catalog.DescribeFlags, b.id)
            if okF and type(flags) == "string" then P("    entry " .. b.id .. ": " .. flags) end
        end
        if b.source == "cooldown" then
            -- what the swap check sees (Cooldowns.lua); a missing or failing describer is skipped
            local describe = NS.Cooldowns and NS.Cooldowns.DescribeSwap
            if type(describe) == "function" then
                local ok, txt = pcall(describe, o)
                if ok and type(txt) == "string" and txt ~= "" then P("    swap: " .. txt) end
            end
        end
    end
end

-- appended to /mab debug: the errors kept by NS.Error
local baseDebug = NS.Debug
function NS.Debug()
    baseDebug()
    if #NS.errors == 0 then
        NS.Print("no errors recorded")
        return
    end
    NS.Print("errors recorded (count, message):")
    for _, msg in ipairs(NS.errors) do NS.Print(("  %dx %s"):format(NS.errors[msg].n, msg)) end
end
