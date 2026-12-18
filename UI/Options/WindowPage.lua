-- Options/WindowPage: the "This window" page of the /ncdm window (T-699, plan T-689 step W1): accent colour, window font,
-- window scale, the sidebar's start state, and (only while EllesmereUI is loaded) the follow-EllesmereUI choices.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\GeneralPage.lua, before UI\Options\Sidebar.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, read EllesmereUI code.
-- Saved (account): uiAccent, uiFont, optScale (as before, moved from GeneralPage) and optUI = { sideFolded, fold,
-- accentFrom = "ncdm"|"eui", fontFrom = "ncdm"|"eui", euiSkin }. Missing optUI fields = default; read (NS.acct.optUI or {}).x.
-- sideFolded is only saved here (a later step of the window uses it); accentFrom / fontFrom are applied by KitCore (E2 / E4),
-- euiSkin by the bridge, UIKit.lua and Window.lua (E6, after a /reload).
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI

local FORM_W = S.FORM_W
local SCALE_MIN, SCALE_MAX, SCALE_STEP = S.SCALE_MIN, S.SCALE_MAX, S.SCALE_STEP
local NewPage, FormIn = S.NewPage, S.FormIn
local Toggle, Slider, Drop = S.Toggle, S.Slider, S.Drop

-- the search index orders this page after General and the Style designer (EnsureAllPages builds every ranked page)
S.PAGE_RANK.window = 11

local function Opt() return NS.acct and NS.acct.optUI or {} end

-- the first write creates optUI; every write goes through NS.Set (as Sidebar.lua's OptSet)
local function OptSet(key, value)
    if not NS.acct then return end
    local ui = NS.acct.optUI
    if type(ui) ~= "table" then
        NS.Set(NS.acct, "optUI", {}, "none")
        ui = NS.acct.optUI
    end
    if type(ui) == "table" then NS.Set(ui, key, value, "none") end
end

local function EuiLoaded()
    return NS.EUI ~= nil and NS.EUI.present == true         -- (T-708) the bridge's answer, UI\EllesmereBridge.lua
end

-- (T-673) the one accent colour of every window of the addon: a bar per palette, your class colour, or a colour
-- of your own. Saved account-wide (NS.acct.uiAccent: nil = Ice); the Kit recolours what is on screen at once.
-- (moved unchanged from GeneralPage's "This window" section, T-699)
local function AccentRow(cell)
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
end

local function BuildWindowPage()
    local p = NewPage("window", "This window", "The look and size of this window, and how it starts.")
    local f = FormIn(p, "window", nil, 10, 20, FORM_W)
    f:Section("Look")
    f:Row("Accent colour", AccentRow, nil, nil, { alias = "color colour theme" })
    f:Row("Window font", function(cell)
        return UI.MediaPicker(cell, 220, "font", function() return NS.acct.uiFont or NS.Media.UI_FONT_DEFAULT end,
            function(v) NS.Set(NS.acct, "uiFont", v, "media"); O.fontChanged = true end)
    end, nil, nil, { reload = true })
    f:Row("Window scale", Slider(SCALE_MIN, SCALE_MAX, SCALE_STEP, function() return S.win and S.win:GetScale() or NS.acct.optScale or 1 end,
        function(v) O.SetScale(v) end), nil, nil, { alias = "size zoom" })
    f:Note(function()
        return O.fontChanged and "|cffffd100The new window font shows after a /reload.|r"
            or "Bar fonts and textures are set per group. Add your own in the addon's Media folder (see Media\\README.txt)."
    end, 26)

    f:Section("Sidebar")
    f:Row("Start with the sidebar folded", Toggle(function() return Opt().sideFolded == true end,
        function(v) OptSet("sideFolded", v == true) end), nil, nil,
        { help = "Opens this window with the sidebar folded to its icons. Saved for now: a later version of the window uses it." })
    f:Row("Reset folded sidebar areas", function(cell)
        return UI.Button(cell, "Reset", 80, 22, function()
            local ui = NS.acct and NS.acct.optUI
            if type(ui) == "table" and ui.fold ~= nil then NS.Set(ui, "fold", nil, "none") end
            UI.RefreshAll()
        end)
    end, nil, nil, { help = "Opens every area of the sidebar again." })

    -- (plan D2 / D3 / D4) only while EllesmereUI is loaded; the bridge tasks E2 / E4 / E6 read these choices
    if EuiLoaded() then
        f:Section("EllesmereUI")
        f:Row("Accent source", Drop(function() return { { "Our colour", "ncdm" }, { "Follow EllesmereUI", "eui" } } end,
            function() return Opt().accentFrom == "eui" and "eui" or "ncdm" end,
            function(v)
                OptSet("accentFrom", v == "eui" and "eui" or "ncdm")
                NS.Kit.ApplyAccent()            -- (T-707) the windows take the chosen accent at once
                UI.RefreshAll()
            end, 170), nil, nil,
            { help = "Our colour: the accent picked above. Follow EllesmereUI: its accent colour, and it changes with it." })
        f:Row("Font source", Drop(function() return { { "Our font", "ncdm" }, { "Follow EllesmereUI", "eui" } } end,
            function() return Opt().fontFrom == "eui" and "eui" or "ncdm" end,
            function(v) OptSet("fontFrom", v == "eui" and "eui" or "ncdm") end, 170), nil, nil,
            { reload = true, help = "Our font: the window font picked above. Follow EllesmereUI: its font (shows after a /reload)." })
        f:Row("Let EllesmereUI repaint this window", Toggle(function() return Opt().euiSkin == true end,
            function(v) OptSet("euiSkin", v == true) end), nil, nil,
            { reload = true, help = "EllesmereUI draws this window's frame, buttons, inputs and scroll bars in its own style. Applies after a"
                .. " /reload, and only while EllesmereUI's skinning for NairodCDM is on in its options." })
    end
    f:Finish()
end

S.pageBuilders.window = BuildWindowPage
