-- Res_Souls: the Soul Fragments bar (Devourer Demon Hunter).
-- Owner: Tracker (Features/). Load: core, after Features\Dominion.lua.
-- Must not: load for another class (the gate below), compare a secret value (issecretvalue first), write saved settings.
-- The Soul Fragments bar (Devourer Demon Hunter), moved out of Features/Resources.lua (T-536).
-- Only a Demon Hunter loads this file: any other class stops at the gate below and the chunk is garbage (a nil class,
-- if UnitClass ever gave none in a main chunk, loads it as before). The block registers itself in Resources'
-- R.CLASSRES.souls (Update, Active, Paint, Text, SOUL_MAX, DebugView); Resources calls through that table and treats a
-- missing entry as "not this class". The public names R.SoulsText / R.UpdateSouls / R.SoulsActive / R.OnSoulsEvent /
-- R.pollFrame stay (Probe, Preview, Samples read them; they are nil for the other classes).
local ADDON, NS = ...
do
    local _, class = UnitClass("player")
    if class and class ~= "DEMONHUNTER" then return end
end

local R = NS.Resources
if not (R and R.ClassResParts) then return end
local RP = R.ClassResParts()
local DB, GREY, SMOOTH = RP.DB, RP.GREY, RP.SMOOTH
local issecret = issecretvalue or function() return false end

----------------------------------------------------------------------------
-- The Soul Fragments bar (Devourer Demon Hunter), as Blizzard's own
-- DemonHunterSoulFragmentsBar.lua / DemonHunterAlternatePower.lua do it:
--   outside Void Metamorphosis (1217607): the stacks of Dark Heart (1225789)
--     over C_Spell.GetSpellMaxCumulativeAuraApplications(1225789) (50, 35 with
--     Soul Glutton); full = Void Metamorphosis can be used
--   in it: the stacks of Silence the Whispers (1227702) over GetCollapsingStarCost()
--     (30); full = Collapsing Star can be cast
-- The IDs come from Constants.UnitPowerSpellIDs when the game has them (the
-- numbers here are the fallback: the addon also runs on 12.1.x).
-- Nothing secret is ever compared or shown: every aura answer and number is asked
-- issecretvalue first. A counter that is secret or can't be read leaves the last
-- known value on the bar, in grey with "?", and says so in /ncdm debug.
----------------------------------------------------------------------------
local UPS = Constants and Constants.UnitPowerSpellIDs or {}
local SOUL_META = UPS.VOID_METAMORPHOSIS_SPELL_ID or 1217607
local SOUL_DARK = UPS.DARK_HEART_SPELL_ID or 1225789
local SOUL_WHISP = UPS.SILENCE_THE_WHISPERS_SPELL_ID or 1227702
local SOUL_MAX, STAR_MAX = 50, 30      -- the last resort when the game doesn't answer

-- text for the bar and the preview. Pure. cfg.text: "full" ("32 / 50"), "value"
-- ("32"), "none" (""); anything else is "full". value, max: plain numbers (max may
-- be nil: then the value alone). sure false: "?" at the end ("32 / 50?").
function R.SoulsText(cfg, value, max, sure)
    local t = cfg and cfg.text
    if t ~= "value" and t ~= "none" then t = "full" end
    if t == "none" then return "" end
    value = value or 0
    local s
    if t == "value" or type(max) ~= "number" or max <= 0 then
        s = tostring(value)
    else
        s = value .. " / " .. max
    end
    return sure and s or (s .. "?")
end

-- what was read last (one table, reused) and what /ncdm debug shows
local soulsState = {
    meta = false, sure = true,
    value = { [false] = 0, [true] = 0 },   -- the last known value, by "in Void Metamorphosis"
    max = { [false] = SOUL_MAX, [true] = STAR_MAX },
    ids = {},                              -- the aura instance IDs of the three auras now
}
local soulsDbg = { metaState = "?", darkState = "?", darkN = nil, whispState = "?", whispN = nil,
    maxDark = nil, maxStar = nil, metaPlain = false, shown = "?", sure = true }
