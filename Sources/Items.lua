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

-- T-403: a pass from an event or the sweep (soft) leaves a bar alone whose state is the one it was
-- fed: the same item on cooldown with the same plain start and length, or ready again. Only plain
-- numbers are compared (after issecret said so); anything else feeds, as before. A forced pass
-- (I.UpdateAll() with no argument: the callers that rebuild bars) clears the memory first.
-- Memory: bar.itSigState ("cd" | "ready"), itSigId, itSigStart, itSigLen, itSigCfg; bar.itEnd is
-- the plain end of a running cooldown (the sweep looks at the bar once that time has come).
local soft = false
local countDue = true       -- the bag changed (or a forced pass): the counts are asked again

-- Returns "cooldown" | "ready" | "none" (no item: an empty slot).
function I.UpdateBar(bar)
    local cfg = bar.cfg
    local id = I.ItemOf(cfg)
    bar.itEnd = nil
    if not id then
        bar.itSigState = nil
        bar:FeedIdle()
        return "none"
    end
    -- an item's name may only arrive after it was added
    if not cfg.slot and cfg.name and cfg.name:find("^Item %d+$") then
        local ok, name = pcall(C_Item.GetItemNameByID, id)
        if ok and Readable(name) and name then cfg.name = name end
    end
    -- a slot's item can change: keep the icon on what's worn (an item's own icon does not change)
    if cfg.slot or not soft then
        local okI, icon = pcall(C_Item.GetItemIconByID, id)
        if okI and icon and Readable(icon) then bar:FeedIcon(icon) end
    end

    local ok, start, duration, enabled = pcall(C_Item.GetItemCooldown, id)
    if not ok then start, duration, enabled = nil, nil, nil end
    local running = Readable(start) and Readable(duration) and type(start) == "number" and type(duration) == "number"
        and start > 0 and duration > 1.5 and enabled ~= false and enabled ~= 0
    local res, fed
    if running then
        res = "cooldown"
        bar.itEnd = start + duration
        if soft and bar.itSigState == "cd" and bar.itSigId == id and bar.itSigStart == start
            and bar.itSigLen == duration and bar.itSigCfg == cfg then
            -- the same cooldown, already running on the bar
        else
            bar:FeedCooldown(nil, start, duration)
            bar.itSigState, bar.itSigId, bar.itSigStart, bar.itSigLen, bar.itSigCfg = "cd", id, start, duration, cfg
            fed = true
        end
    else
        res = "ready"
        if soft and bar.itSigState == "ready" and bar.itSigId == id and bar.itSigCfg == cfg then
            -- ready again after ready
        else
            bar:FeedReady()
            bar.itSigState, bar.itSigId, bar.itSigCfg = "ready", id, cfg
            fed = true
        end
    end

    -- consumables: how many are left (charges included), greyed at none. A feed undoes the grey,
    -- so the count is asked again after one.
    if not cfg.slot and (fed or countDue or not soft) then
        local okN, n = pcall(C_Item.GetItemCount, id, false, true)
        if okN and Readable(n) and type(n) == "number" then
            bar:FeedText("stack", false, tostring(n))
            if n == 0 then bar.icon:SetDesaturated(true) end
        end
    end
    return res
end

-- Is a bar worth looking at in the sweep? A running cooldown with a plain end only once that
-- time has come.
local function Due(bar, now)
    if I.state[bar] ~= "cooldown" then return false end
    local e = bar.itEnd
    return e == nil or now >= e
end

--   UpdateAll()          every bar, always fed (the callers that rebuild or restyle bars)
--   UpdateAll("soft")    every bar, a bar in the state it was fed is left alone
--   UpdateAll("sweep")   only the bars that are due, soft
function I.UpdateAll(mode)
    soft = mode ~= nil
    local now = mode == "sweep" and GetTime() or nil
    for _, bar in ipairs(I.bars) do
        if mode == nil then bar.itSigState = nil end
        if not now or Due(bar, now) then
            local ok, res = pcall(I.UpdateBar, bar)
            if ok then I.state[bar] = res else NS.Error("item " .. tostring(I.ItemOf(bar.cfg)), res) end
        end
    end
    soft = false
    countDue = false
end

local ev = CreateFrame("Frame")
I.frame = ev   -- (T-412) read by Debug/Probe.lua
-- Item cooldowns: BAG_UPDATE_COOLDOWN is the item event; an equipped on-use item (a trinket) and
-- the cooldown an item shares with others come with SPELL_UPDATE_COOLDOWN too, and nothing in
-- the 12.2 documentation (only the generated API docs are at hand) says an item's cooldown never
-- arrives that way, so it stays. What changed: the pass it asks for no longer feeds a bar that
-- is in the state it was fed.
for _, e in ipairs({ "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED",
    "SPELL_UPDATE_COOLDOWN", "PLAYER_ENTERING_WORLD", "GET_ITEM_INFO_RECEIVED" }) do
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then ev:RegisterEvent(e) end
end
-- T-397: events only mark the items dirty; one pass runs in the OnUpdate below on the same frame,
-- however many events came (SPELL_UPDATE_COOLDOWN comes several times a second in combat).
-- Only a bag or equipment change asks for the counts again.
local dirty = false
ev:SetScript("OnEvent", function(_, event)
    dirty = true
    if event ~= "SPELL_UPDATE_COOLDOWN" and event ~= "BAG_UPDATE_COOLDOWN" then countDue = true end
end)

-- a cooldown ending raises no event of its own: look at the bars whose end has come, twice a second
local elapsed = 0
ev:SetScript("OnUpdate", function(_, dt)
    if dirty then
        dirty = false
        if #I.bars > 0 then I.UpdateAll("soft") end
    end
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    local now = GetTime()
    for _, bar in ipairs(I.bars) do
        if Due(bar, now) then
            I.UpdateAll("sweep")
            return
        end
    end
end)
