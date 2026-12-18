-- StyleDesignerControls: the controls under the Style designer's preview (one form per kind of thing; the right one is shown).
-- Owner: Stylist (UI). Load: part Options, after UI\StyleDesigner.lua.
-- Must not: write the profile or a saved style (the forms change the working style SD.New hands over through X.Work(), and Mark it), or keep a copy of it.
-- Split from UI/StyleDesigner.lua (T-605 plan, step 1). SD.New calls SD.BuildControls(X) once, while the Options window builds the page.
-- X holds what never changes after SD.New made it (D, root, page, W, LTOP, ROWS, ROW_H, rows, MP, BX and the helper functions) and
-- four accessors for what does: Work() the working style, Sel() the picked slot, GetPart() / SetPart(v) the bar set "res" edits.
-- It returns { Reveal, formY, height }: Reveal scrolls the controls into view, formY and height place the save / apply bar under them.
local ADDON, NS = ...
local UI = NS.UI
local C = UI.C

local SD = NS.StyleDesigner
local SH = SD.Shared
local Copy, Free, Lib, Round, Shown = SH.Copy, SH.Free, SH.Lib, SH.Round, SH.Shown
local SizeOf, Stored, Sty, TexBarHas, TextField = SH.SizeOf, SH.Stored, SH.Sty, SH.TexBarHas, SH.TextField
local TEXT_BARS, TEXT_OFF, TEXT_ON, TEX_BARS, TEX_ROWS = SH.TEXT_BARS, SH.TEXT_OFF, SH.TEXT_ON, SH.TEX_BARS, SH.TEX_ROWS

