-- KitCore: the few look helpers of the options window that core frames need too (NS.Kit).
-- Owner: Stylist (UI). Load: core, after UI\Layouts.lua, before UI\SetupPrompt.lua and UI\Launcher.lua.
-- Must not: write NairodCDMDB, call protected API, or hook Blizzard frames. Plain frames and textures only.
-- (T-646) The "Set up this spec?" prompt and the message after a quiet build (UI\SetupPrompt.lua) are drawn
-- in core, so a spec change does not have to load the Options part. They need the window's colours, its
-- font, a texture, a text, an outline and a button. These are the one owner of those helpers: UI\UIKit.lua
-- (Options part) uses them as UI.C, UI.Tex, UI.SetFont, UI.Text, UI.Outline and UI.Button, so the options
-- window looks the same. NS.Kit is a core table: core files may use it (NS.UI is a part table and may not).
-- (T-673) The theme: dark silver see-through panels, pure black one-pixel edges, cool white text, and ONE accent
-- colour (C.accent / accentMid / accentSoft / accentHover, derived from one RGB). The player picks it
-- (NS.acct.uiAccent, set on the General page); Kit.ApplyAccent reads it. The accent tables are changed IN PLACE,
-- so a widget that keeps a reference or reads C.accent when it paints follows; a texture or text made with
-- one of the accent tables is also remembered (weakly) and recoloured at once; Kit.OnAccent(fn) is for the
-- few things that hold a colour of their own (a gradient). Nothing runs per frame.
local _, NS = ...

local Kit = {}
NS.Kit = Kit

local WHITE = "Interface\\Buttons\\WHITE8X8"
local abs = math.abs

Kit.C = {
    bg = { 0.070, 0.074, 0.084, 0.94 },      -- the window: dark silver, a little see-through
    side = { 0.050, 0.053, 0.061, 0.97 },    -- the sidebar (a step darker), popups
    raised = { 0.092, 0.097, 0.110, 0.98 },  -- a step above the window
    card = { 0.80, 0.85, 0.95, 0.040 },      -- a setting's card: a faint lighter wash
    cardHi = { 0.80, 0.85, 0.95, 0.085 },
    field = { 0, 0, 0, 0.38 },               -- inputs, sunk into the card
    line = { 0, 0, 0, 0.70 },                -- rules and dividers: black
    edge = { 0, 0, 0, 1 },                   -- a widget's outline: pure black, one pixel
    plate = { 0.80, 0.85, 0.95, 0.075 },     -- a button / row at rest: a flat plate
    plateHi = { 0.80, 0.85, 0.95, 0.170 },   -- hovered: a lighter plate (the black edge stays)
    text = { 0.90, 0.93, 0.98, 1 },          -- cool white
    dim = { 0.62, 0.66, 0.73, 1 },           -- silver
    faint = { 0.44, 0.47, 0.54, 1 },
    off = { 0.24, 0.26, 0.31, 1 },           -- a switch that is off
    accent = { 0.31, 0.76, 0.97, 1 },        -- (the four accent tables are set by Kit.SetAccent; Ice is today's blue)
    accentMid = { 0.31, 0.76, 0.97, 0.55 },
    accentSoft = { 0.31, 0.76, 0.97, 0.15 },
    accentHover = { 0.31, 0.76, 0.97, 0.28 },
    danger = { 0.94, 0.38, 0.38, 1 },
}
local C = Kit.C

----------------------------------------------------------------------------
-- The accent: one colour for every highlight
----------------------------------------------------------------------------

-- named palettes of our own; the account's choice is NS.acct.uiAccent = { id = "<id>" } | { id = "class" } |
-- { id = "custom", c = { r, g, b } }; nil = Ice (the blue of before)
Kit.ACCENTS = {
    { id = "ice", name = "Ice", c = { 0.31, 0.76, 0.97 } },
    { id = "jade", name = "Jade", c = { 0.30, 0.80, 0.58 } },
    { id = "ember", name = "Ember", c = { 0.96, 0.52, 0.24 } },
    { id = "violet", name = "Violet", c = { 0.66, 0.50, 0.95 } },
    { id = "gold", name = "Gold", c = { 0.92, 0.76, 0.28 } },
    { id = "silver", name = "Silver", c = { 0.78, 0.82, 0.88 } },
}
local ICE = Kit.ACCENTS[1].c

local function Chan(v, d)
    if type(v) ~= "number" or v ~= v then return d end
    return math.max(0, math.min(1, v))
end

-- r, g, b of an uiAccent choice (nil / unknown: Ice)
function Kit.AccentRGB(spec)
    if type(spec) == "table" then
        if spec.id == "class" then
            local _, class = UnitClass("player")
            local col = class and ((C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(class))
                or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]))
            if col then return Chan(col.r, ICE[1]), Chan(col.g, ICE[2]), Chan(col.b, ICE[3]) end
        elseif spec.id == "custom" and type(spec.c) == "table" then
            return Chan(spec.c[1], ICE[1]), Chan(spec.c[2], ICE[2]), Chan(spec.c[3], ICE[3])
        else
            for _, a in ipairs(Kit.ACCENTS) do
                if a.id == spec.id then return a.c[1], a.c[2], a.c[3] end
            end
        end
    end
    return ICE[1], ICE[2], ICE[3]
