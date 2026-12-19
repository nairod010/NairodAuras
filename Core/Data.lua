-- Data: specs, their groups and bars, and bars shared by every spec.
-- Owner: Responsive Rita (Core). Load: core, after Core/Core.lua.
-- Must not: touch Blizzard frames or call protected API; read talent or stack data in combat (those reads wait or keep the last answer).
--
-- NairodCDMDB layout:
--   groups[gid]            = { name, pos, style }   (each group belongs to one spec)
--   specs[tag]             = { bars = {...}, groupOrder = { gid, ... } }
--                            tag = class * 10 + spec index, as a string
--   classes[classID]       = { bars = { shared bar, ... } }
--   template               = the 0.4-0.7 groups, cloned for each spec on first use
--
-- A bar shared by every spec ("all specs") lives once in classes[classID].bars
-- with a uid; each spec's list holds a small link { ref = uid, group = gid }.
-- Links are given a metatable so the rest of the addon reads and writes them
-- like a normal bar: the group stays on the link (it's per spec), everything
-- else goes to the shared bar.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Core.lua") end    -- (T-505) per-file load marks: each names the file before

local function db() return NS.db end

-- (cooldown text, T-754) the "text" display's own style keys, filled into NS.DEFAULTS.style here (Core.lua has no room
-- left). Merge (Prepare / NS.DataInit / NewGroup) then fills them into every group's style; only display "text" reads them.
-- textAlign "LEFT"|"CENTER"|"RIGHT"; textOrder "NAME_TIME"|"TIME_NAME"; textReady: keep a line while ready;
-- textWithin: show a line only in its last N seconds (0 = the whole cooldown).
do
    local TEXT_STYLE = { textAlign = "LEFT", textOrder = "NAME_TIME", textReady = false,
        textNameColor = { 1, 1, 1, 1 }, textTimeColor = { 1, 0.82, 0, 1 }, textWithin = 0,
        textCustom = "", textCustomColor = { 1, 1, 1, 1 },
        textOverflow = "BELOW" }
    local ds = NS.DEFAULTS and NS.DEFAULTS.style
    if ds then
        for k, v in pairs(TEXT_STYLE) do
            if ds[k] == nil then ds[k] = v end
        end
    end
end

