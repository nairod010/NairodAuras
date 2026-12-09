-- Preview: a group drawn inside the options window as it will look in game.
-- It uses real Bar objects (Bars.lua, D.NewPreviewBar) with sample timers:
-- cooldowns empty and refill then read Ready, buffs and debuffs drain, a
-- sample stack count shows where stacks would, the pandemic effect lights up
-- near the end of an aura and a glow pulses mid-cycle. The whole drawing
-- scales down to fit the panel; the aura being edited is outlined.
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
