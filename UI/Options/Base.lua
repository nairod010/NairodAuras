-- Options/Base: the shared base of the /ncdm window: the O table, state helpers, navigation and the page and row helpers.
-- Owner: Stylist (UI). Load: part Options, after UI\LookPicker.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 1). It creates O (NS.Options, assigned only here) and the window's private table
-- S = O.Shared, read only by UI/Options/*.lua: the constants, helpers and registries (pages, tabSets, builders,
-- header, pageBuilders) listed at the end of this file, and the three frames S.win / S.body / S.treeChild that Build sets.
-- A file aliases the S names it uses at its top; a name that a later file defines is called through S at run time.
local ADDON, NS = ...

local O = {}
NS.Options = O
local S = {}
O.Shared = S
local UI = NS.UI
local C = UI.C

local WIN_W, WIN_H = 1120, 720
local SIDE_W = 260
local MAIN_W = WIN_W - SIDE_W
local FORM_W = MAIN_W - 40 - 30
-- (T-697) the group and aura pages carry the group / aura tree as a column of their own on the left
local TREE_W = 230
local FORM_W_TREE = MAIN_W - TREE_W - 40 - 30
local TREE_PAGES = { bars = true, icons = true, resources = true, text = true, aura = true }
local PREVIEW_H = 130

O.selected = nil        -- the aura being edited (index in the spec's list)
O.group = nil           -- the group being customised
O.spec = nil            -- the spec being edited (default: the one being played)
O.page = "group"
O.groupTab = "layout"
O.auraTab = "general"

local pages, tabSets = {}, {}
local builders = {}     -- page id -> function building it; run once, on the page's first view
local pageBuilders = {} -- page id -> builder, filled by each page file; Build copies it into builders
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
local GROUP_PAGES = { bars = true, icons = true, resources = true, text = true }
local function IsGroupPage(id) return GROUP_PAGES[id] == true end
local function KindOf(gid)
    -- no group (a spec without any): no kind. NS.StyleOf(nil) is a fallback
    -- style, which would pass for a Bar group.
    if not gid then return nil end
    local d = NS.StyleOf(gid).display
    return (d == "icons" or d == "resources" or d == "text") and d or "bars"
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
        owner = S.win,
        title = NAME_TITLES[mode] or "Profile name",
        text = prompt,
        edit = mode == "rename" and from or "",
        onAccept = function(name)
            name = (name or ""):match("^%s*(.-)%s*$")
            if name == "" then return false, "Type a name." end
            if mode == "rename" and name == from then return false, "That is already its name." end
            if NS.ProfileExists(name) then return false, "That name is already taken." end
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
    UI.Confirm(title, text, fn, label, true, S.win)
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

-- Pages are built when first shown (the first /ncdm only builds the window and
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
local PAGE_RANK = { castbars = 1, bars = 2, icons = 3, text = 3, resources = 4, power = 5, aura = 6, add = 7, profiles = 8, general = 9,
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
    -- (T-697) the sidebar marks the open page (a group page marks the group: O.group)
    if S.sidebar then S.sidebar:Select(id) end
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
    elseif page == "text" then
        O.textTab = tab or O.textTab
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
    text = { time = { "text", "Name and time" }, name = { "text", "Name and time" }, border = { "appearance", "Colors" },
        fill = { "appearance", "Colors" }, edge = { "layout", "Group" } },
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
    local resources = kind == "resources" or kind == "text"     -- (T-757: a text line has no pandemic or proc-glow tab either)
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
-- Page helpers
----------------------------------------------------------------------------

-- title / subtitle: strings or functions
local function NewPage(id, title, subtitle)
    local p = CreateFrame("Frame", nil, S.body)
    if TREE_PAGES[id] then
        p:SetPoint("TOPLEFT", TREE_W, 0)           -- (the tree column sits left of it, S.treeCol)
        p:SetPoint("BOTTOMRIGHT")
    else
        p:SetAllPoints()
    end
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
    if not S.win then return end
    UI.FitWindow(S.win, v, { w = WIN_W, h = WIN_H, step = SCALE_STEP, keepOnScreen = true })
    if S.win:IsShown() then UI.RefreshAll() end
end
-- Ctrl + wheel steps the scale by one notch
function O.WheelScale(d)
    O.SetScale((S.win and S.win:GetScale() or NS.acct.optScale or 1) + (d > 0 and SCALE_STEP or -SCALE_STEP))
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
    UI.Hair(line)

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
local function TextOnly() return Style().display == "text" end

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

local function Matching() return OneGroup() and NS.Unlock.Matching(CurrentGroup()) end

local OUTLINES = function() return { { "None", "" }, { "Outline", "OUTLINE" }, { "Thick outline", "THICKOUTLINE" } } end

----------------------------------------------------------------------------
-- The shared table S = O.Shared (the names the other files of the window alias; each is set once, here)
----------------------------------------------------------------------------

S.WIN_W, S.WIN_H, S.SIDE_W, S.MAIN_W, S.FORM_W, S.PREVIEW_H = WIN_W, WIN_H, SIDE_W, MAIN_W, FORM_W, PREVIEW_H
S.SCALE_MIN, S.SCALE_MAX, S.SCALE_STEP = SCALE_MIN, SCALE_MAX, SCALE_STEP
S.TREE_W, S.FORM_W_TREE, S.TREE_PAGES = TREE_W, FORM_W_TREE, TREE_PAGES
S.pages, S.tabSets, S.builders, S.pageBuilders, S.header = pages, tabSets, builders, pageBuilders, header
S.Spec, S.CurrentGroup, S.Style, S.IsGroupPage, S.KindOf, S.GroupsOfKind = Spec, CurrentGroup, Style, IsGroupPage, KindOf, GroupsOfKind
S.EditTargets, S.OneGroup, S.StyleGet, S.StyleSet, S.Sel, S.HasSel = EditTargets, OneGroup, StyleGet, StyleSet, Sel, HasSel
S.GroupItems, S.GroupName, S.FontDrop, S.MediaItems = GroupItems, GroupName, FontDrop, MediaItems
S.SOURCE_TEXT, S.TYPES, S.TypeOf, S.ParseIDs, S.Icon, S.AuraName = SOURCE_TEXT, TYPES, TypeOf, ParseIDs, Icon, AuraName
S.AskName, S.Confirm = AskName, Confirm
S.ResolvePage, S.EnsurePage, S.EnsureAllPages, S.PAGE_RANK = ResolvePage, EnsurePage, EnsureAllPages, PAGE_RANK
S.NewPage, S.CtrlWheel, S.FormIn, S.RefreshTabs, S.TabbedPage = NewPage, CtrlWheel, FormIn, RefreshTabs, TabbedPage
S.Toggle, S.Slider, S.Drop, S.Swatch = Toggle, Slider, Drop, Swatch
S.LOOKS, S.LookRows, S.OwnLookRows, S.BarsOnly, S.IconsOnly = LOOKS, LookRows, OwnLookRows, BarsOnly, IconsOnly
S.TextOnly = TextOnly
S.Matching, S.OUTLINES = Matching, OUTLINES
