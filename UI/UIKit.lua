-- UIKit: the options window's look. A deep slate theme with one accent
-- colour: surfaces, lines and text are white at some alpha, so they sit on
-- any shade of the background. The widgets the pages are built from:
-- buttons, animated pill toggles, thin sliders with a value box, flat
-- dropdowns (Blizzard's menu system), colour swatches, edit boxes, and a
-- two-column form builder whose settings can be found with the search box.
-- The font is the one picked for the options window (NS.Media.UIFont).
-- Only Blizzard's plain white texture and a circle mask are used.
local ADDON, NS = ...

local UI = {}
NS.UI = UI

local WHITE = "Interface\\Buttons\\WHITE8X8"
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"

UI.C = {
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
local C = UI.C

function UI.Tex(parent, layer, color, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(WHITE)
    t:SetVertexColor(unpack(color))
    return t
end

-- the options window's font, falling back to the game's if the file won't load
function UI.SetFont(fs, size, flags)
    local path = NS.Media and NS.Media.UIFont() or STANDARD_TEXT_FONT
    fs:SetFont(path, size or 12, flags or "")
    if not fs:GetFont() then fs:SetFont(STANDARD_TEXT_FONT, size or 12, flags or "") end
end

function UI.Text(parent, text, size, color, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    UI.SetFont(fs, size or 12)
    fs:SetTextColor(unpack(color or C.text))
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    if text then fs:SetText(text) end
    return fs
end

-- a 1px outline; returns a setter for its colour
function UI.Outline(frame, color)
    local t = {}
    for i = 1, 4 do t[i] = UI.Tex(frame, "BORDER", color) end
    t[1]:SetPoint("TOPLEFT"); t[1]:SetPoint("TOPRIGHT"); t[1]:SetHeight(1)
    t[2]:SetPoint("BOTTOMLEFT"); t[2]:SetPoint("BOTTOMRIGHT"); t[2]:SetHeight(1)
    t[3]:SetPoint("TOPLEFT"); t[3]:SetPoint("BOTTOMLEFT"); t[3]:SetWidth(1)
    t[4]:SetPoint("TOPRIGHT"); t[4]:SetPoint("BOTTOMRIGHT"); t[4]:SetWidth(1)
    return function(c) for i = 1, 4 do t[i]:SetVertexColor(unpack(c)) end end
end

local function Round(t, parent)
    local m = parent:CreateMaskTexture()
    m:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    m:SetAllPoints(t)
    t:AddMaskTexture(m)
end

-- Every widget is a frame with :Refresh() (show the current value) and
-- :Enable(on); the form calls both.
local function Dim(frame, on)
    frame:SetAlpha(on and 1 or 0.35)
    if frame.EnableMouse then frame:EnableMouse(on) end
end

----------------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------------

-- style: "accent" (the accent colour, for the main action), "danger" (the
-- same in red, for an action that deletes or replaces something) or nil (plain)
function UI.Button(parent, text, w, h, onClick, style)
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
    b.bg = UI.Tex(b, "BACKGROUND", bg)
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, edge)
    b.label = UI.Text(b, text, 12, txt, "CENTER")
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
    function b:Enable(on) Dim(b, on) end
    return b
end

-- a pill switch; its knob slides
function UI.Toggle(parent, get, set)
    local t = CreateFrame("Button", nil, parent)
    t:SetSize(36, 18)
    -- the pill: a bar between two half-circle ends. The pieces must not
    -- overlap: they're see-through, and an overlap shows as a darker patch.
    local parts = {}
    local mid = UI.Tex(t, "BACKGROUND", C.off)
    mid:SetPoint("TOPLEFT", 9, 0)
    mid:SetPoint("BOTTOMRIGHT", -9, 0)
    parts[1] = mid
    for i, side in ipairs({ "LEFT", "RIGHT" }) do
        local cap = UI.Tex(t, "BACKGROUND", C.off)
        cap:SetSize(9, 18)
        cap:SetPoint(side)
        -- a full circle's mask over the half: only its outer half is drawn
        local m = t:CreateMaskTexture()
        m:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        m:SetSize(18, 18)
        m:SetPoint(side)
        cap:AddMaskTexture(m)
        parts[i + 1] = cap
    end
    t.knob = UI.Tex(t, "ARTWORK", { 1, 1, 1, 1 })
    t.knob:SetSize(14, 14)
    Round(t.knob, t)
    local x, goal = 2, 2
    local function Place() t.knob:SetPoint("LEFT", t, "LEFT", x, 0) end
    local function Slide(_, dt)
        x = x + (goal - x) * math.min(1, dt * 18)
        if math.abs(goal - x) < 0.3 then x = goal; t:SetScript("OnUpdate", nil) end
        Place()
    end
    function t:Refresh()
        local on = get() == true
        for _, p in ipairs(parts) do p:SetVertexColor(unpack(on and C.accent or C.off)) end
        t.knob:SetVertexColor(1, 1, 1, on and 1 or 0.6)
        local want = on and 20 or 2
        if want ~= goal then
            goal = want
            if t:IsVisible() then t:SetScript("OnUpdate", Slide) else x = goal end
        end
        Place()
    end
    function t:Enable(on) Dim(t, on) end
    t:SetScript("OnClick", function()
        set(not (get() == true))
        UI.RefreshAll()
    end)
    return t
end

local function Snap(v, step)
    if step >= 1 then return math.floor(v / step + 0.5) * step end
    return math.floor(v / step + 0.5) * step
end

local function ShowNum(v, step)
    if step >= 1 then return tostring(math.floor(v + 0.5)) end
    return ("%.2f"):format(v)
end

-- a flat edit box (no Blizzard template)
function UI.Field(parent, w, h)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h or 20)
    f.bg = UI.Tex(f, "BACKGROUND", C.field)
    f.bg:SetAllPoints()
    f.outline = UI.Outline(f, C.edge)
    local eb = CreateFrame("EditBox", nil, f)
    eb:SetPoint("TOPLEFT", 7, 0)
    eb:SetPoint("BOTTOMRIGHT", -7, 0)
    UI.SetFont(eb, 12)
    eb:SetTextColor(unpack(C.text))
    eb:SetAutoFocus(false)
    eb:SetScript("OnEditFocusGained", function() f.outline(C.accent) end)
    eb:SetScript("OnEditFocusLost", function() f.outline(C.edge) end)
    f.eb = eb
    return f
end

function UI.Slider(parent, lo, hi, step, get, set, width)
    local w = width or 150
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w + 52, 20)
    local s = CreateFrame("Slider", nil, f)
    s:SetPoint("LEFT")
    s:SetSize(w, 16)
    s:SetOrientation("HORIZONTAL")
    s:SetMinMaxValues(lo, hi)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    local track = UI.Tex(s, "BACKGROUND", C.off)
    track:SetPoint("LEFT")
    track:SetPoint("RIGHT")
    track:SetHeight(4)
    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture(WHITE)
    thumb:SetVertexColor(1, 1, 1, 1)
    thumb:SetSize(13, 13)
    Round(thumb, s)
    s:SetThumbTexture(thumb)
    -- an accent ring around the knob while the mouse is on the slider
    local ring = s:CreateTexture(nil, "ARTWORK")
    ring:SetTexture(WHITE)
    ring:SetVertexColor(unpack(C.accentMid))
    ring:SetSize(19, 19)
    ring:SetPoint("CENTER", thumb, "CENTER")
    Round(ring, s)
    ring:Hide()
    s:SetScript("OnEnter", function() ring:Show() end)
    s:SetScript("OnLeave", function() ring:Hide() end)
    local fill = UI.Tex(s, "ARTWORK", C.accent)
    fill:SetPoint("LEFT", track, "LEFT")
    fill:SetPoint("RIGHT", thumb, "CENTER")
    fill:SetHeight(4)
    local box = UI.Field(f, 44, 20)
    box:SetPoint("LEFT", s, "RIGHT", 8, 0)
    box.eb:SetJustifyH("CENTER")
    local busy = false
    local function Apply(v)
        v = Snap(math.max(lo, math.min(hi, v)), step)
        box.eb:SetText(ShowNum(v, step))
        set(v)
    end
    s:SetScript("OnValueChanged", function(_, v) if not busy then Apply(v) end end)
    local enabled = true
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(_, d)
        if enabled then s:SetValue(s:GetValue() + d * step) end
    end)
    box.eb:SetScript("OnEnterPressed", function(e)
        local v = tonumber(e:GetText())
        if v then
            busy = true
            s:SetValue(v)
            busy = false
            Apply(v)
        end
        e:ClearFocus()
    end)
    box.eb:SetScript("OnEscapePressed", function(e) e:ClearFocus(); f:Refresh() end)
    function f:Refresh()
        local v = get() or lo
        busy = true
        s:SetValue(v)
        busy = false
        if not box.eb:HasFocus() then box.eb:SetText(ShowNum(v, step)) end
    end
    -- greyed out: no clicks, no dragging, no typing and no mouse wheel (the
    -- wheel then scrolls the page instead)
    function f:Enable(on)
        enabled = on
        Dim(s, on)
        Dim(box, on)
        box.eb:EnableMouse(on)
        s:EnableMouseWheel(on)
        if s.SetEnabled then s:SetEnabled(on) end
        if not on and box.eb:HasFocus() then box.eb:ClearFocus() end
    end
    return f
