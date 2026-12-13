-- Profiles (options part): the export / import logic lives in Core/Transfer.lua (NS.Profiles);
-- the dialogs are the Profiles page in UI/Options.lua. This file only adds P.Toggle.
local ADDON, NS = ...

local P = NS.Profiles

-- older versions had a window of their own; the options page replaced it
function P.Toggle() if NS.Options and NS.Options.Open then NS.Options.Open("profiles") end end
