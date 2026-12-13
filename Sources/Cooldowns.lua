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

-- The spell whose texture a bar's icon shows (T-194). The ability's own ID (Corruption, 172)
-- is asked with the game's override applied (Hellcaller: Wither replaces Corruption). Every
-- readable answer is trusted, in and out of combat (an override that ended is forgotten); the
-- last readable override is only used while the answer is refused or secret, so the icon
-- never falls back to the base spell's picture just because combat hid the answer. Every
-- read is plain-checked; nothing is compared when secret.
C.iconSpell = setmetatable({}, { __mode = "k" })
function C.IconSpell(cfg)
    local base = C.SpellOf(cfg)
    if type(base) ~= "number" or not C_Spell.GetOverrideSpell then return base end
    local ok, o = pcall(C_Spell.GetOverrideSpell, base)
    local plain = ok and not issecret(o) and type(o) == "number"
    -- every readable answer is trusted, in combat too (a proc's override that ended is gone)
    if plain then
        C.iconSpell[cfg] = (o ~= base) and o or nil
        return (o ~= base) and o or base
    end
    -- refused or secret: the last readable override, else the base
    return C.iconSpell[cfg] or base
end

-- Every spell ID a bar's cooldown may live on: what the spell has turned into
-- right now (Command Demon becomes Axe Toss with a Felguard out), the spell
-- itself, and any extra IDs typed in (a pet's own ability, say).
--
-- T-334: the list is cached per bar config and handed out as it is (callers only read it; a
-- shared list is rebuilt in place). It is built again only when its plain inputs change: the
-- spell ID, the game's override of it (one cheap call, a plain number, asked every time so a
-- proc's swap is seen at once) or the typed-in IDs. Nothing about cooldown values is cached.
local EMPTY = {}        -- shared "nothing" for `x or {}`; never written
C.EMPTY = EMPTY
local candCache = setmetatable({}, { __mode = "k" })

function C.Candidates(cfg)
    local base = C.SpellOf(cfg)
    local ov = false
    if base and C_Spell.GetOverrideSpell then
        local ok, o = pcall(C_Spell.GetOverrideSpell, base)
        if ok and o ~= nil and not issecret(o) then ov = o end
    end
    local ids = cfg.cdIDs or EMPTY
    local n = #ids
    local e = candCache[cfg]
    if e and e.base == base and e.ov == ov and e.n == n then
        local same = true
        local src = e.src
        for i = 1, n do
            if src[i] ~= ids[i] then same = false break end
        end
        if same then return e.list end
    end
    if not e then
        e = { list = {}, src = {} }
        candCache[cfg] = e
    end
    e.base, e.ov, e.n = base, ov, n
    local out, src = e.list, e.src
    wipe(out)
    wipe(src)
    local function Add(id)
        if type(id) == "number" and id > 0 then
            for i = 1, #out do
                if out[i] == id then return end
            end
            out[#out + 1] = id
        end
    end
    if ov then Add(ov) end
    Add(base)
    for i = 1, n do
        src[i] = ids[i]
        Add(ids[i])
    end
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

-- One spell: "cooldown" (already fed to the bar, unless `test`) | "ready" |
-- nil (the game won't say). With test = true nothing is fed: a read-only look.
local function Check(bar, id, test)
    local S = C_Spell

    -- charge spells: the next charge's recharge, and the count
    local charges = Call(S.GetSpellCharges, id)
    local maxCharges = Flag(charges, "maxCharges")
    if type(maxCharges) == "number" and maxCharges > 1 then
        if not test then
            local current = charges.currentCharges
            if issecret(current) or current ~= nil then
                bar:FeedText("stack", true, "%d", current)
            end
        end
        if Flag(charges, "isActive") == true then
            if not test then
                local dur = Call(S.GetSpellChargeDuration, id)
                bar:FeedCooldown(dur, charges.cooldownStartTime, charges.cooldownDuration)
            end
            return "cooldown"
        end
        return "ready"
    end

    -- plain cooldowns: on cooldown unless it's only the global cooldown
    local info = Call(S.GetSpellCooldown, id)
    local active, onGCD = Flag(info, "isActive"), Flag(info, "isOnGCD")
    if active == nil then return nil end
    if active == true and onGCD ~= true then
        if not test then
            local dur = Call(S.GetSpellCooldownDuration, id, true)
            bar:FeedCooldown(dur, info.startTime, info.duration)
        end
        return "cooldown"
    end
    return "ready"
end

-- What the game shows in place of the bar's spell right now: base, override
-- (a plain number that differs from the base), or nil when there is none or
-- the answer can't be read.
local function Replacement(bar)
    local base = C.SpellOf(bar.cfg)
    if type(base) ~= "number" or not C_Spell.GetOverrideSpell then return base, nil end
    local ok, o = pcall(C_Spell.GetOverrideSpell, base)
    if not ok or issecret(o) or type(o) ~= "number" or o == base then return base, nil end
    return base, o
end

-- Is the bar's spell swapped for another, ready one right now? Darkglare turns
-- into its replacement for the length of a buff: the replacement may be used
-- while the main spell still cools down, so the icon must not grey. True only
-- when the game gives a readable override that differs from the spell, that
-- override is ready, the main spell is the one cooling down, and no extra ID
-- (a pet's own ability, say) is cooling down either. A read-only test.
local function Swapped(bar, base, o)
    local cfg = bar.cfg
    if not o then return false end
    if Check(bar, o, true) ~= "ready" then return false end
    if Check(bar, base, true) ~= "cooldown" then return false end
    for _, id in ipairs(cfg.cdIDs or EMPTY) do
        if type(id) == "number" and id ~= o and id ~= base and Check(bar, id, true) == "cooldown" then
            return false
        end
    end
    return true
end

-- A charge spell's segments (a resource bar with cfg.charges, drawn by Bar:FeedCharges).
-- How many are full, from what the game says:
--   currentCharges plain (out of combat)      : that number
--   charges.isActive false                    : all full
--   cooldown active and not on the GCD        : none
--   cooldown not active, or only the GCD      : with 2 charges exactly 1
--   3 or more charges between 1 and max - 1   : unknown (nil): the bar draws it
--                                               as unknown, never as a certain count
-- (the user's measurement, spell 17962: currentCharges secret in combat; maxCharges,
-- charges.isActive, cooldown.isActive and isOnGCD plain.) The count itself (secret)
-- only goes to the text. The edge: at 0 charges with the recharge nearly done and a GCD
-- running, isOnGCD can say true a moment early (it would read as 1); a bar that was at 0
-- stays at 0 on such a reading unless the game says SPELL_UPDATE_CHARGES, so the segment
-- does not flash full for the length of the GCD at most. Nothing secret is compared.
-- Returns "cooldown" | "ready" | nil (not a charge spell / unanswered).
local function FeedChargeBar(bar, id)
    local S = C_Spell
    local charges = Call(S.GetSpellCharges, id)
    local maxC = Flag(charges, "maxCharges")
    if type(maxC) ~= "number" or maxC < 2 then
        -- no charges (the talent that gave the extra one is gone, or the game says
        -- nothing of charges): a spell with one use, from the cooldown's plain flags.
        -- Ready or only the GCD: full; on cooldown: empty and the segment recharges
        -- through the cooldown's duration object (never read). The number follows.
        local info = Call(S.GetSpellCooldown, id)
        local cdOn, onGCD = Flag(info, "isActive"), Flag(info, "isOnGCD")
        if cdOn == nil then return nil end
        local one, dur = 1, nil
        if cdOn == true and onGCD ~= true then
            one = 0
            dur = Call(S.GetSpellCooldownDuration, id, true)
        end
        bar.chargeFull = one
        bar:FeedCharges(1, one, dur, one)
        return one == 1 and "ready" or "cooldown"
    end
    local cur = charges.currentCharges
    local active = Flag(charges, "isActive")
    local full
    if not issecret(cur) and type(cur) == "number" then
        full = math.max(0, math.min(maxC, cur))
    elseif active == false then
        full = maxC
    elseif active == true then
        local info = Call(S.GetSpellCooldown, id)
        local cdOn, onGCD = Flag(info, "isActive"), Flag(info, "isOnGCD")
        if cdOn == true and onGCD ~= true then
            full = 0
        elseif maxC == 2 then
            full = 1
            if cdOn == true and bar.chargeFull == 0 and C.event ~= "SPELL_UPDATE_CHARGES" then full = 0 end
            if cdOn == nil then full = bar.chargeFull or 1 end
        end
    end
    bar.chargeFull = full
    local dur
    if full == nil or full < maxC then dur = Call(S.GetSpellChargeDuration, id) end
    bar:FeedCharges(maxC, full, dur, cur)
    return (full ~= nil and full >= maxC) and "ready" or "cooldown"
end

-- Returns "cooldown" | "ready" | nil (the game won't say: keep the state).
-- On cooldown when any candidate spell is; ready when one answered and none is.
function C.UpdateBar(bar)
    if bar.cfg and bar.cfg.charges and bar.charges then
        for _, id in ipairs(C.Candidates(bar.cfg)) do
            local res = FeedChargeBar(bar, id)
            if res then return res end
        end
        return nil
    end
    -- before anything is fed: Bar:ApplyGrey reads it there
    local base, o = Replacement(bar)
    -- replaced: the game shows a replacement, whatever its cooldown (the glow
    -- that waits for it); swapped: the replacement is ready as well
    bar.replaced = o ~= nil
    local okS, sw = pcall(Swapped, bar, base, o)
    bar.swapped = okS and sw == true
    if not okS then NS.Error("cooldown swap " .. tostring(base), sw) end
    -- the gate of a swap-only glow (Container.lua) follows at once
    if bar.swapGate and NS.Containers and NS.Containers.GateBar then NS.Containers.GateBar(bar) end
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

-- /mab debug: one plain line that tells apart how the game swaps the icon (an
-- override spell the game reports by default / only when known, or only the
-- icon changing). Secret values print as "secret", nothing is compared.
local function Plain(v)
    if issecret(v) then return "secret" end
    return tostring(v)
end
local function Field(t, key)
    if t == nil then return "nil" end
    if issecret(t) then return "secret" end
    if type(t) ~= "table" then return "?" end
    return Plain(t[key])
end
local function Probe(fn, ...)
    local ok, v = pcall(fn, ...)
    if not ok then return "err" end
    return Plain(v)
end
function C.DescribeSwap(bar)
    local ok, text = pcall(function()
        local S = C_Spell
        local base = C.SpellOf(bar.cfg)
        if not base then return "swap: no spell" end
        local parts = { "swap " .. Plain(base) }
        local ov = S.GetOverrideSpell and Probe(S.GetOverrideSpell, base) or "?"
        local ovAll = S.GetOverrideSpell and Probe(S.GetOverrideSpell, base, 0, false) or "?"
        parts[#parts + 1] = "override=" .. ov .. " (onlyKnown=false: " .. ovAll .. ")"
        local function Cd(label, id)
            local okC, info = pcall(S.GetSpellCooldown, id)
            if not okC then info = nil end
            parts[#parts + 1] = ("%s isActive=%s isOnGCD=%s"):format(label, Field(info, "isActive"), Field(info, "isOnGCD"))
        end
        Cd("base", base)
        local o = S.GetOverrideSpell and select(2, pcall(S.GetOverrideSpell, base))
        if type(o) == "number" and not issecret(o) and o ~= base then Cd("override", o) end
        local okT, icon, orig, cond = pcall(S.GetSpellTexture, base)
        if okT then
            parts[#parts + 1] = ("texture=%s original=%s conditional=%s"):format(Plain(icon), Plain(orig), Plain(cond))
        else
            parts[#parts + 1] = "texture=err"
        end
        parts[#parts + 1] = "iconSpell=" .. Plain(C.IconSpell(bar.cfg)) .. " (remembered " .. Plain(C.iconSpell[bar.cfg]) .. ")"
        parts[#parts + 1] = "swapped=" .. Plain(bar.swapped)
        parts[#parts + 1] = "replaced=" .. Plain(bar.replaced)
        parts[#parts + 1] = "gate=" .. (NS.Containers and NS.Containers.DescribeGate and NS.Containers.DescribeGate(bar) or "none")
        return table.concat(parts, ", ")
    end)
    return ok and text or ("swap: error " .. tostring(text))
end

C.state = setmetatable({}, { __mode = "k" })

-- passes counted for /mab perf (Debug/Probe.lua): a plain counter, since login
C.updates, C.updatesSince = 0, GetTime()

function C.UpdateAll()
    C.updates = C.updates + 1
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
    "PET_BAR_UPDATE_COOLDOWN", "PET_BAR_UPDATE", "UNIT_PET",
    -- a swap (Darkglare's replacement) starts or ends: look at once, but only
    -- once per frame, as these come in bursts
    "COOLDOWN_VIEWER_SPELL_OVERRIDE_UPDATED", "SPELL_UPDATE_ICON" }) do
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then
        -- only our own pet matters: other players' pets don't wake us
        if e == "UNIT_PET" then ev:RegisterUnitEvent(e, "player") else ev:RegisterEvent(e) end
    end
end
-- T-397: every event only marks the bars dirty; the OnUpdate below runs one UpdateAll on the same
-- frame (events come before OnUpdate), however many events came: ~9 passes a second in combat
-- become at most one per frame. chargesSeen remembers a SPELL_UPDATE_CHARGES in the burst: the
-- pass then runs with C.event = "SPELL_UPDATE_CHARGES" (CHARGES wins, see UpdateBar's two-charge
-- rule), else C.event is nil. The old code ran one pass per event, in arrival order: with a
-- COOLDOWN and a CHARGES event in one frame the final chargeFull was the CHARGES pass's in either
-- order (after COOLDOWN-then-CHARGES it is 1; after CHARGES-then-COOLDOWN it stays 1 because the
-- 0-hold needs chargeFull == 0), which is what one pass with event = CHARGES gives.
local dirty = false
local chargesSeen = false
ev:SetScript("OnEvent", function(_, event)
    dirty = true
    if event == "SPELL_UPDATE_CHARGES" then chargesSeen = true end
end)

local elapsed = 0
ev:SetScript("OnUpdate", function(_, dt)
    if dirty then
        dirty = false
        local charges = chargesSeen
        chargesSeen = false
        if #C.bars > 0 then
            C.event = charges and "SPELL_UPDATE_CHARGES" or nil
            C.UpdateAll()
            C.event = nil
        end
    end
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    for _, bar in ipairs(C.bars) do
        -- (a bar with a swap-only glow is looked at too: a replacement can come
        -- and go while its spell is ready)
        if C.state[bar] == "cooldown" or bar.swapGate then
            C.UpdateAll()
            return
        end
    end
end)
