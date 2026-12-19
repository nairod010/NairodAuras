-- Options/AddPage: the Add an aura page of the /ncdm window (finder, Cooldown Manager lists, items, spell ID).
-- Owner: Stylist (UI). Load: part Options, after UI\Options\AuraPage.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 2). It registers its builder in S.pageBuilders.add; Build copies it into the window's builders.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W
local Spec, CurrentGroup, GroupItems, Icon = S.Spec, S.CurrentGroup, S.GroupItems, S.Icon
local NewPage, FormIn, Drop = S.NewPage, S.FormIn, S.Drop

----------------------------------------------------------------------------
-- Add aura
----------------------------------------------------------------------------

-- (T-758) A text group is a separate view of the same cooldown. Is the entry "taken" for the group it would go into?
--   * a text group: only when THAT group has it
--   * a bar or icon group: only when a NON-text group of the spec has it (copies in text groups do not count)
-- AddOpts: when the spec has the entry somewhere already, NS.AddBar needs opts.again (refuse only when the same group has it).
-- Both are built from NS.HasBar / NS.HasPlainBar (Core/Data.lua).
local function IsText(gid) return gid ~= nil and NS.StyleOf(gid).display == "text" end
-- the source NS.AddBar would give the entry for this kind (only "cooldown" and "item" are told apart: a text group shows those)
local function SourceFor(e, kind, opts)
    if opts and (opts.source == "player" or opts.source == "target" or opts.source == "selfdebuff" or opts.source == "cooldown") then
        return opts.source
    end
    if kind == "item" or e.itemID or e.slot then return "item" end
    if kind == "essential" or kind == "utility" or e.cooldownLike then return "cooldown" end
    return "aura"
end
-- returns true when the entry cannot go into the group: second result "kind" = a text group does not show it (buff, debuff)
local function Taken(e, gid, kind, opts)
    local tag = Spec()
    if not (gid and NS.HasGroup(gid, tag)) then gid = NS.FirstGroup(tag) end     -- (NS.AddBar falls back the same way)
    if IsText(gid) then
        if not NS.KindTakes(gid, { source = SourceFor(e, kind, opts) }) then return true, "kind" end
        return NS.HasBar(e, tag, gid)
    end
    return NS.HasPlainBar(e, tag)
end
local function AddOpts(e, opts)
    if not NS.HasBar(e, Spec()) then return opts end
    local out = {}
    if opts then for k, v in pairs(opts) do out[k] = v end end
    out.again = true
    return out
end

