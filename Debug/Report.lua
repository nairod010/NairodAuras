-- Report: /ncdm debug and the /ncdm perf container counts, the report printers (T-534).
-- Owner: Tracker (Debug/). Load: part Diag, after Debug\Probe.lua.
-- Must not: change any state (read only), compare, index or join a secret value, load in combat.
-- They used to sit in the core files next to the code they describe (Container, Cooldowns, Catalog, Items, Resources,
-- DoomWinds, Dominion, Bars, Core). They only read: every counter and state they print stays in the core module and is
-- handed out read-only (K.dbg, R.DebugView, DW.DebugView, D.DebugView, the public fields of the modules). This file is
-- the second file of the diagnostics part (the .toc's #@module Diag, after Debug/Probe.lua, whose proxy gives NS the
-- core's table), so it loads on demand, out of combat only (Core.lua NS.EnsureDiag). In a one-folder load it runs
-- inside the core.
-- Secret values: every printer keeps the issecretvalue test it had; a secret prints as a word, nothing is compared,
-- indexed or joined.
local ADDON, NS = ...

local issecret = issecretvalue or function() return false end

local P = NS.ProbeTool
if type(P) ~= "table" then return end           -- Probe.lua did not load: nothing to add to

local Rep = {}
P.Report = Rep

----------------------------------------------------------------------------
-- Containers (Sources/Container/*.lua): the /ncdm debug lines, the /ncdm perf counts
----------------------------------------------------------------------------

local function ContainerRows(K)
    local out, ids = {}, {}
    for gid in pairs(K.rowInfo) do ids[#ids + 1] = gid end
    table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
    for _, gid in ipairs(ids) do
        local frames, btn, susp = 0, 0, 0
        local fr = K.rowFrames[gid]
        if fr and K.rows[gid] then
            for _, cl in pairs(fr.clone) do
                frames = frames + cl.made * 10
                btn, susp = btn + (cl.nBtn or 0), susp + (cl.nSusp or 0)
            end
        end
        out[#out + 1] = "  icon row " .. K.rowInfo[gid] .. (frames > 0 and (", " .. frames .. " measuring frames, clone buttons suspended " .. susp .. " of " .. btn) or "")
    end
    return out
end

-- /ncdm debug lines
local function ContainerDescribe()
    local K = NS.Containers
    local dbg = K.dbg
    local GroupName, EachBox, Key = dbg.GroupName, dbg.EachBox, dbg.Key
    local out = { ("aura container: %s%s"):format(tostring(K.ok), K.why and (" (" .. K.why .. ")") or "") }
    out[#out + 1] = ("  name pass: scheduled=%s, ran=%d, retries=%d, late=%s"):format(
        tostring(K.relayoutScheduled == true), K.relayoutRan or 0, K.relayoutRetries or 0, tostring(K.relayoutLate == true))
    -- (T-494) buttons whose last style did not finish (p.sig nil; our own flag, plain) and what waits for a restyle: a
    -- button listed here after combat is one the template still draws at its own size
    local nBtn, nUnstyled = 0, 0
    for _, p in pairs(K.parts) do
        if p.cfg ~= nil or p.key ~= nil then
            nBtn = nBtn + 1
            if not p.overlay and p.sig == nil then nUnstyled = nUnstyled + 1 end
        end
    end
    out[#out + 1] = ("  restyle: buttons %d, last style unfinished %d (buttons of a sleeping group count too), pending=%s, overlays pending=%s, in combat=%s"):format(
        nBtn, nUnstyled, tostring(K.pending ~= false and K.pending ~= nil), tostring(K.ovlStyle == true), tostring(InCombatLockdown()))
    for _, line in ipairs(ContainerRows(K)) do out[#out + 1] = line end
    -- "Debuffs on me": the kinds each group asks for, and which chosen debuffs the game shows in combat
    for gid in pairs(NS.db and NS.db.groups or {}) do
        local t = K.GetSelfDebuffs(gid)
        if t then
            out[#out + 1] = ("  debuffs on me by kind, %s: boss %s, dispellable %s, mine %s, up to %d"):format(
                GroupName(gid), tostring(t.boss), tostring(t.dispel), tostring(t.mine), t.max)
        end
    end
    for _, cfg in ipairs(NS.BarList and NS.BarList() or {}) do
        if cfg.source == "selfdebuff" then
            local ids = cfg.spellIDs or { cfg.spellID }
            local parts = {}
            for _, id in ipairs(ids) do
                local v = NS.Auras and NS.Auras.VisibleInCombat(id)
                parts[#parts + 1] = tostring(id) .. (v == true and " in combat" or (v == false and " out of combat only" or " ?"))
            end
            out[#out + 1] = ("  debuff on me %s: %s"):format(tostring(cfg.name), table.concat(parts, ", "))
        end
    end
    -- buff colours of the resource bars: one tint slot per entry, and whether its bars exist yet
    do
        local per = {}
        for _, e in ipairs(K.tints or {}) do
            local t = per[e.key] or { n = 0, ok = 0 }
            per[e.key] = t
            t.n = t.n + 1
            if e.tint then t.ok = t.ok + 1 end
        end
        for key, t in pairs(per) do
            out[#out + 1] = ("  buff colours, %s bar: %d tint slot(s), %d configured"):format(tostring(key), t.n, t.ok)
        end
    end
    -- gold swipe icons: which unit's aura lights them, whether the base icon stays grey, who made it
    for _, cfg in ipairs(NS.BarList and NS.BarList() or {}) do
        local bs = cfg.buffSwipe
        if type(bs) == "table" then
            local ids = type(bs.ids) == "table" and table.concat(bs.ids, ",") or "?"
            out[#out + 1] = ("  gold swipe %s: unit %s, grey base %s, %s, ids %s"):format(tostring(cfg.name),
                tostring(bs.unit or "player"), tostring(bs.grey == true), bs.auto and "made by import" or "set by hand", ids)
        end
    end
    for _, box in ipairs(EachBox()) do
        local shown = 0
        local live, idle = {}, {}      -- name lines of bars showing now / of the rest
        local function Plain(v)
            if issecretvalue and issecretvalue(v) then return "secret" end
            return tostring(v)
        end
        for i = 1, math.min(box.used, box.made) do      -- (T-493) only groups that are added
            local key = Key(box, i)      -- (T-648) K.dbg.Key is BoxKey: the box's creation group id
            -- the game picks which of a group's buttons carries the aura: look at
            -- the one showing, else at the first
            local pick, pickShown
            for n = 1, box.frame:GetAuraGroupFrameCount(key) do
                local b = box.frame:GetAuraGroupFrame(key, n)
                -- a button's shown state is secret in combat
                local okS, on = pcall(function() return b and b:IsShown() end)
                local isOn = okS and not (issecretvalue and issecretvalue(on)) and on == true
                if isOn then shown = shown + 1 end
                if b and K.parts[b] and (isOn and not pickShown or not pick) then
                    pick, pickShown = b, isOn
                end
            end
            local p = pick and K.parts[pick]
            if p then
                -- name state of that button: our text is a plain saved setting, so
                -- it may be compared once it is known not to be secret
                local okN, text, nShown, nVisible, nAlpha, strW, boxW, font = pcall(function()
                    local t = p.name:GetText()
                    local state = "ok"
                    if issecretvalue and issecretvalue(t) then
                        state = "secret"
                    elseif t == nil or t == "" then
                        state = "empty"
                    elseif p.ownName and t ~= p.ownName then
                        state = "other"
                    end
                    return state, p.name:IsShown(), p.name:IsVisible(), p.name:GetAlpha(),
                        p.name:GetStringWidth(), p.name:GetWidth(), (p.name:GetFont())
                end)
                local line = ("    name %s: %s, own=%s, bound=%s, text=%s, shown=%s, visible=%s, alpha=%s, strW=%s, w=%s, font=%s"):format(
                    key, tostring(p.cfg and p.cfg.name or "?"), tostring(p.ownName ~= nil), tostring(p.nameBound == true),
                    okN and text or "?", okN and Plain(nShown) or "?", okN and Plain(nVisible) or "?",
                    okN and Plain(nAlpha) or "?", okN and Plain(strW) or "?", okN and Plain(boxW) or "?",
                    okN and Plain(font) or "?")
                local list = pickShown and live or idle
                list[#list + 1] = line
            end
        end
        local g = NS.Group(box.gid)
        out[#out + 1] = ("  %s / %s: %d bars configured, %d showing now"):format(g and g.name or "(deleted)",
            box.unit, box.used, shown)
        -- bars showing first; the rest only when none shows (and a few at most)
        local list = #live > 0 and live or idle
        for i = 1, math.min(#list, 6) do out[#out + 1] = list[i] end
    end
    return out
end

-- A registered container: shown (its parent too), whatever its alpha. Our own frame's plain boolean.
local function Registered(f)
    if not f then return false end
    local v = f:IsVisible()
    return not NS.Containers.IsSecret(v) and v == true
end

local perfCounts = {}      -- one table, refilled on each call

-- How many containers the template code runs on, from our own bookkeeping. Plain numbers only.
--   cp / gp   player containers that have at least one enabled group or slot and are registered
--             (shown, alpha 0 counts), and their enabled groups plus slots; ct / gt the same for the
--             target. They cover the bar containers (groups), the overlay container (slots) and the
--             swap-gate containers (their slot).
--   clones    registered measuring containers of a centred shared row; cloneGroups their groups
--   ovl       enabled overlay slots; gates: swap-gate containers with a bar; buttons: our styled buttons
function P.PerfCounts()
    local K = NS.Containers
    local c = perfCounts
    c.cp, c.gp, c.ct, c.gt = 0, 0, 0, 0
    c.clones, c.cloneGroups, c.ovl, c.gates, c.buttons = 0, 0, 0, 0, 0
    local function Add(unit, n)
        if n <= 0 then return end
        if unit == "player" then c.cp, c.gp = c.cp + 1, c.gp + n
        elseif unit == "target" then c.ct, c.gt = c.ct + 1, c.gt + n end
    end
    for _, units in pairs(K.boxes) do
        for unit, box in pairs(units) do
            if box.used > 0 and Registered(box.frame) then Add(unit, box.used) end
        end
    end
    for _, fr in pairs(K.rowFrames) do
        for _, cl in pairs(fr.clone) do
            if cl.used > 0 and Registered(cl.frame) then
                c.clones, c.cloneGroups = c.clones + 1, c.cloneGroups + cl.used
            end
        end
    end
    for unit, box in pairs(K.ovl) do
        local n = 0
        for _, list in pairs(box.entries) do n = n + #list end
        c.ovl = c.ovl + n
        if Registered(box.frame) then Add(unit, n) end
    end
    for unit, list in pairs(K.gates) do
        for _, box in ipairs(list) do
            local n = box.bar and #box.entries.glow or 0
            if n > 0 and Registered(box.frame) then
                c.gates = c.gates + 1
                Add(unit, n)
            end
        end
    end
    for _ in pairs(K.parts) do c.buttons = c.buttons + 1 end
    return c
end

-- For a test run only: hides every container frame we made (bar containers, measuring containers,
-- the overlay containers, the swap-gate containers). Hide unregisters their events, so the
-- template code stops running on them. One way: /reload brings them back. Container-fed bars and
-- overlays stop updating. Not in combat (no Show / Hide there): returns false and does nothing.
-- K.perfOff keeps our own code from placing, refreshing or showing them again.
function P.PerfDisable()
    local K = NS.Containers
    if InCombatLockdown() then return false end
    K.perfOff = true
    for _, units in pairs(K.boxes) do
        for _, box in pairs(units) do pcall(box.frame.Hide, box.frame) end
    end
    for _, fr in pairs(K.rowFrames) do
        for _, cl in pairs(fr.clone) do pcall(cl.frame.Hide, cl.frame) end
    end
    for _, box in pairs(K.ovl) do pcall(box.frame.Hide, box.frame) end
    for _, list in pairs(K.gates) do
        for _, box in ipairs(list) do pcall(box.frame.Hide, box.frame) end
    end
    return true
end

----------------------------------------------------------------------------
-- Cooldowns (Sources/Cooldowns.lua) and the Cooldown Manager entry flags (Sources/Catalog.lua)
----------------------------------------------------------------------------

-- /ncdm debug: one plain line that tells apart how the game swaps the icon (an
-- override spell the game reports by default / only when known, or only the
-- icon changing). Secret values print as "secret", nothing is compared.
local function Plain(v)
    if issecret(v) then return "secret" end
    return tostring(v)
end
local function Field(t, key)
    if t == nil then return "nil" end
    if issecret(t) then return "secret" end
    if type(t) ~= "table" then return "?" end
    return Plain(t[key])
end
local function Probe(fn, ...)
    local ok, v = pcall(fn, ...)
    if not ok then return "err" end
    return Plain(v)
end
local function DescribeSwap(bar)
    local C = NS.Cooldowns
    local ok, text = pcall(function()
        local S = C_Spell
        local base = C.SpellOf(bar.cfg)
        if not base then return "swap: no spell" end
        local parts = { "swap " .. Plain(base) }
        local ov = S.GetOverrideSpell and Probe(S.GetOverrideSpell, base) or "?"
        local ovAll = S.GetOverrideSpell and Probe(S.GetOverrideSpell, base, 0, false) or "?"
        parts[#parts + 1] = "override=" .. ov .. " (onlyKnown=false: " .. ovAll .. ")"
        local function Cd(label, id)
            local okC, info = pcall(S.GetSpellCooldown, id)
            if not okC then info = nil end
            parts[#parts + 1] = ("%s isActive=%s isOnGCD=%s"):format(label, Field(info, "isActive"), Field(info, "isOnGCD"))
        end
        Cd("base", base)
        local o = S.GetOverrideSpell and select(2, pcall(S.GetOverrideSpell, base))
        if type(o) == "number" and not issecret(o) and o ~= base then Cd("override", o) end
        local okT, icon, orig, cond = pcall(S.GetSpellTexture, base)
        if okT then
            parts[#parts + 1] = ("texture=%s original=%s conditional=%s"):format(Plain(icon), Plain(orig), Plain(cond))
        else
            parts[#parts + 1] = "texture=err"
        end
        parts[#parts + 1] = "iconSpell=" .. Plain(C.IconSpell(bar.cfg)) .. " (remembered " .. Plain(C.iconSpell[bar.cfg]) .. ")"
        parts[#parts + 1] = "swapped=" .. Plain(bar.swapped)
        parts[#parts + 1] = "replaced=" .. Plain(bar.replaced)
        parts[#parts + 1] = "gate=" .. (NS.Containers and NS.Containers.DescribeGate and NS.Containers.DescribeGate(bar) or "none")
        return table.concat(parts, ", ")
    end)
    return ok and text or ("swap: error " .. tostring(text))
end

-- /ncdm debug: the plain flags the game gives a Cooldown Manager entry, so we can
-- see whether hasAura can be trusted. Out of combat only; secret values print
-- as "secret"; nothing is compared.
local function DescribeFlags(cooldownID)
    local C = NS.Catalog
    local CV = C_CooldownViewer
    if InCombatLockdown() or not (CV and CV.GetCooldownViewerCooldownInfo) then return nil end
    local ok, info = pcall(CV.GetCooldownViewerCooldownInfo, cooldownID)
    if not ok or type(info) ~= "table" or not C.Readable(info) then return nil end
    local function PlainV(v)
        if not C.Readable(v) then return "secret" end
        return tostring(v)
    end
    local linked = info.linkedSpellIDs
    local n = (type(linked) == "table" and C.Readable(linked)) and #linked or "?"
    local spell = info.spellID
    if not (C.Readable(spell) and type(spell) == "number" and spell > 0) then spell = nil end
    return ("hasAura=%s selfAura=%s linked=%s harmful=%s summon=%s"):format(PlainV(info.hasAura), PlainV(info.selfAura),
        tostring(n), spell and tostring(C.IsHarmful(spell)) or "?", spell and tostring(C.IsSummon(spell)) or "?")
end

-- (T-447) /ncdm debug: which answers about a running cooldown are plain in combat. Run only when the
-- command is typed (nothing per frame or per event). For up to 6 running cooldown bars (all bars if
-- none runs) one line each: the cooldown table's isActive / isOnGCD / startTime / duration, the
-- duration object's IsZero / HasSecretValues / GetRemainingDuration, and whether GetSpellCharges
-- answers nil, a table or a secret. The duration object is asked as Check asks it:
-- C_Spell.GetSpellCooldownDuration(id, true) (the second argument is the one the feed has always
-- passed; its meaning is not in the annotations, so the probe keeps it identical).
-- A value is shown only when issecret says it is plain; a secret prints as the word "secret".
local function Show(v)
    if issecret(v) then return "secret" end
    return tostring(v)
end

local function Probe1(fn, ...)
    local ok, a = pcall(fn, ...)
    if not ok then return "error" end
    return Show(a)
end

local function ProbeLine(bar, id)
    local S = C_Spell
    local parts = {}
    local ok, info = pcall(S.GetSpellCooldown, id)
    if not ok then
        parts[1] = "cooldown table: error"
    elseif issecret(info) then
        parts[1] = "cooldown table: secret"
    elseif info == nil then
        parts[1] = "cooldown table: nil"
    else
        parts[1] = "isActive=" .. Show(info.isActive) .. " isOnGCD=" .. Show(info.isOnGCD)
            .. " start=" .. Show(info.startTime) .. " duration=" .. Show(info.duration)
            .. " modRate=" .. Show(info.modRate)       -- (T-480)
    end
    local okd, dur = pcall(S.GetSpellCooldownDuration, id, true)
    if not okd then
        parts[2] = "dur obj: error"
    elseif issecret(dur) then
        parts[2] = "dur obj: secret"
    elseif dur == nil then
        parts[2] = "dur obj: nil"
    else
        parts[2] = "IsZero=" .. Probe1(dur.IsZero, dur) .. " HasSecretValues=" .. Probe1(dur.HasSecretValues, dur)
            .. " Remaining=" .. Probe1(dur.GetRemainingDuration, dur)
        -- (T-480) does the game's duration object carry the rate, and which way does BaseTime go? Out of combat only.
        if not InCombatLockdown() then
            local M = Enum and Enum.DurationTimeModifier
            parts[2] = parts[2] .. " objRate=" .. Probe1(dur.GetModRate, dur)
            if M then
                parts[2] = parts[2] .. " realLeft=" .. Probe1(dur.GetRemainingDuration, dur, M.RealTime)
                    .. " baseLeft=" .. Probe1(dur.GetRemainingDuration, dur, M.BaseTime)
                -- (T-551) real left ÷ modRate is what the action button shows (BaseTime is not: it ends 10 s high); and
                -- the text our bar shows now (its countdown widget's string when the widget draws it), when it is not secret
                local okL, rl = pcall(dur.GetRemainingDuration, dur, M.RealTime)
                local okM, mr = pcall(dur.GetModRate, dur)
                local div = "-"
                if okL and okM and not issecret(rl) and not issecret(mr) and type(rl) == "number" and type(mr) == "number"
                    and mr > 0 then
                    div = string.format("%.3f", rl / mr)
                end
                local w = bar.cdT
                local fs = (bar.textWidget and w) and w:GetCountdownFontString() or bar.time
                local okT, tx = pcall(fs.GetText, fs)
                local shown = (not okT) and "error" or issecret(tx) and "secret" or tostring(tx)
                parts[2] = parts[2] .. " realLeft/modRate=" .. div .. " ourText=" .. shown .. " (" .. tostring(bar.textMode or "-") .. ")"
            end
        end
    end
    local okc, ch = pcall(S.GetSpellCharges, id)
    local cs
    if not okc then cs = "error"
    elseif issecret(ch) then cs = "secret"
    elseif ch == nil then cs = "nil"
    else cs = "table" end
    local name = bar.cfg and (bar.cfg.name or bar.cfg.label) or nil
    local label = (type(name) == "string" and name or "?") .. " (" .. tostring(id) .. ")"
    return label .. " [" .. (InCombatLockdown() and "combat" or "no combat") .. "] "
        .. parts[1] .. " | " .. parts[2] .. " | charges=" .. cs
end

-- (T-548) the fight recorder (Sources/Cooldowns.lua Rec, Render/Bars.lua bindN / modeChg / pathChg): what each cooldown
-- bar was fed in the last fight, with no /ncdm debug typed during it. Plain counts, our own pass names, GetTime and
-- plain spell ids only: nothing secret is read, so the same lines print in or out of combat.
local REC_PASSES = { "forced", "ids", "uncertain", "charges", "override", "follow", "sweep", "safety", "refeed" }
local function FightLines(print, C)
    local F = C.fight
    if not F or F.n == 0 then
        print("cooldown fight record (T-548): no fight since login (it starts at PLAYER_REGEN_DISABLED and is read here after it)")
        return
    end
    local t0 = F.start or 0
    local len = (F.stop or GetTime()) - t0
    print(("cooldown fight record (T-548): fight #%d, %s, %.0f s so far; per bar: feeds (by pass), objects bound / text path / mode changes; times are s into the fight"):format(
        F.n, F.stop and "ended" or "RUNNING", len))
    local shown = 0
    for _, bar in ipairs(C.bars) do
        local r = bar.cfg and bar.rc
        local name = bar.cfg and (type(bar.cfg.name) == "string" and bar.cfg.name or "?")
        if bar.cfg and shown < 20 then
            shown = shown + 1
            local label = name .. " (" .. tostring(C.SpellOf(bar.cfg)) .. ")"
            if not r or r.fight ~= F.n then
                print(("  %s: not fed in this fight (state %s)"):format(label, tostring(C.state[bar] or "-")))
            else
                local parts = {}
                for _, k in ipairs(REC_PASSES) do
                    local n = r.by[k]
                    if n then parts[#parts + 1] = k .. " " .. n end
                end
                local bind = (r.bindE or bar.bindN or 0) - r.bind0
                local mode = (r.modeE or bar.modeChg or 0) - r.mode0
                local pth = (r.pathE or bar.pathChg or 0) - r.path0
                local ids = {}
                for _, id in ipairs(bar.cdList or {}) do ids[#ids + 1] = tostring(id) end
                print(("  %s: %d feeds (%s), %d without an object; fed id %s (changed %dx; list %s, override %s), via %s; first %.1f s, last %.1f s"):format(
                    label, r.feeds, table.concat(parts, ", "), r.nodur, tostring(r.id), r.idChg, table.concat(ids, "/"),
                    tostring(bar.cdOv or "-"), tostring(r.path), (r.first or t0) - t0, (r.at or t0) - t0))
                print(("      text: %d objects bound%s, %d mode changes%s, %d path changes%s; now %s via %s"):format(
                    bind, bar.bindAt and (", last %.1f s"):format(bar.bindAt - t0) or "", mode,
                    bar.modeAt and (" (last %.1f s)"):format(bar.modeAt - t0) or "", pth,
                    bar.pathAt and (" (last %.1f s)"):format(bar.pathAt - t0) or "",
                    tostring(bar.textMode or "-"), tostring(bar.textPath or "-")))
            end
        end
    end
end

local function CooldownLines(print)
    local C = NS.Cooldowns
    if not C then return end
    if #C.bars > 0 then
        local okF, errF = pcall(FightLines, print, C)
        if not okF then NS.Error("cooldown fight record debug", errF) end
    end
    local list, running = {}, 0
    for _, bar in ipairs(C.bars) do
        if bar.cfg and C.state[bar] == "cooldown" then
            running = running + 1
            if #list < 6 then list[#list + 1] = bar end
        end
    end
    if running == 0 then
        for _, bar in ipairs(C.bars) do
            if bar.cfg and #list < 6 then list[#list + 1] = bar end
        end
    end
    if #list == 0 then return end
    print("cooldown answers (T-447; run it in combat while a cooldown runs, during the GCD only, and right after it is ready; "
        .. "duration object = GetSpellCooldownDuration(id, true)): " .. (running > 0 and "running bars" or "no bar running, all bars"))
    for _, bar in ipairs(list) do
        local id = (bar.cdList and bar.cdList[1]) or C.SpellOf(bar.cfg)
        if type(id) == "number" then
            local ok, line = pcall(ProbeLine, bar, id)
            print(ok and line or ("spell " .. tostring(id) .. ": error"))
            -- (T-544) when the bar's object was last renewed and by which pass (our own GetTime / string), and how its
            -- text is drawn: compare "baseLeft" above with the action button; a feed older than ~2 s while the bar runs
            -- means the refeed is not reaching it. Only our own plain fields (no secret): bar.cdFeedAt, cdFeedWhy,
            -- textMode, textPath, ratePlain, and the C.causes counter (nil on an older core)
            local fa = bar.cdFeedAt
            print(("    last fresh object: %s by '%s'; text %s via %s, plain rate %s; refeed passes %d"):format(
                fa and ("%.1f s ago"):format(GetTime() - fa) or "never", tostring(bar.cdFeedWhy or "-"),
                tostring(bar.textMode or "-"), tostring(bar.textPath or "-"), tostring(bar.ratePlain or "-"),
                C.causes and C.causes.refeed or 0))
            if not ok then NS.Error("cooldown answers debug", line) end
        end
    end
end

----------------------------------------------------------------------------
-- Items (Sources/Items.lua)
----------------------------------------------------------------------------

-- (T-480) /ncdm debug: for each shown item the action slot found for it and that slot's modRate (a secret prints as
-- the word "secret"; nothing is compared). Run only when the command is typed.
local function ItemLines(print)
    local I = NS.Items
    if not I or #I.bars == 0 then return end
    print("item cooldown rates (T-480; the action slot that holds the item, GetActionCooldown(slot).modRate):")
    for _, bar in ipairs(I.bars) do
        if bar.cfg then
            local id = I.ItemOf(bar.cfg)
            local label = (type(bar.cfg.name) == "string" and bar.cfg.name or "?") .. " (" .. tostring(id) .. ")"
            if not id then
                print("  " .. label .. ": no item")
            else
                local slot = I.ActionSlotOf(id)
                local rate = "no slot"
                if slot then
                    local ok, info = pcall(C_ActionBar.GetActionCooldown, slot)
                    if not ok then rate = "error"
                    elseif issecret(info) then rate = "table secret"
                    elseif type(info) ~= "table" then rate = "nil"
                    elseif issecret(info.modRate) then rate = "secret"
                    else rate = tostring(info.modRate) end
                end
                print("  " .. label .. " [" .. (InCombatLockdown() and "combat" or "no combat") .. "] slot=" .. tostring(slot)
                    .. " modRate=" .. rate)
            end
        end
    end
end

----------------------------------------------------------------------------
-- Resources (Features/Resources.lua): class points, Soul Fragments, Arcane Salvo. The state comes from R.DebugView().
----------------------------------------------------------------------------

-- /ncdm debug: what the per-point colours stand on (T-210); lines go to print
local function PointsDebug(print)
    local R = NS.Resources
    local V = R.DebugView()
    local PointCfg, NormRules, PlainNum = V.PointCfg, V.NormRules, V.PlainNum
    local pt = R.ClassPower()
    local key = R.ClassKey(pt)
    if not pt then print("class points: no class resource for this spec") return end
    local okS, sec = false, nil
    if issecretvalue then okS, sec = pcall(function() return issecretvalue(UnitPower("player", pt)) end) end
    local sec2
    if GetPowerTypeSecrecy then
        local ok, v = pcall(GetPowerTypeSecrecy, pt)
        sec2 = ok and tostring(v) or "error"
    end
    local mx = UnitPowerMax and UnitPowerMax("player", pt)
    local pc = PointCfg(key)
    local nr = 0
    for _ in ipairs(NormRules(pc, nil)) do nr = nr + 1 end
    local slots = #(V.tint.classpt or {})
    local ch = R.ChargedReadable()
    local buff = "n/a"
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, 1260269)
        buff = ok and (a and "visible" or "not up / hidden") or "error"
    end
    print(("class points: %s power type %s, UnitPower secret now: %s, secrecy %s, plain max %s"):format(
        tostring(key), tostring(pt), okS and tostring(sec) or "?", tostring(sec2), tostring(PlainNum(mx) and mx or "secret")))
    print(("  rules %d, buff slots %d, charged readable: %s, buff 1260269 (Shard Instability): %s"):format(
        nr, slots, ch == nil and "no API" or tostring(ch), buff))
end

-- /ncdm debug (Probe.lua), only while the bar is on
local function SoulsDebug(P_)
    local R = NS.Resources
    local V = R.DebugView().souls
    if not V.on then return end
    local D, S = V.dbg, V.state
    local function Counter(state, n)
        if state == "none" then return "not up" end
        if state == "present" then return n and ("plain, " .. n) or "SECRET" end
        if state == "hidden" then return "hidden" end
        return "unreadable"
    end
    -- C_Secrets.GetSpellAuraSecrecy: 0 never secret, 1 always, 2 only sometimes
    local function Secrecy(id)
        local f = C_Secrets and C_Secrets.GetSpellAuraSecrecy
        if not f then return "?" end
        local ok, v = pcall(f, id)
        if not ok or issecret(v) or v == nil then return "?" end
        return tostring(v)
    end
    P_(("Soul Fragments: auras hidden by the game? (secrecy, 0 never / 2 sometimes) Void Metamorphosis %s, Dark Heart %s, Silence the Whispers %s"):format(
        Secrecy(V.meta), Secrecy(V.dark), Secrecy(V.whisp)))
    P_(("Soul Fragments: Dark Heart %s, Silence the Whispers %s; maximum %s / %s (cost); Void Metamorphosis aura %s; showing %s, %s %d / %d"):format(
        Counter(D.darkState, D.darkN), Counter(D.whispState, D.whispN),
        D.maxDark and tostring(D.maxDark) or "not plain (last " .. S.max[false] .. ")",
        D.maxStar and tostring(D.maxStar) or "not plain (last " .. S.max[true] .. ")",
        D.metaPlain and (D.metaState == "present" and "up" or "not up") or (D.metaState == "hidden" and "hidden" or "not plain"),
        D.shown, D.sure and "sure" or "not sure (last value)", S.value[S.meta], S.max[S.meta]))
end

-- /ncdm debug (Probe.lua): the slot, the cached maximum, and whether the game answers it now
local function SalvoDebug(P_)
    local R = NS.Resources
    if not R.HasSalvo() then return end
    local V = R.DebugView()
    local SV = V.salvo
    if not SV then return end            -- (T-536) not a mage: Features/Res_Salvo.lua is not loaded
    local e = V.tint.salvo and V.tint.salvo[1]
    local state = "no entry (bar off)"
    if e then
        state = e.tint and "slot configured" or "slot not configured yet (waits for out of combat)"
    end
    local ok, m = pcall(C_Spell.GetSpellMaxCumulativeAuraApplications, SV.id)
    local now = not ok and "error" or (issecret(m) and "SECRET now" or (type(m) == "number" and ("plain " .. m) or "nil now"))
    P_(("Arcane Salvo: %s; maximum cached %s (%s), game answer %s; text %s"):format(state, tostring(SV.max or ("fallback " .. SV.fallback)),
        SV.src, now, e and e.text or "-"))
end

----------------------------------------------------------------------------
-- Doom Winds (Features/DoomWinds.lua) and Dominion of Argus (Features/Dominion.lua): a class that does not have the
-- file has no module (NS.DoomWinds / NS.Dominion nil): nothing is printed.
----------------------------------------------------------------------------

local function DoomWindsLines(P_)
    local DW = NS.DoomWinds
    if not (DW and DW.DebugView) then return end
    local V = DW.DebugView()
    if not V.active then return end
    local v = DW.Get()
    if V.rule == "deck" then
        P_(("Doom Winds: rule deck, %s, build %d, stacks spent %d, procs %d, cards left %d, procs left %d"):format(
            V.sure and "sure" or "not sure", V.toc, V.totalSpent, V.totalProcs, v.count, v.procsLeft))
    else
        P_(("Doom Winds: rule since, %s, build %d, stacks spent %d, procs %d, since the last proc %d"):format(
            V.sure and "sure" or "not sure", V.toc, V.totalSpent, V.totalProcs, v.count))
    end
    local ring, RING = V.ring, V.RING
    for i = V.ringN, 1, -1 do
        local r = ring[(V.ringPos - i) % RING + 1]
        P_(("  signal: %d stacks since the one before, %s s since it, %s s after the spend: %s"):format(
            r.stacks, r.secs and ("%.1f"):format(r.secs) or "-", r.after and ("%.2f"):format(r.after) or "-", r.verdict))
    end
end

local function DominionLines(P_)
    local D = NS.Dominion
    if not (D and D.DebugView) then return end
    local V = D.DebugView()
    if not V.active then return end
    local now = GetTime()
    P_(("Dominion of Argus: talent ranks %d / %d / %d, portal %d s, demon %d s, %s, demons %d, summoned %d, counter %d, portal %s"):format(
        V.rank1, V.rank2, V.rank3, V.portalLen, V.demonLen, V.sure and "sure" or "not sure", V.nd, V.total, V.counter,
        V.portalEnd and ("%.1f s left"):format(V.portalEnd - now) or "closed"))
    local ring, RING, CASTS = V.ring, V.RING, V.casts
    for i = V.ringN, 1, -1 do
        local r = ring[(V.ringPos - i) % RING + 1]
        local what = r.kind
        if r.kind == "Hand" then what = ("Hand %d (%d of %d)"):format(r.a, r.b, CASTS)
        elseif r.a then what = what .. " " .. tostring(r.a) end
        P_(("  %s s after the Tyrant: %s"):format(r.since and ("%.1f"):format(r.since) or "-", what))
    end
end

----------------------------------------------------------------------------
-- Bar clocks (Render/Bars.lua, NS.Display)
----------------------------------------------------------------------------

local function Yn(v) if issecret(v) then return "?" end return tostring(v) end
local function PlainLeft(c, now)
    local v
    -- (T-481, T-563) issecret is asked of every operand first, before any type or nil test and before any arithmetic
    if c.kind == "times" then
        local e = c.expires
        if not issecret(e) and type(e) == "number" then v = e - now end
    else
        local st, ln = c.start, c.length
        if not issecret(st) and not issecret(ln) and type(st) == "number" and type(ln) == "number" then
            v = ln - (now - st)
        end
    end
    if v then return string.format("%.1fs", v) end
    return "-"
end
local function Num(v)
    if issecret(v) then return "secret" end
    return type(v) == "number" and string.format("%.4f", v) or "nil"
end
-- the text mode of a bar, from our own plain fields
local function TextMode(o, c)
    local D = NS.Display
    if o.textBound then return o.textMode or "real" end
    if not D.RateOn() then return "real" end
    local k = c.rate
    if k and k ~= 1 then return "plain ÷ rate" end
    return "real"
end
local function ClockLines(print)
    local D = NS.Display
    if not D then return end
    local now, n = GetTime(), 0
    print("bar clocks (T-475; running cooldown / item bars; plain-left = from the plain start / length, never the game's object):")
    print("  cooldown rate text (T-481): option=" .. tostring(D.RateOn()) .. "; drawn by the Cooldown widget (real left ÷ modRate) when the rate is secret or the times are, by Lua (left ÷ rate) when both are plain")
    for _, o in ipairs(D.objs) do
        local cfg, c = o.cfg, o.clock
        if c and cfg and (cfg.source == "cooldown" or cfg.source == "item") and n < 12 then
            n = n + 1
            local id
            if cfg.source == "item" then id = NS.Items and NS.Items.ItemOf and NS.Items.ItemOf(cfg)
            else id = NS.Cooldowns and NS.Cooldowns.SpellOf and NS.Cooldowns.SpellOf(cfg) end
            local shown = o.fill:IsShown()
            print(("%s %s: kind=%s cdPath=%s textPath=%s textBound=%s fillGame=%s fill=%s swipeOn=%s tickSet=%s plain-left=%s rate=%s ratePlain=%s text=%s"):format(
                cfg.source, type(id) == "number" and not issecret(id) and tostring(id) or "?", tostring(c.kind),
                tostring(o.cdPath), tostring(o.textPath), tostring(o.textBound == true), tostring(o.fillGame == true),
                issecret(shown) and "?" or (shown and "shown" or "hidden"), Yn(o.swipeOn == true),
                tostring(o.tickSet == true), PlainLeft(c, now), Num(c.rate), Num(o.ratePlain), TextMode(o, c)))
        end
    end
    if n == 0 then print("  no running cooldown or item bar") end
end

----------------------------------------------------------------------------
-- /ncdm debug (Core.lua keeps a short stub that calls this once the part is loaded)
----------------------------------------------------------------------------

-- the module blocks of /ncdm debug, in the old order: each module's own lines function (a module that is off or has
-- none is skipped; an error is logged). Doom Winds: rule, state, stacks, procs, last signals; Soul Fragments: both
-- counters and maxima (plain or secret); Arcane Salvo slot (T-252); class points colours (T-210); cooldown answers
-- (T-447); the containers' cost (T-490); item slots and rates (T-480); bar clocks (T-475); Dominion of Argus: ranks,
-- lengths, last events.
local function Blocks()
    return {
        { DoomWindsLines, "Doom Winds debug" },
        { SoulsDebug, "Soul Fragments debug" },
        { SalvoDebug, "Arcane Salvo debug" },
        { PointsDebug, "class points debug" },
        { CooldownLines, "cooldown answers debug" },
        { P.ColdLines, "container cost debug" },
        { ItemLines, "item rate debug" },
        { ClockLines, "bar clocks debug" },
        { DominionLines, "Dominion debug" },
    }
end

function Rep.DebugBlocks()
    for _, b in ipairs(Blocks()) do
        local fn = b[1]
        if type(fn) == "function" then
            local ok, err = pcall(fn, NS.Print)
            if not ok then NS.Error(b[2], err) end
        end
    end
end

-- the first part of /ncdm debug: the viewer, the catalog, the target and every bar
function Rep.Debug()
    local Pr = NS.Print
    local v = _G[NS.Mirror.VIEWER]
    Pr("Tracked Bars viewer:", v and "found" or "MISSING", "| hidden by us:", tostring(NS.Mirror.hidden == true))
    local lists, why = NS.Catalog.Lists()
    Pr("catalog: bars", #lists.bars, "buffs", #lists.buffs, why and ("(" .. why .. ")") or "")
    local target = UnitExists("target") and (UnitName("target") or "?") or "none"
    Pr("target:", target, "| auras secret now:",
        tostring(C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()))
    local okD, lines = pcall(ContainerDescribe)
    for _, line in ipairs(okD and lines or { "aura container: (describe failed)" }) do Pr(line) end
    for _, o in ipairs(NS.Display.objs) do
        local b = o.cfg
        local extra
        if o.viaContainer then
            extra = "via Blizzard aura container, ids=" .. table.concat(b.spellIDs or {}, ",")
        elseif b.source == "item" then
            extra = ("item %s%s: %s"):format(tostring(NS.Items.ItemOf(b)), b.slot and (" (slot " .. b.slot .. ")") or "",
                tostring(NS.Items.state[o]))
        elseif b.source == "totem" then
            extra = ("summon of %s: slot %s, timer via %s, length %s"):format(tostring(NS.Cooldowns.SpellOf(b)),
                tostring(o.totemSlot or "-"), tostring(o.cdPath or "-"), tostring(b.totemDur or "unknown"))
        elseif b.source == "cooldown" then
            extra = ("cooldown of %s (checks %s): %s%s via %s, text: %s"):format(tostring(NS.Cooldowns.SpellOf(b)),
                table.concat(NS.Cooldowns.Candidates(b), ","), tostring(NS.Cooldowns.state[o]),
                o.cdSpell and (" on " .. o.cdSpell) or "", tostring(o.cdPath or "-"), tostring(o.textPath or "-"))
        else
            local ids = {}
            for i, id in ipairs(b.spellIDs or {}) do
                local sec = C_Secrets and C_Secrets.ShouldSpellAuraBeSecret
                local ok, s = pcall(sec or function() return "?" end, id)
                ids[i] = id .. (ok and (issecretvalue and issecretvalue(s) and "(?)" or (s == true and "(secret)" or "")) or "(err)")
            end
            extra = "FALLBACK direct lookup=" .. tostring(NS.Auras.state[o]) .. " ids=" .. table.concat(ids, ",")
        end
        local g = NS.Group(NS.GroupOf(b))
        Pr(("  %s [%s] group=%s %s active=%s %s"):format(tostring(b.name), b.source, g and g.name or "?",
            b.enabled and "" or "(off)", tostring(o.active == true), extra))
        if b.id then
            -- a bar from a Cooldown Manager entry: the game's plain flags for it
            -- (out of combat; tells whether hasAura can be trusted)
            local okF, flags = pcall(DescribeFlags, b.id)
            if okF and type(flags) == "string" then Pr("    entry " .. b.id .. ": " .. flags) end
        end
        if b.source == "cooldown" then
            -- what the swap check sees (Cooldowns.lua); a failing describer is skipped
            local ok, txt = pcall(DescribeSwap, o)
            if ok and type(txt) == "string" and txt ~= "" then Pr("    swap: " .. txt) end
        end
    end
end

-- one line for /ncdm debug: the welcome guide's counters (NS.GuideView() gives the core's table, read only)
local function GuideDebugLine()
    local guide = NS.GuideView()
    return ("welcome guide: %s | world ready: %s | prompt shown by itself: %d (showing now: %s), guide opened by itself: %d, came back after the game closed it: %d, failed: %d | last blocked by: %s | last closed: %s"):format(
        NS.WelcomeWhyNot() and ("not due (" .. NS.WelcomeWhyNot() .. ")") or "due",
        tostring(NS.worldReady == true), guide.offered,
        tostring(guide.offerShown == true),
        guide.opened, guide.returns, guide.failed,
        guide.blocked or "nothing", guide.closed or "not closed yet")
end

-- (T-580) the first line of /ncdm debug: the running build (a packed test build says <version>-<git short SHA>, see
-- build.ps1) and any part whose packed version differs (a part folder left over from another build). .toc metadata
-- reads only (plain strings, never secret); a part that isn't installed (one-folder dev load) is skipped.
local PART_ADDONS = { "NairodCDM_Options", "NairodCDM_Setup", "NairodCDM_Diag" }
local function AddonVersion(name)
    local A = C_AddOns
    if not (A and A.GetAddOnMetadata) then return nil end
    if A.DoesAddOnExist and not A.DoesAddOnExist(name) then return nil end
    local ok, v = pcall(A.GetAddOnMetadata, name, "Version")
    if ok and type(v) == "string" then return v end
    return nil
end
local function VersionLine()
    local core = AddonVersion(NS.ADDON) or "?"
    local other = {}
    for _, part in ipairs(PART_ADDONS) do
        local v = AddonVersion(part)
        if v and v ~= core then other[#other + 1] = part .. " " .. v end
    end
    if #other == 0 then return "version: " .. core end
    return "version: " .. core .. " | parts with another version: " .. table.concat(other, ", ")
end

-- the whole of /ncdm debug: the version, the first part, the guide line, the settings line, the errors, then the
-- module blocks
function Rep.Run()
    NS.Print(VersionLine())
    Rep.Debug()
    NS.Print(GuideDebugLine())
    if NS.SettingsDebugLine then NS.Print(NS.SettingsDebugLine()) end   -- (T-357) Core/Settings.lua: sets, flushes, ms
    -- (T-642) the totals first: calls, and the distinct messages kept (the string keys, the "(more distinct errors)"
    -- entry included; the integer keys are the display list). Counted here, nothing is kept in the core for it.
    local errs = type(NS.errors) == "table" and NS.errors or {}
    local distinct = 0
    for k in pairs(errs) do
        if type(k) == "string" then distinct = distinct + 1 end
    end
    NS.Print(("errors: %d total, %d distinct"):format(tonumber(NS.errTotal) or 0, distinct))
    if #errs == 0 then
        NS.Print("no errors recorded")
    else
        NS.Print("errors recorded (count, message):")
        for _, msg in ipairs(errs) do NS.Print(("  %dx %s"):format(errs[msg].n, msg)) end
    end
    -- (T-642) NS.Miss: failures of hot game calls that fall back quietly, by site, most first
    local sites = {}
    if type(NS.misses) == "table" then
        for site, n in pairs(NS.misses) do
            if type(site) == "string" and type(n) == "number" then sites[#sites + 1] = site end
        end
    end
    if #sites == 0 then
        NS.Print("silent failures: none")
    else
        table.sort(sites, function(a, b)
            local na, nb = NS.misses[a], NS.misses[b]
            if na ~= nb then return na > nb end
            return a < b
        end)
        NS.Print("silent failures:")
        for _, site in ipairs(sites) do NS.Print(("  %dx %s"):format(NS.misses[site], site)) end
    end
    Rep.DebugBlocks()
end

----------------------------------------------------------------------------
-- /ncdm debug cd (T-553): a short readout of the running cooldown bars, small enough to paste
----------------------------------------------------------------------------

-- two probe Cooldown widgets per bar, made once (kept: a diagnostics part has no reason to free them): one with our
-- NS.TimeFormatter, one with none (the game's own countdown, as an action button draws it). Hidden: alpha 0, no swipe.
local cdProbes = {}
local function MakeProbe()
    local w = CreateFrame("Cooldown", nil, UIParent, "CooldownFrameTemplate")
    w:SetSize(40, 40)
    w:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
    w:SetAlpha(0)
    w:SetDrawSwipe(false)
    w:SetDrawEdge(false)
    w:SetDrawBling(false)
    w:SetHideCountdownNumbers(false)
    pcall(w.SetMinimumCountdownDuration, w, 0)
    return w
end
-- a FontString's text, "secret" when it is, "-" when none
local function TextOfFs(fs)
    if not fs then return "-" end
    local ok, t = pcall(fs.GetText, fs)
    if not ok then return "error" end
    if issecret(t) then return "secret" end
    return t == nil and "-" or tostring(t)
end
local function Num2(v)
    if issecret(v) or type(v) ~= "number" then return "-" end
    return string.format("%.2f", v)
end

function Rep.RunCd()
    local D = NS.Display
    local P = NS.Print
    if not D or not D.objs then return end
    local combat = InCombatLockdown()
    local list = {}
    for _, o in ipairs(D.objs) do
        local c = o.clock
        if o.cfg and o.cfg.source == "cooldown" and c and c.cdFeed and #list < 6 then list[#list + 1] = o end
    end
    if #list == 0 then P("cooldown text (T-553): no running cooldown bar") return end
    local S = C_Spell
    local pending = {}
    P(("cooldown text (T-553): %d running bar(s), rate option %s%s"):format(#list, tostring(D.RateOn()),
        combat and "; in combat: paths only, values hidden in combat" or ""))
    for i, o in ipairs(list) do
        local c = o.clock
        local name = type(o.cfg.name) == "string" and o.cfg.name or "?"
        local path = o.textWidget and "widget" or (o.textBound and "bind") or ("lua/" .. tostring(o.textPath or "-"))
        if combat then
            P(("  %s [%s] values hidden in combat; mode %s"):format(name, path, tostring(o.textMode or "-")))
        else
            local id = o.cdSpell or (o.cdList and o.cdList[1]) or NS.Cooldowns.SpellOf(o.cfg)
            local fn = o.cdCharges and S.GetSpellChargeDuration or S.GetSpellCooldownDuration
            local ok, dur = pcall(fn, id, true)
            local probe
            if ok and not issecret(dur) and dur ~= nil then
                local pr = cdProbes[i]
                if not pr then
                    pr = { MakeProbe(), MakeProbe() }
                    cdProbes[i] = pr
                end
                local f = NS.TimeFormatter(o.tFmt)
                pcall(pr[1].SetCountdownFormatter, pr[1], f)
                pcall(pr[2].SetCountdownFormatter, pr[2], nil)
                pcall(pr[1].SetCooldownFromDurationObject, pr[1], dur)
                pcall(pr[2].SetCooldownFromDurationObject, pr[2], dur)
                probe = pr
            end
            pending[#pending + 1] = { name = name, path = path, bar = o, dur = probe and dur, mode = tostring(o.textMode or "-"),
                fmt = tostring(o.tFmt), probe = probe, id = id }
        end
    end
    if #pending == 0 then return end
    -- the widgets fill their text on the next frames: read after a moment. (T-555) Everything on a line is read in this
    -- one callback, at the same instant (the real time, the bar's text and both probes), so the numbers can be compared.
    C_Timer.After(0.4, function()
        for _, r in ipairs(pending) do
            local a, b = "-", "-"
            local real, mod, div = "-", "-", "-"
            if r.probe then
                a, b = TextOfFs(r.probe[1]:GetCountdownFontString()), TextOfFs(r.probe[2]:GetCountdownFontString())
                local M = Enum.DurationTimeModifier
                local okL, rl = pcall(r.dur.GetRemainingDuration, r.dur, M.RealTime)
                local okM, mr = pcall(r.dur.GetModRate, r.dur)
                if okL then real = Num2(rl) end
                if okM then mod = Num2(mr) end
                if okL and okM and not issecret(rl) and not issecret(mr) and type(rl) == "number" and type(mr) == "number"
                    and mr > 0 then
                    div = string.format("%.2f", rl / mr)
                end
            end
            local o = r.bar
            local shown = TextOfFs((o.textWidget and o.cdT) and o.cdT:GetCountdownFontString() or o.time)
            P(("  %s (%s) [%s] shown=%s | real=%s real/mod=%s (mod %s) | widget ours=%s"):format(r.name, tostring(r.id),
                r.path, shown, real, div, mod, a))
            P(("    game default widget=%s | fmt %s, mode %s"):format(b, r.fmt, r.mode))
        end
    end)
end
