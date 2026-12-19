-- DebuffCount: how many enemies are in combat with you, and one mark per enemy that carries your debuff (Doom for Demonology) (T-800).
-- Owner: Tracker (Features/). Load: core, after Render\KickIcon.lua.
-- Must not: read an enemy's auras in Lua in combat (GetAuraSlots on an enemy plate errors and the game reports taint), compare,
-- use in arithmetic, join or index a secret value, call a protected function, create / configure / show / hide a container in
-- combat, write saved settings directly (NS.Set only).
--
-- Two parts, both plain-data or engine-side:
--   * The count. Nameplate units are tracked through NAME_PLATE_UNIT_ADDED / REMOVED. The count is the number of tracked units
--     with UnitCanAttack("player", u) == true and UnitAffectingCombat(u) == true (probe T-793: both are plain on nameplates in
--     combat). A secret answer is not counted (K.skips.secret). A target dummy answers UnitAffectingCombat = false: it is not
--     counted. Recounted at most once per 0.2 s (C_Timer, no OnUpdate) after a plate comes or goes, UNIT_FLAGS /
--     UNIT_THREAT_LIST_UPDATE for a tracked plate, and PLAYER_REGEN_ENABLED / DISABLED.
--   * The marks (T-800, T-804). One CustomAuraContainer per nameplate token ("nameplate1" .. "nameplateN", N = K.CAP) with ONE aura
--     GROUP (maxFrameCount 1) filtered HARMFUL|PLAYER + includeSpellIDs (NS.DEBUFF_COUNT[specID].spellIDs). The game fills the
--     group's button, in combat too, so whether the debuff is on that enemy is never read by us. Containers are made and bound to
--     their token ONCE, out of combat; a plate that comes in combat only gets UpdateAllAuras on the container of its token
--     (SetUnit / UpdateAllAuras have no combat check in Blizzard_AuraContainer.lua; the template's own UNIT_AURA registration
--     keeps it current).
--     No gaps: the game resizes a container to its contents (CustomAuraContainerFlowLayoutMixin:OnLayoutComplete), so the
--     containers are chained, each one anchored to the far edge of the one before, the way Sources\Container\Rows.lua chains the
--     shared icon row: the mark's cell is size + gap + 1 along the row, and the next container starts one unit BACK of the
--     previous one's edge. A container with no mark is kept 1 unit long by the game (Rows.lua relies on the same), so it takes
--     no room; one with a mark is size + gap long. No size is read and nothing is moved by Lua after setup.
-- Cost: a container is a few tens of KB and a few ms to make, once. N = 20 plates covers a dungeon pull and most raid pulls;
-- Blizzard shows up to 40 plates, tokens above K.CAP are counted but get no mark (K.skips.nocontainer).
-- Odometer (T-825): K.ChainEnd() (the last container) and K.Cell() (size + gap) let the display hang a digit strip on the chain's
-- far edge, which the game slides one cell per Doomed enemy (formula at K.ChainEnd). Nothing secret is read.
-- Display API (for the Stylist): K.Count(), K.OnChange(fn), K.Attach(host, { size, gap, grow = "RIGHT"|"LEFT"|"UP"|"DOWN" })
-- (out of combat: parents the containers to host, anchors the first one to host's matching corner, chains the rest, applies
-- size and gap; calling it again re-applies), K.Marks() (the containers, in plate order). Centred rows are NOT done: the start
-- of a centred row is half the row's secret width, which Rows.lua finds with measuring clones (one more container per mark here).
-- Settings: NS.db.debuffCount = { enabled } (nil = on); the entry per spec is NS.DEBUFF_COUNT in Sources\Catalog.lua.
-- Command: /ncdm doom (state).
local _, NS = ...

local K = {}
NS.DebuffCount = K

local G = _G
local issecret = issecretvalue or function() return false end

NS.DEFAULTS.debuffCount = { enabled = true }

K.CAP = 20                      -- containers made (nameplate1 .. nameplateCAP)
K.skips = {}                    -- reason -> times something was left out (plain counters, shown by /ncdm doom)
local KEY = "ncdm_doom_1"      -- the aura group's key in every container

local plates = {}               -- token -> true, for every plate unit now shown
local nPlates = 0
local count = 0
local boxes = {}                -- i -> { box = AuraContainer, sig = filter signature }
local made = 0
local listeners = {}
local specEntry, specID
local pending, attached = false, nil
local cur = { size = 16, gap = 2, grow = "RIGHT" }     -- what Attach was last given (plain numbers and a direction)
local activeNow = false         -- the spec has an entry and the feature is on (set by Refresh)
local platesOn = false

local function Skip(reason) K.skips[reason] = (K.skips[reason] or 0) + 1 end

