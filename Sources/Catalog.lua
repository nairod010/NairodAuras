-- Catalog: what the player can add. Reads the Cooldown Manager's Tracked Bars
-- and Tracked Buffs entries (Blizzard's C_CooldownViewer API and the live
-- viewer frames) into plain tables: name, icon and every spell ID the entry
-- can show as an aura. Only plain values are kept; reads happen out of combat.
local ADDON, NS = ...

local C = {}
NS.Catalog = C

local issecret = issecretvalue or function() return false end
local function Readable(v) return not issecret(v) end
C.Readable = Readable

-- category -> the viewer frame that draws it
-- cooldown = true: entries added from it become cooldown bars
C.KINDS = {
    { key = "bars", enum = "TrackedBar", fallback = 3, viewer = "BuffBarCooldownViewer", title = "Tracked Bars" },
    { key = "buffs", enum = "TrackedBuff", fallback = 2, viewer = "BuffIconCooldownViewer", title = "Tracked Buffs" },
    { key = "essential", enum = "Essential", fallback = 0, viewer = "EssentialCooldownViewer", title = "Essential cooldowns", cooldown = true },
    { key = "utility", enum = "Utility", fallback = 1, viewer = "UtilityCooldownViewer", title = "Utility cooldowns", cooldown = true },
}

local function CategoryValue(kind)
    local E = Enum and Enum.CooldownViewerCategory
    local v = E and E[kind.enum]
    if type(v) == "number" and Readable(v) then return v end
    return kind.fallback
end

-- Whether addon code may touch a game frame right now.
function C.CanTouch(frame)
    if type(frame) ~= "table" then return false end
    if type(frame.CanBeAccessedInContext) ~= "function" then return true end
    local ok, yes = pcall(frame.CanBeAccessedInContext, frame)
    -- CanBeAccessedInContext is flagged SecretReturnsForAspect(ObjectSecurity)
    return ok and Readable(yes) and yes == true
end

local function PlainNumber(v)
    if Readable(v) and type(v) == "number" and v > 0 then return v end
    return nil
end

function C.SpellName(id)
    local ok, n = pcall(C_Spell.GetSpellName, id)
    if ok and Readable(n) and type(n) == "string" and n ~= "" then return n end
    return nil
end

function C.SpellIcon(id)
    local ok, t = pcall(C_Spell.GetSpellTexture, id)
    if ok and t ~= nil and Readable(t) then return t end
    return nil
end

function C.IsHarmful(id)
    if not (C_Spell and C_Spell.IsSpellHarmful) then return false end
    local ok, v = pcall(C_Spell.IsSpellHarmful, id)
    return ok and Readable(v) and v == true
end