end

-- a small chevron drawn from two rotated lines; returns a colour setter
local function Chevron(parent, anchor, x)
    local lines = {}
    for i, a in ipairs({ 45, -45 }) do
        local l = UI.Tex(parent, "ARTWORK", C.dim)
        l:SetSize(6, 1.5)
        l:SetRotation(math.rad(a))
        l:SetPoint("CENTER", parent, anchor, x + (i == 1 and -2 or 2), 0)
        lines[i] = l
    end
    return function(c) for _, l in ipairs(lines) do l:SetVertexColor(unpack(c)) end end
end

-- A flat dropdown: items() -> { { text, value }, ... }. Opens Blizzard's menu.
-- decorate(button, value): optional, styles a menu line (a font preview, say)
function UI.Dropdown(parent, width, items, get, set, decorate)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 170, 22)
    b.bg = UI.Tex(b, "BACKGROUND", C.field)
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    b.label = UI.Text(b, "", 12, C.text)
    b.label:SetPoint("LEFT", 8, 0)
    b.label:SetPoint("RIGHT", -22, 0)
    b.arrow = Chevron(b, "RIGHT", -11)
    b:SetScript("OnEnter", function() b.outline(C.accent); b.arrow(C.accent) end)
    b:SetScript("OnLeave", function() b.outline(C.edge); b.arrow(C.dim) end)
    b:SetScript("OnClick", function()
        MenuUtil.CreateContextMenu(b, function(_, root)
            root:SetScrollMode(320)
            for _, it in ipairs(items()) do
                local d = root:CreateRadio(it[1], function() return get() == it[2] end, function()
                    set(it[2])
                    UI.RefreshAll()
                end, it[2])
                if decorate and d and d.AddInitializer then
                    d:AddInitializer(function(button) pcall(decorate, button, it[2]) end)
                end
            end
        end)
    end)
    function b:Refresh()
        local cur, text = get(), nil
        for _, it in ipairs(items()) do
            if it[2] == cur then text = it[1] end
        end
        b.label:SetText(text or "|cff808080-|r")
    end
    function b:Enable(on) Dim(b, on) end
    return b
