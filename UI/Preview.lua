-- Preview: a group drawn inside the options window as it will look in game, from real Bar objects (D.NewPreviewBar).
-- Owner: Stylist (UI). Load: part Options, after UI\Unlock.lua.
-- Must not: write NairodCDMDB directly, read auras or change a group's data (sample timers only), or run protected calls in combat.
-- Sample timers: cooldowns empty and refill then read Ready, buffs and debuffs drain, a sample stack count shows
-- where stacks would, the pandemic effect lights up near the end of an aura and a glow pulses mid-cycle. The
-- drawing scales down to fit the panel; the aura being edited is outlined.
-- At the end of the file: a look card (the standard layout in a given look, no group).
local ADDON, NS = ...

local PV = {}
NS.Preview = PV
-- (T-616) the look card's light drawing parts the big layout (UI/PreviewLayout.lua) reuses: filled at the end of this
-- file, read there once at load. Not S: Plan and Lay:Set have their own `local S`.
local PS = {}
PV.Shared = PS

local Panel = {}
Panel.__index = Panel

PV.panels = {}

-- A setting changed: restyle the previews on screen at once (sliders change
-- settings without redrawing the whole window).
function PV.RestyleAll()
    for _, panel in ipairs(PV.panels) do
        if panel.frame:IsVisible() and panel.gid then panel:Restyle() end
    end
end

function PV.New(parent)
    local UI, C = NS.UI, NS.UI.C
    local self = setmetatable({ bars = {}, list = {} }, Panel)
    PV.panels[#PV.panels + 1] = self
    local f = CreateFrame("Frame", nil, parent)
    self.frame = f
    f.bg = UI.Tex(f, "BACKGROUND", C.field)
    f.bg:SetAllPoints()
    UI.Outline(f, C.line)
    local label = UI.Text(f, "PREVIEW", 9, C.dim)
    label:SetPoint("TOPLEFT", 8, -6)
    self.empty = UI.Text(f, "This group has no auras yet.", 12, C.dim, "CENTER")
    self.empty:SetPoint("CENTER")
    self.content = CreateFrame("Frame", nil, f)
    self.content:SetPoint("CENTER", 0, -4)
    self.hl = CreateFrame("Frame", nil, self.content)
    UI.Outline(self.hl, C.accent)
    self.hl:Hide()
    self.index = {}        -- list position -> the aura's place in NS.BarList(tag)
    -- T-224: the interactive layer. The group's edge sits under every item (a few pixels wider);
    -- the hover mark is one frame moved to the piece under the mouse; the pieces of each item
    -- (PV:MakeHits) are mouse frames above it. onPick(piece, cfg, index) is set by the owner of the
    -- panel (Options/Window.lua): the panel knows no page.
    self.edge = CreateFrame("Frame", nil, self.content)
    self.edge:SetFrameLevel(self.content:GetFrameLevel())
    self.edge:SetPoint("TOPLEFT", self.content, "TOPLEFT", -6, 6)
    self.edge:SetPoint("BOTTOMRIGHT", self.content, "BOTTOMRIGHT", 6, -6)
    self.edge:EnableMouse(true)
    self.edge.piece = "edge"
    self:WireHit(self.edge)
    self.hover = CreateFrame("Frame", nil, self.content)
    UI.Tex(self.hover, "BACKGROUND", C.accentSoft):SetAllPoints()
    UI.Outline(self.hover, C.accent)
    self.hover:Hide()
    -- T-226: the "Show whole group" / "Show only this aura" switch (shown only when the owner
    -- sets onToggle: the aura page). onMenu(hit, cfg, index) opens the right-click menu.
    self.toggle = UI.Button(f, "Show whole group", 118, 18, function()
        if not self.onToggle then return end
        local ok, err = pcall(self.onToggle)
        if not ok and NS.Error then NS.Error("preview", err) end
    end)
    self.toggle.label:SetFont(STANDARD_TEXT_FONT, 10)
    self.toggle:SetPoint("TOPRIGHT", -6, -5)
    self.toggle:SetFrameLevel(f:GetFrameLevel() + 150)
    self.toggle:Hide()
    self:MakePlus()
    self:MakeZoom()
    f:HookScript("OnHide", function()
        self:Unhover()
        self:PlusLeave()
        self.press = nil
        if self.drag then self:EndDrag(false) else self:Unwatch() end
        -- (T-442) the sample clocks stop with the panel (they left the shared driver's list only when fed
        -- idle): the sample keys are cleared so Panel:Step feeds each bar again on the next show
        for _, o in ipairs(self.bars) do
            o:StopClock()
            o.pvCycle, o.pvState, o.pvGoldKey = nil, nil, nil
        end
    end)
    f:SetScript("OnUpdate", function(_, dt) self:Tick(dt) end)
    return self
end

----------------------------------------------------------------------------
-- T-224: the hit layer (hover and click on the pieces of the preview)
-- Pieces, top to bottom: stacks, time, name, border, fill, body (the whole item), then
-- the group's edge. Text pieces are frames anchored to their FontString (they follow it by
-- themselves); only their visibility is looked at on the sample tick. Later tasks
-- (right-click menu, drag, resource points) extend WireHit / Panel:Pick.
----------------------------------------------------------------------------
local HIT_LEVEL = { body = 31, fill = 32, border = 33, name = 34, time = 35, stacks = 36 }
local TIPS = {
    time = "Font — Text tab", name = "Font — Text tab", stacks = "Stacks — Text tab",
    border = "Border — Appearance", fill = "Bar texture — Appearance", edge = "Group layout — Layout",
}
local TEXT_PAD_X, TEXT_PAD_Y, EDGE_T = 5, 3, 3
-- T-233: the pieces that are a text (dragged to move it, not to reorder the item)
local TEXT_PIECE = { time = true, name = true, stacks = true }
local DRAG_PX2 = 25     -- a press that moves more than 5 screen pixels is a drag, not a click

-- hover / click scripts of a hit frame (h.piece set; h.bar the preview Bar, nil for the edge)
function Panel:WireHit(h)
    h:SetScript("OnEnter", function(frame) self:Hover(frame) end)
    h:SetScript("OnLeave", function(frame) self:Unhover(frame) end)
    h:SetScript("OnMouseDown", function(frame, button)
        if button == "LeftButton" then
            local x, y = GetCursorPosition()
            self.press = { hit = frame, x = x, y = y }
            self:Watch()
        end
    end)
    h:SetScript("OnMouseUp", function(frame, button)
        -- T-226: a right click on a piece of an item opens the effects menu (never the group's edge)
        if button == "RightButton" then
            if frame.piece ~= "edge" then self:Menu(frame) end
            return
        end
        -- T-227: a release that ends a drag drops it (or cancels it); never a click
        if button == "LeftButton" and self.drag then
            self.press = nil
            self:EndDrag(true)
            return
        end
        if button == "LeftButton" then self:Unwatch() end
        local p = self.press
        self.press = nil
        if button ~= "LeftButton" or not p or p.hit ~= frame then return end
        local x, y = GetCursorPosition()
        local dx, dy = x - p.x, y - p.y
        if dx * dx + dy * dy > DRAG_PX2 then return end
        self:Pick(frame)
    end)
end

----------------------------------------------------------------------------
-- T-242: zoom and pan of the group preview. The view is the content's scale (fit * zoom, zoom 1 =
-- Fit up to 3) and its offset from the panel's centre (panX, panY, in panel units). At Fit nothing
-- differs from before (the content centred, no clipping). Zoomed: the panel clips its children, the
-- wheel zooms around the cursor (Ctrl + wheel is the window's scale: onCtrlWheel(d), set by the
-- owner) and a drag on the empty background pans. Per panel and session: never saved; it goes back
-- to Fit when another group (or the aura-alone view) is shown.
----------------------------------------------------------------------------
local ZOOM_STEP, ZOOM_MAX = 1.25, 3
local TALL_BELOW, TALL_CAP = 0.8, 230      -- grow the panel when a group would fit below 80 %; at most 230

