-- What a spec can show as a resource: NS.Resources.Choices().
--
-- A list for the guide / window, worked out out of combat each time it is
-- asked for and never stored. Nothing here reads a value that can be secret:
-- everything comes from plain calls (the class and spec, the power types, the
-- Cooldown Manager's entries, a stack maximum) and a value that is not plain
-- leaves its entry out.
--
-- Where the entries come from
--   powers  : the spec's table (class, spec index) and UnitPowerType; a
--             druid's powers come from the spec, never from the form played now.
--   auras   : the Cooldown Manager's own lists of what the player really has
--             (NS.Catalog.AuraPool: Tracked Buffs and Tracked Bars, the ones
--             hidden by default too). Only the auras this file's table names
--             for the spec are listed, nothing else.
--
-- How a row of the table is matched to a Manager entry (no guessing, any language)
--   a. by spell ID: one of the row's IDs is one of the entry's spell IDs;
--   b. else by the game's OWN name of the row's ID: C_Spell.GetSpellName(rowID)
--      is compared with the name the game gives for each of the entry's spell
--      IDs. Both come from the game in the client's language, so this works in
--      every language.
--   A row is listed only when the Manager has such an entry, except a row marked
--   `always` (a buff the spec always has and the Manager has no entry for:
--   Ebon Might), which is built from the table's own ID.
--   The row's aura ID goes FIRST in the entry's spellIDs (NS.MaxStacks asks
--   only the first ID).
-- The IDs are from the game's own spell data of 12.2.0.71371 (Scout's table,
-- _scratch/T-111-resources.md, section 4b); Ebon Might's is also in Blizzard's
-- EvokerEbonMightBar.lua. Nothing in this table is a guess.
--
-- Left out on purpose: Soul Fragments of the Devourer (1225789 / 1227702) and
-- Arcane Salvo (1242974): they need one smooth stack bar, and segments stop at 20.
-- Maximum: only C_Spell.GetSpellMaxCumulativeAuraApplications (through
-- NS.MaxStacks), never GetSpellMaxApplications (it ignores talents).
local ADDON, NS = ...

local R = NS.Resources
local PT = Enum and Enum.PowerType or {}
local issecret = issecretvalue or function() return false end

-- Inflorescence of the Sunwell (Holy talent, +1 initial stack of Infusion of
-- Light): 392907, game data 12.2.0.71371 (not the hidden helper 398901, not the old 337777).

