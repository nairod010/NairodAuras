-- Options/Window: the /ncdm window (sidebar, header with icon buttons, the page body), open / close / refresh, on UIKit's flat theme.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\Sidebar.lua.
-- Must not: write saved settings except through NS.Set / SetEach / Edit, or call protected API in combat (InCombatLockdown gates).
-- The Options part (T-577 plan): UI/Options/Base.lua (O, O.Shared), Tree.lua (the group tree), Sidebar.lua (the sidebar and the settings search),
--   AuraPage.lua, AddPage.lua, GroupPages.lua, ResourceSample.lua, PowerPage.lua, CastbarsPage.lua, ProfilesPage.lua, GeneralPage.lua, and this file.
--   Every page registers its builder in S.pageBuilders; Build copies them.
-- Layout of the window (build.ps1 -Check flags a direct write of a saved setting in this part):
--   sidebar: O.BuildSidebar (UI/Options/Sidebar.lua): search, "only what's on", the feature areas, a footer (T-697)
--   header : the mark and name, the open page's title and a line about it; on the right Home, Move groups, Fold all, the Reload pill, Close
--   body   : the open page. The group pages (bars / icons / resources) and the aura page have a 230 px column of their own on the left
--            (S.treeCol): the spec picker, + New group / + Add aura, the "Editing <spec>" line and the group / aura tree
--   pages  : group (Layout / Appearance / Text / Effects), aura (General / Load / Stacks & effects / Look), both
--            under a live preview; Add aura, Profiles, General
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

