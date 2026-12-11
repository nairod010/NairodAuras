-- Preview: a group drawn inside the options window as it will look in game.
-- It uses real Bar objects (Bars.lua, D.NewPreviewBar) with sample timers:
-- cooldowns empty and refill then read Ready, buffs and debuffs drain, a
-- sample stack count shows where stacks would, the pandemic effect lights up
-- near the end of an aura and a glow pulses mid-cycle. The whole drawing
-- scales down to fit the panel; the aura being edited is outlined. At the end
-- of the file: a look card (the standard layout in a given look, no group).
local ADDON, NS = ...

local PV = {}
NS.Preview = PV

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
    f:SetScript("OnUpdate", function(_, dt) self:Tick(dt) end)
    return self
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

-- Draw group `gid` of spec `tag`; `selected`: the cfg to outline (or nil);
-- display: "bars" | "icons" to draw the group that way whatever it is set to
function Panel:Show(gid, tag, selected, display)
    self.gid, self.tag, self.selected = gid, tag, selected
    local base = NS.StyleOf(gid)
    if display and base.display ~= display then
        self.style = setmetatable({ display = display }, { __index = base })
    else
        self.style = nil
    end
    local list = {}
    for _, cfg in ipairs(NS.BarList(tag)) do
        if NS.GroupOf(cfg, tag) == gid then list[#list + 1] = cfg end
    end
    self.list = list
    local s = NS.StyleOf(gid)
    local K = NS.Containers
    for i, cfg in ipairs(list) do
        local o = self.bars[i]
        if not o then
            o = NS.Display.NewPreviewBar(self.content)
            self.bars[i] = o
        end
        o.styleOverride = self.style
        o:BindPreview(cfg, gid)
        o.pvCycle, o.pvState = nil, nil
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
    if n > 0 then
        if s.display == "icons" then
            local L = NS.IconLayout(s, n)
            cw, ch = L.W, L.H
            for i = 1, n do
                local o = self.bars[i]
                local x, y = NS.IconTopLeft(s, L, i - 1, n)
                o.f:ClearAllPoints()
                o.f:SetPoint("TOPLEFT", self.content, "TOPLEFT", x, -y)
            end
        else
            local W, H, gap = NS.BarMetrics(s, self.content)
            local step = H + gap
            cw, ch = W, n * step - gap
            for i = 1, n do
                local o = self.bars[i]
                local slot = (s.grow == "UP") and (n - i) or (i - 1)
                o.f:ClearAllPoints()
                o.f:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -slot * step)
            end
        end
    end
    self.content:SetSize(math.max(1, cw), math.max(1, ch))
    -- fit the panel
    local pw, ph = self.frame:GetWidth() - 24, self.frame:GetHeight() - 28
    local scale = 1
    if pw > 0 and ph > 0 then scale = math.min(1, pw / math.max(1, cw), ph / math.max(1, ch)) end
    self.content:SetScale(math.max(0.3, scale))
    -- outline the aura being edited
    self.hl:Hide()
    for i, cfg in ipairs(self.list) do
        if cfg == self.selected then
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
        if o then self:Step(o, i, cfg, now) end
    end
end

function Panel:Step(o, i, cfg, now)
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
            o.stk:SetText(running and "3" or "")
        end
        if o.pvPan then
            local aura = cfg.source == "target" or cfg.source == "player"
            o.pvPan.root:SetShown(aura and cfg.pandemic == true and running and (len - t) < len * 0.3)
            o.pvGlow.root:SetShown(cfg.glowAura ~= nil and t > len * 0.2 and t < len * 0.8)
        end
    end
end

