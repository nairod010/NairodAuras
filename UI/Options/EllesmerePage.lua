-- Options/EllesmerePage: the "Integration" page of the EllesmereUI area of the /ncdm window (T-708, plan T-689 step E5a, §5.3):
--   what the link found, who draws the tracked bars, and whether our groups join EllesmereUI's Unlock Mode.
-- Owner: Stylist (UI). Load: part Options, after UI\Options\NewsPage.lua, before UI\Options\Window.lua.
-- Must not: call EllesmereUI (only NS.EUI from UI\EllesmereBridge.lua is read), write NairodCDMDB except through NS.Set / SetEach / Edit,
--   run protected calls in combat, read secret values.
-- Saved: NS.db.trackedBy = "eui" | "ncdm" (default "eui", T-713; the groups' source, applied by Data.lua and Mirror.lua);
--   account optUI.euiUnlock (nil counts as ON; the Unlock Mode registration comes in a later step and reads it after a /reload).
-- Without EllesmereUI (NS.EUI.present false) the page shows one note and the sidebar hides the area.
local _, NS = ...

local O = NS.Options
local S = O.Shared

local FORM_W = S.FORM_W
local NewPage, FormIn, Toggle, Drop = S.NewPage, S.FormIn, S.Toggle, S.Drop

S.PAGE_RANK.eui = 13

local function Present() return NS.EUI ~= nil and NS.EUI.present == true end

local function Opt() return NS.acct and NS.acct.optUI or {} end

-- the first write creates optUI; every write goes through NS.Set (as Sidebar.lua's OptSet)
local function OptSet(key, value)
    if not NS.acct then return end
    local ui = NS.acct.optUI
    if type(ui) ~= "table" then
        NS.Set(NS.acct, "optUI", {}, "none")
        ui = NS.acct.optUI
    end
    if type(ui) == "table" then NS.Set(ui, key, value, "none") end
end

-- (T-713) "ncdm" is the opt-in; nil or anything else counts as the default "eui"
local function TrackedBy() return NS.db.trackedBy == "ncdm" and "ncdm" or "eui" end

local function BuildEllesmerePage()
    local p = NewPage("eui", "EllesmereUI", "How this addon works next to EllesmereUI.")
    local f = FormIn(p, "eui", nil, 10, 20, FORM_W)

    if not Present() then
        f:Note(function() return "EllesmereUI is not loaded. Nothing to set here." end, 22)
        f:Finish()
        return
    end

    -- (T-712) read on every refresh, not once per build: its Cooldown Manager may load after the login (the bridge notices)
    local function CdmOn() return NS.EUI.cdmActive() == true end

    f:Section("Status")
    f:Note(function()
        local v = NS.EUI.apiVersion
        return "EllesmereUI found" .. ((type(v) == "number" and v > 0) and (" (plugin API " .. v .. ")") or "") .. "."
    end, 20)
    f:Note(function() return "Its Cooldown Manager: " .. (CdmOn() and "on" or "off") .. "." end, 20)

    -- (the Form cannot hide a row: the row is always built and greyed out while its Cooldown Manager is off; the note says why)
    f:Section("Tracked bars")
    f:Row("Tracked bars drawn by", Drop(function() return { { "EllesmereUI (default)", "eui" }, { "NairodCDM", "ncdm" } } end,
        TrackedBy, function(v) NS.Set(NS.db, "trackedBy", v == "ncdm" and "ncdm" or "eui", "rebuild") end, 170), CdmOn, nil,
        { alias = "tracked bars cooldown manager who draws", default = "eui",
          help = "While EllesmereUI's Cooldown Manager is on, it draws the bars of your tracked buffs. Pick NairodCDM to use ours"
              .. " instead. Only the tracked-bar groups change." })
    f:Note(function()
        if not CdmOn() then return "This applies only while EllesmereUI's Cooldown Manager is on." end
        if TrackedBy() == "eui" then
            return "EllesmereUI's Cooldown Manager draws your tracked bars. Your other groups are not affected."
        end
        return "NairodCDM draws your tracked bars. Turn off the tracked bars in EllesmereUI's Cooldown Manager, or both will show."
    end, 34)

    f:Section("Unlock Mode")
    f:Row("Show our groups in EllesmereUI's Unlock Mode", Toggle(function() return Opt().euiUnlock ~= false end,
        function(v) OptSet("euiUnlock", v == true) end), nil, nil,
        { reload = true, alias = "move positions unlock",
          help = "Lets you move our groups from EllesmereUI's Unlock Mode too. Applies after a /reload." })
    f:Finish()
end

S.pageBuilders.eui = BuildEllesmerePage
