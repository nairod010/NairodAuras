-- Core: saved settings (NS.DEFAULTS and its migrations through DEFAULTS.version), per-spec bar lists, events and the slash command.
-- Owner: Responsive Rita (Core). Load: core, the first file of the .toc.
-- Must not: hook Blizzard code or frames, read auras, load a LoD part in combat (LoadPart refuses), write a global besides NairodCDMDB and the slash names.
local ADDON, NS = ...
local LT0 = { debugprofilestop and debugprofilestop() or 0, GetTime(), collectgarbage("count") }   -- (T-488) the first core line
NS.ADDON = ADDON                                -- (T-347) the core addon's name, always "NairodCDM": the options part reads the version through it

NS.TITLE = "|cff4fc3f7NairodCDM|r"

function NS.Print(...)
    print(NS.TITLE .. ":", ...)
end

-- Errors from code that handles secret values: BugGrabber can't record them (the game refuses error reports whose
-- locals hold secrets), so the message text alone is kept here, counted, and shown by /ncdm debug.
-- (T-634, audit T-628 A.2) At most 100 distinct messages are kept; after that every new one counts in the single
-- "(more distinct errors)" entry, so the table can't grow without bound in a long session (nothing is allocated for
-- them any more). NS.errTotal counts every call. The display list (the array part, read by /ncdm debug) keeps its 20.
NS.errors = {}
NS.errTotal = 0
do
    local MAX_KEYS = 100
    local OVERFLOW = "(more distinct errors)"
    local keys = 0                                 -- distinct messages stored (the overflow entry not counted)
    function NS.Error(where, err)
        NS.errTotal = NS.errTotal + 1
        local errors = NS.errors
        local msg = where .. ": " .. ((issecretvalue and issecretvalue(err)) and "<secret>" or tostring(err))
        local e = errors[msg]
        if e then
            e.n = e.n + 1
            return
        end
        if keys >= MAX_KEYS then
            msg = OVERFLOW
            e = errors[msg]
            if e then
                e.n = e.n + 1
                return
            end
        else
            keys = keys + 1
        end
        errors[msg] = { n = 1 }
        if #errors < 20 then errors[#errors + 1] = msg end
    end
end

-- (T-634, audit T-628 A.4) Silent-failure counters for the pcalls that are quiet by design (a secret value refused by
-- a widget, a game read that may throw): /ncdm debug shows how often each one failed. Nothing runs on success.
-- site must be a string literal; call only on a pcall failure branch.
NS.misses = {}
function NS.Miss(site)
    NS.misses[site] = (NS.misses[site] or 0) + 1
end

