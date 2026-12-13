-- Looks: six ready-made looks (Clean, Crisp, Soft, Minimal, Big & clear,
-- Compact) and the code that applies one to a spec. Used by the welcome window
-- and the General page. A look is only a set of values copied onto the styles:
-- no saved data holds a look's id, so removing one (Classic and Neon went) leaves
-- bars styled with it exactly as they are.
--   NS.Looks.LIST            { { id, name, desc [, hidden] }, ... } every look (T-306: four are hidden)
--   NS.Looks.SHOWN           the same without the hidden ones: what a picker lists
--   NS.Looks.DEFAULT         "clean"
--   NS.Looks.Get(id)         the look (its values), or nil
--   NS.Looks.ForBuild(id)    opts.look for NS.Layouts.Build / Make
--   NS.Looks.StyleFor(id, display)  a complete group style, for preview cards
--   NS.Looks.Apply(id, tag)  every group of a spec, the resource bars, the cast
--                            bar and the GCD bar (out of combat); Undo()
--   NS.Looks.ApplyBars(id)   only the resource, cast and GCD bars
--   NS.Looks.CanUndo() / Undo()  put back what the last Apply changed (this
--                            session only, nothing is saved)
--   NS.Looks.AttachUndo(fn)  fn runs first in the next Undo (the welcome window's
--                            cast bar place after a look: taken back before it)
--   NS.Looks.ScreenFactor()  k = UI height / 1080, between 1 and 2 (1 when the
--                            height is unknown): what Apply, ApplyBars and
--                            ForBuild multiply sizes by (see "Sizes follow the
--                            screen" below); Get and StyleFor stay at k = 1
--   NS.Looks.UtilityStep(k)  the Utility icons' step below Essential: 5 at k = 1
--   NS.Looks.GCDHeight(k)    the height of the GCD bar that follows the cast bar: 10 at k = 1
--   NS.Looks.BuffSize(size)  the Buffs group's icons: BUFF_RATIO of a main icon size
--                            (the look's, scaled by k), at least 12; ToBuffs /
--                            FromBuffs(style) do it to a copied style
--   NS.Looks.ScaleStyle(style)  the sizes of a style that starts from the defaults
--
-- A look changes how things LOOK, never what they are or where they sit: no
-- spells, anchors the player set, grow directions, icons per row, what is shown
-- (names, times, stacks, idle bars), no aura's own colours and looks, no
-- pandemic / glow looks, no text layout, no on / off of the resource and cast
-- bars, no width of those bars, no colour by power type.
-- One exception, for places: a group (or the cast bar) that is still exactly
-- where a setup put it (Layouts.lua: g.laid) is laid out again for the new
-- sizes, so that bigger icons don't overlap; Undo puts that back too. Anything
-- the player moved or anchored is left where it is.
local ADDON, NS = ...

local L = {}
NS.Looks = L

L.DEFAULT = "clean"

----------------------------------------------------------------------------
-- The keys a look sets: ONE list per kind of thing, and every look must give
-- every key (checked once when the file loads), so going from one look to
-- another leaves nothing behind.
----------------------------------------------------------------------------

local KEYS = {
    -- a bar group's style
    bars = { "texture", "bgTexture", "fillColor", "bgColor", "classColor", "spark",
        "border", "borderSize", "borderColor", "font", "outline", "fontSize", "stackSize",
        "width", "height", "spacing", "iconZoom" },
    -- an icon group's style
    icons = { "border", "borderSize", "borderColor", "font", "outline",
        "iconFontSize", "iconStackSize", "iconSize", "iconZoom", "iconSpacing" },
    -- the resource bars (NS.db.resources); a dot is a step into a table
    res = { "texture", "bgTexture", "bgColor", "border", "borderSize", "borderColor",
        "font", "fontSize", "outline", "power.height", "class.height", "class.gap" },
    -- the cast bar (NS.db.castbars.cast) and the GCD bar (.gcd)
    cast = { "texture", "bgTexture", "bgColor", "classColor", "color", "spark",
        "border", "borderSize", "borderColor", "font", "outline", "height", "nameSize", "timerSize" },
    gcd = { "texture", "bgTexture", "bgColor", "classColor", "color", "spark",
        "border", "borderSize", "borderColor", "height" },
}
-- a group with a non-square icon is scaled, so these change as well (undo them)
local ICON_SIDES = { "iconWidth", "iconHeight" }
-- a resource-display group (stack segments) takes these from the bar values
local SEGMENT_KEYS = { "texture", "bgTexture", "fillColor", "bgColor", "classColor",
    "border", "borderSize", "borderColor", "font", "outline" }

----------------------------------------------------------------------------
-- The looks. Colours are {r, g, b, a}; fonts and textures are names from
-- Media/Files.lua or the game's own ("Blizzard", "Flat", "Friz Quadrata TT").
----------------------------------------------------------------------------

local BLACK = { 0, 0, 0, 1 }

L.LIST = {
    { id = "clean", name = "Clean", desc = "Smooth bars in your class colour, a thin black edge." },
    -- (T-306) the four hidden looks are kept (Get / StyleFor / Apply still know them) but nothing lists them:
    -- the pickers show styles now (Clean, Compact, saved ones)
    { id = "crisp", name = "Crisp", desc = "Flat class colours with sharp edges on a dark bar.", hidden = true },
    { id = "soft", name = "Soft", desc = "Muted blue-grey on charcoal, calm for long sessions.", hidden = true },
    { id = "minimal", name = "Minimal", desc = "Thin, light bars with no border.", hidden = true },
    { id = "big", name = "Big & clear", desc = "Large bars and icons, thick text outline.", hidden = true },
    { id = "compact", name = "Compact", desc = "Small bars and icons that take little room." },
}
-- the looks a picker may list (the hidden ones left out), in the order shown
L.SHOWN = {}
for _, entry in ipairs(L.LIST) do
    if not entry.hidden then L.SHOWN[#L.SHOWN + 1] = entry end
end

local DATA = {
    clean = {
        bars = { texture = "MAB Smooth", bgTexture = "Flat", fillColor = { 0.30, 0.65, 1.00, 1 }, bgColor = { 0, 0, 0, 0.55 },
            classColor = true, spark = true, border = true, borderSize = 1, borderColor = BLACK,
            font = "Fira Sans", outline = "OUTLINE", fontSize = 12, stackSize = 13,
            width = 220, height = 20, spacing = 2, iconZoom = 8 },
        icons = { border = true, borderSize = 1, borderColor = BLACK, font = "Fira Sans", outline = "OUTLINE",
            iconFontSize = 13, iconStackSize = 14, iconSize = 36, iconZoom = 8, iconSpacing = 1 },
        res = { texture = "MAB Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.6 }, border = true, borderSize = 1,
            borderColor = BLACK, font = "Fira Sans", fontSize = 12, outline = "OUTLINE",
            ["power.height"] = 14, ["class.height"] = 10, ["class.gap"] = 1 },
        cast = { texture = "MAB Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
            color = { 0.90, 0.73, 0.27, 1 }, spark = true, border = true, borderSize = 1, borderColor = BLACK,
            font = "Fira Sans", outline = "OUTLINE", height = 20, nameSize = 11, timerSize = 11 },
        gcd = { texture = "MAB Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
            color = { 0.27, 0.73, 0.90, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK, height = 6 },
    },
    -- Flat fills in the class colour, a 1 px black edge, no gradient and no spark:
    -- sharp and quiet. The text is Barlow (clear at small sizes) with an outline.
    crisp = {
        bars = { texture = "Flat", bgTexture = "Flat", fillColor = { 0.30, 0.65, 1.00, 1 }, bgColor = { 0.07, 0.07, 0.08, 0.90 },
            classColor = true, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "Barlow", outline = "OUTLINE", fontSize = 12, stackSize = 13,
            width = 220, height = 20, spacing = 1, iconZoom = 8 },
        icons = { border = true, borderSize = 1, borderColor = BLACK, font = "Barlow", outline = "OUTLINE",
            iconFontSize = 14, iconStackSize = 13, iconSize = 36, iconZoom = 8, iconSpacing = 1 },
        res = { texture = "Flat", bgTexture = "Flat", bgColor = { 0.07, 0.07, 0.08, 0.90 }, border = true, borderSize = 1,
            borderColor = BLACK, font = "Barlow", fontSize = 12, outline = "OUTLINE",
            ["power.height"] = 14, ["class.height"] = 10, ["class.gap"] = 1 },
        cast = { texture = "Flat", bgTexture = "Flat", bgColor = { 0.07, 0.07, 0.08, 0.90 }, classColor = true,
            color = { 0.90, 0.73, 0.27, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "Barlow", outline = "OUTLINE", height = 20, nameSize = 11, timerSize = 11 },
        gcd = { texture = "Flat", bgTexture = "Flat", bgColor = { 0.07, 0.07, 0.08, 0.90 }, classColor = true,
            color = { 0.27, 0.73, 0.90, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK, height = 6 },
    },
    -- One quiet blue-grey instead of the class colour, on charcoal, with a soft
    -- grey edge (no pure black) and the gentlest texture there is that is not
    -- Flat: MAB Matte (its brightness varies by only about 10 % top to bottom;
    -- Satin and Sheen have a visible highlight band, Smooth a clear gradient).
    -- The cast bar is warm sand so a cast stands apart from the auras.
    soft = {
        bars = { texture = "MAB Matte", bgTexture = "Flat", fillColor = { 0.46, 0.61, 0.73, 1 }, bgColor = { 0.12, 0.13, 0.15, 0.85 },
            classColor = false, spark = false, border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 },
            font = "Poppins", outline = "OUTLINE", fontSize = 11, stackSize = 12,
            width = 220, height = 20, spacing = 3, iconZoom = 8 },
        icons = { border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 }, font = "Poppins", outline = "OUTLINE",
            iconFontSize = 12, iconStackSize = 12, iconSize = 36, iconZoom = 8, iconSpacing = 2 },
        res = { texture = "MAB Matte", bgTexture = "Flat", bgColor = { 0.12, 0.13, 0.15, 0.85 }, border = true, borderSize = 1,
            borderColor = { 0.23, 0.25, 0.28, 1 }, font = "Poppins", fontSize = 11, outline = "OUTLINE",
            ["power.height"] = 14, ["class.height"] = 10, ["class.gap"] = 1 },
        cast = { texture = "MAB Matte", bgTexture = "Flat", bgColor = { 0.12, 0.13, 0.15, 0.85 }, classColor = false,
            color = { 0.80, 0.69, 0.50, 1 }, spark = false, border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 },
            font = "Poppins", outline = "OUTLINE", height = 20, nameSize = 11, timerSize = 11 },
        gcd = { texture = "MAB Matte", bgTexture = "Flat", bgColor = { 0.12, 0.13, 0.15, 0.85 }, classColor = false,
            color = { 0.46, 0.61, 0.73, 1 }, spark = false, border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 }, height = 6 },
    },
    minimal = {
        bars = { texture = "MAB Minimal", bgTexture = "Flat", fillColor = { 0.85, 0.88, 0.92, 1 }, bgColor = { 0, 0, 0, 0.25 },
            classColor = true, spark = false, border = false, borderSize = 1, borderColor = BLACK,
            font = "Barlow Condensed", outline = "", fontSize = 12, stackSize = 12,
            width = 200, height = 12, spacing = 3, iconZoom = 12 },
        icons = { border = false, borderSize = 1, borderColor = BLACK, font = "Barlow Condensed", outline = "",
            iconFontSize = 12, iconStackSize = 12, iconSize = 32, iconZoom = 12, iconSpacing = 2 },
        res = { texture = "MAB Minimal", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.3 }, border = false, borderSize = 1,
            borderColor = BLACK, font = "Barlow Condensed", fontSize = 11, outline = "",
            ["power.height"] = 8, ["class.height"] = 6, ["class.gap"] = 1 },
        cast = { texture = "MAB Minimal", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.3 }, classColor = true,
            color = { 0.85, 0.88, 0.92, 1 }, spark = false, border = false, borderSize = 1, borderColor = BLACK,
            font = "Barlow Condensed", outline = "", height = 12, nameSize = 11, timerSize = 11 },
        gcd = { texture = "MAB Minimal", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.3 }, classColor = true,
            color = { 0.85, 0.88, 0.92, 1 }, spark = false, border = false, borderSize = 1, borderColor = BLACK, height = 3 },
    },
    big = {
        bars = { texture = "MAB Matte", bgTexture = "Flat", fillColor = { 0.30, 0.65, 1.00, 1 }, bgColor = { 0, 0, 0, 0.70 },
            classColor = true, spark = false, border = true, borderSize = 2, borderColor = BLACK,
            font = "Lato", outline = "THICKOUTLINE", fontSize = 16, stackSize = 16,
            width = 260, height = 30, spacing = 3, iconZoom = 6 },
        icons = { border = true, borderSize = 2, borderColor = BLACK, font = "Lato", outline = "THICKOUTLINE",
            iconFontSize = 20, iconStackSize = 20, iconSize = 46, iconZoom = 6, iconSpacing = 2 },
        res = { texture = "MAB Matte", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, border = true, borderSize = 2,
            borderColor = BLACK, font = "Lato", fontSize = 15, outline = "THICKOUTLINE",
            ["power.height"] = 20, ["class.height"] = 14, ["class.gap"] = 2 },
        cast = { texture = "MAB Matte", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.75 }, classColor = true,
            color = { 0.95, 0.75, 0.20, 1 }, spark = false, border = true, borderSize = 2, borderColor = BLACK,
            font = "Lato", outline = "THICKOUTLINE", height = 28, nameSize = 15, timerSize = 15 },
        gcd = { texture = "MAB Matte", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.75 }, classColor = true,
            color = { 0.27, 0.73, 0.90, 1 }, spark = false, border = true, borderSize = 2, borderColor = BLACK, height = 9 },
    },
    compact = {
        bars = { texture = "MAB Satin", bgTexture = "Flat", fillColor = { 0.30, 0.65, 1.00, 1 }, bgColor = { 0, 0, 0, 0.60 },
            classColor = true, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "PT Sans Narrow", outline = "OUTLINE", fontSize = 11, stackSize = 11,
            width = 170, height = 14, spacing = 1, iconZoom = 9 },
        icons = { border = true, borderSize = 1, borderColor = BLACK, font = "PT Sans Narrow", outline = "OUTLINE",
            iconFontSize = 11, iconStackSize = 11, iconSize = 28, iconZoom = 9, iconSpacing = 1 },
        res = { texture = "MAB Satin", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.6 }, border = true, borderSize = 1,
            borderColor = BLACK, font = "PT Sans Narrow", fontSize = 10, outline = "OUTLINE",
            ["power.height"] = 10, ["class.height"] = 8, ["class.gap"] = 1 },
        cast = { texture = "MAB Satin", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
            color = { 0.90, 0.73, 0.27, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "PT Sans Narrow", outline = "OUTLINE", height = 14, nameSize = 10, timerSize = 10 },
        gcd = { texture = "MAB Satin", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
            color = { 0.27, 0.73, 0.90, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK, height = 4 },
    },
}

