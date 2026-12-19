-- DebuffCountFrame: the Doom counter on screen: the spec's icon with "Doomed / in combat" (e.g. 3/5) above it (T-805, T-826).
-- Owner: Stylist (Bars & options UI). Load: core, after Features\DebuffCount.lua (the engine, NS.DebuffCount).
-- Must not: read an enemy's aura or a secret size / position, use a secret value, call a protected function, show / hide /
--   move / resize / re-parent anything that touches the game's aura containers in combat, write saved settings except
--   through NS.Set.
--
-- The number "Doomed" is never read. The engine chains one game-drawn aura container per nameplate (one is a cell long when its
-- enemy carries your Doom, nothing otherwise) and the game lays the chain out, so the far end of the chain sits count * cell
-- above where it starts. Here that chain (the "mark host", alpha 0: the marks are invisible) is only a ruler:
--   * a clip window (SetClipsChildren) sits where the chain starts, one cell tall;
--   * inside it a strip (created with DisableUntrustedLayoutScriptsTemplate, because it is anchored to a game container) hangs
--     from the chain's far end; the digits "0".."20" are plain FontStrings one cell apart, going down from the strip's bottom,
--     so the window shows exactly the digit for the number of Doomed enemies (see the brief, section 2d);
--   * a plain "/N" FontString beside it shows the enemies in combat (the engine's plain count).
-- The strip and window are NOT children of the mark host (alpha 0 would hide them); they are children of root.
-- In combat (container.alpha-gate, lessons.stylist.container-ancestors-alpha-only): only "/N":SetText and root:SetAlpha run.
-- Everything else (build, layout, place, attach, anchoring the strip) runs out of combat and only when something changed.
-- If anchoring the strip to the chain's end is refused, or the chain is not ready, the frame falls back to the plain enemies-in-
-- combat number alone (F.state says which: "strip", "fallback: ..." or "pending").
-- Unlock mode: registered as "doom:counter"; only root is measured or moved (the strip's place is secret and never read).
-- Settings: NS.db.debuffCount = { enabled, iconSize (36), numberSize (18), pos }. Defaults are added at file load below
-- (merged by Core at ADDON_LOADED; a new key needs no migration), read with nil guards, written with NS.Set. An old saved
-- markSize is simply unused.
local _, NS = ...

local F = {}
NS.DoomFrame = F

local issecret = issecretvalue or function() return false end
local DC = NS.DebuffCount

local DEFAULT_ICON = 136122          -- the Doom spell icon, for the unlock preview on a spec without an entry
local SIZES = {                      -- key -> { default, min, max }
    iconSize = { 36, 16, 96 },
    numberSize = { 18, 8, 48 },
}
F.SIZES = SIZES

NS.DEFAULTS.debuffCount = NS.DEFAULTS.debuffCount or {}
local D = NS.DEFAULTS.debuffCount
for k, v in pairs(SIZES) do D[k] = v[1] end
D.pos = { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -120 }

local ID = "doom:counter"
local TOP_GAP = 2                    -- between the icon and the number line

F.state = "pending"                  -- what the number line is built from: "strip", "pending" or "fallback: <why>"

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

-- the digit cell: the number's size plus a little room; the width holds "20"
local function Cell() return F.Size("numberSize") + 2 end
local function DigitWidth() return math.ceil(F.Size("numberSize") * 1.4) end

----------------------------------------------------------------------------
-- The frame
----------------------------------------------------------------------------

local root, icon, number, previewNum, markHost, window, strip
local digits = {}
local stripOK = false                -- the strip hangs from the chain's end (set out of combat only)
local stripFailed = false            -- anchoring was refused: stay on the fallback
local tries = 0
local preview = false
local attachedCell, attachedHost    -- what the engine was last given (out of combat)

-- a FontString with its font set at once: SetText on a FontString with no font raises "Font not set"
local function NewText(parent)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    NS.Media.SetFont(fs, nil, F.Size("numberSize"), "OUTLINE")
    return fs
end

-- Built in one piece: everything is made into locals and the upvalues are set only when the whole build worked, so an error
-- leaves nothing half-made (the next call builds again). A failed build hides what it made and goes to NS.Error.
local function MakeFrames()
    local r = CreateFrame("Frame", nil, UIParent)
    local ok, err = pcall(function()
        r:SetFrameStrata("MEDIUM")
        r:SetClampedToScreen(true)
        local edge = r:CreateTexture(nil, "BACKGROUND")      -- the black 1 px edge, like the addon's icons
        local ic = r:CreateTexture(nil, "ARTWORK")
        ic:SetPoint("BOTTOMLEFT", 1, 1)
        ic:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        r.edge = edge
        edge:SetColorTexture(0, 0, 0, 1)
        -- the plain "/N" (or the whole number on the fallback)
        local num = NewText(r)
        -- the sample number the unlock preview shows in the window's place
        local prev = NewText(r)
        -- the chain's ruler: invisible, children of root, the engine puts the game's containers under it
        local host = CreateFrame("Frame", nil, r)
        host:SetAlpha(0)
        -- the clip window and the strip: children of root, never of the mark host
        local win = CreateFrame("Frame", nil, r)
        win:SetClipsChildren(true)
        local st = CreateFrame("Frame", nil, win, "DisableUntrustedLayoutScriptsTemplate")
        local ds = {}
        for k = 0, (DC and DC.CAP) or 20 do
            local fs = NewText(st)
            fs:SetText(tostring(k))
            ds[k] = fs
        end
        r:Hide()
        -- all made: now the upvalues
        icon, number, previewNum, markHost, window, strip, digits = ic, num, prev, host, win, st, ds
    end)
    if not ok then
        r:Hide()
        NS.Error("doom counter build", tostring(err))
        return nil
    end
    return r
end

local function Build()
    if root then return end
    root = MakeFrames()          -- (nil on an error: the next call tries again)
end

local function Layout()
    if not root then return end
    local s, n = F.Size("iconSize"), F.Size("numberSize")
    local c, w = Cell(), DigitWidth()
    root:SetSize(s, s + c + TOP_GAP)
    root.edge:ClearAllPoints()
    root.edge:SetPoint("BOTTOMLEFT")
    root.edge:SetSize(s, s)
    icon:SetSize(s - 2, s - 2)
    -- the number line sits above the icon: [window w] / N, the slash at the icon's centre
    window:ClearAllPoints()
    window:SetPoint("BOTTOMRIGHT", root, "BOTTOM", 0, s + TOP_GAP)
    window:SetSize(w, c)
    NS.Media.SetFont(number, nil, n, "OUTLINE")
    number:ClearAllPoints()
    number:SetPoint("BOTTOMLEFT", root, "BOTTOM", 0, s + TOP_GAP)
    number:SetHeight(c)
    number:SetJustifyH("LEFT")
    number:SetJustifyV("MIDDLE")
    NS.Media.SetFont(previewNum, nil, n, "OUTLINE")
    previewNum:ClearAllPoints()
    previewNum:SetPoint("BOTTOMRIGHT", root, "BOTTOM", 0, s + TOP_GAP)
    previewNum:SetSize(w, c)
    previewNum:SetJustifyH("RIGHT")
    previewNum:SetJustifyV("MIDDLE")
    -- the chain starts at the window's bottom (its first container sits on this frame's BOTTOMLEFT)
    markHost:ClearAllPoints()
    markHost:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT")
    markHost:SetSize(c, c)
    strip:SetSize(w, c)
    for k, fs in pairs(digits) do
        NS.Media.SetFont(fs, nil, n, "OUTLINE")
        fs:SetSize(w, c)
        fs:SetJustifyH("RIGHT")
        fs:SetJustifyV("MIDDLE")
        fs:ClearAllPoints()
        fs:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", 0, -k * c)      -- digit k: bottom = strip bottom - k cells
    end
end

local function Place()
    if not root then return end
    local c = Cfg()
    local pos = c and c.pos
    if type(pos) ~= "table" then pos = D.pos end
    NS.Unlock.ApplyPos(root, pos)
end

-- hand the chain to the engine: out of combat only (it refuses in combat)
local function AttachMarks()
    if not (DC and DC.Attach) or not markHost then return end
    if InCombatLockdown() then return end      -- (the end of combat syncs again and the check below finds it)
    local cell = Cell()
    if attachedCell == cell and attachedHost == markHost then return end
    local ok, err = pcall(DC.Attach, markHost, { size = cell, gap = 0, grow = "UP" })
    if not ok then NS.Error("doom counter attach", tostring(err)) return end
    attachedCell, attachedHost = cell, markHost
    stripOK = false                             -- (the cell changed: hang the strip again)
end

-- hang the strip from the chain's far end: its BOTTOM-left at the end's TOP-left, one unit down (the end's top edge is the
-- host's bottom + count * cell + 1, so the strip's bottom = host bottom + count * cell). Out of combat only.
local function HangStrip()
    if stripOK or stripFailed or InCombatLockdown() then return end
    if not (DC and DC.ChainEnd) or attachedHost ~= markHost then F.state = "pending" return end
    local endBox = DC.ChainEnd()
    if not endBox then F.state = "pending" return end
    local ok, err = pcall(function()
        strip:ClearAllPoints()
        strip:SetPoint("BOTTOMLEFT", endBox, "TOPLEFT", 0, -1)
    end)
    if not ok then
        stripFailed = true
        F.state = "fallback: anchor refused"
        NS.Error("doom counter strip", tostring(err))
        strip:ClearAllPoints()
        return
    end
    stripOK = true
    F.state = "strip"
end

local sig                        -- the last size / icon / place root was set up for (out of combat)
local lastSamples, lastSplit    -- the last preview / number-line mode applied (out of combat)

local function PosSig(pos)
    return table.concat({ tostring(pos.point), tostring(pos.relTo), tostring(pos.relPoint), tostring(pos.x), tostring(pos.y) }, ":")
end

local retry
local function Retry()
    -- the chain may not be made yet (the engine builds it a little after login): try again out of combat a few times
    if stripOK or stripFailed or retry or tries >= 10 then return end
    tries = tries + 1
    retry = true
    C_Timer.After(1, function()
        retry = false
        if not InCombatLockdown() then F.Sync() end
    end)
end

-- the one place that decides what the frame shows. In combat only number:SetText and root:SetAlpha run (`combat` is passed by the
-- PLAYER_REGEN_DISABLED handler, where InCombatLockdown() is still false).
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
        if not root then return end                  -- (the build failed and was reported: try again at the next sync)
        local c = Cfg()
        local pos = c and type(c.pos) == "table" and c.pos or D.pos
        local tex = (entry and entry.icon) or DEFAULT_ICON
        local now = table.concat({ F.Size("iconSize"), F.Size("numberSize"), tostring(tex), PosSig(pos) }, "|")
        if now ~= sig then
            lastSamples, lastSplit = nil, nil       -- (Layout puts the number at its split place again)
            Layout()
            Place()
            icon:SetTexture(tex)
            sig = now                                -- (only after it all worked: an error retries at the next sync)
        end
        if not root:IsShown() then root:Show() end
        if entry then
            AttachMarks()
            HangStrip()
            Retry()
        end
        -- the preview shows a sample number in the window's place (the strip has no chain to hang from there)
        local samples = preview and not live
        local split = stripOK or samples            -- "[window] /N" or, on the fallback, the plain number centred
        if samples ~= lastSamples or split ~= lastSplit then
            lastSamples, lastSplit = samples, split
            previewNum:SetShown(samples)
            window:SetShown(not samples)
            if samples then previewNum:SetText("3") end
            local s = F.Size("iconSize")
            number:ClearAllPoints()
            if split then
                number:SetPoint("BOTTOMLEFT", root, "BOTTOM", 0, s + TOP_GAP)
            else
                number:SetPoint("BOTTOM", root, "BOTTOM", 0, s + TOP_GAP)
            end
        end
    elseif not root or not root:IsShown() then
        return                    -- (never set up: nothing to change in combat)
    end
    local n = DC.Count()
    n = type(n) == "number" and n or 0
    if preview and not live then n = 5 end
    -- the plain "/N" (or the whole number alone while the strip is not in place)
    number:SetText(stripOK and ("/" .. n) or (preview and not live and ("/" .. n)) or tostring(n))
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

NS.On("profileChanged", function() attachedCell = nil; stripOK = false; stripFailed = false; tries = 0; F.Sync() end)
NS.On("refresh", function() SetPreview(NS.Unlock and NS.Unlock.active == true) end)
if NS.Unlock and NS.Unlock.OnExit then NS.Unlock.OnExit(function() SetPreview(false) end) end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
    ev:RegisterEvent(e)
end
ev:SetScript("OnEvent", function(_, event) F.Sync(event == "PLAYER_REGEN_DISABLED") end)

-- unlock mode: dragged and saved like the cast bar. The record's place is NS.db.debuffCount.pos. Only root is measured.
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
    extent = function() local s = F.Size("iconSize"); return s, s + Cell() + TOP_GAP, "CENTER" end,
    -- (asked when unlock mode opens and refreshes: the preview follows it)
    shown = function()
        SetPreview(NS.Unlock.active == true)
        return Enabled()
    end,
    apply = function() F.Sync() end,
    options = function() NS.OpenOptions("general") end,
})
