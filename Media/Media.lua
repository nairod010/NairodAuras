-- Media: the fonts and bar textures the options and the bars pick from (NS.Media).
-- Owner: Stylist (Media). Load: core, after Media\Files.lua.
-- Must not: write NairodCDMDB, read auras or call protected API (it only lists files and registers them with LibSharedMedia).
-- Three sources, one list per kind:
--   the game's own files, the addon's Media folder (listed in Media\Files.lua),
--   and anything other addons register with LibSharedMedia.
-- The addon's files are registered with LibSharedMedia too, whenever it
-- turns up (it may be loaded by another addon after this one).
local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Files.lua") end    -- (T-505) per-file load mark

local M = {}
NS.Media = M

local ROOT = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"
local FOLDER = { font = "Fonts\\", statusbar = "Textures\\" }

M.BUILTIN = {
    statusbar = {
        { "Blizzard", "Interface\\TargetingFrame\\UI-StatusBar" },
        { "Flat", "Interface\\Buttons\\WHITE8X8" },
        { "Raid", "Interface\\RaidFrame\\Raid-Bar-Hp-Fill" },
        { "Skills", "Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar" },
    },
    font = {
        { "Friz Quadrata TT", "Fonts\\FRIZQT__.TTF" },
        { "Arial Narrow", "Fonts\\ARIALN.TTF" },
        { "Skurri", "Fonts\\skurri.ttf" },
        { "Morpheus", "Fonts\\MORPHEUS.TTF" },
        { "2002", "Fonts\\2002.TTF" },
        { "2002 Bold", "Fonts\\2002B.TTF" },
    },
}