function Panel:MakeZoom()
    local f = self.frame
    self.zoom, self.panX, self.panY, self.fit, self.cw, self.ch = 1, 0, 0, 1, 1, 1
    local UI = NS.UI
    local zb = CreateFrame("Frame", nil, f)
    zb:SetSize(18 + 2 + 40 + 2 + 18, 18)
    zb:SetPoint("TOPRIGHT", -6, -5)
    zb:SetFrameLevel(f:GetFrameLevel() + 150)
    local function Tip(b, text)
        b:HookScript("OnEnter", function()
            GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
            GameTooltip:SetText(text, 1, 1, 1)
            GameTooltip:Show()
        end)
        b:HookScript("OnLeave", function() if GameTooltip:GetOwner() == b then GameTooltip:Hide() end end)
    end
    local out = UI.Button(zb, "-", 18, 18, function() self:ZoomTo(self.zoom / ZOOM_STEP) end)
    out:SetPoint("LEFT")
    local lab = UI.Button(zb, "Fit", 40, 18, function() self:ZoomTo(1) end)
    lab:SetPoint("LEFT", out, "RIGHT", 2, 0)
    local into = UI.Button(zb, "+", 18, 18, function() self:ZoomTo(self.zoom * ZOOM_STEP) end)
    into:SetPoint("LEFT", lab, "RIGHT", 2, 0)
    for _, b in ipairs({ out, lab, into }) do b.label:SetFont(STANDARD_TEXT_FONT, 10) end
    Tip(out, "Zoom out (mouse wheel)")
    Tip(lab, "Back to Fit")
    Tip(into, "Zoom in (mouse wheel; drag the background to move)")
    self.zoomBox, self.zoomLabel = zb, lab
    zb:Hide()
    f:EnableMouse(true)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, d)
        if IsControlKeyDown() then
            if self.onCtrlWheel then
                local ok, err = pcall(self.onCtrlWheel, d)
                if not ok and NS.Error then NS.Error("preview", err) end
            end
            return
        end
        if self.single or #self.list == 0 then return end
        local es = f:GetEffectiveScale()
        local mx, my = GetCursorPosition()
        local fx, fy = f:GetCenter()
        if not (es and es > 0 and fx) then return end
        self:ZoomTo(self.zoom * (d > 0 and ZOOM_STEP or 1 / ZOOM_STEP), mx / es - fx, my / es - fy)
    end)
    f:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" or self.zoom <= 1 then return end
        local x, y = GetCursorPosition()
        self.press = { hit = f, x = x, y = y }
        self:Watch()
    end)
    f:SetScript("OnMouseUp", function(_, button)
        if button ~= "LeftButton" then return end
        if self.drag then
            self.press = nil
            self:EndDrag(true)
        else
            self.press = nil
            self:Unwatch()
        end
    end)
end

-- the content's scale and place for the current zoom / pan (and the panel's clip)
function Panel:ApplyView()
    local f = self.frame
    local s = math.max(0.3, self.fit * self.zoom)
    self.content:SetScale(s)
    self.content:ClearAllPoints()
    if self.zoom <= 1 then
        self.panX, self.panY = 0, 0
        self.content:SetPoint("CENTER", 0, -4)
    else
        -- the content stays at least partly in view
        local pw, ph = f:GetWidth() - 24, f:GetHeight() - 28
        local mx = math.max(0, (self.cw * s - pw) / 2) + 24
        local my = math.max(0, (self.ch * s - ph) / 2) + 24
        self.panX = math.max(-mx, math.min(mx, self.panX))
        self.panY = math.max(-my, math.min(my, self.panY))
        self.content:SetPoint("CENTER", f, "CENTER", self.panX / s, self.panY / s - 4)
    end
    f:SetClipsChildren(self.zoom > 1)
    if self.zoomLabel then
        self.zoomLabel:SetLabel(self.zoom <= 1 and "Fit" or ("%d%%"):format(self.zoom * 100 + 0.5))
    end
end

-- zoom to z (1 = Fit .. 3), keeping the point under (cx, cy) (from the panel's centre) in place
function Panel:ZoomTo(z, cx, cy)
    if self.single then return end
    z = math.max(1, math.min(ZOOM_MAX, z))
    if z < 1.001 then z = 1 end
    local s = math.max(0.3, self.fit * self.zoom)
    local s2 = math.max(0.3, self.fit * z)
    if z > 1 then
        local ccx, ccy = cx or 0, cy or 0
        local cX, cY = self.panX, self.panY - 4 * s          -- the content's centre now
        self.panX = ccx - (ccx - cX) * s2 / s
        self.panY = ccy - (ccy - cY) * s2 / s + 4 * s2
    end
    self.zoom = z
    self:ApplyView()
end

function Panel:StartPan(px, py)
    self.drag = { pan = true, cx = px, cy = py, ox = self.panX, oy = self.panY }
    self:Unhover()
end

function Panel:PanTick(x, y)
    local d = self.drag
    local es = self.frame:GetEffectiveScale()
    if not (es and es > 0) then return end
    self.panX = d.ox + (x - d.cx) / es
    self.panY = d.oy + (y - d.cy) / es
    self:ApplyView()
end

----------------------------------------------------------------------------
-- T-234: the dashed "+" slot after the last item. It is not an item (not in self.list / self.bars:
-- no reorder source or target, no text pieces, right-click does nothing); a click without a drag
-- hands the group to the owner: onAdd(gid) (Options opens Add aura with that group picked).
-- Only the preview draws it, never the live bars; the aura-alone view hides it.
----------------------------------------------------------------------------
local DASH, DASH_GAP = 4, 3

function Panel:MakePlus()
    local UI, C = NS.UI, NS.UI.C
    local p = CreateFrame("Frame", nil, self.content)
    p:SetFrameLevel(self.content:GetFrameLevel() + 2)
    p:EnableMouse(true)
    p.dashes = {}
    p.glyph = UI.Text(p, "+", 20, C.dim, "CENTER")
    p.glyph:SetPoint("CENTER")
    p:SetScript("OnEnter", function() self:PlusEnter() end)
    p:SetScript("OnLeave", function() self:PlusLeave() end)
    p:SetScript("OnMouseDown", function(_, button) p.down = button == "LeftButton" end)
    p:SetScript("OnMouseUp", function(frame, button)
        local was = p.down
        p.down = false
        if button ~= "LeftButton" or not was or not frame:IsMouseOver() or not self.onAdd then return end
        local ok, err = pcall(self.onAdd, self.gid)
        if not ok and NS.Error then NS.Error("preview", err) end
    end)
    p:Hide()
    self.plus = p
end

-- dashes along the four sides of a w x h frame (made as needed, never more than the size asks)
local function Dash(p, k)
    local t = p.dashes[k]
    if not t then
        t = p:CreateTexture(nil, "BORDER")
        t:SetTexture("Interface\\Buttons\\WHITE8x8")
        p.dashes[k] = t
    end
    return t
end

function Panel:PaintPlus()
    local p = self.plus
    local C = NS.UI.C
    local col = p.hot and C.accent or C.dim
    for _, t in ipairs(p.dashes) do t:SetVertexColor(col[1], col[2], col[3], col[4] or 1) end
    p.glyph:SetTextColor(col[1], col[2], col[3], col[4] or 1)
end

-- x, y: the slot's top-left in the content (y down, as the items); falsy x hides it
function Panel:PlacePlus(x, y, w, h)
    local p = self.plus
    if not x then
        p:Hide()
        self:PlusLeave()
        return
    end
    w, h = math.max(8, w or 8), math.max(8, h or 8)
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", self.content, "TOPLEFT", x, -y)
    p:SetSize(w, h)
    if p.w ~= w or p.h ~= h then
        p.w, p.h = w, h
        local k = 0
        local function Seg(px, py, sw, sh)
            k = k + 1
            local t = Dash(p, k)
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", p, "TOPLEFT", px, -py)
            t:SetSize(sw, sh)
            t:Show()
        end
        local x0 = 0
        while x0 < w do
            local len = math.min(DASH, w - x0)
            Seg(x0, 0, len, 1)
            Seg(x0, h - 1, len, 1)
            x0 = x0 + DASH + DASH_GAP
        end
        local y0 = DASH + DASH_GAP
        while y0 < h - 1 do
            local len = math.min(DASH, h - 1 - y0)
            Seg(0, y0, 1, len)
            Seg(w - 1, y0, 1, len)
            y0 = y0 + DASH + DASH_GAP
        end
        for j = k + 1, #p.dashes do p.dashes[j]:Hide() end
        NS.UI.SetFont(p.glyph, math.max(10, math.min(28, math.floor(math.min(w, h) * 0.6))))
    end
    self:PaintPlus()
    p:Show()
end

function Panel:PlusEnter()
    local p = self.plus
    if self.drag then return end
    p.hot = true
    self:PaintPlus()
    GameTooltip:SetOwner(p, "ANCHOR_TOP")
    GameTooltip:SetText("Add an aura to this group", 1, 1, 1)
    GameTooltip:Show()
end

function Panel:PlusLeave()
    local p = self.plus
    if not p then return end
    p.hot = false
    self:PaintPlus()
    if GameTooltip:IsShown() and GameTooltip:GetOwner() == p then GameTooltip:Hide() end
end

-- the pieces of one preview item, made once
function Panel:MakeHits(o)
    local H = {}
    local function Mk(piece, key)
        local h = CreateFrame("Frame", nil, o.f)
        h:EnableMouse(true)
        h:SetFrameLevel(o.f:GetFrameLevel() + HIT_LEVEL[piece])
        h.piece, h.bar = piece, o
        self:WireHit(h)
        H[key] = h
    end
    for _, key in ipairs({ "body", "fill", "name", "time", "stacks" }) do Mk(key, key) end
    for _, key in ipairs({ "bt", "bb", "bl", "br" }) do Mk("border", key) end
    o.pvHits = H
end

-- the pieces' places for the group's current look (display), after every layout
function Panel:FitHits(o, s)
    local H = o.pvHits
    if not H then return end
    H.body:ClearAllPoints()
    H.body:SetAllPoints(o.f)
    -- the ring at the edge of the item
    H.bt:ClearAllPoints(); H.bt:SetPoint("TOPLEFT", o.f, "TOPLEFT"); H.bt:SetPoint("TOPRIGHT", o.f, "TOPRIGHT"); H.bt:SetHeight(EDGE_T)
    H.bb:ClearAllPoints(); H.bb:SetPoint("BOTTOMLEFT", o.f, "BOTTOMLEFT"); H.bb:SetPoint("BOTTOMRIGHT", o.f, "BOTTOMRIGHT"); H.bb:SetHeight(EDGE_T)
    H.bl:ClearAllPoints(); H.bl:SetPoint("TOPLEFT", o.f, "TOPLEFT", 0, -EDGE_T); H.bl:SetPoint("BOTTOMLEFT", o.f, "BOTTOMLEFT", 0, EDGE_T); H.bl:SetWidth(EDGE_T)
    H.br:ClearAllPoints(); H.br:SetPoint("TOPRIGHT", o.f, "TOPRIGHT", 0, -EDGE_T); H.br:SetPoint("BOTTOMRIGHT", o.f, "BOTTOMRIGHT", 0, EDGE_T); H.br:SetWidth(EDGE_T)
    -- a bar's fill area (its own icon stays the body's)
    H.fill:ClearAllPoints()
    H.fill:SetAllPoints(o.fill)
    H.fill.on = nil
    -- text boxes follow their FontStrings
    for key, fs in pairs({ name = o.name, time = o.time, stacks = o.stk }) do
        local h = H[key]
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", fs, "TOPLEFT", -TEXT_PAD_X, TEXT_PAD_Y)
        h:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", TEXT_PAD_X, -TEXT_PAD_Y)
        h.on = nil
    end
    self:SyncHits(o, s)
