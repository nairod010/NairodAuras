-- Layouts: the default layout built from the Cooldown Manager's lists, shared by the Add an aura page and the welcome window.
-- Owner: Stylist (UI). Load: core, after UI\Styles.lua (the build half is UI\LayoutsBuild.lua, setup part).
-- Must not: write NairodCDMDB directly, run protected calls in combat, or know the options window (no selection,
-- no messages, no refresh: the caller does those with what these functions return).
--   NS.Layouts.LISTS            { { key, name }, ... } in build order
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
--   NS.Layouts.CastState()       where the cast bar and the GCD bar are now: { place =
--                                "above" | "below" | "free" | nil, castOn, gcdAuto, gcdOwn }
--   NS.Layouts.SetCast(tag, place, gcdOn) / UndoCast(rec)  the cast bar's place and
--                                the GCD bar above it (see "The cast bar's place")
--   NS.Layouts.SetResources(tag, picks, opts) / UndoResources(rec)  the extra resource
--                                bars (stacks, time) between the points and the cast bar
--                                (see "Extra resources"); SizeExtras(tag) sizes their groups;
--                                IsExtraGroup(gid | group): is it one of the two groups of
--                                extra resources (never a style source, a group to join,
--                                or an aura "already there")
-- tag is the spec to build in. opts.look: see ApplyLook. opts.noFree: the
-- caller frees the new groups itself (the welcome window, after its look).
-- opts.castPlace ("above" | "below" | "free") and opts.castGcd (boolean): the cast
-- bar's place the setup is about to give (L.SetCast, after the build): the buffs
-- and the tracked bars hang from what that leaves above the resources.
-- opts.barsAs = "icons": the "Tracked bars" list is built as icons, into the one
-- "Buffs" group (see Build). opts.joinExisting: new entries join the spec's
-- existing group of each list instead of making a second one (see Build).
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Styles.lua") end    -- (T-505) per-file load mark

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

