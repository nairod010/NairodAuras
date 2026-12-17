-- DoomWinds: the Doom Winds tracker (Enhancement shaman), counting only, no frames.
-- Owner: Tracker (Features/). Load: core, after Features\Resources.lua.
-- Must not: use a secret value unchecked (issecretvalue first), call protected API, hook anything.
-- Doom Winds tracker (Enhancement shaman with the Ascendance talent): counts
-- the Maelstrom Weapon stacks spent and the Doom Winds procs, and keeps the
-- numbers for the Doom Winds bar (Resources.lua). Counting only, no frames.
--
-- What is read, and why it is safe:
--   aura 344179 (Maelstrom Weapon) is never secret: C_UnitAuras.GetPlayerAuraBySpellID
--     gives plain applications / expirationTime (nil aura at 0 stacks). Every value
--     is still asked issecretvalue first; a secret answer means "not sure", no error.
--   UNIT_AURA: only "look again" (its payload is secret and never read).
--   UNIT_SPELLCAST_SUCCEEDED (player): the spell ID is plain for our own casts;
--     only Ascendance (114051) is looked for.
--   SPELL_UPDATE_COOLDOWN: a plain spellID 224127 (the Nature wolf every Doom Winds
--     summons with Feral Spirit / Rolling Thunder) is the proc signal.
--   ENCOUNTER_START / CHALLENGE_MODE_START / PLAYER_ENTERING_WORLD: fresh deck.
-- Nothing protected is called, nothing is hooked.
--
-- Two rules, picked once by the interface number of GetBuildInfo():
--   "deck" (live game, 12.1): 600 cards, 3 procs; a card is one stack spent.
--   "since" (12.2): stacks spent since the last proc (the 12.2 numbers are not a
--     deck: the user's 49 procs in 2,008 stacks, never closer than 10 stacks).
-- Every number is in CFG below.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Bars.lua + Resources.lua") end    -- (T-505) per-file load mark

-- (T-530) only an Enhancement shaman's class has this tracker: any other class stops here and the chunk is
-- garbage (NS.DoomWinds stays nil = "bar unavailable"; every caller checks). UnitClass answers in a main chunk
-- (the player exists at ADDON_LOADED); if it did not (nil), the file loads as before.
do
    local _, class = UnitClass("player")
    if class and class ~= "SHAMAN" then return end
end

local DW = {}
NS.DoomWinds = DW

local issecret = issecretvalue or function() return false end

local CFG = {
    spec = 2,                       -- Enhancement
    maelstromWeapon = 344179,
    ascendance = 114051,            -- the talent AND the spell pressed
    feralSpirit = 469314, rollingThunder = 454026,   -- one of them makes the proc signal
    procSpell = 224127,             -- SPELL_UPDATE_COOLDOWN of the Nature wolf
    spellID = 466772,               -- Doom Winds (name and icon)
    sinceFrom = 120200,             -- the interface number from which the "since" rule is used
    deck = { size = 600, procs = 3 },
    since = {
        full = 100, marks = { 20, 60 }, due = 60,
        -- chance per stack by its place since the last proc: { up to this stack, chance }
        bands = { { 10, 0 }, { 20, 0.0085 }, { 1e9, 0.043 } },
        cap = 0.99,                 -- an estimate: never 100%
    },
    maxSpend = 10,                  -- a spender uses 10 stacks at most
    procWindow = 0.6,               -- seconds after a spend a proc signal counts
    ascIgnore = 2,                  -- seconds after pressing Ascendance its signal is not a proc
    ascLength = 15,                 -- seconds no card is drawn after pressing it
    expireSlack = 0.3,              -- a drop this close to the end time is "ran out"
    worldWindow = 20,               -- seconds a login / reload still counts as this bar's start
}
DW.CFG = CFG

----------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------

local active, rule = false, "deck"
local started = false               -- counted before in this session
local last, lastExp, lastKnown = 0, 0, false
local N, K, procsSeen = 0, 0, 0     -- deck: cards left, procs left, procs seen in this deck
local count = 0                     -- since: stacks spent since the last proc
local sure = false
local totalSpent, totalProcs = 0, 0
local ascUntil, ascPress = 0, -1000
local pend = { live = false, t = 0, n = 0, cross = false, owed = 0, credited = false }
local world = { login = false, reload = false, t = -1000 }
local toc = 0
local view = { mode = "deck", count = 0, size = 0, procsLeft = 0, procs = 0, held = 0, chance = 0, sure = false, due = false }

local RING = 15
local ring, ringN, ringPos = {}, 0, 0
-- (T-530) a slot is made the first time the ring reaches it (none at load); DebugLines reads only the ringN
-- slots that were written, so an unused ring is "nothing logged"
local sigT, sigTotal = nil, 0

local function Fresh(isSure)
    if rule == "deck" then
        N, K, procsSeen = CFG.deck.size, CFG.deck.procs, 0
    else
        count = 0
    end
    sure = isSure and true or false
    pend.live = false
end

local function PickRule()
    local _, _, _, t = GetBuildInfo()
    if type(t) ~= "number" then t = 0 end
    toc = t
    return t >= CFG.sinceFrom and "since" or "deck"
end

-- the game version's rule from the start, not only once the bar was on: the
-- welcome window and the options describe the bar before it is ticked
rule = PickRule()

----------------------------------------------------------------------------
-- What the player has
----------------------------------------------------------------------------

-- Shaman, Enhancement, with Ascendance and a talent that gives the proc signal.
function DW.Available()
    local ok, res = pcall(function()
        local _, class = UnitClass("player")
        if class ~= "SHAMAN" then return false end
        local SI = C_SpecializationInfo
        local spec = SI and SI.GetSpecialization and SI.GetSpecialization()
        if spec == nil and GetSpecialization then spec = GetSpecialization() end
        if spec ~= CFG.spec then return false end
        local T = NS.Talents
        if not (T and T.Has) then return false end
        if not T.Has(CFG.ascendance) then return false end
        return T.Has(CFG.feralSpirit) == true or T.Has(CFG.rollingThunder) == true
    end)
    if not ok then NS.Error("DoomWinds available", res) end    -- (T-639) still unavailable, but now with the reason
    return ok and res == true
end

----------------------------------------------------------------------------
-- Reading the stacks
----------------------------------------------------------------------------

-- stacks (0 when the aura is absent), expirationTime; nil when the game gives
-- a secret answer (then nothing is counted).
local function ReadStacks()
    local C = C_UnitAuras
    local fn = C and C.GetPlayerAuraBySpellID
    if not fn then return nil end
    local ok, a = pcall(fn, CFG.maelstromWeapon)
    if not ok or issecret(a) then return nil end
    if a == nil then return 0, 0 end
    if type(a) ~= "table" then return nil end
    local n, e = a.applications, a.expirationTime
    if issecret(n) or issecret(e) then return nil end
    if type(n) ~= "number" then n = 0 end
    if type(e) ~= "number" then e = 0 end
    return n, e
end

----------------------------------------------------------------------------
-- The numbers for the bar
----------------------------------------------------------------------------

local function Band(k)
    local b = CFG.since.bands
    for i = 1, #b do
        if k <= b[i][1] then return b[i][2] end
    end
    return b[#b][2]
end

-- One reused table. deck: chance that the stacks held now (10 at most are used)
-- draw one of the procs left; 100% when more cards are drawn than non-procs
-- are left. since: an estimate from the chance per stack (never 100%).
function DW.Get()
    local v = view
    v.mode, v.sure, v.held = rule, sure, last
    local n = last
    if n > CFG.maxSpend then n = CFG.maxSpend end
    if rule == "deck" then
        v.count, v.size, v.procsLeft, v.procs = N, CFG.deck.size, K, procsSeen
        local c = 0
        v.due = false
        if n > 0 and K > 0 then
            if n > N - K then
                c, v.due = 1, true
            else
                local p = 1
                for i = 0, n - 1 do p = p * (N - K - i) / (N - i) end
                c = 1 - p
            end
        end
        v.chance = c
    else
        v.count, v.size, v.procsLeft, v.procs = count, CFG.since.full, 0, procsSeen
        local keep = 1
        for k = count + 1, count + n do keep = keep * (1 - Band(k)) end
        local c = 1 - keep
        if c > CFG.since.cap then c = CFG.since.cap end
        v.chance = c
        v.due = count > CFG.since.due
    end
    return v
end

----------------------------------------------------------------------------
-- Saving (a /reload only)
----------------------------------------------------------------------------

local function Save()
    local acct, key = NS.acct, NS.charKey
    if not (acct and key) then return end
    -- before the world is entered the saved numbers of a /reload are still to be
    -- read (the bar can start counting before PLAYER_ENTERING_WORLD): not overwritten
    if world.t == -1000 then return end
    local all = acct.doomwinds
    if type(all) ~= "table" then all = {}; acct.doomwinds = all end
    local t = all[key]
    if type(t) ~= "table" then t = {}; all[key] = t end
    t.rule, t.build, t.n, t.k, t.procs, t.count, t.sure, t.stacks = rule, toc, N, K, procsSeen, count, sure, last
end

local function Forget()
    local all = NS.acct and NS.acct.doomwinds
    if type(all) == "table" and NS.charKey then all[NS.charKey] = nil end
end

local function Num(v, lo, hi)
    return type(v) == "number" and v == v and v >= lo and v <= hi
end

-- A /reload: the numbers come back, but stacks that dropped during it can't be
-- told from stacks that ran out: then "not sure".
local function Restore()
    local all = NS.acct and NS.acct.doomwinds
    local t = type(all) == "table" and NS.charKey and all[NS.charKey]
    if type(t) ~= "table" or t.rule ~= rule or t.build ~= toc then
        sure = false
        return
    end
    if rule == "deck" then
        if Num(t.n, 1, CFG.deck.size) and Num(t.k, 0, CFG.deck.procs) and Num(t.procs, 0, 1000) then
            N, K, procsSeen = t.n, t.k, t.procs
            sure = t.sure == true
        else
            sure = false
        end
    else
        if Num(t.count, 0, 1e6) and Num(t.procs, 0, 1e6) then
            count, procsSeen = t.count, t.procs
            sure = t.sure == true
        else
            sure = false
        end
    end
    local cur = ReadStacks()
    if cur == nil or cur < (Num(t.stacks, 0, 1000) and t.stacks or 0) then sure = false end
end

----------------------------------------------------------------------------
-- Counting
----------------------------------------------------------------------------

local function Changed()
    Save()
    local R = NS.Resources
    if R and R.UpdateDoomWinds then R.UpdateDoomWinds() end
end

local function Log(now, verdict, after)
    ringPos = ringPos % RING + 1
    local r = ring[ringPos]
    if not r then r = {}; ring[ringPos] = r end
    r.t, r.stacks = now, totalSpent - sigTotal
    r.secs = sigT and (now - sigT) or nil
    r.after, r.verdict = after, verdict
    sigT, sigTotal = now, totalSpent
    if ringN < RING then ringN = ringN + 1 end
end

-- a spend that no proc came for in time, when it crossed the end of a deck
-- that still owed one: the deck ended with procs owed
local function Settle(now)
    if pend.live and not pend.credited and now - pend.t > CFG.procWindow then
        if pend.cross and pend.owed > 0 then sure = false end
        pend.live = false
        return true
    end
    return false
end

local function SettleTimer()
    local ok, err = pcall(function()
        if Settle(GetTime()) then Changed() end
    end)
    if not ok and NS.Error then NS.Error("DoomWinds settle", err) end
end

-- n stacks gone: n cards drawn
local function Spend(n, now)
    totalSpent = totalSpent + n
    pend.live, pend.t, pend.n, pend.credited = true, now, n, false
    pend.cross, pend.owed = false, 0
    if rule == "since" then
        count = count + n
        return
    end
    if n >= N then
        -- across the border (or exactly to it): the rest goes on into a fresh deck;
        -- a proc on this spend belongs to the old deck if it still owes one
        pend.cross, pend.owed = true, K
        N, K, procsSeen = CFG.deck.size - (n - N), CFG.deck.procs, 0
        if pend.owed > 0 then C_Timer.After(CFG.procWindow + 0.05, SettleTimer) end
    else
        N = N - n
    end
end

-- A proc signal: credit the spend it came after.
local function Proc(now)
    if now - ascPress < CFG.ascIgnore then
        Log(now, "ignored: Ascendance was just pressed", nil)
        return
    end
    if not pend.live then
        Log(now, "ignored: no spend before it", nil)
        return
    end
    local after = now - pend.t
    if after > CFG.procWindow then
        Log(now, "ignored: too long after the spend", after)
        return
    end
    if pend.credited then
        Log(now, "ignored: this spend had its proc", after)
        return
    end
    pend.credited = true
    totalProcs = totalProcs + 1
    if rule == "since" then
        count, procsSeen, sure = 0, procsSeen + 1, true
    elseif pend.cross and pend.owed > 0 then
        pend.owed = pend.owed - 1
        if pend.owed > 0 then sure = false end
        procsSeen = procsSeen + 1
    else
        K = K - 1
        procsSeen = procsSeen + 1
        if K < 0 then K, sure = 0, false end     -- a 4th proc in one deck
    end
    Log(now, "counted", after)
    Changed()
end

local function OnAura()
    local now = GetTime()
    local settled = Settle(now)
    local n, e = ReadStacks()
    if n == nil then
        -- secret stacks: nothing can be counted, not sure until the next fresh deck
        if sure or lastKnown then sure, lastKnown = false, false; Changed() end
        return
    end
    local changed = settled
    if not lastKnown then
        lastKnown = true
        changed = true
    elseif n < last then
        local why
        if now < ascUntil then why = "ascendance"
        elseif UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then why = "dead"
        elseif lastExp > 0 and now >= lastExp - CFG.expireSlack then why = "ran out" end
        -- A spender uses ALL the stacks held (10 at most): the whole old count was
        -- spent, and what is left after the drop (10 to 3) is a refund or a gain in
        -- the same event, which never gives cards back. More than 10 held: 10 are used.
        if not why then Spend(math.min(last, CFG.maxSpend), now) end
        changed = true
    elseif n ~= last then
        changed = true
    end
    last, lastExp = n, (n > 0) and e or 0
    if changed then Changed() end
end

local function Rebase()
    local n, e = ReadStacks()
    if n == nil then
        lastKnown = false
        sure = false
    else
        last, lastExp, lastKnown = n, (n > 0) and e or 0, true
    end
    pend.live = false
end

local function ApplyWorld()
    -- a login or reload long ago is not this bar's start (switched on later)
    if GetTime() - world.t > CFG.worldWindow then world.login, world.reload = false, false end
    if world.login then
        world.login = false
        Forget()
        Fresh(rule == "deck")
    elseif world.reload then
        world.reload = false
        Restore()
    end
end

----------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------

local ev = CreateFrame("Frame")
local EVENTS = { "UNIT_AURA", "UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN", "ENCOUNTER_START",
    "CHALLENGE_MODE_START", "PLAYER_DEAD", "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE" }

local function Handle(event, a, b, c)
    if event == "UNIT_AURA" then
        OnAura()
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        if issecret(a) or a ~= CFG.procSpell then return end
        Settle(GetTime())
        Proc(GetTime())
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if issecret(c) or c ~= CFG.ascendance then return end
        local now = GetTime()
        ascPress, ascUntil = now, now + CFG.ascLength
        pend.live = false
    elseif event == "ENCOUNTER_START" then
        local _, kind = GetInstanceInfo()
        if kind == "raid" and rule == "deck" then Fresh(true); Changed() end
    elseif event == "CHALLENGE_MODE_START" then
        if rule == "deck" then Fresh(true); Changed() end
    elseif event == "PLAYER_DEAD" then
        last, lastExp, pend.live = 0, 0, false
        Changed()
    else
        -- talents changed: whatever dropped is not a spend
        Rebase()
        Changed()
    end
end

ev:SetScript("OnEvent", function(_, event, a, b, c)
    local ok, err = pcall(Handle, event, a, b, c)
    if not ok and NS.Error then NS.Error("DoomWinds " .. tostring(event), err) end
end)

-- The one event that is always watched: how the world was entered, so a bar
-- switched on after it still knows a login from a /reload.
local world_ev = CreateFrame("Frame")
world_ev:RegisterEvent("PLAYER_ENTERING_WORLD")
world_ev:SetScript("OnEvent", function(_, _, isInitialLogin, isReloadingUi)
    world.login, world.reload, world.t = isInitialLogin == true, isReloadingUi == true, GetTime()
    if not active then return end
    local ok, err = pcall(function()
        ApplyWorld()
        Rebase()
        Changed()
    end)
    if not ok and NS.Error then NS.Error("DoomWinds world", err) end
end)

local function Register(on)
    for _, e in ipairs(EVENTS) do
        if not on then
            ev:UnregisterEvent(e)
        elseif e == "UNIT_AURA" or e == "UNIT_SPELLCAST_SUCCEEDED" then
            local okR, errR = pcall(ev.RegisterUnitEvent, ev, e, "player")
            if not okR then NS.Error("DoomWinds register unit event", errR) end    -- (T-639)
        elseif not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(e) then
            local okR, errR = pcall(ev.RegisterEvent, ev, e)
            if not okR then NS.Error("DoomWinds register event", errR) end    -- (T-639)
        end
    end
end

-- The bar is on (Resources.lua R.Layout) or not: events only while it is.
function DW.SetActive(on)
    on = on and true or false
    if on == active then return end
    active = on
    Register(on)
    if on then
        rule = PickRule()
        if not started then
            started = true
            Fresh(false)
        else
            -- switched off for a while: the numbers are kept, not sure any more
            sure = false
        end
        ApplyWorld()
        Rebase()
        Changed()
    else
        pend.live = false
    end
end

function DW.IsActive() return active end

----------------------------------------------------------------------------
-- /ncdm debug
----------------------------------------------------------------------------

-- (T-534) the lines themselves are in Debug/Report.lua (diagnostics part); this gives them the numbers, read only
-- (the ring is the live table; slots 1..ringN were written, the last one at ringPos)
function DW.DebugView()
    return { active = active, rule = rule, sure = sure, toc = toc, totalSpent = totalSpent, totalProcs = totalProcs,
        ring = ring, ringN = ringN, ringPos = ringPos, RING = RING }
end
