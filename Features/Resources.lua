-- Resources: the player's power bar and class resource (combo points, holy power, chi, soul shards, arcane charges, essence, runes).
-- Owner: Tracker (Features/). Load: core, after Render\Bars.lua.
-- Must not: read or compare a secret power value (StatusBar sinks only), write saved settings.
-- Power values can be secret (12.x): they are never read or compared here.
-- They go straight into StatusBar sinks, which take secret Quantity values:
--   power bar   : SetMinMaxValues(0, max) + SetValue(current)
--   segment i   : SetMinMaxValues((i - 1) * mod, i * mod) + SetValue(current),
--                 so the game fills each segment C-side (full, partial, empty)
-- Only plain values decide the layout (how many segments): a secret maximum
-- falls back to the last plain one, or the resource's usual maximum.
-- Settings: NS.db.resources (profile). Movers: unlock mode (Unlock.lua).
local ADDON, NS = ...

local R = {}
NS.Resources = R

local WHITE = "Interface\\Buttons\\WHITE8X8"
local PT = Enum and Enum.PowerType or {}
local SMOOTH = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut
local issecret = issecretvalue or function() return false end

local function DB() return NS.db.resources end

-- (T-536) The blocks that only one class uses are their own files, loaded for that class only (Features/Res_Souls.lua
-- Demon Hunter, Res_DoomBar.lua shaman, Res_Runes.lua Death Knight, Res_Salvo.lua mage). Each registers here:
--   R.CLASSRES[key] = { Build(F), LayoutBar(E, c, W, H, b, px), Layout(E, c, s, show), Update(...), Active(on),
--                       Prepare(), Paint(...), DebugView() }   (only the functions the block has)
-- Keys: souls, doomwinds, salvo, runes. A missing entry means "not this class": every call below is guarded. The
-- files take the helpers they need from R.ClassResParts() (end of this file).
local CLASSRES = {}
R.CLASSRES = CLASSRES
local function UpdateRes(key)
    local X = CLASSRES[key]
    if X and X.Update then X.Update() end
end

----------------------------------------------------------------------------
-- What the player has
----------------------------------------------------------------------------

local function SpecIndex()
    local SI = C_SpecializationInfo
    local s = SI and SI.GetSpecialization and SI.GetSpecialization()
    if s == nil and GetSpecialization then s = GetSpecialization() end
    return s
end

-- the class resource shown as segments, or nil
-- forSpec: a spec index to ask about (default: the one played). Druids
-- asked about another spec: they can have combo points (cat form).
function R.ClassPower(forSpec)
    local _, class = UnitClass("player")
    local spec = forSpec or SpecIndex()
    if class == "ROGUE" then return PT.ComboPoints end
    if class == "DRUID" then
        if forSpec then return PT.ComboPoints end
        -- combo points while in cat form (energy is the shown power then)
        if UnitPowerType("player") == PT.Energy then return PT.ComboPoints end
        return nil
    end
    if class == "PALADIN" then return PT.HolyPower end
    if class == "MONK" and spec == 3 then return PT.Chi end
    if class == "WARLOCK" then return PT.SoulShards end
    if class == "MAGE" and spec == 1 then return PT.ArcaneCharges end
    if class == "EVOKER" then return PT.Essence end
    if class == "DEATHKNIGHT" then return PT.Runes end
    return nil
end

-- Specs whose main power is not mana but that still have a mana pool, as
-- Blizzard's AlternatePowerBar.lua lists them: Balance druid (spec 1), Shadow
-- priest (3), Elemental shaman (1). A spec is a fixed list, never a form.
local MANA_SPECS = { DRUID = 1, PRIEST = 3, SHAMAN = 1 }

-- Does the player's spec have the extra mana bar at all (the spec played, or
-- forSpec: a spec index of this class)?
function R.HasExtraMana(forSpec)
    local _, class = UnitClass("player")
    local want = MANA_SPECS[class]
    return want ~= nil and (forSpec or SpecIndex()) == want
end

-- Shown now: the extra mana bar is for specs whose main power is not mana, and
-- never a second mana bar when the power bar already shows mana (a druid out
-- of form, a priest or shaman whose main power is mana for a moment).
-- UnitPowerType returns plain numbers.
function R.WantsExtraMana()
    if not R.HasExtraMana() then return false end
    return UnitPowerType("player") ~= PT.Mana
end

-- Brewmaster monk (spec 1): the Stagger bar
function R.HasStagger(forSpec)
    local _, class = UnitClass("player")
    return class == "MONK" and (forSpec or SpecIndex()) == 1
end

-- Devourer Demon Hunter (spec 3): the Soul Fragments bar (stacks towards Void
-- Metamorphosis; no talent needed). forSpec as for HasStagger.
function R.HasSouls(forSpec)
    local _, class = UnitClass("player")
    return class == "DEMONHUNTER" and (forSpec or SpecIndex()) == 3
end

-- Arcane Mage (spec 1): the Arcane Salvo bar (the stacks of the buff 1242974, one smooth
-- bar; no talent asked, like the Soul Fragments bar). forSpec as for HasStagger.
function R.HasSalvo(forSpec)
    local _, class = UnitClass("player")
    return class == "MAGE" and (forSpec or SpecIndex()) == 1
end

-- Enhancement shaman with Ascendance and a talent that gives the proc signal
-- (DoomWinds.lua): the Doom Winds bar. forSpec: a spec index of this class; the
-- talents can only be read for the spec played, so another spec counts by its index.
function R.HasDoomWinds(forSpec)
    local _, class = UnitClass("player")
    if class ~= "SHAMAN" then return false end
    local cur = SpecIndex()
    if (forSpec or cur) ~= 2 then return false end
    if forSpec and forSpec ~= cur then return true end
    local DW = NS.DoomWinds
    return DW ~= nil and DW.Available() == true
end

-- (T-530) DoomWinds.lua / Dominion.lua load only for their class; for the others a bar that is built anyway (a group
-- anchored to it, a sample) uses these numbers, the same as the files' CFG (keep them equal).
local OFF_DOOM = { deck = { size = 600, procs = 3 }, since = { full = 100, marks = { 20, 60 }, due = 60 } }
local function DoomCFG()
    local DW = NS.DoomWinds
    return DW and DW.CFG or OFF_DOOM
end
local function DoomMode()
    local DW = NS.DoomWinds
    if DW then return DW.Get().mode end
    local _, _, _, t = GetBuildInfo()
    return (type(t) == "number" and t >= 120200) and "since" or "deck"
end
R.DoomMode = DoomMode      -- the game version's rule, also when DoomWinds.lua is not loaded (Preview, Welcome)

-- Demonology warlock with one of the Dominion of Argus talents (Dominion.lua): the
-- Dominion of Argus bar. forSpec as for HasDoomWinds.
function R.HasDominion(forSpec)
    local _, class = UnitClass("player")
    if class ~= "WARLOCK" then return false end
    local cur = SpecIndex()
    if (forSpec or cur) ~= 2 then return false end
    if forSpec and forSpec ~= cur then return true end
    local DM = NS.Dominion
    return DM ~= nil and DM.Available() == true
end

-- Per spec on / off: specOff[tag] = { power = true, class = true } turns a
-- bar off for that spec (nothing stored: on). tag: NS.SpecKey(), default the spec played.
function R.SpecOn(key, tag)
    local off = DB().specOff
    local t = off and off[tag or NS.SpecKey()]
    return not (t and t[key])
end

function R.SetSpecOn(key, tag, on)
    local s = DB()
    s.specOff = s.specOff or {}
    local t = s.specOff[tag] or {}
    t[key] = (not on) or nil
    s.specOff[tag] = next(t) and t or nil
    R.Layout()
end

-- usual maxima, for a login or a fight where the real one is secret
local USUAL_MAX = {}
if PT.ComboPoints then
    USUAL_MAX[PT.ComboPoints] = 5
    USUAL_MAX[PT.HolyPower] = 5
    USUAL_MAX[PT.Chi] = 5
    USUAL_MAX[PT.SoulShards] = 5
    USUAL_MAX[PT.ArcaneCharges] = 4
    USUAL_MAX[PT.Essence] = 5
    USUAL_MAX[PT.Runes] = 6
end
local lastMax = {}

local function Plain(v) return not issecret(v) and v ~= nil end

-- segment count and the raw units per segment (soul shards: 10 per shard)
local function Segments(pt)
    if pt == PT.Runes then return 6, 1 end
    local mx = UnitPowerMax("player", pt)
    if Plain(mx) and mx > 0 then lastMax[pt] = mx end
    local n = lastMax[pt] or USUAL_MAX[pt] or 5
    local mod = 1
    if UnitPowerDisplayMod then
        local ok, m = pcall(UnitPowerDisplayMod, pt)
        if ok and Plain(m) and m > 1 then mod = m end
    end
    return math.max(1, math.min(10, n)), mod
end

-- nicer than the default unit-frame colours for flat bars; anything missing
-- comes from the game's PowerBarColor
local POWER_COLORS = {
    MANA = { 0.18, 0.47, 1.00 }, RAGE = { 0.90, 0.20, 0.20 }, FOCUS = { 1.00, 0.55, 0.25 },
    ENERGY = { 1.00, 0.86, 0.25 }, RUNIC_POWER = { 0.00, 0.82, 1.00 }, LUNAR_POWER = { 0.30, 0.52, 0.90 },
    MAELSTROM = { 0.00, 0.50, 1.00 }, INSANITY = { 0.55, 0.20, 0.90 }, FURY = { 0.79, 0.26, 0.99 },
    PAIN = { 1.00, 0.61, 0.00 },
}
local CLASS_COLORS = {}
if PT.ComboPoints then
    CLASS_COLORS[PT.ComboPoints] = { 1.00, 0.82, 0.20 }
    CLASS_COLORS[PT.HolyPower] = { 0.98, 0.88, 0.45 }
    CLASS_COLORS[PT.Chi] = { 0.45, 0.95, 0.80 }
    CLASS_COLORS[PT.SoulShards] = { 0.64, 0.44, 0.92 }
    CLASS_COLORS[PT.ArcaneCharges] = { 0.35, 0.60, 1.00 }
    CLASS_COLORS[PT.Essence] = { 0.30, 0.85, 0.78 }
end
local RUNE_COLORS = { { 0.90, 0.22, 0.25 }, { 0.30, 0.65, 1.00 }, { 0.40, 0.85, 0.30 } }   -- blood, frost, unholy

local function PowerColor(token, pt)
    local c = POWER_COLORS[token]
    if c then return c[1], c[2], c[3] end
    local p = PowerBarColor and (PowerBarColor[token] or PowerBarColor[pt])
    if p and p.r then return p.r, p.g, p.b end
    return 0.3, 0.6, 1
end

local function ClassColor(pt)
    if pt == PT.Runes then
        local c = RUNE_COLORS[SpecIndex() or 1] or RUNE_COLORS[1]
        return c[1], c[2], c[3]
    end
    local c = CLASS_COLORS[pt]
    if c then return c[1], c[2], c[3] end
    return 1, 0.82, 0.2
end

-- for the list of what a spec can show (ResourceChoices.lua): the colours and the
-- segment count the real bars use
R.PowerRGB = PowerColor
R.ClassRGB = ClassColor
R.Segments = Segments

-- (T-529) R.ClassSample, the options preview's class-bar sample, is in UI/Samples.lua (Options part)

----------------------------------------------------------------------------
-- Frames
----------------------------------------------------------------------------

R.frames = {}

