-- Container apply: K.Apply / K.StyleAll / K.Place / K.Refresh, the shared-row placing, RunPending and the event frame.
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Stage.lua.
-- Must not: set up or restyle a group in combat (it waits for the end), call protected API in combat, compare or do
-- arithmetic on a secret value.
-- Split from Sources/Container.lua (T-594 plan, step 2): section H2. The event frame ev is made here, so it is created
-- before ovlEvents (Sources/Container/Gates.lua, loaded after this file). flowFreshN is a local of this file, with K.Apply and
-- K.StyleAll. Names from the files above are aliased at load; S.applyN is the one shared number (incremented in K.Apply).
local ADDON, NS = ...
local K = NS.Containers
local S = K.Shared

local dps, MeasureKey = S.dps, S.MeasureKey
local WithKindGroups, BoxKey, EachBox = S.WithKindGroups, S.BoxKey, S.EachBox
local LateBuildBare, ButtonSig, LayoutSig, GroupOptions = S.LateBuildBare, S.ButtonSig, S.LayoutSig, S.GroupOptions
local ApplyFlow, Corner, GapV = S.ApplyFlow, S.Corner, S.GapV
local BeginPass, EndPass, Configure = S.BeginPass, S.EndPass, S.Configure
local PlanKey, GroupName, MakePlan, EnsureRowFrames = S.PlanKey, S.GroupName, S.MakePlan, S.EnsureRowFrames
local ConfigureClone = S.ConfigureClone
local StageCancel = S.StageCancel

-- (T-511) K.Apply configures every container (ApplyFlow: the container's own flow settings) and then ends with
-- K.StyleAll, which used to set the same flow again. S.applyN numbers the Apply (it lives in Buttons.lua, where Configure
-- reads it); a holder that got its flow in this Apply says so (holder.flowAt); the StyleAll at the end of that very Apply
-- (flowFreshN) skips the repeat: same style, same plan, same call, nothing in between. Every other StyleAll sets the flow as before.
local flowFreshN = 0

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
-- one row per kind, counted in NS.Error, shown by /ncdm debug. The layout of the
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
    -- (T-782) match width: the gap after the last own icon carries its share of the leftover pixels (the others sit in
    -- the aura cells, Buttons.lua K.RowGapExtra). Only when the own icons are the ones the plan counted. Plain numbers.
    if slot >= 1 and slot == plan.nOwn then ownW = ownW + K.RowGapExtra(s, plan, slot) end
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
    S.applyN = S.applyN + 1
    local AT = K.applyT
    local tA = dps()                                    -- (T-511) where the Apply's time goes (plain ms, /ncdm perf load)
    -- (T-648) containers nothing wants any more (another spec's groups, a group switched off, a unit with no entry)
    -- are emptied (every group disabled, the frame hidden) and handed to the free list first, so a group that wants
    -- one takes it instead of a new frame being made. Out of combat (checked above). A failure here is left to the
    -- configure loop below, which reports it as before.
    BeginPass()
    for _, box in ipairs(EachBox()) do
        local units = NS.IsLiveGroup(box.gid) and lists[box.gid]
        local list = units and units[box.unit] or {}
        if #list == 0 and pcall(Configure, box, list) then K.ReleaseBox(box) end
    end
    EndPass()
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
    flowFreshN = S.applyN         -- (T-511) the flow settings were just set by this Apply: StyleAll does not repeat them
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
                                local okL = pcall(cl.frame.SetAuraGroupLayout, cl.frame, MeasureKey(i), opts.layout)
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
                    local key = BoxKey(box, i)      -- (T-648) the creation group id
                    local cfg = K.cfgOf[key]
                    if cfg then
                        -- the group's layout only depends on its style: set again
                        -- only when that changed (or the last setting failed)
                        local lsig = LayoutSig(box.gid, i)
                        if not (lsig and box.lsig[key] == lsig) then
                            local okL = pcall(box.frame.SetAuraGroupLayout, box.frame, key, GroupOptions(box.gid, box.unit, i, cfg, box.kgid).layout)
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
-- so /ncdm perf start can time them (Debug/Probe.lua)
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

-- (T-534) the helpers the /ncdm debug printer (Debug/Report.lua, diagnostics part) needs; the printer only reads
K.dbg = { Key = BoxKey, EachBox = EachBox, GroupName = GroupName }
