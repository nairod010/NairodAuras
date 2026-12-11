-- Resources: the player's power bar and class resource (combo points, holy
-- power, chi, soul shards, arcane charges, essence, runes).
--
-- Power values can be secret (12.x): they are never read or compared here.
-- They go straight into StatusBar sinks, which take secret Quantity values:
--   power bar   : SetMinMaxValues(0, max) + SetValue(current)
--   segment i   : SetMinMaxValues((i - 1) * mod, i * mod) + SetValue(current),
--                 so the game fills each segment C-side (full, partial, empty)
-- Only plain values decide the layout (how many segments): a secret maximum
-- falls back to the last plain one, or the resource's usual maximum.
-- Settings: NS.db.resources (profile). Movers: unlock mode (Unlock.lua).
local ADDON, NS = ...

local R = {}
NS.Resources = R

local WHITE = "Interface\\Buttons\\WHITE8X8"
local PT = Enum and Enum.PowerType or {}
local SMOOTH = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut
local issecret = issecretvalue or function() return false end

local function DB() return NS.db.resources end

----------------------------------------------------------------------------
-- What the player has
----------------------------------------------------------------------------

local function SpecIndex()
    local SI = C_SpecializationInfo
    local s = SI and SI.GetSpecialization and SI.GetSpecialization()
    if s == nil and GetSpecialization then s = GetSpecialization() end
    return s
end

-- the class resource shown as segments, or nil
-- forSpec: a spec index to ask about (default: the one played). Druids
-- asked about another spec: they can have combo points (cat form).
function R.ClassPower(forSpec)
    local _, class = UnitClass("player")
    local spec = forSpec or SpecIndex()
    if class == "ROGUE" then return PT.ComboPoints end
    if class == "DRUID" then
        if forSpec then return PT.ComboPoints end
        -- combo points while in cat form (energy is the shown power then)
        if UnitPowerType("player") == PT.Energy then return PT.ComboPoints end
        return nil
    end
    if class == "PALADIN" then return PT.HolyPower end
    if class == "MONK" and spec == 3 then return PT.Chi end
    if class == "WARLOCK" then return PT.SoulShards end
    if class == "MAGE" and spec == 1 then return PT.ArcaneCharges end
    if class == "EVOKER" then return PT.Essence end
    if class == "DEATHKNIGHT" then return PT.Runes end
    return nil
end

-- Per spec on / off: specOff[tag] = { power = true, class = true } turns a
-- bar off for that spec (nothing stored: on). tag: NS.SpecKey(), default the spec played.
function R.SpecOn(key, tag)
    local off = DB().specOff
    local t = off and off[tag or NS.SpecKey()]
    return not (t and t[key])
end

function R.SetSpecOn(key, tag, on)
    local s = DB()
    s.specOff = s.specOff or {}
    local t = s.specOff[tag] or {}
    t[key] = (not on) or nil
    s.specOff[tag] = next(t) and t or nil
    R.Layout()
end

-- usual maxima, for a login or a fight where the real one is secret
local USUAL_MAX = {}
if PT.ComboPoints then
    USUAL_MAX[PT.ComboPoints] = 5
    USUAL_MAX[PT.HolyPower] = 5
    USUAL_MAX[PT.Chi] = 5
    USUAL_MAX[PT.SoulShards] = 5
    USUAL_MAX[PT.ArcaneCharges] = 4
    USUAL_MAX[PT.Essence] = 5
    USUAL_MAX[PT.Runes] = 6
end
local lastMax = {}

local function Plain(v) return v ~= nil and not issecret(v) end

-- segment count and the raw units per segment (soul shards: 10 per shard)
local function Segments(pt)
    if pt == PT.Runes then return 6, 1 end
    local mx = UnitPowerMax("player", pt)
    if Plain(mx) and mx > 0 then lastMax[pt] = mx end
    local n = lastMax[pt] or USUAL_MAX[pt] or 5
    local mod = 1
    if UnitPowerDisplayMod then
        local ok, m = pcall(UnitPowerDisplayMod, pt)
        if ok and Plain(m) and m > 1 then mod = m end
    end
    return math.max(1, math.min(10, n)), mod
end