-- One entry from its cooldown info. nil when the info can't be read plainly.
function C.Entry(cooldownID)
    local CV = C_CooldownViewer
    if not (CV and CV.GetCooldownViewerCooldownInfo) then return nil end
    local ok, info = pcall(CV.GetCooldownViewerCooldownInfo, cooldownID)
    if not ok or type(info) ~= "table" or not Readable(info) then return nil end

    local ids, seen = {}, {}
    local function Take(v)
        v = PlainNumber(v)
        if v and not seen[v] then
            seen[v] = true
            ids[#ids + 1] = v
        end
    end
    -- the spell the entry is drawn with goes first: it names the bar
    Take(info.overrideTooltipSpellID)
    Take(info.overrideSpellID)
    Take(info.spellID)
    local linked = info.linkedSpellIDs
    if type(linked) == "table" and Readable(linked) then
        for _, v in ipairs(linked) do Take(v) end
    end
    if #ids == 0 then return nil end

    local harmful = false
    for _, id in ipairs(ids) do
        if C.IsHarmful(id) then
            harmful = true
            break
        end
    end
    local known = info.isKnown
    return {
        id = cooldownID,
        -- the ability itself, for a cooldown bar (ids[1] may be its aura)
        castID = PlainNumber(info.spellID) or ids[1],
        spellID = ids[1],
        spellIDs = ids,
        name = C.SpellName(ids[1]) or ("Spell " .. ids[1]),
        icon = C.SpellIcon(ids[1]) or 134400,
        harmful = harmful,
        known = not Readable(known) or known ~= false,
    }
end

-- The entries a viewer draws now, in its order (it reflects the player's own
-- arrangement); nil when it has none to read.
local function FromViewer(viewerName)
    local v = _G[viewerName]
    if not (C.CanTouch(v) and v.GetChildren) then return nil end
    local found = {}
    local function Take(child)
        if not C.CanTouch(child) then return end
        -- an item frame in use has a place in the layout; a recycled one
        -- (the pool's spare) has none and may still hold an old ID
        local id, order = child.cooldownID, PlainNumber(child.layoutIndex)
        if PlainNumber(id) and order then
            found[#found + 1] = { id = id, order = order }
        end
    end
    local pool = v.itemFramePool
    if type(pool) == "table" and type(pool.EnumerateActive) == "function" then
        -- only the frames the viewer is using now
        for child in pool:EnumerateActive() do Take(child) end
    else
        for _, child in ipairs({ v:GetChildren() }) do Take(child) end
    end
    if #found == 0 then return nil end
    table.sort(found, function(a, b) return a.order < b.order end)
    local ids = {}
    for i, f in ipairs(found) do ids[i] = f.id end
    return ids
end

-- Blizzard's default set for a category, when the viewer shows nothing.
local function FromCategory(kind)
    local CV = C_CooldownViewer
    if not (CV and CV.GetCooldownViewerCategorySet) then return {} end
    local ok, set = pcall(CV.GetCooldownViewerCategorySet, CategoryValue(kind))
    if not ok or type(set) ~= "table" or not Readable(set) then return {} end
    local ids = {}
    for _, id in ipairs(set) do
        if PlainNumber(id) then ids[#ids + 1] = id end
    end
    return ids
end

C.cache, C.cacheAt, C.why = nil, 0, nil
function C.Dirty() C.cacheAt = 0 end

-- { bars = {entry...}, buffs = {entry...} }, and why it may be short.
function C.Lists()
    local now = GetTime()
    if C.cache and (InCombatLockdown() or now - C.cacheAt < 1) then return C.cache, C.why end
    if InCombatLockdown() then return { bars = {}, buffs = {} }, "in combat" end
    local CV = C_CooldownViewer
    if not CV then return { bars = {}, buffs = {} }, "no Cooldown Manager" end
    local out = {}
    for _, kind in ipairs(C.KINDS) do
        local list, dup = {}, {}
        for _, id in ipairs(FromViewer(kind.viewer) or FromCategory(kind)) do
            local e = not dup[id] and C.Entry(id)
            if e and e.known then
                dup[id] = true
                list[#list + 1] = e
            end
        end
        out[kind.key] = list
    end
    C.cache, C.cacheAt, C.why = out, now, nil
    return out, nil
end

-- Only what a Cooldown Manager viewer shows now (key: "essential" | "utility"
-- | "buffs" | "bars"), in its order: no fallback to the game's default set.
-- nil + why when it can't be read.
function C.Displayed(key)
    if InCombatLockdown() then return nil, "in combat" end
    for _, kind in ipairs(C.KINDS) do
        if kind.key == key then
            local out, dup = {}, {}
            for _, id in ipairs(FromViewer(kind.viewer) or {}) do
                local e = not dup[id] and C.Entry(id)
                if e and e.known then
                    dup[id] = true
                    out[#out + 1] = e
                end
            end
            return out
        end
    end
    return nil, "unknown list"
end

-- What the Cooldown Manager has under a heading (key: "essential" |
-- "utility" | "buffs" | "bars") in the layout you use for this spec, whether
-- or not the Manager is turned on: learned entries only, in its order.
-- Worked out like the Manager does it (CooldownViewerSettingsDataProvider /
-- LayoutManager), reading its tables only, never calling what writes them:
--   1. every entry of the four headings, each under its default heading
--      (or the hidden one when the game hides it by default);
--   2. your layout's own moves (layout.cooldownInfo[id].category) and order
--      (layout.orderedCooldownIDs), entries missing from it at the end;
--   3. the layout: the active one if it's for this spec, else the one you
--      used last for this spec, else the first saved for it, else none (the
--      game's defaults).
-- Returns entries and the layout's name (or "defaults"), or nil + why.

local VISIBLE = { "Essential", "Utility", "TrackedBuff", "TrackedBar" }

local function SpecLayout()
    local S = CooldownViewerSettings
    local lm = type(S) == "table" and rawget(S, "layoutManager") or nil
    if type(lm) ~= "table" or type(rawget(lm, "layouts")) ~= "table" then return nil end
    local okT, tag = pcall(CooldownViewerUtil and CooldownViewerUtil.GetCurrentClassAndSpecTag)
    if not okT or tag == nil then return nil end
    local layouts = lm.layouts
    local active = rawget(lm, "activeLayoutID") and layouts[lm.activeLayoutID]
    if type(active) == "table" and active.classAndSpecTag == tag then return active end
    local last = type(rawget(lm, "lastActiveLayoutIDsPerSpec")) == "table" and lm.lastActiveLayoutIDsPerSpec[tag]
    if last == 0 then return nil end                    -- you picked the default layout
    if last and type(layouts[last]) == "table" then return layouts[last] end
    for _, layout in pairs(layouts) do
        if type(layout) == "table" and layout.classAndSpecTag == tag then return layout end
    end
    return nil
end

local function LayoutName(layout)
    if not layout then return "defaults" end
    if type(layout.layoutName) == "string" and layout.layoutName ~= "" then return layout.layoutName end
    return "your layout"
end

function C.Available(key)
    if InCombatLockdown() then return nil, "in combat" end
    local kind
    for _, k in ipairs(C.KINDS) do if k.key == key then kind = k end end
    if not kind then return nil, "unknown list" end
    local CV = C_CooldownViewer
    if not (CV and CV.GetCooldownViewerCategorySet and CV.GetCooldownViewerCooldownInfo) then return nil, "no Cooldown Manager" end
    local E = Enum.CooldownViewerCategory or {}
    local F = Enum.CooldownSetSpellFlags
    local hideFlag = F and F.HideByDefault
    local hiddenOf = {
        [E.Essential or 0] = E.HiddenActive or -1, [E.Utility or 1] = E.HiddenActive or -1,
        [E.TrackedBuff or 2] = E.HiddenPassive or -2, [E.TrackedBar or 3] = E.HiddenPassive or -2,
    }

    -- 1. every entry of the four headings, under its default heading
    local catOf, defaults = {}, {}
    for _, name in ipairs(VISIBLE) do
        local cat = CategoryValue({ enum = name, fallback = ({ Essential = 0, Utility = 1, TrackedBuff = 2, TrackedBar = 3 })[name] })
        local ok, set = pcall(CV.GetCooldownViewerCategorySet, cat, true)
        if ok and type(set) == "table" and Readable(set) then
            for _, id in ipairs(set) do
                if PlainNumber(id) and catOf[id] == nil then
                    local okI, info = pcall(CV.GetCooldownViewerCooldownInfo, id)
                    local c = cat
                    if okI and type(info) == "table" then
                        local flags = PlainNumber(info.flags) or 0
                        if hideFlag and bit.band(flags, hideFlag) ~= 0 then c = hiddenOf[cat] or c end
                    end
                    catOf[id] = c
                    defaults[#defaults + 1] = id
                end
            end
        end
    end

    -- 2. your layout's moves and order
    local layout = SpecLayout()
    local order = defaults
    if layout then
        local moves = type(layout.cooldownInfo) == "table" and layout.cooldownInfo or {}
        for id, block in pairs(moves) do
            local c = type(block) == "table" and tonumber(block.category)
            if c and catOf[id] ~= nil then catOf[id] = c end
        end
        if type(layout.orderedCooldownIDs) == "table" then
            order = {}
            local placed = {}
            for _, id in ipairs(layout.orderedCooldownIDs) do
                if catOf[id] ~= nil and not placed[id] then
                    placed[id] = true
                    order[#order + 1] = id
                end
            end
            for _, id in ipairs(defaults) do
                if not placed[id] then order[#order + 1] = id end
            end
        end
    end

    -- 3. this heading's entries, learned now (read fresh)
    local want = CategoryValue(kind)
    local out = {}
    for _, id in ipairs(order) do
        if catOf[id] == want then
            local e = C.Entry(id)
            if e and e.known then out[#out + 1] = e end
        end
    end
    return out, LayoutName(layout)
end

function C.InTrackedBars(cooldownID)
    if not cooldownID then return false end
    for _, e in ipairs(C.Lists().bars) do
        if e.id == cooldownID then return true end
    end
    return false
end

-- An item, by ID (its name may need a moment to load: a placeholder until then).
function C.FromItem(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local okN, name = pcall(C_Item.GetItemNameByID, itemID)
    if not (okN and Readable(name) and name) then
        if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
        name = "Item " .. itemID
    end
    local okI, icon = pcall(C_Item.GetItemIconByID, itemID)
    return { itemID = itemID, name = name, icon = (okI and Readable(icon) and icon) or 134400 }
end

-- an equipment slot (13 / 14: the trinkets), following whatever is worn
function C.FromSlot(slot)
    local name = NS.Items.SLOTS[slot] or ("Slot " .. slot)
    local id = GetInventoryItemID("player", slot)
    local okI, icon = pcall(C_Item.GetItemIconByID, id or 0)
    return { slot = slot, name = name, icon = (id and okI and Readable(icon) and icon) or GetInventoryItemTexture("player", slot) or 134400 }
end

-- A bar made from a bare spell ID (no Cooldown Manager entry needed).
function C.FromSpell(spellID)
    spellID = tonumber(spellID)
    if not spellID or not C.SpellName(spellID) then return nil end
    return {
        spellID = spellID,
        castID = spellID,
        spellIDs = { spellID },
        name = C.SpellName(spellID),
        icon = C.SpellIcon(spellID) or 134400,
        harmful = C.IsHarmful(spellID),
    }
end

----------------------------------------------------------------------------
-- Fuzzy finder: the query's letters in order, anywhere in the name ("swp"
-- finds Shadow Word: Pain). Matches at word starts and runs of letters in a
-- row rank higher, gaps and long names lower; a plain substring wins.
----------------------------------------------------------------------------

local WORD_BREAK = "[%s%-:'%(%)%[%],%.]"

-- score (higher = better) and the matched byte positions, or nil
function C.Fuzzy(query, text)
    if query == "" then return 0, {} end
    local s = text:lower()
    local n, qi, last, run, score = #query, 1, 0, 0, 0
    local pos = {}
    for i = 1, #s do
        local ch = s:sub(i, i)
        if ch == query:sub(qi, qi) then
            local bonus = 1
            local prev = i > 1 and s:sub(i - 1, i - 1) or " "
            if i == 1 then bonus = bonus + 8
            elseif prev:find(WORD_BREAK) then bonus = bonus + 6 end
            if last > 0 and last == i - 1 then
                run = run + 1
                bonus = bonus + 3 * run
            else
                run = 0
                if last > 0 then score = score - math.min(i - last - 1, 6) * 0.5 end
            end
            score = score + bonus
            pos[#pos + 1] = i
            last = i
            qi = qi + 1
            if qi > n then break end
        end
    end
    if qi <= n then return nil end
    if s:find(query, 1, true) then score = score + 10 end
    return score - #s * 0.05, pos
end

-- Every Cooldown Manager entry matching `query` (any case; spaces ignored;
-- digits also match spell IDs), best first:
-- { { entry, kind, score, pos, added }, ... }, and why the list may be short.
-- isAdded(entry) -> whether the player already has a bar for it.
function C.Search(query, isAdded)
    local q = (query or ""):lower():gsub("%s+", "")
    local lists, why = C.Lists()
    local out, order = {}, 0
    for _, kind in ipairs(C.KINDS) do
        for _, e in ipairs(lists[kind.key] or {}) do
            order = order + 1
            local score, pos = C.Fuzzy(q, e.name or "")
            if not score and q:match("^%d+$") then
                for _, id in ipairs(e.spellIDs or {}) do
                    if tostring(id):find(q, 1, true) then score, pos = 5, {} break end
                end
            end
            if score then
                local added = isAdded and isAdded(e) or false
                out[#out + 1] = { entry = e, kind = kind, score = score, pos = pos, added = added, order = order }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.added ~= b.added then return not a.added end      -- not yet added first
        if a.score ~= b.score then return a.score > b.score end
        return a.order < b.order                               -- then the Manager's order
    end)
    return out, why
end

-- `text` with the bytes at `pos` coloured (only plain ASCII letters, so a
-- colour code never lands inside a multi-byte character)
function C.Highlight(text, pos, color)
    if not pos or #pos == 0 then return text end
    local mark = {}
    for _, i in ipairs(pos) do
        local b = text:byte(i)
        if b and b < 128 then mark[i] = true end
    end
    local out = {}
    for i = 1, #text do
        local ch = text:sub(i, i)
        out[#out + 1] = mark[i] and ("|cff" .. color .. ch .. "|r") or ch
    end
    return table.concat(out)
end
