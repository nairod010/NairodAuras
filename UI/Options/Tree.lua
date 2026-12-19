-- Options/Tree: the group / aura tree (the left column of the group and aura pages): a row per group, per type, per aura; drag and fold.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\Base.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 2). It exports S.RefreshTree and S.drag (the ghost and line Build creates);
-- the tree's parent frame is S.treeChild, set in Build.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local TREE_W = S.TREE_W
local Spec, IsGroupPage, GroupName, AuraName = S.Spec, S.IsGroupPage, S.GroupName, S.AuraName
local SOURCE_TEXT, TYPES, TypeOf = S.SOURCE_TEXT, S.TYPES, S.TypeOf

----------------------------------------------------------------------------
-- The sidebar tree: a row per group, per type under it, per aura.
-- Drag an aura onto another (before / after: it joins that aura's group) or
-- onto a group / type row (end of that group). +/- folds a group.
----------------------------------------------------------------------------

local ROW = { group = 26, type = 18, aura = 24 }
local rows = {}
local drag = { from = nil }

local function Folded()
    if not NS.db.folded then NS.Set(NS.db, "folded", {}, "none") end
    return NS.db.folded
end

local function TreeEntries()
    local tag = Spec()
    local list = NS.BarList(tag)
    local out = {}
    for _, gid in ipairs(NS.GroupIDs(tag)) do
        local byType, count = {}, 0
        for i, cfg in ipairs(list) do
            if NS.GroupOf(cfg, tag) == gid then
                local t = TypeOf(cfg)
                byType[t] = byType[t] or {}
                table.insert(byType[t], i)
                count = count + 1
            end
        end
        local folded = Folded()[gid] == true
        out[#out + 1] = { kind = "group", gid = gid, count = count, folded = folded }
        if not folded then
            for _, t in ipairs(TYPES) do
                local idx = byType[t[1]]
                if idx then
                    out[#out + 1] = { kind = "type", gid = gid, label = t[2] }
                    for _, i in ipairs(idx) do out[#out + 1] = { kind = "aura", index = i, gid = gid } end
                end
            end
        end
    end
    return out
end

local function RowUnderCursor()
    for _, r in ipairs(rows) do
        if r:IsShown() and r:IsMouseOver() then
            local _, cy = GetCursorPosition()
            cy = cy / r:GetEffectiveScale()
            local _, mid = r:GetCenter()
            return r, cy < mid
        end
    end
    return nil
end

local function DragUpdate()
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    drag.ghost:ClearAllPoints()
    drag.ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x / scale + 12, y / scale)
    local r, below = RowUnderCursor()
    drag.line:Hide()
    for _, row in ipairs(rows) do row.drop:Hide() end
    if not r then return end
    if r.entry.kind ~= "aura" then
        r.drop:Show()
    elseif r.entry.index ~= drag.from then
        drag.line:ClearAllPoints()
        drag.line:SetPoint("LEFT", r, below and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
        drag.line:SetPoint("RIGHT", r, below and "BOTTOMRIGHT" or "TOPRIGHT", 0, 0)
        drag.line:Show()
    end
end

local function DragStart(r)
    local cfg = NS.BarList(Spec())[r.entry.index]
    if not cfg then return end
    drag.from = r.entry.index
    drag.ghost.text:SetText(AuraName(cfg))
    drag.ghost:SetWidth(drag.ghost.text:GetStringWidth() + 20)
    drag.ghost:Show()
    drag.ghost:SetScript("OnUpdate", DragUpdate)
end

local function DragStop()
    if not drag.from then return end
    drag.ghost:SetScript("OnUpdate", nil)
    drag.ghost:Hide()
    drag.line:Hide()
    for _, row in ipairs(rows) do row.drop:Hide() end
    local from = drag.from
    drag.from = nil
    local r, below = RowUnderCursor()
    if not r then return end
    local e = r.entry
    local pos
    if e.kind ~= "aura" then
        pos = NS.MoveBarTo(Spec(), from, nil, false, e.gid)
    elseif e.index ~= from then
        pos = NS.MoveBarTo(Spec(), from, e.index, below, e.gid)
    end
    if pos then
        O.selected = pos
        O.group = e.gid
    end
    UI.RefreshAll()
end

local function MakeRow(i)
    local r = CreateFrame("Button", nil, S.treeChild)
    r.bg = UI.Tex(r, "BACKGROUND", C.side)
    r.bg:SetAllPoints()
    r.sel = UI.Tex(r, "BORDER", C.accentSoft)
    r.sel:SetAllPoints()
    r.selBar = UI.Tex(r, "ARTWORK", C.accent)
    r.selBar:SetPoint("TOPLEFT")
    r.selBar:SetPoint("BOTTOMLEFT")
    r.selBar:SetWidth(3)
    r.drop = UI.Tex(r, "BORDER", C.accentSoft)
    r.drop:SetAllPoints()
    r.drop:Hide()
    UI.HoverPlate(r)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.text = UI.Text(r, "", 12, C.text)
    r.count = UI.Text(r, "", 10, C.dim, "RIGHT")
    r.count:SetPoint("RIGHT", -10, 0)
    r.fold = CreateFrame("Button", nil, r)
    r.fold:SetSize(16, 16)
    r.fold:SetPoint("LEFT", 10, 0)
    r.fold.t = UI.Text(r.fold, "-", 14, C.accent, "CENTER")
    r.fold.t:SetPoint("CENTER", 0, 1)
    r.fold:SetScript("OnClick", function(self)
        local e = self:GetParent().entry
        local f = Folded()
        NS.Set(f, e.gid, not f[e.gid] or nil, "none")
        UI.RefreshAll()
    end)
    r.del = CreateFrame("Button", nil, r)
    r.del:SetSize(16, 16)
    r.del:SetPoint("RIGHT", -8, 0)
    r.del.x = UI.Text(r.del, "x", 12, C.dim, "CENTER")
    r.del.x:SetPoint("CENTER", 0, 1)
    r.del:SetScript("OnEnter", function(self) self.x:SetTextColor(unpack(C.danger)) end)
    r.del:SetScript("OnLeave", function(self) self.x:SetTextColor(unpack(C.dim)) end)
    r.del:SetScript("OnClick", function(self)
        local e = self:GetParent().entry
        NS.RemoveBar(e.index, Spec())
        if O.selected == e.index then O.selected = nil; O.page = "group" end
        local n = #NS.BarList(Spec())
        if O.selected and O.selected > n then O.selected = nil end
        UI.RefreshAll()
    end)
    r:RegisterForDrag("LeftButton")
    r:SetScript("OnDragStart", function(self)
        if self.entry.kind == "aura" then DragStart(self) end
    end)
    r:SetScript("OnDragStop", DragStop)
    r:SetScript("OnClick", function(self)
        local e = self.entry
        if e.kind == "aura" then O.SelectAura(e.index) else O.SelectGroup(e.gid) end
    end)
    r:SetScript("OnEnter", function(self)
        local e = self.entry
        if e.kind ~= "aura" then return end
        local cfg = NS.BarList(Spec())[e.index]
        if not cfg then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(cfg.name or "?")
        GameTooltip:AddLine(SOURCE_TEXT[cfg.source] or cfg.source, 0.6, 0.8, 1)
        if NS.IsShared(cfg) then GameTooltip:AddLine("All specs: changes (and deleting it) apply to every spec.", 0.5, 0.8, 1, true) end
        if NS.KindTakes and not NS.KindTakes(e.gid, cfg) then
            GameTooltip:AddLine("Not shown: text groups show cooldowns and items only.", 1, 0.82, 0.2, true)
        end
        GameTooltip:AddLine("Drag to reorder, or onto another group.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return r
end

local function RefreshTree()
    if not S.treeChild then return end
    local tag = Spec()
    local list = NS.BarList(tag)
    local y = 0
    local entries = TreeEntries()
    for i, e in ipairs(entries) do
        local r = rows[i] or MakeRow(i)
        rows[i] = r
        r.entry = e
        local h = ROW[e.kind]
        r:SetSize(TREE_W - 22, h)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -y)
        y = y + h + (e.kind == "group" and 2 or 0)
        r:Show()
        r.icon:ClearAllPoints()
        r.text:ClearAllPoints()
        r.icon:Hide(); r.fold:Hide(); r.del:Hide(); r.count:SetText("")
        r.sel:Hide(); r.selBar:Hide()
        if e.kind == "group" then
            r.bg:SetVertexColor(unpack(C.card))
            r.fold:Show()
            r.fold.t:SetText(e.folded and "+" or "-")
            r.text:SetPoint("LEFT", r.fold, "RIGHT", 6, 0)
            r.text:SetPoint("RIGHT", r.count, "LEFT", -6, 0)
            UI.SetFont(r.text, 13)
            local off = not NS.GroupEnabled(e.gid)
            r.text:SetText(GroupName(e.gid) .. (off and "  |cff6f7380off|r" or ""))
            r.text:SetTextColor(unpack(off and C.dim or C.text))
            r.count:SetText(tostring(e.count))
            local on = IsGroupPage(O.page) and O.group == e.gid
            r.sel:SetShown(on); r.selBar:SetShown(on)
        elseif e.kind == "type" then
            r.bg:SetVertexColor(unpack(C.side))
            r.text:SetPoint("LEFT", r, "LEFT", 34, -1)
            UI.SetFont(r.text, 11)
            r.text:SetText(e.label:upper())
            r.text:SetTextColor(unpack(C.dim))
        else
            local cfg = list[e.index]
            r.bg:SetVertexColor(unpack(C.side))
            r.icon:Show()
            r.icon:SetPoint("LEFT", r, "LEFT", 34, 0)
            r.icon:SetTexture(cfg.icon or 134400)
            -- (T-757) an entry its group's kind does not take (an aura in a text group) is dimmed like an unloaded one; the tooltip says why
            local takes = NS.KindTakes == nil or NS.KindTakes(e.gid, cfg)
            local loaded = cfg.enabled and takes and (not NS.IsCurrentSpec(tag) or NS.Talents.Pass(cfg))
            r.icon:SetDesaturated(not loaded)
            r.del:Show()
            r.text:SetPoint("LEFT", r.icon, "RIGHT", 7, 0)
            r.text:SetPoint("RIGHT", r.del, "LEFT", -4, 0)
            UI.SetFont(r.text, 12)
            local name = AuraName(cfg)
            if not loaded then name = "|cff808080" .. name .. "|r" end
            local tags = {}
            if NS.IsShared(cfg) then tags[#tags + 1] = "all" end
            if cfg.talent then tags[#tags + 1] = "talent" end
            if #tags > 0 then name = name .. " |cff6f7380" .. table.concat(tags, "·") .. "|r" end
            r.text:SetText(name)
            r.text:SetTextColor(unpack(C.text))
            local on = O.page == "aura" and O.selected == e.index
            r.sel:SetShown(on); r.selBar:SetShown(on)
        end
    end
    for i = #entries + 1, #rows do rows[i]:Hide() end
    S.treeChild:SetHeight(math.max(1, y))
end

S.RefreshTree, S.drag = RefreshTree, drag
