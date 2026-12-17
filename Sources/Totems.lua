-- Totems: the "totem" source, for spells that summon a guardian the game counts as a totem.
-- Owner: Tracker (Sources/). Load: core, after Sources\Cooldowns.lua.
-- Must not: recognise a slot by reading its spell in combat (secret), write saved settings other than the learnt totemDur.
-- Totems: the "totem" source, for spells that summon a guardian the game
-- counts as a totem (Summon Demonic Tyrant, Call Dreadstalkers...).
--
-- In combat a totem slot's spell is secret (GetTotemInfo is
-- SecretWhenTotemSlotSecret), so a slot can't be recognised by reading it.
-- Instead a slot is claimed by the summon that just happened: when one of
-- our tracked spells is cast (its cast event, if readable, or its cooldown
-- starting — isActive is never secret) and a totem slot fills within a
-- second (PLAYER_TOTEM_UPDATE's slot number is plain), that slot is that
-- spell's. A later update of the slot with no fresh cast means it ended.
-- The bar's timer is the slot's duration object; when the game won't hand
-- that to addon code, the cast time and the summon's length (learnt the
-- first time it can be read, or typed in) stand in.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Cooldowns.lua") end    -- (T-505) per-file load mark

local T = {}
NS.Totems = T

local issecret = issecretvalue or function() return false end
local function Readable(v) return not issecret(v) end

T.bars = {}
T.castAt = {}          -- spellID -> GetTime() of its last cast
T.cdOn = {}            -- spellID -> its cooldown was running (to see it start)
T.pendingSlot = nil    -- { slot, at }: a slot that filled before we saw a cast
local WINDOW = 1.0     -- seconds between a cast and its totem slot
local pendingBuf = {}  -- (T-452) the one table behind T.pendingSlot

-- (T-429) SPELL_UPDATE_COOLDOWN and UNIT_SPELLCAST_SUCCEEDED are registered only while a totem bar exists
-- (the handler ignored them with no bars); SyncEvents is defined with the event frame below
local SyncEvents

function T.Clear()
    for _, b in ipairs(T.bars) do b.totemSlot, b.castUsed = nil, nil end
    wipe(T.bars)
    SyncEvents()
end

