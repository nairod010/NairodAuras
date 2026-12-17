-- Probe (development tool): /ncdm probe
-- Owner: Tracker (Debug/). Load: part Diag, first file of the part, after UI\LayoutsBuild.lua.
-- Must not: load in combat (NS.EnsureDiag, out of combat only), use pairs / next / rawget / rawset on NS, compare a secret value.
-- 1. Saves Blizzard's own API documentation for the aura-related systems (from the client's Blizzard_APIDocumentationGenerated).
-- 2. For 15 seconds, records what each UNIT_AURA on the target carries and which instance-ID based calls answer, then saves it
--    all to NairodCDMDB.probe (db.probe, through NS.Set only). /reload afterwards writes it to disk.
-- (T-505) This file is the diagnostics part (the .toc's #@module Diag: NairodCDM_Diag, LoadOnDemand): the core
-- loads it on demand (Core.lua NS.EnsureDiag: /ncdm perf, debug, probe, docs; out of combat only). Like
-- UI/OptionsBridge.lua, its own `...` table is new and empty in a build: every NS read and write here goes to the
-- core's table through a proxy, and the rule is the same (no pairs / next / rawget / rawset on NS; NSC below is the
-- core table itself, for the wrappers that need it). One folder (dev load): this file runs inside the core.
local ADDON, NS = ...
local CORE = "NairodCDM"
local NSC = NS                          -- the core's own NS table (NS itself in a one-folder load)
if ADDON ~= CORE then
    local A = C_AddOns
    local ok, core = pcall(A and A.GetAddOnLocalTable, CORE)
    if not ok or type(core) ~= "table" then
        error("NairodCDM diagnostics: can't reach the core addon table (## AllowAddOnTableAccess missing?)")
    end
    if core ~= NS then
        setmetatable(NS, { __index = core, __newindex = core })
        NSC = core
    end
    ADDON = CORE                        -- the profiler and memory reads below are the core's
end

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

