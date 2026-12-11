-- Dominion of Argus tracker (Demonology warlock): counts the demons that come
-- through the Tyrant's portal, from the player's own casts and our own clock, and
-- keeps the numbers for the Dominion of Argus bar (Resources.lua). Counting only,
-- no frames. Same shape as DoomWinds.lua.
--
-- The rule (12.1.7 and 12.2 the same; not yet checked in the game, so every
-- number is in CFG below): Summon Demonic Tyrant opens a portal for 15 s, +5 s per
-- point of talent 1276190 (0 to 2). While it is open every 2nd cast of Hand of
-- Gul'dan or Ruination brings one demon for 10 s, +4 s with talent 1276222. The
-- last cast of an odd number is lost with the portal.
--
-- What is read, and why it is safe:
--   UNIT_SPELLCAST_SUCCEEDED (player): the spell ID of our own casts is plain; it
--     is asked issecretvalue first, a secret ID means "not sure", no error.
--   The portal buff and the demons are never read (they are secret / have no slot):
--   the end times are our own clock.
-- No aura read, no hook, nothing protected is called. One C_Timer (a plain Lua
-- function) for the next thing that ends; no polling.
local ADDON, NS = ...

local D = {}
NS.Dominion = D

local issecret = issecretvalue or function() return false end

local CFG = {
    spec = 2,                                       -- Demonology
    talent = 1276163, portalTalent = 1276190, demonTalent = 1276222,
    tyrant = 265187,
    hands = { [105174] = true, [434635] = true },   -- Hand of Gul'dan, Ruination
    portal = 15, portalPerRank = 5, portalMaxRanks = 2,
    demon = 10, demonBonus = 4,                     -- the bonus with talent 1276222
    casts = 2,                                      -- casts per demon
    counterStart = 0,                               -- the counter after the Tyrant
    max = 5,                                        -- segments of the bar
    pool = 16,                                      -- demons remembered at once
    edge = 0.3,                                     -- a cast this close to the portal's end is "not sure"
    worldWindow = 20,                               -- seconds a login / reload still counts as this bar's start
    -- for /mab debug only: whether these are seen at all
    summons = { [1276182] = true, [1276283] = true, [1282501] = true, [1282502] = true },
}
CFG.maxLife = CFG.portal + CFG.portalPerRank * CFG.portalMaxRanks + CFG.demon + CFG.demonBonus
D.CFG = CFG

----------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------

local active, started = false, false
local portalStart, portalLen, portalEnd = nil, nil, nil
local lastPortalEnd = nil
local counter, handN = 0, 0
local nd = 0
-- demons summoned since the last Tyrant (a new Tyrant starts it at the number still
-- out); kept after the portal closes, until the last demon has left
local total = 0
local pool = {}
for i = 1, CFG.pool do pool[i] = { start = 0, len = 0, endt = 0 } end
local sure, unsureUntil = true, nil
local lastTyrant = nil
local armedAt = nil
local extrasOn = false
local world = { login = false, reload = false, t = -1000 }
local view = { demons = pool, number = 0, total = 0, pair = 0, portalStart = nil, portalLen = nil, sure = true, max = CFG.max }

-- room for a whole Tyrant portal (25 s: each Hand, each demon expected and ended)
local RING = 60
-- the checking events (cooldown, totem) log once per id within SEEN_GAP seconds
local SEEN_GAP = 0.5
local seenCd, seenTotem = {}, {}
local ring, ringN, ringPos = {}, 0, 0
for i = 1, RING do ring[i] = { t = 0, since = nil, kind = "", a = nil, b = nil } end

local function Log(now, kind, a, b)
    ringPos = ringPos % RING + 1
    local r = ring[ringPos]
    r.t, r.since, r.kind, r.a, r.b = now, lastTyrant and (now - lastTyrant) or nil, kind, a, b
    if ringN < RING then ringN = ringN + 1 end
end

