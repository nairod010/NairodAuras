-- Layouts: the default layout built from the Cooldown Manager's lists. Shared
-- by the Add an aura page and the welcome window. It knows nothing of the
-- options window (no selection, no messages, no refresh): the caller does
-- those with what these functions return.
--   NS.Layouts.LISTS             { { key, name }, ... } in build order
--   NS.Layouts.Entries(key)      the list the Manager has (and where it comes
--                                from), or nil and the reason
--   NS.Layouts.Make(key, name, chosen, tag, opts)  one group; returns its id
--                                and how many entries it got (nil on error)
--   NS.Layouts.Build(keys, tag, opts)  several lists in one go (see below)
--   NS.Layouts.Free(gids, { cast = bool })  make groups (and the cast bar) plain
--                                screen positions once the layout has settled
--   NS.Layouts.Relay(tag) / UndoRelay(rec)  a new look: lay out again the groups
--                                still where a setup put them (see "Free positions")
--   NS.Layouts.Fit(tag) / Refit(tag) / UndoFit(rec)  the shared bars as wide as
--                                the Essential row, the class resource a pixel
--                                above the power bar (see "Bars as wide as the icons")
-- tag is the spec to build in. opts.look: see ApplyLook. opts.noFree: the
-- caller frees the new groups itself (the welcome window, after its look).
-- opts.barsAs = "icons": the "Tracked bars" list is built as icons, into the one
-- "Buffs" group (see Build). opts.joinExisting: new entries join the spec's
-- existing group of each list instead of making a second one (see Build).
local ADDON, NS = ...

local L = {}
NS.Layouts = L

-- The order matters: Utility is sized from Essential and anchored under it,
-- and the tracked bars sit next to the buffs.
L.LISTS = {
    { key = "essential", name = "Essential cooldowns" },
    { key = "utility", name = "Utility cooldowns" },
    { key = "buffs", name = "Buffs" },
    { key = "bars", name = "Tracked bars" },
}

