-- DebuffCountFrame: the Doom counter on screen: the spec's icon, the number of enemies in combat above it and, to the right,
-- one game-drawn mark for each enemy that carries your Doom (T-805).
-- Owner: Stylist (Bars & options UI). Load: core, after Features\DebuffCount.lua (the engine, NS.DebuffCount).
-- Must not: read an enemy's aura (the marks are drawn by the game's aura containers, the engine makes them), use a secret
--   value (the count is a plain number), call a protected function, attach or re-lay out the marks in combat, write saved
--   settings except through NS.Set.
--
-- What it shows: a spec that has an entry in NS.DEBUFF_COUNT (Demonology), the feature on (NS.db.debuffCount.enabled ~= false),
-- and either combat or a count above 0. The game's aura containers hang under this frame (container.alpha-gate), so in combat
-- the frame is never shown, hidden, moved or resized: it is set up and shown out of combat and in combat only the number text
-- and the frame's alpha (live 1 / idle 0) change. The marks are handed to the engine out of combat only
-- (NS.DebuffCount.Attach(host, { size, gap, grow })): at login, after a spec, size or settings change, and when combat ends.
-- Unlock mode: registered as "doom:counter" (U.Register, like the cast bar); while unlocked it shows with the number 3.
-- Settings: NS.db.debuffCount = { enabled, iconSize (36), numberSize (18), markSize (16), pos }. Defaults are added at file
-- load below (merged by Core at ADDON_LOADED; a new key needs no migration), read with nil guards, written with NS.Set.
local _, NS = ...

local F = {}
NS.DoomFrame = F

local issecret = issecretvalue or function() return false end
local DC = NS.DebuffCount

local DEFAULT_ICON = 136122          -- the Doom spell icon, for the unlock preview on a spec without an entry
local SIZES = {                      -- key -> { default, min, max }
    iconSize = { 36, 16, 96 },
    numberSize = { 18, 8, 48 },
    markSize = { 16, 8, 48 },
}
F.SIZES = SIZES

NS.DEFAULTS.debuffCount = NS.DEFAULTS.debuffCount or {}
local D = NS.DEFAULTS.debuffCount
for k, v in pairs(SIZES) do D[k] = v[1] end
D.pos = { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -120 }

local ID = "doom:counter"
local GAP = 2                        -- between marks
local ICON_GAP = 6                   -- between the icon and the first mark

local function Cfg()
    local c = NS.db and NS.db.debuffCount
    return type(c) == "table" and c or nil
end

function F.Size(key)
    local def = SIZES[key]
    local c = Cfg()
    local v = c and c[key]
    if type(v) ~= "number" or issecret(v) then return def[1] end
    return math.max(def[2], math.min(def[3], v))
end

local function Enabled()
    local c = Cfg()
    return not (c and c.enabled == false)
end
F.Enabled = Enabled

local function SpecEntry()
    if not NS.DEBUFF_COUNT then return nil end
    local ok, idx = pcall(GetSpecialization)
    if not ok or type(idx) ~= "number" or issecret(idx) then return nil end
    local ok2, id = pcall(_G.GetSpecializationInfo, idx)
    if not ok2 or type(id) ~= "number" or issecret(id) then return nil end
    return NS.DEBUFF_COUNT[id]
end
F.HasEntry = function() return SpecEntry() ~= nil end

----------------------------------------------------------------------------
-- The frame
----------------------------------------------------------------------------

local root, icon, number, markHost
local preview = false
local attachedSize, attachedHost    -- what the engine was last given (out of combat)

local function Build()
    if root then return end
    root = CreateFrame("Frame", nil, UIParent)
    root:SetFrameStrata("MEDIUM")
    root:SetClampedToScreen(true)
    local edge = root:CreateTexture(nil, "BACKGROUND")      -- the black 1 px edge, like the addon's icons
    icon = root:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("BOTTOMLEFT", 1, 1)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    root.edge = edge
    edge:SetColorTexture(0, 0, 0, 1)
    number = root:CreateFontString(nil, "OVERLAY")
    markHost = CreateFrame("Frame", nil, root)
    root:Hide()
end

local function Layout()
    if not root then return end
    local s, n, m = F.Size("iconSize"), F.Size("numberSize"), F.Size("markSize")
    root:SetSize(s, s + n + 4)
    root.edge:ClearAllPoints()
    root.edge:SetPoint("BOTTOMLEFT")
    root.edge:SetSize(s, s)
    icon:SetSize(s - 2, s - 2)
    NS.Media.SetFont(number, nil, n, "OUTLINE")
    number:ClearAllPoints()
    number:SetPoint("BOTTOM", root, "BOTTOM", 0, s + 2)
    number:SetJustifyH("CENTER")
    markHost:ClearAllPoints()
    markHost:SetPoint("LEFT", root.edge, "RIGHT", ICON_GAP, 0)
    markHost:SetSize(((DC and DC.CAP) or 20) * (m + GAP), m)