-- (T-488) The load timeline for /ncdm perf load (printed by Debug/Probe.lua, NS.PerfLoad). Plain numbers in
-- tables made once here (MAX marks, FRAMES frame samples): each mark keeps its name, debugprofilestop, GetTime
-- (the same within a frame), the frame number (OnUpdates seen so far), the Lua heap (collectgarbage("count"):
-- inside one of our handlers the delta is ours), InCombatLockdown and the profiler's PeakTime for this addon
-- (it covers finished ticks only: the mark after a peak frame shows it). A frame script counts the frames and
-- keeps each one's LastTime (T-492: it covers that frame's events before the script) until 3 s after the login / reload PLAYER_ENTERING_WORLD,
-- then removes itself: nothing runs after the load. (T-499) No addon memory read in any load tick
-- (UpdateAddOnMemoryUsage walks every addon and is counted against us): /ncdm perf load reads it when typed.
-- Marks come from Core.lua, Bars.lua and (T-505) the top of every core file
-- ("loaded: <the file before>": the heap delta on that line is that file's code, tables and frames, plus its parser garbage
-- when no collection ran between). (T-505) The printing (NS.PerfLoad) and the per-frame attribution are the diagnostics
-- part (Debug/Probe.lua, loaded on demand); the attribution runs only on a load /ncdm perf load trace asked for.
-- (T-501) per frame sample also: debugprofilestop (fWall), the OnUpdate's elapsed (fEl) and what of ours ran since
-- the sample before (fTop, a short text from Debug/Probe.lua's load attribution). The window closes 3 s of REAL time
-- (debugprofilestop) after that PLAYER_ENTERING_WORLD: on a /reload GetTime jumps by seconds between the first two
-- frames (build L: GetTime passed PEW + 3 s 330 ms after it), which closed it after 2 frames.
-- (T-505) MAX 96: every core file adds one mark (Data.lua ... Launcher.lua: "loaded: <the file before>")
local LT = { n = 0, fn = 0, frames = 0, open = true, MAX = 96, FRAMES = 120,
    name = {}, ms = {}, t = {}, frame = {}, heap = {}, combat = {}, peak = {}, kb = {}, fT = {}, fLast = {},
    fWall = {}, fEl = {}, fTop = {} }
for i = 1, LT.MAX do
    LT.name[i], LT.ms[i], LT.t[i], LT.frame[i], LT.heap[i], LT.combat[i], LT.peak[i], LT.kb[i] = false, 0, 0, 0, 0, false, false, false
end
for i = 1, LT.FRAMES do LT.fT[i], LT.fLast[i], LT.fWall[i], LT.fEl[i], LT.fTop[i] = 0, false, 0, 0, false end
local function LoadMetric(m)
    local E = Enum and Enum.AddOnProfilerMetric
    local P = C_AddOnProfiler
    if not (E and E[m] and P and P.GetAddOnMetric) then return false end
    local ok, v = pcall(P.GetAddOnMetric, ADDON, E[m])
    if ok and type(v) == "number" and not (issecretvalue and issecretvalue(v)) then return v end
    return false
end
local function LoadMarkAt(name, ms, t, heap, kb)
    local i = LT.n + 1
    if i > LT.MAX then return end
    LT.n = i
    LT.name[i], LT.ms[i], LT.t[i], LT.frame[i], LT.heap[i] = name, ms, t, LT.frames, heap
    LT.combat[i] = InCombatLockdown and InCombatLockdown() and true or false
    LT.peak[i] = LoadMetric("PeakTime")
    LT.kb[i] = kb or false
end
-- NS.LoadMark(name): one timeline mark (does nothing once the window is closed or full)
function NS.LoadMark(name)
    if not LT.open then return end
    LoadMarkAt(name, debugprofilestop and debugprofilestop() or 0, GetTime(), collectgarbage("count"))
end
function NS.LoadFrameNo() return LT.frames end
function NS.LoadTimeline() return LT end
LoadMarkAt("first core line (Core.lua)", LT0[1], LT0[2], LT0[3])
LT0 = nil
local ltFrame = CreateFrame("Frame")
ltFrame:SetScript("OnUpdate", function(self, elapsed)
    LT.frames = LT.frames + 1
    local now = GetTime()
    local wall = debugprofilestop and debugprofilestop() or 0
    if LT.fn < LT.FRAMES then
        local k = LT.fn + 1
        LT.fn = k
        LT.fT[k], LT.fLast[k], LT.fWall[k] = now, LoadMetric("LastTime"), wall
        LT.fEl[k] = type(elapsed) == "number" and elapsed or 0
        local A = NS.LoadAttribSample               -- (T-501, Debug/Probe.lua)
        if A then
            local okA, top = pcall(A)
            LT.fTop[k] = okA and top or false
        end
    end
    local pew = LT.pewWall
    if not pew then return end
    if not LT.afterPew then
        LT.afterPew = true
        NS.LoadMark("first frame after PEW")
    end
    if wall >= pew + 3000 then
        self:SetScript("OnUpdate", nil)
        if NS.LoadAttribStop then pcall(NS.LoadAttribStop) end
        -- (T-499) no addon memory read here: UpdateAddOnMemoryUsage walks every addon and its time was counted in
        -- this tick (build K reload: the 40.2 ms peak tick held only this mark). /ncdm perf load reads it on demand.
        -- (T-566) the scale is only shown here, no longer saved: the T-564 save at this mark stored the session's
        -- later scale (0.5333, set by another addon after the build without a scale event) while the load build
        -- saw 0.64, so every load predicted wrong. The load build saves it (Render/Bars.lua, NS.SaveLastScale).
        local sc = UIParent:GetEffectiveScale()
        local scTxt = (type(sc) == "number" and not (issecretvalue and issecretvalue(sc))) and ("%.4f"):format(sc) or "?"
        LoadMarkAt("settled (PEW + 3 s), scale " .. scTxt, wall, now, collectgarbage("count"))
        LT.over50, LT.over100 = LoadMetric("CountTimeOver50Ms"), LoadMetric("CountTimeOver100Ms")
        LT.open = false
    end
end)

-- (T-425) A wake: one call of fn(now) at a GetTime time, through C_Timer (no OnUpdate between).
--   local w = NS.NewWake(name, fn)
--   w:At(t)   fn(now) once, when GetTime() >= t (t is an absolute GetTime). The earliest pending time
--             wins: an At later than the pending due does nothing.
--   w:Stop()  drops the pending call.
--   w.due     the pending time, or nil (read-only for callers).
-- One stable Fire closure per wake; an arm is one C_Timer.After with it (no closure or table per arm).
-- An earlier arm that was superseded or stopped still fires: Fire ignores it (now < due - 0.001, or
-- no due; w.armed counts the arms in flight, so an early last one arms again). due is cleared before fn runs, so fn may arm again; fn runs under pcall and an error
-- goes to NS.Error("wake " .. name). Plain numbers only (GetTime). NS.wakes lists every wake (Probe).
NS.wakes = {}
local function Arm(self, t)
    self.armed = self.armed + 1
    local delay = t - GetTime()
    C_Timer.After(delay > 0 and delay or 0, self.fire)
end
local function WakeAt(self, t)
    local d = self.due
    if d and d <= t then return end
    self.due = t
    Arm(self, t)
end
local function WakeStop(self)
    self.due = nil
end
function NS.NewWake(name, fn)
    local w = { name = name, fn = fn, due = nil, armed = 0, At = WakeAt, Stop = WakeStop }
    w.fire = function()
        w.armed = w.armed - 1
        local d = w.due
        if not d then return end
        local now = GetTime()
        if now < d - 0.001 then
            -- a stale arm (a later At was superseded by an earlier one); if it was the last one in
            -- flight (C_Timer came early), arm again so the pending call is never lost
            if w.armed <= 0 then Arm(w, d) end
            return
        end
        w.due = nil
        local ok, err = pcall(w.fn, now)
        if not ok then NS.Error("wake " .. tostring(w.name), err) end
    end
    NS.wakes[#NS.wakes + 1] = w
    return w
end

-- (T-471) SPELL_UPDATE_COOLDOWN comes about 17 times a second in combat and Cooldowns, Items and Castbars all
-- want it. One frame receives it here and hands it on, in a fixed order, to the modules that subscribed:
--   NS.CdEvent.On(name, tbl, key)   name is "cd", "items" or "cast"; the handler is tbl[key], looked up at every
--                                   event (so /ncdm perf's wrappers time it) and called as tbl[key](frame, event,
--                                   spellID, baseSpellID, category)
--   NS.CdEvent.Off(name)            the module needs the event no more
-- The event is registered only while at least one module is subscribed. The three arguments go through
-- untouched (they may be secret: nothing here compares or indexes them). A handler that fails is logged
-- (NS.Error) and does not stop the others, as three frames used to be independent.
-- The order is the order of the old frames' handlers by the spec of T-471: Cooldowns, Items, Castbars.
local CD_ORDER = { "cd", "items", "cast" }
local cdTbl, cdKey = {}, {}
local cdOn = 0                  -- how many are subscribed
local cdFrame = CreateFrame("Frame")
NS.CdEvent = {}
local function CdDispatch(self, event, a, b, c)
    for i = 1, 3 do
        local name = CD_ORDER[i]
        local t = cdTbl[name]
        if t then
            local ok, err = pcall(t[cdKey[name]], self, event, a, b, c)
            if not ok then NS.Error("cooldown event " .. name, err) end
        end
    end
end
function NS.CdEvent.On(name, tbl, key)
    if CD_ORDER[1] ~= name and CD_ORDER[2] ~= name and CD_ORDER[3] ~= name then return end
    if type(tbl) ~= "table" or type(key) ~= "string" then return end
    if not cdTbl[name] then cdOn = cdOn + 1 end
    cdTbl[name], cdKey[name] = tbl, key
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid("SPELL_UPDATE_COOLDOWN") then
        cdFrame:RegisterEvent("SPELL_UPDATE_COOLDOWN")      -- a second call for a registered event does nothing
    end
end
function NS.CdEvent.Off(name)
    if not cdTbl[name] then return end
    cdTbl[name], cdKey[name] = nil, nil
    cdOn = cdOn - 1
    if cdOn <= 0 then
        cdOn = 0
        cdFrame:UnregisterEvent("SPELL_UPDATE_COOLDOWN")
    end
end
cdFrame:SetScript("OnEvent", CdDispatch)
NS.cdEventFrame = cdFrame       -- read by Debug/Probe.lua

-- (T-471) one shared one-frame flush for Cooldowns and Items. A module marks it (NS.CdFlush.Mark("cd" | "items")) in
-- the frame its event came; the OnUpdate runs after the frame's events and before the draw, removes itself first,
-- then runs the marked modules' Flush in the order Cooldowns, Items (what the two one-frame scripts did; each
-- Flush still tests its own flags). The Flush functions are looked up on the module tables at run time.
local flushOn, flushCd, flushIt = false, false, false
local cdFlushFrame = CreateFrame("Frame")
NS.CdFlush = {}
local function CdFlushScript(self)
    self:SetScript("OnUpdate", nil)
    flushOn = false
    local doCd, doIt = flushCd, flushIt
    flushCd, flushIt = false, false
    if doCd then
        local C = NS.Cooldowns
        if C then
            local ok, err = pcall(C.Flush)
            if not ok then NS.Error("cooldown flush", err) end
        end
    end
    if doIt then
        local I = NS.Items
        if I then
            local ok, err = pcall(I.Flush)
            if not ok then NS.Error("items flush", err) end
        end
    end
end
function NS.CdFlush.Mark(name)
    if name == "cd" then flushCd = true elseif name == "items" then flushIt = true else return end
    if not flushOn then
        flushOn = true
        cdFlushFrame:SetScript("OnUpdate", CdFlushScript)
    end
end
NS.cdFlushFrame = cdFlushFrame      -- read by Debug/Probe.lua

-- T-327: the seams between this core and the options part (UI/*.lua, later a
-- LoadOnDemand addon). The core never calls NS.Options / NS.Welcome / NS.Probe
-- directly: it fires events the part listens to, reads flags the part sets, and
-- goes through the stubs below that load the part (out of combat only) first.
--
-- NS.On(event, fn) adds a listener, NS.Fire(event, ...) runs them (each under
-- pcall; a failure goes to NS.Error). Nobody listening: Fire does nothing and
-- allocates nothing. Events:
--   "refresh"         something the options window shows changed (spec, talents,
--                     catalog, lock state): redraw once
--   "profileChanged"  the active profile was switched, renamed, reset or deleted
-- Listeners are never removed; the options part registers once, when it loads.
local listeners = {}
function NS.On(event, fn)
    if type(event) ~= "string" or type(fn) ~= "function" then return end
    local list = listeners[event]
    if not list then
        list = {}
        listeners[event] = list
    end
    list[#list + 1] = fn
end

function NS.Fire(event, ...)
    local list = listeners[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then NS.Error("event " .. event, err) end
    end
end

-- Flags the part keeps up to date (plain booleans; nothing secret):
--   NS.optionsShown   the options window is shown (UI/Options/Window.lua OnShow / OnHide)
--   NS.previewWanted  the welcome window's last screen wants the sample timers (UI/Welcome.lua)
--   NS.guideState.shown / .offerShown  the welcome window / the "Set up?" offer is on screen
NS.optionsShown = false
NS.previewWanted = false

-- Groups (each with its own position and look) are shared by every spec; the bar list is per spec, because the
-- Tracked Bars (and their cooldown IDs) are. Each bar names the group it sits in.
NS.DEFAULTS = {
    version = 16,
    -- T-153: the specs (tostring of the key) whose stack was laid out again with the room for
    -- the icon stack counts (Layouts.lua CatchUpStackRoom)
    roomSpecs = {},
    locked = true,
    hideBlizzard = true,
    -- T-690 / T-713: who draws the tracked-bar groups while EllesmereUI's CDM is loaded: "eui" (default) = it does,
    -- "ncdm" = we do (the opt-in). Without that module we always draw them (Data.lua IsLiveGroup, Mirror.lua WantHidden).
    trackedBy = "eui",
    -- T-714: the power and class resource bars the same way: "eui" = EllesmereUI's Resource Bars draw them while that
    -- module is loaded, "ncdm" = we do. Without it we always draw them (Features/Resources.lua). New key: Merge fills it.
    resourcesBy = "eui",
    -- (T-481) the cooldown time text follows the cooldown rate (modRate) like the action buttons; the fill and
    -- the swipe stay on real time. Merge fills the key into older profiles, so no migration.
    cdRateText = true,
    -- a new group's starting position and look
    pos = { point = "CENTER", x = 0, y = -180 },
    style = {
        width = 220,
        height = 22,
        spacing = 2,
        grow = "DOWN",          -- "DOWN" | "UP"
        hideIdle = true,        -- hide a bar while its aura is not up
        collapse = true,        -- hidden bars give up their slot

        texture = "Blizzard",
        bgTexture = "Flat",
        fillColor = { 0.30, 0.65, 1.00, 1 },
        bgColor = { 0, 0, 0, 0.55 },
        classColor = false,
        reverseFill = false,
        spark = true,

        border = true,
        borderSize = 1,
        borderColor = { 0, 0, 0, 1 },

        showIcon = true,
        iconSide = "LEFT",      -- "LEFT" | "RIGHT"

        font = "Friz Quadrata TT",
        fontSize = 12,
        outline = "OUTLINE",    -- "" | "OUTLINE" | "THICKOUTLINE"
        showName = true,
        showTime = true,
        timeFormat = "dec1",    -- "dec1" | "dec0" | "mmss" | "mmss1" | "short" ("blizzard" in old saves reads as "dec0")
        iconTimerAuto = false,  -- (T-664) icon groups: the time text is iconTimerPct % of the icon height, not iconFontSize
        iconTimerPct = 40,      -- (T-664) 20..80
        showStacks = true,
        stackSize = 13,

        display = "bars",       -- "bars" | "icons" | "resources" | "text"
        iconSize = 36,
        iconZoom = 7,           -- % cropped off the icon art (on top of the rim trim, Data.lua NS.IconCoords)
        iconSpacing = 4,
        perRow = 8,
        growH = "RIGHT",        -- icons: "RIGHT" | "LEFT" | "CENTER" (columns: new columns "RIGHT" | "LEFT")
        growV = "DOWN",         -- icon rows: "DOWN" | "UP" (columns: icons "DOWN" | "UP" | "CENTER")
        -- iconFlow = "COLUMN": icons in columns instead of rows (Data.lua NS.IconLayout)
        iconSwipe = true,
        -- buffs' and debuffs' swipe starts clear and darkens as the aura runs
        -- out (the Cooldown widget's reverse); cooldowns, items and totems start dark
        buffSwipeReverse = true,
        iconTimeText = true,
        iconDesaturate = true,
        iconDarken = 0,         -- (T-665) 0..80 %: the icon also dims while it shows the cooldown grey (needs iconDesaturate)
        -- a cooldown icon the game swapped for another, ready spell (a talent or
        -- buff turns Summon Darkglare into something else) stays in colour
        iconSwapColor = true,
        bigStackSize = 0,      -- big stack numbers: 0 = half the icon size

        pandemicStyle = "border",   -- "border" | "dots" | "flash"
        pandemicColor = { 1, 0.85, 0.1, 1 },
        pandemicThickness = 2,
        pandemicLines = 4,      -- pixel glow / autocast marks
        pandemicLength = 0,     -- pixel glow line length in px (0: auto)
    },
    specs = {},
    -- where name / duration / stacks sit: one layout for all bars, one for all
    -- icons (Text layout page). pos: a point, "ABOVE*", "BELOW*", "OUTLEFT",
    -- "OUTRIGHT", or (bars) "ICON:<point>" for a spot on the bar's icon
    textLayout = {
        bars = {
            name = { pos = "LEFT", x = 4, y = 0 },
            time = { pos = "RIGHT", x = -4, y = 0 },
            stacks = { pos = "ICON:BOTTOMRIGHT", x = -1, y = 2 },
        },
        icons = {
            name = { pos = "BELOW", x = 0, y = -2, show = false },
            time = { pos = "CENTER", x = 0, y = 0 },
            -- T-153: above the icon, top right (the count sat over the time). T-221: x -2 (was -5):
            -- the count grows from its centre since T-219, and -2 puts it on the icon's centre
            stacks = { pos = "ABOVERIGHT", x = -2, y = -8 },
        },
    },
    -- the glow and pandemic looks, global (the defaults; groups and auras may have their own)
    glowLook = { style = "proc", color = { 1, 0.85, 0.1, 1 }, thickness = 2, lines = 4, length = 0, lap = 3 },
    pandemicLook = { style = "border", color = { 1, 0.85, 0.1, 1 }, thickness = 2, lines = 4, length = 0, lap = 3 },
    -- the player's power bar and class resource (Resources.lua)
    resources = {
        visibility = "always",      -- "always" | "combat" | "combatOrTarget"
        smooth = true,
        texture = "NCDM Smooth",
        bgTexture = "Flat",
        bgColor = { 0, 0, 0, 0.6 },
        border = true,
        borderSize = 1,
        borderColor = { 0, 0, 0, 1 },
        font = "Fira Sans",
        fontSize = 12,
        outline = "OUTLINE",
        -- T-239: textX / textY nudge a bar's text from its textPos spot (power, class, mana, souls, stagger)
        -- T-667: widthFrom "essential" = the main icon row's width, live; textColor = the value's colour
        power = { enabled = true, width = 240, height = 14, text = "auto", textPos = "CENTER", textX = 0, textY = 0,
            widthFrom = "manual", textColor = { 1, 1, 1, 1 },
            colorByType = true, color = { 0.30, 0.65, 1.00, 1 }, pos = { point = "CENTER", x = 0, y = -210 } },
        -- T-200: look "segments" (one cell per point, the default) or "bar" (one bar with
        -- divider lines between the points; a Death Knight's runes always use segments)
        class = { enabled = true, width = 240, height = 10, gap = 3, widthFrom = "manual", showText = false, textPos = "CENTER", textX = 0, textY = 0,
            look = "segments", dividerWidth = 1, dividerColor = { 0, 0, 0, 1 },
            colorByType = true, color = { 1.00, 0.82, 0.20, 1 }, pos = { point = "CENTER", x = 0, y = -192 } },
        -- T-200: three lists on `power`, `mana` and `class`. Their default is nil on purpose (nil
        -- = empty): a default list would merge into a saved one, so none is declared here.
        --   amountColors = { { at = 50, unit = "percent"|"value", color = {r,g,b,a} }, ... }
        --       from `at` up the bar takes `color`; below the lowest step it keeps its normal colour.
        --   buffColors = { { spell = <spellID>, color = {r,g,b,a}, off = true|nil }, ... }
        --       list order is the priority (the first is highest); a buff colour beats an amount colour.
        --   lines = { { at = 50, unit = "percent"|"value", width = 2, color = {1,1,1,0.8},
        --               reached = {r,g,b,a}|nil, off = true|nil }, ... }
        --       a line across the bar; `reached` is the line's colour once the bar is full to it.
        -- "value" = points for the class resource (3 shards), the raw number for power and mana.
        -- T-211: per-point colours of the class resource, on `class` only; nil = none, so no default
        -- list is declared here:
        --   points = { [key] = { rules = {...}, charged = { on, color }, runes = { on, ready,
        --                        recharging, soonest }, regen = { on, color } } }
        --   key: NS.Resources.ClassKey(): "SoulShards" | "ComboPoints" | "HolyPower" | "Chi" |
        --        "ArcaneCharges" | "Essence" | "Runes" (settings are per resource, shared by specs).
        --   rules = { { which = "fixed"|"newest"|"next", point = N, color = {r,g,b,a},
        --               buff = spellID|nil, off = true|nil }, ... }   the first rule that applies wins;
        --        a rule with `buff` applies only while that buff is up; they beat the amount colours.
        --   charged (combo points), runes (per rune state), regen (the refilling essence point).
        -- the Soul Fragments bar (Devourer Demon Hunter, Resources.lua): the stacks
        -- towards Void Metamorphosis, or towards Collapsing Star while in it. The
        -- spec's class resource, so ON by default (a saved profile whose power bar is
        -- off gets it off: Prepare). No pos: the automatic place above the Fury bar.
        -- text: "full" ("32 / 50"), "value" ("32") or "none"; colorReady at the maximum
        -- (Void Metamorphosis can be used / Collapsing Star can be cast), colorStar
        -- while in Void Metamorphosis
        souls = { enabled = true, width = 240, height = 12, text = "full", textPos = "CENTER", textX = 0, textY = 0,
            color = { 0.45, 0.35, 0.95, 1 }, colorReady = { 0.80, 0.60, 1.00, 1 },
            colorStar = { 0.30, 0.70, 1.00, 1 } },
        -- the Arcane Salvo bar (Arcane Mage, Resources.lua BuildSalvo, T-252/T-255): the buff's stacks
        -- as one smooth bar. text: "full" ("12 / 30"), "value" ("12") or "none". No pos: the
        -- automatic place right above the class resource
        salvo = { enabled = true, width = 240, height = 12, text = "full", textPos = "CENTER", textX = 0, textY = 0,
            color = { 0.85, 0.45, 1.00, 1 } },
        -- extra bars, off for everyone (Resources.lua). No default pos: nil = the
        -- automatic place, 1 pixel above the bar under it (a default table would
        -- merge into a plain place saved later)
        mana = { enabled = false, width = 240, height = 10, text = "auto", textPos = "CENTER", textX = 0, textY = 0,
            colorByType = true, color = { 0.18, 0.47, 1.00, 1 } },
        stagger = { enabled = false, width = 240, height = 10, text = "value", textPos = "CENTER", textX = 0, textY = 0,
            -- the colour of the stagger level: color below 30% of the player's health,
            -- colorMid from 30%, colorHigh from 60% (Blizzard's limits)
            color = { 0.52, 1.00, 0.52, 1 }, colorMid = { 1.00, 0.84, 0.25, 1 },
            colorHigh = { 1.00, 0.32, 0.28, 1 } },
        -- the Doom Winds bar (Enhancement, DoomWinds.lua): the cards or stacks left to
        -- the next proc; color normally, colorDue when a proc is due. No pos: it takes
        -- the automatic place above the bar under it, like the extra mana / Stagger bar
        doomwinds = { enabled = false, width = 240, height = 12,
            textX = 0, textY = 0,       -- T-253: the text's nudge (-60..60), dragged in the options sample
            color = { 0.30, 0.65, 1.00, 1 }, colorDue = { 1.00, 0.82, 0.20, 1 } },
        -- the Dominion of Argus bar (Demonology, Dominion.lua): five segments, one per
        -- demon, each draining its own time (height = the segments'); under them a strip
        -- of its own, timerHeight high, in colorTimer, that drains with the portal.
        -- No pos: the automatic place above the bar under it.
        -- display: "demons" (segments and the strip) or "timer" (one bar: portal time
        -- left, demons summoned). count, for "demons": "both" ("2 / 5": active /
        -- summoned), "active", "summoned" or "none"; any other value counts as the default
        dominion = { enabled = false, width = 240, height = 12, gap = 3, timerHeight = 4,
            display = "demons", count = "both",
            textX = 0, textY = 0,       -- T-253: the number's nudge (-60..60), dragged in the options sample
            color = { 0.58, 0.85, 0.25, 1 }, colorTimer = { 1.00, 0.70, 0.20, 1 } },
    },
    -- the player cast bar and the GCD bar (Castbars.lua)
    castbars = {
        cast = {
            enabled = true, keepBlizzard = false, alwaysShow = false,
            -- no pos: above the resource bars (Castbars.lua CB.CastPos); not a
            -- default table, which would be merged into a position set by hand
            width = 240, height = 20, widthFrom = "manual",    -- T-667: "essential" = the main icon row's width
            showIcon = true, iconRight = false, iconDivider = true, iconSize = 0, iconX = 0, iconY = 0,
            texture = "NCDM Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 },
            classColor = false, color = { 0.90, 0.73, 0.27, 1 }, fillAlpha = 1,
            gradient = false, gradientColor = { 0.20, 0.20, 0.80, 1 }, gradientDir = "HORIZONTAL",
            spark = true,
            border = true, borderSize = 1, borderColor = { 0, 0, 0, 1 },
            font = "Fira Sans", outline = "OUTLINE",
            showName = true, nameSize = 11, nameX = 0, nameY = 0, nameSide = "LEFT", nameColor = { 1, 1, 1, 1 },
            showRank = false, fitName = false,
            showTimer = true, timerSize = 11, timerX = 0, timerY = 0, timerSide = "RIGHT", timerColor = { 1, 1, 1, 1 },
            totalTime = false,
            ticks = true, tickColor = { 1, 1, 1, 0.7 }, lastTick = false, lastTickColor = { 1, 0.82, 0, 0.95 },
            tickCounts = {},
            gcdLine = false, gcdLineColor = { 1, 0.82, 0, 0.95 },
            empowerColors = false, rangeGray = false,
            channelColorOn = false, channelColor = { 0.30, 0.80, 0.30, 1 },
            lockedColorOn = false, lockedColor = { 0.50, 0.50, 0.50, 1 },
            latency = false, latencyText = false, latencyColor = { 0.84, 0.29, 0.29, 1 },
            craftTotal = false, craftMerge = false,
        },
        gcd = {
            enabled = false, alwaysShow = false, instanceOnly = false, instantOnly = false,
            width = 240, height = 6, pos = { point = "CENTER", x = 0, y = -268 },
            orientation = "HORIZONTAL", deplete = false,
            texture = "NCDM Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 },
            classColor = false, color = { 0.27, 0.73, 0.90, 1 }, fillAlpha = 1,
            gradient = false, gradientColor = { 0.20, 0.20, 0.80, 1 }, gradientDir = "HORIZONTAL",
            spark = false, border = true, borderSize = 1, borderColor = { 0, 0, 0, 1 }, strata = "MEDIUM",
        },
    },
    -- groups[id] = { name, pos, style }; each spec lists its own (Data.lua)
    groups = {},
    nextGroup = 1,
    classes = {},
    nextUID = 1,
}

local function Merge(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            -- colour arrays are copied whole only when missing
            if #v > 0 then
                if #dst[k] == 0 then for i = 1, #v do dst[k][i] = v[i] end end
            else
                Merge(dst[k], v)
            end
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

NS.Merge = Merge

function NS.CopyTable(t)
    local c = {}
    for k, v in pairs(t) do c[k] = type(v) == "table" and NS.CopyTable(v) or v end
    return c
end

-- Deep copy of a table; anything else (nil, a number, a string, a boolean) comes back as it
-- is, so it can copy a value that may or may not be a table. NS.CopyTable wants a table.
function NS.Copy(v)
    if type(v) == "table" then return NS.CopyTable(v) end
    return v
end

-- a plain list (1..n) copied one level deep
function NS.CopyList(t)
    local out = {}
    for i, v in ipairs(t) do out[i] = v end
    return out
end

-- are two values equal, tables compared by content (same keys, equal values), deep.
-- For plain saved data only (settings, positions, id lists): == on a secret value errors, so
-- never use it on aura, cooldown or power values.
function NS.SameTable(a, b)
    if a == b then return true end
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not NS.SameTable(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

----------------------------------------------------------------------------
-- Profiles
--   NairodCDMDB = {
--       profiles = { [name] = { every setting: groups, auras, looks... } },
--       chars    = { ["Name - Realm"] = profile name },
--       optScale, unlock      -- interface preferences, account-wide
--   }
-- NS.db is the active profile, NS.acct the whole table. A character with no
-- profile picked uses "Default".
----------------------------------------------------------------------------

-- welcome: an old account key (the welcome window used to be due by it). It is
-- no longer used and is cleared at load; it stays in this list so that an old
-- save without a profiles table does not move it into the profile. Whether the
-- welcome window is due now comes from the profile: NS.WelcomeDue, below.
local ACCOUNT_KEYS = { optScale = true, minimap = true, uiFont = true, uiAccent = true, customMedia = true, unlock = true, probe = true, profiles = true, chars = true,
    welcome = true,
    -- T-267 (UI/Styles.lua): the saved styles, the name of the default one, and the version of that data
    styles = true, defaultStyle = true, styleVersion = true,
    -- T-308: false = a new spec is not set up by itself with the default style (absent = on, once a default is set)
    styleAutoBuild = true,
    -- T-505: true = the next load runs with the diagnostics part's load attribution (/ncdm perf load trace), one load only
    loadTrace = true,
    -- T-514: { ["Name - Realm"] = spec key } the spec each character's last build ran for (NS.LastSpec)
    lastSpec = true,
    -- T-522: { ["Name - Realm"] = { ui = UIParent effective scale, k = pixel factor } } of each character's last build (NS.LastScale)
    lastScale = true,
    -- T-537 (design T-528): 1 once the account's migration session ended; the profiles not in use, packed
    -- ({ [name] = { s, users, v[, staged] } }); packed strings set aside by the conflict rule ({ [name] = { s, at } })
    packVersion = true, packedProfiles = true, packedKept = true,
    -- T-550: one plain line, what the last logout's spec sweep did (shown by /ncdm perf mem; nothing decides on it)
    packLastLogout = true,
    -- T-690 window prefs {fold,onlyOn,sideFolded,lastSeen,newsAuto,accentFrom,fontFrom,euiSkin,euiUnlock}: missing = default; read (optUI or {}).x
    optUI = true }

local function CharKey()
    return (UnitName("player") or "?") .. " - " .. (GetRealmName() or "?")
end

-- T-84: summons saved as target / player aura bars become totem bars, once per
-- profile. Done here, not in Data.lua's per-bar Upgrade (which only sees the
-- spec being played): every spec and class list of the profile is reached. The
-- flag stops a later choice by the player being undone; a profile that is
-- imported or copied in has the flag of its source, so an old one is repaired.
function NS.FixSummons(p)
    if p.summonsFixed83 or not (NS.RepairSummonBars and NS.Catalog) then return end
    p.summonsFixed83 = true
    NS.RepairSummonBars(p)
end

-- (T-656) The packed strings a profile table holds itself (its spec lists, active or staged, and the strings its
-- conflict rule set aside) take the current tag (NS.PackRetag: an older "<CAPS>P1:" tag becomes "NCDMP1:"; the
-- checksum covers the body only, so each string reads back the same). Idempotent. Returns how many changed.
local function RetagProfile(p)
    local n = 0
    if type(p) ~= "table" or not NS.PackRetag then return n end
    for _, key in ipairs({ "packedSpecs", "packedKept" }) do
        local t = rawget(p, key)
        if type(t) == "table" then
            for _, slot in pairs(t) do
                local s = type(slot) == "table" and rawget(slot, "s")
                if type(s) == "string" then
                    local s2, changed = NS.PackRetag(s)
                    if changed then
                        slot.s = s2
                        n = n + 1
                    end
                end
            end
        end
    end
    return n
end

-- defaults and migrations for one profile
local function Prepare(p)
    -- T-656 (version 14): first, before anything below reads a packed list, the strings of this profile take the
    -- current tag (a profile from a packed string meets this when it is used; LoadStore did the store's own)
    if (p.version or 0) < 14 then RetagProfile(p) end
    -- T-537 (design T-528 §1 row 2): a profile that has steps to run gets every packed spec list back first, so a
    -- step that touches bars meets them all (the logout packs them again). Only active slots: staged ones are copies.
    local ps = rawget(p, "packedSpecs")
    if type(ps) == "table" then
        for k, slot in pairs(ps) do      -- (a slot with no string holds nothing: dropped)
            if type(slot) ~= "table" or type(rawget(slot, "s")) ~= "string" then ps[k] = nil end
        end
        if (p.version or 0) < NS.DEFAULTS.version and NS.UnpackSpecIn then
            local keys = {}
            for k in pairs(ps) do keys[#keys + 1] = k end
            for _, k in ipairs(keys) do NS.UnpackSpecIn(p, k) end
        end
    end
    -- T-148: a profile saved before the Soul Fragments bar whose power bar is off
    -- (that player wants none of our resource bars) gets the new bar off too; any
    -- other profile gets it on by the defaults. Before the defaults are merged:
    -- afterwards "no souls table yet" can't be told any more.
    local res = p.resources
    if type(res) == "table" and type(res.souls) ~= "table"
        and type(res.power) == "table" and res.power.enabled == false then
        res.souls = { enabled = false }
    end
    -- T-153 / T-155 / T-156 / T-157 / T-158 (versions 4 to 8): the icon stack count moves above the
    -- icon, onto its top border (ABOVERIGHT, -2, -5), and settles at -5, -8 (T-158). Only a
    -- profile whose count is still exactly a former default (bottom right -1, 2 before T-153;
    -- above the icon 0, 0 in T-153; -2, -5 in T-155; -2, -2 in T-156; -4, -7 in T-157) follows,
    -- in one step whatever version it comes from; one the player placed is left alone.
    -- Before the defaults are merged.
    if (p.version or 0) < 8 then
        local tl = type(p.textLayout) == "table" and p.textLayout.icons
        local st = type(tl) == "table" and tl.stacks
        if type(st) == "table" and ((st.pos == "BOTTOMRIGHT" and st.x == -1 and st.y == 2)
            or (st.pos == "ABOVERIGHT" and ((st.x == 0 and st.y == 0) or (st.x == -2 and st.y == -5)
                or (st.x == -2 and st.y == -2) or (st.x == -4 and st.y == -7)))) then
            tl.stacks = NS.CopyTable(NS.DEFAULTS.textLayout.icons.stacks)
        end
        p.version = 8
    end
    -- T-174 (version 9): the source "cdm" (a copy of the Cooldown Manager's Tracked Bar)
    -- is gone: every bar of the profile with that source or none becomes a totem,
    -- target or player bar (NS.FixCdmBar through NS.RepairCdmBars). Like NS.FixSummons it
    -- needs Data.lua and the Catalog (the game's own harmful / summon answers); Prepare
    -- runs at ADDON_LOADED, when every file is loaded, but if they were not, the version
    -- stays below 9 and the next Prepare tries again. Data only, no frames.
    if (p.version or 0) < 9 and NS.RepairCdmBars and NS.Catalog then
        NS.RepairCdmBars(p)
        p.version = 9
    end
    -- T-182 (version 10): a cooldown icon still as imported whose spell puts a debuff on the
    -- target gets the gold swipe on the target (NS.ConvertDebuffBars). The game's aura list is
    -- of the spec played, so a bar it can't decide is left (debuffChecked unset) and looked at
    -- again by NS.ConvertDebuffBars(db) when that spec is played; the version moves on anyway.
    if (p.version or 0) < 10 and NS.ConvertDebuffBars and NS.Catalog then
        local okC, errC = pcall(NS.ConvertDebuffBars, p)
        if not okC then NS.Error("migration v10 debuff swipes", errC) end
        p.version = 10
    end
    -- T-221 (version 11): the stack count, centred since T-219, moves 3 to the right (x -5 -> -2) to
    -- sit on the icon's centre. Only a profile whose count is still exactly the old default
    -- (ABOVERIGHT, -5, -8) follows; one the player placed anywhere else is left alone.
    if (p.version or 0) < 11 then
        local tl = type(p.textLayout) == "table" and p.textLayout.icons
        local st = type(tl) == "table" and tl.stacks
        if type(st) == "table" and st.pos == "ABOVERIGHT" and st.x == -5 and st.y == -8 then
            tl.stacks = NS.CopyTable(NS.DEFAULTS.textLayout.icons.stacks)
        end
        p.version = 11
    end
    -- T-537 (version 12): the profile may hold packed spec lists (p.packedSpecs, design T-528 §2.1). Nothing to
    -- change in the data; older versions ignore the key (their SpecData sees a stub { groupOrder } as empty).
    if (p.version or 0) < 12 then
        p.version = 12
    end
    -- T-632 (version 13): the 2.0.0 rename of the saved names. T-656: the 1.x names are no longer read (user
    -- choice), so the step only keeps the order of the versions.
    if (p.version or 0) < 13 then
        p.version = 13
    end
    -- T-656 (version 14): the packed strings' new tag, done at the top of Prepare (RetagProfile) before any unpack.
    if (p.version or 0) < 14 then
        p.version = 14
    end
    -- T-713 (version 15): EllesmereUI's CDM draws the tracked bars by default (user decision 10). Until now "ncdm" could only
    -- be the old default (Merge wrote it; the chooser was only in one test build), so it becomes "eui". Before the defaults merge.
    if (p.version or 0) < 15 then
        if p.trackedBy == "ncdm" then p.trackedBy = "eui" end
        p.version = 15
    end
    Merge(p, NS.DEFAULTS)
    NS.DataInit(p)
    -- 1.5: the pandemic look was per group: keep the first group's
    if not p.lookMoved15 then
        p.lookMoved15 = true
        local first
        for _, g in pairs(p.groups) do first = first or g end
        local s = first and first.style
        if s and s.pandemicStyle then
            local L = p.pandemicLook
            L.style, L.thickness = s.pandemicStyle, s.pandemicThickness or L.thickness
            L.lines, L.length, L.lap = s.pandemicLines or L.lines, s.pandemicLength or L.length, s.pandemicLap or L.lap
            if s.pandemicColor then L.color = NS.CopyTable(s.pandemicColor) end
        end
    end
    NS.FixSummons(p)
    return p
end

----------------------------------------------------------------------------
-- (T-537) The packed store (design T-528 rev. 3 §2.1, §3, §4). Profiles not in use and the bar lists of specs not
-- played are kept as one string each (Core/Pack.lua), so the save holds fewer live tables:
--   NairodCDMDB.packedProfiles[name] = { s, users, v[, staged] }    the profile itself is out of .profiles
--   p.packedSpecs[key]                = { s, n, v[, staged] }        p.specs[key] keeps { groupOrder }
-- An ACTIVE slot (no staged) is the data. A STAGED slot is a write-ahead copy of a table that is still live (the
-- account's one migration session: §4.3); every reader ignores it, every pack writes it again from the live table,
-- and a later session promotes it (a fresh verified pack, then the table is dropped). The save written at the end
-- of the migration session holds both forms: that file is the backup; the next save (after promotion) replaces it.
-- Rules: no table is dropped without a string that read back the same (NS.PackVerified); a string that can't be
-- read is never overwritten or removed; session state lives only in the locals below, never in NairodCDMDB.
----------------------------------------------------------------------------

local loadedName                                         -- the profile really in NS.db (set next to every NS.db write)
local migrating = false                                  -- root.packVersion was absent at this load
local stagedNow = setmetatable({}, { __mode = "k" })     -- slot -> true: staged in this session
local profBad = setmetatable({}, { __mode = "k" })       -- profile slot -> true: failed to read in this session
local packReported = {}                                  -- "what" -> true: one NS.Error per session per item

local function PackError(what, why)
    if packReported[what] then return end
    packReported[what] = true
    NS.Error("pack", what .. ": " .. tostring(why) .. " (kept as it was)")
end

local function PackedProfiles(make)
    local root = NS.acct
    if type(root) ~= "table" then return nil end
    local P = rawget(root, "packedProfiles")
    if type(P) ~= "table" then
        if not make then return nil end
        P = {}
        root.packedProfiles = P
    end
    return P
end

local function ActiveProfileSlot(name)
    local P = PackedProfiles()
    local slot = P and name ~= nil and rawget(P, name)
    if type(slot) == "table" and rawget(slot, "staged") ~= true and type(rawget(slot, "s")) == "string" then return slot end
    return nil
end

local function ValidName(name)
    name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
    if name == "" then return nil end
    return name
end

-- a stored name, live or packed (no trimming: the names as saved)
local function Exists(name)
    if name == nil then return false end
    local P = NS.acct and NS.acct.profiles
    return (type(P) == "table" and type(rawget(P, name)) == "table") or ActiveProfileSlot(name) ~= nil
end

-- the characters on a profile, from root.chars now (recomputed at every pack: never copied)
local function Users(name)
    local out = {}
    for char, p in pairs(NS.acct.chars) do
        if p == name then out[#out + 1] = char end
    end
    table.sort(out)
    return out
end

-- The profile table of `name`, read back from its string when it is packed (the slot is cleared then). nil, why:
-- no such profile, or a string that can't be read (kept as it is, reported once).
function NS.ProfileTable(name)
    local root = NS.acct
    if type(root) ~= "table" or name == nil then return nil, "missing" end
    local live = rawget(root.profiles, name)
    if type(live) == "table" then return live end
    local slot = ActiveProfileSlot(name)
    if not slot then return nil, "missing" end
    if profBad[slot] then return nil, "unreadable" end
    local t, why = NS.Unpack(slot.s)
    if type(t) ~= "table" then
        profBad[slot] = true
        PackError("profile " .. tostring(name), why)
        return nil, "unreadable"
    end
    root.profiles[name] = t
    PackedProfiles()[name] = nil
    return t
end

-- a fresh table of `name`'s data that shares nothing with the saved one: a deep copy of a live profile, or its
-- string read into a new table (the slot is left as it is). nil, why on failure.
local function ProfileCopy(name)
    local P = NS.acct.profiles
    local live = rawget(P, name)
    if type(live) == "table" then return NS.CopyTable(live) end
    local slot = ActiveProfileSlot(name)
    if not slot then return nil, "missing" end
    local t, why = NS.Unpack(slot.s)
    if type(t) ~= "table" then
        PackError("profile " .. tostring(name), why)
        return nil, "unreadable"
    end
    return t
end

-- Pack one live profile that is not the one in use. Staged (the migration session) or straight to active; a
-- staged slot from an earlier session is promoted. true when a string was written.
local function PackProfile(name, t)
    local root = NS.acct
    if type(t) ~= "table" or name == loadedName or t == NS.db then return false end
    local P = PackedProfiles(true)
    local slot = rawget(P, name)
    if type(slot) == "table" and rawget(slot, "staged") ~= true then return false end   -- (a conflict: LoadStore's rule)
    local s, why = NS.PackVerified(t)
    if not s then
        PackError("profile " .. tostring(name), why)
        return false
    end
    if type(slot) == "table" then
        slot.s, slot.users, slot.v = s, Users(name), t.version
        if stagedNow[slot] then return true end            -- staged again from the live table: never stale
        slot.staged = nil                                  -- promoted: the string is the data now
        root.profiles[name] = nil
        return true
    end
    slot = { s = s, users = Users(name), v = t.version }
    if migrating then
        slot.staged = true
        stagedNow[slot] = true
        P[name] = slot
        return true
    end
    P[name] = slot
    root.profiles[name] = nil
    return true
end

-- Pack one spec bar list of profile p (string keys only). Same staged / promote / active rule as profiles; an
-- active slot that failed to read is never packed over (§4.2).
-- (T-550) second return: what happened, for the logout report (packed / staged / already packed / unreadable /
-- no list / empty / refused)
local function PackSpec(p, k)
    if type(k) ~= "string" then return false, "refused" end
    local specs = rawget(p, "specs")
    local spec = type(specs) == "table" and rawget(specs, k)
    local bars = type(spec) == "table" and rawget(spec, "bars")
    local ps = rawget(p, "packedSpecs")
    local slot = type(ps) == "table" and rawget(ps, k)
    if type(slot) == "table" and rawget(slot, "staged") ~= true then
        if NS.PackSpecState and NS.PackSpecState(slot) == "bad" and type(bars) == "table" then
            if next(bars) ~= nil then
                -- bars made this session in the list that stood in for an unreadable one: they stay live, and the
                -- unreadable string is set aside (never dropped)
                local kept = rawget(p, "packedKept")
                if type(kept) ~= "table" then
                    kept = {}
                    p.packedKept = kept
                end
                kept[k] = { s = slot.s, n = slot.n, v = slot.v, at = "unreadable" }
                ps[k] = nil
            else
                spec.bars = nil                            -- the empty stand-in: the save stays as it was
            end
            return false, "unreadable"
        end
        return false, "already packed"
    end
    if type(bars) ~= "table" then
        if type(slot) == "table" then slot.staged = nil end   -- a copy whose list is gone: it is the data now
        return false, "no list"
    end
    if next(bars) == nil then
        if type(slot) == "table" then ps[k] = nil end      -- nothing to keep a copy of
        return false, "empty"
    end
    local s, why = NS.PackVerified(bars)
    if not s then
        PackError("spec " .. k, why)
        return false, "refused"
    end
    if type(ps) ~= "table" then
        ps = {}
        p.packedSpecs = ps
    end
    if type(slot) == "table" then
        slot.s, slot.n, slot.v = s, #bars, p.version
        if stagedNow[slot] then return true, "staged" end
        slot.staged = nil
        spec.bars = nil
        return true, "packed"
    end
    slot = { s = s, n = #bars, v = p.version }
    if migrating then
        slot.staged = true
        stagedNow[slot] = true
        ps[k] = slot
        return true, "staged"
    end
    ps[k] = slot
    spec.bars = nil
    return true, "packed"
end

-- (T-550) The specs this session built with the game's spec data initialized (Data.lua's NS.SaveLastSpec notes each,
-- also in combat). Session only. The logout keeps these lists live, plus the predicted one (LastSpec), the spec the
-- last build ran for, and the game's spec of the moment when its data is initialized then; it packs the others. With
-- no spec known this session (no initialized build, data not initialized now) it packs no spec list.
local playedSpecs = {}
function NS.NoteSpecPlayed(key)
    if type(key) == "string" then playedSpecs[key] = true end
end

local function SpecKeep()
    local keep, names = {}, {}
    local function Add(k, why)
        if type(k) == "string" and not keep[k] then
            keep[k] = why
            names[#names + 1] = k .. " " .. why
        end
    end
    local known = next(playedSpecs) ~= nil
    for k in pairs(playedSpecs) do Add(k, "played") end
    local initNow = NS.SpecInitialized and NS.SpecInitialized() and NS.SpecReady and NS.SpecReady()
    if initNow then
        local okK, key = pcall(NS.SpecKey)
        if okK then
            Add(key, "current")
            known = true
        else
            NS.Error("pack keep set spec key", key)
        end
    end
    local D = NS.Display
    if type(D) == "table" then Add(rawget(D, "builtSpec"), "built") end
    Add(NS.LastSpec and NS.LastSpec(), "predicted")
    table.sort(names)
    return keep, known, initNow and true or false, names
end

-- Every spec key of profile p (live lists and packed slots), sorted.
local function SpecKeys(p)
    local keys, seen = {}, {}
    for _, src in ipairs({ rawget(p, "specs"), rawget(p, "packedSpecs") }) do
        if type(src) == "table" then
            for k in pairs(src) do
                if not seen[k] then
                    seen[k] = true
                    keys[#keys + 1] = k
                end
            end
        end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

-- The spec part of the logout sweep (doPack) or its dry run (what a logout now would do): one plain line with the
-- counts by reason. Kept lists drop a staged copy (their live table is the truth) only when packing.
local function SpecReport(p, doPack)
    local keep, known, initNow, names = SpecKeep()
    local head = (doPack and "logout" or "a logout now") .. ": spec data " .. (initNow and "initialized" or "NOT initialized")
    if not known then
        return head .. "; no spec known this session, so no spec list " .. (doPack and "was" or "would be") .. " packed"
    end
    local n = { packed = 0, staged = 0, kept = 0, ["already packed"] = 0, empty = 0, ["no list"] = 0, unreadable = 0,
        refused = 0, error = 0 }
    local ps = rawget(p, "packedSpecs")
    for _, k in ipairs(SpecKeys(p)) do
        if keep[k] then
            n.kept = n.kept + 1
            local slot = type(ps) == "table" and rawget(ps, k)
            if doPack and type(slot) == "table" and rawget(slot, "staged") == true then ps[k] = nil end
        elseif doPack then
            local ok, packed, why = pcall(PackSpec, p, k)
            if not ok then
                PackError("spec " .. tostring(k), packed)
                why = "error"
            end
            n[why] = (n[why] or 0) + 1
        else
            -- the dry run: PackSpec's tests without writing anything
            local spec = type(rawget(p, "specs")) == "table" and rawget(p.specs, k)
            local bars = type(spec) == "table" and rawget(spec, "bars")
            local slot = type(ps) == "table" and rawget(ps, k)
            local why
            if type(slot) == "table" and rawget(slot, "staged") ~= true then why = "already packed"
            elseif type(bars) ~= "table" then why = "no list"
            elseif next(bars) == nil then why = "empty"
            else why = migrating and "staged" or "packed" end
            n[why] = n[why] + 1
        end
    end
    local packed = n.packed + n.staged
    local parts = {}
    for _, r in ipairs({ "already packed", "empty", "no list", "unreadable", "refused", "error" }) do
        if n[r] > 0 then parts[#parts + 1] = r .. " " .. n[r] end
    end
    return ("%s; %s %d%s; kept live %d (%s)%s"):format(head, doPack and "packed" or "would pack", packed,
        n.staged > 0 and (" (" .. n.staged .. " staged)") or "", n.kept, table.concat(names, ", "),
        #parts > 0 and ("; not packed: " .. table.concat(parts, ", ")) or "")
end

-- (T-647) The specs left this session, packed again. A spec change (the event handler below) asks for it; LEFT_DELAY s
-- later (the change's own work, the setup toast's 20 s Undo, the staged adds are over by then) every played spec but
-- the one played now, the built one and the predicted one (LastSpec) has its bar list packed by PackSpec (the logout's
-- own path: NS.PackVerified, else the list stays live and PackError reports it once) and leaves playedSpecs, so the
-- logout keep set and /ncdm perf mem's "kept live" no longer count it. A return to it unpacks it as ever (Data.lua's
-- UnpackSpec, from NS.SpecData / NS.PeekSpec) and the build notes it played again. Never in combat, never while the
-- options window or the guide is open (a page may be on that spec), never during a held change (NS.holdRebuild),
-- never in the migration session (its lists stay live, as at its logout). Waiting retries every LEFT_DELAY s,
-- LEFT_TRIES times; after that the next spec change asks again (the logout packs it anyway). Session state only.
local LEFT_DELAY, LEFT_TRIES = 30, 10
local leftArmed, leftTries = false, 0
local leftCount = { packed = 0, kept = 0 }     -- this session: lists packed on leaving / kept live (refused, error...)
local leftWhy                                  -- the last reason a list stayed live or a pass waited (plain string)

-- a reason to wait (plain string), or nil
local function LeftWait()
    if InCombatLockdown() then return "combat" end
    if NS.optionsShown then return "the options window is open" end
    if NS.GuideActive() then return "the guide is open" end
    if NS.holdRebuild then return "a change is being made" end
    if not (NS.SpecInitialized() and NS.SpecReady()) then return "the spec data is not ready" end
    local D = NS.Display
    if not (type(D) == "table" and D.builtOk == true and D.builtDb == NS.db) then return "the bars are not built" end
    return nil
end

-- one left spec k of profile p: its list packed, or why not (PackSpec's words, "unreadable", "error")
local function PackLeftOne(p, k)
    local ps = rawget(p, "packedSpecs")
    local slot = type(ps) == "table" and rawget(ps, k)
    if type(slot) == "table" and rawget(slot, "staged") ~= true then
        -- a string that failed to read stays as it is (its stand-in list is the logout's business)
        if NS.PackSpecState and NS.PackSpecState(slot) == "bad" then return "unreadable" end
        playedSpecs[k] = nil                       -- already a string: nothing of it is live
        return "already packed"
    end
    local ok, packed, why = pcall(PackSpec, p, k)
    if not ok then
        PackError("spec " .. k, packed)
        return "error"
    end
    -- packed, or nothing to pack (no list, an empty one): it is no longer kept live for having been played
    if why == "packed" or why == "no list" or why == "empty" then playedSpecs[k] = nil end
    return why
end

-- true: done (nothing left to try); false: wait and try again
local function PackLeftSpecs()
    local p = NS.db
    if migrating or type(p) ~= "table" then return true end
    local wait = LeftWait()
    if wait then
        leftWhy = "waited: " .. wait
        return false
    end
    local okK, cur = pcall(NS.SpecKey)
    if not okK then
        NS.Error("pack left spec key", cur)
        return true
    end
    local built = NS.Display.builtSpec
    local last = NS.LastSpec and NS.LastSpec()
    local keys = {}
    for k in pairs(playedSpecs) do keys[#keys + 1] = k end
    table.sort(keys)
    local waiting = false
    for _, k in ipairs(keys) do
        if k ~= cur and k ~= built then
            if k == last then
                waiting = true                     -- the new build has not saved its spec yet: later
            else
                local why = PackLeftOne(p, k)
                if why == "packed" then
                    leftCount.packed = leftCount.packed + 1
                elseif why == "refused" or why == "unreadable" or why == "error" then
                    leftCount.kept = leftCount.kept + 1
                    leftWhy = "spec " .. k .. " kept live: " .. why
                end
            end
        end
    end
    return not waiting
end

local function LeftTick()
    leftArmed = false
    local ok, done = pcall(PackLeftSpecs)
    if not ok then
        NS.Error("pack left specs", done)
        return
    end
    if done or leftTries >= LEFT_TRIES then return end
    leftTries = leftTries + 1
    leftArmed = true
    C_Timer.After(LEFT_DELAY, LeftTick)
end

-- the event handler's call after a spec change's rebuild (also in combat: the tick waits for its end)
local function QueuePackLeft()
    leftTries = 0
    if leftArmed then return end
    leftArmed = true
    C_Timer.After(LEFT_DELAY, LeftTick)
end

-- /ncdm perf mem (Debug/Probe.lua): the last logout's spec sweep (saved, a diagnostic line only: nothing reads it to
-- decide) and what a logout now would do, with (T-647) the lists packed on leaving a spec this session
function NS.PackSpecLines()
    local root = NS.acct
    local last = type(root) == "table" and rawget(root, "packLastLogout")
    local now
    if type(NS.db) == "table" then
        local ok, rep = pcall(SpecReport, NS.db, false)
        if not ok then NS.Error("pack spec dry run", rep) end
        now = ok and rep or ("the dry run failed: " .. tostring(rep))
    end
    now = (now or "a logout now: no profile loaded") .. ("; left specs this session: packed %d, kept live %d%s"):format(
        leftCount.packed, leftCount.kept, leftWhy and (" (last: " .. leftWhy .. ")") or "")
    return type(last) == "string" and last or "logout: none recorded yet", now
end

-- The sweep: every live profile but the one in use; at logout also this profile's spec lists but the one played
-- and the predicted one, only once the game's spec data is initialized (§3). Every item under pcall: a sweep never
-- breaks a logout or a load.
local function Sweep(atLogout)
    local root = NS.acct
    if type(root) ~= "table" or type(root.profiles) ~= "table" then return end
    local names = {}
    for name, t in pairs(root.profiles) do
        if name ~= loadedName and type(t) == "table" and t ~= NS.db then names[#names + 1] = name end
    end
    for _, name in ipairs(names) do
        local ok, err = pcall(PackProfile, name, root.profiles[name])
        if not ok then PackError("profile " .. tostring(name), err) end
    end
    -- the profile in use needs no copy (its live table is the truth)
    local P = PackedProfiles()
    local own = P and loadedName ~= nil and rawget(P, loadedName)
    if type(own) == "table" and rawget(own, "staged") == true then P[loadedName] = nil end
    if atLogout and type(NS.db) == "table" then
        -- (T-550) the spec lists: decided from what this session knew (SpecKeep), never from the game's spec data
        -- at PLAYER_LOGOUT (C_SpecializationInfo.IsInitialized() is not true there in game: the T-537 gate on it
        -- skipped every spec list at every logout)
        local okR, rep = pcall(SpecReport, NS.db, true)
        if okR then
            rawset(root, "packLastLogout", rep)
        else
            PackError("spec sweep", rep)
            rawset(root, "packLastLogout", "logout: the spec sweep failed: " .. tostring(rep))
        end
    end
    if atLogout and migrating then root.packVersion = 1 end
end

-- LoadStore's checks of the packed store, before any name is resolved: shape, and the profile conflict rule
-- (§4.5: a live profile and an active slot of one name: the live one wins, the string is set aside)
local function NormaliseStore(root)
    local P = rawget(root, "packedProfiles")
    if P ~= nil and type(P) ~= "table" then
        root.packedProfiles = nil
        P = nil
    end
    if rawget(root, "packedKept") ~= nil and type(root.packedKept) ~= "table" then root.packedKept = nil end
    if not P then return end
    local names = {}
    for name in pairs(P) do names[#names + 1] = name end
    for _, name in ipairs(names) do
        local slot = P[name]
        if type(name) ~= "string" or type(slot) ~= "table" or type(rawget(slot, "s")) ~= "string" then
            P[name] = nil
        else
            if type(rawget(slot, "users")) ~= "table" then slot.users = {} end
            local live = rawget(root.profiles, name)
            if rawget(slot, "staged") == true then
                if type(live) ~= "table" then slot.staged = nil end     -- the copy outlived its table: it is the data
            elseif type(live) == "table" then
                local kept = root.packedKept or {}
                root.packedKept = kept
                local key = name
                while kept[key] ~= nil do key = key .. " *" end
                kept[key] = { s = slot.s, v = slot.v, at = "conflict" }
                P[name] = nil
                NS.Print("profile " .. name .. ": the one made by an older version is kept; the packed one before it is set aside (/ncdm debug).")
            end
        end
    end
end

-- (T-656, version 14) The store's packed strings take the current tag, at every load (idempotent: a string with
-- the tag is only looked at): every live profile's own strings (RetagProfile), and every packed profile and
-- set-aside string of the account. A packed profile holds the strings of its own packed spec lists inside its body,
-- so an old one is read, its inner strings retagged, and packed again (NS.PackVerified); a repack that is refused
-- keeps the outer retag only (Prepare retags the inner ones when the profile is used). A string that does not read
-- even with the new tag is kept exactly as saved (never overwritten): it was unreadable before as well.
local function RetagStoreSlot(slot)
    local s = type(slot) == "table" and rawget(slot, "s")
    local s2, changed = NS.PackRetag(s)
    if not changed then return false end
    local t = NS.Unpack(s2)
    if type(t) ~= "table" then return false end
    if RetagProfile(t) > 0 then
        local s3 = NS.PackVerified(t)
        if s3 then
            slot.s = s3
            return true
        end
    end
    slot.s = s2
    return true
end

local function RetagStore(root)
    if not (NS.PackRetag and NS.Unpack and NS.PackVerified) then return end
    for name, prof in pairs(root.profiles) do
        local ok, err = pcall(RetagProfile, prof)
        if not ok then PackError("retag profile " .. tostring(name), err) end
    end
    for _, key in ipairs({ "packedProfiles", "packedKept" }) do
        local P = rawget(root, key)
        if type(P) == "table" then
            for name, slot in pairs(P) do
                local ok, err = pcall(RetagStoreSlot, slot)
                if not ok then PackError("retag " .. key .. " " .. tostring(name), err) end
            end
        end
    end
end

-- (§4.6) after an older version: a character it put back on Default that exactly one packed profile lists as
-- its user goes back to that profile (only this character: the only one this load knows)
local function RepairMapping(root)
    local char = NS.charKey
    if root.chars[char] ~= "Default" then return end
    local P = PackedProfiles()
    if not P then return end
    local found
    for name, slot in pairs(P) do
        if name ~= "Default" and rawget(slot, "staged") ~= true and type(slot.users) == "table" then
            for _, u in ipairs(slot.users) do
                if u == char then
                    if found then return end                -- more than one: leave it
                    found = name
                end
            end
        end
    end
    if found then
        root.chars[char] = found
        NS.Print("profile " .. found .. " is this character's again (an older version had moved it to Default).")
    end
end

-- (§4.3) the copy of the profile in use for an export: every packed spec list read into the copy, no packed keys
-- (an older version can import it). Returns the copy and how many lists could not be read (0 normally).
function NS.ProfileSnapshot()
    local copy = NS.CopyTable(NS.db)
    local lost = 0
    local ps = copy.packedSpecs
    if type(ps) == "table" then
        for k, slot in pairs(ps) do
            if type(slot) == "table" and slot.staged ~= true and type(slot.s) == "string" then
                local bars = NS.Unpack(slot.s)
                if type(bars) == "table" then
                    if type(copy.specs) ~= "table" then copy.specs = {} end
                    local sp = copy.specs[k]
                    if type(sp) ~= "table" then
                        sp = {}
                        copy.specs[k] = sp
                    end
                    if type(sp.bars) ~= "table" or next(sp.bars) == nil then sp.bars = bars end
                else
                    lost = lost + 1
                end
            end
        end
    end
    copy.packedSpecs, copy.packedKept = nil, nil
    return copy, lost
end

-- the logout sweep (the SavedVariables are written after PLAYER_LOGOUT, so the strings reach the file)
NS.PackSweep = Sweep

local function LoadStore()
    local root = NairodCDMDB or {}
    NairodCDMDB = root
    if type(root.profiles) ~= "table" then
        -- 1.10: everything saved so far becomes the "Default" profile
        local old = {}
        for k, v in pairs(root) do
            if not ACCOUNT_KEYS[k] then old[k] = v end
        end
        for k in pairs(old) do root[k] = nil end
        root.profiles = { Default = old }
    end
    root.welcome = nil                          -- the old account flag (see ACCOUNT_KEYS)
    root.chars = root.chars or {}
    -- the minimap button (UI/Launcher.lua): account-wide, not per profile
    if type(root.minimap) ~= "table" then root.minimap = {} end
    if type(root.minimap.angle) ~= "number" then root.minimap.angle = 225 end
    root.minimap.hide = root.minimap.hide == true
    -- T-267: the account's styles (UI/Styles.lua). defaultStyle nil = the Clean preset. The profile
    -- data version (DEFAULTS.version) is not touched: nothing in a profile holds a style.
    if type(root.styles) ~= "table" then root.styles = {} end
    if type(root.defaultStyle) ~= "string" then root.defaultStyle = nil end
    root.styleVersion = root.styleVersion or 1
    -- T-308: only an explicit false means anything (a new key: nothing to migrate, an old save has none)
    if root.styleAutoBuild ~= false then root.styleAutoBuild = nil end
    -- T-505: only an explicit true means anything (a new key: nothing to migrate, an old save has none). Read and
    -- cleared at ADDON_LOADED (the trace is for one load).
    if root.loadTrace ~= true then root.loadTrace = nil end
    -- T-514: the last spec per character (a guess for the next login's pre-make): account level, never in a
    -- profile (profiles are shared by characters). A new key: nothing to migrate, an old save has none (the first
    -- login then pre-makes for the game's own spec, as before); anything not a plain "key" string is dropped.
    if type(root.lastSpec) ~= "table" then root.lastSpec = {} end
    for ch, k in pairs(root.lastSpec) do
        if type(ch) ~= "string" or type(k) ~= "string" then root.lastSpec[ch] = nil end
    end
    -- T-522: the last screen scale per character (a guess for the next login's pre-style), account level like
    -- lastSpec: a new key, nothing to migrate (an old save has none: the first login pre-styles with the game's
    -- scale of that moment, as before); an entry that is not { ui = n, k = n } is dropped (NS.LastScale checks the numbers).
    if type(root.lastScale) ~= "table" then root.lastScale = {} end
    for ch, e in pairs(root.lastScale) do
        if type(ch) ~= "string" or type(e) ~= "table" then root.lastScale[ch] = nil end
    end
    -- every saved profile, not only this character's: they are not prepared
    -- until a character uses them
    for _, prof in pairs(root.profiles) do
        if type(prof) == "table" then NS.FixSummons(prof) end
    end
    NS.acct = root
    NS.charKey = CharKey()
    -- (T-537) the packed store: shape and conflicts first, then the session kind, then the §4.6 repair
    NormaliseStore(root)
    RetagStore(root)
    migrating = rawget(root, "packVersion") == nil
    RepairMapping(root)
    -- the profile: through ProfileExists / ProfileTable (live or packed). A mapped profile whose string can't be
    -- read leaves this character's mapping as it is (Default stands in for this session; the string is kept).
    local name = root.chars[NS.charKey]
    if not Exists(name) then name = "Default" end      -- (NS.ProfileExists' rule on the name as saved)
    local p = NS.ProfileTable(name)
    local fellBack = false
    if not p and name ~= "Default" then
        fellBack = true
        NS.Print("profile " .. tostring(name) .. " could not be read; Default is used this session and the saved one is kept (/ncdm debug).")
        name = "Default"
        p = NS.ProfileTable(name)
    end
    if not p then
        -- no Default at all (or an unreadable one: its string stays in packedProfiles, set aside by the next
        -- conflict check only if a live Default exists then; here the new empty table is live)
        p = {}
        root.profiles[name] = p
    end
    if not fellBack then root.chars[NS.charKey] = name end
    loadedName = name
    NS.db = Prepare(p)
    -- the login sweep: every other live profile (never this one, never a spec list: the spec is not known yet)
    local okS, errS = pcall(Sweep, false)
    if not okS then PackError("login sweep", errS) end
    -- the spec the player is likely to log in on is read now, before the first build asks for it
    local last = NS.LastSpec and NS.LastSpec()
    if last and NS.PeekSpec then
        local okP, errP = pcall(NS.PeekSpec, last)
        if not okP then NS.Error("load last spec read", errP) end
    end
    -- a profile with an aura is no longer "empty": a "closed" mark from when it
    -- was empty is forgotten (building and later removing everything makes the
    -- guide due again)
    if not NS.ProfileIsEmpty(NS.db) then NS.db.guideClosed = nil end
end

-- the profile in NS.db (loadedName); before the store is loaded, the character's mapping
function NS.ProfileName()
    if loadedName ~= nil then return loadedName end
    return NS.acct and NS.acct.chars[NS.charKey]
end

-- The welcome guide: when it is due, and when it comes by itself.
--
-- It is due for the ACTIVE profile when both hold: the profile has no aura at
-- all (groups do not count, nor do the resource, cast and GCD bars; a copy of
-- another profile, or a new one an import fills, has auras), and the player has
-- not closed the guide for this empty profile (db.guideClosed, set by the
-- guide's X, Skip, Finish and Open options while the profile is still empty:
-- per profile, so the next new profile gets the guide again). How many profiles
-- exist does not matter (T-162). By itself (T-163) it does not open the guide but
-- offers it: the small "Set up this spec?" prompt (UI/SetupPrompt.lua SP.Offer, through NS.OfferGuide;
-- "Set it up" opens the guide, "Not now" hides the prompt for this session only,
-- "Don't ask again" closes it for this profile for good). That happens at login,
-- /reload and after a loading screen, once per session, and again after making or
-- switching to a profile, resetting it or deleting a profile (NS.GuideMayBeDue),
-- once the options window is really closed. /ncdm welcome and the General page open
-- the guide itself, by hand.
--
-- When it opens by itself (T-88): never before the world is really there
-- (NS.worldReady: PLAYER_ENTERING_WORLD and the end of the loading screen,
-- plus a second; Blizzard closes every special window on each
-- PLAYER_ENTERING_WORLD, so a guide opened earlier is gone at once). While it
-- is due and has not been shown, NS.GuideWatch checks about once a second
-- (a C_Timer chain, no OnUpdate) and NS.MaybeOpenWelcome opens it as soon as
-- nothing is in the way. "Tried" is set only when the prompt (or a guide that was
-- asked for) was really shown (in SP.Offer / W.Open); a prompt that something
-- hides unanswered (options, a game window, a fight, a loading screen) clears it
-- again, so the watch offers it once more. A failed showing is recorded and
-- tried again, at most 3 times. If the game (not the player's Esc) closes a guide
-- that opened by itself, it comes back, at most 3 times;
-- the game also closes it when the player opens a Blizzard window (game menu,
-- Edit Mode), so the automatic opening waits while one is open.
local MAX_TRIES = 3
local guide = { opened = 0, offered = 0, failed = 0, returns = 0, shown = false, offerShown = false }
NS.guideState = guide                           -- blocked / closed / shown / offerShown: set here and in Welcome.lua

-- Loading the options part (T-327). One addon today (NS.Options is there from the
-- start); later a LoadOnDemand addon. Returns true when the UI code is present.
-- Never loads in combat (returns false: the caller queues, as /ncdm does with
-- NS.openAfterCombat). When the load fails, Blizzard's reason is printed.
local OPTIONS_ADDON = ADDON .. "_Options"           -- (T-632) the parts are named after the core folder
-- (T-505) one loader for both parts: folder, what to call it in a message, and its NS table once it ran
local function LoadPart(folder, what, present)
    if present() then return true end
    if InCombatLockdown() then return false end
    local A = C_AddOns
    if not (A and A.DoesAddOnExist and A.LoadAddOn and A.DoesAddOnExist(folder)) then return false end
    local ok, loaded, reason = pcall(A.LoadAddOn, folder)
    if not ok then
        NS.Error("load " .. what, loaded)
        NS.Print("the " .. what .. " could not be loaded.")
        return false
    end
    if not loaded then
        local text = reason and (_G["ADDON_" .. tostring(reason)] or tostring(reason)) or "unknown reason"
        NS.Print("the " .. what .. " could not be loaded: " .. text)
        return false
    end
    if not present() then
        NS.Print("the " .. what .. " did not start.")
        return false
    end
    return true
end
local function OptionsPresent() return NS.Options ~= nil end
-- (T-507) the setup part (Core/Transfer.lua, Features/ResourceChoices.lua, Core/Setup.lua, UI/LayoutsBuild.lua: the
-- setup's build steps, export / import, the resource list). Needed by the options part (its pages and the guide
-- call them, UI/Profiles.lua adds to NS.Profiles as it loads), by a style's apply / undo (UI/Styles.lua) and by
-- the quiet build of a new spec (Core/SetupWatch.lua). Same rules: never in combat; true when it is there.
local SETUP_ADDON = ADDON .. "_Setup"
local function SetupPresent()
    local L = NS.Layouts
    return L ~= nil and L.Build ~= nil
end
function NS.EnsureSetup()
    return LoadPart(SETUP_ADDON, "setup part", SetupPresent)
end
function NS.EnsureOptions()
    if OptionsPresent() then return true end
    if not NS.EnsureSetup() then return false end     -- (T-507) first: the options use it as they load
    return LoadPart(OPTIONS_ADDON, "options", OptionsPresent)
end
-- (T-505) the diagnostics part (Debug/Probe.lua: /ncdm perf, probe, docs, the container cost lines of /ncdm debug
-- and the load attribution of /ncdm perf load trace). Same rules: never in combat; true when Probe is there.
local DIAG_ADDON = ADDON .. "_Diag"
local function DiagPresent() return NS.ProbeTool ~= nil end
function NS.EnsureDiag()
    return LoadPart(DIAG_ADDON, "diagnostics", DiagPresent)
end

-- Stubs: each loads the part first. They return what the real function returns, or
-- false when the part is not there (in combat, missing, failed).
function NS.OpenOptions(page)
    local O = NS.EnsureOptions() and NS.Options
    if not (O and O.Open) then return false end
    O.Open(page)
    return true
end

function NS.ToggleOptions()
    local O = NS.EnsureOptions() and NS.Options
    if not (O and O.Toggle) then return false end
    O.Toggle()
    return true
end

function NS.OpenWelcome(...)
    local W = NS.EnsureOptions() and NS.Welcome
    if not (W and W.Open) then return false end
    return W.Open(...)
end

-- (T-650) Never loads anything: the new-profile offer is the core's own prompt (UI/SetupPrompt.lua, T-646). Only its
-- "Set it up" loads the Options part, through NS.OpenWelcome. Out of combat only, as before (EnsureOptions refused
-- in combat); false when it is not shown (MaybeOpenWelcome counts that as a failed showing).
function NS.OfferGuide()
    if InCombatLockdown() then return false end
    local SP = NS.SetupPrompt
    if not (SP and SP.Offer) then return false end
    return SP.Offer() == true
end

-- Never loads anything: is the guide open (or hidden for a while and coming back)?
-- Also finds a guide the game hid without a word.
function NS.GuideActive()
    local W = NS.Welcome
    return W ~= nil and W.IsActive ~= nil and W.IsActive() == true
end

-- Never loads anything: the guide failed to show; let it clean up.
function NS.GuideOpenFailed()
    local W = NS.Welcome
    if W and W.OpenFailed then W.OpenFailed() end
end

-- /ncdm probe | perf | docs (Debug/Probe.lua). Loads the part only if the tool is not there.
-- (T-423) also perfnocontainers; arg goes to the tool ("dispatch" for /ncdm perf start dispatch)
-- (T-505) the tool is the diagnostics part: loaded here, out of combat only (once loaded it also runs in combat)
local function ProbeFn(cmd)
    return (cmd == "probe" and NS.Probe) or (cmd == "perf" and NS.Perf) or (cmd == "perfstart" and NS.PerfStart)
        or (cmd == "perfnocontainers" and NS.PerfNoContainers) or (cmd == "perfmem" and NS.PerfMem)
        or (cmd == "perfload" and NS.PerfLoad)   -- (T-488)
        or (cmd == "secrets" and NS.ProbeSecrets)   -- (T-793) Debug/Secrets.lua
        or (cmd == "docs" and NS.ProbeTool and NS.ProbeTool.SaveDocs)
end
function NS.RunProbe(cmd, arg)
    local run = ProbeFn(cmd)
    if not run and InCombatLockdown() then
        NS.Print("the diagnostics load out of combat only: type it again after combat.")
        return false
    end
    if not run and NS.EnsureDiag() then run = ProbeFn(cmd) end
    if not run then
        NS.Print("the diagnostics are not available.")
        return false
    end
    run(arg)
    return true
end

-- Has this profile no aura? Reads the tables as they are: NS.SpecData,
-- NS.BarList and NS.GroupIDs would make entries for specs that do not exist.
function NS.ProfileIsEmpty(p)
    if type(p) ~= "table" then return true end
    for _, key in ipairs({ "specs", "classes" }) do
        local t = p[key]
        if type(t) == "table" then
            for _, entry in pairs(t) do
                if type(entry) == "table" and type(entry.bars) == "table" and next(entry.bars) ~= nil then
                    return false
                end
            end
        end
    end
    -- (T-537) a packed spec list counts by its n (active slots only: a staged one is a copy of a live list)
    local ps = rawget(p, "packedSpecs")
    if type(ps) == "table" then
        for _, slot in pairs(ps) do
            if type(slot) == "table" and rawget(slot, "staged") ~= true and type(rawget(slot, "s")) == "string" then
                local n = rawget(slot, "n")
                if type(n) ~= "number" or n > 0 then return false end
            end
        end
    end
    return true
end

-- Why the guide is not due, in plain words; nil when it is due. The one place
-- of the rule (NS.WelcomeDue and the /ncdm debug line use it).
function NS.WelcomeWhyNot()
    local acct, db = NS.acct, NS.db
    if not (acct and db and type(acct.profiles) == "table") then return "the profiles are not loaded" end
    if not NS.ProfileIsEmpty(db) then
        db.guideClosed = nil                    -- it has auras now: an old "closed" mark is gone
        return "the profile has auras"
    end
    if db.guideClosed == true then return "closed by the player" end
    return nil
end

function NS.WelcomeDue() return NS.WelcomeWhyNot() == nil end

-- The guide was closed for good (X, Skip, Finish, Open options): remembered for
-- this profile only while it is still empty, so it is respected, but a profile
-- that is reset or emptied later gets the guide again.
function NS.WelcomeDone()
    local db = NS.db
    if not db then return end
    if NS.ProfileIsEmpty(db) then db.guideClosed = true else db.guideClosed = nil end
end

-- Is the world there? (login, /reload and every loading screen: Blizzard
-- closes all special windows on PLAYER_ENTERING_WORLD, our guide included.)
-- Ready = PLAYER_ENTERING_WORLD seen and the loading screen over, plus a
-- second; if LOADING_SCREEN_DISABLED was missed, 4 s after PLAYER_ENTERING_WORLD.
-- A new loading screen makes it wait again. (A loading screen that ended before
-- PLAYER_ENTERING_WORLD, as on /reload, counts as over.)
local worldToken, screenEnded, enteredWorld = 0, false, false
local function WorldWait(delay)
    worldToken = worldToken + 1
    local token = worldToken
    C_Timer.After(delay, function()
        if token ~= worldToken then return end
        NS.worldReady = true
        NS.GuideWatch()
    end)
end

function NS.WorldEvent(event)
    if event == "LOADING_SCREEN_ENABLED" then
        NS.worldReady, screenEnded, enteredWorld = false, false, false
        worldToken = worldToken + 1             -- drops a wait that is running
    elseif event == "PLAYER_ENTERING_WORLD" then
        NS.worldReady, enteredWorld = false, true
        WorldWait(screenEnded and 1 or 4)
    elseif event == "LOADING_SCREEN_DISABLED" then
        screenEnded = true
        if enteredWorld then WorldWait(1) end
    end
end

-- should it still open by itself? (due, never really shown yet, not failing)
local function AutoWanted()
    return not NS.welcomeAutoTried and guide.failed < MAX_TRIES and NS.WelcomeDue()
end

-- A light check about once a second while the guide is due and has not been
-- shown; it stops by itself once it was shown or is no longer due. Nothing
-- stays on after that.
local watching = false
function NS.GuideWatch()
    -- a guide the game hid without a word is found gone here (it may then come back)
    NS.GuideActive()
    if watching or not AutoWanted() then return end
    watching = true
    local function Step()
        if AutoWanted() then NS.MaybeOpenWelcome() end
        if AutoWanted() then
            C_Timer.After(1, Step)
        else
            watching = false
        end
    end
    C_Timer.After(1, Step)
end

-- Is a Blizzard window open that closes our special windows when it opens (the
-- game menu, Edit Mode, the settings...)? The guide must not come back on top
-- of one: it waits (the watch asks again) until the player closes it. "center"
-- and "fullscreen" are the panel areas of those windows (UIParentPanelManager).
local function GameWindowOpen()
    if type(GetUIPanel) == "function" then
        for _, area in ipairs({ "center", "fullscreen" }) do
            local ok, frame = pcall(GetUIPanel, area)
            if ok and frame then return true end
        end
    end
    for _, name in ipairs({ "GameMenuFrame", "SettingsPanel", "EditModeManagerFrame", "CooldownViewerSettings" }) do
        local f = _G[name]
        if type(f) == "table" and f.IsShown and f:IsShown() then return true end
    end
    return false
end

-- Opens the welcome window when it is due and nothing is in the way:
-- UI/Welcome.lua defines NS.Welcome.Open (NS.OpenWelcome loads it when needed), the spec
-- is known, the bars are built and the player is out of combat. By itself
-- (NS.WelcomeDue, once the world is ready); /ncdm welcome asks for it
-- (NS.welcomeRequested, set in combat) whatever the rule says. The automatic one
-- is never over the options window, unlock mode or the guide itself; when
-- something is in the way it records what (for /ncdm debug) and the watch above
-- asks again.
function NS.MaybeOpenWelcome()
    if NS.GuideActive() then
        NS.welcomeRequested = nil                -- the guide is here or coming back: the request is met
        return
    end
    local asked = NS.welcomeRequested
    if not (asked or AutoWanted()) then return end
    if InCombatLockdown() or NS.waitingForCombat then guide.blocked = "combat" return end
    if not NS.SpecReady() then guide.blocked = "the spec is not known yet" return end
    if not (NS.Display and NS.Display.built) then guide.blocked = "the bars are not built yet" return end
    if not asked then
        if not NS.worldReady then guide.blocked = "the world is not ready yet" return end
        if NS.optionsShown then guide.blocked = "the options window is open" return end
        if NS.Unlock and NS.Unlock.active then guide.blocked = "unlock mode is on" return end
        if GameWindowOpen() then guide.blocked = "a game window is open" return end
    end
    NS.welcomeRequested = nil
    -- By itself (T-163) it is the small "Set up this spec?" prompt (UI/SetupPrompt.lua, a core
    -- frame: nothing is loaded; its "Set it up" opens the guide through NS.OpenWelcome); /ncdm welcome and the General page (asked) open the guide.
    local offer = not asked
    local ok, err = pcall(offer and NS.OfferGuide or NS.OpenWelcome)
    if offer and ok and err == true then
        guide.offered = guide.offered + 1       -- (the prompt is up; the guide, when it is asked for, is not "opened by itself")
        guide.blocked = nil
    elseif not offer and ok and NS.GuideActive() then
        NS.guideAuto = not asked                 -- (W.Open clears it first): did it open by itself?
        if not asked then guide.opened = guide.opened + 1 end
    else
        -- not shown: it is not "tried" (W.Open sets that when it shows), so the
        -- watch tries again, up to MAX_TRIES times
        guide.failed = guide.failed + 1
        if ok then err = "the window did not show" end
        guide.blocked = "error"
        NS.Error("welcome", err)
        if not offer then
            local okF, errF = pcall(NS.GuideOpenFailed)
            if not okF then NS.Error("welcome open failed", errF) end
        end
    end
end

-- The GAME closed the guide (not the player, not us): Blizzard hides every
-- special window on PLAYER_ENTERING_WORLD, PLAYER_CONTROL_LOST, PLAYER_DEAD and
-- when the interface is shown again. If it had opened by itself it comes back,
-- at most MAX_TRIES times a session, when nothing is in the way.
function NS.GuideClosedByGame()
    if not NS.guideAuto then return end
    NS.guideAuto = nil
    if guide.returns >= MAX_TRIES then guide.blocked = "the game closed it too often" return end
    guide.returns = guide.returns + 1
    NS.welcomeAutoTried = nil
    NS.GuideWatch()
end

-- (T-534) the guide's counters, for the /ncdm debug line (Debug/Report.lua prints it; read only)
function NS.GuideView() return guide end

-- Making a profile, switching to one (SetProfile), resetting the profile or
-- deleting a profile can make the guide due during play (an empty, not closed
-- profile). Then it may open again once: as soon as the options window is really
-- closed (NS.OptionsClosed, one frame later). Only these do this; deleting the
-- last aura by hand waits for the next login, so the guide does not jump up while
-- somebody is rearranging things. An import into a new profile fills it in the
-- same call, so by the time the guide is looked at again (a frame later at the
-- earliest, NS.MaybeOpenWelcome asks NS.WelcomeDue again) it is not due.
function NS.GuideMayBeDue()
    if not NS.WelcomeDue() then return end
    NS.welcomeAutoTried = nil
    NS.guideWanted = true
    NS.GuideWatch()
    if not NS.optionsShown then NS.OptionsClosed() end
end

-- The options window was closed (called from its OnHide when it is really not
-- shown). The guide, if it is wanted, comes a frame later, once.
function NS.OptionsClosed()
    if not NS.guideWanted then return end
    C_Timer.After(0, function()
        if not NS.guideWanted then return end
        if NS.optionsShown then return end
        -- in combat it stays wanted: the end of the fight asks again
        if InCombatLockdown() or NS.waitingForCombat then return end
        NS.guideWanted = nil
        NS.MaybeOpenWelcome()
    end)
end

-- every profile name, live or packed (active slots: a staged one has its live table)
function NS.ProfileList()
    local out, seen = {}, {}
    for name in pairs(NS.acct.profiles) do
        seen[name] = true
        out[#out + 1] = name
    end
    local P = PackedProfiles()
    if P then
        for name in pairs(P) do
            if not seen[name] and ActiveProfileSlot(name) then out[#out + 1] = name end
        end
    end
    table.sort(out)
    return out
end

-- the characters using a profile
function NS.ProfileUsers(name)
    local out = {}
    for char, p in pairs(NS.acct.chars) do
        if p == name then out[#out + 1] = char end
    end
    table.sort(out)
    return out
end

-- after the active profile changed (or its contents were replaced)
local function Reload()
    if NS.Unlock and NS.Unlock.active then NS.Unlock.Exit() end
    NS.Catalog.Dirty()
    NS.Display.rebuildWhy = "profile"            -- (T-488) /ncdm perf load's rebuild log
    NS.Display.Rebuild()
    NS.Mirror.ApplyHide()
    NS.Resources.QueueLayout()
    NS.Castbars.Layout()
    NS.Fire("profileChanged")
end

local function CanChange()
    if InCombatLockdown() then
        NS.Print("profiles can't be changed in combat.")
        return false
    end
    return true
end

-- Switch this character to a profile (made empty if it doesn't exist). (T-537) The new profile is in hand (read
-- from its string if packed) before anything changes; the old one is packed only after the switch, and never
-- when it is the same profile.
function NS.SetProfile(name)
    name = ValidName(name)
    if not name or not CanChange() then return false end
    local root = NS.acct
    if name == loadedName then
        root.chars[NS.charKey] = name
        loadedName = name
        NS.db = Prepare(NS.db)
        Reload()
        NS.Print("profile: " .. name)
        NS.GuideMayBeDue()
        return true
    end
    local new, why = NS.ProfileTable(name)
    if not new then
        if why == "unreadable" then
            NS.Print("profile " .. name .. " could not be read; it is kept as it is (/ncdm debug).")
            return false
        end
        new = {}
        root.profiles[name] = new
    end
    local old, oldName = NS.db, loadedName
    root.chars[NS.charKey] = name
    loadedName = name
    NS.db = Prepare(new)
    Reload()
    NS.Print("profile: " .. name)
    NS.GuideMayBeDue()                          -- an empty profile that is not closed: the guide may come
    -- the profile left behind: packed now when no other character of this session can need it live (a failure
    -- keeps it live; the logout sweep tries again)
    if oldName ~= nil and rawget(root.profiles, oldName) == old then
        local ok, err = pcall(PackProfile, oldName, old)
        if not ok then PackError("profile " .. tostring(oldName), err) end
    end
    return true
end

-- A new profile, empty or a copy of another; this character switches to it.
function NS.NewProfile(name, copyFrom)
    name = ValidName(name)
    if not name then return false end
    if Exists(name) then
        NS.Print("a profile named " .. name .. " already exists.")
        return false
    end
    if not CanChange() then return false end
    local src
    if copyFrom ~= nil and Exists(copyFrom) then
        src = ProfileCopy(copyFrom)
        if not src then
            NS.Print("profile " .. tostring(copyFrom) .. " could not be read; nothing was made (/ncdm debug).")
            return false
        end
    end
    NS.acct.profiles[name] = src or {}
    return NS.SetProfile(name)
end

-- Replace the active profile's contents with a copy of another's (live or packed: the source is left as it is).
function NS.CopyProfileFrom(from)
    if from == nil or from == NS.ProfileName() or not Exists(from) then return false end
    if rawget(NS.acct.profiles, from) == NS.db then return false end   -- the source is the table in use
    if not CanChange() then return false end
    local copy = ProfileCopy(from)
    if not copy then
        NS.Print("profile " .. tostring(from) .. " could not be read; nothing was copied (/ncdm debug).")
        return false
    end
    local p = NS.db
    wipe(p)
    for k, v in pairs(copy) do p[k] = v end
    Prepare(p)
    Reload()
    NS.Print("copied " .. from .. " into " .. NS.ProfileName())
    return true
end

-- (T-543) the plain form of profile data: a deep copy with every ACTIVE packed spec list read into its specs[k].bars
-- (Data.lua's UnpackSpecIn on the copy: the same reader and conflict rule, a live non-empty list wins), then no
-- packed key. Staged slots are skipped (their live list is the truth); packedKept strings are dropped (leftovers of
-- a conflict whose live list already won; the import is a new profile body, not this save's history).
-- nil, why when a list can't be read (nothing of the data is lost then: the caller changes nothing).
function NS.PlainProfileCopy(data)
    if type(data) ~= "table" then return nil, "The profile data is not a table." end
    local copy = NS.CopyTable(data)
    RetagProfile(copy)                           -- (T-656) a string with an older tag reads like any other
    local ps = rawget(copy, "packedSpecs")
    if type(ps) == "table" then
        local keys = {}
        for k, slot in pairs(ps) do
            if type(slot) == "table" and rawget(slot, "staged") ~= true and type(rawget(slot, "s")) == "string" then
                keys[#keys + 1] = k
            end
        end
        if #keys > 0 and not NS.UnpackSpecIn then return nil, "The packed spec lists can't be read now." end
        local bad = 0
        for _, k in ipairs(keys) do
            if NS.UnpackSpecIn(copy, k) == false then bad = bad + 1 end
        end
        if bad > 0 then
            return nil, ("%d spec list%s in the profile could not be read; nothing was changed."):format(bad, bad == 1 and "" or "s")
        end
    end
    copy.packedSpecs, copy.packedKept = nil, nil
    return copy
end

-- Replace the active profile's contents with `data` (an imported profile), in its plain form (above: an import
-- never keeps packed keys; a stray slot would stand for bars it doesn't show). true, or false, why (nothing changed).
function NS.ReplaceProfile(data)
    if type(data) ~= "table" then return false, "The profile data is not a table." end
    if not CanChange() then return false, "Not in combat." end
    local copy, why = NS.PlainProfileCopy(data)
    if not copy then return false, why end
    local p = NS.db
    wipe(p)
    for k, v in pairs(copy) do p[k] = v end
    Prepare(p)
    Reload()
    return true
end

-- a profile of that name, live or packed (an active slot; a staged one always has its live table)
function NS.ProfileExists(name)
    name = ValidName(name)
    return name ~= nil and Exists(name)
end

function NS.ResetProfile()
    if not CanChange() then return false end
    wipe(NS.db)
    Prepare(NS.db)
    Reload()
    NS.Print("profile " .. NS.ProfileName() .. " reset")
    NS.GuideMayBeDue()                          -- reset wiped the "closed" mark too
    return true
end

-- (T-537) live and packed entries move together (a staged copy too); loadedName follows the profile in use
function NS.RenameProfile(old, new)
    new = ValidName(new)
    local P = NS.acct.profiles
    if not (new and old ~= nil and Exists(old)) or new == old then return false end
    local PP = PackedProfiles()
    if Exists(new) or rawget(P, new) ~= nil or (PP and rawget(PP, new) ~= nil) then
        NS.Print("a profile named " .. new .. " already exists.")
        return false
    end
    local slot = PP and rawget(PP, old)
    P[new], P[old] = rawget(P, old), nil
    if PP and slot ~= nil then PP[new], PP[old] = slot, nil end
    for char, p in pairs(NS.acct.chars) do
        if p == old then NS.acct.chars[char] = new end
    end
    if loadedName == old then loadedName = new end
    if type(slot) == "table" then slot.users = Users(new) end
    NS.Fire("profileChanged")
    return true
end

-- Delete a profile other than the active one; characters on it go back to Default. (T-537) Live and packed
-- entries go together; refused for the table in use whatever its name.
function NS.DeleteProfile(name)
    local P = NS.acct.profiles
    if name == nil or not Exists(name) or name == NS.ProfileName() then return false end
    if rawget(P, name) == NS.db then return false end
    P[name] = nil
    local PP = PackedProfiles()
    if PP then PP[name] = nil end
    for char, p in pairs(NS.acct.chars) do
        if p == name then NS.acct.chars[char] = nil end
    end
    NS.Fire("profileChanged")
    NS.GuideMayBeDue()                          -- the last other profile may be gone
    return true
end

-- events

local ev = CreateFrame("Frame")
NS.EventFrame = ev

local function Safe(name)
    return C_EventUtils == nil or C_EventUtils.IsEventValid == nil or C_EventUtils.IsEventValid(name)
end

ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGOUT")               -- (T-537) the packing sweep, before the SavedVariables are written
-- (T-453) A zone-in (PLAYER_ENTERING_WORLD that is neither the login nor a /reload) rebuilds the bars only when
-- the build would differ: never built, the last build failed, another spec or profile than the build was made
-- for, or a talent flips a bar's load (D.LoadChanged). Nothing else a rebuild reads can change across a loading
-- screen: a bar loads by enabled + talent + live group (no zone or instance rule), and settings, profile, spec
-- and talent changes rebuild when they happen. What the rebuild also refreshed is done by ZoneRefresh instead.
local function ZoneNeedsRebuild()
    local D = NS.Display
    if not (D and D.built) or D.builtOk ~= true then return true end
    if D.builtSpec ~= NS.SpecKey() or D.builtDb ~= NS.db then return true end
    local ok, changed = pcall(D.LoadChanged)
    if not ok then NS.Error("zone load check", changed) end
    return not ok or changed == true
end

-- (T-453) the refreshes the skipped rebuild did that can change across a loading screen: every source read again
-- (auras, cooldowns with a forced pass, totem slots, items), the game's aura containers asked for all their auras
-- (bar boxes and measuring clones through K.Refresh, the overlay boxes and swap gates of both units), the
-- grey-if conditions (no target after a zone-in) and the width re-fit. Each step under pcall; plain calls, also
-- fine in combat. Kept as they were, outside: Catalog.Dirty, Mirror.ApplyHide, Fire("refresh"), GuideWatch,
-- and every module's own PLAYER_ENTERING_WORLD work (Cooldowns, Items, Resources, Castbars, Setup, DoomWinds,
-- Dominion, Layouts, the container's login relayout).
local function Try(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, err = pcall(fn, ...)
    if not ok then NS.Error("zone-in refresh", err) end
end
local function ZoneRefresh()
    Try(NS.Auras.UpdateAll)
    Try(NS.Cooldowns.UpdateAll)
    Try(NS.Totems.Sync)
    Try(NS.Items.UpdateAll)
    local K = NS.Containers
    if K and K.Ready and K.Ready() and not K.perfOff then
        Try(K.Refresh, "player")
        Try(K.Refresh, "target")
        for _, unit in ipairs({ "player", "target" }) do
            local box = type(K.ovl) == "table" and K.ovl[unit]
            if type(box) == "table" and box.frame then Try(box.frame.UpdateAllAuras, box.frame) end
            local gates = type(K.gates) == "table" and K.gates[unit]
            if type(gates) == "table" then
                for _, g in ipairs(gates) do
                    if g.bar and g.frame then Try(g.frame.UpdateAllAuras, g.frame) end
                end
            end
        end
    end
    Try(NS.Display.CheckConditions)
    -- groups that match an anchor's width re-fit, as the end of a rebuild asks (the anchor may lay out again)
    Try(NS.Unlock and NS.Unlock.QueueSync)
end

-- (T-488, L1) The login / reload PLAYER_ENTERING_WORLD rebuilt the bars D.Init had just built at ADDON_LOADED.
-- It skips that second build when the first one is still what a build now would make; any doubt rebuilds.
-- The build's inputs (Render/Bars.lua, RebuildBody): the profile, the spec's bar list, each bar's talent
-- condition (D.LoadChanged, read with a fresh talent scan here), whether the game's aura container works, and
-- the styles (media from LibSharedMedia: an addon loading after ours may register a font or texture the first
-- build could not find, so the media count must be the same). Nothing in the build reads the Cooldown Manager.
-- The talent config must be known and the same, the build must have finished without an error, and no
-- combat lockdown (a reload that turned into combat rebuilds as it always did).
-- Returns ok, reason (a plain string for /ncdm perf load).
local function LoadBuildValid()
    local D = NS.Display
    if not (D and D.built) then return false, "not built yet" end
    if D.builtOk ~= true or D.builtDone ~= true then return false, "the first build failed or did not finish" end
    if InCombatLockdown() then return false, "in combat" end
    if D.builtSpec ~= NS.SpecKey() then
        -- (T-492) both keys and whether the game's spec data was initialized then and now, for /ncdm perf load
        return false, string.format("the spec changed: %s at the %s build (spec data %s), %s now (%s)",
            tostring(D.builtSpec), tostring(D.builtWhy), D.builtSpecInit and "initialized" or "NOT initialized",
            tostring(NS.SpecKey()), NS.SpecInitialized() and "initialized" or "NOT initialized")
    end
    if D.builtDb ~= NS.db then return false, "the profile changed" end
    local K = NS.Containers
    if ((K and K.ok) == true) ~= (D.builtContainer == true) then return false, "the aura container state changed" end
    local cfg = D.TalentConfigID and D.TalentConfigID()
    if not cfg then return false, "talent config unknown" end
    if cfg ~= D.builtTalentCfg then return false, "talent config changed or unknown at the first build" end
    local media = D.MediaCount and D.MediaCount()
    if not media or media ~= D.builtMedia then return false, "media registered since the first build" end
    if NS.Talents then NS.Talents.cache = nil end   -- (a fresh scan: what a rebuild now would read)
    local ok, changed = pcall(D.LoadChanged)
    if not ok then NS.Error("load build check", changed) end
    if not ok or changed == true then return false, "a talent flips a bar's load" end
    return true, "load inputs unchanged since the " .. tostring(D.builtWhy) .. " build"
end

-- (T-569) The login / reload PEW's kept-build work (positions, one full layout, the zone refresh), run once at the
-- first OnUpdate after that event. WoW runs OnUpdate scripts after a frame's events and before it draws it, and no
-- OnUpdate runs during a loading screen, so this is still before the first frame the player sees. On a login that
-- OnUpdate is a later profiler tick than the loading screen's events (build Z2: the 16.4 ms tick ended before it);
-- on a /reload it may share their tick (no gain there, no loss). One frame, made once; the reason is kept for the
-- rebuild log (/ncdm perf load, "PEW skipped the rebuild", now at frame 1).
local keepFrame, keepWhyQ
local function KeepWork()
    keepFrame:SetScript("OnUpdate", nil)
    local D = NS.Display
    local why = keepWhyQ
    keepWhyQ = nil
    local t0, h0 = debugprofilestop(), collectgarbage("count")
    Try(D.ApplyPositions)
    Try(D.Layout, false, true)
    ZoneRefresh()
    if D.LogSkip then D.LogSkip("PEW skipped the rebuild: " .. tostring(why), debugprofilestop() - t0, collectgarbage("count") - h0) end
    NS.LoadMark("PEW kept-build work (positions, layout, refresh) done")
end
local function QueueKeepWork(why)
    keepWhyQ = why
    keepFrame = keepFrame or CreateFrame("Frame")
    keepFrame:SetScript("OnUpdate", KeepWork)
end

-- (T-492) the spec key and whether the game's spec data is initialized, for the timeline marks
local function SpecNote()
    return " [spec " .. tostring(NS.SpecKey()) .. (NS.SpecInitialized() and ", data initialized]" or ", data NOT initialized]")
end

ev:SetScript("OnEvent", function(self, event, arg1, arg2)
    if event == "PLAYER_LOGOUT" then
        -- (T-537) other profiles + spec lists not in play, as strings (only once the store was loaded)
        if loadedName ~= nil then
            local ok, err = pcall(Sweep, true)
            if not ok then PackError("logout sweep", err) end
        end
        return
    end
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        NS.LoadMark("ADDON_LOADED start" .. SpecNote())
        NS.inAddonLoaded = true                  -- (T-497) read by Container's StageCanDefer: this build stays synchronous
        self:UnregisterEvent("ADDON_LOADED")
        LoadStore()
        NS.LoadMark("LoadStore done")
        -- plain frames: fine to make in combat too
        NS.Resources.Init()
        NS.LoadMark("Resources.Init done")
        NS.Castbars.Init()
        NS.LoadMark("Castbars.Init done")
        -- Never set up in combat (a reload mid-fight): the game locks the aura
        -- buttons then, and a half-built display shows odd frames. Wait for
        -- combat to end.
        if InCombatLockdown() then
            NS.waitingForCombat = true
            NS.Print("you're in combat: the bars will load when combat ends.")
            NS.LoadMark("Display.Init deferred (combat)")
        else
            -- (T-501) the bar frames first, here where the game does not count the time (the spec may not be
            -- final yet, the frames do not depend on it): the login build then only binds them
            local okP, made, madeG, styled = pcall(NS.Display.PreMake)
            if not okP then NS.Error("pre-make bars", made) end
            NS.LoadMark("bar frames made: " .. (okP and tostring(made) or "error")
                .. ", group frames made: " .. (okP and tostring(madeG) or "error")
                .. ", bars pre-styled: " .. (okP and tostring(styled) or "error")
                .. ", for spec " .. tostring(NS.Display.premadeSpec))
            -- (T-515, T-517) the aura containers the predicted spec's saved setup will need, hidden, empty, unanchored
            -- (K.PreCreate); after PreMake, which picks the spec (D.premadeSpec) they are made for
            local okC, madeC = pcall(NS.Containers.PreCreate)
            if not okC then NS.Error("pre-create containers", madeC) end
            NS.LoadMark("aura containers made: " .. (okC and tostring(madeC) or "error"))
            NS.Display.Init()
            NS.LoadMark("Display.Init done")
        end
        NS.inAddonLoaded = false
        self:RegisterEvent("PLAYER_ENTERING_WORLD")
        self:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
        for _, e in ipairs({ "COOLDOWN_VIEWER_DATA_LOADED", "COOLDOWN_VIEWER_TABLE_HOTFIXED", "TRAIT_CONFIG_UPDATED",
            "LOADING_SCREEN_ENABLED", "LOADING_SCREEN_DISABLED" }) do
            if Safe(e) then self:RegisterEvent(e) end
        end
        self:RegisterEvent("PLAYER_REGEN_ENABLED")
        -- (T-501) the load window's attribution starts now (every file is loaded); it ends with the window.
        -- (T-505) it is in the diagnostics part: loaded here only when /ncdm perf load trace asked for this one
        -- load (never in combat). Without it, /ncdm perf load prints the plain timeline the core keeps.
        if NS.acct and NS.acct.loadTrace then
            NS.acct.loadTrace = nil
            if LT.open and not InCombatLockdown() then
                NS.EnsureDiag()
                NS.LoadMark("diagnostics part loaded (trace)")
            end
        end
        if LT.open and NS.LoadAttribStart then
            local okW, errW = pcall(NS.LoadAttribStart)
            if not okW then NS.Error("load attribution", errW) end
        end
        NS.LoadMark("ADDON_LOADED end")
        return
    end
    if LT.open then
        -- (T-488) the load events in the timeline; the login / reload PLAYER_ENTERING_WORLD starts its 3 s end
        if event == "PLAYER_ENTERING_WORLD" then
            NS.LoadMark(((arg1 == true and "PEW start (login)") or (arg2 == true and "PEW start (reload)") or "PEW start (zone-in)") .. SpecNote())
            if arg1 == true or arg2 == true then
                LT.pewT = LT.pewT or GetTime()
                LT.pewWall = LT.pewWall or (debugprofilestop and debugprofilestop() or 0)   -- (T-501) the window's end is real time
            end
        elseif event ~= "PLAYER_REGEN_ENABLED" or NS.waitingForCombat then
            NS.LoadMark(event .. SpecNote())
        end
    end
    -- the loading screen: only tells the guide when the world is ready
    if event == "LOADING_SCREEN_ENABLED" or event == "LOADING_SCREEN_DISABLED" then
        NS.WorldEvent(event)
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then NS.WorldEvent(event) end
    if event == "PLAYER_REGEN_ENABLED" then
        if NS.waitingForCombat then
            NS.waitingForCombat = nil
            NS.Display.rebuildWhy = "D.Init (after combat)"
            NS.Display.Init()
            NS.Mirror.ApplyHide()
            NS.LoadMark("Display.Init (after combat) done")
        end
        if NS.openAfterCombat then
            -- the options first; a welcome window asked for meanwhile waits for
            -- the next chance (never both at once)
            NS.openAfterCombat = nil
            -- (not over the welcome window, opened meanwhile: never both at once)
            if not guide.shown then NS.OpenOptions() end
        else
            NS.MaybeOpenWelcome()
        end
        NS.Catalog.Dirty()
        NS.Mirror.ApplyHide()
        NS.Auras.UpdateAll()
        return
    end
    -- the Tracked Bars list may have changed, or the spec's
    NS.Catalog.Dirty()
    -- (T-453) does this event rebuild the bars: a spec change, the login or a /reload (arg1 / arg2 of
    -- PLAYER_ENTERING_WORLD, plain booleans), a zone-in whose build would differ (ZoneNeedsRebuild), or bars that
    -- still wait for the spec. Worked out before the conversion below, which may change the bars itself.
    local zoneIn = event == "PLAYER_ENTERING_WORLD" and not (arg1 == true or arg2 == true)
    -- (T-488, L1) the login / reload: the build D.Init made at ADDON_LOADED stands when nothing it read changed
    local D = NS.Display
    local loadPew = event == "PLAYER_ENTERING_WORLD" and not zoneIn and not D.loadPewDone
    local keep, keepWhy = false, nil
    if loadPew then
        D.loadPewDone = true          -- (the fingerprint below is taken by D.Rebuild only until now)
        local okV, v, why = pcall(LoadBuildValid)
        keep, keepWhy = okV and v == true, okV and why or "check failed"
    end
    local rebuilds = event == "PLAYER_SPECIALIZATION_CHANGED" or not D.built
        or (event == "PLAYER_ENTERING_WORLD" and ((not zoneIn and not keep) or (zoneIn and ZoneNeedsRebuild())))
    -- T-182: icons of this spec the conversion could not decide yet (the game's aura list is of
    -- the spec played); marked bars are never looked at twice. Data only.
    if NS.ConvertDebuffBars and NS.db and (NS.db.version or 0) >= 10 and not InCombatLockdown() then
        local okC, done = pcall(NS.ConvertDebuffBars, NS.db)
        if not okC then NS.Error("debuff swipe conversion", done) end
        -- the events below that rebuild anyway need no second one; a skipped zone-in rebuild runs after all
        if okC and (done or 0) > 0 then
            if zoneIn or keep then
                rebuilds = true
                if keep then keep, keepWhy = false, "the conversion changed bars" end
            elseif not rebuilds then
                D.rebuildWhy = "conversion"
                D.Rebuild()
            end
        end
    end
    -- (or the bars still wait for the game to report the spec)
    if rebuilds then
        if event == "PLAYER_ENTERING_WORLD" then
            D.rebuildWhy = loadPew and ("PEW (" .. tostring(keepWhy) .. ")") or "PEW zone-in"
        elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
            D.rebuildWhy = "spec changed"
        else
            D.rebuildWhy = event
        end
        D.Rebuild()
        -- (T-647) the spec left: its bar list is packed a little later, out of combat (QueuePackLeft above)
        if event == "PLAYER_SPECIALIZATION_CHANGED" then QueuePackLeft() end
    elseif keep then
        -- (T-488, L1) what the skipped rebuild did besides building: the group positions (an anchor frame of an
        -- addon loaded after ours exists now), one full layout, and the zone-in refresh (every source read again,
        -- the containers asked for all their auras, the conditions, the width re-fit). Logged like a rebuild.
        -- (T-569) done at the first OnUpdate after this PLAYER_ENTERING_WORLD (KeepWork below), not here: no frame
        -- runs during the loading screen, so the build, this event and LOADING_SCREEN_DISABLED were one profiler
        -- tick (build Z2 login: 16.4 ms, 2.6 of it this work). The first OnUpdate still comes before the first
        -- frame is drawn, so the player sees the same first frame.
        QueueKeepWork(keepWhy)
    elseif zoneIn then
        ZoneRefresh()       -- (T-453) what the skipped rebuild refreshed that a loading screen can change
    end
    NS.Mirror.ApplyHide()
    NS.Fire("refresh")
    -- The guide never opens from these events (they can come before the world
    -- is there, and Blizzard closes the windows on PLAYER_ENTERING_WORLD): the
    -- watch opens it once the world is ready and the spec and bars are there.
    NS.GuideWatch()
    if event == "PLAYER_ENTERING_WORLD" then NS.LoadMark("PEW end") end
end)

-- slash

SLASH_NAIRODCDM1 = "/ncdm"
SLASH_NAIRODCDM2 = "/nairodcdm"
SlashCmdList.NAIRODCDM = function(msg)
    local raw = msg or ""                        -- (a style's name keeps its capitals)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "style" or msg:find("^style%s") then
        -- T-267: /ncdm style [list | save | apply | default | delete | undo] <name> (UI/Styles.lua)
        if NS.Styles and NS.Styles.Command then
            local ok, err = pcall(NS.Styles.Command, (raw:match("^%s*%S+%s*(.-)%s*$")))
            if not ok then NS.Error("styles", err) end
        end
    elseif msg == "lock" then
        NS.Display.SetLocked(true)
    elseif msg == "unlock" then
        NS.Display.SetLocked(false)
    elseif msg == "minimap" then
        -- show / hide the minimap button (UI/Launcher.lua)
        if NS.Launcher and NS.Launcher.SetShown then
            NS.Launcher.SetShown(NS.acct.minimap.hide)
            NS.Print("minimap button " .. (NS.acct.minimap.hide and "hidden." or "shown."))
        end
    elseif msg == "debug" then
        -- (T-505) the container cost lines are in the diagnostics part: loaded first, out of combat only
        if not InCombatLockdown() then NS.EnsureDiag() end
        NS.Debug()
    elseif msg == "debug cd" then
        -- (T-553) the short cooldown text readout (Debug/Report.lua, Rep.RunCd)
        if not InCombatLockdown() then NS.EnsureDiag() end
        NS.DebugCd()
    elseif msg == "probe" then
        NS.RunProbe("probe")
    elseif msg == "probe secrets" then
        -- (T-793) what the game hides from addons right now: focus cast, interrupt, nameplates, Doom (Debug/Secrets.lua)
        NS.RunProbe("secrets")
    elseif msg == "perf" then
        -- times our rebuild and layout passes (out of combat); see Debug/Probe.lua
        NS.RunProbe("perf")
    elseif msg == "perf start" then
        NS.RunProbe("perfstart")
    elseif msg == "perf start dispatch" then
        -- (T-423) the window plus the OnUpdate dispatch measure (Debug/Probe.lua)
        NS.RunProbe("perfstart", "dispatch")
    elseif msg == "perf start detail" then
        -- (T-457) the window plus the per-frame profiler read, its histogram and the worst frames (Debug/Probe.lua)
        NS.RunProbe("perfstart", "detail")
    elseif msg == "perf start alloc" then
        -- (T-444) the window plus KB allocated per timed area (Debug/Probe.lua)
        NS.RunProbe("perfstart", "alloc")
    elseif msg == "perf load" then
        -- (T-488) the load timeline and the rebuild log of this session (Debug/Probe.lua)
        NS.RunProbe("perfload")
    elseif msg == "perf load trace" then
        -- (T-505) the next load (one only) also records what of ours ran per frame: it loads the diagnostics
        -- part at ADDON_LOADED. An account flag, cleared at that load.
        NS.acct.loadTrace = not NS.acct.loadTrace or nil
        NS.Print(NS.acct.loadTrace and "perf load trace ON for the next load: /reload, then /ncdm perf load."
            or "perf load trace off.")
    elseif msg == "perf mem" then
        -- (T-444) live addon memory after a full collect, out of combat only (Debug/Probe.lua)
        NS.RunProbe("perfmem")
    elseif msg == "perf nocontainers" then
        -- (T-423) our aura containers off until /reload, out of combat only (Debug/Probe.lua)
        NS.RunProbe("perfnocontainers")
    elseif msg == "docs" then
        NS.RunProbe("docs")
    elseif msg == "trace" then
        NS.Auras.trace = not NS.Auras.trace
        NS.Print("aura trace " .. (NS.Auras.trace and "ON: every target/player aura check is printed" or "off"))
    elseif msg == "welcome" then
        if InCombatLockdown() then
            NS.welcomeRequested = true
            NS.Print("the welcome window opens when combat ends.")
        else
            NS.welcomeRequested = nil
            local ok, err = pcall(NS.OpenWelcome)
            if not ok then NS.Error("welcome", err)
            elseif err == false then NS.Print("the welcome window is not available.") end
        end
    elseif msg == "reset" then
        -- every group back near the centre, stacked so none overlap
        for i, id in ipairs(NS.GroupIDs()) do
            local pos = NS.CopyTable(NS.DEFAULTS.pos)
            pos.y = pos.y - (i - 1) * 120
            NS.db.groups[id].pos = pos
        end
        NS.Display.ApplyPositions()
        NS.Print("group positions reset")
    else
        -- the options window doesn't open in combat; it opens when combat ends
        if InCombatLockdown() and not NS.optionsShown then
            if NS.openAfterCombat then
                -- a second press while it is pending cancels it (T-258)
                NS.openAfterCombat = nil
                NS.Print("the options won't reopen after combat.")
            else
                NS.openAfterCombat = true
                NS.Print("the options open when combat ends.")
            end
        else
            NS.ToggleOptions()
        end
    end
end

-- /ncdm debug. (T-534) The printers are in the diagnostics part (Debug/Report.lua, loaded by the slash command out of
-- combat before this runs; once loaded it also runs in combat). Part not loaded (in combat, missing): one short line.
function NS.Debug()
    local rep = NS.ProbeTool and NS.ProbeTool.Report
    if rep and rep.Run then
        rep.Run()
        return
    end
    NS.Print(("errors recorded: %d. The debug report loads out of combat only: open /ncdm debug out of combat for details."):format(#NS.errors))
end

-- /ncdm debug cd (T-553): the short cooldown text readout; the diagnostics part prints it (one line when it is not loaded)
function NS.DebugCd()
    local rep = NS.ProbeTool and NS.ProbeTool.Report
    if rep and rep.RunCd then
        local ok, err = pcall(rep.RunCd)
        if not ok then NS.Error("debug cd", err) end
        return
    end
    NS.Print("/ncdm debug cd loads the diagnostics part out of combat only: type it out of combat once, then it also works in combat.")
end
