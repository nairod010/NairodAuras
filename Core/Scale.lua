-- Scale: the size maths that every setup, new group and preview shares (core, no windows).
-- Owner: Responsive Rita (Core). Load: core, after Core/Settings.lua.
-- Must not: make frames or write saved settings: it reads the screen height and changes only the style tables handed to it.
-- NS.Scale is the owner; UI/Looks.lua keeps NS.Looks.<name> as aliases of these.
--   NS.Scale.ScreenFactor()    k = UI height / 1080, between 1 and 2 (1 when the height is unknown)
--   NS.Scale.Scaled(v, k, key) v times k in whole numbers; key (a size key) keeps it inside the slider
--   NS.Scale.SCALED            the keys that are sizes (icon sizes, text sizes, bar widths and heights)
--   NS.Scale.ScaleStyle(style [, k])  the sizes of a style that starts from the defaults
--   NS.Scale.GCDHeight(k)      the height of the GCD bar that follows the cast bar: 10 at k = 1
--   NS.Scale.UtilityStep(k)    the Utility icons' step below Essential: 5 at k = 1 (UseStep(n) holds another)
--   NS.Scale.BuffSize(size) / UnbuffSize(size)  the Buffs group's icons: BUFF_RATIO of a main icon size
--   NS.Scale.ToBuffs / FromBuffs / FromUtility(style)  do it to a copied style
--   NS.Scale.SetIconSize(style, size) / UtilitySize(style, essential)
--   NS.Scale.PathGet / PathSet(t, "power.height")  read and write through a dotted path
--   NS.Scale.mainSizes         set by UI/Looks.lua: a function returning the look's main icon sizes (UnbuffSize)
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Settings.lua") end    -- (T-505) per-file load mark

local S = {}
NS.Scale = S

-- "power.height" -> t.power.height; reads and writes through the path
local function Split(path)
    local a, b = path:match("^([^.]+)%.(.+)$")
    if a then return a, b end
    return nil, path
end
local function PathGet(t, path)
    local a, b = Split(path)
    if a then
        local sub = t[a]
        if type(sub) ~= "table" then return nil end
        return sub[b]                   -- a false stays false
    end
    return t[b]
end
local function PathSet(t, path, v)
    local a, b = Split(path)
    if a then
        if type(t[a]) ~= "table" then t[a] = {} end
        t[a][b] = v
    else
        t[b] = v
    end
end
S.PathGet, S.PathSet = PathGet, PathSet

----------------------------------------------------------------------------
-- Sizes follow the screen: k = the UI's height / 1080, between 1 and 2 (about
-- 1.34 at UI scale 0.53 on a 1440p screen, 1 at the usual scales). A look or a
-- setup works it out when it is applied and writes plain whole numbers; nothing
-- changes later by itself. The look tables stay at k = 1 (cards and the big
-- preview fit their box themselves): only what is WRITTEN is scaled.
-- Scaled: icon sizes, text sizes, bar widths and heights. Not scaled (they count
-- in screen pixels or are not sizes): borders, spacing, icon spacing, class.gap,
-- zoom, colours, offsets, places, icons per row.
----------------------------------------------------------------------------

local SCALED = { iconSize = true, iconWidth = true, iconHeight = true, iconFontSize = true, iconNameSize = true, textCustomSize = true,
    iconStackSize = true, fontSize = true, stackSize = true, width = true, height = true,
    nameSize = true, timerSize = true, ["power.height"] = true, ["class.height"] = true }
S.SCALED = SCALED

-- the factor, 1 when the height is nil, zero, secret or not a number
function S.ScreenFactor()
    local h = UIParent and UIParent.GetHeight and UIParent:GetHeight()
    if h == nil or (issecretvalue and issecretvalue(h)) or type(h) ~= "number" or h <= 0 then return 1 end
    local k = h / 1080
    if k < 1 then k = 1 elseif k > 2 then k = 2 end
    return math.floor(k * 1000 + 0.5) / 1000        -- the same number every time, to compare
end

-- the options sliders' largest values: a scaled size stays inside them
local MAXV = { iconSize = 128, iconWidth = 128, iconHeight = 128, iconFontSize = 32, iconStackSize = 32, iconNameSize = 32, textCustomSize = 32,
    fontSize = 32, stackSize = 32, width = 600, height = 60, nameSize = 32, timerSize = 32,
    ["power.height"] = 60, ["class.height"] = 60 }

-- v times k in whole numbers; key (a size key) keeps it inside the slider
local function Scaled(v, k, key)
    if k == nil or k == 1 or type(v) ~= "number" then return v end
    local s = math.floor(v * k + 0.5)
    local top = key and MAXV[key]
    if top and s > top then s = math.max(v, top) end        -- (never below what it was)
    return s
end
S.Scaled = Scaled

-- the Utility step: 5 px smaller than Essential at k = 1, round(5 * k) otherwise.
-- Layouts.lua Place, SetIconSize / UtilitySize here and the guide all use this.
-- S.UseStep(n) holds another step for a while ("Keep my own look" copies sizes
-- that have their own step: the guide sets it while it builds, then S.UseStep(nil)).
local heldStep
function S.UtilityStep(k)
    if k == nil and heldStep then return heldStep end
    return Scaled(5, k or S.ScreenFactor())
end
function S.UseStep(n) heldStep = type(n) == "number" and n >= 0 and n or nil end

