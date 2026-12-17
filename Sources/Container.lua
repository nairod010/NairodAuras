-- Container: the "target" and "player" sources on Blizzard's aura container (Blizzard_AuraContainer, CustomAuraContainerTemplate).
-- Owner: Tracker (Sources/). Load: core, after Sources\Container\Buttons.lua (which follows Render\Ants.xml).
-- Must not: set up or restyle a group in combat (it waits for the end), read an aura button's values while auras are secret.
-- This file holds the measuring and overlay containers, the staged group adds, K.Apply / K.StyleAll / K.Refresh and the
-- events. The first half of the old file now lives in Sources/Container/ (T-594 plan, step 1): Base.lua (K, state, kind
-- groups, boxes), Effects.lua (the pandemic and glow effects), Buttons.lua (the bar look in each button, group options,
-- Configure). They share one table, K.Shared (S), and this file takes the names it uses from it.
-- 12.2 hides auras from addon code in combat, but the game's aura container
-- may match them by spell ID itself (your debuffs on an enemy, buffs on a
-- friend) and drive the display widgets an addon hands it. So:
--   * one container per group and unit (target: HARMFUL, player: HELPFUL)
--   * one aura group per bar, at most one frame, matching the bar's spell IDs
--   * our bar look is built inside each aura button the game creates, and the
--     button drives it: duration bar, duration text, icon, name, stack count
--   * the container's flow layout packs the visible bars, so a missing aura
--     leaves no gap, with no addon code involved.
-- Aura buttons refuse addon access while auras are secret, so groups are set
-- up and restyled out of combat; a change made in combat waits for its end.
local ADDON, NS = ...

local K = NS.Containers
-- Sh, not S: many functions below have a local S = K.stage (the staged add queue)
local Sh = K.Shared

local ColdNote, dps, heapKB = Sh.ColdNote, Sh.dps, Sh.heapKB
local WithKindGroups, Key, EachBox, SetBoxShown, Refetch, SlotsIn =
    Sh.WithKindGroups, Sh.Key, Sh.EachBox, Sh.SetBoxShown, Sh.Refetch, Sh.SlotsIn
local GroupSize, NewEffect, WHITE = Sh.GroupSize, Sh.NewEffect, Sh.WHITE
local Build, BindTime, StylePandemic, LateBuildBare = Sh.Build, Sh.BindTime, Sh.StylePandemic, Sh.LateBuildBare
local ApplyFlow, Filter, GroupOptions, LayoutSig, ButtonSig =
    Sh.ApplyFlow, Sh.Filter, Sh.GroupOptions, Sh.LayoutSig, Sh.ButtonSig
local Corner, GapV, BeginPass, EndPass, Configure = Sh.Corner, Sh.GapV, Sh.BeginPass, Sh.EndPass, Sh.Configure

-- (T-493 L3) The group adds of a rebuild, queued and run in slices (defined after ConfigureClone, below).
-- QueueAdd(holder, isClone, i, cfg) returns true when the add was queued (out of combat, not the first frame of the load),
-- false when the caller must add the group now. holder.pend counts the holder's queued adds.
-- (T-598) Buttons.lua's Configure reaches them as S.QueueAdd / S.StageCancel (its name for K.Shared), set right after
-- their definitions.
local QueueAdd, StageCancel

-- (T-511) K.Apply configures every container (ApplyFlow: the container's own flow settings) and then ends with
-- K.StyleAll, which used to set the same flow again. Sh.applyN numbers the Apply (it lives in Buttons.lua, where Configure
-- reads it); a holder that got its flow in this Apply says so (holder.flowAt); the StyleAll at the end of that very Apply
-- (flowFreshN) skips the repeat: same style, same plan, same call, nothing in between. Every other StyleAll sets the flow as before.
local flowFreshN = 0

----------------------------------------------------------------------------
-- One shared row (T-98)
-- An icon group's own icons (summons, cooldowns, items), buffs (the player
-- container) and debuffs (the target container) stand side by side in ONE row,
-- tight, and wrap upwards / downwards at the row limit. What the game lets us
-- do, and what we rely on (Blizzard_CustomAuraContainer.lua, build 71371):
--   * a container has one unit (SetUnit): two containers, chained sideways. The
--     game does the maths: a container resizes itself, and a container anchored
--     to it follows. Nothing is read, nothing hooked, nothing moved by Lua.
--   * the gap is inside each icon's cell, as for rows (T-97): the cell is
--     icon + gap + 1 wide, one unit is taken back between cells and between the
--     containers, so a container with nothing up takes no room.
--   * CENTRED: the start of the row is centre - (own + player + target) / 2,
--     and those widths are secret. Two measuring containers (alpha 0, the same
--     aura groups as the real ones, nothing of ours in them) are chained
--     leftwards from the centre; a helper frame stretched from the far end of
--     that chain to the centre has the start of the row as its middle. The real
--     containers and our own icons hang from that point. A frame anchored to an
--     aura container (or to a frame anchored to one) must carry the forbidden
--     aspect, which can only be given at creation: the helper and our icon
--     frames are made with DisableUntrustedLayoutScriptsTemplate (the comment at
--     AddAuraGroup, :318-325; ForbiddenAspectTemplates.xml).
-- Everything is set up out of combat (K.Apply). In combat only K.Place runs, as
-- before: SetPoint and alpha, no read of any size. Not for columns, bar groups
-- or a group with one kind and no own icon: those are laid out as before. If the
-- game refuses an anchor the group goes back to one row per kind (K.RowFailed).
----------------------------------------------------------------------------

-- How long a line of one kind may get (in icons): the ONE place for the rule.
--   always: everything the group holds together fits in perRow -> one row;
--   "A": otherwise each kind wraps by itself at perRow (the shared row can get
--        longer than perRow at peak moments);
--   "B": otherwise what perRow leaves after the own icons is shared out between
--        the kinds by their number of entries (each at least 1): never longer
--        than perRow, but a kind can start a new line early.
-- Returns the line size of the player and of the target container, and the rule
-- that decided.
K.ROW_RULE = "A"
local function LineSizes(per, nOwn, nP, nT)
    if nOwn + nP + nT <= per then return per, per, "fits" end
    if K.ROW_RULE == "B" then
        local room = per - nOwn
        if nP > 0 and nT > 0 and room >= 2 then
            local p = math.max(1, math.min(room - 1, math.floor(room * nP / (nP + nT) + 0.5)))
            return p, room - p, "B"
        elseif (nP > 0) ~= (nT > 0) and room >= 1 then
            return room, room, "B"
        end
    end
    return per, per, "A"
end

-- the current line size of one container (from the style as it is now)
function K.RowLine(gid, plan, unit)
    local per = math.max(1, NS.StyleOf(gid).perRow or 8)
    local lp, lt = LineSizes(per, plan.nOwn, plan.n.player, plan.n.target)
    return unit == "target" and lt or lp
end

function K.RowSig(gid, plan)
    return plan.mode .. ":" .. K.RowLine(gid, plan, "player") .. ":" .. K.RowLine(gid, plan, "target")
end

-- what a plan depends on in the style: a change of any of it plans again
local function PlanKey(s)
    return table.concat({ tostring(s.display), tostring(s.growH), tostring(s.growV), tostring(s.perRow),
        tostring(NS.IconColumns(s)) }, "|")
end
K.planKey = {}

-- own icons the group will place (plain numbers: loaded bars no container shows)
local function OwnLoaded(gid)
    local n = 0
    for _, o in ipairs(NS.Display.objs or {}) do
        if o.gid == gid and o.loaded and not o.viaContainer and not o.resource then n = n + 1 end
    end
    return n
end

local function GroupName(gid)
    local g = NS.Group(gid)
    return g and g.name or tostring(gid)
end

-- Whether a group is laid out as one row, and how. nil: as before.
local function MakePlan(gid, units)
    local s = NS.StyleOf(gid)
    if s.display ~= "icons" then return nil end
    local per = math.max(1, s.perRow or 8)
    local nP, nT, nOwn = #(units.player or {}), #(units.target or {}), OwnLoaded(gid)
    if nP + nT == 0 then return nil end
    for _, cfg in ipairs(units.player or {}) do
        -- a kind group holds up to K.SELF_MAX icons, not one: the row maths can't count them
        if cfg.kindGroup then
            K.rowInfo[gid] = ("%s: one row per kind (debuffs on me by kind)"):format(GroupName(gid))
            return nil
        end
    end
    local function Info(text)
        K.rowInfo[gid] = ("%s: %s | own %d, player %d, target %d"):format(GroupName(gid), text, nOwn, nP, nT)
    end
    if NS.IconColumns(s) then Info("one row per kind (columns)") return nil end
    if K.rowFailed[gid] then Info("one row per kind (refused: " .. K.rowFailed[gid] .. ")") return nil end
    if nOwn == 0 and (nP == 0 or nT == 0) then Info("one row per kind (one kind only)") return nil end
    if nOwn > per then Info("one row per kind (own icons fill a row)") return nil end
    local plan = { mode = s.growH == "CENTER" and "center" or (s.growH == "LEFT" and "left" or "right"),
        nOwn = nOwn, n = { player = nP, target = nT } }
    local lp, lt, rule = LineSizes(per, nOwn, nP, nT)
    Info(("ONE ROW (%s), line %d/%d, rule %s"):format(plan.mode, lp, lt, rule))
    return plan
end

-- The helper frame and the measuring containers of a centred plan. False, why
-- when the game won't make them.
local function EnsureRowFrames(gid, plan)
    local fr = K.rowFrames[gid]
    if not fr then
        fr = { clone = {} }
        K.rowFrames[gid] = fr
    end
    if plan.mode ~= "center" then return true end
    local anchor = NS.Display.Group(gid).anchor
    if not fr.helper then
        local ok, f = pcall(CreateFrame, "Frame", "MyAuraBars_" .. gid .. "_RowStart", anchor,
            "DisableUntrustedLayoutScriptsTemplate")
        if not ok or not f then return false, "row start frame: " .. tostring(f) end
        f:SetHeight(1)
        fr.helper = f
    end
    for _, unit in ipairs(K.UNITS) do
        if plan.n[unit] > 0 and not fr.clone[unit] then
            local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
            local ok, c = pcall(CreateFrame, "AuraContainer", "MyAuraBars_" .. gid .. "_" .. unit .. "_Measure",
                anchor, "CustomAuraContainerTemplate")
            ColdNote("clone", "create", t0, kb0)
            if not ok or not c or type(c.AddAuraGroup) ~= "function" then
                return false, "measuring container: " .. tostring(c)
            end
            c:SetUnit(unit)
            if K.perfOff and not InCombatLockdown() then c:Hide() end   -- (T-422)
            c:SetAlpha(0)
            pcall(c.EnableMouse, c, false)
            fr.clone[unit] = { frame = c, gid = gid, unit = unit, made = 0, used = 0 }
        end
    end
    return true
