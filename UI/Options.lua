-- Options: the /mab window, built on UIKit's flat theme.
--   sidebar: the addon's name, the spec being edited, then a tree of the
--            spec's groups with their auras sorted under Cooldowns / Summons
--            / Debuffs / Buffs (click a group to customise it, an aura to edit
--            it, drag auras to reorder or regroup), + New group / + Add aura,
--            and the Profiles and General pages
--   header : the page's title and a line about it, the settings search
--   pages  : group (Layout / Appearance / Text / Effects), aura (General /
--            Load / Stacks & effects / Look), both under a live preview;
--            Add aura, Profiles, General
--   footer : Unlock / Lock, Close
local ADDON, NS = ...

local O = {}
NS.Options = O
local UI = NS.UI
local C = UI.C

local WIN_W, WIN_H = 1120, 720
local SIDE_W = 260
local MAIN_W = WIN_W - SIDE_W
local FORM_W = MAIN_W - 40 - 30
local PREVIEW_H = 130

O.selected = nil        -- the aura being edited (index in the spec's list)
O.group = nil           -- the group being customised
O.spec = nil            -- the spec being edited (default: the one being played)
O.page = "group"
O.groupTab = "layout"
O.auraTab = "general"

local win, body
local pages, tabSets = {}, {}
local builders = {}     -- page id -> function building it; run once, on the page's first view
local header = {}

----------------------------------------------------------------------------
-- State helpers
----------------------------------------------------------------------------

local function Spec()
    if not O.spec then O.spec = NS.SpecKey() end
    return O.spec
end
function O.EditingSpec() return Spec() end

local function CurrentGroup()
    if not (O.group and NS.HasGroup(O.group, Spec())) then O.group = NS.FirstGroup(Spec()) end
    return O.group
end

local function Style() return NS.StyleOf(CurrentGroup()) end
-- What the Bar groups / Icon groups pages change: the selected group, or
-- (O.editAll) every group of the spec shown that way.
O.editAll = false
local GROUP_PAGES = { bars = true, icons = true, resources = true }
local function IsGroupPage(id) return GROUP_PAGES[id] == true end
local function KindOf(gid)
    -- no group (a spec without any): no kind. NS.StyleOf(nil) is a fallback
    -- style, which would pass for a Bar group.
    if not gid then return nil end
    local d = NS.StyleOf(gid).display
    return (d == "icons" or d == "resources") and d or "bars"
end
local function GroupsOfKind(kind)
    local out = {}
    for _, gid in ipairs(NS.GroupIDs(Spec())) do
        if KindOf(gid) == kind then out[#out + 1] = gid end
    end
    return out
end
local function EditTargets()
    if O.editAll and IsGroupPage(O.page) then
        local list = GroupsOfKind(O.page)
        if #list > 0 then return list end
    end
    return { CurrentGroup() }
end
local function OneGroup() return not (O.editAll and IsGroupPage(O.page)) end
local function StyleGet(k) return function() return Style()[k] end end
local function StyleSet(k, hint)
    return function(v)
        local targets = EditTargets()
        local styles = {}
        for i = 1, #targets do styles[i] = NS.StyleOf(targets[i]) end
        NS.SetEach(styles, k, v, hint or "style")
    end
end

local function Sel()
    local list = NS.BarList(Spec())
    return O.selected and list[O.selected] or nil
end
local function HasSel() return Sel() ~= nil end

local function GroupItems()
    local out = {}
    for _, gid in ipairs(NS.GroupIDs(Spec())) do out[#out + 1] = { NS.Group(gid).name, gid } end
    return out
end

local function GroupName(gid)
    local g = NS.Group(gid)
    return g and g.name or "?"
end

-- a font menu shows each font in itself
local function FontPreview(button, name)
    local path = NS.Media.Fetch("font", name)
    for _, r in ipairs({ button:GetRegions() }) do
        if r:IsObjectType("FontString") and r:GetText() == name then
            local _, size = r:GetFont()
            r:SetFont(path, (size or 12) + 1, "")
        end
    end
end
local function FontDrop(get, set, w)
    return function(cell)
        return UI.Dropdown(cell, w or 170, function()
            local out = {}
            for _, n in ipairs(NS.Media.List("font")) do out[#out + 1] = { n, n } end
            return out
        end, get, set, FontPreview)
    end
end

local function MediaItems(kind)
    return function()
        local out = {}
        for _, n in ipairs(NS.Media.List(kind)) do out[#out + 1] = { n, n } end
        return out
    end
end

local SOURCE_TEXT = {
    target = "My debuff on my target",
    player = "My buff on me",
    selfdebuff = "A debuff on me",
    cooldown = "Spell cooldown",
    totem = "My summon / totem",
    item = "Item cooldown / count",
}

-- how the sidebar sorts an aura
local TYPES = { { "cooldown", "Cooldowns" }, { "item", "Items" }, { "summon", "Summons" }, { "debuff", "Debuffs" }, { "buff", "Buffs" } }
local function TypeOf(cfg)
    if cfg.source == "cooldown" then return "cooldown" end
    if cfg.source == "item" then return "item" end
    if cfg.source == "totem" then return "summon" end
    if cfg.source == "target" or cfg.source == "selfdebuff" then return "debuff" end
    if cfg.source == "player" then return "buff" end
    -- no source (an old save the data fix has not reached): by its spell
    return NS.Catalog.IsHarmful(cfg.spellID) and "debuff" or "buff"
end

local function ParseIDs(text)
    local ids = {}
    for n in tostring(text or ""):gmatch("%d+") do
        local v = tonumber(n)
        if v and v > 0 then ids[#ids + 1] = v end
    end
    return ids
end

local function Icon(tex, size)
    return ("|T%s:%d:%d:0:0:64:64:5:59:5:59|t"):format(tostring(tex or 134400), size or 16, size or 16)
end

local function AuraName(cfg)
    return (cfg.label and cfg.label ~= "") and cfg.label or cfg.name or "?"
end

-- Profiles: a name prompt (new / copy / rename) and a confirm, both in the
-- kit's own dialog. A name that is empty or taken keeps the dialog open with
-- the reason.
local NAME_TITLES = { new = "New profile", copy = "Copy as new", rename = "Rename profile" }

local function AskName(mode, from, prompt)
    UI.Dialog({
        owner = win,
        title = NAME_TITLES[mode] or "Profile name",
        text = prompt,
        edit = mode == "rename" and from or "",
        onAccept = function(name)
            name = (name or ""):match("^%s*(.-)%s*$")
            if name == "" then return false, "Type a name." end
            if mode == "rename" and name == from then return false, "That is already its name." end
            if NS.acct.profiles[name] then return false, "That name is already taken." end
            local ok
            if mode == "rename" then
                ok = NS.RenameProfile(from, name)
            else
                ok = NS.NewProfile(name, mode == "copy" and from or nil)
            end
            -- refused for another reason (in combat): the game already said why
            if not ok then return false, "Not possible right now." end
            UI.RefreshAll()
        end,
    })
end

-- danger buttons: the label says what happens (Delete, Reset, Replace)
local function Confirm(title, text, fn, label)
    UI.Confirm(title, text, fn, label, true, win)
end

-- the active profile changed or was replaced: forget what was selected
function O.ProfileChanged()
    O.group, O.selected = nil, nil
    O.lookMsg = ""
    O.styleMsg = ""
    if O.page == "aura" or O.page == "group" then O.page = "group" end
    O.Refresh()
end

----------------------------------------------------------------------------
-- Navigation
----------------------------------------------------------------------------

-- "group" stands for the page matching the current group: Bar groups or Icon groups.
-- Opening one of those with a group of the other kind picks one of its kind.
local function ResolvePage(id)
    if id == "group" then return KindOf(CurrentGroup()) or "bars" end
    if IsGroupPage(id) and KindOf(CurrentGroup()) ~= id then
        local list = GroupsOfKind(id)
        if list[1] then O.group = list[1] end
    end
    return id
end
O.ResolvePage = ResolvePage

-- Pages are built when first shown (the first /mab only builds the window and
-- the page it opens on). true when the page exists afterwards.
local function EnsurePage(id)
    if pages[id] then return true end
    local build = builders[id]
    if not build then return false end
    builders[id] = nil
    build()
    return pages[id] ~= nil
end

-- the search index must list every setting: build whatever is still missing,
-- then put the entries back in page order (the order the pages used to be built in)
local PAGE_RANK = { castbars = 1, bars = 2, icons = 3, resources = 4, power = 5, aura = 6, add = 7, profiles = 8, general = 9,
    styledesigner = 10 }
local function EnsureAllPages()
    if next(builders) == nil then return end
    for id in pairs(PAGE_RANK) do EnsurePage(id) end
    local idx = UI.index
    for i, e in ipairs(idx) do e.seq = i end
    table.sort(idx, function(a, b)
        local ra, rb = PAGE_RANK[a.page] or 99, PAGE_RANK[b.page] or 99
        if ra ~= rb then return ra < rb end
        return a.seq < b.seq
    end)
end

function O.ShowPage(id)
    id = ResolvePage(id)
    O.page = id
    EnsurePage(id)
    for pid, pg in pairs(pages) do pg.frame:SetShown(pid == id) end
    UI.RefreshAll()
end

function O.SelectGroup(gid)
    O.group = gid
    O.selected = nil
    O.editAll = false
    O.ShowPage("group")
end

function O.SelectAura(index)
    O.selected = index
    local cfg = Sel()
    if cfg then O.group = NS.GroupOf(cfg, Spec()) end
    O.ShowPage("aura")
end

-- T-224: go to a page, a tab of it and a section title or a setting's label, as a search hit does:
-- set the tab, show the page (built if need be), then scroll to the target and flash it.
-- page: "bars" | "icons" | "resources" (a group page of the current group's kind: ResolvePage
-- takes care of it) | "aura" | ...; tab: the tab id or nil; target: a section title or a row
-- label or nil. A target that isn't found just leaves the tab shown. The interactive preview
-- (Preview.lua, through O.PreviewPick) and anything that jumps to a setting use it.
function O.GoTo(page, tab, target)
    if page == "bars" or page == "icons" then
        O.groupTab = tab or O.groupTab
    elseif page == "resources" then
        O.resTab = tab or O.resTab
    elseif page == "castbars" then
        O.castTab = tab or O.castTab
    elseif page == "aura" then
        O.auraTab = tab or O.auraTab
    end
    O.ShowPage(page)
    if not target then return end
    local shown = ResolvePage(page)
    local function Find(list)
        for _, e in ipairs(list) do
            if e.label == target and e.page == shown and (tab == nil or e.tab == tab) then return e end
        end
    end
    local entry = Find(UI.sections) or Find(UI.index)
    if entry then UI.Reveal(entry) end
end

-- T-224: where each piece of the preview leads. Section titles are those of the group pages
-- (BuildDisplayPage, BuildResourceGroupPage). kind: "bars" | "icons" | "resources".
local PICK = {
    bars = { time = { "text", "Font" }, name = { "text", "Font" }, stacks = { "text", "Stacks" },
        border = { "appearance", "Border" }, fill = { "appearance", "Bar texture" }, edge = { "layout", "Group" } },
    icons = { time = { "text", "Font" }, name = { "text", "Font" }, stacks = { "text", "Stacks" },
        border = { "appearance", "Border" }, fill = { "appearance", "Border" }, edge = { "layout", "Group" } },
    resources = { time = { "text", "Font" }, name = { "text", "Name" }, stacks = { "text", "Stack count" },
        border = { "appearance", "Border" }, fill = { "appearance", "Textures" }, edge = { "layout", "Group" } },
}
-- a piece of a preview was clicked: piece = "body" | "time" | "name" | "stacks" | "border" | "fill" | "edge",
-- gid the previewed group, cfg the aura (nil for the group's edge), index its place in NS.BarList(Spec()).
function O.PreviewPick(piece, gid, cfg, index)
    if piece == "body" then
        if cfg and index then
            if O.page == "aura" and O.selected == index then return end    -- already on it
            O.SelectAura(index)
        end
        return
    end
    if not (gid and NS.HasGroup(gid, Spec())) then return end
    local kind = KindOf(gid) or "bars"
    local map = PICK[kind] and PICK[kind][piece]
    if not map then return end
    O.group = gid
    O.editAll = false
    O.GoTo(kind, map[1], map[2])
end

-- T-226: the right-click menu of a preview piece (hit: the piece's frame, gid the previewed group,
-- cfg the aura, index its place in NS.BarList(Spec())). Items that don't fit the aura are left out.
-- hit is the menu's owner: it sets the menu's scale and when it closes (pass an unscaled frame).
function O.PreviewMenu(hit, gid, cfg, index)
    if not (hit and cfg and index and gid and NS.HasGroup(gid, Spec())) then return end
    local kind = KindOf(gid) or "bars"
    local resources = kind == "resources"
    local auraSource = cfg.source == "target" or cfg.source == "player" or cfg.source == "selfdebuff"
    -- an aura-page target: select the aura first, then jump (the page refreshes for it)
    local function ToAura(tab, target)
        O.selected, O.group, O.editAll = index, gid, false
        O.GoTo("aura", tab, target)
    end
    local function ToGroup(tab, target)
        O.group, O.editAll = gid, false
        O.GoTo(kind, tab, target)
    end
    UI.Menu(hit, function(root)
        root:CreateTitle((cfg.label and cfg.label ~= "" and cfg.label) or cfg.name or "Aura")
        if not resources and auraSource then
            root:CreateButton("Pandemic", function() ToAura("stacks", "Pandemic effect") end)
        end
        if not resources then
            root:CreateButton("Proc glow", function() ToGroup("procs", "Proc glow look") end)
            root:CreateButton("Glow when another aura is up", function() ToAura("stacks", "Glow when another aura is up") end)
        end
        root:CreateButton("Stacks of another aura", function() ToAura("stacks", "Stacks of another aura") end)
        root:CreateDivider()
        root:CreateButton("Aura page", function() O.SelectAura(index) end)
        root:CreateButton("Group settings", function() ToGroup("layout", "Group") end)
    end, { cursor = true })
end

-- T-227: an item of the preview dropped before / after another of the same group
function O.PreviewMove(gid, from, target, after)
    if not (gid and from and target and from ~= target) then return end
    local list = NS.BarList(Spec())
    local keep = O.selected and list[O.selected] or nil     -- the aura that stays selected
    NS.MoveBarTo(Spec(), from, target, after == true, gid)
    if keep then
        for i, c in ipairs(NS.BarList(Spec())) do
            if c == keep then O.selected = i break end
        end
    end
    UI.RefreshAll()
end

----------------------------------------------------------------------------
-- The sidebar tree: a row per group, per type under it, per aura.
-- Drag an aura onto another (before / after: it joins that aura's group) or
-- onto a group / type row (end of that group). +/- folds a group.
----------------------------------------------------------------------------

local ROW = { group = 26, type = 18, aura = 24 }
local rows, treeChild = {}, nil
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
    local r = CreateFrame("Button", nil, treeChild)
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
    UI.Tex(r, "HIGHLIGHT", { 1, 1, 1, 0.04 }):SetAllPoints()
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
        GameTooltip:AddLine("Drag to reorder, or onto another group.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return r
end

local function RefreshTree()
    if not treeChild then return end
    local tag = Spec()
    local list = NS.BarList(tag)
    local y = 0
    local entries = TreeEntries()
    for i, e in ipairs(entries) do
        local r = rows[i] or MakeRow(i)
        rows[i] = r
        r.entry = e
        local h = ROW[e.kind]
        r:SetSize(SIDE_W - 22, h)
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
            UI.SetFont(r.text, 10)
            r.text:SetText(e.label:upper())
            r.text:SetTextColor(unpack(C.dim))
        else
            local cfg = list[e.index]
            r.bg:SetVertexColor(unpack(C.side))
            r.icon:Show()
            r.icon:SetPoint("LEFT", r, "LEFT", 34, 0)
            r.icon:SetTexture(cfg.icon or 134400)
            local loaded = cfg.enabled and (not NS.IsCurrentSpec(tag) or NS.Talents.Pass(cfg))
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
    treeChild:SetHeight(math.max(1, y))
end

----------------------------------------------------------------------------
-- Page helpers
----------------------------------------------------------------------------

-- title / subtitle: strings or functions
local function NewPage(id, title, subtitle)
    local p = CreateFrame("Frame", nil, body)
    p:SetAllPoints()
    p:Hide()
    pages[id] = { frame = p, title = title, subtitle = subtitle }
    return p
end

----------------------------------------------------------------------------
-- T-238: the window's scale. O.SetScale(v) clamps to 0.5-2.0 in steps of 0.05 and never above what
-- still fits the screen (the whole window stays on screen: a window bigger than the screen has its
-- title bar and close button out of reach); it saves NS.acct.optScale (the General slider's key, also
-- read by the welcome window), keeps the window's centre where it was (moved back inside the screen)
-- and refreshes the controls. The -/%/+ group in the top bar, the slider and Ctrl + mouse wheel use it.
----------------------------------------------------------------------------
local SCALE_MIN, SCALE_MAX, SCALE_STEP = 0.5, 2.0, 0.05
-- fromBuild: the saved value is only clamped to the range (a screen that fits less shows it smaller
-- for now, without changing what was saved)
function O.SetScale(v, fromBuild)
    v = tonumber(v) or 1
    v = math.max(SCALE_MIN, math.min(SCALE_MAX, math.floor(v * 20 + 0.5) / 20))
    local shown = UI.FitScale(WIN_W, WIN_H, v, 0, 0, SCALE_STEP)
    if not fromBuild then v = shown end
    NS.Set(NS.acct, "optScale", v, "none")
    if not win then return end
    UI.FitWindow(win, v, { w = WIN_W, h = WIN_H, step = SCALE_STEP, keepOnScreen = true })
    if win:IsShown() then UI.RefreshAll() end
end
-- Ctrl + wheel steps the scale by one notch
function O.WheelScale(d)
    O.SetScale((win and win:GetScale() or NS.acct.optScale or 1) + (d > 0 and SCALE_STEP or -SCALE_STEP))
end
-- a scroll area that changes the scale on Ctrl + wheel and scrolls as before on a plain wheel
local function CtrlWheel(sf)
    local old = sf:GetScript("OnMouseWheel")
    sf:SetScript("OnMouseWheel", function(self, d, ...)
        if IsControlKeyDown() then O.WheelScale(d) elseif old then old(self, d, ...) end
    end)
end

local function FormIn(parent, page, tab, top, left, width)
    local sf, content = UI.ScrollBody(parent, width)
    CtrlWheel(sf)
    sf:SetPoint("TOPLEFT", left or 20, -(top or 10))
    sf:SetPoint("BOTTOMRIGHT", -28, 8)
    return UI.Form(content, width, page, tab, sf), content
end

local function RefreshTabs(id)
    local set = tabSets[id]
    if not (set and pages[id] and pages[id].frame:IsShown()) then return end
    -- the aura page shows no tab while no aura is picked
    if id == "aura" and not Sel() then
        for _, holder in pairs(set.holders) do holder:Hide() end
        return
    end
    -- a group page with no group of its kind (a spec without any, say) shows
    -- its empty state instead of tabs: the tabs' rows must not refresh
    if IsGroupPage(id) and KindOf(CurrentGroup()) ~= id then
        for _, holder in pairs(set.holders) do holder:Hide() end
        return
    end
    local cur = O[set.stateKey]
    for tid, holder in pairs(set.holders) do holder:SetShown(tid == cur) end
    for tid, b in pairs(set.tabs) do
        local on = tid == cur
        b.under:SetShown(on)
        b.text:SetTextColor(unpack(on and C.text or C.dim))
    end
end

-- A page with the live preview on top and tabs under it.
-- tabsDef: { { id, label }, ... }; stateKey: the O field holding the tab.
-- topPad: room left above the preview (the "what to edit" bar).
local function TabbedPage(id, title, subtitle, tabsDef, stateKey, topPad)
    local p = NewPage(id, title, subtitle)
    local preview = NS.Preview.New(p)
    -- T-224: a click on a piece of the preview goes to its setting (the panel knows no page)
    preview.onPick = function(piece, cfg, index) O.PreviewPick(piece, preview.gid, cfg, index) end
    -- (the menu's owner is the unscaled preview frame, not the hit piece: the menu takes its owner's
    -- scale, and a piece sits in the content scaled to fit the preview)
    -- T-233: a text dragged in the preview moves the shared Text layout (X / Y; Shift: the anchor)
    -- T-234: the dashed "+" slot opens Add aura with this group picked (the page focuses its search
    -- box when it shows)
    preview.onAdd = function(gid)
        if not (gid and NS.HasGroup(gid, Spec())) then return end
        O.group, O.editAll = gid, false
        O.ShowPage("add")
    end
    preview.onTextMove = function(kind, key, x, y, pos, done) O.PreviewTextMove(kind, key, x, y, pos, done) end
    preview.textSpots = function(kind) return O.TextSpots(kind) end
    preview.onMenu = function(_, cfg, index) O.PreviewMenu(preview.frame, preview.gid, cfg, index) end
    -- T-227: an item dragged to a new place in its group (BarList places); saved at once
    preview.onMove = function(from, target, after) O.PreviewMove(preview.gid, from, target, after) end
    -- T-242: the preview's normal height (it grows for big groups) and Ctrl + wheel over it = the window's scale
    preview.baseH = PREVIEW_H
    preview.onCtrlWheel = function(d) O.WheelScale(d) end
    preview.frame:SetPoint("TOPLEFT", 20, -12 - (topPad or 0))
    preview.frame:SetPoint("TOPRIGHT", -20, -12 - (topPad or 0))
    preview.frame:SetHeight(PREVIEW_H)

    local bar = CreateFrame("Frame", nil, p)
    bar:SetPoint("TOPLEFT", preview.frame, "BOTTOMLEFT", 0, -8)
    bar:SetPoint("TOPRIGHT", preview.frame, "BOTTOMRIGHT", 0, -8)
    bar:SetHeight(28)
    local line = UI.Tex(bar, "ARTWORK", C.line)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)

    local set = { tabs = {}, holders = {}, preview = preview, stateKey = stateKey, bar = bar }
    local x = 0
    for _, t in ipairs(tabsDef) do
        local b = CreateFrame("Button", nil, bar)
        b.text = UI.Text(b, t[2], 13, C.dim, "CENTER")
        b.text:SetPoint("CENTER", 0, 2)
        b:SetSize(b.text:GetStringWidth() + 28, 28)
        b:SetPoint("BOTTOMLEFT", x, 0)
        b.under = UI.Tex(b, "OVERLAY", C.accent)
        b.under:SetPoint("BOTTOMLEFT")
        b.under:SetPoint("BOTTOMRIGHT")
        b.under:SetHeight(2)
        b:SetScript("OnClick", function()
            O[stateKey] = t[1]
            UI.RefreshAll()
        end)
        x = x + b:GetWidth() + 2
        local holder = CreateFrame("Frame", nil, p)
        holder:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", -20, -4)
        holder:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
        set.tabs[t[1]] = b
        set.holders[t[1]] = holder
    end
    tabSets[id] = set
    -- registered before the page's forms: a tab is shown before its settings refresh
    UI.refreshers[#UI.refreshers + 1] = function() RefreshTabs(id) end
    return p, set
end

local function Toggle(get, set) return function(cell) return UI.Toggle(cell, get, set) end end
local function Slider(lo, hi, step, get, set) return function(cell) return UI.Slider(cell, lo, hi, step, get, set, 130) end end
local function Drop(items, get, set, w) return function(cell) return UI.Dropdown(cell, w or 150, items, get, set) end end
local function Swatch(get, set, alpha) return function(cell) return UI.Swatch(cell, get, set, alpha) end end

local LOOKS = function()
    return { { "Action Button Glow", "proc" }, { "Pixel Glow", "pixel" }, { "Autocast shine", "sparkle" },
        { "Pulsing border", "border" }, { "Dotted border (marching)", "dots" }, { "Flash", "flash" } }
end
local LookRows   -- (below) the rows of one look, for the group tabs and an aura's own look

-- An aura's own look for its glow or pandemic effect (kind: "glow" | "pandemic"),
-- or its group's / the default when it has none. Switching it on starts from the global one.
local function OwnLookRows(f, kind, label, enabled)
    local key = kind .. "Look"
    local function Own() local c = Sel(); return c ~= nil and c[key] ~= nil end
    local fallback = "else its group's, or the default"
    f:Row("Own " .. label:lower() .. " look (" .. fallback .. ")", function(cell)
        return UI.Toggle(cell, Own, function(v)
            local c = Sel()
            if not c then return end
            NS.Set(c, key, v and NS.CopyTable(NS.db[key]) or nil, "style")
        end)
    end, enabled, true)
    LookRows(f, function() local c = Sel(); return c and c[key] end, label,
        function() return (not enabled or enabled()) and Own() end)
end

----------------------------------------------------------------------------
-- Group page: Layout / Appearance / Text / Effects
----------------------------------------------------------------------------

local function BarsOnly() return Style().display == "bars" end
local function IconsOnly() return Style().display == "icons" end

----------------------------------------------------------------------------
-- Aura page: General / Load / Stacks & effects / Look
----------------------------------------------------------------------------

local function BuildAuraPage()
    local p, set = TabbedPage("aura",
        function()
            local c = Sel()
            if not c then return "Aura" end
            return Icon(c.icon, 24) .. "  " .. AuraName(c)
        end,
        function()
            local c = Sel()
            if not c then return "" end
            local bits = { SOURCE_TEXT[c.source] or c.source, "in " .. GroupName(NS.GroupOf(c, Spec())) }
            if c.id then bits[#bits + 1] = "entry " .. c.id end
            return table.concat(bits, "  ·  ")
        end,
        { { "general", "General" }, { "load", "Load" }, { "stacks", "Stacks & effects" }, { "look", "Look" } },
        "auraTab")
    local H = set.holders
    local none = UI.Text(p, "Pick an aura in the list on the left.", 13, C.dim, "CENTER")
    none:SetPoint("CENTER")

    local function AuraSource()
        local c = Sel()
        return c ~= nil and (c.source == "target" or c.source == "player" or c.source == "selfdebuff")
    end
    -- a debuff on me has no "show while missing" (the game container's overlay for it
    -- would need a HARMFUL filter on the player: not built)
    local function MissingAllowed()
        local c = Sel()
        return c ~= nil and (c.source == "target" or c.source == "player")
    end

    -- General
    local f = FormIn(H.general, "aura", "general", 6, 20, FORM_W)
    f:Section("Aura")
    f:Row("Enabled", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.enabled end,
            function(v) local c = Sel(); if c then NS.Set(c, "enabled", v, "rebuild") end end)
    end, HasSel)
    f:Row("Group", function(cell)
        return UI.Dropdown(cell, 160, GroupItems, function() local c = Sel(); return c and NS.GroupOf(c, Spec()) end,
            function(v)
                local c = Sel()
                if c and c.group ~= v then
                    NS.Set(c, "group", v, "rebuild")
                    O.group = v
                end
            end)
    end, HasSel)
    f:Row("Custom name", function(cell)
        return UI.Edit(cell, 160, function() local c = Sel(); return c and c.label or "" end, function(v)
            local c = Sel()
            if c and c.label ~= v then NS.Set(c, "label", v, "rebuild") end
        end)
    end, HasSel)
    f:Row("All specs (shared)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and NS.IsShared(c) end,
            function(v) if O.selected then NS.SetShared(O.selected, Spec(), v) end end)
    end, HasSel)
    local function CanFollow()
        local c = Sel()
        return c ~= nil and (c.source == "cooldown" or c.source == "totem" or c.source == "player" or c.source == "target"
            or c.source == "selfdebuff")
    end
    f:Row("Follow the spell's current icon", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and not c.fixedIcon end,
            function(v) local c = Sel(); if c then NS.Set(c, "fixedIcon", (not v) or nil, "rebuild") end end)
    end, CanFollow)
    f:Note(function()
        if not CanFollow() then return "Item bars show the item's own icon." end
        return "When a talent, proc or pet turns the spell into another one, the bar shows the new icon. Off: always the icon picked when it was added."
    end, 26)
    local function InResources()
        local c = Sel()
        return c ~= nil and NS.StyleOf(NS.GroupOf(c, Spec())).display == "resources"
    end
    -- a spell's charges as segments (cfg.charges, made by the welcome window): the game's
    -- own charge number always counts, and what the bar tracks is fixed
    local function Charges()
        local c = Sel()
        return c ~= nil and c.charges == true
    end
    local function SegmentsOK() return InResources() and not Charges() end
    f:Section("Resource bar")
    f:Row("Segments (max stacks)", function(cell)
        return UI.Slider(cell, 1, 20, 1, function() local c = Sel(); return c and NS.MaxStacks(c) or 1 end, function(v)
            local c = Sel()
            if c and c.maxStacks ~= v then
                NS.Set(c, "maxStacks", v, "rebuild")
            end
        end, 130)
    end, SegmentsOK)
    f:Row("Use the game's maximum", function(cell)
        return UI.Button(cell, "Reset", 80, 22, function()
            local c = Sel()
            if c then NS.Edit(c, function(w) w.maxStacks, w.autoMax = nil, nil end, "rebuild") end
        end)
    end, SegmentsOK)
    f:Note(function()
        if not InResources() then return "" end
        local c = Sel()
        if c and c.charges then return "One segment per charge. The number comes from the game." end
        if c and c.maxStacks then return "Set by hand. Each segment fills at one more stack." end
        if c and c.maxRule then
            return "The addon sets this number, because the game's own is too high or too low. The slider changes it."
        end
        if c and c.autoMax then return ("The game says this aura stacks to %d."):format(c.autoMax) end
        return "The game doesn't report a stack maximum for this aura: it shows as one segment, full while it's up. Set the segments to its stack cap."
    end, 30)
    f:Section("Source")
    f:Row("Tracks", function(cell)
        return UI.Dropdown(cell, 220, function()
            local c = Sel()
            local out = {}
            for _, k in ipairs(NS.SOURCES) do
                local fits = k ~= "item" or (c and (c.itemID or c.slot))
                if fits then out[#out + 1] = { SOURCE_TEXT[k], k } end
            end
            return out
        end, function() local c = Sel(); return c and c.source end,
            function(v)
                local c = Sel()
                if c then
                    -- a debuff on me comes from anyone: "Only mine" off; back to a buff/debuff of mine: on
                    NS.Edit(c, function(w)
                        if v == "selfdebuff" and w.source ~= "selfdebuff" then w.mineOnly = false end
                        if w.source == "selfdebuff" and v ~= "selfdebuff" then w.mineOnly = true end
                        w.source = v
                    end, "rebuild")
                    UI.RefreshAll()
                end
            end)
    end, function() return HasSel() and not Charges() end, true)
    f:Row("Spell IDs to look for", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            return c and table.concat(c.spellIDs or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            local ids = ParseIDs(v)
            if c and #ids > 0 and table.concat(ids, ",") ~= table.concat(c.spellIDs or {}, ",") then
                NS.Set(c, "spellIDs", ids, "rebuild")
            end
        end)
    end, AuraSource)
    f:Row("Only mine", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.mineOnly end,
            function(v) local c = Sel(); if c then NS.Set(c, "mineOnly", v, "rebuild") end end)
    end, AuraSource)
    -- whether the game lets addons see this debuff in combat (Auras.VisibleInCombat: nil = unknown)
    f:Note(function()
        local c = Sel()
        if not (c and c.source == "selfdebuff") then return "" end
        local id = c.spellIDs and c.spellIDs[1] or c.spellID
        local vis = id and NS.Auras and NS.Auras.VisibleInCombat and NS.Auras.VisibleInCombat(id)
        if vis == true then return "Shows in combat." end
        if vis == false then
            return "The game hides this debuff from addons in combat: it shows out of combat only. Use 'Debuffs on me by kind' (a group's Layout page) for boss or dispellable debuffs."
            -- (the bar is looked up out of combat: Bars.lua sends only never-hidden debuffs to the container)
        end
        return ""
    end, 40)
    f:Row("Spell ID(s) cast", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            if not c then return "" end
            local ids = { NS.Cooldowns.SpellOf(c) }
            for _, id in ipairs(c.cdIDs or {}) do ids[#ids + 1] = id end
            return table.concat(ids, ", ")
        end, function(v)
            local c = Sel()
            local ids = ParseIDs(v)
            if not (c and ids[1]) then return end
            local extra = {}
            for i = 2, #ids do extra[#extra + 1] = ids[i] end
            local before = tostring(NS.Cooldowns.SpellOf(c)) .. "|" .. table.concat(c.cdIDs or {}, ",")
            local changed = before ~= tostring(ids[1]) .. "|" .. table.concat(extra, ",")
            NS.Edit(c, function(w)
                w.castID = ids[1]
                w.cdIDs = #extra > 0 and extra or nil
            end, changed and "rebuild" or "none")
        end)
    end, function() local c = Sel(); return c ~= nil and not c.charges and (c.source == "cooldown" or c.source == "totem") end)
    f:Row("Item ID", function(cell)
        return UI.Edit(cell, 120, function()
            local c = Sel()
            return c and c.itemID and tostring(c.itemID) or ""
        end, function(v)
            local c = Sel()
            local id = tonumber((v or ""):match("%d+"))
            if c and id and id ~= c.itemID then
                local e = NS.Catalog.FromItem(id)
                NS.Edit(c, function(w)
                    w.itemID = id
                    if e then w.icon = e.icon; if (w.label or "") == "" then w.name = e.name end end
                end, "rebuild")
            end
        end, true)
    end, function() local c = Sel(); return c ~= nil and c.source == "item" and not c.slot end)
    f:Row("Follow equipment slot", function(cell)
        return UI.Dropdown(cell, 150, function()
            return { { "No (a bag item)", 0 }, { "Trinket 1", 13 }, { "Trinket 2", 14 } }
        end, function() local c = Sel(); return c and c.slot or 0 end, function(v)
            local c = Sel()
            if not c then return end
            NS.Edit(c, function(w)
                w.slot = (v ~= 0) and v or nil
                if w.slot then w.name = NS.Items.SLOTS[w.slot] end
            end, "rebuild")
        end)
    end, function() local c = Sel(); return c ~= nil and c.source == "item" end)
    f:Row("Summon length (s, 0 = learn it)", function(cell)
        return UI.Edit(cell, 80, function()
            local c = Sel()
            return c and c.totemDur and tostring(c.totemDur) or "0"
        end, function(v)
            local c = Sel()
            if not c then return end
            local n = tonumber(v)
            NS.Set(c, "totemDur", (n and n > 0) and n or nil, "none")
        end)
    end, function() local c = Sel(); return c ~= nil and c.source == "totem" end)
    f:Section("Copy")
    f:Row("Copy this aura to", function(cell)
        return UI.MenuButton(cell, 170, "Pick a spec...", function(root)
            local c = Sel()
            if not c then return end
            if NS.IsShared(c) then root:CreateTitle("Shared by all specs already") return end
            local others = {}
            for _, s in ipairs(NS.SpecList()) do
                if s.tag ~= Spec() then others[#others + 1] = s end
            end
            for _, s in ipairs(others) do
                root:CreateButton(s.name, function()
                    if not NS.CopyBarTo(c, Spec(), s.tag) then NS.Print(s.name .. " already has this aura") end
                end)
            end
            root:CreateButton("All other specs", function()
                for _, s in ipairs(others) do NS.CopyBarTo(c, Spec(), s.tag) end
            end)
        end)
    end, HasSel)
    f:Finish()

    -- Load
    f = FormIn(H.load, "aura", "load", 6, 20, FORM_W)
    f:Section("Talent condition")
    f:Note(function()
        local c = Sel()
        if not c then return "" end
        if not c.talent then return "Loads always (no talent condition)." end
        local name = c.talentName or NS.Catalog.SpellName(c.talent) or ("spell " .. c.talent)
        local state = ""
        if NS.IsCurrentSpec(Spec()) then
            state = NS.Talents.Has(c.talent) and "  |cff55ff55taken now: shown|r" or "  |cffff5555not taken now: hidden|r"
        end
        return ("Loads only with |cffffd100%s|r%s"):format(name, state)
    end)
    f:Row("Only with talent", function(cell)
        return UI.MenuButton(cell, 220, function()
            local c = Sel()
            if not (c and c.talent) then return "No condition" end
            return c.talentName or NS.Catalog.SpellName(c.talent) or tostring(c.talent)
        end, function(root)
            local c = Sel()
            if not c then return end
            root:CreateButton("|cffff8080No condition (always load)|r", function()
                NS.Edit(c, function(w) w.talent, w.talentName = nil, nil end, "rebuild")
                UI.RefreshAll()
            end)
            if not NS.IsCurrentSpec(Spec()) then
                root:CreateTitle("Switch to this spec in game to list its talents,")
                root:CreateTitle("or type the talent's spell ID.")
                return
            end
            local talents = NS.Talents.List()
            if #talents == 0 then root:CreateTitle("No talents found") end
            for _, t in ipairs(talents) do
                root:CreateButton(Icon(t.icon) .. " " .. t.name .. (t.taken and " |cff55ff55(taken)|r" or ""), function()
                    NS.Edit(c, function(w) w.talent, w.talentName = t.spellID, t.name end, "rebuild")
                    UI.RefreshAll()
                end)
            end
        end)
    end, HasSel, true)
    f:Row("Talent spell ID", function(cell)
        return UI.Edit(cell, 120, function()
            local c = Sel()
            return c and c.talent and tostring(c.talent) or ""
        end, function(v)
            local c = Sel()
            if not c then return end
            local id = tonumber((v or ""):match("%d+"))
            if id ~= c.talent then
                NS.Edit(c, function(w)
                    w.talent = id
                    w.talentName = id and NS.Catalog.SpellName(id) or nil
                end, "rebuild")
            end
        end)
    end, HasSel)

    -- greyed out while a condition isn't met (Bars.lua D.GREY_IF)
    f:Section("Grey out the icon when")
    local function Greyable() local c = Sel(); return c ~= nil and not c.charges and NS.Display.CanGrey(c) end
    f:Note(function()
        local c = Sel()
        if not c then return "" end
        if c.charges then return "A charges bar is segments, not an icon: nothing to grey out." end
        if not NS.Display.CanGrey(c) then
            return "Only for cooldowns, items and summons: the game draws buff and debuff icons itself, and addon code can't change them in combat."
        end
        return "The icon turns grey while any ticked condition is true."
    end)
    for _, g in ipairs(NS.Display.GREY_IF) do
        local key = g[1]
        f:Row(g[2], function(cell)
            return UI.Toggle(cell, function()
                local c = Sel()
                return c ~= nil and c.greyIf ~= nil and c.greyIf[key] == true
            end, function(v)
                local c = Sel()
                if not c then return end
                NS.Edit(c, function(w)
                    w.greyIf = w.greyIf or {}
                    w.greyIf[key] = v or nil
                    if next(w.greyIf) == nil then w.greyIf = nil end
                end, "none")
                NS.Display.CheckConditions()
            end)
        end, Greyable)
    end
    f:Finish()

    -- Stacks & effects
    f = FormIn(H.stacks, "aura", "stacks", 6, 20, FORM_W)
    -- (T-176) One switch for a debuff on the target: greyed while it is missing, full colour
    -- with a timer and a glow while it is up. It sets the two settings below (showMissing and
    -- glowAura, the bar's own spell IDs on "My target") and marks that it did: cfg.greyGlow.
    -- The switch reads ON only while the marker is set AND both settings are still as it set
    -- them (showMissing on, glowAura on the target with the bar's own IDs). Change either by
    -- hand and it reads off; turning it ON again sets them again. Turning it OFF clears the
    -- marker, showMissing (only if the marker was set) and the glowAura only if it is still
    -- the one the switch made (the bar's own IDs on the target): a glow set up by hand for
    -- other IDs, or another unit, stays. An existing glowAura's other fields are kept.
    local function SameIds(a, b)
        if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
        for i = 1, #a do if a[i] ~= b[i] then return false end end
        return true
    end
    local function OwnGlow(c)
        local g = c and c.glowAura
        return g ~= nil and g.unit == "target" and SameIds(g.ids, c.spellIDs)
    end
    local function GreyGlowOn()
        local c = Sel()
        return c ~= nil and c.greyGlow == true and c.showMissing == true and OwnGlow(c)
    end
    local function GreyGlowAllowed()
        local c = Sel()
        return c ~= nil and c.source == "target" and type(c.spellIDs) == "table" and #c.spellIDs > 0
    end
    f:Section("Debuff on my target")
    f:Row("Grey while missing, glow while up", function(cell)
        return UI.Toggle(cell, GreyGlowOn, function(v)
            local c = Sel()
            if not (c and GreyGlowAllowed()) then return end
            NS.Edit(c, function(w)
                if v then
                    local ids = {}
                    for i, id in ipairs(w.spellIDs) do ids[i] = id end
                    local g = w.glowAura or {}
                    g.ids, g.unit = ids, "target"
                    w.glowAura = g
                    w.showMissing = true
                    w.greyGlow = true
                else
                    if w.greyGlow == true then
                        w.showMissing = nil
                        if OwnGlow(w) then w.glowAura = nil end
                    end
                    w.greyGlow = nil
                end
            end, "rebuild")
            UI.RefreshAll()
        end)
    end, GreyGlowAllowed)
    f:Note(function()
        if not GreyGlowAllowed() then return "For a bar that tracks a debuff on your target." end
        return "Greyed out while your debuff is missing from your target; full colour with a timer and a glow while it is up."
    end, 34)
    f:Section("While missing")
    f:Row("Show while missing (greyed)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.showMissing end,
            function(v) local c = Sel(); if c then NS.Set(c, "showMissing", v or nil, "rebuild") end end)
    end, MissingAllowed)
    -- T-261: the selected aura's group shows icons (the gold swipe's pandemic is for icons only;
    -- rows are checked on every refresh, so they follow a change of the group's display)
    local function InIconGroup()
        local c = Sel()
        return c ~= nil and NS.StyleOf(NS.GroupOf(c, Spec())).display == "icons"
    end
    f:Row("Pandemic effect", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.pandemic end,
            function(v) local c = Sel(); if c then NS.Set(c, "pandemic", v, "style") end end)
    end, AuraSource)
    -- the same own-look picker serves a cooldown icon whose debuff swipe plays the pandemic (T-189)
    OwnLookRows(f, "pandemic", "Pandemic", function()
        local c = Sel()
        if c == nil then return false end
        if AuraSource() then return c.pandemic == true end
        return c.buffSwipe ~= nil and c.buffSwipe.unit == "target" and c.buffSwipe.pandemic == true and InIconGroup()
    end)

    f:Section("Stacks of another aura")
    f:Row("Stacking aura", function(cell)
        return UI.MenuButton(cell, 220, function()
            local c = Sel()
            if not (c and c.stackAura) then return "None" end
            local id = c.stackAura.ids and c.stackAura.ids[1]
            return (id and NS.Catalog.SpellName(id)) or "spell IDs set"
        end, function(root)
            local c = Sel()
            if not c then return end
            root:CreateButton("|cffff8080None|r", function()
                NS.Set(c, "stackAura", nil, "rebuild")
                UI.RefreshAll()
            end)
            local lists = NS.Catalog.Lists()
            for _, key in ipairs({ "buffs", "bars" }) do
                for _, e in ipairs(lists[key] or {}) do
                    root:CreateButton(Icon(e.icon) .. " " .. e.name, function()
                        local ids = {}
                        for i, id in ipairs(e.spellIDs or { e.spellID }) do ids[i] = id end
                        NS.Set(c, "stackAura", { ids = ids, unit = e.harmful and "target" or "player" }, "rebuild")
                        UI.RefreshAll()
                    end)
                end
            end
        end)
    end, HasSel, true)
    f:Row("Its spell IDs", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            return c and c.stackAura and table.concat(c.stackAura.ids or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            if not c then return end
            local ids = ParseIDs(v)
            local before = c.stackAura and table.concat(c.stackAura.ids or {}, ",") or ""
            NS.Set(c, "stackAura", (#ids > 0) and { ids = ids, unit = c.stackAura and c.stackAura.unit or "player" } or nil,
                before ~= table.concat(ids, ",") and "rebuild" or "none")
        end)
    end, HasSel)
    f:Row("It is on", function(cell)
        return UI.Dropdown(cell, 150, function() return { { "Me (a buff)", "player" }, { "My target", "target" } } end,
            function() local c = Sel(); return c and c.stackAura and c.stackAura.unit or "player" end,
            function(v)
                local c = Sel()
                if c and c.stackAura and c.stackAura.unit ~= v then
                    NS.Set(c.stackAura, "unit", v, "rebuild")
                end
            end)
    end, function() local c = Sel(); return c ~= nil and c.stackAura ~= nil end)
    f:Row("Big stack number (icons)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.bigStacks end,
            function(v) local c = Sel(); if c then NS.Set(c, "bigStacks", v or nil, "style") end end)
    end, function()
        local c = Sel()
        return c ~= nil and NS.StyleOf(NS.GroupOf(c, Spec())).display == "icons"
    end)

    -- the gold buff-up swipe on a cooldown icon (cfg.buffSwipe = { ids = {...} }, nil = off)
    local function SwipeAllowed()
        local c = Sel()
        return c ~= nil and c.source == "cooldown"
    end
    local function SwipeOn()
        local c = Sel()
        return SwipeAllowed() and c.buffSwipe ~= nil
    end
    local function SwipeIDsFor(c)
        local ids = {}
        if type(c.id) == "number" then ids = NS.Catalog.LinkedAuraIDs(c.id) end
        if #ids == 0 and c.spellID then ids = NS.Catalog.LinkedAuraIDs(c.spellID) end
        if #ids == 0 then
            for i, v in ipairs(c.spellIDs or {}) do ids[i] = v end
        end
        return ids
    end
    -- the spell puts a debuff of mine on the target: { ids, cooldown } or nil
    local function DebuffInfo(c)
        if not c or c.source ~= "cooldown" then return nil end
        local d = NS.Catalog.DebuffOf(c)
        return d and type(d.ids) == "table" and #d.ids > 0 and d or nil
    end
    local function OnTarget()
        local c = Sel()
        return c ~= nil and c.buffSwipe ~= nil and c.buffSwipe.unit == "target"
    end
    f:Section("Gold swipe while its buff is up")
    f:Row("Gold swipe while its buff is up", function(cell)
        return UI.Toggle(cell, function() return SwipeOn() end, function(v)
            local c = Sel()
            if not (c and c.source == "cooldown") then return end
            if v then
                if not c.buffSwipe then
                    local d = DebuffInfo(c)
                    if d then
                        NS.Set(c, "buffSwipe", { ids = d.ids, unit = "target", grey = (d.cooldown == false) or nil }, "rebuild")
                    else
                        NS.Set(c, "buffSwipe", { ids = SwipeIDsFor(c) }, "rebuild")
                    end
                else
                    NS.Edit(c, function() end, "rebuild")      -- (already on: the redraw the old code did)
                end
            else
                -- off for good: the bar keeps debuffChecked, so no conversion brings it back
                NS.Set(c, "buffSwipe", nil, "rebuild")
            end
            UI.RefreshAll()
        end)
    end, SwipeAllowed)
    -- the swipe's own settings are changed in place (ids, unit, grey, auto, replace, showTime all stay)
    local function SetSwipeField(key, v)
        local c = Sel()
        if not (c and c.buffSwipe) then return end
        NS.Set(c.buffSwipe, key, v, "rebuild")
        UI.RefreshAll()
    end
    local function Replacing()
        local c = Sel()
        return c ~= nil and c.buffSwipe ~= nil and c.buffSwipe.replace == true
    end
    f:Row("Show the debuff's time", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.buffSwipe and c.buffSwipe.showTime ~= false end,
            function(v) SetSwipeField("showTime", (not v) and false or nil) end)
    end, function() return SwipeOn() and OnTarget() end)
    f:Note(function() return "The debuff's remaining time on the icon while it is up." end, 20)
    -- opt-in: bs.pandemic = true (Container.lua plays the Pandemic tab's look); nil = off
    -- T-261: icons only: the row and its note are hidden (the saved bs.pandemic stays) for a bar group
    local _, pandCell = f:Row("Show the refresh window (pandemic)", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.buffSwipe and c.buffSwipe.pandemic == true end,
            function(v) SetSwipeField("pandemic", v or nil) end)
    end, function() return SwipeOn() and OnTarget() end)
    f:Note(function()
        if not InIconGroup() then return "" end
        return "Plays your pandemic look during the last part of the debuff, when recasting adds the remaining time. The look is the one set on the Pandemic tab; \"Own pandemic look\" under While missing changes it for this icon only."
    end, 44)
    UI.refreshers[#UI.refreshers + 1] = function()
        if pandCell:GetParent():IsVisible() then pandCell:SetShown(InIconGroup()) end
    end
    f:Row("Replace the spell's cooldown with the debuff", function(cell)
        return UI.Toggle(cell, function() return Replacing() end, function(v) SetSwipeField("replace", v or nil) end)
    end, function()
        if not (SwipeOn() and OnTarget()) then return false end
        if Replacing() then return true end
        local d = DebuffInfo(Sel())
        return d ~= nil and d.cooldown ~= false     -- only a spell with a real cooldown
    end)
    f:Note(function() return "On: the icon shows only your debuff (grey while missing). Off: gold while the debuff is up, then the spell's cooldown." end, 34)
    -- replace implies grey (Bars.lua staticGrey): shown on and locked while replacing
    f:Row("Grey while the debuff is missing", function(cell)
        return UI.Toggle(cell, function()
            local c = Sel()
            return c ~= nil and c.buffSwipe ~= nil and (c.buffSwipe.grey == true or c.buffSwipe.replace == true)
        end, function(v) SetSwipeField("grey", v or nil) end)
    end, function() return SwipeOn() and OnTarget() and not Replacing() end)
    f:Row("Its spell IDs", function(cell)
        return UI.Edit(cell, 160, function()
            local c = Sel()
            return c and c.buffSwipe and table.concat(c.buffSwipe.ids or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            if not (c and c.buffSwipe) then return end
            local ids = ParseIDs(v)
            if #ids == 0 then ids = SwipeIDsFor(c) end
            if table.concat(ids, ",") ~= table.concat(c.buffSwipe.ids or {}, ",") then
                NS.Set(c.buffSwipe, "ids", ids, "rebuild")
            end
        end)
    end, SwipeOn)
    f:Note(function()
        if not SwipeAllowed() then return "For a spell cooldown icon." end
        local c = Sel()
        if OnTarget() or (c and c.buffSwipe == nil and DebuffInfo(c)) then
            return "Gold swipe while my debuff is on the target: pale gold swipe and a gold border (the Cooldown Manager's colour) over a full-colour icon while your debuff is on your target; the normal cooldown look comes back when it ends. Grey while missing keeps the icon grey otherwise."
        end
        return "Pale gold swipe and a gold border while the spell's buff is on you (the Cooldown Manager's colour); the normal cooldown swipe comes back when it ends."
    end, 58)

    -- a glow while another aura is up
    local function Glow() local c = Sel(); return c and c.glowAura end
    local function GlowAllowed()
        local c = Sel()
        return c ~= nil and (not AuraSource() or c.showMissing == true)
    end
    local function SetGlow(fields, hint)
        local c = Sel()
        if not c then return end
        NS.Edit(c, function(w)
            w.glowAura = w.glowAura or { ids = {}, unit = "player" }
            for k, v in pairs(fields) do w.glowAura[k] = v end
        end, hint or "rebuild")
    end
    f:Section("Glow when another aura is up")
    f:Row("Glow while this aura is up", function(cell)
        return UI.MenuButton(cell, 220, function()
            local g = Glow()
            if not (g and g.ids and g.ids[1]) then return "None" end
            return NS.Catalog.SpellName(g.ids[1]) or "spell IDs set"
        end, function(root)
            local c = Sel()
            if not c then return end
            root:CreateButton("|cffff8080None|r", function()
                NS.Set(c, "glowAura", nil, "rebuild")
                UI.RefreshAll()
            end)
            local lists = NS.Catalog.Lists()
            for _, key in ipairs({ "buffs", "bars" }) do
                for _, e in ipairs(lists[key] or {}) do
                    root:CreateButton(Icon(e.icon) .. " " .. e.name, function()
                        local ids = {}
                        for i, id in ipairs(e.spellIDs or { e.spellID }) do ids[i] = id end
                        SetGlow({ ids = ids, unit = e.harmful and "target" or "player" })
                        UI.RefreshAll()
                    end)
                end
            end
        end)
    end, GlowAllowed, true)
    local function GlowOn() return GlowAllowed() and Glow() ~= nil end
    f:Row("Its spell IDs ", function(cell)
        return UI.Edit(cell, 160, function()
            local g = Glow()
            return g and table.concat(g.ids or {}, ", ") or ""
        end, function(v)
            local c = Sel()
            if not c then return end
            local ids = ParseIDs(v)
            local before = c.glowAura and table.concat(c.glowAura.ids or {}, ",") or ""
            local hint = before ~= table.concat(ids, ",") and "rebuild" or "none"
            if #ids == 0 then NS.Set(c, "glowAura", nil, hint) else SetGlow({ ids = ids }, hint) end
        end)
    end, GlowAllowed)
    f:Row("It is on ", function(cell)
        return UI.Dropdown(cell, 150, function() return { { "Me (a buff)", "player" }, { "My target", "target" } } end,
            function() local g = Glow(); return g and g.unit or "player" end,
            function(v) SetGlow({ unit = v }) end)
    end, GlowOn)
    -- glowAura.swapOnly: only while the game shows another spell in this one's place
    -- (cooldown auras only). SetGlow merges fields, so a new trigger, other spell IDs
    -- or "It is on" keep it; "None" / empty IDs drop the whole glowAura with it.
    local function SwapGlowOn()
        local c = Sel()
        return GlowOn() and c ~= nil and c.source == "cooldown"
    end
    f:Row("Only while the spell is swapped", function(cell)
        return UI.Toggle(cell, function() local g = Glow(); return g ~= nil and g.swapOnly == true end,
            function(v)
                local c = Sel()
                if not (c and c.glowAura) then return end
                NS.Set(c.glowAura, "swapOnly", v and true or nil, "rebuild")
            end)
    end, SwapGlowOn)
    f:Note(function()
        local c = Sel()
        if c and c.source ~= "cooldown" then
            return "Only for cooldown auras: a buff or debuff has no swapped spell."
        end
        return "The glow shows only while a talent or buff has turned this spell into another one (Summon Darkglare into Malefic Grasp, for example). While the normal spell shows, the trigger does nothing."
    end, 34)
    OwnLookRows(f, "glow", "Glow", GlowOn)
    f:Row("The group's glow look", function(cell)
        return UI.Button(cell, "Open Procs tab", 130, 22, function()
            local c = Sel()
            if c then O.group = NS.GroupOf(c, Spec()) end
            O.editAll = false
            O.groupTab = "procs"
            O.ShowPage("group")
        end)
    end)
    f:Note(function()
        return "A buff or debuff drawn by Blizzard's container can glow once \"Show while missing\" gives it a fixed place."
    end, 26)
    f:Finish()

    -- Look
    f = FormIn(H.look, "aura", "look", 6, 20, FORM_W)
    f:Section("Colour")
    f:Row("Own bar color", function(cell)
        return UI.Toggle(cell, function() local c = Sel(); return c and c.customColor end,
            function(v) local c = Sel(); if c then NS.Set(c, "customColor", v, "style") end end)
    end, HasSel)
    f:Row("Color", function(cell)
        return UI.Swatch(cell, function() local c = Sel(); return c and c.color or { 1, 1, 1, 1 } end,
            function(v) local c = Sel(); if c then NS.Set(c, "color", v, "style") end end, false)
    end, function() local c = Sel(); return c ~= nil and c.customColor end)
    f:Note(function() return "Size, textures, fonts and effects are set for the whole group: click the group in the list." end)
    f:Finish()

    -- T-226: the preview shows this aura alone; the corner button switches to the whole group
    -- and back (a session choice, never saved)
    set.preview.onToggle = function()
        O.auraWithGroup = not O.auraWithGroup
        UI.RefreshAll()
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsShown() then return end
        local c = Sel()
        none:SetShown(c == nil)
        set.preview.frame:SetShown(c ~= nil)
        set.bar:SetShown(c ~= nil)
        if not c then
            for _, h in pairs(set.holders) do h:Hide() end
            return
        end
        set.preview:Show(NS.GroupOf(c, Spec()), Spec(), c, nil, not O.auraWithGroup)
    end
end

----------------------------------------------------------------------------
-- Add aura, Profiles, General
----------------------------------------------------------------------------

local function BuildAddPage()
    local p = NewPage("add", "Add an aura", "Type a few letters to find it in your Cooldown Manager. It goes into the group picked below.")
    local f, content = FormIn(p, "add", nil, 10, 20, FORM_W)
    -- stay: Shift-click / Shift-Enter adds and stays here to add more
    local function AddEntry(e, kind, stay, opts)
        if NS.HasBar(e, Spec()) then NS.Print(e.name .. " is already added") return end
        NS.AddBar(e, kind, CurrentGroup(), Spec(), opts)
        if stay then
            NS.Print("added " .. e.name)
            UI.RefreshAll()
        else
            O.SelectAura(#NS.BarList(Spec()))
        end
    end

    ------------------------------------------------------------------------
    -- The finder: a big search box, the matches under it
    ------------------------------------------------------------------------
    f:Section("Where")
    f:Row("Into group", Drop(GroupItems, CurrentGroup, function(v) O.group = v end, 200))
    f:Section("Find an aura")
    local ROWS, RH = 9, 30
    local HL = "4fc2f7"   -- the accent colour, for matched letters
    local finder = CreateFrame("Frame", nil, content)
    finder:SetPoint("TOPLEFT", 0, f.y)
    finder:SetSize(FORM_W, 34 + 6 + ROWS * RH + 20)
    f.y = f.y - finder:GetHeight() - 4

    local box = UI.Field(finder, FORM_W, 34)
    box:SetPoint("TOPLEFT")
    box.outline(C.accent)
    UI.SetFont(box.eb, 15)
    box.eb:SetPoint("TOPLEFT", 30, 0)
    box.eb:SetScript("OnEditFocusLost", function() box.outline(C.accent) end)
    local glass = box:CreateTexture(nil, "OVERLAY")
    glass:SetAtlas("common-search-magnifyingglass")
    glass:SetSize(14, 14)
    glass:SetPoint("LEFT", 9, 0)
    glass:SetVertexColor(unpack(C.accent))
    local hint = UI.Text(box, "Search the Cooldown Manager: name or spell ID (\"swp\" finds Shadow Word: Pain)", 13, C.dim)
    hint:SetPoint("LEFT", 30, 0)
    hint:SetPoint("RIGHT", -8, 0)

    local list = CreateFrame("Frame", nil, finder)
    list:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -6)
    list:SetSize(FORM_W, ROWS * RH)
    UI.Tex(list, "BACKGROUND", C.card):SetAllPoints()
    list:EnableMouseWheel(true)
    local footer = UI.Text(finder, "", 11, C.dim)
    footer:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 4, -5)
    footer:SetPoint("RIGHT", finder, "RIGHT", -4, 0)

    local results, why, offset, cursor = {}, nil, 0, 1
    local rows = {}
    local Paint
    local function Pick(i, stay)
        local r = results[i]
        if not r or r.added then return end
        AddEntry(r.entry, r.kind.key, stay)
    end
    for i = 1, ROWS do
        local b = CreateFrame("Button", nil, list)
        b:SetSize(FORM_W, RH)
        b:SetPoint("TOPLEFT", 0, -(i - 1) * RH)
        b.sel = UI.Tex(b, "BORDER", C.accentSoft)
        b.sel:SetAllPoints()
        b.sel:Hide()
        UI.Tex(b, "HIGHLIGHT", C.accentSoft):SetAllPoints()
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(RH - 8, RH - 8)
        b.icon:SetPoint("LEFT", 8, 0)
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.name = UI.Text(b, "", 13, C.text)
        b.name:SetPoint("LEFT", b.icon, "RIGHT", 8, 0)
        b.tag = UI.Text(b, "", 11, C.dim, "RIGHT")
        b.tag:SetPoint("RIGHT", -10, 0)
        b.name:SetPoint("RIGHT", b.tag, "LEFT", -8, 0)
        b:RegisterForClicks("LeftButtonUp")
        b:SetScript("OnClick", function(self) Pick(offset + i, IsShiftKeyDown()) end)
        b:SetScript("OnEnter", function(self)
            local r = results[offset + i]
            if not r then return end
            cursor = offset + i
            Paint()
            local id = r.entry.spellID
            if id then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                pcall(GameTooltip.SetSpellByID, GameTooltip, id)
                GameTooltip:AddLine(r.added and "Already added" or "Click: add  ·  Shift-click: add and keep searching", 0.31, 0.76, 0.97)
                GameTooltip:Show()
            end
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rows[i] = b
    end

    local function KindTag(r)
        if r.added then return "|cff808080added|r" end
        local t = r.kind.title
        if r.kind.cooldown then return "|cff80c0ff" .. t .. "|r" end
        if r.entry.harmful then return t .. "  |cffff8080debuff|r" end
        return t
    end
    Paint = function()
        for i, b in ipairs(rows) do
            local r = results[offset + i]
            b:SetShown(r ~= nil)
            if r then
                local e = r.entry
                b.icon:SetTexture(e.icon or 134400)
                b.icon:SetDesaturated(r.added)
                b.name:SetText(NS.Catalog.Highlight(e.name or "?", r.pos, HL))
                b.name:SetTextColor(unpack(r.added and C.dim or C.text))
                b.tag:SetText(KindTag(r))
                b.sel:SetShown(offset + i == cursor and not r.added)
            end
        end
        local q = box.eb:GetText()
        if why then
            footer:SetText("Can't read the Cooldown Manager right now (" .. why .. ").")
        elseif #results == 0 then
            local id = q:match("^%s*(%d+)%s*$")
            footer:SetText(id and ("Nothing in your Cooldown Manager with that ID: add spell " .. id .. " directly with \"By spell ID\" below.")
                or "No match. Is it in your Cooldown Manager (Tracked Bars / Buffs, Essential, Utility)? If not, add it there or by spell ID below.")
        else
            footer:SetText(("%d found  ·  Up/Down to choose, Enter to add, Shift-Enter to add and stay  ·  wheel to scroll"):format(#results))
        end
    end
    local function Search()
        local q = box.eb:GetText()
        hint:SetShown(q == "")
        results, why = NS.Catalog.Search(q, function(e) return NS.HasBar(e, Spec()) end)
        offset, cursor = 0, 1
        Paint()
    end
    local function Move(d)
        if #results == 0 then return end
        cursor = math.max(1, math.min(#results, cursor + d))
        if cursor <= offset then offset = cursor - 1
        elseif cursor > offset + ROWS then offset = cursor - ROWS end
        Paint()
    end
    list:SetScript("OnMouseWheel", function(_, d)
        offset = math.max(0, math.min(math.max(0, #results - ROWS), offset - d * 3))
        Paint()
    end)
    box.eb:SetScript("OnTextChanged", Search)
    box.eb:SetScript("OnEnterPressed", function() Pick(cursor, IsShiftKeyDown()) end)
    box.eb:SetScript("OnEscapePressed", function(e)
        if e:GetText() ~= "" then e:SetText("") else e:ClearFocus() end
    end)
    box.eb:SetScript("OnKeyDown", function(_, key)
        if key == "UP" then Move(-1) elseif key == "DOWN" then Move(1)
        elseif key == "PAGEUP" then Move(-ROWS) elseif key == "PAGEDOWN" then Move(ROWS) end
    end)
    box.eb:SetScript("OnTabPressed", function() Move(IsShiftKeyDown() and -1 or 1) end)
    -- fresh results (added state, a changed Manager) whenever the page redraws
    UI.refreshers[#UI.refreshers + 1] = function()
        if not finder:IsVisible() then return end
        local keep = cursor
        local q = box.eb:GetText()
        hint:SetShown(q == "")
        results, why = NS.Catalog.Search(q, function(e) return NS.HasBar(e, Spec()) end)
        cursor = math.min(keep, math.max(1, #results))
        offset = math.min(offset, math.max(0, #results - ROWS))
        Paint()
    end
    -- the box takes the keyboard when the page opens: just start typing
    p:HookScript("OnShow", function()
        C_Timer.After(0, function() if p:IsVisible() then box.eb:SetFocus() end end)
    end)

    -- a Cooldown Manager list as a new icon group, in the Manager's order:
    -- what the Manager has under that heading for your talents now (whether
    -- or not it's turned on), and you tick which ones
    f:Section("Cooldown Manager lists as icon groups")
    local cdmMsg = ""
    -- The default layout (where each group goes, how Utility is sized) lives
    -- in UI/Layouts.lua, shared with the welcome window; this page keeps its
    -- messages and the selection.
    local function Entries(key) return NS.Layouts.Entries(key) end
    local function MakeGroup(key, name, chosen)
        local gid, added = NS.Layouts.Make(key, name, chosen, Spec())
        if not gid then return end
        cdmMsg = ("|cff55ff55New %s group \"%s\": %d added.|r"):format(key == "bars" and "bar" or "icon", name, added)
        O.SelectGroup(gid)
        UI.RefreshAll()
        return added
    end
    -- the checklist: everything not tracked yet starts ticked
    local function OpenPicker(owner, key, name)
        local list, from = Entries(key)
        local why = from
        if not list then
            cdmMsg = "|cffff8080Can't read the Cooldown Manager right now (" .. (why or "?") .. ").|r"
            UI.RefreshAll()
            return
        end
        if #list == 0 then
            cdmMsg = "|cffff8080Your Cooldown Manager has nothing learned under " .. name .. " in this spec.|r"
            UI.RefreshAll()
            return
        end
        local pick = {}
        for _, e in ipairs(list) do pick[e] = not NS.HasBar(e, Spec()) end
        UI.Menu(owner, function(root)
            root:CreateTitle(name .. (from == "defaults" and "  (the game's defaults for this spec)" or ("  (layout: " .. from .. ")")))
            root:CreateButton("Tick all", function()
                for _, e in ipairs(list) do if not NS.HasBar(e, Spec()) then pick[e] = true end end
                return UI.MenuAnswer.Refresh
            end)
            root:CreateButton("Untick all", function()
                for _, e in ipairs(list) do pick[e] = false end
                return UI.MenuAnswer.Refresh
            end)
            root:CreateDivider()
            for _, e in ipairs(list) do
                if NS.HasBar(e, Spec()) then
                    root:CreateButton(Icon(e.icon) .. " |cff808080" .. e.name .. "  (already tracked)|r", function()
                        return UI.MenuAnswer.Open
                    end)
                else
                    root:CreateCheckbox(Icon(e.icon) .. " " .. e.name, function() return pick[e] == true end,
                        function() pick[e] = not pick[e] end)
                end
            end
            root:CreateDivider()
            root:CreateButton("|cff4fc3f7Create the " .. (key == "bars" and "bar" or "icon") .. " group with the ticked ones|r", function()
                local chosen = {}
                for _, e in ipairs(list) do if pick[e] then chosen[#chosen + 1] = e end end
                if #chosen == 0 then
                    cdmMsg = "|cffff8080Nothing ticked: no group made.|r"
                    UI.RefreshAll()
                    return
                end
                MakeGroup(key, name, chosen)
            end)
        end)
    end
    f:Note(function()
        return "Each button lists what your Cooldown Manager has under that heading and you've learned with your current talents (it doesn't need to be turned on). Tick what you want and a new group is made with it: Essential and Utility (8 a row, Utility 5 px smaller) under your resource bars, Buffs above the cast bar. \"Tracked bars...\" makes a group of bars 60 px to the left of the Buffs; \"All four at once\" makes the tracked auras icons too, in the Buffs group (a Buffs group you already have takes them; it stays where it is)."
    end, 40)
    f:Buttons({
        { "Essential cooldowns...", function(btn) OpenPicker(btn, "essential", "Essential cooldowns") end, nil, 170 },
        { "Utility cooldowns...", function(btn) OpenPicker(btn, "utility", "Utility cooldowns") end, nil, 160 },
        { "Tracked buffs...", function(btn) OpenPicker(btn, "buffs", "Buffs") end, nil, 140 },
        { "Tracked bars...", function(btn) OpenPicker(btn, "bars", "Tracked bars") end, nil, 130 },
    })
    f:Buttons({
        { "All four at once", function()
            -- the standard layout: the tracked auras are icons, in the Buffs group
            local res = NS.Layouts.Build(nil, Spec(), { barsAs = "icons" })
            local made, joined = #res.made, #res.joined
            if made > 0 then
                -- the last one made is selected, as each group used to be in turn
                O.SelectGroup(res.made[made].gid)
            elseif joined > 0 then
                O.SelectGroup(res.joined[joined].gid)
            end
            if res.aborted then
                cdmMsg = "|cffff8080Can't read the Cooldown Manager right now (" .. (res.aborted.why or "?") .. ").|r"
            elseif made == 0 and joined == 0 then
                cdmMsg = "|cffff8080Nothing new to add from the Cooldown Manager.|r"
            elseif joined > 0 then
                cdmMsg = ("|cff55ff55%d groups made, %d entries added (new buffs went into your Buffs group, which stays where it is).|r"):format(made, res.entries)
            else
                cdmMsg = ("|cff55ff55%d groups made, %d entries added, laid out under your resource bars.|r"):format(made, res.entries)
            end
            UI.RefreshAll()
        end, nil, 160 },
    })
    f:Note(function() return cdmMsg end, 20)

    f:Section("Browse the Cooldown Manager by list")
    f:Row("Pick an entry", function(cell)
        return UI.MenuButton(cell, 260, "Cooldown Manager...", function(root)
            local lists, why = NS.Catalog.Lists()
            if why then root:CreateTitle("Can't read the Cooldown Manager: " .. why) end
            local lastSection
            for _, kind in ipairs(NS.Catalog.KINDS) do
                local list = lists[kind.key] or {}
                if kind.section ~= lastSection then
                    lastSection = kind.section
                    if kind.section then root:CreateTitle("|cff4fc2f7" .. kind.section .. "|r") end
                end
                root:CreateTitle(kind.title)
                local any = false
                for _, e in ipairs(list) do
                    if not NS.HasBar(e, Spec()) then
                        any = true
                        local tag = kind.cooldown and " |cff80c0ff(cooldown)|r" or (e.harmful and " |cffff8080(debuff)|r" or "")
                        if e.unlearned then tag = tag .. " |cff808080(not learned)|r" end
                        root:CreateButton(Icon(e.icon) .. " " .. e.name .. tag, function() AddEntry(e, kind.key) end)
                    end
                end
                if not any then root:CreateButton(#list == 0 and "|cff808080(empty)|r" or "|cff808080(all added)|r", function() end) end
            end
        end)
    end, nil, true)
    f:Row("Every Tracked Bars entry", function(cell)
        return UI.Button(cell, "Add all", 90, 22, function()
            for _, e in ipairs(NS.Catalog.Lists().bars) do
                if not NS.HasBar(e, Spec()) then NS.AddBar(e, "bars", CurrentGroup(), Spec()) end
            end
            UI.RefreshAll()
        end)
    end)
    f:Section("Items")
    local itemTyped = ""
    local itemBox
    f:Row("Item ID or Shift-click an item", function(cell)
        itemBox = UI.Edit(cell, 160, function() return itemTyped end, function(v) itemTyped = v or "" end)
        return itemBox
    end)
    -- a Shift-clicked item lands in the box while it has the focus
    hooksecurefunc("ChatEdit_InsertLink", function(link)
        if itemBox and itemBox.eb:HasFocus() and type(link) == "string" then
            local id = link:match("item:(%d+)")
            if id then
                itemBox.eb:SetText(id)
                itemTyped = id
            end
        end
    end)
    f:Row("Add the item", function(cell)
        return UI.Button(cell, "Add", 90, 22, function()
            local e = NS.Catalog.FromItem((itemTyped or ""):match("%d+"))
            if not e then NS.Print("type an item ID, or Shift-click an item into the box") return end
            itemTyped = ""
            AddEntry(e, "item")
        end, "accent")
    end)
    f:Row("Trinket slots (follow what you wear)", function(cell)
        local holder = CreateFrame("Frame", nil, cell)
        holder:SetSize(196, 22)
        local t1 = UI.Button(holder, "Trinket 1", 95, 22, function() AddEntry(NS.Catalog.FromSlot(13), "item") end)
        t1:SetPoint("LEFT")
        local t2 = UI.Button(holder, "Trinket 2", 95, 22, function() AddEntry(NS.Catalog.FromSlot(14), "item") end)
        t2:SetPoint("LEFT", t1, "RIGHT", 6, 0)
        function holder:Refresh() end
        function holder:Enable() end
        return holder
    end, nil, true)
    f:Section("By spell ID")
    local typed = ""
    f:Row("Spell ID", function(cell)
        local box = UI.Edit(cell, 120, function() return typed end, function(v) typed = v or "" end, true)
        return box
    end)
    f:Row("Add it", function(cell)
        return UI.Button(cell, "Add", 90, 22, function()
            local e = NS.Catalog.FromSpell(typed)
            if not e then NS.Print("no spell with ID " .. tostring(typed)) return end
            typed = ""
            AddEntry(e, nil)
        end, "accent")
    end)
    f:Row("Or add it as", function(cell)
        return UI.Button(cell, "A debuff on me", 130, 22, function()
            local e = NS.Catalog.FromSpell(typed)
            if not e then NS.Print("no spell with ID " .. tostring(typed)) return end
            typed = ""
            AddEntry(e, nil, nil, { source = "selfdebuff" })
        end)
    end)
    f:Note(function() return "A debuff is looked for on your target, anything else on you; change it in the aura's Tracks setting. \"A debuff on me\" watches that debuff on yourself, from anyone (Sated, Exhaustion, a boss debuff)." end, 40)
    f:Finish()
end

-- one look (glow or pandemic), the same rows for both.
-- T() -> the look table (may be nil: rows show defaults, changes are ignored);
-- gate(): optional, the rows are enabled only while it's true
-- many(): optional, every table a change goes to (default: T() alone)
LookRows = function(f, T, label, gate, many)
    local EMPTY = {}
    local function L() return T() or EMPTY end
    local function Get(k, d) return function() local v = L()[k]; if v == nil then return d end return v end end
    local function Set(k)
        return function(v)
            local list = many and many() or { T() }
            NS.SetEach(list, k, v, "style")
        end
    end
    local function Look() return L().style or "proc" end
    local function On(cond) return function() return (not gate or gate()) and (cond == nil or cond()) end end
    local function Lines() return Look() == "pixel" or Look() == "sparkle" end
    f:Row(label .. " look", Drop(LOOKS, Get("style", "proc"), Set("style"), 200), On())
    f:Row(label .. ": tint the proc glow", Toggle(Get("tint", false), Set("tint")), On(function() return Look() == "proc" end))
    f:Row(label .. " color", Swatch(Get("color", { 1, 0.85, 0.1, 1 }), Set("color"), true),
        On(function() return Look() ~= "proc" or L().tint == true end))
    f:Row(label .. " thickness", Slider(1, 6, 1, Get("thickness", 2), Set("thickness")),
        On(function() return Look() ~= "flash" and Look() ~= "proc" end))
    f:Row(label .. " lines (autocast: up to 12)", Slider(1, 24, 1, Get("lines", 4), Set("lines")), On(Lines))
    f:Row(label .. " line length (px, 0 = auto)", Slider(0, 40, 1, Get("length", 0), Set("length")), On(function() return Look() == "pixel" end))
    f:Row(label .. ": dark track under the lines", Toggle(Get("track", false), Set("track")), On(function() return Look() == "pixel" end))
    f:Row(label .. " track color", Swatch(Get("trackColor", { 0.05, 0.05, 0.05, 0.8 }), Set("trackColor"), true),
        On(function() return Look() == "pixel" and L().track == true end))
    f:Row(label .. " lap time (s, lower = faster)", Slider(0.5, 10, 0.5, Get("lap", 3), Set("lap")), On(Lines), true)
end

local SIDES = { { "", "" }, { ", left", "LEFT" }, { ", right", "RIGHT" } }
local function Points(prefix, label)
    return {
        { label .. "left", prefix .. "LEFT" }, { label .. "center", prefix .. "CENTER" }, { label .. "right", prefix .. "RIGHT" },
        { label .. "top left", prefix .. "TOPLEFT" }, { label .. "top", prefix .. "TOP" }, { label .. "top right", prefix .. "TOPRIGHT" },
        { label .. "bottom left", prefix .. "BOTTOMLEFT" }, { label .. "bottom", prefix .. "BOTTOM" }, { label .. "bottom right", prefix .. "BOTTOMRIGHT" },
    }
end
local function Outside(out, noun)
    noun = noun or ""
    for _, sd in ipairs(SIDES) do out[#out + 1] = { "Above" .. noun .. sd[1], "ABOVE" .. sd[2] } end
    for _, sd in ipairs(SIDES) do out[#out + 1] = { "Below" .. noun .. sd[1], "BELOW" .. sd[2] } end
    return out
end
local BAR_POS = function()
    local out = Outside(Points("", "Inside: "))
    for _, e in ipairs(Points("ICON:", "On the icon: ")) do out[#out + 1] = e end
    return out
end
local ICON_POS = function()
    local out = Outside(Points("", "On the icon: "), " the icon")
    out[#out + 1] = { "Left of the icon", "OUTLEFT" }
    out[#out + 1] = { "Right of the icon", "OUTRIGHT" }
    return out
end

-- one text's rows: where, and the X / Y nudge
-- (T-153: the icon stack count above the icon leaves room for itself between the icon
-- groups and what is above them: a change of where it sits, or of its Y nudge, lays the stack
-- out again, once for a dragged slider and after a fight: Layouts.QueueStackChange)
-- (T-358: the refresh hint of a write to that text: "text" = the style redraw and the stack room, else "style")
local function RoomHint(kind, key)
    return (kind == "icons" and key == "stacks") and "text" or "style"
end
-- T-233: the Text tab's position list of a kind ("bars" | "icons"), for the preview's anchor snap
function O.TextSpots(kind)
    return (kind == "icons" and ICON_POS or BAR_POS)()
end
-- T-233: a text dragged in the preview: the same write as the Text tab's rows (the entry's x, y, pos;
-- Restyle; the stack room), then the sliders follow (RefreshAll, about 20 times a second at most;
-- always when the drag is done)
function O.PreviewTextMove(kind, key, x, y, pos, done)
    local layout = NS.db and NS.db.textLayout and NS.db.textLayout[kind]
    local e = layout and layout[key]
    if not e then return end
    if not done and (e.x or 0) == x and (e.y or 0) == y and e.pos == pos then return end
    -- (per frame while dragging: plain Sets, no closure)
    local hint = RoomHint(kind, key)
    NS.Set(e, "x", x, hint)
    NS.Set(e, "y", y, hint)
    if pos then NS.Set(e, "pos", pos, hint) end
    local now = GetTime()
    if done or now - (O.textDragAt or 0) >= 0.05 then
        O.textDragAt = now
        UI.RefreshAll()
    end
end
local function TextRows(f, kind, key, label, items)
    local function E() return NS.db.textLayout[kind][key] end
    local function Set(field) return function(v) NS.Set(E(), field, v, RoomHint(kind, key)) end end
    f:Row(label .. " position", Drop(items, function() return E().pos end, Set("pos"), 210), nil, true)
    f:Row(label .. " X offset", Slider(-60, 60, 1, function() return E().x or 0 end, Set("x")))
    f:Row(label .. " Y offset", Slider(-60, 60, 1, function() return E().y or 0 end, Set("y")))
end

----------------------------------------------------------------------------
-- Bar groups / Icon groups pages: one per display, each with a "what to
-- edit" bar (a group of that kind, or all of them) and Layout / Appearance /
-- Text / Pandemic tabs holding only what applies to that display.
----------------------------------------------------------------------------

local KIND_TEXT = { bars = { one = "bar group", many = "bar groups", tag = "bars", display = "Bars" },
    icons = { one = "icon group", many = "icon groups", tag = "icons", display = "Icons" },
    resources = { one = "resource group", many = "resource groups", tag = "resources", display = "Resources" } }

local function AuraCount(gid)
    local n = 0
    for _, cfg in ipairs(NS.BarList(Spec())) do
        if NS.GroupOf(cfg, Spec()) == gid then n = n + 1 end
    end
    return n
end

local function NewGroupOfKind(kind)
    -- (T-267: "icons" / "bars" start from the default style, whose sizes are the screen's already)
    local gid, styled = NS.AddGroup(nil, nil, Spec(), kind == "resources", kind)
    local st = NS.StyleOf(gid)
    NS.Edit(st, function(w)
        if not styled then NS.Looks.ScaleStyle(w) end   -- from the defaults: the sizes of this screen
        w.display = kind
        if kind == "resources" then
            w.height, w.spacing, w.pipGap = NS.Looks.Scaled(12, NS.Looks.ScreenFactor(), "height"), 6, 2
        end
    end, "rebuild")
    if kind == "resources" then NS.Set(NS.Group(gid), "name", "Resources", "none") end
    NS.FlushSettings()      -- the group is built before it is selected and before the caller goes on (as the old Rebuild)
    O.SelectGroup(gid)
    return gid
end

-- the bar across the top: what the page's settings change
local function EditBar(p, kind)
    local T = KIND_TEXT[kind]
    local bar = CreateFrame("Frame", nil, p)
    bar:SetPoint("TOPLEFT", 20, -12)
    bar:SetPoint("TOPRIGHT", -20, -12)
    bar:SetHeight(38)
    UI.Tex(bar, "BACKGROUND", C.card):SetAllPoints()
    UI.Outline(bar, { 1, 1, 1, 0.06 })
    local tick = UI.Tex(bar, "ARTWORK", C.accent)
    tick:SetPoint("TOPLEFT")
    tick:SetPoint("BOTTOMLEFT")
    tick:SetWidth(3)
    local label = UI.Text(bar, "WHAT TO EDIT", 11, C.dim)
    label:SetPoint("LEFT", 14, 0)
    local dd = UI.Dropdown(bar, 270, function()
        local out = {}
        local mine = GroupsOfKind(kind)
        for _, gid in ipairs(mine) do
            local off = NS.GroupEnabled(gid) and "" or "  |cff6f7380off|r"
            out[#out + 1] = { ("%s  |cff8a8f99(%d)|r%s"):format(GroupName(gid), AuraCount(gid), off), gid }
        end
        if #mine > 1 then out[#out + 1] = { ("|cff4fc3f7Every %s (%d)|r"):format(T.one, #mine), "all" } end
        for _, other in ipairs({ "bars", "icons", "resources" }) do
            if other ~= kind then
                for _, gid in ipairs(GroupsOfKind(other)) do
                    out[#out + 1] = { ("|cff808080%s (%s)|r"):format(GroupName(gid), KIND_TEXT[other].tag), "go:" .. gid }
                end
            end
        end
        return out
    end, function()
        if O.editAll then return "all" end
        return CurrentGroup()
    end, function(v)
        if v == "all" then
            O.editAll = true
        elseif type(v) == "string" and v:sub(1, 3) == "go:" then
            O.SelectGroup(tonumber(v:sub(4)) or v:sub(4))
        else
            O.editAll = false
            O.group = v
        end
    end)
    dd:SetPoint("LEFT", label, "RIGHT", 12, 0)
    local new = UI.Button(bar, "+ New " .. T.one, 140, 24, function() NewGroupOfKind(kind) end)
    new:SetPoint("RIGHT", -8, 0)
    local info = UI.Text(bar, "", 11, C.dim)
    info:SetPoint("LEFT", dd, "RIGHT", 12, 0)
    info:SetPoint("RIGHT", new, "LEFT", -10, 0)
    UI.refreshers[#UI.refreshers + 1] = function()
        if not bar:IsVisible() then return end
        dd:Refresh()
        local gid = CurrentGroup()
        if KindOf(gid) ~= kind then
            info:SetText(("No %s in this spec yet."):format(T.many))
        elseif O.editAll then
            info:SetText(("|cffffd100Changes apply to all %d %s.|r"):format(#GroupsOfKind(kind), T.many))
        else
            local g = NS.Group(gid)
            local rel = g and g.pos and g.pos.relTo
            local where = (rel and rel ~= "UIParent") and ("anchored to " .. NS.Unlock.RelName(rel)) or "on the screen"
            info:SetText(("%d auras  ·  %s"):format(AuraCount(gid), where))
        end
    end
    return bar
end

-- shown instead of the tabs when the spec has no group of the page's kind
local function EmptyState(p, kind, set)
    local T = KIND_TEXT[kind]
    local box = CreateFrame("Frame", nil, p)
    box:SetPoint("TOPLEFT", set.editBar, "BOTTOMLEFT", 0, -20)
    box:SetPoint("BOTTOMRIGHT", -20, 20)
    local msg = UI.Text(box, "", 13, C.dim, "CENTER")
    msg:SetPoint("TOP", 0, -30)
    msg:SetText(("This spec has no %s yet."):format(T.many))
    local b = UI.Button(box, "+ Make a " .. T.one, 170, 28, function() NewGroupOfKind(kind) end, "accent")
    b:SetPoint("TOP", msg, "BOTTOM", 0, -14)
    local hint = UI.Text(box, ("Or open a group and set Layout > Display as to %s."):format(T.display), 11, C.faint, "CENTER")
    hint:SetPoint("TOP", b, "BOTTOM", 0, -12)
    box:Hide()
    -- runs after the tabs' own refresh: hide them while there's nothing to edit
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsShown() then return end
        local none = KindOf(CurrentGroup()) ~= kind
        box:SetShown(none)
        set.preview.frame:SetShown(not none)
        set.bar:SetShown(not none)          -- the tabs
        if none then for _, h in pairs(set.holders) do h:Hide() end end
    end
end

local function GroupRows(f, kind)
    f:Section("Group")
    f:Row("Name", function(cell)
        return UI.Edit(cell, 170, function() local g = NS.Group(CurrentGroup()); return g and g.name or "" end, function(v)
            local g = NS.Group(CurrentGroup())
            v = v and v:match("^%s*(.-)%s*$") or ""
            if g and v ~= "" and v ~= g.name then
                NS.Set(g, "name", v, "style")
            end
        end)
    end, OneGroup)
    f:Row("Delete this group", function(cell)
        return UI.Button(cell, "Delete", 90, 22, function()
            local gid = CurrentGroup()
            Confirm("Delete group",
                ("Delete the group \"%s\"? Its auras move to your first other group (with no other group, they're removed with it)."):format(GroupName(gid)),
                function()
                    if NS.RemoveGroup(gid, Spec()) then
                        O.group = NS.FirstGroup(Spec())
                    end
                end, "Delete")
        end)
    end, function() return OneGroup() and CurrentGroup() ~= nil end)
    f:Row("Load this group", Toggle(function() return NS.GroupEnabled(CurrentGroup()) end,
        function(v) NS.SetGroupEnabled(CurrentGroup(), v) end), OneGroup)
    f:Row("Display as", Drop(function() return { { "Bars", "bars" }, { "Icons", "icons" }, { "Resources (stack segments)", "resources" } } end,
        StyleGet("display"), function(v)
        StyleSet("display")(v)
        O.editAll = false
        O.ShowPage("group")     -- the group moves to the other page
    end))
    f:Note(function()
        return NS.GroupEnabled(CurrentGroup()) and "" or "|cffffd100Switched off:|r its auras aren't loaded and it isn't shown. Nothing is deleted."
    end)
    f:Section("Showing")
    if kind == "resources" then
        f:Row("Only show while the aura is up", Toggle(function() return Style().resHideMissing == true end, StyleSet("resHideMissing")))
        f:Note(function()
            return "Off: the empty segments stay on screen. On: the bar appears with the aura (its slot stays reserved)."
        end, 26)
    else
        f:Row("Hide while the aura is down", Toggle(StyleGet("hideIdle"), StyleSet("hideIdle")))
        f:Row("Hidden ones give up their slot", Toggle(StyleGet("collapse"), StyleSet("collapse")), function() return Style().hideIdle end)
    end
    if kind == "icons" then
        -- "Debuffs on me" by kind (g.selfDebuffs, Container.lua K.SetSelfDebuffs): the game's own
        -- boss / dispellable / mine filters, so they also show in combat
        local function SelfOK() return OneGroup() and CurrentGroup() ~= nil end
        local function SelfGet() return NS.Containers and NS.Containers.GetSelfDebuffs(CurrentGroup()) end
        -- one change: the three kinds and the number together, out of combat only
        local function SelfSet(key, v)
            local gid = CurrentGroup()
            if not gid or not NS.Containers then return end
            if InCombatLockdown() then
                NS.Print("Debuffs on me: change this out of combat.")
                UI.RefreshAll()
                return
            end
            local cur = SelfGet() or { max = NS.Containers.SELF_DEFAULT_MAX }
            local t = { boss = cur.boss, dispel = cur.dispel, mine = cur.mine, max = cur.max }
            t[key] = v
            NS.Containers.SetSelfDebuffs(gid, t)
            UI.RefreshAll()
        end
        f:Section("Debuffs on me by kind")
        for _, k in ipairs(NS.Containers and NS.Containers.SELF_KINDS or {}) do
            f:Row(k.label, Toggle(function() local t = SelfGet(); return t ~= nil and t[k.key] == true end,
                function(v) SelfSet(k.key, v) end), SelfOK)
        end
        f:Row("Up to", Slider(1, NS.Containers and NS.Containers.SELF_MAX or 12, 1,
            function() local t = SelfGet(); return t and t.max or (NS.Containers and NS.Containers.SELF_DEFAULT_MAX or 6) end,
            function(v) if SelfGet() then SelfSet("max", v) end end),
            function() return SelfOK() and SelfGet() ~= nil end)
        f:Note(function()
            local lines = {}
            for _, k in ipairs(NS.Containers and NS.Containers.SELF_KINDS or {}) do
                lines[#lines + 1] = k.label .. ": " .. k.tip
            end
            return table.concat(lines, " ") .. " Shows whatever debuffs of these kinds are on you, in and out of combat. A group with these uses one row per kind."
        end, 64)
        f:Row("New group", function(cell)
            return UI.Button(cell, "New group: Debuffs on me", 190, 22, function()
                if InCombatLockdown() then NS.Print("Make the group out of combat.") return end
                local gid = NewGroupOfKind("icons")
                local g = gid and NS.Group(gid)
                if g then NS.Set(g, "name", "Debuffs on me", "none") end
                if gid and NS.Containers then
                    NS.Containers.SetSelfDebuffs(gid, { boss = true, dispel = true, max = NS.Containers.SELF_DEFAULT_MAX })
                end
                UI.RefreshAll()
            end)
        end)
    end
    f:Section("Anchor")
    local function Anchored()
        local g = NS.Group(CurrentGroup())
        return OneGroup() and g ~= nil and g.pos ~= nil and g.pos.relTo ~= nil and g.pos.relTo ~= "UIParent"
    end
    f:Note(function()
        if not OneGroup() then return "Anchors are set one group at a time." end
        local g = NS.Group(CurrentGroup())
        local rel = g and g.pos and g.pos.relTo
        if not (rel and rel ~= "UIParent") then return "Anchored to the screen. In unlock mode, right-click a group > Pick a frame on screen to attach it to something." end
        return "Anchored to |cff4fc2f7" .. NS.Unlock.RelName(rel) .. "|r (change it in unlock mode)."
    end)
    f:Row("Frame name (for other addons)", function(cell)
        -- read-only: click, Ctrl+A, Ctrl+C
        return UI.Edit(cell, 190, function()
            local gid = CurrentGroup()
            return gid and ("MyAuraBars_Group_" .. gid) or ""
        end, function() UI.RefreshAll() end)
    end, function() return OneGroup() and CurrentGroup() ~= nil end)
    f:Note(function()
        return "This frame covers the whole group (all its bars or icons). Other addons, and other groups, anchor to it."
    end)
    f:Row("Match the anchor's width", Toggle(function() return NS.Unlock.Matching(CurrentGroup()) end,
        function(v) NS.Unlock.SetMatch(CurrentGroup(), v) end), Anchored)
    f:Row("Width offset", Slider(-50, 50, 1, function()
        local g = NS.Group(CurrentGroup())
        return (g and g.match and g.match.adjust) or 0
    end, function(v) NS.Unlock.SetMatch(CurrentGroup(), nil, v) end), function() return Anchored() and NS.Unlock.Matching(CurrentGroup()) end)
end

local function Matching() return OneGroup() and NS.Unlock.Matching(CurrentGroup()) end

local OUTLINES = function() return { { "None", "" }, { "Outline", "OUTLINE" }, { "Thick outline", "THICKOUTLINE" } } end
local TIME_FORMATS = function()
    return {
        { "12 (seconds, digits only)", "dec0" },
        { "12.3 (one decimal)", "dec1" },
        { "12, then 1:30 (m:ss above a minute)", "mmss" },
        { "4.2 under 10 s, then 12, then 1:30", "mmss1" },
    }
end

-- A group's own look for an effect (key: "pandemicLook" | "glowLook"), then
-- the default one every group without its own uses.
local function GroupLookRows(f, kind, key, label)
    local T = KIND_TEXT[kind]
    local function Own() return Style()[key] ~= nil end
    f:Row(function() return OneGroup() and "Own look for this group (else the default below)" or ("Own look for every " .. T.one) end,
        Toggle(Own, function(v)
            for _, gid in ipairs(EditTargets()) do
                NS.Set(NS.StyleOf(gid), key, v and NS.CopyTable(Style()[key] or NS.db[key]) or nil, "style")
            end
        end), nil, true)
    LookRows(f, function() return Style()[key] end, label, Own, function()
        local out = {}
        for _, gid in ipairs(EditTargets()) do
            local L = NS.StyleOf(gid)[key]
            if L then out[#out + 1] = L end
        end
        return out
    end)
    f:Section("Default " .. label:lower() .. " look")
    f:Note(function() return "Used by every group without a look of its own (shared by bar and icon groups)." end)
    LookRows(f, function() return NS.db[key] end, "Default")
end

-- auras of the edited group(s): fn(cfg) for each
local function EachEditedAura(fn)
    local targets = {}
    for _, gid in ipairs(EditTargets()) do targets[gid] = true end
    for i, cfg in ipairs(NS.BarList(Spec())) do
        if targets[NS.GroupOf(cfg, Spec())] then fn(cfg, i) end
    end
end

-- the Procs tab: the proc glow (an aura glows while another aura is up)
local function ProcsTab(f, kind)
    f:Section("Proc glow look")
    f:Note(function()
        return "An aura glows while another aura (its trigger) is up. Order: an aura's own look (aura page) > this group's > the default."
    end, 26)
    GroupLookRows(f, kind, "glowLook", "Glow")
    f:Section("Auras that glow")
    f:Note(function()
        -- (T-264) the auras that glow on a trigger and those that glow only when their spell is swapped, apart
        local names, swaps, total = {}, {}, 0
        EachEditedAura(function(cfg)
            total = total + 1
            local g = cfg.glowAura
            if g and g.ids and #g.ids > 0 then
                local list = g.swapOnly == true and swaps or names
                list[#list + 1] = AuraName(cfg)
            end
        end)
        if #names == 0 and #swaps == 0 then
            return "None of the auras here glow yet. Give one a trigger on its page (Stacks & effects > glow while ... is up), or pick one:"
        end
        local parts = {}
        if #names > 0 then
            parts[#parts + 1] = ("%d of %d %s on a trigger: %s."):format(#names, total, #names == 1 and "glows" or "glow",
                table.concat(names, ", "))
        end
        if #swaps > 0 then
            parts[#parts + 1] = ("%s %s only when swapped: %s."):format(
                #names > 0 and tostring(#swaps) or ("%d of %d"):format(#swaps, total),
                #swaps == 1 and "glows" or "glow", table.concat(swaps, ", "))
        end
        return table.concat(parts, " ") .. " Pick one to edit:"
    end, 44)
    f:Row("Edit an aura's trigger", function(cell)
        return UI.MenuButton(cell, 240, "Pick an aura...", function(root)
            local any = false
            EachEditedAura(function(cfg, index)
                any = true
                local g = cfg.glowAura
                local tag = (g and g.ids and #g.ids > 0) and (g.swapOnly == true and "  |cff4fc3f7glows when swapped|r" or "  |cff4fc3f7glows|r") or ""
                root:CreateButton(Icon(cfg.icon) .. " " .. AuraName(cfg) .. tag, function()
                    O.auraTab = "stacks"
                    O.SelectAura(index)
                end)
            end)
            if not any then root:CreateTitle("No auras in this group") end
        end)
    end, nil, true)
end

-- the Pandemic tab: the group's own pandemic look, and which auras use it
local function PandemicTab(f, kind)
    f:Section("Pandemic look")
    f:Note(function()
        return "Shown in a DoT's (or HoT's) refresh window. Order: an aura's own look (aura page) > this group's > the default."
    end, 26)
    GroupLookRows(f, kind, "pandemicLook", "Pandemic")
    f:Section("Auras with the pandemic effect")
    local function Auras()
        local on, total = 0, 0
        local targets = {}
        for _, gid in ipairs(EditTargets()) do targets[gid] = true end
        for _, cfg in ipairs(NS.BarList(Spec())) do
            if targets[NS.GroupOf(cfg, Spec())] and (cfg.source == "target" or cfg.source == "player") then
                total = total + 1
                if cfg.pandemic then on = on + 1 end
            end
        end
        return on, total
    end
    f:Note(function()
        local on, total = Auras()
        if total == 0 then return "No buffs or debuffs here: the pandemic effect is for auras with a duration (not cooldowns)." end
        return ("On for %d of the %d buffs and debuffs here. Switch it per aura (aura page > Stacks & effects), or all at once:"):format(on, total)
    end, 26)
    local function SetAll(v)
        local targets = {}
        for _, gid in ipairs(EditTargets()) do targets[gid] = true end
        local cfgs = {}
        for _, cfg in ipairs(NS.BarList(Spec())) do
            if targets[NS.GroupOf(cfg, Spec())] and (cfg.source == "target" or cfg.source == "player") then cfgs[#cfgs + 1] = cfg end
        end
        NS.SetEach(cfgs, "pandemic", v, "style")
    end
    f:Buttons({
        { "Turn on for all", function() SetAll(true) end, function() local _, t = Auras(); return t > 0 end, 150, "accent" },
        { "Turn off for all", function() SetAll(false) end, function() local on = Auras(); return on > 0 end, 150 },
    })
end

local function BuildDisplayPage(kind)
    local isBars = kind == "bars"
    local T = KIND_TEXT[kind]
    local p, set = TabbedPage(kind,
        function()
            if KindOf(CurrentGroup()) ~= kind then return isBars and "Bar groups" or "Icon groups" end
            if O.editAll then return "Every " .. T.one end
            return GroupName(CurrentGroup())
        end,
        function() return isBars and "Groups shown as bars: size, look, text and pandemic." or "Groups shown as icons: size, look, text and pandemic." end,
        { { "layout", "Layout" }, { "appearance", "Appearance" }, { "text", "Text" }, { "pandemic", "Pandemic" }, { "procs", "Procs" } },
        "groupTab", 46)
    set.editBar = EditBar(p, kind)
    local H = set.holders

    -- Layout
    local f = FormIn(H.layout, kind, "layout", 6, 20, FORM_W)
    GroupRows(f, kind)
    if isBars then
        f:Section("Bar size and growth")
        f:Row("Width", Slider(60, 600, 1, StyleGet("width"), StyleSet("width")), function() return not Matching() end)
        f:Row("Height", Slider(6, 60, 1, StyleGet("height"), StyleSet("height")))
        f:Row("Spacing", Slider(-5, 30, 1, StyleGet("spacing"), StyleSet("spacing")))
        f:Row("Grow", Drop(function() return { { "Down", "DOWN" }, { "Up", "UP" } } end, StyleGet("grow"), StyleSet("grow")))
    else
        f:Section("Icon size and growth")
        -- square: one size (iconSize) for both sides; otherwise iconWidth / iconHeight
        local function Square(st) return st.iconWidth == nil and st.iconHeight == nil end
        local function SetSquare(on)
            for _, gid in ipairs(EditTargets()) do
                NS.Edit(NS.StyleOf(gid), function(w)
                    local iw, ih = (w.iconWidth or w.iconSize), (w.iconHeight or w.iconSize)
                    if on then
                        w.iconSize, w.iconWidth, w.iconHeight = iw, nil, nil
                    else
                        w.iconWidth, w.iconHeight = iw, ih
                    end
                end, "style")
            end
            UI.RefreshAll()
        end
        local function SetSide(key)
            return function(v)
                for _, gid in ipairs(EditTargets()) do
                    local st = NS.StyleOf(gid)
                    NS.Set(st, Square(st) and "iconSize" or key, v, "style")
                end
                UI.RefreshAll()
            end
        end
        f:Row("Keep icons square", Toggle(function() return Square(Style()) end, SetSquare))
        f:Row("Icon width", Slider(12, 128, 1, function() return Style().iconWidth or Style().iconSize end, SetSide("iconWidth")),
            function() return not Matching() end)
        f:Row("Icon height", Slider(12, 128, 1, function() return Style().iconHeight or Style().iconSize end, SetSide("iconHeight")),
            function() return not Square(Style()) end)
        f:Row("Icon zoom (%)", Slider(0, 60, 1, function() return Style().iconZoom or 0 end, StyleSet("iconZoom")))
        f:Row("Icon spacing", Slider(-2, 30, 1, StyleGet("iconSpacing"), StyleSet("iconSpacing")))
        -- rows or columns (Data.lua NS.IconLayout); the two grow settings swap roles
        local function Cols() return NS.IconColumns(Style()) end
        f:Row("Layout", Drop(function() return { { "Rows (horizontal)", "ROW" }, { "Columns (vertical)", "COLUMN" } } end,
            function() return Cols() and "COLUMN" or "ROW" end,
            function(v)
                for _, gid in ipairs(EditTargets()) do
                    NS.Edit(NS.StyleOf(gid), function(w)
                        w.iconFlow = v == "COLUMN" and "COLUMN" or nil
                        -- keep the directions valid for the new layout
                        if v == "COLUMN" and w.growH == "CENTER" then w.growH = "RIGHT" end
                        if v ~= "COLUMN" and w.growV == "CENTER" then w.growV = "DOWN" end
                    end, "style")
                end
                UI.RefreshAll()
            end, 200))
        f:Row("Icons per row / column", Slider(1, 20, 1, StyleGet("perRow"), StyleSet("perRow")))
        f:Row("Icons grow", Drop(function()
            if Cols() then return { { "Down", "DOWN" }, { "Up", "UP" }, { "From the center", "CENTER" } } end
            return { { "Right", "RIGHT" }, { "Left", "LEFT" }, { "From the center", "CENTER" } }
        end, function() return Cols() and (Style().growV or "DOWN") or Style().growH end,
            function(v) StyleSet(Cols() and "growV" or "growH")(v) end))
        f:Row("New rows / columns grow", Drop(function()
            if Cols() then return { { "Right", "RIGHT" }, { "Left", "LEFT" } } end
            return { { "Down", "DOWN" }, { "Up", "UP" } }
        end, function()
            if Cols() then return Style().growH == "LEFT" and "LEFT" or "RIGHT" end
            return Style().growV == "UP" and "UP" or "DOWN"
        end, function(v) StyleSet(Cols() and "growH" or "growV")(v) end))
    end
    f:Finish()

    -- Appearance
    f = FormIn(H.appearance, kind, "appearance", 6, 20, FORM_W)
    if isBars then
        local function FillTint()
            local st = Style()
            return st.classColor and { 0.7, 0.7, 0.7 } or st.fillColor or C.accent
        end
        f:Section("Bar texture")
        f:Row("Fill texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", StyleGet("texture"), StyleSet("texture"), FillTint)
        end, nil, true)
        f:Row("Background texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", StyleGet("bgTexture"), StyleSet("bgTexture"),
                function() return { 0.55, 0.57, 0.62 } end)
        end, nil, true)
        f:Section("Colors")
        f:Row("Fill color", Swatch(StyleGet("fillColor"), StyleSet("fillColor"), true), function() return not Style().classColor end)
        f:Row("Background color", Swatch(StyleGet("bgColor"), StyleSet("bgColor"), true))
        f:Row("Class color", Toggle(StyleGet("classColor"), StyleSet("classColor")))
        f:Row("Reverse fill", Toggle(StyleGet("reverseFill"), StyleSet("reverseFill")))
        f:Row("Spark", Toggle(StyleGet("spark"), StyleSet("spark")))
        f:Section("Icon on the bar")
        f:Row("Show icon", Toggle(StyleGet("showIcon"), StyleSet("showIcon")))
        f:Row("Icon side", Drop(function() return { { "Left", "LEFT" }, { "Right", "RIGHT" } } end, StyleGet("iconSide"), StyleSet("iconSide")),
            function() return Style().showIcon end)
    else
        f:Section("Icon")
        f:Row("Swipe while recovering", Toggle(StyleGet("iconSwipe"), StyleSet("iconSwipe")))
        f:Row("Buffs and debuffs: swipe starts clear", Toggle(StyleGet("buffSwipeReverse"), StyleSet("buffSwipeReverse")),
            function() return Style().iconSwipe ~= false end)
        f:Row("Grey while on cooldown", Toggle(StyleGet("iconDesaturate"), StyleSet("iconDesaturate")))
        f:Row("Keep colour while the spell is swapped", Toggle(StyleGet("iconSwapColor"), StyleSet("iconSwapColor")),
            function() return Style().iconDesaturate == true end)
        f:Note(function()
            return "When a talent or buff turns the spell into another one you can use (Summon Darkglare, for example), its icon stays in colour although the main spell is on cooldown."
        end, 34)
    end
    f:Section("Border")
    f:Row("Border", Toggle(StyleGet("border"), StyleSet("border")))
    f:Row("Border color", Swatch(StyleGet("borderColor"), StyleSet("borderColor"), true), function() return Style().border end)
    f:Row("Border size", Slider(1, 6, 1, StyleGet("borderSize"), StyleSet("borderSize")), function() return Style().border end)
    f:Finish()

    -- Text
    f = FormIn(H.text, kind, "text", 6, 20, FORM_W)
    f:Section("Font")
    f:Row("Font", function(cell)
        return UI.MediaPicker(cell, 300, "font", StyleGet("font"), StyleSet("font"))
    end, nil, true)
    f:Row("Outline", Drop(OUTLINES, StyleGet("outline"), StyleSet("outline")))
    f:Row("Font size", Slider(6, 32, 1, function() return NS.FontSize(Style(), kind) end, StyleSet(NS.FontSizeKey(kind))))
    f:Section(isBars and "Name and time" or "Time")
    if isBars then
        f:Row("Show name", Toggle(StyleGet("showName"), StyleSet("showName")))
        f:Row("Show time", Toggle(StyleGet("showTime"), StyleSet("showTime")))
    else
        f:Row("Time on the icon", Toggle(StyleGet("iconTimeText"), StyleSet("iconTimeText")))
    end
    f:Row("Time format", Drop(TIME_FORMATS, StyleGet("timeFormat"), StyleSet("timeFormat"), 200))
    f:Section("Stacks")
    -- (an icon group's stack count above the icon: its size and whether it shows change the room)
    local function RoomSet(k) return StyleSet(k, RoomHint(kind, "stacks")) end
    f:Row("Show stacks", Toggle(StyleGet("showStacks"), RoomSet("showStacks")))
    f:Row("Stack font size", Slider(6, 32, 1, function() return NS.StackSize(Style(), kind) end, RoomSet(NS.StackSizeKey(kind))),
        function() return Style().showStacks end)
    if not isBars then
        f:Row("Big stack number size (0 = auto)", Slider(0, 64, 1, StyleGet("bigStackSize"), StyleSet("bigStackSize")), nil, true)
    end
    if isBars then
        f:Section("Where the texts sit")
        f:Note(function() return "One layout for every bar group." end)
        TextRows(f, "bars", "name", "Name", BAR_POS)
        TextRows(f, "bars", "time", "Duration", BAR_POS)
        TextRows(f, "bars", "stacks", "Stacks", BAR_POS)
    else
        f:Section("Where the texts sit")
        f:Note(function() return "One layout for every icon group." end)
        f:Row("Show the name on icons", Toggle(function() return NS.db.textLayout.icons.name.show == true end,
            function(v) NS.Set(NS.db.textLayout.icons.name, "show", v, "style") end), nil, true)
        TextRows(f, "icons", "name", "Name", ICON_POS)
        TextRows(f, "icons", "time", "Duration", ICON_POS)
        TextRows(f, "icons", "stacks", "Stacks", ICON_POS)
        f:Note(function()
            return "Above the icon is for the aura groups (Buffs, your own aura icons): the count sits on the icon's top border, their time is drawn a little smaller, and room is left for it. The main, Utility and cooldown icons show the count inside the same top corner (a size that stays clear of the time), so the gaps between groups stay at one pixel."
        end, 58)
    end
    f:Buttons({
        { "Reset text positions", function()
            NS.Set(NS.db.textLayout, kind, NS.CopyTable(NS.DEFAULTS.textLayout[kind]), RoomHint(kind, "stacks"))
        end, nil, 170 },
    })
    f:Finish()

    -- Pandemic
    f = FormIn(H.pandemic, kind, "pandemic", 6, 20, FORM_W)
    PandemicTab(f, kind)
    f:Finish()

    -- Procs
    f = FormIn(H.procs, kind, "procs", 6, 20, FORM_W)
    ProcsTab(f, kind)
    f:Finish()

    UI.refreshers[#UI.refreshers + 1] = function()
        if p:IsShown() and KindOf(CurrentGroup()) == kind then set.preview:Show(CurrentGroup(), Spec(), nil) end
    end
    EmptyState(p, kind, set)
end

-- Resource groups: buffs (or debuffs) whose stacks show as segmented bars.
local function BuildResourceGroupPage()
    local kind = "resources"
    local p, set = TabbedPage(kind,
        function()
            if KindOf(CurrentGroup()) ~= kind then return "Resource groups" end
            if O.editAll then return "Every resource group" end
            return GroupName(CurrentGroup())
        end,
        function() return "Auras shown as resource bars: one segment per stack, filled by the game even in combat." end,
        { { "layout", "Layout" }, { "appearance", "Appearance" }, { "text", "Text" } },
        "resTab", 46)
    O.resTab = O.resTab or "layout"
    set.editBar = EditBar(p, kind)
    local H = set.holders

    local f = FormIn(H.layout, kind, "layout", 6, 20, FORM_W)
    GroupRows(f, kind)
    f:Section("Bar size")
    f:Row("Width", Slider(40, 600, 1, StyleGet("width"), StyleSet("width")), function() return not Matching() end)
    f:Row("Height", Slider(4, 60, 1, StyleGet("height"), StyleSet("height")))
    f:Row("Gap between segments", Slider(0, 12, 1, function() return Style().pipGap or 2 end, StyleSet("pipGap")))
    f:Row("Spacing between bars", Slider(-5, 30, 1, StyleGet("spacing"), StyleSet("spacing")))
    f:Row("Grow", Drop(function() return { { "Down", "DOWN" }, { "Up", "UP" } } end, StyleGet("grow"), StyleSet("grow")))
    f:Row("Fill from the right", Toggle(StyleGet("reverseFill"), StyleSet("reverseFill")))
    f:Note(function() return "The number of segments is set per aura (aura page > General > Segments)." end)
    f:Finish()

    f = FormIn(H.appearance, kind, "appearance", 6, 20, FORM_W)
    local function FillTint()
        local st = Style()
        return st.classColor and { 0.7, 0.7, 0.7 } or st.fillColor or C.accent
    end
    f:Section("Textures")
    f:Row("Fill texture", function(cell)
        return UI.MediaPicker(cell, 300, "statusbar", StyleGet("texture"), StyleSet("texture"), FillTint)
    end, nil, true)
    f:Row("Background texture", function(cell)
        return UI.MediaPicker(cell, 300, "statusbar", StyleGet("bgTexture"), StyleSet("bgTexture"),
            function() return { 0.55, 0.57, 0.62 } end)
    end, nil, true)
    f:Section("Colors")
    f:Row("Fill color", Swatch(StyleGet("fillColor"), StyleSet("fillColor"), true), function() return not Style().classColor end)
    f:Row("Class color", Toggle(StyleGet("classColor"), StyleSet("classColor")))
    f:Row("Shade the first segments", Toggle(function() return Style().resGradient == true end, StyleSet("resGradient")))
    f:Row("Ease stack changes", Toggle(function() return Style().resSmooth ~= false end, StyleSet("resSmooth")))
    f:Row("Background color", Swatch(StyleGet("bgColor"), StyleSet("bgColor"), true))
    f:Note(function() return "An aura with its own color (aura page) uses that instead." end)
    f:Section("Border")
    f:Row("Border", Toggle(StyleGet("border"), StyleSet("border")))
    f:Row("Border color", Swatch(StyleGet("borderColor"), StyleSet("borderColor"), true), function() return Style().border end)
    f:Row("Border size", Slider(1, 6, 1, StyleGet("borderSize"), StyleSet("borderSize")), function() return Style().border end)
    f:Finish()

    f = FormIn(H.text, kind, "text", 6, 20, FORM_W)
    f:Section("Font")
    f:Row("Font", function(cell)
        return UI.MediaPicker(cell, 300, "font", StyleGet("font"), StyleSet("font"))
    end, nil, true)
    f:Row("Outline", Drop(OUTLINES, StyleGet("outline"), StyleSet("outline")))
    f:Section("Stack count")
    f:Row("Show the count", Toggle(function() return Style().resShowCount ~= false end, StyleSet("resShowCount")))
    f:Row("Where", Drop(function() return { { "On the bar, right", "RIGHT" }, { "On the bar, center", "CENTER" }, { "Right of the bar", "OUTRIGHT" } } end,
        function() return Style().resCountPos or "RIGHT" end, StyleSet("resCountPos")), function() return Style().resShowCount ~= false end)
    f:Row("Count size", Slider(6, 32, 1, function() return NS.StackSize(Style(), "bars") end, StyleSet("stackSize")),
        function() return Style().resShowCount ~= false end)
    f:Section("Name")
    f:Row("Show the name above", Toggle(function() return Style().resShowName == true end, StyleSet("resShowName")))
    f:Row("Name size", Slider(6, 32, 1, function() return NS.FontSize(Style(), "bars") end, StyleSet("fontSize")),
        function() return Style().resShowName == true end)
    f:Finish()

    UI.refreshers[#UI.refreshers + 1] = function()
        if p:IsShown() and KindOf(CurrentGroup()) == kind then set.preview:Show(CurrentGroup(), Spec(), nil) end
    end
    EmptyState(p, kind, set)
end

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
    local WHITE = "Interface\\Buttons\\WHITE8x8"
    local S = { pct = 60, buffOn = false, pick = {} }
    local function RR() return NS.db.resources end

    -- one bordered bar: the border colour behind, an inset fill and background, text and marks over
    local function MakeBar(parent)
        local b = { marks = {} }
        b.frame = CreateFrame("Frame", nil, parent)
        b.edge = b.frame:CreateTexture(nil, "BACKGROUND")
        b.edge:SetTexture(WHITE)
        b.edge:SetAllPoints()
        b.inner = CreateFrame("Frame", nil, b.frame)
        b.bg = b.inner:CreateTexture(nil, "BACKGROUND")
        b.bg:SetAllPoints()
        b.sb = CreateFrame("StatusBar", nil, b.inner)
        b.sb:SetAllPoints()
        b.over = CreateFrame("Frame", nil, b.inner)
        b.over:SetAllPoints()
        b.over:SetFrameLevel(b.inner:GetFrameLevel() + 6)
        b.text = b.over:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")   -- a font from the start: SetText on a fresh FontString errors
        return b
    end
    local function StyleBar(b, s, w, h, bpx)
        b.frame:SetSize(math.max(1, w), math.max(1, h))
        b.edge:SetVertexColor(unpack(s.borderColor))
        b.edge:SetShown(bpx > 0)
        b.inner:ClearAllPoints()
        b.inner:SetPoint("TOPLEFT", bpx, -bpx)
        b.inner:SetPoint("BOTTOMRIGHT", -bpx, bpx)
        b.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
        b.bg:SetVertexColor(unpack(s.bgColor))
        b.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", s.texture))
        b.sb:SetMinMaxValues(0, 1)
    end
    -- dx, dy: the bar's text X / Y offset (T-239: cfg.textX / textY)
    local function SetText(fs, s, size, text, pos, anchor, dx, dy)
        local path = NS.Media.Fetch("font", s.font)
        local outline = s.outline ~= "" and s.outline or nil
        if not fs:SetFont(path, size, outline) then fs:SetFont(STANDARD_TEXT_FONT, size, outline) end
        fs:SetText(text or "")
        fs:ClearAllPoints()
        pos = pos or "CENTER"
        dx, dy = tonumber(dx) or 0, tonumber(dy) or 0
        if pos == "ABOVE" then fs:SetPoint("BOTTOM", anchor, "TOP", dx, 3 + dy)
        elseif pos == "OUTRIGHT" then fs:SetPoint("LEFT", anchor, "RIGHT", 4 + dx, dy)
        elseif pos == "OUTLEFT" then fs:SetPoint("RIGHT", anchor, "LEFT", -4 + dx, dy)
        else fs:SetPoint(pos, anchor, pos, (pos == "LEFT" and 4 or (pos == "RIGHT" and -4 or 0)) + dx, dy) end
        fs:SetShown(text ~= nil and text ~= "")
    end
    -- vertical marks (lines, dividers) on `host`, from its left, over `h`; list = { { x, w, color } }
    -- dx / dy: where the span starts (the border's width for a bar's inside)
    local function Marks(pool, host, list, h, dx, dy)
        for i, m in ipairs(list) do
            local t = pool[i]
            if not t then
                t = host:CreateTexture(nil, "OVERLAY", nil, 3)
                t:SetTexture(WHITE)
                pool[i] = t
            end
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", host, "TOPLEFT", m[1] + (dx or 0), -(dy or 0))
            t:SetSize(math.max(1, m[2]), h)
            local c = m[3] or { 1, 1, 1, 1 }
            t:SetVertexColor(c[1] or 1, c[2] or 1, c[3] or 1, c[4] or 1)
            t:Show()
        end
        for i = #list + 1, #pool do pool[i]:Hide() end
    end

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
        it.hov:SetFrameLevel(it.box:GetFrameLevel() + 40)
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
    -- the hit frame over point j (a segment's frame)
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
        hit:SetFrameLevel(it.box:GetFrameLevel() + 30)
        hit:ClearAllPoints()
        hit:SetAllPoints(seg.frame)
        hit:Show()
    end
    local function Item(i)
        local it = items[i]
        if not it then
            it = { label = UI.Text(pbox, "", 11, C.dim), bar = MakeBar(fr), segs = {}, lines = {}, divs = {}, plines = {},
                sliceFill = {}, sliceBG = {}, hits = {}, ex = {} }
            it.box = CreateFrame("Frame", nil, fr)
            it.lineHost = CreateFrame("Frame", nil, it.box)
            it.lineHost:SetAllPoints()
            it.lineHost:SetFrameLevel(it.box:GetFrameLevel() + 12)
            it.boxText = it.lineHost:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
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

    -- the colour of a sample: a buff beats an amount step beats the normal colour
    local function Colour(key, cfg, base, x, plainMax, mod)
        if S.buffOn then
            local c = BuffColor(key)
            if c then return c end
        end
        if R_ and R_.StepPoints then
            local ok, steps = pcall(R_.StepPoints, cfg, plainMax, mod)
            if ok and type(steps) == "table" then
                local pick
                for _, st in ipairs(steps) do
                    if type(st[1]) == "number" and st[1] <= x then pick = st[2] end
                end
                if pick then return pick end
            end
        end
        return base
    end
    -- the lines for a bar of inner width w: { { x, width, color } }, the reached colour once the
    -- sample is up to the line
    -- LinePlaces: x = the amount, frac = 0..1 across the bar, off = frac * w (UI units). `frac` here
    -- is the sample's fill (0..1): a line shows its reached colour once the fill is up to it.
    local function Lines(cfg, plainMax, mod, w, frac)
        local out = {}
        if R_ and R_.LinePlaces then
            local ok, list = pcall(R_.LinePlaces, cfg, plainMax, mod, w)
            if ok and type(list) == "table" then
                for _, ln in ipairs(list) do
                    if type(ln.off) == "number" and type(ln.frac) == "number" then
                        local lw = math.max(1, ln.width or 1)
                        local c = (ln.reached and frac >= ln.frac) and ln.reached or ln.color
                        out[#out + 1] = { math.max(0, math.min(w - lw, ln.off - lw / 2)), lw, c }
                    end
                end
            end
        end
        return out
    end
    local function PlainMax(pt)
        local ok, mx = pcall(UnitPowerMax, "player", pt)
        if ok and not issecretvalue(mx) and type(mx) == "number" and mx > 0 then return mx end
        return 100
    end
    local function PowerText(cfg, token, v, mx, frac)
        local mode = cfg.text or "auto"
        if mode == "auto" then mode = token == "MANA" and "percent" or "value" end
        if mode == "none" then return "" end
        local num = AbbreviateNumbers and AbbreviateNumbers(v) or tostring(math.floor(v))
        if mode == "percent" then return ("%d%%"):format(frac * 100 + 0.5) end
        if mode == "both" then return ("%s  |cffb0b4bc%d%%|r"):format(num, frac * 100 + 0.5) end
        return num
    end

    -- T-211: the one-bar look's per-point colours: a background and a fill texture per slice
    local function HideSlices(it)
        for _, t in ipairs(it.sliceFill) do t:Hide() end
        for _, t in ipairs(it.sliceBG) do t:Hide() end
    end
    local function Slices(it, b, n, innerW, innerH, pts, PC)
        for i = 1, n do
            local pf, pb = PC(i)
            local x0 = math.floor(innerW * (i - 1) / n + 0.5)
            local x1 = math.floor(innerW * i / n + 0.5)
            local bgT = it.sliceBG[i]
            if pb then
                if not bgT then
                    bgT = b.inner:CreateTexture(nil, "BACKGROUND", nil, 2)
                    bgT:SetTexture(WHITE)
                    it.sliceBG[i] = bgT
                end
                bgT:ClearAllPoints()
                bgT:SetPoint("TOPLEFT", b.inner, "TOPLEFT", x0, 0)
                bgT:SetSize(math.max(1, x1 - x0), innerH)
                bgT:SetVertexColor(pb[1], pb[2], pb[3], pb[4] or 1)
                bgT:Show()
            elseif bgT then
                bgT:Hide()
            end
            local fT = it.sliceFill[i]
            local amount = math.max(0, math.min(1, pts - (i - 1)))
            if pf and amount > 0 then
                if not fT then
                    fT = b.sb:CreateTexture(nil, "ARTWORK", nil, 2)
                    fT:SetTexture(WHITE)
                    it.sliceFill[i] = fT
                end
                fT:ClearAllPoints()
                fT:SetPoint("TOPLEFT", b.sb, "TOPLEFT", x0, 0)
                fT:SetSize(math.max(1, (x1 - x0) * amount), innerH)
                fT:SetVertexColor(pf[1], pf[2], pf[3], pf[4] or 1)
                fT:Show()
            elseif fT then
                fT:Hide()
            end
        end
        for i = n + 1, math.max(#it.sliceBG, #it.sliceFill) do
            if it.sliceBG[i] then it.sliceBG[i]:Hide() end
            if it.sliceFill[i] then it.sliceFill[i]:Hide() end
        end
    end
    local EXTRA_NAME = { souls = "Soul Fragments", salvo = "Arcane Salvo", stagger = "Stagger", doomwinds = "Doom Winds", dominion = "Dominion of Argus" }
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
                if key == "power" then
                    local pt, token = UnitPowerType("player")
                    sp = { key = "power", name = "Power bar", cfg = s.power, pt = pt, token = token or "MANA" }
                elseif key == "mana" then
                    sp = { key = "mana", name = "Extra mana bar", cfg = s.mana, pt = 0, token = "MANA" }
                elseif key == "class" then
                    local cn, cRGB
                    if R_ and R_.ClassSample then
                        local ok, n, rgb = pcall(R_.ClassSample)
                        if ok and n then cn, cRGB = n, rgb end
                    end
                    if cn then sp = { key = "class", name = "Class resource", cfg = s.class, class = true, n = cn, rgb = cRGB } end
                elseif R_ and R_.NewExtraSample and s[key] then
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
            if sp.extra then
                stage = sp.name
                local o = it.ex[sp.key]
                if not o then
                    o = R_.NewExtraSample(sp.key, fr)
                    it.ex[sp.key] = o
                end
                -- (the object is laid out at its scaled size here; what it draws tells the stack its height)
                if o then
                    local dw, dh = R_.StyleExtraSample(o, sp.key, sp.w, sp.h)
                    sp.o, sp.dw, sp.dh = o, tonumber(dw), tonumber(dh)
                end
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
            local innerW = w - 2 * bpx
            local fontSize = math.max(8, math.min(s.fontSize or 12, h))
            if sp.extra then
                -- an extra bar: Resources draws it, the sample places it (centred) and fills it
                it.bar.frame:Hide()
                it.box:Hide()
                HideHits(it)
                if it.textHit then it.textHit:Hide() end
                for key, o in pairs(it.ex) do o.anchor:SetShown(key == sp.key and sp.o ~= nil) end
                local o = sp.o
                if o then
                    o.anchor:ClearAllPoints()
                    o.anchor:SetPoint("TOPLEFT", pbox, "TOPLEFT", x, y)
                    R_.PaintExtraSample(o, sp.key, frac)
                    ExtraHit(it, sp.key, sp.name, o.anchor)
                    -- the text: the bar's own, or Doom Winds' left number (the right one follows the same offsets);
                    -- only Soul Fragments and Stagger have a position list to snap to
                    -- (Doom Winds draws its numbers in left / right: its o.text stays empty)
                    local fs = (sp.key == "doomwinds" and o.left) or o.text or o.left
                    if fs then
                        TextHit(it, sp.key, fs, o.bar or o.anchor, (sp.key == "souls" or sp.key == "salvo" or sp.key == "stagger") and ResPowerPos or nil)
                    end
                else
                    HideExtras(it)
                end
            elseif not sp.class then
                local mx = PlainMax(sp.pt)
                local v = frac * mx
                local base = cfg.color or { 0.3, 0.65, 1, 1 }
                if cfg.colorByType and R_ and R_.PowerRGB then
                    local r, g, b2 = R_.PowerRGB(sp.token, sp.pt)
                    base = { r, g, b2, 1 }
                end
                local col = Colour(sp.key, cfg, base, v, mx, 1)
                local b = it.bar
                it.box:Hide()
                HideHits(it)
                Marks(it.lines, it.lineHost, {}, 1)
                Marks(it.divs, b.over, {}, 1)
                HideSlices(it)
                for _, sg in ipairs(it.segs) do sg.frame:Hide() end
                StyleBar(b, s, w, h, bpx)
                b.frame:SetParent(fr)
                b.frame:ClearAllPoints()
                b.frame:SetPoint("TOPLEFT", pbox, "TOPLEFT", x, y)
                b.frame:Show()
                b.sb:SetValue(frac)
                b.sb:SetStatusBarColor(col[1], col[2], col[3], col[4] or 1)
                SetText(b.text, s, fontSize, PowerText(cfg, sp.token, v, mx, frac), cfg.textPos, b.sb, cfg.textX, cfg.textY)
                TextHit(it, sp.key, b.text, b.sb, ResPowerPos)
                Marks(it.plines, b.over, Lines(cfg, mx, 1, innerW, frac), h - 2 * bpx)
                it.boxText:SetText("")
            else
                -- the class resource: whole points, partial for a spec with a display mod (Destruction)
                local cpt = R_ and R_.ClassPower and R_.ClassPower()
                local n, mod = sp.n, 1
                if cpt and R_.Segments then
                    local ok, nn, mm = pcall(R_.Segments, cpt)
                    if ok and type(mm) == "number" and mm >= 1 then mod = mm end
                    if ok and type(nn) == "number" then n = nn end
                end
                -- (amt: the sample amount in points. Not `x`: that is the bar's centred left offset)
                local amt = frac * n * mod
                if mod == 1 then amt = math.floor(amt + 0.0001) end
                local pts = amt / mod
                local col = Colour("class", cfg, sp.rgb and { sp.rgb[1], sp.rgb[2], sp.rgb[3], 1 } or { 1, 0.82, 0.2, 1 }, amt, n, mod)
                local look = (R_ and R_.ClassLook and R_.ClassLook()) or "segments"
                -- per-point colours (T-211): { [i] = { fill, bg } } from Resources.PointColours; while
                -- "Buff up" is on the buffs of the class rules count as up
                local pcs
                if R_ and R_.PointColours then
                    local up = {}
                    if S.buffOn then
                        local key = ResClassKey()
                        local ptab = key and type(cfg.points) == "table" and cfg.points[key]
                        for _, r in ipairs(ptab and type(ptab.rules) == "table" and ptab.rules or {}) do
                            if r.buff and not r.off then up[#up + 1] = r.buff; up[r.buff] = true end
                        end
                    end
                    local okP, res = pcall(R_.PointColours, cfg, n, mod, amt, up)
                    if okP and type(res) == "table" then pcs = res end
                end
                local function PC(i)
                    local e = pcs and pcs[i]
                    if type(e) ~= "table" then return nil, nil end
                    return e.fill or e[1], e.bg or e[2]
                end
                it.bar.frame:Hide()
                Marks(it.plines, it.bar.over, {}, 1)
                it.bar.text:SetText("")
                it.box:ClearAllPoints()
                it.box:SetPoint("TOPLEFT", pbox, "TOPLEFT", x, y)
                it.box:SetSize(w, h)
                it.box:Show()
                -- lines as Resources.lua places them: inside the border in the one-bar look, over the
                -- whole row (no inset) in segments
                local lw, lx, ly, lh = w, 0, 0, h
                if look == "bar" then
                    lw, lx, ly, lh = innerW, bpx, bpx, h - 2 * bpx
                end
                if look == "bar" then
                    HideHits(it)         -- (the one-bar look has no single points to click)
                    for _, sg in ipairs(it.segs) do sg.frame:Hide() end
                    local b = it.bar
                    StyleBar(b, s, w, h, bpx)
                    b.frame:SetParent(it.box)
                    b.frame:ClearAllPoints()
                    b.frame:SetPoint("TOPLEFT")
                    b.frame:Show()
                    b.sb:SetValue(math.max(0, math.min(1, pts / n)))
                    b.sb:SetStatusBarColor(col[1], col[2], col[3], col[4] or 1)
                    b.text:SetText("")
                    Slices(it, b, n, innerW, h - 2 * bpx, pts, PC)
                    local dw = math.max(1, math.floor((cfg.dividerWidth or 1) * k + 0.5))
                    local dc = cfg.dividerColor or { 0, 0, 0, 1 }
                    local divs = {}
                    for d = 1, n - 1 do
                        divs[d] = { math.floor(innerW * d / n + 0.5) - math.floor(dw / 2), dw, dc }
                    end
                    Marks(it.divs, b.over, divs, h - 2 * bpx)
                else
                    it.bar.frame:Hide()
                    HideSlices(it)
                    Marks(it.divs, it.bar.over, {}, 1)
                    local canPoint = ResClassKey() ~= nil
                    local gap = math.max(0, math.floor((cfg.gap or 0) * kw + 0.5))
                    local shared = gap == 0
                    local segW = shared and (w + (n - 1) * bpx) / n or (w - gap * (n - 1)) / n
                    local step = shared and (segW - bpx) or (segW + gap)
                    for j = 1, n do
                        local sg = it.segs[j]
                        if not sg then
                            sg = MakeBar(it.box)
                            it.segs[j] = sg
                        end
                        StyleBar(sg, s, segW, h, bpx)
                        sg.frame:SetParent(it.box)
                        sg.frame:ClearAllPoints()
                        sg.frame:SetPoint("TOPLEFT", (j - 1) * step, 0)
                        sg.frame:Show()
                        sg.sb:SetValue(math.max(0, math.min(1, pts - (j - 1))))
                        sg.sb:SetStatusBarColor(col[1], col[2], col[3], col[4] or 1)
                        local pf, pb = PC(j)
                        if pf then sg.sb:SetStatusBarColor(pf[1], pf[2], pf[3], pf[4] or 1) end
                        if pb then sg.bg:SetVertexColor(pb[1], pb[2], pb[3], pb[4] or 1) end
                        sg.text:SetText("")
                        if canPoint then PointHit(it, j, sg) elseif it.hits[j] then it.hits[j]:Hide() end
                    end
                    for j = n + 1, #it.segs do it.segs[j].frame:Hide() end
                    for j = n + 1, #it.hits do
                        if it.hovHit == it.hits[j] then ClearHover(it) end
                        it.hits[j]:Hide()
                    end
                end
                Marks(it.lines, it.lineHost, Lines(cfg, n, mod, lw, pts / n), lh, lx, ly)
                SetText(it.boxText, s, math.max(8, math.min(cfg.fontSize or s.fontSize or 12, h + 6)),
                    cfg.showText and tostring(math.floor(pts + 0.0001)) or "", cfg.textPos, it.box, cfg.textX, cfg.textY)
                TextHit(it, "class", it.boxText, it.box, ResClassPos)
            end
            y = y - (sp.dh or h) - 8
        end
        for i = #specs + 1, #items do
            HideExtras(items[i])
            HideHits(items[i])
            if items[i].textHit then items[i].textHit:Hide() end
            items[i].label:Hide()
            items[i].bar.frame:Hide()
            items[i].box:Hide()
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

-- Cast bars: the player cast bar and the GCD bar (Castbars.lua), one tab each
local function BuildCastbarsPage()
    local p = NewPage("castbars", "Cast bars", "Your cast bar and a global cooldown bar.")
    O.castTab = O.castTab or "cast"
    -- T-245: the PREVIEW box on top (like the Resources sample's); the tabs and forms sit under it
    local CAST_PV_H = 110
    local box = CreateFrame("Frame", nil, p)
    box:SetPoint("TOPLEFT", 20, -8)
    box:SetPoint("TOPRIGHT", -20, -8)
    box:SetHeight(CAST_PV_H)
    UI.Tex(box, "BACKGROUND", C.field):SetAllPoints()
    UI.Outline(box, C.line)
    UI.Text(box, "PREVIEW", 9, C.dim):SetPoint("TOPLEFT", 8, -6)
    local bar = CreateFrame("Frame", nil, p)
    bar:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -8)
    bar:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -8)
    bar:SetHeight(28)
    local line = UI.Tex(bar, "ARTWORK", C.line)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)
    local tabs, holders, x = {}, {}, 0
    for _, t in ipairs({ { "cast", "Player cast bar" }, { "gcd", "GCD bar" } }) do
        local b = CreateFrame("Button", nil, bar)
        b.text = UI.Text(b, t[2], 13, C.dim, "CENTER")
        b.text:SetPoint("CENTER", 0, 2)
        b:SetSize(b.text:GetStringWidth() + 28, 28)
        b:SetPoint("BOTTOMLEFT", x, 0)
        b.under = UI.Tex(b, "OVERLAY", C.accent)
        b.under:SetPoint("BOTTOMLEFT")
        b.under:SetPoint("BOTTOMRIGHT")
        b.under:SetHeight(2)
        b:SetScript("OnClick", function() O.castTab = t[1]; UI.RefreshAll() end)
        x = x + b:GetWidth() + 2
        local h = CreateFrame("Frame", nil, p)
        h:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", -20, -4)
        h:SetPoint("BOTTOMRIGHT")
        tabs[t[1]], holders[t[1]] = b, h
    end
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsShown() then return end
        for id, h in pairs(holders) do h:SetShown(id == O.castTab) end
        for id, b in pairs(tabs) do
            b.under:SetShown(id == O.castTab)
            b.text:SetTextColor(unpack(id == O.castTab and C.text or C.dim))
        end
    end

    local function DBc(k) return NS.db.castbars[k] end
    local function Mk(k)
        local function G(key) return function() return DBc(k)[key] end end
        -- ("cast" = Castbars.Layout + QueueSync, run once a frame by the core; the cast sample draws from the saved data)
        local function S(key) return function(v) NS.Set(DBc(k), key, v, "cast") end end
        return G, S
    end
    local SIDES3 = function() return { { "Left", "LEFT" }, { "Center", "CENTER" }, { "Right", "RIGHT" } } end
    local SIDES2 = function() return { { "Left", "LEFT" }, { "Right", "RIGHT" } } end
    local DIRS = function() return { { "Horizontal", "HORIZONTAL" }, { "Vertical", "VERTICAL" } } end

    ----------------------------------------------------------------------
    -- T-245: the live sample in the PREVIEW box: the selected tab's cast bar or GCD bar, built and
    -- painted by Castbars.lua's sample functions (plain numbers), centred and scaled down to fit.
    -- Hover outlines a piece, a click goes to its section, and the cast bar's name and time can
    -- be dragged (nameX / nameY, timerX / timerY; Shift at release snaps the side; Esc restores).
    -- Everything here is options window only: the real bars are touched only through the "cast" hint of NS.Set.
    ----------------------------------------------------------------------
    local CBm = NS.Castbars
    local pv = { objs = {}, hits = {}, tickHits = {}, t = 0, paintAcc = 0, styleAcc = 0 }
    local txt = {}                         -- text drag state
    local TXT_PX2 = 25
    local watcher = CreateFrame("Frame")   -- its OnUpdate only runs while a button is held
    local function Cfg(tab) return NS.db and NS.db.castbars and NS.db.castbars[tab] end

    local hover = CreateFrame("Frame", nil, box)
    hover:SetFrameLevel(box:GetFrameLevel() + 200)
    hover:EnableMouse(false)
    UI.Tex(hover, "BACKGROUND", C.accentSoft):SetAllPoints()
    UI.Outline(hover, C.accent)
    hover:Hide()
    local function ClearHover(h)
        if h and pv.hovered ~= h then return end
        local was = pv.hovered
        pv.hovered = nil
        hover:Hide()
        if was and GameTooltip:IsShown() and GameTooltip:GetOwner() == was then GameTooltip:Hide() end
    end
    local function ShowHover(h)
        if txt.drag then return end
        local def, o = h.def, h.obj
        local to = def.hoverTo and def.hoverTo(o) or h
        pv.hovered = h
        hover:ClearAllPoints()
        hover:SetPoint("TOPLEFT", to, "TOPLEFT", -1, 1)
        hover:SetPoint("BOTTOMRIGHT", to, "BOTTOMRIGHT", 1, -1)
        hover:Show()
        GameTooltip:SetOwner(h, "ANCHOR_TOP")
        GameTooltip:SetText(def.text and (def.tip .. " — drag to move (Shift: snap)") or def.tip, 1, 1, 1)
        GameTooltip:Show()
    end

    -- the text drag (the same behaviour as the Resources sample's): live X / Y, Shift snaps the side
    local function TextWrite(d, x, y, side, done)
        local cfg = d.cfg
        NS.Set(cfg, d.def.fx, x, "cast")
        NS.Set(cfg, d.def.fy, y, "cast")
        if side then NS.Set(cfg, d.def.side, side, "cast") end
        local now = GetTime()
        if done or now - (txt.at or 0) >= 0.05 then
            txt.at = now
            UI.RefreshAll()
        end
    end
    local function SpotXY(value, region, fs)
        local l, r, b, t = region:GetLeft(), region:GetRight(), region:GetBottom(), region:GetTop()
        if not (l and r and b and t) then return end
        local w = math.max(6, fs:GetStringWidth() or 0)
        local cy = (b + t) / 2
        if value == "LEFT" then return l + 4 + w / 2, cy
        elseif value == "RIGHT" then return r - 4 - w / 2, cy end
        return (l + r) / 2, cy
    end
    local function Nearest(d)
        local es = d.hit:GetEffectiveScale()
        local cx, cy = GetCursorPosition()
        cx, cy = cx / es, cy / es
        local best, bd, bl, bx, by
        for _, e in ipairs(SIDES3()) do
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
            TextWrite(d, d.ox, d.oy, d.oside, true)
            return
        end
        if IsShiftKeyDown() then
            local value = Nearest(d)
            if value then
                TextWrite(d, 0, 0, value, true)
                return
            end
        end
        TextWrite(d, d.x, d.y, nil, true)
    end
    local function StartText(p0)
        local h = p0.hit
        local def, cfg = h.def, Cfg("cast")
        if not cfg then return end
        local ox, oy = tonumber(cfg[def.fx]) or 0, tonumber(cfg[def.fy]) or 0
        txt.drag = { hit = h, def = def, cfg = cfg, fs = def.region(h.obj), region = h.obj.sb, cx = p0.x, cy = p0.y,
            ox = ox, oy = oy, x = ox, y = oy, oside = cfg[def.side] }
        if not txt.keys then
            local k = CreateFrame("Frame", nil, box)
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
        ClearHover(h)
    end
    local function TextTick()
        local p0 = txt.press
        if not p0 then
            if not txt.drag then watcher:SetScript("OnUpdate", nil) end
            return
        end
        if not IsMouseButtonDown("LeftButton") then
            if txt.drag then EndText(false) else watcher:SetScript("OnUpdate", nil) end
            return
        end
        local x, y = GetCursorPosition()
        if not txt.drag then
            local dx, dy = x - p0.x, y - p0.y
            if dx * dx + dy * dy <= TXT_PX2 then return end
            StartText(p0)
            if not txt.drag then return end
        end
        local d = txt.drag
        local es = d.hit:GetEffectiveScale()
        if not (es and es > 0) then return end
        local nx = math.max(-100, math.min(100, math.floor(d.ox + (x - d.cx) / es + 0.5)))
        local ny = math.max(-50, math.min(50, math.floor(d.oy + (y - d.cy) / es + 0.5)))
        if nx ~= d.x or ny ~= d.y then
            d.x, d.y = nx, ny
            TextWrite(d, nx, ny, nil, false)
        end
        local tip
        if IsShiftKeyDown() then
            local value, label, sx, sy = Nearest(d)
            if value then
                if not txt.dot then
                    local dot = CreateFrame("Frame", nil, box)
                    dot:SetSize(9, 9)
                    dot:EnableMouse(false)
                    UI.Tex(dot, "OVERLAY", C.accent):SetAllPoints()
                    txt.dot = dot
                end
                local dot, region = txt.dot, d.region
                dot:SetFrameLevel(box:GetFrameLevel() + 220)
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

    -- the pieces of each tab: where a click goes (section or row title, found by tab), the hit frame's
    -- region, and which are texts (draggable). level: stacking of the hit frames.
    local function Edge(which)
        return { key = "edge" .. which, tip = "Border", target = "Border", level = 2, edge = which,
            region = function(o) return o.anchor end, shown = function(o, s) return s.border == true end }
    end
    local DEFS = {
        cast = {
            { key = "sb", tip = "Fill", target = "Fill", level = 0, region = function(o) return o.sb end },
            Edge("top"), Edge("bottom"), Edge("left"), Edge("right"),
            { key = "icon", tip = "Spell icon", target = "Spell icon", level = 3, region = function(o) return o.icon end },
            { key = "lat", tip = "Latency", target = "Latency", level = 4, region = function(o) return o.latency end },
            { key = "spark", tip = "Spark", target = "Spark", level = 5, pad = 3, region = function(o) return o.spark end },
            { key = "gcd", tip = "Global cooldown mark", target = "Where the global cooldown ends", level = 5, pad = 3,
                region = function(o) return o.gcdLine end },
            { key = "name", tip = "Spell name", target = "Spell name", level = 7, pad = 4, text = true,
                fx = "nameX", fy = "nameY", side = "nameSide", region = function(o) return o.name end },
            { key = "time", tip = "Time", target = "Time", level = 7, pad = 4, text = true,
                fx = "timerX", fy = "timerY", side = "timerSide", region = function(o) return o.time end },
        },
        gcd = {
            { key = "sb", tip = "Fill", target = "Fill", level = 0, region = function(o) return o.sb end },
            Edge("top"), Edge("bottom"), Edge("left"), Edge("right"),
            { key = "spark", tip = "Spark", target = "Spark", level = 5, pad = 3, region = function(o) return o.spark end },
        },
    }
    local function Jump(tab, target) O.GoTo("castbars", tab, target) end

    -- the frame over one piece (made once, parented to the sample's holder so it scales with it)
    local function MakeHit(tab, o, def, region)
        local h = CreateFrame("Frame", nil, o.holder)
        h:EnableMouse(true)
        h:SetFrameLevel(o.holder:GetFrameLevel() + 60 + (def.level or 0))
        h.def, h.obj, h.tab = def, o, tab
        local pad = def.pad or 0
        h:ClearAllPoints()
        if def.edge then
            local t = math.max(3, (tonumber(Cfg(tab) and Cfg(tab).borderSize) or 1) + 2)
            if def.edge == "top" then
                h:SetPoint("TOPLEFT", region, "TOPLEFT"); h:SetPoint("TOPRIGHT", region, "TOPRIGHT"); h:SetHeight(t)
            elseif def.edge == "bottom" then
                h:SetPoint("BOTTOMLEFT", region, "BOTTOMLEFT"); h:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT"); h:SetHeight(t)
            elseif def.edge == "left" then
                h:SetPoint("TOPLEFT", region, "TOPLEFT", 0, -t); h:SetPoint("BOTTOMLEFT", region, "BOTTOMLEFT", 0, t); h:SetWidth(t)
            else
                h:SetPoint("TOPRIGHT", region, "TOPRIGHT", 0, -t); h:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 0, t); h:SetWidth(t)
            end
        else
            h:SetPoint("TOPLEFT", region, "TOPLEFT", -pad, pad)
            h:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", pad, -pad)
        end
        h:SetScript("OnEnter", function(frame) ShowHover(frame) end)
        h:SetScript("OnLeave", function(frame) ClearHover(frame) end)
        if def.text then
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
                local p0 = txt.press
                txt.press = nil
                watcher:SetScript("OnUpdate", nil)
                if p0 and p0.hit == frame and frame:IsMouseOver() then Jump(tab, def.target) end
            end)
        else
            h:SetScript("OnMouseUp", function(frame, button)
                if button == "LeftButton" and frame:IsMouseOver() then Jump(tab, def.target) end
            end)
        end
        return h
    end

    local function Sample(tab)
        local o = pv.objs[tab]
        if o ~= nil then return o or nil end
        local mk
        if CBm then
            if tab == "cast" then mk = CBm.NewCastSample else mk = CBm.NewGCDSample end
        end
        local holder = CreateFrame("Frame", nil, box)
        holder:SetSize(1, 1)
        o = mk and mk(holder) or nil
        if not o then
            holder:Hide()
            pv.objs[tab] = false
            return nil
        end
        o.holder = holder
        pv.objs[tab] = o
        pv.hits[tab] = {}
        for _, def in ipairs(DEFS[tab]) do
            local region = def.region(o)
            if region then pv.hits[tab][#pv.hits[tab] + 1] = MakeHit(tab, o, def, region) end
        end
        return o
    end

    -- lay the selected tab's sample out from the settings, centred and (only ever) scaled down
    local function Place(tab)
        local o = Sample(tab)
        if not o then return end
        local W, H, left, top
        if tab == "cast" then W, H, left, top = CBm.StyleCastSample(o)
        else W, H = CBm.StyleGCDSample(o); left, top = 0, 0 end
        if not W then return end
        local aw, ah = box:GetWidth() - 24, box:GetHeight() - 30
        local fit = (aw > 0 and ah > 0) and math.min(1, aw / math.max(1, W), ah / math.max(1, H)) or 1
        fit = math.max(0.2, fit)
        o.holder:SetScale(fit)
        o.holder:SetSize(math.max(1, W), math.max(1, H))
        o.holder:ClearAllPoints()
        o.holder:SetPoint("CENTER", box, "CENTER", 0, -6 / fit)
        o.anchor:ClearAllPoints()
        o.anchor:SetPoint("TOPLEFT", o.holder, "TOPLEFT", left or 0, -(top or 0))
    end
    -- hit frames only for the pieces that are shown now
    local function SyncHits(tab)
        local o, list, s = pv.objs[tab], pv.hits[tab], Cfg(tab)
        if not (o and list and s) then return end
        for _, h in ipairs(list) do
            local def = h.def
            local region = def.region(o)
            local on = region ~= nil and region:IsShown() == true
            if on and def.shown then on = def.shown(o, s) end
            if on and def.text then on = (region:GetText() or "") ~= "" end
            h:SetShown(on)
            if not on and pv.hovered == h then ClearHover(h) end
        end
        if tab == "cast" then
            -- the channel ticks: a hit frame each, made on demand
            local ticks = o.ticks or {}
            for k = 1, math.max(#ticks, #pv.tickHits) do
                local th = pv.tickHits[k]
                local tex = ticks[k]
                if tex and not th then
                    th = MakeHit("cast", o, { key = "tick" .. k, tip = "Channel tick", target = "Marks on the bar", level = 5,
                        pad = 3, region = function(oo) return oo.ticks and oo.ticks[k] end }, tex)
                    pv.tickHits[k] = th
                end
                if th then
                    th:SetShown(tex ~= nil and tex:IsShown() == true)
                    if not (tex and tex:IsShown()) and pv.hovered == th then ClearHover(th) end
                end
            end
        end
    end
    local function Restyle()
        local tab = O.castTab
        for t, o in pairs(pv.objs) do
            if o then o.holder:SetShown(t == tab) end
        end
        Place(tab)
        SyncHits(tab)
    end
    -- the animation: a cast fills over 2.5 s then rests 0.4 s; with channel colour or ticks on, every
    -- second loop is a channel (drains); the GCD bar runs a 1.5 s loop
    local CAST_LOOP, CAST_FILL = 2.9, 2.5
    local function Paint()
        local tab = O.castTab
        local o = pv.objs[tab]
        if not o then return end
        if tab == "cast" then
            local s = Cfg("cast") or {}
            local idx = math.floor(pv.t / CAST_LOOP)
            local frac = math.min(1, (pv.t - idx * CAST_LOOP) / CAST_FILL)
            local kind = ((s.channelColorOn or s.ticks) and idx % 2 == 1) and "channel" or "cast"
            CBm.PaintCastSample(o, frac, kind)
        else
            CBm.PaintGCDSample(o, (pv.t % 1.5) / 1.5)
        end
    end
    -- only while the page is shown (a hidden frame runs no OnUpdate)
    box:SetScript("OnUpdate", function(_, dt)
        if pv.failed then return end
        pv.t = pv.t + dt
        pv.styleAcc, pv.paintAcc = pv.styleAcc + dt, pv.paintAcc + dt
        local ok, err = pcall(function()
            if pv.styleAcc >= 0.1 then
                pv.styleAcc = 0
                Restyle()                   -- (a slider drag changes settings without a refresh)
            end
            if pv.paintAcc >= 1 / 30 then
                pv.paintAcc = 0
                Paint()
            end
        end)
        if not ok then
            pv.failed = true                -- (one report, then the preview stands still)
            NS.Error("options", "Cast bars preview: " .. tostring(err))
        end
    end)
    box:HookScript("OnHide", function()
        ClearHover()
        if txt.drag then EndText(false) else txt.press = nil; watcher:SetScript("OnUpdate", nil) end
    end)
    UI.refreshers[#UI.refreshers + 1] = function()
        if not p:IsShown() then return end
        local ok, err = pcall(Restyle)
        if not ok then NS.Error("options", "Cast bars preview: " .. tostring(err)) end
    end

    local function Matching(id) return NS.Unlock.Matching(id) end
    local function Anchored(k)
        -- (the worked-out place: the GCD bar that follows the cast bar has { auto = true } saved)
        local pos = (k == "cast") and NS.Castbars.CastPos() or NS.Castbars.GCDPos()
        local rel = pos and pos.relTo
        return rel ~= nil and rel ~= "UIParent"
    end
    local function SizeRows(f, k, id, G, S, on)
        f:Row("Width", Slider(20, 800, 1, G("width"), S("width")), function() return on() and not Matching(id) end)
        f:Row("Height", Slider(2, 80, 1, G("height"), S("height")), on)
        f:Row("Match the anchor's width", Toggle(function() return Matching(id) end, function(v) NS.Unlock.SetMatch(id, v) end),
            function() return on() and Anchored(k) end)
        f:Row("Width offset", Slider(-50, 50, 1, function()
            local m = DBc(k).match
            return (m and m.adjust) or 0
        end, function(v) NS.Unlock.SetMatch(id, nil, v) end), function() return on() and Matching(id) end)
    end
    local function FillRows(f, G, S, on)
        f:Row("Fill texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", G("texture"), S("texture"), function() return G("color")() end)
        end, nil, true)
        f:Row("Class color", Toggle(G("classColor"), S("classColor")), on)
        f:Row("Fill color", Swatch(G("color"), S("color"), true), function() return on() and not G("classColor")() end)
        f:Row("Fill opacity", Slider(0.1, 1, 0.05, G("fillAlpha"), S("fillAlpha")), on)
        f:Row("Spark", Toggle(G("spark"), S("spark")), on)
        f:Row("Gradient", Toggle(G("gradient"), S("gradient")), on)
        f:Row("Gradient to", Swatch(G("gradientColor"), S("gradientColor"), true), function() return on() and G("gradient")() end)
        f:Row("Gradient direction", Drop(DIRS, G("gradientDir"), S("gradientDir")), function() return on() and G("gradient")() end)
        f:Row("Background texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", G("bgTexture"), S("bgTexture"), function() return { 0.55, 0.57, 0.62 } end)
        end, nil, true)
        f:Row("Background color", Swatch(G("bgColor"), S("bgColor"), true), on)
        f:Section("Border")
        f:Row("Border", Toggle(G("border"), S("border")), on)
        f:Row("Border color", Swatch(G("borderColor"), S("borderColor"), true), function() return on() and G("border")() end)
        f:Row("Border size (pixels)", Slider(1, 6, 1, G("borderSize"), S("borderSize")), function() return on() and G("border")() end)
    end

    -- Player cast bar
    do
        local f = FormIn(holders.cast, "castbars", "cast", 6, 20, FORM_W)
        local G, S = Mk("cast")
        local function On() return DBc("cast").enabled end
        f:Section("Cast bar")
        f:Row("Show the cast bar", Toggle(G("enabled"), S("enabled")))
        f:Row("Keep Blizzard's cast bar too", Toggle(G("keepBlizzard"), S("keepBlizzard")), On)
        f:Row("Keep it shown between casts", Toggle(G("alwaysShow"), S("alwaysShow")), On)
        f:Note(function()
            return "While this cast bar is on, Blizzard's is hidden (no /reload needed either way). Frame name for other addons: MyAuraBars_CastBar."
        end)
        f:Section("Size")
        SizeRows(f, "cast", "res:cast", G, S, On)
        f:Section("Fill")
        FillRows(f, G, S, On)
        f:Section("Spell icon")
        f:Row("Show the icon", Toggle(G("showIcon"), S("showIcon")), On)
        local function IconOn() return On() and G("showIcon")() end
        f:Row("Icon on the right", Toggle(G("iconRight"), S("iconRight")), IconOn)
        f:Row("Line between icon and bar", Toggle(G("iconDivider"), S("iconDivider")),
            function() return IconOn() and (G("iconSize")() or 0) <= 0 end)
        f:Row("Icon size (0 = inside the bar)", Slider(0, 80, 1, G("iconSize"), S("iconSize")), IconOn)
        f:Row("Icon offset X", Slider(-50, 50, 1, G("iconX"), S("iconX")), IconOn)
        f:Row("Icon offset Y", Slider(-50, 50, 1, G("iconY"), S("iconY")), IconOn)
        f:Section("Spell name")
        f:Row("Show the name", Toggle(G("showName"), S("showName")), On)
        local function NameOn() return On() and G("showName")() end
        f:Row("Position", Drop(SIDES3, G("nameSide"), S("nameSide")), NameOn)
        f:Row("Size", Slider(6, 32, 1, G("nameSize"), S("nameSize")), NameOn)
        f:Row("Offset X", Slider(-100, 100, 1, G("nameX"), S("nameX")), NameOn)
        f:Row("Offset Y", Slider(-50, 50, 1, G("nameY"), S("nameY")), NameOn)
        f:Row("Color", Swatch(G("nameColor"), S("nameColor"), true), NameOn)
        f:Row("Show the rank", Toggle(G("showRank"), S("showRank")), NameOn)
        f:Row("Shrink long names to fit", Toggle(G("fitName"), S("fitName")), NameOn)
        f:Section("Time")
        f:Row("Show the time", Toggle(G("showTimer"), S("showTimer")), On)
        local function TimeOn() return On() and G("showTimer")() end
        f:Row("Position", Drop(SIDES3, G("timerSide"), S("timerSide")), TimeOn)
        f:Row("Size", Slider(6, 32, 1, G("timerSize"), S("timerSize")), TimeOn)
        f:Row("Offset X", Slider(-100, 100, 1, G("timerX"), S("timerX")), TimeOn)
        f:Row("Offset Y", Slider(-50, 50, 1, G("timerY"), S("timerY")), TimeOn)
        f:Row("Color", Swatch(G("timerColor"), S("timerColor"), true), TimeOn)
        f:Row("Show the total (1.2 / 2.5)", Toggle(G("totalTime"), S("totalTime")), TimeOn)
        f:Section("Font")
        f:Row("Font", function(cell) return UI.MediaPicker(cell, 300, "font", G("font"), S("font")) end, nil, true)
        f:Row("Outline", Drop(OUTLINES, G("outline"), S("outline")), On)
        f:Section("Colors by cast")
        f:Row("Own color for channels", Toggle(G("channelColorOn"), S("channelColorOn")), On)
        f:Row("Channel color", Swatch(G("channelColor"), S("channelColor"), true), function() return On() and G("channelColorOn")() end)
        f:Row("Own color when it can't be interrupted", Toggle(G("lockedColorOn"), S("lockedColorOn")), On)
        f:Row("Uninterruptible color", Swatch(G("lockedColor"), S("lockedColor"), true), function() return On() and G("lockedColorOn")() end)
        f:Row("Gray while the target is out of range", Toggle(G("rangeGray"), S("rangeGray")), On)
        f:Row("Empowered spells: red to green by stage", Toggle(G("empowerColors"), S("empowerColors")), On)
        f:Section("Marks on the bar")
        f:Row("Channel ticks", Toggle(G("ticks"), S("ticks")), On)
        f:Row("Tick color", Swatch(G("tickColor"), S("tickColor"), true), function() return On() and G("ticks")() end)
        f:Row("Mark the last tick", Toggle(G("lastTick"), S("lastTick")), function() return On() and G("ticks")() end)
        f:Row("Last tick color", Swatch(G("lastTickColor"), S("lastTickColor"), true), function() return On() and G("ticks")() and G("lastTick")() end)
        f:Row("Your tick counts (spellID=ticks, ...)", function(cell)
            return UI.Edit(cell, 220, function() return NS.Castbars.TicksToText(DBc("cast").tickCounts) end,
                function(v) NS.Set(DBc("cast"), "tickCounts", NS.Castbars.TextToTicks(v), "cast") end)
        end, function() return On() and G("ticks")() end, true)
        f:Note(function() return "About 25 channels are built in, talents included (Castigation, Azure Celerity, Amplification, Quick Draw). Add or override one here as spellID=hits, e.g. 234153=6. Empowered spells always show their stages." end)
        f:Row("Where the global cooldown ends", Toggle(G("gcdLine"), S("gcdLine")), On)
        f:Row("GCD line color", Swatch(G("gcdLineColor"), S("gcdLineColor"), true), function() return On() and G("gcdLine")() end)
        f:Section("Latency")
        f:Row("Show latency", Toggle(G("latency"), S("latency")), On)
        f:Row("Latency color", Swatch(G("latencyColor"), S("latencyColor"), true), function() return On() and G("latency")() end)
        f:Row("Latency in ms", Toggle(G("latencyText"), S("latencyText")), function() return On() and G("latency")() end)
        f:Section("Crafting")
        f:Row("Time counts the whole batch", Toggle(G("craftTotal"), S("craftTotal")), On)
        f:Row("One bar for the whole batch", Toggle(G("craftMerge"), S("craftMerge")), On)
        f:Buttons({
            { "Unlock to move it", function() NS.Display.SetLocked(false); UI.RefreshAll() end, nil, 150 },
            { "Reset position", function()
                NS.Set(DBc("cast"), "pos", { auto = true }, "cast")
            end, nil, 130 },
        })
        f:Finish()
    end

    -- GCD bar
    do
        local f = FormIn(holders.gcd, "castbars", "gcd", 6, 20, FORM_W)
        local G, S = Mk("gcd")
        local function On() return DBc("gcd").enabled end
        f:Section("GCD bar")
        f:Row("Show the GCD bar", Toggle(G("enabled"), S("enabled")))
        f:Row("Keep it shown between GCDs", Toggle(G("alwaysShow"), S("alwaysShow")), On)
        f:Row("Only in instances", Toggle(G("instanceOnly"), S("instanceOnly")), On)
        f:Row("Only for instant spells (hide while casting)", Toggle(G("instantOnly"), S("instantOnly")), On)
        f:Note(function() return "Frame name for other addons: MyAuraBars_GCDBar." end)
        f:Section("Size and direction")
        SizeRows(f, "gcd", "res:gcd", G, S, On)
        f:Row("Orientation", Drop(function()
            return { { "Horizontal", "HORIZONTAL" }, { "Vertical, filling up", "VERTICAL_UP" }, { "Vertical, filling down", "VERTICAL_DOWN" } }
        end, G("orientation"), S("orientation"), 200), On)
        f:Row("Start full and empty out", Toggle(G("deplete"), S("deplete")), On)
        f:Row("Frame strata", Drop(function()
            return { { "Low", "LOW" }, { "Medium", "MEDIUM" }, { "High", "HIGH" }, { "Dialog", "DIALOG" } }
        end, G("strata"), S("strata")), On)
        f:Section("Fill")
        FillRows(f, G, S, On)
        f:Buttons({
            { "Unlock to move it", function() NS.Display.SetLocked(false); UI.RefreshAll() end, nil, 150 },
            { "Reset position", function()
                NS.Set(DBc("gcd"), "pos", NS.CopyTable(NS.DEFAULTS.castbars.gcd.pos), "cast")
            end, nil, 130 },
            -- (Reset can drop the bar on top of the icons: this puts it back above the cast bar)
            { "Above the cast bar", function()
                NS.Set(DBc("gcd"), "pos", { auto = true }, "cast")
            end, nil, 150 },
        })
        f:Finish()
    end
end


local function BuildProfilesPage()
    local p = NewPage("profiles", "Profiles",
        "Each profile has its own groups, auras and looks. Every character picks one; copy auras between specs, export or import.")
    local f = FormIn(p, "profiles", nil, 10, 20, FORM_W)
    f:Section("Profile")
    f:Row("This character's profile", Drop(function()
        local out = {}
        for _, name in ipairs(NS.ProfileList()) do out[#out + 1] = { name, name } end
        return out
    end, function() return NS.ProfileName() end, function(v) NS.SetProfile(v) end, 200), nil, true)
    f:Note(function()
        local users = NS.ProfileUsers(NS.ProfileName())
        return ("Used by: %s"):format(#users > 0 and table.concat(users, ", ") or "-")
    end)
    f:Buttons({
        { "New (empty)", function() AskName("new", nil, "Name of the new, empty profile:") end, nil, 120, "accent" },
        { "Copy as new", function()
            AskName("copy", NS.ProfileName(), ("Name of the new profile (a copy of %s):"):format(NS.ProfileName()))
        end, nil, 120 },
        { "Rename", function() AskName("rename", NS.ProfileName(), "New name for this profile:") end, nil, 90 },
        { "Reset", function()
            Confirm("Reset profile", ("Reset the profile \"%s\"? Its groups and auras are deleted."):format(NS.ProfileName()),
                NS.ResetProfile, "Reset")
        end, nil, 80 },
    })
    f:Row("Copy everything from", function(cell)
        return UI.MenuButton(cell, 180, "Pick a profile...", function(root)
            local any = false
            for _, name in ipairs(NS.ProfileList()) do
                if name ~= NS.ProfileName() then
                    any = true
                    root:CreateButton(name, function()
                        Confirm("Copy from a profile", ("Replace everything in \"%s\" with a copy of \"%s\"?"):format(NS.ProfileName(), name),
                            function() NS.CopyProfileFrom(name) end, "Replace")
                    end)
                end
            end
            if not any then root:CreateTitle("No other profiles") end
        end)
    end)
    f:Row("Delete a profile", function(cell)
        return UI.MenuButton(cell, 180, "Pick a profile...", function(root)
            local any = false
            for _, name in ipairs(NS.ProfileList()) do
                if name ~= NS.ProfileName() then
                    any = true
                    root:CreateButton(name, function()
                        Confirm("Delete profile", ("Delete the profile \"%s\"? Characters using it go back to Default."):format(name),
                            function() NS.DeleteProfile(name) end, "Delete")
                    end)
                end
            end
            if not any then root:CreateTitle("No other profiles (the active one can't be deleted)") end
        end)
    end)
    f:Section("Copy between specs")
    f:Row("Copy all of this spec's auras to", function(cell)
        return UI.MenuButton(cell, 180, "Pick a spec...", function(root)
            for _, s in ipairs(NS.SpecList()) do
                if s.tag ~= Spec() then
                    root:CreateButton(s.name, function()
                        local n = NS.CopyAllBars(Spec(), s.tag)
                        NS.Print(("%d auras copied to %s"):format(n, s.name))
                    end)
                end
            end
        end)
    end, nil, true)
    ------------------------------------------------------------------------
    -- Share: export / import, one at a time
    ------------------------------------------------------------------------
    f:Section("Share: export / import")
    local share = { mode = "export", what = "spec", looks = true, style = "current" }
    local panes = {}
    local tabs = {}
    f:Block(34, function(fr, w)
        local function Seg(id, text, x, segW)
            local b = CreateFrame("Button", nil, fr)
            b:SetSize(segW, 30)
            b:SetPoint("TOPLEFT", x, 0)
            b.bg = UI.Tex(b, "BACKGROUND", C.card)
            b.bg:SetAllPoints()
            b.outline = UI.Outline(b, C.edge)
            b.text = UI.Text(b, text, 13, C.dim, "CENTER")
            b.text:SetPoint("CENTER")
            b:SetScript("OnClick", function() share.mode = id; UI.RefreshAll() end)
            tabs[id] = b
        end
        local segW = (w - 8) / 2
        Seg("export", "Export: make a string to share", 0, segW)
        Seg("import", "Import: paste a string", segW + 8, segW)
    end)
    UI.refreshers[#UI.refreshers + 1] = function()
        for id, b in pairs(tabs) do
            local on = share.mode == id
            b.bg:SetVertexColor(unpack(on and C.accentSoft or C.card))
            b.outline(on and C.accent or C.edge)
            b.text:SetTextColor(unpack(on and C.text or C.dim))
        end
        for id, pane in pairs(panes) do pane:SetShown(share.mode == id) end
    end
    local top = f.y
    local function Pane(id)
        local holder = CreateFrame("Frame", nil, f.parent)
        holder:SetPoint("TOPLEFT", 0, top)
        holder:SetWidth(FORM_W)
        panes[id] = holder
        return UI.Form(holder, FORM_W, "profiles", nil, f.scroll), holder
    end

    -- Export ---------------------------------------------------------------
    local ef, eHolder = Pane("export")
    local exArea
    local exInfo = ""
    local function ClassLabel() return NS.Profiles.ClassName(select(3, UnitClass("player"))) end
    local function MakeExport()
        local P = NS.Profiles
        local payload, perr
        if share.what == "spec" then payload = P.BuildSpec(Spec(), share.looks)
        elseif share.what == "class" then payload = P.BuildClass(share.looks)
        elseif share.what == "style" then
            payload, perr = P.BuildStyle(share.style ~= "current" and share.style or nil)
        else payload = P.BuildProfile() end
        local text, err
        if payload then text, err = P.Encode(payload) else err = perr end
        if not text then
            exInfo = "|cffff6060Export failed: " .. tostring(err) .. "|r"
            exArea.eb:SetText("")
            return
        end
        local title, detail = P.Summary(payload)
        exInfo = ("|cff4fc3f7%s|r  ·  %s  ·  %d characters. It's selected: press Ctrl+C to copy it."):format(title, detail, #text)
        exArea.eb:SetText(text)
        exArea.eb:SetFocus()
        exArea.eb:HighlightText()
    end
    ef:Row("What to share", function(cell)
        return UI.Dropdown(cell, 280, function()
            return {
                { "This spec: " .. NS.SpecName(Spec()), "spec" },
                { "Every " .. ClassLabel() .. " spec", "class" },
                { "The whole profile (\"" .. NS.ProfileName() .. "\", every class)", "profile" },
                { "A style (no spells: works on every class)", "style" },
            }
        end, function() return share.what end, function(v) share.what = v; exInfo = ""; exArea.eb:SetText("") end)
    end, nil, true)
    -- T-274: which style: my current setup, a saved style, or a copy of a built-in one
    ef:Row("Which style", function(cell)
        return UI.Dropdown(cell, 280, function()
            local out = { { "My current setup (this spec)", "current" } }
            if NS.Styles then
                for _, e in ipairs(NS.Styles.List()) do
                    out[#out + 1] = { e.preset and (e.name:sub(1, 1):upper() .. e.name:sub(2) .. " (copy of the built-in)") or e.name, e.name }
                end
            end
            return out
        end, function() return share.style end, function(v) share.style = v; exInfo = ""; exArea.eb:SetText("") end)
    end, function() return share.what == "style" end, true)
    ef:Row("Include the shared looks (text layout, glows)", Toggle(function() return share.what == "profile" or share.looks end,
        function(v) share.looks = v; exInfo = ""; exArea.eb:SetText("") end),
        function() return share.what ~= "profile" and share.what ~= "style" end, true)
    -- T-274: the General page's "Share..." sends a style here
    UI.refreshers[#UI.refreshers + 1] = function()
        local want = O.pendingShare
        if not want or not f.parent:IsVisible() then return end
        O.pendingShare = nil
        share.mode, share.what, share.style = "export", "style", want
        for id, pane in pairs(panes) do pane:SetShown(id == "export") end      -- (shown before the string is selected)
        MakeExport()
    end
    ef:Buttons({
        { "Create export string", MakeExport, nil, 190, "accent" },
        { "Select all", function()
            if exArea.eb:GetText() ~= "" then exArea.eb:SetFocus(); exArea.eb:HighlightText() end
        end, function() return exArea and exArea.eb:GetText() ~= "" end, 110 },
    })
    ef:Note(function()
        if exInfo ~= "" then return exInfo end
        return "Pick what to share and press Create: the string appears below, ready to copy."
    end, 30)
    ef:Block(190, function(fr, w)
        exArea = UI.TextArea(fr, w, 190, "The export string appears here.")
        exArea:SetPoint("TOPLEFT")
        -- the string is for copying: typing into it puts it back
        exArea.eb:SetScript("OnChar", function(e) MakeExport() end)
    end)
    ef:Finish()

    -- Import ---------------------------------------------------------------
    local imf = Pane("import")
    local imp = { target = "new", name = "", tag = nil, looks = true, default = true }
    local parsed, why
    local inArea
    local function Parse()
        local text = inArea.eb:GetText()
        parsed, why = NS.Profiles.Decode(text)
        if parsed then
            imp.name = NS.Profiles.SuggestName(parsed)
            if parsed.kind == "profile" and imp.target == "add" then imp.target = "new" end
            imp.looks = true
            imp.default = true
        end
        UI.RefreshAll()
    end
    imf:Block(110, function(fr, w)
        inArea = UI.TextArea(fr, w, 110, "Paste an export string here (Ctrl+V)")
        inArea:SetPoint("TOPLEFT")
        local pending
        inArea.eb:SetScript("OnTextChanged", function(e, user)
            if not user then return end
            if pending then return end
            pending = true
            C_Timer.After(0.15, function() pending = nil; Parse() end)
        end)
    end)
    -- what the string holds
    imf:Block(46, function(fr, w)
        local card = UI.Tex(fr, "BACKGROUND", C.card)
        card:SetAllPoints()
        local bar = UI.Tex(fr, "ARTWORK", C.off)
        bar:SetPoint("TOPLEFT")
        bar:SetPoint("BOTTOMLEFT")
        bar:SetWidth(3)
        local title = UI.Text(fr, "", 13, C.text)
        title:SetPoint("TOPLEFT", 14, -8)
        title:SetPoint("RIGHT", -10, 0)
        local detail = UI.Text(fr, "", 11, C.dim)
        detail:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
        detail:SetPoint("RIGHT", -10, 0)
        UI.refreshers[#UI.refreshers + 1] = function()
            if not fr:IsVisible() then return end
            if parsed then
                local t, d = NS.Profiles.Summary(parsed)
                bar:SetVertexColor(0.35, 0.85, 0.45, 1)
                title:SetText(t)
                detail:SetText(d)
            elseif why and why ~= "empty" then
                bar:SetVertexColor(unpack(C.danger))
                title:SetText("|cffff6060Can't import this|r")
                detail:SetText(why)
            else
                bar:SetVertexColor(unpack(C.off))
                title:SetText("Nothing pasted yet")
                detail:SetText("What the string holds shows here before anything changes.")
            end
        end
    end)
    local function Ready() return parsed ~= nil end
    local function IsStyle() return parsed ~= nil and parsed.kind == "style" end
    -- T-274: a style string is kept as a saved style (nothing in the profile changes)
    imf:Row("Style name", function(cell)
        return UI.Edit(cell, 220, function() return imp.name end, function(v) imp.name = v or "" end)
    end, IsStyle, true)
    imf:Row("Use it for new groups", Toggle(function() return imp.default end, function(v) imp.default = v == true end),
        IsStyle, true)
    imf:Row("Import into", function(cell)
        return UI.Dropdown(cell, 300, function()
            local out = { { "A new profile (safest: nothing of yours changes)", "new" } }
            if not (parsed and parsed.kind == "profile") then
                out[#out + 1] = { "This profile: add next to my groups", "add" }
            end
            out[#out + 1] = { "This profile: replace what it covers", "replace" }
            return out
        end, function() return imp.target end, function(v) imp.target = v end)
    end, function() return Ready() and not IsStyle() end, true)
    imf:Row("New profile's name", function(cell)
        return UI.Edit(cell, 220, function() return imp.name end, function(v) imp.name = v or "" end)
    end, function() return Ready() and not IsStyle() and imp.target == "new" end, true)
    imf:Row("Into spec", function(cell)
        return UI.Dropdown(cell, 220, function()
            local out = {}
            for _, s in ipairs(NS.SpecList()) do out[#out + 1] = { s.name, s.tag } end
            return out
        end, function() return imp.tag or Spec() end, function(v) imp.tag = v end)
    end, function() return Ready() and parsed.kind == "spec" end, true)
    imf:Row("Also take its shared looks (text layout, glows)", Toggle(function() return imp.looks end,
        function(v) imp.looks = v end),
        function() return Ready() and parsed.kind ~= "profile" and type(parsed.looks) == "table" end, true)
    imf:Note(function()
        if not parsed then return "" end
        if parsed.kind == "style" then
            return "The style is saved on this account. Your profile and groups don't change: apply it later under General > My style."
        end
        if imp.target == "new" then
            return "A new profile is made with it and this character switches to it. Your current profile stays as it is: switch back any time above."
        elseif imp.target == "add" then
            return "Its groups and auras are added next to yours; auras you already have are skipped."
        elseif parsed.kind == "profile" then
            return ("|cffffd100Everything in \"%s\" is replaced.|r"):format(NS.ProfileName())
        elseif parsed.kind == "spec" then
            return ("|cffffd100The groups and auras of %s in \"%s\" are replaced.|r"):format(NS.SpecName(imp.tag or Spec()), NS.ProfileName())
        end
        return ("|cffffd100The groups and auras of every %s spec in \"%s\" are replaced.|r"):format(ClassLabel(), NS.ProfileName())
    end, 30)
    imf:Buttons({
        { "Import", function()
            if not parsed then return end
            local opts = { target = imp.target, name = imp.name, tag = imp.tag or Spec(), looks = imp.looks,
                default = imp.default }
            if parsed.kind == "style" then
                -- (the name of a saved style asks first; presets and "none" are refused by Save)
                local name, exists = (imp.name or ""):match("^%s*(.-)%s*$"), false
                if NS.Styles then
                    for _, e in ipairs(NS.Styles.List()) do
                        if not e.preset and e.name == name then exists = true end
                    end
                end
                local function GoStyle()
                    local ok, msg = NS.Profiles.Import(parsed, opts)
                    NS.Print(msg)
                    if ok then
                        inArea.eb:SetText("")
                        parsed, why = nil, nil
                        UI.RefreshAll()
                    end
                end
                if exists then
                    Confirm("Replace style?", "A style called \"" .. name .. "\" exists. Replace it with the imported one?", GoStyle, "Replace")
                else
                    GoStyle()
                end
                return
            end
            local function Go()
                local ok, msg = NS.Profiles.Import(parsed, opts)
                NS.Print(msg)
                if ok then
                    inArea.eb:SetText("")
                    parsed, why = nil, nil
                    UI.RefreshAll()
                end
            end
            if imp.target == "replace" then
                Confirm("Replace", "Replace part of \"" .. NS.ProfileName() .. "\" with the import? This can't be undone.", Go, "Replace")
            else
                Go()
            end
        end, Ready, 140, "accent" },
        { "Clear", function() inArea.eb:SetText(""); parsed, why = nil, nil end, nil, 90 },
    })
    imf:Finish()

    -- the page is as tall as the taller pane
    f.y = top - math.max(eHolder:GetHeight(), panes.import:GetHeight()) - 10
    f:Finish()
end

-- "My style" (T-270): the account's saved styles (UI/Styles.lua, NS.Styles). Which style new groups
-- start from, save this spec's setup as a style, and apply / undo / delete one. Out of combat only.
-- Nothing is saved here that Styles.lua doesn't already keep (no new saved keys).
local function BuildStyleSection(f)
    local S = NS.Styles
    if not S then return end
    O.styleMsg = ""
    local function Say(text, bad)
        O.styleMsg = bad and ("|cffff8080" .. text .. "|r") or ("|cff55ff55" .. text .. "|r")
    end
    local function Why(why)
        if why == "in combat" then return "Not in combat. Try again when it ends." end
        if why == "the profile changed" then return "The profile changed since, so there is nothing to put back." end
        return "Couldn't do that now (" .. tostring(why) .. ")."
    end
    local function Label(e)
        if e.preset then return e.name:sub(1, 1):upper() .. e.name:sub(2) .. " (built-in)" end
        return e.name
    end
    local sel                                   -- the style picked in the "Style" row (nil: Clean)
    local function Sel()
        for _, e in ipairs(S.List()) do if e.name == sel then return e end end
        sel = nil
        return S.List()[1]
    end
    local makeDefault = true                    -- the tick of the save button

    f:Section("My style")
    f:Row("New groups start from", Drop(function()
        local out = { { "None (as before)", "none" } }
        for _, e in ipairs(S.List()) do out[#out + 1] = { Label(e), e.name } end
        return out
    end, function() return S.DefaultName() or "none" end, function(v)
        if InCombatLockdown() then Say(Why("in combat"), true) return end
        local ok, why = S.SetDefault(v)
        if ok then Say(v == "none" and "New groups start as before." or "New groups start from this style.")
        else Say(Why(why), true) end
    end, 220))
    f:Note(function()
        return "Groups you make from now on (Cooldown Manager lists, + New group) start from this style. Groups you already have don't change."
    end, 30)
    -- T-308: with a default style set, a spec with no bars yet is set up with it by itself (a small message
    -- with Undo / Change...), instead of asking first
    f:Row("Set up new specs with it by themselves", Toggle(function() return NS.acct.styleAutoBuild ~= false end,
        function(v) NS.Set(NS.acct, "styleAutoBuild", v and nil or false, "none") end), function() return S.HasDefault() end)

    f:Row("Use it for new groups (when saved)", Toggle(function() return makeDefault end, function(v) makeDefault = v == true end))
    local function DoSave(name)
        if InCombatLockdown() then Say(Why("in combat"), true) return end
        local style = S.Capture(Spec())
        if not style then Say("Couldn't read this spec's setup.", true) return end
        local ok, why = S.Save(name, style)
        if not ok then
            if why == "in combat" then Say(Why(why), true) else Say("Not saved: " .. tostring(why) .. ".", true) end
            return
        end
        local clean = name:match("^%s*(.-)%s*$")
        sel = clean
        if makeDefault then S.SetDefault(clean) end
        Say(("Style \"%s\" saved%s."):format(clean, makeDefault and " and used for new groups" or ""))
    end
    f:Buttons({
        { "Save this spec's setup as a style...", function()
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            UI.Dialog({
                owner = win,
                title = "Save style",
                text = "Name for this style (this spec's groups, the resource, cast and GCD bars and the looks):",
                edit = "",
                accept = "Save",
                onAccept = function(name)
                    name = (name or ""):match("^%s*(.-)%s*$")
                    if name == "" then return false, "Type a name." end
                    local exists = false
                    for _, e in ipairs(S.List()) do
                        if not e.preset and e.name == name then exists = true end
                    end
                    if exists then
                        -- (asked after this dialog has closed: it is one reused frame)
                        C_Timer.After(0, function()
                            Confirm("Replace style?", "A style called \"" .. name .. "\" exists. Replace it with this spec's setup?",
                                function() DoSave(name) end, "Replace")
                        end)
                        return
                    end
                    DoSave(name)
                    UI.RefreshAll()
                end,
            })
        end, nil, 240, "accent" },
    })

    -- (T-306) the styles as live cards (Clean, Compact, then the saved ones): a click picks the style the
    -- buttons below act on. The old "Ready-made looks" cards are gone; this is the one place.
    local function CardKey()
        local e = Sel()
        if not e then return "clean" end
        return e.preset and e.name or ("s:" .. e.name)
    end
    local picker
    if NS.LookPicker then
        f:NewLine()
        picker = NS.LookPicker.New(f.parent, {
            cols = 3, rows = 2, gap = 12, cardW = math.floor((FORM_W - 24) / 3), previewH = 110, selected = "clean",
            onSelect = function(key)
                sel = key:match("^s:(.+)$") or key
                O.styleMsg = ""
                UI.RefreshAll()
            end,
        })
        picker.frame:SetPoint("TOPLEFT", f.parent, "TOPLEFT", 0, f.y)
        f.y = f.y - picker.height - 10
        local seen = NS.SpecKey()
        UI.refreshers[#UI.refreshers + 1] = function()
            if not picker.frame:IsVisible() then return end
            local now = NS.SpecKey()
            if now ~= seen then seen = now; picker:Invalidate() end     -- (the sample spells follow the spec)
            picker:Refresh()
            picker:SetSelected(CardKey())                                -- (after a delete or a save)
        end
    else
        f:Row("Style", Drop(function()
            local out = {}
            for _, e in ipairs(S.List()) do out[#out + 1] = { Label(e), e.name } end
            return out
        end, function() local e = Sel(); return e and e.name end, function(v) sel = v end, 220))
    end
    f:Buttons({
        { "Apply to this spec", function()
            local e = Sel()
            if not e then return end
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            local tag, name = Spec(), e.name
            Confirm("Apply this style?", "This replaces the look of all groups of " .. NS.SpecName(tag)
                .. " and of the resource, cast and GCD bars. Groups you moved stay where they are.", function()
                if InCombatLockdown() then Say(Why("in combat"), true) return end
                local ok, why = S.Apply(name, tag)
                if ok then Say("Style applied.") else Say(Why(why), true) end
            end, "Apply")
        end, nil, 150, "accent" },
        { "Undo", function()
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            local ok, why = S.Undo()
            if ok then Say("Put back.") else Say(Why(why), true) end
        end, function() return S.CanUndo() end, 90 },
        { "Delete", function()
            local e = Sel()
            if not (e and not e.preset) then return end
            if InCombatLockdown() then Say(Why("in combat"), true) return end
            local name = e.name
            Confirm("Delete this style?", "Delete the style \"" .. name .. "\"? Groups already made from it keep their look."
                .. (S.DefaultName() == name and " New groups will start as before." or ""), function()
                if InCombatLockdown() then Say(Why("in combat"), true) return end
                if S.Delete(name) then sel = nil; Say("Style deleted.") else Say(Why("not deleted"), true) end
            end, "Delete")
        end, function() local e = Sel(); return e ~= nil and not e.preset end, 90 },
        -- T-277: open it in the style designer (a built-in one as a copy to change)
        { "Design...", function()
            local e = Sel()
            if not e then return end
            O.designerLoad = e.name
            O.ShowPage("styledesigner")
        end, function() return Sel() ~= nil and not InCombatLockdown() end, 90 },
        -- T-274: the Profiles page's export box, with this style in it (a built-in one as a copy)
        { "Share...", function()
            local e = Sel()
            if not e then return end
            O.pendingShare = e.name
            O.ShowPage("profiles")
        end, function() return Sel() ~= nil and not InCombatLockdown() end, 90 },
    })
    f:Note(function()
        return "Built-in styles: a later version may change them; a style you saved never changes by itself. Share... makes an export string (no spells: it works on every class); import one on the Profiles page."
    end, 30)
    f:Note(function() return O.styleMsg end, 18)
    -- leaving the page clears the line
    f.parent:HookScript("OnHide", function() O.styleMsg = "" end)
end

-- T-277: the style designer page (UI/StyleDesigner.lua hosts the widget). O.designerLoad = a saved
-- style's name to open in it (the General page's "Design..." button); the page loads it on its next refresh.
local function BuildDesignerPage()
    local p = NewPage("styledesigner", "Style designer",
        "Design a style: pick a starting point, change its groups, save it. Nothing changes until you save or apply it.")
    if not NS.StyleDesigner then return end
    local sf, content = UI.ScrollBody(p, FORM_W)
    CtrlWheel(sf)
    sf:SetPoint("TOPLEFT", 20, -10)
    sf:SetPoint("BOTTOMRIGHT", -28, 8)
    local d = NS.StyleDesigner.New(content, { width = FORM_W, spec = Spec, owner = win })
    d.frame:SetPoint("TOPLEFT", 0, 0)
    content:SetHeight(d.height + 10)
    O.designer = d
    UI.refreshers[#UI.refreshers + 1] = function()
        local want = O.designerLoad
        if want and p:IsVisible() then
            O.designerLoad = nil
            d:Load("s:" .. want)
        end
    end
end

local function BuildGeneralPage()
    local p = NewPage("general", "General", "Moving the groups, Blizzard's own bars, and this window.")
    local f = FormIn(p, "general", nil, 10, 20, FORM_W)
    f:Section("Groups")
    f:Row("Unlock groups (drag to move)", Toggle(function() return not NS.db.locked end, function(v) NS.Display.SetLocked(not v) end))
    f:Row("Reset group positions", function(cell)
        return UI.Button(cell, "Reset", 80, 22, function() SlashCmdList.MYAURABARS("reset") end)
    end)
    BuildStyleSection(f)
    f:Section("Blizzard")
    f:Row("Hide Blizzard's Tracked Bars", Toggle(function() return NS.db.hideBlizzard == true end,
        function(v) NS.Set(NS.db, "hideBlizzard", v, "blizz") end))
    f:Row("Cooldown Manager settings", function(cell)
        return UI.Button(cell, "Open", 80, 22, function()
            local cv = CooldownViewerSettings
            if not cv then return end
            if cv:IsShown() then pcall(HideUIPanel, cv) else pcall(ShowUIPanel, cv) end
        end)
    end)
    f:Note(function()
        return "Hiding sets Blizzard's Tracked Bars to opacity 0; they stay where they are."
    end, 30)
    f:Section("This window")
    f:Row("Welcome guide", function(cell)
        return UI.Button(cell, "Show the welcome guide", 190, 22, function()
            if NS.Welcome and NS.Welcome.Open then
                if InCombatLockdown() then
                    NS.welcomeRequested = true
                    NS.Print("the welcome window opens when combat ends.")
                else
                    NS.welcomeRequested = nil
                    local ok, err = pcall(NS.Welcome.Open)
                    if not ok then NS.Error("welcome", err) end
                end
            end
        end)
    end, function() return NS.Welcome ~= nil end)
    f:Row("Show minimap button", Toggle(function() return not NS.acct.minimap.hide end, function(v)
        if NS.Launcher then NS.Launcher.SetShown(v) end
    end), function() return NS.Launcher ~= nil end)
    f:Row("Window scale", Slider(SCALE_MIN, SCALE_MAX, SCALE_STEP, function() return win and win:GetScale() or NS.acct.optScale or 1 end,
        function(v) O.SetScale(v) end))
    f:Row("Window font", function(cell)
        return UI.MediaPicker(cell, 220, "font", function() return NS.acct.uiFont or NS.Media.UI_FONT_DEFAULT end,
            function(v) NS.Set(NS.acct, "uiFont", v, "media"); O.fontChanged = true end)
    end)
    f:Note(function()
        return O.fontChanged and "|cffffd100The new window font shows after a /reload.|r"
            or "Bar fonts and textures are set per group. Add your own in the addon's Media folder (see Media\\README.txt)."
    end, 26)
    -- fonts and textures from other addons' folders (Media.lua): most come
    -- in by themselves; this adds any file by its path
    f:Section("Fonts and textures from other addons")
    f:Note(function()
        return "Media other addons share (LibSharedMedia, EllesmereUI's bar textures) is already in every picker: type the addon's name in the search to list only its files. For anything else, add the file by its path below, starting at the addon's folder, e.g. SomeAddon/Media/Bar.tga (slashes either way)."
    end, 40)
    O.addKind = O.addKind or "statusbar"
    O.addName, O.addPath = O.addName or "", O.addPath or ""
    O.addMsg = O.addMsg or ""
    f:Row("Kind", Drop(function() return { { "Bar texture", "statusbar" }, { "Font", "font" } } end,
        function() return O.addKind end, function(v) O.addKind = v end))
    f:Row("Name in the menus", function(cell)
        return UI.Edit(cell, 220, function() return O.addName end, function(v) O.addName = v or "" end)
    end)
    f:Row("File path", function(cell)
        return UI.Edit(cell, 300, function() return O.addPath end, function(v) O.addPath = v or "" end)
    end, nil, true)
    f:Buttons({
        { "Add", function()
            local name = tostring(O.addName or ""):gsub("^%s+", ""):gsub("%s+$", "")
            local path = NS.Media.NormalizePath(O.addPath)
            if name == "" or not path then
                O.addMsg = "|cffff8080Give it a name and a file path.|r"
            elseif O.addKind == "font" and not NS.Media.FontWorks(path) then
                O.addMsg = "|cffff8080That font doesn't load: check the path (and restart the game if the file is new).|r"
            else
                NS.Edit(NS.acct, function(w)
                    w.customMedia = w.customMedia or {}
                    local list = w.customMedia[O.addKind] or {}
                    w.customMedia[O.addKind] = list
                    for i = #list, 1, -1 do if list[i][1] == name then table.remove(list, i) end end
                    list[#list + 1] = { name, path }
                end, "media")
                NS.FlushSettings()      -- Media.Changed runs before the lists below are redrawn (as before)
                O.addMsg = ("|cff55ff55Added %s.|r A texture that shows blank: check the path."):format(name)
                O.addName, O.addPath = "", ""
            end
            UI.RefreshAll()
        end, nil, 90 },
    })
    f:Note(function() return O.addMsg end, 20)
    f:Row("Remove an added file", function(cell)
        return UI.MenuButton(cell, 220, function()
            local n = 0
            for _, list in pairs(NS.acct.customMedia or {}) do n = n + #list end
            return n == 0 and "None added" or (n .. " added")
        end, function(root)
            local any = false
            for _, kind in ipairs({ "statusbar", "font" }) do
                local list = NS.acct.customMedia and NS.acct.customMedia[kind] or {}
                for i, e in ipairs(list) do
                    any = true
                    root:CreateButton((kind == "font" and "Font: " or "Texture: ") .. e[1] .. "  |cff8a8f99" .. e[2] .. "|r", function()
                        NS.Edit(list, function(w) table.remove(w, i) end, "media")
                        NS.FlushSettings()      -- Media.Changed runs before the redraw (as before)
                        UI.RefreshAll()
                    end)
                end
            end
            if not any then root:CreateTitle("Nothing added yet") end
        end)
    end)
    f:Section("Commands")
    f:Note(function()
        return "/mab  this window   ·   /mab unlock | lock   ·   /mab reset  group positions   ·   /mab debug  what each aura is doing"
    end, 30)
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
    win = CreateFrame("Frame", "MyAuraBarsOptions", UIParent)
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
        local gid, styled = NS.AddGroup(nil, from, Spec(), nil, "bars")
        -- a copy keeps its sizes; only a group from the defaults gets the screen's
        -- (one from the default style has them already)
        if not (from and NS.Group(from)) then
            NS.Edit(NS.StyleOf(gid), function(w)
                if not styled then NS.Looks.ScaleStyle(w) end
            end, "rebuild")
            NS.FlushSettings()      -- built before the group is selected (as the old Rebuild)
        end
        O.SelectGroup(gid)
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
    treeChild = CreateFrame("Frame", nil, treeSF)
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

    body = CreateFrame("Frame", nil, win)
    body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
    body:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", 0, 2)

    -- the pages are built on first view (O.ShowPage / EnsurePage)
    builders.castbars = BuildCastbarsPage
    builders.bars = function() BuildDisplayPage("bars") end
    builders.icons = function() BuildDisplayPage("icons") end
    builders.resources = BuildResourceGroupPage
    builders.power = BuildPowerPage
    builders.aura = BuildAuraPage
    builders.add = BuildAddPage
    builders.profiles = BuildProfilesPage
    builders.general = BuildGeneralPage
    builders.styledesigner = BuildDesignerPage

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
    if not (win and win:IsShown()) or refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0, function()
        refreshQueued = false
        if win:IsShown() then UI.RefreshAll() end
    end)
end

function O.IsShown()
    return win ~= nil and win:IsShown()
end

-- what the core fires instead of calling us (Core.lua NS.Fire); function wrappers, so a
-- later replacement of O.Refresh / O.ProfileChanged is still the one that runs
NS.On("refresh", function() O.Refresh() end)
NS.On("profileChanged", function() O.ProfileChanged() end)

-- (the welcome window closes the options when it opens: never both at once)
function O.Close()
    if win and win:IsShown() then win:Hide() end
end

function O.Toggle()
    if not win then Build() end
    -- (Show / Hide, not SetShown: the flag hooks below follow those two)
    if win:IsShown() then win:Hide() else win:Show() end
end

-- open the window on a group's customisation (unlock mode's cog)
function O.EditGroup(gid)
    O.group = gid
    O.selected = nil
    O.Open("group")
end

function O.Open(page)
    if not win then Build() end
    O.page = page or O.page
    if win:IsShown() then O.ShowPage(O.page) else win:Show() end
end

-- T-258: the window closes when combat starts and opens again when it ends (Core's
-- PLAYER_REGEN_ENABLED path opens NS.openAfterCombat on O.page, which, with the group and tabs,
-- stays in O while the window is hidden). Hiding runs the OnHide hooks that put every drag back
-- (previews, text drags, scale slider) and closes the menus, pickers, dialogs and tooltips
-- that belong to the window. Only our own plain frames are touched.
local combatWatch = CreateFrame("Frame")
combatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
combatWatch:SetScript("OnEvent", function()
    if win and win:IsShown() then
        NS.openAfterCombat = true
        win:Hide()
    end
end)
