-- The Dominion of Argus bar: its geometry and count text (shared with the options preview), build, layout and update.
-- Owner: Tracker (Features/). Load: core, after Features\Resources.lua (takes that file's helpers when it loads).
-- Must not: read a unit or aura value (every number comes from Features/Dominion.lua, plain), write saved settings.
-- (T-610) Moved out of Features/Resources.lua unchanged. Loaded for every class, unlike the Res_* class files: a group
-- anchored to res:dominion and the options sample build this bar for any class (Dominion.lua loads for warlocks only).
-- Resources calls it through R.Shared (RS, filled at the end of this file), only from R.Layout, unlock and samples.
local ADDON, NS = ...

local R = NS.Resources
local RS = R.Shared
local RP = R.ClassResParts()
local DB, GREY, WHITE, SetFont, TextOffset = RP.DB, RP.GREY, RP.WHITE, RP.SetFont, RP.TextOffset
local Anchor, Bordered, StyleBordered = RP.Anchor, RP.Bordered, RP.StyleBordered
local IsOn = R.IsOn

-- The geometry of the Dominion of Argus bar, shared by the bar and the preview.
-- Pure: no db reads, works on any frame f (its pixel size). W, H: width and the
-- height of the SEGMENTS (UI units); gap, border: in pixels as NS.SegmentRow takes
-- them; timerH: the portal strip's height in pixels, border included.
-- Returns ONE table, all sizes in UI units and whole screen pixels:
--   px            one screen pixel
--   W             the row's (and so the bar's) width
--   H             the TOTAL height: rowH + 1 px + timerH
--   segs, segH, top, shared   as NS.SegmentRow (the five segments)
--   rowH          the height of the segment row (its border included)
--   timerY        distance of the strip's top from the top of the bar
--   timerH        the strip's height, border included; never less than
--                 2 border + 2 px, so 2 px of fill stay inside the border
-- display (last argument): "timer" is the one-bar display: segs = {}, rowH = 0,
-- timerY = 0 and timerH = H = the height H given (whole pixels, at least
-- 2 border + 2 px); the width is the same. Anything else is "demons", as above.
function R.DominionRow(f, W, H, gap, timerH, border, display)
    local px, Wp, rowH, segs, segH, top, shared =
        NS.SegmentRow(f, W, H, NS.Dominion and NS.Dominion.CFG.max or 5, gap, border)
    local b = math.max(0, math.floor(border + 0.5))
    if display == "timer" then
        local hp = math.max(2 * b + 2, math.floor(H / px + 0.5)) * px
        return { px = px, W = Wp, H = hp, segs = {}, segH = 0, top = 0,
            shared = shared, rowH = 0, timerY = 0, timerH = hp }
    end
    local tp = math.max(2 * b + 2, math.floor((timerH or 0) + 0.5))
    local timerY = rowH + px
    return { px = px, W = Wp, H = timerY + tp * px, segs = segs, segH = segH, top = top,
        shared = shared, rowH = rowH, timerY = timerY, timerH = tp * px }
end

-- The text at the right end of the Dominion of Argus bar, shared with the
-- preview. Pure. cfg: the dominion settings (display, count); active: demons out;
-- total: demons summoned since the Tyrant; sure: false adds "?". Returns a string:
--   count "both"     "2 / 5" (active / summoned), nothing while both are 0
--   count "active"   "2", nothing while none is out
--   count "summoned" "5", nothing while total is 0
--   count "none"     "" always (also no "?")
--   an unknown count is "both"; display "timer" always acts as "summoned"
--   (also whatever count says)
-- Not sure: "?" at the end ("2 / 5?"), a lone "?" when there is nothing to show.
function R.DominionText(cfg, active, total, sure)
    local mode = cfg and cfg.count
    if cfg and cfg.display == "timer" then
        mode = "summoned"
    elseif mode ~= "both" and mode ~= "active" and mode ~= "summoned" and mode ~= "none" then
        mode = "both"
    end
    if mode == "none" then return "" end
    active, total = active or 0, total or 0
    local s
    if mode == "active" then
        if active > 0 then s = tostring(active) end
    elseif mode == "summoned" then
        if total > 0 then s = tostring(total) end
    elseif active > 0 or total > 0 then
        s = active .. " / " .. total
    end
    if not s then return sure and "" or "?" end
    return sure and s or (s .. "?")
end

-- The Dominion of Argus bar: five bordered segments in a row (as the class
-- resource), one per demon; the count sits on a holder above them. Under them is
-- the portal's strip, bordered like a segment, with its timer inside. In the
-- "timer" display the strip is the whole bar (seconds left on the left, the
-- summoned number on the right) and the segments are hidden.
local function BuildDominionOn(F, real)
    if F.segs then return F end
    F.segs, F.durs = {}, {}
    -- shown by R.Layout only when on: a frame built because a group is anchored to
    -- it (unlock Resolve) must stay hidden
    if real then F.anchor:Hide() end
    for i = 1, NS.Dominion and NS.Dominion.CFG.max or 5 do F.segs[i] = Bordered(F.anchor) end
    F.strip = Bordered(F.anchor)
    F.portal = F.strip.sb
    F.portal:SetMinMaxValues(0, 1)
    F.portal:SetValue(0)
    -- the count sits on the segments only (LayoutDominion sizes the holder to them)
    F.holder = CreateFrame("Frame", nil, F.anchor)
    F.holder:SetFrameLevel(F.anchor:GetFrameLevel() + 10)
    F.text = F.holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetFont(F.text, DB(), DB().fontSize)
    F.timeText = F.holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetFont(F.timeText, DB(), DB().fontSize)
    F.timeText:Hide()
    return F
