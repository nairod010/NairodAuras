-- UIKit: the options window's look and the widgets its pages are built from (UI.*).
-- Owner: Stylist (UI). Load: part Options, after UI\Samples.lua.
-- Must not: write NairodCDMDB, call protected API in combat, or know any page's settings.
-- (T-673) A dark silver see-through theme (UI\KitCore.lua owns the palette) with black one-pixel edges and ONE
-- accent colour the player picks (NS.Kit.SetAccent / ApplyAccent). The widgets the pages are built from:
-- flat buttons with a plate hover, flat square toggles, thin sliders with a value box, flat
-- dropdowns and menus (our own, UI.Menu), a dialog (UI.Dialog), colour
-- swatches, edit boxes, and a two-column form builder whose settings can be
-- found with the search box.
-- The font is the one picked for the options window (NS.Media.UIFont).
-- Only Blizzard's plain white texture is used.
local ADDON, NS = ...

local UI = {}
NS.UI = UI

local WHITE = "Interface\\Buttons\\WHITE8X8"

-- (T-646) the colours, the font, texture, text, outline, dim and button helpers are core (UI\KitCore.lua,
-- NS.Kit), one owner: the prompt of a spec change uses them without this part. Same tables and functions here.
local Kit = NS.Kit
UI.C = Kit.C
local C = UI.C
UI.Tex = Kit.Tex
UI.SetFont = Kit.SetFont
UI.Text = Kit.Text
UI.Outline = Kit.Outline
UI.Hair = Kit.Hair                      -- (T-668) a one-screen-pixel line: UI.Hair(texture [, vertical])
UI.HoverPlate = Kit.HoverPlate          -- (T-673) the hover of a button or row: a lighter plate with a thin black edge
-- (E6, plan T-689 §5.2 D4) EllesmereUI repaints some of our widgets while the account chose it (optUI.euiSkin) and its skinning for
-- us is on: the bridge then keeps its skin object in NS.EUI.skin (nil otherwise: every call below is a no-op and the Block look is
-- unchanged). The documented primitive for the kind is called on a frame WE made, under pcall; nothing of theirs is touched. Our own
-- widgets with no matching primitive (toggle pills, sliders, colour swatches, dropdown plates, icon buttons, the sidebar) stay ours.
local function Skin(kind, frame, ...)
    local S = NS.EUI and NS.EUI.skin
    if S and frame and type(S[kind]) == "function" then
        local ok, err = pcall(S[kind], frame, ...)
        if not ok and NS.Error then NS.Error("EllesmereUI skin " .. kind, err) end
    end
end
UI.Skin = Skin

-- a plain button is skinned (S.Button); the accent and danger ones keep their colour: that is their meaning
function UI.Button(parent, text, w, h, onClick, style)
    local b = Kit.Button(parent, text, w, h, onClick, style)
    if style == nil then Skin("Button", b, { "label" }) end
    return b
end

-- Every widget is a frame with :Refresh() (show the current value) and
-- :Enable(on); the form calls both.
local Dim = Kit.Dim

----------------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------------

-- (UI.Button is NS.Kit.Button: the accent / danger / plain flat button, set up at the top)

-- One of a set of choices (the looks, Icons | Bars): a plain button that
-- shows whether it is the picked one. b:SetSelected(bool); the caller keeps
-- the state and calls it for each button of the set.
function UI.Choice(parent, text, w, h, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w or 110, h or 28)
    b.bg = UI.Tex(b, "BACKGROUND", C.plate)
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    b.label = UI.Text(b, text, 12, C.text, "CENTER")
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -6, 0)
    local selected, over = false, false
    -- (T-673) flat: a plate and a black edge; the picked one is an accent plate, the hover a lighter plate
    local function Paint()
        if selected then
            b.bg:SetVertexColor(unpack(over and C.accentHover or C.accentSoft))
            b.outline(C.edge)
            b.label:SetTextColor(unpack(C.accent))
        else
            b.bg:SetVertexColor(unpack(over and C.plateHi or C.plate))
            b.outline(C.edge)
            b.label:SetTextColor(unpack(over and { 1, 1, 1, 1 } or C.text))
        end
    end
    b:SetScript("OnEnter", function() over = true; Paint() end)
    b:SetScript("OnLeave", function() over = false; Paint() end)
    local enabled = true
    b:SetScript("OnClick", function() if enabled and onClick then onClick(b) end end)
    function b:Enable(on)
        enabled = on ~= false
        b:SetAlpha(enabled and 1 or 0.4)
    end
    function b:SetSelected(on) selected = on == true; Paint() end
    function b:SetLabel(t) b.label:SetText(t) end
    Paint()
    return b
end

