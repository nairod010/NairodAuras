-- Kick: says a word (default "Kick") when your focus starts a cast or channel and your interrupt is ready (T-794).
-- Owner: Tracker (Features/). Load: core, after Features\Castbars.lua.
-- Must not: compare, use in arithmetic, join or index a secret value, call a protected function, write saved settings
-- directly (NS.Set only), speak text that is not our own plain string.
--
-- What the game lets an addon read (T-789 brief, Blizzard_APIDocumentationGenerated):
--   * UNIT_SPELLCAST_START / CHANNEL_START / EMPOWER_START for "focus" fire, but their payload (castGUID, spellID) is secret
--     (SecretWhenUnitSpellCastRestricted). UnitCastingInfo("focus") (8th return) / UnitChannelInfo (7th) notInterruptible is
--     secret ONLY while the unit's casting is restricted (C_Secrets.ShouldUnitSpellCastingBeSecret); otherwise it is plain.
--     (T-802) The decision is now "interruptible only, when readable": a plain false speaks, a plain true is silent
--     (skip "not interruptible"), a secret one (skip "interruptible hidden") follows NS.db.kick.whenHidden: nil / "quiet" =
--     silent, "speak" = speak as before. UNIT_SPELLCAST_INTERRUPTIBLE (plain payload) for the focus speaks once if the cast
--     turned interruptible and START stayed silent; at most one word per cast (castSpoken, reset by START).
--   * Your own interrupt is plain: C_Spell.GetSpellCooldown().isEnabled / isActive / isOnGCD are NeverSecret,
--     C_Spell.IsSpellUsable and IsSpellInRange have no secrecy flag. Anything that still comes back secret means: don't speak.
--   * C_VoiceChat.SpeakText has no restriction flag; voice, rate and volume are the game's text-to-speech settings
--     (the same reads Blizzard_ChatFrame/TextToSpeechFrame.lua makes).
-- Settings: NS.db.kick = { enabled, text, whenHidden } (whenHidden: nil = "quiet" | "speak", no default; profile; defaults added below at file load, merged by Core at ADDON_LOADED).
-- Command: /ncdm kick (state), /ncdm kick test (speak once). Hooks for the options part: NS.Kick.Interrupt(), NS.Kick.OnCast(fn).
local _, NS = ...

local K = {}
NS.Kick = K

local G = _G                                    -- game functions are read by name: a missing one is a skip, not an error
local issecret = issecretvalue or function() return false end

-- (T-794) Core merges NS.DEFAULTS into the saved profile in Prepare(), called from the ADDON_LOADED handler (Core.lua:1441),
-- after every file of the addon has loaded, so a default added here at file load is merged like the others. A new
-- sub-table needs no migration (DEFAULTS.version stays).
NS.DEFAULTS.kick = { enabled = true, text = "Kick" }

local DEFAULT_TEXT = "Kick"
local MIN_GAP = 0.5                             -- seconds between two words: a safety net (once per cast is the rule)

