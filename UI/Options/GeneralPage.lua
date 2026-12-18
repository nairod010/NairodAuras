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
local SCALE_MIN, SCALE_MAX, SCALE_STEP = S.SCALE_MIN, S.SCALE_MAX, S.SCALE_STEP
local Spec, Confirm, CtrlWheel, NewPage, FormIn = S.Spec, S.Confirm, S.CtrlWheel, S.NewPage, S.FormIn
local Toggle, Slider, Drop = S.Toggle, S.Slider, S.Drop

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
        function(v) NS.Set(NS.acct, "styleAutoBuild", v and nil or false, "none") end), function() return S.HasDefault() end)

    f:Row("Use it for new groups (when saved)", Toggle(function() return makeDefault end, function(v) makeDefault = v == true end))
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
    local p = NewPage("general", "General", "Moving the groups, Blizzard's own bars, and this window.")
    local f = FormIn(p, "general", nil, 10, 20, FORM_W)
    f:Section("Groups")
    f:Row("Unlock groups (drag to move)", Toggle(function() return not NS.db.locked end, function(v) NS.Display.SetLocked(not v) end))
    f:Row("Reset group positions", function(cell)
        return UI.Button(cell, "Reset", 80, 22, function() SlashCmdList.NAIRODCDM("reset") end)
    end)
    BuildStyleSection(f)
    f:Section("Blizzard")
    f:Row("Hide Blizzard's Tracked Bars", Toggle(function() return NS.db.hideBlizzard == true end,
        function(v) NS.Set(NS.db, "hideBlizzard", v, "blizz") end))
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
    f:Section("This window")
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
    -- (T-673) the one accent colour of every window of the addon: a bar per palette, your class colour, or a colour
    -- of your own. Saved account-wide (NS.acct.uiAccent: nil = Ice); the Kit recolours what is on screen at once.
    f:Row("Accent colour", function(cell)
        local K, C = NS.Kit, UI.C
        local fr = CreateFrame("Frame", nil, cell)
        local items, n = {}, 0
        local function Pick(spec)
            NS.Set(NS.acct, "uiAccent", spec, "none")
            K.ApplyAccent()
            UI.RefreshAll()
        end
        local function Cur()
            local a = NS.acct.uiAccent
            return type(a) == "table" and a.id or "ice"
        end
        local function Bar(id, name, rgb, spec)
            local b = CreateFrame("Button", nil, fr)
            b:SetSize(28, 18)
            b:SetPoint("LEFT", n * 32, 0)
            n = n + 1
            b.fill = UI.Tex(b, "ARTWORK", { rgb[1], rgb[2], rgb[3], 1 })
            b.fill:SetPoint("TOPLEFT", 2, -2)
            b.fill:SetPoint("BOTTOMRIGHT", -2, 2)
            b.line = UI.Outline(b, C.edge)
            b.id = id
            b:SetScript("OnClick", function() Pick(spec) end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText(name, 1, 1, 1)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            items[#items + 1] = b
            return b
        end
        for _, a in ipairs(K.ACCENTS) do Bar(a.id, a.name, a.c, { id = a.id }) end
        local cr, cg, cb = K.AccentRGB({ id = "class" })
        Bar("class", "Your class colour", { cr, cg, cb }, { id = "class" })
        -- a colour of your own (the game's colour picker)
        local sw = UI.Swatch(fr, function()
            local a = NS.acct.uiAccent
            return (type(a) == "table" and a.id == "custom" and type(a.c) == "table" and a.c) or { C.accent[1], C.accent[2], C.accent[3], 1 }
        end, function(c) Pick({ id = "custom", c = { c[1], c[2], c[3] } }) end)
        sw:SetPoint("LEFT", n * 32, 0)
        fr:SetSize(n * 32 + 24, 24)
        function fr:Refresh()
            local cur = Cur()
            for _, b in ipairs(items) do b.line(b.id == cur and { 1, 1, 1, 1 } or C.edge) end
            sw:Refresh()
        end
        function fr:Enable() end
        return fr
    end)
    f:Row("Window scale", Slider(SCALE_MIN, SCALE_MAX, SCALE_STEP, function() return S.win and S.win:GetScale() or NS.acct.optScale or 1 end,
        function(v) O.SetScale(v) end))
    f:Row("Window font", function(cell)
        return UI.MediaPicker(cell, 220, "font", function() return NS.acct.uiFont or NS.Media.UI_FONT_DEFAULT end,
            function(v) NS.Set(NS.acct, "uiFont", v, "media"); O.fontChanged = true end)
    end)
    f:Note(function()
        return O.fontChanged and "|cffffd100The new window font shows after a /reload.|r"
            or "Bar fonts and textures are set per group. Add your own in the addon's Media folder (see Media\\README.txt)."
    end, 26)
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
    end)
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
    end)
    f:Section("Commands")
    f:Note(function()
        return "/ncdm  this window   ·   /ncdm unlock | lock   ·   /ncdm reset  group positions   ·   /ncdm debug  what each aura is doing"
    end, 30)
    f:Finish()
end

S.pageBuilders.general = BuildGeneralPage
S.pageBuilders.styledesigner = BuildDesignerPage
