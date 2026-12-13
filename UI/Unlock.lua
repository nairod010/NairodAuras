-- Unlock: moving the groups on screen.
--   toolbar : Exit, grid (on / dim / off) and its size, snapping, dark
--             backdrop, coordinates, Lock & save
--   grid    : lines over the whole screen, brighter through its centre
--   movers  : one per group of the spec being played, the group's real size,
--             labelled; drag to move (snapping to other groups, the screen's
--             centre and edges, else the grid); click to select: coordinates,
--             a cog menu and Anchor | Grow shortcuts; arrow keys nudge it
--   anchors : a group's position is "this point of mine, on that point of
--             that frame, plus x / y": the screen, another group, or any
--             named frame (the Cooldown Manager's bars, unit frames...)
--   session : a snapshot of every place when unlock mode opens, and an undo
--             stack (one entry per drag, nudge burst, anchor change, Place,
--             Center, Reset or width match). Undo / Ctrl+Z steps back, Cancel
--             puts everything back and leaves, Lock & save keeps it.
--   panel   : under the toolbar, for the selected mover: X / Y, points, anchor
-- Leaves on Escape (keeps), Cancel (reverts), or Lock & save (keeps). Combat
-- pauses it (movers hidden, the session and its undo kept) until the fight ends.
-- (T-328: the position half - the registry, anchors, widths, the undo session, Enter / Exit
-- and the lock - is Core/Position.lua, which creates NS.Unlock. This file is the mover window
-- and plugs in through U.MoverEnter / MoverClose / MoverRefresh / ToolbarRefresh.)
local ADDON, NS = ...

local U = NS.Unlock
local UI = NS.UI
local C = UI.C

local POINTS = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }
local POINT_NAMES = { TOPLEFT = "Top left", TOP = "Top", TOPRIGHT = "Top right", LEFT = "Left", CENTER = "Center",
    RIGHT = "Right", BOTTOMLEFT = "Bottom left", BOTTOM = "Bottom", BOTTOMRIGHT = "Bottom right" }
local SNAP = 8

-- what the position half hands to the window
local K = U.shared
local Grp, Frames, Placed = K.Grp, K.Frames, K.Placed
local Capture, Commit, CheckSession, FlushNudge = K.Capture, K.Commit, K.CheckSession, K.FlushNudge
local PointXY, RectUI, EffectiveGroup = K.PointXY, K.RectUI, K.EffectiveGroup
local Settings = U.Settings

local toolbar                                   -- (built below)
-- the position half redraws the toolbar after an undo entry, a hint, a spec change
function U.ToolbarRefresh()
    if toolbar then toolbar.Refresh() end
end

----------------------------------------------------------------------------
-- Overlay: backdrop, grid, guides
----------------------------------------------------------------------------

local overlay, gridLines, guides      -- (toolbar: declared with the session above)
local panel                           -- the selected mover's panel (under the toolbar)
local PanelRefresh                    -- fills it (set when the toolbar is built)
local UpdateLinks, HideLinks          -- (T-170) the anchor lines (defined after the movers)
function U.Typing() return false end  -- (replaced when the panel is built: an X / Y box has the keys)

local function BuildOverlay()
    overlay = CreateFrame("Frame", "MyAuraBarsUnlock", UIParent)
    overlay:SetAllPoints(UIParent)
    overlay:SetFrameStrata("BACKGROUND")
    overlay:Hide()
    overlay.dark = UI.Tex(overlay, "BACKGROUND", { 0, 0, 0, 0.45 })
    overlay.dark:SetAllPoints()
    gridLines = {}
    guides = {}
    for i = 1, 2 do
        local t = UI.Tex(overlay, "OVERLAY", C.accent)
        t:Hide()
        guides[i] = t
    end
    -- the movers and toolbar sit above everything else
    overlay.top = CreateFrame("Frame", nil, UIParent)
    overlay.top:SetAllPoints(UIParent)
    overlay.top:SetFrameStrata("FULLSCREEN")
    overlay.top:Hide()
    -- keyboard: arrows nudge, Escape leaves
    overlay.top:EnableKeyboard(true)
    overlay.top:SetPropagateKeyboardInput(true)
    overlay.top:SetScript("OnKeyDown", function(self, key)
        local step = IsShiftKeyDown() and 10 or 1
        local d = ({ UP = { 0, step }, DOWN = { 0, -step }, LEFT = { -step, 0 }, RIGHT = { step, 0 } })[key]
        if U.paused or U.Typing() then
            -- a box has the keys (an edit box takes them itself; this is the safety net)
            self:SetPropagateKeyboardInput(true)
        elseif key == "Z" and IsControlKeyDown() then
            self:SetPropagateKeyboardInput(false)
            U.Undo()
        elseif key == "ESCAPE" and U.Picking() then
            self:SetPropagateKeyboardInput(false)
            U.StopPick()
        elseif key == "ESCAPE" then
            self:SetPropagateKeyboardInput(false)
            U.Exit()
        elseif d and U.selected then
            self:SetPropagateKeyboardInput(false)
            U.Nudge(U.selected, d[1], d[2])
        else
            self:SetPropagateKeyboardInput(true)
        end
    end)
end

local function DrawGrid()
    local s = Settings()
    for _, t in ipairs(gridLines) do t:Hide() end
    overlay.dark:SetShown(s.dark)
    if s.grid == "off" then return end
    local w, h = UIParent:GetWidth(), UIParent:GetHeight()
    local size = math.max(8, s.gridSize)
    local alpha = s.grid == "dim" and 0.07 or 0.16
    local n = 0
    local function Line(vertical, offset, centre)
        n = n + 1
        local t = gridLines[n]
        if not t then
            t = overlay:CreateTexture(nil, "ARTWORK")
            t:SetTexture("Interface\\Buttons\\WHITE8X8")
            gridLines[n] = t
        end
        t:ClearAllPoints()
        if vertical then
            t:SetPoint("TOP", overlay, "TOP", offset, 0)
            t:SetPoint("BOTTOM", overlay, "BOTTOM", offset, 0)
            t:SetWidth(centre and 2 or 1)
        else
            t:SetPoint("LEFT", overlay, "LEFT", 0, offset)
            t:SetPoint("RIGHT", overlay, "RIGHT", 0, offset)
            t:SetHeight(centre and 2 or 1)
        end
        if centre then
            t:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], alpha * 3)
        else
            t:SetVertexColor(1, 1, 1, alpha)
        end
        t:Show()
    end
    -- from the centre outwards, so the centre lines are exact
    for x = 0, w / 2, size do
        Line(true, x, x == 0)
        if x > 0 then Line(true, -x) end
    end
    for y = 0, h / 2, size do
        Line(false, y, y == 0)
        if y > 0 then Line(false, -y) end
    end
