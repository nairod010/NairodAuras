-- StyleDesigner (T-277, My Style c1): the widget that edits a My Style (UI/Styles.lua) with a live
-- preview. Hosted by the Options window's "Style designer" page; the welcome window can host it
-- later (opts.compact). It keeps a WORKING COPY of a style and never writes the profile or a saved
-- style until Save / Save as (NS.Styles.Save), or applies the copy to a spec (NS.Styles.Apply, with
-- Undo). Nothing is saved by the widget itself and no group is touched while you edit.
--
--   local d = NS.StyleDesigner.New(parent, opts)
--     opts.width    the widget's width (default 790)
--     opts.compact  a smaller layout for the welcome window (reserved: not used yet)
--     opts.spec     function() -> the spec tag the designer works for (default NS.SpecKey)
--     opts.owner    the frame the dialogs belong to (default: the widget)
--     opts.onSave   function(name): called after a style was saved
--   d.frame, d.height         place it with d.frame:SetPoint(...)
--   d:Load(key)               start from "blank" | "current" | "s:<style name>" (a preset is "s:clean"
--                             / "s:compact"); asks "Discard your changes?" when it has unsaved changes
--   d:IsDirty()               unsaved changes
--   d:GetStyle()              a copy of the working style
--
-- The working style is the shape of UI/Styles.lua (slots with sizes at k = 1, res / cast / gcd, ...). The
-- controls show sizes at the screen's size (x Looks.ScreenFactor()) and store them at k = 1, as
-- S.Capture does. The preview is NS.Preview.NewLayout (the welcome window's big layout) drawn from the
-- four main slots (Essential, Utility, Buffs, Tracked bars) and the res / cast / gcd values; the extra
-- groups are shown as small chips under it. (T-284) Dragging a row of the preview (Essential, Utility, Buffs,
-- Tracked bars) sets that slot's place: { point = "CENTER", relTo = "res", relPoint = "CENTER", x, y }, the row's
-- centre from the centre of the top resource bar in real UI units (not scaled by the screen factor).
-- A place on the screen or on another slot is kept, drawn at the automatic spot, until it is dragged.
local ADDON, NS = ...
local UI = NS.UI
local C = UI.C

local SD = {}
NS.StyleDesigner = SD

local ROLE_NAME = { essential = "Essential", utility = "Utility", buffs = "Buffs", bars = "Tracked bars",
    extraIcons = "Extra icons", extraBars = "Extra bars" }
local MAIN_ROLES = { "essential", "utility", "buffs", "bars" }
local MAX_SLOTS = 20
local MAIN_SET = { essential = true, utility = true, buffs = true, bars = true }
-- the preview's rows (Preview o.places keys) and the main slot roles they belong to
local ROW_ROLE = { main = "essential", utility = "utility", buffs = "buffs", tracked = "bars" }
local ROW_NAME = { main = "Essential", utility = "Utility", buffs = "Buffs", tracked = "Tracked bars" }
local TEXT_NAME = { time = "Time text", stacks = "Stack count", name = "Name" }
local function Round(v) return math.floor(v + 0.5) end
local function Clamp60(v) return math.max(-60, math.min(60, v)) end     -- like the Text tab's sliders
local SNAP, MOVE_MIN = 6, 3                                      -- px: snap distance; a drag starts after this
local HINT = "Drag a row to place it, its highlighted edge to change the way it grows, its corner to resize it. Right-click an empty spot or use + to add a group."

-- T-293: the grow-direction edges and the resize corner of a group in the preview
local GRIP_T, CORNER = 2, 8                                      -- the edge strip's thickness, the corner handle's size
local ARROW_TEX = "Interface\\ChatFrame\\ChatFrameExpandArrow"   -- (points right)
-- every style key a handle can change (all put back when a drag is cancelled)
local GRIP_KEYS = { "growH", "growV", "grow", "perRow", "iconSize", "iconWidth", "iconHeight", "width", "height" }
local GROW_TEXT = { RIGHT = "Grows right", LEFT = "Grows left", CENTER = "Grows from the center",
    UP = "Grows up", DOWN = "Grows down" }
local function Inside(x, y, w, h, mx, my) return mx >= x and mx <= x + w and my >= y and my <= y + h end

-- T-297: the bars with a texture of their own in "Each bar" (a resource bar's is res["key.texture"]; cast and gcd
-- keep theirs in work.cast / work.gcd), and whether the spec played shows each one
local TEX_BARS = { { key = "power", label = "Power bar" }, { key = "class", label = "Class resource" },
    { key = "mana", label = "Extra mana bar" }, { key = "stagger", label = "Stagger" },
    { key = "souls", label = "Soul Fragments" }, { key = "salvo", label = "Arcane Salvo" },
    { key = "doomwinds", label = "Doom Winds" }, { key = "dominion", label = "Dominion of Argus" },
    { key = "cast", label = "Cast bar" }, { key = "gcd", label = "GCD bar" } }
local TEX_ROWS = math.ceil(#TEX_BARS / 2)
local TEX_HAS = { class = "ClassPower", mana = "HasExtraMana", stagger = "HasStagger", souls = "HasSouls",
    salvo = "HasSalvo", doomwinds = "HasDoomWinds", dominion = "HasDominion" }
local function TexBarHas(key)
    local fn = TEX_HAS[key]
    if not fn then return true end                  -- (power, cast and GCD: always)
    local R = NS.Resources
    if not (R and R[fn]) then return false end
    local ok, v = pcall(R[fn])
    return ok and v ~= nil and v ~= false
end

-- T-298: the resource bars' widths (one for all), and their texts: the field that says whether the text shows
-- ("<bar>.text" / "class.showText" / "dominion.count"), the mode that shows it, and which have a side
local RES_WIDTH_BARS = { "power", "class", "mana", "stagger", "souls", "salvo", "doomwinds", "dominion" }
local TEXT_POS_BARS = { power = true, class = true, mana = true, stagger = true, souls = true, salvo = true }
local TEXT_BARS = { { key = "power", label = "Power bar" }, { key = "class", label = "Class resource" },
    { key = "mana", label = "Extra mana bar" }, { key = "stagger", label = "Stagger" },
    { key = "souls", label = "Soul Fragments" }, { key = "salvo", label = "Arcane Salvo" },
    { key = "dominion", label = "Dominion of Argus" } }
local TEXT_ON = { power = "auto", mana = "auto", stagger = "value", souls = "full", salvo = "full", class = true,
    dominion = "both" }
local TEXT_OFF = { class = false, dominion = "none" }          -- (the others: "none")
local function TextField(bar)
    return bar == "class" and "class.showText" or (bar == "dominion" and "dominion.count" or (bar .. ".text"))
end
-- a scaled size's key: "souls.height" / "salvo.width" ... scale like "height" / "width" (the Styles keys scale at Apply)
local function ScaleKey(key)
    if type(key) ~= "string" then return key end
    if NS.Looks.SCALED[key] then return key end
    if key:find("%.height$") then return "height" end
    if key:find("%.width$") then return "width" end
    return key
end

local ROLE_ROW = {}                                            -- the same, the other way
for row, role in pairs(ROW_ROLE) do ROLE_ROW[role] = row end

-- How a slot's place reads: "auto" (none), "res" (centred on the top resource bar: drawn and
-- draggable here; returns the place too; T-286: p.alt = { relTo = a main slot, x, y } is the fallback
-- for a spec with no resource bar), "row" (centred on another main slot: a style dragged with no
-- bar; drawn from that row), "screen" (on screen or next to an extra group: kept as it is, drawn at
-- the automatic spot until it is dragged) or "other" (on a bar with other corners: the same).
local function Centred(p)
    local pt = p.point or "CENTER"
    return pt == "CENTER" and (p.relPoint or pt) == "CENTER" and type(p.x) == "number" and type(p.y) == "number"
end
-- (PlaceState / AltRow / PlaceText are in SD.New: T-287 an extra group can be a row too, and which
-- rows exist depends on the style being edited)

-- the designer's own state for the session (not saved with a style): the preview size in % and
-- whether the extra groups are drawn in the preview
local SESS = { pct = 100, extras = false }
local PCT_MIN, PCT_MAX = 70, 150
local LAY_BASE_H = 360              -- the drawing area's height at 100 % (its width is the page's)

local function Lib() return NS.Looks end
local function Sty() return NS.Styles end
local function Copy(v)
    if type(v) ~= "table" then return v end
    return NS.CopyTable(v)
end
local function Free() return not InCombatLockdown() end

-- the values the screen shows for a stored (k = 1) one, and back
local function Shown(v, key)
    local L = Lib()
    if type(v) == "number" and L.SCALED[key] then return L.Scaled(v, L.ScreenFactor(), key) end
    return v
end
local function Stored(v, key)
    local L = Lib()
    if type(v) == "number" and L.SCALED[key] then
        local k = L.ScreenFactor()
        if k ~= 1 then return math.floor(v / k + 0.5) end
    end
    return v
end

-- a table with its sizes scaled for the preview (a copy)
local function ScaledCopy(t)
    local L = Lib()
    local out = {}
    for key, v in pairs(t or {}) do
        if type(v) == "table" then out[key] = Copy(v) else out[key] = Shown(v, ScaleKey(key)) end
    end
    return out
end

local function SizeOf(st)
    return math.max(st.iconWidth or st.iconSize or 36, st.iconHeight or st.iconSize or 36)
end

----------------------------------------------------------------------------
-- Starting points
----------------------------------------------------------------------------

-- a preset's sizeRule ("utility" / "buffs") becomes explicit sizes, and the copy is a designed style
-- ("capture"): its layout keys (grow, per row) are then applied to the groups it is applied to
local function Resolve(style)
    local L = Lib()
    local by = {}
    for _, s in ipairs(style.slots or {}) do if not by[s.role] then by[s.role] = s end end
    local ess = by.essential and by.essential.style
    for _, s in ipairs(style.slots or {}) do
        if s.sizeRule == "utility" and s.style then
            local base = ess or s.style
            L.SetIconSize(s.style, math.max(12, SizeOf(base) - 5))
        elseif s.sizeRule == "buffs" and s.style then
            L.SetIconSize(s.style, L.BuffSize(SizeOf(ess or s.style)))
        end
        s.sizeRule = nil
    end
    style.from = "capture"
    style.name = nil
    return style
end

local function BlankStyle()
    local style = Sty().Preset("clean")
    if not style then return nil end
    style.slots = {}
    style.from = "blank"
    style.name = nil
    return style
end

----------------------------------------------------------------------------
-- The widget
----------------------------------------------------------------------------

