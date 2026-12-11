-- Cast bars: the player's cast bar and a global cooldown (GCD) bar.
--
-- Cast bar: casts fill up, channels drain, empowered casts fill through their
-- stages. Plain times (UnitCastingInfo / UnitChannelInfo, readable for the
-- player's own casts) drive the bar from Lua so marks, colours and texts can
-- follow them; when the game hands secret times instead, the bar runs from a
-- duration object (UnitCastingDuration / UnitChannelDuration /
-- UnitEmpoweredChannelDuration + StatusBar:SetTimerDuration), with the time
-- text from the object, and the extras that need numbers stand down.
-- GCD bar: the global cooldown (spell 61304) through its duration object.
-- Settings: NS.db.castbars (profile). Movers: unlock mode (Unlock.lua).
local ADDON, NS = ...

local CB = {}
NS.Castbars = CB

local WHITE = "Interface\\Buttons\\WHITE8X8"
local SPARK = "Interface\\CastingBar\\UI-CastingBar-Spark"
local GCD_SPELL = 61304
local issecret = issecretvalue or function() return false end
local function Plain(v) return v ~= nil and not issecret(v) end
local function Num(v) return Plain(v) and type(v) == "number" end

local function DB() return NS.db.castbars end

-- Channel tick marks. Each known channel says how its hits are spread:
--   n = N        N hits, the last one at the end: marks at k / N
--   shots = M    M shots, the first at the start and the last at the end:
--                marks at k / (M - 1)
--   every = s    a hit every s seconds (haste lengthens the channel):
--                marks at k * s / length
--   talent = { spellID, N }   use N hits while you know that talent
--   extra  = { [spellID] = shots }   more shots while you know it
-- Spell IDs and hit counts: retail 12.x game data. Your own counts in the
-- settings (castbars.cast.tickCounts, plain N hits) win over these.
CB.TICKS = {
    -- Evoker
    [356995] = { n = 3, talent = { 1219723, 4 } },          -- Disintegrate (Azure Celerity)
    -- Priest
    [15407]  = { n = 6 },                                   -- Mind Flay
    [48045]  = { n = 6 },                                   -- Mind Sear
    [64843]  = { n = 4 },                                   -- Divine Hymn
    [47757]  = { n = 2, talent = { 193134, 3 } },           -- Penance, heal (Castigation)
    [47758]  = { n = 2, talent = { 193134, 3 } },           -- Penance, damage
    [373129] = { n = 2, talent = { 193134, 3 } },           -- Dark Reprimand, damage
    [400171] = { n = 2, talent = { 193134, 3 } },           -- Dark Reprimand, heal
    -- Mage
    [5143]   = { shots = 5, extra = { [236628] = 2, [1296581] = 1 } },  -- Arcane Missiles
    [12051]  = { n = 6 },                                   -- Evocation
    [205021] = { n = 5 },                                   -- Ray of Frost
    -- Druid
    [740]    = { n = 4 },                                   -- Tranquility
    -- Hunter
    [257044] = { shots = 7, extra = { [459794] = 3 } },     -- Rapid Fire (Quick Draw)
    -- Demon Hunter
    [198013] = { every = 0.2 },                             -- Eye Beam
    [473728] = { every = 0.2 },                             -- Void Ray
    [212084] = { n = 10 },                                  -- Fel Devastation
    -- Warlock
    [198590] = { n = 5 },                                   -- Drain Soul
    [755]    = { n = 5 },                                   -- Health Funnel
    [234153] = { n = 5 },                                   -- Drain Life
    -- Death Knight
    [206931] = { n = 3 },                                   -- Blooddrinker
    -- Monk
    [113656] = { n = 4 },                                   -- Fists of Fury
    [115175] = { n = 12 },                                  -- Soothing Mist
    [443028] = { n = 4 },                                   -- Celestial Conduit
    -- Racial
    [291944] = { n = 6 },                                   -- Regeneratin' (Zandalari)
}

-- IsPlayerSpell now lives in Blizzard_DeprecatedSpellBook (loaded only with the
-- loadDeprecationFallbacks CVar); C_SpellBook.IsSpellKnown is the same check.
local function Knows(id)
    local SB = C_SpellBook
    local f = SB and SB.IsSpellKnown or IsPlayerSpell
    if not f then return false end
    local ok, v
    if SB and SB.IsSpellKnown then
        ok, v = pcall(f, id, Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0)
    else
        ok, v = pcall(f, id)
    end
    return ok and v == true
end

-- the marks of a channel, as fractions of the time gone (0..1, ascending;
-- the last one is the last hit before the end), or nil
function CB.TickMarks(spellID, length)
    if not Num(spellID) then return nil end
    local own = DB().cast.tickCounts
    local d = own and own[spellID]
    if type(d) == "number" then d = { n = d } end
    d = d or CB.TICKS[spellID]
    if type(d) ~= "table" then return nil end
    local out = {}
    if d.every then
        if not (Num(length) and length > 0) then return nil end
        local k = 1
        while k * d.every < length - 0.01 and k < 60 do
            out[#out + 1] = k * d.every / length
            k = k + 1
        end
    else
        local segs
        if d.shots then
            local m = d.shots
            for id, more in pairs(d.extra or {}) do if Knows(id) then m = m + more end end
            segs = m - 1
        else
            segs = d.n
            if d.talent and Knows(d.talent[1]) then segs = d.talent[2] end
        end
        if type(segs) ~= "number" or segs < 2 then return nil end
        segs = math.min(60, segs)
        for k = 1, segs - 1 do out[#out + 1] = k / segs end
    end
    return #out > 0 and out or nil
end

-- "spellID=ticks, ..." <-> table
function CB.TicksToText(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. t[k] end
    return table.concat(out, ", ")
end
function CB.TextToTicks(text)
    local t = {}
    for id, n in tostring(text or ""):gmatch("(%d+)%s*=%s*(%d+)") do t[tonumber(id)] = tonumber(n) end
    return t
end

----------------------------------------------------------------------------
-- Shared look
----------------------------------------------------------------------------

local function ClassRGB()
    local _, class = UnitClass("player")
    local c = class and (C_ClassColor and C_ClassColor.GetClassColor(class) or RAID_CLASS_COLORS[class])
    if c then return c.r, c.g, c.b end
    return 1, 1, 1
end

-- the fill colour, with an optional gradient toward s.gradientColor
local function Paint(sb, s, r, g, b, a)
    a = (a or 1) * (s.fillAlpha or 1)
    local tex = sb:GetStatusBarTexture()
    if s.gradient and tex and tex.SetGradient and CreateColor then
        sb:SetStatusBarColor(1, 1, 1, 1)
        local c = s.gradientColor
        tex:SetGradient(s.gradientDir or "HORIZONTAL", CreateColor(r, g, b, a),
            CreateColor(c[1], c[2], c[3], (c[4] or 1) * (s.fillAlpha or 1)))
    else
        sb:SetStatusBarColor(r, g, b, a)
    end
end

local function BaseRGB(s)
    if s.classColor then
        local r, g, b = ClassRGB()
        return r, g, b, s.color[4] or 1
    end
    return s.color[1], s.color[2], s.color[3], s.color[4] or 1
end

local function SetFont(fs, s, size)
    local path = NS.Media.Fetch("font", s.font)
    local outline = s.outline ~= "" and s.outline or nil
    if not fs:SetFont(path, size, outline) then fs:SetFont(STANDARD_TEXT_FONT, size, outline) end
end

local function Snap(v, px) return math.max(px, math.floor(v / px + 0.5) * px) end

CB.preview = false

----------------------------------------------------------------------------
-- Player cast bar: frames
----------------------------------------------------------------------------

local C = {}        -- the cast bar's frames and state
CB.cast = C

local function BuildCast()
    if C.anchor then return end
    local a = CreateFrame("Frame", "MyAuraBars_CastBar", UIParent)
    a:SetFrameStrata("MEDIUM")
    a:SetClampedToScreen(true)
    a:SetSize(240, 20)
    a:Hide()
    C.anchor = a
    C.border = NS.Outline(a)
    C.border:SetTexture(WHITE)
    C.icon = a:CreateTexture(nil, "ARTWORK")
    C.iconBorder = NS.Outline(a)
    C.div = a:CreateTexture(nil, "BORDER")
    C.div:SetColorTexture(1, 1, 1, 1)
    C.iconBorder:SetTexture(WHITE)
    C.sb = CreateFrame("StatusBar", nil, a)
    C.bg = C.sb:CreateTexture(nil, "BACKGROUND")
    C.bg:SetAllPoints()
    C.latency = C.sb:CreateTexture(nil, "ARTWORK", nil, 2)
    C.latency:SetTexture(WHITE)
    C.spark = C.sb:CreateTexture(nil, "OVERLAY")
    C.spark:SetTexture(SPARK)
    C.spark:SetBlendMode("ADD")
    C.marks = CreateFrame("Frame", nil, C.sb)
    C.marks:SetAllPoints()
    C.ticks, C.stages = {}, {}
    C.gcdLine = C.marks:CreateTexture(nil, "OVERLAY")
    C.gcdLine:SetTexture(WHITE)
    C.text = CreateFrame("Frame", nil, a)
    C.text:SetAllPoints(C.sb)
    C.name = C.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    C.name:SetWordWrap(false)
    C.time = C.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    C.lat = C.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    C.fade = a:CreateAnimationGroup()
    local al = C.fade:CreateAnimation("Alpha")
    al:SetFromAlpha(1)
    al:SetToAlpha(0)
    al:SetDuration(0.25)
    C.fade:SetScript("OnFinished", function()
        a:SetAlpha(1)
        if not C.active then CB.ShowIdle() end
    end)
end

local function Mark(list, i, layer)
    local t = list[i]
    if not t then
        t = C.marks:CreateTexture(nil, "OVERLAY", nil, layer or 1)
        t:SetTexture(WHITE)
        list[i] = t
    end
    return t
end

local function HideMarks(list) for _, t in ipairs(list) do t:Hide() end end

-- a 1-pixel vertical line at fraction f of the fill
local function PlaceMark(t, f, color)
    local px = C.px or 1
    t:ClearAllPoints()
    t:SetPoint("TOP", C.sb, "TOPLEFT", (C.barW or 0) * f, 0)
    t:SetPoint("BOTTOM", C.sb, "BOTTOMLEFT", (C.barW or 0) * f, 0)
    t:SetWidth(px)
    t:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
    t:Show()
end

local function PlaceText(fs, side, x, y)
    fs:ClearAllPoints()
    if side == "LEFT" then
        fs:SetPoint("LEFT", C.sb, "LEFT", 4 + x, y)
        fs:SetJustifyH("LEFT")
    elseif side == "RIGHT" then
        fs:SetPoint("RIGHT", C.sb, "RIGHT", -4 + x, y)
        fs:SetJustifyH("RIGHT")
    else
        fs:SetPoint("CENTER", C.sb, "CENTER", x, y)
        fs:SetJustifyH("CENTER")
    end
end

function CB.LayoutCast()
    BuildCast()
    local s = DB().cast
    local a = C.anchor
    local px = NS.PixelSize(a)
    C.px = px
    local b = s.border and math.floor((s.borderSize or 1) + 0.5) * px or 0
    local W, H = Snap(s.width, px), Snap(s.height, px)
    if H < 2 * b + px then H = 2 * b + px end
    a:SetSize(W, H)
    local inner = H - 2 * b
    -- the icon: inside the bar's border (size 0) or its own square beside it
    local iconIn = s.showIcon and (s.iconSize or 0) <= 0
    local iconOut = s.showIcon and (s.iconSize or 0) > 0
    local iw = iconIn and inner or 0
    local div = (iconIn and s.iconDivider) and b or 0
    C.border:ClearAllPoints()
    C.border:SetAllPoints(a)
    C.border:SetThickness(b)
    C.border:SetShown(b > 0)
    C.border:SetVertexColor(unpack(s.borderColor))
    C.div:Hide()
    C.icon:ClearAllPoints()
    C.iconBorder:Hide()
    C.sb:ClearAllPoints()
    local right = s.iconRight == true
    if iconIn then
        if right then
            C.icon:SetPoint("TOPRIGHT", a, "TOPRIGHT", -b + (s.iconX or 0), -b + (s.iconY or 0))
            C.sb:SetPoint("TOPLEFT", a, "TOPLEFT", b, -b)
            C.sb:SetPoint("BOTTOMRIGHT", a, "BOTTOMRIGHT", -(b + iw + div), b)
        else
            C.icon:SetPoint("TOPLEFT", a, "TOPLEFT", b + (s.iconX or 0), -b + (s.iconY or 0))
            C.sb:SetPoint("TOPLEFT", a, "TOPLEFT", b + iw + div, -b)
            C.sb:SetPoint("BOTTOMRIGHT", a, "BOTTOMRIGHT", -b, b)
        end
        C.icon:SetSize(iw, inner)
        if div > 0 then
            C.div:ClearAllPoints()
            C.div:SetVertexColor(unpack(s.borderColor))
            C.div:SetPoint("TOPLEFT", C.sb, right and "TOPRIGHT" or "TOPLEFT", right and 0 or -div, 0)
            C.div:SetPoint("BOTTOMRIGHT", C.sb, right and "BOTTOMRIGHT" or "BOTTOMLEFT", right and div or 0, 0)
            C.div:Show()
        end
    else
        C.sb:SetPoint("TOPLEFT", a, "TOPLEFT", b, -b)
        C.sb:SetPoint("BOTTOMRIGHT", a, "BOTTOMRIGHT", -b, b)
        if iconOut then
            local size = Snap(s.iconSize, px)
            C.icon:SetSize(size - 2 * b, size - 2 * b)
            if right then
                C.icon:SetPoint("LEFT", a, "RIGHT", b + px + (s.iconX or 0), s.iconY or 0)
            else
                C.icon:SetPoint("RIGHT", a, "LEFT", -(b + px) + (s.iconX or 0), s.iconY or 0)
            end
            C.iconBorder:ClearAllPoints()
            C.iconBorder:SetPoint("TOPLEFT", C.icon, "TOPLEFT", -b, b)
            C.iconBorder:SetPoint("BOTTOMRIGHT", C.icon, "BOTTOMRIGHT", b, -b)
            C.iconBorder:SetThickness(b)
            C.iconBorder:SetVertexColor(unpack(s.borderColor))
            C.iconBorder:SetShown(b > 0)
        end
    end
    C.icon:SetShown(s.showIcon == true)
    C.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    C.barW = W - 2 * b - iw - div
    C.barH = inner

    C.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", s.texture))
    C.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    C.bg:SetVertexColor(unpack(s.bgColor))
    C.spark:ClearAllPoints()
    C.spark:SetSize(math.max(8, inner * 0.6), inner * 2.2)
    C.spark:SetPoint("CENTER", C.sb:GetStatusBarTexture(), "RIGHT", 0, 0)
    C.latency:SetVertexColor(unpack(s.latencyColor))

    SetFont(C.name, s, s.nameSize)
    SetFont(C.time, s, s.timerSize)
    SetFont(C.lat, s, math.max(7, math.floor(s.timerSize * 0.75 + 0.5)))
    C.name:SetTextColor(unpack(s.nameColor))
    C.time:SetTextColor(unpack(s.timerColor))
    C.lat:SetTextColor(unpack(s.latencyColor))
    PlaceText(C.name, s.nameSide, s.nameX or 0, s.nameY or 0)
    PlaceText(C.time, s.timerSide, s.timerX or 0, s.timerY or 0)
    C.lat:ClearAllPoints()
    C.lat:SetPoint("BOTTOMRIGHT", C.sb, "BOTTOMRIGHT", -2, 1)
    C.name:SetShown(s.showName)
    C.time:SetShown(s.showTimer)
    -- the name stops short of the time
    local room = C.barW - 8 - ((s.showTimer and s.nameSide ~= "CENTER") and 40 or 0)
    C.nameRoom = math.max(10, room)
    C.name:SetWidth(s.fitName and 0 or C.nameRoom)

    if C.active then CB.Repaint() else CB.ShowIdle() end
end

----------------------------------------------------------------------------
-- Player cast bar: casting
----------------------------------------------------------------------------

local function Hold()
    if not GetUnitEmpowerHoldAtMaxTime then return 0 end
    local ok, v = pcall(GetUnitEmpowerHoldAtMaxTime, "player")
    return (ok and Num(v)) and v / 1000 or 0
end

-- the fill colour for the cast in progress
local function CastRGB()
    local s = DB().cast
    if C.outOfRange then return 0.45, 0.45, 0.45, 1 end
    if C.notInt and s.lockedColorOn then return unpack(s.lockedColor) end
    if C.empower and s.empowerColors and C.stage then
        local n = math.max(1, C.numStages or 1)
        local k = math.min(1, (C.stage or 0) / n)
        return 1 - k, 0.25 + 0.75 * k, 0.2, 1
    end
    if C.kind == "channel" and s.channelColorOn then return unpack(s.channelColor) end
    return BaseRGB(s)
end

function CB.Repaint()
    local s = DB().cast
    Paint(C.sb, s, CastRGB())
    C.spark:SetShown(s.spark and C.active == true)
end

-- the shown name: the spell (and its rank), shrunk to fit if asked
local function SetName(text, spellID)
    local s = DB().cast
    if text == nil then text = "" end
    if s.showRank and Plain(text) and Num(spellID) and C_Spell and C_Spell.GetSpellSubtext then
        local ok, sub = pcall(C_Spell.GetSpellSubtext, spellID)
        if ok and Plain(sub) and sub ~= "" then text = text .. " |cffb0b4bc(" .. sub .. ")|r" end
    end
    C.name:SetText(text)
    if s.fitName and Plain(text) then
        local size = s.nameSize
        SetFont(C.name, s, size)
        while size > 6 and C.name:GetStringWidth() > C.nameRoom do
            size = size - 1
            SetFont(C.name, s, size)
        end
    end
end

local function Marks()
    local s = DB().cast
    HideMarks(C.ticks)
    HideMarks(C.stages)
    C.gcdLine:Hide()
    if not C.plain then return end
    -- channel ticks: a tick at each k / n of the channel; the bar drains, so
    -- the last full tick lands at 1 / n from the left
    if C.kind == "channel" and s.ticks then
        -- the bar drains: time gone f sits at 1 - f from the left
        local marks = CB.TickMarks(C.spellID, C.total)
        if marks then
            for k, f in ipairs(marks) do
                local last = k == #marks and s.lastTick
                PlaceMark(Mark(C.ticks, k), 1 - f, last and s.lastTickColor or s.tickColor)
            end
        end
    end
    -- empower stages: a mark at the end of each stage
    if C.empower and C.stageEnds then
        for i, t in ipairs(C.stageEnds) do
            if t < C.total then PlaceMark(Mark(C.stages, i, 2), t / C.total, { 1, 1, 1, 0.9 }) end
        end
    end
    -- where the global cooldown ends inside a cast
    if s.gcdLine and C.kind == "cast" and C.gcd and C.gcd > 0 and C.gcd < C.total then
        PlaceMark(C.gcdLine, C.gcd / C.total, s.gcdLineColor)
    end
end

local function Latency()
    local s = DB().cast
    C.latency:Hide()
    C.lat:SetText("")
    if not (s.latency and C.plain and C.lag and C.total > 0) then return end
    local w = math.min(1, C.lag / C.total) * C.barW
    if w < (C.px or 1) then return end
    C.latency:ClearAllPoints()
    -- the part of the bar the server already counts: its end (casts), its start (channels)
    if C.kind == "channel" then
        C.latency:SetPoint("TOPLEFT", C.sb, "TOPLEFT", 0, 0)
        C.latency:SetPoint("BOTTOMLEFT", C.sb, "BOTTOMLEFT", 0, 0)
    else
        C.latency:SetPoint("TOPRIGHT", C.sb, "TOPRIGHT", 0, 0)
        C.latency:SetPoint("BOTTOMRIGHT", C.sb, "BOTTOMRIGHT", 0, 0)
    end
    C.latency:SetWidth(w)
    C.latency:SetAlpha(0.6)
    C.latency:Show()
    if s.latencyText then C.lat:SetFormattedText("%dms", C.lag * 1000) end
end

local function TimeText(left)
    local s = DB().cast
    if not s.showTimer then return end
    if s.totalTime and C.total then
        C.time:SetFormattedText("%.1f / %.1f", math.max(0, left), C.total)
    else
        C.time:SetFormattedText("%.1f", math.max(0, left))
    end
end

local rangeElapsed = 0
local function OnUpdate(_, dt)
    if not C.active then return end
    local s = DB().cast
    if C.plain then
        local now = GetTime()
        local done = now - C.start
        if C.kind == "channel" then
            C.sb:SetValue(math.max(0, C.total - done))
        else
            C.sb:SetValue(math.min(C.total, done))
        end
        if C.empower and C.stageEnds then
            local st = 0
            for _, t in ipairs(C.stageEnds) do if done >= t then st = st + 1 end end
            if st ~= C.stage then C.stage = st; CB.Repaint() end
        end
        local left = C.total - done
        TimeText(C.craftEnd and (C.craftEnd - now) or left)
        if left <= -0.25 and C.kind ~= "empower" then CB.Stop(true) return end
    elseif s.showTimer and C.obj then
        local ok, left = pcall(C.obj.GetRemainingDuration, C.obj)
        if ok and (issecret(left) or left ~= nil) then pcall(C.time.SetFormattedText, C.time, "%.1f", left) end
    end
    if s.rangeGray and C.spellID then
        rangeElapsed = rangeElapsed + dt
        if rangeElapsed > 0.2 then
            rangeElapsed = 0
            local out = false
            local ok, r = pcall(C_Spell.IsSpellInRange, C.spellID, "target")
            if ok and Plain(r) then out = r == false end
            if out ~= C.outOfRange then C.outOfRange = out; CB.Repaint() end
        end
    end
end

local function Driver()
    if not C.driver then
        C.driver = CreateFrame("Frame")
    end
    return C.driver
end

local function CraftsLeft()
    if not (C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts) then return 0 end
    local ok, n = pcall(C_TradeSkillUI.GetRemainingRecasts)
    return (ok and Num(n)) and n or 0
end

-- kind: "cast" | "channel" | "empower"
function CB.Start(kind)
    local s = DB().cast
    if not s.enabled then return end
    BuildCast()
    local name, text, tex, startMs, endMs, isTrade, notInt, spellID, isEmpowered, numStages, _
    if kind == "cast" then
        name, text, tex, startMs, endMs, isTrade, _, notInt, spellID = UnitCastingInfo("player")
    else
        name, text, tex, startMs, endMs, isTrade, notInt, spellID, isEmpowered, numStages = UnitChannelInfo("player")
        -- an empowered spell is a channel to the game: it fills through stages here
        if isEmpowered == true then kind = "empower" end
    end
    if name == nil then return end
    C.fade:Stop()
    C.anchor:SetAlpha(1)
    C.kind, C.empower = kind, kind == "empower"
    C.spellID = Num(spellID) and spellID or nil
    C.notInt = Plain(notInt) and notInt == true
    C.outOfRange, C.stage, C.stageEnds = false, 0, nil
    C.plain = Num(startMs) and Num(endMs) and endMs > startMs
    C.icon:SetTexture(tex)
    SetName(text or name, spellID)
    C.time:SetText("")
    if C.plain then
        C.start = startMs / 1000
        C.total = (endMs - startMs) / 1000
        if C.empower then
            -- stages end at their summed lengths; the hold at full power comes last
            local sum, ends = 0, {}
            for i = 1, (Num(numStages) and numStages or 0) do
                local ok, d = pcall(GetUnitEmpowerStageDuration, "player", i - 1)
                if ok and Num(d) then sum = sum + d / 1000; ends[#ends + 1] = sum end
            end
            C.numStages = #ends
            C.stageEnds = #ends > 0 and ends or nil
            C.total = math.max(C.total, sum) + Hold()
        end
        -- repeat crafts: the whole batch
        C.craftEnd = nil
        if isTrade and (s.craftTotal or s.craftMerge) then
            local more = CraftsLeft()
            if more > 0 or C.batchEnd then
                if not C.batchEnd or GetTime() > C.batchEnd then
                    C.batchStart, C.batchEnd = C.start, C.start + C.total * (more + 1)
                end
                if s.craftTotal then C.craftEnd = C.batchEnd end
                if s.craftMerge then
                    C.start, C.total = C.batchStart, C.batchEnd - C.batchStart
                end
            end
        else
            C.batchStart, C.batchEnd = nil, nil
        end
        C.sb:SetMinMaxValues(0, C.total)
        -- latency: send to start, else the connection's own
        C.lag = nil
        if C.sentAt then
            local d = GetTime() - C.sentAt
            if d > 0 and d < 1.5 then C.lag = d end
            C.sentAt = nil
        end
        if not C.lag and GetNetStats then
            local _, _, home, world = GetNetStats()
            local ms = math.max(home or 0, world or 0)
            if ms > 0 then C.lag = ms / 1000 end
        end
        -- the global cooldown that started with this cast
        C.gcd = nil
        local ok, info = pcall(C_Spell.GetSpellCooldown, GCD_SPELL)
        if ok and type(info) == "table" and Num(info.duration) then C.gcd = info.duration end
    else
        -- secret times: the game runs the bar
        local T = Enum.StatusBarTimerDirection
        local obj
        if kind == "cast" then obj = UnitCastingDuration and UnitCastingDuration("player")
        elseif kind == "empower" then obj = UnitEmpoweredChannelDuration and UnitEmpoweredChannelDuration("player", true)
        else obj = UnitChannelDuration and UnitChannelDuration("player") end
        C.obj = obj
        C.total = nil
        if obj and C.sb.SetTimerDuration then
            pcall(C.sb.SetTimerDuration, C.sb, obj, nil, (kind == "channel") and T.RemainingTime or T.ElapsedTime)
        end
    end
    C.active = true
    Marks()
    Latency()
    CB.Repaint()
    C.anchor:Show()
    Driver():SetScript("OnUpdate", OnUpdate)
    OnUpdate(nil, 0)
end

-- the bar between casts: hidden, or empty when kept shown
function CB.ShowIdle()
    local s = DB().cast
    if not C.anchor then return end
    if CB.preview then
        C.sb:SetMinMaxValues(0, 1)
        C.sb:SetValue(0.6)
        C.icon:SetTexture(136197)
        C.name:SetText("Shadow Bolt")
        C.time:SetText(s.totalTime and "1.2 / 2.5" or "1.2")
        Paint(C.sb, s, BaseRGB(s))
        C.spark:SetShown(s.spark)
        HideMarks(C.ticks); HideMarks(C.stages); C.gcdLine:Hide(); C.latency:Hide(); C.lat:SetText("")
        C.anchor:SetShown(s.enabled)
        return
    end
    C.sb:SetMinMaxValues(0, 1)
    C.sb:SetValue(0)
    C.spark:Hide()
    C.name:SetText("")
    C.time:SetText("")
    C.lat:SetText("")
    C.latency:Hide()
    HideMarks(C.ticks); HideMarks(C.stages); C.gcdLine:Hide()
    C.anchor:SetShown(s.enabled and s.alwaysShow == true)
end

-- done: the cast finished (fade out); failed: "Interrupted" / "Failed" first
function CB.Stop(done, failed)
    if not C.active then return end
    C.active = false
    C.obj = nil
    if Driver():GetScript("OnUpdate") then Driver():SetScript("OnUpdate", nil) end
    if failed then
        C.sb:SetMinMaxValues(0, 1)
        C.sb:SetValue(1)
        C.sb:SetStatusBarColor(0.85, 0.2, 0.2, 1)
        C.spark:Hide()
        C.name:SetText(failed)
        C.time:SetText("")
        HideMarks(C.ticks); HideMarks(C.stages); C.gcdLine:Hide(); C.latency:Hide()
        C_Timer.After(0.6, function() if not C.active then C.fade:Play() end end)
        return
    end
    if done and C.kind == "cast" and C.plain then C.sb:SetValue(C.total) end
    C.fade:Play()
end

----------------------------------------------------------------------------
-- GCD bar
----------------------------------------------------------------------------

local G = {}
CB.gcd = G

local function BuildGCD()
    if G.anchor then return end
    local a = CreateFrame("Frame", "MyAuraBars_GCDBar", UIParent)
    a:SetClampedToScreen(true)
    a:SetSize(240, 6)
    a:Hide()
    G.anchor = a
    G.border = NS.Outline(a)
    G.border:SetAllPoints()
    G.border:SetTexture(WHITE)
    G.sb = CreateFrame("StatusBar", nil, a)
    G.bg = G.sb:CreateTexture(nil, "BACKGROUND")
    G.bg:SetAllPoints()
    G.spark = G.sb:CreateTexture(nil, "OVERLAY")
    G.spark:SetTexture(SPARK)
    G.spark:SetBlendMode("ADD")
end

function CB.LayoutGCD()
    BuildGCD()
    local s = DB().gcd
    local a = G.anchor
    local px = NS.PixelSize(a)
    local b = s.border and math.floor((s.borderSize or 1) + 0.5) * px or 0
    local W, H = Snap(s.width, px), Snap(s.height, px)
    a:SetSize(W, H)
    a:SetFrameStrata(s.strata or "MEDIUM")
    G.border:SetThickness(b)
    G.border:SetShown(b > 0)
    G.border:SetVertexColor(unpack(s.borderColor))
    G.sb:ClearAllPoints()
    G.sb:SetPoint("TOPLEFT", b, -b)
    G.sb:SetPoint("BOTTOMRIGHT", -b, b)
    local vertical = s.orientation ~= "HORIZONTAL"
    G.sb:SetOrientation(vertical and "VERTICAL" or "HORIZONTAL")
    G.sb:SetReverseFill(s.orientation == "VERTICAL_DOWN")
    G.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", s.texture))
    G.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    G.bg:SetVertexColor(unpack(s.bgColor))
    Paint(G.sb, s, BaseRGB(s))
    G.spark:ClearAllPoints()
    local inner = (vertical and W or H) - 2 * b
    G.spark:SetSize(math.max(6, inner * 0.6), inner * 2.2)
    G.spark:SetPoint("CENTER", G.sb:GetStatusBarTexture(), "RIGHT", 0, 0)
    G.spark:SetShown(s.spark and not vertical and G.active == true)
    CB.UpdateGCD()
end

local function GCDInfo()
    local ok, info = pcall(C_Spell.GetSpellCooldown, GCD_SPELL)
    if not (ok and type(info) == "table") then return false end
    local active = info.isActive
    if issecret(active) then active = nil end
    if active == nil and Num(info.duration) then active = info.duration > 0 end
    return active == true, info
end

local function GCDTick()
    local active, info = GCDInfo()
    if not active then
        G.active = false
        G.anchor:SetScript("OnUpdate", nil)
        CB.UpdateGCD()
        return
    end
    if G.plain and Num(info.startTime) and Num(info.duration) and info.duration > 0 then
        local done = GetTime() - info.startTime
        local s = DB().gcd
        G.sb:SetMinMaxValues(0, info.duration)
        G.sb:SetValue(s.deplete and math.max(0, info.duration - done) or math.min(info.duration, done))
    end
end

local function GCDWanted()
    local s = DB().gcd
    if not s.enabled then return false end
    if CB.preview then return true end
    if s.instanceOnly then
        local inInst = IsInInstance()
        if not inInst then return false end
    end
    if s.instantOnly and (UnitCastingInfo("player") or UnitChannelInfo("player")) then return false end
    return true
end

function CB.UpdateGCD()
    BuildGCD()
    local s = DB().gcd
    if not GCDWanted() then
        G.anchor:Hide()
        return
    end
    if CB.preview and not G.active then
        G.sb:SetMinMaxValues(0, 1)
        G.sb:SetValue(0.6)
        G.anchor:Show()
        return
    end
    if G.active then
        G.anchor:Show()
        return
    end
    G.sb:SetMinMaxValues(0, 1)
    G.sb:SetValue(s.deplete and 0 or 0)
    G.spark:Hide()
    G.anchor:SetShown(s.alwaysShow == true)
end

function CB.StartGCD()
    local s = DB().gcd
    if not s.enabled then return end
    BuildGCD()
    local active, info = GCDInfo()
    if not active then return end
    G.active = true
    G.plain = Num(info.startTime) and Num(info.duration)
    if not G.plain then
        local okD, obj = pcall(C_Spell.GetSpellCooldownDuration, GCD_SPELL)
        local T = Enum.StatusBarTimerDirection
        if okD and obj and G.sb.SetTimerDuration then
            pcall(G.sb.SetTimerDuration, G.sb, obj, nil, s.deplete and T.RemainingTime or T.ElapsedTime)
        end
    end
    G.spark:SetShown(s.spark and s.orientation == "HORIZONTAL")
    G.anchor:SetScript("OnUpdate", GCDTick)
    GCDTick()
    CB.UpdateGCD()
end

----------------------------------------------------------------------------
-- Blizzard's own cast bar
----------------------------------------------------------------------------

-- While our cast bar is on, Blizzard's player cast bar is parked inside a
-- hidden frame of ours: its events stay as they are (other addons that claim
-- it are left alone), and turning ours off hands it straight back. Edit Mode
-- re-parents it on its layout passes: we park it again a frame later, from a
-- frame of our own (never inside Blizzard's call), never while Edit Mode is
-- open, and after combat if it happens in combat.
local hidden = CreateFrame("Frame")
hidden:Hide()
local origParent
local blizzPending = false
local repark = CreateFrame("Frame")
repark:Hide()

local function WantHidden()
    return NS.db ~= nil and DB().cast.enabled == true and DB().cast.keepBlizzard ~= true
end

local function EditModeOpen()
    local m = EditModeManagerFrame
    return m and m.IsEditModeActive and m:IsEditModeActive() == true
end

function CB.ApplyHideBlizzard()
    local f = PlayerCastingBarFrame
    if not f then return end
    if InCombatLockdown() or EditModeOpen() then
        blizzPending = true
        return
    end
    blizzPending = false
    local parent = f:GetParent()
    if WantHidden() then
        if parent ~= hidden then
            origParent = parent or UIParent
            f:SetParent(hidden)
        end
    elseif parent == hidden then
        f:SetParent(origParent or UIParent)
    end
end

repark:SetScript("OnUpdate", function(self)
    self:Hide()
    CB.ApplyHideBlizzard()
end)

local blizzHooked = false
local function HookBlizzard()
    local f = PlayerCastingBarFrame
    if blizzHooked or not f then return end
    blizzHooked = true
    hooksecurefunc(f, "SetParent", function(_, p)
        if p ~= hidden and WantHidden() then repark:Show() end
    end)
    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("EditMode.Exit", function() CB.ApplyHideBlizzard() end, CB)
    end
end

----------------------------------------------------------------------------
-- Positions, preview, events
----------------------------------------------------------------------------

-- The cast bar's place: its default ({ auto = true }) sits 1 pixel above the
-- top resource bar shown (class resource, else power bar), else under the
-- screen centre; worked out each time, so it follows the resource bars.
-- Moving it by hand saves a plain position instead.
local function DefaultSpot()
    local top = NS.Resources.Stack()
    if top then
        return { point = "BOTTOM", relTo = top, relPoint = "TOP", x = 0, y = NS.PixelSize(UIParent) }
    end
    return { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -250 }
end

function CB.CastPos()
    local p = DB().cast.pos
    if p and not p.auto then return p end
    return DefaultSpot()
end

-- The GCD bar's place. castbars.gcd.pos is a plain place (the default, or one
-- saved by a drag or "anchor to") or { auto = true } (the one new saved value,
-- set by the welcome setup only; nothing else writes it, and "Reset position"
-- still puts back the plain default place): then the bar sits 1 screen pixel
-- above the cast bar, centred on it, worked out each time like CastPos, so it
-- follows the cast bar when that is moved, resized, laid out again or in its
-- own automatic place (the cast bar's anchor frame keeps its place and size
-- while hidden). With the cast bar switched off it takes the place the cast
-- bar would have (above the top resource bar, else under the screen centre).
-- A place that would hang the bar from itself (the cast bar, or a resource bar,
-- anchored to the GCD bar) is never used: the screen-centre fallback instead.
-- The bar is placed by its real size, so a vertical GCD bar works too.
function CB.GCDPos()
    local p = DB().gcd.pos
    if p and not p.auto then return p end
    if p == nil then return NS.CopyTable(NS.DEFAULTS.castbars.gcd.pos) end
    local U = NS.Unlock
    local function Loops(pos) return pos.relTo ~= "UIParent" and U and U.WouldLoop and U.WouldLoop("res:gcd", pos.relTo) end
    local pos
    if DB().cast.enabled == true then
        pos = { point = "BOTTOM", relTo = "group:res:cast", relPoint = "TOP", x = 0, y = NS.PixelSize(UIParent) }
        if not Loops(pos) then return pos end
    end
    pos = DefaultSpot()
    if Loops(pos) then pos = { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -250 } end
    return pos
end

-- The unlock key of the highest of the cast bar and the GCD bar that is on and
-- stacked above the resources: the GCD bar when it is on and automatic (it sits
-- above the cast bar, or in its place), else the cast bar when it is on, else nil.
function CB.Top()
    if not NS.db then return nil end
    local g = DB().gcd
    if g.enabled == true and type(g.pos) == "table" and g.pos.auto then return "group:res:gcd" end
    if DB().cast.enabled == true then return "group:res:cast" end
    return nil
end

function CB.ApplyPositions()
    -- (the cast bar first: the GCD bar hangs from it, and groups are measured last)
    if C.anchor then NS.Unlock.ApplyPos(C.anchor, CB.CastPos()) end
    if G.anchor then NS.Unlock.ApplyPos(G.anchor, CB.GCDPos()) end
    -- groups may hang from these bars, so their pixel alignment is measured
    -- again once the bars are final
    if NS.Display and NS.Display.built then NS.Display.PlaceGroups() end
end

function CB.Layout()
    if not NS.db then return end
    CB.LayoutCast()
    CB.LayoutGCD()
    CB.ApplyPositions()
    HookBlizzard()
    CB.ApplyHideBlizzard()
    if NS.Unlock.active then NS.Unlock.Refresh() end
end

function CB.SetPreview(on)
    if CB.preview == on then return end
    CB.preview = on
    if NS.db then CB.Layout() end
end

local ev = CreateFrame("Frame")
ev:SetScript("OnEvent", function(_, event, unit, castGUID, spellID)
    local e = event
    if e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_DELAYED" then
        CB.Start("cast")
        CB.UpdateGCD()
    elseif e == "UNIT_SPELLCAST_CHANNEL_START" or e == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
        CB.Start("channel")
        CB.UpdateGCD()
    elseif e == "UNIT_SPELLCAST_EMPOWER_START" or e == "UNIT_SPELLCAST_EMPOWER_UPDATE" then
        CB.Start("empower")
        CB.UpdateGCD()
    elseif e == "UNIT_SPELLCAST_STOP" then
        if C.kind == "cast" then CB.Stop(true) end
        CB.UpdateGCD()
    elseif e == "UNIT_SPELLCAST_CHANNEL_STOP" or e == "UNIT_SPELLCAST_EMPOWER_STOP" then
        if not UnitChannelInfo("player") then CB.Stop(true) end
        CB.UpdateGCD()
    elseif e == "UNIT_SPELLCAST_INTERRUPTED" then
        if C.active and not UnitCastingInfo("player") and not UnitChannelInfo("player") then
            C.batchEnd = nil
            CB.Stop(false, INTERRUPTED or "Interrupted")
        end
    elseif e == "UNIT_SPELLCAST_FAILED" then
        if C.active and C.kind == "cast" and not UnitCastingInfo("player") then
            C.batchEnd = nil
            CB.Stop(false, FAILED or "Failed")
        end
    elseif e == "UNIT_SPELLCAST_INTERRUPTIBLE" or e == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
        C.notInt = e == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE"
        if C.active then CB.Repaint() end
    elseif e == "UNIT_SPELLCAST_SENT" then
        C.sentAt = GetTime()
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" or e == "SPELL_UPDATE_COOLDOWN" then
        CB.StartGCD()
    elseif e == "PLAYER_ENTERING_WORLD" then
        CB.Layout()
        if UnitCastingInfo("player") then CB.Start("cast")
        elseif UnitChannelInfo("player") then CB.Start("channel") end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if blizzPending then CB.ApplyHideBlizzard() end
    elseif e == "UI_SCALE_CHANGED" or e == "DISPLAY_SIZE_CHANGED" then
        -- a Lua function, not CB.Layout itself: another file hooks CB.Layout (hooksecurefunc
        -- makes it a C function, which C_Timer.After refuses)
        C_Timer.After(0, function() CB.Layout() end)
    end
end)

function CB.Init()
    -- the old default place (under the screen centre) becomes the new one
    local p = DB().cast.pos
    if type(p) == "table" and not p.auto and p.point == "CENTER" and (p.x or 0) == 0 and p.y == -250
        and (p.relTo == nil or p.relTo == "UIParent") then
        DB().cast.pos = { auto = true }
    end
    for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
        "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP",
        "UNIT_SPELLCAST_EMPOWER_START", "UNIT_SPELLCAST_EMPOWER_UPDATE", "UNIT_SPELLCAST_EMPOWER_STOP",
        "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE", "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED" }) do
        pcall(ev.RegisterUnitEvent, ev, e, "player")
    end
    ev:RegisterEvent("SPELL_UPDATE_COOLDOWN")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:RegisterEvent("UI_SCALE_CHANGED")
    ev:RegisterEvent("DISPLAY_SIZE_CHANGED")
    local function Register(id, key, label, anchorOf)
        NS.Unlock.Register(id, {
            name = label,
            anchor = anchorOf,
            pos = function()
                local p = DB()[key].pos
                if key ~= "cast" and key ~= "gcd" then return p end
                if p and not p.auto then return p end
                -- the automatic place, worked out: unlock mode reads it (and the loop
                -- check follows it), and its first change (a drag, a nudge) saves it
                -- as a place of your own
                local r = key == "gcd" and CB.GCDPos() or CB.CastPos()
                local view = {}
                setmetatable(view, { __index = r, __newindex = function(t, k, v)
                    local fixed = NS.CopyTable(r)
                    fixed[k] = v
                    DB()[key].pos = fixed
                    setmetatable(t, { __index = fixed, __newindex = fixed })
                end })
                return view
            end,
            setPos = function(p) DB()[key].pos = p end,
            defaultPos = function()
                if key == "cast" then return { auto = true } end
                return NS.CopyTable(NS.DEFAULTS.castbars[key].pos)
            end,
            extent = function()
                local a = anchorOf()
                return a:GetWidth(), a:GetHeight(), "CENTER"
            end,
            shown = function() return DB()[key].enabled == true end,
            apply = CB.ApplyPositions,
            options = function() NS.Options.Open("castbars") end,
            match = function() return DB()[key].match end,
            setMatch = function(m) DB()[key].match = m end,
            setWidth = function(w)
                if DB()[key].width == w then return false end
                DB()[key].width = w
                CB.Layout()
                return true
            end,
        })
    end
    Register("res:cast", "cast", "Cast bar", function() BuildCast(); return C.anchor end)
    Register("res:gcd", "gcd", "GCD bar", function() BuildGCD(); return G.anchor end)
    C_Timer.After(0, function() CB.Layout() end)
end