-- (T-490 S0.3) NS.ProbeTool.ColdLines(print): what the template's containers cost to make and to configure since login
-- or /reload (Sources/Container/Base.lua's K.cold, plain numbers added when a container is built; nothing is measured here).
-- ms and KB are debugprofilestop and collectgarbage("count") deltas, so the KB is the Lua heap of ALL addons (a rough
-- figure, a GC step inside a call shows as less). "cold" = a container made, or a new group / slot added; "warm" = an
-- existing group pointed at a bar again. Called from /ncdm debug; /ncdm perf load can call the same function.
function P.ColdLines(print)
    local K = NS.Containers
    local cold = K and K.cold
    if type(cold) ~= "table" then return end
    print("container build cost since login (T-490; ms and KB of the Lua heap, all addons; cold = create / add group or slot, warm = set again):")
    for _, kind in ipairs({ "player", "target", "clone", "overlay", "gate" }) do
        local r = cold[kind]
        if r then
            local function Part(label, x)
                if x.n == 0 then return label .. " -" end
                return string.format("%s %d: %.2f ms (%.1f KB, worst %.2f ms)", label, x.n, x.ms, x.kb, x.max)
            end
            print(string.format("  %s: %s | %s | %s", kind, Part("create", r.create), Part("add", r.add), Part("set (warm)", r.set)))
        end
    end
    -- (T-503) which buttons of a group got the full Build (the ones a group can hand out), which stayed bare, and
    -- the bare ones that had to be built late (a safety net, expected 0); the Castbars layouts that ran / were skipped
    if type(K.btn) == "table" then
        local CBr = NS.Castbars
        print(string.format("  group buttons: %d fully built, %d bare, %d bare built late (expected 0); first-OnUpdate slices skipped %d; Castbars layouts %d, redundant first layout skipped %d",
            K.btn.full or 0, K.btn.bare or 0, K.btn.late or 0, K.stage and K.stage.freshSkips or 0,
            CBr and CBr.layouts or 0, CBr and CBr.layoutSkips or 0))
    end
    -- (T-493 L3) the group adds of rebuilds, queued and run in slices of about 12 ms (Sources/Container/Stage.lua K.stage)
    local S = K.stage
    if type(S) == "table" then
        print(string.format("  staged group adds: %d queued, %d run in %d slices (worst slice %.1f ms, avg %.1f ms), %d added at once (combat or an earlier-order flush; worst %.1f ms), %d cancelled by a newer rebuild, %d failed, %d placements waited for a group, %d slices ended early by the cost estimate",
            S.queued or 0, (S.run or 0) - (S.sync or 0), S.slices or 0, S.worst or 0,
            (S.slices or 0) > 0 and (S.sliceMs or 0) / S.slices or 0, S.sync or 0, S.syncWorst or 0, S.cancelled or 0, S.failed or 0, S.late or 0, S.deferredAdds or 0))
        -- (T-499) what each slice does after its adds: one full K.StyleAll and the placement (heap KB of all addons)
        if (S.slices or 0) > 0 and S.styleMs then
            print(string.format("  after the slices' adds: StyleAll %.1f ms %+.0f KB in total (avg %.2f ms %+.1f KB, worst %.2f ms), placement %.1f ms %+.0f KB in total",
                S.styleMs, S.styleKB or 0, S.styleMs / S.slices, (S.styleKB or 0) / S.slices, S.styleWorst or 0, S.placeMs or 0, S.placeKB or 0))
        end
        -- (T-501) frames with a long elapsed (a reload's catch-up frame) that ran no slice
        if (S.skipped or 0) > 0 then print(string.format("  catch-up frames that ran no slice: %d", S.skipped)) end
        -- (T-506) overlay slot adds queued with the group adds, and the login layouts that waited one frame
        -- (NS.LoadLater: cast bar and resources); the cast bars' own layout counters
        local CBr = NS.Castbars
        print(string.format("  login staging: overlay slots %d queued, %d added by a job; deferred layouts %d queued, %d ran next frame, %d run at once by combat start; Castbars layouts %d (%d skipped as redundant, waiting: %s)",
            S.slotQueued or 0, S.slotRun or 0, S.laterQueued or 0, S.laterRun or 0, S.laterFlushed or 0,
            CBr and CBr.layouts or 0, CBr and CBr.layoutSkips or 0, tostring(CBr and CBr.layoutLater or false)))
    end
    -- (T-509 A1) cooldown passes made by event flushes: the marked bars only, every bar looked at, forced / all, none
    local PS = NS.Cooldowns and NS.Cooldowns.passStat
    if type(PS) == "table" then
        local n = PS.narrow or 0
        print(string.format("  cooldown passes by event: %d narrowed to the named spell's bars (%.1f bars each), %d looked at every bar (uncertain / charges / override), %d for all bars, %d events no bar follows (no pass)",
            n, n > 0 and (PS.narrowBars or 0) / n or 0, PS.scan or 0, PS.all or 0, PS.none or 0))
    end
    -- (T-511) where K.Apply's time goes (the "Containers.Apply" of the rebuild): containers made, row plans and
    -- helpers, containers configured, measuring containers configured, the final style (its flow settings are not
    -- set twice any more: "flow repeats skipped"); the first Apply of the session is the login build's
    -- (T-515) the containers made in ADDON_LOADED (hidden, empty): their cost is outside the build's tick. What the
    -- guess missed shows as "containers made" in the lines below (made by the build itself).
    local PC = K.pre
    if type(PC) == "table" and ((PC.box or 0) + (PC.clone or 0) + (PC.ovl or 0)) > 0 then
        print(string.format("  containers pre-created at ADDON_LOADED for spec %s: %d unit containers, %d measuring containers, %d overlay containers in %.2f ms (%+.0f KB heap, all addons)",
            tostring(PC.spec), PC.box or 0, PC.clone or 0, PC.ovl or 0, PC.ms or 0, PC.kb or 0))
    elseif type(PC) == "table" and (PC.skip or PC.spec) then
        print(string.format("  containers pre-created at ADDON_LOADED: none (spec %s: %s)", tostring(PC.spec),
            tostring(PC.skip or "nothing the saved setup of that spec needs")))
    end
    local AT = K.applyT
    if type(AT) == "table" and (AT.n or 0) > 0 then
        local F = AT.first
        if type(F) == "table" then
            print(string.format("  container setup, the first Apply: %.2f ms = containers made %.2f, row plans %.2f, configure %.2f, measuring containers %.2f, final style %.2f",
                F.total or 0, F.boxes or 0, F.plan or 0, F.cfg or 0, F.clones or 0, F.style or 0))
        end
        print(string.format("  container setup, all %d Applies: containers made %.2f ms, row plans %.2f, configure %.2f, measuring containers %.2f, final style %.2f in total (worst Apply %.2f ms); %d flow repeats skipped",
            AT.n, AT.boxes or 0, AT.plan or 0, AT.cfg or 0, AT.clones or 0, AT.style or 0, AT.worst or 0, AT.flowSkipped or 0))
    end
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

-- /ncdm docs: the documentation alone, no combat needed
function P.SaveDocs()
    -- (T-505) a part file: saved data is written through Core/Settings.lua (nothing to redraw)
    local docs = P.Docs()
    if type(NS.db.probe) == "table" then NS.Set(NS.db.probe, "docs", docs, "none")
    else NS.Set(NS.db, "probe", { docs = docs }, "none") end
    NS.Print(("docs saved (%d systems). /reload to write them to disk."):format(#docs))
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
        NS.Set(NS.db, "probe", { log = log, docs = P.Docs() }, "none")   -- (T-505) through Core/Settings.lua
        NS.Print("probe done and saved. /reload to write it to disk.")
    end)
end

NS.Probe = P.Start

-- /ncdm perf: times our own rebuild and layout passes with the game's profiler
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

-- /ncdm perf start (T-388): a measuring window. It keeps the time, the addon memory and the
-- profiler's over-1 / over-5 ms frame counts; /ncdm perf then prints the difference, plus how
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

-- (T-444) the options part's memory, when it is loaded (call after AddonKB: it reads the numbers AddonKB's
-- UpdateAddOnMemoryUsage refreshed); nil when not loaded or not available
local OPTIONS_ADDON = "NairodCDM_Options"
local function OptionsKB()
    if not (GetAddOnMemoryUsage and C_AddOns and C_AddOns.IsAddOnLoaded) then return nil end
    local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, OPTIONS_ADDON)
    if not ok or issecret(loaded) or not loaded then return nil end
    local v = GetAddOnMemoryUsage(OPTIONS_ADDON)
    if type(v) == "number" and not issecret(v) then return v end
    return nil
end
local function KB(v) return v and string.format("%.0f KB", v) or "?" end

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
-- so nothing is timed once /ncdm perf has printed (and nothing at all before the first start).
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
    -- entry at call time (Auras.lua, Container/*.lua, Mirror.lua), so swapping the entry times it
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
    { "settext", "NS.SetTimeText (time text write)", function() return NSC end, "SetTimeText" },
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
    -- (T-516) fight paths the allocation measure did not see: the totem cooldown check (one game table per
    -- spell per flush), a cast start (name, marks) and the Soul Fragments redraw (three aura reads); each is
    -- called through its table at call time
    { "totflush", "Totems.Flush", function() return NS.Totems end, "Flush" },
    { "cbstart", "Castbars.Start", function() return NS.Castbars end, "Start" },
    { "rsoulsupd", "Resources.UpdateSouls", function() return NS.Resources end, "UpdateSouls" },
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
    -- (T-471) Cooldowns' and Items' one-frame flushes are one shared frame (Core.lua NS.CdFlush)
    { "Cooldowns + Items flush", function() return NS.cdFlushFrame end, true },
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
    -- (T-423) /ncdm perf start dispatch: alternating phases A (normal) / B (+ DUMMIES empty OnUpdates)
    dispatch = false, phase = nil, phaseEnd = 0, phaseStart = 0,
    ph = { A = { sum = 0, n = 0, phases = 0 }, B = { sum = 0, n = 0, phases = 0 } },
    -- (T-423) event counts: ev[event][unit] = { c = in combat, o = out of combat }; combat seconds
    evc = {}, inCombat = false, combatSince = nil, combatSecs = 0,
    -- (T-444) the game profiler's LastTime read once a frame (one frame at a time; AddonPulse's peak is the max of
    -- RecentAverageTime instead, T-450 P1):
    -- per side (c = in combat, o = out of combat) the frames, sum, max (and when), and cumulative counts of frames
    -- over each HIST threshold. All tables made here once and reused: the probe makes no garbage per frame.
    lastE = nil, winT = 0, selfMs = 0, peak0 = nil,
    pc = { n = 0, sum = 0, max = 0, maxAt = 0, h = { 0, 0, 0, 0, 0 } },
    po = { n = 0, sum = 0, max = 0, maxAt = 0, h = { 0, 0, 0, 0, 0 } },
    -- (T-444) the worst timed frames: per frame, the areas that ran (own time in this frame, a.fOwn, marked by fid)
    -- and the counted events (names and counts in fixed slots); wf = the WORST slots, largest total first
    fid = 1, touched = {}, nTouched = 0, evName = {}, evCnt = {}, nEv = 0, evMore = 0, wf = {},
    -- (T-444) /ncdm perf start alloc: KB allocated per area (collectgarbage("count") around each timed call)
    alloc = false, a0 = {}, akids = {},
    -- (T-450 P1) RecentAverageTime 4x a second (the figure AddonPulse's "CPU peak" is the max of), with a ring of
    -- QN quarter-second buckets: each area's own time (a.q[i]) and the counted events (qName[i] / qCnt[i] / qN[i] /
    -- qMore[i], EV_SLOTS each). recList: the area records of the window (an array, made at start). At a new max
    -- the second before it is summed into the fixed pk* tables. All made once (or at start) and reused.
    recNext = 0, qi = 1, recList = {}, recN = 0, recMax = nil, recMaxAt = 0, recMaxCombat = false, recSamples = 0,
    qName = {}, qCnt = {}, qN = {}, qMore = {},
    pkN = 0, pkLabel = {}, pkOwn = {}, pkEN = 0, pkEName = {}, pkECnt = {}, pkEMore = 0,
    -- (T-450 P2) Bar.FeedCooldown's duration object: plain and the same reference as the bar's last plain one
    -- (rawequal on references, never a value), plain and new, secret, none; c = in combat, o = out of combat
    p2 = { same = { c = 0, o = 0 }, new = { c = 0, o = 0 }, secret = { c = 0, o = 0 }, none = { c = 0, o = 0 } },
    -- (T-450 P3) plain feeds through Cooldowns.UpdateBar of the spell the bar was last fed plainly: end moved < 0.05 s
    -- (and of those, not at all), out of all such same-spell plain feeds; p3bar / p3s / p3l: the feed of the call
    p3 = { near = { c = 0, o = 0 }, zero = { c = 0, o = 0 }, all = { c = 0, o = 0 } }, p3bar = nil, p3s = nil, p3l = nil,
    -- (T-457) detail: /ncdm perf start detail (the per-frame LastTime read, its histogram and the worst frames; off in
    -- the default window). The probe's own time split by part (all also in selfMs): the once-a-second samples, the
    -- 4x-a-second RecentAverageTime, the per-frame detail, the P2/P3 feed counters
    detail = false, selfSample = 0, selfRec = 0, selfDetail = 0, selfCnt = 0,
}
local HIST = { 0.05, 0.1, 0.25, 0.5, 1 }        -- (T-444) the histogram's thresholds, ms
local QN, REC_EVERY, PK_AREAS, PK_EVENTS = 4, 0.25, 5, 12   -- (T-450 P1) buckets x REC_EVERY = the second before a sample
local P3_NEAR = 0.05                            -- (T-450 P3) seconds
-- (T-450) bar -> its last plain duration object (P2) / last plain-fed spell and end (P3). Weak keys and values:
-- a released object or bar takes its entry along (a collected object can't be rawequal to a new one)
local p2Last = setmetatable({}, { __mode = "kv" })
local p3Id = setmetatable({}, { __mode = "k" })
local p3End = setmetatable({}, { __mode = "k" })
local WORST, TOP_AREAS, EV_SLOTS = 3, 3, 8      -- (T-444) worst frames kept, areas and event names per frame
for i = 1, WORST do
    T.wf[i] = { total = 0, at = 0, combat = false, nA = 0, aLabel = {}, aOwn = {}, nE = 0, eName = {}, eCnt = {}, eMore = 0 }
end
for i = 1, QN do                                -- (T-450 P1) the event slots of each bucket
    T.qName[i], T.qCnt[i], T.qN[i], T.qMore[i] = {}, {}, 0, 0
end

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
    -- (T-450 P1) this quarter second's own time per area (the ring the AddonPulse-style peak looks back over)
    local q, qi = a.q, T.qi
    q[qi] = q[qi] + own
    -- (T-444) this frame's own time per area, for the worst-frame list (the record is listed once per frame);
    -- (T-457) only in /ncdm perf start detail
    if T.detail then
        local fid = T.fid
        if a.fMark ~= fid then
            a.fMark, a.fOwn = fid, 0
            local n = T.nTouched + 1
            T.nTouched = n
            T.touched[n] = a
        end
        a.fOwn = a.fOwn + own
    end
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

-- (T-444) /ncdm perf start alloc: the same wrapper plus the Lua heap before / after (collectgarbage("count"), a
-- plain number). A negative change means a GC step ran inside the call: that call is left out. Own = without
-- the timed areas inside. The two extra C calls slow every timed call, so it is off by default.
local gcount = collectgarbage
local function LeaveAlloc(a, ...)
    local depth = T.depth
    local kb = gcount("count") - T.a0[depth]
    if kb >= 0 then
        local own = kb - T.akids[depth]
        if own > 0 then a.kb = a.kb + own end
        if depth > 1 then T.akids[depth - 1] = T.akids[depth - 1] + kb end
    end
    return Leave(a, ...)
end

local function TimedAlloc(a, orig)
    return function(...)
        if not T.on then return orig(...) end
        local depth = T.depth + 1
        T.depth = depth
        T.kids[depth], T.akids[depth] = 0, 0
        T.a0[depth] = gcount("count")
        T.t0[depth] = dps()
        return LeaveAlloc(a, orig(...))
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
-- (T-444) the counted events of the current frame, for the worst-frame list: names only, in fixed slots
local function FrameEvent(name)
    local n = T.nEv
    for i = 1, n do
        if T.evName[i] == name then
            T.evCnt[i] = T.evCnt[i] + 1
            return
        end
    end
    if n < EV_SLOTS then
        n = n + 1
        T.nEv = n
        T.evName[n], T.evCnt[n] = name, 1
    else
        T.evMore = T.evMore + 1
    end
end

-- (T-450 P1) the same, into the current quarter-second bucket
local function BucketEvent(name)
    local qi = T.qi
    local names, cnt, n = T.qName[qi], T.qCnt[qi], T.qN[qi]
    for i = 1, n do
        if names[i] == name then
            cnt[i] = cnt[i] + 1
            return
        end
    end
    if n < EV_SLOTS then
        n = n + 1
        T.qN[qi] = n
        names[n], cnt[n] = name, 1
    else
        T.qMore[qi] = T.qMore[qi] + 1
    end
end

local function OnCountEvent(_, event, unit)
    if T.detail then FrameEvent(event) end       -- (T-457) the worst-frame list: detail only
    BucketEvent(event)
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

-- (T-444) keep this frame in the worst-frame slots if it beats the smallest one: its time, combat, the
-- TOP_AREAS areas with the most own time in it and its counted events (copied into the slot's own tables)
local function KeepWorst(f, now)
    local wf = T.wf
    local s = wf[WORST]
    s.total, s.at, s.combat = f, now - T.winT, T.inCombat
    s.nA = 0
    local aOwn, aLabel = s.aOwn, s.aLabel
    for i = 1, T.nTouched do
        local a = T.touched[i]
        local own = a.fOwn
        local k = s.nA
        if k < TOP_AREAS then
            k = k + 1
            s.nA = k
        elseif own <= aOwn[TOP_AREAS] then
            k = nil
        end
        if k then
            while k > 1 and aOwn[k - 1] < own do
                aOwn[k], aLabel[k] = aOwn[k - 1], aLabel[k - 1]
                k = k - 1
            end
            aOwn[k], aLabel[k] = own, a.label
        end
    end
    s.nE, s.eMore = T.nEv, T.evMore
    for i = 1, T.nEv do s.eName[i], s.eCnt[i] = T.evName[i], T.evCnt[i] end
    local i = WORST
    while i > 1 and wf[i - 1].total < f do
        wf[i], wf[i - 1] = wf[i - 1], wf[i]
        i = i - 1
    end
end

-- (T-444) the game profiler's last-frame time for the addon, once a frame (plain numbers only)
local GetMetric = C_AddOnProfiler and C_AddOnProfiler.GetAddOnMetric
local function PeakSample(now)
    local ok, v = pcall(GetMetric, ADDON, T.lastE)
    if not (ok and type(v) == "number") or issecret(v) then return end
    local side = T.inCombat and T.pc or T.po
    side.n, side.sum = side.n + 1, side.sum + v
    if v > side.max then side.max, side.maxAt = v, now - T.winT end
    local h = side.h
    for i = 1, #HIST do
        if v > HIST[i] then h[i] = h[i] + 1 else break end
    end
end

-- (T-450 P1) at a new max of RecentAverageTime: the second before it (all QN buckets, the current one included)
-- summed into the fixed pk* tables: the PK_AREAS areas with the most own time, and up to PK_EVENTS event names
local function SnapPeak()
    local pkOwn, pkLabel = T.pkOwn, T.pkLabel
    T.pkN = 0
    for r = 1, T.recN do
        local a = T.recList[r]
        local q = a.q
        local own = 0
        for i = 1, QN do own = own + q[i] end
        if own > 0 then
            local k = T.pkN
            if k < PK_AREAS then
                k = k + 1
                T.pkN = k
            elseif own <= pkOwn[PK_AREAS] then
                k = nil
            end
            if k then
                while k > 1 and pkOwn[k - 1] < own do
                    pkOwn[k], pkLabel[k] = pkOwn[k - 1], pkLabel[k - 1]
                    k = k - 1
                end
                pkOwn[k], pkLabel[k] = own, a.label
            end
        end
    end
    local eName, eCnt = T.pkEName, T.pkECnt
    T.pkEN, T.pkEMore = 0, 0
    for i = 1, QN do
        local names, cnt = T.qName[i], T.qCnt[i]
        T.pkEMore = T.pkEMore + T.qMore[i]
        for j = 1, T.qN[i] do
            local name, found = names[j], false
            for k = 1, T.pkEN do
                if eName[k] == name then
                    eCnt[k] = eCnt[k] + cnt[j]
                    found = true
                    break
                end
            end
            if not found then
                if T.pkEN < PK_EVENTS then
                    local n = T.pkEN + 1
                    T.pkEN = n
                    eName[n], eCnt[n] = name, cnt[j]
                else
                    T.pkEMore = T.pkEMore + cnt[j]
                end
            end
        end
    end
end

-- (T-450 P1) RecentAverageTime every REC_EVERY seconds (plain numbers only): its max and when, the second before
-- it; then the ring moves on one bucket (the oldest is emptied for the next quarter second)
local function RecSample(now)
    local ok, v = pcall(GetMetric, ADDON, T.recE)
    if ok and type(v) == "number" and not issecret(v) then
        T.recSamples = T.recSamples + 1
        if not T.recMax or v > T.recMax then
            T.recMax, T.recMaxAt, T.recMaxCombat = v, now - T.winT, T.inCombat
            SnapPeak()
        end
    end
    local qi = T.qi % QN + 1
    T.qi = qi
    for r = 1, T.recN do T.recList[r].q[qi] = 0 end
    T.qN[qi], T.qMore[qi] = 0, 0
end

-- (T-450) the count's own time is the probe's: it goes to T.selfMs and is taken out of every timed area still
-- open around it (their start moves on by the same amount), so no area's time includes it
local function ProbeOwn(s0)
    local dt = dps() - s0
    T.selfMs, T.selfCnt = T.selfMs + dt, T.selfCnt + dt  -- (T-457) the counters' share apart too
    for i = 1, T.depth do T.t0[i] = T.t0[i] + dt end
end

-- (T-450 P2) around Bar.FeedCooldown while a window is open (outside its timed wrapper): the object is compared
-- by reference only after issecret said it is plain
local function FeedCooldownCount(bar, dur, start, length)
    local s0 = dps()
    local side = T.inCombat and "c" or "o"
    local p2 = T.p2
    if issecret(dur) then
        p2.secret[side] = p2.secret[side] + 1
        p2Last[bar] = nil
    elseif dur == nil then
        p2.none[side] = p2.none[side] + 1
        p2Last[bar] = nil
    else
        if rawequal(dur, p2Last[bar]) then p2.same[side] = p2.same[side] + 1 else p2.new[side] = p2.new[side] + 1 end
        p2Last[bar] = dur
    end
    -- (P3) the feed's plain start and length, for the UpdateBar call around it (checked before any arithmetic)
    if not issecret(start) and not issecret(length) and type(start) == "number" and type(length) == "number" and length > 0 then
        T.p3bar, T.p3s, T.p3l = bar, start, length
    else
        T.p3bar, T.p3s, T.p3l = nil, nil, nil
    end
    ProbeOwn(s0)
end

-- (T-450 P3) after Cooldowns.UpdateBar: did it feed this bar plainly, and the same spell as its last plain feed?
-- bar.cdSpell is the spell UpdateBar found on cooldown (a number from the bar's list); checked plain anyway
local function UpdateBarAfter(bar, ...)
    local s0 = dps()
    if T.p3bar == bar and T.p3s then
        local id = bar.cdSpell
        if not issecret(id) and type(id) == "number" then
            local e = T.p3s + T.p3l
            local side = T.inCombat and "c" or "o"
            local p3 = T.p3
            local pe = p3End[bar]
            if p3Id[bar] == id and pe then
                p3.all[side] = p3.all[side] + 1
                local dd = e - pe
                if dd < 0 then dd = -dd end
                if dd < P3_NEAR then
                    p3.near[side] = p3.near[side] + 1
                    if dd == 0 then p3.zero[side] = p3.zero[side] + 1 end
                end
            end
            p3Id[bar], p3End[bar] = id, e
        end
    end
    T.p3bar, T.p3s, T.p3l = nil, nil, nil
    ProbeOwn(s0)
    return ...
end

-- the two wrappers (made at start; they pass arguments and results through untouched)
local function WrapFeedCooldown(orig)
    return function(bar, dur, start, length, ...)
        if T.on then FeedCooldownCount(bar, dur, start, length) end
        return orig(bar, dur, start, length, ...)
    end
end
local function WrapUpdateBar(orig)
    return function(bar, ...)
        if not T.on then return orig(bar, ...) end
        T.p3bar = nil
        return UpdateBarAfter(bar, orig(bar, ...))
    end
end

local function ProbeTick()
    local s0 = dps()
    local now = GetTime()
    -- (T-423) the dispatch measure's phases (GetTime only)
    if T.dispatch and now >= T.phaseEnd then
        T.phase = (T.phase == "A") and "B" or "A"
        T.phaseStart, T.phaseEnd = now, now + PHASE
        T.ph[T.phase].phases = T.ph[T.phase].phases + 1
        SetDummies(T.phase == "B")
    end
    -- (T-457) the parts that do not run every frame are timed apart (two more reads, only when they run)
    if now >= T.nextSample then
        T.nextSample = now + SAMPLE_EVERY
        local s1 = dps()
        Sample()
        T.selfSample = T.selfSample + (dps() - s1)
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
    -- (T-444) the worst frames, then a fresh per-frame list (areas by fid, events by count), and the per-frame
    -- LastTime read: (T-457) only in /ncdm perf start detail
    if T.detail then
        local s1 = dps()
        if f > 0 and f > T.wf[WORST].total then KeepWorst(f, now) end
        T.fid, T.nTouched, T.nEv, T.evMore = T.fid + 1, 0, 0, 0
        if T.lastE then PeakSample(now) end
        T.selfDetail = T.selfDetail + (dps() - s1)
    end
    -- (T-450 P1) RecentAverageTime 4x a second (GetTime only), with the ring of the second before it
    if T.recE and now >= T.recNext then
        T.recNext = now + REC_EVERY
        local s1 = dps()
        RecSample(now)
        T.selfRec = T.selfRec + (dps() - s1)
    end
    T.selfMs = T.selfMs + (dps() - s0)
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
    -- (T-450) newest first: a counting wrapper put around a timed one comes off before it
    for i = #T.swapped, 1, -1 do
        local s = T.swapped[i]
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
    -- (T-444) the per-frame profiler read (LastTime), the worst frames, the probe's own time, alloc mode
    local E = Enum and Enum.AddOnProfilerMetric
    -- (T-457) the per-frame part (LastTime each frame, the worst frames) only in mode "detail"
    T.detail = mode == "detail"
    T.lastE = (T.detail and T.profOn and GetMetric and E and type(E.LastTime) == "number") and E.LastTime or nil
    T.winT, T.selfMs, T.peak0 = GetTime(), 0, PMetric("PeakTime")
    T.selfSample, T.selfRec, T.selfDetail, T.selfCnt = 0, 0, 0, 0
    for _, side in ipairs({ T.pc, T.po }) do
        side.n, side.sum, side.max, side.maxAt = 0, 0, 0, 0
        for i = 1, #HIST do side.h[i] = 0 end
    end
    for i = 1, WORST do
        local s = T.wf[i]
        s.total, s.at, s.combat, s.nA, s.nE, s.eMore = 0, 0, false, 0, 0, 0
    end
    T.nTouched, T.nEv, T.evMore = 0, 0, 0
    T.alloc = mode == "alloc"
    -- (T-450 P1-P3) the 4x-a-second RecentAverageTime, its ring and peak, and the feed counts
    T.recE = (T.profOn and GetMetric and E and type(E.RecentAverageTime) == "number") and E.RecentAverageTime or nil
    T.recNext, T.qi, T.recN, T.recMax, T.recMaxAt, T.recMaxCombat, T.recSamples = 0, 1, 0, nil, 0, false, 0
    T.pkN, T.pkEN, T.pkEMore = 0, 0, 0
    for i = 1, QN do T.qN[i], T.qMore[i] = 0, 0 end
    for _, k in ipairs({ "same", "new", "secret", "none" }) do T.p2[k].c, T.p2[k].o = 0, 0 end
    for _, k in ipairs({ "near", "zero", "all" }) do T.p3[k].c, T.p3[k].o = 0, 0 end
    T.p3bar, T.p3s, T.p3l = nil, nil, nil
    wipe(p2Last); wipe(p3Id); wipe(p3End)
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
    T.cdp = { reindex = 0, reads = 0, nreads = 0, feeds = 0, bars = 0, nbars = 0, passes = 0, total = 0, fplain = 0, fsecret = 0, fskip = 0, swap = 0, body = 0, nov = 0,
        -- (T-465 P-B) secret feeds by the pass they ran in; why an event was uncertain (unnamed / secret category / plain
        -- category, with the plain category values counted in ucat, ucatN of them)
        sf = { forced = 0, ids = 0, uncertain = 0, charges = 0, override = 0, follow = 0, sweep = 0, safety = 0 },
        unamed = 0, usecret = 0, uplain = 0, ucat = {}, ucatN = 0,
        -- (T-490) named events with a plain category 0 (ids pass, follow-up kept); ready feeds; follow-up passes that
        -- changed a bar (Y) or nothing (N) by what scheduled them
        ucat0 = 0, fready = 0,
        fu = { unnamedY = 0, unnamedN = 0, secretY = 0, secretN = 0, plainY = 0, plainN = 0, cat0Y = 0, cat0N = 0,
            unknownY = 0, unknownN = 0 },
        -- (T-468) the worst single Cooldowns.UpdateAll of the window (every field set by Cooldowns.lua when a pass beats ms)
        worst = { ms = 0, why = "", mode = "", ev = "", evN = 0, combat = false, bars = 0, nbars = 0, reads = 0, nreads = 0,
            feeds = 0, swap = 0, nov = 0, fplain = 0, fsecret = 0, reindex = 0, kb = 0, longMs = 0, longId = 0,
            longRes = "", longOv = false, longCh = false, caller = "" } }
    -- (T-465 P-A) the Items pass causes and the GCD read causes at the start (the window prints the difference)
    T.itcause0, T.gcdwhy0 = {}, {}
    if NS.Items and type(NS.Items.causes) == "table" then
        for k, v in pairs(NS.Items.causes) do T.itcause0[k] = v end
    end
    if NS.Castbars and type(NS.Castbars.gcdWhy) == "table" then
        for k, v in pairs(NS.Castbars.gcdWhy) do T.gcdwhy0[k] = v end
    end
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
            local a = { label = area[2], ms = 0, own = 0, n = 0, max = 0, over = 0, kb = 0, fMark = 0, fOwn = 0,
                q = { 0, 0, 0, 0 } }     -- (T-450 P1: one slot per bucket, QN = 4)
            T.rec[area[1]] = a
            T.recN = T.recN + 1
            T.recList[T.recN] = a
            local w = (T.alloc and TimedAlloc or Timed)(a, orig)
            tbl[name] = w
            T.swapped[#T.swapped + 1] = { tbl = tbl, name = name, orig = orig, wrapper = w }
        end
    end
    for i = T.recN + 1, #T.recList do T.recList[i] = nil end
    -- (T-450 P2 / P3) the counting wrappers, put around whatever is there now (the timed wrapper of
    -- Bar:FeedCooldown; Cooldowns.UpdateBar is called through the table by UpdateAll and Bars.lua).
    -- (T-457) only in mode "detail": they run inside the cooldown pass, whose own split (Cooldowns.lua's prof)
    -- cannot take their time out, so in the default window they would show as the pass's "rest"
    local Bar = NS.Display and NS.Display.Bar
    local counting = T.detail and { { Bar, "FeedCooldown", WrapFeedCooldown }, { CDm, "UpdateBar", WrapUpdateBar } } or {}
    for _, c in ipairs(counting) do
        local tbl, name = c[1], c[2]
        local orig = type(tbl) == "table" and tbl[name]
        if type(orig) == "function" then
            local w = c[3](orig)
            tbl[name] = w
            T.swapped[#T.swapped + 1] = { tbl = tbl, name = name, orig = orig, wrapper = w }
        end
    end
    T.p2on = T.detail and type(Bar) == "table" and type(Bar.FeedCooldown) == "function"
    T.p3on = T.detail and type(CDm) == "table" and type(CDm.UpdateBar) == "function"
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
            NS.Print(string.format("perf window started with the dispatch measure: %d s phases, every other one adds %d empty OnUpdate scripts. Stand still or fight evenly for 2 minutes or more, then /ncdm perf.", PHASE, DUMMIES))
        else
            NS.Print("perf window started, but the dispatch measure needs the game's addon profiler (C_AddOnProfiler.IsEnabled is false).")
        end
    elseif mode == "alloc" then
        -- (T-444)
        NS.Print("perf window started with the allocation measure (KB per area). It slows every timed call: read the CPU figures from a normal window. Fight, then /ncdm perf.")
    elseif mode == "detail" then
        -- (T-457)
        NS.Print("perf window started with the per-frame detail (the game profiler's figure each frame, its histogram, the worst frames, the cooldown feed counts). The probe costs more in this mode: compare with AddonPulse from a normal window. Fight, then /ncdm perf.")
    else
        NS.Print("perf window started. Fight, then leave combat and use /ncdm perf. (Also: /ncdm perf start detail, /ncdm perf start dispatch, /ncdm perf start alloc, /ncdm perf mem, /ncdm perf nocontainers)")
    end
end

-- (T-523) /ncdm perf mem's breakdown: counts of what stays live, so a build can confirm where its size goes.
-- (T-526) Saved data is measured, not estimated: each part is copied (tables only; strings are shared, so a
-- copy costs exactly the tables) and the heap growth of the copy is its size in this client. The strings of
-- the saved data are summed apart (an upper figure: a string also used by the code is counted here too).
local function CopyTables(t, skip, depth)
    local c = {}
    if depth > 40 then return c end
    for k, v in pairs(t) do
        if k ~= skip then
            if type(v) == "table" then c[k] = CopyTables(v, nil, depth + 1) else c[k] = v end
        end
    end
    return c
end

local function SavedStrings(t, seen, depth)
    if type(t) ~= "table" or seen[t] or depth > 40 then return 0 end
    seen[t] = true
    local b = 0
    for k, v in pairs(t) do
        if type(k) == "string" and not seen[k] then seen[k] = true; b = b + 25 + #k end
        if type(v) == "string" then
            if not seen[v] then seen[v] = true; b = b + 25 + #v end
        elseif type(v) == "table" then b = b + SavedStrings(v, seen, depth + 1) end
    end
    return b
end

-- (T-526) code calibration: this fixed test chunk costs 111.43 KB in plain 32-bit Lua 5.1 (T-526 harness); its
-- cost here gives the ratio that turns the harness's per-file sizes into this client's sizes
local CALIB_32 = 111.43
local function TestSource()
    local p = {}
    for i = 1, 150 do
        p[#p + 1] = string.format("local function f%d(a, b, c)\n  local t = { x = a, y = b, name = \"field_%d\" }\n  if a and a.kind == \"k%d\" then\n    t.z = (b or 0) + %d * (c or 1)\n    a:SetText(\"text %d\")\n  else\n    for i = 1, %d do t[i] = i end\n  end\n  return t, f%d\nend\n",
            i, i, i, i, i, (i % 7) + 1, i > 1 and i - 1 or 1)
    end
    p[#p + 1] = "return f150\n"
    return table.concat(p)
end

local function Count(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
end

-- (T-540) the packed store (T-537, design T-528): the profiles not in use (root.packedProfiles[name] = { s, users, v[,
-- staged] }) and the spec bar lists (p.packedSpecs[key] = { s, n, v[, staged] }) of every live profile, as strings.
-- Raw reads and pairs only: PeekSpec / SpecData / ProfileTable would unpack a slot. KB are the strings' own bytes.
-- Staged slots are write-ahead copies of tables still live, so they are counted as slots and named apart.
local function PackedLine(root, profiles)
    local nP, bP, nS, bS, staged, kept = 0, 0, 0, 0, 0, 0
    local function Slot(slot)
        local s = rawget(slot, "s")
        local isStaged = rawget(slot, "staged") == true
        if isStaged then staged = staged + 1 end
        return type(s) == "string" and #s or 0
    end
    local pp = rawget(root, "packedProfiles")
    if type(pp) == "table" then
        for _, slot in pairs(pp) do
            if type(slot) == "table" then nP = nP + 1; bP = bP + Slot(slot) end
        end
    end
    for _, p in pairs(profiles) do
        local ps = type(p) == "table" and rawget(p, "packedSpecs")
        if type(ps) == "table" then
            for _, slot in pairs(ps) do
                if type(slot) == "table" then nS = nS + 1; bS = bS + Slot(slot) end
            end
        end
    end
    local pk = rawget(root, "packedKept")
    if type(pk) == "table" then for _ in pairs(pk) do kept = kept + 1 end end
    local v = rawget(root, "packVersion")
    return string.format("  packed: %d profile%s %.0f KB, %d spec list%s %.0f KB; staged %d; kept %d; %s",
        nP, nP == 1 and "" or "s", bP / 1024, nS, nS == 1 and "" or "s", bS / 1024, staged, kept,
        v == nil and "pack: not yet (migration session)" or ("pack v" .. tostring(v)))
end

-- (T-642) one line: the sizes of the runtime tables we keep (counts of our own tables only, no game value read). A
-- table that is not there prints "-".
local function TablesLine()
    local function N(t) if type(t) ~= "table" then return "-" end return tostring(Count(t)) end
    local errD, errT, miss = "-", "-", "-"
    if type(NS.errors) == "table" then
        local d = 0
        for k in pairs(NS.errors) do
            if type(k) == "string" then d = d + 1 end
        end
        errD = tostring(d)
        errT = type(NS.errTotal) == "number" and tostring(NS.errTotal) or "-"
    end
    if type(NS.misses) == "table" then
        local sum = 0
        for _, n in pairs(NS.misses) do
            if type(n) == "number" then sum = sum + n end
        end
        miss = tostring(sum)
    end
    local A, K, TT, D = NS.Auras, NS.Containers, NS.Totems, NS.Display
    local boxes = "-"
    if type(K) == "table" and type(K.boxes) == "table" then
        local g, b = 0, 0
        for _, units in pairs(K.boxes) do
            g = g + 1
            b = b + Count(units)
        end
        boxes = g .. "g/" .. b
    end
    local rlog, bars = "-", "-"
    if type(D) == "table" then
        if type(D.rlog) == "table" then rlog = tostring(#D.rlog) end
        if type(D.pool) == "table" and type(D.objs) == "table" then bars = tostring(#D.pool + #D.objs) end
    end
    return string.format("  tables: errors %s distinct/%s total, misses %s, auras %s, parts %s, cfgOf %s, boxes %s, castAt %s, rlog %s, bars %s",
        errD, errT, miss, N(type(A) == "table" and A.state), N(type(K) == "table" and K.parts),
        N(type(K) == "table" and K.cfgOf), boxes, N(type(TT) == "table" and TT.castAt), rlog, bars)
end

local function MemBreakdown(print)
    local D, K = NS.Display, NS.Containers
    print(TablesLine())
    if D then
        local inUse, pooled, keyed, cfgs, keyB, made = #D.objs, #D.pool, 0, 0, 0, 0
        local keys = {}
        for _, list in ipairs({ D.objs, D.pool }) do
            for _, o in ipairs(list) do
                made = made + 1
                if o.preCfg then cfgs = cfgs + 1 end
                if type(o.preKey) == "string" then
                    keyed = keyed + 1
                    if not keys[o.preKey] then keys[o.preKey] = true; keyB = keyB + #o.preKey end
                end
            end
        end
        print(string.format("  bars: %d made, %d in use, %d pooled; %d group frames; %d bars still hold a pre-style key (%d distinct, %.1f KB), %d a preCfg",
            made, inUse, pooled, Count(D.groups), keyed, Count(keys), keyB / 1024, cfgs))
    end
    if K and K.boxes then
        local used, empty, clones, cloneEmpty, ovl, gates = 0, 0, 0, 0, 0, 0
        for _, units in pairs(K.boxes) do
            for _, box in pairs(units) do
                if (box.used or 0) > 0 then used = used + 1 else empty = empty + 1 end
            end
        end
        for _, fr in pairs(K.rowFrames or {}) do
            for _, cl in pairs(fr.clone or {}) do
                if (cl.used or 0) > 0 then clones = clones + 1 else cloneEmpty = cloneEmpty + 1 end
            end
        end
        ovl = Count(K.ovl)
        for _, list in pairs(K.gates or {}) do gates = gates + #list end
        local free = 0      -- (T-648) released unit containers waiting for the next group that wants one
        for _, list in pairs(K.freeBoxes or {}) do free = free + #list end
        print(string.format("  containers: unit %d used + %d empty + %d free, measuring %d used + %d empty, overlay %d, gate %d; buttons styled %d",
            used, empty, free, clones, cloneEmpty, ovl, gates, Count(K.parts)))
    end
    local acct, db = NS.acct, NS.db
    if type(acct) == "table" and type(db) == "table" then
        -- db.specs is keyed by NS.SpecKey() (a string), not the numeric SpecTag
        local key = NS.SpecKey and NS.SpecKey()
        local specs = type(db.specs) == "table" and db.specs or {}
        local profiles = type(acct.profiles) == "table" and acct.profiles or {}
        local src = TestSource()
        local keep = { false, false, false, false, false, false }
        local t0 = dps and dps()
        collectgarbage("collect")
        local c = collectgarbage
        -- (T-526) every part copied in turn; the heap growth of each copy is that part's tables in this client
        local h0 = c("count")
        local here = rawget(specs, key)
        if type(here) == "table" then keep[1] = CopyTables(here, nil, 0) end
        local h1 = c("count")
        local nOther = 0
        local others = {}
        keep[2] = others
        for k, s in pairs(specs) do
            if k ~= key and type(s) == "table" then nOther = nOther + 1; others[nOther] = CopyTables(s, nil, 0) end
        end
        local h2 = c("count")
        keep[3] = CopyTables(db, "specs", 0)
        local h3 = c("count")
        local nProf = 0
        local profs = {}
        keep[4] = profs
        for _, p in pairs(profiles) do
            if p ~= db and type(p) == "table" then nProf = nProf + 1; profs[nProf] = CopyTables(p, nil, 0) end
        end
        local h4 = c("count")
        keep[5] = CopyTables(acct, "profiles", 0)
        local h5 = c("count")
        -- the test chunk: compiled and kept, the parse's garbage freed, the growth is its code
        keep[6] = loadstring and loadstring(src, "=ncdm perf mem test") or false
        collectgarbage("collect")
        local h6 = c("count")
        local ms = t0 and (dps() - t0)
        local strB = SavedStrings(acct, {}, 0)
        local thisSpec, otherSpecs, restDb, otherProf, acctRest = h1 - h0, h2 - h1, h3 - h2, h4 - h3, h5 - h4
        print(string.format("  saved data, measured: tables %.0f KB = this spec %.0f, %d other specs %.0f, rest of this profile %.0f, %d other profiles %.0f, account %.0f; strings up to %.0f KB",
            h5 - h0, thisSpec, nOther, otherSpecs, restDb, nProf, otherProf, acctRest, strB / 1024))
        -- (T-540) the packed slots are small tables (counted above, the packed profiles under "account", the spec
        -- slots under their profile); their strings are in "strings up to" (SavedStrings walks every table of acct)
        local okK, line = pcall(PackedLine, acct, profiles)
        if not okK then NS.Error("perf mem packed", line) end      -- (T-541) the error is logged, not dropped
        print(okK and line or "  packed: (could not be read)")
        -- (T-550) why spec lists are (not) packed: the last logout's sweep, and what a logout now would do
        if NS.PackSpecLines then
            local okL, last, now = pcall(NS.PackSpecLines)
            if okL then
                print("  specs " .. tostring(last))
                print("  specs " .. tostring(now))
            else
                NS.Error("perf mem pack specs", last)
            end
        end
        if keep[6] then
            local r = (h6 - h5) / CALIB_32
            print(string.format("  code calibration: the test chunk costs %.1f KB here, %.1f KB in 32-bit Lua 5.1: ratio %.2f (core files at T-526: 1603 KB in 32-bit, so ~%.0f KB here); %s ms",
                h6 - h5, CALIB_32, r, 1603 * r, ms and string.format("%.0f", ms) or "?"))
        end
        keep = nil
    end
end

-- (T-444) /ncdm perf mem: the addon's live memory, out of combat only. A full garbage collection first (the
-- whole Lua heap, every addon), then the game's per-addon count: what is left is the real footprint.
function NS.PerfMem()
    local print = NS.Print
    if InCombatLockdown() then
        print("perf mem: only out of combat (a full garbage collection stalls a frame).")
        return
    end
    if not (UpdateAddOnMemoryUsage and GetAddOnMemoryUsage) then
        print("perf mem: not available in this client.")
        return
    end
    local before = AddonKB()
    local heap0 = collectgarbage("count")
    local t = dps and dps()
    collectgarbage("collect")
    local ms = t and (dps() - t)
    local heap1 = collectgarbage("count")
    local live = AddonKB()
    local opt = OptionsKB()
    print(string.format("perf mem: NairodCDM live %s after a full collect (%s before it, garbage included)", KB(live), KB(before)))
    if opt then
        print(string.format("  options part (%s): %s; total live %s", OPTIONS_ADDON, KB(opt), KB(live and (live + opt))))
    else
        print(string.format("  options part (%s): not loaded", OPTIONS_ADDON))
    end
    print(string.format("  Lua heap, all addons: %.1f MB -> %.1f MB; the collect took %s ms", heap0 / 1024, heap1 / 1024,
        ms and string.format("%.1f", ms) or "?"))
    -- (T-523) what the live size is made of: counts only (our own plain fields), read after the collect
    local okB, errB = pcall(MemBreakdown, print)
    if not okB then print("  breakdown: error " .. tostring(errB)) end
    print("  note: the game charges the collect to this addon: it raises the session peak and AddonPulse's peak. Run it after a measurement, not before.")
    if T.on then print("  a perf window is open: this collect shows in its peak frame and worst frames.") end
end

-- (T-423) /ncdm perf nocontainers: turns our aura containers off until /reload (Sources/Container/Base.lua's
-- P.PerfDisable in Debug/Report.lua (T-534), out of combat only), for an A/B with AddonPulse or the profiler line of /ncdm perf
function NS.PerfNoContainers()
    if InCombatLockdown() then
        NS.Print("perf nocontainers: only out of combat.")
        return
    end
    if not (NS.Containers and type(P.PerfDisable) == "function") then
        NS.Print("perf nocontainers: not available in this build.")
        return
    end
    local ok, res, msg = pcall(P.PerfDisable)
    if not ok then
        NS.Error("perf nocontainers", res)
        NS.Print("perf nocontainers: failed (see /ncdm debug).")
    elseif res == false then
        NS.Print("perf nocontainers: " .. (type(msg) == "string" and msg or "refused (only out of combat)."))
    else
        NS.Print("our aura containers are off until /reload: container bars and overlays stop updating.")
    end
end

-- the window's numbers now (taken at the start of /ncdm perf, before its own passes run: those
-- call the hooked functions too and would count as the player's)
local function WindowNow()
    if not win then return nil end
    StopTiming()                                 -- (T-401) before /ncdm perf's own passes, which call the timed areas too
    local CD, CB = NS.Cooldowns, NS.Castbars
    return {
        t = GetTime(), mem = AddonKB(), over1 = PMetric("CountTimeOver1Ms"), over5 = PMetric("CountTimeOver5Ms"),
        c = { dlight = counters.dlight, dlightrun = counters.dlightrun, dfull = counters.dfull, rlayout = counters.rlayout,
            aupdate = counters.aupdate, ascan = counters.ascan },
        cd = CD and CD.updates, gcd = CB and CB.gcdReads,
        causes = CD and type(CD.causes) == "table" and { forced = CD.causes.forced, ids = CD.causes.ids, uncertain = CD.causes.uncertain,
            charges = CD.causes.charges, override = CD.causes.override, followup = CD.causes.followup,
            safety = CD.causes.safety, sweep = CD.causes.sweep } or nil,
        itcauses = NS.Items and type(NS.Items.causes) == "table" and { events = NS.Items.causes.events, spell = NS.Items.causes.spell,
            late = NS.Items.causes.late, sweep = NS.Items.causes.sweep } or nil,
        gcdwhy = CB and type(CB.gcdWhy) == "table" and { idle = CB.gcdWhy.idle, window = CB.gcdWhy.window, secretStart = CB.gcdWhy.secretStart,
            tickEnd = CB.gcdWhy.tickEnd, poll = CB.gcdWhy.poll, plain = CB.gcdWhy.plain, secret = CB.gcdWhy.secret } or nil,
    }
end

local function PrintWindow(print, now)
    if not (win and now) then return end
    local secs = math.max(0.001, now.t - win.t)
    print(string.format("window: %.1f s since /ncdm perf start", secs))
    if now.mem and win.mem then
        local d = now.mem - win.mem
        print(string.format("  addon memory: start %.0f KB, end %.0f KB: %+.0f KB, %+.1f KB/s%s", win.mem, now.mem, d, d / secs,
            d < 0 and " (a garbage collection ran: repeat the run)" or ""))
    else
        print("  addon memory: ? (not available)")
    end
    -- (T-444) the total now, garbage not yet collected included (now.mem was refreshed by WindowNow)
    local opt = OptionsKB()
    print(string.format("  memory now: NairodCDM %s + options part %s = %s (garbage included; /ncdm perf mem for the live size)",
        KB(now.mem), opt and KB(opt) or "not loaded", KB(now.mem and (now.mem + (opt or 0)))))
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
    -- (T-444) /ncdm perf start alloc: KB allocated per area (own), top 8
    if T.alloc then
        local al = {}
        for _, a in ipairs(list) do
            if a.kb > 0 then al[#al + 1] = a end
        end
        table.sort(al, function(x, y) return x.kb > y.kb end)
        print("  allocation by area (KB/s, own = without timed areas inside; calls with a GC step inside left out; this mode slows the timed calls):")
        if #al == 0 then print("    none measured") end
        -- (T-516) the sum of every area's own KB (each KB counted once), so two runs compare on one number
        local sumKB = 0
        for _, a in ipairs(al) do sumKB = sumKB + a.kb end
        if #al > 0 then
            print(string.format("    all timed areas: %.2f KB/s (%.1f KB, %d areas; compare with the Lua heap line below, all addons)",
                sumKB / secs, sumKB, #al))
        end
        for i = 1, math.min(8, #al) do
            local a = al[i]
            print(string.format("    %s: %.2f KB/s (%.1f KB in %d calls)", a.label, a.kb / secs, a.kb, a.n))
        end
    end
    -- (T-413) why the cooldown passes ran, and where a pass spends its time
    local cp, CDm = T.cdp, NS.Cooldowns
    if cp and CDm and type(CDm.causes) == "table" and now.causes then
        local order = { "forced", "ids", "uncertain", "charges", "override", "followup", "safety", "sweep" }
        local parts = {}
        for _, k in ipairs(order) do
            parts[#parts + 1] = k .. " " .. tostring((now.causes[k] or 0) - (T.cdcause0[k] or 0))
        end
        print("  cooldown pass causes: " .. table.concat(parts, ", "))
        -- (T-490 S0.5) the follow-up passes: changed a bar / changed nothing, by what scheduled them. A secret feed
        -- counts as a change (it cannot be compared); SPELL_UPDATE_CHARGES never schedules a follow-up
        local fu = cp.fu
        if fu then
            local fparts = {}
            for _, k in ipairs({ "cat0", "unnamed", "secret", "plain", "unknown" }) do
                fparts[#fparts + 1] = string.format("%s %d changed / %d nothing", k, fu[k .. "Y"] or 0, fu[k .. "N"] or 0)
            end
            print("  follow-up passes (T-490; by what scheduled them: category 0, unnamed event, secret category, other plain category): "
                .. table.concat(fparts, "; "))
        end
        if cp.passes > 0 then
            local n = cp.passes
            local rest = cp.total - cp.reindex - cp.reads - cp.feeds
            print(string.format("  cooldown passes: %d, bars read per pass avg %.1f of %.1f; per pass %.3f ms (max in the area list): reindex %.3f, game reads %.3f (%.1f calls), bar feeds %.3f, rest %.3f (loop, Wants, swap logic, pcall)",
                n, cp.bars / n, cp.nbars / n, cp.total / n, cp.reindex / n, cp.reads / n, cp.nreads / n, cp.feeds / n, rest / n))
            -- (T-459 M1) the rest split: the loop and selection (total - reindex - body), UpdateBar's own Lua (body - reads
            -- - feeds - swap), the swap test of the override bars; the dps pairs cost about 0.4 us per read bar
            print(string.format("    rest split per pass: loop and selection %.3f, UpdateBar's own Lua %.3f, swap test %.3f (override bars read per pass %.2f); read-body timing adds ~0.0004 per read bar",
                (cp.total - cp.reindex - cp.body) / n, (cp.body - cp.reads - cp.feeds - cp.swap) / n, cp.swap / n, cp.nov / n))
        else
            print("  cooldown passes: none in the window")
        end
        -- (T-468) the single worst pass: what it was for, where it ran, what it spent its time on
        local w = cp.worst
        if w and w.ms > 0 then
            print(string.format("  worst cooldown pass: %.3f ms, %s, %s pass (mode %s), started by %s%s",
                w.ms, w.combat and "in combat" or "out of combat", w.why, w.mode,
                w.ev ~= "" and (w.ev .. " (" .. w.evN .. " events in the frame)") or "no event (timer or a direct call)",
                w.caller ~= "" and ("; called from " .. w.caller:gsub("%s+", " ")) or ""))
            print(string.format("    bars read %d of %d (override bars %d); game reads %.3f ms in %d calls; bar feeds %.3f ms (plain %d, secret %d); reindex %.3f ms; swap test %.3f ms; rest %.3f ms; heap %+.1f KB (a drop is a GC step)",
                w.bars, w.nbars, w.nov, w.reads, w.nreads, w.feeds, w.fplain, w.fsecret, w.reindex, w.swap,
                w.ms - w.reads - w.feeds - w.reindex - w.swap, w.kb))
            print(string.format("    longest bar: spell %d, %.3f ms, answered %s%s%s",
                w.longId, w.longMs, w.longRes, w.longOv and ", override bar" or "", w.longCh and ", charges" or ""))
        end
        -- (T-415) were the start / length of the fed cooldowns readable: only a plain one can be skipped
        print(string.format("  cooldown feeds: plain %d, secret %d, skipped (T-456: same spell, start and length, bar still fed) %d",
            cp.fplain or 0, cp.fsecret or 0, cp.fskip or 0))
        -- (T-465 P-B) the secret feeds by the pass they ran in, and why the uncertain events were uncertain
        if cp.sf then
            local order, parts = { "forced", "ids", "uncertain", "charges", "override", "follow", "sweep", "safety" }, {}
            for _, k in ipairs(order) do parts[#parts + 1] = k .. " " .. tostring(cp.sf[k] or 0) end
            print("  secret cooldown feeds by pass: " .. table.concat(parts, ", "))
            local keys = {}
            for v in pairs(cp.ucat or {}) do keys[#keys + 1] = v end
            table.sort(keys, function(a, b) return (cp.ucat[a] or 0) > (cp.ucat[b] or 0) end)
            local tops = {}
            for i = 1, math.min(5, #keys) do tops[#tops + 1] = string.format("%s x%d", tostring(keys[i]), cp.ucat[keys[i]]) end
            print(string.format("  uncertain cooldown events: unnamed %d, secret category %d, plain category (not 0) %d, named category 0 (ids pass) %d%s",
                cp.unamed or 0, cp.usecret or 0, cp.uplain or 0, cp.ucat0 or 0, #tops > 0 and ("; top categories: " .. table.concat(tops, ", ")) or ""))
        end
    end
    -- (T-465 P-A) the Items pass causes and the GCD reads by cause, the window's difference
    if now.itcauses then
        local parts = {}
        for _, k in ipairs({ "events", "spell", "late", "sweep" }) do
            parts[#parts + 1] = k .. " " .. tostring((now.itcauses[k] or 0) - (T.itcause0[k] or 0))
        end
        print("  Items pass causes: " .. table.concat(parts, ", "))
    end
    if now.gcdwhy then
        local g, g0 = now.gcdwhy, T.gcdwhy0
        local function D(k) return (g[k] or 0) - (g0[k] or 0) end
        print(string.format("  GCD reads by cause: StartGCD idle %d, StartGCD inside GCD_SKIP / past the end %d, StartGCD secret times %d, GCDTick end %d, secret polls %d; answers plain %d, secret %d",
            D("idle"), D("window"), D("secretStart"), D("tickEnd"), D("poll"), D("plain"), D("secret")))
    end
    -- (T-450 P2) Bar:FeedCooldown's duration object: does a re-feed bring the same object back (by reference)?
    if T.p2on then
        local p = T.p2
        print(string.format("  cooldown feed objects (Bar:FeedCooldown, in combat / out of combat): plain and the same object as the bar's last one %d / %d; plain, a new object %d / %d; secret object %d / %d; no object %d / %d",
            p.same.c, p.same.o, p.new.c, p.new.o, p.secret.c, p.secret.o, p.none.c, p.none.o))
    end
    -- (T-450 P3) plain re-feeds of the same spell whose end hardly moved
    if T.p3on then
        local p = T.p3
        print(string.format("  plain cooldown re-feeds of the same spell (Cooldowns.UpdateBar, in combat / out of combat): end moved < %.2f s %d / %d (not at all %d / %d), of %d / %d same-spell plain re-feeds",
            P3_NEAR, p.near.c, p.near.o, p.zero.c, p.zero.o, p.all.c, p.all.o))
    end
    print(string.format("  timed total: %.4f ms/frame; worst frame %.3f ms; frames over 0.5 ms: %d, over 1 ms: %d",
        T.outer / frames, T.worst, T.over05, T.over1))
    -- (T-423) the game profiler's own average for the addon (everything charged to it), and the gap
    if T.profN > 0 then
        local avg, timed, fps = T.profSum / T.profN, T.outer / frames, frames / secs
        print(string.format("  game profiler: avg %.4f ms/frame (min %.4f / max %.4f, %d samples of RecentAverageTime, once a second)%s",
            avg, T.profMin or 0, T.profMax or 0, T.profN, T.ph.B.n > 0 and "; includes the dispatch measure's phase B" or ""))
        print(string.format("  untimed: %.4f - %.4f = %.4f ms/frame (%.2f ms/s at ~%.0f fps)",
            avg, timed, avg - timed, (avg - timed) * fps, fps))
    else
        print("  game profiler: not available (C_AddOnProfiler is off or gave no plain number)")
    end
    -- (T-450 P1) AddonPulse's "CPU peak" is the max of RecentAverageTime (a moving average of recent frames), so
    -- the peak is a burst, not one frame: its max at 4 samples a second, and what ran in the second before it
    if T.recMax then
        print(string.format("  AddonPulse-style peak: %.4f ms at +%.1f s (%s) (max of RecentAverageTime, %d samples at 4 a second; AddonPulse's \"CPU peak\" is this figure)",
            T.recMax, T.recMaxAt, T.recMaxCombat and "in combat" or "out of combat", T.recSamples))
        local ap = {}
        for k = 1, T.pkN do ap[k] = string.format("%s %.3f ms", T.pkLabel[k], T.pkOwn[k]) end
        local ep = {}
        for k = 1, T.pkEN do ep[k] = string.format("%s x%d", T.pkEName[k], T.pkECnt[k]) end
        if T.pkEMore > 0 then ep[#ep + 1] = string.format("+%d more", T.pkEMore) end
        print(string.format("    the second before it (1 to 1.25 s; top %d areas by own time; the moving average may still carry a burst from a little earlier): %s; events: %s",
            PK_AREAS, #ap > 0 and table.concat(ap, ", ") or "no timed area ran", #ep > 0 and table.concat(ep, ", ") or "none"))
    elseif T.profOn then
        print("  AddonPulse-style peak: no plain RecentAverageTime read in the window")
    end
    -- (T-444) the game profiler's per-frame figure (LastTime, read once a frame): window peak, average, histogram
    local pc, po = T.pc, T.po
    local pn = pc.n + po.n
    if pn > 0 then
        local top = pc.max >= po.max and pc or po
        print(string.format("  game profiler per frame (LastTime, read each frame; one frame at a time, not what AddonPulse's peak shows): highest frame %.3f ms at +%.1f s (%s); avg %.4f ms/frame over %d frames",
            top.max, top.maxAt, top == pc and "in combat" or "out of combat", (pc.sum + po.sum) / pn, pn))
        local function Side(label, s)
            if s.n == 0 then
                print("    " .. label .. ": no frames")
                return
            end
            local parts = {}
            for i = 1, #HIST do
                parts[i] = string.format("%d (%.1f%%)", s.h[i], 100 * s.h[i] / s.n)
            end
            print(string.format("    %s (%d frames): avg %.4f ms, highest frame %.3f ms; frames over 0.05 / 0.1 / 0.25 / 0.5 / 1 ms: %s",
                label, s.n, s.sum / s.n, s.max, table.concat(parts, " / ")))
        end
        Side("in combat", pc)
        Side("out of combat", po)
    elseif T.detail and T.profOn then
        print("  game profiler per frame: no plain LastTime read in the window")
    elseif not T.detail then
        print("  game profiler per frame, its histogram, the worst frames and the cooldown feed counts (P2/P3): not in this window (/ncdm perf start detail)")
    end
    -- (T-444) the session peak: the game has no reset for it, so it is only compared with its value at the start
    local peak1 = PMetric("PeakTime")
    if peak1 then
        local rose = T.peak0 and peak1 > T.peak0
        print(string.format("  session peak (PeakTime, since login or /reload, cannot be reset): %.3f ms (%s)", peak1,
            rose and string.format("rose during this window, from %.3f", T.peak0) or (T.peak0 and "set before this window" or "start value unknown")))
    end
    -- (T-457) the probe's own time by part, and the mode it ran in (the per-frame detail is 0 outside "detail")
    print(string.format("  perf probe's own cost (%s window): avg %.4f ms/frame = per-frame script %.4f (of it: once-a-second samples %.4f, RecentAverageTime 4x a second %.4f, per-frame detail %.4f) + feed counters P2/P3 %.4f (charged to the addon: in the game profiler figures and the untimed share, not in the timed total)",
        T.detail and "detail" or (T.alloc and "alloc") or (T.ph.A.phases + T.ph.B.phases > 0 and "dispatch") or "default",
        T.selfMs / frames, (T.selfMs - T.selfCnt) / frames, T.selfSample / frames, T.selfRec / frames,
        T.selfDetail / frames, T.selfCnt / frames))
    -- (T-444) the worst timed frames (our timed total in one frame), with the areas and the counted events in them
    if T.wf[1].total > 0 then
        print(string.format("  worst timed frames (our timed total in one frame; top %d areas by own time; events: the ones this probe counts, by name):", TOP_AREAS))
        for i = 1, WORST do
            local s = T.wf[i]
            if s.total <= 0 then break end
            local ap = {}
            for k = 1, s.nA do ap[k] = string.format("%s %.3f", s.aLabel[k], s.aOwn[k]) end
            local ep = {}
            for k = 1, s.nE do ep[k] = string.format("%s x%d", s.eName[k], s.eCnt[k]) end
            if s.eMore > 0 then ep[#ep + 1] = string.format("+%d more", s.eMore) end
            print(string.format("    %d. %.3f ms at +%.1f s, %s: %s; events: %s", i, s.total, s.at,
                s.combat and "in combat" or "out of combat", #ap > 0 and table.concat(ap, ", ") or "?",
                #ep > 0 and table.concat(ep, ", ") or "none"))
        end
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

-- (T-423) P.PerfCounts (T-422; Debug/Report.lua since T-534): one table with cp / gp (player
-- containers / groups), ct / gt (target), clones, cloneGroups, ovl (overlay slots), gates, buttons
local function PrintContainerCounts(print)
    if not (NS.Containers and type(P.PerfCounts) == "function") then return end
    local ok, t = pcall(P.PerfCounts)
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
            print("  " .. p[1] .. ": failed (see /ncdm debug)")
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

-- (T-505) /ncdm debug's module blocks (Doom Winds, souls, salvo, points, cooldown answers, items, clocks, Dominion)
-- were moved to Core.lua's NS.Debug; since T-534 their printers are in Debug/Report.lua (this part) and Core's NS.Debug
-- is a stub that calls P.Report.Run, or prints one short line when this part is not loaded (in combat).
-- Report.lua calls P.ColdLines (below, the container cost lines).

-- (T-488) /ncdm perf load: the load timeline Core.lua recorded (NS.LoadTimeline) and the rebuild log
-- (Render/Bars.lua, D.rlog). Reads plain numbers only; nothing is measured here.
function NS.PerfLoad()
    local print = NS.Print
    local LT = NS.LoadTimeline and NS.LoadTimeline()
    if not LT or LT.n == 0 then
        print("perf load: no load timeline in this session.")
        return
    end
    local function F(v) return v and string.format("%.1f", v) or "?" end
    print("perf load: the load timeline (+ms since the mark before; frame = OnUpdates seen, the same GetTime is the same frame;")
    print("  heap = Lua heap KB change since the mark before, ours inside one handler; peak = this addon's PeakTime, finished ticks only)")
    local t1 = LT.ms[1]
    for i = 1, LT.n do
        local d = i > 1 and (LT.ms[i] - LT.ms[i - 1]) or 0
        local dh = i > 1 and (LT.heap[i] - LT.heap[i - 1]) or 0
        local sameFrame = i > 1 and LT.t[i] == LT.t[i - 1]
        print(string.format("  %2d %-34s %+8.1f ms (at %8.1f) frame %3d%s heap %+7.0f KB  combat %s  peak %s%s",
            i, tostring(LT.name[i]), d, LT.ms[i] - t1, LT.frame[i], sameFrame and " " or "*", dh,
            LT.combat[i] and "YES" or "no", LT.peak[i] and F(LT.peak[i]) or "?",
            LT.kb[i] and string.format("  addon %.0f KB", LT.kb[i]) or ""))
    end
    print("  (* = a new frame since the mark before: its heap change includes other addons)")
    if LT.open then print("  the window is still open (it ends 3 s after the login / reload PLAYER_ENTERING_WORLD).") end
    -- which phase holds the peak frame: the first mark whose PeakTime reached the last mark's
    local last = LT.peak[LT.n]
    if last then
        local first
        for i = 1, LT.n do
            if LT.peak[i] and LT.peak[i] >= last then first = i break end
        end
        if first and first > 1 then
            print(string.format("peak %.1f ms: set in a tick between mark %d (%s, frame %d) and mark %d (%s, frame %d)",
                last, first - 1, tostring(LT.name[first - 1]), LT.frame[first - 1], first, tostring(LT.name[first]), LT.frame[first]))
        elseif first then
            print(string.format("peak %.1f ms: already there at the first mark (set before this addon loaded? a /reload keeps the session peak)", last))
        end
        -- (T-499) PeakTime is "highest time recorded since application startup" (Blizzard's API doc): a /reload keeps
        -- it, so a value at the first mark (before any of our code ran) is from before the reload
        if LT.peak[1] and LT.peak[1] > 0 then
            print(string.format("  (PeakTime was already %.1f ms at the first core line: carried over from before this /reload; only a rise after it is this load's)", LT.peak[1]))
        end
    else
        print("peak: the profiler gave no PeakTime.")
    end
    -- (T-499) the addon's memory, read now (never during the load: the read walks every addon); garbage included
    local kbNow = AddonKB()
    print(string.format("addon memory: %s (read now, garbage included; /ncdm perf mem collects first and shows the live size)", KB(kbNow)))
    -- the slowest ticks the frame script saw and the marks in them. (T-492) LastTime read in an OnUpdate covers
    -- that frame's events before the script (build I login: the PEW marks share the first OnUpdate's GetTime and
    -- its LastTime held the PEW rebuild), so a tick's marks are the ones with that OnUpdate's GetTime
    local idx = {}
    for k = 1, LT.fn do
        if LT.fLast[k] then idx[#idx + 1] = k end
    end
    table.sort(idx, function(a, b) return LT.fLast[a] > LT.fLast[b] end)
    if #idx > 0 then print(string.format("slowest ticks (of %d seen during the load):", LT.fn)) end
    for j = 1, math.min(3, #idx) do
        local k = idx[j]
        local tickT = LT.fT[k]
        local names = {}
        for i = 1, LT.n do
            if LT.t[i] == tickT then names[#names + 1] = tostring(LT.name[i]) end
        end
        print(string.format("  %.1f ms, the tick of frame %d: %s", LT.fLast[k], k,
            #names > 0 and table.concat(names, ", ") or "no mark in it (other code of ours: events, other modules' handlers)"))
    end
    if LT.over50 or LT.over100 then
        print(string.format("ticks over 50 / 100 ms at the end of the window: %s / %s", tostring(LT.over50 or "?"), tostring(LT.over100 or "?")))
    end
    -- the rebuild log
    local log = NS.Display and NS.Display.rlog
    if not log or #log == 0 then
        print("rebuilds: none logged.")
        return
    end
    print(string.format("rebuilds (the first %d of this session):", #log))
    for n, r in ipairs(log) do
        print(string.format("  #%d %s: %s, %s, frame %d%s: %s ms, %s KB",
            n, tostring(r.why), tostring(r.result or "open (an error?)"), r.cold and "cold" or "warm", r.frame or 0,
            r.combat and ", IN COMBAT" or "", F(r.ms), r.kb and string.format("%+.0f", r.kb) or "?"))
        if r.sName and #r.sName > 0 then
            local parts = {}
            for s = 1, #r.sName do
                parts[#parts + 1] = string.format("%s %.1f ms %+.0f KB", tostring(r.sName[s]), r.sMs[s], r.sKB[s])
            end
            local half = math.ceil(#parts / 2)
            print("     " .. table.concat(parts, ", ", 1, half))
            if #parts > half then print("     " .. table.concat(parts, ", ", half + 1, #parts)) end
        end
        -- (T-499) the "bind bars" step split per part, summed over the bars (Render/Bars.lua RebuildBody / Bar:Bind)
        local b = r.bind
        if b and b.n > 0 then
            print(string.format("     bind bars, %d bars (%d made new): make %.1f ms, icon %.1f, style %.1f (look %.1f, timers %.1f), idle %.1f, load test %.1f%s, source add %.1f, rest %.1f ms",
                b.n, b.made, b.create, b.icon, b.style, b.look, b.cache, b.idle, b.load, b.scan and " (talent scan in it)" or "",
                b.add, b.rest))
            -- (T-514) the pre-style at ADDON_LOADED (Render/Bars.lua D.PreMake): bars styled then / bars that skipped their widget calls here
            if b.preStyled then
                print(string.format("     styled at load / skipped in build: %d / %d of %d bars%s", b.preStyled, b.skipped or 0, b.n,
                    (b.refreshed or 0) > 0 and (" (" .. b.refreshed .. " styled again before the build: the scale changed)") or ""))
                -- (T-520) why the others were not skipped
                local w = b.why
                if w then
                    local fields = {}
                    for name, n in pairs(w.fields) do fields[#fields + 1] = name .. " x" .. n end
                    table.sort(fields)
                    print(string.format("     not skipped: no pre-style %d, shortcut already used %d, other group %d, look key differs %d%s",
                        w.nopre, w.used, w.gid, w.key, #fields > 0 and (" (first differing piece: " .. table.concat(fields, ", ") .. ")") or ""))
                end
            end
        end
    end
    -- (T-493) the containers' build cost and the staged group adds (slices, worst slice)
    local okC, errC = pcall(P.ColdLines, print)
    if not okC then NS.Error("perf load container lines", errC) end
    -- (T-501) what of ours ran between two OnUpdates of the load window, next to the profiler's LastTime
    local okA, errA = pcall(P.LoadFrameLines, print, LT)
    if not okA then NS.Error("perf load frame lines", errA) end
end

----------------------------------------------------------------------------
-- (T-501) Load-window attribution. From the end of ADDON_LOADED until the load window closes (Core.lua: 3 s of
-- real time after the login / reload PLAYER_ENTERING_WORLD), the AREAS above plus the load's own entry points
-- (rebuild, positions, timers' targets) are swapped for timed wrappers that only add up debugprofilestop ms per
-- key (inclusive: a nested area counts in both). Every pending NS.wakes callback is timed too. Core's window
-- frame calls LoadAttribSample once per OnUpdate: the keys that grew since the last sample (top 4, over 0.3 ms)
-- and the staged slices' counters (Container/Stage.lua K.stage) become that frame's line. Stop puts every original
-- back that is still ours (a wrapper left in place, e.g. under /ncdm perf start's own, only passes through).
----------------------------------------------------------------------------
local LOAD_EXTRA = {
    { "Display.Rebuild", function() return NS.Display end, "Rebuild" },
    { "Display.ApplyPositions", function() return NS.Display end, "ApplyPositions" },
    { "Display.StyleAll", function() return NS.Display end, "StyleAll" },
    { "Display.RefreshIcons", function() return NS.Display end, "RefreshIcons" },
    { "Display.UpdatePreview", function() return NS.Display end, "UpdatePreview" },
    { "Containers.RunPending", function() return NS.Containers end, "RunPending" },
    { "Containers.CheckNames", function() return NS.Containers end, "CheckNames" },
    { "Containers.StageFlush", function() return NS.Containers end, "StageFlush" },
    { "Resources.ApplyPositions", function() return NS.Resources end, "ApplyPositions" },
    { "Castbars.Layout", function() return NS.Castbars end, "Layout" },
    { "Talents.Scan", function() return NS.Talents end, "Scan" },
    { "Catalog.Dirty", function() return NS.Catalog end, "Dirty" },
    { "NS.GuideWatch", function() return NSC end, "GuideWatch" },
    { "NS.Fire", function() return NSC end, "Fire" },
}
local LW = { on = false, acc = {}, last = {}, swapped = {}, stage = { slice = 0, style = 0, place = 0 } }
local function LWWrap(tbl, name, label)
    local orig = type(tbl) == "table" and rawget(tbl, name)
    if type(orig) ~= "function" then return end
    LW.acc[label] = LW.acc[label] or 0
    local function after(t0, ...)
        LW.acc[label] = LW.acc[label] + (dps() - t0)
        return ...
    end
    local w = function(...)
        if not LW.on then return orig(...) end
        return after(dps(), orig(...))
    end
    tbl[name] = w
    LW.swapped[#LW.swapped + 1] = { tbl, name, orig, w }
end
function NS.LoadAttribStart()
    if LW.on or not dps then return end
    LW.on = true
    for _, a in ipairs(AREAS) do
        local ok, tbl = pcall(a[3])
        if ok then LWWrap(tbl, a[4], a[2]) end
    end
    for _, a in ipairs(LOAD_EXTRA) do
        local ok, tbl = pcall(a[2])
        if ok then LWWrap(tbl, a[3], a[1]) end
    end
    for _, w in ipairs(NS.wakes or {}) do LWWrap(w, "fn", "wake " .. tostring(w.name)) end
end
function NS.LoadAttribStop()
    LW.on = false
    for i = #LW.swapped, 1, -1 do
        local s = LW.swapped[i]
        if rawget(s[1], s[2]) == s[4] then s[1][s[2]] = s[3] end
        LW.swapped[i] = nil
    end
end
-- one OnUpdate's line: what grew since the last call (top 4 over 0.3 ms) and the staged slices' share
function NS.LoadAttribSample()
    if not LW.on then return false end
    local top = {}
    for label, v in pairs(LW.acc) do
        local d = v - (LW.last[label] or 0)
        LW.last[label] = v
        if d >= 0.3 then top[#top + 1] = { label, d } end
    end
    local S = NS.Containers and NS.Containers.stage
    if type(S) == "table" then
        local st = LW.stage
        local a, b, c = S.sliceMs or 0, S.styleMs or 0, S.placeMs or 0
        if a - st.slice >= 0.3 then top[#top + 1] = { "staged adds", a - st.slice } end
        if b - st.style >= 0.3 then top[#top + 1] = { "staged StyleAll", b - st.style } end
        if c - st.place >= 0.3 then top[#top + 1] = { "staged placement", c - st.place } end
        st.slice, st.style, st.place = a, b, c
    end
    if #top == 0 then return false end
    table.sort(top, function(x, y) return x[2] > y[2] end)
    local parts = {}
    for i = 1, math.min(4, #top) do parts[i] = string.format("%s %.1f", top[i][1], top[i][2]) end
    return table.concat(parts, ", ")
end
-- the frames worth a line: LastTime over 5 ms or ours over 1 ms (the first 40 samples)
function P.LoadFrameLines(print, LT)
    if not (LT and LT.fn and LT.fn > 0 and LT.fWall) then return end
    print("load frames (per OnUpdate of the window: the profiler's LastTime for that frame; wall ms and GetTime since the OnUpdate before; ours = timed areas that grew since then, ms, inclusive):")
    -- (T-505) the attribution runs only on a load that /ncdm perf load trace asked for
    local traced = false
    for k = 1, LT.fn do if LT.fTop[k] then traced = true break end end
    if not traced then print("  (ours = - on every frame: this load was not traced. /ncdm perf load trace, then /reload, records it once.)") end
    local shown = 0
    for k = 1, LT.fn do
        local last, top = LT.fLast[k], LT.fTop[k]
        if (last and last > 5) or top then
            print(string.format("  frame %d: LastTime %s | wall %+.0f ms, GetTime %+.2f s%s | ours: %s", k,
                last and string.format("%.1f ms", last) or "?", k > 1 and (LT.fWall[k] - LT.fWall[k - 1]) or 0,
                k > 1 and (LT.fT[k] - LT.fT[k - 1]) or 0, (LT.fEl[k] and LT.fEl[k] > 0.1) and string.format(" (elapsed %.2f s)", LT.fEl[k]) or "",
                top or "-"))
            shown = shown + 1
            if shown >= 40 then break end
        end
    end
end
-- (T-505) a mark only when the part loads inside the load window (/ncdm perf load trace); no-op otherwise
if NS.LoadMark then NS.LoadMark("diagnostics part loaded (Probe.lua)") end
