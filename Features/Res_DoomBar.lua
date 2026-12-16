-- Res_DoomBar: the Doom Winds bar's drawing code (Enhancement shaman).
-- Owner: Tracker (Features/). Load: core, after Features\Res_Souls.lua.
-- Must not: load for another class (the gate at the top), write saved settings.
-- The Doom Winds bar's drawing code (Enhancement shaman), moved out of Features/Resources.lua (T-536). The tracker
-- itself is Features/DoomWinds.lua (gated the same way). Only a shaman loads this file; any other class stops at the
-- gate (a nil class loads it as before). It registers in Resources' R.CLASSRES.doomwinds: Build (the bar's own parts),
-- LayoutBar (marks and lines), Update, Paint. Resources calls through that table and treats a missing entry as "not
-- this class": the bar is then a plain bordered bar with no marks.
local ADDON, NS = ...
do
    local _, class = UnitClass("player")
    if class and class ~= "SHAMAN" then return end
end

local R = NS.Resources
if not (R and R.ClassResParts) then return end
local RP = R.ClassResParts()
local DB, GREY, SMOOTH, WHITE = RP.DB, RP.GREY, RP.SMOOTH, RP.WHITE
local SetFont, TextOffset, DoomCFG = RP.SetFont, RP.TextOffset, RP.DoomCFG

-- The Doom Winds bar (the numbers come from DoomWinds.lua, all plain values; it
-- calls this once for each change, nothing runs per frame).
--   deck : the bar empties from the whole deck to 0, cards left on the left, one
--          mark per proc still in the deck in the middle, the chance on the right
--   since: the bar fills from 0 to 100, stacks since the last proc on the left,
--          the estimate ("~36%") on the right, two thin lines at the marks
-- A proc due: colorDue. Not sure: a grey bar, "?" after the number, no chance.
local function DoomChance(v)
    if not v.sure then return "" end
    local p = v.chance * 100
    if v.mode == "deck" then
        if p >= 99.95 then return "100%" end
        return ("%.1f%%"):format(p)
    end
    return ("~%d%%"):format(math.floor(p + 0.5))
end

-- Draws the Doom Winds bar F from the numbers v (NS.DoomWinds.Get(), or the sample's: mode,
-- size, count, procsLeft, chance, sure, due; all plain). Shared with the options sample.
local function PaintDoom(F, cfg, v, smooth)
    local sb = F.bar.sb
    local deck = v.mode == "deck"
    sb:SetMinMaxValues(0, v.size)
    local val = math.max(0, math.min(v.size, v.count))
    if smooth and SMOOTH then sb:SetValue(val, SMOOTH) else sb:SetValue(val) end
    local c = cfg.color
    if not v.sure then c = GREY elseif v.due then c = cfg.colorDue end
    sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
    F.text:SetText("")
    F.left:SetText(v.sure and tostring(v.count) or (tostring(v.count) .. "?"))
    F.right:SetText(DoomChance(v))
    for i, t in ipairs(F.marks) do
        t:SetShown(deck)
        -- fixed colours that show on the fill and on the background (as the options
        -- preview draws them): lit = a proc still in the deck, gone = dark
        if i <= v.procsLeft then t:SetVertexColor(1, 1, 1, 0.95) else t:SetVertexColor(0, 0, 0, 0.55) end
    end
    for _, t in ipairs(F.lines) do t:SetShown(not deck) end
end

function R.UpdateDoomWinds()
    local F = R.frames.doomwinds
    if not (F and F.bar and F.left and F.anchor:IsShown()) or not NS.DoomWinds then return end
    local v = NS.DoomWinds.Get()
    PaintDoom(F, DB().doomwinds, v, DB().smooth)
end

-- the marks and lines of the Doom Winds bar, on whole pixels: W, H the bar's size,
-- b the border, px one screen pixel
local function LayoutDoom(E, c, W, H, b, px)
    local C = DoomCFG()
    local sb = E.bar.sb
    local innerW, innerH = math.max(px, W - 2 * b), math.max(px, H - 2 * b)
    SetFont(E.left, DB(), DB().fontSize)
    SetFont(E.right, DB(), DB().fontSize)
    -- the bar's own text offsets (T-250; missing = 0) move both ends
    local tdx, tdy = TextOffset(c)
    E.left:ClearAllPoints()
    E.left:SetPoint("LEFT", sb, "LEFT", 4 + tdx, tdy)
    E.right:ClearAllPoints()
    E.right:SetPoint("RIGHT", sb, "RIGHT", -4 + tdx, tdy)
    -- the marks: small squares in the middle
    local side = px * math.max(2, math.floor(innerH / px * 0.4 + 0.5))
    local gap = px * math.max(1, math.floor(side / px / 2))
    local n = #E.marks
    local total = n * side + (n - 1) * gap
    local x0 = math.floor((innerW - total) / 2 / px) * px
    local y0 = math.floor((innerH - side) / 2 / px) * px
    for i, t in ipairs(E.marks) do
        t:ClearAllPoints()
        t:SetSize(side, side)
        t:SetPoint("TOPLEFT", sb, "TOPLEFT", x0 + (i - 1) * (side + gap), -y0)
    end
    -- the lines at the marks of the "since" rule: one pixel wide, the bar's height
    for i, t in ipairs(E.lines) do
        local x = math.floor(innerW * C.since.marks[i] / C.since.full / px) * px
        t:ClearAllPoints()
        t:SetSize(px, innerH)
        t:SetPoint("TOPLEFT", sb, "TOPLEFT", x, 0)
    end
end

-- The Doom Winds bar's own parts: a count on the left, the chance on the right,
-- the proc marks (deck rule: one small square per proc) and the two lines
-- (since rule). Fonts are set before any text. Laid out in R.Layout only.
local function BuildDoom(F)
    if F.left then return end
    local sb = F.bar.sb
    local function Text()
        local fs = sb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        SetFont(fs, DB(), DB().fontSize)
        return fs
    end
    F.left, F.right = Text(), Text()
    local C = DoomCFG()
    F.marks, F.lines = {}, {}
    for i = 1, C.deck.procs do
        local t = sb:CreateTexture(nil, "OVERLAY")
        t:SetTexture(WHITE)
        F.marks[i] = t
    end
    for i = 1, #C.since.marks do
        local t = sb:CreateTexture(nil, "OVERLAY")
        t:SetTexture(WHITE)
        t:SetVertexColor(1, 1, 1, 0.6)
        F.lines[i] = t
    end
end

-- the registration (closure for Update: R.UpdateDoomWinds is looked up at each call, as before)
R.CLASSRES.doomwinds = {
    Build = BuildDoom, LayoutBar = LayoutDoom, Paint = PaintDoom,
    Update = function() R.UpdateDoomWinds() end,
}
