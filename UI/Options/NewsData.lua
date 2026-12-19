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
-- The history before the entry for 0.2.1.0 is not listed on purpose: the page starts with that release.
local _, NS = ...

local O = NS.Options
local S = O.Shared

S.news = {
    {
        version = "0.2.1.1",
        date = "",
        new = {
            "One click: \"Add Bloodlust group\" shows an icon whenever any Bloodlust, Heroism, Time Warp, Primal Rage, Fury of the Aspects or drums buff is on you.",
            "Kick alert: says \"Kick\" (or your own word) only when your focus (or your target when you have no focus) starts a cast you can interrupt and your interrupt is ready; or plays a sound you pick (game sounds or your SharedMedia sounds) on every focus (or target) cast while your interrupt is ready.",
            "Debuff counters: a new page where you add your own debuffs (Doom is there for Demonology); each shows how many enemies carry it out of those in combat, e.g. 3/5. A counter can sit on a bar or icon that already tracks the same debuff (\"Show on\").",
        },
    },
    {
        version = "0.2.1.0",
        date = "2026-12-19",
        new = {
            "A new options window: a sidebar of feature areas (Start, Groups, Bars, Look, Setup, General) with on/off counts.",
            "Search the settings from the top of the sidebar; \"Show only what's on\" hides the items that are switched off.",
            "A Home page: shortcuts (move groups, add an aura, new group, setup guide), the main switches and a little help.",
            "A \"This window\" page: accent colour, window font and scale, and how the sidebar starts.",
            "This \"What's new\" page. A dot by its link in the sidebar tells you when there is something you haven't seen.",
            "Cooldown text: show a group as text lines, each with the spell's icon, name and the time until it's ready.",
            "Text lines can show your own words between the name and the time, set per group, or per spell to override it.",
            "Too narrow? The line wraps like a sentence onto a second row (below or above), or the name is shortened: your choice.",
            "Text lines can appear only in the last seconds of a cooldown (\"Only show in the last seconds\").",
            "A cooldown can be in a text group and in a bar or icon group at the same time.",
            "Every group can have its own text positions, and the name, time and stack text each have their own size.",
            "With EllesmereUI: its Unlock Mode can resize our groups, and our aura glow and pandemic look show on its Cooldown Manager icons.",
        },
        changed = {
            "One setting per row, with a \"?\" help, a mark on what you changed, a small x to reset it, and an R on what needs a /reload.",
            "The window always opens on Home. Opening it from a cog or button still goes straight to that page.",
            "After combat the window comes back on the page, group and tab you had open.",
            "Groups and their settings are on one screen: the group tree sits in a column at the left of the group pages.",
        },
        fixed = {
            "The stack count on icons is drawn at exactly the size you set; it was quietly capped small.",
            "\"Match width\" now covers the frame it is anchored to exactly, to the pixel (icon rows, aura rows, shared rows, columns, bars).",
        },
    },
}
