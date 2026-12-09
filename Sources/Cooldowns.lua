-- Cooldowns: the "cooldown" source. A bar empties when the spell is used and
-- fills up as the cooldown recovers; while the spell is ready it stays full
-- and reads "Ready". A charge spell shows the recharge of its next charge and
-- its charge count. The global cooldown is ignored.
--
-- Unlike auras, cooldowns stay usable from addon code in combat on 12.2
-- (Blizzard_APIDocumentationGenerated/SpellDocumentation.lua):
--   * C_Spell.GetSpellCooldown: isActive / isOnGCD are NeverSecret
--   * C_Spell.GetSpellCharges: maxCharges / isActive are NeverSecret,
--     currentCharges may be secret (it only goes to SetFormattedText)
--   * C_Spell.GetSpellCooldownDuration / GetSpellChargeDuration: duration
--     objects (AllowedWhenTainted) that a StatusBar runs by itself
local ADDON, NS = ...

local C = {}
NS.Cooldowns = C

local issecret = issecretvalue or function() return false end

C.bars = {}

function C.Clear() wipe(C.bars) end
function C.Add(bar) C.bars[#C.bars + 1] = bar end

-- the spell whose cooldown a bar follows: the ability, not its aura
function C.SpellOf(cfg)
    return cfg.castID or cfg.spellID or (cfg.spellIDs and cfg.spellIDs[1])
end

-- Every spell ID a bar's cooldown may live on: what the spell has turned into
-- right now (Command Demon becomes Axe Toss with a Felguard out), the spell
-- itself, and any extra IDs typed in (a pet's own ability, say).
function C.Candidates(cfg)
    local out, seen = {}, {}
    local function Add(id)
        if type(id) == "number" and id > 0 and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    local base = C.SpellOf(cfg)
    if base and C_Spell.GetOverrideSpell then
        local ok, o = pcall(C_Spell.GetOverrideSpell, base)
        if ok and not issecret(o) then Add(o) end
    end
    Add(base)
    for _, id in ipairs(cfg.cdIDs or {}) do Add(id) end
    return out
end

local function Call(fn, ...)
    if not fn then return nil end
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

-- A readable table's NeverSecret field (nil when the table can't be read).
local function Flag(t, key)
    if t == nil or issecret(t) or type(t) ~= "table" then return nil end
    local v = t[key]
    if issecret(v) then return nil end
    return v
end

-- One spell: "cooldown" (already fed to the bar) | "ready" | nil (the game
-- won't say).
local function Check(bar, id)
    local S = C_Spell

    -- charge spells: the next charge's recharge, and the count
    local charges = Call(S.GetSpellCharges, id)
    local maxCharges = Flag(charges, "maxCharges")
    if type(maxCharges) == "number" and maxCharges > 1 then
        local current = charges.currentCharges
        if issecret(current) or current ~= nil then
            bar:FeedText("stack", true, "%d", current)
        end
        if Flag(charges, "isActive") == true then
            local dur = Call(S.GetSpellChargeDuration, id)
            bar:FeedCooldown(dur, charges.cooldownStartTime, charges.cooldownDuration)
            return "cooldown"
        end
        return "ready"
    end

    -- plain cooldowns: on cooldown unless it's only the global cooldown
    local info = Call(S.GetSpellCooldown, id)
    local active, onGCD = Flag(info, "isActive"), Flag(info, "isOnGCD")
    if active == nil then return nil end
    if active == true and onGCD ~= true then
        local dur = Call(S.GetSpellCooldownDuration, id, true)
        bar:FeedCooldown(dur, info.startTime, info.duration)
        return "cooldown"
    end
    return "ready"
end

-- Returns "cooldown" | "ready" | nil (the game won't say: keep the state).
-- On cooldown when any candidate spell is; ready when one answered and none is.
function C.UpdateBar(bar)
    local answered = false
    for _, id in ipairs(C.Candidates(bar.cfg)) do
        local res = Check(bar, id)
        if res == "cooldown" then
            bar.cdSpell = id
            return "cooldown"
        end
        if res then answered = true end
    end
    if not answered then return nil end
    bar.cdSpell = nil
    bar:FeedReady()
    return "ready"
end

C.state = setmetatable({}, { __mode = "k" })

function C.UpdateAll()
    for _, bar in ipairs(C.bars) do
        local ok, res = pcall(C.UpdateBar, bar)
        if ok then
            if res then C.state[bar] = res end
        else
            NS.Error("cooldown " .. tostring(C.SpellOf(bar.cfg)), res)
        end
    end
end

-- The game announces cooldown changes; a short sweep twice a second catches a
-- cooldown that ends without an event while any bar is running.
local ev = CreateFrame("Frame")
-- pet abilities report their cooldowns with the pet bar's events
for _, e in ipairs({ "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_CHARGES", "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD",
    "PET_BAR_UPDATE_COOLDOWN", "PET_BAR_UPDATE", "UNIT_PET" }) do
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then
        -- only our own pet matters: other players' pets don't wake us
        if e == "UNIT_PET" then ev:RegisterUnitEvent(e, "player") else ev:RegisterEvent(e) end
    end
end
ev:SetScript("OnEvent", function()
    if #C.bars > 0 then C.UpdateAll() end
end)

local elapsed = 0
ev:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    for _, bar in ipairs(C.bars) do
        if C.state[bar] == "cooldown" then
            C.UpdateAll()
            return
        end
    end
end)
