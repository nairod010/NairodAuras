-- Options/ResourceSample: the live sample at the top of the Resources page (power bar, extra mana bar, class resource) and its text drag.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\GroupPages.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 4). It exports S.BuildResourceSample and the position lists / class key the Resources page (PowerPage.lua) reads.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

-- the player's power bar and class resource (Resources.lua)
----------------------------------------------------------------------------
-- T-204: a live sample at the top of the Resources page: the power bar, the extra mana bar and
-- the class resource drawn with the player's look, amount colours, lines and the class look.
-- Plain numbers only (this is the options window). `edit` = { sel = <bar the editors below
-- work on> }, for the buff list. Every Resources.lua call is guarded: a missing one just
-- leaves that feature out of the sample.
----------------------------------------------------------------------------
local SAMPLE_H = 270
-- T-211: the key of the class resource's point colours ("SoulShards", "ComboPoints", ... "Runes"):
-- NS.Resources.ClassKey() once Tracker has it, else the Enum.PowerType name of the class power
local function ResClassKey()
    local R_ = NS.Resources
    if R_ and R_.ClassKey then
        local ok, k = pcall(R_.ClassKey)
        if not ok then NS.Error("resourcesample class key", k) end
        if ok and type(k) == "string" then return k end
    end
    local pt = R_ and R_.ClassPower and R_.ClassPower()
    if pt and Enum and Enum.PowerType then
        for name, v in pairs(Enum.PowerType) do
            if v == pt then return name end
        end
    end
    local _, class = UnitClass("player")
    -- a Feral druid (spec 2) has combo points even out of cat form; the other specs have no class resource
    if class == "DRUID" then
        local SI = C_SpecializationInfo
        local spec = SI and SI.GetSpecialization and SI.GetSpecialization()
        if spec == nil and GetSpecialization then spec = GetSpecialization() end
        if spec == 2 then return "ComboPoints" end
    end
    return nil
end
-- T-240: the text position lists of the Resources page (a bar's dropdown and the sample's Shift snap)
local function ResPowerPos() return { { "Left", "LEFT" }, { "Center", "CENTER" }, { "Right", "RIGHT" } } end
local function ResClassPos()
    return { { "Center", "CENTER" }, { "Left", "LEFT" }, { "Right", "RIGHT" }, { "Above", "ABOVE" },
        { "Left of the bar", "OUTLEFT" }, { "Right of the bar", "OUTRIGHT" } }
