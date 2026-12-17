-- Res_Salvo: the Arcane Salvo bar (Arcane Mage).
-- Owner: Tracker (Features/). Load: core, after Features\Res_Runes.lua.
-- Must not: load for another class (the gate at the top), compare a secret value, write saved settings.
-- The Arcane Salvo bar (Arcane Mage), moved out of Features/Resources.lua (T-536). Only a mage loads this file; any
-- other class stops at the gate (a nil class loads it as before). It registers in Resources' R.CLASSRES.salvo:
-- Layout (the slot's entry, out of combat from R.Layout) and DebugView (what /ncdm debug prints). Resources calls
-- through that table and treats a missing entry as "not this class". R.SalvoMax / R.SalvoText stay as public names
-- (the options read them nil-safely).
local ADDON, NS = ...
do
    local _, class = UnitClass("player")
    if class and class ~= "MAGE" then return end
end

local R = NS.Resources
if not (R and R.ClassResParts) then return end
local RP = R.ClassResParts()
local SMOOTH, TextOffset, ColorOf, tintEntries = RP.SMOOTH, RP.TextOffset, RP.ColorOf, RP.tintEntries
local issecret = issecretvalue or function() return false end

----------------------------------------------------------------------------
-- The Arcane Salvo bar (T-252), Arcane Mage: the stacks of the buff 1242974 as one smooth bar.
-- Nothing is read in Lua: the stack count may be secret in combat. The aura container shows
-- ONE slot (Container/Overlays.lua kind "salvo", the entry is made by BuildSalvo below) while the buff
-- is up, with our own StatusBar in it that the game fills from the stacks (SetApplicationBar,
-- window 0 .. max) and the count text (SetApplicationCount). So the bar behaves the same
-- whether the aura is plain or secret: the game draws it, Lua never sees the number.
-- The maximum is the only number Lua needs (the window, " / max"): a plain answer of
-- C_Spell.GetSpellMaxCumulativeAuraApplications, read out of combat only, the last plain one
-- kept, 30 when none was ever read. The slot is configured out of combat only (the entry is
-- published through PublishTints; the container waits for the end of combat when locked).
----------------------------------------------------------------------------
local SALVO_ID = 1242974
local SALVO_FALLBACK = 30
local salvoMax          -- the last plain maximum
local salvoSrc = "none" -- what the cached maximum came from ("plain" read, or "none" yet)

-- the maximum in use: refreshed when asked out of combat (login, layout, talent / spec /
-- equipment events all come through R.Layout); in combat the cache answers
function R.SalvoMax()
    if not InCombatLockdown() and C_Spell and C_Spell.GetSpellMaxCumulativeAuraApplications then
        local ok, m = pcall(C_Spell.GetSpellMaxCumulativeAuraApplications, SALVO_ID)
        if ok and not issecret(m) and type(m) == "number" and m >= 1 then
            salvoMax, salvoSrc = math.floor(m), "plain"
        end
    end
    return salvoMax or SALVO_FALLBACK
end

-- the text of the bar for a PLAIN count (the sample): cfg.text "full" ("12 / 25"), "value" ("12"),
-- "none" ("")
function R.SalvoText(cfg, value, max)
    local t = cfg and cfg.text
    if t == "none" then return "" end
    if t == "value" then return tostring(value) end
    return tostring(value) .. " / " .. tostring(max)
end

-- The slot's entry for the bar F (out of combat, from R.Layout): one entry object kept for
-- the life of the bar (the slot links to it), its fields brought up to date.
local function BuildSalvo(F, c, s, shown)
    local old = tintEntries.salvo and tintEntries.salvo[1]
    local e = old or { kind = "salvo", unit = "player", mine = false, key = "salvo", ids = { SALVO_ID } }
    local max = R.SalvoMax()
    local text = (c.text == "value" or c.text == "none") and c.text or "full"
    local tdx, tdy = TextOffset(c)
    local col = ColorOf(c.color, 1)
    e.anchor, e.fills = F.anchor, { F.bar.sb }
    e.color, e.prio, e.count, e.shown = col, 1, 1, shown
    e.max, e.ease = max, (s.smooth and SMOOTH) and true or false
    e.text, e.textPos, e.tdx, e.tdy = text, c.textPos or "CENTER", tdx, tdy
    -- everything the slot's look depends on that PublishTints does not already see
    e.csig = ("%d|%s|%s|%s|%.1f|%.1f|%s|%s|%s|%s"):format(max, tostring(e.ease), text, e.textPos, tdx, tdy,
        tostring(R.TextureOf("salvo")), tostring(s.font), tostring(s.fontSize), tostring(s.outline))
    -- the bar's own fill stays empty: the slot's bar draws over it while the buff is up
    F.bar.sb:SetMinMaxValues(0, 1)
    F.bar.sb:SetValue(0)
    F.text:SetText("")
    tintEntries.salvo = { e }
end

-- the registration: Layout is called by R.Layout inside a pcall; DebugView is read by Debug/Report.lua
R.CLASSRES.salvo = {
    Layout = BuildSalvo,
    DebugView = function() return { id = SALVO_ID, fallback = SALVO_FALLBACK, max = salvoMax, src = salvoSrc } end,
}
