-- Container pre-create: K.PreCreate makes the containers the saved setup will need, hidden, at ADDON_LOADED.
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Gates.lua.
-- Must not: create a container in combat (it makes nothing there), add an aura group, anchor a container, read aura data.
-- Split from Sources/Container.lua (T-594 plan, step 3): section L. Names from Base, Rows and Overlays are aliased at load.
local ADDON, NS = ...
local K = NS.Containers
local S = K.Shared

local dps, heapKB, SetBoxShown = S.dps, S.heapKB, S.SetBoxShown
local EnsureRowFrames = S.EnsureRowFrames
local OverlayBox = S.OverlayBox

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
-- Measuring the containers' cost (T-422; /ncdm perf, Debug/Probe.lua)
----------------------------------------------------------------------------

-- (T-534) PerfCounts / PerfDisable moved to the diagnostics part (Debug/Report.lua): they read K.boxes, K.rowFrames,
-- K.ovl, K.gates and K.parts, all public fields.