-- Interrupt spell IDs, in the order they are tried. Blizzard's own list (Blizzard_CooldownBroadcaster/TrackedCooldowns.lua
-- InterruptSpellsBySpec) holds every ID below except the pet versions 19647 and 89766 (the pet's own Spell Lock / Axe Toss).
-- The player's own spells come first; the warlock's demon spells last.
local INTERRUPTS = {
    { 1766, "Kick" },                       -- Rogue
    { 6552, "Pummel" },                     -- Warrior
    { 96231, "Rebuke" },                    -- Paladin (Protection, Retribution)
    { 47528, "Mind Freeze" },               -- Death Knight
    { 57994, "Wind Shear" },                -- Shaman
    { 2139, "Counterspell" },               -- Mage
    { 106839, "Skull Bash" },               -- Druid (Feral, Guardian)
    { 78675, "Solar Beam" },                -- Druid (Balance)
    { 147362, "Counter Shot" },             -- Hunter (Beast Mastery, Marksmanship)
    { 187707, "Muzzle" },                   -- Hunter (Survival)
    { 116705, "Spear Hand Strike" },        -- Monk (Brewmaster, Windwalker)
    { 183752, "Disrupt" },                  -- Demon Hunter
    { 351338, "Quell" },                    -- Evoker (Devastation, Augmentation)
    { 15487, "Silence" },                   -- Priest (Shadow)
    { 119910, "Spell Lock", pet = true },   -- Warlock (Command Demon version of the Felhunter's Spell Lock)
    { 132409, "Spell Lock", pet = true },   -- Warlock (Grimoire of Sacrifice)
    { 19647, "Spell Lock", pet = true },    -- Warlock pet's own Spell Lock
    { 119914, "Axe Toss", pet = true },     -- Warlock (Command Demon version of the Felguard's Axe Toss)
    { 89766, "Axe Toss", pet = true },      -- Warlock pet's own Axe Toss
}
K.INTERRUPTS = INTERRUPTS

K.interrupt = nil               -- { id, name, pet } of the interrupt in use, nil = none known (the feature is idle)
K.skips = {}                    -- reason -> times a cast did not speak (plain counters, shown by /ncdm kick)
K.spoken = 0

local function Skip(reason) K.skips[reason] = (K.skips[reason] or 0) + 1 end

local function DB() return NS.db and NS.db.kick end

----------------------------------------------------------------------------
-- Which interrupt the player has
----------------------------------------------------------------------------

local function Known(entry)
    local id = entry[1]
    local SB = G.C_SpellBook
    local ok, v
    if type(SB) == "table" and type(SB.IsSpellKnown) == "function" then
        ok, v = pcall(SB.IsSpellKnown, id)
        if ok and not issecret(v) and v == true then return true end
        if entry.pet then
            local bank = G.Enum and G.Enum.SpellBookSpellBank
            if bank and bank.Pet ~= nil then
                ok, v = pcall(SB.IsSpellKnown, id, bank.Pet)
                if ok and not issecret(v) and v == true then return true end
            end
        end
    end
    -- (IsPlayerSpell lives in the deprecated spell book addon now: not used) an override of a base spell, where the build has it
    if type(SB) == "table" and type(SB.IsSpellKnownOrOverridesKnown) == "function" then
        ok, v = pcall(SB.IsSpellKnownOrOverridesKnown, id)
        if ok and not issecret(v) and v == true then return true end
    end
    return false
end

local listeners = {}

function K.Pick()
    local found
    for _, e in ipairs(INTERRUPTS) do
        if Known(e) then found = e break end
    end
    local was = K.interrupt and K.interrupt.id
    K.interrupt = found and { id = found[1], name = found[2], pet = found.pet == true } or nil
    return (K.interrupt and K.interrupt.id) ~= was
end

-- the interrupt in use: id, name, pet (nil when the player has none)
function K.Interrupt()
    local i = K.interrupt
    if i then return i.id, i.name, i.pet end
    return nil
end

-- fn("start" | "stop", eventName) after a focus cast / channel / empower starts or ends. No payload: the cast's data is secret.
function K.OnCast(fn)
    if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

local function Signal(what, event)
    for i = 1, #listeners do
        local ok, err = pcall(listeners[i], what, event)
        if not ok then NS.Error("kick listener", err) end
    end
end

----------------------------------------------------------------------------
-- Is the interrupt ready, usable and in range? Plain answers only.
----------------------------------------------------------------------------

-- true / false, or nil with a reason when a value was not readable
local function ReadyState(id)
    local C = G.C_Spell
    if type(C) ~= "table" or type(C.GetSpellCooldown) ~= "function" or type(C.IsSpellUsable) ~= "function" then
        return nil, "no spell api"
    end
    local ok, cd = pcall(C.GetSpellCooldown, id)
    if not ok then NS.Miss("kick cooldown read") return nil, "cooldown error" end
    if issecret(cd) or type(cd) ~= "table" then return nil, "cooldown secret" end
    local en, act, gcd = cd.isEnabled, cd.isActive, cd.isOnGCD
    if issecret(en) or issecret(act) or issecret(gcd) then return nil, "cooldown secret" end
    if en ~= true then return false, "on hold" end
    if act == nil then return nil, "cooldown unreadable" end
    -- isOnGCD is Nilable and only reliable inside SPELL_UPDATE_COOLDOWN: active with it nil (the global cooldown of your own
    -- last cast, read outside that event) counts as "on cooldown": silent, the conservative side
    if act == true and gcd ~= true then return false, "on cooldown" end
    local ok2, usable = pcall(C.IsSpellUsable, id)
    if not ok2 then NS.Miss("kick usable read") return nil, "usable error" end
    if issecret(usable) then return nil, "usable secret" end
    if usable ~= true then return false, "not usable" end
    if type(C.IsSpellInRange) == "function" then
        local ok3, inRange = pcall(C.IsSpellInRange, id, "focus")
        if not ok3 then NS.Miss("kick range read") return nil, "range error" end
        if issecret(inRange) then return nil, "range secret" end
        if inRange == false then return false, "out of range" end      -- nil = unknown: allowed
    end
    return true
end

----------------------------------------------------------------------------
-- Speech
----------------------------------------------------------------------------

-- The word to say: the setting if it is a short plain string, else the default.
local function Word()
    local db = DB()
    local t = db and db.text
    if type(t) == "string" and not issecret(t) and t:match("%S") then return t:sub(1, 60) end
    return DEFAULT_TEXT
end

-- The player's game text-to-speech voice, rate and volume (what TextToSpeechFrame.lua reads). nil, why when none.
local function Voice()
    local VC, TS = G.C_VoiceChat, G.C_TTSSettings
    if type(VC) ~= "table" or type(VC.SpeakText) ~= "function" or type(VC.GetTtsVoices) ~= "function" then
        return nil, "no speech api"
    end
    local okV, voices = pcall(VC.GetTtsVoices)
    if not okV or type(voices) ~= "table" or issecret(voices) then return nil, "no voices" end
    local want
    if type(TS) == "table" and type(TS.GetVoiceOptionID) == "function" and G.Enum and G.Enum.TtsVoiceType then
        local ok, id = pcall(TS.GetVoiceOptionID, G.Enum.TtsVoiceType.Standard)
        if ok and not issecret(id) and type(id) == "number" then want = id end
    end
    local voiceID
    for _, v in ipairs(voices) do
        if type(v) == "table" and v.voiceID ~= nil then
            if voiceID == nil then voiceID = v.voiceID end          -- Blizzard's fallback: the first voice
            if want ~= nil and v.voiceID == want then voiceID = v.voiceID break end
        end
    end
    if type(voiceID) ~= "number" then return nil, "no voice" end
    local rate, volume = 0, 100
    if type(TS) == "table" then
        if type(TS.GetSpeechRate) == "function" then
            local ok, r = pcall(TS.GetSpeechRate)
            if ok and not issecret(r) and type(r) == "number" then rate = r end
        end
        if type(TS.GetSpeechVolume) == "function" then
            local ok, v = pcall(TS.GetSpeechVolume)
            if ok and not issecret(v) and type(v) == "number" then volume = v end
        end
    end
    return voiceID, rate, volume
end

-- Says `text` (our own plain string). true when the game took it.
function K.Speak(text)
    local voiceID, rate, volume = Voice()
    if not voiceID then
        Skip("no voice")
        return false, rate
    end
    local ok, err = pcall(G.C_VoiceChat.SpeakText, voiceID, text, rate, volume, false)
    if not ok then
        NS.Error("kick speak", err)
        return false, "error"
    end
    K.spoken = K.spoken + 1
    return true
end

----------------------------------------------------------------------------
-- The focus casts
----------------------------------------------------------------------------

local active = false        -- a focus cast has started and no stop was seen (only for the "stop" signal, see Handle)
local lastGUID              -- the last plain castGUID seen (when the game gives one)
local lastAt = -10          -- GetTime of the last word

local START_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_EMPOWER_START" }
local STOP_EVENTS = { "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_EMPOWER_STOP",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED" }
local isStart, isStop = {}, {}
for _, e in ipairs(START_EVENTS) do isStart[e] = true end
for _, e in ipairs(STOP_EVENTS) do isStop[e] = true end

local castSpoken = false   -- a word was said for the current cast (reset by every START)

-- ok, notInterruptible of the focus cast: UnitCastingInfo (8th return) for a cast, UnitChannelInfo (7th) for a channel / empower.
-- The value may be nil, a plain boolean or SECRET: the caller tests issecret first.
local function ReadNotInterruptible(event)
    local fn = G[event == "UNIT_SPELLCAST_START" and "UnitCastingInfo" or "UnitChannelInfo"]
    if type(fn) ~= "function" then return false end
    local idx = event == "UNIT_SPELLCAST_START" and 8 or 7
    local ok, v = pcall(function() return (select(idx, fn("focus"))) end)
    return ok, v
end

local function Handle(event, guid)
    -- once per cast: the same plain castGUID twice, or a start while the last cast has not ended
    if not issecret(guid) and type(guid) == "string" then
        if guid == lastGUID then return end
        lastGUID = guid
    end
    -- (the START event fires once per cast; `active` only feeds the stop signal and never blocks a word: a cast whose STOP
    -- never arrives, for example a focus that left the client's view, must not silence the next one)
    active = true
    castSpoken = false
    Signal("start", event)
    K.Say(event)
end

-- The word for the current focus cast, at most once per cast (castSpoken is reset by every START). event = the START event,
-- or "UNIT_SPELLCAST_INTERRUPTIBLE" for a cast that turned interruptible: that event is plain and says so by itself.
function K.Say(event)
    if castSpoken then return end
    local db = DB()
    if not (db and db.enabled == true) then return end
    local i = K.interrupt
    if not i then Skip("no interrupt") return end
    local okE, exists = pcall(G.UnitExists, "focus")
    if not okE then Skip("focus error") return end
    if issecret(exists) then Skip("focus secret") return end
    if exists ~= true then return end
    local okA, attack = pcall(G.UnitCanAttack, "player", "focus")
    if not okA then Skip("focus error") return end
    if issecret(attack) then Skip("focus secret") return end
    if attack ~= true then Skip("focus friendly") return end
    -- interruptible only, when readable: the secret answer is told apart BEFORE anything else is done with it
    if event ~= "UNIT_SPELLCAST_INTERRUPTIBLE" then
        local okN, ni = ReadNotInterruptible(event)
        if not okN then Skip("no cast info") return end
        if issecret(ni) then
            Skip("interruptible hidden")
            if db.whenHidden ~= "speak" then return end
        elseif ni == true then
            Skip("not interruptible")
            return
        elseif ni ~= false then
            Skip("no cast info")
            return
        end
    end
    local ready, why = ReadyState(i.id)
    if ready == nil then Skip(why or "unreadable") return end
    if ready == false then Skip(why or "not ready") return end
    local now = G.GetTime()
    if now - lastAt < MIN_GAP then Skip("throttled") return end
    if K.Speak(Word()) then
        lastAt = now
        castSpoken = true
    end
end

local function OnEvent(_, event, _, guid)
    if isStart[event] then
        local ok, err = pcall(Handle, event, guid)
        if not ok then NS.Error("kick cast", err) end
    elseif event == "UNIT_SPELLCAST_INTERRUPTIBLE" then
        if active then
            local ok, err = pcall(K.Say, event)
            if not ok then NS.Error("kick cast", err) end
        end
    elseif isStop[event] then
        active = false
        Signal("stop", event)
    elseif event == "PLAYER_FOCUS_CHANGED" then
        if active then
            active = false
            Signal("stop", event)
        end
        lastGUID = nil
    else
        -- SPELLS_CHANGED, PLAYER_SPECIALIZATION_CHANGED, PLAYER_TALENT_UPDATE, UNIT_PET, PLAYER_ENTERING_WORLD
        K.Pick()
    end
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", OnEvent)
for _, e in ipairs(START_EVENTS) do pcall(f.RegisterUnitEvent, f, e, "focus") end    -- an event the game lacks is skipped
for _, e in ipairs(STOP_EVENTS) do pcall(f.RegisterUnitEvent, f, e, "focus") end
pcall(f.RegisterUnitEvent, f, "UNIT_PET", "player")
pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_INTERRUPTIBLE", "focus")    -- plain payload (unitTarget): a cast turned interruptible
for _, e in ipairs({ "PLAYER_FOCUS_CHANGED", "SPELLS_CHANGED", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_TALENT_UPDATE",
    "PLAYER_ENTERING_WORLD" }) do
    pcall(f.RegisterEvent, f, e)
end

----------------------------------------------------------------------------
-- /ncdm kick, /ncdm kick test
----------------------------------------------------------------------------

function K.Command(arg)
    if arg == "test" then
        local ok, why = K.Speak(Word())
        NS.Print(ok and ("spoke \"" .. Word() .. "\".") or ("could not speak: " .. tostring(why or "see /ncdm debug")))
        return
    end
    local db = DB()
    local i = K.interrupt
    NS.Print("kick voice: " .. ((db and db.enabled) and "on" or "off") .. ", word \"" .. Word() .. "\", interrupt: " ..
        (i and (i.name .. " " .. i.id .. (i.pet and " (pet)" or "")) or "none known (idle)") .. ", spoken " .. K.spoken)
    local parts = {}
    for reason, n in pairs(K.skips) do parts[#parts + 1] = reason .. " " .. n end
    table.sort(parts)
    local hidden = "unknown"
    local CS = G.C_Secrets
    if type(CS) == "table" and type(CS.ShouldUnitSpellCastingBeSecret) == "function" then
        local okH, h = pcall(CS.ShouldUnitSpellCastingBeSecret, "focus")
        if okH and not issecret(h) and type(h) == "boolean" then hidden = h and "yes" or "no" end
    end
    NS.Print("kick: focus casting hidden now: " .. hidden .. ", when hidden: " ..
        ((db and db.whenHidden == "speak") and "speak" or "quiet"))
    NS.Print("kick skips: " .. (#parts > 0 and table.concat(parts, ", ") or "none"))
end

-- The slash handler lives in Core.lua (no room for a registration hook there): this file puts itself in front of it
-- for "kick" and passes everything else on unchanged.
local prev = SlashCmdList.NAIRODCDM
if type(prev) == "function" then
    rawset(SlashCmdList, "NAIRODCDM", function(msg)
        local m = (msg or ""):lower():match("^%s*(.-)%s*$")
        if m == "kick" then
            K.Command()
        elseif m == "kick test" then
            K.Command("test")
        else
            prev(msg)
        end
    end)
end
