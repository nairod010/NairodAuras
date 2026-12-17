-- Container gates: swap-only glow gates, K.SetTints / K.ApplyOverlays / K.StyleOverlays and the overlay event frame.
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Overlays.lua.
-- Must not: set up or restyle an overlay slot in combat (SetAlpha on a gate is the only thing done there), call protected API
-- in combat, compare or do arithmetic on a secret value.
-- Split from Sources/Container.lua (T-594 plan, step 3): section J. Names from Base and Overlays are aliased at load.
-- ovlEvents is made here, which loads after Apply.lua, so it is still created after the event frame ev.
local ADDON, NS = ...
local K = NS.Containers
local S = K.Shared

local ColdNote, dps, heapKB = S.ColdNote, S.dps, S.heapKB
local SetBoxShown, Refetch, SlotsIn = S.SetBoxShown, S.Refetch, S.SlotsIn
local OverlayBox, OverlayKey, ApplySlot, DisableSlots, STYLE = S.OverlayBox, S.OverlayKey, S.ApplySlot, S.DisableSlots, S.STYLE

----------------------------------------------------------------------------
-- Swap-only glows: a glow that shows while an aura is up AND the game shows a
-- replacement for the bar's spell (bar.replaced, Cooldowns.lua). The game
-- decides the aura half and addon code can't touch aura buttons in combat, so
-- the glow's slot sits in an aura container of its own whose parent is a
-- plain frame of ours, the gate: SetAlpha on that frame (never Show / Hide, a
-- move or a reparent) is the only thing done in combat. A gate is made once
-- and reused for whichever bar needs one (per unit: K.gates[unit][i]); spare
-- ones keep alpha 0 and a disabled slot.
----------------------------------------------------------------------------
K.gates = { player = {}, target = {} }
local gateFrames = {}          -- "unit#i" -> the plain frame (kept if its container failed)

local function GateBox(unit, i)
    local box = K.gates[unit][i]
    if box then return box end
    local name = unit .. "_" .. i
    local g = gateFrames[name]
    if not g then
        local okG, frame = pcall(CreateFrame, "Frame", "NairodCDM_SwapGate_" .. name, UIParent)
        if not okG and not K.Refused(frame) then NS.Error("gate frame", frame) end    -- (T-638)
        if not okG or not frame then return nil end
        g = frame
        g:SetSize(1, 1)
        g:SetPoint("CENTER")
        g:SetAlpha(0)
        gateFrames[name] = g
    end
    local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
    local ok, f = pcall(CreateFrame, "AuraContainer", "NairodCDM_SwapGateBox_" .. name, g, "CustomAuraContainerTemplate")
    ColdNote("gate", "create", t0, kb0)
    if not ok and not K.Refused(f) then NS.Error("gate container", f) end    -- (T-638)
    if not ok or not f or type(f.AddAuraSlot) ~= "function" then return nil end
    f:SetUnit(unit)
    if K.perfOff and not InCombatLockdown() then f:Hide() end   -- (T-422)
    f:SetSize(1, 1)
    f:SetPoint("CENTER")
    box = { frame = f, gate = g, unit = unit, made = { glow = 0 }, frames = { glow = {} }, parts = {},
        entries = { glow = {} }, alpha = 0 }
    K.gates[unit][i] = box
    return box
end

-- The gate follows the bar's replaced flag: SetAlpha only.
function K.GateBar(bar)
    if K.perfOff then return end    -- (T-422)
    local box = bar.swapGate
    if not box then return end
    local want = bar.replaced == true and 1 or 0
    if box.alpha == want then return end
    if pcall(box.gate.SetAlpha, box.gate, want) then box.alpha = want end
end

-- /ncdm debug: which gate a bar has and how open it is
function K.DescribeGate(bar)
    local box = bar.swapGate
    if not box then return "none" end
    local ok, a = pcall(box.gate.GetAlpha, box.gate)
    return ("%s#%d alpha=%s"):format(box.unit, tostring(box.index or "?"), ok and tostring(a) or "?")
end

-- Every gate lets go of its bar and closes. Done first, before anything is
-- handed out again: the bar objects change order at every rebuild, so a gate
-- may only be cleared while no new assignment exists. SetAlpha and our own
-- fields only, so it is also fine in combat.
local function ReleaseGates()
    for _, unit in ipairs({ "player", "target" }) do
        for _, box in ipairs(K.gates[unit]) do
            if box.bar then box.bar.swapGate = nil end
            box.bar = nil
            if pcall(box.gate.SetAlpha, box.gate, 0) then box.alpha = 0 else box.alpha = nil end
        end
    end
end

-- gated: unit -> the swap-only glow entries. Returns whether a bar got a gate.
local function ApplyGates(gated)
    ReleaseGates()
    local assigned = false
    for _, unit in ipairs({ "player", "target" }) do
        local list = gated[unit] or {}
        for i, e in ipairs(list) do
            local box = GateBox(unit, i)
            if box then
                SetBoxShown(box, true)      -- (T-452) a gate with a bar is shown before its slot is set up
                box.index = i
                box.bar = e.bar
                e.bar.swapGate = box
                ApplySlot(box, "glow", 1, e)
                box.entries.glow = { e }
                Refetch(box)        -- (T-452)
                assigned = true
            end
        end
        -- the spare gates: slot off, nothing to style
        for i = #list + 1, #K.gates[unit] do
            local box = K.gates[unit][i]
            box.entries.glow = {}
            DisableSlots(box, "glow", 1)
            SetBoxShown(box, false)         -- (T-452) a spare gate holds nothing: hidden, its events off
        end
    end
    return assigned
end

