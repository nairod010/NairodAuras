-- Container base: the module table NS.Containers (K), its shared table K.Shared (S), the cold-cost notes and "Debuffs on me".
-- Owner: Tracker (Sources). Load: core, after Render\Ants.xml.
-- Must not: call protected API in combat, compare or do arithmetic on a secret value, set up a container in combat.
-- Split from Sources/Container.lua (T-594 plan, step 1): sections A and B. This file makes K and is the only place that
-- assigns NS.Containers; S holds what the other Sources/Container files share (the other Sources/Container files).
local ADDON, NS = ...

local K = {}
NS.Containers = K
local S = {}
K.Shared = S

K.UNITS = { "player", "target" }          -- stacking order after our own bars
K.FILTER = { target = "HARMFUL", player = "HELPFUL" }
K.boxes = {}                               -- bar group id -> unit -> { frame, gid, unit, made, used }
K.parts = setmetatable({}, { __mode = "k" })   -- aura button -> our widgets
K.cfgOf = {}                               -- aura group key -> the bar config it shows
K.pending = false

-- (T-490 S0.3) What the template's containers cost to make and fill, for /ncdm perf load: per kind of container
-- ("player", "target" bar boxes, "clone" measuring boxes, "overlay" boxes, "gate" swap-gate boxes) and phase
-- ("create" the container, "add" an AddAuraGroup / AddAuraSlot of a new group, "set" the Set* calls that point an
-- existing group at a bar again): count, ms (debugprofilestop), KB of the Lua heap (collectgarbage("count"), all
-- addons: a rough figure, a GC step inside shows as a smaller number), and the worst single ms. The table is made
-- once and only added to when a container is built or configured (out of combat, never per frame): plain numbers.
-- "cold" is the first build after login or /reload ("create" and "add"), "warm" is "set" and later ones.
K.cold = {}
for _, kind in ipairs({ "player", "target", "clone", "overlay", "gate" }) do
    K.cold[kind] = {
        create = { n = 0, ms = 0, kb = 0, max = 0 }, add = { n = 0, ms = 0, kb = 0, max = 0 },
        set = { n = 0, ms = 0, kb = 0, max = 0 },
    }
end
local dps, heapKB = debugprofilestop, collectgarbage
local function ColdNote(kind, phase, t0, kb0)
    local r = K.cold[kind]
    r = r and r[phase]
    if not r then return end
    local ms = dps() - t0
    r.n = r.n + 1
    r.ms = r.ms + ms
    r.kb = r.kb + (heapKB("count") - kb0)
    if ms > r.max then r.max = ms end
end

-- One shared row (T-98): an icon group's own icons, buffs and debuffs stand in
-- ONE row. See "One shared row" below.
K.rows = {}         -- gid -> plan of a group laid out as one row (absent: one row per kind)
K.rowInfo = {}      -- gid -> the /ncdm debug line of the last decision
K.rowFrames = {}    -- gid -> { helper = frame, clone = { unit = measuring box } }
K.rowFailed = {}    -- gid -> why the game refused (the group keeps one row per kind)
K.lastLists = nil   -- the lists of the last K.Apply (to plan again after a style change)

----------------------------------------------------------------------------
-- "Debuffs on me" by kind (T-178)
-- A group shows whatever debuffs are on you that match the kinds it asks for,
-- chosen by the game's own category filters (no spell ID, so it works in combat
-- too). Saved on the group: g.selfDebuffs = { boss = bool, dispel = bool,
-- mine = bool, max = 1..K.SELF_MAX } (nil: off). One aura group per kind, each
-- told what the earlier kinds already take, so a debuff never shows twice.
-- Only fixed lists and booleans are involved: nothing is read from an aura.
----------------------------------------------------------------------------
K.SELF_KINDS = {
    { key = "boss",   label = "Boss debuffs",        tip = "Debuffs a boss or encounter puts on you." },
    { key = "dispel", label = "Dispellable debuffs", tip = "Magic, Curse, Poison and Disease debuffs." },
    { key = "mine",   label = "My own debuffs",      tip = "Debuffs you or your pet put on yourself." },
}
K.SELF_MAX = 12
K.SELF_DEFAULT_MAX = 6
local DISPEL = { Magic = true, Curse = true, Poison = true, Disease = true }
local kindCfgs = {}    -- gid .. kind -> the stand-in bar config of one kind's aura group

