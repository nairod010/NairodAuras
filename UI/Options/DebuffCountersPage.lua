-- Options/DebuffCountersPage: the "Debuff counters" page of the /ncdm window (T-836): add your own debuffs and see how many
-- enemies carry each one, out of the enemies in combat (for example 3/5).
-- Owner: Stylist (UI). Load: part Options, after UI\Options\GeneralPage.lua (before Window.lua).
-- Must not: write NairodCDMDB (every change goes through the engine's NS.DebuffCount.Add / Remove / Move / SetField / SetCap, which
--   use NS.Edit / NS.Set; this page never indexes NS.db.debuffCounters), run protected calls in combat, read secret values.
-- The engine (Features/DebuffCount.lua, Tracker) keeps the list per spec and applies changes out of combat (it queues them in combat).
-- The page reads K.List(), K.Cap() and K.SIZES; every call is guarded, so a missing engine function only greys the control.
local _, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W
local NewPage, FormIn, Slider = S.NewPage, S.FormIn, S.Slider

local MAX_ENTRIES, SOFT_LIMIT = 10, 5
local RESULT_ROWS, RESULT_H = 8, 24
local ROW_H = 156

local function K() return NS.DebuffCount end
local function Can(name) local k = K(); return k ~= nil and type(k[name]) == "function" end

-- pcall that logs a failure (never silent): returns ok, then what the function returned
local function Try(what, fn, ...)
    local res = { pcall(fn, ...) }
    if not res[1] then
        local err = res[2]
        NS.Error("options", "Debuff counters " .. what .. ": " .. ((issecretvalue and issecretvalue(err)) and "(secret error)" or tostring(err)))
        return false
    end
    return true, res[2], res[3]
end

local function List()
    if not Can("List") then return {} end
    local ok, list = Try("list", K().List)
    if not ok then return {} end
    return type(list) == "table" and list or {}
end

-- the plain sentence for K.Add's reason
local function AddWhy(why)
    if why == "limit" then return "You already have " .. MAX_ENTRIES .. " counters for this spec (the maximum)." end
    if why == "no valid spell id" then return "That has no usable spell ID." end
    return "Could not add it (" .. tostring(why) .. ")."
end

local function Default(key, fallback)
    local sizes = K() and K().SIZES
    local d = type(sizes) == "table" and type(sizes[key]) == "table" and sizes[key][1]
    return type(d) == "number" and d or fallback
end
local function Range(key, lo, hi)
    local sizes = K() and K().SIZES
    local r = type(sizes) == "table" and type(sizes[key]) == "table" and sizes[key]
    if r and type(r[2]) == "number" and type(r[3]) == "number" then return r[2], r[3] end
    return lo, hi
end

-- the text's place and font choices (T-844); the list and range come from the engine's K.TEXT
local ANCHOR_NAMES = { TOP = "Above", BOTTOM = "Below", LEFT = "Left", RIGHT = "Right", CENTER = "On the icon" }
local function TextInfo() local k = K(); return k and type(k.TEXT) == "table" and k.TEXT or nil end
local function DefaultAnchor() local t = TextInfo(); return t and t.defaultAnchor or "TOP" end
local function TextOffsetRange()
    local t = TextInfo()
    local o = t and type(t.offset) == "table" and t.offset
    if o and type(o[2]) == "number" and type(o[3]) == "number" then return o[2], o[3] end
    return -60, 60
