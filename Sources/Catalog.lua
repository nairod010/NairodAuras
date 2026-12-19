-- Catalog: the list of what the player can add, read from the Cooldown Manager's Tracked Bars and Tracked Buffs.
-- Owner: Tracker (Sources/). Load: core, after Media\Media.lua.
-- Must not: read the Cooldown Manager in combat (it answers empty or from its cache), keep a secret value, write saved settings.
-- Catalog: what the player can add. Reads the Cooldown Manager's Tracked Bars
-- and Tracked Buffs entries (Blizzard's C_CooldownViewer API and the live
-- viewer frames) into plain tables: name, icon and every spell ID the entry
-- can show as an aura. Only plain values are kept; reads happen out of combat.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Media.lua") end    -- (T-505) per-file load mark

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

-- Added in 12.2.0.71330. None is drawn by a viewer of its own: they are pools in
-- the Cooldown Manager's settings (Equipment / Any-spec tabs) whose entries only
-- show up in a viewer once the player moves them into Essential / Utility /
-- Tracked Buffs / Tracked Bars (those lists then carry them too). Rows are
-- added only when the client knows the enum (older clients skip them quietly).
--   cooldown = true : cooldown-like (an item slot / item / spell cooldown)
--   aura = true     : aura-like (a proc buff on the player)
--   groupBuff = true: no cooldown IDs: C_CooldownViewer.GetGroupBuffItems
--   section         : heading for the picker
local NEW_KINDS = {
    { key = "equipActive", enum = "EquipSlotEssential", fallback = 7, title = "Equipped items: on use", cooldown = true, section = "Equipment" },
    { key = "equipPassive", enum = "EquipSlotTracked", fallback = 8, title = "Equipped items: procs", aura = true, section = "Equipment" },
    { key = "anyActive", enum = "SpecAgnosticEssential", fallback = 5, title = "Any spec: potions and stones", cooldown = true, section = "Any spec" },
    { key = "anyPassive", enum = "SpecAgnosticTracked", fallback = 6, title = "Any spec: buffs", aura = true, section = "Any spec" },
    { key = "groupBuffs", enum = "GroupBuff", fallback = 4, title = "Group buffs", aura = true, groupBuff = true, section = "Group buffs" },
}
do
    local E = Enum and Enum.CooldownViewerCategory
    for _, k in ipairs(NEW_KINDS) do
        if type(E) == "table" and type(E[k.enum]) == "number" then C.KINDS[#C.KINDS + 1] = k end
    end
end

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

-- The player's spells the game counts as a totem: the summon fills a totem slot
-- and that slot is its timer (Totems.lua), whatever C_Spell.IsSpellHarmful says
-- about it (it says true for these: it is no debuff on the target). Add a spell
-- here only when it was seen working in the game; nothing is guessed.
local SUMMONS = {
    [205180] = true,    -- Summon Darkglare
    [265187] = true,    -- Summon Demonic Tyrant
    [104316] = true,    -- Call Dreadstalkers
}
C.SUMMONS = SUMMONS
function C.IsSummon(id)
    return type(id) == "number" and Readable(id) and SUMMONS[id] == true
end

-- Spell-category entries (potions, healthstones: one shared cooldown for a
-- whole kind of item), as the Manager's own table has them
-- (CooldownViewerItemData.lua spellCategoryMetadataLookup). item = a fixed item
-- the bar can follow; none for potions (any potion of the kind starts the cooldown).
local SPELL_CATEGORIES = {
    [4] = { name = COOLDOWN_VIEWER_TOOLTIP_POTION_COMBAT_TITLE or "Combat potion", icon = "Interface/ICONS/INV_POTION_114" },
    [30] = { name = COOLDOWN_VIEWER_TOOLTIP_POTION_HEALTH_TITLE or "Health potion", icon = "Interface/ICONS/INV_POTION_54" },
    [1711] = { name = COOLDOWN_VIEWER_TOOLTIP_POTION_HEALTHSTONE_TITLE or "Healthstone", icon = "Interface/ICONS/Warlock_ Healthstone", item = 5512 },
    [2566] = { name = COOLDOWN_VIEWER_TOOLTIP_POTION_DEMONIC_HEALTHSTONE_TITLE or "Demonic Healthstone", icon = "Interface/ICONS/Warlock_ Bloodstone", item = 224464 },
}

-- an equipment slot's label: Trinket 1 / 2, else the worn item's name
local function SlotLabel(slot)
    local label = NS.Items and NS.Items.SLOTS and NS.Items.SLOTS[slot]
    if label then return label end
    local id = GetInventoryItemID("player", slot)
    local ok, n = pcall(C_Item.GetItemNameByID, id or 0)
    if ok and Readable(n) and type(n) == "string" and n ~= "" then return n end
    return "Slot " .. slot
end

-- One entry from its cooldown info. nil when the info can't be read plainly.
-- Equipment cooldown entries carry `slot`; a healthstone carries `itemID`; both
-- are followed by the "item" source. `cooldownLike` says a cooldown bar fits.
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
    -- a known summon, by the entry's own spells (override, tooltip, base), not
    -- the linked ones
    local summon = C.IsSummon(PlainNumber(info.overrideTooltipSpellID)) or C.IsSummon(PlainNumber(info.overrideSpellID))
        or C.IsSummon(PlainNumber(info.spellID))
    -- helper entries the Manager itself hides from view
    local invisible = info.isInvisible
    if Readable(invisible) and invisible == true then return nil end

    -- equipment and any-spec entries (12.2.0.71330)
    local slot = PlainNumber(info.equipSlot)
    local catID = PlainNumber(info.spellCategoryID)
    local E = (Enum and Enum.CooldownViewerCategory) or {}
    local cat = info.category
    -- cooldown-like when its own category is a cooldown one (an equipment /
    -- any-spec entry can only ever be moved among those, never to an aura list)
    local active = Readable(cat) and type(cat) == "number" and
        (cat == E.Essential or cat == E.Utility or cat == E.EquipSlotEssential or cat == E.SpecAgnosticEssential)
    local meta = catID and SPELL_CATEGORIES[catID]
    local itemID = active and meta and meta.item or nil
    -- nothing to follow: an aura entry needs spell IDs; a cooldown one a spell,
    -- an equipment slot or a known item
    if #ids == 0 and not (active and (slot or itemID)) then return nil end

    local harmful = false
    for _, id in ipairs(ids) do
        if C.IsHarmful(id) then
            harmful = true
            break
        end
    end
    local name, icon
    if active and slot then
        name, icon = SlotLabel(slot), GetInventoryItemTexture("player", slot)
    elseif meta then
        name, icon = meta.name, meta.icon
    end
    if ids[1] then
        name = name or C.SpellName(ids[1]) or ("Spell " .. ids[1])
        icon = icon or C.SpellIcon(ids[1])
    end
    local known = info.isKnown
    return {
        id = cooldownID,
        -- the ability itself, for a cooldown bar (ids[1] may be its aura)
        castID = PlainNumber(info.spellID) or ids[1],
        spellID = ids[1],
        spellIDs = ids,
        name = name or ("Entry " .. cooldownID),
        icon = icon or 134400,
        harmful = harmful,
        known = not Readable(known) or known ~= false,
        cooldownLike = active == true,
        -- an equipment cooldown follows the slot (whatever is worn there)
        slot = active and slot or nil,
        itemID = itemID,
        equipSlot = slot,
        buffSlot = PlainNumber(info.buffSlot),
        -- read by NS.AddBar: one of the known summons (C.SUMMONS) -> the totem source
        summon = summon,
        catID = catID,
    }
end

-- The entries a viewer draws now, in its order (it reflects the player's own
-- arrangement); nil when it has none to read.
local function FromViewer(viewerName)
    if not viewerName then return nil end        -- the pools have no viewer of their own
    local v = _G[viewerName]
    if not (C.CanTouch(v) and v.GetChildren) then return nil end
    -- a hidden viewer (the Cooldown Manager is off, say) keeps its old items
    -- until it is shown again: what it holds is not what the player has now
    local okS, shown = pcall(v.IsShown, v)
    if not okS or Readable(shown) == false or shown ~= true then return nil end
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

-- Group buffs (raid buffs like Arcane Intellect) are not cooldown entries: they
-- come from C_CooldownViewer.GetGroupBuffItems as { spellID (the persisted key,
-- shared by every rank), displaySpellID, name, iconID, flags, isKnown }. No
-- cooldownID, so the entry has no `id`; it is an aura on the player, put up by
-- someone else (so a bar made from it must not be "only mine").
local function GroupBuffEntries()
    local CV = C_CooldownViewer
    if not (CV and CV.GetGroupBuffItems) then return {} end
    local ok, items = pcall(CV.GetGroupBuffItems)
    if not ok or type(items) ~= "table" or not Readable(items) then return {} end
    local hide = Enum and Enum.GroupBuffItemFlags and Enum.GroupBuffItemFlags.HideByDefault
    local out, dup = {}, {}
    for _, it in ipairs(items) do
        local sid = type(it) == "table" and Readable(it) and PlainNumber(it.spellID)
        if sid and not dup[sid] then
            dup[sid] = true
            local ids = { sid }
            local disp = PlainNumber(it.displaySpellID)
            if disp and disp ~= sid then ids[2] = disp end
            local nm = it.name
            local flags = PlainNumber(it.flags) or 0
            local known = it.isKnown
            out[#out + 1] = {
                groupBuff = true,
                castID = sid,
                spellID = disp or sid,
                spellIDs = ids,
                name = (Readable(nm) and type(nm) == "string" and nm ~= "" and nm) or C.SpellName(disp or sid) or ("Spell " .. sid),
                icon = PlainNumber(it.iconID) or C.SpellIcon(disp or sid) or 134400,
                harmful = false,
                -- every group buff is listed, as Blizzard's own list does: a
                -- warrior wants to track Arcane Intellect, a spell they can't cast
                known = true,
                unlearned = Readable(known) and known == false,
                hiddenByDefault = hide ~= nil and bit.band(flags, hide) ~= 0,
            }
        end
    end
    return out
end

C.cache, C.cacheAt, C.why = nil, 0, nil
function C.Dirty() C.cacheAt = 0; C.poolDirty = true end

-- one empty list per kind (callers index lists[kind.key] and lists.bars)
local function EmptyLists()
    local out = { bars = {}, buffs = {} }
    for _, kind in ipairs(C.KINDS) do out[kind.key] = out[kind.key] or {} end
    return out
end

-- { bars = {entry...}, buffs = {entry...}, essential, utility, and a list per
-- new kind (equipActive, equipPassive, anyActive, anyPassive, groupBuffs) },
-- and why it may be short. A cooldown entry shows once: in the first list that
-- has it (the four viewer lists come first, so an equipment item the player moved
-- into Essential isn't repeated under "Equipped items").
function C.Lists()
    local now = GetTime()
    if C.cache and (InCombatLockdown() or now - C.cacheAt < 1) then return C.cache, C.why end
    if InCombatLockdown() then return EmptyLists(), "in combat" end
    local CV = C_CooldownViewer
    if not CV then return EmptyLists(), "no Cooldown Manager" end
    local out, taken = {}, {}
    for _, kind in ipairs(C.KINDS) do
        local list, dup = {}, {}
        if kind.groupBuff then
            for _, e in ipairs(GroupBuffEntries()) do
                if not dup[e.castID] then
                    dup[e.castID] = true
                    list[#list + 1] = e
                end
            end
        else
            local ids = FromViewer(kind.viewer)
            if not ids and kind.viewer then
                -- the viewer is hidden or empty (the Cooldown Manager is off):
                -- the player's own layout, as the guide reads it, before the defaults
                local av = C.Available(kind.key)
                if type(av) == "table" then
                    ids = {}
                    for _, e in ipairs(av) do ids[#ids + 1] = e.id end
                end
            end
            for _, id in ipairs(ids or FromCategory(kind)) do
                local e = not dup[id] and not taken[id] and C.Entry(id)
                if e and e.known then
                    dup[id] = true
                    taken[id] = true
                    list[#list + 1] = e
                end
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

-- every cooldown-ID category the Manager's data provider sorts (its own
-- cooldownCategories list), the 12.2.0.71330 ones only where the client has them
local VISIBLE = { "Essential", "Utility", "TrackedBuff", "TrackedBar" }
local ENUM_FALLBACK = { Essential = 0, Utility = 1, TrackedBuff = 2, TrackedBar = 3 }
for _, k in ipairs(C.KINDS) do
    if not k.groupBuff and ENUM_FALLBACK[k.enum] == nil then
        ENUM_FALLBACK[k.enum] = k.fallback
        VISIBLE[#VISIBLE + 1] = k.enum
    end
end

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
    -- group buffs have no layout or order: the game's list as it is
    if kind.groupBuff then
        local list = {}
        for _, e in ipairs(GroupBuffEntries()) do
            list[#list + 1] = e
        end
        return list, "defaults"
    end
    local CV = C_CooldownViewer
    if not (CV and CV.GetCooldownViewerCategorySet and CV.GetCooldownViewerCooldownInfo) then return nil, "no Cooldown Manager" end
    local E = Enum.CooldownViewerCategory or {}
    local F = Enum.CooldownSetSpellFlags
    local hideFlag = F and F.HideByDefault
    local hiddenOf = {
        [E.Essential or 0] = E.HiddenActive or -1, [E.Utility or 1] = E.HiddenActive or -1,
        [E.TrackedBuff or 2] = E.HiddenPassive or -2, [E.TrackedBar or 3] = E.HiddenPassive or -2,
    }
    -- the equipment / any-spec pools hide into themselves (the data provider's
    -- cooldownCategoryToHiddenCategoryMapping)
    for _, name in ipairs(VISIBLE) do
        local v = E[name]
        if type(v) == "number" and hiddenOf[v] == nil then hiddenOf[v] = v end
    end

    -- 1. every entry of the four headings, under its default heading
    local catOf, defaults = {}, {}
    for _, name in ipairs(VISIBLE) do
        local cat = CategoryValue({ enum = name, fallback = ENUM_FALLBACK[name] })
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

-- Every aura the Cooldown Manager lists for the spec played that the player
-- really has (learned): the entries of both aura headings (Tracked Buffs and
-- Tracked Bars) as the game defines them, the ones hidden by default too, in the
-- game's order, each one once, as C.Entry gives them. Nothing of the player's own
-- layout or of what is drawn matters. nil + why when it can't be read (in combat).
function C.AuraPool()
    if InCombatLockdown() then return nil, "in combat" end
    local CV = C_CooldownViewer
    if not (CV and CV.GetCooldownViewerCategorySet) then return nil, "no Cooldown Manager" end
    local out, seen = {}, {}
    for _, key in ipairs({ "buffs", "bars" }) do
        local kind
        for _, k in ipairs(C.KINDS) do if k.key == key then kind = k end end
        local ok, set = pcall(CV.GetCooldownViewerCategorySet, CategoryValue(kind), true)
        if ok and type(set) == "table" and Readable(set) then
            for _, id in ipairs(set) do
                if PlainNumber(id) and not seen[id] then
                    seen[id] = true
                    local e = C.Entry(id)
                    if e and e.known then out[#out + 1] = e end
                end
            end
        end
    end
    return out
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
        summon = C.IsSummon(spellID),
    }
end

-- The spell IDs of the buff a cooldown's spell leaves on you (T-178: the spells for the
-- buff-up swipe, cfg.buffSwipe.ids). From a cooldown entry (a table, or its
-- cooldown ID): the Manager's linkedSpellIDs first, then the entry's own spells;
-- from a bare spell ID: that ID. Plain numbers, no duplicates, {} when nothing is known.
function C.LinkedAuraIDs(entry)
    local out, seen = {}, {}
    local function Take(v)
        v = PlainNumber(v)
        if v and v > 0 and not seen[v] then
            seen[v] = true
            out[#out + 1] = v
        end
    end
    if type(entry) == "number" then
        -- a cooldown ID, if the Manager knows it; else a spell ID
        local CV = C_CooldownViewer
        local ok, info = false, nil
        if CV and CV.GetCooldownViewerCooldownInfo then ok, info = pcall(CV.GetCooldownViewerCooldownInfo, entry) end
        if ok and type(info) == "table" and Readable(info) then
            local linked = info.linkedSpellIDs
            if type(linked) == "table" and Readable(linked) then
                for _, v in ipairs(linked) do Take(v) end
            end
            Take(info.overrideTooltipSpellID)
            Take(info.overrideSpellID)
            Take(info.spellID)
        else
            Take(entry)
        end
        return out
    end
    if type(entry) ~= "table" then return out end
    if type(entry.id) == "number" then
        local linked = C.LinkedAuraIDs(entry.id)
        for _, v in ipairs(linked) do Take(v) end
    end
    for _, v in ipairs(entry.spellIDs or {}) do Take(v) end
    Take(entry.spellID)
    Take(entry.castID)
    return out
end

-- T-182: the debuff a cooldown spell puts on the target.
-- The Cooldown Manager's own aura entries (Tracked Buffs / Tracked Bars of the spec
-- played: C.AuraPool) say which spells leave an aura; the harmful ones, not a summon,
-- are the debuffs. A spell is a debuff spell when its own IDs (the cast spell and the
-- spell the entry is drawn with) are among a harmful aura entry's IDs; only when
-- that finds nothing are the entry's linked IDs tried, against the aura entries' first
-- ID (Wither's entry links Corruption's auras, 146739 / 445474). hasAura is never used
-- (it is wrong for real buffs). Out of combat; the last answer is kept while in combat.
local debuffPool, debuffPoolAt = nil, 0
local function DebuffPool()
    if InCombatLockdown() then return debuffPool end
    local now = GetTime()
    if debuffPool and not C.poolDirty and now - debuffPoolAt < 5 then return debuffPool end
    local list = C.AuraPool()
    if not list then return debuffPool end
    local byPrimary, byAny = {}, {}
    for _, e in ipairs(list) do
        local harmful, summon = false, false
        for _, id in ipairs(e.spellIDs or {}) do
            if C.IsHarmful(id) then harmful = true end
            if C.IsSummon(id) then summon = true end
        end
        if harmful and not summon then
            for i, id in ipairs(e.spellIDs or {}) do
                if i == 1 then byPrimary[id] = byPrimary[id] or e end
                byAny[id] = byAny[id] or e
            end
        end
    end
    -- an empty answer (the Cooldown Manager's data not loaded yet) is not kept
    if #list == 0 then return nil end
    C.poolDirty = false
    debuffPool, debuffPoolAt = { primary = byPrimary, any = byAny }, now
    return debuffPool
end

-- Whether a spell has a real cooldown (more than the global cooldown, or charges).
-- true / false, nil when the game can't say. Out of combat; every read plain-checked.
function C.HasRealCooldown(spellID)
    spellID = PlainNumber(spellID)
    if not spellID then return nil end
    local ch = C_Spell and C_Spell.GetSpellCharges
    if ch then
        local ok, info = pcall(ch, spellID)
        if ok and type(info) == "table" and Readable(info) then
            local mx = info.maxCharges
            if Readable(mx) and type(mx) == "number" and mx > 1 then return true end
        end
    end
    local base = (C_Spell and C_Spell.GetSpellBaseCooldown) or GetSpellBaseCooldown
    if type(base) ~= "function" then return nil end
    local ok, ms = pcall(base, spellID)
    if not ok or not Readable(ms) or type(ms) ~= "number" then return nil end
    return ms > 1500
end

-- entry: a Catalog entry (castID, spellID, spellIDs) or a spell ID.
-- Returns { ids = {aura IDs}, cooldown = true/false/nil->true } or nil when the spell
-- puts no debuff on the target (or the game can't say now). `cooldown` is true
-- when it has a real cooldown OR the game can't tell (the normal cooldown look).
function C.DebuffOf(entry)
    local mine, linked = {}, {}
    local function Take(v)
        v = PlainNumber(v)
        if v then mine[#mine + 1] = v end
    end
    if type(entry) == "table" then
        if entry.summon or entry.slot or entry.itemID then return nil end
        Take(entry.castID)
        Take(entry.spellID)
        if entry.spellIDs then
            Take(entry.spellIDs[1])
            for i = 2, #entry.spellIDs do
                local v = PlainNumber(entry.spellIDs[i])
                if v then linked[#linked + 1] = v end
            end
        end
    else
        Take(entry)
    end
    if #mine == 0 then return nil end
    for _, id in ipairs(mine) do
        if C.IsSummon(id) then return nil end
    end
    local pool = DebuffPool()
    if not pool then return nil end
    local hit
    for _, id in ipairs(mine) do hit = hit or pool.primary[id] end
    for _, id in ipairs(mine) do hit = hit or pool.any[id] end
    for _, id in ipairs(linked) do hit = hit or pool.primary[id] end
    if not hit then return nil end
    local ids, seen = {}, {}
    for _, id in ipairs(hit.spellIDs or {}) do
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    for _, id in ipairs(mine) do
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    local real
    for _, id in ipairs(mine) do
        real = C.HasRealCooldown(id)
        if real ~= nil then break end
    end
    return { ids = ids, cooldown = real ~= false }
end

-- (T-534) /ncdm debug's DescribeFlags (the plain flags of a Cooldown Manager entry) moved to Debug/Report.lua.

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

----------------------------------------------------------------------------
-- (T-791) Bloodlust: the spell IDs of the lust buffs and of the debuffs they leave. Plain constants, nothing is read
-- from the game here. Source: Scout's brief T-788 (Wowhead / warcraft.wiki.gg; the buff ID is the cast ID).
-- An aura entry for the "Bloodlust" group is { spellID = NS.LustMainID(), spellIDs = NS.LUST_BUFFS, mineOnly = false }:
-- the game's container shows whichever of these is on the player (Sources/Container/Buttons.lua GroupOptions), the icon
-- is the aura's own, so it follows the variant that is up.
----------------------------------------------------------------------------

-- Buffs on the player, current ones first, then the drums. Ordered (the first is the one the entry is named after).
NS.LUST_BUFFS = {
    2825,       -- Bloodlust (Shaman, Horde): 30 % haste, 40 s
    32182,      -- Heroism (Shaman, Alliance)
    80353,      -- Time Warp (Mage)
    264667,     -- Primal Rage (Hunter pet; the buff lands on the whole group)
    466904,     -- Harrier's Cry (Hunter, the variant without a pet)
    390386,     -- Fury of the Aspects (Evoker)
    1243972,    -- Void-touched Drums (Midnight leatherworking): 15 % haste, 40 s
    444257,     -- Thunderous Drums (The War Within)
    381301,     -- Feral Hide Drums (Dragonflight)
    309658,     -- Drums of Deathly Ferocity (Shadowlands)
    256740,     -- Drums of the Maelstrom (Battle for Azeroth)
    230935,     -- Drums of the Mountain (Legion)
    178207,     -- Drums of Fury (Warlords of Draenor)
    146555,     -- Drums of Rage (Mists of Pandaria; the tooltip says allies above level 50 are not affected)
    -- Left out on purpose: Ancient Hysteria 90355 and Netherwinds 160452 (hunter pet lusts, removed from the game; Primal
    -- Rage replaced them).
}

-- The "lust is on cooldown" debuffs on the player (10 min each). Blizzard marks Sated and Exhaustion as never-secret
-- (Blizzard_AuraContainerUtil.lua), so the game's container can show them in combat; the others may not be (check
-- NS.Auras.VisibleInCombat before sending the whole list to the container).
NS.LUST_DEBUFFS = {
    57724,      -- Sated (Bloodlust, Primal Rage; the brief could not confirm a separate Harrier's Cry debuff, its tooltip
                -- reports "Sated")
    57723,      -- Exhaustion (Heroism, drums)
    80354,      -- Temporal Displacement (Time Warp)
    390435,     -- Exhaustion (Fury of the Aspects)
    264689,     -- Fatigued (Hunter pet, Primal Rage era)
}

-- The Shaman lust of the player's faction, for the entry's idle icon and name: Bloodlust (Horde) or Heroism (Alliance).
-- UnitFactionGroup("player") is a plain string; anything else (nil, Neutral) falls back to Bloodlust.
function NS.LustMainID()
    local ok, faction = pcall(UnitFactionGroup, "player")
    if ok and not issecret(faction) and faction == "Alliance" then return 32182 end
    return 2825
end

-- (T-835) SUGGESTIONS only since the debuff counters tab: this list no longer drives the engine. The counters a player has are
-- saved per spec tag in NS.db.debuffCounters (Features/DebuffCount.lua K.List); Doom is seeded there by the v16 migration
-- (Core/Data.lua, same ids as below). The options page offers the entry of the current spec as a "suggested" row.
-- (T-800) Debuffs the player puts on enemies, keyed by spec ID (not the spec tag the saved counters use).
-- icon = the file ID of the entry's icon; spellIDs = every aura ID that counts as the debuff (the engine-side filter takes any).
-- Demonology (266) Doom: 460551 is the talent / passive (Demonbolt spending a Demonic Core inflicts Doom, 20 s, Hand of Gul'dan
-- shortens it by 3 s), 460553 is the "Doom" curse shown with 20 s on the enemy (most likely the debuff), 603 is the old Doom spell.
-- Sources: nether.wowhead.com tooltip service (live data) for 460551 / 460553 / 603, the Wowhead spell pages for 603 and 460551,
-- Icy Veins and Method Demonology guides, warcraft.wiki.gg. NOT yet confirmed on the 12.2 PTR: the user checks with /ncdm doom.
NS.DEBUFF_COUNT = {
    [266] = { icon = 136122, spellIDs = { 460553, 603, 460551 } },
}
