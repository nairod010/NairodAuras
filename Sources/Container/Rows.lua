-- Container rows: the plan of one shared row (own icons, buffs, debuffs side by side), its measuring containers and clones.
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Buttons.lua.
-- Must not: call protected API in combat, compare or do arithmetic on a secret value, set up a container in combat.
-- Split from Sources/Container.lua (T-594 plan, step 2): section F. Names from Base and Buttons are aliased at load;
-- QueueAdd (Stage.lua, loaded after this file) and applyN are reached as S.QueueAdd / S.applyN at run time, only in
-- ConfigureClone (out of combat).
local ADDON, NS = ...
local K = NS.Containers
local S = K.Shared

local ColdNote, dps, heapKB = S.ColdNote, S.dps, S.heapKB
local SetBoxShown, Refetch, MeasureKey = S.SetBoxShown, S.Refetch, S.MeasureKey
local ApplyFlow, Filter, GroupOptions, LayoutSig = S.ApplyFlow, S.Filter, S.GroupOptions, S.LayoutSig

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
        local ok, f = pcall(CreateFrame, "Frame", "NairodCDM_" .. gid .. "_RowStart", anchor,
            "DisableUntrustedLayoutScriptsTemplate")
        if not ok and not K.Refused(f) then NS.Error("row start frame", f) end    -- (T-638)
        if not ok or not f then return false, "row start frame: " .. tostring(f) end
        f:SetHeight(1)
        fr.helper = f
    end
    for _, unit in ipairs(K.UNITS) do
        if plan.n[unit] > 0 and not fr.clone[unit] then
            local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
            local ok, c = pcall(CreateFrame, "AuraContainer", "NairodCDM_" .. gid .. "_" .. unit .. "_Measure",
                anchor, "CustomAuraContainerTemplate")
            ColdNote("clone", "create", t0, kb0)
            if not ok and not K.Refused(c) then NS.Error("measuring container", c) end    -- (T-638)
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
-- cl.susp remembers the buttons done (weak keys); cl.nBtn / cl.nSusp are the counts /ncdm debug shows. A button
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
        local key = MeasureKey(i)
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
    cl.flowAt = S.applyN                                  -- (T-511)
    cl.lsig = cl.lsig or {}
    for i, cfg in ipairs(list) do
        local key = MeasureKey(i)
        local opts = GroupOptions(gid, unit, i, cfg)
        opts.initializeFrame = BareButton
        cl.lsig[i] = nil
        local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
        if i > cl.made then
            -- (T-493) queued for a later frame; the add, its layout signature, the suspend and the refetch follow it
            if not S.QueueAdd(cl, true, i, cfg) then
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
    for i = #list + 1, cl.made do f:SetAuraGroupEnabled(MeasureKey(i), false) end
    cl.used = #list
    if #list == 0 then SetBoxShown(cl, false) end       -- (T-452) a clone of a group with no centred plan sleeps hidden
    SuspendCloneButtons(cl)                             -- (T-472) after AddAuraGroup, before the refetch fills them
    if (cl.pend or 0) == 0 then Refetch(cl) end         -- (T-493) with adds queued: after the last of them
end

-- shared with the other Sources/Container files (they alias what they use at load)
S.PlanKey, S.GroupName, S.MakePlan, S.EnsureRowFrames = PlanKey, GroupName, MakePlan, EnsureRowFrames
S.BareButton, S.SuspendCloneButtons, S.ConfigureClone = BareButton, SuspendCloneButtons, ConfigureClone