end

local function BuildDominion() return BuildDominionOn(Anchor("dominion"), true) end

-- The Dominion of Argus bar (the numbers come from Dominion.lua, all plain; it
-- calls this once for each change, nothing runs per frame). Each demon's segment
-- drains by itself: a duration object made from our own plain start time and
-- length runs the StatusBar (SetTimerDuration, RemainingTime), one object per
-- segment, reused. The first to leave is on the left. After the 1st cast of a
-- pair the next empty segment is half filled in a dim colour. A thin line along
-- the bottom drains with the portal. Not sure: grey segments, "?" after the count.
local DIM = 0.45
local function RunTimer(sb, dur, start, len)
    local I, T = Enum.StatusBarInterpolation, Enum.StatusBarTimerDirection
    dur:SetTimeFromStart(start, len)
    sb:SetTimerDuration(dur, I and I.Immediate, T and T.RemainingTime)
end

local function StopTimer(sb)
    if sb.ClearTimerDuration then pcall(sb.ClearTimerDuration, sb) end
end

-- The "timer" display's seconds left: our own plain clock, 10 times a second, and
-- only while the portal is open AND that display is on AND the bar is shown. The
-- ticker stops itself on the first tick that finds any of them gone, and every
-- way out (UpdateDominion, the layout) stops it at once.
local function StopDominionTick(F)
    if F and F.tick then
        F.tick:Cancel()
        F.tick = nil
    end
end

local function DominionSeconds(F)
    if not NS.Dominion then return false end
    local v = NS.Dominion.Get()
    if not v.portalStart then
        F.timeText:SetText("")
        return false
    end
    local left = v.portalStart + v.portalLen - GetTime()
    -- (T-516) formatted by the FontString (the same "%.1f" text): no Lua string per tick
    F.timeText:SetFormattedText("%.1f", left > 0 and left or 0)
    return true
end

-- (T-516) the tick's body, made once (it was a new closure on every tick, 10 a second): F is passed to pcall
local function DominionTickBody(F)
    local cfg = DB() and DB().dominion
    if not (cfg and cfg.display == "timer" and F.anchor:IsShown()) then return false end
    return DominionSeconds(F)
end

local function DominionTickOn(F)
    if F.tick then return end
    F.tick = C_Timer.NewTicker(0.1, function()
        local ok, keep = pcall(DominionTickBody, F)
        if not ok then
            if NS.Error then NS.Error("Dominion seconds", keep) end
            keep = false
        end
        if not keep then StopDominionTick(F) end
    end)
end

function R.UpdateDominion()
    local F = R.frames.dominion
    if not (F and F.segs and F.holder) then return end
    if not F.anchor:IsShown() then
        StopDominionTick(F)
        return
    end
    if not NS.Dominion then return end
    local cfg = DB().dominion
    local v = NS.Dominion.Get()
    local timerOnly = cfg.display == "timer"
    local c = v.sure and cfg.color or GREY
    local n = v.number
    local a = c[4] or 1
    for i, seg in ipairs(F.segs) do
        local sb = seg.sb
        if timerOnly then
            -- no segments in this display: nothing left running in them
            if seg.timedStart then
                StopTimer(sb)
                seg.timedStart = nil
            end
        elseif i <= n then
            local d = v.demons[i]
            sb:SetStatusBarColor(c[1], c[2], c[3], a)
            if seg.timedStart ~= d.start then
                sb:SetMinMaxValues(0, 1)
                local dur = F.durs[i]
                if not dur and C_DurationUtil and C_DurationUtil.CreateDuration then
                    dur = C_DurationUtil.CreateDuration()
                    F.durs[i] = dur
                end
                if not (dur and pcall(RunTimer, sb, dur, d.start, d.len)) then sb:SetValue(1) end
                seg.timedStart = d.start
            end
        else
            if seg.timedStart then
                StopTimer(sb)
                seg.timedStart = nil
            end
            sb:SetMinMaxValues(0, 1)
            if i == n + 1 and v.pair == 1 then
                sb:SetStatusBarColor(c[1], c[2], c[3], a * DIM)
                sb:SetValue(0.5)
            else
                sb:SetValue(0)
            end
        end
    end
    -- the portal
    local P = F.portal
    if v.portalStart then
        P:SetStatusBarColor(unpack(cfg.colorTimer))
        if F.portalStart ~= v.portalStart then
            P:SetMinMaxValues(0, 1)
            local dur = F.portalDur
            if not dur and C_DurationUtil and C_DurationUtil.CreateDuration then
                dur = C_DurationUtil.CreateDuration()
                F.portalDur = dur
            end
            if not (dur and pcall(RunTimer, P, dur, v.portalStart, v.portalLen)) then P:SetValue(1) end
            F.portalStart = v.portalStart
        end
    else
        -- no portal: the strip stays, empty
        if F.portalStart then
            StopTimer(P)
            F.portalStart = nil
        end
        P:SetValue(0)
    end
    -- the count on the right end (R.DominionText: nothing at 0, "?" when not sure)
    F.text:SetText(R.DominionText(cfg, n, v.total, v.sure))
    -- the seconds left on the left (the timer display), ticking while a portal is open
    if timerOnly and v.portalStart then
        DominionSeconds(F)
        DominionTickOn(F)
    else
        StopDominionTick(F)
        F.timeText:SetText("")
    end
