-- Options/AuraPage: the Aura page of the /ncdm window (General / Load / Stacks & effects / Look) under a live preview.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\Tree.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 2). It registers its builder in S.pageBuilders.aura; Build copies it into the window's builders.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W_TREE        -- (T-697: the page sits right of the 230 px tree column)
local Spec, Sel, HasSel, GroupItems, GroupName = S.Spec, S.Sel, S.HasSel, S.GroupItems, S.GroupName
local SOURCE_TEXT, ParseIDs, Icon, AuraName = S.SOURCE_TEXT, S.ParseIDs, S.Icon, S.AuraName
local FormIn, TabbedPage, OwnLookRows = S.FormIn, S.TabbedPage, S.OwnLookRows

----------------------------------------------------------------------------
-- Aura page: General / Load / Stacks & effects / Look
----------------------------------------------------------------------------

local function BuildAuraPage()
    local p, set = TabbedPage("aura",
        function()
            local c = Sel()
            if not c then return "Aura" end
            return Icon(c.icon, 24) .. "  " .. AuraName(c)
        end,
        function()
            local c = Sel()
            if not c then return "" end
            local bits = { SOURCE_TEXT[c.source] or c.source, "in " .. GroupName(NS.GroupOf(c, Spec())) }
            if c.id then bits[#bits + 1] = "entry " .. c.id end
            return table.concat(bits, "  ·  ")
        end,
        { { "general", "General" }, { "load", "Load" }, { "stacks", "Stacks & effects" }, { "look", "Look" } },
        "auraTab")
    local H = set.holders
    local none = UI.Text(p, "Pick an aura in the list on the left.", 13, C.dim, "CENTER")
    none:SetPoint("CENTER")

    local function AuraSource()
        local c = Sel()
        return c ~= nil and (c.source == "target" or c.source == "player" or c.source == "selfdebuff")
    end
    -- a debuff on me has no "show while missing" (the game container's overlay for it
    -- would need a HARMFUL filter on the player: not built)
    local function MissingAllowed()
        local c = Sel()
        return c ~= nil and (c.source == "target" or c.source == "player")
    end

    -- General
    local f = FormIn(H.general, "aura", "general", 6, 20, FORM_W)
    f:Section("Aura")
    f:Row("Enabled", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.enabled end,
            function(v) local c = Sel(); if c then NS.Set(c, "enabled", v, "rebuild") end end)
    end, HasSel)
    -- (T-757) a text group takes cooldowns and items only (NS.KindTakes): the group list leaves out the groups that refuse this
    -- aura, except the one it is in now (the box still names it)
    local function AuraGroupItems()
        local c = Sel()
        local out = {}
        for _, it in ipairs(GroupItems()) do
            if not (c and NS.KindTakes) or NS.KindTakes(it[2], c) or it[2] == NS.GroupOf(c, Spec()) then out[#out + 1] = it end
        end
        return out
    end
    f:Note(function()
        local c = Sel()
        if not (c and NS.KindTakes) then return "" end
        local gid = NS.GroupOf(c, Spec())
        if NS.KindTakes(gid, c) then return "" end
        return "|cffffd100Not shown:|r this aura's group shows its entries as text, which only cooldowns and items can use. Pick a bar or icon group below."
    end, 34)
    f:Row("Group", function(cell)
        return UI.Dropdown(cell, 160, AuraGroupItems, function() local c = Sel(); return c and NS.GroupOf(c, Spec()) end,
            function(v)
                local c = Sel()
                if c and c.group ~= v then
                    NS.Set(c, "group", v, "rebuild")
                    O.group = v
                end
            end)
    end, HasSel)
    f:Row("Custom name", function(cell)
        return UI.Edit(cell, 160, function() local c = Sel(); return c and c.label or "" end, function(v)
            local c = Sel()
            if c and c.label ~= v then NS.Set(c, "label", v, "rebuild") end
        end)
    end, HasSel, nil, { help = "The name shown for this aura instead of the spell's name. Leave it empty to use the spell's name." })
    local function InTextGroup()
        local c = Sel()
        return c ~= nil and NS.StyleOf(NS.GroupOf(c, Spec())).display == "text"
    end
    f:Row("Own text between name and time", function(cell)
        return UI.Edit(cell, 160, function() local c = Sel(); return c and c.textCustom or "" end, function(v)
            local c = Sel()
            v = (type(v) == "string" and v ~= "") and v or nil
            if c and c.textCustom ~= v then NS.Set(c, "textCustom", v, "style") end
        end)
    end, InTextGroup, nil, { help = "Only for a spell in a text group (greyed otherwise). Empty: use the group's text." })
    f:Row("All specs (shared)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and NS.IsShared(c) end,
            function(v) if O.selected then NS.SetShared(O.selected, Spec(), v) end end)
    end, HasSel, nil, { help = "Uses this one aura in every spec instead of a separate copy per spec, so a change here applies everywhere." })
    local function CanFollow()
        local c = Sel()
        return c ~= nil and (c.source == "cooldown" or c.source == "totem" or c.source == "player" or c.source == "target"
            or c.source == "selfdebuff")
    end
    f:Row("Follow the spell's current icon", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and not c.fixedIcon end,
            function(v) local c = Sel(); if c then NS.Set(c, "fixedIcon", (not v) or nil, "rebuild") end end)
    end, CanFollow, nil, { default = true })
    f:Note(function()
        if not CanFollow() then return "Item bars show the item's own icon." end
        return "When a talent, proc or pet turns the spell into another one, the bar shows the new icon. Off: always the icon picked when it was added."
    end, 26)
    local function InResources()
        local c = Sel()
        return c ~= nil and NS.StyleOf(NS.GroupOf(c, Spec())).display == "resources"
    end
    -- a spell's charges as segments (cfg.charges, made by the welcome window): the game's
    -- own charge number always counts, and what the bar tracks is fixed
    local function Charges()
        local c = Sel()
        return c ~= nil and c.charges == true
    end
    local function SegmentsOK() return InResources() and not Charges() end
    f:Section("Resource bar")
    f:Row("Segments (max stacks)", function(cell)
        return UI.Slider(cell, 1, 20, 1, function() local c = Sel(); return c and NS.MaxStacks(c) or 1 end, function(v)
            local c = Sel()
            if c and c.maxStacks ~= v then
                NS.Set(c, "maxStacks", v, "rebuild")
            end
        end, 130)
    end, SegmentsOK, nil,
        { help = "How many segments the bar has: one per stack the aura can reach. Set it by hand when the game doesn't report the maximum." })
    f:Row("Use the game's maximum", function(cell)
        return UI.Button(cell, "Reset", 80, 22, function()
            local c = Sel()
            if c then NS.Edit(c, function(w) w.maxStacks, w.autoMax = nil, nil end, "rebuild") end
        end)
    end, SegmentsOK, nil, { help = "Drops the number you set and goes back to the stack maximum the game reports for this aura." })
    f:Note(function()
        if not InResources() then return "" end
        local c = Sel()
        if c and c.charges then return "One segment per charge. The number comes from the game." end
        if c and c.maxStacks then return "Set by hand. Each segment fills at one more stack." end
        if c and c.maxRule then
            return "The addon sets this number, because the game's own is too high or too low. The slider changes it."
        end
        if c and c.autoMax then return ("The game says this aura stacks to %d."):format(c.autoMax) end
        return "The game doesn't report a stack maximum for this aura: it shows as one segment, full while it's up. Set the segments to its stack cap."
    end, 30)
    f:Section("Source")
    f:Row("Tracks", function(cell)
        return UI.Dropdown(cell, 220, function()
            local c = Sel()
            local out = {}
            for _, k in ipairs(NS.SOURCES) do
                local fits = k ~= "item" or (c and (c.itemID or c.slot))
                if fits then out[#out + 1] = { SOURCE_TEXT[k], k } end
            end
            return out
        end, function() local c = Sel(); return c and c.source end,
            function(v)
                local c = Sel()
                if c then
                    -- a debuff on me comes from anyone: "Only mine" off; back to a buff/debuff of mine: on
                    NS.Edit(c, function(w)
                        if v == "selfdebuff" and w.source ~= "selfdebuff" then w.mineOnly = false end
                        if w.source == "selfdebuff" and v ~= "selfdebuff" then w.mineOnly = true end
                        w.source = v
                    end, "rebuild")
                    UI.RefreshAll()
                end
            end)
    end, function() return HasSel() and not Charges() end, true,
        { help = "Where this bar gets its data: an aura on you or on your target, a cooldown, an item or a summon." })
    f:Row("Spell IDs to look for", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            return c and table.concat(c.spellIDs or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            local ids = ParseIDs(v)
            if c and #ids > 0 and table.concat(ids, ",") ~= table.concat(c.spellIDs or {}, ",") then
                NS.Set(c, "spellIDs", ids, "rebuild")
            end
        end)
    end, AuraSource, nil, { help = "The aura's spell IDs, separated by commas. List several when the same aura has more than one ID." })
    f:Row("Only mine", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.mineOnly end,
            function(v) local c = Sel(); if c then NS.Set(c, "mineOnly", v, "rebuild") end end)
    end, AuraSource, nil, { help = "Counts only the aura you applied yourself. Turn it off to also count the same aura from other players." })
    -- whether the game lets addons see this debuff in combat (Auras.VisibleInCombat: nil = unknown)
    f:Note(function()
        local c = Sel()
        if not (c and c.source == "selfdebuff") then return "" end
        local id = c.spellIDs and c.spellIDs[1] or c.spellID
        local vis = id and NS.Auras and NS.Auras.VisibleInCombat and NS.Auras.VisibleInCombat(id)
        if vis == true then return "Shows in combat." end
        if vis == false then
            return "The game hides this debuff from addons in combat: it shows out of combat only. Use 'Debuffs on me by kind' (a group's Layout page) for boss or dispellable debuffs."
            -- (the bar is looked up out of combat: Bars.lua sends only never-hidden debuffs to the container)
        end
        return ""
    end, 40)
    f:Row("Spell ID(s) cast", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            if not c then return "" end
            local ids = { NS.Cooldowns.SpellOf(c) }
            for _, id in ipairs(c.cdIDs or {}) do ids[#ids + 1] = id end
            return table.concat(ids, ", ")
        end, function(v)
            local c = Sel()
            local ids = ParseIDs(v)
            if not (c and ids[1]) then return end
            local extra = {}
            for i = 2, #ids do extra[#extra + 1] = ids[i] end
            local before = tostring(NS.Cooldowns.SpellOf(c)) .. "|" .. table.concat(c.cdIDs or {}, ",")
            local changed = before ~= tostring(ids[1]) .. "|" .. table.concat(extra, ",")
            NS.Edit(c, function(w)
                w.castID = ids[1]
                w.cdIDs = #extra > 0 and extra or nil
            end, changed and "rebuild" or "none")
        end)
    end, function() local c = Sel(); return c ~= nil and not c.charges and (c.source == "cooldown" or c.source == "totem") end, nil,
        { help = "The spell whose cooldown this bar shows. Extra IDs after the first, separated by commas, are checked as well." })
    f:Row("Item ID", function(cell)
        return UI.Edit(cell, 120, function()
            local c = Sel()
            return c and c.itemID and tostring(c.itemID) or ""
        end, function(v)
            local c = Sel()
            local id = tonumber((v or ""):match("%d+"))
            if c and id and id ~= c.itemID then
                local e = NS.Catalog.FromItem(id)
                NS.Edit(c, function(w)
                    w.itemID = id
                    if e then w.icon = e.icon; if (w.label or "") == "" then w.name = e.name end end
                end, "rebuild")
            end
        end, true)
    end, function() local c = Sel(); return c ~= nil and c.source == "item" and not c.slot end)
    f:Row("Follow equipment slot", function(cell)
        return UI.Dropdown(cell, 150, function()
            return { { "No (a bag item)", 0 }, { "Trinket 1", 13 }, { "Trinket 2", 14 } }
        end, function() local c = Sel(); return c and c.slot or 0 end, function(v)
            local c = Sel()
            if not c then return end
            NS.Edit(c, function(w)
                w.slot = (v ~= 0) and v or nil
                if w.slot then w.name = NS.Items.SLOTS[w.slot] end
            end, "rebuild")
        end)
    end, function() local c = Sel(); return c ~= nil and c.source == "item" end, nil,
        { default = 0, help = "Follows whatever trinket is in the slot, so the bar stays right when you swap trinkets." })
    f:Row("Summon length (s, 0 = learn it)", function(cell)
        return UI.Edit(cell, 80, function()
            local c = Sel()
            return c and c.totemDur and tostring(c.totemDur) or "0"
        end, function(v)
            local c = Sel()
            if not c then return end
            local n = tonumber(v)
            NS.Set(c, "totemDur", (n and n > 0) and n or nil, "none")
        end)
    end, function() local c = Sel(); return c ~= nil and c.source == "totem" end, nil,
        { help = "How long the summon lasts, in seconds. At 0 the addon learns the length from your first cast." })
    f:Section("Copy")
    f:Row("Copy this aura to", function(cell)
        return UI.MenuButton(cell, 170, "Pick a spec...", function(root)
            local c = Sel()
            if not c then return end
            if NS.IsShared(c) then root:CreateTitle("Shared by all specs already") return end
            local others = {}
            for _, s in ipairs(NS.SpecList()) do
                if s.tag ~= Spec() then others[#others + 1] = s end
            end
            for _, s in ipairs(others) do
                root:CreateButton(s.name, function()
                    if not NS.CopyBarTo(c, Spec(), s.tag) then NS.Print(s.name .. " already has this aura") end
                end)
            end
            root:CreateButton("All other specs", function()
                for _, s in ipairs(others) do NS.CopyBarTo(c, Spec(), s.tag) end
            end)
        end)
    end, HasSel, nil, { help = "Adds a copy of this aura to another spec's list. Not needed for an aura shared by all specs." })
    f:Finish()

    -- Load
    f = FormIn(H.load, "aura", "load", 6, 20, FORM_W)
    f:Section("Talent condition")
    f:Note(function()
        local c = Sel()
        if not c then return "" end
        if not c.talent then return "Loads always (no talent condition)." end
        local name = c.talentName or NS.Catalog.SpellName(c.talent) or ("spell " .. c.talent)
        local state = ""
        if NS.IsCurrentSpec(Spec()) then
            state = NS.Talents.Has(c.talent) and "  |cff55ff55taken now: shown|r" or "  |cffff5555not taken now: hidden|r"
        end
        return ("Loads only with |cffffd100%s|r%s"):format(name, state)
    end)
    f:Row("Only with talent", function(cell)
        return UI.MenuButton(cell, 220, function()
            local c = Sel()
            if not (c and c.talent) then return "No condition" end
            return c.talentName or NS.Catalog.SpellName(c.talent) or tostring(c.talent)
        end, function(root)
            local c = Sel()
            if not c then return end
            root:CreateButton("|cffff8080No condition (always load)|r", function()
                NS.Edit(c, function(w) w.talent, w.talentName = nil, nil end, "rebuild")
                UI.RefreshAll()
            end)
            if not NS.IsCurrentSpec(Spec()) then
                root:CreateTitle("Switch to this spec in game to list its talents,")
                root:CreateTitle("or type the talent's spell ID.")
                return
            end
            local talents = NS.Talents.List()
            if #talents == 0 then root:CreateTitle("No talents found") end
            for _, t in ipairs(talents) do
                root:CreateButton(Icon(t.icon) .. " " .. t.name .. (t.taken and " |cff55ff55(taken)|r" or ""), function()
                    NS.Edit(c, function(w) w.talent, w.talentName = t.spellID, t.name end, "rebuild")
                    UI.RefreshAll()
                end)
            end
        end)
    end, HasSel, true, { help = "The aura loads only while you have this talent. Pick \"No condition\" to load it always." })
    f:Row("Talent spell ID", function(cell)
        return UI.Edit(cell, 120, function()
            local c = Sel()
            return c and c.talent and tostring(c.talent) or ""
        end, function(v)
            local c = Sel()
            if not c then return end
            local id = tonumber((v or ""):match("%d+"))
            if id ~= c.talent then
                NS.Edit(c, function(w)
                    w.talent = id
                    w.talentName = id and NS.Catalog.SpellName(id) or nil
                end, "rebuild")
            end
        end)
    end, HasSel, nil, { help = "Type a talent's spell ID when it isn't in the list, for example for a spec you aren't playing right now." })

    -- greyed out while a condition isn't met (Bars.lua D.GREY_IF)
    f:Section("Grey out the icon when")
    local function Greyable() local c = Sel(); return c ~= nil and not c.charges and NS.Display.CanGrey(c) end
    f:Note(function()
        local c = Sel()
        if not c then return "" end
        if c.charges then return "A charges bar is segments, not an icon: nothing to grey out." end
        if not NS.Display.CanGrey(c) then
            return "Only for cooldowns, items and summons: the game draws buff and debuff icons itself, and addon code can't change them in combat."
        end
        return "The icon turns grey while any ticked condition is true."
    end)
    for _, g in ipairs(NS.Display.GREY_IF) do
        local key = g[1]
        f:Row(g[2], function(cell)
            return UI.Toggle(cell, function()
                local c = Sel()
                return c ~= nil and c.greyIf ~= nil and c.greyIf[key] == true
            end, function(v)
                local c = Sel()
                if not c then return end
                NS.Edit(c, function(w)
                    w.greyIf = w.greyIf or {}
                    w.greyIf[key] = v or nil
                    if next(w.greyIf) == nil then w.greyIf = nil end
                end, "none")
                NS.Display.CheckConditions()
            end)
        end, Greyable)
    end
    f:Finish()

    -- Stacks & effects
    f = FormIn(H.stacks, "aura", "stacks", 6, 20, FORM_W)
    -- (T-176) One switch for a debuff on the target: greyed while it is missing, full colour
    -- with a timer and a glow while it is up. It sets the two settings below (showMissing and
    -- glowAura, the bar's own spell IDs on "My target") and marks that it did: cfg.greyGlow.
    -- The switch reads ON only while the marker is set AND both settings are still as it set
    -- them (showMissing on, glowAura on the target with the bar's own IDs). Change either by
    -- hand and it reads off; turning it ON again sets them again. Turning it OFF clears the
    -- marker, showMissing (only if the marker was set) and the glowAura only if it is still
    -- the one the switch made (the bar's own IDs on the target): a glow set up by hand for
    -- other IDs, or another unit, stays. An existing glowAura's other fields are kept.
    local function SameIds(a, b)
        if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
        for i = 1, #a do if a[i] ~= b[i] then return false end end
        return true
    end
    local function OwnGlow(c)
        local g = c and c.glowAura
        return g ~= nil and g.unit == "target" and SameIds(g.ids, c.spellIDs)
    end
    local function GreyGlowOn()
        local c = Sel()
        return c ~= nil and c.greyGlow == true and c.showMissing == true and OwnGlow(c)
    end
    local function GreyGlowAllowed()
        local c = Sel()
        return c ~= nil and c.source == "target" and type(c.spellIDs) == "table" and #c.spellIDs > 0
    end
    f:Section("Debuff on my target")
    f:Row("Grey while missing, glow while up", function(cell)
        return UI.Toggle(cell, GreyGlowOn, function(v)
            local c = Sel()
            if not (c and GreyGlowAllowed()) then return end
            NS.Edit(c, function(w)
                if v then
                    local ids = {}
                    for i, id in ipairs(w.spellIDs) do ids[i] = id end
                    local g = w.glowAura or {}
                    g.ids, g.unit = ids, "target"
                    w.glowAura = g
                    w.showMissing = true
                    w.greyGlow = true
                else
                    if w.greyGlow == true then
                        w.showMissing = nil
                        if OwnGlow(w) then w.glowAura = nil end
                    end
                    w.greyGlow = nil
                end
            end, "rebuild")
            UI.RefreshAll()
        end)
    end, GreyGlowAllowed)
    f:Note(function()
        if not GreyGlowAllowed() then return "For a bar that tracks a debuff on your target." end
        return "Greyed out while your debuff is missing from your target; full colour with a timer and a glow while it is up."
    end, 34)
    f:Section("While missing")
    f:Row("Show while missing (greyed)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.showMissing end,
            function(v) local c = Sel(); if c then NS.Set(c, "showMissing", v or nil, "rebuild") end end)
    end, MissingAllowed, nil, { default = false,
        help = "Keeps the bar on screen, greyed out, while the aura is down. Only for buffs on you and debuffs on your target." })
    -- T-261: the selected aura's group shows icons (the gold swipe's pandemic is for icons only;
    -- rows are checked on every refresh, so they follow a change of the group's display)
    local function InIconGroup()
        local c = Sel()
        return c ~= nil and NS.StyleOf(NS.GroupOf(c, Spec())).display == "icons"
    end
    f:Row("Pandemic effect", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.pandemic end,
            function(v) local c = Sel(); if c then NS.Set(c, "pandemic", v, "style") end end)
    end, AuraSource, nil, { default = false,
        help = "Plays the pandemic look during the last part of the debuff, when recasting adds the remaining time." })
    -- the same own-look picker serves a cooldown icon whose debuff swipe plays the pandemic (T-189)
    OwnLookRows(f, "pandemic", "Pandemic", function()
        local c = Sel()
        if c == nil then return false end
        if AuraSource() then return c.pandemic == true end
        return c.buffSwipe ~= nil and c.buffSwipe.unit == "target" and c.buffSwipe.pandemic == true and InIconGroup()
    end)

    -- (A2) this aura's glow (and the pandemic look on a target debuff) also on the ability's icon in EllesmereUI's Cooldown Manager.
    -- Built only while EllesmereUI is loaded (fixed for the session, so no empty gap); the row is greyed, not hidden, while its
    -- Cooldown Manager is off, the master switch (EllesmereUI page, optUI.euiIconFx) is off or the aura is not a buff / debuff.
    -- cfg.euiFx: true = on, absent = off (never false). "none": no redraw is needed, the icon host rescans (NS.EuiFx.Rescan).
    if NS.EUI and NS.EUI.present then
        local function EuiFxAllowed()
            local ui = NS.acct and NS.acct.optUI
            return MissingAllowed() and NS.EUI.cdmActive and NS.EUI.cdmActive() == true
                and not (type(ui) == "table" and ui.euiIconFx == false)
        end
        f:Section("On EllesmereUI's icon")
        f:Row("Also glow on EllesmereUI's icon", function(cell)
            return UI.Toggle(cell, function() local c = Sel(); return c ~= nil and c.euiFx == true end, function(v)
                local c = Sel()
                if not c then return end
                NS.Set(c, "euiFx", v and true or nil, "none")
                if NS.EuiFx and NS.EuiFx.Rescan then NS.EuiFx.Rescan() end
            end)
        end, EuiFxAllowed, nil, { default = false, alias = "glow pandemic icon cooldown manager essential utility ellesmere",
            help = "Shows this aura's glow on the ability's icon on EllesmereUI's Essential and Utility bars, not on its buff bars."
                .. " The pandemic look shows there too for a target debuff with Pandemic on. Greyed while its Cooldown Manager is"
                .. " off or \"Glow on EllesmereUI's cooldown icons\" is off on the EllesmereUI page." })
    end

    f:Section("Stacks of another aura")
    f:Row("Stacking aura", function(cell)
        return UI.MenuButton(cell, 220, function()
            local c = Sel()
            if not (c and c.stackAura) then return "None" end
            local id = c.stackAura.ids and c.stackAura.ids[1]
            return (id and NS.Catalog.SpellName(id)) or "spell IDs set"
        end, function(root)
            local c = Sel()
            if not c then return end
            root:CreateButton("|cffff8080None|r", function()
                NS.Set(c, "stackAura", nil, "rebuild")
                UI.RefreshAll()
            end)
            local lists = NS.Catalog.Lists()
            for _, key in ipairs({ "buffs", "bars" }) do
                for _, e in ipairs(lists[key] or {}) do
                    root:CreateButton(Icon(e.icon) .. " " .. e.name, function()
                        local ids = {}
                        for i, id in ipairs(e.spellIDs or { e.spellID }) do ids[i] = id end
                        NS.Set(c, "stackAura", { ids = ids, unit = e.harmful and "target" or "player" }, "rebuild")
                        UI.RefreshAll()
                    end)
                end
            end
        end)
    end, HasSel, true, { help = "Takes this bar's stack count from another aura, for example a buff that counts up your stacks." })
    f:Row("Stacking aura's spell IDs", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            return c and c.stackAura and table.concat(c.stackAura.ids or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            if not c then return end
            local ids = ParseIDs(v)
            local before = c.stackAura and table.concat(c.stackAura.ids or {}, ",") or ""
            NS.Set(c, "stackAura", (#ids > 0) and { ids = ids, unit = c.stackAura and c.stackAura.unit or "player" } or nil,
                before ~= table.concat(ids, ",") and "rebuild" or "none")
        end)
    end, HasSel, nil, { help = "The spell IDs of that aura, separated by commas. Clearing the box removes the stacking aura." })
    f:Row("Stacking aura is on", function(cell)
        return UI.Dropdown(cell, 150, function() return { { "Me (a buff)", "player" }, { "My target", "target" } } end,
            function() local c = Sel(); return c and c.stackAura and c.stackAura.unit or "player" end,
            function(v)
                local c = Sel()
                if c and c.stackAura and c.stackAura.unit ~= v then
                    NS.Set(c.stackAura, "unit", v, "rebuild")
                end
            end)
    end, function() local c = Sel(); return c ~= nil and c.stackAura ~= nil end, nil,
        { default = "player", help = "Whether that aura is on you (a buff) or on your target (a debuff)." })
    f:Row("Big stack number (icons)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.bigStacks end,
            function(v) local c = Sel(); if c then NS.Set(c, "bigStacks", v or nil, "style") end end)
    end, function()
        local c = Sel()
        return c ~= nil and NS.StyleOf(NS.GroupOf(c, Spec())).display == "icons"
    end, nil, { default = false,
        help = "Puts the stack count large in the middle of the icon and the time small in the corner. Use it when the stacks matter most." })

    -- the gold buff-up swipe on a cooldown icon (cfg.buffSwipe = { ids = {...} }, nil = off)
    local function SwipeAllowed()
        local c = Sel()
        return c ~= nil and c.source == "cooldown"
    end
    local function SwipeOn()
        local c = Sel()
        return SwipeAllowed() and c.buffSwipe ~= nil
    end
    local function SwipeIDsFor(c)
        local ids = {}
        if type(c.id) == "number" then ids = NS.Catalog.LinkedAuraIDs(c.id) end
        if #ids == 0 and c.spellID then ids = NS.Catalog.LinkedAuraIDs(c.spellID) end
        if #ids == 0 then
            for i, v in ipairs(c.spellIDs or {}) do ids[i] = v end
        end
        return ids
    end
    -- the spell puts a debuff of mine on the target: { ids, cooldown } or nil
    local function DebuffInfo(c)
        if not c or c.source ~= "cooldown" then return nil end
        local d = NS.Catalog.DebuffOf(c)
        return d and type(d.ids) == "table" and #d.ids > 0 and d or nil
    end
    local function OnTarget()
        local c = Sel()
        return c ~= nil and c.buffSwipe ~= nil and c.buffSwipe.unit == "target"
    end
    f:Section("Gold swipe while its buff is up")
    f:Row("Gold swipe while its buff is up", function(cell)
        return UI.Toggle(cell, function() return SwipeOn() end, function(v)
            local c = Sel()
            if not (c and c.source == "cooldown") then return end
            if v then
                if not c.buffSwipe then
                    local d = DebuffInfo(c)
                    if d then
                        NS.Set(c, "buffSwipe", { ids = d.ids, unit = "target", grey = (d.cooldown == false) or nil }, "rebuild")
                    else
                        NS.Set(c, "buffSwipe", { ids = SwipeIDsFor(c) }, "rebuild")
                    end
                else
                    NS.Edit(c, function() end, "rebuild")      -- (already on: the redraw the old code did)
                end
            else
                -- off for good: the bar keeps debuffChecked, so no conversion brings it back
                NS.Set(c, "buffSwipe", nil, "rebuild")
            end
            UI.RefreshAll()
        end)
    end, SwipeAllowed)
    -- the swipe's own settings are changed in place (ids, unit, grey, auto, replace, showTime all stay)
    local function SetSwipeField(key, v)
        local c = Sel()
        if not (c and c.buffSwipe) then return end
        NS.Set(c.buffSwipe, key, v, "rebuild")
        UI.RefreshAll()
    end
    local function Replacing()
        local c = Sel()
        return c ~= nil and c.buffSwipe ~= nil and c.buffSwipe.replace == true
    end
    f:Row("Show the debuff's time", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.buffSwipe and c.buffSwipe.showTime ~= false end,
            function(v)
                if v then SetSwipeField("showTime", nil) else SetSwipeField("showTime", false) end
            end)
    end, function() return SwipeOn() and OnTarget() end, nil, {
        -- (the getter reads nil while there is no gold swipe: that is the row's value then, so no reset mark on a disabled row)
        default = function() local c = Sel(); return c ~= nil and c.buffSwipe ~= nil end })
    f:Note(function() return "The debuff's remaining time on the icon while it is up." end, 20)
    -- opt-in: bs.pandemic = true (Container/Buttons.lua plays the Pandemic tab's look); nil = off
    -- T-261: icons only: the row and its note are hidden (the saved bs.pandemic stays) for a bar group
    local _, pandCell = f:Row("Show the refresh window (pandemic)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.buffSwipe and c.buffSwipe.pandemic == true end,
            function(v) SetSwipeField("pandemic", v or nil) end)
    end, function() return SwipeOn() and OnTarget() end, nil, { default = false })
    f:Note(function()
        if not InIconGroup() then return "" end
        return "Plays your pandemic look during the last part of the debuff, when recasting adds the remaining time. The look is the one set on the Pandemic tab; \"Own pandemic look\" under While missing changes it for this icon only."
    end, 44)
    UI.refreshers[#UI.refreshers + 1] = function()
        if pandCell:GetParent():IsVisible() then pandCell:SetShown(InIconGroup()) end
    end
    f:Row("Replace the spell's cooldown with the debuff", function(cell)
        return UI.Toggle(cell, function() return Replacing() end, function(v) SetSwipeField("replace", v or nil) end)
    end, function()
        if not (SwipeOn() and OnTarget()) then return false end
        if Replacing() then return true end
        local d = DebuffInfo(Sel())
        return d ~= nil and d.cooldown ~= false     -- only a spell with a real cooldown
    end, nil, { default = false })
    f:Note(function() return "On: the icon shows only your debuff (grey while missing). Off: gold while the debuff is up, then the spell's cooldown." end, 34)
    -- replace implies grey (Bars.lua staticGrey): shown on and locked while replacing
    f:Row("Grey while the debuff is missing", function(cell)
        return UI.Toggle(cell, function()
            local c = Sel()
            return c ~= nil and c.buffSwipe ~= nil and (c.buffSwipe.grey == true or c.buffSwipe.replace == true)
        end, function(v) SetSwipeField("grey", v or nil) end)
    end, function() return SwipeOn() and OnTarget() and not Replacing() end, nil,
        -- (default: on while the debuff replaces the cooldown, as the getter forces it; the row is disabled then)
        { default = function() return Replacing() end,
            help = "Keeps the icon grey whenever your debuff isn't on the target. It is always on while the debuff replaces the cooldown." })
    f:Row("Buff's spell IDs", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            return c and c.buffSwipe and table.concat(c.buffSwipe.ids or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            if not (c and c.buffSwipe) then return end
            local ids = ParseIDs(v)
            if #ids == 0 then ids = SwipeIDsFor(c) end
            if table.concat(ids, ",") ~= table.concat(c.buffSwipe.ids or {}, ",") then
                NS.Set(c.buffSwipe, "ids", ids, "rebuild")
            end
        end)
    end, SwipeOn, nil, { help = "The buff or debuff that triggers the swipe, as spell IDs separated by commas. Leave it empty to use the automatic ones." })
    f:Note(function()
        if not SwipeAllowed() then return "For a spell cooldown icon." end
        local c = Sel()
        if OnTarget() or (c and c.buffSwipe == nil and DebuffInfo(c)) then
            return "Gold swipe while my debuff is on the target: pale gold swipe and a gold border (the Cooldown Manager's colour) over a full-colour icon while your debuff is on your target; the normal cooldown look comes back when it ends. Grey while missing keeps the icon grey otherwise."
        end
        return "Pale gold swipe and a gold border while the spell's buff is on you (the Cooldown Manager's colour); the normal cooldown swipe comes back when it ends."
    end, 58)

    -- a glow while another aura is up
    local function Glow() local c = Sel(); return c and c.glowAura end
    local function GlowAllowed()
        local c = Sel()
        return c ~= nil and (not AuraSource() or c.showMissing == true)
    end
    local function SetGlow(fields, hint)
        local c = Sel()
        if not c then return end
        NS.Edit(c, function(w)
            w.glowAura = w.glowAura or { ids = {}, unit = "player" }
            for k, v in pairs(fields) do w.glowAura[k] = v end
        end, hint or "rebuild")
    end
    f:Section("Glow when another aura is up")
    f:Row("Glow while this aura is up", function(cell)
        return UI.MenuButton(cell, 220, function()
            local g = Glow()
            if not (g and g.ids and g.ids[1]) then return "None" end
            return NS.Catalog.SpellName(g.ids[1]) or "spell IDs set"
        end, function(root)
            local c = Sel()
            if not c then return end
            root:CreateButton("|cffff8080None|r", function()
                NS.Set(c, "glowAura", nil, "rebuild")
                UI.RefreshAll()
            end)
            local lists = NS.Catalog.Lists()
            for _, key in ipairs({ "buffs", "bars" }) do
                for _, e in ipairs(lists[key] or {}) do
                    root:CreateButton(Icon(e.icon) .. " " .. e.name, function()
                        local ids = {}
                        for i, id in ipairs(e.spellIDs or { e.spellID }) do ids[i] = id end
                        SetGlow({ ids = ids, unit = e.harmful and "target" or "player" })
                        UI.RefreshAll()
                    end)
                end
            end
        end)
    end, GlowAllowed, true, { help = "Makes this bar glow while another aura, picked here, is up. Pick \"None\" to turn the glow off." })
    local function GlowOn() return GlowAllowed() and Glow() ~= nil end
    f:Row("Glow aura's spell IDs", function(cell)
        return UI.Edit(cell, 160, function()
            local g = Glow()
            return g and table.concat(g.ids or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            if not c then return end
            local ids = ParseIDs(v)
            local before = c.glowAura and table.concat(c.glowAura.ids or {}, ",") or ""
            local hint = before ~= table.concat(ids, ",") and "rebuild" or "none"
            if #ids == 0 then NS.Set(c, "glowAura", nil, hint) else SetGlow({ ids = ids }, hint) end
        end)
    end, GlowAllowed, nil, { help = "The spell IDs of that aura, separated by commas. Clearing the box turns the glow off." })
    f:Row("Glow aura is on", function(cell)
        return UI.Dropdown(cell, 150, function() return { { "Me (a buff)", "player" }, { "My target", "target" } } end,
            function() local g = Glow(); return g and g.unit or "player" end,
            function(v) SetGlow({ unit = v }) end)
    end, GlowOn, nil, { default = "player", help = "Whether that aura is on you (a buff) or on your target (a debuff)." })
    -- glowAura.swapOnly: only while the game shows another spell in this one's place
    -- (cooldown auras only). SetGlow merges fields, so a new trigger, other spell IDs
    -- or "It is on" keep it; "None" / empty IDs drop the whole glowAura with it.
    local function SwapGlowOn()
        local c = Sel()
        return GlowOn() and c ~= nil and c.source == "cooldown"
    end
    f:Row("Only while the spell is swapped", function(cell)
        return UI.Toggle(cell, function() local g = Glow(); return g ~= nil and g.swapOnly == true end,
            function(v)
                local c = Sel()
                if not (c and c.glowAura) then return end
                NS.Set(c.glowAura, "swapOnly", v and true or nil, "rebuild")
            end)
    end, SwapGlowOn, nil, { default = false })
    f:Note(function()
        local c = Sel()
        if c and c.source ~= "cooldown" then
            return "Only for cooldown auras: a buff or debuff has no swapped spell."
        end
        return "The glow shows only while a talent or buff has turned this spell into another one (Summon Darkglare into Malefic Grasp, for example). While the normal spell shows, the trigger does nothing."
    end, 34)
    OwnLookRows(f, "glow", "Glow", GlowOn)
    f:Row("The group's glow look", function(cell)
        return UI.Button(cell, "Open Procs tab", 130, 22, function()
            local c = Sel()
            if c then O.group = NS.GroupOf(c, Spec()) end
            O.editAll = false
            O.groupTab = "procs"
            O.ShowPage("group")
        end)
    end, nil, nil, { help = "The glow's colour and style are set once for the whole group, on its Procs tab. This opens that tab." })
    f:Note(function()
        return "A buff or debuff drawn by Blizzard's container can glow once \"Show while missing\" gives it a fixed place."
    end, 26)
    f:Finish()

    -- Look
    f = FormIn(H.look, "aura", "look", 6, 20, FORM_W)
    f:Section("Colour")
    f:Row("Use an own bar color", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.customColor end,
            function(v) local c = Sel(); if c then NS.Set(c, "customColor", v, "style") end end)
    end, HasSel, nil, { default = false, help = "Colours this aura's bar differently from the rest of the group. Off uses the group's colour." })
    f:Row("Bar color", function(cell)
        return UI.Swatch(cell, function() local c = Sel(); return c and c.color or { 1, 1, 1, 1 } end,
            function(v) local c = Sel(); if c then NS.Set(c, "color", v, "style") end end, false)
    end, function() local c = Sel(); return c ~= nil and c.customColor end)
    f:Note(function() return "Size, textures, fonts and effects are set for the whole group: click the group in the list." end)
    f:Finish()

    -- T-226: the preview shows this aura alone; the corner button switches to the whole group
    -- and back (a session choice, never saved)
    set.preview.onToggle = function()
        O.auraWithGroup = not O.auraWithGroup
        UI.RefreshAll()
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsShown() then return end
        local c = Sel()
        none:SetShown(c == nil)
        set.preview.frame:SetShown(c ~= nil)
        set.bar:SetShown(c ~= nil)
        if not c then
            for _, h in pairs(set.holders) do h:Hide() end
            return
        end
        set.preview:Show(NS.GroupOf(c, Spec()), Spec(), c, nil, not O.auraWithGroup)
    end
end

S.pageBuilders.aura = BuildAuraPage
