-- Options/NewsData: the release notes shown on the "What's new" page of the /ncdm window (T-702, plan T-689 step N1).
-- Owner: Stylist (UI) writes the structure; Lead edits the text at each release. Load: part Options, before UI\Options\NewsPage.lua.
-- Must not: hold anything but text (no code, no saved data). NewsPage.lua reads S.news; nothing else does.
--
-- HOW TO ADD AN ENTRY AT A RELEASE (T-689 step N3)
--   1. Copy the first { ... } block of S.news below and paste it ABOVE it (the list is newest first).
--   2. Set version to the new "## Version:" of NairodCDM.toc (the page and the sidebar's dot compare against that number)
--      and date to the release day ("2026-12-18"; "" shows no date).
--   3. Fill new / changed / fixed with short plain lines, one thing per line, what the player sees (not how it was built).
--      Leave a list out (or empty) when it has nothing. Keep each line under about 120 characters.
--   4. Older entries stay as they are. Nothing else needs touching: the page lists every entry, the newest open.
-- The history before the entry for 2.1.0 is not listed on purpose: the page starts with that release.
local _, NS = ...

local O = NS.Options
local S = O.Shared

S.news = {
    {
        version = "2.1.0",
        date = "",
        new = {
            "A new options window: a sidebar of feature areas (Bars and icons, Resources, Cast bars, Profiles ...) instead of the old tabs.",
            "Search the settings from the top of the sidebar; \"Only what's on\" hides the areas you don't use.",
            "A Home page: shortcuts (move groups, add an aura, new group, setup guide), the main switches and a little help.",
            "A \"This window\" page: accent colour, window font and scale, and how the sidebar starts.",
            "This \"What's new\" page. A dot by its link in the sidebar tells you when there is something you haven't seen.",
        },
        changed = {
            "One setting per row, with a short help line, a mark on what you changed, a reset arrow, and a mark on what needs a /reload.",
            "The window always opens on Home. Opening it from a cog or button still goes straight to that page.",
            "After combat the window comes back on the page, group and tab you had open.",
            "Groups and their pages are on one screen: the group list sits at the left of the group pages.",
        },
        fixed = {},
    },
}