-- entries: { { kind, bar = our Bar, unit = "player"|"target", ids, mine, cfg }, ... }
-- The buff colours of the class resources (T-203): entries { kind = "powertint", unit = "player",
-- ids = { spell }, mine = false, anchor, fills, color, prio, count } made by Resources.lua. They
-- join whatever the bars ask for (K.ovlLast) in the same overlay container.
K.tints = {}
K.ovlLast = nil
function K.SetTints(list)
    K.tints = list or {}
    if not K.Ready() then return end
    K.ApplyOverlays(K.ovlLast or {})
end

function K.ApplyOverlays(entries)
    if not K.Ready() then return end
    if InCombatLockdown() then
        -- the rebuild already gave the bar objects to other auras: the gates
        -- let go of theirs now and stay closed until the pass at combat end
        ReleaseGates()
        K.ovlPending = entries
        K.ovlLast = entries
        return
    end
    K.ovlPending = false
    K.ovlLast = entries
    if #K.tints > 0 then
        local merged = {}
        for _, e in ipairs(entries) do merged[#merged + 1] = e end
        for _, e in ipairs(K.tints) do merged[#merged + 1] = e end
        entries = merged
    end
    local lists = { player = {}, target = {} }
    local gated = { player = {}, target = {} }
    for _, unit in pairs({ "player", "target" }) do
        for _, k in ipairs(K.KINDS) do lists[unit][k] = {} end
    end
    for _, e in ipairs(entries) do
        local l = lists[e.unit] and lists[e.unit][e.kind]
        if l and #e.ids > 0 then
            -- swap-only: only on a cooldown bar; on any other source the flag is ignored
            local g = e.kind == "glow" and e.cfg and e.cfg.glowAura
            if g and g.swapOnly == true and e.cfg.source == "cooldown" then
                local gl = gated[e.unit]
                gl[#gl + 1] = e
            else
                l[#l + 1] = e
            end
        end
    end
    for unit, kinds in pairs(lists) do
        local any = false
        for _, l in pairs(kinds) do if #l > 0 then any = true end end
        local box = (any or K.ovl[unit]) and OverlayBox(unit)
        if box then
            if any then SetBoxShown(box, true) end      -- (T-452) shown before its slots are set up
            for _, kind in ipairs(K.KINDS) do
                local list = kinds[kind]
                for i, e in ipairs(list) do ApplySlot(box, kind, i, e) end
                DisableSlots(box, kind, #list + 1)
                box.entries[kind] = list
            end
            if not any then SetBoxShown(box, false) end -- nothing in it: hidden, its events off
            if (box.pend or 0) == 0 then Refetch(box) end   -- (T-506) with slot adds queued: after the last of them
        end
    end
    -- the gates last; the bars' own state is read again at once (a reused bar
    -- object may still hold another spell's flag)
    if ApplyGates(gated) and NS.Cooldowns and NS.Cooldowns.UpdateAll then
        NS.Cooldowns.UpdateAll()
    end
    -- fresh tint slots start empty: the resource bars feed them again at once (a pass that
    -- waited for the end of combat would otherwise leave them at 0 until the next power event)
    if #K.tints > 0 and K.onTintsApplied then
        local okT, errT = pcall(K.onTintsApplied)       -- (T-638) the resource bars' callback: a failure is counted
        if not okT then NS.Error("tints applied", errT) end
    end
end

-- every overlay container: the unit ones and the gated glows' own
local function EachOverlayBox()
    local list = {}
    for _, box in pairs(K.ovl) do list[#list + 1] = box end
    for _, unit in ipairs({ "player", "target" }) do
        for _, box in ipairs(K.gates[unit]) do list[#list + 1] = box end
    end
    return list
end

-- restyle (out of combat), e.g. after a style change
function K.StyleOverlays()
    if K.Locked() then
        K.ovlStyle = true
        return
    end
    K.ovlStyle = false
    -- (T-635) only a refusal (the game's lock) is retried by the 10 s ticker; any other error is counted in
    -- NS.Error (literal text), once per kind per pass, and not retried (it would fail the same way forever).
    local reported = {}
    for _, box in ipairs(EachOverlayBox()) do
        for _, kind in ipairs(K.KINDS) do
            for i, e in ipairs(box.entries[kind] or {}) do
                local key = OverlayKey(kind, box.unit, i)
                local button, p = box.frames[kind][i], box.parts[key]
                if button and p then
                    local ok, err = pcall(STYLE[kind], button, p, e)
                    if not ok then
                        if K.Refused(err) then
                            K.ovlStyle = true
                            if issecretvalue and issecretvalue(err) then NS.Miss("overlay style secret") end    -- (T-641)
                        elseif not reported[kind] then
                            reported[kind] = true
                            NS.Error("overlay style", err)
                        end
                    end
                end
            end
        end
    end
end

-- like the bars' containers, the target overlays follow target changes
local ovlEvents = CreateFrame("Frame")
ovlEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
ovlEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
function K.OnOverlayEvent(_, event)
    if K.perfOff then return end    -- (T-422)
    if event == "PLAYER_TARGET_CHANGED" then
        -- (T-452) a full template rebuild per container: only one that has something to show. The overlay
        -- box needs an enabled slot (SlotsIn, our own lists); a gate needs the bar it serves (box.bar).
        -- A box that gets its first slot / bar is configured then, which rebuilds it by itself.
        local box = K.ovl.target
        if box and SlotsIn(box) > 0 then pcall(box.frame.UpdateAllAuras, box.frame) end
        for _, gbox in ipairs(K.gates.target) do
            if gbox.bar then pcall(gbox.frame.UpdateAllAuras, gbox.frame) end
        end
    elseif K.ovlPending then
        K.ApplyOverlays(K.ovlPending)
    end
end
ovlEvents:SetScript("OnEvent", function(...) K.OnOverlayEvent(...) end)