-- what the Manager has under that heading for your talents now (whether or
-- not it's turned on): list, source  -  or nil, reason
function L.Entries(key) return NS.Catalog.Available(key) end

-- does the group hold an aura for this spec?
local function GroupHasAuras(gid, tag)
    for _, b in ipairs(NS.SpecData(tag).bars) do
        if NS.GroupOf(b, tag) == gid then return true end
    end
    return false
end

-- Groups made here remember their list (group.cdmList) to find each other. A
-- group with no aura in it is not returned (it is invisible, so a new group
-- would be placed against nothing); it is not removed either: it is the
-- player's. Groups made earlier in the same build always have auras: MakeRaw
-- only runs for a list with something to add, and adds it right after Place.
local function CdmGroup(key, tag)
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        if g and g.cdmList == key and GroupHasAuras(gid, tag) then return gid end
    end
end
L.CdmGroup = CdmGroup                            -- the guide asks the same question

-- The default layout: the icon groups centred under your resource bars
-- (Essential, then Utility, then Buffs, each under the one before), and the
-- Tracked Bars group growing up from the top right of the resources.
-- Top to bottom:
--   Tracked bars (60 px left of the buffs)   Buffs (icons smaller: Looks.lua BuffSize)
--                                            cast bar
--                                            resource bars
--                                            Essential (8 a row)
--                                            Utility (8 a row, icons 5 px smaller)
-- Where the default layout puts a group: only the position (a new table), no
-- style. Place uses it; Relay uses it alone, so that a new look never undoes
-- the player's style changes.
local function PosFor(gid, key, tag)
    local px = NS.PixelSize(UIParent)
    local top, bottom = NS.Resources.Stack()
    -- what sits right above the resources: the cast bar when it's on
    local overRes = NS.db.castbars.cast.enabled and "group:res:cast" or top
    if key == "bars" then
        local buffs = CdmGroup("buffs", tag)
        if buffs and buffs ~= gid then
            return { point = "BOTTOMRIGHT", relTo = "group:" .. buffs, relPoint = "BOTTOMLEFT", x = -60, y = 0, box = true }
        elseif overRes then
            return { point = "BOTTOMRIGHT", relTo = overRes, relPoint = "TOPLEFT", x = -60, y = px, box = true }
        end
        return { point = "BOTTOMRIGHT", relTo = "UIParent", relPoint = "CENTER", x = -60, y = -150, box = true }
    end
    if key == "buffs" then
        -- above the cast bar (else the resources); more rows go up
        return overRes and { point = "BOTTOM", relTo = overRes, relPoint = "TOP", x = 0, y = px, box = true }
            or { point = "BOTTOM", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -150, box = true }
    end
    local above = key == "utility" and CdmGroup("essential", tag) or nil
    local rel = (above and above ~= gid and ("group:" .. above)) or bottom
    return rel and { point = "TOP", relTo = rel, relPoint = "BOTTOM", x = 0, y = -px, box = true }
        or { point = "TOP", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -230, box = true }
end

-- A new group's grow directions, icons per row and (Utility) size, then its place.
local function Place(gid, key, tag)
    local g, st = NS.Group(gid), NS.StyleOf(gid)
    if key == "bars" then
        st.grow = "UP"
    else
        st.iconFlow, st.growH = nil, "CENTER"
        if key == "buffs" then
            st.growV = "UP"
        else
            st.growV = "DOWN"
            st.perRow = 8
            if key == "utility" then
                local above = CdmGroup("essential", tag)
                -- a step smaller than the Essential icons (or than its own
                -- size): 5 px at k = 1, round(5 * k) on a big screen (Looks.lua)
                local step = NS.Looks.UtilityStep()
                local ref = above and NS.StyleOf(above) or st
                local w = (ref.iconWidth or ref.iconSize or 36)
                local h = (ref.iconHeight or ref.iconSize or 36)
                if ref.iconWidth == nil and ref.iconHeight == nil then
                    st.iconSize, st.iconWidth, st.iconHeight = math.max(12, w - step), nil, nil
                else
                    st.iconWidth, st.iconHeight = math.max(12, w - step), math.max(12, h - step)
                end
            end
        end
    end
    g.pos = PosFor(gid, key, tag)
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
local function MakeRaw(key, name, chosen, tag, opts)
    local display = key == "bars" and "bars" or "icons"
    -- the last group shown that way: the new one starts with its look
    local last
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local d = NS.StyleOf(gid).display
        if ((d == "icons" or d == "resources") and d or "bars") == display then last = gid end
    end
    local added = 0
    local id = NS.AddGroup(name, last, tag)
    local style = NS.StyleOf(id)
    -- a group that starts from the defaults gets the sizes of the screen (a
    -- look, applied below, writes its own); one that copies another keeps that
    -- group's sizes: no scaling twice
    if last == nil then NS.Looks.ScaleStyle(style) end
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
                NS.Looks.SetIconSize(style, NS.Looks.BuffSize(math.max(w, h)))
            else
                NS.Looks.FromUtility(style)
                NS.Looks.ToBuffs(style)
            end
        elseif last == nil or kind ~= "buffs" then
            NS.Looks.ToBuffs(style)
        end
    elseif key == "essential" or key == "utility" then
        -- and the other way: a main or Utility group that copies the Buffs group
        -- (the spec has only that one) takes the main size back, not the
        -- Buffs one (Utility then gets its own step from Place). A main group
        -- that copies a Utility group gets the step back (Utility copied is a
        -- step too small); so does a Utility group with no Essential to be
        -- sized from (Place takes the step off its own size)
        if kind == "buffs" then
            NS.Looks.FromBuffs(style)
        elseif kind == "utility" and (key == "essential" or not CdmGroup("essential", tag)) then
            NS.Looks.FromUtility(style)
        end
    end
    style.display = display
    -- icons count the way the game's own do (whole seconds, then 1:24) unless
    -- the group copied the style of the spec's last icon group: its choice stays
    if display == "icons" and last == nil then style.timeFormat = "mmss" end
    NS.Group(id).cdmList = key
    ApplyLook(style, key, id, opts)
    Place(id, key, tag)
    for _, e in ipairs(chosen) do
        if not NS.HasBar(e, tag) and NS.AddBar(e, key, id, tag) then added = added + 1 end
    end
    return id, added
end

local function Rebuild()
    NS.Display.Rebuild()
    NS.Display.ApplyPositions()
end

----------------------------------------------------------------------------
-- Free positions: after a setup nothing hangs from anything
----------------------------------------------------------------------------
-- Place works the layout out (each group hangs from another, so a first look
-- is right whatever the sizes), but a layout that stays anchored is a trap:
-- dragging one group drags the others, and "Anchor to" runs into "that would
-- anchor the group to itself". So once the build and the look are final, each
-- group made by it becomes a plain screen position: relTo "UIParent", relPoint
-- "CENTER", the same point Place gave it, x / y measured from where the box
-- really is (not rounded, so the 1-pixel gaps and the sub-pixel alignment stay;
-- nothing moves). The cast bar too, when asked (the guide's build for a new
-- player), as BOTTOM of the screen centre (never "CENTER 0, -250": CB.Init
-- turns that back into the automatic place).
--
-- Saved fields (all nil by default, so no migration; they are written only by
-- this file and never copied into a group made from an import or a copy, which
-- are made from pos and style alone):
--   g.laid = { point, x, y, ref, sig }  on a group, and the same on the cast bar's
--     settings (castbars.cast.laid): the place the setup gave it. A group is
--     "still where the setup put it" while its pos is still exactly that; a new
--     look then lays it out again (L.Relay) and frees it again. ref is what it
--     hung from while it was laid out ("UIParent", "group:<gid>", "group:res:power",
--     ...) and sig the saved place of that resource / cast bar then (ResSig), so a
--     later look can tell "the reference is where it was" from "the player moved it".
--   g.toFree = { point, relTo, relPoint, x, y }  on a group, and castbars.cast.toFree
--     = true: "still to be made a plain position". Set when L.Free is asked,
--     cleared when it is done, or when the place is no longer the one built. It
--     survives a /reload and a group of a spec that is not being played: L.Scan
--     asks again when the spec is played (login, spec change).
-- A look lays a group out again only when it and what it hangs from are where
-- the setup left them (a group: laid too, in the same record; a resource or cast
-- bar: its sig is unchanged). If it hangs from something else now (another top
-- resource bar, the cast bar switched on or off) it is left where it is. A group
-- or cast bar the player moved or anchored is never touched.

local function Plain(v) return type(v) == "number" and not (issecretvalue and issecretvalue(v)) end

-- a group, or the cast bar's settings, still at the place the setup gave it
local function IsLaid(t)
    local l, p = t.laid, t.pos
    if type(l) ~= "table" or type(p) ~= "table" or not (Plain(l.x) and Plain(l.y)) then return false end
    if p.relTo ~= "UIParent" or p.relPoint ~= "CENTER" or p.point ~= l.point then return false end
    return math.abs((p.x or 0) - l.x) < 0.01 and math.abs((p.y or 0) - l.y) < 0.01
end

-- Is the cast bar in its automatic place (hanging from the top resource bar)?
-- On a new or reset profile castbars.cast.pos is NIL (Core.lua DEFAULTS: "no
-- pos: above the resource bars"), and Castbars.lua CB.CastPos treats nil and
-- { auto = true } alike, so both count here.
local function CastAuto(cast)
    local p = cast and cast.pos
    if p == nil then return true end
    return type(p) == "table" and p.auto ~= nil and p.auto ~= false
end

local function PosSig(p)
    return table.concat({ tostring(p.point), tostring(p.relTo), tostring(p.relPoint), tostring(p.x), tostring(p.y) }, "|")
end

-- What a resource bar or the cast bar "is" for a group that hangs from it:
-- something a look does not change (a bar's size is not its place), and that
-- changes when the bar's place does, even if its own saved place does not:
--   a resource bar, or a cast bar with a place of its own: its saved place, and
--     what that hangs from ("group:res:..." its signature, "group:<gid>" that
--     group's place and so on; 8 steps at most, so a loop can't hang);
--   the automatic cast bar: it has no place of its own, it hangs from the top
--     resource bar, so "auto" and that bar's signature;
--   a cast bar a setup freed ("laid"): it hangs from the screen, nothing more.
-- nil for anything else (the screen, a group, unknown).
local ResSig

local function ChainSig(pos, depth)
    local s = PosSig(pos)
    local rel = pos.relTo
    if depth < 8 and type(rel) == "string" then
        if rel:find("^group:res:") then
            s = s .. "<" .. tostring(ResSig(rel, depth + 1))
        else
            local gid = rel:match("^group:(.+)$")
            local g = gid and NS.Group(gid)
            if g and type(g.pos) == "table" then s = s .. "<" .. ChainSig(g.pos, depth + 1) end
        end
    end
    return s
end

ResSig = function(key, depth)
    depth = depth or 0
    local name = type(key) == "string" and key:match("^group:res:(.+)$")
    if not name or not NS.db or depth > 8 then return nil end
    if name == "cast" then
        local c = NS.db.castbars and NS.db.castbars.cast
        if not c then return nil end
        if CastAuto(c) then
            local top = NS.Resources.Stack()
            if top then return "auto|" .. top .. "|" .. tostring(ResSig(top, depth + 1)) end
            return "auto"
        end
        if IsLaid(c) then return "laid" end
        return ChainSig(c.pos, depth)
    end
    local t = NS.db.resources and NS.db.resources[name]
    if t and type(t.pos) == "table" then return ChainSig(t.pos, depth) end
    return nil
end

-- Does what a laid group hangs from now (relTo of its new place) match what it
-- hung from at the setup, and is that still where it was? okGroups: the groups
-- of this record that are laid out again (a group it hangs from must be one).
local function RefOK(laid, relTo, okGroups)
    if type(laid.ref) ~= "string" or relTo ~= laid.ref then return false end
    if relTo == "UIParent" then return true end
    if relTo:find("^group:res:") then
        local sig = ResSig(relTo)
        return sig ~= nil and sig == laid.sig
    end
    local gid = relTo:match("^group:(.+)$")
    return gid ~= nil and okGroups[gid] == true
end

-- The BOTTOM of the cast bar as an offset from the screen's centre, worked out
-- from where its automatic place puts it (the bar itself is hidden when it is
-- not casting, so it is not measured): the place of what it hangs from, plus
-- its offset, moved from its own point to its bottom middle. nil if unknown.
local function CastOffset()
    local U, CB = NS.Unlock, NS.Castbars
    local rec = U and U.extra and U.extra["res:cast"]
    local a = rec and rec.anchor and rec.anchor()
    if not (a and CB and CB.CastPos) then return nil end
    local p = CB.CastPos()
    local rel = U.Resolve(p.relTo, p, a)
    local rx, ry = U.ScreenOffset(rel, p.relPoint or p.point or "CENTER")
    local ok, w, h = pcall(function() return a:GetWidth(), a:GetHeight() end)
    if not (rx and ok and Plain(w) and Plain(h) and Plain(p.x or 0) and Plain(p.y or 0)) then return nil end
    local point = p.point or "CENTER"
    local ox = point:find("LEFT", 1, true) and -w / 2 or (point:find("RIGHT", 1, true) and w / 2 or 0)
    local oy = point:find("TOP", 1, true) and h / 2 or (point:find("BOTTOM", 1, true) and -h / 2 or 0)
    -- (the cast bar and the groups are children of the screen: the same scale)
    return rx + (p.x or 0) - ox, ry + (p.y or 0) - oy - h / 2, p.relTo or "UIParent"
end

local pend, pendCast, pendTries, timerOn, waits = {}, nil, 0, false, 0
local RunFree

local function Kick(delay)
    if timerOn then return end
    timerOn = true
    C_Timer.After(delay, function()
        timerOn = false
        local ok, err = pcall(RunFree)
        if not ok then NS.Error("layouts", err) end
    end)
end

-- Measures every waiting group, then writes all of them (nothing is applied
-- between, so one write can't change another's measure), then places once.
RunFree = function()
    if next(pend) == nil and not pendCast then pendTries = 0 return end
    if InCombatLockdown() then return end                -- the end of the fight asks again
    -- a rebuild or a layout still running: wait (everything queued by the
    -- build runs within a few frames: Resources / Castbars layout next frame,
    -- the width sync after 0.1 s); not for ever (the marks are still saved)
    if NS.holdRebuild or not (NS.Display and NS.Display.built) then
        waits = waits + 1
        if waits < 40 then Kick(0.3) else wipe(pend) pendCast, waits = nil, 0 end
        return
    end
    waits = 0
    local U = NS.Unlock
    local unknown, wrote = false, false
    local freed, castFreed = {}, nil
    for gid, e in pairs(pend) do
        local g = NS.Group(gid)
        local p = g and g.pos
        if g ~= e.g or p ~= e.pos or p.point ~= e.point or p.relTo ~= e.relTo or p.relPoint ~= e.relPoint
            or p.x ~= e.x or p.y ~= e.y then
            pend[gid] = nil                              -- gone, or somebody set another place meanwhile
            -- (a place of somebody's own: not ours to free). Only this very group:
            -- after a profile switch the same id is another profile's group
            if g and g == e.g then g.toFree = nil end
        else
            local point = e.pos.point or "CENTER"
            local x, y = U.PlacedOffset(gid, point)
            if x then
                g.pos = { point = point, relTo = "UIParent", relPoint = "CENTER", x = x, y = y, box = true }
                g.laid = { point = point, x = x, y = y }
                g.toFree = nil
                freed[#freed + 1] = { g = g, ref = e.relTo }
                pend[gid] = nil
                wrote = true
            else
                unknown = true                           -- can't be read now: it stays as it is, and is asked again
            end
        end
    end
    if pendCast then
        local c = pendCast
        local cast = NS.db and NS.db.castbars and NS.db.castbars.cast
        if cast ~= c.t or cast.pos ~= c.pos or not cast.enabled or not CastAuto(cast) then
            pendCast = nil
            if cast == c.t and not CastAuto(cast) then cast.toFree = nil end
        else
            local x, y, ref = CastOffset()
            if x then
                cast.pos = { point = "BOTTOM", relTo = "UIParent", relPoint = "CENTER", x = x, y = y }
                cast.laid = { point = "BOTTOM", x = x, y = y }
                cast.toFree = nil
                castFreed = { cast = cast, ref = ref }
                pendCast = nil
                wrote = true
            else
                unknown = true
            end
        end
    end
    -- what each one hung from, and that thing's place, now that all are written
    -- (a group that hung from the cast bar freed in this pass sees it as "laid")
    for _, f in ipairs(freed) do
        f.g.laid.ref, f.g.laid.sig = f.ref, ResSig(f.ref)
    end
    if castFreed then
        castFreed.cast.laid.ref, castFreed.cast.laid.sig = castFreed.ref, ResSig(castFreed.ref)
    end
    if wrote then
        NS.Display.ApplyPositions()                      -- (also the resource and cast bars)
        if U.active then U.Refresh() end
    end
    if unknown then
        pendTries = pendTries + 1
        if pendTries < 6 then
            Kick(0.5)
        else
            wipe(pend)                                   -- still anchored; their marks stay (L.Scan asks again later)
            pendCast, pendTries = nil, 0
        end
    else
        pendTries = 0
    end
end

-- Asks again for everything marked to be freed in the spec being played: after
-- a login or reload, a spec change, or a build made for a spec that was not being
-- played (the groups have no frames until it is). A mark whose place is not the
-- one built any more was changed by the player: it is dropped, not used.
local function Scan()
    if not (NS.db and NS.SpecReady() and NS.Display and NS.Display.built) then return end
    for _, gid in ipairs(NS.GroupIDs()) do
        local g = NS.Group(gid)
        local m, p = g and g.toFree, g and g.pos
        if type(m) == "table" then
            if type(p) == "table" and p.point == m.point and p.relTo == m.relTo and p.relPoint == m.relPoint
                and p.x == m.x and p.y == m.y then
                pend[gid] = { g = g, pos = p, point = m.point, relTo = m.relTo, relPoint = m.relPoint, x = m.x, y = m.y }
            else
                g.toFree = nil
            end
        end
    end
    local cast = NS.db.castbars and NS.db.castbars.cast
    if cast and cast.toFree then
        if not CastAuto(cast) then
            cast.toFree = nil
        elseif cast.enabled then
            pendCast = { t = cast, pos = cast.pos }
        end
    end
    if next(pend) ~= nil or pendCast then
        pendTries = 0
        Kick(0.3)
    end
end

local freeEv = CreateFrame("Frame")
freeEv:RegisterEvent("PLAYER_REGEN_ENABLED")
freeEv:RegisterEvent("PLAYER_ENTERING_WORLD")
freeEv:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
freeEv:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        if next(pend) ~= nil or pendCast then Kick(0.3) end
    else
        -- once the bars are built (Core rebuilds on these events)
        C_Timer.After(2, function()
            local ok, err = pcall(Scan)
            if not ok then NS.Error("layouts", err) end
        end)
    end
end)

-- Make these groups (ids) plain screen positions once the layout has settled
-- (a third of a second later; after a fight if one starts). opts.cast: the cast
-- bar too, if its place is still the automatic one. A group whose place is
-- changed by anybody before that is left alone.
function L.Free(gids, opts)
    for _, gid in ipairs(gids or {}) do
        local g = NS.Group(gid)
        if g and type(g.pos) == "table" then
            -- the place as built, saved: it survives a reload and a spec that is
            -- not being played (L.Scan); it is also what a drag or a nudge, which
            -- change the table in place, is told apart by
            local p = g.pos
            g.toFree = { point = p.point, relTo = p.relTo, relPoint = p.relPoint, x = p.x, y = p.y }
            -- a group of a spec that is not being played has no frames yet
            if NS.HasGroup(gid) then
                pend[gid] = { g = g, pos = p, point = p.point, relTo = p.relTo, relPoint = p.relPoint, x = p.x, y = p.y }
            end
        end
    end
    if opts and opts.cast then
        local cast = NS.db and NS.db.castbars and NS.db.castbars.cast
        if cast and cast.enabled and CastAuto(cast) then
            cast.toFree = true
            pendCast = { t = cast, pos = cast.pos }
        end
    end
    if next(pend) ~= nil or pendCast then
        pendTries = 0
        Kick(0.3)
    end
end

-- A new look has changed sizes: lay out again, in LISTS order, the groups of
-- this spec that are still exactly where the setup put them, and the cast bar
-- if it is (only positions: the style stays as the player and the look have it).
-- They hang from each other again until L.Free has measured them. Returns a
-- record for L.UndoRelay and for L.Free (rec.gids, rec.cast), or nil.
function L.Relay(tag)
    -- only the spec being played: the groups of another spec have no frames to
    -- measure, and would be left hanging
    if tostring(tag) ~= tostring(NS.SpecKey()) then return nil end
    local rec = { groups = {}, gids = {} }
    -- Decide first, change after: every test reads the places as they are now.
    -- LISTS order, so what a group hangs from (Essential, Buffs) is decided
    -- before it (Utility, Tracked bars).
    local okGroups = {}
    for _, d in ipairs(L.LISTS) do
        for _, gid in ipairs(NS.GroupIDs(tag)) do
            local g = NS.Group(gid)
            if g and g.cdmList == d.key and IsLaid(g) then
                local new = PosFor(gid, d.key, tag)
                if RefOK(g.laid, new.relTo, okGroups) then
                    okGroups[gid] = true
                    rec.groups[#rec.groups + 1] = { gid = gid, g = g, pos = NS.CopyTable(g.pos),
                        laid = NS.CopyTable(g.laid), new = new }
                    rec.gids[#rec.gids + 1] = gid
                end
            end
        end
    end
    -- the cast bar: it hangs from the top resource bar (or the screen); it goes
    -- back to the automatic place only if that is the bar it hung from, and the
    -- bar is where it was
    local cast = NS.db and NS.db.castbars and NS.db.castbars.cast
    local castNew
    if cast and cast.enabled and IsLaid(cast) then
        local top = NS.Resources.Stack() or "UIParent"
        if RefOK(cast.laid, top, okGroups) then
            castNew = { auto = true }
            rec.cast = { t = cast, pos = NS.CopyTable(cast.pos), laid = NS.CopyTable(cast.laid), new = castNew }
        end
    end
    for _, e in ipairs(rec.groups) do e.g.pos = e.new end
    if castNew then cast.pos = castNew end
    if #rec.groups == 0 and not rec.cast then return nil end
    return rec
end

-- puts back what L.Relay changed, except for a place the player has set since
function L.UndoRelay(rec)
    if not rec then return end
    for _, e in ipairs(rec.groups) do
        local g = NS.Group(e.gid)
        if g == e.g and (g.pos == e.new or IsLaid(g)) then
            g.pos, g.laid, g.toFree = e.pos, e.laid, nil
        end
    end
    local c = rec.cast
    local cast = NS.db and NS.db.castbars and NS.db.castbars.cast
    if c and cast == c.t and (cast.pos == c.new or IsLaid(cast)) then
        cast.pos, cast.laid, cast.toFree = c.pos, c.laid, nil
    end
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

local FIT_MIN, FIT_MAX, FIT_CHANGE = 150, 420, 0.20
local BAR_KEYS = { { "resources", "power" }, { "resources", "class" }, { "castbars", "cast" }, { "castbars", "gcd" } }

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
                if ok then pass = p ~= nil and p ~= false else pass = true end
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
    local lay = NS.IconLayout(s, n)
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
    local Lk = NS.Looks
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
    local k = NS.Looks.ScreenFactor()
    if copied and fit then k = fit.k or 1 end
    local newK = k ~= 1 and k or nil
    local sameK = fit == nil or (fit.k or 1) == k
    -- newW / newSpec: the width the bars have after this and the spec it came from
    -- newDef: the width is only the default times k (no main row gave it)
    local newW, newSpec, newDef
    if fit and sameK and not first and not fit.def and fit.spec ~= nil and fit.spec ~= spec and Plain(fit.w) then
        -- (copied sizes keep the Utility step of the record's own factor)
        if copied then NS.Looks.UseStep(NS.Looks.UtilityStep(k)) end
        local okI, fitted = pcall(FitIcons, tag, fit)
        if copied then NS.Looks.UseStep(nil) end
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
                newW, newSpec = NS.Looks.Scaled(NS.DEFAULTS.resources.power.width, k, "width"), spec
                newDef = true       -- a width from the default: never a model for icons (barFit.def)
            elseif fit and Plain(fit.w) then
                -- an older record (another factor), no usable row, factor 1 now:
                -- its width stays usable, with its own spec and factor, so the
                -- bars still at that width are still known
                newW, newSpec, newK, newDef = fit.w, fit.spec, fit.k, fit.def
            end
        end
        if W or byDefault then
            for _, bk in ipairs(BAR_KEYS) do
                local t = NS.db[bk[1]][bk[2]]
                local def = NS.DEFAULTS[bk[1]][bk[2]].width
                local want = W or NS.Looks.Scaled(def, k, "width")
                if type(t) == "table" and t.width ~= want
                    and (t.width == def or (not byDefault and fit and fit.w and t.width == fit.w)) then
                    rec.widths[#rec.widths + 1] = { t = t, old = t.width, new = want }
                    t.width = want
                end
            end
        end
    end
    local same = fit and fit.w == newW and fit.spec == newSpec and fit.k == newK and fit.def == newDef
    if not (rec.cls or rec.icons or #rec.widths > 0) and (same or (not fit and newW == nil)) then return nil end
    rec.oldFit = fit
    local cls = rec.cls and { point = rec.cls.new.point, x = rec.cls.new.x, y = rec.cls.new.y } or (fit and fit.cls)
    rec.newFit = { w = newW, spec = newSpec, cls = cls, k = newK, def = newDef }
    NS.db.barFit = rec.newFit
    -- draw it now (a look's Apply draws again after this, which does no harm; the
    -- guide does not): the groups' sizes, then the bars, which the free places
    -- are measured from
    local function Try(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
    if rec.icons and NS.Display and NS.Display.built then Try(NS.Display.StyleAll) end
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
    if NS.db.barFit == rec.newFit then NS.db.barFit = rec.oldFit end
end

-- One group from `chosen` (a list of entries), rebuilt and positioned.
-- Returns its id and the number of entries added; on an error it is reported
-- and nothing is returned (the group may be half made, as before). The group
-- is freed (see above) unless opts.noFree: then the caller frees it with
-- L.Free once the look is applied.
function L.Make(key, name, chosen, tag, opts)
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
function L.Build(keys, tag, opts)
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
                for _, e in ipairs(list) do if not NS.HasBar(e, tag) then fresh[#fresh + 1] = e end end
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
                            if not NS.HasBar(e, tag) and NS.AddBar(e, d.key, gid, tag) then n = n + 1 end
                        end
                        return n
                    end)
                    if joined then
                        res.joined[#res.joined + 1] = { key = d.key, name = d.name, gid = gid, added = added }
                        res.entries = res.entries + added
                    else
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
    end)
    NS.holdRebuild = nil
    if not ok then geterrorhandler()(err) end
    res.gids = {}
    for _, m in ipairs(res.made) do res.gids[#res.gids + 1] = m.gid end
    if #res.made > 0 or #res.joined > 0 then
        Rebuild()
        if #res.made > 0 and not (opts and opts.noFree) then L.Free(res.gids) end
    end
    return res
end
