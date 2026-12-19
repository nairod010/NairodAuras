-- UI/EllesmereBridge: the one place NairodCDM talks to EllesmereUI (T-703, plan T-689 step E1, §5.1). Core file.
-- Owner: Stylist (UI). Load: core, after UI\Launcher.lua (OptionalDeps lists EllesmereUI, so it loads first when installed).
-- Rules (licence.ellesmereui: EllesmereUI is all rights reserved; we never open its code, only its two API docs):
--   * every EllesmereUI call in our addon lives in this file; other files read NS.EUI (plain values and functions)
--   * only calls documented in its PLUGINS_API.md / SKINNING_API.md, each guarded by type(E.X) == "function"
--     (and E.PLUGIN_API_VERSION where the docs give the call a version)
--   * no hooks, no writes to its tables or frames, no reads or writes of its `_` fields
--   * no EllesmereUI names in our labels (our section is "NairodCDM"; "EllesmereUI" only as a dropdown choice)
--   * (E6) RegisterSkin("NairodCDM"): its skin object S is kept in NS.EUI.skin only while optUI.euiSkin == true; read by
--     UI/UIKit.lua (UI.Skin: button, edit box, scroll bar) and UI/Options/Window.lua (S.Shell). nil = our own look, untouched
--   * (E7b) our groups and extras as movers in its Unlock Mode (MakeUnlockElement, RegisterUnlockElements, a mode listener,
--     NotifyElementResized), registered once at PLAYER_LOGIN unless optUI.euiUnlock == false; saves go through our own setters
--     (T-744) setWidth / setHeight are passed too (the cog's Width / Height box and width matches). Size owner rule: a size set from
--     EllesmereUI's Unlock Mode wins. It turns off our own "match width" for that group and an extra's "follow the main icon row"
--     (done in Core/Position.lua); height has no match on our side. Not in combat; errors go to NS.Error.
--   * (E3) our slim section in its options panel: RegisterPlugin("NairodCDM") with one module and one page "Main", the main
--     switches and an "Open NairodCDM" button; rows from EllesmereUI.Widgets only, setters are core setters, refused in combat
--     and during the search pre-build; /ncdm still opens OUR window
--   * nothing here runs in combat that could be protected; getters are plain reads
--   * (A2) two functions for the glow on its Cooldown Manager ability icons (Sources/Container/EuiHosts.lua reads them):
--     NS.EUI.IconsFor(spellID, out) (GetCDMIconsForSpell: the icons now showing an ability; empty in combat or when it is missing)
--     and NS.EUI.OnCdmChanged(fn) (fn runs when its options panel closed, its Unlock Mode closed, or its CDM module loaded late)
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

-- (A2) The Cooldown Manager icons now showing an ability (PLUGINS_API.md "GetCDMIconsForSpell"): `out` is wiped and filled
-- with them, then returned (empty when the call isn't there, in combat, or fails). The function exists only while EllesmereUI's
-- Cooldown Manager module is loaded. The icons are read-only: callers draw on a frame of their own that is a child of the icon,
-- keep per-icon state in their own table, and never write a field onto an icon, reparent, hide, move, resize or hook it. Look the
-- icons up again rather than keeping them. The lookup walks every icon: call it when the tracked spell changes, never per frame.
-- A failure goes to NS.Error once (a repeated one would only repeat).
local iconsFailed = false
function EUI.IconsFor(spellID, out)
    out = out or {}
    for i = #out, 1, -1 do out[i] = nil end
    if type(E.GetCDMIconsForSpell) ~= "function" or InCombatLockdown() then return out end
    if type(spellID) ~= "number" or (issecretvalue and issecretvalue(spellID)) then return out end
    local ok, list = pcall(E.GetCDMIconsForSpell, spellID, out)
    if not ok then
        if not iconsFailed then
            iconsFailed = true
            if NS.Error then NS.Error("EllesmereUI GetCDMIconsForSpell", list) end
        end
        for i = #out, 1, -1 do out[i] = nil end
        return out
    end
    if type(list) == "table" and list ~= out then
        for i = 1, #list do out[i] = list[i] end
    end
    return out
end

-- (A2) fn() is called whenever EllesmereUI may have rebuilt its Cooldown Manager icons: its options panel closed
-- (RegisterOnHide, PLUGINS_API.md ~694-697: one internal handler, it cannot be unregistered), its Unlock Mode closed (our
-- "NairodCDM" listener in RegisterMovers) and the late load of its Cooldown Manager module (RunOwed). Also in combat: the
-- listener decides what to defer. Each fn runs in a pcall; an error goes to NS.Error once per fn.
local cdmListeners, cdmListenerFailed = {}, {}
function EUI.OnCdmChanged(fn)
    if type(fn) == "function" then cdmListeners[#cdmListeners + 1] = fn end
end
local function FireCdmChanged()
    for i, fn in ipairs(cdmListeners) do
        local ok, err = pcall(fn)
        if not ok and not cdmListenerFailed[i] then
            cdmListenerFailed[i] = true
            if NS.Error then NS.Error("EllesmereUI OnCdmChanged", err) end
        end
    end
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

-- (E6, plan T-689 §5.2 D4) let EllesmereUI repaint our options window: SKINNING_API.md "Quick start" (lines 19-27): RegisterSkin(name,
-- function(S) ... end), registered at load. The callback runs once per session (at PLAYER_LOGIN, or at once when registered later)
-- and only while the player has its skinning on for us ("When your callback runs", lines 37-45). We keep S in NS.EUI.skin ONLY when optUI.euiSkin == true; UIKit.lua
-- (UI.Skin) and Options/Window.lua then call its primitives on frames we made; nil = no-op, our Block look as is. The toggle needs a /reload,
-- so nothing is un-skinned live. S.OnLooksChanged is not used: skinned frames follow by themselves (lines 118-135, 137-148) and our own
-- accent follows through RegAccent above.
local pendingSkin           -- S, kept until the account is readable (NS.acct is read lazily)
local function ResolveSkin()
    if not pendingSkin or not NS.acct then return end
    local ui = NS.acct.optUI
    if type(ui) == "table" and ui.euiSkin == true then EUI.skin = pendingSkin end
    pendingSkin = nil
end
if type(E.RegisterSkin) == "function" then
    local ok, err = pcall(E.RegisterSkin, "NairodCDM", function(S)
        if type(S) ~= "table" then return end
        pendingSkin = S
        ResolveSkin()
    end)
    if not ok and NS.Error then NS.Error("EllesmereUI RegisterSkin", err) end
end

-- (E7b, plan T-689 §5.2 D7, decision 11) our groups and extras (resource bars, cast bar, GCD bar) as movers in its Unlock Mode,
-- registered once at PLAYER_LOGIN (below) when optUI.euiUnlock ~= false (nil = on; read here, so a change needs a /reload).
-- Doc calls (PLUGINS_API.md): MakeUnlockElement(opts) (597-601) and RegisterUnlockElements(elements [, folder]) (660), "Unlock Mode
-- movers" (597-662: required fields 603-614, elementOptions 616-624 v7, optional fields 650-658 v8: isHidden, noInitHook, noSpecLayout);
-- NotifyElementResized(key) (664, v8); RegisterUnlockModeListener(owner, fn(active, closeAction)) (676-695, v8);
-- GetPluginModuleKey (154); folder / owner naming (955). Everything needs API version 8. The doc does not say a second RegisterUnlockElements is allowed, so
-- every group of the profile (all specs: they are separate lists in NS.db.groups) and every extra that exists at login is
-- registered once and isHidden() says which are live; a group made later (or a profile switch) shows in Unlock Mode after a /reload.
-- The adapter is Core/Position.lua U.ElementInfo (key, label, frame, size, isHidden, load / save / clear / apply; the three that
-- write refuse in combat). noInitHook + noSpecLayout: our saved position stays the only source of truth; EllesmereUI never
-- places our frames itself, it asks applyPos.
local function Plain(v) return type(v) == "number" and v == v and not (issecretvalue and issecretvalue(v)) end
local moverGid = {}              -- element key -> group id
local moverKeys = {}             -- the registered keys in order (the resize notice walks them)
local snap = nil                 -- key -> { point, relPoint, x, y } as loadPos gave when the session opened

local function Info(gid) return NS.Unlock and NS.Unlock.ElementInfo and NS.Unlock.ElementInfo(gid) or nil end

-- an offset of a point of the screen from its centre, in UIParent units
local function ScreenPointOffset(point)
    local w, h = UIParent:GetWidth(), UIParent:GetHeight()
    local x = point:find("LEFT") and -w / 2 or (point:find("RIGHT") and w / 2 or 0)
    local y = point:find("TOP") and h / 2 or (point:find("BOTTOM") and -h / 2 or 0)
    return x, y
end

-- where the frame really is, as { point, relPoint, x, y } relative to UIParent: as saved when it hangs from the screen; a
-- stacked group (hung from another group or a named frame) from its screen position, the same point of it. Frame reads go through
-- NS.Unlock.ScreenOffset (pcall + issecretvalue); when it can't read, the saved numbers are given.
local function LoadPos(key)
    local info = Info(moverGid[key])
    if not info then return nil end
    local point, relTo, relPoint, x, y = info.load()
    if type(point) ~= "string" then return nil end
    x, y = Plain(x) and x or 0, Plain(y) and y or 0
    if type(relPoint) ~= "string" then relPoint = point end
    if relTo ~= nil and relTo ~= "UIParent" then
        local dx, dy = NS.Unlock.ScreenOffset(info.getFrame(), point)
        if dx and dy then
            local rx, ry = ScreenPointOffset(point)
            point, relPoint, x, y = point, point, dx - rx, dy - ry
        end
    end
    return { point = point, relPoint = relPoint, x = x, y = y }
end

local function Near(a, b) return math.abs(math.floor(a + 0.5) - math.floor(b + 0.5)) <= 1 end
local function SamePos(p, q)
    return type(p) == "table" and type(q) == "table" and p.point == q.point and p.relPoint == q.relPoint
        and Plain(p.x) and Plain(q.x) and Plain(p.y) and Plain(q.y) and Near(p.x, q.x) and Near(p.y, q.y)
end

-- EllesmereUI asks us to save a place: a real move is saved; the exit / discard restore gives back the values loadPos gave when
-- the session opened (snap, taken in the listener's fn(true); the listener is registered at login, and the doc calls fn(true) at
-- once for a session already open), so those write nothing and a stacked group is not cut loose onto the screen. The frame is put
-- back where our saved place says (applyPos; no saved write), which also undoes a preview move of the session.
-- Only the snapshot is compared: loadPos NOW reads the frame's live spot, and EllesmereUI moves the frame while dragging, so at
-- "save" it equals the dragged place and would swallow a real move. LoadPos is the reference only when there is no snapshot.
local function SavePos(key, point, relPoint, x, y)
    if InCombatLockdown() then return end
    local info = Info(moverGid[key])
    if not info then return end
    local want = { point = point, relPoint = relPoint, x = x, y = y }
    local ref = snap and snap[key]
    if ref == nil then ref = LoadPos(key) end
    if SamePos(want, ref) then
        info.apply()
        return
    end
    info.save(point, relPoint, x, y)
end

-- sizes are plain numbers or 0 (a frame anchored to a secret one reports secret sizes)
local function SizeOf(key)
    local info = Info(moverGid[key])
    if not info then return 0, 0 end
    local ok, w, h = pcall(info.getSize)
    if ok and Plain(w) and Plain(h) then return w, h end
    return 0, 0
end

local lastSize = {}
local resizeQueued = false
local function NotifyResized()
    resizeQueued = false
    if InCombatLockdown() or type(E.NotifyElementResized) ~= "function" then return end
    for _, key in ipairs(moverKeys) do
        local w, h = SizeOf(key)
        local old = lastSize[key]
        if old == nil then
            lastSize[key] = { w, h }                    -- the first look is the size at registration: no notice
        elseif old[1] ~= w or old[2] ~= h then
            old[1], old[2] = w, h
            -- (throttled per key by EllesmereUI; only changed sizes, once per frame batch)
            local ok, err = pcall(E.NotifyElementResized, key)
            if not ok and NS.Error then NS.Error("EllesmereUI NotifyElementResized", err) end
        end
    end
end
local function QueueResized()
    if resizeQueued or #moverKeys == 0 then return end
    resizeQueued = true
    C_Timer.After(0.3, NotifyResized)
end

-- (T-744) EllesmereUI's optional setWidth(key, w) / setHeight(key, h) (PLUGINS_API.md ~650-670): the cog's Width / Height box and the
-- width matches set our frame's size; w may be nil (put the stored size back). The adapter (Core/Position.lua U.ElementInfo) has
-- setWidth(w) / setHeight(h): the total size in UIParent units or nil, true when a size changed, refused in combat. Here: not in
-- combat, a secret or odd value is refused, an error is caught and goes to NS.Error once per kind. After a change our own relayout
-- has run, so the coalesced resize notice is queued (EllesmereUI ignores it while it applies its own match; it is only tidy).
local sizeErr = {}
local function SetSize(gid, field, v)
    if InCombatLockdown() then return end
    if v ~= nil and not Plain(v) then return end
    local info = Info(gid)
    if not (info and type(info[field]) == "function") then return end
    local ok, changed = pcall(info[field], v)
    if not ok then
        if NS.Error and not sizeErr[field] then
            sizeErr[field] = true
            NS.Error("EllesmereUI " .. field, changed)
        end
        return
    end
    if changed then QueueResized() end
end

local moversDone = false
local function RegisterMovers()
    if moversDone then return end
    moversDone = true
    local ui = NS.acct and NS.acct.optUI
    if type(ui) == "table" and ui.euiUnlock == false then return end
    if EUI.apiVersion < 8 then return end
    if type(E.MakeUnlockElement) ~= "function" or type(E.RegisterUnlockElements) ~= "function"
        or type(E.RegisterUnlockModeListener) ~= "function" or not (NS.Unlock and NS.Unlock.ElementInfo and NS.db) then
        return
    end
    -- the ids: this spec's groups and the extras first (U.ElementGroups), then the other specs' groups
    local ids, seen = {}, {}
    for _, gid in ipairs(NS.Unlock.ElementGroups(true)) do
        if not seen[gid] then seen[gid] = true; ids[#ids + 1] = gid end
    end
    local rest = {}
    for gid in pairs(NS.db.groups or {}) do
        if not seen[gid] then rest[#rest + 1] = gid end
    end
    table.sort(rest, function(a, b) return tostring(a) < tostring(b) end)
    for _, gid in ipairs(rest) do ids[#ids + 1] = gid end

    local modKey = type(E.GetPluginModuleKey) == "function" and E.GetPluginModuleKey("NairodCDM", "Main") or nil
    local list = {}
    for i, gid in ipairs(ids) do
        local info = Info(gid)
        if info then
            local key = info.key
            moverGid[key] = gid
            moverKeys[#moverKeys + 1] = key
            local ok, el = pcall(E.MakeUnlockElement, {
                key = key, label = info.label, group = "NairodCDM", order = i,
                getFrame = function() local f = Info(gid); return f and f.getFrame() or nil end,
                getSize = function() return SizeOf(key) end,
                isHidden = function() local f = Info(gid); return f == nil or f.isHidden() == true end,
                savePos = SavePos,
                loadPos = LoadPos,
                clearPos = function() local f = Info(gid); if f then f.clear() end end,
                applyPos = function() local f = Info(gid); if f then f.apply() end end,
                -- (T-744) only when the adapter has them, so a build without the Position half still loads
                setWidth = type(info.setWidth) == "function" and function(_, w) SetSize(gid, "setWidth", w) end or nil,
                setHeight = type(info.setHeight) == "function" and function(_, h) SetSize(gid, "setHeight", h) end or nil,
                noInitHook = true, noSpecLayout = true,
                elementOptions = type(modKey) == "string" and { module = modKey, page = "Main" } or nil,
            })
            if ok and el then list[#list + 1] = el elseif NS.Error then NS.Error("EllesmereUI MakeUnlockElement", el) end
        end
    end
    if #list == 0 then return end
    local ok, err = pcall(E.RegisterUnlockElements, E, list, "NairodCDM")
    if not ok then
        if NS.Error then NS.Error("EllesmereUI RegisterUnlockElements", err) end
        return
    end
    -- a session opens: take the places loadPos gives (the exit / discard restore is compared with them); close OUR unlock mode so
    -- the two don't fight. A session closes: drop them; after "save" our frames follow the saved places (stacked children too).
    local okL, errL = pcall(E.RegisterUnlockModeListener, E, "NairodCDM", function(active, closeAction)
        if active then
            snap = {}
            for _, key in ipairs(moverKeys) do snap[key] = LoadPos(key) end
            if NS.Unlock.active and not InCombatLockdown() and NS.Display and NS.Display.SetLocked then NS.Display.SetLocked(true) end
        else
            snap = nil
            FireCdmChanged()                            -- (A2) its icons may have been rebuilt by the session
            if closeAction == "save" and not InCombatLockdown() and NS.Display and NS.Display.ApplyPositions then
                NS.Display.ApplyPositions()
            end
        end
    end)
    if not okL and NS.Error then NS.Error("EllesmereUI RegisterUnlockModeListener", errL) end
    -- our layout changes sizes (a setting, a rebuild, a spec change): the settings flush and the options refresh are the core hooks;
    -- the timer is coalesced and only a changed plain size makes a call. Known limit: our own unlock mode is not blocked while an
    -- EllesmereUI session is open (our Enter does not ask it); the listener only closes ours when theirs opens.
    if NS.On then
        NS.On("settingsChanged", QueueResized)
        NS.On("refresh", QueueResized)
    end
    QueueResized()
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
    if c then FireCdmChanged() end                          -- (A2) its icons exist (or are gone) now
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
        ResolveSkin()                                   -- (E6) its callback may have come before the account was readable
        -- (A2) its options panel closing may have rebuilt its Cooldown Manager bars (one handler, it cannot be unregistered)
        if type(E.RegisterOnHide) == "function" then
            local okH, errH = pcall(E.RegisterOnHide, E, FireCdmChanged)
            if not okH and NS.Error then NS.Error("EllesmereUI RegisterOnHide", errH) end
        end
        -- (E7b) the groups and extras exist as data now (LoadStore, Resources.Init and Castbars.Init ran at ADDON_LOADED)
        local okM, errM = pcall(RegisterMovers)
        if not okM and NS.Error then NS.Error("EllesmereUI movers", errM) end
        -- a saved "follow EllesmereUI" choice applies now that its accent can be read
        if NS.Kit and NS.Kit.FollowsEUI and NS.Kit.FollowsEUI("accentFrom") then NS.Kit.ApplyAccent() end
    end
end)
