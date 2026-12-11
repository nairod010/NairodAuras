-- Welcome: a short guide in the options window's look that builds a new
-- player's bars in four steps (welcome, choose what to show, pick a look,
-- done). Step 2 only chooses; step 3 builds what is ticked in the look picked
-- (a new player), or asks before it changes the look of groups you already
-- have ("Use this look" / "Keep my look"). It opens
-- by itself once on a new install (NS.MaybeOpenWelcome), from /mab welcome
-- and from the General page.
--
-- How it closes, and what that does to the "finished" flag (NS.WelcomeDone):
--   the X, Skip, Finish, Open options   finished: it doesn't come by itself again
--   Esc, the game closing special frames, Blizzard's settings window opening,
--   the options window opening           only hidden: not finished (a new
--                                         player sees it again at the next login)
--   combat starting, or Blizzard's settings window being open
--                                         hidden for a while, back on the same
--                                         step with the same ticks when it ends
-- It takes no keyboard focus and has no full-screen catcher, so movement and
-- spells keep working. Nothing is built in combat.
local ADDON, NS = ...
local UI = NS.UI
local C = UI.C

local W = {}
NS.Welcome = W

local WIN_W, PAD = 640, 24                        -- wide enough for three look cards in a row
local CW = WIN_W - 2 * PAD                       -- content width
local HEAD_H, FOOT_H = 78, 62

-- A before / after picture for the first step: put two texture paths here and
-- it is drawn (side by side, under the text). While they are nil nothing is.
W.PICTURES = { before = nil, after = nil, height = 120 }

-- the lists of step 2, in build order, with the words the player sees
local CARDS = {
    { key = "essential", title = "Main cooldowns" },
    { key = "utility", title = "Utility" },
    { key = "buffs", title = "Buffs" },
    { key = "bars", title = "Tracked bars" },
}
local MAX_ICONS = 6

local F                                          -- the window, built on first use
local STEPS = {}                                 -- filled below
local state = {
    step = 1,
    ticks = {},                                  -- key -> true / false
    lists = {},                                  -- key -> { list, why, fresh, total, icons }
    msg = nil,                                   -- step 3: what the last build said
    openFailed = false,                          -- step 1: the setting would not open
    firstGid = nil,                              -- the first group built here
    look = NS.Looks.DEFAULT,                     -- step 3: the look picked (kept going back)
    fresh = true,                                -- step 3: the profile has no groups yet
    partial = false,                             -- step 3: a build made groups but did not finish
}
local active = false                             -- open, or waiting to come back
local resume = nil                               -- nil | "combat" | "settings"
local hiding = false                             -- we are hiding it ourselves
local building = false
local HidePrompt = function() end                -- the "Set up this spec?" prompt (end of the file)

local ev = CreateFrame("Frame")
local EVENTS = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "CVAR_UPDATE",
    "COOLDOWN_VIEWER_DATA_LOADED", "COOLDOWN_VIEWER_TABLE_HOTFIXED", "TRAIT_CONFIG_UPDATED" }

local function EventOK(name)
    return C_EventUtils == nil or C_EventUtils.IsEventValid == nil or C_EventUtils.IsEventValid(name)
end

local function Listen(on)
    if on then
        for _, e in ipairs(EVENTS) do
            if EventOK(e) then ev:RegisterEvent(e) end
        end
        ev:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
    else
        ev:UnregisterAllEvents()
    end
end

----------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------

-- text width at the window's own scale and font
local function TextW(text, size)
    UI.SetFont(F.measure, size or 12)
    F.measure:SetText(text)
    return math.ceil(F.measure:GetStringWidth())
end

-- a wrapped paragraph; returns its height once set
local function Para(parent, size, color)
    local fs = UI.Text(parent, "", size or 13, color or C.text)
    fs:SetWordWrap(true)
    fs:SetJustifyV("TOP")
    fs:SetWidth(CW)
    return fs
end
local function SetPara(fs, text, width)
    fs:SetWidth(width or CW)
    fs:SetText(text)
    return math.ceil(fs:GetStringHeight()) + 2
end

local function Place(region, parent, x, y)
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

local function FitButton(b, text, minW)
    b:SetLabel(text)
    b:SetWidth(math.max(minW or 80, TextW(text, 12) + 28))
end

----------------------------------------------------------------------------
-- Step 1: welcome, and is the Cooldown Manager on
----------------------------------------------------------------------------

local function Label(globalName, fallback)
    local v = _G[globalName]
    return type(v) == "string" and v or fallback
end