end

local function Place()
    if not root then return end
    local c = Cfg()
    local pos = c and c.pos
    if type(pos) ~= "table" then pos = D.pos end
    NS.Unlock.ApplyPos(root, pos)
end

-- what the engine's Attach(host, opts) reads: the marks in a closed row to the right
local function MakeOpts(size)
    return { size = size, gap = GAP, grow = "RIGHT" }
end

-- hand the marks to the engine: out of combat only (it refuses in combat); owed until then
local function AttachMarks()
    if not (DC and DC.Attach) or not markHost then return end
    if InCombatLockdown() then return end      -- (the end of combat syncs again and the size check below finds it)
    local size = F.Size("markSize")
    if attachedSize == size and attachedHost == markHost then return end
    local ok, err = pcall(DC.Attach, markHost, MakeOpts(size))
    if not ok then NS.Error("doom counter attach", tostring(err)) return end
    attachedSize, attachedHost = size, markHost
end

-- the one place that decides what the frame shows
-- Rule (container.alpha-gate): the engine puts the game's aura containers under markHost, so root and markHost are their
-- ancestors. In combat they may only get SetAlpha: no Show / Hide, no move, no resize, no re-parent. So the frame is set up
-- and shown OUT of combat (whenever the spec has an entry and the feature is on) and in combat Sync only changes the number
-- and root's alpha (1 = live, 0 = idle). `combat` is passed by the PLAYER_REGEN_DISABLED handler, where InCombatLockdown()
-- is still false.
local sig                        -- the last size / icon / place root was set up for (out of combat)

local function PosSig(pos)
    return table.concat({ tostring(pos.point), tostring(pos.relTo), tostring(pos.relPoint), tostring(pos.x), tostring(pos.y) }, ":")
end

function F.Sync(combat)
    if not NS.db or not DC then return end
    combat = combat or InCombatLockdown()
    local entry = SpecEntry()
    local on = Enabled()
    local shown = on and (entry ~= nil or preview)
    local live = entry ~= nil and on and (combat or (DC.Count() or 0) > 0)
    if not combat then
        -- out of combat: set up, show or hide
        if not shown then
            if root then root:Hide() end
            return
        end
        Build()
        local c = Cfg()
        local pos = c and type(c.pos) == "table" and c.pos or D.pos
        local tex = (entry and entry.icon) or DEFAULT_ICON
        local now = table.concat({ F.Size("iconSize"), F.Size("numberSize"), F.Size("markSize"), tostring(tex), PosSig(pos) }, "|")
        if now ~= sig then
            sig = now
            Layout()
            Place()
            icon:SetTexture(tex)
        end
        if not root:IsShown() then root:Show() end
        if entry then AttachMarks() end
    elseif not root or not root:IsShown() then
        return                    -- (never set up: nothing to change in combat)
    end
    local n = DC.Count()
    if preview and not live then n = 3 end
    number:SetText(tostring(type(n) == "number" and n or 0))
    root:SetAlpha((live or (preview and on)) and 1 or 0)
end

local function SetPreview(on)
    on = on == true
    if preview == on then return end
    preview = on
    F.Sync()
end

----------------------------------------------------------------------------
-- Hooks
----------------------------------------------------------------------------

if DC and DC.OnChange then DC.OnChange(function() F.Sync() end) end

NS.On("profileChanged", function() attachedSize = nil; F.Sync() end)
NS.On("refresh", function() SetPreview(NS.Unlock and NS.Unlock.active == true) end)
if NS.Unlock and NS.Unlock.OnExit then NS.Unlock.OnExit(function() SetPreview(false) end) end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
    ev:RegisterEvent(e)
end
ev:SetScript("OnEvent", function(_, event) F.Sync(event == "PLAYER_REGEN_DISABLED") end)

-- unlock mode: dragged and saved like the cast bar. The record's place is NS.db.debuffCount.pos.
NS.Unlock.Register(ID, {
    name = "Doom counter",
    anchor = function()
        if not InCombatLockdown() then Build(); Layout() end      -- (unlock mode is out of combat; never move it in combat)
        return root
    end,
    pos = function() local c = Cfg(); return c and c.pos end,
    setPos = function(p)
        local c = Cfg()
        if c then NS.Set(c, "pos", p, "none") end
    end,
    defaultPos = function() return NS.CopyTable(D.pos) end,
    extent = function() local s = F.Size("iconSize"); return s, s + F.Size("numberSize") + 4, "CENTER" end,
    -- (asked when unlock mode opens and refreshes: the preview follows it)
    shown = function()
        SetPreview(NS.Unlock.active == true)
        return Enabled()
    end,
    apply = function() F.Sync() end,
    options = function() NS.OpenOptions("general") end,
})