end

-- which pieces exist right now: a text only while it shows something, the fill only for a bar.
-- Called on every sample tick: no tables, SetShown only when the answer changes.
function Panel:SyncHits(o, s)
    local H = o.pvHits
    if not H then return end
    s = s or self.style or NS.StyleOf(self.gid)
    local function Set(h, on)
        -- (T-654) the frame that holds a running text drag stays up: a hidden frame gets no OnMouseUp
        if not on and self.drag and self.drag.hit == h then return end
        if h.on ~= on then
            h.on = on
            h:SetShown(on)
            if not on and self.hoverHit == h then self:Unhover(h) end
        end
    end
    Set(H.fill, s.display ~= "icons" and s.display ~= "text" and o.fill:IsShown() == true)
    Set(H.name, o.name:IsShown() and o.name:GetAlpha() > 0 and (o.name:GetText() or "") ~= "")
    Set(H.time, o.time:IsShown() and o.time:GetAlpha() > 0 and (o.time:GetText() or "") ~= "")
    Set(H.stacks, o.stk:IsShown() and o.stk:GetAlpha() > 0 and (o.stk:GetText() or "") ~= "")
end

-- the soft outline around the piece under the mouse, and its one-line tooltip
function Panel:Hover(h)
    if self.drag then return end
    local o, piece = h.bar, h.piece
    local anchor = h
    if o and (piece == "border" or piece == "body") then anchor = o.f
    elseif o and piece == "fill" then anchor = o.fill end
    self.hoverHit = h
    local hv = self.hover
    hv:ClearAllPoints()
    hv:SetPoint("TOPLEFT", anchor, "TOPLEFT", -1, 1)
    hv:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 1, -1)
    hv:SetFrameLevel((o and o.f:GetFrameLevel() or self.content:GetFrameLevel()) + 40)
    hv:Show()
    local tip = TIPS[piece]
    if tip and TEXT_PIECE[piece] and self.onTextMove and self:TextKind() then
        tip = tip .. " · drag to move (Shift: snap)"
    end
    if piece == "body" and o then
        local cfg = self.list[o.pvIndex or 0]
        tip = "Aura: " .. ((cfg and ((cfg.label and cfg.label ~= "" and cfg.label) or cfg.name)) or "?")
    end
    if tip then
        GameTooltip:SetOwner(h, "ANCHOR_TOP")
        GameTooltip:SetText(tip, 1, 1, 1)
        GameTooltip:Show()
    end
end

-- h: the frame left (nil: whatever is hovered, a panel hiding or a piece disappearing)
function Panel:Unhover(h)
    if h and self.hoverHit and self.hoverHit ~= h then return end
    self.hoverHit = nil
    self.hover:Hide()
    if GameTooltip:IsShown() then
        local owner = GameTooltip:GetOwner()
        if h == nil or owner == h then GameTooltip:Hide() end
    end
end

-- a click without movement on a piece: hand it to the owner
function Panel:Pick(h)
    if not self.onPick then return end
    local o = h.bar
    local i = o and o.pvIndex
    local ok, err = pcall(self.onPick, h.piece, i and self.list[i] or nil, i and self.index[i] or nil)
    if not ok and NS.Error then NS.Error("preview", err) end
end

-- T-226: a right click on a piece: hand it to the owner (onMenu(hit, cfg, index)), which opens
-- the menu at the cursor. The panel knows no page.
function Panel:Menu(h)
    if not self.onMenu then return end
    local o = h.bar
    local i = o and o.pvIndex
    local cfg = i and self.list[i] or nil
    if not cfg then return end
    local ok, err = pcall(self.onMenu, h, cfg, self.index[i])
    if not ok and NS.Error then NS.Error("preview", err) end
end

----------------------------------------------------------------------------
-- T-227: drag an item to a new place in its group. A press that moves farther than the click
-- threshold starts the drag: a ghost follows the cursor, an accent line shows where it lands
-- (before / after the nearest item). The drop goes to the owner: onMove(from, target, after) with
-- NS.BarList places (self.index); the panel saves nothing. No OnUpdate runs unless a button is held.
----------------------------------------------------------------------------

-- the direction the items follow, as a screen step: dx, dy (y up is positive), and whether the
-- group's order runs along a line of columns
local function OrderStep(s, L)
    if s.display == "icons" then
        if L.col then return 0, (s.growV == "UP") and 1 or -1 end
        return (s.growH == "LEFT") and -1 or 1, 0
    end
    return 0, (s.grow == "UP") and 1 or -1
end

local function ItemBox(o)
    local x, y = o.f:GetCenter()
    return x, y, o.f:GetWidth(), o.f:GetHeight()
end

function Panel:Watch()
    if not self.dragger then self.dragger = CreateFrame("Frame") end
    self.dragger:SetScript("OnUpdate", function() self:DragTick() end)
end

function Panel:Unwatch()
    if self.dragger then self.dragger:SetScript("OnUpdate", nil) end
end

-- the ghost, the insertion line, the snap dot and the Esc catcher: made on the first drag
function Panel:DragParts()
    if not self.ghost then
        local UI, C = NS.UI, NS.UI.C
        local dot = CreateFrame("Frame", nil, self.content)
        dot:SetSize(9, 9)
        dot:EnableMouse(false)
        UI.Tex(dot, "OVERLAY", C.accent):SetAllPoints()
        dot:Hide()
        self.snapDot = dot
        local g = CreateFrame("Frame", nil, UIParent)
        g:SetFrameStrata("TOOLTIP")
        g:EnableMouse(false)
        g.bg = UI.Tex(g, "BACKGROUND", C.accentSoft)
        g.bg:SetAllPoints()
        UI.Outline(g, C.accent)
        g.label = UI.Text(g, "", 11, C.text, "CENTER")
        g.label:SetPoint("CENTER")
        self.ghost = g
        local m = CreateFrame("Frame", nil, self.content)
        UI.Tex(m, "OVERLAY", C.accent):SetAllPoints()
        m:EnableMouse(false)
        m:Hide()
        self.mark = m
        local k = CreateFrame("Frame", nil, self.frame)
        -- (SetPropagateKeyboardInput is restricted in combat: Esc-to-cancel is only out of combat)
        k:SetScript("OnKeyDown", function(frame, key)
            if InCombatLockdown() then return end
            -- no drag running (one that crossed into combat left the catcher on): let the keys through
            if not self.drag then
                frame:EnableKeyboard(false)
                frame:SetPropagateKeyboardInput(true)
                return
            end
            if key == "ESCAPE" then
                frame:SetPropagateKeyboardInput(false)
                self:EndDrag(false)
            else
                frame:SetPropagateKeyboardInput(true)
            end
        end)
        self.keys = k
    end
end

function Panel:StartDrag(h)
    local o = h.bar
    local i = o and o.pvIndex
    if not (i and self.list[i]) then return end
    self:DragParts()
    local cfg = self.list[i]
    local scale = o.f:GetEffectiveScale() / UIParent:GetEffectiveScale()
    self.ghost:SetSize(math.max(24, o.f:GetWidth() * scale), math.max(24, o.f:GetHeight() * scale))
    self.ghost.label:SetText(((cfg.label and cfg.label ~= "" and cfg.label) or cfg.name or ""))
    self.ghost:SetAlpha(0.8)
    self.ghost:Show()
    self.drag = { from = i, o = o }
    self:Unhover()
    if not InCombatLockdown() then
        self.keys:EnableKeyboard(true)
        self.keys:SetPropagateKeyboardInput(true)
    end
    self.mark:SetFrameLevel(self.content:GetFrameLevel() + 120)
end

