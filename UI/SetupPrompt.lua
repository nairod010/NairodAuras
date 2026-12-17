-- SetupPrompt: the "Set up this spec?" prompt and the message after a quiet build, drawn in core.
-- Owner: Stylist (UI). Load: core, after UI\KitCore.lua, before UI\Launcher.lua.
-- Must not: load the Options part to show itself, write NairodCDMDB, run protected calls, or hook Blizzard frames.
-- (T-646) These two small frames used to live at the end of UI\Welcome.lua, so a switch to an empty spec had
-- to load the whole Options part just to show them. They are plain frames built from NS.Kit (UI\KitCore.lua),
-- shown by the events the watch fires (Core\SetupWatch.lua). Only a button the player clicks loads more:
-- "Set it up" and "Change..." go through NS.OpenWelcome (NS.EnsureOptions: out of combat only).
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
--
-- The same prompt is also what comes BY ITSELF for a new or empty profile (T-163,
-- promptKind "profile", SP.Offer called by W.OfferGuide, which NS.MaybeOpenWelcome reaches through
-- NS.OfferGuide once nothing is in the way): body "This profile is new and has no bars yet.", the same
-- three buttons. "Set it up" opens the guide at its first screen, "Not now" hides it for
-- this session only (nothing is saved: it comes again at the next login or /reload and with
-- the next new profile), "Don't ask again" is the guide's Skip (NS.WelcomeDone, this
-- profile for good). Something else hiding it unanswered (options, a game window, unlock
-- mode, a fight, a loading screen) re-arms the watch in Core\SetupWatch.lua, which offers it again.
--
-- T-308: the message after a quiet build (Core\Setup.lua QuietBuild: a spec with no bars, a default style
-- set and a profile that already has auras is set up with that style without asking): Undo / Change... / OK.
local _, NS = ...

local Kit = NS.Kit
local C = Kit.C
local G = NS.Setup                               -- the watch's table (Core\SetupWatch.lua): pending, HidePrompt ...

local SP = {}
NS.SetupPrompt = SP

local prompt, promptSpec                         -- the frame, the spec it asks about
local promptKind = "spec"                        -- "spec" (a spec change) or "profile" (T-163: a new / empty profile)
local profileOffer = false                       -- the new-profile offer is showing and not answered
local function SetOffer(v)                       -- (the core reads NS.guideState.offerShown)
    profileOffer = v
    if NS.guideState then NS.guideState.offerShown = v == true end
end

local function BuildPrompt()
    local P = CreateFrame("Frame", "NairodCDMSetupPrompt", UIParent)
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
    Kit.Tex(P, "BACKGROUND", C.bg):SetAllPoints()
    Kit.Outline(P, { 1, 1, 1, 0.09 })
    local top = Kit.Tex(P, "OVERLAY", C.accent)
    top:SetPoint("TOPLEFT", 1, -1)
    top:SetPoint("TOPRIGHT", -1, -1)
    top:SetHeight(2)
    P.measure = P:CreateFontString(nil, "OVERLAY")
    Kit.SetFont(P.measure, 12)
    P.measure:SetWordWrap(false)
    P.measure:SetAlpha(0)
    P.title = Kit.Text(P, "Set up this spec?", 14, C.text)
    P.body = Kit.Text(P, "This spec has no bars yet.", 12, C.dim)
    P.body:SetWordWrap(true)
    P.body:SetJustifyV("TOP")

    local function Answer(fn)
        return function()
            local key = promptSpec
            G.pending = nil
            SetOffer(false)                      -- (answered: nothing to bring back)
            P:Hide()
            fn(key)
        end
    end
    -- (T-163: the same buttons answer the new-profile offer, promptKind "profile")
    P.yes = Kit.Button(P, "Set it up", 90, 26, function()
        if InCombatLockdown() then
            -- the click came in a fight: the offer waits for its end like any other hiding
            if profileOffer then G.HidePrompt() end
            return
        end
        Answer(function()
            local ok, err = pcall(NS.OpenWelcome, "choose")   -- (loads the Options part, out of combat)
            if not ok then NS.Error("welcome", err) end
        end)()
    end, "accent")
    -- "Not now": for this session only. Nothing is saved: the offer comes again at the next
    -- login or /reload (a new Lua session) and with the next new profile (NS.GuideMayBeDue).
    P.later = Kit.Button(P, "Not now", 90, 26, Answer(function() end))
    P.never = Kit.Button(P, "Don't ask again", 90, 26, Answer(function(key)
        if promptKind == "profile" then
            NS.WelcomeDone()                      -- like the guide's Skip: this profile, for good
            return
        end
        local spec = key and G.SpecEntry(key)     -- kept in the spec's own entry
        if spec then spec.noSetup = true end
    end))

    -- stays only while it still holds: the same spec, no group, no window in the way
    local acc = 0
    P:SetScript("OnUpdate", function(self, dt)
        acc = acc + dt
        if acc < 0.5 then return end
        acc = 0
        if promptKind == "profile" then
            -- the new-profile offer: gone when the profile is no longer due (auras, closed);
            -- hidden and brought back by the watch when a window or a fight comes in the way
            if not NS.WelcomeDue() then
                SetOffer(false)
                self:Hide()
            elseif G.WindowInTheWay() or InCombatLockdown() then
                G.HidePrompt()
            end
            return
        end
        local spec = G.SpecEntry(NS.SpecKey())
        if NS.SpecKey() ~= promptSpec or not spec or #spec.groupOrder > 0 or G.WindowInTheWay() then
            G.pending = nil
            self:Hide()
        end
    end)
    return P
end

