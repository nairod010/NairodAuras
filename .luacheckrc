-- luacheck config for NairodCDM (T-572; code standard rows S6, C1, C8, X2). Run by build.ps1 -Check when luacheck
-- is found. WoW runs Lua 5.1. The only globals we write are NairodCDMDB and the slash command; every other name
-- read from the global table is listed under read_globals (generated from `luac -l` GETGLOBAL on 2026-12-16, then
-- trimmed to what the code reads). Keep this list and .luarc.json's "diagnostics.globals" in step.
std = "lua51"
max_line_length = false          -- long lines are code-standard row C7 (a review rule), not a lint finding
codes = true

-- globals we may write (S6): the saved variables and the slash command
globals = {
    "NairodCDMDB",
    "SLASH_NAIRODCDM1",
    "SLASH_NAIRODCDM2",
    -- (T-627) the old names stay allowed only while the rename steps land; the final sweep removes these three
    "MyAuraBarsDB",
    "SLASH_MYAURABARS1",
    "SLASH_MYAURABARS2",
    SlashCmdList = { fields = { NAIRODCDM = { read_only = false }, MYAURABARS = { read_only = false } } },
}

-- the WoW API and Blizzard globals the code reads (never written)
read_globals = {
    -- Lua extensions of the WoW client
    "bit", "debugprofilestop", "debugstack", "geterrorhandler", "hooksecurefunc", "issecretvalue", "time",
    "tinsert", "wipe",
    -- C_ namespaces and other API tables
    "C_ActionBar", "C_AddOnProfiler", "C_AddOns", "C_CVar", "C_ClassColor", "C_ClassTalents", "C_Container",
    "C_CooldownViewer", "C_CurveUtil", "C_DurationUtil", "C_EncodingUtil", "C_EventUtils", "C_Item", "C_Secrets",
    "C_SpecializationInfo", "C_Spell", "C_SpellBook", "C_StringUtil", "C_Timer", "C_TradeSkillUI", "C_Traits",
    "C_UnitAuras", "Constants", "CurveConstants", "CustomAuraContainerConstants", "Enum", "EventRegistry",
    "AnchorUtil", "CooldownViewerUtil", "PixelUtil",
    -- global functions
    "AbbreviateNumbers", "CreateColor", "CreateFrame", "EnumerateFrames", "GetActionInfo", "GetAddOnMemoryUsage",
    "GetAddOnMetadata", "GetBuildInfo", "GetCVarBool", "GetClassInfo", "GetCollapsingStarCost", "GetCursorPosition",
    "GetInstanceInfo", "GetInventoryItemID", "GetInventoryItemTexture", "GetNetStats", "GetNumClasses",
    "GetNumSpecializationsForClassID", "GetNumTotemSlots", "GetPhysicalScreenSize", "GetPowerTypeSecrecy",
    "GetRealmName", "GetRuneCooldown", "GetSpecialization", "GetSpecializationInfoForClassID", "GetSpellBaseCooldown",
    "GetTime", "GetTotemDuration", "GetTotemInfo", "GetUIPanel", "GetUnitChargedPowerPoints",
    "GetUnitEmpowerHoldAtMaxTime", "GetUnitEmpowerStageDuration", "HideUIPanel", "InCombatLockdown",
    "IsControlKeyDown", "IsInInstance", "IsKeyDown", "IsLoggedIn", "IsMouseButtonDown", "IsPlayerSpell",
    "IsShiftKeyDown", "LoadAddOn", "SetCVar", "ShowUIPanel", "UnitAffectingCombat", "UnitCanAttack",
    "UnitCastingDuration", "UnitCastingInfo", "UnitChannelDuration", "UnitChannelInfo", "UnitClass",
    "UnitEmpoweredChannelDuration", "UnitExists", "UnitHasVehicleUI", "UnitHealthMax", "UnitIsDead",
    "UnitIsDeadOrGhost", "UnitName", "UnitPartialPower", "UnitPower", "UnitPowerDisplayMod", "UnitPowerMax",
    "UnitPowerPercent", "UnitPowerType", "UnitStagger", "UpdateAddOnMemoryUsage",
    -- frames, tables and strings of the Blizzard UI
    "AddonCompartmentFrame", "ColorPickerFrame", "CooldownViewerSettings", "EditModeManagerFrame", "GameTooltip",
    "Minimap", "PlayerCastingBarFrame", "PowerBarColor", "RAID_CLASS_COLORS", "Settings", "SettingsPanel",
    "STANDARD_TEXT_FONT", "UIParent", "UISpecialFrames", "WorldFrame",
    "COOLDOWN_VIEWER_TOOLTIP_POTION_COMBAT_TITLE", "COOLDOWN_VIEWER_TOOLTIP_POTION_DEMONIC_HEALTHSTONE_TITLE",
    "COOLDOWN_VIEWER_TOOLTIP_POTION_HEALTHSTONE_TITLE", "COOLDOWN_VIEWER_TOOLTIP_POTION_HEALTH_TITLE",
    "ENABLE_COOLDOWN_VIEWER", "FAILED", "INTERRUPTED",
    -- optional libraries and other addons (presence checks only)
    "LibStub", "EllesmereUI",
}

-- Ignored, and why:
--   212  unused argument: event handlers and hooks have fixed signatures (self, event, elapsed, ...)
--   211/_.* and 213/_.*  a local or loop variable named _ or _x is unused on purpose
--   432/self  an inner function's self shadows the outer one (methods inside methods)
ignore = { "212", "211/_.*", "213/_.*", "432/self" }
