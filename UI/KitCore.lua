-- KitCore: the few look helpers of the options window that core frames need too (NS.Kit).
-- Owner: Stylist (UI). Load: core, after UI\Layouts.lua, before UI\SetupPrompt.lua and UI\Launcher.lua.
-- Must not: write NairodCDMDB, call protected API, or hook Blizzard frames. Plain frames and textures only.
-- (T-646) The "Set up this spec?" prompt and the message after a quiet build (UI\SetupPrompt.lua) are drawn
-- in core, so a spec change does not have to load the Options part. They need the window's colours, its
-- font, a texture, a text, an outline and a button. These are the one owner of those helpers: UI\UIKit.lua
-- (Options part) uses them as UI.C, UI.Tex, UI.SetFont, UI.Text, UI.Outline and UI.Button, so the options
-- window looks the same. NS.Kit is a core table: core files may use it (NS.UI is a part table and may not).
local _, NS = ...

local Kit = {}
NS.Kit = Kit

local WHITE = "Interface\\Buttons\\WHITE8X8"

Kit.C = {
    bg = { 0.063, 0.068, 0.080, 0.985 },     -- the window
    side = { 0.047, 0.051, 0.060, 1 },       -- the sidebar, opaque popups
    raised = { 0.085, 0.091, 0.106, 1 },     -- opaque, a step above the window
    card = { 1, 1, 1, 0.035 },               -- a setting's card (on the window)
    cardHi = { 1, 1, 1, 0.075 },
    field = { 0, 0, 0, 0.32 },               -- inputs, sunk into the card
    line = { 1, 1, 1, 0.075 },
    edge = { 1, 1, 1, 0.13 },                -- a widget's outline
    text = { 1, 1, 1, 0.93 },
    dim = { 1, 1, 1, 0.50 },
    faint = { 1, 1, 1, 0.30 },
    off = { 1, 1, 1, 0.16 },
    accent = { 0.31, 0.76, 0.97, 1 },
    accentMid = { 0.31, 0.76, 0.97, 0.55 },
    accentSoft = { 0.31, 0.76, 0.97, 0.15 },
    danger = { 0.94, 0.38, 0.38, 1 },
}
local C = Kit.C

function Kit.Tex(parent, layer, color, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(WHITE)
    t:SetVertexColor(unpack(color))
    return t
end

-- the options window's font, falling back to the game's if the file won't load
function Kit.SetFont(fs, size, flags)
    local path = NS.Media and NS.Media.UIFont() or STANDARD_TEXT_FONT
    fs:SetFont(path, size or 12, flags or "")
    if not fs:GetFont() then fs:SetFont(STANDARD_TEXT_FONT, size or 12, flags or "") end
end

function Kit.Text(parent, text, size, color, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    Kit.SetFont(fs, size or 12)
    fs:SetTextColor(unpack(color or C.text))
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

-- Every widget is a frame with :Refresh() (show the current value) and
-- :Enable(on); the form calls both.
function Kit.Dim(frame, on)
    frame:SetAlpha(on and 1 or 0.35)
    if frame.EnableMouse then frame:EnableMouse(on) end
end

-- style: "accent" (the accent colour, for the main action), "danger" (the
-- same in red, for an action that deletes or replaces something) or nil (plain)
function Kit.Button(parent, text, w, h, onClick, style)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w or 110, h or 24)
    local accent, danger = style == "accent", style == "danger"
    local bg, bgHi = { 1, 1, 1, 0.05 }, { 1, 1, 1, 0.10 }
    local edge, edgeHi = C.edge, C.accent
    local txt, txtHi = { 1, 1, 1, 0.78 }, { 1, 1, 1, 1 }
    if accent then
        bg, bgHi, edge, txt = C.accentSoft, { 0.31, 0.76, 0.97, 0.28 }, C.accentMid, C.accent
    elseif danger then
        bg, bgHi, edge, edgeHi, txt = { 0.94, 0.38, 0.38, 0.15 }, { 0.94, 0.38, 0.38, 0.28 }, { 0.94, 0.38, 0.38, 0.55 }, C.danger, C.danger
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
