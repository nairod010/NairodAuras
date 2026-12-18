-- Options/Window: the /ncdm window itself (sidebar, header, footer, scale slider), its settings search, and open / close / refresh, built on UIKit's flat theme.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\GeneralPage.lua.
-- Must not: write saved settings except through NS.Set / SetEach / Edit, or call protected API in combat (InCombatLockdown gates).
-- The Options part (T-577 plan): UI/Options/Base.lua (O, O.Shared), Tree.lua (sidebar), AuraPage.lua, AddPage.lua, GroupPages.lua, ResourceSample.lua,
--   PowerPage.lua, CastbarsPage.lua, ProfilesPage.lua, GeneralPage.lua, and this file. Every page registers its builder in S.pageBuilders; Build copies them.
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

-- the names UI/Options/Base.lua and Tree.lua share (read-only aliases; the window's frames win / body / treeChild stay S.win / S.body / S.treeChild)
local WIN_W, WIN_H, SIDE_W = S.WIN_W, S.WIN_H, S.SIDE_W
local SCALE_MIN, SCALE_MAX, SCALE_STEP = S.SCALE_MIN, S.SCALE_MAX, S.SCALE_STEP
local pages, builders, header = S.pages, S.builders, S.header
local Spec, CurrentGroup, Sel, Icon = S.Spec, S.CurrentGroup, S.Sel, S.Icon
local ResolvePage, EnsurePage, EnsureAllPages, CtrlWheel = S.ResolvePage, S.EnsurePage, S.EnsureAllPages, S.CtrlWheel
local RefreshTree, drag = S.RefreshTree, S.drag      -- (UI/Options/Tree.lua, loaded before this file)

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
        UI.HoverPlate(b)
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
            if (not avail or avail()) and (entry.label:lower():find(q, 1, true)
                or (entry.alias and entry.alias:find(q, 1, true))) then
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
    UI.HoverPlate(b)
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
    local win = CreateFrame("Frame", "NairodCDMOptions", UIParent)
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
    tinsert(UISpecialFrames, "NairodCDMOptions")
    -- a soft shadow: rings of faint black growing out of the edge
    for i = 1, 8 do
        local sh = win:CreateTexture(nil, "BACKGROUND", nil, -8)
        sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.007)
        sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
        sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
    end
    local winBg = UI.Tex(win, "BACKGROUND", C.bg)
    winBg:SetAllPoints()
    UI.Outline(win, C.edge)
    -- the accent line along the top, fading out to the right
    local topLine = win:CreateTexture(nil, "OVERLAY")
    topLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    topLine:SetPoint("TOPLEFT", 1, -1)
    topLine:SetPoint("TOPRIGHT", -1, -1)
    topLine:SetHeight(2)
    local function TopLine(r, g, b) topLine:SetGradient("HORIZONTAL", CreateColor(r, g, b, 1), CreateColor(r, g, b, 0.05)) end
    TopLine(C.accent[1], C.accent[2], C.accent[3])
    NS.Kit.OnAccent(TopLine)

    -- sidebar
    local side = CreateFrame("Frame", nil, win)
    side:SetPoint("TOPLEFT")
    side:SetPoint("BOTTOMLEFT")
    side:SetWidth(SIDE_W)
    UI.Tex(side, "BACKGROUND", C.side):SetAllPoints()
    local sideLine = UI.Tex(side, "BORDER", C.line)
    sideLine:SetPoint("TOPRIGHT")
    sideLine:SetPoint("BOTTOMRIGHT")
    UI.Hair(sideLine, true)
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
    UI.Hair(sep)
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
    local function Glow(r, g, b) glow:SetGradient("VERTICAL", CreateColor(r, g, b, 0), CreateColor(r, g, b, 0.07)) end
    Glow(C.accent[1], C.accent[2], C.accent[3])
    NS.Kit.OnAccent(Glow)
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
    UI.Hair(headLine)

    -- footer
    local foot = CreateFrame("Frame", nil, win)
    foot:SetPoint("BOTTOMLEFT", side, "BOTTOMRIGHT", 0, 0)
    foot:SetPoint("BOTTOMRIGHT")
    foot:SetHeight(48)
    UI.Tex(foot, "BACKGROUND", { 0, 0, 0, 0.18 }):SetAllPoints()
    local footLine = UI.Tex(foot, "BORDER", C.line)
    footLine:SetPoint("TOPLEFT")
    footLine:SetPoint("TOPRIGHT")
    UI.Hair(footLine)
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
    for id, build in pairs(S.pageBuilders) do builders[id] = build end     -- every page, from UI/Options/*.lua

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