-- The group's saved kinds, normalised: { boss, dispel, mine, max } or nil when none is on.
function K.GetSelfDebuffs(gid)
    local g = NS.db and NS.db.groups and NS.db.groups[gid]
    local t = type(g) == "table" and g.selfDebuffs
    if type(t) ~= "table" then return nil end
    if not (t.boss == true or t.dispel == true or t.mine == true) then return nil end
    local max = tonumber(t.max) or K.SELF_DEFAULT_MAX
    return { boss = t.boss == true, dispel = t.dispel == true, mine = t.mine == true,
        max = math.max(1, math.min(K.SELF_MAX, math.floor(max))) }
end

-- Turn the kinds of a group on or off (t = nil or no kind on: off) and rebuild.
-- Settings only; the containers follow out of combat (K.Apply waits in combat).
function K.SetSelfDebuffs(gid, t)
    local g = NS.db and NS.db.groups and NS.db.groups[gid]
    if type(g) ~= "table" then return false end
    if type(t) == "table" and (t.boss or t.dispel or t.mine) then
        g.selfDebuffs = { boss = t.boss == true, dispel = t.dispel == true, mine = t.mine == true,
            max = math.max(1, math.min(K.SELF_MAX, math.floor(tonumber(t.max) or K.SELF_DEFAULT_MAX))) }
    else
        g.selfDebuffs = nil
    end
    if NS.Display and NS.Display.Rebuild then NS.Display.Rebuild() end
    return true
end

