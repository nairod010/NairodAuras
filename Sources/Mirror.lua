-- Mirror: what we do to Blizzard's own Cooldown Manager (hide its Tracked Bars viewer, its on / off and settings).
-- Owner: Tracker (Sources/). Load: core, after Sources\Catalog.lua.
-- Must not: Hide() or SetParent a Blizzard frame (alpha 0 only), read the viewer's values, act in combat, replace functions.
-- Mirror: what we do to Blizzard's own Cooldown Manager. (T-174: it no longer copies
-- the Tracked Bars into our bars; every bar reads its aura through Auras.lua or
-- the Blizzard aura container.) What is left:
--   * hiding Blizzard's Tracked Bars viewer at opacity 0 (ApplyHide, WantHidden;
--     a hidden frame would stop updating, and Edit Mode shows it again),
--   * whether the Cooldown Manager is on, turning it off, opening its settings and
--     the Advanced options checkbox (for the welcome window and the options).
-- Nothing here reads a value from the viewer's frames; only its alpha is touched,
-- through hooksecurefunc on SetAlpha.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Catalog.lua") end    -- (T-505) per-file load mark

local Mx = {}
NS.Mirror = Mx

local C = NS.Catalog
local issecret = issecretvalue or function() return false end

Mx.VIEWER = "BuffBarCooldownViewer"

-- Blizzard's Tracked Bars at opacity 0 (hidden frames would stop updating).
-- Edit Mode shows them again so they can still be arranged.
local function InEditMode()
    return EditModeManagerFrame ~= nil and EditModeManagerFrame:IsShown() == true
end

-- Whether Blizzard's bars should be hidden now: the setting is on AND this spec
-- has a group to replace them (a new player has none, and would be left with
-- nothing). While the spec isn't known yet the groups are not asked for (that
-- would create a phantom "spec 0", see D.Rebuild): the setting alone decides.
function Mx.WantHidden()
    if not NS.db or not NS.db.hideBlizzard then return false end
    -- (T-710) EllesmereUI's Cooldown Manager may draw the viewer's own items on its bars: our alpha 0 would blank
    -- them. NS.EUI (UI/EllesmereBridge.lua) loads later: read at call time only, under pcall.
    if NS.db.trackedBy == "eui" and NS.EUI and NS.EUI.cdmActive then
        local ok, active = pcall(NS.EUI.cdmActive)
        if not ok then NS.Error("hide blizzard eui check", active)
        elseif active then return false end
    end
    if not NS.SpecReady() then return true end
    local ok, ids = pcall(NS.GroupIDs)
    if not ok then NS.Error("hide blizzard group ids", ids) end    -- (T-638)
    if not ok or type(ids) ~= "table" then return true end
    return #ids > 0
end

-- the viewer's SetAlpha hook: keeps the game's own alpha (when plain) and puts 0 back while hidden
function Mx.OnViewerAlpha(self, alpha)
    if Mx.writing then return end
    if not issecret(alpha) then Mx.ownAlpha = alpha end
    if Mx.hidden and not InEditMode() then
        Mx.writing = true
        self:SetAlpha(0)
        Mx.writing = false
    end
end

-- Writes the alpha of the viewer (the first call hooks its SetAlpha so the game's
-- own writes are put back to 0 while hidden). Called when the setting, the groups
-- or Edit Mode change, and after combat: it is cheap to repeat.
function Mx.ApplyHide()
    local v = _G[Mx.VIEWER]
    if not C.CanTouch(v) then return end
    -- worked out once per call; the SetAlpha hook below reads the answer
    Mx.hidden = Mx.WantHidden()
    if not Mx.alphaHooked then
        Mx.alphaHooked = true
        local a = v:GetAlpha()
        Mx.ownAlpha = issecret(a) and 1 or a
        -- (T-409) the hooks call Mx.OnViewerAlpha / Mx.ApplyHide looked up at each call, so
        -- /ncdm perf start can time them (Debug/Probe.lua); a hook itself can't be removed
        hooksecurefunc(v, "SetAlpha", function(self, alpha) Mx.OnViewerAlpha(self, alpha) end)
        if EditModeManagerFrame then
            EditModeManagerFrame:HookScript("OnShow", function() Mx.ApplyHide() end)
            EditModeManagerFrame:HookScript("OnHide", function() Mx.ApplyHide() end)
        end
    end
    Mx.writing = true
    v:SetAlpha((Mx.hidden and not InEditMode()) and 0 or (Mx.ownAlpha or 1))
    Mx.writing = false
end

