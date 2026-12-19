-- Bars: our bar frames and the groups they sit in; a bar is fed by one source (Sources/*) through the Feed* methods.
-- Owner: Stylist (Render). Load: core, after Sources\Talents.lua.
-- Must not: write NairodCDMDB, call protected API in combat, compare / compute with / index a secret, or pass one to a SecretArguments-refusing setter.
-- A group has its own anchor (moved with a mover while unlocked), position and look; its bars stack from the anchor,
-- then the game's aura containers for that group. Anything fed may be secret: secrets only go to widget setters
-- (inside pcall where the game may refuse them) and are never compared.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Talents.lua") end    -- (T-505) per-file load mark

local D = {}
NS.Display = D
-- (T-620) the helpers Render/BarsBuild.lua (loaded right after this file) reuses: filled at the end of this file,
-- read there once at load. Not S: `local function S` below is the style lookup.
local BS = {}
D.Shared = BS

local WHITE = "Interface\\Buttons\\WHITE8X8"
local SPARK = "Interface\\CastingBar\\UI-CastingBar-Spark"
local issecret = issecretvalue or function() return false end
local function Readable(v) return not issecret(v) end

D.objs = {}     -- our bars, in list order
D.pool = {}
D.preview = false
D.groups = {}   -- group id -> { anchor, mover, label }

-- the look a bar (or a set of container widgets) uses: its group's
-- a preview bar may be shown as bars or icons whatever its group is (styleOverride)
local function S(o) return o.styleOverride or NS.StyleOf(o.gid) end
local function Icons(o) return S(o).display == "icons" end

----------------------------------------------------------------------------
-- Bar object
----------------------------------------------------------------------------

local Bar = {}
Bar.__index = Bar
D.Bar = Bar     -- (T-401) the class table: /ncdm perf start times Bar.Tick through it (Debug/Probe.lua)

-- the format for our own time texts ("blizzard" falls back to whole seconds)
local function TimeFmt(s)
    local f = s.timeFormat
    if f == "dec0" or f == "dec1" or f == "mmss" or f == "mmss1" or f == "short" then return f end
    return "dec0"
end

-- every bar formats its own time text now (the copied Cooldown Manager bars,
-- which used the game's own text, are gone); kept as a function for its callers
local function OwnTimeText()
    return true
end

-- (T-405) a fill the game drives (SetTimerDuration) keeps running over SetValue / SetMinMaxValues until the
-- timer is cleared: every plain write to the fill clears it first
local function ClearTimer(fill)
    if type(fill.ClearTimerDuration) == "function" then pcall(fill.ClearTimerDuration, fill) end
end

local function ShowFull(fill)
    ClearTimer(fill)
    fill:SetMinMaxValues(0, 1)
    fill:SetValue(1)
end

-- (T-405) A plain timer (start and length are plain numbers, checked by the feed) run by the game: one
-- duration object per bar, made once and set again from the plain start and length, then
-- SetTimerDuration on the fill, so Bar:Tick moves nothing per frame. remaining = the fill drains
-- (RemainingTime), else it fills up (ElapsedTime). Returns false when the game refuses it (no
-- C_DurationUtil, SetTimerDuration or setter): the feed then falls back to Bar:Tick's per-frame SetValue.
local function PlainFill(self, remaining, start, length)
    local DU, fill = C_DurationUtil, self.fill
    if not (DU and DU.CreateDuration and type(fill.SetTimerDuration) == "function") then return false end
    local d = self.plainDur
    if not d then
        d = DU.CreateDuration()
        self.plainDur = d
    end
    if type(d.SetTimeFromStart) ~= "function" or not pcall(d.SetTimeFromStart, d, start, length) then
        NS.Miss("bar timer")
        return false
    end
    local I, T = Enum.StatusBarInterpolation, Enum.StatusBarTimerDirection
    local ok = pcall(fill.SetTimerDuration, fill, d, I and I.Immediate, T and (remaining and T.RemainingTime or T.ElapsedTime))
    if ok then self.timerOn = true else NS.Miss("bar timer") end
    return ok
end

-- Does an ordinary bar (not a resource bar, not shown by the game's aura container) take a slot, if it is
-- `active`? The one rule D.Layout shows bars by, and Bar:SetActive asks the same to see whether a flip of
-- `active` can change anything (T-388).
local function IdleShow(o, s, active)
    -- (T-756) a text line is only there while it is active (cooling, or ready with textReady), whatever hideIdle says
    return o.loaded and (D.preview or active or o.alwaysShow or not (s.hideIdle or s.display == "text")) and true or false
end

function Bar:SetActive(on)
    if self.active == on then return end
    self.active = on
    local s = S(self)
    self.spark:SetShown(on and s.spark and not Icons(self))
    -- options-window preview bars live outside the display's layout. A bar
    -- starting or ending changes who takes a slot, never where a group sits
    -- (a group's box follows its loaded bars), so the light layout is enough,
    -- and only when the flip can change who is shown: a resource bar or a bar
    -- the game's aura container shows does not depend on `active`.
    if self.preview or self.resource or self.viaContainer then return end
    if IdleShow(self, s, true) ~= IdleShow(self, s, false) then D.Layout(true) end
end

-- the clock drives the time text (and the fill for plain times) each frame
-- T-334: no garbage per call. The bar owns one clock table (its fields are written, never a
-- new table) and one OnUpdate closure (made once, set again only after StopClock took it off).
-- RunClock is the allocation-free form; StartClock(clock) copies a table the caller made.
-- (T-408) One shared driver frame ticks every running bar (no OnUpdate script per bar). `running` is the
-- list (swap-removed, never a new table per frame); a bar's nextWork is the GetTime() from which Bar:Tick has
-- something to do (its plain end, its next text write, or every frame while its fill is moved in Lua), and
-- driverNext the earliest of them all, so a frame where nothing is due costs one GetTime and one compare.
-- Everything here is plain numbers; a secret time is only ever handed to the FontString inside Bar:Tick.
local HUGE = math.huge

-- (T-417) Seconds until the text of a PLAIN remaining time v (> 0) can change, for the format in use
-- (the same rules as NS.TimeString in Core/Data.lua): tenths change every 0.1 s; whole seconds show
-- ceil(v), so they change when v drops to the next whole number below; m:ss (60 s and over) shows floor(v),
-- so it changes when v drops under floor(v). A small margin keeps the write just past the boundary.
local function TextStep(fmt, v)
    if not (v and v > 0) or fmt == "dec1" or (fmt == "mmss1" and v < 10) then return 0.1 end
    local f
    if fmt == "short" and v >= 120 then
        -- (T-664) whole minutes / hours, rounded up: the text changes when v drops to the next lower multiple
        local u = v >= 3600 and 3600 or 60
        return v - u * (math.ceil(v / u) - 1) + 0.01
    end
    if (fmt == "mmss" or fmt == "mmss1" or fmt == "short") and v >= 60 then
        f = v - math.floor(v)
    else
        f = v - math.ceil(v) + 1
    end
    return f + 0.01
end
local running, nRun, driverNext = {}, 0, 0
function D.RunningBars() return nRun end         -- (T-411: /ncdm perf counts the running bars)
local driver = CreateFrame("Frame")
D.barDriver = driver                             -- (T-411: /ncdm perf reads whether its OnUpdate is on)
-- (T-469) The driver sleeps between due times. driverOn: its OnUpdate is set. When a walk finds that no
-- bar needs a frame before driverNext (every nextWork is a plain future time: a game-filled bar, an object
-- clock, a text step), the OnUpdate comes off and one wake (NS.NewWake, a C_Timer) is armed at driverNext;
-- it walks at the first frame at or after that time, the frame the OnUpdate's `now >= driverNext` would
-- have picked (a whole-second text may so land one frame off). A bar that needs frames (a Lua-filled one:
-- nextWork 0 every walk) keeps driverNext at 0, so the OnUpdate stays. Everything that lowers driverNext
-- (RunClock, TickCache, JoinDriver) calls WakeDriver, which puts the OnUpdate back and drops the wake.
-- Only our own plain numbers are compared here (GetTime, nextWork, driverNext).
local SLEEP_MIN = 0.05                           -- (a shorter gap isn't worth a timer)
local driverOn, driverWake = false, nil
local DriverTick
local function WakeDriver()
    if not driverOn and nRun > 0 then
        driverOn = true
        driver:SetScript("OnUpdate", DriverTick)
    end
    if driverWake and driverWake.due then driverWake:Stop() end
end

local function Walk(now)
    driverNext = HUGE
    local m = HUGE
    -- backwards: a Tick that idles its bar (StopClock) swaps the last one into its slot, which was done already
    for i = nRun, 1, -1 do
        local o = running[i]
        if o then
            if now >= o.nextWork then o:Tick() end
            local nw = o.nextWork
            if o.runIdx and nw < m then m = nw end
        end
    end
    if driverNext == HUGE then driverNext = m end    -- (0 if a bar was fed or styled meanwhile: walk again)
    -- nothing due for a while: sleep (HUGE: nothing at all until a feed or restyle wakes the driver)
    if nRun > 0 and driverNext > now + SLEEP_MIN then
        driverOn = false
        driver:SetScript("OnUpdate", nil)
        if driverNext < HUGE then
            if not driverWake then driverWake = NS.NewWake("bar driver", D.DriverWake) end
            driverWake:At(driverNext)
        end
    elseif not driverOn and nRun > 0 then
        driverOn = true                          -- (a walk from the wake that finds work due again: back to the OnUpdate)
        driver:SetScript("OnUpdate", DriverTick)
    end
end

function DriverTick()
    local now = GetTime()
    if now < driverNext then return end
    Walk(now)
end

-- the wake's function (fn(now)): walk when due; a call a hair early arms again for driverNext
function D.DriverWake(now)
    if driverOn or nRun == 0 then return end         -- (woken or emptied meanwhile: the OnUpdate / nothing owns it)
    if now >= driverNext then
        Walk(now)
    elseif driverNext < HUGE then
        driverWake:At(driverNext)
    end
end

-- (T-439) The game draws the time text of a duration-object clock: one C_DurationUtil text binding per bar,
-- on its time FontString, with our NS.TimeFormatter. textBound is a plain flag of ours (never read back
-- from the game): true only while an object clock runs with the text shown. Nothing secret goes to a
-- binding setter: the duration object, a formatter, a number and our own true / false.
-- Every plain write to self.time calls UnbindText first (the binding would write over it).
function Bar:UnbindText()
    if self.textBound then
        self.textBound = false
        if self.textWidget then
            -- (T-551) the Cooldown widget drew it (Bar:ShowCountdown): cleared, its numbers go
            self.textWidget = false
            local w = self.cdT
            if w then pcall(w.Clear, w) end
            return
        end
        self.bindMod = nil                       -- (T-489) the next bind applies the modifier again
        pcall(self.textBind.SetEnabled, self.textBind, false)
    end
end

-- (T-551) The cooldown countdown as the action button draws it: a text-only Cooldown widget (no swipe, edge or
-- bling), made once per bar, fed the cooldown's duration object (a secret one goes straight to the widget, which the
-- game allows for untainted callers) and showing its number through our NS.TimeFormatter. The widget counts real
-- left ÷ modRate, what the button shows. Its countdown FontString is given the look of self.time (font, size,
-- outline, colour, shadow, anchors, justify) whenever a restyle marked cdTDirty, so only the number's source changes.
local function SyncCountdown(self, w)
    self.cdTDirty = false
    local fs = w:GetCountdownFontString()
    local t = self.time
    local path, size, flags = t:GetFont()
    if path and size then fs:SetFont(path, size, flags) end
    local r, g, b, a = t:GetTextColor()
    if r then fs:SetTextColor(r, g, b, a) end
    local sr, sg, sb, sa = t:GetShadowColor()
    local sx, sy = t:GetShadowOffset()
    if sr then fs:SetShadowColor(sr, sg, sb, sa) end
    if sx then fs:SetShadowOffset(sx, sy) end
    fs:SetJustifyH(t:GetJustifyH())
    fs:ClearAllPoints()
    for i = 1, t:GetNumPoints() do
        local p, rel, rp, x, y = t:GetPoint(i)
        fs:SetPoint(p, rel, rp, x, y)
    end
    w:SetFrameLevel(self.text:GetFrameLevel() + 1)
end

function Bar:ShowCountdown(obj)
    local w = self.cdT
    if w == nil then
        w = false
        local ok, made = pcall(CreateFrame, "Cooldown", nil, self.text, "CooldownFrameTemplate")
        if not ok then NS.Error("bars countdown frame", made) end
        if ok and made then
            w = made
            w:SetAllPoints(self.text)
            w:SetDrawSwipe(false)
            w:SetDrawEdge(false)
            w:SetDrawBling(false)
            w:SetHideCountdownNumbers(false)
            pcall(w.SetMinimumCountdownDuration, w, 0)
            self.cdTDirty = true
        end
        self.cdT = w
    end
    if not w then return false end
    local fmt = self.tFmt
    if self.cdTFmt ~= fmt then
        local f = NS.TimeFormatter(fmt)
        if not f or not pcall(w.SetCountdownFormatter, w, f) then return false end
        self.cdTFmt = fmt
    end
    if self.cdTDirty ~= false then
        local okS, errS = pcall(SyncCountdown, self, w)
        if not okS then
            NS.Error("bars countdown sync", errS)
            return false
        end
    end
    if not pcall(w.SetCooldownFromDurationObject, w, obj) then return false end
    self.time:SetText("")                        -- the widget's number is the time; ours stays empty
    if not self.textBound then
        self.textBound, self.textWidget = true, true
        self.textMode = "cooldown widget (real left / modRate)"
    end
    self.bindN, self.bindAt = (self.bindN or 0) + 1, GetTime()
    return true
end

-- (T-481) "Cooldown time follows the cooldown rate" (profile option cdRateText, default on): the shown time is
-- the real time left ÷ the spell's modRate, as on the action button. The fill and the swipe stay on real time.
local function RateOn()
    local db = NS.db
    return not (db and db.cdRateText == false)
end
D.RateOn = RateOn


function Bar:BindText(obj)
    if not self.tShow or self.hideOwnCooldown or not (issecret(obj) or obj ~= nil) then
        self:UnbindText()
        return false
    end
    -- (T-551) A cooldown whose shown time follows the rate (the option on, the rate not known to be 1) is drawn by a
    -- Cooldown widget fed the same object (Bar:ShowCountdown): the action button's own mechanism, whose number is real
    -- left ÷ modRate. No time modifier of the text binding gives that number (BaseTime = length ÷ modRate − elapsed,
    -- 10 s high at the real end), so BaseTime is not used for cooldown text.
    -- A cooldown with a plain rate other than 1 and plain times (c.lua) is written by Bar:Tick: left ÷ rate.
    local c = self.clock
    local rateOn = c ~= nil and c.cdFeed == true and RateOn()
    local wantW = rateOn and c.widget == true
    if rateOn and c.lua == true then
        self:UnbindText()
        return false
    end
    if self.textBound and (self.textWidget == true) ~= wantW then self:UnbindText() end
    if wantW and self:ShowCountdown(obj) then return true end
    local b = self.textBind
    if b == nil then
        b = false
        local CU = C_DurationUtil
        if CU and CU.CreateDurationTextBinding then
            local ok, nb = pcall(CU.CreateDurationTextBinding)
            if ok and nb and pcall(nb.SetFontString, nb, self.time) then
                pcall(nb.SetZeroDurationText, nb, "")
                pcall(nb.SetExpiredText, nb, "")
                b = nb
                -- (T-489) asked once per binding: can it take a time modifier (and is RealTime there)
                local E = Enum and Enum.DurationTimeModifier
                self.bindCanMod = type(nb.SetTimeModifier) == "function" and E ~= nil and E.RealTime ~= nil
            end
        end
        self.textBind = b                        -- (false: no binding API here, the plain path stays)
    end
    if not b then return false end
    local fmt = self.tFmt
    if self.bindFmt ~= fmt then
        local f = NS.TimeFormatter(fmt)
        if not f or not pcall(b.SetFormatter, b, f) then
            self.bindFmt = nil
            self:UnbindText()
            return false
        end
        pcall(b.SetUpdateInterval, b, (fmt == "dec1" or fmt == "mmss1") and 0.1 or 0.25)
        self.bindFmt = fmt
    end
    -- (T-483) the game's own object always, in real time (T-551: never BaseTime). (T-489) the modifier is set
    -- only when it differs from the one applied (bindMod, like bindFmt); SetDuration is set on every feed (a new
    -- object each time); SetEnabled only when not enabled yet.
    local mode, mod = "real", nil
    if self.bindCanMod then mod = Enum.DurationTimeModifier.RealTime end
    if wantW then mode = "real (cooldown widget refused)" end
    if mod ~= nil and self.bindMod ~= mod and pcall(b.SetTimeModifier, b, mod) then self.bindMod = mod end
    -- (T-548) the fight recorder (Sources/Cooldowns.lua, read by /ncdm debug): plain counters of ours, never reset here
    if self.textMode ~= mode then self.modeChg, self.modeAt = (self.modeChg or 0) + 1, GetTime() end
    self.textMode = mode
    if not pcall(b.SetDuration, b, obj) then
        self:UnbindText()
        return false
    end
    self.bindN, self.bindAt = (self.bindN or 0) + 1, GetTime()          -- (T-548) a new object handed to the text binding
    if not self.textBound then
        if not pcall(b.SetEnabled, b, true) then return false end
        self.textBound = true
    end
    return true
end

-- (T-483) rate: the PLAIN cooldown rate (modRate) a plain clock's text follows, or nil (= 1). cdFeed: a
-- cooldown feed (FeedCooldown), see below. Other feeds pass neither.
function Bar:RunClock(kind, obj, start, length, ends, expires, rate, cdFeed)
    if self.tFmt == nil then self:TickCache() end
    local c = self.clockT
    if not c then
        c = {}
        self.clockT = c
    end
    c.kind, c.obj, c.start, c.length, c.ends, c.expires = kind, obj, start, length, ends, expires
    c.rate = rate
    -- (T-551) cdFeed: nil (not a cooldown), "bind" (the text binding, real time: rate 1), "lua" (a plain rate ≠ 1 with
    -- plain times: Bar:Tick writes left ÷ rate) or "widget" (a secret rate or times: the Cooldown widget draws it)
    c.cdFeed = cdFeed ~= nil and cdFeed ~= false
    c.widget, c.lua = cdFeed == "widget", cdFeed == "lua"
    self.clock = c
    self.textNext = 0                            -- a new clock writes its text on the first frame (Bar:Tick)
    self.nextWork, driverNext = 0, 0
    WakeDriver()                                 -- (T-469) a fed bar needs the next frame
    -- a duration object: the game writes the time text (a re-feed replaces the object); anything else
    -- is ours, so the binding is off first
    if kind == "object" then
        self:BindText(obj)
    elseif self.textBound then
        self:UnbindText()
    end
    -- a replaced cooldown shows no text of its own: cleared once here, Bar:Tick never writes it
    if self.hideOwnCooldown then
        if self.textBound then self:UnbindText() end
        self.time:SetText("")
    end
    self:JoinDriver()
end

function Bar:StartClock(clock)
    self:RunClock(clock.kind, clock.obj, clock.start, clock.length, clock.ends, clock.expires)
end

function Bar:StopClock()
    self.clock = nil
    if self.textBound then self:UnbindText() end
    self.cdOn = nil                            -- (T-416) FeedIdle / FeedReady / FeedRange / Release: the next cooldown feed applies everything
    self:LeaveDriver()
end

-- (T-442) off the driver's list, nothing else: the clock, the text binding and cdOn stay (StopClock
-- would unbind the game-drawn text and drop the clock). For a bar with nothing left to tick
-- (nextWork HUGE); RunClock (a feed) and TickCache (a restyle) put it back with Bar:JoinDriver.
function Bar:LeaveDriver()
    if self.tickSet then
        local i, last = self.runIdx, running[nRun]
        running[i] = last                        -- (swap-remove: the last bar takes the slot)
        last.runIdx = i
        running[nRun] = nil
        nRun = nRun - 1
        self.runIdx, self.tickSet = nil, false
        if nRun == 0 then
            driverOn = false
            driver:SetScript("OnUpdate", nil)
            if driverWake and driverWake.due then driverWake:Stop() end   -- (T-469) an empty list: no OnUpdate and no wake
        end
    end
end

function Bar:JoinDriver()
    if not self.tickSet then
        nRun = nRun + 1
        running[nRun] = self
        self.runIdx = nRun
        self.tickSet = true
        driverNext = 0                           -- (T-469) a bar joined: the driver walks next frame
    end
    WakeDriver()
end

-- (T-548) textPath changes are counted (pathChg) and stamped (pathAt) for the fight recorder; a plain string compare
local function SetPath(self, v)
    if self.textPath ~= v then
        self.textPath, self.pathChg, self.pathAt = v, (self.pathChg or 0) + 1, GetTime()
    end
end

function Bar:Tick()
    local c = self.clock
    if not c then return end
    if self.tFmt == nil then self:TickCache() end
    -- (T-396) the style is cached (TickCache) and the text is written about every 0.1 s: GetTime and plain
    -- fields only, so a secret time never reaches the throttle. replace (hideOwnCooldown): the spell's
    -- cooldown time is not written (cleared once by RunClock; the debuff's own time shows on the overlay)
    local now = GetTime()
    local showText = self.tShow and not self.hideOwnCooldown
    local due = showText and now >= self.textNext
    local kind = c.kind
    local k = c.rate                             -- (T-481) a plain number > 0 or nil; the option can turn it off
    if not (k and RateOn()) then k = 1 end
    if self.textBound then
        if kind == "object" and showText then
            -- (T-439) the game draws this text: nothing written here. Only an ending clock (a summon) is
            -- watched, when its time is readable (as before: a secret one just runs on)
            SetPath(self, "duration object (game text)")
            if c.ends then
                local ok, left = pcall(c.obj.GetRemainingDuration, c.obj)
                if (ok and Readable(left) and type(left) == "number" and left <= 0)
                    -- (T-440) the object refused or has no value: the plain stand-in ends it, as the plain path did
                    or (not (ok and (issecret(left) or left ~= nil)) and c.start and c.length and c.length - (now - c.start) <= 0) then
                    self.nextWork = HUGE
                    self:FeedIdle()
                    self:LeaveDriver()           -- (T-442: FeedIdle returns early on an inactive bar)
                    return
                end
                self.nextWork = now + 0.25
            else
                self.nextWork = HUGE
                self:LeaveDriver()               -- (T-442: the game draws it all; a feed or restyle joins again)
            end
            return
        end
        self:UnbindText()                        -- (not an object clock / text hidden: the plain path below writes)
    end
    if due then
        -- (T-417) the next write is when the shown text can change: a plain clock knows its remaining time
        -- (c.expires, or c.length - (now - c.start): plain, stored by the feeds), so a whole-second text is
        -- written once per second. An object clock sets its own below, once it has read its time.
        if kind == "times" then
            self.textNext = now + TextStep(self.tFmt, c.expires - now)
        elseif kind == "elapsed" then
            -- (T-483) the shown time is left / k (the action button's number): it changes every k real seconds
            self.textNext = now + TextStep(self.tFmt, (c.length - (now - c.start)) / k) * k
        else
            self.textNext = now + 0.1
        end
    end
    -- (T-408) when this bar needs the driver again: a plain end (c.expires, or c.start + c.length, stored
    -- plain by the feeds) and the next text write, or every frame while Lua moves its fill
    local nw
    if kind == "object" then
        nw = showText and self.textNext or HUGE
    else
        nw = kind == "times" and c.expires or (c.start + c.length)
        if not self.fillGame then
            nw = 0
        elseif showText and self.textNext < nw then
            nw = self.textNext
        end
    end
    self.nextWork = nw
    if nw == HUGE and kind == "object" then self:LeaveDriver() end    -- (T-442: text hidden, the game runs the fill)
    if kind == "times" then
        -- (plain expiry: its end is checked when due; the fill is the game's (fillGame, T-405), else moved here)
        local left = c.expires - now
        if left <= 0 then
            self.nextWork = HUGE                 -- (FeedIdle may leave the clock on: nothing more to do until a feed)
            self:FeedIdle()
            self:LeaveDriver()
            return
        end
        if not self.fillGame then self.fill:SetValue(left) end
        if due then NS.SetTimeText(self.time, self.tFmt, left) end
    elseif c.kind == "elapsed" then
        local done = now - c.start
        if done >= c.length then
            if not self.fillGame then self.fill:SetValue(c.length) end
            if showText then self.time:SetText("") end
            self.nextWork = HUGE                 -- (the clock stays, as before: nothing more to do until a feed)
            self:LeaveDriver()                   -- (T-442: off the list, the clock stays)
            return
        end
        if not self.fillGame then self.fill:SetValue(done) end
        if due then NS.SetTimeText(self.time, self.tFmt, (c.length - done) / k) end
    elseif c.kind == "object" and due then
        -- (T-489) RealTime explicitly: `lv = left / k` below needs real seconds whatever the default is
        -- (T-551) never BaseTime: a cooldown with a plain rate ≠ 1 is written here as real left ÷ rate (c.lua); a secret
        -- rate is drawn by the Cooldown widget (Bar:ShowCountdown), not here
        local EM = Enum.DurationTimeModifier
        local ok, left = pcall(c.obj.GetRemainingDuration, c.obj, EM and EM.RealTime)
        if ok and Readable(left) and type(left) == "number" and left <= 0 and c.ends then
            self.nextWork = HUGE
            self:FeedIdle()
            self:LeaveDriver()
            return
        end
        -- (T-417) when this text can change next. A readable time schedules like a plain clock. A secret
        -- one can't be looked at: the plain start / length that ride along give the boundary (written
        -- again 0.15 s after it, so a small drift between them and the object shows at most that late);
        -- with nothing plain, 0.1 s as before (tenths) or 0.2 s (whole seconds: at most one step late).
        -- (T-483) with a rate (k ~= 1) the shown time is left / k. A readable left is scaled; a secret one can't
        -- be, so when the plain times are there they write the text instead (scaled), else it is real time.
        local step
        local lv                                 -- the readable left, scaled
        if ok and Readable(left) and type(left) == "number" then lv = left / k end
        local plainOnly = k ~= 1 and not lv and c.start and c.length
        if lv then
            step = TextStep(self.tFmt, lv) * k
        elseif c.start and c.length then
            step = TextStep(self.tFmt, (c.length - (now - c.start)) / k) * k
            if step > 0.11 then
                if self.textTap then
                    self.textTap = false
                else
                    self.textTap, step = true, 0.15
                end
            end
        else
            step = (self.tFmt == "dec1" or self.tFmt == "mmss1") and 0.1 or 0.25    -- (T-436: 0.25, was 0.2)
        end
        self.textNext = now + step
        self.nextWork = self.textNext
        if ok and (issecret(left) or left ~= nil) and not plainOnly then
            SetPath(self, "duration object")
            local okT = pcall(NS.SetTimeText, self.time, self.tFmt, lv or left)
            if okT then return end
            NS.Miss("bar text")
            SetPath(self, "duration object (text refused)")
        end
        -- the object won't say (a secret one, to addon code): plain times
        if c.start and c.length then
            local rest = c.length - (now - c.start)
            if c.ends and rest <= 0 then
                self.nextWork = HUGE
                self:FeedIdle()
                self:LeaveDriver()
                return
            end
            SetPath(self, "plain times")
            NS.SetTimeText(self.time, self.tFmt, (rest > 0 and rest or 0) / k)
        else
            SetPath(self, ok and "none (no value)" or "none (refused)")
            self.time:SetText("")
        end
    end
end

-- The icon's swipe (a Cooldown widget). Every feed drives it in both
-- displays; the group's display decides whether it's seen. A secret duration
-- object may be refused to addon code: then the plain start and length, then
-- nothing (the icon still greys out and its text runs).
function Bar:Swipe(dur, start, length, rate)
    local cd = self.cd
    -- (T-464) a swipe that is not drawn (bar groups, resource bars, hideOwnCooldown: alpha 0, swipeOn false
    -- set by the styles) is not driven: the last feed is only kept (references, never read), and
    -- Bar:TickCache applies it once when a restyle draws the swipe
    if not self.swipeOn then
        self.swStale = true
        self.swDur, self.swStart, self.swLen, self.swRate = dur, start, length, rate
        return
    end
    self.swStale = nil
    if self.hideOwnCooldown then pcall(cd.Clear, cd) return end
    if issecret(dur) or dur ~= nil then
        if pcall(cd.SetCooldownFromDurationObject, cd, dur) then return end
        NS.Miss("bar swipe")
    end
    if Readable(start) and Readable(length) and type(start) == "number" and type(length) == "number" and length > 0 then
        -- (T-481) the rate rides along as Blizzard does, only when it is a plain number
        local r = (not issecret(rate) and type(rate) == "number" and rate > 0) and rate or nil
        if pcall(cd.SetCooldown, cd, start, length, r) then return end
        NS.Miss("bar swipe")
    end
    pcall(cd.Clear, cd)
end

function Bar:NoSwipe()
    if not self.swipeOn then                     -- (T-464) not drawn: kept as "no swipe" (all nil clears it)
        self.swStale = true
        self.swDur, self.swStart, self.swLen, self.swRate = nil, nil, nil, nil
        return
    end
    self.swStale = nil
    pcall(self.cd.Clear, self.cd)
end

-- a cooldown icon greys out while recovering (icons only, if the group wants it)
function Bar:Grey(on)
    self.cdGrey = on
    self:ApplyGrey()
end

-- grey: recovering (group option), the item's own "grey out when" conditions
-- (D.CheckConditions), or a greyed "show while missing" copy.
-- The cooldown grey is skipped while the game shows another, ready spell in
-- place of this one (self.swapped, set by Cooldowns.lua) if the group keeps its
-- colour then and the bar follows the spell's current icon (a pinned icon stays grey).
function Bar:ApplyGrey()
    local s = S(self)
    local cd = self.cdGrey and Icons(self) and s.iconDesaturate == true
    if cd and self.swapped == true and s.iconSwapColor == true and self.cfg and D.Follows(self.cfg) then
        cd = false
    end
    -- staticGrey (cfg.buffSwipe.grey, set when the bar is built): a debuff-only spell's icon is
    -- always grey; the gold overlay carries the full colour while the debuff is up. Never
    -- tied to aura or cooldown state, so every path through here gives the same answer.
    self.icon:SetDesaturated((cd or self.condGrey or self.alwaysShow or self.staticGrey) and true or false)
    -- (T-665) iconDarken (0..80 %): the icon also dims while it shows the COOLDOWN grey (cd, with its plain flags
    -- only: nothing secret reaches here); condGrey / alwaysShow / staticGrey keep today's look. Written only when
    -- the level changes, so a group with darken 0 costs one compare.
    local v = 1
    if cd then
        local pct = tonumber(s.iconDarken)
        if pct and pct > 0 then v = 1 - math.min(pct, 80) / 100 end
    end
    if self.dimV ~= v then
        self.dimV = v
        self.icon:SetVertexColor(v, v, v)
    end
end

function Bar:FeedIdle()
    if self.active == false then return end
    self:NoSwipe()
    self:Grey(false)
    self:StopClock()
    self.refused = nil
    ClearTimer(self.fill)                        -- (an aura removed early: the game timer must not keep draining it)
    self.timerOn, self.fillGame = false, false
    -- (T-436) a hidden fill (an icon, a resource bar) shows nothing: its range and value are not written;
    -- TickCache writes them once if a restyle shows the fill again (fillSkipped)
    self.fillStale = nil                         -- (T-464) the idle write below replaces a skipped cooldown / ready one
    if self.fill:IsShown() then
        self.fillSkipped = nil
        self.fill:SetMinMaxValues(0, 1)
        self.fill:SetValue(0)
    else
        self.fillSkipped = true
    end
    if self.textBound then self:UnbindText() end
    self.time:SetText("")
    -- the count is written empty once: only FeedIdle and the resource sample (stkEmpty = false there) write
    -- it on a live bar; a preview bar's text is also set by the Preview panel, so it always clears
    if self.preview or not self.stkEmpty then
        self.stk:SetText("")
        self.stkEmpty = true
    end
    self:SetActive(false)
end

-- A value range from the Cooldown Manager's bar. Its timer ends with a plain
-- 0 maximum; a running range may be secret, and the game may refuse a secret
-- one to our bar: then the bar shows full and only the text runs.
function Bar:FeedRange(lo, hi)
    self.fillStale = nil                         -- (T-464) any feed that writes the fill replaces a skipped one
    if Readable(hi) and (hi == nil or hi <= 0) then
        self:FeedIdle()
        return
    end
    self:StopClock()
    ClearTimer(self.fill)
    self.timerOn, self.fillGame = false, false
    self.refused = not pcall(self.fill.SetMinMaxValues, self.fill, lo, hi)
    if self.refused then
        NS.Miss("bar range")
        ShowFull(self.fill)
    end
    self:SetActive(true)
end

function Bar:FeedValue(v)
    if not self.active then return end
    self.fillStale = nil
    if Readable(v) and v == nil then return end
    self.cdOn = nil                              -- (T-416)
    if self.timerOn then                         -- (after a timer feed: the plain value must take over)
        ClearTimer(self.fill)
        self.timerOn, self.fillGame = false, false
    end
    if not self.refused and not pcall(self.fill.SetValue, self.fill, v) then
        self.refused = true
        NS.Miss("bar fill")
        ShowFull(self.fill)
    end
    local s = S(self)
    if OwnTimeText(s, self) and self.time:IsShown() and not self.clock then
        if self.textBound then self:UnbindText() end
        NS.SetTimeText(self.time, TimeFmt(s), v)
    end
end

-- A duration object (C_UnitAuras.GetAuraDuration, or the game's own bar):
-- the StatusBar runs it by itself, draining as time runs out.
function Bar:FeedDuration(dur, interpolation, direction)
    self.fillStale = nil
    if Readable(dur) and dur == nil then
        self:FeedIdle()
        return
    end
    local fill = self.fill
    local ok = false
    if type(fill.SetTimerDuration) == "function" then
        if interpolation == nil and direction == nil then
            local I, T = Enum.StatusBarInterpolation, Enum.StatusBarTimerDirection
            interpolation = I and I.Immediate
            direction = T and T.RemainingTime
        end
        ok = pcall(fill.SetTimerDuration, fill, dur, interpolation, direction)
        if not ok then ok = pcall(fill.SetTimerDuration, fill, dur) end
    end
    if not ok then
        NS.Miss("bar timer")
        ShowFull(fill)
    else
        self.timerOn = true
    end
    self.fillGame = false
    self.refused = nil
    self:Swipe(dur)
    self:RunClock("object", dur, nil, nil, self.feedingAura)
    self:SetActive(true)
end

-- A cooldown's duration object: the bar fills up as the cooldown recovers
-- (elapsed time), the text counts down what's left. start / length: the plain
-- start time and length when the game gives them, for when the bar refuses
-- the duration object (SetTimerDuration takes secrets only from Blizzard code).
function Bar:FeedCooldown(dur, start, length, rate)
    local fill = self.fill
    -- (T-481) the plain factor the text follows: this feed's rate when it is a plain number > 0; nil = 1;
    -- a secret one is never used (the bar's last plain rate stands in, else 1)
    local k
    if issecret(rate) then
        k = self.ratePlain
    elseif type(rate) == "number" and rate > 0 then
        k = rate
        self.ratePlain = rate
    else
        k = 1
        self.ratePlain = 1
    end
    if k == 1 then k = nil end
    -- (T-551) who draws the number (see RunClock): rate known (not secret) and 1 or absent → the binding; known ≠ 1
    -- with plain times → Lua (left ÷ rate); a secret rate, or secret times → the Cooldown widget
    local mode = "bind"
    if issecret(rate) then
        mode = "widget"
    elseif type(rate) == "number" and rate > 0 and rate ~= 1 then
        mode = (Readable(start) and Readable(length) and type(start) == "number" and type(length) == "number"
            and length > 0) and "lua" or "widget"
    end
    local T, I = Enum.StatusBarTimerDirection, Enum.StatusBarInterpolation
    -- (T-464) a fill that is not drawn (an icon group) is not driven: no SetTimerDuration, no range or
    -- value. Every decision is taken as if the call had worked (a duration object present = "duration
    -- object", plain times = "plain times" with the game filling it), so cdPath, timerOn, fillGame, the clock
    -- and the text are as before. The feed is kept (references only, never read) in fillStale, and
    -- Bar:TickCache feeds it again once a restyle draws the fill.
    local drawn = fill:IsShown()
    local have = issecret(dur) or dur ~= nil
    local ok
    if drawn then
        self.fillStale = nil
        if have and type(fill.SetTimerDuration) == "function" then
            ok = pcall(fill.SetTimerDuration, fill, dur, I and I.Immediate, T and T.ElapsedTime)
            if not ok then NS.Miss("bar timer") end
        end
    else
        ok = have
        self.fillStale = "cd"
        self.lfDur, self.lfStart, self.lfLen, self.lfRate = dur, start, length, rate
    end
    self.refused = nil
    self.ready = false
    local plain = Readable(start) and Readable(length) and type(start) == "number" and type(length) == "number" and length > 0
    if ok then
        self.cdPath = "duration object"
        self.timerOn, self.fillGame = true, false
        -- the plain times ride along for the text, if the object won't give it
        self:RunClock("object", dur, plain and start or nil, plain and length or nil, nil, nil, k, mode)
    elseif Readable(start) and Readable(length) and type(start) == "number" and type(length) == "number" and length > 0 then
        self.cdPath = "plain times"
        if drawn then
            -- the game fills it from our plain times; refused: Bar:Tick sets the value each frame
            self.fillGame = PlainFill(self, false, start, length)
            if not self.fillGame then
                ClearTimer(fill)                 -- (an earlier timer must not keep running under the Lua fill)
                self.timerOn = false
                fill:SetMinMaxValues(0, length)
            end
        else
            self.fillGame, self.timerOn = true, false    -- (as if the game fills it: Tick moves nothing)
        end
        self:RunClock("elapsed", nil, start, length, nil, nil, k)
    else
        -- nothing usable: an empty bar, the text from the object if it answers
        self.cdPath = "none (refused)"
        self.timerOn, self.fillGame = false, false
        if drawn then
            ClearTimer(fill)
            fill:SetMinMaxValues(0, 1)
            fill:SetValue(0)
        end
        self:RunClock("object", dur, nil, nil, nil, nil, k, mode)
    end
    self:Swipe(dur, start, length, rate)         -- (every feed: the duration may have changed)
    -- (T-416) a re-feed of a bar already shown this way (same path, grey on, active, spark set, nothing
    -- restyled or fed otherwise since: cdOn) only refreshes the timer, the clock and the swipe above; the
    -- driver ticks it next frame (RunClock resets its nextWork)
    -- (ApplyGrey also reads `swapped`, which Cooldowns sets just before the feed: a change of it applies again)
    if self.cdOn == self.cdPath and self.active == true and self.cdGrey == true
        and self.cdOnSwap == (self.swapped == true) then return end
    self:Grey(true)
    self:SetActive(true)
    self.spark:SetShown(S(self).spark and not Icons(self))
    self.cdOn, self.cdOnSwap = self.cdPath, self.swapped == true
    self:Tick()
end

-- A summon (totem slot): the bar drains over its life. dur: the slot's
-- duration object; start / length: plain stand-ins (cast time and the
-- summon's known length) for when the object is refused to addon code.
function Bar:FeedTotem(dur, start, length)
    self.fillStale = nil
    local fill = self.fill
    local T, I = Enum.StatusBarTimerDirection, Enum.StatusBarInterpolation
    local ok = false
    if (issecret(dur) or dur ~= nil) and type(fill.SetTimerDuration) == "function" then
        ok = pcall(fill.SetTimerDuration, fill, dur, I and I.Immediate, T and T.RemainingTime)
        if not ok then NS.Miss("bar timer") end
    end
    local plain = Readable(start) and Readable(length) and type(start) == "number" and type(length) == "number" and length > 0
    self.refused = nil
    if ok then
        self.cdPath = "duration object"
        self.timerOn, self.fillGame = true, false
        self:RunClock("object", dur, plain and start or nil, plain and length or nil, true)
    elseif plain then
        self.cdPath = "cast time + length"
        self.fillGame = PlainFill(self, true, start, length)
        if not self.fillGame then
            ClearTimer(fill)
            self.timerOn = false
            fill:SetMinMaxValues(0, length)
        end
        self:RunClock("times", nil, nil, nil, nil, start + length)
    else
        self.cdPath = "no timer (length unknown)"
        self:StopClock()
        ShowFull(fill)
        self.timerOn, self.fillGame = false, false
        if self.textBound then self:UnbindText() end
        self.time:SetText("")
    end
    self:Swipe(dur, plain and start or nil, plain and length or nil)
    self:SetActive(true)
    self:Tick()
end

-- The spell is ready: a full bar reading "Ready". It counts as active, so a
-- ready cooldown stays on screen whatever the group's hide setting.
function Bar:FeedReady()
    self:StopClock()
    self.timerOn, self.fillGame = false, false
    if self.fill:IsShown() then
        self.fillStale = nil
        ClearTimer(self.fill)
        self.fill:SetMinMaxValues(0, 1)
        self.fill:SetValue(1)
    else
        self.fillStale = "ready"                 -- (T-464) not drawn: Bar:TickCache writes it when a restyle draws the fill
    end
    self.ready = true
    self:NoSwipe()
    self:Grey(false)
    -- an icon simply lights up; a bar spells it out
    if self.textBound then self:UnbindText() end
    -- (T-756) a text line shows only while its spell cools down: ready, it is inactive (so a group that hides idle bars closes it up),
    -- and says "Ready" only when the group keeps ready spells (textReady)
    local s = S(self)
    local text = s.display == "text"
    local keep = not text or s.textReady == true
    self.time:SetText(((Icons(self) or self.hideOwnCooldown) or not keep) and "" or "Ready")
    self:SetActive(keep)
    self.spark:Hide()
end

-- An aura's duration object: unlike the game's bar, nobody tells us when it
-- runs out if the next lookup is blocked, so the clock idles the bar itself.
function Bar:FeedAuraDuration(dur)
    self.feedingAura = true
    self:FeedDuration(dur)
    self.feedingAura = nil
end

-- Plain duration / expiration times (an aura when no duration object API).
-- Duration 0 is an aura without an end: a full bar, no time.
function Bar:FeedTimes(duration, expires)
    self.fillStale = nil
    if not (Readable(duration) and Readable(expires)) or type(duration) ~= "number" or type(expires) ~= "number" then
        self:StopClock()
        ShowFull(self.fill)
        self.timerOn, self.fillGame = false, false
        if self.textBound then self:UnbindText() end
        self.time:SetText("")
        self:SetActive(true)
        return
    end
    if duration <= 0 then
        self:StopClock()
        ShowFull(self.fill)
        self.timerOn, self.fillGame = false, false
        if self.textBound then self:UnbindText() end
        self.time:SetText("")
        self:SetActive(true)
        return
    end
    -- (the game drains it from our plain times; refused: Bar:Tick sets the value each frame)
    self.fillGame = PlainFill(self, true, expires - duration, duration)
    if not self.fillGame then
        ClearTimer(self.fill)
        self.timerOn = false
        self.fill:SetMinMaxValues(0, duration)
    end
    self:Swipe(nil, expires - duration, duration)
    self:RunClock("times", nil, nil, nil, nil, expires)
    self:SetActive(true)
    self:Tick()
end

-- (T-666) the count formats the stack feeds use, with brackets (a literal table: no string made per feed)
local BRACKETS = { ["%d"] = "(%d)", ["%s"] = "(%s)" }

-- kind: "name" | "time" | "stack"; formatted: SetFormattedText arguments
function Bar:FeedText(kind, formatted, ...)
    local fs
    if kind == "name" then
        if self.cfg.label and self.cfg.label ~= "" then return end
        fs = self.name
    elseif kind == "time" then
        if OwnTimeText(S(self), self) then return end
        fs = self.time
        if self.textBound then self:UnbindText() end
    else
        fs = self.stk
        self.stkEmpty = false                    -- (T-436) the count may now show: FeedIdle clears it (nothing is compared)
    end
    if formatted then
        if kind == "stack" and self.stkWrap then
            -- (T-666) "(%d)": the brackets are in the format string, the count stays an argument of
            -- SetFormattedText (secret or not), never joined to anything in Lua
            if not pcall(fs.SetFormattedText, fs, BRACKETS[(...)] or (...), select(2, ...)) then NS.Miss("bar text") end
        elseif not pcall(fs.SetFormattedText, fs, ...) then
            NS.Miss("bar text")
        end
    else
        local text = (...)
        -- (T-666) a plain count gets its brackets, an empty one (no stacks, or 1) stays empty: no "()". A secret
        -- text (the game's display count, "" below 2) cannot be told from empty, so it is written as it is
        if kind == "stack" and self.stkWrap and not issecret(text) and type(text) == "string" and text ~= "" then
            fs:SetFormattedText("(%s)", text)
        else
            fs:SetText(text)
        end
    end
end

function Bar:FeedStackShown(on)
    if issecret(on) then
        if self.stk.SetAlphaFromBoolean then self.stk:SetAlphaFromBoolean(on, 1, 0) end
    elseif on ~= nil then
        self.stk:SetAlpha(on and 1 or 0)
    end
end

-- an icon handed over by a source (the Cooldown Manager's own icon, an
-- equipped item's); an aura pinned to its icon (cfg.fixedIcon) keeps it
function Bar:FeedIcon(t)
    if self.cfg and self.cfg.fixedIcon then return end
    if issecret(t) or t ~= nil then self.icon:SetTexture(t) end
end

-- The icon of a bar nothing live feeds one to (cooldowns, totems, buffs and
-- debuffs, a greyed copy): the spell's look right now, so a talent or proc
-- that replaces it shows (asked with the base spell, the game applies the
-- override), or the icon picked when it was added (cfg.fixedIcon, or no
-- spell). The spell comes from Cooldowns.IconSpell: the override if the game says it
-- readably, else the last readable one, else the base, so the icon doesn't fall back
-- to the base spell for a moment when the game goes unreadable (entering combat).
-- Cooldown lookups keep using SpellOf. Mirrored CDM bars and item bars get theirs fed instead.
local FOLLOW = { cooldown = true, totem = true, player = true, target = true, selfdebuff = true }
function D.Follows(cfg) return FOLLOW[cfg.source] == true and not cfg.fixedIcon end
function D.IconOf(cfg)
    if D.Follows(cfg) then
        local id = NS.Cooldowns.IconSpell and NS.Cooldowns.IconSpell(cfg) or NS.Cooldowns.SpellOf(cfg)
        if id then
            local ok, t = pcall(C_Spell.GetSpellTexture, id)
            -- a secret texture is fine to hand on (never compared)
            if ok and (issecret(t) or t ~= nil) then return t end
        end
    end
    return cfg.icon or 134400
end

-- plain: the options window's sample bars. The group's own bars carry the
-- forbidden aspect for layout scripts from the start (it can only be given at
-- creation): a centred shared row hangs them from a point the game's aura
-- containers work out (Container/Rows.lua, "One shared row"), and a frame anchored
-- to one must have it. It only stops layout scripts (OnSizeChanged), which no
-- bar uses.
local function CreateBar(plain)
    local o = setmetatable({}, Bar)
    local f
    if not plain then
        local ok, made = pcall(CreateFrame, "Frame", nil, UIParent, "DisableUntrustedLayoutScriptsTemplate")
        if not ok then NS.Error("bars create frame", made) end
        if ok and made then f = made end
    end
    f = f or CreateFrame("Frame", nil, UIParent)
    o.f = f
    o.border = NS.Outline(f)
    o.border:SetAllPoints()
    o.border:SetTexture(WHITE)
    o.icon = f:CreateTexture(nil, "ARTWORK")
    o.fill = CreateFrame("StatusBar", nil, f)
    o.bg = o.fill:CreateTexture(nil, "BACKGROUND")
    o.bg:SetAllPoints()
    o.spark = o.fill:CreateTexture(nil, "OVERLAY")
    o.spark:SetTexture(SPARK)
    o.spark:SetBlendMode("ADD")
    o.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
    o.cd:SetDrawEdge(false)
    o.cd:SetHideCountdownNumbers(true)
    o.text = CreateFrame("Frame", nil, f)
    o.text:SetAllPoints()
    -- a font from birth: a FontString without one errors on any SetText
    o.name = o.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    o.name:SetWordWrap(false)
    o.name:SetJustifyH("LEFT")
    o.time = o.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    o.time:SetJustifyH("RIGHT")
    o.stk = o.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    return o
end

local function SetFont(fs, size, s) NS.Media.SetFont(fs, s.font, size, s.outline) end

-- Puts a text where the global text layout says. entry = { pos, x, y };
-- region: what it sits on (the bar's fill or the icon).
local JUSTIFY = { LEFT = "LEFT", TOPLEFT = "LEFT", BOTTOMLEFT = "LEFT", RIGHT = "RIGHT", TOPRIGHT = "RIGHT", BOTTOMRIGHT = "RIGHT" }

-- T-219: the width of "88" in the font of fs (a plain number), measured on a hidden helper
-- FontString given the same font, size and outline: never by setting text on the real one
-- (a stack count can be secret). Cached by font; PlaceText runs after every restyle, which
-- sets the font first, so a changed font or size is measured again.
local measure, measured = nil, {}
local function WidthOf88(fs)
    local path, size, flags = fs:GetFont()
    if not path or not size then return 0 end
    local key = path .. "|" .. size .. "|" .. tostring(flags)
    local w = measured[key]
    if w then return w end
    if not measure then
        measure = UIParent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        measure:SetAlpha(0)
    end
    if not measure:SetFont(path, size, flags) then return 0 end
    measure:SetText("88")
    w = measure:GetStringWidth()
    if type(w) ~= "number" or w ~= w then return 0 end
    measured[key] = w
    return w
end

-- (T-666) pos "AFTERNAME" (a bar's stack count): the text starts right after the end of the name's text, a
-- few pixels on. `region` is then the name FontString (a bar's name is sized to its text, Bar:FitName), so no
-- width is read here and nothing about the count is needed to place it.
function D.PlaceText(fs, region, entry)
    local pos, x, y = entry.pos or "CENTER", entry.x or 0, entry.y or 0
    pos = pos:gsub("^ICON:", "")
    fs:ClearAllPoints()
    local above, below = pos:match("^ABOVE(.*)$"), pos:match("^BELOW(.*)$")
    if pos == "AFTERNAME" then
        fs:SetPoint("LEFT", region, "RIGHT", x + 3, y)
        fs:SetJustifyH("LEFT")
    elseif above and entry.center and (above == "RIGHT" or above == "LEFT") then
        -- an aura icon's count above the corner grows from its centre: the centre is where a
        -- two-digit count's is (the text's far edge at the corner nudge), so "88" looks as it
        -- always did and one digit sits centred under the same spot
        local half = WidthOf88(fs) / 2
        fs:SetPoint("BOTTOM", region, "TOP" .. above, above == "RIGHT" and (x - half) or (x + half), y + 2)
        fs:SetJustifyH("CENTER")
    elseif above then
        fs:SetPoint("BOTTOM" .. above, region, "TOP" .. above, x, y + 2)
        fs:SetJustifyH(above ~= "" and above or "CENTER")
    elseif below then
        fs:SetPoint("TOP" .. below, region, "BOTTOM" .. below, x, y - 2)
        fs:SetJustifyH(below ~= "" and below or "CENTER")
    elseif pos == "OUTLEFT" then
        fs:SetPoint("RIGHT", region, "LEFT", x - 2, y)
        fs:SetJustifyH("RIGHT")
    elseif pos == "OUTRIGHT" then
        fs:SetPoint("LEFT", region, "RIGHT", x + 2, y)
        fs:SetJustifyH("LEFT")
    else
        fs:SetPoint(pos, region, pos, x, y)
        fs:SetJustifyH(JUSTIFY[pos] or "CENTER")
    end
end

local function Layout(kind) return NS.db.textLayout[kind] end

-- the group's own fill colour (class colour or the style's), shared by every bar of it
local function GroupFill(s)
    if s.classColor then
        local _, class = UnitClass("player")
        local c = class and (C_ClassColor and C_ClassColor.GetClassColor(class) or RAID_CLASS_COLORS[class])
        if c then return c.r, c.g, c.b, 1 end
    end
    return unpack(s.fillColor)
end

local function FillColor(cfg, s)
    if cfg.customColor and cfg.color then return unpack(cfg.color) end
    return GroupFill(s)
end

----------------------------------------------------------------------------
-- Resource display: an aura's stacks as a row of segments. Our frame draws
-- the empty segments (and fills them for the preview); the live fill comes
-- from the game's aura container, one slot per segment (Container/Overlays.lua, "pip").
----------------------------------------------------------------------------

-- a segment's colour: the aura's own colour, else the group's fill colour;
-- "fade" groups shade the first segments darker
function D.ResourceColor(cfg, s, i, n)
    local r, g, b, a = FillColor(cfg or {}, s)
    if s.resGradient and n > 1 then
        local k = 0.55 + 0.45 * (i - 1) / (n - 1)
        r, g, b = r * k, g * k, b * k
    end
    return r, g, b, a or 1
end

local function NewPip(parent)
    local pip = CreateFrame("Frame", nil, parent)
    pip.border = NS.Outline(pip)
    pip.border:SetAllPoints()
    pip.border:SetTexture(WHITE)
    pip.sb = CreateFrame("StatusBar", nil, pip)
    pip.bg = pip.sb:CreateTexture(nil, "BACKGROUND")
    pip.bg:SetAllPoints()
    return pip
end

-- the sample shown while previewing: a bit over half the segments full
function Bar:ResourceSample()
    if not self.pips then return end
    local on = self.preview or D.preview
    local n = self.pipCount or 0
    local k = math.max(1, math.ceil(n * 0.6))
    local s = S(self)
    if self.charges and not on then
        -- a charge spell's bar is live: the segments are the spell's charges
        -- (Cooldowns.lua), asked again here as a restyle makes them new
        -- "only show while the aura is up" has no meaning here: for an aura bar our
        -- segments are the empty background, for a charges bar they are the fill
        for i = 1, n do self.pips[i]:SetAlpha(1) end
        self.border:SetAlpha(1)
        self.stk:SetShown(s.resShowCount ~= false)
        if NS.Cooldowns and NS.Cooldowns.UpdateBar then
            local okU, errU = pcall(NS.Cooldowns.UpdateBar, self)
            if not okU then NS.Error("bars resource sample cooldown", errU) end
        end
        return
    end
    if self.chargesDrawn then
        -- the preview after live charges: the segments are plain again
        self.chargesDrawn = nil
        for i = 1, n do
            local pip = self.pips[i]
            pip.timed = nil
            pip.sb:SetAlpha(1)
            if pip.sb.ClearTimerDuration then pcall(pip.sb.ClearTimerDuration, pip.sb) end
        end
    end
    for i = 1, n do
        local pip = self.pips[i]
        pip.sb:SetMinMaxValues(0, 1)
        pip.sb:SetValue((on and i <= k) and 1 or 0)
        -- "only while up" groups draw nothing of their own outside the preview
        pip:SetAlpha((on or not s.resHideMissing) and 1 or 0)
    end
    self.border:SetAlpha((on or not s.resHideMissing) and 1 or 0)
    self.stk:SetText(on and k or "")
    self.stkEmpty = not on                       -- (T-436) see FeedIdle
    self.stk:SetShown(on and s.resShowCount ~= false)
end

-- The live segments of a charge spell's bar (Cooldowns.lua): n segments, `full` of
-- them full when that is known (nil: only "some, not none, not all" is known: the
-- first one full, the last empty, the ones between half bright, never drawn as if
-- certain), the next one filling up as the charge recharges: the StatusBar runs the
-- spell's charge duration object by itself, nothing of it is read. `cur`: the count,
-- plain or secret, only handed to the text.
function Bar:FeedCharges(n, full, dur, cur)
    if not (self.pips and self.pipCount == n) then return end   -- styled for another count: a rebuild follows
    local T, I = Enum.StatusBarTimerDirection, Enum.StatusBarInterpolation
    self.chargesDrawn = true
    for i = 1, n do
        local sb = self.pips[i].sb
        local pip = self.pips[i]
        local value, alpha, run = 0, 1, false
        if full ~= nil then
            if i <= full then
                value = 1
            elseif i == full + 1 and (issecret(dur) or dur ~= nil) then
                run = true
            end
        elseif i == 1 then
            value = 1
        elseif i < n then
            value, alpha = 1, 0.45
        end
        if pip.timed and not run and sb.ClearTimerDuration then pcall(sb.ClearTimerDuration, sb) end
        pip.timed = nil
        sb:SetAlpha(alpha)
        if run then
            sb:SetMinMaxValues(0, 1)
            if pcall(sb.SetTimerDuration, sb, dur, I and I.Immediate, T and T.ElapsedTime) then
                pip.timed = true
            else
                NS.Miss("bar timer")
                sb:SetValue(0)
            end
        else
            sb:SetMinMaxValues(0, 1)
            sb:SetValue(value)
        end
    end
    if issecret(cur) or cur ~= nil then self:FeedText("stack", true, "%d", cur) end
    self.stk:SetShown(S(self).resShowCount ~= false)
end

function Bar:StyleResource(s)
    local f, cfg = self.f, self.cfg or {}
    local n = NS.MaxStacks(cfg)
    self.pipCount = n
    local parent = f:GetParent()
    if parent then f:SetFrameLevel(parent:GetFrameLevel() + 1) end
    self.text:SetFrameLevel(f:GetFrameLevel() + 8)
    self.icon:Hide()
    self.fill:Hide()
    self.spark:Hide()
    self.cd:SetAlpha(0)
    self.swipeOn = false
    self.time:Hide()

    self.pips = self.pips or {}
    -- whole pixels; gap 0 shares one border (the bar's own) between segments
    local bp = s.border and s.borderSize or 0
    local px, W, H, segs, segH, top, shared = NS.SegmentRow(f, s.width, s.height, n, s.pipGap or 2, bp)
    local bpx = math.floor(bp + 0.5) * px
    f:SetSize(W, H)
    self.border:SetShown(shared and bp > 0)
    self.border:SetThickness(bpx)
    self.border:SetVertexColor(unpack(s.borderColor))
    if self.div then self.div:Hide() end
    local b = shared and 0 or bpx
    -- for the game's segment slots (Container/Overlays.lua): how far the fill sits
    -- inside a segment, and how far a segment's own border reaches out
    self.pipInset, self.pipOutset = b, shared and bpx or 0
    local tex, bgTex = NS.Media.Fetch("statusbar", s.texture), NS.Media.Fetch("statusbar", s.bgTexture)
    for i = 1, n do
        local pip = self.pips[i] or NewPip(f)
        self.pips[i] = pip
        pip:SetFrameLevel(f:GetFrameLevel() + 1)
        pip:SetSize(segs[i].w, segH)
        pip:ClearAllPoints()
        if s.reverseFill then
            pip:SetPoint("TOPRIGHT", f, "TOPRIGHT", -segs[i].x, -top)
        else
            pip:SetPoint("TOPLEFT", f, "TOPLEFT", segs[i].x, -top)
        end
        -- shared border: each segment's outline reaches out over the row's
        -- border and its neighbours', so the dividers are b wide
        local out = shared and bpx or 0
        pip.border:ClearAllPoints()
        pip.border:SetPoint("TOPLEFT", -out, out)
        pip.border:SetPoint("BOTTOMRIGHT", out, -out)
        pip.border:SetThickness(shared and bpx or b)
        pip.border:SetShown((shared and bpx or b) > 0)
        pip.border:SetVertexColor(unpack(s.borderColor))
        pip.sb:ClearAllPoints()
        pip.sb:SetPoint("TOPLEFT", b, -b)
        pip.sb:SetPoint("BOTTOMRIGHT", -b, b)
        pip.sb:SetStatusBarTexture(tex)
        pip.sb:SetStatusBarColor(D.ResourceColor(cfg, s, i, n))
        pip.bg:SetTexture(bgTex)
        pip.bg:SetVertexColor(unpack(s.bgColor))
        pip:Show()
    end
    for i = n + 1, #self.pips do self.pips[i]:Hide() end

    -- the name above the bar, the count (preview copy; the live one is the game's)
    SetFont(self.name, NS.FontSize(s, "bars"), s)
    self.name:ClearAllPoints()
    self.name:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, 2)
    self.name:SetJustifyH("LEFT")
    self.name:SetWidth(s.width)
    self.name:SetAlpha(1)
    self.name:SetShown(s.resShowName == true)
    if cfg.label and cfg.label ~= "" then self.name:SetText(cfg.label) end
    SetFont(self.stk, NS.StackSize(s, "bars"), s)
    self.stkWrap, self.nameRoom = false, nil     -- (T-666) a resource count is never in brackets; no stale name fit
    self.stk:ClearAllPoints()
    local cp = s.resCountPos or "RIGHT"
    if cp == "OUTRIGHT" then
        self.stk:SetPoint("LEFT", f, "RIGHT", 4, 0)
    elseif cp == "CENTER" then
        self.stk:SetPoint("CENTER", f, "CENTER", 0, 0)
    else
        self.stk:SetPoint("RIGHT", f, "RIGHT", -4, 0)
    end
    self.stk:SetAlpha(1)
    self:ResourceSample()
end

function Bar:HidePips()
    if self.pips then for _, pip in ipairs(self.pips) do pip:Hide() end end
end

-- (T-396) what Bar:Tick needs of the style, read once per styling: the time format and whether the time
-- text is shown. Every way a bar's style, group or text visibility changes ends in Bar:Style (Bind,
-- BindPreview, D.StyleAll, the Preview's Restyle, D.StyleParts), which refreshes it. textNext (the next
-- time the text may be written, plain GetTime() seconds) is reset too, so the text follows a restyle at once.
function Bar:TickCache()
    self.lyMode = nil                            -- (T-451) a restyle: the next layout anchors this bar again
    self.tFmt = TimeFmt(S(self))
    -- IsShown may be a secret boolean for a frame the game drives (an aura button's text through
    -- D.StyleParts): never tested then. Such a part has no clock of ours (Bar:Tick only runs for our own bars,
    -- whose text visibility is ours), so the answer only matters for a bar we own: true = try to write the
    -- text (NS.SetTimeText is guarded), so a visible timer never loses its text.
    local shown = self.time:IsShown()
    if issecret(shown) then
        self.tShow = true
    else
        self.tShow = OwnTimeText() and shown and true or false
    end
    self.textNext = 0
    self.nextWork, driverNext = 0, 0             -- (T-408) the driver walks again: the text follows a restyle at once
    WakeDriver()                                 -- (T-469)
    -- (T-439) a restyle may change the format (the binding's formatter and interval) or hide / show the text
    local c = self.clock
    self.cdTDirty = true                         -- (T-551) the countdown widget's text takes the restyled font, colour and anchors
    if c then self:JoinDriver() end              -- (T-442) a bar that left the list (nothing to tick) has work again
    if c and c.kind == "object" then
        self:BindText(c.obj)                     -- (unbinds itself when the text is hidden; else Tick's plain path writes)
    elseif self.textBound then
        self:UnbindText()
    end
    self.cdOn = nil                              -- (T-416) a restyle: the next cooldown feed applies grey, active and spark again
    if self.fillSkipped and not self.active and self.fill:IsShown() then   -- (T-436) the fill is shown now: it was idle-skipped as hidden
        self.fillSkipped = nil
        ClearTimer(self.fill)
        self.fill:SetMinMaxValues(0, 1)
        self.fill:SetValue(0)
    end
    -- (T-464) a restyle that draws the fill / the swipe again: the last feed that was skipped for it is
    -- applied once (the cooldown feed again, or the ready fill; the swipe's last set or clear)
    local stale = self.fillStale
    if stale and self.fill:IsShown() then
        self.fillStale = nil
        if stale == "ready" then
            ClearTimer(self.fill)
            self.fill:SetMinMaxValues(0, 1)
            self.fill:SetValue(1)
        else
            local d, st, ln, rt = self.lfDur, self.lfStart, self.lfLen, self.lfRate
            self.lfDur, self.lfStart, self.lfLen, self.lfRate = nil, nil, nil, nil
            self:FeedCooldown(d, st, ln, rt)
        end
    end
    if self.swStale and self.swipeOn then
        local d, st, ln, rt = self.swDur, self.swStart, self.swLen, self.swRate
        self.swDur, self.swStart, self.swLen, self.swRate = nil, nil, nil, nil
        self:Swipe(d, st, ln, rt)
    end
end

-- (T-620) Looks, Bar:Style* / Bind / Release, preview bars, groups and layout, conditions, the rebuild, pre-make and
-- D.Init are in Render/BarsBuild.lua (loaded right after this file). It takes these, all fixed at load:
BS.CreateBar, BS.GroupFill, BS.IdleShow, BS.S, BS.TimeFmt = CreateBar, GroupFill, IdleShow, S, TimeFmt
BS.WHITE, BS.issecret = WHITE, issecret
