-- Options/ProfilesPage: the Profiles page of the /ncdm window (switch, copy, rename, reset; export and import of a string).
-- Owner: Stylist (UI). Load: part Options, after UI\Options\CastbarsPage.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 3). It registers its builder in S.pageBuilders.profiles; Build copies it into the window's builders.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W
local Spec, AskName, Confirm = S.Spec, S.AskName, S.Confirm
local NewPage, FormIn, Toggle, Drop = S.NewPage, S.FormIn, S.Toggle, S.Drop

-- (T-735) a small text button of the profile list: dim, accent on hover; SetOff greys it (alpha only: it keeps its tooltip) and its
-- click does nothing
local function TextButton(parent, label, w)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, 18)
    b.label = UI.Text(b, label, 11, C.dim, "CENTER")
    b.label:SetPoint("CENTER")
    b:SetScript("OnEnter", function(self)
        if not self.off then self.label:SetTextColor(unpack(C.accent)) end
        if self.tip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(self)
        self.label:SetTextColor(unpack(C.dim))
        if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
    end)
    function b:SetOff(off, tip)
        self.off = off
        self:SetAlpha(off and 0.4 or 1)
        self.tip = tip
    end
    return b
end

-- the characters using a profile, as one faint line: at most 3 names, then "+N more"; "Name - Realm" loses the realm when every user
-- is on the player's realm
local function UsersText(name)
    local users = NS.ProfileUsers(name)
    if #users == 0 then return "No character uses it" end
    local mine = tostring(NS.charKey or ""):match("^.- %- (.+)$")
    local same = mine ~= nil
    if same then
        for _, u in ipairs(users) do
            if u:match("^.- %- (.+)$") ~= mine then same = false break end
        end
    end
    local shown, all = {}, {}
    for i, u in ipairs(users) do
        all[i] = same and (u:match("^(.-) %- ") or u) or u
        if i <= 3 then shown[i] = all[i] end
    end
    local s = table.concat(shown, ", ")
    if #users > 3 then s = s .. (" +%d more"):format(#users - 3) end
    return s, table.concat(all, "\n")
end