end

local function BareButton(button)
    pcall(button.EnableMouse, button, false)
end

-- (T-472) A clone button only has to take a frame and count for the layout: its display work (ApplyAuraInstance's
-- steps and one C call per update) finds nothing to do. SuspendAuraDisplay() is the template button's public switch
-- for it: assignment, show / hide and layout still run, so the measured width does not change. It must come
-- AFTER AddAuraGroup (the frame provider resumes each new button after initializeFrame, so BareButton cannot do
-- it), out of combat, under pcall. Only clone buttons are ever passed in; ResumeAuraDisplay is never called.
-- cl.susp remembers the buttons done (weak keys); cl.nBtn / cl.nSusp are the counts /mab debug shows. A button
-- made later in combat (a second batch of 10, not expected) does today's work.
local function SuspendCloneButtons(cl)
    if InCombatLockdown() then return end
    local f = cl.frame
    local susp = cl.susp
    if not susp then
        susp = setmetatable({}, { __mode = "k" })
        cl.susp = susp
    end
    local total, done = 0, 0
    for i = 1, cl.made do
        local key = "mab_measure_" .. i
        local okC, count = pcall(f.GetAuraGroupFrameCount, f, key)
        if okC and type(count) == "number" then
            for n = 1, count do
                local okB, button = pcall(f.GetAuraGroupFrame, f, key, n)
                if okB and button then
                    total = total + 1
                    if susp[button] then
                        done = done + 1
                    elseif type(button.SuspendAuraDisplay) == "function" then
                        local okS, errS = pcall(button.SuspendAuraDisplay, button)
                        if okS then
                            susp[button] = true
                            done = done + 1
                        else
                            NS.Error("clone suspend", errS)
                        end
                    end
                end
            end
        elseif not okC then
            NS.Error("clone suspend count", count)
        end
    end
    cl.nBtn, cl.nSusp = total, done
end

-- A measuring container holds the same aura groups as the real one (one per
-- entry, one frame at most, the same filters and cells): whatever the game
-- matches, it sizes both alike. Their keys are their own.
local function ConfigureClone(cl, list)
    local f, gid, unit = cl.frame, cl.gid, cl.unit
    if #list > 0 then SetBoxShown(cl, true) end         -- (T-452)
    ApplyFlow(f, NS.StyleOf(gid), gid, unit)
    cl.flowAt = Sh.applyN                                 -- (T-511)
    cl.lsig = cl.lsig or {}
    for i, cfg in ipairs(list) do
        local key = "mab_measure_" .. i
        local opts = GroupOptions(gid, unit, i, cfg)
        opts.initializeFrame = BareButton
        cl.lsig[i] = nil
        local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
        if i > cl.made then
            -- (T-493) queued for a later frame; the add, its layout signature, the suspend and the refetch follow it
            if not QueueAdd(cl, true, i, cfg) then
                f:AddAuraGroup(key, Filter(unit, cfg), opts)
                cl.made = i
                ColdNote("clone", "add", t0, kb0)
                cl.lsig[i] = LayoutSig(gid, i)
            end
        else
            f:SetAuraGroupFilterString(key, Filter(unit, cfg))
            f:SetAuraGroupCandidateFilters(key, opts.candidateFilters)
            f:SetAuraGroupLayout(key, opts.layout)
            f:SetAuraGroupEnabled(key, true)
            ColdNote("clone", "set", t0, kb0)
            cl.lsig[i] = LayoutSig(gid, i)
        end
    end
    for i = #list + 1, cl.made do f:SetAuraGroupEnabled("mab_measure_" .. i, false) end
    cl.used = #list
    if #list == 0 then SetBoxShown(cl, false) end       -- (T-452) a clone of a group with no centred plan sleeps hidden
    SuspendCloneButtons(cl)                             -- (T-472) after AddAuraGroup, before the refetch fills them
    if (cl.pend or 0) == 0 then Refetch(cl) end         -- (T-493) with adds queued: after the last of them
end

----------------------------------------------------------------------------
-- (T-493 L3) STAGED GROUP ADDS. Each AddAuraGroup makes 10 buttons and costs 3-15 ms; a rebuild used to do all of
-- them (about 230 ms on a full build) in one frame. Out of combat they are queued (one job per group, in the order
-- the loops above meet them, which is the order of the groups in each container) and a one-frame OnUpdate runs jobs
-- until about STAGE_MS have passed (at least one per frame). A job is one group, atomic: AddAuraGroup with the
-- options the group has NOW, its layout signature, for a clone the suspend, and when it was the holder's last queued
-- job, the refetch the holder was waiting for. Nothing else reads a group that is not added: StyleAll, the
-- measuring loop and /mab debug stop at holder.made, which only grows when an add really happened. A slice ends with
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
    local key = isClone and ("mab_measure_" .. i) or Key(gid, unit, i)
    local opts = GroupOptions(gid, unit, i, cfg)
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
    if #K.tints > 0 and K.onTintsApplied then pcall(K.onTintsApplied) end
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
        -- (T-499) diagnostics: ms and heap KB of the slice's StyleAll and placement (plain numbers, /mab perf load)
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

-- (T-598) Buttons.lua's Configure calls QueueAdd through the shared table (it loads before this file)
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