function SD.BuildControls(X)
    local D, root, page, W, LTOP, ROWS, ROW_H, rows, MP, BX = X.D, X.root, X.page, X.W, X.LTOP, X.ROWS, X.ROW_H, X.rows, X.MP, X.BX
    local Mark, Say, Slot, SlotStyle, SlotLabel = X.Mark, X.Say, X.Slot, X.SlotStyle, X.SlotLabel
    local RowOf, PlaceState, PlaceText = X.RowOf, X.PlaceState, X.PlaceText
    local Work, Sel, GetPart, SetPart = X.Work, X.Sel, X.GetPart, X.SetPart

    ------------------------------------------------------------------------
    -- Below: the controls of the picked slot (one form per kind of thing; the right one is shown)
    ------------------------------------------------------------------------
    local CY = LTOP - 22 - ROWS * ROW_H - 4 - ROW_H - 18       -- (under the list and its bars row)
    local ctlHead = UI.Text(root, "", 13, C.text)
    ctlHead:SetPoint("TOPLEFT", 0, CY)
    local FORM_Y = CY - 24
    -- T-291: a click on a bar of the preview picks its controls: scroll the page (the host's scroll
    -- frame, found by walking up) so they are in view
    local function RevealControls()
        local sf = page:GetParent()
        while sf and not sf.SetVerticalScroll do sf = sf:GetParent() end
        if not sf then return end
        local top, at = page:GetTop(), ctlHead:GetTop()
        if not (top and at) then return end
        local max = sf:GetVerticalScrollRange() or 0
        sf:SetVerticalScroll(math.max(0, math.min(max, top - at - 12)))
    end
    local holders, forms = {}, {}
    local function Holder(id)
        local h = CreateFrame("Frame", nil, root)
        h:SetPoint("TOPLEFT", 0, FORM_Y)
        h:SetSize(W, 10)
        h:Hide()
        holders[id] = h
        local g = UI.Form(h, W, "styledesigner", nil, nil)
        forms[id] = g
        return g
    end
    -- the part picker of the pseudo row
    local partDD = UI.Dropdown(root, 200, function()
        return { { "Resource bars", "res" }, { "Cast bar", "cast" }, { "GCD bar", "gcd" } }
    end, GetPart, SetPart)
    partDD:SetPoint("TOPRIGHT", root, "TOPLEFT", W, CY + 2)
    -- which form shows. Registered BEFORE the forms, so on every pass the right holder is visible when
    -- the forms' own refreshers (which skip a hidden holder) run
    local function ShowHolder()
        local which
        local s = Slot()
        if s then which = s.display == "icons" and "icons" or "bars" else which = GetPart() end
        for id, h in pairs(holders) do h:SetShown(id == which) end
        ctlHead:SetText(s and ("Style of " .. SlotLabel(s, Sel()) .. " (" .. (s.display == "icons" and "icons" or "bars") .. ")")
            or "Resource, cast and GCD bars")
        partDD:SetShown(not s)
        if not s then partDD:Refresh() end
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if Work() and root:IsVisible() then ShowHolder() end
    end
    local defaults = { icons = function() return NS.DEFAULTS.style end, bars = function() return NS.DEFAULTS.style end,
        res = function() return NS.DEFAULTS.resources end, cast = function() return NS.DEFAULTS.castbars.cast end,
        gcd = function() return NS.DEFAULTS.castbars.gcd end }

    -- the row builders of one form: tget() -> the table being edited (nil: nothing picked),
    -- dget() -> the table of defaults for a key that isn't set
    local function Rows(g, tget, dget, extraOn)
        local R = {}
        local function On() return Free() and tget() ~= nil and (not extraOn or extraOn()) end
        local function Val(key, fallback)
            local t = tget()
            if not t then return fallback end
            local v = t[key]
            if v == nil then
                local d = dget and dget()
                if d then v = Lib().PathGet(d, key) end
            end
            if v == nil then v = fallback end
            return Shown(v, key)
        end
        local function Put(key, v)
            local t = tget()
            if not t or not Free() then return end
            if type(v) == "table" then v = Copy(v) else v = Stored(v, key) end
            t[key] = v
            Mark()
        end
        -- `also`: a further condition (a row that depends on a toggle above it), greyed while false
        function R.Slider(label, key, lo, hi, fallback, step, also)
            g:Row(function() return label end, function(cell)
                return UI.Slider(cell, lo, hi, step or 1, function() return Val(key, fallback) end, function(v) Put(key, v) end, 130)
            end, also and function() return On() and also() end or On)
        end
        function R.Toggle(label, key, fallback)
            g:Row(function() return label end, function(cell)
                return UI.Toggle(cell, function() return Val(key, fallback) == true end, function(v) Put(key, v and true or false) end)
            end, On)
        end
        function R.Color(label, key, alpha, fallback)
            g:Row(function() return label end, function(cell)
                return UI.Swatch(cell, function() return Val(key, fallback or { 1, 1, 1, 1 }) end, function(v) Put(key, v) end, alpha)
            end, On)
        end
        function R.Media(label, key, kind)
            g:Row(function() return label end, function(cell)
                return UI.MediaPicker(cell, 240, kind, function() return Val(key, nil) end, function(v) Put(key, v) end)
            end, On, true)
        end
        function R.Drop(label, key, items, fallback, w)
            g:Row(function() return label end, function(cell)
                return UI.Dropdown(cell, w or 160, items, function() return Val(key, fallback) end, function(v) Put(key, v) end)
            end, On)
        end
        return R, On, Val, Put
    end
    local OUTLINES = function() return { { "None", "" }, { "Outline", "OUTLINE" }, { "Thick outline", "THICKOUTLINE" } } end

    -- (T-284) the picked slot's place: what it is, and a way back to the automatic one
    local function PlaceRow(g)
        g:Row(function()
            local s = Slot()
            return "Place: " .. (s and PlaceText(s) or "")
        end, function(cell)
            return UI.Button(cell, "Reset to automatic", 150, 24, function()
                local s = Slot()
                if not s or not Free() then return end
                s.place = { auto = true }
                Mark()
                UI.RefreshAll()
            end)
        end, function()
            local s = Slot()
            return Free() and s ~= nil and RowOf(s) ~= nil and PlaceState(s) ~= "auto"
        end, true)
    end

    -- (T-288) where the time, count and name texts stand: the style's own layout (looks.textLayout, dragged
    -- in the preview), or, while it has none, the player's current one
    local function TextsRow(g)
        g:Row(function()
            local own = Work() and type(Work().looks) == "table" and type(Work().looks.textLayout) == "table"
            return own and "Texts: from this style" or "Texts: from my current setup"
        end, function(cell)
            return UI.Button(cell, "Use my current texts", 170, 24, function()
                if not (Work() and Free() and NS.db and type(NS.db.textLayout) == "table") then return end
                if type(Work().looks) ~= "table" then Work().looks = {} end
                Work().looks.textLayout = Copy(NS.db.textLayout)
                Mark()
                UI.RefreshAll()
            end)
        end, function() return Free() and Work() ~= nil end, true)
    end

    -- icons
    do
        local g = Holder("icons")
        PlaceRow(g)
        TextsRow(g)
        local R, On, Val = Rows(g, SlotStyle, defaults.icons)
        -- the icon size keeps the proportions of a group with its own width / height (Looks.SetIconSize)
        g:Row(function() return "Icon size" end, function(cell)
            return UI.Slider(cell, 12, 128, 1, function()
                local st = SlotStyle()
                return st and Shown(SizeOf(st), "iconSize") or 36
            end, function(v)
                local st = SlotStyle()
                if not st or not Free() then return end
                Lib().SetIconSize(st, Stored(v, "iconSize"))
                Mark()
            end, 130)
        end, On)
        R.Slider("Icon spacing", "iconSpacing", -2, 30, 4)
        R.Slider("Icons per row", "perRow", 1, 20, 8)
        R.Drop("Icons grow", "growH", function() return NS.GROW_H_CENTER end, "RIGHT")
        R.Drop("New rows grow", "growV", function() return NS.GROW_V end, "DOWN")
        R.Slider("Icon zoom (%)", "iconZoom", 0, 60, 0)
        R.Toggle("Border", "border", true)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Slider("Time text size", "iconFontSize", 6, 32, 14)
        -- (T-664) the time text can follow the icon's height instead; the format adds a short one (52, 1:50, 3m)
        R.Toggle("Time size follows the icon", "iconTimerAuto", false)
        R.Slider("Time size (% of the icon height)", "iconTimerPct", 20, 80, 40, nil, function()
            return Val("iconTimerAuto", false) == true
        end)
        R.Drop("Time format", "timeFormat", NS.TimeFormatChoices, NS.DEFAULTS.style.timeFormat, 220)
        R.Slider("Stack text size", "iconStackSize", 6, 32, 14)
        R.Slider("Darken on cooldown (%)", "iconDarken", 0, 80, 0, 5)      -- (T-665) with the cooldown grey on
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    -- bars
    do
        local g = Holder("bars")
        PlaceRow(g)
        TextsRow(g)
        local R = Rows(g, SlotStyle, defaults.bars)
        R.Slider("Width", "width", 40, 600, 220)
        R.Slider("Height", "height", 4, 60, 22)
        R.Slider("Spacing between bars", "spacing", 0, 20, 2)
        R.Drop("Bars grow", "grow", function() return NS.GROW_V end, "DOWN")
        R.Slider("Icon zoom (%)", "iconZoom", 0, 60, 0)
        -- (T-694) one column: the fill (texture, colours, spark), the background, the border, then the text
        R.Media("Fill texture", "texture", "statusbar")
        R.Toggle("Class color", "classColor", false)
        R.Color("Fill color", "fillColor", true, { 0.3, 0.65, 1, 1 })
        R.Toggle("Spark", "spark", true)
        R.Media("Background texture", "bgTexture", "statusbar")
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.55 })
        R.Toggle("Border", "border", true)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Slider("Text size", "fontSize", 6, 32, 12)
        R.Slider("Stack text size", "stackSize", 6, 32, 13)
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    -- resource, cast and GCD bars: Looks KEYS.res / cast / gcd
    local function Tbl(name) return function() return Work() and Work()[name] end end
    do
        local g = Holder("res")
        -- (T-291) where the block of resource bars sits on the screen: the style's resPos, or nothing (each
        -- player keeps their own); every group that hangs from the bars follows when the style is applied
        local halfW, halfH = math.floor(UIParent:GetWidth() / 2), math.floor(UIParent:GetHeight() / 2)
        local function SetRes(field, v)
            if not (Work() and Free()) then return end
            if type(Work().resPos) ~= "table" then
                local p = MP.MapPos()
                Work().resPos = { x = p.x, y = p.y }
            end
            Work().resPos[field] = v
            Mark()
        end
        g:Row(function() return "Block position X" end, function(cell)
            return UI.Slider(cell, -halfW, halfW, 1, function() return Round((MP.MapPos()).x) end,
                function(v) SetRes("x", v) end, 130)
        end, function() return Free() and Work() ~= nil end)
        g:Row(function() return "Block position Y" end, function(cell)
            return UI.Slider(cell, -halfH, halfH, 1, function() return Round((MP.MapPos()).y) end,
                function(v) SetRes("y", v) end, 130)
        end, function() return Free() and Work() ~= nil end)
        g:Buttons({
            { "Use my current position", function()
                local S = Sty()
                local p = S and S.ResPos and S.ResPos()
                if p and Work() and Free() then
                    Work().resPos = { x = p.x, y = p.y }
                    Mark()
                else
                    Say("There is no resource bar position to read here.", true)
                end
            end, function() return Free() and Work() ~= nil end, 190 },
            { "Keep each player's own", function()
                if Work() and Free() then Work().resPos = nil; Mark() end
            end, function() return Free() and Work() ~= nil and Work().resPos ~= nil end, 170 },
        })
        g:Note(function()
            return Work() and Work().resPos
                and "Block position: set. Applying the style moves the resource bars there, and every group that hangs from them."
                or "Block position: not set. Each player keeps their own place (drag a bar in the preview, or the screen map, to set it)."
        end, 30)
        local R = Rows(g, Tbl("res"), defaults.res)
        R.Toggle("Show power bar", "power.enabled", true)
        R.Slider("Power bar height", "power.height", 2, 60, 14)
        R.Slider("Class resource height", "class.height", 2, 60, 10)
        R.Slider("Class segment gap", "class.gap", 0, 12, 1)
        -- (T-297) one texture for every bar (the resource bars, the cast bar and the GCD bar), and a bar's own:
        -- a resource bar's is the style's res["key.texture"] (absent = the shared one), the cast and GCD bars
        -- keep theirs in work.cast / work.gcd
        local function TexOn() return Free() and Work() ~= nil end
        g:Row(function() return "Texture for all bars" end, function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", function()
                local t = Work() and Work().res
                return type(t) == "table" and t.texture or nil
            end, function(v)
                if not (Work() and Free() and type(v) == "string") then return end
                for _, name in ipairs({ "res", "cast", "gcd" }) do
                    if type(Work()[name]) ~= "table" then Work()[name] = {} end
                    Work()[name].texture = v
                end
                for key in pairs(Work().res) do          -- (every bar's own choice goes: they all follow this one)
                    if type(key) == "string" and key:find("%.texture$") then Work().res[key] = nil end
                end
                Work().res.textureAll = true             -- (T-300) Apply clears the player's own per-bar textures too
                Mark()
            end, function() return { 0.55, 0.57, 0.62 } end)
        end, TexOn, true)
        g:Block(TEX_ROWS * 28 + 26, function(fr, w)
            UI.Text(fr, "Each bar", 12, C.text):SetPoint("TOPLEFT", 0, -2)
            local colW = math.floor(w / 2)
            local cells = {}
            local function Tint() return { 0.55, 0.57, 0.62 } end
            for i, def in ipairs(TEX_BARS) do
                local cell = CreateFrame("Frame", nil, fr)
                cell:SetSize(colW, 26)
                local lbl = UI.Text(cell, def.label, 12, C.dim)
                lbl:SetPoint("LEFT", 0, 0)
                lbl:SetWidth(112)
                local isRes = def.key ~= "cast" and def.key ~= "gcd"
                local key = isRes and (def.key .. ".texture") or nil
                local pick = UI.MediaPicker(cell, colW - 126, "statusbar", function()
                    if not Work() then return nil end
                    if isRes then return type(Work().res) == "table" and Work().res[key] or nil end
                    local t = Work()[def.key]
                    return type(t) == "table" and t.texture or (type(Work().res) == "table" and Work().res.texture) or nil
                end, function(v)
                    if not (Work() and Free()) then return end
                    if isRes then
                        if type(Work().res) ~= "table" then Work().res = {} end
                        Work().res[key] = v                  -- (nil: the bar follows the shared texture)
                    else
                        if v == nil then return end
                        if type(Work()[def.key]) ~= "table" then Work()[def.key] = {} end
                        Work()[def.key].texture = v
                    end
                    if v ~= nil and type(Work().res) == "table" then Work().res.textureAll = nil end   -- (T-300)
                    Mark()
                end, Tint, isRes and "Same as all bars" or nil)
                pick:SetPoint("LEFT", 118, 0)
                cells[i] = { cell = cell, pick = pick, def = def }
            end
            UI.refreshers[#UI.refreshers + 1] = function()
                if not (Work() and fr:IsVisible()) then return end
                local n = 0
                for _, c in ipairs(cells) do
                    local show = TexBarHas(c.def.key)
                    c.cell:SetShown(show)
                    if show then
                        c.cell:ClearAllPoints()
                        c.cell:SetPoint("TOPLEFT", fr, "TOPLEFT", (n % 2) * colW, -24 - math.floor(n / 2) * 28)
                        n = n + 1
                        c.pick:Refresh()
                        c.pick:Enable(Free())
                    end
                end
            end
        end)
        -- (T-298) which resource bars show their text (the placeholder in the preview): on = the bar's usual
        -- mode, off = none; a bar the spec doesn't show has no toggle
        g:Block(TEX_ROWS * 28 + 26, function(fr, w)
            UI.Text(fr, "Show text on", 12, C.text):SetPoint("TOPLEFT", 0, -2)
            local colW = math.floor(w / 2)
            local cells = {}
            for i, def in ipairs(TEXT_BARS) do
                local cell = CreateFrame("Frame", nil, fr)
                cell:SetSize(colW, 26)
                local lbl = UI.Text(cell, def.label, 12, C.dim)
                lbl:SetPoint("LEFT", 0, 0)
                lbl:SetWidth(112)
                local tg = UI.Toggle(cell, function()
                    local v = BX.TextValue(Work() and Work().res, def.key)
                    return v ~= "none" and v ~= false
                end, function(on)
                    if not (Work() and Free()) then return end
                    if type(Work().res) ~= "table" then Work().res = {} end
                    local off = TEXT_OFF[def.key]
                    if off == nil then off = "none" end
                    Work().res[TextField(def.key)] = on and TEXT_ON[def.key] or off
                    Mark()
                end)
                tg:SetPoint("LEFT", 118, 0)
                cells[i] = { cell = cell, tg = tg, def = def }
            end
            UI.refreshers[#UI.refreshers + 1] = function()
                if not (Work() and fr:IsVisible()) then return end
                local n = 0
                for _, c in ipairs(cells) do
                    local show = TexBarHas(c.def.key)
                    c.cell:SetShown(show)
                    if show then
                        c.cell:ClearAllPoints()
                        c.cell:SetPoint("TOPLEFT", fr, "TOPLEFT", (n % 2) * colW, -24 - math.floor(n / 2) * 28)
                        n = n + 1
                        if c.tg.Refresh then c.tg:Refresh() end
                        if c.tg.Enable then c.tg:Enable(Free()) end
                    end
                end
            end
        end)
        R.Media("Background texture", "bgTexture", "statusbar")
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.6 })
        R.Toggle("Border", "border", true)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Slider("Text size", "fontSize", 6, 32, 12)
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    do
        local g = Holder("cast")
        local R = Rows(g, Tbl("cast"), defaults.cast)
        local W_ = Rows(g, function() return Work() end, nil)
        W_.Drop("Where the cast bar goes", "castPlace", function()
            return { { "Above the resources", "above" }, { "Below the Utility row", "below" }, { "Free (drag it anywhere)", "free" } }
        end, "above", 220)
        -- (T-291) a cast bar dragged in the preview is free at a spot from the resource bar; this clears it
        g:Buttons({
            { "Back to the automatic spot", function()
                if Work() and Free() then Work().castPos = nil; Work().castPlace = "above"; Mark() end
            end, function() return Free() and Work() ~= nil and Work().castPlace == "free" and Work().castPos ~= nil end, 200 },
        })
        R.Slider("Width", "width", 20, 800, 240)
        R.Slider("Height", "height", 2, 60, 20)
        R.Toggle("Show icon", "showIcon", true)
        R.Toggle("Icon on the right", "iconRight", false)
        R.Toggle("Show spell name", "showName", true)
        R.Toggle("Show cast time", "showTimer", true)
        R.Media("Fill texture", "texture", "statusbar")
        R.Toggle("Class color", "classColor", false)
        R.Color("Fill color", "color", true, { 0.9, 0.73, 0.27, 1 })
        R.Toggle("Spark", "spark", true)
        R.Media("Background texture", "bgTexture", "statusbar")
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.6 })
        R.Toggle("Border", "border", true)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Border size", "borderSize", 1, 6, 1)
        R.Slider("Spell name size", "nameSize", 6, 32, 11)
        R.Slider("Timer size", "timerSize", 6, 32, 11)
        R.Drop("Outline", "outline", OUTLINES, "OUTLINE")
        R.Media("Font", "font", "font")
        g:Finish()
    end
    do
        local g = Holder("gcd")
        local R = Rows(g, Tbl("gcd"), defaults.gcd)
        local W_ = Rows(g, function() return Work() end, nil)
        W_.Toggle("Show the GCD bar above the cast bar", "gcdOn", false)
        R.Slider("Height", "height", 2, 60, 10)
        R.Media("Fill texture", "texture", "statusbar")
        R.Toggle("Class color", "classColor", false)
        R.Color("Fill color", "color", true, { 0.27, 0.73, 0.9, 1 })
        R.Toggle("Spark", "spark", true)
        R.Media("Background texture", "bgTexture", "statusbar")
        R.Color("Background color", "bgColor", true, { 0, 0, 0, 0.6 })
        R.Toggle("Border", "border", true)
        R.Color("Border color", "borderColor", true, { 0, 0, 0, 1 })
        R.Slider("Border size", "borderSize", 1, 6, 1)
        g:Finish()
    end
    local ctlH = 0
    for _, h in pairs(holders) do ctlH = math.max(ctlH, h:GetHeight()) end
    return { Reveal = RevealControls, formY = FORM_Y, height = ctlH }
end
