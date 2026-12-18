-- Styles ("My Style", T-267): a whole setup, kept account-wide, that a new build starts from.
-- Owner: Stylist (UI). Load: core, after UI\Looks.lua.
-- Must not: write NairodCDMDB directly, change what is on screen when a style is saved or deleted, or write in combat.
-- A style is a plain table with NO spell ids: how the Cooldown Manager's lists (Essential, Utility,
-- Buffs, Tracked bars) look and where they sit, plus the resource, cast and GCD bars and the
-- text / glow / pandemic looks. It is a snapshot: saving, changing or deleting a style moves
-- nothing that is already on screen. Only Layouts.Build / Make (a new group) and S.Apply (asked
-- for) write a style into the profile.
--
--   style = {
--     name,                         -- the saved name ("Clean" / "Compact" for the presets)
--     from,                         -- "block" | "clean" | "compact" | "blank" | "capture"
--     slots = { slot, ... },        -- see below
--     res  = { [key] = value },     -- the keys of Looks KEYS.res  (a dot is a step: "power.height"), and the
--                                   -- heights of the extra bars ("souls.height", "salvo.", "mana.", "stagger.",
--                                   -- "doomwinds.", "dominion."): one look for every resource bar (T-273); and
--                                   -- (T-297, optional) a bar's own texture ("power.texture", "class.", "mana.",
--                                   -- "stagger.", "souls.", "salvo.", "doomwinds.", "dominion."): a name, or absent
--                                   -- = the shared res.texture (Apply then leaves the player's own alone), unless
--                                   -- (T-300) res.textureAll = true: then Apply clears every bar's own; and
--                                   -- (T-298, optional) every bar's "<bar>.width" and its text: "<bar>.textX" /
--                                   -- ".textY" (-60..60), ".textPos", the mode ("power.text", "mana.text",
--                                   -- "stagger.text", "souls.text", "salvo.text", "class.showText",
--                                   -- "dominion.count"); cast also has width, showName / showTimer, nameX /
--                                   -- nameY / nameSide, timerX / timerY / timerSide, showIcon / iconRight; and
--                                   -- (T-302, optional) res["power.enabled"]: whether the power bar shows
--     cast = { ... }, gcd = { ... },-- Looks KEYS.cast / KEYS.gcd
--     castPlace, gcdOn,             -- "above" | "below" | "free" and a boolean (Layouts.SetCast), or nil
--     castPos = { x, y },           -- (T-291, optional) with castPlace "free": the cast bar's centre from the top
--                                   -- resource bar's centre, y up, UI units (S.CastPos reads it from the profile)
--     resPos = { x, y },            -- (T-291, optional) the base resource bar's centre from the screen's centre,
--                                   -- UI units; nil: each player keeps their own place (S.ResPos reads it)
--     looks = { textLayout, glowLook, pandemicLook },   -- copies, as Profiles.lua exports them; nil = leave
--   }
--   slot = {
--     id,                           -- the role for the four lists, "extra1", "extra2", ... for the others
--     role,                         -- "essential" | "utility" | "buffs" | "bars" | "extraIcons" | "extraBars"
--     display,                      -- "icons" | "bars"
--     style = { ... },              -- a group's style keys, sizes at k = 1 (screen factor, see below)
--     place = { point, relTo, relPoint, x, y }  or { auto = true },
--                                   -- relTo: "screen" | "res" (the top resource bar) | <another slot's id>
--                                   -- auto: the place Layouts.lua PosFor works out (the presets use it)
--     sizeRule,                     -- presets only: "utility" (the Essential size minus Looks.UtilityStep)
--                                   -- or "buffs" (Looks.BuffSize of the main size): as today's build
--   }
-- Sizes in `style`, `res`, `cast` and `gcd` are stored at k = 1 and written back multiplied by
-- Looks.ScreenFactor() with the Looks helpers (the same keys as Looks: icon / text sizes, bar
-- widths and heights); borders, spacing, zoom, colours and places are never scaled.
--
-- API (NS.Styles):
--   S.List()               { { name, preset, from }, ... }: the presets first, then the saved ones by name
--   S.Get(name)            a copy of the style, or nil ("clean" / "compact" are the presets)
--   S.Save(name, style)    out of combat: keeps a copy under the name (not a preset's); true, or false and why
--   S.Delete(name)         true when a saved style was removed (when it was the default, there is none)
--   S.Default()            a copy of the default style: the saved one, else the Clean preset
--   S.DefaultName()        the name of the default that was set (a preset's id or a saved name), or nil
--                          when none is set
--   S.HasDefault()         true only once a default was set (/ncdm style default <name>). New groups
--                          (Layouts.Build / Make with no look, NS.AddGroup, GroupStyle) start from the
--                          default style ONLY then; with none set they are built exactly as before
--                          styles existed. Default() itself still answers Clean for Apply and the UI.
--   S.SetDefault(name)     "clean", "compact" or a saved name: that style is the default from now on.
--                          nil, "" or "none": no default (the builds of before styles); true, or false and why
--   S.PRESETS              { block, clean, compact = style } built from Looks.lua, never saved
--                          (T-671: Block's preset also carries keys the look list does not: icon timer / darken,
--                          res["power.widthFrom"], res["power.textColor"], cast.widthFrom ...; Apply writes them)
--   S.Preset(id)           a copy of a preset, or nil
--   S.Capture(tag)         a style of the spec's groups now (tag nil: the spec being played) and the
--                          profile's resource / cast / GCD bars and looks: sizes back at k = 1
--   S.Apply(name | style, tag)  restyles the spec's groups by role, the bars and the looks, out of
--                          combat; true, or false and why. S.CanUndo() / S.Undo() take it back
--                          (this session only). S.AttachUndo(fn): fn runs first in the next Undo
--                          (what the welcome window did right after: resources, the cast bar's place)
--   S.Command(text)        the /ncdm style ... subcommand
--   -- for Layouts.lua / Data.lua:
--   S.SlotsByRole(style)   { [role] = first slot of the role }
--   S.WriteSlot(style, slot, k)  writes the slot's style onto a group style (sizes times k)
--   S.GroupStyle(display)  a complete style for a group made by hand (the default style's first
--                          slot of that display), or nil
--
-- Saved data (account level, Core.lua LoadStore): NS.acct.styles = { [name] = style },
-- NS.acct.defaultStyle (a name; nil = the Clean preset), NS.acct.styleVersion = 1. The profile's
-- data version does not change. Group data gets one optional field, g.styleSlot (the id of the
-- extra slot an empty extra group was made for), so a second build does not make it again.
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Looks.lua") end    -- (T-505) per-file load mark

local S = {}
NS.Styles = S

local MAIN = { essential = true, utility = true, buffs = true, bars = true }
local ROLES = { essential = true, utility = true, buffs = true, bars = true, extraIcons = true, extraBars = true }
local LOOK_KEYS = { "textLayout", "glowLook", "pandemicLook" }   -- the same as Profiles.lua

-- a copy of a table; a plain value (string, number, boolean, nil) comes back as it is
local Copy = NS.Copy

-- The extra resource bars (Resources.lua R.ORDER: souls, salvo, mana, stagger, doomwinds, dominion)
-- draw with the root texture, background, border and font of NS.db.resources, which Looks KEYS.res
-- already holds; only their heights are their own. A style keeps those too (sizes at k = 1, scaled
-- like power.height). Widths stay (a style never sets the width of a bar), and so do the colours that
-- identify a bar (Dominion's, Salvo's, the stagger levels).
local RES_HEIGHTS = { "souls.height", "salvo.height", "mana.height", "stagger.height", "doomwinds.height",
    "dominion.height" }
-- (T-297) a resource bar's own texture (NS.db.resources[key].texture, nil = the shared resources.texture): kept
-- as flat keys too. Only a bar that has one is captured, and Apply writes only what a style has, so a style
-- without them leaves the player's own alone.
local RES_TEXTURES = { "power.texture", "class.texture", "mana.texture", "stagger.texture", "souls.texture",
    "salvo.texture", "doomwinds.texture", "dominion.texture" }
-- (T-298) what the Style designer's preview also edits: every resource bar's width and text (where it stands and
-- whether it shows), and the cast bar's width and its name / time texts. Optional like the textures: only what a
-- bar has is captured, and Apply writes only what a style has.
local RES_BARS = { "power", "class", "mana", "stagger", "souls", "salvo", "doomwinds", "dominion" }
local RES_POS_BARS = { power = true, class = true, mana = true, stagger = true, souls = true, salvo = true }
local RES_WIDTHS, RES_TEXT = {}, { "power.text", "class.showText", "mana.text", "stagger.text", "souls.text",
    "salvo.text", "dominion.count" }
for _, bar in ipairs(RES_BARS) do
    RES_WIDTHS[#RES_WIDTHS + 1] = bar .. ".width"
    RES_TEXT[#RES_TEXT + 1] = bar .. ".textX"
    RES_TEXT[#RES_TEXT + 1] = bar .. ".textY"
    if RES_POS_BARS[bar] then RES_TEXT[#RES_TEXT + 1] = bar .. ".textPos" end
end
-- (T-302) also the cast bar's icon (on / off, and its side), and whether the power bar shows ("power.enabled",
-- profile-wide, as the Resources page's "Show the power bar"; a style without it leaves the player's alone)
local CAST_EXTRA = { "width", "showName", "nameX", "nameY", "nameSide", "showTimer", "timerX", "timerY", "timerSide",
    "showIcon", "iconRight" }
local RES_POWER_ON = { "power.enabled" }
local EXTRA_H, EXTRA_W = {}, {}
for _, key in ipairs(RES_HEIGHTS) do EXTRA_H[key] = true end
for _, key in ipairs(RES_WIDTHS) do EXTRA_W[key] = true end
local Scale = NS.Scale                             -- (T-340) the size maths are core (Core/Scale.lua), not Looks
local function IsScaledKey(key) return Scale.SCALED[key] or EXTRA_H[key] or EXTRA_W[key] end
local function CapKey(key)                                                       -- (the slider's top value)
    if EXTRA_W[key] then return "width" end
    return EXTRA_H[key] and "power.height" or key
end
-- the keys of a "resources" group (stack segments) a style gives: Looks.lua SEGMENT_KEYS
local SEGMENT_KEYS = { "texture", "bgTexture", "fillColor", "bgColor", "classColor", "border", "borderSize",
    "borderColor", "font", "outline" }
local function Plain(v) return type(v) == "number" and not (issecretvalue and issecretvalue(v)) end
local function LooksLib() return NS.Looks end

----------------------------------------------------------------------------
-- Presets (built once from the looks in Looks.lua; never saved until picked)
----------------------------------------------------------------------------

local function Slot(role, display, style, sizeRule)
    return { id = role, role = role, display = display, style = style, place = { auto = true }, sizeRule = sizeRule }
end

-- the values of a look, flattened and copied; extra = the keys today's layout adds (Layouts.lua Place)
local function Merged(src, extra)
    local out = Copy(src)
    for k, v in pairs(extra or {}) do out[k] = v end
    return out
end

-- the extra bars' heights for a preset's res values: two above the class resource's height for the
-- bars that are 12 high by default (souls, salvo, doomwinds, dominion), the class height for mana and
-- stagger (10): with Clean's 10 these are exactly the defaults
local function ExtraHeights(res)
    local ch = res["class.height"]
    if type(ch) ~= "number" then return res end
    for _, key in ipairs(RES_HEIGHTS) do
        local small = key == "mana.height" or key == "stagger.height"
        res[key] = small and ch or ch + 2
    end
    return res
end

-- The four lists as today's build makes them: the look's values (Looks.lua), then Layouts.lua
-- Place: icons grow from the centre, Essential and Utility go down 8 to a row, Buffs go up, the bars
-- go up; icon groups count the way the game does (mmss). tweak(icons, bars) lets a preset change them.
local function PresetFrom(lookId, name, tweak)
    local lib = LooksLib()
    local look = lib and lib.Get and lib.Get(lookId)
    if not look then return nil end                -- (the look was taken out of Looks.LIST: no such preset)
    local d = look.data
    local icons, bars = Copy(d.icons), Copy(d.bars)
    local res, cast, gcd = Copy(d.res), Copy(d.cast), Copy(d.gcd)
    -- (T-671) tweak may also set keys the look list does not carry: the icon / bar slots' own style keys, and the
    -- res / cast values (flat, a dot is a step: "power.widthFrom"). They belong to the preset only: Looks.KEYS stays as it
    -- is, so no other look resets them. S.Apply writes every key of style.res / style.cast it has.
    if tweak then tweak(icons, bars, res, cast, gcd) end
    local tf = icons.timeFormat or "mmss"          -- (the icon groups count the way the game does unless the preset says)
    local row = { growH = "CENTER", growV = "DOWN", perRow = 8, timeFormat = tf }
    local up = { growH = "CENTER", growV = "UP", timeFormat = tf }
    return {
        name = name, from = lookId,
        slots = {
            Slot("essential", "icons", Merged(icons, row)),
            Slot("utility", "icons", Merged(icons, row), "utility"),
            Slot("buffs", "icons", Merged(icons, up), "buffs"),
            Slot("bars", "bars", Merged(bars, { grow = "UP" })),
        },
        res = ExtraHeights(res), cast = cast, gcd = gcd,
    }
end

-- (T-512) Each preset is built on its first read (S.PRESETS[id]), not when the file loads: building one reads
-- the look values of Looks.lua and copies four slots, and the login build does not need them (only a hand-made
-- group starting from a saved DEFAULT style does, and then just that one). Any other key (a saved style's name,
-- nil) answers nil without building. The result is cached with rawset, so every reader gets the same table
-- as before; PRESETS only holds what was asked for (nothing iterates it: all readers index by id).
local PRESET_MAKE = {
    -- (T-671) Block: the look's flat dark values, plus what only a preset sets (the extras the look list does not
    -- carry): the icons' timer is 40 % of the icon in the short format (52, 1:50, 3m), a cooldown icon is grey and
    -- half dark; the bar timers keep one decimal; the power and class bars and the cast bar are as wide as the main
    -- icon row (widthFrom "essential"), and the power value is gold. The text layout stays the player's (it is global).
    block = function()
        return PresetFrom("block", "Block", function(icons, bars, res, cast)
            icons.iconTimerAuto, icons.iconTimerPct, icons.timeFormat = true, 40, "short"
            icons.iconDesaturate, icons.iconDarken = true, 50
            bars.timeFormat = "dec1"
            res["power.widthFrom"], res["class.widthFrom"] = "essential", "essential"
            res["power.textColor"] = { 1, 0.82, 0.2, 1 }
            cast.widthFrom = "essential"
        end)
    end,
    clean = function() return PresetFrom("clean", "Clean") end,
    -- Compact: the look's small sizes, and the gaps closed (Looks.lua Compact has 1)
    compact = function()
        return PresetFrom("compact", "Compact", function(icons, bars)
            icons.iconSpacing = 0
            bars.spacing = 0
        end)
    end,
}
S.PRESETS = setmetatable({}, { __index = function(t, id)
    local make = PRESET_MAKE[id]
    local p = make and make()
    if p then rawset(t, id, p) end
    return p
end })

function S.Preset(id)
    local p = S.PRESETS[id]
    return p and Copy(p) or nil
end

----------------------------------------------------------------------------
-- Saved styles (account level)
----------------------------------------------------------------------------

local function Store()
    local a = NS.acct
    if not a then return nil end
    if type(a.styles) ~= "table" then a.styles = {} end
    return a
end

local function CleanName(name)
    if type(name) ~= "string" then return nil end
    name = name:match("^%s*(.-)%s*$")
    if name == "" or #name > 40 then return nil end
    return name
end

-- a usable style: slots with a known role and display, and a style table each
local function Valid(style)
    if type(style) ~= "table" or type(style.slots) ~= "table" then return false end
    for _, s in ipairs(style.slots) do
        if type(s) ~= "table" or not ROLES[s.role] or (s.display ~= "icons" and s.display ~= "bars")
            or type(s.style) ~= "table" then
            return false
        end
    end
    return true
end
S.Valid = Valid

function S.Get(name)
    if type(name) ~= "string" then return nil end
    local p = S.PRESETS[name:lower()]
    if p then return Copy(p) end
    local a = Store()
    local st = a and a.styles[name]
    return Valid(st) and Copy(st) or nil
end

function S.List()
    local out = {}
    for _, id in ipairs({ "block", "clean", "compact" }) do
        if S.PRESETS[id] then out[#out + 1] = { name = id, preset = true, from = id } end
    end
    local a = Store()
    local names = {}
    if a then for n in pairs(a.styles) do names[#names + 1] = n end end
    table.sort(names, function(x, y) return x:lower() < y:lower() end)
    for _, n in ipairs(names) do out[#out + 1] = { name = n, preset = false, from = a.styles[n].from } end
    return out
end

function S.Save(name, style)
    if InCombatLockdown() then return false, "in combat" end
    local a = Store()
    if not a then return false, "not ready" end
    name = CleanName(name)
    if not name then return false, "give the style a name (1 to 40 letters)" end
    if S.PRESETS[name:lower()] then return false, name .. " is a preset's name" end
    if name:lower() == "none" then return false, "\"none\" is kept for \"no default\"" end
    if not Valid(style) then return false, "not a style" end
    local c = Copy(style)
    c.name = name
    a.styles[name] = c
    a.styleVersion = 1
    return true
end

function S.Delete(name)
    if InCombatLockdown() then return false end
    local a = Store()
    if not (a and type(name) == "string" and a.styles[name]) then return false end
    a.styles[name] = nil
    if a.defaultStyle == name then a.defaultStyle = nil end
    return true
end

-- the saved default's name when it names a preset or a valid saved style, else nil
local function SetName()
    local a = Store()
    local n = a and a.defaultStyle
    if type(n) == "string" and (S.PRESETS[n] or Valid(a.styles[n])) then return n end
    return nil
end

-- Has the player set a default style? Only then do new groups start from it (Layouts.lua
-- WithStyle, GroupStyle below): with none set nothing looks different from before styles.
function S.HasDefault() return SetName() ~= nil end

-- the name of the default that was set, or nil when none is set
function S.DefaultName() return SetName() end

-- (Clean when none is set: for Apply and the UI; new groups ask HasDefault first)
function S.Default()
    local n = SetName()
    return (n and S.Get(n)) or S.Preset("clean")
end

function S.SetDefault(name)
    local a = Store()
    if not a then return false, "not ready" end
    if name == nil or name == "" or (type(name) == "string" and name:lower() == "none") then
        a.defaultStyle = nil                     -- none: the builds of before styles
        return true
    end
    if type(name) ~= "string" or not S.Get(name) then return false, "no style called " .. tostring(name) end
    -- a preset is the default by its id ("compact"); it is never copied into the saved table
    a.defaultStyle = S.PRESETS[name:lower()] and name:lower() or name
    a.styleVersion = 1
    return true
end

----------------------------------------------------------------------------
-- Reading a style into groups (Layouts.lua, Data.lua)
----------------------------------------------------------------------------

function S.SlotsByRole(style)
    local out = {}
    for _, s in ipairs(style and style.slots or {}) do
        if MAIN[s.role] and not out[s.role] then out[s.role] = s end
    end
    return out
end

-- the slot's style onto a group style: sizes times k (Looks.Scaled), tables copied
-- noLayout: leave the grow directions, icons per row and time format alone (a preset's slot carries
-- the ones today's build gives a new list; a group that exists, or one made by hand, keeps its own)
local LAYOUT = { grow = true, growH = true, growV = true, perRow = true, timeFormat = true }
function S.WriteSlot(style, slot, k, noLayout)
    for key, v in pairs(slot.style) do
        if not (noLayout and LAYOUT[key]) then
            if type(v) == "table" then v = Copy(v) end
            if Scale.SCALED[key] then v = Scale.Scaled(v, k, key) end
            style[key] = v
        end
    end
    -- the Buffs icons follow the main size, the way a build without a style sizes them
    if slot.sizeRule == "buffs" then Scale.SetIconSize(style, Scale.BuffSize(style.iconSize or 36)) end
end

-- the default style's first slot of a display (extra slot first, else the main role)
local function SlotFor(style, display)
    local extra = display == "icons" and "extraIcons" or "extraBars"
    local mains = display == "icons" and { "essential", "utility", "buffs" } or { "bars" }
    for _, s in ipairs(style.slots) do
        if s.role == extra and s.display == display then return s end
    end
    for _, role in ipairs(mains) do
        for _, s in ipairs(style.slots) do
            if s.role == role and s.display == display then return s end
        end
    end
end

function S.GroupStyle(display)
    if InCombatLockdown() or not Scale or not S.HasDefault() then return nil end
    display = display == "icons" and "icons" or "bars"
    local ok, style = pcall(S.Default)
    if not ok then NS.Error("styles group style default", style) end
    if not ok or not Valid(style) then return nil end
    local slot = SlotFor(style, display)
    if not slot then return nil end
    local out = Copy(NS.DEFAULTS.style)
    Scale.ScaleStyle(out)
    S.WriteSlot(out, slot, Scale.ScreenFactor(),S.PRESETS[style.from] ~= nil)
    out.display = slot.display
    return out
end

----------------------------------------------------------------------------
-- Capture: the spec's groups and the bars as a style
----------------------------------------------------------------------------

local function Unscaled(v, k, key)
    if k == 1 or not Plain(v) or not IsScaledKey(key) then return v end
    return math.floor(v / k + 0.5)
end

-- the keys of a bars table as a flat, copied, k = 1 table
local function ReadKeys(t, keys, k)
    local out = {}
    if type(t) ~= "table" then return out end
    for _, key in ipairs(keys) do
        local v = Scale.PathGet(t, key)
        if type(v) == "table" then v = Copy(v) end
        if v ~= nil then out[key] = Unscaled(v, k, key) end
    end
    return out
end

local function PlaceOf(pos, idOf)
    if type(pos) ~= "table" then return { auto = true } end
    local rt, rel = pos.relTo, nil
    if rt == nil or rt == "UIParent" then
        rel = "screen"
    elseif type(rt) == "string" and rt:find("^group:res:") then
        rel = "res"
    elseif type(rt) == "string" then
        rel = idOf[rt:match("^group:(.+)$") or ""]
    end
    if not rel or not (Plain(pos.x or 0) and Plain(pos.y or 0)) then return { auto = true } end
    local pt = pos.point or "CENTER"
    return { point = pt, relTo = rel, relPoint = pos.relPoint or pt, x = pos.x or 0, y = pos.y or 0 }
end

-- the slots: the first group of each list (g.cdmList), then the groups made by hand
local function CaptureSlots(tag, k)
    local slots, idOf, groups, extras, seenRole, seenHand = {}, {}, {}, 0, {}, {}
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        local st = g and g.style
        if type(st) == "table" and not NS.Layouts.IsExtraGroup(g) then
            local role, id, noBuild
            if MAIN[g.cdmList] then
                if not seenRole[g.cdmList] then role, id = g.cdmList, g.cdmList; seenRole[g.cdmList] = true end
            elseif g.cdmList == nil and (st.display == "icons" or st.display == "bars") and not seenHand[st.display] then
                -- the first group made by hand of each display: the look Apply gives such groups
                seenHand[st.display] = true
                extras = extras + 1
                role, id = st.display == "icons" and "extraIcons" or "extraBars", "extra" .. extras
                noBuild = true                   -- (a look to copy, not a group a build should make)
            end
            if role then
                local style = Copy(st)
                for key in pairs(Scale.SCALED) do
                    if not key:find(".", 1, true) then style[key] = Unscaled(style[key], k, key) end
                end
                slots[#slots + 1] = { id = id, role = role, display = st.display, style = style, noBuild = noBuild }
                idOf[gid] = id
                groups[#groups + 1] = g
            end
        end
    end
    for i, slot in ipairs(slots) do slot.place = PlaceOf(groups[i].pos, idOf) end
    return slots
end

----------------------------------------------------------------------------
-- T-291: where the cast bar and the block of resource bars sit
--   style.castPos = { x, y }  with castPlace "free": the cast bar's centre from the top resource bar's
--                             centre (y up, UI units; from Essential's group or the screen when no bar)
--   style.resPos  = { x, y }  the base resource bar's centre from the screen's centre (UI units); the
--                             other plain-placed bar (power, class) keeps its offset from it; nil = each
--                             player keeps their own place
-- Both optional: a style without them is applied exactly as before.
----------------------------------------------------------------------------

-- a plain place at the screen's centre (no frame, point CENTER): x, y, or nil
local function CentreOf(p)
    if type(p) ~= "table" or p.auto then return nil end
    if (p.relTo ~= nil and p.relTo ~= "UIParent") or (p.point or "CENTER") ~= "CENTER"
        or (p.relPoint or "CENTER") ~= "CENTER" then
        return nil
    end
    if not (Plain(p.x or 0) and Plain(p.y or 0)) then return nil end
    return p.x or 0, p.y or 0
end

-- the resource bars that are placed by themselves (not stacked on the one under them), the ones that are
-- on now, lowest first: { { key, t = the bar's settings }, ... }
local BASE_KEYS = { "power", "class" }
local function BaseBars()
    local out = {}
    local R, res = NS.Resources, NS.db and NS.db.resources
    if not (R and R.IsOn and type(res) == "table") then return out end
    for _, key in ipairs(BASE_KEYS) do
        local ok, on = pcall(R.IsOn, key)
        if ok and on and type(res[key]) == "table" then out[#out + 1] = { key = key, t = res[key] } end
    end
    return out
end

-- the base resource bar's centre from the screen's, or nil (none on, or it hangs from something)
function S.ResPos()
    local base = BaseBars()[1]
    if not base then return nil end
    local x, y = CentreOf(base.t.pos)
    if not x then
        local d = NS.DEFAULTS and NS.DEFAULTS.resources and NS.DEFAULTS.resources[base.key]
        if base.t.pos == nil and d then x, y = CentreOf(d.pos) end
    end
    if not x then return nil end
    return { x = x, y = y }
end

-- the cast bar's offset from the top resource bar when it is a plain place hung there, or nil
function S.CastPos()
    local cb = NS.db and NS.db.castbars
    local cast = cb and cb.cast
    local p = cast and cast.pos
    local top = NS.Resources and NS.Resources.Stack and NS.Resources.Stack()
    if not (top and type(p) == "table" and not p.auto and p.relTo == top and p.point == "CENTER"
        and (p.relPoint or "CENTER") == "CENTER" and Plain(p.x or 0) and Plain(p.y or 0)
        and not cast.laid and not cast.toFree) then
        return nil
    end
    return { x = p.x or 0, y = p.y or 0 }
end

function S.Capture(tag)
    local L = NS.Looks
    tag = tag or NS.SpecKey()
    local k = Scale.ScreenFactor()
    local style = { name = nil, from = "capture", slots = CaptureSlots(tag, k) }
    local db = NS.db
    local resKeys = {}
    for _, key in ipairs(L.KEYS.res) do resKeys[#resKeys + 1] = key end
    for _, key in ipairs(RES_HEIGHTS) do resKeys[#resKeys + 1] = key end
    for _, key in ipairs(RES_TEXTURES) do resKeys[#resKeys + 1] = key end
    for _, key in ipairs(RES_WIDTHS) do resKeys[#resKeys + 1] = key end
    for _, key in ipairs(RES_TEXT) do resKeys[#resKeys + 1] = key end
    for _, key in ipairs(RES_POWER_ON) do resKeys[#resKeys + 1] = key end
    style.res = ReadKeys(db and db.resources, resKeys, k)
    -- (T-300) no bar has a texture of its own: the shared one is for all of them (Apply then clears the
    -- player's own per-bar textures, as the style says)
    if db and type(db.resources) == "table" then
        local own = false
        for _, key in ipairs(RES_TEXTURES) do if style.res[key] ~= nil then own = true end end
        if not own then style.res.textureAll = true end
    end
    local cb = db and db.castbars
    local castKeys = {}
    for _, key in ipairs(L.KEYS.cast) do castKeys[#castKeys + 1] = key end
    for _, key in ipairs(CAST_EXTRA) do castKeys[#castKeys + 1] = key end
    style.cast = ReadKeys(cb and cb.cast, castKeys, k)
    style.gcd = ReadKeys(cb and cb.gcd, L.KEYS.gcd, k)
    if NS.Layouts and NS.Layouts.CastState then
        local cs = NS.Layouts.CastState()
        if cs.castOn and cs.place then style.castPlace, style.gcdOn = cs.place, cs.gcdAuto == true end
        -- (T-291) a cast bar kept at a spot from the resource bar is "free" with that spot
        if cs.castOn and not cs.place then
            local cp = S.CastPos()
            if cp then style.castPlace, style.gcdOn, style.castPos = "free", false, cp end
        end
    end
    style.resPos = S.ResPos()
    local keys = (NS.Profiles and NS.Profiles.LOOK_KEYS) or LOOK_KEYS
    style.looks = {}
    for _, key in ipairs(keys) do
        if db and type(db[key]) == "table" then style.looks[key] = Copy(db[key]) end
    end
    return style
end

----------------------------------------------------------------------------
-- Apply and undo
----------------------------------------------------------------------------

local snapshot                                  -- the last Apply, for Undo (not saved)

local function Try(fn, ...)
    if not fn then return end
    local ok, err = pcall(fn, ...)
    if not ok then NS.Error("styles", err) end
end

local function Redraw()
    if NS.Display and NS.Display.built then Try(NS.Display.StyleAll) end
    if NS.Preview and NS.Preview.RestyleAll then Try(NS.Preview.RestyleAll) end
    if NS.Resources then Try(NS.Resources.Layout) end
    if NS.Castbars then Try(NS.Castbars.Layout) end
    if NS.Unlock then Try(NS.Unlock.QueueSync) end
    NS.Fire("refresh")                           -- (T-340) the options window redraws itself, if it is open
end

-- the values of keys in t, to put back (a false stays false)
local function SaveKeys(t, keys)
    local rec = { t = t, keys = keys, vals = {}, had = {} }
    for _, key in ipairs(keys) do
        local v = Scale.PathGet(t, key)
        if v ~= nil then rec.had[key] = true; rec.vals[key] = Copy(v) end
    end
    return rec
end
local function RestoreKeys(rec)
    for _, key in ipairs(rec.keys) do
        if rec.had[key] then Scale.PathSet(rec.t, key, Copy(rec.vals[key])) else Scale.PathSet(rec.t, key, nil) end
    end
end

local function KeysOf(values)
    local keys = {}
    for key in pairs(values or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

-- flat values (a style's res / cast / gcd) onto one of the profile's tables
local function WriteBars(snap, t, values, k, gcd)
    if type(t) ~= "table" or type(values) ~= "table" then return end
    local keys = KeysOf(values)
    -- a vertical GCD bar: "height" is its length, which a style never changes
    if gcd and t.orientation ~= nil and t.orientation ~= "HORIZONTAL" then
        local own = {}
        for _, key in ipairs(keys) do if key ~= "height" then own[#own + 1] = key end end
        keys = own
    end
    snap.bars[#snap.bars + 1] = SaveKeys(t, keys)
    for _, key in ipairs(keys) do
        local v = values[key]
        if type(v) == "table" then v = Copy(v) end
        if IsScaledKey(key) then v = Scale.Scaled(v, k, CapKey(key)) end
        Scale.PathSet(t, key, v)
    end
    if gcd and type(t.pos) == "table" and t.pos.auto and (t.orientation == nil or t.orientation == "HORIZONTAL") then
        t.height = Scale.GCDHeight(k)
    end
end

local function SameClass(g, slot)
    local d = g.style.display
    return (d == "icons") == (slot.display == "icons") and (d == "icons" or d == "bars")
end

-- The two groups of extra resources (Layouts.lua MakeExtraGroup) look like the resource bars, the way
-- Looks.StyleApply (ForBuild) styles them: the stacks (display "resources") take the segment keys, the timers the bar
-- keys, from the style's Tracked bars slot, else (stacks) from its res values. SizeExtras (DoApply)
-- sets their widths and heights afterwards. Recorded in snap before it is written.
local function RestyleExtra(snap, g, gid, slots, style, k)
    local L = NS.Looks
    local bars = slots.bars
    local src = bars and bars.style
    local keys = g.cdmList == "resStacks" and SEGMENT_KEYS or L.KEYS.bars
    if g.cdmList == "resStacks" and not src then src = style.res end
    if not src then return end
    snap.groups[#snap.groups + 1] = { gid = gid, g = g, style = g.style, copy = Copy(g.style) }
    for _, key in ipairs(keys) do
        local v = Copy(src[key])
        if v ~= nil then
            if Scale.SCALED[key] then v = Scale.Scaled(v, k, key) end
            g.style[key] = v
        end
    end
end

-- A group made by hand (no CDM list: buff bars, debuff bars, "+ New group", an import) takes the
-- slot of its display, the chain GroupStyle uses (SlotFor). It keeps its own grow, icons per row,
-- time format and place (noLayout; it is never laid out again), and takes the plain slot size (the
-- Buffs / Utility size rules belong to the lists). Recorded in snap before it is written.
local function RestyleHand(snap, g, gid, style, k)
    local d = g.style.display
    if d ~= "icons" and d ~= "bars" then return end      -- ("resources" groups that are not extras stay)
    local slot = SlotFor(style, d)
    if not slot then return end
    snap.groups[#snap.groups + 1] = { gid = gid, g = g, style = g.style, copy = Copy(g.style) }
    S.WriteSlot(g.style, { style = slot.style }, k, true)
end

-- the style of every group of the spec that has a slot for its role
local function RestyleGroups(snap, tag, slots, k, noLayout, style)
    local essential, utilities, done = nil, {}, {}
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        local slot = g and g.style and MAIN[g.cdmList] and slots[g.cdmList]
        if g and g.style and NS.Layouts.IsExtraGroup(g) then
            RestyleExtra(snap, g, gid, slots, style, k)
        elseif g and g.style and g.cdmList == nil then
            RestyleHand(snap, g, gid, style, k)
        elseif slot and SameClass(g, slot) then
            local rec = { gid = gid, g = g, style = g.style, copy = Copy(g.style), laid = NS.Layouts.IsLaid(g) }
            snap.groups[#snap.groups + 1] = rec
            S.WriteSlot(g.style, slot, k, noLayout)
            if g.cdmList == "essential" and not essential then essential = g.style end
            if g.cdmList == "utility" then utilities[#utilities + 1] = g.style end
            done[#done + 1] = { gid = gid, g = g, slot = slot, rec = rec }
        end
    end
    for _, st in ipairs(utilities) do
        local slot = slots.utility
        if slot and slot.sizeRule == "utility" then Scale.UtilitySize(st, essential) end
    end
    return done
end

-- groups that were still where a setup put them and whose slot has a place of its own
local function PlaceGroups(snap, tag, done)
    local gids = {}
    for _, d in ipairs(done) do
        if d.rec.laid and d.slot.place and not d.slot.place.auto then
            local pos = NS.Layouts.SlotPos(d.slot, d.gid, d.g.cdmList, tag)
            if pos then
                snap.places[#snap.places + 1] = { g = d.g, pos = d.g.pos, laid = d.g.laid, toFree = d.g.toFree }
                d.g.pos = pos
                d.g.laid, d.g.toFree = nil, nil
                gids[#gids + 1] = d.gid
            end
        end
    end
    return gids
end

-- T-291: style.resPos puts the block of resource bars where the style says: the base bar there, the
-- other plain-placed bar at its own offset from it. What was there is recorded first (snap.resPos).
-- Only a style with a resPos does anything.
local function ApplyResPos(snap, rp)
    if type(rp) ~= "table" or not (Plain(rp.x) and Plain(rp.y)) then return end
    local bars = BaseBars()
    if #bars == 0 then return end
    local D = NS.DEFAULTS and NS.DEFAULTS.resources
    local function Def(key)
        local d = D and D[key] and D[key].pos
        return d and d.x or 0, d and d.y or 0
    end
    local bx, by = CentreOf(bars[1].t.pos)
    if not bx then bx, by = Def(bars[1].key) end
    snap.resPos = {}
    for i, b in ipairs(bars) do
        local ox, oy = 0, 0
        if i > 1 then
            local x, y = CentreOf(b.t.pos)
            if not x then x, y = Def(b.key) end
            ox, oy = x - bx, y - by
        end
        local set = { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = rp.x + ox, y = rp.y + oy }
        snap.resPos[#snap.resPos + 1] = { t = b.t, old = b.t.pos, set = set }
        b.t.pos = set
    end
    if NS.Resources then Try(NS.Resources.ApplyPositions) end
end

-- T-291: a free cast bar with style.castPos hangs from the top resource bar at that offset (Essential's
-- group when no bar is shown, else the screen's centre). The cast bar's own keys are recorded first
-- (snap.castPos) because Layouts.UndoCast only takes back a cast bar still at the screen's centre.
local function ApplyCastPos(snap, style, tag, before)
    local cp = style.castPos
    if style.castPlace ~= "free" or type(cp) ~= "table" or not (Plain(cp.x) and Plain(cp.y)) then return end
    local cast = NS.db.castbars and NS.db.castbars.cast
    if type(cast) ~= "table" then return end
    local rel = NS.Resources and NS.Resources.Stack and NS.Resources.Stack()
    local pos
    if rel then
        pos = { point = "CENTER", relTo = rel, relPoint = "CENTER", x = cp.x, y = cp.y, box = true }
        local U = NS.Unlock
        if U and U.WouldLoop and U.WouldLoop("res:cast", rel) then pos = nil end
    else
        local g = NS.Layouts.CdmGroup and NS.Layouts.CdmGroup("essential", tag)
        if g then pos = { point = "CENTER", relTo = "group:" .. g, relPoint = "CENTER", x = cp.x, y = cp.y, box = true } end
    end
    pos = pos or { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = cp.x, y = cp.y }
    snap.castPos = { t = cast, old = before, set = pos }
    cast.pos, cast.laid, cast.toFree = pos, nil, nil
end

local function Ready()
    if InCombatLockdown() then return false, "in combat" end
    if not (NS.db and NS.db.resources and NS.db.castbars) then return false, "not ready" end
    -- (T-507) Apply and Undo call the setup's build half (UI/LayoutsBuild.lua: SizeExtras, Refit, Separate,
    -- SetCast and their Undo), in the setup part: loaded here first (out of combat, as tested above)
    if not NS.EnsureSetup() then return false, "the setup part could not be loaded" end
    return true
end

-- the writes of S.Apply: every change is recorded in snap before it is made, so S.Undo can
-- take back whatever was done when one of the steps fails
local function DoApply(snap, style, tag, k)
    local slots = S.SlotsByRole(style)
    local done = RestyleGroups(snap, tag, slots, k, S.PRESETS[style.from] ~= nil, style)
    local cb = NS.db.castbars
    local resVals = style.res
    if type(resVals) == "table" and resVals.textureAll == true then
        -- (T-300) "one texture for all bars": the marker is not a setting. The player's own per-bar
        -- textures are recorded, then cleared, so every bar follows the shared texture the style sets.
        resVals = {}
        for key, v in pairs(style.res) do resVals[key] = v end
        resVals.textureAll = nil
        for _, key in ipairs(RES_TEXTURES) do resVals[key] = nil end
        snap.bars[#snap.bars + 1] = SaveKeys(NS.db.resources, RES_TEXTURES)
        for _, key in ipairs(RES_TEXTURES) do Scale.PathSet(NS.db.resources, key, nil) end
    end
    WriteBars(snap, NS.db.resources, resVals, k)
    -- (T-302) a power bar switched on / off: the bars are laid out again before what hangs from them is
    if type(resVals) == "table" and resVals["power.enabled"] ~= nil and NS.Resources then
        Try(NS.Resources.Layout)
    end
    WriteBars(snap, cb.cast, style.cast, k)
    WriteBars(snap, cb.gcd, style.gcd, k, true)
    for key, v in pairs(style.looks or {}) do
        if type(v) == "table" then
            snap.looks[#snap.looks + 1] = { key = key, old = NS.db[key] }
            NS.db[key] = Copy(v)
        end
    end
    if NS.Layouts.SizeExtras then Try(NS.Layouts.SizeExtras, tag) end
    -- (T-291) the block of resource bars where the style puts it, before the groups are laid out against it
    ApplyResPos(snap, style.resPos)
    -- a group still exactly where a setup put it is laid out again for the new sizes (Layouts.Relay)
    snap.relay = NS.Layouts.Relay(tag)
    snap.fit = NS.Layouts.Refit(tag)
    if not (snap.fit and snap.fit.cls) then snap.stack = NS.Layouts.Separate() end
    -- (a slot with a place of its own, for a group that was still laid: after the Relay)
    local gids = PlaceGroups(snap, tag, done)
    if #gids > 0 then
        Try(NS.Layouts.Free, gids)
        if NS.Display and NS.Display.ApplyPositions then Try(NS.Display.ApplyPositions) end
    end
    if style.castPlace then
        local cast0 = NS.db.castbars and NS.db.castbars.cast
        local before = type(cast0) == "table" and { enabled = cast0.enabled, pos = cast0.pos, laid = cast0.laid,
            toFree = cast0.toFree } or nil
        local okC, rec = pcall(NS.Layouts.SetCast, tag, style.castPlace, style.gcdOn)
        if okC then snap.cast = rec else NS.Error("styles", rec) end
        if okC and before then Try(ApplyCastPos, snap, style, tag, before) end
    end
    Redraw()
    if snap.relay then NS.Layouts.Free(snap.relay.gids, { cast = snap.relay.cast ~= nil }) end
end

function S.Apply(arg, tag)
    local ok, why = Ready()
    if not ok then return false, why end
    local style = type(arg) == "string" and S.Get(arg) or arg
    if not Valid(style) then return false, "unknown style" end
    tag = tag or NS.SpecKey()
    local snap = { db = NS.db, tag = tag, groups = {}, bars = {}, places = {}, looks = {} }
    snapshot = snap                              -- (stored first: a failing step is taken back below)
    local okA, err = pcall(DoApply, snap, style, tag, Scale.ScreenFactor())
    if not okA then
        NS.Error("styles", err)
        S.Undo()                                 -- what was changed so far goes back
        return false, "something went wrong; nothing was changed"
    end
    return true
end

-- Something done right after Apply (the welcome window's resource picks, cast bar place and
-- GCD bar) that Undo has to take back first: fn runs before the style is put back, the last
-- one attached first. Only for the Apply that is the last one; false when there is none.
function S.AttachUndo(fn)
    if not (snapshot and snapshot.db == NS.db and type(fn) == "function") then return false end
    snapshot.extra = snapshot.extra or {}
    snapshot.extra[#snapshot.extra + 1] = fn
    return true
end

function S.CanUndo()
    return snapshot ~= nil and snapshot.db == NS.db and NS.db ~= nil
end

function S.Undo()
    if not snapshot then return false, "nothing to undo" end
    if snapshot.db ~= NS.db then snapshot = nil return false, "the profile changed" end
    local ok, why = Ready()
    if not ok then return false, why end
    local snap = snapshot
    snapshot = nil
    -- what was done after the style (AttachUndo: resources, the cast bar's place), last first
    for i = #(snap.extra or {}), 1, -1 do Try(snap.extra[i]) end
    if snap.cast then Try(NS.Layouts.UndoCast, snap.cast) end
    -- (T-291) the cast bar at its spot from the resource bar goes back (only while it is still the one we set)
    local cp = snap.castPos
    if cp and cp.t.pos == cp.set then
        cp.t.enabled, cp.t.pos, cp.t.laid, cp.t.toFree = cp.old.enabled, cp.old.pos, cp.old.laid, cp.old.toFree
    end
    -- (the places this Apply gave; the old tables were replaced, not changed, so they are as they were)
    for i = #snap.places, 1, -1 do
        local p = snap.places[i]
        p.g.pos, p.g.laid, p.g.toFree = p.pos, p.laid, p.toFree
    end
    NS.Layouts.UndoRelay(snap.relay)
    NS.Layouts.UndoSeparate(snap.stack)
    NS.Layouts.UndoFit(snap.fit)
    -- (T-291) the resource bars the block position moved go back last: the fit and the separation
    -- above put them back to where this Apply had them
    for _, r in ipairs(snap.resPos or {}) do
        if r.t.pos == r.set then r.t.pos = r.old end
    end
    if snap.resPos and NS.Resources then Try(NS.Resources.ApplyPositions) end
    for _, r in ipairs(snap.groups) do
        if NS.Group(r.gid) == r.g and r.g.style == r.style then
            for key in pairs(r.style) do r.style[key] = nil end
            for key, v in pairs(r.copy) do r.style[key] = Copy(v) end
        end
    end
    for _, rec in ipairs(snap.bars) do RestoreKeys(rec) end
    for _, l in ipairs(snap.looks) do NS.db[l.key] = l.old end
    Redraw()
    return true
end

----------------------------------------------------------------------------
-- /ncdm style ...  (for testing without a window)
----------------------------------------------------------------------------

local USAGE = "/ncdm style [list | save <name> | apply <name> | default <name | none> | delete <name> | undo]"

function S.Command(text)
    text = text or ""
    local sub, rest = text:match("^(%S*)%s*(.-)$")
    sub = (sub or ""):lower()
    local say = NS.Print
    if sub == "" or sub == "list" then
        local parts, set = {}, S.DefaultName()
        for _, e in ipairs(S.List()) do
            parts[#parts + 1] = e.name .. (e.preset and " (preset)" or "") .. (e.name == set and " *" or "")
        end
        say("styles: " .. table.concat(parts, ", ") .. ". " .. (set and "* = the default." or "no default set.") .. " " .. USAGE)
    elseif sub == "save" then
        local ok, why = S.Save(rest, S.Capture())
        say(ok and ("saved the setup of this spec as the style \"" .. rest .. "\".") or ("not saved: " .. tostring(why)))
    elseif sub == "apply" then
        local ok, why = S.Apply(rest)
        say(ok and ("applied \"" .. rest .. "\". /ncdm style undo takes it back.") or ("not applied: " .. tostring(why)))
    elseif sub == "default" then
        local ok, why = S.SetDefault(rest)
        local set = S.DefaultName()
        say(not ok and ("not set: " .. tostring(why))
            or (set and ("the default style is " .. set .. ": new groups start from it.")
                or "no default style: new groups are made as before."))
    elseif sub == "delete" then
        say(S.Delete(rest) and ("deleted \"" .. rest .. "\".") or ("no saved style called \"" .. rest .. "\" (or in combat)."))
    elseif sub == "undo" then
        local ok, why = S.Undo()
        say(ok and "put back." or ("not undone: " .. tostring(why)))
    else
        say(USAGE)
    end
end