function SD.New(parent, opts)
    opts = opts or {}
    local W = opts.width or 790
    local D = {}
    local root = CreateFrame("Frame", nil, parent)
    root:SetSize(W, 10)
    D.frame = root
    local function Spec() return opts.spec and opts.spec() or NS.SpecKey() end

    local work                 -- the working style
    local baseName             -- the saved style it was loaded from (Save overwrites it), or nil
    local baseLabel = ""       -- what it started from, for the title line
    local dirty = false
    local sel = 1              -- the picked slot (an index) or "res"
    local part = "res"         -- which of the three bar sets "res" edits: res | cast | gcd
    local useDefault = true
    local msg = ""
    local needPaint = true

    local function Say(text, bad)
        msg = bad and ("|cffff8080" .. text .. "|r") or ("|cff55ff55" .. text .. "|r")
    end
    local function Why(why)
        if why == "in combat" then return "Not in combat. Try again when it ends." end
        return "Couldn't do that now (" .. tostring(why) .. ")."
    end
    local function Mark()
        dirty = true
        needPaint = true
        msg = ""
    end
    local function Ask(title, text, accept, fn, danger)
        UI.Dialog({
            owner = opts.owner or root, title = title, text = text, accept = accept, cancel = "Cancel",
            danger = danger, onAccept = function() fn() UI.RefreshAll() end,
        })
    end

    local function Slot() return type(sel) == "number" and work and work.slots[sel] or nil end
    local function SlotStyle() local s = Slot(); return s and s.style or nil end

    ------------------------------------------------------------------------
    -- The preview's rows (T-284, T-287). A row is one of the four main slots ("main", "utility", "buffs",
    -- "tracked") or, with "Show extra groups in the preview" on, an extra group ("x:<slot id>"; a noBuild
    -- slot only holds a look and is never a row). A place's relTo names a row: the main slot's role or
    -- the extra slot's id.
    ------------------------------------------------------------------------
    local function RowOf(slot)
        if type(slot) ~= "table" then return nil end
        if MAIN_SET[slot.role] then return ROLE_ROW[slot.role] end
        if (slot.role == "extraIcons" or slot.role == "extraBars") and not slot.noBuild and slot.id then
            return "x:" .. tostring(slot.id)
        end
    end
    local function SlotOfRow(row)
        if not (work and type(row) == "string") then return nil end
        if ROW_ROLE[row] then return Sty().SlotsByRole(work)[ROW_ROLE[row]] end
        for _, s in ipairs(work.slots) do
            if RowOf(s) == row and not MAIN_SET[s.role] then return s end
        end
    end
    local function RowOfRel(rel)
        if ROLE_ROW[rel] then return ROLE_ROW[rel] end
        if type(rel) == "string" then
            for _, s in ipairs(work and work.slots or {}) do
                if s.id == rel and not MAIN_SET[s.role] and RowOf(s) then return RowOf(s) end
            end
        end
    end
    local function RelOfRow(row)
        if ROW_ROLE[row] then return ROW_ROLE[row] end
        local s = SlotOfRow(row)
        return s and s.id
    end
    local function RowName(row)
        if ROW_NAME[row] then return ROW_NAME[row] end
        local s = SlotOfRow(row)
        if not s then return "Group" end
        return (ROLE_NAME[s.role] or s.role) .. " " .. (tostring(s.id or ""):gsub("^extra", ""))
    end

    -- How a slot's place reads: "auto" (none), "res" (centred on the top resource bar: drawn and
    -- draggable here; returns the place too; T-286: p.alt = { relTo, x, y } is the fallback for a spec with
    -- no resource bar), "row" (centred on another row: a style dragged with no bar; the row key is the
    -- third value), "screen" (on screen or on a group that isn't a row: kept as it is, drawn at the
    -- automatic spot until it is dragged) or "other" (on a bar with other corners: the same).
    local function PlaceState(slot)
        local p = slot and slot.place
        if type(p) ~= "table" or p.auto then return "auto" end
        if p.relTo == "res" then
            return Centred(p) and "res" or "other", p
        end
        local row = RowOfRel(p.relTo)
        if row then return Centred(p) and "row" or "other", p, row end
        return "screen"
    end
    -- the fallback row of a "res" place (a row key), or nil
    local function AltRow(p)
        local a = type(p) == "table" and p.alt
        if type(a) == "table" and type(a.x) == "number" and type(a.y) == "number" then return RowOfRel(a.relTo) end
    end
    local function PlaceText(slot)
        local state, p, row = PlaceState(slot)
        if state == "auto" then return "Automatic" end
        if state == "res" then
            local alt = AltRow(p)
            return alt and ("Custom (from the resource bar; else from " .. RowName(alt) .. ")") or "Custom (dragged)"
        end
        if state == "row" then return "Custom (from " .. RowName(row) .. ")" end
        return "Custom (on screen)"
    end

    ------------------------------------------------------------------------
    -- Loading
    ------------------------------------------------------------------------
    local function Take(style, name, label)
        work = style
        baseName, baseLabel = name, label
        dirty, msg = false, ""
        sel = (#work.slots > 0) and 1 or "res"
        needPaint = true
    end
    local function Load(key)
        local S = Sty()
        if not S or not Lib() then return end
        if key == "blank" then
            local st = BlankStyle()
            if st then Take(st, nil, "Blank") end
        elseif key == "current" then
            local ok, st = pcall(S.Capture, Spec())
            if ok and type(st) == "table" then Take(Resolve(st), nil, "my current setup") end
        elseif type(key) == "string" and key:sub(1, 2) == "s:" then
            local name = key:sub(3)
            local st = S.Get(name)
            if not st then Say("There is no style called \"" .. name .. "\".", true) return end
            local preset = S.PRESETS[name:lower()] ~= nil
            Take(Resolve(st), (not preset) and name or nil, preset and (name:sub(1, 1):upper() .. name:sub(2)) or name)
            if not preset then work.name = name end
        end
        UI.RefreshAll()
    end
    function D:Load(key)
        if dirty then
            Ask("Discard your changes?", "The style you are editing has changes that are not saved. Start again and lose them?",
                "Discard", function() Load(key) end, true)
        else
            Load(key)
        end
    end
    function D:IsDirty() return dirty end
    function D:GetStyle() return Copy(work) end

    ------------------------------------------------------------------------
    -- Top: Start from
    ------------------------------------------------------------------------
    local startLbl = UI.Text(root, "Start from", 12, C.text)
    startLbl:SetPoint("TOPLEFT", 0, -5)
    -- (a menu of commands, not a state: it always reads the same)
    local startDD = UI.MenuButton(root, 270, "Pick a starting point...", function(menu)
        menu:CreateButton("Blank (no groups)", function() D:Load("blank") end)
        menu:CreateButton("Copy my current setup", function() D:Load("current") end)
        local S = Sty()
        if S then
            for _, e in ipairs(S.List()) do
                local label = e.preset and (e.name:sub(1, 1):upper() .. e.name:sub(2) .. " (built-in)") or e.name
                menu:CreateButton(label, function() D:Load("s:" .. e.name) end)
            end
        end
    end)
    startDD:SetPoint("TOPLEFT", 84, -2)
    startDD:Refresh()
    local titleFS = UI.Text(root, "", 12, C.dim)
    titleFS:SetPoint("LEFT", startDD, "RIGHT", 14, 0)
    titleFS:SetPoint("RIGHT", root, "RIGHT", 0, 0)
    titleFS:SetJustifyH("LEFT")
    titleFS:SetWordWrap(false)

    ------------------------------------------------------------------------
    -- Left: the live preview
    ------------------------------------------------------------------------
    -- T-287: the preview runs across the page (the list and the controls are under it). The drawing
    -- area is the page's width (W - 12) x layH: LAY_BASE_H (360) at 100 %, the "Preview size" slider
    -- scales it (and the largest scale of the drawing, maxScale 1.3 at 100 %).
    local PV_W, PV_TOP = W, -66
    -- (T-291) a "screen map" in the right corner of the box: where the block of resource bars sits on the screen
    local MAP_W, MAP_H = 160, 90
    local layW = PV_W - 12 - MAP_W - 8
    local RevealControls                    -- (defined with the controls, below)
    local layH = math.floor(LAY_BASE_H * SESS.pct / 100)
    local HEAD_H, STRIP_H, HINT_H = 16, 50, 22
    local PV_MAX_H = HEAD_H + math.floor(LAY_BASE_H * PCT_MAX / 100) + STRIP_H + 8     -- (the page is sized for the biggest)
    local pbox = CreateFrame("Frame", nil, root)
    pbox:SetPoint("TOPLEFT", 0, PV_TOP)
    pbox:SetSize(PV_W, HEAD_H + layH + STRIP_H + 8)
    UI.Tex(pbox, "BACKGROUND", C.field):SetAllPoints()
    UI.Outline(pbox, C.line)
    UI.Text(pbox, "PREVIEW", 9, C.dim):SetPoint("TOPLEFT", 8, -6)
    local lay
    local hit                               -- the drag layer (below)
    local drag                              -- the drag in progress (below): { key, kind, mx, my, rect, moved, ... }
    local PaintPlus                         -- (T-292) the dashed "+" box under the last row (below)
    local AddHere                           -- (T-292) add a group whose centre starts at a spot (after AddSlot)
    local strip = CreateFrame("Frame", nil, pbox)
    strip:SetPoint("BOTTOMLEFT", 6, 4)
    strip:SetSize(PV_W - 12, STRIP_H)
    local stripNote = UI.Text(strip, "", 10, C.dim)
    stripNote:SetPoint("TOPLEFT", 0, 0)
    local chips = {}
    -- (T-284) under the preview: what dragging a row does
    local hint = UI.Text(root, HINT, 10, C.dim)
    hint:SetPoint("TOPLEFT", pbox, "BOTTOMLEFT", 2, -4)
    hint:SetWidth(PV_W - 4)
    hint:SetWordWrap(true)
    local function ApplySize()
        layH = math.floor(LAY_BASE_H * SESS.pct / 100)
        pbox:SetHeight(HEAD_H + layH + STRIP_H + 8)
        if lay then lay.frame:SetSize(layW, layH) end
        if hit then hit:SetSize(layW, layH) end
        needPaint = true
    end
    -- the two preview controls over it: the extra groups toggle and the size
    local exTog = UI.Toggle(root, function() return SESS.extras end, function(v)
        SESS.extras = v == true
        needPaint = true
    end)
    exTog:SetPoint("TOPLEFT", 0, -36)
    local exLbl = UI.Text(root, "Show extra groups in the preview", 12, C.text)
    exLbl:SetPoint("LEFT", exTog, "RIGHT", 8, 0)
    local szSl = UI.Slider(root, PCT_MIN, PCT_MAX, 5, function() return SESS.pct end, function(v)
        SESS.pct = math.max(PCT_MIN, math.min(PCT_MAX, v))
        ApplySize()
    end, 170)
    szSl:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, -34)
    local szLbl = UI.Text(root, "Preview size (%)", 12, C.text)
    szLbl:SetPoint("RIGHT", szSl, "LEFT", -10, 0)
    UI.refreshers[#UI.refreshers + 1] = function()
        if root:IsVisible() then exTog:Refresh(); szSl:Refresh() end
    end
    -- what the last paint drew, for the drag layer: the rows' rectangles in the layer's own units
    -- (from its top left), the scale of the drawing in the box and its size
    local pvRects, pvScale, pvW, pvH = {}, 1, 0, 0
    local pvTexts = {}                      -- (T-288) the texts' hit rectangles, the same units
    local pvBars = {}                       -- (T-291) the bars' rectangles: cast, gcd, class, power, x1, x2, ...
    local pvBarIds = {}                     -- (T-298) which bar each of those is: "x1" = "souls", ...

    -- T-291: the screen map. The block of resource bars as a small rectangle on a 160 x 90 screen; drag it to
    -- set the style's resPos (snaps to the centre lines unless Shift is held).
    local smap = CreateFrame("Frame", nil, pbox)
    smap:SetPoint("TOPRIGHT", pbox, "TOPRIGHT", -6, -22)
    smap:SetSize(MAP_W, MAP_H)
    UI.Tex(smap, "BACKGROUND", { 0, 0, 0, 0.35 }):SetAllPoints()
    UI.Outline(smap, C.line)
    smap:EnableMouse(true)
    local mapLbl = UI.Text(pbox, "SCREEN: the resource bars' place", 9, C.dim)
    mapLbl:SetPoint("BOTTOMLEFT", smap, "TOPLEFT", 0, 3)
    local mapV = UI.Tex(smap, "ARTWORK", { 1, 1, 1, 0.14 })
    mapV:SetWidth(1)
    mapV:SetPoint("TOP")
    mapV:SetPoint("BOTTOM")
    local mapH = UI.Tex(smap, "ARTWORK", { 1, 1, 1, 0.14 })
    mapH:SetHeight(1)
    mapH:SetPoint("LEFT")
    mapH:SetPoint("RIGHT")
    local sblock = CreateFrame("Frame", nil, smap)
    sblock:SetFrameLevel(smap:GetFrameLevel() + 2)
    UI.Tex(sblock, "BACKGROUND", C.accentSoft):SetAllPoints()
    UI.Outline(sblock, C.accent)
    local mapNote = UI.Text(pbox, "", 10, C.dim)
    mapNote:SetPoint("TOPLEFT", smap, "BOTTOMLEFT", 0, -4)
    mapNote:SetWidth(MAP_W)
    mapNote:SetWordWrap(true)
    local function MapScale() return MAP_W / math.max(1, UIParent:GetWidth()) end
    -- the block's size in UI units: as wide as the bars, from the top of the highest to the bottom of the lowest
    local function BlockSize()
        local w, top, bot
        for key, r in pairs(pvBars) do
            if key ~= "cast" and key ~= "gcd" and pvScale > 0 then
                w = math.max(w or 0, r.w / pvScale)
                top, bot = math.min(top or r.y, r.y), math.max(bot or 0, r.y + r.h)
            end
        end
        if not w then return 240, 24 end
        return w, (bot - top) / pvScale
    end
    -- what the map shows: the drag, the style's own, the player's current one, else the default of the power bar
    local function MapPos()
        if drag and drag.resPos then return drag.resPos, true end
        if work and type(work.resPos) == "table" then return work.resPos, true end
        local S = Sty()
        local live = S and S.ResPos and S.ResPos()
        return live or { x = 0, y = -210 }, false
    end
    local function PaintMap()
        if not work then return end
        local p, set = MapPos()
        local ms = MapScale()
        local bw, bh = BlockSize()
        local w, h = math.max(4, bw * ms), math.max(3, bh * ms)
        sblock:ClearAllPoints()
        sblock:SetPoint("CENTER", smap, "TOPLEFT", MAP_W / 2 + p.x * ms, -(MAP_H / 2 - p.y * ms))
        sblock:SetSize(w, h)
        sblock:SetAlpha(set and 1 or 0.45)
        if not (drag and drag.kind == "map") then
            mapV:SetVertexColor(1, 1, 1, 0.14)
            mapH:SetVertexColor(1, 1, 1, 0.14)
        end
        mapNote:SetText(set and ("Block at X %d, Y %d"):format(Round(p.x), Round(p.y))
            or "Not set: each player keeps their own place. Drag the block to set it.")
    end

    -- T-282: the spec's real Cooldown Manager spells for the preview (names and icons from the catalog:
    -- not aura data). Read out of combat only: when the widget shows and when the spec changes, never on
    -- a tick. An unreadable list (in combat, no Manager) keeps the last one; with none the preview draws its samples.
    local cdm = {}                          -- { main =, utility =, buffs =, tracked = } lists of { name, icon }
    local cdmStale = true
    local CDM_KEYS = { main = "essential", utility = "utility", buffs = "buffs", tracked = "bars" }
    local CDM_MAX = 16
    local function ReadCdm()
        if InCombatLockdown() or not (NS.Layouts and NS.Layouts.Entries) then return end
        cdmStale = false
        if NS.Catalog and NS.Catalog.Dirty then NS.Catalog.Dirty() end
        for field, key in pairs(CDM_KEYS) do
            local ok, list = pcall(NS.Layouts.Entries, key)
            if ok and type(list) == "table" then
                local items = {}
                for _, e in ipairs(list) do
                    if #items >= CDM_MAX then break end
                    if type(e) == "table" then items[#items + 1] = { name = e.name, icon = e.icon } end
                end
                cdm[field] = items
            end
        end
    end
    local specEv = CreateFrame("Frame")
    pcall(specEv.RegisterUnitEvent, specEv, "PLAYER_SPECIALIZATION_CHANGED", "player")
    specEv:SetScript("OnEvent", function() cdmStale = true; needPaint = true end)

    local function ColorOf(c, d) return (type(c) == "table" and c) or d end
    -- the extra groups as small chips: a label, and sample icons or bars of their own style
    local function PaintChips()
        -- (T-287: with the extra groups drawn in the preview the strip is not needed)
        strip:SetShown(not SESS.extras)
        if SESS.extras then return end
        local n = 0
        local x = 0
        for _, s in ipairs(work.slots) do
            if s.role == "extraIcons" or s.role == "extraBars" then
                n = n + 1
                local ch = chips[n]
                if not ch then
                    ch = { frame = CreateFrame("Frame", nil, strip), tex = {} }
                    ch.label = UI.Text(ch.frame, "", 10, C.text)
                    ch.label:SetPoint("TOPLEFT", 0, -14)
                    chips[n] = ch
                end
                local st = s.style or {}
                local f = ch.frame
                f:ClearAllPoints()
                f:SetPoint("TOPLEFT", strip, "TOPLEFT", x, -12)
                f:SetSize(110, 34)
                f:Show()
                ch.label:SetText(ROLE_NAME[s.role] .. " " .. tostring(s.id or ""):gsub("^extra", ""))
                local border = ColorOf(st.borderColor, { 0, 0, 0, 1 })
                for i = 1, 4 do
                    local t = ch.tex[i]
                    if not t then
                        t = { edge = f:CreateTexture(nil, "ARTWORK"), fill = f:CreateTexture(nil, "OVERLAY") }
                        ch.tex[i] = t
                    end
                    if s.role == "extraIcons" then
                        local size = 16
                        t.edge:ClearAllPoints()
                        t.edge:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * (size + 3), 0)
                        t.edge:SetSize(size, size)
                        t.edge:SetColorTexture(border[1], border[2], border[3], st.border == false and 0 or 1)
                        t.fill:ClearAllPoints()
                        t.fill:SetPoint("TOPLEFT", t.edge, "TOPLEFT", 1, -1)
                        t.fill:SetPoint("BOTTOMRIGHT", t.edge, "BOTTOMRIGHT", -1, 1)
                        -- the i-th real icon (buffs, then Essential, then Utility); the question mark when none is known
                        local icon
                        local at = 0
                        for _, field in ipairs({ "buffs", "main", "utility" }) do
                            for _, e in ipairs(cdm[field] or {}) do
                                at = at + 1
                                if at == i then icon = e.icon end
                            end
                        end
                        t.fill:SetTexture(icon or 134400)
                        t.fill:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                        t.edge:Show()
                        t.fill:Show()
                    elseif i <= 2 then
                        local fc = ColorOf(st.fillColor, { 0.3, 0.65, 1, 1 })
                        t.edge:ClearAllPoints()
                        t.edge:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(i - 1) * 9)
                        t.edge:SetSize(100, 7)
                        t.edge:SetColorTexture(border[1], border[2], border[3], st.border == false and 0 or 1)
                        t.fill:ClearAllPoints()
                        t.fill:SetPoint("TOPLEFT", t.edge, "TOPLEFT", 1, -1)
                        t.fill:SetSize(i == 1 and 60 or 36, 5)
                        t.fill:SetColorTexture(fc[1], fc[2], fc[3], 1)
                        t.fill:SetTexCoord(0, 1, 0, 1)
                        t.edge:Show()
                        t.fill:Show()
                    else
                        t.edge:Hide()
                        t.fill:Hide()
                    end
                end
                x = x + 118
            end
        end
        for i = n + 1, #chips do chips[i].frame:Hide() end
        stripNote:SetText(n > 0 and "Extra groups (the layout above shows the four main ones):" or "")
    end

    -- the four main slots (and the res / cast / gcd values) as the welcome window's layout takes them
    local function LayoutCall()
        local L, S = Lib(), Sty()
        local k = L.ScreenFactor()
        local by = S.SlotsByRole(work)
        local function IconSt(slot)
            local st = L.StyleFor("clean", "icons")
            for key, v in pairs(slot.style or {}) do st[key] = Copy(v) end
            for key in pairs(L.SCALED) do
                if not key:find(".", 1, true) and type(st[key]) == "number" then st[key] = Shown(st[key], key) end
            end
            return st
        end
        local function BarSt(slot)
            local st = L.StyleFor("clean", "bars")
            for key, v in pairs(slot.style or {}) do st[key] = Copy(v) end
            for key in pairs(L.SCALED) do
                if not key:find(".", 1, true) and type(st[key]) == "number" then st[key] = Shown(st[key], key) end
            end
            return st
        end
        local ess, utl, buf, trk = by.essential, by.utility, by.buffs, by.bars
        local iconsOf = (ess and ess.display == "icons" and ess) or (utl and utl.display == "icons" and utl)
            or (buf and buf.display == "icons" and buf) or nil
        local si
        if iconsOf then
            si = IconSt(iconsOf)
            if iconsOf == ess then
                if utl and utl.display == "icons" then
                    si.utilityStep = math.max(0, SizeOf(si) - SizeOf(IconSt(utl)))
                end
            elseif iconsOf == utl then
                si.utilityStep = L.UtilityStep(k)
                L.SetIconSize(si, SizeOf(si) + si.utilityStep)
            end
            if buf and buf.display == "icons" then
                local b = IconSt(buf)
                si.buffW, si.buffH = b.iconWidth or b.iconSize, b.iconHeight or b.iconSize
            end
        else
            si = L.StyleFor("clean", "icons")
        end
        local o = {
            style = { icons = si, bars = trk and BarSt(trk) or L.StyleFor("clean", "bars"),
                res = ScaledCopy(work.res), cast = ScaledCopy(work.cast), gcd = ScaledCopy(work.gcd) },
            show = { main = ess ~= nil and ess.display == "icons", utility = utl ~= nil and utl.display == "icons",
                buffs = buf ~= nil and buf.display == "icons", tracked = trk ~= nil },
            lists = cdm,                -- (an empty or missing list: the preview's own samples)
            trackedAs = (trk and trk.display == "bars") and "bars" or "icons",
            castPlace = work.castPlace or "above",
            -- (T-291) a free cast bar at its spot from the top resource bar
            castPos = (work.castPlace == "free" and type(work.castPos) == "table") and work.castPos or nil,
            gcd = work.gcdOn == true,
            -- (T-302) the power bar as the style says (res["power.enabled"], on when the style has none)
            bars = { power = not (type(work.res) == "table" and work.res["power.enabled"] == false), cast = true,
                class = true },
            k = k, maxScale = 1.3 * SESS.pct / 100, box = { w = layW, h = layH },
        }
        -- (T-298) the texts of the cast bar and of every resource bar as the style says (and draggable); the bars
        -- the spec shows besides the power bar and the class resource; the style's own widths
        o.barTexts = true
        local extras = {}
        for _, key in ipairs({ "souls", "salvo", "mana", "stagger", "doomwinds" }) do
            if TexBarHas(key) then extras[#extras + 1] = { kind = "bar", id = key } end
        end
        if TexBarHas("dominion") then extras[#extras + 1] = { kind = "points", id = "dominion" } end
        o.extras = extras
        for _, bar in ipairs(RES_WIDTH_BARS) do
            local w = type(work.res) == "table" and work.res[bar .. ".width"]
            if type(w) == "number" then o.barW = Shown(w, "width") break end
        end
        local cw = type(work.cast) == "table" and work.cast.width
        if type(cw) == "number" then o.castW = Shown(cw, "width") end
        -- (T-284) a row with a place on the top resource bar is drawn there; any other place is kept
        -- but drawn at the automatic spot. (T-287) The place of a row of the preview: { x, y [, row, alt] }
        local function PlaceEntry(slot, row)
            local state, p, base = PlaceState(slot)
            if state == "res" then
                local e = { x = p.x, y = p.y }
                local alt = AltRow(p)
                if alt and alt ~= row then e.alt = { row = alt, x = p.alt.x, y = p.alt.y } end
                return e
            elseif state == "row" and base ~= row then
                return { x = p.x, y = p.y, row = base }
            end
        end
        local places = {}
        for row, role in pairs(ROW_ROLE) do places[row] = PlaceEntry(by[role], row) end
        o.places = places
        -- (T-293) how each row grows (the icons' growH / growV / perRow, the bars' grow): the preview draws
        -- the items from that side. A style with icons in columns (iconFlow) is drawn as before.
        local function GrowOf(slot)
            local st, d = slot and slot.style or {}, NS.DEFAULTS.style
            if st.iconFlow == "COLUMN" then return nil end
            if slot.display == "icons" then
                return { h = st.growH or d.growH or "RIGHT", v = st.growV or d.growV or "DOWN", per = st.perRow or d.perRow or 8 }
            end
            return { v = st.grow or d.grow or "DOWN" }
        end
        local grow = {}
        for row, role in pairs(ROW_ROLE) do grow[row] = by[role] and GrowOf(by[role]) or nil end
        o.grow = grow
        -- (T-288) the texts stand where the style's own text layout puts them; a style with none yet
        -- shows the player's current one (a copy: dragging a text starts the style's own from it)
        local own = type(work.looks) == "table" and work.looks.textLayout
        o.textLayout = type(own) == "table" and own or Copy(NS.db and NS.db.textLayout or NS.DEFAULTS.textLayout)
        -- (T-287) the extra groups, in the order of the style: 4 sample icons or 2 bars of their own style
        if SESS.extras then
            local groups, icons = {}, {}
            for _, field in ipairs({ "buffs", "main", "utility" }) do
                for _, e in ipairs(cdm[field] or {}) do icons[#icons + 1] = e end
            end
            for _, s in ipairs(work.slots) do
                local row = not MAIN_SET[s.role] and RowOf(s) or nil
                if row then
                    local isIcons = s.display == "icons"
                    groups[#groups + 1] = { key = row, display = isIcons and "icons" or "bars",
                        style = isIcons and IconSt(s) or BarSt(s), list = isIcons and icons or cdm.tracked,
                        place = PlaceEntry(s, row) }
                    grow[row] = GrowOf(s)
                end
            end
            o.groups = groups
        end
        local _, w, h = lay:Set(o)
        pvW, pvH = w or 0, h or 0
    end

    function D:Paint()
        if not (work and root:IsVisible()) then return end
        needPaint = false
        if cdmStale then ReadCdm() end          -- (out of combat only; in combat the last lists stay)
        if not lay then
            lay = NS.Preview.NewLayout(pbox)
            lay.frame:SetPoint("TOPLEFT", 6, -16)
            lay.frame:SetSize(layW, layH)
        end
        local ok, err = pcall(LayoutCall)
        if not ok then NS.Error("style designer", "preview: " .. tostring(err)) end
        -- the rows' rectangles for the drag layer, from the layer's top left (the drawing is centred in it)
        wipe(pvRects)
        wipe(pvTexts)
        wipe(pvBars)
        if ok then
            local rects, s = lay:Rects()
            pvScale = s
            local ox, oy = (layW - pvW) / 2, (layH - pvH) / 2
            for key, r in pairs(rects) do
                pvRects[key] = { x = ox + r.x, y = oy + r.y, w = r.w, h = r.h }
            end
            local brs, _, bids = lay:BarRects()
            for key, r in pairs(brs) do
                pvBars[key] = { x = ox + r.x, y = oy + r.y, w = r.w, h = r.h }
            end
            wipe(pvBarIds)
            for key, id in pairs(bids or {}) do pvBarIds[key] = id end
            for _, t in ipairs((lay:TextRects())) do
                pvTexts[#pvTexts + 1] = { row = t.row, kind = t.kind, key = t.key, x = ox + t.x, y = oy + t.y, w = t.w, h = t.h,
                    region = { x = ox + t.region.x, y = oy + t.region.y, w = t.region.w, h = t.region.h } }
            end
            -- (T-298) the cast bar's name and time and the resource bars' texts
            for _, t in ipairs((lay:BarTextRects())) do
                pvTexts[#pvTexts + 1] = { btext = true, bar = t.bar, part = t.part, key = t.part,
                    kind = t.bar == "cast" and "cast" or "res", x = ox + t.x, y = oy + t.y, w = t.w, h = t.h,
                    region = { x = ox + t.region.x, y = oy + t.region.y, w = t.region.w, h = t.region.h } }
            end
        end
        local okM, errM = pcall(PaintMap)
        if not okM then NS.Error("style designer", "map: " .. tostring(errM)) end
        local ok2, err2 = pcall(PaintChips)
        if not ok2 then NS.Error("style designer", "chips: " .. tostring(err2)) end
        if PaintPlus then PaintPlus() end
    end
    do
        local since = 0
        root:SetScript("OnUpdate", function(_, dt)
            since = since + dt
            if needPaint and since >= 0.05 then since = 0; D:Paint() end
        end)
        root:SetScript("OnShow", function() needPaint = true; cdmStale = true end)
    end

    ------------------------------------------------------------------------
    -- (T-284) Drag a row of the preview to place it. A layer over the drawing: hover a row for a thin
    -- outline and its name, left-drag a ghost, drop sets the slot's place (centred on the top
    -- resource bar, real UI units). It snaps (6 px) to the column centre, other rows' left / right /
    -- centre and the style's spacing; Shift turns that off; Esc or a right click cancels. Nothing
    -- works in combat (the window is closed then anyway).
    ------------------------------------------------------------------------
    hit = CreateFrame("Frame", nil, pbox)
    hit:SetPoint("TOPLEFT", 6, -16)
    hit:SetSize(layW, layH)
    hit:SetFrameLevel(pbox:GetFrameLevel() + 20)
    hit:EnableMouse(true)
    local function Box(color, fillColor)
        local f = CreateFrame("Frame", nil, hit)
        f:SetFrameLevel(hit:GetFrameLevel() + 1)
        if fillColor then UI.Tex(f, "BACKGROUND", fillColor):SetAllPoints() end
        UI.Outline(f, color)
        f.label = UI.Text(f, "", 10, color)
        f.label:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 1, 2)
        f:Hide()
        return f
    end
    local hov = Box(C.accentMid)
    local ghost = Box(C.accent, C.accentSoft)
    local tvh = Box({ 1, 0.82, 0.2, 0.9 })                -- (T-288) the text under the cursor
    local tghost = Box({ 1, 0.82, 0.2, 1 }, { 1, 0.82, 0.2, 0.15 })   -- the text being dragged
    local guideV = UI.Tex(hit, "OVERLAY", C.accent)
    guideV:SetWidth(1)
    guideV:Hide()
    local guideH = UI.Tex(hit, "OVERLAY", C.accent)
    guideH:SetHeight(1)
    guideH:Hide()

    -- (T-293) the grow-direction edges and the resize corner: textures on a frame over the boxes, two sets
    -- (the hovered group's and the picked one's), and a small label that follows the cursor while dragging
    local gripF = CreateFrame("Frame", nil, hit)
    gripF:SetAllPoints()
    gripF:SetFrameLevel(hit:GetFrameLevel() + 3)
    local function MakeGrip()
        local g = {
            h = UI.Tex(gripF, "OVERLAY", C.accent),          -- the edge strip a row grows from (left / right)
            v = UI.Tex(gripF, "OVERLAY", C.accent),          -- (top / bottom)
            m = UI.Tex(gripF, "OVERLAY", C.accent),          -- the centre marker (grows from the center)
            c = UI.Tex(gripF, "OVERLAY", C.accent),          -- the resize corner
            ah = gripF:CreateTexture(nil, "OVERLAY", nil, 1),
            av = gripF:CreateTexture(nil, "OVERLAY", nil, 1),
        }
        for _, a in ipairs({ g.ah, g.av }) do
            a:SetTexture(ARROW_TEX)
            a:SetSize(10, 10)
            a:SetVertexColor(unpack(C.accent))
        end
        for _, t in pairs(g) do t:Hide() end
        return g
    end
    local grips = { MakeGrip(), MakeGrip() }
    local barCorner = UI.Tex(gripF, "OVERLAY", C.accent)       -- (T-298) the resize corner of a cast / resource bar
    barCorner:Hide()
    local gtip = CreateFrame("Frame", nil, hit)
    gtip:SetFrameLevel(hit:GetFrameLevel() + 6)
    gtip:SetSize(40, 18)
    UI.Tex(gtip, "BACKGROUND", { 0, 0, 0, 0.85 }):SetAllPoints()
    UI.Outline(gtip, C.accent)
    local gtipText = UI.Text(gtip, "", 11, C.text)
    gtipText:SetPoint("CENTER")
    gtip:Hide()
    local function HideGrips()
        for _, g in ipairs(grips) do
            for _, t in pairs(g) do t:Hide() end
        end
        barCorner:Hide()
        gtip:Hide()
    end

    local SlotFor = SlotOfRow                   -- (a row's slot: main or, T-287, an extra group)
    local function Cursor()
        local x, y = GetCursorPosition()
        local s, l, t = hit:GetEffectiveScale(), hit:GetLeft(), hit:GetTop()
        if not (x and y and s and s > 0 and l and t) then return nil end
        return x / s - l, t - y / s
    end
    local function RowAt(mx, my)
        -- (the smallest rectangle under the point wins: a small group over a big one)
        local best, bestArea
        for row, r in pairs(pvRects) do
            if row ~= "anchor" and mx >= r.x and mx <= r.x + r.w and my >= r.y and my <= r.y + r.h and SlotFor(row) then
                local area = r.w * r.h
                if not bestArea or area < bestArea then best, bestArea = row, area end
            end
        end
        return best
    end
    -- T-291: the bars of the preview (cast, GCD, class, power, the extra resource rows): a click opens their
    -- controls; the cast bar is dragged to a spot (free + castPos), any resource bar drags the whole block
    local function BarAt(mx, my)
        local best, bestArea
        for key, r in pairs(pvBars) do
            if mx >= r.x and mx <= r.x + r.w and my >= r.y and my <= r.y + r.h then
                local area = r.w * r.h
                if not bestArea or area < bestArea then best, bestArea = key, area end
            end
        end
        return best
    end
    local function BarName(key)
        if key == "cast" then return "Cast bar" end
        if key == "gcd" then return "GCD bar" end
        if key == "class" then return "Class resource" end
        if key == "power" then return "Power bar" end
        return "Resource bar"
    end
    local function BarKind(key) return key == "cast" and "cast" or (key == "gcd" and "gcd" or "res") end
    local function Put(f, x, y, w, h)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", hit, "TOPLEFT", x, -y)
        f:SetSize(math.max(1, w), math.max(1, h))
    end
    local function KeysOn(on)
        if InCombatLockdown() then return end         -- (never in combat: lessons.stylist.keyboard-propagate-combat)
        hit:EnableKeyboard(on)
        if on then hit:SetPropagateKeyboardInput(true) end
    end
    local hintShown = false                       -- (the hint under the preview shows the text note)
    local function SetHint(text)
        local want = text ~= nil
        if want == hintShown and not want then return end
        hintShown = want
        hint:SetText(text or HINT)
    end
    local function Hide()
        hov:Hide(); ghost:Hide(); guideV:Hide(); guideH:Hide(); tvh:Hide(); tghost:Hide()
        HideGrips()
        SetHint(nil)
    end

    -- T-288: dragging a text edits work.looks.textLayout[kind][key] (pos, x, y) and nothing else: the
    -- player's NS.db.textLayout is only read (a style with none of its own starts from a copy of it)
    local function EnsureTL()
        if type(work.looks) ~= "table" then work.looks = {} end
        if type(work.looks.textLayout) ~= "table" then
            work.looks.textLayout = Copy(NS.db and NS.db.textLayout or NS.DEFAULTS.textLayout)
            return work.looks.textLayout, true
        end
        return work.looks.textLayout, false
    end
    local function TextEntryOf(kind, key)
        local own = type(work.looks) == "table" and work.looks.textLayout
        local L = type(own) == "table" and own or (NS.db and NS.db.textLayout)
        local k = type(L) == "table" and L[kind]
        return type(k) == "table" and k[key] or nil
    end
    local function TextAt(mx, my)
        local best, bestArea
        for _, t in ipairs(pvTexts) do
            if mx >= t.x and mx <= t.x + t.w and my >= t.y and my <= t.y + t.h then
                local area = t.w * t.h
                if not bestArea or area < bestArea then best, bestArea = t, area end
            end
        end
        return best
    end
    -- the spot of the Text tab's list nearest the cursor (a position value), by where each would put the text
    local function NearestSpot(d, mx, my)
        local O = NS.Options
        if not (O and O.TextSpots and NS.Preview and NS.Preview.SpotCentre) then return nil end
        local ok, items = pcall(O.TextSpots, d.kind)
        if not (ok and type(items) == "table") then return nil end
        local best, bd
        for _, it in ipairs(items) do
            local value = it[2]
            if type(value) == "string" then
                local cx, cy = NS.Preview.SpotCentre(d.region, value, d.rect.w, d.rect.h)
                local dist = (cx - mx) ^ 2 + (cy - my) ^ 2
                if not bd or dist < bd then best, bd = value, dist end
            end
        end
        return best
    end
    local function EndText(d, commit)
        needPaint = true
        if not (commit and Free() and work) then
            if d.entry then                       -- Esc, a right click, or combat: as it was
                d.entry.x, d.entry.y, d.entry.pos = d.ox, d.oy, d.opos
                if d.created and type(work.looks) == "table" then work.looks.textLayout = nil end
                dirty = d.wasDirty
            end
            UI.RefreshAll()
            return
        end
        if IsShiftKeyDown() then                   -- the anchor snaps to the nearest spot of the list, x and y 0
            local mx, my = Cursor()
            local value = mx and NearestSpot(d, mx, my)
            if value then
                if not d.entry then
                    local L, created = EnsureTL()
                    d.created, d.wasDirty, d.entry = created, dirty, L[d.kind] and L[d.kind][d.key]
                end
                if d.entry then
                    d.entry.pos, d.entry.x, d.entry.y = value, 0, 0
                    Mark()
                end
            end
        end
        UI.RefreshAll()
    end
    ------------------------------------------------------------------------
    -- (T-298) The cast bar's name and time and each resource bar's text are dragged like the texts of the groups,
    -- but they write the style's own values: the cast bar's nameX / nameY / nameSide (timerX ...), a resource
    -- bar's flat "<bar>.textX" / ".textY" / ".textPos". Shift at release snaps the side and puts X and Y back
    -- to 0; Esc or a right click puts everything back. The cast bar may move its texts 100 across and 50 up or
    -- down (as its sliders), a resource bar's 60 (as the Resources page).
    ------------------------------------------------------------------------
    local BX = {}                    -- (one local for these helpers: SD.New is near Lua's 200-locals limit)
    -- (T-313) what a "Show text on" toggle shows for a style: its stored value, else what the preview draws
    -- (the defaults: the class resource's text is off, the others on)
    function BX.TextValue(res, key)
        local v = type(res) == "table" and res[TextField(key)]
        if v == nil then
            if key == "class" then return false end
            return TEXT_ON[key]
        end
        return v
    end
    -- the toggles show a value the style may not hold; Apply writes only keys the style has, so a save stores
    -- every one the spec can show (the shown value: on, off or the stored mode)
    function BX.FillText(copy)
        if type(copy.res) ~= "table" then copy.res = {} end
        for _, def in ipairs(TEXT_BARS) do
            if TexBarHas(def.key) then
                local f = TextField(def.key)
                if copy.res[f] == nil then copy.res[f] = BX.TextValue(copy.res, def.key) end
            end
        end
    end
    function BX.Label(t)
        if t.bar == "cast" then return t.part == "name" and "Spell name" or "Cast time" end
        for _, def in ipairs(TEXT_BARS) do
            if def.key == t.bar then return def.label .. " text" end
        end
        return (t.bar == "doomwinds" and "Doom Winds" or tostring(t.bar)) .. " text"
    end
    -- where a bar text is kept: the table, its x, y and side keys, and its limits
    function BX.Store(t)
        if t.bar == "cast" then
            if type(work.cast) ~= "table" then work.cast = {} end
            if t.part == "time" then return work.cast, "timerX", "timerY", "timerSide", 100, 50 end
            return work.cast, "nameX", "nameY", "nameSide", 100, 50
        end
        if type(work.res) ~= "table" then work.res = {} end
        return work.res, t.bar .. ".textX", t.bar .. ".textY", TEXT_POS_BARS[t.bar] and (t.bar .. ".textPos") or nil, 60, 60
    end
    -- the side nearest the cursor (the class resource also has above and outside)
    function BX.NearestSide(d, mx, my)
        if not d.sideKey then return nil end
        local r = d.region
        if d.t.bar == "class" then
            if my < r.y - 6 then return "ABOVE" end
            if mx < r.x - 6 then return "OUTLEFT" end
            if mx > r.x + r.w + 6 then return "OUTRIGHT" end
        end
        local f = (mx - r.x) / math.max(1, r.w)
        return f < 1 / 3 and "LEFT" or (f > 2 / 3 and "RIGHT" or "CENTER")
    end
    function BX.EndText(d, commit)
        needPaint = true
        if not (commit and Free() and work) then
            d.tbl[d.fx], d.tbl[d.fy] = d.ox, d.oy
            if d.sideKey then d.tbl[d.sideKey] = d.oside end
            dirty = d.wasDirty
            UI.RefreshAll()
            return
        end
        if IsShiftKeyDown() then
            local mx, my = Cursor()
            local side = mx and BX.NearestSide(d, mx, my)
            if side then
                d.tbl[d.sideKey] = side
                d.tbl[d.fx], d.tbl[d.fy] = 0, 0
                Mark()
            end
        end
        UI.RefreshAll()
    end
    function BX.StartText(t, mx, my)
        if not work then return end
        local tbl, fx, fy, side, limX, limY = BX.Store(t)
        drag = { btext = true, t = t, tbl = tbl, fx = fx, fy = fy, sideKey = side, limX = limX, limY = limY,
            mx = mx, my = my, rect = t, region = t.region, ox = tbl[fx], oy = tbl[fy], oside = side and tbl[side] or nil,
            x = tbl[fx] or 0, y = tbl[fy] or 0, moved = false, wasDirty = dirty }
        KeysOn(true)
    end
    function BX.TextDrag(d, mx, my)
        if not d.moved and (math.abs(mx - d.mx) >= MOVE_MIN or math.abs(my - d.my) >= MOVE_MIN) then d.moved = true end
        if d.moved and pvScale > 0 then
            local nx = math.max(-d.limX, math.min(d.limX, Round((d.ox or 0) + (mx - d.mx) / pvScale)))
            local ny = math.max(-d.limY, math.min(d.limY, Round((d.oy or 0) - (my - d.my) / pvScale)))
            if nx ~= d.x or ny ~= d.y then
                d.x, d.y = nx, ny
                d.tbl[d.fx], d.tbl[d.fy] = nx, ny
                Mark()
            end
        end
        local r = d.rect
        Put(tghost, r.x + (d.x - (d.ox or 0)) * pvScale, r.y - (d.y - (d.oy or 0)) * pvScale, r.w, r.h)
        local snap = IsShiftKeyDown() and BX.NearestSide(d, mx, my)
        tghost.label:SetText(snap and ("Snap: " .. snap) or ("X %d, Y %d"):format(d.x, d.y))
        tghost:Show()
        tvh:Hide()
    end

    local function StartText(t, mx, my)
        if t.btext then BX.StartText(t, mx, my) return end
        local e = TextEntryOf(t.kind, t.key)
        if not e then return end
        drag = { text = true, kind = t.kind, key = t.key, mx = mx, my = my, rect = t, region = t.region,
            ox = e.x or 0, oy = e.y or 0, opos = e.pos, x = e.x or 0, y = e.y or 0, moved = false }
        KeysOn(true)
    end
    local function TextDragUpdate(d, mx, my)
        if not d.moved and (math.abs(mx - d.mx) >= MOVE_MIN or math.abs(my - d.my) >= MOVE_MIN) then d.moved = true end
        if d.moved and pvScale > 0 then
            local nx = Clamp60(Round(d.ox + (mx - d.mx) / pvScale))
            local ny = Clamp60(Round(d.oy - (my - d.my) / pvScale))
            if nx ~= d.x or ny ~= d.y then
                d.x, d.y = nx, ny
                local L, created = EnsureTL()
                if not d.entry then
                    d.created, d.wasDirty, d.entry = created, dirty, L[d.kind] and L[d.kind][d.key]
                end
                if d.entry then
                    d.entry.x, d.entry.y = nx, ny
                    Mark()
                end
            end
        end
        local r = d.rect
        Put(tghost, r.x + (d.x - d.ox) * pvScale, r.y - (d.y - d.oy) * pvScale, r.w, r.h)
        local snap = IsShiftKeyDown() and NearestSpot(d, mx, my)
        tghost.label:SetText(snap and ("Snap: " .. snap) or ("X %d, Y %d"):format(d.x, d.y))
        tghost:Show()
        tvh:Hide()
    end

    -- T-291: the end of a drag that started on a bar or on the screen map. A click (no move) on a bar
    -- opens its controls; a dragged cast bar becomes free at that spot; a dragged resource bar (or the
    -- map's block) sets where the block of resource bars sits on the screen.
    local function EndBar(d, commit)
        needPaint = true
        if not (commit and Free() and work) then return end
        if d.kind ~= "map" and (not d.moved or d.kind == "gcd") then
            part = BarKind(d.key)
            sel = "res"
            UI.RefreshAll()
            if RevealControls then RevealControls() end
            return
        end
        if not d.moved then return end
        if d.kind == "cast" then
            local g, a = d.ghost, pvRects.anchor
            if not g or not a or pvScale <= 0 then
                Say("The cast bar is placed from a resource bar, and none is shown.", true)
                UI.RefreshAll()
                return
            end
            work.castPlace = "free"
            work.castPos = { x = Round(((g.x + g.w / 2) - (a.x + a.w / 2)) / pvScale),
                y = Round(-((g.y + g.h / 2) - (a.y + a.h / 2)) / pvScale) }
            Mark()
            Say("Cast bar placed (free).")
        elseif d.resPos then
            work.resPos = { x = d.resPos.x, y = d.resPos.y }
            Mark()
            Say("Resource bars' place set. It moves the whole block, and every group that hangs from it.")
        end
        UI.RefreshAll()
    end

    ------------------------------------------------------------------------
    -- (T-293) Grow edges and a resize corner on every group of the preview. The hovered group and the
    -- picked one show a highlighted edge on the side they grow from (icons: left / right for growH, with a
    -- centre marker for "from the center", and top / bottom for growV; bars: top / bottom for grow) with an
    -- arrow the way it grows, and a small square at the bottom right corner. Dragging an edge sets the
    -- direction (icons across: the left, middle and right third of the group; up / down: its top and bottom
    -- half); dragging the corner resizes: icons change their size (Shift: icons per row), bars their width
    -- and height. Everything writes the picked group's own style keys, the ones the controls show; Esc or a
    -- right click puts them all back.
    ------------------------------------------------------------------------
    local hovGrip                               -- the row whose handles show because the cursor is on / near it
    local hovBar                                -- (T-298) the cast / resource bar whose corner shows
    local function GripGeo(row)
        local r, slot = pvRects[row], SlotFor(row)
        local st = slot and slot.style
        if not (r and type(st) == "table") or st.iconFlow == "COLUMN" then return nil end
        local D = NS.DEFAULTS.style
        local geo = { row = row, slot = slot, r = r, icons = slot.display == "icons" }
        if geo.icons then
            local h = st.growH or D.growH
            geo.h = (h == "LEFT" or h == "CENTER") and h or "RIGHT"
            geo.v = (st.growV or D.growV) == "UP" and "UP" or "DOWN"
        else
            geo.v = (st.grow or D.grow) == "UP" and "UP" or "DOWN"
        end
        return geo
    end
    -- which rows show their handles: the one being dragged, else the hovered one and the picked one
    local function GripRows()
        local out = {}
        if drag then
            if drag.grip then out[1] = drag.key end
            return out
        end
        if hovGrip and pvRects[hovGrip] then out[#out + 1] = hovGrip end
        local s = Slot()
        local sr = s and RowOf(s)
        if sr and sr ~= hovGrip and pvRects[sr] then out[#out + 1] = sr end
        return out
    end
    -- "corner" | "h" | "v" when the point is on a handle of the group (the corner wins over the edges)
    local function GripHit(geo, mx, my)
        local r = geo.r
        if Inside(r.x + r.w - 3, r.y + r.h - 3, CORNER + 2, CORNER + 2, mx, my) then return "corner" end
        if geo.icons then
            if geo.h == "CENTER" then
                if Inside(r.x + r.w / 2 - 7, r.y - 7, 14, 12, mx, my) then return "h" end
            else
                local inset = math.min(8, r.h / 4)
                local ex = geo.h == "RIGHT" and r.x + r.w or r.x
                if Inside(ex - 4, r.y + inset, 8, r.h - 2 * inset, mx, my) then return "h" end
            end
        end
        local inset = math.min(8, r.w / 4)
        local ey = geo.v == "DOWN" and r.y + r.h or r.y
        if Inside(r.x + inset, ey - 4, r.w - 2 * inset, 8, mx, my) then return "v" end
        return nil
    end
    local function HandleAt(mx, my)
        for _, row in ipairs(GripRows()) do
            local geo = GripGeo(row)
            local kind = geo and GripHit(geo, mx, my)
            if kind then return { kind = kind, geo = geo } end
        end
        -- (T-298) the corner of the hovered cast / resource bar
        local br = hovBar and pvBars[hovBar]
        if br and not drag and Inside(br.x + br.w - 3, br.y + br.h - 3, CORNER + 2, CORNER + 2, mx, my) then
            return { kind = "bcorner", bar = hovBar }
        end
        return nil
    end
    -- draws the handles of GripRows(); `hot` ({ kind, geo }) is the one under the cursor or being dragged
    local function PaintGrips(hot)
        local rows = GripRows()
        for i, g in ipairs(grips) do
            for _, t in pairs(g) do t:Hide() end
            local geo = rows[i] and GripGeo(rows[i])
            if geo then
                local r = geo.r
                local function Col(t, kind)
                    local on = hot and hot.geo and hot.geo.row == geo.row and hot.kind == kind
                    t:SetVertexColor(on and 1 or C.accent[1], on and 1 or C.accent[2], on and 1 or C.accent[3], 1)
                end
                local function At(t, x, y, w, h)
                    t:ClearAllPoints()
                    t:SetPoint("TOPLEFT", hit, "TOPLEFT", x, -y)
                    t:SetSize(w, h)
                    t:Show()
                end
                if geo.icons then
                    if geo.h == "CENTER" then
                        At(g.m, r.x + r.w / 2 - GRIP_T / 2, r.y - 5, GRIP_T, 9)
                        Col(g.m, "h")
                    else
                        local right = geo.h == "RIGHT"
                        At(g.h, right and (r.x + r.w - GRIP_T) or r.x, r.y, GRIP_T, r.h)
                        Col(g.h, "h")
                        At(g.ah, right and (r.x + r.w + 1) or (r.x - 11), r.y + r.h / 2 - 5, 10, 10)
                        g.ah:SetRotation(right and 0 or math.pi)
                        Col(g.ah, "h")
                    end
                end
                local down = geo.v == "DOWN"
                At(g.v, r.x, down and (r.y + r.h - GRIP_T) or r.y, r.w, GRIP_T)
                Col(g.v, "v")
                At(g.av, r.x + r.w / 2 - 5, down and (r.y + r.h + 1) or (r.y - 11), 10, 10)
                g.av:SetRotation(down and -math.pi / 2 or math.pi / 2)
                Col(g.av, "v")
                At(g.c, r.x + r.w - 2, r.y + r.h - 2, CORNER, CORNER)
                Col(g.c, "corner")
            end
        end
        -- (T-298) a cast / resource bar's corner (the dragged one, else the hovered one)
        barCorner:Hide()
        local bk = drag and drag.bcorner and drag.bar or (not drag and hovBar) or nil
        local br = bk and pvBars[bk]
        if br then
            local on = hot and hot.kind == "bcorner"
            barCorner:SetVertexColor(on and 1 or C.accent[1], on and 1 or C.accent[2], on and 1 or C.accent[3], 1)
            barCorner:ClearAllPoints()
            barCorner:SetPoint("TOPLEFT", hit, "TOPLEFT", br.x + br.w - 2, -(br.y + br.h - 2))
            barCorner:SetSize(CORNER, CORNER)
            barCorner:Show()
        end
    end
    -- (T-298) the corner of a cast bar sets its width and height (its sliders' limits); the corner of a
    -- resource bar sets that bar's height and the width of all the resource bars together (one width for
    -- them, as on the Resources page). Esc / right click / combat put the keys back.
    function BX.IdOf(key) return key == "cast" and "cast" or pvBarIds[key] or key end
    function BX.StartCorner(h, mx, my)
        local r = pvBars[h.bar]
        if pvScale <= 0 or not work or not r then return end
        local id = BX.IdOf(h.bar)
        local d = { grip = "bcorner", bcorner = true, bar = h.bar, id = id, mx = mx, my = my, moved = false,
            wasDirty = dirty, w0 = Round(r.w / pvScale), h0 = Round(r.h / pvScale), saved = {} }
        local function Keep(t, k) d.saved[#d.saved + 1] = { t = t, k = k, v = t[k] } end
        if id == "cast" then
            if type(work.cast) ~= "table" then work.cast = {} end
            Keep(work.cast, "width"); Keep(work.cast, "height")
        else
            if type(work.res) ~= "table" then work.res = {} end
            Keep(work.res, id .. ".height")
            for _, bar in ipairs(RES_WIDTH_BARS) do Keep(work.res, bar .. ".width") end
        end
        drag = d
        KeysOn(true)
    end
    function BX.CornerDrag(d, mx, my)
        if not d.moved and (math.abs(mx - d.mx) >= MOVE_MIN or math.abs(my - d.my) >= MOVE_MIN) then d.moved = true end
        PaintGrips({ kind = "bcorner" })
        if not d.moved then return end
        local ddx, ddy = (mx - d.mx) / pvScale, (my - d.my) / pvScale
        local hh = math.max(2, math.min(60, Round(d.h0 + ddy)))
        local w
        if d.id == "cast" then
            w = math.max(20, math.min(800, Round(d.w0 + ddx)))
            work.cast.width, work.cast.height = Stored(w, "width"), Stored(hh, "height")
        else
            w = math.max(40, math.min(800, Round(d.w0 + ddx)))
            local key = d.id .. ".height"
            work.res[key] = Stored(hh, ScaleKey(key))
            for _, bar in ipairs(RES_WIDTH_BARS) do work.res[bar .. ".width"] = Stored(w, "width") end
        end
        local label = ("%d x %d"):format(w, hh)
        if label ~= d.label then
            d.label = label
            Mark()
            UI.RefreshAll()
        end
        gtipText:SetText(label)
        gtip:SetWidth(gtipText:GetStringWidth() + 14)
        gtip:ClearAllPoints()
        gtip:SetPoint("TOPLEFT", hit, "TOPLEFT", mx + 14, -(my + 16))
        gtip:Show()
        hov:Hide()
    end
    local function StartGrip(h, mx, my)
        if h.kind == "bcorner" then BX.StartCorner(h, mx, my) return end
        if pvScale <= 0 then return end
        local geo = h.geo
        local slot = geo.slot
        local st, D = slot.style, NS.DEFAULTS.style
        for i, s in ipairs(work.slots) do
            if s == slot then sel = i; break end          -- (the controls follow the group)
        end
        local r = { x = geo.r.x, y = geo.r.y, w = geo.r.w, h = geo.r.h }
        local d = { grip = h.kind, key = geo.row, slot = slot, st = st, icons = geo.icons, mx = mx, my = my, rect = r,
            moved = false, wasDirty = dirty, old = {} }
        for _, k in ipairs(GRIP_KEYS) do d.old[k] = st[k] end
        if h.kind == "h" then
            d.label = GROW_TEXT[geo.h]
        elseif h.kind == "v" then
            d.label = GROW_TEXT[geo.v]
        elseif geo.icons then
            d.size0 = Shown(SizeOf(st), "iconSize")
            d.per0 = st.perRow or D.perRow or 8
            d.iw = Shown(st.iconWidth or st.iconSize or 36, "iconWidth")
            local ih = Shown(st.iconHeight or st.iconSize or 36, "iconHeight")
            d.gap = Shown(st.iconSpacing or 4, "iconSpacing")
            -- (how many icons across and lines down the group has now: a drag is shared out between them)
            d.cols = math.max(1, Round((r.w / pvScale + d.gap) / math.max(1, d.iw + d.gap)))
            d.lines = math.max(1, Round((r.h / pvScale + d.gap) / math.max(1, ih + d.gap)))
        else
            d.w0 = Shown(st.width or 220, "width")
            d.h0 = Shown(st.height or 22, "height")
            local gap = Shown(st.spacing or 2, "spacing")
            d.n = math.max(1, Round((r.h / pvScale + gap) / math.max(1, d.h0 + gap)))
        end
        drag = d
        KeysOn(true)
    end
    local function GripDragUpdate(d, mx, my)
        if d.bcorner then BX.CornerDrag(d, mx, my) return end
        local st = d.st
        if not d.moved and (math.abs(mx - d.mx) >= MOVE_MIN or math.abs(my - d.my) >= MOVE_MIN) then d.moved = true end
        local hot = { kind = d.grip, geo = GripGeo(d.key) }
        PaintGrips(hot)
        if not d.moved then return end
        local r, label = d.rect, nil
        if d.grip == "h" then
            local t = (mx - r.x) / math.max(1, r.w)
            local v = t < 1 / 3 and "LEFT" or (t > 2 / 3 and "RIGHT" or "CENTER")
            label = GROW_TEXT[v]
            if label ~= d.label then st.growH = v end
        elseif d.grip == "v" then
            local v = (my - r.y) < r.h / 2 and "UP" or "DOWN"
            label = GROW_TEXT[v]
            if label ~= d.label then
                if d.icons then st.growV = v else st.grow = v end
            end
        else
            for _, k in ipairs(GRIP_KEYS) do st[k] = d.old[k] end      -- (every update starts from the old values)
            local ddx, ddy = (mx - d.mx) / pvScale, (my - d.my) / pvScale
            if d.icons then
                if IsShiftKeyDown() then                              -- icons per row, whole icons
                    local per = math.max(1, math.min(20, d.per0 + Round(ddx / math.max(1, d.iw + d.gap))))
                    st.perRow = per
                    label = ("%d per row"):format(per)
                else                                                  -- the icon size, in the proportions it has
                    local delta = math.abs(ddx) >= math.abs(ddy) and ddx / d.cols or ddy / d.lines
                    local size = math.max(12, math.min(128, Round(d.size0 + delta)))
                    Lib().SetIconSize(st, Stored(size, "iconSize"))
                    label = ("Icon size %d"):format(size)
                end
            else                                                      -- the bars' width and height (the sliders' limits)
                local w = math.max(40, math.min(600, Round(d.w0 + ddx)))
                local bh = math.max(4, math.min(60, Round(d.h0 + ddy / d.n)))
                st.width, st.height = Stored(w, "width"), Stored(bh, "height")
                label = ("%d x %d"):format(w, bh)
            end
        end
        if label ~= d.label then
            d.label = label
            Mark()
            UI.RefreshAll()
        end
        gtipText:SetText(label)
        gtip:SetWidth(gtipText:GetStringWidth() + 14)
        gtip:ClearAllPoints()
        gtip:SetPoint("TOPLEFT", hit, "TOPLEFT", mx + 14, -(my + 16))
        gtip:Show()
        hov:Hide()
    end
    local function EndGrip(d, commit)
        needPaint = true
        if d.bcorner then
            if commit and Free() and work and d.moved then
                Say(BarName(d.bar) .. ": " .. tostring(d.label) .. ".")
            elseif d.moved then
                for _, s in ipairs(d.saved) do s.t[s.k] = s.v end
                dirty = d.wasDirty
            end
            UI.RefreshAll()
            return
        end
        if commit and Free() and work and d.moved then
            Say(RowName(d.key) .. ": " .. tostring(d.label) .. ".")
        elseif d.moved then                          -- Esc, a right click or combat: as it was
            for _, k in ipairs(GRIP_KEYS) do d.st[k] = d.old[k] end
            dirty = d.wasDirty
        end
        UI.RefreshAll()
    end

    -- Where a group's centre (cx, cy in the preview layer's units) is stored as its place: from the top
    -- resource bar (T-284), with the T-286 fallback: Essential's centre (unless it is the group itself),
    -- else the first other drawn row that doesn't hang from it; with no resource bar, from the fallback
    -- directly. key: the group's row key. Returns false when there is nothing to measure from.
    local function StorePlace(slot, key, cx, cy)
        local a = pvRects.anchor
        -- (centre to centre from a rectangle, y up, UI units)
        local function Off(r)
            return math.floor((cx - (r.x + r.w / 2)) / pvScale + 0.5), math.floor(-(cy - (r.y + r.h / 2)) / pvScale + 0.5)
        end
        local fb
        local myRel = RelOfRow(key)
        local function Hangs(s, hops)             -- does s hang (in the no-bar case) from this group?
            if not s or hops > 4 then return false end
            local st, p, base = PlaceState(s)
            local to, nextRow
            if st == "row" then
                to, nextRow = p.relTo, base
            elseif st == "res" then
                nextRow = AltRow(p)
                to = nextRow and p.alt.relTo
            end
            if not to then return false end
            if to == myRel then return true end
            return Hangs(SlotOfRow(nextRow), hops + 1)
        end
        local function Usable(row)
            local s = row ~= key and pvRects[row] and SlotFor(row) or nil
            return s and not Hangs(s, 1) and row or nil
        end
        fb = Usable("main")
        if not fb then
            for _, s in ipairs(work.slots) do
                local row = RowOf(s)
                if row and SlotFor(row) == s and Usable(row) then fb = row; break end
            end
        end
        if a then
            local x, y = Off(a)
            slot.place = { point = "CENTER", relTo = "res", relPoint = "CENTER", x = x, y = y }
            if fb then
                local ax, ay = Off(pvRects[fb])
                slot.place.alt = { relTo = RelOfRow(fb), x = ax, y = ay }
            end
        elseif fb then
            -- (no resource bar in the preview: the place hangs from the fallback row directly)
            local x, y = Off(pvRects[fb])
            slot.place = { point = "CENTER", relTo = RelOfRow(fb), relPoint = "CENTER", x = x, y = y }
        else
            return false
        end
        return true
    end

    local function StopDrag(commit)
        local d = drag
        drag = nil
        Hide()
        KeysOn(false)
        if d and d.grip then EndGrip(d, commit) return end
        if d and d.btext then BX.EndText(d, commit) return end
        if d and d.text then EndText(d, commit) return end
        if d and d.kind then EndBar(d, commit) return end
        if not d or not commit or not Free() or not work then return end
        local slot = SlotFor(d.key)
        if not slot then return end
        if not d.moved then                       -- a click: pick that slot in the list
            for i, s in ipairs(work.slots) do
                if s == slot then sel = i; break end
            end
            UI.RefreshAll()
            return
        end
        local g = d.ghost
        if not g or pvScale <= 0 then return end
        if not StorePlace(slot, d.key, g.x + g.w / 2, g.y + g.h / 2) then
            Say("There is nothing to place it from yet.", true)
            UI.RefreshAll()
            return
        end
        Mark()
        Say(RowName(d.key) .. " placed.")
        UI.RefreshAll()
    end

    -- the nearest snap on one axis: feats = { name = position of the ghost's feature },
    -- targets = { { v = position, only = the one feature it is for (or any) } }
    local function SnapAxis(feats, targets)
        local best, bestAt
        for name, fv in pairs(feats) do
            for _, t in ipairs(targets) do
                if not t.only or t.only == name then
                    local d = t.v - fv
                    if math.abs(d) <= SNAP and (not best or math.abs(d) < math.abs(best)) then best, bestAt = d, t.v end
                end
            end
        end
        return best, bestAt
    end
    -- the ghost's rectangle snapped; returns x, y and the guide positions (nil when none)
    local function Snapped(key, x, y, w, h)
        local slot = SlotFor(key)
        local st = slot and slot.style or {}
        local gap = math.max(0, (slot and slot.display == "icons" and Shown(st.iconSpacing or 4, "iconSpacing")
            or Shown(st.spacing or 2, "spacing")) or 0) * pvScale
        local tx, ty = {}, {}
        local a = pvRects.anchor
        if a then tx[#tx + 1] = { v = a.x + a.w / 2 } end
        for row, r in pairs(pvRects) do
            if row == key or row == "anchor" then r = nil end
            if r then
                tx[#tx + 1] = { v = r.x }
                tx[#tx + 1] = { v = r.x + r.w / 2 }
                tx[#tx + 1] = { v = r.x + r.w }
                tx[#tx + 1] = { v = r.x + r.w + gap, only = "l" }       -- the style's spacing, edge to edge
                tx[#tx + 1] = { v = r.x - gap, only = "r" }
                ty[#ty + 1] = { v = r.y }
                ty[#ty + 1] = { v = r.y + r.h / 2 }
                ty[#ty + 1] = { v = r.y + r.h }
                ty[#ty + 1] = { v = r.y + r.h + gap, only = "t" }
                ty[#ty + 1] = { v = r.y - gap, only = "b" }
            end
        end
        local dx, vx = SnapAxis({ l = x, c = x + w / 2, r = x + w }, tx)
        local dy, vy = SnapAxis({ t = y, c = y + h / 2, b = y + h }, ty)
        return x + (dx or 0), y + (dy or 0), vx, vy
    end

    local MapDragUpdate                         -- (T-291, below)
    local function Update()
        if not (work and Free() and hit:IsVisible()) then
            if drag then StopDrag(false) end          -- (a text goes back as it was)
            Hide()
            return
        end
        local mx, my = Cursor()
        if not mx then Hide() return end
        if drag and drag.kind == "map" then
            MapDragUpdate(drag)
            return
        end
        if drag and drag.grip then
            GripDragUpdate(drag, mx, my)
            return
        end
        if drag and drag.btext then
            HideGrips()
            BX.TextDrag(drag, mx, my)
            return
        end
        if drag and drag.text then
            HideGrips()
            TextDragUpdate(drag, mx, my)
            return
        end
        if drag then
            HideGrips()
            if not drag.moved and (math.abs(mx - drag.mx) >= MOVE_MIN or math.abs(my - drag.my) >= MOVE_MIN) then
                drag.moved = true
            end
            if not drag.moved or drag.kind == "gcd" then return end
            local r = drag.rect
            local x, y = r.x + (mx - drag.mx), r.y + (my - drag.my)
            local vx, vy
            if drag.kind == "res" then
                -- (T-291) the whole block moves: where it would sit on the screen, on the map too
                local s0 = drag.start
                local nx, ny = s0.x + (x - r.x) / pvScale, s0.y - (y - r.y) / pvScale
                if not IsShiftKeyDown() then
                    if math.abs(nx) <= 8 then nx = 0 end
                    if math.abs(ny) <= 8 then ny = 0 end
                end
                drag.resPos = { x = Round(nx), y = Round(ny) }
                PaintMap()
            elseif not IsShiftKeyDown() then
                x, y, vx, vy = Snapped(drag.key, x, y, r.w, r.h)
            end
            drag.ghost = { x = x, y = y, w = r.w, h = r.h }
            Put(ghost, x, y, r.w, r.h)
            ghost.label:SetText(drag.kind and BarName(drag.key) or RowName(drag.key))
            ghost:Show()
            hov:Hide()
            if vx then
                guideV:ClearAllPoints()
                guideV:SetPoint("TOPLEFT", hit, "TOPLEFT", vx, 0)
                guideV:SetPoint("BOTTOMLEFT", hit, "BOTTOMLEFT", vx, 0)
                guideV:Show()
            else
                guideV:Hide()
            end
            if vy then
                guideH:ClearAllPoints()
                guideH:SetPoint("TOPLEFT", hit, "TOPLEFT", 0, -vy)
                guideH:SetPoint("TOPRIGHT", hit, "TOPRIGHT", 0, -vy)
                guideH:Show()
            else
                guideH:Hide()
            end
            return
        end
        -- (T-293) the handles of the hovered and the picked group; one under the cursor lights up and wins
        local over = RowAt(mx, my)
        if over then
            hovGrip = over
        elseif hovGrip then
            local hr = pvRects[hovGrip]
            if not (hr and Inside(hr.x - 12, hr.y - 12, hr.w + 24, hr.h + 24, mx, my)) then hovGrip = nil end
        end
        -- (T-298) the cast / resource bar the cursor is on or near shows its corner
        local ob = BarAt(mx, my)
        if ob and ob ~= "gcd" then
            hovBar = ob
        elseif hovBar then
            local br = pvBars[hovBar]
            if not (br and Inside(br.x - 12, br.y - 12, br.w + 24, br.h + 24, mx, my)) then hovBar = nil end
        end
        local hg = HandleAt(mx, my)
        PaintGrips(hg)
        if hg then
            tvh:Hide()
            hov:Hide()
            SetHint(hg.kind == "bcorner"
                and "Drag the corner to resize. A resource bar's width is shared by all of them. Esc or a right click cancels."
                or hg.kind == "corner"
                and "Drag the corner to resize. Shift: icons per row. Esc or a right click cancels."
                or "Drag the edge to change the way it grows. Esc or a right click cancels.")
            return
        end
        -- (T-288) a text under the cursor wins over the row it stands on
        local text = TextAt(mx, my)
        if text then
            Put(tvh, text.x, text.y, text.w, text.h)
            tvh:Show()
            hov:Hide()
            if text.btext then
                tvh.label:SetText(BX.Label(text))
                SetHint("Drag to move this text. Shift at release snaps it to a side. Esc or a right click cancels.")
            else
                tvh.label:SetText(TEXT_NAME[text.key] or text.key)
                SetHint(("Text positions are shared by every %s group, as on the Text tab: moving this moves them all."):format(
                    text.kind == "icons" and "icon" or "bar"))
            end
            return
        end
        tvh:Hide()
        SetHint(nil)
        local row = RowAt(mx, my)
        if row then
            local r = pvRects[row]
            Put(hov, r.x, r.y, r.w, r.h)
            hov.label:SetText(RowName(row))
            hov:Show()
            return
        end
        -- (T-291) a bar: its name, and what a click and a drag do
        local bar = BarAt(mx, my)
        if bar then
            local r = pvBars[bar]
            Put(hov, r.x, r.y, r.w, r.h)
            hov.label:SetText(BarName(bar))
            hov:Show()
            SetHint(bar == "cast" and "Click to edit the cast bar. Drag it to place it (it becomes free)."
                or (bar == "gcd" and "Click to edit the GCD bar."
                or "Click to edit the resource bars. Drag to move the whole block, and everything that hangs from it."))
        else
            hov:Hide()
        end
    end
    -- T-291: the screen map's drag (the block of resource bars): the cursor on the map, snapped to its centre lines
    local function MapCursor()
        local x, y = GetCursorPosition()
        local s, l, t = smap:GetEffectiveScale(), smap:GetLeft(), smap:GetTop()
        if not (x and y and s and s > 0 and l and t) then return nil end
        return x / s - l, t - y / s
    end
    function MapDragUpdate(d)
        local mx, my = MapCursor()
        if not mx then return end
        if not d.moved and (math.abs(mx - d.mx) >= MOVE_MIN or math.abs(my - d.my) >= MOVE_MIN) then d.moved = true end
        if not d.moved then return end
        local cx, cy = mx - d.gx, my - d.gy
        local snapX, snapY = false, false
        if not IsShiftKeyDown() then
            if math.abs(cx - MAP_W / 2) <= SNAP then cx, snapX = MAP_W / 2, true end
            if math.abs(cy - MAP_H / 2) <= SNAP then cy, snapY = MAP_H / 2, true end
        end
        local ms = MapScale()
        d.resPos = { x = Round((cx - MAP_W / 2) / ms), y = Round(-(cy - MAP_H / 2) / ms) }
        mapV:SetVertexColor(unpack(snapX and C.accent or { 1, 1, 1, 0.14 }))
        mapH:SetVertexColor(unpack(snapY and C.accent or { 1, 1, 1, 0.14 }))
        PaintMap()
    end
    hit:SetScript("OnUpdate", Update)

    ------------------------------------------------------------------------
    -- (T-292) Add a group right in the preview: a right click on an empty spot, or the dashed "+" box
    -- under the last row, offers "Add icon group here" / "Add bar group here". The new group's centre
    -- starts at that spot (a Custom place, like a drop).
    ------------------------------------------------------------------------
    local function OpenAddMenu(mx, my)
        if not (work and Free()) then return end
        UI.Menu(hit, function(menu)
            if #work.slots >= MAX_SLOTS then
                menu:CreateTitle("No room for more groups")     -- (the menu has no disabled entries)
                return
            end
            menu:CreateButton("Add icon group here", function() AddHere("extraIcons", "icons", mx, my) end)
            menu:CreateButton("Add bar group here", function() AddHere("extraBars", "bars", mx, my) end)
        end, { cursor = true })
    end
    local PLUS_W, PLUS_H = 40, 22
    local plus = CreateFrame("Button", nil, hit)
    plus:SetSize(PLUS_W, PLUS_H)
    plus:SetFrameLevel(hit:GetFrameLevel() + 2)
    plus:Hide()
    local plusDashes = {}
    do
        local function Seg(x, y, w, h)
            local t = UI.Tex(plus, "BORDER", C.dim)
            t:SetSize(w, h)
            t:SetPoint("TOPLEFT", x, -y)
            plusDashes[#plusDashes + 1] = t
        end
        local step = 4 + 3
        for x = 0, PLUS_W - 1, step do
            local w = math.min(4, PLUS_W - x)
            Seg(x, 0, w, 1)
            Seg(x, PLUS_H - 1, w, 1)
        end
        for y = 0, PLUS_H - 1, step do
            local h = math.min(4, PLUS_H - y)
            Seg(0, y, 1, h)
            Seg(PLUS_W - 1, y, 1, h)
        end
    end
    local plusGlyph = UI.Text(plus, "+", 14, C.dim)
    plusGlyph:SetPoint("CENTER", 0, 0)
    local function PlusColour(c)
        for _, t in ipairs(plusDashes) do t:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
        plusGlyph:SetTextColor(c[1], c[2], c[3], c[4] or 1)
    end
    plus:SetScript("OnEnter", function(self)
        PlusColour(C.accent)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Add a group")
        GameTooltip:Show()
    end)
    plus:SetScript("OnLeave", function()
        PlusColour(C.dim)
        GameTooltip:Hide()
    end)
    plus:SetScript("OnClick", function(self)
        if not (work and Free()) then return end
        OpenAddMenu(self.cx, self.cy)
    end)
    -- under the lowest drawn row, centred on the layout (inside the layer)
    function PaintPlus()
        if not (work and Free()) then plus:Hide() return end
        local low = 0
        for key, r in pairs(pvRects) do
            if key ~= "anchor" then low = math.max(low, r.y + r.h) end
        end
        for _, r in pairs(pvBars) do low = math.max(low, r.y + r.h) end
        local y = math.min(low + 8, layH - PLUS_H)
        plus:ClearAllPoints()
        plus:SetPoint("TOPLEFT", hit, "TOPLEFT", (layW - PLUS_W) / 2, -y)
        plus.cx, plus.cy = layW / 2, y + PLUS_H / 2
        plus:Show()
    end

    smap:SetScript("OnMouseDown", function(_, button)
        if not (work and Free()) then return end
        if button == "RightButton" then
            if drag then StopDrag(false) end
            return
        end
        if button ~= "LeftButton" or drag then return end
        local mx, my = MapCursor()
        if not mx then return end
        local p, ms = MapPos(), MapScale()
        local bw, bh = BlockSize()
        local gx, gy = mx - (MAP_W / 2 + p.x * ms), my - (MAP_H / 2 - p.y * ms)
        local outside = math.abs(gx) > math.max(4, bw * ms) / 2 or math.abs(gy) > math.max(3, bh * ms) / 2
        if outside then gx, gy = 0, 0 end            -- (a click beside the block: it jumps to the cursor)
        drag = { kind = "map", key = "res", mx = mx, my = my, gx = gx, gy = gy, moved = outside,
            resPos = { x = p.x, y = p.y } }
        KeysOn(true)
    end)
    smap:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" and drag and drag.kind == "map" then StopDrag(true) end
    end)
    hit:SetScript("OnMouseDown", function(_, button)
        if not (work and Free()) then return end
        if button == "RightButton" then
            if drag then StopDrag(false) return end
            -- (T-292) a right click on an empty spot: add a group there
            local rx, ry = Cursor()
            if rx and not (TextAt(rx, ry) or RowAt(rx, ry) or BarAt(rx, ry)) then OpenAddMenu(rx, ry) end
            return
        end
        if button ~= "LeftButton" or drag then return end
        local mx, my = Cursor()
        local grip = mx and HandleAt(mx, my)           -- (T-293) a handle wins over a row, a text and a bar
        if grip then StartGrip(grip, mx, my) return end
        local text = mx and TextAt(mx, my)
        if text then StartText(text, mx, my) return end
        local row = mx and RowAt(mx, my)
        if not row then
            -- (T-291) a bar: a click edits it, a drag places the cast bar / moves the block of resource bars
            local bar = mx and BarAt(mx, my)
            if bar then
                local kind = BarKind(bar)
                local start
                if kind == "res" then
                    local p = MapPos()
                    start = { x = p.x, y = p.y }
                end
                drag = { key = bar, kind = kind, mx = mx, my = my, rect = pvBars[bar], moved = false, start = start }
                KeysOn(true)
            end
            return
        end
        drag = { key = row, mx = mx, my = my, rect = pvRects[row], moved = false }
        KeysOn(true)
    end)
    hit:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" and drag then StopDrag(true) end
    end)
    hit:SetScript("OnKeyDown", function(self, key)
        if InCombatLockdown() then return end
        if key == "ESCAPE" and drag then
            self:SetPropagateKeyboardInput(false)         -- (the Esc is ours: it must not close the window)
            StopDrag(false)
        else
            self:SetPropagateKeyboardInput(true)
        end
    end)
    hit:SetScript("OnHide", function()
        if drag and drag.grip then EndGrip(drag, false) end      -- (T-293) the values go back as they were
        drag = nil
        hovGrip, hovBar = nil, nil
        Hide()
        KeysOn(false)
    end)

    ------------------------------------------------------------------------
    -- Right: the slot list
    ------------------------------------------------------------------------
    -- T-287: everything from here down lives in `below`, a frame hung under the preview, so the page
    -- follows the preview's size. (`root` is `below` from here on; `page` is the widget's own frame.)
    local page = root
    local below = CreateFrame("Frame", nil, page)
    below:SetPoint("TOPLEFT", pbox, "BOTTOMLEFT", 0, -HINT_H)
    below:SetSize(W, 10)
    local root = below
    local LX, LW, LTOP = 0, 380, 0
    local head = UI.Text(root, "Groups in this style", 12, C.text)
    head:SetPoint("TOPLEFT", LX, LTOP - 2)
    local ROWS, ROW_H = 6, 24
    local listFrame = CreateFrame("Frame", nil, root)
    listFrame:SetPoint("TOPLEFT", LX, LTOP - 22)
    listFrame:SetSize(LW, ROWS * ROW_H)
    UI.Tex(listFrame, "BACKGROUND", C.field):SetAllPoints()
    UI.Outline(listFrame, C.line)
    local offset = 0
    local rows = {}
    local function RowButton(parentFrame, y)
        local b = CreateFrame("Button", nil, parentFrame)
        b:SetSize(LW - 2, ROW_H)
        b:SetPoint("TOPLEFT", 1, y)
        b.sel = UI.Tex(b, "BACKGROUND", C.accentSoft)
        b.sel:SetAllPoints()
        UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
        b.name = UI.Text(b, "", 12, C.text)
        b.name:SetPoint("LEFT", 10, 0)
        b.kind = UI.Text(b, "", 11, C.dim)
        b.kind:SetPoint("RIGHT", -10, 0)
        return b
    end
    for i = 1, ROWS do
        local b = RowButton(listFrame, -(i - 1) * ROW_H - 1)
        b:SetScript("OnClick", function(self)
            if self.index then sel = self.index; UI.RefreshAll() end
        end)
        rows[i] = b
    end
    listFrame:EnableMouseWheel(true)
    listFrame:SetScript("OnMouseWheel", function(_, d)
        local maxOff = math.max(0, #work.slots - ROWS)
        offset = math.max(0, math.min(maxOff, offset - d))
        UI.RefreshAll()
    end)
    -- the pseudo row, always under the list
    local resRow = RowButton(root, 0)
    resRow:SetPoint("TOPLEFT", LX + 0, LTOP - 22 - ROWS * ROW_H - 4)
    UI.Outline(resRow, C.line)
    resRow.name:SetText("Resource, cast and GCD bars")
    resRow.kind:SetText("bars")
    resRow:SetScript("OnClick", function() sel = "res"; UI.RefreshAll() end)

    local function SlotLabel(s, i)
        local n = ROLE_NAME[s.role] or s.role
        if s.role == "extraIcons" or s.role == "extraBars" then
            n = n .. " " .. tostring(s.id or i):gsub("^extra", "")
        end
        return n
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if not (work and root:IsVisible()) then return end
        local maxOff = math.max(0, #work.slots - ROWS)
        offset = math.min(offset, maxOff)
        for i = 1, ROWS do
            local b, idx = rows[i], offset + i
            local s = work.slots[idx]
            b.index = s and idx or nil
            b:SetShown(s ~= nil)
            if s then
                b.name:SetText(SlotLabel(s, idx))
                b.kind:SetText(s.display == "icons" and "icons" or "bars")
                b.sel:SetShown(sel == idx)
            end
        end
        resRow.sel:SetShown(sel == "res")
        titleFS:SetText(("Editing: %s%s"):format(baseName or ("a copy of " .. baseLabel), dirty and "  |cffffd100(not saved)|r" or ""))
    end

    ------------------------------------------------------------------------
    -- Slot buttons
    ------------------------------------------------------------------------
    local function NextExtraId()
        local used = {}
        for _, s in ipairs(work.slots) do used[s.id] = true end
        for i = 1, 99 do if not used["extra" .. i] then return "extra" .. i end end
        return "extra" .. (#work.slots + 1)
    end
    -- the look of a new slot: the Clean preset's slot of the display (a copy), sizes as plain sizes
    local function NewSlotStyle(role, display)
        local S, L = Sty(), Lib()
        local clean = S.Preset("clean")
        local from
        for _, s in ipairs(clean and clean.slots or {}) do
            if s.display == display then
                if s.role == role then from = s break end
                if not from and (s.role == "essential" or s.role == "bars") then from = s end
            end
        end
        local st = from and Copy(from.style) or L.StyleFor("clean", display)
        if role == "buffs" and from and from.sizeRule == "buffs" then L.SetIconSize(st, L.BuffSize(SizeOf(st))) end
        if role == "utility" and from and from.sizeRule == "utility" then L.SetIconSize(st, math.max(12, SizeOf(st) - 5)) end
        return st
    end
    local function AddSlot(role, display)
        if not Free() or #work.slots >= MAX_SLOTS then return end
        local id = (role == "extraIcons" or role == "extraBars") and NextExtraId() or role
        work.slots[#work.slots + 1] = { id = id, role = role, display = display, style = NewSlotStyle(role, display),
            place = { auto = true } }
        sel = #work.slots
        offset = math.max(0, #work.slots - ROWS)
        Mark()
        UI.RefreshAll()
    end
    -- (T-292) add a group whose centre starts at (mx, my) in the preview layer; turns the extra groups on
    AddHere = function(role, display, mx, my)
        if not (work and Free()) or #work.slots >= MAX_SLOTS or not mx then return end
        SESS.extras = true
        if exTog and exTog.Refresh then exTog:Refresh() end
        local n = #work.slots
        AddSlot(role, display)
        if #work.slots == n then return end
        local slot = work.slots[#work.slots]
        local cx, cy = mx, my
        if not IsShiftKeyDown() and math.abs(cx - layW / 2) <= SNAP then cx = layW / 2 end
        local row = RowOf(slot)
        if row and pvScale > 0 and StorePlace(slot, row, cx, cy) then
            Mark()
            Say("Group added here. Drag it to move it.")
        else
            Say("Group added. There is nothing to place it from yet.", true)
        end
        needPaint = true
        UI.RefreshAll()
    end
    local function Has(role)
        for _, s in ipairs(work.slots) do if s.role == role then return true end end
        return false
    end
    local function MissingRoles()
        local out = {}
        for _, role in ipairs(MAIN_ROLES) do if not Has(role) then out[#out + 1] = role end end
        return out
    end

    -- (the buttons stand in a block to the right of the list, level with its top)
    local BTN_X, BY = LX + LW + 16, LTOP - 22
    local function Btn(text, x, y, w, onClick, enabled, style)
        local b = UI.Button(root, text, w, 24, function() if Free() then onClick() end end, style)
        b:SetPoint("TOPLEFT", BTN_X + x, y)
        UI.refreshers[#UI.refreshers + 1] = function()
            if root:IsVisible() then b:Enable(Free() and (not enabled or enabled())) end
        end
        return b
    end
    Btn("+ Icon group", 0, BY, 110, function() AddSlot("extraIcons", "icons") end, function() return work and #work.slots < MAX_SLOTS end)
    Btn("+ Bar group", 116, BY, 110, function() AddSlot("extraBars", "bars") end, function() return work and #work.slots < MAX_SLOTS end)
    local addRole = UI.MenuButton(root, 110, "Add a main group", function(menu)
        local list = MissingRoles()
        if #list == 0 then menu:CreateTitle("All four are in the style") return end
        for _, role in ipairs(list) do
            menu:CreateButton(ROLE_NAME[role], function()
                AddSlot(role, role == "bars" and "bars" or "icons")
            end)
        end
    end)
    addRole:SetPoint("TOPLEFT", BTN_X + 232, BY)
    UI.refreshers[#UI.refreshers + 1] = function()
        if root:IsVisible() then addRole:Enable(Free() and work ~= nil and #MissingRoles() > 0 and #work.slots < MAX_SLOTS) end
    end
    local BY2 = BY - 30
    Btn("Remove", 0, BY2, 110, function()
        local i = sel
        if type(i) ~= "number" or not work.slots[i] then return end
        table.remove(work.slots, i)
        sel = #work.slots > 0 and math.min(i, #work.slots) or "res"
        Mark()
        UI.RefreshAll()
    end, function() return type(sel) == "number" and work and work.slots[sel] ~= nil end, "danger")
    local function Move(d)
        local i = sel
        if type(i) ~= "number" then return end
        local j = i + d
        if work.slots[i] and work.slots[j] then
            work.slots[i], work.slots[j] = work.slots[j], work.slots[i]
            sel = j
            Mark()
            UI.RefreshAll()
        end
    end
    Btn("Up", 116, BY2, 110, function() Move(-1) end, function() return type(sel) == "number" and sel > 1 end)
    Btn("Down", 232, BY2, 110, function() Move(1) end, function() return type(sel) == "number" and work and sel < #work.slots end)

    ------------------------------------------------------------------------
    -- Below: the controls of the picked slot (one form per kind of thing; the right one is shown)
    ------------------------------------------------------------------------
    local CY = LTOP - 22 - ROWS * ROW_H - 4 - ROW_H - 18       -- (under the list and its bars row)
    local ctlHead = UI.Text(root, "", 13, C.text)
    ctlHead:SetPoint("TOPLEFT", 0, CY)
    local FORM_Y = CY - 24
    -- T-291: a click on a bar of the preview picks its controls: scroll the page (the host's scroll
    -- frame, found by walking up) so they are in view
    function RevealControls()
        local sf = page:GetParent()
        while sf and not sf.SetVerticalScroll do sf = sf:GetParent() end
        if not sf then return end
        local top, at = page:GetTop(), ctlHead:GetTop()
        if not (top and at) then return end
        local max = sf:GetVerticalScrollRange() or 0
        sf:SetVerticalScroll(math.max(0, math.min(max, top - at - 12)))
    end
    local holders, forms = {}, {}
    local function Holder(id)
        local h = CreateFrame("Frame", nil, root)
        h:SetPoint("TOPLEFT", 0, FORM_Y)
        h:SetSize(W, 10)
        h:Hide()
        holders[id] = h
        local g = UI.Form(h, W, "styledesigner", nil, nil)
        forms[id] = g
        return g
    end
    -- the part picker of the pseudo row
    local partDD = UI.Dropdown(root, 200, function()
        return { { "Resource bars", "res" }, { "Cast bar", "cast" }, { "GCD bar", "gcd" } }
    end, function() return part end, function(v) part = v end)
    partDD:SetPoint("TOPRIGHT", root, "TOPLEFT", W, CY + 2)
    -- which form shows. Registered BEFORE the forms, so on every pass the right holder is visible when
    -- the forms' own refreshers (which skip a hidden holder) run
    local function ShowHolder()
        local which
        local s = Slot()
        if s then which = s.display == "icons" and "icons" or "bars" else which = part end
        for id, h in pairs(holders) do h:SetShown(id == which) end
        ctlHead:SetText(s and ("Style of " .. SlotLabel(s, sel) .. " (" .. (s.display == "icons" and "icons" or "bars") .. ")")
            or "Resource, cast and GCD bars")
        partDD:SetShown(not s)
        if not s then partDD:Refresh() end
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if work and root:IsVisible() then ShowHolder() end
    end
    local defaults = { icons = function() return NS.DEFAULTS.style end, bars = function() return NS.DEFAULTS.style end,
        res = function() return NS.DEFAULTS.resources end, cast = function() return NS.DEFAULTS.castbars.cast end,
        gcd = function() return NS.DEFAULTS.castbars.gcd end }

    -- the row builders of one form: tget() -> the table being edited (nil: nothing picked),
    -- dget() -> the table of defaults for a key that isn't set
    local function Rows(g, tget, dget, extraOn)
        local R = {}
        local function On() return Free() and tget() ~= nil and (not extraOn or extraOn()) end
        local function Val(key, fallback)
            local t = tget()
            if not t then return fallback end
            local v = t[key]
            if v == nil then
                local d = dget and dget()
                if d then v = Lib().PathGet(d, key) end
            end
            if v == nil then v = fallback end
            return Shown(v, key)
        end
        local function Put(key, v)
            local t = tget()
            if not t or not Free() then return end
            if type(v) == "table" then v = Copy(v) else v = Stored(v, key) end
            t[key] = v
            Mark()
        end
        function R.Slider(label, key, lo, hi, fallback, step)
            g:Row(function() return label end, function(cell)
                return UI.Slider(cell, lo, hi, step or 1, function() return Val(key, fallback) end, function(v) Put(key, v) end, 130)
            end, On)
        end
        function R.Toggle(label, key, fallback)
            g:Row(function() return label end, function(cell)
                return UI.Toggle(cell, function() return Val(key, fallback) == true end, function(v) Put(key, v and true or false) end)
            end, On)
        end
        function R.Color(label, key, alpha, fallback)
            g:Row(function() return label end, function(cell)
                return UI.Swatch(cell, function() return Val(key, fallback or { 1, 1, 1, 1 }) end, function(v) Put(key, v) end, alpha)
            end, On)
        end
        function R.Media(label, key, kind)
            g:Row(function() return label end, function(cell)
                return UI.MediaPicker(cell, 240, kind, function() return Val(key, nil) end, function(v) Put(key, v) end)
            end, On, true)
        end
        function R.Drop(label, key, items, fallback, w)
            g:Row(function() return label end, function(cell)
                return UI.Dropdown(cell, w or 160, items, function() return Val(key, fallback) end, function(v) Put(key, v) end)
            end, On)
        end
        return R, On, Val, Put
    end
    local OUTLINES = function() return { { "None", "" }, { "Outline", "OUTLINE" }, { "Thick outline", "THICKOUTLINE" } } end

    -- (T-284) the picked slot's place: what it is, and a way back to the automatic one
    local function PlaceRow(g)
        g:Row(function()
            local s = Slot()
            return "Place: " .. (s and PlaceText(s) or "")
        end, function(cell)
            return UI.Button(cell, "Reset to automatic", 150, 24, function()
                local s = Slot()
                if not s or not Free() then return end
                s.place = { auto = true }
                Mark()
                UI.RefreshAll()
            end)
        end, function()
            local s = Slot()
            return Free() and s ~= nil and RowOf(s) ~= nil and PlaceState(s) ~= "auto"
        end, true)
    end

    -- (T-288) where the time, count and name texts stand: the style's own layout (looks.textLayout, dragged
    -- in the preview), or, while it has none, the player's current one
    local function TextsRow(g)
        g:Row(function()
            local own = work and type(work.looks) == "table" and type(work.looks.textLayout) == "table"
            return own and "Texts: from this style" or "Texts: from my current setup"
        end, function(cell)
            return UI.Button(cell, "Use my current texts", 170, 24, function()
                if not (work and Free() and NS.db and type(NS.db.textLayout) == "table") then return end
                if type(work.looks) ~= "table" then work.looks = {} end
                work.looks.textLayout = Copy(NS.db.textLayout)
                Mark()
                UI.RefreshAll()
            end)
        end, function() return Free() and work ~= nil end, true)
    end

    -- icons
    do
        local g = Holder("icons")
        PlaceRow(g)
        TextsRow(g)
        local R, On, Val = Rows(g, SlotStyle, defaults.icons)
        -- the icon size keeps the proportions of a group with its own width / height (Looks.SetIconSize)
        g:Row(function() return "Icon size" end, function(cell)
            return UI.Slider(cell, 12, 128, 1, function()
                local st = SlotStyle()
                return st and Shown(SizeOf(st), "iconSize") or 36
            end, function(v)
                local st = SlotStyle()
                if not st or not Free() then return end
                Lib().SetIconSize(st, Stored(v, "iconSize"))
                Mark()
            end, 130)
        end, On)
        R.Slider("Icon spacing", "iconSpacing", -2, 30, 4)
        R.Slider("Icons per row", "perRow", 1, 20, 8)
        R.Drop("Icons grow", "growH", function() return { { "Right", "RIGHT" }, { "Left", "LEFT" }, { "From the center", "CENTER" } } end, "RIGHT")
        R.Drop("New rows grow", "growV", function() return { { "Down", "DOWN" }, { "Up", "UP" } } end, "DOWN")
        R.Slider("Icon zoom (%)", "iconZoom", 0, 60, 0)
        R.Toggle("Border", "border", true)
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Time text size", "iconFontSize", 6, 32, 14)
        R.Slider("Stack text size", "iconStackSize", 6, 32, 14)
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    -- bars
    do
        local g = Holder("bars")
        PlaceRow(g)
        TextsRow(g)
        local R = Rows(g, SlotStyle, defaults.bars)
        R.Slider("Width", "width", 40, 600, 220)
        R.Slider("Height", "height", 4, 60, 22)
        R.Slider("Spacing", "spacing", 0, 20, 2)
        R.Drop("Bars grow", "grow", function() return { { "Down", "DOWN" }, { "Up", "UP" } } end, "DOWN")
        R.Slider("Icon zoom (%)", "iconZoom", 0, 60, 0)
        R.Toggle("Class color", "classColor", false)
        R.Color("Fill color", "fillColor", true, { 0.3, 0.65, 1, 1 })
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.55 })
        R.Toggle("Spark", "spark", true)
        R.Toggle("Border", "border", true)
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Text size", "fontSize", 6, 32, 12)
        R.Slider("Stack text size", "stackSize", 6, 32, 13)
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Texture", "texture", "statusbar")
        R.Media("Background texture", "bgTexture", "statusbar")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    -- resource, cast and GCD bars: Looks KEYS.res / cast / gcd
    local function Tbl(name) return function() return work and work[name] end end
    do
        local g = Holder("res")
        -- (T-291) where the block of resource bars sits on the screen: the style's resPos, or nothing (each
        -- player keeps their own); every group that hangs from the bars follows when the style is applied
        local halfW, halfH = math.floor(UIParent:GetWidth() / 2), math.floor(UIParent:GetHeight() / 2)
        local function SetRes(field, v)
            if not (work and Free()) then return end
            if type(work.resPos) ~= "table" then
                local p = MapPos()
                work.resPos = { x = p.x, y = p.y }
            end
            work.resPos[field] = v
            Mark()
        end
        g:Row(function() return "Block position X" end, function(cell)
            return UI.Slider(cell, -halfW, halfW, 1, function() return Round((MapPos()).x) end,
                function(v) SetRes("x", v) end, 130)
        end, function() return Free() and work ~= nil end)
        g:Row(function() return "Block position Y" end, function(cell)
            return UI.Slider(cell, -halfH, halfH, 1, function() return Round((MapPos()).y) end,
                function(v) SetRes("y", v) end, 130)
        end, function() return Free() and work ~= nil end)
        g:Buttons({
            { "Use my current position", function()
                local S = Sty()
                local p = S and S.ResPos and S.ResPos()
                if p and work and Free() then
                    work.resPos = { x = p.x, y = p.y }
                    Mark()
                else
                    Say("There is no resource bar position to read here.", true)
                end
            end, function() return Free() and work ~= nil end, 190 },
            { "Keep each player's own", function()
                if work and Free() then work.resPos = nil; Mark() end
            end, function() return Free() and work ~= nil and work.resPos ~= nil end, 170 },
        })
        g:Note(function()
            return work and work.resPos
                and "Block position: set. Applying the style moves the resource bars there, and every group that hangs from them."
                or "Block position: not set. Each player keeps their own place (drag a bar in the preview, or the screen map, to set it)."
        end, 30)
        local R = Rows(g, Tbl("res"), defaults.res)
        R.Toggle("Show power bar", "power.enabled", true)
        R.Slider("Power bar height", "power.height", 2, 60, 14)
        R.Slider("Class resource height", "class.height", 2, 60, 10)
        R.Slider("Class segment gap", "class.gap", 0, 12, 1)
        -- (T-297) one texture for every bar (the resource bars, the cast bar and the GCD bar), and a bar's own:
        -- a resource bar's is the style's res["key.texture"] (absent = the shared one), the cast and GCD bars
        -- keep theirs in work.cast / work.gcd
        local function TexOn() return Free() and work ~= nil end
        g:Row(function() return "Texture for all bars" end, function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", function()
                local t = work and work.res
                return type(t) == "table" and t.texture or nil
            end, function(v)
                if not (work and Free() and type(v) == "string") then return end
                for _, name in ipairs({ "res", "cast", "gcd" }) do
                    if type(work[name]) ~= "table" then work[name] = {} end
                    work[name].texture = v
                end
                for key in pairs(work.res) do          -- (every bar's own choice goes: they all follow this one)
                    if type(key) == "string" and key:find("%.texture$") then work.res[key] = nil end
                end
                work.res.textureAll = true             -- (T-300) Apply clears the player's own per-bar textures too
                Mark()
            end, function() return { 0.55, 0.57, 0.62 } end)
        end, TexOn, true)
        g:Block(TEX_ROWS * 28 + 26, function(fr, w)
            UI.Text(fr, "Each bar", 12, C.text):SetPoint("TOPLEFT", 0, -2)
            local colW = math.floor(w / 2)
            local cells = {}
            local function Tint() return { 0.55, 0.57, 0.62 } end
            for i, def in ipairs(TEX_BARS) do
                local cell = CreateFrame("Frame", nil, fr)
                cell:SetSize(colW, 26)
                local lbl = UI.Text(cell, def.label, 12, C.dim)
                lbl:SetPoint("LEFT", 0, 0)
                lbl:SetWidth(112)
                local isRes = def.key ~= "cast" and def.key ~= "gcd"
                local key = isRes and (def.key .. ".texture") or nil
                local pick = UI.MediaPicker(cell, colW - 126, "statusbar", function()
                    if not work then return nil end
                    if isRes then return type(work.res) == "table" and work.res[key] or nil end
                    local t = work[def.key]
                    return type(t) == "table" and t.texture or (type(work.res) == "table" and work.res.texture) or nil
                end, function(v)
                    if not (work and Free()) then return end
                    if isRes then
                        if type(work.res) ~= "table" then work.res = {} end
                        work.res[key] = v                  -- (nil: the bar follows the shared texture)
                    else
                        if v == nil then return end
                        if type(work[def.key]) ~= "table" then work[def.key] = {} end
                        work[def.key].texture = v
                    end
                    if v ~= nil and type(work.res) == "table" then work.res.textureAll = nil end   -- (T-300)
                    Mark()
                end, Tint, isRes and "Same as all bars" or nil)
                pick:SetPoint("LEFT", 118, 0)
                cells[i] = { cell = cell, pick = pick, def = def }
            end
            UI.refreshers[#UI.refreshers + 1] = function()
                if not (work and fr:IsVisible()) then return end
                local n = 0
                for _, c in ipairs(cells) do
                    local show = TexBarHas(c.def.key)
                    c.cell:SetShown(show)
                    if show then
                        c.cell:ClearAllPoints()
                        c.cell:SetPoint("TOPLEFT", fr, "TOPLEFT", (n % 2) * colW, -24 - math.floor(n / 2) * 28)
                        n = n + 1
                        c.pick:Refresh()
                        c.pick:Enable(Free())
                    end
                end
            end
        end)
        -- (T-298) which resource bars show their text (the placeholder in the preview): on = the bar's usual
        -- mode, off = none; a bar the spec doesn't show has no toggle
        g:Block(TEX_ROWS * 28 + 26, function(fr, w)
            UI.Text(fr, "Show text on", 12, C.text):SetPoint("TOPLEFT", 0, -2)
            local colW = math.floor(w / 2)
            local cells = {}
            for i, def in ipairs(TEXT_BARS) do
                local cell = CreateFrame("Frame", nil, fr)
                cell:SetSize(colW, 26)
                local lbl = UI.Text(cell, def.label, 12, C.dim)
                lbl:SetPoint("LEFT", 0, 0)
                lbl:SetWidth(112)
                local tg = UI.Toggle(cell, function()
                    local v = BX.TextValue(work and work.res, def.key)
                    return v ~= "none" and v ~= false
                end, function(on)
                    if not (work and Free()) then return end
                    if type(work.res) ~= "table" then work.res = {} end
                    local off = TEXT_OFF[def.key]
                    if off == nil then off = "none" end
                    work.res[TextField(def.key)] = on and TEXT_ON[def.key] or off
                    Mark()
                end)
                tg:SetPoint("LEFT", 118, 0)
                cells[i] = { cell = cell, tg = tg, def = def }
            end
            UI.refreshers[#UI.refreshers + 1] = function()
                if not (work and fr:IsVisible()) then return end
                local n = 0
                for _, c in ipairs(cells) do
                    local show = TexBarHas(c.def.key)
                    c.cell:SetShown(show)
                    if show then
                        c.cell:ClearAllPoints()
                        c.cell:SetPoint("TOPLEFT", fr, "TOPLEFT", (n % 2) * colW, -24 - math.floor(n / 2) * 28)
                        n = n + 1
                        if c.tg.Refresh then c.tg:Refresh() end
                        if c.tg.Enable then c.tg:Enable(Free()) end
                    end
                end
            end
        end)
        R.Media("Background texture", "bgTexture", "statusbar")
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.6 })
        R.Toggle("Border", "border", true)
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Text size", "fontSize", 6, 32, 12)
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    do
        local g = Holder("cast")
        local R = Rows(g, Tbl("cast"), defaults.cast)
        local W_ = Rows(g, function() return work end, nil)
        W_.Drop("Where the cast bar goes", "castPlace", function()
            return { { "Above the resources", "above" }, { "Below the Utility row", "below" }, { "Free (drag it anywhere)", "free" } }
        end, "above", 220)
        -- (T-291) a cast bar dragged in the preview is free at a spot from the resource bar; this clears it
        g:Buttons({
            { "Back to the automatic spot", function()
                if work and Free() then work.castPos = nil; work.castPlace = "above"; Mark() end
            end, function() return Free() and work ~= nil and work.castPlace == "free" and work.castPos ~= nil end, 200 },
        })
        R.Slider("Width", "width", 20, 800, 240)
        R.Slider("Height", "height", 2, 60, 20)
        R.Toggle("Show icon", "showIcon", true)
        R.Toggle("Icon on the right", "iconRight", false)
        R.Toggle("Show spell name", "showName", true)
        R.Toggle("Show cast time", "showTimer", true)
        R.Toggle("Class color", "classColor", false)
        R.Color("Color", "color", true, { 0.9, 0.73, 0.27, 1 })
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.6 })
        R.Toggle("Spark", "spark", true)
        R.Toggle("Border", "border", true)
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Spell name size", "nameSize", 6, 32, 11)
        R.Slider("Timer size", "timerSize", 6, 32, 11)
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Texture", "texture", "statusbar")
        R.Media("Background texture", "bgTexture", "statusbar")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    do
        local g = Holder("gcd")
        local R = Rows(g, Tbl("gcd"), defaults.gcd)
        local W_ = Rows(g, function() return work end, nil)
        W_.Toggle("Show the GCD bar above the cast bar", "gcdOn", false)
        R.Slider("Height", "height", 2, 60, 10)
        R.Toggle("Class color", "classColor", false)
        R.Color("Color", "color", true, { 0.27, 0.73, 0.9, 1 })
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.6 })
        R.Toggle("Spark", "spark", true)
        R.Toggle("Border", "border", true)
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Media("Texture", "texture", "statusbar")
        R.Media("Background texture", "bgTexture", "statusbar")
        g:Finish()
    end
    local ctlH = 0
    for _, h in pairs(holders) do ctlH = math.max(ctlH, h:GetHeight()) end

    ------------------------------------------------------------------------
    -- Bottom: save, apply
    ------------------------------------------------------------------------
    local BOT = FORM_Y - ctlH - 14
    local function DoSave(name)
        if InCombatLockdown() then Say(Why("in combat"), true) return false end
        local S = Sty()
        local copy = Copy(work)
        copy.from = "capture"
        BX.FillText(copy)
        local ok, why = S.Save(name, copy)
        if not ok then
            if why == "in combat" then Say(Why(why), true) else Say("Not saved: " .. tostring(why) .. ".", true) end
            return false
        end
        local clean = name:match("^%s*(.-)%s*$")
        work.name = clean
        baseName, baseLabel = clean, clean
        dirty = false
        if useDefault then S.SetDefault(clean) end
        Say(("Style \"%s\" saved%s. Groups you already have didn't change."):format(clean, useDefault and " and used for new groups" or ""))
        if opts.onSave then pcall(opts.onSave, clean) end
        return true
    end
    local function SaveAs()
        UI.Dialog({
            owner = opts.owner or root, title = "Save style",
            text = "Name for this style:", edit = baseName or "", accept = "Save",
            onAccept = function(name)
                name = (name or ""):match("^%s*(.-)%s*$")
                if name == "" then return false, "Type a name." end
                local exists = false
                for _, e in ipairs(Sty().List()) do
                    if not e.preset and e.name == name then exists = true end
                end
                if exists and name ~= baseName then
                    C_Timer.After(0, function()
                        Ask("Replace style?", "A style called \"" .. name .. "\" exists. Replace it with this one?", "Replace",
                            function() DoSave(name) end, true)
                    end)
                    return
                end
                DoSave(name)
                UI.RefreshAll()
            end,
        })
    end
    local function BB(text, x, w, onClick, enabled, style)
        local b = UI.Button(root, text, w, 26, function() if Free() then onClick() end end, style)
        b:SetPoint("TOPLEFT", x, BOT)
        UI.refreshers[#UI.refreshers + 1] = function()
            if root:IsVisible() then b:Enable(Free() and work ~= nil and (not enabled or enabled())) end
        end
        return b
    end
    BB("Save", 0, 100, function()
        if baseName then
            Ask("Replace style?", "Replace the saved style \"" .. baseName .. "\" with your changes?", "Replace",
                function() DoSave(baseName) end, true)
        else
            SaveAs()
        end
    end, function() return dirty or baseName == nil end, "accent")
    BB("Save as...", 106, 110, SaveAs)
    -- (the working copy goes to the spec as it is: nothing is saved first; Undo takes it back)
    BB("Apply to this spec", 222, 150, function()
        local tag = Spec()
        Ask("Apply this style?", "This replaces the look of all groups of " .. NS.SpecName(tag)
            .. " and of the resource, cast and GCD bars. Groups you moved stay where they are.", "Apply", function()
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            local copy = Copy(work)
            BX.FillText(copy)                -- (T-313) what the toggles show is what Apply writes
            local ok, why = Sty().Apply(copy, tag)
            if ok then Say("Style applied.") else Say(Why(why), true) end
        end)
    end)
    BB("Undo", 378, 90, function()
        local ok, why = Sty().Undo()
        if ok then Say("Put back.") else Say(Why(why), true) end
    end, function() return Sty().CanUndo() end)
    local tick = UI.Toggle(root, function() return useDefault end, function(v) useDefault = v == true end)
    tick:SetPoint("TOPLEFT", 500, BOT - 2)
    UI.refreshers[#UI.refreshers + 1] = function() if root:IsVisible() then tick:Refresh() end end
    local tickLbl = UI.Text(root, "Use it for new groups (when saved)", 12, C.text)
    tickLbl:SetPoint("LEFT", tick, "RIGHT", 8, 0)

    local note = UI.Text(root, "", 11, C.dim)
    note:SetPoint("TOPLEFT", 0, BOT - 36)
    note:SetPoint("RIGHT", root, "RIGHT", 0, 0)
    note:SetJustifyH("LEFT")
    note:SetWordWrap(true)
    local msgFS = UI.Text(root, "", 12, C.text)
    msgFS:SetPoint("TOPLEFT", 0, BOT - 70)
    msgFS:SetPoint("RIGHT", root, "RIGHT", 0, 0)
    msgFS:SetJustifyH("LEFT")
    UI.refreshers[#UI.refreshers + 1] = function()
        if not root:IsVisible() then return end
        local base = "A style is a snapshot: saving it never moves groups you already have. Only \"Apply to this spec\" restyles groups."
        if not Free() then base = "|cffffd100Locked in combat: the designer works again when it ends.|r  " .. base end
        note:SetText(base)
        msgFS:SetText(msg)
    end

    root:SetHeight(-(BOT - 96))
    -- (the page is as tall as it is with the preview at its biggest, so the host never clips it)
    D.height = -PV_TOP + PV_MAX_H + HINT_H + -(BOT - 96)
    page:SetHeight(D.height)
    page:HookScript("OnShow", function()
        if not work then Load("current") end
    end)
    -- the first start (the host shows the widget after creating it; a hidden host loads on first show)
    if opts.start then Load(opts.start) end
    return D
end