end

----------------------------------------------------------------------------
-- Media picker: a dropdown for a font or a bar texture. The button shows the
-- current one; the panel it opens has a search box (letters in order, as in
-- the aura finder) and a scrolling list where each line is drawn with its own
-- font / texture. Up/Down and Enter work in the search box; Escape or a
-- click outside closes it.
----------------------------------------------------------------------------

local PICK_ROWS, PICK_RH = 9, 28
local picker      -- the one panel, shared by every picker button

-- draw `name` on a line (or the button): font -> the name in that font;
-- statusbar -> a strip of the texture under the name
local function PaintMedia(line, kind, name, tint, label)
    if kind == "font" then
        local path = NS.Media.Fetch("font", name)
        line.text:SetFont(path, 13, "")
        if not line.text:GetFont() then line.text:SetFont(STANDARD_TEXT_FONT, 13, "") end
        line.strip:Hide()
    else
        UI.SetFont(line.text, 12, "OUTLINE")
        line.strip:SetTexture(NS.Media.Fetch("statusbar", name))
        local c = tint and tint() or C.accent
        line.strip:SetVertexColor(c[1], c[2], c[3], 1)
        line.strip:Show()
    end
    line.text:SetText(label or name)
    if line.src then
        local from = NS.Media.Source(kind, name)
        line.src:SetText(from)
        line.src:Show()
    end
end

local function MediaLine(parent, h, withSource)
    local line = CreateFrame("Button", nil, parent)
    line:SetHeight(h)
    line.strip = line:CreateTexture(nil, "ARTWORK")
    line.strip:SetPoint("TOPLEFT", 4, -4)
    line.strip:SetPoint("BOTTOMRIGHT", -4, 4)
    line.text = line:CreateFontString(nil, "OVERLAY")
    line.text:SetPoint("LEFT", 10, 0)
    line.text:SetPoint("RIGHT", -10, 0)
    if withSource then
        -- where it comes from, right-aligned (searchable too)
        line.src = line:CreateFontString(nil, "OVERLAY")
        UI.SetFont(line.src, 10, "OUTLINE")
        line.src:SetTextColor(unpack(C.dim))
        line.src:SetPoint("RIGHT", -10, 0)
        line.src:SetJustifyH("RIGHT")
        line.text:SetPoint("RIGHT", -100, 0)
    end
    line.text:SetJustifyH("LEFT")
    line.text:SetWordWrap(false)
    line.text:SetTextColor(unpack(C.text))
    return line
end

