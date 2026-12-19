-- Options/Sidebar: the /ncdm window's new sidebar (T-695): a search box, "only what's on", feature areas with items (counts, Off tags,
--   fold), the settings search results, and a footer (What's new, Help, version). It is built by O.BuildSidebar and hosted by Window.lua (S2).
-- Owner: Stylist (UI). Load: part Options, after UI\Options\Tree.lua and before UI\Options\Window.lua.
-- Must not: write saved settings except through NS.Set (the fold / filter / last seen live in the account's optUI), read secret values,
--   run protected calls or work in combat (the window closes in combat), or do per-frame work (no OnUpdate: rows are pooled and
--   refreshed by UI.RefreshAll).
-- API:  local sb = O.BuildSidebar(parent, width, height)   -- a frame with:
--   sb:Refresh()                 re-read the groups, counts and Off tags and redraw (also runs on UI.RefreshAll while shown)
--   sb:Select(pageId, itemId)    mark the open page (itemId only where two items share a page)
--   sb:FoldAll(fold)             fold or unfold every area (the header's "fold all" button, saved per area)
--   sb.search                    the search box (a UI.Field), sb.results the settings result list
-- Areas and items come from ONE list (Areas, below): { id, label, items = { { id, label, page | action, isOn, sign } } }.
-- Saved (account): optUI = { fold = { [areaId] = true }, onlyOn = bool, lastSeen = the .toc Version string }; readers use (NS.acct.optUI or {}).x.
--   This file writes fold and onlyOn only. lastSeen is READ here (the footer dot); NewsPage.lua is its one writer (while the page shows),
--   and it runs before the redraw that O.ShowPage triggers, so the dot clears with the click on "What's new".
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local ROW_H, HEAD_H, PAD = 26, 26, 10
local RESULTS = 10

----------------------------------------------------------------------------
-- Saved state (account.optUI)
----------------------------------------------------------------------------

local function Opt() return NS.acct and NS.acct.optUI or {} end

-- the first write creates optUI; every write goes through NS.Set
local function OptSet(key, value)
    if not NS.acct then return end
    local ui = NS.acct.optUI
    if type(ui) ~= "table" then
        NS.Set(NS.acct, "optUI", {}, "none")
        ui = NS.acct.optUI
    end
    if type(ui) == "table" then NS.Set(ui, key, value, "none") end
end

local function Folded(areaId)
    local f = Opt().fold
    return type(f) == "table" and f[areaId] == true
end

local function SetFolded(areaId, on)
    local ui = NS.acct and NS.acct.optUI
    if type(ui) ~= "table" or type(ui.fold) ~= "table" then OptSet("fold", {}) end
    ui = NS.acct and NS.acct.optUI
    if type(ui) == "table" and type(ui.fold) == "table" then NS.Set(ui.fold, areaId, on or nil, "none") end
end

local function Version()
    local v = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(NS.ADDON or ADDON, "Version")
    return type(v) == "string" and v or "?"
end

----------------------------------------------------------------------------
-- The areas and items (plan 1.2). isOn() answers true / false for an item with an on/off switch, nil for one without.
----------------------------------------------------------------------------

local function Pages() return S.builders, S.pageBuilders end

-- does this page exist yet? (home, news, window, diag and eui come with later steps: a click on them is then harmless)
local function PageExists(id)
    local b, pb = Pages()
    return (b and b[id] ~= nil) or (pb and pb[id] ~= nil) or (S.pages and S.pages[id] ~= nil)
end

local function Go(page)
    if PageExists(page) then O.ShowPage(page) end
end

local function ResOn(key)
    local r = NS.db and NS.db.resources
    local t = type(r) == "table" and r[key]
    return type(t) == "table" and t.enabled == true
end

local function CastOn()
    local c = NS.db and NS.db.castbars
    local t = type(c) == "table" and c.cast
    return type(t) == "table" and t.enabled == true
end

local function EUILoaded()
    return NS.EUI ~= nil and NS.EUI.present == true         -- (T-708) the bridge's answer, UI\EllesmereBridge.lua
end

-- the groups of the edited spec, in order, as items of the GROUPS area
local function GroupItems()
    local out = {}
    local spec = S.Spec()
    for _, gid in ipairs(NS.GroupIDs(spec) or {}) do
        local g = NS.Group(gid)
        out[#out + 1] = { id = "g:" .. gid, label = g and g.name or "?", gid = gid, sign = S.KindOf(gid) or "bars",
            isOn = function() return NS.GroupEnabled(gid) end }
    end
    return out
end

local function Areas()
    local groups = GroupItems()
    groups[#groups + 1] = { id = "add", label = "Add aura", page = "add", sign = "plus" }
    groups[#groups + 1] = { id = "newgroup", label = "+ New group", sign = "plus", action = function()
        local gid = NS.NewGroup(S.Spec(), "bars", S.CurrentGroup())
        if gid then O.SelectGroup(gid) end
    end }
    local out = {
        { id = "start", label = "Start", items = {
            { id = "home", label = "Home", page = "home", sign = "home" },
            { id = "news", label = "What's new", page = "news", sign = "news" } } },
        { id = "groups", label = "Groups", items = groups },
        { id = "bars", label = "Bars", items = {
            { id = "power", label = "Resources", page = "power", sign = "res", isOn = function() return ResOn("power") or ResOn("class") end },
            { id = "castbars", label = "Cast bars", page = "castbars", sign = "cast", isOn = CastOn } } },
        { id = "look", label = "Look", items = {
            { id = "looks", label = "My style & looks", page = "general", sign = "look" },
            { id = "designer", label = "Style designer", page = "styledesigner", sign = "look" },
            { id = "window", label = "This window", page = "window", sign = "look" } } },
        { id = "setup", label = "Setup", items = {
            { id = "profiles", label = "Profiles", page = "profiles", sign = "gear" },
            { id = "guide", label = "Setup guide", sign = "gear", action = function()
                if NS.OpenWelcome and not InCombatLockdown() then NS.OpenWelcome() end
            end },
            { id = "move", label = "Move groups", sign = "gear", action = function()
                if NS.Display and NS.Display.SetLocked and not InCombatLockdown() then
                    NS.Display.SetLocked(false)
                    UI.RefreshAll()
                end
            end } } },
        { id = "general", label = "General", items = {
            { id = "behaviour", label = "Behaviour", page = "general", sign = "gear",
                isOn = function() return NS.db and NS.db.hideBlizzard == true end },
            { id = "debuffcounters", label = "Debuff counters", page = "debuffcounters", sign = "gear" },
            { id = "diag", label = "Diagnostics", page = "diag", sign = "gear" } } },
    }
    if EUILoaded() then
        out[#out + 1] = { id = "eui", label = "EllesmereUI", items = { { id = "euiint", label = "Integration", page = "eui", sign = "gear" } } }
    end
    return out
end

----------------------------------------------------------------------------
-- Drawn signs (no icon files): each is a set of textures on a 16x16 frame, shown by kind
----------------------------------------------------------------------------

local function BuildSigns(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(16, 16)
    local kinds = {}
    local function Set(name) kinds[name] = kinds[name] or {}; return kinds[name] end
    local function T(name, w, h, x, y, a)
        local t = UI.Tex(f, "ARTWORK", C.accent)
        t:SetSize(w, h)
        t:SetPoint("TOPLEFT", x, y)
        if a then t:SetAlpha(a) end
        local k = Set(name)
        k[#k + 1] = t
    end
    for i, w in ipairs({ 16, 12, 8 }) do T("bars", w, 4, 0, -(i - 1) * 6) end
    for i = 0, 3 do T("icons", 7, 7, (i % 2) * 9, -math.floor(i / 2) * 9) end
    T("text", 12, 3, 2, -1)               -- (T-757) a "T": the sign of a text group
    T("text", 3, 12, 6.5, -4)
    T("res", 16, 5, 0, -2)
    for i = 0, 2 do T("res", 4, 4, i * 6, -10, 0.7) end
    T("cast", 16, 7, 0, -4, 0.35)
    T("cast", 10, 7, 0, -4)
    T("plus", 12, 2, 2, -7)
    T("plus", 2, 12, 7, -2)
    T("home", 12, 7, 2, -7)
    T("home", 8, 4, 4, -3)
    T("news", 12, 2, 2, -3)
    T("news", 12, 2, 2, -7)
    T("news", 8, 2, 2, -11)
    T("look", 7, 7, 0, 0)
    T("look", 7, 7, 9, -9)
    T("look", 7, 7, 9, 0, 0.5)
    T("gear", 12, 2, 2, -3)
    T("gear", 12, 2, 2, -7)
    T("gear", 12, 2, 2, -11)
    f.kinds = kinds
    -- show one kind of sign (nil: none)
    function f:SetKind(kind)
        for name, list in pairs(kinds) do
            for _, t in ipairs(list) do t:SetShown(name == kind) end
        end
        f:SetShown(kind ~= nil)
    end
    return f
end

----------------------------------------------------------------------------
-- Search: the sidebar filter (item names) and the settings results (UI.index + UI.sections, alias too)
----------------------------------------------------------------------------

local PAGE_NAMES = { bars = "Bar groups", icons = "Icon groups", resources = "Resource groups", text = "Text groups", power = "Resources", castbars = "Cast bars",
    aura = "Aura", add = "Add aura", profiles = "Profiles", general = "General", debuffcounters = "Debuff counters", styledesigner = "Style designer", home = "Home",
    news = "What's new", window = "This window", diag = "Diagnostics", eui = "EllesmereUI" }
local TAB_NAMES = { layout = "Layout", appearance = "Appearance", text = "Text", effects = "Effects", general = "General", load = "Load",
    stacks = "Stacks & effects", look = "Look", bars = "Bars", icons = "Icons", pandemic = "Pandemic", procs = "Procs" }

-- the first place q (plain, no patterns) starts a word of s, and the first place it occurs at all; nil, nil when it doesn't
local function WordHit(s, q)
    local first = s:find(q, 1, true)
    local at = first
    while at do
        if at == 1 or s:sub(at - 1, at - 1):find("[^%w]") then return at, first end
        at = s:find(q, at + 1, true)
    end
    return nil, first
end

-- 1 = the label starts with q, 2 = a word of it does (the first such word, even when q also sits earlier inside a word), 3 = q is only
-- inside a word, 4 = a word of an alias starts with q, 5 = q is only inside an alias word; nil = no match
local function Rank(entry, q)
    local label = entry.label:lower()
    local word, first = WordHit(label, q)
    if word == 1 then return 1, 1 end
    if word then return 2, word end
    if first then return 3, first end
    if type(entry.alias) == "string" then
        local aword, afirst = WordHit(entry.alias:lower(), q)
        if aword then return 4 end
        if afirst then return 5 end
    end
end

local function Hex(c) return ("|cff%02x%02x%02x"):format(c[1] * 255 + 0.5, c[2] * 255 + 0.5, c[3] * 255 + 0.5) end

-- the label with the matching letters in the accent colour
local function Marked(label, at, len)
    if not at then return label end
    return label:sub(1, at - 1) .. Hex(C.accent) .. label:sub(at, at + len - 1) .. "|r" .. label:sub(at + len)
end

local function OpenEntry(e)
    if e.page == "bars" or e.page == "icons" then O.groupTab = e.tab or O.groupTab
    elseif e.page == "resources" then O.resTab = e.tab or O.resTab
    elseif e.page == "text" then O.textTab = e.tab or O.textTab
    elseif e.page == "castbars" then O.castTab = e.tab or O.castTab
    elseif e.page == "aura" then
        O.auraTab = e.tab or O.auraTab
        -- aura settings need an aura: take the group's first if none is picked
        if not S.Sel() then
            local list = NS.BarList(S.Spec())
            for i, cfg in ipairs(list) do
                if NS.GroupOf(cfg, S.Spec()) == S.CurrentGroup() then O.selected = i break end
            end
            O.selected = O.selected or (list[1] and 1 or nil)
        end
    end
    O.ShowPage(e.page)
    UI.Reveal(e)
end

----------------------------------------------------------------------------
-- The sidebar
----------------------------------------------------------------------------

-- a chevron of two lines: pointing down while open, right while folded; returns a setter
local function Arrow(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(12, 12)
    local a, b = UI.Tex(f, "ARTWORK", C.dim), UI.Tex(f, "ARTWORK", C.dim)
    a:SetSize(7, 1.5)
    b:SetSize(7, 1.5)
    a:SetRotation(math.rad(-45))
    b:SetRotation(math.rad(45))
    function f:Set(open)
        a:ClearAllPoints()
        b:ClearAllPoints()
        if open then
            a:SetPoint("CENTER", f, "CENTER", -2, 0)
            b:SetPoint("CENTER", f, "CENTER", 2, 0)
        else
            a:SetPoint("CENTER", f, "CENTER", -1, 2)
            b:SetPoint("CENTER", f, "CENTER", -1, -2)
        end
    end
    return f
end

function O.BuildSidebar(parent, width, height)
    local sb = CreateFrame("Frame", nil, parent)
    sb:SetSize(width, height)
    sb.page, sb.itemId = nil, nil

    -- search box: filters the items and lists matching settings
    local box = UI.Field(sb, width - 2 * PAD, 26)
    box:SetPoint("TOPLEFT", PAD, -PAD)
    local hint = UI.Text(box, "Search...", 12, C.dim)
    hint:SetPoint("LEFT", 8, 0)
    local clear = CreateFrame("Button", nil, box)
    clear:SetSize(20, 20)
    clear:SetPoint("RIGHT", -3, 0)
    local x = UI.Text(clear, "x", 12, C.dim, "CENTER")
    x:SetPoint("CENTER")
    clear:SetScript("OnEnter", function() x:SetTextColor(unpack(C.accent)) end)
    clear:SetScript("OnLeave", function() x:SetTextColor(unpack(C.dim)) end)
    clear:Hide()
    box.eb:SetPoint("BOTTOMRIGHT", -24, 0)
    sb.search = box

    -- "show only what's on"
    local onlyTog = UI.Toggle(sb, function() return Opt().onlyOn == true end, function(v) OptSet("onlyOn", v == true) end)
    onlyTog:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -8)
    local onlyText = UI.Text(sb, "Show only what's on", 12, C.dim)
    onlyText:SetPoint("LEFT", onlyTog, "RIGHT", 8, 0)

    -- the area list (scrolls)
    local sf = CreateFrame("ScrollFrame", nil, sb, "ScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", PAD - 4, -70)
    sf:SetPoint("BOTTOMRIGHT", -20, 38)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(width - 26, 1)
    sf:SetScrollChild(content)
    if S.CtrlWheel then S.CtrlWheel(sf) end

    -- footer
    local foot = UI.Tex(sb, "BORDER", C.line)
    foot:SetPoint("BOTTOMLEFT", PAD, 34)
    foot:SetPoint("BOTTOMRIGHT", -PAD, 34)
    UI.Hair(foot)
    local function Link(text, onClick)
        local b = CreateFrame("Button", nil, sb)
        b.text = UI.Text(b, text, 11, C.dim)
        b.text:SetPoint("LEFT")
        b:SetSize(b.text:GetStringWidth() + 4, 18)
        b:SetScript("OnEnter", function() b.text:SetTextColor(unpack(C.accent)) end)
        b:SetScript("OnLeave", function() b.text:SetTextColor(unpack(C.dim)) end)
        b:SetScript("OnClick", onClick)
        return b
    end
    -- (T-727) showing the page marks it seen (NewsPage.lua is the one writer of lastSeen) and ShowPage redraws the sidebar once
    local news = Link("What's new", function() Go("news") end)
    news:SetPoint("BOTTOMLEFT", PAD + 10, 10)
    local newsDot = UI.Tex(sb, "OVERLAY", C.accent)
    newsDot:SetSize(6, 6)
    newsDot:SetPoint("RIGHT", news, "LEFT", -2, 0)
    local help = Link("Help", function() Go("home") end)
    help:SetPoint("LEFT", news, "RIGHT", 14, 0)
    local ver = UI.Text(sb, "v" .. Version(), 11, C.faint, "RIGHT")
    ver:SetPoint("BOTTOMRIGHT", -PAD, 12)

    ------------------------------------------------------------------------
    -- Rows: a pool of buttons, each able to be an area header or an item
    ------------------------------------------------------------------------
    local pool, used = {}, 0
    local function Row()
        used = used + 1
        local r = pool[used]
        if r then return r end
        r = CreateFrame("Button", nil, content)
        r.sel = UI.Tex(r, "BACKGROUND", C.accentSoft)
        r.sel:SetAllPoints()
        r.bar = UI.Tex(r, "ARTWORK", C.accent)
        r.bar:SetPoint("TOPLEFT")
        r.bar:SetPoint("BOTTOMLEFT")
        r.bar:SetWidth(3)
        UI.HoverPlate(r)
        r.sign = BuildSigns(r)
        r.sign:SetPoint("LEFT", 16, 0)
        r.text = UI.Text(r, "", 12, C.text)
        r.head = UI.Text(r, "", 11, C.dim)
        r.head:SetPoint("LEFT", 8, 0)
        r.count = UI.Text(r, "", 11, C.faint, "RIGHT")
        r.arrow = Arrow(r)
        r.arrow:SetPoint("RIGHT", -6, 0)
        r.off = UI.Text(r, "OFF", 11, C.danger, "RIGHT")
        r.off:SetPoint("RIGHT", -8, 0)
        r:SetScript("OnClick", function(self)
            local d = self.data
            if not d then return end
            if self.isHead then
                if sb.query == "" then
                    SetFolded(d.id, not Folded(d.id))
                    sb:Refresh()
                end
                return
            end
            -- (T-727) ONE redraw per click: the item and page are set first, then a page or group goes through O.ShowPage, which
            -- redraws once (UI.RefreshAll runs this sidebar's refresher; sb:Select only marks). An action may or may not redraw
            -- by itself: sb.drawn counts the redraws, and one is added only when the action made none.
            sb.itemId = d.id
            sb.page = d.page or sb.page
            local before = sb.drawn
            if d.gid then
                O.SelectGroup(d.gid)
            elseif d.action then
                d.action()
            elseif d.page then
                Go(d.page)
            end
            if sb.drawn == before then sb:Refresh() end
        end)
        pool[used] = r
        return r
    end

    local function Count(items)
        local on, total = 0, 0
        for _, it in ipairs(items) do
            if it.isOn then
                total = total + 1
                if it.isOn() then on = on + 1 end
            end
        end
        return on, total
    end

    local function IsSelected(it)
        if it.gid then
            return (O.page == "bars" or O.page == "icons" or O.page == "resources" or O.page == "text" or O.page == "aura") and O.group == it.gid
        end
        if not it.page then return false end
        if sb.itemId and (sb.itemId == it.id) then return true end
        if sb.itemId then
            -- another item of the same page was picked: only that one is marked
            local other
            for _, a in ipairs(sb.areas or {}) do
                for _, i2 in ipairs(a.items) do if i2.id == sb.itemId then other = i2 end end
            end
            if other and other.page == it.page then return false end
        end
        -- no item picked yet: of the items sharing the open page, the first one is marked
        return (sb.page or O.page) == it.page and (sb.first == nil or sb.first[it.page] == it.id)
    end

    function sb:Refresh()
        sb.drawn = (sb.drawn or 0) + 1                 -- (T-727) redraws so far: the row click adds one only when nothing drew
        local q = (box.eb:GetText() or ""):lower()
        sb.query = q
        local onlyOn = Opt().onlyOn == true
        local areas = Areas()
        sb.areas = areas
        local first = {}
        for _, a in ipairs(areas) do
            for _, it in ipairs(a.items) do
                if it.page and not first[it.page] then first[it.page] = it.id end
            end
        end
        sb.first = first
        used = 0
        local y = 0
        for _, a in ipairs(areas) do
            -- which items show: the name filter, then "only what's on" (an item without a switch always stays)
            local shown = {}
            for _, it in ipairs(a.items) do
                local keep = true
                if q ~= "" and not it.label:lower():find(q, 1, true) then keep = false end
                if keep and onlyOn and it.isOn and not it.isOn() then keep = false end
                if keep then shown[#shown + 1] = it end
            end
            if #shown > 0 or (q == "" and not onlyOn) then
                local open = q ~= "" or not Folded(a.id)
                local h = Row()
                h.isHead, h.data = true, a
                h:ClearAllPoints()
                h:SetPoint("TOPLEFT", 0, -y)
                h:SetSize(width - 26, HEAD_H)
                h.sel:Hide()
                h.bar:Hide()
                h.sign:SetKind(nil)
                h.text:Hide()
                h.off:Hide()
                h.head:SetText(a.label:upper())
                h.head:Show()
                local on, total = Count(a.items)
                h.count:ClearAllPoints()
                h.count:SetPoint("RIGHT", h.arrow, "LEFT", -6, 0)
                h.count:SetText(total > 0 and (on .. "/" .. total) or "")
                h.count:Show()
                h.arrow:Set(open)
                h.arrow:SetShown(q == "")
                h:Show()
                y = y + HEAD_H
                if open then
                    for _, it in ipairs(shown) do
                        local r = Row()
                        r.isHead, r.data = false, it
                        r:ClearAllPoints()
                        r:SetPoint("TOPLEFT", 0, -y)
                        r:SetSize(width - 26, ROW_H)
                        r.head:Hide()
                        r.count:Hide()
                        r.arrow:Hide()
                        r.sign:SetKind(it.sign)
                        r.text:ClearAllPoints()
                        r.text:SetPoint("LEFT", r.sign, "RIGHT", 9, 0)
                        r.text:SetPoint("RIGHT", -34, 0)
                        r.text:SetText(it.label)
                        r.text:Show()
                        local sel = IsSelected(it)
                        r.sel:SetShown(sel)
                        r.bar:SetShown(sel)
                        local off = it.isOn ~= nil and not it.isOn()
                        r.off:SetShown(off)
                        r.text:SetTextColor(unpack(off and C.dim or C.text))
                        r:Show()
                        y = y + ROW_H
                    end
                end
                y = y + 6
            end
        end
        for i = used + 1, #pool do pool[i]:Hide() end
        content:SetHeight(math.max(1, y))
        newsDot:SetShown(Opt().lastSeen ~= Version())
        onlyTog:Refresh()
    end

    function sb:Select(pageId, itemId)
        sb.page = pageId
        if itemId ~= nil then
            sb.itemId = itemId
        elseif sb.itemId then
            -- (T-697) O.ShowPage calls this after a sidebar click: keep the clicked item while it is on that page
            local keep
            for _, a in ipairs(sb.areas or {}) do
                for _, it in ipairs(a.items) do
                    if it.id == sb.itemId and it.page == pageId then keep = true end
                end
            end
            if not keep then sb.itemId = nil end
        end
        -- (T-727) no redraw here: O.ShowPage calls UI.RefreshAll right after, which redraws once through the refresher
    end

    -- fold or unfold every area (saved per area)
    function sb:FoldAll(fold)
        for _, a in ipairs(Areas()) do SetFolded(a.id, fold == true) end
        sb:Refresh()
    end

    ------------------------------------------------------------------------
    -- Settings results under the box
    ------------------------------------------------------------------------
    local results = CreateFrame("Frame", nil, sb)
    results:SetFrameStrata("FULLSCREEN_DIALOG")
    results:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -2)
    results:SetWidth(330)
    UI.Tex(results, "BACKGROUND", C.side):SetAllPoints()
    UI.Outline(results, C.accent)
    results:Hide()
    sb.results = results
    local buttons = {}
    for i = 1, RESULTS do
        local b = CreateFrame("Button", nil, results)
        b:SetSize(328, 24)
        b:SetPoint("TOPLEFT", 1, -1 - (i - 1) * 24)
        UI.HoverPlate(b)
        b.text = UI.Text(b, "", 12, C.text)
        b.text:SetPoint("LEFT", 8, 0)
        b.where = UI.Text(b, "", 11, C.dim, "RIGHT")
        b.where:SetPoint("RIGHT", -8, 0)
        b.text:SetPoint("RIGHT", b.where, "LEFT", -6, 0)
        b:SetScript("OnClick", function(self)
            local e = self.entry
            results:Hide()
            box.eb:SetText("")
            box.eb:ClearFocus()
            if e then OpenEntry(e) end
        end)
        buttons[i] = b
    end

    local found = {}
    local function Collect(list, q)
        for idx, e in ipairs(list) do
            local avail = e.form and e.form.available
            if type(e.label) == "string" and (not avail or avail()) then
                local rank, at = Rank(e, q)
                if rank then found[#found + 1] = { e = e, rank = rank, at = at, idx = idx, sec = list == UI.sections } end
            end
        end
    end
    local function ByRank(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.sec ~= b.sec then return not a.sec end
        return a.idx < b.idx
    end

    local function ShowResults(q)
        for i = #found, 1, -1 do found[i] = nil end
        if #q >= 2 then
            if S.EnsureAllPages then S.EnsureAllPages() end       -- (the index is filled as pages are built)
            Collect(UI.index, q)
            Collect(UI.sections, q)
            table.sort(found, ByRank)
        end
        local n = math.min(#found, RESULTS)
        for i = 1, n do
            local f, b = found[i], buttons[i]
            b.entry = f.e
            b.text:SetText(Marked(f.e.label, f.at, #q))
            local where = PAGE_NAMES[f.e.page] or f.e.page or ""
            if f.e.tab then where = where .. " > " .. (TAB_NAMES[f.e.tab] or f.e.tab) end
            b.where:SetText(where)
            b:Show()
        end
        for i = n + 1, RESULTS do buttons[i]:Hide() end
        results:SetHeight(math.max(1, n) * 24 + 2)
        results:SetShown(n > 0)
    end

    box.eb:SetScript("OnTextChanged", function(e)
        local q = (e:GetText() or ""):lower()
        hint:SetShown(q == "")
        clear:SetShown(q ~= "")
        ShowResults(q)
        sb:Refresh()
    end)
    box.eb:SetScript("OnEscapePressed", function(e) e:SetText(""); e:ClearFocus() end)
    box.eb:SetScript("OnEnterPressed", function() if results:IsShown() and buttons[1]:IsShown() then buttons[1]:Click() end end)
    clear:SetScript("OnClick", function() box.eb:SetText(""); box.eb:ClearFocus() end)
    -- a click outside the box closes the list (it is filled again by typing)
    box.eb:HookScript("OnEditFocusLost", function() C_Timer.After(0.15, function() if not box.eb:HasFocus() then results:Hide() end end) end)

    -- counts, tags and groups are plain reads of saved settings: redraw when the window refreshes
    UI.refreshers[#UI.refreshers + 1] = function() if sb:IsVisible() then sb:Refresh() end end
    sb:Refresh()
    return sb
end
