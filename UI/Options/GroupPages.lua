-- Options/GroupPages: the Bar groups, Icon groups and Resource groups pages of the /ncdm window (what to edit, Layout / Appearance / Text / Effects tabs).
-- Owner: Stylist (UI). Load: part Options, after UI\Options\AddPage.lua.
-- Must not: write NairodCDMDB except through NS.Set / SetEach / Edit, run protected calls in combat, or let a file outside UI/Options*.lua read O.Shared.
-- Split from UI/Options.lua (T-577 plan, step 3).
-- It registers its builders in S.pageBuilders.bars / icons / resources / text; Build copies them into the window's builders.
local ADDON, NS = ...

local O = NS.Options
local S = O.Shared
local UI = NS.UI
local C = UI.C

local FORM_W = S.FORM_W_TREE        -- (T-697: the pages sit right of the 230 px tree column)
local Spec, CurrentGroup, Style, KindOf, GroupsOfKind = S.Spec, S.CurrentGroup, S.Style, S.KindOf, S.GroupsOfKind
local EditTargets, OneGroup, StyleGet, StyleSet = S.EditTargets, S.OneGroup, S.StyleGet, S.StyleSet
local GroupName, AuraName, Icon, Confirm = S.GroupName, S.AuraName, S.Icon, S.Confirm
local FormIn, TabbedPage, Toggle, Slider, Drop, Swatch = S.FormIn, S.TabbedPage, S.Toggle, S.Slider, S.Drop, S.Swatch
local LookRows, Matching, OUTLINES = S.LookRows, S.Matching, S.OUTLINES

-- (T-728) the group style's starting value of a key, read from the defaults when asked (never a copied literal): the row's `default`
local function Def(key) return function() return NS.DEFAULTS.style[key] end end
-- the same for a screen-scaled size key (Core/Scale.lua SCALED): a new group that copies nothing starts at the default times the
-- screen factor (NS.Looks.ScaleStyle), so that is its reset value; Scaled keeps it inside the slider like the new group does
local function DefScaled(key)
    return function()
        local v = NS.DEFAULTS.style[key]
        local Sc = NS.Scale
        if Sc and Sc.Scaled and Sc.ScreenFactor then return Sc.Scaled(v, Sc.ScreenFactor(), key) end
        return v
    end
end

-- (T-728, A4) a tracked-bars group (cdmList "bars") that is switched on but not live: EllesmereUI's Cooldown Manager draws those bars
-- now (Core/Data.lua NS.IsLiveGroup: trackedBy "eui" and its Cooldown Manager loaded). Read through pcall, NS.EUI nil-guarded, on each refresh.
local euiLogged = false      -- the error is logged once a session (this runs on every refresh)
local function EuiDraws()
    local gid = CurrentGroup()
    local ok, yes = pcall(function()
        local g = gid and NS.Group(gid)
        return g ~= nil and g.cdmList == "bars" and NS.GroupEnabled(gid) and OneGroup() and not NS.IsLiveGroup(gid)
            and NS.EUI ~= nil and NS.EUI.present == true and NS.EUI.cdmActive ~= nil and NS.EUI.cdmActive() == true
    end)
    if not ok and not euiLogged and NS.Error then euiLogged = true; NS.Error("group eui note", yes) end
    return ok and yes == true
end
-- the note at the top of a tab's form; its room stays when it is empty (the form cannot hide a row)
local function EuiNote(f)
    f:Note(function()
        if not EuiDraws() then return "" end
        return "|cffffd100EllesmereUI draws these bars now.|r To draw them with NairodCDM, turn on \"Use Blizzard CDM Bars\" in EllesmereUI"
            .. " (Cooldown Manager > Tracking Bars), or pick NairodCDM on our EllesmereUI page. The settings below still apply when we draw them."
    end, 34)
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
-- (T-666) the bar's stack count may also stand right after the name, as "Name (2)"
local BAR_POS_STACKS = function()
    local out = BAR_POS()
    out[#out + 1] = { "After the name, in brackets", "AFTERNAME" }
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
-- (T-776) the layout entry the Text tab's rows and a preview drag edit: the shown group's own copy (s.textLayout) when it has
-- one, else the profile's shared layout. editAll (several groups at once) always edits the shared one.
local function LayoutEntry(kind, key)
    if OneGroup() then
        local own = Style().textLayout
        local t = type(own) == "table" and own[kind]
        if type(t) == "table" and type(t[key]) == "table" then return t[key] end
    end
    local sh = NS.db and NS.db.textLayout and NS.db.textLayout[kind]
    return sh and sh[key]
end
local function HasOwnLayout() return OneGroup() and type(Style().textLayout) == "table" end
function O.PreviewTextMove(kind, key, x, y, pos, done)
    local e = LayoutEntry(kind, key)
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
    local function E() return LayoutEntry(kind, key) end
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
    resources = { one = "resource group", many = "resource groups", tag = "resources", display = "Resources" },
    text = { one = "text group", many = "text groups", tag = "text", display = "Text" } }

