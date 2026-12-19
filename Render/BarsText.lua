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
    if w > 0 then measured[key] = w end          -- (T-767: a 0 is not kept: the next restyle measures again)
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
-- The group's row count (T-767): restyle the group's lines once after NS.TextTall changed
----------------------------------------------------------------------------
local pendingRestyle, regenFrame = {}, nil
local function RestyleGroup(gid, s)
    if NS.StyleOf(gid) ~= s then return end
    local G = D.groups[gid]
    if G and G.anchor then
        local W, H = NS.BarMetrics(s, G.anchor)
        G.anchor:SetSize(W, H)
    end
    for _, o in ipairs(D.objs) do
        if o.gid == gid and o.textStyled then o:Style() end
    end
    D.Layout()
end
local function QueueRestyle(gid, s)
    if pendingRestyle[gid] then return end
    pendingRestyle[gid] = s
    local function Run()
        local st = pendingRestyle[gid]
        pendingRestyle[gid] = nil
        if st then RestyleGroup(gid, st) end
    end
    if InCombatLockdown() then
        -- no layout work in combat: after it
        if not regenFrame then
            regenFrame = CreateFrame("Frame")
            regenFrame:SetScript("OnEvent", function(fr)
                fr:UnregisterEvent("PLAYER_REGEN_ENABLED")
                for g, st in pairs(pendingRestyle) do
                    pendingRestyle[g] = nil
                    RestyleGroup(g, st)
                end
            end)
        end
        regenFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    else
        C_Timer.After(0, Run)
    end
end