-- The two groups of extra resource bars (L.SetResources): "Resource stacks" (one
-- bar for each stacking aura, display "resources") and "Resource timers" (one for
-- each aura's time, display "bars"). They are marked by cdmList, so that they are
-- found again and never taken for the player's own icon or bar groups: they are
-- not in L.LISTS (no list of the Manager builds into them), CdmGroup(key) finds
-- them only by their own key, and L.IsExtraGroup lets the other files tell them
-- apart (a style source, a group to join, a group that counts as "already there").
local EXTRA = {
    resStacks = { name = "Resource stacks", display = "resources" },
    resTime = { name = "Resource timers", display = "bars" },
}
local EXTRA_ORDER = { "resStacks", "resTime" }       -- bottom to top
function L.IsExtraGroup(g)
    if type(g) == "string" then g = NS.Group(g) end
    return type(g) == "table" and EXTRA[g.cdmList] ~= nil
end

local Plain, IsLaid, IsPending                    -- defined with the cast bar's helpers below
local EssentialBase                                  -- defined after PosFor

-- the left, right, bottom and top of a placed group or resource bar on screen
-- (offsets from the centre), or nil when it can't be read now
local function EdgesOf(id)
    local U = NS.Unlock
    if not (U and U.PlacedOffset and id) then return nil end
    local ok, l, r, b, t = pcall(function()
        -- (U.PlacedOffset hands back nil for a secret edge itself, so a throw here is a real error)
        local lx = U.PlacedOffset(id, "LEFT")
        local rx = U.PlacedOffset(id, "RIGHT")
        local _, by = U.PlacedOffset(id, "BOTTOM")
        local _, ty = U.PlacedOffset(id, "TOP")
        return lx, rx, by, ty
    end)
    if not ok then NS.Error("layouts edges", l) end
    if ok and Plain(l) and Plain(r) and Plain(b) and Plain(t) then return { l = l, r = r, b = b, t = t } end
    return nil
end

-- A moved extra group (the player dragged or nudged it) is part of the stack while
-- it still sits in the column of the resource bars, right above what is under it
-- (at most COLUMN_UP above, at most COLUMN_DOWN into it); a group dragged away is
-- not: the bars above go on hanging from the resource bars (or from the groups of
-- the column), never from a group somewhere else on screen.
local COLUMN_UP, COLUMN_DOWN = 30, 6

-- The extra groups of the spec that are part of the stack, bottom to top (gids), and
-- whether a moved group could not be measured now (the answer is not known: leave
-- the stack as it is and ask again).
local function ExtraChain(tag)
    local out, unknown = {}, false
    local topKey = NS.Resources and NS.Resources.Stack and NS.Resources.Stack()
    if not topKey then
        local base = EssentialBase(tag)               -- (no bar: the column is that of the main icons)
        topKey = base and ("group:" .. base) or nil
    end
    local col = topKey and EdgesOf(topKey:match("^group:(.+)$"))
    local prevTop = col and col.t
    for _, key in ipairs(EXTRA_ORDER) do
        local gid = CdmGroup(key, tag)
        local g = gid and NS.Group(gid)
        if g then
            local e = EdgesOf(gid)
            -- (one that was never made a plain place is new, not moved)
            local moved = type(g.laid) == "table" and not (IsLaid(g) or IsPending(g))
            local inCol = true
            -- A group the player anchored by hand to anything but the screen, a resource
            -- bar or another extra group of the stack (the cast bar, the GCD bar, the
            -- buffs, the icons, a frame of their own) is left out, wherever it is on
            -- screen: the bars above must never hang from what hangs from them.
            if not IsLaid(g) and type(g.pos) == "table" then
                local rel = g.pos.relTo
                if rel ~= nil and rel ~= "UIParent" then
                    local okRel = false
                    if type(rel) == "string" then
                        if rel:find("^group:res:") then
                            okRel = rel == "group:res:power" or rel == "group:res:class"
                                or rel == "group:res:mana" or rel == "group:res:stagger"
                                or rel == "group:res:doomwinds" or rel == "group:res:dominion"
                                or rel == "group:res:souls"
                        else
                            local rg = rel:match("^group:(.+)$")
                            for _, c in ipairs(out) do if c == rg then okRel = true end end
                            -- (the main icons, the base of the stack while there is no bar)
                            if not NS.Resources.Stack() and rg ~= nil and rg == EssentialBase(tag) then okRel = true end
                        end
                    end
                    if not okRel then inCol = false end
                end
            end
            if inCol and moved and topKey then
                if not (e and col and prevTop) then
                    unknown, inCol = true, false
                else
                    inCol = e.r > col.l and e.l < col.r and e.b >= prevTop - COLUMN_DOWN and e.b <= prevTop + COLUMN_UP
                end
            end
            if inCol then
                out[#out + 1] = gid
                prevTop = e and e.t or nil
            end
        end
    end
    return out, unknown
end

-- what hangs right above the resource bars: the highest extra group in the stack
-- that has a bar ("group:<gid>": the timers, else the stacks), else nil
local function ExtraTop(tag)
    local chain, unknown = ExtraChain(tag)
    local gid = chain[#chain]
    return gid and ("group:" .. gid) or nil, unknown
end

-- the top of everything under the cast bar: the extra resources, else the top
-- resource bar (Resources.lua R.Stack), else nil
-- With no resource bar and no extra group at all, what is above is the top of the
-- main icons (the Essential group, which then hangs from the screen: PosFor), else nil.
local function ResTop(tag)
    local x = ExtraTop(tag) or (NS.Resources.Stack())
    if x then return x end
    local base = EssentialBase(tag)
    return base and ("group:" .. base) or nil
end

-- is this reference one of the stack above the resources (the screen, a resource
-- bar or the GCD / cast bar, an extra resource group)?
local function InStackRef(ref)
    if type(ref) ~= "string" then return false end
    if ref == "UIParent" or ref:find("^group:res:") then return true end
    local gid = ref:match("^group:(.+)$")
    if gid == nil then return false end
    -- (a group that is gone: an extra group whose last bar was unticked)
    if NS.Group(gid) == nil or L.IsExtraGroup(gid) then return true end
    -- the main icons are the top of the stack while the spec has no resource bar at all
    -- (ResTop): what hung from the bars goes on them and back
    return EssentialBase(NS.SpecKey()) == gid
end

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
local StackTop                                    -- defined with the cast bar's helpers below
-- T-153 / T-154: the stack count of an AURA icon group (Buffs, a player-made group of auras)
-- sits above its icons, in the space above its first line: what hangs from the group's top
-- leaves that room free, and so does the group itself below what it hangs from. 0 for a bar
-- group, the main / Utility / cooldown icon groups (their count is inside the icon), a group
-- that shows no stacks or has them elsewhere (NS.StackRoom).
local function RoomOf(gid)
    if not gid or not NS.Group(gid) then return 0 end
    return NS.StackRoom(NS.StyleOf(gid), nil, gid) or 0
end
local function RefRoom(ref)
    local gid = type(ref) == "string" and ref:match("^group:(.+)$") or nil
    if not gid or gid:find("^res:") then return 0 end
    return RoomOf(gid)
end
local function PosFor(gid, key, tag, opts)
    local px = NS.PixelSize(UIParent)
    local top, bottom = NS.Resources.Stack()
    -- what sits right above the resources: the GCD bar (on, automatic, above the
    -- cast bar), else the cast bar when it is on and above the resources, else
    -- the top resource bar (a cast bar placed below or free is not in the stack)
    -- (worked out only for the groups that hang from it: StackTop asks for the main icons'
    -- place when there is no bar, and theirs is worked out here)
    local overRes
    if key == "bars" or key == "buffs" then overRes = StackTop(opts, tag) end
    if EXTRA[key] then
        -- extra resources: the stacks right above the resource bars, the timers above
        -- the stacks (else above the resource bars); a group grows up from its bottom.
        -- With no resource bar: from the top of the main icons, not a place of the screen
        local rel = top
        if not rel then
            local base = EssentialBase(tag)
            rel = base and ("group:" .. base) or nil
        end
        if key == "resTime" then
            local stacks = CdmGroup("resStacks", tag)
            if stacks and stacks ~= gid then
                -- (only while the stacks are in the stack: one dragged away is not a base)
                for _, c in ipairs((ExtraChain(tag))) do
                    if c == stacks then rel = "group:" .. stacks end
                end
            end
        end
        return rel and { point = "BOTTOM", relTo = rel, relPoint = "TOP", x = 0, y = px + RefRoom(rel), box = true }
            or { point = "BOTTOM", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -150, box = true }
    end
    if key == "bars" then
        local buffs = CdmGroup("buffs", tag)
        if buffs and buffs ~= gid then
            return { point = "BOTTOMRIGHT", relTo = "group:" .. buffs, relPoint = "BOTTOMLEFT", x = -60, y = 0, box = true }
        elseif overRes then
            return { point = "BOTTOMRIGHT", relTo = overRes, relPoint = "TOPLEFT", x = -60, y = px + RefRoom(overRes), box = true }
        end
        return { point = "BOTTOMRIGHT", relTo = "UIParent", relPoint = "CENTER", x = -60, y = -150, box = true }
    end
    if key == "buffs" then
        -- above the cast bar (else the resources); more rows go up
        return overRes and { point = "BOTTOM", relTo = overRes, relPoint = "TOP", x = 0, y = px + RefRoom(overRes), box = true }
            or { point = "BOTTOM", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -150, box = true }
    end
    local above = key == "utility" and CdmGroup("essential", tag) or nil
    local rel = (above and above ~= gid and ("group:" .. above)) or bottom
    -- (the count of this group's own first line sits in the space above it)
    return rel and { point = "TOP", relTo = rel, relPoint = "BOTTOM", x = 0, y = -px - RoomOf(gid), box = true }
        or { point = "TOP", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -230, box = true }
end

-- The group that is the top of the stack when the spec has no resource bar: its Essential
-- group (else Utility), but only while it is where the setup put it (still laid, or laid
-- and not yet freed, or the default place of a group made just now). One the player moved
-- or hung from something by hand is nobody's base (the bars above must not follow it, nor
-- hang from what hangs from them). Returns its id, or nil.
EssentialBase = function(tag)
    for _, key in ipairs({ "essential", "utility" }) do
        local gid = CdmGroup(key, tag)
        if gid then
            local g = NS.Group(gid)
            if g and type(g.pos) == "table" then
                if IsLaid(g) or IsPending(g) then return gid end
                if g.laid == nil then
                    local want, p = PosFor(gid, key, tag), g.pos
                    if p.relTo == want.relTo and p.point == want.point and p.relPoint == want.relPoint
                        and p.x == want.x and p.y == want.y then
                        return gid
                    end
                end
            end
            if key == "essential" then return nil end
        end
    end
    return nil
end

-- Utility's icons: a step smaller than the Essential icons (or than its own size): 5 px at
-- k = 1, round(5 * k) on a big screen (Looks.lua). Used by Place and by a style's Utility slot.
local function UtilityStyleSize(st, tag, gid)
    local above = CdmGroup("essential", tag)
    local step = NS.Scale.UtilityStep()
    local ref = above and above ~= gid and NS.StyleOf(above) or st
    local w = (ref.iconWidth or ref.iconSize or 36)
    local h = (ref.iconHeight or ref.iconSize or 36)
    if ref.iconWidth == nil and ref.iconHeight == nil then
        st.iconSize, st.iconWidth, st.iconHeight = math.max(12, w - step), nil, nil
    else
        st.iconWidth, st.iconHeight = math.max(12, w - step), math.max(12, h - step)
    end
end

-- T-267: the place a style's slot gives a group, or nil (no slot, an automatic place, or a place
-- that can't be worked out now: the caller uses PosFor). relTo: "screen", "res" (the top resource
-- bar), or the id of another slot, which is that slot's group: one of the four lists, or an extra
-- group made from the style (its g.styleSlot, T-267; optional, nil on a group made by hand).
-- T-286: a "res" place may carry p.alt = { relTo = slot id, x, y } (centre to centre, y up): used when
-- no resource bar is shown (the spec has none), so the group hangs from Essential / another group.
local MAIN_KEYS = { essential = true, utility = true, buffs = true, bars = true }
local function SlotGroup(relTo, gid, key, tag)
    if type(relTo) ~= "string" then return nil end
    local other
    if MAIN_KEYS[relTo] then
        if relTo == key then return nil end
        other = CdmGroup(relTo, tag)
    else
        for _, id in ipairs(NS.GroupIDs(tag)) do
            local g = NS.Group(id)
            if g and g.styleSlot == relTo then other = id; break end
        end
    end
    if not other or other == gid then return nil end
    -- (an anchor that hangs from this group would make a circle)
    local og = NS.Group(other)
    if og and type(og.pos) == "table" and og.pos.relTo == "group:" .. gid then return nil end
    return other
end
local function SlotPos(slot, gid, key, tag)
    local p = slot and slot.place
    if type(p) ~= "table" or p.auto or not (Plain(p.x or 0) and Plain(p.y or 0)) then return nil end
    local rel
    local pt, relPt, x, y = p.point or "CENTER", p.relPoint, p.x or 0, p.y or 0
    if p.relTo == "screen" then
        rel = "UIParent"
    elseif p.relTo == "res" then
        local top = NS.Resources and NS.Resources.Stack and NS.Resources.Stack()
        rel = top
        local a = p.alt
        if not rel and type(a) == "table" and Plain(a.x) and Plain(a.y) then
            local other = SlotGroup(a.relTo, gid, key, tag)
            if other then rel, pt, relPt, x, y = "group:" .. other, "CENTER", "CENTER", a.x, a.y end
        end
    elseif type(p.relTo) == "string" then
        local other = SlotGroup(p.relTo, gid, key, tag)
        rel = other and ("group:" .. other) or nil
    end
    if not rel then return nil end
    return { point = pt, relTo = rel, relPoint = relPt or pt, x = x, y = y, box = true }
end
L.SlotPos = function(slot, gid, key, tag) return SlotPos(slot, gid, key, tag) end

-- (T-507) Place, ApplyLook, LastOf, WithStyle, MakeRaw and Rebuild (a new group): UI/LayoutsBuild.lua, the
-- setup part. What follows (the places, Free and its scan, the stale check, Relay) runs at any time: core.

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

Plain = function(v) return type(v) == "number" and not (issecretvalue and issecretvalue(v)) end

-- a group, or the cast bar's settings, still at the place the setup gave it
IsLaid = function(t)
    local l, p = t.laid, t.pos
    if type(l) ~= "table" or type(p) ~= "table" or not (Plain(l.x) and Plain(l.y)) then return false end
    if p.relTo ~= "UIParent" or p.relPoint ~= "CENTER" or p.point ~= l.point then return false end
    return math.abs((p.x or 0) - l.x) < 0.01 and math.abs((p.y or 0) - l.y) < 0.01
end
L.IsLaid = function(g) return IsLaid(g) end      -- (UI/Styles.lua: "still where the setup put it")

-- a group laid out by a setup or a look that L.Free has not made a plain place
-- yet: its place is still the one toFree holds (the test Scan uses)
IsPending = function(g)
    local m, p = g.toFree, g.pos
    return type(m) == "table" and type(p) == "table" and p.point == m.point and p.relTo == m.relTo
        and p.relPoint == m.relPoint and p.x == m.x and p.y == m.y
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

-- ---- where the cast bar and the GCD bar are (saved data only, never a frame) ----

-- a cast bar at exactly the screen's centre: a place of its own ("Centre, free")
local function IsFreeSpot(p)
    return type(p) == "table" and not p.auto and (p.relTo == nil or p.relTo == "UIParent")
        and (p.relPoint == nil or p.relPoint == "CENTER") and (p.point or "CENTER") == "CENTER"
        and (p.x or 0) == 0 and (p.y or 0) == 0
end

-- a cast bar the setup put under the icons that is not a plain place yet
-- (castbars.cast.toFree is then the place it was given, as for a group)
local function IsHang(cast)
    local m, p = cast.toFree, cast.pos
    return type(m) == "table" and type(p) == "table" and p.point == m.point and p.relTo == m.relTo
        and p.relPoint == m.relPoint and p.x == m.x and p.y == m.y
end

-- which way a hanging cast bar goes to be freed: "hang" (under the icons, laid
-- as TOP) or "up" (above the bars, from the extra resources, laid as BOTTOM)
local function HangMode(cast)
    return cast.pos.point == "TOP" and "hang" or "up"
end

-- the GCD bar that sits above the cast bar by itself (pos = { auto = true })
local function GCDAuto(g)
    return type(g) == "table" and type(g.pos) == "table" and g.pos.auto ~= nil and g.pos.auto ~= false
end

-- a GCD bar the player has: on at a place of its own, or off with a place that is
-- not the default one. A setup never changes it (place, size, on or off).
local function GCDOwn(g)
    if type(g) ~= "table" or GCDAuto(g) then return false end
    if g.enabled == true then return true end
    local p, def = g.pos, NS.DEFAULTS.castbars.gcd.pos
    if type(p) ~= "table" then return false end
    local same = (p.point or "CENTER") == (def.point or "CENTER")
        and (p.relTo == nil or p.relTo == "UIParent") and (p.relPoint == nil or p.relPoint == "CENTER")
        and (p.x or 0) == (def.x or 0) and (p.y or 0) == (def.y or 0)
    return not same
end

-- What the profile has now, as the welcome window shows it:
--   place: "above" (the automatic place, or one the setup laid), "below" (the
--     setup put it under the icons), "free" (exactly the screen's centre), or nil
--     (the cast bar is off, or has a place of the player's own: no choice)
--   castOn, gcdAuto (on, and following the cast bar), gcdOwn (the player's own)
function L.CastState()
    local s = { castOn = false, place = nil, gcdAuto = false, gcdOwn = false }
    local cb = NS.db and NS.db.castbars
    if type(cb) ~= "table" then return s end
    local cast, g = cb.cast, cb.gcd
    if type(cast) == "table" and cast.enabled == true then
        s.castOn = true
        if CastAuto(cast) then
            s.place = "above"
        elseif IsLaid(cast) then
            s.place = cast.laid.point == "TOP" and "below" or "above"
        elseif IsHang(cast) then
            -- hanging from the extra resources (BOTTOM) is "above", under the icons (TOP) "below"
            s.place = cast.pos.point == "TOP" and "below" or "above"
        elseif IsFreeSpot(cast.pos) then
            s.place = "free"
        end
    end
    s.gcdAuto = type(g) == "table" and g.enabled == true and GCDAuto(g)
    s.gcdOwn = GCDOwn(g)
    return s
end

-- What the buffs and the tracked bars hang from: the key of the highest bar of
-- the stack above the resources. The GCD bar when it is on and follows the cast
-- bar, else the cast bar when it is on, else the top resource bar. A cast bar
-- placed below the icons or free is not in the stack (so Castbars.lua CB.Top(),
-- which only looks at the GCD and cast bars, is not the answer for it). A cast
-- bar with a place of the player's own counts as it did before: they hang from it.
-- opts.castPlace / opts.castGcd: the place a build is about to give it.
StackTop = function(opts, tag)
    -- (the extra resources of the spec are part of the resources: everything above them)
    local top = ResTop(tag or NS.SpecKey())
    local place, gcdOn
    if opts and opts.castPlace then
        place, gcdOn = opts.castPlace, opts.castGcd == true
    else
        local s = L.CastState()
        if not s.castOn then return top end
        place, gcdOn = s.place or "own", s.gcdAuto
    end
    if place == "below" or place == "free" then return top end
    if gcdOn then return "group:res:gcd" end
    return "group:res:cast"
end

-- Where the cast bar goes when it is placed "below": one pixel (the gap of the
-- other rows) under the last Utility row; with no Utility group, under the main
-- icons; with no icons, under the lowest resource bar; with nothing at all, under
-- the screen centre (never exactly CENTER 0, -250: Castbars.lua CB.Init takes that
-- for the automatic place). Only the position, a new table. A place that would
-- hang it from something that hangs from it falls back to the screen.
local function BelowPos(tag)
    local px = NS.PixelSize(UIParent)
    local rel = CdmGroup("utility", tag) or CdmGroup("essential", tag)
    if rel then
        rel = "group:" .. rel
    else
        local _, bottom = NS.Resources.Stack()
        rel = bottom
    end
    local pos
    if rel then
        pos = { point = "TOP", relTo = rel, relPoint = "BOTTOM", x = 0, y = -px, box = true }
    else
        pos = { point = "TOP", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -230 }
    end
    local U = NS.Unlock
    if pos.relTo ~= "UIParent" and U and U.WouldLoop and U.WouldLoop("res:cast", pos.relTo) then
        pos = { point = "TOP", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -230 }
    end
    return pos
end

-- Where the cast bar goes when it is placed "above": its automatic place (one
-- pixel above the top resource bar) while the spec has no extra resources; with
-- them, one pixel above the highest of their groups (the automatic place only
-- knows the resource bars). Returns the position (a new table) and whether it is
-- a hanging place that is to be made a plain one (castbars.cast.toFree).
local function AboveCastPos(tag)
    local x = ExtraTop(tag)
    -- no resource bar at all: its automatic place is the screen centre, where the main
    -- icons are; it hangs from their top instead
    if not x and not NS.Resources.Stack() then x = ResTop(tag) end
    if not x then return { auto = true }, false end
    local pos = { point = "BOTTOM", relTo = x, relPoint = "TOP", x = 0, y = NS.PixelSize(UIParent), box = true }
    local U = NS.Unlock
    if U and U.WouldLoop and U.WouldLoop("res:cast", pos.relTo) then return { auto = true }, false end
    return pos, true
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
    if name == "mana" or name == "stagger" or name == "doomwinds" or name == "dominion" or name == "souls" then
        -- the extra mana / Stagger / Doom Winds / Dominion of Argus / Soul Fragments bar has no place of its own
        -- (Resources.lua R.AutoPos): it sits a pixel above the bar under it, so its signature is that bar's
        -- (the class resource's; the Fury bar's for Soul Fragments, which has no class resource under it)
        local t = NS.db.resources and NS.db.resources[name]
        if t and type(t.pos) == "table" and not t.pos.auto then return ChainSig(t.pos, depth) end
        return "auto|" .. name .. "|" .. tostring(ResSig(name == "souls" and "group:res:power" or "group:res:class", depth + 1))
    end
    if name == "gcd" then
        -- the GCD bar that follows the cast bar has no place of its own: it
        -- hangs from the cast bar, so its signature is that bar's
        local g = NS.db.castbars and NS.db.castbars.gcd
        if type(g) ~= "table" or g.enabled ~= true then return nil end
        if GCDAuto(g) then return "gcd|" .. tostring(ResSig("group:res:cast", depth + 1)) end
        if type(g.pos) == "table" then return ChainSig(g.pos, depth) end
        return nil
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
local function CastOffset(want)
    local U, CB = NS.Unlock, NS.Castbars
    local rec = U and U.extra and U.extra["res:cast"]
    local a = rec and rec.anchor and rec.anchor()
    if not (a and CB and CB.CastPos) then return nil end
    local p = CB.CastPos()
    local rel = U.Resolve(p.relTo, p, a)
    local rx, ry = U.ScreenOffset(rel, p.relPoint or p.point or "CENTER")
    local ok, w, h = pcall(function() return a:GetWidth(), a:GetHeight() end)
    -- (a secret or forbidden size is a refusal like Position.lua's PointXY / RectUI: nil, silent; any other error is reported)
    -- (a secret error value is the silent refusal too, and is tested before any string method touches it)
    if not ok then
        local secret = issecretvalue and issecretvalue(w)
        if not secret and not (type(w) == "string" and (w:find("secret", 1, true) or w:find("forbidden", 1, true))) then
            NS.Error("layouts cast size", w)
        end
    end
    if not (rx and ok and Plain(w) and Plain(h) and Plain(p.x or 0) and Plain(p.y or 0)) then return nil end
    local point = p.point or "CENTER"
    local ox = point:find("LEFT", 1, true) and -w / 2 or (point:find("RIGHT", 1, true) and w / 2 or 0)
    local oy = point:find("TOP", 1, true) and h / 2 or (point:find("BOTTOM", 1, true) and -h / 2 or 0)
    -- (the cast bar and the groups are children of the screen: the same scale)
    -- (want "TOP": the offset of its top middle, for a cast bar hanging under the icons)
    return rx + (p.x or 0) - ox, ry + (p.y or 0) - oy - h / 2 + (want == "TOP" and h or 0), p.relTo or "UIParent"
end

-- is this resource bar (power, class, mana, stagger) shown for this spec? The same
-- rule as Resources.lua IsOn, from its public parts.
local function ResBarOn(key)
    local R = NS.Resources
    local s = NS.db and NS.db.resources
    if not (R and s and s[key] and s[key].enabled and R.SpecOn(key)) then return false end
    if key == "class" then return R.ClassPower() ~= nil end
    if key == "mana" then return R.WantsExtraMana() end
    if key == "stagger" then return R.HasStagger() end
    if key == "doomwinds" then return R.HasDoomWinds ~= nil and R.HasDoomWinds() == true end
    if key == "dominion" then return R.HasDominion ~= nil and R.HasDominion() == true end
    if key == "souls" then return R.HasSouls ~= nil and R.HasSouls() == true end
    return true
end

-- is this place's target one of the cast bar, the GCD bar or a resource bar that is
-- switched off? (it has no place: a group measured from it would be saved at the
-- screen's edge)
local function RefDead(rel)
    local cb = NS.db and NS.db.castbars
    if rel == "group:res:gcd" then return not (cb and cb.gcd and cb.gcd.enabled == true) end
    if rel == "group:res:cast" then return not (cb and cb.cast and cb.cast.enabled == true) end
    local key = type(rel) == "string" and rel:match("^group:res:(%a+)$")
    if key == "power" or key == "class" or key == "mana" or key == "stagger"
        or key == "doomwinds" or key == "dominion" or key == "souls" then return not ResBarOn(key) end
    return false
end

local pend, pendCast, pendTries, timerOn, waits = {}, nil, 0, false, 0
local RunFree
local StaleCheck                                      -- defined with Scan below

-- Asks StaleCheck once more soon (one timer at a time): after a build or a layout
-- has been made plain places, and when the cast bar is laid out or switched on
-- (Castbars.lua Layout, which the options also call). It stops by itself: a check
-- that finds nothing to lay out again asks for nothing more, and a run of checks that
-- each had something to do is cut after RESTALE_MAX: it then stays stopped
-- (restaleHalt) until something new happens: an event (Scan), a build (L.Free), an
-- options change (the Layout hook) or L.Restale. Whatever disagreement is left, it
-- can not keep timers running.
local RESTALE_MAX = 6
local restaleOn, restaleRuns, restaleHalt = false, 0, false
local function Restale(delay)
    if restaleOn or restaleHalt then return end
    restaleOn = true
    C_Timer.After(delay or 0.6, function()
        restaleOn = false
        local ok, again = pcall(StaleCheck)
        if not ok then
            NS.Error("layouts", again)
        elseif again then
            restaleRuns = restaleRuns + 1
            if restaleRuns < RESTALE_MAX then Restale(0.6) else restaleRuns, restaleHalt = 0, true end
        else
            restaleRuns = 0
        end
    end)
end
-- something new happened: look again (and allow the timers again)
local function RestaleNew(delay)
    restaleHalt, restaleRuns = false, 0
    Restale(delay)
end
function L.Restale() RestaleNew(0.4) end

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
            local x, y
            -- a place hanging from the GCD bar or the cast bar while that bar is off has no
            -- target: it would be measured at the screen's edge and saved there. Not freed.
            if not RefDead(e.relTo) then x, y = U.PlacedOffset(gid, point) end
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
        -- mode "auto": the automatic place above the resources (laid as BOTTOM);
        -- mode "hang": under the icons (laid as TOP, so a later look tells the two apart);
        -- mode "up": hanging from the extra resources above the bars (laid as BOTTOM)
        local still = false
        if cast and cast == c.t then
            if c.mode == "auto" then still = CastAuto(cast) else still = IsHang(cast) end
        end
        if cast ~= c.t or cast.pos ~= c.pos or not cast.enabled or not still then
            pendCast = nil
            if cast == c.t and not still then cast.toFree = nil end
        else
            local point = c.mode == "hang" and "TOP" or "BOTTOM"
            local x, y, ref = CastOffset(point)
            if x then
                cast.pos = { point = point, relTo = "UIParent", relPoint = "CENTER", x = x, y = y }
                cast.laid = { point = point, x = x, y = y }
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
        -- a build for another spec, or a cast bar that was laid out for it, may have
        -- left something that hangs from what is not there now: look again
        Restale(0.6)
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
--
-- StaleCheck: The cast bar and the GCD bar are shared by all specs: another spec may
-- have changed what is above the resources since this spec's Buffs and Tracked bars
-- were laid, and the extra resources of a spec are not the other spec's. A group
-- still exactly where the setup put it (laid, or waiting to be) and hanging from the
-- stack gets the place the stack has now; so does a cast bar still exactly where a
-- setup put it (laid, above or below). One the player moved is never touched. A cast
-- bar at its automatic place (switched on later, or reset) in a spec with extra
-- resources would sit on them: it hangs from their top. Returns true when it laid
-- something out again or could not tell yet (the caller asks again).
local castFixing = false
local staleFree = false                               -- L.Free called by StaleCheck itself: nothing new
StaleCheck = function()
    if not (NS.db and NS.SpecReady() and NS.Display and NS.Display.built) then return false end
    if InCombatLockdown() or castFixing then return false end
    local tag = NS.SpecKey()
    local chainTop, unknownChain = ExtraTop(tag)
    -- a moved extra group that can't be measured yet: the answer is not known
    if unknownChain then return true end
    local stale = false
    -- (a cast bar of the player's own is not in the stack: the groups hang from the
    -- top of the extra resources, or stay as they are, never onto a bar that was moved)
    local cs = L.CastState()
    local ownCast = cs.castOn and cs.place == nil
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        local key = g and g.cdmList
        if g and (EXTRA[key] or key == "buffs" or key == "bars") then
            local ref = IsLaid(g) and g.laid.ref or (IsPending(g) and g.pos.relTo) or nil
            if InStackRef(ref) then
                local new
                if EXTRA[key] or not ownCast then
                    new = PosFor(gid, key, tag).relTo
                elseif type(ref) == "string" and ref:find("^group:") and not ref:find("^group:res:") then
                    -- (hung from an extra group that is gone or out of the stack)
                    new = PosFor(gid, key, tag, { castPlace = "free" }).relTo
                end
                if new and new ~= ref and InStackRef(new) then stale = true end
            end
        end
    end
    local cast0 = NS.db.castbars and NS.db.castbars.cast
    if cs.castOn and cast0 and IsLaid(cast0) and type(cast0.laid.ref) == "string" then
        local want
        if cast0.laid.point == "TOP" then
            want = BelowPos(tag).relTo
        else
            -- what AboveCastPos really gives: the extras' top, or the automatic place
            -- (the top resource bar, else the screen)
            local apos, ahang = AboveCastPos(tag)
            want = ahang and apos.relTo or (NS.Resources.Stack() or "UIParent")
        end
        if want ~= cast0.laid.ref then stale = true end
    end
    local did = false
    if stale then
        local ok, rec = pcall(L.Relay, tag, { stack = true })
        if ok and rec then
            did = true
            staleFree = true
            L.Free(rec.gids, { cast = rec.cast ~= nil })
            staleFree = false
        elseif not ok then
            NS.Error("layouts", rec)
        end
    end
    -- the cast bar at its automatic place, with extra resources under it
    if cs.castOn and cast0 and chainTop and CastAuto(cast0) and not cast0.toFree then
        local pos, hang = AboveCastPos(tag)
        if hang then
            cast0.pos, cast0.toFree = pos, NS.CopyTable(pos)
            staleFree = true
            L.Free(nil, { cast = true })
            staleFree = false
            did = true
        end
    end
    if did then
        castFixing = true
        if NS.Resources and NS.Resources.Layout then
            local okR, errR = pcall(NS.Resources.Layout)
            if not okR then NS.Error("layouts stale resources", errR) end
        end
        if NS.Castbars and NS.Castbars.Layout then
            local okC, errC = pcall(NS.Castbars.Layout)
            if not okC then NS.Error("layouts stale castbars", errC) end
        end
        castFixing = false
    end
    return did
end

-- A profile set up before the extra bars (mana, Stagger, Doom Winds, Dominion) were part of
-- the setup's width fit has bars of the fit's width and these at the default. Once per
-- profile (barFit.extras marks it done): an extra bar still at the default width gets the
-- fit's width, off or on. Every record L.Fit makes carries the mark, so a width the
-- player sets to the default afterwards is never changed. A profile with no fit, or no
-- plain width in it, is left as it is. Out of combat only (Scan runs again after it).
local EXTRA_BARS = { "mana", "stagger", "doomwinds", "dominion", "souls" }
local function CatchUpExtras()
    local fit = NS.db and NS.db.barFit
    if type(fit) ~= "table" or fit.extras == true or not Plain(fit.w) or InCombatLockdown() then return end
    local res = NS.db.resources
    local defs = NS.DEFAULTS and NS.DEFAULTS.resources
    if type(res) ~= "table" or type(defs) ~= "table" then return end
    local changed = false
    for _, key in ipairs(EXTRA_BARS) do
        local t, d = res[key], defs[key]
        if type(t) == "table" and type(d) == "table" and Plain(t.width) and Plain(d.width)
            and t.width == d.width and t.width ~= fit.w then
            t.width = fit.w
            changed = true
        end
    end
    fit.extras = true
    if changed then
        if NS.Resources and NS.Resources.Layout then
            local ok, err = pcall(NS.Resources.Layout)
            if not ok then NS.Error("layouts", err) end
        end
        if NS.Unlock and NS.Unlock.QueueSync then
            local ok, err = pcall(NS.Unlock.QueueSync)
            if not ok then NS.Error("layouts", err) end
        end
    end
end

-- The Soul Fragments bar (Devourer) is on by default, so a profile set up before it simply
-- gets it above the Fury bar, over the cast bar, the GCD bar and the buffs. Once per profile
-- (barFit.souls marks it done), on the Devourer spec, out of combat: the stack is laid out
-- again (StackChanged: what hangs above moves up for the new bar; a group the player moved is
-- left alone). The bar gets the fit's width if it still has the default one, unless a fit has
-- already looked at its width (barFit.soulsFit, written by L.Fit: a width set to the default
-- by hand since then is the player's): then only the relay and the mark are done. A profile
-- with no fit, or no plain width in it, is left as it is (nothing moves, no mark). Every
-- L.Fit record keeps both fields.
local function CatchUpSouls()
    local fit = NS.db and NS.db.barFit
    local R = NS.Resources
    if type(fit) ~= "table" or fit.souls == true or not Plain(fit.w) or InCombatLockdown() then return end
    if not (R and R.HasSouls and R.HasSouls() == true) then return end    -- (the spec played has the bar)
    local res = NS.db.resources
    local t = type(res) == "table" and res.souls or nil
    if type(t) ~= "table" then return end
    local defs = NS.DEFAULTS and NS.DEFAULTS.resources
    local d = type(defs) == "table" and defs.souls or nil
    if fit.soulsFit ~= true and type(d) == "table" and Plain(t.width) and Plain(d.width)
        and t.width == d.width and t.width ~= fit.w then
        t.width = fit.w
    end
    fit.souls = true
    if t.enabled == true then
        local ok, err = pcall(L.StackChanged)
        if not ok then NS.Error("layouts", err) end
    elseif R.Layout then
        local ok, err = pcall(R.Layout)
        if not ok then NS.Error("layouts", err) end
    end
end

-- T-153 / T-154: the stack count of an aura icon group sits above its icons (Core.lua version
-- 4) and only that group has room for it. A profile laid out before has its groups at the
-- spacing of an earlier step (none; or the room of every icon group, T-153, which pushed the
-- main and Utility rows down), so the stack is laid out again once for every spec of the
-- profile (roomSpecs marks it with the number STACK_ROOM_MARK, written when the spec is
-- played), out of combat: StackChanged leaves a group the player moved alone and moves one
-- still where the setup put it (a place a earlier catch-up laid counts: Free keeps `laid`).
-- The mark of the T-153 catch-up was `true`, T-154's 2: they do not count, the branch was not
-- released. T-155 (3): the count went onto the border (ABOVERIGHT -2, -5), so the room above the
-- buffs is smaller than the one laid out before. T-156 (4): -2, -2, the room grows by 3 units.
-- T-157 (5): -4, -7, the room shrinks by 5 units against that.
-- T-158 (6): -5, -8, one unit less again.
-- T-221: -2, -8 (the X only: the room is the same, the mark stays 6).
local STACK_ROOM_MARK = 6
local function CatchUpStackRoom()
    local marks = NS.db and NS.db.roomSpecs
    if type(marks) ~= "table" or InCombatLockdown() then return end
    local tag = tostring(NS.SpecKey())
    if marks[tag] == STACK_ROOM_MARK then return end
    marks[tag] = STACK_ROOM_MARK
    local ok, err = pcall(L.StackChanged)
    if not ok then NS.Error("layouts", err) end
end

local function Scan()
    if not (NS.db and NS.SpecReady() and NS.Display and NS.Display.built) then return end
    do
        local okR, errR = pcall(CatchUpStackRoom)
        if not okR then NS.Error("layouts", errR) end
        local okC, errC = pcall(CatchUpExtras)
        if not okC then NS.Error("layouts", errC) end
        local okS, errS = pcall(CatchUpSouls)
        if not okS then NS.Error("layouts", errS) end
    end
    restaleHalt, restaleRuns = false, 0                  -- (an event: something new)
    local ok, again = pcall(StaleCheck)
    if not ok then NS.Error("layouts", again) elseif again then Restale(0.8) end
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
        -- toFree = true: the automatic place above the resources; a table: the
        -- place under the icons it was given (still there, or the mark is dropped)
        if IsHang(cast) then
            if cast.enabled then pendCast = { t = cast, pos = cast.pos, mode = HangMode(cast) } end
        elseif not CastAuto(cast) then
            cast.toFree = nil
        elseif cast.enabled then
            pendCast = { t = cast, pos = cast.pos, mode = "auto" }
        end
    end
    if next(pend) ~= nil or pendCast then
        pendTries = 0
        Kick(0.3)
    end
end

-- The options switch the cast bar on, or put it back to its automatic place, and ask the
-- cast bars to lay out: a cast bar there with extra resources under it is looked at
-- again soon (a hook, so Castbars.lua and Options/Window.lua stay as they are)
if NS.Castbars and type(NS.Castbars.Layout) == "function" then
    -- (not for the layout StaleCheck makes itself)
    hooksecurefunc(NS.Castbars, "Layout", function()
        if not castFixing then RestaleNew(0.6) end
    end)
end

-- L.QueueStackChange (below): a stack change that is asked for again and again (a slider
-- dragged) or in a fight. stackAsk = who asked: the profile's table and the spec. One run
-- 0.2 s after the last call (a call that is not the latest does nothing when its timer
-- ends, so no timer is left waiting); in a fight it is only remembered, and the end of
-- the fight runs it once. A stack that is not the one asked for any more is dropped.
local stackAsk, stackGen = nil, 0
local function RunQueuedStack()
    local ask = stackAsk
    if not ask then return end
    if ask.db ~= NS.db or ask.tag ~= tostring(NS.SpecKey()) then stackAsk = nil; return end
    if InCombatLockdown() then return end        -- (the end of the fight asks again)
    stackAsk = nil
    local ok, err = pcall(L.StackChanged)
    if not ok then NS.Error("layouts", err) end
end

local freeEv = CreateFrame("Frame")
freeEv:RegisterEvent("PLAYER_REGEN_ENABLED")
freeEv:RegisterEvent("PLAYER_ENTERING_WORLD")
freeEv:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
freeEv:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        if next(pend) ~= nil or pendCast then Kick(0.3) end
        RunQueuedStack()                         -- a height change asked for in the fight
        -- a spec change in the fight left the stack as the other spec had it
        C_Timer.After(1, function()
            local ok, err = pcall(Scan)
            if not ok then NS.Error("layouts", err) end
        end)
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
    -- a build or a setup (not the stale check itself) is something new: the checks may run again
    if not staleFree then restaleHalt, restaleRuns = false, 0 end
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
        if cast and cast.enabled and IsHang(cast) then
            pendCast = { t = cast, pos = cast.pos, mode = HangMode(cast) }
        elseif cast and cast.enabled and CastAuto(cast) then
            cast.toFree = true
            pendCast = { t = cast, pos = cast.pos, mode = "auto" }
        end
    end
    if next(pend) ~= nil or pendCast then
        pendTries = 0
        Kick(0.3)
    end
end

-- Unlock mode's "Reset position": put a group (or "res:cast", the cast bar) back at
-- the place a setup or a look laid it at (its `laid` record), as a plain place
-- exactly as L.Free writes it. The caller then asks L.StackChanged, which lays out
-- again whatever hangs from the stack (this group is "laid" again, so it is one of
-- them). Returns false for one that was never laid (the caller uses the default
-- place), in combat, or when the record is not a usable place. Out of combat only.
function L.ResetToLaid(gid)
    if InCombatLockdown() then return false end
    local t, isCast
    if gid == "res:cast" then
        t = NS.db and NS.db.castbars and NS.db.castbars.cast
        isCast = true
    else
        t = NS.Group(gid)
    end
    local l = type(t) == "table" and t.laid
    if type(l) ~= "table" or type(l.point) ~= "string" or not (Plain(l.x) and Plain(l.y)) then return false end
    t.pos = { point = l.point, relTo = "UIParent", relPoint = "CENTER", x = l.x, y = l.y, box = (not isCast) or nil }
    t.toFree = nil
    return true
end

-- (T-507) L.Replace (the groups a build has just made, laid out again): UI/LayoutsBuild.lua, the setup part.

-- A new look has changed sizes: lay out again, in LISTS order, the groups of
-- this spec that are still exactly where the setup put them, and the cast bar
-- if it is (only positions: the style stays as the player and the look have it).
-- They hang from each other again until L.Free has measured them. Returns a
-- record for L.UndoRelay and for L.Free (rec.gids, rec.cast), or nil.
-- opts.stack (L.SetCast): the stack above the resources has changed on purpose (the
-- cast bar moved, the GCD bar came or went), so a Buffs or Tracked bars group that
-- is still where the setup put it is laid out again even though what it hung from
-- was another bar of that stack (the cast bar, the GCD bar, a resource bar or the
-- screen); a group the player moved is never touched.
function L.Relay(tag, opts)
    -- only the spec being played: the groups of another spec have no frames to
    -- measure, and would be left hanging
    if tostring(tag) ~= tostring(NS.SpecKey()) then return nil end
    local rec = { groups = {}, gids = {} }
    -- Decide first, change after: every test reads the places as they are now.
    -- LISTS order, so what a group hangs from (Essential, Buffs) is decided
    -- before it (Utility, Tracked bars).
    local okGroups = {}
    -- opts.stack: the stack above the resources is worked out again. A cast bar that
    -- has a place of the player's own is not part of it (the groups never hang from
    -- a bar that was moved), but the extra resources are: what hung from the cast bar
    -- hangs from their top then. An extra group the player moved is part of the stack
    -- while it is still in the column of the bars (ExtraChain), else it is left out;
    -- when it can't be measured now nothing is changed (the caller asks again).
    local cs = L.CastState()
    local ownCast = cs.castOn and cs.place == nil
    local chainTop, unknownChain = ExtraTop(tag)
    local extrasOK = opts ~= nil and opts.stack == true and not unknownChain
    local lenient = extrasOK and not ownCast
    local function InStack(ref) return InStackRef(ref) end
    -- Buffs and Tracked bars with a cast bar of the player's own (never the moved bar):
    -- one that hung from an extra resource group (or from one that is gone or no longer
    -- in the stack) hangs from the top of the extras now, else from the top resource
    -- bar; when the extras were just changed by L.SetResources (opts.resources), one that
    -- hung from the stack (the cast bar as it was, the resource bars) goes on the extras'
    -- top too. With no extras, and nothing hung from an extra group, they stay as they are.
    local function OwnStack(key, ref)
        if not (extrasOK and ownCast and (key == "buffs" or key == "bars") and type(ref) == "string") then
            return false
        end
        if ref:find("^group:") and not ref:find("^group:res:") then return InStack(ref) end
        return chainTop ~= nil and opts.resources == true and InStack(ref)
    end
    local function WantPos(gid, key, ref)
        if OwnStack(key, ref) then return PosFor(gid, key, tag, { castPlace = "free" }) end
        return PosFor(gid, key, tag)
    end
    -- (the extra resources first: what the others hang from)
    local RELAY = { { key = "resStacks" }, { key = "resTime" } }
    for _, d in ipairs(L.LISTS) do RELAY[#RELAY + 1] = d end
    -- The lowest group of the icons (Essential; Utility when the spec has no Essential)
    -- hangs from the lowest resource bar, or from the screen with no bar: when a setup
    -- changes the resource bars (opts.resources) and the group is still where the setup
    -- put it, it follows the lowest bar (a ref that is a bar or the screen, a new place that
    -- is one too). A group the player moved is not touched (it is neither laid nor pending).
    local function BarRef(ref)
        return ref == "UIParent" or (type(ref) == "string" and ref:find("^group:res:%a+$") ~= nil
            and ref ~= "group:res:cast" and ref ~= "group:res:gcd")
    end
    local function LowestIcons(key)
        return opts ~= nil and opts.resources == true
            and (key == "essential" or (key == "utility" and CdmGroup("essential", tag) == nil))
    end
    for _, d in ipairs(RELAY) do
        local stackable = d.key == "buffs" or d.key == "bars" or EXTRA[d.key] ~= nil
        for _, gid in ipairs(NS.GroupIDs(tag)) do
            local g = NS.Group(gid)
            if g and g.cdmList == d.key and IsLaid(g) then
                local own = OwnStack(d.key, g.laid.ref)
                local new = WantPos(gid, d.key, g.laid.ref)
                if RefOK(g.laid, new.relTo, okGroups)
                    or (LowestIcons(d.key) and BarRef(g.laid.ref) and BarRef(new.relTo))
                    or ((EXTRA[d.key] and extrasOK or lenient or own) and stackable
                        and InStack(g.laid.ref) and InStack(new.relTo)) then
                    okGroups[gid] = true
                    -- (the old tables themselves, not copies: the Undo of a look that laid
                    -- the group out first still finds the table it set)
                    rec.groups[#rec.groups + 1] = { gid = gid, g = g, pos = g.pos, laid = g.laid,
                        toFree = g.toFree, new = new }
                    rec.gids[#rec.gids + 1] = gid
                end
            elseif g and g.cdmList == d.key and IsPending(g)
                and (EXTRA[d.key] and extrasOK or lenient or OwnStack(d.key, g.pos.relTo)
                    or (LowestIcons(d.key) and BarRef(g.pos.relTo))) then
                -- a group that a setup or a look has just laid out and L.Free has not made a
                -- plain place yet (it still hangs from what it was given): the stack
                -- changed under it, so it gets the new place too
                local new = WantPos(gid, d.key, g.pos.relTo)
                local rel = g.pos.relTo
                if (stackable and InStack(rel) and InStack(new.relTo))
                    or (LowestIcons(d.key) and BarRef(rel) and BarRef(new.relTo))
                    or (rel == new.relTo and type(rel) == "string"
                        and okGroups[rel:match("^group:(.+)$") or ""] == true) then
                    okGroups[gid] = true
                    rec.groups[#rec.groups + 1] = { gid = gid, g = g, pos = g.pos, laid = g.laid,
                        toFree = g.toFree, new = new }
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
        if cast.laid.point == "TOP" then
            -- laid under the icons ("below"): under the last row again, from what
            -- it hung from then (a group laid out again, or the lowest resource bar)
            local new = BelowPos(tag)
            -- (what it hangs from has nothing to do with the extra resources: whatever
            -- state they are in, a stack change relays it)
            if RefOK(cast.laid, new.relTo, okGroups) or (opts ~= nil and opts.stack == true) then
                castNew = new
                rec.cast = { t = cast, pos = NS.CopyTable(cast.pos), laid = NS.CopyTable(cast.laid), new = castNew,
                    mode = "hang" }
            end
        else
            -- above the bars: its automatic place, or (the spec has extra resources)
            -- hanging from the highest of them
            local top = ResTop(tag) or "UIParent"
            if RefOK(cast.laid, top, okGroups) or lenient then
                local hang
                castNew, hang = AboveCastPos(tag)
                rec.cast = { t = cast, pos = NS.CopyTable(cast.pos), laid = NS.CopyTable(cast.laid), new = castNew,
                    mode = hang and "up" or "auto" }
            end
        end
    end
    for _, e in ipairs(rec.groups) do e.g.pos = e.new end
    if castNew then
        cast.pos = castNew
        -- (under the icons, or above the extra resources, it is still to be made a
        -- plain place: Free reads this)
        if rec.cast.mode ~= "auto" then cast.toFree = NS.CopyTable(castNew) end
    end
    if #rec.groups == 0 and not rec.cast then return nil end
    return rec
end

-- puts back what L.Relay changed, except for a place the player has set since
function L.UndoRelay(rec)
    if not rec then return end
    local again = {}
    for _, e in ipairs(rec.groups) do
        local g = NS.Group(e.gid)
        if g == e.g and (g.pos == e.new or IsLaid(g) or IsPending(g)) then
            g.pos, g.laid, g.toFree = e.pos, e.laid, e.toFree
            if e.toFree ~= nil then again[#again + 1] = e.gid end    -- it was still to be made a plain place
        end
    end
    if #again > 0 then L.Free(again) end
    local c = rec.cast
    local cast = NS.db and NS.db.castbars and NS.db.castbars.cast
    if c and cast == c.t and (cast.pos == c.new or IsLaid(cast)) then
        cast.pos, cast.laid, cast.toFree = c.pos, c.laid, nil
    end
end

-- (T-507) The cast bar's place and the GCD bar (L.SetCast / L.UndoCast): UI/LayoutsBuild.lua, the setup part.

-- A resource bar has just changed height (the Dominion bar's display): draw the bars
-- again, lay out what still hangs from the stack as the setup left it (a group the player
-- moved is never touched), make those plain places again once the layout has settled, and
-- draw the cast bar (the buffs are measured against its place). Out of combat only.
-- Returns the Relay record for L.UndoStackChange, or nil.
function L.StackChanged()
    if InCombatLockdown() then return nil end
    local function Try(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
    if NS.Resources then Try(NS.Resources.Layout) end
    local okR, rec = pcall(L.Relay, NS.SpecKey(), { stack = true })
    if not okR then NS.Error("layouts", rec); rec = nil end
    if rec then L.Free(rec.gids, { cast = rec.cast ~= nil }) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
    return rec
end

-- The same, asked for in the options: calls within 0.2 s of each other give one
-- L.StackChanged; in a fight it waits for the end of it (PLAYER_REGEN_ENABLED); dropped if
-- the profile or the spec is another one by then. (No record: nothing to undo.)
function L.QueueStackChange()
    stackAsk = { db = NS.db, tag = tostring(NS.SpecKey()) }
    stackGen = stackGen + 1
    local gen = stackGen
    C_Timer.After(0.2, function()
        if gen == stackGen then RunQueuedStack() end
    end)
end

-- puts back what L.StackChanged laid out again (rec may be nil)
function L.UndoStackChange(rec)
    if not rec then return end
    L.UndoRelay(rec)
    local function Try(fn) if fn then local ok, err = pcall(fn) if not ok then NS.Error("layouts", err) end end end
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
end

-- (T-507) Extra resources (L.SizeExtras, L.SetResources / UndoResources), the bars as wide as the icons (L.Fit,
-- Refit, Separate and their Undo) and the build itself (L.Make, L.Build): UI/LayoutsBuild.lua, the setup part
-- (#@module Setup: NairodCDM_Setup, LoadOnDemand), loaded out of combat only by NS.EnsureSetup before any of
-- them is called. The locals of this file that half uses, for it only (read once when it loads; the
-- forward-declared ones are all set by now). Not an API for anything else.
L.K = {
    GroupHasAuras = GroupHasAuras, CdmGroup = CdmGroup, EXTRA = EXTRA, EXTRA_ORDER = EXTRA_ORDER,
    PosFor = PosFor, SlotPos = SlotPos, UtilityStyleSize = UtilityStyleSize,
    Plain = Plain, IsLaid = IsLaid, IsPending = IsPending, RefDead = RefDead,
    CastAuto = CastAuto, IsHang = IsHang, IsFreeSpot = IsFreeSpot, GCDAuto = GCDAuto,
    AboveCastPos = AboveCastPos, BelowPos = BelowPos,
    -- the cast bar waiting to be made a plain place (RunFree's pendCast) is dropped when an undo puts it back
    DropPendCast = function(cast)
        if pendCast and pendCast.t == cast then pendCast = nil end
    end,
}