local function Rank(id)
    local T = NS.Talents
    return (T and T.Rank and T.Rank(id)) or 0
end

-- portal and demon lengths from the talent ranks now
local function Lengths()
    local pr = math.min(Rank(CFG.portalTalent), CFG.portalMaxRanks)
    local dl = CFG.demon + (Rank(CFG.demonTalent) > 0 and CFG.demonBonus or 0)
    return CFG.portal + CFG.portalPerRank * pr, dl
end

----------------------------------------------------------------------------
-- What the player has
----------------------------------------------------------------------------

-- Warlock, Demonology, with any of the three talents (one apex node).
function D.Available()
    local ok, res = pcall(function()
        local _, class = UnitClass("player")
        if class ~= "WARLOCK" then return false end
        local SI = C_SpecializationInfo
        local spec = SI and SI.GetSpecialization and SI.GetSpecialization()
        if spec == nil and GetSpecialization then spec = GetSpecialization() end
        if spec ~= CFG.spec then return false end
        return Rank(CFG.talent) > 0 or Rank(CFG.portalTalent) > 0 or Rank(CFG.demonTalent) > 0
    end)
    return ok and res == true
end

----------------------------------------------------------------------------
-- The numbers for the bar
----------------------------------------------------------------------------

-- One reused table; demons[1..number] are { start, len, endt }, the first to
-- leave first. portalStart / portalLen are nil while the portal is closed.
-- total: the demons summoned since the last Tyrant (never below number).
function D.Get()
    local v = view
    v.number, v.total, v.pair, v.sure = nd, total, counter > 0 and 1 or 0, sure
    v.portalStart, v.portalLen = portalStart, portalLen
    return v
end

----------------------------------------------------------------------------
-- Saving (a /reload only)
----------------------------------------------------------------------------

local function Save()
    local acct, key = NS.acct, NS.charKey
    if not (acct and key) then return end
    -- before the world is entered the saved numbers of a /reload are still to be read
    if world.t == -1000 then return end
    local all = acct.dominion
    if type(all) ~= "table" then all = {}; acct.dominion = all end
    local t = all[key]
    if type(t) ~= "table" then t = {}; all[key] = t end
    -- (a record may hold only the check log, see Forget)
    if type(t.ds) ~= "table" then t.ds = {} end
    if type(t.dl) ~= "table" then t.dl = {} end
    t.at = GetTime()
    t.portalStart, t.portalLen, t.counter, t.nd, t.sure = portalStart, portalLen, counter, nd, sure
    t.total = total
    for i = 1, nd do t.ds[i], t.dl[i] = pool[i].start, pool[i].len end
end

-- T-133 check: remove before the release -- Forget keeps the last check log
local function Forget()
    local all = NS.acct and NS.acct.dominion
    if type(all) == "table" and NS.charKey then
        local old = all[NS.charKey]
        local log = type(old) == "table" and old.log or nil
        all[NS.charKey] = log and { log = log } or nil
    end
end

local function Num(v, lo, hi)
    return type(v) == "number" and v == v and v >= lo and v <= hi
end

----------------------------------------------------------------------------
-- Counting
----------------------------------------------------------------------------

local function ExtrasOn(on)
    if on == extrasOn then return end
    extrasOn = on
    D.SetExtras(on)
end

local function Clear()
    portalStart, portalLen, portalEnd, lastPortalEnd = nil, nil, nil, nil
    counter, nd, total = 0, 0, 0
    sure, unsureUntil = true, nil
    ExtrasOn(false)
end

-- not sure until everything that could be out is gone
local function Unsure(now)
    sure = false
    local u = (portalEnd or now) + CFG.demon + CFG.demonBonus
    if not unsureUntil or u > unsureUntil then unsureUntil = u end
end

local function RemoveDemon(i)
    for j = i, nd - 1 do
        local a, b = pool[j], pool[j + 1]
        a.start, a.len, a.endt = b.start, b.len, b.endt
    end
    nd = nd - 1