local function BuildProfilesPage()
    local p = NewPage("profiles", "Profiles",
        "Each profile has its own groups, auras and looks. Every character picks one; copy auras between specs, export or import.")
    local f = FormIn(p, "profiles", nil, 10, 20, FORM_W)
    -- (T-735) every profile on one line: its name, "In use" on the one this character plays, the characters using it, and Use /
    -- Duplicate / Rename / Delete. A fixed-height list that scrolls when there are more profiles than lines; the rows are a pool
    -- (made when a profile first needs one, never rebuilt on a refresh). Every action is a Core profile function.
    local LINE_H, LINES = 36, 5
    local rows, listFrame, listChild = {}, nil, nil
    local function MakeRow(parent, w)
        local r = CreateFrame("Frame", nil, parent)
        r:SetSize(w, LINE_H - 2)
        r.bg = UI.Tex(r, "BACKGROUND", C.card)
        r.bg:SetAllPoints()
        UI.Outline(r, { 1, 1, 1, 0.045 })
        r.name = UI.Text(r, "", 12, C.text)
        r.name:SetPoint("TOPLEFT", 12, -5)
        r.tag = UI.Text(r, "In use", 11, C.accent)
        r.tag:SetPoint("LEFT", r.name, "RIGHT", 8, 0)
        r.users = UI.Text(r, "", 11, C.faint)
        r.users:SetPoint("TOPLEFT", 12, -19)
        -- (T-735) same room as the name: stops before the button column, one line, cut with "..."
        r.users:SetWidth(FORM_W - 20 - 12 - 250)
        r.users:SetWordWrap(false)
        r.users:SetMaxLines(1)
        -- a small hit frame over the text shows the full list when it is cut
        local hit = CreateFrame("Frame", nil, r)
        hit:SetPoint("TOPLEFT", r.users, "TOPLEFT", 0, 0)
        hit:SetPoint("BOTTOMRIGHT", r.users, "BOTTOMRIGHT", 0, 0)
        hit:SetScript("OnEnter", function(self)
            if not r.fullUsers or r.fullUsers == "" then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
            GameTooltip:SetText("Used by", 1, 1, 1)
            GameTooltip:AddLine(r.fullUsers, 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r.del = TextButton(r, "Delete", 48)
        r.del:SetPoint("RIGHT", -8, 0)
        r.ren = TextButton(r, "Rename", 52)
        r.ren:SetPoint("RIGHT", r.del, "LEFT", -4, 0)
        r.dup = TextButton(r, "Duplicate", 62)
        r.dup:SetPoint("RIGHT", r.ren, "LEFT", -4, 0)
        r.use = TextButton(r, "Use", 34)
        r.use:SetPoint("RIGHT", r.dup, "LEFT", -4, 0)
        r.use.tip = "Switch this character to this profile."
        r.dup.tip = "Make a copy under a new name. This character switches to the copy."
        r.ren.tip = "Give this profile another name. The characters using it keep it."
        r.use:SetScript("OnClick", function()
            if InCombatLockdown() or not r.pname then return end
            NS.SetProfile(r.pname)
            UI.RefreshAll()
        end)
        r.dup:SetScript("OnClick", function()
            if r.pname then AskName("copy", r.pname, ("Name of the new profile (a copy of %s):"):format(r.pname)) end
        end)
        r.ren:SetScript("OnClick", function()
            if r.pname then AskName("rename", r.pname, "New name for this profile:") end
        end)
        r.del:SetScript("OnClick", function()
            local name = r.pname
            if not name or r.del.off then return end
            Confirm("Delete profile", ("Delete the profile \"%s\"? Characters using it go back to Default."):format(name),
                function() NS.DeleteProfile(name) end, "Delete")
        end)
        return r
    end
    f:Section("Your profiles")
    f:Block(LINE_H * LINES, function(fr, w)
        listFrame = fr
        local sf, child = UI.ScrollBody(fr, w - 20)
        S.CtrlWheel(sf)
        sf:SetPoint("TOPLEFT")
        sf:SetPoint("BOTTOMRIGHT", -18, 0)
        listChild = child
    end)
    UI.refreshers[#UI.refreshers + 1] = function()
        local child = listChild
        if not (listFrame and child and listFrame:IsVisible()) then return end
        local list, cur = NS.ProfileList(), NS.ProfileName()
        for i, name in ipairs(list) do
            local r = rows[i]
            if not r then
                r = MakeRow(child, FORM_W - 20)
                rows[i] = r
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * LINE_H)
            r.pname = name
            r.name:SetText(name)
            r.name:SetWidth(math.min(r.name:GetStringWidth() + 2, FORM_W - 20 - 12 - 250))
            r.tag:SetShown(name == cur)
            local short, full = UsersText(name)
            r.users:SetText(short)
            r.fullUsers = full
            r.use:SetShown(name ~= cur)
            r.del:SetOff(name == cur, name == cur and "The profile in use can't be deleted. Switch to another one first."
                or "Delete this profile for good. Characters using it go back to Default.")
            r:Show()
        end
        for i = #list + 1, #rows do rows[i]:Hide() end
        child:SetHeight(math.max(1, #list * LINE_H))
    end
    f:Note(function()
        return "Use switches this character to that profile. Duplicate makes a copy and switches this character to it. Delete can't remove the profile in use."
    end, 30)
    f:Section("Profile")
    f:Row("This character's profile", Drop(function()
        local out = {}
        for _, name in ipairs(NS.ProfileList()) do out[#out + 1] = { name, name } end
        return out
    end, function() return NS.ProfileName() end, function(v) NS.SetProfile(v) end, 200), nil, true,
        { help = "The profile this character uses. Several characters can share one; picking another here switches this character only." })
    f:Note(function()
        local users = NS.ProfileUsers(NS.ProfileName())
        return ("Used by: %s"):format(#users > 0 and table.concat(users, ", ") or "-")
    end)
    f:Buttons({
        { "New (empty)", function() AskName("new", nil, "Name of the new, empty profile:") end, nil, 120, "accent" },
        { "Copy as new", function()
            AskName("copy", NS.ProfileName(), ("Name of the new profile (a copy of %s):"):format(NS.ProfileName()))
        end, nil, 120 },
        { "Rename", function() AskName("rename", NS.ProfileName(), "New name for this profile:") end, nil, 90 },
        { "Reset", function()
            Confirm("Reset profile", ("Reset the profile \"%s\"? Its groups and auras are deleted."):format(NS.ProfileName()),
                NS.ResetProfile, "Reset")
        end, nil, 80 },
    })
    f:Row("Copy everything from", function(cell)
        return UI.MenuButton(cell, 180, "Pick a profile...", function(root)
            local any = false
            for _, name in ipairs(NS.ProfileList()) do
                if name ~= NS.ProfileName() then
                    any = true
                    root:CreateButton(name, function()
                        Confirm("Copy from a profile", ("Replace everything in \"%s\" with a copy of \"%s\"?"):format(NS.ProfileName(), name),
                            function() NS.CopyProfileFrom(name) end, "Replace")
                    end)
                end
            end
            if not any then root:CreateTitle("No other profiles") end
        end)
    end, nil, nil,
        { help = "Replaces everything in the current profile (groups, auras and looks) with a copy of another profile. You are asked first." })
    f:Section("Copy between specs")
    f:Row("Copy all of this spec's auras to", function(cell)
        return UI.MenuButton(cell, 180, "Pick a spec...", function(root)
            for _, s in ipairs(NS.SpecList()) do
                if s.tag ~= Spec() then
                    root:CreateButton(s.name, function()
                        local n = NS.CopyAllBars(Spec(), s.tag)
                        NS.Print(("%d auras copied to %s"):format(n, s.name))
                    end)
                end
            end
        end)
    end, nil, true, { help = "Adds copies of this spec's auras to another spec of yours." })
    ------------------------------------------------------------------------
    -- Share: export / import, one at a time
    ------------------------------------------------------------------------
    f:Section("Share: export / import")
    local share = { mode = "export", what = "spec", looks = true, style = "current" }
    local panes = {}
    local tabs = {}
    f:Block(34, function(fr, w)
        local function Seg(id, text, x, segW)
            local b = CreateFrame("Button", nil, fr)
            b:SetSize(segW, 30)
            b:SetPoint("TOPLEFT", x, 0)
            b.bg = UI.Tex(b, "BACKGROUND", C.card)
            b.bg:SetAllPoints()
            b.outline = UI.Outline(b, C.edge)
            b.text = UI.Text(b, text, 13, C.dim, "CENTER")
            b.text:SetPoint("CENTER")
            b:SetScript("OnClick", function() share.mode = id; UI.RefreshAll() end)
            tabs[id] = b
        end
        local segW = (w - 8) / 2
        Seg("export", "Export: make a string to share", 0, segW)
        Seg("import", "Import: paste a string", segW + 8, segW)
    end)
    UI.refreshers[#UI.refreshers + 1] = function()
        for id, b in pairs(tabs) do
            local on = share.mode == id
            b.bg:SetVertexColor(unpack(on and C.accentSoft or C.card))
            b.outline(on and C.accent or C.edge)
            b.text:SetTextColor(unpack(on and C.text or C.dim))
        end
        for id, pane in pairs(panes) do pane:SetShown(share.mode == id) end
    end
    local top = f.y
    local function Pane(id)
        local holder = CreateFrame("Frame", nil, f.parent)
        holder:SetPoint("TOPLEFT", 0, top)
        holder:SetWidth(FORM_W)
        panes[id] = holder
        return UI.Form(holder, FORM_W, "profiles", nil, f.scroll), holder
    end

    -- Export ---------------------------------------------------------------
    local ef, eHolder = Pane("export")
    local exArea
    local exInfo = ""
    local function ClassLabel() return NS.Profiles.ClassName(select(3, UnitClass("player"))) end
    local function MakeExport()
        local P = NS.Profiles
        local payload, perr
        if share.what == "spec" then payload = P.BuildSpec(Spec(), share.looks)
        elseif share.what == "class" then payload = P.BuildClass(share.looks)
        elseif share.what == "style" then
            payload, perr = P.BuildStyle(share.style ~= "current" and share.style or nil)
        else payload, perr = P.BuildProfile() end     -- (T-542) nil, why when a packed list can't be read
        local text, err
        if payload then text, err = P.Encode(payload) else err = perr end
        if not text then
            exInfo = "|cffff6060Export failed: " .. tostring(err) .. "|r"
            exArea.eb:SetText("")
            return
        end
        local title, detail = P.Summary(payload)
        exInfo = ("|cff4fc3f7%s|r  ·  %s  ·  %d characters. It's selected: press Ctrl+C to copy it."):format(title, detail, #text)
        exArea.eb:SetText(text)
        exArea.eb:SetFocus()
        exArea.eb:HighlightText()
    end
    ef:Row("What to share", function(cell)
        return UI.Dropdown(cell, 280, function()
            return {
                { "This spec: " .. NS.SpecName(Spec()), "spec" },
                { "Every " .. ClassLabel() .. " spec", "class" },
                { "The whole profile (\"" .. NS.ProfileName() .. "\", every class)", "profile" },
                { "A style (no spells: works on every class)", "style" },
            }
        end, function() return share.what end, function(v) share.what = v; exInfo = ""; exArea.eb:SetText("") end)
    end, nil, true, { help = "How much goes into the export string. A spec, class or profile string only suits the same class; a style works on every class." })
    -- T-274: which style: my current setup, a saved style, or a copy of a built-in one
    ef:Row("Which style", function(cell)
        return UI.Dropdown(cell, 280, function()
            local out = { { "My current setup (this spec)", "current" } }
            if NS.Styles then
                for _, e in ipairs(NS.Styles.List()) do
                    out[#out + 1] = { e.preset and (e.name:sub(1, 1):upper() .. e.name:sub(2) .. " (copy of the built-in)") or e.name, e.name }
                end
            end
            return out
        end, function() return share.style end, function(v) share.style = v; exInfo = ""; exArea.eb:SetText("") end)
    end, function() return share.what == "style" end, true)
    ef:Row("Include the shared looks (text layout, glows)", Toggle(function() return share.what == "profile" or share.looks end,
        function(v) share.looks = v; exInfo = ""; exArea.eb:SetText("") end),
        function() return share.what ~= "profile" and share.what ~= "style" end, true,
        { help = "Adds the text layout and glow looks shared by all your groups, so the string looks the same for whoever imports it." })
    -- T-274: the General page's "Share..." sends a style here
    UI.refreshers[#UI.refreshers + 1] = function()
        local want = O.pendingShare
        if not want or not f.parent:IsVisible() then return end
        O.pendingShare = nil
        share.mode, share.what, share.style = "export", "style", want
        for id, pane in pairs(panes) do pane:SetShown(id == "export") end      -- (shown before the string is selected)
        MakeExport()
    end
    ef:Buttons({
        { "Create export string", MakeExport, nil, 190, "accent" },
        { "Select all", function()
            if exArea.eb:GetText() ~= "" then exArea.eb:SetFocus(); exArea.eb:HighlightText() end
        end, function() return exArea and exArea.eb:GetText() ~= "" end, 110 },
    })
    ef:Note(function()
        if exInfo ~= "" then return exInfo end
        return "Pick what to share and press Create: the string appears below, ready to copy."
    end, 30)
    ef:Block(190, function(fr, w)
        exArea = UI.TextArea(fr, w, 190, "The export string appears here.")
        exArea:SetPoint("TOPLEFT")
        -- the string is for copying: typing into it puts it back
        exArea.eb:SetScript("OnChar", function(e) MakeExport() end)
    end)
    ef:Finish()

    -- Import ---------------------------------------------------------------
    local imf = Pane("import")
    local imp = { target = "new", name = "", tag = nil, looks = true, default = true }
    local parsed, why
    local inArea
    local function Parse()
        local text = inArea.eb:GetText()
        parsed, why = NS.Profiles.Decode(text)
        if parsed then
            imp.name = NS.Profiles.SuggestName(parsed)
            if parsed.kind == "profile" and imp.target == "add" then imp.target = "new" end
            imp.looks = true
            imp.default = true
        end
        UI.RefreshAll()
    end
    imf:Block(110, function(fr, w)
        inArea = UI.TextArea(fr, w, 110, "Paste an export string here (Ctrl+V)")
        inArea:SetPoint("TOPLEFT")
        local pending
        inArea.eb:SetScript("OnTextChanged", function(e, user)
            if not user then return end
            if pending then return end
            pending = true
            C_Timer.After(0.15, function() pending = nil; Parse() end)
        end)
    end)
    -- what the string holds
    imf:Block(46, function(fr, w)
        local card = UI.Tex(fr, "BACKGROUND", C.card)
        card:SetAllPoints()
        local bar = UI.Tex(fr, "ARTWORK", C.off)
        bar:SetPoint("TOPLEFT")
        bar:SetPoint("BOTTOMLEFT")
        bar:SetWidth(3)
        local title = UI.Text(fr, "", 13, C.text)
        title:SetPoint("TOPLEFT", 14, -8)
        title:SetPoint("RIGHT", -10, 0)
        local detail = UI.Text(fr, "", 11, C.dim)
        detail:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
        detail:SetPoint("RIGHT", -10, 0)
        UI.refreshers[#UI.refreshers + 1] = function()
            if not fr:IsVisible() then return end
            if parsed then
                local t, d = NS.Profiles.Summary(parsed)
                bar:SetVertexColor(0.35, 0.85, 0.45, 1)
                title:SetText(t)
                detail:SetText(d)
            elseif why and why ~= "empty" then
                bar:SetVertexColor(unpack(C.danger))
                title:SetText("|cffff6060Can't import this|r")
                detail:SetText(why)
            else
                bar:SetVertexColor(unpack(C.off))
                title:SetText("Nothing pasted yet")
                detail:SetText("What the string holds shows here before anything changes.")
            end
        end
    end)
    local function Ready() return parsed ~= nil end
    local function IsStyle() return parsed ~= nil and parsed.kind == "style" end
    -- T-274: a style string is kept as a saved style (nothing in the profile changes)
    imf:Row("Style name", function(cell)
        return UI.Edit(cell, 220, function() return imp.name end, function(v) imp.name = v or "" end)
    end, IsStyle, true)
    imf:Row("Use it for new groups", Toggle(function() return imp.default end, function(v) imp.default = v == true end),
        IsStyle, true, { help = "Makes the imported style the one new groups start from." })
    imf:Row("Import into", function(cell)
        return UI.Dropdown(cell, 300, function()
            local out = { { "A new profile (safest: nothing of yours changes)", "new" } }
            if not (parsed and parsed.kind == "profile") then
                out[#out + 1] = { "This profile: add next to my groups", "add" }
            end
            out[#out + 1] = { "This profile: replace what it covers", "replace" }
            return out
        end, function() return imp.target end, function(v) imp.target = v end)
    end, function() return Ready() and not IsStyle() end, true,
        { help = "A new profile changes nothing of yours. \"Add\" puts the groups next to yours."
            .. " \"Replace\" overwrites what the string covers in this profile." })
    imf:Row("New profile's name", function(cell)
        return UI.Edit(cell, 220, function() return imp.name end, function(v) imp.name = v or "" end)
    end, function() return Ready() and not IsStyle() and imp.target == "new" end, true)
    imf:Row("Into spec", function(cell)
        return UI.Dropdown(cell, 220, function()
            local out = {}
            for _, s in ipairs(NS.SpecList()) do out[#out + 1] = { s.name, s.tag } end
            return out
        end, function() return imp.tag or Spec() end, function(v) imp.tag = v end)
    end, function() return Ready() and parsed.kind == "spec" end, true,
        { help = "Which of your specs receives the imported groups and auras." })
    imf:Row("Also take its shared looks (text layout, glows)", Toggle(function() return imp.looks end,
        function(v) imp.looks = v end),
        function() return Ready() and parsed.kind ~= "profile" and type(parsed.looks) == "table" end, true,
        { help = "Also brings in the text layout and glow looks from the string. They are shared by all your groups." })
    imf:Note(function()
        if not parsed then return "" end
        if parsed.kind == "style" then
            return "The style is saved on this account. Your profile and groups don't change: apply it later under General > My style."
        end
        if imp.target == "new" then
            return "A new profile is made with it and this character switches to it. Your current profile stays as it is: switch back any time above."
        elseif imp.target == "add" then
            return "Its groups and auras are added next to yours; auras you already have are skipped."
        elseif parsed.kind == "profile" then
            return ("|cffffd100Everything in \"%s\" is replaced.|r"):format(NS.ProfileName())
        elseif parsed.kind == "spec" then
            return ("|cffffd100The groups and auras of %s in \"%s\" are replaced.|r"):format(NS.SpecName(imp.tag or Spec()), NS.ProfileName())
        end
        return ("|cffffd100The groups and auras of every %s spec in \"%s\" are replaced.|r"):format(ClassLabel(), NS.ProfileName())
    end, 30)
    imf:Buttons({
        { "Import", function()
            if not parsed then return end
            local opts = { target = imp.target, name = imp.name, tag = imp.tag or Spec(), looks = imp.looks,
                default = imp.default }
            if parsed.kind == "style" then
                -- (the name of a saved style asks first; presets and "none" are refused by Save)
                local name, exists = (imp.name or ""):match("^%s*(.-)%s*$"), false
                if NS.Styles then
                    for _, e in ipairs(NS.Styles.List()) do
                        if not e.preset and e.name == name then exists = true end
                    end
                end
                local function GoStyle()
                    local ok, msg = NS.Profiles.Import(parsed, opts)
                    NS.Print(msg)
                    if ok then
                        inArea.eb:SetText("")
                        parsed, why = nil, nil
                        UI.RefreshAll()
                    end
                end
                if exists then
                    Confirm("Replace style?", "A style called \"" .. name .. "\" exists. Replace it with the imported one?", GoStyle, "Replace")
                else
                    GoStyle()
                end
                return
            end
            local function Go()
                local ok, msg = NS.Profiles.Import(parsed, opts)
                NS.Print(msg)
                if ok then
                    inArea.eb:SetText("")
                    parsed, why = nil, nil
                    UI.RefreshAll()
                end
            end
            if imp.target == "replace" then
                Confirm("Replace", "Replace part of \"" .. NS.ProfileName() .. "\" with the import? This can't be undone.", Go, "Replace")
            else
                Go()
            end
        end, Ready, 140, "accent" },
        { "Clear", function() inArea.eb:SetText(""); parsed, why = nil, nil end, nil, 90 },
    })
    imf:Finish()

    -- the page is as tall as the taller pane
    f.y = top - math.max(eHolder:GetHeight(), panes.import:GetHeight()) - 10
    f:Finish()
end

S.pageBuilders.profiles = BuildProfilesPage