local soulsDirty = false
local soulsEv, soulsOn
-- (T-426) the frame the one-frame souls redraw hangs on (see R.OnSoulsEvent); it is also the frame the
-- Probe lists as the poll's (R.pollFrame). The poll itself is a 30 Hz C_Timer ticker, not a script here.
local poll = CreateFrame("Frame")
R.pollFrame = poll   -- (T-412) read by Debug/Probe.lua

-- the one-frame OnUpdate: redraws the souls bar once, in the frame of the aura event (the OnUpdate
-- runs after the event and before the draw), then removes itself. Nothing runs here between events.
local function SoulsFlush()
    poll:SetScript("OnUpdate", nil)
    if soulsDirty then
        soulsDirty = false
        R.UpdateSouls()
    end
end

-- One aura of the player: "none" (not there), "present" (+ its applications as a
-- plain number, or nil when that is secret), "hidden" (the game hides this aura
-- now: the lookup gave nil, which says nothing) or "unknown" (the call failed or
-- its answer is secret). The aura's instance ID goes to ids when plain.
local function SoulsAura(id, ids)
    local C = C_UnitAuras
    local f = C and C.GetPlayerAuraBySpellID
    ids[id] = nil
    if not f then ids.unclear = true; return "unknown" end
    local ok, a = pcall(f, id)
    if not ok or issecret(a) or (a ~= nil and type(a) ~= "table") then ids.unclear = true; return "unknown" end
    if a == nil then
        -- 12.2 answers the lookup of an aura the game hides with a plain nil (no
        -- error, no secret): "not there" only when the game does not hide it now
        local A = NS.Auras
        if A and A.SpellSecret and A.SpellSecret(id) then ids.unclear = true; return "hidden" end
        return "none"
    end
    local iid = a.auraInstanceID
    if not issecret(iid) and type(iid) == "number" then ids[id] = iid else ids.unclear = true end
    local n = a.applications
    if issecret(n) or type(n) ~= "number" then return "present", nil end
    return "present", n
end

local function PlainNumber(v) return not issecret(v) and type(v) == "number" and v > 0 end

local function SoulsRead()
    local S, D = soulsState, soulsDbg
    local ids = S.ids
    ids.unclear = nil
    local mState = SoulsAura(SOUL_META, ids)
    local dState, dN = SoulsAura(SOUL_DARK, ids)
    local wState, wN = SoulsAura(SOUL_WHISP, ids)
    D.metaState, D.darkState, D.darkN, D.whispState, D.whispN = mState, dState, dN, wState, wN
    -- which of the two: the Void Metamorphosis aura when it can be read plainly,
    -- else the counter that is up (the Whispers first), else the one used last
    local meta = S.meta
    D.metaPlain = mState == "present" or mState == "none"
    if mState == "present" then
        meta = true
    elseif mState == "none" then
        meta = false
    elseif wState == "present" then
        meta = true
    elseif dState == "present" then
        meta = false
    end
    S.meta = meta
    -- the maxima: plain answers are kept, a secret or missing one leaves the last
    local okM, mx = pcall(C_Spell and C_Spell.GetSpellMaxCumulativeAuraApplications or error, SOUL_DARK)
    D.maxDark = okM and PlainNumber(mx) and mx or nil
    if D.maxDark then S.max[false] = D.maxDark end
    local okS, sx = pcall(GetCollapsingStarCost or error)
    D.maxStar = okS and PlainNumber(sx) and sx or nil
    if D.maxStar then S.max[true] = D.maxStar end
    -- the value of the counter in use
    local state, n = dState, dN
    if meta then state, n = wState, wN end
    local sure = true
    if state == "none" then
        S.value[meta] = 0
    elseif state == "present" and n then
        S.value[meta] = n
    else
        sure = false          -- secret or unreadable: the last known value stays
    end
    S.sure = sure
    D.sure, D.shown = sure, meta and "Silence the Whispers" or "Dark Heart"
    return S
end

-- (T-516) one list of instance IDs of the payload (updated or removed): true when it may name one of the
-- three auras (a secret list or ID says yes). A missing list (nil / false) names none. Was a loop over a
-- table made per event; the same tests in the same order.
local function SoulsListHits(list, ids)
    if not list then return false end
    if issecret(list) then return true end
    for i = 1, #list do
        local iid = list[i]
        if issecret(iid) then return true end
        if iid == ids[SOUL_META] or iid == ids[SOUL_DARK] or iid == ids[SOUL_WHISP] then return true end
    end
    return false