local function AuraCount(gid)
    local n = 0
    for _, cfg in ipairs(NS.BarList(Spec())) do
        if NS.GroupOf(cfg, Spec()) == gid then n = n + 1 end
    end
    return n
end

local function NewGroupOfKind(kind)
    -- (T-361: the core makes it, styled and built: NS.NewGroup in Core/Data.lua)
    local gid = NS.NewGroup(Spec(), kind)
    if gid then O.SelectGroup(gid) end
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
        for _, other in ipairs({ "bars", "icons", "resources", "text" }) do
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
    -- (only a bar group can be a tracked-bars group, and EllesmereUI's presence is fixed at login: without it the page has no
    -- extra room at the top)
    if kind == "bars" and NS.EUI ~= nil and NS.EUI.present == true then EuiNote(f) end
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
        function(v) NS.SetGroupEnabled(CurrentGroup(), v) end), OneGroup, nil,
        { help = "Off keeps the group and its auras but loads and shows nothing. Turn it on again any time." })
    -- (T-757) "Text" is offered only for a group you made yourself: a Cooldown Manager list group (cdmList) is kept by the Layouts,
    -- the style slots and the Mirror, which a text kind would break. A group that already is text keeps its entry.
    f:Row("Display as", Drop(function()
        local out = { { "Bars", "bars" }, { "Icons", "icons" }, { "Resources (stack segments)", "resources" } }
        local g = NS.Group(CurrentGroup())
        if kind == "text" or not (g and g.cdmList) then out[#out + 1] = { "Text (spell and time)", "text" } end
        return out
    end, StyleGet("display"), function(v)
        -- (T-757) switching to or from "text" changes which entries load (NS.KindTakes, Render/BarsBuild.lua o.loaded): the
        -- "style" hint never rebuilds, so it takes "rebuild"
        local hint = (v == "text" or Style().display == "text") and "rebuild" or nil
        StyleSet("display", hint)(v)
        O.editAll = false
        O.ShowPage("group")     -- the group moves to the other page
    end), nil, nil, { help = "Draws this group's auras as bars, as icons, as stacked resource segments, or (cooldowns and items only) as lines of text. The group then moves to that page. Text is for groups you made yourself, not the Cooldown Manager lists." })
    if kind == "text" then
        -- (built only on the text page, where the kind is fixed; an empty note takes no room in a foldable form)
        f:Note(function()
            local gid, n = CurrentGroup(), 0
            if not (gid and NS.KindTakes) then return "" end
            for _, cfg in ipairs(NS.BarList(Spec())) do
                if NS.GroupOf(cfg, Spec()) == gid and not NS.KindTakes(gid, cfg) then n = n + 1 end
            end
            if n == 0 then return "" end
            return ("|cffffd100%d %s in this group %s show as text|r (text groups show cooldowns and items only). Move %s to a bar or icon group, or switch this group back."):format(
                n, n == 1 and "aura" or "auras", n == 1 and "doesn't" or "don't", n == 1 and "it" or "them")
        end, 34)
    end
    f:Note(function()
        return NS.GroupEnabled(CurrentGroup()) and "" or "|cffffd100Switched off:|r its auras aren't loaded and it isn't shown. Nothing is deleted."
    end)
    f:Section("Showing")
    if kind == "resources" then
        f:Row("Only show while the aura is up", Toggle(function() return Style().resHideMissing == true end, StyleSet("resHideMissing")))
        f:Note(function()
            return "Off: the empty segments stay on screen. On: the bar appears with the aura (its slot stays reserved)."
        end, 26)
    elseif kind == "text" then
        -- (T-757) a line shows only while its spell cools down; "Ready" lines are opt-in. hideIdle is not a choice here (the
        -- render treats a text line as hidden when idle); the slot rule stays
        f:Row("Closed lines give up their slot", Toggle(StyleGet("collapse"), StyleSet("collapse")), nil, nil,
            { default = true, help = "The lines still showing close the gap, instead of leaving an empty space where a hidden line was." })
        f:Row("Keep ready spells (show Ready)", Toggle(StyleGet("textReady"), StyleSet("textReady", "rebuild")), nil, nil,
            { default = Def("textReady"), help = "Off: a line is there only while its spell is cooling down. On: it stays and reads Ready when the spell can be used." })
        f:Row("Only show in the last seconds", Slider(0, 60, 1, StyleGet("textWithin"), StyleSet("textWithin")), nil, nil,
            { default = Def("textWithin"), unit = "s", help = "A line appears only when its cooldown has this many seconds left. 0 shows it for the whole cooldown." })
    else
        f:Row("Hide while the aura is down", Toggle(StyleGet("hideIdle"), StyleSet("hideIdle")), nil, nil,
            { default = Def("hideIdle"), help = "Hides the bar or icon while its aura isn't active. It shows again when the aura returns." })
        f:Row("Hidden ones give up their slot", Toggle(StyleGet("collapse"), StyleSet("collapse")), function() return Style().hideIdle end, nil,
            { default = Def("collapse"), help = "The ones still showing close the gap, instead of leaving an empty space where a hidden one was." })
    end
    if kind == "icons" then
        -- "Debuffs on me" by kind (g.selfDebuffs, Container/Base.lua K.SetSelfDebuffs): the game's own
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
            function() return SelfOK() and SelfGet() ~= nil end, nil, { help = "The most debuffs this group shows at the same time." })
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
            return gid and ("NairodCDM_Group_" .. gid) or ""
        end, function() UI.RefreshAll() end)
    end, function() return OneGroup() and CurrentGroup() ~= nil end)
    f:Note(function()
        return "This frame covers the whole group (all its bars or icons). Other addons, and other groups, anchor to it."
    end)
    f:Row("Match the anchor's width", Toggle(function() return NS.Unlock.Matching(CurrentGroup()) end,
        function(v) NS.Unlock.SetMatch(CurrentGroup(), v) end), Anchored, nil,
        { help = "Makes the group as wide as the frame it hangs from, so the two line up. Needs an anchor, set in unlock mode." })
    f:Row("Width offset", Slider(-50, 50, 1, function()
        local g = NS.Group(CurrentGroup())
        return (g and g.match and g.match.adjust) or 0
    end, function(v) NS.Unlock.SetMatch(CurrentGroup(), nil, v) end), function() return Anchored() and NS.Unlock.Matching(CurrentGroup()) end, nil,
        { help = "Pixels added to (or taken off) the matched width." })