local function BuildPicker()
    local P = CreateFrame("Frame", nil, UIParent)
    P:SetFrameStrata("FULLSCREEN_DIALOG")
    P:SetToplevel(true)
    P:EnableMouse(true)
    P:SetClampedToScreen(true)
    P:Hide()
    UI.Tex(P, "BACKGROUND", C.side):SetAllPoints()
    UI.Outline(P, C.accent)
    -- a click anywhere else closes it
    local catcher = CreateFrame("Button", nil, UIParent)
    catcher:SetAllPoints(UIParent)
    catcher:SetFrameStrata("FULLSCREEN")
    catcher:Hide()
    catcher:SetScript("OnClick", function() P:Hide() end)
    P.catcher = catcher
    P:SetScript("OnShow", function() catcher:Show() end)
    P:SetScript("OnHide", function() catcher:Hide() end)

    local box = UI.Field(P, 100, 26)
    box:SetPoint("TOPLEFT", 6, -6)
    box:SetPoint("TOPRIGHT", -6, -6)
    box.eb:SetPoint("TOPLEFT", 24, 0)
    local glass = box:CreateTexture(nil, "OVERLAY")
    glass:SetAtlas("common-search-magnifyingglass")
    glass:SetSize(12, 12)
    glass:SetPoint("LEFT", 7, 0)
    glass:SetVertexColor(unpack(C.accent))
    local hint = UI.Text(box, "Type to search...", 12, C.faint)
    hint:SetPoint("LEFT", 24, 0)
    P.box, P.hint = box, hint

    P.lines = {}
    for i = 1, PICK_ROWS do
        local line = MediaLine(P, PICK_RH, true)
        line:SetPoint("TOPLEFT", 6, -38 - (i - 1) * PICK_RH)
        line:SetPoint("RIGHT", -6, 0)
        line.sel = UI.Tex(line, "BACKGROUND", C.accentSoft)
        line.sel:SetAllPoints()
        line.cur = UI.Tex(line, "OVERLAY", C.accent)
        line.cur:SetPoint("TOPLEFT")
        line.cur:SetPoint("BOTTOMLEFT")
        line.cur:SetWidth(3)
        UI.Tex(line, "HIGHLIGHT", { 1, 1, 1, 0.06 }):SetAllPoints()
        line:SetScript("OnClick", function(self) P:Choose(self.index) end)
        line:SetScript("OnEnter", function(self) P.cursor = self.index; P:Paint() end)
        P.lines[i] = line
    end
    P.count = UI.Text(P, "", 10, C.dim)
    P.count:SetPoint("BOTTOMLEFT", 8, 6)
    P:SetHeight(38 + PICK_ROWS * PICK_RH + 22)
    P:EnableMouseWheel(true)
    P:SetScript("OnMouseWheel", function(_, d)
        P.offset = math.max(0, math.min(math.max(0, #P.results - PICK_ROWS), P.offset - d * 3))
        P:Paint()
    end)

    function P:Search()
        local q = self.box.eb:GetText():lower():gsub("%s+", "")
        self.hint:SetShown(q == "")
        local out = {}
        for order, name in ipairs(NS.Media.List(self.kind)) do
            local score, pos = NS.Catalog.Fuzzy(q, name)
            if not score and q ~= "" then
                -- or the addon it comes from ("ellesmere", "bigwigs")
                local s2 = NS.Catalog.Fuzzy(q, NS.Media.Source(self.kind, name))
                if s2 then score, pos = s2 - 1000, nil end
            end
            if score then out[#out + 1] = { name = name, score = score, pos = pos, order = order } end
        end
        if q ~= "" then
            table.sort(out, function(a, b)
                if a.score ~= b.score then return a.score > b.score end
                return a.order < b.order
            end)
        end
        self.results = out
        self.offset, self.cursor = 0, 1
        -- with nothing typed, start at the current one
        if q == "" then
            for i, r in ipairs(out) do
                if r.name == self.get() then
                    self.cursor = i
                    self.offset = math.max(0, math.min(#out - PICK_ROWS, i - math.ceil(PICK_ROWS / 2)))
                end
            end
        end
        self:Paint()
    end
    function P:Paint()
        local cur = self.get()
        for i, line in ipairs(self.lines) do
            local idx = self.offset + i
            local r = self.results[idx]
            line.index = idx
            line:SetShown(r ~= nil)
            if r then
                PaintMedia(line, self.kind, r.name, self.tint, NS.Catalog.Highlight(r.name, r.pos, "4fc3f7"))
                line.sel:SetShown(idx == self.cursor)
                line.cur:SetShown(r.name == cur)
            end
        end
        self.count:SetText(#self.results == 0 and "No match" or
            ("%d %s  ·  Up/Down, Enter  ·  wheel to scroll"):format(#self.results, self.kind == "font" and "fonts" or "textures"))
    end
    function P:Move(d)
        if #self.results == 0 then return end
        self.cursor = math.max(1, math.min(#self.results, self.cursor + d))
        if self.cursor <= self.offset then self.offset = self.cursor - 1
        elseif self.cursor > self.offset + PICK_ROWS then self.offset = self.cursor - PICK_ROWS end
        self:Paint()
    end
    function P:Choose(i)
        local r = self.results[i]
        if not r then return end
        self:Hide()
        self.set(r.name)
        UI.RefreshAll()
    end
    box.eb:SetScript("OnTextChanged", function() P:Search() end)
    box.eb:SetScript("OnEnterPressed", function() P:Choose(P.cursor) end)
    box.eb:SetScript("OnEscapePressed", function() P:Hide() end)
    box.eb:SetScript("OnKeyDown", function(_, key)
        if key == "UP" then P:Move(-1) elseif key == "DOWN" then P:Move(1)
        elseif key == "PAGEUP" then P:Move(-PICK_ROWS) elseif key == "PAGEDOWN" then P:Move(PICK_ROWS) end
    end)
    box.eb:SetScript("OnTabPressed", function() P:Move(IsShiftKeyDown() and -1 or 1) end)
    -- the button went away (window closed, tab switched): close with it
    P:SetScript("OnUpdate", function(self)
        if not (self.owner and self.owner:IsVisible()) then self:Hide() end
    end)
    return P
end

-- kind: "font" | "statusbar"; tint(): the colour a texture is shown in
function UI.MediaPicker(parent, width, kind, get, set, tint)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 220, 26)
    b.bg = UI.Tex(b, "BACKGROUND", C.field)
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    local line = MediaLine(b, 26)
    line:SetPoint("TOPLEFT")
    line:SetPoint("BOTTOMRIGHT", -20, 0)
    line:EnableMouse(false)
    b.arrow = Chevron(b, "RIGHT", -11)
    b:SetScript("OnEnter", function() b.outline(C.accent); b.arrow(C.accent) end)
    b:SetScript("OnLeave", function() b.outline(C.edge); b.arrow(C.dim) end)
    b:SetScript("OnClick", function()
        picker = picker or BuildPicker()
        if picker:IsShown() and picker.owner == b then picker:Hide() return end
        picker.owner, picker.kind, picker.get, picker.set, picker.tint = b, kind, get, set, tint
        picker:SetScale(b:GetEffectiveScale() / UIParent:GetEffectiveScale())
        picker:SetWidth(math.max(b:GetWidth(), 300))
        picker:ClearAllPoints()
        picker:SetPoint("TOPRIGHT", b, "BOTTOMRIGHT", 0, -2)
        picker.box.eb:SetText("")
        picker:Show()
        picker:Search()
        picker.box.eb:SetFocus()
    end)
    function b:Refresh()
        local name = get()
        PaintMedia(line, kind, name or "?", tint)
    end
    function b:Enable(on) Dim(b, on) end
    return b
end

-- a dropdown that runs actions: build(root) fills Blizzard's menu
function UI.MenuButton(parent, width, text, build)
    local b = UI.Dropdown(parent, width, function() return {} end, function() end, function() end)
    b:SetScript("OnClick", function()
        MenuUtil.CreateContextMenu(b, function(_, root)
            root:SetScrollMode(360)
            build(root)
        end)
    end)
    function b:Refresh() b.label:SetText(type(text) == "function" and text() or text) end
    return b
end

function UI.Swatch(parent, get, set, hasAlpha)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(22, 22)
    local swOutline = UI.Outline(b, C.edge)
    b:SetScript("OnEnter", function() swOutline(C.accent) end)
    b:SetScript("OnLeave", function() swOutline(C.edge) end)
    b.color = UI.Tex(b, "ARTWORK", { 1, 1, 1, 1 })
    b.color:SetPoint("TOPLEFT", 2, -2)
    b.color:SetPoint("BOTTOMRIGHT", -2, 2)
    function b:Refresh()
        local c = get() or { 1, 1, 1, 1 }
        b.color:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
    end
    function b:Enable(on) Dim(b, on) end
    b:SetScript("OnClick", function()
        local c = get() or { 1, 1, 1, 1 }
        local r, g, bl, a = c[1], c[2], c[3], c[4] or 1
        local function Take()
            local nr, ng, nb = ColorPickerFrame:GetColorRGB()
            set({ nr, ng, nb, hasAlpha and ColorPickerFrame:GetColorAlpha() or 1 })
            b:Refresh()
        end
        ColorPickerFrame:SetupColorPickerAndShow({
            r = r, g = g, b = bl, opacity = a, hasOpacity = hasAlpha,
            swatchFunc = Take, opacityFunc = Take,
            cancelFunc = function() set({ r, g, bl, a }); b:Refresh() end,
        })
    end)
    return b
end

-- an edit box committing on Enter / leaving it
function UI.Edit(parent, width, get, set, numeric)
    local f = UI.Field(parent, width or 170, 22)
    if numeric then f.eb:SetNumeric(true) end
    local function Commit()
        set(f.eb:GetText())
        UI.RefreshAll()
    end
    f.eb:SetScript("OnEnterPressed", function(e) e:ClearFocus() end)
    f.eb:SetScript("OnEscapePressed", function(e) e:SetText(get() or ""); e:ClearFocus() end)
    f.eb:HookScript("OnEditFocusLost", Commit)
    function f:Refresh() if not f.eb:HasFocus() then f.eb:SetText(get() or "") end end
    function f:Enable(on) Dim(f, on); f.eb:EnableMouse(on) end
    return f
end

----------------------------------------------------------------------------
-- Refresh registry and search index
----------------------------------------------------------------------------

UI.refreshers = {}
UI.index = {}        -- { label, page, tab, form, cell }

function UI.RefreshAll()
    for _, fn in ipairs(UI.refreshers) do fn() end
    if UI.onRefresh then UI.onRefresh() end
end

----------------------------------------------------------------------------
-- Form: settings in two columns of cards, under small section labels
----------------------------------------------------------------------------

local Form = {}
Form.__index = Form

-- scroll: the ScrollFrame holding `parent` (for search jumps)
function UI.Form(parent, width, page, tab, scroll)
    return setmetatable({ parent = parent, width = width, y = -6, col = 0, page = page, tab = tab, scroll = scroll }, Form)
end

local ROW_H, GAP = 40, 8

function Form:NewLine()
    if self.col == 1 then
        self.y = self.y - ROW_H - 2
        self.col = 0
    end
end

-- a section title: an accent tick, the title, a hairline to the edge
function Form:Section(title)
    self:NewLine()
    self.y = self.y - 14
    local tick = UI.Tex(self.parent, "ARTWORK", C.accent)
    tick:SetSize(3, 11)
    tick:SetPoint("TOPLEFT", 2, self.y - 1)
    local fs = UI.Text(self.parent, title:upper(), 11, C.dim)
    fs:SetPoint("TOPLEFT", 12, self.y)
    local rule = UI.Tex(self.parent, "ARTWORK", C.line)
    rule:SetHeight(1)
    rule:SetPoint("LEFT", fs, "RIGHT", 10, 0)
    rule:SetPoint("RIGHT", self.parent, "LEFT", self.width, 0)
    self.y = self.y - 22
end

-- a card cell, half or full width; returns the cell and its width
function Form:Cell(full)
    local half = (self.width - GAP) / 2
    local x, w
    if full then
        self:NewLine()
        x, w = 0, self.width
    else
        x = self.col == 0 and 0 or half + GAP
        w = half
    end
    local cell = CreateFrame("Frame", nil, self.parent)
    cell:SetPoint("TOPLEFT", x, self.y)
    cell:SetSize(w, ROW_H)
    cell.bg = UI.Tex(cell, "BACKGROUND", C.card)
    cell.bg:SetAllPoints()
    UI.Outline(cell, { 1, 1, 1, 0.045 })
    cell.flash = UI.Tex(cell, "BORDER", C.accentSoft)
    cell.flash:SetAllPoints()
    cell.flash:Hide()
    cell.y = self.y
    if full then
        self.y = self.y - ROW_H - 2
    elseif self.col == 0 then
        self.col = 1
    else
        self.col = 0
        self.y = self.y - ROW_H - 2
    end
    return cell, w
end

-- label: text, or function returning it. build(cell, width) -> widget
-- placed at the cell's right. enabled(): optional. full: span both columns.
function Form:Row(label, build, enabled, full)
    local cell, w = self:Cell(full)
    local fs = UI.Text(cell, type(label) == "function" and "" or label, 12, C.text)
    fs:SetPoint("LEFT", 12, 0)
    local widget = build(cell, w)
    if widget then
        widget:SetPoint("RIGHT", cell, "RIGHT", -10, 0)
        fs:SetPoint("RIGHT", widget, "LEFT", -8, 0)
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if not self.parent:IsVisible() then return end
        if type(label) == "function" then fs:SetText(label()) end
        local on = not enabled or enabled()
        fs:SetTextColor(unpack(on and C.text or C.dim))
        if widget then
            widget:Refresh()
            widget:Enable(on)
        end
    end
    if type(label) == "string" then
        UI.index[#UI.index + 1] = { label = label, page = self.page, tab = self.tab, form = self, cell = cell }
    end
    return widget, cell
end

-- a line of text across the form (fn() -> text)
function Form:Note(fn, height)
    self:NewLine()
    local fs = UI.Text(self.parent, "", 11, C.dim)
    fs:SetPoint("TOPLEFT", 4, self.y - 2)
    fs:SetPoint("RIGHT", self.parent, "RIGHT", -4, 0)
    fs:SetWordWrap(true)
    UI.refreshers[#UI.refreshers + 1] = function()
        if self.parent:IsVisible() then fs:SetText(fn() or "") end
    end
    self.y = self.y - (height or 22)
end

-- buttons in a row: { { text, onClick, enabled, width, style }, ... }
function Form:Buttons(list)
    self:NewLine()
    local x = 0
    for _, def in ipairs(list) do
        local b
        b = UI.Button(self.parent, def[1], def[4] or 130, 24, function()
            def[2](b)       -- the button, for a menu to open from
            UI.RefreshAll()
        end, def[5])
        b:SetPoint("TOPLEFT", x, self.y)
        local enabled = def[3]
        UI.refreshers[#UI.refreshers + 1] = function()
            if self.parent:IsVisible() then b:Enable(not enabled or enabled()) end
        end
        x = x + (def[4] or 130) + 6
    end
    self.y = self.y - 30
end

-- a free block across the form: build(frame, width) fills it; height may be
-- changed later with frame:SetHeight (the form doesn't move what follows)
function Form:Block(height, build)
    self:NewLine()
    local fr = CreateFrame("Frame", nil, self.parent)
    fr:SetPoint("TOPLEFT", 0, self.y)
    fr:SetSize(self.width, height)
    build(fr, self.width)
    self.y = self.y - height - 6
    return fr
end

-- a multi-line text box: returns its frame and EditBox
function UI.TextArea(parent, width, height, placeholder)
    local area = CreateFrame("Frame", nil, parent)
    area:SetSize(width, height)
    area.bg = UI.Tex(area, "BACKGROUND", C.field)
    area.bg:SetAllPoints()
    local outline = UI.Outline(area, C.edge)
    local sf = CreateFrame("ScrollFrame", nil, area, "ScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 8, -8)
    sf:SetPoint("BOTTOMRIGHT", -26, 8)
    local eb = CreateFrame("EditBox", nil, sf)
    eb:SetMultiLine(true)
    eb:SetAutoFocus(false)
    UI.SetFont(eb, 11)
    eb:SetTextColor(unpack(C.text))
    eb:SetWidth(width - 40)
    eb:SetScript("OnEscapePressed", function(e) e:ClearFocus() end)
    eb:SetScript("OnEditFocusGained", function() outline(C.accent) end)
    eb:SetScript("OnEditFocusLost", function() outline(C.edge) end)
    sf:SetScrollChild(eb)
    local hint = UI.Text(area, placeholder or "", 12, C.faint)
    hint:SetPoint("TOPLEFT", 10, -10)
    eb:HookScript("OnTextChanged", function(e) hint:SetShown(e:GetText() == "") end)
    area:EnableMouse(true)
    area:SetScript("OnMouseDown", function() eb:SetFocus() end)
    area.eb = eb
    return area, eb
end

function Form:Finish()
    self:NewLine()
    self.parent:SetHeight(-self.y + 12)
end

-- scroll the form to a cell and flash it
function UI.Reveal(entry)
    local cell = entry.cell
    if entry.form.scroll then
        local max = entry.form.scroll:GetVerticalScrollRange()
        entry.form.scroll:SetVerticalScroll(math.max(0, math.min(max, -cell.y - 20)))
    end
    cell.flash:Show()
    cell.flash:SetAlpha(1)
    local t = 0
    cell:SetScript("OnUpdate", function(_, dt)
        t = t + dt
        cell.flash:SetAlpha(math.max(0, 1 - t / 1.4))
        if t > 1.4 then
            cell.flash:Hide()
            cell:SetScript("OnUpdate", nil)
        end
    end)
end

----------------------------------------------------------------------------
-- A scrolling page body
----------------------------------------------------------------------------

function UI.ScrollBody(parent, width)
    local sf = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(width, 1)
    sf:SetScrollChild(content)
    return sf, content
end

----------------------------------------------------------------------------
-- A small modal dialog in the options look (instead of Blizzard's popups):
-- a title, a wrapped text, an optional edit box, and a main and a cancel
-- button. One frame, built on first use and reused.
--   UI.Dialog{ title, text, edit = "initial text" (nil: no edit box),
--              accept = "OK", cancel = "Cancel", danger = true (a red main button),
--              onAccept = function(text) ... end, owner = frame, onCancel = fn }
-- onAccept may return false and a reason: the dialog stays open and shows it.
-- Keys go through a focused edit box (the visible one, or a hidden one when
-- there is none): Enter accepts and Escape cancels, so only the dialog
-- closes, and no SetPropagateKeyboardInput (restricted in combat) is needed.
-- Nothing here is protected, so a dialog can be used with the mouse in combat.
-- But it holds the keyboard and the clicks on the world, so one that is open
-- when combat starts is cancelled (the player must keep moving and casting);
-- one the player opens during combat stays.
----------------------------------------------------------------------------

local dialog                                    -- the one dialog frame
local dialogOwners = setmetatable({}, { __mode = "k" })
local DLG_W, DLG_PAD = 380, 18

local function BuildDialog()
    -- blocks and dims what is behind; a click on it accepts nothing
    local catcher = CreateFrame("Button", nil, UIParent)
    catcher:SetAllPoints(UIParent)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:SetFrameLevel(100)
    catcher:EnableMouse(true)
    catcher:EnableMouseWheel(true)
    catcher:SetScript("OnMouseWheel", function() end)
    catcher:Hide()
    UI.Tex(catcher, "BACKGROUND", { 0, 0, 0, 0.55 }):SetAllPoints()

    local D = CreateFrame("Frame", nil, UIParent)
    D:SetFrameStrata("FULLSCREEN_DIALOG")
    D:SetFrameLevel(110)
    D:SetClampedToScreen(true)
    D:EnableMouse(true)
    D:SetWidth(DLG_W)
    D:Hide()
    D.catcher = catcher
    UI.Tex(D, "BACKGROUND", C.raised):SetAllPoints()
    D.outline = UI.Outline(D, C.accent)

    D.bar = UI.Tex(D, "ARTWORK", C.accent)
    D.bar:SetSize(3, 16)
    D.bar:SetPoint("TOPLEFT", DLG_PAD, -DLG_PAD)
    D.title = UI.Text(D, "", 15, C.text)
    D.title:SetPoint("LEFT", D.bar, "RIGHT", 8, 0)
    D.title:SetPoint("RIGHT", D, "RIGHT", -DLG_PAD, 0)
    local rule = UI.Tex(D, "ARTWORK", C.line)
    rule:SetPoint("TOPLEFT", DLG_PAD, -(DLG_PAD + 24))
    rule:SetPoint("TOPRIGHT", -DLG_PAD, -(DLG_PAD + 24))
    rule:SetHeight(1)

    D.body = UI.Text(D, "", 12, C.text)
    D.body:SetWordWrap(true)
    D.body:SetJustifyV("TOP")
    D.body:SetWidth(DLG_W - 2 * DLG_PAD)

    D.field = UI.Field(D, DLG_W - 2 * DLG_PAD, 26)
    -- the hidden edit box that takes the keys when there is no visible one
    D.hidden = CreateFrame("EditBox", nil, D)
    D.hidden:SetSize(1, 1)
    D.hidden:SetPoint("TOPLEFT", D, "TOPLEFT", 0, 0)
    D.hidden:SetAlpha(0)
    D.hidden:SetAutoFocus(false)
    UI.SetFont(D.hidden, 12)

    D.err = UI.Text(D, "", 11, C.danger)
    D.err:SetWordWrap(true)
    D.err:SetJustifyV("MIDDLE")

    D.ok = UI.Button(D, "OK", 100, 26, function() D:Accept() end, "accent")
    D.okDanger = UI.Button(D, "OK", 100, 26, function() D:Accept() end, "danger")
    D.no = UI.Button(D, "Cancel", 90, 26, function() D:Cancel() end)

    -- a click on the dialog itself gives the keys back to its edit box
    D:SetScript("OnMouseDown", function() if D.eb then D.eb:SetFocus() end end)
    catcher:SetScript("OnClick", function() if D.eb then D.eb:SetFocus() end end)

    for _, eb in ipairs({ D.field.eb, D.hidden }) do
        eb:SetScript("OnEnterPressed", function() D:Accept() end)
        eb:SetScript("OnEscapePressed", function() D:Cancel() end)
        eb:SetScript("OnTextChanged", function(_, user) if user then D.err:SetText("") end end)
        -- the keys stay with the dialog while it is open
        eb:SetScript("OnEditFocusLost", function(self)
            if D:IsShown() and D.eb == self then
                C_Timer.After(0, function()
                    if D:IsShown() and D.eb == self and not self:HasFocus() then self:SetFocus() end
                end)
            end
        end)
    end

    D:RegisterEvent("PLAYER_REGEN_DISABLED")
    D:SetScript("OnEvent", function(self) if self:IsShown() then self:Cancel() end end)

    function D:Close()
        self.opts, self.owner = nil, nil
        self.eb = nil
        catcher:Hide()
        self:Hide()
    end

    function D:Cancel()
        local o = self.opts
        self:Close()
        if o and o.onCancel then xpcall(o.onCancel, geterrorhandler()) end
    end

    function D:Accept()
        local o = self.opts
        if not o then return end
        local text = self.hasEdit and self.eb:GetText() or nil
        local ok, accepted, why = xpcall(o.onAccept or function() end, geterrorhandler(), text)
        if self.opts ~= o then return end           -- onAccept opened another dialog
        if ok and accepted == false then
            self.err:SetText(type(why) == "string" and why or "")
            self.eb:SetFocus()
            return
        end
        self:Close()
    end

    return D
end

function UI.Dialog(opts)
    dialog = dialog or BuildDialog()
    local D = dialog
    -- a second dialog replaces the first one; its onAccept doesn't run
    D.opts, D.owner = opts, opts.owner
    D.hasEdit = opts.edit ~= nil

    local scale = opts.owner and opts.owner.GetEffectiveScale
        and opts.owner:GetEffectiveScale() / UIParent:GetEffectiveScale() or 1
    D:SetScale(scale > 0 and scale or 1)

    D.outline(opts.danger and C.danger or C.accent)
    D.bar:SetVertexColor(unpack(opts.danger and C.danger or C.accent))
    D.title:SetText(opts.title or "")
    D.err:SetText("")

    -- the height follows the wrapped text
    D.body:ClearAllPoints()
    D.body:SetPoint("TOPLEFT", D, "TOPLEFT", DLG_PAD, -(DLG_PAD + 36))
    D.body:SetText(opts.text or "")
    local y = DLG_PAD + 36 + math.ceil(D.body:GetStringHeight()) + 12
    D.field:ClearAllPoints()
    if D.hasEdit then
        D.field:SetPoint("TOPLEFT", D, "TOPLEFT", DLG_PAD, -y)
        D.field:Show()
        y = y + 26 + 12
        D.eb = D.field.eb
        D.eb:SetText(opts.edit)
        D.hidden:Hide()
    else
        D.field:Hide()
        D.eb = D.hidden
        D.hidden:Show()
        D.hidden:SetText("")
    end
    D:SetHeight(y + 26 + DLG_PAD)

    local main = opts.danger and D.okDanger or D.ok
    D.ok:SetShown(not opts.danger)
    D.okDanger:SetShown(opts.danger == true)
    main:SetLabel(opts.accept or "OK")
    D.no:SetLabel(opts.cancel or "Cancel")
    main:ClearAllPoints()
    main:SetPoint("BOTTOMRIGHT", D, "BOTTOMRIGHT", -DLG_PAD, DLG_PAD)
    D.no:ClearAllPoints()
    D.no:SetPoint("RIGHT", main, "LEFT", -8, 0)
    -- a reason sits left of the buttons
    D.err:ClearAllPoints()
    D.err:SetPoint("BOTTOMLEFT", D, "BOTTOMLEFT", DLG_PAD, DLG_PAD)
    D.err:SetPoint("TOPRIGHT", D.no, "TOPLEFT", -10, 0)
    D.err:SetMaxLines(2)

    D:ClearAllPoints()
    D:SetPoint("CENTER", UIParent, "CENTER", 0, 80)

    -- it goes away with the window it opened from
    local owner = opts.owner
    if owner and owner.HookScript and not dialogOwners[owner] then
        dialogOwners[owner] = true
        owner:HookScript("OnHide", function()
            if dialog and dialog:IsShown() and dialog.owner == owner then dialog:Close() end
        end)
    end

    D.catcher:Show()
    D:Show()
    D.eb:SetFocus()
    if D.hasEdit then D.eb:HighlightText() end
    -- the key focus may not hold on the frame it was asked in: ask again next frame
    C_Timer.After(0, function()
        if D:IsShown() and D.opts == opts and not D.eb:HasFocus() then
            D.eb:SetFocus()
            if D.hasEdit then D.eb:HighlightText() end
        end
    end)
end