-- A small status label ("7 TO ADD", "ADDED"): a tinted box with capitals.
-- chip:Set(text, tone) with tone "accent", "ok", "danger" or "dim"; chip.width
-- is the width it needs (set the frame's width from it).
local CHIP_TONES = {
    accent = { C.accentSoft, C.accentMid, C.accent },      -- (T-673: the accent tables, so a new accent shows)
    ok = { { 0.35, 0.80, 0.45, 0.14 }, { 0.35, 0.80, 0.45, 0.55 }, { 0.45, 0.88, 0.55, 1 } },
    danger = { { 0.94, 0.38, 0.38, 0.12 }, { 0.94, 0.38, 0.38, 0.55 }, { 0.94, 0.38, 0.38, 1 } },
    dim = { C.plate, C.edge, C.dim },
}
function UI.Chip(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.bg = UI.Tex(f, "BACKGROUND", C.field)
    f.bg:SetAllPoints()
    f.outline = UI.Outline(f, C.edge)
    f.label = UI.Text(f, "", 11, C.dim, "CENTER")
    f.label:SetPoint("CENTER", 0, 0)
    function f:Set(text, tone)
        local t = CHIP_TONES[tone] or CHIP_TONES.dim
        f.bg:SetVertexColor(unpack(t[1]))
        f.outline(t[2])
        f.label:SetTextColor(unpack(t[3]))
        f.label:SetText(text)
        f.width = math.ceil(f.label:GetStringWidth()) + 16
        f:SetSize(f.width, 20)
    end
    return f
end

-- a flat square switch (T-673): a track with a black edge, an accent fill when on; its square knob slides
function UI.Toggle(parent, get, set)
    local t = CreateFrame("Button", nil, parent)
    t:SetSize(36, 18)
    t.get, t.set = get, set          -- (T-691) read by Form:Row (changed marker, reset)
    local parts = {}
    parts[1] = UI.Tex(t, "BACKGROUND", C.off)
    parts[1]:SetAllPoints()
    UI.Outline(t, C.edge)
    t.knob = UI.Tex(t, "ARTWORK", { 1, 1, 1, 1 })
    t.knob:SetSize(12, 12)
    local x, goal = 3, 3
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
        local want = on and 21 or 3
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
    Skin("EditBox", eb, { noBorder = true })        -- (E6) our field keeps its own edge (accent while focused); no second border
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
    f.get, f.set = get, set          -- (T-691)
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
    -- (T-673) a flat square thumb with a black edge; it takes the accent while the mouse is on the slider
    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture(WHITE)
    thumb:SetVertexColor(1, 1, 1, 1)
    thumb:SetSize(8, 14)
    s:SetThumbTexture(thumb)
    local rim = s:CreateTexture(nil, "ARTWORK")
    rim:SetTexture(WHITE)
    rim:SetVertexColor(unpack(C.edge))
    rim:SetPoint("TOPLEFT", thumb, "TOPLEFT", -1, 1)
    rim:SetPoint("BOTTOMRIGHT", thumb, "BOTTOMRIGHT", 1, -1)
    s:SetScript("OnEnter", function() thumb:SetVertexColor(unpack(C.accent)) end)
    s:SetScript("OnLeave", function() thumb:SetVertexColor(1, 1, 1, 1) end)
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
        if f.changed then f.changed() end       -- (T-691) the row's changed marker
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
    -- (T-691) a unit suffix after the value ("%", "px"): the frame grows by its width
    function f.SetUnit(u)
        if f.unitText or type(u) ~= "string" then return end
        f.unitText = UI.Text(f, u, 11, C.dim)
        f.unitText:SetPoint("LEFT", box, "RIGHT", 3, 0)
        f:SetWidth(f:GetWidth() + 5 + 7 * #u)
    end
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

-- A flat dropdown: items() -> { { text, value }, ... }. Opens UI.Menu.
function UI.Dropdown(parent, width, items, get, set)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 170, 22)
    b.get, b.set = get, set          -- (T-691)
    -- the text the menu shows for a stored value (a "Default: x" tooltip)
    function b.NameOf(v)
        for _, it in ipairs(items()) do
            if it[2] == v then return it[1] end
        end
    end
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
        UI.Menu(b, function(root)
            root:SetScrollMode(320)
            for _, it in ipairs(items()) do
                root:CreateRadio(it[1], function() return get() == it[2] end, function()
                    set(it[2])
                    UI.RefreshAll()
                end)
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

-- (T-297) the "no value" entry of a picker that has one ("Same as all bars"): the label, no strip
local function PaintNone(line, label)
    UI.SetFont(line.text, 12, "")
    line.strip:Hide()
    line.text:SetText(label)
    if line.src then line.src:Hide() end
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
        UI.SetFont(line.src, 11, "OUTLINE")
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
        UI.HoverPlate(line)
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
        -- (T-297) a picker with a "no value" entry (set(nil)) lists it first
        if self.none and (q == "" or NS.Catalog.Fuzzy(q, self.none)) then
            out[1] = { name = false, score = math.huge, order = 0 }
        end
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
            local now = self.get()
            for i, r in ipairs(out) do
                if r.name == now or (r.name == false and now == nil) then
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
                if r.name == false then
                    PaintNone(line, self.none)
                else
                    PaintMedia(line, self.kind, r.name, self.tint, NS.Catalog.Highlight(r.name, r.pos, "4fc3f7"))
                end
                line.sel:SetShown(idx == self.cursor)
                line.cur:SetShown(r.name == cur or (r.name == false and cur == nil))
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
        self.set(r.name or nil)                       -- (the "no value" entry is false in the list)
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

-- kind: "font" | "statusbar"; tint(): the colour a texture is shown in; none (T-297, optional): the text
-- of a first entry that sets nil ("Same as all bars"); get() answers nil while it is the one picked
function UI.MediaPicker(parent, width, kind, get, set, tint, none)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 220, 26)
    b.get, b.set = get, set          -- (T-691)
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
        picker.owner, picker.kind, picker.get, picker.set, picker.tint, picker.none = b, kind, get, set, tint, none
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
        if name == nil and none then PaintNone(line, none) return end
        PaintMedia(line, kind, name or "?", tint)
    end
    function b:Enable(on) Dim(b, on) end
    return b
end

-- a dropdown that runs actions: build(root) fills the UI.Menu
function UI.MenuButton(parent, width, text, build)
    local b = UI.Dropdown(parent, width, function() return {} end, function() end)
    b:SetScript("OnClick", function()
        UI.Menu(b, function(root)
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
    b.get, b.set = get, set          -- (T-691)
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
            if b.changed then b.changed() end
        end
        ColorPickerFrame:SetupColorPickerAndShow({
            r = r, g = g, b = bl, opacity = a, hasOpacity = hasAlpha,
            swatchFunc = Take, opacityFunc = Take,
            cancelFunc = function()
                set({ r, g, bl, a })
                b:Refresh()
                if b.changed then b.changed() end
            end,
        })
    end)
    return b
end

-- an edit box committing on Enter / leaving it
function UI.Edit(parent, width, get, set, numeric)
    local f = UI.Field(parent, width or 170, 22)
    f.get, f.set = get, set          -- (T-691)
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
UI.sections = {}     -- the same, for the section titles (not searched; O.GoTo jumps to them)

-- (T-691) Rows marked `reload` (Form:Row opts): UI.reloadNeeded is true while any of them holds another value than
-- it had when the window first showed it. Re-evaluated by UI.RefreshAll and by a row's own change; when it flips,
-- UI.onReload(flag) is called (the window header reads it).
UI.reloadNeeded = false
local reloadRows = {}
function UI.EvalReload()
    local need = false
    for _, r in ipairs(reloadRows) do
        if r.dirty then need = true break end
    end
    if need ~= UI.reloadNeeded then
        UI.reloadNeeded = need
        if UI.onReload then UI.onReload(need) end
    end
end

function UI.RefreshAll()
    for _, fn in ipairs(UI.refreshers) do fn() end
    UI.EvalReload()
    if UI.onRefresh then UI.onRefresh() end
end

----------------------------------------------------------------------------
-- Form: settings in two columns of cards, under small section labels
----------------------------------------------------------------------------

-- (T-734) The form keeps its items (section title, row card, note, buttons, block) in build order, each with the height it takes,
-- and Form:Relayout puts them again from the top: a folded section's items and a note with no text take no room, and the
-- scroll child's height follows. The running y is self.cy (the form's own); a page that reads or writes `form.y` (a frame of its
-- own under the form, a holder lower on the page: AddPage, GeneralPage, PowerPage, ProfilesPage) makes the form `rigid`: it is
-- laid out once as before (no fold, no collapsing note), because what the page put by hand would not move with it.
local Form = {}
Form.__index = function(t, k)
    local v = Form[k]
    if v ~= nil then return v end
    if k == "y" then
        rawset(t, "rigid", true)
        return rawget(t, "cy")
    end
end
Form.__newindex = function(t, k, v)
    if k == "y" then
        rawset(t, "cy", v)
        rawset(t, "rigid", true)
    else
        if k == "offset" then rawset(t, "rigid", true) end     -- (a form drawn in a holder lower on the page)
        rawset(t, k, v)
    end
end

-- (T-691) one setting per row: the columns a form has unless its page asks for 2 (o.cols)
local FORM_COLS = 1

-- scroll: the ScrollFrame holding `parent` (for search jumps); o.cols: 1 (default) or 2 (two half-width cards per line)
function UI.Form(parent, width, page, tab, scroll, o)
    local cols = o and o.cols == 2 and 2 or FORM_COLS
    return setmetatable({ parent = parent, width = width, cy = -6, col = 0, page = page, tab = tab, scroll = scroll,
        cols = cols, items = {}, byCell = {}, rigid = cols == 2 or nil }, Form)
end

local ROW_H, GAP = 40, 8

function Form:NewLine()
    if self.cols == 2 and self.col == 1 then
        self.cy = self.cy - ROW_H - 2
        self.col = 0
    end
end

-- (T-734) one item: top = where it starts, h = the room it takes, objs = every frame / region of it (hidden together),
-- place(top) anchors them all (the first build calls it too), cell = the row card the search can jump to
function Form:Track(h, objs, place, cell)
    local it = { top = self.cy, h = h, objs = objs, place = place, sec = self.sec }
    self.items[#self.items + 1] = it
    if cell then self.byCell[cell] = it end
    place(it.top)
    return it
end

-- the chevron of a section title: two lines, pointing down while open and right while folded (as the sidebar's)
function Form.Arrow(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(12, 12)
    local a, b = UI.Tex(f, "ARTWORK", C.dim), UI.Tex(f, "ARTWORK", C.dim)
    a:SetSize(7, 1.5)
    b:SetSize(7, 1.5)
    a:SetRotation(math.rad(-45))
    b:SetRotation(math.rad(45))
    function f:Set(open)
        a:ClearAllPoints()
        b:ClearAllPoints()
        if open then
            a:SetPoint("CENTER", f, "CENTER", -2, 0)
            b:SetPoint("CENTER", f, "CENTER", 2, 0)
        else
            a:SetPoint("CENTER", f, "CENTER", -1, 2)
            b:SetPoint("CENTER", f, "CENTER", -1, -2)
        end
    end
    function f:Tint(c)
        a:SetVertexColor(unpack(c))
        b:SetVertexColor(unpack(c))
    end
    f:Set(true)
    return f
end

-- is the section's switch on (a section with no switch is always on)? Rows read it to dim themselves
function Form.SecOn(sec)
    return not (sec and sec.switch) or sec.switch.get() == true
end

-- (T-739) the rows of a section that a Reset would put back: changed, enabled, and not hidden by the page itself (a fold hides
-- a row too, but the link must show on a folded section: the item's own shown flag tells the two apart). The link follows.
function Form.SecCount(sec)
    if not (sec and sec.rows) then return end
    local n = 0
    for _, r in ipairs(sec.rows) do
        local it = r.form.byCell[r.cell]
        local visible = (it and it.shown == false) or r.cell:IsShown()
        r.active = (r.changed and r.on and visible) and true or false
        if r.active then n = n + 1 end
    end
    sec.nActive = n
    sec.rb:SetShown(n > 0)
end

-- the saved fold of a section key: true (folded), false (opened by hand), nil (never touched). NS.acct.optUI.secFold[key]
function Form.SavedFold(key)
    local ui = NS.acct and NS.acct.optUI
    local sf = type(ui) == "table" and ui.secFold
    if type(sf) == "table" then return sf[key] end
end

-- Put every item again from the top. Skips the hidden ones (a folded section's, a note with no text), sets the scroll child's
-- height. Not while the form is rigid or not finished.
function Form:Relayout()
    if self.rigid or not self.finished then return end
    local y = -6
    for _, it in ipairs(self.items) do
        local sec = it.sec
        local hide = it.empty == true or (sec ~= nil and sec.folded and not it.header)
        if hide then
            if it.shown ~= false then
                for _, o in ipairs(it.objs) do o:Hide() end
                it.shown = false
            end
        else
            if it.shown == false then
                for _, o in ipairs(it.objs) do o:Show() end
                it.shown = nil
            end
            it.top = y
            it.place(y)
            if it.header then sec.chev:Set(not sec.folded) end
            y = y - it.h
        end
    end
    self.cy = y
    self.parent:SetHeight(-y + 12)
end

-- fold or unfold a section by hand: saved through NS.Set (optUI and secFold are created on the first write), then the form is
-- laid out again and every page refreshed (the rows a page hides itself come back right)
function Form:SetFold(sec, folded)
    sec.folded = folded
    local acct = NS.acct
    if acct then
        if type(acct.optUI) ~= "table" then NS.Set(acct, "optUI", {}, "none") end
        local ui = acct.optUI
        if type(ui) == "table" then
            if type(ui.secFold) ~= "table" then NS.Set(ui, "secFold", {}, "none") end
            if type(ui.secFold) == "table" then
                NS.Set(ui.secFold, sec.key, folded and true or (sec.defFold and false) or nil, "none")
            end
        end
    end
    self:Relayout()
    UI.RefreshAll()
end

-- a search jump to a row inside a folded section opens the section first; true when it did (the caller scrolls a frame later,
-- once the scroll child has its new height)
function Form:UnfoldFor(cell)
    local it = self.byCell[cell]
    if not (it and it.sec and it.sec.folded) or self.rigid or not self.finished then return false end
    self:SetFold(it.sec, false)
    return true
end

-- a section title: an accent tick, a chevron, the title, a hairline to the edge. Every titled section can be folded (click the
-- title; starts open, saved per section). opts (optional): key = the saved key (default: the form's page id .. ":" .. title),
-- fold = true starts it folded while nothing is saved, switch = { get = fn, set = fn } a switch at the right of the title (the
-- section's rows read as disabled while it is off), reset = fn a "Reset" button behind a confirm (fn puts the section back).
function Form:Section(title, opts)
    opts = opts or {}
    self:NewLine()
    local parent, width = self.parent, self.width
    local sw = type(opts.switch) == "table" and type(opts.switch.get) == "function" and type(opts.switch.set) == "function"
        and opts.switch or nil
    local sec = { title = title, key = opts.key or ((self.page or "") .. ":" .. title), switch = sw, titleX = 12,
        defFold = opts.fold == true }
    local saved = Form.SavedFold(sec.key)
    if saved == nil then saved = sec.defFold end
    sec.folded = saved == true
    self.sec = sec
    -- T-224: a section can be jumped to (the interactive preview, O.GoTo), like a setting row:
    -- a cell at the section's place with a flash. Not in UI.index, so the search ignores it.
    local cell = CreateFrame("Frame", nil, parent)
    cell:SetSize(width, 24)
    cell.flash = UI.Tex(cell, "BORDER", C.accentSoft)
    cell.flash:SetAllPoints()
    cell.flash:Hide()
    UI.sections[#UI.sections + 1] = { label = title, page = self.page, tab = self.tab, form = self, cell = cell }
    local tick = UI.Tex(parent, "ARTWORK", C.accent)
    tick:SetSize(3, 11)
    local strip = CreateFrame("Button", nil, parent)         -- the click area of the title (foldable forms only)
    strip:SetSize(width, 22)
    local chev = Form.Arrow(parent)
    local fs = UI.Text(parent, title:upper(), 11, C.dim)
    local rule = UI.Tex(parent, "ARTWORK", C.line)
    UI.Hair(rule)
    sec.chev, sec.strip = chev, strip
    local objs = { cell, tick, strip, chev, fs, rule }
    local right = 0                                          -- the room the controls at the right take
    local sww, rb
    if sw then
        sww = UI.Toggle(parent, sw.get, sw.set)
        sww:SetFrameLevel(strip:GetFrameLevel() + 2)
        UI.refreshers[#UI.refreshers + 1] = function() if parent:IsVisible() then sww:Refresh() end end
        objs[#objs + 1] = sww
        right = right + 44
    end
    -- (T-738) the Reset link: with opts.reset = fn it is always there and runs the page's fn; without, it is automatic: it shows
    -- while one of the section's rows that has a default is changed and enabled (sec.nActive, kept by Form:Row's Update, no
    -- polling) and puts those rows back through each row's own reset (sec.rows)
    local custom = type(opts.reset) == "function"
    rb = CreateFrame("Button", nil, parent)
    rb:SetSize(46, 18)
    rb:SetFrameLevel(strip:GetFrameLevel() + 2)
    local label = UI.Text(rb, "Reset", 11, C.dim, "CENTER")
    label:SetPoint("CENTER")
    rb:SetScript("OnEnter", function() label:SetTextColor(unpack(C.accent)) end)
    rb:SetScript("OnLeave", function() label:SetTextColor(unpack(C.dim)) end)
    if custom then
        rb:SetScript("OnClick", function()
            UI.Confirm("Reset " .. title, "Put every setting in this section back to its default?", opts.reset, "Reset")
        end)
    else
        sec.rows, sec.nActive, sec.rb = {}, 0, rb
        rb:Hide()
        rb:SetScript("OnClick", function()
            if InCombatLockdown() then return end
            UI.Confirm("Reset " .. title, "Put the changed settings in this section back to their defaults?", function()
                local todo = {}                          -- (the rows to reset, taken before the first one is written)
                for _, r in ipairs(sec.rows) do
                    if r.active then todo[#todo + 1] = r end
                end
                for _, r in ipairs(todo) do r.apply() end
                UI.RefreshAll()
            end, "Reset")
        end)
    end
    objs[#objs + 1] = rb
    -- (T-739) the link's room in the title line is kept only where a Reset can show: a page's own fn, or a section with a row
    -- that has a default (known when the form is laid out; Finish places the titles again)
    self.secs = self.secs or {}
    self.secs[#self.secs + 1] = sec
    strip:SetScript("OnEnter", function() if self.finished and not self.rigid then fs:SetTextColor(unpack(C.text)); chev:Tint(C.text) end end)
    strip:SetScript("OnLeave", function() fs:SetTextColor(unpack(C.dim)); chev:Tint(C.dim) end)
    strip:SetScript("OnClick", function()
        if self.finished and not self.rigid then self:SetFold(sec, not sec.folded) end
    end)
    chev:Hide()                                              -- (shown at Finish, when the form is known to be foldable)
    strip:Hide()
    local it = self:Track(36, objs, function(t)
        local y = t - 14
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", 0, y + 4)
        cell.y = y
        tick:ClearAllPoints()
        tick:SetPoint("TOPLEFT", 2, y - 1)
        strip:ClearAllPoints()
        strip:SetPoint("TOPLEFT", 0, y + 3)
        chev:ClearAllPoints()
        chev:SetPoint("TOPLEFT", 7, y + 0.5)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", sec.titleX, y)
        if sww then sww:ClearAllPoints(); sww:SetPoint("TOPRIGHT", parent, "TOPLEFT", width - 6, y + 2) end
        if rb then rb:ClearAllPoints(); rb:SetPoint("TOPRIGHT", parent, "TOPLEFT", width - 6 - (sww and 44 or 0), y + 1) end
        rule:ClearAllPoints()
        rule:SetPoint("LEFT", fs, "RIGHT", 10, 0)
        local room = right + ((custom or (sec.rows and #sec.rows > 0)) and 54 or 0)
        rule:SetWidth(math.max(8, width - (room > 0 and room + 6 or 0) - sec.titleX - fs:GetStringWidth() - 10))
    end)
    it.header = true
    self.byCell[cell] = it                                   -- (T-739) a jump to the title opens the section: UnfoldFor
    self.cy = self.cy - 36
end

-- a card cell, half or full width; returns the cell and its width
function Form:Cell(full)
    local half = (self.width - GAP) / 2
    local x, w
    full = full or self.cols == 1
    if full then
        self:NewLine()
        x, w = 0, self.width
    else
        x = self.col == 0 and 0 or half + GAP
        w = half
    end
    local cell = CreateFrame("Frame", nil, self.parent)
    cell:SetSize(w, ROW_H)
    cell.bg = UI.Tex(cell, "BACKGROUND", C.card)
    cell.bg:SetAllPoints()
    UI.Outline(cell, { 1, 1, 1, 0.045 })
    cell.flash = UI.Tex(cell, "BORDER", C.accentSoft)
    cell.flash:SetAllPoints()
    cell.flash:Hide()
    self:Track(ROW_H + 2, { cell }, function(t)
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", x, t)
        cell.y = t
    end, cell)
    if full then
        self.cy = self.cy - ROW_H - 2
    elseif self.col == 0 then
        self.col = 1
    else
        self.col = 0
        self.cy = self.cy - ROW_H - 2
    end
    return cell, w
end

-- (T-691) saved values are plain (never secret): numbers within 1e-4, colour tables field by field (alpha 1 when absent)
local function SameVal(a, b)
    if type(a) == "table" and type(b) == "table" then
        for i = 1, 4 do
            local x, y = a[i], b[i]
            if i == 4 then x, y = x or 1, y or 1 end
            if x ~= y and not (type(x) == "number" and type(y) == "number" and math.abs(x - y) < 1e-4) then return false end
        end
        return true
    end
    if type(a) == "number" and type(b) == "number" then return math.abs(a - b) < 1e-4 end
    return a == b
end

local function CopyVal(v)
    if type(v) == "table" then return { v[1], v[2], v[3], v[4] } end
    return v
end

-- a value as the "Default: x" tooltip shows it
local function ShowVal(widget, v, unit)
    local name = widget.NameOf and widget.NameOf(v)
    if name then return name end
    if v == nil then return "none" end
    if type(v) == "boolean" then return v and "on" or "off" end
    if type(v) == "number" then return ("%g"):format(v) .. (unit or "") end
    if type(v) == "table" then
        local function B(x) return math.floor(math.max(0, math.min(1, tonumber(x) or 0)) * 255 + 0.5) end
        return ("#%02X%02X%02X"):format(B(v[1]), B(v[2]), B(v[3]))
    end
    return tostring(v)
end

local function Tip(owner, text)
    GameTooltip:SetOwner(owner, "ANCHOR_TOP")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

-- label: text, or function returning it. build(cell, width) -> widget
-- placed at the cell's right. enabled(): optional. full: span both columns (always, in a one-column form).
-- opts (T-691, optional): { help = "text" (a "?" after the label), default = value | function (the label takes the
-- accent while the value differs, its tooltip says "Default: x", a reset puts it back through the widget's own
-- setter), alias = "search words", reload = true (a mark; UI.reloadNeeded, see UI.EvalReload), unit = "%" }
function Form:Row(label, build, enabled, full, opts)
    local cell, w = self:Cell(full)
    local sec = self.sec                -- (the section this row sits in: its switch dims the row while it is off)
    local o = opts or {}
    local fs = UI.Text(cell, type(label) == "function" and "" or label, 12, C.text)
    fs:SetPoint("LEFT", 12, 0)
    local widget = build(cell, w)
    -- (T-779) opts.isSet = fn, opts.reset = fn: a row whose unset state (nil) is its default: the changed mark follows
    -- isSet(), the reset x runs reset(); opts.unsetText = the tooltip words
    local hasDef = o.default ~= nil or (o.isSet ~= nil and o.reset ~= nil)
    if not hasDef then o.isSet = nil end
    local mark, reset, help
    if widget then
        widget:SetPoint("RIGHT", cell, "RIGHT", hasDef and -30 or -10, 0)
        if o.unit and widget.SetUnit then widget.SetUnit(o.unit) end
        local left = widget
        if o.reload then
            mark = CreateFrame("Frame", nil, cell)
            mark:SetSize(12, 12)
            mark:SetPoint("RIGHT", widget, "LEFT", -6, 0)
            UI.Outline(mark, C.accent)
            UI.Text(mark, "R", 11, C.accent, "CENTER", true):SetPoint("CENTER")
            mark:EnableMouse(true)
            mark:SetScript("OnEnter", function() Tip(mark, "Needs a /reload to take effect.") end)
            mark:SetScript("OnLeave", function() GameTooltip:Hide() end)
            left = mark
        end
        fs:SetPoint("RIGHT", left, "LEFT", o.help and -26 or -8, 0)
        if hasDef then
            reset = CreateFrame("Button", nil, cell)
            reset:SetSize(16, 16)
            reset:SetPoint("RIGHT", cell, "RIGHT", -8, 0)
            local bars = {}
            for i, a in ipairs({ 45, -45 }) do
                bars[i] = UI.Tex(reset, "ARTWORK", C.dim)
                bars[i]:SetSize(9, 1.5)
                bars[i]:SetRotation(math.rad(a))
                bars[i]:SetPoint("CENTER")
            end
            local function Tint(c) for _, b in ipairs(bars) do b:SetVertexColor(unpack(c)) end end
            reset:SetScript("OnLeave", function() Tint(C.dim); GameTooltip:Hide() end)
            reset:Hide()
            reset.tint = Tint
        end
    end
    -- the "?" stands right after the label text (or at the end of the room the label has)
    if o.help then
        help = CreateFrame("Button", nil, cell)
        help:SetSize(14, 14)
        local q = UI.Text(help, "?", 11, C.faint, "CENTER", true)
        q:SetPoint("CENTER")
        help:SetScript("OnEnter", function() q:SetTextColor(unpack(C.accent)); Tip(help, o.help) end)
        help:SetScript("OnLeave", function() q:SetTextColor(unpack(C.faint)); GameTooltip:Hide() end)
    end
    local function PlaceHelp()
        if not help then return end
        local room = w - 12 - 8 - 18 - (hasDef and 30 or 10) - (widget and widget:GetWidth() or 0) - (mark and 18 or 0)
        help:ClearAllPoints()
        help:SetPoint("LEFT", cell, "LEFT", 12 + math.max(0, math.min(fs:GetStringWidth(), room)) + 4, 0)
    end
    PlaceHelp()

    local reloadRow, base, baseSet = o.reload and { dirty = false }, nil, false
    if reloadRow then reloadRows[#reloadRows + 1] = reloadRow end
    local changed = false
    local function DefaultValue()
        local d = o.default
        if type(d) == "function" then d = d() end
        return d
    end
    -- (T-738) a row with a default and a getter, under a section with the automatic Reset link, is listed in it
    local secRow
    if hasDef and widget and sec and sec.rows then
        secRow = { active = false, cell = cell, form = self, apply = function()
            if o.isSet then o.reset(); return end
            local d = DefaultValue()
            if d ~= nil and widget.set then widget.set(CopyVal(d)) end
        end }
        sec.rows[#sec.rows + 1] = secRow
    end
    -- the changed marker (accent label, reset) and the reload state: from the widget's own getter, no polling
    local function Update(on)
        if not widget then return end
        if on == nil then on = (not enabled or enabled()) and Form.SecOn(sec) end
        on = on and true or false       -- (an enabled() may answer any truthy value)
        local cur = widget.get and widget.get()
        if o.isSet then
            changed = o.isSet() and true or false      -- (no default value: "changed" = the key is set)
        elseif hasDef and widget.get then
            local d = DefaultValue()
            if type(d) == "boolean" then cur = cur == true end
            changed = d ~= nil and not SameVal(cur, d)
        else
            changed = false
        end
        fs:SetTextColor(unpack(not on and C.dim or changed and C.accent or C.text))
        if reset then reset:SetShown(changed and on) end      -- (a disabled row never shows its reset x)
        -- (T-738) the section's automatic Reset link follows the count of rows that are changed and enabled
        if secRow then
            secRow.changed, secRow.on = changed, on
            Form.SecCount(sec)
        end
        if reloadRow and widget.get then
            if not baseSet then base, baseSet = CopyVal(cur), true end
            reloadRow.dirty = not SameVal(cur, base)
        end
    end
    if widget then widget.changed = function() Update(); UI.EvalReload() end end
    if reset then
        reset:SetScript("OnClick", function()
            if o.isSet then o.reset(); UI.RefreshAll(); return end
            local d = DefaultValue()
            if d == nil or not widget.set then return end
            widget.set(CopyVal(d))
            UI.RefreshAll()
        end)
        reset:SetScript("OnEnter", function()
            reset.tint(C.accent)
            Tip(reset, o.isSet and (o.unsetText or "Reset") or ("Reset to default: " .. ShowVal(widget, DefaultValue(), o.unit)))
        end)
        -- the label's own tooltip while the value differs
        local hit = CreateFrame("Frame", nil, cell)
        hit:SetPoint("LEFT", fs, "LEFT")
        hit:SetPoint("RIGHT", fs, "RIGHT")
        hit:SetHeight(18)
        hit:EnableMouse(true)
        hit:SetScript("OnEnter", function()
            if changed then Tip(hit, o.isSet and (o.unsetText or "Not set") or ("Default: " .. ShowVal(widget, DefaultValue(), o.unit))) end
        end)
        hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        if help then help:SetFrameLevel(hit:GetFrameLevel() + 1) end
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if not self.parent:IsVisible() then return end
        if type(label) == "function" then fs:SetText(label()); PlaceHelp() end
        local on = (not enabled or enabled()) and Form.SecOn(sec)
        fs:SetTextColor(unpack(on and C.text or C.dim))
        if widget then
            widget:Refresh()
            widget:Enable(on)
            Update(on)
        end
    end
    if type(label) == "string" then
        UI.index[#UI.index + 1] = { label = label, page = self.page, tab = self.tab, form = self, cell = cell,
            alias = type(o.alias) == "string" and o.alias:lower() or nil }
    end
    return widget, cell
end

-- a line of text across the form (fn() -> text)
function Form:Note(fn, height)
    self:NewLine()
    local fs = UI.Text(self.parent, "", 11, C.dim)
    fs:SetWordWrap(true)
    local parent = self.parent
    local it = self:Track(height or 22, { fs }, function(t)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", 4, t - 2)
        fs:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
    end)
    -- (T-734) a text that comes back empty takes no room (the form lays out again); when it returns, the room comes back
    UI.refreshers[#UI.refreshers + 1] = function()
        if not parent:IsVisible() then return end
        local text = fn() or ""
        fs:SetText(text)
        local empty = text == ""
        if empty ~= (it.empty == true) then
            it.empty = empty
            self:Relayout()
        end
    end
    self.cy = self.cy - (height or 22)
end

-- buttons in a row: { { text, onClick, enabled, width, style }, ... }
function Form:Buttons(list)
    self:NewLine()
    local x, objs, xs = 0, {}, {}
    for _, def in ipairs(list) do
        local b
        b = UI.Button(self.parent, def[1], def[4] or 130, 24, function()
            def[2](b)       -- the button, for a menu to open from
            UI.RefreshAll()
        end, def[5])
        objs[#objs + 1], xs[#xs + 1] = b, x
        local enabled = def[3]
        UI.refreshers[#UI.refreshers + 1] = function()
            if self.parent:IsVisible() then b:Enable(not enabled or enabled()) end
        end
        x = x + (def[4] or 130) + 6
    end
    self:Track(30, objs, function(t)
        for i, b in ipairs(objs) do
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", xs[i], t)
        end
    end)
    self.cy = self.cy - 30
end

-- a free block across the form: build(frame, width) fills it; height may be
-- changed later with frame:SetHeight (the form doesn't move what follows)
function Form:Block(height, build)
    self:NewLine()
    local fr = CreateFrame("Frame", nil, self.parent)
    fr:SetSize(self.width, height)
    self:Track(height + 6, { fr }, function(t)
        fr:ClearAllPoints()
        fr:SetPoint("TOPLEFT", 0, t)
    end)
    build(fr, self.width)
    self.cy = self.cy - height - 6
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
    Skin("ScrollBar", sf.ScrollBar)                 -- (E6) the template's own bar (nil-safe: Skin tests the frame)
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
    self.finished = true
    -- (T-739) the pages' own refreshers (a row they hide) are registered before this one: count the Reset rows after them
    UI.refreshers[#UI.refreshers + 1] = function()
        if not self.parent:IsVisible() then return end
        for _, sec in ipairs(self.secs or {}) do Form.SecCount(sec) end
    end
    if self.rigid then
        -- (a page placed something by hand: laid out once, as before; no chevrons, no fold)
        for _, it in ipairs(self.items) do
            if it.header then it.place(it.top) end        -- (the title lines know now which sections keep room for a Reset)
        end
        self.parent:SetHeight(-self.cy + 12)
        return
    end
    for _, it in ipairs(self.items) do
        if it.header then
            it.sec.titleX = 22
            it.sec.chev:Show()
            it.sec.strip:Show()
        end
    end
    self:Relayout()
end

-- (T-365) A list of radio choices in a UI.Menu: list = { { label, value }, ... } (NS.ANCHOR_POINTS,
-- NS.GROW_V ...), current() = the chosen value, onPick(value). o (optional):
--   title  with flat = true: a title line, then the choices in the menu itself;
--          without flat: the choices go in a submenu of that name;
--          no title: the choices go straight into root (root may be a submenu)
--   prefix text put before each label ("Icons: ")
function UI.PointMenu(root, list, current, onPick, o)
    local title, flat, prefix = o and o.title, o and o.flat, o and o.prefix or ""
    local sub = root
    if title then
        if flat then root:CreateTitle(title) else sub = root:CreateButton(title) end
    end
    for _, e in ipairs(list) do
        local value = e[2]
        sub:CreateRadio(prefix .. e[1], function() return current() == value end, function() onPick(value) end)
    end
    return sub
end

-- (T-355) the one window fit: the scale a window of w x h may have on this screen. want (default 1) is capped
-- by the room left after marginW / marginH (0 = the whole screen), never below 0.5; step (e.g. 0.05) floors
-- the cap to that step. UI.FitWindow sets it on the frame (only on a change) and, with keepOnScreen, keeps the
-- frame's centre where it was, moved back inside the screen. Returns the scale.
function UI.FitScale(w, h, want, marginW, marginH, step)
    local fit = math.min((UIParent:GetWidth() - (marginW or 0)) / math.max(1, w),
        (UIParent:GetHeight() - (marginH or 0)) / math.max(1, h))
    if step then fit = math.floor(fit / step + 0.0001) * step end
    return math.max(0.5, math.min(want or 1, fit))
end

function UI.FitWindow(frame, want, o)
    o = o or {}
    local s = UI.FitScale(o.w or frame:GetWidth(), o.h or frame:GetHeight(), want, o.marginW, o.marginH, o.step)
    local old = frame:GetScale()
    local cx, cy = frame:GetCenter()
    if math.abs(old - s) > 0.001 then
        frame:SetScale(s)
        Kit.Resnap()                    -- (T-668) the window's lines are one screen pixel at the new scale
    end
    if o.keepOnScreen and cx and cy and old and old > 0 then
        local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
        local hw, hh = frame:GetWidth() * s / 2, frame:GetHeight() * s / 2
        local ux = math.max(hw, math.min(sw - hw, cx * old))
        local uy = math.max(hh, math.min(sh - hh, cy * old))
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", ux / s, uy / s)
    end
    return s
end

-- scroll the form to a cell and flash it
function UI.Reveal(entry)
    local cell = entry.cell
    local function Go()
        if entry.form.scroll then
            local max = entry.form.scroll:GetVerticalScrollRange()
            -- (form.offset: a form drawn inside a holder lower on the page, cell.y is measured in the holder)
            entry.form.scroll:SetVerticalScroll(math.max(0, math.min(max, -cell.y - 20 + (entry.form.offset or 0))))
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
    -- (T-734) a row inside a folded section: open the section first, then scroll a frame later, once the page has its new height
    if entry.form.UnfoldFor and entry.form:UnfoldFor(cell) then
        C_Timer.After(0, Go)
    else
        Go()
    end
end

----------------------------------------------------------------------------
-- A scrolling page body
----------------------------------------------------------------------------

function UI.ScrollBody(parent, width)
    local sf = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
    Skin("ScrollBar", sf.ScrollBar)                 -- (E6) the template's own bar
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
    UI.Hair(rule)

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
    Kit.Resnap()                        -- (T-668)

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

-- A yes / cancel question (UI.Dialog without a text box). onYes runs when it is accepted, then
-- every page is refreshed (UI.RefreshAll). yesLabel: the accept button (default "Yes"); danger:
-- true draws it red, for what deletes or replaces something; owner: the window it belongs to
-- (the dialog goes away with it and takes its scale). Cancel is the Cancel button, Escape or a
-- right-click, as UI.Dialog does.
function UI.Confirm(title, text, onYes, yesLabel, danger, owner)
    UI.Dialog({
        owner = owner,
        title = title,
        text = text,
        accept = yesLabel or "Yes",
        cancel = "Cancel",
        danger = danger == true,
        onAccept = function()
            onYes()
            UI.RefreshAll()
        end,
    })
end

----------------------------------------------------------------------------
-- Menus in the options look (instead of Blizzard's menu system)
--   UI.Menu(owner, build, opts)
-- build(root) fills the menu with the calls the pages already use:
--   root:CreateTitle(text)                       a dim, non-clickable line
--   root:CreateButton(text, fn)                  runs fn and closes; with no fn
--                                                and children it is a submenu
--   root:CreateRadio(text, isSelected, onPick)   a choice (the chosen one is marked)
--   root:CreateCheckbox(text, isSelected, onToggle)  ticks; the menu stays open
--   root:CreateDivider()
--   root:SetScrollMode(height)                   at most this tall, then scrolls
-- Every Create... returns its entry, which takes the same calls (children make
-- a submenu). What a click does, as in Blizzard's menus: a checkbox refreshes
-- and stays open, everything else closes; fn may return UI.MenuAnswer.Open
-- (stay, unchanged), .Refresh (stay, marks re-read) or .Close.
-- opts.cursor: open at the mouse (default: under the owner, as wide as it).
-- One menu at a time. It closes on a click outside, Escape (only the menu),
-- when the owner hides, and when combat starts. Nothing runs while closed.
----------------------------------------------------------------------------

UI.MenuAnswer = { Open = 1, Refresh = 2, Close = 3 }
local MR = UI.MenuAnswer

local MENU_ROW, MENU_DIV, MENU_PAD = 22, 7, 4
local MENU_MIN_W, MENU_MAX_W = 150, 420
local menu                                       -- the one manager, built on first use

local Node = {}
Node.__index = Node
local function NewNode(kind, text, fn, isSel)
    return setmetatable({ kind = kind, text = text, fn = fn, isSel = isSel }, Node)
end
local function AddNode(self, n)
    self.items = self.items or {}
    self.items[#self.items + 1] = n
    return n
end
function Node:CreateTitle(text) return AddNode(self, NewNode("title", text)) end
function Node:CreateButton(text, fn) return AddNode(self, NewNode("button", text, fn)) end
function Node:CreateRadio(text, isSelected, onPick) return AddNode(self, NewNode("radio", text, onPick, isSelected)) end
function Node:CreateCheckbox(text, isSelected, onToggle) return AddNode(self, NewNode("check", text, onToggle, isSelected)) end
function Node:CreateDivider() return AddNode(self, NewNode("divider")) end
function Node:SetScrollMode(height) self.maxHeight = height end

-- an error in isSelected is reported like the others, and the entry shows unmarked
local function Eval(fn)
    local ok, v = xpcall(fn, geterrorhandler())
    return ok and v and true or false
end

-- a frame's rectangle in UIParent's units
local function Rect(f)
    local l, b, w, h = f:GetRect()
    if not l then return end
    local k = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return l * k, b * k, (l + w) * k, (b + h) * k
end

-- two thin rotated strokes: a chevron (">") and a tick
local function Stroke(parent, color, len)
    local t = UI.Tex(parent, "OVERLAY", color)
    t:SetSize(len, 1.5)
    return t
end

local function BuildLine(M, P)
    local L = CreateFrame("Button", nil, P.clip)
    L.panel = P
    L.sel = UI.Tex(L, "BACKGROUND", C.accentSoft)
    L.sel:SetAllPoints()
    L.cur = UI.Tex(L, "OVERLAY", C.accent)
    L.cur:SetPoint("TOPLEFT")
    L.cur:SetPoint("BOTTOMLEFT")
    L.cur:SetWidth(3)
    UI.HoverPlate(L)
    L.rule = UI.Tex(L, "ARTWORK", C.line)
    L.rule:SetPoint("LEFT", 6, 0)
    L.rule:SetPoint("RIGHT", -6, 0)
    UI.Hair(L.rule)
    L.text = UI.Text(L, "", 12, C.text)
    -- the check box and its tick
    L.box = CreateFrame("Frame", nil, L)
    L.box:SetSize(12, 12)
    L.box:SetPoint("LEFT", 8, 0)
    UI.Tex(L.box, "BACKGROUND", C.field):SetAllPoints()
    UI.Outline(L.box, C.edge)
    L.tick = {}
    for i, spec in ipairs({ { 4, -45, -2, -1 }, { 8, 55, 1.5, 0.5 } }) do
        local s = Stroke(L.box, C.accent, spec[1])
        s:SetRotation(math.rad(spec[2]))
        s:SetPoint("CENTER", L.box, "CENTER", spec[3], spec[4])
        L.tick[i] = s
    end
    -- the submenu chevron
    L.chev = {}
    for i, spec in ipairs({ { -45, 2 }, { 45, -2 } }) do
        local s = Stroke(L, C.dim, 5)
        s:SetRotation(math.rad(spec[1]))
        s:SetPoint("CENTER", L, "RIGHT", -11, spec[2])
        L.chev[i] = s
    end
    L:SetScript("OnClick", function(self) M:Click(self) end)
    L:SetScript("OnEnter", function(self) M:Hover(self) end)
    return L
end

local function BuildPanel(M, depth)
    local P = CreateFrame("Frame", nil, M)
    P.depth = depth
    P:SetFrameStrata("FULLSCREEN_DIALOG")
    P:SetFrameLevel(30 + depth * 10)
    P:SetClampedToScreen(true)
    P:EnableMouse(true)
    P:EnableMouseWheel(true)
    P:Hide()
    UI.Tex(P, "BACKGROUND", C.side):SetAllPoints()
    UI.Outline(P, C.accent)
    P.clip = CreateFrame("Frame", nil, P)
    P.clip:SetPoint("TOPLEFT", 1, -MENU_PAD)
    P.clip:SetPoint("BOTTOMRIGHT", -1, MENU_PAD)
    P.clip:SetClipsChildren(true)
    P.thumb = UI.Tex(P, "OVERLAY", C.faint)
    P.thumb:SetWidth(2)
    P.thumb:Hide()
    P.lines = {}
    -- a hidden string for measuring text at this panel's scale
    P.measure = P:CreateFontString(nil, "OVERLAY")
    UI.SetFont(P.measure, 12)
    P.measure:SetWordWrap(false)
    P.measure:SetAlpha(0)
    P:SetScript("OnMouseWheel", function(self, d)
        -- a submenu hangs from a pooled line: scrolling would leave it behind
        M:CloseFrom(self.depth + 1)
        self.scroll = self.scroll - d * MENU_ROW * 2
        M:Render(self)
    end)
    return P
end

local function BuildMenu()
    local M = CreateFrame("Frame", nil, UIParent)
    M:SetAllPoints(UIParent)
    M:SetFrameStrata("FULLSCREEN_DIALOG")
    M:SetFrameLevel(20)
    M:Hide()
    M.panels = {}
    M.scale = 1
    UI.menuFrame = M                              -- so the frame picker can skip it

    -- a click anywhere else closes the menu and nothing else
    local catcher = CreateFrame("Button", nil, M)
    catcher:SetAllPoints(M)
    catcher:RegisterForClicks("AnyDown")
    catcher:EnableMouseWheel(true)
    catcher:SetScript("OnMouseWheel", function() end)
    catcher:SetScript("OnClick", function() M:Close() end)
    -- Escape closes only the menu; every other key goes on. Keyboard capture
    -- is only used out of combat (the propagate call is restricted in it).
    catcher:SetScript("OnKeyDown", function(self, key)
        if InCombatLockdown() then return end
        if key == "ESCAPE" then
            self:SetPropagateKeyboardInput(false)
            M:Close()
        else
            self:SetPropagateKeyboardInput(true)
        end
    end)
    M.catcher = catcher

    M:SetScript("OnEvent", function(self) self:Close() end)
    M:SetScript("OnUpdate", function(self)
        if not (self.owner and self.owner:IsVisible()) then self:Close() return end
        local p = self.pending
        if p and GetTime() >= p.at then
            self.pending = nil
            local child = self.panels[p.depth + 1]
            -- the mouse made it to the submenu: leave it open
            if not (child and child:IsMouseOver()) then
                self:CloseFrom(p.depth + 1)
                if p.node.items and p.line.node == p.node then self:OpenSub(p.line) end
                self:Render(self.panels[p.depth])
            end
        end
    end)

    function M:Panel(depth)
        local P = self.panels[depth]
        if not P then
            P = BuildPanel(self, depth)
            self.panels[depth] = P
        end
        if math.abs(P:GetScale() - self.scale) > 0.001 then
            P:SetScale(self.scale)
            Kit.Resnap()                -- (T-668)
        end
        return P
    end

    function M:CloseFrom(depth)
        self.pending = nil
        for i = depth, #self.panels do self.panels[i]:Hide() end
    end

    function M:Close()
        self.pending, self.root, self.owner = nil, nil, nil
        self:UnregisterEvent("PLAYER_REGEN_DISABLED")
        self.catcher:EnableKeyboard(false)
        for _, P in ipairs(self.panels) do P:Hide() end
        self:Hide()
    end

    -- size a panel for the entries of `node`
    function M:Layout(P, node, minW)
        local rows, y = {}, 0
        for _, n in ipairs(node.items) do
            local row = { node = n, y = y, h = n.kind == "divider" and MENU_DIV or MENU_ROW,
                l = n.kind == "check" and 28 or 12, r = n.items and 24 or 12 }
            rows[#rows + 1] = row
            y = y + row.h
        end
        local cap = math.floor(UIParent:GetHeight() * 0.9 / self.scale)
        if node.maxHeight then cap = math.min(cap, node.maxHeight) end
        local h = math.min(y + 2 * MENU_PAD, cap)
        -- a list that scrolls loses 4 px per line to its thumb. The text is
        -- measured on a string of the panel itself (same scale, so the same
        -- pixel rounding), with a little slack.
        local room = (y > h - 2 * MENU_PAD and 4 or 0) + 2
        local widest = 0
        for _, row in ipairs(rows) do
            if row.node.text then
                P.measure:SetText(row.node.text)
                widest = math.max(widest, math.ceil(P.measure:GetStringWidth()) + row.l + row.r + room)
            end
        end
        local w = math.min(MENU_MAX_W, math.max(minW or 0, MENU_MIN_W, widest))
        P.rows, P.total, P.view, P.scroll, P.node = rows, y, h - 2 * MENU_PAD, 0, node
        P:SetSize(w + 2, h)
        -- open at the chosen radio
        for _, row in ipairs(rows) do
            if row.node.kind == "radio" and row.node.isSel and Eval(row.node.isSel) then
                P.scroll = row.y + row.h / 2 - P.view / 2
                break
            end
        end
    end

    -- draw the visible entries into the pooled lines
    function M:Render(P)
        local maxScroll = math.max(0, P.total - P.view)
        P.scroll = math.max(0, math.min(maxScroll, P.scroll))
        local child = self.panels[P.depth + 1]
        local openNode = child and child:IsShown() and child.node or nil
        local used = 0
        for _, row in ipairs(P.rows) do
            local top = row.y - P.scroll
            if top + row.h > 0 and top < P.view then
                used = used + 1
                local L = P.lines[used]
                if not L then
                    L = BuildLine(self, P)
                    P.lines[used] = L
                end
                local n, kind = row.node, row.node.kind
                L.node = n
                L:ClearAllPoints()
                L:SetPoint("TOPLEFT", P.clip, "TOPLEFT", 0, -top)
                L:SetPoint("TOPRIGHT", P.clip, "TOPRIGHT", maxScroll > 0 and -4 or 0, -top)
                L:SetHeight(row.h)
                L:EnableMouse(kind ~= "title" and kind ~= "divider")
                local selected = (kind == "radio" or kind == "check") and n.isSel and Eval(n.isSel)
                L.sel:SetShown((kind == "radio" and selected) or (openNode == n))
                L.cur:SetShown(kind == "radio" and selected == true)
                L.box:SetShown(kind == "check")
                for _, t in ipairs(L.tick) do t:SetShown(selected == true) end
                for _, t in ipairs(L.chev) do t:SetShown(n.items ~= nil) end
                L.rule:SetShown(kind == "divider")
                L.text:SetShown(n.text ~= nil)
                if n.text then
                    L.text:SetText(n.text)
                    L.text:SetTextColor(unpack(kind == "title" and C.dim or C.text))
                    L.text:ClearAllPoints()
                    L.text:SetPoint("LEFT", row.l, 0)
                    L.text:SetPoint("RIGHT", -row.r, 0)
                end
                L:Show()
            end
        end
        for i = used + 1, #P.lines do P.lines[i]:Hide() end
        if maxScroll > 0 then
            local th = math.max(12, P.view * P.view / P.total)
            P.thumb:SetHeight(th)
            P.thumb:ClearAllPoints()
            P.thumb:SetPoint("TOPRIGHT", P, "TOPRIGHT", -2, -MENU_PAD - (P.view - th) * P.scroll / maxScroll)
            P.thumb:Show()
        else
            P.thumb:Hide()
        end
    end

    function M:RenderAll()
        for _, P in ipairs(self.panels) do
            if P:IsShown() then self:Render(P) end
        end
    end

    -- the submenu of line L, beside it (on the other side when there is no room)
    function M:OpenSub(L)
        local P = L.panel
        self:CloseFrom(P.depth + 1)
        local Q = self:Panel(P.depth + 1)
        self:Layout(Q, L.node, 0)
        Q:ClearAllPoints()
        local _, _, right = Rect(L)
        if right and right + Q:GetWidth() * self.scale > UIParent:GetWidth() then
            Q:SetPoint("TOPRIGHT", L, "TOPLEFT", 1, MENU_PAD)
        else
            Q:SetPoint("TOPLEFT", L, "TOPRIGHT", -1, MENU_PAD)
        end
        Q:Show()
        self:Render(Q)
        self:Render(P)
    end

    function M:Hover(L)
        local P, node = L.panel, L.node
        -- the mouse reached a deeper level: nothing is waiting for a shallower one
        if self.pending and self.pending.depth < P.depth then self.pending = nil end
        local child = self.panels[P.depth + 1]
        local open = child and child:IsShown()
        if open and child.node == node then self.pending = nil return end
        if not open then
            if node.items then self:OpenSub(L) end
            return
        end
        -- another line while a submenu is open: wait a moment, so the mouse can
        -- cross the lines below on its way to the submenu
        self.pending = { depth = P.depth, node = node, line = L, at = GetTime() + 0.25 }
    end

    function M:Click(L)
        local node = L.node
        if node.items then self:OpenSub(L) return end
        if not node.fn then
            -- nothing to run (a plain entry): it just closes, as Blizzard's does
            if node.kind ~= "title" then self:Close() end
            return
        end
        local root = self.root
        local ok, resp = xpcall(node.fn, geterrorhandler())
        if self.root ~= root then return end         -- fn closed or replaced the menu
        if not ok then resp = MR.Close end
        resp = resp or (node.kind == "check" and MR.Refresh or MR.Close)
        if resp == MR.Close then self:Close()
        elseif resp == MR.Refresh then self:RenderAll() end
    end

    function M:Open(owner, build, opts)
        self:Close()
        local root = NewNode("root")
        if not xpcall(build, geterrorhandler(), root) or not root.items then return end
        opts = opts or {}
        self.root, self.owner = root, owner
        local k = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
        self.scale = k > 0 and k or 1
        self:Show()
        self.catcher:Show()
        self:RegisterEvent("PLAYER_REGEN_DISABLED")
        if not InCombatLockdown() then
            self.catcher:EnableKeyboard(true)
            self.catcher:SetPropagateKeyboardInput(true)
        end

        local P = self:Panel(1)
        self:Layout(P, root, not opts.cursor and owner:GetWidth() or 0)
        P:ClearAllPoints()
        local w, h = P:GetWidth() * self.scale, P:GetHeight() * self.scale
        local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
        if opts.cursor then
            local x, y = GetCursorPosition()
            local ui = UIParent:GetEffectiveScale()
            x, y = x / ui, y / ui
            local px, py = x + w > sw and "RIGHT" or "LEFT", y - h < 0 and "BOTTOM" or "TOP"
            P:SetPoint(py .. px, UIParent, "BOTTOMLEFT", x / self.scale, y / self.scale)
        else
            local l, b, r, t = Rect(owner)
            if not l then P:SetPoint("CENTER", UIParent, "CENTER") else
                local py = (b - h < 0 and t + h <= sh) and "BOTTOM" or "TOP"
                local px = l + w > sw and "RIGHT" or "LEFT"
                local x = (px == "LEFT" and l or r) / self.scale
                local y = (py == "TOP" and b - 2 or t + 2) / self.scale
                P:SetPoint(py .. px, UIParent, "BOTTOMLEFT", x, y)
            end
        end
        P:Show()
        self:Render(P)
    end

    return M
end

function UI.Menu(owner, build, opts)
    menu = menu or BuildMenu()
    menu:Open(owner, build, opts)
end