-- Configure every measuring container (spare ones sleep). Returns the groups
-- whose set-up failed (their plan is dropped by the caller).
local function ConfigureRows(lists)
    local bad
    for gid, fr in pairs(K.rowFrames) do
        local plan = K.rows[gid]
        local units = lists[gid] or {}
        -- only a centred plan uses them; for any other group they sleep
        local live = plan and plan.mode == "center"
        for unit, cl in pairs(fr.clone) do
            local ok, err = pcall(ConfigureClone, cl, live and units[unit] or {})
            if not ok then
                NS.Error("shared row", err)
                -- only a group that has a plan goes back (and is configured
                -- again): one without a plan has nothing to drop, no retry
                if plan then
                    K.rowFailed[gid] = tostring(err)
                    bad = bad or {}
                    bad[#bad + 1] = gid
                end
                break
            end
        end
    end
    return bad
end

-- where own icons of a centred row hang: frame, its point, the step of one icon
function K.RowStart(gid)
    local plan = K.rows[gid]
    -- (while the containers are not in use, K.Place never runs: the helper would
    -- have no points and the icons hanging from it would not be drawn)
    if K.ok ~= true or not (plan and plan.mode == "center") or K.rowFailed[gid] then return nil end
    local fr = K.rowFrames[gid]
    if not (fr and fr.helper) then return nil end
    local s = NS.StyleOf(gid)
    return fr.helper, s.growV == "UP" and "BOTTOM" or "TOP", (NS.IconDims(s)) + NS.IconGap(s)
end

-- The game refused an anchor (or something of the row): this group goes back to
-- one row per kind, counted in NS.Error, shown by /mab debug. The layout of the
-- containers is set again when combat allows (RunPending).
function K.RowFailed(gid, why)
    if K.rowFailed[gid] then return end
    K.rowFailed[gid] = tostring(why)
    NS.Error("shared row", "refused (" .. GroupName(gid) .. "): " .. tostring(why))
    K.rowInfo[gid] = ("%s: one row per kind (refused: %s)"):format(GroupName(gid), tostring(why))
    -- (never over newer lists a rebuild in combat has already stored)
    if K.lastLists and type(K.pending) ~= "table" then K.pending = K.lastLists end
    if C_Timer and K.lastLists then
        C_Timer.After(0, function() if K.RunPending then K.RunPending() end end)
    end
end

-- T-390: file-level, so a placement makes no table or closure (D.Layout calls it for every group)
local rowChain = {}
local function Put(f, point, rel, relPoint, x, y)
    f:ClearAllPoints()
    f:SetPoint(point, rel, relPoint, x, y)
end

-- Place a group's containers as one row. Errors (a refused anchor) go up to
-- K.Place, which then falls back.
local function PlaceRow(gid, slot, shown, plan, s)
    local units = K.boxes[gid]
    local fr = K.rowFrames[gid]
    local anchor = NS.Display.Group(gid).anchor
    local v = s.growV == "UP" and "BOTTOM" or "TOP"
    local gap = NS.IconGap(s)
    local step = (NS.IconDims(s)) + gap
    local ownW = slot * step                    -- our own icons, plain numbers
    local chain = rowChain
    wipe(chain)
    for _, unit in ipairs(K.UNITS) do
        local box = units[unit]
        if box then
            pcall(box.frame.SetAlpha, box.frame, shown and box.used > 0 and 1 or 0)
            if box.used > 0 then chain[#chain + 1] = box end
        end
    end
    if #chain == 0 then return end
    -- (T-496) A container gets its forbidden aspect (UntrustedLayoutScriptExecution) when its first aura group is added
    -- (Blizzard_CustomAuraContainer.lua:325), and a frame may only be anchored to a frame with that aspect if it has
    -- it too ("Anchoring disallowed as dependent object would inherit forbidden aspects"). Staged adds (T-493) can leave
    -- a container, or its measuring clone, without a group when this runs: such a row is not anchored yet. The stage
    -- runner lays out again once a first group has been added (placeDue); nothing is refused, nothing is anchored wrong.
    for _, box in ipairs(chain) do
        local cl = fr and fr.clone[box.unit]
        if (box.made or 0) < 1 or (plan.mode == "center" and cl and (cl.made or 0) < 1) then
            K.stage.late = K.stage.late + 1
            return
        end
    end
    local start, startPoint, x0 = anchor, v .. "LEFT", ownW
    if plan.mode == "center" then
        -- the measuring containers, from the centre leftwards (alpha 0, no widget)
        local prev
        for _, box in ipairs(chain) do
            local cl = fr and fr.clone[box.unit]
            if not cl then error("no measuring container for " .. box.unit) end
            if prev then
                Put(cl.frame, v .. "RIGHT", prev.frame, v .. "LEFT", 1, 0)
            else
                -- the lattice's trailing gap and unit are taken out here, so the
                -- middle of the helper is where the visible row starts
                Put(cl.frame, v .. "RIGHT", anchor, v, 1 + gap - ownW, 0)
            end
            prev = cl
        end
        local H = fr.helper
        Put(H, v .. "LEFT", prev.frame, v .. "LEFT", 0, 0)
        H:SetPoint(v .. "RIGHT", anchor, v, 0, 0)
        H:SetHeight(1)
        start, startPoint = H, v
    elseif plan.mode == "left" then
        startPoint, x0 = v .. "RIGHT", -ownW
    end
    local prevReal
    for _, box in ipairs(chain) do
        if not prevReal then
            if plan.mode == "center" then
                Put(box.frame, v .. "LEFT", start, startPoint, ownW, 0)
            else
                Put(box.frame, v .. (plan.mode == "left" and "RIGHT" or "LEFT"), anchor, startPoint, x0, 0)
            end
        elseif plan.mode == "left" then
            Put(box.frame, v .. "RIGHT", prevReal.frame, v .. "LEFT", 1, 0)
        else
            Put(box.frame, v .. "LEFT", prevReal.frame, v .. "RIGHT", -1, 0)
        end
        prevReal = box
    end
end

-- lists: { [gid] = { player = {cfg...}, target = {cfg...} } }. False when
-- the container can't be used (the caller falls back to direct lookups).
function K.Apply(lists)
    if not K.Ready() then return false end
    if InCombatLockdown() then
        K.pending = lists
        return true
    end
    K.pending = false
    StageCancel()       -- (T-493) adds still queued by an earlier rebuild: this one queues what is missing
    lists = WithKindGroups(lists)
    K.lastLists = lists
    Sh.applyN = Sh.applyN + 1
    local AT = K.applyT
    local tA = dps()                                    -- (T-511) where the Apply's time goes (plain ms, /mab perf load)
    -- make the containers that are newly wanted
    for gid, units in pairs(lists) do
        if NS.IsLiveGroup(gid) then
            for _, unit in ipairs(K.UNITS) do
                if #(units[unit] or {}) > 0 and not K.Box(gid, unit) then return false end
            end
        end
    end
    local tB = dps()
    -- which icon groups stand in one shared row (and the frames that takes)
    wipe(K.rows)
    wipe(K.rowInfo)
    for gid, units in pairs(lists) do
        if NS.IsLiveGroup(gid) then
            K.planKey[gid] = PlanKey(NS.StyleOf(gid))
            local okP, plan = pcall(MakePlan, gid, units)
            if okP and plan then
                local okF, why = EnsureRowFrames(gid, plan)
                if okF then
                    K.rows[gid] = plan
                else
                    K.rowFailed[gid] = why
                    NS.Error("shared row", why)
                    K.rowInfo[gid] = ("%s: one row per kind (refused: %s)"):format(GroupName(gid), tostring(why))
                end
            elseif not okP then
                NS.Error("shared row", plan)
            end
        end
    end
    local tC = dps()
    -- configure every container, emptying those nothing wants any more
    BeginPass()
    for _, box in ipairs(EachBox()) do
        local units = NS.IsLiveGroup(box.gid) and lists[box.gid]
        local list = units and units[box.unit] or {}
        local ok, res = pcall(Configure, box, list)
        if not ok then
            EndPass()
            geterrorhandler()(res)
            K.ok = false
            K.why = tostring(res)
            return false
        end
    end
    EndPass()
    local tD = dps()
    -- the measuring containers; one that can't be set up drops its group back to
    -- one row per kind, and everything is configured again without the plan
    local bad = ConfigureRows(lists)
    if bad then
        for _, gid in ipairs(bad) do K.rows[gid] = nil end
        return K.Apply(lists)
    end
    local tE = dps()
    flowFreshN = Sh.applyN        -- (T-511) the flow settings were just set by this Apply: StyleAll does not repeat them
    K.StyleAll()
    flowFreshN = 0
    local tF = dps()
    -- (T-511) the split of the Apply: containers made / row plans + helpers / containers configured / measuring
    -- containers configured / the final style. cumulative, and the first Apply of the session on its own
    AT.n = AT.n + 1
    AT.boxes, AT.plan, AT.cfg, AT.clones, AT.style = AT.boxes + (tB - tA), AT.plan + (tC - tB), AT.cfg + (tD - tC),
        AT.clones + (tE - tD), AT.style + (tF - tE)
    if tF - tA > AT.worst then AT.worst = tF - tA end
    if not AT.first then
        AT.first = { boxes = tB - tA, plan = tC - tB, cfg = tD - tC, clones = tE - tD, style = tF - tE, total = tF - tA }
    end
    return true
end

-- Restyle every button the containers made (out of combat only).
-- only: (T-499) a set of holders (boxes / measuring clones) to style, the rest is left as it is; nil = all.
-- Only the staged slices pass it (their adds change nothing else); the shared-row replan check is theirs to skip.
function K.StyleAll(only)
    -- (T-511) one-shot: read and cleared before anything can return or raise, so no path leaves it set for a later pass
    local flowFresh = (not only and flowFreshN ~= 0) and flowFreshN or -1
    flowFreshN = 0
    if K.Locked() then
        K.pending = K.pending or true
        return
    end
    -- a style change that decides what a shared row is (display, growth,
    -- perRow, columns): plan again, K.Apply ends with this function
    if K.lastLists and not K.replanning and not only then
        for gid in pairs(K.lastLists) do
            if K.planKey[gid] and NS.IsLiveGroup(gid) and K.planKey[gid] ~= PlanKey(NS.StyleOf(gid)) then
                K.replanning = true
                local okA, errA = pcall(K.Apply, K.lastLists)
                K.replanning = false
                if not okA then geterrorhandler()(errA) end
                return
            end
        end
    end
    -- (T-511) flowFresh (above): the Apply that is ending set the flow of its holders (only a full pass, never a slice's)
    BeginPass()
    local ok, err = pcall(function()
        -- the measuring containers follow the style too (cells, line size)
        for gid, fr in pairs(K.rowFrames) do
            if K.rows[gid] and NS.IsLiveGroup(gid) then
                for unit, cl in pairs(fr.clone) do
                    if cl.used > 0 and (not only or only[cl]) then
                        if cl.flowAt == flowFresh then
                            K.applyT.flowSkipped = K.applyT.flowSkipped + 1       -- (T-511) set a moment ago by this Apply
                        else
                            local okF, errF = pcall(ApplyFlow, cl.frame, NS.StyleOf(gid), gid, unit)
                            if not okF then geterrorhandler()(errF) end
                        end
                        cl.lsig = cl.lsig or {}
                        local list = K.lastLists and K.lastLists[gid] and K.lastLists[gid][unit] or {}
                        for i = 1, math.min(cl.used, cl.made) do      -- (T-493) only groups that are added
                            local lsig = LayoutSig(gid, i)
                            if list[i] and not (lsig and cl.lsig[i] == lsig) then
                                local opts = GroupOptions(gid, unit, i, list[i])
                                local okL = pcall(cl.frame.SetAuraGroupLayout, cl.frame, "mab_measure_" .. i, opts.layout)
                                cl.lsig[i] = okL and lsig or nil
                            end
                        end
                    end
                end
            end
        end
        for _, box in ipairs(EachBox()) do
            if NS.IsLiveGroup(box.gid) and (not only or only[box]) then
                if box.flowAt == flowFresh then
                    K.applyT.flowSkipped = K.applyT.flowSkipped + 1
                else
                    local okFlow, errFlow = pcall(ApplyFlow, box.frame, NS.StyleOf(box.gid), box.gid, box.unit)
                    if not okFlow then geterrorhandler()(errFlow) end
                end
                box.lsig = box.lsig or {}
                for i = 1, math.min(box.used, box.made) do    -- (T-493) only groups that are added
                    local key = Key(box.gid, box.unit, i)
                    local cfg = K.cfgOf[key]
                    if cfg then
                        -- the group's layout only depends on its style: set again
                        -- only when that changed (or the last setting failed)
                        local lsig = LayoutSig(box.gid, i)
                        if not (lsig and box.lsig[key] == lsig) then
                            local okL = pcall(box.frame.SetAuraGroupLayout, box.frame, key, GroupOptions(box.gid, box.unit, i, cfg).layout)
                            box.lsig[key] = okL and lsig or nil
                        end
                        -- one signature per aura group, shared by its buttons
                        local sig = ButtonSig(box.gid, cfg)
                        for n = 1, box.frame:GetAuraGroupFrameCount(key) do
                            local button = box.frame:GetAuraGroupFrame(key, n)
                            local p = button and (K.parts[button] or LateBuildBare(button))
                            if p then K.StyleButton(button, p, nil, sig) end
                        end
                    end
                end
            end
        end
    end)
    EndPass()
    if not ok then geterrorhandler()(err) end
end

-- Place one bar group's containers in its stack after `slot` rows of our
-- own bars; each container follows the one before it. shown=false while the
-- preview runs (our own sample bars stand in for them then) or for a group
-- that was deleted.
function K.Place(gid, slot, shown)
    if K.perfOff then return end    -- (T-422) the containers are hidden for a test: nothing is placed or shown
    local units = K.boxes[gid]
    if not units then return end
    local s = NS.StyleOf(gid)
    local plan = K.rows[gid]
    if plan and not K.rowFailed[gid] then
        local okR, errR = pcall(PlaceRow, gid, slot, shown, plan, s)
        if okR then return end
        K.RowFailed(gid, errR)
    end
    local anchor = NS.Display.Group(gid).anchor
    local v, h = Corner(s)
    local up = v == "BOTTOM"
    -- how far our own bars / icons reach from the anchor
    local reach, gap
    local cols = s.display == "icons" and NS.IconColumns(s)
    if s.display == "icons" then
        local per = math.max(1, s.perRow or 8)
        local iw, ih = NS.IconDims(s)
        -- rows: past our own rows; columns: past our own columns, sideways
        reach = math.ceil(slot / per) * (cols and (iw + NS.IconGap(s)) or (ih + GapV(s, gid)))
        gap = NS.IconGap(s)
    else
        local _, H, g = NS.BarMetrics(s)
        reach = slot * (H + g)
        gap = g
    end
    local corner = v .. h
    local far = (up and "TOP" or "BOTTOM") .. h
    local dx, dy, fx, fy = 0, up and reach or -reach, 0, up and gap or -gap
    if s.display == "icons" and not cols then
        -- the gap is inside each row's cell (GroupOptions): one unit back
        -- from the container before, whatever it holds
        fy = up and -1 or 1
    end
    if cols then
        -- columns: the game's containers line up sideways after ours
        local right = h ~= "RIGHT"
        far = v .. (right and "RIGHT" or "LEFT")
        dx, dy = right and reach or -reach, 0
        fx, fy = right and gap or -gap, 0
    end
    local prev
    for _, unit in ipairs(K.UNITS) do
        local box = units[unit]
        if box then
            local f = box.frame
            pcall(f.SetAlpha, f, shown and box.used > 0 and 1 or 0)
            -- direct pcalls: no closure per container (T-390)
            local ok = pcall(f.ClearAllPoints, f)
            -- (T-496) only a container that has a group (the forbidden aspect, see PlaceRow) is anchored to another
            local ready = (box.made or 0) > 0
            if ok then
                if prev and ready then
                    ok = pcall(f.SetPoint, f, corner, prev, far, fx, fy)
                else
                    ok = pcall(f.SetPoint, f, corner, anchor, corner, dx, dy)
                end
            end
            if not ok then
                -- anchoring to another container may be refused: stand alone
                pcall(f.ClearAllPoints, f)
                pcall(f.SetPoint, f, corner, anchor, corner, dx, dy)
            end
            if box.used > 0 and ready then prev = f end
        end
    end
end

-- The container only listens for UNIT_AURA on its unit: a new target fires
-- none until one of its auras changes, so the old target's auras (and their
-- timers) would linger. Blizzard's own target frame refreshes its container
-- on target change the same way (TargetFrameMixin:UpdateAuras).
function K.Refresh(unit)
    if K.perfOff then return end    -- (T-422)
    for _, units in pairs(K.boxes) do
        local box = units[unit]
        if box and box.used > 0 then
            local ok, err = pcall(box.frame.UpdateAllAuras, box.frame)
            if not ok then geterrorhandler()(err) end
        end
    end
    -- the measuring containers of a shared row follow their unit the same way
    for _, fr in pairs(K.rowFrames) do
        local cl = fr.clone[unit]
        if cl and cl.used > 0 then
            local ok, err = pcall(cl.frame.UpdateAllAuras, cl.frame)
            if not ok then geterrorhandler()(err) end
        end
    end
end

-- One full layout of every button after the first world entry of a game start
-- or /reload, once things have settled (T-49): the buttons are first styled
-- while the client is still loading, and a name laid out then can stay blank
-- while later restyles skip (same signature). The signatures are forgotten
-- (what a config change does) and our own names are blanked first, so the
-- write that follows is a real change. Out of combat only; while locked it
-- waits for RunPending (K.relayoutLate).
local RELAYOUT_TRIES = 3
function K.Relayout()
    if K.perfOff then return end    -- (T-422)
    -- not before the bars are built either (a /reload in combat builds them at
    -- combat end): the 10 s ticker looks at relayoutLate again
    if K.Locked() or not (NS.Display and NS.Display.built) then
        K.relayoutLate = true
        return
    end
    K.relayoutLate = false
    K.relayoutRan = (K.relayoutRan or 0) + 1
    for _, p in pairs(K.parts) do
        -- a button that shows no bar now (a spare, or another spec's) is not
        -- restyled, so it is not blanked either
        if K.cfgOf[p.key] then
            p.sig = nil
            if p.ownName then pcall(p.name.SetText, p.name, "") end
        end
    end
    K.StyleAll()
    -- the overlay buttons are in K.parts too: their names were blanked above and
    -- only their own restyle writes them back
    K.StyleOverlays()
    -- and the placement, as every config change ends with it (re-anchors the
    -- containers and sets their alpha)
    local okL, errL = pcall(NS.Display.Layout)
    if not okL then geterrorhandler()(errL) end
    -- safety net: a name that has text but no width was not drawn
    C_Timer.After(1.5, K.CheckNames)
end

-- Only plain values are compared: our own text is a saved setting, and a
-- secret width or text (the game's name) is never looked at.
function K.CheckNames()
    if K.Locked() then return end
    local bad = false
    for _, p in pairs(K.parts) do
        local own = p.ownName
        if own and K.cfgOf[p.key] then
            local ok, t, w, a = pcall(function()
                return p.name:GetText(), p.name:GetStringWidth(), p.name:GetAlpha()
            end)
            -- a name should be there only where the layout shows it (an icon
            -- group may hide it: alpha 0); then it is bad when blank or not drawn
            if ok and not (issecretvalue and (issecretvalue(t) or issecretvalue(w) or issecretvalue(a)))
                and a > 0 and ((t == own and w == 0) or t == nil or t == "") then
                bad = true
                break
            end
        end
    end
    if not bad then return end
    if (K.relayoutRetries or 0) >= RELAYOUT_TRIES then return end
    K.relayoutRetries = (K.relayoutRetries or 0) + 1
    K.Relayout()
end

-- A rebuild or restyle asked for while locked runs when combat ends or the
-- restriction (key, encounter...) lifts; the restriction event comes just
-- before a lock starts or after it ends, so look again a moment later.
local function RunPending()
    local p = K.pending
    if p and not (type(p) ~= "table" and K.Locked()) and not (type(p) == "table" and InCombatLockdown()) then
        if type(p) == "table" then
            K.Apply(p)
        else
            K.pending = false
            K.StyleAll()
        end
        NS.Display.Layout()
    end
    if K.ovlStyle and not K.Locked() then K.StyleOverlays() end
    if K.relayoutLate and not K.Locked() then K.Relayout() end
end

K.RunPending = RunPending

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("PLAYER_TARGET_CHANGED")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")       -- (T-493) combat starts: staged group adds are added at once
if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid("ADDON_RESTRICTION_STATE_CHANGED") then
    ev:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
end
-- (T-409) the handlers below are K.OnEvent / K.OnOverlayEvent / K.OnIconTexture, looked up at each call,
-- so /mab perf start can time them (Debug/Probe.lua)
function K.OnEvent(_, event, isLogin, isReload)
    if event == "PLAYER_ENTERING_WORLD" then
        -- once per session: the first world entry (login or /reload), not zoning
        if (isLogin or isReload) and not K.relayoutScheduled then
            K.relayoutScheduled = true
            C_Timer.After(2.5, K.Relayout)
        end
    elseif event == "PLAYER_TARGET_CHANGED" then
        K.Refresh("target")
    elseif event == "PLAYER_REGEN_DISABLED" then
        K.StageFlush()
    elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
        C_Timer.After(0.5, RunPending)
    else
        RunPending()
    end
end
ev:SetScript("OnEvent", function(...) K.OnEvent(...) end)

-- and, while something waits out of combat (a key or an encounter keeps
-- the buttons locked), try again every 10 seconds
C_Timer.NewTicker(10, function()
    if (K.pending == true or K.ovlStyle or K.relayoutLate) and not InCombatLockdown() then RunPending() end
end)

-- (T-534) the helpers the /mab debug printer (Debug/Report.lua, diagnostics part) needs; the printer only reads
K.dbg = { Key = Key, EachBox = EachBox, GroupName = GroupName }

----------------------------------------------------------------------------
-- Overlays: an aura shown on top of one of our own bars or icons, through an
-- aura slot (AddAuraSlot: one aura, anchored by hand) of a container of its
-- own. Addon code can't read auras in combat, but the game fills the slot's
-- widgets itself. Three kinds:
--   stacks : just the aura's stack count (Demonic Core on Demonbolt...)
--   full   : the whole aura (icon, timer, stacks, pandemic) over a greyed
--            copy we draw ourselves: "show while missing"
--   glow   : a glow, shown while the aura is up (a proc on a cooldown...)
-- Slots can't be removed: spare ones are disabled and reused.
----------------------------------------------------------------------------

K.ovl = {}                 -- unit -> { frame, made = {kind=n}, frames = {kind={...}}, parts = {key=p}, entries = {kind={...}} }
K.ovlPending = false
K.OVL_FILTER = { player = "HELPFUL", target = "HARMFUL" }
K.KINDS = { "stacks", "full", "glow", "pip", "buffswipe", "powertint", "salvo" }
-- Blizzard's pale gold for an item's aura (ITEM_AURA_COLOR), the buff-up swipe and border
K.BUFF_SWIPE_COLOR = { 1, 0.95, 0.57, 0.7 }
K.BUFF_BORDER_COLOR = { 1, 0.95, 0.57, 1 }

local function OverlayBox(unit)
    local box = K.ovl[unit]
    if box then return box end
    local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
    local ok, f = pcall(CreateFrame, "AuraContainer", "MyAuraBars_Overlay_" .. unit, UIParent,
        "CustomAuraContainerTemplate")
    ColdNote("overlay", "create", t0, kb0)
    if not ok or not f or type(f.AddAuraSlot) ~= "function" then return nil end
    f:SetUnit(unit)
    if K.perfOff and not InCombatLockdown() then f:Hide() end   -- (T-422)
    f:SetSize(1, 1)
    f:SetPoint("CENTER")
    box = { frame = f, unit = unit, made = {}, frames = {}, parts = {}, entries = {} }
    for _, k in ipairs(K.KINDS) do
        box.made[k], box.frames[k], box.entries[k] = 0, {}, {}
    end
    K.ovl[unit] = box
    return box
end

local function OverlayKey(kind, unit, i) return "mab_ovl_" .. kind .. "_" .. unit .. "_" .. i end

local function Filters(e)
    local ids = {}
    for _, id in ipairs(e.ids) do ids[id] = true end
    local f = { includeSpellIDs = ids }
    if e.mine ~= false then f.isFromPlayerOrPlayerPet = true end
    return f
end

local function FilterString(e)
    local f = K.OVL_FILTER[e.unit]
    if e.mine ~= false then f = f .. "|PLAYER" end
    return f
end

-- slot widgets per kind (run once per slot, before the game locks it);
-- each also takes its first styling there, since afterwards a key or an
-- encounter may keep the slot locked for a long while
local STYLE = {}
local function FirstStyle(kind, button, box, key, e)
    local p = box.parts[key]
    if p and e then
        local ok, err = pcall(STYLE[kind], button, p, e, true)
        if not ok then
            -- (T-494) a first style that did not finish leaves the slot with the template's own size and layout until
            -- the next restyle. Whatever the reason (a refusal while the buttons are locked, in or out of combat), the
            -- overlay restyle is asked for: RunPending (combat end, the restriction events, the 10 s ticker) runs
            -- K.StyleOverlays, which sets the slot up again. Only a refusal stays quiet.
            K.ovlStyle = true
            if not K.Refused(err) then geterrorhandler()(err) end
        end
    end
end
local INIT = {}
function INIT.stacks(button, box, key, e)
    local p = { key = key }
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.stk = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if button.EnableMouse then button:EnableMouse(false) end
    button:SetApplicationCount(p.stk)
    box.parts[key] = p
    FirstStyle("stacks", button, box, key, e)
end
function INIT.full(button, box, key, e)
    -- the bars' own builder: everything a container bar has, pandemic included
    K.cfgOf[key] = e.cfg
    Build(button, key, e.bar.gid)
    box.parts[key] = K.parts[button]
    FirstStyle("full", button, box, key, e)
end
function INIT.glow(button, box, key, e)
    local p = { key = key }
    if button.EnableMouse then button:EnableMouse(false) end
    p.effect = NewEffect(button)
    -- the sparkle's animations join later, once that look is first used
    p.effect.register = function(ag)
        ag:Play()
        button:AddAuraShownAnimation(ag)
    end
    for _, ag in ipairs(p.effect.anims) do
        ag:Play()
        -- restarted each time the aura appears
        pcall(button.AddAuraShownAnimation, button, ag)
    end
    box.parts[key] = p
    FirstStyle("glow", button, box, key, e)
end

function K.IsSecret(v) return issecretvalue ~= nil and issecretvalue(v) end

-- Our icon texture -> the slot's picture of it. One hook per icon texture; the target is
-- swapped in the table (a bar object is reused for another bar: the newest slot wins).
-- The texture value is only handed on, so a secret one is fine; a refused call (the slot
-- locked in combat) is dropped, and the next out-of-combat restyle copies it again.
K.iconMirror = setmetatable({}, { __mode = "k" })
local iconHooked = setmetatable({}, { __mode = "k" })
K.mirrorOf = setmetatable({}, { __mode = "k" })     -- slot picture -> the icon it follows
-- one source per slot picture: a slot that now follows another icon lets the old one go
function K.UnmirrorIcon(dst)
    local old = K.mirrorOf[dst]
    if old and K.iconMirror[old] == dst then K.iconMirror[old] = nil end
    K.mirrorOf[dst] = nil
end
function K.MirrorIcon(src, dst)
    if K.mirrorOf[dst] ~= src then K.UnmirrorIcon(dst) end
    K.mirrorOf[dst] = src
    K.iconMirror[src] = dst
    if iconHooked[src] then return end
    local ok = pcall(hooksecurefunc, src, "SetTexture", function(self, tex) K.OnIconTexture(self, tex) end)
    if ok then iconHooked[src] = true end
end
-- the SetTexture hook's body (T-409: a table entry, so the Probe can time it); tex is only handed on
function K.OnIconTexture(self, tex)
    local m = K.iconMirror[self]
    if m then pcall(m.SetTexture, m, tex) end
end

-- The buff-up swipe of a cooldown icon (T-178): while the spell's buff is on you,
-- a pale gold swipe runs over the icon above our own cooldown swipe, with a gold
-- border and the icon in full colour. All of it is children of the slot's button:
-- the game shows and hides the button with the aura and drives the Cooldown from
-- the aura's duration (SetDurationCooldown), so no aura is read and presence is
-- never tested in Lua.
function INIT.buffswipe(button, box, key, e)
    local p = { key = key, f = button, gid = e.bar.gid }
    if button.EnableMouse then button:EnableMouse(false) end
    p.icon = button:CreateTexture(nil, "ARTWORK")
    p.icon:SetAllPoints()
    p.cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    p.cd:SetAllPoints()
    p.cd:SetDrawEdge(false)
    p.cd:SetDrawBling(false)
    p.cd:SetHideCountdownNumbers(true)
    p.border = NS.Outline(button)
    p.border:SetAllPoints()
    p.border:SetFrameLevel(button:GetFrameLevel() + 3)
    button:SetDurationCooldown(p.cd)
    -- the aura's own remaining time as text, formatted by the game from the aura's
    -- duration (our rule formatter, as on every container bar): nothing is read in Lua
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.text:SetFrameLevel(button:GetFrameLevel() + 4)
    p.time = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.time:SetJustifyH("RIGHT")
    BindTime(button, p, NS.StyleOf(e.bar.gid).timeFormat or "dec1")
    box.parts[key] = p
    FirstStyle("buffswipe", button, box, key, e)
end

-- One segment of a resource bar (a buff's stacks shown as segments). Each
-- segment is its own slot on the same aura: the game fills its bar from the
-- aura's stack count through an applications window (min i - 1, max i), so a
-- segment is full from i stacks, empty below; the count never reaches Lua.
-- A one-segment bar (an aura that doesn't stack) is a texture, shown with
-- the button, i.e. while the aura is up. The slot also carries the stack
-- count text and, for "only while up" groups, the segment's own frame.
function INIT.pip(button, box, key, e)
    local p = { key = key }
    if button.EnableMouse then button:EnableMouse(false) end
    p.border = NS.Outline(button)
    p.border:SetAllPoints()
    p.border:SetTexture(WHITE)
    p.bg = button:CreateTexture(nil, "BACKGROUND", nil, -6)
    p.sb = CreateFrame("StatusBar", nil, button)
    p.full = p.sb:CreateTexture(nil, "ARTWORK")
    p.full:SetAllPoints()
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.stk = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button:SetApplicationCount(p.stk)
    box.parts[key] = p
    FirstStyle("pip", button, box, key, e)
end

-- where the overlay sits: over the icon (or the whole bar)
local function Over(o, s)
    if s.display == "icons" then return o.icon end
    return (s.showIcon and o.icon) or o.fill
end

-- the count over the icon, big in the middle for a "big stack number" icon
function STYLE.stacks(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    button:ClearAllPoints()
    button:SetAllPoints(Over(o, s))
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 10)
    local big = s.display == "icons" and o.cfg.bigStacks
    local size = big and ((s.bigStackSize and s.bigStackSize > 0) and s.bigStackSize or math.floor(math.min(NS.IconDims(s)) * 0.5 + 0.5))
        or (s.display == "icons" and select(2, NS.IconTextSizes(s, o.gid))) or NS.StackSize(s)   -- (T-155: kept clear of the time)
    local path = NS.Media.Fetch("font", s.font)
    local outline = s.outline ~= "" and s.outline or nil
    if not p.stk:SetFont(path, size, outline) then p.stk:SetFont(STANDARD_TEXT_FONT, size, outline) end
    p.stk:ClearAllPoints()
    if big then
        p.stk:SetPoint("CENTER", p.text, "CENTER", 0, 1)
    else
        -- the overlay already sits over the icon (or bar): the stacks spot there. Above the
        -- icon (T-153): on the outer frame, so the count is exactly where Bars.lua puts it
        local e2, above = NS.db.textLayout.bars.stacks, false
        if s.display == "icons" then e2, above = NS.StackEntry(o.gid) end    -- (not an aura group: the corner inside)
        NS.Display.PlaceText(p.stk, above and o.f or p.text, e2)
    end
end
-- the live aura exactly over our greyed copy
function STYLE.full(button, p, e, force)
    local o = e.bar
    p.gid = o.gid
    K.cfgOf[p.key] = e.cfg
    -- laid over one of our own bars (its geometry is not in the signature):
    -- always styled in full
    p.overlay = true
    K.StyleButton(button, p, force)
    button:ClearAllPoints()
    button:SetAllPoints(o.f)
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 6)
end
function STYLE.glow(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    local region = s.display == "icons" and o.icon or o.f
    button:ClearAllPoints()
    button:SetAllPoints(region)
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 12)
    local w, h = GroupSize(o.gid)
    K.ApplyLook(p.effect, "glow", w, h, nil, e.cfg)
    -- runs re-measured: restart them (out of combat, the only time we style)
    for _, ag in ipairs(p.effect.anims) do pcall(ag.Restart, ag) end
end

-- laid over the cooldown icon, above our own swipe (+1) and below its text (+3)
function STYLE.buffswipe(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    local region = (s.display == "icons" and o.icon) or (s.showIcon and o.icon) or nil
    if not region then
        -- no icon to cover: an effect already made while this was an icon group goes dark
        -- (alpha only, never built here); the saved setting stays for a switch back
        if p.panReady then StylePandemic(p, e.cfg, false) end
        return
    end
    button:ClearAllPoints()
    button:SetAllPoints(region)
    button:SetFrameStrata(o.f:GetFrameStrata())
    -- above our icon's own text (its frame is at +3: Bars.lua), so our cooldown time is
    -- covered while the aura is up; below the stack / glow overlays (+10 / +12). The
    -- icon copy also covers our own charge or stack count meanwhile (accepted)
    button:SetFrameLevel(o.f:GetFrameLevel() + 5)
    -- the icon in full colour: our icon's own picture (a plain texture of ours), never grey
    -- (T-194) A frozen copy went stale when the spell's picture changed (Wither for Corruption):
    -- the picture is copied now (a secret texture is handed on, never compared or skipped), and
    -- the slot follows every later SetTexture of our icon, in combat too.
    local okT, tex = pcall(o.icon.GetTexture, o.icon)
    if okT and (K.IsSecret(tex) or tex ~= nil) then pcall(p.icon.SetTexture, p.icon, tex) end
    local okC, a, b, c, d, e2, f2, g, h = pcall(o.icon.GetTexCoord, o.icon)
    if okC and a and not K.IsSecret(a) then p.icon:SetTexCoord(a, b, c, d, e2, f2, g, h) end
    K.MirrorIcon(o.icon, p.icon)
    p.icon:SetDesaturated(false)
    p.icon:SetVertexColor(1, 1, 1, 1)
    -- Blizzard's own Cooldown Manager buff swipe: the aura's duration, not reversed
    p.cd:SetSwipeColor(unpack(K.BUFF_SWIPE_COLOR))
    p.cd:SetDrawSwipe(true)
    p.cd:SetDrawEdge(false)
    pcall(p.cd.SetReverse, p.cd, false)
    -- A target debuff keeps the icon's normal border: the slot covers only the icon's inner
    -- area (region = o.icon, inset by the border, Bars.lua StyleIcon :503), so our own border
    -- stays visible around it, whatever its colour, size (0 = none) or snapping. The gold
    -- border is for player buffs only.
    if e.unit == "target" then
        p.border:Hide()
    else
        p.border:Show()
        p.border:SetThickness(1)
        p.border:SetVertexColor(unpack(K.BUFF_BORDER_COLOR))
    end
    -- the time text, in the group's own icon time style (Bars.lua StyleIcon): font, size,
    -- outline and the text layout's time place. Faded, not hidden (the game drives the text).
    local fmt = s.timeFormat or "dec1"
    if p.timeFmt ~= fmt then BindTime(button, p, fmt) end
    local bs = e.cfg and e.cfg.buffSwipe
    local show = s.iconTimeText ~= false and not (type(bs) == "table" and bs.showTime == false)
    p.time:SetAlpha(show and 1 or 0)
    local iw, ih = NS.IconDims(s)
    local size
    if e.cfg and e.cfg.bigStacks then
        size = math.max(8, math.floor(NS.FontSize(s, "icons") * 0.85 + 0.5))
        p.time:ClearAllPoints()
        p.time:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", -1, 2)
        p.time:SetJustifyH("RIGHT")
    else
        size = NS.IconTextSizes(s, o.gid, ih)
    end
    local path = NS.Media.Fetch("font", s.font)
    local outline = s.outline ~= "" and s.outline or nil
    if not p.time:SetFont(path, size, outline) then
        if not p.time:SetFont(STANDARD_TEXT_FONT, size, outline) then p.time:SetFontObject("GameFontHighlightSmall") end
    end
    if not (e.cfg and e.cfg.bigStacks) then
        local TL = NS.db and NS.db.textLayout and NS.db.textLayout.icons
        if TL and TL.time then NS.Display.PlaceText(p.time, region, TL.time) end
    end
    -- the refresh-window effect (cfg.buffSwipe.pandemic == true), made and registered with the
    -- button only out of combat; an effect nobody asks for is never made. Above the swipe, border
    -- and time text (p.text is at +4, the effect one more), as on our container bars.
    -- (icon groups only: a bar's own aura pandemic is a different thing and is not touched)
    p.gid = o.gid
    StylePandemic(p, e.cfg, s.display == "icons" and type(bs) == "table" and bs.pandemic == true)
end

-- One buff colour of a resource bar (T-203). The slot's button sits over the bar and holds our
-- own StatusBar(s), one per fill (the power fill, the one bar, or a segment): the game shows the
-- button only while the buff is up, Resources.lua feeds the bars the base fill's own values
-- (secret values go straight to the bars). Set up out of combat only.
function INIT.powertint(button, box, key, e)
    local p = { key = key, bars = {} }
    if button.EnableMouse then button:EnableMouse(false) end
    box.parts[key] = p
    FirstStyle("powertint", button, box, key, e)
end

-- T-299: the fill texture of a resource overlay: its bar's own texture (Resources.lua R.TextureOf,
-- e.key = "power" | "mana" | "classpt" | "salvo"), else the shared one. A plain name, set on restyle.
local function ResTexture(e)
    local R = NS.Resources
    local name = R and R.TextureOf and R.TextureOf(e.key)
    return name or NS.db.resources.texture
end

function STYLE.powertint(button, p, e)
    local fills = e.fills
    if type(fills) ~= "table" or not fills[1] or not e.anchor then return end
    button:ClearAllPoints()
    button:SetAllPoints(e.anchor)
    button:SetFrameStrata(fills[1]:GetFrameStrata())
    -- base fill +0, the first buff on top: +10 + (count - priority); the lines are at +30.
    -- Per-point buff rules (e.levelBase 20) sit above the whole-bar buff colours.
    button:SetFrameLevel(fills[1]:GetFrameLevel() + (e.levelBase or 10) + math.max(0, (e.count or 1) - (e.prio or 1)))
    local tex = NS.Media.Fetch("statusbar", ResTexture(e))
    local c = e.color or { 1, 1, 1, 1 }
    for i, fill in ipairs(fills) do
        local sb = p.bars[i]
        if not sb then
            sb = CreateFrame("StatusBar", nil, button)
            p.bars[i] = sb
        end
        sb:ClearAllPoints()
        sb:SetAllPoints(fill)
        sb:SetStatusBarTexture(tex)
        -- a bar whose colour comes from a curve (Resources.lua feeds it each update) starts clear
        if e.curves and e.curves[i] then
            sb:SetStatusBarColor(c[1], c[2], c[3], 0)
        else
            sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
        end
        sb:SetMinMaxValues(0, 1)
        sb:SetValue(0)
        -- faded with the bar it tints (e.shown: set by Resources.lua; the slot itself is
        -- shown by the game with the buff, whatever the bar does)
        sb:SetAlpha(e.shown == false and 0 or 1)
        sb:Show()
    end
    for i = #fills + 1, #p.bars do p.bars[i]:Hide() end
    -- one slot, one bar entry: a slot given to another entry lets the old one go
    if p.entry and p.entry ~= e and p.entry.tint == p then p.entry.tint = nil end
    p.entry = e
    e.tint = p
end

-- The Arcane Salvo bar (T-252): ONE slot for the aura (unit "player", HELPFUL, its spell ID),
-- shown by the game while the buff is up. In it, our own smooth StatusBar over the bar's fill,
-- handed to button:SetApplicationBar with the window 0 .. max (the game fills it C-side: the
-- count may be secret and never reaches Lua), and the count text through
-- SetApplicationCount. "x / max" is two texts side by side: the secret count, and a plain
-- " / max" of ours (the cached plain maximum). Entries come from Resources.lua (e.max, e.ease,
-- e.text, e.textPos, e.tdx, e.tdy, e.color, anchor, fills). Set up out of combat only.
function INIT.salvo(button, box, key, e)
    local p = { key = key, bars = {} }
    if button.EnableMouse then button:EnableMouse(false) end
    p.sb = CreateFrame("StatusBar", nil, button)
    p.bars[1] = p.sb
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.stk = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.sep = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button:SetApplicationCount(p.stk)
    box.parts[key] = p
    FirstStyle("salvo", button, box, key, e)
end

function STYLE.salvo(button, p, e)
    local fills = e.fills
    local ref = type(fills) == "table" and fills[1]
    if not (ref and e.anchor) then return end
    button:ClearAllPoints()
    button:SetAllPoints(e.anchor)
    button:SetFrameStrata(ref:GetFrameStrata())
    button:SetFrameLevel(ref:GetFrameLevel() + 10)
    p.sb:SetFrameLevel(button:GetFrameLevel() + 1)
    p.text:SetFrameLevel(button:GetFrameLevel() + 3)
    p.sb:ClearAllPoints()
    p.sb:SetAllPoints(ref)
    p.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", ResTexture(e)))
    local c = e.color or { 1, 1, 1, 1 }
    p.sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
    p.sb:SetAlpha(e.shown == false and 0 or 1)
    p.sb:Show()
    -- the window 0 .. max, eased when the resources are smooth; set again only when it changed
    local I = Enum.StatusBarInterpolation
    local ease = e.ease and I and I.ExponentialEaseOut or nil
    local win = tostring(e.max) .. (ease and "e" or "")
    if p.win ~= win then
        local ok, err = pcall(button.SetApplicationBar, button, p.sb,
            { minApplications = 0, maxApplications = e.max, interpolation = ease })
        if ok then p.win = win elseif not K.Refused(err) then geterrorhandler()(err) else error(err) end
    end
    -- the count text: font like the other resource texts; "full" adds our plain " / max"
    local R = NS.db.resources
    local path = NS.Media.Fetch("font", R.font)
    local outline = R.outline ~= "" and R.outline or nil
    local size = R.fontSize or 12
    for _, fs in ipairs({ p.stk, p.sep }) do
        if not fs:SetFont(path, size, outline) then fs:SetFont(STANDARD_TEXT_FONT, size, outline) end
        fs:ClearAllPoints()
        fs:SetAlpha(e.shown == false and 0 or 1)
    end
    local mode, pos = e.text, e.textPos or "CENTER"
    local dx, dy = e.tdx or 0, e.tdy or 0
    if mode == "none" then
        p.stk:SetAlpha(0)
        p.sep:SetAlpha(0)
        p.sep:SetText("")
    elseif mode == "value" then
        p.sep:SetText("")
        local pt = (pos == "LEFT" or pos == "RIGHT") and pos or "CENTER"
        p.stk:SetPoint(pt, ref, pt, (pt == "LEFT" and 4 or (pt == "RIGHT" and -4 or 0)) + dx, dy)
        p.stk:SetJustifyH(pt)
    else
        -- "full": the count ends where " / max" starts
        p.sep:SetText(" / " .. tostring(e.max))
        p.sep:SetJustifyH("LEFT")
        p.stk:SetJustifyH("RIGHT")
        if pos == "LEFT" then
            p.stk:SetPoint("LEFT", ref, "LEFT", 4 + dx, dy)
            p.sep:SetPoint("LEFT", p.stk, "RIGHT", 0, 0)
        elseif pos == "RIGHT" then
            p.sep:SetPoint("RIGHT", ref, "RIGHT", -4 + dx, dy)
            p.stk:SetPoint("RIGHT", p.sep, "LEFT", 0, 0)
        else
            p.sep:SetPoint("CENTER", ref, "CENTER", dx, dy)
            p.stk:SetPoint("RIGHT", p.sep, "LEFT", 0, 0)
        end
    end
    -- one slot, one bar entry: a slot given to another entry lets the old one go
    if p.entry and p.entry ~= e and p.entry.tint == p then p.entry.tint = nil end
    p.entry = e
    e.tint = p
end

function STYLE.pip(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    local pip = o.pips and o.pips[e.pip]
    if not pip then return end
    button:ClearAllPoints()
    button:SetAllPoints(pip)
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 6)
    -- the bar's pixel layout (Bars.lua): fill inset, and (shared border) the
    -- border reaching out over the shared dividers, so lines stay one wide
    local b, out = o.pipInset or 0, o.pipOutset or 0
    -- the segment's frame rides on the button only for "only while up" groups
    local own = s.resHideMissing == true
    p.border:ClearAllPoints()
    p.border:SetPoint("TOPLEFT", -out, out)
    p.border:SetPoint("BOTTOMRIGHT", out, -out)
    p.border:SetThickness(out > 0 and out or b)
    p.border:SetShown(own and (b > 0 or out > 0))
    p.border:SetVertexColor(unpack(s.borderColor))
    p.bg:ClearAllPoints()
    p.bg:SetPoint("TOPLEFT", b, -b)
    p.bg:SetPoint("BOTTOMRIGHT", -b, b)
    p.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    p.bg:SetVertexColor(unpack(s.bgColor))
    p.bg:SetShown(own)
    p.sb:ClearAllPoints()
    p.sb:SetPoint("TOPLEFT", b, -b)
    p.sb:SetPoint("BOTTOMRIGHT", -b, b)
    local tex = NS.Media.Fetch("statusbar", s.texture)
    local r, g, bl, a = NS.Display.ResourceColor(o.cfg, s, e.pip, e.n)
    p.sb:SetStatusBarTexture(tex)
    p.sb:SetStatusBarColor(r, g, bl, a)
    p.full:SetTexture(tex)
    p.full:SetVertexColor(r, g, bl, a)
    local presence = e.n <= 1
    p.full:SetShown(presence)
    p.sb:GetStatusBarTexture():SetAlpha(presence and 0 or 1)
    -- the game moves the fill itself; eased when the group asks (resSmooth, on by default)
    local I = Enum.StatusBarInterpolation
    local ease = s.resSmooth ~= false and I and I.ExponentialEaseOut or nil
    local win = (presence and 0 or e.pip) .. (ease and "e" or "")
    if p.win ~= win then
        local ok, err = pcall(button.SetApplicationBar, button, p.sb,
            { minApplications = presence and 0 or e.pip - 1, maxApplications = presence and 1 or e.pip,
              interpolation = ease })
        if ok then p.win = win elseif not K.Refused(err) then geterrorhandler()(err) else error(err) end
    end
    -- the count, once per bar: on the first segment, placed over the whole bar
    local count = e.pip == 1 and s.resShowCount ~= false
    p.stk:SetAlpha(count and 1 or 0)
    if count then
        local path = NS.Media.Fetch("font", s.font)
        local outline = s.outline ~= "" and s.outline or nil
        local size = NS.StackSize(s, "bars")
        if not p.stk:SetFont(path, size, outline) then p.stk:SetFont(STANDARD_TEXT_FONT, size, outline) end
        p.stk:ClearAllPoints()
        local cp = s.resCountPos or "RIGHT"
        if cp == "OUTRIGHT" then
            p.stk:SetPoint("LEFT", o.f, "RIGHT", 4, 0)
        elseif cp == "CENTER" then
            p.stk:SetPoint("CENTER", o.f, "CENTER", 0, 0)
        else
            p.stk:SetPoint("RIGHT", o.f, "RIGHT", -4, 0)
        end
    end
end

-- One slot of a box: made the first time, filter and look set again after. (T-506) The first time (a cold
-- AddAuraSlot, 1.5 ms or more inside Blizzard) is queued with the group adds (K.QueueSlot) unless `now`: ADDON_LOADED,
-- combat, a gate. Nothing reads a slot that is not there yet: StyleOverlays, Describe and the tint feed skip a missing
-- button / part (e.tint stays nil), and the add styles the slot itself (STYLE below / FirstStyle).
local function ApplySlot(box, kind, i, e, now)
    if not now and i > box.made[kind] and not box.gate and K.QueueSlot(box, kind, i) then return end
    local f = box.frame
    local key = OverlayKey(kind, box.unit, i)
    local ok, err = pcall(function()
        local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
        local ck = box.gate and "gate" or "overlay"
        if i > box.made[kind] then
            if kind == "full" then K.cfgOf[key] = e.cfg end
            box.frames[kind][i] = f:AddAuraSlot(key, FilterString(e), {
                candidateFilters = Filters(e),
                initializeFrame = function(button) INIT[kind](button, box, key, e) end,
            })
            box.made[kind] = i
            ColdNote(ck, "add", t0, kb0)
        else
            f:SetAuraSlotFilterString(key, FilterString(e))
            f:SetAuraSlotCandidateFilters(key, Filters(e))
            f:SetAuraSlotEnabled(key, true)
            ColdNote(ck, "set", t0, kb0)
        end
        local button, p = box.frames[kind][i], box.parts[key]
        if button and p then
            if K.Locked() then K.ovlStyle = true else STYLE[kind](button, p, e) end
        end
    end)
    if not ok then
        if K.Refused(err) then K.ovlStyle = true else geterrorhandler()(err) end
    end
end

-- (T-506) a queued slot add, run by the stage runner out of combat (or in PLAYER_REGEN_DISABLED, before the
-- lockdown). Reads the entry as it is NOW; a slot no list wants any more is not added (a later list queues it again).
local slotRetry = false
function K.RunSlotJob(job)
    local box, kind, i = job.h, job.kind, job.i
    box.pend = math.max(0, (box.pend or 1) - 1)
    if box.slotQ then box.slotQ[kind .. "#" .. i] = nil end
    local list = box.entries[kind]
    local e = list and list[i]
    local ran = false
    if e then
        local made = box.made[kind]
        if i == made + 1 then
            ApplySlot(box, kind, i, e, true)
            ran = box.made[kind] >= i
            if ran then
                K.stage.slotRun = K.stage.slotRun + 1
                K.stage.ovlRan = true
            end
        elseif i > made + 1 and not slotRetry then
            -- an earlier add of this kind failed: ask for the overlays again in a moment
            slotRetry = true
            C_Timer.After(1, function()
                slotRetry = false
                if K.ovlLast and not InCombatLockdown() then K.ApplyOverlays(K.ovlLast) end
            end)
        end
    end
    if box.pend == 0 then Refetch(box) end
    return ran
end

-- Slots from `from` on are not used now (they can't be removed: disabled).
local function DisableSlots(box, kind, from)
    for i = from, box.made[kind] do
        local key = OverlayKey(kind, box.unit, i)
        if kind == "full" then K.cfgOf[key] = nil end
        if kind == "buffswipe" then
            -- a slot that is off follows no icon any more
            local p = box.parts[key]
            if p and p.icon then K.UnmirrorIcon(p.icon) end
        elseif kind == "powertint" or kind == "salvo" then
            -- ... and a tint slot that is off is fed by no bar (T-203; the Salvo bar's slot too)
            local p = box.parts[key]
            if p then
                if p.entry and p.entry.tint == p then p.entry.tint = nil end
                p.entry = nil
            end
        end
        pcall(box.frame.SetAuraSlotEnabled, box.frame, key, false)
    end
end

----------------------------------------------------------------------------
-- Swap-only glows: a glow that shows while an aura is up AND the game shows a
-- replacement for the bar's spell (bar.replaced, Cooldowns.lua). The game
-- decides the aura half and addon code can't touch aura buttons in combat, so
-- the glow's slot sits in an aura container of its own whose parent is a
-- plain frame of ours, the gate: SetAlpha on that frame (never Show / Hide, a
-- move or a reparent) is the only thing done in combat. A gate is made once
-- and reused for whichever bar needs one (per unit: K.gates[unit][i]); spare
-- ones keep alpha 0 and a disabled slot.
----------------------------------------------------------------------------
K.gates = { player = {}, target = {} }
local gateFrames = {}          -- "unit#i" -> the plain frame (kept if its container failed)

local function GateBox(unit, i)
    local box = K.gates[unit][i]
    if box then return box end
    local name = unit .. "_" .. i
    local g = gateFrames[name]
    if not g then
        local okG, frame = pcall(CreateFrame, "Frame", "MyAuraBars_SwapGate_" .. name, UIParent)
        if not okG or not frame then return nil end
        g = frame
        g:SetSize(1, 1)
        g:SetPoint("CENTER")
        g:SetAlpha(0)
        gateFrames[name] = g
    end
    local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
    local ok, f = pcall(CreateFrame, "AuraContainer", "MyAuraBars_SwapGateBox_" .. name, g, "CustomAuraContainerTemplate")
    ColdNote("gate", "create", t0, kb0)
    if not ok or not f or type(f.AddAuraSlot) ~= "function" then return nil end
    f:SetUnit(unit)
    if K.perfOff and not InCombatLockdown() then f:Hide() end   -- (T-422)
    f:SetSize(1, 1)
    f:SetPoint("CENTER")
    box = { frame = f, gate = g, unit = unit, made = { glow = 0 }, frames = { glow = {} }, parts = {},
        entries = { glow = {} }, alpha = 0 }
    K.gates[unit][i] = box
    return box
end

-- The gate follows the bar's replaced flag: SetAlpha only.
function K.GateBar(bar)
    if K.perfOff then return end    -- (T-422)
    local box = bar.swapGate
    if not box then return end
    local want = bar.replaced == true and 1 or 0
    if box.alpha == want then return end
    if pcall(box.gate.SetAlpha, box.gate, want) then box.alpha = want end
end

-- /mab debug: which gate a bar has and how open it is
function K.DescribeGate(bar)
    local box = bar.swapGate
    if not box then return "none" end
    local ok, a = pcall(box.gate.GetAlpha, box.gate)
    return ("%s#%d alpha=%s"):format(box.unit, tostring(box.index or "?"), ok and tostring(a) or "?")
end

-- Every gate lets go of its bar and closes. Done first, before anything is
-- handed out again: the bar objects change order at every rebuild, so a gate
-- may only be cleared while no new assignment exists. SetAlpha and our own
-- fields only, so it is also fine in combat.
local function ReleaseGates()
    for _, unit in ipairs({ "player", "target" }) do
        for _, box in ipairs(K.gates[unit]) do
            if box.bar then box.bar.swapGate = nil end
            box.bar = nil
            if pcall(box.gate.SetAlpha, box.gate, 0) then box.alpha = 0 else box.alpha = nil end
        end
    end
end

-- gated: unit -> the swap-only glow entries. Returns whether a bar got a gate.
local function ApplyGates(gated)
    ReleaseGates()
    local assigned = false
    for _, unit in ipairs({ "player", "target" }) do
        local list = gated[unit] or {}
        for i, e in ipairs(list) do
            local box = GateBox(unit, i)
            if box then
                SetBoxShown(box, true)      -- (T-452) a gate with a bar is shown before its slot is set up
                box.index = i
                box.bar = e.bar
                e.bar.swapGate = box
                ApplySlot(box, "glow", 1, e)
                box.entries.glow = { e }
                Refetch(box)        -- (T-452)
                assigned = true
            end
        end
        -- the spare gates: slot off, nothing to style
        for i = #list + 1, #K.gates[unit] do
            local box = K.gates[unit][i]
            box.entries.glow = {}
            DisableSlots(box, "glow", 1)
            SetBoxShown(box, false)         -- (T-452) a spare gate holds nothing: hidden, its events off
        end
    end
    return assigned
end

-- entries: { { kind, bar = our Bar, unit = "player"|"target", ids, mine, cfg }, ... }
-- The buff colours of the class resources (T-203): entries { kind = "powertint", unit = "player",
-- ids = { spell }, mine = false, anchor, fills, color, prio, count } made by Resources.lua. They
-- join whatever the bars ask for (K.ovlLast) in the same overlay container.
K.tints = {}
K.ovlLast = nil
function K.SetTints(list)
    K.tints = list or {}
    if not K.Ready() then return end
    K.ApplyOverlays(K.ovlLast or {})
end

function K.ApplyOverlays(entries)
    if not K.Ready() then return end
    if InCombatLockdown() then
        -- the rebuild already gave the bar objects to other auras: the gates
        -- let go of theirs now and stay closed until the pass at combat end
        ReleaseGates()
        K.ovlPending = entries
        K.ovlLast = entries
        return
    end
    K.ovlPending = false
    K.ovlLast = entries
    if #K.tints > 0 then
        local merged = {}
        for _, e in ipairs(entries) do merged[#merged + 1] = e end
        for _, e in ipairs(K.tints) do merged[#merged + 1] = e end
        entries = merged
    end
    local lists = { player = {}, target = {} }
    local gated = { player = {}, target = {} }
    for _, unit in pairs({ "player", "target" }) do
        for _, k in ipairs(K.KINDS) do lists[unit][k] = {} end
    end
    for _, e in ipairs(entries) do
        local l = lists[e.unit] and lists[e.unit][e.kind]
        if l and #e.ids > 0 then
            -- swap-only: only on a cooldown bar; on any other source the flag is ignored
            local g = e.kind == "glow" and e.cfg and e.cfg.glowAura
            if g and g.swapOnly == true and e.cfg.source == "cooldown" then
                local gl = gated[e.unit]
                gl[#gl + 1] = e
            else
                l[#l + 1] = e
            end
        end
    end
    for unit, kinds in pairs(lists) do
        local any = false
        for _, l in pairs(kinds) do if #l > 0 then any = true end end
        local box = (any or K.ovl[unit]) and OverlayBox(unit)
        if box then
            if any then SetBoxShown(box, true) end      -- (T-452) shown before its slots are set up
            for _, kind in ipairs(K.KINDS) do
                local list = kinds[kind]
                for i, e in ipairs(list) do ApplySlot(box, kind, i, e) end
                DisableSlots(box, kind, #list + 1)
                box.entries[kind] = list
            end
            if not any then SetBoxShown(box, false) end -- nothing in it: hidden, its events off
            if (box.pend or 0) == 0 then Refetch(box) end   -- (T-506) with slot adds queued: after the last of them
        end
    end
    -- the gates last; the bars' own state is read again at once (a reused bar
    -- object may still hold another spell's flag)
    if ApplyGates(gated) and NS.Cooldowns and NS.Cooldowns.UpdateAll then
        NS.Cooldowns.UpdateAll()
    end
    -- fresh tint slots start empty: the resource bars feed them again at once (a pass that
    -- waited for the end of combat would otherwise leave them at 0 until the next power event)
    if #K.tints > 0 and K.onTintsApplied then pcall(K.onTintsApplied) end
end

-- every overlay container: the unit ones and the gated glows' own
local function EachOverlayBox()
    local list = {}
    for _, box in pairs(K.ovl) do list[#list + 1] = box end
    for _, unit in ipairs({ "player", "target" }) do
        for _, box in ipairs(K.gates[unit]) do list[#list + 1] = box end
    end
    return list
end

-- restyle (out of combat), e.g. after a style change
function K.StyleOverlays()
    if K.Locked() then
        K.ovlStyle = true
        return
    end
    K.ovlStyle = false
    for _, box in ipairs(EachOverlayBox()) do
        for _, kind in ipairs(K.KINDS) do
            for i, e in ipairs(box.entries[kind] or {}) do
                local key = OverlayKey(kind, box.unit, i)
                local button, p = box.frames[kind][i], box.parts[key]
                if button and p and not pcall(STYLE[kind], button, p, e) then K.ovlStyle = true end
            end
        end
    end
end

-- like the bars' containers, the target overlays follow target changes
local ovlEvents = CreateFrame("Frame")
ovlEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
ovlEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
function K.OnOverlayEvent(_, event)
    if K.perfOff then return end    -- (T-422)
    if event == "PLAYER_TARGET_CHANGED" then
        -- (T-452) a full template rebuild per container: only one that has something to show. The overlay
        -- box needs an enabled slot (SlotsIn, our own lists); a gate needs the bar it serves (box.bar).
        -- A box that gets its first slot / bar is configured then, which rebuilds it by itself.
        local box = K.ovl.target
        if box and SlotsIn(box) > 0 then pcall(box.frame.UpdateAllAuras, box.frame) end
        for _, gbox in ipairs(K.gates.target) do
            if gbox.bar then pcall(gbox.frame.UpdateAllAuras, gbox.frame) end
        end
    elseif K.ovlPending then
        K.ApplyOverlays(K.ovlPending)
    end
end
ovlEvents:SetScript("OnEvent", function(...) K.OnOverlayEvent(...) end)

----------------------------------------------------------------------------
-- (T-515) PRE-CREATED CONTAINERS. A cold container costs 0.2-1.0 ms to create (player 0.5, target 0.85-1.0,
-- measuring clone 0.55, overlay 0.2-0.3), about 1.0 ms of the 2.3-2.7 ms the login build spends in K.Apply, in the
-- tick the game counts. K.PreCreate makes the ones the saved setup of the spec the game reports now will need, in
-- ADDON_LOADED (out of combat; the game does not count that time), through the same K.Box / EnsureRowFrames /
-- OverlayBox the build uses: they are simply already there when K.Apply asks. Only the frames are made:
--   * no aura group is added and nothing is anchored to a container (a container gets its forbidden aspect at its first
--     AddAuraGroup, Blizzard_CustomAuraContainer.lua:325; the made < 1 rule of T-496 stays; the row frames' own helper
--     is a plain frame with DisableUntrustedLayoutScriptsTemplate, not anchored to anything here);
--   * every one is Hidden (holder.off) with no groups and no points of ours: K.Apply's Configure shows the ones it
--     fills (SetBoxShown, which also asks for the refetch) and hides the rest, as it does for any empty container.
-- The prediction reads the saved data only (rawget, never NS.SpecData, nothing created in it) and is a guess: a bar the
-- talents unload, a spec that turns out another one, or a group made later leaves a spare hidden container (about
-- 46 KB each) or one that K.Apply still has to create, exactly as before. In combat (an in-combat reload) nothing is
-- made here.
----------------------------------------------------------------------------
K.pre = { box = 0, clone = 0, ovl = 0, ms = 0, kb = 0 }
function K.PreCreate()
    local P = K.pre
    if InCombatLockdown() or NS.inAddonLoaded ~= true or K.perfOff then return 0 end
    local D = NS.Display
    local db = NS.db
    local specs = type(db) == "table" and rawget(db, "specs")
    local groups = type(db) == "table" and rawget(db, "groups")
    if type(specs) ~= "table" or type(groups) ~= "table" or not D or type(D.groups) ~= "table" then return 0 end
    -- (T-517) the spec D.PreMake chose (D.premadeSpec): the game's while its spec data is initialized, else the key the last
    -- build of this character ran with (NS.LastSpec). The game's own key at ADDON_LOADED of a fresh login is another
    -- spec's (91 for 93), so NS.SpecKey is never used here. Made only when that key is sure enough: the game's data is
    -- initialized, or it is the saved prediction; a first login (no saved spec) or a stale guess makes nothing and the
    -- build creates the containers as before.
    local key = D.premadeSpec
    P.spec = key
    if type(key) ~= "string" then P.skip = "no spec chosen by the pre-make" return 0 end
    if not NS.SpecInitialized() and key ~= (NS.LastSpec and NS.LastSpec()) then
        P.skip = "spec data not initialized and no saved last spec for this character"
        return 0
    end
    P.skip = nil
    local sd = rawget(specs, key)
    if type(sd) ~= "table" then P.skip = "no saved setup for spec " .. key return 0 end
    local order, bars = rawget(sd, "groupOrder"), rawget(sd, "bars")
    if type(order) ~= "table" or type(bars) ~= "table" then return 0 end
    if not K.Ready() then return 0 end
    local t0, kb0 = dps(), heapKB("count")
    -- what each premade group of the spec is expected to hold
    local want = {}
    for _, gid in ipairs(order) do
        local g = type(gid) == "string" and D.groups[gid] and rawget(groups, gid)
        if type(g) == "table" and not rawget(g, "disabled") and type(g.style) == "table" then
            want[gid] = { player = 0, target = 0, own = 0, s = g.style, g = g }
        end
    end
    local ovl = { player = false, target = false }
    local function Unit(u) return u == "target" and "target" or "player" end
    for _, cfg in ipairs(bars) do
        local gid = type(cfg) == "table" and rawget(cfg, "group")
        local w = gid and want[gid]
        if w and cfg.enabled then
            local src = cfg.source
            if w.s.display == "resources" then
                -- pip overlays (a charge spell's bar is fed by Cooldowns instead)
                if not (cfg.charges == true and src == "cooldown") then ovl[Unit(src)] = true end
            else
                if src == "player" or src == "target" then
                    if cfg.showMissing == true then ovl[src] = true else w[src] = w[src] + 1 end
                elseif src == "selfdebuff" then
                    w.player = w.player + 1
                elseif src == "cooldown" or src == "item" or src == "totem" then
                    w.own = w.own + 1
                end
                local sa = cfg.stackAura
                if type(sa) == "table" and type(sa.ids) == "table" and #sa.ids > 0 then ovl[Unit(sa.unit)] = true end
                local bs = cfg.buffSwipe
                if src == "cooldown" and type(bs) == "table" and type(bs.ids) == "table" and #bs.ids > 0 then
                    ovl[Unit(bs.unit)] = true
                end
                local ga = cfg.glowAura
                if type(ga) == "table" and type(ga.ids) == "table" and #ga.ids > 0 then ovl[Unit(ga.unit)] = true end
            end
        end
    end
    -- debuffs on me by kind: a player-container group per live group that asks for kinds
    for gid, w in pairs(want) do
        local t = w.g.selfDebuffs
        if type(t) == "table" and (t.boss == true or t.dispel == true or t.mine == true) and w.s.display ~= "resources" then
            w.player = w.player + 1
            w.kind = true
        end
    end
    local made = 0
    local function Count(kind, before)
        if before then return end
        P[kind] = P[kind] + 1
        made = made + 1
    end
    for gid, w in pairs(want) do
        for _, unit in ipairs(K.UNITS) do
            if w[unit] > 0 then
                local before = K.boxes[gid] and K.boxes[gid][unit]
                local box = K.Box(gid, unit)
                if box then
                    Count("box", before)
                    SetBoxShown(box, false)
                end
            end
        end
        -- a centred one-row group: the helper frame and a measuring container per unit that has entries (MakePlan)
        local s = w.s
        local per = math.max(1, s.perRow or 8)
        if s.display == "icons" and not NS.IconColumns(s) and s.growH == "CENTER" and not w.kind
            and w.own <= per and ((w.own > 0 and w.player + w.target > 0) or (w.player > 0 and w.target > 0)) then
            local fr0 = K.rowFrames[gid]
            local had = { player = fr0 and fr0.clone.player, target = fr0 and fr0.clone.target }
            if EnsureRowFrames(gid, { mode = "center", n = { player = w.player, target = w.target } }) then
                local fr = K.rowFrames[gid]
                for _, unit in ipairs(K.UNITS) do
                    local cl = fr and fr.clone[unit]
                    if cl then
                        Count("clone", had[unit])
                        SetBoxShown(cl, false)
                    end
                end
            end
        end
    end
    for _, unit in ipairs(K.UNITS) do
        if ovl[unit] then
            local before = K.ovl[unit]
            local box = OverlayBox(unit)
            if box then
                Count("ovl", before)
                SetBoxShown(box, false)
            end
        end
    end
    P.ms, P.kb = P.ms + (dps() - t0), P.kb + (heapKB("count") - kb0)
    return made
end

----------------------------------------------------------------------------
-- Measuring the containers' cost (T-422; /mab perf, Debug/Probe.lua)
----------------------------------------------------------------------------

-- (T-534) PerfCounts / PerfDisable moved to the diagnostics part (Debug/Report.lua): they read K.boxes, K.rowFrames,
-- K.ovl, K.gates and K.parts, all public fields.