end
local function AnchorItems()
    local t = TextInfo()
    local out = {}
    for _, a in ipairs(t and t.anchors or { "TOP", "BOTTOM", "LEFT", "RIGHT", "CENTER" }) do
        out[#out + 1] = { ANCHOR_NAMES[a] or a, a }
    end
    return out
end
-- the font menu: the first choice ("" = nil) is "Default font" for the shared setting, "Same as all counters" on a counter row
local function FontItems(first)
    return function()
        local out = { { first, "" } }
        for _, n in ipairs(NS.Media.List("font")) do out[#out + 1] = { n, n } end
        return out
    end
end

-- "Show on" (T-854): our own displays that track this counter's debuff (NS.Display.CounterTargets, out of combat only). The saved
-- key is "<gid>|<spell>". A saved key that no longer resolves reads "Own icon (bar not found)" and is kept until another is picked.
local function ShowLocked()
    local k = K()
    return (k and k.Locked and k.Locked()) or InCombatLockdown()
end
local function ShowTargets(e)
    local D = NS.Display
    if not (e and D and D.CounterTargets) or ShowLocked() then return {} end
    local ok, list = Try("show-on targets", D.CounterTargets, e.spellIDs or {})
    return ok and type(list) == "table" and list or {}
end
local function AttachKey(e)
    local a = e and e.attach
    if type(a) == "table" and type(a.gid) == "string" and type(a.spell) == "number" then return a.gid .. "|" .. a.spell end
    return nil
end
local function ShowItems(e)
    local out = { { "Own icon", "" } }
    if not e then return out end
    local saved, found = AttachKey(e), false
    if ShowLocked() then
        -- (no lookup in combat: the saved choice stays as it is)
        if saved then out[#out + 1] = { "Shown on a bar or icon", saved } end
        return out
    end
    for _, t in ipairs(ShowTargets(e)) do
        local key = t.gid .. "|" .. t.spell
        if key == saved then found = true end
        out[#out + 1] = { ("%s - %s in %s"):format(tostring(t.label), tostring(t.kind or "bar"), tostring(t.group or t.gid)), key }
    end
    if saved and not found then out[#out + 1] = { "Own icon (bar not found)", "notfound" } end
    return out
end
local function ShowValue(e)
    local saved = AttachKey(e)
    if not saved then return "" end
    for _, it in ipairs(ShowItems(e)) do
        if it[2] == saved then return saved end
    end
    return "notfound"
end
local function AttachedOnBar(e)
    local F2 = NS.DebuffCounterFrames
    return e ~= nil and F2 ~= nil and type(F2.IsAttached) == "function" and F2.IsAttached(e.uid) == true
end

local function SpellName(id)
    local C2 = NS.Catalog
    local n = C2 and C2.SpellName and C2.SpellName(id)
    return type(n) == "string" and n or ("Spell " .. tostring(id))
end

local function EntryName(e)
    local ids = type(e) == "table" and e.spellIDs
    return SpellName(ids and ids[1])
end

local function EntryIcon(e)
    if type(e.icon) == "number" or type(e.icon) == "string" then return e.icon end
    local id = e.spellIDs and e.spellIDs[1]
    if id and C_Spell and C_Spell.GetSpellTexture then
        local ok, tex = pcall(C_Spell.GetSpellTexture, id)
        if ok and (type(tex) == "number" or type(tex) == "string") and not (issecretvalue and issecretvalue(tex)) then return tex end
    end
    return 134400
end

-- the spec id of the spec being edited (NS.DEBUFF_COUNT is keyed by it; the page works with the spec tag): out of combat only
-- (the CURRENT spec: K.List and K.Add work on it, not on the spec the options are editing; Spec() is a string)
local function SpecID()
    local info = _G.GetSpecializationInfo
    if InCombatLockdown() or not info or not NS.SpecTag then return nil end
    local tag = tonumber(NS.SpecTag())
    if not tag or tag % 10 == 0 then return nil end
    local ok, id = pcall(info, tag % 10)
    if ok and type(id) == "number" and not (issecretvalue and issecretvalue(id)) then return id end
    return nil
end

local function BuildPage()
    local p = NewPage("debuffcounters", "Debuff counters",
        "Add your own debuffs: each counter shows how many enemies carry it, out of the enemies in combat with you (3/5).")
    local f = FormIn(p, "debuffcounters", nil, 10, 20, FORM_W)

    local msg = ""
    local function Say(text) msg = text or ""; UI.RefreshAll() end

    f:Note(function()
        return "Only YOUR debuffs on hostile units count: the game hides other players' auras in combat. Enemy nameplates must be on (the number counts enemies with a nameplate shown), and target dummies never count as in combat."
    end, 44)

    ----------------------------------------------------------------------
    -- Add a debuff
    ----------------------------------------------------------------------
    f:Section("Add a debuff")

    local function Added(id)
        for _, e in ipairs(List()) do
            for _, sid in ipairs(e.spellIDs or {}) do if sid == id then return true end end
        end
        return false
    end

    -- an entry (catalog row or bare spell) -> the debuff IDs and the engine's Add
    local function AddEntry(e, typedIDs)
        if not Can("Add") then Say("The counter engine is not loaded.") return end
        if #List() >= MAX_ENTRIES then Say("That is the most counters you can have (" .. MAX_ENTRIES .. ").") return end
        local Cat = NS.Catalog
        local ids = {}
        local okD, d = Try("debuff lookup", Cat.DebuffOf, e)
        if okD and type(d) == "table" and type(d.ids) == "table" and #d.ids > 0 then
            ids = d.ids
        else
            local okL, linked = Try("linked ids", Cat.LinkedAuraIDs, e)
            if okL and type(linked) == "table" and #linked > 0 then ids = linked elseif e.spellID then ids = { e.spellID } end
        end
        if typedIDs and #typedIDs > 0 then ids = typedIDs end      -- (typed IDs: all of them are one counter)
        if #ids == 0 then Say("Could not find a debuff ID for " .. tostring(e.name or "that spell") .. ".") return end
        local copy = {}
        for i, v in ipairs(ids) do copy[i] = v end
        local warn = ""
        local harmful = e.harmful == true or (e.spellID ~= nil and Cat.IsHarmful and Cat.IsHarmful(e.spellID))
        if not (harmful or (okD and type(d) == "table")) then
            warn = " It does not look like a debuff on enemies, so it may never count."
        end
        local ok, uid, why = Try("add", K().Add, copy, e.icon)
        if not ok then Say("Could not add it.") return end
        if type(uid) ~= "string" then Say(AddWhy(why)) return end
        Say(("Added \"%s\".%s%s"):format(tostring(e.name or SpellName(copy[1])), warn,
            InCombatLockdown() and " It applies after combat." or ""))
    end

    local results = {}
    local resultRows = {}
    local box
    local function PaintResults()
        for i, b in ipairs(resultRows) do
            local r = results[i]
            b:SetShown(r ~= nil)
            if r then
                local e = r.entry or r
                b.icon:SetTexture(e.icon or 134400)
                b.name:SetText(tostring(e.name or "?") .. ((e.harmful or (e.spellID and NS.Catalog.IsHarmful and NS.Catalog.IsHarmful(e.spellID))) and "  |cffff8080debuff|r" or ""))
            end
        end
    end
    local function Run()
        local text = box.eb:GetText() or ""
        if text:match("^%s*$") then results = {} PaintResults() return end
        if text:match("^[%d%s,]+$") then
            -- typed spell IDs
            local ids = S.ParseIDs(text)
            local first, good = nil, {}
            for _, id in ipairs(ids) do
                local e = NS.Catalog.FromSpell(id)
                if e then first = first or e; good[#good + 1] = id else Say("Unknown spell ID " .. id .. ".") end
            end
            if first then
                AddEntry(first, good)           -- one counter with all the typed IDs
                box.eb:SetText("")
            end
            results = {} PaintResults()
            return
        end
        local found = NS.Catalog.Search(text, function(e) return e.spellID ~= nil and Added(e.spellID) end)
        -- one row per spell: the Manager lists a spell once per category (cooldown, tracked bar...). Of two rows for the
        -- same spell the one that is a debuff (harmful, or DebuffOf gives ids) is kept, in the first row's place.
        local function Resolves(row)
            local e = row.entry or row
            if e.harmful == true then return true end
            local okD, d = Try("debuff lookup", NS.Catalog.DebuffOf, e)
            return okD and type(d) == "table" and type(d.ids) == "table" and #d.ids > 0
        end
        results = {}
        local at, good = {}, {}
        for _, row in ipairs(found or {}) do
            local e = row.entry or row
            -- keyed by name: the same debuff can have different IDs in different categories (Doom: 603 / 460551 / 460553)
            local key
            if type(e.name) == "string" and not (issecretvalue and issecretvalue(e.name)) and e.name:match("%S") then
                key = (e.name:lower():gsub("^%s+", ""):gsub("%s+$", ""))
            elseif e.spellID then
                key = "id:" .. e.spellID
            end
            local i = key and at[key]
            if not i then
                if #results < RESULT_ROWS then          -- (later rows still checked: they may be a better copy of a kept one)
                    results[#results + 1] = row
                    if key then at[key] = #results end
                end
            elseif not good[i] then
                if good[i] == nil then good[i] = Resolves(results[i]) end
                if not good[i] and Resolves(row) then results[i], good[i] = row, true end
            end
        end
        PaintResults()
        if #results == 0 then Say("No match in your Cooldown Manager. Type a spell ID to add any spell.") end
    end

    f:Block(34 + RESULT_ROWS * RESULT_H + 6, function(fr, w)
        box = UI.Field(fr, w - 90, 28)
        box:SetPoint("TOPLEFT")
        box.outline(C.accent)
        UI.SetFont(box.eb, 14)
        box.eb:SetPoint("TOPLEFT", 8, 0)
        box.eb:SetMaxLetters(60)
        box.eb:SetScript("OnEnterPressed", function(e) e:ClearFocus(); Run() end)
        box.eb:SetScript("OnEscapePressed", function(e) e:SetText(""); e:ClearFocus(); results = {} PaintResults() end)
        local hint = UI.Text(fr, "Type a debuff's name, or spell IDs (several = one counter), then press Enter", 12, C.faint)
        hint:SetPoint("LEFT", box, "LEFT", 10, 0)
        box.eb:HookScript("OnTextChanged", function(e) hint:SetShown((e:GetText() or "") == "") end)
        local go = UI.Button(fr, "Add", 80, 28, Run, "accent")
        go:SetPoint("TOPLEFT", box, "TOPRIGHT", 8, 0)
        UI.refreshers[#UI.refreshers + 1] = function()
            if fr:IsVisible() then go:Enable(#List() < MAX_ENTRIES) end
        end
        for i = 1, RESULT_ROWS do
            local b = CreateFrame("Button", nil, fr)
            b:SetSize(w, RESULT_H)
            b:SetPoint("TOPLEFT", 0, -34 - (i - 1) * RESULT_H)
            b.icon = b:CreateTexture(nil, "ARTWORK")
            b.icon:SetSize(RESULT_H - 4, RESULT_H - 4)
            b.icon:SetPoint("LEFT", 4, 0)
            b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
            b.name = UI.Text(b, "", 12, C.text)
            b.name:SetPoint("LEFT", b.icon, "RIGHT", 8, 0)
            local hl = b:CreateTexture(nil, "BACKGROUND")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.06)
            hl:Hide()
            b:SetScript("OnEnter", function() hl:Show() end)
            b:SetScript("OnLeave", function() hl:Hide() end)
            b:SetScript("OnClick", function()
                local r = results[i]
                if not r then return end
                results = {}
                PaintResults()
                box.eb:SetText("")
                AddEntry(r.entry or r)
            end)
            b:Hide()
            resultRows[i] = b
        end
    end)

    f:Note(function() return msg end, 20)

    -- the spec's suggested debuff (NS.DEBUFF_COUNT, keyed by spec id)
    local function Suggestion()
        local id = SpecID()
        local s = id and NS.DEBUFF_COUNT and NS.DEBUFF_COUNT[id]
        if type(s) == "table" and type(s.spellIDs) == "table" and s.spellIDs[1] then return s end
    end
    f:Row("Suggested for this spec", function(cell)
        local b = UI.Button(cell, "", 220, 22, function()
            local s = Suggestion()
            if s and Can("Add") and #List() < MAX_ENTRIES and not Added(s.spellIDs[1]) then
                local copy = {}
                for i, v in ipairs(s.spellIDs) do copy[i] = v end
                local ok, uid, why = Try("suggestion", K().Add, copy, s.icon)
                if not ok then Say("Could not add it.")
                elseif type(uid) ~= "string" then Say(AddWhy(why))
                else Say(("Added \"%s\".%s"):format(SpellName(copy[1]), InCombatLockdown() and " It applies after combat." or "")) end
            end
        end)
        function b:Refresh()
            local s = Suggestion()
            if not s then self:SetLabel("None for this spec") return end
            self:SetLabel((Added(s.spellIDs[1]) and "Already added: " or "Add ") .. SpellName(s.spellIDs[1]))
        end
        return b
    end, function()
        local s = Suggestion()
        return s ~= nil and Can("Add") and not Added(s.spellIDs[1]) and #List() < MAX_ENTRIES
    end, nil, { help = "Doom is suggested for Demonology. It adds the same counter you could add by typing Doom above." })

    ----------------------------------------------------------------------
    -- Settings
    ----------------------------------------------------------------------
    f:Section("Settings")
    f:Row("Enemies counted", Slider(10, 20, 1,
        function() local k = K(); return k and type(k.Cap) == "function" and k.Cap() or 20 end,
        function(v) if Can("SetCap") then Try("cap", K().SetCap, v) end end),
        function() return Can("SetCap") end, nil,
        { default = 20, help = "How many enemy nameplates are counted. Fewer is cheaper in big pulls; the top number then reads N+ (for example 12+)." })
    f:Row("Font for all counters", function(cell)
        return UI.Dropdown(cell, 170, FontItems("Default font"),
            function()
                local v = Can("Font") and K().Font()
                return type(v) == "string" and v or ""
            end,
            function(v)
                if not Can("SetAllFont") then return end
                local ok, done, why = Try("font for all", K().SetAllFont, v ~= "" and v or nil)
                if ok and done == false then NS.Error("options", "Debuff counters font for all: " .. tostring(why)) end
            end)
    end, function() return Can("SetAllFont") end, nil,
        { help = "The font of every counter's text. A counter can have its own font below; \"Same as all counters\" follows this one." })
    f:Row("Move counters", function(cell)
        return UI.Button(cell, "Unlock", 120, 22, function()
            if InCombatLockdown() then NS.Print("Groups can't be unlocked in combat.") return end
            if NS.Display and NS.Display.SetLocked then NS.Display.SetLocked(false) end
        end)
    end, nil, nil, { help = "Opens unlock mode: drag each counter where you want it." })
    f:Note(function()
        if InCombatLockdown() then return "In combat: changes here apply after combat." end
        return ""
    end, 20)
    f:Note(function()
        if #List() > SOFT_LIMIT then
            return "|cffffd100More than " .. SOFT_LIMIT .. " counters costs more CPU in big pulls (each one watches every nameplate).|r"
        end
        return ""
    end, 20)
    f:Note(function()
        if rawget(_G, "EllesmereUI") then return "New counters appear in EllesmereUI's unlock mode after /reload." end
        return ""
    end, 20)

    ----------------------------------------------------------------------
    -- Your counters (last on the page: unused rows leave the space at the bottom empty)
    ----------------------------------------------------------------------
    f:Section("Your counters")
    f:Note(function()
        if #List() == 0 then return "None yet for this spec. Add one above." end
        return ""
    end, 20)
    local rows = {}
    f:Block(MAX_ENTRIES * ROW_H, function(fr, w)
        local function At(i) return List()[i] end
        local function Set(i, key, v)
            local e = At(i)
            if e and Can("SetField") then
                local ok, done, why = Try("set " .. key, K().SetField, e.uid, key, v)
                if ok and done == false then NS.Error("options", "Debuff counters set " .. key .. ": " .. tostring(why)) end
            end
        end
        local sLo, sHi = Range("iconSize", 16, 96)
        local nLo, nHi = Range("numberSize", 8, 48)
        local oLo, oHi = TextOffsetRange()
        for i = 1, MAX_ENTRIES do
            local r = CreateFrame("Frame", nil, fr)
            r:SetSize(w, ROW_H - 4)
            r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
            local bg = r:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetColorTexture(unpack(C.card))
            r.icon = r:CreateTexture(nil, "ARTWORK")
            r.icon:SetSize(24, 24)
            r.icon:SetPoint("TOPLEFT", 6, -4)
            r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
            r.name = UI.Text(r, "", 13, C.text)
            r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
            r.name:SetWidth(170)
            r.name:SetWordWrap(false)
            r.name:SetMaxLines(1)
            r.tip = CreateFrame("Frame", nil, r)
            r.tip:SetAllPoints(r.name)
            r.tip:EnableMouse(true)
            r.tip:SetScript("OnEnter", function(self)
                local e = At(i)
                if not e then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(EntryName(e), 1, 1, 1, 1)
                GameTooltip:AddLine("Spell IDs: " .. table.concat(e.spellIDs or {}, ", "), 0.8, 0.8, 0.8, true)
                GameTooltip:Show()
            end)
            r.tip:SetScript("OnLeave", function() GameTooltip:Hide() end)
            r.on = UI.Toggle(r, function() local e = At(i); return e ~= nil and e.enabled ~= false end,
                function(v) Set(i, "enabled", v and true or false) end)
            r.on:SetPoint("TOPLEFT", 214, -8)
            local function Btn(text, x, wd, fn, style)
                local b = UI.Button(r, text, wd, 22, fn, style)
                b:SetPoint("TOPLEFT", x, -6)
                return b
            end
            r.up = Btn("Up", 262, 38, function() local e = At(i); if e and Can("Move") then Try("move up", K().Move, e.uid, -1) end end)
            r.down = Btn("Down", 304, 48, function() local e = At(i); if e and Can("Move") then Try("move down", K().Move, e.uid, 1) end end)
            r.reset = Btn("Reset position", 356, 100, function() Set(i, "pos", nil) end)
            r.remove = Btn("Remove", 460, 70, function()
                local e = At(i)
                if not (e and Can("Remove")) then return end
                UI.Confirm("Remove counter", "Remove the counter for " .. EntryName(e) .. "?", function()
                    Try("remove", K().Remove, e.uid)
                    UI.RefreshAll()
                end, "Remove", true)
            end, "danger")
            local lab1 = UI.Text(r, "Icon size", 12, C.dim)
            lab1:SetPoint("TOPLEFT", 36, -36)
            r.s1 = UI.Slider(r, sLo, sHi, 1, function() local e = At(i); return e and e.iconSize or Default("iconSize", 36) end,
                function(v) Set(i, "iconSize", v) end, 110)
            r.s1:SetPoint("TOPLEFT", 100, -34)
            local lab2 = UI.Text(r, "Text size", 12, C.dim)
            lab2:SetPoint("TOPLEFT", 300, -36)
            r.s2 = UI.Slider(r, nLo, nHi, 1, function() local e = At(i); return e and e.numberSize or Default("numberSize", 18) end,
                function(v) Set(i, "numberSize", v) end, 110)
            r.s2:SetPoint("TOPLEFT", 376, -34)
            -- the text's font and place (T-844): saved per counter through K.SetField; nil = the default
            local lab3 = UI.Text(r, "Font", 12, C.dim)
            lab3:SetPoint("TOPLEFT", 36, -66)
            r.font = UI.Dropdown(r, 170, FontItems("Same as all counters"),
                function() local e = At(i); return e and e.font or "" end,
                function(v) if v == "" then Set(i, "font", nil) else Set(i, "font", v) end end)
            r.font:SetPoint("TOPLEFT", 100, -63)
            local lab4 = UI.Text(r, "Text position", 12, C.dim)
            lab4:SetPoint("TOPLEFT", 300, -66)
            r.anchor = UI.Dropdown(r, 110, AnchorItems,
                function() local e = At(i); return e and e.textAnchor or DefaultAnchor() end,
                function(v) Set(i, "textAnchor", v) end)
            r.anchor:SetPoint("TOPLEFT", 376, -63)
            local lab5 = UI.Text(r, "Text X", 12, C.dim)
            lab5:SetPoint("TOPLEFT", 36, -96)
            r.tx = UI.Slider(r, oLo, oHi, 1, function() local e = At(i); return e and e.textX or 0 end,
                function(v) Set(i, "textX", v) end, 110)
            r.tx:SetPoint("TOPLEFT", 100, -94)
            local lab6 = UI.Text(r, "Text Y", 12, C.dim)
            lab6:SetPoint("TOPLEFT", 300, -96)
            r.ty = UI.Slider(r, oLo, oHi, 1, function() local e = At(i); return e and e.textY or 0 end,
                function(v) Set(i, "textY", v) end, 110)
            r.ty:SetPoint("TOPLEFT", 376, -94)
            r.resetText = Btn("Reset text", 536, 80, function()      -- (top line, after Remove: the Text Y value box is below it)
                for _, key in ipairs({ "font", "textAnchor", "textX", "textY" }) do Set(i, key, nil) end
            end)
            -- (T-854) show the count on a bar or icon that already tracks this debuff, instead of an icon of its own
            r.showLab = UI.Text(r, "Show on", 12, C.dim)
            r.showLab:SetPoint("TOPLEFT", 36, -126)
            r.show = UI.Dropdown(r, 330, function() return ShowItems(At(i)) end,
                function() return ShowValue(At(i)) end,
                function(v)
                    if v == "" then Set(i, "attach", nil)
                    elseif v ~= "notfound" and v ~= "current" then
                        local gid, spell = v:match("^(.-)|(%d+)$")
                        if gid and spell then Set(i, "attach", { gid = gid, spell = tonumber(spell) }) end
                    end
                end)
            r.show:SetPoint("TOPLEFT", 100, -123)
            r.showNote = UI.Text(r, "", 12, C.dim)
            r.showNote:SetPoint("TOPLEFT", 440, -126)
            r:Hide()
            rows[i] = r
        end
    end)
    UI.refreshers[#UI.refreshers + 1] = function()
        local list = List()
        for i, r in ipairs(rows) do
            local e = list[i]
            r:SetShown(e ~= nil)
            if e then
                r.icon:SetTexture(EntryIcon(e))
                r.name:SetText(EntryName(e))
                r.on:Refresh()
                r.s1:Refresh()
                r.s2:Refresh()
                r.font:Refresh()
                r.anchor:Refresh()
                r.tx:Refresh()
                r.ty:Refresh()
                local items = ShowItems(e)
                r.showLab:SetShown(#items > 1)
                r.show:SetShown(#items > 1)
                if #items > 1 then r.show:Refresh() end
                local onBar = AttachedOnBar(e)
                r.s1:Enable(not onBar)
                r.showNote:SetText(onBar and "Icon size is not used while shown on a bar." or "")
                r.up:Enable(i > 1)
                r.down:Enable(i < #list)
            end
        end
    end
    f:Finish()
end

S.pageBuilders.debuffcounters = BuildPage
if S.PAGE_RANK then S.PAGE_RANK.debuffcounters = 9.5 end       -- (the search lists it right after General)