local function BuildAddPage()
    local p = NewPage("add", "Add an aura", "Type a few letters to find it in your Cooldown Manager. It goes into the group picked below.")
    local f, content = FormIn(p, "add", nil, 10, 20, FORM_W)
    -- stay: Shift-click / Shift-Enter adds and stays here to add more
    local function AddEntry(e, kind, stay, opts)
        local taken, why = Taken(e, CurrentGroup(), kind, opts)
        if taken then
            NS.Print(e.name .. (why == "kind" and ": text groups show cooldowns and items only" or " is already added"))
            return
        end
        NS.AddBar(e, kind, CurrentGroup(), Spec(), AddOpts(e, opts))
        if stay then
            NS.Print("added " .. e.name)
            UI.RefreshAll()
        else
            O.SelectAura(#NS.BarList(Spec()))
        end
    end

    ------------------------------------------------------------------------
    -- The finder: a big search box, the matches under it
    ------------------------------------------------------------------------
    f:Section("Where")
    f:Row("Into group", Drop(GroupItems, CurrentGroup, function(v) O.group = v end, 200), nil, nil,
        { help = "The group the next aura you add goes into. Pick it before you add. A text group shows cooldowns and items only: a buff or debuff added to it is kept but not shown." })
    f:Section("Find an aura")
    local ROWS, RH = 9, 30
    local HL = "4fc2f7"   -- the accent colour, for matched letters
    local finder = CreateFrame("Frame", nil, content)
    finder:SetPoint("TOPLEFT", 0, f.y)
    finder:SetSize(FORM_W, 34 + 6 + ROWS * RH + 20)
    f.y = f.y - finder:GetHeight() - 4

    local box = UI.Field(finder, FORM_W, 34)
    box:SetPoint("TOPLEFT")
    box.outline(C.accent)
    UI.SetFont(box.eb, 15)
    box.eb:SetPoint("TOPLEFT", 30, 0)
    box.eb:SetScript("OnEditFocusLost", function() box.outline(C.accent) end)
    local glass = box:CreateTexture(nil, "OVERLAY")
    glass:SetAtlas("common-search-magnifyingglass")
    glass:SetSize(14, 14)
    glass:SetPoint("LEFT", 9, 0)
    glass:SetVertexColor(unpack(C.accent))
    local hint = UI.Text(box, "Search the Cooldown Manager: name or spell ID (\"swp\" finds Shadow Word: Pain)", 13, C.dim)
    hint:SetPoint("LEFT", 30, 0)
    hint:SetPoint("RIGHT", -8, 0)

    local list = CreateFrame("Frame", nil, finder)
    list:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -6)
    list:SetSize(FORM_W, ROWS * RH)
    UI.Tex(list, "BACKGROUND", C.card):SetAllPoints()
    list:EnableMouseWheel(true)
    local footer = UI.Text(finder, "", 11, C.dim)
    footer:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 4, -5)
    footer:SetPoint("RIGHT", finder, "RIGHT", -4, 0)

    local results, why, offset, cursor = {}, nil, 0, 1
    local rows = {}
    local Paint
    local function Pick(i, stay)
        local r = results[i]
        if not r or r.added then return end
        AddEntry(r.entry, r.kind.key, stay)
    end
    for i = 1, ROWS do
        local b = CreateFrame("Button", nil, list)
        b:SetSize(FORM_W, RH)
        b:SetPoint("TOPLEFT", 0, -(i - 1) * RH)
        b.sel = UI.Tex(b, "BORDER", C.accentSoft)
        b.sel:SetAllPoints()
        b.sel:Hide()
        UI.HoverPlate(b)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(RH - 8, RH - 8)
        b.icon:SetPoint("LEFT", 8, 0)
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.name = UI.Text(b, "", 13, C.text)
        b.name:SetPoint("LEFT", b.icon, "RIGHT", 8, 0)
        b.tag = UI.Text(b, "", 11, C.dim, "RIGHT")
        b.tag:SetPoint("RIGHT", -10, 0)
        b.name:SetPoint("RIGHT", b.tag, "LEFT", -8, 0)
        b:RegisterForClicks("LeftButtonUp")
        b:SetScript("OnClick", function(self) Pick(offset + i, IsShiftKeyDown()) end)
        b:SetScript("OnEnter", function(self)
            local r = results[offset + i]
            if not r then return end
            cursor = offset + i
            Paint()
            local id = r.entry.spellID
            if id then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                pcall(GameTooltip.SetSpellByID, GameTooltip, id)
                GameTooltip:AddLine(r.added and "Already added" or "Click: add  ·  Shift-click: add and keep searching", C.accent[1], C.accent[2], C.accent[3])
                GameTooltip:Show()
            end
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rows[i] = b
    end

    local function KindTag(r)
        if r.added then return "|cff808080added|r" end
        local t = r.kind.title
        if r.kind.cooldown then return "|cff80c0ff" .. t .. "|r" end
        if r.entry.harmful then return t .. "  |cffff8080debuff|r" end
        return t
    end
    Paint = function()
        for i, b in ipairs(rows) do
            local r = results[offset + i]
            b:SetShown(r ~= nil)
            if r then
                local e = r.entry
                b.icon:SetTexture(e.icon or 134400)
                b.icon:SetDesaturated(r.added)
                b.name:SetText(NS.Catalog.Highlight(e.name or "?", r.pos, HL))
                b.name:SetTextColor(unpack(r.added and C.dim or C.text))
                b.tag:SetText(KindTag(r))
                b.sel:SetShown(offset + i == cursor and not r.added)
            end
        end
        local q = box.eb:GetText()
        if why then
            footer:SetText("Can't read the Cooldown Manager right now (" .. why .. ").")
        elseif #results == 0 then
            local id = q:match("^%s*(%d+)%s*$")
            footer:SetText(id and ("Nothing in your Cooldown Manager with that ID: add spell " .. id .. " directly with \"By spell ID\" below.")
                or "No match. Is it in your Cooldown Manager (Tracked Bars / Buffs, Essential, Utility)? If not, add it there or by spell ID below.")
        else
            footer:SetText(("%d found  ·  Up/Down to choose, Enter to add, Shift-Enter to add and stay  ·  wheel to scroll"):format(#results))
        end
    end
    local function Search()
        local q = box.eb:GetText()
        hint:SetShown(q == "")
        results, why = NS.Catalog.Search(q, function(e) return Taken(e, CurrentGroup()) end)
        offset, cursor = 0, 1
        Paint()
    end
    local function Move(d)
        if #results == 0 then return end
        cursor = math.max(1, math.min(#results, cursor + d))
        if cursor <= offset then offset = cursor - 1
        elseif cursor > offset + ROWS then offset = cursor - ROWS end
        Paint()
    end
    list:SetScript("OnMouseWheel", function(_, d)
        offset = math.max(0, math.min(math.max(0, #results - ROWS), offset - d * 3))
        Paint()
    end)
    box.eb:SetScript("OnTextChanged", Search)
    box.eb:SetScript("OnEnterPressed", function() Pick(cursor, IsShiftKeyDown()) end)
    box.eb:SetScript("OnEscapePressed", function(e)
        if e:GetText() ~= "" then e:SetText("") else e:ClearFocus() end
    end)
    box.eb:SetScript("OnKeyDown", function(_, key)
        if key == "UP" then Move(-1) elseif key == "DOWN" then Move(1)
        elseif key == "PAGEUP" then Move(-ROWS) elseif key == "PAGEDOWN" then Move(ROWS) end
    end)
    box.eb:SetScript("OnTabPressed", function() Move(IsShiftKeyDown() and -1 or 1) end)
    -- fresh results (added state, a changed Manager) whenever the page redraws
    UI.refreshers[#UI.refreshers + 1] = function()
        if not finder:IsVisible() then return end
        local keep = cursor
        local q = box.eb:GetText()
        hint:SetShown(q == "")
        results, why = NS.Catalog.Search(q, function(e) return Taken(e, CurrentGroup()) end)
        cursor = math.min(keep, math.max(1, #results))
        offset = math.min(offset, math.max(0, #results - ROWS))
        Paint()
    end
    -- the box takes the keyboard when the page opens: just start typing
    p:HookScript("OnShow", function()
        C_Timer.After(0, function() if p:IsVisible() then box.eb:SetFocus() end end)
    end)

    -- a Cooldown Manager list as a new icon group, in the Manager's order:
    -- what the Manager has under that heading for your talents now (whether
    -- or not it's turned on), and you tick which ones
    f:Section("Cooldown Manager lists as icon groups")
    local cdmMsg = ""
    -- The default layout (where each group goes, how Utility is sized) lives
    -- in UI/Layouts.lua, shared with the welcome window; this page keeps its
    -- messages and the selection.
    local function Entries(key) return NS.Layouts.Entries(key) end
    local function MakeGroup(key, name, chosen)
        local gid, added = NS.Layouts.Make(key, name, chosen, Spec())
        if not gid then return end
        cdmMsg = ("|cff55ff55New %s group \"%s\": %d added.|r"):format(key == "bars" and "bar" or "icon", name, added)
        O.SelectGroup(gid)
        UI.RefreshAll()
        return added
    end
    -- the checklist: everything not tracked yet starts ticked
    local function OpenPicker(owner, key, name)
        local list, from = Entries(key)
        local why = from
        if not list then
            cdmMsg = "|cffff8080Can't read the Cooldown Manager right now (" .. (why or "?") .. ").|r"
            UI.RefreshAll()
            return
        end
        if #list == 0 then
            cdmMsg = "|cffff8080Your Cooldown Manager has nothing learned under " .. name .. " in this spec.|r"
            UI.RefreshAll()
            return
        end
        local pick = {}
        for _, e in ipairs(list) do pick[e] = not NS.HasPlainBar(e, Spec()) end
        UI.Menu(owner, function(root)
            root:CreateTitle(name .. (from == "defaults" and "  (the game's defaults for this spec)" or ("  (layout: " .. from .. ")")))
            root:CreateButton("Tick all", function()
                for _, e in ipairs(list) do if not NS.HasPlainBar(e, Spec()) then pick[e] = true end end
                return UI.MenuAnswer.Refresh
            end)
            root:CreateButton("Untick all", function()
                for _, e in ipairs(list) do pick[e] = false end
                return UI.MenuAnswer.Refresh
            end)
            root:CreateDivider()
            for _, e in ipairs(list) do
                if NS.HasPlainBar(e, Spec()) then
                    root:CreateButton(Icon(e.icon) .. " |cff808080" .. e.name .. "  (already tracked)|r", function()
                        return UI.MenuAnswer.Open
                    end)
                else
                    root:CreateCheckbox(Icon(e.icon) .. " " .. e.name, function() return pick[e] == true end,
                        function() pick[e] = not pick[e] end)
                end
            end
            root:CreateDivider()
            root:CreateButton("|cff4fc3f7Create the " .. (key == "bars" and "bar" or "icon") .. " group with the ticked ones|r", function()
                local chosen = {}
                for _, e in ipairs(list) do if pick[e] then chosen[#chosen + 1] = e end end
                if #chosen == 0 then
                    cdmMsg = "|cffff8080Nothing ticked: no group made.|r"
                    UI.RefreshAll()
                    return
                end
                MakeGroup(key, name, chosen)
            end)
        end)
    end
    f:Note(function()
        return "Each button lists what your Cooldown Manager has under that heading and you've learned with your current talents (it doesn't need to be turned on). Tick what you want and a new group is made with it: Essential and Utility (8 a row, Utility 5 px smaller) under your resource bars, Buffs above the cast bar. \"Tracked bars...\" makes a group of bars 60 px to the left of the Buffs; \"All four at once\" makes the tracked auras icons too, in the Buffs group (a Buffs group you already have takes them; it stays where it is)."
    end, 40)
    f:Buttons({
        { "Essential cooldowns...", function(btn) OpenPicker(btn, "essential", "Essential cooldowns") end, nil, 170 },
        { "Utility cooldowns...", function(btn) OpenPicker(btn, "utility", "Utility cooldowns") end, nil, 160 },
        { "Tracked buffs...", function(btn) OpenPicker(btn, "buffs", "Buffs") end, nil, 140 },
        { "Tracked bars...", function(btn) OpenPicker(btn, "bars", "Tracked bars") end, nil, 130 },
    })
    f:Buttons({
        { "All four at once", function()
            -- the standard layout: the tracked auras are icons, in the Buffs group
            local res = NS.Layouts.Build(nil, Spec(), { barsAs = "icons" })
            local made, joined = #res.made, #res.joined
            if made > 0 then
                -- the last one made is selected, as each group used to be in turn
                O.SelectGroup(res.made[made].gid)
            elseif joined > 0 then
                O.SelectGroup(res.joined[joined].gid)
            end
            if res.aborted then
                cdmMsg = "|cffff8080Can't read the Cooldown Manager right now (" .. (res.aborted.why or "?") .. ").|r"
            elseif made == 0 and joined == 0 then
                cdmMsg = "|cffff8080Nothing new to add from the Cooldown Manager.|r"
            elseif joined > 0 then
                cdmMsg = ("|cff55ff55%d groups made, %d entries added (new buffs went into your Buffs group, which stays where it is).|r"):format(made, res.entries)
            else
                cdmMsg = ("|cff55ff55%d groups made, %d entries added, laid out under your resource bars.|r"):format(made, res.entries)
            end
            UI.RefreshAll()
        end, nil, 160 },
        -- (T-757) a text group: every Essential and Utility cooldown not tracked yet as one line each (spell name and time left)
        { "Essential + Utility as cooldown text", function()
            if InCombatLockdown() then
                cdmMsg = "|cffff8080Make the group out of combat.|r"
                return
            end
            local fresh = {}
            for _, key in ipairs({ "essential", "utility" }) do
                local part, reason = NS.Layouts.Entries(key)
                if not part then
                    cdmMsg = "|cffff8080Can't read the Cooldown Manager right now (" .. (reason or "?") .. ").|r"
                    return
                end
                for _, e in ipairs(part) do
                    fresh[#fresh + 1] = { e, key }       -- a text group is its own view: tracked elsewhere doesn't matter
                end
            end
            if #fresh == 0 then
                cdmMsg = "|cffff8080Nothing to add: the Essential and Utility lists are empty.|r"
                return
            end
            -- one rebuild at the end, as the lists above do (NS.holdRebuild)
            NS.holdRebuild = true
            local ok, gid, added = pcall(function()
                local id = NS.NewGroup(Spec(), "text")
                local n = 0
                if id then
                    for _, pair in ipairs(fresh) do
                        if NS.AddBar(pair[1], pair[2], id, Spec(), { again = true }) then n = n + 1 end
                    end
                end
                return id, n
            end)
            NS.holdRebuild = nil
            NS.Display.Rebuild()                 -- (also after an error: the group may already have been made while the rebuild was held)
            if not ok then geterrorhandler()(gid) return end
            if gid then
                cdmMsg = ("|cff55ff55New text group: %d cooldowns added. Each shows while it cools down.|r"):format(added)
                O.SelectGroup(gid)
            end
        end, nil, 250 },
    })
    f:Note(function() return cdmMsg end, 20)

    -- (T-795) one click: an icon that shows while any Bloodlust / Heroism / Time Warp / drums buff is on you
    f:Section("Bloodlust")
    f:Buttons({
        { "Add Bloodlust group", function() S.AddLustGroup() end, nil, 170 },
    })
    f:Row("Also show lust on cooldown", S.Toggle(S.LustCooldownOn, S.SetLustCooldown), nil, nil,
        { help = "When on, \"Add Bloodlust group\" also adds an icon for Sated / Exhaustion (the debuff that says lust can't be used again). Off by default." })

    f:Section("Browse the Cooldown Manager by list")
    f:Row("Pick an entry", function(cell)
        return UI.MenuButton(cell, 260, "Cooldown Manager...", function(root)
            local lists, why = NS.Catalog.Lists()
            if why then root:CreateTitle("Can't read the Cooldown Manager: " .. why) end
            local lastSection
            for _, kind in ipairs(NS.Catalog.KINDS) do
                local list = lists[kind.key] or {}
                if kind.section ~= lastSection then
                    lastSection = kind.section
                    if kind.section then root:CreateTitle("|cff4fc2f7" .. kind.section .. "|r") end
                end
                root:CreateTitle(kind.title)
                local any = false
                for _, e in ipairs(list) do
                    if not Taken(e, CurrentGroup(), kind.key) then
                        any = true
                        local tag = kind.cooldown and " |cff80c0ff(cooldown)|r" or (e.harmful and " |cffff8080(debuff)|r" or "")
                        if e.unlearned then tag = tag .. " |cff808080(not learned)|r" end
                        root:CreateButton(Icon(e.icon) .. " " .. e.name .. tag, function() AddEntry(e, kind.key) end)
                    end
                end
                if not any then root:CreateButton(#list == 0 and "|cff808080(empty)|r" or "|cff808080(all added)|r", function() end) end
            end
        end)
    end, nil, true, { help = "Lists what your Cooldown Manager offers that you don't track yet. The one you pick goes into the group above." })
    f:Row("Every Tracked Bars entry", function(cell)
        return UI.Button(cell, "Add all", 90, 22, function()
            for _, e in ipairs(NS.Catalog.Lists().bars) do
                if not Taken(e, CurrentGroup(), "bars") then NS.AddBar(e, "bars", CurrentGroup(), Spec(), AddOpts(e)) end
            end
            UI.RefreshAll()
        end)
    end, nil, nil, { help = "Adds every Tracked Bars entry of your Cooldown Manager that you don't track yet to the group above." })
    f:Section("Items")
    local itemTyped = ""
    local itemBox
    f:Row("Item ID or Shift-click an item", function(cell)
        itemBox = UI.Edit(cell, 160, function() return itemTyped end, function(v) itemTyped = v or "" end)
        return itemBox
    end, nil, nil, { help = "Type an item's ID, or hold Shift and click an item in your bags or in chat while this box has the cursor." })
    -- a Shift-clicked item lands in the box while it has the focus
    hooksecurefunc("ChatEdit_InsertLink", function(link)
        if itemBox and itemBox.eb:HasFocus() and type(link) == "string" then
            local id = link:match("item:(%d+)")
            if id then
                itemBox.eb:SetText(id)
                itemTyped = id
            end
        end
    end)
    f:Row("Add the item", function(cell)
        return UI.Button(cell, "Add", 90, 22, function()
            local e = NS.Catalog.FromItem((itemTyped or ""):match("%d+"))
            if not e then NS.Print("type an item ID, or Shift-click an item into the box") return end
            itemTyped = ""
            AddEntry(e, "item")
        end, "accent")
    end)
    f:Row("Trinket slots (follow what you wear)", function(cell)
        local holder = CreateFrame("Frame", nil, cell)
        holder:SetSize(196, 22)
        local t1 = UI.Button(holder, "Trinket 1", 95, 22, function() AddEntry(NS.Catalog.FromSlot(13), "item") end)
        t1:SetPoint("LEFT")
        local t2 = UI.Button(holder, "Trinket 2", 95, 22, function() AddEntry(NS.Catalog.FromSlot(14), "item") end)
        t2:SetPoint("LEFT", t1, "RIGHT", 6, 0)
        function holder:Refresh() end
        function holder:Enable() end
        return holder
    end, nil, true, { help = "Adds a bar for whatever trinket you wear in that slot, so it stays right when you swap trinkets." })
    f:Section("By spell ID")
    local typed = ""
    f:Row("Spell ID", function(cell)
        local box = UI.Edit(cell, 120, function() return typed end, function(v) typed = v or "" end, true)
        return box
    end, nil, nil, { help = "Type any spell's ID, then press one of the buttons below to add it." })
    f:Row("Add it", function(cell)
        return UI.Button(cell, "Add", 90, 22, function()
            local e = NS.Catalog.FromSpell(typed)
            if not e then NS.Print("no spell with ID " .. tostring(typed)) return end
            typed = ""
            AddEntry(e, nil)
        end, "accent")
    end)
    f:Row("Or add it as", function(cell)
        return UI.Button(cell, "A debuff on me", 130, 22, function()
            local e = NS.Catalog.FromSpell(typed)
            if not e then NS.Print("no spell with ID " .. tostring(typed)) return end
            typed = ""
            AddEntry(e, nil, nil, { source = "selfdebuff" })
        end)
    end)
    f:Note(function() return "A debuff is looked for on your target, anything else on you; change it in the aura's Tracks setting. \"A debuff on me\" watches that debuff on yourself, from anyone (Sated, Exhaustion, a boss debuff)." end, 40)
    f:Finish()
end

S.pageBuilders.add = BuildAddPage
