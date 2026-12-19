-- Position: where the groups and the bars sit on screen (core, no windows).
-- Owner: Responsive Rita (Core). Load: core, after Core/SetupWatch.lua.
-- Must not: build the mover window (UI/Unlock.lua does); unlock or drag, size, undo or reset in combat; save the undo session.
-- NS.Unlock is created here. This file holds everything the layouts, the bars and the
-- cast / resource code need at login and in combat; UI/Unlock.lua (the mover window)
-- adds its functions onto the same table.
--   registry : U.Register(id, rec) for the things that aren't groups (resource bars, cast
--              bar, GCD bar): id -> record
--                { name, anchor(), pos(), setPos(p), defaultPos(), extent() -> w, h, corner,
--                  shown(), apply(), options() }
--   anchors  : a group's position is "this point of mine, on that point of that frame,
--              plus x / y": the screen, another group, or any named frame. U.Resolve,
--              U.ApplyPos, U.WouldLoop, U.Reanchor, U.Move, U.Center, U.Place, U.SetXY
--   widths   : U.SetMatch / Matching / TargetWidth / SyncWidths / QueueSync (a group
--              can take the width of what it hangs from)
--   sizes    : U.SizeInfo / SetSize / ResetPosition / Extent
--   session  : a snapshot of every place when unlock mode opens, and an undo stack (one
--              entry per drag, nudge burst, anchor change, Place, Center, Reset or width
--              match). U.Undo / U.Cancel / U.CanUndo / U.Nudge. Session-only, never saved.
--   state    : U.active (unlock mode is open), U.paused (combat), NS.db.locked
--              (written only by U.SetLocked), the unlock settings (U.Settings, U.SetSetting)
--   mover UI : U.Enter / U.Exit / U.Refresh work with no mover window. UI/Unlock.lua sets
--              U.MoverEnter, U.MoverClose, U.MoverRefresh and U.ToolbarRefresh; until then
--              Enter does nothing, Exit only clears the state and Refresh does nothing.
--   U.shared : the helpers UI/Unlock.lua takes from here (Grp, Frames, Placed, ApplyAll,
--              Capture, Commit, CheckSession, FlushNudge, BeginSession, PointXY, RectUI,
--              EffectiveGroup)
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: SetupWatch.lua") end    -- (T-505) per-file load mark

local U = {}
NS.Unlock = U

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

U.active = false
U.movers = {}
U.selected = nil

-- Movable things that aren't groups (the resource bars): id -> record (see the top)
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

-- The unlock settings (grid, snapping...), saved on the account. The one place that
-- creates them and their defaults; U.SetSetting is the one place that writes a value.
function U.Settings()
    NS.acct.unlock = NS.acct.unlock or {}
    local s = NS.acct.unlock
    if s.grid == nil then s.grid = "on" end
    if s.gridSize == nil then s.gridSize = 32 end
    if s.snap == nil then s.snap = true end
    if s.dark == nil then s.dark = true end
    if s.coords == nil then s.coords = true end
    return s
end

function U.SetSetting(key, value)
    U.Settings()[key] = value
end

-- NS.db.locked: true while the groups are locked (no unlock mode, no sample bars).
-- The one place that writes it.
function U.SetLocked(on)
    if NS.db then NS.db.locked = on == true end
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
local WIDTH_KEYS = { "width", "height", "iconWidth", "iconSize", "iconHeight" }

-- the mover window's toolbar (UI/Unlock.lua sets U.ToolbarRefresh); nothing without it
local function ToolbarRefresh()
    local f = U.ToolbarRefresh
    if f then f() end
end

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

local Copy, Same = NS.Copy, NS.SameTable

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
    if styled or #resized > 0 then NS.Fire("refresh") end
    if U.SyncWidths then U.SyncWidths() end
    local L = NS.Layouts
    if L and L.StackChanged then L.StackChanged() end
    U.Refresh()