local function Num(v) return type(v) == "number" and not issecret(v) and v == v and v or nil end

local function Safe(what, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then NS.Error("debuff count " .. what, err) end
    return ok
end

local function Enabled()
    local db = NS.db and NS.db.debuffCount
    return not (type(db) == "table" and db.enabled == false)
end

local function SpecID()
    local ok, idx = pcall(G.GetSpecialization or function() end)
    if not ok or not Num(idx) then return nil end
    local ok2, id = pcall(G.GetSpecializationInfo or function() end, idx)
    return ok2 and Num(id) or nil
end

-- the token's index when it is a plain "nameplateN" string
local function PlateIndex(unit)
    if type(unit) ~= "string" or issecret(unit) then return nil end
    return tonumber(unit:match("^nameplate(%d+)$"))
end

----------------------------------------------------------------------------
-- The count
----------------------------------------------------------------------------

local function Plain(ok, v)
    if not ok or issecret(v) then Skip("secret") return false end
    return v == true
end

local function Recount()
    pending = false
    local n = 0
    for unit in pairs(plates) do
        if Plain(pcall(G.UnitCanAttack, "player", unit)) and Plain(pcall(G.UnitAffectingCombat, unit)) then
            n = n + 1
        end
    end
    if n ~= count then
        count = n
        for _, fn in ipairs(listeners) do Safe("listener", fn, n) end
    end
end

-- at most one recount per 0.2 s
local function Request()
    if pending then return end
    pending = true
    C_Timer.After(0.2, Recount)
end

function K.Count() return count end

function K.OnChange(fn)
    if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

----------------------------------------------------------------------------
-- The marks
----------------------------------------------------------------------------

local function Filters(entry)
    local set = {}
    for _, id in ipairs(entry.spellIDs) do
        if Num(id) then set[id] = true end
    end
    return "HARMFUL|PLAYER", { includeSpellIDs = set, isFromPlayerOrPlayerPet = true }
end

local function Sig(entry) return table.concat(entry.spellIDs, ",") end

-- the geometry of one grow direction: the flow anchor corner and growth, the cell, and how a container hangs from the one
-- before (corner / the edge of the previous / the one unit taken back). The cell is size + gap + 1 along the row (the +1 is
-- what the game keeps an empty container, taken back by the chain offset), size across it.
local GROW = {
    RIGHT = { corner = "TOPLEFT", far = "TOPRIGHT", dx = -1, dy = 0, h = "Right", v = "Down", along = "w" },
    LEFT = { corner = "TOPRIGHT", far = "TOPLEFT", dx = 1, dy = 0, h = "Left", v = "Down", along = "w" },
    DOWN = { corner = "TOPLEFT", far = "BOTTOMLEFT", dx = 0, dy = 1, h = "Right", v = "Down", along = "h" },
    UP = { corner = "BOTTOMLEFT", far = "TOPLEFT", dx = 0, dy = -1, h = "Right", v = "Up", along = "h" },
}

local function LayoutOptions()
    local w, h = cur.size, cur.size
    if GROW[cur.grow].along == "w" then w = w + cur.gap + 1 else h = h + cur.gap + 1 end
    return {
        forceNewLine = false, lineSpacing = 0, groupLineSpacing = 0, groupSpacing = 0, elementSpacing = 0,
        elementWidth = w, elementHeight = h, layoutIndex = 1,
    }, w
end

-- the container's own flow settings (the calls Sources\Container\Buttons.lua ApplyFlow makes); out of combat
local function FlowSetup(box)
    local g = GROW[cur.grow]
    local Dir, Axis = AnchorUtil.FlowDirection, AnchorUtil.FlowLayoutAxis
    if Axis and box.SetFlowLayoutAxis then box:SetFlowLayoutAxis(Axis.Horizontal) end
    box:SetFlowLayoutAnchorPoint(g.corner)
    box:SetFlowLayoutGrowthDirection(Dir[g.h], Dir[g.v])
    local _, w = LayoutOptions()
    box:SetFlowLayoutMaximumLineSize(w + 1)
end

local function InitButton(button)
    if button.EnableMouse then button:EnableMouse(false) end
    button:SetSize(cur.size, cur.size)
    local tex = button:CreateTexture(nil, "ARTWORK")
    tex:SetAllPoints()
    button:SetIcon(tex)
end

local function MakeBox(i, entry)
    local box = CreateFrame("AuraContainer", "NairodCDM_Doom" .. i, attached or UIParent, "CustomAuraContainerTemplate")
    if type(box.AddAuraGroup) ~= "function" then error("no AddAuraGroup on the container") end
    box:SetUnit("nameplate" .. i)
    pcall(box.EnableMouse, box, false)
    FlowSetup(box)
    local filter, cand = Filters(entry)
    box:AddAuraGroup(KEY, filter, {
        maxFrameCount = 1,
        candidateFilters = cand,
        initializeFrame = InitButton,
        layout = (LayoutOptions()),
    })
    if not attached then box:Hide() end         -- nothing to hang from yet
    boxes[i] = { box = box, sig = Sig(entry) }
    made = made + 1
end

-- anchors, flow and cell of every container for `cur`; out of combat, after AddAuraGroup (a container is only anchored to
-- another once it has its group, as Apply.lua does)
local function Layout()
    if not attached then return end
    local g = GROW[cur.grow]
    local lo = LayoutOptions()
    local prev
    for i = 1, K.CAP do
        local b = boxes[i]
        if b then
            local box = b.box
            Safe("layout", function()
                FlowSetup(box)
                box:SetAuraGroupLayout(KEY, lo)
                -- a button already made takes the new size (a later one gets it in InitButton)
                local okC, n = pcall(box.GetAuraGroupFrameCount, box, KEY)
                if okC and type(n) == "number" then
                    for k = 1, n do
                        local okB, button = pcall(box.GetAuraGroupFrame, box, KEY, k)
                        if okB and button then button:SetSize(cur.size, cur.size) end
                    end
                end
                box:ClearAllPoints()
                if prev then
                    box:SetPoint(g.corner, prev, g.far, g.dx, g.dy)
                else
                    box:SetPoint(g.corner, attached, g.corner, 0, 0)
                end
            end)
            prev = box
        end
    end
end

-- the containers, in plate order (each one IS a mark: it takes no room when its enemy has no Doom of yours)
function K.Marks()
    local list = {}
    for i = 1, K.CAP do
        if boxes[i] then list[#list + 1] = boxes[i].box end
    end
    return list
end

-- The plain length one Doomed enemy adds to the chain: the mark size + the gap (the exact step the far edge moves per mark).
function K.Cell() return cur.size + cur.gap end

-- The LAST container of the chain (#K.CAP), a plain frame reference; nil until all of them are made and Attach has run. Its far
-- edge moves by one K.Cell() per Doomed enemy, with no read by us (the game resizes the chain). Geometry (T-825), a container
-- is 1 unit long when empty and Cell + 1 with a mark, and each link takes 1 unit back (GROW.dx / dy), so for grow = "UP":
--   top edge of ChainEnd() = host BOTTOM + count * K.Cell() + 1      (count = enemies with your Doom; 0 -> host BOTTOM + 1)
-- (container 1 sits on the host's BOTTOMLEFT, y offset 0; the sum of the container lengths minus the K - 1 units taken back).
-- The same holds along the other directions from the host's matching edge. Never read its size or position: they are secret.
function K.ChainEnd()
    if attached == nil or made < K.CAP then return nil end
    local b = boxes[K.CAP]
    return b and b.box or nil
end

local function ShowMarks(on)
    on = on and attached ~= nil
    for _, b in pairs(boxes) do
        Safe("show", function()
            pcall(b.box.SetAuraGroupEnabled, b.box, KEY, on)
            if on then b.box:Show() else b.box:Hide() end
        end)
    end
end

-- Attach(host, { size, gap, grow }); out of combat only (false when it could not be done now). A function in place of the
-- table (the first form of this API) is read as "defaults", its fields as a table when it has them.
function K.Attach(host, opts)
    if InCombatLockdown() then Skip("attach in combat") return false end
    if type(host) ~= "table" then return false end
    local o = type(opts) == "table" and opts or {}
    cur.size = Num(o.size) or cur.size
    cur.gap = Num(o.gap) or cur.gap
    if GROW[o.grow] then cur.grow = o.grow end
    attached = host
    for _, b in pairs(boxes) do Safe("attach", b.box.SetParent, b.box, host) end
    Layout()
    ShowMarks(activeNow)
    for _, b in pairs(boxes) do pcall(b.box.UpdateAllAuras, b.box) end
    return true
end

-- make what is missing, and give an existing box a changed id list; out of combat only
local function Build()
    if not specEntry then return end
    local ready = NS.Containers and NS.Containers.Ready and NS.Containers.Ready()
    if not ready then Skip("no container") return end
    local sig = Sig(specEntry)
    for _, b in pairs(boxes) do
        if b.sig ~= sig then
            local filter, cand = Filters(specEntry)
            local ok = Safe("filter", function()
                b.box:SetAuraGroupFilterString(KEY, filter)
                b.box:SetAuraGroupCandidateFilters(KEY, cand)
            end)
            if ok then b.sig = sig end
        end
    end
    for i = made + 1, K.CAP do
        local ok, err = pcall(MakeBox, i, specEntry)
        if not ok then
            if NS.Containers.Refused and NS.Containers.Refused(err) then Skip("refused") else NS.Error("debuff count box", err) end
            return
        end
    end
end

----------------------------------------------------------------------------
-- State: which spec, plates on or off
----------------------------------------------------------------------------

local ev = CreateFrame("Frame")

local function Scan()
    plates, nPlates = {}, 0
    for i = 1, 40 do
        local u = "nameplate" .. i
        local ok, ex = pcall(G.UnitExists, u)
        if ok and not issecret(ex) and ex == true then plates[u] = true; nPlates = nPlates + 1 end
    end
end

local function SetPlateEvents(on)
    if on == platesOn then return end
    platesOn = on
    for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UNIT_FLAGS", "UNIT_THREAT_LIST_UPDATE",
        "PLAYER_REGEN_DISABLED" }) do
        pcall(on and ev.RegisterEvent or ev.UnregisterEvent, ev, e)
    end
    if on then Scan() else plates, nPlates = {}, 0 end
end

local owed = false

-- spec, enabled flag and containers; the Show / Hide and Build parts wait for the end of combat
local function Refresh()
    specID = SpecID()
    specEntry = specID and NS.DEBUFF_COUNT and NS.DEBUFF_COUNT[specID] or nil
    local on = specEntry ~= nil and Enabled()
    SetPlateEvents(on)
    if InCombatLockdown() then owed = true else
        owed = false
        activeNow = on
        if on then Build() end
        if on then Layout() end
        ShowMarks(on)
    end
    if on then
        for _, b in pairs(boxes) do pcall(b.box.UpdateAllAuras, b.box) end
        Request()
    elseif count ~= 0 then
        count = 0
        for _, fn in ipairs(listeners) do Safe("listener", fn, 0) end
    end
end

ev:SetScript("OnEvent", function(_, event, unit)
    if event == "NAME_PLATE_UNIT_ADDED" or event == "NAME_PLATE_UNIT_REMOVED" then
        local i = PlateIndex(unit)
        if not i then Skip("secret") return end
        if event == "NAME_PLATE_UNIT_ADDED" then
            if not plates[unit] then plates[unit] = true; nPlates = nPlates + 1 end
        elseif plates[unit] then
            plates[unit] = nil
            nPlates = nPlates - 1
        end
        local b = boxes[i]
        if b then pcall(b.box.UpdateAllAuras, b.box) else Skip("nocontainer") end
        Request()
    elseif event == "UNIT_FLAGS" or event == "UNIT_THREAT_LIST_UPDATE" then
        if type(unit) == "string" and not issecret(unit) and plates[unit] then Request() end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if owed then Refresh() else Request() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        Request()
    else
        -- PLAYER_ENTERING_WORLD, PLAYER_SPECIALIZATION_CHANGED, PLAYER_TALENT_UPDATE
        Refresh()
    end
end)
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_TALENT_UPDATE",
    "PLAYER_REGEN_ENABLED" }) do
    pcall(ev.RegisterEvent, ev, e)