local function ShowPrompt(key, kind)
    prompt = prompt or BuildPrompt()
    local P = prompt
    promptSpec = key
    promptKind = kind or "spec"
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
    P.body:SetText(promptKind == "profile" and "This profile is new and has no bars yet." or "This spec has no bars yet.")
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

----------------------------------------------------------------------------
-- The message after a quiet build
----------------------------------------------------------------------------

local toast                                     -- the message after a quiet build

local function HideToast()
    if toast and toast:IsShown() then toast:Hide() end
end

local function ShowToast(rec)
    if not toast then
        local T = CreateFrame("Frame", "NairodCDMSetupToast", UIParent)
        T:SetFrameStrata("DIALOG")
        T:SetToplevel(true)
        T:SetClampedToScreen(true)
        T:EnableMouse(true)
        T:Hide()
        for i = 1, 6 do
            local sh = T:CreateTexture(nil, "BACKGROUND", nil, -8)
            sh:SetColorTexture(0, 0, 0, 0.07 - i * 0.009)
            sh:SetPoint("TOPLEFT", -i * 1.5, i * 1.5)
            sh:SetPoint("BOTTOMRIGHT", i * 1.5, -i * 1.5 - 2)
        end
        Kit.Tex(T, "BACKGROUND", C.bg):SetAllPoints()
        Kit.Outline(T, { 1, 1, 1, 0.09 })
        local top = Kit.Tex(T, "OVERLAY", C.accent)
        top:SetPoint("TOPLEFT", 1, -1)
        top:SetPoint("TOPRIGHT", -1, -1)
        top:SetHeight(2)
        T.title = Kit.Text(T, "Spec set up", 14, C.text)
        T.title:SetPoint("TOPLEFT", 16, -16)
        T.body = Kit.Text(T, "", 12, C.dim)
        T.body:SetWordWrap(true)
        T.body:SetJustifyV("TOP")
        T.body:SetPoint("TOPLEFT", 16, -42)
        T.undo = Kit.Button(T, "Undo", 80, 26, function()
            if InCombatLockdown() then return end
            local r = T.rec
            T:Hide()
            -- (the quiet build loaded the setup part already; EnsureSetup is then a plain "true")
            if r and NS.EnsureSetup() and G.QuietUndo(r) then NS.Print("the new spec's setup was undone.") end
        end, "accent")
        T.change = Kit.Button(T, "Change...", 90, 26, function()
            if InCombatLockdown() then return end
            T:Hide()
            local ok, err = pcall(NS.OpenWelcome, 2)          -- (loads the Options part, out of combat)
            if not ok then NS.Error("welcome", err) end
        end)
        T.ok = Kit.Button(T, "OK", 70, 26, function() T:Hide() end)
        T.undo:SetPoint("BOTTOMLEFT", T, "BOTTOMLEFT", 16, 16)
        T.change:SetPoint("LEFT", T.undo, "RIGHT", 8, 0)
        T.ok:SetPoint("LEFT", T.change, "RIGHT", 8, 0)
        -- it closes by itself after about 20 seconds, and when a fight starts
        T:SetScript("OnUpdate", function(self, dt)
            self.left = (self.left or 0) - dt
            if self.left <= 0 or InCombatLockdown() then self:Hide() end
        end)
        toast = T
    end
    local T = toast
    T.rec, T.left = rec, 20
    T:SetScale(NS.acct and NS.acct.optScale or 1)
    local okN, spec = pcall(NS.SpecName, rec.tag)
    if not okN then NS.Error("welcome toast spec name", spec) end
    local style = NS.Styles.PRESETS[rec.name] and (rec.name:sub(1, 1):upper() .. rec.name:sub(2)) or rec.name
    T:SetWidth(380)
    T.body:SetWidth(348)
    T.body:SetText(("Set up %s with %s."):format(okN and tostring(spec) or "this spec", style))
    local bodyH = math.ceil(T.body:GetStringHeight()) + 2
    T:SetHeight(42 + bodyH + 14 + 26 + 16)
    T:ClearAllPoints()
    T:SetPoint("TOP", UIParent, "TOP", 0, -110)
    T:Show()
end

-- what the watch asks for (Core\SetupWatch.lua fires these; nothing is loaded first)
NS.On("setupPrompt", function(key) ShowPrompt(key) end)
NS.On("setupToast", function(rec) ShowToast(rec) end)
NS.On("setupHideToast", function() HideToast() end)
NS.On("setupHidePrompt", function()
    if prompt and prompt:IsShown() then prompt:Hide() end
    if profileOffer then SetOffer(false) end     -- (the core brings the offer back: G.HidePrompt)
end)
NS.On("setupPromptCombat", function()            -- a fight starts: a spec prompt on screen asks again after it
    if prompt and prompt:IsShown() then
        G.pending = promptSpec
        prompt:Hide()
    end
end)

-- T-163: what comes by itself for a new or empty profile (NS.MaybeOpenWelcome, once
-- everything is clear: combat, world, options, unlock mode, game windows): not the guide but
-- the small "Set up this spec?" prompt, whose "Set it up" opens the guide at its first screen.
-- Returns true when the prompt is shown. /ncdm welcome and the General page still open the
-- guide itself (NS.welcomeRequested). (Welcome.lua's W.OfferGuide / W.OfferShown call these.)
function SP.Offer()
    if profileOffer and prompt and prompt:IsShown() then return true end
    G.HidePrompt()                               -- a spec-change prompt gives way: never two
    ShowPrompt(nil, "profile")
    SetOffer(prompt ~= nil and prompt:IsShown())
    if profileOffer then NS.welcomeAutoTried = true end   -- shown: the watch stops (HidePrompt re-arms)
    return profileOffer
end
function SP.OfferShown() return profileOffer == true end
