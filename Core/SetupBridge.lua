-- SetupBridge (setup part, first file; T-507): the part's own `...` table is a new, empty one; this file makes every
-- read and write of NS in the part's files reach the core's NS table (as UI/OptionsBridge.lua does for the options part).
-- Owner: Responsive Rita (Core). Load: part Setup, its first file (after UI/Launcher.lua in the .toc).
-- Must not: do anything but link NS to the core table; use pairs, next, rawget or rawset on NS.
-- One folder (dev load): this file runs inside the core and NS already is the core table.
-- Rule for the part's files: no pairs(NS), next(NS, rawget(NS or rawset(NS (they would see the empty table).
-- The part (#@module Setup: My_Aura_Bars_Setup, LoadOnDemand): this file, Core/Transfer.lua,
-- Features/ResourceChoices.lua, Core/Setup.lua, UI/LayoutsBuild.lua. Loaded out of combat only by
-- NS.EnsureSetup (Core.lua), before the options part and before a style's apply / undo or a quiet build.
local ADDON, NS = ...
local CORE = "My_Aura_Bars"
if ADDON == CORE then return end
local A = C_AddOns
local ok, core = pcall(A and A.GetAddOnLocalTable, CORE)
if not ok or type(core) ~= "table" then
    error("NairodCDM setup: can't reach the core addon table (## AllowAddOnTableAccess missing?)")
end
if core ~= NS then
    setmetatable(NS, { __index = core, __newindex = core })
end
