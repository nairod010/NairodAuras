-- Probe (development tool): /mab probe
-- 1. Saves Blizzard's own API documentation for the aura-related systems
--    (loaded from the client's Blizzard_APIDocumentationGenerated addon).
-- 2. For 15 seconds, records what each UNIT_AURA on the target carries and
--    which instance-ID based calls answer, then saves it all to
--    MyAuraBarsDB.probe. /reload afterwards writes it to disk.
local ADDON, NS = ...

local issecret = issecretvalue or function() return false end

local P = {}
NS.ProbeTool = P

local function Str(v)
    if issecret(v) then return "<secret>" end
    return tostring(v)
end

-- plain copy of a documentation table: no functions, no back references
local function Copy(t, depth, seen)
    if type(t) ~= "table" then
        if type(t) == "function" then return nil end
        return t
    end
    if depth > 6 or seen[t] then return "<ref>" end
    seen[t] = true
    local c = {}
    for k, v in pairs(t) do
        if type(v) ~= "function" and k ~= "System" and k ~= "Documentation" then
            c[tostring(k)] = Copy(v, depth + 1, seen)
        end
    end
    seen[t] = nil
    return c
end

local WANT = { "aura", "cooldownviewer", "secret", "statusbar", "duration" }

local function Wanted(sys)
    local s = ((sys.Name or "") .. " " .. (sys.Namespace or "")):lower()
    for _, w in ipairs(WANT) do
        if s:find(w, 1, true) then return true end
    end
    return false
end

function P.Docs()
    local load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
    pcall(load, "Blizzard_APIDocumentation")
    pcall(load, "Blizzard_APIDocumentationGenerated")
    local doc = _G.APIDocumentation
    if type(doc) ~= "table" or type(doc.systems) ~= "table" then
        return { error = "APIDocumentation not available" }
    end
    local out = {}
    for _, sys in ipairs(doc.systems) do
        if Wanted(sys) then
            out[#out + 1] = {
                Name = sys.Name, Namespace = sys.Namespace, Type = sys.Type,
                Functions = Copy(sys.Functions or {}, 0, {}),
                Events = Copy(sys.Events or {}, 0, {}),
                Tables = Copy(sys.Tables or {}, 0, {}),
            }
        else
            -- other systems (frame widgets included): only what mentions auras
            local fns, tabs = {}, {}
            for _, f in ipairs(sys.Functions or {}) do
                if type(f.Name) == "string" and f.Name:lower():find("aura", 1, true) then fns[#fns + 1] = Copy(f, 0, {}) end
            end
            for _, t in ipairs(sys.Tables or {}) do
                if type(t.Name) == "string" and t.Name:lower():find("aura", 1, true) then tabs[#tabs + 1] = Copy(t, 0, {}) end
            end
            if #fns > 0 or #tabs > 0 then
                out[#out + 1] = { Name = sys.Name, Namespace = sys.Namespace, Type = sys.Type, Functions = fns, Tables = tabs, partial = true }
            end
        end
    end
    return out
end

-- /mab docs: the documentation alone, no combat needed
function P.SaveDocs()
    NS.db.probe = NS.db.probe or {}
    NS.db.probe.docs = P.Docs()
    NS.Print(("docs saved (%d systems). /reload to write them to disk."):format(#NS.db.probe.docs))
end

-- what each instance-ID call says about one aura instance
local function TestInstance(log, unit, iid)
    local U = C_UnitAuras
    local function T(label, fn, ...)
        if not fn then
            log[#log + 1] = "  " .. label .. ": missing"
            return
        end
        local r = { pcall(fn, ...) }
        if not r[1] then
            log[#log + 1] = "  " .. label .. ": ERROR " .. Str(r[2])
            return
        end
        local parts = {}
        for i = 2, math.max(2, #r) do
            local v = r[i]
            if type(v) == "table" and not issecret(v) then
                local keys = {}
                for k, x in pairs(v) do keys[#keys + 1] = tostring(k) .. "=" .. Str(x) end
                table.sort(keys)
                parts[#parts + 1] = "{" .. table.concat(keys, " ") .. "}"
            elseif type(v) == "userdata" or (type(v) == "table") then
                parts[#parts + 1] = type(v) .. (issecret(v) and "<secret>" or "")
            else
                parts[#parts + 1] = Str(v)
            end
        end
        log[#log + 1] = "  " .. label .. ": " .. table.concat(parts, ", ")
    end
    T("GetAuraDataByAuraInstanceID", U.GetAuraDataByAuraInstanceID, unit, iid)
    T("IsAuraFilteredOutByInstanceID HARMFUL|PLAYER", U.IsAuraFilteredOutByInstanceID, unit, iid, "HARMFUL|PLAYER")
    T("IsAuraFilteredOutByInstanceID HELPFUL", U.IsAuraFilteredOutByInstanceID, unit, iid, "HELPFUL")
    T("GetAuraDuration", U.GetAuraDuration, unit, iid)
    T("GetAuraBaseDuration", U.GetAuraBaseDuration, unit, iid)
    T("DoesAuraHaveExpirationTime", U.DoesAuraHaveExpirationTime, unit, iid)
    T("GetAuraApplicationDisplayCount", U.GetAuraApplicationDisplayCount, unit, iid, 2, 99)
    T("GetAuraCasterGUID", U.GetAuraCasterGUID, unit, iid)
end

local function Describe(aura)
    if issecret(aura) then return "<whole aura secret>" end
    if type(aura) ~= "table" then return tostring(aura) end
    return ("iid=%s id=%s name=%s mine=%s harmful=%s"):format(Str(aura.auraInstanceID), Str(aura.spellId),
        Str(aura.name), Str(aura.isFromPlayerOrPlayerPet), Str(aura.isHarmful))
end

function P.Start()
    local log = {}
    P.log = log
    log[#log + 1] = ("start %.2f build %s inCombat %s target %s"):format(GetTime(),
        tostring(select(4, GetBuildInfo())), tostring(InCombatLockdown()), Str(UnitName("target")))

    local U = C_UnitAuras
    local function Snapshot(label)
        log[#log + 1] = label .. " inCombat=" .. tostring(InCombatLockdown())
        for _, filter in ipairs({ "HARMFUL|PLAYER", "HARMFUL" }) do
            local ok, ids = pcall(U.GetUnitAuraInstanceIDs, "target", filter)
            if not ok then
                log[#log + 1] = " GetUnitAuraInstanceIDs " .. filter .. ": ERROR " .. Str(ids)
            elseif issecret(ids) then
                log[#log + 1] = " GetUnitAuraInstanceIDs " .. filter .. ": <secret>"
            elseif type(ids) == "table" then
                local list = {}
                for i, v in ipairs(ids) do list[i] = Str(v) end
                log[#log + 1] = " GetUnitAuraInstanceIDs " .. filter .. ": " .. table.concat(list, ",")
                local first = ids[1]
                if filter == "HARMFUL|PLAYER" and (issecret(first) or first ~= nil) then TestInstance(log, "target", first) end
            else
                log[#log + 1] = " GetUnitAuraInstanceIDs " .. filter .. ": " .. Str(ids)
            end
            local ok2, auras = pcall(U.GetUnitAuras, "target", filter)
            log[#log + 1] = " GetUnitAuras " .. filter .. ": " .. (ok2 and (issecret(auras) and "<secret>"
                or (type(auras) == "table" and (#auras .. " auras") or Str(auras))) or ("ERROR " .. Str(auras)))
        end
        for _, o in ipairs(NS.Display.objs) do
            local id = o.cfg.spellIDs and o.cfg.spellIDs[1]
            if id and U.GetCooldownAuraBySpellID then
                local ok, a = pcall(U.GetCooldownAuraBySpellID, id)
                log[#log + 1] = (" GetCooldownAuraBySpellID(%d) %s: %s"):format(id, tostring(o.cfg.name),
                    ok and Describe(a) or ("ERROR " .. Str(a)))
            end
        end
    end
    Snapshot("snapshot at start")

    local events = 0
    local f = P.frame or CreateFrame("Frame")
    P.frame = f
    f:UnregisterAllEvents()
    f:RegisterUnitEvent("UNIT_AURA", "target")
    f:SetScript("OnEvent", function(_, _, unit, info)
        events = events + 1
        if events > 25 then return end
        if issecret(info) then
            log[#log + 1] = ("%.2f UNIT_AURA: info <secret>"):format(GetTime())
            return
        end
        info = info or {}
        log[#log + 1] = ("%.2f UNIT_AURA full=%s added=%s updated=%s removed=%s"):format(GetTime(),
            Str(info.isFullUpdate), tostring(info.addedAuras and #info.addedAuras),
            tostring(info.updatedAuraInstanceIDs and #info.updatedAuraInstanceIDs),
            tostring(info.removedAuraInstanceIDs and #info.removedAuraInstanceIDs))
        for i, a in ipairs(info.addedAuras or {}) do
            if i > 3 then break end
            log[#log + 1] = " added " .. Describe(a)
            local iid = not issecret(a) and type(a) == "table" and a.auraInstanceID
            if issecret(iid) or iid then TestInstance(log, unit, iid) end
        end
    end)

    NS.Print("probe running for 15 seconds: apply your DoTs on the target now (in combat).")
    C_Timer.After(15, function()
        f:UnregisterAllEvents()
        Snapshot("snapshot at end")
        log[#log + 1] = "events seen " .. events
        NS.db.probe = { log = log, docs = P.Docs() }
        NS.Print("probe done and saved. /reload to write it to disk.")
    end)
end

NS.Probe = P.Start

-- /mab perf: times our own rebuild and layout passes with the game's profiler
-- (C_AddOnProfiler.MeasureCall(func, ...) -> results, ...; results has
-- elapsedMilliseconds and allocatedBytes / deallocatedBytes) and prints the
-- addon's profiler totals. Nothing runs until the command is used.
local RUNS = 5
local TOTAL_MS = 250       -- stop repeating a pass once its runs add up to this (two runs at least)

local function Ms(v) return string.format("%.2f", v or 0) end

-- runs fn up to RUNS times; returns { first, avg, max, n, kb, events } or nil on
-- error. events: the first run's AddMeasuredCallEvent snapshots (if any).
local function Measure(name, fn)
    local first, sum, max, n, bytes, events = nil, 0, 0, 0, 0, nil
    for _ = 1, RUNS do
        local ok, res = pcall(C_AddOnProfiler.MeasureCall, fn)
        if not ok or type(res) ~= "table" then
            NS.Error("perf " .. name, ok and "no result" or res)
            break
        end
        local ms = res.elapsedMilliseconds or 0
        if not first then first, events = ms, res.events end
        sum, n = sum + ms, n + 1
        if ms > max then max = ms end
        bytes = bytes + ((res.allocatedBytes or 0) - (res.deallocatedBytes or 0))
        if n >= 2 and sum >= TOTAL_MS then break end
    end
    if n == 0 then return nil end
    return { first = first, avg = sum / n, max = max, n = n, kb = bytes / n / 1024, events = events }
end

-- the time each step took: the snapshots hold the elapsed time since the start
local function Steps(events)
    if type(events) ~= "table" or #events == 0 then return nil end
    local parts, prev = {}, 0
    for _, e in ipairs(events) do
        local at = e.elapsedMilliseconds or prev
        parts[#parts + 1] = string.format("%s %.1f", tostring(e.name), at - prev)
        prev = at
    end
    return parts
end

-- /mab perf start (T-388): a measuring window. It keeps the time, the addon memory and the
-- profiler's over-1 / over-5 ms frame counts; /mab perf then prints the difference, plus how
-- often the main passes ran. The counters are hooksecurefunc hooks on our own table functions,
-- installed once, on the first start: they only add 1 to a plain number (no arguments kept,
-- nothing read from the game). Everything here is plain numbers; no aura, duration or other
-- game value is touched, and nothing protected is called, so it may be started in combat too.
local counters = { dlight = 0, dlightrun = 0, dfull = 0, rlayout = 0, aupdate = 0, ascan = 0 }
local hooked = false
local win              -- the window: { t, mem, over1, over5, calls = { ... }, cd, gcd }

local function PMetric(m)
    local E = Enum and Enum.AddOnProfilerMetric
    if not (E and E[m] and C_AddOnProfiler and C_AddOnProfiler.GetAddOnMetric) then return nil end
    local ok, v = pcall(C_AddOnProfiler.GetAddOnMetric, ADDON, E[m])
    if ok and type(v) == "number" and not issecret(v) then return v end
    return nil
end

local function AddonKB()
    if not (UpdateAddOnMemoryUsage and GetAddOnMemoryUsage) then return nil end
    UpdateAddOnMemoryUsage()
    local v = GetAddOnMemoryUsage(ADDON)
    if type(v) == "number" and not issecret(v) then return v end
    return nil
end

local function Hook(tbl, name, fn)
    if type(tbl) ~= "table" or type(tbl[name]) ~= "function" then return end
    local ok, err = pcall(hooksecurefunc, tbl, name, fn)
    if not ok then NS.Error("perf hook " .. name, err) end
end

local function InstallCounters()
    if hooked then return end
    hooked = true
    -- light: D.Layout(true) only asks (a request, many per frame); the flush calls
    -- D.Layout(true, true) (a run, at most one per frame)
    Hook(NS.Display, "Layout", function(light, now)
        if light == true then
            if now == true then counters.dlightrun = counters.dlightrun + 1
            else counters.dlight = counters.dlight + 1 end
        else
            counters.dfull = counters.dfull + 1
        end
    end)
    Hook(NS.Resources, "Layout", function() counters.rlayout = counters.rlayout + 1 end)
    Hook(NS.Auras, "Update", function() counters.aupdate = counters.aupdate + 1 end)
    Hook(NS.Auras, "ScanOwn", function() counters.ascan = counters.ascan + 1 end)
end

-- (T-401) Per-area CPU times for the window. While the window is open, each area's table function is
-- swapped for a timed wrapper (debugprofilestop before and after); WindowNow puts the originals back,
-- so nothing is timed once /mab perf has printed (and nothing at all before the first start).
-- A wrapper passes the arguments and the results through untouched (`return Leave(a, orig(...))`: no
-- table per call, nothing read or compared but debugprofilestop numbers and plain counters). Nested
-- areas (Cooldowns.UpdateAll -> Bar:Tick, Display.Layout -> Containers.Place) are counted in both
-- totals; "own" is the time without the timed areas inside. A probe frame counts the frames and adds
-- up the outermost times per frame (its OnUpdate runs once a frame, in no fixed order with ours, so a
-- frame boundary is approximate).
-- { key, label, the table (looked up at start), function name }
local AREAS = {
    { "tick", "Bar:Tick (all bars)", function() return NS.Display and NS.Display.Bar end, "Tick" },
    { "poll", "Resources poll", function() return NS.Resources end, "Poll" },
    { "rclass", "Resources.UpdateClass", function() return NS.Resources end, "UpdateClass" },
    { "rshown", "Resources.ApplyShown", function() return NS.Resources end, "ApplyShown" },
    { "rlayout", "Resources.Layout", function() return NS.Resources end, "Layout" },
    { "cond", "Display.CheckConditions", function() return NS.Display end, "CheckConditions" },
    { "dlayout", "Display.Layout", function() return NS.Display end, "Layout" },
    { "cd", "Cooldowns.UpdateAll", function() return NS.Cooldowns end, "UpdateAll" },
    { "item", "Items.UpdateAll", function() return NS.Items end, "UpdateAll" },
    { "aupd", "Auras.Update", function() return NS.Auras end, "Update" },
    { "ascan", "Auras.ScanOwn", function() return NS.Auras end, "ScanOwn" },
    { "kstyle", "Containers.StyleButton", function() return NS.Containers end, "StyleButton" },
    { "kplace", "Containers.Place", function() return NS.Containers end, "Place" },
    { "krefresh", "Containers.Refresh", function() return NS.Containers end, "Refresh" },
    { "kovl", "Containers.StyleOverlays", function() return NS.Containers end, "StyleOverlays" },
    { "cast", "Cast bar tick", function() return NS.Castbars end, "CastTick" },
    { "gcd", "GCD bar tick", function() return NS.Castbars end, "GCDTick" },
    { "gcdstart", "Castbars.StartGCD", function() return NS.Castbars end, "StartGCD" },
    -- (T-409) the event and hook handlers that were not timed: each frame script / hook calls the table
    -- entry at call time (Auras.lua, Container.lua, Mirror.lua), so swapping the entry times it
    { "aev", "Auras events (UNIT_AURA, target)", function() return NS.Auras end, "OnEvent" },
    { "kev", "Containers events", function() return NS.Containers end, "OnEvent" },
    { "kovlev", "Containers overlay events", function() return NS.Containers end, "OnOverlayEvent" },
    { "kicon", "Containers icon SetTexture hook", function() return NS.Containers end, "OnIconTexture" },
    { "kapply", "Containers.Apply", function() return NS.Containers end, "Apply" },
    { "kstyleall", "Containers.StyleAll", function() return NS.Containers end, "StyleAll" },
    { "krelayout", "Containers.Relayout", function() return NS.Containers end, "Relayout" },
    { "kovlapply", "Containers.ApplyOverlays", function() return NS.Containers end, "ApplyOverlays" },
    { "ktints", "Containers.SetTints", function() return NS.Containers end, "SetTints" },
    -- (T-413) what Cooldowns.UpdateAll calls into (Bar methods are looked up on the class at call time)
    -- (T-433) what Bar:Tick calls per tick, so its own time splits: the text write (NS.SetTimeText, looked up
    -- at call time by Bar:Tick, also under its pcall), the end of a clock (FeedIdle -> SetActive) and a restyle
    -- (TickCache). GetRemainingDuration is a C method on each duration object: it stays in Tick's own time.
    { "settext", "NS.SetTimeText (time text write)", function() return NS end, "SetTimeText" },
    { "bfeedidle", "Bar:FeedIdle", function() return NS.Display and NS.Display.Bar end, "FeedIdle" },
    { "bsetactive", "Bar:SetActive", function() return NS.Display and NS.Display.Bar end, "SetActive" },
    { "btickcache", "Bar:TickCache", function() return NS.Display and NS.Display.Bar end, "TickCache" },
    { "bfeedcd", "Bar:FeedCooldown", function() return NS.Display and NS.Display.Bar end, "FeedCooldown" },
    { "bfeedready", "Bar:FeedReady", function() return NS.Display and NS.Display.Bar end, "FeedReady" },
    { "bfeedtext", "Bar:FeedText", function() return NS.Display and NS.Display.Bar end, "FeedText" },
    { "bfeedch", "Bar:FeedCharges", function() return NS.Display and NS.Display.Bar end, "FeedCharges" },
    { "bgrey", "Bar:ApplyGrey", function() return NS.Display and NS.Display.Bar end, "ApplyGrey" },
    { "kgate", "Containers.GateBar", function() return NS.Containers end, "GateBar" },
    -- (T-425) pass 8: every event handler and the on-demand flush / sweep / tick bodies, as table entries
    -- (an entry a build doesn't have yet is skipped at start: no record, no line)
    { "cdev", "Cooldowns.OnEvent", function() return NS.Cooldowns end, "OnEvent" },
    { "cdflush", "Cooldowns.Flush", function() return NS.Cooldowns end, "Flush" },
    { "cdsweep", "Cooldowns.Sweep", function() return NS.Cooldowns end, "Sweep" },
    { "itev", "Items.OnEvent", function() return NS.Items end, "OnEvent" },
    { "itflush", "Items.Flush", function() return NS.Items end, "Flush" },
    { "itsweep", "Items.Sweep", function() return NS.Items end, "Sweep" },
    { "totev", "Totems.OnEvent", function() return NS.Totems end, "OnEvent" },
    { "rev", "Resources.OnEvent", function() return NS.Resources end, "OnEvent" },
    { "rsouls", "Resources.OnSoulsEvent", function() return NS.Resources end, "OnSoulsEvent" },
    { "cbev", "Castbars.OnEvent", function() return NS.Castbars end, "OnEvent" },
    { "dcond", "Display.CondTick", function() return NS.Display end, "CondTick" },
    { "dicon", "Display.OnIconEvent", function() return NS.Display end, "OnIconEvent" },
    { "mxalpha", "Mirror viewer SetAlpha hook", function() return NS.Mirror end, "OnViewerAlpha" },
    { "mxhide", "Mirror.ApplyHide", function() return NS.Mirror end, "ApplyHide" },
}

-- (T-409) The addon's OnUpdate drivers, counted once a second while the window is open (nothing
-- hooked: GetScript and IsVisible on our own frames). A driver runs this frame when a script is set
-- and the frame is visible; a secret IsVisible is not counted. Bar frames are counted apart. The
-- getters read optional fields: a driver whose frame is a local in its file shows as "not reachable"
-- until its owner exposes it under that name.
local DRIVERS = {
    { "cast bar", function() local CB = NS.Castbars; return CB and CB.cast and CB.cast.driver end },
    { "GCD bar", function() local CB = NS.Castbars; return CB and CB.gcd and CB.gcd.anchor end },
    -- (third field: the frame is a local in its file; nil means "not reachable", not "not built yet")
    { "Resources poll", function() return NS.Resources and NS.Resources.pollFrame end, true },
    { "Cooldowns sweep", function() return NS.Cooldowns and NS.Cooldowns.frame end, true },
    { "Items sweep", function() return NS.Items and NS.Items.frame end, true },
    { "conditions tick", function() return NS.Display and NS.Display.condFrame end, true },
    { "light layout flush", function() return NS.Display and NS.Display.lightFrame end, true },
    { "cast bar repark", function() return NS.Castbars and NS.Castbars.repark end, true },
    -- (T-412) the one shared frame that ticks every bar (Render/Bars.lua)
    { "bar driver", function() return NS.Display and NS.Display.barDriver end, true },
}
local SAMPLE_EVERY = 1
local T = {
    on = false, swapped = {},                    -- swapped: { tbl, name, orig, wrapper } per installed area
    rec = {},                                    -- key -> { label, ms, own, n, max, over }
    depth = 0, t0 = {}, kids = {},               -- the nesting stack (numbers only)
    frameSum = 0, frames = 0, worst = 0, over05 = 0, over1 = 0, outer = 0, unbalanced = 0, cost = 0,
    -- (T-409) the once-a-second samples: OnUpdate drivers and the Lua heap (plain numbers only)
    nextSample = 0, samples = 0, upSum = 0, upMax = 0, barSum = 0, otherSum = 0,
    heapLast = nil, heapGrow = 0, heapMaxGrow = 0, heapDrops = 0, heapSecs = 0, heapNow = 0,
    unreachable = {},
    -- (T-423) the game profiler's RecentAverageTime for the addon, once a second (plain numbers only)
    profOn = false, profSum = 0, profN = 0, profMin = nil, profMax = nil,
    -- (T-425) per sample: pending NS.wakes by name, and whether the Resources ticker exists
    wakeN = {}, wakeOrder = {}, tickerOn = 0,
    -- (T-433) per sample: the running bars' clocks by kind / text path / time format (plain fields of our bars)
    mixN = {}, mixOrder = {},
    -- (T-423) /mab perf start dispatch: alternating phases A (normal) / B (+ DUMMIES empty OnUpdates)
    dispatch = false, phase = nil, phaseEnd = 0, phaseStart = 0,
    ph = { A = { sum = 0, n = 0, phases = 0 }, B = { sum = 0, n = 0, phases = 0 } },
    -- (T-423) event counts: ev[event][unit] = { c = in combat, o = out of combat }; combat seconds
    evc = {}, inCombat = false, combatSince = nil, combatSecs = 0,
}

-- (T-423) the dispatch measure: 20 of the Probe's own frames, made on the first dispatch run, whose
-- empty OnUpdate is set only in phase B; a phase lasts PHASE seconds and its first SETTLE seconds are
-- not averaged (the profiler's "recent" average lags behind a switch)
local DUMMIES, PHASE, SETTLE = 20, 20, 5
local dummies = {}
local function Empty() end
local function SetDummies(on)
    if on then
        for i = 1, DUMMIES do
            local f = dummies[i]
            if not f then
                f = CreateFrame("Frame")
                dummies[i] = f
            end
            f:SetScript("OnUpdate", Empty)
        end
    else
        for i = 1, #dummies do dummies[i]:SetScript("OnUpdate", nil) end
    end
end
local dps = debugprofilestop

local function Leave(a, ...)
    local d = dps() - T.t0[T.depth]
    local own = d - T.kids[T.depth]
    T.depth = T.depth - 1
    if T.depth > 0 then
        T.kids[T.depth] = T.kids[T.depth] + d
    else
        T.frameSum = T.frameSum + d
        T.outer = T.outer + d
    end
    a.ms, a.own, a.n = a.ms + d, a.own + own, a.n + 1
    if d > a.max then a.max = d end
    if d > 0.5 then a.over = a.over + 1 end
    return ...
end

local function Timed(a, orig)
    return function(...)
        if not T.on then return orig(...) end
        local depth = T.depth + 1
        T.depth = depth
        T.kids[depth] = 0
        T.t0[depth] = dps()
        return Leave(a, orig(...))
    end
end

-- (T-409) does f's OnUpdate run now: a script set and the frame visible (a secret answer is not counted)
local function Running(f)
    if type(f) ~= "table" or not f.GetScript or not f:GetScript("OnUpdate") then return false end
    local v = f:IsVisible()
    return not issecret(v) and v == true
end

-- (T-409) one sample: the running OnUpdate drivers (bars apart) and the Lua heap's change since the last
local function Sample()
    local bars, other = 0, 0
    local D = NS.Display
    -- (T-412) with the shared bar driver, D.RunningBars() is the number of bars it ticks (a plain number);
    -- those bars are not scripts of their own, so they are shown apart and only the driver counts as a script
    local shared = D and type(D.RunningBars) == "function"
    if shared then
        local ok, v = pcall(D.RunningBars)
        if ok and type(v) == "number" and not issecret(v) then bars = v end
    elseif D and type(D.objs) == "table" then
        for _, o in ipairs(D.objs) do
            if o.tickSet == true and Running(o.f) then bars = bars + 1 end
        end
    end
    for _, d in ipairs(DRIVERS) do
        if Running(d[2]()) then other = other + 1 end
    end
    local n = shared and other or (bars + other)
    T.samples = T.samples + 1
    T.upSum, T.barSum, T.otherSum = T.upSum + n, T.barSum + bars, T.otherSum + other
    if n > T.upMax then T.upMax = n end
    local kb = collectgarbage("count")
    if T.heapLast then
        local d = kb - T.heapLast
        T.heapSecs = T.heapSecs + 1
        if d >= 0 then
            T.heapGrow = T.heapGrow + d
            if d > T.heapMaxGrow then T.heapMaxGrow = d end
        else
            T.heapDrops = T.heapDrops + 1
        end
    end
    T.heapLast, T.heapNow = kb, kb
    -- (T-425) the on-demand wake-ups (Core NS.NewWake): which are pending now; the Resources poll ticker
    local wakes = NS.wakes
    if type(wakes) == "table" then
        for _, w in ipairs(wakes) do
            local name = tostring(w.name)
            if T.wakeN[name] == nil then
                T.wakeN[name] = 0
                T.wakeOrder[#T.wakeOrder + 1] = name
            end
            if w.due then T.wakeN[name] = T.wakeN[name] + 1 end
        end
    end
    if NS.Resources and NS.Resources.pollTicker ~= nil then T.tickerOn = T.tickerOn + 1 end
    -- (T-433) the running clocks (our own bars only: D.objs, plain fields we set; nothing read from the game)
    local Dm = NS.Display
    if Dm and type(Dm.objs) == "table" then
        local function Add(label)
            if T.mixN[label] == nil then
                T.mixN[label] = 0
                T.mixOrder[#T.mixOrder + 1] = label
            end
            T.mixN[label] = T.mixN[label] + 1
        end
        for _, o in ipairs(Dm.objs) do
            local c = o.tickSet == true and o.clock
            if type(c) == "table" then
                local kind = type(c.kind) == "string" and c.kind or "?"
                if not (o.tShow and not o.hideOwnCooldown) then
                    Add(kind .. " (no text)")
                elseif kind == "object" then
                    Add("object: " .. (type(o.textPath) == "string" and o.textPath or "not yet written"))
                else
                    Add(kind .. (o.fillGame and " (game fill)" or " (Lua fill every frame)"))
                end
                Add("format " .. (type(o.tFmt) == "string" and o.tFmt or "?"))
            end
        end
    end
    -- (T-423) the game profiler's recent average for the addon (ms per frame), plain only
    if T.profOn then
        local v = PMetric("RecentAverageTime")
        if v then
            T.profSum, T.profN = T.profSum + v, T.profN + 1
            if not T.profMin or v < T.profMin then T.profMin = v end
            if not T.profMax or v > T.profMax then T.profMax = v end
            if T.dispatch and T.phase and GetTime() - T.phaseStart >= SETTLE then
                local p = T.ph[T.phase]
                p.sum, p.n = p.sum + v, p.n + 1
            end
        end
    end
end

-- (T-423) Event counts while the window is open: one plain frame of the Probe's, registered at the start and
-- unregistered at the stop. Only the event name and the unit token are used: a secret unit counts as "?",
-- and no payload field (updateInfo and the rest) is read. Combat is followed by the regen events
-- (InCombatLockdown is still false inside PLAYER_REGEN_DISABLED), starting from InCombatLockdown().
local evFrame
local EV_UNIT = { "UNIT_AURA", "UNIT_FLAGS", "UNIT_FACTION" }
local EV_PLAIN = { "PLAYER_TARGET_CHANGED", "SPELL_UPDATE_COOLDOWN" }
local function OnCountEvent(_, event, unit)
    if event == "PLAYER_REGEN_DISABLED" then
        if not T.inCombat then T.inCombat, T.combatSince = true, GetTime() end
        return
    elseif event == "PLAYER_REGEN_ENABLED" then
        if T.inCombat and T.combatSince then T.combatSecs = T.combatSecs + (GetTime() - T.combatSince) end
        T.inCombat, T.combatSince = false, nil
        return
    end
    local u = ""
    if issecret(unit) then u = "?" elseif type(unit) == "string" then u = unit end
    local byUnit = T.evc[event]
    if not byUnit then
        byUnit = {}
        T.evc[event] = byUnit
    end
    local c = byUnit[u]
    if not c then
        c = { c = 0, o = 0 }
        byUnit[u] = c
    end
    if T.inCombat then c.c = c.c + 1 else c.o = c.o + 1 end
end

local function StartEvents()
    if not evFrame then
        evFrame = CreateFrame("Frame")
        evFrame:SetScript("OnEvent", OnCountEvent)
    end
    wipe(T.evc)
    T.inCombat = InCombatLockdown() and true or false
    T.combatSince = T.inCombat and GetTime() or nil
    T.combatSecs = 0
    for _, e in ipairs(EV_UNIT) do pcall(evFrame.RegisterUnitEvent, evFrame, e, "player", "target") end
    for _, e in ipairs(EV_PLAIN) do pcall(evFrame.RegisterEvent, evFrame, e) end
    evFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
    evFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
end

local function StopEvents()
    if not evFrame then return end
    evFrame:UnregisterAllEvents()
    if T.inCombat and T.combatSince then T.combatSecs = T.combatSecs + (GetTime() - T.combatSince) end
    T.inCombat, T.combatSince = false, nil
end

-- once a frame while the window is open: the frame count and the outermost time of the last frame
local probe = CreateFrame("Frame")
local function ProbeTick()
    local now = GetTime()
    -- (T-423) the dispatch measure's phases (GetTime only)
    if T.dispatch and now >= T.phaseEnd then
        T.phase = (T.phase == "A") and "B" or "A"
        T.phaseStart, T.phaseEnd = now, now + PHASE
        T.ph[T.phase].phases = T.ph[T.phase].phases + 1
        SetDummies(T.phase == "B")
    end
    if now >= T.nextSample then
        T.nextSample = now + SAMPLE_EVERY
        Sample()
    end
    T.frames = T.frames + 1
    if T.depth ~= 0 then                         -- an error left a call open: start the stack again
        T.unbalanced = T.unbalanced + 1
        T.depth = 0
    end
    local f = T.frameSum
    T.frameSum = 0
    if f > T.worst then T.worst = f end
    if f > 0.5 then T.over05 = T.over05 + 1 end
    if f > 1 then T.over1 = T.over1 + 1 end
end

-- about what one timed call adds (two debugprofilestop reads), in ms
local function TimerCost()
    local t = dps()
    for _ = 1, 2000 do dps(); dps() end
    return (dps() - t) / 2000
end

local function StopTiming()
    T.on = false
    if NS.Cooldowns and NS.Cooldowns.Profile then NS.Cooldowns.Profile(nil) end   -- (T-413) the pass split stops adding up
    probe:SetScript("OnUpdate", nil)
    StopEvents()                                 -- (T-423)
    if T.dispatch then
        T.dispatch = false
        SetDummies(false)
    end
    for _, s in ipairs(T.swapped) do
        -- put back only what is still ours (a later replacement keeps its place; our wrapper then just passes through)
        if s.tbl[s.name] == s.wrapper then s.tbl[s.name] = s.orig end
    end
    wipe(T.swapped)
end

local function StartTiming(mode)
    StopTiming()
    if not dps then return end
    -- (T-423) the profiler samples, the event counts and (mode "dispatch") the A/B phases
    local CAP = C_AddOnProfiler
    local okE, en = false, nil
    if CAP and CAP.IsEnabled then okE, en = pcall(CAP.IsEnabled) end
    T.profOn = okE and not issecret(en) and en == true
    T.profSum, T.profN, T.profMin, T.profMax = 0, 0, nil, nil
    T.ph.A.sum, T.ph.A.n, T.ph.A.phases, T.ph.B.sum, T.ph.B.n, T.ph.B.phases = 0, 0, 0, 0, 0, 0
    T.dispatch = mode == "dispatch" and T.profOn
    T.phase, T.phaseEnd, T.phaseStart = nil, 0, 0
    StartEvents()
    wipe(T.rec)
    T.depth, T.frameSum, T.frames, T.worst, T.over05, T.over1, T.outer, T.unbalanced = 0, 0, 0, 0, 0, 0, 0, 0
    T.nextSample, T.samples, T.upSum, T.upMax, T.barSum, T.otherSum = 0, 0, 0, 0, 0, 0
    T.heapLast, T.heapGrow, T.heapMaxGrow, T.heapDrops, T.heapSecs, T.heapNow = nil, 0, 0, 0, 0, 0
    wipe(T.wakeN); wipe(T.wakeOrder); T.tickerOn = 0     -- (T-425)
    wipe(T.mixN); wipe(T.mixOrder)                       -- (T-433)
    wipe(T.unreachable)
    for _, d in ipairs(DRIVERS) do
        if d[3] and type(d[2]()) ~= "table" then T.unreachable[#T.unreachable + 1] = d[1] end
    end
    T.cost = TimerCost()
    -- (T-413) the cooldown pass split (plain numbers added up inside Cooldowns.lua while this is set) and
    -- the causes counters at the start (the window prints the difference)
    T.cdp = { reindex = 0, reads = 0, nreads = 0, feeds = 0, bars = 0, nbars = 0, passes = 0, total = 0, fplain = 0, fsecret = 0 }
    T.cdcause0 = {}
    local CDm = NS.Cooldowns
    if CDm and type(CDm.causes) == "table" then
        for k, v in pairs(CDm.causes) do T.cdcause0[k] = v end
    end
    if CDm and CDm.Profile then CDm.Profile(T.cdp) end
    for _, area in ipairs(AREAS) do
        local tbl = area[3]()
        local name = area[4]
        local orig = type(tbl) == "table" and tbl[name]
        if type(orig) == "function" then
            local a = { label = area[2], ms = 0, own = 0, n = 0, max = 0, over = 0 }
            T.rec[area[1]] = a
            local w = Timed(a, orig)
            tbl[name] = w
            T.swapped[#T.swapped + 1] = { tbl = tbl, name = name, orig = orig, wrapper = w }
        end
    end
    T.on = true
    probe:SetScript("OnUpdate", ProbeTick)
end

function NS.PerfStart(mode)
    InstallCounters()                            -- (the counter hooks first: the timed wrappers go around them)
    StartTiming(mode)
    local CD, CB = NS.Cooldowns, NS.Castbars
    win = {
        t = GetTime(), mem = AddonKB(), over1 = PMetric("CountTimeOver1Ms"), over5 = PMetric("CountTimeOver5Ms"),
        calls = { dlight = counters.dlight, dlightrun = counters.dlightrun, dfull = counters.dfull, rlayout = counters.rlayout,
            aupdate = counters.aupdate, ascan = counters.ascan },
        cd = CD and CD.updates, gcd = CB and CB.gcdReads,
    }
    if mode == "dispatch" then
        if T.dispatch then
            NS.Print(string.format("perf window started with the dispatch measure: %d s phases, every other one adds %d empty OnUpdate scripts. Stand still or fight evenly for 2 minutes or more, then /mab perf.", PHASE, DUMMIES))
        else
            NS.Print("perf window started, but the dispatch measure needs the game's addon profiler (C_AddOnProfiler.IsEnabled is false).")
        end
    else
        NS.Print("perf window started. Fight, then leave combat and use /mab perf. (Also: /mab perf start dispatch, /mab perf nocontainers)")
    end
end

-- (T-423) /mab perf nocontainers: turns our aura containers off until /reload (Sources/Container.lua's
-- K.PerfDisable, out of combat only), for an A/B with AddonPulse or the profiler line of /mab perf
function NS.PerfNoContainers()
    local K = NS.Containers
    if InCombatLockdown() then
        NS.Print("perf nocontainers: only out of combat.")
        return
    end
    if not (K and type(K.PerfDisable) == "function") then
        NS.Print("perf nocontainers: not available in this build.")
        return
    end
    local ok, res, msg = pcall(K.PerfDisable)
    if not ok then
        NS.Error("perf nocontainers", res)
        NS.Print("perf nocontainers: failed (see /mab debug).")
    elseif res == false then
        NS.Print("perf nocontainers: " .. (type(msg) == "string" and msg or "refused (only out of combat)."))
    else
        NS.Print("our aura containers are off until /reload: container bars and overlays stop updating.")
    end
end

-- the window's numbers now (taken at the start of /mab perf, before its own passes run: those
-- call the hooked functions too and would count as the player's)
local function WindowNow()
    if not win then return nil end
    StopTiming()                                 -- (T-401) before /mab perf's own passes, which call the timed areas too
    local CD, CB = NS.Cooldowns, NS.Castbars
    return {
        t = GetTime(), mem = AddonKB(), over1 = PMetric("CountTimeOver1Ms"), over5 = PMetric("CountTimeOver5Ms"),
        c = { dlight = counters.dlight, dlightrun = counters.dlightrun, dfull = counters.dfull, rlayout = counters.rlayout,
            aupdate = counters.aupdate, ascan = counters.ascan },
        cd = CD and CD.updates, gcd = CB and CB.gcdReads,
        causes = CD and type(CD.causes) == "table" and { forced = CD.causes.forced, ids = CD.causes.ids, uncertain = CD.causes.uncertain,
            charges = CD.causes.charges, override = CD.causes.override, followup = CD.causes.followup,
            safety = CD.causes.safety, sweep = CD.causes.sweep } or nil,
    }
end

local function PrintWindow(print, now)
    if not (win and now) then return end
    local secs = math.max(0.001, now.t - win.t)
    print(string.format("window: %.1f s since /mab perf start", secs))
    if now.mem and win.mem then
        local d = now.mem - win.mem
        print(string.format("  addon memory: %+.0f KB, %+.1f KB/s%s", d, d / secs,
            d < 0 and " (a garbage collection ran: repeat the run)" or ""))
    else
        print("  addon memory: ? (not available)")
    end
    print(string.format("  frames over 1 ms: %s, over 5 ms: %s",
        (now.over1 and win.over1) and tostring(now.over1 - win.over1) or "?",
        (now.over5 and win.over5) and tostring(now.over5 - win.over5) or "?"))
    local function Line(label, n)
        print(string.format("  %s: %d calls, %.1f/s", label, n, n / secs))
    end
    local c, w = now.c, win.calls
    print("  calls:")
    Line("Display.Layout light requests", c.dlight - w.dlight)
    Line("Display.Layout light runs", c.dlightrun - w.dlightrun)
    Line("Display.Layout full", c.dfull - w.dfull)
    Line("Resources.Layout", c.rlayout - w.rlayout)
    Line("Auras.Update", c.aupdate - w.aupdate)
    Line("Auras.ScanOwn", c.ascan - w.ascan)
    if now.cd then Line("cooldown passes", now.cd - (win.cd or 0)) end
    if type(now.gcd) == "number" then Line("GCD reads", now.gcd - (win.gcd or 0)) end
    -- (T-401) CPU by area, busiest first (own time per frame)
    local frames = T.frames
    if frames == 0 then
        print("  CPU by area: no frames timed (debugprofilestop missing, or the window was not started)")
        return
    end
    print(string.format("  CPU by area (ms per frame over %d frames, ~%.0f fps; own = without timed areas inside):",
        frames, frames / secs))
    local list, idle, calls = {}, {}, 0
    for _, area in ipairs(AREAS) do
        local a = T.rec[area[1]]
        if a and a.n > 0 then
            list[#list + 1] = a
            calls = calls + a.n
        elseif a then
            idle[#idle + 1] = a.label
        end
    end
    table.sort(list, function(x, y) return x.own > y.own end)
    for _, a in ipairs(list) do
        print(string.format("    %s: %.4f ms/frame (own %.4f), %d calls, max %.3f ms%s", a.label, a.ms / frames,
            a.own / frames, a.n, a.max, a.over > 0 and string.format(", %d calls over 0.5 ms", a.over) or ""))
    end
    if #idle > 0 then print("    not called: " .. table.concat(idle, ", ")) end
    -- (T-413) why the cooldown passes ran, and where a pass spends its time
    local cp, CDm = T.cdp, NS.Cooldowns
    if cp and CDm and type(CDm.causes) == "table" and now.causes then
        local order = { "forced", "ids", "uncertain", "charges", "override", "followup", "safety", "sweep" }
        local parts = {}
        for _, k in ipairs(order) do
            parts[#parts + 1] = k .. " " .. tostring((now.causes[k] or 0) - (T.cdcause0[k] or 0))
        end
        print("  cooldown pass causes: " .. table.concat(parts, ", "))
        if cp.passes > 0 then
            local n = cp.passes
            local rest = cp.total - cp.reindex - cp.reads - cp.feeds
            print(string.format("  cooldown passes: %d, bars read per pass avg %.1f of %.1f; per pass %.3f ms (max in the area list): reindex %.3f, game reads %.3f (%.1f calls), bar feeds %.3f, rest %.3f (loop, Wants, swap logic, pcall)",
                n, cp.bars / n, cp.nbars / n, cp.total / n, cp.reindex / n, cp.reads / n, cp.nreads / n, cp.feeds / n, rest / n))
        else
            print("  cooldown passes: none in the window")
        end
        -- (T-415) were the start / length of the fed cooldowns readable: only a plain one can be skipped
        print(string.format("  cooldown feeds: plain %d, secret %d", cp.fplain or 0, cp.fsecret or 0))
    end
    print(string.format("  timed total: %.4f ms/frame; worst frame %.3f ms; frames over 0.5 ms: %d, over 1 ms: %d",
        T.outer / frames, T.worst, T.over05, T.over1))
    -- (T-423) the game profiler's own average for the addon (everything charged to it), and the gap
    if T.profN > 0 then
        local avg, timed, fps = T.profSum / T.profN, T.outer / frames, frames / secs
        print(string.format("  game profiler: avg %.4f ms/frame (min %.4f / max %.4f, %d samples of RecentAverageTime)%s",
            avg, T.profMin or 0, T.profMax or 0, T.profN, T.ph.B.n > 0 and "; includes the dispatch measure's phase B" or ""))
        print(string.format("  untimed: %.4f - %.4f = %.4f ms/frame (%.2f ms/s at ~%.0f fps)",
            avg, timed, avg - timed, (avg - timed) * fps, fps))
    else
        print("  game profiler: not available (C_AddOnProfiler is off or gave no plain number)")
    end
    -- (T-423) the dispatch measure: the profiler average per phase; B has DUMMIES more empty OnUpdates a frame
    local A, B = T.ph.A, T.ph.B
    if A.n > 0 and B.n > 0 then
        local a, b = A.sum / A.n, B.sum / B.n
        print(string.format("  dispatch measure: phase A (normal) %.4f ms/frame (%d phases, %d samples), phase B (+%d empty OnUpdates) %.4f ms/frame (%d phases, %d samples)",
            a, A.phases, A.n, DUMMIES, b, B.phases, B.n))
        print(string.format("  one OnUpdate dispatch ~ %.2f us (B - A over %d scripts; uneven fighting between phases skews it: repeat if negative)",
            (b - a) * 1000 / DUMMIES, DUMMIES))
    elseif A.phases + B.phases > 0 then
        print(string.format("  dispatch measure: not enough samples (run it for at least %d s)", 2 * PHASE + 2 * SETTLE))
    end
    print(string.format("  timer cost: ~%.2f us per timed call, ~%.4f ms/frame of the numbers above%s",
        T.cost * 1000, T.cost * calls / frames, T.unbalanced > 0 and string.format(" (%d frames reset after an error)", T.unbalanced) or ""))
    -- (T-409) the once-a-second samples
    if T.samples > 0 then
        local s = T.samples
        print(string.format("  OnUpdate scripts running (sampled each second, %d samples): avg %.1f, max %d per frame (drivers incl. the shared bar driver; the perf probe itself not counted)",
            s, T.upSum / s, T.upMax))
        print(string.format("    bars ticked by the driver: avg %.1f per frame", T.barSum / s))
        -- (T-425) the on-demand wake-ups (not OnUpdate scripts: one C_Timer call when due)
        if #T.wakeOrder > 0 then
            local parts, total = {}, 0
            for _, name in ipairs(T.wakeOrder) do
                local n = T.wakeN[name] / s
                total = total + n
                parts[#parts + 1] = string.format("%s %.2f", name, n)
            end
            print(string.format("    wake-ups pending: avg %.2f per sample (%s)", total, table.concat(parts, ", ")))
        else
            print("    wake-ups pending: none made (NS.NewWake not used by this build)")
        end
        print(string.format("    Resources ticker: on %.0f %% of samples", 100 * T.tickerOn / s))
        -- (T-433) which clocks Bar:Tick runs: kind / text path, and the time formats (average bars per sample)
        if #T.mixOrder > 0 then
            local parts = {}
            for _, label in ipairs(T.mixOrder) do
                parts[#parts + 1] = string.format("%s %.1f", label, T.mixN[label] / s)
            end
            print("    running clocks (avg bars per sample): " .. table.concat(parts, ", "))
        end
        if #T.unreachable > 0 then
            print("    not reachable, not counted (frame is a local in its file): " .. table.concat(T.unreachable, ", "))
        end
    end
    if T.heapSecs > 0 then
        print(string.format("  Lua heap, all addons (collectgarbage count): +%.1f KB/s net growth, max +%.0f KB in one second, %d of %d seconds with a net drop (the collector ran); now %.1f MB",
            T.heapGrow / T.heapSecs, T.heapMaxGrow, T.heapDrops, T.heapSecs, T.heapNow / 1024))
    end
    -- (T-423) the counted events: per second in combat, the out-of-combat count in brackets
    local cs = T.combatSecs
    local order = { "UNIT_AURA", "UNIT_FLAGS", "UNIT_FACTION", "PLAYER_TARGET_CHANGED", "SPELL_UPDATE_COOLDOWN" }
    local unitOrder = { "player", "target", "?", "" }
    if cs > 0 then
        print(string.format("  events per second in combat (%.0f s in combat; out-of-combat counts in brackets):", cs))
    else
        print("  events (no combat in the window; counts out of combat):")
    end
    for _, e in ipairs(order) do
        local byUnit = T.evc[e]
        local parts = {}
        if byUnit then
            for _, u in ipairs(unitOrder) do
                local c = byUnit[u]
                if c then
                    local label = (u == "" and "" or (u == "?" and "secret unit " or (u .. " ")))
                    if cs > 0 then
                        parts[#parts + 1] = string.format("%s%.1f/s (%d)", label, c.c / cs, c.o)
                    else
                        parts[#parts + 1] = string.format("%s%d", label, c.o)
                    end
                end
            end
        end
        print("    " .. e .. ": " .. (#parts > 0 and table.concat(parts, ", ") or "none"))
    end
    print("  untimed: Blizzard's aura-container code on our containers (UNIT_AURA inside the template), OnUpdate dispatch, GC steps and other addons; AddonPulse minus the timed total is the rest")
end

-- (T-423) Sources/Container.lua's K.PerfCounts (T-422), if this build has it: one table with cp / gp (player
-- containers / groups), ct / gt (target), clones, cloneGroups, ovl (overlay slots), gates, buttons
local function PrintContainerCounts(print)
    local K = NS.Containers
    if not (K and type(K.PerfCounts) == "function") then return end
    local ok, t = pcall(K.PerfCounts)
    if not ok then
        NS.Error("perf container counts", t)
        return
    end
    if type(t) ~= "table" then return end
    local function N(v) return (type(v) == "number" and not issecret(v)) and tostring(v) or "?" end
    print(string.format("containers: player %s (groups %s), target %s (groups %s), clones %s (groups %s), overlay slots %s, gates %s, buttons %s",
        N(t.cp), N(t.gp), N(t.ct), N(t.gt), N(t.clones), N(t.cloneGroups), N(t.ovl), N(t.gates), N(t.buttons)))
end

function NS.Perf()
    local print = NS.Print
    if InCombatLockdown() then
        print("perf: try again after combat.")
        return
    end
    if not (NS.Display and NS.Display.built) then
        print("perf: the bars are not built yet, try again in a moment.")
        return
    end
    local M = C_AddOnProfiler and C_AddOnProfiler.MeasureCall
    if not M then
        print("perf: C_AddOnProfiler.MeasureCall is not available in this client.")
        PrintContainerCounts(print)              -- (T-423)
        PrintWindow(print, WindowNow())          -- (T-401) the window's numbers still print, and its timing stops
        return
    end
    -- looked up now, so a later replacement of these functions is measured
    -- container buttons styled / skipped by the first rebuild run
    local winNow = WindowNow()
    local K, runs, styled, skipped = NS.Containers, 0, nil, nil
    local passes = {
        { "Display.Rebuild", function()
            runs = runs + 1
            if runs == 1 and K and K.ResetStats then K.ResetStats() end
            NS.Display.Rebuild()
            if runs == 1 and K and K.stat then styled, skipped = K.stat.styled, K.stat.skipped end
        end },
        { "Display.Layout", function() NS.Display.Layout() end },
        { "Resources.Layout", function() NS.Resources.Layout() end },
    }
    print("perf (first / avg / max ms, avg KB kept per call):")
    for _, p in ipairs(passes) do
        local r = Measure(p[1], p[2])
        if r then
            print(string.format("  %s: %s / %s / %s ms, %+.1f KB, %d runs",
                p[1], Ms(r.first), Ms(r.avg), Ms(r.max), r.kb, r.n))
            local steps = Steps(r.events)
            if steps then
                -- first run, ms per step, on one or two short lines
                local half = math.ceil(#steps / 2)
                print("    steps: " .. table.concat(steps, ", ", 1, math.min(half, #steps)))
                if #steps > half then print("    " .. table.concat(steps, ", ", half + 1, #steps)) end
            end
            if p[1] == "Display.Rebuild" and styled then
                print(string.format("    container buttons, first run: %d styled, %d skipped", styled, skipped))
            end
        else
            print("  " .. p[1] .. ": failed (see /mab debug)")
        end
    end

    local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?"
    local bars = NS.Display.objs and #NS.Display.objs or 0
    print("version " .. tostring(version) .. ", bars loaded " .. bars)
    PrintContainerCounts(print)                  -- (T-423)
    local CD = NS.Cooldowns
    if CD and CD.updates and CD.updatesSince then
        local secs = math.max(1, GetTime() - CD.updatesSince)
        print(string.format("cooldown passes: %d in %.0f s (%.1f/s) since login or /reload", CD.updates, secs, CD.updates / secs))
    end
    local E = Enum and Enum.AddOnProfilerMetric
    if not (E and C_AddOnProfiler.GetAddOnMetric) then
        PrintWindow(print, winNow)
        return
    end
    local function Metric(m)
        local ok, v = pcall(C_AddOnProfiler.GetAddOnMetric, ADDON, m)
        if ok and type(v) == "number" and not issecret(v) then return v end
        return nil
    end
    local avg, peak = Metric(E.SessionAverageTime), Metric(E.PeakTime)
    print(string.format("session: avg %s ms, peak %s ms", avg and Ms(avg) or "?", peak and Ms(peak) or "?"))
    local c = {}
    for _, k in ipairs({ "CountTimeOver1Ms", "CountTimeOver5Ms", "CountTimeOver10Ms",
        "CountTimeOver50Ms", "CountTimeOver100Ms" }) do
        c[#c + 1] = tostring(Metric(E[k]) or "?")
    end
    print("frames over 1 / 5 / 10 / 50 / 100 ms: " .. table.concat(c, " / "))
    PrintWindow(print, winNow)
end

-- appended to /mab debug: the Doom Winds block while its bar is on (rule, state,
-- stacks, procs and the last signals: how many stacks and seconds since the one
-- before, how long after the spend, counted or ignored and why)
local baseDebug = NS.Debug
function NS.Debug()
    baseDebug()
    local DW = NS.DoomWinds
    if DW and DW.DebugLines then
        local ok, err = pcall(DW.DebugLines, NS.Print)
        if not ok then NS.Error("Doom Winds debug", err) end
    end
    -- the Soul Fragments line while its bar is on: both counters (plain or secret,
    -- value), both maxima, whether the Void Metamorphosis aura was plain, which is shown
    local RS = NS.Resources
    if RS and RS.SoulsDebug then
        local ok, err = pcall(RS.SoulsDebug, NS.Print)
        if not ok then NS.Error("Soul Fragments debug", err) end
    end
    -- the Arcane Salvo slot, its cached maximum and whether the game answers it now (T-252)
    if RS and RS.SalvoDebug then
        local ok, err = pcall(RS.SalvoDebug, NS.Print)
        if not ok then NS.Error("Arcane Salvo debug", err) end
    end
    -- the per-point colours of the class resource (T-210)
    if RS and RS.PointsDebug then
        local ok, err = pcall(RS.PointsDebug, NS.Print)
        if not ok then NS.Error("class points debug", err) end
    end
    -- (T-447) plain-or-secret answers of the running cooldown bars (cooldown table, duration object, charges)
    local CD = NS.Cooldowns
    if CD and CD.DebugLines then
        local ok, err = pcall(CD.DebugLines, NS.Print)
        if not ok then NS.Error("cooldown answers debug", err) end
    end
    -- the Dominion of Argus block while its bar is on: talent ranks, lengths used,
    -- the last events with the time since the Tyrant (replaces the in-game check)
    local DM = NS.Dominion
    if DM and DM.DebugLines then
        local ok, err = pcall(DM.DebugLines, NS.Print)
        if not ok then NS.Error("Dominion debug", err) end
    end
end
