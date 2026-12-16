-- Profiles: only adds P.Toggle (open the Profiles page) to NS.Profiles.
-- Owner: Stylist (UI). Load: part Options, after UI\Welcome.lua.
-- Must not: hold export / import logic (it lives in Core/Transfer.lua, NS.Profiles) or the dialogs (the Profiles page in UI/Options/ProfilesPage.lua).
local ADDON, NS = ...

local P = NS.Profiles

-- older versions had a window of their own; the options page replaced it
function P.Toggle() if NS.Options and NS.Options.Open then NS.Options.Open("profiles") end end
