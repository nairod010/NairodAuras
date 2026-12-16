-- Samples: the sample resource and cast / GCD bars of the options preview (T-244 / T-250 / T-370).
-- Owner: Stylist (UI). Load: part Options, after UI\OptionsBridge.lua.
-- Must not: read live resource or cast values (plain sample numbers only), write MyAuraBarsDB, or copy the real bars' layout code.
-- The resource bars (power, class, the extras) and the cast / GCD bars are drawn from plain sample numbers. They moved here from
-- Features/Resources.lua and Features/Castbars.lua (T-529): only the options window and the preview (this
-- part) call them, so the core does not carry them. Every layout and paint helper the real bars also use
-- stays in the core, in its file, and is reached through R.SampleParts() / CB.SampleParts() (read only: the
-- samples are laid out and painted by the same code as the real bars).
--   NS.Resources:  NewSample, StyleSample, PaintSample, SampleText, ClassSample, and the T-250 names
--                  NewExtraSample / StyleExtraSample / PaintExtraSample
--   NS.Castbars:   NewCastSample, StyleCastSample, PaintCastSample, NewGCDSample, StyleGCDSample, PaintGCDSample
-- Callers: UI/Preview.lua and UI/Options/ResourceSample.lua, CastbarsPage.lua. The functions are set on the core's tables, so every caller
-- keeps its name; they exist once the Options part is loaded (NS.EnsureOptions).
local ADDON, NS = ...

local R, CB = NS.Resources, NS.Castbars

----------------------------------------------------------------------------
-- Resource bars
----------------------------------------------------------------------------

