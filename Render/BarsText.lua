-- BarsText: the "text" group display (T-756): each cooldown / item entry is one line, "icon  name  time left", drawn by the same
-- Bar object as a bar or an icon. Bar:StyleText styles it, Bar:UnstyleText gives a pooled bar back to bars / icons.
-- Owner: Stylist (Render). Load: core, after Render\BarsBuild.lua (its StyleNow calls StyleText / UnstyleText), before Features.
-- Must not: write NairodCDMDB, call protected API in combat, compare / compute with / index / format a secret, run a per-frame
-- script (the only repeating work is ONE shared 10 Hz ticker, and only while a line with textWithin > 0 is cooling).
--
-- How a line is drawn (the design is in _scratch/cdtext-architecture.md §2):
--   * the geometry is the bar keys (width, height, spacing, grow), so NS.BarMetrics / D.Layout / Unlock work unchanged
--   * hidden: the fill (its background and spark with it), the border (alpha 0), the pips, the Cooldown widget's swipe
--   * icon: s.showIcon / s.iconSide, a square of the line height less 2 px, in whole pixels
--   * name and time are the bar's own FontStrings (o.name, o.time), so BindText binds the time with no new code; font, size and
--     outline are the bar keys; s.textOrder puts them in order, s.textAlign says where the pair sits; the name is one line,
--     no wrap, cut with "..." at the room left after the time
--   * TRAP (cdRateText on): the number is then drawn by the Cooldown widget (Bar:ShowCountdown), not by o.time. CHOSEN: the widget
--     stays (the same path as bars and icons, so the number follows the spell's rate): it has no swipe, edge or bling already,
--     and it copies o.time's font, colour and anchors whenever the bar is restyled (cdTDirty, set by TickCache after every
--     style), so its number stands exactly where o.time is placed here. Nothing is added to it.
--   * custom text (T-761): between name and time, always in the middle for both orders. cfg.textCustom (the entry's own) else
--     s.textCustom (the group's), colour s.textCustomColor, in its own FontString (self.textMid, made lazily). It is never put
--     into o.name or o.time (a mirrored game string / a live binding); empty = hidden, and the layout is the one without it.
--   * last N seconds (s.textWithin > 0): see "Within" below
-- Pooling: bars are pooled across kinds. StyleText sets every field it uses; Bar:StyleNow calls UnstyleText first when the bar
-- was a text line and is styled as bars / icons / resources, which undoes what StyleText changed (alpha, justification, widths,
-- anchors, name lines, the within ticker).
local _, NS = ...

local D = NS.Display
local BS = D.Shared
local Bar = D.Bar
local issecret = BS.issecret

local DEF_NAME, DEF_TIME = { 1, 1, 1, 1 }, { 1, 0.82, 0, 1 }
local function Color(c, d)
    c = type(c) == "table" and c or d
    return c[1] or d[1], c[2] or d[2], c[3] or d[3], c[4] or d[4]
end

local function SetFontP(fs, path, size, outline)
    if fs:SetFont(path, size, outline) then return end
    if fs:SetFont(STANDARD_TEXT_FONT, size, outline) then return end
    fs:SetFontObject("GameFontHighlightSmall")
end

-- the plain width of a text in the font of fs, measured on a hidden FontString (never by setting text on a real one: a game
-- text may be secret). Cached by font and text.
local meas, measured = nil, {}
local function TextWidth(fs, str)
    local path, size, flags = fs:GetFont()
    if not (path and size) then return 0 end
    local key = path .. "|" .. size .. "|" .. tostring(flags) .. "|" .. str
    local w = measured[key]
    if w then return w end
    if not meas then
        meas = UIParent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        meas:SetAlpha(0)
    end
    if not meas:SetFont(path, size, flags) then return 0 end
    meas:SetText(str)
    w = meas:GetStringWidth()
    if type(w) ~= "number" or w ~= w then return 0 end
    measured[key] = w
    return w
end

----------------------------------------------------------------------------
-- Within: "only the last N seconds"
-- The line (icon, name, time) is alpha 0 until the cooldown has N seconds left. In combat the time left is secret, so nothing is
-- compared: the game evaluates a step curve (1 below N s, 0 from N s) on the cooldown's duration object
-- (LuaDurationObject:EvaluateRemainingDuration, a plain curve argument) and the result goes straight to SetAlpha. Only alpha
-- changes: the slot stays (no layout may depend on a secret). A plain clock (out of combat, plain times) gets the same alpha
-- from a plain compare. A value that cannot be had leaves the line visible. One shared 10 Hz ticker re-evaluates the running
-- lines, made when the first one starts and cancelled when the last one stops (hooks on RunClock / StopClock below).
-- The N seconds are real time left (not divided by the cooldown rate).
----------------------------------------------------------------------------
local curves = {}                                -- N -> the step curve (made once per N)
local function CurveFor(N)
    local c = curves[N]
    if c ~= nil then return c or nil end
    c = false
    local CU = C_CurveUtil
    if CU and CU.CreateCurve then
        local ok, made = pcall(CU.CreateCurve)
        if ok and made then
            if Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step and made.SetType then
                pcall(made.SetType, made, Enum.LuaCurveType.Step)
            end
            if pcall(made.AddPoint, made, 0, 1) and pcall(made.AddPoint, made, N, 0) then c = made end
        end
    end
    curves[N] = c
    return c or nil
end

local function Apply(o, a)
    pcall(o.text.SetAlpha, o.text, a)
    pcall(o.icon.SetAlpha, o.icon, a)
end

local function EvalWithin(o)
    local c, curve = o.clock, o.withinCurve
    if not (c and curve) then return end
    local a = 1                                  -- (fail open: a line we cannot judge stays visible)
    local kind = c.kind
    if kind == "object" then
        local obj = c.obj
        if obj ~= nil and not issecret(obj) then
            local ok, r = pcall(obj.EvaluateRemainingDuration, obj, curve)
            if ok and (issecret(r) or type(r) == "number") then a = r end
        end
    else
        local left
        local now = GetTime()
        if kind == "times" and type(c.expires) == "number" then
            left = c.expires - now
        elseif type(c.start) == "number" and type(c.length) == "number" then
            left = c.length - (now - c.start)
        end
        if left then a = left < o.withinN and 1 or 0 end
    end
    Apply(o, a)
end

local lines, nLines, ticker = {}, 0, nil
local function WithinTick()
    for i = nLines, 1, -1 do
        local o = lines[i]
        if o.clock and o.f:IsShown() then EvalWithin(o) end
    end
end
local function JoinWithin(o)
    if not o.withinIdx then
        nLines = nLines + 1
        lines[nLines] = o
        o.withinIdx = nLines
        if not ticker then ticker = C_Timer.NewTicker(0.1, WithinTick) end
    end
    EvalWithin(o)
end
local function LeaveWithin(o)
    local idx = o.withinIdx
    if idx then
        local last = lines[nLines]
        lines[idx] = last
        last.withinIdx = idx
        lines[nLines] = nil
        nLines = nLines - 1
        o.withinIdx = nil
        if nLines == 0 and ticker then
            ticker:Cancel()
            ticker = nil
        end
    end
    Apply(o, 1)
end

local function SetWithin(o, N)
    local curve = N > 0 and CurveFor(N) or nil
    o.withinN = curve and N or nil
    o.withinCurve = curve
    if curve and o.clock then JoinWithin(o) else LeaveWithin(o) end
end

-- a cooldown clock starts or is replaced / stops: only a line with a within curve cares (one field read for every other bar)
hooksecurefunc(Bar, "RunClock", function(self) if self.withinCurve then JoinWithin(self) end end)
hooksecurefunc(Bar, "StopClock", function(self) if self.withinIdx then LeaveWithin(self) end end)

----------------------------------------------------------------------------
-- Bar:StyleText
----------------------------------------------------------------------------
function Bar:StyleText(s)
    local f = self.f
    self.textStyled = true
    self.stkWrap = false
    local W, h, _, _, px = NS.BarMetrics(s, f)
    -- what a line does not draw
    self:HidePips()
    self.fill:Hide()
    self.spark:Hide()
    self.border:SetAlpha(0)
    if self.div then self.div:Hide() end
    self.cd:SetAlpha(0)
    self.swipeOn = false
    self.stk:Hide()
    self.name:SetAlpha(1)
    self.time:SetAlpha(1)

    local parent = f:GetParent()
    f:SetSize(W, h)
    if parent then f:SetFrameLevel(parent:GetFrameLevel() + 1) end
    self.fill:SetFrameLevel(f:GetFrameLevel() + 1)
    self.text:SetFrameLevel(f:GetFrameLevel() + 3)

    -- the icon: a square of the line height less 2 px, at the chosen side, whole pixels
    local gap = NS.SnapPx(4, px, px)
    local left = s.iconSide ~= "RIGHT"
    local span = 0
    self.icon:ClearAllPoints()
    if s.showIcon then
        local isz = NS.SnapPx(math.max(px, h - 2 * px), px, px)
        self.icon:SetSize(isz, isz)
        self.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        self.icon:SetPoint(left and "LEFT" or "RIGHT", f, left and "LEFT" or "RIGHT", 0, 0)
        self.icon:Show()
        span = isz + gap
    else
        self.icon:Hide()
    end

    -- fonts and colours
    local font = NS.Media.Fetch("font", s.font)
    local outline = (s.outline ~= "") and s.outline or nil
    local size = NS.FontSize(s, "text")
    SetFontP(self.name, font, size, outline)
    SetFontP(self.time, font, size, outline)
    self.name:SetTextColor(Color(s.textNameColor, DEF_NAME))
    self.time:SetTextColor(Color(s.textTimeColor, DEF_TIME))
    self.name:SetShown(s.showName ~= false)
    self.time:SetShown(s.showTime ~= false)
    self.name:SetWordWrap(false)
    self.name:SetMaxLines(1)

    -- the room: the line without the icon; the name gets what the time (a fixed box: the widest number, or "Ready") leaves
    local xl, xr = left and span or 0, left and 0 or span
    local RW = math.max(px, W - span)
    local timeW = TextWidth(self.time, "88:88")
    if s.textReady == true then timeW = math.max(timeW, TextWidth(self.time, "Ready")) end
    timeW = math.ceil(timeW) + px
    local cfg = self.cfg
    -- the custom text between name and time (T-761): the entry's own when it has one, else the group's. A plain string of ours;
    -- it is measured on its own text only (never with the name or the time), and drawn by its own FontString (self.textMid).
    local midStr = cfg and cfg.textCustom
    if type(midStr) ~= "string" or midStr == "" then midStr = s.textCustom end
    if type(midStr) ~= "string" then midStr = "" end
    local mid = self.textMid
    local midW = 0
    if midStr ~= "" then
        if not mid then
            mid = self.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            self.textMid = mid
        end
        SetFontP(mid, font, size, outline)
        mid:SetTextColor(Color(s.textCustomColor, DEF_NAME))
        mid:SetWordWrap(false)
        mid:SetMaxLines(1)
        mid:SetText(midStr)
        midW = math.min(math.ceil(TextWidth(mid, midStr)) + px, math.max(4 * px, math.floor(RW / 2)))
    elseif mid then
        mid:SetText("")
        mid:Hide()
        mid:ClearAllPoints()
    end
    local midGap = midW > 0 and (midW + gap) or 0   -- (what the mid text takes from the line: its width and one more gap)
    local roomName = math.max(4 * px, RW - timeW - gap - midGap)
    local order = s.textOrder == "TIME_NAME" and "TIME_NAME" or "NAME_TIME"
    local A, B = self.name, self.time
    if order == "TIME_NAME" then A, B = self.time, self.name end
    local nameIsA = A == self.name
    self.name:ClearAllPoints()
    self.time:ClearAllPoints()
    self.name:SetWidth(0)
    self.time:SetWidth(0)
    self.nameRoom = nil                          -- (set below when the name takes only its text's width: Bar:FitName)
    local align = s.textAlign == "CENTER" and "CENTER" or (s.textAlign == "RIGHT" and "RIGHT" or "LEFT")
    if midW > 0 then
        mid:ClearAllPoints()
        mid:SetWidth(midW)
        mid:Show()
    end
    if align == "LEFT" then
        A:SetPoint("LEFT", f, "LEFT", xl, 0)
        if midW > 0 then
            mid:SetPoint("LEFT", A, "RIGHT", gap, 0)
            mid:SetJustifyH("LEFT")
            B:SetPoint("LEFT", mid, "RIGHT", gap, 0)
        else
            B:SetPoint("LEFT", A, "RIGHT", gap, 0)
        end
        A:SetJustifyH("LEFT")
        B:SetJustifyH("LEFT")
        if nameIsA then self.nameRoom = roomName else self.name:SetWidth(roomName) end
    elseif align == "RIGHT" then
        B:SetPoint("RIGHT", f, "RIGHT", -xr, 0)
        if midW > 0 then
            mid:SetPoint("RIGHT", B, "LEFT", -gap, 0)
            mid:SetJustifyH("RIGHT")
            A:SetPoint("RIGHT", mid, "LEFT", -gap, 0)
        else
            A:SetPoint("RIGHT", B, "LEFT", -gap, 0)
        end
        A:SetJustifyH("RIGHT")
        B:SetJustifyH("RIGHT")
        if nameIsA then self.name:SetWidth(roomName) else self.nameRoom = roomName end
    else
        local cx = NS.SnapPx((xl - xr) / 2, px)
        if midW > 0 then
            -- the mid text sits at the middle of the room: the first ends one gap before it, the second starts one gap after it
            mid:SetPoint("CENTER", f, "CENTER", cx, 0)
            mid:SetJustifyH("CENTER")
            A:SetPoint("RIGHT", mid, "LEFT", -gap, 0)
            B:SetPoint("LEFT", mid, "RIGHT", gap, 0)
            self.name:SetWidth(math.max(4 * px, NS.SnapPx((RW - midW - 2 * gap) / 2, px)))
        else
            -- the pair meets at the middle of the room: the first ends there, the second starts there
            local gh = NS.SnapPx(gap / 2, px, px)
            A:SetPoint("RIGHT", f, "CENTER", cx - gh, 0)
            B:SetPoint("LEFT", f, "CENTER", cx + gh, 0)
            self.name:SetWidth(math.max(4 * px, NS.SnapPx((RW - gap) / 2, px)))
        end
        A:SetJustifyH("RIGHT")
        B:SetJustifyH("LEFT")
    end

    if cfg and cfg.label and cfg.label ~= "" then
        self.name:SetText(cfg.label)
    elseif self.ownName then
        self.name:SetText(self.ownName)
    end
    self:FitName()
    if self.ready then
        if self.textBound then self:UnbindText() end
        self.time:SetText(s.textReady == true and "Ready" or "")
    end
    -- the last N seconds (0 = the whole cooldown)
    SetWithin(self, tonumber(s.textWithin) or 0)
    self.icon:SetDesaturated(false)
    self:ApplyGrey()
end

-- A bar that was a text line is going to be styled as bars, icons or resources: put back what StyleText changed. Those styles set
-- the rest themselves (sizes, textures, text layout, the fill, the stack count).
function Bar:UnstyleText()
    self.textStyled = nil
    LeaveWithin(self)
    self.withinN, self.withinCurve = nil, nil
    self.nameRoom = nil
    self.border:SetAlpha(1)
    self.name:SetMaxLines(0)
    self.name:SetWordWrap(false)
    self.name:SetWidth(0)
    self.time:SetWidth(0)
    if self.textMid then
        self.textMid:SetText("")
        self.textMid:Hide()
        self.textMid:ClearAllPoints()
    end
    self.name:SetJustifyH("LEFT")
    self.time:SetJustifyH("RIGHT")
    self.name:SetAlpha(1)
    self.time:SetAlpha(1)
    self.name:ClearAllPoints()
    self.time:ClearAllPoints()
    self.icon:ClearAllPoints()
    self.icon:SetAlpha(1)
    self.text:SetAlpha(1)
    self.cdTDirty = true                         -- the countdown widget takes the restyled anchors again
end