----------------------------------------------------------------------------
-- The name's width and the centred block (T-765)
-- Bar:FitName (Render/BarsBuild.lua) calls Bar:FitTextName for a text line whenever the name's text is set (bind, rebind, restyle).
-- The name takes its text's width up to nameRoom (what the line leaves after the icon, the custom text, the time and the gaps),
-- so nothing is cut while everything fits and only the name is shortened (ellipsis) when it does not. No OnUpdate, no polling.
----------------------------------------------------------------------------
-- CENTER: icon (at its side), name / time in order, the custom text between: one block, centred on the line, chained left to
-- right. Every part has a plain width of ours (the name's fitted width, the custom text's, the time's fixed box, the icon's
-- size); nothing here reads a live game text. A hidden part keeps an anchor (o.time must always be anchored: the cooldown
-- widget copies its anchors) and takes no room.
function Bar:PlaceCenter(nameW)
    local t, f = self.tl, self.f
    local order = {}
    local A, B = self.name, self.time
    if not t.nameIsA then A, B = self.time, self.name end
    local aW, bW = nameW, t.timeW
    local aShown, bShown = t.showName, t.showTime
    if not t.nameIsA then aW, bW, aShown, bShown = t.timeW, nameW, t.showTime, t.showName end
    if t.showIcon and t.left then order[#order + 1] = { self.icon, t.isz, true } end
    order[#order + 1] = { A, aW, aShown }
    if t.midW > 0 then order[#order + 1] = { t.mid, t.midW, true } end
    order[#order + 1] = { B, bW, bShown }
    if t.showIcon and not t.left then order[#order + 1] = { self.icon, t.isz, true } end
    local total, n = 0, 0
    for _, it in ipairs(order) do
        if it[3] then
            total = total + it[2] + (n > 0 and t.gap or 0)
            n = n + 1
        end
    end
    local x0 = math.max(0, NS.SnapPx((t.W - total) / 2, t.px))
    local prev
    for _, it in ipairs(order) do
        local o = it[1]
        o:ClearAllPoints()
        if not prev then
            o:SetPoint("LEFT", f, "LEFT", x0, t.yo or 0)
        else
            o:SetPoint("LEFT", prev, "RIGHT", it[3] and t.gap or 0, 0)
        end
        if it[3] then prev = o end
    end
end

-- does any loaded line of this group need a second row? Then the group is tall (NS.TextTall); a change restyles the group once.
-- A preview bar reads the flag but never sets it.
function Bar:UpdateTall(s, tall)
    if self.preview or s ~= NS.StyleOf(self.gid) then return end
    local want = false
    for _, o in ipairs(D.objs) do
        if o.gid == self.gid and o.textStyled and o.loaded and o.tlNeed then want = true break end
    end
    if want ~= tall then
        NS.TextTall[s] = want or nil
        QueueRestyle(self.gid, s)
    end
end

----------------------------------------------------------------------------
-- Flowing wrap (T-769): a line that does not fit on one row wraps like a sentence onto a second row.
-- Units in display order: the name's words, the custom text's words, the time box (NAME_TIME); the time box, the custom words,
-- the name's words (TIME_NAME). The time box is one unit (the real o.time, a fixed width), never split. Row 1 (the room after
-- the icon) is filled greedily; the rest goes on row 2, which has the same width. If row 2 cannot hold the rest, the last text
-- segment that is too long gets the game's own "..." (a fixed width on a one-line FontString) and the time stays whole.
-- Only our own plain strings are split, measured and joined: the name, the custom text. Name words and custom words are separate
-- FontStrings (self.flowFS, at most two per row), so each keeps its own colour; the time is never touched.
----------------------------------------------------------------------------
function Bar:HideFlow()
    local fs = self.flowFS
    if fs then
        for i = 1, #fs do
            fs[i]:SetText("")
            fs[i]:Hide()
            fs[i]:ClearAllPoints()
        end
    end
    if self.flowM then
        self.flowM:SetText("")
        self.flowM:Hide()
    end
end

local function Words(str, into, k)
    if type(str) ~= "string" or issecret(str) then return end
    for w in str:gmatch("%S+") do into[#into + 1] = { k = k, w = w } end
end

-- returns true when the line was placed
function Bar:PlaceFlow(s, p)
    local f, gap, px, RW, timeW = self.f, p.gap, p.px, p.RW, p.timeW
    local showName, showTime = s.showName ~= false, s.showTime ~= false
    local units = {}
    local names, mids = {}, {}
    if showName then Words(p.nameStr, names, "n") end
    Words(p.midStr, mids, "m")
    local timeU = showTime and { { k = "t" } } or {}
    local seq = p.nameIsA and { names, mids, timeU } or { timeU, mids, names }
    for _, part in ipairs(seq) do
        for _, u in ipairs(part) do units[#units + 1] = u end
    end
    if #units == 0 then return false end
    -- the measuring FontString: ours, anchored, in the line's font (not the shared hidden one)
    local M = self.flowM
    if not M then
        M = self.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        self.flowM = M
    end
    M:ClearAllPoints()
    M:SetPoint("LEFT", f, "LEFT", 0, 0)
    M:SetAlpha(0)
    M:SetWordWrap(false)
    M:SetMaxLines(1)
    M:SetWidth(0)
    M:Show()
    local cache, failed = {}, false
    local function KindSize(k) return k == "m" and p.midSize or p.nameSize end
    local function Mw(str, k)
        local key = k .. "|" .. str
        local w = cache[key]
        if w then return w end
        SetFontP(M, p.font, KindSize(k), p.outline)      -- (T-776: the name and the custom text may have their own sizes)
        M:SetText(str)
        local r = M.GetUnboundedStringWidth and M:GetUnboundedStringWidth() or M:GetStringWidth()
        if issecret(r) or type(r) ~= "number" or r ~= r or r <= 0 then failed = true return 0 end
        w = math.ceil(r) + 1
        cache[key] = w
        return w
    end
    local function SegW(seg)
        if seg.k == "t" then return timeW end
        local w = Mw(table.concat(seg.words, " "), seg.k)
        if seg.cut and w > seg.limit then return seg.limit end
        return w
    end
    local function RowW(row, upto)
        local total, n = 0, 0
        for i = 1, upto or #row do
            total = total + SegW(row[i])
            n = n + 1
        end
        return total + (n > 1 and (n - 1) * gap or 0)
    end
    local function Push(row, u)
        local last = row[#row]
        if u.k ~= "t" and last and last.k == u.k and not last.cut then
            last.words[#last.words + 1] = u.w
            return true
        end
        row[#row + 1] = u.k == "t" and { k = "t" } or { k = u.k, words = { u.w } }
        return false
    end
    local function Undo(row, merged)
        if merged then
            local last = row[#row]
            last.words[#last.words] = nil
        else
            row[#row] = nil
        end
    end
    local function TimeAhead(i)
        for j = i + 1, #units do
            if units[j].k == "t" then return true end
        end
        return false
    end
    local rows, r, truncated = { {}, {} }, 1, false
    for i, u in ipairs(units) do
        if u.k == "t" or not truncated then
            local function Lim(rowNo)
                if rowNo == 2 and u.k ~= "t" and TimeAhead(i) then return RW - timeW - gap end
                return RW
            end
            local merged = Push(rows[r], u)
            local lim = Lim(r)
            if RowW(rows[r]) > lim and r == 1 and #rows[1] == 1 and u.k ~= "t" then
                -- one word wider than the whole row: cut it with "..." on its row, the next words start row 2
                local seg = rows[1][1]
                seg.cut, seg.limit = true, math.max(4 * px, lim)
                r = 2
            elseif RowW(rows[r]) > lim then
                Undo(rows[r], merged)
                if r == 1 then
                    r = 2
                    lim = Lim(2)
                    merged = Push(rows[2], u)
                    if RowW(rows[2]) <= lim then lim = nil else Undo(rows[2], merged) end
                end
                if lim ~= nil and r == 2 then
                    if u.k == "t" then
                        Push(rows[2], u)             -- (the time stays whole whatever happens)
                    else
                        -- the rest of this kind goes in one segment, as long as the room left: the game cuts it with "..."
                        truncated = true
                        local row = rows[2]
                        local last = row[#row]
                        local seg
                        if last and last.k == u.k and not last.cut then
                            seg = last
                        else
                            seg = { k = u.k, words = {} }
                            row[#row + 1] = seg
                        end
                        for j = i, #units do
                            if units[j].k == u.k then seg.words[#seg.words + 1] = units[j].w end
                        end
                        seg.cut = true
                        local before = RowW(row, #row - 1)
                        seg.limit = math.max(4 * px, lim - before - (#row > 1 and gap or 0))
                    end
                end
            end
        end
    end
    if failed then
        self:HideFlow()
        return false
    end
    -- place the rows: the same width as the line's room, in the line's alignment
    local used = 0
    self.name:Hide()
    self.name:ClearAllPoints()
    self.name:SetPoint("LEFT", f, "LEFT", 0, 0)
    if self.textMid then self.textMid:Hide() end
    self.flowFS = self.flowFS or {}
    local fsList = self.flowFS
    local ncol = { Color(s.textNameColor, DEF_NAME) }
    local mcol = { Color(s.textCustomColor, DEF_NAME) }
    for rowNo = 1, 2 do
        local row = rows[rowNo]
        local y = rowNo == 1 and p.yo or -p.yo
        local total = RowW(row)
        local x
        if p.align == "RIGHT" then
            x = p.W - p.xr - total
        elseif p.align == "CENTER" then
            x = p.xl + (RW - total) / 2
        else
            x = p.xl
        end
        x = NS.SnapPx(math.max(0, x), px)
        for _, seg in ipairs(row) do
            local w = SegW(seg)
            if seg.k == "t" then
                self.time:ClearAllPoints()
                self.time:SetPoint("LEFT", f, "LEFT", x, y)
                self.time:SetWidth(timeW)
                self.time:SetJustifyH(p.nameIsA and "LEFT" or "RIGHT")
            else
                used = used + 1
                local fs = fsList[used]
                if not fs then
                    fs = self.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                    fsList[used] = fs
                end
                SetFontP(fs, p.font, KindSize(seg.k), p.outline)
                fs:SetWordWrap(false)
                fs:SetMaxLines(1)
                fs:SetJustifyH("LEFT")
                local col = seg.k == "n" and ncol or mcol
                fs:SetTextColor(col[1], col[2], col[3], col[4])
                fs:SetWidth(w)
                fs:SetText(table.concat(seg.words, " "))
                fs:ClearAllPoints()
                fs:SetPoint("LEFT", f, "LEFT", x, y)
                fs:Show()
            end
            x = x + w + gap
        end
    end
    for i = used + 1, #fsList do
        fsList[i]:SetText("")
        fsList[i]:Hide()
        fsList[i]:ClearAllPoints()
    end
    M:SetText("")
    M:Hide()
    if not showTime then
        self.time:ClearAllPoints()
        self.time:SetPoint("LEFT", f, "LEFT", 0, p.yo)
    end
    return true
end

function Bar:FitTextName()
    local t, room = self.tl, self.nameRoom
    if not (t and room) then return end
    local fs = self.name
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
    local nameW = room
    local plain = not issecret(w) and type(w) == "number" and w == w and w > 0
    if plain then nameW = math.min(room, math.ceil(w) + 1) end
    -- (T-767 / T-769) below / above: the name's text arrived or changed after the layout (Bind sets it after styling), or could not
    -- be measured then: lay the line out again from the current plain name. Once per layout record (t.lateFit), deferred one frame
    -- and never in combat, so nothing recurses; a measured name that is still the one the layout used does nothing.
    if self.cfg and t.rowMode and t.showName and not t.lateFit then
        local cur = fs:GetText()
        local changed = type(cur) == "string" and not issecret(cur) and cur ~= (t.nameStr or "")
        if changed or (plain and t.nameNat == nil and (self.tlLateN or 0) < 1) then
            t.lateFit = true
            self.tlLateN = (self.tlLateN or 0) + 1
            C_Timer.After(0, function()
                if self.textStyled and self.tl == t and not InCombatLockdown() then self:Style() end
            end)
        end
    end
    if t.flow then return end                    -- (T-769) the flow draws the name's words itself; self.name only holds the text
    fs:SetWidth(nameW)
    if t.align == "CENTER" then self:PlaceCenter(t.showName and nameW or 0) end
end

----------------------------------------------------------------------------
-- Bar:StyleText
----------------------------------------------------------------------------
function Bar:StyleText(s)
    local f = self.f
    self.textStyled = true
    self.stkWrap = false
    local W, hAll, _, _, px = NS.BarMetrics(s, f)
    -- (T-767) tall: some line of the group puts its custom text on a second row, so every line is two rows high (NS.TextTall,
    -- read by NS.BarMetrics: the stacking, the group box and Unlock all follow). h is one row.
    local tall = s.display == "text" and NS.TextTall[s] == true
    local h = tall and hAll / 2 or hAll
    local overflow = s.textOverflow == "SHORTEN" and "SHORTEN" or (s.textOverflow == "ABOVE" and "ABOVE" or "BELOW")
    local yo = tall and (overflow == "ABOVE" and -h / 2 or h / 2) or 0     -- (where the main row's middle is, from the line's middle)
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
    f:SetSize(W, hAll)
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
        self.icon:SetPoint(left and "LEFT" or "RIGHT", f, left and "LEFT" or "RIGHT", 0, yo)
        self.icon:Show()
        span = isz + gap
    else
        self.icon:Hide()
    end

    -- fonts and colours
    local font = NS.Media.Fetch("font", s.font)
    local outline = (s.outline ~= "") and s.outline or nil
    local size = NS.FontSize(s, "text")
    -- (T-776) the name has a size of its own (nameSize; none = the time's), and so has the custom text (textCustomSize; none = the name's)
    local nameSize = NS.NameSize(s, "bars")
    local midSize = tonumber(s.textCustomSize) or nameSize
    SetFontP(self.name, font, nameSize, outline)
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
    -- (T-767) the name's text is set before the layout, so its width is known here (Bind sets the same text again afterwards:
    -- it styles first). Plain strings of ours: the label, the aura button's own name, the entry's name.
    local nameStr = cfg and cfg.label
    if type(nameStr) ~= "string" or nameStr == "" then nameStr = self.ownName end
    if (type(nameStr) ~= "string" or nameStr == "") and cfg then nameStr = cfg.name end
    local nameNat
    if type(nameStr) == "string" and not issecret(nameStr) and nameStr ~= "" then
        self.name:SetText(nameStr)
        local nw = self.name.GetUnboundedStringWidth and self.name:GetUnboundedStringWidth() or self.name:GetStringWidth()
        if not issecret(nw) and type(nw) == "number" and nw == nw and nw > 0 then nameNat = math.ceil(nw) + 1 end
    else
        nameStr = nil
        if cfg then self.name:SetText("") end     -- (no stale text of a pooled bar: FitTextName compares the text with nameStr)
    end
    -- the custom text between name and time (T-761): the entry's own when it has one, else the group's. A plain string of ours;
    -- it is measured on its own text only (never with the name or the time), and drawn by its own FontString (self.textMid).
    local midStr = cfg and cfg.textCustom
    if type(midStr) ~= "string" or midStr == "" then midStr = s.textCustom end
    if type(midStr) ~= "string" then midStr = "" end
    local mid = self.textMid
    local midW = 0
    local extra = false                          -- (T-767) the custom text is on its own row (below / above)
    local need = false                           -- this line does not fit on one row, and the group says "put it on a row"
    local unknown = false
    local midNat                                 -- (the custom text's measured width, nil when it could not be measured)
    if midStr ~= "" then
        if not mid then
            mid = self.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            self.textMid = mid
        end
        SetFontP(mid, font, midSize, outline)
        mid:SetTextColor(Color(s.textCustomColor, DEF_NAME))
        mid:SetWordWrap(false)
        mid:SetMaxLines(1)
        mid:SetWidth(0)
        mid:SetText(midStr)
        -- (T-767) the custom text is a plain string of ours: measured on this very FontString, in its own font and scale (the
        -- shared hidden one used to cache a bad first width, so the text got "..." with room to spare)
        local w = mid.GetUnboundedStringWidth and mid:GetUnboundedStringWidth() or mid:GetStringWidth()
        local natural
        if not issecret(w) and type(w) == "number" and w == w and w > 0 then
            natural = math.ceil(w) + 1
        else
            unknown = true
        end
        midNat = natural
        -- one row: at most what is left after the time, the gaps and a minimum name
        local timeBox = s.showTime ~= false and timeW or 0
        local minName = s.showName ~= false and NS.SnapPx(30, px, px) or 0
        local avail = math.max(4 * px, RW - timeBox - 2 * gap - minName)
        if overflow ~= "SHORTEN" and natural and nameNat and s.showName ~= false then
            -- below / above: the second row is used as soon as the one row would cut the name OR the custom text
            local nameTerm = nameNat + gap
            local timeTerm = timeW + gap            -- (the name's room always leaves the time's box: roomName below)
            if natural + nameTerm + timeTerm <= RW then
                midW = natural
            else
                midW = avail
                need = true
                if tall then extra = true end
            end
        elseif natural and natural <= avail then
            midW = natural
        else
            midW = avail                         -- (shortened: the name is at its minimum, then this gets "...")
            if natural and overflow ~= "SHORTEN" then
                need = true
                if tall then extra = true end
            end
        end
        -- (T-769) extra = the line wraps like a sentence onto a second row (Bar:PlaceFlow below); midW stays the shortened
        -- width as the fallback when the flow cannot be measured
    elseif mid then
        mid:SetText("")
        mid:Hide()
        mid:ClearAllPoints()
    end
    -- (T-769) no custom text: a name too long for its row (with the time box) wraps the same way, so all the text shows
    if midStr == "" and overflow ~= "SHORTEN" and nameNat and s.showName ~= false and nameNat + gap + timeW > RW then
        need = true
        if tall then extra = true end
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
    if mid then mid:ClearAllPoints() end
    if midW > 0 then
        mid:SetWidth(midW)
        mid:Show()
    end
    -- what Bar:FitTextName needs when the name's text changes (the name takes its text's width up to nameRoom, nothing is cut
    -- while it fits; in CENTER the whole block is placed again from the name's width)
    self.nameRoom = roomName
    self.tl = { W = W, px = px, gap = gap, left = left, showIcon = s.showIcon and true or false,
        isz = s.showIcon and (span - gap) or 0, timeW = timeW, midW = midW, mid = mid, nameIsA = nameIsA,
        showName = s.showName ~= false, showTime = s.showTime ~= false, align = align, yo = yo,
        s = s, tall = tall, rowMode = overflow ~= "SHORTEN", nameNat = nameNat, midNat = midNat, nameStr = nameStr }
    local flowed = extra and self:PlaceFlow(s, { W = W, px = px, gap = gap, xl = xl, xr = xr, RW = RW, yo = yo, timeW = timeW,
        align = align, nameIsA = nameIsA, left = left, font = font, nameSize = nameSize, midSize = midSize, outline = outline,
        nameStr = nameStr, midStr = midStr })
    if not flowed then self:HideFlow() end
    if flowed then
        self.tl.flow, self.tl.midW = true, 0
    elseif align == "LEFT" then
        A:SetPoint("LEFT", f, "LEFT", xl, yo)
        if midW > 0 then
            mid:SetPoint("LEFT", A, "RIGHT", gap, 0)
            mid:SetJustifyH("LEFT")
            B:SetPoint("LEFT", mid, "RIGHT", gap, 0)
        else
            B:SetPoint("LEFT", A, "RIGHT", gap, 0)
        end
        A:SetJustifyH("LEFT")
        B:SetJustifyH("LEFT")
    elseif align == "RIGHT" then
        B:SetPoint("RIGHT", f, "RIGHT", -xr, yo)
        if midW > 0 then
            mid:SetPoint("RIGHT", B, "LEFT", -gap, 0)
            mid:SetJustifyH("RIGHT")
            A:SetPoint("RIGHT", mid, "LEFT", -gap, 0)
        else
            A:SetPoint("RIGHT", B, "LEFT", -gap, 0)
        end
        A:SetJustifyH("RIGHT")
        B:SetJustifyH("RIGHT")
    else
        -- CENTER: icon, A, custom text, B are one block centred in the line (Bar:PlaceCenter, at the end of Bar:FitTextName).
        -- The time keeps its fixed box so the block does not move as the digits change.
        self.time:SetWidth(timeW)
        self.time:SetJustifyH(nameIsA and "LEFT" or "RIGHT")
        self.name:SetJustifyH("LEFT")
        if midW > 0 then mid:SetJustifyH("CENTER") end
    end
    -- (T-767) the group is two rows high while any of its lines needs a second row (NS.TextTall); a change restyles the group
    -- once (not per frame). A preview bar reads the flag but never sets it.
    self.tlNeed = need
    if nameNat then self.tlLateN = nil end
    self:UpdateTall(s, tall)
    -- the text could not be measured yet (a font that is not ready): one more style on the next frame, never a loop
    if unknown and not self.tlRetried then
        self.tlRetried = true
        local tl = self.tl
        C_Timer.After(0.2, function()
            if self.textStyled and self.tl == tl and not InCombatLockdown() then self:Style() end
        end)
    elseif not unknown then
        self.tlRetried = nil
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
    self.tl, self.tlNeed, self.tlRetried, self.tlLateN = nil, nil, nil, nil
    self:HideFlow()
    self.name:Show()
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
