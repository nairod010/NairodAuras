-- Options: the /mab window, its search and the pages not yet split out, built on UIKit's flat theme.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\GeneralPage.lua.
-- Must not: write saved settings except through NS.Set / SetEach / Edit, or call protected API in combat (InCombatLockdown gates).
-- Split in progress (T-577 plan): UI/Options/Base.lua (O, O.Shared), Tree.lua (sidebar), AuraPage.lua, AddPage.lua, GroupPages.lua, CastbarsPage.lua, ProfilesPage.lua, GeneralPage.lua.
-- Layout of the window (build.ps1 -Check flags a direct write of a saved setting in this part):
--   sidebar: the addon's name, the spec being edited, then a tree of the spec's groups with their auras sorted
--            under Cooldowns / Summons / Debuffs / Buffs (click a group to customise it, an aura to edit it,
--            drag auras to reorder or regroup), + New group / + Add aura, and the Profiles and General pages
--   header : the page's title and a line about it, the settings search
--   pages  : group (Layout / Appearance / Text / Effects), aura (General / Load / Stacks & effects / Look), both
--            under a live preview; Add aura, Profiles, General
--   footer : Unlock / Lock, Close
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

-- the names UI/Options/Base.lua shares (read-only aliases; the window's frames win / body / treeChild stay S.win / S.body / S.treeChild)
local WIN_W, WIN_H, SIDE_W, FORM_W = S.WIN_W, S.WIN_H, S.SIDE_W, S.FORM_W
local SCALE_MIN, SCALE_MAX, SCALE_STEP = S.SCALE_MIN, S.SCALE_MAX, S.SCALE_STEP
local pages, builders, header = S.pages, S.builders, S.header
local Spec, CurrentGroup, Style, IsGroupPage, KindOf, GroupsOfKind = S.Spec, S.CurrentGroup, S.Style, S.IsGroupPage, S.KindOf, S.GroupsOfKind
local EditTargets, OneGroup, StyleGet, StyleSet, Sel, HasSel = S.EditTargets, S.OneGroup, S.StyleGet, S.StyleSet, S.Sel, S.HasSel
local GroupItems, GroupName, SOURCE_TEXT, TYPES, TypeOf = S.GroupItems, S.GroupName, S.SOURCE_TEXT, S.TYPES, S.TypeOf
local ParseIDs, Icon, AuraName, AskName, Confirm = S.ParseIDs, S.Icon, S.AuraName, S.AskName, S.Confirm
local ResolvePage, EnsurePage, EnsureAllPages = S.ResolvePage, S.EnsurePage, S.EnsureAllPages
local NewPage, CtrlWheel, FormIn, TabbedPage = S.NewPage, S.CtrlWheel, S.FormIn, S.TabbedPage
local Toggle, Slider, Drop, Swatch = S.Toggle, S.Slider, S.Drop, S.Swatch
local LookRows, OwnLookRows, Matching, OUTLINES = S.LookRows, S.OwnLookRows, S.Matching, S.OUTLINES
local RefreshTree, drag = S.RefreshTree, S.drag      -- (UI/Options/Tree.lua, loaded before this file)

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

local function BuildPowerPage()
    local p = NewPage("power", "Resources", "Your power bar and class resource (combo points, holy power, runes...).")
    local f, content = FormIn(p, "power", nil, 10, 20, FORM_W)
    local function R() return NS.db.resources end
    -- (T-359: the writes below carry the "res" hint: Resources.Layout + QueueSync run once a frame in the core, so
    -- groups matching a resource bar's width follow it; the samples on this page draw from the saved data, so
    -- none needs the new layout in the same frame)
    local function Get(t, k) return function() return R()[t][k] end end
    local function Set(t, k) return function(v) NS.Set(R()[t], k, v, "res") end end
    local function GetA(k) return function() return R()[k] end end
    local function SetA(k) return function(v) NS.Set(R(), k, v, "res") end end
    local function HasClass() return NS.Resources.ClassPower() ~= nil end
    -- T-297: a bar's own texture, under the shared one ("Texture (all bars)", in "Look (both bars)"): the
    -- first entry, "Same as all bars", is nil. It is saved in NS.db.resources[key].texture and redraws
    -- the bars like the shared one does (Resources.TextureOf, where there is one, reads it).
    local function BarTexture(g, key, on)
        g:Row("Texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar",
                function() local t = R()[key]; return type(t) == "table" and t.texture or nil end,
                function(v) local t = R()[key]; if type(t) == "table" then NS.Set(t, "texture", v, "res") end end,
                function() local t = R()[key]; return type(t) == "table" and t.color or { 0.55, 0.57, 0.62 } end,
                "Same as all bars")
        end, on, true)
    end

    -- T-204: the live sample (bar picked in the editors at the end of the page: resEdit.sel)
    local resEdit = { sel = "power" }
    f:Section("Sample")
    f:Block(SAMPLE_H, function(fr, w) BuildResourceSample(fr, w, resEdit) end)

    f:Section("Power bar")
    f:Row("Show the power bar", Toggle(Get("power", "enabled"), Set("power", "enabled")))
    local function PowerOn() return R().power.enabled end
    local function Anchored(key)
        local rel = R()[key].pos and R()[key].pos.relTo
        return rel ~= nil and rel ~= "UIParent"
    end
    local function Matching(key) return NS.Unlock.Matching("res:" .. key) end
    local function MatchRows(key, on)
        f:Row("Match the anchor's width", Toggle(function() return Matching(key) end,
            function(v) NS.Unlock.SetMatch("res:" .. key, v) end), function() return on() and Anchored(key) end)
        f:Row("Width offset", Slider(-50, 50, 1, function()
            local m = R()[key].match
            return (m and m.adjust) or 0
        end, function(v) NS.Unlock.SetMatch("res:" .. key, nil, v) end), function() return on() and Matching(key) end)
    end
    f:Row("Width", Slider(40, 800, 1, Get("power", "width"), Set("power", "width")), function() return PowerOn() and not Matching("power") end)
    MatchRows("power", PowerOn)
    f:Row("Height", Slider(2, 60, 1, Get("power", "height"), Set("power", "height")), PowerOn)
    f:Row("Text", Drop(function()
        return { { "Auto (mana in %, others as a number)", "auto" }, { "Number", "value" }, { "Percent", "percent" },
            { "Number and percent", "both" }, { "None", "none" } }
    end, Get("power", "text"), Set("power", "text"), 240), PowerOn)
    local function PowerText() return PowerOn() and R().power.text ~= "none" end
    f:Row("Text position", Drop(ResPowerPos, Get("power", "textPos"), Set("power", "textPos")), PowerText)
    -- T-239 / T-240: the text's own nudge (also dragged in the sample)
    f:Row("Text X offset", Slider(-60, 60, 1, function() return R().power.textX or 0 end, Set("power", "textX")), PowerText)
    f:Row("Text Y offset", Slider(-60, 60, 1, function() return R().power.textY or 0 end, Set("power", "textY")), PowerText)
    f:Row("Color by power type", Toggle(Get("power", "colorByType"), Set("power", "colorByType")), PowerOn)
    f:Row("Color", Swatch(Get("power", "color"), Set("power", "color"), true), function() return PowerOn() and not R().power.colorByType end)
    BarTexture(f, "power", PowerOn)

    f:Section("Class resource")
    f:Row("Show the class resource", Toggle(Get("class", "enabled"), Set("class", "enabled")))
    local function ClassOn() return R().class.enabled end
    f:Note(function()
        if HasClass() then return "Shown as segments, one per point. Runes recharge in their segment." end
        return "|cffffd100This spec has no class resource to show|r (combo points, holy power, chi, soul shards, arcane charges, essence or runes)."
    end, 26)
    f:Row("Width", Slider(40, 800, 1, Get("class", "width"), Set("class", "width")), function() return ClassOn() and not Matching("class") end)
    MatchRows("class", ClassOn)
    f:Row("Height", Slider(2, 60, 1, Get("class", "height"), Set("class", "height")), ClassOn)
    -- T-200: "segments" (one cell per point) or "bar" (one bar, divider lines between the points)
    local function OneBar() return R().class.look == "bar" end
    f:Row("Look", Drop(function() return { { "Segments", "segments" }, { "One bar with dividers", "bar" } } end,
        function() return R().class.look == "bar" and "bar" or "segments" end, Set("class", "look"), 200), ClassOn)
    f:Note(function()
        local _, class = UnitClass("player")
        if class == "DEATHKNIGHT" then return "Runes always use segments: each rune recharges in its own cell." end
        return ""
    end, 18)
    f:Row("Divider width", Slider(1, 6, 1, function() return R().class.dividerWidth or 1 end, Set("class", "dividerWidth")),
        function() return ClassOn() and OneBar() end)
    f:Row("Divider color", Swatch(function() return R().class.dividerColor or { 0, 0, 0, 1 } end, Set("class", "dividerColor"), true),
        function() return ClassOn() and OneBar() end)
    f:Row("Gap between segments", Slider(0, 12, 1, Get("class", "gap"), Set("class", "gap")),
        function() return ClassOn() and not OneBar() end)
    f:Row("Show the count", Toggle(function() return R().class.showText == true end, Set("class", "showText")), ClassOn)
    local function ClassText() return ClassOn() and R().class.showText == true end
    f:Row("Count position", Drop(ResClassPos,
        function() return R().class.textPos or "CENTER" end, Set("class", "textPos"), 180), ClassText)
    f:Row("Count X offset", Slider(-60, 60, 1, function() return R().class.textX or 0 end, Set("class", "textX")), ClassText)
    f:Row("Count Y offset", Slider(-60, 60, 1, function() return R().class.textY or 0 end, Set("class", "textY")), ClassText)
    f:Row("Count size", Slider(6, 32, 1, function() return R().class.fontSize or R().fontSize end, Set("class", "fontSize")), ClassText)
    f:Row("Color by resource", Toggle(Get("class", "colorByType"), Set("class", "colorByType")), ClassOn)
    f:Row("Color", Swatch(Get("class", "color"), Set("class", "color"), true), function() return ClassOn() and not R().class.colorByType end)
    BarTexture(f, "class", ClassOn)

    f:Section("Per spec")
    f:Note(function() return "Turn either bar off for some specs. The switches above turn it off for all of them." end)
    for i, sp in ipairs(NS.SpecList()) do
        local label = (sp.icon and (Icon(sp.icon) .. " ") or "") .. sp.name
        f:Row(label .. ": power bar", Toggle(function() return NS.Resources.SpecOn("power", sp.tag) end,
            function(v) NS.Resources.SetSpecOn("power", sp.tag, v) end), function() return R().power.enabled end)
        f:Row(label .. ": class resource", Toggle(function() return NS.Resources.SpecOn("class", sp.tag) end,
            function(v) NS.Resources.SetSpecOn("class", sp.tag, v) end),
            function() return R().class.enabled and NS.Resources.ClassPower(i) ~= nil end)
    end

    f:Section("Look (both bars)")
    f:Row("Texture (all bars)", function(cell)
        return UI.MediaPicker(cell, 300, "statusbar", GetA("texture"), SetA("texture"), function() return R().power.color end)
    end, nil, true)
    -- T-300: shown only while some bar has a texture of its own (power, class, mana, stagger, souls, salvo,
    -- Doom Winds, Dominion): one click puts them all back under the shared texture
    local BAR_KEYS = { "power", "class", "mana", "stagger", "souls", "salvo", "doomwinds", "dominion" }
    local function AnyOwnTexture()
        for _, key in ipairs(BAR_KEYS) do
            local t = R()[key]
            if type(t) == "table" and t.texture ~= nil then return true end
        end
        return false
    end
    f:Block(26, function(fr)
        local b = UI.Button(fr, "Use it on every bar", 170, 24, function()
            local list = {}
            for _, key in ipairs(BAR_KEYS) do
                local t = R()[key]
                if type(t) == "table" then list[#list + 1] = t end
            end
            NS.SetEach(list, "texture", nil, "res")
        end)
        b:SetPoint("TOPLEFT", 12, -1)
        UI.refreshers[#UI.refreshers + 1] = function()
            if fr:IsVisible() then b:SetShown(AnyOwnTexture()) end
        end
    end)
    f:Row("Background texture", function(cell)
        return UI.MediaPicker(cell, 300, "statusbar", GetA("bgTexture"), SetA("bgTexture"), function() return { 0.55, 0.57, 0.62 } end)
    end, nil, true)
    f:Row("Background color", Swatch(GetA("bgColor"), SetA("bgColor"), true))
    f:Row("Border", Toggle(GetA("border"), SetA("border")))
    f:Row("Border color", Swatch(GetA("borderColor"), SetA("borderColor"), true), function() return R().border end)
    f:Row("Border size", Slider(1, 6, 1, GetA("borderSize"), SetA("borderSize")), function() return R().border end)
    f:Row("Ease big changes (spending, gaining)", Toggle(GetA("smooth"), SetA("smooth")))
    f:Row("Font", function(cell)
        return UI.MediaPicker(cell, 300, "font", GetA("font"), SetA("font"))
    end, nil, true)
    f:Row("Font size", Slider(6, 32, 1, GetA("fontSize"), SetA("fontSize")))
    f:Row("Outline", Drop(OUTLINES, GetA("outline"), SetA("outline")))

    f:Section("When to show")
    f:Row("Show", Drop(function()
        return { { "Always", "always" }, { "In combat", "combat" }, { "In combat or with an enemy targeted", "combatOrTarget" } }
    end, GetA("visibility"), SetA("visibility"), 260))
    f:Note(function()
        return "While this window is open or the groups are unlocked, both bars stay visible so you can place them. Move them in unlock mode; groups can anchor to them there. Frame names for other addons: MyAuraBars_PowerBar, MyAuraBars_ClassResource."
    end, 30)
    f:Buttons({
        { "Unlock to move them", function() NS.Display.SetLocked(false); UI.RefreshAll() end, nil, 170 },
        { "Reset positions", function()
            NS.Set(R().power, "pos", NS.CopyTable(NS.DEFAULTS.resources.power.pos), "res")
            NS.Set(R().class, "pos", NS.CopyTable(NS.DEFAULTS.resources.class.pos), "res")
        end, nil, 140 },
    })

    -- Doom Winds (Enhancement shaman with Ascendance and Feral Spirit or Rolling Thunder): a
    -- block at the very end of the page, so showing or hiding it moves nothing above it. It
    -- is a form of its own in a holder; the page grows by its height while the spec has the bar.
    f:NewLine()
    local baseH = -f.y + 12
    local blocks = {}
    local curExtra = 0      -- the shown extra block's height (the editors of T-200 sit under it)
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsVisible() then return end
        local extra = 0
        for _, b in ipairs(blocks) do
            local has = b.has()
            b.holder:SetShown(has)
            if has then extra = math.max(extra, b.h) end
        end
        curExtra = extra
        content:SetHeight(baseH + extra)
    end
    -- A block of its own at the end of the page for a bar only some specs have: key = the
    -- resources table, title = the section, has() = does this spec have the bar, fill(g, Get,
    -- Set, On) = the rows after "Show the ... bar". The holders sit at the same place (a spec
    -- has one of the bars at most); the page grows by the shown one's height. The form has the
    -- page's scroll, the holder's distance from the top (UI.Reveal adds it to cell.y) and has()
    -- as `available`, so the search skips its rows while the spec has no bar.
    local function ExtraBlock(key, title, has, fill)
        local holder = CreateFrame("Frame", nil, content)
        holder:SetPoint("TOPLEFT", content, "TOPLEFT", 0, f.y)
        holder:SetSize(FORM_W, 10)
        local g = UI.Form(holder, FORM_W, "power", nil, f.scroll)
        g.offset = -f.y
        g.available = has
        local function T() return R()[key] end
        local function Get(k) return function() local t = T(); return t and t[k] end end
        local function Set(k, hint) return function(v) local t = T(); if t then NS.Set(t, k, v, hint or "res") end end end
        local function On() local t = T(); return t ~= nil and t.enabled == true and NS.Resources.SpecOn(key) end
        g:Section(title)
        g:Row("Show the " .. title .. " bar", Toggle(On, function(v)
            if NS.Resources.SetBarOn then NS.Resources.SetBarOn(key, v == true, NS.SpecKey()); NS.Edit(R(), function() end, "res") end
        end))
        fill(g, Get, Set, On)
        g:Finish()
        blocks[#blocks + 1] = { holder = holder, has = has, h = holder:GetHeight() }
        holder:SetShown(false)
    end
    -- a setter for a value that changes how tall a bar is (a height, a display): what hangs above
    -- it (cast bar, GCD bar, buffs) follows, once for a dragged slider, after the fight in a fight
    -- (Layouts.QueueStackChange); a group the player moved is left alone
    local function QueuedSet(Set, key)
        return Set(key, { "res", "stack" })
    end
    ExtraBlock("doomwinds", "Doom Winds", function()
        local R_ = NS.Resources
        return R_ ~= nil and R_.HasDoomWinds ~= nil and R_.HasDoomWinds() == true
    end, function(g, Get, Set, On)
        g:Row("Width", Slider(40, 800, 1, Get("width"), Set("width")), On)
        g:Row("Height", Slider(2, 60, 1, Get("height"), Set("height")), On)
        g:Row("Color", Swatch(Get("color"), Set("color"), true), On)
        g:Row("Color when due", Swatch(Get("colorDue"), Set("colorDue"), true), On)
        BarTexture(g, "doomwinds", On)
        -- T-253: the numbers' nudge (also dragged in the sample at the top)
        g:Row("Text X offset", Slider(-60, 60, 1, function() return Get("textX")() or 0 end, Set("textX")), On)
        g:Row("Text Y offset", Slider(-60, 60, 1, function() return Get("textY")() or 0 end, Set("textY")), On)
        g:Note(function()
            return "On 12.2 the percentage is an estimate from a measured sample (Blizzard hasn't published the rule). A \"?\" means the count isn't certain yet."
        end, 30)
    end)
    -- Dominion of Argus (Demonology warlock with the talent): five segments, one per demon
    ExtraBlock("dominion", "Dominion of Argus", function()
        local R_ = NS.Resources
        return R_ ~= nil and R_.HasDominion ~= nil and R_.HasDominion() == true
    end, function(g, Get, Set, On)
        -- (Set redraws the real bar at once: Re = Resources.Layout, also in the middle of a portal)
        local function Demons() return On() and (Get("display")() or "demons") ~= "timer" end
        -- the display and the two heights change how tall the bar is: what hangs above it (cast bar,
        -- GCD bar, buffs) follows, once for a dragged slider, after the fight in a fight; a group the
        -- player moved is left alone
        local function SetTall(key) return QueuedSet(Set, key) end
        g:Row("Display", Drop(function()
            return { { "Demons and portal timer", "demons" }, { "Portal timer only", "timer" } }
        end, function() return Get("display")() or "demons" end, SetTall("display"), 220), On)
        g:Row("Number", Drop(function()
            return { { "Active / summoned", "both" }, { "Active", "active" }, { "Summoned", "summoned" }, { "None", "none" } }
        end, function() return Get("count")() or "both" end, Set("count"), 180), Demons)
        g:Row("Width", Slider(40, 800, 1, Get("width"), Set("width")), On)
        g:Row("Height", Slider(2, 60, 1, Get("height"), SetTall("height")), On)
        g:Row("Gap between segments", Slider(0, 12, 1, Get("gap"), Set("gap")), Demons)
        g:Row("Portal timer height", Slider(2, 20, 1, Get("timerHeight"), SetTall("timerHeight")), Demons)
        g:Row("Color", Swatch(Get("color"), Set("color"), true), Demons)
        -- T-253: the number's nudge (also dragged in the sample at the top)
        g:Row("Text X offset", Slider(-60, 60, 1, function() return Get("textX")() or 0 end, Set("textX")), On)
        g:Row("Text Y offset", Slider(-60, 60, 1, function() return Get("textY")() or 0 end, Set("textY")), On)
        g:Row("Portal timer color", Swatch(Get("colorTimer"), Set("colorTimer"), true), On)
        BarTexture(g, "dominion", On)
        g:Note(function()
            return "Summoned = all the demons that came since your last Tyrant, active = those still out. \"Portal timer only\" shows one bar: the portal's seconds on the left, the demons summoned on the right."
        end, 30)
        g:Note(function()
            return "The number is counted from your own casts. A \"?\" means the count isn't certain, for example after a /reload while the portal is open."
        end, 30)
    end)
    -- Soul Fragments (Devourer Demon Hunter): one bar right above the Fury bar
    ExtraBlock("souls", "Soul Fragments", function()
        local R_ = NS.Resources
        return R_ ~= nil and R_.HasSouls ~= nil and R_.HasSouls() == true
    end, function(g, Get, Set, On)
        g:Row("Width", Slider(40, 800, 1, Get("width"), Set("width")), On)
        g:Row("Height", Slider(2, 60, 1, Get("height"), QueuedSet(Set, "height")), On)
        g:Row("Text", Drop(function()
            return { { "Current / needed", "full" }, { "Current", "value" }, { "None", "none" } }
        end, function() return Get("text")() or "full" end, Set("text"), 180), On)
        -- T-253: the text's nudge (also dragged in the sample at the top)
        local function HasText() return On() and (Get("text")() or "full") ~= "none" end
        g:Row("Text X offset", Slider(-60, 60, 1, function() return Get("textX")() or 0 end, Set("textX")), HasText)
        g:Row("Text Y offset", Slider(-60, 60, 1, function() return Get("textY")() or 0 end, Set("textY")), HasText)
        g:Row("Color", Swatch(Get("color"), Set("color"), true), On)
        g:Row("Color when ready", Swatch(Get("colorReady"), Set("colorReady"), true), On)
        g:Row("Color for Collapsing Star", Swatch(Get("colorStar"), Set("colorStar"), true), On)
        BarTexture(g, "souls", On)
        g:Note(function()
            return "The bar fills until Void Metamorphosis can be used. During Metamorphosis it shows the souls towards Collapsing Star."
        end, 30)
    end)

    -- Arcane Salvo (Arcane Mage): one smooth bar right above the class resource (T-255)
    ExtraBlock("salvo", "Arcane Salvo", function()
        local R_ = NS.Resources
        return R_ ~= nil and R_.HasSalvo ~= nil and R_.HasSalvo() == true
    end, function(g, Get, Set, On)
        g:Row("Width", Slider(40, 800, 1, Get("width"), Set("width")), On)
        g:Row("Height", Slider(2, 60, 1, Get("height"), QueuedSet(Set, "height")), On)
        g:Row("Text", Drop(function()
            return { { "Current / maximum", "full" }, { "Current", "value" }, { "None", "none" } }
        end, function() return Get("text")() or "full" end, Set("text"), 180), On)
        local function HasText() return On() and (Get("text")() or "full") ~= "none" end
        g:Row("Text position", Drop(ResPowerPos, function() return Get("textPos")() or "CENTER" end, Set("textPos"), 180), HasText)
        g:Row("Text X offset", Slider(-60, 60, 1, function() return Get("textX")() or 0 end, Set("textX")), HasText)
        g:Row("Text Y offset", Slider(-60, 60, 1, function() return Get("textY")() or 0 end, Set("textY")), HasText)
        g:Row("Color", Swatch(Get("color"), Set("color"), true), On)
        BarTexture(g, "salvo", On)
        g:Note(function()
            local R_ = NS.Resources
            local mx = R_ and R_.SalvoMax and R_.SalvoMax() or 30
            return ("Fills with Arcane Salvo's stacks up to your maximum (read out of combat: %s)."):format(tostring(mx))
        end, 30)
    end)

    ----------------------------------------------------------------------
    -- T-200: colours by amount, colours while a buff is up, and lines, for the power bar,
    -- the extra mana bar and the class resource. One editor at the end of the page (under the
    -- spec's extra block): a dropdown picks the bar, three sections list its steps. The rows
    -- are a pool, one per list entry, placed by Place() on every refresh; the lists are
    -- R()[bar].amountColors / buffColors / lines, nil while empty (Core.lua DEFAULTS).
    ----------------------------------------------------------------------
    do
        local holder = CreateFrame("Frame", nil, content)
        holder:SetSize(FORM_W, 10)
        local function Bars()
            local out = { { "Power bar", "power" } }
            if NS.Resources.HasExtraMana and NS.Resources.HasExtraMana() then out[#out + 1] = { "Extra mana bar", "mana" } end
            out[#out + 1] = { "Class resource", "class" }
            return out
        end
        local function Cur()
            local found = false
            for _, b in ipairs(Bars()) do if b[2] == resEdit.sel then found = true end end
            if not found then resEdit.sel = "power" end
            return resEdit.sel
        end
        local function Tbl() return R()[Cur()] end
        -- T-211: the class resource's key for its point colours (NS.Resources.ClassKey once Tracker
        -- has it, else the Enum.PowerType name of the class power)
        local ClassKeyNow = ResClassKey
        -- the table of a point colours entry: R().class.points[key] (make: create it)
        local function PointsTbl(make)
            local c = R().class
            local k = ClassKeyNow()
            if not (c and k) then return nil end
            if make then
                NS.Edit(c, function(w)
                    if type(w.points) ~= "table" then w.points = {} end
                    if type(w.points[k]) ~= "table" then w.points[k] = {} end
                end, "none")
            end
            return type(c.points) == "table" and c.points[k] or nil
        end
        -- the table and field a list lives in ("points" = the class rules)
        local function Home(key, make)
            if key == "points" then return PointsTbl(make), "rules" end
            return Tbl(), key
        end
        local function List(key)
            local t, field = Home(key)
            return t and type(t[field]) == "table" and t[field] or {}
        end
        local function Item(key, i) return List(key)[i] end
        -- (the writes below carry the "res" hint themselves: Resources.Layout runs once a frame in the core)
        local function Changed() UI.RefreshAll() end
        local function Add(key, item)
            local t, field = Home(key, true)
            if not t then return end
            NS.Edit(t, function(w)
                if type(w[field]) ~= "table" then w[field] = {} end
                w[field][#w[field] + 1] = item
            end, "res")
            Changed()
        end
        local function Remove(key, i)
            local t, field = Home(key)
            if not (t and type(t[field]) == "table") then return end
            NS.Edit(t, function(w)
                table.remove(w[field], i)
                if #w[field] == 0 then w[field] = nil end      -- empty stays nil
            end, "res")
            if key == "points" and next(t) == nil then
                NS.Edit(R().class, function(w)
                    w.points[ClassKeyNow()] = nil
                    if next(w.points) == nil then w.points = nil end
                end, "res")
            end
            Changed()
        end
        local function Move(key, i, d)
            local l = List(key)
            local j = i + d
            if l[i] and l[j] then
                NS.Edit(l, function(w) w[i], w[j] = w[j], w[i] end, "res")
                Changed()
            end
        end
        local function SetField(key, i, field, v)
            local it = Item(key, i)
            if it then NS.Set(it, field, v, "res"); UI.RefreshAll() end
        end
        local function Color(row, key, i, field)
            return UI.Swatch(row, function() local it = Item(key, i); return it and it[field] end,
                function(c) SetField(key, i, field, c) end, true)
        end
        -- the amount: a whole number, 0-100 for a percent
        local function AtEdit(row, key, i)
            return UI.Edit(row, 60, function() local it = Item(key, i); return it and tostring(it.at or 0) or "" end,
                function(v)
                    local n = tonumber(v)
                    local it = Item(key, i)
                    if not (n and it) then return end
                    if it.unit ~= "value" then n = math.max(0, math.min(100, n)) end
                    if n ~= it.at then NS.Set(it, "at", n, "res") end
                end, true)
        end
        local function UnitDrop(row, key, i)
            return UI.Dropdown(row, 96, function()
                return { { "percent", "percent" }, { Cur() == "class" and "points" or "number", "value" } }
            end, function() local it = Item(key, i); return it and it.unit == "value" and "value" or "percent" end,
                function(v) SetField(key, i, "unit", v) end)
        end
        local function OnToggle(row, key, i)
            return UI.Toggle(row, function() local it = Item(key, i); return it ~= nil and not it.off end,
                function(v) SetField(key, i, "off", (not v) or nil) end)
        end
        local function Button(row, text, w, fn, style)
            return UI.Button(row, text, w, 22, fn, style)
        end
        local function Label(row, text, x, w)
            local fs = UI.Text(row, text, 12, C.text)
            fs:SetPoint("LEFT", x, 0)
            if w then fs:SetWidth(w) end
            return fs
        end

        local sections = {}
        local function Spell(id)
            local tex = id and C_Spell.GetSpellTexture(id)
            return Icon(tex, 16) .. " " .. (id and NS.Catalog.SpellName(id) or "?") .. "  |cff8a8f99" .. tostring(id or "") .. "|r"
        end
        local typed = ""
        sections[1] = {
            key = "amountColors", title = "Color by amount",
            note = "From this amount up, the bar takes this colour. Below the lowest step it keeps its normal colour.",
            -- build(row, i) -> a function refreshing the row's widgets
            build = function(row, i, key)
                Label(row, "Step " .. i, 12, 56)
                local at = AtEdit(row, key, i); at:SetPoint("LEFT", 76, 0)
                local unit = UnitDrop(row, key, i); unit:SetPoint("LEFT", 146, 0)
                local sw = Color(row, key, i, "color"); sw:SetPoint("LEFT", 254, 0)
                local rm = Button(row, "Remove", 70, function() Remove(key, i) end, "danger"); rm:SetPoint("RIGHT", -10, 0)
                return function() at:Refresh(); unit:Refresh(); sw:Refresh() end
            end,
            controls = function(parent)
                return { { UI.Button(parent, "Add a step", 110, 24, function()
                    Add("amountColors", { at = 50, unit = "percent", color = { 1, 0.35, 0.3, 1 } })
                end), 110 } }
            end,
        }
        sections[2] = {
            key = "buffColors", title = "Color while a buff is up",
            note = "The first buff in the list wins; a buff colour beats the amount colour.",
            build = function(row, i, key)
                local name = UI.Text(row, "", 12, C.text)
                name:SetPoint("LEFT", 12, 0)
                name:SetWidth(330)
                local sw = Color(row, key, i, "color"); sw:SetPoint("LEFT", 352, 0)
                local on = OnToggle(row, key, i); on:SetPoint("LEFT", 386, 0)
                local up = Button(row, "Up", 44, function() Move(key, i, -1) end); up:SetPoint("LEFT", 436, 0)
                local down = Button(row, "Down", 54, function() Move(key, i, 1) end); down:SetPoint("LEFT", 486, 0)
                local rm = Button(row, "Remove", 70, function() Remove(key, i) end, "danger"); rm:SetPoint("RIGHT", -10, 0)
                return function()
                    local it = Item(key, i)
                    name:SetText(it and Spell(it.spell) or "")
                    sw:Refresh(); on:Refresh()
                    up:Enable(i > 1)
                    down:Enable(i < #List(key))
                end
            end,
            controls = function(parent)
                local id = UI.Edit(parent, 90, function() return typed end, function(v) typed = v or "" end, true)
                local addBtn = UI.Button(parent, "Add by spell ID", 120, 24, function()
                    local n = tonumber(typed)
                    if not n or n <= 0 then NS.Print("type a spell ID first") return end
                    typed = ""
                    Add("buffColors", { spell = n, color = { 1, 0.82, 0.2, 1 } })
                end)
                -- the Cooldown Manager's tracked buffs (the same list as the glow's picker)
                local pick = UI.MenuButton(parent, 230, "Pick a tracked buff", function(root)
                    local lists = NS.Catalog.Lists()
                    for _, k in ipairs({ "buffs", "bars" }) do
                        for _, e in ipairs(lists[k] or {}) do
                            if e.spellID then
                                root:CreateButton(Icon(e.icon) .. " " .. e.name, function()
                                    Add("buffColors", { spell = e.spellID, color = { 1, 0.82, 0.2, 1 } })
                                end)
                            end
                        end
                    end
                end)
                return { { id, 90 }, { addBtn, 120 }, { pick, 230 } }
            end,
        }
        sections[3] = {
            key = "lines", title = "Lines",
            note = "A line across the bar at this amount. The optional \"reached\" colour is used once the bar is filled up to the line.",
            build = function(row, i, key)
                Label(row, "Line " .. i, 12, 50)
                local at = AtEdit(row, key, i); at:SetPoint("LEFT", 66, 0)
                local unit = UnitDrop(row, key, i); unit:SetPoint("LEFT", 136, 0)
                local w = UI.Edit(row, 36, function() local it = Item(key, i); return it and tostring(it.width or 2) or "" end,
                    function(v)
                        local n = tonumber(v)
                        if n then SetField(key, i, "width", math.max(1, math.min(10, n))) end
                    end, true)
                w:SetPoint("LEFT", 242, 0)
                Label(row, "px", 282, 20)
                local sw = Color(row, key, i, "color"); sw:SetPoint("LEFT", 306, 0)
                Label(row, "Reached", 342, 56)
                local reached = UI.Toggle(row, function() local it = Item(key, i); return it ~= nil and it.reached ~= nil end,
                    function(v)
                        local it = Item(key, i)
                        if not it then return end
                        if v then
                            local c = it.color or { 1, 1, 1, 0.8 }
                            NS.Set(it, "reached", { c[1], c[2], c[3], c[4] or 1 }, "res")
                        else
                            NS.Set(it, "reached", nil, "res")
                        end
                    end)
                reached:SetPoint("LEFT", 400, 0)
                local rsw = Color(row, key, i, "reached"); rsw:SetPoint("LEFT", 444, 0)
                Label(row, "On", 480, 20)
                local on = OnToggle(row, key, i); on:SetPoint("LEFT", 504, 0)
                local rm = Button(row, "Remove", 70, function() Remove(key, i) end, "danger"); rm:SetPoint("RIGHT", -10, 0)
                return function()
                    local it = Item(key, i)
                    at:Refresh(); unit:Refresh(); w:Refresh(); sw:Refresh(); reached:Refresh(); on:Refresh()
                    rsw:Refresh()
                    rsw:Enable(it ~= nil and it.reached ~= nil)
                end
            end,
            controls = function(parent)
                return { { UI.Button(parent, "Add a line", 110, 24, function()
                    Add("lines", { at = 50, unit = "percent", width = 2, color = { 1, 1, 1, 0.8 } })
                end), 110 } }
            end,
        }

        -- T-211: point colours of the class resource (R().class.points[key].rules and the
        -- resource-specific tables). Shown only while "Class resource" is picked.
        local POINT_NAMES = { SoulShards = "Soul shards", ComboPoints = "Combo points", HolyPower = "Holy power",
            Chi = "Chi", ArcaneCharges = "Arcane charges", Essence = "Essence", Runes = "Runes" }
        -- which point the Shard Instability preset lights: ONE constant, to change when the choice is made
        -- ("next" = the next empty shard, "newest" = the newest full one, "fixed" = shard POINT)
        local SHARD_INSTABILITY_WHICH = "next"
        local SHARD_INSTABILITY_BUFF = 1260269
        local function MaxPoints()
            local ok, n = pcall(NS.Resources.ClassSample)
            return (ok and type(n) == "number" and n >= 1) and n or 10
        end
        local function SubGet(sub, field)
            local t = PointsTbl()
            return t and type(t[sub]) == "table" and t[sub][field] or nil
        end
        -- defaults: fields to fill in when the table is made (a colour for each swatch)
        local function SubSet(sub, field, v, defaults)
            local t = PointsTbl(true)
            if not t then return end
            NS.Edit(t, function(w)
                if type(w[sub]) ~= "table" then w[sub] = {} end
                for k, d in pairs(defaults or {}) do
                    if w[sub][k] == nil then w[sub][k] = { d[1], d[2], d[3], d[4] } end
                end
                w[sub][field] = v
            end, "res")
            UI.RefreshAll()
        end
        local WHICH = function()
            return { { "Point N", "fixed" }, { "Newest full point", "newest" }, { "Next empty point", "next" } }
        end
        -- a card row for the resource-specific settings: label, then widgets; refresh() runs on every pass
        local function FixedRow(show, build)
            return { show = show, build = build }
        end
        local function OnWhen(sub, defaults)
            return function(row, x)
                local tg = UI.Toggle(row, function() return SubGet(sub, "on") == true end,
                    function(v) SubSet(sub, "on", v or nil, defaults) end)
                tg:SetPoint("LEFT", x, 0)
                return tg
            end
        end
        local function SubSwatch(row, sub, field, default, x)
            local sw = UI.Swatch(row, function() return SubGet(sub, field) or default end,
                function(c) SubSet(sub, field, c) end, true)
            sw:SetPoint("LEFT", x, 0)
            return sw
        end
        local CHARGED = { color = { 1, 0.8, 0.2, 1 } }
        local RUNES = { ready = { 0.4, 0.85, 0.4, 1 }, recharging = { 0.45, 0.45, 0.5, 1 }, soonest = { 1, 0.85, 0.3, 1 } }
        local REGEN = { color = { 0.7, 0.9, 1, 0.6 } }
        sections[4] = {
            key = "points", title = "Point colours",
            visible = function() return Cur() == "class" and ClassKeyNow() ~= nil end,
            titleFn = function() return "Point colours: " .. (POINT_NAMES[ClassKeyNow() or ""] or "class resource") .. " (this spec)" end,
            note = "Colour single points. The first rule that applies wins; a rule with a buff only while that buff is up. These beat the colour by amount.",
            build = function(row, i, key)
                local which = UI.Dropdown(row, 130, WHICH, function() local it = Item(key, i); return it and it.which or "fixed" end,
                    function(v) SetField(key, i, "which", v) end)
                which:SetPoint("LEFT", 12, 0)
                local pt = UI.Edit(row, 40, function() local it = Item(key, i); return it and tostring(it.point or 1) or "" end,
                    function(v)
                        local n = tonumber(v)
                        if n then SetField(key, i, "point", math.max(1, math.min(MaxPoints(), math.floor(n)))) end
                    end, true)
                pt:SetPoint("LEFT", 148, 0)
                local sw = Color(row, key, i, "color"); sw:SetPoint("LEFT", 194, 0)
                local buff = UI.Edit(row, 64, function() local it = Item(key, i); return it and it.buff and tostring(it.buff) or "" end,
                    function(v)
                        local n = tonumber(v)
                        SetField(key, i, "buff", (n and n > 0) and n or nil)
                    end, true)
                buff:SetPoint("LEFT", 224, 0)
                local name = UI.Text(row, "", 12, C.text)
                name:SetPoint("LEFT", 294, 0)
                name:SetWidth(120)
                local pick = UI.MenuButton(row, 100, "Pick buff", function(root)
                    local lists = NS.Catalog.Lists()
                    for _, k in ipairs({ "buffs", "bars" }) do
                        for _, e in ipairs(lists[k] or {}) do
                            if e.spellID then
                                root:CreateButton(Icon(e.icon) .. " " .. e.name, function()
                                    SetField(key, i, "buff", e.spellID)
                                end)
                            end
                        end
                    end
                end)
                pick:SetPoint("LEFT", 420, 0)
                local on = OnToggle(row, key, i); on:SetPoint("LEFT", 530, 0)
                local up = Button(row, "Up", 40, function() Move(key, i, -1) end); up:SetPoint("LEFT", 576, 0)
                local down = Button(row, "Down", 48, function() Move(key, i, 1) end); down:SetPoint("LEFT", 620, 0)
                local rm = Button(row, "Remove", 70, function() Remove(key, i) end, "danger"); rm:SetPoint("RIGHT", -10, 0)
                return function()
                    local it = Item(key, i)
                    which:Refresh(); pt:Refresh(); sw:Refresh(); buff:Refresh(); on:Refresh()
                    pt:SetShown(it ~= nil and (it.which or "fixed") == "fixed")
                    if it and it.buff then
                        local tex = C_Spell.GetSpellTexture(it.buff)
                        name:SetText(Icon(tex, 14) .. " " .. (NS.Catalog.SpellName(it.buff) or "?"))
                    else
                        name:SetText("|cff8a8f99always|r")
                    end
                    up:Enable(i > 1)
                    down:Enable(i < #List(key))
                end
            end,
            -- resource-specific rows, each shown for its resource only
            fixed = {
                FixedRow(function() return ClassKeyNow() == "ComboPoints" end, function(row)
                    Label(row, "Colour charged points", 12, 170)
                    local tg = OnWhen("charged", CHARGED)(row, 190)
                    local sw = SubSwatch(row, "charged", "color", CHARGED.color, 238)
                    local note = UI.Text(row, "", 11, C.dim)
                    note:SetPoint("LEFT", 272, 0)
                    note:SetWidth(500)
                    return function()
                        local readable = true
                        if NS.Resources.ChargedReadable then
                            local ok, v = pcall(NS.Resources.ChargedReadable)
                            if ok and v == false then readable = false end
                        end
                        tg:Refresh(); sw:Refresh()
                        -- only faded, never disabled: Enable(false) would take the clicks too, and the
                        -- colour still works out of combat (decision: the option is not dropped)
                        tg:SetAlpha(readable and 1 or 0.6); sw:SetAlpha(readable and 1 or 0.6)
                        note:SetText(readable and "" or "The game hides charged points in combat: this colour shows out of combat only.")
                    end
                end),
                FixedRow(function() return ClassKeyNow() == "Runes" end, function(row)
                    Label(row, "Colour each rune by state", 12, 170)
                    local tg = OnWhen("runes", RUNES)(row, 190)
                    Label(row, "Ready", 240, 44)
                    local a = SubSwatch(row, "runes", "ready", RUNES.ready, 286)
                    Label(row, "Recharging", 324, 70)
                    local b = SubSwatch(row, "runes", "recharging", RUNES.recharging, 396)
                    Label(row, "Next back", 434, 66)
                    local c = SubSwatch(row, "runes", "soonest", RUNES.soonest, 504)
                    return function() tg:Refresh(); a:Refresh(); b:Refresh(); c:Refresh() end
                end),
                FixedRow(function() return ClassKeyNow() == "Essence" end, function(row)
                    Label(row, "Show the refilling point", 12, 170)
                    local tg = OnWhen("regen", REGEN)(row, 190)
                    local sw = SubSwatch(row, "regen", "color", REGEN.color, 238)
                    return function() tg:Refresh(); sw:Refresh() end
                end),
            },
            controls = function(parent)
                local out = { { UI.Button(parent, "Add a rule", 110, 24, function()
                    Add("points", { which = "fixed", point = 1, color = { 1, 0.35, 0.3, 1 } })
                end), 110 } }
                -- Affliction only: the Shard Instability preset (which point it lights: SHARD_INSTABILITY_WHICH)
                out[2] = { UI.Button(parent, "Shard Instability: highlight the free shard", 300, 24, function()
                    Add("points", { which = SHARD_INSTABILITY_WHICH, point = 1, buff = SHARD_INSTABILITY_BUFF,
                        color = { 0.95, 0.55, 1.0, 1 } })
                end), 300, function()
                    local _, class = UnitClass("player")
                    if not (class == "WARLOCK" and ClassKeyNow() == "SoulShards") then return false end
                    local SI = C_SpecializationInfo
                    local spec = SI and SI.GetSpecialization and SI.GetSpecialization()
                    if spec == nil and GetSpecialization then spec = GetSpecialization() end
                    return spec == 1
                end }
                return out
            end,
        }

        -- T-228: a click on a point of the sample adds one "point N, always" rule (no buff, the default
        -- colour), switches the editor to the class resource, scrolls to the new row and flashes it.
        -- Nothing is added without a class resource; N is held to the resource's point count.
        resEdit.AddPointRule = function(n)
            if not ClassKeyNow() then return end
            n = math.max(1, math.min(MaxPoints(), math.floor(tonumber(n) or 1)))
            resEdit.sel = "class"
            Add("points", { which = "fixed", point = n, color = { 1, 0.35, 0.3, 1 } })
            local row = sections[4].rows[#List("points")]
            if row then
                -- (the page body is resized by the refresh: scroll once it has settled)
                C_Timer.After(0.05, function()
                    if p:IsVisible() and row:IsShown() then UI.Reveal({ form = f, cell = row }) end
                end)
            end
            return row
        end

        -- the header: a title and the bar to edit
        local tick = UI.Tex(holder, "ARTWORK", C.accent)
        tick:SetSize(3, 11)
        tick:SetPoint("TOPLEFT", 2, -15)
        local head = UI.Text(holder, "COLOURS AND LINES", 11, C.dim)
        head:SetPoint("TOPLEFT", 12, -14)
        local rule = UI.Tex(holder, "ARTWORK", C.line)
        rule:SetHeight(1)
        rule:SetPoint("LEFT", head, "RIGHT", 10, 0)
        rule:SetPoint("RIGHT", holder, "LEFT", FORM_W, 0)
        local pickLabel = UI.Text(holder, "Edit the", 12, C.text)
        pickLabel:SetPoint("TOPLEFT", 12, -44)
        local pick = UI.Dropdown(holder, 220, Bars, Cur, function(v) resEdit.sel = v end)
        pick:SetPoint("TOPLEFT", 80, -40)

        local ROW_H = 32
        for _, s in ipairs(sections) do
            s.rows, s.refresh = {}, {}
            s.titleFS = UI.Text(holder, s.title, 13, C.text)
            s.noteFS = UI.Text(holder, s.note, 11, C.dim)
            s.noteFS:SetWordWrap(true)
            s.noteFS:SetWidth(FORM_W - 8)
            s.ctl = s.controls(holder)
        end

        local function NewCard(parent)
            local row = CreateFrame("Frame", nil, parent)
            row:SetSize(FORM_W, ROW_H - 2)
            row.bg = UI.Tex(row, "BACKGROUND", C.card)
            row.bg:SetAllPoints()
            UI.Outline(row, { 1, 1, 1, 0.045 })
            return row
        end
        local function HideSection(s)
            s.titleFS:Hide()
            s.noteFS:Hide()
            for _, row in ipairs(s.rows) do row:Hide() end
            for _, fx in ipairs(s.fixedRows or {}) do if fx.row then fx.row:Hide() end end
            for _, c in ipairs(s.ctl) do c[1]:Hide() end
        end
        local function Place()
            pick:Refresh()
            local y = -76
            for _, s in ipairs(sections) do
                if s.visible and not s.visible() then HideSection(s) else
                local list = List(s.key)
                s.titleFS:SetText(s.titleFn and s.titleFn() or s.title)
                s.titleFS:Show()
                s.titleFS:ClearAllPoints()
                s.titleFS:SetPoint("TOPLEFT", 12, y)
                y = y - 22
                s.noteFS:Show()
                s.noteFS:ClearAllPoints()
                s.noteFS:SetPoint("TOPLEFT", 12, y)
                y = y - 20
                -- resource-specific rows (one card each, for the resource they belong to)
                s.fixedRows = s.fixedRows or {}
                for fi, def in ipairs(s.fixed or {}) do
                    local fx = s.fixedRows[fi]
                    if not fx then
                        fx = {}
                        s.fixedRows[fi] = fx
                    end
                    if def.show() then
                        if not fx.row then
                            fx.row = NewCard(holder)
                            fx.refresh = def.build(fx.row)
                        end
                        fx.row:Show()
                        fx.row:ClearAllPoints()
                        fx.row:SetPoint("TOPLEFT", 0, y)
                        y = y - ROW_H
                        fx.refresh()
                    elseif fx.row then
                        fx.row:Hide()
                    end
                end
                for i = 1, math.max(#s.rows, #list) do
                    if i <= #list and not s.rows[i] then
                        local row = CreateFrame("Frame", nil, holder)
                        row:SetSize(FORM_W, ROW_H - 2)
                        row.bg = UI.Tex(row, "BACKGROUND", C.card)
                        row.bg:SetAllPoints()
                        UI.Outline(row, { 1, 1, 1, 0.045 })
                        -- T-228: a row can be flashed by UI.Reveal (row.y: its place in the page body)
                        row.flash = UI.Tex(row, "BORDER", C.accentSoft)
                        row.flash:SetAllPoints()
                        row.flash:Hide()
                        s.rows[i] = row
                        s.refresh[i] = s.build(row, i, s.key)
                    end
                    local row = s.rows[i]
                    if row then
                        row:SetShown(i <= #list)
                        if i <= #list then
                            row:ClearAllPoints()
                            row:SetPoint("TOPLEFT", 0, y)
                            row.y = y - (baseH + curExtra)
                            y = y - ROW_H
                            s.refresh[i]()
                        end
                    end
                end
                local x = 0
                for _, c in ipairs(s.ctl) do
                    if not c[3] or c[3]() then
                        c[1]:Show()
                        c[1]:ClearAllPoints()
                        c[1]:SetPoint("TOPLEFT", x, y - 2)
                        c[1]:Refresh()
                        x = x + c[2] + 8
                    else
                        c[1]:Hide()
                    end
                end
                y = y - 34
                end
            end
            holder:SetHeight(-y + 10)
        end
        -- after the extra block's own refresher (registered above): place under it, size the page
        UI.refreshers[#UI.refreshers + 1] = function()
            if not p:IsVisible() then return end
            Place()
            holder:ClearAllPoints()
            holder:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(baseH + curExtra))
            content:SetHeight(baseH + curExtra + holder:GetHeight())
        end
    end
    f:Finish()
end

----------------------------------------------------------------------------
-- Search
----------------------------------------------------------------------------

local PAGE_NAMES = { bars = "Bar groups", icons = "Icon groups", resources = "Resource groups", power = "Resources", castbars = "Cast bars",
    aura = "Aura", add = "Add aura", profiles = "Profiles", general = "General", styledesigner = "Style designer" }
local TAB_NAMES = { layout = "Layout", appearance = "Appearance", text = "Text", effects = "Effects",
    general = "General", load = "Load", stacks = "Stacks & effects", look = "Look", bars = "Bars", icons = "Icons", pandemic = "Pandemic", procs = "Procs" }

local function BuildSearch(parent)
    local box = UI.Field(parent, 220, 24)
    local hint = UI.Text(box, "Search settings...", 12, C.dim)
    hint:SetPoint("LEFT", 6, 0)
    local results = CreateFrame("Frame", nil, parent)
    results:SetFrameStrata("FULLSCREEN_DIALOG")
    results:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -2)
    results:SetWidth(320)
    UI.Tex(results, "BACKGROUND", C.side):SetAllPoints()
    UI.Outline(results, C.accent)
    results:Hide()
    local buttons = {}
    for i = 1, 10 do
        local b = CreateFrame("Button", nil, results)
        b:SetSize(318, 24)
        b:SetPoint("TOPLEFT", 1, -1 - (i - 1) * 24)
        UI.Tex(b, "HIGHLIGHT", C.accentSoft):SetAllPoints()
        b.text = UI.Text(b, "", 12, C.text)
        b.text:SetPoint("LEFT", 8, 0)
        b.where = UI.Text(b, "", 10, C.dim, "RIGHT")
        b.where:SetPoint("RIGHT", -8, 0)
        b:SetScript("OnClick", function(self)
            local e = self.entry
            results:Hide()
            box.eb:SetText("")
            box.eb:ClearFocus()
            if e.page == "bars" or e.page == "icons" then O.groupTab = e.tab or O.groupTab
            elseif e.page == "resources" then O.resTab = e.tab or O.resTab
            elseif e.page == "castbars" then O.castTab = e.tab or O.castTab
            elseif e.page == "aura" then
                O.auraTab = e.tab or O.auraTab
                -- aura settings need an aura: take the group's first if none is picked
                if not Sel() then
                    local list = NS.BarList(Spec())
                    for i, cfg in ipairs(list) do
                        if NS.GroupOf(cfg, Spec()) == CurrentGroup() then O.selected = i break end
                    end
                    O.selected = O.selected or (list[1] and 1 or nil)
                end
            end
            O.ShowPage(e.page)
            UI.Reveal(e)
        end)
        buttons[i] = b
    end
    -- the index is filled as pages are built: build the rest when the search starts
    box.eb:HookScript("OnEditFocusGained", EnsureAllPages)
    box.eb:SetScript("OnTextChanged", function(e)
        local q = e:GetText():lower()
        if #q >= 2 then EnsureAllPages() end
        hint:SetShown(q == "")
        if #q < 2 then results:Hide() return end
        local n = 0
        for _, entry in ipairs(UI.index) do
            if n >= #buttons then break end
            -- (a form with an `available` function, such as the Doom Winds block, only shows while it says true)
            local avail = entry.form and entry.form.available
            if (not avail or avail()) and entry.label:lower():find(q, 1, true) then
                n = n + 1
                local b = buttons[n]
                b.entry = entry
                b.text:SetText(entry.label)
                local where = PAGE_NAMES[entry.page] or entry.page
                if entry.tab then where = where .. " > " .. (TAB_NAMES[entry.tab] or entry.tab) end
                b.where:SetText(where)
                b:Show()
            end
        end
        for i = n + 1, #buttons do buttons[i]:Hide() end
        results:SetHeight(math.max(1, n) * 24 + 2)
        results:SetShown(n > 0)
    end)
    box.eb:SetScript("OnEscapePressed", function(e) e:SetText(""); e:ClearFocus() end)
    box.eb:SetScript("OnEnterPressed", function()
        if results:IsShown() and buttons[1]:IsShown() then buttons[1]:Click() end
    end)
    return box
end

----------------------------------------------------------------------------
-- The window
----------------------------------------------------------------------------

local function NavButton(parent, text, icon, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(SIDE_W, 32)
    b.sel = UI.Tex(b, "BACKGROUND", C.accentSoft)
    b.sel:SetAllPoints()
    b.bar = UI.Tex(b, "ARTWORK", C.accent)
    b.bar:SetPoint("TOPLEFT")
    b.bar:SetPoint("BOTTOMLEFT")
    b.bar:SetWidth(3)
    UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.04 }):SetAllPoints()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(16, 16)
    b.icon:SetPoint("LEFT", 18, 0)
    b.icon:SetTexture(icon)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.text = UI.Text(b, text, 13, C.text)
    b.text:SetPoint("LEFT", b.icon, "RIGHT", 10, 0)
    b:SetScript("OnClick", onClick)
    return b
end

local function Build()
    local win = CreateFrame("Frame", "MyAuraBarsOptions", UIParent)
    S.win = win
    -- NS.optionsShown follows our own Show / Hide calls (the core reads it, never NS.Options).
    -- Not OnShow / OnHide: the game skips OnHide for a Hide() on a frame that is already
    -- invisible (interface hidden with Alt-Z, then combat starts and hides it). Nothing may
    -- call win:SetShown (the hooks would not see it).
    hooksecurefunc(win, "Show", function() NS.optionsShown = true end)
    -- (a hook runs after the OnShow / OnHide scripts, which set the flag themselves first, below;
    -- the Hide hook also redraws the bars, because no OnHide ran for a Hide() on an invisible frame)
    hooksecurefunc(win, "Hide", function()
        -- (a normal Hide: OnHide already cleared the flag and redrew; only a flag still true needs it)
        if NS.optionsShown then
            NS.optionsShown = false
            NS.Display.UpdatePreview()
        end
    end)
    win:SetSize(WIN_W, WIN_H)
    win:SetPoint("CENTER")
    win:SetFrameStrata("DIALOG")
    win:SetToplevel(true)
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    O.SetScale(NS.acct.optScale or 1, true)
    -- T-238: Ctrl + wheel anywhere on the window (the scroll areas do the same themselves)
    win:EnableMouseWheel(true)
    win:SetScript("OnMouseWheel", function(_, d) if IsControlKeyDown() then O.WheelScale(d) end end)
    win:Hide()
    tinsert(UISpecialFrames, "MyAuraBarsOptions")
    -- a soft shadow: rings of faint black growing out of the edge
    for i = 1, 8 do
        local sh = win:CreateTexture(nil, "BACKGROUND", nil, -8)
        sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.007)
        sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
        sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
    end
    local winBg = UI.Tex(win, "BACKGROUND", C.bg)
    winBg:SetAllPoints()
    UI.Outline(win, { 1, 1, 1, 0.09 })
    -- the accent line along the top, fading out to the right
    local topLine = win:CreateTexture(nil, "OVERLAY")
    topLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    topLine:SetPoint("TOPLEFT", 1, -1)
    topLine:SetPoint("TOPRIGHT", -1, -1)
    topLine:SetHeight(2)
    topLine:SetGradient("HORIZONTAL", CreateColor(0.31, 0.76, 0.97, 1), CreateColor(0.31, 0.76, 0.97, 0.05))

    -- sidebar
    local side = CreateFrame("Frame", nil, win)
    side:SetPoint("TOPLEFT")
    side:SetPoint("BOTTOMLEFT")
    side:SetWidth(SIDE_W)
    UI.Tex(side, "BACKGROUND", C.side):SetAllPoints()
    local sideLine = UI.Tex(side, "BORDER", C.line)
    sideLine:SetPoint("TOPRIGHT")
    sideLine:SetPoint("BOTTOMRIGHT")
    sideLine:SetWidth(1)
    -- the name: a mark of three bars, then "NairodCDM"
    local mark = CreateFrame("Frame", nil, side)
    mark:SetSize(20, 18)
    mark:SetPoint("TOPLEFT", 18, -22)
    for i, w in ipairs({ 20, 14, 8 }) do
        local b = UI.Tex(mark, "ARTWORK", C.accent)
        b:SetSize(w, 4)
        b:SetPoint("TOPLEFT", 0, -(i - 1) * 7)
        b:SetAlpha(1 - (i - 1) * 0.28)
    end
    local logo = UI.Text(side, "|cff4fc3f7Nairod|rCDM", 19, C.text)
    logo:SetPoint("LEFT", mark, "RIGHT", 9, 0)
    local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(NS.ADDON, "Version")
    local ver = UI.Text(side, "v" .. tostring(version or "?"), 10, C.faint)
    ver:SetPoint("BOTTOMLEFT", logo, "BOTTOMRIGHT", 7, 2)

    local specDD = UI.Dropdown(side, SIDE_W - 36, function()
        local out = {}
        for _, s in ipairs(NS.SpecList()) do
            out[#out + 1] = { (s.icon and (Icon(s.icon) .. " ") or "") .. s.name .. (NS.IsCurrentSpec(s.tag) and " |cff80ff80(playing)|r" or ""), s.tag }
        end
        return out
    end, Spec, function(v)
        O.spec = v
        O.selected = nil
        O.group = nil
        if O.page == "aura" then O.page = "group" end
    end)
    specDD:SetPoint("TOPLEFT", 18, -54)

    -- bottom: new group / add aura, then Profiles and General
    local general = NavButton(side, "General", 136243, function() O.ShowPage("general") end)
    general:SetPoint("BOTTOMLEFT", 0, 10)
    local designer = NavButton(side, "Style designer", "Interface\\Icons\\Trade_Engraving", function() O.ShowPage("styledesigner") end)
    designer:SetPoint("BOTTOMLEFT", general, "TOPLEFT", 0, 0)
    local profiles = NavButton(side, "Profiles", 133743, function() O.ShowPage("profiles") end)
    profiles:SetPoint("BOTTOMLEFT", designer, "TOPLEFT", 0, 0)
    -- Bar groups / Icon groups, each with a small drawn sign instead of an icon
    local function Glyph(b, icons)
        b.icon:SetTexture(nil)
        local g = CreateFrame("Frame", nil, b)
        g:SetSize(16, 16)
        g:SetPoint("CENTER", b.icon, "CENTER")
        if icons then
            for i = 0, 3 do
                local t = UI.Tex(g, "ARTWORK", C.accent)
                t:SetSize(7, 7)
                t:SetPoint("TOPLEFT", (i % 2) * 9, -math.floor(i / 2) * 9)
            end
        else
            for i, w in ipairs({ 16, 12, 8 }) do
                local t = UI.Tex(g, "ARTWORK", C.accent)
                t:SetSize(w, 4)
                t:SetPoint("TOPLEFT", 0, -(i - 1) * 6)
            end
        end
    end
    local castNav = NavButton(side, "Cast bars", nil, function() O.ShowPage("castbars") end)
    castNav:SetPoint("BOTTOMLEFT", profiles, "TOPLEFT", 0, 0)
    do  -- a drawn sign: a bar with a spark
        castNav.icon:SetTexture(nil)
        local g = CreateFrame("Frame", nil, castNav)
        g:SetSize(16, 16)
        g:SetPoint("CENTER", castNav.icon, "CENTER")
        local frame = UI.Tex(g, "ARTWORK", { C.accent[1], C.accent[2], C.accent[3], 0.35 })
        frame:SetSize(16, 7)
        frame:SetPoint("LEFT", 0, 0)
        local fill = UI.Tex(g, "ARTWORK", C.accent)
        fill:SetSize(10, 7)
        fill:SetPoint("LEFT", 0, 0)
        local spark = UI.Tex(g, "OVERLAY", { 1, 1, 1, 0.9 })
        spark:SetSize(2, 11)
        spark:SetPoint("CENTER", fill, "RIGHT", 0, 0)
    end
    local powerNav = NavButton(side, "Resources", nil, function() O.ShowPage("power") end)
    powerNav:SetPoint("BOTTOMLEFT", castNav, "TOPLEFT", 0, 0)
    do  -- a drawn sign: a long bar over a row of segments
        powerNav.icon:SetTexture(nil)
        local g = CreateFrame("Frame", nil, powerNav)
        g:SetSize(16, 16)
        g:SetPoint("CENTER", powerNav.icon, "CENTER")
        local t = UI.Tex(g, "ARTWORK", C.accent)
        t:SetSize(16, 5)
        t:SetPoint("TOPLEFT", 0, -2)
        for i = 0, 2 do
            local seg = UI.Tex(g, "ARTWORK", C.accent)
            seg:SetSize(4, 4)
            seg:SetPoint("TOPLEFT", i * 6, -10)
            seg:SetAlpha(0.7)
        end
    end
    local resNav = NavButton(side, "Resource groups", nil, function() O.ShowPage("resources") end)
    resNav:SetPoint("BOTTOMLEFT", powerNav, "TOPLEFT", 0, 0)
    do  -- segments in rows
        resNav.icon:SetTexture(nil)
        local g = CreateFrame("Frame", nil, resNav)
        g:SetSize(16, 16)
        g:SetPoint("CENTER", resNav.icon, "CENTER")
        for row = 0, 1 do
            for i = 0, 2 do
                local seg = UI.Tex(g, "ARTWORK", C.accent)
                seg:SetSize(4, 5)
                seg:SetPoint("TOPLEFT", i * 6, -2 - row * 8)
                if row == 1 and i == 2 then seg:SetAlpha(0.35) end
            end
        end
    end
    local iconsNav = NavButton(side, "Icon groups", nil, function() O.ShowPage("icons") end)
    iconsNav:SetPoint("BOTTOMLEFT", resNav, "TOPLEFT", 0, 0)
    Glyph(iconsNav, true)
    local barsNav = NavButton(side, "Bar groups", nil, function() O.ShowPage("bars") end)
    barsNav:SetPoint("BOTTOMLEFT", iconsNav, "TOPLEFT", 0, 0)
    Glyph(barsNav, false)
    local sep = UI.Tex(side, "BORDER", C.line)
    sep:SetPoint("BOTTOMLEFT", barsNav, "TOPLEFT", 14, 6)
    sep:SetPoint("BOTTOMRIGHT", barsNav, "TOPRIGHT", -14, 6)
    sep:SetHeight(1)
    local newGroup = UI.Button(side, "+ New group", (SIDE_W - 42) / 2, 24, function()
        local from = CurrentGroup()
        -- (a copy keeps its sizes; one from the defaults gets the screen's: NS.NewGroup in Core/Data.lua)
        local gid = NS.NewGroup(Spec(), "bars", from)
        if gid then O.SelectGroup(gid) end
    end)
    newGroup:SetPoint("BOTTOMLEFT", sep, "TOPLEFT", 4, 8)
    local addAura = UI.Button(side, "+ Add aura", (SIDE_W - 42) / 2, 24, function() O.ShowPage("add") end, "accent")
    addAura:SetPoint("LEFT", newGroup, "RIGHT", 6, 0)

    -- the tree, between the spec picker and those buttons
    local treeSF = CreateFrame("ScrollFrame", nil, side, "ScrollFrameTemplate")
    treeSF:SetPoint("TOPLEFT", 6, -90)
    treeSF:SetPoint("BOTTOMRIGHT", newGroup, "TOPLEFT", SIDE_W - 30, 10)
    treeSF:ClearAllPoints()
    treeSF:SetPoint("TOPLEFT", side, "TOPLEFT", 6, -90)
    treeSF:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -20, 280)
    local treeChild = CreateFrame("Frame", nil, treeSF)
    S.treeChild = treeChild
    treeChild:SetSize(SIDE_W - 22, 1)
    treeSF:SetScrollChild(treeChild)
    CtrlWheel(treeSF)
    local ghost = CreateFrame("Frame", nil, UIParent)
    ghost:SetFrameStrata("TOOLTIP")
    ghost:SetHeight(22)
    UI.Tex(ghost, "BACKGROUND", C.raised):SetAllPoints()
    UI.Outline(ghost, C.accent)
    ghost.text = UI.Text(ghost, "", 12, C.text, "CENTER")
    ghost.text:SetPoint("CENTER")
    ghost:Hide()
    drag.ghost = ghost
    drag.line = UI.Tex(treeChild, "OVERLAY", C.accent)
    drag.line:SetHeight(2)
    drag.line:Hide()

    -- header (drag the window by it)
    local head = CreateFrame("Frame", nil, win)
    head:SetPoint("TOPLEFT", side, "TOPRIGHT", 0, 0)
    head:SetPoint("TOPRIGHT")
    head:SetHeight(76)
    head:EnableMouse(true)
    head:RegisterForDrag("LeftButton")
    head:SetScript("OnDragStart", function() win:StartMoving() end)
    head:SetScript("OnDragStop", function() win:StopMovingOrSizing() end)
    -- a faint accent glow behind the title
    local glow = head:CreateTexture(nil, "BACKGROUND")
    glow:SetTexture("Interface\\Buttons\\WHITE8X8")
    glow:SetAllPoints()
    glow:SetGradient("VERTICAL", CreateColor(0.31, 0.76, 0.97, 0), CreateColor(0.31, 0.76, 0.97, 0.07))
    header.title = UI.Text(head, "", 22, C.text)
    header.title:SetPoint("TOPLEFT", 24, -18)
    header.subtitle = UI.Text(head, "", 12, C.dim)
    header.subtitle:SetPoint("TOPLEFT", header.title, "BOTTOMLEFT", 0, -6)
    local close = CreateFrame("Button", nil, head)
    close:SetSize(26, 26)
    close:SetPoint("TOPRIGHT", -12, -12)
    close.x = UI.Text(close, "x", 16, C.dim, "CENTER")
    close.x:SetPoint("CENTER", 0, 1)
    close:SetScript("OnEnter", function() close.x:SetTextColor(unpack(C.danger)) end)
    close:SetScript("OnLeave", function() close.x:SetTextColor(unpack(C.dim)) end)
    close:SetScript("OnClick", function() win:Hide() end)
    local search = BuildSearch(head)
    search:SetPoint("RIGHT", close, "LEFT", -12, 0)
    -- T-241: a small scale slider left of the search box. While the thumb is held only the % label
    -- follows: rescaling the window under the cursor moves the slider itself and makes it jump, so
    -- the scale is applied once on release (a click on the track applies at once, on its release).
    -- Right-click resets to 100 %. Ctrl + wheel works over the whole window (O.WheelScale).
    local zoom = CreateFrame("Frame", nil, head)
    zoom:SetSize(110 + 8 + 62, 20)
    zoom:SetPoint("RIGHT", search, "LEFT", -14, 0)
    local zs = CreateFrame("Slider", nil, zoom)
    zs:SetPoint("LEFT")
    zs:SetSize(110, 16)
    zs:SetOrientation("HORIZONTAL")
    zs:SetMinMaxValues(SCALE_MIN, SCALE_MAX)
    zs:SetValueStep(SCALE_STEP)
    zs:SetObeyStepOnDrag(true)
    local ztrack = UI.Tex(zs, "BACKGROUND", C.off)
    ztrack:SetPoint("LEFT")
    ztrack:SetPoint("RIGHT")
    ztrack:SetHeight(4)
    local zthumb = zs:CreateTexture(nil, "OVERLAY")
    zthumb:SetTexture("Interface\\Buttons\\WHITE8x8")
    zthumb:SetVertexColor(1, 1, 1, 1)
    zthumb:SetSize(9, 14)
    zs:SetThumbTexture(zthumb)
    local zfill = UI.Tex(zs, "ARTWORK", C.accent)
    zfill:SetPoint("LEFT", ztrack, "LEFT")
    zfill:SetPoint("RIGHT", zthumb, "CENTER")
    zfill:SetHeight(4)
    local zlabel = UI.Text(zoom, "Scale 100%", 11, C.dim)
    zlabel:SetPoint("LEFT", zs, "RIGHT", 8, 0)
    local zheld, zbusy = false, false
    local function ZoomShow(v) zlabel:SetText(("Scale %d%%"):format(v * 100 + 0.5)) end
    zs:SetScript("OnValueChanged", function(_, v)
        if zbusy then return end
        ZoomShow(v)                       -- (live label only; applied on release)
    end)
    zs:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then zheld = true end end)
    zs:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then
            zheld = false
            O.SetScale(1)
        elseif zheld then
            zheld = false
            O.SetScale(zs:GetValue())
        end
    end)
    zs:SetScript("OnHide", function() zheld = false end)
    zs:SetScript("OnEnter", function()
        GameTooltip:SetOwner(zs, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Window scale — drag (Ctrl+wheel also works); right-click: 100%", 1, 1, 1)
        GameTooltip:Show()
    end)
    zs:SetScript("OnLeave", function() if GameTooltip:GetOwner() == zs then GameTooltip:Hide() end end)
    UI.refreshers[#UI.refreshers + 1] = function()
        if zheld then return end          -- (never move the thumb under the mouse)
        local v = win and win:GetScale() or 1
        zbusy = true
        zs:SetValue(v)
        zbusy = false
        ZoomShow(v)
    end
    header.title:SetPoint("RIGHT", zoom, "LEFT", -20, 0)
    local headLine = UI.Tex(head, "BORDER", C.line)
    headLine:SetPoint("BOTTOMLEFT")
    headLine:SetPoint("BOTTOMRIGHT")
    headLine:SetHeight(1)

    -- footer
    local foot = CreateFrame("Frame", nil, win)
    foot:SetPoint("BOTTOMLEFT", side, "BOTTOMRIGHT", 0, 0)
    foot:SetPoint("BOTTOMRIGHT")
    foot:SetHeight(48)
    UI.Tex(foot, "BACKGROUND", { 0, 0, 0, 0.18 }):SetAllPoints()
    local footLine = UI.Tex(foot, "BORDER", C.line)
    footLine:SetPoint("TOPLEFT")
    footLine:SetPoint("TOPRIGHT")
    footLine:SetHeight(1)
    local lock = UI.Button(foot, "Unlock groups", 130, 26, function()
        NS.Display.SetLocked(not NS.db.locked)
        UI.RefreshAll()
    end)
    lock:SetPoint("LEFT", 20, 0)
    local status = UI.Text(foot, "", 11, C.dim)
    status:SetPoint("LEFT", lock, "RIGHT", 14, 0)
    local closeB = UI.Button(foot, "Close", 120, 26, function() win:Hide() end, "accent")
    closeB:SetPoint("RIGHT", -20, 0)

    local body = CreateFrame("Frame", nil, win)
    S.body = body
    body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
    body:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", 0, 2)

    -- the pages are built on first view (O.ShowPage / EnsurePage)
    builders.power = BuildPowerPage
    for id, build in pairs(S.pageBuilders) do builders[id] = build end     -- every page in UI/Options/*.lua; power is still built here

    UI.onRefresh = function()
        if not win:IsShown() then return end
        if O.selected and not NS.BarList(Spec())[O.selected] then O.selected = nil end
        CurrentGroup()
        if not pages[O.page] then
            if not builders[O.page] then O.page = ResolvePage(O.page) end   -- "group" -> Bar / Icon groups
            local first = #UI.refreshers + 1
            EnsurePage(O.page)
            -- a page built now missed this pass: refresh just its widgets
            for i = first, #UI.refreshers do UI.refreshers[i]() end
            for pid, pgx in pairs(pages) do pgx.frame:SetShown(pid == O.page) end
        end
        local pg = pages[O.page]
        local function Txt(v) return type(v) == "function" and v() or v end
        header.title:SetText(Txt(pg.title) or "")
        header.subtitle:SetText(Txt(pg.subtitle) or "")
        specDD:Refresh()
        lock:SetLabel(NS.db.locked and "Unlock groups" or "Lock groups")
        status:SetText(NS.IsCurrentSpec(Spec()) and "" or ("|cffffd100Editing " .. NS.SpecName(Spec()) .. "|r: changes show when you play it."))
        profiles.sel:SetShown(O.page == "profiles"); profiles.bar:SetShown(O.page == "profiles")
        barsNav.sel:SetShown(O.page == "bars"); barsNav.bar:SetShown(O.page == "bars")
        iconsNav.sel:SetShown(O.page == "icons"); iconsNav.bar:SetShown(O.page == "icons")
        resNav.sel:SetShown(O.page == "resources"); resNav.bar:SetShown(O.page == "resources")
        powerNav.sel:SetShown(O.page == "power"); powerNav.bar:SetShown(O.page == "power")
        castNav.sel:SetShown(O.page == "castbars"); castNav.bar:SetShown(O.page == "castbars")
        general.sel:SetShown(O.page == "general"); general.bar:SetShown(O.page == "general")
        designer.sel:SetShown(O.page == "styledesigner"); designer.bar:SetShown(O.page == "styledesigner")
        RefreshTree()
    end

    -- the import / export button of older versions opens the Profiles page
    NS.Profiles.Toggle = function() O.Open("profiles") end

    win:SetScript("OnShow", function()
        NS.optionsShown = true                   -- (first: UpdatePreview below reads it; the Show hook runs after this script)
        -- never both windows at once (the guide isn't finished by this)
        if NS.Welcome and NS.Welcome.Hide then NS.Welcome.Hide() end
        O.spec = NS.SpecKey()
        NS.Catalog.Dirty()
        if O.page == "aura" and not Sel() then O.page = "group" end
        O.ShowPage(O.page)
        NS.Display.UpdatePreview()
    end)
    win:SetScript("OnHide", function()
        NS.optionsShown = win:IsShown()          -- (still true when the interface was hidden, as O.IsShown said)
        NS.Display.UpdatePreview()
        -- really closed, not just hidden with the rest of the interface: the guide
        -- may come now if a new profile / switch / reset / delete made it due (NS.GuideMayBeDue)
        if not win:IsShown() and NS.OptionsClosed then NS.OptionsClosed() end
    end)
end

-- Game events can come in bursts: refresh the window once, on the next frame.
local refreshQueued = false
function O.Refresh()
    if not (S.win and S.win:IsShown()) or refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0, function()
        refreshQueued = false
        if S.win:IsShown() then UI.RefreshAll() end
    end)
end

function O.IsShown()
    return S.win ~= nil and S.win:IsShown()
end

-- what the core fires instead of calling us (Core.lua NS.Fire); function wrappers, so a
-- later replacement of O.Refresh / O.ProfileChanged is still the one that runs
NS.On("refresh", function() O.Refresh() end)
NS.On("profileChanged", function() O.ProfileChanged() end)

-- (the welcome window closes the options when it opens: never both at once)
function O.Close()
    if S.win and S.win:IsShown() then S.win:Hide() end
end

function O.Toggle()
    if not S.win then Build() end
    -- (Show / Hide, not SetShown: the flag hooks below follow those two)
    if S.win:IsShown() then S.win:Hide() else S.win:Show() end
end

-- open the window on a group's customisation (unlock mode's cog)
function O.EditGroup(gid)
    O.group = gid
    O.selected = nil
    O.Open("group")
end

function O.Open(page)
    if not S.win then Build() end
    O.page = page or O.page
    if S.win:IsShown() then O.ShowPage(O.page) else S.win:Show() end
end

-- T-258: the window closes when combat starts and opens again when it ends (Core's
-- PLAYER_REGEN_ENABLED path opens NS.openAfterCombat on O.page, which, with the group and tabs,
-- stays in O while the window is hidden). Hiding runs the OnHide hooks that put every drag back
-- (previews, text drags, scale slider) and closes the menus, pickers, dialogs and tooltips
-- that belong to the window. Only our own plain frames are touched.
local combatWatch = CreateFrame("Frame")
combatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
combatWatch:SetScript("OnEvent", function()
    if S.win and S.win:IsShown() then
        NS.openAfterCombat = true
        S.win:Hide()
    end
end)
