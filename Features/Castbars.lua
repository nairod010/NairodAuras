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
local GCD_SKIP = 0.1    -- (T-432) StartGCD reads the game again within this long of a known GCD's end
local issecret = issecretvalue or function() return false end
local function Plain(v) return not issecret(v) and v ~= nil end     -- (T-449) issecret first: a secret is never compared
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
-- (T-516) The answer is one table, emptied and refilled by each call (its one caller, DrawMarks, uses it at
-- once and keeps nothing): no table per channel. An own count (a number in tickCounts) is read as the
-- { n = count } it used to be wrapped in, without the wrapper.
local tickBuf = {}
local NO_EXTRA = {}         -- (never written)
function CB.TickMarks(spellID, length)
    if not Num(spellID) then return nil end
    local own = DB().cast.tickCounts
    local d = own and own[spellID]
    local ownN                              -- an own count: as { n = ownN } (no every, shots or talent)
    if type(d) == "number" then
        ownN = d
    else
        d = d or CB.TICKS[spellID]
        if type(d) ~= "table" then return nil end
    end
    local out = tickBuf
    wipe(out)
    if not ownN and d.every then
        if not (Num(length) and length > 0) then return nil end
        local k = 1
        while k * d.every < length - 0.01 and k < 60 do
            out[#out + 1] = k * d.every / length
            k = k + 1
        end
    else
        local segs
        if ownN then
            segs = ownN
        elseif d.shots then
            local m = d.shots
            for id, more in pairs(d.extra or NO_EXTRA) do if Knows(id) then m = m + more end end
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

local function SetFont(fs, s, size) NS.Media.SetFont(fs, s.font, size, s.outline) end

local function Snap(v, px) return NS.SnapPx(v, px, px) end

CB.preview = false

----------------------------------------------------------------------------
-- Player cast bar: frames
----------------------------------------------------------------------------

local C = {}        -- the cast bar's frames and state
CB.cast = C

-- The frames of a cast bar are made and laid out by code that takes the object table, so the
-- real bar (C, a named child of UIParent, with fade) and the options sample (an unnamed
-- child of any frame, no fade, no events) share every line of the drawing (T-244).
-- o: the object table; parent: its parent frame; name: global frame name or nil;
-- real: the real bar only (strata, clamp, hidden at first, the fade out).
local function BuildCastObj(o, parent, name, real)
    if o.anchor then return end
    local a = CreateFrame("Frame", name, parent)
    if real then
        a:SetFrameStrata("MEDIUM")
        a:SetClampedToScreen(true)
    end
    a:SetSize(240, 20)
    if real then a:Hide() end
    o.anchor = a
    o.border = NS.Outline(a)
    o.border:SetTexture(WHITE)
    o.icon = a:CreateTexture(nil, "ARTWORK")
    o.iconBorder = NS.Outline(a)
    o.div = a:CreateTexture(nil, "BORDER")
    o.div:SetColorTexture(1, 1, 1, 1)
    o.iconBorder:SetTexture(WHITE)
    o.sb = CreateFrame("StatusBar", nil, a)
    o.bg = o.sb:CreateTexture(nil, "BACKGROUND")
    o.bg:SetAllPoints()
    o.latency = o.sb:CreateTexture(nil, "ARTWORK", nil, 2)
    o.latency:SetTexture(WHITE)
    o.spark = o.sb:CreateTexture(nil, "OVERLAY")
    o.spark:SetTexture(SPARK)
    o.spark:SetBlendMode("ADD")
    o.marks = CreateFrame("Frame", nil, o.sb)
    o.marks:SetAllPoints()
    o.ticks, o.stages = {}, {}
    o.gcdLine = o.marks:CreateTexture(nil, "OVERLAY")
    o.gcdLine:SetTexture(WHITE)
    o.text = CreateFrame("Frame", nil, a)
    o.text:SetAllPoints(o.sb)
    o.name = o.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    o.name:SetWordWrap(false)
    o.time = o.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    o.lat = o.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if real then
        o.fade = a:CreateAnimationGroup()
        local al = o.fade:CreateAnimation("Alpha")
        al:SetFromAlpha(1)
        al:SetToAlpha(0)
        al:SetDuration(0.25)
        o.fade:SetScript("OnFinished", function()
            a:SetAlpha(1)
            if not o.active then CB.ShowIdle() end
        end)
    end
end

local function BuildCast()
    BuildCastObj(C, UIParent, "MyAuraBars_CastBar", true)
end

local function Mark(o, list, i, layer)
    local t = list[i]
    if not t then
        t = o.marks:CreateTexture(nil, "OVERLAY", nil, layer or 1)
        t:SetTexture(WHITE)
        list[i] = t
    end
    return t
end

local function HideMarks(list) for _, t in ipairs(list) do t:Hide() end end

-- a 1-pixel vertical line at fraction f of the fill
local function PlaceMark(o, t, f, color)
    local px = o.px or 1
    t:ClearAllPoints()
    t:SetPoint("TOP", o.sb, "TOPLEFT", (o.barW or 0) * f, 0)
    t:SetPoint("BOTTOM", o.sb, "BOTTOMLEFT", (o.barW or 0) * f, 0)
    t:SetWidth(px)
    t:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
    t:Show()
end

local function PlaceText(o, fs, side, x, y)
    fs:ClearAllPoints()
    if side == "LEFT" then
        fs:SetPoint("LEFT", o.sb, "LEFT", 4 + x, y)
        fs:SetJustifyH("LEFT")
    elseif side == "RIGHT" then
        fs:SetPoint("RIGHT", o.sb, "RIGHT", -4 + x, y)
        fs:SetJustifyH("RIGHT")
    else
        fs:SetPoint("CENTER", o.sb, "CENTER", x, y)
        fs:SetJustifyH("CENTER")
    end
end

-- Lays the cast bar object o out from the settings s (castbars.cast): size, border, icon,
-- divider, textures, fonts, colours, text places. Does not touch the bar's state or look
-- at active casts. Returns W, H (the anchor's size) and the box the whole drawing covers,
-- relative to the anchor's TOPLEFT (x right, y up): minX, maxX, minY, maxY (an outside
-- icon, or one moved by iconX/iconY, reaches past the anchor).
local function LayoutCastObj(o, s)
    local a = o.anchor
    local px = NS.PixelSize(a)
    o.px = px
    local b = s.border and math.floor((s.borderSize or 1) + 0.5) * px or 0
    local W, H = Snap(s.width or 240, px), Snap(s.height or 20, px)
    if H < 2 * b + px then H = 2 * b + px end
    a:SetSize(W, H)
    local inner = H - 2 * b
    local minX, maxX, minY, maxY = 0, W, -H, 0
    -- the icon: inside the bar's border (size 0) or its own square beside it
    local iconIn = s.showIcon and (s.iconSize or 0) <= 0
    local iconOut = s.showIcon and (s.iconSize or 0) > 0
    local iw = iconIn and inner or 0
    local div = (iconIn and s.iconDivider) and b or 0
    o.border:ClearAllPoints()
    o.border:SetAllPoints(a)
    o.border:SetThickness(b)
    o.border:SetShown(b > 0)
    o.border:SetVertexColor(unpack(s.borderColor))
    o.div:Hide()
    o.icon:ClearAllPoints()
    o.iconBorder:Hide()
    o.sb:ClearAllPoints()
    local right = s.iconRight == true
    local ix, iy = s.iconX or 0, s.iconY or 0
    if iconIn then
        local x0
        if right then
            o.icon:SetPoint("TOPRIGHT", a, "TOPRIGHT", -b + ix, -b + iy)
            o.sb:SetPoint("TOPLEFT", a, "TOPLEFT", b, -b)
            o.sb:SetPoint("BOTTOMRIGHT", a, "BOTTOMRIGHT", -(b + iw + div), b)
            x0 = W - b - iw + ix
        else
            o.icon:SetPoint("TOPLEFT", a, "TOPLEFT", b + ix, -b + iy)
            o.sb:SetPoint("TOPLEFT", a, "TOPLEFT", b + iw + div, -b)
            o.sb:SetPoint("BOTTOMRIGHT", a, "BOTTOMRIGHT", -b, b)
            x0 = b + ix
        end
        o.icon:SetSize(iw, inner)
        minX, maxX = math.min(minX, x0), math.max(maxX, x0 + iw)
        minY, maxY = math.min(minY, -b + iy - inner), math.max(maxY, -b + iy)
        if div > 0 then
            o.div:ClearAllPoints()
            o.div:SetVertexColor(unpack(s.borderColor))
            o.div:SetPoint("TOPLEFT", o.sb, right and "TOPRIGHT" or "TOPLEFT", right and 0 or -div, 0)
            o.div:SetPoint("BOTTOMRIGHT", o.sb, right and "BOTTOMRIGHT" or "BOTTOMLEFT", right and div or 0, 0)
            o.div:Show()
        end
    else
        o.sb:SetPoint("TOPLEFT", a, "TOPLEFT", b, -b)
        o.sb:SetPoint("BOTTOMRIGHT", a, "BOTTOMRIGHT", -b, b)
        if iconOut then
            local size = Snap(s.iconSize, px)
            o.icon:SetSize(size - 2 * b, size - 2 * b)
            local x0
            if right then
                o.icon:SetPoint("LEFT", a, "RIGHT", b + px + ix, iy)
                x0 = W + b + px + ix
            else
                o.icon:SetPoint("RIGHT", a, "LEFT", -(b + px) + ix, iy)
                x0 = -(b + px) + ix - (size - 2 * b)
            end
            o.iconBorder:ClearAllPoints()
            o.iconBorder:SetPoint("TOPLEFT", o.icon, "TOPLEFT", -b, b)
            o.iconBorder:SetPoint("BOTTOMRIGHT", o.icon, "BOTTOMRIGHT", b, -b)
            o.iconBorder:SetThickness(b)
            o.iconBorder:SetVertexColor(unpack(s.borderColor))
            o.iconBorder:SetShown(b > 0)
            -- the icon with its border, centred on the bar's middle line plus iconY
            minX, maxX = math.min(minX, x0 - b), math.max(maxX, x0 + size - 2 * b + b)
            minY, maxY = math.min(minY, -H / 2 + iy - size / 2), math.max(maxY, -H / 2 + iy + size / 2)
        end
    end
    o.icon:SetShown(s.showIcon == true)
    o.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    o.barW = W - 2 * b - iw - div
    o.barH = inner

    o.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", s.texture))
    o.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    o.bg:SetVertexColor(unpack(s.bgColor))
    o.spark:ClearAllPoints()
    o.spark:SetSize(math.max(8, inner * 0.6), inner * 2.2)
    o.spark:SetPoint("CENTER", o.sb:GetStatusBarTexture(), "RIGHT", 0, 0)
    o.latency:SetVertexColor(unpack(s.latencyColor))

    SetFont(o.name, s, s.nameSize)
    o.fitCur = nil          -- (T-465) the layout set the base size: ApplyName's remembered size is not on the text any more
    SetFont(o.time, s, s.timerSize)
    SetFont(o.lat, s, math.max(7, math.floor(s.timerSize * 0.75 + 0.5)))
    o.name:SetTextColor(unpack(s.nameColor))
    o.time:SetTextColor(unpack(s.timerColor))
    o.lat:SetTextColor(unpack(s.latencyColor))
    PlaceText(o, o.name, s.nameSide, s.nameX or 0, s.nameY or 0)
    PlaceText(o, o.time, s.timerSide, s.timerX or 0, s.timerY or 0)
    o.lat:ClearAllPoints()
    o.lat:SetPoint("BOTTOMRIGHT", o.sb, "BOTTOMRIGHT", -2, 1)
    o.name:SetShown(s.showName)
    o.time:SetShown(s.showTimer)
    -- the name stops short of the time
    local room = o.barW - 8 - ((s.showTimer and s.nameSide ~= "CENTER") and 40 or 0)
    o.nameRoom = math.max(10, room)
    o.name:SetWidth(s.fitName and 0 or o.nameRoom)
    return W, H, minX, maxX, minY, maxY
end

function CB.LayoutCast()
    BuildCast()
    LayoutCastObj(C, DB().cast)
    -- (T-452) switched off during a cast: its STOP events are no longer registered (SyncCastEvents), so
    -- the cast ends here and cannot stay "active" until the next cast
    if C.active and not DB().cast.enabled then CB.Stop() end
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

-- the name text on o, shrunk to fit if asked (shared with the sample)
-- (T-449) The fitted size is remembered per plain name (o.fitMemo[text] = size), so a name seen before is
-- set at its size at once, with no loop of SetFont / GetStringWidth. Only a plain string is ever a key (a
-- secret name runs the loop as before and is never stored). The memory belongs to what the size depends
-- on: when the font, outline, base size or the room changes (a restyle, a resize, the preview sample)
-- it is emptied. It is also emptied past FIT_MAX names.
local FIT_MAX = 64
local function ApplyName(o, s, text)
    o.name:SetText(text)
    if s.fitName and Plain(text) then
        local memo = o.fitMemo
        if not memo then
            memo = {}
            o.fitMemo, o.fitN = memo, 0
        end
        if o.fitFont ~= s.font or o.fitOutline ~= s.outline or o.fitBase ~= s.nameSize or o.fitRoom ~= o.nameRoom then
            wipe(memo)
            o.fitN = 0
            o.fitFont, o.fitOutline, o.fitBase, o.fitRoom = s.font, s.outline, s.nameSize, o.nameRoom
        end
        local key = type(text) == "string" and text or nil
        local known = key and memo[key]
        if known then
            -- (T-465) o.fitCur is the size this function last set (cleared where the layout sets the base size):
            -- the same size again is not written
            if o.fitCur ~= known then
                SetFont(o.name, s, known)
                o.fitCur = known
            end
            return
        end
        local size = s.nameSize
        SetFont(o.name, s, size)
        while size > 6 and o.name:GetStringWidth() > o.nameRoom do
            size = size - 1
            SetFont(o.name, s, size)
        end
        o.fitCur = size
        if key then
            if o.fitN >= FIT_MAX then wipe(memo) o.fitN = 0 end
            memo[key] = size
            o.fitN = o.fitN + 1
        end
    end
end

-- the shown name: the spell (and its rank), shrunk to fit if asked
local function SetName(text, spellID)
    local s = DB().cast
    if text == nil then text = "" end
    if s.showRank and Plain(text) and Num(spellID) and C_Spell and C_Spell.GetSpellSubtext then
        local ok, sub = pcall(C_Spell.GetSpellSubtext, spellID)
        if ok and Plain(sub) and sub ~= "" then text = text .. " |cffb0b4bc(" .. sub .. ")|r" end
    end
    ApplyName(C, s, text)
end

-- (T-516) the empower stage marks' colour, one table (PlaceMark only reads it); was a new one per mark per cast
local STAGE_MARK = { 1, 1, 1, 0.9 }

-- The marks of object o from plain numbers d: d.plain, d.kind, d.spellID, d.total,
-- d.empower, d.stageEnds, d.gcd (the real bar passes its own state C). tickFracs: marks to
-- use instead of CB.TickMarks(d.spellID, d.total) (the sample).
local function DrawMarks(o, s, d, tickFracs)
    HideMarks(o.ticks)
    HideMarks(o.stages)
    o.gcdLine:Hide()
    if not d.plain then return end
    -- channel ticks: a tick at each k / n of the channel; the bar drains, so
    -- the last full tick lands at 1 / n from the left
    if d.kind == "channel" and s.ticks then
        -- the bar drains: time gone f sits at 1 - f from the left
        local marks = tickFracs or CB.TickMarks(d.spellID, d.total)
        if marks then
            for k, f in ipairs(marks) do
                local last = k == #marks and s.lastTick
                PlaceMark(o, Mark(o, o.ticks, k), 1 - f, last and s.lastTickColor or s.tickColor)
            end
        end
    end
    -- empower stages: a mark at the end of each stage
    if d.empower and d.stageEnds then
        for i, t in ipairs(d.stageEnds) do
            if t < d.total then PlaceMark(o, Mark(o, o.stages, i, 2), t / d.total, STAGE_MARK) end
        end
    end
    -- where the global cooldown ends inside a cast
    if s.gcdLine and d.kind == "cast" and d.gcd and d.gcd > 0 and d.gcd < d.total then
        PlaceMark(o, o.gcdLine, d.gcd / d.total, s.gcdLineColor)
    end
end

local function Marks()
    DrawMarks(C, DB().cast, C)
end

-- the latency box and text of o: d.plain, d.lag, d.total, d.kind (as DrawMarks)
local function DrawLatency(o, s, d)
    o.latency:Hide()
    o.lat:SetText("")
    if not (s.latency and d.plain and d.lag and d.total > 0) then return end
    local w = math.min(1, d.lag / d.total) * o.barW
    if w < (o.px or 1) then return end
    o.latency:ClearAllPoints()
    -- the part of the bar the server already counts: its end (casts), its start (channels)
    if d.kind == "channel" then
        o.latency:SetPoint("TOPLEFT", o.sb, "TOPLEFT", 0, 0)
        o.latency:SetPoint("BOTTOMLEFT", o.sb, "BOTTOMLEFT", 0, 0)
    else
        o.latency:SetPoint("TOPRIGHT", o.sb, "TOPRIGHT", 0, 0)
        o.latency:SetPoint("BOTTOMRIGHT", o.sb, "BOTTOMRIGHT", 0, 0)
    end
    o.latency:SetWidth(w)
    o.latency:SetAlpha(0.6)
    o.latency:Show()
    if s.latencyText then o.lat:SetFormattedText("%dms", d.lag * 1000) end
end

local function Latency()
    DrawLatency(C, DB().cast, C)
end

-- the timer text on o (shared with the sample): time left, and the total if asked
local function SetTime(o, s, left, total)
    if not s.showTimer then return end
    if s.totalTime and total then
        o.time:SetFormattedText("%.1f / %.1f", math.max(0, left), total)
    else
        o.time:SetFormattedText("%.1f", math.max(0, left))
    end
end

local function TimeText(left)
    SetTime(C, DB().cast, left, C.total)
end

-- (T-418) A fill the game drives (SetTimerDuration) ignores SetValue / SetMinMaxValues until the timer
-- is cleared (lessons.stylist.clear-timer-before-plain-fill): every plain write to the cast or GCD fill
-- clears it first.
local function ClearTimer(sb)
    if sb and type(sb.ClearTimerDuration) == "function" then pcall(sb.ClearTimerDuration, sb) end
end

-- (T-418) Plain start / length (checked plain by the caller) run by the game, as Bars.lua's PlainFill
-- (T-405): one duration object per bar (holder.timer), made once and set again, then SetTimerDuration
-- on sb. remaining = the fill drains (RemainingTime), else it fills up (ElapsedTime). false when the
-- game refuses any step: the caller keeps the per-frame SetValue path for this cast / GCD.
local function PlainTimer(sb, holder, start, length, remaining)
    local DU = C_DurationUtil
    if not (DU and DU.CreateDuration and type(sb.SetTimerDuration) == "function") then return false end
    local d = holder.timer
    if not d then
        local ok, made = pcall(DU.CreateDuration)
        if not (ok and made) then return false end
        d = made
        holder.timer = d
    end
    if type(d.SetTimeFromStart) ~= "function" or not pcall(d.SetTimeFromStart, d, start, length) then return false end
    local I, T = Enum.StatusBarInterpolation, Enum.StatusBarTimerDirection
    return (pcall(sb.SetTimerDuration, sb, d, I and I.Immediate, T and (remaining and T.RemainingTime or T.ElapsedTime)))
end

-- T-404: the timer text shows tenths, so it is written about every TEXT_EVERY seconds (GetTime
-- against C.textNext, plain numbers; CB.Start resets C.textNext so a new cast writes at once).
-- T-418: with the fill on the game timer (C.fillGame) nothing moves per frame: the tick works only
-- when something is due (C.nextWork = the soonest of the next text, the next empower stage, the end
-- check and the range check; all GetTime / plain cast numbers), so most frames stop after one compare.
-- Without the timer (refused, C.fillGame false) the fill and the stages run every frame, as before.
local TEXT_EVERY = 0.1
local RANGE_EVERY = 0.2
local castWake      -- (T-432) the wake that runs the tick while the game timer fills the bar (made below)
local G = {}           -- (T-449) the GCD bar's state, declared here: CB.Start reads its plain times
CB.gcd = G

local function OnUpdate()
    if not C.active then return end
    local now = GetTime()
    if C.fillGame and now < (C.nextWork or 0) then
        -- (T-432) a wake that came a hair early: wait for the work again (the per-frame fallback has no
        -- wake: fillGame is false there)
        castWake:At(C.nextWork)
        return
    end
    local s = DB().cast
    local textDue = now >= (C.textNext or 0)
    if textDue then C.textNext = now + TEXT_EVERY end
    local nextWork = C.textNext
    if C.plain then
        local done = now - C.start
        if not C.fillGame then
            if C.kind == "channel" then
                C.sb:SetValue(math.max(0, C.total - done))
            else
                C.sb:SetValue(math.min(C.total, done))
            end
        end
        if C.empower and C.stageEnds then
            local st = 0
            for _, t in ipairs(C.stageEnds) do if done >= t then st = st + 1 end end
            if st ~= C.stage then C.stage = st; CB.Repaint() end
            local nextEnd = C.stageEnds[st + 1]
            if nextEnd and C.start + nextEnd < nextWork then nextWork = C.start + nextEnd end
        end
        local left = C.total - done
        if textDue then TimeText(C.craftEnd and (C.craftEnd - now) or left) end
        if C.kind ~= "empower" then
            if left <= -0.25 then CB.Stop(true) return end
            local stopAt = C.start + C.total + 0.25
            if stopAt < nextWork then nextWork = stopAt end
        end
    elseif textDue and s.showTimer and C.obj then
        -- secret times: the value goes to the text as it is (no compare, no arithmetic)
        local ok, left = pcall(C.obj.GetRemainingDuration, C.obj)
        if ok and (issecret(left) or left ~= nil) then pcall(C.time.SetFormattedText, C.time, "%.1f", left) end
    end
    if s.rangeGray and C.spellID then
        if now >= (C.rangeNext or 0) then
            C.rangeNext = now + RANGE_EVERY
            local out = false
            local ok, r = pcall(C_Spell.IsSpellInRange, C.spellID, "target")
            if ok and Plain(r) then out = r == false end
            if out ~= C.outOfRange then C.outOfRange = out; CB.Repaint() end
        end
        if C.rangeNext < nextWork then nextWork = C.rangeNext end
    end
    C.nextWork = nextWork
    -- (T-432) the game timer fills the bar: the next piece of work (GetTime plus constants, or plain cast
    -- numbers) is a wake, not a per-frame script
    if C.fillGame then castWake:At(nextWork) end
end

-- (T-401) the driver's script and the wake look the tick up in CB, so /mab perf start can time it
CB.CastTick = OnUpdate
local function CastDriver(f, dt) return CB.CastTick(f, dt) end

local function Driver()
    if not C.driver then
        C.driver = CreateFrame("Frame")
    end
    return C.driver
end

-- (T-432) No per-frame OnUpdate while the game timer fills the bar (C.fillGame): the text (10 Hz), the
-- empower stage ends, the end check and the range check run from a NS.NewWake at C.nextWork. The per-frame
-- script stays only when the game refused the timer (the fill and the stages are moved by hand), and it
-- is removed with the wake on every cast end (CB.Stop).
castWake = NS.NewWake("castbars cast", function() CB.CastTick() end)
CB.castWake = castWake

local function SetCastDriver(on)
    if C.driving == on then return end
    C.driving = on
    Driver():SetScript("OnUpdate", on and CastDriver or nil)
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
            local ends = C.endsBuf      -- (T-449) one table reused by every empowered cast
            if not ends then ends = {} C.endsBuf = ends end
            wipe(ends)
            local sum = 0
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
        -- T-418: the game runs the fill from the plain times (cast and empower fill up, a channel
        -- drains, as the per-frame SetValue did); the range is set first for the fallback
        ClearTimer(C.sb)
        C.sb:SetMinMaxValues(0, C.total)
        C.fillGame = PlainTimer(C.sb, C, C.start, C.total, kind == "channel")
        if not C.fillGame then ClearTimer(C.sb) end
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
        -- (T-449) a plain GCD the GCD bar already holds and that is still running (not within GCD_SKIP of
        -- its end, the T-432 rule) is the same GCD the game would answer: its plain length is used, no read.
        -- Anything else (no known GCD, secret times, near the end) asks the game as before.
        C.gcd = nil
        if G.active and G.plain and G.start and G.dur and GetTime() < G.start + G.dur - GCD_SKIP then
            C.gcd = G.dur
        else
            local ok, info = pcall(C_Spell.GetSpellCooldown, GCD_SPELL)
            if ok and type(info) == "table" and Num(info.duration) then C.gcd = info.duration end
        end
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
        C.fillGame = true   -- T-418: nothing moves per frame with secret times (the text is scheduled)
    end
    C.active = true
    Marks()
    Latency()
    CB.Repaint()
    C.anchor:Show()
    SetCastDriver(not C.fillGame)       -- T-432: the per-frame script only without the game timer
    C.textNext, C.nextWork, C.rangeNext = 0, 0, 0     -- T-404 / T-418: the first tick does everything
    OnUpdate()
end

-- the bar between casts: hidden, or empty when kept shown
function CB.ShowIdle()
    local s = DB().cast
    if not C.anchor then return end
    ClearTimer(C.sb)        -- T-418: plain writes below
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

local function FadeIfIdle() if not C.active then C.fade:Play() end end

-- done: the cast finished (fade out); failed: "Interrupted" / "Failed" first
function CB.Stop(done, failed)
    if not C.active then return end
    C.active = false
    C.obj = nil
    castWake:Stop()         -- T-432: every end path (STOP, FAILED, INTERRUPTED, CHANNEL_STOP, EMPOWER_STOP, the tick's own end)
    SetCastDriver(false)
    if failed then
        ClearTimer(C.sb)    -- T-418: the full red bar is a plain write
        C.sb:SetMinMaxValues(0, 1)
        C.sb:SetValue(1)
        C.sb:SetStatusBarColor(0.85, 0.2, 0.2, 1)
        C.spark:Hide()
        C.name:SetText(failed)
        C.time:SetText("")
        HideMarks(C.ticks); HideMarks(C.stages); C.gcdLine:Hide(); C.latency:Hide()
        C_Timer.After(0.6, FadeIfIdle)      -- (T-449) one function, no closure per failed cast
        return
    end
    if done and C.kind == "cast" and C.plain then
        -- T-418: a full bar for the fade, written plainly (the timer may stop a hair short)
        ClearTimer(C.sb)
        C.sb:SetMinMaxValues(0, C.total)
        C.sb:SetValue(C.total)
    end
    C.fade:Play()
end

----------------------------------------------------------------------------
-- GCD bar
----------------------------------------------------------------------------

-- (T-449) G is declared above CB.Start (it reads the GCD bar's plain times)

-- as BuildCastObj: the GCD bar's frames on the object o (the real bar G, or a sample)
local function BuildGCDObj(o, parent, name, real)
    if o.anchor then return end
    local a = CreateFrame("Frame", name, parent)
    if real then a:SetClampedToScreen(true) end
    a:SetSize(240, 6)
    if real then a:Hide() end
    o.anchor = a
    o.border = NS.Outline(a)
    o.border:SetAllPoints()
    o.border:SetTexture(WHITE)
    o.sb = CreateFrame("StatusBar", nil, a)
    o.bg = o.sb:CreateTexture(nil, "BACKGROUND")
    o.bg:SetAllPoints()
    o.spark = o.sb:CreateTexture(nil, "OVERLAY")
    o.spark:SetTexture(SPARK)
    o.spark:SetBlendMode("ADD")
end

local function BuildGCD()
    BuildGCDObj(G, UIParent, "MyAuraBars_GCDBar", true)
end

-- Lays the GCD bar object o out from s (castbars.gcd). real: also sets the frame strata (the
-- sample keeps its parent's). Returns W, H, vertical.
local function LayoutGCDObj(o, s, real)
    local a = o.anchor
    local px = NS.PixelSize(a)
    local b = s.border and math.floor((s.borderSize or 1) + 0.5) * px or 0
    local W, H = Snap(s.width or 240, px), Snap(s.height or 6, px)
    a:SetSize(W, H)
    if real then a:SetFrameStrata(s.strata or "MEDIUM") end
    o.border:SetThickness(b)
    o.border:SetShown(b > 0)
    o.border:SetVertexColor(unpack(s.borderColor))
    o.sb:ClearAllPoints()
    o.sb:SetPoint("TOPLEFT", b, -b)
    o.sb:SetPoint("BOTTOMRIGHT", -b, b)
    local vertical = s.orientation ~= "HORIZONTAL"
    o.sb:SetOrientation(vertical and "VERTICAL" or "HORIZONTAL")
    o.sb:SetReverseFill(s.orientation == "VERTICAL_DOWN")
    o.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", s.texture))
    o.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    o.bg:SetVertexColor(unpack(s.bgColor))
    Paint(o.sb, s, BaseRGB(s))
    o.spark:ClearAllPoints()
    local inner = (vertical and W or H) - 2 * b
    o.spark:SetSize(math.max(6, inner * 0.6), inner * 2.2)
    o.spark:SetPoint("CENTER", o.sb:GetStatusBarTexture(), "RIGHT", 0, 0)
    o.spark:SetShown(s.spark and not vertical and o.active == true)
    return W, H, vertical
end

local FeedGCD          -- (T-418) defined with the GCD tick below

function CB.LayoutGCD()
    G.synced = false        -- (T-449) a layout (settings, preview, zone change) must be followed by a full UpdateGCD
    BuildGCD()
    LayoutGCDObj(G, DB().gcd, true)
    -- T-418: a running plain GCD is fed again (the deplete setting picks the timer's direction)
    if G.active and G.plain and G.start and G.dur then FeedGCD() end
    CB.UpdateGCD()
end

-- T-390: how many times the game was asked for the GCD (a plain counter; /mab perf start window)
CB.gcdReads = 0

-- (T-465 K2) why each read happened, and whether the answer's times were plain: plain counters, printed by
-- /mab perf (Debug/Probe.lua, the window's difference).
--   idle         StartGCD, no GCD known (or one with no plain times to compare)
--   window       StartGCD, a known plain GCD within GCD_SKIP of its end or past it
--   secretStart  StartGCD, a GCD with secret times and the poll interval passed
--   tickEnd      GCDTick, a plain GCD's end came
--   poll         GCDTick, a secret-times GCD looked at again (GCD_POLL)
--   plain / secret  the answer's start and duration were / were not plain numbers
CB.gcdWhy = { idle = 0, window = 0, secretStart = 0, tickEnd = 0, poll = 0, plain = 0, secret = 0 }

local function GCDInfo(cause)
    CB.gcdReads = CB.gcdReads + 1
    local why = CB.gcdWhy
    why[cause] = why[cause] + 1
    local ok, info = pcall(C_Spell.GetSpellCooldown, GCD_SPELL)
    if not (ok and type(info) == "table") then return false end
    if not issecret(info.startTime) and not issecret(info.duration) then why.plain = why.plain + 1 else why.secret = why.secret + 1 end
    local active = info.isActive
    if issecret(active) then active = nil end
    if active == nil and Num(info.duration) then active = info.duration > 0 end
    return active == true, info
end

-- T-390: the fill from GetTime() and the plain start / duration StartGCD kept (G.start, G.dur), no
-- game read per frame. When the time is up the game is asked once (a new GCD may have begun).
-- With secret times the game runs the bar (SetTimerDuration); the tick only looks for the end,
-- asking at most every GCD_POLL seconds (GetTime only).
local GCD_POLL = 0.1
-- (GCD_SKIP, 0.1: T-432, StartGCD reads the game again within this long of a known GCD's end; declared at the top)

-- (T-429) No always-on OnUpdate on the GCD anchor. With plain times a NS.NewWake fires at the GCD's end
-- (G.start + G.dur: plain numbers only; the game's timer moves the fill meanwhile); with secret times it
-- fires every GCD_POLL (GetTime + a constant) to look for the end. The wake calls CB.GCDTick through the
-- table (timed by /mab perf). Only when the game refuses the plain timer (G.fillGame false) the per-frame
-- GCDDriver script stays, to move the fill by hand, for that GCD.
local function GCDDriver() return CB.GCDTick() end
local gcdWake = NS.NewWake("castbars gcd", function() CB.GCDTick() end)
CB.gcdWake = gcdWake

local function SetDriver(on)
    if G.driving == on then return end
    G.driving = on
    G.anchor:SetScript("OnUpdate", on and GCDDriver or nil)
end

-- arms what the running GCD needs next (G.start / G.dur are plain whenever G.plain and set)
local function ArmGCD()
    if G.plain and G.start and G.dur then
        gcdWake:At(G.start + G.dur)
        SetDriver(not G.fillGame)
    else
        gcdWake:At(G.nextRead or (GetTime() + GCD_POLL))
        SetDriver(false)
    end
end

-- T-404: the range is set only when the plain duration changes (G.mmDur; anything else that sets
-- the bar's range clears it)
local function GCDValue(start, dur)
    local done = GetTime() - start
    if G.mmDur ~= dur then
        G.mmDur = dur
        G.sb:SetMinMaxValues(0, dur)
    end
    G.sb:SetValue(DB().gcd.deplete and math.max(0, dur - done) or math.min(dur, done))
end

-- (T-418) the plain GCD (G.start / G.dur, plain numbers) handed to the game timer: deplete drains,
-- else it fills up. The range is set first (cleared timer) for the fallback; G.fillGame false keeps
-- the per-frame GCDValue for this GCD.
function FeedGCD()      -- (assigns the local declared above CB.LayoutGCD)
    ClearTimer(G.sb)
    G.mmDur = G.dur
    G.sb:SetMinMaxValues(0, G.dur)
    G.fillGame = PlainTimer(G.sb, G, G.start, G.dur, DB().gcd.deplete and true or false)
    if not G.fillGame then GCDValue(G.start, G.dur) end
    ArmGCD()        -- T-429: the wake at this GCD's end (and the fallback script when the timer was refused)
end

local function GCDTick()
    local now = GetTime()
    if G.plain and G.start and G.dur then
        if now - G.start < G.dur then
            -- T-418: the game moves the fill; the tick only waits for the end (one compare)
            if not G.fillGame then GCDValue(G.start, G.dur) end
            ArmGCD()        -- T-429: a tick that came before the end waits for it again
            return
        end
    elseif G.nextRead and now < G.nextRead then
        ArmGCD()
        return
    end
    if G.restart then
        -- T-404: a GCD event came while secret times were throttled: start over now (one read)
        G.restart, G.nextRead, G.startedAt = false, nil, nil
        return CB.StartGCD()
    end
    G.nextRead = now + GCD_POLL
    local active, info = GCDInfo((G.plain and G.start) and "tickEnd" or "poll")
    if not active then
        G.active = false
        G.start, G.dur = nil, nil
        SetDriver(false)
        gcdWake:Stop()
        CB.UpdateGCD()
        return
    end
    if G.plain and Num(info.startTime) and Num(info.duration) and info.duration > 0 then
        G.start, G.dur = info.startTime, info.duration
        FeedGCD()       -- T-418: a new plain GCD right after the last one: the game timer again (arms the wake)
    else
        ArmGCD()        -- T-429: secret times: look again in GCD_POLL
    end
end
-- (T-401) as CastDriver: the wake and the fallback script look the tick up in CB, so /mab perf start can time it
CB.GCDTick = GCDTick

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
    if CB.SyncGCDEvents then CB.SyncGCDEvents() end
    if not GCDWanted() then
        -- (T-429) a hidden frame no longer stops anything by itself: stop the wake and the fallback script
        gcdWake:Stop()
        SetDriver(false)
        G.anchor:Hide()
        G.synced = false
        return
    end
    if CB.preview and not G.active then
        G.synced = false
        ClearTimer(G.sb)    -- T-418: plain writes
        G.sb:SetMinMaxValues(0, 1)
        G.mmDur = nil
        G.sb:SetValue(0.6)
        G.anchor:Show()
        return
    end
    -- (T-449) G.synced: the bar was just brought up to date as wanted (running: shown and armed; idle: reset)
    -- and nothing that changes it has happened since. A layout (every settings change and the preview go
    -- through CB.LayoutGCD), an unwanted pass and the preview clear it; a cast event asks it (CastSync).
    G.synced = true
    if G.active then
        G.anchor:Show()
        ArmGCD()            -- T-429: wanted again after a stop: the wake is armed again (a past end fires at once)
        return
    end
    ClearTimer(G.sb)        -- T-418: plain writes
    G.sb:SetMinMaxValues(0, 1)
    G.mmDur = nil
    G.sb:SetValue(s.deplete and 0 or 0)
    G.spark:Hide()
    G.anchor:SetShown(s.alwaysShow == true)
end

-- (T-449) a cast or channel event: the GCD bar is brought up to date only when it can have changed. With
-- "instant spells only" on, a cast starting or ending changes whether the bar is wanted, so it always is;
-- otherwise a bar already brought up to date (G.synced, a plain flag) has nothing to rewrite.
function CB.CastSyncGCD()
    if G.synced and not DB().gcd.instantOnly then return end
    CB.UpdateGCD()
end

function CB.StartGCD()
    -- T-404: UNIT_SPELLCAST_SUCCEEDED and SPELL_UPDATE_COOLDOWN come ~20 times a second, often
    -- several in one frame. No repeat work for the same GCD:
    --  * once a GCD has started this frame, later calls in the frame stop here (GetTime, plain);
    --  * secret times while one runs: no read before GCD_POLL (T-390 limit); G.restart asks the
    --    tick to start over at its next read, so a GCD that began meanwhile is not missed;
    --  * plain times: the read is compared with G.start / G.dur, only when every value is plain.
    -- (T-465 K1) These early-outs only look at our own plain fields (G.active is set only after the GCD bar was
    -- built and enabled), so they run first: most calls (1619 of 2282 in one window) end here with no DB() and
    -- no BuildGCD(). The decisions are the ones that came after them before.
    local now = GetTime()
    if G.active then
        if G.startedAt == now then return end
        if not G.plain and G.nextRead and now < G.nextRead then
            G.restart = true
            return
        end
        -- (T-432) a plain GCD that is known and still running (not within GCD_SKIP of its end): no read. A
        -- new GCD cannot start before it ends (an off-GCD spell starts none; a queued spell starts its GCD
        -- at the end of this one, and its events come within GCD_SKIP of the end or after it, where the
        -- read below runs). The wake at G.start + G.dur reads again at the end (GCDTick). What the read
        -- would have caught inside the window: a GCD the game changes while it runs (reset or cut), which
        -- the old read saw only as "not the same" and restarted; that shows at the next end now.
        if G.plain and G.start and G.dur and now < G.start + G.dur - GCD_SKIP then return end
    end
    local s = DB().gcd
    if not s.enabled then return end
    BuildGCD()
    local cause = "idle"
    if G.active then
        if not G.plain then cause = "secretStart"
        elseif G.start and G.dur then cause = "window" end
    end
    local active, info = GCDInfo(cause)
    if not active then return end
    if G.active and G.plain and G.start and G.dur and Num(info.startTime) and Num(info.duration)
        and info.startTime == G.start and info.duration == G.dur then
        return      -- the same GCD, already running
    end
    G.startedAt, G.restart, G.mmDur = now, false, nil
    G.active = true
    G.plain = Num(info.startTime) and Num(info.duration)
    -- the one read keeps the plain times for the tick (T-390)
    if G.plain and info.duration > 0 then
        G.start, G.dur = info.startTime, info.duration
    else
        G.start, G.dur = nil, nil
    end
    G.nextRead = GetTime() + GCD_POLL
    if not G.plain then
        local okD, obj = pcall(C_Spell.GetSpellCooldownDuration, GCD_SPELL)
        local T = Enum.StatusBarTimerDirection
        if okD and obj and G.sb.SetTimerDuration then
            pcall(G.sb.SetTimerDuration, G.sb, obj, nil, s.deplete and T.RemainingTime or T.ElapsedTime)
        end
    elseif G.start then
        FeedGCD()       -- T-418: plain times: the game timer from the one read
    end
    G.spark:SetShown(s.spark and s.orientation == "HORIZONTAL")
    ArmGCD()        -- T-429: the wake (no always-on OnUpdate)
    -- (T-449) a fresh plain GCD that is still running: GCDTick would only arm the wake again (done by
    -- FeedGCD / ArmGCD above), and UpdateGCD would repeat what the last one found. When the bar was
    -- brought up to date as wanted (G.synced) and "instant spells only" is off, only Show remains (the
    -- spark was set above). Anything else (secret times, a GCD already over, not synced) runs both as before.
    if G.plain and G.start and G.dur and now - G.start < G.dur and G.synced and not s.instantOnly then
        G.anchor:Show()
        return
    end
    GCDTick()
    CB.UpdateGCD()
end

----------------------------------------------------------------------------
-- Samples for the options preview (T-244)
-- The sample bars are built, laid out and painted by the same code as the real ones
-- (BuildCastObj / LayoutCastObj / DrawMarks / DrawLatency / SetTime / ApplyName,
-- BuildGCDObj / LayoutGCDObj): only plain sample numbers, no game reads, no events, no
-- fade, no driver. A missing setting falls back to NS.DEFAULTS.castbars. Every function is
-- pcall-safe (an error goes to NS.Error; the return is then nil / no change).
--
--   CB.NewCastSample(parent)      -> obj | nil
--       obj.anchor (root frame, child of parent, unnamed, shown), and for hit frames:
--       obj.icon, obj.iconBorder, obj.sb, obj.bg, obj.name, obj.time, obj.lat, obj.border,
--       obj.spark, obj.gcdLine, obj.latency, obj.div
--   CB.StyleCastSample(obj)       -> fullW, fullH, left, top | nil
--       lays obj out from NS.db.castbars.cast; fullW / fullH: the whole drawing including
--       an outside icon; left / top: how far it reaches left of / above obj.anchor
--       (>= 0), so the caller can centre it: anchor TOPLEFT at (boxX + left, boxY - top).
--       Also obj.anchor's own size is W x H of the settings (snapped to pixels).
--   CB.PaintCastSample(obj, frac, kind)    frac 0..1 of a 2.5 s sample cast; kind "cast"
--       (fills) or "channel" (drains, channel colour when channelColorOn).
--       Name "Sample cast" (+ a sample rank when showRank), fixed icon, time text as the
--       real one (totalTime), spark, GCD line at 1.5 s (cast), 4 channel ticks (the last in
--       lastTickColor when lastTick), latency box 0.12 s + "120ms" (latency/latencyText).
--   CB.NewGCDSample(parent)       -> obj | nil    obj.anchor, obj.sb, obj.bg, obj.border, obj.spark
--   CB.StyleGCDSample(obj)        -> W, H | nil   from NS.db.castbars.gcd (orientation incl.
--       VERTICAL_DOWN reverse fill, textures, colours, border)
--   CB.PaintGCDSample(obj, frac)  frac 0..1: the fill (draining when deplete); the spark
--       only when horizontal and s.spark.
----------------------------------------------------------------------------

local SAMPLE_ICON = 136243      -- a fixed icon (Interface\Icons\Trade_Engineering)
local SAMPLE_TOTAL = 2.5

-- the settings of one bar with the defaults behind them
local function SampleSettings(which)
    local s = NS.db and NS.db.castbars and NS.db.castbars[which]
    local d = NS.DEFAULTS and NS.DEFAULTS.castbars and NS.DEFAULTS.castbars[which]
    if not d then return s end
    if not s then return d end
    return setmetatable({}, { __index = function(_, k)
        local v = s[k]
        if v == nil then v = d[k] end
        return v
    end })
end

local function SampleFrac(frac)
    if not Num(frac) then return 0 end
    return math.max(0, math.min(1, frac))
end

local function SampleCall(what, f, ...)
    local r = { pcall(f, ...) }
    if not r[1] then
        if NS.Error then NS.Error(what, r[2]) end
        return nil
    end
    return unpack(r, 2)
end

function CB.NewCastSample(parent)
    local o = {}
    SampleCall("cast sample", BuildCastObj, o, parent, nil, false)
    if not o.anchor then return nil end
    return o
end

function CB.StyleCastSample(o)
    if not (o and o.anchor) then return nil end
    local W, H, minX, maxX, minY, maxY = SampleCall("cast sample style", LayoutCastObj, o, SampleSettings("cast"))
    if not W then return nil end
    return maxX - minX, maxY - minY, math.max(0, -minX), math.max(0, maxY)
end

function CB.PaintCastSample(o, frac, kind)
    if not (o and o.anchor and o.barW) then return end
    SampleCall("cast sample paint", function()
        local s = SampleSettings("cast")
        frac = SampleFrac(frac)
        kind = kind == "channel" and "channel" or "cast"
        local done = frac * SAMPLE_TOTAL
        local left = SAMPLE_TOTAL - done
        o.sb:SetMinMaxValues(0, SAMPLE_TOTAL)
        o.sb:SetValue(kind == "channel" and left or done)
        if kind == "channel" and s.channelColorOn then
            Paint(o.sb, s, unpack(s.channelColor))
        else
            Paint(o.sb, s, BaseRGB(s))
        end
        o.spark:SetShown(s.spark == true)
        o.icon:SetTexture(SAMPLE_ICON)
        local text = "Sample cast"
        if s.showRank then text = text .. " |cffb0b4bc(Rank 2)|r" end
        ApplyName(o, s, text)
        o.time:SetText("")
        SetTime(o, s, left, SAMPLE_TOTAL)
        local d = { plain = true, kind = kind, total = SAMPLE_TOTAL, gcd = 1.5, lag = 0.12 }
        DrawMarks(o, s, d, { 0.2, 0.4, 0.6, 0.8 })
        DrawLatency(o, s, d)
    end)
end

function CB.NewGCDSample(parent)
    local o = {}
    SampleCall("GCD sample", BuildGCDObj, o, parent, nil, false)
    if not o.anchor then return nil end
    return o
end

function CB.StyleGCDSample(o)
    if not (o and o.anchor) then return nil end
    local W, H, vertical = SampleCall("GCD sample style", LayoutGCDObj, o, SampleSettings("gcd"), false)
    if not W then return nil end
    o.vertical = vertical
    return W, H
end

function CB.PaintGCDSample(o, frac)
    if not (o and o.anchor) then return end
    SampleCall("GCD sample paint", function()
        local s = SampleSettings("gcd")
        frac = SampleFrac(frac)
        o.sb:SetMinMaxValues(0, 1)
        o.sb:SetValue(s.deplete and (1 - frac) or frac)
        o.spark:SetShown(s.spark == true and not o.vertical)
    end)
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
CB.repark = repark   -- (T-412) read by Debug/Probe.lua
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

CB.layouts, CB.layoutSkips, CB.layoutLater = 0, 0, false   -- (T-503, T-506) plain fields for /mab perf load

function CB.Layout()
    if not NS.db then return end
    CB.layouts = CB.layouts + 1
    CB.layoutLater = false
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

-- (T-429) SPELL_UPDATE_COOLDOWN and UNIT_SPELLCAST_SUCCEEDED serve only the GCD bar here (both go to
-- CB.StartGCD, which returns at once when the GCD bar is off), so they are registered only while it is
-- enabled. Called from CB.UpdateGCD (every layout and settings change goes through it) and CB.Init.
local gcdEvents = false

-- (T-452) The cast events (14 player events) are registered only while something uses them: the cast bar
-- (it is enabled), or the GCD bar with "instant spells only" (a cast starting or ending changes whether
-- it is wanted). With both off, every start / stop / delayed / channel / empower / sent event was a
-- dispatch that did nothing (CB.Start returns on a disabled cast bar). Called from CB.SyncGCDEvents, i.e.
-- from every layout and settings change (all go through CB.Layout) and from CB.Init: the same frame.
local CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_EMPOWER_START", "UNIT_SPELLCAST_EMPOWER_UPDATE", "UNIT_SPELLCAST_EMPOWER_STOP",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE", "UNIT_SPELLCAST_SENT" }
local castEvents = false
local function SyncCastEvents()
    local db = DB()
    local want = db.cast.enabled == true or (db.gcd.enabled == true and db.gcd.instantOnly == true)
    if want == castEvents then return end
    castEvents = want
    for _, e in ipairs(CAST_EVENTS) do
        if want then pcall(ev.RegisterUnitEvent, ev, e, "player") else ev:UnregisterEvent(e) end
    end
end

function CB.SyncGCDEvents()
    if not NS.db then return end
    SyncCastEvents()
    local want = DB().gcd.enabled == true
    if want == gcdEvents then return end
    gcdEvents = want
    if want then
        NS.CdEvent.On("cast", CB, "OnEvent")        -- (T-471) Core's one SPELL_UPDATE_COOLDOWN dispatcher
        pcall(ev.RegisterUnitEvent, ev, "UNIT_SPELLCAST_SUCCEEDED", "player")
    else
        NS.CdEvent.Off("cast")
        ev:UnregisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    end
end

-- (T-449) one Lua function for the deferred layouts (not CB.Layout itself, see below): no closure per call
local function RunLayout() CB.Layout() end

-- (T-506) the PEW layout, then a cast already in progress is picked up
local function LayoutAndResume()
    CB.Layout()
    if UnitCastingInfo("player") then CB.Start("cast")
    elseif UnitChannelInfo("player") then CB.Start("channel") end
end
-- queued for the next frame by NS.LoadLater (Sources/Container.lua) at a login; CB.layoutLater says one waits
local function LayoutLater(fn)
    if not (NS.LoadLater and NS.LoadLater(fn)) then return false end
    CB.layoutLater = true
    return true
end

-- (T-429) the handler is CB.OnEvent, looked up at each event, so /mab perf can time it (Debug/Probe.lua)
function CB.OnEvent(_, event, unit, castGUID, spellID)
    local e = event
    -- (T-449) the most frequent events first (SPELL_UPDATE_COOLDOWN, SUCCEEDED); the branches are
    -- exclusive, so the order changes nothing else
    if e == "SPELL_UPDATE_COOLDOWN" or e == "UNIT_SPELLCAST_SUCCEEDED" then
        CB.StartGCD()
    elseif e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_DELAYED" then
        CB.Start("cast")
        CB.CastSyncGCD()
    elseif e == "UNIT_SPELLCAST_CHANNEL_START" or e == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
        CB.Start("channel")
        CB.CastSyncGCD()
    elseif e == "UNIT_SPELLCAST_EMPOWER_START" or e == "UNIT_SPELLCAST_EMPOWER_UPDATE" then
        CB.Start("empower")
        CB.CastSyncGCD()
    elseif e == "UNIT_SPELLCAST_STOP" then
        if C.kind == "cast" then CB.Stop(true) end
        CB.CastSyncGCD()
    elseif e == "UNIT_SPELLCAST_CHANNEL_STOP" or e == "UNIT_SPELLCAST_EMPOWER_STOP" then
        if not UnitChannelInfo("player") then CB.Stop(true) end
        CB.CastSyncGCD()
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
    elseif e == "PLAYER_ENTERING_WORLD" then
        -- (T-506) at a login / reload the layout (3.9 ms) and the resume of a cast in progress go to the next frame,
        -- out of the build's tick; anywhere else (a zone-in later, combat) they run at once as before
        if not LayoutLater(LayoutAndResume) then LayoutAndResume() end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if blizzPending then CB.ApplyHideBlizzard() end
    elseif e == "UI_SCALE_CHANGED" or e == "DISPLAY_SIZE_CHANGED" then
        -- a Lua function, not CB.Layout itself: another file hooks CB.Layout (hooksecurefunc
        -- makes it a C function, which C_Timer.After refuses)
        C_Timer.After(0, RunLayout)
    end
end
ev:SetScript("OnEvent", function(...) CB.OnEvent(...) end)

function CB.Init()
    -- the old default place (under the screen centre) becomes the new one
    local p = DB().cast.pos
    if type(p) == "table" and not p.auto and p.point == "CENTER" and (p.x or 0) == 0 and p.y == -250
        and (p.relTo == nil or p.relTo == "UIParent") then
        DB().cast.pos = { auto = true }
    end
    -- (T-452) the cast events and (T-429) SPELL_UPDATE_COOLDOWN / UNIT_SPELLCAST_SUCCEEDED: registered by
    -- what is switched on (SyncCastEvents, the GCD bar's two events)
    CB.SyncGCDEvents()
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
            options = function() NS.OpenOptions("castbars") end,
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
    -- (T-503) the first layout, a frame later. At a login / reload the PLAYER_ENTERING_WORLD handler lays out
    -- before this timer fires (same tick as the build, 4.4 ms in build M's /mab perf load): then this one has
    -- nothing left to do, and any layout since Init (a profile change, a setting) makes it redundant too.
    local atInit = CB.layouts
    C_Timer.After(0, function()
        if CB.layouts == atInit and not CB.layoutLater then
            if not LayoutLater(RunLayout) then CB.Layout() end
        else
            CB.layoutSkips = CB.layoutSkips + 1
        end
    end)
end
