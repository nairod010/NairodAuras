-- Talents: a bar's load condition "only while this talent is taken".
-- Reads the active talent loadout (C_ClassTalents / C_Traits): every node of
-- the spec's tree, which entry is chosen, and the hero tree in use. Talents
-- only change out of combat; the scan is cached and redone on talent events,
-- then the bars are rebuilt so the condition takes effect.
local ADDON, NS = ...

local T = {}
NS.Talents = T

local issecret = issecretvalue or function() return false end

local function Call(fn, ...)
    if not fn then return nil end
    local ok, a = pcall(fn, ...)
    if ok and not issecret(a) then return a end
    return nil
end

-- { taken = { [spellID] = true }, seen = { [spellID] = true }, entries = { { spellID, taken } } }
-- Only API reads of the tree: names, icons and sorting are left to T.List
-- (the talent picker), so the load checks stay cheap.
function T.Scan()
    if T.cache then return T.cache end
    local CT, TR = C_ClassTalents, C_Traits
    local out = { entries = {}, taken = {}, seen = {} }
    local configID = CT and Call(CT.GetActiveConfigID)
    local config = configID and TR and Call(TR.GetConfigInfo, configID)
    if not (config and type(config.treeIDs) == "table") then
        T.cache = out
        return out
    end
    local subActive = {}
    local function SubTreeActive(id)
        if subActive[id] == nil then
            local info = Call(TR.GetSubTreeInfo, configID, id)
            subActive[id] = info ~= nil and info.isActive == true
        end
        return subActive[id]
    end
    for _, treeID in ipairs(config.treeIDs) do
        for _, nodeID in ipairs(Call(TR.GetTreeNodes, treeID) or {}) do
            local node = Call(TR.GetNodeInfo, configID, nodeID)
            if node and node.ID and node.ID ~= 0 and type(node.entryIDs) == "table" then
                local rankOn = (node.activeRank or 0) > 0 and (not node.subTreeID or SubTreeActive(node.subTreeID))
                local activeEntry = node.activeEntry and node.activeEntry.entryID
                for _, entryID in ipairs(node.entryIDs) do
                    local entry = Call(TR.GetEntryInfo, configID, entryID)
                    local def = entry and entry.definitionID and Call(TR.GetDefinitionInfo, entry.definitionID)
                    local spellID = def and (def.spellID or def.overriddenSpellID)
                    if type(spellID) == "number" and spellID > 0 and not out.seen[spellID] then
                        out.seen[spellID] = true
                        -- a choice node counts only for the entry picked
                        local taken = rankOn and (activeEntry == nil or activeEntry == entryID)
                        if taken then out.taken[spellID] = true end
                        out.entries[#out.entries + 1] = { spellID = spellID, taken = taken }
                    end
                end
            end
        end
    end
    T.cache = out
    return out
end

-- the picker's list: { { spellID, name, icon, taken }, ... } sorted by name
function T.List()
    local scan = T.Scan()
    if scan.list then return scan.list end
    local list = {}
    for _, e in ipairs(scan.entries) do
        list[#list + 1] = {
            spellID = e.spellID,
            name = NS.Catalog.SpellName(e.spellID) or ("Spell " .. e.spellID),
            icon = NS.Catalog.SpellIcon(e.spellID) or 134400,
            taken = e.taken,
        }
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    scan.list = list
    return list
end

-- Whether a talent (by spell ID) is taken. A spell that isn't in the tree
-- (typed by hand) counts when the character knows it.
function T.Has(spellID)
    if not spellID then return true end
    local scan = T.Scan()
    if scan.seen[spellID] then return scan.taken[spellID] == true end
    local SB = C_SpellBook
    if SB and SB.IsSpellKnown and Call(SB.IsSpellKnown, spellID) == true then return true end
    if IsPlayerSpell and Call(IsPlayerSpell, spellID) == true then return true end
    return false
end

-- a bar's load condition (none = always)
function T.Pass(cfg)
    return cfg.talent == nil or T.Has(cfg.talent)
end

-- Talent changes: forget the scan and rebuild once things settle.
-- Talents can't change in combat: events there (and SPELLS_CHANGED, which
-- fires on every proc) are ignored or wait for combat to end.
local pending, afterCombat = false, false
local function Changed()
    if InCombatLockdown() then
        afterCombat = true
        return
    end
    T.cache = nil
    if pending then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        T.cache = nil
        -- rebuild only when a bar's load result changed (a rebuild resets bars)
        if NS.Display and NS.Display.LoadChanged and NS.Display.LoadChanged() then NS.Display.Rebuild() end
        if NS.Options and NS.Options.Refresh then NS.Options.Refresh() end
    end)
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "ACTIVE_COMBAT_CONFIG_CHANGED",
    "TRAIT_NODE_CHANGED", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_REGEN_ENABLED" }) do
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then
        -- only our own spec change matters: other players' don't wake us
        if e == "PLAYER_SPECIALIZATION_CHANGED" then ev:RegisterUnitEvent(e, "player") else ev:RegisterEvent(e) end
    end
end
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        if not afterCombat then return end
        afterCombat = false
    end
    Changed()
end)