-- where to find the setting by hand (names from the game's own strings)
local function FindHint()
    return ("Open the game menu, then Options > %s > %s, and tick \"%s\"."):format(
        Label("SETTING_GROUP_GAMEPLAY", "Gameplay"), Label("ADVANCED_OPTIONS_LABEL", "Advanced Options"),
        Label("ENABLE_COOLDOWN_VIEWER", "Enable Cooldown Manager"))
end

local function CooldownManagerState()
    local M = NS.Mirror
    if M and M.CooldownManagerState then
        local ok, s, why = pcall(M.CooldownManagerState)
        if ok then return s, why end
    end
    return "unknown", nil
end

local function OpenSetting()
    local M = NS.Mirror
    if not (M and M.OpenCooldownManagerSetting) or InCombatLockdown() then
        state.openFailed = true
        W.Update()
        return
    end
    -- Blizzard's settings window must not end up behind ours: hide ours, and
    -- bring it back on this step when that window closes. Opening it may also
    -- close special frames, so we say first that this hide is ours.
    resume, hiding = "settings", true
    local ok, opened = pcall(M.OpenCooldownManagerSetting)
    if ok and opened and SettingsPanel and SettingsPanel:IsShown() then
        if not W.settingsHooked then
            W.settingsHooked = true
            SettingsPanel:HookScript("OnHide", function() W.AfterSettings() end)
        end
        if F:IsShown() then F:Hide() end
        hiding = false
        NS.Display.UpdatePreview()
    else
        resume, hiding = nil, false
        state.openFailed = true
        if active and not F:IsShown() then F:Show() end
        W.Update()
    end
end

local function BuildStep1(S)
    S.text = Para(S, 13)
    S.box = CreateFrame("Frame", nil, S)
    S.box:SetWidth(CW)
    UI.Tex(S.box, "BACKGROUND", { 0.94, 0.38, 0.38, 0.10 }):SetAllPoints()
    S.boxLine = UI.Outline(S.box, { 0.94, 0.38, 0.38, 0.55 })
    S.boxText = Para(S.box, 12)
    S.boxText:SetPoint("TOPLEFT", 12, -10)
    S.open = UI.Button(S.box, "Open the setting", 140, 26, OpenSetting, "danger")
    S.pic = CreateFrame("Frame", nil, S)
    S.pic.before = S.pic:CreateTexture(nil, "ARTWORK")
    S.pic.after = S.pic:CreateTexture(nil, "ARTWORK")
end

local function UpdateStep1(S)
    local y = 0
    y = y + SetPara(S.text, "NairodCDM takes the abilities and buffs in Blizzard's Cooldown Manager and shows them as your own bars and icons. A few quick steps set it up.") + 12

    local st, reason = CooldownManagerState()
    local msg, canOpen
    if st == "off" then
        msg = "The Cooldown Manager is turned off. It has to be on for your bars to fill."
        canOpen = true
    elseif st == "unknown" and type(reason) == "string" then
        local why = reason:match("^unavailable: (.+)$")
        if why then msg = "The game says the Cooldown Manager isn't available: " .. why end
    end
    if msg and canOpen and state.openFailed then msg = msg .. " " .. FindHint() end
    S.box:SetShown(msg ~= nil)
    if msg then
        local th = SetPara(S.boxText, msg, CW - 24)
        local h = 10 + th + 10
        S.open:SetShown(canOpen == true)
        if canOpen then
            FitButton(S.open, "Open the setting", 140)
            S.open:ClearAllPoints()
            S.open:SetPoint("TOPLEFT", S.box, "TOPLEFT", 12, -(10 + th + 8))
            h = h + 8 + 26
        end
        S.box:SetHeight(h)
        Place(S.box, S, 0, y)
        y = y + h + 12
    end

    -- the before / after picture, only when there are files for it
    local P = W.PICTURES
    local show = P.before ~= nil and P.after ~= nil
    S.pic:SetShown(show)
    if show then
        local w = math.floor((CW - 12) / 2)
        S.pic:SetSize(CW, P.height)
        Place(S.pic, S, 0, y)
        S.pic.before:SetTexture(P.before)
        S.pic.before:SetSize(w, P.height)
        S.pic.before:SetPoint("TOPLEFT")
        S.pic.after:SetTexture(P.after)
        S.pic.after:SetSize(w, P.height)
        S.pic.after:SetPoint("TOPRIGHT")
        y = y + P.height + 12
    end
    Place(S.text, S, 0, 0)
    return y
end

----------------------------------------------------------------------------
-- Step 2: choose what to show, and build it
----------------------------------------------------------------------------

-- read the four lists again (the spec, the talents or the Manager's data changed)
local function ReadLists()
    NS.Catalog.Dirty()
    local tag = NS.SpecKey()
    for _, card in ipairs(CARDS) do
        local info = { fresh = 0, total = 0, icons = {} }
        local list, why = NS.Layouts.Entries(card.key)
        if not list then
            info.why = (why == "in combat") and "not in combat" or "can't be read now"
            info.unreadable = true
        else
            info.total = #list
            for _, e in ipairs(list) do
                if not NS.HasBar(e, tag) then
                    info.fresh = info.fresh + 1
                    if #info.icons < MAX_ICONS and e.icon then info.icons[#info.icons + 1] = e.icon end
                end
            end
            if info.total == 0 then
                info.why = "nothing here for this spec"
            elseif info.fresh == 0 then
                info.why = "already added"
            end
        end
        info.enabled = info.why == nil
        if state.ticks[card.key] == nil then state.ticks[card.key] = true end
        state.lists[card.key] = info
    end
end

-- the lists are read when a step shows and when the game's data changes, not
-- on every tick of a box. Returns true when they were read again.
local function EnsureLists()
    if state.stale or not state.lists.essential then
        ReadLists()
        state.stale = false
        return true
    end
    return false
end

-- does the profile have a group in any spec? (a new player has none)
local function AnyGroups()
    local specs = NS.db and NS.db.specs
    if type(specs) == "table" then
        for _, spec in pairs(specs) do
            if type(spec) == "table" and type(spec.groupOrder) == "table" and #spec.groupOrder > 0 then return true end
        end
    end
    return #NS.GroupIDs(NS.SpecKey()) > 0
end

local function AnyTicked()
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and info.enabled and state.ticks[card.key] then return true end
    end
    return false
end

-- true when nothing is left to add but there is something tracked already
local function AllHave()
    local any = false
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and (info.enabled or info.unreadable) then return false end
        if info and info.total > 0 and info.fresh == 0 then any = true end
    end
    return any
end

-- true when no list has anything to add and none is merely unreadable
local function NothingToBuild()
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if not info or info.enabled or info.unreadable then return false end
    end
    return not AllHave()
end

local function BuildCard(S, card)
    local b = CreateFrame("Button", nil, S)
    b:SetSize(CW, 60)
    b.bg = UI.Tex(b, "BACKGROUND", { 1, 1, 1, 0.04 })
    b.bg:SetAllPoints()
    b.outline = UI.Outline(b, C.edge)
    UI.Tex(b, "HIGHLIGHT", { 1, 1, 1, 0.05 }):SetAllPoints()
    -- the tick box
    b.box = CreateFrame("Frame", nil, b)
    b.box:SetSize(22, 22)
    b.box:SetPoint("LEFT", 14, 0)
    b.boxBg = UI.Tex(b.box, "BACKGROUND", C.field)
    b.boxBg:SetAllPoints()
    b.boxLine = UI.Outline(b.box, C.edge)
    b.tick = {}
    for i, spec in ipairs({ { 7, -45, -3, -2 }, { 13, 55, 3, 0.5 } }) do
        local s = UI.Tex(b.box, "OVERLAY", C.accent)
        s:SetSize(spec[1], 2)
        s:SetRotation(math.rad(spec[2]))
        s:SetPoint("CENTER", b.box, "CENTER", spec[3], spec[4])
        b.tick[i] = s
    end
    b.title = UI.Text(b, card.title, 14, C.text)
    b.title:SetPoint("TOPLEFT", 52, -9)
    b.count = UI.Text(b, "", 12, C.dim, "RIGHT")
    b.count:SetPoint("TOPRIGHT", -12, -11)
    b.icons = {}
    for i = 1, MAX_ICONS do
        local t = b:CreateTexture(nil, "ARTWORK")
        t:SetSize(22, 22)
        t:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        t:SetPoint("TOPLEFT", 52 + (i - 1) * 26, -31)
        b.icons[i] = t
    end
    b.why = UI.Text(b, "", 12, C.dim)
    b.why:SetPoint("TOPLEFT", 52, -33)
    b:SetScript("OnClick", function()
        local info = state.lists[card.key]
        if not (info and info.enabled) or building then return end
        state.ticks[card.key] = not state.ticks[card.key]
        W.Update()
    end)
    b.key = card.key
    return b
end

local function BuildStep2(S)
    S.cards = {}
    for i, card in ipairs(CARDS) do S.cards[i] = BuildCard(S, card) end
    S.note = Para(S, 12, C.dim)
end

local function UpdateStep2(S)
    EnsureLists()
    local y = 0
    for i, card in ipairs(CARDS) do
        local b, info = S.cards[i], state.lists[card.key]
        Place(b, S, 0, y)
        y = y + 66
        local on = state.ticks[card.key] and info.enabled
        b:SetAlpha(info.enabled and 1 or 0.5)
        for _, t in ipairs(b.tick) do t:SetShown(on == true) end
        b.boxLine(on and C.accent or C.edge)
        b.bg:SetVertexColor(1, 1, 1, on and 0.07 or 0.04)
        local count = info.enabled and ("%d to add"):format(info.fresh) or ""
        b.count:SetText(count)
        for j, t in ipairs(b.icons) do
            local ic = info.enabled and info.icons[j]
            t:SetShown(ic ~= nil and ic ~= false)
            if ic then t:SetTexture(ic) end
        end
        b.why:SetShown(not info.enabled)
        b.why:SetText(info.why or "")
        -- the title keeps clear of the count, whatever the font
        b.title:SetWidth(math.max(40, CW - 52 - 12 - TextW(count, 12) - 10))
    end
    y = y + 2
    local noteText
    if AllHave() then
        noteText = "You already have these. Go on to the next step."
    elseif NothingToBuild() then
        noteText = "There is nothing to build for this spec yet. You can add auras later in the options."
    end
    if noteText then
        local h = SetPara(S.note, noteText, CW)
        Place(S.note, S, 0, y)
        S.note:Show()
        y = y + h + 6
    else
        S.note:Hide()
    end
    return y
end

----------------------------------------------------------------------------
-- Step 3: pick a look, and build
----------------------------------------------------------------------------

local function Red(text) return "|cffff8080" .. text .. "|r" end

-- The ticked lists, built in the given look: a look id, a function(style, key)
-- (as Layouts' opts.look takes) or nil (as Layouts makes them without one).
-- Returns "done" (something was built), "nothing" (nothing ticked or nothing
-- new) or "failed" (state.msg says why; whatever was made stays). Out of
-- combat only; a second call only makes what is still missing.
local function RunBuild(look)
    EnsureLists()
    local keys = {}
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and info.enabled and state.ticks[card.key] then keys[#keys + 1] = card.key end
    end
    if #keys == 0 then return "nothing" end
    building = true
    local opts
    if type(look) == "function" then opts = { look = look }
    elseif look then opts = { look = NS.Looks.ForBuild(look) } end
    local ok, res = pcall(NS.Layouts.Build, keys, NS.SpecKey(), opts)
    building = false
    state.stale = true                           -- what is tracked has changed
    if not ok then
        NS.Error("welcome", res)
        state.msg = Red("Something went wrong while building. Nothing more was added.")
        return "failed"
    end
    if #res.made > 0 then
        state.partial = true
        if not state.firstGid then state.firstGid = res.made[1].gid end
    end
    local problem
    if res.aborted then
        problem = "Couldn't read the Cooldown Manager" .. (res.aborted.why and (" (" .. tostring(res.aborted.why) .. ")") or "") .. ". "
            .. ((#res.made > 0) and "What was read is built; try again for the rest." or "Nothing was built.")
    else
        for _, s in ipairs(res.skipped) do
            if s.reason == "error" then problem = "Something went wrong building " .. s.name .. "; the others are done." end
        end
    end
    if problem then
        state.msg = Red(problem)
        return "failed"
    end
    return #res.made > 0 and "done" or "nothing"
end

-- common start of the three buttons: nothing in combat, one at a time
local function CanBuild()
    if building then return false end
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return false
    end
    state.msg = nil
    return true
end

-- a new player: build what is ticked in the look, then the same look for the
-- resource, cast and GCD bars
local function BuildNew()
    if not CanBuild() then return end
    -- a retry after a partial build: the groups made before may have another
    -- look (a different one was picked meanwhile), so the whole spec gets it
    local again = state.partial
    local r = RunBuild(state.look)
    if r == "failed" then W.Update() return end
    if r == "nothing" and not state.partial then
        state.msg = Red("Nothing new to add.")
        W.Update()
        return
    end
    local ok, why
    if again then ok, why = NS.Looks.Apply(state.look, NS.SpecKey()) else ok, why = NS.Looks.ApplyBars(state.look) end
    if not ok then
        state.msg = Red("Your bars are built, but the look couldn't be set on the resource and cast bars (" .. tostring(why) .. "). Try again.")
        W.Update()
        return
    end
    W.Go(state.step + 1)
end

-- "bars" or "icons" (a resource group is neither): what Layouts matches on
local function DisplayOf(style)
    local d = style and style.display
    return d == "icons" and "icons" or (d ~= "resources" and "bars" or nil)
end

-- the style of one of your groups in ANOTHER spec to copy for a new group of
-- this list, when this spec has no group shown that way (Layouts only looks
-- in the spec it builds in, and would fall back to the plain defaults). The
-- same list first, else any group shown that way; specs in a fixed order.
local function OtherSpecStyle(key)
    local display = key == "bars" and "bars" or "icons"
    local here = NS.SpecKey()
    for _, gid in ipairs(NS.GroupIDs(here)) do
        local g = NS.Group(gid)
        if g and DisplayOf(g.style) == display then return nil end    -- Layouts copies from it
    end
    local specs = NS.db and NS.db.specs
    if type(specs) ~= "table" then return nil end
    local names = {}
    for name in pairs(specs) do if tostring(name) ~= here then names[#names + 1] = tostring(name) end end
    table.sort(names)
    local any, plain
    for _, name in ipairs(names) do
        local spec = specs[name] or specs[tonumber(name)]
        for _, gid in ipairs(type(spec) == "table" and spec.groupOrder or {}) do
            local g = NS.Group(gid)
            if g and type(g.style) == "table" and DisplayOf(g.style) == display then
                if g.cdmList == key then return g.style, g.cdmList == "utility" end
                if not any then any = g end
                if not plain and g.cdmList ~= "utility" then plain = g end    -- Utility icons are 5 px smaller
            end
        end
    end
    local pick = plain or any
    if not pick then return nil end
    return pick.style, pick.cdmList == "utility"
end

-- does this spec have an Essential group? (Layouts sizes Utility from it)
local function HasEssential()
    for _, gid in ipairs(NS.GroupIDs(NS.SpecKey())) do
        local g = NS.Group(gid)
        if g and g.cdmList == "essential" then return true end
    end
    return false
end

-- groups exist, "Keep my look": build what is ticked with the look you already
-- have: a spec with no group of a kind takes it from your other specs
local function KeepLook()
    if not CanBuild() then return end
    local sources, small = {}, {}                -- found before building, so a new group is never one
    for _, card in ipairs(CARDS) do
        local style, isUtility = OtherSpecStyle(card.key)
        sources[card.key], small[card.key] = style or false, isUtility == true
    end
    local function Copy(style, key)
        local src = sources[key]
        if not src then return end
        for k, v in pairs(src) do
            if k ~= "display" then style[k] = type(v) == "table" and NS.CopyTable(v) or v end
        end
        -- A Utility group copied from another spec's Utility group is already 5 px
        -- smaller than that spec's Essential. Layouts takes 5 px off once more
        -- when this spec has no Essential group to size it from (its own size
        -- is the reference then): add the 5 back so the icons end up the same.
        if key == "utility" and small[key] and not HasEssential() then
            if style.iconWidth == nil and style.iconHeight == nil then
                style.iconSize = (style.iconSize or 36) + 5
            else
                local w, h = style.iconWidth or style.iconSize or 36, style.iconHeight or style.iconSize or 36
                style.iconWidth, style.iconHeight = w + 5, h + 5
            end
        end
    end
    if RunBuild(Copy) == "failed" then W.Update() return end
    W.Go(state.step + 1)
end

-- groups exist, "Use this look": after the player agrees, build what is
-- ticked and put the look on every group of this spec and the profile's bars
local function UseLook()
    if building then return end
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return
    end
    local id = state.look
    UI.Dialog({
        owner = F,
        title = "Use this look?",
        text = "This replaces the look (fonts, textures, colours and sizes) of all groups of this spec and of the resource, cast and GCD bars. Your spells and positions stay.",
        accept = "Use this look",
        cancel = "Cancel",
        danger = true,
        onAccept = function()
            if not (F and F:IsShown() and active) then return end
            if not CanBuild() then return end
            if RunBuild(nil) == "failed" then W.Update() return end
            local ok, why = NS.Looks.Apply(id, NS.SpecKey())
            if not ok then
                state.msg = Red("The look couldn't be set (" .. tostring(why) .. "). Try again.")
                W.Update()
                return
            end
            W.Go(state.step + 1)
        end,
    })
end

local function BuildStepLook(S)
    S.text = Para(S, 13)
    S.picker = NS.LookPicker.New(S, {
        cols = 3, gap = 12, cardW = math.floor((CW - 24) / 3), previewH = 96,
        onSelect = function(id) state.look = id end,
    })
    S.msgText = Para(S, 12)
end

local function UpdateStepLook(S)
    if EnsureLists() then S.picker:Invalidate() end
    -- after a build that made groups the profile has some, but the step stays as it was
    if not state.partial then state.fresh = not AnyGroups() end
    local text = state.fresh
        and "Pick a look for your bars. You can change it later in the options."
        or "Pick a look, or keep your own. A look replaces the fonts, textures and colours of this spec's groups."
    local y = SetPara(S.text, text) + 10
    Place(S.text, S, 0, 0)
    S.picker:SetSelected(state.look)
    Place(S.picker.frame, S, 0, y)
    y = y + S.picker.height + 10
    if state.msg then
        local h = SetPara(S.msgText, state.msg, CW)
        Place(S.msgText, S, 0, y)
        S.msgText:Show()
        y = y + h + 4
    else
        S.msgText:Hide()
    end
    return y
end

----------------------------------------------------------------------------
-- Step 4: put them where you want ("Move my bars" opens unlock mode)
----------------------------------------------------------------------------

local function ClearHint()
    if NS.Unlock and NS.Unlock.SetHint then NS.Unlock.SetHint(nil) end
end

-- is there a group of this spec on screen to move?
local function AnyVisibleGroup()
    for _, gid in ipairs(NS.GroupIDs(NS.SpecKey())) do
        if NS.IsLiveGroup(gid) then return true end
    end
    return false
end

-- Hide the guide ourselves (not finished, the same step afterwards) and open
-- unlock mode with its one-line hint. The guide comes back from
-- W.AfterUnlock, which U.Exit calls however unlock mode ends.
local function MoveBars()
    if building then return end
    local U = NS.Unlock
    if not (U and U.SetHint and U.OnExit) then return end
    if InCombatLockdown() then
        state.msg = Red("Not in combat. Try again when it ends.")
        W.Update()
        return
    end
    state.msg = nil
    resume, hiding = "unlock", true
    F:Hide()
    hiding = false
    U.SetHint("Drag a group, then press Lock & save.")
    NS.Display.SetLocked(false)
    if not U.active then                         -- it would not open: stay as we were
        ClearHint()
        resume = nil
        if active and not F:IsShown() then F:Show() end
    end
end

local function BuildStepPlace(S)
    S.text = Para(S, 13)
    S.msgText = Para(S, 12)
end

local function UpdateStepPlace(S)
    local text = AnyVisibleGroup()
        and "Your bars are under the middle of the screen. You can drag them anywhere."
        or "There are no groups in this spec to move yet. Go on to the next step."
    local y = SetPara(S.text, text) + 10
    Place(S.text, S, 0, 0)
    if state.msg then
        local h = SetPara(S.msgText, state.msg, CW)
        Place(S.msgText, S, 0, y)
        S.msgText:Show()
        y = y + h + 4
    else
        S.msgText:Hide()
    end
    return y
end

----------------------------------------------------------------------------
-- Step 5: done
----------------------------------------------------------------------------

local function BuildStep3(S)
    S.lead = Para(S, 13)
    S.items = {}
    for i = 1, 3 do
        local dot = UI.Tex(S, "ARTWORK", C.accent)
        dot:SetSize(5, 5)
        local fs = Para(S, 13)
        S.items[i] = { dot = dot, text = fs }
    end
end

local function UpdateStep3(S)
    local y = SetPara(S.lead, "You're set. Your bars are on screen with sample timers; here is what to remember.") + 12
    Place(S.lead, S, 0, 0)
    local lines = {
        "|cff4fc3f7/mab|r opens the options.",
        "Click an aura in the list to change it.",
        "Each spec has its own bars.",
    }
    for i, it in ipairs(S.items) do
        local h = SetPara(it.text, lines[i], CW - 18)
        Place(it.text, S, 18, y)
        it.dot:ClearAllPoints()
        it.dot:SetPoint("TOPLEFT", S, "TOPLEFT", 4, -(y + 6))
        y = y + h + 8
    end
    return y
end

----------------------------------------------------------------------------
-- The steps (later parts add "Pick a look" and "Put them where you want")
----------------------------------------------------------------------------

STEPS = {
    { id = "welcome", title = "Welcome to NairodCDM", build = BuildStep1, update = UpdateStep1,
      footer = function()
        return { skip = true, primary = { "Next", function() W.Go(state.step + 1) end } }
      end },
    { id = "choose", title = "Choose what to show", build = BuildStep2, update = UpdateStep2,
      footer = function()
        -- you can go on with nothing ticked once you have groups of your own
        local can = AnyTicked() or AllHave() or AnyGroups()
        return { back = true, skip = true,
            primary = { "Next", function() W.Go(state.step + 1) end, can } }
      end },
    { id = "look", title = "Pick a look", build = BuildStepLook, update = UpdateStepLook,
      after = function(S) S.picker:Refresh() end,
      footer = function()
        if state.fresh then
            return { back = true, skip = true,
                primary = { "Build my bars", BuildNew, (AnyTicked() or state.partial) and not building } }
        end
        return { back = true, skip = true,
            second = { "Keep my look", KeepLook },
            primary = { "Use this look", UseLook, not building } }
      end },
    { id = "place", title = "Put them where you want", build = BuildStepPlace, update = UpdateStepPlace,
      footer = function()
        return { back = true, skip = true,
            second = { "Move my bars", MoveBars, AnyVisibleGroup() and not building },
            primary = { "Next", function() W.Go(state.step + 1) end } }
      end },
    { id = "done", title = "You're all set", build = BuildStep3, update = UpdateStep3,
      footer = function()
        return { back = true, second = { "Open options", function() W.OpenOptions() end },
            primary = { "Finish", function() W.Finish() end } }
      end },
}

----------------------------------------------------------------------------
-- The window
----------------------------------------------------------------------------

local function Finished()
    NS.WelcomeDone()
end

-- closes the window for good (the flag is set by the caller)
local function Close()
    ClearHint()
    resume, hiding = nil, true
    if F then F:Hide() end
    hiding = false
    active = false
    Listen(false)
    NS.Display.UpdatePreview()
end

-- hidden from outside (Esc, special frames, Blizzard's settings window): not finished
local function Dropped()
    -- (hiding the whole interface, Alt+Z or a cutscene, runs OnHide too while
    -- the frame is still "shown": that is not a close)
    if hiding or F:IsShown() then return end
    resume = nil
    active = false
    Listen(false)
    NS.Display.UpdatePreview()
end

function W.Finish()
    Finished()
    Close()
end

function W.Skip()
    Finished()
    Close()
    NS.Print("welcome guide skipped. You can bring it back from the General page in /mab.")
end

function W.OpenOptions()
    Finished()
    Close()
    if NS.Options then
        local gid = state.firstGid
        if gid and NS.HasGroup and NS.HasGroup(gid, NS.SpecKey()) and NS.Options.EditGroup then
            NS.Options.EditGroup(gid)
        else
            NS.Options.Open()
        end
    end
end

-- close without finishing (the options window opened)
function W.Hide()
    HidePrompt()                                 -- the options opened: never two windows
    if not active then return end
    resume = nil
    Close()
end

function W.IsShown() return F ~= nil and F:IsShown() end

-- the result is shown with sample timers while the last step is open
function W.WantsPreview()
    local s = F ~= nil and F:IsShown() and STEPS[state.step]
    return s ~= nil and s ~= false and (s.id == "place" or s.id == "done")
end

local function Footer(cfg)
    F.back:SetShown(cfg.back == true)
    F.skip:SetShown(cfg.skip == true)
    F.second:SetShown(cfg.second ~= nil)
    if cfg.second then F.second:Enable(cfg.second[3] ~= false) end
    local p = cfg.primary
    FitButton(F.primary, p[1], 110)
    F.primary.onClick = p[2]
    F.primary:Enable(p[3] ~= false)
    F.primary:ClearAllPoints()
    F.primary:SetPoint("BOTTOMRIGHT", F, "BOTTOMRIGHT", -PAD, 18)
    local right = F.primary
    if cfg.second then
        FitButton(F.second, cfg.second[1], 110)
        F.second.onClick = cfg.second[2]
        F.second:ClearAllPoints()
        F.second:SetPoint("RIGHT", F.primary, "LEFT", -8, 0)
    end
    F.back:ClearAllPoints()
    F.back:SetPoint("BOTTOMLEFT", F, "BOTTOMLEFT", PAD, 18)
    F.skip:ClearAllPoints()
    if cfg.back then
        F.skip:SetPoint("LEFT", F.back, "RIGHT", 8, 0)
    else
        F.skip:SetPoint("BOTTOMLEFT", F, "BOTTOMLEFT", PAD, 18)
    end
end

-- the window scale from the options (as the options window), smaller when the
-- window would not fit the screen (a tall step at a big scale, a small UI)
local function FitScale()
    local want = NS.acct and NS.acct.optScale or 1
    local h, w = F:GetHeight(), F:GetWidth()
    local room = UIParent:GetHeight() - 80      -- the window sits 70 below the top
    local s = math.min(want, room / math.max(1, h), (UIParent:GetWidth() - 40) / math.max(1, w))
    s = math.max(0.5, s)
    if math.abs(F:GetScale() - s) > 0.001 then F:SetScale(s) end
end

-- redraw the current step and fit the window to it
function W.Update()
    if not F then return end
    local step = STEPS[state.step]
    for i, s in ipairs(STEPS) do
        if F.steps[i] then F.steps[i]:SetShown(i == state.step) end
    end
    if not F.steps[state.step] then
        local S = CreateFrame("Frame", nil, F.content)
        S:SetPoint("TOPLEFT")
        S:SetSize(CW, 10)
        step.build(S)
        F.steps[state.step] = S
        S:SetShown(true)
    end
    local S = F.steps[state.step]
    F.stepLabel:SetText(("Step %d of %d"):format(state.step, #STEPS))
    F.title:SetText(step.title)
    local h = step.update(S)
    S:SetHeight(math.max(1, h))
    Footer(step.footer())
    F:SetHeight(HEAD_H + h + FOOT_H)
    FitScale()
    -- after the window has its final scale (the cards snap to screen pixels)
    if step.after then step.after(S) end
end

function W.Go(i)
    if i < 1 or i > #STEPS then return end
    state.step = i
    state.msg, state.stale, state.partial = nil, true, false
    W.Update()
    NS.Display.UpdatePreview()
end

local function BuildWindow()
    F = CreateFrame("Frame", "MyAuraBarsWelcome", UIParent)
    F:SetSize(WIN_W, 300)
    F:SetFrameStrata("DIALOG")
    F:SetToplevel(true)
    F:SetClampedToScreen(true)
    F:EnableMouse(true)
    F:Hide()
    tinsert(UISpecialFrames, "MyAuraBarsWelcome")
    for i = 1, 8 do
        local sh = F:CreateTexture(nil, "BACKGROUND", nil, -8)
        sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.007)
        sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
        sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
    end
    UI.Tex(F, "BACKGROUND", C.bg):SetAllPoints()
    UI.Outline(F, { 1, 1, 1, 0.09 })
    local topLine = F:CreateTexture(nil, "OVERLAY")
    topLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    topLine:SetPoint("TOPLEFT", 1, -1)
    topLine:SetPoint("TOPRIGHT", -1, -1)
    topLine:SetHeight(2)
    topLine:SetGradient("HORIZONTAL", CreateColor(0.31, 0.76, 0.97, 1), CreateColor(0.31, 0.76, 0.97, 0.05))

    F.measure = F:CreateFontString(nil, "OVERLAY")
    UI.SetFont(F.measure, 12)
    F.measure:SetWordWrap(false)
    F.measure:SetAlpha(0)

    F.stepLabel = UI.Text(F, "", 11, C.dim)
    F.stepLabel:SetPoint("TOPLEFT", PAD, -20)
    F.title = UI.Text(F, "", 18, C.text)
    F.title:SetPoint("TOPLEFT", PAD, -38)
    F.title:SetPoint("RIGHT", F, "RIGHT", -(PAD + 30), 0)
    local rule = UI.Tex(F, "ARTWORK", C.line)
    rule:SetPoint("TOPLEFT", PAD, -(HEAD_H - 8))
    rule:SetPoint("TOPRIGHT", -PAD, -(HEAD_H - 8))
    rule:SetHeight(1)

    F.close = UI.Button(F, "x", 24, 24, function() W.Finish() end)
    F.close:SetPoint("TOPRIGHT", -14, -14)

    F.content = CreateFrame("Frame", nil, F)
    F.content:SetPoint("TOPLEFT", PAD, -HEAD_H)
    F.content:SetSize(CW, 10)
    F.steps = {}

    F.back = UI.Button(F, "Back", 80, 28, function() W.Go(state.step - 1) end)
    F.skip = UI.Button(F, "Skip", 80, 28, function() W.Skip() end)
    F.second = UI.Button(F, "", 110, 28, function() if F.second.onClick then F.second.onClick() end end)
    F.primary = UI.Button(F, "", 110, 28, function() if F.primary.onClick then F.primary.onClick() end end, "accent")

    -- any hide we didn't do ourselves is a "not finished" close
    F:SetScript("OnHide", function() Dropped() NS.Display.UpdatePreview() end)
    F:SetScript("OnShow", function()
        state.stale = true                       -- read the lists again when it shows
        NS.Display.UpdatePreview()
        W.Update()
    end)
end

local function Place0()
    F:SetScale(NS.acct and NS.acct.optScale or 1)
    -- near the top: the default layout sits at the centre bottom of the screen
    F:ClearAllPoints()
    F:SetPoint("TOP", UIParent, "TOP", 0, -70)
end

-- Open the guide (at a step: a number or an id). The options close first.
function W.Open(which)
    HidePrompt()
    if not F then BuildWindow() end
    if NS.Options and NS.Options.IsShown and NS.Options.IsShown() and NS.Options.Close then NS.Options.Close() end
    local i = 1
    if type(which) == "number" then i = which
    elseif type(which) == "string" then
        for n, s in ipairs(STEPS) do if s.id == which then i = n end end
    end
    state.step = math.max(1, math.min(#STEPS, i))
    state.msg, state.openFailed, state.stale, state.partial = nil, false, true, false
    Place0()
    ClearHint()
    resume = nil
    active = true
    Listen(true)
    if F:IsShown() then W.Update() else F:Show() end
    F:Raise()
end

-- Blizzard's settings window has closed. Its close then opens the game menu,
-- and that closes every special frame (ours too) in the same call: so we wait
-- a frame and decide then, not inside its OnHide.
function W.AfterSettings()
    C_Timer.After(0, function()
        if resume ~= "settings" then return end
        if not active then resume = nil return end
        if SettingsPanel and SettingsPanel:IsShown() then return end   -- opened again
        resume = nil
        if InCombatLockdown() then resume = "combat" return end
        if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then
            active = false
            Listen(false)
            return
        end
        if not F:IsShown() then F:Show() end
    end)
end

-- Unlock mode has ended (U.Exit calls this, however it ended: Lock & save,
-- Exit, Escape, /mab lock, right-click, combat, a profile change, a cog menu
-- entry). Back on the same step, unless we are in combat (it comes back with
-- PLAYER_REGEN_ENABLED) or the options took over (they close the guide as
-- not finished). It waits one frame, as after Blizzard's settings: a cog
-- menu's "Group options" exits first and opens the options right after.
function W.AfterUnlock(wasActive)
    if resume ~= "unlock" or not wasActive then return end
    ClearHint()
    if not active then resume = nil return end
    if InCombatLockdown() then resume = "combat" return end
    resume = "unlocked"
    C_Timer.After(0, function()
        if resume ~= "unlocked" then return end
        resume = nil
        if not active then return end
        if InCombatLockdown() then resume = "combat" return end
        if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then
            active = false
            Listen(false)
            return
        end
        if SettingsPanel and SettingsPanel:IsShown() then
            resume = "settings"                  -- comes back when it closes (W.AfterSettings)
            if not W.settingsHooked then
                W.settingsHooked = true
                SettingsPanel:HookScript("OnHide", function() W.AfterSettings() end)
            end
            return
        end
        state.stale = true
        if not F:IsShown() then F:Show() end
    end)
end
if NS.Unlock and NS.Unlock.OnExit then NS.Unlock.OnExit(function(was) W.AfterUnlock(was) end) end

local reloadToken = 0
local function QueueReload()
    reloadToken = reloadToken + 1
    local mine = reloadToken
    state.stale = true
    C_Timer.After(0.3, function()
        if mine == reloadToken and F and F:IsShown() and not building then W.Update() end
    end)
end

ev:SetScript("OnEvent", function(_, event, arg1)
    if not active then return end
    if event == "PLAYER_REGEN_DISABLED" then
        if F and F:IsShown() then
            resume, hiding = "combat", true
            F:Hide()
            hiding = false
            NS.Display.UpdatePreview()
        elseif resume == "settings" or resume == "unlocked" then
            resume = "combat"
        end
        -- (resume == "unlock": unlock mode closes itself on this same event and
        -- tells us through W.AfterUnlock, whichever of us hears it first)
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- unlock mode is gone but never told us (it can't happen, but never wait forever)
        if resume == "unlock" and not (NS.Unlock and NS.Unlock.active) then
            ClearHint()
            resume = "combat"
        end
        if resume == "combat" then
            resume = nil
            if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then
                active = false
                Listen(false)
            elseif SettingsPanel and SettingsPanel:IsShown() then
                resume = "settings"
            else
                F:Show()
            end
        end
    elseif event == "CVAR_UPDATE" then
        if arg1 == "cooldownViewerEnabled" and F and F:IsShown() then W.Update() end
    else
        QueueReload()
    end
end)

----------------------------------------------------------------------------
-- "Set up this spec?": a small prompt after a real change to a spec with no
-- groups. It lives here (its own event frame) and not in Core.lua: the guide
-- already owns the questions "is it busy", "is a window in the way" and "what
-- is there to build", and Core's spec-change code stays as it is.
--
-- Shows only when all of these hold, polled every half second after the change
-- (the bars are rebuilt by Core's own handler of the same event meanwhile):
--   a real change of spec during play (not login, /reload or a loading screen:
--   PLAYER_ENTERING_WORLD forgets any wait; not a profile change either,
--   nothing changes the spec then); the spec is known and the bars are built;
--   this spec's entry exists and has no group (it is only LOOKED at, never made:
--   NS.SpecData would make it, see the "phantom spec 0" in D.Rebuild); another
--   spec of the profile has groups (a new player gets the guide, a player who
--   skipped it is not asked at every change); the spec's noSetup flag is not
--   set; the lists can be read and have something to add; out of combat; and
--   no guide, options, unlock mode or Blizzard settings window is open.
-- It takes no keyboard focus and has no catcher; it hides when combat starts
-- (and comes back after it if the spec and the rest still hold).
----------------------------------------------------------------------------

local PROMPT_POLL, PROMPT_TRIES, PROMPT_NOTHING = 0.5, 40, 3
local prompt, promptSpec                         -- the frame, the spec it asks about
local lastSpec                                   -- the spec we saw last (nil: not known yet)
local pending, pollToken, tries, nothing = nil, 0, 0, 0

local function WindowInTheWay()
    if active or resume or (F and F:IsShown()) then return true end
    if NS.Options and NS.Options.IsShown and NS.Options.IsShown() then return true end
    if NS.Unlock and NS.Unlock.active then return true end
    if SettingsPanel and SettingsPanel:IsShown() then return true end
    return false
end

-- this spec's entry, only if it already exists (never made by looking)
local function SpecEntry(key)
    local specs = NS.db and NS.db.specs
    local spec = type(specs) == "table" and specs[key] or nil
    if type(spec) == "table" and type(spec.groupOrder) == "table" then return spec end
    return nil
end

local function OtherSpecHasGroups(key)
    for name, spec in pairs(NS.db.specs) do
        if tostring(name) ~= key and type(spec) == "table" and type(spec.groupOrder) == "table"
            and #spec.groupOrder > 0 then
            return true
        end
    end
    return false
end

-- is there something to add from the Cooldown Manager? true / false, or nil
-- when a list can't be read now
local function SomethingToBuild(key)
    NS.Catalog.Dirty()
    for _, card in ipairs(CARDS) do
        local list = NS.Layouts.Entries(card.key)
        if not list then return nil end
        for _, e in ipairs(list) do
            if not NS.HasBar(e, key) then return true end
        end
    end
    return false
end

-- "show", "wait" (try again soon), "combat" (the end of combat tries again)
-- or "drop" (not for this change)
local function PromptCheck()
    local key = NS.SpecKey()
    if key ~= pending then return "drop" end
    if InCombatLockdown() then return "combat" end
    if not (NS.SpecReady() and NS.Display and NS.Display.built and NS.db) then return "wait" end
    local spec = SpecEntry(key)
    if not spec then return "wait" end           -- the rebuild has not made it yet
    if #spec.groupOrder > 0 or spec.noSetup == true then return "drop" end
    if not OtherSpecHasGroups(key) then return "drop" end
    if WindowInTheWay() then return "wait" end
    local can = SomethingToBuild(key)
    if can == nil then return "wait" end
    if can == false then
        -- an empty list may only mean the data is not there yet: a few looks
        nothing = nothing + 1
        return nothing >= PROMPT_NOTHING and "drop" or "wait"
    end
    return "show"
end

local function BuildPrompt()
    local P = CreateFrame("Frame", "MyAuraBarsSetupPrompt", UIParent)
    P:SetFrameStrata("DIALOG")
    P:SetToplevel(true)
    P:SetClampedToScreen(true)
    P:EnableMouse(true)                          -- only over itself: no catcher, no keyboard
    P:Hide()
    for i = 1, 6 do
        local sh = P:CreateTexture(nil, "BACKGROUND", nil, -8)
        sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.009)
        sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
        sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
    end
    UI.Tex(P, "BACKGROUND", C.bg):SetAllPoints()
    UI.Outline(P, { 1, 1, 1, 0.09 })
    local top = UI.Tex(P, "OVERLAY", C.accent)
    top:SetPoint("TOPLEFT", 1, -1)
    top:SetPoint("TOPRIGHT", -1, -1)
    top:SetHeight(2)
    P.measure = P:CreateFontString(nil, "OVERLAY")
    UI.SetFont(P.measure, 12)
    P.measure:SetWordWrap(false)
    P.measure:SetAlpha(0)
    P.title = UI.Text(P, "Set up this spec?", 14, C.text)
    P.body = UI.Text(P, "This spec has no bars yet.", 12, C.dim)
    P.body:SetWordWrap(true)
    P.body:SetJustifyV("TOP")

    local function Answer(fn)
        return function()
            local key = promptSpec
            pending = nil
            P:Hide()
            fn(key)
        end
    end
    P.yes = UI.Button(P, "Set it up", 90, 26, Answer(function()
        if InCombatLockdown() then return end
        local ok, err = pcall(W.Open, "choose")
        if not ok then NS.Error("welcome", err) end
    end), "accent")
    P.later = UI.Button(P, "Not now", 90, 26, Answer(function() end))
    P.never = UI.Button(P, "Don't ask again", 90, 26, Answer(function(key)
        local spec = key and SpecEntry(key)       -- kept in the spec's own entry
        if spec then spec.noSetup = true end
    end))

    -- stays only while it still holds: the same spec, no group, no window in the way
    local acc = 0
    P:SetScript("OnUpdate", function(self, dt)
        acc = acc + dt
        if acc < 0.5 then return end
        acc = 0
        local spec = SpecEntry(NS.SpecKey())
        if NS.SpecKey() ~= promptSpec or not spec or #spec.groupOrder > 0 or WindowInTheWay() then
            pending = nil
            self:Hide()
        end
    end)
    return P
end

local function ShowPrompt(key)
    prompt = prompt or BuildPrompt()
    local P = prompt
    promptSpec = key
    P:SetScale(NS.acct and NS.acct.optScale or 1)
    local function W12(text)
        P.measure:SetText(text)
        return math.ceil(P.measure:GetStringWidth()) + 28
    end
    local w1, w2, w3 = math.max(80, W12("Set it up")), math.max(80, W12("Not now")), math.max(80, W12("Don't ask again"))
    P.yes:SetWidth(w1); P.later:SetWidth(w2); P.never:SetWidth(w3)
    local width = math.max(320, w1 + w2 + w3 + 16 + 32)
    P:SetWidth(width)
    P.title:ClearAllPoints()
    P.title:SetPoint("TOPLEFT", 16, -16)
    P.title:SetPoint("RIGHT", P, "RIGHT", -16, 0)
    P.body:ClearAllPoints()
    P.body:SetPoint("TOPLEFT", 16, -42)
    P.body:SetWidth(width - 32)
    P.body:SetText("This spec has no bars yet.")
    local bodyH = math.ceil(P.body:GetStringHeight()) + 2
    P.yes:ClearAllPoints()
    P.yes:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", 16, 16)
    P.later:ClearAllPoints()
    P.later:SetPoint("LEFT", P.yes, "RIGHT", 8, 0)
    P.never:ClearAllPoints()
    P.never:SetPoint("LEFT", P.later, "RIGHT", 8, 0)
    P:SetHeight(42 + bodyH + 14 + 26 + 16)
    -- near the top of the screen, like the guide: not in the middle
    P:ClearAllPoints()
    P:SetPoint("TOP", UIParent, "TOP", 0, -110)
    P:Show()
end

local function PromptStep(token)
    if token ~= pollToken or not pending then return end
    local r = PromptCheck()
    if r == "show" then
        local key = pending
        ShowPrompt(key)
    elseif r == "wait" then
        tries = tries + 1
        if tries > PROMPT_TRIES then pending = nil return end
        C_Timer.After(PROMPT_POLL, function() PromptStep(token) end)
    elseif r == "drop" then
        pending = nil
    end
    -- "combat": nothing more until PLAYER_REGEN_ENABLED
end

local function PromptStart()
    pollToken = pollToken + 1
    tries, nothing = 0, 0
    local token = pollToken
    C_Timer.After(PROMPT_POLL, function() PromptStep(token) end)
end

HidePrompt = function()
    pending = nil
    pollToken = pollToken + 1
    if prompt and prompt:IsShown() then prompt:Hide() end
end

local pev = CreateFrame("Frame")
pev:RegisterEvent("PLAYER_ENTERING_WORLD")
pev:RegisterEvent("PLAYER_REGEN_DISABLED")
pev:RegisterEvent("PLAYER_REGEN_ENABLED")
pev:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
pev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- login, /reload, a loading screen: never ask for these
        HidePrompt()
        lastSpec = NS.SpecReady() and NS.SpecKey() or nil
    elseif event == "PLAYER_REGEN_DISABLED" then
        if prompt and prompt:IsShown() then
            pending = promptSpec                 -- asks again after combat if it still holds
            prompt:Hide()
        end
        pollToken = pollToken + 1                -- no polling during combat
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pending then PromptStart() end
    else
        if not NS.SpecReady() then return end
        local key = NS.SpecKey()
        if lastSpec == nil then lastSpec = key return end       -- the first we hear of it
        if key == lastSpec then return end                      -- talents, not a new spec
        lastSpec = key
        HidePrompt()
        pending = key
        PromptStart()
    end
end)