end

-- The Dominion of Argus bar's row of segments, as the class resource lays it out:
-- whole pixels, gap respected, the border like there (gap 0: one border round the row).
-- on the object F (the real bar's, or the options sample's) at the size cw x ch (the
-- segments' width and height of the settings); returns the geometry (R.DominionRow's table)
local function LayoutDominionOn(F, s, cw, ch)
    local c = s.dominion
    local n = #F.segs
    local bp = s.border and s.borderSize or 0
    local timerOnly = c.display == "timer"
    local g = R.DominionRow(F.anchor, cw, ch, c.gap or 3, c.timerHeight or 4, bp, c.display)
    local px, W, segs, segH, top, shared = g.px, g.W, g.segs, g.segH, g.top, g.shared
    F.anchor:SetSize(W, g.H)
    if not F.rowBorder then
        F.rowBorder = NS.Outline(F.anchor)
        F.rowBorder:SetTexture(WHITE)
    end
    -- the shared border goes round the segments only, not the strip
    F.rowBorder:ClearAllPoints()
    F.rowBorder:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", 0, 0)
    F.rowBorder:SetSize(W, g.rowH)
    F.holder:ClearAllPoints()
    F.holder:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", 0, 0)
    F.holder:SetSize(W, timerOnly and g.timerH or g.rowH)
    local bpx = math.floor(bp + 0.5) * px
    F.rowBorder:SetThickness(bpx)
    F.rowBorder:SetShown(shared and bp > 0 and not timerOnly)
    F.rowBorder:SetVertexColor(unpack(s.borderColor))
    local own = shared and 0 or bpx
    for i = 1, n do
        local seg = F.segs[i]
        if timerOnly then
            -- no segments in this display
            StopTimer(seg.sb)
            seg.timedStart = nil
            seg:Hide()
        else
            StyleBordered(seg, s, segs[i].w, segH, own, "dominion")
            if shared and bpx > 0 then
                seg.border:ClearAllPoints()
                seg.border:SetPoint("TOPLEFT", -bpx, bpx)
                seg.border:SetPoint("BOTTOMRIGHT", bpx, -bpx)
                seg.border:SetThickness(bpx)
                seg.border:Show()
            end
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", segs[i].x, -top)
            seg:Show()
            seg.timedStart = nil          -- restyled: the timers are fed again
        end
    end
    -- the portal's strip under the segments: as wide as the bar, a segment's look
    -- (its own border even at gap 0), the bar's texture with colorTimer inside
    StyleBordered(F.strip, s, W, g.timerH, bpx, "dominion")
    F.strip:ClearAllPoints()
    F.strip:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", 0, -g.timerY)
    F.strip:Show()
    F.portalStart = nil
    -- the bar's own text offsets (T-250; missing = 0) move both texts
    local tdx, tdy = TextOffset(c)
    SetFont(F.text, s, s.fontSize)
    F.text:ClearAllPoints()
    F.text:SetPoint("RIGHT", F.holder, "RIGHT", -4 + tdx, tdy)
    SetFont(F.timeText, s, s.fontSize)
    F.timeText:ClearAllPoints()
    F.timeText:SetPoint("LEFT", F.holder, "LEFT", 4 + tdx, tdy)
    F.timeText:SetShown(timerOnly)
    return g
end

local function LayoutDominion(s, show)
    local c = s.dominion
    local F = R.frames.dominion
    if not IsOn("dominion") then
        if F then
            StopDominionTick(F)
            F.anchor:Hide()
        end
        return
    end
    F = BuildDominion()
    LayoutDominionOn(F, s, c.width, c.height)
    -- the seconds come back through the update that follows the layout
    StopDominionTick(F)
    F.timeText:SetText("")
    F.anchor:SetShown(show)
end

-- (T-610) what Resources.lua calls (R.Layout, the unlock anchor) and hands to the options sample (R.SampleParts)
RS.BuildDominion, RS.BuildDominionOn = BuildDominion, BuildDominionOn
RS.LayoutDominion, RS.LayoutDominionOn = LayoutDominion, LayoutDominionOn
RS.DIM = DIM
