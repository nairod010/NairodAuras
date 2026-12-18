-- Options/NewsPage: the "What's new" page of the /ncdm window (T-702, plan T-689 step N1): one card per release (newest first, from
--   S.news in NewsData.lua) with New / Changed / Fixed lines, a search box over all the text, and the "seen" mark of the sidebar's dot.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\HomePage.lua and UI\Options\NewsData.lua, before UI\Options\Window.lua.
-- Must not: write saved settings except through NS.Set (only optUI.lastSeen), read secret values, run protected calls, or do per-frame
--   work (no OnUpdate: the cards are laid out when a card is clicked or the search text changes).
-- Registers S.pageBuilders.news (Build copies it into the window's builders) and S.PAGE_RANK.news.
-- Fold state of the cards is this session's only (a local table, never saved): the newest card starts open, the older ones folded.
-- Saved (account): optUI.lastSeen = the .toc Version, written while the page is shown (Sidebar.lua shows its dot while it differs).
--   This page is the ONE writer of lastSeen (the sidebar only reads it; Launcher.lua sets it quietly for a new player at login).
--   The write happens in the page's OnShow, inside O.ShowPage's page loop; ShowPage then calls UI.RefreshAll, whose sidebar refresher
--   reads the new value, so no redraw is asked for here.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W
local NewPage, FormIn = S.NewPage, S.FormIn

S.PAGE_RANK.news = 12

local HEAD_H, SEC_H, LINE_GAP, PAD_X, BULLET_W = 30, 20, 4, 14, 14
local TOP = 42                                  -- the search block above the list (6 + 30 + 6)
local SECTIONS = { { "new", "New" }, { "changed", "Changed" }, { "fixed", "Fixed" } }

local function Version()
    local v = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(NS.ADDON or ADDON, "Version")
    return type(v) == "string" and v or "?"
end

-- the first write creates optUI; every write goes through NS.Set (as Sidebar.lua's OptSet)
local function MarkSeen()
    if not NS.acct then return end
    local ui = NS.acct.optUI
    if type(ui) ~= "table" then
        NS.Set(NS.acct, "optUI", {}, "none")
        ui = NS.acct.optUI
    end
    local v = Version()
    if type(ui) == "table" and ui.lastSeen ~= v then NS.Set(ui, "lastSeen", v, "none") end
end

-- a small chevron: points right when folded, down when open (as the sidebar's)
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

local function Str(v) return type(v) == "string" and v or "" end

local function BuildNewsPage()
    local p = NewPage("news", "What's new", "What each release brought. Search covers every release.")
    local f, content = FormIn(p, "news", nil, 10, 20, FORM_W)
    local news = type(S.news) == "table" and S.news or {}
    local textW = FORM_W - PAD_X * 2 - BULLET_W

    local query = ""                            -- lower case, trimmed
    local open = { [1] = true }                 -- the newest card starts open (session only)
    local cards = {}
    local list, empty

    -- 1. the search box
    f:Block(30, function(fr)
        local box = UI.Field(fr, 280, 24)
        box:SetPoint("TOPLEFT", 0, -3)
        local hint = UI.Text(box, "Search the release notes", 12, C.faint)
        hint:SetPoint("LEFT", 8, 0)
        box.eb:SetScript("OnEscapePressed", function(e)
            e:SetText("")
            e:ClearFocus()
        end)
        box.eb:SetScript("OnTextChanged", function(e)
            local t = e:GetText()
            hint:SetShown(t == "")
            query = t:lower():match("^%s*(.-)%s*$")
            if p.Layout then p.Layout() end
        end)
    end)

    -- 2. the cards (built once; Layout shows, hides and places them)
    list = f:Block(10, function(fr)
        empty = UI.Text(fr, "", 12, C.dim)
        empty:SetPoint("TOPLEFT", 4, -8)
        empty:SetPoint("RIGHT", fr, "RIGHT", -4, 0)
        empty:SetWordWrap(true)
        for i, rel in ipairs(news) do
            if type(rel) == "table" then
                local c = { rel = rel, index = i, secs = {} }
                c.frame = CreateFrame("Frame", nil, fr)
                c.frame:SetPoint("TOPLEFT")
                c.frame:SetWidth(FORM_W)
                UI.Tex(c.frame, "BACKGROUND", C.card):SetAllPoints()
                UI.Outline(c.frame, { 1, 1, 1, 0.045 })
                local bar = UI.Tex(c.frame, "ARTWORK", C.accent)
                bar:SetPoint("TOPLEFT")
                bar:SetPoint("BOTTOMLEFT")
                bar:SetWidth(3)
                c.head = CreateFrame("Button", nil, c.frame)
                c.head:SetPoint("TOPLEFT")
                c.head:SetPoint("TOPRIGHT")
                c.head:SetHeight(HEAD_H)
                c.arrow = Arrow(c.head)
                c.arrow:SetPoint("LEFT", 14, 0)
                c.title = UI.Text(c.head, "v" .. Str(rel.version), 14, C.text)
                c.title:SetPoint("LEFT", 34, 0)
                c.date = UI.Text(c.head, Str(rel.date), 11, C.faint, "RIGHT")
                c.date:SetPoint("RIGHT", -12, 0)
                c.head:SetScript("OnEnter", function() c.title:SetTextColor(unpack(C.accent)) end)
                c.head:SetScript("OnLeave", function() c.title:SetTextColor(unpack(C.text)) end)
                c.head:SetScript("OnClick", function()
                    open[i] = not open[i]
                    p.Layout()
                end)
                c.key = (Str(rel.version) .. " " .. Str(rel.date)):lower()
                for _, def in ipairs(SECTIONS) do
                    local src = rel[def[1]]
                    if type(src) == "table" and #src > 0 then
                        local sec = { lines = {} }
                        sec.label = UI.Text(c.frame, def[2]:upper(), 11, C.dim)
                        for _, text in ipairs(src) do
                            local ln = { text = Str(text) }
                            ln.low = ln.text:lower()
                            ln.dot = UI.Tex(c.frame, "ARTWORK", C.accent)
                            ln.dot:SetSize(4, 4)
                            ln.fs = UI.Text(c.frame, ln.text, 12, C.text)
                            ln.fs:SetWordWrap(true)
                            ln.fs:SetWidth(textW)
                            ln.fs:SetJustifyV("TOP")
                            sec.lines[#sec.lines + 1] = ln
                        end
                        c.secs[#c.secs + 1] = sec
                    end
                end
                cards[#cards + 1] = c
            end
        end
    end)

    -- one card: place its lines (only those matching the search); returns its height, or nil when nothing in it matches
    local function LayoutCard(c)
        local all = query == "" or c.key:find(query, 1, true) ~= nil
        local hit = all
        for _, sec in ipairs(c.secs) do
            for _, ln in ipairs(sec.lines) do
                ln.show = all or ln.low:find(query, 1, true) ~= nil
                if ln.show then hit = true end
            end
        end
        local isOpen = query ~= "" or open[c.index] == true
        c.arrow:Set(isOpen)
        if not hit then return nil end
        local y = HEAD_H
        for _, sec in ipairs(c.secs) do
            local any = false
            for _, ln in ipairs(sec.lines) do
                if ln.show then any = true end
            end
            sec.label:SetShown(isOpen and any)
            if isOpen and any then
                sec.label:ClearAllPoints()
                sec.label:SetPoint("TOPLEFT", PAD_X, -y - 4)
                y = y + SEC_H
            end
            for _, ln in ipairs(sec.lines) do
                local on = isOpen and ln.show
                ln.fs:SetShown(on)
                ln.dot:SetShown(on)
                if on then
                    ln.fs:ClearAllPoints()
                    ln.fs:SetPoint("TOPLEFT", PAD_X + BULLET_W, -y)
                    ln.dot:ClearAllPoints()
                    ln.dot:SetPoint("TOPLEFT", PAD_X + 2, -y - 5)
                    y = y + math.max(14, ln.fs:GetStringHeight()) + LINE_GAP
                end
            end
        end
        if isOpen then y = y + 8 end
        return y
    end

    function p.Layout()
        local y, shown = 0, 0
        for _, c in ipairs(cards) do
            local h = LayoutCard(c)
            c.frame:SetShown(h ~= nil)
            if h then
                c.frame:ClearAllPoints()
                c.frame:SetPoint("TOPLEFT", 0, -y)
                c.frame:SetHeight(h)
                y = y + h + 8
                shown = shown + 1
            end
        end
        if shown == 0 then
            empty:SetText(#cards == 0 and "No release notes yet." or "No release note has that word.")
            empty:Show()
            y = 40
        else
            empty:Hide()
        end
        list:SetHeight(y)
        content:SetHeight(TOP + y + 12)
    end
    p.Layout()
    f:Finish()
    content:SetHeight(TOP + list:GetHeight() + 12)      -- (Finish sized it for the empty list)

    -- showing the page is "seeing" the news: the sidebar's dot clears. Lay out again first: the page was built hidden,
    -- and a hidden text may report a height of 0 on the first layout (T-706)
    p:SetScript("OnShow", function()
        p.Layout()
        MarkSeen()
    end)
end

S.pageBuilders.news = BuildNewsPage
