-- Options/GeneralPage: the General page and the Style designer page of the /ncdm window (and the "My style" section).
-- Owner: Stylist (UI). Load: part Options, after UI\Options\ProfilesPage.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 1). It reads the window as S.win (set in Build) and registers its two builders
-- in S.pageBuilders; BuildStyleSection has its own local S (NS.Styles), so it reaches the window as O.Shared.win.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI

local FORM_W = S.FORM_W
local Spec, Confirm, CtrlWheel, NewPage, FormIn = S.Spec, S.Confirm, S.CtrlWheel, S.NewPage, S.FormIn
local Toggle, Drop, Slider = S.Toggle, S.Drop, S.Slider

-- "My style" (T-270): the account's saved styles (UI/Styles.lua, NS.Styles). Which style new groups
-- start from, save this spec's setup as a style, and apply / undo / delete one. Out of combat only.
-- Nothing is saved here that Styles.lua doesn't already keep (no new saved keys).
local function BuildStyleSection(f)
    local S = NS.Styles
    if not S then return end
    O.styleMsg = ""
    local function Say(text, bad)
        O.styleMsg = bad and ("|cffff8080" .. text .. "|r") or ("|cff55ff55" .. text .. "|r")
    end
    local function Why(why)
        if why == "in combat" then return "Not in combat. Try again when it ends." end
        if why == "the profile changed" then return "The profile changed since, so there is nothing to put back." end
        return "Couldn't do that now (" .. tostring(why) .. ")."
    end
    local function Label(e)
        if e.preset then return e.name:sub(1, 1):upper() .. e.name:sub(2) .. " (built-in)" end
        return e.name
    end
    local sel                                   -- the style picked in the "Style" row (nil: the first, Block)
    local function Sel()
        for _, e in ipairs(S.List()) do if e.name == sel then return e end end
        sel = nil
        return S.List()[1]
    end
    local makeDefault = true                    -- the tick of the save button

    f:Section("My style")
    f:Row("New groups start from", Drop(function()
        local out = { { "None (as before)", "none" } }
        for _, e in ipairs(S.List()) do out[#out + 1] = { Label(e), e.name } end
        return out
    end, function() return S.DefaultName() or "none" end, function(v)
        if InCombatLockdown() then Say(Why("in combat"), true) return end
        local ok, why = S.SetDefault(v)
        if ok then Say(v == "none" and "New groups start as before." or "New groups start from this style.")
        else Say(Why(why), true) end
    end, 220))
    f:Note(function()
        return "Groups you make from now on (Cooldown Manager lists, + New group) start from this style. Groups you already have don't change."
    end, 30)
    -- T-308: with a default style set, a spec with no bars yet is set up with it by itself (a small message
    -- with Undo / Change...), instead of asking first
    f:Row("Set up new specs with this style automatically", Toggle(function() return NS.acct.styleAutoBuild ~= false end,
        function(v)
            if v == true then NS.Set(NS.acct, "styleAutoBuild", nil, "none") else NS.Set(NS.acct, "styleAutoBuild", false, "none") end
        end), function() return S.HasDefault() end, nil,
        { help = "A spec you open that has no bars yet is set up with your default style by itself, with a message to undo it." })

    f:Row("Use it for new groups (when saved)", Toggle(function() return makeDefault end, function(v) makeDefault = v == true end), nil, nil,
        { help = "Also makes the style you save the one new groups start from." })
    local function DoSave(name)
        if InCombatLockdown() then Say(Why("in combat"), true) return end
        local style = S.Capture(Spec())
        if not style then Say("Couldn't read this spec's setup.", true) return end
        local ok, why = S.Save(name, style)
        if not ok then
            if why == "in combat" then Say(Why(why), true) else Say("Not saved: " .. tostring(why) .. ".", true) end
            return
        end
        local clean = name:match("^%s*(.-)%s*$")
        sel = clean
        if makeDefault then S.SetDefault(clean) end
        Say(("Style \"%s\" saved%s."):format(clean, makeDefault and " and used for new groups" or ""))
    end
    f:Buttons({
        { "Save this spec's setup as a style...", function()
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            UI.Dialog({
                owner = O.Shared.win,
                title = "Save style",
                text = "Name for this style (this spec's groups, the resource, cast and GCD bars and the looks):",
                edit = "",
                accept = "Save",
                onAccept = function(name)
                    name = (name or ""):match("^%s*(.-)%s*$")
                    if name == "" then return false, "Type a name." end
                    local exists = false
                    for _, e in ipairs(S.List()) do
                        if not e.preset and e.name == name then exists = true end
                    end
                    if exists then
                        -- (asked after this dialog has closed: it is one reused frame)
                        C_Timer.After(0, function()
                            Confirm("Replace style?", "A style called \"" .. name .. "\" exists. Replace it with this spec's setup?",
                                function() DoSave(name) end, "Replace")
                        end)
                        return
                    end
                    DoSave(name)
                    UI.RefreshAll()
                end,
            })
        end, nil, 240, "accent" },
    })

    -- (T-306) the styles as live cards (Clean, Compact, then the saved ones): a click picks the style the
    -- buttons below act on. The old "Ready-made looks" cards are gone; this is the one place.
    local function CardKey()
        local e = Sel()
        if not e then return "block" end                  -- (T-671: the first card, as S.List()[1] answers)
        return e.preset and e.name or ("s:" .. e.name)
    end
    local picker
    if NS.LookPicker then
        picker = NS.LookPicker.New(f.parent, {
            cols = 3, rows = 2, gap = 12, cardW = math.floor((FORM_W - 24) / 3), previewH = 110, selected = "block",
            onSelect = function(key)
                sel = key:match("^s:(.+)$") or key
                O.styleMsg = ""
                UI.RefreshAll()
            end,
        })
        picker.frame:SetPoint("TOPLEFT", f.parent, "TOPLEFT", 0, f.y)
        f.y = f.y - picker.height - 10
        local seen = NS.SpecKey()
        UI.refreshers[#UI.refreshers + 1] = function()
            if not picker.frame:IsVisible() then return end
            local now = NS.SpecKey()
            if now ~= seen then seen = now; picker:Invalidate() end     -- (the sample spells follow the spec)
            picker:Refresh()
            picker:SetSelected(CardKey())                                -- (after a delete or a save)
        end
    else
        f:Row("Style", Drop(function()
            local out = {}
            for _, e in ipairs(S.List()) do out[#out + 1] = { Label(e), e.name } end
            return out
        end, function() local e = Sel(); return e and e.name end, function(v) sel = v end, 220))
    end
    f:Buttons({
        { "Apply to this spec", function()
            local e = Sel()
            if not e then return end
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            local tag, name = Spec(), e.name
            Confirm("Apply this style?", "This replaces the look of all groups of " .. NS.SpecName(tag)
                .. " and of the resource, cast and GCD bars. Groups you moved stay where they are.", function()
                if InCombatLockdown() then Say(Why("in combat"), true) return end
                local ok, why = S.Apply(name, tag)
                if ok then Say("Style applied.") else Say(Why(why), true) end
            end, "Apply")
        end, nil, 150, "accent" },
        { "Undo", function()
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            local ok, why = S.Undo()
            if ok then Say("Put back.") else Say(Why(why), true) end
        end, function() return S.CanUndo() end, 90 },
        { "Delete", function()
            local e = Sel()
            if not (e and not e.preset) then return end
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            local name = e.name
            Confirm("Delete this style?", "Delete the style \"" .. name .. "\"? Groups already made from it keep their look."
                .. (S.DefaultName() == name and " New groups will start as before." or ""), function()
                if InCombatLockdown() then Say(Why("in combat"), true) return end
                if S.Delete(name) then sel = nil; Say("Style deleted.") else Say(Why("not deleted"), true) end
            end, "Delete")
        end, function() local e = Sel(); return e ~= nil and not e.preset end, 90 },
        -- T-277: open it in the style designer (a built-in one as a copy to change)
        { "Design...", function()
            local e = Sel()
            if not e then return end
            O.designerLoad = e.name
            O.ShowPage("styledesigner")
        end, function() return Sel() ~= nil and not InCombatLockdown() end, 90 },
        -- T-274: the Profiles page's export box, with this style in it (a built-in one as a copy)
        { "Share...", function()
            local e = Sel()
            if not e then return end
            O.pendingShare = e.name
            O.ShowPage("profiles")
        end, function() return Sel() ~= nil and not InCombatLockdown() end, 90 },
    })
    f:Note(function()
        return "Built-in styles: a later version may change them; a style you saved never changes by itself. Share... makes an export string (no spells: it works on every class); import one on the Profiles page."
    end, 30)
    f:Note(function() return O.styleMsg end, 18)
    -- leaving the page clears the line
    f.parent:HookScript("OnHide", function() O.styleMsg = "" end)
end

-- T-277: the style designer page (UI/StyleDesigner.lua hosts the widget). O.designerLoad = a saved
-- style's name to open in it (the General page's "Design..." button); the page loads it on its next refresh.
local function BuildDesignerPage()
    local p = NewPage("styledesigner", "Style designer",
        "Design a style: pick a starting point, change its groups, save it. Nothing changes until you save or apply it.")
    if not NS.StyleDesigner then return end
    local sf, content = UI.ScrollBody(p, FORM_W)
    CtrlWheel(sf)
    sf:SetPoint("TOPLEFT", 20, -10)
    sf:SetPoint("BOTTOMRIGHT", -28, 8)
    local d = NS.StyleDesigner.New(content, { width = FORM_W, spec = Spec, owner = S.win })
    d.frame:SetPoint("TOPLEFT", 0, 0)
    content:SetHeight(d.height + 10)
    O.designer = d
    UI.refreshers[#UI.refreshers + 1] = function()
        local want = O.designerLoad
        if want and p:IsVisible() then
            O.designerLoad = nil
            d:Load("s:" .. want)
        end
    end
end

local function BuildGeneralPage()
    local p = NewPage("general", "General", "Moving the groups, your styles, Blizzard's own bars, and the guide and minimap button.")
    local f = FormIn(p, "general", nil, 10, 20, FORM_W)
    f:Section("Groups")
    f:Row("Unlock groups (drag to move)", Toggle(function() return not NS.db.locked end, function(v) NS.Display.SetLocked(not v) end), nil, nil,
        { default = function() return not NS.DEFAULTS.locked end })
    f:Row("Reset group positions", function(cell)
        return UI.Button(cell, "Reset", 80, 22, function() SlashCmdList.NAIRODCDM("reset") end)
    end, nil, nil, { help = "Puts every group back at its starting place. Their looks and auras don't change." })
    BuildStyleSection(f)
    f:Section("Blizzard")
    f:Row("Hide Blizzard's Tracked Bars", Toggle(function() return NS.db.hideBlizzard == true end,
        function(v) NS.Set(NS.db, "hideBlizzard", v, "blizz") end), nil, nil, { default = function() return NS.DEFAULTS.hideBlizzard end })
    f:Row("Cooldown Manager settings", function(cell)
        return UI.Button(cell, "Open", 80, 22, function()
            local cv = CooldownViewerSettings
            if not cv then return end
            if cv:IsShown() then pcall(HideUIPanel, cv) else pcall(ShowUIPanel, cv) end
        end)
    end)
    f:Note(function()
        return "Hiding sets Blizzard's Tracked Bars to opacity 0; they stay where they are."
    end, 30)
    -- (T-797) the kick voice (Features/Kick.lua): settings live in NS.db.kick { enabled, text }; the engine's defaults are on
    local function KickSet(k, v)
        if not NS.db then return end
        if type(NS.db.kick) ~= "table" then NS.Set(NS.db, "kick", {}, "none") end
        NS.Set(NS.db.kick, k, v, "none")
    end
    -- (T-809) the alert: output nil/"voice" | "sound" | "both"; sound { kind = "file" | "kit", value, name }; channel nil = "Master".
    -- The engine's NS.Kick.PlaySound(sound, channel) plays it (the Preview button too).
    local CUSTOM, DEFAULT_SOUND = "Custom file", "Raid warning"
    local function KickGet(k) return NS.db and type(NS.db.kick) == "table" and NS.db.kick[k] or nil end
    local function Output() local o = KickGet("output"); return (o == "sound" or o == "both") and o or "voice" end
    local function Sounding() return Output() ~= "voice" end
    local function Channel() local c = KickGet("channel"); return (c == "SFX" or c == "Dialog") and c or "Master" end
    local function SoundName()
        local s = KickGet("sound")
        return type(s) == "table" and type(s.name) == "string" and s.name or DEFAULT_SOUND
    end
    local function IsCustom() return SoundName() == CUSTOM end
    -- the sound to play now: the saved one, else the default kit
    local function CurrentSound()
        local s = KickGet("sound")
        if type(s) == "table" and s.value ~= nil and s.value ~= "" then return s end
        for _, e in ipairs(NS.Media.Sounds()) do
            if e[1] == DEFAULT_SOUND then return { kind = e[2], value = e[3], name = e[1] } end
        end
    end
    f:Section("Kick alert (focus or target)")
    f:Row("Alert when your focus (or target) starts a cast you can interrupt", Toggle(
        function() return NS.db ~= nil and type(NS.db.kick) == "table" and NS.db.kick.enabled == true end,
        function(v) KickSet("enabled", v == true) end), nil, true,
        { default = true, help = "Follows your focus, or your target when you have no focus. The voice says the word only for casts your interrupt can stop. A sound plays for every focus (or target) cast, because the game hides from addons whether a cast can be interrupted. Both need your interrupt to be ready and in range. The voice is the game's own text-to-speech (speed and volume in Options > Accessibility > Text to Speech). It stays quiet while your interrupt is on cooldown, out of range or not usable. Type /ncdm kick to see why it stayed quiet." })
    f:Row("Alert", Drop(function()
        return { { "Voice", "voice" }, { "Sound", "sound" }, { "Both", "both" } }
    end, Output, function(v)
        -- the Sound row shows the default sound while none is saved: save it now so the engine plays what is shown
        if (v == "sound" or v == "both") and type(KickGet("sound")) ~= "table" then
            local s = CurrentSound()
            if s then KickSet("sound", { kind = s.kind, value = s.value, name = s.name }) end
        end
        KickSet("output", (v == "sound" or v == "both") and v or nil)
    end), nil, nil,
        { default = "voice", help = "Voice: says the word only when your focus (or target) starts a cast you can interrupt. Sound: plays on every focus (or target) cast while your interrupt is ready and in range (the game hides from addons whether a cast can be interrupted, so a sound can't skip the ones you can't). Both: the two together. With your focus (or target) casting, type /ncdm kick chaintest to hear the check once." })
    f:Row("Sound", Drop(function()
        local items = {}
        for _, e in ipairs(NS.Media.Sounds()) do items[#items + 1] = { e[1], e[1] } end
        items[#items + 1] = { CUSTOM .. "...", CUSTOM }
        return items
    end, SoundName, function(v)
        if v == CUSTOM then
            local s = KickGet("sound")
            KickSet("sound", { kind = "file", value = type(s) == "table" and s.kind == "file" and s.value or "", name = CUSTOM })
            return
        end
        for _, e in ipairs(NS.Media.Sounds()) do
            if e[1] == v then KickSet("sound", { kind = e[2], value = e[3], name = e[1] }) return end
        end
    end, 200), Sounding, nil,
        { help = "The built-in sounds are the game's own. Sounds from SharedMedia addons (LibSharedMedia) are listed too. A new sound file only shows up after the game is restarted." })
    f:Row("Custom sound file", function(cell)
        return UI.Edit(cell, 260, function()
            local s = KickGet("sound")
            return IsCustom() and type(s) == "table" and type(s.value) == "string" and s.value or ""
        end, function(v)
            v = type(v) == "string" and v:gsub("^%s+", ""):gsub("%s+$", "") or ""
            KickSet("sound", { kind = "file", value = v:sub(1, 240), name = CUSTOM })
        end)
    end, function() return Sounding() and IsCustom() end, nil,
        { help = "A path inside the WoW folder, for example Interface\\AddOns\\SharedMedia_MyMedia\\sound\\kick.ogg (an .ogg or .mp3 file). The file must be in an addon folder, and the game must be restarted after you add a new file." })
    f:Row("Sound channel", Drop(function()
        return { { "Master", "Master" }, { "SFX", "SFX" }, { "Dialog", "Dialog" } }
    end, Channel, function(v) KickSet("channel", (v == "SFX" or v == "Dialog") and v or nil) end), Sounding, nil,
        { default = "Master", help = "Which volume slider the sound follows (Options > Sound). Master plays even when the sound effects volume is low." })
    f:Row("Preview", function(cell)
        return UI.Button(cell, "Preview", 80, 22, function()
            local ok, played = false, nil
            if NS.Kick and NS.Kick.PlaySound then
                ok, played = pcall(NS.Kick.PlaySound, CurrentSound(), Channel())
            end
            if not ok or not played then NS.Print("The sound could not be played. Check the file path and restart the game after adding a file.") end
        end)
    end, function() return NS.Kick ~= nil and Sounding() end)
    f:Row("Word to say", function(cell)
        return UI.Edit(cell, 200, function()
            local t = NS.db and type(NS.db.kick) == "table" and NS.db.kick.text
            return type(t) == "string" and t ~= "" and t or "Kick"
        end, function(v)
            v = type(v) == "string" and v:gsub("^%s+", ""):gsub("%s+$", "") or ""
            KickSet("text", v ~= "" and v:sub(1, 60) or nil)      -- empty = the default word "Kick"
        end)
    end, function() return Output() ~= "sound" end, nil, { help = "Up to 60 characters. Empty puts back \"Kick\". Not used when the alert is Sound only." })
    f:Row("Hide the extra number after the word (Windows)", Toggle(
        function() return KickGet("digitMode") ~= "plain" end,
        function(v) KickSet("digitMode", v ~= true and "plain" or nil) end),
        function() return Output() ~= "sound" end, true,
        { default = true, help = "The game says the word through a trick that adds a number after it. On Windows this hides the number. If you hear odd words or symbols instead, turn this off: you'll hear the word followed by a number." })
    f:Row("Try it", function(cell)
        return UI.Button(cell, "Test", 80, 22, function()
            if NS.Kick and NS.Kick.Command then NS.Kick.Command("test") end
        end)
    end, function() return NS.Kick ~= nil end)
    f:Note(function()
        if not NS.Kick or not NS.Kick.Interrupt then return "Kick voice not loaded." end
        local ok, id, name = pcall(NS.Kick.Interrupt)
        if not ok then NS.Error("options", "Kick voice note: " .. tostring(id)) return "Kick voice not loaded." end
        if id then
            -- the unit the alert follows, when the engine says (NS.Kick.Unit: a plain "focus" / "target" string or a function)
            local u = NS.Kick.Unit
            if type(u) == "function" then
                local okU, v = pcall(u)
                u = okU and v or nil
            end
            local unitText = (u == "focus" or u == "target") and (" (following your " .. u .. ")") or ""
            return "Interrupt found: " .. tostring(name or id) .. unitText
        end
        return "No interrupt known for this character (the voice stays quiet)."
    end, 20)
    -- (T-816) Blizzard's own Combat Audio Alert for interruptible casts: only said when it is on; we never change it
    f:Note(function()
        if not NS.Kick or type(NS.Kick.BlizzardTargetAlertOn) ~= "function" then return "" end
        local okB, on = pcall(NS.Kick.BlizzardTargetAlertOn)
        if okB and on == true then
            return "Blizzard's own Combat Audio Alert for interruptible casts is on: on your target you may hear both. Turn one off (Options > Accessibility > Combat Audio Alerts)."
        end
        return ""
    end, 34)
    -- (T-805) the Doom counter (Render/DebuffCountFrame.lua, engine Features/DebuffCount.lua): NS.db.debuffCount
    local DF = NS.DoomFrame
    local function DoomSet(k, v)
        if not NS.db then return end
        if type(NS.db.debuffCount) ~= "table" then NS.Set(NS.db, "debuffCount", {}, "none") end
        NS.Set(NS.db.debuffCount, k, v, "none")
        if k == "enabled" and NS.DebuffCount and NS.DebuffCount.Refresh then NS.DebuffCount.Refresh() end
        if DF then DF.Sync() end
    end
    local function DoomSize(label, key, help)
        local sz = DF and DF.SIZES[key] or { 36, 8, 96 }
        f:Row(label, Slider(sz[2], sz[3], 1, function() return DF and DF.Size(key) or sz[1] end,
            function(v) DoomSet(key, v) end), function() return DF ~= nil end, nil, { default = sz[1], help = help })
    end
    f:Section("Enemy debuff counter")
    f:Row("Show the Doom counter (Demonology)", Toggle(
        function() return not (NS.db and type(NS.db.debuffCount) == "table" and NS.db.debuffCount.enabled == false) end,
        function(v) DoomSet("enabled", v == true) end), function() return DF ~= nil end, nil,
        { default = true, help = "The Doom icon with \"Doomed / in combat\" above it, for example 3/5: 3 enemies carry your Doom out of 5 in combat with you. Move it in unlock mode (/ncdm unlock)." })
    DoomSize("Doom icon size", "iconSize")
    DoomSize("Number size", "numberSize")
    f:Note(function()
        if not DF or not NS.DebuffCount then return "The Doom counter is not loaded." end
        if not DF.HasEntry() then return "Not available for this spec." end
        return "Enemies in combat: " .. tostring(NS.DebuffCount.Count() or 0)
    end, 20)
    f:Note(function()
        return "The right number counts enemies in combat that have a nameplate shown, so enemy nameplates must be on (up to 20). The left number is how many of them carry your Doom: the game counts them, the addon never reads it. It shows 0/5 when none do. Target dummies never count as in combat."
    end, 44)
    -- (T-699) the accent colour, window font and scale moved to the "This window" page (UI/Options/WindowPage.lua)
    f:Section("Guide and minimap")
    f:Row("Welcome guide", function(cell)
        return UI.Button(cell, "Show the welcome guide", 190, 22, function()
            if NS.Welcome and NS.Welcome.Open then
                if InCombatLockdown() then
                    NS.welcomeRequested = true
                    NS.Print("the welcome window opens when combat ends.")
                else
                    NS.welcomeRequested = nil
                    local ok, err = pcall(NS.Welcome.Open)
                    if not ok then NS.Error("welcome", err) end
                end
            end
        end)
    end, function() return NS.Welcome ~= nil end)
    f:Row("Show minimap button", Toggle(function() return not NS.acct.minimap.hide end, function(v)
        if NS.Launcher then NS.Launcher.SetShown(v) end
    end), function() return NS.Launcher ~= nil end)
    -- fonts and textures from other addons' folders (Media.lua): most come
    -- in by themselves; this adds any file by its path
    f:Section("Fonts and textures from other addons")
    f:Note(function()
        return "Media other addons share (LibSharedMedia, EllesmereUI's bar textures) is already in every picker: type the addon's name in the search to list only its files. For anything else, add the file by its path below, starting at the addon's folder, e.g. SomeAddon/Media/Bar.tga (slashes either way)."
    end, 40)
    O.addKind = O.addKind or "statusbar"
    O.addName, O.addPath = O.addName or "", O.addPath or ""
    O.addMsg = O.addMsg or ""
    f:Row("Kind of file to add", Drop(function() return { { "Bar texture", "statusbar" }, { "Font", "font" } } end,
        function() return O.addKind end, function(v) O.addKind = v end))
    f:Row("Name in the menus", function(cell)
        return UI.Edit(cell, 220, function() return O.addName end, function(v) O.addName = v or "" end)
    end, nil, nil, { help = "The name the texture or font gets in the pickers." })
    f:Row("File path", function(cell)
        return UI.Edit(cell, 300, function() return O.addPath end, function(v) O.addPath = v or "" end)
    end, nil, true)
    f:Buttons({
        { "Add", function()
            local name = tostring(O.addName or ""):gsub("^%s+", ""):gsub("%s+$", "")
            local path = NS.Media.NormalizePath(O.addPath)
            if name == "" or not path then
                O.addMsg = "|cffff8080Give it a name and a file path.|r"
            elseif O.addKind == "font" and not NS.Media.FontWorks(path) then
                O.addMsg = "|cffff8080That font doesn't load: check the path (and restart the game if the file is new).|r"
            else
                NS.Edit(NS.acct, function(w)
                    w.customMedia = w.customMedia or {}
                    local list = w.customMedia[O.addKind] or {}
                    w.customMedia[O.addKind] = list
                    for i = #list, 1, -1 do if list[i][1] == name then table.remove(list, i) end end
                    list[#list + 1] = { name, path }
                end, "media")
                NS.FlushSettings()      -- Media.Changed runs before the lists below are redrawn (as before)
                O.addMsg = ("|cff55ff55Added %s.|r A texture that shows blank: check the path."):format(name)
                O.addName, O.addPath = "", ""
            end
            UI.RefreshAll()
        end, nil, 90 },
    })
    f:Note(function() return O.addMsg end, 20)
    f:Row("Remove an added file", function(cell)
        return UI.MenuButton(cell, 220, function()
            local n = 0
            for _, list in pairs(NS.acct.customMedia or {}) do n = n + #list end
            return n == 0 and "None added" or (n .. " added")
        end, function(root)
            local any = false
            for _, kind in ipairs({ "statusbar", "font" }) do
                local list = NS.acct.customMedia and NS.acct.customMedia[kind] or {}
                for i, e in ipairs(list) do
                    any = true
                    root:CreateButton((kind == "font" and "Font: " or "Texture: ") .. e[1] .. "  |cff8a8f99" .. e[2] .. "|r", function()
                        NS.Edit(list, function(w) table.remove(w, i) end, "media")
                        NS.FlushSettings()      -- Media.Changed runs before the redraw (as before)
                        UI.RefreshAll()
                    end)
                end
            end
            if not any then root:CreateTitle("Nothing added yet") end
        end)
    end, nil, nil, { help = "Takes a file you added back out of the pickers. The file itself isn't deleted." })
    f:Section("Commands")
    f:Note(function()
        return "/ncdm  this window   ·   /ncdm unlock | lock   ·   /ncdm reset  group positions   ·   /ncdm debug  what each aura is doing   ·   /ncdm kick  why the kick voice stayed quiet   ·   /ncdm kick test  speak the word once   ·   /ncdm kick chaintest  hear the interrupt check once (focus or target casting)"
    end, 58)
    f:Finish()
end

S.pageBuilders.general = BuildGeneralPage
S.pageBuilders.styledesigner = BuildDesignerPage
