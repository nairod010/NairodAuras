-- PreviewLayout: the big layout (welcome window, Style designer): the standard layout in a look, from sample numbers.
-- Owner: Stylist (UI). Load: part Options, after UI\Preview.lua (takes the look card's drawing parts when it loads).
-- Must not: write NairodCDMDB, read auras, cooldowns or unit values (made-up sample numbers only), or run protected calls.
-- (T-616) Moved out of UI/Preview.lua unchanged; it adds NS.Preview.NewLayout / LayoutSize / TextBox / SpotCentre.
local ADDON, NS = ...

local PV = NS.Preview
local PS = PV.Shared
local SetFont = NS.Media.SetFont
local Base, Text, NewIcon, NewBar, NewBar2 = PS.Base, PS.Text, PS.NewIcon, PS.NewBar, PS.NewBar2
local StyleBar, StyleIcon, TickIcon = PS.StyleBar, PS.StyleIcon, PS.TickIcon
local SAMPLE, BAR_BLUE, BAR_FILL = PS.SAMPLE, PS.BAR_BLUE, PS.BAR_FILL
local SOULS_COLOR, SOULS_VALUE, SOULS_MAX, SALVO_COLOR, SALVO_VALUE = PS.SOULS_COLOR, PS.SOULS_VALUE, PS.SOULS_MAX, PS.SALVO_COLOR, PS.SALVO_VALUE

----------------------------------------------------------------------------
-- The big layout (the welcome window's live preview): the whole standard
-- layout, centred, in a look, with the player's own spells. From the top: buff
-- icons (one row, at most 8), cast bar, class resource (segments), power bar,
-- main icons (8 a row, two rows at most), Utility icons (5 px smaller, at most
-- 8); one screen pixel between the rows. The bars are as wide as the first main
-- row (as Layouts.lua Fit does: 150-420, else the 240 default; with no main
-- row, 240). Tracked auras shown as BARS: up to 3 sample bars, 60 px left of the
-- buff row growing up from its bottom edge, as the real build places them (or
-- left of the cast bar when there are no buffs). The drawing is as wide as the
-- farthest of them, so they make the scale smaller: see the hand-in numbers.
-- Same light drawing as the cards: one frame per icon and per bar, made once
-- and reused on every Set; made-up times; nothing read from an aura or a
-- cooldown, nothing saved, no group touched; plain frames, so it works in
-- combat too. The OnUpdate only runs while it is shown, 10 times a second at
-- most, and sets a text only when it changed.
--   local lay = NS.Preview.NewLayout(parent)    lay.frame: place and size it
--   lay:Set{
--     look  = "clean",              a look id (NS.Looks.Get): its icons, bars,
--                                   resource and cast values; or
--     style = { icons =, bars =, res =, cast =, gcd = },
--                                   values the caller passes ("keep my own
--                                   look"): icons / bars as NS.Looks.StyleFor
--                                   gives (iconSize, iconSpacing, border*, font,
--                                   iconFontSize, iconStackSize, width, height,
--                                   spacing, texture, fillColor, classColor...),
--                                   res / cast as in NS.Looks.Get(id).data (a
--                                   missing key takes the game's default);
--     lists = { buffs =, tracked =, main =, utility = },
--                                   each a list of { icon =, name = } (or false:
--                                   a sample icon); an empty or missing list
--                                   draws a few sample icons;
--     show  = { buffs =, tracked =, main =, utility = },
--                                   false hides a list, the rest closes up
--                                   (nil: shown);
--     trackedAs = "icons" | "bars", the Tracked auras card (default "icons");
--     class = nil | false | { n =, color = {r, g, b} },
--                                   nil: the spec's own class resource (none for
--                                   a spec without one); false: none;
--     bars = { class =, power =, cast = },
--                                   booleans; default: what the profile has on
--                                   (and the class bar for this spec), a bar
--                                   that is off is left out and the rows close up;
--     extras = { entries },     the extra resources (entries of Resources.Choices():
--                                   kind "time" | "stacks" | "bar" with id "stagger" /
--                                   "mana" / "doomwinds" (sample of both game versions:
--                                   e.mode "since" | "deck", else NS.DoomWinds.Get().mode),
--                                   name, max, color; "dominion" of kind "points": five segments),
--                                   each one row between
--                                   the cast bar and the class resource, top to bottom:
--                                   time bars (a running bar, name left, time right),
--                                   stacks (segments, entry.max, half lit), Stagger,
--                                   extra mana (a bar in its colour with a number); at
--                                   most 6 time and 6 stacks bars. The rows follow
--                                   the order L.SetResources builds them;
--     castPlace = "above" | "below" | "free",
--                                where the cast bar is drawn (default "above" the
--                                resources): "below" the Utility row, or "free":
--                                by itself at the top with the note "drag it
--                                anywhere", not part of the stack;
--     gcd = true,                   the GCD bar above the cast bar ("above" only), 10
--                                high (Looks.GCDHeight), the look's GCD values;
--     powerColor = {r, g, b},       default the power bar's blue;
--     places = { main =, utility =, buffs =, tracked = },
--                                   (opt-in, T-284) each nil (the row stays in the column)
--                                   or { x =, y = }: the row's centre from the centre of
--                                   the top resource bar (x right, y up, real UI units, the
--                                   style's slot place with relTo "res"). The other rows keep
--                                   their spots (the gap is not closed); the drawing grows
--                                   so nothing is cut. "tracked" only with trackedAs = "bars".
--                                   T-286: an entry may also have row = "main" | "utility" | "buffs" |
--                                   "tracked" (hang from that drawn row's centre instead of the bar) and
--                                   alt = { row =, x =, y = } (used when no resource bar is drawn).
--                                   With no bar and no usable row / alt the row stays in the column;
--     groups = { { key =, display = "icons" | "bars", style =, list =, place = }, ... },
--                                   (opt-in, T-287) the player's extra groups, at most 8: 4 sample icons
--                                   (the icon style `style`) or 2 sample bars (the bar style) each, named
--                                   from `list` ({ name, icon } entries, may be empty). A group with no
--                                   place goes one under the other below the column; `place` is like
--                                   an o.places entry ({ x, y [, row, alt] }). Each is in lay:Rects()
--                                   under its key;
--     grow = { main = { h =, v =, per = }, utility =, buffs =, tracked = { v = }, [group key] = { ... } },
--                                   (opt-in, T-293) how each row grows: h "RIGHT" (starts at the left) |
--                                   "LEFT" (starts at the right) | "CENTER" (as always), v "DOWN" | "UP"
--                                   (first line / first bar at the top | at the bottom), per = icons per
--                                   line (main and the extra icon groups wrap there). Without it every
--                                   row is drawn as it always was;
--     castIcon = true,              (opt-in, T-311: the welcome window) the cast bar's spell icon, from the cast
--                                   values (showIcon, iconRight, iconSize 0 = inside with a divider / > 0 = beside
--                                   the bar, iconDivider): the fill and the name keep clear of it. barTexts draws it
--                                   too. Without either no icon is drawn (cards, Options);
--     barTexts = true,              (opt-in, T-298: the style designer) the cast bar's name and time and each resource
--                                   bar's text stand as the style says (the style's cast values: showName,
--                                   nameSide / nameX / nameY, showTimer...; the res values "<bar>.text", ".textPos",
--                                   ".textX", ".textY", "class.showText", "dominion.count"), a bar with its text off
--                                   draws none, lay:BarTextRects() lists them for dragging. Also honours barW =
--                                   every resource bar's width, castW = the cast bar's (UI units), and the style's
--                                   own heights for the Soul Fragments, Arcane Salvo and Dominion bars;
--     castPos = { x =, y = },       (opt-in, T-291) with castPlace "free": the cast bar's centre from the top
--                                   resource bar's centre (x right, y up, UI units) instead of by itself at
--                                   the top with the note; the GCD bar is not drawn for a free cast bar;
--     textLayout = { icons ={ time =, stacks =, name = }, bars = { ... } },
--                                   (opt-in, T-288) the time, count and name texts of the icons and
--                                   bars stand where THIS layout puts them ({ pos, x, y } entries, the
--                                   shape of NS.db.textLayout) instead of where the profile's does:
--                                   a style's own texts in the style designer. nil: as always;
--     box = { w =, h = },           the pane to fit in (default 510 x 290);
--     k = number,                   the screen factor of the style's sizes (only
--                                   with style = the player's own: the 150-420 limits
--                                   of the bars' width are multiplied by it); default 1;
--     maxScale = 1.3 }
--   lay:Set returns scale, w, h: the scale used (the largest that fits, at most
--   maxScale, the sizes snapped to whole screen pixels at it) and the drawing's
--   size in the box's units (scale applied).
--   lay:Rects()                   -> rects, scale: after Set, the drawn rows { x, y, w, h } (main,
--                                   utility, buffs, tracked; nil when not drawn) and the anchor bar
--                                   (rects.anchor), from the top left of the lay frame's content,
--                                   y down, in the box's units (scale applied)
--   lay:BarRects()                -> rects, scale: after Set, the drawn bars { cast, gcd, class, power, x1.. } (T-291)
--   lay:TextRects()            -> list, scale: with o.textLayout, a sample of each row's texts:
--                                   { row, kind = "icons" | "bars", key = "time" | "stacks" | "name",
--                                   x, y, w, h, region = { x, y, w, h } (what it hangs on) }, as lay:Rects
--   NS.Preview.TextBox(entry, region, w, h) / NS.Preview.SpotCentre(region, value, w, h): where a text
--                                   of a layout entry (or of the position list's `value`) stands
--   NS.Preview.LayoutSize(o)      -> w, h of the same drawing at scale 1
----------------------------------------------------------------------------

local Lay = {}
Lay.__index = Lay

local LAY = { maxScale = 1.3, buffs = 8, util = 8, per = 8, lines = 2, tracked = 3, barOffset = 60, extraMax = 6,
    fitMin = 150, fitMax = 420, defaultBarW = 240,           -- fitMin / fitMax / defaultBarW: as Layouts.lua Fit
    -- the extra bars Resources.Stack() can return as the top one (o.places is measured from it)
    anchorIds = { dominion = true, doomwinds = true, stagger = true, mana = true, souls = true, salvo = true },
    groupMax = 8, groupIcons = 4, groupBars = 2 }          -- o.groups: at most 8, 4 sample icons or 2 bars each
local SAMPLE_N = { buffs = 4, main = 5, util = 3, tracked = 2 }
local NOSHIFT = { x = 0, y = 0 }

-- the class resource of the spec played: segments and colour, as the real class
-- bar draws them (Resources.lua R.ClassSample); a spec without one: nil
local function ClassSegments()
    local R = NS.Resources
    if not (R and R.ClassSample) then return nil end
    local ok, n, color = pcall(R.ClassSample)
    if not ok then NS.Error("previewlayout class sample", n) end
    if ok and type(n) == "number" and type(color) == "table" then return { n = n, color = color } end
    return nil
end

local function PlayerClassColor()
    local _, class = UnitClass("player")
    local c = class and ((C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(class))
        or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]))
    if c then return { c.r, c.g, c.b, 1 } end
    return { 0.30, 0.65, 1.00, 1 }
end

-- a table that answers from t, else from the defaults
local function With(t, defaults)
    return setmetatable({}, { __index = function(_, k)
        local v = t[k]
        if v ~= nil then return v end
        return defaults[k]
    end })
end

-- the four value sets of the look (or of the style the caller passes)
local function Resolve(o)
    local id = o.look or NS.Looks.DEFAULT
    local st = o.style or {}
    local look = NS.Looks.Get(id) or NS.Looks.Get(NS.Looks.DEFAULT)
    local d = look and look.data or {}
    local DEF = NS.DEFAULTS
    local S = {}
    S.icons = st.icons or NS.Looks.StyleFor(id, "icons")
    S.bars = st.bars or NS.Looks.StyleFor(id, "bars")
    S.res = With(st.res or d.res or {}, DEF.resources)
    S.cast = With(st.cast or d.cast or {}, DEF.castbars.cast)
    S.gcd = With(st.gcd or d.gcd or {}, DEF.castbars.gcd)
    return S
end

-- a height from a style that may spell it flat ("power.height") or nested
local function Dim(res, flat, group, key, default)
    local v = res[flat]
    if v == nil and type(res[group]) == "table" then v = res[group][key] end
    return v or default
end

-- The Soul Fragments settings a sample follows: the player's own (NS.db.resources.souls: a
-- look carries none of them), else what the look's values give (the defaults)
local function SoulsCfg(res)
    local t = NS.db and NS.db.resources and NS.db.resources.souls
    if type(t) == "table" then return t end
    local d = res and res.souls
    return type(d) == "table" and d or {}
end
local function SoulsVal(res, key, default)
    local v = SoulsCfg(res)[key]
    if v == nil then return default end
    return v
end

-- The Arcane Salvo settings a sample follows (as SoulsCfg)
local function SalvoCfg(res)
    local t = NS.db and NS.db.resources and NS.db.resources.salvo
    if type(t) == "table" then return t end
    local d = res and res.salvo
    return type(d) == "table" and d or {}
end
local function SalvoVal(res, key, default)
    local v = SalvoCfg(res)[key]
    if v == nil then return default end
    return v
end

-- The Dominion of Argus settings a sample follows: the player's own (NS.db.resources.dominion:
-- a look carries none of them), else what the look's values give (the defaults)
local function DominionCfg(res)
    local t = NS.db and NS.db.resources and NS.db.resources.dominion
    if type(t) == "table" then return t end
    local d = res and res.dominion
    return type(d) == "table" and d or {}
end
local function DominionVal(res, key, default)
    local v = DominionCfg(res)[key]
    if v == nil then return default end
    return v
end

-- the bar's display for a sample: the entry's own (the welcome window's choice before the
-- build), else the profile's setting, else "demons"
local function DominionDisplay(e, res)
    local d = e and e.display
    if d ~= "demons" and d ~= "timer" then d = DominionCfg(res).display end
    return d == "timer" and "timer" or "demons"
end

-- Which of the class resource, the power bar and the cast bar the profile has
-- on, by the conditions the real bars use (Resources.lua R.Stack, Castbars.lua):
-- on in the settings, and for the resources on for this spec. A new profile
-- reads what the defaults turn on. o.bars = { class =, power =, cast = } (booleans)
-- overrides what the caller wants to show regardless.
local function BarsOn(o)
    local db, DEF = NS.db, NS.DEFAULTS
    local function Section(key)
        local t = db and db[key]
        if type(t) == "table" then return t end
        return DEF and DEF[key] or {}
    end
    local res, cb = Section("resources"), Section("castbars")
    local R = NS.Resources
    local function SpecOn(key)
        if not (db and R and R.SpecOn) then return true end
        local ok, on = pcall(R.SpecOn, key)
        if not ok then NS.Error("previewlayout spec on", on) end
        return not ok or on ~= false
    end
    local on = {
        class = type(res.class) == "table" and res.class.enabled and SpecOn("class") and true or false,
        power = type(res.power) == "table" and res.power.enabled and SpecOn("power") and true or false,
        cast = type(cb.cast) == "table" and cb.cast.enabled == true,
    }
    if type(o.bars) == "table" then
        for k in pairs(on) do
            if o.bars[k] ~= nil then on[k] = o.bars[k] and true or false end
        end
    end
    return on
end

-- Everything the drawing needs, in the units of frame f (so its screen pixel is
-- what sizes snap to): the entries of each row, sizes, places (x from the left,
-- y from the top of the drawing), and the drawing's size.
local function Plan(o, S, f)
    local si, sb, res, cast = S.icons, S.bars, S.res, S.cast
    local M = Base(si, f, type(o.textLayout) == "table" and o.textLayout or nil)
    local px, Whole, RowW = M.px, M.Whole, M.RowW
    local show, lists = o.show or {}, o.lists or {}
    local asBars = o.trackedAs == "bars"
    local P = { M = M }
    local function Pick(list, cap)
        local out = {}
        if type(list) == "table" then
            for _, e in ipairs(list) do
                if #out >= cap then break end
                out[#out + 1] = type(e) == "table" and e or false
            end
        end
        return out
    end
    local function Samples(n) local t = {} for i = 1, n do t[i] = false end return t end

    -- T-293 (opt-in, o.grow): the rows grow as the style says; the main row wraps at its own icons per row
    local grow = type(o.grow) == "table" and o.grow or nil
    local perMain = LAY.per
    if grow and type(grow.main) == "table" and type(grow.main.per) == "number" then
        perMain = math.max(1, math.min(20, math.floor(grow.main.per)))
    end
    P.grow, P.perMain = grow, perMain

    local buffsOn, trackedOn = show.buffs ~= false, show.tracked ~= false
    local buffs = {}
    if buffsOn then for _, e in ipairs(Pick(lists.buffs, LAY.buffs)) do buffs[#buffs + 1] = e end end
    if trackedOn and not asBars then
        for _, e in ipairs(Pick(lists.tracked, LAY.buffs)) do
            if #buffs < LAY.buffs then buffs[#buffs + 1] = e end
        end
    end
    if #buffs == 0 and (buffsOn or (trackedOn and not asBars)) then buffs = Samples(SAMPLE_N.buffs) end
    local main, util, tb = {}, {}, {}
    if show.main ~= false then
        main = Pick(lists.main, perMain * LAY.lines)
        if #main == 0 then main = Samples(SAMPLE_N.main) end
    end
    if show.utility ~= false then
        util = Pick(lists.utility, LAY.util)
        if #util == 0 then util = Samples(SAMPLE_N.util) end
    end
    if trackedOn and asBars then
        tb = Pick(lists.tracked, LAY.tracked)
        if #tb == 0 then tb = Samples(SAMPLE_N.tracked) end
    end
    P.buffs, P.main, P.util, P.tb = buffs, main, util, tb

    -- the bars are as wide as the first main row (150-420), else the default
    local line1 = math.min(perMain, #main)
    local mainW = line1 > 0 and RowW(line1, M.iw) or nil
    P.barW = Whole(LAY.defaultBarW)
    -- (the limits follow the screen factor like Layouts.lua Fit: the player's own
    -- style has scaled sizes, o.k; a look is drawn unscaled, so 1)
    local fk = type(o.k) == "number" and o.k >= 1 and o.k or 1
    if mainW and mainW >= LAY.fitMin * fk and mainW <= LAY.fitMax * fk then P.barW = mainW end
    -- T-298 (opt-in, o.barTexts: the style designer): the style's own widths. o.barW: every resource bar's
    -- (and the GCD bar's); o.castW: the cast bar's. Without them the widths are as always.
    P.bt = o.barTexts == true
    P.ci = o.castIcon == true                    -- (T-311) the cast bar's spell icon, as the cast values say
    if P.bt and type(o.barW) == "number" and o.barW > 0 then P.barW = Whole(o.barW) end
    P.castW = (P.bt and type(o.castW) == "number" and o.castW > 0) and Whole(o.castW) or P.barW

    local function Height(s, v, default)
        local b = s.border and math.max(0, math.floor((s.borderSize or 1) + 0.5)) * px or 0
        return math.max(2 * b + px, Whole(v or default))
    end
    P.castH = Height(cast, cast.height, 20)
    -- the GCD bar that follows the cast bar: 10 high, grown with the screen
    -- (Looks.GCDHeight; a look is drawn unscaled, the player's own style at o.k)
    P.gcdH = Height(S.gcd, NS.Looks.GCDHeight(fk), 10)
    P.powerH = Height(res, Dim(res, "power.height", "power", "height", 14), 14)
    local on = BarsOn(o)
    P.on = on
    local cls = o.class
    if cls == nil then cls = ClassSegments() end
    if not on.class then cls = nil end
    if cls then
        local gap = Dim(res, "class.gap", "class", "gap", 1)
        local bp = res.border and res.borderSize or 0
        local _, _, H, segs, segH, top, shared = NS.SegmentRow(f, P.barW, Dim(res, "class.height", "class", "height", 10),
            cls.n or 5, gap, bp)
        P.cls = { n = cls.n or 5, color = cls.color or { 1, 0.82, 0.2 }, H = H, segs = segs, segH = segH, top = top, shared = shared }
    end

    -- the column, top to bottom, a screen pixel between the rows
    -- o.castPlace: "above" the resources (the default), "below" the icons, or
    -- "free": by itself at the top with a note, not part of the stack. o.gcd: the
    -- GCD bar above the cast bar ("above" only). Top to bottom: buffs, GCD bar,
    -- cast bar, class resource, power bar, main icons, Utility (cast bar last when below).
    local castPlace = nil
    if on.cast then
        castPlace = (o.castPlace == "below" or o.castPlace == "free") and o.castPlace or "above"
    end
    P.castPlace = castPlace
    local y = 0
    local function Row(key, h) P[key] = { y = y, h = h }; y = y + h + px end
    -- T-291 (opt-in, o.castPos = { x, y }): a free cast bar at a spot from the top resource bar's centre
    -- instead of by itself at the top with the note; it is placed with the rows below (P.castX, P.rCast.y)
    if castPlace == "free" and type(o.castPos) == "table" and type(o.castPos.x) == "number"
        and type(o.castPos.y) == "number" then
        P.castFreeAt = true
        P.rCast = { y = 0, h = P.castH }
    elseif castPlace == "free" then
        Row("rFree", Whole(12))                       -- the note "drag it anywhere"
        y = y + Whole(2)
        Row("rCast", P.castH)
        y = y + Whole(18)                             -- clear of the stack: it is somewhere by itself
    end
    -- (T-153: the buffs' counts stand above their row, the main and Utility icons' in the
    -- space left over them: M.room)
    if #buffs > 0 then y = y + M.room; Row("rBuffs", M.bh) end
    if castPlace == "above" and o.gcd == true then Row("rGcd", P.gcdH) end
    if castPlace == "above" then Row("rCast", P.castH) end
    -- The extra resources (o.extras, entries of Resources.Choices()), between the cast
    -- bar and the points, in the order L.SetResources builds them: time bars on top,
    -- then the stacks (one bar of segments each), Stagger, extra mana; one row each
    P.xrows = {}
    do
        local xt, xs, xstag, xmana, xdoom, xdom, xsouls, xsalvo = {}, {}, nil, nil, nil, nil, nil, nil
        for _, e in ipairs(type(o.extras) == "table" and o.extras or {}) do
            -- (Dominion of Argus: kind "points" but not the class resource: an extra bar by its id)
            if e.kind == "points" and e.id == "dominion" then xdom = e
            elseif e.kind == "time" and #xt < LAY.extraMax then xt[#xt + 1] = e
            elseif e.kind == "stacks" and #xs < LAY.extraMax then xs[#xs + 1] = e
            elseif e.kind == "bar" and e.id == "doomwinds" then xdoom = e
            elseif e.kind == "bar" and e.id == "stagger" then xstag = e
            elseif e.kind == "bar" and e.id == "mana" then xmana = e
            elseif e.kind == "bar" and e.id == "souls" then xsouls = e
            elseif e.kind == "bar" and e.id == "salvo" then xsalvo = e end
        end
        local function XRow(kind, e, h, geo)
            P.xrows[#P.xrows + 1] = { kind = kind, e = e, y = y, h = h, geo = geo }
            y = y + h + px
        end
        for _, e in ipairs(xt) do XRow("time", e, P.powerH) end
        for _, e in ipairs(xs) do
            local n = math.max(1, math.min(20, math.floor(tonumber(e.max) or 1)))
            local gap = Dim(res, "class.gap", "class", "gap", 1)
            local bp = res.border and res.borderSize or 0
            local _, _, H, segs, segH, top, shared = NS.SegmentRow(f, P.barW, Dim(res, "class.height", "class", "height", 10),
                n, gap, bp)
            XRow("stacks", e, H, { n = n, H = H, segs = segs, segH = segH, top = top, shared = shared })
        end
        -- (Dominion of Argus above Doom Winds, which sits above Stagger and the extra mana:
        -- Resources.lua's order; five segments, one row like a points row)
        if xdom then
            local gap = DominionVal(res, "gap", 3)
            local bp = res.border and res.borderSize or 0
            local segsH = P.bt and Dim(res, "dominion.height", "dominion", "height", 12) or DominionVal(res, "height", 12)
            local timerH = DominionVal(res, "timerHeight", 4)
            local R_ = NS.Resources
            -- "demons" (segments and the strip) or "timer" (the one bar): the entry's own (the
            -- welcome window's click), else the profile's setting
            local display = DominionDisplay(xdom, res)
            if R_ and R_.DominionRow then
                -- the row's TOTAL height (segments + the timer strip under them) is what the stack takes
                local d = R_.DominionRow(f, P.barW, segsH, gap, timerH, bp, display)
                XRow("stacks", xdom, d.H, { n = 5, H = d.H, segs = d.segs, segH = d.segH, top = d.top, shared = d.shared,
                    rowH = d.rowH, timerY = d.timerY, timerH = d.timerH, display = display })
            else
                local _, _, H, segs, segH, top, shared = NS.SegmentRow(f, P.barW, segsH, 5, gap, bp)
                XRow("stacks", xdom, H, { n = 5, H = H, segs = segs, segH = segH, top = top, shared = shared })
            end
        end
        -- (Doom Winds sits above Stagger and the extra mana: Resources.lua's order)
        if xdoom then XRow("bar", xdoom, Height(res, Dim(res, "doomwinds.height", "doomwinds", "height", 12), 12)) end
        if xstag then XRow("bar", xstag, Height(res, Dim(res, "stagger.height", "stagger", "height", 10), 10)) end
        if xmana then XRow("bar", xmana, Height(res, Dim(res, "mana.height", "mana", "height", 10), 10)) end
        -- (Soul Fragments: right above the power bar, below the other extra bars: Resources.lua's order)
        -- (T-298: the style designer draws the style's own heights, not the player's)
        if xsouls then
            XRow("bar", xsouls, Height(res, P.bt and Dim(res, "souls.height", "souls", "height", 12) or SoulsVal(res, "height", 12), 12))
        end
        -- (Arcane Salvo: the same place, right above the class resource: Resources.lua's order)
        if xsalvo then
            XRow("bar", xsalvo, Height(res, P.bt and Dim(res, "salvo.height", "salvo", "height", 12) or SalvoVal(res, "height", 12), 12))
        end
    end
    if P.cls then Row("rClass", P.cls.H) end
    if on.power then Row("rPower", P.powerH) end
    local lines = math.min(LAY.lines, math.ceil(#main / perMain))
    if #main > 0 then Row("rMain", lines * M.ih + (lines - 1) * M.gap) end
    if #util > 0 then Row("rUtil", M.uh) end
    if castPlace == "below" then Row("rCast", P.castH) end
    local colH = math.max(0, y - px)
    local buffsW = #buffs > 0 and RowW(#buffs, M.bw) or 0
    local utilW = #util > 0 and RowW(#util, M.uw) or 0
    -- the bars' width only counts while one of them is drawn
    local barsDrawn = P.rCast or P.rClass or P.rPower or P.rGcd or #P.xrows > 0
    P.colW = math.max(barsDrawn and math.max(P.barW, P.rCast and P.castW or 0) or 0, buffsW, mainW or 0, utilW)
    if P.colW <= 0 then P.colW = P.barW end
    local function CenterX(w) return math.floor((P.colW - w) / (2 * px)) * px end
    P.CenterX = CenterX

    -- tracked bars: the right edge 60 px left of the buffs (or of the cast bar),
    -- the first bar at the bottom edge of the buffs row, the rest above it
    local left, top = 0, 0
    if #tb > 0 then
        P.tbW = Whole(sb.width or 220)
        P.tbH = Height(sb, sb.height, 20)
        P.tbGap = math.floor((sb.spacing or 0) + 0.5) * px
        local total = #tb * P.tbH + (#tb - 1) * P.tbGap
        local right, bottom
        if P.rBuffs then
            right, bottom = CenterX(buffsW) - Whole(LAY.barOffset), P.rBuffs.y + P.rBuffs.h
        else
            -- above the first row that is drawn (the GCD bar, the cast bar when it
            -- is above the resources, else the next one)
            local first = P.rGcd or (castPlace == "above" and P.rCast) or P.xrows[1] or P.rClass or P.rPower or P.rMain
                or P.rUtil
            right, bottom = CenterX(barsDrawn and P.barW or P.colW) - Whole(LAY.barOffset), (first and first.y or 0) - px
        end
        P.tbX, P.tbBottom = right - P.tbW, bottom
        left, top = math.min(0, P.tbX), math.min(0, bottom - total)
    end

    -- o.places (T-284, opt-in: the style designer): a row put somewhere by the player is drawn
    -- at the centre of the top resource bar + { x, y } (x right, y up) instead of in the column.
    -- The other rows keep their own spots (the gap is not closed). P.shift[key] = how far the
    -- row moves from its spot; P.rects = every row's rectangle (before dx / dy), P.anchor the bar's.
    local right, bottom = P.colW, colH
    P.shift, P.rects = {}, {}
    local anchor
    for _, r in ipairs(P.xrows) do
        if r.kind ~= "time" and r.e and LAY.anchorIds[r.e.id] then anchor = r; break end
    end
    anchor = anchor or P.rClass or P.rPower
    if anchor then
        P.anchor = { x = CenterX(P.barW), y = anchor.y, w = P.barW, h = anchor.h }
    end
    -- T-286: a place may hang from another drawn row instead of the bar: places[key].row (a row key),
    -- or, when no resource bar is drawn, places[key].alt = { row =, x =, y = } (the style's fallback)
    local places = type(o.places) == "table" and o.places or nil
    if P.castFreeAt then                          -- (T-291) the free cast bar is placed like a row
        local pl = {}
        for k, v in pairs(places or {}) do pl[k] = v end
        pl.cast = { x = o.castPos.x, y = o.castPos.y }
        places = pl
    end
    local function Snap(v) return NS.SnapPx(v, px) end
    local auto = {}                               -- every drawn row at its own spot in the column
    local function Reg(key, row, w, h, curX, curY)
        if row and w > 0 then auto[key] = { w = w, h = h, x = curX, y = curY } end
    end
    Reg("main", P.rMain, mainW or 0, P.rMain and P.rMain.h or 0, CenterX(mainW or 0), P.rMain and P.rMain.y or 0)
    Reg("utility", P.rUtil, utilW, M.uh, CenterX(utilW), P.rUtil and P.rUtil.y or 0)
    Reg("buffs", P.rBuffs, buffsW, M.bh, CenterX(buffsW), P.rBuffs and P.rBuffs.y or 0)
    if #tb > 0 then
        local total = #tb * P.tbH + (#tb - 1) * P.tbGap
        Reg("tracked", true, P.tbW, total, P.tbX, P.tbBottom - total)
    end
    if P.castFreeAt then Reg("cast", P.rCast, P.castW, P.castH, CenterX(P.castW), -(P.castH + Whole(10))) end
    -- T-287 (opt-in, o.groups): the player's extra groups, 4 sample icons or 2 sample bars each in
    -- their own style, one under the other below the column unless they have a place
    P.groups = {}
    if type(o.groups) == "table" then
        local nextY = colH + Whole(16)
        for _, gd in ipairs(o.groups) do
            if #P.groups >= LAY.groupMax then break end
            if type(gd) == "table" and type(gd.key) == "string" and type(gd.style) == "table" then
                local g = { key = gd.key, display = gd.display == "bars" and "bars" or "icons", style = gd.style,
                    list = Pick(gd.list, 4), place = gd.place }
                g.gr = grow and type(grow[g.key]) == "table" and grow[g.key] or nil       -- (T-293)
                if g.display == "icons" then
                    g.M = Base(gd.style, f, M.tl)
                    g.n, g.iw, g.ih = LAY.groupIcons, g.M.iw, g.M.ih
                    g.per = g.n
                    if g.gr and type(g.gr.per) == "number" then g.per = math.max(1, math.min(g.n, math.floor(g.gr.per))) end
                    local glines = math.ceil(g.n / g.per)
                    g.w, g.h = g.M.RowW(math.min(g.per, g.n), g.iw), glines * g.ih + (glines - 1) * g.M.gap
                else
                    g.n = LAY.groupBars
                    g.bw = Whole(gd.style.width or 220)
                    g.bh = Height(gd.style, gd.style.height, 22)
                    g.bgap = math.floor((gd.style.spacing or 0) + 0.5) * px
                    g.w, g.h = g.bw, g.n * g.bh + (g.n - 1) * g.bgap
                end
                Reg(g.key, true, g.w, g.h, CenterX(g.w), nextY)
                nextY = nextY + g.h + Whole(10)
                P.groups[#P.groups + 1] = g
            end
        end
    end
    -- the rectangle of a row: its spot, or its place from the base it hangs from (a row that
    -- hangs from a row that hangs back, or from one that is not drawn, stays at its spot)
    local function Final(key, seen)
        if P.rects[key] then return P.rects[key] end
        local a = auto[key]
        if not a then return nil end
        local p = places and places[key]
        if not p then
            for _, g in ipairs(P.groups) do
                if g.key == key then p = g.place; break end
            end
        end
        local x, y = a.x, a.y
        if type(p) == "table" and not seen[key] then
            seen[key] = true
            local base, ox, oy
            if type(p.x) == "number" and type(p.y) == "number" then
                if p.row and p.row ~= key and auto[p.row] then
                    base, ox, oy = Final(p.row, seen), p.x, p.y
                elseif not p.row and P.anchor then
                    base, ox, oy = P.anchor, p.x, p.y
                end
            end
            local al = p.alt
            if not base and not p.row and not P.anchor and type(al) == "table" and al.row ~= key and auto[al.row]
                and type(al.x) == "number" and type(al.y) == "number" then
                base, ox, oy = Final(al.row, seen), al.x, al.y
            end
            if base then
                x = Snap(base.x + base.w / 2 + ox - a.w / 2)
                y = Snap(base.y + base.h / 2 - oy - a.h / 2)
                P.shift[key] = { x = x - a.x, y = y - a.y }
            end
        end
        P.rects[key] = { x = x, y = y, w = a.w, h = a.h }
        return P.rects[key]
    end
    for key in pairs(auto) do Final(key, {}) end
    if P.castFreeAt and P.rects.cast then P.rCast.y, P.castX = P.rects.cast.y, P.rects.cast.x end
    do
        local sh = P.shift.tracked
        if sh then P.tbX, P.tbBottom = P.tbX + sh.x, P.tbBottom + sh.y end
    end
    for _, r in pairs(P.rects) do
        left, top = math.min(left, r.x), math.min(top, r.y)
        right, bottom = math.max(right, r.x + r.w), math.max(bottom, r.y + r.h)
    end
    P.dx, P.dy = -left, -top
    P.W, P.H = right + P.dx, bottom + P.dy
    return P
end

-- the drawing's size at scale 1
function PV.LayoutSize(o)
    local P = Plan(o or {}, Resolve(o or {}), UIParent)
    return P.W, P.H
end

function PV.NewLayout(parent)
    local self = setmetatable({ icons = {}, tbars = {}, gbars = {}, act = {} }, Lay)
    local f = CreateFrame("Frame", nil, parent)
    self.frame = f
    self.content = CreateFrame("Frame", nil, f)
    self.content:SetPoint("CENTER")
    self.content:SetSize(1, 1)
    self.cast = NewBar2(self.content)
    self.gcd = NewBar2(self.content)             -- the GCD bar above the cast bar (when asked for)
    self.freeNote = Text(self.content)
    self.freeNote:SetJustifyH("CENTER")
    self.freeNote:SetTextColor(0.62, 0.66, 0.72, 1)
    self.power = NewBar(self.content)
    self.segs = CreateFrame("Frame", nil, self.content)
    self.segs.s = {}
    self.xbars, self.xsegs = {}, {}              -- the extra resources: bars (time, Stagger, mana) and segment rows (stacks)
    self.since = 0
    f:SetScript("OnUpdate", function(_, dt) self:Tick(dt) end)
    return self
end

-- one segment of the class resource (made when first needed)
local function Seg(segs, i)
    local s = segs.s[i]
    if not s then
        s = { edge = segs:CreateTexture(nil, "BACKGROUND"), bg = segs:CreateTexture(nil, "BORDER"),
            fill = segs:CreateTexture(nil, "ARTWORK") }
        segs.s[i] = s
    end
    return s
end

-- n segments in the row's own pixels (as Resources.lua draws): the class resource, or
-- a stacks bar of the extra resources (c: the row's geometry from NS.SegmentRow,
-- k: how many are lit, default 60 %)
-- charge: the spell's charges: k are full and the next one fills up (recharging); Lay:Tick
-- moves it (segs.charge)
-- T-297: a resource bar's own texture (the style's res["key.texture"], or res[key].texture), else the shared
-- res.texture. Nothing but a style from the style designer has one, so the welcome window and the look cards
-- draw as always. ResFor: the same values with that texture (res itself when the bar has none of its own).
local function ResTex(res, key)
    if type(key) ~= "string" then return res.texture end
    local v = res[key .. ".texture"]
    if v == nil and type(res[key]) == "table" then v = res[key].texture end
    if type(v) == "string" and v ~= "" then return v end
    return res.texture
end
local function ResFor(res, key)
    local tex = ResTex(res, key)
    if tex == res.texture then return res end
    return setmetatable({ texture = tex }, { __index = res })
end

local function StyleSegs(segs, c, barW, res, px, k, charge)
    local bp = res.border and math.max(0, math.floor((res.borderSize or 1) + 0.5)) * px or 0
    segs.charge = nil
    local b = c.shared and 0 or bp
    k = k or math.max(1, math.ceil(c.n * 0.6))
    local tex, bgTex = NS.Media.Fetch("statusbar", res.texture), NS.Media.Fetch("statusbar", res.bgTexture)
    segs:SetSize(barW, c.H)
    for i = 1, c.n do
        local sg, seg = Seg(segs, i), c.segs[i]
        local x, w = seg.x, seg.w
        sg.edge:ClearAllPoints()
        sg.edge:SetPoint("TOPLEFT", segs, "TOPLEFT", x, -c.top)
        sg.edge:SetSize(w, c.segH)
        if b > 0 then
            sg.edge:SetColorTexture(unpack(res.borderColor or { 0, 0, 0, 1 }))
            sg.edge:Show()
        else
            sg.edge:Hide()
        end
        for _, t in ipairs({ sg.bg, sg.fill }) do
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", sg.edge, "TOPLEFT", b, -b)
            t:SetPoint("BOTTOMRIGHT", sg.edge, "BOTTOMRIGHT", -b, b)
        end
        sg.bg:SetTexture(bgTex)
        sg.bg:SetVertexColor(unpack(res.bgColor or { 0, 0, 0, 0.6 }))
        sg.bg:Show()
        sg.fill:SetTexture(tex)
        sg.fill:SetVertexColor(c.color[1], c.color[2], c.color[3], 1)
        sg.fill:SetShown(i <= k)
        if charge and i == k + 1 then
            sg.fill:Show()
            segs.charge = { sg = sg, edge = sg.edge, w = math.max(px, w - 2 * b), b = b, px = px }
        end
    end
    for i = c.n + 1, #segs.s do
        local sg = segs.s[i]
        sg.edge:Hide(); sg.bg:Hide(); sg.fill:Hide()
    end
    if c.shared and bp > 0 then
        -- gap 0: one border round the whole row (the segments only, not the timer strip under them)
        segs.outer = segs.outer or segs:CreateTexture(nil, "BACKGROUND", nil, -1)
        segs.outer:SetColorTexture(unpack(res.borderColor or { 0, 0, 0, 1 }))
        segs.outer:ClearAllPoints()
        if c.rowH then
            segs.outer:SetPoint("TOPLEFT", segs, "TOPLEFT", 0, 0)
            segs.outer:SetSize(barW, c.rowH)
        else
            segs.outer:SetAllPoints(segs)
        end
        segs.outer:Show()
    elseif segs.outer then
        segs.outer:Hide()
    end
end

-- a sample bar's text: a font, a size and a place at the left or right end
local function BarText(fs, name, size, outline, side, px, width)
    SetFont(fs, name, size, outline)
    fs:ClearAllPoints()
    fs:SetPoint(side, fs:GetParent(), side, side == "LEFT" and 4 * px or -4 * px, 0)
    fs:SetWordWrap(false)
    if width then fs:SetWidth(width) end
end

-- T-298 (the style designer, o.barTexts): a text of a sample bar placed as the real bars do (Resources.lua,
-- Castbars.lua PlaceText): pos LEFT | RIGHT | CENTER (4 in from the edge, `inset` more for a border), ABOVE,
-- OUTLEFT, OUTRIGHT; dx, dy the nudge (y up). The text has its font and string already. Returns the box it
-- covers from the bar's top left (y down): x, y, w, h.
local function PlaceBT(fs, bar, bw, bh, pos, dx, dy, inset)
    local tw, th = fs:GetStringWidth(), fs:GetStringHeight()
    if not (type(tw) == "number" and tw > 0) then tw = 12 end
    if not (type(th) == "number" and th > 0) then th = 12 end
    fs:ClearAllPoints()
    fs:SetWidth(0)
    local x, y = bw / 2 + dx - tw / 2, bh / 2 - dy - th / 2
    if pos == "LEFT" then
        fs:SetPoint("LEFT", bar, "LEFT", 4 + inset + dx, dy)
        fs:SetJustifyH("LEFT")
        x = 4 + inset + dx
    elseif pos == "RIGHT" then
        fs:SetPoint("RIGHT", bar, "RIGHT", -(4 + inset) + dx, dy)
        fs:SetJustifyH("RIGHT")
        x = bw - 4 - inset + dx - tw
    elseif pos == "ABOVE" then
        fs:SetPoint("BOTTOM", bar, "TOP", dx, 3 + dy)
        fs:SetJustifyH("CENTER")
        y = -(3 + dy) - th
    elseif pos == "OUTRIGHT" then
        fs:SetPoint("LEFT", bar, "RIGHT", 4 + dx, dy)
        fs:SetJustifyH("LEFT")
        x = bw + 4 + dx
    elseif pos == "OUTLEFT" then
        fs:SetPoint("RIGHT", bar, "LEFT", -4 + dx, dy)
        fs:SetJustifyH("RIGHT")
        x = -4 + dx - tw
    else
        fs:SetPoint("CENTER", bar, "CENTER", dx, dy)
        fs:SetJustifyH("CENTER")
    end
    return x, y, tw, th
end

-- (T-302 / T-311) the cast bar's spell icon as Castbars.lua draws it: inside the border (iconSize 0: a
-- square the bar's inner height, left or right, with a divider line) or its own square beside the bar.
-- cb: the sample cast bar (StyleBar has just set its bg and fill), crb the border, innerW StyleBar's inner
-- width, iconTex the spell's icon. An inside icon shortens cb.innerW and the fill and bg start (or end)
-- after the icon and divider, so the animated fill never leaves the bar (T-304). Returns iconL, iconR: how
-- much of the bar's left / right inside the icon takes (the texts keep clear of it). Called only by the
-- drawings that ask for it (o.barTexts, o.castIcon); the others hide cb.icon.
local function CastIcon(cb, cast, castW, castH, px, crb, innerW, iconTex)
    local iconL, iconR = 0, 0
    if not cb.icon then
        cb.icon = cb:CreateTexture(nil, "ARTWORK", nil, 2)
        cb.iconDiv = cb:CreateTexture(nil, "ARTWORK", nil, 3)
    end
    cb.iconDiv:Hide()
    if cast.showIcon == false then
        cb.icon:Hide()
        return 0, 0
    end
    local right = cast.iconRight == true
    local inner = math.max(px, castH - 2 * crb)
    local isz = tonumber(cast.iconSize) or 0
    cb.icon:SetTexture(iconTex or SAMPLE.icon)
    cb.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    cb.icon:ClearAllPoints()
    if isz <= 0 then
        local div = cast.iconDivider ~= false and crb or 0
        local off = inner + div
        cb.icon:SetSize(inner, inner)
        cb.icon:SetPoint(right and "TOPRIGHT" or "TOPLEFT", cb, right and "TOPRIGHT" or "TOPLEFT",
            right and -crb or crb, -crb)
        cb.bg:ClearAllPoints()
        cb.fill:ClearAllPoints()
        if right then
            cb.bg:SetPoint("TOPLEFT", crb, -crb)
            cb.bg:SetPoint("BOTTOMRIGHT", -(crb + off), crb)
            cb.fill:SetPoint("TOPLEFT", crb, -crb)
            cb.fill:SetPoint("BOTTOMLEFT", crb, crb)
        else
            cb.bg:SetPoint("TOPLEFT", crb + off, -crb)
            cb.bg:SetPoint("BOTTOMRIGHT", -crb, crb)
            cb.fill:SetPoint("TOPLEFT", crb + off, -crb)
            cb.fill:SetPoint("BOTTOMLEFT", crb + off, crb)
        end
        -- (T-304) the fill's room is what the icon leaves: Tick grows it to innerW, so that is shortened too
        cb.innerW = math.max(px, innerW - off)
        cb.fill:SetWidth(math.max(px, math.floor(cb.innerW * 0.5 / px + 0.5) * px))
        if div > 0 then
            local bc = cast.borderColor or { 0, 0, 0, 1 }
            cb.iconDiv:SetColorTexture(bc[1], bc[2], bc[3], bc[4] or 1)
            cb.iconDiv:ClearAllPoints()
            cb.iconDiv:SetPoint("TOPLEFT", cb, "TOPLEFT", right and (castW - crb - off) or (crb + inner), -crb)
            cb.iconDiv:SetSize(div, inner)
            cb.iconDiv:Show()
        end
        if right then iconR = off else iconL = off end
    else
        local size = math.max(px, isz - 2 * crb)
        cb.icon:SetSize(size, size)
        if right then cb.icon:SetPoint("LEFT", cb, "RIGHT", crb + px, 0)
        else cb.icon:SetPoint("RIGHT", cb, "LEFT", -(crb + px), 0) end
    end
    cb.icon:Show()
    return iconL, iconR
end

-- the sample text of a resource bar by its mode (nil: the text is off): the same strings the Resources
-- page's sample uses ("85", "3", "62%", "12.3K", "32 / 50", "12 / 30")
-- (T-372) the card texts come from the owner, Resources.SampleText, so they read like the real bars
-- ("85  85%"): { value, max } of each bar's sample; the fixed strings below stay as the fallback
local RES_SAMPLE_AMOUNT = { power = { 85, 100 }, mana = { 31000, 50000 }, stagger = { 12300, 32400 },
    souls = { 32, 50 }, salvo = { 12, 30 } }
local function ResSample(key, mode)
    if key == "class" then return mode == true and "3" or nil end
    if mode == "none" then return nil end
    local R_, amount = NS.Resources, RES_SAMPLE_AMOUNT[key]
    if amount and R_ and R_.SampleText then
        local ok, txt = pcall(R_.SampleText, key, amount[1], amount[2], { text = mode })
        if not ok then NS.Error("previewlayout sample text", txt) end
        if ok and type(txt) == "string" and txt ~= "" then return txt end
    end
    if key == "power" then
        if mode == "percent" then return "85%" elseif mode == "both" then return "85 (85%)" end
        return "85"
    elseif key == "mana" then
        if mode == "value" then return "31K" elseif mode == "both" then return "31K (62%)" end
        return "62%"
    elseif key == "stagger" then
        if mode == "percent" then return "38%" elseif mode == "both" then return "12.3K (38%)" end
        return "12.3K"
    elseif key == "souls" then
        return mode == "value" and "32" or "32 / 50"
    elseif key == "salvo" then
        return mode == "value" and "12" or "12 / 30"
    end
    return nil
end

-- The Dominion of Argus sample: five segments (the same NS.SegmentRow as the points row): the
-- first at 35 %, the second at 80 %, the third half filled in a dim colour (one more Hand of
-- Gul'dan brings a demon), the fourth and fifth empty; under them a strip of its own (the same
-- background and border as a segment, the bar's texture, in gold) filled to 60 % (the portal
-- time), and "2" on the right, centred on the segments. The colours are the defaults of Core.lua.
local DOM_FILL, DOM_PORTAL, DOM_COUNT = { 0.35, 0.8, 0.5 }, 0.6, "2"
local DOM_COLOR, DOM_TIMER_COLOR = { 0.58, 0.85, 0.25, 1 }, { 1.00, 0.70, 0.20, 1 }

-- the pooled row goes to another resource: its strip and number are hidden
local function HideDominion(sf)
    for _, t in ipairs({ "tedge", "tbg", "tfill" }) do
        if sf[t] then sf[t]:Hide() end
    end
    if sf.dnum then sf.dnum:Hide() end
    if sf.dleft then sf.dleft:Hide() end
end

-- the "timer" display's sample: seconds left on the left, demons summoned on the right
local DOM_TIMER_LEFT, DOM_SUMMONED = "9.0", "5"

local function DominionDraw(sf, geo, e, barW, res, px, nx, ny, noNum, count)
    nx, ny = nx or 0, ny or 0                     -- (T-298: the number's nudge, y up; noNum: the number is hidden)
    local display = geo.display == "timer" and "timer" or "demons"
    local col = e.color or DOM_COLOR
    geo.color = col
    local bp = res.border and math.max(0, math.floor((res.borderSize or 1) + 0.5)) * px or 0
    if display == "timer" then
        -- one bar: no segments and no shared outline left over from the pooled row
        for _, sg in ipairs(sf.s) do sg.edge:Hide(); sg.bg:Hide(); sg.fill:Hide() end
        if sf.outer then sf.outer:Hide() end
        sf.charge = nil
        sf:SetSize(barW, geo.H)
    else
        StyleSegs(sf, geo, barW, res, px, 0)             -- (no segment lit: filled by hand below)
        local b = geo.shared and 0 or bp
        for i, frac in ipairs(DOM_FILL) do
            local sg, seg = sf.s[i], geo.segs[i]
            if sg and seg then
                local fw = math.max(px, math.floor(math.max(px, seg.w - 2 * b) * frac / px + 0.5) * px)
                sg.fill:ClearAllPoints()
                sg.fill:SetPoint("TOPLEFT", sg.edge, "TOPLEFT", b, -b)
                sg.fill:SetPoint("BOTTOMRIGHT", sg.edge, "BOTTOMLEFT", b + fw, b)
                sg.fill:SetVertexColor(col[1], col[2], col[3], i == 3 and 0.45 or 1)
                sg.fill:Show()
            end
        end
    end
    -- the timer strip under the segments: its own border and background like a segment's
    local pc = e.colorTimer or DominionVal(res, "colorTimer", DOM_TIMER_COLOR)
    local tY, tH = geo.timerY, geo.timerH
    if tY and tH and tH > 0 then
        if not sf.tedge then
            sf.tedge = sf:CreateTexture(nil, "BACKGROUND")
            sf.tbg = sf:CreateTexture(nil, "BORDER")
            sf.tfill = sf:CreateTexture(nil, "ARTWORK")
        end
        sf.tedge:ClearAllPoints()
        sf.tedge:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -tY)
        sf.tedge:SetSize(barW, tH)
        if bp > 0 then
            sf.tedge:SetColorTexture(unpack(res.borderColor or { 0, 0, 0, 1 }))
            sf.tedge:Show()
        else
            sf.tedge:Hide()
        end
        for _, t in ipairs({ sf.tbg, sf.tfill }) do
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", sf.tedge, "TOPLEFT", bp, -bp)
        end
        local innerW, innerH = math.max(px, barW - 2 * bp), math.max(px, tH - 2 * bp)
        sf.tbg:SetSize(innerW, innerH)
        sf.tbg:SetTexture(NS.Media.Fetch("statusbar", res.bgTexture))
        sf.tbg:SetVertexColor(unpack(res.bgColor or { 0, 0, 0, 0.6 }))
        sf.tbg:Show()
        sf.tfill:SetSize(math.max(px, math.floor(innerW * DOM_PORTAL / px + 0.5) * px), innerH)
        sf.tfill:SetTexture(NS.Media.Fetch("statusbar", res.texture))
        sf.tfill:SetVertexColor(pc[1], pc[2], pc[3], pc[4] or 1)
        sf.tfill:Show()
    else
        HideDominion(sf)
    end
    if not sf.dnum then
        sf.dnum = Text(sf)
        sf.dnum:SetTextColor(1, 1, 1, 1)
    end
    SetFont(sf.dnum, res.font, res.fontSize or 12, res.outline)
    sf.dnum:ClearAllPoints()
    if display == "timer" then
        -- the portal's seconds on the left, the demons summoned on the right, both on the one bar
        if not sf.dleft then
            sf.dleft = Text(sf)
            sf.dleft:SetTextColor(1, 1, 1, 1)
        end
        SetFont(sf.dleft, res.font, res.fontSize or 12, res.outline)
        sf.dleft:ClearAllPoints()
        sf.dleft:SetPoint("LEFT", sf, "TOPLEFT", 4 * px, -(geo.H / 2))
        sf.dleft:SetText(DOM_TIMER_LEFT)
        sf.dleft:Show()
        sf.dnum:SetPoint("RIGHT", sf, "TOPRIGHT", -4 * px + nx, -(geo.H / 2) + ny)
        sf.dnum:SetText(DOM_SUMMONED)
    else
        if sf.dleft then sf.dleft:Hide() end
        -- (centred on the segments, not on the whole row with the strip)
        sf.dnum:SetPoint("RIGHT", sf, "TOPRIGHT", -4 * px + nx, -((geo.rowH or geo.H) / 2) + ny)
        -- the number as set in the options: 2 active of 5 summoned, certain
        local txt = DOM_COUNT
        local R_ = NS.Resources
        if R_ and R_.DominionText then
            local cfg = {}
            for k, v in pairs(DominionCfg(res)) do cfg[k] = v end
            cfg.display = "demons"                       -- (this sample is the demons display, whatever the setting)
            if count then cfg.count = count end          -- (T-298: the style's own)
            local ok, t = pcall(R_.DominionText, cfg, 2, 5, true)
            if not ok then NS.Error("previewlayout dominion text", t) end
            if ok and type(t) == "string" then txt = t end
        end
        sf.dnum:SetText(txt)
    end
    sf.dnum:SetShown(not noNum)
end

-- The Doom Winds sample. "since" (12.2): 34 of 100 stacks since the last proc, marks at 20 and
-- 60, "~36%". "deck" (live): 412 of 600 cards left, 2 of 3 procs left lit in the middle, and
-- the chance of a proc within the 10 stacks spent, as the real bar works it out (the exact draw
-- without putting back): 1 - product of (N - K - i) / (N - i) over the stacks, N cards left, K procs
-- left = 4.8% for 412 / 2 / 10.
local DOOM_SINCE, DOOM_SINCE_PCT = 34, "~36%"
local DOOM_DECK, DOOM_LEFT, DOOM_PROCS, DOOM_PROCS_ALL, DOOM_SPENT = 600, 412, 2, 3, 10
local function DoomDeckChance(n, k, stacks)
    local none = 1
    for i = 0, stacks - 1 do none = none * math.max(0, n - k - i) / (n - i) end
    return 1 - none
end
local DOOM_DECK_PCT = string.format("%.1f%%", 100 * DoomDeckChance(DOOM_LEFT, DOOM_PROCS, DOOM_SPENT))

-- which sample: the entry's own mode (a caller may set it), else the game version's
-- (NS.DoomWinds.Get().mode, may be missing), else the live deck
local function DoomMode(e)
    if e and (e.mode == "since" or e.mode == "deck") then return e.mode end
    local D = NS.DoomWinds
    local ok, g = pcall(function() return D and D.Get and D.Get() end)
    if not ok then NS.Error("previewlayout doom mode", g) end
    if ok and type(g) == "table" and g.mode == "since" then return "since" end
    if not D and NS.Resources and NS.Resources.DoomMode then return NS.Resources.DoomMode() end   -- (T-530) file not loaded
    return "deck"
end

local function HideDoom(bf)
    for _, t in ipairs(bf.dwMarks or {}) do t:Hide() end
    for _, t in ipairs(bf.dwSq or {}) do t:Hide() end
end

-- the marks / squares and the two texts of the sample bar bf (inner width `inner`, border rb)
local function DoomDraw(bf, mode, rb, inner, h, px)
    if not bf.dwMarks then
        bf.dwMarks, bf.dwSq = {}, {}
        for i = 1, 2 do bf.dwMarks[i] = bf:CreateTexture(nil, "OVERLAY") end
        for i = 1, DOOM_PROCS_ALL do bf.dwSq[i] = bf:CreateTexture(nil, "OVERLAY") end
    end
    HideDoom(bf)
    if mode == "since" then
        bf.left:SetText(tostring(DOOM_SINCE))
        bf.right:SetText(DOOM_SINCE_PCT)
        for i, at in ipairs({ 20, 60 }) do
            local t = bf.dwMarks[i]
            t:SetColorTexture(1, 1, 1, 0.8)
            t:SetSize(px, math.max(px, h - 2 * rb))
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", bf, "TOPLEFT", rb + math.floor(inner * at / 100 / px) * px, -rb)
            t:Show()
        end
    else
        bf.left:SetText(tostring(DOOM_LEFT))
        bf.right:SetText(DOOM_DECK_PCT)
        local sq = math.max(2 * px, math.floor(math.max(1, h - 2 * rb) * 0.5 / px) * px)
        local gap = 2 * px
        local total = DOOM_PROCS_ALL * sq + (DOOM_PROCS_ALL - 1) * gap
        local x0 = rb + math.floor((inner - total) / (2 * px)) * px
        for i = 1, DOOM_PROCS_ALL do
            local t = bf.dwSq[i]
            if i <= DOOM_PROCS then t:SetColorTexture(1, 1, 1, 0.95) else t:SetColorTexture(0, 0, 0, 0.55) end
            t:SetSize(sq, sq)
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", bf, "TOPLEFT", x0 + (i - 1) * (sq + gap), -(math.floor((h - sq) / (2 * px)) * px))
            t:Show()
        end
    end
end

-- the fill of a draining / filling sample bar and its time text, set only when
-- they change. slot: { len, off, up = fills up, castText = one decimal }
local function TickBar(f, slot, now)
    local span = slot.len + (slot.gap or 2)
    local t = (now + slot.off) % span
    local running = t < slot.len
    local frac = 0
    local text = ""
    if running then
        frac = slot.up and t / slot.len or (slot.len - t) / slot.len
        local left = slot.len - t
        text = slot.castText and string.format("%.1f", left) or NS.TimeString("mmss", left)
        if slot.noText then text = "" end
    end
    local steps = math.floor(f.innerW * frac / f.px + 0.5)
    local sig = steps .. "|" .. text
    if f.sig == sig then return end
    f.sig = sig
    if steps > 0 then
        f.fill:SetWidth(steps * f.px)
        f.fill:SetTexCoord(0, math.min(1, steps * f.px / f.innerW), 0, 1)
        f.fill:Show()
    else
        f.fill:Hide()
    end
    if not slot.noText then f.right:SetText(text) end   -- (a bar with no text is never written to)
end

-- T-288: where a text stands (a layout entry { pos, x, y }, Display.PlaceText's rules) against a region
-- r = { x, y, w, h } (from the top left, y down): the text's tw x th box, same units
local function TextBox(e, r, tw, th)
    local pos = tostring(e.pos or "CENTER"):gsub("^ICON:", "")
    local x, y = e.x or 0, e.y or 0
    local l, t, rr, bt = r.x, r.y, r.x + r.w, r.y + r.h
    local above, below = pos:match("^ABOVE(.*)$"), pos:match("^BELOW(.*)$")
    local function Side(side)
        if side == "LEFT" then return l + x end
        if side == "RIGHT" then return rr + x - tw end
        return (l + rr) / 2 + x - tw / 2
    end
    if above then return { x = Side(above), y = t - (y + 2) - th, w = tw, h = th } end
    if below then return { x = Side(below), y = bt - (y - 2), w = tw, h = th } end
    if pos == "OUTLEFT" then return { x = l + x - 2 - tw, y = (t + bt) / 2 - y - th / 2, w = tw, h = th } end
    if pos == "OUTRIGHT" then return { x = rr + x + 2, y = (t + bt) / 2 - y - th / 2, w = tw, h = th } end
    local hx = pos:find("LEFT") and 0 or (pos:find("RIGHT") and 1 or 0.5)
    local hy = pos:find("TOP") and 0 or (pos:find("BOTTOM") and 1 or 0.5)
    return { x = l + hx * r.w + x - hx * tw, y = t + hy * r.h - y - hy * th, w = tw, h = th }
end
PV.TextBox = TextBox

-- T-288: the position list's spot nearest a point, for the style designer's text drag (the same maths
-- as the group previews' snap): region = { x, y, w, h } of what the text hangs on, value a position
-- ("TOPLEFT", "ABOVERIGHT", "OUTLEFT", ...), tw x th the text's box. Returns the box's centre.
function PV.SpotCentre(region, value, tw, th)
    local b = TextBox({ pos = value, x = 0, y = 0 }, region, tw, th)
    return b.x + tw / 2, b.y + th / 2
end

function Lay:Set(o)
    o = o or {}
    local S = Resolve(o)
    local box = o.box or {}
    local boxW, boxH = box.w or 510, box.h or 290
    local c = self.content
    -- the largest scale that fits, then checked at that scale (sizes snap to
    -- whole screen pixels there, so a row can come out a pixel or two wider)
    local W1, H1 = PV.LayoutSize(o)
    local scale = math.min(o.maxScale or LAY.maxScale, boxW / math.max(1, W1), boxH / math.max(1, H1))
    scale = math.max(0.2, math.floor(scale * 100) / 100)
    c:SetScale(scale)
    local P = Plan(o, S, c)
    for _ = 1, 8 do
        if (P.W * scale <= boxW + 0.01 and P.H * scale <= boxH + 0.01) or scale <= 0.2 then break end
        scale = math.max(0.2, scale * 0.97)
        c:SetScale(scale)
        P = Plan(o, S, c)
    end
    self.scale = scale
    local M, si, res, cast, sb = P.M, S.icons, S.res, S.cast, S.bars
    local px = M.px
    self.desat = si.iconDesaturate ~= false
    local fsz, ssz = NS.FontSize(si, "icons"), NS.StackSize(si, "icons")
    c:SetSize(math.max(1, P.W), math.max(1, P.H))

    -- icons: one frame each, taken in order from the pool, the rest hidden
    wipe(self.act)
    local used = 0
    -- T-288 (o.textLayout): the samples the texts' hit rectangles come from (lay:TextRects)
    local TLY = type(o.textLayout) == "table" and o.textLayout or nil
    local samples, curRow = {}, nil
    -- a sample bar's texts stand where the layout puts them (name, time, a stack count of 3), and the
    -- bar is a sample of its row for the hit rectangles; with no layout of its own: as they always were
    local function BarTexts(b, st, x, y, w, h, row, record)
        if not TLY then
            if b.stk then b.stk:Hide() end
            return
        end
        if record then samples[#samples + 1] = { kind = "bars", row = row, x = x, y = y, w = w, h = h, st = st } end
        local L = TLY.bars
        if type(L) ~= "table" then return end
        if not b.stk then
            b.stk = Text(b)
            b.stk:SetTextColor(1, 1, 1, 1)
        end
        SetFont(b.stk, st.font, st.stackSize or 13, st.outline)
        -- (T-666) "after the name": the count hangs from the name's text end, in brackets, as a real bar draws it
        local after = type(L.stacks) == "table" and L.stacks.pos == "AFTERNAME"
        b.stk:SetText(after and "(3)" or "3")
        b.stk:Show()
        local D_ = NS.Display
        if type(L.name) == "table" then D_.PlaceText(b.left, b, L.name) end
        if type(L.time) == "table" then D_.PlaceText(b.right, b, L.time) end
        if type(L.stacks) == "table" then D_.PlaceText(b.stk, after and b.left or b, L.stacks) end
    end
    local function Icon(e, w, h, x, y, slot, aura, gsi, gM)
        if TLY then
            samples[#samples + 1] = { kind = "icons", row = curRow, x = x, y = y, w = w, h = h, slot = slot,
                si = gsi or si, M = gM or M, aura = aura }
        end
        used = used + 1
        local f = self.icons[used]
        if not f then
            f = NewIcon(c)
            self.icons[used] = f
        end
        f:Show()
        f:SetSize(w, h)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", c, "TOPLEFT", x, -y)
        StyleIcon(f, gsi or si, gM or M, w, h, e or SAMPLE, fsz, ssz, aura)
        f.slot = slot
        self.act[#self.act + 1] = f
    end
    -- T-293 (o.grow, opt-in): icon i (1-based) of n in a row that grows as gr says ({ h = "RIGHT" | "LEFT" |
    -- "CENTER", v = "DOWN" | "UP" }, per = icons per line): its x from the row's left, and its line (0 = the
    -- top one). RIGHT starts at the left, LEFT at the right, CENTER keeps every line centred; UP puts the
    -- first line at the bottom.
    local function IconAt(gr, i, n, per, iw, GM)
        local line = math.floor((i - 1) / per)
        local k = (i - 1) % per
        local full = GM.RowW(math.min(per, n), iw)
        local x
        if gr.h == "LEFT" then
            x = full - iw - k * (iw + GM.gap)
        elseif gr.h == "CENTER" then
            x = math.floor((full - GM.RowW(math.min(per, n - line * per), iw)) / (2 * px)) * px + k * (iw + GM.gap)
        else
            x = k * (iw + GM.gap)
        end
        if gr.v == "UP" then line = math.ceil(n / per) - 1 - line end
        return x, line
    end
    local function Row(list, row, iw, ih, kind)
        local n = #list
        local per = kind == "main" and P.perMain or LAY.per
        local gr = P.grow and P.grow[kind == "util" and "utility" or kind]
        if type(gr) ~= "table" then gr = nil end
        for i, e in ipairs(list) do
            local line = math.floor((i - 1) / per)
            local inLine = math.min(per, n - line * per)
            local k = (i - 1) % per
            local sh = P.shift[kind == "util" and "utility" or kind] or NOSHIFT
            local x = P.dx + P.CenterX(M.RowW(inLine, iw)) + k * (iw + M.gap) + sh.x
            if gr then
                local ox
                ox, line = IconAt(gr, i, n, per, iw, M)
                x = P.dx + P.CenterX(M.RowW(math.min(per, n), iw)) + sh.x + ox
            end
            -- (the room between lines is the buff row's alone: T-154)
            local y = P.dy + row.y + sh.y + line * (ih + M.gap + (kind == "buffs" and M.room or 0))
            local slot
            if kind == "buffs" then
                slot = { aura = true, len = 14 + (i * 5) % 11, off = i * 2.3, stacks = i == 2 or i == 5 }
            elseif kind == "main" then
                -- (a charge count on the third icon: inside its top right)
                slot = i == 1 and { ready = true } or { len = 5 + (i * 7) % 11, off = i * 1.9, stacks = i == 3 }
            else
                slot = i == 2 and { ready = true } or { len = 6 + (i * 5) % 9, off = i * 2.7 }
            end
            Icon(e, iw, ih, x, y, slot, kind == "buffs")
        end
    end
    curRow = "buffs"
    if P.rBuffs then Row(P.buffs, P.rBuffs, M.bw, M.bh, "buffs") end
    curRow = "main"
    if P.rMain then Row(P.main, P.rMain, M.iw, M.ih, "main") end
    curRow = "utility"
    if P.rUtil then Row(P.util, P.rUtil, M.uw, M.uh, "util") end
    -- T-287: the extra icon groups (o.groups), each in its own style, at its rectangle
    for _, g in ipairs(P.groups) do
        local r = P.rects[g.key]
        if g.display == "icons" and r then
            curRow = g.key
            for k = 1, g.n do
                local gx, gy = (k - 1) * (g.iw + g.M.gap), 0
                if g.gr then                              -- (T-293) as the group grows
                    local line
                    gx, line = IconAt(g.gr, k, g.n, g.per, g.iw, g.M)
                    gy = line * (g.ih + g.M.gap)
                end
                Icon(g.list[k], g.iw, g.ih, P.dx + r.x + gx, P.dy + r.y + gy,
                    { len = 6 + (k * 5) % 9, off = k * 2.7 }, false, g.style, g.M)
            end
        end
    end
    for i = used + 1, #self.icons do self.icons[i]:Hide() end

    -- T-298 (o.barTexts, opt-in: the style designer): the texts of the cast bar and of every resource bar stand
    -- as the style says (shown or not, side, size, nudge) and are recorded as hit rectangles (lay:BarTextRects)
    local btexts, BT = {}, nil
    if P.bt then
        local function Nudge(v) return type(v) == "number" and math.max(-100, math.min(100, v)) or 0 end
        local function RVal(key, field, default)
            local v = res[key .. "." .. field]
            if v == nil and type(res[key]) == "table" then v = res[key][field] end
            if v == nil then return default end
            return v
        end
        -- one resource bar's text: bar = its frame, r = its rectangle (content units), text = nil hides it
        BT = function(key, fs, bar, r, text, rb)
            if text == nil then fs:Hide() return end
            local size = key == "class" and RVal("class", "fontSize", nil) or nil
            SetFont(fs, res.font, size or res.fontSize or 12, res.outline)
            fs:SetText(text)
            local bx, by, tw, th = PlaceBT(fs, bar, r.w, r.h, RVal(key, "textPos", "CENTER"),
                Nudge(RVal(key, "textX", 0)), Nudge(RVal(key, "textY", 0)), rb or 0)
            fs:Show()
            btexts[#btexts + 1] = { bar = key, part = "text", x = r.x + bx, y = r.y + by, w = tw, h = th,
                region = { x = r.x, y = r.y, w = r.w, h = r.h } }
        end
        self.RVal, self.Nudge = RVal, Nudge
    end

    -- cast bar: the look's cast values; the name is the first main spell's
    local cb = self.cast
    if P.rCast then
        local ccolor = cast.classColor and PlayerClassColor() or cast.color or { 0.9, 0.73, 0.27, 1 }
        cb:Show()
        cb:SetSize(P.castW, P.castH)
        cb:ClearAllPoints()
        local castX, castY = P.dx + (P.castX or P.CenterX(P.castW)), P.dy + P.rCast.y
        cb:SetPoint("TOPLEFT", c, "TOPLEFT", castX, -castY)
        local crb, innerW = StyleBar(cb, P.castW, P.castH, px, { border = cast.border, borderSize = cast.borderSize,
            borderColor = cast.borderColor, bgTexture = cast.bgTexture, bgColor = cast.bgColor, texture = cast.texture,
            color = ccolor, fill = 0.5 })
        cb.innerW, cb.px = innerW, px
        local first = P.main[1]
        local nameText = first and first.name or "Casting"
        if P.bt then
            local Nudge = self.Nudge
            local cr = { x = castX, y = castY, w = P.castW, h = P.castH }
            local showName, showTimer = cast.showName ~= false, cast.showTimer ~= false
            local nside, tside = cast.nameSide or "LEFT", cast.timerSide or "RIGHT"
            -- (T-302) the spell icon (CastIcon); iconL / iconR: how much of the bar's left / right inside it takes
            local iconL, iconR = CastIcon(cb, cast, P.castW, P.castH, px, crb, innerW, (first and first.icon) or SAMPLE.icon)
            local function Side(side) return crb + (side == "LEFT" and iconL or (side == "RIGHT" and iconR or 0)) end
            -- the name stops short of the time, as Castbars.lua does
            local room = math.max(10, P.castW - 2 * crb - iconL - iconR - 8 - ((showTimer and nside ~= "CENTER") and 40 or 0))
            SetFont(cb.left, cast.font, cast.nameSize or 11, cast.outline)
            cb.left:SetWordWrap(false)
            local nc = cast.nameColor or { 1, 1, 1, 1 }
            cb.left:SetTextColor(nc[1], nc[2], nc[3], nc[4] or 1)
            cb.left:SetText(nameText)
            local bx, by, tw, th = PlaceBT(cb.left, cb, cr.w, cr.h, nside, Nudge(cast.nameX), Nudge(cast.nameY), Side(nside))
            cb.left:SetWidth(room)
            cb.left:SetShown(showName)
            if showName then
                tw = math.min(tw, room)
                btexts[#btexts + 1] = { bar = "cast", part = "name", x = cr.x + bx, y = cr.y + by, w = tw, h = th, region = cr }
            end
            SetFont(cb.right, cast.font, cast.timerSize or 11, cast.outline)
            cb.right:SetWordWrap(false)
            local tc = cast.timerColor or { 1, 1, 1, 1 }
            cb.right:SetTextColor(tc[1], tc[2], tc[3], tc[4] or 1)
            cb.right:SetText("1.2")
            local tx, ty, ttw, tth = PlaceBT(cb.right, cb, cr.w, cr.h, tside, Nudge(cast.timerX), Nudge(cast.timerY), Side(tside))
            cb.right:SetShown(showTimer)
            if showTimer then
                btexts[#btexts + 1] = { bar = "cast", part = "time", x = cr.x + tx, y = cr.y + ty,
                    w = math.max(ttw, (cast.timerSize or 11) * 1.8), h = tth, region = cr }
            end
        else
            -- (T-311, o.castIcon) the spell icon too, when the caller asks: the name starts after an icon on the
            -- left and stops before one on the right, the time keeps clear of an icon on the right
            local iconL, iconR = 0, 0
            if P.ci then
                iconL, iconR = CastIcon(cb, cast, P.castW, P.castH, px, crb, innerW, (first and first.icon) or SAMPLE.icon)
            end
            BarText(cb.left, cast.font, cast.nameSize or 11, cast.outline, "LEFT", px,
                math.max(20, P.barW - 60 - iconL - iconR))
            BarText(cb.right, cast.font, cast.timerSize or 11, cast.outline, "RIGHT", px)
            if iconL > 0 then
                cb.left:ClearAllPoints()
                cb.left:SetPoint("LEFT", cb, "LEFT", 4 * px + iconL, 0)
            end
            if iconR > 0 then
                cb.right:ClearAllPoints()
                cb.right:SetPoint("RIGHT", cb, "RIGHT", -4 * px - iconR, 0)
            end
            cb.left:SetText(nameText)
            cb.left:Show()
            cb.right:Show()
        end
        -- (T-302 / T-311: only the drawings that ask for it show the icon: the designer's and o.castIcon's)
        if not (P.bt or P.ci) and cb.icon then cb.icon:Hide(); cb.iconDiv:Hide() end
        cb.sig = nil
    else
        cb:Hide()
    end
    -- (set whether or not the bar is drawn: Tick waits for it, it means "Set has run")
    cb.slot = { len = 2.4, off = 0, up = true, castText = true, gap = 1 }
    self.castOn = P.rCast ~= nil

    -- a cast bar left free is drawn by itself, with a note
    local fn = self.freeNote
    if P.rFree then
        SetFont(fn, cast.font, 10, nil)
        fn:ClearAllPoints()
        fn:SetPoint("TOP", c, "TOPLEFT", P.dx + P.colW / 2, -(P.dy + P.rFree.y))
        fn:SetText("drag it anywhere")
        fn:Show()
    else
        fn:Hide()
    end

    -- the GCD bar above the cast bar: the look's GCD values, a quick fill, no text
    local gb = self.gcd
    local gcd = S.gcd
    if P.rGcd then
        local gcolor = gcd.classColor and PlayerClassColor() or gcd.color or { 0.27, 0.73, 0.9, 1 }
        gb:Show()
        gb:SetSize(P.barW, P.gcdH)
        gb:ClearAllPoints()
        gb:SetPoint("TOPLEFT", c, "TOPLEFT", P.dx + P.CenterX(P.barW), -(P.dy + P.rGcd.y))
        local _, ginner = StyleBar(gb, P.barW, P.gcdH, px, { border = gcd.border, borderSize = gcd.borderSize,
            borderColor = gcd.borderColor, bgTexture = gcd.bgTexture, bgColor = gcd.bgColor, texture = gcd.texture,
            color = gcolor, fill = 0.5 })
        gb.innerW, gb.px = ginner, px
        gb.sig = nil
        gb.slot = { len = 1.5, off = 0.6, up = true, castText = true, gap = 1.2, noText = true }
    else
        gb:Hide()
    end
    self.gcdOn = P.rGcd ~= nil

    -- class resource
    if P.cls then
        self.segs:Show()
        self.segs:ClearAllPoints()
        self.segs:SetPoint("TOPLEFT", c, "TOPLEFT", P.dx + P.CenterX(P.barW), -(P.dy + P.rClass.y))
        StyleSegs(self.segs, P.cls, P.barW, ResFor(res, "class"), px)
        -- (T-298) the count, where its settings put it ("3", hidden when the bar shows no text)
        if not self.segs.num then
            self.segs.num = Text(self.segs)
            self.segs.num:SetTextColor(1, 1, 1, 1)
        end
        if P.bt then
            local rect = { x = P.dx + P.CenterX(P.barW), y = P.dy + P.rClass.y, w = P.barW, h = P.cls.H }
            BT("class", self.segs.num, self.segs, rect, ResSample("class", self.RVal("class", "showText", false)))
        else
            self.segs.num:Hide()
        end
    else
        self.segs:Hide()
    end

    -- the extra resources, in the order of P.xrows (top to bottom)
    local nb, ns = 0, 0
    for _, r in ipairs(P.xrows) do
        local e = r.e
        local x0, y0 = P.dx + P.CenterX(P.barW), P.dy + r.y
        if r.kind == "stacks" then
            ns = ns + 1
            local sf = self.xsegs[ns]
            if not sf then
                sf = CreateFrame("Frame", nil, c)
                sf.s = {}
                self.xsegs[ns] = sf
            end
            sf:Show()
            sf:ClearAllPoints()
            sf:SetPoint("TOPLEFT", c, "TOPLEFT", x0, -y0)
            local geo = r.geo
            geo.color = PlayerClassColor()
            if e.id == "dominion" then
                if P.bt then
                    -- (T-298) the number's nudge and its mode from the style; its hit rectangle follows
                    local dx, dy = self.Nudge(self.RVal("dominion", "textX", 0)), self.Nudge(self.RVal("dominion", "textY", 0))
                    local count = self.RVal("dominion", "count", "both")
                    DominionDraw(sf, geo, e, P.barW, ResFor(res, "dominion"), px, dx, dy, count == "none", count)
                    if count ~= "none" then
                        local tw, th = sf.dnum:GetStringWidth(), res.fontSize or 12
                        if not (type(tw) == "number" and tw > 0) then tw = 14 end
                        btexts[#btexts + 1] = { bar = "dominion", part = "text", x = x0 + P.barW - 4 * px + dx - tw,
                            y = y0 + (geo.rowH or geo.H) / 2 - dy - th / 2, w = tw, h = th,
                            region = { x = x0, y = y0, w = P.barW, h = r.h } }
                    end
                else
                    DominionDraw(sf, geo, e, P.barW, ResFor(res, "dominion"), px)
                end
            elseif e.charges then
                HideDominion(sf)
                -- charges: all but the last one full, the last one recharging (drawn by Tick)
                StyleSegs(sf, geo, P.barW, ResFor(res, e.id), px, math.max(0, geo.n - 1), true)
            else
                HideDominion(sf)
                -- partly filled: about half of the segments
                StyleSegs(sf, geo, P.barW, ResFor(res, e.id), px, math.max(1, math.ceil(geo.n / 2)))
            end
        else
            nb = nb + 1
            local bf = self.xbars[nb]
            if not bf then
                bf = NewBar2(c)
                self.xbars[nb] = bf
            end
            bf:Show()
            bf.num:Show()                                  -- (T-298: a bar's text may have been hidden last time)
            bf:SetSize(P.barW, r.h)
            bf:ClearAllPoints()
            bf:SetPoint("TOPLEFT", c, "TOPLEFT", x0, -y0)
            local style = { border = res.border, borderSize = res.borderSize, borderColor = res.borderColor,
                bgTexture = res.bgTexture, bgColor = res.bgColor, texture = ResTex(res, e.id) }
            if r.kind == "time" then
                if bf.dwMarks then HideDoom(bf) end
                style.color, style.fill = PlayerClassColor(), 0.6
                local _, inner = StyleBar(bf, P.barW, r.h, px, style)
                bf.innerW, bf.px = inner, px
                BarText(bf.left, res.font, res.fontSize or 12, res.outline, "LEFT", px, math.max(20, P.barW - 50))
                BarText(bf.right, res.font, res.fontSize or 12, res.outline, "RIGHT", px)
                bf.left:SetText(e.name or "Aura")
                bf.num:SetText("")
                bf.sig = nil
                bf.slot = { len = 10 + (nb * 5) % 9, off = nb * 2.9 }
                self.act[#self.act + 1] = bf
            elseif e.id == "doomwinds" then
                -- Doom Winds: "since" (12.2) = stacks spent since the last proc, marks at 20
                -- and 60, an estimated chance; "deck" (live) = cards left, procs lit, chance
                local col = e.color or BAR_BLUE
                local mode = DoomMode(e)
                local fill = mode == "since" and DOOM_SINCE / 100 or DOOM_LEFT / DOOM_DECK
                style.color, style.fill = { col[1], col[2], col[3], 1 }, fill
                local rb, inner = StyleBar(bf, P.barW, r.h, px, style)
                bf.innerW, bf.slot = nil, nil
                bf.num:SetText("")
                BarText(bf.left, res.font, res.fontSize or 12, res.outline, "LEFT", px, math.max(20, P.barW / 3))
                BarText(bf.right, res.font, res.fontSize or 12, res.outline, "RIGHT", px, math.max(20, P.barW / 3))
                DoomDraw(bf, mode, rb, inner, r.h, px)
            elseif e.id == "souls" then
                if bf.dwMarks then HideDoom(bf) end
                -- Soul Fragments: 32 of 50 (scaled to the entry's maximum: 35 or 50), the text from
                -- Resources.SoulsText with the player's own setting
                local col = e.color or SOULS_COLOR
                local max = math.max(1, math.floor(tonumber(e.max) or SOULS_MAX))
                local value = math.max(0, math.min(max, math.floor(SOULS_VALUE / SOULS_MAX * max + 0.5)))
                style.color, style.fill = { col[1], col[2], col[3], 1 }, value / max
                StyleBar(bf, P.barW, r.h, px, style)
                bf.innerW, bf.slot = nil, nil
                bf.left:SetText("")
                bf.right:SetText("")
                SetFont(bf.num, res.font, res.fontSize or 12, res.outline)
                local text = value .. " / " .. max
                local R_ = NS.Resources
                if R_ and R_.SoulsText then
                    local okT, t = pcall(R_.SoulsText, SoulsCfg(res), value, max, true)
                    if not okT then NS.Error("previewlayout souls text", t) end
                    if okT and type(t) == "string" then text = t end
                end
                bf.num:SetText(text)
            elseif e.id == "salvo" then
                if bf.dwMarks then HideDoom(bf) end
                -- Arcane Salvo: 12 of the player's maximum (plain sample numbers), text from Resources.SalvoText
                local col = e.color or SALVO_COLOR
                local R_ = NS.Resources
                local max = 30
                if R_ and R_.SalvoMax then
                    local okM, m = pcall(R_.SalvoMax)
                    if not okM then NS.Error("previewlayout salvo max", m) end
                    if okM and type(m) == "number" and m >= 1 then max = math.floor(m) end
                end
                local value = math.min(SALVO_VALUE, max)
                style.color, style.fill = { col[1], col[2], col[3], 1 }, value / max
                StyleBar(bf, P.barW, r.h, px, style)
                bf.innerW, bf.slot = nil, nil
                bf.left:SetText("")
                bf.right:SetText("")
                SetFont(bf.num, res.font, res.fontSize or 12, res.outline)
                local text = value .. " / " .. max
                if R_ and R_.SalvoText then
                    local okT, t = pcall(R_.SalvoText, SalvoCfg(res), value, max)
                    if not okT then NS.Error("previewlayout salvo text", t) end
                    if okT and type(t) == "string" then text = t end
                end
                bf.num:SetText(text)
            else
                if bf.dwMarks then HideDoom(bf) end
                -- Stagger / extra mana: a bar in its colour with a number in the middle
                local col = e.color or BAR_BLUE
                style.color, style.fill = { col[1], col[2], col[3], 1 }, e.id == "stagger" and 0.25 or BAR_FILL
                StyleBar(bf, P.barW, r.h, px, style)
                bf.innerW, bf.slot = nil, nil
                bf.left:SetText("")
                bf.right:SetText("")
                SetFont(bf.num, res.font, res.fontSize or 12, res.outline)
                bf.num:SetText(e.id == "stagger" and "38" or "72")
            end
            -- (T-298) the bar's text as the style says: mode, side, nudge; hidden when it is off
            if P.bt and r.kind ~= "time" then
                local rect = { x = x0, y = y0, w = P.barW, h = r.h }
                if e.id == "doomwinds" then
                    local dx, dy = self.Nudge(self.RVal("doomwinds", "textX", 0)), self.Nudge(self.RVal("doomwinds", "textY", 0))
                    bf.left:ClearAllPoints()
                    bf.left:SetPoint("LEFT", bf, "LEFT", 4 * px + dx, dy)
                    bf.right:ClearAllPoints()
                    bf.right:SetPoint("RIGHT", bf, "RIGHT", -4 * px + dx, dy)
                    local tw, th = bf.left:GetStringWidth(), res.fontSize or 12
                    if not (type(tw) == "number" and tw > 0) then tw = 24 end
                    btexts[#btexts + 1] = { bar = "doomwinds", part = "text", x = rect.x + 4 * px + dx,
                        y = rect.y + r.h / 2 - dy - th / 2, w = tw, h = th, region = rect }
                elseif e.id == "souls" or e.id == "salvo" or e.id == "stagger" or e.id == "mana" then
                    BT(e.id, bf.num, bf, rect, ResSample(e.id, self.RVal(e.id, "text", e.id == "stagger" and "value"
                        or ((e.id == "souls" or e.id == "salvo") and "full" or "auto"))))
                end
            end
        end
    end
    for i = ns + 1, #self.xsegs do self.xsegs[i]:Hide() end
    for i = nb + 1, #self.xbars do self.xbars[i]:Hide() end

    -- power bar with a number
    local pb = self.power
    if P.rPower then
        local pc = o.powerColor or BAR_BLUE
        pb:Show()
        pb:SetSize(P.barW, P.powerH)
        pb:ClearAllPoints()
        pb:SetPoint("TOPLEFT", c, "TOPLEFT", P.dx + P.CenterX(P.barW), -(P.dy + P.rPower.y))
        StyleBar(pb, P.barW, P.powerH, px, { border = res.border, borderSize = res.borderSize, borderColor = res.borderColor,
            bgTexture = res.bgTexture, bgColor = res.bgColor, texture = ResTex(res, "power"), color = pc, fill = BAR_FILL })
        SetFont(pb.num, res.font, res.fontSize or 12, res.outline)
        pb.num:SetText("72")
        if P.bt then
            local rect = { x = P.dx + P.CenterX(P.barW), y = P.dy + P.rPower.y, w = P.barW, h = P.powerH }
            BT("power", pb.num, pb, rect, ResSample("power", self.RVal("power", "text", "auto")))
        else
            pb.num:Show()
        end
    else
        pb:Hide()
    end

    -- tracked auras as bars (the look's bar style), the first at the bottom
    local tcolor = sb.classColor and PlayerClassColor() or sb.fillColor or { 0.3, 0.65, 1, 1 }
    -- (T-293, o.grow.tracked.v: "DOWN" puts the first bar at the top; otherwise it is at the bottom)
    local tgr = P.grow and P.grow.tracked
    local tDown = type(tgr) == "table" and tgr.v == "DOWN"
    local function TbTop(i)
        if tDown then return P.tbBottom - (#P.tb * P.tbH + (#P.tb - 1) * P.tbGap) + (i - 1) * (P.tbH + P.tbGap) end
        return P.tbBottom - i * P.tbH - (i - 1) * P.tbGap
    end
    for i, e in ipairs(P.tb) do
        local b = self.tbars[i]
        if not b then
            b = NewBar2(c)
            self.tbars[i] = b
        end
        b:Show()
        b:SetSize(P.tbW, P.tbH)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", c, "TOPLEFT", P.dx + P.tbX, -(P.dy + TbTop(i)))
        local _, inner = StyleBar(b, P.tbW, P.tbH, px, { border = sb.border, borderSize = sb.borderSize,
            borderColor = sb.borderColor, bgTexture = sb.bgTexture, bgColor = sb.bgColor, texture = sb.texture,
            color = tcolor, fill = 0.6 })
        b.innerW, b.px = inner, px
        local fs = sb.fontSize or 12
        BarText(b.left, sb.font, fs, sb.outline, "LEFT", px, math.max(20, P.tbW - 50))
        BarText(b.right, sb.font, fs, sb.outline, "RIGHT", px)
        b.left:SetText(e and e.name or "Tracked aura")
        BarTexts(b, sb, P.dx + P.tbX, P.dy + TbTop(i), P.tbW, P.tbH, "tracked", i == 1)
        b.sig = nil
        b.slot = { len = 12 + (i * 5) % 9, off = i * 3.1 }
        self.act[#self.act + 1] = b
    end
    for i = #P.tb + 1, #self.tbars do self.tbars[i]:Hide() end

    -- T-287: the extra bar groups (o.groups), 2 sample bars each in the group's own bar style
    local gbn = 0
    for _, g in ipairs(P.groups) do
        local r = P.rects[g.key]
        if g.display == "bars" and r then
            local gs = g.style
            local gcolor = gs.classColor and PlayerClassColor() or gs.fillColor or { 0.3, 0.65, 1, 1 }
            for k = 1, g.n do
                gbn = gbn + 1
                local b = self.gbars[gbn]
                if not b then
                    b = NewBar2(c)
                    self.gbars[gbn] = b
                end
                b:Show()
                b:SetSize(g.bw, g.bh)
                b:ClearAllPoints()
                -- (T-293: a group that grows "UP" has its first bar at the bottom)
                local gby = ((g.gr and g.gr.v == "UP") and (g.n - k) or (k - 1)) * (g.bh + g.bgap)
                b:SetPoint("TOPLEFT", c, "TOPLEFT", P.dx + r.x, -(P.dy + r.y + gby))
                local _, inner = StyleBar(b, g.bw, g.bh, px, { border = gs.border, borderSize = gs.borderSize,
                    borderColor = gs.borderColor, bgTexture = gs.bgTexture, bgColor = gs.bgColor, texture = gs.texture,
                    color = gcolor, fill = k == 1 and 0.6 or 0.35 })
                b.innerW, b.px = inner, px
                local fs = gs.fontSize or 12
                BarText(b.left, gs.font, fs, gs.outline, "LEFT", px, math.max(20, g.bw - 50))
                BarText(b.right, gs.font, fs, gs.outline, "RIGHT", px)
                local e = g.list[k]
                b.left:SetText(e and e.name or "Extra bar")
                BarTexts(b, gs, P.dx + r.x, P.dy + r.y + gby, g.bw, g.bh, g.key, k == 1)
                b.sig = nil
                b.slot = { len = 12 + (k * 5) % 9, off = k * 3.1 }
                self.act[#self.act + 1] = b
            end
        end
    end
    for i = gbn + 1, #self.gbars do self.gbars[i]:Hide() end
    -- the rows' rectangles for lay:Rects (content units: from the frame's top left, y down)
    local rects = {}
    for key, r in pairs(P.rects) do
        rects[key] = { x = P.dx + r.x, y = P.dy + r.y, w = r.w, h = r.h }
    end
    local a = P.anchor
    if a then rects.anchor = { x = P.dx + a.x, y = P.dy + a.y, w = a.w, h = a.h } end
    self.rects = rects
    -- T-291: the bars' rectangles (cast, GCD, class, power, the extra resource rows "x1", "x2", ...)
    local brects = {}
    local function BR(key, x, y, w, h) brects[key] = { x = P.dx + x, y = P.dy + y, w = w, h = h } end
    local bx = P.CenterX(P.barW)
    if P.rCast then BR("cast", P.castX or P.CenterX(P.castW), P.rCast.y, P.castW, P.castH) end
    if P.rGcd then BR("gcd", bx, P.rGcd.y, P.barW, P.gcdH) end
    if P.rClass then BR("class", bx, P.rClass.y, P.barW, P.rClass.h) end
    if P.rPower then BR("power", bx, P.rPower.y, P.barW, P.powerH) end
    -- (T-298: which bar each rectangle is: the extra rows are "x1", "x2", ... by position, this names them)
    local bids = { cast = "cast", gcd = "gcd", class = "class", power = "power" }
    for i, r in ipairs(P.xrows) do
        BR("x" .. i, bx, r.y, P.barW, r.h)
        bids["x" .. i] = r.e and r.e.id or nil
    end
    self.brects, self.bids, self.btexts = brects, bids, btexts
    -- T-288: the hit rectangles of the texts (one sample of each row), in content units; kind and key as
    -- NS.db.textLayout has them. Time: the first icon that shows one; the count: the first with a count.
    local trects = {}
    if TLY then
        local order, byRow = {}, {}
        for _, s in ipairs(samples) do
            if not byRow[s.row] then byRow[s.row] = {}; order[#order + 1] = s.row end
            local list = byRow[s.row]
            list[#list + 1] = s
        end
        -- (region: what the text hangs on, kept for the spot snap of the style designer)
        local function Add(row, kind, key, e, region, tw, th)
            local box = TextBox(e, region, tw, th)
            box.row, box.kind, box.key = row, kind, key
            box.region = { x = region.x, y = region.y, w = region.w, h = region.h }
            trects[#trects + 1] = box
        end
        for _, row in ipairs(order) do
            local list = byRow[row]
            if list[1].kind == "icons" and type(TLY.icons) == "table" then
                local tsmp, ssmp
                for _, s in ipairs(list) do
                    if not tsmp and not s.slot.ready then tsmp = s end
                    if not ssmp and s.slot.stacks and s.si.showStacks ~= false then ssmp = s end
                end
                local function Inner(s) local b = s.M.b; return { x = s.x + b, y = s.y + b, w = s.w - 2 * b, h = s.h - 2 * b } end
                if tsmp and type(TLY.icons.time) == "table" then
                    local tsz = NS.IconTextSizes(tsmp.si, tsmp.aura == true and true or nil, tsmp.h, TLY)
                    Add(row, "icons", "time", TLY.icons.time, Inner(tsmp), tsz * 1.4, tsz + 2)
                end
                if ssmp then
                    local _, ssz = NS.IconTextSizes(ssmp.si, ssmp.aura == true and true or nil, ssmp.h, TLY)
                    local e, above = NS.StackEntry(ssmp.aura == true and true or nil, TLY)
                    local region = above and { x = ssmp.x, y = ssmp.y, w = ssmp.w, h = ssmp.h } or Inner(ssmp)
                    Add(row, "icons", "stacks", e, region, ssz * 0.8 + 2, ssz + 2)
                end
            elseif list[1].kind == "bars" and type(TLY.bars) == "table" then
                local s = list[1]
                local fs, ss = s.st.fontSize or 12, s.st.stackSize or 13
                if type(TLY.bars.name) == "table" then Add(row, "bars", "name", TLY.bars.name, s, fs * 5, fs + 2) end
                if type(TLY.bars.time) == "table" then Add(row, "bars", "time", TLY.bars.time, s, fs * 3, fs + 2) end
                if type(TLY.bars.stacks) == "table" then
                    local se = TLY.bars.stacks
                    if se.pos == "AFTERNAME" then
                        -- (T-666) after the name: about where it stands at the name's hit width (fs * 5)
                        local ne = type(TLY.bars.name) == "table" and TLY.bars.name or nil
                        se = { pos = "LEFT", x = (ne and ne.x or 4) + fs * 5 + 3 + (se.x or 0), y = se.y or 0 }
                    end
                    Add(row, "bars", "stacks", se, s, ss * 0.8 + 2, ss + 2)
                end
            end
        end
    end
    self.trects = trects
    self.since = 1
    self:Tick(0)
    return scale, P.W * scale, P.H * scale
end

-- T-288 (o.textLayout only): the texts' hit rectangles after Set: a list of { row, kind, key, x, y, w, h },
-- kind "icons" | "bars", key "time" | "stacks" | "name" (as NS.db.textLayout), from the top left of the
-- lay frame's content in the box's units; the scale second. Empty with no o.textLayout.
function Lay:TextRects()
    local out, s = {}, self.scale or 1
    for i, r in ipairs(self.trects or {}) do
        out[i] = { row = r.row, kind = r.kind, key = r.key, x = r.x * s, y = r.y * s, w = r.w * s, h = r.h * s,
            region = { x = r.region.x * s, y = r.region.y * s, w = r.region.w * s, h = r.region.h * s } }
    end
    return out, s
end

-- T-291: the drawn bars after Set: { cast =, gcd =, class =, power =, x1 = ... (the extra resource rows,
-- top to bottom) }, each { x, y, w, h } as lay:Rects (the box's units), and the scale.
function Lay:BarRects()
    local out, s = {}, self.scale or 1
    for key, r in pairs(self.brects or {}) do
        out[key] = { x = r.x * s, y = r.y * s, w = r.w * s, h = r.h * s }
    end
    return out, s, self.bids or {}          -- (T-298: the third: which bar each key is: "x1" = "souls", ...)
end

-- T-298 (o.barTexts only): the hit rectangles of the cast bar's name and time and of each resource bar's text:
-- a list of { bar = "cast" | "power" | "class" | "souls" ..., part = "name" | "time" | "text", x, y, w, h,
-- region = { x, y, w, h } (the bar) }, as lay:TextRects (the box's units); the scale second.
function Lay:BarTextRects()
    local out, s = {}, self.scale or 1
    for i, r in ipairs(self.btexts or {}) do
        out[i] = { bar = r.bar, part = r.part, x = r.x * s, y = r.y * s, w = r.w * s, h = r.h * s,
            region = { x = r.region.x * s, y = r.region.y * s, w = r.region.w * s, h = r.region.h * s } }
    end
    return out, s
end

-- The drawn rows after Set: { main =, utility =, buffs =, tracked =, anchor = }, each { x, y, w, h }
-- from the top left of the lay frame's content (y down) in the box's units, and the scale.
function Lay:Rects()
    local out, s = {}, self.scale or 1
    for key, r in pairs(self.rects or {}) do
        out[key] = { x = r.x * s, y = r.y * s, w = r.w * s, h = r.h * s }
    end
    return out, s
end

function Lay:Tick(dt)
    -- Set has not run yet (the frame was shown early): nothing to animate
    if not self.cast.slot then return end
    self.since = self.since + dt
    if self.since < 0.1 then return end
    self.since = 0
    local now = GetTime()
    for _, f in ipairs(self.act) do
        if f.innerW then TickBar(f, f.slot, now) else TickIcon(f, f.slot, now, self.desat) end
    end
    -- a spell's charges: the next segment fills up in 5 s, then starts again (whole pixels)
    for _, sf in ipairs(self.xsegs) do
        local ch = sf.charge
        if ch and sf:IsShown() then
            local frac = (now % 5) / 5
            local steps = math.max(1, math.floor(ch.w * frac / ch.px + 0.5))
            if ch.steps ~= steps then
                ch.steps = steps
                local fill, b = ch.sg.fill, ch.b
                fill:ClearAllPoints()
                fill:SetPoint("TOPLEFT", ch.edge, "TOPLEFT", b, -b)
                fill:SetPoint("BOTTOMLEFT", ch.edge, "BOTTOMLEFT", b, b)
                fill:SetWidth(steps * ch.px)
            end
        end
    end
    if self.castOn then TickBar(self.cast, self.cast.slot, now) end
    if self.gcdOn then TickBar(self.gcd, self.gcd.slot, now) end
end
