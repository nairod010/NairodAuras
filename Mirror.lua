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
        local shown = self.item:IsShown()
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

function Mx.ApplyHide()
    local v = _G[Mx.VIEWER]
    if not C.CanTouch(v) then return end
    if not Mx.alphaHooked then
        Mx.alphaHooked = true
        local a = v:GetAlpha()
        Mx.ownAlpha = issecret(a) and 1 or a
        hooksecurefunc(v, "SetAlpha", function(self, alpha)
            if Mx.writing then return end
            if not issecret(alpha) then Mx.ownAlpha = alpha end
            if NS.db.hideBlizzard and not InEditMode() then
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
    v:SetAlpha((NS.db.hideBlizzard and not InEditMode()) and 0 or (Mx.ownAlpha or 1))
    Mx.writing = false
end
