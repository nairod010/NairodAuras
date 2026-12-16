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
if NS.LoadMark then NS.LoadMark("loaded: Auras.lua + Ants.xml + Container.lua") end    -- (T-505) per-file load mark

local C = {}
NS.Cooldowns = C

local issecret = issecretvalue or function() return false end
-- (T-459) the built-ins the pass uses, as upvalues (a global lookup each time otherwise). C_Spell is the
-- table itself, not its functions: a hook another addon puts on a field is still seen.
local pcall, ipairs, type, wipe, GetTime = pcall, ipairs, type, wipe, GetTime
local C_Spell = C_Spell

C.bars = {}

-- T-407: the index spell ID -> bars, and the override each bar follows, kept from the bars' last
-- (re)build instead of asked of the game for every bar on every pass. Rebuilt (Reindex, below)
-- when the bars change (Clear / Add) and on the events that can change which spell a bar stands
-- for (spells, talents, spec, pet, swaps and icons), and by the safety look every few seconds.
local index = {}            -- [spellID] = { bar, ... } (the lists are kept and refilled)
local stale = true          -- the index is not what the bars are now
local gen = 0               -- one number per Reindex: a bar's cdGen says which index it is in
-- (T-509 A1) a Reindex marked a bar (cdWant) that no pass has read yet: it is not in the short list of an ids pass,
-- so the passes that walk every bar run until one has read it
local strayWant = false

local SyncEvents     -- (T-452) defined with the event frame below
function C.Clear()
    wipe(C.bars)
    for _, l in pairs(index) do wipe(l) end
    stale = true
    SyncEvents()
end
function C.Add(bar)
    C.bars[#C.bars + 1] = bar
    stale = true
    SyncEvents()
end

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

-- (T-413) while /mab perf is running (Debug/Probe.lua sets C.Profile), a pass adds up plain
-- debugprofilestop numbers in `prof`: reindex, game reads (Call), bar feeds, bars read, total. Nil
-- otherwise: each place costs one local test and nothing else.
local dps = debugprofilestop
local prof = nil

function C.Profile(t) prof = (dps and type(t) == "table") and t or nil end

local function Call(fn, ...)
    if not fn then return nil end
    local p = prof
    if p then
        local t0 = dps()
        local ok, a = pcall(fn, ...)
        p.reads = p.reads + (dps() - t0)
        p.nreads = p.nreads + 1
        if ok then return a end
        return nil
    end
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

-- (T-419) GetSpellCooldown hands out a new table on every call. Inside one UpdateAll pass (one
-- frame: the answer cannot change) a spell asked twice (a swap bar asks the override and the base
-- once to test the swap and once to feed; two bars on one spell) is asked once. The table is the
-- game's, kept only until the pass ends; outside a pass nothing is kept.
local inPass = false
local cdMemo = {}

local function CooldownOf(id)
    if not inPass then return Call(C_Spell.GetSpellCooldown, id) end
    local m = cdMemo[id]
    if m == nil then
        m = Call(C_Spell.GetSpellCooldown, id) or false
        cdMemo[id] = m
    end
    return m or nil
end

-- (T-445) GetSpellCharges answers nil for a spell without charges, and the same spell is asked by every
-- read of every bar (and again by a swap test). Two savings, neither changes an answer:
--   * a spell that answered "no charges" with a plain answer (nil, or a plain maxCharges of 1 or less) is
--     remembered with the index generation (noChg[id] = gen) and not asked again until the next Reindex
--     (spells, talents and spec changes make one) or a SPELL_UPDATE_CHARGES event (C.Flush clears it);
--   * inside one UpdateAll pass a charge spell's table is asked once (chMemo), as cdMemo does for the
--     cooldown table.
-- An error or a secret answer is never remembered as "no charges". The counters in `prof` count real calls.
local noChg = {}
local chMemo = {}

local function ChargesOf(id)
    if noChg[id] == gen then return nil end
    if inPass then
        local m = chMemo[id]
        if m ~= nil then return m or nil end
    end
    local p = prof
    local t0 = p and dps()
    local ok, c = pcall(C_Spell.GetSpellCharges, id)
    if p then
        p.reads = p.reads + (dps() - t0)
        p.nreads = p.nreads + 1
    end
    if not ok then return nil end
    if not issecret(c) then
        local none = c == nil
        if not none and type(c) == "table" then
            local m = c.maxCharges
            none = not issecret(m) and type(m) == "number" and m <= 1
        end
        if none then
            noChg[id] = gen
            return c
        end
    end
    if inPass then chMemo[id] = c or false end
    return c
end

-- A readable table's NeverSecret field (nil when the table can't be read).
local function Flag(t, key)
    if issecret(t) or t == nil or type(t) ~= "table" then return nil end
    local v = t[key]
    if issecret(v) then return nil end
    return v
end

-- (T-459) a cooldown table's two plain flags in one call: the table is tested once, then each value. The same
-- answers as Flag(info, "isActive"), Flag(info, "isOnGCD"): nil, nil for a table that can't be read, nil for a
-- value that is secret.
local function CdFlags(t)
    if issecret(t) or t == nil or type(t) ~= "table" then return nil, nil end
    local a, g = t.isActive, t.isOnGCD
    if issecret(a) then a = nil end
    if issecret(g) then g = nil end
    return a, g
end

-- Asks the game (one pcall, plain number) which spell stands in for the bar's now and keeps it with
-- the bar's candidate list: bar.cdOv (a number that differs from the base, else nil), bar.cdList (the
-- shared list C.Candidates keeps), bar.cdGen. Returns true when the override is not what it was.
local function RefreshBar(bar)
    local cfg = bar.cfg
    local list = C.Candidates(cfg)
    local e = candCache[cfg]
    local ov = e and e.ov
    if type(ov) ~= "number" or ov == C.SpellOf(cfg) then ov = nil end
    local changed = bar.cdGen ~= nil and bar.cdOv ~= ov
    bar.cdList, bar.cdOv, bar.cdGen = list, ov, gen
    return changed
end