-- the addon's own files, from Media\Files.lua: kind -> { { name, path } }
M.OWN = {}
for kind, list in pairs(NS.MEDIA_FILES or {}) do
    local out = {}
    for _, e in ipairs(list) do
        if type(e) == "table" and type(e[1]) == "string" and type(e[2]) == "string" then
            out[#out + 1] = { e[1], ROOT .. (FOLDER[kind] or "") .. e[2] }
        end
    end
    M.OWN[kind] = out
end

local function LSM()
    return LibStub and LibStub("LibSharedMedia-3.0", true)
end

-- hand our files to LibSharedMedia (once it exists)
local shared = false
local function Share()
    if shared then return end
    local lib = LSM()
    if not lib then return end
    shared = true
    for kind, list in pairs(M.OWN) do
        local lk = (kind == "font") and lib.MediaType.FONT or lib.MediaType.STATUSBAR
        for _, e in ipairs(list) do
            local ok, err = pcall(lib.Register, lib, lk, e[1], e[2])
            if not ok then NS.Error("media share register", err) end
        end
    end
end
Share()
local watch = CreateFrame("Frame")
watch:RegisterEvent("ADDON_LOADED")
watch:RegisterEvent("PLAYER_LOGIN")
watch:SetScript("OnEvent", function(self)
    Share()
    -- another addon may have brought its own media
    M.Changed()
end)

local function Find(list, name)
    for _, e in ipairs(list or {}) do
        if e[1] == name then return e[2] end
    end
end

----------------------------------------------------------------------------
-- Other addons' media that isn't on LibSharedMedia:
--   * catalogues other addons publish in a global table (only their file
--     paths are used: the files stay in the other addon's folder);
--   * files the user adds by path (account-wide: NS.acct.customMedia =
--     { font = { { name, path } }, statusbar = { ... } }).
-- Rebuilt lazily: when another addon loads, or the user's list changes.
----------------------------------------------------------------------------

M.PROVIDERS = {
    -- EllesmereUI keeps its bar textures in a public catalogue
    -- (its fonts are on LibSharedMedia already)
    function(kind, Add)
        local E = EllesmereUI
        if kind ~= "statusbar" or type(E) ~= "table" or type(E.BAR_TEXTURE_FILES) ~= "table" then return end
        local dir = (type(E.MEDIA_PATH) == "string" and E.MEDIA_PATH or "Interface\\AddOns\\EllesmereUI\\media\\") .. "textures\\"
        local names = type(E.BAR_TEXTURE_NAMES) == "table" and E.BAR_TEXTURE_NAMES or {}
        for key, file in pairs(E.BAR_TEXTURE_FILES) do
            if type(file) == "string" then Add(type(names[key]) == "string" and names[key] or key, dir .. file) end
        end
    end,
}

local extra, extraDirty = {}, true
local resolved = { font = {}, statusbar = {} }      -- M.Fetch's cache (below)
function M.Changed()
    extraDirty = true
    resolved.font, resolved.statusbar = {}, {}
end

local function Extra(kind)
    if extraDirty then
        extraDirty = false
        extra = {}
        for _, k in ipairs({ "font", "statusbar" }) do
            local list, seen = {}, {}
            for _, e in ipairs(M.BUILTIN[k] or {}) do seen[e[1]] = true end
            for _, e in ipairs(M.OWN[k] or {}) do seen[e[1]] = true end
            local lib = LSM()
            if lib then for _, n in ipairs(lib:List(k) or {}) do seen[n] = true end end
            local function Add(name, path, from)
                if type(name) ~= "string" or name == "" or type(path) ~= "string" then return end
                if seen[name] then
                    -- a name already taken: keep both, tell them apart by the addon
                    name = name .. " (" .. (from or M.AddonOf(path) or "other") .. ")"
                    if seen[name] then return end
                end
                seen[name] = true
                list[#list + 1] = { name, path }
            end
            local custom = NS.acct and NS.acct.customMedia and NS.acct.customMedia[k]
            for _, e in ipairs(custom or {}) do Add(e[1], e[2]) end
            for _, P in ipairs(M.PROVIDERS) do
                local ok, err = pcall(P, k, Add)
                if not ok then NS.Error("media provider", err) end
            end
            extra[k] = list
        end
    end
    return extra[kind]
end

-- the addon folder a file path points into ("EllesmereUI"), or nil
function M.AddonOf(path)
    if type(path) ~= "string" then return nil end
    return path:match("[Aa][Dd][Dd][Oo][Nn][Ss][\\/]([^\\/]+)")
end

-- where a font / texture comes from, for the picker and its search
function M.Source(kind, name)
    if Find(M.BUILTIN[kind], name) then return "Game" end
    if Find(M.OWN[kind], name) then return "NairodCDM" end
    local path = Find(Extra(kind), name)
    if not path then
        local lib = LSM()
        local hash = lib and lib.HashTable and lib:HashTable(kind)
        path = hash and hash[name]
    end
    local from = M.AddonOf(path)
    if from == ADDON then return "NairodCDM" end
    return from or (type(path) == "string" and path:lower():find("^fonts") and "Game") or "Shared"
end

-- A path typed by the user: slashes turned around, quotes dropped, and the
-- AddOns folder put in front when it starts at an addon's folder.
function M.NormalizePath(p)
    p = tostring(p or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[\"']", ""):gsub("/", "\\")
    if p == "" then return nil end
    if not p:lower():find("^interface\\") and not p:lower():find("^fonts\\") then
        p = "Interface\\AddOns\\" .. p
    end
    return p
end

-- a font file that loads (a missing file leaves no font)
local probe
function M.FontWorks(path)
    probe = probe or UIParent:CreateFontString(nil, "OVERLAY")
    return probe:SetFont(path, 12, "") and probe:GetFont() ~= nil
end

-- (T-681) A font used by NAME only (its file is not ours: Expressway is a commercial font that other addons
-- may register on LibSharedMedia). Where it is missing the named stand-in is drawn, never the plain game font.
-- (T-685) The stand-in is the bundled look-alike Saira Semi Condensed (Bold, SIL OFL).
M.FALLBACK = { ["Expressway"] = "Saira Semi Condensed" }

-- the path of `name` among our own, the built-in, other addons' and LibSharedMedia media, or nil. LibSharedMedia
-- spells names in many ways, so a name that is not valid as written is also looked for ignoring case.
local function Lookup(kind, name)
    local own = Find(M.OWN[kind], name) or Find(M.BUILTIN[kind], name) or Find(Extra(kind), name)
    if own then return own end
    local lib = LSM()
    if not lib then return nil end
    if lib:IsValid(kind, name) then return lib:Fetch(kind, name) end
    local low = name:lower()
    for _, n in ipairs(lib:List(kind) or {}) do
        if type(n) == "string" and n:lower() == low then return lib:Fetch(kind, n) end
    end
end

-- resolved paths per kind and name; cleared by M.Changed (an addon loaded, a list changed), so a font another
-- addon registers later is found. SetFont runs for every bar text and so costs one table read.
function M.Fetch(kind, name)
    local cache = resolved[kind]
    local hit = cache and type(name) == "string" and cache[name]
    if hit then return hit end
    local path = type(name) == "string" and (Lookup(kind, name) or (M.FALLBACK[name] and Lookup(kind, M.FALLBACK[name]))) or nil
    path = path or M.BUILTIN[kind][1][2]
    if cache and type(name) == "string" then cache[name] = path end
    return path
end

-- Gives a FontString a font: the bundled / LibSharedMedia font called `name`, else the game's
-- STANDARD_TEXT_FONT, else GameFontHighlightSmall's own, so it always has one before SetText
-- ("" and nil outline both mean none). Allocates nothing: it is called for every bar's texts.
function M.SetFont(fs, name, size, outline)
    if outline == "" then outline = nil end
    if fs:SetFont(M.Fetch("font", name), size, outline) then return end
    if fs:SetFont(STANDARD_TEXT_FONT, size, outline) then return end
    fs:SetFontObject("GameFontHighlightSmall")
end

-- (T-809) Alert sounds: { name, kind, value } entries. kind "kit" = a game sound kit ID (value a number: PlaySound), kind
-- "file" = a sound file path or file data ID (PlaySoundFile; LibSharedMedia's "sound" entries, which need the lib).
-- The kits are picked from Blizzard's SOUNDKIT table (Blizzard_SharedXML/SoundKitConstants.lua) for being short and
-- clearly audible over combat: RAID_WARNING 8959 (the raid warning ping), READY_CHECK 8960 (the ready check bell),
-- ALARM_CLOCK_WARNING_3 12889 (a clear alarm), UI_RAID_BOSS_WHISPER_WARNING 37666 (the boss whisper warning),
-- MAP_PING 3175 (a short ping). Nothing is played here; the options part previews through NS.Kick.PlaySound.
M.SOUNDS = {
    { "Raid warning", "kit", 8959 },
    { "Ready check", "kit", 8960 },
    { "Alarm", "kit", 12889 },
    { "Boss warning", "kit", 37666 },
    { "Map ping", "kit", 3175 },
}
function M.Sounds()
    local out = {}
    for _, e in ipairs(M.SOUNDS) do out[#out + 1] = { e[1], e[2], e[3] } end
    local lib = LSM()
    if lib then
        local taken = {}
        for _, e in ipairs(out) do taken[e[1]] = true end
        local ok, names = pcall(lib.List, lib, "sound")
        if ok and type(names) == "table" then
            for _, n in ipairs(names) do
                if type(n) == "string" and n ~= "" and not taken[n] then
                    local ok2, path = pcall(lib.Fetch, lib, "sound", n)
                    -- LibSharedMedia's values are file paths or file data IDs, never sound kit IDs: always kind "file"
                    if ok2 and (type(path) == "string" or type(path) == "number") then
                        out[#out + 1] = { n, "file", path }
                    end
                end
            end
        end
    end
    return out
end

-- sorted names: the game's and the addon's first, then other addons'
function M.List(kind)
    local out, seen = {}, {}
    local function Add(n)
        if not seen[n] then
            out[#out + 1] = n
            seen[n] = true
        end
    end
    for _, e in ipairs(M.BUILTIN[kind] or {}) do Add(e[1]) end
    for _, e in ipairs(M.OWN[kind] or {}) do Add(e[1]) end
    local lib = LSM()
    if lib then
        for _, n in ipairs(lib:List(kind) or {}) do Add(n) end
    end
    for _, e in ipairs(Extra(kind) or {}) do Add(e[1]) end
    table.sort(out)
    return out
end

-- The options window's font (a name from the font list; nil = the default).
M.UI_FONT_DEFAULT = "Fira Sans"
function M.UIFont()
    local name = NS.acct and NS.acct.uiFont or M.UI_FONT_DEFAULT
    return Find(M.OWN.font, name) or Find(M.BUILTIN.font, name) or M.Fetch("font", name)
end