end

-- what has run out by now; true when something changed
local function Process(now)
    local changed = false
    local i = 1
    while i <= nd do
        if pool[i].endt <= now then
            RemoveDemon(i)
            Log(now, "demon ended (our clock)")
            changed = true
        else
            i = i + 1
        end
    end
    if portalEnd and now >= portalEnd then
        lastPortalEnd = portalEnd
        portalStart, portalLen, portalEnd, counter = nil, nil, nil, 0
        Log(now, "portal ended (our clock)")
        ExtrasOn(false)
        changed = true
    end
    if unsureUntil and now >= unsureUntil and not portalEnd then
        unsureUntil, sure = nil, true
        changed = true
    end
    -- the last demon has gone and no portal is open: the count starts over
    if nd == 0 and not portalEnd and total ~= 0 then
        total = 0
        changed = true
    end
    return changed
end

local function AddDemon(now, len)
    if nd >= CFG.pool then RemoveDemon(1) end
    nd = nd + 1
    total = total + 1
    local e = pool[nd]
    e.start, e.len, e.endt = now, len, now + len
end

-- the next thing that ends: one timer, a plain Lua function
local OnTimer
local function Schedule()
    local nxt
    if portalEnd then nxt = portalEnd end
    for i = 1, nd do
        local e = pool[i].endt
        if not nxt or e < nxt then nxt = e end
    end
    if unsureUntil and (not nxt or unsureUntil < nxt) and not portalEnd then nxt = unsureUntil end
    if not nxt then return end
    if armedAt and armedAt <= nxt + 0.01 and armedAt > GetTime() then return end
    armedAt = nxt
    C_Timer.After(math.max(0.05, nxt - GetTime() + 0.05), OnTimer)
end

local function Changed()
    Save()
    Schedule()
    local R = NS.Resources
    if R and R.UpdateDominion then R.UpdateDominion() end
end

OnTimer = function()
    local ok, err = pcall(function()
        local now = GetTime()
        if armedAt and now >= armedAt - 0.05 then armedAt = nil end
        Process(now)
        Changed()
    end)
    if not ok and NS.Error then NS.Error("Dominion timer", err) end
end

local function Cast(spellID, now)
    Process(now)
    if spellID == CFG.tyrant then
        local pl = Lengths()
        portalStart, portalLen, portalEnd = now, pl, now + pl
        counter, handN = CFG.counterStart, 0
        total = nd                      -- the demons still out count again
        sure, unsureUntil = true, nil
        lastTyrant = now
        ExtrasOn(true)
        Log(now, "Tyrant")
    elseif CFG.hands[spellID] then
        if portalEnd then
            if portalEnd - now <= CFG.edge then Unsure(now) end
            counter = counter + 1
            handN = handN + 1
            Log(now, "Hand", handN, counter)
            if counter >= CFG.casts then
                local _, dl = Lengths()
                AddDemon(now, dl)
                counter = 0
                Log(now, "demon expected", nd)
            end
        else
            if lastPortalEnd and now - lastPortalEnd <= CFG.edge then Unsure(now) end
        end
    elseif CFG.summons[spellID] then
        Log(now, "summon spell seen (cast)", spellID)
    else
        return false
    end
    return true
end

