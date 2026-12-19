-- Launcher: the ways to reach the options window quickly.
-- Owner: Stylist (UI). Load: core, after UI\Layouts.lua.
-- Must not: call protected API, or do in combat anything /ncdm does not do (see below).
--   * a round button on the Minimap ring (left-click: options, right-click:
--     unlock mode, drag: move it round the ring)
--   * an entry in the minimap's addon drop-down (AddonCompartmentFrame:RegisterAddon)
--   * a "NairodCDM" page in Settings > AddOns (a canvas category)
--   * (T-725) after an update: at PLAYER_LOGIN, when the .toc version's number part (without a "-<sha>" suffix) is NEWS_FOR (the version with a news entry; the release
--     step bumps it) and optUI.lastSeen differs: one chat line, then What's new opens once (NS.OpenOptions("news"), out of combat,
--     never over the guide, the spec prompt or a game window), unless optUI.newsAuto == false (the line stays). A new player (no
--     lastSeen, empty profile) gets lastSeen set quietly. /ncdm whatsnew tries the flow out (wraps the core's slash handler).
-- Blizzard API only. Nothing here is protected: every action is also what the
-- /ncdm command does, and in combat it does what /ncdm does (or nothing).
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Layouts.lua") end    -- (T-505) per-file load mark

local L = {}
NS.Launcher = L

-- the Blizzard icon of the button, the compartment entry and the Settings page
local ICON = "Interface\\Icons\\Spell_Nature_TimeStop"
local DEFAULT_ANGLE = 225

local button

local function Cfg()
    local m = NS.acct and NS.acct.minimap
    if type(m) ~= "table" then return { hide = false, angle = DEFAULT_ANGLE } end
    return m
end

-- ---------------------------------------------------------------------------
-- actions (the same for the button, the compartment and the Settings page)
-- ---------------------------------------------------------------------------

-- left-click: exactly /ncdm (opens or closes the window; in combat it opens
-- when combat ends)
function L.ToggleOptions()
    SlashCmdList.NAIRODCDM("")
end

-- right-click: unlock mode on / off. Out of combat only; in combat nothing.
function L.ToggleUnlock()
    if InCombatLockdown() then return end
    if not (NS.Display and NS.Display.SetLocked and NS.db) then return end
    NS.Display.SetLocked(not NS.db.locked)
end

-- the Settings page's button: close the Blizzard Settings window (the way
-- Blizzard does: SettingsPanel:Close), then open our window. Our window and the
-- welcome code treat an open Settings window as in the way, so we open ours
-- on the next frame, once it is really closed.
function L.OpenFromSettings()
    if InCombatLockdown() then
        -- the Settings window stays; the options open when combat ends
        NS.openAfterCombat = true
        NS.Print("the options open when combat ends.")
        return
    end
    if SettingsPanel and SettingsPanel:IsShown() then
        local skipTransitionBackToOpeningPanel = true
        SettingsPanel:Close(skipTransitionBackToOpeningPanel)
        if SettingsPanel:IsShown() then return end   -- Blizzard asked about unapplied settings first
    end
    C_Timer.After(0, function()
        if InCombatLockdown() then
            NS.openAfterCombat = true
            return
        end
        if not (SettingsPanel and SettingsPanel:IsShown()) then NS.OpenOptions() end
    end)
end

-- ---------------------------------------------------------------------------
-- the minimap button
-- ---------------------------------------------------------------------------

local function Place()
    if not button then return end
    local rad = math.rad(Cfg().angle or DEFAULT_ANGLE)
    local r = Minimap:GetWidth() / 2 + 5
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(rad) * r, math.sin(rad) * r)
end

local function DragUpdate()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    if not (mx and cx) then return end
    local scale = Minimap:GetEffectiveScale()
    Cfg().angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360
    Place()
end

local function ShowTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(NS.TITLE)
    GameTooltip:AddLine("Left-click: open the options", 1, 1, 1)
    GameTooltip:AddLine("Right-click: unlock / lock the groups", 1, 1, 1)
    GameTooltip:AddLine("Drag: move this button", 1, 1, 1)
    GameTooltip:Show()
end