-- Powers of the spec: main = the main power (a druid's by spec), points = the
-- class resource drawn as segments (runes, combo points ...), core = what is
-- ticked by default. extraMana / stagger come from Resources.lua's rules.
-- keys are "CLASS:specIndex"
local CORE = {
    ["DEATHKNIGHT:1"] = "main points", ["DEATHKNIGHT:2"] = "main points", ["DEATHKNIGHT:3"] = "main points",
    ["DEMONHUNTER:1"] = "main", ["DEMONHUNTER:2"] = "main", ["DEMONHUNTER:3"] = "main",
    ["DRUID:1"] = "main", ["DRUID:2"] = "main points", ["DRUID:3"] = "main", ["DRUID:4"] = "main",
    ["EVOKER:1"] = "points", ["EVOKER:2"] = "main points", ["EVOKER:3"] = "points",
    ["HUNTER:1"] = "main", ["HUNTER:2"] = "main", ["HUNTER:3"] = "main",
    ["MAGE:1"] = "main points", ["MAGE:2"] = "", ["MAGE:3"] = "",
    ["MONK:1"] = "main stagger", ["MONK:2"] = "main", ["MONK:3"] = "main points",
    ["PALADIN:1"] = "main points", ["PALADIN:2"] = "points", ["PALADIN:3"] = "points",
    ["PRIEST:1"] = "main", ["PRIEST:2"] = "main", ["PRIEST:3"] = "main",
    ["ROGUE:1"] = "main points", ["ROGUE:2"] = "main points", ["ROGUE:3"] = "main points",
    ["SHAMAN:1"] = "main", ["SHAMAN:2"] = "", ["SHAMAN:3"] = "main",
    ["WARLOCK:1"] = "points", ["WARLOCK:2"] = "points", ["WARLOCK:3"] = "points",
    ["WARRIOR:1"] = "main", ["WARRIOR:2"] = "main", ["WARRIOR:3"] = "main",
}

-- the main power of a druid spec (the form played changes UnitPowerType)
local DRUID_MAIN = { PT.LunarPower, PT.Energy, PT.Rage, PT.Mana }

-- Aura rows by spec. A(key, { spell IDs, the aura's first }, kind, opts)
--   kind    "stacks" (a stacking buff: segments) or "time" (a duration bar); the
--           game only answers the maximum, so the table says which it is
--   opts    core: ticked by default; source: "target" for a debuff on the target;
--           hand: a maximum for the bar that the game does not give right (the
--           built bar gets it as its maxStacks); handIf: a spell ID that must be
--           known for `hand` to apply; always: the spec always has the buff
local function A(key, ids, kind, o)
    o = o or {}
    return { key = key, ids = ids, kind = kind, core = o.core == true, source = o.source, hand = o.hand,
        handIf = o.handIf, always = o.always == true }
end
local AURAS = {
    ["DEATHKNIGHT:1"] = { A("boneShield", { 195181 }, "stacks", { core = true }), A("bloodPlague", { 55078 }, "time", { source = "target" }) },
    ["DEATHKNIGHT:2"] = { A("killingMachine", { 51124 }, "stacks"), A("rime", { 59052 }, "time") },
    ["DEATHKNIGHT:3"] = { A("lesserGhoul", { 1254252 }, "stacks") },
    ["DEMONHUNTER:1"] = { A("initiative", { 391215 }, "time") },
    -- listed, not ticked until it has been seen working in game; the aura allows 20, a bar holds 6
    ["DEMONHUNTER:2"] = { A("soulFragments", { 203981 }, "stacks", { hand = 6 }) },
    ["DRUID:1"] = { A("solar", { 48517 }, "time"), A("lunar", { 48518 }, "time") },
    ["DRUID:2"] = { A("clearcasting", { 135700 }, "time") },
    ["DRUID:3"] = { A("ironfur", { 192081 }, "stacks", { core = true, hand = 8 }) },
    ["EVOKER:1"] = { A("essenceBurst", { 359618 }, "stacks", { core = true }), A("dragonrage", { 375087 }, "time") },
    ["EVOKER:2"] = { A("essenceBurst", { 369299 }, "stacks") },
    ["EVOKER:3"] = { A("ebonMight", { 395296 }, "time", { core = true, always = true }), A("essenceBurst", { 392268 }, "stacks") },
    ["HUNTER:2"] = { A("preciseShots", { 260242 }, "time"), A("trickShots", { 257622 }, "time") },
    ["HUNTER:3"] = { A("tipOfTheSpear", { 260286 }, "stacks", { core = true }) },
    ["MAGE:1"] = { A("clearcasting", { 263725 }, "stacks") },
    ["MAGE:2"] = { A("heatingUp", { 48107 }, "time"), A("hotStreak", { 48108 }, "time") },
    ["MAGE:3"] = { A("icicles", { 205473 }, "stacks", { core = true }), A("fingersOfFrost", { 44544 }, "stacks"), A("brainFreeze", { 190446 }, "time") },
    ["MONK:2"] = { A("teachings", { 202090 }, "stacks") },
    ["MONK:3"] = { A("teachings", { 202090 }, "stacks") },
    ["PALADIN:1"] = { A("infusionOfLight", { 54149 }, "stacks", { hand = 2, handIf = 392907 }) },
    ["PALADIN:2"] = { A("shiningLight", { 327510, 182104 }, "stacks"), A("sotr", { 132403 }, "time") },
    ["PALADIN:3"] = { A("empyreanPower", { 326733 }, "time"), A("artOfWar", { 406086 }, "time") },
    ["PRIEST:3"] = { A("voidform", { 194249 }, "time") },
    ["ROGUE:2"] = { A("rollTheBones", { 1214909 }, "time"), A("opportunity", { 195627 }, "stacks") },
    ["ROGUE:3"] = { A("shadowDance", { 185422 }, "time") },
    ["SHAMAN:2"] = { A("maelstromWeapon", { 344179 }, "stacks", { core = true }) },
    ["SHAMAN:3"] = { A("tidalWaves", { 53390 }, "stacks") },
    ["WARLOCK:2"] = { A("demonicCore", { 264173 }, "stacks") },
    ["WARLOCK:3"] = { A("backdraft", { 117828 }, "stacks") },
    -- Overpower's stacks are the buff Martial Prowess; Sweeping Strikes counts hits left
    ["WARRIOR:1"] = { A("martialProwess", { 316440 }, "stacks"), A("colossusSmash", { 208086 }, "time", { source = "target" }),
        A("sweepingStrikes", { 260708 }, "stacks") },
    ["WARRIOR:2"] = { A("enrage", { 184362 }, "time", { core = true }), A("whirlwind", { 85739 }, "stacks") },
    ["WARRIOR:3"] = {},
}

-- the game's own (localised) word for a power; the English one when it has none
local POWER_GLOBAL = {
    [PT.Mana or -1] = "MANA", [PT.Rage or -2] = "RAGE", [PT.Focus or -3] = "FOCUS", [PT.Energy or -4] = "ENERGY",
    [PT.ComboPoints or -5] = "COMBO_POINTS", [PT.Runes or -6] = "RUNES", [PT.RunicPower or -7] = "RUNIC_POWER",
    [PT.SoulShards or -8] = "SOUL_SHARDS", [PT.LunarPower or -9] = "LUNAR_POWER", [PT.HolyPower or -10] = "HOLY_POWER",
    [PT.Maelstrom or -11] = "MAELSTROM", [PT.Chi or -12] = "CHI", [PT.Insanity or -13] = "INSANITY",
    [PT.ArcaneCharges or -14] = "ARCANE_CHARGES", [PT.Fury or -15] = "FURY", [PT.Pain or -16] = "PAIN",
    [PT.Essence or -17] = "ESSENCE",
}
local POWER_ENGLISH = {
    MANA = "Mana", RAGE = "Rage", FOCUS = "Focus", ENERGY = "Energy", COMBO_POINTS = "Combo Points", RUNES = "Runes",
    RUNIC_POWER = "Runic Power", SOUL_SHARDS = "Soul Shards", LUNAR_POWER = "Astral Power", HOLY_POWER = "Holy Power",
    MAELSTROM = "Maelstrom", CHI = "Chi", INSANITY = "Insanity", ARCANE_CHARGES = "Arcane Charges", FURY = "Fury",
    PAIN = "Pain", ESSENCE = "Essence",
}

local function PowerName(pt)
    local token = POWER_GLOBAL[pt]
    if not token then return nil end
    local g = rawget(_G, token)
    if type(g) == "string" and g ~= "" then return g end
    return POWER_ENGLISH[token]
end

local function Plain(v) return v ~= nil and not issecret(v) end

local function SpecInfo()
    local _, class = UnitClass("player")
    local SI = C_SpecializationInfo
    local spec = SI and SI.GetSpecialization and SI.GetSpecialization()
    if spec == nil and GetSpecialization then spec = GetSpecialization() end
    if not (class and spec) then return nil end
    return class, spec, class .. ":" .. spec
end

-- Is this talent taken? Asks NS.Talents.Has (Sources/Talents.lua): it reads the
-- active loadout's tree (C_ClassTalents / C_Traits), which also answers for passive
-- talents flagged "not in spellbook" that C_SpellBook.IsSpellKnown can miss, and
-- falls back to the spellbook only for a spell outside the tree. Out of combat
-- only; an unreadable or failed answer is "not taken".
local function Known(id)
    if not (id and NS.Talents and NS.Talents.Has) or InCombatLockdown() then return false end
    local ok, k = pcall(NS.Talents.Has, id)
    return ok and Plain(k) and k == true
end

local function NameOf(id)
    local ok, n = pcall(C_Spell.GetSpellName, id)
    if ok and Plain(n) and type(n) == "string" and n ~= "" then return n end
    return nil
end

-- The Manager entry for a row: a. by ID, b. by the game's own name of the row's IDs.
local function Match(row, pool)
    for _, entry in ipairs(pool) do
        for _, have in ipairs(entry.spellIDs or {}) do
            for _, want in ipairs(row.ids) do
                if have == want then return entry end
            end
        end
    end
    local names = {}
    for _, want in ipairs(row.ids) do
        local n = NameOf(want)
        if n then names[n] = true end
    end
    if next(names) then
        for _, entry in ipairs(pool) do
            for _, have in ipairs(entry.spellIDs or {}) do
                local n = NameOf(have)
                if n and names[n] then return entry end
            end
        end
    end
    return nil
end

-- the aura rows of the spec as entries
local function AuraEntries(rows, out)
    local Cat = NS.Catalog
    local pool = Cat and Cat.AuraPool and Cat.AuraPool() or {}
    for _, row in ipairs(rows or {}) do
        local e = Match(row, pool)
        local ids, name, icon, harmful
        if e or row.always then
            -- the table's aura ID(s) first, then the entry's other IDs
            ids = {}
            local seen = {}
            for _, id in ipairs(row.ids) do ids[#ids + 1] = id seen[id] = true end
            if e then
                for _, id in ipairs(e.spellIDs or {}) do
                    if not seen[id] then ids[#ids + 1] = id seen[id] = true end
                end
            end
            name = (e and e.name) or NameOf(row.ids[1]) or row.key
            icon = (e and e.icon) or (Cat and Cat.SpellIcon and Cat.SpellIcon(row.ids[1]))
            harmful = e and e.harmful
        end
        if ids then
            local source = row.source or (harmful and "target" or "player")
            -- a maximum set by hand where the game answers wrong; only when its
            -- talent condition (if any) is met
            local hand = row.hand
            if hand and row.handIf and not Known(row.handIf) then hand = nil end
            local max
            if row.kind == "stacks" then
                -- the game gives the maximum; an answer it doesn't give (1) is a single segment
                max = NS.MaxStacks and NS.MaxStacks({ spellIDs = ids, maxStacks = hand }) or hand or 1
            end
            out[#out + 1] = {
                id = "aura:" .. row.key,
                kind = row.kind,
                name = name,
                icon = icon,
                color = nil,
                core = row.core,
                max = max,
                maxStacks = max,
                handMax = hand,
                on = false,
                source = source,
                unit = source == "target" and "target" or "player",
                spellIDs = ids,
            }
        end
    end
end

-- The list for the spec played now, in the order to show (every core entry,
-- then the rest), or nil + why when it can't be worked out (in combat, spec
-- unknown). Entry:
--   id       "power" | "class" | "mana" | "stagger" | "aura:<key>"
--   kind     "bar" (a power or Stagger) | "points" (a class resource in
--            segments) | "stacks" (a stacking aura: segments) | "time" (an aura: duration bar)
--   name, icon (nil for a power), color { r, g, b } (powers; nil for an aura)
--   core     ticked by default
--   max      segments of a points entry, the maximum of a power bar, the number of
--            segments of a stacks entry (1 = a single one), nil for a time bar or
--            when not plain / not known
--   on       the bar of a power entry is shown now (switched on, and on for
--            this spec); false for an aura
--   auras:   source "player" | "target", unit "player" | "target", spellIDs (the
--            aura's own ID first), maxStacks (= max), handMax (a number to give
--            the built bar as cfg.maxStacks, nil = let the game answer)
function R.Choices()
    if not NS.db or InCombatLockdown() then return nil, "in combat" end
    local class, spec, key = SpecInfo()
    if not key then return nil, "no spec" end
    local core = CORE[key] or ""
    local function IsCore(what) return core:find(what, 1, true) ~= nil end
    local s = NS.db.resources
    local list = {}

    local function Power(id, pt, c, mxFn)
        local ok, entry = pcall(function()
            local name = PowerName(pt)
            if not name then return nil end
            local r, g, b = R.PowerRGB(POWER_GLOBAL[pt], pt)
            local mx = mxFn and mxFn()
            return { id = id, kind = "bar", name = name, icon = nil, color = { r, g, b }, core = c,
                max = Plain(mx) and mx or nil, on = s[id] and s[id].enabled == true and R.SpecOn(id) }
        end)
        if ok and entry then list[#list + 1] = entry end
    end

    -- main power
    local main
    if class == "DRUID" then main = DRUID_MAIN[spec] else main = UnitPowerType("player") end
    if Plain(main) then
        Power("power", main, IsCore("main"), function() return UnitPowerMax("player", main) end)
    end
    -- the class resource in segments
    local pts
    if class == "DRUID" then pts = spec == 2 and PT.ComboPoints or nil else pts = R.ClassPower(spec) end
    if pts then
        local ok, entry = pcall(function()
            local r, g, b = R.ClassRGB(pts)
            local n = R.Segments(pts)
            return { id = "class", kind = "points", name = PowerName(pts), icon = nil, color = { r, g, b },
                core = IsCore("points"), max = n, on = s.class.enabled == true and R.SpecOn("class") }
        end)
        if ok and entry and entry.name then list[#list + 1] = entry end
    end
    -- extra mana: never next to a main power that is mana already
    if R.HasExtraMana(spec) and main ~= PT.Mana then
        Power("mana", PT.Mana, false, function() return UnitPowerMax("player", PT.Mana) end)
    end
    -- Stagger: a bar of its own (a value over the player's maximum health)
    if R.HasStagger(spec) then
        list[#list + 1] = { id = "stagger", kind = "bar", name = rawget(_G, "STAGGER") or "Stagger", icon = nil,
            color = { s.stagger.color[1], s.stagger.color[2], s.stagger.color[3] }, core = IsCore("stagger"),
            max = nil, on = s.stagger.enabled == true and R.SpecOn("stagger") }
    end
    -- auras: an error here costs the auras, not the powers, and shows in /mab debug
    local ok, err = pcall(AuraEntries, AURAS[key], list)
    if not ok and NS.Error then NS.Error("Resources.Choices", err) end

    -- every core entry first, the rest after, each group in the order found
    local ordered = {}
    for _, e in ipairs(list) do if e.core then ordered[#ordered + 1] = e end end
    for _, e in ipairs(list) do if not e.core then ordered[#ordered + 1] = e end end
    return ordered
end
