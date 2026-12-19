-- Secrets probe: /ncdm probe secrets (T-793)
-- Owner: Tracker (Debug/). Load: part Diag, after Debug\Report.lua.
-- Must not: change any state (read only), compare, index, join or print a secret value, load in combat (the part is
-- loaded out of combat by NS.EnsureDiag; once loaded the command also runs in combat).
-- Prints one line per value the game may hide from addons: the focus's cast, the player's interrupt (cooldown,
-- usable, range), the enemy nameplates (combat state) and the Demonology Doom auras on them. A value is shown as
-- "plain <value>" only when issecretvalue says it is NOT secret; otherwise the word SECRET (never the value).
-- Every read is in a pcall; a failure goes to NS.Error and prints "error <msg>". No protected call, no write.
local _, NS = ...

local issecret = issecretvalue or function() return false end

local P = NS.ProbeTool
if type(P) ~= "table" then return end           -- Probe.lua did not load: nothing to add to

local G = _G                                    -- game functions are looked up by name: a missing one prints "missing"

local function Out(line) print("  " .. line) end

-- one value as a word: SECRET, nil, or plain <value> (only literal text and plain values ever reach the output)
local function Fmt(v)
    if issecret(v) then return "SECRET" end
    if v == nil then return "nil" end
    local t = type(v)
    if t == "number" or t == "string" or t == "boolean" then return "plain " .. tostring(v) end
    return "plain " .. t                        -- a table / duration object: its type only
end

-- true when the value is plain (not secret)
local function Plain(v) return not issecret(v) end

-- (count of returns, the returns as a table): select("#") is exact even when a return is nil
local function Pack(...) return select("#", ...), { ... } end

local function Fn(name)
    local f = G[name]
    return type(f) == "function" and f or nil
end

