-- Profiles: export a setup as a text string, and import one.
--
-- How settings are layered:
--   account  (MyAuraBarsDB)  window scale and font, unlock settings;
--                            the named profiles; which profile each character uses
--   profile  (NS.db)         the looks every group shares (text layout, glow and
--                            pandemic looks), Blizzard bar hiding, the groups,
--                            and per class / spec:
--     class  classes[tag]    the "all specs" auras of a class
--     spec   specs[tag]      the spec's groups (in order) and its auras
--
-- An export holds one of three things:
--   spec     one spec's groups and auras ("all specs" auras written as its own)
--   class    every spec of the class, the shared auras once
--   profile  a whole profile: every class and spec in it, and its looks
-- Spec and class exports may carry the shared looks too (looks = {...}).
-- Encoding: Blizzard's own (CBOR, deflated, Base64 via C_EncodingUtil),
-- behind a "!MAB:1!" prefix. Version 2 added looks and whole profiles;
-- version 1 strings still import.
local ADDON, NS = ...

local P = {}
NS.Profiles = P

P.PREFIX = "!MAB:1!"
local VERSION = 2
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
    return { addon = "MyAuraBars", v = VERSION, kind = "spec", class = ClassID(),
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
    return { addon = "MyAuraBars", v = VERSION, kind = "class", class = ClassID(), shared = shared, specs = specs,
        looks = withLooks and Looks() or nil }
end

-- the whole active profile (every class in it)
function P.BuildProfile()
    local data = NS.CopyTable(NS.db)
    data.locked = nil
    return { addon = "MyAuraBars", v = VERSION, kind = "profile", name = NS.ProfileName(), data = data }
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
    if text:sub(1, #P.PREFIX) ~= P.PREFIX then return nil, "This isn't a NairodCDM export string." end
    local U = C_EncodingUtil
    local method = Enum.CompressionMethod and Enum.CompressionMethod.Deflate
    local ok, t = pcall(function()
        return U.DeserializeCBOR(U.DecompressString(U.DecodeBase64(text:sub(#P.PREFIX + 1)), method))
    end)
    if not ok or type(t) ~= "table" then return nil, "The string is damaged or incomplete: copy it again, all of it." end
    if t.addon ~= "MyAuraBars" or type(t.v) ~= "number" or t.v > VERSION then
        return nil, "It was made by a newer version of NairodCDM: update the addon."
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
        local gid = NS.NewGroup(g.name or ("Group " .. i), g.pos, g.style)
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
    local target = opts.target
    if target == "new" then
        local name = opts.name and opts.name:match("^%s*(.-)%s*$") or ""
        if name == "" then return false, "Give the new profile a name." end
        if NS.ProfileExists(name) then return false, ("A profile named \"%s\" already exists."):format(name) end
        if not NS.NewProfile(name) then return false, "The profile couldn't be made." end
    end
    if t.kind == "profile" then
        if target == "add" then return false, "A whole profile can go into a new profile or replace this one." end
        NS.ReplaceProfile(t.data)
        return true, ("Profile \"%s\" now holds the imported profile."):format(NS.ProfileName())
    end
    local mode = (target == "add") and "add" or "replace"
    local n = ApplyInto(t, mode, opts.tag)
    if opts.looks and type(t.looks) == "table" then TakeLooks(t.looks) end
    NS.Display.Rebuild()
    if NS.Options and NS.Options.ProfileChanged then NS.Options.ProfileChanged() end
    return true, ("%d aura%s imported into \"%s\"."):format(n, n == 1 and "" or "s", NS.ProfileName())
end

-- older versions had a window of their own; the options page replaced it
function P.Toggle() if NS.Options and NS.Options.Open then NS.Options.Open("profiles") end end
