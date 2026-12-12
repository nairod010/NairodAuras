-- LookPicker: the grid of six look cards (3 x 2) shared by the welcome window's
-- "Pick a look" step and the General page. Each card draws the look live
-- (NS.Preview.NewCard) as a small copy of the standard layout (buff icons,
-- resource bar, main icons, utility icons) with the same real spells of your
-- spec on all six, so only the look differs, and shows its name and one line.
-- One click selects. Reads from the look: icons (NS.Looks.StyleFor(id, "icons"):
-- iconSize, iconSpacing, iconZoom, border*, font, outline, iconFontSize,
-- iconStackSize, iconDesaturate) and res (NS.Looks.Get(id).data.res: texture,
-- bgTexture, bgColor, border*, font, fontSize, outline, "power.height").
--   local pk = NS.LookPicker.New(parent, { cardW = n, previewH = n, cols = 3,
--                                          gap = 12, selected = id | false,
--                                          onSelect = function(id) end })
--   pk.frame, pk.width, pk.height    place it with pk.frame:SetPoint(...)
--   pk:SetSelected(id) / pk:GetSelected()
--   pk:Refresh()      draw the cards: call when it shows, when the scale of
--                     its window changes and after pk:Invalidate(). It does
--                     nothing while hidden and nothing when nothing changed.
--   pk:Invalidate()   the spec, talents or the Manager's data changed: read
--                     the sample spells again at the next Refresh (it also
--                     does that by itself each time the grid is shown)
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

function P.New(parent, o)
    -- o.selected: a look id, false for none at first, nil for the default look
    local sel = o.selected
    if sel == nil then sel = NS.Looks.DEFAULT end
    local self = setmetatable({ cards = {}, onSelect = o.onSelect, selected = sel or nil }, Picker)
    local cols, gap, cardW = o.cols or 3, o.gap or 12, o.cardW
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

    local descH = 0
    for i, look in ipairs(NS.Looks.LIST) do
        local b = CreateFrame("Button", nil, f)
        b:SetWidth(cardW)
        b.bg = UI.Tex(b, "BACKGROUND", { 1, 1, 1, 0.04 })
        b.bg:SetAllPoints()
        b.outline = UI.Outline(b, C.edge)
        UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
        b.card = NS.Preview.NewCard(b)
        b.card.frame:SetPoint("TOPLEFT", b, "TOPLEFT", PAD, -PAD)
        b.card.frame:SetSize(self.boxW, self.boxH)
        b.name = UI.Text(b, look.name, 13, C.text)
        b.name:SetPoint("TOPLEFT", PAD, -(PAD + self.boxH + 6))
        b.name:SetWidth(cardW - 2 * PAD)
        b.desc = UI.Text(b, look.desc, 11, C.dim)
        b.desc:SetWordWrap(true)
        b.desc:SetJustifyV("TOP")
        b.desc:SetWidth(cardW - 2 * PAD)
        b.desc:SetPoint("TOPLEFT", PAD, -(PAD + self.boxH + 6 + 18))
        descH = math.max(descH, math.ceil(b.desc:GetStringHeight()) + 1)
        b.id = look.id
        b:SetScript("OnClick", function() self:Select(look.id, true) end)
        self.cards[i] = b
    end
    local cardH = PAD + self.boxH + 6 + 18 + descH + PAD
    for i, b in ipairs(self.cards) do
        local row, col = math.floor((i - 1) / cols), (i - 1) % cols
        b:SetHeight(cardH)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", col * (cardW + gap), -row * (cardH + gap))
    end
    local rows = math.ceil(#self.cards / cols)
    self.width = cols * cardW + (cols - 1) * gap
    self.height = rows * cardH + (rows - 1) * gap
    f:SetSize(self.width, self.height)
    self:SetSelected(self.selected)
    return self
end

function Picker:SetSelected(id)
    self.selected = id
    for _, b in ipairs(self.cards) do
        local on = b.id == id
        b.outline(on and C.accent or C.edge)
        b.bg:SetVertexColor(1, 1, 1, on and 0.08 or 0.04)
    end
end

function Picker:GetSelected() return self.selected end

function Picker:Select(id, user)
    self:SetSelected(id)
    if user and self.onSelect then self.onSelect(id) end
end

-- read the sample spells again at the next Refresh (which draws the cards
-- again only when they or the scale differ from the last time)
function Picker:Invalidate()
    self.entries = nil
end

function Picker:Refresh()
    if not self.frame:IsVisible() then return end
    if not self.entries then self.entries, self.entrySig = P.ReadEntries() end
    -- the cards snap to whole screen pixels: draw again when the scale changes
    local sig = tostring(self.frame:GetEffectiveScale()) .. "|" .. self.entrySig
    if sig == self.sig then return end
    self.sig = sig
    -- the card draws the standard layout with the look's icon style and its
    -- resource values (NS.Looks.Get(id).data.res)
    local styles = {}
    for i, b in ipairs(self.cards) do
        local look = NS.Looks.Get(b.id)
        styles[i] = { icons = NS.Looks.StyleFor(b.id, "icons"), res = look and look.data.res or {} }
    end
    local scale = NS.Preview.CardScale(styles, self.boxW, self.boxH)
    for i, b in ipairs(self.cards) do
        b.card:Set({ icons = styles[i].icons, res = styles[i].res, entries = self.entries, scale = scale })
    end
end
