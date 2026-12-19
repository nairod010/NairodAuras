-- EuiHosts: our aura glow, and our pandemic look on target DoTs, drawn on EllesmereUI's Cooldown Manager ability icons (A2).
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Gates.lua.
-- Must not: write a field onto an icon, reparent / hide / move / resize / hook an icon, Show / Hide / SetPoint / SetParent a host or
-- a container in combat (SetAlpha on our own host is the only thing done to one), set up or restyle a slot in combat, read or compare
-- an aura value, call EllesmereUI (NS.EUI, UI/EllesmereBridge.lua, is the only reader of it).
-- How it works: for every aura entry of the spec with cfg.euiFx == true, NS.EUI.IconsFor(castID else spellID) names the icons now
-- showing its ability. Each (icon, entry) pair gets ONE host, a plain Frame that is a child of the icon (so it moves, fades and hides
-- with it: EllesmereUI fades the icons of a hidden bar instead of hiding them), and in the host ONE AuraContainer (the way
-- Gates.lua builds its gates) with ONE aura slot filtered by the entry's aura ids. The game fills that slot's button in combat, so the
-- looks run engine-side with nothing read by us. One button carries both effects, as an aura button of ours carries its own
-- pandemic effect next to a glow slot: the glow effect (shown while the aura is up, AddAuraShownAnimation) and, for a target
-- debuff with cfg.pandemic ~= false, the pandemic effect (AddPandemicRegion / AddPandemicActiveAnimation, the game works out the
-- refresh window). A second slot would only repeat the same filter.
-- Settings (read only here; no DEFAULTS line): cfg.euiFx == true per entry (absent = off) and (NS.acct.optUI or {}).euiIconFx ~= false
-- for the master switch (nil = on). Both are written by UI/Options (Stylist), which then calls NS.EuiFx.Rescan().
-- Rescans: coalesced to the next frame, out of combat only (a request in combat is owed until PLAYER_REGEN_ENABLED), never polled:
-- after our own refresh / profile events, NS.EUI.OnCdmChanged, Blizzard's CooldownViewerSettings.OnDataChanged, PLAYER_ENTERING_WORLD
-- at +3 s and +10 s, the end of combat, and NS.EuiFx.Rescan() from the options. A host whose icon was not returned by the latest
-- lookup, whose entry went off or away, or while the master switch is off, gets alpha 0 and its slot disabled (slots can't be removed;
-- a host is reused for the same icon and entry).
-- Limit: an icon EllesmereUI rebuilds in combat keeps the old host until combat ends (the next rescan hides or moves it).
local ADDON, NS = ...
local K = NS.Containers
local S = K.Shared

local issecret = issecretvalue or function() return false end
local Fx = {}
NS.EuiFx = Fx

local recs = {}                  -- every host record made, { icon, cfg, host, box, button, glow, pan, unit, sig, w, h, seen }
local byIcon = setmetatable({}, { __mode = "k" })    -- icon -> { rec, ... }; never a field on the icon
local pending, failed, retries = false, {}, 0
local nameN = 0
local SLOT = "ncdm_euifx_1"

-- one report per kind of failure (a repeated one would only repeat); a secret error is never string-searched
local function Report(kind, err)
    if failed[kind] then return end
    failed[kind] = true
    NS.Error("EllesmereUI icon fx", err)
end

local function Enabled()
    local o = NS.acct and NS.acct.optUI
    return not (type(o) == "table" and o.euiIconFx == false)
end

-- a plain number > 0, or nil
local function Num(v)
    if type(v) == "number" and not issecret(v) and v == v and v > 0 then return v end
end

-- the host's size and level from the icon (plain layout numbers expected; a secret or odd one falls back)
local function IconBox(icon)
    local okS, w, h = pcall(icon.GetSize, icon)
    if not okS then w, h = nil, nil end
    local okL, lvl = pcall(icon.GetFrameLevel, icon)
    return Num(w) or 36, Num(h) or 36, (okL and type(lvl) == "number" and not issecret(lvl)) and lvl or 1
end