-- The GCD bar that sits above the cast bar by itself (castbars.gcd.pos =
-- { auto = true }, set by the welcome setup) is 10 pixels high at k = 1 and
-- grows with the screen: round(10 * k). A look keeps this height on it (a GCD bar
-- with a place of its own takes the look's own value, as before).
function S.GCDHeight(k) return Scaled(10, k or S.ScreenFactor()) end

-- a style that starts from the defaults (a new group copying nothing) gets
-- the sizes of the screen too; a copy of an existing group is never passed here
function S.ScaleStyle(style, k)
    k = k or S.ScreenFactor()
    if k == 1 or type(style) ~= "table" then return end
    for key in pairs(SCALED) do
        if not key:find(".", 1, true) and type(style[key]) == "number" then style[key] = Scaled(style[key], k, key) end
    end
end

-- icon size: square groups get iconSize; a group with its own width / height
-- keeps its proportions (the longer side becomes the look's size)
local function SetIconSize(style, size)
    if style.iconWidth ~= nil or style.iconHeight ~= nil then
        local w, h = style.iconWidth or style.iconSize or size, style.iconHeight or style.iconSize or size
        local k = size / math.max(w, h)
        style.iconWidth, style.iconHeight = math.max(12, math.floor(w * k + 0.5)), math.max(12, math.floor(h * k + 0.5))
    else
        style.iconSize = size
    end
end

-- The Buffs group's icons (cdmList "buffs": the buffs, and the tracked auras when
-- they are shown as icons) are BUFF_RATIO of the main icons (a quarter smaller).
-- This is the only place that has the number: one constant and one helper for
-- everything that sizes them: the looks, the builds without a look, "Keep my own
-- look" and the previews. The size comes from an icon size given to it (the
-- look's, already scaled by k), never from the Essential group's current size,
-- so a fit of the main icons does not move it.
S.BUFF_RATIO = 0.75
function S.BuffSize(size)
    if type(size) ~= "number" then return size end
    return math.max(12, math.floor(size * S.BUFF_RATIO + 0.5))
end
-- and back (a Buffs group used as the model for a main icon group)
function S.UnbuffSize(size)
    if type(size) ~= "number" then return size end
    -- Several sizes shrink to the same number (a quarter smaller: four sizes to
    -- three). The ones that give `size` are lo..hi; the one that comes back is a
    -- main size one of the looks makes on this screen (so a round trip of a
    -- look's own size is exact), else the smallest.
    local lo = math.ceil((size - 0.5) / S.BUFF_RATIO)
    local hi = math.max(lo, math.ceil((size + 0.5) / S.BUFF_RATIO) - 1)
    local k = S.ScreenFactor()
    local mine = {}
    local sizes = S.mainSizes and S.mainSizes()           -- (the looks' icon sizes, at k = 1)
    for _, base in ipairs(sizes or {}) do mine[Scaled(base, k, "iconSize")] = true end
    for c = lo, hi do
        if mine[c] then return math.max(12, c) end
    end
    return math.max(12, lo)
end

-- Utility is a step smaller than Essential (S.UtilityStep: 5 px at k = 1, as
-- Layouts places it): from the Essential group's size in this spec, or from its
-- own size without one
local function UtilitySize(style, essential)
    local ref = essential or style
    local w = ref.iconWidth or ref.iconSize or 36
    local h = ref.iconHeight or ref.iconSize or 36
    local size = math.max(12, math.max(w, h) - S.UtilityStep())
    if style.iconWidth ~= nil or style.iconHeight ~= nil then
        SetIconSize(style, size)        -- its own proportions stay; longer side = Essential's - 5
    else
        style.iconSize = size
    end
end

-- for Layouts.lua Fit: the Essential icons made as wide as the shared bars
S.SetIconSize, S.UtilitySize = SetIconSize, UtilitySize

-- A style that is a copy of a main (Essential or plain) icon group becomes a
-- Buffs group's: the longer side BuffSize of it, the proportions kept. Used by the
-- builds without a look and by "Keep my own look"; never on a copy of a Buffs or
-- Utility group (no shrinking twice). And the other way, for a Buffs group that
-- is the only model of a main icon group.
function S.ToBuffs(style)
    local w = style.iconWidth or style.iconSize or 36
    local h = style.iconHeight or style.iconSize or 36
    SetIconSize(style, S.BuffSize(math.max(w, h)))
end
-- The size of an icon style: its longer side (width and height, else iconSize, else 36).
function S.IconSizeOf(style)
    return math.max(style.iconWidth or style.iconSize or 36, style.iconHeight or style.iconSize or 36)
end
function S.FromBuffs(style)
    local w = style.iconWidth or style.iconSize or 36
    local h = style.iconHeight or style.iconSize or 36
    SetIconSize(style, S.UnbuffSize(math.max(w, h)))
end
-- A style copied from a Utility group is a step (S.UtilityStep, a held step
-- included) smaller than the main icons it was made from: this puts the step
-- back, the way Layouts Place takes it off (both sides for a group with its own
-- width and height). The one place that does it: a main group, a Buffs group or
-- a Utility group that has no Essential to be sized from copy a Utility group.
function S.FromUtility(style)
    local step = S.UtilityStep()
    if style.iconWidth == nil and style.iconHeight == nil then
        style.iconSize = (style.iconSize or 36) + step
    else
        local w = style.iconWidth or style.iconSize or 36
        local h = style.iconHeight or style.iconSize or 36
        style.iconWidth, style.iconHeight = w + step, h + step
    end
end
