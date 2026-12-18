-- Options/HomePage: the Home page of the /ncdm window (T-698): a hello banner, shortcuts, the main switches and a little help.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\Sidebar.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat (the buttons are out of combat only),
--   read secret values, or do per-frame work.
-- Registers its builder in S.pageBuilders.home; Build copies it into the window's builders. Every switch is the setter an existing page uses.
local _, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W
local Spec, Icon, NewPage, FormIn, Toggle = S.Spec, S.Icon, S.NewPage, S.FormIn, S.Toggle

-- "|cffRRGGBB" for the player's class colour (white when unknown)
local function ClassHex()
    local _, class = UnitClass("player")
    local col = class and C_ClassColor and C_ClassColor.GetClassColor(class)
    return col and ("|c" .. col:GenerateHexColor()) or "|cffffffff"
end

-- the spec being edited, with its icon: "|T..|t Name"
local function SpecText()
    local tag = Spec()
    for _, s in ipairs(NS.SpecList()) do
        if s.tag == tag then return (s.icon and (Icon(s.icon, 14) .. " ") or "") .. s.name end
    end
    return NS.SpecName(tag) or "?"
end

local function OutOfCombat(fn)
    return function()
        if InCombatLockdown() then return end
        fn()
    end
end

local function BuildHomePage()
    local p = NewPage("home", "Home", "A quick start: shortcuts, the main switches and a little help.")
    local f = FormIn(p, "home", nil, 10, 20, FORM_W)

    -- 1. banner
    f:Block(46, function(fr)
        UI.Tex(fr, "BACKGROUND", C.card):SetAllPoints()
        UI.Outline(fr, { 1, 1, 1, 0.045 })
        local bar = UI.Tex(fr, "ARTWORK", C.accent)
        bar:SetPoint("TOPLEFT")
        bar:SetPoint("BOTTOMLEFT")
        bar:SetWidth(3)
        local fs = UI.Text(fr, "", 16, C.text)
        fs:SetPoint("LEFT", 18, 0)
        fs:SetPoint("RIGHT", -12, 0)
        UI.refreshers[#UI.refreshers + 1] = function()
            if not fr:IsVisible() then return end
            local name = UnitName("player")
            fs:SetText(("Hello, %s%s|r   |cff808080·|r   Profile: %s   |cff808080·|r   %s"):format(
                ClassHex(), type(name) == "string" and name or "?", NS.ProfileName() or "?", SpecText()))
        end
    end)

    -- 2. shortcuts: the same calls as the sidebar's items (Sidebar.lua)
    f:Section("Shortcuts")
    f:Buttons({
        { "Move groups", OutOfCombat(function() NS.Display.SetLocked(false) end), nil, 150 },
        { "Add aura", function() O.ShowPage("add") end, nil, 150 },
        { "New group", OutOfCombat(function()
            local gid = NS.NewGroup(Spec(), "bars", S.CurrentGroup())
            if gid then O.SelectGroup(gid) end
        end), nil, 150 },
        { "Setup guide", OutOfCombat(function() NS.OpenWelcome() end), nil, 150 },
    })
    f:Buttons({
        { "Profiles", function() O.ShowPage("profiles") end, nil, 150 },
        { "What's new", function() O.ShowPage("news") end, function() return S.pageBuilders.news ~= nil end, 150 },
        -- (the same reload call as the header's Reload pill, Window.lua)
        { "Reload the UI", OutOfCombat(function() C_UI.Reload() end), nil, 150 },
    })

    -- 3. switches (each row is the setter of the page that owns the setting)
    f:Section("Switches")
    f:Row("Hide Blizzard's tracked bars", Toggle(function() return NS.db.hideBlizzard == true end,
        function(v) NS.Set(NS.db, "hideBlizzard", v, "blizz") end), nil, nil,
        { help = "Hides the Cooldown Manager's own Tracked Bars (opacity 0) so only yours show. They stay where they are." })
    f:Row("Power bar", Toggle(function() return NS.db.resources.power.enabled == true end,
        function(v) NS.Set(NS.db.resources.power, "enabled", v, "res") end), nil, nil,
        { help = "Your mana, rage, energy... as a bar. Its look is on the Resources page." })
    f:Row("Class resource bar", Toggle(function() return NS.db.resources.class.enabled == true end,
        function(v) NS.Set(NS.db.resources.class, "enabled", v, "res") end), nil, nil,
        { help = "Combo points, holy power, runes... as segments. Its look is on the Resources page." })
    f:Row("Cast bar", Toggle(function() return NS.db.castbars.cast.enabled == true end,
        function(v) NS.Set(NS.db.castbars.cast, "enabled", v, "cast") end), nil, nil,
        { help = "Your own cast bar. While it is on, the game's cast bar is hidden. More on the Cast bars page." })
    f:Row("Minimap button", Toggle(function() return not NS.acct.minimap.hide end,
        function(v) if NS.Launcher then NS.Launcher.SetShown(v) end end), function() return NS.Launcher ~= nil end, nil,
        { help = "The small button on the minimap that opens this window." })

    -- (T-725) the update notice: the chat line stays, this only stops What's new opening by itself (optUI.newsAuto, nil = on)
    f:Row("Show What's new after an update", Toggle(function() return (NS.acct.optUI or {}).newsAuto ~= false end,
        function(v)
            if type(NS.acct.optUI) ~= "table" then NS.Set(NS.acct, "optUI", {}, "none") end
            NS.Set(NS.acct.optUI, "newsAuto", v == true, "none")
        end), nil, nil,
        { help = "After the addon updates, opens this window on What's new once. The chat line about the update is shown either way." })

    -- 4. help
    f:Section("Help")
    f:Note(function() return "Type /ncdm to open this window, /ncdm welcome for the setup guide, /ncdm unlock to move your groups." end, 20)
    f:Note(function() return "The setup guide builds a first set of groups and a look for a spec: use \"Setup guide\" above." end, 20)
    f:Note(function() return "Found a problem? Press \"Debug report\": it lists recent errors in the chat. Send them with a few words." end, 20)
    f:Buttons({
        { "Debug report", OutOfCombat(function()
            if NS.EnsureDiag() then NS.Debug() end
        end), nil, 150 },
    })
    f:Finish()
end

S.pageBuilders.home = BuildHomePage
if S.PAGE_RANK then S.PAGE_RANK.home = 0 end       -- (the search ranks Home first)