-- every look gives every key: a missing one is a mistake in this file
for _, entry in ipairs(L.LIST) do
    local d = DATA[entry.id]
    for kind, keys in pairs(KEYS) do
        for _, k in ipairs(keys) do
            if d == nil or d[kind] == nil or d[kind][k] == nil then
                if NS.Error then NS.Error("looks", ("look %s lacks %s.%s"):format(entry.id, kind, k)) end
            end
        end
    end
end

function L.Get(id)
    local d = DATA[id]
    if not d then return nil end
    for _, e in ipairs(L.LIST) do
        if e.id == id then return { id = id, name = e.name, desc = e.desc, data = d } end
    end
end

----------------------------------------------------------------------------
-- Writing values (tables are always copied: a look's colour is never shared)
----------------------------------------------------------------------------

local function Copy(v)
    if type(v) == "table" then return NS.CopyTable(v) end
    return v
end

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

----------------------------------------------------------------------------
-- Sizes follow the screen: k = the UI's height / 1080, between 1 and 2 (about
-- 1.34 at UI scale 0.53 on a 1440p screen, 1 at the usual scales). A look or a
-- setup works it out when it is applied and writes plain whole numbers; nothing
-- changes later by itself. The DATA tables stay at k = 1 (cards and the big
-- preview fit their box themselves): only what is WRITTEN is scaled.
-- Scaled: icon sizes, text sizes, bar widths and heights. Not scaled (they count
-- in screen pixels or are not sizes): borders, spacing, icon spacing, class.gap,
-- zoom, colours, offsets, places, icons per row.
----------------------------------------------------------------------------