end

local nudge, nudgeGid, nudgeGen = nil, nil, 0

local function TakeSnapshot()
    snap = Capture()
    sessionDb, sessionSpec = NS.db, tostring(NS.SpecKey())
    undoStack = {}
end

-- unlock mode opens: the snapshot Cancel puts back, a clean undo stack
local function BeginSession()
    TakeSnapshot()
    nudge = nil
end

-- unlock mode is over: nothing to undo or cancel any more
local function EndSession()
    snap, undoStack, nudge = nil, {}, nil
    nudgeGen = nudgeGen + 1
    sessionDb, sessionSpec = nil, nil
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
    if not U.paused then ToolbarRefresh() end    -- (a pause draws nothing; Resume does)
end

-- a run of arrow presses is one entry: it closes after a short pause, or when
-- anything else starts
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
function U.UndoCount() return #undoStack end

function U.Undo()
    if not U.active or U.paused or InCombatLockdown() then return end
    FlushNudge()
    CheckSession()
    local before = table.remove(undoStack)
    if before then Restore(before) end
    ToolbarRefresh()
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
    -- (T-632) our frame names (NairodCDM...); T-656: the 1.x names are no longer read (user choice)
    -- (a picked name, a cold path: the two small tables are made here)
    if type(relTo) == "string" then
        local FRAME_PREFIXES = { "NairodCDM" }
        local RES_FRAMES = { PowerBar = "power", ClassResource = "class", CastBar = "cast", GCDBar = "gcd",
            ExtraManaBar = "mana", StaggerBar = "stagger", DoomWindsBar = "doomwinds", DominionBar = "dominion",
            SoulsBar = "souls", SalvoBar = "salvo" }
        for _, pre in ipairs(FRAME_PREFIXES) do
            local other = relTo:match("^" .. pre .. "_Group_(.+)$") or relTo:match("^" .. pre .. "Anchor_(.+)$")
            if other and NS.Group(other) then
                relTo = "group:" .. other
                break
            end
            local res = RES_FRAMES[relTo:match("^" .. pre .. "_(%w+)$") or ""]
            if res then
                relTo = "group:res:" .. res
                break
            end
        end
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

-- (T-667) A bar (cast, power, class) with widthFrom = "essential" takes the width of the main icon row (the
-- Essential group, else Utility), kept in U.live[id] and never written over the bar's own saved width: a
-- switch back to "manual" finds it as it was. Plain numbers from U.Extent (icon sizes and counts), no secret.
U.live = {}
function U.MainRowWidth()
    local Ly = NS.Layouts
    if not (Ly and Ly.CdmGroup) then return nil end
    local tag = NS.SpecKey()
    local gid = Ly.CdmGroup("essential", tag) or Ly.CdmGroup("utility", tag)
    if not (gid and Live(gid)) then return nil end
    local w = U.Extent(gid)
    if type(w) ~= "number" or issecret(w) or w < 10 then return nil end
    return math.max(20, math.min(2000, math.floor(w + 0.5)))
end

-- the width a bar lays out at: the main row's while it follows it, else its own
function U.WidthFor(id, cfg)
    if cfg.widthFrom == "essential" and U.live[id] then return U.live[id] end
    return cfg.width
end

local function SyncFollow(id, rec)
    local from = rec.widthFrom()
    local w = from == "essential" and U.MainRowWidth() or nil
    if U.live[id] == w then return false end
    U.live[id] = w
    if rec.relayout then rec.relayout() end
    return true
end

-- (T-743) The icon size (UI units, whole screen pixels) at which n icons and their (n - 1) gaps of gapPx pixels
-- cover `total`. Shared by SyncOne (a width that follows an anchor) and the outside Unlock Mode's setWidth /
-- setHeight (U.ElementInfo), so the two cannot drift apart. Not clamped: each caller clamps to its own range.
local function FitIconSize(total, n, gapPx)
    local px = NS.PixelSize(UIParent)
    return math.floor((math.floor(total / px + 0.5) - (n - 1) * gapPx) / n) * px
