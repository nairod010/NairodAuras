-- Bars: our bar frames and the groups they sit in; a bar is fed by one source (Sources/*) through the Feed* methods.
-- Owner: Stylist (Render). Load: core, after Sources\Talents.lua.
-- Must not: write MyAuraBarsDB, call protected API in combat, compare / compute with / index a secret, or pass one to a SecretArguments-refusing setter.
-- A group has its own anchor (moved with a mover while unlocked), position and look; its bars stack from the anchor,
-- then the game's aura containers for that group. Anything fed may be secret: secrets only go to widget setters
-- (inside pcall where the game may refuse them) and are never compared.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Talents.lua") end    -- (T-505) per-file load mark

local D = {}
NS.Display = D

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
D.Bar = Bar     -- (T-401) the class table: /mab perf start times Bar.Tick through it (Debug/Probe.lua)

-- the format for our own time texts ("blizzard" falls back to whole seconds)
local function TimeFmt(s)
    local f = s.timeFormat
    if f == "dec0" or f == "dec1" or f == "mmss" or f == "mmss1" then return f end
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
    if type(d.SetTimeFromStart) ~= "function" or not pcall(d.SetTimeFromStart, d, start, length) then return false end
    local I, T = Enum.StatusBarInterpolation, Enum.StatusBarTimerDirection
    local ok = pcall(fill.SetTimerDuration, fill, d, I and I.Immediate, T and (remaining and T.RemainingTime or T.ElapsedTime))
    if ok then self.timerOn = true end
    return ok
end

-- Does an ordinary bar (not a resource bar, not shown by the game's aura container) take a slot, if it is
-- `active`? The one rule D.Layout shows bars by, and Bar:SetActive asks the same to see whether a flip of
-- `active` can change anything (T-388).
local function IdleShow(o, s, active)
    return o.loaded and (D.preview or active or o.alwaysShow or not s.hideIdle) and true or false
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
    if (fmt == "mmss" or fmt == "mmss1") and v >= 60 then
        f = v - math.floor(v)
    else
        f = v - math.ceil(v) + 1
    end
    return f + 0.01
end
local running, nRun, driverNext = {}, 0, 0
function D.RunningBars() return nRun end         -- (T-411: /mab perf counts the running bars)
local driver = CreateFrame("Frame")
D.barDriver = driver                             -- (T-411: /mab perf reads whether its OnUpdate is on)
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
    if self.cdTDirty ~= false and not pcall(SyncCountdown, self, w) then return false end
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
    -- (T-548) the fight recorder (Sources/Cooldowns.lua, read by /mab debug): plain counters of ours, never reset here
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
    if (issecret(dur) or dur ~= nil) and pcall(cd.SetCooldownFromDurationObject, cd, dur) then return end
    if Readable(start) and Readable(length) and type(start) == "number" and type(length) == "number" and length > 0 then
        -- (T-481) the rate rides along as Blizzard does, only when it is a plain number
        local r = (not issecret(rate) and type(rate) == "number" and rate > 0) and rate or nil
        if pcall(cd.SetCooldown, cd, start, length, r) then return end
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
    if self.refused then ShowFull(self.fill) end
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
    if not ok then ShowFull(fill) else self.timerOn = true end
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
        ok = have and type(fill.SetTimerDuration) == "function"
            and pcall(fill.SetTimerDuration, fill, dur, I and I.Immediate, T and T.ElapsedTime)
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
    local ok = (issecret(dur) or dur ~= nil) and type(fill.SetTimerDuration) == "function"
        and pcall(fill.SetTimerDuration, fill, dur, I and I.Immediate, T and T.RemainingTime)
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
    self.time:SetText((Icons(self) or self.hideOwnCooldown) and "" or "Ready")
    self:SetActive(true)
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
        pcall(fs.SetFormattedText, fs, ...)
    else
        fs:SetText((...))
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

function D.PlaceText(fs, region, entry)
    local pos, x, y = entry.pos or "CENTER", entry.x or 0, entry.y or 0
    pos = pos:gsub("^ICON:", "")
    fs:ClearAllPoints()
    local above, below = pos:match("^ABOVE(.*)$"), pos:match("^BELOW(.*)$")
    if above and entry.center and (above == "RIGHT" or above == "LEFT") then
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

-- (T-508) What a group's style gives every bar of it, worked out once per group per rebuild (RebuildBody turns
-- lookOn on around its bind loop; the group's style cannot change meanwhile) instead of once per bar: sizes,
-- media paths, text layout, icon geometry. Outside a rebuild (restyle, preview, options) nothing is kept:
-- the same values are worked out into `scratch` for that one call. A preview's own style (styleOverride)
-- is never kept. Only plain numbers / strings / the saved layout table are stored, no widget is touched.
-- A bar's own differences (cfg.color, cfg.bigStacks, cfg.label, hideOwnCooldown ...) stay in the style code.
local lookOn, lookGen = false, 0
local looks, scratch = {}, {}
local function LookOf(o)
    if not lookOn or o.styleOverride then return scratch, false end
    local gid = o.gid
    local L = looks[gid]
    if not L then
        L = {}
        looks[gid] = L
    end
    return L, true
end

-- (T-514) The look's key: one string of every group value the skippable widget calls of a style read (sizes,
-- resolved media paths, colours, text layout entries), built once per group per rebuild / pre-style (only
-- when the look is kept). Two bars of one group with an equal key get the very same widget calls, so a bar
-- styled at ADDON_LOADED with this key needs none of them again. Any value that is not a plain one (a nested
-- table) prints as its address: a different key, so a full style: never a wrong skip.
local keyBuf, keyN = {}, 0
local preKeys = false                            -- (T-527) true from the pre-style until the first build has bound the bars (ClearPre)
-- (T-520) every piece is "name=value": a key that differs says which piece (Bar:CanSkip's reason counters)
local function KP(name, v)
    keyN = keyN + 1
    keyBuf[keyN] = name .. "=" .. tostring(v)
end
local function KColor(name, c)
    if type(c) == "table" then
        KP(name .. "1", c[1]); KP(name .. "2", c[2]); KP(name .. "3", c[3]); KP(name .. "4", c[4])
    else
        KP(name, c)
    end
end
local function KEntry(name, e)
    if type(e) ~= "table" then KP(name, e) return end
    local names = {}
    for k in pairs(e) do names[#names + 1] = k end
    table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(names) do
        local v = e[k]
        if type(v) == "table" then KColor(name .. "." .. tostring(k), v) else KP(name .. "." .. tostring(k), v) end
    end
end

-- the bars display of group style s, for bar o (its frame f gives the pixel size)
local function BarsLook(o, s, f)
    local L, keep = LookOf(o)
    if keep and L.barsGen == lookGen then return L end
    local W, h, _, b, px = NS.BarMetrics(s, f)
    L.W, L.h, L.b, L.px = W, h, b, px
    L.ih = math.max(px, h - 2 * b)
    L.tex = NS.Media.Fetch("statusbar", s.texture)
    L.bgTex = NS.Media.Fetch("statusbar", s.bgTexture)
    L.font = NS.Media.Fetch("font", s.font)
    L.outline = (s.outline ~= "") and s.outline or nil
    L.TL = NS.db.textLayout.bars
    L.fr, L.fg, L.fb, L.fa = GroupFill(s)
    if keep then L.barsGen = lookGen end
    if keep and preKeys then                     -- (T-527) keys only while a pre-style is pending (ClearPre turns it off)
        keyN = 0
        KP("display", "bars"); KP("W", L.W); KP("h", L.h); KP("b", L.b); KP("px", L.px); KP("ih", L.ih)
        KP("tex", L.tex); KP("bgTex", L.bgTex); KP("font", L.font); KP("outline", L.outline)
        KColor("borderColor", s.borderColor); KColor("bgColor", s.bgColor)
        KP("showIcon", s.showIcon); KP("iconSide", s.iconSide); KP("reverseFill", s.reverseFill == true)
        KP("fontSize", s.fontSize); KP("stackSize", s.stackSize); KP("width", s.width)
        KP("showTime", s.showTime)
        KEntry("TL.time", L.TL.time); KEntry("TL.stacks", L.TL.stacks); KEntry("TL.name", L.TL.name)
        L.key = table.concat(keyBuf, "|", 1, keyN)
    else
        L.key = nil
    end
    return L
end

-- the icons display of group style s, for bar o
local function IconsLook(o, s, f)
    local L, keep = LookOf(o)
    if keep and L.iconsGen == lookGen then return L end
    L.b = NS.IconBorder(s, f)
    L.iw, L.ih = NS.IconDims(s)
    L.c1, L.c2, L.c3, L.c4 = NS.IconCoords(s, L.iw, L.ih)
    L.fsz = NS.FontSize(s, "icons")
    L.tsz, L.ssz = NS.IconTextSizes(s, o.gid, L.ih)
    L.entry, L.above = NS.StackEntry(o.gid)
    L.font = NS.Media.Fetch("font", s.font)
    L.outline = (s.outline ~= "") and s.outline or nil
    L.TL = NS.db.textLayout.icons
    if keep then L.iconsGen = lookGen end
    if keep and preKeys then
        keyN = 0
        KP("display", "icons"); KP("b", L.b); KP("iw", L.iw); KP("ih", L.ih)
        KP("c1", L.c1); KP("c2", L.c2); KP("c3", L.c3); KP("c4", L.c4)
        KP("fsz", L.fsz); KP("tsz", L.tsz); KP("ssz", L.ssz)
        KP("above", L.above); KP("font", L.font); KP("outline", L.outline)
        KColor("borderColor", s.borderColor)
        KEntry("stackEntry", L.entry); KEntry("TL.time", L.TL.time); KEntry("TL.name", L.TL.name)
        L.key = table.concat(keyBuf, "|", 1, keyN)
    else
        L.key = nil
    end
    return L
end

-- (T-514) The styled-at-load shortcut. Bar:PreStyle (ADDON_LOADED, out of combat) styles a pre-made bar for the
-- group the predicted spec's bar list puts it in and records preGid / preKey (the look's key) / preBig (the
-- big stack count). Bar:Bind hands that over once (useFp) to the very next style, which skips the widget calls
-- only when the bar is bound to the same gid and the look's key is the same; anything else is a full style as
-- before. useFp is consumed by the first read, so no later restyle ever skips.
local skipCount = 0                              -- bars whose widget calls were skipped in this rebuild
-- (T-520) why bars were not skipped, counted during a logged rebuild (RebuildBody makes `why`, /mab perf load prints it):
-- nopre = bound with no pre-style, used = a second style call in the same bind found the shortcut already used,
-- gid = another group than the pre-style's, key = the look key differs (fields: the first differing piece's name)
local why
local NOFIELDS = {}                              -- (T-527) the shared empty `fields` of a rebuild where no key differed
local function FirstDiff(a, b)
    local ia, ib = a:gmatch("[^|]+"), b:gmatch("[^|]+")
    while true do
        local pa, pb = ia(), ib()
        if pa ~= pb then return ((pa or pb or "?"):match("^[^=]*")) end
        if not pa then return "?" end
    end
end
function Bar:CanSkip(L)
    -- useFp: true = a pre-style to check, false = the bind had none (counted as nopre in Bind), nil = already
    -- consumed by an earlier style call of this bind (counted as used), or no bind at all
    if self.useFp == nil then
        if why and self.inBind then why.used = why.used + 1 end
        return false
    end
    if self.useFp == false then return false end
    self.useFp = nil
    -- (an unbound pre-styled bar keeps preOn / preKey / preCfg until a bind takes it: its widgets were not touched
    -- since PreStyle, so a later rebuild may still skip for it, the key and gid being checked as ever)
    if self.preGid ~= self.gid then
        if why then why.gid = why.gid + 1 end
        return false
    end
    if not (L.key and self.preKey == L.key) then
        if why then
            why.key = why.key + 1
            -- (T-527) the piece-by-piece comparison and its table only exist once a key really differed
            local name = L.key and self.preKey and FirstDiff(self.preKey, L.key) or "(no key)"
            if why.fields == NOFIELDS then why.fields = {} end
            why.fields[name] = (why.fields[name] or 0) + 1
        end
        return false
    end
    skipCount = skipCount + 1
    return true
end

-- (T-527) After the first build has bound the bars the pre-style has done its job: no bar keeps its key, gid or big
-- flag, the key buffer is emptied, kept looks of groups that are gone are dropped (and the others lose their key
-- string), and no later rebuild builds keys (preKeys). A bar that is still unbound (a spare in the pool) is cleared
-- too: its pre-style belonged to this build's spec, and CanSkip answers "style fully" for a bar with no key.
-- Never called by a rebuild that bound nothing (the pre-styled bars stay for the one that does).
local function Unpre(o)
    o.preKey, o.preGid, o.preBig, o.preOn, o.preCfg = nil, nil, nil, nil, nil
end
local function ClearPre()
    if not preKeys then return end
    preKeys = false
    for _, o in ipairs(D.objs) do Unpre(o) end
    for _, o in ipairs(D.pool) do Unpre(o) end
    wipe(keyBuf)
    keyN = 0
    local groups = NS.db and NS.db.groups
    for gid, L in pairs(looks) do
        if not (D.groups[gid] and type(groups) == "table" and groups[gid]) then looks[gid] = nil else L.key = nil end
    end
end

function Bar:RecordPre(L, big)
    if self.preStyling and L.key then
        self.preGid, self.preKey, self.preBig, self.preOn = self.gid, L.key, big and true or false, true
    end
end

-- Media.SetFont with the font path already looked up (same fallbacks)
local function SetFontP(fs, path, size, outline)
    if fs:SetFont(path, size, outline) then return end
    if fs:SetFont(STANDARD_TEXT_FONT, size, outline) then return end
    fs:SetFontObject("GameFontHighlightSmall")
end

-- where a bar text sits: "ICON:" spots fall back to the bar when the icon is hidden
local function TextRegion(o, s, entry)
    return (entry.pos or ""):find("^ICON:") and s.showIcon and o.icon or o.fill
end

-- Icon display: a square icon with the swipe over it, the time in the middle
-- and the stack count in a corner. The bar parts stay but are not seen.
function Bar:StyleIcon(s)
    local f, cfg = self.f, self.cfg
    local L = IconsLook(self, s, f)              -- (T-508) the group's shared geometry / text sizes
    local b, iw, ih = L.b, L.iw, L.ih
    -- (T-514) skip: styled at ADDON_LOADED for this group with this key (Bar:CanSkip); the texts too when neither
    -- that pre-styled bar nor this one draws the big stack count
    local skip = self:CanSkip(L)
    local bigNow = (cfg and cfg.bigStacks) and true or false
    local skipText = skip and not bigNow and not self.preBig
    if not skip then
        self.border:SetThickness(b)
        f:SetSize(iw, ih)
    end
    if self.div then self.div:Hide() end
    local parent = f:GetParent()
    if parent then f:SetFrameLevel(parent:GetFrameLevel() + 1) end
    self.cd:SetFrameLevel(f:GetFrameLevel() + 1)
    self.text:SetFrameLevel(f:GetFrameLevel() + 3)

    self.border:SetShown(b > 0)
    if not skip then
        self.border:SetVertexColor(unpack(s.borderColor))
        self.icon:ClearAllPoints()
        self.icon:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
        self.icon:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -b, b)
        self.icon:SetTexCoord(L.c1, L.c2, L.c3, L.c4)
    end
    self.icon:Show()
    self.fill:Hide()
    self.spark:Hide()

    if not skip then
        self.cd:ClearAllPoints()
        self.cd:SetAllPoints(self.icon)
    end
    -- hideOwnCooldown (buffSwipe.replace): our swipe and the widget's own numbers stay hidden
    self.cd:SetAlpha(self.hideOwnCooldown and 0 or 1)
    self.swipeOn = not self.hideOwnCooldown      -- (T-464) Bar:Swipe drives it only while it is drawn
    pcall(self.cd.SetDrawSwipe, self.cd, s.iconSwipe ~= false and not self.hideOwnCooldown)
    local aura = cfg and (cfg.source == "player" or cfg.source == "target" or cfg.source == "selfdebuff")
    pcall(self.cd.SetReverse, self.cd, (aura and s.buffSwipeReverse ~= false) and true or false)

    local fsz, fpath, fout = L.fsz, L.font, L.outline
    if not skipText then SetFontP(self.name, fpath, fsz, fout) end
    local TL = L.TL
    if cfg and cfg.bigStacks then
        self.time:ClearAllPoints()
        self.stk:ClearAllPoints()
        -- this aura's stacks matter most: the count big in the middle, the
        -- time small in the bottom-right corner
        local big = (s.bigStackSize and s.bigStackSize > 0) and s.bigStackSize or math.floor(math.min(iw, ih) * 0.5 + 0.5)
        SetFontP(self.stk, fpath, big, fout)
        SetFontP(self.time, fpath, math.max(8, math.floor(fsz * 0.85 + 0.5)), fout)
        self.stk:SetPoint("CENTER", self.icon, "CENTER", 0, 1)
        self.stk:SetJustifyH("CENTER")
        self.time:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMRIGHT", -1, 2)
        self.time:SetJustifyH("RIGHT")
        self.stk:Show()
    else
        if not skipText then
            -- (T-155: the drawn sizes follow where the count stands: a smaller time beside the
            -- count on an aura icon's border, a count that stays clear of the time inside the others)
            SetFontP(self.time, fpath, L.tsz, fout)
            SetFontP(self.stk, fpath, L.ssz, fout)
            D.PlaceText(self.time, self.icon, TL.time)
            -- above the icon (aura groups only: T-154, the others get the same corner inside the
            -- icon): on the outer frame, so the count's right edge is the border's
            D.PlaceText(self.stk, L.above and f or self.icon, L.entry)
        end
        self.stk:SetShown(s.showStacks)
    end
    self.time:SetShown(s.iconTimeText ~= false)
    -- icons show their name only if the text layout asks (fade, not hide: the
    -- game may drive it on aura buttons)
    if not skipText then
        D.PlaceText(self.name, self.icon, TL.name)
        self.name:SetWidth(0)
    end
    self.name:SetAlpha(TL.name.show and 1 or 0)
    if TL.name.show then
        self.name:Show()
        if cfg and cfg.label and cfg.label ~= "" then
            self.name:SetText(cfg.label)
        elseif self.ownName then
            self.name:SetText(self.ownName)   -- an aura button's name we write ourselves (Container/Buttons.lua)
        end
    end
    if self.ready then
        if self.textBound then self:UnbindText() end
        self.time:SetText("")
    end
    self:Grey(self.ready == false)
    -- the greyed copy under a "show while missing" aura
    self:RecordPre(L, bigNow)
    self:ApplyGrey()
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
        if NS.Cooldowns and NS.Cooldowns.UpdateBar then pcall(NS.Cooldowns.UpdateBar, self) end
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

function Bar:Style()
    self:StyleNow()
    self:TickCache()
end

function Bar:StyleNow()
    local s, f, cfg = S(self), self.f, self.cfg
    if s.display == "resources" then
        self:StyleResource(s)
        return
    end
    self:HidePips()
    self.border:SetAlpha(1)
    self.time:Show()
    if s.display == "icons" then
        self:StyleIcon(s)
        return
    end
    self.fill:Show()
    self.cd:SetAlpha(0)
    self.swipeOn = false
    self.icon:SetDesaturated(false)
    self.name:SetAlpha(1)
    -- whole pixels: borders, the icon and the fill line up exactly
    local L = BarsLook(self, s, f)               -- (T-508) the group's shared sizes / media / text layout
    local W, h, b, ih = L.W, L.h, L.b, L.ih
    -- (T-514) skip: this bar was styled at ADDON_LOADED (Bar:PreStyle) for this group with this very key, and
    -- nothing of it changed since: sizes, anchors, textures and fonts are as the calls below would leave them
    local skip = self:CanSkip(L)
    -- (the time's justification: the line below, then PlaceText's own in the geometry; a skip keeps PlaceText's)
    if not skip then self.time:SetJustifyH("RIGHT") end
    if self.ready then
        if self.textBound then self:UnbindText() end
        self.time:SetText("Ready")
    end
    local parent = f:GetParent()
    if not skip then
        f:SetSize(W, h)
        if parent then f:SetFrameLevel(parent:GetFrameLevel() + 1) end
        self.fill:SetFrameLevel(f:GetFrameLevel() + 1)
        self.text:SetFrameLevel(f:GetFrameLevel() + 3)
        self.border:SetThickness(b)
        self.border:SetVertexColor(unpack(s.borderColor))
    elseif parent then
        f:SetFrameLevel(parent:GetFrameLevel() + 1)      -- (a SetParent in between: cheap, kept)
        self.fill:SetFrameLevel(f:GetFrameLevel() + 1)
        self.text:SetFrameLevel(f:GetFrameLevel() + 3)
    end
    self.border:SetShown(b > 0)

    if s.showIcon then self.icon:Show() else self.icon:Hide() end
    if not skip then self:StyleBarsGeometry(s, L) end
    if cfg.customColor and cfg.color then        -- the bar's own colour wins over the group's
        self.fill:SetStatusBarColor(unpack(cfg.color))
    else
        self.fill:SetStatusBarColor(L.fr, L.fg, L.fb, L.fa)
    end
    self.spark:SetShown(s.spark and self.active == true)
    self.time:SetShown(s.showTime)
    self.stk:SetShown(s.showStacks)
    self.name:SetShown(s.showName)
    if cfg.label and cfg.label ~= "" then
        self.name:SetText(cfg.label)
    elseif self.ownName then
        self.name:SetText(self.ownName)       -- an aura button's name we write ourselves (Container/Buttons.lua)
    end
    self:RecordPre(L)
    self:ApplyGrey()
end

-- (T-514) the widget calls of a bars-display style that depend only on the group's style (and so were done at
-- ADDON_LOADED for a bar that is bound to the same group with the same key, Bar:CanSkip)
function Bar:StyleBarsGeometry(s, L)
    local f = self.f
    local b, ih = L.b, L.ih
    self.icon:ClearAllPoints()
    self.fill:ClearAllPoints()
    if s.showIcon then
        self.icon:SetSize(ih, ih)
        self.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        if s.iconSide == "RIGHT" then
            self.icon:SetPoint("TOPRIGHT", f, "TOPRIGHT", -b, -b)
            self.fill:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
            self.fill:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMLEFT", -b, 0)
        else
            self.icon:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
            self.fill:SetPoint("TOPLEFT", self.icon, "TOPRIGHT", b, 0)
            self.fill:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -b, b)
        end
    else
        self.fill:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
        self.fill:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -b, b)
    end

    -- the line between the icon and the bar (the border is only an outline)
    if s.showIcon and b > 0 then
        self.div = self.div or f:CreateTexture(nil, "BORDER")
        self.div:SetColorTexture(1, 1, 1, 1)
        self.div:SetVertexColor(unpack(s.borderColor))
        self.div:ClearAllPoints()
        if s.iconSide == "RIGHT" then
            self.div:SetPoint("TOPLEFT", self.icon, "TOPLEFT", -b, 0)
            self.div:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMLEFT", 0, 0)
        else
            self.div:SetPoint("TOPLEFT", self.icon, "TOPRIGHT", 0, 0)
            self.div:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMRIGHT", b, 0)
        end
        self.div:Show()
    elseif self.div then
        self.div:Hide()
    end

    self.fill:SetStatusBarTexture(L.tex)
    self.fill:SetReverseFill(s.reverseFill == true)
    self.bg:SetTexture(L.bgTex)
    self.bg:SetVertexColor(unpack(s.bgColor))

    self.spark:ClearAllPoints()
    self.spark:SetSize(math.max(8, ih * 0.6), ih * 2.2)
    self.spark:SetPoint("CENTER", self.fill:GetStatusBarTexture(), s.reverseFill and "LEFT" or "RIGHT", 0, 0)

    SetFontP(self.name, L.font, s.fontSize, L.outline)
    SetFontP(self.time, L.font, s.fontSize, L.outline)
    SetFontP(self.stk, L.font, s.stackSize, L.outline)

    -- the global bar text layout; "ICON:" spots fall back to the bar when the
    -- icon is hidden
    local TL = L.TL
    D.PlaceText(self.time, TextRegion(self, s, TL.time), TL.time)
    D.PlaceText(self.stk, TextRegion(self, s, TL.stacks), TL.stacks)
    D.PlaceText(self.name, TextRegion(self, s, TL.name), TL.name)
    -- a long name stops short of the bar's end rather than running over it
    self.name:SetWidth(math.max(20, s.width - (s.showIcon and ih or 0) - (s.showTime and 44 or 10)))
end

-- (T-469) The feeds kept for a half that was not drawn (T-464) belong to the cfg that was fed: a pooled bar
-- bound to another one starts without them (Bind styles it before its first FeedIdle, and TickCache would
-- feed the old cooldown again). swipeOn is not reset: every style sets it before TickCache reads it.
function Bar:ResetKept()
    self.fillStale = nil
    self.lfDur, self.lfStart, self.lfLen, self.lfRate = nil, nil, nil, nil
    self.swStale = nil
    self.swDur, self.swStart, self.swLen, self.swRate = nil, nil, nil, nil
    -- (T-481 / T-483) the cooldown rate state: the last plain rate and the text mode
    self.ratePlain = nil
    self.textMode = nil
    self.bindMod = nil                           -- (T-489) the applied time modifier: set again on the next bind
end

-- (T-499) the bind bars split for /mab perf load: a table while a logged rebuild runs (RebuildBody), else nil
local bindT
-- (T-514) ADDON_LOADED, out of combat (D.PreMake): style a still-unbound pre-made bar for cfg (a bar of the
-- predicted spec's saved list) in group gid, from the saved group style only. Not a bind: no icon, no state, no
-- source; the bar stays hidden, in D.pool. Resource displays are left alone (their style is never skipped).
-- Returns true when the bar now holds a key (Bar:RecordPre) for the build to compare.
function Bar:PreStyle(cfg, gid)
    self.cfg, self.gid = cfg, gid
    self.preOn, self.preKey = nil, nil
    self.f:SetParent(D.Group(gid).anchor)
    local s = S(self)
    local done = false
    if s.display == "bars" or s.display == "icons" then
        self.preStyling = true
        local ok, err = pcall(self.StyleNow, self)
        self.preStyling = nil
        done = ok and self.preKey ~= nil and self.preOn == true
        if not ok then NS.Error("pre-style", err) end
    end
    if not done then self.preOn = nil end
    self.preCfg = done and cfg or nil            -- (T-520) the build takes this bar for this very cfg (RebuildBody)
    self.f:Hide()
    self.cfg, self.gid = nil, nil
    return done
end

function Bar:Bind(cfg)
    local bt = bindT
    local t0 = bt and debugprofilestop()
    self:ResetKept()
    self.cfg = cfg
    self.gid = NS.GroupOf(cfg)
    self.active = nil
    self.swapped = nil
    self.f:SetParent(D.Group(self.gid).anchor)
    self.f:Show()
    local t1 = bt and debugprofilestop()
    self.icon:SetTexture(D.IconOf(cfg))
    self.stk:SetAlpha(1)
    local t2 = bt and debugprofilestop()
    self.useFp = self.preOn == true              -- (T-514) the one style that may use the pre-style's key
    if why and not self.useFp then why.nopre = why.nopre + 1 end
    self.preOn, self.preCfg = nil, nil
    self.inBind = true
    self:StyleNow()                              -- (Bar:Style, in its two parts so each can be timed)
    self.inBind = nil
    self.useFp = nil
    local t3 = bt and debugprofilestop()
    self:TickCache()
    local t4 = bt and debugprofilestop()
    self.name:SetText((cfg.label and cfg.label ~= "") and cfg.label or cfg.name or "")
    self:FeedIdle()
    if bt then
        local t5 = debugprofilestop()
        bt.icon, bt.look, bt.cache, bt.idle = bt.icon + (t2 - t1), bt.look + (t3 - t2), bt.cache + (t4 - t3), bt.idle + (t5 - t4)
        bt.style = bt.style + (t4 - t2)
        bt.bindRest = bt.bindRest + (t1 - t0)
    end
end

----------------------------------------------------------------------------
-- Preview bars for the options window: real Bar objects (same look, same
-- code) parented to the preview, fed sample timers there, never part of the
-- display, its sources or its layout.
----------------------------------------------------------------------------

function D.NewPreviewBar(parent)
    local o = CreateBar(true)
    o.preview = true
    o.f:SetParent(parent)
    return o
end

-- cfg: the aura to draw; gid: the group whose look it takes
function Bar:BindPreview(cfg, gid)
    self:ResetKept()
    self.cfg = cfg
    self.gid = gid
    self.alwaysShow = nil
    self.active = nil
    self.swapped = nil
    self.ready = nil
    self.f:Show()
    self.icon:SetTexture(D.IconOf(cfg))
    self.stk:SetAlpha(1)
    self:Style()
    self.name:SetText((cfg.label and cfg.label ~= "") and cfg.label or cfg.name or "")
    self:FeedIdle()
end

-- (T-475) /mab debug: one line per running cooldown or item bar, from our own plain fields only (the clock
-- kind, the paths, the flags, and for a clock with plain times the remaining time they give). Nothing is
-- read from a duration object.

-- (T-481) the option "cooldown time follows the rate" changed (Settings step "cdrate", out of combat): the
-- cooldown and item bars are fed again so each one picks up the new text mode
function D.RefreshCdRate()
    if NS.Cooldowns and NS.Cooldowns.UpdateAll then pcall(NS.Cooldowns.UpdateAll) end
    if NS.Items and NS.Items.UpdateAll then pcall(NS.Items.UpdateAll) end
end

-- (T-534) the bar clock lines of /mab debug (T-475) moved to the diagnostics part (Debug/Report.lua); they read D.objs,
-- and D.RateOn, which stays here.

function Bar:Release()
    self.lyMode = nil
    self:ResetKept()
    self:StopClock()
    self.f:Hide()
    self.cfg = nil
    self.active = nil
    self.swapped = nil
end

----------------------------------------------------------------------------
-- Groups
----------------------------------------------------------------------------

local function SavePosition(gid)
    local G = D.groups[gid]
    local g = NS.Group(gid)
    if not (G and g) then return end
    local x, y = G.anchor:GetCenter()
    local ux, uy = UIParent:GetCenter()
    local k = G.anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
    g.pos = { point = "CENTER", x = math.floor(x * k - ux + 0.5), y = math.floor(y * k - uy + 0.5) }
    D.ApplyPositions()
end

-- A group's anchor and mover, made the first time the group is used and
-- kept for the session (a deleted group's frames just hide).
function D.Group(gid)
    local G = D.groups[gid]
    if G then return G end
    local anchor = CreateFrame("Frame", "MyAuraBarsAnchor_" .. gid, UIParent)
    anchor:SetMovable(true)
    anchor:SetClampedToScreen(true)
    anchor:SetFrameStrata("MEDIUM")
    anchor:SetSize(200, 20)

    local mover = CreateFrame("Frame", nil, anchor, "BackdropTemplate")
    mover:SetAllPoints()
    mover:SetFrameLevel(anchor:GetFrameLevel() + 20)
    mover:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    mover:SetBackdropColor(0.1, 0.6, 1, 0.25)
    mover:SetBackdropBorderColor(0.3, 0.8, 1, 1)
    local label = mover:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("BOTTOM", mover, "TOP", 0, 3)
    mover:EnableMouse(true)
    mover:RegisterForDrag("LeftButton")
    mover:SetScript("OnDragStart", function() anchor:StartMoving() end)
    mover:SetScript("OnDragStop", function()
        anchor:StopMovingOrSizing()
        SavePosition(gid)
    end)
    mover:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then D.SetLocked(true) end
    end)
    mover:Hide()

    -- the whole group's rectangle, named for /fstack and other addons
    -- (MyAuraBars_Group_g3): what other groups and frames anchor to
    local box = CreateFrame("Frame", "MyAuraBars_Group_" .. gid, UIParent)
    box:SetSize(1, 1)
    G = { id = gid, anchor = anchor, mover = mover, label = label, box = box }
    D.groups[gid] = G
    return G
end

-- a group of the spec being played (other specs' groups are kept, not shown)
local function Live(gid) return NS.IsLiveGroup(gid) end

-- While D.Rebuild runs, layouts and group placements are only marked (every
-- bar's first SetActive would run a full layout); the rebuild runs one at its
-- end (D.Rebuild / ReleaseLayout). hold counts nested rebuilds; the marks say
-- what is owed: a layout, and whether it must place the groups too.
local hold, layoutDue, placeDue = 0, false, false

-- light = true: only who takes a slot (bars starting / ending); the groups are
-- not placed again. Anything else (style, position, scale, preview, containers,
-- a rebuild) asks for the full layout, which also places the groups.
--
-- (T-388) A light layout asked for outside a rebuild waits for the next OnUpdate of one frame (lightFrame)
-- and runs once there, so many bars starting or ending in one frame cost one layout. WoW runs the
-- OnUpdate scripts after the frame's events and before it draws. `now` (a rebuild's end) runs it at once;
-- the full layout always does. lightDue / lightFull say what the waiting layout owes.
local lightDue, lightFull, layoutBusy = false, false, false
local placedT, slotsT, listPool = {}, {}, {}      -- (reused by every layout: emptied with wipe, never new tables)
local lightFrame = CreateFrame("Frame")
D.lightFrame = lightFrame                        -- (T-411: /mab perf)
lightFrame:SetScript("OnUpdate", nil)
local function FlushLight()
    lightFrame:SetScript("OnUpdate", nil)
    if not lightDue then return end
    local full = lightFull
    lightDue, lightFull = false, false
    D.Layout(not full, true)
end

local function LayoutBody(light)
    lightDue, lightFull = false, false           -- (this layout does what was owed)
    -- first who takes a slot in each group (centred icon rows need the count),
    -- then where each one goes
    local placed, slots = placedT, slotsT
    wipe(placed)
    wipe(slots)
    for _, o in ipairs(D.objs) do
        local s = S(o)
        local show
        if o.resource then
            -- empty segments stay up; the game fills them while the aura is up
            show = o.loaded
            -- (T-451) what it draws doesn't depend on who is active: a light layout (a bar starting or
            -- ending) skips it; the full layout of a rebuild, restyle or preview draws it
            if not light then o:ResourceSample() end
        elseif o.viaContainer then
            -- the game's aura container shows these; ours are preview stand-ins
            show = o.loaded and D.preview
        else
            show = IdleShow(o, s, o.active)
        end
        o.f:SetShown(show)
        if D.groups[o.gid] and (show or not s.collapse) then
            local list = placed[o.gid]
            if not list then
                list = listPool[o.gid]
                if not list then list = {} listPool[o.gid] = list end
                wipe(list)
                placed[o.gid] = list
            end
            list[#list + 1] = o
        end
    end
    for gid, list in pairs(placed) do
        local G = D.groups[gid]
        local s = NS.StyleOf(gid)
        -- (T-451) a light layout leaves a bar where it is when its anchor is the same as the last one
        -- written (the plain fields lyMode / lyA / lyP / lyX / lyY of the bar: the mode, the anchor frame,
        -- the point and the two offsets). A full layout (rebuild, restyle, preview, a move) always
        -- anchors again, and Bar:TickCache / Release forget the key too.
        local icons, n = s.display == "icons", #list
        local barStep
        if not icons then
            local _, H, gap = NS.BarMetrics(s, G.anchor)        -- (the same for every bar of the group)
            barStep = H + gap
        end
        for slot0, o in ipairs(list) do
            local slot = slot0 - 1
            local f = o.f
            if icons then
                local x, y, point = D.IconCell(s, slot, n, gid)
                -- a centred shared row: the icons hang from the point the row
                -- starts at (Container/Apply.lua); a refused anchor ends the shared
                -- row of this group
                -- (not in the preview: its stand-ins wrap at perRow around the
                -- middle like the mover box, and the real auras must not move them)
                local H, hv, step
                if not D.preview then H, hv, step = NS.Containers.RowStart(gid) end
                local done = false
                if H then
                    local ox = slot * step
                    if light and o.lyMode == "row" and o.lyA == H and o.lyP == hv and o.lyX == ox then
                        done = true
                    else
                        f:ClearAllPoints()
                        done = pcall(f.SetPoint, f, hv .. "LEFT", H, hv, ox, 0)
                        if done then
                            o.lyMode, o.lyA, o.lyP, o.lyX, o.lyY = "row", H, hv, ox, 0
                        else
                            NS.Containers.RowFailed(gid, "own icon anchor refused")
                            o.lyMode = nil
                        end
                    end
                end
                if not done then
                    if light and o.lyMode == "cell" and o.lyA == G.anchor and o.lyP == point
                        and o.lyX == x and o.lyY == y then
                        -- (unchanged)
                    else
                        f:ClearAllPoints()
                        f:SetPoint(point, G.anchor, point, x, y)
                        o.lyMode, o.lyA, o.lyP, o.lyX, o.lyY = "cell", G.anchor, point, x, y
                    end
                end
            else
                local point, oy = "TOP", -slot * barStep
                if s.grow == "UP" then point, oy = "BOTTOM", slot * barStep end
                if not (light and o.lyMode == "bar" and o.lyA == G.anchor and o.lyP == point and o.lyY == oy) then
                    f:ClearAllPoints()
                    f:SetPoint(point, G.anchor, point, 0, oy)
                    o.lyMode, o.lyA, o.lyP, o.lyX, o.lyY = "bar", G.anchor, point, 0, oy
                end
            end
        end
        slots[gid] = n
    end
    if NS.Containers.ok then
        for gid in pairs(D.groups) do
            NS.Containers.Place(gid, slots[gid] or 0, not D.preview and Live(gid))
        end
    end
    -- the group boxes follow their content
    if not light then D.PlaceGroups() end
end

function D.Layout(light, now)
    if hold > 0 then
        layoutDue = true
        if not light then placeDue = true end
        return
    end
    if layoutBusy or (light and not now) then
        -- already running (not re-entrant), or a light one that may wait for the frame's flush
        lightDue = true
        if not light then lightFull = true end
        lightFrame:SetScript("OnUpdate", FlushLight)
        return
    end
    layoutBusy = true
    local ok, err = pcall(LayoutBody, light)
    layoutBusy = false                           -- (also after an error: the next layout must run)
    if not ok then error(err, 0) end
end

-- Sub-pixel alignment. Icon and bar sizes are whole screen pixels, but where a
-- group sits is not: a saved offset is whole UI units (a pixel is ~0.8 of one),
-- and a centred row has its edges on half pixels when its width is odd. Where an
-- edge falls on a pixel tie, a button's border line and its icon (an exact
-- pixel further in) can round in opposite directions and leave a 1 px gap.
-- So the group's reference point (the corner the icons / bars hang from) is
-- moved, at runtime only, to a quarter of a pixel past a pixel line, on both
-- axes. Everything hanging from it is a whole number of pixels away, so every
-- edge then sits at .25 or .75: a quarter pixel from any tie, whether the game
-- rounds to nearest or down. Returns the shift in UI units of the anchor.
local SNAP_FRAC = 0.25
local function PlainNum(v) return type(v) == "number" and not (issecretvalue and issecretvalue(v)) end
local function GetEdges(ref)                     -- (T-451: one function, not a closure per call)
    return ref:GetLeft(), ref:GetRight(), ref:GetTop(), ref:GetBottom()
end
local function Need(v, px)
    local d = SNAP_FRAC - (v / px) % 1
    d = (d - math.floor(d + 0.5)) * px
    return math.abs(d) < px * 0.001 and 0 or d
end
local function SubPixelShift(ref, corner)
    local ok, l, r, t, b = pcall(GetEdges, ref)
    -- not laid out yet, or secret (anchored to a frame whose position is secret): leave it
    if not (ok and PlainNum(l) and PlainNum(r) and PlainNum(t) and PlainNum(b)) then return 0, 0 end
    local px = NS.PixelSize(ref)
    if not (PlainNum(px) and px > 0) then return 0, 0 end
    -- the point the icons hang from: a corner, a side's middle, or the middle of an edge
    local x = corner:find("LEFT", 1, true) and l or (corner:find("RIGHT", 1, true) and r or (l + r) / 2)
    local y = corner:find("TOP", 1, true) and t or (corner:find("BOTTOM", 1, true) and b or (t + b) / 2)
    return Need(x, px), Need(y, px)
end

-- Size a group's box to what the group covers, and tie box and anchor
-- together. Two ways a group can be positioned:
--   pos.box: the box is placed (its point = the whole group's point), the
--            anchor (first bar / icon) hangs in the box's corner;
--   older positions: the anchor is placed, the box hangs from it.
-- The saved position is never changed: every call starts from it again, then
-- adds the sub-pixel shift (SubPixelShift) to the placed frame.
function D.PlaceGroup(gid)
    local G, g = D.groups[gid], Live(gid) and NS.Group(gid)
    if not G then return end
    G.box:SetShown(g and true or false)
    if not g then return end
    local w, h, corner = NS.Unlock.Extent(gid)
    if corner == "" then corner = "TOP" end
    G.box:SetSize(math.max(1, w), math.max(1, h))
    local placed
    if g.pos and g.pos.box then
        placed = G.box
        NS.Unlock.ApplyPos(G.box, g.pos)
        G.anchor:ClearAllPoints()
        G.anchor:SetPoint(corner, G.box, corner, 0, 0)
    else
        placed = G.anchor
        NS.Unlock.ApplyPos(G.anchor, g.pos)
        G.box:ClearAllPoints()
        G.box:SetPoint(corner, G.anchor, corner, 0, 0)
    end
    local dx, dy = SubPixelShift(G.anchor, corner)
    if dx ~= 0 or dy ~= 0 then NS.Unlock.ApplyPos(placed, g.pos, dx, dy) end
end

-- How many group-to-group hops separate a group from the screen or a game frame.
-- A chain through a resource / cast bar ("group:res:...", not a group here) stops
-- the count there; the placement that follows once those bars are final
-- (Castbars' CB.ApplyPositions calls D.PlaceGroups) measures from settled parents.
local function Depth(gid)
    local n, g = 0, NS.Group(gid)
    while g and g.pos and type(g.pos.relTo) == "string" and n < 8 do
        local other = g.pos.relTo:match("^group:(.+)$")
        if not other then break end
        n = n + 1
        g = NS.Group(other)
    end
    return n
end

-- Place every group, the ones hanging from another group after it, so the
-- sub-pixel shift of a group is measured from where its parent finally is.
function D.PlaceGroups()
    if hold > 0 then placeDue = true return end   -- a rebuild runs: placed once at its end
    local list = {}
    for gid in pairs(D.groups) do list[#list + 1] = gid end
    local depth = {}
    for _, gid in ipairs(list) do depth[gid] = Depth(gid) end
    table.sort(list, function(a, b)
        if depth[a] ~= depth[b] then return depth[a] < depth[b] end
        return tostring(a) < tostring(b)
    end)
    for _, gid in ipairs(list) do D.PlaceGroup(gid) end
end

-- Where icon number `slot` (from 0) of `total` in a group sits: rows of
-- `perRow` icons growing left or right from the anchor's corner, or centred
-- on the anchor (each row centred on its own count); more rows grow up or down.
function D.IconCell(s, slot, total, gid)
    local per = math.max(1, s.perRow or 8)
    if NS.IconColumns(s) then
        -- columns: down / up / centred within a column, new columns right or left
        local iw, ih = NS.IconDims(s)
        local gap = NS.IconGap(s)
        local stepX, stepY = iw + gap, ih + gap + NS.StackRoom(s, nil, gid)
        local k, line = slot % per, math.floor(slot / per)
        local right = s.growH ~= "LEFT"
        local x = (right and 1 or -1) * line * stepX
        local h = right and "LEFT" or "RIGHT"
        if s.growV == "CENTER" then
            local inCol = math.min(per, (total or per) - line * per)
            return x, -(k - (inCol - 1) / 2) * stepY, h
        end
        local down = s.growV ~= "UP"
        return x, (down and -1 or 1) * k * stepY, (down and "TOP" or "BOTTOM") .. h
    end
    local iw, ih = NS.IconDims(s)
    local gap = NS.IconGap(s)
    local stepX, stepY = iw + gap, ih + gap + NS.StackRoom(s, nil, gid)
    local col, row = slot % per, math.floor(slot / per)
    local down = s.growV ~= "UP"
    local y = (down and -1 or 1) * row * stepY
    local v = down and "TOP" or "BOTTOM"
    if s.growH == "CENTER" then
        local inRow = math.min(per, (total or per) - row * per)
        return (col - (inRow - 1) / 2) * stepX, y, v
    end
    local right = s.growH ~= "LEFT"
    return (right and 1 or -1) * col * stepX, y, v .. (right and "LEFT" or "RIGHT")
end

-- Styles a set of bar widgets that isn't one of our Bar objects (the bars
-- built inside the game's aura buttons, Container/Buttons.lua). parts.gid names its group.
function D.StyleParts(parts)
    -- they get the Bar methods (the icon display calls a few of them)
    if getmetatable(parts) ~= Bar then setmetatable(parts, Bar) end
    parts:Style()
end

function D.ApplyPositions()
    for gid, G in pairs(D.groups) do
        local g = Live(gid) and NS.Group(gid)
        G.anchor:SetShown(g and true or false)
        G.mover:Hide()          -- unlock mode (Unlock.lua) draws the movers now
    end
    D.PlaceGroups()
    -- resource bars may hang from a group
    NS.Resources.ApplyPositions()
end

-- rebuilding (only RebuildBody says so): the bars were styled by Bind a moment
-- ago and the overlays are restyled by ApplyOverlays right after, so those two
-- are left out; any other caller restyles everything. The aura buttons skip
-- themselves while unchanged (Container/Buttons.lua).
function D.StyleAll(rebuilding)
    for gid, G in pairs(D.groups) do
        local g = Live(gid) and NS.Group(gid)
        if g then
            if g.style.display == "icons" then
                G.anchor:SetSize(NS.IconDims(g.style))
            else
                local W, H = NS.BarMetrics(g.style, G.anchor)
                G.anchor:SetSize(W, H)
            end
            G.label:SetText(("%s: drag to move, right-click to lock"):format(g.name))
        end
    end
    for _, o in ipairs(D.objs) do
        if not (rebuilding == true and o.freshStyled) then o:Style() end
        o.freshStyled = nil
    end
    if NS.Containers.ok then
        NS.Containers.StyleAll()
        if rebuilding ~= true then NS.Containers.StyleOverlays() end
    end
    D.Layout()
end

-- Rebuild every bar from the current spec's list and hand each to its source.
----------------------------------------------------------------------------
-- "Grey out the icon when": per item conditions (cfg.greyIf), checked a few
-- times a second for bars that use them. Only for bars our own code draws
-- (cooldowns, items, summons, Cooldown Manager copies): the game's aura
-- buttons can't be changed by addon code in combat. Every answer used here
-- is readable in combat (SpellDocumentation / ItemDocumentation, 12.2).
----------------------------------------------------------------------------

D.GREY_IF = {
    { "cooldown", "On cooldown (no charges left)" },
    { "unusable", "Not usable (any reason)" },
    { "power", "Not enough resources" },
    { "range", "Target out of range" },
    { "noTarget", "No enemy target" },
    { "noCombat", "Out of combat" },
}
local OWN_DRAWN = { cooldown = true, item = true, totem = true }
function D.CanGrey(cfg) return cfg ~= nil and OWN_DRAWN[cfg.source] == true end

local function Plain(v) if issecret(v) then return nil end return v end
local function Try(fn, ...)
    if not fn then return nil end
    local ok, a, b = pcall(fn, ...)
    if not ok then return nil end
    return Plain(a), Plain(b)
end

local function CondSpell(cfg)
    local id = cfg.castID or cfg.spellID or (cfg.spellIDs and cfg.spellIDs[1])
    if type(id) ~= "number" then return nil end
    local o = Try(C_Spell.GetOverrideSpell, id)
    return type(o) == "number" and o or id
end

-- (T-451) "On cooldown" from what Cooldowns already knows (its plain state per bar: "cooldown" / "ready",
-- fed by the cooldown events and the sweep), so the 0.15 s check makes no read of its own. Returns true /
-- false, or nil when Cooldowns can't say and the read below stays as before: a bar it doesn't track (an
-- item, a summon), one not answered yet, a charges bar (its "cooldown" means a charge is recharging, not
-- none left), a swap, a spell with an override or extra IDs (more than one candidate), and a cooldown
-- whose plain end is unknown (secret length) or has come (the sweep may not have run yet).
local function CooldownState(o)
    local C = NS.Cooldowns
    if not (o and C and C.state and o.cfg and o.cfg.source == "cooldown") then return nil end
    if o.cdCharges or o.swapGate or o.swapped or o.charges then return nil end
    local list = o.cdList
    if not (list and #list == 1) then return nil end
    local st = C.state[o]
    if st == "ready" then return false end
    if st == "cooldown" then
        local e = o.cdEnd
        if type(e) == "number" and GetTime() < e then return true end
    end
    return nil
end

local function Unmet(cfg, key, o)
    if key == "cooldown" then
        local known = CooldownState(o)
        if known ~= nil then return known end
    end
    local item = cfg.source == "item" and NS.Items.ItemOf(cfg) or nil
    local spell = not item and CondSpell(cfg) or nil
    if key == "noTarget" then
        return not (UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target"))
    elseif key == "noCombat" then
        return not UnitAffectingCombat("player")
    elseif key == "cooldown" then
        if item then
            local start, dur = Try(C_Container and C_Container.GetItemCooldown, item)
            return type(dur) == "number" and dur > 1.5 and type(start) == "number" and start > 0
        elseif spell then
            local info = Try(C_Spell.GetSpellCooldown, spell)
            if type(info) ~= "table" then return false end
            return Plain(info.isActive) == true and Plain(info.isOnGCD) ~= true
        end
    elseif key == "unusable" or key == "power" then
        local usable, noPower
        if item then usable, noPower = Try(C_Item.IsUsableItem, item)
        elseif spell then usable, noPower = Try(C_Spell.IsSpellUsable, spell) end
        if key == "power" then return noPower == true end
        return usable == false
    elseif key == "range" then
        if not UnitExists("target") then return false end
        local r
        if item then r = Try(C_Item.IsItemInRange, item, "target")
        elseif spell then r = Try(C_Spell.IsSpellInRange, spell, "target") end
        return r == false
    end
    return false
end

-- (T-428) The check runs from a wake-up every 0.15 s only while some bar uses a grey-if key (D.condAny,
-- worked out by every D.CheckConditions); with none, nothing runs. D.CheckConditions is called after a
-- rebuild and by the options toggle, so a change is seen at once and arms or stops the wake-up.
local condWake
local function CondWake()
    if not condWake then condWake = NS.NewWake("conditions", function(now) D.CondTick(now) end) end
    return condWake
end

function D.CheckConditions()
    local any = false
    for _, o in ipairs(D.objs) do
        local cfg, grey = o.cfg, false
        if cfg and cfg.greyIf and D.CanGrey(cfg) and not o.resource then
            for key, on in pairs(cfg.greyIf) do
                if on then
                    any = true
                    if Unmet(cfg, key, o) then grey = true break end
                end
            end
        end
        if grey ~= (o.condGrey == true) then
            o.condGrey = grey
            o:ApplyGrey()
        end
    end
    local was = D.condAny == true
    D.condAny = any
    if any and not was then
        CondWake():At(GetTime() + 0.15)
    elseif was and not any and condWake then
        condWake:Stop()
    end
end

-- the wake-up's function: arm the next one first (an error below must not end the chain), then check
function D.CondTick(now)
    if D.condAny then CondWake():At(now + 0.15) end
    if NS.db then D.CheckConditions() end
end

D.condFrame = CreateFrame("Frame")               -- (T-411: /mab perf; no script any more, the wake-up runs the check)

-- /mab perf asks the game's profiler for a snapshot at each step of a rebuild
-- (C_AddOnProfiler.AddMeasuredCallEvent records only inside a MeasureCall and
-- does nothing otherwise)
local AddMark = C_AddOnProfiler and C_AddOnProfiler.AddMeasuredCallEvent
-- (T-488) /mab perf load's rebuild log: the first RLOG_MAX calls of D.Rebuild this session (the load ones and
-- the next ones), each with its cause, cold (no bar made yet) or warm, combat, the frame, the total ms and heap
-- KB, and ms / KB per step (the steps Mark names). Nothing is kept or timed once the log is full.
local RLOG_MAX = 14
D.rlog = {}
local rlogCur, rlogT, rlogH                      -- the open record, its last step's time and heap
local function Mark(name)
    if AddMark then AddMark(name) end
    local r = rlogCur
    if r then
        local t, h = debugprofilestop(), collectgarbage("count")
        local n = #r.sName + 1
        r.sName[n], r.sMs[n], r.sKB[n] = name, t - rlogT, h - rlogH
        rlogT, rlogH = t, h
    end
end
local function RlogNew(why)
    -- (T-501) cold = the first build (bar frames may come pre-made from D.pool: "made new" in the split says)
    local r = { why = why, cold = not D.built and #D.objs == 0, gt = GetTime(), frame = NS.LoadFrameNo and NS.LoadFrameNo() or 0,
        combat = InCombatLockdown() and true or false, sName = {}, sMs = {}, sKB = {} }
    D.rlog[#D.rlog + 1] = r
    return r
end
local function RlogClose(r, result)
    if not r or rlogCur ~= r then return end
    rlogCur = nil
    bindT = nil                                  -- (T-499) never left on by an error inside the bind loop
    local t, h = debugprofilestop(), collectgarbage("count")
    if #r.sName > 0 then
        local n = #r.sName + 1
        r.sName[n], r.sMs[n], r.sKB[n] = "tail", t - rlogT, h - rlogH
    end
    r.ms, r.kb, r.result = t - r.t0, h - r.h0, result
end
local function RlogOpen(why)
    -- (D.Rebuild is not re-entrant: a record still open was left by an error outside its xpcall)
    if rlogCur then RlogClose(rlogCur, "stopped by an error") end
    if #D.rlog >= RLOG_MAX then return nil end
    if not why then
        -- no cause given: the first caller outside this file (debugstack: plain text, diagnostics only)
        local s = debugstack and debugstack(2, 6, 0)
        local at
        if type(s) == "string" then
            for loc in s:gmatch("([%w_]+%.lua:%d+)") do
                -- (T-501: the load window's timing wrapper lives in Probe.lua: not a caller either)
                if not loc:find("^Bars%.lua") and not loc:find("^Probe%.lua") then at = loc break end
            end
        end
        why = (at and at:find("^Talents%.lua") and "talents") or ("other: " .. (at or "?"))
    end
    local r = RlogNew(why)
    r.t0, r.h0 = debugprofilestop(), collectgarbage("count")
    rlogT, rlogH = r.t0, r.h0
    rlogCur = r
    return r
end
-- (T-488, L1) a login / reload PLAYER_ENTERING_WORLD that kept the first build (Core.lua): one line in the log
function D.LogSkip(why, ms, kb)
    if #D.rlog >= RLOG_MAX then return end
    local r = RlogNew(why)
    r.ms, r.kb, r.result = ms, kb, "kept the build: positions, layout, refresh"
end
-- (T-488, L1) the load fingerprint's parts that are not plain fields: the active talent config (a plain number,
-- else nil) and how many media LibSharedMedia knows (all kinds; 0 without the library)
function D.TalentConfigID()
    local CT = C_ClassTalents
    if not (CT and CT.GetActiveConfigID) then return nil end
    local ok, id = pcall(CT.GetActiveConfigID)
    if ok and not issecret(id) and type(id) == "number" then return id end
    return nil
end
function D.MediaCount()
    local lib = LibStub and LibStub("LibSharedMedia-3.0", true)
    local mt = lib and lib.MediaTable
    if type(mt) ~= "table" then return 0 end
    local n = 0
    for _, t in pairs(mt) do
        if type(t) == "table" then
            for _ in pairs(t) do n = n + 1 end
        end
    end
    return n
end

-- The bars and groups are made here with the layout held (see D.Layout): every
-- step below only marks it, D.Rebuild runs it once afterwards.

-- A debuff on me goes to the game's container only when the game never hides any of
-- its spell IDs (the container refuses spell-ID filters on other harmful auras, in or out
-- of combat); the others use the lookup (Auras.lua), which works out of combat.
local function AllVisibleInCombat(cfg)
    local ids = cfg.spellIDs
    if type(ids) ~= "table" or #ids == 0 then ids = { cfg.spellID } end
    if #ids == 0 or ids[1] == nil then return false end
    for _, id in ipairs(ids) do
        if NS.Auras.VisibleInCombat(id) ~= true then return false end
    end
    return true
end

local function RebuildBody()
    for _, o in ipairs(D.objs) do
        o:Release()
        D.pool[#D.pool + 1] = o
    end
    wipe(D.objs)
    NS.Auras.Clear()
    NS.Cooldowns.Clear()
    NS.Totems.Clear()
    NS.Items.Clear()
    -- target / player bars go to the game's aura container when it's there,
    -- one container per group and unit
    local useContainer = NS.Containers.Ready()
    local lists = {}
    -- (T-499) a logged rebuild splits its bind bars step (bindT, read by Bar:Bind; /mab perf load prints it)
    local bt = rlogCur and { n = 0, made = 0, create = 0, icon = 0, style = 0, look = 0, cache = 0, idle = 0, bindRest = 0,
        load = 0, add = 0, rest = 0, scan = NS.Talents and NS.Talents.cache == nil }
    if bt then rlogCur.bind = bt end
    bindT = bt
    lookGen, lookOn = lookGen + 1, true          -- (T-508) group looks kept for this bind loop (BarsLook / IconsLook)
    skipCount = 0                                -- (T-514) bars of this loop that skipped their widget calls
    why = bt and { nopre = 0, used = 0, gid = 0, key = 0, fields = NOFIELDS } or nil     -- (T-520) the reasons, for the count line
    if bt then bt.why = why end
    local loopT0 = bt and debugprofilestop()
    local barList = NS.BarList()
    -- (T-520) a pre-styled frame goes to the bar it was styled for (matched by its cfg, not by its place in the pool),
    -- so a different order of the list than the saved one at ADDON_LOADED costs nothing; every other bar takes an
    -- unclaimed frame (a claimed one waits for its own cfg)
    local claimed
    for _, o in ipairs(D.pool) do
        if o.preCfg then claimed = claimed or {}; claimed[o.preCfg] = o end
    end
    local inList
    if claimed then
        inList = {}
        for _, cfg in ipairs(barList) do inList[cfg] = true end
    end
    for _, cfg in ipairs(barList) do
        local tA = bt and debugprofilestop()
        local o = claimed and claimed[cfg]
        if o then
            claimed[cfg] = nil
            for i = #D.pool, 1, -1 do
                if D.pool[i] == o then table.remove(D.pool, i) break end
            end
        else
            for i = #D.pool, 1, -1 do
                local p = D.pool[i]
                if not (p.preCfg and inList and inList[p.preCfg] and claimed and claimed[p.preCfg] == p) then
                    o = table.remove(D.pool, i)
                    break
                end
            end
        end
        if not o then
            o = CreateBar()
            if bt then bt.made = bt.made + 1 end
        end
        if bt then bt.n, bt.create = bt.n + 1, bt.create + (debugprofilestop() - tA) end
        D.objs[#D.objs + 1] = o
        o.viaContainer = nil
        o.resource = NS.StyleOf(NS.GroupOf(cfg)).display == "resources" or nil
        -- a charge spell's bar in a resource group: its segments are fed by
        -- Cooldowns.lua (the charges), not by the aura container
        o.charges = (o.resource and cfg.charges == true and cfg.source == "cooldown") or nil
        -- a buff / debuff shown greyed while missing: our own copy stays up,
        -- the game's live aura is laid over it (Container/Overlays.lua, "full" overlay)
        o.alwaysShow = not o.resource and useContainer and cfg.showMissing == true
            and (cfg.source == "player" or cfg.source == "target") or nil
        -- a cooldown icon whose gold swipe watches my debuff on the target: grey base icon
        -- (a setting, read here once; the overlay shows the full-colour copy)
        -- buffSwipe.replace: the icon shows only my debuff, so it is grey while the debuff
        -- is missing (replace implies grey) and our own cooldown swipe and cooldown time are
        -- hidden (o.hideOwnCooldown). Both are settings read here, never aura state.
        -- The charge count is kept: it counts the spell's charges, not its cooldown.
        local bsw = (cfg.source == "cooldown" and not o.resource and type(cfg.buffSwipe) == "table"
            and cfg.buffSwipe.unit == "target") and cfg.buffSwipe or nil
        o.hideOwnCooldown = (bsw and bsw.replace == true) or nil
        o.staticGrey = (bsw and (bsw.grey == true or bsw.replace == true)) or nil
        -- one broken bar is reported but never stops the rest from being made
        -- Bind styles the bar once; D.StyleAll(true) then leaves it alone
        o.freshStyled = xpcall(o.Bind, geterrorhandler(), o, cfg) or nil
        local tL = bt and debugprofilestop()
        -- enabled, and its talent condition (if any) met
        o.loaded = cfg.enabled and NS.Talents.Pass(cfg) and NS.IsLiveGroup(NS.GroupOf(cfg)) or false
        local tS = bt and debugprofilestop()
        if bt then bt.load = bt.load + (tS - tL) end
        if o.loaded and o.resource then
            -- filled by the aura container's segment slots (overlays below); a charge
            -- spell's segments by Cooldowns.lua
            if o.charges then NS.Cooldowns.Add(o) end
        elseif o.loaded then
            if cfg.source == "cooldown" then
                NS.Cooldowns.Add(o)
            elseif cfg.source == "totem" then
                NS.Totems.Add(o)
            elseif cfg.source == "item" then
                NS.Items.Add(o)
            elseif o.alwaysShow then
                -- shown by its overlay, not by a container group or a lookup
            elseif useContainer and (cfg.source == "player" or cfg.source == "target"
                or (cfg.source == "selfdebuff" and AllVisibleInCombat(cfg))) then
                o.viaContainer = true
                local gid = NS.GroupOf(cfg)
                lists[gid] = lists[gid] or { player = {}, target = {} }
                -- a debuff on me goes in the player list (Container/Buttons.lua tells it by cfg.source)
                local list = lists[gid][cfg.source == "selfdebuff" and "player" or cfg.source]
                list[#list + 1] = cfg
            else
                NS.Auras.Add(o)
            end
        end
        if bt then bt.add = bt.add + (debugprofilestop() - tS) end
    end
    lookOn = false
    why = nil
    if #D.objs > 0 then ClearPre() end           -- (T-527) the bars are bound: the pre-style keys are no longer needed
    if bt then
        bt.skipped, bt.preStyled = skipCount, D.preStyled or 0        -- (T-514) "styled at load / skipped in build"
        bt.refreshed = D.preRefreshed or 0       -- (T-520) bars styled again before the build (scale changed after ADDON_LOADED)
        D.preStyled, D.preRefreshed = nil, nil   -- (the first build only; a later one shows 0)
        bindT = nil
        -- rest: the loop's own work outside the timed parts (pool, flags, Bind's group / parent / show)
        bt.rest = (debugprofilestop() - loopT0) - bt.create - bt.style - bt.icon - bt.idle - bt.load - bt.add
    end
    Mark("bind bars")
    if useContainer and not NS.Containers.Apply(lists) then
        -- the container refused: these bars fall back to direct lookups
        for _, o in ipairs(D.objs) do
            if o.viaContainer then
                o.viaContainer = nil
                NS.Auras.Add(o)
            end
        end
        NS.Print("Blizzard's aura container is unavailable (" .. tostring(NS.Containers.why) .. "); debuffs only show out of combat.")
    end
    Mark("containers")
    D.StyleAll(true)
    Mark("style")
    -- auras laid over our bars by the game: another aura's stacks, the live
    -- aura over a greyed copy, a glow while some aura is up
    if useContainer then
        local overlays = {}
        local function Unit(u) return u == "target" and "target" or "player" end
        for _, o in ipairs(D.objs) do
            local c = o.loaded and o.cfg
            if c and o.resource then
                if not o.charges then
                    local ids = c.spellIDs or { c.spellID }
                    local n = o.pipCount or NS.MaxStacks(c)
                    for i = 1, n do
                        overlays[#overlays + 1] = { kind = "pip", bar = o, unit = c.source == "target" and "target" or "player",
                            ids = ids, mine = c.mineOnly ~= false, cfg = c, pip = i, n = n }
                    end
                end
            elseif c then
                local sa = c.stackAura
                if sa and sa.ids and #sa.ids > 0 then
                    overlays[#overlays + 1] = { kind = "stacks", bar = o, unit = Unit(sa.unit), ids = sa.ids, cfg = c }
                end
                if o.alwaysShow then
                    overlays[#overlays + 1] = { kind = "full", bar = o, unit = c.source, ids = c.spellIDs or { c.spellID },
                        mine = c.mineOnly ~= false, cfg = c }
                end
                -- a cooldown icon: pale gold swipe and border while the spell's buff is on you
                local bs = c.buffSwipe
                if c.source == "cooldown" and bs and bs.ids and #bs.ids > 0 and o.icon then
                    local onTarget = bs.unit == "target"
                    overlays[#overlays + 1] = { kind = "buffswipe", bar = o, unit = onTarget and "target" or "player",
                        ids = bs.ids, mine = onTarget or nil, cfg = c }
                end
                local g = c.glowAura
                if g and g.ids and #g.ids > 0 and not o.viaContainer then
                    overlays[#overlays + 1] = { kind = "glow", bar = o, unit = Unit(g.unit), ids = g.ids, cfg = c }
                end
            end
        end
        NS.Containers.ApplyOverlays(overlays)
    end
    Mark("overlays")
    NS.Mirror.ApplyHide()
    NS.Auras.UpdateAll()
    NS.Cooldowns.UpdateAll()
    NS.Totems.Sync()
    NS.Items.UpdateAll()
    D.UpdatePreview()
    Mark("sources")
end

-- Ends a hold. The outermost one runs what was marked: one layout (a light one
-- only if nothing asked for the full one), or just the group placement.
-- Returns true when no rebuild is running any more.
local function ReleaseLayout()
    if hold > 0 then hold = hold - 1 end
    if hold > 0 then return false end
    local layout, place = layoutDue, placeDue
    layoutDue, placeDue = false, false
    if layout then D.Layout(not place, true) elseif place then D.PlaceGroups() end
    return true
end

function D.Rebuild()
    local why = D.rebuildWhy                     -- (T-488) the caller's cause for the log, used once
    D.rebuildWhy = nil
    local r = RlogOpen(why)
    -- early in the login the game may not know the spec yet: wait for it,
    -- or a phantom "spec 0" would take over the groups
    if not D.ready or not NS.SpecReady() then
        RlogClose(r, not D.ready and "not built: the display waits (D.Init not run yet)" or "not built: the spec is not known yet")
        return
    end
    -- (T-492) before the login / reload PLAYER_ENTERING_WORLD, also wait for the game's spec data: at a login's
    -- ADDON_LOADED the spec index may not be the character's yet, the build was for the wrong spec and the
    -- PLAYER_ENTERING_WORLD rebuilt it (the load peak). Built at the first event after it is initialized
    -- (D.SpecWait below, Core.lua's COOLDOWN_VIEWER_DATA_LOADED); from that PLAYER_ENTERING_WORLD on
    -- (D.loadPewDone) the plain rule alone, as before, so the bars are always built by then
    -- The active talent config too: a build without it reads no talent (bars with a talent condition stay
    -- unloaded) and the PLAYER_ENTERING_WORLD would rebuild for that as well.
    if not D.loadPewDone and not (NS.SpecInitialized() and D.TalentConfigID()) then
        RlogClose(r, "not built: waits for the game's spec data (" .. (NS.SpecInitialized() and "initialized" or "NOT initialized")
            .. ", spec " .. tostring(NS.SpecKey()) .. " for now, talent config " .. (D.TalentConfigID() and "known" or "unknown") .. ")")
        D.SpecWait(true)
        return
    end
    -- (T-492) the first build before that PLAYER_ENTERING_WORLD reads the talents fresh (a scan made before the
    -- game's data was there is dropped)
    if not D.built and not D.loadPewDone and NS.Talents then NS.Talents.cache = nil end
    -- (T-527) pre-styled bars still pending: decide about the scale now, before this build binds them (see
    -- D.PreStyleRefresh: the decision at PLAYER_LOGIN may not have come yet; one already made is not repeated)
    if not D.built and preKeys then
        local okR, errR = pcall(D.PreStyleRefresh, "build")
        if not okR then NS.Error("pre-style refresh", errR) end
    end
    D.built = true
    D.builtSpecInit = NS.SpecInitialized()       -- (T-492) for /mab perf load when the spec differs at PEW
    -- (T-453) what this build was made for (plain: the spec key and the profile table), so a zone-in can tell
    -- whether a rebuild would change anything (Core.lua); builtOk below: the body ran without an error
    D.builtSpec, D.builtDb, D.builtOk = NS.SpecKey(), NS.db, false
    for _, gid in ipairs(NS.GroupIDs()) do D.Group(gid) end
    Mark("group frames")                         -- (T-501) the positions step split: the group frames, then placing
    D.ApplyPositions()      -- before the hold: resource bars hanging from a group need it placed
    Mark("positions")

    hold = hold + 1
    -- whatever fails in the body is reported (/mab debug and the error handler)
    -- and the hold is released below all the same: a stuck hold would stop
    -- every layout for good
    local ok, err = xpcall(RebuildBody, function(e)
        NS.Error("rebuild", e)
        return geterrorhandler()(e)
    end)
    lookOn = false                               -- (T-508) whatever the body did, no kept look outlives the rebuild
    local done = ReleaseLayout()
    D.builtOk = ok and true or false             -- (T-453)
    -- (T-514) the spec this build ran for, when the game's spec data was initialized: the next login's pre-make guess
    if ok and D.builtSpecInit then
        NS.SaveLastSpec(D.builtSpec)
        -- (T-522) the screen scale this build ran under: the next login's pre-style guess. (T-566) Only the session's
        -- first initialized build saves it (the load build, the one the pre-styled bars are made for): a later
        -- build or PEW + 3 s may see another addon's later scale, which the next load's build does not see yet.
        if not D.scaleSaved then
            local sv = NS.SaveLastScale()
            if sv then
                D.scaleSaved = true
                if NS.LoadMark then NS.LoadMark(("screen scale saved for the next load: %.4f (at this build)"):format(sv)) end
            end
        end
    end
    Mark("final layout")
    -- (T-488, L1) the rest of the load fingerprint (Core.lua LoadBuildValid), only until the login / reload
    -- PLAYER_ENTERING_WORLD has looked at it
    D.builtDone, D.builtWhy = (ok and done) and true or false, why
    if not D.loadPewDone then
        local K = NS.Containers
        D.builtContainer = (K and K.ok) == true
        D.builtTalentCfg = D.TalentConfigID()
        D.builtMedia = D.MediaCount()
    end
    -- (T-428) a state shows at once, not 0.15 s later; also arms or stops the conditions wake-up
    local okC, errC = pcall(D.CheckConditions)
    if not okC then NS.Error("conditions", errC) end
    if not (ok and done) then
        RlogClose(r, ok and "built (layout still held)" or "built with an error")
        return
    end
    -- these read the finished layout (group boxes and their sizes)
    -- groups added / removed while unlocked get / lose their mover
    if NS.Unlock.active then NS.Unlock.Refresh() end
    -- groups matching their anchor's width re-fit (their aura count may have changed)
    NS.Unlock.QueueSync()
    RlogClose(r, "built")
end

-- Whether a talent change flips any bar's load condition, or changes the number of
-- segments of a loaded resource bar whose maximum follows a rule (Infusion of Light
-- has 2 with its talent, else the game's number: R.HandMax, NS.MaxStacks). Nothing
-- secret is read: the rule answers a plain number out of combat.
function D.LoadChanged()
    for _, o in ipairs(D.objs) do
        local c = o.cfg
        if c and c.talent and (c.enabled and NS.Talents.Pass(c) and NS.IsLiveGroup(NS.GroupOf(c)) or false) ~= o.loaded then return true end
        if c and o.loaded and o.resource and o.pipCount and (c.maxRule or c.charges) and NS.MaxStacks(c) ~= o.pipCount then return true end
    end
    return false
end

-- Preview: every enabled idle bar plays a sample timer while the options are
-- open or the groups are unlocked; live bars keep their real timers.
local previewDriver = CreateFrame("Frame")
local function PreviewTick()
    local t = GetTime()
    for i, o in ipairs(D.objs) do
        if not o.active then
            local len = 8 + (i - 1) * 3
            local left = len - (t % len)
            o.fill:SetMinMaxValues(0, len)
            o.fill:SetValue(left)
            if o.textBound then o:UnbindText() end
            NS.SetTimeText(o.time, TimeFmt(S(o)), left)
        end
    end
end

function D.UpdatePreview()
    local want = NS.optionsShown or not NS.db.locked
        -- the welcome window's last step shows the result with sample timers
        or NS.previewWanted or false
    NS.Castbars.SetPreview(want)
    if NS.Resources.forceShow ~= want then
        NS.Resources.forceShow = want
        NS.Resources.QueueLayout()
    end
    if want ~= D.preview then
        D.preview = want
        previewDriver:SetScript("OnUpdate", want and PreviewTick or nil)
        if not want then
            for _, o in ipairs(D.objs) do
                if not o.active then
                    o.fill:SetMinMaxValues(0, 1)
                    o.fill:SetValue(0)
                    if o.textBound then o:UnbindText() end
                    o.time:SetText("")
                end
            end
        end
    end
    D.Layout()
end

function D.SetLocked(on)
    if on then NS.Unlock.Exit() else NS.Unlock.Enter() end
    D.UpdatePreview()
    NS.Fire("refresh")
end

-- A spell's look changed (talent, proc, pet, spec): re-read the icons of
-- the bars that follow theirs, once per frame however many events came.
local iconsQueued
function D.RefreshIcons()
    iconsQueued = nil
    for _, o in ipairs(D.objs) do
        if o.cfg and D.Follows(o.cfg) then o.icon:SetTexture(D.IconOf(o.cfg)) end
    end
end
local iconEvents = CreateFrame("Frame")
for _, ev in ipairs({ "SPELL_UPDATE_ICON", "COOLDOWN_VIEWER_SPELL_OVERRIDE_UPDATED", "SPELLS_CHANGED",
    "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED" }) do
    pcall(iconEvents.RegisterEvent, iconEvents, ev)   -- an event this client lacks is skipped
end
-- only the player's own: other units' pets and specs (raids) don't change our icons
for _, ev in ipairs({ "PLAYER_SPECIALIZATION_CHANGED", "UNIT_PET" }) do
    pcall(iconEvents.RegisterUnitEvent, iconEvents, ev, "player")
end
function D.OnIconEvent(_, ev, unit)              -- (T-428: through the table, so /mab perf can time it)
    if ev == "UNIT_PET" and unit ~= "player" then return end
    if iconsQueued or not D.built then return end
    iconsQueued = true
    C_Timer.After(0, D.RefreshIcons)
end
iconEvents:SetScript("OnEvent", function(...) D.OnIconEvent(...) end)

-- (T-492) While a build waits for the game's spec data (D.Rebuild, before the login / reload
-- PLAYER_ENTERING_WORLD), the events that come with or after it try once more: the first one that finds it
-- initialized, out of combat, builds (in combat lockdown it keeps waiting). Off once built, or at that
-- PLAYER_ENTERING_WORLD (Core.lua rebuilds there when nothing is built, as before).
-- SPELLS_CHANGED comes often later: the frame is off long before (one test, no table, while it is on).
local specWaitFrame = CreateFrame("Frame")
local SPEC_WAIT_EVENTS = { "PLAYER_LOGIN", "SPELLS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED",
    "TRAIT_CONFIG_UPDATED" }
function D.SpecWait(on)
    if on == (D.specWaiting == true) then return end
    D.specWaiting = on and true or nil
    for _, e in ipairs(SPEC_WAIT_EVENTS) do
        if on then
            if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then specWaitFrame:RegisterEvent(e) end
        else
            specWaitFrame:UnregisterEvent(e)
        end
    end
end
specWaitFrame:SetScript("OnEvent", function(_, event)
    if D.built or D.loadPewDone or not D.ready then D.SpecWait(false) return end
    local init, cfg = NS.SpecInitialized(), D.TalentConfigID()
    -- (at most 6 timeline marks: SPELLS_CHANGED may come many times and the timeline has 48)
    D.specWaitMarks = (D.specWaitMarks or 0) + 1
    if NS.LoadMark and (D.specWaitMarks <= 6 or (init and cfg)) then
        NS.LoadMark("spec wait " .. event .. ": " .. (init and "initialized" or "not yet") .. ", spec " .. tostring(NS.SpecKey())
            .. ", talent config " .. (cfg and "known" or "unknown"))
    end
    if not (init and cfg) or InCombatLockdown() then return end
    D.SpecWait(false)
    D.rebuildWhy = "spec data ready (" .. event .. ")"
    D.Rebuild()
end)

-- (T-501) Makes the bar frames (CreateBar: the frame, its textures, font strings, status bar and cooldown, all
-- plain, hidden) into D.pool at ADDON_LOADED, where the game does not count the time; D.Rebuild takes them from
-- the pool. How many: the most bars any of this character's class's specs lists in the profile (each list entry
-- gets one bar object), capped; never more than the saved setup asks for. Only before the first build, out of
-- combat. Returns how many were made.
local PREMAKE_MAX = 80
function D.PreMake()
    if InCombatLockdown() or D.built or #D.objs > 0 then return 0 end
    local db = NS.db
    local specs = type(db) == "table" and rawget(db, "specs")
    local classID = select(3, UnitClass("player"))
    if type(specs) ~= "table" or type(classID) ~= "number" then return 0 end
    local okK, key = pcall(NS.SpecKey)
    -- (T-514) while the game's spec data is not initialized its spec index may be another spec's (a login:
    -- the T-492 wrong guess): the key the last build of THIS character ran with is the better guess; none
    -- saved (a first login), or not this class's: the game's, as before
    local predicted = okK and NS.SpecInitialized()      -- (T-527) a spec we trust: initialized data, or the saved key below
    if okK and not predicted then
        local last = NS.LastSpec and NS.LastSpec()
        local ln = tonumber(last)
        if type(last) == "string" and ln and math.floor(ln / 10) == classID and type(rawget(specs, last)) == "table" then
            key, predicted = last, true
        end
    end
    D.premadeSpec = okK and key or nil
    local sd = okK and rawget(specs, key)
    local most = 0
    -- (T-527) with a predicted spec, only its bar count (the spare frames of the other specs' longer lists were live
    -- memory for nothing): a spec switch or an options change that needs more makes them in RebuildBody (CreateBar),
    -- as ever; in combat that is a one-off hitch (frame creation is allowed there). No prediction: the longest list
    -- of the class, as before.
    -- (T-535) bar counts through NS.SpecBarCount: the live list's, or a packed list's saved count (no unpack, no data made)
    local pn = predicted and type(sd) == "table" and NS.SpecBarCount(key)
    if type(pn) == "number" then
        most = pn
    else
        for tag, spd in pairs(specs) do
            local n = tonumber(tag)
            if n and math.floor(n / 10) == classID and type(spd) == "table" then
                local bars = rawget(spd, "bars")
                local nb = type(bars) == "table" and #bars or NS.SpecBarCount(tag)
                if type(nb) == "number" and nb > most then most = nb end
            end
        end
    end
    if most > PREMAKE_MAX then most = PREMAKE_MAX end
    local made = 0
    for _ = #D.pool + 1, most do
        local o = CreateBar()
        o.f:Hide()                               -- (shown by Bar:Bind)
        D.pool[#D.pool + 1] = o
        made = made + 1
    end
    D.premade = made
    -- (T-508) the group frames too (D.Group: the anchor, its mover and the box, all named by group id, so not
    -- poolable: made for their ids). The groups of the spec the game says now, as the profile lists them
    -- (read only: NS.SpecData would make data); the login build's D.Group calls then find them. A spec that
    -- turns out another one, or a group made later, is made by D.Group in the rebuild as before.
    local madeG = 0
    local order = type(sd) == "table" and rawget(sd, "groupOrder")
    local groups = rawget(db, "groups")
    if type(order) == "table" and type(groups) == "table" then
        for _, gid in ipairs(order) do
            if type(gid) == "string" and groups[gid] and not D.groups[gid] then
                D.Group(gid)
                madeG = madeG + 1
            end
        end
    end
    D.premadeGroups = madeG
    -- (T-514) style the pre-made bars for that spec's saved list now, from the saved group styles only (Bar:PreStyle):
    -- bar i of the list is the i-th the build takes from the pool's end. Whatever the build finds different
    -- (another group, a changed style, another spec) it styles in full, as before.
    local styled = 0
    local bars = type(sd) == "table" and rawget(sd, "bars")
    -- (T-522) the screen scale the build will most likely see (saved by this character's last build): the pre-style
    -- measures its pixels with it (NS.PixelSize), so it makes the same sizes and the same look key as the build
    local predUI, predK = NS.LastScale()
    if type(bars) == "table" then
        NS.SetPredictedScale(predUI, predK)
        lookGen, lookOn, preKeys = lookGen + 1, true, true
        local okS, errS = pcall(function()
            for i = 1, math.min(#bars, #D.pool) do
                local cfg, o = bars[i], D.pool[#D.pool - i + 1]
                local gid = type(cfg) == "table" and cfg.group
                if o and type(gid) == "string" and D.groups[gid] and o:PreStyle(cfg, gid) then styled = styled + 1 end
            end
        end)
        lookOn = false
        NS.SetPredictedScale(nil)                -- (always: no later NS.PixelSize may answer for a guess)
        if not okS then NS.Error("pre-style", errS) end
        if styled == 0 then preKeys = false end
    end
    D.preStyled = styled
    -- (T-520) the screen scale the pre-style measured its pixels with: the predicted one when the character has a saved
    -- one, else the game's of this moment. The game may apply the UI scale after ADDON_LOADED (VARIABLES_LOADED /
    -- PLAYER_LOGIN); D.PreStyleRefresh styles again at PLAYER_LOGIN only if the real scale then differs.
    D.preScale, D.preK = predUI or UIParent:GetEffectiveScale(), predK or NS.PixelFactor()
    D.preScaleSaved = predUI ~= nil
    if styled > 0 then D.WatchScale() end
    return made, madeG, styled
end

-- (T-520) The look key holds pixel-exact sizes, which follow the effective scale. If it changed after the pre-style
-- (the UI scale cvar applied late) and before the first build, the pooled pre-styled bars are styled again for the
-- new scale: out of combat, same code, the key still checked in the build (a stale one would only cost a full style).
-- (T-522) The pre-style measured with the saved scale of the last build when there is one (D.PreMake), so on a
-- login with an unchanged UI scale nothing differs here. Events before PLAYER_LOGIN only note what they see (the
-- scale may still move): the decision is taken at PLAYER_LOGIN and by a later scale event, the last moment before
-- the first build. Every outcome is a load timeline mark (/mab perf load).
function D.PreStyleRefresh(event)
    if InCombatLockdown() or D.built or #D.objs > 0 or not D.preStyled or D.preStyled == 0 then return end
    local sc, k = UIParent:GetEffectiveScale(), NS.PixelFactor()
    local same = sc == D.preScale and k == D.preK
    local src = D.preScaleSaved and "predicted" or "measured at load"
    -- (T-527) "build": the first D.Rebuild that will bind is about to run (a spec-ready build can come before PLAYER_LOGIN,
    -- and the scale may have moved since the last event): decided now, no deferral
    if event == "PLAYER_LOGIN" or event == "build" then D.loginSeen = true end
    -- (T-564) a SAVED guess that differs at PLAYER_LOGIN or a later scale event is not acted on before the build:
    -- another addon may still set UIParent's scale to it (seen: 0.5333 at PLAYER_LOGIN, 0.64 set later, so a
    -- refresh there styled every bar for a scale that never reached the build). The build decides ("build" below).
    -- A guess measured at load (no saved scale) keeps the PLAYER_LOGIN decision as before.
    if D.loginSeen and event ~= "build" and D.preScaleSaved and not same then
        if NS.LoadMark then
            NS.LoadMark(("pre-style refresh deferred at %s: scale %.4f (predicted %.4f), decided at the build"):format(
                tostring(event), sc, D.preScale))
        end
        return
    end
    if not D.loginSeen then
        if NS.LoadMark and not same then
            NS.LoadMark(("pre-style refresh deferred at %s: scale %.4f (%s %.4f), decided at PLAYER_LOGIN"):format(
                tostring(event), sc, src, D.preScale))
        end
        return
    end
    if same then
        -- one "not needed" mark per login: a decision already marked at PLAYER_LOGIN is not repeated at the build
        if NS.LoadMark and not D.preDecided then
            NS.LoadMark(("pre-style refresh not needed at %s: scale as %s (%.4f)"):format(tostring(event), src, sc))
        end
        D.preDecided = true
        return
    end
    D.preDecided = true
    D.preScale, D.preK, D.preScaleSaved = sc, k, false
    local t0 = debugprofilestop()
    local n = 0
    lookGen, lookOn = lookGen + 1, true
    local ok, err = pcall(function()
        for _, o in ipairs(D.pool) do
            local cfg = o.preCfg
            local gid = cfg and cfg.group
            if cfg and type(gid) == "string" and D.groups[gid] and o:PreStyle(cfg, gid) then n = n + 1 end
        end
    end)
    lookOn = false
    if not ok then NS.Error("pre-style refresh", err) end
    D.preRefreshed = (D.preRefreshed or 0) + n            -- (shown on the count line of /mab perf load)
    if NS.LoadMark then
        NS.LoadMark(("pre-style refresh at %s: %d bars, %.1f ms (scale %.4f, was %s)"):format(
            tostring(event), n, debugprofilestop() - t0, sc, src))
    end
end

local scaleWatch
function D.WatchScale()
    if scaleWatch then return end
    scaleWatch = CreateFrame("Frame")
    scaleWatch:RegisterEvent("VARIABLES_LOADED")
    scaleWatch:RegisterEvent("PLAYER_LOGIN")
    scaleWatch:RegisterEvent("UI_SCALE_CHANGED")
    scaleWatch:RegisterEvent("DISPLAY_SIZE_CHANGED")
    scaleWatch:SetScript("OnEvent", function(self, event)
        if D.built then
            self:UnregisterAllEvents()
            return
        end
        local ok, err = pcall(D.PreStyleRefresh, event)
        if not ok then NS.Error("pre-style refresh", err) end
    end)
end

function D.Init()
    D.ready = true
    -- always start locked: unlock mode is for when you open it
    NS.Unlock.SetLocked(true)
    -- Rebuild makes the spec's groups (and waits if the spec isn't known yet)
    D.rebuildWhy = D.rebuildWhy or "D.Init"      -- (T-488)
    D.Rebuild()
end
