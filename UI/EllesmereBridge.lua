-- UI/EllesmereBridge: the one place NairodCDM talks to EllesmereUI (T-703, plan T-689 step E1, §5.1). Core file.
-- Owner: Stylist (UI). Load: core, after UI\Launcher.lua (OptionalDeps lists EllesmereUI, so it loads first when installed).
-- Rules (licence.ellesmereui: EllesmereUI is all rights reserved; we never open its code, only its two API docs):
--   * every EllesmereUI call in our addon lives in this file; other files read NS.EUI (plain values and functions)
--   * only calls documented in its PLUGINS_API.md / SKINNING_API.md, each guarded by type(E.X) == "function"
--     (and E.PLUGIN_API_VERSION where the docs give the call a version)
--   * no hooks, no writes to its tables or frames, no reads or writes of its `_` fields
--   * no EllesmereUI names in our labels (our section is "NairodCDM")
--   * nothing here runs in combat that could be protected; getters are plain reads
-- Without EllesmereUI (or with EUI_CLIENT_BLOCKED set) NS.EUI = { present = false } and nothing else in this file runs.
-- Readers (all at call time; NS.EUI may be { present = false } with no functions, so they test each field first):
--   present: Sidebar.lua, WindowPage.lua, EllesmerePage.lua, KitCore.lua (Kit.FollowsEUI); accent / fontPath: KitCore.lua;
--   cdmActive: Core/Data.lua NS.IsLiveGroup and Sources/Mirror.lua WantHidden (with NS.db.trackedBy), EllesmerePage.lua;
--   resActive: Features/Resources.lua (with NS.db.resourcesBy) and EllesmerePage.lua (T-714).
local ADDON, NS = ...

-- (rawget on _G: no EllesmereUI names in the global lists of .luacheckrc / .luarc.json, and LuaLS doesn't flag it)
local E = rawget(_G, "EllesmereUI")
if type(E) ~= "table" or rawget(_G, "EUI_CLIENT_BLOCKED") then
    NS.EUI = { present = false }
    return
end

local EUI = { present = true, apiVersion = tonumber(E.PLUGIN_API_VERSION) or 0, skin = nil }   -- skin: step E6
NS.EUI = EUI

-- EllesmereUI's own Cooldown Manager module (plan D6). Blizzard API, not EllesmereUI's; cached at PLAYER_LOGIN,
-- read again when that module loads later (ADDON_LOADED below, T-712).
local cdm
local function CdmLoaded()
    return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("EllesmereUICooldownManager") == true
end
function EUI.cdmActive()
    if cdm == nil then return CdmLoaded() end      -- (before PLAYER_LOGIN: ask, don't cache)
    return cdm
end

-- (T-714) its Resource Bars module: while it is loaded it draws the power and class resource bars unless the profile
-- picks ours (NS.db.resourcesBy, read by Features/Resources.lua). Same caching as cdmActive.
local res
local function ResLoaded()
    return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("EllesmereUIResourceBars") == true
end
function EUI.resActive()
    if res == nil then return ResLoaded() end
    return res
end

-- a documented getter, called protected: an error in it goes to /ncdm debug, never into our code
local function Call(name, ...)
    local fn = E[name]
    if type(fn) ~= "function" then return end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then
        if NS.Error then NS.Error("EllesmereUI " .. name, a) end
        return
    end
    return a, b, c
end

-- the player's EllesmereUI accent colour (PLUGINS_API.md "Colors": GetAccentColor() -> r, g, b), or nil
function EUI.accent()
    local r, g, b = Call("GetAccentColor")
    if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
end

-- the global EllesmereUI font file (PLUGINS_API.md "Fonts": GetFontPath() with no key = the global setting), or nil
function EUI.fontPath()
    local p = Call("GetFontPath")
    if type(p) == "string" and p ~= "" then return p end
end

-- (T-707) follow its accent live: the documented accent callback (PLUGINS_API.md "Colors" per the brief:
-- RegAccent{ type = "callback", fn = fn(r, g, b) }), registered ONCE at load. Only while the account follows its accent do we
-- recolour; Kit.ApplyAccent touches our own textures and text only, so this is fine in combat. It re-reads the colour, not `r, g, b`.
if type(E.RegAccent) == "function" then
    local ok, err = pcall(E.RegAccent, {
        type = "callback",
        fn = function()
            if NS.Kit and NS.Kit.FollowsEUI and NS.Kit.FollowsEUI("accentFrom") then NS.Kit.ApplyAccent() end
        end,
    })
    if not ok and NS.Error then NS.Error("EllesmereUI RegAccent", err) end
end

-- (T-712) its Cooldown Manager loading after the login (load on demand, or turned on later): the cached state flips,
-- and the same path a trackedBy change takes runs: a rebuild (Data.lua NS.IsLiveGroup empties or fills the tracked-bar
-- groups; the rebuild ends with NS.Mirror.ApplyHide, which reads cdmActive), then the options window redraws if open.
-- (T-714) its Resource Bars module the same way: the resource layout runs again (R.QueueLayout, coalesced; it reads
-- resActive), then the options window redraws if open.
-- Out of combat only: in combat it waits for PLAYER_REGEN_ENABLED, once (pendCdm / pendRes say what is owed).
local ev = CreateFrame("Frame")          -- (an anonymous frame, as the other core files: no global name)
local pendCdm, pendRes = false, false
local function CdmChanged()
    local D = NS.Display
    if D and D.Rebuild then
        D.rebuildWhy = "EllesmereUI's Cooldown Manager loaded"
        local ok, err = pcall(D.Rebuild)
        if not ok and NS.Error then NS.Error("EllesmereUI cdm rebuild", err) end
    end
end
local function ResChanged()
    local R = NS.Resources
    local fn = R and (R.QueueLayout or R.Layout)
    if fn then
        local ok, err = pcall(fn)
        if not ok and NS.Error then NS.Error("EllesmereUI resource layout", err) end
    end
end
local function RunOwed()
    local c, r = pendCdm, pendRes
    pendCdm, pendRes = false, false
    if c then CdmChanged() end
    if r then ResChanged() end
    if (c or r) and NS.optionsShown then NS.Fire("refresh") end
end
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" then
        -- (cheap: the name first; before the login PLAYER_LOGIN reads both)
        if name == "EllesmereUICooldownManager" then
            if cdm == nil then return end
            local now = CdmLoaded()
            if now == cdm then return end
            cdm, pendCdm = now, true
        elseif name == "EllesmereUIResourceBars" then
            if res == nil then return end
            local now = ResLoaded()
            if now == res then return end
            res, pendRes = now, true
        else
            return
        end
        if InCombatLockdown() then self:RegisterEvent("PLAYER_REGEN_ENABLED") else RunOwed() end
    elseif event == "PLAYER_REGEN_ENABLED" then
        self:UnregisterEvent("PLAYER_REGEN_ENABLED")      -- (no InCombatLockdown test here: lesson regen-disabled-lockdown)
        RunOwed()
    elseif event == "PLAYER_LOGIN" then
        self:UnregisterEvent("PLAYER_LOGIN")
        cdm, res = CdmLoaded(), ResLoaded()
        -- a saved "follow EllesmereUI" choice applies now that its accent can be read
        if NS.Kit and NS.Kit.FollowsEUI and NS.Kit.FollowsEUI("accentFrom") then NS.Kit.ApplyAccent() end
    end
end)