-- A /reload: the numbers come back; casts during it were not seen, so a portal
-- or demons still out are "not sure".
local function Restore()
    local all = NS.acct and NS.acct.dominion
    local t = type(all) == "table" and NS.charKey and all[NS.charKey]
    if type(t) ~= "table" then return end
    local now = GetTime()
    -- GetTime runs on over a /reload, not over a client restart: older than the
    -- longest life, or from the future, is not ours
    if not Num(t.at, 0, now) or now - t.at > CFG.maxLife then return end
    if not (Num(t.nd, 0, CFG.pool) and type(t.ds) == "table" and type(t.dl) == "table") then return end
    for i = 1, t.nd do
        if not (Num(t.ds[i], 0, now) and Num(t.dl[i], 1, 60)) then return end
    end
    if t.portalStart ~= nil and not (Num(t.portalStart, 0, now) and Num(t.portalLen, 1, 60)) then return end
    if not Num(t.counter, 0, 10) then return end
    Clear()
    nd = t.nd
    -- an older save has no total: the demons out
    total = Num(t.total, 0, 100000) and math.floor(t.total) or nd
    if total < nd then total = nd end
    for i = 1, nd do
        local e = pool[i]
        e.start, e.len, e.endt = t.ds[i], t.dl[i], t.ds[i] + t.dl[i]
    end
    if t.portalStart then
        portalStart, portalLen, portalEnd = t.portalStart, t.portalLen, t.portalStart + t.portalLen
        counter = t.counter
        ExtrasOn(true)
    end
    Process(now)
    if portalEnd or nd > 0 then Unsure(now) end
end

local function ApplyWorld()
    if GetTime() - world.t > CFG.worldWindow then world.login, world.reload = false, false end
    if world.login then
        world.login = false
        Forget()
        Clear()
    elseif world.reload then
        world.reload = false
        Restore()
    end
end

----------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------

