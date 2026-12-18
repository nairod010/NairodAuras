-- LookPicker: a grid of style cards shared by the General page and the welcome window's first step (T-306).
-- Owner: Stylist (UI). Load: part Options, after UI\StyleDesigner.lua.
-- Must not: save anything or need a group (it only draws and reports the selection), or read the spells in combat.
-- A card is a STYLE (UI/Styles.lua): the two presets Clean and Compact, then the saved
-- styles by name, and (opts.own) a "Keep my own look" card drawn from the player's current setup
-- (NS.Styles.Capture). Each card draws its style live (NS.Preview.NewCard) as a small copy of the standard
-- layout (buff icons, resource bar, main icons, utility icons) with the same real spells of your spec on
-- all of them, so only the style differs, and shows its name and one line. One click selects. A card
-- reads from its style: the Essential slot's icon style (else the first icon slot; sizes scaled at the
-- screen factor, as the Style designer does) and the res values (flat keys, on top of Clean's).
-- Keys: "clean" | "compact" | "s:<saved name>" | "own". Pages of cols x rows cards (6) when there are more.
--   local pk = NS.LookPicker.New(parent, { cardW = n, previewH = n, cols = 3, rows = 2, gap = 12,
--                                          selected = key | false, own = true | nil,
--                                          onSelect = function(key) end })
--   pk.frame, pk.width, pk.height    place it with pk.frame:SetPoint(...)
--   pk:SetSelected(key) / pk:GetSelected()      (SetSelected turns to the card's page)
--   pk:Refresh()      draw the cards: call when it shows, when the scale of
--                     its window changes and after pk:Invalidate(). It does
--                     nothing while hidden and nothing when nothing changed. A style saved or
--                     deleted since is noticed here.
--   pk:Invalidate()   the spec, talents or the Manager's data changed: read the sample spells and the
--                     styles again at the next Refresh (it also does that each time the grid is shown)
--   NS.LookPicker.StyleFor(key)      the style table of a card key (a copy), or nil
--   NS.LookPicker.CardInput(style)   -> the icon style and the res table a card is drawn from
-- Nothing is saved and no group is needed. Only names and icons from the
-- catalog are used; in combat (the lists can't be read) it draws samples.
local ADDON, NS = ...
local UI = NS.UI
local C = UI.C

local P = {}
NS.LookPicker = P

local Picker = {}
Picker.__index = Picker

local PAD = 8

-- The ten sample entries of the cards from the Manager's lists for this spec:
-- 2 buff icons (the buffs list, then the tracked bars), 5 main icons (the
-- essential list) and 3 utility icons (the utility list). A missing one is
-- false (the card then draws its own sample icon). Returns the list and a text
-- that changes when any of them does.
function P.ReadEntries()
    local out, sig = { false, false, false, false, false, false, false, false, false, false }, {}
    if InCombatLockdown() or not (NS.Layouts and NS.Layouts.Entries) then return out, "none" end
    local function List(key)
        local ok, list = pcall(NS.Layouts.Entries, key)
        if not ok then NS.Error("lookpicker entries", list) end
        if ok and type(list) == "table" then return list end
        return {}
    end
    local function Take(first, second, n, kind, from)
        local at = 0
        for _, list in ipairs({ first, second }) do
            for _, e in ipairs(list) do
                if at >= n then return end
                if type(e) == "table" and type(e.name) == "string" and e.icon then
                    at = at + 1
                    out[from + at - 1] = { name = e.name, icon = e.icon, spellID = e.spellID, kind = kind }
                    sig[#sig + 1] = e.name .. ":" .. tostring(e.icon)
                end
            end
        end
    end
    Take(List("buffs"), List("bars"), 2, "aura", 1)
    Take(List("essential"), {}, 5, "cooldown", 3)
    Take(List("utility"), {}, 3, "cooldown", 8)
    return out, table.concat(sig, "|")
end

local DESC_H = 30                       -- two lines of the one-line text
local NAV_H = 26                        -- the page buttons under the grid (kept free when there is one page)
local PRESETS = { "block", "clean", "compact" }      -- (T-671: Block first)

-- the icon style a card draws: Clean's complete style with the style's Essential slot (else its first
-- icon slot) on top, sizes scaled at the screen factor like the Style designer's preview
local function IconStyleOf(style)
    local L, S = NS.Looks, NS.Styles
    local slot = S.SlotsByRole(style).essential
    if not slot then
        for _, s in ipairs(style.slots or {}) do
            if type(s) == "table" and s.display == "icons" and type(s.style) == "table" then slot = s break end
        end
    end
    local st = L.StyleFor("clean", "icons")
    if not (slot and type(slot.style) == "table") then return st end
    local k = L.ScreenFactor()
    for key, v in pairs(slot.style) do
        if type(v) == "table" then
            st[key] = NS.CopyTable(v)
        elseif type(v) == "number" and L.SCALED[key] then
            st[key] = L.Scaled(v, k, key)
        else
            st[key] = v
        end
    end
    st.display = "icons"
    return st
end

-- the resource values a card draws: Clean's, then the style's own keys
local function ResOf(style)
    local base = NS.Looks.Get("clean")
    local res = base and NS.CopyTable(base.data.res) or {}
    if type(style.res) == "table" then
        for key, v in pairs(style.res) do
            if type(v) == "table" then res[key] = NS.CopyTable(v) else res[key] = v end
        end
    end
    return res
end

function P.CardInput(style) return IconStyleOf(style), ResOf(style) end

-- a scaled size's key: "souls.height" / "salvo.width" ... scale like "height" / "width" (the Styles keys scale at Apply)
function P.ScaleKey(key)
    if type(key) ~= "string" then return key end
    if NS.Looks.SCALED[key] then return key end
    if key:find("%.height$") then return "height" end
    if key:find("%.width$") then return "width" end
    return key
end

-- (T-378) a style (stored, k = 1) as the preview of the welcome window draws it, mapped as the Style
-- designer's layout does (its LayoutCall) without the editor-only parts (places, grow, extras, widths, texts):
-- icons from the Essential slot, else Utility (a step bigger, as the build makes them), else Buffs; the
-- Utility step and the Buffs sizes from their slots; the bars slot; res / cast / gcd as scaled copies at the
-- screen factor k (a key such as "souls.height" scales like "height"). Returns the style table
-- { icons, bars, res, cast, gcd } and what the style says of the places: { castPlace, castPos, gcdOn,
-- power } (nil where it says nothing; power is false when its res["power.enabled"] is off).
-- (T-380) one slot's complete group style: Clean's for that display with the slot's own keys on top (sizes
-- scaled at k, a copy). The Style designer's extra groups use it too.
function P.SlotStyle(slot, display, k)
    local L = NS.Looks
    k = k or L.ScreenFactor()
    local st = L.StyleFor("clean", display)
    for key, v in pairs(type(slot) == "table" and slot.style or {}) do
        st[key] = type(v) == "table" and NS.CopyTable(v) or v
    end
    for key in pairs(L.SCALED) do
        if not key:find(".", 1, true) and type(st[key]) == "number" then st[key] = L.Scaled(st[key], k, key) end
    end
    st.display = display
    return st
end

-- bare (T-380): res / cast / gcd are copies of the style's own tables only (the Style designer's preview
-- falls back to the player's defaults in the preview itself); without it they start from Clean's values
function P.LayoutStyle(style, k, bare)
    local L, S = NS.Looks, NS.Styles
    k = k or L.ScreenFactor()
    local function Shown(v, key)
        if type(v) == "number" and L.SCALED[key] then return L.Scaled(v, k, key) end
        return v
    end
    local function Slot(slot, display) return P.SlotStyle(slot, display, k) end
    local function Scaled(t)
        local out = {}
        for key, v in pairs(t or {}) do
            if type(v) == "table" then out[key] = NS.CopyTable(v) else out[key] = Shown(v, P.ScaleKey(key)) end
        end
        return out
    end
    local by = S.SlotsByRole(style)
    local ess, utl, buf, trk = by.essential, by.utility, by.buffs, by.bars
    local iconsOf = (ess and ess.display == "icons" and ess) or (utl and utl.display == "icons" and utl)
        or (buf and buf.display == "icons" and buf) or nil
    local Size = NS.Scale.IconSizeOf
    local si
    if iconsOf then
        si = Slot(iconsOf, "icons")
        if iconsOf == ess then
            if utl and utl.display == "icons" then si.utilityStep = math.max(0, Size(si) - Size(Slot(utl, "icons"))) end
        elseif iconsOf == utl then
            si.utilityStep = L.UtilityStep(k)
            L.SetIconSize(si, Size(si) + si.utilityStep)
        end
        if buf and buf.display == "icons" then
            local b = Slot(buf, "icons")
            si.buffW, si.buffH = b.iconWidth or b.iconSize, b.iconHeight or b.iconSize
        end
    else
        si = L.StyleFor("clean", "icons")
    end
    local clean = not bare and L.Get("clean").data or {}
    local res = bare and (type(style.res) == "table" and style.res or {}) or ResOf(style)
    local out = {
        icons = si, bars = trk and Slot(trk, "bars") or L.StyleFor("clean", "bars"),
        res = Scaled(res), cast = Scaled(style.cast or clean.cast), gcd = Scaled(style.gcd or clean.gcd),
    }
    local power = res["power.enabled"] ~= false
    return out, {
        castPlace = style.castPlace,
        castPos = (style.castPlace == "free" and type(style.castPos) == "table") and style.castPos or nil,
        gcdOn = style.gcdOn, power = power,
    }
end

-- the style a card key stands for (a copy), or nil
function P.StyleFor(key)
    local S = NS.Styles
    if not (S and type(key) == "string") then return nil end
    if key == "own" then
        local ok, st = pcall(S.Capture, NS.SpecKey())
        if not ok then NS.Error("lookpicker capture", st) end
        return ok and st or nil
    end
    local name = key:match("^s:(.+)$")
    if name then return S.Get(name) end
    if S.PRESETS[key] then return S.Preset(key) end
    return nil
end

-- the cards, in order: presets, saved styles by name, then (o.own) the player's own look
function P.Items(o)
    local S = NS.Styles
    local items = {}
    if not S then return items end
    local function Add(key, name, desc, style)
        if type(style) ~= "table" then return end
        local ok, icons, res = pcall(P.CardInput, style)
        if not ok then NS.Error("lookpicker card input", icons) end
        if ok then items[#items + 1] = { key = key, name = name, desc = desc, icons = icons, res = res } end
    end
    for _, id in ipairs(PRESETS) do
        local st = S.Preset(id)
        local look = NS.Looks.Get(id)
        if st then Add(id, st.name or id, look and look.desc or "", st) end
    end
    for _, e in ipairs(S.List()) do
        if not e.preset then Add("s:" .. e.name, e.name, "Saved style", S.Get(e.name)) end
    end
    if o and o.own then Add("own", "Keep my own look", "Your current look, as it is now.", P.StyleFor("own")) end
    return items
end

-- what the list of cards depends on, cheaply: the saved names
local function ListSig(own)
    local S = NS.Styles
    local t = { own and "own" or "-" }
    if S then for _, e in ipairs(S.List()) do t[#t + 1] = e.name end end
    return table.concat(t, "\n")
end

function P.New(parent, o)
    -- o.selected: a card key, false for none at first, nil for "clean"
    local sel = o.selected
    if sel == nil then sel = "clean" end
    local self = setmetatable({ cards = {}, onSelect = o.onSelect, selected = sel or nil, own = o.own == true, page = 1 }, Picker)
    local cols, rows, gap, cardW = o.cols or 3, o.rows or 2, o.gap or 12, o.cardW
    self.cols, self.rows, self.perPage = cols, rows, cols * rows
    self.boxW, self.boxH = cardW - 2 * PAD, o.previewH or 96
    local f = CreateFrame("Frame", nil, parent)
    self.frame = f
    -- the sample spells are read again each time the cards are shown (not in
    -- combat, and talents may have changed); they are drawn again only if they differ
    f:SetScript("OnShow", function()
        if NS.Catalog and NS.Catalog.Dirty and not InCombatLockdown() then NS.Catalog.Dirty() end
        self:Invalidate()
        self:Refresh()
    end)

    local cardH = PAD + self.boxH + 6 + 18 + DESC_H + PAD
    for i = 1, self.perPage do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(cardW, cardH)
        local row, col = math.floor((i - 1) / cols), (i - 1) % cols
        b:SetPoint("TOPLEFT", f, "TOPLEFT", col * (cardW + gap), -row * (cardH + gap))
        b.bg = UI.Tex(b, "BACKGROUND", { 1, 1, 1, 0.04 })
        b.bg:SetAllPoints()
        b.outline = UI.Outline(b, C.edge)
        UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
        b.card = NS.Preview.NewCard(b)
        b.card.frame:SetPoint("TOPLEFT", b, "TOPLEFT", PAD, -PAD)
        b.card.frame:SetSize(self.boxW, self.boxH)
        b.name = UI.Text(b, "", 13, C.text)
        b.name:SetPoint("TOPLEFT", PAD, -(PAD + self.boxH + 6))
        b.name:SetWidth(cardW - 2 * PAD)
        b.name:SetWordWrap(false)
        b.desc = UI.Text(b, "", 11, C.dim)
        b.desc:SetWordWrap(true)
        b.desc:SetJustifyV("TOP")
        b.desc:SetWidth(cardW - 2 * PAD)
        b.desc:SetHeight(DESC_H)
        b.desc:SetPoint("TOPLEFT", PAD, -(PAD + self.boxH + 6 + 18))
        b:SetScript("OnClick", function() if b.key then self:Select(b.key, true) end end)
        b:Hide()
        self.cards[i] = b
    end
    self.width = cols * cardW + (cols - 1) * gap
    self.height = rows * cardH + (rows - 1) * gap + NAV_H
    f:SetSize(self.width, self.height)
    -- the page buttons
    local navY = -(rows * (cardH + gap) - gap + 4)
    self.prev = UI.Button(f, "<", 30, 22, function() self:Turn(-1) end)
    self.prev:SetPoint("TOPLEFT", f, "TOPLEFT", 0, navY)
    self.next = UI.Button(f, ">", 30, 22, function() self:Turn(1) end)
    self.next:SetPoint("LEFT", self.prev, "RIGHT", 6, 0)
    self.pageText = UI.Text(f, "", 11, C.dim)
    self.pageText:SetPoint("LEFT", self.next, "RIGHT", 8, 0)
    self.prev:Hide()
    self.next:Hide()
    self:SetSelected(self.selected)
    return self
end

function Picker:ApplySelection()
    for _, b in ipairs(self.cards) do
        local on = b.key ~= nil and b.key == self.selected
        b.outline(on and C.accent or C.edge)
        b.bg:SetVertexColor(1, 1, 1, on and 0.08 or 0.04)
    end
end

-- picks a card (and turns to its page); false / nil picks none
function Picker:SetSelected(key)
    self.selected = key or nil
    if key and self.items then
        for i, item in ipairs(self.items) do
            if item.key == key then
                local page = math.floor((i - 1) / self.perPage) + 1
                if page ~= self.page then self.page = page; self.sig = nil; self:Refresh() end
                break
            end
        end
    end
    self:ApplySelection()
end

function Picker:GetSelected() return self.selected end

function Picker:Select(key, user)
    self:SetSelected(key)
    if user and self.onSelect then self.onSelect(key) end
end

function Picker:Turn(by)
    self.page = self.page + by
    self.sig = nil
    self:Refresh()
end

-- read the sample spells and the styles again at the next Refresh (which draws the cards
-- again only when they, the page or the scale differ from the last time)
function Picker:Invalidate()
    self.entries = nil
    self.items = nil
    self.sig = nil
end

function Picker:Refresh()
    if not self.frame:IsVisible() then return end
    if not self.entries then self.entries, self.entrySig = P.ReadEntries() end
    local listSig = ListSig(self.own)
    if listSig ~= self.listSig then self.listSig = listSig; self.items = nil end
    if not self.items then
        self.items = P.Items(self)
        self.sig = nil
    end
    local n = #self.items
    local pages = math.max(1, math.ceil(n / self.perPage))
    self.page = math.max(1, math.min(pages, self.page))
    -- the cards snap to whole screen pixels: draw again when the scale changes
    local sig = tostring(self.frame:GetEffectiveScale()) .. "|" .. self.entrySig .. "|" .. self.page .. "|" .. n
    if sig == self.sig then return end
    self.sig = sig
    -- one scale for all the cards, so a small style stays smaller than a big one
    local scale = NS.Preview.CardScale(self.items, self.boxW, self.boxH)
    for i, b in ipairs(self.cards) do
        local item = self.items[(self.page - 1) * self.perPage + i]
        if item then
            b.key = item.key
            b.name:SetText(item.name)
            b.desc:SetText(item.desc or "")
            b:Show()
            local ok, err = pcall(b.card.Set, b.card, { icons = item.icons, res = item.res, entries = self.entries, scale = scale })
            if not ok and NS.Error then NS.Error("lookpicker", err) end
        else
            b.key = nil
            b:Hide()
        end
    end
    self.prev:SetShown(pages > 1)
    self.next:SetShown(pages > 1)
    self.prev:Enable(self.page > 1)
    self.next:Enable(self.page < pages)
    self.pageText:SetText(pages > 1 and ("%d / %d"):format(self.page, pages) or "")
    self:ApplySelection()
end
