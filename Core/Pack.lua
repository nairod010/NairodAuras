-- Pack (T-535, design T-528 rev. 3 §2.2-§2.3, §4.1): our own serializer for plain saved data, so the save can keep
-- the bar lists of specs not played (and, from step 3, profiles not used) as one string instead of live tables.
-- Owner: Responsive Rita (Core). Load: core, after Core/Data.lua.
-- Must not: pack a secret, function, userdata or cyclic table (refused: nil, why), make frames, call protected API, write a global.
-- Core, not a LoD part: the logout sweep (step 3) packs, and the load unpacks.
--
--   NS.Pack(value)         -> string | nil, why      value: a plain table (or string / number / boolean)
--   NS.Unpack(s)           -> value  | nil, why      never a partial table: any fault gives nil, why
--   NS.PackVerified(t)     -> string | nil, why      Pack, Unpack, deep-equal: the string is only handed out when
--                                                    it gives back exactly t (the caller drops t only then)
--   NS.PackEqual(a, b)     -> true | false, path     the raw deep compare PackVerified uses
--   NS.PackRetag(s)        -> string, changed        (T-656) a string with an older tag ("<CAPS>P1:") gets "NCDMP1:";
--                                                    the checksum covers the body only, so it still reads the same
--
-- Format v1:  "NCDMP1:" <body length> ":" <adler32 of the body> ":" <body>, the body being one value:
--   T<na>;  ...  }    a table: na array items (1..na), then key/value pairs until "}"
--   S<len>:<bytes>    a new string (binary safe; it also takes the next dictionary index)
--   R<idx>;           a string seen before in this string (dictionary back-reference)
--   I<int>;           an integer with |n| < 2^31 (Lua 5.1's %d goes through a C long: 32-bit on Windows)
--   N<%.17g>;         any other finite number (exact round trip)
--   t / f             true / false
-- Pairs are written keys sorted (numbers ascending, then strings): one table always gives the one string.
-- Refused (nil, why; the caller keeps the table live, nothing is lost): functions, userdata, threads, NaN / inf,
-- a key that is not a string or a number, a table met twice, deeper than 40, and any secret value (key or value:
-- issecretvalue is asked before the value is compared, indexed or written). Metatables are not packed (raw reads).
-- Plain Lua only: no frame, no protected call, no global written. Safe in combat (a one-off cost; see T-528 §5).

local ADDON, NS = ...
if NS.LoadMark then NS.LoadMark("loaded: Data.lua") end    -- (T-505) per-file load mark

local type, next, rawget, pcall, tonumber, error = type, next, rawget, pcall, tonumber, error
local floor, huge = math.floor, math.huge
local fmt, byte, sub, find, match = string.format, string.byte, string.sub, string.find, string.match
local concat, sort = table.concat, table.sort
local issecret = issecretvalue or function() return false end

local PREFIX = "NCDMP1:"                -- (T-656; the version 14 step retags older strings: NS.PackRetag)
local MAX_DEPTH = 40
local INT_LIMIT = 2147483648          -- 2^31: the I token only below it (a C long on Windows)

-- Adler-32 of s (plain arithmetic: no bit library), 8 bytes per step into locals, so no garbage
local function Sum(s)
    local a, b = 1, 0
    local len = #s
    local i = 1
    while i + 7 <= len do
        local c1, c2, c3, c4, c5, c6, c7, c8 = byte(s, i, i + 7)
        a = a + c1; b = b + a; a = a + c2; b = b + a; a = a + c3; b = b + a; a = a + c4; b = b + a
        a = a + c5; b = b + a; a = a + c6; b = b + a; a = a + c7; b = b + a; a = a + c8; b = b + a
        a, b = a % 65521, b % 65521
        i = i + 8
    end
    while i <= len do
        a = a + byte(s, i); b = b + a
        i = i + 1
    end
    return (b % 65521) * 65536 + (a % 65521)
end

-- numbers before strings, each in its own order (keys are already known plain: never a secret here)
local function KeyLess(x, y)
    local tx, ty = type(x), type(y)
    if tx ~= ty then return tx == "number" end
    return x < y
end

function NS.Pack(value)
    local out, n = {}, 0
    local dict, nd = {}, 0
    local seen, depth = {}, 0
    local Val
    local function Str(s)
        local i = dict[s]
        if i then
            n = n + 1; out[n] = "R" .. i .. ";"
            return
        end
        nd = nd + 1; dict[s] = nd
        n = n + 1; out[n] = "S" .. #s .. ":"
        n = n + 1; out[n] = s
    end
    function Val(v)
        if issecret(v) then error("a secret value", 0) end
        local tv = type(v)
        if tv == "string" then
            Str(v)
        elseif tv == "number" then
            if v ~= v or v == huge or v == -huge then error("a number that is not finite", 0) end
            n = n + 1
            if v == floor(v) and v > -INT_LIMIT and v < INT_LIMIT then out[n] = fmt("I%d;", v)
            else out[n] = fmt("N%.17g;", v) end
        elseif tv == "boolean" then
            n = n + 1; out[n] = v and "t" or "f"
        elseif tv == "table" then
            if seen[v] then error("a table used twice", 0) end
            depth = depth + 1
            if depth > MAX_DEPTH then error("nested deeper than " .. MAX_DEPTH, 0) end
            seen[v] = true
            local na = 0
            while rawget(v, na + 1) ~= nil do na = na + 1 end
            n = n + 1; out[n] = "T" .. na .. ";"
            for i = 1, na do Val(rawget(v, i)) end
            local keys, nk = {}, 0
            for k in next, v do
                if issecret(k) then error("a secret key", 0) end     -- asked before any compare of k
                local tk = type(k)
                if tk == "number" then
                    if k ~= k then error("a NaN key", 0) end
                    if not (k >= 1 and k <= na and k == floor(k)) then nk = nk + 1; keys[nk] = k end
                elseif tk == "string" then
                    nk = nk + 1; keys[nk] = k
                else
                    error("a key of type " .. tk, 0)
                end
            end
            sort(keys, KeyLess)
            for i = 1, nk do
                local k = keys[i]
                Val(k)
                Val(rawget(v, k))
            end
            n = n + 1; out[n] = "}"
            depth = depth - 1
        else
            error("a value of type " .. tv, 0)
        end
    end
    local ok, err = pcall(Val, value)
    if not ok then return nil, tostring(err) end
    local body = concat(out)
    return PREFIX .. #body .. ":" .. Sum(body) .. ":" .. body
end

-- (T-656) the tag of a string packed before T-656 (format v1 under the old name) swapped for PREFIX: matched by
-- shape ("<capitals>P1:" at the start), so no old name is spelled here. Anything else comes back as it is.
function NS.PackRetag(s)
    if type(s) ~= "string" or sub(s, 1, #PREFIX) == PREFIX then return s, false end
    local tag = match(s, "^(%u+P1):")
    if not tag then return s, false end
    return PREFIX .. sub(s, #tag + 2), true
end

function NS.Unpack(whole)
    if type(whole) ~= "string" or sub(whole, 1, #PREFIX) ~= PREFIX then return nil, "not a packed string" end
    local blen, sum, start = match(whole, "^(%d+):(%d+):()", #PREFIX + 1)
    if not blen then return nil, "no header" end
    local s = sub(whole, start)
    local len = #s
    if len ~= tonumber(blen) then return nil, "cut short or too long" end
    if Sum(s) ~= tonumber(sum) then return nil, "checksum differs" end
    local pos = 1
    local dict, nd = {}, 0
    local depth = 0
    local function Num()
        local e = find(s, ";", pos, true)
        if not e then error("cut short", 0) end
        local v = tonumber(sub(s, pos, e - 1))
        if not v or v ~= v or v == huge or v == -huge then error("a bad number", 0) end
        pos = e + 1
        return v
    end
    local Val
    function Val()
        if pos > len then error("cut short", 0) end
        local c = sub(s, pos, pos)
        pos = pos + 1
        if c == "S" then
            local e = find(s, ":", pos, true)
            if not e then error("cut short", 0) end
            local l = tonumber(sub(s, pos, e - 1))
            if not l or l < 0 or l ~= floor(l) or e + l > len then error("a bad string", 0) end
            local v = sub(s, e + 1, e + l)
            pos = e + l + 1
            nd = nd + 1; dict[nd] = v
            return v
        elseif c == "R" then
            local v = dict[Num()]
            if v == nil then error("a bad string reference", 0) end
            return v
        elseif c == "I" or c == "N" then
            return Num()
        elseif c == "t" then
            return true
        elseif c == "f" then
            return false
        elseif c == "T" then
            depth = depth + 1
            if depth > MAX_DEPTH then error("nested too deep", 0) end
            local na = Num()
            if na < 0 or na ~= floor(na) or na > len then error("a bad array size", 0) end
            local t = {}
            for i = 1, na do t[i] = Val() end
            while true do
                if pos > len then error("cut short", 0) end
                if sub(s, pos, pos) == "}" then
                    pos = pos + 1
                    break
                end
                local k = Val()
                if type(k) ~= "string" and type(k) ~= "number" then error("a bad key", 0) end
                t[k] = Val()
            end
            depth = depth - 1
            return t
        end
        error("a bad tag", 0)
    end
    local ok, v = pcall(Val)
    if not ok then return nil, tostring(v) end
    if pos ~= len + 1 then return nil, "data after the end" end
    return v
end

-- raw deep compare (no metatables): what Pack wrote against what Unpack gave back
local function Equal(a, b, depth)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    if depth > MAX_DEPTH then return false end
    for k, v in next, a do
        if not Equal(v, rawget(b, k), depth + 1) then return false, k end
    end
    for k in next, b do
        if rawget(a, k) == nil then return false, k end
    end
    return true
end

function NS.PackEqual(a, b)
    return Equal(a, b, 0)
end

function NS.PackVerified(t)
    if type(t) ~= "table" then return nil, "not a table" end
    local s, why = NS.Pack(t)
    if not s then return nil, why end
    local u, uwhy = NS.Unpack(s)
    if u == nil then return nil, "the string did not read back: " .. tostring(uwhy) end
    -- (Pack refused every secret value, so the compare below only meets plain values)
    if not Equal(t, u, 0) then return nil, "the string did not read back the same" end
    return s
end