-- where the cursor would drop: the nearest item's list place and whether after it; nil when
-- outside the group's area or at the item's own place
function Panel:DropTarget()
    local d = self.drag
    local n = #self.list
    if not d or n < 2 then return end
    local es = self.edge:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    cx, cy = cx / es, cy / es
    local l, r, b, t = self.edge:GetLeft(), self.edge:GetRight(), self.edge:GetBottom(), self.edge:GetTop()
    if not (l and r and b and t) then return end
    local pad = 12
    if cx < l - pad or cx > r + pad or cy < b - pad or cy > t + pad then return end
    local s = self.style or NS.StyleOf(self.gid)
    local L = s.display == "icons" and NS.IconLayout(s, n, self.gid) or {}
    local sx, sy = OrderStep(s, L)
    local best, bd, bx, by
    for i = 1, n do
        local o = self.bars[i]
        if o and o.f:IsShown() then
            local x, y = ItemBox(o)
            if x and y then
                local k = o.f:GetEffectiveScale() / es
                local dx, dy = (cx - x * k), (cy - y * k)
                local dist = dx * dx + dy * dy
                if not bd or dist < bd then best, bd, bx, by = i, dist, dx, dy end
            end
        end
    end
    if not best then return end
    local after = (bx * sx + by * sy) > 0
    local from = d.from
    if best == from or (not after and best == from + 1) or (after and best == from - 1) then return end
    return best, after, sx, sy
end

function Panel:DragTick()
    local p = self.press
    if not p then
        if not self.drag then self:Unwatch() end
        return
    end
    if not IsMouseButtonDown("LeftButton") then       -- the release went to nobody
        self.press = nil
        -- (T-654) a text drag restyles the preview on every move, which can hide the text's hit frame (its
        -- text is empty for a tick): that frame then never gets its OnMouseUp. The button is up, so the text
        -- is dropped where it is (only Esc cancels a text drag). Any other drag is cancelled, as before.
        if self.drag then self:EndDrag(self.drag.text == true) else self:Unwatch() end
        return
    end
    local x, y = GetCursorPosition()
    if not self.drag then
        local h = p.hit
        if not h then return end
        local dx, dy = x - p.x, y - p.y
        if dx * dx + dy * dy <= DRAG_PX2 then return end
        if h == self.frame or h.piece == "edge" then
            -- T-242: the empty background (the panel, the group's edge) pans a zoomed view
            if self.zoom > 1 then self:StartPan(p.x, p.y) end
        elseif not h.bar then
            return
        elseif TEXT_PIECE[h.piece] and self.onTextMove and self:TextKind() then
            self:StartTextDrag(h, p.x, p.y)             -- T-233: a text moves, the item stays
        elseif not self.single and #self.list >= 2 then
            self:StartDrag(h)
        end
        if not self.drag then return end
    end
    if self.drag.text then self:TextTick(x, y) return end
    if self.drag.pan then self:PanTick(x, y) return end
    local us = UIParent:GetEffectiveScale()
    self.ghost:ClearAllPoints()
    self.ghost:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / us, y / us)
    local best, after, sx, sy = self:DropTarget()
    local m = self.mark
    if not best then m:Hide(); self.drag.target = nil; return end
    local o = self.bars[best]
    self.drag.target, self.drag.after = best, after
    m:ClearAllPoints()
    local f = o.f
    if sx ~= 0 then
        -- items follow a row: the line stands on the item's left or right edge
        local right = (after and sx > 0) or (not after and sx < 0)
        if right then
            m:SetPoint("TOPLEFT", f, "TOPRIGHT", 0, 2); m:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 3, -2)
        else
            m:SetPoint("TOPLEFT", f, "TOPLEFT", -3, 2); m:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", 0, -2)
        end
    else
        local top = (after and sy > 0) or (not after and sy < 0)
        if top then
            m:SetPoint("TOPLEFT", f, "TOPLEFT", -2, 3); m:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 2, 0)
        else
            m:SetPoint("TOPLEFT", f, "BOTTOMLEFT", -2, 0); m:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 2, -3)
        end
    end
    m:Show()
end

-- drop: true hands the move to the owner when it lands somewhere new; false cancels
function Panel:EndDrag(drop)
    local d = self.drag
    self.drag = nil
    self.press = nil          -- a release after a cancel must not count as a click
    self:Unwatch()
    if self.ghost then self.ghost:Hide() end
    if self.mark then self.mark:Hide() end
    if self.snapDot then self.snapDot:Hide() end
    if self.keys and not InCombatLockdown() then self.keys:EnableKeyboard(false) end
    if d and d.text then self:EndTextDrag(d, drop) return end
    if d and d.pan then return end
    if not (drop and d and d.target and self.onMove) then return end
    local from, target = self.index[d.from], self.index[d.target]
    if not (from and target) then return end
    local ok, err = pcall(self.onMove, from, target, d.after == true)
    if not ok and NS.Error then NS.Error("preview", err) end
end

----------------------------------------------------------------------------
-- T-233: drag a text (time, stacks, name) of an item to move it. The text's shared layout entry
-- (NS.db.textLayout[kind][key]: pos, x, y) is changed through the owner: onTextMove(kind, key, x, y,
-- pos, done) writes it and restyles, so the preview and the live bars move together; textSpots(kind)
-- returns the Text tab's position list ({ { label, value }, ... }). Shift at release snaps the
-- anchor to the nearest spot of that list (x / y back to 0). Esc restores what it was.
----------------------------------------------------------------------------

-- the layout kind of the previewed group's texts ("bars" | "icons"; nil: resource groups)
function Panel:TextKind()
    local s = self.style or NS.StyleOf(self.gid)
    local d = s and s.display
    if d == "icons" then return "icons" end
    if d == "resources" or d == "text" then return nil end     -- (T-757: a text line's texts are placed by its own order and alignment)
    return "bars"
end

local function Round(v) return math.floor(v + 0.5) end
local function Clamp60(v) return math.max(-60, math.min(60, v)) end

function Panel:TextMove(d, x, y, pos, done)
    if not self.onTextMove then return end
    local ok, err = pcall(self.onTextMove, d.kind, d.key, x, y, pos, done)
    if not ok and NS.Error then NS.Error("preview", err) end
end

function Panel:StartTextDrag(h, px, py)
    local kind, key = self:TextKind(), h.piece
    -- (T-776) the group's own copy when it has one, else the shared layout: what the owner's onTextMove edits too
    local tlay = kind and NS.TextLayoutFor(self.style or NS.StyleOf(self.gid), kind)
    local e = tlay and tlay[key]
    if not (e and self.onTextMove) then return end
    self:DragParts()
    local ox, oy = e.x or 0, e.y or 0
    self.drag = { text = true, kind = kind, key = key, o = h.bar, hit = h, cx = px, cy = py,
        ox = ox, oy = oy, opos = e.pos, x = ox, y = oy, pos = e.pos }
    self:Unhover()
    if not InCombatLockdown() then
        self.keys:EnableKeyboard(true)
        self.keys:SetPropagateKeyboardInput(true)
    end
end

-- where a spot of the position list puts the text's centre, in the content's units
local function SpotPoint(region, fs, value)
    local l, r, b, t = region:GetLeft(), region:GetRight(), region:GetBottom(), region:GetTop()
    if not (l and r and b and t) then return end
    local w, h = math.max(6, fs:GetStringWidth() or 0), math.max(6, fs:GetStringHeight() or 0)
    local cx, cy = (l + r) / 2, (b + t) / 2
    local side = value:match("^ABOVE(.*)$") or value:match("^BELOW(.*)$")
    if side then
        local x = (side == "LEFT" and l + w / 2) or (side == "RIGHT" and r - w / 2) or cx
        local y = value:find("^ABOVE") and (t + 2 + h / 2) or (b - 2 - h / 2)
        return x, y
    elseif value == "OUTLEFT" then return l - 2 - w / 2, cy
    elseif value == "OUTRIGHT" then return r + 2 + w / 2, cy
    end
    local x = (value:find("LEFT") and l + w / 2) or (value:find("RIGHT") and r - w / 2) or cx
    local y = (value:find("TOP") and t - h / 2) or (value:find("BOTTOM") and b + h / 2) or cy
    return x, y
end

-- the spot of the list nearest the cursor: value, label, x, y (content units)
function Panel:NearestSpot(d)
    if not self.textSpots then return end
    local o = d.o
    local ok, items = pcall(self.textSpots, d.kind)
    if not ok then NS.Error("preview text spots", items) end
    if not (ok and type(items) == "table") then return end
    local fs = (d.key == "time" and o.time) or (d.key == "name" and o.name) or o.stk
    local es = self.content:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    cx, cy = cx / es, cy / es
    local s = self.style or NS.StyleOf(self.gid)
    local best, bd, bl, bx, by
    for _, it in ipairs(items) do
        local value = it[2]
        if type(value) == "string" then
            local region = o.icon
            local plain = value:gsub("^ICON:", "")
            if d.kind == "bars" and not value:find("^ICON:") then region = o.fill end
            if d.kind == "bars" and value:find("^ICON:") and not s.showIcon then region = o.fill end
            -- an aura icon's count above the icon stands on the outer frame (its border's edge)
            if d.key == "stacks" and d.kind == "icons" and value:find("^ABOVE") and NS.IsAuraGroup(self.gid) then
                region = o.f
            end
            local x, y
            if region then x, y = SpotPoint(region, fs, plain) end
            if x then
                local dist = (x - cx) ^ 2 + (y - cy) ^ 2
                if not bd or dist < bd then best, bd, bl, bx, by = value, dist, it[1], x, y end
            end
        end
    end
    return best, bl, bx, by