-- the aura ids of an entry: cfg.spellIDs, else cfg.spellID; plain numbers only
local function AuraIDs(cfg)
    local ids = {}
    for _, id in ipairs(cfg.spellIDs or { cfg.spellID }) do
        if Num(id) then ids[#ids + 1] = id end
    end
    return ids
end

local function Signature(unit, mine, ids)
    return unit .. (mine and "|M|" or "|A|") .. table.concat(ids, ",")
end

local function Filters(unit, mine, ids)
    local set = {}
    for _, id in ipairs(ids) do set[id] = true end
    return (unit == "target" and "HARMFUL" or "HELPFUL") .. (mine and "|PLAYER" or ""),
        { includeSpellIDs = set, isFromPlayerOrPlayerPet = mine or nil }
end

-- the effects, made once inside the aura button (before the game locks it): the glow, and for a debuff the pandemic one
local function InitButton(rec, button)
    if button.EnableMouse then button:EnableMouse(false) end
    local g = S.NewEffect(button)
    g.register = function(ag)
        ag:Play()
        button:AddAuraShownAnimation(ag)
    end
    for _, ag in ipairs(g.anims) do
        ag:Play()
        pcall(button.AddAuraShownAnimation, button, ag)
    end
    rec.glow = g
    if rec.unit == "target" then
        local e = S.NewEffect(button)
        e.register = function(ag) button:AddPandemicActiveAnimation(ag) end
        e.root:SetAlpha(0)               -- invisible until it is fully registered
        button:AddPandemicRegion(e.root)
        for _, ag in ipairs(e.anims) do button:AddPandemicActiveAnimation(ag) end
        rec.pan = e
    end
end

-- a new host for (icon, entry), out of combat
local function MakeRec(icon, cfg, unit, mine, ids)
    local host = CreateFrame("Frame", nil, icon)
    host:SetAllPoints(icon)
    nameN = nameN + 1
    local box = CreateFrame("AuraContainer", "NairodCDM_EuiFx" .. nameN, host, "CustomAuraContainerTemplate")
    if type(box.AddAuraSlot) ~= "function" then error("no AddAuraSlot on the container") end
    box:SetUnit(unit)
    box:SetSize(1, 1)
    box:SetPoint("CENTER")
    local rec = { icon = icon, cfg = cfg, host = host, box = box, unit = unit, sig = false }
    local filter, cand = Filters(unit, mine, ids)
    rec.button = box:AddAuraSlot(SLOT, filter, {
        candidateFilters = cand,
        initializeFrame = function(button) InitButton(rec, button) end,
    })
    rec.sig = Signature(unit, mine, ids)
    recs[#recs + 1] = rec
    local list = byIcon[icon]
    if not list then list = {}; byIcon[icon] = list end
    list[#list + 1] = rec
    return rec
end

-- the looks (again each rescan: the entry's glow look may have changed)
local function StyleRec(rec)
    local icon, cfg = rec.icon, rec.cfg
    local w, h, lvl = IconBox(icon)
    rec.host:SetFrameLevel(lvl + 10)
    local b = rec.button
    if b then
        b:ClearAllPoints()
        b:SetAllPoints(rec.host)
        b:SetFrameLevel(lvl + 12)
    end
    if rec.glow then K.ApplyLook(rec.glow, "glow", w, h, nil, cfg) end
    if rec.pan then
        local on = cfg.pandemic ~= false
        rec.pan.root:SetAlpha(on and 1 or 0)
        if on then K.ApplyLook(rec.pan, "pandemic", w, h, lvl + 13, cfg) end
    end
    rec.w, rec.h = w, h
end

local function HideRec(rec)
    if not rec.shown then return end
    rec.shown = false
    pcall(rec.host.SetAlpha, rec.host, 0)
    pcall(rec.box.SetAuraSlotEnabled, rec.box, SLOT, false)
end

local function ShowRec(rec, unit, mine, ids)
    -- filter / unit changes only when they differ (a rescan with nothing new makes no calls)
    local sig = Signature(unit, mine, ids)
    if rec.sig ~= sig then
        local filter, cand = Filters(unit, mine, ids)
        rec.box:SetAuraSlotFilterString(SLOT, filter)
        rec.box:SetAuraSlotCandidateFilters(SLOT, cand)
        rec.sig = sig
    end
    if not rec.shown then pcall(rec.box.SetAuraSlotEnabled, rec.box, SLOT, true) end
    StyleRec(rec)
    rec.host:SetAlpha(1)
    rec.shown = true
end

local out = {}                   -- reused by every lookup

local function Do()
    local eui = NS.EUI
    local on = Enabled() and eui and eui.present and eui.IconsFor and eui.cdmActive and eui.cdmActive()
    for _, rec in ipairs(recs) do rec.seen = false end
    local refused = false
    if on and NS.Display and NS.Display.objs then
        for _, o in ipairs(NS.Display.objs) do
            local cfg = o.cfg
            if o.loaded and cfg and cfg.euiFx == true and (cfg.source == "player" or cfg.source == "target") then
                local cast = Num(cfg.castID) or Num(cfg.spellID)
                local ids = AuraIDs(cfg)
                if cast and #ids > 0 then
                    local unit = cfg.source == "target" and "target" or "player"
                    local mine = cfg.mineOnly ~= false
                    eui.IconsFor(cast, out)
                    for i = 1, #out do
                        local icon = out[i]
                        local rec
                        for _, r in ipairs(byIcon[icon] or {}) do
                            if r.cfg == cfg and r.unit == unit then rec = r break end
                        end
                        local ok, err = pcall(function()
                            if not rec then rec = MakeRec(icon, cfg, unit, mine, ids) end
                            ShowRec(rec, unit, mine, ids)
                        end)
                        if ok then
                            rec.seen = true
                        elseif K.Refused(err) then
                            refused = true
                        else
                            Report("host", err)
                        end
                    end
                end
            end
        end
    end
    for i = #out, 1, -1 do out[i] = nil end
    for _, rec in ipairs(recs) do
        if not rec.seen then HideRec(rec) end
    end
    -- a refusal (the game locks the buttons in an encounter or a key, out of combat too): one more pass later, a few times at most
    if refused and retries < 3 then
        retries = retries + 1
        C_Timer.After(10, function() Fx.Rescan() end)
    elseif not refused then
        retries = 0
    end
end

local function Run()
    pending = false
    if InCombatLockdown() then return end        -- owed: PLAYER_REGEN_ENABLED asks again
    local ok, err = pcall(Do)
    if not ok then Report("rescan", err) end
end

-- coalesced to the next frame; safe to call any time, in combat too (then owed until the fight ends)
function Fx.Rescan()
    if InCombatLockdown() then return end        -- owed: PLAYER_REGEN_ENABLED always asks again
    if pending then return end
    -- nothing opted in and nothing made: no work at all
    if #recs == 0 and not Enabled() then return end
    pending = true
    C_Timer.After(0, Run)
end

-- /ncdm debug: how many hosts exist and how many are shown
function Fx.Count()
    local n = 0
    for _, rec in ipairs(recs) do if rec.shown then n = n + 1 end end
    return #recs, n
end

-- is there anything to do: a host shown (it may have to go) or an entry that wants one (cheap: plain field reads)
function Fx.Active()
    for _, rec in ipairs(recs) do
        if rec.shown then return true end
    end
    local objs = NS.Display and NS.Display.objs
    if objs then
        for _, o in ipairs(objs) do
            if o.cfg and o.cfg.euiFx == true then return true end
        end
    end
    return false
end

-- triggers -------------------------------------------------------------------------------------------------------------
NS.On("refresh", function() Fx.Rescan() end)
NS.On("profileChanged", function() Fx.Rescan() end)
-- every option edit ends in the core's batched flush, which fires "settingsChanged" (Core/Settings.lua): an entry deleted or
-- copied in, a glow look / colour, Pandemic or aura ids changed. Coalesced, so a slider drag costs one pass a frame at most, and
-- nothing at all while no entry has euiFx and no host is shown.
NS.On("settingsChanged", function()
    if Fx.Active() then Fx.Rescan() end
end)

if EventRegistry and EventRegistry.RegisterCallback then
    -- Blizzard's own callback (taint-free to register); ours only queues a rescan
    pcall(EventRegistry.RegisterCallback, EventRegistry, "CooldownViewerSettings.OnDataChanged", function() Fx.Rescan() end, Fx)
end

local registered = false
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("PLAYER_TARGET_CHANGED")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- the bridge loads after this file: its callback hook is taken here, once
        local eui = NS.EUI
        if not registered and eui and eui.OnCdmChanged then
            registered = true
            local ok, err = pcall(eui.OnCdmChanged, function() Fx.Rescan() end)
            if not ok then Report("oncdmchanged", err) end
        end
        -- EllesmereUI fills its bars a moment after login: never on the first tick
        C_Timer.After(3, function() Fx.Rescan() end)
        C_Timer.After(10, function() Fx.Rescan() end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        Fx.Rescan()      -- what was owed, and one cheap look at what changed in the fight
    else
        -- (rule 1) a target host is fetched again on a target change; the game fills it, we read nothing
        for _, rec in ipairs(recs) do
            if rec.shown and rec.unit == "target" then pcall(rec.box.UpdateAllAuras, rec.box) end
        end
    end
end)