----------------------------------------------------------------------------
-- Is the Cooldown Manager on? (for the welcome window)
-- Blizzard's own code: the switch is the CVar "cooldownViewerEnabled"
-- (Blizzard_CooldownViewer/CooldownViewer.lua:1690, read at :1972), and the
-- game can refuse the whole system: C_CooldownViewer.IsCooldownViewerAvailable()
-- returns isAvailable, failureReason (CooldownViewerDocumentation.lua:76).
-- The checkbox lives in the Advanced options category
-- (Blizzard_SettingsDefinitions_Frame/AdvancedOptions.lua:8 and :331), which
-- the Cooldown Manager's own "options" link opens with
-- Settings.OpenToCategory(Settings.ADVANCED_OPTIONS_CATEGORY_ID)
-- (Blizzard_CooldownViewer/CooldownViewerSettings.lua:2193).
----------------------------------------------------------------------------

-- "on" | "off" | "unknown", and a short reason when it isn't "on"/"off" because
-- of the game ("unavailable: ...") or of a missing API.
function Mx.CooldownManagerState()
    local cv = C_CooldownViewer
    if cv and cv.IsCooldownViewerAvailable then
        local ok, avail, reason = pcall(cv.IsCooldownViewerAvailable)
        if ok and avail == false then
            return "unknown", "unavailable" .. ((type(reason) == "string" and not issecret(reason) and reason ~= "") and (": " .. reason) or "")
        end
    end
    local get = (C_CVar and C_CVar.GetCVarBool) or GetCVarBool
    if not get then return "unknown", "no CVar API" end
    local ok, on = pcall(get, "cooldownViewerEnabled")
    if not ok or issecret(on) or on == nil then return "unknown", "CVar not readable" end
    return on and "on" or "off"
end

-- Sets the Cooldown Manager off (the CVar to "0"). Only from a click by the
-- player, only out of combat; we never turn it on. true when the state reads
-- "off" afterwards. The new value reaches Blizzard's code by the game's own
-- CVAR_UPDATE (CvarUtil.lua:132-142, a secure handler that stores it), and
-- CooldownViewer.lua:1735 / :1824 then updates the viewer, so a later switch
-- back on through Blizzard's checkbox works the same way.
function Mx.TurnOffCooldownManager()
    if InCombatLockdown() then return false end
    local set = (C_CVar and C_CVar.SetCVar) or SetCVar
    if not set then return false end
    pcall(set, "cooldownViewerEnabled", "0")
    return Mx.CooldownManagerState() == "off"
end

-- Opens Blizzard's Advanced Cooldown Settings window (CooldownViewerSettings)
-- out of combat. true only when it is really shown. onClosed (optional) is
-- called once when that window closes. A hide is a close only when the frame is
-- not shown any more: OnHide also runs when the whole interface is hidden.
-- NOTE for callers: onClosed runs INSIDE Blizzard's OnHide, possibly during
-- Escape (which closes special frames) or in combat. Wait a frame
-- (C_Timer.After(0, ...)) before showing one of our windows, and check
-- InCombatLockdown() first.
local function SettingsClosed(frame)
    if frame:IsShown() then return end
    local cb = Mx.settingsOnClosed
    Mx.settingsOnClosed = nil
    if cb then
        local ok, err = pcall(cb)
        if not ok then NS.Error("cooldown settings closed", err) end
    end
end

function Mx.OpenCooldownSettings(onClosed)
    if InCombatLockdown() then return false end
    local w = _G.CooldownViewerSettings
    if not w and C_AddOns and C_AddOns.LoadAddOn then
        pcall(C_AddOns.LoadAddOn, "Blizzard_CooldownViewer")
        w = _G.CooldownViewerSettings
    end
    if not (w and w.IsShown and w.HookScript) then return false end
    if not Mx.settingsHooked then
        Mx.settingsHooked = true
        w:HookScript("OnHide", SettingsClosed)
    end
    Mx.settingsOnClosed = onClosed
    local ok = pcall(ShowUIPanel, w)
    local shown = ok and w:IsShown() == true
    if not shown then Mx.settingsOnClosed = nil end
    return shown
end

-- Opens the Advanced options at the Cooldown Manager's checkbox; the player
-- switches it, we never do. false when it can't be opened now (in combat the
-- settings panel is restricted, or Blizzard's settings are missing).
function Mx.OpenCooldownManagerSetting()
    if InCombatLockdown() then return false end
    local S = Settings
    if not (S and S.OpenToCategory and S.ADVANCED_OPTIONS_CATEGORY_ID) then return false end
    -- the checkbox's label is its name in the list: the panel scrolls to it
    local label = type(ENABLE_COOLDOWN_VIEWER) == "string" and ENABLE_COOLDOWN_VIEWER or nil
    local ok, err = pcall(S.OpenToCategory, S.ADVANCED_OPTIONS_CATEGORY_ID, label)
    if not ok then NS.Error("open cooldown manager setting", err) end    -- (T-638) a click, not a hot path
    return ok
end
