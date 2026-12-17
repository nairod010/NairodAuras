-- Transfer (core): export a setup as a text string, and import one. No window code: the
-- Profiles page in UI/Options/ProfilesPage.lua and UI/Profiles.lua (P.Toggle) use this through NS.Profiles.
-- Owner: Responsive Rita (Core). Load: part Setup (CoreOwned), after Core/SetupBridge.lua.
-- Must not: make frames, or import in combat (refused); its saved writes are allowed: the Setup part is core-owned (arch.ownership).
--
-- How settings are layered:
--   account  (NairodCDMDB)   window scale and font, unlock settings;
--                            the named profiles; which profile each character uses
--   profile  (NS.db)         the looks every group shares (text layout, glow and
--                            pandemic looks), Blizzard bar hiding, the groups,
--                            and per class / spec:
--     class  classes[tag]    the "all specs" auras of a class
--     spec   specs[tag]      the spec's groups (in order) and its auras
--
-- An export holds one of four things:
--   spec     one spec's groups and auras ("all specs" auras written as its own)
--   class    every spec of the class, the shared auras once
--   profile  a whole profile: every class and spec in it, and its looks
--   style    (T-274) a My Style (UI/Styles.lua): { addon, v = 3, kind = "style", style = {...} }.
--            No spells in it: it works on every class. Importing one never touches the profile:
--            it is kept as a saved style (NS.Styles.Save) and may become the default for new groups.
-- Spec and class exports may carry the shared looks too (looks = {...}).
-- Encoding: Blizzard's own (CBOR, deflated, Base64 via C_EncodingUtil),
-- behind a "!NCDM:1!" prefix (T-632; "!MAB:1!" before the rename, still read).
-- Version 2 added looks and whole profiles; version 3 added styles.
-- spec / class / profile strings are still written as version 2 (their shape didn't change), so
-- older addon versions read them; only a style string is version 3 (an older version says it
-- was made by a newer one). Version 1, 2 and 3 strings all import. (T-632) Versions before 2.0.0 know only the old
-- prefix, so they no longer read strings made now.
--
-- (T-339) Split from UI/Profiles.lua: this file fills NS.Profiles; UI/Profiles.lua adds P.Toggle.
-- An import tells the options window through NS.Fire("profileChanged").
-- (T-507) In the setup part (#@module Setup: NairodCDM_Setup, LoadOnDemand): only the options window exports
-- and imports, and NS.EnsureOptions loads this part first. UI/Styles.lua reads P.LOOK_KEYS with its own copy as
-- the fallback.
local ADDON, NS = ...

local P = {}
NS.Profiles = P

P.PREFIX = "!NCDM:1!"
P.OLD_PREFIX = "!MAB:1!"   -- (T-632) strings made before the rename: still read, never written
local ADDON_TAG = "NairodCDM"
local ADDON_TAGS = { NairodCDM = true, MyAuraBars = true }   -- read: the tag now and the one before the rename
local VERSION = 3          -- the newest version read
local DATA_V = 2           -- what spec / class / profile exports are written as
local STYLE_V = 3          -- what a style export is written as
local LOOK_KEYS = { "textLayout", "glowLook", "pandemicLook" }
P.LOOK_KEYS = LOOK_KEYS                          -- (UI/Styles.lua keeps the same looks in a style)

local function ClassID() return select(3, UnitClass("player")) end
local function ClassName(id)
    local name = GetClassInfo and GetClassInfo(id or 0)
    return name or ("class " .. tostring(id))
end
P.ClassName = ClassName

local function SpecIndex(tag) return tonumber(tag) % 10 end

local function Looks()
    local out = {}
    for _, k in ipairs(LOOK_KEYS) do out[k] = NS.CopyTable(NS.db[k]) end
    return out
end

-- a bar ready for export: its group as a position in the group list
local function ExportBar(cfg, groupIndex)
    local c = NS.PlainCopy(cfg)
    c.group = groupIndex[c.group] or 1
    return c
end

local function ExportGroups(tag)
    local groups, index = {}, {}
    for i, gid in ipairs(NS.GroupIDs(tag)) do
        local g = NS.Group(gid)
        groups[i] = { name = g.name, pos = NS.CopyTable(g.pos), style = NS.CopyTable(g.style),
            disabled = g.disabled, match = g.match and NS.CopyTable(g.match) or nil,
            selfDebuffs = type(g.selfDebuffs) == "table" and NS.CopyTable(g.selfDebuffs) or nil }
        index[gid] = i
    end
    return groups, index
end

-- one spec; shared bars are written as plain ones
function P.BuildSpec(tag, withLooks)
    local groups, index = ExportGroups(tag)
    local bars = {}
    for _, cfg in ipairs(NS.BarList(tag)) do bars[#bars + 1] = ExportBar(cfg, index) end
    return { addon = ADDON_TAG, v = DATA_V, kind = "spec", class = ClassID(),
        spec = SpecIndex(tag), specName = NS.SpecName(tag), groups = groups, bars = bars,
        looks = withLooks and Looks() or nil }
end

-- every spec of the class, the shared bars once
function P.BuildClass(withLooks)
    local shared, sharedIndex = {}, {}
    for i, b in ipairs(NS.SharedBars()) do
        local c = NS.CopyTable(b)
        c.uid = nil
        shared[i] = c
        sharedIndex[b.uid] = i
    end
    local specs = {}
    for _, s in ipairs(NS.SpecList()) do
        local groups, index = ExportGroups(s.tag)
        local bars = {}
        for _, cfg in ipairs(NS.BarList(s.tag)) do
            if NS.IsShared(cfg) then
                local k = sharedIndex[rawget(cfg, "ref")]
                if k then bars[#bars + 1] = { ref = k, group = index[rawget(cfg, "group")] or 1 } end
            else
                bars[#bars + 1] = ExportBar(cfg, index)
            end
        end
        specs[#specs + 1] = { spec = SpecIndex(s.tag), specName = s.name, groups = groups, bars = bars }
    end
    return { addon = ADDON_TAG, v = DATA_V, kind = "class", class = ClassID(), shared = shared, specs = specs,
        looks = withLooks and Looks() or nil }
end

-- the whole active profile (every class in it)
-- (T-538) through NS.ProfileSnapshot: spec lists kept packed are read into the copy and no packed key is written
-- (an export is always the plain form, which any version can import). A list that can't be read stops the export
-- (a profile string missing bars would pass for a whole one): nil, why.
function P.BuildProfile()
    local data, lost = NS.ProfileSnapshot()
    if type(data) ~= "table" then return nil, "the profile could not be read" end
    if type(lost) == "number" and lost > 0 then
        local why = lost .. " spec list(s) of this profile could not be read; nothing was exported (/ncdm debug)"
        NS.Print(why)
        return nil, why
    end
    data.locked = nil
    return { addon = ADDON_TAG, v = DATA_V, kind = "profile", name = NS.ProfileName(), data = data }
end

----------------------------------------------------------------------------
-- Styles (T-274)
----------------------------------------------------------------------------

-- A style string comes from anywhere: only the fields of the style shape are kept (UI/Styles.lua
-- header), values are plain (numbers that are real, strings, booleans, small tables), and a key that
-- names a spell is dropped, so a style never carries one.
local STYLE_TOP = { name = "string", from = "string", slots = "table", res = "table", cast = "table",
    gcd = "table", castPlace = "string", gcdOn = "boolean", looks = "table",
    castPos = "table", resPos = "table" }          -- (T-291: { x, y }, checked below)
local SLOT_KEYS = { id = "string", role = "string", display = "string", style = "table", place = "table",
    sizeRule = "string", noBuild = "boolean" }       -- noBuild (T-278): a look for hand-made groups, not a group to create
local FROM = { clean = true, compact = true, blank = true, capture = true }
local SPELL_KEYS = { ids = true, spell = true, spellID = true, spellId = true, spells = true, glowAura = true,
    stackAura = true, buffSwipe = true }
local MAX_SLOTS, MAX_NODES, MAX_DEPTH = 24, 3000, 8

local function CleanValue(v, depth, budget)
    local tv = type(v)
    if tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return nil end
        return v
    elseif tv == "string" then
        return #v <= 200 and v or nil
    elseif tv == "boolean" then
        return v
    elseif tv == "table" then
        if depth > MAX_DEPTH then return nil end
        local out = {}
        for k, x in pairs(v) do
            budget.n = budget.n + 1
            if budget.n > MAX_NODES then return nil end
            if (type(k) == "string" and not SPELL_KEYS[k] and #k <= 60) or type(k) == "number" then
                local c = CleanValue(x, depth + 1, budget)
                if c ~= nil then out[k] = c end
            end
        end
        return out
    end
    return nil
end

-- a clean copy of a style table, or nil when it isn't a usable style
local function CleanStyle(st)
    local S = NS.Styles
    if not (S and S.Valid and type(st) == "table" and type(st.slots) == "table") then return nil end
    local budget = { n = 0 }
    local out = {}
    for key, want in pairs(STYLE_TOP) do
        local v = st[key]
        if type(v) == want and key ~= "slots" and key ~= "looks" then out[key] = CleanValue(v, 1, budget) end
    end
    -- (T-291) a spot is two real numbers and nothing else
    for _, key in ipairs({ "castPos", "resPos" }) do
        local p = out[key]
        if type(p) == "table" and type(p.x) == "number" and type(p.y) == "number" then
            out[key] = { x = p.x, y = p.y }
        else
            out[key] = nil
        end
    end
    if out.castPos and out.castPlace ~= "free" then out.castPos = nil end
    -- (T-298) a text's nudge (a bar's textX / textY, the cast bar's name / time) is a number, kept in -100..100
    for _, name in ipairs({ "res", "cast" }) do
        local t = out[name]
        if type(t) == "table" then
            for key, v in pairs(t) do
                if type(key) == "string" and (key:find("text[XY]$") or key == "nameX" or key == "nameY"
                    or key == "timerX" or key == "timerY") then
                    t[key] = type(v) == "number" and math.max(-100, math.min(100, v)) or nil
                end
            end
        end
    end
    -- (T-297) a bar's own texture is a name: a string, nothing else
    if type(out.res) == "table" then
        if out.res.textureAll ~= nil then out.res.textureAll = out.res.textureAll == true or nil end      -- (T-300)
        for key, v in pairs(out.res) do
            if type(key) == "string" and key:find("%.texture$") and type(v) ~= "string" then out.res[key] = nil end
        end
    end
    -- (T-302) on / off keys are booleans: the power bar, the cast bar's icon and its side
    if type(out.res) == "table" and out.res["power.enabled"] ~= nil and type(out.res["power.enabled"]) ~= "boolean" then
        out.res["power.enabled"] = nil
    end
    -- (T-313) a bar's text mode is a string; the class resource's text is a boolean
    if type(out.res) == "table" then
        for key, v in pairs(out.res) do
            if type(key) == "string" then
                if key == "class.showText" then
                    if type(v) ~= "boolean" then out.res[key] = nil end
                elseif (key:find("%.text$") or key == "dominion.count") and type(v) ~= "string" then
                    out.res[key] = nil
                end
            end
        end
    end
    if type(out.cast) == "table" then
        for _, key in ipairs({ "showIcon", "iconRight" }) do
            if out.cast[key] ~= nil and type(out.cast[key]) ~= "boolean" then out.cast[key] = nil end
        end
    end
    if out.name and #out.name > 40 then out.name = nil end
    if not (out.from and FROM[out.from]) then out.from = "capture" end
    out.slots = {}
    for _, slot in ipairs(st.slots) do
        if #out.slots >= MAX_SLOTS then break end
        if type(slot) == "table" then
            local c = {}
            for key, want in pairs(SLOT_KEYS) do
                if type(slot[key]) == want then c[key] = CleanValue(slot[key], 2, budget) end
            end
            out.slots[#out.slots + 1] = c
        end
    end
    if type(st.looks) == "table" then
        local looks = {}
        for _, key in ipairs(LOOK_KEYS) do
            if type(st.looks[key]) == "table" then looks[key] = CleanValue(st.looks[key], 2, budget) end
        end
        out.looks = looks
    end
    if budget.n > MAX_NODES or not S.Valid(out) then return nil end
    return out
end

-- an export of a style: a saved one by name (a preset gives a copy named "<Name> copy"), or with
-- no name this spec's setup as it is now. Returns the payload, or nil and why.
function P.BuildStyle(name)
    local S = NS.Styles
    if not S then return nil, "Styles aren't available." end
    local style
    if name then
        style = S.Get(name)
        if not style then return nil, ("There is no style called \"%s\"."):format(tostring(name)) end
        if S.PRESETS[tostring(name):lower()] then
            style.name = (name:sub(1, 1):upper() .. name:sub(2)) .. " copy"
        end
    else
        style = S.Capture(NS.SpecKey())
        if not style then return nil, "This spec's setup couldn't be read." end
        style.name = style.name or "My style"
    end
    local clean = CleanStyle(style)
    if not clean then return nil, "The style couldn't be prepared." end
    return { addon = ADDON_TAG, v = STYLE_V, kind = "style", style = clean }
end

function P.Encode(payload)
    local U = C_EncodingUtil
    local method = Enum.CompressionMethod and Enum.CompressionMethod.Deflate
    local ok, text = pcall(function()
        return U.EncodeBase64(U.CompressString(U.SerializeCBOR(payload), method))
    end)
    if not ok then return nil, tostring(text) end
    return P.PREFIX .. text
end

-- the payload, or nil and why
function P.Decode(text)
    text = (text or ""):gsub("%s", "")
    if text == "" then return nil, "empty" end
    -- (T-632) the prefix written now, or the one of strings made before the rename
    local prefix = text:sub(1, #P.PREFIX) == P.PREFIX and P.PREFIX
        or text:sub(1, #P.OLD_PREFIX) == P.OLD_PREFIX and P.OLD_PREFIX or nil
    if not prefix then return nil, "This isn't a NairodCDM export string." end
    local U = C_EncodingUtil
    local method = Enum.CompressionMethod and Enum.CompressionMethod.Deflate
    local ok, t = pcall(function()
        return U.DeserializeCBOR(U.DecompressString(U.DecodeBase64(text:sub(#prefix + 1)), method))
    end)
    if not ok or type(t) ~= "table" then return nil, "The string is damaged or incomplete: copy it again, all of it." end
    if not ADDON_TAGS[t.addon] or type(t.v) ~= "number" or t.v > VERSION then
        return nil, "It was made by a newer version of NairodCDM: update the addon."
    end
    -- (T-632) a string made before the rename may hold "MAB <x>" media and "MyAuraBars<x>" frame names: the same
    -- rename as the saved data's version 13 step (Core.lua NS.RenameOldNames; plain decoded strings only)
    NS.RenameOldNames(t)
    if t.kind == "style" then
        -- (version 3 and up only; no class: a style works on every class)
        if t.v < 3 then return nil, "Unknown kind of export." end
        local clean = CleanStyle(t.style)
        if not clean then
            return nil, "The string holds a style that can't be used: it is damaged, or not a style. Copy it again, all of it."
        end
        return { addon = ADDON_TAG, v = t.v, kind = "style", style = clean }
    end
    if t.kind == "profile" then
        if type(t.data) ~= "table" then return nil, "The string is damaged." end
        return t
    end
    if t.kind ~= "spec" and t.kind ~= "class" then return nil, "Unknown kind of export." end
    if t.class ~= ClassID() then
        return nil, ("It's for another class (%s): log in with one to import it, or ask for a whole-profile export."):format(ClassName(t.class))
    end
    return t
end

-- counts for the summary: specs, groups, auras
local function Count(t)
    if t.kind == "spec" then return 1, #(t.groups or {}), #(t.bars or {}) end
    if t.kind == "class" then
        local g, b = 0, #(t.shared or {})
        for _, s in ipairs(t.specs or {}) do
            g = g + #(s.groups or {})
            for _, x in ipairs(s.bars or {}) do if not x.ref then b = b + 1 end end
        end
        return #(t.specs or {}), g, b
    end
    local d = t.data
    local specs, groups, bars = 0, 0, 0
    for _ in pairs(d.groups or {}) do groups = groups + 1 end
    for _, s in pairs(d.specs or {}) do
        specs = specs + 1
        for _, x in ipairs(s.bars or {}) do if not x.ref then bars = bars + 1 end end
    end
    for _, c in pairs(d.classes or {}) do bars = bars + #(c.bars or {}) end
    return specs, groups, bars
end

function P.HasLooks(t) return t.kind == "profile" or type(t.looks) == "table" end

-- { title, detail } describing an export
function P.Summary(t)
    if t.kind == "style" then
        local icons, bars = 0, 0
        for _, slot in ipairs(t.style.slots or {}) do
            if slot.display == "icons" then icons = icons + 1 else bars = bars + 1 end
        end
        return ("A style: %s"):format(t.style.name or "unnamed"),
            ("%d icon group%s  ·  %d bar group%s  ·  no spells: works on every class"):format(
                icons, icons == 1 and "" or "s", bars, bars == 1 and "" or "s")
    end
    local specs, groups, bars = Count(t)
    local title
    if t.kind == "spec" then
        title = ("One spec: %s %s"):format(t.specName or "?", ClassName(t.class))
    elseif t.kind == "class" then
        title = ("Every %s spec"):format(ClassName(t.class))
    else
        title = ("A whole profile%s"):format(t.name and (" (\"" .. t.name .. "\")") or "")
    end
    local bits = {}
    if t.kind ~= "spec" then bits[#bits + 1] = ("%d spec%s"):format(specs, specs == 1 and "" or "s") end
    bits[#bits + 1] = ("%d group%s"):format(groups, groups == 1 and "" or "s")
    bits[#bits + 1] = ("%d aura%s"):format(bars, bars == 1 and "" or "s")
    if P.HasLooks(t) then bits[#bits + 1] = "shared looks" end
    return title, table.concat(bits, "  ·  ")
end

-- a name for a new profile made from an import, not taken yet
function P.SuggestName(t)
    if t.kind == "style" then
        -- the style's own name (it replaces a saved style of that name only after a question);
        -- a preset's name and "none" can't be saved
        local n = t.style.name or "Imported style"
        local low = n:lower()
        if low == "none" or (NS.Styles and NS.Styles.PRESETS and NS.Styles.PRESETS[low]) then n = n .. " copy" end
        return n:sub(1, 40)
    end
    local base
    if t.kind == "profile" then base = t.name or "Imported"
    elseif t.kind == "spec" then base = (t.specName or "Spec") .. " import"
    else base = ClassName(t.class) .. " import" end
    if not NS.ProfileExists(base) then return base end
    for i = 2, 99 do
        local n = base .. " " .. i
        if not NS.ProfileExists(n) then return n end
    end
    return base .. " " .. time()
end

----------------------------------------------------------------------------
-- Import
----------------------------------------------------------------------------

-- One spec's groups and bars into spec `tag`. sharedUIDs: shared bar position
-- in the export -> uid here (class imports).
local function ApplySpec(tag, data, mode, sharedUIDs)
    local spec = NS.SpecData(tag)
    if mode == "replace" then
        for _, gid in ipairs(spec.groupOrder) do NS.db.groups[gid] = nil end
        wipe(spec.groupOrder)
        wipe(spec.bars)
    end
    local map = {}
    for i, g in ipairs(data.groups or {}) do
        local gid = NS.NewGroupRecord(g.name or ("Group " .. i), g.pos, g.style)
        local made = NS.db.groups[gid]
        if made then
            made.disabled = g.disabled
            made.match = g.match and NS.CopyTable(g.match) or nil
            made.selfDebuffs = type(g.selfDebuffs) == "table" and NS.CopyTable(g.selfDebuffs) or nil
        end
        spec.groupOrder[#spec.groupOrder + 1] = gid
        map[i] = gid
    end
    -- (no group in the spec: those auras get a new group when listed, NS.GroupOf)
    local first = NS.FirstGroup(tag)
    local added = 0
    for _, b in ipairs(data.bars or {}) do
        if b.ref then
            local uid = sharedUIDs and sharedUIDs[b.ref]
            if uid then
                spec.bars[#spec.bars + 1] = { ref = uid, group = map[b.group] or first }
                added = added + 1
            end
        else
            local c = NS.CopyTable(b)
            c.uid, c.ref = nil, nil
            c.group = map[b.group] or first
            NS.FixSummonBar(c)
            if mode == "replace" or not NS.HasBar(c, tag) then
                spec.bars[#spec.bars + 1] = c
                added = added + 1
            end
        end
    end
    return added
end

-- a spec or class export into the active profile; mode: "replace" | "add"
local function ApplyInto(t, mode, tag)
    local n = 0
    if t.kind == "spec" then
        n = ApplySpec(tag, t, mode)
    else
        local classTag = ClassID() * 10 + 1
        local shared = NS.ClassData(classTag).bars
        if mode == "replace" then wipe(shared) end
        local uids = {}
        for i, b in ipairs(t.shared or {}) do
            local c = NS.CopyTable(b)
            c.uid = NS.NewUID()
            NS.FixSummonBar(c)
            shared[#shared + 1] = c
            uids[i] = c.uid
        end
        for _, s in ipairs(t.specs or {}) do
            n = n + ApplySpec(tostring(ClassID() * 10 + s.spec), s, mode, uids)
        end
    end
    return n
end

local function TakeLooks(looks)
    for _, k in ipairs(LOOK_KEYS) do
        if type(looks[k]) == "table" then NS.db[k] = NS.CopyTable(looks[k]) end
    end
    -- T-153: the text layout may have moved the icon stack count above or off the icons: the
    -- room for it changes, so the stack is laid out again (once, in a fight after it)
    if type(looks.textLayout) == "table" and NS.Layouts and NS.Layouts.QueueStackChange then
        local ok, err = pcall(NS.Layouts.QueueStackChange)
        if not ok then NS.Error("profiles", err) end
    end
end

-- opts: target "new" | "add" | "replace"; name (new profile); tag (the spec a
-- one-spec export goes into); looks (take its shared looks).
-- Returns true, what happened; or false, why not.
function P.Import(t, opts)
    if InCombatLockdown() then return false, "Not in combat." end
    if t.kind == "style" then
        -- a style never touches the profile: it is kept as a saved style, and may become the default
        -- for new groups (opts.name, opts.default)
        local S = NS.Styles
        if not S then return false, "Styles aren't available." end
        local name = opts.name and opts.name:match("^%s*(.-)%s*$") or ""
        local ok, why = S.Save(name, t.style)
        if not ok then return false, ("Not saved: %s."):format(tostring(why)) end
        if opts.default then S.SetDefault(name) end
        return true, ("Style \"%s\" saved%s."):format(name, opts.default and " and used for new groups" or "")
    end
    local target = opts.target
    -- (T-543) a whole profile is read into its plain form first (packed spec lists unpacked): one that can't be read
    -- is refused before anything is made or changed
    if t.kind == "profile" and target ~= "add" then
        local plain, why = NS.PlainProfileCopy(t.data)
        if not plain then return false, why end
    end
    if target == "new" then
        local name = opts.name and opts.name:match("^%s*(.-)%s*$") or ""
        if name == "" then return false, "Give the new profile a name." end
        if NS.ProfileExists(name) then return false, ("A profile named \"%s\" already exists."):format(name) end
        if not NS.NewProfile(name) then return false, "The profile couldn't be made." end
    end
    if t.kind == "profile" then
        if target == "add" then return false, "A whole profile can go into a new profile or replace this one." end
        local ok, why = NS.ReplaceProfile(t.data)
        if not ok then return false, why or "The profile couldn't be replaced." end
        return true, ("Profile \"%s\" now holds the imported profile."):format(NS.ProfileName())
    end
    local mode = (target == "add") and "add" or "replace"
    local n = ApplyInto(t, mode, opts.tag)
    if opts.looks and type(t.looks) == "table" then TakeLooks(t.looks) end
    NS.Display.Rebuild()
    NS.Fire("profileChanged")
    return true, ("%d aura%s imported into \"%s\"."):format(n, n == 1 and "" or "s", NS.ProfileName())
end