-- nicer than the default unit-frame colours for flat bars; anything missing
-- comes from the game's PowerBarColor
local POWER_COLORS = {
    MANA = { 0.18, 0.47, 1.00 }, RAGE = { 0.90, 0.20, 0.20 }, FOCUS = { 1.00, 0.55, 0.25 },
    ENERGY = { 1.00, 0.86, 0.25 }, RUNIC_POWER = { 0.00, 0.82, 1.00 }, LUNAR_POWER = { 0.30, 0.52, 0.90 },
    MAELSTROM = { 0.00, 0.50, 1.00 }, INSANITY = { 0.55, 0.20, 0.90 }, FURY = { 0.79, 0.26, 0.99 },
    PAIN = { 1.00, 0.61, 0.00 },
}
local CLASS_COLORS = {}
if PT.ComboPoints then
    CLASS_COLORS[PT.ComboPoints] = { 1.00, 0.82, 0.20 }
    CLASS_COLORS[PT.HolyPower] = { 0.98, 0.88, 0.45 }
    CLASS_COLORS[PT.Chi] = { 0.45, 0.95, 0.80 }
    CLASS_COLORS[PT.SoulShards] = { 0.64, 0.44, 0.92 }
    CLASS_COLORS[PT.ArcaneCharges] = { 0.35, 0.60, 1.00 }
    CLASS_COLORS[PT.Essence] = { 0.30, 0.85, 0.78 }
end
local RUNE_COLORS = { { 0.90, 0.22, 0.25 }, { 0.30, 0.65, 1.00 }, { 0.40, 0.85, 0.30 } }   -- blood, frost, unholy

local function PowerColor(token, pt)
    local c = POWER_COLORS[token]
    if c then return c[1], c[2], c[3] end
    local p = PowerBarColor and (PowerBarColor[token] or PowerBarColor[pt])
    if p and p.r then return p.r, p.g, p.b end
    return 0.3, 0.6, 1
end

local function ClassColor(pt)
    if pt == PT.Runes then
        local c = RUNE_COLORS[SpecIndex() or 1] or RUNE_COLORS[1]
        return c[1], c[2], c[3]
    end
    local c = CLASS_COLORS[pt]
    if c then return c[1], c[2], c[3] end
    return 1, 0.82, 0.2
end

