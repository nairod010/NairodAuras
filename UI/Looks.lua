-- Looks: the look data only - six ready-made looks (Clean, Crisp, Soft, Minimal, Big & clear, Compact), four hidden.
-- Owner: Stylist (UI). Load: core, after Features\Castbars.lua.
-- Must not: write NairodCDMDB, change anything on screen or hold saved data (it is data that UI/Styles.lua and the cards read).
-- Applying a setup is UI/Styles.lua; the size maths is Core/Scale.lua (NS.Looks.<name> is
-- kept as an alias of each helper). A look is only a set of values copied onto the styles:
-- no saved data holds a look's id, so removing one (Classic and Neon went) leaves
-- bars styled with it exactly as they are.
--   NS.Looks.LIST            { { id, name, desc [, hidden] }, ... } every look (T-306: four are hidden)
--   NS.Looks.SHOWN           the same without the hidden ones: what a picker lists
--   NS.Looks.DEFAULT         "block" (T-671: the look a new or empty profile starts on)
--   NS.Looks.Get(id)         the look (its values), or nil
--   NS.Looks.ForBuild(id)    opts.look for NS.Layouts.Build / Make
--   NS.Looks.StyleFor(id, display)  a complete group style, for preview cards
--   (applying a setup and undoing it: NS.Styles.Apply / Undo / AttachUndo, UI/Styles.lua)
--   NS.Looks.KEYS            the keys a look sets, per kind of thing
--   NS.Looks.ScreenFactor, Scaled, SCALED, PathGet, PathSet, ScaleStyle, GCDHeight, UtilityStep,
--   UseStep, BuffSize, UnbuffSize, ToBuffs, FromBuffs, FromUtility, SetIconSize, UtilitySize,
--   BUFF_RATIO: aliases of NS.Scale.<name> (Core/Scale.lua); Get and StyleFor stay at k = 1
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
if NS.LoadMark then NS.LoadMark("loaded: Dominion.lua + Castbars.lua") end    -- (T-505) per-file load mark

local L = {}
NS.Looks = L

-- (T-671) the look a NEW or empty profile starts on (the setup guide preselects it). A profile that already has
-- groups is never touched by it: the guide starts those on "Keep my own look", S.HasDefault stays false until a
-- default is set, and Styles.Default() still answers Clean for Apply and the pickers' fallbacks.
L.DEFAULT = "block"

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
-- a resource-display group (stack segments) takes these from the bar values
local SEGMENT_KEYS = { "texture", "bgTexture", "fillColor", "bgColor", "classColor",
    "border", "borderSize", "borderColor", "font", "outline" }

----------------------------------------------------------------------------
-- The looks. Colours are {r, g, b, a}; fonts and textures are names from
-- Media/Files.lua or the game's own ("Blizzard", "Flat", "Friz Quadrata TT").
----------------------------------------------------------------------------

