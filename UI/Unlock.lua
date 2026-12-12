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
local ADDON, NS = ...

local U = {}
NS.Unlock = U
local UI = NS.UI
local C = UI.C

local POINTS = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }
local POINT_NAMES = { TOPLEFT = "Top left", TOP = "Top", TOPRIGHT = "Top right", LEFT = "Left", CENTER = "Center",
    RIGHT = "Right", BOTTOMLEFT = "Bottom left", BOTTOM = "Bottom", BOTTOMRIGHT = "Bottom right" }
-- frames offered in "Anchor to" (only those that exist are listed)
U.KNOWN_FRAMES = {
    { "EssentialCooldownViewer", "Cooldown Manager: Essential" },
    { "UtilityCooldownViewer", "Cooldown Manager: Utility" },
    { "BuffIconCooldownViewer", "Cooldown Manager: Tracked Buffs" },
    { "BuffBarCooldownViewer", "Cooldown Manager: Tracked Bars" },
    { "PlayerFrame", "Player frame" },
    { "TargetFrame", "Target frame" },
    { "FocusFrame", "Focus frame" },
    { "PlayerCastingBarFrame", "Player cast bar" },
    { "MainActionBar", "Main action bar" },
    { "MainMenuBar", "Main action bar" },
}
local SNAP = 8

U.active = false
U.movers = {}
U.selected = nil

-- Movable things that aren't groups (the resource bars): id -> record
--   { name, anchor(), pos(), setPos(p), defaultPos(), extent() -> w, h, corner,
--     shown(), apply(), options() }
-- Everything below asks Grp / Frames / ApplyAll, so both kinds move alike.
U.extra = {}
local proxies = {}
function U.Register(id, rec)
    U.extra[id] = rec
    proxies[id] = setmetatable({ extra = rec }, {
        __index = function(_, k)
            if k == "pos" then return rec.pos() end
            if k == "name" then return rec.name end
            if k == "match" and rec.match then return rec.match() end
        end,
        __newindex = function(_, k, v)
            if k == "pos" then rec.setPos(v); rec.apply() end
            if k == "match" and rec.setMatch then rec.setMatch(v) end
        end,
    })
end
local function Grp(id) return proxies[id] or NS.Group(id) end
local function Frames(id)
    local rec = U.extra[id]
    if rec then return { anchor = rec.anchor() } end
    return NS.Display.groups[id]
end
-- what is placed when a group moves: its box (resource bars: their anchor)
local function Placed(id)
    local G = Frames(id)
    return G and (G.box or G.anchor)
end
local function Live(id)
    local rec = U.extra[id]
    if rec then return rec.shown() end
    return NS.IsLiveGroup(id)
end
local function ApplyAll()
    NS.Display.ApplyPositions()
    for _, rec in pairs(U.extra) do rec.apply() end
end

local function Settings()
    NS.acct.unlock = NS.acct.unlock or {}
    local s = NS.acct.unlock
    if s.grid == nil then s.grid = "on" end
    if s.gridSize == nil then s.gridSize = 32 end
    if s.snap == nil then s.snap = true end
    if s.dark == nil then s.dark = true end
    if s.coords == nil then s.coords = true end
    return s
end

