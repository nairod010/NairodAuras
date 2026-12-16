-- OptionsBridge: makes every read and write of NS in the Options part's files reach the core's NS table.
-- Owner: Stylist (UI). Load: part Options, the part's first file (nothing before it).
-- Must not: hold any logic, or let the part's files use pairs(NS), next(NS, rawget(NS or rawset(NS (they see the empty table).
-- The part's own `...` table is a new, empty one. One folder (dev load): this file runs inside the core and NS already is it.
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
