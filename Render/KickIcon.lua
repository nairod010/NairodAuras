-- KickIcon: a small icon while your focus casts or channels, with a shield on it when the cast can't be interrupted (T-798).
-- Owner: Stylist (Bars & options UI). Load: core, after Features\Kick.lua (it listens through NS.Kick.OnCast).
-- Must not: compare, test, join, index or do arithmetic on a UnitCastingInfo / UnitChannelInfo value (they are secret in
--   combat: they only go straight into the sinks SetTexture and SetAlphaFromBoolean), call a protected function, write saved
--   settings except through NS.Set, or put the frame under a secure parent.
--
-- What it does: Kick.lua signals "start" / "stop" for a focus cast (the event name is plain). On "start" the cast's icon
-- (textureID) goes into the icon with SetTexture (allowed with a secret value) and the shield's alpha is set with
-- SetAlphaFromBoolean(notInterruptible, 1, 0): the game decides, Lua never reads the boolean. Cast or channel is told from
-- the event name. Shield texture: the game's own atlas "ui-castingbar-shield" (the one on Blizzard's cast bar).
-- No swipe: Cooldown:SetCooldownFromDurationObject is marked protected in the API documentation, so the icon has none.
-- Unlock mode: registered as "kick:icon" (U.Register, like the cast bar); while unlocked the icon shows with the shield
-- at half alpha so it can be placed.
-- Settings: NS.db.kick.icon = { enabled (nil = on), size (default 36), pos }. Defaults added below at file load, merged by
-- Core at ADDON_LOADED (a new sub-table needs no migration).
local _, NS = ...

local KI = {}
NS.KickIcon = KI

local issecret = issecretvalue or function() return false end

NS.DEFAULTS.kick = NS.DEFAULTS.kick or {}
NS.DEFAULTS.kick.icon = { size = 36, pos = { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0, y = 140 } }

local ID = "kick:icon"
local SIZE_DEFAULT, SIZE_MIN, SIZE_MAX = 36, 16, 128
KI.SIZE_MIN, KI.SIZE_MAX, KI.SIZE_DEFAULT = SIZE_MIN, SIZE_MAX, SIZE_DEFAULT

local function Cfg()
    local k = NS.db and NS.db.kick
    local t = type(k) == "table" and k.icon
    return type(t) == "table" and t or nil
end

function KI.Enabled()
    local t = Cfg()
    return not t or t.enabled ~= false
end

function KI.Size()
    local t = Cfg()
    local s = t and t.size
    if type(s) ~= "number" or issecret(s) then return SIZE_DEFAULT end
    return math.max(SIZE_MIN, math.min(SIZE_MAX, s))
end

----------------------------------------------------------------------------
-- The frame
----------------------------------------------------------------------------

local frame, icon, shield
local casting = false        -- a focus cast or channel is on (from the plain start / stop signals)
local lastEvent              -- the event of the last "start" (plain string)
local preview = false        -- unlock mode is open: shown with the shield at half alpha

local function Build()
    if frame then return frame end
    frame = CreateFrame("Frame", nil, UIParent)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    local bg = frame:CreateTexture(nil, "BACKGROUND")        -- the black edge: the icon sits inside it
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 1)
    icon = frame:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 1, -1)
    icon:SetPoint("BOTTOMRIGHT", -1, 1)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    shield = frame:CreateTexture(nil, "OVERLAY")
    pcall(shield.SetAtlas, shield, "ui-castingbar-shield")
    shield:SetPoint("CENTER", frame, "BOTTOMRIGHT", -4, 4)
    shield:SetAlpha(0)
    frame:Hide()
    return frame
end

local function Layout()
    if not frame then return end
    local s = KI.Size()
    frame:SetSize(s, s)
    shield:SetSize(s * 0.55, s * 0.55)
end

local function Place()
    if not frame then return end
    local t = Cfg()
    local pos = t and t.pos
    if type(pos) ~= "table" then pos = NS.DEFAULTS.kick.icon.pos end
    NS.Unlock.ApplyPos(frame, pos)
end

-- the cast's icon and the shield, straight from the game into the two sinks
local function Fill(event)
    local ok, err = pcall(function()
        local tex, notInterruptible
        if event == "UNIT_SPELLCAST_START" then
            local _, _, t, _, _, _, _, ni = UnitCastingInfo("focus")
            tex, notInterruptible = t, ni
        else                                  -- channel / empower
            local _, _, t, _, _, _, ni = UnitChannelInfo("focus")
            tex, notInterruptible = t, ni
        end
        icon:SetTexture(tex)
        local set = shield.SetAlphaFromBoolean
        local fine = set and pcall(set, shield, notInterruptible, 1, 0)
        if not fine then shield:SetAlpha(0) end      -- (no value: no shield)
    end)
    if not ok then
        NS.Error("kick icon", tostring(err))
        shield:SetAlpha(0)
    end
end

local function PreviewTexture()
    local id = NS.Kick and NS.Kick.Interrupt and NS.Kick.Interrupt()
    local tex
    if id and C_Spell and C_Spell.GetSpellTexture then
        local ok, t = pcall(C_Spell.GetSpellTexture, id)
        if ok and not issecret(t) then tex = t end
    end
    return tex or 134400                          -- the question mark
end

-- the one place that decides what the frame shows
local function Sync()
    if not NS.db then return end
    Build()
    Layout()
    Place()
    if preview and KI.Enabled() then
        icon:SetTexture(PreviewTexture())
        shield:SetAlpha(0.5)
        frame:Show()
    elseif casting and KI.Enabled() then
        Fill(lastEvent)
        frame:Show()
    else
        frame:Hide()
    end
end
KI.Sync = Sync

local function SetPreview(on)
    on = on == true
    if preview == on then return end
    preview = on
    Sync()
end

local function OnCast(what, event)
    if what == "start" then
        casting, lastEvent = true, event
    elseif what == "stop" then
        casting = false
    else
        return
    end
    if not KI.Enabled() and not preview then
        if frame then frame:Hide() end
        return
    end
    if not preview then Sync() end
end

----------------------------------------------------------------------------
-- Hooks: the cast signal, unlock mode, a profile change
----------------------------------------------------------------------------

if NS.Kick and NS.Kick.OnCast then NS.Kick.OnCast(OnCast) end

NS.On("profileChanged", function() casting = false; Sync() end)
NS.On("refresh", function() SetPreview(NS.Unlock and NS.Unlock.active == true) end)
if NS.Unlock and NS.Unlock.OnExit then NS.Unlock.OnExit(function() SetPreview(false) end) end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function() Sync() end)

-- unlock mode: dragged and saved like the cast bar. The record's place is NS.db.kick.icon.pos.
NS.Unlock.Register(ID, {
    name = "Focus cast icon",
    anchor = function() Build(); Layout(); return frame end,
    pos = function() local t = Cfg(); return t and t.pos end,
    setPos = function(p)
        local t = Cfg()
        if t then NS.Set(t, "pos", p, "none") end
    end,
    defaultPos = function() return NS.CopyTable(NS.DEFAULTS.kick.icon.pos) end,
    extent = function() local s = KI.Size(); return s, s, "CENTER" end,
    -- (asked when unlock mode opens and refreshes: the preview follows it)
    shown = function()
        SetPreview(NS.Unlock.active == true)
        return KI.Enabled()
    end,
    apply = function() Sync() end,
    options = function() NS.OpenOptions("general") end,
})
