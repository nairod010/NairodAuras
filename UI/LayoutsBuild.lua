-- LayoutsBuild: the half of UI/Layouts.lua that builds and changes a setup (T-507).
-- Owner: Stylist (UI). Load: part Setup, after Core\Setup.lua.
-- Must not: write NairodCDMDB directly, load in combat (NS.EnsureSetup, out of combat only), or hold what runs at any time.
-- It holds: a new group (Place, MakeRaw, L.Make, L.Build), L.Replace, the cast bar's place (L.SetCast / L.UndoCast), the extra
-- resources (L.SizeExtras, L.SetResources / L.UndoResources) and the bars as wide as the icons (L.Fit,
-- L.Refit, L.Separate and their Undo). Moved as they were; they are added to the same NS.Layouts table.
-- This file is in the setup part (the .toc's #@module Setup: NairodCDM_Setup, LoadOnDemand), loaded
-- out of combat only by NS.EnsureSetup (Core.lua): before the options part, a style's apply / undo
-- (UI/Styles.lua Ready) and the watch's quiet build (Core/SetupWatch.lua). What runs at any time stays in
-- UI/Layouts.lua (core): the places (PosFor, SlotPos, the stack), L.Free and its scan at login, spec change
-- and the end of a fight, the stale check, L.Relay / UndoRelay, L.StackChanged and the cast bar's state.
-- The core's locals this half uses come through NS.Layouts.K (set at the end of UI/Layouts.lua).
local ADDON, NS = ...

local L = NS.Layouts
local K = L.K
local GroupHasAuras, CdmGroup, EXTRA, EXTRA_ORDER = K.GroupHasAuras, K.CdmGroup, K.EXTRA, K.EXTRA_ORDER
local PosFor, SlotPos, UtilityStyleSize = K.PosFor, K.SlotPos, K.UtilityStyleSize
local Plain, IsLaid, CastAuto, IsHang, IsFreeSpot, GCDAuto = K.Plain, K.IsLaid, K.CastAuto, K.IsHang, K.IsFreeSpot, K.GCDAuto
local AboveCastPos, BelowPos = K.AboveCastPos, K.BelowPos
local DropPendCast = K.DropPendCast

-- A new group's grow directions, icons per row and (Utility) size, then its place.
-- slot: the group was made from a style's slot (T-267): the grow directions and sizes are
-- already in its style, only the Utility step and the place are left.
local function Place(gid, key, tag, opts, slot)
    local g, st = NS.Group(gid), NS.StyleOf(gid)
    if slot then
        if slot.sizeRule == "utility" then UtilityStyleSize(st, tag, gid) end
        g.pos = SlotPos(slot, gid, key, tag) or PosFor(gid, key, tag, opts)
        return
    end
    if key == "bars" then
        st.grow = "UP"
    else
        st.iconFlow, st.growH = nil, "CENTER"
        if key == "buffs" then
            st.growV = "UP"
        else
            st.growV = "DOWN"
            st.perRow = 8
            if key == "utility" then UtilityStyleSize(st, tag, gid) end
        end
    end
    g.pos = PosFor(gid, key, tag, opts)
end

-- The place for a look (part 2 of the welcome window): opts.look is a
-- function(style, key, gid) or a table of style values, applied to each new
-- group's style AFTER its display is set and BEFORE Place works out its
-- position and the Utility size, so those follow the chosen look.
local function ApplyLook(style, key, gid, opts)
    local look = opts and opts.look
    if type(look) == "function" then
        look(style, key, gid)
    elseif type(look) == "table" then
        for k, v in pairs(look) do
            style[k] = type(v) == "table" and NS.CopyTable(v) or v
        end
    end
end

-- one group, no rebuild: the caller holds NS.holdRebuild and rebuilds
-- the last group of the spec shown that way (display: "bars" | "icons"): a new one starts with its look
-- (the extra resource groups are nobody's model)
local function LastOf(display, tag)
    local last
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local d = NS.StyleOf(gid).display
        if not L.IsExtraGroup(gid) and ((d == "icons" or d == "resources") and d or "bars") == display then last = gid end
    end
    return last
end

-- T-267: opts for Make / Build with the style the build starts from. opts.look (a look, as
-- today) wins and nothing changes. Else opts.style (a style table or a saved name) or, with
-- neither, the account's default style, but only once one was set (Styles.HasDefault); with none
-- set opts come back as they are and the build is the one of before styles.
-- Returns opts itself, or a copy with .style, .styleExplicit (the caller asked for it) and .slots
-- (role -> slot). An explicit style's cast place stands in for opts.castPlace / castGcd.
local function WithStyle(opts)
    if (opts and opts.look) or not NS.Styles then return opts end
    local S = NS.Styles
    local style, explicit = opts and opts.style, true
    if type(style) == "string" then style = S.Get(style) end
    -- (no style asked for and none set as the default: opts as they are, the build of before styles)
    if style == nil then
        if not S.HasDefault() then return opts end
        style, explicit = S.Default(), false
    end
    if not S.Valid(style) then return opts end
    local o = {}
    for k, v in pairs(opts or {}) do o[k] = v end
    o.style, o.styleExplicit, o.slots = style, explicit, S.SlotsByRole(style)
    if explicit and not o.castPlace and style.castPlace then o.castPlace, o.castGcd = style.castPlace, style.gcdOn end
    return o
end

local function MakeRaw(key, name, chosen, tag, opts)
    local display = key == "bars" and "bars" or "icons"
    local last = LastOf(display, tag)
    local added = 0
    -- T-267: a style's slot for this list (opts.slots, from WithStyle), when there is no look.
    -- A style the caller asked for (opts.style) always fills it; the default style (none asked
    -- for) only when no group of this display exists yet: after that the new group copies the
    -- last one, as before ("keep my own look").
    local slot = opts and opts.slots and opts.slots[key]
    if slot and opts.styleExplicit and slot.display ~= display then
        display, last = slot.display, LastOf(slot.display, tag)
    end
    if slot and not (opts.styleExplicit or last == nil) then slot = nil end
    -- (a group made from a slot starts from the plain defaults, never a copy)
    -- (true: the plain defaults when nothing is copied; this function styles the group itself)
    local id = NS.AddGroup(name, (not slot) and last or nil, tag, true)
    local style = NS.StyleOf(id)
    -- a group that starts from the defaults gets the sizes of the screen (a
    -- look, applied below, writes its own); one that copies another keeps that
    -- group's sizes: no scaling twice
    if last == nil or slot then NS.Scale.ScaleStyle(style) end
    if slot then last = nil end                  -- (no copy: none of the copy rules below)
    -- The Buffs group's icons are smaller than the main ones (Looks.lua BuffSize):
    -- from the defaults, or a copy of a main / hand-made icon group, they shrink
    -- once; a copy of a Buffs group keeps its size (never twice). A copy of a
    -- Utility group is a step too small: the Buffs size comes from the spec's
    -- Essential group, or (none) from the Utility size plus that step. A look
    -- applied below overwrites this with its own Buffs size.
    local from = last and NS.Group(last)
    local kind = from and from.cdmList
    if key == "buffs" then
        if kind == "utility" then
            local ess = CdmGroup("essential", tag)
            local es = ess and NS.StyleOf(ess)
            if es then
                local w = es.iconWidth or es.iconSize or 36
                local h = es.iconHeight or es.iconSize or 36
                NS.Scale.SetIconSize(style, NS.Scale.BuffSize(math.max(w, h)))
            else
                NS.Scale.FromUtility(style)
                NS.Scale.ToBuffs(style)
            end
        elseif last == nil or kind ~= "buffs" then
            NS.Scale.ToBuffs(style)
        end
    elseif key == "essential" or key == "utility" then
        -- and the other way: a main or Utility group that copies the Buffs group
        -- (the spec has only that one) takes the main size back, not the
        -- Buffs one (Utility then gets its own step from Place). A main group
        -- that copies a Utility group gets the step back (Utility copied is a
        -- step too small); so does a Utility group with no Essential to be
        -- sized from (Place takes the step off its own size)
        if kind == "buffs" then
            NS.Scale.FromBuffs(style)
        elseif kind == "utility" and (key == "essential" or not CdmGroup("essential", tag)) then
            NS.Scale.FromUtility(style)
        end
    end
    style.display = display
    -- icons count the way the game's own do (whole seconds, then 1:24) unless
    -- the group copied the style of the spec's last icon group: its choice stays
    if display == "icons" and last == nil then style.timeFormat = "mmss" end
    NS.Group(id).cdmList = key
    if slot then
        NS.Styles.WriteSlot(style, slot, NS.Scale.ScreenFactor())
        style.display = display
    else
        ApplyLook(style, key, id, opts)
    end
    Place(id, key, tag, opts, slot)
    for _, e in ipairs(chosen) do
        if not NS.HasPlainBar(e, tag) and NS.AddBar(e, key, id, tag, NS.HasBar(e, tag) and { again = true } or nil) then added = added + 1 end
    end
    return id, added
end

local function Rebuild()
    NS.Display.Rebuild()
    NS.Display.ApplyPositions()
end

-- The groups a build has just made (ids), given their default place again for the
-- stack as it is NOW, in LISTS order (what a group hangs from first). A build lays
-- them out while the resource bars are as they were; the picks of the window then
-- switch bars on or off (a bar that is off is no place to hang from: a group left on
-- it would be saved at the screen's edge). Only a group that is not a plain place yet:
-- the ones given, and any group a look has just laid out that Free has not made plain
-- yet (the groups of the spec that hang from a bar that has just gone). Those are made
-- plain places again by Free. opts: castPlace / castGcd, as for Build.
-- Returns how many were laid out again.
local IsPending, RefDead = K.IsPending, K.RefDead
function L.Replace(gids, tag, opts)
    if tostring(tag) ~= tostring(NS.SpecKey()) or type(gids) ~= "table" then return 0 end
    local want = {}
    for _, gid in ipairs(gids) do want[gid] = true end
    -- a cast bar of the player's own is not in the stack: what hangs above it hangs from
    -- the extras / resources, the same rule as Relay (WantPos)
    local cs = L.CastState()
    local ownCast = cs.castOn and cs.place == nil and not (opts and opts.castPlace)
    local n, again = 0, {}
    for _, d in ipairs(L.LISTS) do
        for _, gid in ipairs(NS.GroupIDs(tag)) do
            local g = NS.Group(gid)
            -- (a pending group that is not one of the given is taken only when what it
            -- hangs from has gone: Relay has laid out all the others)
            if g and g.cdmList == d.key and type(g.pos) == "table" and not IsLaid(g)
                and (want[gid] or (IsPending(g) and RefDead(g.pos.relTo))) then
                local o = opts
                if ownCast and (d.key == "buffs" or d.key == "bars") then o = { castPlace = "free" } end
                g.pos = PosFor(gid, d.key, tag, o)
                n = n + 1
                again[#again + 1] = gid
            end
        end
    end
    if #again > 0 then
        L.Free(again)
        -- (the frames follow the saved places now, not whenever the caller redraws)
        if NS.Display and NS.Display.ApplyPositions then
            local okA, errA = pcall(NS.Display.ApplyPositions)
            if not okA then NS.Error("layouts", errA) end
        end
    end
    return n
end

----------------------------------------------------------------------------
-- The cast bar's place and the GCD bar (the welcome window's second part)
----------------------------------------------------------------------------
-- Three places for the cast bar, one at a time:
--   "above"  the automatic place, one pixel above the top resource bar (as
--            always); made a plain place by L.Free once the look is on.
--   "below"  one pixel under the last Utility row (else the main icons, else the
--            lowest resource bar), hanging from it until L.Free makes it a plain
--            place too: castbars.cast.toFree is then the place it was given (a
--            table; true for "above") and castbars.cast.laid.point is "TOP"
--            (BOTTOM above), which is how a later look and the window tell the
--            two apart. The buffs and the tracked bars then hang from the top
--            resource bar (StackTop), nothing sits above it.
--   "free"   exactly the screen's centre, a place of its own (not laid: no look
--            or fit moves it). Never CENTER 0, -250: Castbars.lua CB.Init takes
--            that for the automatic place.
-- The GCD bar, with "above" only: castbars.gcd.enabled = true and pos =
-- { auto = true } (it follows the cast bar by itself: Castbars.lua CB.GCDPos; the
-- one agreed exception to "nothing stays anchored"), as wide as the cast bar and
-- Looks.GCDHeight (10 * k) high; a look keeps that height (Looks.lua). It is
-- switched off (enabled = false) by "below", "free" or a ticked-off box, but only
-- when it was the automatic one: a GCD bar with a place of its own is never
-- touched (L.CastState: gcdOwn). No new saved field: these are castbars' own.

local CAST_KEYS = { "enabled", "pos", "laid", "toFree" }
local GCD_KEYS = { "enabled", "pos", "width", "height" }

local function SaveKeys(t, keys)
    local s = { had = {}, vals = {} }
    for _, k in ipairs(keys) do
        local v = t[k]
        s.had[k] = v ~= nil
        -- (the table itself: SetCast puts new tables in, it never changes these; and the
        -- Undo of a look that set them first looks for exactly this table)
        s.vals[k] = v
    end
    return s
end

local function RestoreKeys(t, keys, s)
    for _, k in ipairs(keys) do
        -- not "had and value or nil": a saved false goes back as false
        if s.had[k] then
            t[k] = s.vals[k]
        else
            t[k] = nil
        end
    end
end

-- Puts the cast bar in a place and sets the GCD bar. Out of combat only.
--   place: "above" | "below" | "free", or nil to leave the cast bar where it is
--     (only the GCD bar then, and only when the cast bar is above the resources)
--   gcdOn: true | false, or nil to leave the GCD bar as it is (a "below" or
--     "free" place still switches an automatic one off)
-- Returns a record for L.UndoCast (the profile as it was, exactly), or nil.
-- Call it once the look is on (the sizes it works from are final); it asks for
-- the cast bar to be made a plain place (L.Free) by itself.
function L.SetCast(tag, place, gcdOn)
    local cb = NS.db and NS.db.castbars
    if not (cb and type(cb.cast) == "table" and type(cb.gcd) == "table") or InCombatLockdown() then return nil end
    local cast, g = cb.cast, cb.gcd
    local st = L.CastState()
    local rec = { db = NS.db, cast = SaveKeys(cast, CAST_KEYS), gcd = SaveKeys(g, GCD_KEYS) }
    if place ~= nil then
        rec.place = place                        -- the cast bar was set here (UndoCast leaves a place the player has set since)
        cast.enabled = true
        cast.laid, cast.toFree = nil, nil
        if place == "above" then
            -- the automatic place, or (extra resources) hanging from them
            local pos, hang = AboveCastPos(tag)
            cast.pos = pos
            if hang then cast.toFree = NS.CopyTable(pos) end
        elseif place == "below" then
            cast.pos = BelowPos(tag)
            cast.toFree = NS.CopyTable(cast.pos)
        else
            place = "free"
            cast.pos = { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0, y = 0 }
        end
    else
        place = st.place
    end
    if not st.gcdOwn then
        if place == "above" and gcdOn == true then
            g.enabled = true
            g.pos = { auto = true }
            if g.orientation == nil or g.orientation == "HORIZONTAL" then
                g.width = cast.width
                g.height = NS.Scale.GCDHeight()
            end
        elseif st.gcdAuto and (place ~= "above" or gcdOn == false) then
            g.enabled = false
        end
    end
    -- The stack above the resources has changed: the buffs and the tracked bars that
    -- the setup put there (and the player did not move) are laid out again, so
    -- nothing overlaps the cast bar or the GCD bar. They hang from the new top
    -- until L.Free makes them plain places again (the same pass as the cast bar).
    rec.relay = L.Relay(tag, { stack = true })
    -- draw it now, and make "above" / "below" a plain place once the layout has settled
    local function Try(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
    local gids = rec.relay and rec.relay.gids or nil
    if place == "above" or place == "below" or gids then
        L.Free(gids, { cast = place == "above" or place == "below" or (rec.relay and rec.relay.cast ~= nil) })
    end
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
    return rec
end

-- puts the cast bar and the GCD bar back as L.SetCast found them
function L.UndoCast(rec)
    if not rec or rec.db ~= NS.db then return end
    local cb = NS.db and NS.db.castbars
    if not (cb and cb.cast and cb.gcd) then return end
    L.UndoRelay(rec.relay)                       -- the groups laid out again, back to where they were
    -- the cast bar only while it is still where SetCast put it (the table, a plain
    -- place it was made, or the centre): a place the player has set since stays
    local cast = cb.cast
    local mine = false                     -- (rec.place nil: SetCast did not move it, nothing to put back)
    if rec.place == "free" then
        mine = IsFreeSpot(cast.pos)
    elseif rec.place == "above" then
        mine = CastAuto(cast) or IsLaid(cast) or (IsHang(cast) and cast.pos.point == "BOTTOM")
    elseif rec.place == "below" then
        mine = IsHang(cast) or IsLaid(cast)
    end
    if mine then RestoreKeys(cast, CAST_KEYS, rec.cast) end
    -- the GCD bar only while it still follows the cast bar (one the player placed is theirs)
    if GCDAuto(cb.gcd) then RestoreKeys(cb.gcd, GCD_KEYS, rec.gcd) end
    DropPendCast(cast)                           -- (T-507: the core's pendCast, UI/Layouts.lua)
    local function Try(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
end

----------------------------------------------------------------------------
-- Extra resources: stacks and time bars between the points and the cast bar
----------------------------------------------------------------------------
-- Top to bottom: buffs, GCD bar, cast bar, EXTRA RESOURCES (time bars, stack bars,
-- then Stagger / extra mana: those two are resource bars already), points, power,
-- main icons, Utility. The extra resources are two groups of the spec, marked by
-- cdmList (L.IsExtraGroup): "Resource stacks" (resStacks: one segment bar for each
-- stacking aura, as high as the class resource) and "Resource timers" (resTime:
-- one duration bar for each timed aura, as high as the power bar), both as wide as
-- the resource bars. Each hangs one pixel above what is under it (the stacks above
-- the top resource bar, the timers above the stacks) and is made a plain place by
-- L.Free like any group of a setup. What is above them (the cast bar "above", the
-- GCD bar, the Buffs and Tracked bars) hangs from the highest of them (ResTop,
-- StackTop); a cast bar "above" is then not the automatic place (that only knows
-- the resource bars) but hangs from them until it is freed (AboveCastPos).
-- A timer bar that is not running keeps its room: a group's box follows the bars it
-- has loaded, not the auras that are up, and a timer bar is made with
-- cfg.showMissing so that it is drawn (greyed) while the aura is missing.

-- the group of that kind in a spec, with or without bars
local function ExtraGroupOf(key, tag)
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        if g and g.cdmList == key then return gid end
    end
end

-- Height and width of the extra groups from the resource bars (the look has set
-- those): stacks the class resource's height, timers the power bar's, both its
-- width, one pixel between the bars of a group. Styles only.
function L.SizeExtras(tag)
    local res = NS.db and NS.db.resources
    if type(res) ~= "table" or type(res.power) ~= "table" or type(res.class) ~= "table" then return end
    if not (Plain(res.power.width) and Plain(res.power.height) and Plain(res.class.height)) then return end
    for _, key in ipairs(EXTRA_ORDER) do
        for _, gid in ipairs(NS.GroupIDs(tag)) do
            local g = NS.Group(gid)
            if g and g.cdmList == key and type(g.style) == "table" then
                local s = g.style
                s.width = res.power.width
                s.height = key == "resStacks" and res.class.height or res.power.height
                s.spacing = 1
            end
        end
    end
end

-- the style keys of the resource bars that a group made without a look copies
local RES_STYLE_KEYS = { "texture", "bgTexture", "bgColor", "border", "borderSize", "borderColor", "font", "outline" }

local function MakeExtraGroup(key, tag, opts)
    local info = EXTRA[key]
    local id = NS.AddGroup(info.name, nil, tag, true)       -- (true: the plain defaults, not the default style)
    local g, style = NS.Group(id), NS.StyleOf(id)
    NS.Scale.ScaleStyle(style)
    style.display = info.display
    style.grow = "UP"
    g.cdmList = key
    if opts and opts.look then
        ApplyLook(style, key, id, opts)
    else
        -- the look of the resource bars themselves
        local res = NS.db.resources
        for _, k in ipairs(RES_STYLE_KEYS) do
            if res[k] ~= nil and style[k] ~= nil then
                style[k] = type(res[k]) == "table" and NS.CopyTable(res[k]) or res[k]
            end
        end
    end
    return id
end

local CopyList, SameList = NS.CopyList, NS.SameTable

-- Sets the extra resources of the spec being played (out of combat). picks: a list of
-- { choice = an entry of Resources.Choices(), on = true | false }, only the rows the
-- player clicked (or a new player's defaults). A bar or points entry (kind "bar" /
-- "points") is switched on or off by Resources.SetBarOn; a stacks entry is one bar in
-- the spec's "Resource stacks" group, a time entry one in "Resource timers": a
-- group is made when its first bar comes and goes with its last one (only these two
-- groups ever go). Unticking removes the bar from these groups only: the same aura
-- as an icon in Buffs stays. opts.look: as for Build (a look's function or values).
-- Everything above the extra resources is laid out again for the new top (the cast
-- bar "above" included), once the layout has settled each is a plain place.
-- Returns a record for L.UndoResources, or nil (in combat, or not the spec being
-- played). Nothing in the profile changes until it is called.
function L.SetResources(tag, picks, opts)
    local R = NS.Resources
    if not (NS.db and R and R.SetBarOn and R.AddChoice and R.RemoveChoice and R.ChoiceIn) then return nil end
    if InCombatLockdown() or type(picks) ~= "table" then return nil end
    if tostring(tag) ~= tostring(NS.SpecKey()) then return nil end
    local spec = NS.SpecData(tag)
    local cb = NS.db.castbars
    local rec = { db = NS.db, tag = tag, bars = {}, made = {}, gone = {}, barList = CopyList(spec.bars),
        order = CopyList(spec.groupOrder), cast = cb and SaveKeys(cb.cast, CAST_KEYS) or nil }
    for _, key in ipairs(EXTRA_ORDER) do
        local gid = ExtraGroupOf(key, tag)
        if gid then rec.gone[gid] = NS.Group(gid) end   -- (kept for the Undo if the group goes)
    end
    local madeIds = {}
    NS.holdRebuild = true
    local ok, err = pcall(function()
        for _, p in ipairs(picks) do
            local c = p.choice
            if type(c) == "table" then
                if c.kind == "bar" or c.kind == "points" then
                    local r = R.SetBarOn(c.id, p.on == true, tag)
                    if r then rec.bars[#rec.bars + 1] = r end
                elseif c.kind == "stacks" or c.kind == "time" then
                    local key = c.kind == "stacks" and "resStacks" or "resTime"
                    local gid = ExtraGroupOf(key, tag)
                    if p.on == true then
                        if not gid then
                            gid = MakeExtraGroup(key, tag, opts)
                            madeIds[#madeIds + 1] = gid
                            rec.made[gid] = true
                        end
                        if not R.ChoiceIn(c, gid, tag) then
                            local cfg = R.AddChoice(c, gid, tag)
                            -- drawn (greyed) while the aura is missing
                            if type(cfg) == "table" and c.kind == "time" and cfg.showMissing == nil then
                                cfg.showMissing = true
                            end
                        end
                    elseif gid and R.ChoiceIn(c, gid, tag) then
                        R.RemoveChoice(c, gid, tag)
                    end
                end
            end
        end
        -- a group of these two with no bar left goes (never any other group)
        for _, key in ipairs(EXTRA_ORDER) do
            local gid = ExtraGroupOf(key, tag)
            if gid and not GroupHasAuras(gid, tag) then
                NS.RemoveGroup(gid, tag)
                rec.made[gid] = nil
            end
        end
    end)
    NS.holdRebuild = nil
    if not ok then
        geterrorhandler()(err)
        rec.barsAfter, rec.orderAfter = CopyList(spec.bars), CopyList(spec.groupOrder)
        L.UndoResources(rec)
        return nil
    end
    rec.barsAfter, rec.orderAfter = CopyList(spec.bars), CopyList(spec.groupOrder)
    -- the new groups: their sizes, then their places (bottom to top: the timers hang
    -- from the stacks), and marked to be made plain places like any group of a setup
    local newGids = {}
    for _, key in ipairs(EXTRA_ORDER) do
        local gid = ExtraGroupOf(key, tag)
        if gid and rec.made[gid] then
            L.SizeExtras(tag)
            NS.Group(gid).pos = PosFor(gid, key, tag, opts)
            newGids[#newGids + 1] = gid
        end
    end
    if #newGids > 0 then L.Free(newGids) end
    -- the cast bar "above" that is not a plain place yet (the automatic one, or one
    -- hanging from the extras of before) is pointed at the new top; a laid one is
    -- laid out again by Relay
    local castTouched = false
    local st = L.CastState()
    local cast = cb and cb.cast
    if cast and st.castOn and st.place == "above" and not IsLaid(cast) then
        local pos, hang = AboveCastPos(tag)
        if CastAuto(cast) and hang then
            cast.pos, cast.toFree, castTouched = pos, NS.CopyTable(pos), true
        elseif IsHang(cast) and cast.pos.point == "BOTTOM" then
            cast.pos, cast.toFree, castTouched = pos, hang and NS.CopyTable(pos) or true, true
        end
    end
    rec.relay = L.Relay(tag, { stack = true, resources = true })
    local gids = {}
    for _, gid in ipairs(newGids) do gids[#gids + 1] = gid end
    if rec.relay then for _, gid in ipairs(rec.relay.gids) do gids[#gids + 1] = gid end end
    rec.castTouched = castTouched or (rec.relay ~= nil and rec.relay.cast ~= nil)
    if #gids > 0 or rec.castTouched then
        L.Free(gids, { cast = rec.castTouched })
    end
    -- draw it all
    local function Try(fn) if fn then local okT, errT = pcall(fn) if not okT then NS.Error("layouts", errT) end end end
    Rebuild()
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
    return rec
end

-- puts back what L.SetResources did, except for a place the player has set since: the
-- groups laid out again (UndoRelay), the cast bar while it is still where the setup
-- put it, the resource bars switched on or off, and the bars and groups themselves
-- while nobody has added or removed one since
function L.UndoResources(rec)
    if not rec or rec.db ~= NS.db then return end
    local spec = NS.SpecData(rec.tag)
    L.UndoRelay(rec.relay)
    local cb = NS.db.castbars
    local cast = cb and cb.cast
    if cast and rec.castTouched and rec.cast then
        local mine = CastAuto(cast) or IsLaid(cast) or IsHang(cast)
        if mine then RestoreKeys(cast, CAST_KEYS, rec.cast) end
        DropPendCast(cast)                       -- (T-507: the core's pendCast, UI/Layouts.lua)
    end
    for i = #rec.bars, 1, -1 do
        if NS.Resources and NS.Resources.UndoBarOn then NS.Resources.UndoBarOn(rec.bars[i]) end
    end
    if rec.barsAfter and SameList(spec.bars, rec.barsAfter) and SameList(spec.groupOrder, rec.orderAfter) then
        NS.holdRebuild = true
        local list = spec.bars
        for i = #list, 1, -1 do list[i] = nil end
        for i, b in ipairs(rec.barList) do list[i] = b end
        local order = spec.groupOrder
        -- the groups this call made go; the ones it removed come back
        for gid in pairs(rec.made) do
            if NS.Group(gid) then NS.db.groups[gid] = nil end
        end
        for gid, g in pairs(rec.gone) do
            if not NS.Group(gid) then NS.db.groups[gid] = g end
        end
        for i = #order, 1, -1 do order[i] = nil end
        for i, gid in ipairs(rec.order) do order[i] = gid end
        NS.holdRebuild = nil
    end
    local function Try(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
    Rebuild()
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
end

----------------------------------------------------------------------------
-- Bars as wide as the icons
----------------------------------------------------------------------------
-- The resource bars, the cast bar and the GCD bar are shared by all specs, so
-- they cannot follow the icons of each one. A setup (the guide's build, and a
-- look picked afterwards) makes them as wide as the first row of the Essential
-- icons (NS.IconLayout with the icons the spec has now, in whole screen pixels),
-- and puts the class resource exactly one screen pixel above the power bar
-- whatever their heights are (a place worked out from the sizes, so nothing is
-- measured). In another spec the bars stay: the Essential icons are made as
-- wide as the bars instead, when that changes their size by 20 % or less.
-- Only what is still the setup's is touched: a width that is the default or the
-- one the setup gave, the class resource at its default place or the one the
-- setup gave (and the power bar at its default place). A width over FIT_MAX or
-- under FIT_MIN is left as it is (a row of two icons, or of 12 big ones, is not a
-- width for bars). FIT_MIN and FIT_MAX are for k = 1 and follow the screen
-- factor k (Looks.lua ScreenFactor): "Big & clear" at 62 px icons is a row of
-- about 510 and is fitted at k = 1.34, as its 382 are at k = 1.
--
-- Saved field (nil by default, so no migration; written only here):
--   NS.db.barFit = { w, spec, cls = { point, x, y }, k, def }  per profile: w the width
--     the setup gave the bars, spec the spec (tostring of its key) it was worked
--     out for, cls the place it gave the class resource, k the screen factor the
--     sizes were made with (nil: 1). A look picked later fits again only when
--     barFit exists: a profile made before this is not changed. A record with
--     another k than the screen has now is outdated: the sizes just picked win,
--     so the bars' width is worked out from this spec's main row again (only
--     bars still at the default or at w), and the icons are not pulled back to
--     the old width. def: true when w is only the default width times k (a first
--     build with no usable main row): the bars still at it are ours, but it is
--     no model for another spec's icons (no fit to it), and a spec with a real
--     main row takes the record over (def is nil again). nil otherwise.
--     extras: true once the fit has looked at the extra bars (CatchUpExtras). souls: true once
--     the Soul Fragments bar was caught up (CatchUpSouls). soulsFit: true once L.Fit has looked
--     at the Soul Fragments bar's width (a width set to the default by hand afterwards is the
--     player's: CatchUpSouls then leaves it and only lays the stack out). Every record L.Fit
--     makes keeps all three.

local FIT_MIN, FIT_MAX, FIT_CHANGE = 150, 420, 0.20
-- (the extra bars too, off or on: a bar that is off gets the stored width for the day it is switched on)
local BAR_KEYS = { { "resources", "power" }, { "resources", "class" }, { "castbars", "cast" }, { "castbars", "gcd" },
    { "resources", "mana" }, { "resources", "stagger" }, { "resources", "doomwinds" }, { "resources", "dominion" },
    { "resources", "souls" } }

-- the icons the game shows in a group (Render/Bars.lua: the aura is switched on
-- and its talent condition is met); the spec being played only: the talents of
-- another spec cannot be asked, so there every switched-on aura counts
local function CountIn(gid, tag)
    local n = 0
    local played = tostring(tag) == tostring(NS.SpecKey())
    for _, b in ipairs(NS.SpecData(tag).bars) do
        if NS.GroupOf(b, tag) == gid and b.enabled then
            local pass = true
            if played and NS.Talents and NS.Talents.Pass then
                local ok, p = pcall(NS.Talents.Pass, b)
                if ok then
                    pass = p ~= nil and p ~= false
                else
                    pass = true
                    NS.Error("layouts count talents", p)
                end
            end
            if pass then n = n + 1 end
        end
    end
    return n
end

-- The width of the first row of the spec's Essential icons in whole screen
-- pixels, with its group, style, icon count and layout; nil if there is none
-- (no group, no icons, or icons in a column).
local function EssentialRow(tag)
    local gid = CdmGroup("essential", tag)
    if not gid then return nil end
    local n = CountIn(gid, tag)
    if n < 1 then return nil end
    local s = NS.StyleOf(gid)
    local lay = NS.IconLayout(s, n, gid)
    if lay.col or not Plain(lay.W) then return nil end
    local px = NS.PixelSize(UIParent)
    return math.floor(lay.W / px + 0.5) * px, gid, s, n, lay
end

-- is a saved place exactly this point of the screen's centre?
local function AtPlace(p, point, x, y)
    return type(p) == "table" and (p.relTo == nil or p.relTo == "UIParent")
        and (p.relPoint == nil or p.relPoint == "CENTER") and (p.point or "CENTER") == point
        and (p.x or 0) == x and (p.y or 0) == y
end

-- the class resource one pixel above the power bar, when both are still where
-- they were set (not anchored, not moved): returns { t, old, new } or nil
-- onlyOverlap (a look that made the bars taller): only when the two would touch
-- or overlap at their default places (less than one pixel between them), and
-- only for a class resource still at its default place
local function StackClass(fit, onlyOverlap)
    local res = NS.db.resources
    local pw, cl = res.power, res.class
    if type(pw) ~= "table" or type(cl) ~= "table" or not NS.Resources then return nil end
    local dp, dc = NS.DEFAULTS.resources.power.pos, NS.DEFAULTS.resources.class.pos
    if not (pw.enabled and NS.Resources.SpecOn("power")) then return nil end
    if not AtPlace(pw.pos, dp.point or "CENTER", dp.x or 0, dp.y or 0) then return nil end
    local ours = AtPlace(cl.pos, dc.point or "CENTER", dc.x or 0, dc.y or 0)
        or (fit and type(fit.cls) == "table" and AtPlace(cl.pos, fit.cls.point, fit.cls.x, fit.cls.y))
    if not ours then return nil end
    -- the power bar's height in whole pixels, as Resources.lua Layout works it out
    local px, _, H = NS.SegmentRow(UIParent, pw.width or 240, pw.height or 14, 1, 1, res.border and res.borderSize or 0)
    if onlyOverlap then
        local _, _, Hc = NS.SegmentRow(UIParent, cl.width or 240, cl.height or 10, 1, 1, res.border and res.borderSize or 0)
        local gap = ((dc.y or 0) - (dp.y or 0)) - (H + Hc) / 2     -- the space between the two bars
        if gap >= px then return nil end
    end
    local new = { point = "BOTTOM", relTo = "UIParent", relPoint = "CENTER", x = dp.x or 0, y = (dp.y or 0) + H / 2 + px }
    if AtPlace(cl.pos, new.point, new.x, new.y) then return nil end
    local rec = { t = cl, old = cl.pos, new = new }
    cl.pos = new
    return rec
end

-- the Essential icons as wide as the bars (another spec than the one that set
-- them); the Utility icons stay 5 px smaller. nil when nothing changed.
local function FitIcons(tag, fit)
    local W, _, s, n, lay = EssentialRow(tag)
    if not W or W == fit.w then return end
    local inLine = math.min(lay.per, n)
    local iw = (fit.w + lay.gap) / inLine - lay.gap        -- the icon width that gives that row
    local k = iw / lay.iw
    if iw < 12 or math.abs(k - 1) > FIT_CHANGE then return end
    local px = NS.PixelSize(UIParent)
    local size = math.floor(math.max(lay.iw, lay.ih) * k / px + 0.5) * px
    local Lk = NS.Scale
    if not (Lk and Lk.SetIconSize and Lk.UtilitySize) then return end
    Lk.SetIconSize(s, size)
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        if g and g.cdmList == "utility" and g.style and g.style.display == "icons" then Lk.UtilitySize(g.style, s) end
    end
    return true
end

-- Works the shared bars out for the spec (out of combat). Returns a record for
-- L.UndoFit, or nil when nothing changed. The Essential icons' sizes it may change
-- are not in the record: the look's own undo puts those back.
-- first: a new player's build (the guide's): the bars are set from this spec
-- even if an older record from another one is left in the profile.
-- copied: the spec's sizes were copied from another spec ("Keep my own look"),
-- not picked now at this screen's factor: the record's own factor is the one
-- that holds (the bars stay, the icons fit, as with the same factor) and the
-- record keeps it.
function L.Fit(tag, first, copied)
    if not (NS.db and NS.db.resources and NS.db.castbars) or InCombatLockdown() then return nil end
    local fit = NS.db.barFit
    if type(fit) ~= "table" then fit = nil end
    local spec = tostring(tag)
    local rec = { db = NS.db, widths = {} }
    rec.cls = StackClass(fit)
    -- k: the screen factor now; a record made with another one is outdated (the
    -- sizes just picked win: this spec's main row decides, nothing is pulled back)
    local k = NS.Scale.ScreenFactor()
    if copied and fit then k = fit.k or 1 end
    local newK = k ~= 1 and k or nil
    local sameK = fit == nil or (fit.k or 1) == k
    -- newW / newSpec: the width the bars have after this and the spec it came from
    -- newDef: the width is only the default times k (no main row gave it)
    local newW, newSpec, newDef
    -- the record covers the extra bars once a fit has looked at them (see CatchUpExtras)
    local covered = fit ~= nil and fit.extras == true
    -- (the Soul Fragments bar's own mark, written by CatchUpSouls only after it laid the stack out for
    -- the bar on the Devourer spec: a fit keeps it, never sets it: the width fit of another spec
    -- does not move the cast bar, the GCD bar or the buffs for the new bar)
    local keepSouls = fit ~= nil and fit.souls == true
    -- (soulsFit: this fit looks at the Soul Fragments bar's width: see CatchUpSouls)
    local keepSoulsFit = fit ~= nil and fit.soulsFit == true
    local soulsLooked = false
    if fit and sameK and not first and not fit.def and fit.spec ~= nil and fit.spec ~= spec and Plain(fit.w) then
        -- (copied sizes keep the Utility step of the record's own factor)
        if copied then NS.Scale.UseStep(NS.Scale.UtilityStep(k)) end
        local okI, fitted = pcall(FitIcons, tag, fit)
        if copied then NS.Scale.UseStep(nil) end
        if not okI then geterrorhandler()(fitted) elseif fitted then rec.icons = true end
        newW, newSpec = fit.w, fit.spec
    else
        local W = EssentialRow(tag)
        if W and (W < FIT_MIN * k or W > FIT_MAX * k) then W = nil end
        local byDefault = false
        if W then
            newW, newSpec = W, spec
        elseif fit and sameK and Plain(fit.w) then
            newW, newSpec, newDef = fit.w, fit.spec, fit.def   -- no usable row here: the old width stays, from its own spec
        elseif fit and not sameK and not first then
            -- an outdated record and no usable row here: the record stays as it
            -- is (width, spec AND factor), so it still knows its bars, and the
            -- next spec with a row fits them
            newW, newSpec, newK, newDef = fit.w, fit.spec, fit.k, fit.def
        else
            newSpec = (fit and fit.spec) or spec
            if first and k ~= 1 then
                -- a new player's build with no usable main row: the bars at the
                -- default width get the default times k (they would look thin
                -- next to the scaled texts)
                byDefault = true
                newW, newSpec = NS.Scale.Scaled(NS.DEFAULTS.resources.power.width, k, "width"), spec
                newDef = true       -- a width from the default: never a model for icons (barFit.def)
            elseif fit and Plain(fit.w) then
                -- an older record (another factor), no usable row, factor 1 now:
                -- its width stays usable, with its own spec and factor, so the
                -- bars still at that width are still known
                newW, newSpec, newK, newDef = fit.w, fit.spec, fit.k, fit.def
            end
        end
        if W or byDefault then
            covered = true
            for _, bk in ipairs(BAR_KEYS) do
                -- (a section or a bar this version or profile doesn't have is skipped)
                local sect, dsect = NS.db[bk[1]], NS.DEFAULTS[bk[1]]
                local t = type(sect) == "table" and sect[bk[2]] or nil
                local def = type(dsect) == "table" and type(dsect[bk[2]]) == "table" and dsect[bk[2]].width or nil
                local want = def and (W or NS.Scale.Scaled(def, k, "width")) or nil
                if def and bk[2] == "souls" and type(t) == "table" and Plain(t.width) then soulsLooked = true end
                if def and type(t) == "table" and Plain(t.width) and t.width ~= want
                    and (t.width == def or (not byDefault and fit and fit.w and t.width == fit.w)) then
                    rec.widths[#rec.widths + 1] = { t = t, old = t.width, new = want }
                    t.width = want
                end
            end
            -- the extra resource groups are as wide as the bars (the same rule: only a
            -- width that is the default or the one the setup gave)
            local defW = NS.DEFAULTS.resources.power.width
            local wantW = W or NS.Scale.Scaled(defW, k, "width")
            for _, key in ipairs(EXTRA_ORDER) do
                for _, gid in ipairs(NS.GroupIDs(tag)) do
                    local g = NS.Group(gid)
                    local t = g and g.cdmList == key and g.style or nil
                    if type(t) == "table" and t.width ~= wantW
                        and (t.width == defW or (not byDefault and fit and fit.w and t.width == fit.w)) then
                        rec.widths[#rec.widths + 1] = { t = t, old = t.width, new = wantW }
                        t.width = wantW
                        rec.extras = true
                    end
                end
            end
        end
    end
    local same = fit and fit.w == newW and fit.spec == newSpec and fit.k == newK and fit.def == newDef
    -- (a fit that looked at the souls bar's width for the first time is a change of the record)
    local newMark = soulsLooked and not keepSoulsFit
    if not (rec.cls or rec.icons or #rec.widths > 0 or newMark) and (same or (not fit and newW == nil)) then return nil end
    rec.oldFit = fit
    local cls = rec.cls and { point = rec.cls.new.point, x = rec.cls.new.x, y = rec.cls.new.y } or (fit and fit.cls)
    rec.newFit = { w = newW, spec = newSpec, cls = cls, k = newK, def = newDef, extras = covered or nil,
        souls = keepSouls or nil, soulsFit = (keepSoulsFit or soulsLooked) or nil }
    NS.db.barFit = rec.newFit
    -- draw it now (a look's Apply draws again after this, which does no harm; the
    -- guide does not): the groups' sizes, then the bars, which the free places
    -- are measured from
    local function Try(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
    if (rec.icons or rec.extras) and NS.Display and NS.Display.built then Try(NS.Display.StyleAll) end
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
    return rec
end

-- A look picked after a setup fits again, but only for a profile that had one
-- (barFit); a profile made before this is left as it is.
function L.Refit(tag, copied)
    if NS.db and type(NS.db.barFit) == "table" then return L.Fit(tag, nil, copied) end
end

-- After a look made the bars taller: the class resource one pixel above the
-- power bar when the two would touch or overlap at their default places (a
-- profile without barFit gets no fit that does it). Nothing when they have
-- room, or when the player moved one of them. Returns a record for
-- L.UndoSeparate, or nil.
function L.Separate()
    if not (NS.db and NS.db.resources) or InCombatLockdown() then return nil end
    local rec = StackClass(nil, true)
    if rec then
        local Try = function(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
        if NS.Resources then Try(NS.Resources.Layout) end
    end
    return rec
end

function L.UndoSeparate(rec)
    if not rec or rec.t ~= (NS.db and NS.db.resources and NS.db.resources.class) then return end
    if AtPlace(rec.t.pos, rec.new.point, rec.new.x, rec.new.y) then rec.t.pos = rec.old end
end

-- puts back what L.Fit changed, except for what the player has set since
function L.UndoFit(rec)
    if not rec or rec.db ~= NS.db then return end
    for _, e in ipairs(rec.widths) do
        if e.t.width == e.new then e.t.width = e.old end
    end
    local c = rec.cls
    if c and AtPlace(c.t.pos, c.new.point, c.new.x, c.new.y) then c.t.pos = c.old end
    -- (the old record comes back with its own mark: a marked one stays marked, an unmarked
    -- one is caught up by the next scan, as if this setup had not been made)
    if NS.db.barFit == rec.newFit then NS.db.barFit = rec.oldFit end
end

-- One group from `chosen` (a list of entries), rebuilt and positioned.
-- Returns its id and the number of entries added; on an error it is reported
-- and nothing is returned (the group may be half made, as before). The group
-- is freed (see above) unless opts.noFree: then the caller frees it with
-- L.Free once the look is applied.
function L.Make(key, name, chosen, tag, opts)
    opts = WithStyle(opts)
    NS.holdRebuild = true
    local ok, gid, added = pcall(MakeRaw, key, name, chosen, tag, opts)
    NS.holdRebuild = nil
    if not ok then geterrorhandler()(gid) return end
    Rebuild()
    if not (opts and opts.noFree) then L.Free({ gid }) end
    return gid, added
end

-- Several lists in one go, always in build order (LISTS), each with the
-- entries not tracked yet. keys: a list of keys (nil: all four). One rebuild
-- at the end: where a group goes comes from the data (the groups made before
-- it, the resource bars' settings), never from a built frame.
-- With opts.barsAs = "icons" and a Buffs group in the spec already, the buffs
-- and tracked auras are added to THAT group (its style and place stay the
-- player's; it is not freed): joined = { { key, name, gid, added } }.
-- With opts.joinExisting = true (the welcome window passes it) this holds for
-- every list: when the spec already has the Manager's group for it
-- (CdmGroup(key, tag): made here, with at least one aura), the new entries
-- join it, whatever the display (bars too), and no second group is made.
-- Without it a list is joined only as in the first sentence; the rest make a
-- new group, as before (the "All four at once" button of the options page).
-- Returns { made = { { key, name, gid, added }, ... },
--           joined = { ... } as above (groups that took new entries, not made),
--           entries = total added (made and joined),
--           skipped = { { key, name, reason, why }, ... },
--           aborted = { key, name, why } or nil }
-- reason: "empty" (the Manager has nothing under it), "nothing new" (all
-- tracked already), "error" (why: the error). A list that can't be read
-- stops the build (aborted; the groups made before it stay).
-- T-267: the empty groups an explicit style asks for (its extraIcons / extraBars slots), once each
-- (g.styleSlot remembers the slot). Only when every list is built (no `keys`). Their ids go to
-- res.extras and, so that they are freed with the others, to res.gids by the caller.
local function MakeExtras(opts, tag, res)
    if not (opts and opts.styleExplicit and opts.style) then return end
    local have = {}
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        if g and g.styleSlot then have[g.styleSlot] = true end
    end
    res.extras = {}
    for _, slot in ipairs(opts.style.slots) do
        if (slot.role == "extraIcons" or slot.role == "extraBars") and slot.id and not have[slot.id]
            and not slot.noBuild then                -- (noBuild: a captured look for hand-made groups, T-278)
            local name = slot.role == "extraIcons" and "Extra icons" or "Extra bars"
            local id = NS.AddGroup(name, nil, tag, true)
            local style = NS.StyleOf(id)
            NS.Scale.ScaleStyle(style)
            NS.Styles.WriteSlot(style, slot, NS.Scale.ScreenFactor())
            style.display = slot.display
            local g = NS.Group(id)
            g.styleSlot = slot.id
            local pos = SlotPos(slot, id, slot.role, tag)
            if pos then g.pos = pos end
            res.extras[#res.extras + 1] = id
        end
    end
end

function L.Build(keys, tag, opts)
    opts = WithStyle(opts)
    if InCombatLockdown() then
        return { made = {}, joined = {}, entries = 0, skipped = {}, gids = {},
            aborted = { key = "", name = "", why = "in combat" } }
    end
    local want
    if keys then
        want = {}
        for _, k in ipairs(keys) do want[k] = true end
    end
    local res = { made = {}, joined = {}, entries = 0, skipped = {} }
    NS.holdRebuild = true
    local ok, err = pcall(function()
        -- barsAs "icons": the tracked bars are icons in the Buffs group (one
        -- group, so one row of icons), the "bars" list is not built on its own
        local asIcons = opts and opts.barsAs == "icons"
        local join = opts and opts.joinExisting == true
        for _, d in ipairs(L.LISTS) do
            local mine = not want or want[d.key]
            local lists = { d.key }
            if asIcons and d.key == "bars" then
                mine = false
            elseif asIcons and d.key == "buffs" then
                lists = {}
                if not want or want.buffs then lists[#lists + 1] = "buffs" end
                if not want or want.bars then lists[#lists + 1] = "bars" end
                mine = #lists > 0
            end
            if mine then
                local list = {}
                local why
                for _, k in ipairs(lists) do
                    local part
                    part, why = L.Entries(k)
                    if not part then
                        res.aborted = { key = d.key, name = d.name, why = why }
                        return
                    end
                    for _, e in ipairs(part) do list[#list + 1] = e end
                end
                local fresh = {}
                for _, e in ipairs(list) do if not NS.HasPlainBar(e, tag) then fresh[#fresh + 1] = e end end
                if #fresh == 0 then
                    res.skipped[#res.skipped + 1] = { key = d.key, name = d.name,
                        reason = #list == 0 and "empty" or "nothing new" }
                elseif (join or (asIcons and d.key == "buffs")) and CdmGroup(d.key, tag) then
                    -- the spec has the group for this list already: the new
                    -- auras join it (a second group would sit on top of it).
                    -- Its style and place are the player's: nothing is changed,
                    -- nothing freed.
                    local gid = CdmGroup(d.key, tag)
                    local joined, added = pcall(function()
                        local n = 0
                        for _, e in ipairs(fresh) do
                            if not NS.HasPlainBar(e, tag) and NS.AddBar(e, d.key, gid, tag, NS.HasBar(e, tag) and { again = true } or nil) then n = n + 1 end
                        end
                        return n
                    end)
                    if joined then
                        res.joined[#res.joined + 1] = { key = d.key, name = d.name, gid = gid, added = added }
                        res.entries = res.entries + added
                    else
                        NS.Error("layouts build join", added)
                        geterrorhandler()(added)
                        res.skipped[#res.skipped + 1] = { key = d.key, name = d.name, reason = "error", why = tostring(added) }
                    end
                else
                    local made, gid, added = pcall(MakeRaw, d.key, d.name, fresh, tag, opts)
                    if made then
                        res.made[#res.made + 1] = { key = d.key, name = d.name, gid = gid, added = added }
                        res.entries = res.entries + added
                    else
                        geterrorhandler()(gid)
                        res.skipped[#res.skipped + 1] = { key = d.key, name = d.name, reason = "error", why = tostring(gid) }
                    end
                end
            end
        end
        if not want then MakeExtras(opts, tag, res) end
    end)
    NS.holdRebuild = nil
    if not ok then geterrorhandler()(err) end
    res.gids = {}
    for _, m in ipairs(res.made) do res.gids[#res.gids + 1] = m.gid end
    for _, gid in ipairs(res.extras or {}) do res.gids[#res.gids + 1] = gid end
    if #res.made > 0 or #res.joined > 0 or (res.extras and #res.extras > 0) then
        Rebuild()
        if #res.made > 0 and not (opts and opts.noFree) then L.Free(res.gids) end
    end
    return res
end