-- calls f(...) and prints "label: name1=<..> name2=<..>"; the returns are named by `names`. Returns ok, then the
-- results as a table (only for plain-ness checks by the caller: nothing here is printed unchecked)
local function Show(label, names, f, ...)
    if not f then Out(label .. ": missing (this API does not exist here)") return false end
    local r = { pcall(f, ...) }
    if not r[1] then
        NS.Error("probe secrets: " .. label, r[2])
        Out(label .. ": error " .. (Plain(r[2]) and tostring(r[2]) or "SECRET"))
        return false
    end
    local parts, any = {}, false
    for i, name in ipairs(names) do
        local v = r[i + 1]
        if issecret(v) or v ~= nil then any = true end
        parts[#parts + 1] = name .. "=" .. Fmt(v)
    end
    Out(label .. ": " .. (any and table.concat(parts, "  ") or "nil (nothing returned)"))
    return true, r
end

-- the fields of a plain table, one value each
local function ShowFields(label, t, fields)
    if issecret(t) then Out(label .. ": table is SECRET") return end
    if t == nil then Out(label .. ": nil") return end
    if type(t) ~= "table" then Out(label .. ": " .. Fmt(t)) return end
    local parts = {}
    for _, key in ipairs(fields) do
        local ok, v = pcall(function() return t[key] end)
        if ok then
            parts[#parts + 1] = key .. "=" .. Fmt(v)
        else
            NS.Error("probe secrets: " .. label, v)
            parts[#parts + 1] = key .. "=error"
        end
    end
    Out(label .. ": " .. table.concat(parts, "  "))
end

----------------------------------------------------------------------------
-- A) the focus
----------------------------------------------------------------------------

local CAST_NAMES = { "name", "text", "texture", "startTime", "endTime", "isTradeSkill", "castID", "notInterruptible", "spellID" }
-- (UnitChannelInfo has no castID: its 7th return is notInterruptible)
local CHANNEL_NAMES = { "name", "text", "texture", "startTime", "endTime", "isTradeSkill", "notInterruptible", "spellID",
    "isEmpowered", "numEmpowerStages" }

local function Focus()
    print("A) focus")
    local exists = Fn("UnitExists")
    local okE, has = pcall(exists or function() return false end, "focus")
    if not okE or issecret(has) or not has then
        Out("no focus set (set one, ideally a casting enemy)")
        return
    end
    Show("UnitCanAttack(player,focus)", { "result" }, Fn("UnitCanAttack"), "player", "focus")
    Show("UnitAffectingCombat(focus)", { "result" }, Fn("UnitAffectingCombat"), "focus")
    Show("UnitCastingInfo(focus)", CAST_NAMES, Fn("UnitCastingInfo"), "focus")
    Show("UnitChannelInfo(focus)", CHANNEL_NAMES, Fn("UnitChannelInfo"), "focus")
    local dur = Fn("UnitCastingDuration")
    if dur then
        Show("UnitCastingDuration(focus)", { "durationObject" }, dur, "focus")
    else
        Out("UnitCastingDuration(focus): missing")
    end
end

----------------------------------------------------------------------------
-- B) the player's interrupt
----------------------------------------------------------------------------

-- spell id, name (Blizzard_CooldownBroadcaster/TrackedCooldowns.lua InterruptSpellsBySpec lists all but 19647 and 89766,
-- the pet versions of Spell Lock / Axe Toss)
local INTERRUPTS = {
    { 1766, "Kick" }, { 6552, "Pummel" }, { 96231, "Rebuke" }, { 47528, "Mind Freeze" }, { 57994, "Wind Shear" },
    { 2139, "Counterspell" }, { 106839, "Skull Bash" }, { 78675, "Solar Beam" }, { 147362, "Counter Shot" },
    { 187707, "Muzzle" }, { 116705, "Spear Hand Strike" }, { 183752, "Disrupt" }, { 351338, "Quell" },
    { 15487, "Silence" }, { 19647, "Spell Lock (pet)" }, { 119910, "Spell Lock (Command Demon)" },
    { 132409, "Spell Lock (Grimoire of Sacrifice)" }, { 89766, "Axe Toss (pet)" }, { 119914, "Axe Toss (Command Demon)" },
    { 386071, "Disrupting Shout" },
}

-- which known-spell APIs say yes for this id: "IsSpellKnown(bank)" etc.; also which APIs exist at all
local function KnownBy(id)
    local by = {}
    local SB = G.C_SpellBook
    local bank = G.Enum and G.Enum.SpellBookSpellBank
    if type(SB) == "table" and type(SB.IsSpellKnown) == "function" then
        local ok, v = pcall(SB.IsSpellKnown, id)
        if ok and Plain(v) and v == true then by[#by + 1] = "C_SpellBook.IsSpellKnown" end
        if bank and bank.Pet ~= nil then
            local ok2, v2 = pcall(SB.IsSpellKnown, id, bank.Pet)
            if ok2 and Plain(v2) and v2 == true then by[#by + 1] = "C_SpellBook.IsSpellKnown(pet)" end
        end
    end
    if type(SB) == "table" and type(SB.IsSpellKnownOrOverridesKnown) == "function" then
        local ok, v = pcall(SB.IsSpellKnownOrOverridesKnown, id)
        if ok and Plain(v) and v == true then by[#by + 1] = "C_SpellBook.IsSpellKnownOrOverridesKnown" end
    end
    local ips = Fn("IsPlayerSpell")
    if ips then
        local ok, v = pcall(ips, id)
        if ok and Plain(v) and v == true then by[#by + 1] = "IsPlayerSpell" end
    end
    return by
end

local function ApiList()
    local SB = G.C_SpellBook
    local list = {
        "C_SpellBook.IsSpellKnown=" .. ((type(SB) == "table" and type(SB.IsSpellKnown) == "function") and "yes" or "missing"),
        "C_SpellBook.IsSpellKnownOrOverridesKnown=" .. ((type(SB) == "table" and type(SB.IsSpellKnownOrOverridesKnown) == "function") and "yes" or "missing"),
        "IsPlayerSpell=" .. (Fn("IsPlayerSpell") and "yes" or "missing"),
    }
    return table.concat(list, "  ")
end

local function Interrupt()
    print("B) interrupt")
    Out("known-spell APIs: " .. ApiList())
    local okF, hasFocus = pcall(Fn("UnitExists") or function() return false end, "focus")
    local focusOk = okF and Plain(hasFocus) and hasFocus == true
    local C = G.C_Spell
    local found = 0
    for _, e in ipairs(INTERRUPTS) do
        local id, name = e[1], e[2]
        local by = KnownBy(id)
        if #by > 0 then
            found = found + 1
            Out(name .. " " .. id .. ": known by " .. table.concat(by, ", "))
            if type(C) == "table" then
                local ok, cd = pcall(C.GetSpellCooldown, id)
                if not ok then
                    NS.Error("probe secrets: GetSpellCooldown", cd)
                    Out("  GetSpellCooldown: error " .. (Plain(cd) and tostring(cd) or "SECRET"))
                else
                    ShowFields("  GetSpellCooldown", cd, { "isEnabled", "isActive", "isOnGCD", "startTime", "duration" })
                end
                Show("  IsSpellUsable", { "isUsable", "insufficientPower" }, C.IsSpellUsable, id)
                if focusOk then
                    Show("  IsSpellInRange(focus)", { "inRange" }, C.IsSpellInRange, id, "focus")
                else
                    Out("  IsSpellInRange(focus): skipped (no focus)")
                end
            else
                Out("  C_Spell missing")
            end
            local CS = G.C_Secrets
            if type(CS) == "table" and type(CS.ShouldSpellCooldownBeSecret) == "function" then
                Show("  ShouldSpellCooldownBeSecret", { "result" }, CS.ShouldSpellCooldownBeSecret, id)
            else
                Out("  ShouldSpellCooldownBeSecret: missing")
            end
        end
    end
    if found == 0 then Out("none of the listed interrupts is known (this spec may have no interrupt)") end
end

----------------------------------------------------------------------------
-- C) nameplates
----------------------------------------------------------------------------

local function Plates()
    print("C) nameplates")
    local units = {}
    local exists = Fn("UnitExists")
    for i = 1, 40 do
        local u = "nameplate" .. i
        local ok, has = pcall(exists or function() return false end, u)
        if ok and Plain(has) and has == true then units[#units + 1] = u end
    end
    local NP = G.C_NamePlate
    if type(NP) == "table" and type(NP.GetNamePlates) == "function" then
        local ok, list = pcall(NP.GetNamePlates)
        if ok and type(list) == "table" and Plain(list) then
            Out("C_NamePlate.GetNamePlates: " .. #list .. " plate(s); nameplate1..40 that exist: " .. #units)
        else
            if not ok then NS.Error("probe secrets: GetNamePlates", list) end
            Out("C_NamePlate.GetNamePlates: " .. (ok and "no plain table" or "error") .. "; nameplate1..40 that exist: " .. #units)
        end
    else
        Out("C_NamePlate.GetNamePlates: missing; nameplate1..40 that exist: " .. #units)
    end
    local allPlain, inCombat, enemies = true, 0, 0
    for i, u in ipairs(units) do
        local reads = {
            { "UnitCanAttack(player," .. u .. ")", Fn("UnitCanAttack"), "player", u },
            { "UnitAffectingCombat(" .. u .. ")", Fn("UnitAffectingCombat"), u },
            { "UnitIsEnemy(player," .. u .. ")", Fn("UnitIsEnemy"), "player", u },
        }
        local vals = {}
        for k, r in ipairs(reads) do
            local ok, v = pcall(r[2] or function() return nil end, r[3], r[4])
            if not ok then
                NS.Error("probe secrets: " .. r[1], v)
                allPlain = false
                vals[k] = nil
                if i <= 3 then Out(r[1] .. ": error " .. (Plain(v) and tostring(v) or "SECRET")) end
            else
                if not Plain(v) or v == nil then allPlain = false end
                vals[k] = Plain(v) and v or nil
                if i <= 3 then Out(r[1] .. ": " .. Fmt(v)) end
            end
        end
        if vals[3] == true then enemies = enemies + 1 end
        if vals[2] == true and vals[1] == true then inCombat = inCombat + 1 end
    end
    if #units == 0 then
        Out("no enemy plates shown (target dummies or mobs nearby, enemy nameplates on)")
    elseif allPlain then
        Out("a plain count of enemies in combat can be formed: yes (" .. inCombat .. " attackable in combat of " ..
            #units .. " plate(s), " .. enemies .. " enemy)")
    else
        Out("a plain count of enemies in combat can be formed: NO (at least one read was SECRET, nil or an error)")
    end
    return units
end

----------------------------------------------------------------------------
-- D) Doom (Demonology)
----------------------------------------------------------------------------

-- candidates for Doom's spell / debuff id: 603 is the Wowhead spell page (Live, PTR 12.1.7, 12.2.0: Shadow, 20 s,
-- curse, the cast and the debuff share it); 460551 was suggested by the lead and is only checked by name
-- (T-801) the list of the catalog (NS.DEBUFF_COUNT, Sources\Catalog.lua) when it is there, else these two
local DOOM_IDS = { 603, 460551 }
do
    local e = NS.DEBUFF_COUNT and NS.DEBUFF_COUNT[266]
    if type(e) == "table" and type(e.spellIDs) == "table" and #e.spellIDs > 0 then DOOM_IDS = e.spellIDs end
end

local function IsDemonology()
    local gs, gi = Fn("GetSpecialization"), Fn("GetSpecializationInfo")
    if not (gs and gi) then return false end
    local ok, idx = pcall(gs)
    if not ok or not Plain(idx) or type(idx) ~= "number" then return false end
    local ok2, specID = pcall(gi, idx)
    return ok2 and Plain(specID) and specID == 266
end

local function Doom(units)
    print("D) Doom")
    if not IsDemonology() then Out("not Demonology") return end
    local C, CS = G.C_Spell, G.C_Secrets
    local names = {}
    for _, id in ipairs(DOOM_IDS) do
        if type(C) == "table" and type(C.GetSpellInfo) == "function" then
            local ok, info = pcall(C.GetSpellInfo, id)
            if not ok then
                NS.Error("probe secrets: GetSpellInfo", info)
                Out("GetSpellInfo(" .. id .. "): error " .. (Plain(info) and tostring(info) or "SECRET"))
            elseif info == nil then
                Out("GetSpellInfo(" .. id .. "): nil (no such spell)")
            else
                ShowFields("GetSpellInfo(" .. id .. ")", info, { "name", "iconID" })
                local okN, n = pcall(function() return info.name end)
                if okN and Plain(n) and type(n) == "string" then names[id] = n end
            end
        end
        if type(CS) == "table" and type(CS.GetSpellAuraSecrecy) == "function" then
            Show("  GetSpellAuraSecrecy(" .. id .. ")", { "secrecy (0 never, 1 always, 2 contextual)" }, CS.GetSpellAuraSecrecy, id)
        end
        if type(CS) == "table" and type(CS.ShouldSpellAuraBeSecret) == "function" then
            Show("  ShouldSpellAuraBeSecret(" .. id .. ")", { "result" }, CS.ShouldSpellAuraBeSecret, id)
        end
        local by = KnownBy(id)
        Out("  known by: " .. (#by > 0 and table.concat(by, ", ") or "none"))
    end
    local AU = G.C_UnitAuras
    if type(AU) ~= "table" then Out("C_UnitAuras missing") return end
    local inCombat = false
    local icf = Fn("InCombatLockdown")
    if icf then
        local okC, vC = pcall(icf)
        inCombat = okC and Plain(vC) and vC == true
    end
    if #units == 0 then Out("no enemy plates to look at: stand near 2-3 enemies with Doom applied") return end
    for i = 1, math.min(3, #units) do
        local u = units[i]
        for _, id in ipairs(DOOM_IDS) do
            local label = "GetUnitAuraBySpellID(" .. u .. ", " .. id .. ")"
            if type(AU.GetUnitAuraBySpellID) ~= "function" then
                Out(label .. ": missing")
            else
                local ok, aura = pcall(AU.GetUnitAuraBySpellID, u, id)
                if not ok then
                    NS.Error("probe secrets: " .. label, aura)
                    Out(label .. ": error " .. (Plain(aura) and tostring(aura) or "SECRET"))
                elseif issecret(aura) then
                    Out(label .. ": SECRET")
                elseif aura == nil then
                    Out(label .. ": nil")
                elseif type(aura) == "table" then
                    ShowFields(label .. " -> table", aura, { "spellId", "name", "applications", "expirationTime", "duration",
                        "sourceUnit", "isFromPlayerOrPlayerPet" })
                else
                    Out(label .. ": " .. Fmt(aura))
                end
            end
        end
        if inCombat then
            -- (T-801) the game refuses enemy aura reads in combat and prints "Lua Taint" for each: not even tried
            Out("aura slots: skipped in combat (the game blocks reading enemy auras then)")
        elseif type(AU.GetAuraSlots) == "function" then
            local label = "GetAuraSlots(" .. u .. ', "HARMFUL|PLAYER")'
            local n, r = Pack(pcall(AU.GetAuraSlots, u, "HARMFUL|PLAYER"))
            if not r[1] then
                NS.Error("probe secrets: " .. label, r[2])
                Out(label .. ": error " .. (Plain(r[2]) and tostring(r[2]) or "SECRET"))
            else
                -- r[2] = continuation token, then the slots: the count of returns is plain
                Out(label .. ": " .. (n - 1) .. " return(s); token=" .. Fmt(r[2]) .. "  first slot=" .. Fmt(r[3]))
            end
        else
            Out("C_UnitAuras.GetAuraSlots: missing")
        end
        -- the debuff's real id, only while the game lets us read the names (out of combat)
        if not inCombat and type(AU.GetAuraDataByIndex) == "function" and next(names) ~= nil then
            local seen = false
            for k = 1, 40 do
                local ok, aura = pcall(AU.GetAuraDataByIndex, u, k, "HARMFUL|PLAYER")
                if not ok or issecret(aura) or aura == nil or type(aura) ~= "table" then
                    if not ok then NS.Error("probe secrets: GetAuraDataByIndex", aura) end
                    if not ok or issecret(aura) then
                        Out("GetAuraDataByIndex(" .. u .. ", HARMFUL|PLAYER): " .. (not ok and "error" or "SECRET") .. " at index " .. k)
                    end
                    break
                end
                local okF, nm, sid = pcall(function() return aura.name, aura.spellId end)
                if okF and Plain(nm) and Plain(sid) and type(sid) == "number" then
                    for cid, dn in pairs(names) do
                        if nm == dn then
                            Out(u .. ": my aura named " .. dn .. " has spellId " .. sid .. " (candidate " .. cid .. ")")
                            seen = true
                        end
                    end
                end
            end
            if not seen then Out(u .. ": no readable aura of mine named like a candidate (none applied, or auras are SECRET)") end
        end
    end
end

----------------------------------------------------------------------------
-- E) header and entry point
----------------------------------------------------------------------------

local function Header()
    local combat = false
    local ic = Fn("InCombatLockdown")
    if ic then
        local ok, v = pcall(ic)
        combat = ok and Plain(v) and v == true
    end
    local version = "?"
    local AO = G.C_AddOns
    if type(AO) == "table" and type(AO.GetAddOnMetadata) == "function" then
        local ok, v = pcall(AO.GetAddOnMetadata, NS.ADDON or "NairodCDM", "Version")
        if ok and Plain(v) and type(v) == "string" then version = v end
    end
    local when = "?"
    local d = Fn("date")
    if d then
        local ok, v = pcall(d, "%H:%M:%S")
        if ok and Plain(v) and type(v) == "string" then when = v end
    end
    print(NS.TITLE .. ": probe secrets | " .. when .. " | in combat: " .. (combat and "yes" or "no") ..
        " | version " .. version)
    print("  Run once out of combat and once in combat (focus a casting enemy; for Doom, apply Doom to 2-3 enemies).")
end

function P.Secrets()
    Header()
    local steps = {
        { "focus", Focus }, { "interrupt", Interrupt },
    }
    for _, s in ipairs(steps) do
        local ok, err = pcall(s[2])
        if not ok then
            NS.Error("probe secrets: " .. s[1], err)
            Out(s[1] .. ": error " .. (Plain(err) and tostring(err) or "SECRET"))
        end
    end
    local units = {}
    local ok, res = pcall(Plates)
    if ok and type(res) == "table" then
        units = res
    else
        NS.Error("probe secrets: nameplates", res)
        Out("nameplates: error " .. (Plain(res) and tostring(res) or "SECRET"))
    end
    local okD, errD = pcall(Doom, units)
    if not okD then
        NS.Error("probe secrets: doom", errD)
        Out("doom: error " .. (Plain(errD) and tostring(errD) or "SECRET"))
    end
    print("  done.")
end

NS.ProbeSecrets = P.Secrets