end

function Panel:TextTick(cx, cy)
    local d = self.drag
    local k = self.content:GetEffectiveScale()
    if not (k and k > 0) then return end
    local nx = Clamp60(Round(d.ox + (cx - d.cx) / k))
    local ny = Clamp60(Round(d.oy + (cy - d.cy) / k))
    if nx ~= d.x or ny ~= d.y then
        d.x, d.y = nx, ny
        self:TextMove(d, nx, ny, d.pos, false)
    end
    local tip
    if IsShiftKeyDown() then
        local value, label, x, y = self:NearestSpot(d)
        if value then
            local dot = self.snapDot
            dot:ClearAllPoints()
            dot:SetPoint("CENTER", self.content, "BOTTOMLEFT", x - self.content:GetLeft(), y - self.content:GetBottom())
            dot:SetFrameLevel(self.content:GetFrameLevel() + 130)
            dot:Show()
            tip = "Snap: " .. tostring(label)
        end
    end
    if not tip then
        self.snapDot:Hide()
        tip = ("X %d, Y %d"):format(d.x, d.y)
    end
    if d.tip ~= tip and d.hit then
        d.tip = tip
        GameTooltip:SetOwner(d.hit, "ANCHOR_TOP")
        GameTooltip:SetText(tip, 1, 1, 1)
        GameTooltip:Show()
    end
end

-- the drop (drop = true) or the cancel of a text drag (the drag state is already cleared)
function Panel:EndTextDrag(d, drop)
    if d.hit and GameTooltip:IsShown() and GameTooltip:GetOwner() == d.hit then GameTooltip:Hide() end
    if not drop then
        self:TextMove(d, d.ox, d.oy, d.opos, true)
        return
    end
    if IsShiftKeyDown() then
        local value = self:NearestSpot(d)
        if value then
            self:TextMove(d, 0, 0, value, true)
            return
        end
    end
    self:TextMove(d, d.x, d.y, d.pos, true)
end

-- the sample's kind of motion
local function Kind(cfg)
    if cfg.source == "cooldown" or cfg.source == "item" then return "cooldown" end
    return "aura"
end

local function WantsStacks(cfg)
    return cfg.stackAura ~= nil or cfg.bigStacks == true
end

-- per preview bar: the effects (pandemic, glow), made once
local function Effects(o)
    if o.pvPan then return end
    local K = NS.Containers
    if not (K and K.NewEffect) then return end
    local okP, pan = pcall(K.NewEffect, o.f)
    local okG, glow = pcall(K.NewEffect, o.f)
    if not (okP and okG) then
        geterrorhandler()(okP and glow or pan)
        return
    end
    o.pvPan, o.pvGlow = pan, glow
    for _, e in ipairs({ o.pvPan, o.pvGlow }) do
        for _, ag in ipairs(e.anims) do ag:Play() end
        e.root:Hide()
    end
end

-- T-261: the gold swipe's sample on an icon (cfg.buffSwipe, icon groups only): a preview-only
-- overlay over the icon, made once per preview bar. It is what Container/Overlays.lua's STYLE.buffswipe
-- lays over the live icon: the icon in full colour, a pale gold swipe (not reversed) and, for a
-- player buff, a 1px gold border. No mouse; only sample numbers; hidden by Panel:StepGold when
-- the group is not icons or the entry has no gold swipe.
local function GoldOverlay(o)
    if o.pvGold then return o.pvGold end
    local K = NS.Containers
    if not (K and K.BUFF_SWIPE_COLOR and K.BUFF_BORDER_COLOR and o.icon) then return nil end
    local g = CreateFrame("Frame", nil, o.f)
    g:EnableMouse(false)
    g:SetAllPoints(o.icon)
    g:SetFrameLevel(o.f:GetFrameLevel() + 5)
    g.icon = g:CreateTexture(nil, "ARTWORK")
    g.icon:SetAllPoints()
    g.cd = CreateFrame("Cooldown", nil, g, "CooldownFrameTemplate")
    g.cd:SetAllPoints()
    g.cd:EnableMouse(false)
    g.cd:SetHideCountdownNumbers(true)
    g.cd:SetDrawBling(false)
    g.cd:SetDrawEdge(false)
    g.cd:SetDrawSwipe(true)
    g.cd:SetReverse(false)
    g.cd:SetSwipeColor(unpack(K.BUFF_SWIPE_COLOR))
    local c = K.BUFF_BORDER_COLOR
    g.edges = {}
    for k = 1, 4 do
        local t = g:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
        g.edges[k] = t
    end
    local px = (NS.PixelSize and NS.PixelSize(o.f)) or 1
    g.edges[1]:SetPoint("TOPLEFT"); g.edges[1]:SetPoint("TOPRIGHT"); g.edges[1]:SetHeight(px)
    g.edges[2]:SetPoint("BOTTOMLEFT"); g.edges[2]:SetPoint("BOTTOMRIGHT"); g.edges[2]:SetHeight(px)
    g.edges[3]:SetPoint("TOPLEFT"); g.edges[3]:SetPoint("BOTTOMLEFT"); g.edges[3]:SetWidth(px)
    g.edges[4]:SetPoint("TOPRIGHT"); g.edges[4]:SetPoint("BOTTOMRIGHT"); g.edges[4]:SetWidth(px)
    g:Hide()
    o.pvGold = g
    return g
end