function T.Add(bar)
    T.bars[#T.bars + 1] = bar
    SyncEvents()
end

local function Spells(bar) return NS.Cooldowns.Candidates(bar.cfg) end

-- the tracked bar whose spell was cast in the last second, not yet given a slot
local function FreshCast(now)
    for _, bar in ipairs(T.bars) do
        for _, id in ipairs(Spells(bar)) do
            local t = T.castAt[id]
            if t and now - t <= WINDOW and bar.castUsed ~= t then return bar, t end
        end
    end
    return nil
end

-- what the slot can tell plainly (out of combat): start, length, spell
-- (T-452) one table, rewritten by each call (every caller uses the answer at once and drops it before
-- the next call): no table per read. The EMPTY_INFO stands in for "no answer" (never written).
local slotInfo = {}
local EMPTY_INFO = {}
local function SlotInfo(slot)
    local ok, have, _, start, length, _, _, spellID = pcall(GetTotemInfo, slot)
    if not ok then NS.Miss("totem slot") return nil end
    local r = slotInfo
    r.have, r.start, r.length, r.spellID = nil, nil, nil, nil
    if Readable(have) then r.have = have end
    if Readable(start) and type(start) == "number" then r.start = start end
    if Readable(length) and type(length) == "number" and length > 0 then r.length = length end
    if Readable(spellID) and type(spellID) == "number" then r.spellID = spellID end
    return r
end

local function Feed(bar, slot, castTime)
    local info = SlotInfo(slot) or EMPTY_INFO
    if info.length then bar.cfg.totemDur = info.length end     -- learnt for combat
    local start = info.start or castTime
    local length = info.length or bar.cfg.totemDur
    local okD, dur = pcall(GetTotemDuration, slot)
    if not okD then NS.Miss("totem duration") end
    bar:FeedTotem(okD and dur or nil, start, length)
end

function T.Assign(bar, slot, castTime)
    -- a slot belongs to one bar at a time
    for _, b in ipairs(T.bars) do
        if b ~= bar and b.totemSlot == slot then b.totemSlot = nil end
    end
    bar.totemSlot = slot
    bar.castUsed = castTime
    Feed(bar, slot, castTime)
end

function T.SlotUpdate(slot)
    local now = GetTime()
    local bar, t = FreshCast(now)
    if bar then
        T.Assign(bar, slot, t)
        return
    end
    -- no fresh cast: whatever was in this slot is gone (or not ours)
    for _, b in ipairs(T.bars) do
        if b.totemSlot == slot then
            local info = SlotInfo(slot)
            if info and info.have == true then
                Feed(b, slot, b.castUsed or now)        -- still there (plainly): refresh
            else
                b.totemSlot = nil
                b:FeedIdle()
            end
        end
    end
    -- (T-452) one table reused (T.pendingSlot points at it while a slot waits for its cast)
    local p = pendingBuf
    p.slot, p.at = slot, now
    T.pendingSlot = p
end

-- one of our spells was cast (or its cooldown just started)
function T.Cast(spellID, now)
    T.castAt[spellID] = now
    local p = T.pendingSlot
    if p and now - p.at <= WINDOW then
        local bar, t = FreshCast(now)
        if bar then
            T.pendingSlot = nil
            T.Assign(bar, p.slot, t)
        end
    end
end

local function Tracked(spellID)
    for _, bar in ipairs(T.bars) do
        for _, id in ipairs(Spells(bar)) do
            if id == spellID then return true end
        end
    end
    return false
end

-- cooldowns starting stand for casts when the cast event's spell is secret
local function CheckCooldowns()
    local now = GetTime()
    for _, bar in ipairs(T.bars) do
        for _, id in ipairs(Spells(bar)) do
            local ok, info = pcall(C_Spell.GetSpellCooldown, id)
            local active, gcd
            if ok and type(info) == "table" and Readable(info) then
                -- (not "x and v or nil": that turns a false into nil)
                if Readable(info.isActive) then active = info.isActive end
                if Readable(info.isOnGCD) then gcd = info.isOnGCD end
            end
            if active ~= nil then
                local on = active == true and gcd ~= true
                if on and not T.cdOn[id] then T.Cast(id, now) end
                T.cdOn[id] = on
            end
        end
    end
end

-- Out of combat, slots read plainly: give each live slot to its bar (after
-- a reload, or a summon made before the bars were built).
function T.Sync()
    local n = GetNumTotemSlots and GetNumTotemSlots() or 4
    for slot = 1, n do
        local info = SlotInfo(slot)
        if info and info.have == true and info.spellID then
            -- (T-452) the answer table is shared and Assign reads the slot again: keep the two values
            local spellID, started = info.spellID, info.start
            for _, bar in ipairs(T.bars) do
                for _, id in ipairs(Spells(bar)) do
                    if id == spellID or NS.Catalog.SpellName(id) == NS.Catalog.SpellName(spellID) then
                        T.Assign(bar, slot, started or GetTime())
                    end
                end
            end
        end
    end
    -- remember which cooldowns already run, so only new ones count as casts
    for _, bar in ipairs(T.bars) do
        for _, id in ipairs(Spells(bar)) do
            local ok, info = pcall(C_Spell.GetSpellCooldown, id)
            if ok and type(info) == "table" and Readable(info) and Readable(info.isActive) then
                T.cdOn[id] = info.isActive == true and not (Readable(info.isOnGCD) and info.isOnGCD == true)
            end
        end
    end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_TOTEM_UPDATE")
local cdEvents = false
function SyncEvents()
    local want = #T.bars > 0
    if want == cdEvents then return end
    cdEvents = want
    if want then
        ev:RegisterEvent("SPELL_UPDATE_COOLDOWN")
        ev:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    else
        ev:UnregisterEvent("SPELL_UPDATE_COOLDOWN")
        ev:UnregisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    end
end

-- (T-452) SPELL_UPDATE_COOLDOWN (about 18 a second in combat, often several in one frame) only marks the
-- cooldowns dirty; one CheckCooldowns runs on the same frame, after its events and before the draw (a
-- one-frame OnUpdate that removes itself first, as Items does). The cooldown read is the same read; a
-- frame's events share one instead of one each.
local dirty, armed = false, false
local function FlushScript()
    ev:SetScript("OnUpdate", nil)
    armed = false
    T.Flush()
end

function T.Flush()
    if dirty then
        dirty = false
        if #T.bars > 0 then CheckCooldowns() end
    end
end

-- (T-429) the handler is T.OnEvent, looked up at each event, so /ncdm perf can time it (Debug/Probe.lua)
function T.OnEvent(_, event, a1, _, a3)
    if #T.bars == 0 then return end
    if event == "PLAYER_TOTEM_UPDATE" then
        if Readable(a1) and type(a1) == "number" then T.SlotUpdate(a1) end
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        dirty = true
        if not armed then
            armed = true
            ev:SetScript("OnUpdate", FlushScript)
        end
    else
        -- UNIT_SPELLCAST_SUCCEEDED: unit, castGUID, spellID (may be secret)
        if Readable(a3) and type(a3) == "number" and Tracked(a3) then T.Cast(a3, GetTime()) end
    end
end
ev:SetScript("OnEvent", function(...) T.OnEvent(...) end)