-- the names UI/Options/Base.lua and Tree.lua share (read-only aliases; the window's frames win / body / treeChild stay S.win / S.body / S.treeChild)
local WIN_W, WIN_H, SIDE_W, TREE_W = S.WIN_W, S.WIN_H, S.SIDE_W, S.TREE_W
local pages, builders, header = S.pages, S.builders, S.header
local Spec, CurrentGroup, Sel, Icon = S.Spec, S.CurrentGroup, S.Sel, S.Icon
local ResolvePage, EnsurePage, CtrlWheel = S.ResolvePage, S.EnsurePage, S.CtrlWheel
local RefreshTree, drag = S.RefreshTree, S.drag      -- (UI/Options/Tree.lua, loaded before this file)

----------------------------------------------------------------------------
-- The window
----------------------------------------------------------------------------

-- a small square icon button of the header: draw(b, add) puts its glyph on it (add(w, h, x, y) makes one bar), tip = its tooltip
local function IconButton(parent, tip, draw, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(26, 26)
    b.bg = UI.Tex(b, "BACKGROUND", C.plate)
    b.bg:SetAllPoints()
    UI.Outline(b, C.edge)
    b.parts = {}
    local function Add(w, h, x, y)
        local t = UI.Tex(b, "ARTWORK", C.dim)
        t:SetSize(w, h)
        t:SetPoint("CENTER", x, y)
        b.parts[#b.parts + 1] = t
        return t
    end
    draw(b, Add)
    local function Tint(c)
        for _, t in ipairs(b.parts) do
            if t.SetTextColor then t:SetTextColor(unpack(c)) else t:SetVertexColor(unpack(c)) end
        end
    end
    b:SetScript("OnEnter", function()
        b.bg:SetVertexColor(unpack(C.plateHi))
        Tint(C.text)
        GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
        GameTooltip:SetText(tip, 1, 1, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        b.bg:SetVertexColor(unpack(C.plate))
        Tint(C.dim)
        if GameTooltip:GetOwner() == b then GameTooltip:Hide() end
    end)
    b:SetScript("OnClick", onClick)
    return b
end

-- (T-737) the jump strip: one line under the header with the open page's (and open tab's) section titles as small links, for the
-- long pages. A link is UI.Reveal(entry): it unfolds a folded section, scrolls to it and flashes it, as a search hit does. Shown
-- only with 4 sections or more; when they do not fit on the line the rest go behind a "More..." link that opens a small menu.
-- The body starts STRIP_H lower while the strip shows: its anchor is moved when the strip shows or hides (a change of state,
-- never per frame). The links are a pool of buttons made when first needed; the line is rebuilt only when what it lists changed.
-- Returns the refresh function (the window calls it at the end of UI.onRefresh, after the pages and tabs have been shown).
local STRIP_H, STRIP_MIN, STRIP_GAP = 24, 4, 20
local function JumpStrip(head, body)
    local win = body:GetParent()
    local strip = CreateFrame("Frame", nil, head)
    strip:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
    strip:SetPoint("TOPRIGHT", head, "BOTTOMRIGHT", 0, -2)
    strip:SetHeight(STRIP_H)
    strip:Hide()
    local avail = WIN_W - SIDE_W - 48
    local pool, more, shown, sig = {}, nil, false, nil
    local overflow = {}                                         -- the entries behind "More...", as of the last rebuild

    local function NewLink()
        local b = CreateFrame("Button", nil, strip)
        b:SetHeight(20)
        b.fs = UI.Text(b, "", 12, C.dim)
        b.fs:SetPoint("LEFT")
        b.dot = UI.Tex(b, "ARTWORK", C.faint)                   -- the faint dot before it (not on the first)
        b.dot:SetSize(2, 2)
        b.dot:SetPoint("RIGHT", b, "LEFT", -STRIP_GAP / 2 + 1, 0)
        b:SetScript("OnEnter", function(self) self.fs:SetTextColor(unpack(C.accent)) end)
        b:SetScript("OnLeave", function(self) self.fs:SetTextColor(unpack(C.dim)) end)
        b:SetScript("OnClick", function(self) if self.entry then UI.Reveal(self.entry) end end)
        return b
    end
    local function Link(i)
        if not pool[i] then pool[i] = NewLink() end
        return pool[i]
    end
    local function Label(b, text, entry)
        b.entry = entry
        b.fs:SetText(text)
        b.fs:SetTextColor(unpack(C.dim))
        b:SetWidth(math.max(8, b.fs:GetStringWidth() + 1))
    end
    local function MoreLink()
        if more then return more end
        more = NewLink()
        more:SetScript("OnClick", function(self)
            UI.Menu(self, function(root)
                for _, e in ipairs(overflow) do
                    root:CreateButton(e.label, function() UI.Reveal(e) end)
                end
            end)
        end)
        return more
    end

    local function SetShown(on)
        if on == shown then return end
        shown = on
        strip:SetShown(on)
        -- the body's top edge moves with it (its other corner is the window's)
        body:ClearAllPoints()
        body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2 - (on and STRIP_H or 0))
        body:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, 0)
    end

    return function()
        -- the open page's sections that are on screen now (a hidden tab, a hidden sub-form or an unbuilt page lists none)
        local list, seen = {}, {}
        local set = S.tabSets[O.page]
        local tab = set and O[set.stateKey] or nil
        for _, e in ipairs(UI.sections) do
            if e.page == O.page and (e.tab == nil or tab == nil or e.tab == tab) and not seen[e.label]
                and e.cell and e.cell:IsVisible() then
                seen[e.label] = true
                list[#list + 1] = e
            end
        end
        if #list < STRIP_MIN then
            sig = nil
            SetShown(false)
            return
        end
        local key = { O.page, tab }
        for _, e in ipairs(list) do key[#key + 1] = e.label end
        local s = table.concat(key, "\1")
        SetShown(true)
        if s == sig then return end
        sig = s
        -- measure every label, then put as many as fit on the line, "More..." behind the rest
        local widths, total = {}, 0
        for i, e in ipairs(list) do
            local b = Link(i)
            Label(b, e.label, e)
            widths[i] = b:GetWidth()
            total = total + widths[i] + (i > 1 and STRIP_GAP or 0)
        end
        local mb = MoreLink()
        Label(mb, "More...", nil)
        local room = total <= avail and avail or (avail - mb:GetWidth() - STRIP_GAP)
        local x, fit = 0, 0
        for i = 1, #list do
            local need = widths[i] + (i > 1 and STRIP_GAP or 0)
            if x + need > room then break end
            local b = pool[i]
            b:ClearAllPoints()
            b:SetPoint("LEFT", strip, "LEFT", 24 + x + (i > 1 and STRIP_GAP or 0), 0)
            b.dot:SetShown(i > 1)
            b:Show()
            x = x + need
            fit = i
        end
        for i = fit + 1, #pool do pool[i]:Hide() end
        overflow = {}
        for i = fit + 1, #list do overflow[#overflow + 1] = list[i] end
        if #overflow > 0 then
            mb:ClearAllPoints()
            mb:SetPoint("LEFT", strip, "LEFT", 24 + x + (fit > 0 and STRIP_GAP or 0), 0)
            mb.dot:SetShown(fit > 0)
            mb:Show()
        else
            mb:Hide()
        end
    end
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
    -- (E6) EllesmereUI's window backdrop and border while the account chose to let it repaint (NS.EUI.skin, bridge; nil = our Block look
    -- as is). noTopBar: our own header (Home, Move, Fold all, Reload, Close) is the title strip, theirs would sit under it.
    -- The footer strip is left out too (the sidebar has its own footer).
    UI.Skin("Shell", win, { noTopBar = true })

    -- sidebar (T-697): the feature areas, the search and the footer are UI/Options/Sidebar.lua's
    local side = CreateFrame("Frame", nil, win)
    side:SetPoint("TOPLEFT")
    side:SetPoint("BOTTOMLEFT")
    side:SetWidth(SIDE_W)
    UI.Tex(side, "BACKGROUND", C.side):SetAllPoints()
    local sideLine = UI.Tex(side, "BORDER", C.line)
    sideLine:SetPoint("TOPRIGHT")
    sideLine:SetPoint("BOTTOMRIGHT")
    UI.Hair(sideLine, true)
    local sidebar = O.BuildSidebar(side, SIDE_W, WIN_H)
    sidebar:SetPoint("TOPLEFT")
    sidebar:SetPoint("BOTTOMRIGHT")
    S.sidebar = sidebar

    -- header (drag the window by it)
    local head = CreateFrame("Frame", nil, win)
    head:SetPoint("TOPLEFT", side, "TOPRIGHT", 0, 0)
    head:SetPoint("TOPRIGHT")
    head:SetHeight(84)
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
    -- the name: a mark of three bars, then "NairodCDM" (small); under it the open page's title and its line
    local mark = CreateFrame("Frame", nil, head)
    mark:SetSize(16, 12)
    mark:SetPoint("TOPLEFT", 24, -12)
    for i, w in ipairs({ 16, 11, 6 }) do
        local b = UI.Tex(mark, "ARTWORK", C.accent)
        b:SetSize(w, 3)
        b:SetPoint("TOPLEFT", 0, -(i - 1) * 5)
        b:SetAlpha(1 - (i - 1) * 0.28)
    end
    -- (T-727) "Nairod" in the accent: a FontString coloured with C.accent is on the Kit's accent registry (UI.Text), so it is
    -- recoloured in place on a live accent change exactly like the mark's bars; "CDM" is the plain text colour
    local logo = UI.Text(head, "Nairod", 13, C.accent)
    logo:SetPoint("LEFT", mark, "RIGHT", 8, 0)
    local logoRest = UI.Text(head, "CDM", 13, C.text)
    logoRest:SetPoint("LEFT", logo, "RIGHT", 0, 0)
    header.title = UI.Text(head, "", 22, C.text)
    header.title:SetPoint("TOPLEFT", 24, -32)
    header.subtitle = UI.Text(head, "", 12, C.dim)
    header.subtitle:SetPoint("TOPLEFT", header.title, "BOTTOMLEFT", 0, -6)

    -- the buttons on the right, from the edge in: Close, Fold all, Move groups, Home, and the Reload pill
    local close = IconButton(head, "Close", function(b)
        b.x = UI.Text(b, "x", 16, C.dim, "CENTER")
        b.x:SetPoint("CENTER", 0, 1)
        b.parts[1] = b.x
    end,function() win:Hide() end)
    close:SetPoint("TOPRIGHT", -12, -12)
    local allFolded = false
    local foldAll = IconButton(head, "Fold or unfold every area of the sidebar", function(_, add)
        add(14, 2, 0, 5)
        add(10, 2, 0, 0)
        add(6, 2, 0, -5)
    end, function()
        allFolded = not allFolded
        sidebar:FoldAll(allFolded)
    end)
    foldAll:SetPoint("RIGHT", close, "LEFT", -6, 0)
    local move = IconButton(head, "Move groups: unlock them to drag them on screen", function(_, add)
        add(14, 2, 0, 0)
        add(2, 14, 0, 0)
    end, function()
        if InCombatLockdown() then return end
        NS.Display.SetLocked(false)
        UI.RefreshAll()
    end)
    move:SetPoint("RIGHT", foldAll, "LEFT", -6, 0)
    local home = IconButton(head, "Home", function(_, add)
        add(12, 2, 0, 5)
        add(10, 7, 0, -2)
    end, function()
        if S.pages.home or S.builders.home then O.ShowPage("home") end
    end)
    home:SetPoint("RIGHT", move, "LEFT", -6, 0)
    -- the Reload pill: only while a setting that needs a /reload was changed (UI.reloadNeeded, UI.onReload)
    local pill = CreateFrame("Button", nil, head)
    pill:SetSize(74, 22)
    pill:SetPoint("RIGHT", home, "LEFT", -14, 0)
    pill.bg = UI.Tex(pill, "BACKGROUND", C.accentSoft)
    pill.bg:SetAllPoints()
    UI.Outline(pill, C.accent)
    pill.text = UI.Text(pill, "Reload", 12, C.accent, "CENTER")
    pill.text:SetPoint("CENTER")
    pill:SetScript("OnEnter", function()
        GameTooltip:SetOwner(pill, "ANCHOR_BOTTOM")
        GameTooltip:SetText("A setting you changed needs a reload of the interface. Click to reload.", 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    pill:SetScript("OnLeave", function() if GameTooltip:GetOwner() == pill then GameTooltip:Hide() end end)
    pill:SetScript("OnClick", function() if not InCombatLockdown() then C_UI.Reload() end end)
    pill:SetShown(UI.reloadNeeded == true)
    UI.onReload = function(need) pill:SetShown(need == true) end
    header.title:SetPoint("RIGHT", pill, "LEFT", -20, 0)
    local headLine = UI.Tex(head, "BORDER", C.line)
    headLine:SetPoint("BOTTOMLEFT")
    headLine:SetPoint("BOTTOMRIGHT")
    UI.Hair(headLine)

    local body = CreateFrame("Frame", nil, win)
    S.body = body
    body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
    body:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, 0)
    S.RefreshJump = JumpStrip(head, body)       -- (T-737) the section links under the header; UI.onRefresh calls it

    -- (T-733) the resize grip in the bottom-right corner. The rule: the window's top-left corner stays where it was, and the scale
    -- is the one that brings its bottom-right corner nearest to the cursor along the window's diagonal (the cursor, minus where
    -- it grabbed the grip, projected on the diagonal: s = ((x - L) * W + (T - y) * H) / (W * W + H * H), L / T = the top-left
    -- in screen units, W / H = the window's size at scale 1). Live: win:SetScale only, no saved write; on mouse-up
    -- O.SetScale(v) saves once, keeps the window on screen and refreshes (the "Window scale" slider follows). The OnUpdate exists
    -- only while the left button is held. A right-click sets 100%. Nothing happens in combat (the window closes then anyway).
    local grip = CreateFrame("Button", nil, win)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -3, 3)
    grip:SetFrameLevel(win:GetFrameLevel() + 1000)      -- above the pages, the sidebar and EllesmereUI's skin frames
    local gripBars = {}
    for _, d in ipairs({ { 12, -3.2 }, { 8, 0 }, { 4, 3.2 } }) do
        local t = UI.Tex(grip, "OVERLAY", C.dim)
        t:SetSize(d[1], 1.5)
        t:SetRotation(math.rad(45))
        t:SetPoint("CENTER", d[2], -d[2])
        gripBars[#gripBars + 1] = t
    end
    local function GripTint(c) for _, t in ipairs(gripBars) do t:SetVertexColor(unpack(c)) end end
    local gs                                            -- the drag: { L, T, ox, oy, cur }; nil when not dragging
    local function Cursor()
        local x, y = GetCursorPosition()
        local k = UIParent:GetEffectiveScale()
        return x / k, y / k
    end
    local function GripDrag()
        if not gs or InCombatLockdown() then
            -- (combat: the window is about to close; drop the drag and put the saved scale back)
            grip:SetScript("OnUpdate", nil)
            if gs then gs = nil; O.SetScale(NS.acct.optScale or 1, true) end
            return
        end
        local cx, cy = Cursor()
        local tx, ty = cx - gs.ox, cy - gs.oy
        local s = ((tx - gs.L) * WIN_W + (gs.T - ty) * WIN_H) / (WIN_W * WIN_W + WIN_H * WIN_H)
        s = math.max(S.SCALE_MIN, math.min(S.SCALE_MAX, math.floor(s * 20 + 0.5) / 20))
        s = UI.FitScale(WIN_W, WIN_H, s, 0, 0, S.SCALE_STEP)            -- (never bigger than the screen holds)
        if math.abs(s - gs.cur) > 0.001 then
            gs.cur = s
            win:SetScale(s)
            if NS.Kit and NS.Kit.Resnap then NS.Kit.Resnap() end      -- (the window's lines are one screen pixel at the new scale)
            win:ClearAllPoints()
            win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", gs.L / s, gs.T / s)
        end
    end
    grip:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" or InCombatLockdown() then return end
        local s0 = win:GetScale()
        local L, T = win:GetLeft(), win:GetTop()
        if not (L and T) then return end
        L, T = L * s0, T * s0
        local cx, cy = Cursor()
        gs = { L = L, T = T, ox = cx - (L + WIN_W * s0), oy = cy - (T - WIN_H * s0), cur = s0 }
        GripTint(C.accent)
        grip:SetScript("OnUpdate", GripDrag)
    end)
    grip:SetScript("OnMouseUp", function(self, button)
        if InCombatLockdown() then return end
        if button == "RightButton" then
            O.SetScale(1)
        elseif button == "LeftButton" and gs then
            local v = gs.cur
            gs = nil
            self:SetScript("OnUpdate", nil)
            O.SetScale(v)
        end
        if not self:IsMouseOver() then GripTint(C.dim) end
    end)
    grip:SetScript("OnEnter", function(self)
        GripTint(C.accent)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Drag to resize. Right-click: 100%", 1, 1, 1)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function(self)
        if not gs then GripTint(C.dim) end
        if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
    end)
    grip:SetScript("OnHide", function(self)
        self:SetScript("OnUpdate", nil)
        GripTint(C.dim)
        if gs then gs = nil; O.SetScale(NS.acct.optScale or 1, true) end      -- (closed mid-drag: back to the saved scale)
    end)

    -- the tree column of the group and aura pages (T-697): spec picker, + New group / + Add aura, the "Editing" line, the tree
    local col = CreateFrame("Frame", nil, body)
    S.treeCol = col
    col:SetPoint("TOPLEFT")
    col:SetPoint("BOTTOMLEFT")
    col:SetWidth(TREE_W)
    col:Hide()
    local colLine = UI.Tex(col, "BORDER", C.line)
    colLine:SetPoint("TOPRIGHT")
    colLine:SetPoint("BOTTOMRIGHT")
    UI.Hair(colLine, true)
    local specDD = UI.Dropdown(col, TREE_W - 20, function()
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
    specDD:SetPoint("TOPLEFT", 10, -10)
    local newGroup = UI.Button(col, "+ New group", (TREE_W - 26) / 2, 24, function()
        local from = CurrentGroup()
        -- (a copy keeps its sizes; one from the defaults gets the screen's: NS.NewGroup in Core/Data.lua)
        local gid = NS.NewGroup(Spec(), "bars", from)
        if gid then O.SelectGroup(gid) end
    end)
    newGroup:SetPoint("TOPLEFT", specDD, "BOTTOMLEFT", 0, -8)
    local addAura = UI.Button(col, "+ Add aura", (TREE_W - 26) / 2, 24, function() O.ShowPage("add") end, "accent")
    addAura:SetPoint("LEFT", newGroup, "RIGHT", 6, 0)
    local status = UI.Text(col, "", 11, C.dim)
    status:SetPoint("TOPLEFT", newGroup, "BOTTOMLEFT", 0, -8)
    status:SetWidth(TREE_W - 20)
    status:SetWordWrap(true)
    status:SetHeight(30)
    status:SetJustifyV("TOP")

    -- the tree itself, under those
    local treeSF = CreateFrame("ScrollFrame", nil, col, "ScrollFrameTemplate")
    treeSF:SetPoint("TOPLEFT", col, "TOPLEFT", 4, -118)
    treeSF:SetPoint("BOTTOMRIGHT", col, "BOTTOMRIGHT", -18, 8)
    local treeChild = CreateFrame("Frame", nil, treeSF)
    S.treeChild = treeChild
    treeChild:SetSize(TREE_W - 22, 1)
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
        col:SetShown(S.TREE_PAGES[O.page] == true)
        specDD:Refresh()
        status:SetText(NS.IsCurrentSpec(Spec()) and "" or ("|cffffd100Editing " .. NS.SpecName(Spec()) .. "|r: changes show when you play it."))
        RefreshTree()
        S.RefreshJump()
    end

    -- the import / export button of older versions opens the Profiles page
    NS.Profiles.Toggle = function() O.Open("profiles") end

    win:SetScript("OnShow", function()
        NS.optionsShown = true                   -- (first: UpdatePreview below reads it; the Show hook runs after this script)
        -- never both windows at once (the guide isn't finished by this)
        if NS.Welcome and NS.Welcome.Hide then NS.Welcome.Hide() end
        O.spec = NS.SpecKey()
        NS.Catalog.Dirty()
        -- (T-701) a fresh open shows Home; a deep link (O.Open(page)) and the reopen after combat keep their page. Tab state and
        -- O.group stay as they were, so the page opens on its last tab.
        O.page = O.openTarget or O.reopenPage or "home"
        O.openTarget, O.reopenPage = nil, nil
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

-- page: a deep link (the guide, the unlock cog, Profiles, the cast bar / resources cogs): the window shows that page. No page:
-- an open window stays where it is, a closed one opens on Home (or on O.reopenPage after combat), see its OnShow.
function O.Open(page)
    if not S.win then Build() end
    if S.win:IsShown() then
        O.page = page or O.page
        O.ShowPage(O.page)
    else
        O.openTarget = page
        S.win:Show()
    end
end

-- T-258: the window closes when combat starts and opens again when it ends (Core's
-- PLAYER_REGEN_ENABLED path opens NS.openAfterCombat on O.page, which, with the group and tabs,
-- stays in O while the window is hidden). Hiding runs the OnHide hooks that put every drag back
-- (previews, text drags, scale slider) and closes the menus, pickers, dialogs and tooltips
-- that belong to the window. Only our own plain frames are touched.
local combatWatch = CreateFrame("Frame")
combatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
combatWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
combatWatch:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        -- (T-701) the core reopens in this very event (NS.OpenOptions with no page, which lands on reopenPage); one that was
        -- cancelled or never came must not send a later, fresh open to a stale page
        C_Timer.After(1, function() O.reopenPage = nil end)
        return
    end
    if S.win and S.win:IsShown() then
        O.reopenPage = O.page           -- (T-701) the same page after combat; group and tabs stay in O
        NS.openAfterCombat = true
        S.win:Hide()
    end
end)