end

-- the options part: after the enabled flag changed
function K.Refresh() Refresh() end

----------------------------------------------------------------------------
-- /ncdm doom
----------------------------------------------------------------------------

function K.Command()
    local ids = specEntry and table.concat(specEntry.spellIDs, ",") or "none"
    NS.Print("doom counter: " .. (Enabled() and "on" or "off") .. ", spec " .. tostring(specID) .. ", entry " ..
        (specEntry and ("icon " .. specEntry.icon .. " ids " .. ids) or "none (idle)") .. ", enemies in combat " .. count)
    NS.Print("doom plates seen " .. nPlates .. ", containers " .. made .. "/" .. K.CAP .. ", attached " ..
        tostring(attached ~= nil) .. ", plate events " .. tostring(platesOn) .. ", cell " .. K.Cell() .. " (" .. cur.grow ..
        "), chain end " .. (K.ChainEnd() and "yes" or "no"))
    local parts = {}
    for reason, n in pairs(K.skips) do parts[#parts + 1] = reason .. " " .. n end
    table.sort(parts)
    -- the display's own state (Render\DebuffCountFrame.lua, loaded after this file: read now, at command time)
    local st = NS.DoomFrame and NS.DoomFrame.state
    NS.Print("doom display: " .. ((type(st) == "string" and not issecret(st)) and st or "not loaded"))
    NS.Print("doom skips: " .. (#parts > 0 and table.concat(parts, ", ") or "none"))
end

local prev = SlashCmdList.NAIRODCDM
if type(prev) == "function" then
    rawset(SlashCmdList, "NAIRODCDM", function(msg)
        local m = (msg or ""):lower():match("^%s*(.-)%s*$")
        if m == "doom" then
            K.Command()
        else
            prev(msg)
        end
    end)
end