-- lists with the kind groups of every live icon / bar group added to its player
-- container. A new table each time (a kind group already in the old one is
-- dropped first), so it can be called again on its own result.
local function WithKindGroups(lists)
    local out = {}
    for gid, units in pairs(lists) do
        local keep = {}
        for _, cfg in ipairs(units.player or {}) do
            if not cfg.kindGroup then keep[#keep + 1] = cfg end
        end
        out[gid] = { player = keep, target = units.target or {} }
    end
    local groups = NS.db and NS.db.groups
    if type(groups) ~= "table" then return out end
    for gid, g in pairs(groups) do
        local t = type(g) == "table" and NS.IsLiveGroup(gid) and K.GetSelfDebuffs(gid)
        if t and NS.StyleOf(gid).display ~= "resources" then
            local u = out[gid] or { player = {}, target = {} }
            out[gid] = u
            for _, kind in ipairs(K.SELF_KINDS) do
                if t[kind.key] then
                    local id = gid .. kind.key
                    local cfg = kindCfgs[id] or {}
                    kindCfgs[id] = cfg
                    cfg.name, cfg.source, cfg.enabled = "Debuffs on me", "selfdebuff", true
                    cfg.group, cfg.kindGroup, cfg.max = gid, kind.key, t.max
                    cfg.kinds = { boss = t.boss, dispel = t.dispel, mine = t.mine }
                    u.player[#u.player + 1] = cfg
                end
            end
        end
    end
    return out
end

-- "group" means two things here: our bar groups (gid) and the container's
-- aura groups (one per bar, keyed by Key).
local function Key(gid, unit, i) return "ncdm_" .. gid .. "_" .. unit .. "_" .. i end
-- (T-655) the one place for the measuring containers' aura-group key (Rows, Stage, Apply)
local function MeasureKey(i) return "ncdm_measure_" .. i end

local function EachBox()
    local list, seen = {}, {}
    for _, gid in ipairs(NS.GroupIDs()) do
        for _, unit in ipairs(K.UNITS) do
            local box = K.boxes[gid] and K.boxes[gid][unit]
            if box then list[#list + 1] = box; seen[box] = true end
        end
    end
    -- boxes of other specs' (or deleted, or switched off) groups too, so they can be emptied
    for gid, units in pairs(K.boxes) do
        if not NS.IsLiveGroup(gid) then
            for _, box in pairs(units) do
                if not seen[box] then list[#list + 1] = box end
            end
        end
    end
    return list
end

-- (T-452) A container that holds nothing (no enabled aura group or slot: a group switched off, deleted, in
-- another spec or hidden by its load rule; a measuring container of a group with no centred plan; an
-- overlay or gate container with no slot in use) is hidden, not just made transparent: a hidden container
-- unregisters every event the template listens to (container.template-cost). It is shown again, before
-- its groups are set up, when it is wanted. Show / Hide only here, only on our own container frames,
-- only out of combat (every caller is out-of-combat code: K.Apply, K.ApplyOverlays; the check is kept
-- anyway), and never after the test switch (K.perfOff hid them for good). In combat a container that is
-- shown stays shown and only alpha moves, as before: a container with anything in it is never hidden,
-- so a group that can appear mid-fight (its own visibility rule, a proc) is registered all the time.
-- holder.off is our own plain flag: true while we have it hidden.
local function SetBoxShown(holder, want)
    if K.perfOff or InCombatLockdown() then return end
    local off = not want
    if (holder.off == true) == off then return end
    local f = holder.frame
    local wasOff = holder.off == true
    if pcall(want and f.Show or f.Hide, f) then
        holder.off = off or nil
        -- a container that slept had no events: it may hold stale auras, so the setup that follows ends
        -- with a full refetch (Refetch)
        if want and wasOff then holder.refetch = true end
    end
end

-- the end of a container's setup (out of combat): one full refetch after it came back from hidden
local function Refetch(holder)
    if not holder.refetch then return end
    holder.refetch = nil
    local f = holder.frame
    local ok, err = pcall(f.UpdateAllAuras, f)
    if not ok then NS.Error("container refetch", err) end
end

-- how many slots / groups of a container are enabled now (our own bookkeeping, plain numbers)
local function SlotsIn(box)
    local n = 0
    for _, list in pairs(box.entries) do n = n + #list end
    return n
end

-- Whether the game's custom aura container can be used at all: tested by
-- making the first one, not by looking for globals (those may live in
-- Blizzard's secure environment only).
function K.Ready()
    if K.ok ~= nil then return K.ok end
    local load = C_AddOns and C_AddOns.LoadAddOn
    if load then
        local okL, errL = pcall(load, "Blizzard_AuraContainer")     -- (T-638) once: K.ok is set below
        if not okL then NS.Error("container load", errL) end
    end
    if not (AnchorUtil and AnchorUtil.FlowDirection and Enum.StatusBarTimerDirection) then
        K.ok, K.why = false, "flow layout or timer direction enums missing"
        return false
    end
    -- (T-525) No test container any more. It made the FIRST group's target container whether or not that group had a
    -- target entry: an empty unit container (46 KB of heap and its frames) for the whole session in a setup whose
    -- first group only has player bars. The game's template is tested by the first container something needs
    -- instead: K.Box sets K.ok = false when CreateFrame or AddAuraGroup is refused, and K.Apply, which makes its boxes
    -- before anything is routed to them, then returns false so the bars fall back to direct lookups, as before.
    K.ok = true
    return true
end

-- (T-648) Empty unit containers are kept for the next group that wants one, not left under their group id for good:
-- K.freeBoxes[unit] is a list of boxes with no aura group in use (every group disabled, the frame hidden). A box
-- keeps the group id it was made for (box.kgid): the aura-group keys, the K.parts keys and K.cfgOf are built from
-- it (BoxKey), so the game never sees one key twice; box.gid is the group it serves now (styles, anchors).
K.freeBoxes = {}

-- the aura-group key of a unit box's i-th group (always the creation group id)
local function BoxKey(box, i) return Key(box.kgid or box.gid, box.unit, i) end

-- Out of combat only, only a box nothing wants (no group in use, no add queued): out of K.boxes into the free list.
-- Its groups were set to disabled by Configure; nothing is read from the game.
function K.ReleaseBox(box)
    if InCombatLockdown() or K.perfOff then return false end
    if box.used ~= 0 or (box.pend or 0) ~= 0 then return false end
    local units = K.boxes[box.gid]
    if not units or units[box.unit] ~= box then return false end
    units[box.unit] = nil
    for i = 1, box.made or 0 do K.keyGid[BoxKey(box, i)] = nil end      -- no owner until the next Configure
    local free = K.freeBoxes[box.unit]
    if not free then free = {}; K.freeBoxes[box.unit] = free end
    free[#free + 1] = box
    return true
end

-- A released box for a group that now wants one: new owner, new parent, no anchors (a fresh container has none
-- either; K.Place sets them), and what was cached for the old owner forgotten. The buttons it already made follow
-- the new group (their style reads p.gid). Out of combat only (the caller checks).
-- Returns false when the game refuses the move (the box then stays free, under its old parent, and the caller makes
-- a new frame); a refusal that K.Refused recognises is not reported, anything else is.
local function AdoptBox(box, gid)
    local f = box.frame
    local okA, errA = pcall(f.ClearAllPoints, f)
    local okP, errP = false, nil
    if okA then okP, errP = pcall(f.SetParent, f, NS.Display.Group(gid).anchor) end
    if not (okA and okP) then
        local err = okA and errP or errA
        if not K.Refused(err) then NS.Error("container adopt", err) end
        return false
    end
    box.gid = gid
    box.lsig, box.flowAt = nil, nil
    for i = 1, box.made or 0 do
        local key = BoxKey(box, i)
        local okC, count = pcall(f.GetAuraGroupFrameCount, f, key)
        if okC and type(count) == "number" then
            for n = 1, count do
                local okB, button = pcall(f.GetAuraGroupFrame, f, key, n)
                if okB and button then
                    local p = K.parts[button]
                    if p then p.gid = gid end
                    local bare = K.bare and K.bare[button]
                    if bare then bare.gid = gid end
                end
            end
        end
    end
    return true
end

-- Each container has its own key id (kgid), never shared by two boxes of a unit: it is the group id the box was made
-- for when that id is free, else that id plus "r" and a number. K.kgidTaken[unit][kgid] = true for every box made.
K.kgidTaken = {}
local kgidN = 0
local function NewKgid(gid, unit)
    local taken = K.kgidTaken[unit]
    if not taken then taken = {}; K.kgidTaken[unit] = taken end
    local kgid = gid
    while taken[kgid] do
        kgidN = kgidN + 1
        kgid = gid .. "r" .. kgidN
    end
    taken[kgid] = true
    return kgid
end

function K.Box(gid, unit)
    K.boxes[gid] = K.boxes[gid] or {}
    local box = K.boxes[gid][unit]
    if box then return box end
    local free = K.freeBoxes[unit]
    if free and #free > 0 and not InCombatLockdown() and not K.perfOff then
        -- the box this group had before first (its keys already carry the group's own id), else the last one freed
        local at = #free
        for i = #free, 1, -1 do
            if free[i].kgid == gid then at = i; break end
        end
        box = table.remove(free, at)
        if AdoptBox(box, gid) then
            K.boxes[gid][unit] = box
            return box
        end
        free[#free + 1] = box       -- refused: it stays free, a new frame is made
    end
    local kgid = NewKgid(gid, unit)
    local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
    local ok, f = pcall(CreateFrame, "AuraContainer", "NairodCDM_" .. kgid .. "_" .. unit .. "_Auras",
        NS.Display.Group(gid).anchor, "CustomAuraContainerTemplate")
    ColdNote(unit, "create", t0, kb0)
    if not ok or not f or type(f.AddAuraGroup) ~= "function" then
        if not ok and not K.Refused(f) then NS.Error("container create", f) end    -- (T-638) once: K.ok = false stops Apply
        K.ok = false
        K.why = ok and "container has no AddAuraGroup" or tostring(f)
        K.kgidTaken[unit][kgid] = nil
        return nil
    end
    f:SetUnit(unit)
    if K.perfOff and not InCombatLockdown() then f:Hide() end   -- (T-422) made after the test switch: hidden too
    box = { frame = f, gid = gid, kgid = kgid, unit = unit, made = 0, used = 0 }
    K.boxes[gid][unit] = box
    return box
end

-- shared with the other Sources/Container files (they alias what they use at load; this file loads first)
S.ColdNote, S.dps, S.heapKB = ColdNote, dps, heapKB
S.DISPEL, S.WithKindGroups = DISPEL, WithKindGroups
S.Key, S.EachBox, S.SetBoxShown, S.Refetch, S.SlotsIn = Key, EachBox, SetBoxShown, Refetch, SlotsIn
S.BoxKey, S.MeasureKey = BoxKey, MeasureKey