end

local function SyncOne(gid)
    local rec0 = U.extra[gid]
    if rec0 and rec0.widthFrom then
        if SyncFollow(gid, rec0) then return true end
        if rec0.widthFrom() == "essential" then return false end
    end
    local g = Grp(gid)
    if not (g and g.match and g.match.width) then
        if g and g.style then NS.IconExtra[g.style] = nil end
        return false
    end
    local w = U.TargetWidth(gid)
    if not w then return false end
    -- (T-774) the width in whole screen pixels (not whole UI units: a unit is more than a pixel)
    local pxw = NS.PixelSize(UIParent)
    local wPx = math.floor(w / pxw + 0.5)
    local rec = U.extra[gid]
    if rec then
        return rec.setWidth and rec.setWidth(math.max(20, math.min(2000, wPx * pxw))) or false
    end
    local s = g.style
    if s.display == "icons" then
        -- icons across the width: a row's count, or (columns) the number of columns
        local per = math.max(1, s.perRow or 8)
        local count = math.max(1, LoadedCount(gid))
        local n = NS.IconColumns(s) and math.ceil(count / per) or math.min(per, count)
        -- in whole screen pixels, so n icons and their gaps cover the width exactly
        local gp = math.floor((s.iconSpacing or 0) + 0.5)
        local size = FitIconSize(w, n, gp)
        size = math.max(8, math.min(200, size))
        -- (T-774) the pixels n icons and their gaps leave over (0 .. n - 1) go +1 px each into some of the gaps, so the row
        -- covers the anchor to the pixel. Runtime only (NS.IconExtra), computed from the anchor width, never saved.
        local left = wPx - n * math.floor(size / pxw + 0.5) - (n - 1) * gp
        if n < 2 or left < 1 or left > n - 1 then left = 0 end
        local old = NS.IconExtra[s]
        local changed = ((old and old.e) or 0) ~= left or (old ~= nil and old.n ~= n)
        NS.IconExtra[s] = left > 0 and { e = left, n = n } or nil
        -- the width follows the anchor; a square icon (no height of its own) stays square
        if (s.iconWidth or s.iconSize) ~= size then
            s.iconWidth = size
            if s.iconHeight == nil then s.iconSize = size end
            return true
        end
        return changed
    else
        NS.IconExtra[s] = nil
        local width = math.max(20, math.min(2000, wPx * pxw))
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
    -- (T-677) SyncOne can run a bar's relayout / setWidth (R.Layout, CB.Layout): an error there must not leave
    -- `syncing` set, or width sync would stop for the session. Each step is pcalled; errors go to NS.Error.
    local function Step(fn, ...)
        local ok, r = pcall(fn, ...)
        if not ok then NS.Error("sync", r); return false end
        return r
    end
    -- a group may match a group that matches a frame: settle in a few passes
    for _ = 1, 3 do
        local any = false
        for _, gid in ipairs(NS.GroupIDs()) do
            Step(Watch, gid)
            if Step(SyncOne, gid) then any = true end
        end
        for id in pairs(U.extra) do
            Step(Watch, id)
            if Step(SyncOne, id) then any = true end
        end
        if not any then break end
        changed = true
        Step(NS.Display.StyleAll)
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
    NS.Fire("refresh")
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