end

local function Guide(i, vertical, at)
    local t = guides[i]
    t:ClearAllPoints()
    if vertical then
        t:SetPoint("TOP", overlay, "TOPLEFT", at, 0)
        t:SetPoint("BOTTOM", overlay, "BOTTOMLEFT", at, 0)
        t:SetWidth(1)
    else
        t:SetPoint("LEFT", overlay, "BOTTOMLEFT", 0, at)
        t:SetPoint("RIGHT", overlay, "BOTTOMRIGHT", 0, at)
        t:SetHeight(1)
    end
    t:Show()
end

----------------------------------------------------------------------------
-- Movers
----------------------------------------------------------------------------

local function Rect(f)
    local l, r, t, b = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom()
    if not l then return nil end
    return { l = l, r = r, t = t, b = b, cx = (l + r) / 2, cy = (t + b) / 2 }
end

-- the nearest snap for a moving rectangle: returns dx, dy adjustments and guides
local function Snap(gid, rect)
    local s = Settings()
    local dx, dy, gx, gy
    local best = SNAP + 1
    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    local xs = { W / 2, 0, W }
    local ys = { H / 2, 0, H }
    for other, m in pairs(U.movers) do
        if other ~= gid and m:IsShown() then
            local o = Rect(m)
            if o then
                for _, v in ipairs({ o.l, o.r, o.cx }) do xs[#xs + 1] = v end
                for _, v in ipairs({ o.t, o.b, o.cy }) do ys[#ys + 1] = v end
            end
        end
    end
    if s.snap then
        for _, edge in ipairs({ rect.l, rect.r, rect.cx }) do
            for _, x in ipairs(xs) do
                local d = x - edge
                if math.abs(d) < math.abs(best) and math.abs(d) <= SNAP then best, dx, gx = d, d, x end
            end
        end
        best = SNAP + 1
        for _, edge in ipairs({ rect.t, rect.b, rect.cy }) do
            for _, y in ipairs(ys) do
                local d = y - edge
                if math.abs(d) < math.abs(best) and math.abs(d) <= SNAP then best, dy, gy = d, d, y end
            end
        end
        -- else the grid (aligned to the screen's centre)
        if s.grid ~= "off" then
            local size = math.max(8, s.gridSize)
            if not dx then
                local rel = rect.l - W / 2
                dx = math.floor(rel / size + 0.5) * size - rel
            end
            if not dy then
                local rel = rect.t - H / 2
                dy = math.floor(rel / size + 0.5) * size - rel
            end
        end
    end
    return dx or 0, dy or 0, gx, gy
end

local function StartDrag(m)
    local gid = m.gid
    U.Select(gid)
    FlushNudge()
    CheckSession()
    local g = Grp(gid)
    local scale = UIParent:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    m.drag = { x = cx / scale, y = cy / scale, px = g.pos.x or 0, py = g.pos.y or 0, rect = Rect(m), before = Capture() }
    m:SetScript("OnUpdate", function()
        local d = m.drag
        if not d or not d.rect then return end
        local nx, ny = GetCursorPosition()
        local mx, my = nx / scale - d.x, ny / scale - d.y
        local r = d.rect
        local moved = { l = r.l + mx, r = r.r + mx, t = r.t + my, b = r.b + my, cx = r.cx + mx, cy = r.cy + my }
        local sx, sy, gx, gy = Snap(gid, moved)
        guides[1]:Hide()
        guides[2]:Hide()
        if gx then Guide(1, true, gx) end
        if gy then Guide(2, false, gy) end
        U.DragTo(gid, math.floor(d.px + mx + sx + 0.5), math.floor(d.py + my + sy + 0.5))   -- (core: writes pos and applies at once)
        U.RefreshMover(gid)
    end)
end

local function StopDrag(m)
    m:SetScript("OnUpdate", nil)
    local before = m.drag and m.drag.before
    m.drag = nil
    guides[1]:Hide()
    guides[2]:Hide()
    Commit(before)                              -- one entry per drag (none if it did not move)
    U.Refresh()
end

-- flat: the nine points are the menu itself (the panel's buttons), not a submenu
local function PointMenu(root, title, current, onPick, flat)
    local sub = flat and root or root:CreateButton(title)
    if flat then root:CreateTitle(title) end
    for _, p in ipairs(POINTS) do
        sub:CreateRadio(POINT_NAMES[p], function() return current() == p end, function() onPick(p) end, p)
    end
end

-- ask for a frame's name; a missing or unknown name keeps the dialog open
local function AskFrameName(gid)
    UI.Dialog({
        owner = overlay and overlay.top,
        title = "Anchor to a frame",
        text = "Anchor the group to the frame named:\n(/fstack shows frame names)",
        edit = "",
        onAccept = function(name)
            name = (name or ""):match("^%s*(.-)%s*$")
            if name == "" then return false, "Type a frame name." end
            if not _G[name] then return false, "No frame has that name." end
            U.Reanchor(gid, name)
        end,
    })
end

----------------------------------------------------------------------------
-- Picking a frame on screen: the frame under the cursor is outlined and
-- named; the wheel walks between the frames stacked there (smallest first),
-- left-click attaches, right-click or Escape cancels. Only named frames can
-- be kept (a position is saved by the frame's name), so an unnamed one
-- stands for its nearest named parent.
----------------------------------------------------------------------------

local picker

local function IsOurs(f)
    local p = f
    while p do
        if p == overlay or p == overlay.top or p == picker or p == UI.menuFrame then return true end
        p = p:GetParent()
    end
    return false
end

-- { key, label, rect } for the frame f, or nil
local function Candidate(f, gid, maxArea)
    if f:IsForbidden() or not f:IsVisible() or not f:IsMouseOver() or IsOurs(f) then return nil end
    local name = f:GetName()
    while not (name and _G[name] == f) do
        f = f:GetParent()
        if not f or f:IsForbidden() then return nil end
        name = f:GetName()
    end
    if f == UIParent or f == WorldFrame or name:find("^MyAuraBars") then return nil end
    -- nothing to see there: faded out, or an empty holder (widget containers
    -- sit invisible in the middle of the screen)
    if (f.GetEffectiveAlpha and f:GetEffectiveAlpha() or 1) < 0.05 then return nil end
    if f.GetNumRegions and f.GetNumChildren and f:GetNumRegions() == 0 and f:GetNumChildren() == 0 then return nil end
    local r = RectUI(f)
    if not r or r.w < 12 or r.h < 8 or r.w * r.h > maxArea then return nil end
    return { key = name, label = U.RelName(name), rect = r }
end

local function Candidates(gid)
    local out, seen = {}, {}
    local maxArea = UIParent:GetWidth() * UIParent:GetHeight() * 0.6
    -- other groups, by their movers
    for other, m in pairs(U.movers) do
        if other ~= gid and m:IsShown() and m:IsMouseOver() then
            local r = RectUI(m)
            if r then
                local key = "group:" .. other
                seen[key] = true
                out[#out + 1] = { key = key, label = U.RelName(key), rect = r, ours = true }
            end
        end
    end
    local f = EnumerateFrames()
    while f do
        local ok, c = pcall(Candidate, f, gid, maxArea)
        if ok and c and not seen[c.key] then
            seen[c.key] = true
            out[#out + 1] = c
        end
        local okNext, nextF = pcall(EnumerateFrames, f)
        if not okNext then break end
        f = nextF
    end
    -- our own groups and resource bars first (what you most often attach to),
    -- then other frames; the smaller (more precise) first within each
    table.sort(out, function(a, b)
        if (a.ours == true) ~= (b.ours == true) then return a.ours == true end
        return a.rect.w * a.rect.h < b.rect.w * b.rect.h
    end)
    return out
end

local AttachMenu

local function BuildPicker()
    picker = CreateFrame("Frame", nil, UIParent)
    picker:SetAllPoints(UIParent)
    picker:SetFrameStrata("TOOLTIP")
    picker:EnableMouse(true)
    picker:EnableMouseWheel(true)
    picker:Hide()
    picker.box = CreateFrame("Frame", nil, picker)
    picker.box:SetFrameLevel(picker:GetFrameLevel() + 5)
    picker.box.fill = UI.Tex(picker.box, "BACKGROUND", C.accentSoft)
    picker.box.fill:SetAllPoints()
    UI.Outline(picker.box, C.accent)
    picker.tip = CreateFrame("Frame", nil, picker)
    picker.tip:SetFrameLevel(picker:GetFrameLevel() + 6)
    picker.tip:SetSize(10, 36)
    UI.Tex(picker.tip, "BACKGROUND", { 0.05, 0.06, 0.07, 0.95 }):SetAllPoints()
    UI.Outline(picker.tip, C.accent)
    picker.tip.name = UI.Text(picker.tip, "", 12, C.text)
    picker.tip.name:SetPoint("TOPLEFT", 8, -5)
    picker.tip.hint = UI.Text(picker.tip, "", 10, C.dim)
    picker.tip.hint:SetPoint("TOPLEFT", picker.tip.name, "BOTTOMLEFT", 0, -3)
    picker.banner = UI.Text(picker, "Click the frame to anchor to.   Wheel: frames under the cursor.   Right-click / Escape: cancel.", 14, C.accent, "CENTER")
    picker.banner:SetPoint("TOP", 0, -56)

    local function Draw()
        local c = picker.list[picker.index]
        picker.box:SetShown(c ~= nil)
        picker.tip:SetShown(true)
        if c then
            local r = c.rect
            picker.box:ClearAllPoints()
            picker.box:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", r.l, r.b)
            picker.box:SetSize(r.w, r.h)
            picker.tip.name:SetText(c.label .. ((c.label ~= c.key and not c.key:find("^group:")) and ("  |cff6f7380" .. c.key .. "|r") or ""))
            local more = #picker.list > 1 and "   ·   wheel for the others" or ""
            picker.tip.hint:SetText(("%d x %d   ·   %d of %d%s"):format(r.w, r.h, picker.index, #picker.list, more))
        else
            picker.tip.name:SetText("Nothing to anchor to here")
            picker.tip.hint:SetText("only frames with a name can be kept")
        end
        picker.tip:SetWidth(math.max(picker.tip.name:GetStringWidth(), picker.tip.hint:GetStringWidth()) + 16)
        local x, y = GetCursorPosition()
        local k = UIParent:GetEffectiveScale()
        picker.tip:ClearAllPoints()
        picker.tip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / k + 18, y / k + 12)
    end

    -- look again when the cursor moved, at most ten times a second
    local since = 1
    picker:SetScript("OnUpdate", function(_, dt)
        since = since + dt
        local x, y = GetCursorPosition()
        local spot = math.floor(x) .. ":" .. math.floor(y)
        if spot ~= picker.last and since >= 0.1 then
            picker.last, since = spot, 0
            picker.list = Candidates(picker.gid)
            picker.index = 1
        end
        Draw()
    end)
    picker:SetScript("OnMouseWheel", function(_, delta)
        local n = #picker.list
        if n == 0 then return end
        picker.index = (picker.index - 1 - delta) % n + 1
        Draw()
    end)
    picker:SetScript("OnMouseUp", function(_, button)
        local c = picker.list[picker.index]
        local gid = picker.gid
        U.StopPick()
        if button ~= "LeftButton" or not c then return end
        U.Reanchor(gid, c.key)
        U.Select(gid)
        local m = U.movers[gid]
        if m then AttachMenu(m, gid) end
    end)
    picker.list, picker.index = {}, 1
end

function U.Pick(gid)
    if not U.active then return end
    if not picker then BuildPicker() end
    picker.gid = gid
    picker.list, picker.index, picker.last = {}, 1, nil
    picker:Show()
end

function U.StopPick()
    if picker then picker:Hide() end
end

function U.Picking()
    return picker ~= nil and picker:IsShown()
end

-- Place / width options for an anchored group
local function AttachOptions(root, gid)
    local g = Grp(gid)
    if (g.pos.relTo or "UIParent") == "UIParent" then return end
    local place = root:CreateButton("Place it")
    for _, e in ipairs({ { "Below", "below" }, { "Above", "above" }, { "Left of it", "left" }, { "Right of it", "right" } }) do
        place:CreateButton(e[1], function() U.Place(gid, e[2]) end)
    end
    if U.extra[gid] and not U.extra[gid].setWidth then return end
    root:CreateCheckbox("Match its width", function() return U.Matching(gid) end,
        function() U.SetMatch(gid, not U.Matching(gid)) end)
    local adj = (g.match and g.match.adjust) or 0
    local sub = root:CreateButton(("Width offset: %+d px"):format(adj))
    for _, v in ipairs({ -20, -10, -6, -4, -2, 0, 2, 4, 6, 10, 20 }) do
        sub:CreateRadio(("%+d px"):format(v), function() return ((g.match and g.match.adjust) or 0) == v end,
            function() U.SetMatch(gid, nil, v) end)
    end
end

AttachMenu = function(owner, gid)
    UI.Menu(owner, function(root)
        root:CreateTitle("Anchored to " .. U.RelName(Grp(gid).pos.relTo))
        AttachOptions(root, gid)
    end, { cursor = true })
end

local function AnchorMenu(root, gid)
    local g = Grp(gid)
    local cur = function() return g.pos.relTo or "UIParent" end
    root:CreateButton("|cff4fc2f7Pick a frame on screen...|r", function() U.Pick(gid) end)
    local to = root:CreateButton("Anchor to: |cff4fc2f7" .. U.RelName(g.pos.relTo) .. "|r")
    to:CreateRadio("Screen", function() return cur() == "UIParent" end, function() U.Reanchor(gid, "UIParent") end)
    to:CreateTitle("Groups")
    for _, other in ipairs(NS.GroupIDs()) do
        if other ~= gid and NS.IsLiveGroup(other) then
            local key = "group:" .. other
            to:CreateRadio(Grp(other).name, function() return cur() == key end, function() U.Reanchor(gid, key) end)
        end
    end
    for id, rec in pairs(U.extra) do
        if id ~= gid and rec.shown() then
            local key = "group:" .. id
            to:CreateRadio(rec.name, function() return cur() == key end, function() U.Reanchor(gid, key) end)
        end
    end
    to:CreateTitle("Frames")
    local listed = {}
    for _, k in ipairs(U.KNOWN_FRAMES) do
        if _G[k[1]] and not listed[k[2]] then
            listed[k[2]] = true
            to:CreateRadio(k[2], function() return cur() == k[1] end, function() U.Reanchor(gid, k[1]) end)
        end
    end
    to:CreateButton("Type a frame name...", function() AskFrameName(gid) end)
    PointMenu(root, "My point: " .. POINT_NAMES[g.pos.point or "CENTER"], function() return g.pos.point or "CENTER" end,
        function(p) U.Reanchor(gid, nil, p, nil) end)
    PointMenu(root, "Their point: " .. POINT_NAMES[g.pos.relPoint or g.pos.point or "CENTER"],
        function() return g.pos.relPoint or g.pos.point or "CENTER" end, function(p) U.Reanchor(gid, nil, nil, p) end)
    AttachOptions(root, gid)
end

local function GrowMenu(root, gid)
    if U.extra[gid] then return end
    local s = NS.StyleOf(gid)
    local function Set(k, v)
        NS.Set(s, k, v, "style")
        NS.FlushSettings()      -- U.Refresh reads the frames: the redraw runs first (as the old StyleAll)
        U.Refresh()
    end
    local sub = root:CreateButton("Grow")
    if s.display == "icons" then
        sub:CreateRadio("Rows (horizontal)", function() return not NS.IconColumns(s) end, function() Set("iconFlow", nil) end)
        sub:CreateRadio("Columns (vertical)", function() return NS.IconColumns(s) end, function() Set("iconFlow", "COLUMN") end)
        sub:CreateDivider()
        if NS.IconColumns(s) then
            for _, e in ipairs({ { "Down", "DOWN" }, { "Up", "UP" }, { "From the center", "CENTER" } }) do
                sub:CreateRadio("Icons: " .. e[1], function() return s.growV == e[2] end, function() Set("growV", e[2]) end)
            end
            for _, e in ipairs({ { "Right", "RIGHT" }, { "Left", "LEFT" } }) do
                sub:CreateRadio("New columns: " .. e[1], function() return (s.growH == "LEFT" and "LEFT" or "RIGHT") == e[2] end, function() Set("growH", e[2]) end)
            end
        else
            for _, e in ipairs({ { "Right", "RIGHT" }, { "Left", "LEFT" }, { "From the center", "CENTER" } }) do
                sub:CreateRadio("Icons: " .. e[1], function() return s.growH == e[2] end, function() Set("growH", e[2]) end)
            end
            for _, e in ipairs({ { "Down", "DOWN" }, { "Up", "UP" } }) do
                sub:CreateRadio("New rows: " .. e[1], function() return (s.growV == "UP" and "UP" or "DOWN") == e[2] end, function() Set("growV", e[2]) end)
            end
        end
    else
        for _, e in ipairs({ { "Down", "DOWN" }, { "Up", "UP" } }) do
            sub:CreateRadio(e[1], function() return s.grow == e[2] end, function() Set("grow", e[2]) end)
        end
    end
end

local function CogMenu(owner, gid)
    UI.Menu(owner, function(root)
        root:CreateTitle(Grp(gid).name)
        root:CreateTitle("|cff9a9ea8Arrow keys: 1 px (Shift: 10 px). Escape: leave.|r")
        root:CreateButton(U.extra[gid] and "Options" or "Group options", function()
            U.Exit()
            if U.extra[gid] then U.extra[gid].options() else NS.Options.EditGroup(gid) end
        end)
        root:CreateDivider()
        AnchorMenu(root, gid)
        GrowMenu(root, gid)
        root:CreateDivider()
        root:CreateButton("Center on screen", function() U.Center(gid) end)
        root:CreateButton("Reset position", function() U.ResetPosition(gid) end)
    end, { cursor = true })
end

local function MakeMover(gid)
    local m = CreateFrame("Button", nil, overlay.top)
    m.gid = gid
    m:SetFrameStrata("FULLSCREEN")
    m.bg = UI.Tex(m, "BACKGROUND", { 0.07, 0.10, 0.13, 0.78 })
    m.bg:SetAllPoints()
    m.outline = UI.Outline(m, { C.accent[1], C.accent[2], C.accent[3], 0.6 })
    m.label = UI.Text(m, "", 12, C.text, "CENTER")
    m.label:SetPoint("CENTER", 0, 4)
    m.links = CreateFrame("Frame", nil, m)
    m.links:SetSize(110, 14)
    m.links:SetPoint("TOP", m.label, "BOTTOM", 0, -2)
    local anchorLink = CreateFrame("Button", nil, m.links)
    anchorLink:SetSize(50, 14)
    anchorLink:SetPoint("RIGHT", m.links, "CENTER", -4, 0)
    anchorLink.t = UI.Text(anchorLink, "Anchor", 10, C.accent, "RIGHT")
    anchorLink.t:SetAllPoints()
    anchorLink:SetScript("OnClick", function(self)
        UI.Menu(self, function(root) AnchorMenu(root, gid) end, { cursor = true })
    end)
    local bar = UI.Text(m.links, "|", 10, C.dim, "CENTER")
    bar:SetPoint("CENTER")
    local growLink = CreateFrame("Button", nil, m.links)
    growLink:SetSize(50, 14)
    growLink:SetPoint("LEFT", m.links, "CENTER", 4, 0)
    growLink.t = UI.Text(growLink, "Grow", 10, { 0.97, 0.75, 0.31, 1 }, "LEFT")
    growLink.t:SetAllPoints()
    growLink:SetScript("OnClick", function(self)
        UI.Menu(self, function(root) GrowMenu(root, gid) end, { cursor = true })
    end)
    m.coords = UI.Text(m, "", 10, C.text)
    m.coords:SetPoint("TOPLEFT", 4, -3)
    -- the frame's name, for /fstack and other addons' anchors
    m.fname = UI.Text(m, "", 10, C.dim)
    m.fname:SetPoint("TOPLEFT", m, "BOTTOMLEFT", 0, -3)
    m.cog = CreateFrame("Button", nil, m)
    m.cog:SetSize(18, 18)
    m.cog:SetPoint("TOPRIGHT", -3, -3)
    m.cog.t = UI.Text(m.cog, "*", 16, C.accent, "CENTER")
    m.cog.t:SetPoint("CENTER", 0, -2)
    m.cog:SetScript("OnClick", function(self) CogMenu(self, gid) end)
    m:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    m:RegisterForDrag("LeftButton")
    m:SetScript("OnDragStart", StartDrag)
    m:SetScript("OnDragStop", StopDrag)
    m:SetScript("OnClick", function(self, button)
        U.Select(gid)
        if button == "RightButton" then CogMenu(self, gid) end
    end)
    m:SetScript("OnEnter", function() if U.selected ~= gid then m.outline({ C.accent[1], C.accent[2], C.accent[3], 1 }) end end)
    m:SetScript("OnLeave", function() U.RefreshMover(gid) end)
    return m
end

function U.RefreshMover(gid)
    local m = U.movers[gid]
    local G = Frames(gid)
    local g = Grp(gid)
    if not (m and G and g) then return end
    local w, h, corner = U.Extent(gid)
    m:ClearAllPoints()
    if G.box then
        m:SetAllPoints(G.box)
    else
        m:SetPoint(corner ~= "" and corner or "TOP", G.anchor, corner ~= "" and corner or "TOP", 0, 0)
        m:SetSize(math.max(40, w), math.max(18, h))
    end
    m.label:SetText(g.name)
    local sel = U.selected == gid
    m.outline(sel and C.accent or { C.accent[1], C.accent[2], C.accent[3], 0.5 })
    m.bg:SetVertexColor(0.07, 0.10, 0.13, sel and 0.88 or 0.72)
    m.links:SetShown(sel)
    m.cog:SetShown(sel)
    local p = g.pos or {}
    m.coords:SetShown(sel and Settings().coords)
    local fr = Placed(gid)
    m.fname:SetText(fr and fr:GetName() or "")
    m.fname:SetShown(sel)
    m.coords:SetText(("%d, %d"):format(p.x or 0, p.y or 0))
    if sel and PanelRefresh then PanelRefresh() end
    if sel and UpdateLinks then UpdateLinks() end
end

function U.Select(gid)
    if U.selected ~= gid and panel then
        -- keys go to the movers again: a box left with the focus would keep the arrows
        panel.x.eb:ClearFocus()
        panel.y.eb:ClearFocus()
        panel.w.eb:ClearFocus()
        panel.h.eb:ClearFocus()
    end
    U.selected = gid
    for id in pairs(U.movers) do U.RefreshMover(id) end
    if PanelRefresh then PanelRefresh() end
    if UpdateLinks then UpdateLinks() end
end

-- movers for the groups of the spec being played (U.Refresh, in Core/Position.lua, comes here)
function U.MoverRefresh()
    if not U.active or U.paused then return end
    local live = {}
    for _, gid in ipairs(NS.GroupIDs()) do
        if NS.IsLiveGroup(gid) then
            live[gid] = true
            U.movers[gid] = U.movers[gid] or MakeMover(gid)
            U.movers[gid]:Show()
            U.RefreshMover(gid)
        end
    end
    for id, rec in pairs(U.extra) do
        if rec.shown() then
            live[id] = true
            U.movers[id] = U.movers[id] or MakeMover(id)
            U.movers[id]:Show()
            U.RefreshMover(id)
        end
    end
    for gid, m in pairs(U.movers) do
        if not live[gid] then m:Hide() end
    end
    if U.selected and not live[U.selected] then U.selected = nil end
    if toolbar then toolbar.Refresh() end
    if UpdateLinks then UpdateLinks() end
end

----------------------------------------------------------------------------
-- (T-170, T-171) Anchor lines: for the selected mover (which a drag or a nudge
-- selects first), a link from its anchor point to the point of what it hangs from,
-- and fainter ones from the movers that hang from it (one level of followers).
-- Decision: no link to the screen (a group anchored to the screen has none: the
-- panel says "Anchored to: Screen"); a long line across the screen to its centre
-- would hide more than it shows.
--
-- A link is drawn as thin right-angle segments (plain textures, 1 physical pixel
-- thick, on whole pixels, so they are crisp; a diagonal is aliased in WoW). The
-- route, from the start point S (the mover's own) to the end point E:
--   * S and E within 1 px of each other across: one straight segment (vertical when
--     their x agree, else horizontal when their y agree);
--   * TOP / BOTTOM points leave and enter vertically, LEFT / RIGHT points
--     horizontally; CENTER and the corner points count as vertical (V) with no
--     preferred side;
--   * V to V: vertical, across at the middle height, vertical (3 segments);
--     H to H: the same turned over; V to H: down / up first, then across (2
--     segments); H to V: across first, then up / down (2 segments);
--   * a point with a side (TOP leaves upward ...) that the middle would put on the
--     wrong side of it gets a 4 px stub that way first, so the link never runs
--     back through its own bar.
-- Corners sit on whole pixels and no pixel is drawn twice (alpha would add up).
-- The ends get a small square (3 px, 2 px for the fainter links), centred on the
-- anchor point. The corners need coordinates, so a link is worked out again from
-- the mover frames at every refresh (a drag refreshes every frame it moves; a
-- nudge, a typed number, Undo, Reset and Center call U.Refresh); nothing runs
-- while nothing moves, and nothing at all while paused.
----------------------------------------------------------------------------

local lineHolder, linePool = nil, {}
local OPPOSITE = { TOP = "BOTTOM", BOTTOM = "TOP", LEFT = "RIGHT", RIGHT = "LEFT" }

local function Holder()
    if not lineHolder then
        lineHolder = CreateFrame("Frame", nil, overlay.top)
        lineHolder:SetAllPoints(UIParent)
        lineHolder:SetFrameLevel(overlay.top:GetFrameLevel() + 40)
    end
    return lineHolder
end

-- one pooled link: up to 3 segments and the two end squares (all plain textures)
local function LineAt(i)
    local e = linePool[i]
    if e then return e end
    local h = Holder()
    e = { segs = { h:CreateTexture(nil, "OVERLAY"), h:CreateTexture(nil, "OVERLAY"), h:CreateTexture(nil, "OVERLAY") },
        a = h:CreateTexture(nil, "OVERLAY", nil, 2), b = h:CreateTexture(nil, "OVERLAY", nil, 2) }
    linePool[i] = e
    return e
end

local function HideLink(e)
    for _, t in ipairs(e.segs) do t:Hide() end
    e.a:Hide(); e.b:Hide()
end

HideLinks = function()
    for _, e in ipairs(linePool) do HideLink(e) end
end

-- ROUTE-BEGIN (pure: whole pixels in, corner points out)
local STUB = 4
local function Leave(point)
    if point == "TOP" then return "V", 1 end
    if point == "BOTTOM" then return "V", -1 end
    if point == "LEFT" then return "H", -1 end
    if point == "RIGHT" then return "H", 1 end
    return "V", 0
end
local function Sign(v) return v > 0 and 1 or (v < 0 and -1 or 0) end
local function Route(x1, y1, p1, x2, y2, p2)
    if math.abs(x2 - x1) <= 1 then return { { x1, y1 }, { x1, y2 } } end
    if math.abs(y2 - y1) <= 1 then return { { x1, y1 }, { x2, y1 } } end
    local k1, d1 = Leave(p1)
    local k2, d2 = Leave(p2)
    if k1 == "V" and k2 == "V" then
        local mid = math.floor((y1 + y2) / 2 + 0.5)
        if d1 ~= 0 and Sign(mid - y1) == -d1 then mid = y1 + d1 * STUB end
        if d2 ~= 0 and Sign(mid - y2) == -d2 then mid = y2 + d2 * STUB end
        return { { x1, y1 }, { x1, mid }, { x2, mid }, { x2, y2 } }
    elseif k1 == "H" and k2 == "H" then
        local mid = math.floor((x1 + x2) / 2 + 0.5)
        if d1 ~= 0 and Sign(mid - x1) == -d1 then mid = x1 + d1 * STUB end
        if d2 ~= 0 and Sign(mid - x2) == -d2 then mid = x2 + d2 * STUB end
        return { { x1, y1 }, { mid, y1 }, { mid, y2 }, { x2, y2 } }
    elseif k1 == "V" then
        return { { x1, y1 }, { x1, y2 }, { x2, y2 } }
    end
    return { { x1, y1 }, { x2, y1 }, { x2, y2 } }
end
U.LinkRoute = Route
-- ROUTE-END

-- a block of whole pixels: left / bottom / width / height in pixels, px = UI units per pixel
local function PlaceBlock(t, px, left, bottom, w, h, c, a)
    t:ClearAllPoints()
    t:SetPoint("BOTTOMLEFT", lineHolder, "BOTTOMLEFT", left * px, bottom * px)
    t:SetSize(w * px, h * px)
    t:SetColorTexture(c[1], c[2], c[3], a)
    t:Show()
end

-- what the selected mover is joined to: { from, fp, to, tp, dim } (frames, points)
local function LinkList(gid)
    local out = {}
    local g, m = Grp(gid), U.movers[gid]
    if not (g and m and m:IsShown()) then return out end
    local p = g.pos or {}
    local rel = p.relTo
    if rel and rel ~= "UIParent" then
        local target
        local other = type(rel) == "string" and rel:match("^group:(.+)$")
        if other then
            local om = U.movers[EffectiveGroup(other)]
            target = om and om:IsShown() and om or nil
        else
            local f = U.Resolve(rel, p, Placed(gid))
            target = f ~= UIParent and f or nil
        end
        if target and target ~= m then
            out[#out + 1] = { from = m, fp = p.point or "CENTER", to = target, tp = p.relPoint or p.point or "CENTER" }
        end
    end
    -- the ones that follow it: hung from it, or laid under it by the stack (their
    -- place is still the laid one; Layouts.lua g.laid.ref names what they hung from)
    local key = "group:" .. gid
    for id, om in pairs(U.movers) do
        if id ~= gid and om:IsShown() then
            local o = Grp(id)
            local op = o and o.pos
            if type(op) == "table" then
                local l = o.laid
                if op.relTo == key then
                    out[#out + 1] = { from = om, fp = op.point or "CENTER", to = m, tp = op.relPoint or op.point or "CENTER", dim = true }
                elseif not U.extra[id] and type(l) == "table" and l.ref == key and op.relTo == "UIParent"
                    and op.x == l.x and op.y == l.y then
                    local fp = l.point or "TOP"
                    out[#out + 1] = { from = om, fp = fp, to = m, tp = OPPOSITE[fp] or fp, dim = true }
                end
            end
        end
    end
    return out
end

UpdateLinks = function()
    if not (U.active and not U.paused and overlay and U.selected) then
        if #linePool > 0 then HideLinks() end
        return
    end
    local list = LinkList(U.selected)
    local c = C.accent
    local px = NS.PixelSize(Holder())
    if not px or px <= 0 then px = 1 end
    local n = 0
    for _, l in ipairs(list) do
        local fx, fy = PointXY(l.from, l.fp)
        local tx, ty = PointXY(l.to, l.tp)
        if fx and tx then
            -- whole pixels; the screen's bottom-left is pixel 0, 0
            local x1, y1 = math.floor(fx / px + 0.5), math.floor(fy / px + 0.5)
            local x2, y2 = math.floor(tx / px + 0.5), math.floor(ty / px + 0.5)
            local poly = Route(x1, y1, l.fp, x2, y2, l.tp)
            n = n + 1
            local e = LineAt(n)
            local a = l.dim and 0.4 or 0.9
            for k = 1, 3 do
                local t = e.segs[k]
                local p, q = poly[k], poly[k + 1]
                if p and q then
                    local ax, ay = p[1], p[2]
                    if k > 1 then                 -- its first pixel is the last one of the segment before
                        ax, ay = ax + Sign(q[1] - ax), ay + Sign(q[2] - ay)
                    end
                    if k > 1 and ax == q[1] and ay == q[2] and p[1] == q[1] and p[2] == q[2] then
                        t:Hide()                  -- no length at all
                    else
                        PlaceBlock(t, px, math.min(ax, q[1]), math.min(ay, q[2]),
                            math.abs(q[1] - ax) + 1, math.abs(q[2] - ay) + 1, c, a)
                    end
                else
                    t:Hide()
                end
            end
            -- the end squares, centred on the anchor points (3 px; 2 px for the fainter links)
            local size = l.dim and 2 or 3
            PlaceBlock(e.a, px, x1 - 1, y1 - 1, size, size, c, math.min(1, a + 0.1))
            PlaceBlock(e.b, px, x2 - 1, y2 - 1, size, size, c, math.min(1, a + 0.1))
        end
    end
    for i = n + 1, #linePool do HideLink(linePool[i]) end
end

----------------------------------------------------------------------------
-- Toolbar
----------------------------------------------------------------------------

local function BuildToolbar()
    toolbar = CreateFrame("Frame", nil, overlay.top)
    toolbar:SetFrameStrata("FULLSCREEN_DIALOG")
    toolbar:SetSize(860, 40)
    toolbar:SetPoint("TOP", UIParent, "TOP", 0, -6)
    UI.Tex(toolbar, "BACKGROUND", { 0.05, 0.06, 0.07, 0.95 }):SetAllPoints()
    UI.Outline(toolbar, { C.accent[1], C.accent[2], C.accent[3], 0.5 })
    local title = UI.Text(toolbar, "NairodCDM  ·  Unlock", 13, C.accent)
    title:SetPoint("LEFT", 14, 0)

    local x = 190
    local buttons = {}
    local function Add(w, label, onClick, style)
        local b = UI.Button(toolbar, "", w, 26, function() onClick(); toolbar.Refresh() end, style)
        b:SetPoint("LEFT", x, 0)
        x = x + w + 6
        buttons[#buttons + 1] = { b = b, label = label }
        return b
    end
    local s = Settings()
    -- Undo steps back one change; Cancel (the old "Exit") puts everything back
    -- to how it was when unlock mode opened and leaves; Lock & save keeps it
    local undoBtn = Add(64, function()
        return U.CanUndo() and ("Undo (" .. U.UndoCount() .. ")") or "Undo"
    end, function() U.Undo() end)
    Add(70, function() return "Cancel" end, function() U.Cancel() end, "danger")
    Add(100, function() return "Grid: " .. s.grid end, function()
        U.SetSetting("grid", ({ on = "dim", dim = "off", off = "on" })[s.grid] or "on")
        DrawGrid()
    end)
    Add(72, function() return "Size " .. s.gridSize end, function()
        U.SetSetting("gridSize", ({ [16] = 32, [32] = 64, [64] = 16 })[s.gridSize] or 32)
        DrawGrid()
    end)
    Add(82, function() return "Snap: " .. (s.snap and "on" or "off") end, function() U.SetSetting("snap", not s.snap) end)
    Add(106, function() return "Backdrop: " .. (s.dark and "on" or "off") end, function()
        U.SetSetting("dark", not s.dark)
        DrawGrid()
    end)
    Add(100, function() return "Coords: " .. (s.coords and "on" or "off") end, function()
        U.SetSetting("coords", not s.coords)
        U.Refresh()
    end)
    local save = UI.Button(toolbar, "Lock & save", 110, 26, function() U.Exit() end, "accent")
    save:SetPoint("LEFT", x + 18, 0)
    toolbar:SetWidth(x + 18 + 110 + 12)
    -- one short line under the toolbar while someone asks for it (U.SetHint)
    local hintBox = CreateFrame("Frame", nil, toolbar)
    hintBox:SetPoint("TOP", toolbar, "BOTTOM", 0, -6)
    UI.Tex(hintBox, "BACKGROUND", { 0.05, 0.06, 0.07, 0.95 }):SetAllPoints()
    UI.Outline(hintBox, { C.accent[1], C.accent[2], C.accent[3], 0.5 })
    local hintText = UI.Text(hintBox, "", 13, C.text, "CENTER")
    hintText:SetPoint("CENTER")
    hintBox:Hide()

    -- The selected mover's panel, under the toolbar: its name, X and Y (whole
    -- pixels, Enter applies), my point, their point and what it is anchored to.
    -- The two point buttons and the anchor button open the cog's own menus.
    panel = CreateFrame("Frame", nil, toolbar)
    -- (T-170) A second row: the group's width and height ("W" / "H"), whole numbers
    -- clamped to the options sliders' ranges.
    panel:SetSize(700, 92)
    panel:SetPoint("TOP", toolbar, "BOTTOM", 0, -6)
    UI.Tex(panel, "BACKGROUND", { 0.05, 0.06, 0.07, 0.95 }):SetAllPoints()
    UI.Outline(panel, { C.accent[1], C.accent[2], C.accent[3], 0.5 })
    panel.name = UI.Text(panel, "", 13, C.accent)
    panel.name:SetPoint("TOPLEFT", 12, -8)
    panel.tip = UI.Text(panel, "Enter applies a typed number  ·  arrows nudge  ·  Ctrl+Z undoes", 10, C.dim, "RIGHT")
    panel.tip:SetPoint("TOPRIGHT", -12, -10)
    -- key: "x" / "y" (place) or "w" / "h" (size); row: 0 = the place row, 1 = the size row
    local function Axis(label, at, key, row)
        local t = UI.Text(panel, label, 12, C.dim)
        t:SetPoint("BOTTOMLEFT", at, 11 + row * 32)
        local f = UI.Field(panel, 56, 24)
        f:SetPoint("BOTTOMLEFT", at + 14, 8 + row * 32)
        f.eb:SetScript("OnEnterPressed", function(e)
            local n = tonumber(e:GetText())
            local gid = U.selected
            local g = gid and Grp(gid)
            e:ClearFocus()
            if n and g and n == n and math.abs(n) < 20000 then
                if key == "x" or key == "y" then
                    local cur = g.pos and g.pos[key]
                    if n ~= math.floor((cur or 0) + 0.5) then
                        if key == "x" then U.SetXY(gid, n, nil) else U.SetXY(gid, nil, n) end
                    end
                else
                    local info = U.SizeInfo(gid)
                    if info and n ~= math.floor((info[key] or 0) + 0.5) then U.SetSize(gid, key, n) end
                end
            end
            PanelRefresh()
        end)
        f.eb:SetScript("OnEscapePressed", function(e) e:ClearFocus(); PanelRefresh() end)
        f.eb:HookScript("OnEditFocusLost", function() PanelRefresh() end)
        return f
    end
    panel.x = Axis("X", 12, "x", 0)
    panel.y = Axis("Y", 96, "y", 0)
    panel.w = Axis("W", 12, "w", 1)
    panel.h = Axis("H", 96, "h", 1)
    panel.sizeNote = UI.Text(panel, "", 10, C.dim)
    panel.sizeNote:SetPoint("BOTTOMLEFT", 186, 46)
    local function PanelButton(w, at, onClick)
        local b = UI.Button(panel, "", w, 24, onClick)
        b:SetPoint("BOTTOMLEFT", at, 8)
        return b
    end
    panel.mine = PanelButton(138, 186, function(b)
        local gid = U.selected
        if not gid then return end
        local g = Grp(gid)
        UI.Menu(b, function(root)
            PointMenu(root, "My point", function() return g.pos.point or "CENTER" end,
                function(p) U.Reanchor(gid, nil, p, nil) end, true)
        end)
    end)
    panel.theirs = PanelButton(152, 330, function(b)
        local gid = U.selected
        if not gid then return end
        local g = Grp(gid)
        UI.Menu(b, function(root)
            PointMenu(root, "Their point", function() return g.pos.relPoint or g.pos.point or "CENTER" end,
                function(p) U.Reanchor(gid, nil, nil, p) end, true)
        end)
    end)
    panel.anchor = PanelButton(204, 488, function(b)
        local gid = U.selected
        if not gid then return end
        UI.Menu(b, function(root) AnchorMenu(root, gid) end)
    end)
    panel:Hide()

    function U.Typing()
        return panel ~= nil and (panel.x.eb:HasFocus() or panel.y.eb:HasFocus()
            or panel.w.eb:HasFocus() or panel.h.eb:HasFocus())
    end

    PanelRefresh = function()
        local gid = U.selected
        local g = gid and Grp(gid)
        local show = g ~= nil and U.active == true
        panel:SetShown(show)
        hintBox:ClearAllPoints()
        hintBox:SetPoint("TOP", show and panel or toolbar, "BOTTOM", 0, -6)
        if not show then return end
        local p = g.pos or {}
        panel.name:SetText(g.name or "")
        if not panel.x.eb:HasFocus() then panel.x.eb:SetText(("%d"):format(math.floor((p.x or 0) + 0.5))) end
        if not panel.y.eb:HasFocus() then panel.y.eb:SetText(("%d"):format(math.floor((p.y or 0) + 0.5))) end
        -- (T-170) the size boxes: nothing to type for a mover without a size; the width
        -- is locked while it follows its anchor's width
        local info = U.SizeInfo(gid)
        for _, e in ipairs({ { panel.w, "w" }, { panel.h, "h" } }) do
            local box, k = e[1], e[2]
            local usable = info ~= nil and not (k == "w" and info.wLocked)
            box:SetAlpha(usable and 1 or 0.4)
            box.eb:EnableMouse(usable)
            if not box.eb:HasFocus() then
                box.eb:SetText(info and ("%d"):format(math.floor(info[k] + 0.5)) or "-")
            end
        end
        local note = ""
        if info then
            if info.wLocked then note = "width follows its anchor (Match its width)"
            elseif info.kind == "icons" then note = info.square and "icon size, width = height" or "icon width x height"
            elseif info.kind == "extra" then note = "bar width x height"
            else note = "bar width x height" end
        end
        panel.sizeNote:SetText(note)
        panel.mine:SetLabel("My point: " .. POINT_NAMES[p.point or "CENTER"])
        panel.theirs:SetLabel("Their point: " .. POINT_NAMES[p.relPoint or p.point or "CENTER"])
        panel.anchor:SetLabel("Anchored to: " .. U.RelName(p.relTo))
    end

    function toolbar.Refresh()
        for _, e in ipairs(buttons) do e.b:SetLabel(e.label()) end
        undoBtn:Enable(U.CanUndo())
        if U.hint then
            hintText:SetText(U.hint)
            hintBox:SetSize(math.ceil(hintText:GetStringWidth()) + 28, 28)
        end
        hintBox:SetShown(U.hint ~= nil)
        PanelRefresh()
    end
end

----------------------------------------------------------------------------
-- Enter / leave
----------------------------------------------------------------------------

-- Opens unlock mode (U.Enter in Core/Position.lua has done the combat and "already open" checks)
function U.MoverEnter()
    if not overlay then
        BuildOverlay()
        BuildToolbar()
    end
    U.active = true
    U.paused = false
    U.SetLocked(false)
    U.MigrateBoxes()
    K.BeginSession()                            -- what Cancel puts back
    overlay:Show()
    overlay.top:Show()
    DrawGrid()
    NS.Display.UpdatePreview()
    U.Refresh()
end

-- A small box shown while combat has paused unlock mode
local pauseBox
local function PauseBox()
    if pauseBox then return pauseBox end
    pauseBox = CreateFrame("Frame", nil, UIParent)
    pauseBox:SetFrameStrata("FULLSCREEN_DIALOG")
    pauseBox:SetSize(250, 28)
    pauseBox:SetPoint("TOP", UIParent, "TOP", 0, -6)
    UI.Tex(pauseBox, "BACKGROUND", { 0.05, 0.06, 0.07, 0.95 }):SetAllPoints()
    UI.Outline(pauseBox, { C.accent[1], C.accent[2], C.accent[3], 0.5 })
    local t = UI.Text(pauseBox, "NairodCDM  ·  Unlock  ·  Paused (combat)", 12, C.accent, "CENTER")
    t:SetPoint("CENTER")
    pauseBox:Hide()
    return pauseBox
end

-- Combat starts: stop what is going on (a drag, a frame pick, a menu), hide the
-- movers, grid and panel, and wait. The session stays as it is: the snapshot,
-- the undo stack, the selection. This is not an exit: the exit hooks (the
-- welcome guide's "Move my bars" step) are not told. No frame is placed here.
function U.Pause()
    if not U.active or U.paused then return end
    U.paused = true
    FlushNudge()
    for _, m in pairs(U.movers) do
        if m.drag then StopDrag(m) end
    end
    U.StopPick()
    if HideLinks then HideLinks() end            -- (T-170) the anchor lines go with the movers
    if panel then
        panel.x.eb:ClearFocus()
        panel.y.eb:ClearFocus()
        panel.w.eb:ClearFocus()
        panel.h.eb:ClearFocus()
    end
    if UI.menuFrame and UI.menuFrame.Close then pcall(UI.menuFrame.Close, UI.menuFrame) end
    if overlay then
        overlay:Hide()
        overlay.top:Hide()
    end
    U.SetLocked(true)                           -- the sample bars go too, as they did when it closed
    NS.Display.UpdatePreview()
    PauseBox():Show()
end

-- The fight is over: the movers are back, with the same session
function U.Resume()
    if not U.active or not U.paused or InCombatLockdown() then return end
    U.paused = false
    U.SetLocked(false)
    if pauseBox then pauseBox:Hide() end
    overlay:Show()
    overlay.top:Show()
    DrawGrid()
    NS.Display.UpdatePreview()
    U.Refresh()
end

-- Closes the mover window (U.Exit, in Core/Position.lua, has cleared the state and the session
-- and calls this before it redraws the sample bars and tells U.OnExit's listeners)
function U.MoverClose()
    U.StopPick()
    if pauseBox then pauseBox:Hide() end
    if HideLinks then HideLinks() end            -- (T-170)
    if panel then
        panel.x.eb:ClearFocus()
        panel.y.eb:ClearFocus()
        panel.w.eb:ClearFocus()
        panel.h.eb:ClearFocus()
        panel:Hide()
    end
    if overlay then
        overlay:Hide()
        overlay.top:Hide()
    end
end

-- Combat pauses it (moving frames mid-fight isn't worth the risk) and the end of
-- the fight brings it back with the same session. (The width sync that waits for the
-- end of a fight and the stale session after a spec change: Core/Position.lua.)
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        if U.active and U.paused then U.Resume() end
    elseif U.active then
        U.Pause()
    end
end)
