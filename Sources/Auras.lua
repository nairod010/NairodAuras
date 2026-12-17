-- Auras: the "target" and "player" aura sources read directly with C_UnitAuras, with no Cooldown Manager involved.
-- Owner: Tracker (Sources/). Load: core, after Sources\Mirror.lua.
-- Must not: read auras in combat (out of combat only; combat auras go through Sources/Container/*.lua), compare or index a secret value.
--   "target": your debuff on your target
--   "player": your buff on yourself
-- Looked up by spell ID with C_UnitAuras.GetUnitAuraBySpellID on UNIT_AURA and
-- target changes. The timer comes from C_UnitAuras.GetAuraDuration (a duration
-- object the StatusBar animates by itself, secret or not); when that API is
-- missing, from the aura's plain duration / expiration.
--
-- 12.x limits: out of combat every aura reads. In combat a spell's aura may be
-- secret (C_Secrets.ShouldSpellAuraBeSecret); then the lookup can fail and the
-- bar keeps its last known state until the next readable update.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Mirror.lua") end    -- (T-505) per-file load mark

local A = {}
NS.Auras = A

local issecret = issecretvalue or function() return false end
local function Readable(v) return not issecret(v) end

A.UNITS = { target = true, player = true }
A.bars = { target = {}, player = {} }
A.state = {}   -- bar -> last result: "up" | "down" | "blocked"

local SyncEvents     -- (T-452) defined with the event frame below
function A.Clear()
    wipe(A.bars.target)
    wipe(A.bars.player)
    wipe(A.state)
    SyncEvents()
end

-- Whether the Blizzard aura container can show this spell's debuff on you in
-- combat (only spells the game never hides). true / false, nil = can't tell.
function A.VisibleInCombat(spellID)
    local f = C_Secrets and C_Secrets.GetSpellAuraSecrecy
    local never = (Enum and Enum.SecrecyLevel and Enum.SecrecyLevel.NeverSecret) or 0   -- 0 = never secret
    if not f or type(spellID) ~= "number" then return nil end
    local ok, level = pcall(f, spellID)
    if not ok or issecret(level) then return nil end
    return level == never
end

function A.Add(bar)
    local source = bar.cfg.source
    if source == "selfdebuff" then source = "player" end
    local list = A.bars[source]
    if list then list[#list + 1] = bar end
    SyncEvents()
end

-- Whether a readable aura belongs to the side and caster this bar wants.
-- "selfdebuff" bars watch harmful auras on you, whoever cast them ("Only mine"
-- is off unless set to true); every other player bar wants your helpful auras.
local function OnlyMine(cfg)
    if cfg.source == "selfdebuff" then return cfg.mineOnly == true end
    return cfg.mineOnly ~= false
end

local function Accept(aura, unit, cfg)
    local harmful = aura.isHarmful
    if Readable(harmful) and harmful ~= nil then
        if unit == "target" and harmful == false then return false end
        if unit == "player" then
            if cfg.source == "selfdebuff" then
                if harmful == false then return false end
            elseif harmful == true then
                return false
            end
        end
    end
    if OnlyMine(cfg) then
        local mine = aura.isFromPlayerOrPlayerPet
        if Readable(mine) and mine ~= nil then return mine == true end
        local src = aura.sourceUnit
        return Readable(src) and (src == "player" or src == "pet" or src == "vehicle")
    end
    return true
end

-- Whether the game hides this spell's auras from addons right now.
function A.SpellSecret(id)
    local f = C_Secrets and C_Secrets.ShouldSpellAuraBeSecret
    if not f then return false end
    local ok, v = pcall(f, id)
    return not ok or issecret(v) or v == true
end

-- T-390: lists kept per bar config instead of made on every lookup (weak keys: a deleted bar's
-- config takes its entries with it).
--   singleIDs[cfg] = { cfg.spellID }   the list of a bar that has no spellIDs (checked against spellID)
--   scanCache[cfg] = the want / names ScanOwn matches by, with the IDs and name they were made from
local singleIDs = setmetatable({}, { __mode = "k" })
local scanCache = setmetatable({}, { __mode = "k" })

local function IDList(cfg)
    local l = cfg.spellIDs
    if l then return l end
    local one = singleIDs[cfg]
    if not one or one[1] ~= cfg.spellID then
        one = { cfg.spellID }
        singleIDs[cfg] = one
    end
    return one
end

-- Returns the aura (a table, fields maybe secret), false when it's not there,
-- or nil when the game won't say.
function A.Find(unit, cfg)
    if not UnitExists(unit) then return false end
    local lookup = C_UnitAuras and C_UnitAuras.GetUnitAuraBySpellID
    if not lookup then return nil end
    local blocked, rejected = false, false
    local ids = IDList(cfg)
    for _, id in ipairs(ids) do
        local ok, aura = pcall(lookup, unit, id)
        -- 12.2 answers a secret aura's lookup with a plain nil: no answer at all
        if ok and aura == nil and A.SpellSecret(id) then ok = false end
        if not ok then
            blocked = true
        elseif issecret(aura) then
            blocked = true
        elseif aura ~= nil then
            if type(aura) == "table" then
                -- taken only when it is readably yours (or "Only mine" is off);
                -- anything unsure goes to the scan of your own auras below
                local okA, yes = pcall(Accept, aura, unit, cfg)
                if okA and yes then return aura end
                rejected = true
            end
        end
    end
    -- Not found by ID (someone else's copy came first, the lookup skipped
    -- debuffs, or the debuff's aura ID differs from the ability's): walk our
    -- own auras on the unit, by ID and by name.
    local found = A.ScanOwn(unit, cfg)
    if found then return found end
    -- the lookup answered plainly: its "not there" stands even if the scan can't read
    if blocked then return nil end
    return false
end

-- Remembers an aura ID seen under the bar's spell name, so the next lookup
-- by ID finds it directly (debuff IDs often differ from the ability's ID).
local function Learn(cfg, sid)
    for _, id in ipairs(cfg.spellIDs) do
        if id == sid then return end
    end
    cfg.spellIDs[#cfg.spellIDs + 1] = sid
    scanCache[cfg] = nil      -- the next scan makes its lists again (T-390)
    if A.trace then NS.Print(("learned aura ID %d for %s"):format(sid, tostring(cfg.name))) end
end

-- the names of the bar's IDs and its own name; complete = every ID gave a readable name
-- (an incomplete answer is not kept: the spell data may not be loaded yet)
local function NamesOf(cfg)
    local names, complete = {}, true
    local ids = cfg.spellIDs
    if ids then
        for _, id in ipairs(ids) do
            local ok, n = pcall(C_Spell.GetSpellName, id)
            if ok and Readable(n) and n then names[n] = true else complete = false end
        end
    end
    if cfg.name then names[cfg.name] = true end
    return names, complete
end

-- ScanOwn's want (IDs) and names, from the cache while the bar's IDs and name are what they
-- were made from (a settings change or Learn makes new ones)
local function ScanLists(cfg)
    local ids = cfg.spellIDs
    local n = ids and #ids or 0
    local c = scanCache[cfg]
    if c and c.name == cfg.name and c.n == n then
        local same = true
        for i = 1, n do
            if c.src[i] ~= ids[i] then same = false break end
        end
        if same then return c.want, c.names end
    end
    local want, src = {}, {}
    for i = 1, n do
        want[ids[i]] = true
        src[i] = ids[i]
    end
    local names, complete = NamesOf(cfg)
    scanCache[cfg] = complete and { want = want, names = names, name = cfg.name, n = n, src = src } or nil
    return want, names
end

-- (T-516) Inside one A.Update (one unit, one moment: nothing between two bars can change an aura)
-- every bar that misses its ID lookup walks the same list of the unit's auras, and each
-- GetAuraDataByIndex call hands out a new table. The walk is kept per filter while the Update runs:
-- scanMemo[filter] = the aura tables read so far (1..n, each plain and not nil) and `stop`, how
-- the walk ended past n (STOP_NIL: a failed or secret answer, ScanOwn's nil; STOP_FALSE: the end of
-- the list, its false). A bar goes through what is kept, then asks the game from n + 1 on and keeps
-- what it reads, so no bar asks more than it did before and the answers are the same tables in the
-- same order. Only the fixed filter strings are keys; scanOn / scanUnit say the memo may be used
-- (set by A.Update only). Emptied at the end of each Update, also after an error (A.Update).
local STOP_NIL, STOP_FALSE = 1, 2
local scanOn, scanUnit = false, nil
local scanMemo = {
    ["HARMFUL|PLAYER"] = { n = 0 }, ["HARMFUL"] = { n = 0 },
    ["HELPFUL|PLAYER"] = { n = 0 }, ["HELPFUL"] = { n = 0 },
}
local function ScanWipe()
    for _, m in pairs(scanMemo) do
        for i = 1, m.n do m[i] = nil end
        m.n, m.stop = 0, nil
    end
end

-- Your own auras on the unit, matched by readable spell ID or name. Returns
-- the aura, false when it's not there, nil when the game won't say.
function A.ScanOwn(unit, cfg)
    local byIndex = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not byIndex then return nil end
    local want, names = ScanLists(cfg)
    local harmful = unit ~= "player" or cfg.source == "selfdebuff"
    -- (T-419) the four filters are fixed strings: nothing is joined per scan
    local mine = OnlyMine(cfg)
    local filter
    if harmful then filter = mine and "HARMFUL|PLAYER" or "HARMFUL"
    else filter = mine and "HELPFUL|PLAYER" or "HELPFUL" end
    local m = scanOn and unit == scanUnit and scanMemo[filter] or nil
    for i = 1, 255 do
        local aura
        if m and i <= m.n then
            aura = m[i]                     -- (T-516) read by an earlier bar of this Update
        elseif m and m.stop then
            if m.stop == STOP_FALSE then return false end
            return nil
        else
            local ok
            ok, aura = pcall(byIndex, unit, i, filter)
            if not ok or issecret(aura) then
                if m then m.stop = STOP_NIL end
                return nil
            end
            if aura == nil then
                if m then m.stop = STOP_FALSE end
                return false
            end
            if m then m[i], m.n = aura, i end
        end
        local sid, name = aura.spellId, aura.name
        if issecret(sid) then return nil end
        if want[sid] then return aura end
        if Readable(name) and name and names[name] and type(sid) == "number" then
            Learn(cfg, sid)
            return aura
        end
    end
    return false
end

-- file-level getter: pcall(Get, ...) makes no closure per read (T-390)
local function Get(t, k) return t[k] end

local function Field(aura, key)
    local ok, v = pcall(Get, aura, key)
    if ok then return v end
    return nil
end

local function ShowStacks(bar, unit, aura)
    local n = Field(aura, "applications")
    if Readable(n) and n == nil then
        bar:FeedText("stack", false, "")
        return
    end
    if Readable(n) then
        bar:FeedText("stack", false, (type(n) == "number" and n > 1) and tostring(n) or "")
        return
    end
    -- secret count: let the game format it, hiding a count of 0 or 1
    local iid = Field(aura, "auraInstanceID")
    local fmt = C_UnitAuras.GetAuraApplicationDisplayCount
    if fmt and (issecret(iid) or iid ~= nil) then
        local ok, text = pcall(fmt, unit, iid, 2, 99)
        if ok then
            bar:FeedText("stack", false, text)
            return
        end
    end
    bar:FeedText("stack", true, "%d", n)
end

function A.ApplyAura(bar, unit, aura)
    local iid = Field(aura, "auraInstanceID")
    local done = false
    local getDur = C_UnitAuras.GetAuraDuration
    -- an aura without an end (duration 0) is a full bar, when we can tell
    local plainDur = Field(aura, "duration")
    if Readable(plainDur) and type(plainDur) == "number" and plainDur <= 0 then
        bar:FeedTimes(0, 0)
        done = true
    end
    if not done and getDur and (issecret(iid) or iid ~= nil) then
        local ok, dur = pcall(getDur, unit, iid)
        if ok and (issecret(dur) or dur ~= nil) then
            bar:FeedAuraDuration(dur)
            done = true
        end
    end
    if not done then
        local duration, expires = Field(aura, "duration"), Field(aura, "expirationTime")
        bar:FeedTimes(duration, expires)
    end
    local icon = Field(aura, "icon")
    bar:FeedIcon(icon)
    ShowStacks(bar, unit, aura)
end

function A.UpdateBar(bar, unit)
    local aura = A.Find(unit, bar.cfg)
    if A.trace then
        local what = aura == nil and "BLOCKED (secret or error)" or (aura == false and "not on " .. unit or "FOUND")
        NS.Print(("%.2f %s [%s]: %s"):format(GetTime(), tostring(bar.cfg.name), unit, what))
    end
    if aura == nil then
        A.state[bar] = "blocked"
        return
    end
    if aura == false then
        A.state[bar] = "down"
        bar:FeedIdle()
        return
    end
    A.state[bar] = "up"
    A.ApplyAura(bar, unit, aura)
end

local function UpdateList(list, unit)
    for _, bar in ipairs(list) do A.UpdateBar(bar, unit) end
end

-- (T-516) the walk of the unit's auras is shared by the bars of this one Update (scanMemo above). The memo
-- is on only inside it and emptied on every way out: an error is raised again after the wipe (as
-- D.Layout does), so it still reaches the error handler and never leaves game tables or the flag behind.
function A.Update(unit)
    local list = A.bars[unit]
    if not list then return end
    if scanOn then ScanWipe() end           -- (only if an earlier Update could not finish)
    scanOn, scanUnit = true, unit
    local ok, err = pcall(UpdateList, list, unit)
    scanOn, scanUnit = false, nil
    ScanWipe()
    if not ok then error(err, 0) end
end

function A.UpdateAll()
    A.Update("target")
    A.Update("player")
end

-- A second look shortly after each change: a fresh aura can be announced a
-- moment before every API answers for it. Repeated events share one timer.
A.recheck = {}
local recheckFn = {}     -- (T-419) one function per unit, made once: no closure per UNIT_AURA
local function Recheck(unit)
    if A.recheck[unit] then return end
    A.recheck[unit] = true
    local fn = recheckFn[unit]
    if not fn then
        fn = function()
            A.recheck[unit] = nil
            A.Update(unit)
        end
        recheckFn[unit] = fn
    end
    C_Timer.After(0.15, fn)
end

local ev = CreateFrame("Frame")
-- (T-452) UNIT_AURA and PLAYER_TARGET_CHANGED are registered only while there are bars that read auras
-- (A.bars): with none, every UNIT_AURA (target and player, several a second) only ran the handler's empty
-- test. A.Add / A.Clear call SyncEvents in the rebuild's own frame, and the rebuild runs A.UpdateAll for
-- the new bars, so nothing is missed.
local registered = false
function SyncEvents()
    local want = #A.bars.target > 0 or #A.bars.player > 0
    if want == registered then return end
    registered = want
    if want then
        ev:RegisterUnitEvent("UNIT_AURA", "target", "player")
        ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    else
        ev:UnregisterEvent("UNIT_AURA")
        ev:UnregisterEvent("PLAYER_TARGET_CHANGED")
    end
end
-- (T-409) the handler is A.OnEvent, looked up at each event, so /ncdm perf start can time it (Debug/Probe.lua)
function A.OnEvent(_, event, unit)
    if event == "PLAYER_TARGET_CHANGED" then
        A.Update("target")
        Recheck("target")
    elseif issecret(unit) then
        -- 12.2.0.71330 flags UNIT_AURA as SecretWhenAurasRestricted: the unit token
        -- may arrive secret (it can't index a table). The event is registered for
        -- target and player only, so refresh both.
        A.UpdateAll()
    elseif A.UNITS[unit] and #A.bars[unit] > 0 then
        A.Update(unit)
        Recheck(unit)
    end
end
ev:SetScript("OnEvent", function(...) A.OnEvent(...) end)
