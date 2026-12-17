-- Container stage: the staged group adds (queue, one-frame OnUpdate, jobs in slices) and NS.LoadLater (the login layouts).
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Rows.lua.
-- Must not: call protected API in combat (a queue in combat is run at once or dropped), compare or do arithmetic on a secret
-- value, add a group while the lockdown is on.
-- Split from Sources/Container.lua (T-594 plan, step 2): sections G and H1. The shared table is named Sh here
-- because many functions below have a local S = K.stage. stageFrame and laterFrame are made at load, as before.
-- QueueAdd and StageCancel are locals of this file, shared as Sh.QueueAdd / Sh.StageCancel (Buttons.lua's Configure and
-- Rows.lua's ConfigureClone call them at run time); StageRun, PlaceDue and OverlaysAdded are shared for Apply.lua.
local ADDON, NS = ...
local K = NS.Containers
local Sh = K.Shared

local ColdNote, dps, heapKB = Sh.ColdNote, Sh.dps, Sh.heapKB
local Key, Refetch, MeasureKey = Sh.Key, Sh.Refetch, Sh.MeasureKey
local GroupOptions, Filter, LayoutSig = Sh.GroupOptions, Sh.Filter, Sh.LayoutSig
local BareButton, SuspendCloneButtons = Sh.BareButton, Sh.SuspendCloneButtons

local QueueAdd, StageCancel

----------------------------------------------------------------------------
-- (T-493 L3) STAGED GROUP ADDS. Each AddAuraGroup makes 10 buttons and costs 3-15 ms; a rebuild used to do all of
-- them (about 230 ms on a full build) in one frame. Out of combat they are queued (one job per group, in the order
-- the loops above meet them, which is the order of the groups in each container) and a one-frame OnUpdate runs jobs
-- until about STAGE_MS have passed (at least one per frame). A job is one group, atomic: AddAuraGroup with the
-- options the group has NOW, its layout signature, for a clone the suspend, and when it was the holder's last queued
-- job, the refetch the holder was waiting for. Nothing else reads a group that is not added: StyleAll, the
-- measuring loop and /ncdm debug stop at holder.made, which only grows when an add really happened. A slice ends with
-- one K.StyleAll, so the new buttons are styled in the frame they appear.
--   * combat: the queue is added at once, never deferred: QueueAdd refuses while InCombatLockdown (and runs what is
--     queued first), the runner adds the rest in one go if combat is on when it runs, and PLAYER_REGEN_DISABLED
--     does the same (K.OnEvent). A failed add (the game refused) is logged and K.pending asks for a full Apply.
--   * a new K.Apply cancels the queue first (StageCancel), so a group is never added twice and a stale job never
--     runs; the rebuild queues what is still missing.
--   * the build inside ADDON_LOADED (NS.inAddonLoaded, set by Core) adds at once: it is not counted in the peak
--     time and nothing is on screen yet. Every other out-of-combat build stages: the login build at
--     PLAYER_TALENT_UPDATE / PEW (T-497, its jobs start at the first OnUpdate), a spec swap, a zone rebuild.
--   * (T-497) a slice stops before a job whose expected cost (running estimate per kind) would pass STAGE_MS, once
--     one job has run; one add alone may exceed the budget, nothing splits it.
-- Plain numbers in K.stage, set up once; no OnUpdate runs while no job waits.
----------------------------------------------------------------------------
-- (T-511 P5) 5 ms (was 12): a slice runs jobs until the next one's expected cost (addEst) would pass it; one job
-- always runs (the first of a slice is never refused, so a single add dearer than the budget still goes, one per
-- frame). At load the containers' groups appear over more frames (about 50-100 ms more); combat is untouched
-- (everything runs at once there).
local STAGE_MS = 5
K.applyT = { n = 0, boxes = 0, plan = 0, cfg = 0, clones = 0, style = 0, worst = 0, flowSkipped = 0 }
K.stage = { n = 0, head = 1, jobs = {}, queued = 0, run = 0, slices = 0, sliceMs = 0, worst = 0, sync = 0, syncWorst = 0,
    cancelled = 0, failed = 0, retries = 0, late = 0, placeDue = false, deferredAdds = 0, touched = {}, fresh = false, freshSkips = 0,
    slotQueued = 0, slotRun = 0, ovlRan = false }          -- (T-506) overlay slot jobs queued / added by a job
local stageFrame = CreateFrame("Frame")
local stageOn = false

local function StageCanDefer()
    if InCombatLockdown() then return false end
    -- (T-497) only the build inside ADDON_LOADED (not counted in the peak, spec final on /reload) adds at once; the
    -- login build at PLAYER_TALENT_UPDATE / PEW, before the first OnUpdate, is staged too
    return NS.inAddonLoaded ~= true
end

-- (T-497) running cost estimate per kind (player / target / clone), ms per add, from the real adds: the slice stops
-- before an add that would push it past STAGE_MS. Starts at the cold-cost figures seen in build J.
local addEst = { player = 8, target = 12, focus = 8, clone = 4, overlay = 2 }
local function AddKind(h, isClone) return isClone and "clone" or h.unit end

-- One job: the group's add and what follows it (see above). Returns true when a group was added.
local function RunJob(job)
    if job.slot then return K.RunSlotJob(job) end       -- (T-506) an overlay slot add (defined with the overlays)
    local h, isClone, i, cfg = job.h, job.clone, job.i, job.cfg
    local pend = (h.pend or 1) - 1
    h.pend = pend > 0 and pend or 0
    if i ~= h.made + 1 then
        -- already added, or an earlier add of the container failed (a gap): nothing to add; a gap asks for a new Apply
        if i > h.made + 1 then K.pending = K.lastLists or true end
        return false
    end
    local f, gid, unit = h.frame, h.gid, h.unit
    local key = isClone and MeasureKey(i) or Key(h.kgid or gid, unit, i)      -- (T-648) creation group id
    local opts = GroupOptions(gid, unit, i, cfg, h.kgid)
    local t0, kb0 = dps(), heapKB("count")
    if isClone then opts.initializeFrame = BareButton else K.cfgOf[key] = cfg end
    f:AddAuraGroup(key, Filter(unit, cfg), opts)
    h.made = i
    if i == 1 then K.stage.placeDue = true end          -- (T-496) its first group: the container can be anchored now
    ColdNote(isClone and "clone" or unit, "add", t0, kb0)
    local kind = AddKind(h, isClone)
    addEst[kind] = (addEst[kind] or 8) * 0.6 + (dps() - t0) * 0.4   -- (T-497) the running estimate
    h.lsig = h.lsig or {}
    if isClone then
        h.lsig[i] = LayoutSig(gid, i)
        SuspendCloneButtons(h)                          -- (T-472) right after the add, before the refetch
    else
        h.lsig[key] = LayoutSig(gid, i)
    end
    if h.pend == 0 then Refetch(h) end
    return true
end

local function SafeRun(job)
    local ok, res = pcall(RunJob, job)
    if ok then return end
    local S = K.stage
    S.failed = S.failed + 1
    NS.Error("staged container add", res)
    -- the game refused this add: a full Apply asks again (after combat when it is on; a few tries out of combat)
    K.pending = K.lastLists or true
    if not InCombatLockdown() and S.retries < 3 then
        S.retries = S.retries + 1
        C_Timer.After(1, function() K.RunPending() end)
    end
end

-- Runs queued jobs: all of them (all = true: combat, REGEN_DISABLED, an order that needs the earlier adds), or until
-- STAGE_MS have passed with at least one. Returns how many ran.
local function StageRun(all)
    local S = K.stage
    local t0 = dps()
    local did = 0
    while S.head <= S.n do
        local job = S.jobs[S.head]
        if not all and did > 0 then
            -- (T-497) not an add that is expected to push the slice past the budget (one alone may exceed it)
            local est = addEst[job.slot and "overlay" or AddKind(job.h, job.clone)] or 8
            if dps() - t0 + est > STAGE_MS then S.deferredAdds = S.deferredAdds + 1 break end
        end
        S.jobs[S.head] = nil
        S.head = S.head + 1
        SafeRun(job)
        S.touched[job.h] = true                         -- (T-499) the slice styles only the holders it added to
        did = did + 1
        if not all and dps() - t0 >= STAGE_MS then break end
    end
    if S.head > S.n then
        S.n, S.head = 0, 1
        if stageOn then
            stageOn = false
            stageFrame:SetScript("OnUpdate", nil)
        end
    end
    if did > 0 then
        local ms = dps() - t0
        S.run = S.run + did
        if all then
            S.sync = S.sync + did
            if ms > S.syncWorst then S.syncWorst = ms end
        else
            S.slices = S.slices + 1
            S.sliceMs = S.sliceMs + ms
            if ms > S.worst then S.worst = ms end
        end
    end
    return did
end

-- (T-496) a container or clone got its first group: the rows that waited for it are placed now. Only where
-- placing is allowed (out of combat, or inside PLAYER_REGEN_DISABLED where the lockdown is not on yet).
local function PlaceDue()
    local S = K.stage
    if not S.placeDue then return end
    S.placeDue = false
    local okL, errL = pcall(NS.Display.Layout)
    if not okL then NS.Error("staged placement", errL) end
end

-- (T-501) a catch-up frame (elapsed over STAGE_SKIP_EL s: the first frames after a /reload's loading, where
-- GetTime jumps and every timer due by then fires in the same tick) runs no slice; at most STAGE_SKIP_MAX such
-- frames in a row, so a slow machine still adds its groups. Combat is handled first, as before.
local STAGE_SKIP_EL, STAGE_SKIP_MAX = 0.2, 2

-- (T-506) overlay slots were added: the fresh tint slots start empty, the resource bars feed them again at once
-- (what ApplyOverlays does at its end when the slots exist then)
local function OverlaysAdded()
    local S = K.stage
    if not S.ovlRan then return end
    S.ovlRan = false
    if #K.tints > 0 and K.onTintsApplied then
        local okT, errT = pcall(K.onTintsApplied)       -- (T-638) the resource bars' callback: a failure is counted
        if not okT then NS.Error("tints added", errT) end
    end
end

local function StageStep(_, elapsed)
    local S0 = K.stage
    if S0.fresh and not InCombatLockdown() then
        -- (T-503) the first OnUpdate after jobs were queued runs no slice: it can be the very frame (the same profiler
        -- tick) of the build that queued them (a reload's build and its first slice were 34 ms together). The next
        -- OnUpdate is a later frame.
        S0.fresh = false
        S0.freshSkips = (S0.freshSkips or 0) + 1
        return
    end
    if not InCombatLockdown() and type(elapsed) == "number" and elapsed > STAGE_SKIP_EL
        and (S0.skipRun or 0) < STAGE_SKIP_MAX then
        S0.skipRun = (S0.skipRun or 0) + 1
        S0.skipped = (S0.skipped or 0) + 1
        return
    end
    S0.skipRun = 0
    if InCombatLockdown() then
        -- (T-496) lockdown is on: nothing is added or anchored now. The queue is dropped and a full Apply + Layout
        -- runs at PLAYER_REGEN_ENABLED (K.pending). Normally K.StageFlush already emptied the queue at
        -- REGEN_DISABLED, before the lockdown; this is the net for a queue that outlived it.
        StageCancel(true)
        K.stage.placeDue = false
        K.pending = K.lastLists or true
        if K.ovlLast then K.ovlPending = K.ovlLast end  -- (T-506) the overlay slots that did not get added: at combat end
    elseif StageRun(false) > 0 then
        -- (T-499) diagnostics: ms and heap KB of the slice's StyleAll and placement (plain numbers, /ncdm perf load)
        local S, t0, h0 = K.stage, dps(), heapKB("count")
        -- the buttons the slice made: (T-499) only the containers / clones it added to (nothing else changed since
        -- the last style; a full StyleAll per slice re-serialized every group's style into its signatures)
        K.StyleAll(S.touched)
        wipe(S.touched)
        local t1, h1 = dps(), heapKB("count")
        PlaceDue()
        OverlaysAdded()
        S.styleMs, S.styleKB =(S.styleMs or 0) + (t1 - t0), (S.styleKB or 0) + (h1 - h0)
        S.placeMs, S.placeKB = (S.placeMs or 0) + (dps() - t1), (S.placeKB or 0) + (heapKB("count") - h1)
        if t1 - t0 > (S.styleWorst or 0) then S.styleWorst = t1 - t0 end
    end
end

local function PushJob(job)
    local S = K.stage
    S.n = S.n + 1
    S.jobs[S.n] = job
    job.h.pend = (job.h.pend or 0) + 1
    S.fresh = true                                      -- (T-503) the next OnUpdate runs no slice (see StageStep)
    if not stageOn then
        stageOn = true
        stageFrame:SetScript("OnUpdate", StageStep)
    end
end

function QueueAdd(h, isClone, i, cfg)
    local S = K.stage
    if not StageCanDefer() then
        if S.n >= S.head then StageRun(true) end        -- the container's earlier groups first: the order is kept
        return false
    end
    S.queued = S.queued + 1
    PushJob({ h = h, clone = isClone, i = i, cfg = cfg })
    return true
end

-- (T-506) An overlay slot add (kind, i of an overlay box), queued like a group add. Same rules: not in combat, not in
-- ADDON_LOADED; the earlier queued jobs run first (their order is kept). The slot's entry is read when the job runs
-- (box.entries), so a newer ApplyOverlays is followed and a slot nobody wants any more is not added. One job per slot.
function K.QueueSlot(box, kind, i)
    local S = K.stage
    if not StageCanDefer() then
        if S.n >= S.head then StageRun(true) end
        return false
    end
    local q = box.slotQ
    if not q then q = {}; box.slotQ = q end
    local qk = kind .. "#" .. i
    if q[qk] then return true end                       -- already waiting
    q[qk] = true
    S.slotQueued = S.slotQueued + 1
    PushJob({ h = box, slot = true, kind = kind, i = i })
    return true
end

-- a new Apply: whatever waits is dropped (the rebuild queues what is still missing). (T-506) Overlay slot jobs stay
-- (K.ApplyOverlays is not run again by a containers-only Apply and their entry is read when they run), unless
-- dropAll (lockdown: nothing may be added; the caller leaves K.ovlPending for combat end).
function StageCancel(dropAll)
    local S = K.stage
    local keep = 0
    for j = S.head, S.n do
        local job = S.jobs[j]
        S.jobs[j] = nil
        if job then
            if job.slot and not dropAll then
                keep = keep + 1
                S.jobs[S.head + keep - 1] = job        -- packed to the front (S.head is the first free place)
            else
                if job.slot then
                    local h = job.h
                    h.pend = math.max(0, (h.pend or 1) - 1)
                    if h.slotQ then h.slotQ[job.kind .. "#" .. job.i] = nil end
                else
                    job.h.pend = 0
                end
                S.cancelled = S.cancelled + 1
            end
        end
    end
    if keep > 0 then
        -- the kept jobs are packed from S.head: move them to 1..keep
        local first = S.head
        local moved = {}
        for j = first, first + keep - 1 do moved[#moved + 1] = S.jobs[j]; S.jobs[j] = nil end
        for j = 1, keep do S.jobs[j] = moved[j] end
        S.n, S.head = keep, 1
        return
    end
    S.n, S.head = 0, 1
    if stageOn then
        stageOn = false
        stageFrame:SetScript("OnUpdate", nil)
    end
end

-- (T-598) Buttons.lua's Configure and Rows.lua's ConfigureClone call QueueAdd through the shared table
Sh.QueueAdd, Sh.StageCancel = QueueAdd, StageCancel

----------------------------------------------------------------------------
-- (T-506) NS.LoadLater(fn): the cast bar and resource layouts of the login (Features/Castbars.lua,
-- Features/Resources.lua) took 6.5 ms in the build's tick. In the first frames of a session, out of combat, outside
-- ADDON_LOADED, fn is queued and runs at the first OnUpdate that is a LATER frame than the call (the first OnUpdate
-- after the call is skipped: events come before the frame's OnUpdate, so it can be the same profiler tick, and a
-- C_Timer.After(0) fires in it too). One shared frame, one wake, no timer per call; the same fn queued twice runs
-- once. Returns true when queued; false means the caller does the work now (combat, ADDON_LOADED, later in the
-- session: a zone-in or a settings change lays out at once as before). Nothing is shown unplaced meanwhile: at a login
-- these frames are made by their first layout, so until it ran there is nothing to see. PLAYER_REGEN_DISABLED runs
-- what waits (K.StageFlush), so a fight starts with everything laid out.
----------------------------------------------------------------------------
local laterFns, laterN, laterSkip = {}, 0, false
local laterFrame = CreateFrame("Frame")
K.stage.laterQueued, K.stage.laterRun, K.stage.laterFlushed = 0, 0, 0

local function LaterRun()
    local S = K.stage
    local list, n = laterFns, laterN
    laterFns, laterN = {}, 0
    for k = 1, n do
        local ok, err = pcall(list[k])
        if not ok then NS.Error("deferred login layout", err) end
        S.laterRun = S.laterRun + 1
    end
end

local function LaterStep()
    if laterSkip then laterSkip = false return end
    laterFrame:SetScript("OnUpdate", nil)
    LaterRun()
end

function NS.LoadLater(fn)
    if InCombatLockdown() or NS.inAddonLoaded == true then return false end
    local lf = NS.LoadFrameNo
    if not (lf and lf() <= 2) then return false end
    for k = 1, laterN do
        if laterFns[k] == fn then return true end
    end
    laterN = laterN + 1
    laterFns[laterN] = fn
    laterSkip = true
    K.stage.laterQueued = K.stage.laterQueued + 1
    laterFrame:SetScript("OnUpdate", LaterStep)
    return true
end

local function LaterFlush()
    if laterN == 0 then return end
    laterFrame:SetScript("OnUpdate", nil)
    laterSkip = false
    K.stage.laterFlushed = K.stage.laterFlushed + laterN
    LaterRun()
end

-- PLAYER_REGEN_DISABLED: combat starts, so nothing may stay queued. InCombatLockdown() is still false in this
-- event, so the adds, the styling and the placement of the rows that waited for a group (T-496) all happen
-- here, in the same handler; the rows stand for the whole fight.
function K.StageFlush()
    local S = K.stage
    LaterFlush()                                        -- (T-506) the login layouts that wait for the next frame
    if S.n >= S.head and StageRun(true) > 0 then
        K.pending = K.pending or true
        if not InCombatLockdown() then
            local okS, errS = pcall(K.StyleAll)
            if not okS then NS.Error("staged flush style", errS) end
            PlaceDue()
            OverlaysAdded()
        end
    end
end

-- shared with the other Sources/Container files (they alias what they use at load)
Sh.StageRun, Sh.PlaceDue, Sh.OverlaysAdded = StageRun, PlaceDue, OverlaysAdded