-- What the class bar of the spec played draws, for a preview that has no real
-- bar to look at: the number of segments and their colour {r, g, b}; nil when
-- the spec has no class resource drawn as segments (no change to the real bars).
-- The count is the real bar's (Segments: a secret maximum is never used, the
-- last plain one or the usual count is), the colour the real bar's too: the
-- class colour (a rune's follows the spec), or the player's own when "colour by
-- type" is off. Nothing here reads a value that can be secret.
function R.ClassSample()
    local _, class = UnitClass("player")
    local pt = R.ClassPower()
    -- a feral druid's combo points show in cat form, and ClassPower asks the form
    if not pt and class == "DRUID" and SpecIndex() == 2 then pt = PT.ComboPoints end
    if not pt then return nil end
    local n = Segments(pt)
    local r, g, b = ClassColor(pt)
    local s = DB()
    local c = s and s.class
    if c and not c.colorByType and type(c.color) == "table" and type(c.color[1]) == "number" then
        r, g, b = c.color[1], c.color[2], c.color[3]
    end
    return n, { r, g, b }
end

----------------------------------------------------------------------------
-- Frames
----------------------------------------------------------------------------

R.frames = {}

local function Bordered(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.border = NS.Outline(f)
    f.border:SetAllPoints()
    f.border:SetTexture(WHITE)
    f.sb = CreateFrame("StatusBar", nil, f)
    f.bg = f.sb:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    return f
end

-- b: the border in UI units (already a whole number of pixels)
local function StyleBordered(f, s, w, h, b)
    f:SetSize(math.max(1, w), math.max(1, h))
    f.border:ClearAllPoints()
    f.border:SetAllPoints()
    f.border:SetThickness(b)
    f.border:SetShown(b > 0)
    f.border:SetVertexColor(unpack(s.borderColor))
    f.sb:ClearAllPoints()
    f.sb:SetPoint("TOPLEFT", b, -b)
    f.sb:SetPoint("BOTTOMRIGHT", -b, b)
    f.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", s.texture))
    f.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    f.bg:SetVertexColor(unpack(s.bgColor))
end

local function SetFont(fs, s, size)
    local path = NS.Media.Fetch("font", s.font)
    local outline = s.outline ~= "" and s.outline or nil
    if not fs:SetFont(path, size, outline) then fs:SetFont(STANDARD_TEXT_FONT, size, outline) end
end

local function Anchor(key)
    local F = R.frames[key]
    if F then return F end
    local a = CreateFrame("Frame", key == "power" and "MyAuraBars_PowerBar" or "MyAuraBars_ClassResource", UIParent)
    a:SetFrameStrata("MEDIUM")
    a:SetClampedToScreen(true)
    a:SetSize(200, 12)
    F = { key = key, anchor = a }
    R.frames[key] = F
    return F
end

-- the power bar
local function BuildPower()
    local F = Anchor("power")
    if F.bar then return F end
    F.bar = Bordered(F.anchor)
    F.bar:SetAllPoints()
    F.text = F.bar.sb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    F.text:SetPoint("CENTER")
    return F
end

-- the class resource: one bordered segment per point
local function BuildClass()
    local F = Anchor("class")
    F.segs = F.segs or {}
    if not F.text then
        -- above the segments (their frames sit on the anchor)
        F.textHolder = CreateFrame("Frame", nil, F.anchor)
        F.textHolder:SetAllPoints()
        F.textHolder:SetFrameLevel(F.anchor:GetFrameLevel() + 10)
        F.text = F.textHolder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    end
    return F
end

local function Seg(F, i)
    local seg = F.segs[i]
    if not seg then
        seg = Bordered(F.anchor)
        F.segs[i] = seg
    end
    return seg
end

----------------------------------------------------------------------------
-- Updates (values only ever reach sinks)
----------------------------------------------------------------------------

local function TextOf(pt, token, mode)
    if mode == "auto" then mode = token == "MANA" and "percent" or "value" end
    return mode
end

function R.UpdatePower()
    local F = R.frames.power
    if not (F and F.bar and F.anchor:IsShown()) then return end
    local s = DB()
    local pt, token = UnitPowerType("player")
    local cur, mx = UnitPower("player", pt), UnitPowerMax("player", pt)
    local sb = F.bar.sb
    sb:SetMinMaxValues(0, mx)
    if s.smooth and SMOOTH then sb:SetValue(cur, SMOOTH) else sb:SetValue(cur) end
    if s.power.colorByType then
        sb:SetStatusBarColor(PowerColor(token, pt))
    else
        sb:SetStatusBarColor(unpack(s.power.color))
    end
    local mode = TextOf(pt, token, s.power.text)
    if mode == "none" then
        F.text:SetText("")
        return
    end
    local pct
    if mode ~= "value" and UnitPowerPercent and CurveConstants and CurveConstants.ScaleTo100 then
        pct = UnitPowerPercent("player", pt, false, CurveConstants.ScaleTo100)
    end
    if mode == "percent" and pct ~= nil then
        F.text:SetFormattedText("%.0f%%", pct)
    elseif mode == "both" and pct ~= nil then
        F.text:SetFormattedText("%s  |cffb0b4bc%.0f%%|r", AbbreviateNumbers(cur), pct)
    else
        F.text:SetText(AbbreviateNumbers(cur))
    end
end

local runeTicker
local function UpdateRunes(F)
    local s, now = DB(), GetTime()
    local r, g, b = ClassColor(PT.Runes)
    if not s.class.colorByType then r, g, b = unpack(s.class.color) end
    -- ready runes first, then the soonest back (as the game's own rune bar)
    local order, recharging = {}, false
    for i = 1, 6 do
        local start, dur, ready = GetRuneCooldown(i)
        local e = { start = start, dur = dur, ready = ready }
        if Plain(start) and Plain(dur) and Plain(ready) then
            e.left = ready and 0 or (start + dur - now)
        else
            e.left = 0
        end
        order[i] = e
    end
    pcall(table.sort, order, function(a, c) return a.left < c.left end)
    for i = 1, 6 do
        local seg, e = F.segs[i], order[i]
        if seg then
            local sb = seg.sb
            if e.ready or e.left <= 0 or not Plain(e.start) then
                sb:SetMinMaxValues(0, 1)
                sb:SetValue(1)
                sb:SetStatusBarColor(r, g, b, 1)
            else
                recharging = true
                sb:SetMinMaxValues(e.start, e.start + e.dur)
                sb:SetValue(now)
                sb:SetStatusBarColor(r * 0.55, g * 0.55, b * 0.55, 1)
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

function R.UpdateClass()
    local F = R.frames.class
    if not (F and F.anchor:IsShown() and F.pt) then return end
    local pt = F.pt
    if pt == PT.Runes then
        local busy = UpdateRunes(F)
        if busy and not runeTicker then
            runeTicker = C_Timer.NewTicker(0.05, function()
                if not (F.anchor:IsShown() and UpdateRunes(F)) then
                    runeTicker:Cancel()
                    runeTicker = nil
                end
            end)
        end
        return
    end
    local s = DB()
    local raw = F.mod > 1 and UnitPower("player", pt, true) or UnitPower("player", pt)
    local r, g, b = ClassColor(pt)
    if not s.class.colorByType then r, g, b = unpack(s.class.color) end
    for i = 1, F.n do
        local sb = F.segs[i].sb
        sb:SetMinMaxValues((i - 1) * F.mod, i * F.mod)
        sb:SetValue(raw)
        sb:SetStatusBarColor(r, g, b, 1)
    end
    -- the count: a secret number is fine to hand to the text as it is
    if F.text:IsShown() then F.text:SetText(UnitPower("player", pt)) end
end

----------------------------------------------------------------------------
-- Layout and visibility
----------------------------------------------------------------------------

R.forceShow = false   -- options window / unlock mode: show even when the rules say hide

local function Wanted()
    local s = DB()
    if R.forceShow then return true end
    if UnitHasVehicleUI and UnitHasVehicleUI("player") then return false end
    if s.visibility == "combat" then return InCombatLockdown() == true end
    if s.visibility == "combatOrTarget" then
        return InCombatLockdown() == true or (UnitExists("target") and UnitCanAttack("player", "target")) == true
    end
    return true
end

function R.ApplyPositions()
    local s = DB()
    for key, F in pairs(R.frames) do
        local pos = s[key] and s[key].pos
        if pos then NS.Unlock.ApplyPos(F.anchor, pos) end
    end
    -- the cast bar's default place follows these (Castbars.lua)
    if NS.Castbars and NS.Castbars.ApplyPositions then NS.Castbars.ApplyPositions() end
end

-- The resource bars shown now, as unlock keys: the top one and the bottom
-- one (the class resource sits above the power bar), nil when not shown.
function R.Stack()
    local s = DB()
    local class = s.class.enabled and R.ClassPower() ~= nil and R.SpecOn("class")
    local power = s.power.enabled and R.SpecOn("power")
    local top = (class and "group:res:class") or (power and "group:res:power") or nil
    local bottom = (power and "group:res:power") or (class and "group:res:class") or nil
    return top, bottom
end

function R.Layout()
    if not NS.db then return end
    local s = DB()
    local show = Wanted()

    local P = BuildPower()
    local pOn = s.power.enabled and R.SpecOn("power") and show
    do  -- whole pixels, a border exactly borderSize pixels wide
        local px, W, H = NS.SegmentRow(P.anchor, s.power.width, s.power.height, 1, 1, s.border and s.borderSize or 0)
        P.anchor:SetSize(W, H)
        StyleBordered(P.bar, s, W, H, s.border and math.floor(s.borderSize + 0.5) * px or 0)
    end
    SetFont(P.text, s, s.fontSize)
    P.text:ClearAllPoints()
    local tp = s.power.textPos or "CENTER"
    P.text:SetPoint(tp, P.bar.sb, tp, tp == "LEFT" and 4 or (tp == "RIGHT" and -4 or 0), 0)
    P.anchor:SetShown(pOn)

    local F = BuildClass()
    local pt = R.ClassPower()
    F.pt = pt
    local cOn = s.class.enabled and R.SpecOn("class") and show and pt ~= nil
    if pt then
        local n, mod = Segments(pt)
        F.n, F.mod = n, mod
        local bp = s.border and s.borderSize or 0
        local px, W, H, segs, segH, top, shared = NS.SegmentRow(F.anchor, s.class.width, s.class.height, n, s.class.gap, bp)
        F.anchor:SetSize(W, H)
        -- gap 0: one border around the row, its colour making the dividers
        if not F.rowBorder then
            F.rowBorder = NS.Outline(F.anchor)
            F.rowBorder:SetAllPoints()
            F.rowBorder:SetTexture(WHITE)
        end
        local bpx = math.floor(bp + 0.5) * px
        F.rowBorder:SetThickness(bpx)
        F.rowBorder:SetShown(shared and bp > 0)
        F.rowBorder:SetVertexColor(unpack(s.borderColor))
        local own = shared and 0 or math.floor(bp + 0.5) * px
        for i = 1, n do
            local seg = Seg(F, i)
            StyleBordered(seg, s, segs[i].w, segH, own)
            if shared and bpx > 0 then
                -- the outline reaches out over the row's border: b-wide dividers
                seg.border:ClearAllPoints()
                seg.border:SetPoint("TOPLEFT", -bpx, bpx)
                seg.border:SetPoint("BOTTOMRIGHT", bpx, -bpx)
                seg.border:SetThickness(bpx)
                seg.border:Show()
            end
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", segs[i].x, -top)
            seg:Show()
        end
        for i = n + 1, #F.segs do F.segs[i]:Hide() end
    else
        F.anchor:SetSize(s.class.width, s.class.height)
    end
    SetFont(F.text, s, s.class.fontSize or s.fontSize)
    F.text:ClearAllPoints()
    local cp = s.class.textPos or "CENTER"
    if cp == "ABOVE" then
        F.text:SetPoint("BOTTOM", F.anchor, "TOP", 0, 3)
    elseif cp == "OUTRIGHT" then
        F.text:SetPoint("LEFT", F.anchor, "RIGHT", 4, 0)
    elseif cp == "OUTLEFT" then
        F.text:SetPoint("RIGHT", F.anchor, "LEFT", -4, 0)
    else
        F.text:SetPoint(cp, F.anchor, cp, cp == "LEFT" and 4 or (cp == "RIGHT" and -4 or 0), 0)
    end
    F.text:SetShown(s.class.showText == true)
    F.anchor:SetShown(cOn)

    R.ApplyPositions()
    R.UpdatePower()
    R.UpdateClass()
    if NS.Unlock.active then NS.Unlock.Refresh() end
end

-- what a resource covers, for unlock mode
function R.Extent(key)
    local s = DB()[key]
    return s.width, s.height, "CENTER"
end

----------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------

local ev = CreateFrame("Frame")
local layoutQueued = false
local function QueueLayout()
    if layoutQueued then return end
    layoutQueued = true
    C_Timer.After(0, function()
        layoutQueued = false
        R.Layout()
    end)
end
R.QueueLayout = QueueLayout

ev:SetScript("OnEvent", function(_, event, unit, powerToken)
    if event == "UNIT_POWER_FREQUENT" or event == "UNIT_POWER_UPDATE" then
        R.UpdatePower()
        R.UpdateClass()
    elseif event == "UNIT_MAXPOWER" then
        -- a new maximum may change the segment count
        QueueLayout()
    elseif event == "RUNE_POWER_UPDATE" then
        R.UpdateClass()
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        -- a screen pixel is a different size now: re-snap everything
        QueueLayout()
        if NS.Display.built then C_Timer.After(0, NS.Display.StyleAll) end
    else
        QueueLayout()
    end
end)

-- Every frame while a bar is shown: the game predicts regenerating power
-- (energy, mana, focus, essence) between its server updates, and
-- UNIT_POWER_FREQUENT only arrives in steps, so reading it each frame (as
-- Blizzard's own player frame does) gives a smooth fill. A few SetValue calls
-- per frame, and the values may stay secret: nothing is compared here.
local poll = CreateFrame("Frame")
poll:SetScript("OnUpdate", function()
    if not NS.db then return end
    local P, F = R.frames.power, R.frames.class
    if P and P.anchor and P.anchor:IsShown() then R.UpdatePower() end
    if F and F.anchor and F.anchor:IsShown() and F.pt and F.pt ~= PT.Runes then R.UpdateClass() end
end)

function R.Init()
    ev:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
    ev:RegisterUnitEvent("UNIT_MAXPOWER", "player")
    ev:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
    ev:RegisterEvent("RUNE_POWER_UPDATE")
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    -- only our own spec change matters: other players' don't wake us
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid("PLAYER_SPECIALIZATION_CHANGED") then
        ev:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
    end
    ev:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    ev:RegisterEvent("UI_SCALE_CHANGED")
    ev:RegisterEvent("DISPLAY_SIZE_CHANGED")
    pcall(ev.RegisterUnitEvent, ev, "UNIT_ENTERED_VEHICLE", "player")
    pcall(ev.RegisterUnitEvent, ev, "UNIT_EXITED_VEHICLE", "player")
    for _, key in ipairs({ "power", "class" }) do
        NS.Unlock.Register("res:" .. key, {
            name = key == "power" and "Power bar" or "Class resource",
            anchor = function() return Anchor(key).anchor end,
            pos = function() return DB()[key].pos end,
            setPos = function(p) DB()[key].pos = p end,
            defaultPos = function() return NS.CopyTable(NS.DEFAULTS.resources[key].pos) end,
            extent = function() return R.Extent(key) end,
            shown = function()
                return DB()[key].enabled and R.SpecOn(key) and (key == "power" or R.ClassPower() ~= nil)
            end,
            apply = R.ApplyPositions,
            -- width matching (Unlock.lua): { width = bool, adjust = px }
            match = function() return DB()[key].match end,
            setMatch = function(m) DB()[key].match = m end,
            setWidth = function(w)
                if DB()[key].width == w then return false end
                DB()[key].width = w
                R.Layout()
                return true
            end,
            options = function() NS.Options.Open("power") end,
        })
    end
    QueueLayout()
end