local function Build()
    if button then return button end
    local b = CreateFrame("Button", "NairodCDMMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICON)
    icon:SetSize(20, 20)
    icon:SetPoint("TOPLEFT", 7, -6)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then L.ToggleUnlock() else L.ToggleOptions() end
    end)
    b:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", DragUpdate)
    end)
    b:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        Place()
    end)
    b:SetScript("OnEnter", ShowTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    button = b
    Place()
    return b
end

-- show or hide the button from the saved setting
function L.Apply()
    local m = Cfg()
    if m.hide then
        if button then button:Hide() end
    else
        Build():Show()
        Place()
    end
    if L.check then L.check:SetChecked(not m.hide) end
end

-- the one entry point for the General page, the Settings page and /ncdm minimap
function L.SetShown(show)
    if not (NS.acct and type(NS.acct.minimap) == "table") then return end
    NS.acct.minimap.hide = not show
    L.Apply()
end

-- ---------------------------------------------------------------------------
-- Settings > AddOns page
-- ---------------------------------------------------------------------------

local function BuildSettingsPage()
    local panel = CreateFrame("Frame", "NairodCDMSettingsPanel")
    panel:SetSize(600, 300)

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(NS.TITLE)

    local version = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    version:SetPoint("LEFT", title, "RIGHT", 10, -2)
    version:SetText("Version " .. (C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?"))

    local about = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    about:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -14)
    about:SetWidth(560)
    about:SetJustifyH("LEFT")
    about:SetText("Copies the Cooldown Manager's Tracked Bars into your own styled bars and icons.")

    local open = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    open:SetSize(200, 26)
    open:SetPoint("TOPLEFT", about, "BOTTOMLEFT", 0, -18)
    open:SetText("Open NairodCDM options")
    open:SetScript("OnClick", L.OpenFromSettings)

    local check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", open, "BOTTOMLEFT", -4, -14)
    check.text:SetText("Show minimap button")
    check:SetScript("OnClick", function(self) L.SetShown(self:GetChecked() and true or false) end)
    L.check = check
    panel:SetScript("OnShow", function() check:SetChecked(not Cfg().hide) end)

    local category = Settings.RegisterCanvasLayoutCategory(panel, "NairodCDM")
    Settings.RegisterAddOnCategory(category)
    L.category = category
end

-- ---------------------------------------------------------------------------
-- after an update (T-725, plan T-689 §2.4, decisions 4 and 5): one chat line, then What's new opens once
-- ---------------------------------------------------------------------------

-- The version whose news entry is shipped (UI/Options/NewsData.lua). The core cannot read that file (it is in the options part),
-- so the release step (N3) bumps this line together with the new entry. Nothing is said for any other version.
local NEWS_FOR = "0.2.1.0"

local function Version()
    local v = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version")
    return type(v) == "string" and v or nil
end
-- test builds carry a "-<sha>" suffix ("0.2.1.0-f66b8ec", "0.2.1.0-f66b8ec-dirty"): the news is matched on the leading number
-- part only (any count of dot parts); "seen" (optUI.lastSeen) is the full string, as NewsPage.lua and Sidebar.lua compare it,
-- so a new test build shows the dot and the line again
local function BaseOf(v)
    local base = v and v:match("^([%d%.]+)")
    return base and (base:gsub("%.+$", "")) or v
end

local function OptUI() return NS.acct and type(NS.acct.optUI) == "table" and NS.acct.optUI or {} end

-- (the first write creates optUI; every write goes through NS.Set, as Sidebar.lua's OptSet)
local function SetLastSeen(v)
    if not NS.acct then return end
    if type(NS.acct.optUI) ~= "table" then NS.Set(NS.acct, "optUI", {}, "none") end
    if type(NS.acct.optUI) == "table" then NS.Set(NS.acct.optUI, "lastSeen", v, "none") end
end

-- a Blizzard window that closes our special windows when it opens (as Core.lua's own check, which is local to it)
local function GameWindowOpen()
    if type(GetUIPanel) == "function" then
        for _, area in ipairs({ "center", "fullscreen" }) do
            local ok, frame = pcall(GetUIPanel, area)
            if ok and frame then return true end
        end
    end
    for _, name in ipairs({ "GameMenuFrame", "SettingsPanel", "EditModeManagerFrame", "CooldownViewerSettings" }) do
        local f = _G[name]
        if type(f) == "table" and f.IsShown and f:IsShown() then return true end
    end
    return false
end

-- why the news window must not open now (nil = it may); the guide's readiness rules (NS.MaybeOpenWelcome), read only
local function InTheWay()
    if not NS.worldReady then return "world" end
    if InCombatLockdown() or NS.waitingForCombat then return "combat" end
    if not (NS.SpecReady and NS.SpecReady()) then return "spec" end
    if not (NS.Display and NS.Display.built) then return "bars" end
    if NS.optionsShown then return "options" end
    if NS.Unlock and NS.Unlock.active then return "unlock" end
    if NS.GuideActive and NS.GuideActive() then return "guide" end
    if NS.SetupPrompt and NS.SetupPrompt.OfferShown and NS.SetupPrompt.OfferShown() then return "prompt" end
    if GameWindowOpen() then return "window" end
    return nil
end

-- the open: a short C_Timer chain (no OnUpdate), at most 3 blocked looks; gives up at once while the guide is due (the news then
-- waits for the next login: lastSeen is not written, so the line and the open come back)
local function OpenNewsOnce(ver)
    local tries = 0
    local function Step()
        if NS.newsOpened or OptUI().lastSeen == ver then return end          -- opened already, or the page marked it seen
        if NS.WelcomeDue and NS.WelcomeDue() then return end
        if InTheWay() then
            tries = tries + 1
            if tries < 3 then C_Timer.After(4, Step) end
            return
        end
        NS.newsOpened = true
        local ok, err = pcall(NS.OpenOptions, "news")
        if not ok then NS.Error("news open", err) end
    end
    C_Timer.After(4, Step)
end

-- force: the test hook (/ncdm whatsnew): the same path with the news treated as matching and the version as not yet seen
local function NewsNotice(force)
    local ver = Version()
    if not (ver and NS.acct) then return end
    local seen = OptUI().lastSeen
    if not force then
        if seen == nil and NS.db and NS.ProfileIsEmpty(NS.db) then SetLastSeen(ver) return end   -- a new player: the guide's turn
        if seen == ver or BaseOf(ver) ~= NEWS_FOR then return end
    end
    if NS.newsNoticed and not force then return end                                              -- once a session
    NS.newsNoticed = true
    NS.newsOpened = nil
    print(NS.TITLE .. " updated to " .. ver .. ": type /ncdm to see what's new.")
    if OptUI().newsAuto ~= false then OpenNewsOnce(ver) end
end

-- /ncdm whatsnew: try the update flow without editing saved files (out of combat): forget "seen", run the login path again
function L.TestNews()
    if InCombatLockdown() then
        NS.Print("what's new can be tried out of combat only.")
        return
    end
    SetLastSeen(nil)
    NewsNotice(true)
end

-- the one sub-command added to the core's /ncdm handler (Core.lua is at its line limit): wrap it, everything else goes through
do
    local core = SlashCmdList.NAIRODCDM
    if type(core) == "function" then
        rawset(SlashCmdList, "NAIRODCDM", function(msg)
            if (msg or ""):lower():match("^%s*(.-)%s*$") == "whatsnew" then return L.TestNews() end
            return core(msg)
        end)
    end
end

-- ---------------------------------------------------------------------------
-- start
-- ---------------------------------------------------------------------------

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    local ok, err = pcall(function()
        L.Apply()
        if AddonCompartmentFrame and AddonCompartmentFrame.RegisterAddon then
            AddonCompartmentFrame:RegisterAddon({
                text = NS.TITLE,
                icon = ICON,
                notCheckable = true,
                func = function(_, inputData)
                    if inputData and inputData.buttonName == "RightButton" then L.ToggleUnlock() else L.ToggleOptions() end
                end,
                funcOnEnter = function(btn)
                    ShowTooltip(btn)
                end,
                funcOnLeave = function() GameTooltip:Hide() end,
            })
        end
        if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
            BuildSettingsPage()
        end
    end)
    if not ok then NS.Error("launcher", err) end
    local okN, errN = pcall(NewsNotice, false)
    if not okN then NS.Error("news notice", errN) end
end)
-- (T-505) the last core file (Debug/Probe.lua is the diagnostics part, loaded on demand)
if NS.LoadMark then NS.LoadMark("loaded: Launcher.lua (core files end)") end