local SCALED = { iconSize = true, iconWidth = true, iconHeight = true, iconFontSize = true,
    iconStackSize = true, fontSize = true, stackSize = true, width = true, height = true,
    nameSize = true, timerSize = true, ["power.height"] = true, ["class.height"] = true }

-- the factor, 1 when the height is nil, zero, secret or not a number
function L.ScreenFactor()
    local h = UIParent and UIParent.GetHeight and UIParent:GetHeight()
    if h == nil or (issecretvalue and issecretvalue(h)) or type(h) ~= "number" or h <= 0 then return 1 end
    local k = h / 1080
    if k < 1 then k = 1 elseif k > 2 then k = 2 end
    return math.floor(k * 1000 + 0.5) / 1000        -- the same number every time, to compare
end

-- the options sliders' largest values: a scaled size stays inside them
local MAXV = { iconSize = 128, iconWidth = 128, iconHeight = 128, iconFontSize = 32, iconStackSize = 32,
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
L.Scaled = Scaled
-- for UI/Styles.lua (T-267): the key lists, the scaled keys and the path helpers, read only
L.KEYS, L.SCALED, L.PathGet, L.PathSet = KEYS, SCALED, PathGet, PathSet

-- the Utility step: 5 px smaller than Essential at k = 1, round(5 * k) otherwise.
-- Layouts.lua Place, SetIconSize / UtilitySize here and the guide all use this.
-- L.UseStep(n) holds another step for a while ("Keep my own look" copies sizes
-- that have their own step: the guide sets it while it builds, then L.UseStep(nil)).
local heldStep
function L.UtilityStep(k)
    if k == nil and heldStep then return heldStep end
    return Scaled(5, k or L.ScreenFactor())
end
function L.UseStep(n) heldStep = type(n) == "number" and n >= 0 and n or nil end

-- The GCD bar that sits above the cast bar by itself (castbars.gcd.pos =
-- { auto = true }, set by the welcome setup) is 10 pixels high at k = 1 and
-- grows with the screen: round(10 * k). A look keeps this height on it (a GCD bar
-- with a place of its own takes the look's own value, as before).
function L.GCDHeight(k) return Scaled(10, k or L.ScreenFactor()) end

-- a style that starts from the defaults (a new group copying nothing) gets
-- the sizes of the screen too; a copy of an existing group is never passed here
function L.ScaleStyle(style, k)
    k = k or L.ScreenFactor()
    if k == 1 or type(style) ~= "table" then return end
    for key in pairs(SCALED) do
        if not key:find(".", 1, true) and type(style[key]) == "number" then style[key] = Scaled(style[key], k, key) end
    end
end

local function SetKeys(t, keys, values, k)
    for _, key in ipairs(keys) do
        local v = Copy(values[key])
        if SCALED[key] then v = Scaled(v, k, key) end
        PathSet(t, key, v)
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
L.BUFF_RATIO = 0.75
function L.BuffSize(size)
    if type(size) ~= "number" then return size end
    return math.max(12, math.floor(size * L.BUFF_RATIO + 0.5))
end
-- and back (a Buffs group used as the model for a main icon group)
function L.UnbuffSize(size)
    if type(size) ~= "number" then return size end
    -- Several sizes shrink to the same number (a quarter smaller: four sizes to
    -- three). The ones that give `size` are lo..hi; the one that comes back is a
    -- main size one of the looks makes on this screen (so a round trip of a
    -- look's own size is exact), else the smallest.
    local lo = math.ceil((size - 0.5) / L.BUFF_RATIO)
    local hi = math.max(lo, math.ceil((size + 0.5) / L.BUFF_RATIO) - 1)
    local k = L.ScreenFactor()
    local mine = {}
    for _, entry in ipairs(L.LIST) do
        local d = DATA[entry.id]
        if d and d.icons then mine[Scaled(d.icons.iconSize, k, "iconSize")] = true end
    end
    for c = lo, hi do
        if mine[c] then return math.max(12, c) end
    end
    return math.max(12, lo)
end

-- a group style gets the look for its display ("bars" | "icons" | "resources")
-- k: the screen factor (nil: 1, the look's own sizes, for cards and previews)
-- role "buffs": an icon group that is the Buffs group (smaller icons)
local function StyleApply(style, d, display, k, role)
    if display == "icons" then
        for _, key in ipairs(KEYS.icons) do
            if key == "iconSize" then
                local size = Scaled(d.icons.iconSize, k, "iconSize")
                if role == "buffs" then size = L.BuffSize(size) end
                SetIconSize(style, size)
            else
                local v = Copy(d.icons[key])
                if SCALED[key] then v = Scaled(v, k, key) end
                style[key] = v
            end
        end
    elseif display == "resources" then
        SetKeys(style, SEGMENT_KEYS, d.bars, k)
    else
        SetKeys(style, KEYS.bars, d.bars, k)
    end
end

-- Utility is a step smaller than Essential (L.UtilityStep: 5 px at k = 1, as
-- Layouts places it): from the Essential group's size in this spec, or from its
-- own size without one
local function UtilitySize(style, essential)
    local ref = essential or style
    local w = ref.iconWidth or ref.iconSize or 36
    local h = ref.iconHeight or ref.iconSize or 36
    local size = math.max(12, math.max(w, h) - L.UtilityStep())
    if style.iconWidth ~= nil or style.iconHeight ~= nil then
        SetIconSize(style, size)        -- its own proportions stay; longer side = Essential's - 5
    else
        style.iconSize = size
    end
end

-- for Layouts.lua Fit: the Essential icons made as wide as the shared bars
L.SetIconSize, L.UtilitySize = SetIconSize, UtilitySize

-- A style that is a copy of a main (Essential or plain) icon group becomes a
-- Buffs group's: the longer side BuffSize of it, the proportions kept. Used by the
-- builds without a look and by "Keep my own look"; never on a copy of a Buffs or
-- Utility group (no shrinking twice). And the other way, for a Buffs group that
-- is the only model of a main icon group.
function L.ToBuffs(style)
    local w = style.iconWidth or style.iconSize or 36
    local h = style.iconHeight or style.iconSize or 36
    SetIconSize(style, L.BuffSize(math.max(w, h)))
end
function L.FromBuffs(style)
    local w = style.iconWidth or style.iconSize or 36
    local h = style.iconHeight or style.iconSize or 36
    SetIconSize(style, L.UnbuffSize(math.max(w, h)))
end
-- A style copied from a Utility group is a step (L.UtilityStep, a held step
-- included) smaller than the main icons it was made from: this puts the step
-- back, the way Layouts Place takes it off (both sides for a group with its own
-- width and height). The one place that does it: a main group, a Buffs group or
-- a Utility group that has no Essential to be sized from copy a Utility group.
function L.FromUtility(style)
    local step = L.UtilityStep()
    if style.iconWidth == nil and style.iconHeight == nil then
        style.iconSize = (style.iconSize or 36) + step
    else
        local w = style.iconWidth or style.iconSize or 36
        local h = style.iconHeight or style.iconSize or 36
        style.iconWidth, style.iconHeight = w + step, h + step
    end
end

----------------------------------------------------------------------------
-- For the welcome window
----------------------------------------------------------------------------

-- opts.look for NS.Layouts.Build / Make: called with each new group's style
-- after its display is set and before its place and the Utility size are
-- worked out (Layouts.lua Place makes Utility 5 px smaller than Essential)
function L.ForBuild(id)
    local look = L.Get(id)
    if not look then return nil end
    local k = L.ScreenFactor()                   -- worked out once for the whole build
    return function(style, key)
        -- (the extra resource groups: stacks are segments, timers are bars)
        local display = key == "resStacks" and "resources" or ((key == "bars" or key == "resTime") and "bars" or "icons")
        StyleApply(style, look.data, display, k, key == "buffs" and "buffs" or nil)
    end
end

-- a complete style (the defaults plus the look) for a card, tied to no group
function L.StyleFor(id, display)
    local look = L.Get(id or L.DEFAULT) or L.Get(L.DEFAULT)
    local style = NS.CopyTable(NS.DEFAULTS.style)
    display = display == "icons" and "icons" or "bars"
    style.display = display
    StyleApply(style, look.data, display)
    return style
end

----------------------------------------------------------------------------
-- Apply and undo
----------------------------------------------------------------------------

local snapshot                                   -- the last Apply, for Undo (not saved)

-- what to put back for these keys of t: values, and which were really set
local function Capture(t, keys)
    local rec = { t = t, vals = {}, had = {} }
    for _, k in ipairs(keys) do
        local v = PathGet(t, k)
        if v ~= nil then rec.had[k] = true; rec.vals[k] = Copy(v) end
    end
    return rec
end

local function Restore(rec, keys)
    for _, k in ipairs(keys) do
        -- not "had and value or nil": a saved false must go back as false
        if rec.had[k] then PathSet(rec.t, k, Copy(rec.vals[k])) else PathSet(rec.t, k, nil) end
    end
end

local function Concat(...)
    local out = {}
    for _, list in ipairs({ ... }) do
        for _, k in ipairs(list) do out[#out + 1] = k end
    end
    return out
end
local STYLE_SNAP = Concat(KEYS.bars, KEYS.icons, ICON_SIDES)

local function Redraw()
    local function Try(fn, ...)
        if not fn then return end
        local ok, err = pcall(fn, ...)
        if not ok then NS.Error("looks", err) end
    end
    if NS.Display and NS.Display.built then Try(NS.Display.StyleAll) end
    if NS.Preview then Try(NS.Preview.RestyleAll) end
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
    if NS.UI then Try(NS.UI.RefreshAll) end
end

local function Ready()
    if InCombatLockdown() then return false, "in combat" end
    if not (NS.db and NS.db.resources and NS.db.castbars) then return false, "not ready" end
    return true
end

-- the profile-wide bars: resource bars, cast bar, GCD bar
local function BarTargets()
    local cb = NS.db.castbars
    return { { NS.db.resources, KEYS.res, "res" }, { cb.cast, KEYS.cast, "cast" }, { cb.gcd, KEYS.gcd, "gcd" } }
end

local function ApplyBarsTo(d, snap, k)
    for _, tgt in ipairs(BarTargets()) do
        local t, keys, kind = tgt[1], tgt[2], tgt[3]
        if type(t) == "table" then
            if kind == "gcd" and t.orientation ~= nil and t.orientation ~= "HORIZONTAL" then
                -- a vertical GCD bar: "height" is its length, which a look never changes
                local own = {}
                for _, k in ipairs(keys) do if k ~= "height" then own[#own + 1] = k end end
                keys = own
            end
            if snap then snap.bars[#snap.bars + 1] = { rec = Capture(t, keys), keys = keys } end
            SetKeys(t, keys, d[kind], k)
            -- the GCD bar that follows the cast bar by itself keeps its own
            -- height (10 * k), whatever the look's is; Undo restores the old one
            if kind == "gcd" and type(t.pos) == "table" and t.pos.auto
                and (t.orientation == nil or t.orientation == "HORIZONTAL") then
                t.height = L.GCDHeight(k)
            end
        end
    end
end

-- Every group of the spec, the resource bars, the cast bar and the GCD bar.
-- Returns true, or false and why (in combat). One redraw at the end.
function L.Apply(id, tag)
    local look = L.Get(id)
    if not look then return false, "unknown look" end
    local ok, why = Ready()
    if not ok then return false, why end
    tag = tag or NS.SpecKey()
    local d = look.data
    local snap = { db = NS.db, tag = tag, groups = {}, bars = {} }
    local k = L.ScreenFactor()                   -- the sizes of this screen, worked out now

    local essential
    local utilities = {}
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        local style = g and g.style
        if style then
            snap.groups[#snap.groups + 1] = { gid = gid, g = g, style = style, rec = Capture(style, STYLE_SNAP) }
            local display = style.display == "icons" and "icons" or (style.display == "resources" and "resources" or "bars")
            -- (a group made by hand has no cdmList: it keeps the look's normal size)
            StyleApply(style, d, display, k, g.cdmList == "buffs" and "buffs" or nil)
            if display == "icons" then
                if g.cdmList == "essential" and not essential then essential = style end
                if g.cdmList == "utility" then utilities[#utilities + 1] = style end
            end
        end
    end
    for _, style in ipairs(utilities) do UtilitySize(style, essential) end
    ApplyBarsTo(d, snap, k)
    -- the extra resource groups are as high and as wide as the resource bars they
    -- sit next to, whatever the look gave their style (the snapshot above has the old sizes)
    if NS.Layouts and NS.Layouts.SizeExtras then NS.Layouts.SizeExtras(tag) end

    -- The sizes have changed: groups (and the cast bar) that are still exactly
    -- where a setup put them are laid out again, so they don't overlap, and are
    -- freed again once the layout has settled. A place the player chose stays.
    -- (Positions only: the styles are as they are now.)
    snap.relay = NS.Layouts.Relay(tag)
    -- (after Relay, which tests the places as the setup left them) the shared
    -- bars as wide as the Essential row, the class resource a pixel above the
    -- power bar: only what the setup made and the player did not change
    snap.fit = NS.Layouts.Refit(tag)
    -- taller bars may touch: the class resource goes a pixel above the power bar
    -- when both are still at their default places (the fit did it already if it
    -- moved the class resource); Undo puts it back
    if not (snap.fit and snap.fit.cls) then snap.stack = NS.Layouts.Separate() end

    snapshot = snap
    Redraw()
    if snap.relay then NS.Layouts.Free(snap.relay.gids, { cast = snap.relay.cast ~= nil }) end
    return true
end

-- Only the resource, cast and GCD bars (the welcome window's build makes the
-- groups with ForBuild). Out of combat only.
function L.ApplyBars(id)
    local look = L.Get(id)
    if not look then return false, "unknown look" end
    local ok, why = Ready()
    if not ok then return false, why end
    ApplyBarsTo(look.data, nil, L.ScreenFactor())
    if NS.Layouts and NS.Layouts.SizeExtras then NS.Layouts.SizeExtras(NS.SpecKey()) end
    Redraw()
    return true
end

-- Something done right after Apply (the welcome window's cast bar place and GCD
-- bar) that Undo has to take back first: fn runs before the look is put back. Only
-- for the Apply that is the last one; returns false when there is none.
function L.AttachUndo(fn)
    if not (snapshot and snapshot.db == NS.db and type(fn) == "function") then return false end
    snapshot.extra = snapshot.extra or {}
    snapshot.extra[#snapshot.extra + 1] = fn
    return true
end

-- Is there something to put back? Only for the profile it was taken in.
function L.CanUndo()
    return snapshot ~= nil and snapshot.db == NS.db and NS.db ~= nil
end

-- Puts back what the last Apply changed. A group that is gone (or is another
-- one now) and bars of a profile that was replaced are left alone.
function L.Undo()
    if not snapshot then return false, "nothing to undo" end
    if snapshot.db ~= NS.db then snapshot = nil return false, "the profile changed" end
    local ok, why = Ready()
    if not ok then return false, why end
    local snap = snapshot
    snapshot = nil
    -- what was done after the look (the cast bar's place), last first
    for i = #(snap.extra or {}), 1, -1 do
        local okE, errE = pcall(snap.extra[i])
        if not okE then NS.Error("looks", errE) end
    end
    for _, r in ipairs(snap.groups) do
        if NS.Group(r.gid) == r.g and r.g.style == r.style then Restore(r.rec, STYLE_SNAP) end
    end
    local live = {}
    for _, tgt in ipairs(BarTargets()) do live[tgt[1]] = true end
    for _, b in ipairs(snap.bars) do
        if live[b.rec.t] then Restore(b.rec, b.keys) end
    end
    NS.Layouts.UndoRelay(snap.relay)        -- the places the look laid out again, as they were
    NS.Layouts.UndoSeparate(snap.stack)     -- the class resource's place, as it was
    NS.Layouts.UndoFit(snap.fit)            -- the widths and the class resource's place, as they were
    Redraw()
    return true
end
