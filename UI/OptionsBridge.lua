-- OptionsBridge (Options part, first file): the part's own `...` table is a new, empty one;
-- this makes every read and write of NS in the part's files reach the core's NS table.
-- One folder (dev load): this file runs inside the core and NS already is the core table.
-- Rule for the part's files: no pairs(NS), next(NS, rawget(NS or rawset(NS (they would see the empty table).
local ADDON, NS = ...
local CORE = "My_Aura_Bars"
if ADDON == CORE then return end
local A = C_AddOns
local ok, core = pcall(A and A.GetAddOnLocalTable, CORE)
if not ok or type(core) ~= "table" then
    error("NairodCDM options: can't reach the core addon table (## AllowAddOnTableAccess missing?)")
end
if core ~= NS then
    setmetatable(NS, { __index = core, __newindex = core })
end