end

-- Is this UNIT_AURA worth a redraw? Anything unclear says yes; only a plain
-- update that names other auras only is skipped.
local function SoulsConcerns(info)
    if info == nil or issecret(info) or type(info) ~= "table" then return true end
    local full = info.isFullUpdate
    if issecret(full) or full == true then return true end
    local ids = soulsState.ids
    if ids.unclear then return true end
    local added = info.addedAuras
    if added ~= nil then
        if issecret(added) then return true end
        for i = 1, #added do
            local a = added[i]
            if issecret(a) or type(a) ~= "table" then return true end
            local sid = a.spellId
            if issecret(sid) or sid == SOUL_META or sid == SOUL_DARK or sid == SOUL_WHISP then return true end
        end
    end
    -- (T-516) the two lists in the old order (updated, then removed), no table per event
    local updated, removed = info.updatedAuraInstanceIDs or false, info.removedAuraInstanceIDs or false
    if SoulsListHits(updated, ids) then return true end
    return SoulsListHits(removed, ids)
end

-- Draws the Soul Fragments bar F: val of mx (plain numbers), meta = the Collapsing Star
-- counter, sure = the value is known. Shared with the options sample.
local function PaintSouls(F, cfg, val, mx, meta, sure, smooth)
    local sb = F.bar.sb
    sb:SetMinMaxValues(0, mx)
    if smooth and SMOOTH then sb:SetValue(val, SMOOTH) else sb:SetValue(val) end
    local c
    if not sure then
        c = GREY
    elseif val >= mx then
        c = cfg.colorReady
    elseif meta then
        c = cfg.colorStar
    else
        c = cfg.color
    end
    sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
    F.text:SetText(R.SoulsText(cfg, val, mx, sure))
end

function R.UpdateSouls()
    local F = R.frames.souls
    if not (F and F.bar and F.anchor:IsShown()) then return end
    local cfg = DB().souls
    local S = SoulsRead()
    local meta = S.meta
    PaintSouls(F, cfg, S.value[meta], S.max[meta], meta, S.sure, DB().smooth)
end

-- UNIT_AURA of the player, only while the bar is on. (T-426) The handler is R.OnSoulsEvent, looked up
-- at each event, so /ncdm perf can time it (Debug/Probe.lua). A change that concerns the bar arms the
-- one-frame redraw above.
function R.OnSoulsEvent(_, _, _, info)
    local ok, yes = pcall(SoulsConcerns, info)
    if not ok then
        if NS.Error then NS.Error("Soul Fragments aura", yes) end
        yes = true
    end
    if yes and not soulsDirty then
        soulsDirty = true
        poll:SetScript("OnUpdate", SoulsFlush)
    end
end

function R.SoulsActive(on)
    if on then
        if not soulsEv then
            soulsEv = CreateFrame("Frame")
            soulsEv:SetScript("OnEvent", function(...) R.OnSoulsEvent(...) end)
        end
        if not soulsOn then
            soulsOn = true
            soulsEv:RegisterUnitEvent("UNIT_AURA", "player")
        end
    elseif soulsEv and soulsOn then
        soulsOn = nil
        soulsEv:UnregisterEvent("UNIT_AURA")
        soulsDirty = false
    end
end

-- the registration: what Resources calls (R.CLASSRES.souls) and what /ncdm debug reads (Debug/Report.lua)
R.CLASSRES.souls = {
    -- (closures: R.UpdateSouls / R.SoulsActive are looked up at each call, as before, so /ncdm perf can wrap them)
    Update = function() R.UpdateSouls() end, Active = function(on) R.SoulsActive(on) end,
    Paint = PaintSouls, Text = R.SoulsText, SOUL_MAX = SOUL_MAX,
    DebugView = function()
        return { on = soulsOn, dbg = soulsDbg, state = soulsState, meta = SOUL_META, dark = SOUL_DARK, whisp = SOUL_WHISP }
    end,
}
