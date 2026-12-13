-- Items: the "item" source. An item's cooldown (a potion, a healthstone, a
-- trinket) works like a spell cooldown: the bar empties when the item is used
-- and fills up as it recovers, full and "Ready" when usable. A consumable
-- shows how many you carry in the stacks spot and greys out at none.
-- A bar can follow an equipment slot instead (Trinket 1 / 2: whatever is worn).
--
-- C_Item.GetItemCooldown and GetItemCount carry no secrecy flags
-- (Blizzard_APIDocumentationGenerated/ItemDocumentation.lua): plain values,
-- in combat too.
local ADDON, NS = ...

local I = {}
NS.Items = I

local issecret = issecretvalue or function() return false end
local function Readable(v) return not issecret(v) end

I.bars = {}
I.state = setmetatable({}, { __mode = "k" })
I.SLOTS = { [13] = "Trinket 1", [14] = "Trinket 2" }

function I.Clear() wipe(I.bars) end
function I.Add(bar) I.bars[#I.bars + 1] = bar end

-- the item a bar follows now
function I.ItemOf(cfg)
    if cfg.slot then
        local id = GetInventoryItemID("player", cfg.slot)
        if Readable(id) then return id end
        return nil
    end
    return cfg.itemID
end

local function Call(fn, ...)
    if not fn then return nil end
    local r = { pcall(fn, ...) }
    if not r[1] then return nil end
    return unpack(r, 2)
end

-- Returns "cooldown" | "ready" | "none" (no item: an empty slot).
function I.UpdateBar(bar)
    local cfg = bar.cfg
    local id = I.ItemOf(cfg)
    if not id then
        bar:FeedIdle()
        return "none"
    end
    -- an item's name may only arrive after it was added
    if not cfg.slot and cfg.name and cfg.name:find("^Item %d+$") then
        local ok, name = pcall(C_Item.GetItemNameByID, id)
        if ok and Readable(name) and name then cfg.name = name end
    end
    -- a slot's item can change: keep the icon on what's worn
    local icon = Call(C_Item.GetItemIconByID, id)
    if icon and Readable(icon) then bar:FeedIcon(icon) end

    local start, duration, enabled = Call(C_Item.GetItemCooldown, id)
    local running = Readable(start) and Readable(duration) and type(start) == "number" and type(duration) == "number"
        and start > 0 and duration > 1.5 and enabled ~= false and enabled ~= 0
    local res
    if running then
        bar:FeedCooldown(nil, start, duration)
        res = "cooldown"
    else
        bar:FeedReady()
        res = "ready"
    end

    -- consumables: how many are left (charges included), greyed at none
    if not cfg.slot then
        local n = Call(C_Item.GetItemCount, id, false, true)
        if Readable(n) and type(n) == "number" then
            bar:FeedText("stack", false, tostring(n))
            if n == 0 then bar.icon:SetDesaturated(true) end
        end
    end
    return res
end

function I.UpdateAll()
    for _, bar in ipairs(I.bars) do
        local ok, res = pcall(I.UpdateBar, bar)
        if ok then I.state[bar] = res else NS.Error("item " .. tostring(I.ItemOf(bar.cfg)), res) end
    end
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED",
    "SPELL_UPDATE_COOLDOWN", "PLAYER_ENTERING_WORLD", "GET_ITEM_INFO_RECEIVED" }) do
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then ev:RegisterEvent(e) end
end
-- T-397: events only mark the items dirty; one UpdateAll runs in the OnUpdate below on the same
-- frame, however many events came (SPELL_UPDATE_COOLDOWN comes several times a second in combat)
local dirty = false
ev:SetScript("OnEvent", function()
    dirty = true
end)

-- a cooldown ending raises no event of its own: check twice a second while one runs
local elapsed = 0
ev:SetScript("OnUpdate", function(_, dt)
    if dirty then
        dirty = false
        if #I.bars > 0 then I.UpdateAll() end
    end
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    for _, bar in ipairs(I.bars) do
        if I.state[bar] == "cooldown" then
            I.UpdateAll()
            return
        end
    end
end)