----------------------------------------------------------------------------
-- A look card (the welcome window's "Pick a look"): a small copy of the
-- standard layout, centred, drawn with the look's own values: two buff icons,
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
local function Measure(si, res, f)
    local px = NS.PixelSize(f)
    local function Whole(v) return math.floor(v / px + 0.5) * px end
    local b = si.border and math.max(0, math.floor((si.borderSize or 1) + 0.5)) * px or 0
    local function Snap(v) return math.max(2 * b + px, Whole(v or 36)) end
    local M = { px = px, b = b, gap = Whole(math.floor((si.iconSpacing or 0) + 0.5) * px) }
    local w, h = si.iconWidth or si.iconSize or 36, si.iconHeight or si.iconSize or 36
    M.iw, M.ih = Snap(w), Snap(h)
    M.uw, M.uh = Snap(math.max(12, w - 5)), Snap(math.max(12, h - 5))
    local function RowW(n, iw) return n * (iw + M.gap) - M.gap end
    local mainW = RowW(ROW_N.main, M.iw)
    M.rb = res.border and math.max(0, math.floor((res.borderSize or 1) + 0.5)) * px or 0
    M.rh = math.max(2 * M.rb + px, Whole(res["power.height"] or 14))
    M.rw = mainW                                -- the bar is as wide as the main row
    M.W = math.max(mainW, RowW(ROW_N.buffs, M.iw), RowW(ROW_N.util, M.uw))
    M.y = { buffs = 0 }
    M.y.res = M.ih + px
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

local function SetFont(fs, name, size, outline)
    local path = NS.Media.Fetch("font", name)
    local o = (outline and outline ~= "") and outline or nil
    if not fs:SetFont(path, size, o) then
        if not fs:SetFont(STANDARD_TEXT_FONT, size, o) then fs:SetFontObject("GameFontHighlightSmall") end
    end
end

local Card = {}
Card.__index = Card

-- one sample icon: a frame with the border, the icon, a dimming layer and two texts
local function NewIcon(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.edge = f:CreateTexture(nil, "BACKGROUND")
    f.edge:SetAllPoints()
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.shade = f:CreateTexture(nil, "ARTWORK", nil, 1)
    f.shade:SetColorTexture(0, 0, 0, 0.5)
    f.shade:SetAllPoints(f.icon)
    f.time = f:CreateFontString(nil, "OVERLAY")
    f.time:SetPoint("CENTER")
    f.time:SetTextColor(1, 1, 1, 1)
    f.stk = f:CreateFontString(nil, "OVERLAY")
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
    f.num = f:CreateFontString(nil, "OVERLAY")
    f.num:SetPoint("CENTER")
    f.num:SetTextColor(1, 1, 1, 1)
    return f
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
        if slot.row == "util" then w, h = M.uw, M.uh end
        local n = ROW_N[slot.row]
        local k = at[slot.row]
        at[slot.row] = k + 1
        f:SetSize(w, h)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", c, "TOPLEFT", M.RowX(n, w) + k * (w + M.gap), -M.y[slot.row])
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
        SetFont(f.time, si.font, fsz, si.outline)
        SetFont(f.stk, si.font, ssz, si.outline)
        f.state = nil                       -- drawn again by the next tick
    end
    -- the resource bar: the look's texture, background, border and height
    local bar = self.bar
    bar:SetSize(M.rw, M.rh)
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", c, "TOPLEFT", M.RowX(1, M.rw), -M.y.res)
    local rb = M.rb
    if rb > 0 then
        bar.edge:SetColorTexture(unpack(res.borderColor or { 0, 0, 0, 1 }))
        bar.edge:Show()
    else
        bar.edge:Hide()
    end
    bar.bg:ClearAllPoints()
    bar.bg:SetPoint("TOPLEFT", rb, -rb)
    bar.bg:SetPoint("BOTTOMRIGHT", -rb, rb)
    bar.bg:SetTexture(NS.Media.Fetch("statusbar", res.bgTexture))
    bar.bg:SetVertexColor(unpack(res.bgColor or { 0, 0, 0, 0.6 }))
    local innerW = math.max(M.px, M.rw - 2 * rb)
    bar.fill:ClearAllPoints()
    bar.fill:SetPoint("TOPLEFT", rb, -rb)
    bar.fill:SetPoint("BOTTOMLEFT", rb, rb)
    bar.fill:SetWidth(math.max(M.px, math.floor(innerW * BAR_FILL / M.px + 0.5) * M.px))
    bar.fill:SetTexture(NS.Media.Fetch("statusbar", res.texture))
    bar.fill:SetTexCoord(0, BAR_FILL, 0, 1)
    bar.fill:SetVertexColor(BAR_BLUE[1], BAR_BLUE[2], BAR_BLUE[3], 1)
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
    for i, slot in ipairs(SLOTS) do
        local f = self.icons[i]
        local state, text, stacks = "ready", "", ""
        if not slot.ready then
            local span = slot.len + 2
            local t = (now + slot.off) % span
            if t < slot.len then
                state, text = "running", NS.TimeString("mmss", slot.len - t)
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
            f.icon:SetDesaturated(cd and self.desat or false)
            f.shade:SetShown(cd or state == "gone")
        end
    end
end
