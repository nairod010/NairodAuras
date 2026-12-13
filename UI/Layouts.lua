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
        local lx = U.PlacedOffset(id, "LEFT")
        local rx = U.PlacedOffset(id, "RIGHT")
        local _, by = U.PlacedOffset(id, "BOTTOM")
        local _, ty = U.PlacedOffset(id, "TOP")
        return lx, rx, by, ty
    end)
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
    local step = NS.Looks.UtilityStep()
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
    if last == nil or slot then NS.Looks.ScaleStyle(style) end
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
    if slot then
        NS.Styles.WriteSlot(style, slot, NS.Looks.ScreenFactor())
        style.display = display
    else
        ApplyLook(style, key, id, opts)
    end
    Place(id, key, tag, opts, slot)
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
        if NS.Resources and NS.Resources.Layout then pcall(NS.Resources.Layout) end
        if NS.Castbars and NS.Castbars.Layout then pcall(NS.Castbars.Layout) end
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
-- again soon (a hook, so Castbars.lua and Options.lua stay as they are)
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

-- The groups a build has just made (ids), given their default place again for the
-- stack as it is NOW, in LISTS order (what a group hangs from first). A build lays
-- them out while the resource bars are as they were; the picks of the window then
-- switch bars on or off (a bar that is off is no place to hang from: a group left on
-- it would be saved at the screen's edge). Only a group that is not a plain place yet:
-- the ones given, and any group a look has just laid out that Free has not made plain
-- yet (the groups of the spec that hang from a bar that has just gone). Those are made
-- plain places again by Free. opts: castPlace / castGcd, as for Build.
-- Returns how many were laid out again.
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
                g.height = NS.Looks.GCDHeight()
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
    if pendCast and pendCast.t == cast then pendCast = nil end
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
    NS.Looks.ScaleStyle(style)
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

local function CopyList(t)
    local out = {}
    for i, v in ipairs(t) do out[i] = v end
    return out
end

local function SameList(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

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
        if pendCast and pendCast.t == cast then pendCast = nil end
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
            covered = true
            for _, bk in ipairs(BAR_KEYS) do
                -- (a section or a bar this version or profile doesn't have is skipped)
                local sect, dsect = NS.db[bk[1]], NS.DEFAULTS[bk[1]]
                local t = type(sect) == "table" and sect[bk[2]] or nil
                local def = type(dsect) == "table" and type(dsect[bk[2]]) == "table" and dsect[bk[2]].width or nil
                local want = def and (W or NS.Looks.Scaled(def, k, "width")) or nil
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
            local wantW = W or NS.Looks.Scaled(defW, k, "width")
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
            NS.Looks.ScaleStyle(style)
            NS.Styles.WriteSlot(style, slot, NS.Looks.ScreenFactor())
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