end
local function BuildResourceSample(fr, W, edit)
    local R_ = NS.Resources
    local S = { pct = 60, buffOn = false, pick = {} }
    local function RR() return NS.db.resources end

    -- (T-372: every bar, power and class too, is drawn by Resources.lua: NewSample / StyleSample /
    -- PaintSample; this function places them, fills them and hooks the clicks and the text drag)

    -- the sample's own controls
    local function BuffColor(key)
        local cfg = RR()[key]
        local list = cfg and cfg.buffColors
        if type(list) ~= "table" then return nil end
        local want = S.pick[key]
        if want and want > 0 then
            local e = list[want]
            if e and not e.off and e.color then return e.color end
        end
        for _, e in ipairs(list) do
            if not e.off and e.color then return e.color end
        end
        return nil
    end
    local function EnabledBuffs(key)
        local out = {}
        local cfg = RR()[key]
        for i, e in ipairs(cfg and type(cfg.buffColors) == "table" and cfg.buffColors or {}) do
            if not e.off then out[#out + 1] = { i, e } end
        end
        return out
    end
    local title = UI.Text(fr, "Sample amount", 12, C.text)
    title:SetPoint("TOPLEFT", 12, -16)
    local slider = UI.Slider(fr, 0, 100, 1, function() return S.pct end, function(v) S.pct = v end, 200)
    slider:SetPoint("TOPLEFT", 120, -14)
    local buffLabel = UI.Text(fr, "Buff up", 12, C.text)
    buffLabel:SetPoint("TOPLEFT", 420, -16)
    local buffSw = UI.Toggle(fr, function() return S.buffOn end, function(v) S.buffOn = v end)
    buffSw:SetPoint("TOPLEFT", 480, -15)
    local buffDrop = UI.Dropdown(fr, 230, function()
        local out = { { "First enabled buff", 0 } }
        for _, it in ipairs(EnabledBuffs(edit.sel)) do
            out[#out + 1] = { (NS.Catalog.SpellName(it[2].spell) or tostring(it[2].spell)) .. "  |cff8a8f99" .. tostring(it[2].spell) .. "|r", it[1] }
        end
        return out
    end, function() return S.pick[edit.sel] or 0 end, function(v) S.pick[edit.sel] = v end)
    buffDrop:SetPoint("TOPLEFT", 530, -12)
    local rule = UI.Tex(fr, "ARTWORK", C.line)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", 0, -44)
    rule:SetPoint("TOPRIGHT", 0, -44)

    -- T-236: the sample is drawn in a PREVIEW box under the controls, like the group previews
    -- (field background, line outline, a small PREVIEW label); the bars are centred in it
    local BOX_W, BOX_H = W - 12, SAMPLE_H - 56
    local pbox = CreateFrame("Frame", nil, fr)
    pbox:SetFrameLevel(fr:GetFrameLevel())
    pbox:SetPoint("TOPLEFT", 6, -50)
    pbox:SetSize(BOX_W, BOX_H)
    UI.Tex(pbox, "BACKGROUND", C.field):SetAllPoints()
    UI.Outline(pbox, C.line)
    UI.Text(pbox, "PREVIEW", 9, C.dim):SetPoint("TOPLEFT", 8, -6)

    -- the sample bars: a label, then the bar
    local items = {}
    -- T-228: a point of the class resource (segments look) is clickable: it adds a "point N" colour
    -- rule in the editor below (edit.AddPointRule). Hover: an accent outline and a soft fill.
    local function ClearHover(it, hit)
        if hit and it.hovHit ~= hit then return end
        local was = it.hovHit
        it.hovHit = nil
        if it.hov then it.hov:Hide() end
        if was and GameTooltip:IsShown() and GameTooltip:GetOwner() == was then GameTooltip:Hide() end
    end
    local function ShowHover(it, hit)
        if not it.hov then
            local hv = CreateFrame("Frame", nil, it.box)
            hv:EnableMouse(false)
            UI.Tex(hv, "BACKGROUND", C.accentSoft):SetAllPoints()
            UI.Outline(hv, C.accent)
            it.hov = hv
        end
        it.hovHit = hit
        it.hov:SetFrameLevel(fr:GetFrameLevel() + 55)
        it.hov:ClearAllPoints()
        it.hov:SetPoint("TOPLEFT", hit, "TOPLEFT", -1, 1)
        it.hov:SetPoint("BOTTOMRIGHT", hit, "BOTTOMRIGHT", 1, -1)
        it.hov:Show()
        GameTooltip:SetOwner(hit, "ANCHOR_TOP")
        GameTooltip:SetText(("Point %d — add a colour rule"):format(hit.point or 0), 1, 1, 1)
        GameTooltip:Show()
    end
    local function HideHits(it)
        ClearHover(it)
        for _, h in ipairs(it.hits) do h:Hide() end
    end
    -- the hit frame over point j (a segment's frame, o.segs[j] of the class sample)
    local function PointHit(it, j, seg)
        local hit = it.hits[j]
        if not hit then
            hit = CreateFrame("Frame", nil, it.box)
            hit:EnableMouse(true)
            hit:SetScript("OnEnter", function(h) ShowHover(it, h) end)
            hit:SetScript("OnLeave", function(h) ClearHover(it, h) end)
            hit:SetScript("OnMouseUp", function(h, button)
                if button ~= "LeftButton" or not h:IsMouseOver() or not edit.AddPointRule then return end
                local ok, err = pcall(edit.AddPointRule, h.point)
                if not ok then NS.Error("options", "point rule: " .. tostring(err)) end
            end)
            it.hits[j] = hit
        end
        hit.point = j
        hit:SetFrameLevel(fr:GetFrameLevel() + 50)
        hit:ClearAllPoints()
        hit:SetAllPoints(seg)
        hit:Show()
    end
    local function Item(i)
        local it = items[i]
        if not it then
            it = { label = UI.Text(pbox, "", 11, C.dim), hits = {}, ex = {} }
            it.box = CreateFrame("Frame", nil, fr)      -- the parent of the point hits and the hover outline
            items[i] = it
        end
        return it
    end

    ------------------------------------------------------------------------
    -- T-240: drag a bar's text in the sample to move it. Its textX / textY (-60..60) change live,
    -- through the same relayout as the Text X / Y sliders (which follow, about 20 times a second);
    -- Shift at release snaps textPos to the nearest of the bar's position list (X / Y back to 0);
    -- Esc (out of combat) puts back what it was; a click without movement scrolls to the bar's text
    -- row and flashes it. The text's own frame sits above the point hit frames, so the points are
    -- covered only where the text is.
    ------------------------------------------------------------------------
    local TXT_PX2 = 25
    -- T-253: the page's block of each extra bar (its Form:Section title, ExtraBlock below); mana and
    -- Stagger have no block on this page
    local EXTRA_SEC = { souls = "Soul Fragments", salvo = "Arcane Salvo", doomwinds = "Doom Winds", dominion = "Dominion of Argus" }
    local function GoExtra(key)
        local title = EXTRA_SEC[key]
        if not title then return end
        for _, e in ipairs(UI.sections) do
            if e.page == "power" and e.label == title then UI.Reveal(e) return end
        end
    end
    local txt = {}                     -- press / drag state; txt.at: the last slider refresh
    local watcher = CreateFrame("Frame")    -- its OnUpdate only runs while a button is held
    local function TextWrite(cfg, x, y, pos, done)
        -- (per frame while dragging: plain Sets; "res" = Resources.Layout + QueueSync, once a frame)
        NS.Set(cfg, "textX", x, "res")
        NS.Set(cfg, "textY", y, "res")
        if pos then NS.Set(cfg, "textPos", pos, "res") end
        local now = GetTime()
        if done or now - (txt.at or 0) >= 0.05 then
            txt.at = now
            UI.RefreshAll()
        end
    end
    -- where a spot of the list puts the text's centre (the bar's own frame units)
    local function SpotXY(value, region, fs)
        local l, r, b, t = region:GetLeft(), region:GetRight(), region:GetBottom(), region:GetTop()
        if not (l and r and b and t) then return end
        local w, h = math.max(6, fs:GetStringWidth() or 0), math.max(6, fs:GetStringHeight() or 0)
        local cx, cy = (l + r) / 2, (b + t) / 2
        if value == "LEFT" then return l + 4 + w / 2, cy
        elseif value == "RIGHT" then return r - 4 - w / 2, cy
        elseif value == "ABOVE" then return cx, t + 3 + h / 2
        elseif value == "OUTLEFT" then return l - 4 - w / 2, cy
        elseif value == "OUTRIGHT" then return r + 4 + w / 2, cy end
        return cx, cy
    end
    local function Nearest(d)
        local es = d.hit:GetEffectiveScale()
        local cx, cy = GetCursorPosition()
        cx, cy = cx / es, cy / es
        local best, bd, bl, bx, by
        for _, e in ipairs(d.spots()) do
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
            TextWrite(d.cfg, d.ox, d.oy, d.opos, true)
            return
        end
        if IsShiftKeyDown() and d.spots then
            local value = Nearest(d)
            if value then
                TextWrite(d.cfg, 0, 0, value, true)
                return
            end
        end
        TextWrite(d.cfg, d.x, d.y, nil, true)
    end
    local function StartText(p, x, y)
        local h = p.hit
        local cfg = RR()[h.key]
        if not cfg then return end
        local ox, oy = tonumber(cfg.textX) or 0, tonumber(cfg.textY) or 0
        txt.drag = { hit = h, cfg = cfg, fs = h.fs, region = h.region, spots = h.spots, cx = p.x, cy = p.y,
            ox = ox, oy = oy, x = ox, y = oy, opos = cfg.textPos }
        if not txt.keys then
            local k = CreateFrame("Frame", nil, fr)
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
        if GameTooltip:GetOwner() == h then GameTooltip:Hide() end
    end
    local function TextTick()
        local p = txt.press
        if not p then
            if not txt.drag then watcher:SetScript("OnUpdate", nil) end
            return
        end
        if not IsMouseButtonDown("LeftButton") then
            -- (no drag: the release script handles the click)
            if txt.drag then EndText(false) else watcher:SetScript("OnUpdate", nil) end
            return
        end
        local x, y = GetCursorPosition()
        if not txt.drag then
            local dx, dy = x - p.x, y - p.y
            if dx * dx + dy * dy <= TXT_PX2 then return end
            StartText(p, x, y)
            if not txt.drag then return end
        end
        local d = txt.drag
        local es = d.hit:GetEffectiveScale()
        if not (es and es > 0) then return end
        local nx = math.max(-60, math.min(60, math.floor(d.ox + (x - d.cx) / es + 0.5)))
        local ny = math.max(-60, math.min(60, math.floor(d.oy + (y - d.cy) / es + 0.5)))
        if nx ~= d.x or ny ~= d.y then
            d.x, d.y = nx, ny
            TextWrite(d.cfg, nx, ny, nil, false)
        end
        local tip
        if IsShiftKeyDown() and d.spots then
            local value, label, sx, sy = Nearest(d)
            if value then
                if not txt.dot then
                    local dot = CreateFrame("Frame", nil, fr)
                    dot:SetSize(9, 9)
                    dot:EnableMouse(false)
                    UI.Tex(dot, "OVERLAY", C.accent):SetAllPoints()
                    txt.dot = dot
                end
                local dot, region = txt.dot, d.region
                dot:SetFrameLevel(fr:GetFrameLevel() + 120)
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
    -- the frame over an item's text (made once per item, re-aimed at the text on every pass)
    local function TextHit(it, key, fs, region, spots)
        local h = it.textHit
        if not h then
            h = CreateFrame("Frame", nil, fr)
            h:EnableMouse(true)
            h:SetScript("OnEnter", function(frame)
                if txt.drag then return end
                GameTooltip:SetOwner(frame, "ANCHOR_TOP")
                GameTooltip:SetText("Text — drag to move (Shift: snap)", 1, 1, 1)
                GameTooltip:Show()
            end)
            h:SetScript("OnLeave", function(frame)
                if not txt.drag and GameTooltip:GetOwner() == frame then GameTooltip:Hide() end
            end)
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
                local p = txt.press
                txt.press = nil
                watcher:SetScript("OnUpdate", nil)
                if not (p and p.hit == frame and frame:IsMouseOver()) then return end
                -- a click: to the bar's text row of this page, flashed
                local want = frame.key == "class" and "Count position" or (frame.key == "power" and "Text position")
                if not want then GoExtra(frame.key) return end
                for _, e in ipairs(UI.index) do
                    if e.page == "power" and e.label == want then UI.Reveal(e) return end
                end
            end)
            it.textHit = h
        end
        h.key, h.fs, h.region, h.spots = key, fs, region, spots
        h:SetFrameLevel(fr:GetFrameLevel() + 80)
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", fs, "TOPLEFT", -4, 3)
        h:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", 4, -3)
        h:SetShown(fs:IsShown() and (fs:GetText() or "") ~= "")
    end
    -- T-253: the extra bars (souls, stagger, Doom Winds, Dominion) come from Resources.NewExtraSample.
    -- HideExtras: none of them over an item (it shows another bar, or nothing)
    local function HideExtras(it)
        for _, o in pairs(it.ex) do o.anchor:Hide() end
        local h = it.xhit
        if h then
            h:Hide()
            if h.hov then h.hov:Hide() end
            if GameTooltip:IsShown() and GameTooltip:GetOwner() == h then GameTooltip:Hide() end
        end
    end
    -- the frame over a whole extra bar: hover outline, click to its block of the page (below the
    -- text's own frame, so a drag on the text wins)
    local function ExtraHit(it, key, name, anchor)
        local h = it.xhit
        if not h then
            h = CreateFrame("Frame", nil, fr)
            h:EnableMouse(true)
            h:SetScript("OnEnter", function(frame)
                if txt.drag then return end
                if not frame.hov then
                    local hv = CreateFrame("Frame", nil, frame)
                    hv:EnableMouse(false)
                    UI.Tex(hv, "BACKGROUND", C.accentSoft):SetAllPoints()
                    UI.Outline(hv, C.accent)
                    hv:SetPoint("TOPLEFT", -1, 1)
                    hv:SetPoint("BOTTOMRIGHT", 1, -1)
                    frame.hov = hv
                end
                frame.hov:Show()
                GameTooltip:SetOwner(frame, "ANCHOR_TOP")
                GameTooltip:SetText(frame.name .. (EXTRA_SEC[frame.key] and " — click for its settings" or ""), 1, 1, 1)
                GameTooltip:Show()
            end)
            h:SetScript("OnLeave", function(frame)
                if frame.hov then frame.hov:Hide() end
                if GameTooltip:GetOwner() == frame then GameTooltip:Hide() end
            end)
            h:SetScript("OnMouseUp", function(frame, button)
                if button == "LeftButton" and frame:IsMouseOver() then GoExtra(frame.key) end
            end)
            it.xhit = h
        end
        h.key, h.name = key, name
        h:SetFrameLevel(fr:GetFrameLevel() + 60)
        h:ClearAllPoints()
        h:SetAllPoints(anchor)
        h:Show()
    end
    fr:HookScript("OnHide", function()
        if txt.drag then EndText(false) else txt.press = nil; watcher:SetScript("OnUpdate", nil) end
    end)

    local EXTRA_NAME = { souls = "Soul Fragments", salvo = "Arcane Salvo", mana = "Extra mana bar", stagger = "Stagger", doomwinds = "Doom Winds", dominion = "Dominion of Argus" }
    local noneNote = UI.Text(pbox, "No resource bar is on for this spec", 12, C.dim)
    noneNote:SetPoint("CENTER", pbox, "CENTER", 0, 0)
    noneNote:Hide()
    local stage = "controls"     -- which part ran last, for the error text
    local function Update()
        local s = RR()
        local frac = (S.pct or 0) / 100
        -- T-253: the bars the real stack shows for this spec (Resources.IsOn, the power bar too), in
        -- Resources.ORDER (bottom to top); the sample lists them top first
        local function IsOn(key)
            if not (R_ and R_.IsOn) then return key == "power" end
            local ok, v = pcall(R_.IsOn, key)
            return ok and v == true
        end
        local order = (R_ and R_.ORDER) or { "power", "class", "souls", "mana", "stagger", "doomwinds", "dominion" }
        local specs = {}
        local fixedH = 0        -- height the fit cannot scale (the Dominion portal strip)
        for _, key in ipairs(order) do
            if IsOn(key) then
                local sp
                if not (R_ and R_.NewSample and R_.StyleSample and R_.PaintSample) then
                    sp = nil          -- an older core without the sample API: no sample (the page still works)
                elseif key == "class" then
                    local cn
                    if R_.ClassSample then
                        local ok, n = pcall(R_.ClassSample)
                        if not ok then NS.Error("resourcesample class sample", n) end
                        if ok and n then cn = n end
                    end
                    if cn then sp = { key = "class", name = "Class resource", cfg = s.class, class = true } end
                elseif key == "power" then
                    sp = { key = "power", name = "Power bar", cfg = s.power }
                elseif s[key] then
                    sp = { key = key, name = EXTRA_NAME[key] or key, cfg = s[key], extra = true }
                end
                if sp and sp.cfg then table.insert(specs, 1, sp) end
            end
        end
        noneNote:SetShown(#specs == 0)

        -- sizes: the player's own, scaled down to fit the PREVIEW box (width and total height). Each
        -- label + bar is 16 + h + 8 tall; the stack is centred in the box under its PREVIEW label.
        local maxW, sumH = 1, 0
        for _, sp in ipairs(specs) do
            maxW = math.max(maxW, sp.cfg.width or 240)
            sumH = sumH + (sp.cfg.height or 10)
            if sp.key == "dominion" and sp.cfg.display ~= "timer" then fixedH = fixedH + (sp.cfg.timerHeight or 4) end
        end
        local kw = math.min(1, (BOX_W - 24) / maxW)
        local kh = math.min(1, math.max(0.05, (BOX_H - 18 - 8 - (24 * #specs - 8) - fixedH) / math.max(1, sumH)))
        local k = math.min(kw, kh)
        local bpx = s.border and math.max(0, math.floor((s.borderSize or 1) + 0.5)) or 0
        local stack = -8
        for i, sp in ipairs(specs) do
            local it = Item(i)
            sp.w = math.max(20, math.floor((sp.cfg.width or 240) * kw))
            sp.h = math.max(2 * bpx + 2, math.floor((sp.cfg.height or 10) * k + 0.5))
            stage = sp.name
            local o = it.ex[sp.key]
            if not o then
                o = R_.NewSample(sp.key, fr)
                it.ex[sp.key] = o
            end
            -- (the object is laid out at its scaled size here; what it draws tells the stack its height;
            -- a class with no resource, or a bar that failed to draw, gives nil and is left out)
            if o then
                local dw, dh = R_.StyleSample(o, sp.key, sp.w, sp.h)
                if tonumber(dw) then sp.o, sp.dw, sp.dh = o, tonumber(dw), tonumber(dh) end
            end
            stack = stack + 16 + (sp.dh or sp.h) + 8
        end
        local y = -(18 + math.max(0, math.floor((BOX_H - 18 - 6 - stack) / 2)))
        for i, sp in ipairs(specs) do
            stage = sp.name
            local it = Item(i)
            local cfg = sp.cfg
            local w, h = sp.w, sp.h
            local x = math.max(0, math.floor((BOX_W - (sp.dw or w)) / 2))      -- centred; the label stands on the bar's left edge
            if not sp.extra then HideExtras(it) end
            it.label:ClearAllPoints()
            it.label:SetPoint("TOPLEFT", pbox, "TOPLEFT", x, y)
            it.label:SetText(sp.name)
            it.label:Show()
            y = y - 16
            if not sp.class then HideHits(it) end
            if it.textHit then it.textHit:Hide() end
            for key, o in pairs(it.ex) do o.anchor:SetShown(key == sp.key and sp.o ~= nil) end
            local o = sp.o
            if o then
                -- Resources draws the bar (power, class or an extra); the sample places it (centred) and fills it
                o.anchor:ClearAllPoints()
                o.anchor:SetPoint("TOPLEFT", pbox, "TOPLEFT", x, y)
                local opts = { buff = S.buffOn and BuffColor(sp.key) or nil }
                if sp.class and S.buffOn then
                    -- "Buff up": the buffs of the class rules count as up (per-point rules)
                    local up = {}
                    local key = ResClassKey()
                    local ptab = key and type(cfg.points) == "table" and cfg.points[key]
                    for _, r in ipairs(ptab and type(ptab.rules) == "table" and ptab.rules or {}) do
                        if r.buff and not r.off then up[#up + 1] = r.buff; up[r.buff] = true end
                    end
                    opts.buffsUp = up
                end
                R_.PaintSample(o, sp.key, frac, opts)
                if not (sp.class or sp.key == "power") then ExtraHit(it, sp.key, sp.name, o.anchor) end
                -- the text: the bar's own, or Doom Winds' left number (the right one follows the same offsets);
                -- Soul Fragments, Arcane Salvo, Stagger and the power bar snap to the power list, the class resource
                -- to its own (Doom Winds draws its numbers in left / right: its o.text stays empty)
                local fs = (sp.key == "doomwinds" and o.left) or o.text or o.left
                if fs then
                    local spots = (sp.key == "souls" or sp.key == "salvo" or sp.key == "stagger" or sp.key == "power") and ResPowerPos
                        or (sp.class and ResClassPos) or nil
                    TextHit(it, sp.key, fs, o.bar or o.anchor, spots)
                end
                -- the points of the class resource (segments look) are clickable: a "point N" colour rule
                if sp.class and o.look ~= "bar" and ResClassKey() ~= nil then
                    local n = tonumber(o.n) or 0
                    for j = 1, n do
                        if o.segs[j] then PointHit(it, j, o.segs[j]) end
                    end
                    for j = n + 1, #it.hits do
                        if it.hovHit == it.hits[j] then ClearHover(it) end
                        it.hits[j]:Hide()
                    end
                else
                    HideHits(it)         -- (the one-bar look has no single points to click)
                end
            else
                HideExtras(it)
                HideHits(it)
            end
            y = y - (sp.dh or h) - 8
        end
        for i = #specs + 1, #items do
            HideExtras(items[i])
            HideHits(items[i])
            if items[i].textHit then items[i].textHit:Hide() end
            items[i].label:Hide()
        end
    end
    fr:HookScript("OnHide", function() for _, it in pairs(items) do ClearHover(it) end end)
    UI.refreshers[#UI.refreshers + 1] = function()
        if not fr:IsVisible() then return end
        -- protected: a sample error must never stop the refreshers after it (UI.RefreshAll has no pcall)
        stage = "controls"
        local ok, err = pcall(function()
            slider:Refresh()
            buffSw:Refresh()
            buffDrop:Refresh()
            stage = "sample"
            Update()
        end)
        if not ok then NS.Error("options", "Resources sample (" .. tostring(stage) .. "): " .. tostring(err)) end
    end
end

-- what PowerPage.lua (loaded after this file) reads
S.BuildResourceSample, S.SAMPLE_H = BuildResourceSample, SAMPLE_H
S.ResClassKey, S.ResPowerPos, S.ResClassPos = ResClassKey, ResPowerPos, ResClassPos
