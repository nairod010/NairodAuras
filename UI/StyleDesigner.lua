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
local HINT = "Drag a row to place it. Places are used for new groups and for groups still where the setup put them."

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
        if type(v) == "table" then out[key] = Copy(v) else out[key] = Shown(v, key) end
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
    local layW = PV_W - 12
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
            gcd = work.gcdOn == true,
            bars = { power = true, cast = true, class = true },
            k = k, maxScale = 1.3 * SESS.pct / 100, box = { w = layW, h = layH },
        }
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
        if ok then
            local rects, s = lay:Rects()
            pvScale = s
            local ox, oy = (layW - pvW) / 2, (layH - pvH) / 2
            for key, r in pairs(rects) do
                pvRects[key] = { x = ox + r.x, y = oy + r.y, w = r.w, h = r.h }
            end
            for _, t in ipairs((lay:TextRects())) do
                pvTexts[#pvTexts + 1] = { row = t.row, kind = t.kind, key = t.key, x = ox + t.x, y = oy + t.y, w = t.w, h = t.h,
                    region = { x = ox + t.region.x, y = oy + t.region.y, w = t.region.w, h = t.region.h } }
            end
        end
        local ok2, err2 = pcall(PaintChips)
        if not ok2 then NS.Error("style designer", "chips: " .. tostring(err2)) end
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
    local drag                                  -- { key, mx, my, rect, moved, ghost = { x, y, w, h } }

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
    local function StartText(t, mx, my)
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

    local function StopDrag(commit)
        local d = drag
        drag = nil
        Hide()
        KeysOn(false)
        if d and d.text then EndText(d, commit) return end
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
        local g, a = d.ghost, pvRects.anchor
        if not g or pvScale <= 0 then return end
        -- (centre to centre from a rectangle, y up, UI units)
        local function Off(r)
            return math.floor(((g.x + g.w / 2) - (r.x + r.w / 2)) / pvScale + 0.5),
                math.floor(-((g.y + g.h / 2) - (r.y + r.h / 2)) / pvScale + 0.5)
        end
        -- T-286: the fallback row: Essential (unless it is the dragged one), else the first other drawn
        -- row of the style that doesn't hang from the dragged one
        local fb
        local myRel = RelOfRow(d.key)
        local function Hangs(s, hops)             -- does s hang (in the no-bar case) from the dragged slot?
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
            local s = row ~= d.key and pvRects[row] and SlotFor(row) or nil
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

    local function Update()
        if not (work and Free() and hit:IsVisible()) then
            if drag then StopDrag(false) end          -- (a text goes back as it was)
            Hide()
            return
        end
        local mx, my = Cursor()
        if not mx then Hide() return end
        if drag and drag.text then
            TextDragUpdate(drag, mx, my)
            return
        end
        if drag then
            if not drag.moved and (math.abs(mx - drag.mx) >= MOVE_MIN or math.abs(my - drag.my) >= MOVE_MIN) then
                drag.moved = true
            end
            if not drag.moved then return end
            local r = drag.rect
            local x, y = r.x + (mx - drag.mx), r.y + (my - drag.my)
            local vx, vy
            if not IsShiftKeyDown() then x, y, vx, vy = Snapped(drag.key, x, y, r.w, r.h) end
            drag.ghost = { x = x, y = y, w = r.w, h = r.h }
            Put(ghost, x, y, r.w, r.h)
            ghost.label:SetText(RowName(drag.key))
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
        -- (T-288) a text under the cursor wins over the row it stands on
        local text = TextAt(mx, my)
        if text then
            Put(tvh, text.x, text.y, text.w, text.h)
            tvh.label:SetText(TEXT_NAME[text.key] or text.key)
            tvh:Show()
            hov:Hide()
            SetHint(("Text positions are shared by every %s group, as on the Text tab: moving this moves them all."):format(
                text.kind == "icons" and "icon" or "bar"))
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
        else
            hov:Hide()
        end
    end
    hit:SetScript("OnUpdate", Update)
    hit:SetScript("OnMouseDown", function(_, button)
        if not (work and Free()) then return end
        if button == "RightButton" then
            if drag then StopDrag(false) end
            return
        end
        if button ~= "LeftButton" or drag then return end
        local mx, my = Cursor()
        local text = mx and TextAt(mx, my)
        if text then StartText(text, mx, my) return end
        local row = mx and RowAt(mx, my)
        if not row then return end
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
        drag = nil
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
    local BX, BY = LX + LW + 16, LTOP - 22
    local function Btn(text, x, y, w, onClick, enabled, style)
        local b = UI.Button(root, text, w, 24, function() if Free() then onClick() end end, style)
        b:SetPoint("TOPLEFT", BX + x, y)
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
    addRole:SetPoint("TOPLEFT", BX + 232, BY)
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
        local R = Rows(g, Tbl("res"), defaults.res)
        R.Slider("Power bar height", "power.height", 2, 60, 14)
        R.Slider("Class resource height", "class.height", 2, 60, 10)
        R.Slider("Class segment gap", "class.gap", 0, 12, 1)
        R.Media("Texture", "texture", "statusbar")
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
        R.Slider("Height", "height", 2, 60, 20)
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