local function Bordered(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.border = NS.Outline(f)
    f.border:SetAllPoints()
    f.border:SetTexture(WHITE)
    f.sb = CreateFrame("StatusBar", nil, f)
    f.bg = f.sb:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    return f
end

-- T-296: the fill texture of a resource bar: the bar's own `texture` (resources[key].texture, an LSM
-- statusbar name) when it is set and not "", else the shared resources.texture. key: "power", "class"
-- ("classpt", the class bar's per-point layers, is the same), "mana", "stagger", "souls", "salvo",
-- "doomwinds" or "dominion". Nothing is saved by default: nil means "the shared texture".
function R.TextureOf(key)
    local s = DB()
    if key == "classpt" then key = "class" end
    local c = key and s and s[key]
    local t = type(c) == "table" and c.texture or nil
    if type(t) == "string" and t ~= "" then return t end
    return s and s.texture
end

-- b: the border in UI units (already a whole number of pixels); key: the bar (R.TextureOf)
local function StyleBordered(f, s, w, h, b, key)
    f:SetSize(math.max(1, w), math.max(1, h))
    f.border:ClearAllPoints()
    f.border:SetAllPoints()
    f.border:SetThickness(b)
    f.border:SetShown(b > 0)
    f.border:SetVertexColor(unpack(s.borderColor))
    f.sb:ClearAllPoints()
    f.sb:SetPoint("TOPLEFT", b, -b)
    f.sb:SetPoint("BOTTOMRIGHT", -b, b)
    f.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", key and R.TextureOf(key) or s.texture))
    f.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    f.bg:SetVertexColor(unpack(s.bgColor))
end

-- a bar's own text offsets (settings textX / textY, plain numbers; missing = 0)
local function TextOffset(c)
    local x = type(c) == "table" and c.textX
    local y = type(c) == "table" and c.textY
    if type(x) ~= "number" or x ~= x then x = 0 end
    if type(y) ~= "number" or y ~= y then y = 0 end
    return x, y
end

local function SetFont(fs, s, size) NS.Media.SetFont(fs, s.font, size, s.outline) end

local FRAME_NAMES = {
    power = "MyAuraBars_PowerBar", class = "MyAuraBars_ClassResource",
    mana = "MyAuraBars_ExtraManaBar", stagger = "MyAuraBars_StaggerBar",
    doomwinds = "MyAuraBars_DoomWindsBar", dominion = "MyAuraBars_DominionBar",
    souls = "MyAuraBars_SoulsBar", salvo = "MyAuraBars_SalvoBar",
}

-- the resources with an automatic place and nothing built while off
local AUTO = { mana = true, stagger = true, doomwinds = true, dominion = true, souls = true, salvo = true }

-- The root frame of a resource bar: the real bar (a named child of UIParent, clamped, strata
-- MEDIUM) or an options sample (an unnamed child of parent; T-250: the same builders below).
local function MakeAnchor(key, parent, name, real)
    local a = CreateFrame("Frame", name, parent)
    if real then
        a:SetFrameStrata("MEDIUM")
        a:SetClampedToScreen(true)
    end
    a:SetSize(200, 12)
    return { key = key, anchor = a }
end

local function Anchor(key)
    local F = R.frames[key]
    if F then return F end
    F = MakeAnchor(key, UIParent, FRAME_NAMES[key] or "MyAuraBars_ClassResource", true)
    R.frames[key] = F
    return F
end

-- a one-bar resource: the power bar, the extra mana bar, the Stagger bar, the Doom Winds bar
-- F: the object (R.frames[key], or a sample's); real: the real bar (hidden until R.Layout shows it)
local function BuildBarOn(F, key, real)
    if F.bar then return F end
    F.bar = Bordered(F.anchor)
    F.bar:SetAllPoints()
    local textOn = F.bar.sb
    if key == "power" or key == "mana" then
        -- lines (T-202) sit above the fill, buff tints and all, and under the text
        F.linesHolder = CreateFrame("Frame", nil, F.bar)
        F.linesHolder:SetAllPoints(F.bar.sb)
        F.linesHolder:SetFrameLevel(F.bar:GetFrameLevel() + 30)
        textOn = CreateFrame("Frame", nil, F.bar)
        textOn:SetAllPoints(F.bar.sb)
        textOn:SetFrameLevel(F.bar:GetFrameLevel() + 40)
    end
    F.text = textOn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    F.text:SetPoint("CENTER", F.bar.sb, "CENTER")
    local X = CLASSRES[key]        -- (T-536) the class block's own parts (Doom Winds: count, chance, marks, lines)
    if X and X.Build then X.Build(F) end
    -- the extra bars are shown by R.Layout only when on: a frame built because a
    -- group is anchored to it (unlock Resolve) must stay hidden
    if real and AUTO[key] then F.anchor:Hide() end
    return F
end
local function BuildBar(key) return BuildBarOn(Anchor(key), key, true) end
local function BuildPower() return BuildBar("power") end

-- the class resource: one bordered segment per point
-- F: the object (R.frames.class, or a sample's: T-370)
local function BuildClassOn(F)
    F.segs = F.segs or {}
    if not F.linesHolder then
        -- the lines (T-202): above the fill and any buff tint, under the text
        F.linesHolder = CreateFrame("Frame", nil, F.anchor)
        F.linesHolder:SetAllPoints()
        F.linesHolder:SetFrameLevel(F.anchor:GetFrameLevel() + 30)
    end
    if not F.text then
        -- above the segments (their frames sit on the anchor)
        F.textHolder = CreateFrame("Frame", nil, F.anchor)
        F.textHolder:SetAllPoints()
        F.textHolder:SetFrameLevel(F.anchor:GetFrameLevel() + 40)
        F.text = F.textHolder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    end
    return F
end
local function BuildClass() return BuildClassOn(Anchor("class")) end

local function Seg(F, i)
    local seg = F.segs[i]
    if not seg then
        seg = Bordered(F.anchor)
        F.segs[i] = seg
    end
    return seg
end

-- The "one bar with dividers" look of the class resource (T-199): one bordered bar the size
-- of the segment row, its fill running over every point, a divider texture between the
-- points. Made the first time the look is used.
local function One(F)
    if not F.one then
        F.one = Bordered(F.anchor)
        F.one.divs = {}
    end
    return F.one
end

-- "bar" or "segments": what the class resource is drawn as. Runes always use segments (each
-- rune recharges on its own); a missing setting is "segments".
function R.ClassLook()
    local s = NS.db and NS.db.resources
    local c = s and s.class
    if not c or c.look ~= "bar" then return "segments" end
    local pt = R.ClassPower()
    if pt == PT.Runes then return "segments" end
    return "bar"
end

-- The class fill StatusBars, whichever look is drawn: the segments' or the one bar's. The
-- hook point for colours that apply to the class fill (amount colours, lines, buff colours).
local function ClassFills(F)
    if F.look == "bar" and F.one then return { F.one.sb } end
    local out = {}
    for i = 1, (F.n or 0) do
        if F.segs[i] then out[#out + 1] = F.segs[i].sb end
    end
    return out
end

-- the colour of the class fill(s)
local function ColourClassFill(F, r, g, b, a)
    -- (r, g, b, a may be secret colours from a curve: only handed to the bar)
    -- the real bar's list is worked out by R.Layout (F.fills; this runs every frame); a sample has
    -- none and asks for it
    local fills = F.fills or ClassFills(F)
    for i = 1, #fills do fills[i]:SetStatusBarColor(r, g, b, a or 1) end
end

----------------------------------------------------------------------------
-- Colour steps by amount and lines (T-202)
-- Settings (power, mana, class): amountColors = { { at, unit, color } }, lines = { { at,
-- unit, width, color, reached, off } }. "value" is raw power (class: points), "percent" of the
-- plain maximum. Everything placed comes from plain numbers; the amount itself (UnitPower,
-- may be secret) only goes to curves and bars, never into a comparison or a sum.
----------------------------------------------------------------------------

local function PlainNum(v) return type(v) == "number" and not issecret(v) and v == v end

local function ColorOf(c, defA)
    if type(c) ~= "table" then return { 1, 1, 1, defA } end
    local function N(i, d)
        local v = c[i]
        if PlainNum(v) then return math.max(0, math.min(1, v)) end
        return d
    end
    return { N(1, 1), N(2, 1), N(3, 1), N(4, defA) }
end

-- the plain, usable maximum of a power type (the last plain one while it is secret)
local function PlainMaxOf(pt)
    local mx = UnitPowerMax("player", pt)
    if Plain(mx) and type(mx) == "number" and mx > 0 then lastMax[pt] = mx end
    return lastMax[pt]
end

-- The amount of one entry in the space SetValue uses: value -> at * mod, percent ->
-- at / 100 * max * mod (mod 1 for power and mana; the class resource's display mod).
-- nil when it can't be worked out.
local function AmountX(e, plainMax, mod)
    if type(e) ~= "table" or not PlainNum(e.at) then return nil end
    if e.unit == "percent" then
        if not (PlainNum(plainMax) and plainMax > 0) then return nil end
        return e.at / 100 * plainMax * mod
    end
    return e.at * mod
end

local function CleanMod(mod) return (PlainNum(mod) and mod >= 1) and mod or 1 end

-- Pure, for the preview too: the sorted plain steps { { x, color, x = x, color = {r,g,b,a} } }.
-- cfg: a settings table (power, mana, class); plainMax: the plain maximum (class: the
-- number of points); mod: the display mod (class), else 1.
function R.StepPoints(cfg, plainMax, mod)
    local out = {}
    local list = type(cfg) == "table" and cfg.amountColors
    if type(list) ~= "table" then return out end
    mod = CleanMod(mod)
    for _, e in ipairs(list) do
        local x = AmountX(e, plainMax, mod)
        if x and x >= 0 then
            local col = ColorOf(e.color, 1)
            out[#out + 1] = { x, col, x = x, color = col }
        end
    end
    table.sort(out, function(a, b) return a.x < b.x end)
    local res = {}
    for _, p in ipairs(out) do
        if res[#res] and res[#res].x == p.x then res[#res] = p else res[#res + 1] = p end
    end
    return res
end

-- Pure, for the preview too: the plain places of the lines that are on.
--   x      the amount in the SetValue space (for a reached colour)
--   frac   0..1 across the bar;  off  frac * width (UI units, not snapped)
--   width  px, clamped 1..10;  color, reached  { r, g, b, a } (reached nil when not asked)
-- width: the span the lines cover (UI units); plainMax / mod as in R.StepPoints.
function R.LinePlaces(cfg, plainMax, mod, width)
    local out = {}
    local list = type(cfg) == "table" and cfg.lines
    if type(list) ~= "table" then return out end
    mod = CleanMod(mod)
    local total = PlainNum(plainMax) and plainMax > 0 and plainMax * mod or nil
    width = PlainNum(width) and width or 0
    for _, e in ipairs(list) do
        if type(e) == "table" and e.off ~= true and PlainNum(e.at) then
            local frac, x
            if e.unit == "percent" then
                frac = e.at / 100
                if total then x = frac * total end
            elseif total then
                x = e.at * mod
                frac = x / total
            end
            if frac and frac > 0 and frac <= 1 then
                local w = PlainNum(e.width) and e.width or 1
                w = math.max(1, math.min(10, math.floor(w + 0.5)))
                out[#out + 1] = { x = x, frac = frac, off = frac * width, width = w,
                    color = ColorOf(e.color, 0.8),
                    reached = (e.reached ~= nil and x) and ColorOf(e.reached, 0.8) or nil }
            end
        end
    end
    return out
end

-- A Step colour curve: (0, base), then from each step's x on its colour.
local function MakeStepCurve(base, pts)
    local CU = C_CurveUtil
    if not (CU and CU.CreateColorCurve and CreateColor) then return nil end
    local c = CU.CreateColorCurve()
    if Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step then c:SetType(Enum.LuaCurveType.Step) end
    if not pts[1] or pts[1].x > 0 then
        c:AddPoint(0, CreateColor(base[1], base[2], base[3], base[4] or 1))
    end
    for _, p in ipairs(pts) do
        local k = p.color
        c:AddPoint(p.x, CreateColor(k[1], k[2], k[3], k[4]))
    end
    return c
end

-- one amount-colour curve per bar ("power", "mana", "class"); built when the steps, the
-- plain maximum, the mod or the base colour change (R.Layout: all of them come through it)
local amt = {}
local function PrepAmount(key, cfg, plainMax, mod, base)
    local slot = amt[key]
    if not slot then slot = {} amt[key] = slot end
    local pts = R.StepPoints(cfg, plainMax, mod)
    if #pts == 0 then
        slot.curve, slot.sig, slot.broken = nil, nil, nil
        return
    end
    local parts = { tostring(plainMax), tostring(mod), ("%.3f,%.3f,%.3f,%.3f"):format(base[1] or 1, base[2] or 1, base[3] or 1, base[4] or 1) }
    for _, p in ipairs(pts) do
        local k = p.color
        parts[#parts + 1] = ("%.3f:%.3f,%.3f,%.3f,%.3f"):format(p.x, k[1], k[2], k[3], k[4])
    end
    local sig = table.concat(parts, "|")
    if slot.sig == sig and (slot.curve or slot.broken) then return end
    slot.sig = sig
    local ok, c = pcall(MakeStepCurve, base, pts)
    if ok and c then
        slot.curve, slot.broken = c, nil
    else
        slot.curve, slot.broken = nil, true
        if not ok and NS.Error then NS.Error("amount colours", c) end
    end
end

-- true, r, g, b, a (the colour may be secret: it only goes to a bar) or false (no steps, or
-- the curve failed: the caller keeps the plain colour)
local function AmountColor(key, cur)
    local slot = amt[key]
    if not (slot and slot.curve) then return false end
    local ok, r, g, b, a = pcall(slot.curve.EvaluateUnpacked, slot.curve, cur)
    if not ok then
        slot.curve, slot.broken = nil, true
        if NS.Error then NS.Error("amount colours", r) end
        return false
    end
    return true, r, g, b, a
end

-- Lines of one bar, on a holder frame above the fill (and above buff tints, below the text).
-- parent: the holder (its inner edge is where a line may stand); ox / span: the part of its
-- width the lines cover; yIn: inset top and bottom; px: one screen pixel. Re-placed by R.Layout
-- only (also when the plain maximum changes: UNIT_MAXPOWER queues a layout).
-- plain (T-370): a sample's lines: no colour curve is made, the place is kept on the object
-- (o.place) for PaintSample's reached colour
local function LayoutLines(F, parent, cfg, plainMax, mod, ox, span, yIn, px, plain)
    F.lineObjs = F.lineObjs or {}
    local objs = F.lineObjs
    local n = 0
    for _, L in ipairs(R.LinePlaces(cfg, plainMax, mod, span)) do
        n = n + 1
        local o = objs[n]
        if not o then
            o = { tex = parent:CreateTexture(nil, "OVERLAY") }
            o.tex:SetTexture(WHITE)
            objs[n] = o
        end
        if plain then o.place = L end
        local x = ox + math.floor(L.off / px + 0.5) * px - math.floor(L.width / 2) * px
        o.tex:ClearAllPoints()
        o.tex:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -yIn)
        o.tex:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, yIn)
        o.tex:SetWidth(L.width * px)
        o.tex:SetVertexColor(unpack(L.color))
        o.tex:Show()
        o.curve = nil
        if L.reached and L.x and L.x > 0 and not plain then
            -- (0, colour), (x, reached): the game picks the colour from the amount
            local ok, c = pcall(function()
                local CU = C_CurveUtil
                if not (CU and CU.CreateColorCurve and CreateColor) then return nil end
                local cv = CU.CreateColorCurve()
                if Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step then cv:SetType(Enum.LuaCurveType.Step) end
                local a, b = L.color, L.reached
                cv:AddPoint(0, CreateColor(a[1], a[2], a[3], a[4]))
                cv:AddPoint(L.x, CreateColor(b[1], b[2], b[3], b[4]))
                return cv
            end)
            if ok then o.curve = c end
        end
    end
    for i = n + 1, #objs do
        objs[i].tex:Hide()
        objs[i].curve = nil
        objs[i].place = nil
    end
end

local function HideLines(F)
    for _, o in ipairs(F.lineObjs or {}) do
        o.tex:Hide()
        o.curve = nil
    end
end

----------------------------------------------------------------------------
-- Buff colours (T-203): while one of the listed buffs is up, the bar takes its colour. The
-- aura container (Container/Overlays.lua, kind "powertint") shows one of our own StatusBars per fill
-- while the buff is up; here they are fed the base fill's own values. List order is the
-- priority (the first buff wins, by frame level). Entries are made by R.Layout, out of combat
-- the container configures them.
----------------------------------------------------------------------------
local tintEntries = {}      -- "power" | "mana" | "class" -> { entry, ... }
local tintSig = ""

-- cfg: the bar's settings; anchor: the frame the tint covers; fills: the base fill StatusBars
-- (one, or one per segment); shown: whether the bar is drawn now
local function BuildTints(key, cfg, anchor, fills, shown)
    local live = {}
    if type(cfg) == "table" and type(cfg.buffColors) == "table" and fills and fills[1] then
        for _, b in ipairs(cfg.buffColors) do
            if type(b) == "table" and b.off ~= true and PlainNum(b.spell) and b.spell > 0 then
                live[#live + 1] = b
            end
        end
    end
    -- An entry object lives as long as its buff stays at its place in the list: the container
    -- links its slot to the object (e.tint), so a layout that changed nothing must keep the
    -- same objects; only their fields are brought up to date.
    local old = tintEntries[key] or {}
    local list = {}
    for k, b in ipairs(live) do
        local e = old[k]
        if not (e and e.ids[1] == b.spell) then
            e = { kind = "powertint", unit = "player", mine = false, key = key, ids = { b.spell } }
        end
        e.anchor, e.fills, e.color, e.prio, e.count, e.shown = anchor, fills, ColorOf(b.color, 1), k, #live, shown
        list[#list + 1] = e
    end
    tintEntries[key] = list
end

-- a bar shown or hidden: its tint bars follow (they sit outside the bar's frames)
local function ShowTints(key, on)
    for _, e in ipairs(tintEntries[key] or {}) do
        e.shown = on
        local p = e.tint
        if p then
            for _, sb in ipairs(p.bars) do pcall(sb.SetAlpha, sb, on and 1 or 0) end
        end
    end
end

-- hands the entries to the container when they changed (a signature of the plain parts)
local function PublishTints()
    -- the texture is part of the signature: the tint bars take it when the slots are styled
    -- (the bars' own textures too: T-296)
    local parts, flat = { "tex:" .. tostring(NS.db and NS.db.resources and NS.db.resources.texture) }, {}
    for _, key in ipairs({ "power", "mana", "class", "salvo" }) do parts[#parts + 1] = key .. "=" .. tostring(R.TextureOf(key)) end
    for _, key in ipairs({ "power", "mana", "class", "classpt", "salvo" }) do
        for _, e in ipairs(tintEntries[key] or {}) do
            local c = e.color
            parts[#parts + 1] = ("%s:%d:%d/%d:%d:%s:%.3f,%.3f,%.3f,%.3f:%s"):format(key, e.ids[1], e.prio, e.count,
                #e.fills, tostring(e.anchor) .. tostring(e.fills[1]), c[1], c[2], c[3], c[4], e.csig or "")
            flat[#flat + 1] = e
        end
    end
    local sig = table.concat(parts, "|")
    if sig == tintSig then return end
    tintSig = sig
    if NS.Containers and NS.Containers.SetTints then
        local ok, err = pcall(NS.Containers.SetTints, flat)
        if not ok and NS.Error then NS.Error("buff colours", err) end
    end
end

-- Feed the tint bars of fill i the base fill's own range and value (secret values only go to
-- the bars). A refused call (the slot locked in combat) just leaves that frame as it was.
local function FeedTints(key, i, lo, hi, v, smooth)
    local list = tintEntries[key]
    if not list then return end
    for _, e in ipairs(list) do
        local p = e.tint
        -- a per-point entry (T-210) holds bars for the points in e.pmap only
        local j = p and (e.pmap and e.pmap[i] or (not e.pmap and i))
        local sb = j and p.bars[j]
        if sb then
            if e.solid then
                -- "next point" tint: the whole point's area, its colour from the curve
                pcall(sb.SetMinMaxValues, sb, 0, 1)
                pcall(sb.SetValue, sb, 1)
            else
                pcall(sb.SetMinMaxValues, sb, lo, hi)
                if smooth and SMOOTH then pcall(sb.SetValue, sb, v, SMOOTH) else pcall(sb.SetValue, sb, v) end
            end
            local cv = e.curves and e.curves[j]
            if cv then
                -- the colour comes from the amount; it may be secret and only goes to the bar
                local ok, r, g, b, a = pcall(cv.EvaluateUnpacked, cv, v)
                if ok then pcall(sb.SetStatusBarColor, sb, r, g, b, a) end
            end
        end
    end
end

-- each update: the lines with a reached colour take their colour from the amount
local NO_LINES = {}   -- (T-419) shared and never written: no table per call while a bar has no lines
local function UpdateLineColours(F, cur)
    for _, o in ipairs(F.lineObjs or NO_LINES) do
        local cv = o.curve
        if cv then
            local ok, r, g, b, a = pcall(cv.EvaluateUnpacked, cv, cur)
            if ok then o.tex:SetVertexColor(r, g, b, a) else o.curve = nil end
        end
    end
end

-- The geometry of the Dominion of Argus bar, shared by the bar and the preview.
-- Pure: no db reads, works on any frame f (its pixel size). W, H: width and the
-- height of the SEGMENTS (UI units); gap, border: in pixels as NS.SegmentRow takes
-- them; timerH: the portal strip's height in pixels, border included.
-- Returns ONE table, all sizes in UI units and whole screen pixels:
--   px            one screen pixel
--   W             the row's (and so the bar's) width
--   H             the TOTAL height: rowH + 1 px + timerH
--   segs, segH, top, shared   as NS.SegmentRow (the five segments)
--   rowH          the height of the segment row (its border included)
--   timerY        distance of the strip's top from the top of the bar
--   timerH        the strip's height, border included; never less than
--                 2 border + 2 px, so 2 px of fill stay inside the border
-- display (last argument): "timer" is the one-bar display: segs = {}, rowH = 0,
-- timerY = 0 and timerH = H = the height H given (whole pixels, at least
-- 2 border + 2 px); the width is the same. Anything else is "demons", as above.
function R.DominionRow(f, W, H, gap, timerH, border, display)
    local px, Wp, rowH, segs, segH, top, shared =
        NS.SegmentRow(f, W, H, NS.Dominion and NS.Dominion.CFG.max or 5, gap, border)
    local b = math.max(0, math.floor(border + 0.5))
    if display == "timer" then
        local hp = math.max(2 * b + 2, math.floor(H / px + 0.5)) * px
        return { px = px, W = Wp, H = hp, segs = {}, segH = 0, top = 0,
            shared = shared, rowH = 0, timerY = 0, timerH = hp }
    end
    local tp = math.max(2 * b + 2, math.floor((timerH or 0) + 0.5))
    local timerY = rowH + px
    return { px = px, W = Wp, H = timerY + tp * px, segs = segs, segH = segH, top = top,
        shared = shared, rowH = rowH, timerY = timerY, timerH = tp * px }
end

-- The text at the right end of the Dominion of Argus bar, shared with the
-- preview. Pure. cfg: the dominion settings (display, count); active: demons out;
-- total: demons summoned since the Tyrant; sure: false adds "?". Returns a string:
--   count "both"     "2 / 5" (active / summoned), nothing while both are 0
--   count "active"   "2", nothing while none is out
--   count "summoned" "5", nothing while total is 0
--   count "none"     "" always (also no "?")
--   an unknown count is "both"; display "timer" always acts as "summoned"
--   (also whatever count says)
-- Not sure: "?" at the end ("2 / 5?"), a lone "?" when there is nothing to show.
function R.DominionText(cfg, active, total, sure)
    local mode = cfg and cfg.count
    if cfg and cfg.display == "timer" then
        mode = "summoned"
    elseif mode ~= "both" and mode ~= "active" and mode ~= "summoned" and mode ~= "none" then
        mode = "both"
    end
    if mode == "none" then return "" end
    active, total = active or 0, total or 0
    local s
    if mode == "active" then
        if active > 0 then s = tostring(active) end
    elseif mode == "summoned" then
        if total > 0 then s = tostring(total) end
    elseif active > 0 or total > 0 then
        s = active .. " / " .. total
    end
    if not s then return sure and "" or "?" end
    return sure and s or (s .. "?")
end

-- The Dominion of Argus bar: five bordered segments in a row (as the class
-- resource), one per demon; the count sits on a holder above them. Under them is
-- the portal's strip, bordered like a segment, with its timer inside. In the
-- "timer" display the strip is the whole bar (seconds left on the left, the
-- summoned number on the right) and the segments are hidden.
local function BuildDominionOn(F, real)
    if F.segs then return F end
    F.segs, F.durs = {}, {}
    -- shown by R.Layout only when on: a frame built because a group is anchored to
    -- it (unlock Resolve) must stay hidden
    if real then F.anchor:Hide() end
    for i = 1, NS.Dominion and NS.Dominion.CFG.max or 5 do F.segs[i] = Bordered(F.anchor) end
    F.strip = Bordered(F.anchor)
    F.portal = F.strip.sb
    F.portal:SetMinMaxValues(0, 1)
    F.portal:SetValue(0)
    -- the count sits on the segments only (LayoutDominion sizes the holder to them)
    F.holder = CreateFrame("Frame", nil, F.anchor)
    F.holder:SetFrameLevel(F.anchor:GetFrameLevel() + 10)
    F.text = F.holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetFont(F.text, DB(), DB().fontSize)
    F.timeText = F.holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetFont(F.timeText, DB(), DB().fontSize)
    F.timeText:Hide()
    return F
end

local function BuildDominion() return BuildDominionOn(Anchor("dominion"), true) end

----------------------------------------------------------------------------
-- Updates (values only ever reach sinks)
----------------------------------------------------------------------------

local function TextOf(pt, token, mode)
    if mode == "auto" then mode = token == "MANA" and "percent" or "value" end
    return mode
end

----------------------------------------------------------------------------
-- Per-point colours of the class resource (T-210)
-- NS.db.resources.class.points[key] = { rules = { { which = "fixed"|"newest"|"next", point,
-- color, buff, off } }, charged = { on, color }, runes = { on, ready, recharging, soonest },
-- regen = { on, color } }; key: R.ClassKey(). Rules are piecewise constant in the raw amount x,
-- so for each point the winner is worked out HERE, from plain numbers, for every interval of x,
-- and handed to the game as a Step colour curve of x: the (secret) amount only ever goes into
-- EvaluateUnpacked and the colour comes back into a bar. Priority: a buff rule that is up
-- (an aura-container slot, Container/Overlays.lua "powertint") beats an always rule, which beats the
-- amount steps and the plain colour; lines stay on top.
----------------------------------------------------------------------------

local POINT_KEYS = { SoulShards = true, ComboPoints = true, HolyPower = true, Chi = true,
    ArcaneCharges = true, Essence = true, Runes = true }
local CLEAR = { 0, 0, 0, 0 }

-- the Enum.PowerType key of the class resource (or of pt), or nil
function R.ClassKey(pt)
    pt = pt or R.ClassPower()
    if not pt then return nil end
    for k, v in pairs(PT) do
        if v == pt and POINT_KEYS[k] then return k end
    end
    return nil
end

local function PointCfg(key)
    local c = NS.db and NS.db.resources and NS.db.resources.class
    local p = c and c.points
    if key and type(p) == "table" and type(p[key]) == "table" then return p[key] end
    return nil
end

-- the usable rules of a key's settings, in priority order:
-- { which, point (fixed), color = {r,g,b,a}, buff = spellID|nil }
local function NormRules(pc, n)
    local out = {}
    local list = type(pc) == "table" and pc.rules
    if type(list) ~= "table" then return out end
    for _, r in ipairs(list) do
        if type(r) == "table" and r.off ~= true then
            local which, ok = r.which, true
            local point
            if which == "fixed" then
                point = PlainNum(r.point) and math.floor(r.point + 0.5) or nil
                ok = point ~= nil and point >= 1 and (not n or n < 1 or point <= n)
            elseif which ~= "newest" and which ~= "next" then
                ok = false
            end
            local buff
            if ok and r.buff ~= nil then
                if PlainNum(r.buff) and r.buff > 0 then buff = r.buff else ok = false end
            end
            if ok then out[#out + 1] = { which = which, point = point, color = ColorOf(r.color, 1), buff = buff } end
        end
    end
    return out
end

-- does a rule apply to point i at the plain amount x (n points of m raw units each)? and to
-- what: "fill" (the point's fill) or "bg" (the empty point, the one filling)
local function RuleHits(r, i, n, m, x)
    if r.which == "fixed" then return r.point == i, "fill" end
    if r.which == "newest" then return x >= i * m and (i == n or x < (i + 1) * m), "fill" end
    return x >= (i - 1) * m and x < i * m, "bg"
end

-- the winning colour for point i at x: a rule whose buff is up first, then the always rules
local function PickRule(rules, i, n, m, x, buffsUp, kind)
    if buffsUp then
        for _, r in ipairs(rules) do
            if r.buff and buffsUp[r.buff] then
                local hit, k = RuleHits(r, i, n, m, x)
                if hit and k == kind then return r.color end
            end
        end
    end
    for _, r in ipairs(rules) do
        if not r.buff then
            local hit, k = RuleHits(r, i, n, m, x)
            if hit and k == kind then return r.color end
        end
    end
    return nil
end

-- Pure, for the sample: the colour of each point at the plain amount x.
--   cfg: the key's settings table; n points of mod raw units; buffsUp: { [spellID] = true }
--   returns { [i] = { fill = {r,g,b,a}|nil, bg = {r,g,b,a}|nil } }, i = 1..n (nil: the normal colour)
function R.PointColours(cfg, n, mod, x, buffsUp)
    local out = {}
    n = PlainNum(n) and math.max(0, math.floor(n)) or 0
    mod = CleanMod(mod)
    x = PlainNum(x) and x or 0
    local rules = NormRules(cfg, n)
    for i = 1, n do
        out[i] = { fill = PickRule(rules, i, n, mod, x, buffsUp or {}, "fill"),
            bg = PickRule(rules, i, n, mod, x, buffsUp or {}, "bg") }
    end
    return out
end

-- A Step curve for point i over the ALWAYS rules (buff rules are slots of their own): the
-- colour of the winner on each interval of x, clear where none applies. nil when none ever does.
local function PointCurve(rules, i, n, m, kind)
    local bps = (kind == "fill") and { 0, i * m, (i + 1) * m } or { 0, (i - 1) * m, i * m }
    table.sort(bps)
    local pts, any, last = {}, false, nil
    for _, x in ipairs(bps) do
        if x ~= last and x <= (n + 1) * m then
            local c = PickRule(rules, i, n, m, x, nil, kind)
            if c then any = true end
            pts[#pts + 1] = { x = x, color = c or CLEAR }
        end
        last = x
    end
    if not any then return nil end
    return MakeStepCurve(CLEAR, pts)
end

-- a curve for a buff rule's tint bar on point i: its colour only where the rule hits
local function BuffPointCurve(r, i, n, m, kind)
    local pts
    if kind == "fill" then
        pts = { { x = 0, color = CLEAR }, { x = i * m, color = r.color } }
        if i < n then pts[3] = { x = (i + 1) * m, color = CLEAR } end
    else
        pts = (i == 1) and { { x = 0, color = r.color } } or
            { { x = 0, color = CLEAR }, { x = (i - 1) * m, color = r.color } }
        pts[#pts + 1] = { x = i * m, color = CLEAR }
    end
    return MakeStepCurve(CLEAR, pts)
end

-- the layers of each point: R.frames.class.pts[i] = { rule (fill overlay bar), under (texture
-- under the fill), cb (charged), regen }, made when a setting asks for them
local function PointRegion(F, i)
    if F.look == "bar" then return F.slices and F.slices[i] end
    return F.segs[i] and F.segs[i].sb
end

local function HidePoints(F)
    F.ptsOn = false
    F.ptSig = nil
    for _, P in ipairs(F.pts or {}) do
        P.ruleOn, P.underOn, P.cbOn, P.regenOn = false, false, false, false
        if P.rule then P.rule:Hide() end
        if P.cb then P.cb:Hide() end
        if P.regen then P.regen:Hide() end
        for _, t in pairs(P.unders or {}) do t:Hide() end
    end
end

local function NewPointBar(parent)
    local sb = CreateFrame("StatusBar", nil, parent)
    sb:SetStatusBarColor(0, 0, 0, 0)
    return sb
end

-- the plain set of charged combo points (nil: unknown), kept while the game hides it
local function ReadCharged()
    if not GetUnitChargedPowerPoints then return nil end
    local ok, t = pcall(GetUnitChargedPowerPoints, "player")
    if not ok then return nil end
    if issecret(t) then return false end
    local set = {}
    if type(t) == "table" then
        for _, v in ipairs(t) do
            if issecret(v) then return false end
            if PlainNum(v) then set[v] = true end
        end
    end
    return true, set
end

-- true: the game answers plainly, false: it hides the answer (in combat), nil: no such API
function R.ChargedReadable()
    local r = ReadCharged()
    return r
end

local function ApplyCharged(F)
    if not (F.pts and F.ptsOn) then return end
    local ok, set = ReadCharged()
    if ok == true then
        F.chargedSet = set
    elseif ok == false then
        return      -- hidden: what was last plain stays
    else
        F.chargedSet = F.chargedSet or {}
    end
    for i, P in ipairs(F.pts) do
        if P.cb and P.cbOn then P.cb:SetAlpha(F.chargedSet[i] and 1 or 0) end
    end
end
function R.UpdateCharged()
    local F = R.frames.class
    if F then ApplyCharged(F) end
end

-- (T-534) /mab debug's class points lines (T-210) moved to Debug/Report.lua; they read R.DebugView() (end of this file)

-- buff rules: one tint slot per rule (entries kept while their rule stays: see BuildTints)
local function BuildPointTints(F, buffed, n, m, shown)
    local old = tintEntries.classpt or {}
    local list = {}
    for k, r in ipairs(buffed) do
        local e = old[k]
        local ident = r.which .. ":" .. tostring(r.point)
        if not (e and e.ids[1] == r.buff and e.ident == ident) then
            e = { kind = "powertint", unit = "player", mine = false, key = "classpt", ids = { r.buff },
                ident = ident, levelBase = 20 }
        end
        local fills, points, pmap = {}, {}, {}
        if r.which == "fixed" then
            points[1] = r.point
        else
            for i = 1, n do points[i] = i end
        end
        for j, i in ipairs(points) do
            local region = PointRegion(F, i)
            if not region then return end
            fills[j] = region
            pmap[i] = j
        end
        local csig = ("%d|%d|%.3f,%.3f,%.3f,%.3f"):format(n, m, r.color[1], r.color[2], r.color[3], r.color[4])
        e.anchor, e.fills, e.points, e.pmap = F.anchor, fills, points, pmap
        e.color, e.prio, e.count, e.shown = r.color, k, #buffed, shown
        e.solid = r.which == "next" or nil
        if r.which == "fixed" then
            e.curves, e.csig = nil, csig
        elseif e.csig ~= csig or not e.curves then
            local curves = {}
            for j, i in ipairs(points) do
                local ok, c = pcall(BuffPointCurve, r, i, n, m, r.which == "newest" and "fill" or "bg")
                curves[j] = ok and c or nil
            end
            e.curves, e.csig = curves, csig
        end
        list[#list + 1] = e
    end
    tintEntries.classpt = list
end

-- the one bar: a slice frame per point, laid like the dividers (shared with the sample, T-370)
local function LayoutSlices(F, n, W, bpx, px)
    if F.look == "bar" and F.one then
        F.slices = F.slices or {}
        local inner = math.max(px, W - 2 * bpx)
        for i = 1, n do
            local fr = F.slices[i]
            if not fr then
                fr = CreateFrame("Frame", nil, F.anchor)
                F.slices[i] = fr
            end
            local x0 = math.floor(inner * (i - 1) / n / px + 0.5) * px
            local x1 = math.floor(inner * i / n / px + 0.5) * px
            fr:ClearAllPoints()
            fr:SetPoint("TOPLEFT", F.one.sb, "TOPLEFT", x0, 0)
            fr:SetPoint("BOTTOMLEFT", F.one.sb, "BOTTOMLEFT", x0, 0)
            fr:SetWidth(math.max(px, x1 - x0))
        end
        for i = n + 1, #F.slices do F.slices[i]:ClearAllPoints() end
    end
end

-- Layout (R.Layout, out of combat): holders, the layers each point needs, curves when the
-- settings changed, the buff slots. Nothing is made while no rule / charged / regen is set.
local function LayoutPoints(F, s, pt, n, mod, W, bpx, px)
    local key = R.ClassKey(pt)
    local pc = (pt ~= PT.Runes) and PointCfg(key) or nil
    local rules = NormRules(pc, n)
    local always, buffed = {}, {}
    for _, r in ipairs(rules) do
        if r.buff then buffed[#buffed + 1] = r else always[#always + 1] = r end
    end
    local charged = key == "ComboPoints" and pc and type(pc.charged) == "table" and pc.charged.on == true and pc.charged or nil
    local regen = key == "Essence" and pc and type(pc.regen) == "table" and pc.regen.on == true and pc.regen or nil
    if #rules == 0 and not charged and not regen then
        HidePoints(F)
        BuildPointTints(F, {}, n, mod, false)
        return
    end
    F.pts = F.pts or {}
    if not F.ruleHolder then
        F.chargeHolder = CreateFrame("Frame", nil, F.anchor)
        F.chargeHolder:SetAllPoints()
        F.chargeHolder:SetFrameLevel(F.anchor:GetFrameLevel() + 4)
        F.ruleHolder = CreateFrame("Frame", nil, F.anchor)
        F.ruleHolder:SetAllPoints()
        F.ruleHolder:SetFrameLevel(F.anchor:GetFrameLevel() + 5)
    end
    LayoutSlices(F, n, W, bpx, px)
    -- curves, rebuilt only when what they depend on changed
    local parts = { tostring(key), tostring(n), tostring(mod), tostring(F.look), tostring(charged ~= nil), tostring(regen ~= nil) }
    for _, r in ipairs(always) do
        local c = r.color
        parts[#parts + 1] = ("%s:%s:%.3f,%.3f,%.3f,%.3f"):format(r.which, tostring(r.point), c[1], c[2], c[3], c[4])
    end
    if regen then
        local c = ColorOf(regen.color, 1)
        parts[#parts + 1] = ("regen:%.3f,%.3f,%.3f,%.3f"):format(c[1], c[2], c[3], c[4])
    end
    local sig = table.concat(parts, "|")
    local rebuild = F.ptSig ~= sig
    F.ptSig = sig
    -- the base fill's own texture (R.Layout styles it from the ROOT settings: `s` here is the
    -- class table, which has none, so it must not be read from it); fetched on every layout
    local tex = NS.Media.Fetch("statusbar", R.TextureOf("class"))
    local lookKey = F.look == "bar" and "bar" or "seg"
    for i = 1, n do
        local region = PointRegion(F, i)
        local P = F.pts[i]
        if not P then P = { unders = {} } F.pts[i] = P end
        if region then
            if rebuild then
                local okF, cf = pcall(PointCurve, always, i, n, mod, "fill")
                local okB, cb = pcall(PointCurve, always, i, n, mod, "bg")
                P.fillCurve, P.bgCurve = okF and cf or nil, okB and cb or nil
                P.regenCurve = nil
                if regen then
                    local c = ColorOf(regen.color, 1)
                    local ok, cv = pcall(BuffPointCurve, { color = c }, i, n, mod, "bg")
                    P.regenCurve = ok and cv or nil
                end
            end
            -- the fill overlay (fixed / newest rules)
            P.ruleOn = P.fillCurve ~= nil
            if P.ruleOn then
                if not P.rule then P.rule = NewPointBar(F.ruleHolder) end
                P.rule:ClearAllPoints()
                P.rule:SetAllPoints(region)
                P.rule:SetStatusBarTexture(tex)
                P.rule:Show()
            elseif P.rule then
                P.rule:Hide()
            end
            -- the underlay of the empty point (next rule): a texture between the background and the fill
            P.underOn = P.bgCurve ~= nil
            for k, t in pairs(P.unders) do if k ~= lookKey then t:Hide() end end
            if P.underOn then
                local t = P.unders[lookKey]
                if not t then
                    local owner = (F.look == "bar") and F.one.sb or region
                    t = owner:CreateTexture(nil, "BACKGROUND", nil, 1)
                    P.unders[lookKey] = t
                end
                -- the bar's texture over the whole point, as a full fill would show it
                t:SetTexture(tex)
                t:SetTexCoord(0, 1, 0, 1)
                t:ClearAllPoints()
                t:SetAllPoints(region)
                t:Show()
            elseif P.unders[lookKey] then
                P.unders[lookKey]:Hide()
            end
            -- charged combo points: a plain colour, shown on the charged ones
            P.cbOn = charged ~= nil
            if P.cbOn then
                if not P.cb then P.cb = NewPointBar(F.chargeHolder) end
                local c = ColorOf(charged.color, 1)
                P.cb:ClearAllPoints()
                P.cb:SetAllPoints(region)
                P.cb:SetStatusBarTexture(tex)
                P.cb:SetStatusBarColor(c[1], c[2], c[3], c[4])
                P.cb:SetAlpha((F.chargedSet and F.chargedSet[i]) and 1 or 0)
                P.cb:Show()
            elseif P.cb then
                P.cb:Hide()
            end
            -- essence: the filling point's partial refill, under the next-point curve's alpha
            P.regenOn = regen ~= nil and P.regenCurve ~= nil
            if P.regenOn then
                if not P.regen then P.regen = NewPointBar(F.chargeHolder) end
                P.regen:ClearAllPoints()
                P.regen:SetAllPoints(region)
                P.regen:SetStatusBarTexture(tex)
                P.regen:SetMinMaxValues(0, 1000)
                P.regen:Show()
            elseif P.regen then
                P.regen:Hide()
            end
        end
    end
    for i = n + 1, #F.pts do
        local P = F.pts[i]
        P.ruleOn, P.underOn, P.cbOn, P.regenOn = false, false, false, false
        if P.rule then P.rule:Hide() end
        if P.cb then P.cb:Hide() end
        if P.regen then P.regen:Hide() end
        for _, t in pairs(P.unders) do t:Hide() end
    end
    F.ptsOn = true
    F.regenAny = regen ~= nil
    BuildPointTints(F, buffed, n, mod, F.cOn and true or false)
    ApplyCharged(F)
end

-- each update (the class resource's power events and frames): the layers follow the raw amount
local function UpdatePoints(F, raw)
    if not (F.pts and F.ptsOn) then return end
    local m = F.mod
    -- read once; it may be secret, so it only goes to SetValue (no test, no `or`)
    local partial, havePartial = nil, false
    if F.regenAny and UnitPartialPower then
        local ok, v = pcall(UnitPartialPower, "player", PT.Essence)
        if ok then partial, havePartial = v, true end
    end
    for i = 1, F.n do
        local P = F.pts[i]
        if P then
            local lo, hi = (i - 1) * m, i * m
            if P.ruleOn then
                P.rule:SetMinMaxValues(lo, hi)
                P.rule:SetValue(raw)
                local ok, r, g, b, a = pcall(P.fillCurve.EvaluateUnpacked, P.fillCurve, raw)
                if ok then P.rule:SetStatusBarColor(r, g, b, a) end
            end
            if P.underOn then
                local t = P.unders[F.look == "bar" and "bar" or "seg"]
                if t then
                    local ok, r, g, b, a = pcall(P.bgCurve.EvaluateUnpacked, P.bgCurve, raw)
                    if ok then t:SetVertexColor(r, g, b, a) end
                end
            end
            if P.cbOn then
                P.cb:SetMinMaxValues(lo, hi)
                P.cb:SetValue(raw)
            end
            if P.regenOn then
                if havePartial then pcall(P.regen.SetValue, P.regen, partial) end
                local ok, r, g, b, a = pcall(P.regenCurve.EvaluateUnpacked, P.regenCurve, raw)
                if ok then P.regen:SetStatusBarColor(r, g, b, a) end
            end
        end
    end
end

-- T-404: the essence regen fill is the one class layer that moves between power events (the game
-- predicts it), so the 30 Hz poll feeds only this; its colour follows raw, set by UpdatePoints.
-- The partial amount may be secret: it only goes to SetValue.
local function UpdateRegen(F)
    if not (F.pts and F.ptsOn and F.regenAny and UnitPartialPower) then return end
    local ok, partial = pcall(UnitPartialPower, "player", PT.Essence)
    if not ok then return end
    for i = 1, F.n do
        local P = F.pts[i]
        if P and P.regenOn then pcall(P.regen.SetValue, P.regen, partial) end
    end
end

-- the text of a power bar by its mode ("percent" / "both" need a percentage: havePct);
-- shared with the options sample (plain numbers there)
local function SetPowerText(fs, mode, cur, pct, havePct)
    if mode == "percent" and havePct then
        fs:SetFormattedText("%.0f%%", pct)
    elseif mode == "both" and havePct then
        fs:SetFormattedText("%s  |cffb0b4bc%.0f%%|r", AbbreviateNumbers(cur), pct)
    else
        fs:SetText(AbbreviateNumbers(cur))
    end
end

-- T-397: the number texts (power, mana, stagger) are written at most every TEXT_EVERY seconds by the
-- poll. The poll works out textDue once per frame (GetTime against nextText: plain numbers, nothing
-- is compared per value). textDue is true whenever the poll is not running, so every call from
-- outside it (a layout, a spec change, a show, a tint refresh, an event) writes the text at once.
-- T-426: the poll is a 30 Hz ticker (R.SyncPoll) that fills on every tick, only while a polled bar is shown.
local TEXT_EVERY = 0.1
local textDue, nextText = true, 0

-- A power fills a bar and its text: the power bar (the power the player has
-- now) and the extra mana bar share this, so they look and smooth alike.
-- cur / mx stay opaque: they only reach the bar and the text.
local function FillPower(F, cfg, pt, token)
    local s = DB()
    local cur, mx = UnitPower("player", pt), UnitPowerMax("player", pt)
    local sb = F.bar.sb
    sb:SetMinMaxValues(0, mx)
    if s.smooth and SMOOTH then sb:SetValue(cur, SMOOTH) else sb:SetValue(cur) end
    -- colour steps by amount (the curve already holds the plain colour below the first step);
    -- the colour may be secret: it only goes to the bar
    local have, r, g, b, a = AmountColor(F.key, cur)
    if have then
        sb:SetStatusBarColor(r, g, b, a)
    elseif cfg.colorByType then
        sb:SetStatusBarColor(PowerColor(token, pt))
    else
        sb:SetStatusBarColor(unpack(cfg.color))
    end
    UpdateLineColours(F, cur)
    FeedTints(F.key, 1, 0, mx, cur, s.smooth)
    if not textDue then return end
    local mode = TextOf(pt, token, cfg.text)
    if mode == "none" then
        F.text:SetText("")
        return
    end
    local pct
    if mode ~= "value" and UnitPowerPercent and CurveConstants and CurveConstants.ScaleTo100 then
        pct = UnitPowerPercent("player", pt, false, CurveConstants.ScaleTo100)
    end
    -- pct can be secret: ask issecret before the nil test
    SetPowerText(F.text, mode, cur, pct, issecret(pct) or pct ~= nil)
end

function R.UpdatePower()
    local F = R.frames.power
    if not (F and F.bar and F.anchor:IsShown()) then return end
    local pt, token = UnitPowerType("player")
    FillPower(F, DB().power, pt, token)
end

-- the extra mana bar: always mana, whatever the power bar shows
function R.UpdateMana()
    local F = R.frames.mana
    if not (F and F.bar and F.anchor:IsShown()) then return end
    FillPower(F, DB().mana, PT.Mana, "MANA")
end

-- The Stagger colour: Blizzard's rule (MonkStaggerBar.lua) is stagger / maximum
-- health >= 0.60 red, >= 0.30 yellow, else green. The stagger can be secret, so
-- it is never compared or divided here: a colour curve whose x is the stagger
-- amount itself does it (C_CurveUtil.CreateColorCurve; EvaluateUnpacked takes
-- the secret amount and SetStatusBarColor takes the secret colour back). The
-- limits are 0.30 and 0.60 of the plain maximum health; Linear with a pair of
-- points at each limit (just under: the old colour, at the limit: the new one)
-- makes the steps sharp without relying on how a Step curve rounds. The curve is
-- built again only when the maximum health or a colour changed (the update runs
-- every frame), reusing the one curve and the one signature table.
local STAG_LOW, STAG_MID, STAG_HIGH = { 0.52, 1.00, 0.52, 1 }, { 1.00, 0.84, 0.25, 1 }, { 1.00, 0.32, 0.28, 1 }
local stagCurve, stagMax, stagBroken
local stagSig = {}
local stagNew = {}

local function StagColor(c, i, d) return (c and c[i]) or d[i] end

-- Is the curve still the one for this maximum health and these colours? Fills
-- stagNew (reused) with the signature on the way.
local function StagSame(mx, cfg)
    local low, mid, high = cfg.color, cfg.colorMid, cfg.colorHigh
    stagNew[1] = mx
    for i = 1, 4 do
        stagNew[1 + i] = StagColor(low, i, STAG_LOW)
        stagNew[5 + i] = StagColor(mid, i, STAG_MID)
        stagNew[9 + i] = StagColor(high, i, STAG_HIGH)
    end
    for i = 1, 13 do
        if stagSig[i] ~= stagNew[i] then return false end
    end
    return stagCurve ~= nil
end

local function StagBuild(mx)
    local CU = C_CurveUtil
    if not (CU and CU.CreateColorCurve and CreateColor) then return end
    local n = stagNew
    local function Col(o) return CreateColor(n[o], n[o + 1], n[o + 2], n[o + 3]) end
    local green, yellow, red = Col(2), Col(6), Col(10)
    local c = stagCurve or CU.CreateColorCurve()
    c:ClearPoints()
    -- the gap of each pair grows with the health (a curve may keep x as a 32-bit
    -- float: two points must stay apart); 0.01% of it can't be seen on screen
    local e, y, r = mx * 0.0001, 0.30 * mx, 0.60 * mx
    c:AddPoint(0, green)
    c:AddPoint(y - e, green)
    c:AddPoint(y, yellow)
    c:AddPoint(r - e, yellow)
    c:AddPoint(r, red)
    c:AddPoint(mx * 100, red)   -- the stagger can pass the whole of the health
    stagCurve = c
    for i = 1, 13 do stagSig[i] = n[i] end
end

-- The colour for this stagger amount: true, r, g, b, a (the colour may be
-- secret: only the plain true/false says whether there is one, the colour is
-- never tested), or false when there is no usable curve (the caller keeps the
-- plain colour). Any failure is reported once through NS.Error and not tried
-- again until the maximum health changes.
local function StaggerColor(cfg, st, mx)
    if stagBroken then
        -- a new (plain) maximum health gives it another try
        if not (Plain(mx) and type(mx) == "number" and mx > 0 and stagMax ~= mx) then return false end
        stagBroken = nil
    end
    if Plain(mx) and type(mx) == "number" and mx > 0 then
        stagMax = mx
        if not StagSame(mx, cfg) then
            local ok, err = pcall(StagBuild, mx)
            if not ok then
                stagBroken = true
                if NS.Error then NS.Error("stagger colour", err) end
                return false
            end
        end
    end
    -- a secret / zero / missing maximum health: the last good curve stays
    if not stagCurve then return false end
    local ok, r, g, b, a = pcall(stagCurve.EvaluateUnpacked, stagCurve, st)
    if not ok then
        stagBroken = true
        if NS.Error then NS.Error("stagger colour", r) end
        return false
    end
    return true, r, g, b, a
end

-- the Stagger bar's text (shared with the options sample)
local function SetStaggerText(fs, cfg, st)
    if cfg.text == "none" then fs:SetText("") else fs:SetText(AbbreviateNumbers(st)) end
end

-- The Stagger bar: UnitStagger over the player's maximum health, in the colour
-- of the stagger level (above). Both values can be secret: they go to the bar,
-- the curve and the text as they are, nothing is compared, divided or turned
-- into a percentage. A missing value leaves the bar as it was.
function R.UpdateStagger()
    local F = R.frames.stagger
    if not (F and F.bar and F.anchor:IsShown()) then return end
    local cfg = DB().stagger
    local st = UnitStagger and UnitStagger("player")
    local mx = UnitHealthMax("player")
    if not (issecret(st) or st ~= nil) or not (issecret(mx) or mx ~= nil) then return end
    local sb = F.bar.sb
    sb:SetMinMaxValues(0, mx)
    if DB().smooth and SMOOTH then sb:SetValue(st, SMOOTH) else sb:SetValue(st) end
    -- the colour may be secret: only the plain flag is tested, never the colour
    local have, r, g, b, a = StaggerColor(cfg, st, mx)
    if have then sb:SetStatusBarColor(r, g, b, a) else sb:SetStatusBarColor(unpack(cfg.color)) end
    if textDue then SetStaggerText(F.text, cfg, st) end
end

-- (T-536) The Doom Winds bar's paint / update / layout / parts are in Features/Res_DoomBar.lua (shaman only), reached
-- through R.CLASSRES.doomwinds. GREY (a shared colour) stays here.
local GREY = { 0.55, 0.55, 0.55, 1 }

-- The layout of a one-bar resource (souls, mana, stagger, doomwinds) on its object E, at the
-- size cw x ch: whole pixels, border, texture, the text's place and font (and, for Doom
-- Winds, its marks). The real bars and the options sample both come through here.
-- Returns W, H, border, px.
local function LayoutBarOn(E, key, s, cw, ch)
    local c = s[key]
    local px, W, H = NS.SegmentRow(E.anchor, cw, ch, 1, 1, s.border and s.borderSize or 0)
    E.anchor:SetSize(W, H)
    local b = s.border and math.floor(s.borderSize + 0.5) * px or 0
    StyleBordered(E.bar, s, W, H, b, key)
    SetFont(E.text, s, s.fontSize)
    E.text:ClearAllPoints()
    local ep = c.textPos or "CENTER"
    local edx, edy = TextOffset(c)
    E.text:SetPoint(ep, E.bar.sb, ep, (ep == "LEFT" and 4 or (ep == "RIGHT" and -4 or 0)) + edx, edy)
    local X = CLASSRES[key]        -- (T-536) the class block's own part (Doom Winds: marks and lines), if loaded
    if X and X.LayoutBar then X.LayoutBar(E, c, W, H, b, px) end
    return W, H, b, px
end

-- (T-536) The Soul Fragments bar (Features/Res_Souls.lua, Demon Hunter) and the Arcane Salvo bar (Features/Res_Salvo.lua,
-- Mage) moved out of this file; they register in R.CLASSRES (below the helpers at the top) and are called through it.

-- The Dominion of Argus bar (the numbers come from Dominion.lua, all plain; it
-- calls this once for each change, nothing runs per frame). Each demon's segment
-- drains by itself: a duration object made from our own plain start time and
-- length runs the StatusBar (SetTimerDuration, RemainingTime), one object per
-- segment, reused. The first to leave is on the left. After the 1st cast of a
-- pair the next empty segment is half filled in a dim colour. A thin line along
-- the bottom drains with the portal. Not sure: grey segments, "?" after the count.
local DIM = 0.45
local function RunTimer(sb, dur, start, len)
    local I, T = Enum.StatusBarInterpolation, Enum.StatusBarTimerDirection
    dur:SetTimeFromStart(start, len)
    sb:SetTimerDuration(dur, I and I.Immediate, T and T.RemainingTime)
end

local function StopTimer(sb)
    if sb.ClearTimerDuration then pcall(sb.ClearTimerDuration, sb) end
end

-- The "timer" display's seconds left: our own plain clock, 10 times a second, and
-- only while the portal is open AND that display is on AND the bar is shown. The
-- ticker stops itself on the first tick that finds any of them gone, and every
-- way out (UpdateDominion, the layout) stops it at once.
local function StopDominionTick(F)
    if F and F.tick then
        F.tick:Cancel()
        F.tick = nil
    end
end

local function DominionSeconds(F)
    if not NS.Dominion then return false end
    local v = NS.Dominion.Get()
    if not v.portalStart then
        F.timeText:SetText("")
        return false
    end
    local left = v.portalStart + v.portalLen - GetTime()
    -- (T-516) formatted by the FontString (the same "%.1f" text): no Lua string per tick
    F.timeText:SetFormattedText("%.1f", left > 0 and left or 0)
    return true
end

-- (T-516) the tick's body, made once (it was a new closure on every tick, 10 a second): F is passed to pcall
local function DominionTickBody(F)
    local cfg = DB() and DB().dominion
    if not (cfg and cfg.display == "timer" and F.anchor:IsShown()) then return false end
    return DominionSeconds(F)
end

local function DominionTickOn(F)
    if F.tick then return end
    F.tick = C_Timer.NewTicker(0.1, function()
        local ok, keep = pcall(DominionTickBody, F)
        if not ok then
            if NS.Error then NS.Error("Dominion seconds", keep) end
            keep = false
        end
        if not keep then StopDominionTick(F) end
    end)
end

function R.UpdateDominion()
    local F = R.frames.dominion
    if not (F and F.segs and F.holder) then return end
    if not F.anchor:IsShown() then
        StopDominionTick(F)
        return
    end
    if not NS.Dominion then return end
    local cfg = DB().dominion
    local v = NS.Dominion.Get()
    local timerOnly = cfg.display == "timer"
    local c = v.sure and cfg.color or GREY
    local n = v.number
    local a = c[4] or 1
    for i, seg in ipairs(F.segs) do
        local sb = seg.sb
        if timerOnly then
            -- no segments in this display: nothing left running in them
            if seg.timedStart then
                StopTimer(sb)
                seg.timedStart = nil
            end
        elseif i <= n then
            local d = v.demons[i]
            sb:SetStatusBarColor(c[1], c[2], c[3], a)
            if seg.timedStart ~= d.start then
                sb:SetMinMaxValues(0, 1)
                local dur = F.durs[i]
                if not dur and C_DurationUtil and C_DurationUtil.CreateDuration then
                    dur = C_DurationUtil.CreateDuration()
                    F.durs[i] = dur
                end
                if not (dur and pcall(RunTimer, sb, dur, d.start, d.len)) then sb:SetValue(1) end
                seg.timedStart = d.start
            end
        else
            if seg.timedStart then
                StopTimer(sb)
                seg.timedStart = nil
            end
            sb:SetMinMaxValues(0, 1)
            if i == n + 1 and v.pair == 1 then
                sb:SetStatusBarColor(c[1], c[2], c[3], a * DIM)
                sb:SetValue(0.5)
            else
                sb:SetValue(0)
            end
        end
    end
    -- the portal
    local P = F.portal
    if v.portalStart then
        P:SetStatusBarColor(unpack(cfg.colorTimer))
        if F.portalStart ~= v.portalStart then
            P:SetMinMaxValues(0, 1)
            local dur = F.portalDur
            if not dur and C_DurationUtil and C_DurationUtil.CreateDuration then
                dur = C_DurationUtil.CreateDuration()
                F.portalDur = dur
            end
            if not (dur and pcall(RunTimer, P, dur, v.portalStart, v.portalLen)) then P:SetValue(1) end
            F.portalStart = v.portalStart
        end
    else
        -- no portal: the strip stays, empty
        if F.portalStart then
            StopTimer(P)
            F.portalStart = nil
        end
        P:SetValue(0)
    end
    -- the count on the right end (R.DominionText: nothing at 0, "?" when not sure)
    F.text:SetText(R.DominionText(cfg, n, v.total, v.sure))
    -- the seconds left on the left (the timer display), ticking while a portal is open
    if timerOnly and v.portalStart then
        DominionSeconds(F)
        DominionTickOn(F)
    else
        StopDominionTick(F)
        F.timeText:SetText("")
    end
end

-- (T-536) the rune feeding (UpdateRunes, its 0.05 s ticker, R.RuneColours) is in Features/Res_Runes.lua (Death
-- Knight only), reached through R.CLASSRES.runes; no entry = not a Death Knight, nothing to feed.
function R.UpdateClass()
    local F = R.frames.class
    if not (F and F.anchor:IsShown() and F.pt) then return end
    local pt = F.pt
    if pt == PT.Runes then
        local X = CLASSRES.runes
        if X then X.Update(F) end
        return
    end
    local s = DB()
    local raw = F.mod > 1 and UnitPower("player", pt, true) or UnitPower("player", pt)
    local r, g, b = ClassColor(pt)
    if not s.class.colorByType then r, g, b = unpack(s.class.color) end
    if F.look == "bar" and F.one then
        -- one fill over every point: 0 to max (in raw units), so partial points fill smoothly
        local sb = F.one.sb
        sb:SetMinMaxValues(0, F.n * F.mod)
        sb:SetValue(raw)
        FeedTints("class", 1, 0, F.n * F.mod, raw)
    else
        for i = 1, F.n do
            local sb = F.segs[i].sb
            sb:SetMinMaxValues((i - 1) * F.mod, i * F.mod)
            sb:SetValue(raw)
            FeedTints("class", i, (i - 1) * F.mod, i * F.mod, raw)
        end
    end
    -- colour steps by amount, the same raw value for every fill; else the plain colour
    local have, cr, cg, cb, ca = AmountColor("class", raw)
    if have then ColourClassFill(F, cr, cg, cb, ca) else ColourClassFill(F, r, g, b) end
    -- per-point layers and buff slots (T-210): the same raw value, one range per point
    local okP, errP = pcall(UpdatePoints, F, raw)
    if not okP and NS.Error then NS.Error("class points", errP) end
    for i = 1, F.n do
        FeedTints("classpt", i, (i - 1) * F.mod, i * F.mod, raw)
    end
    UpdateLineColours(F, raw)
    -- the count: a secret number is fine to hand to the text as it is
    if textDue and F.text:IsShown() then
        -- (T-414) with fragments (F.mod > 1, soul shards: 38 -> "3.8") a plain raw value shows one decimal,
        -- a whole one none; the text is built only when the raw value changed. A secret raw value keeps
        -- the whole count, handed to SetText as it is (never divided or compared).
        if F.mod > 1 and not issecret(raw) and type(raw) == "number" then
            if F.textRaw ~= raw or F.textPt ~= pt then
                F.textRaw, F.textPt = raw, pt
                if raw % F.mod == 0 then
                    F.text:SetText(string.format("%d", raw / F.mod))
                else
                    F.text:SetText(string.format("%.1f", raw / F.mod))
                end
            end
        else
            F.textRaw = nil
            F.text:SetText(UnitPower("player", pt))
        end
    end
end

----------------------------------------------------------------------------
-- Layout and visibility
----------------------------------------------------------------------------

R.forceShow = false   -- options window / unlock mode: show even when the rules say hide

local function Wanted()
    local s = DB()
    if R.forceShow then return true end
    if UnitHasVehicleUI and UnitHasVehicleUI("player") then return false end
    if s.visibility == "combat" then return InCombatLockdown() == true end
    if s.visibility == "combatOrTarget" then
        return InCombatLockdown() == true or (UnitExists("target") and UnitCanAttack("player", "target")) == true
    end
    return true
end

-- bottom to top: power, class points, Soul Fragments, extra mana, Stagger, Doom Winds,
-- Dominion of Argus
-- (Arcane Salvo sits right above the class resource, Arcane Charges, as the Soul Fragments
-- bar sits above the power bar of a Devourer: no spec has both)
local ORDER = { "power", "class", "souls", "salvo", "mana", "stagger", "doomwinds", "dominion" }

-- is this bar on (switched on, on for this spec, and the spec has it)?
-- The rules of the moment (combat, vehicle) are not part of it.
local function IsOn(key)
    local s = DB()
    if not (s[key] and s[key].enabled and R.SpecOn(key)) then return false end
    if key == "class" then return R.ClassPower() ~= nil end
    if key == "souls" then return R.HasSouls() end
    if key == "salvo" then return R.HasSalvo() end
    if key == "mana" then return R.WantsExtraMana() end
    if key == "stagger" then return R.HasStagger() end
    if key == "doomwinds" then return R.HasDoomWinds() end
    if key == "dominion" then return R.HasDominion() end
    return true
end

-- The automatic place of the extra mana / Stagger bar: 1 screen pixel above the
-- bar under it (the nearest lower one that is on), else where the power bar
-- sits by default. Worked out each time, so it follows what is shown. A place
-- that would hang the bar from itself (a bar under it anchored to it by hand)
-- is never used: the default place of the power bar instead.
function R.AutoPos(key)
    local under
    for _, k in ipairs(ORDER) do
        if k == key then break end
        if IsOn(k) then under = k end
    end
    local spot = { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0, y = -210 }
    -- a bar this spec doesn't have hangs from nothing: a bar anchored to it (a
    -- shared profile) can't be drawn into a circle through it
    if key == "mana" and not R.HasExtraMana() then return spot end
    if key == "stagger" and not R.HasStagger() then return spot end
    if key == "souls" and not R.HasSouls() then return spot end
    if key == "salvo" and not R.HasSalvo() then return spot end
    if key == "doomwinds" and not R.HasDoomWinds() then return spot end
    if key == "dominion" and not R.HasDominion() then return spot end
    if not under then return spot end
    local pos = { point = "BOTTOM", relTo = "group:res:" .. under, relPoint = "TOP", x = 0, y = NS.PixelSize(UIParent) }
    local U = NS.Unlock
    if U and U.WouldLoop and U.WouldLoop("res:" .. key, pos.relTo) then return spot end
    return pos
end

-- the place in use: a plain saved one, else (nil or { auto = true }) the automatic one
local function PosOf(key)
    local p = DB()[key] and DB()[key].pos
    if p and not p.auto then return p end
    if AUTO[key] then return R.AutoPos(key) end
    return p
end

function R.ApplyPositions()
    for key, F in pairs(R.frames) do
        local pos = PosOf(key)
        if pos then NS.Unlock.ApplyPos(F.anchor, pos) end
    end
    -- the cast bar's default place follows these (Castbars.lua)
    if NS.Castbars and NS.Castbars.ApplyPositions then NS.Castbars.ApplyPositions() end
end

-- The resource bars shown now, as unlock keys: the top one and the bottom
-- one (the class resource sits above the power bar), nil when not shown.
function R.Stack()
    local top, bottom
    for _, key in ipairs(ORDER) do
        if IsOn(key) then
            top = "group:res:" .. key
            bottom = bottom or top
        end
    end
    return top, bottom
end

-- The Dominion of Argus bar's row of segments, as the class resource lays it out:
-- whole pixels, gap respected, the border like there (gap 0: one border round the row).
-- on the object F (the real bar's, or the options sample's) at the size cw x ch (the
-- segments' width and height of the settings); returns the geometry (R.DominionRow's table)
local function LayoutDominionOn(F, s, cw, ch)
    local c = s.dominion
    local n = #F.segs
    local bp = s.border and s.borderSize or 0
    local timerOnly = c.display == "timer"
    local g = R.DominionRow(F.anchor, cw, ch, c.gap or 3, c.timerHeight or 4, bp, c.display)
    local px, W, segs, segH, top, shared = g.px, g.W, g.segs, g.segH, g.top, g.shared
    F.anchor:SetSize(W, g.H)
    if not F.rowBorder then
        F.rowBorder = NS.Outline(F.anchor)
        F.rowBorder:SetTexture(WHITE)
    end
    -- the shared border goes round the segments only, not the strip
    F.rowBorder:ClearAllPoints()
    F.rowBorder:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", 0, 0)
    F.rowBorder:SetSize(W, g.rowH)
    F.holder:ClearAllPoints()
    F.holder:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", 0, 0)
    F.holder:SetSize(W, timerOnly and g.timerH or g.rowH)
    local bpx = math.floor(bp + 0.5) * px
    F.rowBorder:SetThickness(bpx)
    F.rowBorder:SetShown(shared and bp > 0 and not timerOnly)
    F.rowBorder:SetVertexColor(unpack(s.borderColor))
    local own = shared and 0 or bpx
    for i = 1, n do
        local seg = F.segs[i]
        if timerOnly then
            -- no segments in this display
            StopTimer(seg.sb)
            seg.timedStart = nil
            seg:Hide()
        else
            StyleBordered(seg, s, segs[i].w, segH, own, "dominion")
            if shared and bpx > 0 then
                seg.border:ClearAllPoints()
                seg.border:SetPoint("TOPLEFT", -bpx, bpx)
                seg.border:SetPoint("BOTTOMRIGHT", bpx, -bpx)
                seg.border:SetThickness(bpx)
                seg.border:Show()
            end
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", segs[i].x, -top)
            seg:Show()
            seg.timedStart = nil          -- restyled: the timers are fed again
        end
    end
    -- the portal's strip under the segments: as wide as the bar, a segment's look
    -- (its own border even at gap 0), the bar's texture with colorTimer inside
    StyleBordered(F.strip, s, W, g.timerH, bpx, "dominion")
    F.strip:ClearAllPoints()
    F.strip:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", 0, -g.timerY)
    F.strip:Show()
    F.portalStart = nil
    -- the bar's own text offsets (T-250; missing = 0) move both texts
    local tdx, tdy = TextOffset(c)
    SetFont(F.text, s, s.fontSize)
    F.text:ClearAllPoints()
    F.text:SetPoint("RIGHT", F.holder, "RIGHT", -4 + tdx, tdy)
    SetFont(F.timeText, s, s.fontSize)
    F.timeText:ClearAllPoints()
    F.timeText:SetPoint("LEFT", F.holder, "LEFT", 4 + tdx, tdy)
    F.timeText:SetShown(timerOnly)
    return g
end

-- T-370: the power bar's and the class resource's looks, split out of R.Layout so the real bars
-- and the options sample (R.StyleSample) lay themselves out with the same code. F: the object
-- (R.frames.power / .class, or a sample's). Nothing here reads a unit value; the live tails
-- (amount curves, lines, buff tints, per-point layers) stay in R.Layout.

-- size (whole pixels), border, texture and text of the power bar at w x h; returns px, W, H, border
local function LayoutPowerOn(F, s, w, h)
    local px, W, H = NS.SegmentRow(F.anchor, w, h, 1, 1, s.border and s.borderSize or 0)
    F.anchor:SetSize(W, H)
    local pb = s.border and math.floor(s.borderSize + 0.5) * px or 0
    StyleBordered(F.bar, s, W, H, pb, "power")
    SetFont(F.text, s, s.fontSize)
    F.text:ClearAllPoints()
    local tp = s.power.textPos or "CENTER"
    local tdx, tdy = TextOffset(s.power)
    F.text:SetPoint(tp, F.bar.sb, tp, (tp == "LEFT" and 4 or (tp == "RIGHT" and -4 or 0)) + tdx, tdy)
    return px, W, H, pb
end

-- the class resource's row of n points (mod raw units each) at w x h: row border, the one-bar
-- look with its pixel dividers or the segments; sets F.n, F.mod, F.look; returns px, W, H
local function LayoutClassOn(F, s, n, mod, w, h)
    F.n, F.mod = n, mod
    local bp = s.border and s.borderSize or 0
    local px, W, H, segs, segH, top, shared = NS.SegmentRow(F.anchor, w, h, n, s.class.gap, bp)
    F.anchor:SetSize(W, H)
    -- gap 0: one border around the row, its colour making the dividers
    if not F.rowBorder then
        F.rowBorder = NS.Outline(F.anchor)
        F.rowBorder:SetAllPoints()
        F.rowBorder:SetTexture(WHITE)
    end
    local bpx = math.floor(bp + 0.5) * px
    F.rowBorder:SetThickness(bpx)
    F.rowBorder:SetShown(shared and bp > 0)
    F.rowBorder:SetVertexColor(unpack(s.borderColor))
    local own = shared and 0 or math.floor(bp + 0.5) * px
    F.look = R.ClassLook()
    if F.look == "bar" then
        -- one bordered bar as big as the row, dividers between the points
        for i = 1, #F.segs do F.segs[i]:Hide() end
        F.rowBorder:Hide()
        local one = One(F)
        StyleBordered(one, s, W, H, bpx, "class")
        one:ClearAllPoints()
        one:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", 0, 0)
        one:Show()
        local c = s.class
        local dpx = math.max(1, math.floor((tonumber(c.dividerWidth) or 1) + 0.5))
        local col = (type(c.dividerColor) == "table" and c.dividerColor) or { 0, 0, 0, 1 }
        local inner = math.max(px, W - 2 * bpx)
        for i = 1, n - 1 do
            local d = one.divs[i]
            if not d then
                -- on a frame above the per-point layers (T-210), under the lines
                if not F.divHolder then
                    F.divHolder = CreateFrame("Frame", nil, F.anchor)
                    F.divHolder:SetAllPoints()
                    F.divHolder:SetFrameLevel(F.anchor:GetFrameLevel() + 28)
                end
                d = F.divHolder:CreateTexture(nil, "OVERLAY")
                d:SetTexture(WHITE)
                one.divs[i] = d
            end
            -- at i/n of the inner width, on whole pixels
            local x = math.floor(inner * i / n / px + 0.5) * px - math.floor(dpx / 2) * px
            d:ClearAllPoints()
            d:SetPoint("TOPLEFT", one.sb, "TOPLEFT", x, 0)
            d:SetPoint("BOTTOMLEFT", one.sb, "BOTTOMLEFT", x, 0)
            d:SetWidth(dpx * px)
            d:SetVertexColor(col[1] or 0, col[2] or 0, col[3] or 0, col[4] or 1)
            d:Show()
        end
        for i = n, #one.divs do one.divs[i]:Hide() end
        if F.divHolder then F.divHolder:Show() end
    else
        if F.one then F.one:Hide() end
        -- the dividers sit on a frame of their own (above the per-point layers), not on
        -- the one bar: leaving the one-bar look hides them with it (T-256)
        if F.divHolder then F.divHolder:Hide() end
        for i = 1, n do
            local seg = Seg(F, i)
            StyleBordered(seg, s, segs[i].w, segH, own, "class")
            if shared and bpx > 0 then
                -- the outline reaches out over the row's border: b-wide dividers
                seg.border:ClearAllPoints()
                seg.border:SetPoint("TOPLEFT", -bpx, bpx)
                seg.border:SetPoint("BOTTOMRIGHT", bpx, -bpx)
                seg.border:SetThickness(bpx)
                seg.border:Show()
            end
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", F.anchor, "TOPLEFT", segs[i].x, -top)
            seg:Show()
        end
        for i = n + 1, #F.segs do F.segs[i]:Hide() end
    end
    return px, W, H
end

-- font and place of the class text (the count)
local function LayoutClassText(F, s)
    SetFont(F.text, s, s.class.fontSize or s.fontSize)
    F.text:ClearAllPoints()
    local cp = s.class.textPos or "CENTER"
    local cdx, cdy = TextOffset(s.class)
    if cp == "ABOVE" then
        F.text:SetPoint("BOTTOM", F.anchor, "TOP", cdx, 3 + cdy)
    elseif cp == "OUTRIGHT" then
        F.text:SetPoint("LEFT", F.anchor, "RIGHT", 4 + cdx, cdy)
    elseif cp == "OUTLEFT" then
        F.text:SetPoint("RIGHT", F.anchor, "LEFT", -4 + cdx, cdy)
    else
        F.text:SetPoint(cp, F.anchor, cp, (cp == "LEFT" and 4 or (cp == "RIGHT" and -4 or 0)) + cdx, cdy)
    end
    F.text:SetShown(s.class.showText == true)
end

local function LayoutDominion(s, show)
    local c = s.dominion
    local F = R.frames.dominion
    if not IsOn("dominion") then
        if F then
            StopDominionTick(F)
            F.anchor:Hide()
        end
        return
    end
    F = BuildDominion()
    LayoutDominionOn(F, s, c.width, c.height)
    -- the seconds come back through the update that follows the layout
    StopDominionTick(F)
    F.timeText:SetText("")
    F.anchor:SetShown(show)
end

----------------------------------------------------------------------------
-- The options preview's view of the bars (T-250)
-- R.IsOn(key)   the visibility rule of the real bars: switched on, on for this spec and
--               the spec has it (key: power, class, souls, salvo, mana, stagger, doomwinds,
--               dominion). The rules of the moment (combat, vehicle) are not part of it.
-- R.ORDER       the stacking order, bottom to top (a copy: changing it changes nothing)
--
-- The samples of the options preview (R.NewSample / StyleSample / PaintSample / SampleText and the extras'
-- *ExtraSample names) are in UI/Samples.lua (Options part, T-529); they use the layout and paint code of the real
-- bars through R.SampleParts below.
----------------------------------------------------------------------------

R.IsOn = IsOn
R.ORDER = { unpack(ORDER) }

-- (T-529) What the sample painters of UI/Samples.lua share with the real bars: the build / layout / paint helpers
-- and constants of this file, handed over read only when that file loads (a function, so each name is read when
-- it is called: a local assigned later in this file is seen).
function R.SampleParts()
    return {
        BuildBarOn = BuildBarOn, BuildClassOn = BuildClassOn, BuildDominionOn = BuildDominionOn,
        ClassColor = ClassColor, ColorOf = ColorOf, ColourClassFill = ColourClassFill, DB = DB, DIM = DIM,
        DoomCFG = DoomCFG, DoomMode = DoomMode,
        HideLines = HideLines, HidePoints = HidePoints,
        LayoutBarOn = LayoutBarOn, LayoutClassOn = LayoutClassOn, LayoutClassText = LayoutClassText,
        LayoutDominionOn = LayoutDominionOn, LayoutLines = LayoutLines, LayoutPowerOn = LayoutPowerOn,
        LayoutSlices = LayoutSlices, MakeAnchor = MakeAnchor,
        -- (T-536) PaintDoom / PaintSouls / SOUL_MAX come from the class files: nil when this class has no such block
        NewPointBar = NewPointBar, NormRules = NormRules, PT = PT,
        PaintDoom = CLASSRES.doomwinds and CLASSRES.doomwinds.Paint, PaintSouls = CLASSRES.souls and CLASSRES.souls.Paint,
        PointCfg = PointCfg, PointRegion = PointRegion, PowerColor = PowerColor,
        SOUL_MAX = CLASSRES.souls and CLASSRES.souls.SOUL_MAX,
        STAG_HIGH = STAG_HIGH, STAG_LOW = STAG_LOW, STAG_MID = STAG_MID, Segments = Segments,
        SetPowerText = SetPowerText, SetStaggerText = SetStaggerText, SpecIndex = SpecIndex, TextOf = TextOf,
        lastMax = lastMax,
    }
end

local shownQueued = false      -- T-389: a deferred R.ApplyShown is waiting (a full layout clears it)

function R.Layout()
    if not NS.db then return end
    shownQueued = false        -- this layout shows and hides everything itself
    local s = DB()
    local show = Wanted()

    local P = BuildPower()
    local pOn = s.power.enabled and R.SpecOn("power") and show
    do  -- whole pixels, a border exactly borderSize pixels wide (T-370: the shared LayoutPowerOn)
        local px, W, H, pb = LayoutPowerOn(P, s, s.power.width, s.power.height)
        -- colour steps and lines (T-202), from plain numbers
        local ppt, ptoken = UnitPowerType("player")
        local pmax = PlainMaxOf(ppt)
        local base = s.power.colorByType and { PowerColor(ptoken, ppt) } or s.power.color
        PrepAmount("power", s.power, pmax, 1, base)
        LayoutLines(P, P.linesHolder, s.power, pmax, 1, 0, math.max(px, W - 2 * pb), 0, px)
        BuildTints("power", s.power, P.bar.sb, { P.bar.sb }, pOn and true or false)
    end
    P.anchor:SetShown(pOn)

    local F = BuildClass()
    local pt = R.ClassPower()
    F.pt = pt
    local XR = CLASSRES.runes       -- (T-536) T-389: the rune state colours, read by the rune feeding
    if XR then XR.Prepare() end
    local cOn = s.class.enabled and R.SpecOn("class") and show and pt ~= nil
    if pt then
        local n, mod = Segments(pt)
        LayoutClassOn(F, s, n, mod, s.class.width, s.class.height)    -- T-370: shared with the sample
    else
        F.anchor:SetSize(s.class.width, s.class.height)
        F.look = "segments"
        if F.one then F.one:Hide() end
        if F.divHolder then F.divHolder:Hide() end
    end
    -- colour steps and lines of the class resource (T-202). The x space is the fill's: raw
    -- units (points * mod). Runes colour themselves; they get neither.
    if pt and pt ~= PT.Runes then
        local n, mod = F.n, F.mod
        local cr, cg, cb = ClassColor(pt)
        local base = s.class.colorByType and { cr, cg, cb, 1 } or s.class.color
        PrepAmount("class", s.class, n, mod, base)
        local px = NS.PixelSize(F.anchor)
        local bpx = math.floor((s.border and s.borderSize or 0) + 0.5) * px
        local W = F.anchor:GetWidth()
        if F.look == "bar" then
            LayoutLines(F, F.linesHolder, s.class, n, mod, bpx, math.max(px, W - 2 * bpx), bpx, px)
        else
            -- segments: over the whole row
            LayoutLines(F, F.linesHolder, s.class, n, mod, 0, W, 0, px)
        end
        -- buff colours: one tint bar over the one bar, or one over each segment
        local fills = ClassFills(F)
        F.fills = fills
        BuildTints("class", s.class, F.anchor, fills, cOn and true or false)
        -- per-point colours, charged points, essence regen (T-210)
        F.cOn = cOn and true or false
        local okP, errP = pcall(LayoutPoints, F, s.class, pt, n, mod, W, bpx, px)
        if not okP and NS.Error then NS.Error("class points", errP) end
    else
        F.fills = nil
        PrepAmount("class", nil, nil, 1, { 1, 1, 1, 1 })
        HideLines(F)
        BuildTints("class", nil)
        HidePoints(F)
        tintEntries.classpt = {}
    end
    LayoutClassText(F, s)
    F.anchor:SetShown(cOn)

    -- Soul Fragments, extra mana, Stagger and Doom Winds: nothing is built while a bar is off
    for _, key in ipairs({ "souls", "salvo", "mana", "stagger", "doomwinds" }) do
        local c = s[key]
        local E = R.frames[key]
        if IsOn(key) then
            -- sized and styled while hidden too: bars hang from it (as the power bar's)
            E = BuildBar(key)
            local W, H, b, px = LayoutBarOn(E, key, s, c.width, c.height)
            if key == "mana" then
                local mmax = PlainMaxOf(PT.Mana)
                local base = c.colorByType and { PowerColor("MANA", PT.Mana) } or c.color
                PrepAmount("mana", c, mmax, 1, base)
                LayoutLines(E, E.linesHolder, c, mmax, 1, 0, math.max(px, W - 2 * b), 0, px)
                BuildTints("mana", c, E.bar.sb, { E.bar.sb }, show and true or false)
            end
            local XS = key == "salvo" and CLASSRES.salvo
            if XS and XS.Layout then
                -- the slot's entry (T-252); a failure only costs this bar's fill
                local okS, errS = pcall(XS.Layout, E, c, s, show and true or false)
                if not okS and NS.Error then NS.Error("Arcane Salvo", errS) end
            end
            E.anchor:SetShown(show)
        elseif E then
            E.anchor:Hide()
        end
        if key == "mana" and not IsOn("mana") then BuildTints("mana", nil) end
        if key == "salvo" and not IsOn("salvo") then tintEntries.salvo = {} end
    end
    -- UNIT_AURA is watched only while the Soul Fragments bar is on
    local XA = CLASSRES.souls      -- (T-536) only the Demon Hunter file registers this
    if XA and XA.Active then XA.Active(IsOn("souls")) end
    -- the Doom Winds counting runs only while its bar is on (a talent change that
    -- makes the bar appear or go comes here through the layout)
    if NS.DoomWinds then NS.DoomWinds.SetActive(IsOn("doomwinds")) end
    LayoutDominion(s, show)
    if NS.Dominion then NS.Dominion.SetActive(IsOn("dominion")) end

    -- buff colour slots: handed over when changed, faded with their bars (T-203)
    PublishTints()
    ShowTints("power", pOn and true or false)
    ShowTints("mana", IsOn("mana") and show and true or false)
    ShowTints("salvo", IsOn("salvo") and show and true or false)
    ShowTints("class", cOn and true or false)
    ShowTints("classpt", cOn and true or false)

    R.ApplyPositions()
    R.UpdatePower()
    R.UpdateClass()
    R.UpdateMana()
    R.UpdateStagger()
    UpdateRes("souls")
    UpdateRes("doomwinds")
    R.UpdateDominion()
    R.SyncPoll()    -- (T-426) the 30 Hz ticker follows what is shown
    if NS.Unlock.active then NS.Unlock.Refresh() end
end

-- T-389: only the visibility part of R.Layout, for the events that change nothing else (target
-- change, combat start): Wanted() and each bar's IsOn decide what is shown; the bars, curves,
-- anchors and tints are not rebuilt, and the sizes are the settings' (UNIT_MAXPOWER and the
-- settings queue their own full layout). Callers in an event handler must defer it a frame
-- (QueueShown below): InCombatLockdown() is still false inside PLAYER_REGEN_DISABLED.
function R.ApplyShown()
    if not NS.db then return end
    local s = DB()
    local show = Wanted()
    local P, F = R.frames.power, R.frames.class
    local pOn = (s.power.enabled and R.SpecOn("power") and show) and true or false
    if P then P.anchor:SetShown(pOn) end
    local cOn = (F and s.class.enabled and R.SpecOn("class") and show and F.pt ~= nil) and true or false
    if F then F.anchor:SetShown(cOn) end
    -- the extra bars: only the ones that are on are drawn (R.Layout hid the others)
    for _, key in ipairs(ORDER) do
        if key ~= "power" and key ~= "class" then
            local E = R.frames[key]
            if E and IsOn(key) then E.anchor:SetShown(show) end
        end
    end
    ShowTints("power", pOn)
    ShowTints("mana", IsOn("mana") and show and true or false)
    ShowTints("salvo", IsOn("salvo") and show and true or false)
    ShowTints("class", cOn)
    ShowTints("classpt", cOn)
    -- a bar that was hidden has not been fed: the same updates as the end of R.Layout
    R.UpdatePower()
    R.UpdateClass()
    R.UpdateMana()
    R.UpdateStagger()
    UpdateRes("souls")
    UpdateRes("doomwinds")
    R.UpdateDominion()
    R.SyncPoll()    -- (T-426)
end

-- what a resource covers, for unlock mode
function R.Extent(key)
    local s = DB()[key]
    if key == "dominion" and NS.Dominion then
        -- the segments plus the portal strip, worked out as the layout does
        local D = DB()
        local F = R.frames.dominion
        local g = R.DominionRow(F and F.anchor or UIParent, s.width, s.height, s.gap or 3,
            s.timerHeight or 4, D.border and D.borderSize or 0, s.display)
        return g.W, g.H, "CENTER"
    end
    return s.width, s.height, "CENTER"
end

----------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------

local ev = CreateFrame("Frame")
local layoutQueued = false
local function RunQueuedLayout()
    layoutQueued = false
    R.Layout()
end
-- (T-506) in the first frames of a session (out of combat, not ADDON_LOADED) the layout waits for a LATER frame
-- than the build's tick (NS.LoadLater, Sources/Container/Stage.lua): a C_Timer.After(0) from the login events fires
-- in that same tick (2.6 ms). Until it ran the bars do not exist (R.Layout makes them), so nothing is unplaced.
-- Asked again when the timer fires, so one armed inside ADDON_LOADED (R.Init) is deferred too.
local function TimerLayout()
    if NS.LoadLater and NS.LoadLater(RunQueuedLayout) then return end
    RunQueuedLayout()
end
local function QueueLayout()
    if layoutQueued then return end
    layoutQueued = true
    if NS.LoadLater and NS.LoadLater(RunQueuedLayout) then return end
    C_Timer.After(0, TimerLayout)
end
R.QueueLayout = QueueLayout

-- T-389: target change and combat start only change what is shown. One prebuilt callback and a flag
-- (no closure per event), deferred a frame like QueueLayout: InCombatLockdown() (Wanted) is still
-- false inside PLAYER_REGEN_DISABLED. A full layout that runs first clears the flag.
local function RunShown()
    if not shownQueued then return end
    shownQueued = false
    R.ApplyShown()
end
local function QueueShown()
    if shownQueued then return end
    shownQueued = true
    C_Timer.After(0, RunShown)
end

-- T-404: the power token UNIT_POWER_FREQUENT names for each class resource (Enum.PowerType key)
local CLASS_TOKEN = { SoulShards = "SOUL_SHARDS", ComboPoints = "COMBO_POINTS", HolyPower = "HOLY_POWER",
    Chi = "CHI", ArcaneCharges = "ARCANE_CHARGES", Essence = "ESSENCE", Runes = "RUNES" }
local tokenPt, tokenOfPt = nil, nil     -- the class pt the cached token belongs to

-- (T-426) the handler is R.OnEvent, looked up at each event, so /mab perf can time it (Debug/Probe.lua)
function R.OnEvent(_, event, unit, powerToken)
    if event == "UNIT_POWER_FREQUENT" or event == "UNIT_POWER_UPDATE" then
        -- T-404: the class points are whole numbers that change only with this event, so they
        -- are fed here and no longer every frame; any other power asks the poll for a fill now
        -- (the 30 Hz poll would catch it within 33 ms anyway). The token is compared only when
        -- it is a plain string; a secret or missing token feeds both, as before.
        local F = R.frames.class
        local isClass = true
        if F and F.pt and not issecret(powerToken) and type(powerToken) == "string" then
            if tokenPt ~= F.pt then
                tokenPt = F.pt
                tokenOfPt = CLASS_TOKEN[R.ClassKey(F.pt) or ""]
            end
            if tokenOfPt then
                isClass = powerToken == tokenOfPt
            end
        end
        if isClass and F and F.pt then R.UpdateClass() end
        -- (T-426) another power: the 30 Hz ticker fills it within 33 ms (it used to be asked for a
        -- fill in this frame through nextFill)
    elseif event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_REGEN_DISABLED" then
        QueueShown()
    elseif event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        R.UpdateStagger()
    elseif event == "UNIT_MAXPOWER" then
        -- a new maximum may change the segment count
        QueueLayout()
    elseif event == "RUNE_POWER_UPDATE" then
        R.UpdateClass()
    elseif event == "UNIT_POWER_POINT_CHARGE" then
        R.UpdateCharged()
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        -- the set bonus can raise Arcane Salvo's maximum: the layout reads it again (out of combat)
        if R.HasSalvo() then QueueLayout() end
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        -- a screen pixel is a different size now: re-snap everything
        QueueLayout()
        if NS.Display.built then C_Timer.After(0, NS.Display.StyleAll) end
    else
        QueueLayout()
    end
end
ev:SetScript("OnEvent", function(...) R.OnEvent(...) end)

-- About 30 times a second while a bar is shown (T-404; it was every frame): the
-- game predicts regenerating power (energy, mana, focus, essence) between its
-- server updates, and UNIT_POWER_FREQUENT only arrives in steps, so reading it
-- often gives a smooth fill; with "smooth" on, the bar's ExponentialEaseOut
-- glides between two reads. A few SetValue calls, and the values may stay
-- secret: nothing is compared here (the throttle is GetTime, a plain number).
-- The class points are fed by their power event (above); only the essence
-- regen fill is read here, it moves between events.
-- (T-401) the body is R.Poll, looked up each frame, so /mab perf start can time it (Debug/Probe.lua)
-- (T-426) a C_Timer ticker (1/30 s) that runs only while a bar it fills is shown, not an OnUpdate on
-- every frame. The Soul Fragments redraw is not here: its aura handler arms a one-frame OnUpdate on the
-- poll frame (SoulsFlush). Every tick fills; the text part is due about every TEXT_EVERY seconds (T-397).
function R.Poll()
    if not NS.db then return end
    local now = GetTime()
    if now >= nextText then
        nextText = now + TEXT_EVERY
        textDue = true
    else
        textDue = false
    end
    local P, F = R.frames.power, R.frames.class
    local M, S = R.frames.mana, R.frames.stagger
    if M and M.anchor and M.anchor:IsShown() then R.UpdateMana() end
    -- Stagger moves with each tick of the damage, not with an event of its own
    if S and S.anchor and S.anchor:IsShown() then R.UpdateStagger() end
    if P and P.anchor and P.anchor:IsShown() then R.UpdatePower() end
    if F and F.regenAny and F.anchor and F.anchor:IsShown() then UpdateRegen(F) end
    textDue = true      -- calls from outside the poll write the text at once
end

-- the ticker's callback: made once; R.Poll is looked up at each tick (the Probe times it), and an error
-- goes to NS.Error while the ticker goes on
local function PollTick()
    local ok, err = pcall(R.Poll)
    if not ok and NS.Error then NS.Error("resources poll", err) end
end

-- is a bar that R.Poll fills shown now (the same tests as R.Poll)
local function PollWanted()
    local P, F = R.frames.power, R.frames.class
    local M, S = R.frames.mana, R.frames.stagger
    return (M and M.anchor and M.anchor:IsShown())
        or (S and S.anchor and S.anchor:IsShown())
        or (P and P.anchor and P.anchor:IsShown())
        or (F and F.regenAny and F.anchor and F.anchor:IsShown())
        or false
end

-- starts the ticker when a polled bar is shown, cancels it when none is; never two. Called where the
-- shown state is decided (the end of R.Layout and R.ApplyShown).
-- (T-452) UNIT_POWER_FREQUENT (several a second in combat) feeds only the class points (R.OnEvent: the other
-- powers are filled by the ticker), so it is registered only while the class bar is shown. A bar that
-- becomes shown is fed by the same ApplyShown / Layout that gets here, so no change is missed. Plain
-- boolean: IsShown and the pt field.
local powerEvent = false
local function SyncPowerEvent()
    local F = R.frames.class
    local want = (F and F.pt ~= nil and F.anchor and F.anchor:IsShown()) and true or false
    if want == powerEvent then return end
    powerEvent = want
    if want then ev:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
    else ev:UnregisterEvent("UNIT_POWER_FREQUENT") end
end

function R.SyncPoll()
    SyncPowerEvent()
    if PollWanted() then
        if not R.pollTicker then R.pollTicker = C_Timer.NewTicker(1 / 30, PollTick) end
    elseif R.pollTicker then
        R.pollTicker:Cancel()
        R.pollTicker = nil
        textDue = true      -- no poll: every call writes its text at once
    end
end

function R.Init()
    -- new buff-colour slots start empty: fed once the container has configured them (T-203)
    if NS.Containers then
        NS.Containers.onTintsApplied = function()
            R.UpdatePower()
            R.UpdateMana()
            R.UpdateClass()
        end
    end
    -- (UNIT_POWER_FREQUENT: registered by R.SyncPoll while the class bar is shown, T-452)
    ev:RegisterUnitEvent("UNIT_MAXPOWER", "player")
    ev:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
    ev:RegisterEvent("RUNE_POWER_UPDATE")
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid("UNIT_POWER_POINT_CHARGE") then
        ev:RegisterUnitEvent("UNIT_POWER_POINT_CHARGE", "player")
    end
    ev:RegisterUnitEvent("UNIT_MAXHEALTH", "player")
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    -- only our own spec change matters: other players' don't wake us
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid("PLAYER_SPECIALIZATION_CHANGED") then
        ev:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
    end
    ev:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
    -- a talent change can make the Doom Winds bar appear or go (the layout is redone)
    for _, e in ipairs({ "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "PLAYER_EQUIPMENT_CHANGED" }) do
        if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then
            pcall(ev.RegisterEvent, ev, e)
        end
    end
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    ev:RegisterEvent("UI_SCALE_CHANGED")
    ev:RegisterEvent("DISPLAY_SIZE_CHANGED")
    pcall(ev.RegisterUnitEvent, ev, "UNIT_ENTERED_VEHICLE", "player")
    pcall(ev.RegisterUnitEvent, ev, "UNIT_EXITED_VEHICLE", "player")
    local LABELS = { power = "Power bar", class = "Class resource", mana = "Extra mana bar", stagger = "Stagger bar",
        souls = "Soul Fragments bar", salvo = "Arcane Salvo bar", doomwinds = "Doom Winds bar", dominion = "Dominion of Argus bar" }
    for _, key in ipairs(ORDER) do
        local auto = AUTO[key] == true
        NS.Unlock.Register("res:" .. key, {
            name = LABELS[key],
            anchor = function()
                if key == "dominion" then return BuildDominion().anchor end
                if auto then return BuildBar(key).anchor end
                return Anchor(key).anchor
            end,
            pos = function()
                local p = DB()[key].pos
                if not auto or (p and not p.auto) then return p end
                -- the automatic place, worked out: unlock mode reads it (and the loop
                -- check follows it), and its first change (a drag, a nudge) saves it
                -- as a place of your own
                local r = R.AutoPos(key)
                local view = {}
                setmetatable(view, { __index = r, __newindex = function(t, k, v)
                    local fixed = NS.CopyTable(r)
                    fixed[k] = v
                    DB()[key].pos = fixed
                    setmetatable(t, { __index = fixed, __newindex = fixed })
                end })
                return view
            end,
            setPos = function(p) DB()[key].pos = p end,
            defaultPos = function()
                if auto then return { auto = true } end
                return NS.CopyTable(NS.DEFAULTS.resources[key].pos)
            end,
            extent = function() return R.Extent(key) end,
            shown = function() return IsOn(key) end,
            apply = R.ApplyPositions,
            -- width matching (Unlock.lua): { width = bool, adjust = px }
            match = function() return DB()[key].match end,
            setMatch = function(m) DB()[key].match = m end,
            setWidth = function(w)
                if DB()[key].width == w then return false end
                DB()[key].width = w
                R.Layout()
                return true
            end,
            options = function() NS.OpenOptions("power") end,
        })
    end
    QueueLayout()
end

-- (T-534) read-only view for the /mab debug printers in the diagnostics part (Debug/Report.lua): class points, Soul
-- Fragments and Arcane Salvo. Called only when /mab debug is typed; the tables are the live ones, the printers only
-- read them. A secret in them is printed as a word there (their issecretvalue tests moved with them).
-- (T-536) souls / salvo come from the class files' DebugView; a class without the block gets { on = false } / nil
-- (the printers skip a bar the class does not have)
function R.DebugView()
    local XS, XA = CLASSRES.souls, CLASSRES.salvo
    return {
        tint = tintEntries, PointCfg = PointCfg, NormRules = NormRules, PlainNum = PlainNum,
        souls = XS and XS.DebugView and XS.DebugView() or { on = false },
        salvo = XA and XA.DebugView and XA.DebugView() or nil,
    }
end

-- (T-536) The helpers of this file that the class files (Res_*.lua) need, handed over read only when each of them
-- loads: it runs after this file, so every name is assigned. Only a class that has the file calls it.
function R.ClassResParts()
    return {
        DB = DB, GREY = GREY, SMOOTH = SMOOTH, WHITE = WHITE, PT = PT, Plain = Plain, ClassColor = ClassColor,
        ColorOf = ColorOf, PointCfg = PointCfg, SetFont = SetFont, TextOffset = TextOffset, DoomCFG = DoomCFG,
        tintEntries = tintEntries,
    }
end
