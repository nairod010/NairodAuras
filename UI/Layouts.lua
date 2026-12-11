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
-- tag is the spec to build in. opts.look: see ApplyLook.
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
--   Tracked bars (60 px left of the buffs)   Buffs
--                                            cast bar
--                                            resource bars
--                                            Essential (8 a row)
--                                            Utility (8 a row, icons 5 px smaller)
local function Place(gid, key, tag)
    local g, st = NS.Group(gid), NS.StyleOf(gid)
    local px = NS.PixelSize(UIParent)
    local top, bottom = NS.Resources.Stack()
    -- what sits right above the resources: the cast bar when it's on
    local overRes = NS.db.castbars.cast.enabled and "group:res:cast" or top
    if key == "bars" then
        st.grow = "UP"
        local buffs = CdmGroup("buffs", tag)
        if buffs and buffs ~= gid then
            g.pos = { point = "BOTTOMRIGHT", relTo = "group:" .. buffs, relPoint = "BOTTOMLEFT", x = -60, y = 0, box = true }
        elseif overRes then
            g.pos = { point = "BOTTOMRIGHT", relTo = overRes, relPoint = "TOPLEFT", x = -60, y = px, box = true }
        else
            g.pos = { point = "BOTTOMRIGHT", relTo = "UIParent", relPoint = "CENTER", x = -60, y = -150, box = true }
        end
        return
    end
    st.iconFlow, st.growH = nil, "CENTER"
    if key == "buffs" then
        -- above the cast bar (else the resources); more rows go up
        st.growV = "UP"
        g.pos = overRes and { point = "BOTTOM", relTo = overRes, relPoint = "TOP", x = 0, y = px, box = true }
            or { point = "BOTTOM", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -150, box = true }
        return
    end
    st.growV = "DOWN"
    st.perRow = 8
    local above = key == "utility" and CdmGroup("essential", tag) or nil
    if key == "utility" then
        -- 5 px smaller than the Essential icons (or than its own size)
        local ref = above and NS.StyleOf(above) or st
        local w = (ref.iconWidth or ref.iconSize or 36)
        local h = (ref.iconHeight or ref.iconSize or 36)
        if ref.iconWidth == nil and ref.iconHeight == nil then
            st.iconSize, st.iconWidth, st.iconHeight = math.max(12, w - 5), nil, nil
        else
            st.iconWidth, st.iconHeight = math.max(12, w - 5), math.max(12, h - 5)
        end
    end
    local rel = (above and above ~= gid and ("group:" .. above)) or bottom
    g.pos = rel and { point = "TOP", relTo = rel, relPoint = "BOTTOM", x = 0, y = -px, box = true }
        or { point = "TOP", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -230, box = true }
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
    style.display = display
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

-- One group from `chosen` (a list of entries), rebuilt and positioned.
-- Returns its id and the number of entries added; on an error it is reported
-- and nothing is returned (the group may be half made, as before).
function L.Make(key, name, chosen, tag, opts)
    NS.holdRebuild = true
    local ok, gid, added = pcall(MakeRaw, key, name, chosen, tag, opts)
    NS.holdRebuild = nil
    if not ok then geterrorhandler()(gid) return end
    Rebuild()
    return gid, added
end

-- Several lists in one go, always in build order (LISTS), each with the
-- entries not tracked yet. keys: a list of keys (nil: all four). One rebuild
-- at the end: where a group goes comes from the data (the groups made before
-- it, the resource bars' settings), never from a built frame.
-- Returns { made = { { key, name, gid, added }, ... },
--           entries = total added,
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
    local res = { made = {}, entries = 0, skipped = {} }
    NS.holdRebuild = true
    local ok, err = pcall(function()
        for _, d in ipairs(L.LISTS) do
            if not want or want[d.key] then
                local list, why = L.Entries(d.key)
                if not list then
                    res.aborted = { key = d.key, name = d.name, why = why }
                    return
                end
                local fresh = {}
                for _, e in ipairs(list) do if not NS.HasBar(e, tag) then fresh[#fresh + 1] = e end end
                if #fresh == 0 then
                    res.skipped[#res.skipped + 1] = { key = d.key, name = d.name,
                        reason = #list == 0 and "empty" or "nothing new" }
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
    if #res.made > 0 then Rebuild() end
    return res
end