L.LIST = {
    -- (T-671) Block: flat, square and dark; the default for a new profile (L.DEFAULT)
    { id = "block", name = "Block", desc = "Flat dark blocks with thin black lines, no gaps and a muted palette." },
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

-- (T-512) The look values are built on first use (Data()), not when the file loads: the login build never
-- reads them (only the pickers, the welcome window, Styles' presets and a setup's Apply do), and the tables
-- were most of this file's load heap. Same values, same order; the key check runs once with the build.
local BuildData
local DATA
local function Data()
    if not DATA then
        DATA = BuildData()
        BuildData = nil
    end
    return DATA
end

BuildData = function()
local BLACK = { 0, 0, 0, 1 }
local DARK = { 0.055, 0.055, 0.04, 0.88 }           -- (T-671) Block's background: near-black, 88 % opaque
local DATA = {
    -- (T-671) Block: flat fills, 1 px black lines, no gaps, one condensed bold font (Expressway when another addon
    -- registers it on LibSharedMedia, else the bundled Saira Semi Condensed: Media.FALLBACK), a muted palette. The bars
    -- have one fixed muted red instead of the class colour (the shots use fixed dark-mode colours; the class
    -- colours would break the palette: tick "class colour" on a group to get them back). The cast bar is a muted
    -- lavender blue so a cast stands apart. The icons' timer size, short time format and darkening are set by the
    -- Block preset (UI/Styles.lua), which also takes the bar widths from the icon row and gives the power value gold.
    block = {
        bars = { texture = "Flat", bgTexture = "Flat", fillColor = { 0.60, 0.11, 0.12, 1 }, bgColor = DARK,
            classColor = false, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "Expressway", outline = "OUTLINE", fontSize = 11, stackSize = 11,
            width = 207, height = 17, spacing = 0, iconZoom = 9 },
        icons = { border = true, borderSize = 1, borderColor = BLACK, font = "Expressway", outline = "OUTLINE",
            iconFontSize = 14, iconStackSize = 10, iconSize = 36, iconZoom = 9, iconSpacing = 0 },
        res = { texture = "Flat", bgTexture = "Flat", bgColor = DARK, border = true, borderSize = 1,
            borderColor = BLACK, font = "Expressway", fontSize = 12, outline = "OUTLINE",
            ["power.height"] = 10, ["class.height"] = 10, ["class.gap"] = 1 },
        cast = { texture = "Flat", bgTexture = "Flat", bgColor = DARK, classColor = false,
            color = { 0.43, 0.47, 0.82, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "Expressway", outline = "OUTLINE", height = 16, nameSize = 11, timerSize = 11 },
        gcd = { texture = "Flat", bgTexture = "Flat", bgColor = DARK, classColor = false,
            color = { 0.55, 0.58, 0.88, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK, height = 3 },
    },
    clean = {
        bars = { texture = "NCDM Smooth", bgTexture = "Flat", fillColor = { 0.30, 0.65, 1.00, 1 }, bgColor = { 0, 0, 0, 0.55 },
            classColor = true, spark = true, border = true, borderSize = 1, borderColor = BLACK,
            font = "Fira Sans", outline = "OUTLINE", fontSize = 12, stackSize = 13,
            width = 220, height = 20, spacing = 2, iconZoom = 8 },
        icons = { border = true, borderSize = 1, borderColor = BLACK, font = "Fira Sans", outline = "OUTLINE",
            iconFontSize = 13, iconStackSize = 14, iconSize = 36, iconZoom = 8, iconSpacing = 1 },
        res = { texture = "NCDM Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.6 }, border = true, borderSize = 1,
            borderColor = BLACK, font = "Fira Sans", fontSize = 12, outline = "OUTLINE",
            ["power.height"] = 14, ["class.height"] = 10, ["class.gap"] = 1 },
        cast = { texture = "NCDM Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
            color = { 0.90, 0.73, 0.27, 1 }, spark = true, border = true, borderSize = 1, borderColor = BLACK,
            font = "Fira Sans", outline = "OUTLINE", height = 20, nameSize = 11, timerSize = 11 },
        gcd = { texture = "NCDM Smooth", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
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
    -- Flat: NCDM Matte (its brightness varies by only about 10 % top to bottom;
    -- Satin and Sheen have a visible highlight band, Smooth a clear gradient).
    -- The cast bar is warm sand so a cast stands apart from the auras.
    soft = {
        bars = { texture = "NCDM Matte", bgTexture = "Flat", fillColor = { 0.46, 0.61, 0.73, 1 }, bgColor = { 0.12, 0.13, 0.15, 0.85 },
            classColor = false, spark = false, border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 },
            font = "Poppins", outline = "OUTLINE", fontSize = 11, stackSize = 12,
            width = 220, height = 20, spacing = 3, iconZoom = 8 },
        icons = { border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 }, font = "Poppins", outline = "OUTLINE",
            iconFontSize = 12, iconStackSize = 12, iconSize = 36, iconZoom = 8, iconSpacing = 2 },
        res = { texture = "NCDM Matte", bgTexture = "Flat", bgColor = { 0.12, 0.13, 0.15, 0.85 }, border = true, borderSize = 1,
            borderColor = { 0.23, 0.25, 0.28, 1 }, font = "Poppins", fontSize = 11, outline = "OUTLINE",
            ["power.height"] = 14, ["class.height"] = 10, ["class.gap"] = 1 },
        cast = { texture = "NCDM Matte", bgTexture = "Flat", bgColor = { 0.12, 0.13, 0.15, 0.85 }, classColor = false,
            color = { 0.80, 0.69, 0.50, 1 }, spark = false, border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 },
            font = "Poppins", outline = "OUTLINE", height = 20, nameSize = 11, timerSize = 11 },
        gcd = { texture = "NCDM Matte", bgTexture = "Flat", bgColor = { 0.12, 0.13, 0.15, 0.85 }, classColor = false,
            color = { 0.46, 0.61, 0.73, 1 }, spark = false, border = true, borderSize = 1, borderColor = { 0.23, 0.25, 0.28, 1 }, height = 6 },
    },
    minimal = {
        bars = { texture = "NCDM Minimal", bgTexture = "Flat", fillColor = { 0.85, 0.88, 0.92, 1 }, bgColor = { 0, 0, 0, 0.25 },
            classColor = true, spark = false, border = false, borderSize = 1, borderColor = BLACK,
            font = "Barlow Condensed", outline = "", fontSize = 12, stackSize = 12,
            width = 200, height = 12, spacing = 3, iconZoom = 12 },
        icons = { border = false, borderSize = 1, borderColor = BLACK, font = "Barlow Condensed", outline = "",
            iconFontSize = 12, iconStackSize = 12, iconSize = 32, iconZoom = 12, iconSpacing = 2 },
        res = { texture = "NCDM Minimal", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.3 }, border = false, borderSize = 1,
            borderColor = BLACK, font = "Barlow Condensed", fontSize = 11, outline = "",
            ["power.height"] = 8, ["class.height"] = 6, ["class.gap"] = 1 },
        cast = { texture = "NCDM Minimal", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.3 }, classColor = true,
            color = { 0.85, 0.88, 0.92, 1 }, spark = false, border = false, borderSize = 1, borderColor = BLACK,
            font = "Barlow Condensed", outline = "", height = 12, nameSize = 11, timerSize = 11 },
        gcd = { texture = "NCDM Minimal", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.3 }, classColor = true,
            color = { 0.85, 0.88, 0.92, 1 }, spark = false, border = false, borderSize = 1, borderColor = BLACK, height = 3 },
    },
    big = {
        bars = { texture = "NCDM Matte", bgTexture = "Flat", fillColor = { 0.30, 0.65, 1.00, 1 }, bgColor = { 0, 0, 0, 0.70 },
            classColor = true, spark = false, border = true, borderSize = 2, borderColor = BLACK,
            font = "Lato", outline = "THICKOUTLINE", fontSize = 16, stackSize = 16,
            width = 260, height = 30, spacing = 3, iconZoom = 6 },
        icons = { border = true, borderSize = 2, borderColor = BLACK, font = "Lato", outline = "THICKOUTLINE",
            iconFontSize = 20, iconStackSize = 20, iconSize = 46, iconZoom = 6, iconSpacing = 2 },
        res = { texture = "NCDM Matte", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, border = true, borderSize = 2,
            borderColor = BLACK, font = "Lato", fontSize = 15, outline = "THICKOUTLINE",
            ["power.height"] = 20, ["class.height"] = 14, ["class.gap"] = 2 },
        cast = { texture = "NCDM Matte", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.75 }, classColor = true,
            color = { 0.95, 0.75, 0.20, 1 }, spark = false, border = true, borderSize = 2, borderColor = BLACK,
            font = "Lato", outline = "THICKOUTLINE", height = 28, nameSize = 15, timerSize = 15 },
        gcd = { texture = "NCDM Matte", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.75 }, classColor = true,
            color = { 0.27, 0.73, 0.90, 1 }, spark = false, border = true, borderSize = 2, borderColor = BLACK, height = 9 },
    },
    compact = {
        bars = { texture = "NCDM Satin", bgTexture = "Flat", fillColor = { 0.30, 0.65, 1.00, 1 }, bgColor = { 0, 0, 0, 0.60 },
            classColor = true, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "PT Sans Narrow", outline = "OUTLINE", fontSize = 11, stackSize = 11,
            width = 170, height = 14, spacing = 1, iconZoom = 9 },
        icons = { border = true, borderSize = 1, borderColor = BLACK, font = "PT Sans Narrow", outline = "OUTLINE",
            iconFontSize = 11, iconStackSize = 11, iconSize = 28, iconZoom = 9, iconSpacing = 1 },
        res = { texture = "NCDM Satin", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.6 }, border = true, borderSize = 1,
            borderColor = BLACK, font = "PT Sans Narrow", fontSize = 10, outline = "OUTLINE",
            ["power.height"] = 10, ["class.height"] = 8, ["class.gap"] = 1 },
        cast = { texture = "NCDM Satin", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
            color = { 0.90, 0.73, 0.27, 1 }, spark = false, border = true, borderSize = 1, borderColor = BLACK,
            font = "PT Sans Narrow", outline = "OUTLINE", height = 14, nameSize = 10, timerSize = 10 },
        gcd = { texture = "NCDM Satin", bgTexture = "Flat", bgColor = { 0, 0, 0, 0.7 }, classColor = true,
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
return DATA
end

function L.Get(id)
    local d = Data()[id]
    if not d then return nil end
    for _, e in ipairs(L.LIST) do
        if e.id == id then return { id = id, name = e.name, desc = e.desc, data = d } end
    end
end

----------------------------------------------------------------------------
-- Writing values (tables are always copied: a look's colour is never shared)
----------------------------------------------------------------------------

local Copy = NS.Copy

----------------------------------------------------------------------------
-- The size maths (ScreenFactor, Scaled, ScaleStyle, GCDHeight, UtilityStep, BuffSize,
-- ToBuffs...) is Core/Scale.lua, the owner. NS.Looks.<name> stays an alias of each, so
-- every caller of the old names keeps working. The sizes the DATA tables hold are at
-- k = 1: only what is WRITTEN is scaled.
----------------------------------------------------------------------------

local S = NS.Scale
for name, fn in pairs(S) do
    if L[name] == nil then L[name] = fn end
end
local Scaled, SCALED, PathSet, SetIconSize = S.Scaled, S.SCALED, S.PathSet, S.SetIconSize

-- for UI/Styles.lua (T-267): the key lists, read only (the scaled keys and the path helpers: aliases above)
L.KEYS = KEYS

-- the main icon sizes the looks have (k = 1), for Scale.UnbuffSize's round trip
function S.mainSizes()
    local out = {}
    for _, entry in ipairs(L.LIST) do
        local d = Data()[entry.id]
        if d and d.icons then out[#out + 1] = d.icons.iconSize end
    end
    return out
end

local function SetKeys(t, keys, values, k)
    for _, key in ipairs(keys) do
        local v = Copy(values[key])
        if SCALED[key] then v = Scaled(v, k, key) end
        PathSet(t, key, v)
    end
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

-- (T-324: the Apply / Undo that used to follow, with its snapshot, was not called by anything
-- since the styles took over: UI/Styles.lua applies and undoes a whole setup now.)