----------------------------------------------------------------------------
-- Session: the snapshot taken when unlock mode opens, and the undo stack.
-- Session-only (never saved). A state is, for every group and every extra
-- (resource bars, cast bar, GCD bar): its place (pos), the place a setup laid
-- it at (laid) and its width match, plus the width keys a match can change.
-- The pos / laid TABLES are kept as well as copies of their values: a drag
-- changes a pos in place, and other code (Layouts' records) holds the tables,
-- so a restore writes the old values back into the same tables.
----------------------------------------------------------------------------

local snap                                      -- the state when unlock mode opened
local undoStack = {}                            -- states from before each action (newest last)
local UNDO_MAX = 80
local sessionDb, sessionSpec                    -- what the snapshot belongs to
local toolbar                                   -- (built below; the undo stack's changes redraw it)
local WIDTH_KEYS = { "width", "height", "iconWidth", "iconSize", "iconHeight" }

-- (T-170) The size settings of an extra (resource bar, cast bar, GCD bar): its own
-- table in the profile, and the range the options sliders give it
local SIZE_RANGE = {          -- { widthMin, widthMax, heightMin, heightMax }
    bars = { 60, 600, 6, 60 },          -- Bar groups page
    icons = { 12, 128, 12, 128 },       -- Icon groups page (icon width / height)
    resources = { 40, 600, 4, 60 },     -- the groups of extra resources
    power = { 40, 800, 2, 60 },         -- Resources page (power, class and the other bars)
    cast = { 20, 800, 2, 80 },          -- cast bar and GCD bar
}
local function ExtraSizeTable(id)
    local key = type(id) == "string" and id:match("^res:(.+)$")
    if not key or not NS.db then return nil end
    if key == "cast" or key == "gcd" then
        local t = NS.db.castbars and NS.db.castbars[key]
        return type(t) == "table" and t or nil, "cast"
    end
    local t = NS.db.resources and NS.db.resources[key]
    return type(t) == "table" and t or nil, "power"
end
-- lay an extra out again after its size changed (what the options' Re() does)
local function ExtraLayout(id)
    local _, kind = ExtraSizeTable(id)
    if kind == "cast" then
        if NS.Castbars and NS.Castbars.Layout then NS.Castbars.Layout() end
    elseif NS.Resources and NS.Resources.Layout then
        NS.Resources.Layout()
    end
end

local function Copy(t)
    if type(t) == "table" then return NS.CopyTable(t) end
    return t
end

local function Same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not Same(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

local function SessionIDs()
    local ids = {}
    for _, gid in ipairs(NS.GroupIDs()) do
        if NS.Group(gid) then ids[#ids + 1] = gid end
    end
    for id in pairs(U.extra) do ids[#ids + 1] = id end
    return ids
end

local function CaptureOne(id)
    local rec = U.extra[id]
    if rec then
        local st = { extra = true }
        local p = rec.pos()
        -- a place worked out by the bar (a view with a metatable) is "automatic":
        -- that, not its measured numbers, is what goes back
        if p == nil then st.noPos = true
        elseif getmetatable(p) then st.posC = { auto = true }
        else st.posC = Copy(p) end
        local m = rec.match and rec.match()
        st.matchC = Copy(m)
        local t = ExtraSizeTable(id)
        if t then st.size = { w = t.width, h = t.height } end
        return st
    end
    local g = NS.Group(id)
    if not g then return nil end
    local st = { g = g, pos = g.pos, posC = Copy(g.pos), laid = g.laid, laidC = Copy(g.laid), matchC = Copy(g.match), sty = {} }
    if type(g.style) == "table" then
        for _, k in ipairs(WIDTH_KEYS) do st.sty[k] = g.style[k] end
    end
    return st
end

local function Capture()
    local map = {}
    for _, id in ipairs(SessionIDs()) do map[id] = CaptureOne(id) end
    return map
end

-- does the state `a` differ from `b` in anything a restore would change?
local function Differs(a, b)
    for id, sa in pairs(a) do
        local sb = b[id]
        if sb then
            if not (Same(sa.posC, sb.posC) and Same(sa.laidC, sb.laidC) and Same(sa.matchC, sb.matchC)
                and Same(sa.sty, sb.sty) and Same(sa.size, sb.size)) then
                return true
            end
        end
    end
    return false
end

local function Fill(t, values)
    for k in pairs(t) do t[k] = nil end
    for k, v in pairs(values) do t[k] = Copy(v) end
end

-- Put a state back: pos, laid and match together, then draw, settle the widths
-- and lay out again what follows (the groups below move back with it).
local function Restore(map)
    local styled = false
    local resized = {}                           -- extras whose size was put back
    for id, st in pairs(map) do
        if st.extra then
            local rec = U.extra[id]
            if rec then
                if not st.noPos then rec.setPos(Copy(st.posC)) end
                if rec.setMatch then rec.setMatch(Copy(st.matchC)) end
                local t = st.size and ExtraSizeTable(id)
                if t and (t.width ~= st.size.w or t.height ~= st.size.h) then
                    t.width, t.height = st.size.w, st.size.h      -- (T-170) a typed size goes back too
                    resized[#resized + 1] = id
                end
            end
        else
            local g = NS.Group(id)
            if g and g == st.g then
                if st.pos then Fill(st.pos, st.posC); g.pos = st.pos else g.pos = nil end
                if st.laid then Fill(st.laid, st.laidC); g.laid = st.laid else g.laid = nil end
                g.match = Copy(st.matchC)
                if type(g.style) == "table" then
                    for _, k in ipairs(WIDTH_KEYS) do
                        if g.style[k] ~= st.sty[k] then g.style[k] = st.sty[k]; styled = true end
                    end
                end
            end
        end
    end
    local laidOut = {}
    for _, id in ipairs(resized) do
        local _, kind = ExtraSizeTable(id)
        if not laidOut[kind] then laidOut[kind] = true; ExtraLayout(id) end
    end
    ApplyAll()
    if styled then
        NS.Display.StyleAll()
        if NS.Preview and NS.Preview.RestyleAll then NS.Preview.RestyleAll() end
    end
    if (styled or #resized > 0) and NS.Options and NS.Options.Refresh then NS.Options.Refresh() end
    if U.SyncWidths then U.SyncWidths() end
    local L = NS.Layouts
    if L and L.StackChanged then L.StackChanged() end
    U.Refresh()
end

local function TakeSnapshot()
    snap = Capture()
    sessionDb, sessionSpec = NS.db, tostring(NS.SpecKey())
    undoStack = {}
end

-- a profile or a spec change makes the old snapshot and stack someone else's
local function CheckSession()
    if not U.active then return end
    if snap == nil or sessionDb ~= NS.db or sessionSpec ~= tostring(NS.SpecKey()) then TakeSnapshot() end
end

local function Commit(before)
    if not before then return end
    local now = Capture()
    if not Differs(before, now) then return end
    undoStack[#undoStack + 1] = before
    if #undoStack > UNDO_MAX then table.remove(undoStack, 1) end
    if toolbar and not U.paused then toolbar.Refresh() end    -- (a pause draws nothing; Resume does)
end

-- a run of arrow presses is one entry: it closes after a short pause, or when
-- anything else starts
local nudge, nudgeGid, nudgeGen = nil, nil, 0
local function FlushNudge()
    nudgeGen = nudgeGen + 1
    if not nudge then return end
    local before = nudge
    nudge = nil
    Commit(before)
end

-- run fn as one undo entry (calls inside it are part of it)
local tracking = 0
local function Track(fn, ...)
    if not U.active or tracking > 0 then return fn(...) end
    FlushNudge()
    CheckSession()
    local before = Capture()
    tracking = tracking + 1
    local ok, a, b = pcall(fn, ...)
    tracking = tracking - 1
    Commit(before)
    if not ok then error(a, 0) end
    return a, b
end

function U.CanUndo() return #undoStack > 0 end

function U.Undo()
    if not U.active or U.paused or InCombatLockdown() then return end
    FlushNudge()
    CheckSession()
    local before = table.remove(undoStack)
    if before then Restore(before) end
    if toolbar then toolbar.Refresh() end
end

-- everything back to how it was when unlock mode opened, and leave
function U.Cancel()
    if not U.active then return end
    if InCombatLockdown() then return end
    CheckSession()
    nudge = nil
    nudgeGen = nudgeGen + 1
    if snap then Restore(snap) end
    U.Exit()
end

-- arrow keys: one nudge entry for a whole run of presses
function U.Nudge(gid, dx, dy)
    if not U.active or U.paused then return end
    CheckSession()
    if nudge and nudgeGid ~= gid then FlushNudge() end
    if not nudge then nudge, nudgeGid = Capture(), gid end
    U.Move(gid, dx, dy)
    nudgeGen = nudgeGen + 1
    local gen = nudgeGen
    C_Timer.After(0.6, function()
        if gen == nudgeGen then FlushNudge() end
    end)
end

----------------------------------------------------------------------------
-- Positions
----------------------------------------------------------------------------

-- the frame a position hangs from: the screen, a group, or a named frame
-- pos: the position asking; a group is reached by its whole box, except
-- by positions saved before boxes existed (no pos.box), which keep the anchor
-- The resource, cast and GCD bars are the same in every spec, but groups
-- belong to one. A position hanging from a group of another spec follows the
-- group of the same name here (else this spec's first group), as shared auras
-- do. Only looked at: the saved position is never rewritten.
local function EffectiveGroup(gid)
    local other = not U.extra[gid] and NS.Group(gid)
    if other and NS.SpecReady() and not NS.HasGroup(gid) then
        return NS.MatchGroup(nil, other.name) or gid
    end
    return gid
end

-- Would hanging from group `gid` lead back to the frame `asker` (or run in a
-- circle)? Follows the saved anchors with the same substitution as Resolve.
local function Reaches(gid, asker)
    local seen = {}
    while gid and not seen[gid] do
        seen[gid] = true
        local F = Frames(gid)
        if F and asker and (F.anchor == asker or F.box == asker) then return true end
        local g = Grp(gid)
        local rel = g and g.pos and g.pos.relTo
        local nxt = type(rel) == "string" and rel:match("^group:(.+)$")
        if not nxt then return false end
        gid = EffectiveGroup(nxt)
    end
    return gid ~= nil
end

-- asker: the frame being placed (optional; lets a substituted group that hangs
-- from it be told apart from a real anchor)
function U.Resolve(relTo, pos, asker)
    if relTo == nil or relTo == "UIParent" then return UIParent end
    local gid = type(relTo) == "string" and relTo:match("^group:(.+)$")
    if gid then
        local use = EffectiveGroup(gid)
        -- a substitute that hangs from the asker would be a loop (the game
        -- refuses it and the bar would drop to the screen anyway): as before
        if use ~= gid and Reaches(use, asker) then return UIParent end
        gid = use
        local G = Frames(gid)
        if G and Live(gid) then
            if G.box and not (pos and not pos.box) then return G.box end
            return G.anchor
        end
        return UIParent
    end
    local f = _G[relTo]
    if type(f) == "table" and type(f.GetObjectType) == "function" then return f end
    return UIParent
end

function U.RelName(relTo)
    if relTo == nil or relTo == "UIParent" then return "Screen" end
    local gid = relTo:match("^group:(.+)$")
    if gid then
        local g = Grp(gid)
        if U.extra[gid] then return g.name end
        return "Group: " .. (g and g.name or "?")
    end
    for _, k in ipairs(U.KNOWN_FRAMES) do
        if k[1] == relTo then return k[2] end
    end
    return relTo
end

-- dx, dy: a runtime shift added to the saved offsets (Render/Bars.lua
-- PlaceGroup's sub-pixel alignment); never stored in pos
function U.ApplyPos(anchor, pos, dx, dy)
    local point = pos.point or "CENTER"
    local rel = U.Resolve(pos.relTo, pos, anchor)
    local x, y = (pos.x or 0) + (dx or 0), (pos.y or 0) + (dy or 0)
    anchor:ClearAllPoints()
    local ok = pcall(anchor.SetPoint, anchor, point, rel, pos.relPoint or point, x, y)
    if not ok then anchor:SetPoint(point, UIParent, point, x, y) end
end

-- a frame's point in UIParent units
local function PointXY(f, point)
    -- a frame anchored to a secret one reports secret edges (SecretWhenAnchoringSecret)
    local ok, l, r, t, b, es = pcall(function() return f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom(), f:GetEffectiveScale() end)
    if not ok or issecretvalue and (issecretvalue(l) or issecretvalue(r) or issecretvalue(t) or issecretvalue(b) or issecretvalue(es)) then return nil end
    if not (l and r and t and b and es) then return nil end
    local k = es / UIParent:GetEffectiveScale()
    l, r, t, b = l * k, r * k, t * k, b * k
    local x = point:find("LEFT") and l or (point:find("RIGHT") and r or (l + r) / 2)
    local y = point:find("TOP") and t or (point:find("BOTTOM") and b or (t + b) / 2)
    return x, y
end

-- Where a frame's point is on screen, as an offset from the screen's centre in
-- UIParent units. NOT rounded: a 1-pixel gap and the sub-pixel alignment must
-- survive (U.Reanchor rounds to whole units, which is fine for a drag but not
-- for a layout). nil when it can't be read (not laid out yet, or secret): the
-- caller leaves things as they are; it is never 0, 0 for "unknown".
function U.ScreenOffset(f, point)
    if not f then return nil end
    local x, y = PointXY(f, point)
    local cx, cy = PointXY(UIParent, "CENTER")
    if not (x and y and cx and cy) then return nil end
    local dx, dy = x - cx, y - cy
    if dx ~= dx or dy ~= dy or math.abs(dx) > 20000 or math.abs(dy) > 20000 then return nil end
    return dx, dy
end

-- the same for a group's placed frame (its box) or a resource / cast bar
function U.PlacedOffset(gid, point)
    return U.ScreenOffset(Placed(gid), point)
end

-- would anchoring gid to relTo loop back to gid?
local function Loops(gid, relTo)
    local seen = {}
    while relTo do
        local other = type(relTo) == "string" and relTo:match("^group:(.+)$")
        if not other then return false end
        other = EffectiveGroup(other)   -- the group this spec really hangs from
        if other == gid or seen[other] then return true end
        seen[other] = true
        local g = Grp(other)
        relTo = g and g.pos and g.pos.relTo
    end
    return false
end

-- for the cast / GCD bars' automatic places (Castbars.lua CB.GCDPos): would
-- hanging gid from relTo lead back to gid? Follows the same saved anchors, with
-- the same substitution, as the check when a group is anchored by hand.
--
-- One check at a time: walking the saved anchors reads the other bars' places,
-- and an automatic bar works its place out by asking WouldLoop itself. That
-- inner question answers "no loop" at once (the place is then returned
-- unchecked), so the outer walk, which has its own `seen`, is the one that finds
-- a circle through several automatic bars. The flag is cleared after an error too.
local checking = false
function U.WouldLoop(gid, relTo)
    if checking then return false end
    checking = true
    local ok, loops = pcall(Loops, gid, relTo)
    checking = false
    return ok and loops or false
end

-- Hang a group from a new frame / points, keeping it where it is on screen.
function U.Reanchor(gid, relTo, point, relPoint)
    local g, G = Grp(gid), Frames(gid)
    if not (g and G) then return end
    -- our own group frames picked by name count as the group (so loops are caught)
    if type(relTo) == "string" then
        local other = relTo:match("^MyAuraBars_Group_(.+)$") or relTo:match("^MyAuraBarsAnchor_(.+)$")
        if other and NS.Group(other) then relTo = "group:" .. other end
        if relTo == "MyAuraBars_PowerBar" then relTo = "group:res:power" end
        if relTo == "MyAuraBars_ClassResource" then relTo = "group:res:class" end
        if relTo == "MyAuraBars_CastBar" then relTo = "group:res:cast" end
        if relTo == "MyAuraBars_GCDBar" then relTo = "group:res:gcd" end
        if relTo == "MyAuraBars_ExtraManaBar" then relTo = "group:res:mana" end
        if relTo == "MyAuraBars_StaggerBar" then relTo = "group:res:stagger" end
        if relTo == "MyAuraBars_DoomWindsBar" then relTo = "group:res:doomwinds" end
        if relTo == "MyAuraBars_DominionBar" then relTo = "group:res:dominion" end
        if relTo == "MyAuraBars_SoulsBar" then relTo = "group:res:souls" end
    end
    if relTo == "group:" .. gid then
        NS.Print("that would anchor the group to itself")
        return
    end
    if Loops(gid, relTo) then
        NS.Print("that would anchor the group to itself")
        return
    end
    local pos = g.pos or {}
    point = point or pos.point or "CENTER"
    relTo = relTo or pos.relTo or "UIParent"
    relPoint = relPoint or pos.relPoint or point
    local newPos = { point = point, relTo = relTo, relPoint = relPoint, box = true }
    local ax, ay = PointXY(Placed(gid), point)
    local rx, ry = PointXY(U.Resolve(relTo, newPos), relPoint)
    local x, y = 0, 0
    if ax and rx then x, y = math.floor(ax - rx + 0.5), math.floor(ay - ry + 0.5) end
    newPos.x, newPos.y = x, y
    g.pos = newPos
    ApplyAll()
    if U.SyncWidths then U.SyncWidths() end
    U.Refresh()
end

function U.Move(gid, dx, dy)
    local g = Grp(gid)
    if not g then return end
    g.pos = g.pos or { point = "CENTER", x = 0, y = 0 }
    g.pos.x = math.floor((g.pos.x or 0) + dx + 0.5)
    g.pos.y = math.floor((g.pos.y or 0) + dy + 0.5)
    ApplyAll()
    U.Refresh()
end

function U.Center(gid)
    U.Reanchor(gid, "UIParent", "CENTER", "CENTER")
    local m = U.movers[gid]
    if not m then return end
    local mx, my = PointXY(m, "CENTER")
    local sx, sy = PointXY(UIParent, "CENTER")
    if mx and sx then U.Move(gid, sx - mx, sy - my) end
end

----------------------------------------------------------------------------
-- Width matching: a group anchored to a frame can take that frame's width
-- (bars: the bar width; icons: the icon size, so a row spans the frame).
-- g.match = { width = true, adjust = px }. It follows the frame as it
-- resizes, out of combat (the aura containers can't be restyled in combat).
----------------------------------------------------------------------------

local issecret = issecretvalue or function() return false end

-- a frame's rectangle in UIParent units
local function RectUI(f)
    local ok, l, r, t, b, es = pcall(function() return f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom(), f:GetEffectiveScale() end)
    if not ok or issecret(l) or issecret(r) or issecret(t) or issecret(b) or issecret(es) or not (l and r and t and b and es) then return nil end
    local k = es / UIParent:GetEffectiveScale()
    l, r, t, b = l * k, r * k, t * k, b * k
    return { l = l, r = r, t = t, b = b, cx = (l + r) / 2, cy = (t + b) / 2, w = r - l, h = t - b }
end

local function LoadedCount(gid)
    local n = 0
    for _, o in ipairs(NS.Display.objs) do
        if o.gid == gid and o.loaded then n = n + 1 end
    end
    return math.max(1, n)
end

-- the width a matching group should take (nil: nothing to match)
function U.TargetWidth(gid)
    local g = Grp(gid)
    local rel = g and g.pos and g.pos.relTo
    if not rel or rel == "UIParent" then return nil end
    local w
    local other = rel:match("^group:(.+)$")
    if other then
        if not Live(other) then return nil end
        w = U.Extent(other)
    else
        local f = U.Resolve(rel)
        if f == UIParent then return nil end
        local r = RectUI(f)
        w = r and r.w
    end
    if not w or w < 10 then return nil end
    return w + ((g.match and g.match.adjust) or 0)
end

local function SyncOne(gid)
    local g = Grp(gid)
    if not (g and g.match and g.match.width) then return false end
    local w = U.TargetWidth(gid)
    if not w then return false end
    local rec = U.extra[gid]
    if rec then
        return rec.setWidth and rec.setWidth(math.max(20, math.min(2000, math.floor(w + 0.5)))) or false
    end
    local s = g.style
    if s.display == "icons" then
        -- icons across the width: a row's count, or (columns) the number of columns
        local per = math.max(1, s.perRow or 8)
        local count = math.max(1, LoadedCount(gid))
        local n = NS.IconColumns(s) and math.ceil(count / per) or math.min(per, count)
        -- in whole screen pixels, so n icons and their gaps cover the width exactly
        local px = NS.PixelSize(UIParent)
        local gp = math.floor((s.iconSpacing or 0) + 0.5)
        local size = math.floor((math.floor(w / px + 0.5) - (n - 1) * gp) / n) * px
        size = math.max(8, math.min(200, size))
        -- the width follows the anchor; a square icon (no height of its own) stays square
        if (s.iconWidth or s.iconSize) ~= size then
            s.iconWidth = size
            if s.iconHeight == nil then s.iconSize = size end
            return true
        end
    else
        local width = math.max(20, math.min(2000, math.floor(w + 0.5)))
        if s.width ~= width then s.width = width; return true end
    end
    return false
end

local hooked = setmetatable({}, { __mode = "k" })
local syncPending, syncQueued, syncing = false, false, false

-- follow a frame's size changes
local function Watch(gid)
    local g = Grp(gid)
    local rel = g and g.pos and g.pos.relTo
    if not rel or rel == "UIParent" or rel:match("^group:") then return end
    local f = U.Resolve(rel)
    if f == UIParent or hooked[f] then return end
    hooked[f] = true
    pcall(f.HookScript, f, "OnSizeChanged", function() U.QueueSync() end)
end

function U.SyncWidths()
    if syncing then return end
    if InCombatLockdown() then
        syncPending = true
        return
    end
    syncing = true
    local changed = false
    -- a group may match a group that matches a frame: settle in a few passes
    for _ = 1, 3 do
        local any = false
        for _, gid in ipairs(NS.GroupIDs()) do
            Watch(gid)
            if SyncOne(gid) then any = true end
        end
        for id in pairs(U.extra) do
            Watch(id)
            if SyncOne(id) then any = true end
        end
        if not any then break end
        changed = true
        NS.Display.StyleAll()
    end
    syncing = false
    if changed and U.active then U.Refresh() end
end

function U.QueueSync()
    if syncQueued then return end
    syncQueued = true
    C_Timer.After(0.1, function()
        syncQueued = false
        U.SyncWidths()
    end)
end

function U.SetMatch(gid, on, adjust)
    local g = Grp(gid)
    if not g then return end
    g.match = g.match or {}
    if on ~= nil then g.match.width = on end
    if adjust ~= nil then g.match.adjust = adjust end
    U.SyncWidths()
    U.Refresh()
    if NS.Options and NS.Options.Refresh then NS.Options.Refresh() end
end

function U.Matching(gid)
    local g = Grp(gid)
    return g ~= nil and g.match ~= nil and g.match.width == true
        and g.pos ~= nil and g.pos.relTo ~= nil and g.pos.relTo ~= "UIParent"
end

-- Put a group (or resource bar) against what it's anchored to (side: below /
-- above / left / right), centred along that side, exactly one screen pixel apart.
function U.Place(gid, side)
    local g = Grp(gid)
    if not g then return end
    local rel = g.pos.relTo or "UIParent"
    if rel == "UIParent" then return end
    local px = NS.PixelSize(UIParent)
    local def = ({ below = { "TOP", "BOTTOM", 0, -px }, above = { "BOTTOM", "TOP", 0, px },
        left = { "RIGHT", "LEFT", -px, 0 }, right = { "LEFT", "RIGHT", px, 0 } })[side]
    g.pos = { point = def[1], relTo = rel, relPoint = def[2], x = def[3], y = def[4], box = true }
    U.SyncWidths()
    ApplyAll()
    U.Refresh()
end

-- Typed X / Y (the selected mover's panel): whole pixels, either may be nil
function U.SetXY(gid, x, y)
    local g = Grp(gid)
    if not g then return end
    g.pos = g.pos or { point = "CENTER", x = 0, y = 0 }
    if x then g.pos.x = math.floor(x + 0.5) end
    if y then g.pos.y = math.floor(y + 0.5) end
    ApplyAll()
    U.Refresh()
end

-- (T-170) The size boxes of the selected-mover panel.
-- U.SizeInfo(gid): what can be typed for this mover, or nil (nothing sized)
--   { kind, w, h, wMin, wMax, hMin, hMax, wLocked, square }
--   Bar and resource groups: the style's width / height. Icon groups: the icon's
--   width / height (iconWidth / iconHeight, or the one iconSize while the style is square:
--   either box then sets both, as the Options page does). Extras: their own width /
--   height setting. The ranges are the options sliders'. The width box is locked while
--   the group matches its anchor's width (it follows the anchor).
function U.SizeInfo(gid)
    local rec = U.extra[gid]
    if rec then
        local t, rk = ExtraSizeTable(gid)
        if not (t and type(t.width) == "number" and type(t.height) == "number") then return nil end
        local r = SIZE_RANGE[rk]
        return { kind = "extra", t = t, w = t.width, h = t.height, wMin = r[1], wMax = r[2], hMin = r[3], hMax = r[4],
            wLocked = U.Matching(gid) }
    end
    local g = NS.Group(gid)
    local s = g and g.style
    if type(s) ~= "table" then return nil end
    if s.display == "icons" then
        local r = SIZE_RANGE.icons
        local w, h = s.iconWidth or s.iconSize, s.iconHeight or s.iconSize
        if type(w) ~= "number" or type(h) ~= "number" then return nil end
        return { kind = "icons", s = s, w = w, h = h, wMin = r[1], wMax = r[2], hMin = r[3], hMax = r[4],
            wLocked = U.Matching(gid), square = s.iconWidth == nil and s.iconHeight == nil }
    end
    local r = SIZE_RANGE[s.display == "resources" and "resources" or "bars"]
    if type(s.width) ~= "number" or type(s.height) ~= "number" then return nil end
    return { kind = "bars", s = s, w = s.width, h = s.height, wMin = r[1], wMax = r[2], hMin = r[3], hMax = r[4],
        wLocked = U.Matching(gid) }
end

-- Set a group's width ("w") or height ("h") to a whole number, clamped to the
-- slider's range; restyle it live (the calls the Options page makes), lay out
-- the stack again (a taller bar or icon moves what hangs above and below it:
-- Layouts.StackChanged) and tell the /mab window. One undo entry (Track below).
-- Returns the number that was set, or nil.
function U.SetSize(gid, which, v)
    local info = U.SizeInfo(gid)
    if not info or type(v) ~= "number" or v ~= v or InCombatLockdown() then return nil end
    if which == "w" and info.wLocked then return nil end
    v = math.floor(v + 0.5)
    if which == "w" then v = math.max(info.wMin, math.min(info.wMax, v))
    else v = math.max(info.hMin, math.min(info.hMax, v)) end
    if info.kind == "extra" then
        info.t[which == "w" and "width" or "height"] = v
        ExtraLayout(gid)
        if U.QueueSync then U.QueueSync() end
    else
        local s = info.s
        if info.kind == "icons" then
            if info.square then s.iconSize = v else s[which == "w" and "iconWidth" or "iconHeight"] = v end
        else
            s[which == "w" and "width" or "height"] = v
        end
        NS.Display.StyleAll()
        if NS.Preview and NS.Preview.RestyleAll then NS.Preview.RestyleAll() end
        if U.QueueSync then U.QueueSync() end
    end
    ApplyAll()
    local L = NS.Layouts
    if L and L.StackChanged then L.StackChanged() end
    U.Refresh()
    if NS.Options and NS.Options.Refresh then NS.Options.Refresh() end
    return v
end

-- The cog's "Reset position": a group goes back where its look or layout laid
-- it (Layouts' laid record); only a group that was never laid goes to the
-- default place. The groups below follow (StackChanged). Out of combat only.
function U.ResetPosition(gid)
    local g = Grp(gid)
    if not g or InCombatLockdown() then return end
    local L = NS.Layouts
    if not (L and L.ResetToLaid and L.ResetToLaid(gid)) then
        g.pos = U.extra[gid] and U.extra[gid].defaultPos() or NS.CopyTable(NS.DEFAULTS.pos)
    end
    ApplyAll()
    if L and L.StackChanged then L.StackChanged() end
    U.Refresh()
end

-- every change of a place or a match is one undo entry
for _, name in ipairs({ "Reanchor", "Center", "Place", "SetMatch", "SetXY", "SetSize", "ResetPosition" }) do
    local raw = U[name]
    U[name] = function(...) return Track(raw, ...) end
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

-- what a group covers on screen, from its anchor: size and the corner shared
function U.Extent(gid)
    if U.extra[gid] then return U.extra[gid].extent() end
    local s = NS.StyleOf(gid)
    local n = 0
    for _, o in ipairs(NS.Display.objs) do
        if o.gid == gid and o.loaded then n = n + 1 end
    end
    n = math.max(1, n)
    if s.display == "icons" then
        local L = NS.IconLayout(s, n, gid)
        return L.W, L.H, L.corner
    end
    local W, H, gap = NS.BarMetrics(s)
    local step = H + gap
    return W, n * step - gap, s.grow == "UP" and "BOTTOM" or "TOP"
end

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
        g.pos.x = math.floor(d.px + mx + sx + 0.5)
        g.pos.y = math.floor(d.py + my + sy + 0.5)
        ApplyAll()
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
        s[k] = v
        NS.Display.StyleAll()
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

-- movers for the groups of the spec being played
function U.Refresh()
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
        return #undoStack > 0 and ("Undo (" .. #undoStack .. ")") or "Undo"
    end, function() U.Undo() end)
    Add(70, function() return "Cancel" end, function() U.Cancel() end, "danger")
    Add(100, function() return "Grid: " .. s.grid end, function()
        s.grid = ({ on = "dim", dim = "off", off = "on" })[s.grid] or "on"
        DrawGrid()
    end)
    Add(72, function() return "Size " .. s.gridSize end, function()
        s.gridSize = ({ [16] = 32, [32] = 64, [64] = 16 })[s.gridSize] or 32
        DrawGrid()
    end)
    Add(82, function() return "Snap: " .. (s.snap and "on" or "off") end, function() s.snap = not s.snap end)
    Add(106, function() return "Backdrop: " .. (s.dark and "on" or "off") end, function()
        s.dark = not s.dark
        DrawGrid()
    end)
    Add(100, function() return "Coords: " .. (s.coords and "on" or "off") end, function()
        s.coords = not s.coords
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
        undoBtn:Enable(#undoStack > 0)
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

-- Positions saved before group boxes existed placed a group by its first
-- bar / icon, and reached other groups the same way. Turned into box
-- positions here, keeping every group exactly where it is: all new offsets
-- are measured from the current screen first, then applied together.
function U.MigrateBoxes()
    local todo = {}
    for _, gid in ipairs(NS.GroupIDs()) do
        local g, G = NS.Group(gid), Frames(gid)
        if g and g.pos and not g.pos.box and G and G.box and NS.IsLiveGroup(gid) then
            local p = g.pos
            local np = { point = p.point or "CENTER", relTo = p.relTo or "UIParent", relPoint = p.relPoint or p.point or "CENTER", box = true }
            local ax, ay = PointXY(G.box, np.point)
            local rx, ry = PointXY(U.Resolve(np.relTo, np), np.relPoint)
            if ax and rx then
                np.x, np.y = math.floor(ax - rx + 0.5), math.floor(ay - ry + 0.5)
                np.match = p.match
                todo[gid] = np
            end
        end
    end
    local any = false
    for gid, np in pairs(todo) do NS.Group(gid).pos = np; any = true end
    if any then ApplyAll() end
end

function U.Enter()
    if InCombatLockdown() then
        NS.Print("groups can't be unlocked in combat.")
        NS.db.locked = true
        return
    end
    if U.active then
        -- already open (the session and its undo stay): only come back from a pause
        if U.paused then U.Resume() else U.Refresh() end
        return
    end
    if not overlay then
        BuildOverlay()
        BuildToolbar()
    end
    U.active = true
    U.paused = false
    NS.db.locked = false
    U.MigrateBoxes()
    TakeSnapshot()                              -- what Cancel puts back
    nudge = nil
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
    NS.db.locked = true                         -- the sample bars go too, as they did when it closed
    NS.Display.UpdatePreview()
    PauseBox():Show()
end

-- The fight is over: the movers are back, with the same session
function U.Resume()
    if not U.active or not U.paused or InCombatLockdown() then return end
    U.paused = false
    NS.db.locked = false
    if pauseBox then pauseBox:Hide() end
    overlay:Show()
    overlay.top:Show()
    DrawGrid()
    NS.Display.UpdatePreview()
    U.Refresh()
end

-- Whoever needs to know when unlock mode ends (however it ends: Lock & save,
-- Exit, Escape, /mab lock, right-click, combat, a profile change, a cog menu
-- entry): U.OnExit(fn) adds fn(wasActive), called at the end of U.Exit.
local exitHooks = {}
function U.OnExit(fn) exitHooks[#exitHooks + 1] = fn end

-- A short line under the toolbar (nil: none). Set by the one who wants it and
-- cleared by the same; the normal unlock mode shows none.
function U.SetHint(text)
    U.hint = text
    if toolbar then toolbar.Refresh() end
end

function U.Exit()
    local was = U.active
    U.StopPick()
    U.active = false
    U.paused = false
    NS.db.locked = true
    U.selected = nil
    -- the session is over: nothing to undo or cancel any more
    snap, undoStack, nudge = nil, {}, nil
    nudgeGen = nudgeGen + 1
    sessionDb, sessionSpec = nil, nil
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
    NS.Display.UpdatePreview()
    if NS.Options and NS.Options.Refresh then NS.Options.Refresh() end
    for _, fn in ipairs(exitHooks) do xpcall(fn, geterrorhandler(), was == true) end
end

-- Combat pauses it (moving frames mid-fight isn't worth the risk) and the end of
-- the fight brings it back with the same session; width matching waits for the
-- end as well. A spec change makes the old undo stack and snapshot someone else's.
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
pcall(ev.RegisterUnitEvent, ev, "PLAYER_SPECIALIZATION_CHANGED", "player")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_SPECIALIZATION_CHANGED" then
        if U.active then
            -- stale: CheckSession takes a new snapshot at the next change
            undoStack, nudge, snap = {}, nil, nil
            nudgeGen = nudgeGen + 1
            if toolbar then toolbar.Refresh() end
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if U.active and U.paused then U.Resume() end
        if syncPending then
            syncPending = false
            U.QueueSync()
        end
    elseif U.active then
        U.Pause()
    end
end)