-- Draw group `gid` of spec `tag`; `selected`: the cfg to outline (or nil);
-- display: "bars" | "icons" to draw the group that way whatever it is set to
-- single (T-226): draw only `selected`, centred and larger (the aura page); the sample effects run
function Panel:Show(gid, tag, selected, display, single)
    -- (an item drag: the list is about to change under it. A text drag survives: the same items stay)
    if self.drag and not self.drag.text then self:EndDrag(false) end
    -- T-242: another group (or the aura-alone view) starts at Fit; the same group keeps its zoom
    local viewKey = tostring(gid) .. (single and "|alone" or "|group")
    if viewKey ~= self.viewKey then
        self.viewKey = viewKey
        self.zoom, self.panX, self.panY = 1, 0, 0
    end
    self.gid, self.tag, self.selected = gid, tag, selected
    local base = NS.StyleOf(gid)
    if display and base.display ~= display then
        self.style = setmetatable({ display = display }, { __index = base })
    else
        self.style = nil
    end
    local list = {}
    local index = self.index
    local function Scan(only)
        list = {}
        for k = #index, 1, -1 do index[k] = nil end
        for at, cfg in ipairs(NS.BarList(tag)) do
            -- (T-757) only what the group's kind shows: a text group draws cooldowns and items, not auras (NS.KindTakes)
            if NS.GroupOf(cfg, tag) == gid and (not only or cfg == only) and (NS.KindTakes == nil or NS.KindTakes(gid, cfg)) then
                list[#list + 1] = cfg
                index[#list] = at         -- the place in the spec's list (a click on the aura goes there)
            end
        end
    end
    single = single and selected ~= nil
    Scan(single and selected or nil)
    if single and #list == 0 then single = false; Scan(nil) end     -- not in this group: the group
    self.single = single
    self.list = list
    self.toggle:SetShown(self.onToggle ~= nil)
    if self.onToggle then
        self.toggle:SetLabel(single and "Show whole group" or "Show only this aura")
    end
    local s = NS.StyleOf(gid)
    local K = NS.Containers
    for i, cfg in ipairs(list) do
        local o = self.bars[i]
        if not o then
            o = NS.Display.NewPreviewBar(self.content)
            self.bars[i] = o
        end
        o.styleOverride = self.style
        -- T-261: what Bars.lua sets from cfg.buffSwipe when it builds a live icon (BindPreview doesn't):
        -- the debuff-only spell is grey (staticGrey) and, replacing, has no cooldown of its own. Icons
        -- only: a bar group has no gold overlay over its icon to carry the colour.
        local bsw = (self.style or s).display == "icons" and cfg.source == "cooldown"
            and type(cfg.buffSwipe) == "table" and cfg.buffSwipe.unit == "target" and cfg.buffSwipe or nil
        o.hideOwnCooldown = (bsw and bsw.replace == true) or nil
        o.staticGrey = (bsw and (bsw.grey == true or bsw.replace == true)) or nil
        o:BindPreview(cfg, gid)
        o.pvCycle, o.pvState, o.pvGoldKey = nil, nil, nil
        if o.pvGold then o.pvGold:Hide(); o.pvGold.cycle = nil end
        Effects(o)
        if o.pvPan then
            local w, h = K.GroupSize(gid)
            if self.style then
                local st = self.style
                if st.display == "icons" then w, h = NS.IconDims(st) else w, h = st.width, st.height end
            end
            local level = o.f:GetFrameLevel() + 8
            K.ApplyLook(o.pvPan, "pandemic", w, h, level, cfg)
            K.ApplyLook(o.pvGlow, "glow", w, h, level + 2, cfg)
            for _, e in ipairs({ o.pvPan, o.pvGlow }) do
                for _, ag in ipairs(e.anims) do pcall(ag.Restart, ag) end
            end
        end
    end
    for i = #list + 1, #self.bars do
        local o = self.bars[i]
        o.f:Hide()
        if o.pvPan then o.pvPan.root:Hide(); o.pvGlow.root:Hide() end
        if o.pvGold then o.pvGold:Hide() end
    end
    self.empty:SetShown(#list == 0)
    self:Layout()
end

function Panel:Restyle()
    for i = 1, #self.list do
        local o = self.bars[i]
        if o then o:Style() end
    end
    self:Layout()
end

-- bars stacked, or icons in rows (growing as the group's settings say)
function Panel:Layout()
    local s = self.style or NS.StyleOf(self.gid)
    local n = #self.list
    local cw, ch = 1, 1
    -- T-234: the "+" slot is the item after the last one (not in the aura-alone view)
    local plus = self.onAdd ~= nil and not self.single and self.gid ~= nil
    local total = n + (plus and 1 or 0)
    local px, py, pw0, ph0
    if total > 0 then
        if s.display == "icons" then
            local L = NS.IconLayout(s, total, self.gid)
            cw, ch = L.W, L.H
            for i = 1, n do
                local o = self.bars[i]
                local x, y = NS.IconTopLeft(s, L, i - 1, total)
                o.f:ClearAllPoints()
                o.f:SetPoint("TOPLEFT", self.content, "TOPLEFT", x, -y)
            end
            if plus then
                px, py = NS.IconTopLeft(s, L, n, total)
                pw0, ph0 = L.iw, L.ih
            end
        else
            local W, H, gap = NS.BarMetrics(s, self.content)
            local step = H + gap
            cw, ch = W, total * step - gap
            for i = 1, n do
                local o = self.bars[i]
                local slot = (s.grow == "UP") and (total - i) or (i - 1)
                o.f:ClearAllPoints()
                o.f:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -slot * step)
            end
            if plus then
                px, py = 0, ((s.grow == "UP") and 0 or n) * step
                pw0, ph0 = W, H
            end
        end
    end
    self:PlacePlus(plus and px, py, pw0, ph0)
    self.empty:ClearAllPoints()
    if plus then self.empty:SetPoint("TOP", self.frame, "TOP", 0, -24) else self.empty:SetPoint("CENTER") end
    self.content:SetSize(math.max(1, cw), math.max(1, ch))
    -- T-224: the pieces of every item and the group's edge follow this layout
    self.edge:SetShown(n > 0)
    for i = 1, n do
        local o = self.bars[i]
        o.pvIndex = i
        if not o.pvHits then self:MakeHits(o) end
        self:FitHits(o, s)
    end
    -- fit the panel. T-242: a group that would fit below 80 % at the normal height (and is held back
    -- by its height, not its width) makes the panel taller, up to 230; back to the normal height when
    -- it is small again. Only set when the wanted height really changes (no relayout loop).
    local f = self.frame
    local pw = f:GetWidth() - 24
    local baseH = self.baseH or 130
    local wantH = baseH
    if not self.single and total > 0 and pw > 0 then
        local hs = (baseH - 28) / math.max(1, ch)
        local ws = pw / math.max(1, cw)
        if hs < TALL_BELOW and hs < ws then
            wantH = math.min(TALL_CAP, math.max(baseH, math.ceil(ch * math.min(1, ws) + 28)))
        end
    end
    if math.abs(f:GetHeight() - wantH) > 0.5 then f:SetHeight(wantH) end
    local ph = f:GetHeight() - 28
    local scale = 1
    local most = self.single and 2.5 or 1       -- an aura alone may grow; a group never does
    if pw > 0 and ph > 0 then scale = math.min(most, pw / math.max(1, cw), ph / math.max(1, ch)) end
    if self.single then self.zoom = 1 end
    self.fit, self.cw, self.ch = scale, cw, ch
    self.zoomBox:ClearAllPoints()
    if self.toggle:IsShown() then
        self.zoomBox:SetPoint("TOPRIGHT", self.toggle, "TOPLEFT", -6, 0)
    else
        self.zoomBox:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -5)
    end
    self.zoomBox:SetShown(not self.single and n > 0)
    self:ApplyView()
    -- outline the aura being edited (alone, the outline would only frame the whole preview)
    self.hl:Hide()
    for i, cfg in ipairs(self.list) do
        if cfg == self.selected and not self.single then
            self.hl:ClearAllPoints()
            self.hl:SetPoint("TOPLEFT", self.bars[i].f, "TOPLEFT", -3, 3)
            self.hl:SetPoint("BOTTOMRIGHT", self.bars[i].f, "BOTTOMRIGHT", 3, -3)
            self.hl:SetFrameLevel(self.bars[i].f:GetFrameLevel() + 20)
            self.hl:Show()
        end
    end
end

-- sample timers, staggered so the group doesn't move in lockstep
local elapsed = 0
function Panel:Tick(dt)
    elapsed = elapsed + dt
    if elapsed < 0.05 then return end
    elapsed = 0
    local now = GetTime()
    for i, cfg in ipairs(self.list) do
        local o = self.bars[i]
        if o then
            self:Step(o, i, cfg, now)
            self:SyncHits(o)      -- (the time and the count change with the sample timer)
        end
    end
end

-- T-261: the sample cycle of an icon with a gold swipe (14 s): 6 s gold (the buff / debuff is up:
-- the full-colour icon, the pale swipe running, a gold border for a player buff, the group's
-- pandemic look in the last 30 %), then the normal look: the spell's own 6 s cooldown and 2 s ready
-- (with "replace" no cooldown of its own), grey meanwhile if the debuff-only spell is set grey.
-- Returns true when it drew the entry (the generic sample is skipped).
function Panel:StepGold(o, i, cfg, now)
    local bs = cfg.source == "cooldown" and type(cfg.buffSwipe) == "table" and cfg.buffSwipe or nil
    local g = o.pvGold
    if not (bs and (self.style or NS.StyleOf(self.gid)).display == "icons") then
        if g and g:IsShown() then g:Hide(); g.cycle = nil end
        return false
    end
    g = g or GoldOverlay(o)
    if not g then return false end
    local PERIOD, GOLD, CD = 14, 6, 6
    local clock = now + i * 1.7
    local t = clock % PERIOD
    local cycle = math.floor(clock / PERIOD)
    local gold = t < GOLD
    -- the underlying icon (what shows when the overlay is away)
    local phase = gold and 0 or (t < GOLD + CD and 1 or 2)
    local key = cycle * 3 + phase
    if o.pvGoldKey ~= key then
        o.pvGoldKey = key
        if phase == 1 and not (bs.replace == true and bs.unit == "target") then
            o:FeedCooldown(nil, now - (t - GOLD), CD)
        else
            o:FeedReady()
        end
    end
    if gold then
        if g.cycle ~= cycle or not g:IsShown() then
            g.cycle = cycle
            local okT, tex = pcall(o.icon.GetTexture, o.icon)
            if okT and tex ~= nil then g.icon:SetTexture(tex) end
            local okC, a, b, c, d, e2, f2, h, k = pcall(o.icon.GetTexCoord, o.icon)
            if okC and a then g.icon:SetTexCoord(a, b, c, d, e2, f2, h, k) end
            g.icon:SetDesaturated(false)
            g.icon:SetVertexColor(1, 1, 1, 1)
            g.cd:SetCooldown(now - t, GOLD)
            -- a target debuff keeps the icon's own border; the gold one is for a player buff
            for _, e in ipairs(g.edges) do e:SetShown(bs.unit ~= "target") end
        end
        g:Show()
    else
        g:Hide()
        g.cycle = nil
    end
    if WantsStacks(cfg) then
        o.stk:SetAlpha(1)
        o:FeedText("stack", false, gold and "3" or "")      -- (T-666: "(3)" when a bar's count stands after the name)
    end
    if o.pvPan then
        o.pvPan.root:SetShown(gold and bs.pandemic == true and (GOLD - t) < GOLD * 0.3)
        o.pvGlow.root:SetShown(cfg.glowAura ~= nil and t > GOLD * 0.2 and t < GOLD * 0.8)
    end
    return true
end

function Panel:Step(o, i, cfg, now)
    if self:StepGold(o, i, cfg, now) then return end
    do
        local len = 6 + (i % 4) * 2
        local span = len + 2
        local clock = now + i * 1.3
        local t = clock % span
        local cycle = math.floor(clock / span)
        local start = now - t
        local running = t < len
        if Kind(cfg) == "cooldown" then
            if running and o.pvCycle ~= cycle then
                o.pvCycle = cycle
                o:FeedCooldown(nil, start, len)
            elseif not running and o.pvState ~= cycle then
                o.pvState = cycle
                o:FeedReady()
            end
        else
            if running and o.pvCycle ~= cycle then
                o.pvCycle = cycle
                o:FeedTimes(len, start + len)
            elseif not running and o.pvState ~= cycle then
                o.pvState = cycle
                o:FeedIdle()
            end
        end
        if WantsStacks(cfg) then
            o.stk:SetAlpha(1)
            o:FeedText("stack", false, running and "3" or "")
        end
        if o.pvPan then
            local aura = cfg.source == "target" or cfg.source == "player" or cfg.source == "selfdebuff"
            o.pvPan.root:SetShown(aura and cfg.pandemic == true and running and (len - t) < len * 0.3)
            o.pvGlow.root:SetShown(cfg.glowAura ~= nil and t > len * 0.2 and t < len * 0.8)
        end
    end
end

----------------------------------------------------------------------------
-- A look card (the welcome window's "Pick a look"): a small copy of the
-- standard layout, centred, drawn with the look's own values: two buff icons
-- (smaller than the main ones, NS.Looks.BuffSize),
-- the resource bar (as wide as the main row), five main icons (one ready, the
-- rest on a sample cooldown: dimmed and grey, with a timer), and three Utility
-- icons 5 px smaller. One screen pixel between the rows, as in the game.
-- Tied to no group: no NS.BarList, no NS.StyleOf, nothing saved; the times and
-- stacks are made up (nothing is read from an aura). Light on frames: one frame
-- per icon and one for the bar (textures and text on them), no Bar objects and
-- no cooldown frames; the card's OnUpdate only runs while it is shown.
--   local card = NS.Preview.NewCard(parent)       card.frame: place and size it
--   NS.Preview.CardSize(iconStyle, res)           -> w, h of the content (scale 1)
--   NS.Preview.CardScale(list, boxW, boxH)        -> one scale for every card
--   card:Set{ icons = style, res = table, entries = {...}, scale = number }
-- icons: the look's icon style (NS.Looks.StyleFor(id, "icons")): iconSize,
--   iconSpacing, iconZoom, border, borderSize, borderColor, font, outline,
--   iconFontSize, iconStackSize, iconDesaturate. res: the look's resource
--   values (NS.Looks.Get(id).data.res): texture, bgTexture, bgColor, border,
--   borderSize, borderColor, font, fontSize, outline, ["power.height"].
-- entries: { { name, icon, ... }, ... }: slots 1-2 the buffs, 3-7 the main
-- icons, 8-10 the Utility icons; a missing one (false / nil) draws the sample icon.
----------------------------------------------------------------------------

local SAMPLE = { name = "Sample", icon = 134400 }
local WHITE = "Interface\\Buttons\\WHITE8X8"
local BAR_BLUE = { 0.30, 0.65, 1.00 }       -- a look never sets power colours: the power bar's default blue
local BAR_FILL = 0.7                        -- how full the sample resource bar is
local SOULS_COLOR = { 0.64, 0.19, 0.79 }    -- the Soul Fragments bar's colour when the entry has none
local SOULS_VALUE, SOULS_MAX = 32, 50       -- its sample: 32 of 50 (scaled to the entry's maximum)
local SALVO_COLOR = { 0.85, 0.45, 1.00 }   -- the Arcane Salvo bar's colour when the entry has none
local SALVO_VALUE = 12                     -- its sample: 12 of Resources.SalvoMax() (T-255)
-- the sample slots in order. row: buffs | main | util. len: the sample's length
-- in seconds (the timer counts it down, then 2 s of "ready" / gap), off: a
-- head start so the icons don't move together; ready: always ready, no timer.
local SLOTS = {
    { row = "buffs", aura = true, len = 18, off = 0 },
    { row = "buffs", aura = true, len = 24, off = 7, stacks = true },
    { row = "main", ready = true },
    { row = "main", len = 9, off = 2 },
    { row = "main", len = 12, off = 5 },
    { row = "main", len = 7, off = 1 },
    { row = "main", len = 15, off = 9 },
    { row = "util", len = 10, off = 3 },
    { row = "util", ready = true },
    { row = "util", len = 14, off = 8 },
}
local ROW_N = { buffs = 2, main = 5, util = 3 }

-- every size of the card in the units of frame f (its screen pixel is what
-- everything snaps to): icon sizes, gap, borders, the bar, the rows' places
-- the pixel grid and the icon sizes of an icon style in the units of frame f
-- (shared by the cards and the big layout): px, Whole(v), Snap(v), b (the icon
-- border), gap, iw / ih (main icons), uw / uh (Utility: 5 px smaller), RowW(n, iw)
local function Base(si, f, tl)
    local px = NS.PixelSize(f)
    local function Whole(v) return NS.SnapPx(v, px) end
    local b = si.border and math.max(0, math.floor((si.borderSize or 1) + 0.5)) * px or 0
    local function Snap(v) return NS.SnapPx(v or 36, px, 2 * b + px) end
    local M = { px = px, b = b, gap = Whole(math.floor((si.iconSpacing or 0) + 0.5) * px), Whole = Whole, Snap = Snap }
    local w, h = si.iconWidth or si.iconSize or 36, si.iconHeight or si.iconSize or 36
    M.iw, M.ih = Snap(w), Snap(h)
    -- T-153: the stack count sits above its icon: the space the rows leave for it
    -- (the buff row's alone: the main and Utility counts are inside their icons, T-154)
    -- (T-776) a style with its own text positions (s.textLayout, the group's own copy) draws them too
    if tl == nil and type(si.textLayout) == "table" then tl = si.textLayout end
    M.tl = tl                           -- T-288: a text layout of its own (the style designer), else nil
    M.room = NS.StackRoom(si, f, true, tl)
    -- a look's sizes are the unscaled ones (5 px less for Utility); the
    -- player's own style brings its real step (si.utilityStep, Welcome.lua OwnStyle)
    local step = si.utilityStep or 5
    M.uw, M.uh = Snap(math.max(12, w - step)), Snap(math.max(12, h - step))
    -- the Buffs row: NS.Looks.BuffSize of the main icons (Looks.lua loads after
    -- this file, but Base only runs when something is drawn); for the
    -- player's own style the real size of its Buffs group (si.buffW / buffH,
    -- Welcome.lua OwnStyle) when it has one
    local BS = NS.Looks.BuffSize
    if si.buffW or si.buffH then
        M.bw, M.bh = Snap(si.buffW or si.buffH), Snap(si.buffH or si.buffW)
    else
        M.bw, M.bh = Snap(BS(w)), Snap(BS(h))
    end
    function M.RowW(n, iw) return n * (iw + M.gap) - M.gap end
    return M
end

local function Measure(si, res, f)
    local M = Base(si, f)
    local px, Whole, RowW = M.px, M.Whole, M.RowW
    local mainW = RowW(ROW_N.main, M.iw)
    M.rb = res.border and math.max(0, math.floor((res.borderSize or 1) + 0.5)) * px or 0
    M.rh = math.max(2 * M.rb + px, Whole(res["power.height"] or 14))
    M.rw = mainW                                -- the bar is as wide as the main row
    M.W = math.max(mainW, RowW(ROW_N.buffs, M.bw), RowW(ROW_N.util, M.uw))
    -- (the room above the first row too: the buffs' counts stand above it)
    M.y = { buffs = M.room }
    M.y.res = M.y.buffs + M.bh + px
    M.y.main = M.y.res + M.rh + px
    M.y.util = M.y.main + M.ih + px
    M.H = M.y.util + M.uh
    -- a row of n icons of width iw, centred, from the left in whole pixels
    function M.RowX(n, iw) return math.floor((M.W - RowW(n, iw)) / (2 * px)) * px end
    return M
end

-- the content's size at scale 1, in UI units (pixel-snapped like the real thing)
function PV.CardSize(si, res)
    local M = Measure(si, res, UIParent)
    return M.W, M.H
end

-- one scale for a set of cards, so a 28 px look stays smaller than a 46 px
-- one: the largest scale (at most 1) at which every look fits the box.
-- list: { { icons = style, res = table }, ... }
function PV.CardScale(list, boxW, boxH)
    local scale = 1
    for _, item in ipairs(list) do
        local w, h = PV.CardSize(item.icons, item.res)
        scale = math.min(scale, boxW / math.max(1, w), boxH / math.max(1, h))
    end
    return math.max(0.2, scale)
end

local SetFont = NS.Media.SetFont

local Card = {}
Card.__index = Card

-- A new FontString in the game has no font: SetText on it raises "Font not set", even
-- with "". Every text of the preview gets one when it is made (SetFont later replaces it),
-- so no branch, reused frame or tick can ever write to one without a font.
local function Text(parent, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    fs:SetFontObject("GameFontHighlightSmall")
    return fs
end

-- one sample icon: a frame with the border, the icon, a dimming layer and two texts
local function NewIcon(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.edge = f:CreateTexture(nil, "BACKGROUND")
    f.edge:SetAllPoints()
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.shade = f:CreateTexture(nil, "ARTWORK", nil, 1)
    f.shade:SetColorTexture(0, 0, 0, 0.5)
    f.shade:SetAllPoints(f.icon)
    f.time = Text(f)
    f.time:SetPoint("CENTER")
    f.time:SetTextColor(1, 1, 1, 1)
    f.stk = Text(f)
    f.stk:SetPoint("BOTTOMRIGHT", -1, 2)
    f.stk:SetJustifyH("RIGHT")
    f.stk:SetTextColor(1, 1, 1, 1)
    return f
end

-- the sample resource bar: border, background, a fill and a number in the middle
local function NewBar(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.edge = f:CreateTexture(nil, "BACKGROUND")
    f.edge:SetAllPoints()
    f.bg = f:CreateTexture(nil, "BORDER")
    f.fill = f:CreateTexture(nil, "ARTWORK")
    f.num = Text(f)
    f.num:SetPoint("CENTER")
    f.num:SetTextColor(1, 1, 1, 1)
    return f
end

-- a bar for the big layout (cast bar, tracked bars): the same plus a name on
-- the left and a time on the right
local function NewBar2(parent)
    local f = NewBar(parent)
    f.left = Text(f)
    f.left:SetJustifyH("LEFT")
    f.left:SetTextColor(1, 1, 1, 1)
    f.right = Text(f)
    f.right:SetJustifyH("RIGHT")
    f.right:SetTextColor(1, 1, 1, 1)
    return f
end

-- the border, background and fill of a sample bar of w x h (units of a frame
-- whose screen pixel is px). s: { border, borderSize, borderColor, bgTexture,
-- bgColor, texture, color = {r, g, b, a}, fill = 0..1 }. Returns the border
-- width and the width inside it. The caller sizes and places the frame.
local function StyleBar(bar, w, h, px, s)
    local rb = s.border and math.max(0, math.floor((s.borderSize or 1) + 0.5)) * px or 0
    if rb > 0 then
        bar.edge:SetColorTexture(unpack(s.borderColor or { 0, 0, 0, 1 }))
        bar.edge:Show()
    else
        bar.edge:Hide()
    end
    bar.bg:ClearAllPoints()
    bar.bg:SetPoint("TOPLEFT", rb, -rb)
    bar.bg:SetPoint("BOTTOMRIGHT", -rb, rb)
    bar.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    bar.bg:SetVertexColor(unpack(s.bgColor or { 0, 0, 0, 0.6 }))
    local innerW = math.max(px, w - 2 * rb)
    bar.fill:ClearAllPoints()
    bar.fill:SetPoint("TOPLEFT", rb, -rb)
    bar.fill:SetPoint("BOTTOMLEFT", rb, rb)
    bar.fill:SetWidth(math.max(px, math.floor(innerW * s.fill / px + 0.5) * px))
    bar.fill:SetTexture(NS.Media.Fetch("statusbar", s.texture))
    bar.fill:SetTexCoord(0, s.fill, 0, 1)
    local c = s.color
    bar.fill:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
    return rb, innerW
end

-- one sample icon of entry e (name, icon) at size w x h, in icon style si
-- aura: a buff row's icon (its count may stand above it)
local function StyleIcon(f, si, M, w, h, e, fsz, ssz, aura)
    f.tfmt = si.timeFormat == "short" and "short" or "mmss"     -- (T-664) the sample time follows the short format; else as it was
    f.darken = tonumber(si.iconDarken)               -- (T-665) dims the sample icon while it shows the cooldown grey
    if M.b > 0 then
        f.edge:SetColorTexture(unpack(si.borderColor or { 0, 0, 0, 1 }))
        f.edge:Show()
    else
        f.edge:Hide()
    end
    f.icon:ClearAllPoints()
    f.icon:SetPoint("TOPLEFT", M.b, -M.b)
    f.icon:SetPoint("BOTTOMRIGHT", -M.b, M.b)
    f.icon:SetTexture(e.icon or SAMPLE.icon)
    f.icon:SetTexCoord(NS.IconCoords(si, w, h))
    -- (T-155: the sizes drawn follow where the count stands, exactly as Render/Bars.lua does:
    -- fsz / ssz are the settings)
    local tsz, ssz2 = NS.IconTextSizes(si, aura == true and true or nil, h, M.tl)
    SetFont(f.time, si.font, tsz, si.outline)
    SetFont(f.stk, si.font, ssz2, si.outline)
    -- T-288: with a text layout of its own (M.tl) the time stands where that layout puts it too
    local tle = M.tl and M.tl.icons and M.tl.icons.time
    if type(tle) == "table" then NS.Display.PlaceText(f.time, f.icon, tle) end
    -- the count where the Text tab puts it (above the icon: on the outer frame, so its
    -- right edge is the border's, as Render/Bars.lua StyleIcon does)
    -- (T-154: only the buff row, an aura group, has it above; the main and Utility icons get
    -- the same corner inside the icon)
    local e, above = NS.StackEntry(aura == true and true or nil, M.tl)
    NS.Display.PlaceText(f.stk, above and f or f.icon, e)
    f.stk:SetShown(si.showStacks ~= false)
    f.state = nil                      -- drawn again by the next tick
end

-- one sample icon's made-up state at `now`: ready, running a cooldown (grey,
-- dimmed, a timer in whole seconds / 1:24) or, for an aura, gone. Texts and
-- layers are set only when the state or the second changes.
local function TickIcon(f, slot, now, desat)
    local state, text, stacks = "ready", "", ""
    if not slot.ready then
        local span = slot.len + 2
        local t = (now + slot.off) % span
        if t < slot.len then
            state, text = "running", NS.TimeString(f.tfmt or "mmss", slot.len - t)
            if slot.stacks then stacks = "3" end
        elseif slot.aura then
            state = "gone"
        end
    elseif slot.stacks then
        stacks = "3"
    end
    local sig = state .. "|" .. text
    if f.state ~= sig then
        f.state = sig
        f.time:SetText(text)
        f.stk:SetText(stacks)
        -- a cooldown recovering: dimmed and grey (an aura just runs; a gone one is dim)
        local cd = state == "running" and not slot.aura
        f.icon:SetDesaturated(cd and desat or false)
        local v = (cd and desat and f.darken and f.darken > 0) and (1 - math.min(f.darken, 80) / 100) or 1
        f.icon:SetVertexColor(v, v, v)
        f.shade:SetShown(cd or state == "gone")
    end
end

function PV.NewCard(parent)
    local self = setmetatable({ icons = {} }, Card)
    local f = CreateFrame("Frame", nil, parent)
    self.frame = f
    self.content = CreateFrame("Frame", nil, f)
    self.content:SetPoint("CENTER")
    self.content:SetSize(1, 1)
    self.bar = NewBar(self.content)
    for i = 1, #SLOTS do self.icons[i] = NewIcon(self.content) end
    self.since = 0
    f:SetScript("OnUpdate", function(_, dt) self:Tick(dt) end)
    return self
end

function Card:Set(o)
    local si, res = o.icons, o.res
    -- the scale first: everything snaps to whole screen pixels at it
    local c = self.content
    c:SetScale(math.max(0.2, o.scale or 1))
    local M = Measure(si, res, c)
    self.si = si
    local desat = si.iconDesaturate ~= false
    self.desat = desat
    local fsz, ssz = NS.FontSize(si, "icons"), NS.StackSize(si, "icons")
    local at = { buffs = 0, main = 0, util = 0 }
    for i, slot in ipairs(SLOTS) do
        local f = self.icons[i]
        local e = (o.entries and o.entries[i]) or SAMPLE
        local w, h = M.iw, M.ih
        if slot.row == "util" then w, h = M.uw, M.uh
        elseif slot.row == "buffs" then w, h = M.bw, M.bh end
        local n = ROW_N[slot.row]
        local k = at[slot.row]
        at[slot.row] = k + 1
        f:SetSize(w, h)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", c, "TOPLEFT", M.RowX(n, w) + k * (w + M.gap), -M.y[slot.row])
        StyleIcon(f, si, M, w, h, e, fsz, ssz, slot.row == "buffs")
    end
    -- the resource bar: the look's texture, background, border and height
    local bar = self.bar
    bar:SetSize(M.rw, M.rh)
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", c, "TOPLEFT", M.RowX(1, M.rw), -M.y.res)
    StyleBar(bar, M.rw, M.rh, M.px, { border = res.border, borderSize = res.borderSize, borderColor = res.borderColor,
        bgTexture = res.bgTexture, bgColor = res.bgColor, texture = res.texture, color = BAR_BLUE, fill = BAR_FILL })
    SetFont(bar.num, res.font, res.fontSize or 12, res.outline)
    bar.num:SetText("72")
    c:SetSize(math.max(1, M.W), math.max(1, M.H))
    self.since = 1                          -- draw the first state now
    self:Tick(0)
end

-- sample timers: a made-up cycle per icon, staggered so they don't move
-- together; whole seconds, then 1:24 above a minute. Nothing is set again
-- unless the second (or the state) changed.
function Card:Tick(dt)
    self.since = self.since + dt
    if self.since < 0.1 then return end
    self.since = 0
    local now = GetTime()
    for i, slot in ipairs(SLOTS) do TickIcon(self.icons[i], slot, now, self.desat) end
end

-- (T-616) the big layout (the welcome window's live preview, the Style designer's) is in UI/PreviewLayout.lua; it
-- draws with these parts of the look card (all fixed at load: functions, constants and read-only tables)
PS.Base, PS.Text, PS.NewIcon, PS.NewBar, PS.NewBar2 = Base, Text, NewIcon, NewBar, NewBar2
PS.StyleBar, PS.StyleIcon, PS.TickIcon = StyleBar, StyleIcon, TickIcon
PS.SAMPLE, PS.BAR_BLUE, PS.BAR_FILL = SAMPLE, BAR_BLUE, BAR_FILL
PS.SOULS_COLOR, PS.SOULS_VALUE, PS.SOULS_MAX, PS.SALVO_COLOR, PS.SALVO_VALUE = SOULS_COLOR, SOULS_VALUE, SOULS_MAX, SALVO_COLOR, SALVO_VALUE