-- (cooldown text) a text group shows cooldowns and items only (auras need the game's bar / icon container in combat).
-- The one rule for "does this group's kind show this entry": the load rule (Render/BarsBuild.lua o.loaded and
-- D.LoadChanged), the guide's AnyVisibleGroup and the options notes all ask it. Settings only.
local TEXT_SOURCES = { cooldown = true, item = true }
function NS.KindTakes(gid, cfg)
    local g = gid and db().groups[gid]
    return not (g and g.style and g.style.display == "text") or (cfg ~= nil and TEXT_SOURCES[cfg.source] == true)
end

----------------------------------------------------------------------------
-- Specs
----------------------------------------------------------------------------

-- class * 10 + spec, like the Cooldown Manager's own layout keys
function NS.SpecTag()
    local classID = select(3, UnitClass("player"))
    local SI = C_SpecializationInfo
    local spec = SI and SI.GetSpecialization and SI.GetSpecialization()
    if spec == nil and GetSpecialization then spec = GetSpecialization() end
    if type(classID) ~= "number" then return "none" end
    if type(spec) ~= "number" then spec = 0 end
    return classID * 10 + spec
end

-- false while the game hasn't told us the spec yet (early in the login)
function NS.SpecReady()
    local tag = NS.SpecTag()
    return type(tag) == "number" and tag % 10 ~= 0
end

-- (T-492) Is the game's spec data initialized? Blizzard's own spec frame reads nothing before it
-- (Blizzard_ClassSpecializationsFrame.lua, UpdateSpecFrame / UpdateSpecContents: C_SpecializationInfo.IsInitialized).
-- At a login's ADDON_LOADED it is not yet, and GetSpecialization may then answer a spec index that is not the
-- character's (a non-zero one, so SpecReady passes). A client without the function counts as initialized.
function NS.SpecInitialized()
    local SI = C_SpecializationInfo
    if not (SI and SI.IsInitialized) then return true end
    local ok, v = pcall(SI.IsInitialized)
    if not ok or (issecretvalue and issecretvalue(v)) then return true end
    return v ~= false
end

local function Key(tag)
    if tag == nil then tag = NS.SpecTag() end
    return tostring(tag)
end
NS.SpecKey = Key

-- (T-514) The spec key (NS.SpecKey) of this character's last build that ran with the game's spec data
-- initialized, kept per character in the account table (NS.acct.lastSpec[charKey]: never in a profile, which
-- characters share). Only a guess for the next login's pre-make (D.PreMake); nothing reads it as the truth.
function NS.LastSpec()
    local a = NS.acct
    local t = type(a) == "table" and a.lastSpec
    local k = type(t) == "table" and NS.charKey and t[NS.charKey]
    return type(k) == "string" and k or nil
end

-- a plain string write into the saved table, out of combat only (a build in combat saves at the next one)
function NS.SaveLastSpec(key)
    -- (T-550) the session's own note first, in combat too (Core.lua's logout sweep keeps this spec's list live)
    if NS.NoteSpecPlayed then NS.NoteSpecPlayed(key) end
    if InCombatLockdown() or type(key) ~= "string" then return end
    local a = NS.acct
    if type(a) ~= "table" or type(a.lastSpec) ~= "table" or not NS.charKey then return end
    if a.lastSpec[NS.charKey] ~= key then a.lastSpec[NS.charKey] = key end
end

-- (T-522) The screen scale this character's last initialized build ran under: UIParent's effective scale and the
-- game's pixel factor (NS.acct.lastScale[charKey] = { ui = , k = }, account level like lastSpec). The game may apply
-- the UI scale after ADDON_LOADED; the pre-style (Render/Bars.lua D.PreMake) measures its pixels with this guess
-- instead (NS.SetPredictedScale), so it gives the very numbers the build will. Only a guess: the look key of the
-- build and D.PreStyleRefresh catch a wrong one.
function NS.PixelFactor()
    local k = PixelUtil and PixelUtil.GetPixelToUIUnitFactor and PixelUtil.GetPixelToUIUnitFactor() or 1
    return k
end

local function PlainPositive(v)
    return type(v) == "number" and not (issecretvalue and issecretvalue(v)) and v > 0 and v == v and v < math.huge
end

function NS.LastScale()
    local a = NS.acct
    local t = type(a) == "table" and a.lastScale
    local e = type(t) == "table" and NS.charKey and t[NS.charKey]
    if type(e) == "table" and PlainPositive(e.ui) and PlainPositive(e.k) then return e.ui, e.k end
    return nil
end

-- plain numbers into the saved table, out of combat only (a build in combat saves at the next one).
-- Returns the saved ui scale (a plain number) when it stored it, else nil.
-- (T-566) Called by the session's first initialized build only (Render/Bars.lua): the guess is for the pre-style,
-- which must match the scale the LOAD build sees. That can differ from the session's later scale: build Z saw 0.64
-- at the build while 0.5333 (another addon's pixel-perfect scale, set later without a scale event) was what a save
-- at PEW + 3 s stored, so every load predicted 0.5333 and styled 26 bars again at the build.
function NS.SaveLastScale()
    if InCombatLockdown() then return end
    local a = NS.acct
    if type(a) ~= "table" or type(a.lastScale) ~= "table" or not NS.charKey then return end
    local ui, k = UIParent:GetEffectiveScale(), NS.PixelFactor()
    if not (PlainPositive(ui) and PlainPositive(k)) then return end
    local e = a.lastScale[NS.charKey]
    if type(e) ~= "table" then
        a.lastScale[NS.charKey] = { ui = ui, k = k }
    elseif e.ui ~= ui or e.k ~= k then
        e.ui, e.k = ui, k
    end
    return ui
end

-- while set (only during the ADDON_LOADED pre-style), NS.PixelSize answers for this UIParent scale and pixel factor
local predUI, predK
function NS.SetPredictedScale(ui, k)
    if PlainPositive(ui) and PlainPositive(k) then predUI, predK = ui, k else predUI, predK = nil, nil end
end

function NS.IsCurrentSpec(tag) return Key(tag) == Key() end

local function ClassKey(tag)
    local n = tonumber(Key(tag))
    return n and tostring(math.floor(n / 10)) or "none"
end

-- The player's class's specs: { { tag, name, icon }, ... }
function NS.SpecList()
    local classID = select(3, UnitClass("player"))
    local out = {}
    if type(classID) ~= "number" then return out end
    local SI = C_SpecializationInfo
    local count = (SI and SI.GetNumSpecializationsForClassID and SI.GetNumSpecializationsForClassID(classID))
        or (GetNumSpecializationsForClassID and GetNumSpecializationsForClassID(classID)) or 0
    for i = 1, count do
        local ok, _, name, _, icon = pcall(GetSpecializationInfoForClassID, classID, i)
        out[#out + 1] = { tag = tostring(classID * 10 + i), name = ok and name or ("Spec " .. i), icon = ok and icon or nil }
    end
    return out
end

function NS.SpecName(tag)
    for _, s in ipairs(NS.SpecList()) do
        if s.tag == Key(tag) then return s.name end
    end
    return "spec " .. Key(tag)
end

----------------------------------------------------------------------------
-- Groups (per spec)
----------------------------------------------------------------------------

local function NewGroupID()
    local d = db()
    local id = "g" .. d.nextGroup
    d.nextGroup = d.nextGroup + 1
    return id
end

local function NewGroup(name, pos, style)
    local id = NewGroupID()
    local g = { name = name, pos = NS.CopyTable(pos or NS.DEFAULTS.pos), style = NS.CopyTable(style or NS.DEFAULTS.style) }
    NS.Merge(g.style, NS.DEFAULTS.style)
    db().groups[id] = g
    return id
end

-- A spec's first look at its groups: the first spec to ask takes over the
-- groups made before 0.8 (so nothing moves); every other spec gets copies of
-- them, its bars following along. A spec may have no group at all: the first
-- aura added makes one (NS.GroupOf).
local function SetupSpecGroups(spec)
    local d = db()
    spec.groupOrder = {}
    local t = d.template
    if t and not t.claimed then
        t.claimed = true
        for _, e in ipairs(t.groups) do
            if d.groups[e.id] then spec.groupOrder[#spec.groupOrder + 1] = e.id end
        end
    end
    if #spec.groupOrder == 0 and t then
        local map = {}
        for _, e in ipairs(t.groups) do
            local id = NewGroup(e.name, e.pos, e.style)
            map[e.id] = id
            spec.groupOrder[#spec.groupOrder + 1] = id
        end
        for _, b in ipairs(spec.bars) do
            if b.group and map[b.group] then b.group = map[b.group] end
        end
    end
end

----------------------------------------------------------------------------
-- (T-535, design T-528 rev. 3 §1 rows 13-15 / 21, §2.1, §4.2, §4.5) Packed spec bar lists.
-- A spec not played may keep its bars as one string (Core/Pack.lua) in its profile:
--   p.specs[key]       = { groupOrder = {...} }            the stub: everything but the bars stays live
--   p.packedSpecs[key] = { s = "NCDMP1:...", n = #bars, v = profile version[, staged = true] }
-- An ACTIVE slot (no staged) holds the bars; a STAGED slot is only a write-ahead copy of a still-live list
-- (the one migration session, step 3) and every reader here ignores it. Readers get the bars through:
--   UnpackSpec(p, k)   the active slot's string back into p.specs[k].bars (the slot is cleared on success)
--   NS.PeekSpec(key)   the spec entry, unpacked, or nil: never makes a spec (IsAuraGroup, SetupWatch)
--   NS.SpecData(tag)   unpacks first, then makes a missing spec as ever
--   NS.SpecBarCount(key) / NS.SpecHasBars(key)   the bar count without unpacking (D.PreMake, ProfileIsEmpty)
-- A string that fails to read keeps its slot as it is (never overwritten, never removed), is reported once
-- (NS.Error) and the spec has no bars this session; that state lives in a local weak table, never in the save.
-- Nothing in this file packs: the store, the sweeps and the migration are Core/Core.lua's (step 3).
----------------------------------------------------------------------------

local packState = setmetatable({}, { __mode = "k" })   -- slot -> "bad" (failed to read); bars list -> "standIn"

local function ActiveSlot(p, k)
    local ps = type(p) == "table" and rawget(p, "packedSpecs")
    local slot = type(ps) == "table" and rawget(ps, k)
    if type(slot) == "table" and rawget(slot, "staged") ~= true and type(rawget(slot, "s")) == "string" then
        return slot, ps
    end
    return nil
end

-- true: nothing packed for k, or unpacked now; false: an unreadable slot (kept as it is)
local function UnpackSpec(p, k)
    local slot, ps = ActiveSlot(p, k)
    if not slot then return true end
    if packState[slot] == "bad" then return false end
    local specs = rawget(p, "specs")
    if type(specs) ~= "table" then
        specs = {}
        p.specs = specs
    end
    local spec = rawget(specs, k)
    local live = type(spec) == "table" and rawget(spec, "bars")
    -- (§4.5) a live non-empty list next to an active slot (an older version built bars in the stub): the live list
    -- wins and the string is kept aside, never dropped
    if type(live) == "table" and next(live) ~= nil then
        local kept = rawget(p, "packedKept")
        if type(kept) ~= "table" then
            kept = {}
            p.packedKept = kept
        end
        kept[k] = { s = slot.s, n = slot.n, v = slot.v, at = "conflict" }
        ps[k] = nil
        if NS.Print then NS.Print("spec " .. k .. ": bars made by an older version are kept; the packed list before them is set aside (/ncdm debug).") end
        return true
    end
    -- (T-632) both answers kept: `NS.Unpack and NS.Unpack(...)` kept only the first, so the reason was always lost
    local bars, why
    if NS.Unpack then bars, why = NS.Unpack(slot.s) end
    if type(bars) ~= "table" then
        packState[slot] = "bad"
        NS.Error("unpack", "spec " .. k .. ": " .. tostring(why or "the packer is not loaded") .. " (the packed list is kept)")
        return false
    end
    if type(spec) ~= "table" then
        spec = {}
        specs[k] = spec
    end
    spec.bars = bars
    ps[k] = nil
    return true
end

function NS.PeekSpec(key)
    local d = db()
    if type(d) ~= "table" then return nil end
    local k = Key(key)
    UnpackSpec(d, k)
    local specs = rawget(d, "specs")
    local spec = type(specs) == "table" and rawget(specs, k)
    return type(spec) == "table" and spec or nil
end

-- the bar count of a spec without unpacking it: the live list's, else an active slot's n; nil: no data
function NS.SpecBarCount(key)
    local d = db()
    if type(d) ~= "table" then return nil end
    local k = Key(key)
    local specs = rawget(d, "specs")
    local spec = type(specs) == "table" and rawget(specs, k)
    local bars = type(spec) == "table" and rawget(spec, "bars")
    if type(bars) == "table" then return #bars end
    local slot = ActiveSlot(d, k)
    local n = slot and rawget(slot, "n")
    if type(n) == "number" then return n end
    return nil
end

function NS.SpecHasBars(key)
    local n = NS.SpecBarCount(key)
    return type(n) == "number" and n > 0
end

-- (T-537) for Core/Core.lua's store: Prepare unpacks every active slot of a profile before a version step, and the
-- logout sweep asks whether a slot failed to read ("bad") or a bars list stands in for one ("standIn")
NS.UnpackSpecIn = UnpackSpec
function NS.PackSpecState(x) return x ~= nil and packState[x] or nil end

function NS.SpecData(tag)
    local d = db()
    local k = Key(tag)
    local readable = UnpackSpec(d, k)            -- (T-535) a packed list comes back before anything is made
    local spec = d.specs[k]
    if not spec then
        spec = { bars = {} }
        d.specs[k] = spec
    end
    if not spec.bars then
        spec.bars = {}
        -- (§4.2) a list that could not be read: this empty one stands in for it this session (step 3's logout keeps
        -- the slot and never packs over it)
        if not readable then packState[spec.bars] = "standIn" end
    end
    if not spec.groupOrder then SetupSpecGroups(spec) end
    return spec
end

function NS.GroupIDs(tag) return NS.SpecData(tag).groupOrder end
function NS.Group(id) return id and db().groups[id] or nil end
function NS.FirstGroup(tag) return NS.GroupIDs(tag)[1] end

function NS.HasGroup(id, tag)
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        if gid == id then return true end
    end
    return false
end

-- a group of the spec being played and switched on (others are kept, not shown)
-- (T-709, plan D6) the Tracked bars list's groups are not live either while the profile lets EllesmereUI's
-- Cooldown Manager draw them (trackedBy "eui") and that module is loaded: no double drawing. NS.EUI comes from
-- UI/EllesmereBridge.lua, which loads after this file, so it is read here at call time. Plain values only.
function NS.IsLiveGroup(id)
    if not NS.HasGroup(id) then return false end
    local g = db().groups[id]
    if not g then return true end
    if g.disabled then return false end
    if g.cdmList == "bars" and db().trackedBy == "eui" then
        local eui = NS.EUI
        if eui and eui.cdmActive and eui.cdmActive() then return false end
    end
    return true
end

-- a group switched off loads nothing, but keeps its auras and settings
function NS.GroupEnabled(id)
    local g = db().groups[id]
    return g ~= nil and not g.disabled
end

function NS.SetGroupEnabled(id, on)
    local g = db().groups[id]
    if not g then return end
    g.disabled = (not on) or nil
    if NS.Display and NS.Display.Rebuild then NS.Display.Rebuild() end
end

-- A new group for an aura that has none to go to, named after what it
-- tracks. No rebuild here: it's called while lists are being read.
local AUTO_NAME = { target = "Debuffs", player = "Buffs", cooldown = "Cooldowns", item = "Items", totem = "Summons", selfdebuff = "Debuffs on me" }
local function AutoGroup(cfg, tag)
    local order = NS.GroupIDs(tag)
    local name = AUTO_NAME[cfg and cfg.source] or "Auras"
    local id = NewGroup(name, NS.DEFAULTS.pos, NS.DEFAULTS.style)
    order[#order + 1] = id
    -- The new group's own style (NewGroup made it a copy: NS.DEFAULTS.style itself
    -- is never touched) gets the sizes of this screen, as a setup's groups do
    -- (Core/Scale.lua loads after this file: looked up now). Only once the player is
    -- in the world: before that the saved UI scale may not be on yet and the
    -- height could be wrong; such a group keeps the plain defaults, as before.
    -- Groups that come with a style (import, copy, undo) never pass here.
    local g = db().groups[id]
    if g and type(g.style) == "table" and IsLoggedIn and IsLoggedIn() then
        NS.Scale.ScaleStyle(g.style)
    end
    return id
end

-- the group a bar sits in for a spec; a bar whose group is gone falls to the
-- first one, and with no group at all a new one is made for it
function NS.GroupOf(cfg, tag)
    if cfg.group and NS.HasGroup(cfg.group, tag) then return cfg.group end
    cfg.group = NS.FirstGroup(tag) or AutoGroup(cfg, tag)
    return cfg.group
end

-- Text sizes: icons have their own (iconFontSize / iconStackSize), bars use
-- fontSize / stackSize. An icon size never set starts from the bar one.
-- display: optional, "bars" | "icons" (default: the style's own display)
function NS.FontSizeKey(display) return display == "icons" and "iconFontSize" or "fontSize" end
function NS.StackSizeKey(display) return display == "icons" and "iconStackSize" or "stackSize" end
function NS.FontSize(s, display)
    display = display or s.display
    if display == "icons" then return s.iconFontSize or s.fontSize end
    return s.fontSize
end
function NS.StackSize(s, display)
    display = display or s.display
    if display == "icons" then return s.iconStackSize or s.stackSize end
    return s.stackSize
end
-- (T-776) The name text's own size: nameSize (bars) / iconNameSize (icons); never set = the time font size, as before.
function NS.NameSizeKey(display) return display == "icons" and "iconNameSize" or "nameSize" end
-- follow (optional): the time size drawn when it is not NS.FontSize (an icon group's NS.TimerSize), which the name follows
function NS.NameSize(s, display, follow)
    display = display or s.display
    if display == "icons" then return s.iconNameSize or follow or NS.FontSize(s, "icons") end
    return s.nameSize or s.fontSize
end

-- (T-776) Where a group's texts sit: its own layout (s.textLayout, switched on per group on the Text tab) or the profile's
-- shared one (NS.db.textLayout[kind]), kind "bars" | "icons". The one reader every drawer and preview asks. A partial own
-- table is safe: a missing entry (name / time / stacks) comes from the shared layout (a copy, never written back).
local TL_KEYS = { "name", "time", "stacks" }
function NS.TextLayoutFor(s, kind)
    local shared = NS.db and NS.db.textLayout and NS.db.textLayout[kind]
    local own = type(s) == "table" and type(s.textLayout) == "table" and s.textLayout[kind]
    if type(own) ~= "table" then return shared end
    local complete = true
    for _, k in ipairs(TL_KEYS) do
        if type(own[k]) ~= "table" or type(own[k].pos) ~= "string" then complete = false break end
    end
    if complete or type(shared) ~= "table" then return own end
    local out = {}
    for _, k in ipairs(TL_KEYS) do
        if type(own[k]) == "table" and type(own[k].pos) == "string" then out[k] = own[k] else out[k] = shared[k] end
    end
    return out
end
-- (T-664) The time text of an icon group: its own size (iconFontSize), or, with iconTimerAuto, a share of the
-- icon's height (iconTimerPct, default 40 %), whole units clamped 8..40. ih: the icon height when the caller
-- has it (else the style's own is read). The stack text keeps iconStackSize. Every drawer of an icon timer
-- (Bars, the aura container, the previews) asks this, so a new icon size or scale restyles it.
function NS.TimerSize(s, ih)
    if s.iconTimerAuto ~= true then return NS.FontSize(s, "icons") end
    ih = ih or select(2, NS.IconDims(s))
    local pct = tonumber(s.iconTimerPct) or 40
    return math.max(8, math.min(40, math.floor(ih * pct / 100 + 0.5)))
end

-- Icon size: iconWidth x iconHeight, each falling back to the older square
-- iconSize. Zoom (iconZoom, 0-60 %) crops into the artwork; a non-square
-- icon is cropped too, so the artwork keeps its shape instead of stretching.
-- An icon's width and height, in whole screen pixels, never smaller than
-- its border on both sides plus one pixel of picture.
function NS.IconDims(s)
    local px = NS.PixelSize(UIParent)
    local b = NS.IconBorder(s)
    local min = 2 * b + px
    return NS.SnapPx(s.iconWidth or s.iconSize or 36, px, min), NS.SnapPx(s.iconHeight or s.iconSize or 36, px, min)
end
-- A border drawn as four edge lines around its frame, so whatever is inside
-- (a see-through background) stays see-through; a filled rectangle behind
-- would show through it. Used like the old border texture: SetShown, SetAlpha,
-- SetPoint / SetAllPoints, SetVertexColor, plus SetThickness(t) in UI units.
local OUTLINE = {}
function OUTLINE:SetThickness(t)
    t = math.max(0, t or 0)
    self.t = t
    local e = self.edges
    e[1]:SetHeight(t); e[2]:SetHeight(t)
    e[3]:SetWidth(t); e[4]:SetWidth(t)
    e[3]:SetPoint("TOPLEFT", self, "TOPLEFT", 0, -t)
    e[3]:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 0, t)
    e[4]:SetPoint("TOPRIGHT", self, "TOPRIGHT", 0, -t)
    e[4]:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, t)
end
function OUTLINE:SetVertexColor(r, g, b, a)
    for _, t in ipairs(self.edges) do t:SetVertexColor(r, g, b, a or 1) end
end
function OUTLINE:SetTexture() end
function NS.Outline(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    f.edges = {}
    for i = 1, 4 do
        local t = f:CreateTexture(nil, "BORDER")
        t:SetTexture("Interface\\Buttons\\WHITE8X8")
        f.edges[i] = t
    end
    local e = f.edges
    e[1]:SetPoint("TOPLEFT"); e[1]:SetPoint("TOPRIGHT")
    e[2]:SetPoint("BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT")
    for k, fn in pairs(OUTLINE) do f[k] = fn end
    f:SetThickness(1)
    return f
end

-- Icon groups: rows (iconFlow "ROW", the default) or columns ("COLUMN").
--   rows:    icons go growH (RIGHT | LEFT | CENTER), new rows go growV (DOWN | UP)
--   columns: icons go growV (DOWN | UP | CENTER), new columns go growH (RIGHT | LEFT)
-- perRow is the number of icons per line either way.
function NS.IconColumns(s) return s.iconFlow == "COLUMN" end

-- The whole grid for n icons: W, H, the corner the group grows from
-- ("TOPLEFT"..., "TOP" / "BOTTOM" when rows are centred, "LEFT" / "RIGHT"
-- when columns are centred), and the steps.
function NS.IconLayout(s, n, gid)
    local per = math.max(1, s.perRow or 8)
    local iw, ih = NS.IconDims(s)
    local gap = NS.IconGap(s)
    -- T-153: the stack count of an aura group sits above its icon: the lines are that much further apart
    local gapV = gap + NS.StackRoom(s, nil, gid)
    local L = { per = per, iw = iw, ih = ih, gap = gap, gapV = gapV, sx = iw + gap, sy = ih + gapV, col = NS.IconColumns(s) }
    n = math.max(1, n or 1)
    local inLine, lines = math.min(per, n), math.ceil(n / per)
    L.n = L.col and lines or inLine                  -- (icons across: what NS.IconGapSum spreads its pixels over)
    if L.col then
        L.W, L.H = lines * L.sx - gap + NS.IconGapSum(s, lines - 1, L.n), inLine * L.sy - gapV
        local h = s.growH == "LEFT" and "RIGHT" or "LEFT"
        local v = (s.growV == "UP" and "BOTTOM") or (s.growV == "CENTER" and "") or "TOP"
        L.corner = v .. h
    else
        L.W, L.H = inLine * L.sx - gap + NS.IconGapSum(s, inLine - 1, L.n), lines * L.sy - gapV
        local v = s.growV == "UP" and "BOTTOM" or "TOP"
        local h = (s.growH == "LEFT" and "RIGHT") or (s.growH == "CENTER" and "") or "LEFT"
        L.corner = v .. h
    end
    return L
end

-- icon number slot (from 0) of n: its offset from the grid's top-left corner
function NS.IconTopLeft(s, L, slot, n)
    local per = L.per
    local line, k = math.floor(slot / per), slot % per
    local inLine = math.min(per, n - line * per)
    -- (T-668) a centred line starts half the free room in: a half pixel when that room is an odd number of
    -- pixels, which would put every icon's edges between two screen pixels. Whole pixels, the same for every icon
    -- of the line (so the step between icons stays exact).
    local px = NS.PixelSize(UIParent)
    if L.col then
        local gs = NS.IconGapSum(s, line, L.n)
        local x = s.growH == "LEFT" and (L.W - L.iw - line * L.sx - gs) or line * L.sx + gs
        local y
        if s.growV == "CENTER" then y = NS.SnapPx((L.H - (inLine * L.sy - L.gapV)) / 2, px) + k * L.sy
        elseif s.growV == "UP" then y = L.H - L.ih - k * L.sy
        else y = k * L.sy end
        return x, y
    end
    local x
    local gs = NS.IconGapSum(s, k, L.n)
    if s.growH == "CENTER" then
        x = NS.SnapPx((L.W - (inLine * L.sx - L.gap + NS.IconGapSum(s, inLine - 1, L.n))) / 2, px) + k * L.sx + gs
    elseif s.growH == "LEFT" then x = L.W - L.iw - k * L.sx - gs
    else x = k * L.sx + gs end
    local y = s.growV == "UP" and (L.H - L.ih - line * L.sy) or line * L.sy
    return x, y
end

-- Time text formats (group style timeFormat):
--   "dec1"  12.3          "dec0"  12 (plain digits, 90 stays 90)
--   "mmss"  12, then 1:30 and 1:02:03 above a minute / an hour
--   "mmss1" like mmss with one decimal under 10 seconds (4.2)
--   "short" (T-664) 52, then 1:50 under 2 minutes, then whole minutes 3m, then whole hours 1h; everything
--           rounds UP (121 s is 3m, 3601 s is 2h): the number never reads shorter than what is left
--   "blizzard"  (removed with the copied bars: an old save reads as "dec0")
-- NS.TimeFormatter(fmt): the game's rule formatter for a format (or nil);
-- the aura container formats its own timers with it, also in combat.
local fmtCache = {}
function NS.TimeFormatter(fmt)
    if fmt == "blizzard" then fmt = "dec0" end
    if fmtCache[fmt] ~= nil then return fmtCache[fmt] or nil end
    local SU = C_StringUtil
    local R = Enum.NumericRuleFormatRounding
    if not (SU and SU.CreateNumericRuleFormatter and R) then fmtCache[fmt] = false return nil end
    local ok, f = pcall(SU.CreateNumericRuleFormatter)
    if not ok or not f then fmtCache[fmt] = false return nil end
    local down = R.Down
    local bps = {}
    if fmt == "dec1" then
        bps[1] = { threshold = 0, format = "%.1f" }
    elseif fmt == "dec0" then
        bps[1] = { threshold = 0, step = 1, rounding = R.Up, format = "%.0f" }
    elseif fmt == "short" then
        -- (T-664) 52, then 1:50 under two minutes, then whole minutes (3m), then whole hours (1h): every step
        -- rounds the input UP to its unit first (a step of 60 / 3600 s), then the one component divides it
        bps[1] = { threshold = 0, step = 1, rounding = R.Up, format = "%.0f" }
        bps[2] = { threshold = 60, step = 1, rounding = R.Up, format = "%.0f:%02.0f", components = {
            { div = 60, step = 1, rounding = down }, { mod = 60, step = 1, rounding = down } } }
        bps[3] = { threshold = 120, step = 60, rounding = R.Up, format = "%.0fm", components = {
            { div = 60, step = 1, rounding = down } } }
        bps[4] = { threshold = 3600, step = 3600, rounding = R.Up, format = "%.0fh", components = {
            { div = 3600, step = 1, rounding = down } } }
    else
        if fmt == "mmss1" then
            bps[#bps + 1] = { threshold = 0, format = "%.1f" }
            bps[#bps + 1] = { threshold = 10, step = 1, rounding = R.Up, format = "%.0f" }
        else
            bps[#bps + 1] = { threshold = 0, step = 1, rounding = R.Up, format = "%.0f" }
        end
        -- (T-555) the game rounds the TOTAL seconds up, then splits (109.3 s is 110 s, "1:50"): the breakpoint's own
        -- step / rounding act on the input before the components divide it, which then only split whole seconds
        bps[#bps + 1] = { threshold = 60, step = 1, rounding = R.Up, format = "%.0f:%02.0f", components = {
            { div = 60, step = 1, rounding = down }, { mod = 60, step = 1, rounding = down } } }
        bps[#bps + 1] = { threshold = 3600, step = 1, rounding = R.Up, format = "%.0f:%02.0f:%02.0f", components = {
            { div = 3600, step = 1, rounding = down }, { div = 60, mod = 60, step = 1, rounding = down },
            { mod = 60, step = 1, rounding = down } } }
    end
    if not pcall(f.SetBreakpoints, f, bps) then fmtCache[fmt] = false return nil end
    fmtCache[fmt] = f
    return f
end

-- (T-664) the formats the options offer, { label, value }: one list for the group pages and the style designer
function NS.TimeFormatChoices()
    return {
        { "12 (seconds, digits only)", "dec0" },
        { "12.3 (one decimal)", "dec1" },
        { "12, then 1:30 (m:ss above a minute)", "mmss" },
        { "4.2 under 10 s, then 12, then 1:30", "mmss1" },
        { "52, then 1:50, then 3m, 1h (short)", "short" },
    }
end

-- The same formats in Lua, for readable numbers.
function NS.TimeString(fmt, v)
    if fmt == "short" and v >= 60 then          -- (T-664) 1:50 under 2 min, then whole minutes / hours, rounded up
        if v >= 3600 then return string.format("%dh", math.ceil(v / 3600)) end
        if v >= 120 then return string.format("%dm", math.ceil(v / 60)) end
        local t = math.ceil(v)
        return string.format("%d:%02d", math.floor(t / 60), t % 60)
    end
    if fmt == "dec1" or (fmt == "mmss1" and v < 10) then return string.format("%.1f", v) end
    if fmt ~= "mmss" and fmt ~= "mmss1" or v < 60 then return string.format("%.0f", math.ceil(v)) end
    local t = math.ceil(v)          -- (T-555) the total seconds round up first, like the game: 109.3 s is "1:50"
    if v >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(t / 3600), math.floor(t / 60) % 60, t % 60)
    end
    return string.format("%d:%02d", math.floor(t / 60), t % 60)
end

-- Puts a time on a FontString: plain numbers in Lua, secret ones through the
-- game's formatter (which takes them), else whole seconds.
-- (T-518) A plain time is written with SetFormattedText: the FontString formats it, so no Lua string is
-- made per write. The branches, formats and arguments are NS.TimeString's, one for one (same text):
--   dec1, or mmss1 under 10 s      "%.1f", v
--   short from 1 minute            "%d:%02d" under 120 s (as mmss), "%dm" ceil(v / 60), "%dh" ceil(v / 3600) from 1 hour
--   dec0 / any other format, or mmss / mmss1 under 60 s      "%.0f", math.ceil(v)
--   mmss / mmss1 from 1 hour       "%d:%02d:%02d", hours, minutes, seconds of math.ceil(v) (T-555: the total rounds up first)
--   mmss / mmss1 from 1 minute     "%d:%02d", minutes, seconds of math.ceil(v)
--   (the choice of breakpoint is on the unrounded v: 59.3 s shows "60", 3599.4 s shows "60:00")
-- NS.TimeString stays for the callers that need the string itself (the preview).
local issecretTF = issecretvalue or function() return false end
local mfloor, mceil = math.floor, math.ceil
function NS.SetTimeText(fs, fmt, v)
    if not issecretTF(v) then
        if type(v) ~= "number" then fs:SetText("") return end
        if v < 0 then v = 0 end
        if fmt == "short" and v >= 60 then      -- (T-664) NS.TimeString's rule: m:ss under 2 min, then 3m / 1h, rounded up
            if v >= 3600 then
                fs:SetFormattedText("%dh", mceil(v / 3600))
            elseif v >= 120 then
                fs:SetFormattedText("%dm", mceil(v / 60))
            else
                local t = mceil(v)
                fs:SetFormattedText("%d:%02d", mfloor(t / 60), t % 60)
            end
        elseif fmt == "dec1" or (fmt == "mmss1" and v < 10) then
            fs:SetFormattedText("%.1f", v)
        elseif fmt ~= "mmss" and fmt ~= "mmss1" or v < 60 then
            fs:SetFormattedText("%.0f", mceil(v))
        else
            local t = mceil(v)          -- (T-555) the total seconds round up first (109.3 s: "1:50"), as NS.TimeString
            if v >= 3600 then
                fs:SetFormattedText("%d:%02d:%02d", mfloor(t / 3600), mfloor(t / 60) % 60, t % 60)
            else
                fs:SetFormattedText("%d:%02d", mfloor(t / 60), t % 60)
            end
        end
        return
    end
    -- (T-436) dec1 is the single breakpoint { threshold 0, format "%.1f" } of NS.TimeFormatter, no step: the
    -- same text as the format string itself, so the secret goes straight to the FontString (no new secret
    -- string made by FormatNumber). The other formats round up (%.0f, ceil) and keep the formatter.
    if fmt == "dec1" and pcall(fs.SetFormattedText, fs, "%.1f", v) then return end
    local f = NS.TimeFormatter(fmt)
    if f then
        local ok, str = pcall(f.FormatNumber, f, v)
        if ok and pcall(fs.SetText, fs, str) then return end
    end
    fs:SetFormattedText(fmt == "dec1" and "%.1f" or "%.0f", v)
end

-- the border: borderSize screen pixels (1 = exactly one pixel)
function NS.IconBorder(s, f)
    if not s.border then return 0 end
    return math.max(0, math.floor((s.borderSize or 1) + 0.5)) * NS.PixelSize(f or UIParent)
end
-- the space between icons, in whole screen pixels (may be negative)
function NS.IconGap(s)
    return math.floor((s.iconSpacing or 0) + 0.5) * NS.PixelSize(UIParent)
end
-- (T-774) A row that matches the width of what it hangs from covers it to the pixel: n icons of a whole pixel size leave up to
-- n - 1 pixels over, which Position.lua SyncOne hands out as +1 px on some of the (n - 1) gaps (the icons keep one size, so
-- every icon looks the same). Runtime only, never saved: NS.IconExtra[style] = { e = pixels, n = icons across }. The
-- gaps that get the pixel are spread evenly and stay the same from one refresh to the next. NS.IconGapSum(s, k, n) is
-- what the first k gaps of a line of n icons add, in UI units (0 when the style has no extra for this n).
NS.IconExtra = setmetatable({}, { __mode = "k" })
function NS.IconGapSum(s, k, n)
    local x = NS.IconExtra[s]
    if not x or x.n ~= n or n < 2 or k <= 0 then return 0 end
    return math.floor(math.min(k, n - 1) * x.e / (n - 1)) * NS.PixelSize(UIParent)
end
-- T-154: is this icon group one of auras (Buffs and the groups the player made for auras)?
-- Its stack count may stand ABOVE the icon, with room made for it; every other icon group
-- (Essential, Utility, cooldown / item / totem groups) draws the count inside the icon, so
-- the 1 px gaps between groups stay. gid true: a preview's buff row (no real group).
-- A group of the Buffs list is one whatever it holds; any other group when one of its bars of
-- the spec played is a player / target / Cooldown Manager aura. Settings only.
function NS.IsAuraGroup(gid)
    if gid == true then return true end
    if not gid then return false end
    local g = NS.db and NS.db.groups and NS.db.groups[gid]
    if type(g) ~= "table" then return false end
    if g.cdmList == "buffs" then return true end
    if g.cdmList ~= nil then return false end          -- essential, utility, bars, the extra resources
    -- (T-514) the spec is only read, never made: NS.SpecData would create a spec that has no data yet (and claim or
    -- clone the template groups for it), which a style at a login's ADDON_LOADED must not do. A spec with no data
    -- has no bars, which is the answer SpecData's empty list gave.
    -- (T-535) through NS.PeekSpec: a packed list is read back, and still no spec is ever made
    local spec = NS.PeekSpec(NS.SpecKey())
    if type(spec) == "table" and type(spec.bars) == "table" then
        for _, b in ipairs(spec.bars) do
            if b.group == gid and (b.source == "player" or b.source == "target" or b.source == "selfdebuff") then return true end
        end
    end
    -- a group showing debuffs on you by kind (NS.Container.SetSelfDebuffs) is one too
    return type(g.selfDebuffs) == "table"
end

-- where the icon group's stack count goes: the Text tab's entry, but for a group that is
-- not an aura group a position ABOVE* becomes the same side inside the icon (TOP*, same
-- nudge). Returns the entry (a position of the player's own comes back unchanged) and
-- whether it stands above the icon.
local INSIDE = { ABOVE = "TOP", ABOVELEFT = "TOPLEFT", ABOVERIGHT = "TOPRIGHT" }
-- layout (optional, T-288): a text layout table to read instead of the profile's (the style designer's
-- preview draws a style's own); nil = the profile's, as always
function NS.StackEntry(gid, layout)
    local tl
    if layout then
        tl = layout.icons
    else
        local g = type(gid) == "string" and NS.db and NS.db.groups and NS.db.groups[gid]
        tl = NS.TextLayoutFor(g and g.style, "icons")          -- (T-776: the group's own layout, else the shared one)
    end
    local e = tl and tl.stacks
    if type(e) ~= "table" then e = NS.DEFAULTS.textLayout.icons.stacks end
    local pos = type(e.pos) == "string" and e.pos or "CENTER"
    if pos:sub(1, 5) ~= "ABOVE" then return e, false end
    -- T-219: an aura icon's count above the corner grows from its centre (center = true, read by
    -- Display.PlaceText for every consumer); a copy, the saved entry is never changed
    if NS.IsAuraGroup(gid) then return { pos = e.pos, x = e.x, y = e.y, center = true }, true end
    -- (T-155: inside the icon at the top corner, X nudge only: the Y nudge of the default,
    -- -5, lowers the count onto the border of an aura icon and would push this one into the time)
    -- T-157 / T-158: the inside X is relative to the default: the default sits 2 in from the
    -- corner (the place the main and Utility counts have always had), and a hand-set X moves it
    -- by the distance it is from the default (mirrored on the left side, where the default
    -- would be -D.x); never out of the icon. Nothing to change when the default moves.
    local D = NS.DEFAULTS.textLayout.icons.stacks
    local x = e.x or 0
    if pos == "ABOVERIGHT" then
        x = math.min(0, -2 + (x - D.x))
    elseif pos == "ABOVELEFT" then
        x = math.max(0, 2 + (x + D.x))
    end
    return { pos = INSIDE[pos] or "TOPRIGHT", x = x, y = math.max(0, e.y or 0) }, false
end

-- T-155: the sizes an icon group's time and stack count are DRAWN at (settings stay as they
-- are), for an icon of height ih (UI units; default the style's own):
--   an aura group whose count is ABOVE*: the count reaches down into the icon (onto its top
--     border), so the time is drawn at 85 % of its size, and no larger than keeps one unit
--     between the count's box (as far below the icon's top edge as the Y nudge puts it) and
--     the centred time box (T-158), at least 8;
--   any other icon group with an ABOVE* count (now inside the top corner): both as they are;
--   a position the player set that isn't ABOVE*: both as they are.
-- The count is NEVER capped (T-771, the player's choice: "my size exactly, overlap is fine"):
-- the stack size returned is always NS.StackSize(s, "icons"). (T-155 used to cap it so it
-- stayed clear of the centred time; a big count may now overlap the time.)
-- Returns the time size and the stack size.
function NS.IconTextSizes(s, gid, ih, layout)
    local fsz, ssz = NS.TimerSize(s, ih), NS.StackSize(s, "icons")
    local tl = layout and layout.icons or NS.TextLayoutFor(s, "icons")      -- (T-776: s's own layout, else the shared one)
    local e = tl and tl.stacks
    if type(e) ~= "table" or type(e.pos) ~= "string" or e.pos:sub(1, 5) ~= "ABOVE" or s.showStacks == false then
        return fsz, ssz
    end
    ih = ih or select(2, NS.IconDims(s))
    if NS.IsAuraGroup(gid) then
        local ts = math.floor(fsz * 0.85)
        -- (PlaceText lifts the count 2: its box ends -(y + 2) below the icon's top edge)
        local inside = -((e.y or 0) + 2)
        if inside > 0 then ts = math.min(ts, math.floor(ih - 2 * inside - 2)) end
        return math.max(8, ts), ssz
    end
    return fsz, ssz
end

-- T-153: the height the stack count takes above an aura group's icons, in UI
-- units on whole screen pixels: the part of the count that stands above the icon plus one
-- pixel: its height, the 2 px PlaceText lifts it and the Y nudge (T-155: a negative one,
-- the count lowered onto the border, makes the room smaller), never below 0. 0 when the
-- group is no icon group, no aura group (T-154), shows no stacks, or the count is not
-- placed above the icon (ABOVE*).
-- (display nil: a look's icon style, which has none; f: the frame whose pixel size counts;
-- gid: the group, or true for a preview's buff row)
function NS.StackRoom(s, f, gid, layout)
    if not s or (s.display ~= nil and s.display ~= "icons") or s.showStacks == false then return 0 end
    local e, above = NS.StackEntry(gid, layout)
    if not above then return 0 end
    local px = NS.PixelSize(f or UIParent)
    -- the count's height, the 2 px PlaceText lifts it, one pixel, the nudge
    local h = (NS.StackSize(s, "icons") or 12) + 2 + 1 + (e.y or 0)
    if h <= 0 then return 0 end
    return math.ceil(h / px - 0.001) * px
end
local TRIM = 0.07   -- the dark rim every spell icon has
function NS.IconCoords(s, w, h)
    if not w then w, h = NS.IconDims(s) end
    local span = (1 - 2 * TRIM) * (1 - math.max(0, math.min(60, s.iconZoom or 0)) / 100)
    local sx, sy = span, span
    if w > h then sy = span * h / w elseif h > w then sx = span * w / h end
    return 0.5 - sx / 2, 0.5 + sx / 2, 0.5 - sy / 2, 0.5 + sy / 2
end

-- Resource groups: how many segments an aura's bar has. The aura's own
-- setting (cfg.maxStacks), else the game's stack maximum for the spell
-- (learned when it's readable, and kept), else 1: a single segment, full
-- while the aura is up.
--
-- The learned maximum (cfg.autoMax) is kept: an unreadable or missing answer
-- never loses it. A talent or spec change can move the maximum (a talent that
-- adds a stack), so after one the game is asked again, once per aura, the next
-- time it is needed out of combat, and a new plain answer above 1 replaces the
-- old one. A maximum set by hand (cfg.maxStacks) is never touched or asked for.
local maxEpoch, maxSeen = 1, setmetatable({}, { __mode = "k" })
do
    local f = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_PLAYER_SPECIALIZATION_CHANGED", "TRAIT_CONFIG_UPDATED" }) do
        local ok, err = pcall(f.RegisterEvent, f, e)
        if not ok then NS.Error("max stacks events", err) end
    end
    f:SetScript("OnEvent", function() maxEpoch = maxEpoch + 1 end)
end

-- (T-507, moved from Features/ResourceChoices.lua, which is in the setup part now: the bars ask it at any time)
-- The hand-set maximum rules, by the aura's own (first) ID: the maximum the game does not give right. hand: the
-- number; handIf: a talent (spell ID) that must be taken for it to apply. The resource list's rows
-- (ResourceChoices.lua) take their hand / handIf from here: one table for both.
NS.HAND_RULES = {
    [203981] = { hand = 6 },                     -- Soul Fragments (DEMONHUNTER:2)
    [192081] = { hand = 8 },                     -- Ironfur (DRUID:3)
    [54149] = { hand = 2, handIf = 392907 },     -- Infusion of Light (PALADIN:1), with Inflorescence of the Sunwell
}
local handLast = {}   -- aura ID -> the last answer given out of combat (false = none)

-- Is this talent taken? NS.Talents.Has (Sources/Talents.lua) reads the active loadout's tree; out of combat
-- only; an unreadable or failed answer is "not taken" (the same test as ResourceChoices.lua's Known).
local function HandKnown(id)
    if not (id and NS.Talents and NS.Talents.Has) or InCombatLockdown() then return false end
    local ok, k = pcall(NS.Talents.Has, id)
    return ok and k ~= nil and not (issecretvalue and issecretvalue(k)) and k == true
end

-- The maximum the list sets for an aura where the game's answer is wrong
-- (Soul Fragments 6, Ironfur 8, Infusion of Light 2 with its talent 392907), or
-- nil: no rule, or the rule's talent is not taken now (then the game's answer
-- counts). Asked by NS.MaxStacks for a bar with cfg.maxRule. Out of combat it is
-- worked out each time (so a talent change is followed); in combat the last
-- answer given out of combat is returned and nothing is read. (Also NS.Resources.HandMax, set by
-- ResourceChoices.lua when the setup part is loaded.)
function NS.HandMax(auraID)
    local row = auraID and NS.HAND_RULES[auraID]
    if not row then return nil end
    if InCombatLockdown() then return handLast[auraID] or nil end
    local n = row.hand
    if row.handIf and not HandKnown(row.handIf) then n = nil end
    handLast[auraID] = n or false
    return n
end

-- cfg.maxRule (nil by default; set by Resources.AddChoice on a bar built from the
-- resource list): the game's answer is wrong for this aura, so a rule of the
-- resource list may give the number (NS.HandMax above: Soul Fragments 6,
-- Ironfur 8, Infusion of Light 2 with its talent). It is asked each time, so it
-- follows a talent change, and it comes after a number the player set by hand
-- (cfg.maxStacks) and before the game's answer. No rule answer = the game's answer.
--
-- cfg.charges (nil by default; set by Resources.AddChoice for a charge spell's resource
-- bar, source "cooldown"): the number of segments is the spell's maxCharges
-- (C_Spell.GetSpellCharges, never secret), always: a number set by hand is ignored,
-- the game's number is right. The last plain answer is kept (cfg.autoMax) for a moment
-- the game doesn't answer.
function NS.MaxStacks(cfg)
    if cfg.charges then
        local id = cfg.castID or cfg.spellID or (cfg.spellIDs and cfg.spellIDs[1])
        local ids = NS.Cooldowns and NS.Cooldowns.Candidates and NS.Cooldowns.Candidates(cfg) or { id }
        for _, sid in ipairs(ids) do
            local ok, ch = pcall(C_Spell.GetSpellCharges, sid)
            local m = ok and type(ch) == "table" and not (issecretvalue and issecretvalue(ch)) and ch.maxCharges
            if type(m) == "number" and not (issecretvalue and issecretvalue(m)) and m >= 1 then
                cfg.autoMax = m > 1 and m or nil
                return math.max(1, math.min(20, math.floor(m)))
            end
        end
        -- no charges answered: when the cooldown does answer out of combat, the spell
        -- has one use (the extra charge's talent is gone); keep autoMax only when the
        -- game doesn't answer at all (login, combat)
        if not InCombatLockdown() then
            for _, sid in ipairs(ids) do
                local ok, info = pcall(C_Spell.GetSpellCooldown, sid)
                if ok and type(info) == "table" and not (issecretvalue and issecretvalue(info))
                    and type(info.isActive) == "boolean" then
                    cfg.autoMax = nil
                    return 1
                end
            end
        end
        return math.max(1, math.min(20, math.floor(cfg.autoMax or 2)))
    end
    local n = tonumber(cfg.maxStacks)
    if not (n and n > 0) and cfg.maxRule then
        local id = cfg.spellID or (cfg.spellIDs and cfg.spellIDs[1])
        local ok, h = pcall(NS.HandMax, id)      -- (T-507: in the core, was Resources.HandMax)
        if not ok then NS.Error("max stacks hand rule", h) end
        if ok and type(h) == "number" and h > 0 then return math.max(1, math.min(20, math.floor(h))) end
    end
    if not (n and n > 0) then
        local fresh = maxSeen[cfg] == maxEpoch
        if (not cfg.autoMax or (not fresh and not InCombatLockdown())) and C_Spell and C_Spell.GetSpellMaxCumulativeAuraApplications then
            local id = cfg.spellID or (cfg.spellIDs and cfg.spellIDs[1])
            if id then
                local ok, m = pcall(C_Spell.GetSpellMaxCumulativeAuraApplications, id)
                if ok and m ~= nil and not (issecretvalue and issecretvalue(m)) then
                    maxSeen[cfg] = maxEpoch
                    if m > 1 then cfg.autoMax = m end
                end
            end
        end
        n = cfg.autoMax or 1
    end
    return math.max(1, math.min(20, math.floor(n)))
end

-- Pixel-exact segments. One screen pixel in a frame's own units, and a row
-- of n segments laid out in whole pixels:
--   gap 0  : one border around the whole row and exactly one border-wide
--            line between segments (the row's border colour shows through);
--            segs are the insides, with no border of their own
--   gap > 0: every segment has its own border, gap pixels apart
-- W, H: the row's size (UI units); gap, border: in screen pixels.
-- Returns px, the row's snapped width and height, segs { {x, w} } (UI units,
-- from the row's left), the segments' height and top inset, and shared.
function NS.PixelSize(f)
    local k = PixelUtil and PixelUtil.GetPixelToUIUnitFactor and PixelUtil.GetPixelToUIUnitFactor() or 1
    local s = f and f:GetEffectiveScale() or 1
    if not s or s <= 0 then s = 1 end
    -- (T-522) a predicted screen scale (the pre-style at ADDON_LOADED): the frame keeps its own ratio to UIParent
    if predUI then
        k = predK
        if f then
            local u = UIParent:GetEffectiveScale()
            if u and u > 0 then s = s / u * predUI end
        end
    end
    return k / s
end

-- v rounded to a whole number of screen pixels (px: NS.PixelSize), not below `min` when given.
-- Plain numbers only (sizes from settings): never a secret value.
function NS.SnapPx(v, px, min)
    local r = math.floor(v / px + 0.5) * px
    if min and r < min then return min end
    return r
end

-- A bar group's sizes in whole screen pixels (f: a frame of the scale used;
-- default UIParent). Border and spacing count in pixels, so a spacing of
-- minus the border makes neighbours share one exact line.
-- Returns width, height, spacing, border (UI units) and the pixel size.
-- (T-767) NS.TextTall[style] (runtime only, set by Render/BarsText.lua): a text group whose lines put the custom text on a
-- second row is two rows high, so every caller of BarMetrics (stacking, group box, Unlock) sees the taller line.
NS.TextTall = setmetatable({}, { __mode = "k" })
function NS.BarMetrics(s, f)
    local px = NS.PixelSize(f or UIParent)
    local b = s.border and math.max(0, math.floor((s.borderSize or 1) + 0.5)) * px or 0
    local W = math.max(1, math.floor((s.width or 200) / px + 0.5)) * px
    local H = math.max(1, math.floor((s.height or 20) / px + 0.5)) * px
    if H < 2 * b + px then H = 2 * b + px end
    if NS.TextTall[s] and s.display == "text" then H = H * 2 end
    local gap = math.floor((s.spacing or 0) + 0.5) * px
    return W, H, gap, b, px
end

function NS.SegmentRow(f, W, H, n, gap, border)
    local px = NS.PixelSize(f)
    local b = math.max(0, math.floor(border + 0.5))
    gap = math.max(0, math.floor(gap + 0.5))
    local shared = gap == 0
    local Wp = math.max(n * (1 + 2 * b), math.floor(W / px + 0.5))
    local Hp = math.max(1 + 2 * b, math.floor(H / px + 0.5))
    local segs = {}
    local inner, x, step, top, segH
    if shared then
        inner = Wp - 2 * b - (n - 1) * b
        x, step, top, segH = b, b, b, Hp - 2 * b
    else
        inner = Wp - (n - 1) * gap
        x, step, top, segH = 0, gap, 0, Hp
    end
    local base = math.floor(inner / n)
    local extra = inner - base * n
    for i = 1, n do
        local w = base + ((i <= extra) and 1 or 0)
        segs[i] = { x = x * px, w = w * px }
        x = x + w + step
    end
    return px, Wp * px, Hp * px, segs, segH * px, top * px, shared
end

-- (no group at all: a copy of the default look, so the options can still read it)
local fallbackStyle
function NS.StyleOf(groupID)
    local g = db().groups[groupID] or db().groups[NS.FirstGroup() or ""]
    if g then return g.style end
    fallbackStyle = fallbackStyle or NS.CopyTable(NS.DEFAULTS.style)
    return fallbackStyle
end

-- the group named `name` in a spec, else its first group
function NS.MatchGroup(tag, name)
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = db().groups[gid]
        if g and g.name == name then return gid end
    end
    return NS.FirstGroup(tag)
end

-- NS.holdRebuild: set while adding many at once (one rebuild at the end)
local function RebuildIfCurrent(tag)
    if NS.holdRebuild then return end
    if NS.IsCurrentSpec(tag) and NS.Display.Rebuild then NS.Display.Rebuild() end
end

-- A new group starts with the look of `copyFrom` (or the defaults), a little
-- below it so the two don't overlap.
-- T-267: with no group to copy, a hand-made group starts from the default style (UI/Styles.lua
-- GroupStyle: its first slot of the bars display, else the plain defaults), out of combat only.
-- plain = true: the plain defaults, whatever the default style is (the builds that work the
-- style out themselves, and the extra resource groups). display: "icons" | "bars" (nil: "bars"), the
-- display the caller will give the group; any other value (e.g. "resources") is the plain defaults.
-- Returns the id and `styled`: true when the style came from the default style, whose sizes are
-- already those of this screen (the caller must not scale them again).
function NS.AddGroup(name, copyFrom, tag, plain, display)
    local order = NS.GroupIDs(tag)
    local src = copyFrom and db().groups[copyFrom]
    local pos = NS.CopyTable(src and src.pos or NS.DEFAULTS.pos)
    pos.y = (pos.y or 0) - 120
    local style, styled = src and src.style, false
    display = display or "bars"
    if not src and not plain and (display == "bars" or display == "icons") and NS.Styles and NS.Styles.GroupStyle then
        local ok, st = pcall(NS.Styles.GroupStyle, display)
        if ok then style, styled = st, st ~= nil else NS.Error("styles", st) end
    end
    local id = NewGroup((name and name ~= "") and name or ("Group " .. (#order + 1)), pos, style)
    order[#order + 1] = id
    RebuildIfCurrent(tag)
    return id, styled
end

-- (T-361) The options' one way to make a group by hand ("+ New group", "+ Make a ... group", "Debuffs on
-- me"). kind: "bars" | "icons" | "resources" | "text" (nil: "bars"); copyFrom: a group to copy the look from (its
-- sizes and display are kept as they are). With nothing to copy the new group starts from the default
-- style (My style: its sizes are this screen's already) or else the plain defaults scaled to this screen
-- (NS.Looks.ScaleStyle), gets display = kind, and a resource group gets its own height / spacing and the
-- name "Resources". The bars are rebuilt once, after the style is set (a spec that is not the current one
-- has nothing to rebuild), so the caller can select the group at once. Returns the new group's id,
-- or nil when making it failed (logged in NS.Error; callers select nothing then).
-- (T-754) kind "text": the cooldown text lines, named "Cooldowns", from the plain defaults: lines 18 high and 200 wide
-- (this screen's sizes), 2 apart, icon on, whole seconds ("12"), lines only while cooling down (hideIdle + collapse).
local function MakeHeld(tag, kind, copyFrom)
    local resources, text = kind == "resources", kind == "text"
    local src = copyFrom and db().groups[copyFrom]
    local gid, styled = NS.AddGroup(resources and "Resources" or text and "Cooldowns" or nil, copyFrom, tag, resources or text, kind)
    if not src then
        local ok, err = pcall(function()
            local st = db().groups[gid].style
            if not styled then NS.Looks.ScaleStyle(st) end    -- from the defaults: the sizes of this screen
            st.display = kind
            if resources then
                st.height, st.spacing, st.pipGap = NS.Looks.Scaled(12, NS.Looks.ScreenFactor(), "height"), 6, 2
            elseif text then
                local k = NS.Looks.ScreenFactor()
                st.height, st.width, st.spacing = NS.Looks.Scaled(18, k, "height"), NS.Looks.Scaled(200, k, "width"), 2
                st.showIcon, st.hideIdle, st.collapse, st.timeFormat = true, true, true, "dec0"
            end
        end)
        if not ok then NS.Error("newgroup", err) end      -- (the group exists: it keeps the style it has)
    end
    return gid
end

function NS.NewGroup(tag, kind, copyFrom)
    local held = NS.holdRebuild
    NS.holdRebuild = true                      -- AddGroup would rebuild before the style is set
    local ok, gid = pcall(MakeHeld, tag, kind or "bars", copyFrom)
    NS.holdRebuild = held                      -- always put back, also after an error
    if not ok then NS.Error("newgroup", gid) return nil end
    RebuildIfCurrent(tag)
    return gid
end

-- A spec's last group can't go; its bars move to the spec's first group.
-- (the last group can go too: its auras go with it)
function NS.RemoveGroup(id, tag)
    local order = NS.GroupIDs(tag)
    local found = false
    for i, gid in ipairs(order) do
        if gid == id then
            table.remove(order, i)
            found = true
            break
        end
    end
    if not found then return false end
    db().groups[id] = nil
    local bars = NS.SpecData(tag).bars
    for i = #bars, 1, -1 do
        local b = bars[i]
        if rawget(b, "group") == id then
            if order[1] then rawset(b, "group", order[1]) else table.remove(bars, i) end
        end
    end
    RebuildIfCurrent(tag)
    return true
end

----------------------------------------------------------------------------
-- Bars
----------------------------------------------------------------------------

-- Where a bar gets its aura from:
--   "target" your debuff on your target
--   "player" your buff on yourself
--   "cooldown" the spell's cooldown: fills up while recovering, full = ready
--   "totem"  a summon the game counts as a totem (Demonic Tyrant, Dreadstalkers)
--   "item"   an item's cooldown and count, or an equipment slot (trinkets)
--   "selfdebuff" a chosen debuff on you, whoever cast it (T-178)
-- (T-174: the old source "cdm", a copy of the Cooldown Manager's own Tracked Bar,
-- is gone: NS.FixCdmBar turns such a bar in old data and imports into one of these)
NS.SOURCES = { "target", "player", "cooldown", "totem", "item", "selfdebuff" }

-- (T-365) The shared choice lists, { label, saved value } in display order (read-only: callers must not
-- change them). UI/Unlock.lua's anchor-point menus, the Grow menu and the Options group pages' grow
-- pickers all read these, so a choice is added in one place.
-- the nine anchor points (frame points, "My point" / "Their point")
NS.ANCHOR_POINTS = {
    { "Top left", "TOPLEFT" }, { "Top", "TOP" }, { "Top right", "TOPRIGHT" },
    { "Left", "LEFT" }, { "Center", "CENTER" }, { "Right", "RIGHT" },
    { "Bottom left", "BOTTOMLEFT" }, { "Bottom", "BOTTOM" }, { "Bottom right", "BOTTOMRIGHT" },
}
NS.ANCHOR_POINT_NAME = {}
for _, e in ipairs(NS.ANCHOR_POINTS) do NS.ANCHOR_POINT_NAME[e[2]] = e[1] end
-- grow directions: vertical (bars, rows of icons) and horizontal (icons in a row, columns); *_CENTER adds
-- "From the center" (icons only)
NS.GROW_V = { { "Down", "DOWN" }, { "Up", "UP" } }
NS.GROW_H = { { "Right", "RIGHT" }, { "Left", "LEFT" } }
NS.GROW_V_CENTER = { { "Down", "DOWN" }, { "Up", "UP" }, { "From the center", "CENTER" } }
NS.GROW_H_CENTER = { { "Right", "RIGHT" }, { "Left", "LEFT" }, { "From the center", "CENTER" } }

local function ClassData(tag)
    local d = db()
    local k = ClassKey(tag)
    d.classes[k] = d.classes[k] or { bars = {} }
    return d.classes[k]
end

local function SharedByUID(tag)
    local map = {}
    for _, b in ipairs(ClassData(tag).bars) do
        if b.uid then map[b.uid] = b end
    end
    return map
end

-- a link reads like the shared bar, but keeps its own group
local function Link(stub, shared)
    return setmetatable(stub, {
        shared = shared,
        __index = shared,
        __newindex = function(t, k, v)
            if k == "group" or k == "ref" then rawset(t, k, v) else shared[k] = v end
        end,
    })
end

function NS.IsShared(cfg)
    local mt = getmetatable(cfg)
    return mt ~= nil and mt.shared ~= nil
end

local function Underlying(cfg)
    local mt = getmetatable(cfg)
    return mt and mt.shared or cfg
end

-- fields added by later versions, written onto the real bar
local function Upgrade(b)
    if not b.spellIDs then b.spellIDs = { b.spellID } end
    if b.mineOnly == nil then b.mineOnly = true end
    -- a bar with no source (an old save or import) or the removed source "cdm" gets
    -- the one rule: totem for a summon, target for a debuff, else player
    if b.source == nil or b.source == "cdm" then
        NS.FixCdmBar(b)
        if b.source == nil or b.source == "cdm" then b.source = "player" end   -- (no Catalog yet)
    end
    -- 0.7: target debuffs flag their refresh window unless switched off
    if b.pandemic == nil then b.pandemic = b.source == "target" end
end

-- A spec's bar list (links resolved). Default: the spec being played.
function NS.BarList(tag)
    local spec = NS.SpecData(tag)
    local shared = SharedByUID(tag)
    local list = spec.bars
    for i = #list, 1, -1 do
        local b = list[i]
        local ref = rawget(b, "ref")
        if ref then
            local sh = shared[ref]
            if not sh then
                table.remove(list, i)          -- its shared bar was removed
            elseif not NS.IsShared(b) then
                Link(b, sh)
            end
        end
    end
    for _, b in ipairs(list) do
        Upgrade(Underlying(b))
        NS.GroupOf(b, tag)
    end
    return list
end

-- The same Cooldown Manager entry, or the same lone spell, is added once.
local function SameBar(b, entry)
    -- a charge spell's resource bar is another bar than the spell's icon
    if (b.charges == true) ~= (entry.charges == true) then return false end
    if entry.slot then return b.slot == entry.slot end
    if entry.itemID then return b.itemID == entry.itemID end
    if b.slot or b.itemID then return false end
    if entry.id then return b.id == entry.id end
    return b.id == nil and b.spellID == entry.spellID
end

-- group (optional): only a bar in that group counts
function NS.HasBar(entry, tag, group)
    for _, b in ipairs(NS.BarList(tag)) do
        if SameBar(b, entry) and (group == nil or NS.GroupOf(b, tag) == group) then return true end
    end
    return false
end

-- (T-758) true when a bar or icon group (not a text group: a text group is only another view of the cooldown) holds the entry
function NS.HasPlainBar(entry, tag)
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        if NS.StyleOf(gid).display ~= "text" and NS.HasBar(entry, tag, gid) then return true end
    end
    return false
end

-- entry: a NS.Catalog entry. kind: the Catalog list it came from ("bars" and
-- "buffs" make aura bars; Essential / Utility make cooldown bars), or nil for a
-- bare spell ID. group: where it goes (default: first).
-- opts (optional, nothing changes without it):
--   again  true: refuse only when the SAME group already has the aura (not the
--          spec), so one aura can be an icon in one group and a resource bar in
--          another.
--   source "player" | "target": the source the bar gets, instead of the one worked out
--   maxRule true: the bar gets cfg.maxRule (nil by default; see NS.MaxStacks)
function NS.AddBar(entry, kind, group, tag, opts)
    if not entry then return end
    opts = type(opts) == "table" and opts or nil
    local gid = (group and NS.HasGroup(group, tag)) and group or NS.FirstGroup(tag)
    if opts and opts.again then
        if gid and NS.HasBar(entry, tag, gid) then return end
    elseif NS.HasBar(entry, tag) then
        return
    end
    local source
    if opts and (opts.source == "player" or opts.source == "target" or opts.source == "selfdebuff" or (opts.source == "cooldown" and opts.charges)) then
        source = opts.source
    elseif kind == "item" or entry.itemID or entry.slot then
        source = "item"
    elseif kind == "essential" or kind == "utility" or entry.cooldownLike then
        source = "cooldown"
    elseif entry.summon and (kind == "bars" or kind == "buffs" or kind == nil) then
        -- a known summon (Catalog C.SUMMONS) fills a totem slot: the totem
        -- source, with the Cooldown Manager on or off. Before "harmful": the game
        -- calls a summon harmful, but it leaves no debuff on the target.
        source = "totem"
    elseif entry.harmful then
        source = "target"
    else
        -- a buff on the player (also an entry of the Tracked Bars list, kind "bars")
        source = "player"
    end
    local ids = {}
    for i, v in ipairs(entry.spellIDs or { entry.spellID }) do ids[i] = v end
    local list = NS.BarList(tag)
    list[#list + 1] = {
        id = entry.id, name = entry.name, spellID = entry.spellID, castID = entry.castID, spellIDs = ids, icon = entry.icon,
        itemID = entry.itemID, slot = entry.slot,
        -- opts.maxRule: see NS.MaxStacks
        maxRule = opts and opts.maxRule or nil,
        -- opts.charges: a charge spell's resource bar (nil by default; see NS.MaxStacks)
        charges = opts and opts.charges or nil,
        catID = entry.catID, equipSlot = entry.equipSlot, groupBuff = entry.groupBuff,
        -- a group buff is cast by anyone in the group: no "mine only" filter
        -- a debuff on you comes from anyone: "Only mine" off
        source = source, mineOnly = (source ~= "selfdebuff") and not entry.groupBuff,
        -- your target debuffs flag their refresh window by default
        pandemic = source == "target",
        -- nil with no group in the spec: NS.GroupOf makes one for it
        group = (group and NS.HasGroup(group, tag)) and group or NS.FirstGroup(tag),
        enabled = true, label = "", customColor = false, color = { 1, 0.8, 0.2, 1 },
    }
    -- T-182: a cooldown spell that puts a debuff on the target gets the gold swipe on the
    -- target while it is up; a debuff-only spell (no real cooldown) keeps its icon grey
    if source == "cooldown" and not (opts and opts.charges) then
        NS.GiveDebuffSwipe(list[#list], entry)
    end
    -- decided at import: the conversion never looks at it (a swipe the player removes stays off)
    if source == "cooldown" then list[#list].debuffChecked = true end
    RebuildIfCurrent(tag)
    return list[#list]
end

-- T-182: cfg.buffSwipe for a cooldown bar whose spell puts a debuff on the target:
-- { ids = the debuff's IDs, unit = "target", grey = true when the spell has no real
-- cooldown (its icon stays grey, the overlay lights it), auto = true: made by the
-- import / conversion }. Returns true when it set one. Never touches a bar that
-- has a buffSwipe already. Data only, out of combat.
function NS.GiveDebuffSwipe(cfg, entry)
    if type(cfg) ~= "table" or rawget(cfg, "buffSwipe") ~= nil or not NS.Catalog then return false end
    local ok, d = pcall(NS.Catalog.DebuffOf, entry)
    if not ok then NS.Error("debuff swipe lookup", d) end
    if not ok or type(d) ~= "table" or type(d.ids) ~= "table" or #d.ids == 0 then return false end
    cfg.buffSwipe = { ids = d.ids, unit = "target", grey = d.cooldown == false or nil, auto = true }
    return true
end

-- One-time conversion (Core.lua Prepare, version 10): a cooldown bar still exactly as
-- imported gets the debuff swipe. "As imported" = source "cooldown", made from a
-- Cooldown Manager entry (id), and none of buffSwipe, glowAura, showMissing, stackAura
-- set. A bar the answer can't be found for now (another spec's, the game not ready)
-- is left unmarked and looked at again; every other examined bar is marked
-- debuffChecked, so a swipe the player turned off never comes back.
-- Returns converted, undecided.
function NS.ConvertDebuffBars(p)
    local done, open = 0, 0
    NS.EachRawBar(p, function(b)
        if type(b) ~= "table" or rawget(b, "ref") ~= nil or rawget(b, "debuffChecked") then return end
        if rawget(b, "source") ~= "cooldown" or not rawget(b, "id") or rawget(b, "charges") then
            b.debuffChecked = true
            return
        end
        if rawget(b, "buffSwipe") or rawget(b, "glowAura") or rawget(b, "showMissing") or rawget(b, "stackAura") then
            b.debuffChecked = true
            return
        end
        local C = NS.Catalog
        if not C or not C.IsHarmful then open = open + 1 return end
        local harmful = C.IsHarmful(rawget(b, "castID") or rawget(b, "spellID") or 0)
        if not harmful then
            -- not a debuff spell for sure: nothing to do, ever
            b.debuffChecked = true
            return
        end
        if NS.GiveDebuffSwipe(b, b) then
            done = done + 1
            b.debuffChecked = true
        else
            open = open + 1     -- harmful, but the aura list is not readable for it now
        end
    end)
    return done, open
end

-- One bar made before summons had their own rule: a known summon (Catalog
-- C.SUMMONS) saved as an aura bar ("target" or "player") becomes a totem bar,
-- which shows the summon's timer instead of looking for an aura. Raw fields, links
-- are skipped; "cooldown" and "totem" bars stay. Also used on imported bars (T-174:
-- it first runs NS.FixCdmBar, so an imported bar of the removed source "cdm" or with
-- no source comes out as a totem, target or player bar there too).
function NS.FixSummonBar(b)
    local C = NS.Catalog
    if not (C and C.IsSummon) or type(b) ~= "table" or rawget(b, "ref") then return end
    NS.FixCdmBar(b)
    local src = rawget(b, "source")
    if (src == "target" or src == "player")
        and (C.IsSummon(rawget(b, "spellID")) or C.IsSummon(rawget(b, "castID"))) then
        rawset(b, "source", "totem")
        rawset(b, "pandemic", false)
    end
end

-- T-174: the source "cdm" (a copy of the Cooldown Manager's own Tracked Bar) is
-- gone. One raw bar (links are skipped; the shared bar a link points to is fixed
-- by itself) with no source or the source "cdm" gets the source its spell fits:
--   "totem" (pandemic off) when any spell ID or cast ID is a known summon (Catalog
--           C.SUMMONS; the game calls a summon harmful, but it leaves no debuff),
--   else "target" when the game says any of its spell IDs is harmful (pandemic on
--           unless the bar already says otherwise),
--   else "player".
-- b.id stays (SameBar uses it). Data only, safe in combat. Without the Catalog
-- nothing is changed and false is returned (Upgrade then falls back to "player",
-- Core.lua Prepare waits). true when the bar was changed.
function NS.FixCdmBar(b)
    local C = NS.Catalog
    if type(b) ~= "table" or rawget(b, "ref") then return false end
    local src = rawget(b, "source")
    if src ~= nil and src ~= "cdm" then return false end
    if not (C and C.IsSummon and C.IsHarmful) then return false end
    local ids = rawget(b, "spellIDs")
    local list = {}
    if type(ids) == "table" then for _, id in ipairs(ids) do list[#list + 1] = id end end
    local sid, cid = rawget(b, "spellID"), rawget(b, "castID")
    if #list == 0 and sid ~= nil then list[1] = sid end
    local summon = C.IsSummon(sid) or C.IsSummon(cid)
    local harmful = false
    for _, id in ipairs(list) do
        if C.IsSummon(id) then summon = true end
        if C.IsHarmful(id) then harmful = true end
    end
    if summon then
        rawset(b, "source", "totem")
        rawset(b, "pandemic", false)
    elseif harmful then
        rawset(b, "source", "target")
        if rawget(b, "pandemic") == nil then rawset(b, "pandemic", true) end
    else
        rawset(b, "source", "player")
    end
    return true
end

-- Runs fn on every raw bar of a profile: every spec's list and every class's
-- shared bars are looked at directly (no spec or class entry is made; the shared
-- bar a link points to is the one changed).
local function EachRawBar(p, fn)
    if type(p) ~= "table" then return end
    local function Each(list)
        if type(list) ~= "table" then return end
        for _, b in ipairs(list) do fn(b) end
    end
    if type(p.specs) == "table" then
        for _, spec in pairs(p.specs) do Each(type(spec) == "table" and spec.bars) end
    end
    if type(p.classes) == "table" then
        for _, cls in pairs(p.classes) do Each(type(cls) == "table" and cls.bars) end
    end
end

NS.EachRawBar = EachRawBar

-- One-time repair (Core.lua Prepare, flag summonsFixed83) of a profile's bars.
function NS.RepairSummonBars(p)
    EachRawBar(p, NS.FixSummonBar)
end

-- One-time migration (Core.lua Prepare, version 9) of a profile's bars: the removed
-- source "cdm" and a missing source become totem, target or player (NS.FixCdmBar).
function NS.RepairCdmBars(p)
    EachRawBar(p, NS.FixCdmBar)
end

-- every spec of the class, with its list (resolved)
local function EachClassSpec(tag, fn)
    for _, s in ipairs(NS.SpecList()) do
        if ClassKey(s.tag) == ClassKey(tag) then fn(s.tag, NS.BarList(s.tag)) end
    end
end

local function RemoveShared(tag, uid)
    local cls = ClassData(tag)
    for i = #cls.bars, 1, -1 do
        if cls.bars[i].uid == uid then table.remove(cls.bars, i) end
    end
    EachClassSpec(tag, function(_, list)
        for i = #list, 1, -1 do
            if rawget(list[i], "ref") == uid then table.remove(list, i) end
        end
    end)
end

-- Removing a shared bar removes it from every spec.
function NS.RemoveBar(index, tag)
    local list = NS.BarList(tag)
    local b = list[index]
    if not b then return end
    if NS.IsShared(b) then
        RemoveShared(tag, rawget(b, "ref"))
    else
        table.remove(list, index)
    end
    if NS.Display.Rebuild then NS.Display.Rebuild() end
end

-- Moves bar `from` next to bar `target` (before it, or after it), or to the
-- end of group `gid` when target is nil, and puts it in that group.
function NS.MoveBarTo(tag, from, target, after, gid)
    local list = NS.BarList(tag)
    local item = list[from]
    if not item or from == target then return from end
    table.remove(list, from)
    local pos
    if target then
        if from < target then target = target - 1 end
        pos = after and target + 1 or target
    else
        -- just after the group's last bar, or at the end
        pos = #list + 1
        for i = #list, 1, -1 do
            if NS.GroupOf(list[i], tag) == gid then
                pos = i + 1
                break
            end
        end
    end
    table.insert(list, pos, item)
    if gid then item.group = gid end
    RebuildIfCurrent(tag)
    return pos
end

-- a plain, independent copy of a bar (shared or not)
local function PlainCopy(cfg)
    local c = NS.CopyTable(Underlying(cfg))
    c.uid = nil
    c.ref = nil
    c.group = rawget(cfg, "group")
    return c
end

-- Shares a spec's bar with every spec of the class, or makes it this spec's
-- own again (the other specs then lose it).
function NS.SetShared(index, tag, on)
    local list = NS.BarList(tag)
    local b = list[index]
    if not b or NS.IsShared(b) == on then return end
    local d = db()
    if on then
        local uid = "b" .. d.nextUID
        d.nextUID = d.nextUID + 1
        local groupName = (NS.Group(NS.GroupOf(b, tag)) or {}).name
        b.uid = uid
        local group = b.group
        b.group = nil
        table.insert(ClassData(tag).bars, b)
        list[index] = Link({ ref = uid, group = group }, b)
        EachClassSpec(tag, function(other, otherList)
            if Key(other) ~= Key(tag) then
                otherList[#otherList + 1] = Link({ ref = uid, group = NS.MatchGroup(other, groupName) }, b)
            end
        end)
    else
        local copy = PlainCopy(b)
        local uid = rawget(b, "ref")
        RemoveShared(tag, uid)
        table.insert(list, math.min(index, #list + 1), copy)
    end
    if NS.Display.Rebuild then NS.Display.Rebuild() end
end

-- Copies a bar into another spec (into the group of the same name there).
-- Returns false when that spec already has it.
function NS.CopyBarTo(cfg, fromTag, toTag)
    if Key(fromTag) == Key(toTag) then return false end
    if NS.IsShared(cfg) then return false end      -- it's already there
    local c = PlainCopy(cfg)
    if NS.HasBar(c, toTag) then return false end
    local groupName = (NS.Group(NS.GroupOf(cfg, fromTag)) or {}).name
    c.group = NS.MatchGroup(toTag, groupName)
    local list = NS.BarList(toTag)
    list[#list + 1] = c
    RebuildIfCurrent(toTag)
    return true
end

function NS.CopyAllBars(fromTag, toTag)
    local n = 0
    for _, b in ipairs(NS.BarList(fromTag)) do
        if NS.CopyBarTo(b, fromTag, toTag) then n = n + 1 end
    end
    return n
end

----------------------------------------------------------------------------
-- For import / export (Profiles.lua)
----------------------------------------------------------------------------

NS.NewGroupRecord = NewGroup      -- (name, pos, style): the data of a group only (profile import); NS.NewGroup is the options' maker
NS.PlainCopy = PlainCopy
NS.ClassData = ClassData

function NS.NewUID()
    local d = db()
    local uid = "b" .. d.nextUID
    d.nextUID = d.nextUID + 1
    return uid
end

-- (T-834, design T-833 §1.4) The only allocator of debuff counter uids ("dc" so one never equals a bar's "b" uid).
-- nextUID is the next free number, shared with the bars: take it, then move it on. d = the profile (NS.db).
function NS.NewCounterUID(d)
    local uid = "dc" .. d.nextUID
    d.nextUID = d.nextUID + 1
    return uid
end

-- the shared bars of the class, in order
function NS.SharedBars(tag) return ClassData(tag).bars end

----------------------------------------------------------------------------
-- Setup
----------------------------------------------------------------------------

-- (T-834, design T-833 §1.4) version 16: the single Doom counter (d.debuffCount) becomes entry 1 of Demonology's
-- debuff counter list, d.debuffCounters["92"]. The key is the spec TAG (NS.SpecKey: Warlock 9 * 10 + spec 2), like
-- every spec-keyed part of the profile, never the specID 266. Prepare (Core.lua) runs every profile, fresh ones too,
-- through the steps up to 15 before Merge and this, so Merge can't write 16 first and a fresh profile is seeded here
-- once. Idempotent: the seed only fills an empty list, so a deleted Doom entry stays deleted once the version is 16.
-- Merge wrote the old defaults into every saved debuffCount (iconSize 36, numberSize 18, pos CENTER 0,-120), so a
-- value is copied only when it differs from them: nil keeps meaning "the default". Spell IDs as in Catalog.lua
-- NS.DEBUFF_COUNT[266] (a literal: the Catalog may not be loaded when Prepare runs).
local OLD_ICON_SIZE, OLD_NUMBER_SIZE = 36, 18

-- the old default pos, a KEYED table { point, relTo, relPoint, x, y } (DebuffCountFrame D.pos); a non-table is the default
local function OldDefaultPos(pos)
    if type(pos) ~= "table" then return true end
    return pos.point == "CENTER" and pos.relPoint == "CENTER" and pos.x == 0 and pos.y == -120
        and (pos.relTo == nil or pos.relTo == "UIParent")
end

local function MigrateDebuffCounters(d)
    if (d.version or 0) >= 16 then return end
    local old = type(d.debuffCount) == "table" and d.debuffCount or {}
    if type(d.debuffCounters) ~= "table" then d.debuffCounters = {} end
    local list = d.debuffCounters["92"]
    if type(list) ~= "table" then
        list = {}
        d.debuffCounters["92"] = list
    end
    if #list == 0 then
        local e = { uid = NS.NewCounterUID(d), spellIDs = { 460553, 603, 460551 }, icon = 136122,
            enabled = old.enabled ~= false }
        if type(old.iconSize) == "number" and old.iconSize ~= OLD_ICON_SIZE then e.iconSize = old.iconSize end
        if type(old.numberSize) == "number" and old.numberSize ~= OLD_NUMBER_SIZE then e.numberSize = old.numberSize end
        if not OldDefaultPos(old.pos) then e.pos = NS.CopyTable(old.pos) end
        list[1] = e
    end
    d.debuffCount = nil
    d.version = 16
end

-- 0.4-0.7 kept one set of groups for every spec: it becomes the template
-- (the first spec to load claims those very groups, the others copy them).
function NS.DataInit(d)
    d.classes = d.classes or {}
    d.nextUID = d.nextUID or 1
    MigrateDebuffCounters(d)
    if d.groupOrder and #d.groupOrder > 0 and not d.template then
        local t = { groups = {} }
        for _, id in ipairs(d.groupOrder) do
            local g = d.groups[id]
            if g then
                t.groups[#t.groups + 1] = { id = id, name = g.name, pos = NS.CopyTable(g.pos or NS.DEFAULTS.pos),
                    style = NS.CopyTable(g.style or NS.DEFAULTS.style) }
            end
        end
        d.template = t
        d.groupOrder = {}
    end
    for _, g in pairs(d.groups) do
        g.pos = g.pos or NS.CopyTable(NS.DEFAULTS.pos)
        g.style = g.style or {}
        NS.Merge(g.style, NS.DEFAULTS.style)
    end
end