-- (T-360) The mover's drag, every frame: writes the group's pos.x / pos.y in place (never replaces
-- pos: the undo entries check it is the same table) and applies the places at once, because the
-- mover reads the frames' rectangles right after. x, y are whole pixels already. Out of combat only
-- (the movers pause in combat). Allocates nothing.
function U.DragTo(gid, x, y)
    if InCombatLockdown() then return false end
    local g = Grp(gid)
    local p = g and g.pos
    if type(p) ~= "table" then return false end
    NS.Set(p, "x", x, "none")
    NS.Set(p, "y", y, "none")
    ApplyAll()
    return true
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
        -- (T-677) a cast / power / class bar that follows the main icon row (widthFrom "essential", the source
        -- U.WidthFor / SyncFollow read) has its width set by that row: the box and the drag would edit a saved
        -- width with no visible effect
        local follows = rec.widthFrom ~= nil and rec.widthFrom() == "essential" and U.live[gid] ~= nil
        return { kind = "extra", t = t, w = t.width, h = t.height, wMin = r[1], wMax = r[2], hMin = r[3], hMax = r[4],
            wLocked = U.Matching(gid) or follows, wFollows = follows }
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
-- Layouts.StackChanged) and tell the /ncdm window. One undo entry (Track below).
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
    NS.Fire("refresh")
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
-- (T-704) Per-group position info for an unlock mode outside this addon (UI/EllesmereBridge.lua registers the
-- elements later). Plain values and functions only; no calls into the other addon here. Everything that
-- writes goes through the setters our own drag / reset use, and does nothing in combat.
----------------------------------------------------------------------------

-- the saved place as a plain point (UIParent-relative, as the outside mode saves it): the group's box is
-- hung from the screen at (point, relPoint, x, y), whole pixels. The same path as U.Reanchor's write.
local function SetPlace(gid, point, relPoint, x, y)
    local g = Grp(gid)
    if not g or type(point) ~= "string" then return end
    x, y = tonumber(x), tonumber(y)
    if not (x and y) then return end
    g.pos = { point = point, relTo = "UIParent", relPoint = type(relPoint) == "string" and relPoint or point,
        x = math.floor(x + 0.5), y = math.floor(y + 0.5), box = true }
    ApplyAll()
    if U.SyncWidths then U.SyncWidths() end
    U.Refresh()
end

