-- UI/EllesmereBridge: the one place NairodCDM talks to EllesmereUI (T-703, plan T-689 step E1, §5.1). Core file.
-- Owner: Stylist (UI). Load: core, after UI\Launcher.lua (OptionalDeps lists EllesmereUI, so it loads first when installed).
-- Rules (licence.ellesmereui: EllesmereUI is all rights reserved; we never open its code, only its two API docs):
--   * every EllesmereUI call in our addon lives in this file; other files read NS.EUI (plain values and functions)
--   * only calls documented in its PLUGINS_API.md / SKINNING_API.md, each guarded by type(E.X) == "function"
--     (and E.PLUGIN_API_VERSION where the docs give the call a version)
--   * no hooks, no writes to its tables or frames, no reads or writes of its `_` fields
--   * no EllesmereUI names in our labels (our section is "NairodCDM"; "EllesmereUI" only as a dropdown choice)
--   * (E3) our slim section in its options panel: RegisterPlugin("NairodCDM") with one module and one page "Main", the main
--     switches and an "Open NairodCDM" button; rows from EllesmereUI.Widgets only, setters are core setters, refused in combat
--     and during the search pre-build; /ncdm still opens OUR window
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

-- (E3, plan T-689 §5.2 D1) our own slim section in EllesmereUI's options: PLUGINS_API.md "EllesmereUI.RegisterPlugin(id, spec)"
-- (line 115), registered ONCE at load (the doc's FAQ: no need to wait for PLAYER_LOGIN). One module "NairodCDM" with one page
-- "Main" (spec fields label / modules, module key / title / description / pages / buildPage, doc lines 122-136). buildPage
-- uses only EllesmereUI.Widgets ("Building pages", line 818): W:SectionHeader, W:Toggle and W:DualRow (line 829; its half
-- types "toggle" is not used here, "dropdown" and "button" are; `disabled` / `disabledTooltip`; BlankRowCfg() for the blank
-- half, only in the last row of a section, so each dropdown and the button have a section of their own). Every row reads
-- NS.db / NS.acct and writes through the same core setters and hints as our own pages (HomePage / EllesmerePage / GeneralPage),
-- all in the core: the Options part is not loaded (the button asks for it, out of combat). Setters refuse in combat and
-- while the search's hidden pre-build runs (IsSearchPrebuild, line 169; "Search", line 883). Callbacks run protected (line 918).
local function InCombat() return InCombatLockdown() end
local function Prebuild() return type(E.IsSearchPrebuild) == "function" and E.IsSearchPrebuild() == true end
local function Guard(fn)
    return function(...)
        if InCombat() or Prebuild() then return end
        return fn(...)
    end
end

-- the switch of the other addon that stops ITS tracked bars (only the player can flip it); shown when NairodCDM is picked
local TRACK_PATH = "Cooldown Manager > Tracking Bars > \"Use Blizzard CDM Bars\""
local function ResOn(key)
    local r = NS.db and NS.db.resources
    return r ~= nil and r[key] ~= nil and r[key].enabled == true
end
local function SetRes(key, hint)
    return Guard(function(v)
        local r = NS.db and NS.db.resources
        if r and r[key] then NS.Set(r[key], "enabled", v == true, hint) end
    end)
end
local BY_VALUES, BY_ORDER = { eui = "EllesmereUI (default)", ncdm = "NairodCDM" }, { "eui", "ncdm" }

local function BuildMain(_, parent, y0)
    local W = E.Widgets
    if type(W) ~= "table" or type(W.SectionHeader) ~= "function" or type(W.Toggle) ~= "function"
        or type(W.DualRow) ~= "function" or type(E.BlankRowCfg) ~= "function" then
        return 0
    end
    local y = y0
    local function Header(text)
        local _, h = W:SectionHeader(parent, text, y)
        y = y - (tonumber(h) or 0)
    end
    local function Tgl(text, get, set)
        local _, h = W:Toggle(parent, text, y, get, set)
        y = y - (tonumber(h) or 0)
    end
    local function Dual(half)
        local _, h = W:DualRow(parent, y, half, E.BlankRowCfg())
        y = y - (tonumber(h) or 0)
    end

    Header("GROUPS")
    Tgl("Unlock groups (drag to move)", function() return NS.db ~= nil and not NS.db.locked end, Guard(function(v)
        if NS.Display and NS.Display.SetLocked then NS.Display.SetLocked(not v) end
    end))
    Tgl("Hide Blizzard's tracked bars", function() return NS.db ~= nil and NS.db.hideBlizzard == true end, Guard(function(v)
        NS.Set(NS.db, "hideBlizzard", v == true, "blizz")
    end))

    Header("TRACKED BARS")
    Dual({ type = "dropdown", text = "Tracked bars drawn by", values = BY_VALUES, order = BY_ORDER,
        tooltip = "Which addon draws the bars of your tracked buffs. To stop the other addon's bars, turn on " .. TRACK_PATH
            .. " in its options.",
        disabled = function() return not EUI.cdmActive() end,
        disabledTooltip = "This applies only while its Cooldown Manager is on.",
        getValue = function() return NS.db and NS.db.trackedBy == "ncdm" and "ncdm" or "eui" end,
        setValue = Guard(function(v)
            local was = NS.db.trackedBy == "ncdm" and "ncdm" or "eui"
            local now = v == "ncdm" and "ncdm" or "eui"
            NS.Set(NS.db, "trackedBy", now, "rebuild")
            -- picking NairodCDM: say where the other addon's own tracked bars are switched off (documented popup, line 788)
            if was == "eui" and now == "ncdm" and type(E.ShowConfirmPopup) == "function" then
                pcall(E.ShowConfirmPopup, E, { title = "Tracked bars", confirmText = "OK", hideCancel = true,
                    message = "To use NairodCDM's tracked bars, turn on " .. TRACK_PATH
                        .. " in this panel. Until then, both sets of bars show." })
            end
        end) })

    Header("RESOURCE BARS")
    Dual({ type = "dropdown", text = "Resource bars drawn by", values = BY_VALUES, order = BY_ORDER,
        tooltip = "Which addon draws your power and class resource bars.",
        disabled = function() return not EUI.resActive() end,
        disabledTooltip = "This applies only while its Resource Bars module is on.",
        getValue = function() return NS.db and NS.db.resourcesBy == "ncdm" and "ncdm" or "eui" end,
        setValue = Guard(function(v) NS.Set(NS.db, "resourcesBy", v == "ncdm" and "ncdm" or "eui", "res") end) })

    Header("BARS")
    Tgl("Power bar", function() return ResOn("power") end, SetRes("power", "res"))
    Tgl("Class resource bar", function() return ResOn("class") end, SetRes("class", "res"))
    Tgl("Cast bar", function()
        local c = NS.db and NS.db.castbars
        return c ~= nil and c.cast ~= nil and c.cast.enabled == true
    end, Guard(function(v)
        local c = NS.db and NS.db.castbars
        if c and c.cast then NS.Set(c.cast, "enabled", v == true, "cast") end
    end))
    if NS.Launcher and NS.Launcher.SetShown then
        Tgl("Minimap button", function() return NS.acct ~= nil and NS.acct.minimap ~= nil and not NS.acct.minimap.hide end,
            Guard(function(v) NS.Launcher.SetShown(v == true) end))
    end

    Header("NAIRODCDM")
    Dual({ type = "button", text = "Open NairodCDM", onClick = Guard(function() NS.OpenOptions() end) })
    return math.abs(y)
end

if type(E.RegisterPlugin) == "function" then
    local ok, done = pcall(E.RegisterPlugin, "NairodCDM", {
        label = "NairodCDM",
        modules = { {
            key = "Main", title = "NairodCDM", description = "The main switches. The full settings are in /ncdm.",
            pages = { "Main" }, buildPage = BuildMain,
        } },
    })
    if not ok or done == false then
        if NS.Error then NS.Error("EllesmereUI RegisterPlugin", ok and "the section was rejected" or done) end
    end
end

-- our settings changed from our own window (or a module loaded): the section's page, if built, shows them again. Doc lines 154-165:
-- GetPluginModuleKey + GetActiveModule -> RefreshPage(true) for the visible page, InvalidateModulePageCache(key) for a cached one.
local function RefreshPanel()
    if type(E.GetPluginModuleKey) ~= "function" or type(E.IsPluginRegistered) ~= "function" then return end
    if E.IsPluginRegistered("NairodCDM") ~= true then return end
    local key = E.GetPluginModuleKey("NairodCDM", "Main")
    if not key then return end
    local ok, err = pcall(function()
        if type(E.GetActiveModule) == "function" and E:GetActiveModule() == key then
            if type(E.RefreshPage) == "function" then E:RefreshPage(true) end
        elseif type(E.InvalidateModulePageCache) == "function" then
            E:InvalidateModulePageCache(key)
        end
    end)
    if not ok and NS.Error then NS.Error("EllesmereUI refresh", err) end
end
if NS.On then NS.On("settingsChanged", RefreshPanel) end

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
    if c or r then RefreshPanel() end                       -- (E3) the section's greyed rows follow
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
