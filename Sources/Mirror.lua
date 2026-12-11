-- Mirror: the "Cooldown Manager bar" source. Each Tracked Bars item frame
-- gets a Watcher; the watcher hooks the item's own widgets (its status bar,
-- texts, icon) and forwards every update to whichever of our bars wants the
-- entry the item shows at that moment. Values pass through untouched: the
-- bar decides what it can do with them.
local ADDON, NS = ...

local Mx = {}
NS.Mirror = Mx

local C = NS.Catalog
local issecret = issecretvalue or function() return false end

Mx.VIEWER = "BuffBarCooldownViewer"
Mx.watchers = {}     -- item frame -> Watcher
Mx.wanted = {}       -- cooldownID -> our bar

----------------------------------------------------------------------------
-- Watcher
----------------------------------------------------------------------------

local Watcher = {}
Watcher.__index = Watcher

-- The entry the item shows now. Items get handed to other entries, so this is
-- asked on every update; when the game locks the item we keep the last answer.
function Watcher:Entry()
    if C.CanTouch(self.item) then
        local id = self.item.cooldownID
        if not issecret(id) then self.lastID = id end
    end
    return self.lastID
end

function Watcher:Receiver()
    local id = self:Entry()
    return id and Mx.wanted[id] or nil
end

local function FrameOf(obj, objectType)
    if type(obj) == "table" and type(obj.GetObjectType) == "function" and obj:GetObjectType() == objectType then
        return obj
    end
    return nil
end

function Watcher:Locate()
    local item = self.item
    self.status = FrameOf(item.Bar, "StatusBar")
    if self.status then
        self.nameText = FrameOf(self.status.Name, "FontString")
        self.timeText = FrameOf(self.status.Duration, "FontString")
    end
    local iconFrame = type(item.Icon) == "table" and item.Icon or nil
    if iconFrame then
        self.iconTex = FrameOf(iconFrame.Icon, "Texture") or FrameOf(iconFrame, "Texture")
        self.stackText = FrameOf(iconFrame.Applications, "FontString")
    end
    return self.status ~= nil
end

-- Each hook asks for the receiver at call time and hands the raw arguments on.
function Watcher:Hook(widget, method, forward)
    if not (widget and type(widget[method]) == "function") then return end
    local w = self
    hooksecurefunc(widget, method, function(_, ...)
        local bar = w:Receiver()
        if bar then forward(bar, ...) end
    end)
end

function Watcher:Install()
    local S = self.status
    self:Hook(S, "SetMinMaxValues", function(bar, lo, hi) bar:FeedRange(lo, hi) end)
    self:Hook(S, "SetValue", function(bar, v) bar:FeedValue(v) end)
    self:Hook(S, "SetTimerDuration", function(bar, d, ...) bar:FeedDuration(d, ...) end)
    for kind, fs in pairs({ name = self.nameText, time = self.timeText, stack = self.stackText }) do
        self:Hook(fs, "SetText", function(bar, t) bar:FeedText(kind, false, t) end)
        self:Hook(fs, "SetFormattedText", function(bar, ...) bar:FeedText(kind, true, ...) end)
    end
    if self.stackText then
        self:Hook(self.stackText, "Show", function(bar) bar:FeedStackShown(true) end)
        self:Hook(self.stackText, "Hide", function(bar) bar:FeedStackShown(false) end)
        self:Hook(self.stackText, "SetShown", function(bar, on) bar:FeedStackShown(on) end)
    end
    self:Hook(self.iconTex, "SetTexture", function(bar, t) bar:FeedIcon(t) end)

    -- a probe frame of ours parented to the item tells us when it hides/shows
    local w = self
    local probe = CreateFrame("Frame", nil, self.item)
    probe:SetScript("OnHide", function()
        local bar = w:Receiver()
        if bar then bar:FeedIdle() end
    end)
    probe:SetScript("OnShow", function() w:Push() end)
    self.probe = probe
end

