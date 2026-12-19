-- Kick: says a word (default "Kick") when your focus starts a cast or channel and your interrupt is ready (T-794).
-- Owner: Tracker (Features/). Load: core, after Features\Castbars.lua.
-- Must not: compare, use in arithmetic, join or index a secret value, call a protected function, write saved settings
-- directly (NS.Set only), speak text that is not our own plain string.
--
-- The unit (T-815): the FOCUS when it exists, else the TARGET when it exists and you can attack it, else none (curUnit, picked by
-- PickUnit on PLAYER_FOCUS_CHANGED / PLAYER_TARGET_CHANGED, plain UnitExists / UnitCanAttack reads). The cast events are
-- registered for the active unit ONLY and re-registered on every change (K.SetCastEvents; the unitTarget payload can be secret in
-- combat, so it is never used as a filter), so a focus that is also your target alerts once. A unit change mid-cast stops the speech
-- (C_VoiceChat.StopSpeakingText), resets the per-cast state and looks at the new unit.
-- What the game lets an addon read (T-789 brief, Blizzard_APIDocumentationGenerated):
--   * UNIT_SPELLCAST_START / CHANNEL_START / EMPOWER_START for "focus" fire, but their payload (castGUID, spellID) is secret
--     (SecretWhenUnitSpellCastRestricted). UnitCastingInfo("focus") (8th return) / UnitChannelInfo (7th) notInterruptible is
--     secret ONLY while the unit's casting is restricted (C_Secrets.ShouldUnitSpellCastingBeSecret); otherwise it is plain.
--     (T-802) A plain value decides: false alerts, true is silent (skip "not interruptible").
--     UNIT_SPELLCAST_INTERRUPTIBLE (plain payload) for the focus speaks once if the cast turned interruptible and START stayed
--     silent; at most one alert per cast (castSpoken, reset by START).
--     (T-810) In fact notInterruptible is ALWAYS secret for a unit that is not you or your pet (SecretPredicatesDocumentation.lua:
--     115-117). THE RULE (T-813): the VOICE goes through K.SpeakChain (EvaluateColorValueFromBoolean -> TruncateWhenZero ->
--     WrapString -> SpeakText, every step AllowedWhenTainted, the value never read in Lua; the doc lines are at K.SpeakChain), so
--     it speaks only for an interruptible cast. The SOUND cannot be gated that way (PlaySound / PlaySoundFile are
--     AllowedWhenUntainted only), so it plays on EVERY focus cast while the interrupt is ready, usable and in range. "both" does both.
--   * Your own interrupt is plain: C_Spell.GetSpellCooldown().isEnabled / isActive / isOnGCD are NeverSecret,
--     C_Spell.IsSpellUsable and IsSpellInRange have no secrecy flag. Anything that still comes back secret means: don't speak.
--   * C_VoiceChat.SpeakText has no restriction flag; voice, rate and volume are the game's text-to-speech settings
--     (the same reads Blizzard_ChatFrame/TextToSpeechFrame.lua makes).
-- Settings: NS.db.kick = { enabled, text, output, sound, channel, digitMode } (profile; defaults added below at file load, merged by
-- Core at ADDON_LOADED; the keys after text have no default and are written by the options only; an old whenHidden key in a
-- saved profile is not read any more):
--   output (T-808): nil / "voice" = the text-to-speech word, "sound" = the chosen sound, "both". A sound that cannot play falls
--     back to the voice once (skip "sound failed").
--   sound: { kind = "file" | "kit", value = path string or file ID (file) or sound kit ID (kit), name = label }; nil = K.DEFAULT_SOUND.
--   channel: nil = "Master", or "SFX" / "Dialog" / "Ambience" / "Music".
--   digitMode (T-810): nil = "silent" (the chain's digit wrapped in SAPI volume-0 markup) | "plain" (no markup).
-- Command: /ncdm kick (state), /ncdm kick test (alert once), /ncdm kick chaintest (the chain for the focus cast running now).
-- Hooks for the options part: NS.Kick.Interrupt(), NS.Kick.OnCast(fn), NS.Kick.Unit() ("focus" / "target" / nil),
-- NS.Kick.BlizzardTargetAlertOn() (true / false / nil), NS.Kick.PlaySound(spec, channel), NS.Kick.DEFAULT_SOUND.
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
local function ReadyState(id, unit)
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
        local ok3, inRange = pcall(C.IsSpellInRange, id, unit)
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

-- The sound choice (our own settings, never a game value). NS.db.kick.output: nil / "voice" | "sound" | "both".
local function Output()
    local db = DB()
    local o = db and db.output
    if o == "sound" or o == "both" then return o end
    return "voice"
end

local CHANNELS = { Master = true, SFX = true, Dialog = true, Ambience = true, Music = true }
local function Channel()
    local db = DB()
    local c = db and db.channel
    if type(c) == "string" and not issecret(c) and CHANNELS[c] then return c end
    return "Master"
end

-- The sound used when output is "sound" / "both" and none is saved (the options show the same one as chosen):
-- SOUNDKIT.RAID_WARNING, the first entry of the options' sound list.
K.DEFAULT_SOUND = { kind = "kit", value = 8959, name = "Raid warning" }

-- a usable sound spec: { kind = "file", value = path string or file ID } or { kind = "kit", value = sound kit ID }
local function SoundOK(spec)
    if type(spec) ~= "table" or issecret(spec) then return false end
    local v = spec.value
    if issecret(v) then return false end
    if spec.kind == "file" then
        return (type(v) == "string" and v:match("%S") ~= nil) or (type(v) == "number" and v > 0)
    elseif spec.kind == "kit" then
        return type(v) == "number" and v > 0
    end
    return false
end

-- Plays a sound spec on a channel: ok, why. For the alert and for the options' Preview button.
-- API (checked): PlaySoundFile(sound number|string, channel?) and PlaySound(soundKitID, channel?, forceNoDuplicates?,
-- runFinishCallback?) both return willPlay, soundHandle (Ketho annotations, warcraft.wiki.gg). Blizzard_APIDocumentationGenerated
-- (SoundDocumentation.lua) documents PlaySound(soundKitID, uiSoundSubType, ...) and no PlaySoundFile; neither has a
-- restriction flag (only SecretArguments = "AllowedWhenUntainted", and our arguments are plain numbers / strings), so both work
-- in combat. PlaySound's second argument (uiSoundSubType in the generated doc, EncounterEventsSharedDocumentation.lua:50) IS the
-- channel: Blizzard calls PlaySound(kit, "SFX") (Timer.lua:328). It is retried without the channel only when the first call
-- RAISED an error (never when it returned willPlay = false: a channel the player muted must stay silent, not move to Master).
function K.PlaySound(spec, channel)
    if not SoundOK(spec) then return false, "no sound set" end
    channel = CHANNELS[channel] and channel or "Master"
    local ok, played
    if spec.kind == "file" then
        if type(G.PlaySoundFile) ~= "function" then return false, "no PlaySoundFile" end
        ok, played = pcall(G.PlaySoundFile, spec.value, channel)
    else
        if type(G.PlaySound) ~= "function" then return false, "no PlaySound" end
        ok, played = pcall(G.PlaySound, spec.value, channel)
        if not ok then ok, played = pcall(G.PlaySound, spec.value) end
    end
    if not ok then return false, "error" end
    if issecret(played) or played ~= true then return false, "not played" end
    return true
end

-- The alert of one cast: the voice, the chosen sound or both, by NS.db.kick.output. A sound that cannot play (none set, the
-- call fails or returns false) is counted (skip "sound failed") and the voice speaks once in its place. ok, what played / why not.
function K.Alert()
    local out = Output()
    local what = {}
    if out == "sound" or out == "both" then
        local db = DB()
        local ok = K.PlaySound((db and db.sound) or K.DEFAULT_SOUND, Channel())
        if ok then
            what[#what + 1] = "sound"
        else
            Skip("sound failed")
            if out == "sound" then out = "voice" end        -- the fallback: the voice, once
        end
    end
    local why
    if out == "voice" or out == "both" then
        local ok, w = K.Speak(Word())
        if ok then what[#what + 1] = "voice \"" .. Word() .. "\"" else why = w end
    end
    if #what > 0 then return true, table.concat(what, " + ") end
    return false, why or "nothing played"
end

K.paths = { plain = 0, chain = 0, hiddenSound = 0 }     -- how often each path ran (shown by /ncdm kick)

-- The word, spoken only when the (secret) notInterruptible says "interruptible", without Lua ever reading it (T-810, Scout's
-- research T-807). Every step takes a secret argument (SecretArguments = AllowedWhenTainted, Blizzard_APIDocumentationGenerated):
--   v = C_CurveUtil.EvaluateColorValueFromBoolean(ni, 0, 1)        (CurveUtilDocumentation.lua:49) 0 = NOT interruptible, 1 = yes
--   s = C_StringUtil.TruncateWhenZero(v)                           (StringUtilDocumentation.lua:188) "" for 0, "1" for 1
--   t = C_StringUtil.WrapString(s, prefix, suffix)                 (StringUtilDocumentation.lua:204) "" when s is "", else prefix..s..suffix
--   C_VoiceChat.SpeakText(voiceID, t, rate, volume, false)         (VoiceChatDocumentation.lua:892-903) text is ConditionalSecret
-- so a cast that cannot be interrupted speaks "" (nothing). The "1" would be read out: prefix = word .. ' <volume level="0">' and
-- suffix = "</volume>" (SAPI XML TTS tags, "supported on Windows", same doc) make it silent. NS.db.kick.digitMode: nil = "silent"
-- (that markup) | "plain" (no markup, for a machine that reads the tags out loud). v, s, t are never tested, compared, joined or
-- indexed here: they go from call to call. ok = the calls ran (we cannot know whether the game spoke).
function K.SpeakChain(ni)
    local voiceID, rate, volume = Voice()
    if not voiceID then Skip("no voice") return false end
    local db = DB()
    local word = Word():gsub("[<>&\"]", "")         -- our own text, kept from breaking the markup
    if word == "" then word = DEFAULT_TEXT end
    local prefix, suffix = word .. " <volume level=\"0\">", "</volume>"
    if db and db.digitMode == "plain" then prefix, suffix = word .. " ", "" end
    local CU, SU, VC = G.C_CurveUtil, G.C_StringUtil, G.C_VoiceChat
    if not (type(CU) == "table" and type(CU.EvaluateColorValueFromBoolean) == "function"
        and type(SU) == "table" and type(SU.TruncateWhenZero) == "function" and type(SU.WrapString) == "function"
        and type(VC) == "table" and type(VC.SpeakText) == "function") then
        Skip("chain missing")
        return false
    end
    local ok, err = pcall(function()
        local v = CU.EvaluateColorValueFromBoolean(ni, 0, 1)
        local s = SU.TruncateWhenZero(v)
        local t = SU.WrapString(s, prefix, suffix)
        VC.SpeakText(voiceID, t, rate, volume, false)
    end)
    if not ok then
        Skip("chain error")
        if not issecret(err) then NS.Error("kick chain", err) end
        return false
    end
    K.paths.chain = K.paths.chain + 1
    K.spoken = K.spoken + 1
    return true
end

-- The alert for a cast whose notInterruptible is secret. The voice goes through the chain (it says nothing for an uninterruptible
-- cast). The SOUND cannot be gated: PlaySound / PlaySoundFile take no secret argument (AllowedWhenUntainted), so it plays for
-- every focus cast; K.Say has already checked that the interrupt is ready, usable and in range. Returns true when something
-- was tried.
function K.AlertHidden(ni)
    local out = Output()
    local db = DB()
    local tried, voice = false, out == "voice" or out == "both"
    if out == "sound" or out == "both" then
        if K.PlaySound((db and db.sound) or K.DEFAULT_SOUND, Channel()) then
            K.paths.hiddenSound = K.paths.hiddenSound + 1
            tried = true
        else
            Skip("sound failed")
            voice = true                                -- the fallback: the voice, once
        end
    end
    if voice and K.SpeakChain(ni) then tried = true end
    return tried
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

-- The active unit (T-815): "focus" when it exists, else "target" when it exists and you can attack it, else nil. Plain reads only
-- (UnitExists / UnitCanAttack on a unit token; a secret answer counts as "no"). Re-picked on PLAYER_FOCUS_CHANGED / TARGET_CHANGED.
local curUnit

-- the active unit for the options note: a plain "focus", "target" or nil (curUnit only ever holds one of those)
function K.Unit() return curUnit end

local function PlainTrue(ok, v) return ok and not issecret(v) and v == true end

local function PickUnit()
    if PlainTrue(pcall(G.UnitExists, "focus")) then return "focus" end
    if PlainTrue(pcall(G.UnitExists, "target")) and PlainTrue(pcall(G.UnitCanAttack, "player", "target")) then return "target" end
    return nil
end

-- ok, notInterruptible of the active unit's cast: UnitCastingInfo (8th return) for a cast, UnitChannelInfo (7th) for a channel /
-- empower. The value may be nil, a plain boolean or SECRET: the caller tests issecret first.
local function ReadNotInterruptible(event, unit)
    local fn = G[event == "UNIT_SPELLCAST_START" and "UnitCastingInfo" or "UnitChannelInfo"]
    if type(fn) ~= "function" then return false end
    local idx = event == "UNIT_SPELLCAST_START" and 8 or 7
    local ok, v = pcall(function() return (select(idx, fn(unit))) end)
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
    local unit = curUnit
    if not unit then return end
    local okE, exists = pcall(G.UnitExists, unit)
    if not okE then Skip("unit error") return end
    if issecret(exists) then Skip("unit secret") return end
    if exists ~= true then return end
    local okA, attack = pcall(G.UnitCanAttack, "player", unit)
    if not okA then Skip("unit error") return end
    if issecret(attack) then Skip("unit secret") return end
    if attack ~= true then Skip("unit friendly") return end
    -- interruptible only: a plain value decides here; a SECRET one (always, for a focus that is not you or your pet) goes on
    -- to K.AlertHidden, which hands it to the game's own secret-safe chain without reading it. issecret comes first.
    local hidden, ni = false, nil
    if event ~= "UNIT_SPELLCAST_INTERRUPTIBLE" then
        local okN
        okN, ni = ReadNotInterruptible(event, unit)
        if not okN then Skip("no cast info") return end
        if issecret(ni) then
            hidden = true
        elseif ni == true then
            Skip("not interruptible")
            return
        elseif ni ~= false then
            Skip("no cast info")
            return
        end
    end
    local ready, why = ReadyState(i.id, unit)
    if ready == nil then Skip(why or "unreadable") return end
    if ready == false then Skip(why or "not ready") return end
    local now = G.GetTime()
    if now - lastAt < MIN_GAP then Skip("throttled") return end
    local done
    if hidden then
        done = K.AlertHidden(ni)
    else
        done = K.Alert()
        if done then K.paths.plain = K.paths.plain + 1 end
    end
    if done then
        lastAt = now
        castSpoken = true       -- one attempt per cast (the chain cannot tell us whether it spoke)
    end
end

-- Reads the active unit's cast without touching notInterruptible: found (a cast or channel is running), the value (maybe
-- SECRET), the START event that matches (casting or channel).
local function ReadUnitCast(unit)
    for _, s in ipairs({ { "UnitCastingInfo", 8, "UNIT_SPELLCAST_START" }, { "UnitChannelInfo", 7, "UNIT_SPELLCAST_CHANNEL_START" } }) do
        local fn = G[s[1]]
        if type(fn) == "function" then
            local ok, name, ni = pcall(function()
                local r = { fn(unit) }
                return r[1], r[s[2]]
            end)
            if ok and (issecret(name) or name ~= nil) then return true, ni, s[3] end
        end
    end
    return false
end

-- Re-picks the active unit. On a change: stop the speech if a cast was active, reset the per-cast state, tell the listeners,
-- then look at the new unit (a cast already running on it alerts as a start would).
function K.Retarget(event)
    local new = PickUnit()
    -- the same token can stand for another mob (a new target while you had one, a new focus while you had one): the event
    -- that is about the active token counts as a change too; any other event with the same token changes nothing
    local same = new == curUnit
    local swapped = same and new ~= nil and ((event == "PLAYER_FOCUS_CHANGED" and new == "focus")
        or (event == "PLAYER_TARGET_CHANGED" and new == "target"))
    if same and not swapped then return end
    if active then
        pcall(function() G.C_VoiceChat.StopSpeakingText() end)
        active = false
        Signal("stop", "unit changed")
    end
    castSpoken, lastGUID = false, nil
    curUnit = new
    if not same then K.SetCastEvents(new) end       -- a unit registration follows the token to the new mob
    if not new then return end
    local found, _, startEvent = ReadUnitCast(new)
    if found then
        active = true
        Signal("start", startEvent)
        K.Say(startEvent)
    end
end

-- /ncdm kick chaintest: the chain once for the active unit's cast running now, ignoring the ready, range and throttle checks
function K.ChainTest()
    if not curUnit then NS.Print("kick chaintest: no focus or target") return end
    local found, ni = ReadUnitCast(curUnit)
    if not found then NS.Print("kick chaintest: " .. curUnit .. " is not casting") return end
    local secret = issecret(ni)
    local ok = K.SpeakChain(ni)
    NS.Print("kick chaintest: chain " .. (ok and "sent" or "NOT sent (see skips)") .. " (secret: " .. (secret and "yes" or "no") .. ")")
end

-- The cast events are registered for the ACTIVE unit only (K.SetCastEvents, re-done by K.Retarget): their unitTarget payload can
-- be SECRET in combat (SecretWhenUnitSpellCastRestricted), so it is never used to filter. With focus and target on the same
-- mob only the focus (the active unit) is registered, so it alerts once.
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
    elseif event == "PLAYER_FOCUS_CHANGED" or event == "PLAYER_TARGET_CHANGED" then
        local ok, err = pcall(K.Retarget, event)
        if not ok then NS.Error("kick unit", err) end
    else
        -- SPELLS_CHANGED, PLAYER_SPECIALIZATION_CHANGED, PLAYER_TALENT_UPDATE, UNIT_PET, PLAYER_ENTERING_WORLD
        K.Pick()
        if event == "PLAYER_ENTERING_WORLD" then
            local ok, err = pcall(K.Retarget)
            if not ok then NS.Error("kick unit", err) end
        end
    end
end

-- Blizzard's own target interrupt alert (Combat Audio Alerts, CVar CAAInterruptCast) may speak too: a plain read for the options'
-- hint. true / false, nil when unknown. The CVar is never written here.
function K.BlizzardTargetAlertOn()
    local ok, v = pcall(G.GetCVar, "CAAInterruptCast")
    if not ok or issecret(v) then return nil end
    if v == "1" then return true elseif v == "0" then return false end
    return nil
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", OnEvent)
-- the cast events follow the active unit: unregistered, then registered for it alone (own plain frame, not protected, fine in
-- combat); an event the game lacks is skipped. No unit = no cast events.
function K.SetCastEvents(unit)
    for _, list in ipairs({ START_EVENTS, STOP_EVENTS, { "UNIT_SPELLCAST_INTERRUPTIBLE" } }) do
        for _, e in ipairs(list) do
            pcall(f.UnregisterEvent, f, e)
            if unit then pcall(f.RegisterUnitEvent, f, e, unit) end
        end
    end
end
pcall(f.RegisterUnitEvent, f, "UNIT_PET", "player")
for _, e in ipairs({ "PLAYER_FOCUS_CHANGED", "PLAYER_TARGET_CHANGED", "SPELLS_CHANGED", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_TALENT_UPDATE",
    "PLAYER_ENTERING_WORLD" }) do
    pcall(f.RegisterEvent, f, e)
end

----------------------------------------------------------------------------
-- /ncdm kick, /ncdm kick test
----------------------------------------------------------------------------

function K.Command(arg)
    if arg == "test" then
        local ok, what = K.Alert()
        NS.Print(ok and ("played: " .. what .. ".") or ("could not play: " .. tostring(what or "see /ncdm debug")))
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
        local okH, h = pcall(CS.ShouldUnitSpellCastingBeSecret, curUnit or "focus")
        if okH and not issecret(h) and type(h) == "boolean" then hidden = h and "yes" or "no" end
    end
    NS.Print("kick unit: " .. (curUnit or "none") .. ", its casting hidden now: " .. hidden)
    local snd = (db and db.sound) or K.DEFAULT_SOUND
    NS.Print("kick output: " .. Output() .. ", sound: " .. ((type(snd) == "table" and type(snd.name) == "string" and
        not issecret(snd.name) and snd.name ~= "") and snd.name or (SoundOK(snd) and "unnamed" or "none")) ..
        ", channel: " .. Channel())
    NS.Print("kick paths: plain " .. K.paths.plain .. ", chain " .. K.paths.chain .. ", hidden sound " .. K.paths.hiddenSound ..
        ", digit: " .. ((db and db.digitMode == "plain") and "plain" or "silent"))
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
        elseif m == "kick chaintest" then
            K.ChainTest()
        else
            prev(msg)
        end
    end)
end