-- Every bar's override and list again, and the index from them. A bar whose override changed is
-- marked (cdWant) so the pass that follows reads it. Nothing is read from the game but the
-- override of each bar's spell.
local function Reindex()
    gen = gen + 1
    stale = false
    for _, l in pairs(index) do wipe(l) end
    for _, bar in ipairs(C.bars) do
        if bar.cfg then
            if RefreshBar(bar) then bar.cdWant = true strayWant = true end
            for _, id in ipairs(bar.cdList) do
                local l = index[id]
                if not l then l = {} index[id] = l end
                l[#l + 1] = bar
            end
        end
    end
end

-- T-403: a pass from an event or the sweep (soft) skips feeding a bar whose state is the one it was
-- last fed: the same spell on cooldown with the same plain start and length, or ready again (a
-- global cooldown alone changes nothing for a bar that ignores it). Only plain numbers are
-- compared, after issecret said so; a secret start or length always feeds, as before. A forced
-- pass (C.UpdateAll() with no argument, the callers that rebuild bars) clears the memory first.
-- The memory is in bar.cdSigState ("cd" | "ready"), cdSigId, cdSigStart, cdSigLen, cdSigCfg,
-- cdSigSwap; bar.cdEnd is the plain end time of a running cooldown (the sweep's schedule).
local soft = false
-- (T-465 P-B) why the pass that is running was made, for /mab perf's count of secret feeds by pass: "forced" (a
-- direct C.UpdateAll() or UpdateBar), "ids", "uncertain", "charges", "override", "follow", "sweep", "safety". Set by
-- the caller before UpdateAll (C.Flush, C.Sweep), put back to "forced" when the pass ends. A plain string.
local passWhy = "forced"
-- (T-544) A running cooldown is fed again on a timer and after every uncertain event, whatever its plain numbers say.
-- Why: the text is drawn by the game from the duration object the bar was last fed (BaseTime = real left / modRate). An
-- object is a snapshot; when the cooldown's rate or length changes in the game with no event that names this spell (a
-- haste / rate effect starting, a reduction by another spell), the plain start / length / rate compared by the soft
-- memory and SameFeed may not show it, so the bar kept counting the old object (2-7 s above the action button). REFEED
-- is the longest a running bar goes without a fresh object (a bar fed in the last REFEED s, a secret one in combat is
-- fed every sweep, is left alone). forceRun: the pass that is running feeds the running bars it reads (the follow-up).
local REFEED = 2
local forceRun = false
-- (T-468) the event that started the pass, for /mab perf's worst pass: evLast / evN are the last event name and the
-- number of events since the last flush (set in C.OnEvent while prof is set); C.Flush hands them to the pass as
-- passEv / passEvN, which UpdateAll reads and clears. Plain strings and numbers only.
local evLast, evN = nil, 0
local passEv, passEvN = nil, 0
-- (T-490 S0.5) what scheduled the follow-up pass that is running ("unnamed" | "secret" | "plain" | "cat0" | "unknown", our
-- own strings; set by C.Sweep, nil for any other pass), and the keys of its changed / unchanged counters in prof.fu
local passFuCause = nil
local FU_KEYS = { unnamed = { "unnamedY", "unnamedN" }, secret = { "secretY", "secretN" }, plain = { "plainY", "plainN" },
    cat0 = { "cat0Y", "cat0N" }, unknown = { "unknownY", "unknownN" } }
-- a secret feed, counted for the window (prof only; the keys are the fixed strings above, set in Debug/Probe.lua)
local function CountSecretFeed(p)
    local sf = p.sf
    local n = sf and sf[passWhy]
    if n then sf[passWhy] = n + 1 end
end

-- (T-459) PlainNum and SwapKey were helper functions; both are inline now (see Check and UpdateBar). The
-- swap key is the swapped / replaced flags as one number: (swapped and 2 or 0) + (replaced and 1 or 0), a
-- change of either must feed the bar again.

