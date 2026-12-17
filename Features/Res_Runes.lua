-- Res_Runes: the Death Knight rune bar's feeding code.
-- Owner: Tracker (Features/). Load: core, after Features\Res_DoomBar.lua.
-- Must not: load for another class (the gate at the top), write saved settings.
-- The Death Knight rune bar's feeding code, moved out of Features/Resources.lua (T-536). Only a Death Knight loads this
-- file; any other class stops at the gate (a nil class loads it as before). It registers in Resources'
-- R.CLASSRES.runes: Prepare (the rune state colours, from R.Layout), Update(F) (the six runes, with its own 0.05 s
-- ticker while one recharges). R.UpdateClass calls through that table; a missing entry is "not this class".
-- R.RuneColours stays a public name (the options sample reads it nil-safely).
local ADDON, NS = ...
do
    local _, class = UnitClass("player")
    if class and class ~= "DEATHKNIGHT" then return end
end

local R = NS.Resources
if not (R and R.ClassResParts) then return end
local RP = R.ClassResParts()
local DB, PT, Plain, ClassColor, PointCfg, ColorOf = RP.DB, RP.PT, RP.Plain, RP.ClassColor, RP.PointCfg, RP.ColorOf

-- the rune state colours { ready, recharging, soonest } (each nil: the usual look), or nil
function R.RuneColours()
    local pc = PointCfg("Runes")
    local rn = pc and pc.runes
    if type(rn) ~= "table" or rn.on ~= true then return nil end
    local out = {}
    for _, k in ipairs({ "ready", "recharging", "soonest" }) do
        if type(rn[k]) == "table" then out[k] = ColorOf(rn[k], 1) end
    end
    return out
end

local runeTicker
-- T-389: the six entries and their order are file-level and refilled in place (UpdateRunes runs
-- on every rune event and every 0.05 s while one recharges); the rune state colours are worked
-- out by R.Layout (every settings change comes through it), not per call
local runeEntries, runeOrder = {}, {}
for i = 1, 6 do runeEntries[i] = { left = 0 } end
local runeCols

local function UpdateRunes(F)
    local s, now = DB(), GetTime()
    local r, g, b = ClassColor(PT.Runes)
    if not s.class.colorByType then r, g, b = unpack(s.class.color) end
    -- ready runes first, then the soonest back (as the game's own rune bar)
    local order, recharging = runeOrder, false
    for i = 1, 6 do
        local start, dur, ready = GetRuneCooldown(i)
        local e = runeEntries[i]
        e.start, e.dur, e.ready = start, dur, ready
        if Plain(start) and Plain(dur) and Plain(ready) then
            e.left = ready and 0 or (start + dur - now)
        else
            e.left = 0
        end
        order[i] = e
    end
    -- insertion sort by time left (e.left is always a plain number; ties keep the rune order)
    for i = 2, 6 do
        local e = order[i]
        local j = i - 1
        while j >= 1 and order[j].left > e.left do
            order[j + 1] = order[j]
            j = j - 1
        end
        order[j + 1] = e
    end
    -- colours by state (T-210): ready / recharging / the soonest one back
    local rc = runeCols
    local soonestDone = false
    for i = 1, 6 do
        local seg, e = F.segs[i], order[i]
        if seg then
            local sb = seg.sb
            if not Plain(e.start) or not Plain(e.ready) or e.ready or e.left <= 0 then
                sb:SetMinMaxValues(0, 1)
                sb:SetValue(1)
                local c = rc and rc.ready
                if c then sb:SetStatusBarColor(c[1], c[2], c[3], c[4]) else sb:SetStatusBarColor(r, g, b, 1) end
            else
                recharging = true
                sb:SetMinMaxValues(e.start, e.start + e.dur)
                sb:SetValue(now)
                local c = rc and ((not soonestDone and rc.soonest) or rc.recharging)
                soonestDone = true
                if c then sb:SetStatusBarColor(c[1], c[2], c[3], c[4])
                else sb:SetStatusBarColor(r * 0.55, g * 0.55, b * 0.55, 1) end
            end
        end
    end
    -- ready runes: counted only when the game tells them plainly
    local ready = 0
    for _, e in ipairs(order) do
        if Plain(e.ready) and e.ready then ready = ready + 1 end
    end
    if F.text:IsShown() then F.text:SetText(ready) end
    return recharging
end

-- R.UpdateClass for the rune resource: one pass now, and the ticker while a rune recharges
local function Update(F)
    local busy = UpdateRunes(F)
    if busy and not runeTicker then
        runeTicker = C_Timer.NewTicker(0.05, function()
            -- (T-639) a throwing body is counted once and stops the ticker (it would throw every 0.05 s otherwise);
            -- the next rune event starts a new one through Update
            local ok, again = true, false
            if F.anchor:IsShown() then ok, again = pcall(UpdateRunes, F) end
            if not ok then NS.Error("runes tick", again) end
            if not (ok and again) then
                runeTicker:Cancel()
                runeTicker = nil
            end
        end)
    end
end

R.CLASSRES.runes = {
    Update = Update,
    Prepare = function() runeCols = R.RuneColours() end,      -- T-389: read by UpdateRunes
}