-- the group ids that should be elements now: every group of the current spec (a hidden one included: its
-- isHidden() says so), in the player's order. With withExtras, the extras' ids ("res:power"...) follow.
function U.ElementGroups(withExtras)
    local out = {}
    for _, gid in ipairs(NS.GroupIDs()) do out[#out + 1] = gid end
    if withExtras then
        for id in pairs(U.extra) do out[#out + 1] = id end
        table.sort(out)
    end
    return out
end

-- (T-743) A size from the outside Unlock Mode: setWidth(w) / setHeight(h) take the size the WHOLE element should
-- have, the same thing getSize / U.Extent reports, and turn it into the per-item size U.SetSize writes:
--   * extras (cast, gcd, power, class...): the bar's own width / height (a Dominion bar's strip is not counted);
--   * bar groups and resource-display groups: width = the bar width; the height covers the n loaded bars (n as
--     U.Extent counts, at least 1) and their gaps: per bar = (H - (n - 1) * gap) / n, gap from NS.BarMetrics;
--   * icon groups: FitIconSize (the math SyncOne uses for a width that follows an anchor) with the icons across
--     the line for a width (rows) or down it (columns), and the other way for a height; the gap between lines is
--     NS.IconLayout's gapV (it includes NS.StackRoom). A square icon (iconWidth and iconHeight both nil) keeps its
--     one iconSize: U.SetSize sets it for either box, so a width and a height set one after the other end on the
--     last one.
-- Sizes are clamped to U.SizeInfo's slider ranges by U.SetSize. nil = "apply your stored size again": ApplyAll,
-- no size change. In combat nothing is done. Return true when a size changed, else false.
-- OWNER RULE: a size from the outside Unlock Mode wins. Before a width is set, our own "match the anchor's width"
-- (U.Matching) is switched off (U.SetMatch(gid, false)) and an extra that follows the main icon row (widthFrom
-- "essential") is switched to "manual" with the setter the options page uses (NS.Set, hints "res" / "cast"),
-- because U.SetSize refuses a width while it is locked. A height has no match on our side. All of it runs under one
-- Track, so one outside resize is one undo step in our own unlock session (widthFrom itself is not part of the
-- undo snapshot: undoing the size does not bring the follow-the-row switch back).
local function SetElementSize(gid, which, v)
    local info = U.SizeInfo(gid)
    if not info then return false end
    local g = Grp(gid)
    local changed = false
    local target
    if info.kind == "extra" then
        target = v
    elseif info.kind == "icons" then
        local s = info.s
        local count = LoadedCount(gid)
        local L = NS.IconLayout(s, count, gid)
        local px = NS.PixelSize(UIParent)
        local col = NS.IconColumns(s)
        local lines, inLine = math.ceil(count / L.per), math.min(L.per, count)
        if which == "w" then
            target = FitIconSize(v, col and lines or inLine, math.floor((s.iconSpacing or 0) + 0.5))
        else
            target = FitIconSize(v, col and inLine or lines, math.floor(L.gapV / px + 0.5))
        end
    else
        if which == "w" then
            target = v
        else
            local _, _, gap = NS.BarMetrics(info.s)
            local n = LoadedCount(gid)
            target = (v - (n - 1) * gap) / n
            -- (T-767) a tall text group's line is two rows high (NS.BarMetrics); s.height is one row
            if info.s.display == "text" and NS.TextTall[info.s] then target = target / 2 end
        end
    end
    if type(target) ~= "number" or target ~= target then return false end
    if which == "w" then
        if g and g.match and g.match.width then
            U.SetMatch(gid, false)
            changed = true
        end
        local rec = U.extra[gid]
        if rec and rec.widthFrom and rec.widthFrom() == "essential" then
            local t, kind = ExtraSizeTable(gid)
            if t then
                NS.Set(t, "widthFrom", "manual", kind == "cast" and "cast" or "res")
                U.live[gid] = nil            -- the lock reads this; the hint's layout would clear it a frame later
                changed = true
            end
        end
    end
    local infoBefore = U.SizeInfo(gid)
    local was = infoBefore and infoBefore[which]
    local set = U.SetSize(gid, which, target)
    if set ~= nil and set ~= was then changed = true end
    return changed
end

local function SetElementAxis(gid, which, v)
    if InCombatLockdown() then return false end
    if v == nil then
        ApplyAll()
        return false
    end
    if type(v) ~= "number" or v ~= v or issecret(v) then return false end
    local ok, res = pcall(Track, SetElementSize, gid, which, v)
    if not ok then NS.Error("element size", res); return false end
    return res == true
end

-- U.ElementInfo(gid) -> nil for an unknown id, else
--   { key = "NCDM_<gid>", label, getFrame() -> frame or nil, getSize() -> w, h, isHidden() -> bool,
--     load() -> point, relTo ("UIParent" or a name / "group:<id>"), relPoint, x, y,
--     save(point, relPoint, x, y), clear(), apply(),
--     setWidth(w), setHeight(h) }   (all but the readers return early in combat; sizes: see above)
function U.ElementInfo(gid)
    local g = Grp(gid)
    if not g then return nil end
    return {
        key = "NCDM_" .. tostring(gid),
        label = g.name or tostring(gid),
        getFrame = function() return Placed(gid) end,
        getSize = function()
            local w, h = U.Extent(gid)
            if type(w) == "number" and type(h) == "number" then return w, h end
            local f = Placed(gid)
            if f then return f:GetSize() end
            return 0, 0
        end,
        isHidden = function() return not Live(gid) end,
        load = function()
            local gr = Grp(gid)
            local p = gr and gr.pos
            if type(p) ~= "table" then return "CENTER", "UIParent", "CENTER", 0, 0 end
            local point = p.point or "CENTER"
            return point, p.relTo or "UIParent", p.relPoint or point, p.x or 0, p.y or 0
        end,
        save = function(point, relPoint, x, y)
            if InCombatLockdown() then return end
            Track(SetPlace, gid, point, relPoint, x, y)
        end,
        clear = function()
            if InCombatLockdown() then return end
            U.ResetPosition(gid)
        end,
        apply = function()
            if InCombatLockdown() then return end
            local rec = U.extra[gid]
            if rec then rec.apply() else NS.Display.ApplyPositions() end
        end,
        setWidth = function(w) return SetElementAxis(gid, "w", w) end,
        setHeight = function(h) return SetElementAxis(gid, "h", h) end,
    }
end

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

----------------------------------------------------------------------------
-- Enter / leave: the state and the calls the rest of the addon makes. The mover
-- window (UI/Unlock.lua) plugs in through U.MoverEnter / MoverClose / MoverRefresh.
----------------------------------------------------------------------------

-- the movers follow the groups (a no-op until the mover window is there)
function U.Refresh()
    local f = U.MoverRefresh
    if f then f() end
end

function U.Enter()
    if InCombatLockdown() then
        NS.Print("groups can't be unlocked in combat.")
        U.SetLocked(true)
        return
    end
    if U.active then
        -- already open (the session and its undo stay): only come back from a pause
        if U.paused then
            if U.Resume then U.Resume() end
        else
            U.Refresh()
        end
        return
    end
    -- (the mover window opens the session: U.MoverEnter sets U.active, the lock and the snapshot)
    -- the mover window comes with the options part: load it if it isn't there yet
    -- (false in combat or when it can't load; one addon: it is always there)
    if not U.MoverEnter then NS.EnsureOptions() end
    local f = U.MoverEnter
    if f then f() end
end

-- A short line under the toolbar (nil: none). Set by the one who wants it and
-- cleared by the same; the normal unlock mode shows none.
function U.SetHint(text)
    U.hint = text
    ToolbarRefresh()
end

-- Whoever needs to know when unlock mode ends (however it ends: Lock & save,
-- Exit, Escape, /ncdm lock, right-click, combat, a profile change, a cog menu
-- entry): U.OnExit(fn) adds fn(wasActive), called at the end of U.Exit.
local exitHooks = {}
function U.OnExit(fn) exitHooks[#exitHooks + 1] = fn end

function U.Exit()
    local was = U.active
    U.active = false
    U.paused = false
    U.SetLocked(true)
    U.selected = nil
    -- the session is over: nothing to undo or cancel any more
    EndSession()
    local close = U.MoverClose                   -- the window, picker, anchor lines and panel go
    if close then close() end
    NS.Display.UpdatePreview()
    NS.Fire("refresh")
    for _, fn in ipairs(exitHooks) do xpcall(fn, geterrorhandler(), was == true) end
end

-- Width matching waits for the end of a fight; a spec change makes the old undo stack and
-- snapshot someone else's. (The pause and the return of the movers: UI/Unlock.lua.)
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
do
    local ok, err = pcall(ev.RegisterUnitEvent, ev, "PLAYER_SPECIALIZATION_CHANGED", "player")
    if not ok then NS.Error("position spec event", err) end
end
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_SPECIALIZATION_CHANGED" then
        if U.active then
            -- stale: CheckSession takes a new snapshot at the next change
            undoStack, nudge, snap = {}, nil, nil
            nudgeGen = nudgeGen + 1
            ToolbarRefresh()
        end
    elseif syncPending then
        syncPending = false
        U.QueueSync()
    end
end)

-- what UI/Unlock.lua takes from here
U.shared = {
    Grp = Grp, Frames = Frames, Placed = Placed, ApplyAll = ApplyAll,
    Capture = Capture, Commit = Commit, CheckSession = CheckSession, FlushNudge = FlushNudge,
    BeginSession = BeginSession, PointXY = PointXY, RectUI = RectUI, EffectiveGroup = EffectiveGroup,
}
