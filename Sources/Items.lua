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
if NS.LoadMark then NS.LoadMark("loaded: Totems.lua") end    -- (T-505) per-file load mark

local I = {}
NS.Items = I

local issecret = issecretvalue or function() return false end
local function Readable(v) return not issecret(v) end
-- (T-465) the built-ins the pass uses, as upvalues; C_Container / C_Item stay the tables themselves (a hook on a
-- field is still seen)
local pcall, ipairs, type, wipe, GetTime = pcall, ipairs, type, wipe, GetTime
local C_Item = C_Item

I.bars = {}
I.state = setmetatable({}, { __mode = "k" })
local state = I.state       -- (T-465) the same table (made once, never replaced)
I.SLOTS = { [13] = "Trinket 1", [14] = "Trinket 2" }

-- (T-427) the events are registered only while there are item bars (SyncEvents, below)
local SyncEvents

function I.Clear()
    wipe(I.bars)
    SyncEvents()
end
function I.Add(bar)
    I.bars[#I.bars + 1] = bar
    SyncEvents()
end

-- (T-465) what is worn in a slot, kept per slot (slotItem[slot] = the plain item id, or false for an empty
-- slot; a secret answer is never kept). Only a worn item changes it, and that comes with
-- PLAYER_EQUIPMENT_CHANGED; the cache is emptied there, on login and bag events (I.OnEvent: every event that sets
-- countDue) and by a forced pass (I.UpdateAll with no argument), so the next read asks the game again.
local slotItem = {}

-- the item a bar follows now
function I.ItemOf(cfg)
    local slot = cfg.slot
    if slot then
        local c = slotItem[slot]
        if c ~= nil then return c or nil end
        local id = GetInventoryItemID("player", slot)
        if issecret(id) then return nil end        -- never kept: asked again next time
        slotItem[slot] = id or false
        return id
    end
    return cfg.itemID
end

-- (T-480) The cooldown rate (modRate) of an item. No item API returns one; the action button gets it from
-- C_ActionBar.GetActionCooldown(slot) on the bar slot that holds the item. actionOf[itemID] = the first action
-- slot (1..ACTION_SLOTS) that holds it, or false for none. Built from GetActionInfo by one scan of the slots, made only
-- when a running item is fed and the map is empty (scanned = false): never a scan per pass. Emptied by
-- ACTIONBAR_SLOT_CHANGED and UPDATE_BONUS_ACTIONBAR (I.OnEvent); those events do not ask for a pass.
-- The rate is handed on raw: a plain number, a secret value or nil, never read or compared here.
local ACTION_SLOTS = 180
local actionOf = {}
local scanned = false
I.actionOf = actionOf       -- read by Debug/Probe.lua

local function ActionSlotOf(id)
    if not scanned then
        scanned = true
        if type(GetActionInfo) == "function" then
            for slot = 1, ACTION_SLOTS do
                local ok, kind, aid = pcall(GetActionInfo, slot)
                if ok and not issecret(kind) and not issecret(aid) and kind == "item" and type(aid) == "number"
                    and actionOf[aid] == nil then
                    actionOf[aid] = slot
                end
            end
        end
    end
    return actionOf[id] or nil
end
I.ActionSlotOf = ActionSlotOf

-- the raw rate of the action slot that holds item `id`, or nil (no slot, no answer, an unreadable table)
function I.RateOf(id)
    local slot = ActionSlotOf(id)
    if not slot or not C_ActionBar or not C_ActionBar.GetActionCooldown then return nil end
    local ok, info = pcall(C_ActionBar.GetActionCooldown, slot)
    if not ok or issecret(info) or type(info) ~= "table" then return nil end
    return info.modRate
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
        bar.itIconId = nil      -- (T-449) an empty slot: the next item's icon is read again
        bar:FeedIdle()
        return "none"
    end
    -- an item's name may only arrive after it was added. (T-449) Looked at once per bar and item: the
    -- flag (bar.itNameId, the plain id whose name was settled) says the name is real or not a placeholder.
    if not cfg.slot and bar.itNameId ~= id then
        local name0 = cfg.name
        if name0 and name0:find("^Item %d+$") then
            local ok, name = pcall(C_Item.GetItemNameByID, id)
            if ok and Readable(name) and name then
                cfg.name = name
                bar.itNameId = id
            end
        else
            bar.itNameId = id
        end
    end
    -- a slot's item can change: keep the icon on what's worn (an item's own icon does not change).
    -- (T-449) The icon is asked only when the plain item id is not the one whose icon was set (an
    -- equipment change, or the first pass); a forced pass (not soft: the callers that rebuild or
    -- restyle) asks again, as before. An icon the game cannot answer yet is not remembered.
    if bar.itIconId ~= id or not soft then
        local okI, icon = pcall(C_Item.GetItemIconByID, id)
        if okI and icon and Readable(icon) then
            bar:FeedIcon(icon)
            bar.itIconId = id
        end
    end

    local ok, start, duration, enabled = pcall(C_Item.GetItemCooldown, id)
    if not ok then start, duration, enabled = nil, nil, nil end
    -- (T-465) Readable(start) and Readable(duration), inline: both secrecy checks before either type test
    local running = not issecret(start) and not issecret(duration) and type(start) == "number" and type(duration) == "number"
        and start > 0 and duration > 1.5 and enabled ~= false and enabled ~= 0
    local res, fed
    if running then
        res = "cooldown"
        bar.itEnd = start + duration
        if soft and bar.itSigState == "cd" and bar.itSigId == id and bar.itSigStart == start
            and bar.itSigLen == duration and bar.itSigCfg == cfg then
            -- the same cooldown, already running on the bar
        else
            bar:FeedCooldown(nil, start, duration, I.RateOf(id))      -- (T-480) the action slot's rate, raw, or nil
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
            bar:FeedText("stack", true, "%d", n)      -- (T-449) no string made per count
            if n == 0 then bar.icon:SetDesaturated(true) end
        end
    end
    return res
end

-- Is a bar worth looking at in the sweep? A running cooldown with a plain end only once that
-- time has come.
local function Due(bar, now)
    if state[bar] ~= "cooldown" then return false end
    local e = bar.itEnd
    return e == nil or now >= e
end

--   UpdateAll()          every bar, always fed (the callers that rebuild or restyle bars)
--   UpdateAll("soft")    every bar, a bar in the state it was fed is left alone
--   UpdateAll("sweep")   only the bars that are due, soft
local ArmSweep      -- (T-427) defined with the sweep wake below
local passAt = 0       -- (T-431) GetTime of the last pass of any kind: SPELL_UPDATE_COOLDOWN waits for PASS_GAP after it
local PASS_GAP = 0.5

-- (T-431) what ran, for /dump-style checks: passes by cause (plain counters)
I.causes = { events = 0, spell = 0, late = 0, sweep = 0 }

function I.UpdateAll(mode)
    local tNow = GetTime()
    passAt = tNow
    soft = mode ~= nil
    local now = mode == "sweep" and tNow or nil
    if mode == nil then wipe(slotItem) end      -- (T-465) a forced pass asks what is worn again
    local need = false      -- (T-427) an item is left on cooldown: the sweep must run
    local bars = I.bars
    for i = 1, #bars do
        local bar = bars[i]
        if not bar then break end
        if mode == nil then bar.itSigState = nil end
        if not now or Due(bar, now) then
            local ok, res = pcall(I.UpdateBar, bar)
            if ok then state[bar] = res else NS.Error("item " .. tostring(I.ItemOf(bar.cfg)), res) end
            if state[bar] == "cooldown" then need = true end
        end
    end
    soft = false
    countDue = false
    if need then ArmSweep() end
end

local ev = CreateFrame("Frame")
I.frame = ev   -- (T-412) read by Debug/Probe.lua
-- Item cooldowns: BAG_UPDATE_COOLDOWN is the item event; an equipped on-use item (a trinket) and
-- the cooldown an item shares with others come with SPELL_UPDATE_COOLDOWN too, and nothing in
-- the 12.2 documentation (only the generated API docs are at hand) says an item's cooldown never
-- arrives that way, so it stays. What changed: the pass it asks for no longer feeds a bar that
-- is in the state it was fed.
-- (T-427) registered only while item bars exist: with none, Items gets no SPELL_UPDATE_COOLDOWN at all
-- (T-471) SPELL_UPDATE_COOLDOWN comes through Core's one dispatcher (NS.CdEvent), subscribed here
local EVENTS = { "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED",
    "PLAYER_ENTERING_WORLD", "GET_ITEM_INFO_RECEIVED",
    -- (T-480) the action slots that hold the items changed: the slot map is emptied (no pass)
    "ACTIONBAR_SLOT_CHANGED", "UPDATE_BONUS_ACTIONBAR" }
local registered = false
function SyncEvents()
    local want = #I.bars > 0
    if want == registered then return end
    registered = want
    if want then NS.CdEvent.On("items", I, "OnEvent") else NS.CdEvent.Off("items") end
    for _, e in ipairs(EVENTS) do
        if want then
            if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then ev:RegisterEvent(e) end
        else
            ev:UnregisterEvent(e)
        end
    end
end

-- T-397: events only mark the items dirty; one pass runs on the same frame, however many events came
-- (SPELL_UPDATE_COOLDOWN comes several times a second in combat). Only a bag or equipment change
-- asks for the counts again.
-- (T-427) No always-on OnUpdate: an event arms a one-frame OnUpdate (FlushScript: it removes itself
-- first, then runs I.Flush, still after the frame's events and before the draw). The 0.5 s sweep is a
-- NS.NewWake, armed only while an item is on cooldown. The scripts call I.OnEvent / I.Flush / I.Sweep
-- through the table so /mab perf can time them (Debug/Probe.lua).
local dirty = false
-- (T-471) the one-frame flush is Core's shared one (NS.CdFlush), which runs Cooldowns' Flush, then this one
local MarkFlush = NS.CdFlush.Mark

-- (T-431) SPELL_UPDATE_COOLDOWN (several a second in combat, for every spell) may move an item's cooldown
-- only for the on-use trinkets and the cooldowns an item shares with a spell; an item used from a bag
-- announces itself with BAG_UPDATE_COOLDOWN. So the bag and equipment events pass at once as before, and
-- SPELL_UPDATE_COOLDOWN at most once per PASS_GAP after any pass: the first one after a quiet time still
-- passes in its own frame; later ones wait (one wake, at the end of the gap, runs one pass for all of
-- them). Risk: an item cooldown that only SPELL_UPDATE_COOLDOWN announces, started inside the gap after
-- another pass, shows up to PASS_GAP late. (Blizzard's code is not on disk here; the generated API docs
-- do not say which of the two events an item cooldown arrives on, so the event is kept, not dropped.)
local spellLate = false
local Wake      -- (defined with the sweep wake below)
function I.OnEvent(_, event)
    if event == "SPELL_UPDATE_COOLDOWN" then
        local now = GetTime()
        if now - passAt < PASS_GAP then
            if not spellLate then
                spellLate = true
                Wake():At(passAt + PASS_GAP)
            end
            return
        end
        I.causes.spell = I.causes.spell + 1
    elseif event == "ACTIONBAR_SLOT_CHANGED" or event == "UPDATE_BONUS_ACTIONBAR" then
        if scanned then wipe(actionOf) scanned = false end      -- (T-480) no pass: only the rate's slot lookup is stale
        return
    else
        I.causes.events = I.causes.events + 1
        if event ~= "BAG_UPDATE_COOLDOWN" then
            countDue = true
            wipe(slotItem)      -- (T-465) equipment, login, bags: what is worn is asked again
        end
    end
    dirty = true
    MarkFlush("items")
end
ev:SetScript("OnEvent", function(...) I.OnEvent(...) end)

function I.Flush()
    if dirty then
        dirty = false
        if #I.bars > 0 then I.UpdateAll("soft") end
    end
end

-- a cooldown ending raises no event of its own: look at the bars whose end has come, every 0.5 s while
-- an item is on cooldown
local sweepWake
function Wake()
    if not sweepWake then
        sweepWake = NS.NewWake("items", function(now) I.Sweep(now) end)
        I.wake = sweepWake
    end
    return sweepWake
end

-- asks for a sweep in 0.5 s unless one is pending (the sweep re-arms itself at its end)
function ArmSweep()
    local w = Wake()
    if not w.due then w:At(GetTime() + 0.5) end
end

function I.Sweep(now)
    now = now or GetTime()
    -- (T-431) the SPELL_UPDATE_COOLDOWN events that waited out the gap: one soft pass for all of them
    if spellLate then
        spellLate = false
        I.causes.late = I.causes.late + 1
        if #I.bars > 0 then I.UpdateAll("soft") end
    end
    local any, due = false, false
    for _, bar in ipairs(I.bars) do
        if state[bar] == "cooldown" then
            any = true
            if Due(bar, now) then due = true break end
        end
    end
    if due then
        I.causes.sweep = I.causes.sweep + 1
        I.UpdateAll("sweep")
    end
    if any then Wake():At(now + 0.5) end
end

-- (T-480) /mab debug: for each shown item the action slot found for it and that slot's modRate (a secret prints as
-- the word "secret"; nothing is compared). Run only when the command is typed.
function I.DebugLines(print)
    if #I.bars == 0 then return end
    print("item cooldown rates (T-480; the action slot that holds the item, GetActionCooldown(slot).modRate):")
    for _, bar in ipairs(I.bars) do
        if bar.cfg then
            local id = I.ItemOf(bar.cfg)
            local label = (type(bar.cfg.name) == "string" and bar.cfg.name or "?") .. " (" .. tostring(id) .. ")"
            if not id then
                print("  " .. label .. ": no item")
            else
                local slot = ActionSlotOf(id)
                local rate = "no slot"
                if slot then
                    local ok, info = pcall(C_ActionBar.GetActionCooldown, slot)
                    if not ok then rate = "error"
                    elseif issecret(info) then rate = "table secret"
                    elseif type(info) ~= "table" then rate = "nil"
                    elseif issecret(info.modRate) then rate = "secret"
                    else rate = tostring(info.modRate) end
                end
                print("  " .. label .. " [" .. (InCombatLockdown() and "combat" or "no combat") .. "] slot=" .. tostring(slot)
                    .. " modRate=" .. rate)
            end
        end
    end
end