local ev = CreateFrame("Frame")
local EVENTS = { "UNIT_SPELLCAST_SUCCEEDED", "ENCOUNTER_START", "CHALLENGE_MODE_START", "PLAYER_DEAD",
    "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "PLAYER_SPECIALIZATION_CHANGED" }

local function Handle(event, a, b, c)
    local now = GetTime()
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if issecret(c) then
            Log(now, "spell ID hidden")
            Unsure(now)
            Changed()
            return
        end
        if Cast(c, now) then Changed() end
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        if issecret(a) or not CFG.summons[a] then return end
        if seenCd[a] and now - seenCd[a] < SEEN_GAP then return end
        seenCd[a] = now
        Log(now, "summon spell seen (cooldown)", a)
    elseif event == "PLAYER_TOTEM_UPDATE" then
        if issecret(a) then return end
        if type(a) == "number" then
            if seenTotem[a] and now - seenTotem[a] < SEEN_GAP then return end
            seenTotem[a] = now
        end
        Log(now, "totem slot", a)
    elseif event == "ENCOUNTER_START" or event == "CHALLENGE_MODE_START" then
        if event == "ENCOUNTER_START" then
            local _, kind = GetInstanceInfo()
            if kind ~= "raid" then return end
        end
        -- the portal closes (the buff is removed), the demons stay
        Process(now)
        portalStart, portalLen, portalEnd, counter = nil, nil, nil, 0
        ExtrasOn(false)
        Log(now, event == "ENCOUNTER_START" and "raid boss: portal closed" or "Mythic+ start: portal closed")
        Changed()
    elseif event == "PLAYER_DEAD" then
        Clear()
        Log(now, "death: cleared")
        Changed()
    else
        -- talent or spec change
        Clear()
        Log(now, "talents changed: cleared")
        Changed()
    end
end

ev:SetScript("OnEvent", function(_, event, a, b, c)
    local ok, err = pcall(Handle, event, a, b, c)
    if not ok and NS.Error then NS.Error("Dominion " .. tostring(event), err) end
end)

-- the checking-only events, only while a portal is open
function D.SetExtras(on)
    if not active then return end
    for _, e in ipairs({ "SPELL_UPDATE_COOLDOWN", "PLAYER_TOTEM_UPDATE" }) do
        if on then
            if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(e) then
                pcall(ev.RegisterEvent, ev, e)
            end
        else
            ev:UnregisterEvent(e)
        end
    end
end

-- The one event always watched: how the world was entered (a login or a /reload).
local world_ev = CreateFrame("Frame")
world_ev:RegisterEvent("PLAYER_ENTERING_WORLD")
world_ev:RegisterEvent("PLAYER_LOGOUT")           -- T-133 check: remove before the release
world_ev:SetScript("OnEvent", function(_, event, isInitialLogin, isReloadingUi)
    if event == "PLAYER_LOGOUT" then
        -- T-133 check: remove before the release. The /mab debug list as plain
        -- strings in MyAuraBarsDB.dominion[key].log (at most 60, replacing the last
        -- one); an empty list never overwrites it, it must survive a login
        local ok, err = pcall(D.SaveCheckLog)
        if not ok and NS.Error then NS.Error("Dominion log", err) end
        return
    end
    world.login, world.reload, world.t = isInitialLogin == true, isReloadingUi == true, GetTime()
    if not active then return end
    local ok, err = pcall(function()
        ApplyWorld()
        Changed()
    end)
    if not ok and NS.Error then NS.Error("Dominion world", err) end
end)

local function Register(on)
    for _, e in ipairs(EVENTS) do
        if not on then
            ev:UnregisterEvent(e)
        elseif e == "UNIT_SPELLCAST_SUCCEEDED" or e == "PLAYER_SPECIALIZATION_CHANGED" then
            pcall(ev.RegisterUnitEvent, ev, e, "player")
        elseif not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(e) then
            pcall(ev.RegisterEvent, ev, e)
        end
    end
    if not on then
        ev:UnregisterEvent("SPELL_UPDATE_COOLDOWN")
        ev:UnregisterEvent("PLAYER_TOTEM_UPDATE")
    end
end

-- The bar is on (Resources.lua R.Layout) or not: events only while it is.
function D.SetActive(on)
    on = on and true or false
    if on == active then return end
    active = on
    Register(on)
    if on then
        extrasOn = false
        Clear()
        started = true
        -- switched on in a fight: a portal may be open, we did not see it
        if InCombatLockdown() then
            local now = GetTime()
            sure, unsureUntil = false, now + CFG.maxLife
        end
        ApplyWorld()
        Changed()
    else
        extrasOn = false
    end
end

function D.IsActive() return active end

----------------------------------------------------------------------------
-- /mab debug
----------------------------------------------------------------------------

function D.DebugLines(P)
    if not active then return end
    local pl, dl = Lengths()
    local now = GetTime()
    P(("Dominion of Argus: talent ranks %d / %d / %d, portal %d s, demon %d s, %s, demons %d, summoned %d, counter %d, portal %s"):format(
        Rank(CFG.talent), Rank(CFG.portalTalent), Rank(CFG.demonTalent), pl, dl, sure and "sure" or "not sure", nd, total, counter,
        portalEnd and ("%.1f s left"):format(portalEnd - now) or "closed"))
    for i = ringN, 1, -1 do
        local r = ring[(ringPos - i) % RING + 1]
        local what = r.kind
        if r.kind == "Hand" then what = ("Hand %d (%d of %d)"):format(r.a, r.b, CFG.casts)
        elseif r.a then what = what .. " " .. tostring(r.a) end
        P(("  %s s after the Tyrant: %s"):format(r.since and ("%.1f"):format(r.since) or "-", what))
    end
end

-- T-133 check: remove before the release. Called on PLAYER_LOGOUT (also a /reload).
function D.SaveCheckLog()
    -- no Tyrant seen in this session: the list is only talent changes, deaths...
    -- and must not replace the log of a real test
    if not active or ringN == 0 or lastTyrant == nil then return end
    local acct, key = NS.acct, NS.charKey
    if not (acct and key) then return end
    local lines = {}
    D.DebugLines(function(s) lines[#lines + 1] = tostring(s) end)
    -- at most 60: the header, then the newest events
    while #lines > 60 do table.remove(lines, 2) end
    local all = acct.dominion
    if type(all) ~= "table" then all = {}; acct.dominion = all end
    local t = all[key]
    if type(t) ~= "table" then t = {}; all[key] = t end
    t.log = lines
end