end

local accentTex, accentText = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local ROLE = { [C.accent] = "accent", [C.accentMid] = "accentMid", [C.accentSoft] = "accentSoft", [C.accentHover] = "accentHover" }
local listeners = {}

-- a function run after the accent changed (a gradient or a colour of its own to set again)
function Kit.OnAccent(fn) listeners[#listeners + 1] = fn end

function Kit.SetAccent(r, g, b)
    r, g, b = Chan(r, ICE[1]), Chan(g, ICE[2]), Chan(b, ICE[3])
    local a = C.accent
    if a[1] == r and a[2] == g and a[3] == b then return end
    local or_, og, ob = a[1], a[2], a[3]
    for _, name in pairs(ROLE) do
        local t = C[name]
        t[1], t[2], t[3] = r, g, b
    end
    -- (T-678) only what shows the OLD accent is recoloured: a widget that has since taken another colour
    -- (a selected / drop state) keeps it. The game stores colours as single floats, so compare with a tolerance.
    local function Shows(x, y, z) return abs(x - or_) < 0.004 and abs(y - og) < 0.004 and abs(z - ob) < 0.004 end
    for tex, name in pairs(accentTex) do
        if Shows(tex:GetVertexColor()) then tex:SetVertexColor(unpack(C[name])) end
    end
    for fs, name in pairs(accentText) do
        if Shows(fs:GetTextColor()) then fs:SetTextColor(unpack(C[name])) end
    end
    for _, fn in ipairs(listeners) do
        local ok, err = pcall(fn, r, g, b)
        if not ok and NS.Error then NS.Error("kit accent", err) end
    end
end

-- the account's choice, applied (nil = Ice). Called when the choice changes and once, lazily, before the first
-- widget is drawn (the account is not loaded when this file is)
local applied = false

-- (T-707) "Follow EllesmereUI": true while the account chose it for `key` (optUI.accentFrom / fontFrom = "eui") and
-- EllesmereUI is loaded. Read at each use; nothing is cached. Every EllesmereUI call is in EllesmereBridge.lua (NS.EUI).
local function Follows(key)
    local ui = NS.acct and NS.acct.optUI
    return type(ui) == "table" and ui[key] == "eui" and NS.EUI ~= nil and NS.EUI.present == true
end
function Kit.FollowsEUI(key) return Follows(key) end

function Kit.ApplyAccent()
    if not NS.acct then return end
    applied = true
    if Follows("accentFrom") then
        local r, g, b = NS.EUI.accent()
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            Kit.SetAccent(r, g, b)
            return
        end
    end
    Kit.SetAccent(Kit.AccentRGB(NS.acct.uiAccent))
end

function Kit.Tex(parent, layer, color, sub)
    if not applied then Kit.ApplyAccent() end
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(WHITE)
    t:SetVertexColor(unpack(color))
    local role = ROLE[color]
    if role then accentTex[t] = role end
    return t
end

-- the options window's font, falling back to the game's if the file won't load
function Kit.SetFont(fs, size, flags)
    -- (T-707) EllesmereUI's font when chosen on This window; if its file won't load, ours as before
    if Follows("fontFrom") and NS.EUI.fontPath then
        local eui = NS.EUI.fontPath()
        if eui then
            if fs:SetFont(eui, size or 12, flags or "") then return end      -- (false: the file would not load)
        end
    end
    local path = NS.Media and NS.Media.UIFont() or STANDARD_TEXT_FONT
    fs:SetFont(path, size or 12, flags or "")
    if not fs:GetFont() then fs:SetFont(STANDARD_TEXT_FONT, size or 12, flags or "") end
end

-- (T-673) no window text under 11: a smaller size asked for is drawn at 11, unless `small` (a label in a
-- box that has no room: Unlock's mover tags)
Kit.MIN_TEXT = 11
function Kit.Text(parent, text, size, color, justify, small)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    size = size or 12
    if size < Kit.MIN_TEXT and not small then size = Kit.MIN_TEXT end
    Kit.SetFont(fs, size)
    color = color or C.text
    fs:SetTextColor(unpack(color))
    local role = ROLE[color]
    if role then accentText[fs] = role end
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    if text then fs:SetText(text) end
    return fs
end

-- (T-668) A one-pixel line is ONE SCREEN PIXEL thick, not one UI unit: the options window has its own scale
-- (the zoom, UI.FitWindow) and the player's UI scale differs, so "1" is a fraction or a multiple of a pixel and
-- the line blurs or doubles. Kit.Hair sets a texture's thickness (its height, or its width when `vertical`) to
-- NS.PixelSize of its frame, and remembers it (weakly) so Kit.Resnap can redo every line when a scale changes:
-- the window's zoom, UI_SCALE_CHANGED and DISPLAY_SIZE_CHANGED. Nothing runs per frame.
local hairs = setmetatable({}, { __mode = "k" })
local function HairApply(tex, vertical)
    local f = tex:GetParent()
    local px = f and NS.PixelSize(f) or 1
    if not (px and px > 0) then px = 1 end
    if vertical then tex:SetWidth(px) else tex:SetHeight(px) end
end
function Kit.Hair(tex, vertical)
    hairs[tex] = vertical and true or false
    HairApply(tex, vertical)
    return tex
end
function Kit.Resnap()
    for tex, vertical in pairs(hairs) do HairApply(tex, vertical) end
end
local scaleWatch = CreateFrame("Frame")
scaleWatch:RegisterEvent("UI_SCALE_CHANGED")
scaleWatch:RegisterEvent("DISPLAY_SIZE_CHANGED")
scaleWatch:SetScript("OnEvent", function() Kit.Resnap() end)

-- a 1px outline; returns a setter for its colour
function Kit.Outline(frame, color)
    local t = {}
    for i = 1, 4 do t[i] = Kit.Tex(frame, "BORDER", color) end
    t[1]:SetPoint("TOPLEFT"); t[1]:SetPoint("TOPRIGHT"); Kit.Hair(t[1])
    t[2]:SetPoint("BOTTOMLEFT"); t[2]:SetPoint("BOTTOMRIGHT"); Kit.Hair(t[2])
    t[3]:SetPoint("TOPLEFT"); t[3]:SetPoint("BOTTOMLEFT"); Kit.Hair(t[3], true)
    t[4]:SetPoint("TOPRIGHT"); t[4]:SetPoint("BOTTOMRIGHT"); Kit.Hair(t[4], true)
    return function(c) for i = 1, 4 do t[i]:SetVertexColor(unpack(c)) end end
end

-- (T-673) The hover of a button or a row: a lighter flat plate with a thin black edge, drawn in the frame's
-- HIGHLIGHT layer (the game shows it while the mouse is over it). Inside the widget's own border.
function Kit.HoverPlate(frame, color)
    local plate = Kit.Tex(frame, "HIGHLIGHT", color or C.plateHi)
    plate:SetAllPoints()
    local e = {}
    for i = 1, 4 do e[i] = Kit.Tex(frame, "HIGHLIGHT", C.edge, 1) end
    e[1]:SetPoint("TOPLEFT"); e[1]:SetPoint("TOPRIGHT"); Kit.Hair(e[1])
    e[2]:SetPoint("BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT"); Kit.Hair(e[2])
    e[3]:SetPoint("TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT"); Kit.Hair(e[3], true)
    e[4]:SetPoint("TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT"); Kit.Hair(e[4], true)
    return plate
end

-- Every widget is a frame with :Refresh() (show the current value) and
-- :Enable(on); the form calls both.
function Kit.Dim(frame, on)
    frame:SetAlpha(on and 1 or 0.35)
    if frame.EnableMouse then frame:EnableMouse(on) end
end

-- style: "accent" (the accent colour, for the main action), "danger" (the
-- same in red, for an action that deletes or replaces something) or nil (plain)
-- (T-673) flat: a plate and a black edge; the hover is a lighter plate, the edge stays black
function Kit.Button(parent, text, w, h, onClick, style)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w or 110, h or 24)
    local accent, danger = style == "accent", style == "danger"
    local bg, bgHi = C.plate, C.plateHi
    local edge, edgeHi = C.edge, C.edge
    local txt, txtHi = C.text, { 1, 1, 1, 1 }
    if accent then
        bg, bgHi, txt, txtHi = C.accentSoft, C.accentHover, C.accent, C.accent
    elseif danger then
        bg, bgHi, txt, txtHi = { 0.94, 0.38, 0.38, 0.15 }, { 0.94, 0.38, 0.38, 0.28 }, C.danger, C.danger
    end
    b.bg = Kit.Tex(b, "BACKGROUND", bg)
    b.bg:SetAllPoints()
    b.outline = Kit.Outline(b, edge)
    b.label = Kit.Text(b, text, 12, txt, "CENTER")
    b.label:SetPoint("CENTER")
    b:SetScript("OnEnter", function()
        b.bg:SetVertexColor(unpack(bgHi)); b.outline(edgeHi); b.label:SetTextColor(unpack(txtHi))
    end)
    b:SetScript("OnLeave", function()
        b.bg:SetVertexColor(unpack(bg)); b.outline(edge); b.label:SetTextColor(unpack(txt))
    end)
    b:SetScript("OnMouseDown", function() b.label:SetPoint("CENTER", 0, -1) end)
    b:SetScript("OnMouseUp", function() b.label:SetPoint("CENTER") end)
    b:SetScript("OnClick", function() if onClick then onClick(b) end end)
    function b:SetLabel(t) b.label:SetText(t) end
    function b:Refresh() end
    function b:Enable(on) Kit.Dim(b, on) end
    return b
end
