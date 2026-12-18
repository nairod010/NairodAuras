-- Options/CastbarsPage: the Cast bars page of the /ncdm window (the player cast bar and the GCD bar, a live preview and one tab each).
-- Owner: Stylist (UI). Load: part Options, after UI\Options\PowerPage.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 3). It registers its builder in S.pageBuilders.castbars; Build copies it into the window's builders.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W
local NewPage, FormIn, Toggle, Slider, Drop, Swatch, OUTLINES = S.NewPage, S.FormIn, S.Toggle, S.Slider, S.Drop, S.Swatch, S.OUTLINES

-- Cast bars: the player cast bar and the GCD bar (Castbars.lua), one tab each
local function BuildCastbarsPage()
    local p = NewPage("castbars", "Cast bars", "Your cast bar and a global cooldown bar.")
    O.castTab = O.castTab or "cast"
    -- T-245: the PREVIEW box on top (like the Resources sample's); the tabs and forms sit under it
    local CAST_PV_H = 110
    local box = CreateFrame("Frame", nil, p)
    box:SetPoint("TOPLEFT", 20, -8)
    box:SetPoint("TOPRIGHT", -20, -8)
    box:SetHeight(CAST_PV_H)
    UI.Tex(box, "BACKGROUND", C.field):SetAllPoints()
    UI.Outline(box, C.line)
    UI.Text(box, "PREVIEW", 9, C.dim):SetPoint("TOPLEFT", 8, -6)
    local bar = CreateFrame("Frame", nil, p)
    bar:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -8)
    bar:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -8)
    bar:SetHeight(28)
    local line = UI.Tex(bar, "ARTWORK", C.line)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    UI.Hair(line)
    local tabs, holders, x = {}, {}, 0
    for _, t in ipairs({ { "cast", "Player cast bar" }, { "gcd", "GCD bar" } }) do
        local b = CreateFrame("Button", nil, bar)
        b.text = UI.Text(b, t[2], 13, C.dim, "CENTER")
        b.text:SetPoint("CENTER", 0, 2)
        b:SetSize(b.text:GetStringWidth() + 28, 28)
        b:SetPoint("BOTTOMLEFT", x, 0)
        b.under = UI.Tex(b, "OVERLAY", C.accent)
        b.under:SetPoint("BOTTOMLEFT")
        b.under:SetPoint("BOTTOMRIGHT")
        b.under:SetHeight(2)
        b:SetScript("OnClick", function() O.castTab = t[1]; UI.RefreshAll() end)
        x = x + b:GetWidth() + 2
        local h = CreateFrame("Frame", nil, p)
        h:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", -20, -4)
        h:SetPoint("BOTTOMRIGHT")
        tabs[t[1]], holders[t[1]] = b, h
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsShown() then return end
        for id, h in pairs(holders) do h:SetShown(id == O.castTab) end
        for id, b in pairs(tabs) do
            b.under:SetShown(id == O.castTab)
            b.text:SetTextColor(unpack(id == O.castTab and C.text or C.dim))
        end
    end

    local function DBc(k) return NS.db.castbars[k] end
    local function Mk(k)
        local function G(key) return function() return DBc(k)[key] end end
        -- ("cast" = Castbars.Layout + QueueSync, run once a frame by the core; the cast sample draws from the saved data)
        local function S(key) return function(v) NS.Set(DBc(k), key, v, "cast") end end
        return G, S
    end
    -- (T-731) a row's reset value: NS.DEFAULTS.castbars[bar][key], read when asked (never a copied literal)
    local function Def(k, key) return function() return NS.DEFAULTS.castbars[k][key] end end
    local SIDES3 = function() return { { "Left", "LEFT" }, { "Center", "CENTER" }, { "Right", "RIGHT" } } end
    local SIDES2 = function() return { { "Left", "LEFT" }, { "Right", "RIGHT" } } end
    local DIRS = function() return { { "Horizontal", "HORIZONTAL" }, { "Vertical", "VERTICAL" } } end

    ----------------------------------------------------------------------
    -- T-245: the live sample in the PREVIEW box: the selected tab's cast bar or GCD bar, built and
    -- painted by Castbars.lua's sample functions (plain numbers), centred and scaled down to fit.
    -- Hover outlines a piece, a click goes to its section, and the cast bar's name and time can
    -- be dragged (nameX / nameY, timerX / timerY; Shift at release snaps the side; Esc restores).
    -- Everything here is options window only: the real bars are touched only through the "cast" hint of NS.Set.
    ----------------------------------------------------------------------
    local CBm = NS.Castbars
    local pv = { objs = {}, hits = {}, tickHits = {}, t = 0, paintAcc = 0, styleAcc = 0 }
    local txt = {}                         -- text drag state
    local TXT_PX2 = 25
    local watcher = CreateFrame("Frame")   -- its OnUpdate only runs while a button is held
    local function Cfg(tab) return NS.db and NS.db.castbars and NS.db.castbars[tab] end

    local hover = CreateFrame("Frame", nil, box)
    hover:SetFrameLevel(box:GetFrameLevel() + 200)
    hover:EnableMouse(false)
    UI.Tex(hover, "BACKGROUND", C.accentSoft):SetAllPoints()
    UI.Outline(hover, C.accent)
    hover:Hide()
    local function ClearHover(h)
        if h and pv.hovered ~= h then return end
        local was = pv.hovered
        pv.hovered = nil
        hover:Hide()
        if was and GameTooltip:IsShown() and GameTooltip:GetOwner() == was then GameTooltip:Hide() end
    end
    local function ShowHover(h)
        if txt.drag then return end
        local def, o = h.def, h.obj
        local to = def.hoverTo and def.hoverTo(o) or h
        pv.hovered = h
        hover:ClearAllPoints()
        hover:SetPoint("TOPLEFT", to, "TOPLEFT", -1, 1)
        hover:SetPoint("BOTTOMRIGHT", to, "BOTTOMRIGHT", 1, -1)
        hover:Show()
        GameTooltip:SetOwner(h, "ANCHOR_TOP")
        GameTooltip:SetText(def.text and (def.tip .. " — drag to move (Shift: snap)") or def.tip, 1, 1, 1)
        GameTooltip:Show()
    end

    -- the text drag (the same behaviour as the Resources sample's): live X / Y, Shift snaps the side
    local function TextWrite(d, x, y, side, done)
        local cfg = d.cfg
        NS.Set(cfg, d.def.fx, x, "cast")
        NS.Set(cfg, d.def.fy, y, "cast")
        if side then NS.Set(cfg, d.def.side, side, "cast") end
        local now = GetTime()
        if done or now - (txt.at or 0) >= 0.05 then
            txt.at = now
            UI.RefreshAll()
        end
    end
    local function SpotXY(value, region, fs)
        local l, r, b, t = region:GetLeft(), region:GetRight(), region:GetBottom(), region:GetTop()
        if not (l and r and b and t) then return end
        local w = math.max(6, fs:GetStringWidth() or 0)
        local cy = (b + t) / 2
        if value == "LEFT" then return l + 4 + w / 2, cy
        elseif value == "RIGHT" then return r - 4 - w / 2, cy end
        return (l + r) / 2, cy
    end
    local function Nearest(d)
        local es = d.hit:GetEffectiveScale()
        local cx, cy = GetCursorPosition()
        cx, cy = cx / es, cy / es
        local best, bd, bl, bx, by
        for _, e in ipairs(SIDES3()) do
            local x, y = SpotXY(e[2], d.region, d.fs)
            if x then
                local dist = (x - cx) ^ 2 + (y - cy) ^ 2
                if not bd or dist < bd then best, bd, bl, bx, by = e[2], dist, e[1], x, y end
            end
        end
        return best, bl, bx, by
    end
    local function EndText(drop)
        local d = txt.drag
        txt.drag, txt.press = nil, nil
        watcher:SetScript("OnUpdate", nil)
        if txt.dot then txt.dot:Hide() end
        if txt.keys and not InCombatLockdown() then txt.keys:EnableKeyboard(false) end
        if not d then return end
        if GameTooltip:IsShown() and GameTooltip:GetOwner() == d.hit then GameTooltip:Hide() end
        if not drop then
            TextWrite(d, d.ox, d.oy, d.oside, true)
            return
        end
        if IsShiftKeyDown() then
            local value = Nearest(d)
            if value then
                TextWrite(d, 0, 0, value, true)
                return
            end
        end
        TextWrite(d, d.x, d.y, nil, true)
    end
    local function StartText(p0)
        local h = p0.hit
        local def, cfg = h.def, Cfg("cast")
        if not cfg then return end
        local ox, oy = tonumber(cfg[def.fx]) or 0, tonumber(cfg[def.fy]) or 0
        txt.drag = { hit = h, def = def, cfg = cfg, fs = def.region(h.obj), region = h.obj.sb, cx = p0.x, cy = p0.y,
            ox = ox, oy = oy, x = ox, y = oy, oside = cfg[def.side] }
        if not txt.keys then
            local k = CreateFrame("Frame", nil, box)
            -- (SetPropagateKeyboardInput is restricted in combat: Esc-to-cancel is out of combat only)
            k:SetScript("OnKeyDown", function(frame, key)
                if InCombatLockdown() then return end
                if not txt.drag then
                    frame:EnableKeyboard(false)
                    frame:SetPropagateKeyboardInput(true)
                    return
                end
                if key == "ESCAPE" then
                    frame:SetPropagateKeyboardInput(false)
                    EndText(false)
                else
                    frame:SetPropagateKeyboardInput(true)
                end
            end)
            txt.keys = k
        end
        if not InCombatLockdown() then
            txt.keys:EnableKeyboard(true)
            txt.keys:SetPropagateKeyboardInput(true)
        end
        ClearHover(h)
    end
    local function TextTick()
        local p0 = txt.press
        if not p0 then
            if not txt.drag then watcher:SetScript("OnUpdate", nil) end
            return
        end
        if not IsMouseButtonDown("LeftButton") then
            if txt.drag then EndText(false) else watcher:SetScript("OnUpdate", nil) end
            return
        end
        local x, y = GetCursorPosition()
        if not txt.drag then
            local dx, dy = x - p0.x, y - p0.y
            if dx * dx + dy * dy <= TXT_PX2 then return end
            StartText(p0)
            if not txt.drag then return end
        end
        local d = txt.drag
        local es = d.hit:GetEffectiveScale()
        if not (es and es > 0) then return end
        local nx = math.max(-100, math.min(100, math.floor(d.ox + (x - d.cx) / es + 0.5)))
        local ny = math.max(-50, math.min(50, math.floor(d.oy + (y - d.cy) / es + 0.5)))
        if nx ~= d.x or ny ~= d.y then
            d.x, d.y = nx, ny
            TextWrite(d, nx, ny, nil, false)
        end
        local tip
        if IsShiftKeyDown() then
            local value, label, sx, sy = Nearest(d)
            if value then
                if not txt.dot then
                    local dot = CreateFrame("Frame", nil, box)
                    dot:SetSize(9, 9)
                    dot:EnableMouse(false)
                    UI.Tex(dot, "OVERLAY", C.accent):SetAllPoints()
                    txt.dot = dot
                end
                local dot, region = txt.dot, d.region
                dot:SetFrameLevel(box:GetFrameLevel() + 220)
                dot:ClearAllPoints()
                dot:SetPoint("CENTER", region, "BOTTOMLEFT", sx - region:GetLeft(), sy - region:GetBottom())
                dot:Show()
                tip = "Snap: " .. tostring(label)
            end
        end
        if not tip then
            if txt.dot then txt.dot:Hide() end
            tip = ("X %d, Y %d"):format(d.x, d.y)
        end
        if d.tip ~= tip then
            d.tip = tip
            GameTooltip:SetOwner(d.hit, "ANCHOR_TOP")
            GameTooltip:SetText(tip, 1, 1, 1)
            GameTooltip:Show()
        end
    end

    -- the pieces of each tab: where a click goes (section or row title, found by tab), the hit frame's
    -- region, and which are texts (draggable). level: stacking of the hit frames.
    local function Edge(which)
        return { key = "edge" .. which, tip = "Border", target = "Border", level = 2, edge = which,
            region = function(o) return o.anchor end, shown = function(o, s) return s.border == true end }
    end
    local DEFS = {
        cast = {
            { key = "sb", tip = "Fill", target = "Fill", level = 0, region = function(o) return o.sb end },
            Edge("top"), Edge("bottom"), Edge("left"), Edge("right"),
            { key = "icon", tip = "Spell icon", target = "Spell icon", level = 3, region = function(o) return o.icon end },
            { key = "lat", tip = "Latency", target = "Latency", level = 4, region = function(o) return o.latency end },
            { key = "spark", tip = "Spark", target = "Spark", level = 5, pad = 3, region = function(o) return o.spark end },
            { key = "gcd", tip = "Global cooldown mark", target = "Where the global cooldown ends", level = 5, pad = 3,
                region = function(o) return o.gcdLine end },
            { key = "name", tip = "Spell name", target = "Spell name", level = 7, pad = 4, text = true,
                fx = "nameX", fy = "nameY", side = "nameSide", region = function(o) return o.name end },
            { key = "time", tip = "Time", target = "Time", level = 7, pad = 4, text = true,
                fx = "timerX", fy = "timerY", side = "timerSide", region = function(o) return o.time end },
        },
        gcd = {
            { key = "sb", tip = "Fill", target = "Fill", level = 0, region = function(o) return o.sb end },
            Edge("top"), Edge("bottom"), Edge("left"), Edge("right"),
            { key = "spark", tip = "Spark", target = "Spark", level = 5, pad = 3, region = function(o) return o.spark end },
        },
    }
    local function Jump(tab, target) O.GoTo("castbars", tab, target) end

    -- the frame over one piece (made once, parented to the sample's holder so it scales with it)
    local function MakeHit(tab, o, def, region)
        local h = CreateFrame("Frame", nil, o.holder)
        h:EnableMouse(true)
        h:SetFrameLevel(o.holder:GetFrameLevel() + 60 + (def.level or 0))
        h.def, h.obj, h.tab = def, o, tab
        local pad = def.pad or 0
        h:ClearAllPoints()
        if def.edge then
            local t = math.max(3, (tonumber(Cfg(tab) and Cfg(tab).borderSize) or 1) + 2)
            if def.edge == "top" then
                h:SetPoint("TOPLEFT", region, "TOPLEFT"); h:SetPoint("TOPRIGHT", region, "TOPRIGHT"); h:SetHeight(t)
            elseif def.edge == "bottom" then
                h:SetPoint("BOTTOMLEFT", region, "BOTTOMLEFT"); h:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT"); h:SetHeight(t)
            elseif def.edge == "left" then
                h:SetPoint("TOPLEFT", region, "TOPLEFT", 0, -t); h:SetPoint("BOTTOMLEFT", region, "BOTTOMLEFT", 0, t); h:SetWidth(t)
            else
                h:SetPoint("TOPRIGHT", region, "TOPRIGHT", 0, -t); h:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 0, t); h:SetWidth(t)
            end
        else
            h:SetPoint("TOPLEFT", region, "TOPLEFT", -pad, pad)
            h:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", pad, -pad)
        end
        h:SetScript("OnEnter", function(frame) ShowHover(frame) end)
        h:SetScript("OnLeave", function(frame) ClearHover(frame) end)
        if def.text then
            h:SetScript("OnMouseDown", function(frame, button)
                if button ~= "LeftButton" then return end
                local x, y = GetCursorPosition()
                txt.press = { hit = frame, x = x, y = y }
                watcher:SetScript("OnUpdate", TextTick)
            end)
            h:SetScript("OnMouseUp", function(frame, button)
                if button ~= "LeftButton" then return end
                if txt.drag then
                    txt.press = nil
                    EndText(true)
                    return
                end
                local p0 = txt.press
                txt.press = nil
                watcher:SetScript("OnUpdate", nil)
                if p0 and p0.hit == frame and frame:IsMouseOver() then Jump(tab, def.target) end
            end)
        else
            h:SetScript("OnMouseUp", function(frame, button)
                if button == "LeftButton" and frame:IsMouseOver() then Jump(tab, def.target) end
            end)
        end
        return h
    end

    local function Sample(tab)
        local o = pv.objs[tab]
        if o ~= nil then return o or nil end
        local mk
        if CBm then
            if tab == "cast" then mk = CBm.NewCastSample else mk = CBm.NewGCDSample end
        end
        local holder = CreateFrame("Frame", nil, box)
        holder:SetSize(1, 1)
        o = mk and mk(holder) or nil
        if not o then
            holder:Hide()
            pv.objs[tab] = false
            return nil
        end
        o.holder = holder
        pv.objs[tab] = o
        pv.hits[tab] = {}
        for _, def in ipairs(DEFS[tab]) do
            local region = def.region(o)
            if region then pv.hits[tab][#pv.hits[tab] + 1] = MakeHit(tab, o, def, region) end
        end
        return o
    end

    -- lay the selected tab's sample out from the settings, centred and (only ever) scaled down
    local function Place(tab)
        local o = Sample(tab)
        if not o then return end
        local W, H, left, top
        if tab == "cast" then W, H, left, top = CBm.StyleCastSample(o)
        else W, H = CBm.StyleGCDSample(o); left, top = 0, 0 end
        if not W then return end
        local aw, ah = box:GetWidth() - 24, box:GetHeight() - 30
        local fit = (aw > 0 and ah > 0) and math.min(1, aw / math.max(1, W), ah / math.max(1, H)) or 1
        fit = math.max(0.2, fit)
        o.holder:SetScale(fit)
        o.holder:SetSize(math.max(1, W), math.max(1, H))
        o.holder:ClearAllPoints()
        o.holder:SetPoint("CENTER", box, "CENTER", 0, -6 / fit)
        o.anchor:ClearAllPoints()
        o.anchor:SetPoint("TOPLEFT", o.holder, "TOPLEFT", left or 0, -(top or 0))
    end
    -- hit frames only for the pieces that are shown now
    local function SyncHits(tab)
        local o, list, s = pv.objs[tab], pv.hits[tab], Cfg(tab)
        if not (o and list and s) then return end
        for _, h in ipairs(list) do
            local def = h.def
            local region = def.region(o)
            local on = region ~= nil and region:IsShown() == true
            if on and def.shown then on = def.shown(o, s) end
            if on and def.text then on = (region:GetText() or "") ~= "" end
            h:SetShown(on)
            if not on and pv.hovered == h then ClearHover(h) end
        end
        if tab == "cast" then
            -- the channel ticks: a hit frame each, made on demand
            local ticks = o.ticks or {}
            for k = 1, math.max(#ticks, #pv.tickHits) do
                local th = pv.tickHits[k]
                local tex = ticks[k]
                if tex and not th then
                    th = MakeHit("cast", o, { key = "tick" .. k, tip = "Channel tick", target = "Marks on the bar", level = 5,
                        pad = 3, region = function(oo) return oo.ticks and oo.ticks[k] end }, tex)
                    pv.tickHits[k] = th
                end
                if th then
                    th:SetShown(tex ~= nil and tex:IsShown() == true)
                    if not (tex and tex:IsShown()) and pv.hovered == th then ClearHover(th) end
                end
            end
        end
    end
    local function Restyle()
        local tab = O.castTab
        for t, o in pairs(pv.objs) do
            if o then o.holder:SetShown(t == tab) end
        end
        Place(tab)
        SyncHits(tab)
    end
    -- the animation: a cast fills over 2.5 s then rests 0.4 s; with channel colour or ticks on, every
    -- second loop is a channel (drains); the GCD bar runs a 1.5 s loop
    local CAST_LOOP, CAST_FILL = 2.9, 2.5
    local function Paint()
        local tab = O.castTab
        local o = pv.objs[tab]
        if not o then return end
        if tab == "cast" then
            local s = Cfg("cast") or {}
            local idx = math.floor(pv.t / CAST_LOOP)
            local frac = math.min(1, (pv.t - idx * CAST_LOOP) / CAST_FILL)
            local kind = ((s.channelColorOn or s.ticks) and idx % 2 == 1) and "channel" or "cast"
            CBm.PaintCastSample(o, frac, kind)
        else
            CBm.PaintGCDSample(o, (pv.t % 1.5) / 1.5)
        end
    end
    -- only while the page is shown (a hidden frame runs no OnUpdate)
    box:SetScript("OnUpdate", function(_, dt)
        if pv.failed then return end
        pv.t = pv.t + dt
        pv.styleAcc, pv.paintAcc = pv.styleAcc + dt, pv.paintAcc + dt
        local ok, err = pcall(function()
            if pv.styleAcc >= 0.1 then
                pv.styleAcc = 0
                Restyle()                   -- (a slider drag changes settings without a refresh)
            end
            if pv.paintAcc >= 1 / 30 then
                pv.paintAcc = 0
                Paint()
            end
        end)
        if not ok then
            pv.failed = true                -- (one report, then the preview stands still)
            NS.Error("options", "Cast bars preview: " .. tostring(err))
        end
    end)
    box:HookScript("OnHide", function()
        ClearHover()
        if txt.drag then EndText(false) else txt.press = nil; watcher:SetScript("OnUpdate", nil) end
    end)
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsShown() then return end
        local ok, err = pcall(Restyle)
        if not ok then NS.Error("options", "Cast bars preview: " .. tostring(err)) end
    end

    local function Matching(id) return NS.Unlock.Matching(id) end
    local function Anchored(k)
        -- (the worked-out place: the GCD bar that follows the cast bar has { auto = true } saved)
        local pos = (k == "cast") and NS.Castbars.CastPos() or NS.Castbars.GCDPos()
        local rel = pos and pos.relTo
        return rel ~= nil and rel ~= "UIParent"
    end
    local function SizeRows(f, k, id, G, S, on)
        -- (T-667) the cast bar can take the main icon row's width, live (Unlock.WidthFor); then the own width and the
        -- anchor match are not used
        local function Follows() return k == "cast" and G("widthFrom")() == "essential" end
        f:Row("Width", Slider(20, 800, 1, G("width"), S("width")), function() return on() and not Matching(id) and not Follows() end, nil,
            { default = Def(k, "width") })
        -- (T-693) the size first, then what makes the width follow something else
        f:Row("Height", Slider(2, 80, 1, G("height"), S("height")), on, nil, { default = Def(k, "height") })
        if k == "cast" then
            f:Row("Match main icon row width", Toggle(Follows, function(v) S("widthFrom")(v and "essential" or "manual") end), on, nil,
                { help = "Keeps the bar as wide as your main icon row, even when that row changes size." })
        end
        f:Row("Match the anchor's width", Toggle(function() return Matching(id) end, function(v) NS.Unlock.SetMatch(id, v) end),
            function() return on() and Anchored(k) and not Follows() end, nil,
            { help = "Only for a bar you anchored to another frame in unlock mode: it takes that frame's width and follows it." })
        f:Row("Width offset", Slider(-50, 50, 1, function()
            local m = DBc(k).match
            return (m and m.adjust) or 0
        end, function(v) NS.Unlock.SetMatch(id, nil, v) end), function() return on() and Matching(id) end, nil,
            { help = "Makes the bar a few pixels wider or narrower than the frame it matches." })
    end
    local function FillRows(f, G, S, on, k)
        f:Row("Fill texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", G("texture"), S("texture"), function() return G("color")() end)
        end, nil, true, { default = Def(k, "texture") })
        f:Row("Class color", Toggle(G("classColor"), S("classColor")), on, nil,
            { default = Def(k, "classColor"), help = "Colours the fill with your class colour instead of the fill colour below." })
        f:Row("Fill color", Swatch(G("color"), S("color"), true), function() return on() and not G("classColor")() end, nil,
            { default = Def(k, "color") })
        f:Row("Fill opacity", Slider(0.1, 1, 0.05, G("fillAlpha"), S("fillAlpha")), on, nil, { default = Def(k, "fillAlpha") })
        f:Row("Gradient", Toggle(G("gradient"), S("gradient")), on, nil,
            { default = Def(k, "gradient"), help = "Blends the fill into a second colour along the bar." })
        f:Row("Gradient to", Swatch(G("gradientColor"), S("gradientColor"), true), function() return on() and G("gradient")() end, nil,
            { default = Def(k, "gradientColor") })
        f:Row("Gradient direction", Drop(DIRS, G("gradientDir"), S("gradientDir")), function() return on() and G("gradient")() end, nil,
            { default = Def(k, "gradientDir") })
        f:Row("Spark", Toggle(G("spark"), S("spark")), on, nil,
            { default = Def(k, "spark"), help = "A bright line at the leading edge of the fill." })
        f:Section("Background")
        f:Row("Background texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", G("bgTexture"), S("bgTexture"), function() return { 0.55, 0.57, 0.62 } end)
        end, nil, true, { default = Def(k, "bgTexture") })
        f:Row("Background color", Swatch(G("bgColor"), S("bgColor"), true), on, nil, { default = Def(k, "bgColor") })
        f:Section("Border")
        f:Row("Border", Toggle(G("border"), S("border")), on, nil, { default = Def(k, "border") })
        f:Row("Border color", Swatch(G("borderColor"), S("borderColor"), true), function() return on() and G("border")() end, nil,
            { default = Def(k, "borderColor") })
        f:Row("Border size (pixels)", Slider(1, 6, 1, G("borderSize"), S("borderSize")), function() return on() and G("border")() end, nil,
            { default = Def(k, "borderSize") })
    end

    -- Player cast bar
    do
        local f = FormIn(holders.cast, "castbars", "cast", 6, 20, FORM_W)
        local G, S = Mk("cast")
        local function On() return DBc("cast").enabled end
        f:Section("Cast bar")
        f:Row("Show the cast bar", Toggle(G("enabled"), S("enabled")), nil, nil, { default = Def("cast", "enabled") })
        f:Row("Keep Blizzard's cast bar too", Toggle(G("keepBlizzard"), S("keepBlizzard")), On, nil,
            { default = Def("cast", "keepBlizzard"), help = "Shows Blizzard's own cast bar next to this one instead of hiding it." })
        f:Row("Keep it shown between casts", Toggle(G("alwaysShow"), S("alwaysShow")), On, nil,
            { default = Def("cast", "alwaysShow"), help = "Leaves the empty bar on screen when you aren't casting, so you can see where it sits." })
        f:Note(function()
            return "While this cast bar is on, Blizzard's is hidden (no /reload needed either way). Frame name for other addons: NairodCDM_CastBar."
        end)
        f:Section("Size")
        SizeRows(f, "cast", "res:cast", G, S, On)
        f:Section("Fill")
        FillRows(f, G, S, On, "cast")
        f:Section("Spell icon")
        f:Row("Show the icon", Toggle(G("showIcon"), S("showIcon")), On, nil, { default = Def("cast", "showIcon") })
        local function IconOn() return On() and G("showIcon")() end
        f:Row("Icon on the right", Toggle(G("iconRight"), S("iconRight")), IconOn, nil, { default = Def("cast", "iconRight") })
        f:Row("Line between icon and bar", Toggle(G("iconDivider"), S("iconDivider")),
            function() return IconOn() and (G("iconSize")() or 0) <= 0 end, nil, { default = Def("cast", "iconDivider") })
        f:Row("Icon size (0 = inside the bar)", Slider(0, 80, 1, G("iconSize"), S("iconSize")), IconOn, nil,
            { default = Def("cast", "iconSize"), help = "At 0 the icon sits inside the bar; a bigger number sets its size in pixels." })
        f:Row("Icon offset X", Slider(-50, 50, 1, G("iconX"), S("iconX")), IconOn, nil, { default = Def("cast", "iconX") })
        f:Row("Icon offset Y", Slider(-50, 50, 1, G("iconY"), S("iconY")), IconOn, nil, { default = Def("cast", "iconY") })
        f:Section("Spell name")
        f:Row("Show the name", Toggle(G("showName"), S("showName")), On, nil, { default = Def("cast", "showName") })
        local function NameOn() return On() and G("showName")() end
        f:Row("Name position", Drop(SIDES3, G("nameSide"), S("nameSide")), NameOn, nil, { default = Def("cast", "nameSide") })
        f:Row("Name size", Slider(6, 32, 1, G("nameSize"), S("nameSize")), NameOn, nil, { default = Def("cast", "nameSize") })
        f:Row("Name offset X", Slider(-100, 100, 1, G("nameX"), S("nameX")), NameOn, nil,
            { default = Def("cast", "nameX"), help = "Nudges the name sideways. You can also drag it in the preview." })
        f:Row("Name offset Y", Slider(-50, 50, 1, G("nameY"), S("nameY")), NameOn, nil,
            { default = Def("cast", "nameY"), help = "Nudges the name up or down. You can also drag it in the preview." })
        f:Row("Name color", Swatch(G("nameColor"), S("nameColor"), true), NameOn, nil, { default = Def("cast", "nameColor") })
        f:Row("Show the rank", Toggle(G("showRank"), S("showRank")), NameOn, nil,
            { default = Def("cast", "showRank"), help = "Adds the spell's rank after its name, for spells that have ranks." })
        f:Row("Shrink long names to fit", Toggle(G("fitName"), S("fitName")), NameOn, nil,
            { default = Def("cast", "fitName"), help = "Makes the name text smaller so a long spell name fits on the bar." })
        f:Section("Time")
        f:Row("Show the time", Toggle(G("showTimer"), S("showTimer")), On, nil, { default = Def("cast", "showTimer") })
        local function TimeOn() return On() and G("showTimer")() end
        f:Row("Time position", Drop(SIDES3, G("timerSide"), S("timerSide")), TimeOn, nil, { default = Def("cast", "timerSide") })
        f:Row("Time size", Slider(6, 32, 1, G("timerSize"), S("timerSize")), TimeOn, nil, { default = Def("cast", "timerSize") })
        f:Row("Time offset X", Slider(-100, 100, 1, G("timerX"), S("timerX")), TimeOn, nil,
            { default = Def("cast", "timerX"), help = "Nudges the time sideways. You can also drag it in the preview." })
        f:Row("Time offset Y", Slider(-50, 50, 1, G("timerY"), S("timerY")), TimeOn, nil,
            { default = Def("cast", "timerY"), help = "Nudges the time up or down. You can also drag it in the preview." })
        f:Row("Time color", Swatch(G("timerColor"), S("timerColor"), true), TimeOn, nil, { default = Def("cast", "timerColor") })
        f:Row("Show the total (1.2 / 2.5)", Toggle(G("totalTime"), S("totalTime")), TimeOn, nil, { default = Def("cast", "totalTime") })
        f:Section("Font")
        f:Row("Font", function(cell) return UI.MediaPicker(cell, 300, "font", G("font"), S("font")) end, nil, true,
            { default = Def("cast", "font") })
        f:Row("Outline", Drop(OUTLINES, G("outline"), S("outline")), On, nil, { default = Def("cast", "outline") })
        f:Section("Colors by cast")
        f:Row("Own color for channels", Toggle(G("channelColorOn"), S("channelColorOn")), On, nil,
            { default = Def("cast", "channelColorOn"), help = "Uses the channel colour below for channelled spells instead of the normal fill." })
        f:Row("Channel color", Swatch(G("channelColor"), S("channelColor"), true), function() return On() and G("channelColorOn")() end, nil,
            { default = Def("cast", "channelColor") })
        f:Row("Own color when it can't be interrupted", Toggle(G("lockedColorOn"), S("lockedColorOn")), On, nil,
            { default = Def("cast", "lockedColorOn"), help = "Uses the colour below while the cast can't be interrupted." })
        f:Row("Uninterruptible color", Swatch(G("lockedColor"), S("lockedColor"), true), function() return On() and G("lockedColorOn")() end, nil,
            { default = Def("cast", "lockedColor") })
        f:Row("Gray while the target is out of range", Toggle(G("rangeGray"), S("rangeGray")), On, nil,
            { default = Def("cast", "rangeGray"), help = "Greys the bar while your target is out of range for the spell you are casting." })
        f:Row("Empowered spells: red to green by stage", Toggle(G("empowerColors"), S("empowerColors")), On, nil,
            { default = Def("cast", "empowerColors"), help = "Colours an empowered spell's bar from red to green as it reaches each stage." })
        f:Section("Marks on the bar")
        f:Row("Channel ticks", Toggle(G("ticks"), S("ticks")), On, nil,
            { default = Def("cast", "ticks"), help = "Draws a mark on the bar at each tick of a channelled spell." })
        f:Row("Tick color", Swatch(G("tickColor"), S("tickColor"), true), function() return On() and G("ticks")() end, nil,
            { default = Def("cast", "tickColor") })
        f:Row("Mark the last tick", Toggle(G("lastTick"), S("lastTick")), function() return On() and G("ticks")() end, nil,
            { default = Def("cast", "lastTick"), help = "Draws the final tick of a channel in its own colour." })
        f:Row("Last tick color", Swatch(G("lastTickColor"), S("lastTickColor"), true),
            function() return On() and G("ticks")() and G("lastTick")() end, nil, { default = Def("cast", "lastTickColor") })
        f:Row("Your tick counts (spellID=ticks, ...)", function(cell)
            return UI.Edit(cell, 220, function() return NS.Castbars.TicksToText(DBc("cast").tickCounts) end,
                function(v) NS.Set(DBc("cast"), "tickCounts", NS.Castbars.TextToTicks(v), "cast") end)
        end, function() return On() and G("ticks")() end, true)
        f:Note(function() return "About 25 channels are built in, talents included (Castigation, Azure Celerity, Amplification, Quick Draw). Add or override one here as spellID=hits, e.g. 234153=6. Empowered spells always show their stages." end)
        f:Section("Global cooldown mark")
        f:Row("Where the global cooldown ends", Toggle(G("gcdLine"), S("gcdLine")), On, nil,
            { default = Def("cast", "gcdLine"),
                help = "Draws a line on the bar where your global cooldown ends, so you can see when you can queue the next spell." })
        f:Row("GCD line color", Swatch(G("gcdLineColor"), S("gcdLineColor"), true), function() return On() and G("gcdLine")() end, nil,
            { default = Def("cast", "gcdLineColor") })
        f:Section("Latency")
        f:Row("Show latency", Toggle(G("latency"), S("latency")), On, nil,
            { default = Def("cast", "latency"), help = "Marks the end of the bar with your latency: the time the game needs to register your cast." })
        f:Row("Latency color", Swatch(G("latencyColor"), S("latencyColor"), true), function() return On() and G("latency")() end, nil,
            { default = Def("cast", "latencyColor") })
        f:Row("Show latency in ms", Toggle(G("latencyText"), S("latencyText")), function() return On() and G("latency")() end, nil,
            { default = Def("cast", "latencyText"), help = "Writes the latency in milliseconds on the bar." })
        f:Section("Crafting")
        f:Row("Time counts the whole batch", Toggle(G("craftTotal"), S("craftTotal")), On, nil,
            { default = Def("cast", "craftTotal"), help = "When you craft several items at once, the time covers the whole batch instead of one item." })
        f:Row("One bar for the whole batch", Toggle(G("craftMerge"), S("craftMerge")), On, nil,
            { default = Def("cast", "craftMerge"), help = "When you craft several items at once, shows one bar for the whole batch instead of one per item." })
        f:Buttons({
            { "Unlock to move it", function() NS.Display.SetLocked(false); UI.RefreshAll() end, nil, 150 },
            { "Reset position", function()
                NS.Set(DBc("cast"), "pos", { auto = true }, "cast")
            end, nil, 130 },
        })
        f:Finish()
    end

    -- GCD bar
    do
        local f = FormIn(holders.gcd, "castbars", "gcd", 6, 20, FORM_W)
        local G, S = Mk("gcd")
        local function On() return DBc("gcd").enabled end
        f:Section("GCD bar")
        f:Row("Show the GCD bar", Toggle(G("enabled"), S("enabled")), nil, nil, { default = Def("gcd", "enabled") })
        f:Row("Keep it shown between GCDs", Toggle(G("alwaysShow"), S("alwaysShow")), On, nil,
            { default = Def("gcd", "alwaysShow"), help = "Leaves the empty bar on screen between global cooldowns, so you can see where it sits." })
        f:Row("Only in instances", Toggle(G("instanceOnly"), S("instanceOnly")), On, nil,
            { default = Def("gcd", "instanceOnly"), help = "Shows the bar only inside dungeons, raids and other instances." })
        f:Row("Only for instant spells (hide while casting)", Toggle(G("instantOnly"), S("instantOnly")), On, nil,
            { default = Def("gcd", "instantOnly") })
        f:Note(function() return "Frame name for other addons: NairodCDM_GCDBar." end)
        f:Section("Size and direction")
        SizeRows(f, "gcd", "res:gcd", G, S, On)
        f:Row("Orientation", Drop(function()
            return { { "Horizontal", "HORIZONTAL" }, { "Vertical, filling up", "VERTICAL_UP" }, { "Vertical, filling down", "VERTICAL_DOWN" } }
        end, G("orientation"), S("orientation"), 200), On, nil, { default = Def("gcd", "orientation") })
        f:Row("Start full and empty out", Toggle(G("deplete"), S("deplete")), On, nil,
            { default = Def("gcd", "deplete"), help = "The bar starts full and drains during the global cooldown instead of filling up." })
        f:Row("Frame strata", Drop(function()
            return { { "Low", "LOW" }, { "Medium", "MEDIUM" }, { "High", "HIGH" }, { "Dialog", "DIALOG" } }
        end, G("strata"), S("strata")), On, nil,
            { default = Def("gcd", "strata"), help = "Which layer the bar is drawn on. Raise it if other frames cover the bar." })
        f:Section("Fill")
        FillRows(f, G, S, On, "gcd")
        f:Buttons({
            { "Unlock to move it", function() NS.Display.SetLocked(false); UI.RefreshAll() end, nil, 150 },
            { "Reset position", function()
                NS.Set(DBc("gcd"), "pos", NS.CopyTable(NS.DEFAULTS.castbars.gcd.pos), "cast")
            end, nil, 130 },
            -- (Reset can drop the bar on top of the icons: this puts it back above the cast bar)
            { "Above the cast bar", function()
                NS.Set(DBc("gcd"), "pos", { auto = true }, "cast")
            end, nil, 150 },
        })
        f:Finish()
    end
end

S.pageBuilders.castbars = BuildCastbarsPage