end

local TIME_FORMATS = NS.TimeFormatChoices         -- (T-664: Core/Data.lua, shared with the style designer)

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
        f:Row("Width", Slider(60, 600, 1, StyleGet("width"), StyleSet("width")), function() return not Matching() end, nil,
            { default = DefScaled("width"), help = "Bar width in pixels. Greyed while the group takes its width from the frame it is anchored to." })
        f:Row("Height", Slider(6, 60, 1, StyleGet("height"), StyleSet("height")), nil, nil, { default = DefScaled("height") })
        f:Row("Spacing between bars", Slider(-5, 30, 1, StyleGet("spacing"), StyleSet("spacing")), nil, nil,
            { default = Def("spacing"), help = "The gap in pixels between one bar and the next. A negative number makes them overlap." })
        f:Row("Bars grow", Drop(function() return NS.GROW_V end, StyleGet("grow"), StyleSet("grow")), nil, nil, { default = Def("grow") })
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
        f:Row("Keep icons square", Toggle(function() return Square(Style()) end, SetSquare), nil, nil,
            { help = "On: one size for both sides. Off: the width and the height are set separately." })
        f:Row("Icon width", Slider(12, 128, 1, function() return Style().iconWidth or Style().iconSize end, SetSide("iconWidth")),
            function() return not Matching() end, nil,
            { help = "Icon size in pixels. Greyed while the group takes its width from the frame it is anchored to." })
        f:Row("Icon height", Slider(12, 128, 1, function() return Style().iconHeight or Style().iconSize end, SetSide("iconHeight")),
            function() return not Square(Style()) end, nil, { help = "Only used when the icons are not kept square." })
        f:Row("Icon zoom (%)", Slider(0, 60, 1, function() return Style().iconZoom or 0 end, StyleSet("iconZoom")), nil, nil,
            { default = Def("iconZoom"), help = "Crops the border of the icon art so the picture fills the icon. 0 shows all of it." })
        f:Row("Icon spacing", Slider(-2, 30, 1, StyleGet("iconSpacing"), StyleSet("iconSpacing")), nil, nil,
            { default = Def("iconSpacing"), help = "The gap in pixels between icons." })
        -- rows or columns (Data.lua NS.IconLayout); the two grow settings swap roles
        local function Cols() return NS.IconColumns(Style()) end
        f:Row("Icons in rows or columns", Drop(function() return { { "Rows (horizontal)", "ROW" }, { "Columns (vertical)", "COLUMN" } } end,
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
            end, 200), nil, nil,
            { help = "Rows fill sideways and start a new row below or above. Columns fill up or down and start a new column beside." })
        f:Row("Icons per row / column", Slider(1, 20, 1, StyleGet("perRow"), StyleSet("perRow")), nil, nil,
            { default = Def("perRow"), help = "How many icons fit before the next row (or column) starts." })
        f:Row("Icons grow", Drop(function()
            return Cols() and NS.GROW_V_CENTER or NS.GROW_H_CENTER
        end, function() return Cols() and (Style().growV or "DOWN") or Style().growH end,
            function(v) StyleSet(Cols() and "growV" or "growH")(v) end), nil, nil,
            { help = "The direction icons are added in along a row (or column). Center spreads them out from the middle." })
        f:Row("New rows / columns grow", Drop(function()
            return Cols() and NS.GROW_H or NS.GROW_V
        end, function()
            if Cols() then return Style().growH == "LEFT" and "LEFT" or "RIGHT" end
            return Style().growV == "UP" and "UP" or "DOWN"
        end, function(v) StyleSet(Cols() and "growH" or "growV")(v) end), nil, nil,
            { help = "The direction the next row (or column) is added in." })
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
        end, nil, true, { default = Def("texture") })
        -- (T-693) one column: the fill with its colour, how it fills, then the background with its colour
        f:Row("Class color", Toggle(StyleGet("classColor"), StyleSet("classColor")), nil, nil,
            { default = Def("classColor"), help = "Fills the bars with your class colour instead of the fill colour below." })
        f:Row("Fill color", Swatch(StyleGet("fillColor"), StyleSet("fillColor"), true), function() return not Style().classColor end, nil,
            { default = Def("fillColor") })
        f:Row("Reverse fill", Toggle(StyleGet("reverseFill"), StyleSet("reverseFill")), nil, nil,
            { default = Def("reverseFill"), help = "The fill runs from the right instead of from the left." })
        f:Row("Spark", Toggle(StyleGet("spark"), StyleSet("spark")), nil, nil,
            { default = Def("spark"), help = "A thin bright line at the moving end of the fill." })
        f:Section("Background")
        f:Row("Background texture", function(cell)
            return UI.MediaPicker(cell, 300, "statusbar", StyleGet("bgTexture"), StyleSet("bgTexture"),
                function() return { 0.55, 0.57, 0.62 } end)
        end, nil, true, { default = Def("bgTexture") })
        f:Row("Background color", Swatch(StyleGet("bgColor"), StyleSet("bgColor"), true), nil, nil, { default = Def("bgColor") })
        f:Section("Icon on the bar")
        f:Row("Show icon", Toggle(StyleGet("showIcon"), StyleSet("showIcon")), nil, nil, { default = Def("showIcon") })
        f:Row("Icon side", Drop(function() return { { "Left", "LEFT" }, { "Right", "RIGHT" } } end, StyleGet("iconSide"), StyleSet("iconSide")),
            function() return Style().showIcon end, nil, { default = Def("iconSide") })
    else
        f:Section("Icon")
        f:Row("Swipe while recovering", Toggle(StyleGet("iconSwipe"), StyleSet("iconSwipe")), nil, nil,
            { default = Def("iconSwipe"), help = "The dark sweep around the icon while the spell recovers or the aura runs." })
        f:Row("Buffs and debuffs: swipe starts clear", Toggle(StyleGet("buffSwipeReverse"), StyleSet("buffSwipeReverse")),
            function() return Style().iconSwipe ~= false end, nil,
            { default = Def("buffSwipeReverse"),
              help = "For buffs and debuffs the sweep starts clear and darkens as the time runs out. Off: it starts dark, like a cooldown." })
        f:Row("Grey while on cooldown", Toggle(StyleGet("iconDesaturate"), StyleSet("iconDesaturate")), nil, nil,
            { default = Def("iconDesaturate"), help = "The icon turns grey while its spell is recovering." })
        f:Row("Darken while on cooldown (%)", Slider(0, 80, 5, function() return Style().iconDarken or 0 end,
            StyleSet("iconDarken")), function() return Style().iconDesaturate == true end, nil,
            { default = Def("iconDarken"), help = "How much darker the grey icon gets. 0 leaves it as it is." })
        f:Row("Keep colour while the spell is swapped", Toggle(StyleGet("iconSwapColor"), StyleSet("iconSwapColor")),
            function() return Style().iconDesaturate == true end, nil, { default = Def("iconSwapColor") })
        f:Note(function()
            return "When a talent or buff turns the spell into another one you can use (Summon Darkglare, for example), its icon stays in colour although the main spell is on cooldown."
        end, 34)
    end
    f:Section("Border")
    f:Row("Border", Toggle(StyleGet("border"), StyleSet("border")), nil, nil, { default = Def("border") })
    f:Row("Border color", Swatch(StyleGet("borderColor"), StyleSet("borderColor"), true), function() return Style().border end, nil,
        { default = Def("borderColor") })
    f:Row("Border size", Slider(1, 6, 1, StyleGet("borderSize"), StyleSet("borderSize")), function() return Style().border end, nil,
        { default = Def("borderSize"), help = "Border thickness in pixels." })
    f:Finish()

    -- Text
    f = FormIn(H.text, kind, "text", 6, 20, FORM_W)
    f:Section("Font")
    f:Row("Font", function(cell)
        return UI.MediaPicker(cell, 300, "font", StyleGet("font"), StyleSet("font"))
    end, nil, true, { default = Def("font") })
    f:Row("Outline", Drop(OUTLINES, StyleGet("outline"), StyleSet("outline")), nil, nil, { default = Def("outline") })
    -- (T-664) an icon group's time text can follow the icon's height instead of the fixed size
    -- (the default is the bar groups' key only: an icon group's size lives under another key)
    f:Row("Time font size", Slider(6, 32, 1, function() return NS.FontSize(Style(), kind) end, StyleSet(NS.FontSizeKey(kind))),
        kind == "icons" and function() return Style().iconTimerAuto ~= true end or nil, nil,
        { default = isBars and DefScaled("fontSize") or nil, help = isBars and "The size of the time text. The name follows it until you give the name its own size." or "The size of the time text on the icon." })
    f:Row("Name font size", Slider(6, 32, 1, function()
        local st = Style()
        return NS.NameSize(st, kind, kind == "icons" and NS.TimerSize(st) or nil)
    end, StyleSet(NS.NameSizeKey(kind))), nil, nil,
        { help = "The size of the name text. Leave it equal to the time size for one size for both.",
          isSet = function() return Style()[NS.NameSizeKey(kind)] ~= nil end,
          reset = function() StyleSet(NS.NameSizeKey(kind))(nil) end, unsetText = "Reset: the name follows the time size" })
    if kind == "icons" then
        f:Row("Time size follows the icon", Toggle(StyleGet("iconTimerAuto"), StyleSet("iconTimerAuto")), nil, nil,
            { default = Def("iconTimerAuto"), help = "The time text is sized as a share of the icon height, so it grows and shrinks with the icon." })
        f:Row("Time size (% of the icon height)", Slider(20, 80, 1, function() return Style().iconTimerPct or 40 end,
            StyleSet("iconTimerPct")), function() return Style().iconTimerAuto == true end, nil, { default = Def("iconTimerPct") })
    end
    f:Section(isBars and "Name and time" or "Time")
    if isBars then
        f:Row("Show name", Toggle(StyleGet("showName"), StyleSet("showName")), nil, nil, { default = Def("showName") })
        f:Row("Show time", Toggle(StyleGet("showTime"), StyleSet("showTime")), nil, nil, { default = Def("showTime") })
    else
        f:Row("Time on the icon", Toggle(StyleGet("iconTimeText"), StyleSet("iconTimeText")), nil, nil,
            { default = Def("iconTimeText"), help = "Shows the time left as a number on the icon." })
    end
    f:Row("Time format", Drop(TIME_FORMATS, StyleGet("timeFormat"), StyleSet("timeFormat"), 200), nil, nil,
        { default = Def("timeFormat"), help = "How the time left is written, for example 4.3, 4 or 0:04." })
    -- (T-481) a profile-wide option: the cooldown time follows the cooldown rate (haste and similar)
    local rateTip = "When something makes your cooldowns recover faster (a cooldown rate below 1, such as 0.95), "
        .. "real seconds show a few percent LESS than an action button does. On: the time is the real time left "
        .. "divided by the cooldown rate, the number the action buttons show (both reach 0 together). Off: real seconds. "
        .. "The fill and the swipe always run on real time."
    local rateToggle = f:Row("Cooldown time follows the cooldown rate (like action buttons)", Toggle(
        function() return NS.db.cdRateText ~= false end,
        function(v) NS.Set(NS.db, "cdRateText", v, "cdrate") end), nil, nil,
        { help = "Shows the time the way the action buttons do when something speeds up your cooldowns. Applies to every group of the profile." })
    if rateToggle and rateToggle.HookScript then
        rateToggle:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Cooldown time follows the cooldown rate")
            GameTooltip:AddLine(rateTip, 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end)
        rateToggle:HookScript("OnLeave", function() GameTooltip:Hide() end)
    end
    f:Section("Stacks")
    -- (an icon group's stack count above the icon: its size and whether it shows change the room)
    local function RoomSet(k) return StyleSet(k, RoomHint(kind, "stacks")) end
    f:Row("Show stacks", Toggle(StyleGet("showStacks"), RoomSet("showStacks")), nil, nil,
        { default = Def("showStacks"), help = "Shows the stack count of an aura that stacks." })
    f:Row("Stack font size", Slider(6, 32, 1, function() return NS.StackSize(Style(), kind) end, RoomSet(NS.StackSizeKey(kind))),
        function() return Style().showStacks end, nil, { default = isBars and DefScaled("stackSize") or nil,
            help = "Drawn at exactly this size; a big count can overlap the time." })
    if not isBars then
        f:Row("Big stack number size (0 = auto)", Slider(0, 64, 1, StyleGet("bigStackSize"), StyleSet("bigStackSize")), nil, true,
            { default = Def("bigStackSize"), help = "The size of the large stack number some auras show on their icon. 0 picks half the icon size." })
    end
    -- (T-776) the group's own text positions: a copy of the shared layout made when it is switched on
    local function OwnToggle()
        f:Row("This group has its own text positions", Toggle(HasOwnLayout, function(v)
            local st = Style()
            if v then
                if type(st.textLayout) ~= "table" and NS.db and type(NS.db.textLayout) == "table" then
                    NS.Set(st, "textLayout", NS.CopyTable(NS.db.textLayout), RoomHint(kind, "stacks"))
                end
            elseif st.textLayout ~= nil then
                NS.Set(st, "textLayout", nil, RoomHint(kind, "stacks"))
            end
        end), OneGroup, nil, { default = false,
            help = "On: this group keeps its own copy of where the texts sit, and the rows below change only this group. Off: it follows the layout every group without its own shares." })
        f:Note(function()
            if not OneGroup() then return "Editing every group at once changes the shared layout." end
            if HasOwnLayout() then return "You are editing this group's own text positions." end
            return "You are editing the shared layout, used by every " .. (isBars and "bar" or "icon") .. " group without its own."
        end)
    end
    if isBars then
        f:Section("Where the texts sit")
        OwnToggle()
        TextRows(f, "bars", "name", "Name", BAR_POS)
        TextRows(f, "bars", "time", "Duration", BAR_POS)
        TextRows(f, "bars", "stacks", "Stacks", BAR_POS_STACKS)
    else
        f:Section("Where the texts sit")
        OwnToggle()
        f:Row("Show the name on icons", Toggle(function() return LayoutEntry("icons", "name").show == true end,
            function(v) NS.Set(LayoutEntry("icons", "name"), "show", v, "style") end), nil, true)
        TextRows(f, "icons", "name", "Name", ICON_POS)
        TextRows(f, "icons", "time", "Duration", ICON_POS)
        TextRows(f, "icons", "stacks", "Stacks", ICON_POS)
        f:Note(function()
            return "Above the icon is for the aura groups (Buffs, your own aura icons): the count sits on the icon's top border, their time is drawn a little smaller, and room is left for it. The main, Utility and cooldown icons show the count inside the same top corner at exactly the size you set (a big count can overlap the time), so the gaps between groups stay at one pixel."
        end, 58)
    end
    f:Buttons({
        { "Reset text positions", function()
            -- (T-776) with the group's own positions on: back to the shared layout's; else the shared layout to the defaults
            if HasOwnLayout() and type(NS.db.textLayout) == "table" then
                NS.Set(Style().textLayout, kind, NS.CopyTable(NS.db.textLayout[kind]), RoomHint(kind, "stacks"))
            else
                NS.Set(NS.db.textLayout, kind, NS.CopyTable(NS.DEFAULTS.textLayout[kind]), RoomHint(kind, "stacks"))
            end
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
    f:Row("Width", Slider(40, 600, 1, StyleGet("width"), StyleSet("width")), function() return not Matching() end, nil,
        { help = "Bar width in pixels. Greyed while the group takes its width from the frame it is anchored to." })
    f:Row("Height", Slider(4, 60, 1, StyleGet("height"), StyleSet("height")))
    f:Row("Gap between segments", Slider(0, 12, 1, function() return Style().pipGap or 2 end, StyleSet("pipGap")), nil, nil,
        { help = "The space in pixels between one segment and the next." })
    f:Row("Spacing between bars", Slider(-5, 30, 1, StyleGet("spacing"), StyleSet("spacing")), nil, nil,
        { help = "The gap in pixels between one bar and the next. A negative number makes them overlap." })
    f:Row("Bars grow", Drop(function() return NS.GROW_V end, StyleGet("grow"), StyleSet("grow")))
    f:Row("Fill from the right", Toggle(StyleGet("reverseFill"), StyleSet("reverseFill")), nil, nil,
        { default = Def("reverseFill"), help = "The segments fill from the right instead of from the left." })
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
    end, nil, true, { default = Def("texture") })
    f:Section("Colors")
    f:Row("Class color", Toggle(StyleGet("classColor"), StyleSet("classColor")), nil, nil,
        { default = Def("classColor"), help = "Fills the segments with your class colour instead of the fill colour below." })
    f:Row("Fill color", Swatch(StyleGet("fillColor"), StyleSet("fillColor"), true), function() return not Style().classColor end, nil,
        { default = Def("fillColor") })
    f:Row("Shade the first segments", Toggle(function() return Style().resGradient == true end, StyleSet("resGradient")), nil, nil,
        { help = "Makes the first segments a little darker than the last, so you can read the count at a glance." })
    f:Row("Ease stack changes", Toggle(function() return Style().resSmooth ~= false end, StyleSet("resSmooth")), nil, nil,
        { help = "The fill slides to a new stack count instead of jumping." })
    f:Section("Background")
    f:Row("Background texture", function(cell)
        return UI.MediaPicker(cell, 300, "statusbar", StyleGet("bgTexture"), StyleSet("bgTexture"),
            function() return { 0.55, 0.57, 0.62 } end)
    end, nil, true, { default = Def("bgTexture") })
    f:Row("Background color", Swatch(StyleGet("bgColor"), StyleSet("bgColor"), true), nil, nil, { default = Def("bgColor") })
    f:Note(function() return "An aura with its own color (aura page) uses that instead." end)
    f:Section("Border")
    f:Row("Border", Toggle(StyleGet("border"), StyleSet("border")), nil, nil, { default = Def("border") })
    f:Row("Border color", Swatch(StyleGet("borderColor"), StyleSet("borderColor"), true), function() return Style().border end, nil,
        { default = Def("borderColor") })
    f:Row("Border size", Slider(1, 6, 1, StyleGet("borderSize"), StyleSet("borderSize")), function() return Style().border end, nil,
        { default = Def("borderSize"), help = "Border thickness in pixels." })
    f:Finish()

    f = FormIn(H.text, kind, "text", 6, 20, FORM_W)
    f:Section("Font")
    f:Row("Font", function(cell)
        return UI.MediaPicker(cell, 300, "font", StyleGet("font"), StyleSet("font"))
    end, nil, true, { default = Def("font") })
    f:Row("Outline", Drop(OUTLINES, StyleGet("outline"), StyleSet("outline")), nil, nil, { default = Def("outline") })
    f:Section("Stack count")
    f:Row("Show the count", Toggle(function() return Style().resShowCount ~= false end, StyleSet("resShowCount")), nil, nil,
        { help = "Shows the current stack number next to the segments." })
    f:Row("Count position", Drop(function() return { { "On the bar, right", "RIGHT" }, { "On the bar, center", "CENTER" }, { "Right of the bar", "OUTRIGHT" } } end,
        function() return Style().resCountPos or "RIGHT" end, StyleSet("resCountPos")), function() return Style().resShowCount ~= false end)
    f:Row("Count size", Slider(6, 32, 1, function() return NS.StackSize(Style(), "bars") end, StyleSet("stackSize")),
        function() return Style().resShowCount ~= false end, nil, { default = DefScaled("stackSize") })
    f:Section("Name")
    f:Row("Show the name above", Toggle(function() return Style().resShowName == true end, StyleSet("resShowName")), nil, nil,
        { help = "Writes the aura's name above the bar." })
    f:Row("Name size", Slider(6, 32, 1, function() return NS.FontSize(Style(), "bars") end, StyleSet("fontSize")),
        function() return Style().resShowName == true end, nil, { default = DefScaled("fontSize") })
    f:Finish()

    UI.refreshers[#UI.refreshers + 1] = function()
        if p:IsShown() and KindOf(CurrentGroup()) == kind then set.preview:Show(CurrentGroup(), Spec(), nil) end
    end
    EmptyState(p, kind, set)
end

-- (T-757) Text groups: cooldowns and items as one line each, "icon  name  time left" (Render/BarsText.lua). The geometry reuses the
-- bar keys (width, height, spacing, grow), worded as lines; the look keys are textAlign / textOrder / textReady / textWithin /
-- textNameColor / textTimeColor (Core/Data.lua). Rows carry a default so the reset X and the section Reset work.
local function BuildTextGroupPage()
    local kind = "text"
    local p, set = TabbedPage(kind,
        function()
            if KindOf(CurrentGroup()) ~= kind then return "Text groups" end
            if O.editAll then return "Every text group" end
            return GroupName(CurrentGroup())
        end,
        function() return "Cooldowns and items as lines of text: the spell name and the time left, counting down." end,
        { { "layout", "Layout" }, { "appearance", "Appearance" }, { "text", "Text" } },
        "textTab", 46)
    O.textTab = O.textTab or "layout"
    set.editBar = EditBar(p, kind)
    local H = set.holders
    -- a new text group starts at these (Core/Data.lua NS.NewGroup: 18 high, 200 wide on this screen's scale, 2 apart, whole seconds)
    local function TextDefScaled(key, base)
        return function()
            local Sc = NS.Scale
            if Sc and Sc.Scaled and Sc.ScreenFactor then return Sc.Scaled(base, Sc.ScreenFactor(), key) end
            return base
        end
    end

    local f = FormIn(H.layout, kind, "layout", 6, 20, FORM_W)
    GroupRows(f, kind)
    f:Section("Line size and growth")
    f:Row("Line width", Slider(60, 600, 1, StyleGet("width"), StyleSet("width")), function() return not Matching() end, nil,
        { default = TextDefScaled("width", 200), help = "Line width in pixels. Greyed while the group takes its width from the frame it is anchored to." })
    f:Row("Line height", Slider(6, 60, 1, StyleGet("height"), StyleSet("height")), nil, nil, { default = TextDefScaled("height", 18) })
    f:Row("Spacing between lines", Slider(-5, 30, 1, StyleGet("spacing"), StyleSet("spacing")), nil, nil,
        { default = 2, help = "The gap in pixels between one line and the next. A negative number makes them overlap." })
    f:Row("Lines grow", Drop(function() return NS.GROW_V end, StyleGet("grow"), StyleSet("grow")), nil, nil, { default = Def("grow") })
    f:Section("Line content")
    f:Row("Name and time order", Drop(function() return { { "Name, then time", "NAME_TIME" }, { "Time, then name", "TIME_NAME" } } end,
        StyleGet("textOrder"), StyleSet("textOrder"), 170), nil, nil, { default = Def("textOrder") })
    f:Row("Alignment", Drop(function() return { { "Left", "LEFT" }, { "Center", "CENTER" }, { "Right", "RIGHT" } } end,
        StyleGet("textAlign"), StyleSet("textAlign")), nil, nil,
        { default = Def("textAlign"), help = "Where the name and time sit in the line. Center puts the two side by side around the middle." })
    f:Finish()

    f = FormIn(H.appearance, kind, "appearance", 6, 20, FORM_W)
    f:Section("Icon")
    f:Row("Show icon", Toggle(StyleGet("showIcon"), StyleSet("showIcon")), nil, nil, { default = true })
    f:Row("Icon side", Drop(function() return { { "Left", "LEFT" }, { "Right", "RIGHT" } } end, StyleGet("iconSide"), StyleSet("iconSide")),
        function() return Style().showIcon end, nil, { default = Def("iconSide") })
    f:Section("Colors")
    f:Row("Name color", Swatch(StyleGet("textNameColor"), StyleSet("textNameColor"), true), nil, nil, { default = Def("textNameColor") })
    f:Row("Time color", Swatch(StyleGet("textTimeColor"), StyleSet("textTimeColor"), true), nil, nil, { default = Def("textTimeColor") })
    f:Finish()

    f = FormIn(H.text, kind, "text", 6, 20, FORM_W)
    f:Section("Font")
    f:Row("Font", function(cell)
        return UI.MediaPicker(cell, 300, "font", StyleGet("font"), StyleSet("font"))
    end, nil, true, { default = Def("font") })
    f:Row("Outline", Drop(OUTLINES, StyleGet("outline"), StyleSet("outline")), nil, nil, { default = Def("outline") })
    f:Row("Time font size", Slider(6, 32, 1, function() return NS.FontSize(Style(), "bars") end, StyleSet("fontSize")), nil, nil,
        { default = DefScaled("fontSize"), help = "The size of the time text. The name follows it until you give the name its own size." })
    f:Row("Name font size", Slider(6, 32, 1, function() return NS.NameSize(Style(), "bars") end, StyleSet("nameSize")), nil, nil,
        { help = "The size of the name text. Leave it equal to the time size for one size for both.",
          isSet = function() return Style().nameSize ~= nil end,
          reset = function() StyleSet("nameSize")(nil) end, unsetText = "Reset: the name follows the time size" })
    f:Section("Name and time")
    f:Row("Show name", Toggle(StyleGet("showName"), StyleSet("showName")), nil, nil, { default = Def("showName") })
    f:Row("Show time", Toggle(StyleGet("showTime"), StyleSet("showTime")), nil, nil, { default = Def("showTime") })
    f:Row("Time format", Drop(TIME_FORMATS, StyleGet("timeFormat"), StyleSet("timeFormat"), 200), nil, nil,
        { default = "dec0", help = "How the time left is written, for example 4, 4.3 or 0:04." })
    f:Row("Cooldown time follows the cooldown rate (like action buttons)", Toggle(
        function() return NS.db.cdRateText ~= false end,
        function(v) NS.Set(NS.db, "cdRateText", v, "cdrate") end), nil, nil,
        { help = "Shows the time the way the action buttons do when something speeds up your cooldowns. Applies to every group of the profile." })
    f:Section("Custom text")
    f:Row("Text between name and time", function(cell)
        local ed = StyleSet("textCustom")
        return UI.Edit(cell, 220, function() return Style().textCustom or "" end, function(v)
            if (v or "") ~= (Style().textCustom or "") then ed(v or "") end
        end)
    end, nil, nil, { default = "", help = "Shown on every line of the group, between the spell name and the time. A spell can have its own (the spell's page). Empty: nothing." })
    f:Row("When the line doesn't fit", Drop(function()
        return { { "Shorten the name (…)", "SHORTEN" }, { "Wrap to a row below", "BELOW" }, { "Wrap to a row above", "ABOVE" } }
    end, StyleGet("textOverflow"), StyleSet("textOverflow"), 190), nil, nil,
        { default = Def("textOverflow"), help = "Too narrow for the name, your text and the time: the line wraps like a sentence onto a second row. Every line of the group then becomes two rows high." })
    f:Row("Custom text size", Slider(6, 32, 1, function() return Style().textCustomSize or NS.NameSize(Style(), "bars") end,
        StyleSet("textCustomSize")), nil, nil, { help = "The size of your text between the name and the time. Leave it equal to the name size for the same size.",
          isSet = function() return Style().textCustomSize ~= nil end,
          reset = function() StyleSet("textCustomSize")(nil) end, unsetText = "Reset: the text follows the name size" })
    f:Row("Custom text color", Swatch(StyleGet("textCustomColor"), StyleSet("textCustomColor"), true), nil, nil, { default = Def("textCustomColor") })
    f:Section("When lines show")
    f:Row("Only show in the last seconds", Slider(0, 60, 1, StyleGet("textWithin"), StyleSet("textWithin")), nil, nil,
        { default = Def("textWithin"), unit = "s", help = "A line appears only when its cooldown has this many seconds left. 0 shows it for the whole cooldown. Also on the Layout tab under Showing." })
    f:Finish()

    UI.refreshers[#UI.refreshers + 1] = function()
        if p:IsShown() and KindOf(CurrentGroup()) == kind then set.preview:Show(CurrentGroup(), Spec(), nil) end
    end
    EmptyState(p, kind, set)
end

S.pageBuilders.bars = function() BuildDisplayPage("bars") end
S.pageBuilders.icons = function() BuildDisplayPage("icons") end
S.pageBuilders.resources = BuildResourceGroupPage
S.pageBuilders.text = BuildTextGroupPage