local RP = R and R.SampleParts and R.SampleParts()
if RP then
    local BuildBarOn, BuildClassOn, BuildDominionOn = RP.BuildBarOn, RP.BuildClassOn, RP.BuildDominionOn
    local ClassColor, ColorOf, ColourClassFill, DB, DIM = RP.ClassColor, RP.ColorOf, RP.ColourClassFill, RP.DB, RP.DIM
    local DoomCFG, DoomMode = RP.DoomCFG, RP.DoomMode
    local HideLines, HidePoints = RP.HideLines, RP.HidePoints
    local LayoutBarOn, LayoutClassOn, LayoutClassText, LayoutDominionOn = RP.LayoutBarOn, RP.LayoutClassOn, RP.LayoutClassText, RP.LayoutDominionOn
    local LayoutLines, LayoutPowerOn, LayoutSlices, MakeAnchor = RP.LayoutLines, RP.LayoutPowerOn, RP.LayoutSlices, RP.MakeAnchor
    local NewPointBar, NormRules, PT, PaintDoom, PaintSouls = RP.NewPointBar, RP.NormRules, RP.PT, RP.PaintDoom, RP.PaintSouls
    local PointCfg, PointRegion, PowerColor, SOUL_MAX = RP.PointCfg, RP.PointRegion, RP.PowerColor, RP.SOUL_MAX
    local STAG_HIGH, STAG_LOW, STAG_MID, Segments = RP.STAG_HIGH, RP.STAG_LOW, RP.STAG_MID, RP.Segments
    local SetPowerText, SetStaggerText, SpecIndex, TextOf, lastMax = RP.SetPowerText, RP.SetStaggerText, RP.SpecIndex, RP.TextOf, RP.lastMax

    -- What the class bar of the spec played draws, for a preview that has no real
    -- bar to look at: the number of segments and their colour {r, g, b}; nil when
    -- the spec has no class resource drawn as segments (no change to the real bars).
    -- The count is the real bar's (Segments: a secret maximum is never used, the
    -- last plain one or the usual count is), the colour the real bar's too: the
    -- class colour (a rune's follows the spec), or the player's own when "colour by
    -- type" is off. Nothing here reads a value that can be secret.
    function R.ClassSample()
        local _, class = UnitClass("player")
        local pt = R.ClassPower()
        -- a feral druid's combo points show in cat form, and ClassPower asks the form
        if not pt and class == "DRUID" and SpecIndex() == 2 then pt = PT.ComboPoints end
        if not pt then return nil end
        local n = Segments(pt)
        local r, g, b = ClassColor(pt)
        local s = DB()
        local c = s and s.class
        if c and not c.colorByType and type(c.color) == "table" and type(c.color[1]) == "number" then
            r, g, b = c.color[1], c.color[2], c.color[3]
        end
        return n, { r, g, b }
    end

    ----------------------------------------------------------------------------
    -- Samples of the extra bars (souls, salvo, mana, stagger, doomwinds, dominion). They are built and
    -- laid out by the same code as the real bars (BuildBarOn / LayoutBarOn / LayoutDoom,
    -- BuildDominionOn / LayoutDominionOn) and painted with the same colour and text code
    -- (PaintSouls, PaintDoom, SetPowerText, SetStaggerText, R.SoulsText, R.DominionText); the
    -- values are plain sample numbers: no game reads, no events, no timers. Every function
    -- is pcall-safe (an error goes to NS.Error; the result is then nil / no change).
    --
    -- T-370: the same three calls now cover the power bar and the class resource too, under the
    -- names R.NewSample / R.StyleSample / R.PaintSample (the *ExtraSample names are aliases of
    -- them, kept below); R.SampleText gives a sample's text. Everything below this block comment
    -- describes the extras; power and class are described at R.NewSample further down.
    --
    --   R.NewExtraSample(key, parent) -> obj | nil
    --       obj.anchor: unnamed root frame, a child of parent, shown. Pieces to hook:
    --       souls / salvo / mana / stagger / doomwinds: obj.bar (bordered frame), obj.sb (the fill
    --         StatusBar), obj.text; doomwinds also obj.left, obj.right, obj.marks, obj.lines;
    --       dominion: obj.segs (five bordered segments, .sb each), obj.strip / obj.portal (the
    --         portal strip and its StatusBar), obj.holder, obj.text, obj.timeText.
    --   R.StyleExtraSample(obj, key, w, h) -> drawnW, drawnH | nil
    --       lays the bar out from NS.db.resources (look, texture, colours, fonts, text place and
    --       textX/textY) at the settings' size w x h (nil: the bar's own width / height). For
    --       dominion h is the segments' height; the drawn height adds the portal strip.
    --   R.PaintExtraSample(obj, key, frac)   frac 0..1: the fill amount of the sample
    --       souls "x / 50" by cfg.text; salvo "x / max" (R.SalvoText, the cached maximum);
    --       mana by its text mode ("auto" = percent); stagger
    --       "x" of 100k, colour by level; doomwinds "count" left, chance right, as the real bar;
    --       dominion 3 of 5 demons, the 4th dim half, the strip filled by frac and the count text
    --       as DominionText; in the "timer" display the strip alone with seconds on the left.
    ----------------------------------------------------------------------------

    local EXTRA = { souls = true, salvo = true, mana = true, stagger = true, doomwinds = true, dominion = true }

    local function SampleCall(what, f, ...)
        local r = { pcall(f, ...) }
        if not r[1] then
            if NS.Error then NS.Error(what, r[2]) end
            return nil
        end
        return unpack(r, 2)
    end

    local function NewExtraSample(key, parent)
        if not (EXTRA[key] and parent) then return nil end
        local F = MakeAnchor(key, parent, nil, false)
        SampleCall("extra sample", function()
            if key == "dominion" then
                BuildDominionOn(F, false)
            else
                BuildBarOn(F, key, false)
                F.sb = F.bar.sb
            end
        end)
        if not (F.bar or F.segs) then return nil end
        return F
    end

    local function StyleExtraSample(o, key, w, h)
        if not (o and o.anchor and EXTRA[key] and NS.db) then return nil end
        local s = DB()
        local c = s[key]
        if type(c) ~= "table" then return nil end
        w, h = tonumber(w) or c.width, tonumber(h) or c.height
        if key == "dominion" then
            local g = SampleCall("extra sample style", LayoutDominionOn, o, s, w, h)
            if not g then return nil end
            return g.W, g.H
        end
        local W, H = SampleCall("extra sample style", LayoutBarOn, o, key, s, w, h)
        return W, H
    end

    local function PaintExtraSample(o, key, frac)
        if not (o and o.anchor and EXTRA[key] and NS.db) then return end
        SampleCall("extra sample paint", function()
            local s = DB()
            local cfg = s[key]
            frac = (type(frac) == "number" and frac == frac) and math.max(0, math.min(1, frac)) or 0
            if key == "souls" then
                if not (PaintSouls and SOUL_MAX) then return end      -- (T-536) not a Demon Hunter: no such block
                local mx = SOUL_MAX
                PaintSouls(o, cfg, math.floor(frac * mx + 0.5), mx, false, true, false)
            elseif key == "salvo" then
                if not (R.SalvoMax and R.SalvoText) then return end   -- (T-536) not a mage

                -- plain sample count of the cached maximum; the real bar's slot draws the same
                -- fill and the two texts (count, " / max") from the game
                local sb = o.bar.sb
                local mx = R.SalvoMax()
                local n = math.floor(frac * mx + 0.5)
                sb:SetMinMaxValues(0, mx)
                sb:SetValue(n)
                local c = cfg.color
                sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
                o.text:SetText(R.SalvoText(cfg, n, mx))
            elseif key == "mana" then
                local sb = o.bar.sb
                local mx = 100000
                local cur = frac * mx
                sb:SetMinMaxValues(0, mx)
                sb:SetValue(cur)
                if cfg.colorByType then sb:SetStatusBarColor(PowerColor("MANA", PT.Mana)) else sb:SetStatusBarColor(unpack(cfg.color)) end
                local mode = TextOf(PT.Mana, "MANA", cfg.text)
                if mode == "none" then o.text:SetText("") else SetPowerText(o.text, mode, cur, frac * 100, true) end
            elseif key == "stagger" then
                local sb = o.bar.sb
                local mx, st = 100000, frac * 100000
                sb:SetMinMaxValues(0, mx)
                sb:SetValue(st)
                local c = (frac >= 0.60) and (cfg.colorHigh or STAG_HIGH) or (frac >= 0.30) and (cfg.colorMid or STAG_MID)
                    or (cfg.color or STAG_LOW)
                sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
                SetStaggerText(o.text, cfg, st)
            elseif key == "doomwinds" then
                local CFGD = DoomCFG()
                if not (CFGD and o.left and PaintDoom) then return end   -- (T-536) PaintDoom: shaman only
                local deck = DoomMode() == "deck"
                local v
                if deck then
                    v = { mode = "deck", size = CFGD.deck.size, count = math.floor(frac * CFGD.deck.size + 0.5),
                        procsLeft = math.min(2, CFGD.deck.procs), chance = 0.073, sure = true, due = false }
                else
                    local n = math.floor(frac * CFGD.since.full + 0.5)
                    v = { mode = "since", size = CFGD.since.full, count = n, procsLeft = 0, chance = 0.36,
                        sure = true, due = n > CFGD.since.due }
                end
                PaintDoom(o, cfg, v, false)
            elseif key == "dominion" then
                if not o.segs then return end
                local timerOnly = cfg.display == "timer"
                local c = cfg.color
                local a = c[4] or 1
                local n = 3
                for i, seg in ipairs(o.segs) do
                    local sb = seg.sb
                    sb:SetMinMaxValues(0, 1)
                    sb:SetStatusBarColor(c[1], c[2], c[3], a)
                    if i <= n then
                        sb:SetValue(1)
                    elseif i == n + 1 then
                        sb:SetStatusBarColor(c[1], c[2], c[3], a * DIM)
                        sb:SetValue(0.5)
                    else
                        sb:SetValue(0)
                    end
                end
                o.portal:SetMinMaxValues(0, 1)
                o.portal:SetStatusBarColor(unpack(cfg.colorTimer))
                o.portal:SetValue(timerOnly and 1 - frac or frac)
                -- the count (R.DominionText: demons out / summoned) and, in the timer display, seconds
                o.text:SetText(R.DominionText(cfg, n, 7, true))
                if timerOnly then o.timeText:SetText(("%.1f"):format((1 - frac) * 15)) else o.timeText:SetText("") end
            end
        end)
    end

    ----------------------------------------------------------------------------
    -- T-370: samples of the power bar and the class resource, and the one API for every bar.
    --   R.NewSample(key, parent) -> o | nil      key: "power" | "class" | an extra bar (souls, salvo,
    --       mana, stagger, doomwinds, dominion). o.anchor (the root frame, unnamed, a child of parent),
    --       o.text (the bar's text); class: o.segs[i] (each point's frame, .sb its fill), o.one (the
    --       one-bar look's bar). Pieces of the extras are described above.
    --   R.StyleSample(o, key, w, h[, n]) -> W, H | nil     the same layout code as the real bar
    --       (LayoutPowerOn / LayoutClassOn), from NS.db.resources at w x h (nil: the settings' size);
    --       class: n points (nil: what the real bar has). The sample is shown; nothing is queued.
    --   R.PaintSample(o, key, frac, opts)   frac 0..1; opts (all optional, plain numbers / colours):
    --       opts.buff = {r,g,b,a}     the fill takes this colour (a faked buff)
    --       opts.buffsUp = { [spellID] = true }   buffs counted as up for the per-point buff rules
    --       opts.charged = { 2, 4 } or { [2] = true }   charged combo points (default point 2)
    --       opts.partial = 0..1       the filling essence point's regen (default 0.5)
    --       opts.ready = 0..6         runes ready (default from frac)
    --   R.SampleText(key, value, max, cfg) -> string   the text a bar shows for these plain numbers
    -- The sample never reads a unit value: the amounts are frac times a plain maximum, and nothing
    -- goes through the real bars' frames, curves, tint slots or tables (R.frames, amt, tintEntries).
    -- Every call is pcall-safe (an error goes to NS.Error, the result is nil / no change).
    ----------------------------------------------------------------------------

    local NO_OPTS = {}

    local function Frac(v)
        return (type(v) == "number" and v == v) and math.max(0, math.min(1, v)) or 0
    end

    -- the class resource drawn for the spec (a feral druid's combo points show out of cat form too)
    local function SamplePT()
        local pt = R.ClassPower()
        if not pt then
            local _, class = UnitClass("player")
            if class == "DRUID" and SpecIndex() == 2 then pt = PT.ComboPoints end
        end
        return pt
    end

    -- the colour the amount steps give at cur (a plain number): the last step reached, else base
    local function StepColour(cfg, plainMax, mod, cur, base)
        local col = base
        for _, p in ipairs(R.StepPoints(cfg, plainMax, mod)) do
            if p.x <= cur then col = p.color else break end
        end
        return col
    end

    local function AbbrevNum(v)
        if AbbreviateNumbers then return AbbreviateNumbers(v) end
        return tostring(math.floor(v + 0.5))
    end

    -- the lines take their reached colour once cur has reached them (the real bars: a curve)
    local function PaintLines(o, cur)
        for _, ob in ipairs(o.lineObjs or {}) do
            local L = ob.place
            if L then
                local col = (L.reached and L.x and L.x > 0 and cur >= L.x) and L.reached or L.color
                ob.tex:SetVertexColor(col[1], col[2], col[3], col[4])
            end
        end
    end

    function R.SampleText(key, value, max, cfg)
        local s = NS.db and DB()
        cfg = cfg or (s and s[key])
        if type(cfg) ~= "table" then cfg = {} end
        value = (type(value) == "number" and value == value) and value or 0
        max = (type(max) == "number" and max == max) and max or nil
        if key == "power" or key == "mana" then
            local token
            if key == "mana" then token = "MANA" else token = select(2, UnitPowerType("player")) end
            local mode = TextOf(nil, token, cfg.text or "auto")
            if mode == "none" then return "" end
            local pct = max and max > 0 and value / max * 100 or 0
            if mode == "percent" then return ("%.0f%%"):format(pct) end
            if mode == "both" then return ("%s  |cffb0b4bc%.0f%%|r"):format(AbbrevNum(value), pct) end
            return AbbrevNum(value)
        elseif key == "class" or key == "doomwinds" then
            return tostring(math.floor(value + 0.0001))
        elseif key == "souls" then
            if not R.SoulsText then return "" end          -- (T-536) not a Demon Hunter
            return R.SoulsText(cfg, math.floor(value + 0.5), max, true)
        elseif key == "salvo" then
            if not (R.SalvoText and R.SalvoMax) then return "" end   -- (T-536) not a mage
            return R.SalvoText(cfg, math.floor(value + 0.5), max or R.SalvoMax())
        elseif key == "stagger" then
            return cfg.text == "none" and "" or AbbrevNum(value)
        elseif key == "dominion" then
            return R.DominionText(cfg, math.floor(value + 0.5), max or 7, true)
        end
        return ""
    end

    local function SampleFrame(key, parent)
        local F = MakeAnchor(key, parent, nil, false)
        if key == "power" then
            BuildBarOn(F, key, false)
            F.sb = F.bar.sb
        else
            BuildClassOn(F)
        end
        return F
    end

    function R.NewSample(key, parent)
        if not parent then return nil end
        if EXTRA[key] then return NewExtraSample(key, parent) end
        if key ~= "power" and key ~= "class" then return nil end
        local F = SampleCall("sample", SampleFrame, key, parent)
        if not (F and (F.bar or F.segs)) then return nil end
        return F
    end

    local function StylePower(o, w, h)
        local s = DB()
        local px, W, H, pb = LayoutPowerOn(o, s, tonumber(w) or s.power.width, tonumber(h) or s.power.height)
        local ppt, token = UnitPowerType("player")
        -- the maximum the real bar last knew (a plain number), else 100
        local pmax = lastMax[ppt] or 100
        o.ppt, o.token, o.pmax = ppt, token, pmax
        LayoutLines(o, o.linesHolder, s.power, pmax, 1, 0, math.max(px, W - 2 * pb), 0, px, true)
        o.anchor:Show()
        return W, H
    end

    -- the per-point layers of a sample: plain-coloured bars over each point (no curves)
    local function SampleLayers(o, pt, n, mod, W, bpx, px)
        local key = R.ClassKey(pt)
        local pc = PointCfg(key)
        local rules = NormRules(pc, n)
        local fillRule, bgRule = false, false
        for _, r in ipairs(rules) do
            if r.which == "next" then bgRule = true else fillRule = true end
        end
        local charged = key == "ComboPoints" and pc and type(pc.charged) == "table" and pc.charged.on == true and pc.charged or nil
        local regen = key == "Essence" and pc and type(pc.regen) == "table" and pc.regen.on == true and pc.regen or nil
        if #rules == 0 and not charged and not regen then
            HidePoints(o)
            return
        end
        o.pts = o.pts or {}
        if not o.ruleHolder then
            o.chargeHolder = CreateFrame("Frame", nil, o.anchor)
            o.chargeHolder:SetAllPoints()
            o.chargeHolder:SetFrameLevel(o.anchor:GetFrameLevel() + 4)
            o.ruleHolder = CreateFrame("Frame", nil, o.anchor)
            o.ruleHolder:SetAllPoints()
            o.ruleHolder:SetFrameLevel(o.anchor:GetFrameLevel() + 5)
        end
        LayoutSlices(o, n, W, bpx, px)
        local tex = NS.Media.Fetch("statusbar", R.TextureOf("class"))
        local lookKey = o.look == "bar" and "bar" or "seg"
        local rc = charged and ColorOf(charged.color, 1)
        for i = 1, n do
            local region = PointRegion(o, i)
            local P = o.pts[i]
            if not P then P = { unders = {} } o.pts[i] = P end
            P.ruleOn, P.underOn = region ~= nil and fillRule, region ~= nil and bgRule
            P.cbOn, P.regenOn = region ~= nil and charged ~= nil, region ~= nil and regen ~= nil
            for k, t in pairs(P.unders) do if k ~= lookKey then t:Hide() end end
            if P.ruleOn then
                if not P.rule then P.rule = NewPointBar(o.ruleHolder) end
                P.rule:ClearAllPoints()
                P.rule:SetAllPoints(region)
                P.rule:SetStatusBarTexture(tex)
            elseif P.rule then
                P.rule:Hide()
            end
            if P.underOn then
                local t = P.unders[lookKey]
                if not t then
                    local owner = (o.look == "bar") and o.one.sb or region
                    t = owner:CreateTexture(nil, "BACKGROUND", nil, 1)
                    P.unders[lookKey] = t
                end
                t:SetTexture(tex)
                t:SetTexCoord(0, 1, 0, 1)
                t:ClearAllPoints()
                t:SetAllPoints(region)
            elseif P.unders[lookKey] then
                P.unders[lookKey]:Hide()
            end
            if P.cbOn then
                if not P.cb then P.cb = NewPointBar(o.chargeHolder) end
                P.cb:ClearAllPoints()
                P.cb:SetAllPoints(region)
                P.cb:SetStatusBarTexture(tex)
                P.cb:SetStatusBarColor(rc[1], rc[2], rc[3], rc[4])
            elseif P.cb then
                P.cb:Hide()
            end
            if P.regenOn then
                if not P.regen then P.regen = NewPointBar(o.chargeHolder) end
                P.regen:ClearAllPoints()
                P.regen:SetAllPoints(region)
                P.regen:SetStatusBarTexture(tex)
                P.regen:SetMinMaxValues(0, 1000)
            elseif P.regen then
                P.regen:Hide()
            end
        end
        for i = n + 1, #o.pts do
            local P = o.pts[i]
            P.ruleOn, P.underOn, P.cbOn, P.regenOn = false, false, false, false
            if P.rule then P.rule:Hide() end
            if P.cb then P.cb:Hide() end
            if P.regen then P.regen:Hide() end
            for _, t in pairs(P.unders) do t:Hide() end
        end
        o.ptsOn = true
        o.regenCol = regen and ColorOf(regen.color, 1) or nil
    end

    local function StyleClass(o, w, h, n)
        local s = DB()
        local pt = SamplePT()
        if not pt then return nil end
        local n0, mod = Segments(pt)
        if pt == PT.Runes then
            n = 6
        elseif type(n) == "number" and n == n then
            n = math.max(1, math.min(10, math.floor(n)))
        else
            n = n0
        end
        o.pt = pt
        local px, W, H = LayoutClassOn(o, s, n, mod, tonumber(w) or s.class.width, tonumber(h) or s.class.height)
        local bpx = math.floor((s.border and s.borderSize or 0) + 0.5) * px
        if pt ~= PT.Runes then
            if o.look == "bar" then
                LayoutLines(o, o.linesHolder, s.class, n, mod, bpx, math.max(px, W - 2 * bpx), bpx, px, true)
            else
                LayoutLines(o, o.linesHolder, s.class, n, mod, 0, W, 0, px, true)
            end
            SampleLayers(o, pt, n, mod, W, bpx, px)
        else
            HideLines(o)
            HidePoints(o)
        end
        LayoutClassText(o, s)
        o.anchor:Show()
        return W, H
    end

    function R.StyleSample(o, key, w, h, n)
        if not (o and o.anchor and NS.db) then return nil end
        if EXTRA[key] then return StyleExtraSample(o, key, w, h) end
        local W, H
        if key == "power" and o.bar then
            W, H = SampleCall("sample style", StylePower, o, w, h)
        elseif key == "class" and o.segs then
            W, H = SampleCall("sample style", StyleClass, o, w, h, n)
        end
        return W, H
    end

    local function PaintPower(o, s, frac, opts)
        local c = s.power
        local mx = o.pmax or 100
        local cur = math.floor(frac * mx + 0.5)
        local sb = o.bar.sb
        sb:SetMinMaxValues(0, mx)
        sb:SetValue(cur)
        local base = (c.colorByType and o.token) and { PowerColor(o.token, o.ppt) } or c.color
        local col = opts.buff or StepColour(c, mx, 1, cur, base)
        sb:SetStatusBarColor(col[1], col[2], col[3], col[4] or 1)
        PaintLines(o, cur)
        o.text:SetText(R.SampleText("power", cur, mx, c))
    end

    local function PaintRunes(o, s, frac, opts)
        local r, g, b = ClassColor(PT.Runes)
        if not s.class.colorByType then r, g, b = unpack(s.class.color) end
        local ready = tonumber(opts.ready) or math.floor(frac * 6 + 0.5)
        ready = math.max(0, math.min(6, math.floor(ready)))
        local rc = R.RuneColours and R.RuneColours()      -- (T-536) Res_Runes.lua loads for a Death Knight only
        local k = 0
        for i = 1, 6 do
            local seg = o.segs[i]
            if seg then
                local sb = seg.sb
                sb:SetMinMaxValues(0, 1)
                if i <= ready then
                    sb:SetValue(1)
                    local c = rc and rc.ready
                    if c then sb:SetStatusBarColor(c[1], c[2], c[3], c[4]) else sb:SetStatusBarColor(r, g, b, 1) end
                else
                    -- recharging: the soonest back is the furthest along
                    k = k + 1
                    sb:SetValue(math.max(0.1, 0.8 - 0.2 * (k - 1)))
                    local c = rc and ((k == 1 and rc.soonest) or rc.recharging)
                    if c then sb:SetStatusBarColor(c[1], c[2], c[3], c[4])
                    else sb:SetStatusBarColor(r * 0.55, g * 0.55, b * 0.55, 1) end
                end
            end
        end
        o.text:SetText(ready)
    end

    local function PaintClass(o, s, frac, opts)
        local c = s.class
        local pt, n, mod = o.pt, o.n, o.mod
        if not (pt and n and mod) then return end
        if pt == PT.Runes then return PaintRunes(o, s, frac, opts) end
        -- the amount in the SetValue space: whole points, or (a display mod: shards) partial ones
        local x = mod > 1 and frac * n * mod or math.floor(frac * n + 0.5)
        local r, g, b = ClassColor(pt)
        if not c.colorByType then r, g, b = unpack(c.color) end
        if o.look == "bar" and o.one then
            local sb = o.one.sb
            sb:SetMinMaxValues(0, n * mod)
            sb:SetValue(x)
        else
            for i = 1, n do
                local sb = o.segs[i] and o.segs[i].sb
                if sb then
                    sb:SetMinMaxValues((i - 1) * mod, i * mod)
                    sb:SetValue(x)
                end
            end
        end
        local col = opts.buff or StepColour(c, n, mod, x, { r, g, b, 1 })
        ColourClassFill(o, col[1], col[2], col[3], col[4] or 1)
        PaintLines(o, x)
        if o.ptsOn and o.pts then
            local key = R.ClassKey(pt)
            local pcs = R.PointColours(PointCfg(key), n, mod, x, opts.buffsUp)
            local set
            if o.regenCol or key == "ComboPoints" then
                set = {}
                local list = opts.charged or { 2 }
                for k, v in pairs(list) do
                    if v == true and type(k) == "number" then set[k] = true
                    elseif type(v) == "number" then set[v] = true end
                end
            end
            local lookKey = o.look == "bar" and "bar" or "seg"
            local nextI = math.floor(x / mod) + 1
            local partial = Frac(opts.partial == nil and 0.5 or opts.partial)
            for i = 1, n do
                local P, pc = o.pts[i], pcs[i]
                if P then
                    local lo, hi = (i - 1) * mod, i * mod
                    if P.ruleOn then
                        local f = pc and pc.fill
                        if f then
                            P.rule:SetMinMaxValues(lo, hi)
                            P.rule:SetValue(x)
                            P.rule:SetStatusBarColor(f[1], f[2], f[3], f[4])
                            P.rule:Show()
                        else
                            P.rule:Hide()
                        end
                    end
                    if P.underOn then
                        local t, bg = P.unders[lookKey], pc and pc.bg
                        if t and bg then
                            t:SetVertexColor(bg[1], bg[2], bg[3], bg[4])
                            t:Show()
                        elseif t then
                            t:Hide()
                        end
                    end
                    if P.cbOn then
                        P.cb:SetMinMaxValues(lo, hi)
                        P.cb:SetValue(x)
                        P.cb:SetAlpha(set and set[i] and 1 or 0)
                        P.cb:Show()
                    end
                    if P.regenOn then
                        -- the point filling now shows its partial refill
                        if i == nextI and i <= n and x < n * mod then
                            local rg = o.regenCol
                            P.regen:SetValue(partial * 1000)
                            P.regen:SetStatusBarColor(rg[1], rg[2], rg[3], rg[4])
                            P.regen:Show()
                        else
                            P.regen:Hide()
                        end
                    end
                end
            end
        end
        o.text:SetText(R.SampleText("class", x / mod, n, c))
    end

    function R.PaintSample(o, key, frac, opts)
        if not (o and o.anchor and NS.db) then return end
        if EXTRA[key] then return PaintExtraSample(o, key, frac) end
        frac = Frac(frac)
        opts = type(opts) == "table" and opts or NO_OPTS
        if key == "power" and o.bar then
            SampleCall("sample paint", PaintPower, o, DB(), frac, opts)
        elseif key == "class" and o.segs then
            SampleCall("sample paint", PaintClass, o, DB(), frac, opts)
        end
    end

    -- the T-250 names (Options calls them for the extra bars)
    R.NewExtraSample, R.StyleExtraSample, R.PaintExtraSample = R.NewSample, R.StyleSample, R.PaintSample
end

----------------------------------------------------------------------------
-- Samples for the options preview (T-244)
-- The sample bars are built, laid out and painted by the same code as the real ones
-- (BuildCastObj / LayoutCastObj / DrawMarks / DrawLatency / SetTime / ApplyName,
-- BuildGCDObj / LayoutGCDObj): only plain sample numbers, no game reads, no events, no
-- fade, no driver. A missing setting falls back to NS.DEFAULTS.castbars. Every function is
-- pcall-safe (an error goes to NS.Error; the return is then nil / no change).
--
--   CB.NewCastSample(parent)      -> obj | nil
--       obj.anchor (root frame, child of parent, unnamed, shown), and for hit frames:
--       obj.icon, obj.iconBorder, obj.sb, obj.bg, obj.name, obj.time, obj.lat, obj.border,
--       obj.spark, obj.gcdLine, obj.latency, obj.div
--   CB.StyleCastSample(obj)       -> fullW, fullH, left, top | nil
--       lays obj out from NS.db.castbars.cast; fullW / fullH: the whole drawing including
--       an outside icon; left / top: how far it reaches left of / above obj.anchor
--       (>= 0), so the caller can centre it: anchor TOPLEFT at (boxX + left, boxY - top).
--       Also obj.anchor's own size is W x H of the settings (snapped to pixels).
--   CB.PaintCastSample(obj, frac, kind)    frac 0..1 of a 2.5 s sample cast; kind "cast"
--       (fills) or "channel" (drains, channel colour when channelColorOn).
--       Name "Sample cast" (+ a sample rank when showRank), fixed icon, time text as the
--       real one (totalTime), spark, GCD line at 1.5 s (cast), 4 channel ticks (the last in
--       lastTickColor when lastTick), latency box 0.12 s + "120ms" (latency/latencyText).
--   CB.NewGCDSample(parent)       -> obj | nil    obj.anchor, obj.sb, obj.bg, obj.border, obj.spark
--   CB.StyleGCDSample(obj)        -> W, H | nil   from NS.db.castbars.gcd (orientation incl.
--       VERTICAL_DOWN reverse fill, textures, colours, border)
--   CB.PaintGCDSample(obj, frac)  frac 0..1: the fill (draining when deplete); the spark
--       only when horizontal and s.spark.
----------------------------------------------------------------------------

local Q = CB and CB.SampleParts and CB.SampleParts()
if Q then
    local BuildCastObj, LayoutCastObj, BuildGCDObj, LayoutGCDObj = Q.BuildCastObj, Q.LayoutCastObj, Q.BuildGCDObj, Q.LayoutGCDObj
    local Num, Paint, BaseRGB, ApplyName, SetTime, DrawMarks, DrawLatency = Q.Num, Q.Paint, Q.BaseRGB, Q.ApplyName, Q.SetTime, Q.DrawMarks, Q.DrawLatency

    local SAMPLE_ICON = 136243      -- a fixed icon (Interface\Icons\Trade_Engineering)
    local SAMPLE_TOTAL = 2.5

    -- the settings of one bar with the defaults behind them
    local function SampleSettings(which)
        local s = NS.db and NS.db.castbars and NS.db.castbars[which]
        local d = NS.DEFAULTS and NS.DEFAULTS.castbars and NS.DEFAULTS.castbars[which]
        if not d then return s end
        if not s then return d end
        return setmetatable({}, { __index = function(_, k)
            local v = s[k]
            if v == nil then v = d[k] end
            return v
        end })
    end

    local function SampleFrac(frac)
        if not Num(frac) then return 0 end
        return math.max(0, math.min(1, frac))
    end

    local function SampleCall(what, f, ...)
        local r = { pcall(f, ...) }
        if not r[1] then
            if NS.Error then NS.Error(what, r[2]) end
            return nil
        end
        return unpack(r, 2)
    end

    function CB.NewCastSample(parent)
        local o = {}
        SampleCall("cast sample", BuildCastObj, o, parent, nil, false)
        if not o.anchor then return nil end
        return o
    end

    function CB.StyleCastSample(o)
        if not (o and o.anchor) then return nil end
        local W, H, minX, maxX, minY, maxY = SampleCall("cast sample style", LayoutCastObj, o, SampleSettings("cast"))
        if not W then return nil end
        return maxX - minX, maxY - minY, math.max(0, -minX), math.max(0, maxY)
    end

    function CB.PaintCastSample(o, frac, kind)
        if not (o and o.anchor and o.barW) then return end
        SampleCall("cast sample paint", function()
            local s = SampleSettings("cast")
            frac = SampleFrac(frac)
            kind = kind == "channel" and "channel" or "cast"
            local done = frac * SAMPLE_TOTAL
            local left = SAMPLE_TOTAL - done
            o.sb:SetMinMaxValues(0, SAMPLE_TOTAL)
            o.sb:SetValue(kind == "channel" and left or done)
            if kind == "channel" and s.channelColorOn then
                Paint(o.sb, s, unpack(s.channelColor))
            else
                Paint(o.sb, s, BaseRGB(s))
            end
            o.spark:SetShown(s.spark == true)
            o.icon:SetTexture(SAMPLE_ICON)
            local text = "Sample cast"
            if s.showRank then text = text .. " |cffb0b4bc(Rank 2)|r" end
            ApplyName(o, s, text)
            o.time:SetText("")
            SetTime(o, s, left, SAMPLE_TOTAL)
            local d = { plain = true, kind = kind, total = SAMPLE_TOTAL, gcd = 1.5, lag = 0.12 }
            DrawMarks(o, s, d, { 0.2, 0.4, 0.6, 0.8 })
            DrawLatency(o, s, d)
        end)
    end

    function CB.NewGCDSample(parent)
        local o = {}
        SampleCall("GCD sample", BuildGCDObj, o, parent, nil, false)
        if not o.anchor then return nil end
        return o
    end

    function CB.StyleGCDSample(o)
        if not (o and o.anchor) then return nil end
        local W, H, vertical = SampleCall("GCD sample style", LayoutGCDObj, o, SampleSettings("gcd"), false)
        if not W then return nil end
        o.vertical = vertical
        return W, H
    end

    function CB.PaintGCDSample(o, frac)
        if not (o and o.anchor) then return end
        SampleCall("GCD sample paint", function()
            local s = SampleSettings("gcd")
            frac = SampleFrac(frac)
            o.sb:SetMinMaxValues(0, 1)
            o.sb:SetValue(s.deplete and (1 - frac) or frac)
            o.spark:SetShown(s.spark == true and not o.vertical)
        end)
    end
end