-- Hand the item's current state to its receiver (used when a link is made
-- while the aura is already up).
function Watcher:Push()
    if not C.CanTouch(self.item) then return end
    local bar = self:Receiver()
    if not bar then return end
    pcall(function()
        -- IsVisible: an item inside a hidden viewer (the Cooldown Manager is
        -- off) still has its own shown flag set, but nothing updates it any more
        -- (opacity 0 is still visible, so our hiding of Blizzard's bars is fine)
        local shown = self.item:IsVisible()
        if not issecret(shown) and not shown then
            bar:FeedIdle()
            return
        end
        bar:FeedRange(self.status:GetMinMaxValues())
        bar:FeedValue(self.status:GetValue())
        if self.nameText then bar:FeedText("name", false, self.nameText:GetText()) end
        if self.timeText then bar:FeedText("time", false, self.timeText:GetText()) end
        if self.stackText then
            bar:FeedText("stack", false, self.stackText:GetText())
            bar:FeedStackShown(self.stackText:IsShown())
        end
        if self.iconTex then bar:FeedIcon(self.iconTex:GetTexture()) end
    end)
end

local function Watch(item)
    if Mx.watchers[item] or not C.CanTouch(item) then return end
    local w = setmetatable({ item = item }, Watcher)
    if not w:Locate() then return end
    Mx.watchers[item] = w
    w:Install()
    w:Entry()
end

----------------------------------------------------------------------------
-- Public
----------------------------------------------------------------------------

-- Find new items (the viewer makes them as entries are added).
function Mx.Discover()
    local v = _G[Mx.VIEWER]
    if not (C.CanTouch(v) and v.GetChildren) then return end
    if not Mx.layoutHooked and type(v.RefreshLayout) == "function" then
        Mx.layoutHooked = true
        hooksecurefunc(v, "RefreshLayout", function()
            if next(Mx.wanted) then Mx.Sync() end
        end)
    end
    for _, child in ipairs({ v:GetChildren() }) do Watch(child) end
end

-- Discover, then push every wanted entry's state to its bar.
function Mx.Sync()
    Mx.Discover()
    -- the first group was added or the last one removed: Blizzard's bars come
    -- back or go (the alpha is written only when that changes)
    if Mx.alphaHooked and Mx.WantHidden() ~= Mx.hidden then Mx.ApplyHide() end
    for _, w in pairs(Mx.watchers) do
        local id = w:Entry()
        if id and Mx.wanted[id] then w:Push() end
    end
end

function Mx.Want(cooldownID, bar) Mx.wanted[cooldownID] = bar end
function Mx.Clear() wipe(Mx.wanted) end

function Mx.HasItem(cooldownID)
    for _, w in pairs(Mx.watchers) do
        if w:Entry() == cooldownID then return true end
    end
    return false
end

function Mx.Count()
    local n = 0
    for _ in pairs(Mx.watchers) do n = n + 1 end
    return n
end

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
    if not NS.SpecReady() then return true end
    local ok, ids = pcall(NS.GroupIDs)
    if not ok or type(ids) ~= "table" then return true end
    return #ids > 0
end

function Mx.ApplyHide()
    local v = _G[Mx.VIEWER]
    if not C.CanTouch(v) then return end
    -- worked out once per call; the SetAlpha hook below reads the answer
    Mx.hidden = Mx.WantHidden()
    if not Mx.alphaHooked then
        Mx.alphaHooked = true
        local a = v:GetAlpha()
        Mx.ownAlpha = issecret(a) and 1 or a
        hooksecurefunc(v, "SetAlpha", function(self, alpha)
            if Mx.writing then return end
            if not issecret(alpha) then Mx.ownAlpha = alpha end
            if Mx.hidden and not InEditMode() then
                Mx.writing = true
                self:SetAlpha(0)
                Mx.writing = false
            end
        end)
        if EditModeManagerFrame then
            EditModeManagerFrame:HookScript("OnShow", Mx.ApplyHide)
            EditModeManagerFrame:HookScript("OnHide", Mx.ApplyHide)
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

-- How many enabled bars (all specs, shared class bars included) are copies of
-- Blizzard's bars (source "cdm"). Read only: no spec or class entry is made.
function Mx.CopiesInUse()
    local n = 0
    local function Count(list)
        if type(list) ~= "table" then return end
        for _, b in ipairs(list) do
            -- a link to a shared bar is counted once, with the shared bars
            if type(b) == "table" and not rawget(b, "ref") then
                local src = rawget(b, "source")
                if (src == nil or src == "cdm") and rawget(b, "enabled") ~= false then n = n + 1 end
            end
        end
    end
    local db = NS.db
    if not db then return 0 end
    if type(db.specs) == "table" then
        for _, spec in pairs(db.specs) do Count(type(spec) == "table" and spec.bars) end
    end
    if type(db.classes) == "table" then
        for _, cls in pairs(db.classes) do Count(type(cls) == "table" and cls.bars) end
    end
    return n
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
    local ok = pcall(S.OpenToCategory, S.ADVANCED_OPTIONS_CATEGORY_ID, label)
    return ok
end
