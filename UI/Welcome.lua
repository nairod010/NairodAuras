-- Welcome: a short guide in the options window's look that builds a new
-- player's bars in three steps (welcome, choose what to show, done). It opens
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

local WIN_W, PAD = 520, 24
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
    msg = nil,                                   -- step 2: what the last build said
    openFailed = false,                          -- step 1: the setting would not open
    firstGid = nil,                              -- the first group built here
}
local active = false                             -- open, or waiting to come back
local resume = nil                               -- nil | "combat" | "settings"
local hiding = false                             -- we are hiding it ourselves
local building = false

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
    y = y + SetPara(S.text, "NairodCDM takes the abilities and buffs in Blizzard's Cooldown Manager and shows them as your own bars and icons. Three quick steps set it up.") + 12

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
    S.msgText = Para(S, 12)
end

local function UpdateStep2(S)
    -- the lists are read when the step shows and when the game's data changes,
    -- not on every tick of a box
    if state.stale or not state.lists.essential then
        ReadLists()
        state.stale = false
    end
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

-- the next step, or stay and say what happened
local function BuildBars()
    if building then return end
    if InCombatLockdown() then
        state.msg = "|cffff8080Not in combat. Try again when it ends.|r"
        W.Update()
        return
    end
    if AllHave() then W.Go(state.step + 1) return end
    local keys = {}
    for _, card in ipairs(CARDS) do
        local info = state.lists[card.key]
        if info and info.enabled and state.ticks[card.key] then keys[#keys + 1] = card.key end
    end
    if #keys == 0 then return end
    building = true
    local ok, res = pcall(NS.Layouts.Build, keys, NS.SpecKey())
    building = false
    state.stale = true                           -- what is tracked has changed
    if not ok then
        NS.Error("welcome", res)
        state.msg = "|cffff8080Something went wrong while building. Nothing more was added.|r"
        W.Update()
        return
    end
    if #res.made > 0 and not state.firstGid then state.firstGid = res.made[1].gid end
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
        state.msg = "|cffff8080" .. problem .. "|r"
        W.Update()
    elseif #res.made == 0 then
        state.msg = "|cffff8080Nothing new to add.|r"
        W.Update()
    else
        state.msg = nil
        W.Go(state.step + 1)
    end
end

----------------------------------------------------------------------------
-- Step 3: done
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
        local all = AllHave()
        return { back = true, skip = true,
            primary = { all and "Next" or "Build my bars", BuildBars, all or (AnyTicked() and not building) } }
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
    if not active then return end
    resume = nil
    Close()
end

function W.IsShown() return F ~= nil and F:IsShown() end

-- the result is shown with sample timers while the last step is open
function W.WantsPreview()
    return F ~= nil and F:IsShown() and STEPS[state.step] ~= nil and STEPS[state.step].id == "done"
end

local function Footer(cfg)
    F.back:SetShown(cfg.back == true)
    F.skip:SetShown(cfg.skip == true)
    F.second:SetShown(cfg.second ~= nil)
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
end

function W.Go(i)
    if i < 1 or i > #STEPS then return end
    state.step = i
    state.msg, state.stale = nil, true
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
    if not F then BuildWindow() end
    if NS.Options and NS.Options.IsShown and NS.Options.IsShown() and NS.Options.Close then NS.Options.Close() end
    local i = 1
    if type(which) == "number" then i = which
    elseif type(which) == "string" then
        for n, s in ipairs(STEPS) do if s.id == which then i = n end end
    end
    state.step = math.max(1, math.min(#STEPS, i))
    state.msg, state.openFailed, state.stale = nil, false, true
    Place0()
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
        elseif resume == "settings" then
            resume = "combat"
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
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
