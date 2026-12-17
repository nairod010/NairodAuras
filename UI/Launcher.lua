-- Launcher: the ways to reach the options window quickly.
-- Owner: Stylist (UI). Load: core, after UI\Layouts.lua.
-- Must not: call protected API, or do in combat anything /ncdm does not do (see below).
--   * a round button on the Minimap ring (left-click: options, right-click:
--     unlock mode, drag: move it round the ring)
--   * an entry in the minimap's addon drop-down (AddonCompartmentFrame:RegisterAddon)
--   * a "NairodCDM" page in Settings > AddOns (a canvas category)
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
end)
-- (T-505) the last core file (Debug/Probe.lua is the diagnostics part, loaded on demand)
if NS.LoadMark then NS.LoadMark("loaded: Launcher.lua (core files end)") end