-- (T-456) A plain re-feed of exactly what the bar was last fed is skipped. bar.cdFedId / cdFedStart / cdFedLen
-- are the spell and the plain start and length of the last real FeedCooldown from here (nil after a secret or
-- a missing one, and after a forced pass). The bar must still be in the state that feed left it in, the same
-- test Bar:FeedCooldown makes to take its short way: cdOn (the path it set; FeedIdle, FeedReady, FeedRange,
-- FeedValue, StopClock, a restyle and Release all clear it), active, grey and the swapped flag. Exact ==
-- on numbers that issecret said are plain (the caller checks), no tolerance: a moved start or length feeds.
-- What a feed does besides (the bar's timer, clock and swipe) would be rewritten with the same numbers.
-- (T-480) The cooldown rate (modRate, chargeModRate) rides along: `rate` is a plain number or nil (the caller checked
-- issecret; a secret rate makes the feed "not plain", as a secret start does), kept in bar.cdFedRate / cdSigRate. A
-- changed plain rate feeds again.
local function SameFeed(bar, id, st, ln, rate)
    local on = bar.cdOn
    return on ~= nil and on == bar.cdPath and bar.cdFedId == id and bar.cdFedStart == st and bar.cdFedLen == ln
        and bar.cdFedRate == rate
        and bar.active == true and bar.cdGrey == true and bar.cdOnSwap == (bar.swapped == true)
end

-- remembers a real feed (call it right after bar:FeedCooldown; `plain`: start, length and rate are plain)
local function NoteFeed(bar, id, st, ln, plain, rate)
    if plain then
        bar.cdFedId, bar.cdFedStart, bar.cdFedLen, bar.cdFedRate = id, st, ln, rate
    else
        bar.cdFedId = nil
    end
end

-- One spell: "cooldown" (already fed to the bar, unless `test`) | "ready" |
-- nil (the game won't say). With test = true nothing is fed: a read-only look.
-- swapKey (T-459): SwapKey(bar), worked out once by UpdateBar after bar.swapped / bar.replaced are set
-- (nil for a test look, which feeds nothing).
local function Check(bar, id, test, swapKey)
    local S = C_Spell

    -- charge spells: the next charge's recharge, and the count
    local charges = ChargesOf(id)
    local maxCharges = Flag(charges, "maxCharges")
    if type(maxCharges) == "number" and maxCharges > 1 then
        if not test then
            bar.cdCharges = true        -- (for the pass a charges event asks for)
            bar.cdSigState = nil        -- (a charge spell is always fed)
            local current = charges.currentCharges
            if issecret(current) or current ~= nil then
                local p = prof
                local t0 = p and dps()
                bar:FeedText("stack", true, "%d", current)
                if p then p.feeds = p.feeds + (dps() - t0) end
            end
        end
        if Flag(charges, "isActive") == true then
            if not test then
                local cst, cln = charges.cooldownStartTime, charges.cooldownDuration
                -- (T-480) the recharge's rate, raw to the bar; plain (a number or nil) only when issecret says so
                local crate = charges.chargeModRate
                local cplain = not issecret(cst) and not issecret(cln) and not issecret(crate)
                    and type(cst) == "number" and type(cln) == "number"
                local p = prof
                if cplain and SameFeed(bar, id, cst, cln, crate) then
                    -- (T-456) the same recharge, already running on the bar: nothing to feed
                    if p then p.fskip = p.fskip + 1 end
                else
                    local dur = Call(S.GetSpellChargeDuration, id)
                    local t0 = p and dps()
                    bar.cdFeedAt, bar.cdFeedWhy = GetTime(), passWhy       -- (T-544) when / why, for /mab debug and the refeed
                    bar:FeedCooldown(dur, cst, cln, crate)
                    if p then
                        p.feeds = p.feeds + (dps() - t0)
                        if cplain then p.fplain = p.fplain + 1 else p.fsecret = p.fsecret + 1 CountSecretFeed(p) end
                    end
                    NoteFeed(bar, id, cst, cln, cplain, crate)
                end
            end
            return "cooldown"
        end
        return "ready"
    end

    -- plain cooldowns: on cooldown unless it's only the global cooldown
    local info = CooldownOf(id)
    local active, onGCD = CdFlags(info)
    if active == nil then return nil end
    if active == true and onGCD ~= true then
        if not test then
            local st, ln = info.startTime, info.duration
            -- (T-459) PlainNum(st) and PlainNum(ln), inline: both checked for secrecy before either type test
            -- (T-480) the cooldown's rate, raw to the bar; "plain" also needs it to be a number or nil (issecret first)
            local rate = info.modRate
            local plain = not issecret(st) and not issecret(ln) and not issecret(rate)
                and type(st) == "number" and type(ln) == "number"
            if soft and plain and bar.cdSigState == "cd" and bar.cdSigId == id and bar.cdSigStart == st
                and bar.cdSigLen == ln and bar.cdSigRate == rate and bar.cdSigCfg == bar.cfg and bar.cdSigSwap == swapKey then
                -- the same cooldown, already running on the bar
            elseif plain and SameFeed(bar, id, st, ln, rate) then
                -- (T-456) the same spell, start and length as the last feed, and the bar still in that state
                -- (what the soft memory above cannot say when it was cleared: a charge spell, a forced pass)
                local p = prof
                if p then p.fskip = p.fskip + 1 end
            else
                local dur = Call(S.GetSpellCooldownDuration, id, true)
                local p = prof
                local t0 = p and dps()
                bar.cdFeedAt, bar.cdFeedWhy = GetTime(), passWhy           -- (T-544) when / why, for /mab debug and the refeed
                bar:FeedCooldown(dur, st, ln, rate)
                if p then
                    p.feeds = p.feeds + (dps() - t0)
                    if plain then p.fplain = p.fplain + 1 else p.fsecret = p.fsecret + 1 CountSecretFeed(p) end
                end
                if plain then
                    bar.cdSigState, bar.cdSigId, bar.cdSigStart, bar.cdSigLen = "cd", id, st, ln
                    bar.cdSigCfg, bar.cdSigSwap, bar.cdSigRate = bar.cfg, swapKey, rate
                else
                    bar.cdSigState = nil
                end
                NoteFeed(bar, id, st, ln, plain, rate)
            end
            bar.cdEnd = plain and (st + ln) or nil
        end
        return "cooldown"
    end
    return "ready"
end

-- (the override a bar stands for is bar.cdOv, kept by RefreshBar / Reindex above: a plain number
-- that differs from the base, or nil when there is none or the answer can't be read)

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
    local extra = cfg.cdIDs or EMPTY
    for i = 1, #extra do
        local id = extra[i]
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
    local charges = ChargesOf(id)
    local maxC = Flag(charges, "maxCharges")
    if type(maxC) ~= "number" or maxC < 2 then
        -- no charges (the talent that gave the extra one is gone, or the game says
        -- nothing of charges): a spell with one use, from the cooldown's plain flags.
        -- Ready or only the GCD: full; on cooldown: empty and the segment recharges
        -- through the cooldown's duration object (never read). The number follows.
        local info = CooldownOf(id)
        local cdOn, onGCD = CdFlags(info)
        if cdOn == nil then return nil end
        local one, dur = 1, nil
        if cdOn == true and onGCD ~= true then
            one = 0
            dur = Call(S.GetSpellCooldownDuration, id, true)
        end
        bar.chargeFull = one
        local p = prof
        local t0 = p and dps()
        bar:FeedCharges(1, one, dur, one)
        if p then p.feeds = p.feeds + (dps() - t0) end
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
        local info = CooldownOf(id)
        local cdOn, onGCD = CdFlags(info)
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
    local p = prof
    local t0 = p and dps()
    bar:FeedCharges(maxC, full, dur, cur)
    if p then p.feeds = p.feeds + (dps() - t0) end
    return (full ~= nil and full >= maxC) and "ready" or "cooldown"
end

-- Returns "cooldown" | "ready" | nil (the game won't say: keep the state).
-- On cooldown when any candidate spell is; ready when one answered and none is.
function C.UpdateBar(bar)
    bar.cdEnd = nil         -- set again below by a plain running cooldown
    -- (T-407) the override and the candidates come from the last Reindex; a bar updated on its own
    -- (Bars.lua) before the next one asks now and has the index made again
    if bar.cdGen ~= gen then
        RefreshBar(bar)
        stale = true
    end
    local list = bar.cdList
    if bar.cfg and bar.cfg.charges and bar.charges then
        bar.cdCharges = true
        bar.cdSigState = nil
        for i = 1, #list do
            local res = FeedChargeBar(bar, list[i])
            if res then return res end
        end
        return nil
    end
    bar.cdCharges = nil     -- a charge spell sets it again in Check
    -- before anything is fed: Bar:ApplyGrey reads it there
    local base = C.SpellOf(bar.cfg)
    local o = type(base) == "number" and bar.cdOv or nil
    -- replaced: the game shows a replacement, whatever its cooldown (the glow
    -- that waits for it); swapped: the replacement is ready as well
    bar.replaced = o ~= nil
    -- (T-459) a bar with no override is never swapped (Swapped's first test): no pcall for it. The flags are
    -- set before anything is fed (Bar:ApplyGrey and SameFeed read them).
    local okS, sw = true, false
    if o then
        local p = prof
        if p then
            -- (M1) override bars read, and the time of the swap test without the game reads inside it
            local t0, r0 = dps(), p.reads
            okS, sw = pcall(Swapped, bar, base, o)
            p.swap = p.swap + (dps() - t0) - (p.reads - r0)
            p.nov = p.nov + 1
        else
            okS, sw = pcall(Swapped, bar, base, o)
        end
    end
    bar.swapped = okS and sw == true
    if not okS then NS.Error("cooldown swap " .. tostring(base), sw) end
    -- (T-459) SwapKey once for this read: the soft memory and the ready test compare it
    local swapKey = (bar.swapped and 2 or 0) + (bar.replaced and 1 or 0)
    -- the gate of a swap-only glow (Container.lua) follows at once
    if bar.swapGate and NS.Containers and NS.Containers.GateBar then
        local p = prof
        local t0 = p and dps()
        NS.Containers.GateBar(bar)
        if p then p.feeds = p.feeds + (dps() - t0) end
    end
    local answered = false
    for i = 1, #list do
        local id = list[i]
        local res = Check(bar, id, nil, swapKey)
        if res == "cooldown" then
            bar.cdSpell = id
            return "cooldown"
        end
        if res then answered = true end
    end
    if not answered then return nil end
    bar.cdSpell = nil
    -- ready again after ready (a global cooldown came and went): nothing to feed
    if not (soft and bar.cdSigState == "ready" and bar.cdSigCfg == bar.cfg and bar.cdSigSwap == swapKey) then
        local p = prof
        local t0 = p and dps()
        bar:FeedReady()
        if p then p.feeds = p.feeds + (dps() - t0) p.fready = p.fready + 1 end
        bar.cdSigState, bar.cdSigCfg, bar.cdSigSwap = "ready", bar.cfg, swapKey
    end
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
local state = C.state       -- (T-459) the same table (made once, never replaced): one field lookup less per use

-- passes counted for /mab perf (Debug/Probe.lua): a plain counter, since login
C.updates, C.updatesSince = 0, GetTime()

-- T-407: a selective pass reads only the bars it asks for. Every bar the event names (the index
-- gives them: bar.cdWant), every bar the game has not answered yet, and, by the flags the event
-- sets, the bars that are running (a cooldown that may have been cut or reset; a swap-only glow)
-- and the bars with charges.
-- (T-415) selWide: also the bars the game has not answered yet. selRunning (only an override event
-- sets it): the running and swap-glow bars. An event that names no spell (uncertain) asks for the
-- named bars, the charge bars and the unanswered ones; the running bars wait for the follow-up pass.
local selRunning, selCharges, selWide = false, false, false

local function Wants(bar)
    if bar.cdWant then return true end
    local st = state[bar]
    -- a bar the game has not answered yet: only the passes that look wide ask for it
    if st == nil then return selWide end
    if selRunning and (st == "cooldown" or bar.swapGate) then return true end
    if selCharges and bar.cdCharges then return true end
    return false
end

-- (T-431) The follow-up after an uncertain event (a SPELL_UPDATE_COOLDOWN whose payload is secret or
-- categorised) used to read every bar. Now it reads the bars that could have changed and were not
-- answered by the uncertain pass itself (mode "follow"):
--   * a bar read at or after the last uncertain event (the named, charge and unanswered bars of that
--     pass; bar.cdReadAt, a GetTime) already has the answer: skipped;
--   * a bar that shows a cooldown (its start and length are secret in combat, so every read is a full
--     feed) is read at most once per RUN_GAP, unless its plain end (bar.cdEnd) has come: then it is read
--     at once. For a secret cooldown (no plain end) a reset, a cut or the natural end that no event
--     named shows up to RUN_GAP late (it was up to 0.5 s): the one trade of this change, and RUN_GAP =
--     0.5 gives the old latency back. A swap-gated bar is always read (its replacement can come and go);
--   * every other bar (ready, or unanswered) is read: a cooldown shared with a spell just cast starts on
--     it, and that must still show within 0.5 s. A ready bar's read is cheap: the signature skips its feed.
-- Several uncertain events inside the 0.5 s window are one follow-up (one flag, one wake); the 4 s safety
-- pass still reads every bar.
local RUN_GAP = 1.0
local uncertainAt = 0       -- GetTime of the flush that last saw an uncertain event

local function FollowWants(bar, now)
    if bar.cdWant then return true end
    local running = state[bar] == "cooldown"
    -- a plain end that has come is read at once (what the sweep's Due does), whatever RUN_GAP says and
    -- even when the uncertain pass read the bar a moment ago (T-434); cdEnd is a plain number by
    -- construction (nil for a secret cooldown)
    if running then
        local e = bar.cdEnd
        if e and now >= e then return true end
    end
    local at = bar.cdReadAt
    if at and at >= uncertainAt then return false end
    if running and at and not bar.swapGate and now - at < RUN_GAP then return false end
    return true
end

-- the bars the spells in `ids` (a set { [spellID] = true }) stand for, marked for the next pass.
-- (T-509 A1) They are also listed once each in `marked` (bar.cdMk says it is there), so an event that names only
-- spells (an ids pass) walks this short list instead of every bar twice (Flush's look for work, UpdateAll's loop).
local marked = {}
local function MarkIds(ids)
    for id in pairs(ids) do
        local l = index[id]
        if l then
            for i = 1, #l do
                local bar = l[i]
                bar.cdWant = true
                if not bar.cdMk then
                    bar.cdMk = true
                    marked[#marked + 1] = bar
                end
            end
        end
    end
end
-- (T-509 A1) the list is emptied after the pass; the flag goes with it
local function ClearMarked()
    for i = 1, #marked do
        marked[i].cdMk = nil
        marked[i] = nil
    end
end

-- Is a bar worth looking at in the sweep? A running cooldown with a plain end is only looked at
-- once that time has come (nothing is read before); a secret one, a charge bar, a bar with a
-- swap-only glow is looked at every sweep, as before.
local function Due(bar, now)
    if bar.swapGate then return true end
    if state[bar] ~= "cooldown" then return false end
    local e = bar.cdEnd
    return e == nil or now >= e
end

-- (T-427) asks for the 0.5 s sweep (defined with the sweep wake below)
local ArmSweep

-- One pass over the bars.
--   UpdateAll()        every bar, always fed (the callers that rebuild or restyle bars)
--   UpdateAll("soft")    every bar; a bar whose state is the one it was fed is left alone
--   UpdateAll("soft", true)  only the bars Wants() picks (marked by the event, unanswered, and the
--                        running / charge bars the flags ask for), soft
--   UpdateAll("sweep")   only the bars that are due (Due above), soft
--   UpdateAll("follow")  (T-431) the follow-up after an uncertain event: FollowWants picks the bars, soft
-- C.updates counts every pass that ran. The index is made again first when it is stale (and for
-- the forced pass: the callers that rebuild bars).
function C.UpdateAll(mode, selective, list)
    C.updates = C.updates + 1
    local p = prof
    local tStart = p and dps()
    -- (T-468) the worst single pass of a /mab perf window: the counters at the start, so the end can say what this
    -- pass alone spent (plain numbers), the longest single bar read, and the heap at the start
    local b0, r0, nr0, f0, sw0, nv0, fp0, fs0, kb0, rx0
    local longMs, longBar, longRes = 0, nil, nil
    local sch, fr0 = 0, 0       -- (T-490 S0.5) bars whose state changed in this pass; the ready feeds at its start
    if p then
        fr0 = p.fready
        b0, r0, nr0, f0, sw0, nv0, fp0, fs0 = p.bars, p.reads, p.nreads, p.feeds, p.swap, p.nov, p.fplain, p.fsecret
        kb0 = collectgarbage("count")
    end
    if stale or mode == nil then
        Reindex()
        if p then rx0 = dps() - tStart p.reindex = p.reindex + rx0 end
    end
    soft = mode ~= nil
    -- (T-459) the memos are emptied at the end of every pass; only a pass that was cut short by an error
    -- (inPass still true) leaves them full, so only then are they emptied here
    if inPass then
        wipe(cdMemo)
        wipe(chMemo)
    end
    inPass = true
    local need = false      -- (T-427) a bar is left on cooldown or swap-gated: the sweep must run
    local tNow = GetTime()  -- (T-431) when each bar read in this pass was read (bar.cdReadAt); (T-459) also the sweep's `now`
    -- (T-459) which bars the pass reads, decided once: 0 every bar, 1 the due ones (sweep), 2 the follow-up's
    -- (FollowWants), 3 the ones Wants picks. A marked bar (cdWant) is read in 2 and 3 without the call.
    local kind = 0
    if mode == "sweep" then kind = 1
    elseif mode == "follow" then kind = 2
    elseif mode == "refeed" then kind = 4      -- (T-544) the running bars not fed for REFEED s
    elseif selective then kind = 3 end
    -- (T-509 A1) `list`: the bars an ids event marked (kind 3 only); every one of them is read, nothing else is looked at
    local bars = list or C.bars
    for i = 1, #bars do
        local bar = bars[i]
        if not bar then break end
        if mode == nil then bar.cdSigState, bar.cdFedId = nil, nil end     -- (T-456) a forced pass feeds every bar
        local skip = false
        if kind ~= 0 then
            if kind == 1 then skip = not Due(bar, tNow)
            elseif bar.cdWant then skip = false
            elseif kind == 2 then skip = not FollowWants(bar, tNow)
            elseif kind == 4 then
                -- our own clock only (bar.cdFeedAt is a GetTime of ours): a running bar fed lately is left alone
                local fa = bar.cdFeedAt
                skip = state[bar] ~= "cooldown" or (fa ~= nil and tNow - fa < REFEED)
            else skip = not Wants(bar) end
        end
        if not skip then
            -- (T-544) a running bar read by a refeed / forced pass is fed again whatever its plain numbers say
            if (kind == 4 or forceRun) and state[bar] == "cooldown" then bar.cdSigState, bar.cdFedId = nil, nil end
            bar.cdWant = nil
            bar.cdReadAt = tNow
            if p then p.bars = p.bars + 1 end
            local ok, res
            local prev = p and state[bar]       -- (T-490 S0.5) a state change is a change
            if p then
                -- (M1) the whole of the bar's read, for the split of the pass's rest
                local t0 = dps()
                ok, res = pcall(C.UpdateBar, bar)
                local dt = dps() - t0
                p.body = p.body + dt
                if dt > longMs then longMs, longBar, longRes = dt, bar, res end
            else
                ok, res = pcall(C.UpdateBar, bar)
            end
            if ok then
                if res then state[bar] = res end
            else
                NS.Error("cooldown " .. tostring(bar.cfg and C.SpellOf(bar.cfg)), res)
            end
            if p and state[bar] ~= prev then sch = sch + 1 end
            if state[bar] == "cooldown" or bar.swapGate then need = true end
        end
    end
    inPass = false
    wipe(cdMemo)
    wipe(chMemo)
    soft = false
    -- (T-509 A1) a pass that looked at every bar and honours the marks has read what a Reindex marked
    if not list and kind ~= 1 and kind ~= 4 then strayWant = false end
    local why, evName, evCount = passWhy, passEv, passEvN
    passWhy = "forced"      -- (T-465) the next pass says again what it is for
    passEv, passEvN = nil, 0
    local fuCause = passFuCause
    passFuCause = nil
    if need then ArmSweep() end
    if p then
        local ms = dps() - tStart
        -- (T-490 S0.5) a follow-up pass: did it change a bar? A real feed (plain ones that SameFeed / the soft memory did
        -- not skip, and every secret one: it cannot be compared), a ready feed, or a state change
        local keys = fuCause and FU_KEYS[fuCause]
        if keys and p.fu then
            local changed = (p.fplain - fp0) + (p.fsecret - fs0) + (p.fready - fr0) + sch > 0
            local k = changed and keys[1] or keys[2]
            p.fu[k] = p.fu[k] + 1
        end
        p.passes = p.passes + 1
        p.total = p.total + ms
        p.nbars = p.nbars + #C.bars
        local w = p.worst
        if w and ms > w.ms then
            -- (T-468) a new worst single pass: kept as plain numbers and our own strings (the event's name is the
            -- game's plain string; the spell is the bar's own configured id, a plain number)
            w.ms, w.why, w.mode = ms, why, mode or "all"
            w.ev, w.evN = evName or "", evCount
            w.combat = InCombatLockdown() and true or false
            w.bars, w.nbars = p.bars - b0, #C.bars
            w.reads, w.nreads = p.reads - r0, p.nreads - nr0
            w.feeds, w.swap, w.nov = p.feeds - f0, p.swap - sw0, p.nov - nv0
            w.fplain, w.fsecret = p.fplain - fp0, p.fsecret - fs0
            w.reindex = rx0 or 0
            w.kb = collectgarbage("count") - kb0
            w.longMs = longMs
            local id = longBar and longBar.cfg and C.SpellOf(longBar.cfg)
            w.longId = (type(id) == "number" and not issecret(id)) and id or 0
            w.longRes = longRes or "none"
            w.longOv = longBar and longBar.cdOv ~= nil or false
            w.longCh = longBar and longBar.cdCharges == true or false
            w.caller = ""
            if mode == nil and debugstack then
                local okS, s = pcall(debugstack, 2, 1, 0)
                if okS and type(s) == "string" then w.caller = s:sub(1, 160) end
            end
        end
    end
end

-- The game announces cooldown changes; a short sweep twice a second catches a
-- cooldown that ends without an event while any bar is running.
local ev = CreateFrame("Frame")
C.frame = ev   -- (T-412) read by Debug/Probe.lua
-- pet abilities report their cooldowns with the pet bar's events
-- (T-452) registered only while cooldown bars exist (the Items pattern, T-427): C.Add / C.Clear call
-- SyncEvents in the same frame as the rebuild, which then makes a forced pass of the new bars, so
-- nothing an event would have said is missed. With no bar every one of these events was a wasted
-- dispatch (the handler's first test is the bar count).
-- (T-471) SPELL_UPDATE_COOLDOWN is not on this frame any more: Core's one dispatcher (NS.CdEvent) hands it to
-- C.OnEvent, subscribed and dropped with the others below.
local EVENTS = { "SPELL_UPDATE_CHARGES", "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD",
    "PET_BAR_UPDATE_COOLDOWN", "PET_BAR_UPDATE", "UNIT_PET",
    -- a swap (Darkglare's replacement) starts or ends: look at once, but only
    -- once per frame, as these come in bursts
    "COOLDOWN_VIEWER_SPELL_OVERRIDE_UPDATED", "SPELL_UPDATE_ICON",
    -- (T-407) what spell a bar stands for can change with talents and the spec: the index follows
    "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "PLAYER_SPECIALIZATION_CHANGED" }
local registered = false
function SyncEvents()
    local want = #C.bars > 0
    if want == registered then return end
    registered = want
    if want then NS.CdEvent.On("cd", C, "OnEvent") else NS.CdEvent.Off("cd") end
    for _, e in ipairs(EVENTS) do
        if not want then
            ev:UnregisterEvent(e)
        elseif not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then
            -- only our own pet matters: other players' pets don't wake us
            if e == "UNIT_PET" or e == "PLAYER_SPECIALIZATION_CHANGED" then ev:RegisterUnitEvent(e, "player")
            else ev:RegisterEvent(e) end
        end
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
-- T-403: what an event asks for.
--   SPELL_UPDATE_COOLDOWN with a plain spellID and no cooldown category (Blizzard's documentation:
--   a nil spellID means "all cooldowns changed"; baseSpellID is set when spellID is an override)
--   asks only for the bars that follow that spell (passIds); every other event, a nil, secret or
--   categorised payload asks for every bar (dirty). Both are soft passes: a bar whose state is
--   the one it was fed is not fed again. At most one pass per frame: a full request covers the ids.
--
-- T-407: what an event asks for now (the causes are counted in C.causes):
--   forced   spells, talents, spec, login, pet bar, pet: the index is made again and every bar is
--            looked at (a soft pass)
--   ids      SPELL_UPDATE_COOLDOWN names a plain spell (also base / override): only the bars the
--            index lists for it
--   uncertain  SPELL_UPDATE_COOLDOWN with no plain spell, or with a cooldown category (a shared
--            cooldown: other spells may be on it), and PET_BAR_UPDATE_COOLDOWN: the named bars, the
--            bars with charges and the unanswered bars now (T-415: not the running bars: their start
--            and length are secret in combat, so each read is a full feed). A running bar that was
--            reset or cut by an event naming no spell, and a ready bar that shares the cooldown, are
--            looked at by the follow-up pass at the next 0.5 s tick
--   charges  SPELL_UPDATE_CHARGES: the bars with charges (C.event tells the two-charge rule)
--   override SPELL_UPDATE_ICON / COOLDOWN_VIEWER_SPELL_OVERRIDE_UPDATED: the overrides are asked
--            again (one pcall per bar), the bars whose override changed, the named bars, the
--            running and swap-glow bars are looked at
-- A bar is read from the game only when its pass asks for it.
local dirty = false
local chargesSeen = false
local idsDirty = false
local uncertain, overrideSeen, followUp = false, false, false
-- (T-490) a named SPELL_UPDATE_COOLDOWN with a plain category 0 was seen: an ids pass, but the follow-up stays
local cat0Seen = false
-- (T-490 S0.5) what scheduled the follow-up, kept only while /mab perf runs: the flags are set in C.OnEvent and read
-- (and cleared) when the follow-up runs; passFuCause tells UpdateAll which one this follow-up is
local fuUn, fuSe, fuPl, fuC0 = false, false, false, false
local passIds = {}
-- (T-509 A1) passes made by event flushes, plain counters for /mab perf: narrow = the marked bars only (narrowBars
-- = how many were read in them), scan = every bar looked at (uncertain, charges, override, a Reindex mark), all = a
-- forced / "all bars" request, none = an event whose spells no bar follows (no pass)
C.passStat = { narrow = 0, narrowBars = 0, scan = 0, all = 0, none = 0 }
C.causes = { forced = 0, ids = 0, uncertain = 0, charges = 0, override = 0, followup = 0, safety = 0, sweep = 0, refeed = 0 }
local SAFETY = 4            -- seconds between the soft looks at every bar while one is recovering

-- a payload number, if it is plain, is a spell the pass will look for
local function AddId(v)
    if not issecret(v) and type(v) == "number" then
        passIds[v] = true
        idsDirty = true
    end
end

-- (T-427) No always-on OnUpdate. An event sets its flags and marks the shared one-frame flush
-- (T-471: NS.CdFlush, Core.lua, which Items uses too): it runs after the frame's events and before the draw,
-- as the old per-frame script did, and calls C.Flush. The 0.5 s sweep is a NS.NewWake, armed only while a bar
-- is on cooldown or swap-gated, or a follow-up is waiting. The scripts call C.OnEvent / C.Flush / C.Sweep
-- through the table so /mab perf can time them (Debug/Probe.lua).
local MarkFlush = NS.CdFlush.Mark

function C.OnEvent(_, event, spellID, baseSpellID, category)
    if prof then evLast, evN = event, evN + 1 end
    if event == "SPELL_UPDATE_COOLDOWN" then
        -- the plain flags first: asked of a possibly secret payload before anything else
        local named = not issecret(spellID) and type(spellID) == "number"
        if named then AddId(spellID) end
        if not issecret(baseSpellID) then AddId(baseSpellID) end
        -- (T-490 A1) the order matters: no plain spell, or a secret category, is uncertain BEFORE any comparison of the
        -- category. A plain category 0 is "no category" (Blizzard's CooldownViewerItemData.lua:176 only acts on
        -- `spellCategory ~= 0`): the event is as good as a nil category, an ids pass for the named spell. It still
        -- schedules the follow-up (cat0Seen), so what the wider pass used to read at once is read 0.5 s later at most.
        local p = prof
        if not named or issecret(category) then
            uncertain = true
            if p then
                if not named then
                    p.unamed = p.unamed + 1
                    fuUn = true
                else
                    p.usecret = p.usecret + 1
                    fuSe = true
                end
            end
        elseif category ~= nil then
            if category == 0 then
                cat0Seen = true
                if p then p.ucat0 = p.ucat0 + 1 fuC0 = true end
            else
                uncertain = true
                if p then
                    -- (T-465 P-B) a plain category: its value counted, plain numbers only as keys, at most 16 different ones
                    p.uplain = p.uplain + 1
                    fuPl = true
                    if type(category) == "number" then
                        local cc = p.ucat
                        local n = cc[category]
                        if n then cc[category] = n + 1 elseif p.ucatN < 16 then cc[category] = 1 p.ucatN = p.ucatN + 1 end
                    end
                end
            end
        end
    elseif event == "SPELL_UPDATE_CHARGES" then
        chargesSeen = true
    elseif event == "SPELL_UPDATE_ICON" or event == "COOLDOWN_VIEWER_SPELL_OVERRIDE_UPDATED" then
        AddId(spellID)
        AddId(baseSpellID)
        overrideSeen = true
        stale = true
    elseif event == "PET_BAR_UPDATE_COOLDOWN" then
        uncertain = true
    else
        dirty = true
        stale = true
    end
    MarkFlush("cd")
end
ev:SetScript("OnEvent", function(...) C.OnEvent(...) end)

-- the sweep: while a bar is on cooldown or swap-gated (or a follow-up waits), 0.5 s apart
local sweepWake, safetyAt, refeedAt = nil, nil, nil
local function Wake()
    if not sweepWake then
        sweepWake = NS.NewWake("cooldowns", function(now) C.Sweep(now) end)
        C.wake = sweepWake
    end
    return sweepWake
end

-- (the forward-declared local above UpdateAll) asks for a sweep in 0.5 s unless one is pending; the
-- sweep itself re-arms at its end whatever the state of `due` while it runs
function ArmSweep()
    local w = Wake()
    if not w.due then w:At(GetTime() + 0.5) end
end

-- the event burst's pass(es): one per frame, however many events came
function C.Flush()
    if dirty or idsDirty or uncertain or cat0Seen or chargesSeen or overrideSeen then
        passEv, passEvN = evLast, evN       -- (T-468) read by the pass below
        local all, charges, unc, ovr, ids = dirty, chargesSeen, uncertain, overrideSeen, idsDirty
        local c0 = cat0Seen         -- (T-490) a named category-0 event: no wider pass, but the follow-up
        dirty, chargesSeen, uncertain, overrideSeen, idsDirty, cat0Seen = false, false, false, false, false, false
        -- (T-445) a charges event: a spell's charges may have appeared or gone, so "no charges" is asked again
        if charges then wipe(noChg) end
        if #C.bars > 0 then
            local K = C.causes
            C.event = charges and "SPELL_UPDATE_CHARGES" or nil
            if all then
                K.forced = K.forced + 1
                passWhy = "forced"
                C.passStat.all = C.passStat.all + 1
                C.UpdateAll("soft")
                ClearMarked()
            else
                if stale then Reindex() end
                MarkIds(passIds)
                -- (T-509 A1) an event that names only plain spells (no uncertain, charges or override cause, and no bar
                -- a Reindex marked that is not on the list) asks for exactly the marked bars: Wants() would pick
                -- those and nothing else (an unanswered bar only counts for selWide, a running one for selRunning, a
                -- charge bar for selCharges: all off here), so the short list is walked and the scan over every bar is
                -- skipped. Everything else keeps the scan.
                local fast = not (unc or charges or ovr or strayWant)
                local want = false
                if fast then
                    want = #marked > 0
                else
                    selRunning, selCharges, selWide = ovr, unc or charges, unc or ovr
                    for _, bar in ipairs(C.bars) do
                        if Wants(bar) then want = true break end
                    end
                end
                local PS = C.passStat
                if want then
                    -- (T-465 P-B) what the pass is counted as: the most uncertain reason first
                    passWhy = unc and "uncertain" or (charges and "charges") or (ovr and "override") or "ids"
                    if fast then
                        PS.narrow = PS.narrow + 1
                        PS.narrowBars = PS.narrowBars + #marked
                        C.UpdateAll("soft", true, marked)
                    else
                        PS.scan = PS.scan + 1
                        C.UpdateAll("soft", true)
                    end
                else
                    PS.none = PS.none + 1
                end
                ClearMarked()
                selRunning, selCharges, selWide = false, false, false
                if ids then K.ids = K.ids + 1 end
                if unc then K.uncertain = K.uncertain + 1 followUp = true uncertainAt = GetTime()
                elseif c0 then followUp = true uncertainAt = GetTime() end      -- (T-490) the follow-up stays as it was
                if charges then K.charges = K.charges + 1 end
                if ovr then K.override = K.override + 1 end
            end
            C.event = nil
        end
        wipe(passIds)
    end
    evLast, evN, passEv, passEvN = nil, 0, nil, 0
    -- an uncertain event left a follow-up: the sweep does it in about 0.5 s
    if followUp then ArmSweep() end
end

-- every 0.5 s while it is needed (NS.NewWake calls it with GetTime(); errors go to NS.Error there)
function C.Sweep(now)
    now = now or GetTime()
    -- after an uncertain event: one look at the bars that could have changed and were not read since it
    -- (T-431, see FollowWants: not every bar any more)
    if followUp then
        followUp = false
        safetyAt = nil
        if #C.bars > 0 then
            C.causes.followup = C.causes.followup + 1
            passWhy = "follow"
            -- (T-490 S0.5) the cause that scheduled it, for /mab perf (flags set only while a window is open)
            passFuCause = fuUn and "unnamed" or fuSe and "secret" or fuPl and "plain" or fuC0 and "cat0" or "unknown"
            forceRun = true          -- (T-544) an event that named no spell may have changed a rate: running bars get a fresh object
            C.UpdateAll("follow")
            forceRun = false
        end
        fuUn, fuSe, fuPl, fuC0 = false, false, false, false
        Wake():At(now + 0.5)
        return
    end
    local any, due = false, false
    for _, bar in ipairs(C.bars) do
        -- (a bar with a swap-only glow is looked at too: a replacement can come
        -- and go while its spell is ready)
        if C.state[bar] == "cooldown" or bar.swapGate then
            any = true
            if Due(bar, now) then due = true break end
        end
    end
    if not any then
        safetyAt = nil      -- nothing recovering: no sweep until a pass leaves a bar on cooldown again
        refeedAt = nil
        return
    end
    -- (T-544) every REFEED seconds the running bars not fed in that time get a fresh duration object (see REFEED)
    refeedAt = refeedAt or (now + REFEED)
    if now >= refeedAt then
        refeedAt = now + REFEED
        C.causes.refeed = (C.causes.refeed or 0) + 1
        passWhy = "refeed"
        C.UpdateAll("refeed")
    end
    -- every SAFETY seconds a soft look at every bar (and the overrides asked again) while one is
    -- recovering: the net for a change no event named. It was 2 s when every pass read every bar;
    -- the index, the charge / running / uncertain rules above and the follow-up now cover each
    -- documented event, so the net only guards what no event announces. (T-427: counted in real
    -- time from the first sweep that saw a bar recovering, not in 0.5 s ticks.)
    safetyAt = safetyAt or (now + SAFETY)
    if now >= safetyAt then
        safetyAt = now + SAFETY
        stale = true
        C.causes.safety = C.causes.safety + 1
        passWhy = "safety"
        C.UpdateAll("soft")
    elseif due then
        C.causes.sweep = C.causes.sweep + 1
        passWhy = "sweep"
        C.UpdateAll("sweep")
    end
    -- a bar is still recovering (or swap-gated): look again in 0.5 s
    Wake():At(now + 0.5)
end

-- (T-447) /mab debug: which answers about a running cooldown are plain in combat. Run only when the
-- command is typed (nothing per frame or per event). For up to 6 running cooldown bars (all bars if
-- none runs) one line each: the cooldown table's isActive / isOnGCD / startTime / duration, the
-- duration object's IsZero / HasSecretValues / GetRemainingDuration, and whether GetSpellCharges
-- answers nil, a table or a secret. The duration object is asked as Check asks it:
-- C_Spell.GetSpellCooldownDuration(id, true) (the second argument is the one the feed has always
-- passed; its meaning is not in the annotations, so the probe keeps it identical).
-- A value is shown only when issecret says it is plain; a secret prints as the word "secret".
local function Show(v)
    if issecret(v) then return "secret" end
    return tostring(v)
end

local function Probe1(fn, ...)
    local ok, a = pcall(fn, ...)
    if not ok then return "error" end
    return Show(a)
end

local function ProbeLine(bar, id)
    local S = C_Spell
    local parts = {}
    local ok, info = pcall(S.GetSpellCooldown, id)
    if not ok then
        parts[1] = "cooldown table: error"
    elseif issecret(info) then
        parts[1] = "cooldown table: secret"
    elseif info == nil then
        parts[1] = "cooldown table: nil"
    else
        parts[1] = "isActive=" .. Show(info.isActive) .. " isOnGCD=" .. Show(info.isOnGCD)
            .. " start=" .. Show(info.startTime) .. " duration=" .. Show(info.duration)
            .. " modRate=" .. Show(info.modRate)       -- (T-480)
    end
    local okd, dur = pcall(S.GetSpellCooldownDuration, id, true)
    if not okd then
        parts[2] = "dur obj: error"
    elseif issecret(dur) then
        parts[2] = "dur obj: secret"
    elseif dur == nil then
        parts[2] = "dur obj: nil"
    else
        parts[2] = "IsZero=" .. Probe1(dur.IsZero, dur) .. " HasSecretValues=" .. Probe1(dur.HasSecretValues, dur)
            .. " Remaining=" .. Probe1(dur.GetRemainingDuration, dur)
        -- (T-480) does the game's duration object carry the rate, and which way does BaseTime go? Out of combat only.
        if not InCombatLockdown() then
            local M = Enum and Enum.DurationTimeModifier
            parts[2] = parts[2] .. " objRate=" .. Probe1(dur.GetModRate, dur)
            if M then
                parts[2] = parts[2] .. " realLeft=" .. Probe1(dur.GetRemainingDuration, dur, M.RealTime)
                    .. " baseLeft=" .. Probe1(dur.GetRemainingDuration, dur, M.BaseTime)
            end
        end
    end
    local okc, ch = pcall(S.GetSpellCharges, id)
    local cs
    if not okc then cs = "error"
    elseif issecret(ch) then cs = "secret"
    elseif ch == nil then cs = "nil"
    else cs = "table" end
    local name = bar.cfg and (bar.cfg.name or bar.cfg.label) or nil
    local label = (type(name) == "string" and name or "?") .. " (" .. tostring(id) .. ")"
    return label .. " [" .. (InCombatLockdown() and "combat" or "no combat") .. "] "
        .. parts[1] .. " | " .. parts[2] .. " | charges=" .. cs
end

function C.DebugLines(print)
    local list, running = {}, 0
    for _, bar in ipairs(C.bars) do
        if bar.cfg and C.state[bar] == "cooldown" then
            running = running + 1
            if #list < 6 then list[#list + 1] = bar end
        end
    end
    if running == 0 then
        for _, bar in ipairs(C.bars) do
            if bar.cfg and #list < 6 then list[#list + 1] = bar end
        end
    end
    if #list == 0 then return end
    print("cooldown answers (T-447; run it in combat while a cooldown runs, during the GCD only, and right after it is ready; "
        .. "duration object = GetSpellCooldownDuration(id, true)): " .. (running > 0 and "running bars" or "no bar running, all bars"))
    for _, bar in ipairs(list) do
        local id = (bar.cdList and bar.cdList[1]) or C.SpellOf(bar.cfg)
        if type(id) == "number" then
            local ok, line = pcall(ProbeLine, bar, id)
            print(ok and line or ("spell " .. tostring(id) .. ": error"))
            -- (T-544) when the bar's object was last renewed and by which pass (our own GetTime / string), and how its
            -- text is drawn: compare "baseLeft" above with the action button; a feed older than ~2 s while the bar runs
            -- means the refeed is not reaching it
            local fa = bar.cdFeedAt
            print(("    last fresh object: %s by '%s'; text %s via %s, plain rate %s; refeed passes %d"):format(
                fa and ("%.1f s ago"):format(GetTime() - fa) or "never", tostring(bar.cdFeedWhy or "-"),
                tostring(bar.textMode or "-"), tostring(bar.textPath or "-"), tostring(bar.ratePlain or "-"),
                C.causes.refeed or 0))
            if not ok then NS.Error("cooldown answers debug", line) end
        end
    end
end
