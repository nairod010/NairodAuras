-- DebuffCount: debuff counters. For each enabled entry of the current spec ("counter"): how many enemies carry your debuff, drawn by
-- the game's own aura containers, and one shared count of enemies in combat for the "/N" (T-800, T-804, T-825, T-835).
-- Owner: Tracker (Features/). Load: core, after Render\KickIcon.lua. Design: _scratch\debuff-counters-design.md (T-833).
-- Must not: read an enemy's auras in Lua in combat (GetAuraSlots on an enemy plate errors and the game reports taint), compare,
-- use in arithmetic, join or index a secret value, read a container's size or position (secret), call a protected function,
-- create / configure / show / hide / anchor / park a container in combat (K.Locked: InCombatLockdown() OR our own flag), write
-- saved settings except through NS.Set / NS.Edit.
--
-- The count. Nameplate units are tracked through NAME_PLATE_UNIT_ADDED / REMOVED. The count (K.Count(), one for every counter: the
-- "/N") is the number of tracked units with UnitCanAttack("player", u) == true and UnitAffectingCombat(u) == true (plain on
-- nameplates in combat, probe T-793). A secret answer is not counted. Recounted at most once per 0.2 s (C_Timer, no OnUpdate).
--
-- The chains (one per slot). A slot is the position of an ENABLED entry in the current spec's list (K.List(), K.SlotEntry(slot)).
-- Slot k uses chain k: up to K.Cap() CustomAuraContainers bound to nameplate1.. (SetUnit once), ONE aura group each
-- (maxFrameCount 1) filtered HARMFUL|PLAYER + includeSpellIDs = the entry's ids, named "NairodCDM_DC<chain>_<i>". The game fills
-- each group in combat too, so whether the debuff is on that enemy is never read by us. The game resizes a container to its
-- contents (CustomAuraContainerFlowLayoutMixin:OnLayoutComplete), so the containers are chained, each anchored to the far edge
-- of the one before with one unit taken back (the way Sources\Container\Rows.lua chains the shared icon row): an empty
-- container is kept 1 unit long by the game, one with a mark is Cell + 1, so the chain's far edge moves by K.Cell(slot) per
-- enemy that carries the debuff. K.ChainEnd(slot) is the last container, for the display's digit strip (odometer, T-825).
--   For grow = "UP": top edge of ChainEnd = host BOTTOM + count * K.Cell() + 1 (count 0 -> host BOTTOM + 1); container 1 sits on
--   the host's BOTTOMLEFT at offset 0; the same along the other directions from the host's matching edge.
-- Chain pool: chains are made lazily and staged, ONE container per frame, slot 1 first, after PLAYER_ENTERING_WORLD + a short delay
-- (never at load). The number of chains made = the most enabled entries seen this session. Chains beyond the slots (an entry
-- disabled / removed, another spec) are PARKED: Hide + SetAuraGroupEnabled(false) (Hide drops the dynamic events, alpha 0 would
-- not), and reused later; a slot's uid or id change re-applies the filter to its made containers. Every step re-checks
-- K.Locked(); if it is set the work is owed and PLAYER_REGEN_ENABLED resumes it. In combat only UpdateAllAuras runs (plate added /
-- removed). The cap (K.Cap(), 10 .. 20, NS.db.debuffCounterCap) is changed out of combat: a smaller one parks the containers
-- above it, a larger one builds them.
--
-- Saved data (profile; the keys have defaults below, the entries never do): NS.db.debuffCounters[NS.SpecKey()] = { entry, ... }
-- with entry = { uid "dc<n>", spellIDs {n..}, icon, enabled, iconSize, numberSize, pos, showTotal, font, textAnchor, textX, textY }
-- (the last four, T-842: the number's font name, its place against the icon "TOP" (default) | "BOTTOM" | "LEFT" | "RIGHT" | "CENTER",
-- and an offset of -60..60 px; all optional, see K.TEXT), attach (T-853, optional) = { gid = "<tracked bar/icon group id>" (plain
-- string, 1..24), spell = id }: show the count on that tracked bar/icon instead of an own icon (nil = own icon; no migration; the
-- export carries it; spell need not be in spellIDs, the frame code checks the match) (migrated from the old
-- debuffCount by Core\Data.lua, v16). NS.SpecKey is the spec TAG ("92" = Demonology), never a specID. K.List sanitises what an
-- import carries (plain positive integer ids, sizes clamped to K.SIZES, a valid pos, a unique "dc" uid) and caches it; a missing
-- or duplicate uid is written back out of combat in Refresh (until then the entry carries a provisional "dcx<n>" uid).
-- NS.DEBUFF_COUNT (Sources\Catalog.lua) is only the list of suggestions.
--
-- API (Stylist, options): K.List(tag), K.Entry(uid), K.Add(spellIDs, icon), K.Remove(uid), K.Move(uid, dir), K.SetField(uid, key,
-- value), K.Slots(), K.SlotEntry(slot), K.Attach(slot, host, { size, gap, grow }), K.ChainEnd(slot), K.Cell(slot), K.Count(),
-- K.OnChange(fn), K.OnRefresh(fn), K.Refresh(), K.SetCap(n), K.Cap(), K.Font() / K.SetAllFont(name) (one font for all counters,
-- NS.db.debuffCounterFont; an entry's own font wins), K.TEXT, K.SIZES, K.CAP (the maximum, 20), K.LIMIT (10 entries).
-- Command: /ncdm dc (alias /ncdm doom): state per slot; /ncdm dc build: what the staged build cost.
local _, NS = ...

local K = {}
NS.DebuffCount = K

local G = _G
local issecret = issecretvalue or function() return false end

NS.DEFAULTS.debuffCounters = {}         -- empty map: never default entries (Merge would bring a deleted one back)
NS.DEFAULTS.debuffCounterCap = 20

K.CAP = 20                              -- the most containers a chain can have
K.LIMIT = 10                            -- the most entries of one spec
K.SIZES = { iconSize = { 36, 16, 96 }, numberSize = { 18, 8, 48 } }     -- { default, min, max }
K.skips = {}                            -- reason -> times something was left out (plain counters, shown by /ncdm dc)
local KEY = "ncdm_dc"                   -- the aura group's key in every container
local DEFAULT_CELL = 18

local plates = {}                       -- token -> true, for every plate unit now shown
local nPlates = 0
local count = 0
local listeners = {}
local pendingCount = false
local platesOn = false

local chains = {}                       -- chains[k] = { boxes = { [i] = { box, sig, parked } }, made, cur = { size, gap, grow }, host }
local slotList = {}                     -- the enabled entries of the current spec, in order (rebuilt by Refresh)
local booted = false                    -- PLAYER_ENTERING_WORLD + a short delay passed
local inFight = false                   -- PLAYER_REGEN_DISABLED .. PLAYER_REGEN_ENABLED (InCombatLockdown can lag a frame)
local owed = false                      -- something waits for the end of combat
local stepQueued = false
local bs = { n = 0, ms = 0, max = 0, kb = 0, steps = 0 }     -- staged build statistics (/ncdm dc build)

local function Skip(reason) K.skips[reason] = (K.skips[reason] or 0) + 1 end

local function Num(v) return type(v) == "number" and not issecret(v) and v == v and v or nil end

local function Safe(what, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then NS.Error("debuff count " .. what, err) end
    return ok
end

-- true while nothing of ours may create, configure, show, hide, anchor or park a container
function K.Locked() return inFight or InCombatLockdown() end
local Locked = K.Locked

-- the token's index when it is a plain "nameplateN" string
local function PlateIndex(unit)
    if type(unit) ~= "string" or issecret(unit) then return nil end
    return tonumber(unit:match("^nameplate(%d+)$"))
end

----------------------------------------------------------------------------
-- The cap
----------------------------------------------------------------------------

function K.Cap()
    local v = NS.db and Num(NS.db.debuffCounterCap)
    if not v then return K.CAP end
    return math.max(10, math.min(K.CAP, math.floor(v)))
end

----------------------------------------------------------------------------
-- The count
----------------------------------------------------------------------------

local function Plain(ok, v)
    if not ok or issecret(v) then Skip("secret") return false end
    return v == true
end

local function Recount()
    pendingCount = false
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
    if pendingCount then return end
    pendingCount = true
    C_Timer.After(0.2, Recount)
end

function K.Count() return count end

function K.OnChange(fn)
    if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

-- (T-838) fn() with no arguments, called out of combat only: at the end of every completed Refresh (slots / entries / assignments
-- changed) and when the staged build finishes a chain (a slot's container number K.Cap() was just made, so K.ChainEnd(slot) is
-- no longer nil). In combat nothing is called: an owed Refresh calls them after PLAYER_REGEN_ENABLED. Separate from K.OnChange.
local refreshListeners = {}

function K.OnRefresh(fn)
    if type(fn) == "function" then refreshListeners[#refreshListeners + 1] = fn end
end

local function FireRefresh()
    if Locked() then return end
    for _, fn in ipairs(refreshListeners) do Safe("refresh listener", fn) end
end

----------------------------------------------------------------------------
-- The saved list: sanitised reads, cached
----------------------------------------------------------------------------

local EMPTY = {}
local gen = 0                           -- bumped by every write of ours and by a profile / settings change
local caches = {}                       -- key -> { raw, gen, list, slots, needFix }

local function Dirty() gen = gen + 1 end

local function CleanID(v)
    v = Num(v)
    if v and v > 0 and v == math.floor(v) then return v end
end

local function Clamp(key, v)
    v = Num(v)
    if not v then return nil end
    local s = K.SIZES[key]
    return math.max(s[2], math.min(s[3], v))
end

-- the number's text (T-842): font = a media font name (nil = the addon's default font), textAnchor = where it sits against the icon,
-- textX / textY = an offset in whole pixels. Every field is optional: nil means the default, so nothing is migrated.
K.TEXT = { anchors = { "TOP", "BOTTOM", "LEFT", "RIGHT", "CENTER" }, defaultAnchor = "TOP", offset = { 0, -60, 60 } }
local ANCHOR = {}
for _, a in ipairs(K.TEXT.anchors) do ANCHOR[a] = true end

local function CleanFont(v)
    if type(v) == "string" and not issecret(v) and #v >= 1 and #v <= 64 then return v end
end

local function CleanAnchor(v)
    if type(v) == "string" and not issecret(v) and ANCHOR[v] then return v end
end

local function CleanOffset(v)
    v = Num(v)
    if not v then return nil end
    return math.max(K.TEXT.offset[2], math.min(K.TEXT.offset[3], math.floor(v + 0.5)))
end

local function CleanPos(pos)
    if type(pos) ~= "table" or issecret(pos) then return nil end
    if type(pos.point) ~= "string" or issecret(pos.point) or not (Num(pos.x) and Num(pos.y)) then return nil end
    if pos.relPoint ~= nil and (type(pos.relPoint) ~= "string" or issecret(pos.relPoint)) then return nil end
    if pos.relTo ~= nil and (type(pos.relTo) ~= "string" or issecret(pos.relTo)) then return nil end
    return pos
end

-- attach (T-853): { gid = "<tracked bar/icon group id>", spell = <plain spell id> } or nil. A FRESH table is returned, never the
-- input; spell need not be one of the entry's spellIDs (the frame code checks the match).
local function CleanAttach(a)
    if type(a) ~= "table" or issecret(a) then return nil end
    local gid, spell = a.gid, CleanID(a.spell)
    if type(gid) ~= "string" or issecret(gid) or #gid < 1 or #gid > 24 or not spell then return nil end
    return { gid = gid, spell = spell }
end

local function ValidUID(uid, used)
    return type(uid) == "string" and not issecret(uid) and #uid <= 24 and uid:sub(1, 2) == "dc" and not used[uid]
end

-- one saved entry -> a sanitised copy (nil when it is unusable); entry.raw is the saved table (for the writes only)
local function Sanitise(raw, used, idx)
    if type(raw) ~= "table" or issecret(raw) then return nil end
    local ids, seen = {}, {}
    if type(raw.spellIDs) == "table" and not issecret(raw.spellIDs) then
        for _, v in ipairs(raw.spellIDs) do
            local id = CleanID(v)
            if id and not seen[id] and #ids < 20 then seen[id] = true; ids[#ids + 1] = id end
        end
    end
    if #ids == 0 then return nil end
    local e = { spellIDs = ids, raw = raw, enabled = raw.enabled ~= false }
    e.icon = CleanID(raw.icon)
    e.iconSize = Clamp("iconSize", raw.iconSize)
    e.numberSize = Clamp("numberSize", raw.numberSize)
    e.pos = CleanPos(raw.pos)
    if raw.showTotal == true or raw.showTotal == false then e.showTotal = raw.showTotal end
    e.font, e.textAnchor, e.textX, e.textY = CleanFont(raw.font), CleanAnchor(raw.textAnchor), CleanOffset(raw.textX),
        CleanOffset(raw.textY)
    e.attach = CleanAttach(raw.attach)
    if ValidUID(raw.uid, used) then
        e.uid = raw.uid
    else
        e.uid = "dcx" .. idx            -- provisional: replaced by a real one out of combat (FixUIDs)
        e.needFix = true
    end
    used[e.uid] = true
    return e
end

local function RawList(key)
    local m = NS.db and NS.db.debuffCounters
    if type(m) ~= "table" or issecret(m) then return nil end
    local l = m[key]
    if type(l) == "table" and not issecret(l) then return l end
    return nil
end

local function Resolve(tag)
    if not NS.db or not NS.SpecReady() then return nil end
    local key = NS.SpecKey(tag)
    local raw = RawList(key)
    local c = caches[key]
    if c and c.raw == raw and c.gen == gen then return c end
    c = { raw = raw, gen = gen, list = {}, slots = {}, needFix = false }
    if raw then
        local used = {}
        for i, r in ipairs(raw) do
            if #c.list >= K.LIMIT then break end
            local e = Sanitise(r, used, i)
            if e then
                c.list[#c.list + 1] = e
                if e.needFix then c.needFix = true end
                if e.enabled then c.slots[#c.slots + 1] = e end
            end
        end
    end
    caches[key] = c
    return c
end

-- the sanitised list of a spec (tag nil = the current one); EMPTY while the spec is not ready. READ ONLY.
function K.List(tag)
    local c = Resolve(tag)
    return c and c.list or EMPTY
end

function K.Entry(uid)
    if type(uid) ~= "string" then return nil end
    for _, e in ipairs(K.List()) do
        if e.uid == uid then return e end
    end
    return nil
end

-- a missing or duplicate uid gets a real one (the unlock id depends on it); out of combat only
local function FixUIDs()
    local c = Resolve()
    if not (c and c.needFix and c.raw) then return end
    NS.Edit(c.raw, function(list)
        local used = {}
        for _, r in ipairs(list) do
            if type(r) == "table" then
                if ValidUID(r.uid, used) then
                    used[r.uid] = true
                elseif NS.NewCounterUID then
                    r.uid = NS.NewCounterUID(NS.db)
                    used[r.uid] = true
                end
            end
        end
    end, "none")
    Dirty()
end

----------------------------------------------------------------------------
-- The geometry of a chain
----------------------------------------------------------------------------

-- how a container hangs from the one before: the flow anchor corner and growth, the corner / far edge / one unit taken back, and
-- whether the cell runs along the width or the height. The cell is size + gap + 1 along the chain (the +1 is what the game keeps
-- an empty container, taken back by the offset), size across it.
local GROW = {
    RIGHT = { corner = "TOPLEFT", far = "TOPRIGHT", dx = -1, dy = 0, h = "Right", v = "Down", along = "w" },
    LEFT = { corner = "TOPRIGHT", far = "TOPLEFT", dx = 1, dy = 0, h = "Left", v = "Down", along = "w" },
    DOWN = { corner = "TOPLEFT", far = "BOTTOMLEFT", dx = 0, dy = 1, h = "Right", v = "Down", along = "h" },
    UP = { corner = "BOTTOMLEFT", far = "TOPLEFT", dx = 0, dy = -1, h = "Right", v = "Up", along = "h" },
}

local function NewChain()
    return { boxes = {}, made = 0, cur = { size = 16, gap = 2, grow = "UP" } }
end

local function Chain(k)
    local ch = chains[k]
    if not ch then
        ch = NewChain()
        chains[k] = ch
    end
    return ch
end

local function LayoutOptions(cur)
    local w, h = cur.size, cur.size
    if GROW[cur.grow].along == "w" then w = w + cur.gap + 1 else h = h + cur.gap + 1 end
    return {
        forceNewLine = false, lineSpacing = 0, groupLineSpacing = 0, groupSpacing = 0, elementSpacing = 0,
        elementWidth = w, elementHeight = h, layoutIndex = 1,
    }, w
end

-- the container's own flow settings (the calls Sources\Container\Buttons.lua ApplyFlow makes); out of combat
local function FlowSetup(box, cur)
    local g = GROW[cur.grow]
    local Dir, Axis = AnchorUtil.FlowDirection, AnchorUtil.FlowLayoutAxis
    if Axis and box.SetFlowLayoutAxis then box:SetFlowLayoutAxis(Axis.Horizontal) end
    box:SetFlowLayoutAnchorPoint(g.corner)
    box:SetFlowLayoutGrowthDirection(Dir[g.h], Dir[g.v])
    local _, w = LayoutOptions(cur)
    box:SetFlowLayoutMaximumLineSize(w + 1)
end

local function Filters(entry)
    local set = {}
    for _, id in ipairs(entry.spellIDs) do set[id] = true end
    return "HARMFUL|PLAYER", { includeSpellIDs = set, isFromPlayerOrPlayerPet = true }
end

local function Sig(entry) return entry.uid .. ":" .. table.concat(entry.spellIDs, ",") end

local function InitButton(button, ch)
    if button.EnableMouse then button:EnableMouse(false) end
    button:SetSize(ch.cur.size, ch.cur.size)
    local tex = button:CreateTexture(nil, "ARTWORK")
    tex:SetAllPoints()
    button:SetIcon(tex)
end

-- anchors one container: the first to the host's corner, the others to the far edge of the one before (a container is only
-- anchored to another once it has its group, as Apply.lua does)
local function PlaceBox(ch, i)
    local b = ch.boxes[i]
    if not b or not ch.host then return end
    local g = GROW[ch.cur.grow]
    b.box:ClearAllPoints()
    local prev = ch.boxes[i - 1]
    if i > 1 and prev then
        b.box:SetPoint(g.corner, prev.box, g.far, g.dx, g.dy)
    else
        b.box:SetPoint(g.corner, ch.host, g.corner, 0, 0)
    end
end

local function Park(b, on)
    if b.parked == on then return end
    b.parked = on
    Safe("park", function()
        pcall(b.box.SetAuraGroupEnabled, b.box, KEY, not on)
        if on then b.box:Hide() else b.box:Show() end
    end)
end

-- flow, cell and anchors of every container of a chain for its `cur`; out of combat
local function LayoutChain(ch)
    if not ch.host then return end
    local lo = LayoutOptions(ch.cur)
    for i = 1, ch.made do
        local b = ch.boxes[i]
        if b then
            Safe("layout", function()
                FlowSetup(b.box, ch.cur)
                b.box:SetAuraGroupLayout(KEY, lo)
                -- a button already made takes the new size (a later one gets it in InitButton)
                local okC, n = pcall(b.box.GetAuraGroupFrameCount, b.box, KEY)
                if okC and type(n) == "number" then
                    for j = 1, n do
                        local okB, button = pcall(b.box.GetAuraGroupFrame, b.box, KEY, j)
                        if okB and button then button:SetSize(ch.cur.size, ch.cur.size) end
                    end
                end
                PlaceBox(ch, i)
            end)
        end
    end
end

local function MakeBox(k, i, entry)
    local ch = Chain(k)
    local box = CreateFrame("AuraContainer", "NairodCDM_DC" .. k .. "_" .. i, ch.host or UIParent, "CustomAuraContainerTemplate")
    if type(box.AddAuraGroup) ~= "function" then error("no AddAuraGroup on the container") end
    box:SetUnit("nameplate" .. i)
    pcall(box.EnableMouse, box, false)
    FlowSetup(box, ch.cur)
    local filter, cand = Filters(entry)
    box:AddAuraGroup(KEY, filter, {
        maxFrameCount = 1,
        candidateFilters = cand,
        initializeFrame = function(button) InitButton(button, ch) end,
        layout = (LayoutOptions(ch.cur)),
    })
    ch.boxes[i] = { box = box, sig = Sig(entry), parked = false }
    ch.made = i
    PlaceBox(ch, i)
    -- a container with nothing to hang from, or one above the cap, waits parked
    if not ch.host or i > K.Cap() then Park(ch.boxes[i], true) end
end

----------------------------------------------------------------------------
-- The chain API
----------------------------------------------------------------------------

function K.Slots() return #slotList end

function K.SlotEntry(slot) return slotList[slot] end

function K.Cell(slot)
    local ch = chains[slot]
    if not ch then return DEFAULT_CELL end
    return ch.cur.size + ch.cur.gap
end

-- The LAST container of a slot's chain (container number K.Cap()), a plain frame reference; nil until the slot is active, its
-- chain is attached and every container up to the cap is made. Its far edge moves by one K.Cell(slot) per enemy that carries
-- the debuff, with no read by us. Geometry for grow = "UP": top edge of ChainEnd = host BOTTOM + count * K.Cell() + 1
-- (count 0 -> host BOTTOM + 1): container 1 sits on the host's BOTTOMLEFT at offset 0, an empty container is 1 unit long, one
-- with a mark Cell + 1, and each link takes 1 unit back. Never read its size or position: they are secret.
function K.ChainEnd(slot)
    local ch = chains[slot]
    local cap = K.Cap()
    if not ch or slot > #slotList or not ch.host or ch.made < cap then return nil end
    local b = ch.boxes[cap]
    if not b or b.parked then return nil end
    return b.box
end

-- Attach(slot, host, { size, gap, grow }): parents the slot's containers to host (a plain frame), anchors the first one to its
-- matching corner and chains the rest; calling it again re-applies. Out of combat only: false when it could not be done now.
function K.Attach(slot, host, opts)
    if Locked() then Skip("attach in combat") return false end
    if type(slot) ~= "number" or slot < 1 or slot > #slotList or type(host) ~= "table" then return false end
    local ch = Chain(slot)
    local o = type(opts) == "table" and opts or {}
    ch.cur.size = Num(o.size) or ch.cur.size
    ch.cur.gap = Num(o.gap) or ch.cur.gap
    if GROW[o.grow] then ch.cur.grow = o.grow end
    ch.host = host
    for _, b in pairs(ch.boxes) do Safe("attach", b.box.SetParent, b.box, host) end
    LayoutChain(ch)
    local cap = K.Cap()
    for i = 1, ch.made do
        local b = ch.boxes[i]
        if b then
            Park(b, i > cap)
            if not b.parked then pcall(b.box.UpdateAllAuras, b.box) end
        end
    end
    return true
end

----------------------------------------------------------------------------
-- Assign the slots to the chains, park the rest, stage the build
----------------------------------------------------------------------------

-- the next container to make: slot order, then plate order; nil when everything is made
local function NextMissing()
    local cap = K.Cap()
    for k = 1, #slotList do
        local ch = chains[k]
        if (ch and ch.made or 0) < cap then return k, (ch and ch.made or 0) + 1 end
    end
    return nil
end

local QueueStep

local function Step()
    stepQueued = false
    if not booted then return end
    if Locked() then owed = true return end
    local k, i = NextMissing()
    if not k then return end
    local ready = NS.Containers and NS.Containers.Ready and NS.Containers.Ready()
    if not ready then Skip("no container") return end
    local t0, kb0 = G.debugprofilestop(), G.collectgarbage("count")
    local ok, err = pcall(MakeBox, k, i, slotList[k])
    local ms = G.debugprofilestop() - t0
    bs.n, bs.ms, bs.steps = bs.n + (ok and 1 or 0), bs.ms + ms, bs.steps + 1
    if ms > bs.max then bs.max = ms end
    bs.kb = bs.kb + math.max(0, G.collectgarbage("count") - kb0)
    if not ok then
        if NS.Containers.Refused and NS.Containers.Refused(err) then Skip("refused") else NS.Error("debuff count box", err) end
        return              -- the next Refresh tries again
    end
    local b = chains[k].boxes[i]
    if b and not b.parked then pcall(b.box.UpdateAllAuras, b.box) end
    if i >= K.Cap() then FireRefresh() end      -- the chain of this slot is complete: ChainEnd(k) can be non-nil now
    QueueStep()
end

QueueStep = function()
    if stepQueued then return end
    stepQueued = true
    C_Timer.After(0, Step)            -- one container per frame
end

-- give each active slot's made containers its entry, park the chains and containers nobody uses; out of combat only
local function Assign()
    local cap = K.Cap()
    for k, ch in pairs(chains) do
        local entry = slotList[k]
        for i = 1, ch.made do
            local b = ch.boxes[i]
            if b then
                local want = entry ~= nil and ch.host ~= nil and i <= cap
                if want then
                    local sig = Sig(entry)
                    if b.sig ~= sig then
                        local filter, cand = Filters(entry)
                        local ok = Safe("filter", function()
                            b.box:SetAuraGroupFilterString(KEY, filter)
                            b.box:SetAuraGroupCandidateFilters(KEY, cand)
                        end)
                        if ok then b.sig = sig end
                    end
                end
                Park(b, not want)
            end
        end
    end
end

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
    for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UNIT_FLAGS", "UNIT_THREAT_LIST_UPDATE" }) do
        pcall(on and ev.RegisterEvent or ev.UnregisterEvent, ev, e)
    end
    if on then Scan() else plates, nPlates = {}, 0 end
end

-- the current spec's list, the plate events, the assignments and the staged build; out of combat (in combat it is owed)
local function Refresh()
    if not NS.db or not NS.SpecReady() then return end
    if Locked() then owed = true return end
    owed = false
    FixUIDs()
    local c = Resolve()
    slotList = c and c.slots or {}
    local on = booted and #slotList > 0
    SetPlateEvents(on)
    if booted then
        Assign()
        if NextMissing() then QueueStep() end
    end
    if on then
        for k = 1, #slotList do
            local ch = chains[k]
            if ch then
                for _, b in pairs(ch.boxes) do
                    if not b.parked then pcall(b.box.UpdateAllAuras, b.box) end
                end
            end
        end
        Request()
    elseif count ~= 0 then
        count = 0
        for _, fn in ipairs(listeners) do Safe("listener", fn, 0) end
    end
    FireRefresh()
end

function K.Refresh() Refresh() end

function K.SetCap(n)
    n = Num(n)
    if not n or not NS.db then return false end
    n = math.max(10, math.min(K.CAP, math.floor(n)))
    NS.Set(NS.db, "debuffCounterCap", n, "none")
    Dirty()
    Refresh()
    return true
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
        -- the only thing done in combat: the game refreshes the container of that plate's token, for every active chain
        local any = false
        for k = 1, #slotList do
            local ch = chains[k]
            local b = ch and ch.boxes[i]
            if b and not b.parked then
                any = true
                pcall(b.box.UpdateAllAuras, b.box)
            end
        end
        if not any and i > K.Cap() then Skip("nocontainer") end
        Request()
    elseif event == "UNIT_FLAGS" or event == "UNIT_THREAT_LIST_UPDATE" then
        if type(unit) == "string" and not issecret(unit) and plates[unit] then Request() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        inFight = true
        Request()
    elseif event == "PLAYER_REGEN_ENABLED" then
        inFight = false
        if owed then Refresh() else Request() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- never at load: the containers wait a moment after the world is up
        C_Timer.After(1.5, function()
            booted = true
            Refresh()
        end)
    else
        -- PLAYER_SPECIALIZATION_CHANGED, PLAYER_TALENT_UPDATE
        Dirty()
        Refresh()
    end
end)
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_TALENT_UPDATE",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
    pcall(ev.RegisterEvent, ev, e)
end
-- an import or a profile switch replaces the saved lists; every settings flush may have edited them
NS.On("profileChanged", function() Dirty(); Refresh() end)
NS.On("settingsChanged", function() Dirty() end)

----------------------------------------------------------------------------
-- Writes (all through NS.Edit / NS.Set, then a refresh)
----------------------------------------------------------------------------

-- adds a counter for the current spec: the uid, or nil + a reason
function K.Add(spellIDs, icon)
    if not NS.db then return nil, "not ready" end
    if not NS.SpecReady() then return nil, "spec not ready" end
    if not NS.NewCounterUID then return nil, "no uid allocator" end
    local ids, seen = {}, {}
    if type(spellIDs) == "table" and not issecret(spellIDs) then
        for _, v in ipairs(spellIDs) do
            local id = CleanID(v)
            if id and not seen[id] and #ids < 20 then seen[id] = true; ids[#ids + 1] = id end
        end
    end
    if #ids == 0 then return nil, "no valid spell id" end
    if #K.List() >= K.LIMIT then return nil, "limit" end
    local key = NS.SpecKey()
    local uid
    local ok = NS.Edit(NS.db, function(d)
        if type(d.debuffCounters) ~= "table" then d.debuffCounters = {} end
        local list = d.debuffCounters[key]
        if type(list) ~= "table" then list = {}; d.debuffCounters[key] = list end
        uid = NS.NewCounterUID(d)
        list[#list + 1] = { uid = uid, spellIDs = ids, icon = CleanID(icon), enabled = true }
    end, "none")
    if not ok then return nil, "write failed" end
    Dirty()
    Refresh()
    return uid
end

local function RawIndex(entry)
    local c = Resolve()
    if not (c and c.raw) then return nil end
    for i, r in ipairs(c.raw) do
        if r == entry.raw then return i, c.raw end
    end
    return nil
end

function K.Remove(uid)
    local e = K.Entry(uid)
    if not e then return false end
    local i, list = RawIndex(e)
    if not i then return false end
    NS.Edit(list, function(l) table.remove(l, i) end, "none")
    Dirty()
    Refresh()
    return true
end

-- dir: -1 / "up" (earlier) or 1 / "down" (later)
function K.Move(uid, dir)
    if dir == "up" then dir = -1 elseif dir == "down" then dir = 1 end
    if dir ~= -1 and dir ~= 1 then return false end
    local e = K.Entry(uid)
    if not e then return false end
    local i, list = RawIndex(e)
    if not i or not list or not list[i + dir] then return false end
    NS.Edit(list, function(l) l[i], l[i + dir] = l[i + dir], l[i] end, "none")
    Dirty()
    Refresh()
    return true
end

-- The path of a change that is only about how a counter looks (T-846 fix): slotList holds sanitised COPIES made by the last
-- Refresh, and the frames read them through K.SlotEntry, so it must be swapped for the fresh ones (the cache was marked dirty
-- by the write) before the listeners run. It is only swapped when the slots are the same entries in the same order, which a
-- looks key cannot change; anything else goes through a full Refresh. No chain, filter, assignment or UpdateAllAuras here.
-- In combat nothing happens now: owed, and the REGEN_ENABLED Refresh swaps and tells the frames.
local function LightRefresh()
    if Locked() then owed = true return end
    local c = Resolve()
    local fresh = c and c.slots
    if not fresh or #fresh ~= #slotList then Refresh() return end
    for i = 1, #fresh do
        if fresh[i].uid ~= slotList[i].uid then Refresh() return end
    end
    slotList = fresh
    FireRefresh()
end

local FIELDS = { enabled = true, iconSize = true, numberSize = true, pos = true, icon = true,
    font = true, textAnchor = true, textX = true, textY = true, attach = true }

-- keys that change only how a frame LOOKS or where it stands: no chain, no assignment, no filter depends on them, so they skip
-- Refresh (FixUIDs / Assign / UpdateAllAuras / recount) and only tell the frames (K.OnRefresh listeners) to re-sync. The sizes
-- stay on the full path: the cell (and so the chain's anchors) depends on numberSize, the frames re-attach on that signal.
local LOOKS = { font = true, textAnchor = true, textX = true, textY = true, pos = true, icon = true, attach = true }

-- key: enabled | iconSize | numberSize | pos | icon | font | textAnchor | textX | textY | attach; a nil value resets the field to
-- its default. attach takes a KEYED table { gid = "<id>", spell = <id> } (not an array); a fresh copy is stored.
function K.SetField(uid, key, value)
    if not FIELDS[key] then return false, "bad key" end
    local e = K.Entry(uid)
    if not e then return false, "no entry" end
    local v
    if key == "enabled" then
        if type(value) ~= "boolean" then return false, "bad value" end
        v = value
    elseif key == "iconSize" or key == "numberSize" then
        if value ~= nil then
            v = Clamp(key, value)
            if not v then return false, "bad value" end
        end
    elseif key == "pos" then
        if value ~= nil then
            v = CleanPos(value)
            if not v then return false, "bad value" end
        end
    elseif key == "font" then
        if value ~= nil then
            v = CleanFont(value)
            if not v then return false, "bad value" end
        end
    elseif key == "textAnchor" then
        if value ~= nil then
            v = CleanAnchor(value)
            if not v then return false, "bad value" end
        end
    elseif key == "attach" then
        if value ~= nil then
            v = CleanAttach(value)
            if not v then return false, "bad value" end
        end
    elseif key == "textX" or key == "textY" then
        if value ~= nil then
            v = CleanOffset(value)
            if not v then return false, "bad value" end
        end
    else
        if value ~= nil then
            v = CleanID(value)
            if not v then return false, "bad value" end
        end
    end
    local ok, why = NS.Set(e.raw, key, v, "none")
    if not ok then return false, why end
    Dirty()
    if LOOKS[key] then
        LightRefresh()
    else
        Refresh()
    end
    return true
end

-- One font for every counter (T-846): NS.db.debuffCounterFont, a media font name or nil = the addon's default font. A counter's
-- own entry.font wins; the frames use `entry.font or K.Font()`. No default is registered: nil cannot be one, a profile
-- copy / export / import carries the whole profile table (unknown keys included) and a reset simply drops the key.
function K.Font()
    return NS.db and CleanFont(NS.db.debuffCounterFont) or nil
end

-- name = a font name, or nil to go back to the default; true, or false + a reason
function K.SetAllFont(name)
    if not NS.db then return false, "not ready" end
    local v
    if name ~= nil then
        v = CleanFont(name)
        if not v then return false, "bad value" end
    end
    local ok, why = NS.Set(NS.db, "debuffCounterFont", v, "none")
    if not ok then return false, why end
    LightRefresh()
    return true
end

----------------------------------------------------------------------------
-- /ncdm dc  (alias /ncdm doom), /ncdm dc build
----------------------------------------------------------------------------

-- the display's own state for a slot (Render, loaded after this file: read now, at command time); a plain string or nil
local function DisplayState(slot)
    local F = NS.DebuffCounterFrames
    local st
    if type(F) == "table" and type(F.State) == "function" then
        local ok, v = pcall(F.State, slot)
        if ok then st = v end
    elseif slot == 1 and NS.DoomFrame then
        st = NS.DoomFrame.state
    end
    if type(st) == "string" and not issecret(st) then return st end
    return nil
end

function K.Command(arg)
    if arg == "build" then
        NS.Print(("dc build: containers %d, %.1f ms total, %.1f ms max step, %.0f KB (%d steps, built %s)"):format(
            bs.n, bs.ms, bs.max, bs.kb, bs.steps, booted and "since the login" or "not started"))
        return
    end
    local made = 0
    for _, ch in pairs(chains) do made = made + ch.made end
    NS.Print(("debuff counters: spec %s, %d entries, %d slots, cap %d, enemies in combat %d, plates seen %d, containers %d"):format(
        tostring(NS.SpecKey()), #K.List(), #slotList, K.Cap(), count, nPlates, made))
    NS.Print(("dc state: booted %s, locked %s, owed %s, plate events %s"):format(tostring(booted), tostring(Locked()),
        tostring(owed), tostring(platesOn)))
    local slotOf = {}
    for k, e in ipairs(slotList) do slotOf[e.uid] = k end
    for _, e in ipairs(K.List()) do
        local k = slotOf[e.uid]
        local line = ("  %s: ids %s, %s"):format(e.uid, table.concat(e.spellIDs, ","), e.enabled and "enabled" or "disabled")
        if k then
            local ch = chains[k]
            line = line .. (", slot %d, chain %d/%d%s, cell %d, end %s, display %s"):format(k, ch and ch.made or 0, K.Cap(),
                (ch and ch.host) and " attached" or " not attached", K.Cell(k), K.ChainEnd(k) and "yes" or "no",
                DisplayState(k) or "n/a")
        end
        NS.Print(line)
    end
    local parts = {}
    for reason, n in pairs(K.skips) do parts[#parts + 1] = reason .. " " .. n end
    table.sort(parts)
    NS.Print("dc skips: " .. (#parts > 0 and table.concat(parts, ", ") or "none"))
end

local prev = SlashCmdList.NAIRODCDM
if type(prev) == "function" then
    rawset(SlashCmdList, "NAIRODCDM", function(msg)
        local m = (msg or ""):lower():match("^%s*(.-)%s*$")
        local cmd, arg = m:match("^(%a+)%s*(.-)$")
        if cmd == "dc" or cmd == "doom" then
            K.Command(arg)
        else
            prev(msg)
        end
    end)
end
